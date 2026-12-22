import datetime
import unittest

import rules
from flag_code import PublicSince, Removal
from flag_evidence import (
    FlagMatch, INTERNAL_ONLY, OFF_BY_DEFAULT, OFF_IN_CONFIG, ON_BY_DEFAULT,
    ON_FOR_EVERYONE, ROLLING_OUT,
)
from registry_models import NotifyOwner, SetPermanence
from registry_test_support import TODAY, FakeFacts, case, days_ago, task


def plan(registry_task, matches, facts):
    facts.matched_flags = matches
    return rules.plan_task(registry_task, facts, TODAY)


class NoticeDateAndLayoutTests(unittest.TestCase):
    def notice(self, state, facts):
        [action] = plan(task(), [FlagMatch(case(), state)], facts)
        return action

    def test_on_for_everyone_names_the_day_it_started(self):
        start = days_ago(200)
        facts = FakeFacts(history={days_ago(210): ROLLING_OUT, start: ON_FOR_EVERYONE})

        action = self.notice(ON_FOR_EVERYONE, facts)

        self.assertIn(f"on for everyone in the remote config since {start} (28 weeks).", action.html_text)
        self.assertEqual(action.order, start)

    def test_unreadable_or_limited_history_gives_a_lower_bound(self):
        for age, minimum_days in ((90, 84), (800, 364)):
            with self.subTest(age=age):
                action = self.notice(OFF_IN_CONFIG, FakeFacts(history={days_ago(age): OFF_IN_CONFIG}))

                self.assertIn("has been off since at least ", action.html_text)
                self.assertIn(f"at least {action.order}", action.html_text)
                self.assertGreaterEqual(action.order, days_ago(age))
                self.assertLessEqual(action.order, days_ago(minimum_days))

    def test_a_one_day_interruption_resets_the_rollout_clock(self):
        facts = FakeFacts(history={days_ago(90): ON_FOR_EVERYONE, days_ago(2): ROLLING_OUT,
                                   days_ago(1): ON_FOR_EVERYONE})

        self.assertEqual(plan(task(), [FlagMatch(case(), ON_FOR_EVERYONE)], facts), [])

    def test_a_state_that_flipped_twice_in_a_week_starts_after_the_last_flip(self):
        start = days_ago(49)
        facts = FakeFacts(history={days_ago(100): ROLLING_OUT,
                                   days_ago(52): ON_FOR_EVERYONE,
                                   days_ago(51): ROLLING_OUT,
                                   start: ON_FOR_EVERYONE})

        action = self.notice(ON_FOR_EVERYONE, facts)

        self.assertIn(f"since {start} (7 weeks)", action.html_text)

    def test_a_short_break_long_ago_starts_the_run_after_it(self):
        start = days_ago(85)
        facts = FakeFacts(history={days_ago(200): OFF_IN_CONFIG, days_ago(87): ROLLING_OUT, start: OFF_IN_CONFIG})

        action = self.notice(OFF_IN_CONFIG, facts)

        self.assertIn(f"has been off since {start} (12 weeks", action.html_text)


