import datetime
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import asana_registry
import flag_code
import remote_config
import registry_maintenance
import rules
from flag_code import FlagCase, PublicSince, Removal
from remote_config import RemoteState

TODAY = datetime.date(2026, 12, 16)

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


def case(name="someFlag", default="disabled", source="AIChatSubfeature.someFlag", platform="iOS", gids=(),
         switched_off=False):
    return FlagCase(platform, name, default, source, switched_off, frozenset(gids))


def task(gid="1", name="Feature flag: someFlag", section="Temporary", created=datetime.date(2026, 1, 1),
         is_permanent=False, platform="iOS", owner="owner", last_reviewed=None, auto_removal=False, safety=None):
    return rules.RegistryTask(gid, name, section, created, is_permanent, safety, platform, auto_removal, owner,
                              last_reviewed)


class FakeFacts:
    def __init__(self, since=None, off=None, mentioned=False, removal=None):
        self.since, self.off, self.mentioned, self._removal = since, off, mentioned, removal

    def public_since(self, platform, name):
        return self.since

    def state_at(self, flag_case, day):
        return self.off

    def mentioned_in_code(self, name):
        return self.mentioned

    def removal(self, name, platform):
        return self._removal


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


class RemoteConfigTests(unittest.TestCase):
    def test_reads_states_rollouts_and_missing_entries(self):
        config = {"features": {"aiChat": {"state": "enabled", "features": {
            "full": {"state": "enabled"},
            "half": {"state": "enabled", "rollout": {"steps": [{"percent": 10}, {"percent": 50}]}},
            "done": {"state": "enabled", "rollout": {"steps": [{"percent": 10}, {"percent": 50}, {"percent": 100}]}},
        }}}}

        self.assertEqual(remote_config.remote_state(config, ("aiChat", "full")), RemoteState("enabled", "enabled"))
        self.assertTrue(remote_config.remote_state(config, ("aiChat", "half")).partial)
        self.assertFalse(remote_config.remote_state(config, ("aiChat", "done")).partial)
        self.assertEqual(remote_config.remote_state(config, ("aiChat", "missing")), RemoteState("enabled", None))
        self.assertEqual(remote_config.remote_state(config, ("other", "x")), RemoteState(None, None))

    def test_strips_comments_but_not_urls(self):
        text = '{\n  // note\n  "url": "https://example.com/a", /* block */ "list": [1, 2,],\n}'

        self.assertEqual(remote_config.json.loads(remote_config.strip_json_comments(text)),
                         {"url": "https://example.com/a", "list": [1, 2]})

    def test_platform_override_replaces_top_level_keys_whole(self):
        base = {"state": "enabled", "features": {"sub": {"state": "disabled"}, "other": {"state": "enabled"}}}

        built = remote_config.build_feature(base, {"features": {"sub": {"state": "enabled"}}})

        self.assertEqual(built, {"state": "enabled", "features": {"sub": {"state": "enabled"}}})
        self.assertEqual(remote_config.build_feature(None, {"state": "internal"}), {"state": "internal"})
        self.assertIsNone(remote_config.build_feature({"features": {}}, None))

    def test_feature_keys_follow_the_build_file_naming(self):
        self.assertEqual(remote_config.camel_case("ai-chat-history"), "aiChatHistory")
        self.assertEqual(remote_config.camel_case("iOS-browser-config"), "iOSBrowserConfig")


