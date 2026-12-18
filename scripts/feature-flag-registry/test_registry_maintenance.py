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
         is_permanent=False, platform="iOS", owner="owner", last_reviewed=None, auto_removal=False, safety=None,
         due_on=None):
    return rules.RegistryTask(gid, name, section, created, is_permanent, safety, platform, auto_removal, owner,
                              last_reviewed, due_on)


def weeks_ago(count):
    return TODAY - rules.weeks(count)


ON_FOR_EVERYONE_CUTOFF = weeks_ago(rules.ON_FOR_EVERYONE_WEEKS_BEFORE_NOTICE)
OFF_CUTOFF = weeks_ago(rules.OFF_WEEKS_BEFORE_NOTICE)


class FakeFacts:
    """`history` maps a day to the state the flag changed to that day, unknown before the first one.

    `mentioned` holds names found in public code.
    """

    cases = {"iOS": {}, "macOS": {}}
    subfeature_keys = {}

    def __init__(self, since=None, history=None, mentioned=(), removal=None):
        self.since, self.history, self.mentioned, self._removal = since, history or {}, set(mentioned), removal

    def public_since(self, platform, name):
        return self.since

    def state_at(self, flag_case, day):
        changes = [change for change in sorted(self.history) if change <= day]
        return self.history[changes[-1]] if changes else None

    def mentioned_in_code(self, name):
        return name in self.mentioned

    def removal(self, name, platform):
        return self._removal


class TimelineFacts(FakeFacts):
    """The flag is in `state` from `start` on, in `before` until then, and unreadable before `history_from`."""

    def __init__(self, state, start, before=rules.ROLLING_OUT, history_from=None):
        super().__init__()
        self.state, self.start, self.before, self.history_from = state, start, before, history_from

    def state_at(self, flag_case, day):
        if self.history_from and day < self.history_from:
            return None
        return self.state if day >= self.start else self.before


