import datetime
import unittest

import rules
from flag_code import PublicSince, Removal
from flag_evidence import (
    FlagMatch, INTERNAL_ONLY, OFF_BY_DEFAULT, OFF_IN_CONFIG, ON_BY_DEFAULT,
    ON_FOR_EVERYONE, ROLLING_OUT,
)
from registry_models import NotifyOwner
from registry_output import plain_text
from registry_test_support import TODAY, FakeFacts, case, task, weeks_ago


ON_FOR_EVERYONE_CUTOFF = weeks_ago(rules.ON_FOR_EVERYONE_WEEKS_BEFORE_NOTICE)
OFF_CUTOFF = weeks_ago(rules.OFF_WEEKS_BEFORE_NOTICE)


def plan(registry_task, matches, facts):
    facts.matched_flags = matches
    return rules.plan_task(registry_task, facts, TODAY)


class TimelineFacts(FakeFacts):
    """The flag is in `state` from `start` on, in `before` until then, and unreadable before `history_from`."""

    def __init__(self, state, start, before=ROLLING_OUT, history_from=None):
        super().__init__()
        self.state, self.start, self.before, self.history_from = state, start, before, history_from

    def state_at(self, flag_case, day):
        if self.history_from and day < self.history_from:
            return None
        return self.state if day >= self.start else self.before


class NoticeDateAndLayoutTests(unittest.TestCase):
    def notice(self, state, facts):
        [action] = plan(task(), [FlagMatch(case(), state)], facts)
        return action

    def test_on_for_everyone_names_the_day_it_started(self):
        start = TODAY - datetime.timedelta(days=200)

        action = self.notice(ON_FOR_EVERYONE, TimelineFacts(ON_FOR_EVERYONE, start))

        self.assertIn(f"on for everyone in the remote config since {start} (28 weeks).", action.html_text)
        self.assertNotIn("at least", action.html_text)
        self.assertEqual(action.order, start)

    def test_a_start_before_the_readable_history_says_at_least(self):
        history_from = TODAY - datetime.timedelta(days=90)

        action = self.notice(OFF_IN_CONFIG,
                             TimelineFacts(OFF_IN_CONFIG, datetime.date(2025, 1, 1), history_from=history_from))

        self.assertIn("has been off since at least ", action.html_text)
        since = datetime.date.fromisoformat(action.html_text.split("at least ")[1][:10])
        self.assertLess(since - history_from, rules.weeks(1))

    def test_no_notice_when_the_state_was_broken_after_the_cutoff(self):
        facts = FakeFacts(history={weeks_ago(30): ON_FOR_EVERYONE, weeks_ago(2): ROLLING_OUT,
                                   TODAY - datetime.timedelta(days=1): ON_FOR_EVERYONE})

        self.assertEqual(plan(task(), [FlagMatch(case(), ON_FOR_EVERYONE)], facts), [])

    def test_no_notice_one_day_after_a_rollout_resumes(self):
        facts = FakeFacts(history={weeks_ago(14): ON_FOR_EVERYONE,
                                   TODAY - datetime.timedelta(days=2): ROLLING_OUT,
                                   TODAY - datetime.timedelta(days=1): ON_FOR_EVERYONE})

        self.assertEqual(plan(task(), [FlagMatch(case(), ON_FOR_EVERYONE)], facts), [])

    def test_a_state_that_flipped_twice_in_a_week_starts_after_the_last_flip(self):
        start = TODAY - datetime.timedelta(days=49)
        facts = FakeFacts(history={TODAY - datetime.timedelta(days=100): ROLLING_OUT,
                                   TODAY - datetime.timedelta(days=52): ON_FOR_EVERYONE,
                                   TODAY - datetime.timedelta(days=51): ROLLING_OUT,
                                   start: ON_FOR_EVERYONE})

        action = self.notice(ON_FOR_EVERYONE, facts)

        self.assertIn(f"since {start} (7 weeks)", action.html_text)

    def test_a_start_over_a_year_ago_says_at_least(self):
        action = self.notice(ON_FOR_EVERYONE, TimelineFacts(ON_FOR_EVERYONE, datetime.date(2020, 1, 1)))

        self.assertIn("since at least ", action.html_text)

    def test_notice_puts_postpone_in_its_own_paragraph(self):
        action = self.notice(ON_FOR_EVERYONE,
                             TimelineFacts(ON_FOR_EVERYONE, TODAY - datetime.timedelta(days=60)))

        state_and_request, postpone = plain_text(action.html_text).split("\n\n")
        self.assertIn("since", state_and_request)
        self.assertIn("Auto Removal", state_and_request)
        self.assertTrue(postpone.startswith(rules.POSTPONE))