class FlagStateTests(unittest.TestCase):
    def test_missing_subfeature_or_feature_falls_back_to_the_default(self):
        self.assertEqual(rules.flag_state(case(default="enabled"), RemoteState("enabled", None), None),
                         rules.ON_BY_DEFAULT)
        self.assertEqual(rules.flag_state(case(default="enabled"), RemoteState(None, None), None),
                         rules.ON_BY_DEFAULT)
        self.assertEqual(rules.flag_state(case(), RemoteState("enabled", None), None), rules.OFF_BY_DEFAULT)

    def test_remote_states(self):
        self.assertEqual(rules.flag_state(case(), RemoteState("enabled", "enabled"), None), rules.ON_FOR_EVERYONE)
        self.assertEqual(rules.flag_state(case(), RemoteState("enabled", "enabled", partial=True), None),
                         rules.ROLLING_OUT)
        self.assertEqual(rules.flag_state(case(), RemoteState("disabled", "enabled"), None), rules.PARENT_OFF)
        self.assertEqual(rules.flag_state(case(), RemoteState("enabled", "disabled"), None), rules.OFF_IN_CONFIG)
        self.assertEqual(rules.flag_state(case(switched_off=True), None, None), rules.SWITCHED_OFF_IN_CODE)

    def test_on_for_everyone_waits_for_the_minimum_version_to_be_public(self):
        remote = RemoteState("enabled", "enabled", min_version="7.251.0")

        self.assertEqual(rules.flag_state(case(), remote, (7, 250, 0)), rules.ROLLING_OUT)
        self.assertEqual(rules.flag_state(case(), remote, (7, 251, 0)), rules.ON_FOR_EVERYONE)

    def test_missing_feature_enabled_subfeature_falls_back_to_the_default(self):
        flag = case(source="DelayedSubfeature.featureEnabled")

        self.assertEqual(rules.flag_state(flag, RemoteState("enabled", None), None), rules.OFF_BY_DEFAULT)


class MatchTaskTests(unittest.TestCase):
    def test_prefers_the_doc_comment_link_then_names(self):
        linked = case("caseName", gids=["9"])
        renamed_remote = case("iosName", source="AIChatSubfeature.x")
        cases = {"iOS": {"caseName": linked, "iosName": renamed_remote}, "macOS": {}}
        keys = {"AIChatSubfeature.x": ("aiChat", "remoteName")}

        self.assertEqual(rules.match_task(task("9", "Feature flag: other"), cases, keys), [linked])
        self.assertEqual(rules.match_task(task("2", "Feature flag: iosName"), cases, keys), [renamed_remote])
        self.assertEqual(rules.match_task(task("3", "Feature flag: remoteName"), cases, keys), [renamed_remote])
        self.assertEqual(rules.match_task(task("4", "Feature flag: unknown"), cases, keys), [])

    def test_a_task_linked_from_both_platforms_honors_its_platform(self):
        ios, macos = case(gids=["9"]), case(platform="macOS", gids=["9"])
        cases = {"iOS": {"someFlag": ios}, "macOS": {"someFlag": macos}}

        self.assertEqual(rules.match_task(task("9", platform="macOS"), cases, {}), [macos])
        self.assertEqual(rules.match_task(task("9", platform=None), cases, {}), [ios, macos])

    def test_links_from_the_other_platform_do_not_match(self):
        ios, macos = case(gids=["9"]), case(platform="macOS")
        cases = {"iOS": {"someFlag": ios}, "macOS": {"someFlag": macos}}

        self.assertEqual(rules.match_task(task("9", platform="macOS"), cases, {}), [macos])

    def test_a_name_on_both_platforms_matches_both_without_a_platform(self):
        ios, macos = case(), case(platform="macOS")
        cases = {"iOS": {"someFlag": ios}, "macOS": {"someFlag": macos}}

        self.assertEqual(rules.match_task(task(platform=None), cases, {}), [ios, macos])
        self.assertEqual(rules.match_task(task(platform="iOS"), cases, {}), [ios])

    def test_task_scope_uses_section_and_name(self):
        self.assertTrue(rules.is_flag_task(task(name="Feature Flag: someFlag (macOS) ")))
        self.assertFalse(rules.is_flag_task(task(section="Completed")))
        self.assertTrue(rules.needs_rename(task(name="Feature flag: two words")))
        self.assertFalse(rules.needs_rename(task(name="Review local feature flags: someone", section="For review")))


