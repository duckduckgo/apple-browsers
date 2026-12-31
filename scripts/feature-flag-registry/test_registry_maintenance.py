import datetime
import io
import json
import os
import re
import tempfile
import textwrap
import unittest
from pathlib import Path
from unittest import mock
from urllib.error import URLError
from urllib.parse import urlparse

import registry_maintenance
from asana_registry import IS_PERMANENT_FIELD_GID, LAST_REVIEWED_FIELD_GID, REGISTRY_PROJECT_GID, REPORT_TASK_GID
from flag_code import Removal
from flag_evidence import FlagEvidence
from registry_test_support import TODAY, FakeFacts

PROJECT = f"/projects/{REGISTRY_PROJECT_GID}"
REPORT = f"/tasks/{REPORT_TASK_GID}"
WRITE = {"FFR_DRY_RUN": "0", "FFR_NOTIFY_OWNERS": "1"}


def entry(gid="1", name="Feature flag: someFlag", section="Temporary", permanent="False"):
    fields = [{"gid": IS_PERMANENT_FIELD_GID, "enum_value": {"name": permanent}}] if permanent else []
    return {"gid": gid, "name": name, "created_at": "2026-01-01", "custom_fields": fields,
            "memberships": [{"project": {"gid": REGISTRY_PROJECT_GID}, "section": {"name": section}}]}


class FakeAsanaAPI:
    """Respond to Asana HTTP requests and retain posted comments across retries."""

    def __init__(self, *tasks):
        self.responses = {
            PROJECT: {"owner": {"gid": "901"}},
            f"{PROJECT}/tasks": tasks,
            REPORT: {"html_notes": ""},
            f"/custom_fields/{IS_PERMANENT_FIELD_GID}": {"enum_options": [
                {"name": "True", "gid": "true-option"}, {"name": "False", "gid": "false-option"}]},
        }
        for task in tasks:
            path = f"/tasks/{task['gid']}"
            self.responses[path] = task
            self.responses[f"{path}/stories"] = []
        self.reads = []
        self.writes = []
        self.fail_once = None

    def request(self, request, timeout):
        path = urlparse(request.full_url).path.removeprefix("/api/1.0")
        method = request.get_method()
        if method == "GET":
            self.reads.append(path)
            return io.BytesIO(json.dumps({"data": self.responses[path]}).encode())

        body = json.loads(request.data)["data"]
        self.writes.append((method, path, body))
        if path == self.fail_once:
            self.fail_once = None
            raise URLError("connection lost")
        if method == "POST" and path.endswith("/stories"):
            html = body["html_text"].replace('<a data-asana-gid="901"/>', '<a data-asana-gid="901">@Owner</a>')
            self.responses.setdefault(path, []).append({
                "resource_subtype": "comment_added", "html_text": html,
                "text": re.sub(r"<[^>]+>", "", html), "created_at": TODAY.isoformat(),
            })
        return io.BytesIO()