class PlanTaskTests(unittest.TestCase):
    def kinds(self, actions):
        return [action.kind for action in actions]

    def test_closes_a_removed_flag_with_the_pr_link(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)

        actions = plan(task(), [], FakeFacts(removal=removal))

        self.assertEqual(self.kinds(actions), ["close"])
        self.assertIn("https://github.com/duckduckgo/apple-browsers/pull/4321", actions[0].html_text)

    def test_reports_a_removal_older_than_the_task_or_outside_the_flag_files(self):
        older = Removal("abc1234567", datetime.date(2025, 12, 1), 4321, in_flag_definition=True)
        elsewhere = Removal("abc1234567", datetime.date(2026, 5, 1), 4321)

        self.assertEqual(self.kinds(plan(task(), [], FakeFacts(removal=older))), ["add to report"])
        self.assertEqual(self.kinds(plan(task(), [], FakeFacts(removal=elsewhere))),
                         ["add to report"])

    def test_shared_task_reports_platforms_that_disagree(self):
        both = [case(gids=["1"]), case(platform="macOS", gids=["1"])]
        disagreeing = [FlagMatch(both[0], ROLLING_OUT), FlagMatch(both[1], ON_FOR_EVERYONE)]

        actions = plan(task(platform=None), disagreeing, FakeFacts())
        agreed = plan(task(platform=None), [FlagMatch(flag, ON_FOR_EVERYONE) for flag in both],
                      FakeFacts(history={ON_FOR_EVERYONE_CUTOFF: ON_FOR_EVERYONE}))

        self.assertEqual(self.kinds(actions), ["add to report"])
        self.assertIn("linked from 2 flags in different states", actions[0].html_text)
        self.assertEqual(self.kinds(agreed), ["notify owner"])

    def test_reports_a_rename_instead_of_closing(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True,
                          renamed_to="newName")

        actions = plan(task(), [], FakeFacts(removal=removal))

        self.assertEqual(self.kinds(actions), ["add to report"])
        self.assertIn("newName", actions[0].html_text)

    def test_unmatched_tasks_wait_a_week(self):
        week_old = task(created=weeks_ago(rules.UNMATCHED_WEEKS_BEFORE_NOTICE))
        older = task(created=weeks_ago(rules.UNMATCHED_WEEKS_BEFORE_NOTICE) - datetime.timedelta(days=1))

        self.assertEqual(plan(week_old, [], FakeFacts()), [])
        self.assertEqual(self.kinds(plan(older, [], FakeFacts())), ["notify owner"])

    def test_on_by_default_notice_after_four_weeks(self):
        since = PublicSince("7.240.0", TODAY - datetime.timedelta(days=60), False,
                            "https://github.com/duckduckgo/apple-browsers/pull/1")
        recent = PublicSince("7.249.0", TODAY - datetime.timedelta(days=9), False, None)
        flag = case(default="enabled")

        actions = plan(task(safety=True), [FlagMatch(flag, ON_BY_DEFAULT)], FakeFacts(since=since))

        self.assertEqual(self.kinds(actions), ["notify owner"])
        self.assertIn('<a data-asana-gid="owner"/>', actions[0].html_text)
        self.assertIn("safety switch", actions[0].html_text)
        self.assertNotIn("cannot be turned off", actions[0].html_text)
        self.assertEqual(plan(task(), [FlagMatch(flag, ON_BY_DEFAULT)], FakeFacts(since=recent)), [])

    def test_permanent_flags_get_no_suggestions(self):
        since = PublicSince("7.240.0", TODAY - datetime.timedelta(days=60), False, None)

        actions = plan(task(is_permanent=True, section="Permanent"),
                       [FlagMatch(case(default="enabled"), ON_BY_DEFAULT)], FakeFacts(since=since))

        self.assertEqual(actions, [])

    def test_off_notice_only_when_off_at_the_cutoff(self):
        def kinds_for(history):
            return self.kinds(plan(task(), [FlagMatch(case(), OFF_IN_CONFIG)], FakeFacts(history=history)))

        self.assertEqual(kinds_for({OFF_CUTOFF: OFF_BY_DEFAULT, TODAY: ON_FOR_EVERYONE}), ["notify owner"])
        self.assertEqual(kinds_for({OFF_CUTOFF: ON_FOR_EVERYONE, TODAY: OFF_IN_CONFIG}), [])
        self.assertEqual(kinds_for({}), [])

    def test_field_hygiene_and_platform(self):
        actions = plan(task(is_permanent=None, platform=None, section="For review"),
                       [FlagMatch(case(), INTERNAL_ONLY)], FakeFacts())
        conflict = plan(task(is_permanent=True, section="Temporary"), [FlagMatch(case(), INTERNAL_ONLY)], FakeFacts())

        self.assertEqual(self.kinds(actions), ["add to report", "set platform"])
        self.assertEqual(self.kinds(conflict), ["add to report"])

    def test_unset_is_permanent_follows_the_section(self):
        for section, kind in (("Temporary", "set Is permanent to False"), ("Permanent", "set Is permanent to True")):
            with self.subTest(section):
                actions = plan(task(is_permanent=None, section=section),
                               [FlagMatch(case(), INTERNAL_ONLY)], FakeFacts())

                self.assertEqual(self.kinds(actions), [kind])

    def test_unset_is_permanent_on_a_safety_switch_counts_as_temporary(self):
        for section, kind in (("For review", "set Is permanent to False"), ("Permanent", "set Is permanent to True")):
            with self.subTest(section):
                actions = plan(task(is_permanent=None, section=section, safety=True),
                               [FlagMatch(case(), INTERNAL_ONLY)], FakeFacts())

                self.assertEqual(self.kinds(actions), [kind])

    def test_notices_point_to_auto_removal_and_stop_once_it_is_set(self):
        since = PublicSince("7.240.0", TODAY - datetime.timedelta(days=60), False, None)
        for state in (ON_BY_DEFAULT, ON_FOR_EVERYONE, OFF_IN_CONFIG):
            with self.subTest(state):
                facts = FakeFacts(since=since, history={OFF_CUTOFF: state})
                flag = case(default="enabled" if state == ON_BY_DEFAULT else "disabled")
                [action] = plan(task(), [FlagMatch(flag, state)], facts)

                self.assertIn("pick an Auto Removal option", action.html_text)
                self.assertIn("Is permanent: True", action.html_text)
                self.assertEqual(plan(task(auto_removal=True), [FlagMatch(flag, state)], facts), [])

    def test_unmatched_notice_offers_to_postpone(self):
        [action] = plan(task(), [], FakeFacts())

        self.assertIn("Set a later due date", action.html_text)

    def test_on_for_everyone_waits_four_weeks_at_full_rollout(self):
        def kinds_for(history):
            return self.kinds(plan(task(), [FlagMatch(case(), ON_FOR_EVERYONE)], FakeFacts(history=history)))

        self.assertEqual(kinds_for({ON_FOR_EVERYONE_CUTOFF: ON_FOR_EVERYONE, TODAY: ROLLING_OUT}),
                         ["notify owner"])
        self.assertEqual(kinds_for({ON_FOR_EVERYONE_CUTOFF: ROLLING_OUT, TODAY: ON_FOR_EVERYONE}), [])
        self.assertEqual(kinds_for({}), [])

    def test_platform_is_set_when_every_match_is_on_one_platform(self):
        both_ios = [case("first", gids=["1"]), case("second", gids=["1"])]

        actions = plan(task(platform=None), [FlagMatch(flag, INTERNAL_ONLY) for flag in both_ios], FakeFacts())

        self.assertEqual([(action.kind, action.platform) for action in actions], [("set platform", "iOS")])

    def test_auto_removal_stops_the_disagreement_report_too(self):
        both = [case(gids=["1"]), case(platform="macOS", gids=["1"])]
        disagreeing = [FlagMatch(both[0], ROLLING_OUT), FlagMatch(both[1], ON_FOR_EVERYONE)]

        actions = plan(task(platform=None, auto_removal=True), disagreeing, FakeFacts())

        self.assertEqual(actions, [])

    def test_a_task_being_completed_gets_no_field_report_lines(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)

        actions = plan(task(is_permanent=None), [], FakeFacts(removal=removal))

        self.assertEqual([action.kind for action in actions], ["close"])

    def test_an_ambiguous_rename_is_reported_not_closed(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True,
                          added_flags=("newA", "newB"))

        actions = plan(task(), [], FakeFacts(removal=removal))

        self.assertEqual(self.kinds(actions), ["add to report"])
        self.assertIn("newA", actions[0].html_text)