class PlanTaskTests(unittest.TestCase):
    def kinds(self, actions):
        return [action.kind for action in actions]

    def test_closes_a_removed_flag_with_the_pr_link(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)

        actions = rules.plan_task(task(), [], [], FakeFacts(removal=removal), TODAY)

        self.assertEqual(self.kinds(actions), [rules.CLOSE])
        self.assertIn("https://github.com/duckduckgo/apple-browsers/pull/4321", actions[0].html_text)

    def test_reports_a_removal_older_than_the_task_or_outside_the_flag_files(self):
        older = Removal("abc1234567", datetime.date(2025, 12, 1), 4321, in_flag_definition=True)
        elsewhere = Removal("abc1234567", datetime.date(2026, 5, 1), 4321)

        self.assertEqual(self.kinds(rules.plan_task(task(), [], [], FakeFacts(removal=older), TODAY)), [rules.REPORT])
        self.assertEqual(self.kinds(rules.plan_task(task(), [], [], FakeFacts(removal=elsewhere), TODAY)),
                         [rules.REPORT])

    def test_unknown_flag_names_are_not_logged(self):
        old = task(created=TODAY - datetime.timedelta(days=50))

        actions = rules.plan_task(old, [], [], FakeFacts(), TODAY)

        self.assertEqual({action.flag for action in actions}, {rules.UNKNOWN_FLAG})

    def test_shared_task_reports_platforms_that_disagree(self):
        both = [case(gids=["1"]), case(platform="macOS", gids=["1"])]

        actions = rules.plan_task(task(platform=None), both, [rules.ROLLING_OUT, rules.ON_FOR_EVERYONE], FakeFacts(),
                                  TODAY)
        agreed = rules.plan_task(task(platform=None), both, [rules.ON_FOR_EVERYONE] * 2,
                                 FakeFacts(off=rules.ON_FOR_EVERYONE), TODAY)

        self.assertEqual(self.kinds(actions), [rules.REPORT])
        self.assertIn("linked from 2 flags in different states", actions[0].html_text)
        self.assertEqual(self.kinds(agreed), [rules.NOTIFY])

    def test_reports_a_rename_instead_of_closing(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, renamed_to="newName")

        actions = rules.plan_task(task(), [], [], FakeFacts(removal=removal), TODAY)

        self.assertEqual(self.kinds(actions), [rules.REPORT])

    def test_unmatched_tasks_wait_a_week(self):
        young = task(created=TODAY - datetime.timedelta(days=5))
        old = task(created=TODAY - datetime.timedelta(days=10))

        self.assertEqual(rules.plan_task(young, [], [], FakeFacts(mentioned=True), TODAY), [])
        self.assertEqual(self.kinds(rules.plan_task(old, [], [], FakeFacts(mentioned=True), TODAY)), [rules.NOTIFY])
        self.assertEqual(self.kinds(rules.plan_task(old, [], [], FakeFacts(), TODAY)), [rules.NOTIFY])

    def test_on_by_default_notice_after_four_weeks(self):
        since = PublicSince("7.240.0", TODAY - datetime.timedelta(days=60), False,
                            "https://github.com/duckduckgo/apple-browsers/pull/1")
        recent = PublicSince("7.249.0", TODAY - datetime.timedelta(days=9), False, None)
        flag = case(default="enabled")

        actions = rules.plan_task(task(safety=True), [flag], [rules.ON_BY_DEFAULT], FakeFacts(since=since), TODAY)

        self.assertEqual(self.kinds(actions), [rules.NOTIFY])
        self.assertIn('<a data-asana-gid="owner"/>', actions[0].html_text)
        self.assertIn("safety switch", actions[0].html_text)
        self.assertNotIn("cannot be turned off", actions[0].html_text)
        self.assertEqual(rules.plan_task(task(), [flag], [rules.ON_BY_DEFAULT], FakeFacts(since=recent), TODAY), [])

    def test_permanent_flags_get_no_suggestions(self):
        since = PublicSince("7.240.0", TODAY - datetime.timedelta(days=60), False, None)

        actions = rules.plan_task(task(is_permanent=True, section="Permanent"), [case(default="enabled")],
                                  [rules.ON_BY_DEFAULT], FakeFacts(since=since), TODAY)

        self.assertEqual(actions, [])

    def test_off_notice_only_when_off_before_the_cutoff(self):
        flag = case()

        self.assertEqual(self.kinds(rules.plan_task(task(), [flag], [rules.OFF_IN_CONFIG], FakeFacts(off=rules.OFF_BY_DEFAULT), TODAY)),
                         [rules.NOTIFY])
        self.assertEqual(rules.plan_task(task(), [flag], [rules.OFF_IN_CONFIG], FakeFacts(off=None), TODAY), [])
        self.assertEqual(rules.plan_task(task(), [flag], [rules.OFF_IN_CONFIG],
                                         FakeFacts(off=rules.ON_FOR_EVERYONE), TODAY), [])

    def test_field_hygiene_and_platform(self):
        actions = rules.plan_task(task(is_permanent=None, platform=None), [case()], [rules.INTERNAL_ONLY], FakeFacts(),
                                  TODAY)
        conflict = rules.plan_task(task(is_permanent=True, section="Temporary"), [case()], [rules.INTERNAL_ONLY],
                                   FakeFacts(), TODAY)

        self.assertEqual(self.kinds(actions), [rules.REPORT, rules.SET_PLATFORM])
        self.assertEqual(self.kinds(conflict), [rules.REPORT])

    def test_on_for_everyone_skips_tasks_with_auto_removal(self):
        on_before = FakeFacts(off=rules.ON_FOR_EVERYONE)

        self.assertEqual(rules.plan_task(task(auto_removal=True), [case()], [rules.ON_FOR_EVERYONE], on_before, TODAY),
                         [])

    def test_on_for_everyone_waits_four_weeks_at_full_rollout(self):
        def plan(state_four_weeks_ago):
            return self.kinds(rules.plan_task(task(), [case()], [rules.ON_FOR_EVERYONE],
                                              FakeFacts(off=state_four_weeks_ago), TODAY))

        self.assertEqual(plan(rules.ON_FOR_EVERYONE), [rules.NOTIFY])
        self.assertEqual(plan(rules.ROLLING_OUT), [])
        self.assertEqual(plan(None), [])


