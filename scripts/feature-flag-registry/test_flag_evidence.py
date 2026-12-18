import unittest
from unittest import mock

import rules
from flag_evidence import (
    FlagEvidence, OFF_BY_DEFAULT, OFF_IN_CONFIG, ON_BY_DEFAULT, ON_FOR_EVERYONE,
    PARENT_OFF, ROLLING_OUT, SWITCHED_OFF_IN_CODE, flag_state, match_task,
)
from registry_test_support import TODAY, case, task, weeks_ago
from remote_config import RemoteState


class FlagStateTests(unittest.TestCase):
    def test_missing_subfeature_or_feature_falls_back_to_the_default(self):
        self.assertEqual(flag_state(case(default="enabled"), RemoteState("enabled", None), None),
                         ON_BY_DEFAULT)
        self.assertEqual(flag_state(case(default="enabled"), RemoteState(None, None), None),
                         ON_BY_DEFAULT)
        self.assertEqual(flag_state(case(), RemoteState("enabled", None), None), OFF_BY_DEFAULT)

    def test_remote_states(self):
        self.assertEqual(flag_state(case(), RemoteState("enabled", "enabled"), None), ON_FOR_EVERYONE)
        self.assertEqual(flag_state(case(), RemoteState("enabled", "enabled", partial=True), None),
                         ROLLING_OUT)
        self.assertEqual(flag_state(case(), RemoteState("disabled", "enabled"), None), PARENT_OFF)
        self.assertEqual(flag_state(case(), RemoteState("enabled", "disabled"), None), OFF_IN_CONFIG)
        self.assertEqual(flag_state(case(switched_off=True), None, None), SWITCHED_OFF_IN_CODE)

    def test_on_for_everyone_waits_for_the_minimum_version_to_be_public(self):
        remote = RemoteState("enabled", "enabled", min_version="7.251.0")

        self.assertEqual(flag_state(case(), remote, (7, 250, 0)), ROLLING_OUT)
        self.assertEqual(flag_state(case(), remote, (7, 251, 0)), ON_FOR_EVERYONE)

    def test_missing_feature_enabled_subfeature_falls_back_to_the_default(self):
        flag = case(source="DelayedSubfeature.featureEnabled")

        self.assertEqual(flag_state(flag, RemoteState("enabled", None), None), OFF_BY_DEFAULT)


class MatchTaskTests(unittest.TestCase):
    def test_prefers_the_doc_comment_link_then_names(self):
        linked = case("caseName", gids=["9"])
        renamed_remote = case("iosName", source="AIChatSubfeature.x")
        cases = {"iOS": {"caseName": linked, "iosName": renamed_remote}, "macOS": {}}
        keys = {"AIChatSubfeature.x": ("aiChat", "remoteName")}

        self.assertEqual(match_task(task("9", "Feature flag: other"), cases, keys), [linked])
        self.assertEqual(match_task(task("2", "Feature flag: iosName"), cases, keys), [renamed_remote])
        self.assertEqual(match_task(task("3", "Feature flag: remoteName"), cases, keys), [renamed_remote])
        self.assertEqual(match_task(task("4", "Feature flag: unknown"), cases, keys), [])

    def test_a_task_linked_from_both_platforms_honors_its_platform(self):
        ios, macos = case(gids=["9"]), case(platform="macOS", gids=["9"])
        cases = {"iOS": {"someFlag": ios}, "macOS": {"someFlag": macos}}

        self.assertEqual(match_task(task("9", platform="macOS"), cases, {}), [macos])
        self.assertEqual(match_task(task("9", platform=None), cases, {}), [ios, macos])

    def test_links_from_the_other_platform_do_not_match(self):
        ios, macos = case(gids=["9"]), case(platform="macOS")
        cases = {"iOS": {"someFlag": ios}, "macOS": {"someFlag": macos}}

        self.assertEqual(match_task(task("9", platform="macOS"), cases, {}), [macos])

    def test_a_name_on_both_platforms_matches_both_without_a_platform(self):
        ios, macos = case(), case(platform="macOS")
        cases = {"iOS": {"someFlag": ios}, "macOS": {"someFlag": macos}}

        self.assertEqual(match_task(task(platform=None), cases, {}), [ios, macos])
        self.assertEqual(match_task(task(platform="iOS"), cases, {}), [ios])

    def test_task_scope_uses_section_and_name(self):
        self.assertTrue(task(name="Feature Flag: someFlag (macOS) ").is_flag_task)
        self.assertFalse(task(section="Completed").is_flag_task)
        self.assertTrue(task(name="Feature flag: two words").needs_rename)
        self.assertFalse(task(name="Review local feature flags: someone", section="For review").needs_rename)

    def test_titles_take_only_a_platform_suffix(self):
        self.assertTrue(task(name="Feature flag: retired (macOS)").is_flag_task)
        draft = task(name="Feature flag: retired (draft)")

        self.assertFalse(draft.is_flag_task)
        self.assertTrue(draft.needs_rename)

    def test_the_platform_suffix_in_a_title_is_read_in_any_case(self):
        self.assertEqual(task(name="Feature flag: someFlag (macos)", platform=None).platform_hint, "macOS")


class FactsStateAtTests(unittest.TestCase):
    def test_a_minimum_version_before_the_oldest_public_tag_read_is_unknown(self):
        code = mock.Mock()
        code.flag_cases.return_value = {}
        code.case_at.return_value = case(source="feature.sub")
        code.latest_public_version.return_value = None
        history = mock.Mock()
        history.state_at.return_value = RemoteState("enabled", "enabled", min_version="7.200.0")
        code.subfeature_keys.return_value = {"feature.sub": ("feature", "sub")}

        facts = FlagEvidence(code, history, {})
        self.assertIsNone(facts.state_at(case(source="feature.sub"), TODAY - rules.weeks(40)))


class FactsVersionGateTests(unittest.TestCase):
    def test_history_uses_the_version_public_on_that_day(self):
        code = mock.Mock()
        code.flag_cases.return_value = {"iOS": {}}
        code.subfeature_keys.return_value = {"AIChatSubfeature.someFlag": ("aiChat", "someFlag")}
        code.case_at.return_value = case()
        code.latest_public_version.side_effect = lambda platform, day=None: (7, 250, 0) if day else (7, 251, 0)
        history = mock.Mock()
        history.state_at.return_value = RemoteState("enabled", "enabled", min_version="7.251.0")

        facts = FlagEvidence(code, history, {"iOS": {}})

        self.assertEqual(facts.state_at(case(), weeks_ago(rules.ON_FOR_EVERYONE_WEEKS_BEFORE_NOTICE)), ROLLING_OUT)