class PlanTaskTests(unittest.TestCase):
    def kinds(self, actions):
        return [action.kind for action in actions]

    def test_closes_a_removed_flag_with_the_pr_link_and_skips_field_repairs(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)

        actions = plan(task(is_permanent=None), [], FakeFacts(removal=removal))

        self.assertEqual(self.kinds(actions), ["close"])
        self.assertIn("https://github.com/duckduckgo/apple-browsers/pull/4321", actions[0].html_text)

    def test_reports_a_removal_older_than_the_task_or_outside_the_flag_files(self):
        older = Removal("abc1234567", datetime.date(2025, 12, 1), 4321, in_flag_definition=True)
        elsewhere = Removal("abc1234567", datetime.date(2026, 5, 1), 4321)

        self.assertEqual(self.kinds(plan(task(), [], FakeFacts(removal=older))), ["add to report"])
        self.assertEqual(self.kinds(plan(task(), [], FakeFacts(removal=elsewhere))), ["add to report"])

    def test_shared_task_reports_platforms_that_disagree(self):
        both = [case(gids=["1"]), case(platform="macOS", gids=["1"])]
        disagreeing = [FlagMatch(both[0], ROLLING_OUT), FlagMatch(both[1], ON_FOR_EVERYONE)]

        actions = plan(task(platform=None), disagreeing, FakeFacts())
        agreed = plan(task(platform=None), [FlagMatch(flag, ON_FOR_EVERYONE) for flag in both],
                      FakeFacts(history={days_ago(28): ON_FOR_EVERYONE}))

        self.assertEqual(self.kinds(actions), ["add to report"])
        self.assertIn("linked from 2 flags in different states", actions[0].html_text)
        self.assertEqual(self.kinds(agreed), ["notify owner"])
        self.assertEqual(plan(task(platform=None, auto_removal=True), disagreeing, FakeFacts()), [])

    def test_reports_a_rename_instead_of_closing(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True,
                          renamed_to="newName")

        actions = plan(task(), [], FakeFacts(removal=removal))

        self.assertEqual(self.kinds(actions), ["add to report"])
        self.assertIn("newName", actions[0].html_text)

    def test_unmatched_tasks_wait_a_week(self):
        self.assertEqual(plan(task(created=days_ago(7)), [], FakeFacts()), [])

        actions = plan(task(created=days_ago(8)), [], FakeFacts())

        self.assertEqual(self.kinds(actions), ["notify owner"])
        self.assertIn("Set a later due date", actions[0].html_text)

    def test_on_by_default_notice_after_four_weeks(self):
        since = PublicSince("7.240.0", days_ago(29), False,
                            "https://github.com/duckduckgo/apple-browsers/pull/1")
        recent = PublicSince("7.249.0", days_ago(28), False, None)
        flag = case(default="enabled")

        actions = plan(task(safety=True), [FlagMatch(flag, ON_BY_DEFAULT)], FakeFacts(since=since))

        self.assertEqual(self.kinds(actions), ["notify owner"])
        self.assertIn('<a data-asana-gid="owner"/>', actions[0].html_text)
        self.assertIn("<code>someFlag</code> on iOS", actions[0].html_text)
        self.assertIn(since.change_url, actions[0].html_text)
        self.assertIn("safety switch", actions[0].html_text)
        self.assertEqual(plan(task(), [FlagMatch(flag, ON_BY_DEFAULT)], FakeFacts(since=recent)), [])

    def test_permanent_flags_get_no_suggestions(self):
        since = PublicSince("7.240.0", days_ago(60), False, None)

        actions = plan(task(is_permanent=True, section="Permanent"),
                       [FlagMatch(case(default="enabled"), ON_BY_DEFAULT)], FakeFacts(since=since))

        self.assertEqual(actions, [])

    def test_notices_require_four_weeks_of_full_rollout_or_eight_weeks_off(self):
        for state, previous, days in ((ON_FOR_EVERYONE, ON_FOR_EVERYONE, 28), (OFF_IN_CONFIG, OFF_BY_DEFAULT, 56)):
            with self.subTest(state=state):
                matches = [FlagMatch(case(), state)]
                ready = FakeFacts(history={days_ago(days): previous})
                too_recent = FakeFacts(history={days_ago(days): ROLLING_OUT, days_ago(days - 1): previous})

                self.assertEqual(self.kinds(plan(task(), matches, ready)), ["notify owner"])
                self.assertEqual(plan(task(), matches, too_recent), [])
                self.assertEqual(plan(task(), matches, FakeFacts()), [])

    def test_field_hygiene_and_platform(self):
        actions = plan(task(is_permanent=None, platform=None, section="For review"),
                       [FlagMatch(case(), INTERNAL_ONLY)], FakeFacts())
        conflict = plan(task(is_permanent=True, section="Temporary"), [FlagMatch(case(), INTERNAL_ONLY)], FakeFacts())

        self.assertEqual(self.kinds(actions), ["add to report", "set platform"])
        self.assertEqual(self.kinds(conflict), ["add to report"])

    def test_empty_permanence_follows_section_and_safety_switch(self):
        for section, safety, permanent in (("Temporary", None, False), ("Permanent", None, True),
                                           ("For review", True, False), ("Permanent", True, True)):
            with self.subTest(section=section, safety=safety):
                entry = task(is_permanent=None, section=section, safety=safety)
                actions = plan(entry, [FlagMatch(case(), INTERNAL_ONLY)], FakeFacts())

                self.assertEqual(actions, [SetPermanence("1", "someFlag", "iOS", permanent)])

    def test_notices_point_to_auto_removal_and_stop_once_it_is_set(self):
        since = PublicSince("7.240.0", days_ago(60), False, None)
        for state in (ON_BY_DEFAULT, ON_FOR_EVERYONE, OFF_IN_CONFIG):
            with self.subTest(state):
                facts = FakeFacts(since=since, history={days_ago(56): state})
                flag = case(default="enabled" if state == ON_BY_DEFAULT else "disabled")
                [action] = plan(task(), [FlagMatch(flag, state)], facts)

                request, postpone = action.html_text.split("\n\n")
                self.assertNotIn("safety switch", request)
                self.assertNotIn("turned on by default in", request)
                self.assertIn("pick an Auto Removal option", request)
                self.assertIn("Set a later due date", postpone)
                self.assertIn("Is permanent: True", postpone)
                self.assertEqual(plan(task(auto_removal=True), [FlagMatch(flag, state)], facts), [])

    def test_platform_is_set_when_every_match_is_on_one_platform(self):
        both_ios = [case("first", gids=["1"]), case("second", gids=["1"])]

        actions = plan(task(platform=None), [FlagMatch(flag, INTERNAL_ONLY) for flag in both_ios], FakeFacts())

        self.assertEqual([(action.kind, action.platform) for action in actions], [("set platform", "iOS")])

    def test_an_ambiguous_rename_is_reported_not_closed(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True,
                          added_flags=("newA", "newB"))

        actions = plan(task(), [], FakeFacts(removal=removal))

        self.assertEqual(self.kinds(actions), ["add to report"])
        self.assertIn("newA", actions[0].html_text)


