"""Exercise device-specific UI test selection against compiled identifiers."""
import importlib.util
import json
from pathlib import Path
import unittest

SPEC = importlib.util.spec_from_file_location(
    "selection", Path(__file__).parents[1] / "validate-ui-test-selection.py")
SELECTION = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SELECTION)

REPO = Path(__file__).parents[3]
STANDARD = json.loads((REPO / ".github/ios-ui-test-selection.json").read_text())
IPAD_TEST = "IPadDuckAIBarControlsUITests/testDuckAIBarControlsAppearOnlyAfterSwitchingToDuckAIMode"


def plan(selected=None, skipped=()):
    target = {"target": {"name": "UI Tests"}}
    if selected is not None:
        target["selectedTests"] = selected
    if skipped:
        target["skippedTests"] = list(skipped)
    return {"testTargets": [target]}


def discovery(enabled=(), disabled=()):
    selectors = [f"{name}/{method}" for name, methods in STANDARD["standard"].items()
                 for method in methods]
    selectors.extend(enabled)
    return {"errors": [], "values": [{
        "enabledTests": [{"identifier": f"UI Tests/{selector}"} for selector in selectors],
        "disabledTests": [{"identifier": f"UI Tests/{selector}"} for selector in disabled],
    }]}


class DeviceSpecificSelectionTests(unittest.TestCase):
    def test_ipad_only_new_test_from_9078_is_scheduled_only_on_ipad(self):
        result = SELECTION.resolve(
            STANDARD, discovery(disabled=[IPAD_TEST]),
            plan(skipped=["IPadDuckAIBarControlsUITests"]),
            plan(["AppLaunchUITests", "IPadDuckAIBarControlsUITests"]),
        )
        self.assertEqual(result["standard"], STANDARD["standard"])
        self.assertEqual(result["nightlyByDevice"], {
            "iphone": {},
            "ipad": {"IPadDuckAIBarControlsUITests": [
                "testDuckAIBarControlsAppearOnlyAfterSwitchingToDuckAIMode"]},
        })

    def test_ipad_only_class_and_iphone_only_test_get_their_device_jobs(self):
        ipad_only = "DuckAIIPadUITests/testControls"
        iphone_only = "NewPhoneUITests/testNewPhoneBehavior"
        result = SELECTION.resolve(
            STANDARD, discovery(enabled=[iphone_only], disabled=[ipad_only]),
            plan(skipped=["DuckAIIPadUITests"]),
            plan(["AppLaunchUITests", "DuckAIIPadUITests"]),
        )
        self.assertEqual(result["nightlyByDevice"], {
            "iphone": {"NewPhoneUITests": ["testNewPhoneBehavior"]},
            "ipad": {"DuckAIIPadUITests": ["testControls"]},
        })

    def test_sync_methods_are_excluded_from_both_nightly_devices(self):
        sync_class = STANDARD["sync"]
        nightly = "NewUITests/testNightly"
        result = SELECTION.resolve(
            STANDARD,
            discovery(enabled=[f"{sync_class}/testSetup", f"{sync_class}/testRecovery", nightly]),
            plan(),
            plan(["AppLaunchUITests", sync_class, "NewUITests"]),
        )
        self.assertEqual(result["nightlyByDevice"], {
            "iphone": {"NewUITests": ["testNightly"]},
            "ipad": {"NewUITests": ["testNightly"]},
        })

    def test_missing_null_or_mistyped_sync_reservation_is_rejected(self):
        for selection in (
            {"standard": STANDARD["standard"]},
            {**STANDARD, "sync": None},
            {**STANDARD, "sync": "UnrelatedButValidUITests"},
        ):
            with self.subTest(selection=selection.keys()):
                with self.assertRaisesRegex(ValueError, "Expected Sync UI test reservation to be SyncEndToEndUITests"):
                    SELECTION.resolve(selection, discovery(), plan(), plan(["AppLaunchUITests"]))

    def test_sync_class_cannot_be_added_to_standard(self):
        sync_class = STANDARD["sync"]
        selection = {**STANDARD, "standard": {**STANDARD["standard"], sync_class: ["testSetup"]}}
        with self.assertRaisesRegex(ValueError, "reserved for the dedicated Sync workflow"):
            SELECTION.resolve(selection, discovery(), plan(), plan(["AppLaunchUITests"]))

    def test_compiled_nightly_method_ineligible_on_both_devices_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "ineligible on both device plans"):
            SELECTION.resolve(
                STANDARD, discovery(["NewUITests/testUnselected"]),
                plan(skipped=["NewUITests"]), plan(["AppLaunchUITests"]))

    def test_unknown_class_and_method_plan_references_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "unknown compiled class"):
            SELECTION.resolve(STANDARD, discovery(), plan(), plan(["MissingUITests"]))
        with self.assertRaisesRegex(ValueError, "unknown compiled test"):
            SELECTION.resolve(STANDARD, discovery(), plan(), plan(["AppLaunchUITests"],
                                                                   skipped=["AppLaunchUITests/testMissing"]))

    def test_method_level_selection_and_missing_ipad_selection_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "whole classes"):
            SELECTION.resolve(STANDARD, discovery(), plan(), plan(["AppLaunchUITests/testAppLaunchesIntoBrowser"]))
        with self.assertRaisesRegex(ValueError, "explicit selectedTests list"):
            SELECTION.resolve(STANDARD, discovery(), plan(), plan())

    def test_null_skipped_tests_matches_omitted_and_other_shapes_are_rejected(self):
        phone = plan()
        phone["testTargets"][0]["skippedTests"] = None
        result = SELECTION.resolve(STANDARD, discovery(), phone, plan(["AppLaunchUITests"]))
        self.assertEqual(result["nightlyByDevice"], {"iphone": {}, "ipad": {}})

        phone["testTargets"][0]["skippedTests"] = "AppLaunchUITests"
        with self.assertRaisesRegex(ValueError, "skippedTests to be a list"):
            SELECTION.resolve(STANDARD, discovery(), phone, plan(["AppLaunchUITests"]))


if __name__ == "__main__":
    unittest.main()