class NoticeDateAndLayoutTests(unittest.TestCase):
    def notice(self, state, facts):
        [action] = rules.plan_task(task(), [case()], [state], facts, TODAY)
        return action

    def test_on_for_everyone_names_the_day_it_started(self):
        start = TODAY - datetime.timedelta(days=200)

        action = self.notice(rules.ON_FOR_EVERYONE, TimelineFacts(rules.ON_FOR_EVERYONE, start))

        self.assertIn(f"on for everyone in the remote config since {start} (28 weeks).", action.html_text)
        self.assertNotIn("at least", action.html_text)
        self.assertEqual(action.order, start)

    def test_a_start_before_the_readable_history_says_at_least(self):
        history_from = TODAY - datetime.timedelta(days=90)

        action = self.notice(rules.OFF_IN_CONFIG,
                             TimelineFacts(rules.OFF_IN_CONFIG, datetime.date(2025, 1, 1), history_from=history_from))

        self.assertIn("has been off since at least ", action.html_text)
        since = datetime.date.fromisoformat(action.html_text.split("at least ")[1][:10])
        self.assertLess(since - history_from, rules.weeks(1))

    def test_no_notice_when_the_state_was_broken_after_the_cutoff(self):
        facts = FakeFacts(history={weeks_ago(30): rules.ON_FOR_EVERYONE, weeks_ago(2): rules.ROLLING_OUT,
                                   TODAY - datetime.timedelta(days=1): rules.ON_FOR_EVERYONE})

        self.assertEqual(rules.plan_task(task(), [case()], [rules.ON_FOR_EVERYONE], facts, TODAY), [])

    def test_no_notice_one_day_after_a_rollout_resumes(self):
        facts = FakeFacts(history={weeks_ago(14): rules.ON_FOR_EVERYONE,
                                   TODAY - datetime.timedelta(days=2): rules.ROLLING_OUT,
                                   TODAY - datetime.timedelta(days=1): rules.ON_FOR_EVERYONE})

        self.assertEqual(rules.plan_task(task(), [case()], [rules.ON_FOR_EVERYONE], facts, TODAY), [])

    def test_a_state_that_flipped_twice_in_a_week_starts_after_the_last_flip(self):
        start = TODAY - datetime.timedelta(days=49)
        facts = FakeFacts(history={TODAY - datetime.timedelta(days=100): rules.ROLLING_OUT,
                                   TODAY - datetime.timedelta(days=52): rules.ON_FOR_EVERYONE,
                                   TODAY - datetime.timedelta(days=51): rules.ROLLING_OUT,
                                   start: rules.ON_FOR_EVERYONE})

        action = self.notice(rules.ON_FOR_EVERYONE, facts)

        self.assertIn(f"since {start} (7 weeks)", action.html_text)

    def test_a_start_over_a_year_ago_says_at_least(self):
        action = self.notice(rules.ON_FOR_EVERYONE, TimelineFacts(rules.ON_FOR_EVERYONE, datetime.date(2020, 1, 1)))

        self.assertIn("since at least ", action.html_text)

    def test_notice_puts_postpone_in_its_own_paragraph(self):
        action = self.notice(rules.ON_FOR_EVERYONE,
                             TimelineFacts(rules.ON_FOR_EVERYONE, TODAY - datetime.timedelta(days=60)))

        state_and_request, postpone = rules.plain_text(action.html_text).split("\n\n")
        self.assertIn("since", state_and_request)
        self.assertIn("Auto Removal", state_and_request)
        self.assertTrue(postpone.startswith(rules.POSTPONE))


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

    def test_shared_task_reports_platforms_that_disagree(self):
        both = [case(gids=["1"]), case(platform="macOS", gids=["1"])]

        actions = rules.plan_task(task(platform=None), both, [rules.ROLLING_OUT, rules.ON_FOR_EVERYONE], FakeFacts(),
                                  TODAY)
        agreed = rules.plan_task(task(platform=None), both, [rules.ON_FOR_EVERYONE] * 2,
                                 FakeFacts(history={ON_FOR_EVERYONE_CUTOFF: rules.ON_FOR_EVERYONE}), TODAY)

        self.assertEqual(self.kinds(actions), [rules.REPORT])
        self.assertIn("linked from 2 flags in different states", actions[0].html_text)
        self.assertEqual(self.kinds(agreed), [rules.NOTIFY])

    def test_reports_a_rename_instead_of_closing(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True,
                          renamed_to="newName")

        actions = rules.plan_task(task(), [], [], FakeFacts(removal=removal), TODAY)

        self.assertEqual(self.kinds(actions), [rules.REPORT])
        self.assertIn("newName", actions[0].html_text)

    def test_unmatched_tasks_wait_a_week(self):
        week_old = task(created=weeks_ago(rules.UNMATCHED_WEEKS_BEFORE_NOTICE))
        older = task(created=weeks_ago(rules.UNMATCHED_WEEKS_BEFORE_NOTICE) - datetime.timedelta(days=1))

        self.assertEqual(rules.plan_task(week_old, [], [], FakeFacts(), TODAY), [])
        self.assertEqual(self.kinds(rules.plan_task(older, [], [], FakeFacts(), TODAY)), [rules.NOTIFY])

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

    def test_off_notice_only_when_off_at_the_cutoff(self):
        def plan(history):
            return self.kinds(rules.plan_task(task(), [case()], [rules.OFF_IN_CONFIG], FakeFacts(history=history),
                                              TODAY))

        self.assertEqual(plan({OFF_CUTOFF: rules.OFF_BY_DEFAULT, TODAY: rules.ON_FOR_EVERYONE}), [rules.NOTIFY])
        self.assertEqual(plan({OFF_CUTOFF: rules.ON_FOR_EVERYONE, TODAY: rules.OFF_IN_CONFIG}), [])
        self.assertEqual(plan({}), [])

    def test_field_hygiene_and_platform(self):
        actions = rules.plan_task(task(is_permanent=None, platform=None, section="For review"), [case()],
                                  [rules.INTERNAL_ONLY], FakeFacts(), TODAY)
        conflict = rules.plan_task(task(is_permanent=True, section="Temporary"), [case()], [rules.INTERNAL_ONLY],
                                   FakeFacts(), TODAY)

        self.assertEqual(self.kinds(actions), [rules.REPORT, rules.SET_PLATFORM])
        self.assertEqual(self.kinds(conflict), [rules.REPORT])

    def test_unset_is_permanent_follows_the_section(self):
        for section, kind in (("Temporary", rules.SET_TEMPORARY), ("Permanent", rules.SET_PERMANENT)):
            with self.subTest(section):
                actions = rules.plan_task(task(is_permanent=None, section=section), [case()], [rules.INTERNAL_ONLY],
                                          FakeFacts(), TODAY)

                self.assertEqual(self.kinds(actions), [kind])

    def test_unset_is_permanent_on_a_safety_switch_counts_as_temporary(self):
        for section, kind in (("For review", rules.SET_TEMPORARY), ("Permanent", rules.SET_PERMANENT)):
            with self.subTest(section):
                actions = rules.plan_task(task(is_permanent=None, section=section, safety=True), [case()],
                                          [rules.INTERNAL_ONLY], FakeFacts(), TODAY)

                self.assertEqual(self.kinds(actions), [kind])

    def test_notices_point_to_auto_removal_and_stop_once_it_is_set(self):
        since = PublicSince("7.240.0", TODAY - datetime.timedelta(days=60), False, None)
        for state in (rules.ON_BY_DEFAULT, rules.ON_FOR_EVERYONE, rules.OFF_IN_CONFIG):
            with self.subTest(state):
                facts = FakeFacts(since=since, history={OFF_CUTOFF: state})
                flag = case(default="enabled" if state == rules.ON_BY_DEFAULT else "disabled")
                [action] = rules.plan_task(task(), [flag], [state], facts, TODAY)

                self.assertIn("pick an Auto Removal option", action.html_text)
                self.assertIn("Is permanent: True", action.html_text)
                self.assertEqual(rules.plan_task(task(auto_removal=True), [flag], [state], facts, TODAY), [])

    def test_unmatched_notice_offers_to_postpone(self):
        [action] = rules.plan_task(task(), [], [], FakeFacts(), TODAY)

        self.assertIn("Set a later due date", action.html_text)

    def test_on_for_everyone_waits_four_weeks_at_full_rollout(self):
        def plan(history):
            return self.kinds(rules.plan_task(task(), [case()], [rules.ON_FOR_EVERYONE], FakeFacts(history=history),
                                              TODAY))

        self.assertEqual(plan({ON_FOR_EVERYONE_CUTOFF: rules.ON_FOR_EVERYONE, TODAY: rules.ROLLING_OUT}),
                         [rules.NOTIFY])
        self.assertEqual(plan({ON_FOR_EVERYONE_CUTOFF: rules.ROLLING_OUT, TODAY: rules.ON_FOR_EVERYONE}), [])
        self.assertEqual(plan({}), [])