class SelectNoticesTests(unittest.TestCase):
    def test_one_per_owner_and_none_recently_reviewed(self):
        tasks = {
            "1": task("1"), "2": task("2"), "3": task("3", owner="b", last_reviewed=TODAY - datetime.timedelta(days=10)),
            "4": task("4", owner="c"), "5": task("5", owner="d"),
        }
        notices = [rules.Action(rules.NOTIFY, gid, "f", owner_gid=tasks[gid].owner_gid,
                                order=datetime.date(2026, 1, int(gid))) for gid in tasks]

        sent, held = rules.select_notices(notices, tasks, TODAY)

        self.assertEqual([action.task_gid for action in sent], ["1", "4", "5"])
        self.assertEqual(sorted(action.task_gid for action in held), ["2", "3"])

    def test_at_most_thirty_notices_per_run(self):
        tasks = {str(gid): task(str(gid), owner=f"owner{gid}") for gid in range(40)}
        notices = [rules.Action(rules.NOTIFY, gid, "f", owner_gid=tasks[gid].owner_gid) for gid in tasks]

        sent, held = rules.select_notices(notices, tasks, TODAY)

        self.assertEqual((len(sent), len(held)), (30, 10))


class ReportTests(unittest.TestCase):
    def test_only_lines_missing_from_the_stored_report_are_new(self):
        known = rules.Action(rules.REPORT, "1", "f", html_text='"Is permanent" is not set')
        fresh = rules.Action(rules.REPORT, "2", "g", html_text='"Is permanent" is not set')
        stored = ('<body><ul><li><a href="x" data-asana-gid="1" data-asana-type="task">Feature flag: f</a>: '
                  '&quot;Is permanent&quot; is not set</li></ul></body>')

        self.assertEqual(rules.new_report_items([known, fresh], stored), [fresh])
        self.assertIn('<a data-asana-gid="2"/>', rules.render_report([fresh], TODAY))


