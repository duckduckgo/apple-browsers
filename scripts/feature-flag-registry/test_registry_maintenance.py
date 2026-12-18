import datetime
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import asana_registry
import registry_maintenance
from flag_code import Removal
from flag_evidence import FlagEvidence
from registry_models import NotifyOwner, RunPlan, SetPermanence
from registry_output import plain_text, write_local_report
from registry_test_support import TODAY, FakeFacts, task


class RecordingAsana(asana_registry.AsanaRegistry):
    """Records writes. `fail_once` names write methods that raise on their first call, like a dropped request."""

    def __init__(self, fail_once=()):
        self.writes = []
        self.field_values = []
        self.stored_stories = {}
        self.fail_once = set(fail_once)

    def fail_if_asked(self, method):
        if method in self.fail_once:
            self.fail_once.discard(method)
            raise asana_registry.AsanaError(f"{method} failed")

    def _project_owner_gid(self):
        return "project-owner"

    def _task(self, gid):
        return {"html_notes": ""}

    def _stories(self, task_gid):
        return self.stored_stories.get(task_gid, [])

    def reopen(self, task_gid):
        """A person marks the task incomplete."""
        story = asana_registry.Story(asana_registry.MARKED_INCOMPLETE, "", "", TODAY)
        self.stored_stories.setdefault(task_gid, []).append(story)

    def _enum_option_gids(self, field_gid):
        if field_gid == asana_registry.IS_PERMANENT_FIELD_GID:
            return {"True": "true-option", "False": "false-option"}
        return {"iOS": "ios-option", "macOS": "macos-option"}

    def _comment(self, task_gid, html_text):
        self.writes.append(("comment", task_gid))
        # Asana stores the mention as a link that reads as the person's name.
        stored_html = html_text.replace('<a data-asana-gid="owner"/>',
                                        '<a data-asana-gid="owner" data-asana-type="user">@Owner</a>')
        comment = asana_registry.Story(asana_registry.COMMENT_ADDED, plain_text(stored_html), stored_html, TODAY)
        self.stored_stories.setdefault(task_gid, []).append(comment)

    def _complete(self, task_gid):
        self.writes.append(("complete", task_gid))
        self.fail_if_asked("complete")

    def _set_custom_fields(self, task_gid, values):
        self.writes.append(("set_custom_fields", task_gid))
        self.field_values.append(values)
        self.fail_if_asked("set_custom_fields")

    def _set_description(self, task_gid, html_notes):
        self.writes.append(("set_description", task_gid))


class LocalReportTests(unittest.TestCase):
    def test_a_notice_with_paragraphs_stays_in_one_table_row(self):
        action = NotifyOwner("1", "f", None, "<body>State.\n\nNot ready yet?</body>", None, TODAY)
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "report.md")
            write_local_report(path, RunPlan((action,), (), ()))
            rows = Path(path).read_text().splitlines()

        self.assertEqual(len(rows), 3)
        self.assertIn("State.<br><br>Not ready yet?", rows[2])


class ExecuteTests(unittest.TestCase):
    def test_is_permanent_is_written_with_the_matching_option(self):
        asana = RecordingAsana()
        actions = [SetPermanence("1", "f", None, False), SetPermanence("2", "g", None, True)]

        asana.apply(RunPlan(tuple(actions), (), ()), TODAY, dry_run=False, update_report=False)

        field = asana_registry.IS_PERMANENT_FIELD_GID
        self.assertEqual(asana.field_values, [{field: "false-option"}, {field: "true-option"}])


