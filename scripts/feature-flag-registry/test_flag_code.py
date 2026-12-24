import datetime
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import flag_code
from registry_test_support import case


FLAG_FILE = '''
public enum FeatureFlag: String {
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/111?focus=true
    case onByDefault

    /// https://app.asana.com/0/0/222/f
    case remoteOn
    case switchedOff
}

extension FeatureFlag: FeatureFlagDescribing {
    public var config: Config {
        switch self {
        case .onByDefault:
            return Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.onByDefault))
        case .remoteOn,
             .switchedOff:
            // case .commentedOut: Config(defaultValue: .enabled)
            return Config(defaultValue: .internalOnly(), source: .disabled)
        }
    }
}
'''


SUBFEATURE_FILE = '''
public enum PrivacyFeature: String {
    case aiChat
}
public enum AIChatSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .aiChat }
    case onByDefault = "remoteName"
}
'''


class FlagCodeParsingTests(unittest.TestCase):
    def test_reads_defaults_sources_and_task_links(self):
        cases = flag_code.parse_flag_cases("iOS", FLAG_FILE)

        self.assertEqual(cases["onByDefault"], case("onByDefault", "enabled", "AIChatSubfeature.onByDefault",
                                                    gids=["111"]))
        self.assertEqual(cases["remoteOn"].task_gids, frozenset({"222"}))
        self.assertTrue(cases["switchedOff"].switched_off_in_code)
        self.assertEqual(cases["switchedOff"].default, "internal")
        self.assertNotIn("commentedOut", cases)

    def test_skips_links_labelled_for_the_other_platform(self):
        text = ("public enum FeatureFlag: String {\n"
                "    /// macOS: https://app.asana.com/0/0/333/f\n"
                "    /// iOS: https://app.asana.com/0/0/444/f\n"
                "    case shared\n}\n")

        self.assertEqual(flag_code.parse_task_links(text, "iOS"), {"shared": frozenset({"444"})})
        self.assertEqual(flag_code.parse_task_links(text, "macOS"), {"shared": frozenset({"333"})})

    def test_maps_subfeatures_to_remote_keys(self):
        keys = flag_code.parse_subfeature_keys([SUBFEATURE_FILE])

        self.assertEqual(keys, {"AIChatSubfeature.onByDefault": ("aiChat", "remoteName")})