class AsanaTaskTests(unittest.TestCase):
    def test_owner_falls_back_from_assignee_to_author_to_fallback(self):
        notes = ('<body><strong>Author:</strong> <a href="u" data-asana-gid="42" data-asana-accessible="true" '
                 'data-asana-type="user">@Someone</a></body>')
        raw = {"gid": "1", "name": "Feature flag: f", "created_at": "2026-01-01T00:00:00Z", "html_notes": notes,
               "memberships": [{"project": {"gid": asana_registry.REGISTRY_PROJECT_GID},
                                "section": {"name": "Temporary"}}],
               "custom_fields": [{"gid": asana_registry.IS_PERMANENT_FIELD_GID, "enum_value": {"name": "False"}},
                                 {"gid": asana_registry.LAST_REVIEWED_FIELD_GID,
                                  "date_value": {"date": "2026-11-01"}}]}

        self.assertEqual(asana_registry.registry_task({**raw, "assignee": {"gid": "7"}}, "99").owner_gid, "7")
        author = asana_registry.registry_task(raw, "99")
        self.assertEqual(author.owner_gid, "42")
        self.assertEqual(author.section, "Temporary")
        self.assertFalse(author.is_permanent)
        self.assertEqual(author.last_reviewed, datetime.date(2026, 11, 1))
        self.assertEqual(asana_registry.registry_task({**raw, "html_notes": ""}, "99").owner_gid, "99")


class PrivacyConfigHistoryTests(unittest.TestCase):
    LAYOUTS = {
        "single override file": {
            "features/ai-chat.json": '{"state": "enabled", "features": {"sub": {"state": "disabled"}}}',
            "overrides/ios-override.json": '{"features": {"aiChat": {"features": {"sub": {"state": "enabled"}}}}}',
        },
        "one jsonc file per feature": {
            "features/ai-chat.jsonc": '{"state": "enabled", "features": {"sub": {"state": "disabled"}}}',
            "overrides/ios-override.jsonc": '{"unprotectedTemporary": []}',
            "overrides/ios/ai-chat.jsonc": '{\n  // note\n  "features": {"sub": {"state": "enabled"}}\n}',
        },
    }

    def test_reads_both_override_layouts(self):
        for layout, files in self.LAYOUTS.items():
            with self.subTest(layout), tempfile.TemporaryDirectory() as repo:
                for path, text in files.items():
                    Path(repo, path).parent.mkdir(parents=True, exist_ok=True)
                    Path(repo, path).write_text(text)
                subprocess.run(["git", "-C", repo, "init", "-q"], check=True)
                subprocess.run(["git", "-C", repo, "add", "-A"], check=True)
                subprocess.run(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m",
                                "config"], check=True, env={**os.environ, "GIT_COMMITTER_DATE": "2026-01-01T00:00:00"})

                state = remote_config.PrivacyConfigHistory(repo).state_at("iOS", ("aiChat", "sub"), TODAY)

                self.assertEqual(state, RemoteState("enabled", "enabled"))


class RemovalHistoryTests(unittest.TestCase):
    def git(self, repo, *args):
        subprocess.run(["git", "-C", repo, *args], check=True, capture_output=True)

    def commit(self, repo, text, message, path="Code.swift"):
        Path(repo, path).parent.mkdir(parents=True, exist_ok=True)
        Path(repo, path).write_text(text)
        self.git(repo, "add", "-A")
        self.git(repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", message)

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


class SettingsTests(unittest.TestCase):
    def test_dry_run_unless_explicitly_zero(self):
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertTrue(registry_maintenance.settings()[0])
        with mock.patch.dict(os.environ, {"FFR_DRY_RUN": "0"}, clear=True):
            self.assertFalse(registry_maintenance.settings()[0])
        with mock.patch.dict(os.environ, {"FFR_DRY_RUN": "false"}, clear=True), self.assertRaises(ValueError):
            registry_maintenance.settings()

    def test_owner_notices_off_unless_explicitly_one(self):
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertFalse(registry_maintenance.settings()[1])
        with mock.patch.dict(os.environ, {"FFR_NOTIFY_OWNERS": "1"}, clear=True):
            self.assertTrue(registry_maintenance.settings()[1])
        with mock.patch.dict(os.environ, {"FFR_NOTIFY_OWNERS": "no"}, clear=True), self.assertRaises(ValueError):
            registry_maintenance.settings()


if __name__ == "__main__":
    unittest.main()