class SelectNoticesTests(unittest.TestCase):
    def test_oldest_eligible_notice_per_owner_after_four_weeks_since_review(self):
        tasks = {
            "1": task("1"), "2": task("2"),
            "3": task("3", owner="b", last_reviewed=days_ago(27)),
            "4": task("4", owner="c", last_reviewed=days_ago(28)),
            "5": task("5", owner="d"), "6": task("6", owner=None),
        }
        newest_first = [NotifyOwner(gid, "f", None, "", tasks[gid].owner_gid,
                                  datetime.date(2026, 1, int(gid))) for gid in reversed(list(tasks))]

        sent, held = rules.select_notices(newest_first, tasks, TODAY)

        self.assertEqual([action.task_gid for action in sent], ["1", "4", "5"])
        self.assertEqual(sorted(action.task_gid for action in held), ["2", "3", "6"])

    def test_none_until_four_weeks_past_the_due_date(self):
        tasks = {
            "1": task("1", owner="a", due_on=TODAY + datetime.timedelta(days=30)),
            "2": task("2", owner="b", due_on=days_ago(27)),
            "3": task("3", owner="c", due_on=days_ago(28)),
            "4": task("4", owner="d"),
        }
        notices = [NotifyOwner(gid, "f", None, "", tasks[gid].owner_gid, TODAY) for gid in tasks]

        sent, held = rules.select_notices(notices, tasks, TODAY)

        self.assertEqual(sorted(action.task_gid for action in sent), ["3", "4"])
        self.assertEqual(sorted(action.task_gid for action in held), ["1", "2"])

    def test_at_most_thirty_notices_per_run(self):
        tasks = {str(gid): task(str(gid), owner=f"owner{gid}") for gid in range(40)}
        notices = [NotifyOwner(gid, "f", None, "", tasks[gid].owner_gid, TODAY) for gid in tasks]

        sent, held = rules.select_notices(notices, tasks, TODAY)

        self.assertEqual(sent, notices[:30])
        self.assertEqual(held, notices[30:])
