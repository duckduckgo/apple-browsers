import datetime
import unittest

import asana_registry
from registry_models import NotifyOwner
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

    def test_owner_labels_in_older_task_descriptions(self):
        first = '<a data-asana-gid="42" data-asana-type="user">@First</a>'
        second = '<a data-asana-type="user" data-asana-gid="43">@Second</a>'
        profile = '<a href="https://app.asana.com/1/1/profile/44" data-asana-dynamic="true">Third</a>'
        for notes, owner in [(f"<strong>Owner:</strong> {first}; {second}", "42"),
                             (f"Author: {first}", "42"),
                             (f"Owner: {second}", "43"),
                             (f"<strong>Author:</strong> {profile}", "44"),
                             (f"<strong>Product Owner:</strong> {second}\n<strong>Author:</strong> {first}", "42")]:
            with self.subTest(notes=notes):
                raw = {"gid": "1", "created_at": "2026-01-01", "html_notes": f"<body>{notes}</body>"}
                self.assertEqual(asana_registry.registry_task(raw, "99").owner_gid, owner)


class NoticeHistoryTests(unittest.TestCase):
    def test_a_notice_to_the_same_owner_in_the_last_four_weeks_counts_as_posted(self):
        def posted(owner, days_ago, text="Wording from an earlier day. Not ready yet? Set a later due date."):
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