class SelectNoticesTests(unittest.TestCase):
    def test_oldest_first_one_per_owner_and_none_recently_reviewed(self):
        tasks = {
            "1": task("1"), "2": task("2"), "3": task("3", owner="b", last_reviewed=TODAY - datetime.timedelta(days=10)),
            "4": task("4", owner="c"), "5": task("5", owner="d"),
        }
        newest_first = [rules.Action(rules.NOTIFY, gid, "f", owner_gid=tasks[gid].owner_gid,
                                     order=datetime.date(2026, 1, int(gid))) for gid in reversed(list(tasks))]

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
        notices = [rules.Action(rules.NOTIFY, gid, "f", owner_gid=tasks[gid].owner_gid) for gid in tasks]

        sent, held = rules.select_notices(notices, tasks, TODAY)

        self.assertEqual(sorted(action.task_gid for action in sent), ["3", "4"])
        self.assertEqual(sorted(action.task_gid for action in held), ["1", "2"])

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


class PrivacyConfigHistoryTests(unittest.TestCase):
    LAYOUTS = {
        "single override file": ("aiChat", {
            "features/ai-chat.json": '{"state": "enabled", "features": {"sub": {"state": "disabled"}}}',
            "overrides/ios-override.json": '{"features": {"aiChat": {"features": {"sub": {"state": "enabled"}}}}}',
        }),
        "one jsonc file per feature": ("iOSBrowserConfig", {
            "features/iOS-browser-config.jsonc": '{"state": "enabled", "features": {"sub": {"state": "disabled"}}}',
            "overrides/ios-override.jsonc": '{"unprotectedTemporary": []}',
            "overrides/ios/iOS-browser-config.jsonc": '{\n  // note\n  "features": {"sub": {"state": "enabled"}}\n}',
        }),
    }

    def test_reads_both_override_layouts(self):
        for layout, (feature_key, files) in self.LAYOUTS.items():
            with self.subTest(layout), tempfile.TemporaryDirectory() as repo:
                for path, text in files.items():
                    Path(repo, path).parent.mkdir(parents=True, exist_ok=True)
                    Path(repo, path).write_text(text)
                subprocess.run(["git", "-C", repo, "init", "-q"], check=True)
                subprocess.run(["git", "-C", repo, "add", "-A"], check=True)
                subprocess.run(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q",
                                "--no-gpg-sign", "-m", "config"],
                               check=True, env={**os.environ, "GIT_COMMITTER_DATE": "2026-01-01T00:00:00"})

                state = remote_config.PrivacyConfigHistory(repo).state_at("iOS", (feature_key, "sub"), TODAY)

                self.assertEqual(state, RemoteState("enabled", "enabled"))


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


