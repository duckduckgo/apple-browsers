import datetime
import unittest
from pathlib import Path

import queue_maintenance as vsm

TEMPLATE = (Path(__file__).parent / "prompt.md").read_text()
DAY = datetime.date(2026, 12, 14)


class FakeAsana:
    def __init__(self, subtasks=None):
        self.subtask_list = subtasks or []
        self.created = []

    def subtasks(self, gid):
        assert gid == vsm.PARENT_TASK_GID
        return self.subtask_list

    def create_ready_subtask(self, run, notes, assignee_gid):
        self.created.append((run, notes, assignee_gid))
        return "new"


class ParseSkillsTests(unittest.TestCase):
    def test_keeps_order_and_drops_blanks_and_repeats(self):
        self.assertEqual(vsm.parse_skills(" verify-ios, ,verify-macos-browser,verify-ios"),
                         ["verify-ios", "verify-macos-browser"])

    def test_refuses_an_unknown_skill(self):
        with self.assertRaises(ValueError):
            vsm.parse_skills("verify-android")


class MaintenanceRunTests(unittest.TestCase):
    def test_names_the_task_by_skill_and_day_and_routes_by_platform(self):
        ios = vsm.MaintenanceRun("verify-ios", DAY)
        macos = vsm.MaintenanceRun("verify-macos-browser", DAY)

        self.assertEqual(ios.task_name, "Maintain verify-ios feature map (2026-12-14)")
        self.assertEqual(ios.agent_project_gid, "414709148257752")
        self.assertEqual(macos.agent_project_gid, "1201037661562251")

    def test_prompt_names_the_skill_directory_and_platform(self):
        prompt = vsm.render_prompt(vsm.MaintenanceRun("verify-ios", DAY), TEMPLATE)

        self.assertIn("`.agents/skills/verify-ios/`", prompt)
        self.assertIn("the iOS app on `main`", prompt)
        self.assertIn("/dstack:maintain-verification-skill", prompt)
        self.assertNotIn("$", prompt)


class QueueRunsTests(unittest.TestCase):
    def test_queues_each_skill_with_the_assignee(self):
        asana = FakeAsana()

        queued = vsm.queue_runs(asana, TEMPLATE, ["verify-ios", "verify-macos-browser"], day=DAY, dry_run=False,
                                assignee_gid="owner")

        self.assertEqual([run.skill for run in queued], ["verify-ios", "verify-macos-browser"])
        self.assertEqual([(run.skill, assignee) for run, _, assignee in asana.created],
                         [("verify-ios", "owner"), ("verify-macos-browser", "owner")])

    def test_skips_a_skill_whose_earlier_run_is_still_open(self):
        asana = FakeAsana([
            {"gid": "1", "name": "Maintain verify-ios feature map (2026-12-07)", "completed": False},
            {"gid": "2", "name": "Maintain verify-macos-browser feature map (2026-12-07)", "completed": True},
        ])

        queued = vsm.queue_runs(asana, TEMPLATE, ["verify-ios", "verify-macos-browser"], day=DAY, dry_run=False)

        self.assertEqual([run.skill for run in queued], ["verify-macos-browser"])

    def test_ignores_open_subtasks_that_are_not_runs(self):
        asana = FakeAsana([{"gid": "1", "name": "Decide where it runs", "completed": False}])

        queued = vsm.queue_runs(asana, TEMPLATE, ["verify-ios"], day=DAY, dry_run=False)

        self.assertEqual(len(queued), 1)

    def test_dry_run_writes_nothing(self):
        asana = FakeAsana()

        queued = vsm.queue_runs(asana, TEMPLATE, ["verify-ios"], day=DAY, dry_run=True)

        self.assertEqual(len(queued), 1)
        self.assertEqual(asana.created, [])


class MarkdownToAsanaHtmlTests(unittest.TestCase):
    def test_converts_the_prompt(self):
        notes = vsm.markdown_to_asana_html(vsm.render_prompt(vsm.MaintenanceRun("verify-ios", DAY), TEMPLATE))

        self.assertTrue(notes.startswith("<body>Run the maintenance pass on the <code>verify-ios</code>"))
        self.assertIn("<ul><li><strong>How:</strong>", notes)
        self.assertTrue(notes.endswith("</li></ul></body>"))
        self.assertNotIn("**", notes)


if __name__ == "__main__":
    unittest.main()
