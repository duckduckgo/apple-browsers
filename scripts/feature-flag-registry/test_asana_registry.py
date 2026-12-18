import datetime
import unittest
from unittest import mock

import asana_registry
import rules
from registry_models import NotifyOwner, ReportItem
from registry_test_support import TODAY


class AsanaTaskTests(unittest.TestCase):
    def test_owner_falls_back_from_assignee_to_author_to_fallback(self):
        notes = ('<body><strong>Author:</strong> <a href="u" data-asana-gid="42" data-asana-accessible="true" '
                 'data-asana-type="user">@Someone</a></body>')
        raw = {"gid": "1", "name": "Feature flag: f", "created_at": "2026-01-01T00:00:00Z", "html_notes": notes,
               "memberships": [{"project": {"gid": asana_registry.REGISTRY_PROJECT_GID},
                                "section": {"name": "Temporary"}}],
               "due_on": "2027-02-01",
               "custom_fields": [{"gid": asana_registry.IS_PERMANENT_FIELD_GID, "enum_value": {"name": "False"}},
                                 {"gid": asana_registry.LAST_REVIEWED_FIELD_GID,
                                  "date_value": {"date": "2026-11-01"}}]}

        self.assertEqual(asana_registry.registry_task({**raw, "assignee": {"gid": "7"}}, "99").owner_gid, "7")
        author = asana_registry.registry_task(raw, "99")
        self.assertEqual(author.owner_gid, "42")
        self.assertEqual(author.section, "Temporary")
        self.assertFalse(author.is_permanent)
        self.assertEqual(author.last_reviewed, datetime.date(2026, 11, 1))
        self.assertEqual(author.due_on, datetime.date(2027, 2, 1))
        self.assertEqual(asana_registry.registry_task({**raw, "html_notes": ""}, "99").owner_gid, "99")

    def test_an_owner_line_with_several_people_names_the_first_one(self):
        notes = ('<body><strong>Owner:</strong> <a href="u" data-asana-gid="42" data-asana-accessible="true" '
                 'data-asana-type="user">@First</a>; <a href="v" data-asana-gid="43" data-asana-type="user">@Second'
                 '</a>\n<strong>Flag name:</strong> <code>f</code></body>')

        self.assertEqual(asana_registry.author_gid(notes), "42")

    def test_an_author_label_without_bold_is_read(self):
        notes = ('<body>Author: <a href="u" data-asana-gid="42" data-asana-accessible="true" '
                 'data-asana-type="user">@Someone</a>\nFlag name: f</body>')

        self.assertEqual(asana_registry.author_gid(notes), "42")

    def test_a_label_ending_in_owner_is_not_the_owner_line(self):
        notes = ('<body><strong>Product Owner:</strong> <a href="u" data-asana-gid="7" data-asana-type="user">@PM</a>\n'
                 '<strong>Author:</strong> <a href="v" data-asana-gid="42" data-asana-type="user">@Dev</a></body>')

        self.assertEqual(asana_registry.author_gid(notes), "42")

    def test_fallback_owner_defaults_to_the_registry_project_owner(self):
        registry = asana_registry.AsanaRegistry("test")
        raw = {"gid": "1", "created_at": "2026-01-01"}
        with mock.patch.object(registry, "_project_owner_gid", return_value="project-owner"), \
                mock.patch.object(registry, "_registry_tasks", return_value=[raw]):
            [decoded] = registry.open_tasks(None, None)
        self.assertEqual(decoded.owner_gid, "project-owner")


class ReportTests(unittest.TestCase):
    def test_only_lines_missing_from_the_stored_report_are_new(self):
        known = ReportItem("1", "f", None, html_text='"Is permanent" is not set')
        fresh = ReportItem("2", "g", None, html_text='"Is permanent" is not set')
        stored = ('<body><ul><li><a href="x" data-asana-gid="1" data-asana-type="task">Feature flag: f</a>: '
                  '&quot;Is permanent&quot; is not set</li></ul></body>')

        self.assertEqual(asana_registry.new_report_items([known, fresh], stored), [fresh])
        self.assertIn('<a data-asana-gid="2"/>', asana_registry.render_report([fresh], TODAY))


class NoticeHistoryTests(unittest.TestCase):
    def test_a_notice_to_the_same_owner_in_the_last_four_weeks_counts_as_posted(self):
        def posted(owner, days_ago, text=f"Wording from an earlier day. {rules.POSTPONE}."):
            html = f'<body><a data-asana-gid="{owner}">@Someone</a> {text}</body>'
            day = TODAY - datetime.timedelta(days=days_ago)
            return asana_registry.Story(asana_registry.COMMENT_ADDED, text, html, day)

        action = NotifyOwner("1", "f", None, "", order=TODAY, owner_gid="owner")
        cases = [
            ("same owner yesterday, other wording", [posted("owner", 1)], True),
            ("same owner 27 days ago, so the notice is still held", [posted("owner", 27)], True),
            ("same owner 28 days ago, when the notice is due again", [posted("owner", 28)], False),
            ("previous owner yesterday", [posted("previous", 1)], False),
            ("same owner yesterday, earlier postpone wording",
             [posted("owner", 1, "Wording. Not now? Move the due date later.")], True),
            ("same owner yesterday, not a notice", [posted("owner", 1, "Thanks!")], False),
        ]
        for name, comments, expected in cases:
            with self.subTest(name):
                self.assertEqual(asana_registry.notice_already_posted(action, comments, TODAY), expected)
