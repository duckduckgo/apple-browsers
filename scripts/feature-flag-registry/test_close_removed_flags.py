import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import close_removed_flags
from asana_registry import IS_PERMANENT_FIELD_GID, PLATFORM_FIELD_GID, REGISTRY_PROJECT_GID, AsanaRegistry
from flag_code import FLAG_FILES, FlagCode
from registry_test_support import TODAY
from test_flag_code import GitFixture
from test_registry_maintenance import PROJECT, FakeAsanaAPI


def flag_file(flags, cohorts=()):
    """`flags` maps each case name to the task IDs linked in its doc comment."""
    declarations = "".join("".join(f"    /// https://app.asana.com/0/0/{gid}/f\n" for gid in gids) + f"    case {name}\n"
                           for name, gids in flags.items())
    nested = ("    enum Cohort {\n" + "".join(f"        case {cohort}\n" for cohort in cohorts) + "    }\n"
              if cohorts else "")
    configs = "".join(f"        case .{name}:\n            return Config(defaultValue: .disabled)\n" for name in flags)
    return (f"public enum FeatureFlag: String {{\n{declarations}{nested}}}\n\n"
            "extension FeatureFlag: FeatureFlagDescribing {\n    public var config: Config {\n        switch self {\n"
            f"{configs}        }}\n    }}\n}}\n")


def raw_task(gid, name="Feature flag: oldFlag", platform="iOS", completed=False, project=REGISTRY_PROJECT_GID,
             assignee="owner-777"):
    fields = [{"gid": IS_PERMANENT_FIELD_GID, "enum_value": {"name": "False"}}]
    if platform:
        fields.append({"gid": PLATFORM_FIELD_GID, "enum_value": {"name": platform}})
    return {"gid": gid, "name": name, "completed": completed, "created_at": "2026-01-01T00:00:00Z",
            "html_notes": "", "assignee": {"gid": assignee}, "custom_fields": fields,
            "memberships": [{"project": {"gid": project}, "section": {"name": "Temporary"}}]}


class RegistryAsana(FakeAsanaAPI):
    """The Asana HTTP fake, with its writes read as (comment or complete, task ID)."""

    def __init__(self, tasks):
        super().__init__(*tasks)

    def task_writes(self):
        return [("comment" if path.endswith("/stories") else "complete", path.split("/")[2])
                for _, path, _ in self.writes]

    @property
    def listings(self):
        return self.reads.count(f"{PROJECT}/tasks")

    def reopen(self, task_gid):
        """A person marks the task incomplete."""
        self.responses[f"/tasks/{task_gid}/stories"].append(
            {"resource_subtype": "marked_incomplete", "created_at": TODAY.isoformat()})