class MainRunTests(unittest.TestCase):
    def run_main(self, api, env, facts=None):
        with mock.patch.dict(os.environ, {"ASANA_PAT": "test", **env}, clear=True), \
                mock.patch("urllib.request.urlopen", api.request), \
                mock.patch.object(FlagEvidence, "from_checkout", return_value=facts or FakeFacts()), \
                mock.patch.object(registry_maintenance, "datetime") as clock, \
                self.assertLogs("feature-flag-registry", "INFO") as logs:
            clock.date.today.return_value = TODAY
            code = registry_maintenance.main()
        return code, "\n".join(logs.output)

    def test_owner_notices_require_both_write_mode_and_opt_in(self):
        for env in ({}, {"FFR_NOTIFY_OWNERS": "1"}, {"FFR_DRY_RUN": "0"}, WRITE):
            with self.subTest(env=env):
                api = FakeAsanaAPI(entry())
                code, log = self.run_main(api, env)

                self.assertEqual(code, 0)
                if env.get("FFR_DRY_RUN") != "0":
                    self.assertEqual(api.writes, [])
                elif env == WRITE:
                    self.assertIn('data-asana-gid="901"', api.responses["/tasks/1/stories"][0]["html_text"])
                    self.assertIn(("PUT", "/tasks/1", {"custom_fields": {
                        LAST_REVIEWED_FIELD_GID: {"date": "2026-12-16"}}}), api.writes)
                else:
                    self.assertEqual([path for _, path, _ in api.writes], [REPORT])
                    self.assertIn("would notify owner (held back)", log)

    def test_field_repairs_precede_notices_and_the_report_is_updated_last(self):
        api = FakeAsanaAPI(entry(), entry("2", permanent=None), entry("3", section="Permanent", permanent=None),
                       entry("4", name="Feature flag: needs rename"))

        code, _ = self.run_main(api, WRITE)

        self.assertEqual(code, 0)
        self.assertEqual(api.writes[:2], [
            ("PUT", "/tasks/2", {"custom_fields": {IS_PERMANENT_FIELD_GID: "false-option"}}),
            ("PUT", "/tasks/3", {"custom_fields": {IS_PERMANENT_FIELD_GID: "true-option"}}),
        ])
        self.assertEqual([(method, path) for method, path, _ in api.writes[2:]], [
            ("POST", "/tasks/1/stories"), ("PUT", "/tasks/1"), ("PUT", REPORT), ("POST", f"{REPORT}/stories"),
        ])
        self.assertIn('data-asana-gid="4"', api.writes[-2][2]["html_notes"])

    def test_only_new_report_items_trigger_a_comment(self):
        known = entry(permanent=None, section="For review")
        fresh = entry("2", permanent=None, section="For review")
        stored = (
            '<body><ul><li><a href="x" data-asana-gid="1" data-asana-type="task">Feature flag: f</a>: '
            '&quot;Is permanent&quot; is not set</li></ul></body>')

        for tasks, expected_paths in [([known], [REPORT]), ([known, fresh], [REPORT, f"{REPORT}/stories"])]:
            with self.subTest(tasks=len(tasks)):
                api = FakeAsanaAPI(*tasks)
                api.responses[REPORT]["html_notes"] = stored

                code, _ = self.run_main(api, {"FFR_DRY_RUN": "0"})

                self.assertEqual(code, 0)
                self.assertEqual([path for _, path, _ in api.writes], expected_paths)
                for task in tasks:
                    self.assertIn(f'data-asana-gid="{task["gid"]}"', api.writes[0][2]["html_notes"])
                if len(tasks) == 2:
                    self.assertIn("1 new item", api.writes[1][2]["html_text"])

    def test_scoped_run_counts_report_items_without_touching_the_shared_report(self):
        api = FakeAsanaAPI(entry(), entry("2", name="Feature flag: needs rename"))

        code, log = self.run_main(api, {**WRITE, "FFR_TASK_GID": "2"})

        self.assertEqual(code, 0)
        self.assertIn("/tasks/2", api.reads)
        self.assertNotIn(REPORT, api.reads)
        self.assertEqual(api.writes, [])
        self.assertIn("1 add to report", log)

    def test_invalid_switches_abort_before_writing(self):
        for name in WRITE:
            with self.subTest(name=name):
                api = FakeAsanaAPI(entry())
                code, _ = self.run_main(api, {**WRITE, name: "false"})

                self.assertEqual(code, 1)
                self.assertEqual(api.writes, [])

    def test_only_the_local_report_includes_owner_and_full_notice(self):
        api = FakeAsanaAPI(entry("11", "Feature flag: privateFlagName"), entry("12", "Feature flag: publicFlagName"),
                       entry("13", "Feature flag: Private project title"))
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory, "report.md")
            code, log = self.run_main(api, {"FFR_REPORT_PATH": str(path)}, FakeFacts(mentioned=["publicFlagName"]))
            rows = path.read_text().splitlines()

        self.assertEqual(code, 0)
        self.assertEqual(len(rows), 5)
        self.assertTrue(any("901" in row and "privateFlagName" in row and "<br><br>" in row for row in rows))
        for public in ("11 (?", "12 (publicFlagName", "13 (?"):
            self.assertIn(public, log)
        for private in ("901", "privateFlagName", "Private project", "Set a later due date"):
            self.assertNotIn(private, log)

    def test_retry_finishes_the_task_update_without_repeating_the_comment(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)
        for facts, update in [(FakeFacts(), {"custom_fields": {LAST_REVIEWED_FIELD_GID: {"date": "2026-12-16"}}}),
                              (FakeFacts(removal=removal), {"completed": True})]:
            with self.subTest(update=update):
                api = FakeAsanaAPI(entry())
                api.fail_once = "/tasks/1"

                first, _ = self.run_main(api, WRITE, facts)
                second, _ = self.run_main(api, WRITE, facts)

                self.assertEqual((first, second), (1, 0))
                self.assertEqual(len(api.responses["/tasks/1/stories"]), 1)
                self.assertEqual(api.writes.count(("PUT", "/tasks/1", update)), 2)

    def test_only_a_reopen_after_our_completion_protects_the_task(self):
        facts = FakeFacts(removal=Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True))
        api = FakeAsanaAPI(entry())
        reopened = {"resource_subtype": "marked_incomplete", "created_at": TODAY.isoformat()}
        api.responses["/tasks/1/stories"].append(reopened)

        first, _ = self.run_main(api, WRITE, facts)
        self.assertEqual(first, 0)
        self.assertIn(("PUT", "/tasks/1", {"completed": True}), api.writes)
        self.assertEqual(api.reads.count("/tasks/1/stories"), 1)

        api.responses["/tasks/1/stories"].append(reopened)
        api.writes.clear()
        second, _ = self.run_main(api, WRITE, facts)

        self.assertEqual(second, 0)
        self.assertEqual([path for _, path, _ in api.writes], [REPORT, f"{REPORT}/stories"])
        self.assertIn("was reopened", api.writes[0][2]["html_notes"])


class WorkflowTests(unittest.TestCase):
    WORKFLOW = Path(__file__).resolve().parents[2] / ".github/workflows/feature_flag_registry.yml"

    def test_runs_only_by_hand_and_keeps_owner_ids_out_of_the_step_environment(self):
        text = self.WORKFLOW.read_text()
        trigger_block = text.split("\non:\n", 1)[1]
        triggers = textwrap.dedent(re.split(r"(?m)^\S", trigger_block, maxsplit=1)[0])
        self.assertEqual(re.findall(r"(?m)^([\w-]+):", triggers), ["workflow_dispatch"])
        # The runner prints a step's environment in the public log.
        self.assertNotRegex(text, r"(?m)^\s*FFR_FALLBACK_OWNER_GID:")