class MainRunTests(unittest.TestCase):
    """Runs `main()` end to end with Asana, the flag code and the remote config replaced by fakes."""

    def run_main(self, tasks, facts, env, asana=None):
        asana = asana or RecordingAsana()
        with mock.patch.dict(os.environ, {"ASANA_PAT": "test", **env}, clear=True), \
                mock.patch.object(registry_maintenance, "AsanaRegistry", return_value=asana), \
                mock.patch.object(asana, "open_tasks", return_value=tasks), \
                mock.patch.object(FlagEvidence, "from_checkout", return_value=facts), \
                mock.patch.object(registry_maintenance, "datetime") as clock, \
                self.assertLogs("feature-flag-registry", "INFO") as logs:
            clock.date.today.return_value = TODAY
            exit_code = registry_maintenance.main()
        return exit_code, asana.writes, "\n".join(logs.output)

    def test_dry_run_and_owner_notice_switches(self):
        unmatched = task("1", created=TODAY - datetime.timedelta(days=50))
        notice_writes = [("comment", "1"), ("set_custom_fields", "1")]
        runs = [
            ({}, []),
            ({"FFR_NOTIFY_OWNERS": "1"}, []),
            ({"FFR_DRY_RUN": "0"}, []),
            ({"FFR_DRY_RUN": "0", "FFR_NOTIFY_OWNERS": "1"}, notice_writes),
        ]
        for env, expected_task_writes in runs:
            with self.subTest(env):
                exit_code, writes, _ = self.run_main([unmatched], FakeFacts(), env)

                self.assertEqual(exit_code, 0)
                self.assertEqual([write for write in writes if write[1] == "1"], expected_task_writes)
                if env.get("FFR_DRY_RUN") != "0":
                    self.assertEqual(writes, [])

    def test_field_writes_precede_notices_and_the_report_is_updated_last(self):
        tasks = [task("1"), task("2", is_permanent=None), task("3", name="Feature flag: needs rename")]
        env = {"FFR_DRY_RUN": "0", "FFR_NOTIFY_OWNERS": "1"}

        exit_code, writes, _ = self.run_main(tasks, FakeFacts(), env)

        report = asana_registry.REPORT_TASK_GID
        self.assertEqual(exit_code, 0)
        self.assertEqual(writes, [("set_custom_fields", "2"), ("comment", "1"), ("set_custom_fields", "1"),
                                  ("set_description", report), ("comment", report)])

    def test_a_scoped_run_counts_report_items_without_reading_or_writing_the_shared_report(self):
        registry = RecordingAsana()
        env = {"FFR_TASK_GID": "1", "FFR_DRY_RUN": "0"}
        with mock.patch.object(registry, "_task", side_effect=AssertionError("unexpected report read")):
            code, writes, log = self.run_main([task(name="Feature flag: needs rename")], FakeFacts(), env, registry)

        self.assertEqual((code, writes), (0, []))
        self.assertIn("1 add to report", log)

    def test_rejects_switch_values_other_than_zero_or_one(self):
        exit_code, writes, log = self.run_main([], FakeFacts(), {"FFR_DRY_RUN": "false"})

        self.assertEqual((exit_code, writes), (1, []))
        self.assertIn('FFR_DRY_RUN must be "0" or "1"', log)

    def test_logs_only_task_ids_and_public_flag_names(self):
        tasks = [task("11", name="Feature flag: privateFlagName", created=TODAY - datetime.timedelta(days=50)),
                 task("12", name="Feature flag: publicFlagName", created=TODAY - datetime.timedelta(days=50)),
                 task("13", name="Feature flag: Private project title")]

        _, _, log = self.run_main(tasks, FakeFacts(mentioned=["publicFlagName"]), {})

        for gid in ("11", "12", "13"):
            self.assertIn(gid, log)
        self.assertIn("publicFlagName", log)
        self.assertNotIn("privateFlagName", log)
        self.assertNotIn("Private project", log)

    def test_a_retry_after_a_failed_follow_up_write_comments_once(self):
        old = TODAY - datetime.timedelta(days=50)
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)
        runs = [
            ("notice", task("1", created=old), FakeFacts(), "set_custom_fields"),
            ("close", task("1", created=datetime.date(2026, 1, 1)), FakeFacts(removal=removal), "complete"),
        ]
        write_run = {"FFR_DRY_RUN": "0", "FFR_NOTIFY_OWNERS": "1"}
        for name, registry_task, facts, failing_write in runs:
            with self.subTest(name):
                asana = RecordingAsana(fail_once=[failing_write])

                first_exit, _, _ = self.run_main([registry_task], facts, write_run, asana)
                second_exit, writes, _ = self.run_main([registry_task], facts, write_run, asana)

                self.assertEqual((first_exit, second_exit), (1, 0))
                self.assertEqual(writes.count(("comment", "1")), 1)
                self.assertEqual(writes.count((failing_write, "1")), 2)

    def test_a_task_reopened_after_the_job_completed_it_is_reported_not_completed_again(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)
        registry_task = task("1", created=datetime.date(2026, 1, 1))
        asana = RecordingAsana()
        write_run = {"FFR_DRY_RUN": "0"}

        self.run_main([registry_task], FakeFacts(removal=removal), write_run, asana)
        asana.reopen("1")
        asana.writes.clear()
        exit_code, writes, log = self.run_main([registry_task], FakeFacts(removal=removal), write_run, asana)

        self.assertEqual(exit_code, 0)
        self.assertEqual([write for write in writes if write[1] == "1"], [])
        self.assertIn("1 (someFlag, iOS): did add to report (new)", log)

    def test_a_task_reopened_before_the_job_completed_it_is_still_completed(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)
        asana = RecordingAsana()
        asana.reopen("1")

        _, writes, _ = self.run_main([task("1", created=datetime.date(2026, 1, 1))], FakeFacts(removal=removal),
                                     {"FFR_DRY_RUN": "0"}, asana)

        self.assertIn(("complete", "1"), writes)


class WorkflowTests(unittest.TestCase):
    WORKFLOW = Path(__file__).resolve().parents[2] / ".github/workflows/feature_flag_registry.yml"

    def test_runs_only_by_hand_and_keeps_owner_ids_out_of_the_step_environment(self):
        text = self.WORKFLOW.read_text()
        triggers = text.split("\non:\n", 1)[1].split("\npermissions:", 1)[0]

        self.assertIn("workflow_dispatch:", triggers)
        for trigger in ("pull_request", "push:", "schedule:"):
            self.assertNotIn(trigger, triggers)
        # The runner prints a step's environment in the public log.
        self.assertNotIn("FFR_FALLBACK_OWNER_GID", text)
        self.assertNotIn("steps.", text)