class RecordingAsana:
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

    def project_owner_gid(self):
        return "project-owner"

    def task(self, gid):
        return {"html_notes": ""}

    def stories(self, task_gid):
        return self.stored_stories.get(task_gid, [])

    def reopen(self, task_gid):
        """A person marks the task incomplete."""
        story = rules.Story(rules.MARKED_INCOMPLETE, "", "", datetime.date.today())
        self.stored_stories.setdefault(task_gid, []).append(story)

    def enum_option_gids(self, field_gid):
        if field_gid == asana_registry.IS_PERMANENT_FIELD_GID:
            return {"True": "true-option", "False": "false-option"}
        return {"iOS": "ios-option", "macOS": "macos-option"}

    def comment(self, task_gid, html_text):
        self.writes.append(("comment", task_gid))
        # Asana stores the mention as a link that reads as the person's name.
        stored_html = html_text.replace('<a data-asana-gid="owner"/>',
                                        '<a data-asana-gid="owner" data-asana-type="user">@Owner</a>')
        comment = rules.Story(rules.COMMENT_ADDED, rules.plain_text(stored_html), stored_html, datetime.date.today())
        self.stored_stories.setdefault(task_gid, []).append(comment)

    def complete(self, task_gid):
        self.writes.append(("complete", task_gid))
        self.fail_if_asked("complete")

    def set_custom_fields(self, task_gid, values):
        self.writes.append(("set_custom_fields", task_gid))
        self.field_values.append(values)
        self.fail_if_asked("set_custom_fields")

    def set_description(self, task_gid, html_notes):
        self.writes.append(("set_description", task_gid))


class FactsStateAtTests(unittest.TestCase):
    def test_a_minimum_version_before_the_oldest_public_tag_read_is_unknown(self):
        facts = registry_maintenance.Facts.__new__(registry_maintenance.Facts)
        facts.code = mock.Mock()
        facts.code.case_at.return_value = case(source="feature.sub")
        facts.code.latest_public_version.return_value = None
        facts.history = mock.Mock()
        facts.history.state_at.return_value = RemoteState("enabled", "enabled", min_version="7.200.0")
        facts.subfeature_keys = {"feature.sub": ("feature", "sub")}

        self.assertIsNone(facts.state_at(case(source="feature.sub"), TODAY - rules.weeks(40)))


class LocalReportTests(unittest.TestCase):
    def test_a_notice_with_paragraphs_stays_in_one_table_row(self):
        action = rules.Action(rules.NOTIFY, "1", "f", html_text="<body>State.\n\nNot ready yet?</body>")
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "report.md")
            registry_maintenance.write_local_report(path, [action], [])
            rows = Path(path).read_text().splitlines()

        self.assertEqual(len(rows), 3)
        self.assertIn("State.<br><br>Not ready yet?", rows[2])


class ExecuteTests(unittest.TestCase):
    def test_is_permanent_is_written_with_the_matching_option(self):
        asana = RecordingAsana()
        actions = [rules.Action(rules.SET_TEMPORARY, "1", "f"), rules.Action(rules.SET_PERMANENT, "2", "g")]

        registry_maintenance.execute(asana, actions, TODAY, dry_run=False)

        field = asana_registry.IS_PERMANENT_FIELD_GID
        self.assertEqual(asana.field_values, [{field: "false-option"}, {field: "true-option"}])


class MainRunTests(unittest.TestCase):
    """Runs `main()` end to end with Asana, the flag code and the remote config replaced by fakes."""

    def run_main(self, tasks, facts, env, asana=None, load_tasks=None):
        asana = asana or RecordingAsana()
        load_tasks = load_tasks or mock.Mock(return_value=tasks)
        with mock.patch.dict(os.environ, {"ASANA_PAT": "test", **env}, clear=True), \
                mock.patch.object(registry_maintenance, "AsanaClient", return_value=asana), \
                mock.patch.object(registry_maintenance, "FlagCode"), \
                mock.patch.object(registry_maintenance, "PrivacyConfigHistory"), \
                mock.patch.object(registry_maintenance, "fetch_config", return_value={}), \
                mock.patch.object(registry_maintenance, "Facts", return_value=facts), \
                mock.patch.object(registry_maintenance, "load_tasks", load_tasks), \
                self.assertLogs("feature-flag-registry", "INFO") as logs:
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

    def test_fallback_owner_defaults_to_the_registry_project_owner(self):
        load_tasks = mock.Mock(return_value=[])

        self.run_main([], FakeFacts(), {}, load_tasks=load_tasks)

        self.assertEqual(load_tasks.call_args.args[2], "project-owner")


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