class SelectNoticesTests(unittest.TestCase):
    def test_oldest_first_one_per_owner_and_none_recently_reviewed(self):
        tasks = {
            "1": task("1"), "2": task("2"), "3": task("3", owner="b", last_reviewed=TODAY - datetime.timedelta(days=10)),
            "4": task("4", owner="c"), "5": task("5", owner="d"),
        }
        newest_first = [NotifyOwner(gid, "f", None, "", tasks[gid].owner_gid,
                                  datetime.date(2026, 1, int(gid))) for gid in reversed(list(tasks))]

        sent, held = rules.select_notices(newest_first, tasks, TODAY)

        self.assertEqual([action.task_gid for action in sent], ["1", "4", "5"])
        self.assertEqual(sorted(action.task_gid for action in held), ["2", "3"])

    def test_none_until_four_weeks_past_the_due_date(self):
        due_date = rules.weeks(rules.WEEKS_AFTER_DUE_DATE)
        tasks = {
            "1": task("1", owner="a", due_on=TODAY + datetime.timedelta(days=30)),
            "2": task("2", owner="b", due_on=TODAY - due_date + datetime.timedelta(days=1)),
            "3": task("3", owner="c", due_on=TODAY - due_date),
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

        self.assertEqual((len(sent), len(held)), (30, 10))

    def test_notices_without_an_owner_are_held(self):
        tasks = {"1": task("1", owner=None)}
        notices = [NotifyOwner("1", "f", None, "", owner_gid=None, order=TODAY)]

        sent, held = rules.select_notices(notices, tasks, TODAY)

        self.assertEqual((sent, held), ([], notices))
