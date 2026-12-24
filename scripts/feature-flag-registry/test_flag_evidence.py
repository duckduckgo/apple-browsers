import unittest
from unittest import mock

from flag_evidence import (
    FlagEvidence, OFF_BY_DEFAULT, OFF_IN_CONFIG, ON_BY_DEFAULT, ON_FOR_EVERYONE,
    PARENT_OFF, ROLLING_OUT, SWITCHED_OFF_IN_CODE, flag_state, match_task,
)
from registry_test_support import case, days_ago, task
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


class MatchTaskTests(unittest.TestCase):
    def test_prefers_the_doc_comment_link_then_names(self):
        linked = case("caseName", gids=["9"])
        renamed_remote = case("iosName", source="AIChatSubfeature.x")
        cases = {"iOS": {"caseName": linked, "iosName": renamed_remote}, "macOS": {}}
        keys = {"AIChatSubfeature.x": ("aiChat", "remoteName")}

        self.assertEqual(match_task(task("9", "Feature flag: iosName"), cases, keys), [linked])
        self.assertEqual(match_task(task("2", "Feature flag: iosName"), cases, keys), [renamed_remote])
        self.assertEqual(match_task(task("3", "Feature flag: remoteName"), cases, keys), [renamed_remote])
        self.assertEqual(match_task(task("4", "Feature flag: unknown"), cases, keys), [])

    def test_platform_restricts_matches_by_link_and_by_name(self):
        for gids in (["9"], []):
            with self.subTest(gids=gids):
                ios, macos = case(gids=gids), case(platform="macOS", gids=gids)
                cases = {"iOS": {"someFlag": ios}, "macOS": {"someFlag": macos}}

                title = "Feature flag: alias" if gids else "Feature flag: someFlag"

                self.assertEqual(match_task(task("9", title, platform=None), cases, {}), [ios, macos])
                self.assertEqual(match_task(task("9", title, platform="macOS"), cases, {}), [macos])
                self.assertEqual(match_task(task("9", title, platform="iOS"), cases, {}), [ios])

    def test_links_from_the_other_platform_do_not_match(self):
        ios, macos = case(gids=["9"]), case(platform="macOS")
        cases = {"iOS": {"someFlag": ios}, "macOS": {"someFlag": macos}}

        self.assertEqual(match_task(task("9", platform="macOS"), cases, {}), [macos])

    def test_task_scope_uses_section_and_name(self):
        self.assertTrue(task(name="Feature Flag: someFlag (macOS) ").is_flag_task)
        self.assertFalse(task(section="Completed").is_flag_task)
        self.assertTrue(task(name="Feature flag: two words").needs_rename)
        self.assertFalse(task(name="Review local feature flags: someone", section="For review").needs_rename)
        self.assertTrue(task(name="Feature flag: retired (draft)").needs_rename)
        self.assertEqual(task(name="Feature flag: someFlag (macos)", platform=None).platform_hint, "macOS")


class FlagEvidenceTests(unittest.TestCase):
    def test_minimum_version_uses_the_release_available_on_each_day(self):
        code = mock.Mock()
        code.flag_cases.return_value = {"iOS": {"someFlag": case()}}
        code.subfeature_keys.return_value = {"AIChatSubfeature.someFlag": ("aiChat", "someFlag")}
        code.case_at.return_value = case()
        releases = {days_ago(28): (7, 250, 0), days_ago(7): (7, 251, 0), None: (7, 251, 0)}
        code.latest_public_version.side_effect = lambda platform, day=None: releases.get(day)
        history = mock.Mock()
        history.state_at.return_value = RemoteState("enabled", "enabled", min_version="7.251.0")

        subfeature = {"state": "enabled", "minSupportedVersion": "7.251.0"}
        config = {"features": {"aiChat": {"state": "enabled", "features": {"someFlag": subfeature}}}}
        facts = FlagEvidence(code, history, {"iOS": config})

        [current] = facts.matches(task())
        self.assertEqual(current.state, ON_FOR_EVERYONE)
        self.assertIsNone(facts.state_at(case(), days_ago(280)))
        self.assertEqual(facts.state_at(case(), days_ago(28)), ROLLING_OUT)
        self.assertEqual(facts.state_at(case(), days_ago(7)), ON_FOR_EVERYONE)