class CloseRemovedFlagsTests(GitFixture, unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.repo = directory.name
        self.git(self.repo, "init", "-q")

    def commit_flags(self, ios, macos=None, cohorts=(), message="Change flags (#4321)"):
        for platform, flags in (("iOS", ios), ("macOS", macos if macos is not None else {"kept": []})):
            Path(self.repo, FLAG_FILES[platform]).parent.mkdir(parents=True, exist_ok=True)
            Path(self.repo, FLAG_FILES[platform]).write_text(flag_file(flags, cohorts if platform == "iOS" else ()))
        self.git(self.repo, "add", "-A")
        self.git(self.repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--no-gpg-sign",
                 "--allow-empty", "-m", message)
        return subprocess.run(["git", "-C", self.repo, "rev-parse", "HEAD"], check=True, capture_output=True,
                              text=True).stdout.strip()

    def run_job(self, before, after, asana, dry_run=False):
        with mock.patch("urllib.request.urlopen", asana.request), \
                self.assertLogs("feature-flag-registry", "INFO") as logs:
            close_removed_flags.close_removed_flags(FlagCode(self.repo, after), before, after, AsanaRegistry("test"),
                                                    TODAY, dry_run)
        return "\n".join(logs.output)

    def test_completes_the_task_linked_from_the_removed_case(self):
        before = self.commit_flags({"oldFlag": ["501"], "kept": []})
        after = self.commit_flags({"kept": []})
        asana = RegistryAsana([raw_task("501"), raw_task("502")])

        log = self.run_job(before, after, asana)

        self.assertEqual(asana.task_writes(), [("comment", "501"), ("complete", "501")])
        self.assertIn("/pull/4321", asana.responses["/tasks/501/stories"][0]["text"])
        self.assertEqual(asana.listings, 0)
        self.assertIn("501 (oldFlag, iOS): did close", log)

    def test_without_a_link_completes_the_open_task_with_the_title_on_that_platform(self):
        other_platform = [raw_task("602", platform="macOS"), raw_task("603", "Feature flag: oldFlag (macOS)", None),
                          raw_task("604", "Feature flag: otherFlag")]
        for platform in ("iOS", None):
            with self.subTest(platform=platform):
                before = self.commit_flags({"oldFlag": [], "kept": []})
                after = self.commit_flags({"kept": []})
                asana = RegistryAsana([raw_task("601", platform=platform)] + other_platform)

                self.run_job(before, after, asana)

                self.assertEqual(asana.task_writes(), [("comment", "601"), ("complete", "601")])
                self.assertEqual(asana.listings, 1)

    def test_a_rename_completes_nothing(self):
        before = self.commit_flags({"oldFlag": ["501"], "kept": []})
        after = self.commit_flags({"newFlag": ["501"], "kept": []})
        asana = RegistryAsana([raw_task("501")])

        log = self.run_job(before, after, asana)

        self.assertEqual(asana.task_writes(), [])
        self.assertIn("oldFlag (iOS): renamed", log)

    def test_a_removal_in_a_change_that_added_flags_completes_nothing(self):
        before = self.commit_flags({"oldFlag": ["501"], "kept": []})
        after = self.commit_flags({"kept": [], "newA": [], "newB": []})
        asana = RegistryAsana([raw_task("501")])

        log = self.run_job(before, after, asana)

        self.assertEqual(asana.task_writes(), [])
        self.assertIn("oldFlag (iOS): removed in a change that also added flags", log)

    def test_a_rename_inside_a_push_of_several_commits_completes_nothing(self):
        before = self.commit_flags({"oldFlag": ["501"], "kept": []})
        self.commit_flags({"newFlag": ["501"], "kept": []}, message="Rename oldFlag (#1)")
        after = self.commit_flags({"kept": []}, message="Remove newFlag (#2)")
        asana = RegistryAsana([raw_task("501")])

        log = self.run_job(before, after, asana)

        self.assertEqual(asana.task_writes(), [])
        self.assertIn("oldFlag (iOS): its removing commit isn't a plain removal", log)

    def test_a_nested_cohort_case_is_not_a_flag(self):
        before = self.commit_flags({"kept": []}, cohorts=["retired", "active"])
        after = self.commit_flags({"kept": []}, cohorts=["active"])
        asana = RegistryAsana([raw_task("701", "Feature flag: retired")])

        self.run_job(before, after, asana)

        self.assertEqual(asana.task_writes(), [])

    def test_a_dry_run_writes_nothing(self):
        before = self.commit_flags({"oldFlag": ["501"], "kept": []})
        after = self.commit_flags({"kept": []})
        asana = RegistryAsana([raw_task("501")])

        log = self.run_job(before, after, asana, dry_run=True)

        self.assertEqual(asana.task_writes(), [])
        self.assertIn("501 (oldFlag, iOS): would close", log)

    def test_completed_and_outside_tasks_are_left_alone(self):
        for name, task in (("completed", raw_task("501", completed=True)),
                           ("outside the registry", raw_task("501", project="999"))):
            with self.subTest(name):
                before = self.commit_flags({"oldFlag": ["501"], "kept": []})
                after = self.commit_flags({"kept": []})
                asana = RegistryAsana([task])

                self.run_job(before, after, asana)

                self.assertEqual(asana.task_writes(), [])

    def test_a_task_reopened_after_an_earlier_completion_stays_open(self):
        before = self.commit_flags({"oldFlag": ["501"], "kept": []})
        after = self.commit_flags({"kept": []})
        asana = RegistryAsana([raw_task("501")])
        self.run_job(before, after, asana)
        asana.reopen("501")
        asana.writes.clear()

        log = self.run_job(before, after, asana)

        self.assertEqual(asana.task_writes(), [])
        self.assertIn("501 (oldFlag, iOS): reopened after an earlier completion, left open", log)

    def test_a_task_still_linked_from_the_other_platform_stays_open(self):
        before = self.commit_flags({"shared": ["501"], "kept": []}, macos={"shared": ["501"], "kept": []})
        after = self.commit_flags({"kept": []}, macos={"shared": ["501"], "kept": []})
        asana = RegistryAsana([raw_task("501", "Feature flag: shared", platform=None)])

        self.run_job(before, after, asana)

        self.assertEqual(asana.task_writes(), [])

    def test_a_missing_flag_file_does_not_read_as_every_flag_removed(self):
        before = self.commit_flags({"oldFlag": [], "kept": []})
        self.git(self.repo, "rm", "-q", FLAG_FILES["iOS"])
        self.git(self.repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--no-gpg-sign", "-m", "Move")
        after = subprocess.run(["git", "-C", self.repo, "rev-parse", "HEAD"], check=True, capture_output=True,
                               text=True).stdout.strip()
        asana = RegistryAsana([raw_task("601")])

        self.run_job(before, after, asana)

        self.assertEqual(asana.task_writes(), [])

    def test_logs_hold_no_titles_owners_or_comment_text(self):
        before = self.commit_flags({"oldFlag": ["501"], "otherFlag": ["502"], "kept": []})
        after = self.commit_flags({"kept": []})
        tasks = [raw_task("501", assignee="owner-777"),
                 raw_task("502", "Feature flag: Private launch title", assignee="owner-888")]
        for dry_run in (True, False):
            with self.subTest(dry_run=dry_run):
                log = self.run_job(before, after, RegistryAsana(tasks), dry_run)

                self.assertIn("501", log)
                self.assertIn("502", log)
                for private in ("Private launch", "owner-777", "owner-888", "901", "was removed from the code",
                                "/pull/"):
                    self.assertNotIn(private, log)


class MainTests(unittest.TestCase):
    HEAD = subprocess.run(["git", "-C", str(Path(__file__).parent), "rev-parse", "HEAD"], capture_output=True,
                          text=True).stdout.strip()

    def run_main(self, env, argv=None):
        run = mock.Mock()
        with mock.patch.dict(os.environ, {"ASANA_PAT": "test", **env}, clear=True), \
                mock.patch.object(close_removed_flags, "close_removed_flags", run), \
                mock.patch.object(close_removed_flags, "AsanaRegistry"):
            exit_code = close_removed_flags.main(argv or ["close_removed_flags.py", self.HEAD, self.HEAD])
        return exit_code, run

    def test_runs_dry_by_default_and_accepts_only_zero_or_one(self):
        runs = [({}, 0, True), ({"FFR_DRY_RUN": "0"}, 0, False), ({"FFR_DRY_RUN": "false"}, 1, None)]
        for env, expected_exit, expected_dry_run in runs:
            with self.subTest(env):
                exit_code, run = self.run_main(env)

                self.assertEqual(exit_code, expected_exit)
                if expected_dry_run is None:
                    run.assert_not_called()
                else:
                    self.assertEqual(run.call_args.args[-1], expected_dry_run)

    def test_rejects_arguments_that_are_not_commits(self):
        exit_code, run = self.run_main({}, ["close_removed_flags.py", "--output=x", self.HEAD])

        self.assertEqual(exit_code, 1)
        run.assert_not_called()


class CloseOnMergeWorkflowTests(unittest.TestCase):
    WORKFLOW = Path(__file__).resolve().parents[2] / ".github/workflows/feature_flag_registry_close_on_merge.yml"

    def test_runs_on_flag_file_pushes_to_main_and_by_hand_only(self):
        text = self.WORKFLOW.read_text()
        triggers = text.split("\non:\n", 1)[1].split("\npermissions:", 1)[0]
        push = triggers.split("  push:\n", 1)[1].split("\n  workflow_dispatch:", 1)[0]

        self.assertEqual(re.findall(r"^  (\w+):", triggers, re.M), ["push", "workflow_dispatch"])
        self.assertEqual(re.findall(r"^      - '?([^'\n]+)'?$", push, re.M), ["main", *FLAG_FILES.values()])

    def test_push_runs_stay_dry_and_compare_the_pushed_commits(self):
        text = self.WORKFLOW.read_text()

        self.assertIn("FFR_DRY_RUN: ${{ (github.event_name == 'workflow_dispatch' && !inputs.dry_run) && '0' || '1' }}",
                      text)
        self.assertIn("github.event_name == 'push' && github.event.before", text)
        self.assertIn("github.event_name == 'push' && github.event.after", text)
        self.assertIn("contents: read", text)


if __name__ == "__main__":
    unittest.main()