class GitFixture:
    def git(self, repo, *args):
        subprocess.run(["git", "-C", repo, *args], check=True, capture_output=True)

    def commit(self, repo, text, message, path="Code.swift"):
        Path(repo, path).parent.mkdir(parents=True, exist_ok=True)
        Path(repo, path).write_text(text)
        self.git(repo, "add", "-A")
        self.git(repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--no-gpg-sign", "-m", message)


class RemovalHistoryTests(GitFixture, unittest.TestCase):

    def test_fallback_names_the_commit_that_dropped_the_last_whole_word(self):
        with tempfile.TemporaryDirectory() as repo:
            self.git(repo, "init", "-q")
            self.commit(repo, "let a = duckPlayer\nlet b = duckPlayerNativeUI\n", "Add (#1)")
            self.commit(repo, "let b = duckPlayerNativeUI\n", "Remove duckPlayer (#2)")
            self.commit(repo, "let b = duckPlayerNativeUIv2\n", "Rename native UI (#3)")

            removal = flag_code.FlagCode(repo).removal("duckPlayer")
            never_a_word = flag_code.FlagCode(repo).removal("duckPlayerNative")

        self.assertEqual(removal.pr, 2)
        self.assertFalse(removal.in_flag_definition)
        self.assertIsNone(never_a_word)

    def test_finds_removals_from_an_older_flag_file_path(self):
        with tempfile.TemporaryDirectory() as repo:
            self.git(repo, "init", "-q")
            self.commit(repo, "enum FeatureFlag {\n    case oldFlag\n    case kept\n}\n", "Add (#1)",
                        path="iOS/Core/FeatureFlag.swift")
            self.commit(repo, "enum FeatureFlag {\n    case kept\n}\n", "Remove oldFlag (#2)",
                        path="iOS/Core/FeatureFlag.swift")

            removal = flag_code.FlagCode(repo).removal("oldFlag", "iOS")
            on_macos = flag_code.FlagCode(repo).removal("oldFlag", "macOS")

        self.assertEqual((removal.pr, removal.in_flag_definition), (2, True))
        self.assertFalse(on_macos.in_flag_definition)


class FlagHistoryTests(GitFixture, unittest.TestCase):
    FLAG_FILE = "iOS/LocalPackages/FeatureFlags-iOS/Sources/FeatureFlags/FeatureFlag.swift"

    def flag_file(self, flags, cohorts):
        return ("enum FeatureFlag {\n" + "".join(f"    case {flag}\n" for flag in flags) + "}\n"
                "enum TrialGroup {\n" + "".join(f"    case {cohort}\n" for cohort in cohorts) + "}\n")

    def test_case_at_includes_the_last_second_of_the_utc_day(self):
        with tempfile.TemporaryDirectory() as repo:
            self.git(repo, "init", "-q")
            with mock.patch.dict(os.environ, GIT_COMMITTER_DATE="2026-07-14T23:59:59Z"):
                self.commit(repo, FLAG_FILE, "Add flag", path=self.FLAG_FILE)
            with mock.patch.dict(os.environ, GIT_COMMITTER_DATE="2026-07-15T00:00:00Z"):
                self.commit(repo, FLAG_FILE.replace(".enabled", ".disabled"), "Disable flag", path=self.FLAG_FILE)

            code = flag_code.FlagCode(repo)
            self.assertEqual(code.case_at("iOS", "onByDefault", datetime.date(2026, 7, 14)).default, "enabled")
            self.assertEqual(code.case_at("iOS", "onByDefault", datetime.date(2026, 7, 15)).default, "disabled")

    def test_only_cases_of_the_feature_flag_enum_count_as_removals(self):
        with tempfile.TemporaryDirectory() as repo:
            self.git(repo, "init", "-q")
            self.commit(repo, self.flag_file(["kept"], ["retired", "active"]), "Add (#1)", path=self.FLAG_FILE)
            self.commit(repo, self.flag_file(["kept"], ["active"]), "Drop a cohort (#2)", path=self.FLAG_FILE)

            removal = flag_code.FlagCode(repo).removal("retired", "iOS")

        self.assertFalse(removal.in_flag_definition)

    def test_cases_of_a_cohort_enum_nested_in_the_feature_flag_enum_are_not_removals(self):
        def nested(cohorts):
            return ("enum FeatureFlag {\n    case kept\n    enum Cohort {\n"
                    + "".join(f"        case {cohort}\n" for cohort in cohorts) + "    }\n}\n")

        with tempfile.TemporaryDirectory() as repo:
            self.git(repo, "init", "-q")
            self.commit(repo, nested(["retired", "active"]), "Add (#1)", path=self.FLAG_FILE)
            self.commit(repo, nested(["active"]), "Drop a cohort (#2)", path=self.FLAG_FILE)

            removal = flag_code.FlagCode(repo).removal("retired", "iOS")

        self.assertFalse(removal.in_flag_definition)

    def test_flag_configs_at_an_older_commit_are_read_from_the_file_s_old_path(self):
        with tempfile.TemporaryDirectory() as repo:
            self.git(repo, "init", "-q")
            self.commit(repo, FLAG_FILE, "Add (#1)", path="iOS/Core/FeatureFlag.swift")
            before_move = subprocess.run(["git", "-C", repo, "rev-parse", "HEAD"], capture_output=True,
                                         text=True, check=True).stdout.strip()
            Path(repo, self.FLAG_FILE).parent.mkdir(parents=True)
            self.git(repo, "mv", "iOS/Core/FeatureFlag.swift", self.FLAG_FILE)
            self.git(repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--no-gpg-sign", "-m", "Move")

            configs = flag_code.FlagCode(repo).configs_at("iOS", before_move)

        self.assertEqual(configs["onByDefault"]["default"], "enabled")

    def test_a_removal_that_adds_several_flags_is_not_a_rename(self):
        with tempfile.TemporaryDirectory() as repo:
            self.git(repo, "init", "-q")
            self.commit(repo, self.flag_file(["old", "kept"], []), "Add (#1)", path=self.FLAG_FILE)
            self.commit(repo, self.flag_file(["kept", "newA", "newB"], []), "Split old (#2)", path=self.FLAG_FILE)

            removal = flag_code.FlagCode(repo).removal("old", "iOS")

        self.assertEqual((removal.in_flag_definition, removal.renamed_to, removal.added_flags),
                         (True, None, ("newA", "newB")))

    def test_public_versions_include_patch_releases_and_follow_the_day(self):
        with tempfile.TemporaryDirectory() as repo:
            self.git(repo, "init", "-q")
            for version, day in (("7.1.0", "2026-11-02"), ("7.1.1", "2026-11-05"), ("7.2.0-3", "2026-11-09")):
                self.commit(repo, version, version)
                subprocess.run(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", "tag", "-a",
                                "--no-sign", "-m", version, f"{version}+ios"], check=True,
                               env={**os.environ, "GIT_COMMITTER_DATE": f"{day}T12:00:00"})
            code = flag_code.FlagCode(repo)

            self.assertEqual([name for name, _ in code.public_tags("iOS")], ["7.1.0+ios", "7.1.1+ios"])
            self.assertEqual(code.latest_public_version("iOS"), (7, 1, 1))
            self.assertEqual(code.latest_public_version("iOS", datetime.date(2026, 11, 3)), (7, 1, 0))