class ReviewFixTests(unittest.TestCase):
    def kinds(self, actions):
        return [action.kind for action in actions]

    def test_titles_take_only_a_platform_suffix(self):
        self.assertTrue(rules.is_flag_task(task(name="Feature flag: retired (macOS)")))
        draft = task(name="Feature flag: retired (draft)")

        self.assertFalse(rules.is_flag_task(draft))
        self.assertTrue(rules.needs_rename(draft))

    def test_platform_is_set_when_every_match_is_on_one_platform(self):
        both_ios = [case("first", gids=["1"]), case("second", gids=["1"])]

        actions = rules.plan_task(task(platform=None), both_ios, [rules.INTERNAL_ONLY] * 2, FakeFacts(), TODAY)

        self.assertEqual([(action.kind, action.platform) for action in actions], [(rules.SET_PLATFORM, "iOS")])

    def test_auto_removal_stops_the_disagreement_report_too(self):
        both = [case(gids=["1"]), case(platform="macOS", gids=["1"])]

        actions = rules.plan_task(task(platform=None, auto_removal=True), both,
                                  [rules.ROLLING_OUT, rules.ON_FOR_EVERYONE], FakeFacts(), TODAY)

        self.assertEqual(actions, [])

    def test_notices_without_an_owner_are_held(self):
        tasks = {"1": task("1", owner=None)}
        notices = [rules.Action(rules.NOTIFY, "1", "f", owner_gid=None)]

        sent, held = rules.select_notices(notices, tasks, TODAY)

        self.assertEqual((sent, held), ([], notices))

    def test_a_notice_to_the_same_owner_in_the_last_four_weeks_counts_as_posted(self):
        def posted(owner, days_ago, text=f"Wording from an earlier day. {rules.POSTPONE}."):
            return rules.Story(rules.COMMENT_ADDED, text, f'<body><a data-asana-gid="{owner}">@Someone</a> {text}</body>',
                               TODAY - datetime.timedelta(days=days_ago))

        action = rules.Action(rules.NOTIFY, "1", "f", owner_gid="owner")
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
                self.assertEqual(rules.notice_already_posted(action, comments, TODAY), expected)

    def test_the_platform_suffix_in_a_title_is_read_in_any_case(self):
        self.assertEqual(task(name="Feature flag: someFlag (macos)", platform=None).platform_hint, "macOS")

    def test_a_task_being_completed_gets_no_field_report_lines(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True)

        actions = rules.plan_task(task(is_permanent=None), [], [], FakeFacts(removal=removal), TODAY)

        self.assertEqual([action.kind for action in actions], [rules.CLOSE])

    def test_an_ambiguous_rename_is_reported_not_closed(self):
        removal = Removal("abc1234567", datetime.date(2026, 5, 1), 4321, in_flag_definition=True,
                          added_flags=("newA", "newB"))

        actions = rules.plan_task(task(), [], [], FakeFacts(removal=removal), TODAY)

        self.assertEqual(self.kinds(actions), [rules.REPORT])
        self.assertIn("newA", actions[0].html_text)


class FlagHistoryFixTests(GitFixture, unittest.TestCase):
    FLAG_FILE = "iOS/LocalPackages/FeatureFlags-iOS/Sources/FeatureFlags/FeatureFlag.swift"

    def flag_file(self, flags, cohorts):
        return ("enum FeatureFlag {\n" + "".join(f"    case {flag}\n" for flag in flags) + "}\n"
                "enum TrialGroup {\n" + "".join(f"    case {cohort}\n" for cohort in cohorts) + "}\n")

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


class FactsVersionGateTests(unittest.TestCase):
    def test_history_uses_the_version_public_on_that_day(self):
        code = mock.Mock()
        code.flag_cases.return_value = {"iOS": {}}
        code.subfeature_keys.return_value = {"AIChatSubfeature.someFlag": ("aiChat", "someFlag")}
        code.case_at.return_value = case()
        code.latest_public_version.side_effect = lambda platform, day=None: (7, 250, 0) if day else (7, 251, 0)
        history = mock.Mock()
        history.state_at.return_value = RemoteState("enabled", "enabled", min_version="7.251.0")

        facts = registry_maintenance.Facts(code, history, {"iOS": {}})

        self.assertEqual(facts.state_at(case(), ON_FOR_EVERYONE_CUTOFF), rules.ROLLING_OUT)


if __name__ == "__main__":
    unittest.main()
