"""Local checks for the runner. No simulator or device is needed."""

import copy
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import compare
import paired
import products
import results


def plan(mode="confirm", *extra):
    args = ["compare.py", mode, "--baseline", "a", "--device", "phone", "--output", "out",
            "--allow-tab-reset", "--pairs", "4", "--seed", "314", "--minimum-ms", "10",
            "--primary", "testSearchResults", "--max-regression-ms", "5"]
    if mode != "calibrate":
        args.extend(["--candidate", "b"])
    with patch.object(sys, "argv", args + list(extra)):
        return compare.make_plan(compare.parse_args())


def batches(spec, savings=(18, 19, 20, 21), other=(-1, 0, 1, 0)):
    data = []
    for index, order in enumerate(spec["orders"]):
        for arm in order:
            metrics = []
            for (test, metric), name in results.metric_names().items():
                if name.split("/")[0] not in spec["tests"]:
                    continue
                change = savings[index] if name == spec["primary"] else other[index]
                ms = 200 - (change if arm == "B" else 0)
                metrics.append({"test": test, "metric": metric, "mean_ms": -1, "samples_ms": [ms - 7, ms + 7, ms]})
            data.append({
                "arm": arm, "pair": index + 1, "order": order, "launch_paths_verified": True,
                "device": {"deviceId": "phone", "platform": "iOS"}, "environment": "fixed",
                "start_time": 2 * len(data), "finish_time": 2 * len(data) + 1, "metrics": metrics,
            })
    return data


class ComparisonTests(unittest.TestCase):
    def test_randomization_uses_balanced_orders_and_counts_ties_in_both_tails(self):
        orders = ["AB", "BA"] * 4
        for savings in ([5] * 8, [-5] * 8):
            self.assertEqual(paired.randomization_p(savings, orders), 2 / 70)
        self.assertEqual(paired.randomization_p([1, -1] * 4, orders), 1)
        self.assertEqual(paired.randomization_p([0] * 8, orders), 1)

    def test_holm_covers_all_metrics_in_the_same_run(self):
        spec = plan("screen", "--pairs", "8", "--guard", "testSubmitURL=5")
        rows = paired.analyze(spec, batches(spec, [5] * 8, [0] * 8))["metrics"]
        self.assertEqual(rows[spec["primary"]]["randomization_p"], 2 / 70)
        self.assertEqual(rows[spec["primary"]]["holm_p"], 4 / 70)
        self.assertEqual(rows["testSubmitURL/SubmitToPageReady"]["holm_p"], 1)
        paired.add_randomization_checks(rows, ["AB", "BA"] * 11)
        self.assertIsNone(rows[spec["primary"]]["randomization_p"])
        self.assertIsNone(rows[spec["primary"]]["holm_p"])

    def test_unloaded_tab_requires_both_the_page_and_switcher_in_each_sample(self):
        device = {"deviceId": "phone"}
        summary = dict(result="Passed", passedTests=1, totalTestCount=1, skippedTests=0, failedTests=0, startTime=0,
                       finishTime=20, environmentDescription="fixed", devicesAndConfigurations=[{"device": device}])
        for test in ("testSelectUnloadedTab", "testSelectDistantUnloadedTab", "testSelectUnloadedTabFromNewTab"):
            values = {"OpenTabSwitcher": [0.5, 0.5], "SelectTabToPage": [1.1, 0.2],
                      "SelectTabToDismissal": [0.4, 0.4], "SelectTabToReady": [1.11, 0.41]}
            metrics = [{"identifier": f"com.apple.dt.XCTMetric_OSSignpost-{key}.duration",
                        "measurements": samples, "unitOfMeasurement": "s"} for key, samples in values.items()]
            tests = [{"testIdentifier": f"BrowserPerformanceTests/{test}()", "testRuns": [{"device": device, "metrics": metrics}]}]
            self.assertEqual(len(results.summarize(summary, tests, [test], 2)["metrics"]), 4)
            for index in (0, 1):
                broken = copy.deepcopy(tests)
                broken[0]["testRuns"][0]["metrics"][-1]["measurements"][index] = 0.3
                with self.assertRaisesRegex(ValueError, f"sample {index + 1} became ready"):
                    results.summarize(summary, broken, [test], 2)

    def test_direct_tab_switch_requires_the_expected_page_and_the_end_of_selection(self):
        values = {"DirectTabToPage": [1100, 420], "DirectTabToSelection": [450, 790], "DirectTabToReady": [1101, 791]}
        results.validate_intervals("testSwitchToPreviousTab", values)
        for index in (0, 1):
            broken = copy.deepcopy(values)
            broken["DirectTabToReady"][index] -= 10
            with self.assertRaisesRegex(ValueError, f"sample {index + 1}"):
                results.validate_intervals("testSwitchToPreviousTab", broken)

    def test_new_tab_transition_cannot_finish_readiness_before_the_page(self):
        values = {"OpenLinkToPage": [800, 170], "OpenLinkToReady": [810, 400]}
        results.validate_intervals("testOpenLinkInNewTab", values)
        with self.assertRaises(ValueError):
            results.validate_intervals("testOpenLinkInNewTab", dict(values, OpenLinkToReady=[810, 140]))

    def test_ipad_keeps_all_intervals_and_cannot_mix_with_phone_runs(self):
        spec = plan("confirm", "--primary", "testSwitchToPreviousTab/DirectTabToReady")
        spec.update(udid="tablet", platform="iphonesimulator")
        data = batches(spec)
        for batch in data:
            batch["device"] = {"deviceId": "tablet", "modelName": "iPad Air", "platform": "iOS Simulator"}
        report = paired.analyze(spec, data)
        self.assertEqual(report["decision"], "simulator_only")
        self.assertEqual(set(report["metrics"]), set(results.metric_names().values()))
        data[-1]["device"]["modelName"] = "iPhone"
        with self.assertRaisesRegex(ValueError, "device"):
            paired.analyze(spec, data)

    def test_quick_search_intervals_are_nested_for_each_sample(self):
        for test, start in (("testQuickSearch", "Launch"), ("testQuickSearchInNewTab", "NewTab"),
                            ("testQuickSearchAfterTap", "SearchTap"), ("testQuickSearchFromWidget", "Launch"),
                            ("testQuickSearchOnLaunchAfterIdle", "Launch"), ("testQuickSearchOnResumeAfterIdle", "Resume")):
            values = {f"{start}ToKeyboard": [900, 800], f"{start}ToPageReady": [1500, 1700],
                      "FirstEditToPageReady": [450, 640], "SubmitToPageReady": [370, 630]}
            results.validate_intervals(test, values)
            for key, invalid in (("SubmitToPageReady", 650), ("FirstEditToPageReady", 1800),
                                 (f"{start}ToKeyboard", 1750)):
                broken = copy.deepcopy(values)
                broken[key][1] = invalid
                with self.assertRaisesRegex(ValueError, "sample 2"):
                    results.validate_intervals(test, broken)

    def test_paired_means_ignore_cached_summary_and_keep_search_separate_from_url(self):
        spec = plan()
        self.assertEqual(sorted(spec["orders"]), ["AB", "AB", "BA", "BA"])
        self.assertEqual(spec, plan())
        report = paired.analyze(spec, batches(spec))
        self.assertEqual(report["decision"], "confirmed")
        self.assertEqual(len(report["metrics"]), 91)
        self.assertEqual(report["metrics"]["testLaunchFromLinkToSavedTab/LaunchToExternalPage"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testResumeFromShareLinkToSavedTab/ResumeToSharedPage"]["saving_ms"], 0)
        result = report["metrics"][spec["primary"]]
        self.assertEqual(result["pair_savings_ms"], [18, 19, 20, 21])
        self.assertAlmostEqual(result["saving_ms"], 19.5)
        self.assertAlmostEqual(result["saving_percent"], 9.75)
        self.assertAlmostEqual(result["ci95_ms"][0], 19.5 - 3.183 * (5 / 3) ** 0.5 / 2)
        self.assertEqual(report["metrics"]["testSubmitURL/SubmitToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testNavigateFromLoadedPage/SubmitToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testNavigateInNewTab/SubmitToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testNavigateInNewTab/FirstEditToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testQuickSearchInNewTab/NewTabToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testQuickSearchInNewTab/NewTabToKeyboard"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testQuickSearch/LaunchToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testQuickSearch/SubmitToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testQuickSearchAfterTap/SearchTapToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testQuickSearchFromWidget/LaunchToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testQuickSearchOnLaunchAfterIdle/LaunchToPageReady"]["saving_ms"], 0)
        self.assertEqual(report["metrics"]["testQuickSearchOnResumeAfterIdle/ResumeToPageReady"]["saving_ms"], 0)

    def test_first_input_and_submission_cover_the_same_quick_search(self):
        spec = plan("screen", "--primary", "testQuickSearch/FirstEditToPageReady",
                    "--guard", "testQuickSearch/SubmitToPageReady=10")
        self.assertEqual(spec["tests"], ["testQuickSearch"])
        report = paired.analyze(spec, batches(spec))
        self.assertEqual(report["metrics"]["testQuickSearch/FirstEditToPageReady"]["saving_ms"], 19.5)
        self.assertEqual(report["metrics"]["testQuickSearch/SubmitToPageReady"]["saving_ms"], 0)

    def test_input_timing_keeps_automation_gaps_separate_from_scored_metrics(self):
        spec = plan("screen", "--primary", "testQuickSearchAfterTap/SearchTapToPageReady")
        data = batches(spec)
        for batch in data:
            times = {"SearchTapToPageReady": 1800 if batch["arm"] == "A" else 1700,
                     "SearchTapToKeyboard": 700, "FirstEditToPageReady": 600, "SubmitToPageReady": 550}
            for row in batch["metrics"]:
                interval = row["metric"].split("OSSignpost-")[1].split(".")[0]
                row["samples_ms"] = [times[interval]] * 3
        report = paired.analyze(spec, data)
        timing = report["quick_search_input"]["testQuickSearchAfterTap"]
        self.assertEqual(timing["baseline"], {"keyboard_to_edit_ms": 500, "edit_to_submit_ms": 50})
        self.assertEqual(timing["candidate"], {"keyboard_to_edit_ms": 400, "edit_to_submit_ms": 50})
        self.assertEqual(len(report["metrics"]), 4)

    def test_distinguish_adjacent_and_distant_tabs(self):
        spec = plan("screen", "--primary", "testSelectUnloadedTab/SelectTabToReady",
                    "--guard", "testSelectDistantUnloadedTab/SelectTabToReady=40")
        report = paired.analyze(spec, batches(spec))
        self.assertEqual(report["metrics"]["testSelectUnloadedTab/SelectTabToReady"]["saving_ms"], 19.5)
        self.assertEqual(report["metrics"]["testSelectDistantUnloadedTab/SelectTabToReady"]["required_saving_ms"], -40)

    def test_switcher_opening_and_tab_selection_have_independent_budgets(self):
        spec = plan("screen", "--primary", "testSelectUnloadedTab/SelectTabToPage",
                    "--guard", "testSelectUnloadedTab/OpenTabSwitcher=20",
                    "--guard", "testOpenTabSwitcherWith100Tabs=40")
        report = paired.analyze(spec, batches(spec))
        metrics = report["metrics"]
        self.assertEqual(len(metrics), 5)
        self.assertEqual(metrics["testSelectUnloadedTab/SelectTabToPage"]["required_saving_ms"], 10)
        self.assertEqual(metrics["testSelectUnloadedTab/SelectTabToReady"]["required_saving_ms"], -5)
        self.assertEqual(metrics["testSelectUnloadedTab/SelectTabToDismissal"]["required_saving_ms"], -5)
        self.assertEqual(metrics["testSelectUnloadedTab/OpenTabSwitcher"]["required_saving_ms"], -20)
        self.assertEqual(metrics["testOpenTabSwitcherWith100Tabs/OpenTabSwitcher"]["required_saving_ms"], -40)

    def test_uncertainty_and_regressions_block_confirmation(self):
        spec = plan()
        for changes, decision in [
            ({"savings": [6, 7, 8, 7]}, "below_minimum"),
            ({"savings": [20, -1, 18, 29]}, "inconclusive"),
            ({"other": [-30, 30, -1, 1]}, "inconclusive"),
            ({"other": [-7, -8, -9, -8]}, "regression"),
            ({"savings": [100] * 4}, "inconclusive"),
        ]:
            with self.subTest(changes=changes):
                self.assertEqual(paired.analyze(spec, batches(spec, **changes))["decision"], decision)

    def test_only_verified_device_confirmation_can_win(self):
        for mode, platform, expected in [("confirm", "iphonesimulator", "simulator_only"),
                                         ("screen", "iphoneos", "screen_only"),
                                         ("calibrate", "iphoneos", "calibration")]:
            spec = plan(mode, "--all")
            spec["platform"] = platform
            self.assertEqual(paired.analyze(spec, batches(spec))["decision"], expected)
        spec = plan()
        data = batches(spec)
        data[0]["launch_paths_verified"] = False
        self.assertEqual(paired.analyze(spec, data)["decision"], "verify_builds")

    def test_calibration_and_sample_planning(self):
        spec = plan("calibrate", "--target-ms", "20", "--guard", "testRestore1Tab/SystemLaunch=15")
        self.assertEqual(spec["tests"], ["testRestore1Tab", "testSearchResults"])
        self.assertEqual(spec["limits_ms"]["testRestore1Tab/SystemLaunch"], 15)
        report = paired.analyze(spec, batches(spec, savings=[-20, 20, -10, 10]))
        row = report["metrics"][spec["primary"]]
        self.assertEqual(row["status"], "calibration")
        self.assertEqual(row["estimated_pairs"] % 2, 0)
        self.assertEqual(paired.plan_pairs(25, 10), 52)
        self.assertGreater(paired.plan_pairs(10, 0.0001), 1_000_000)
        self.assertIsNone(paired.plan_pairs(0, 10))

    def test_reject_incomplete_reused_or_incompatible_batches(self):
        spec = plan()
        data = batches(spec)
        for changes in [{"start_time": 0}, {"pair": 6}, {"arm": "wrong"}, {"device": {}},
                        {"environment": "different"}, {"metrics": []}]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                bad = copy.deepcopy(data)
                bad[2].update(changes)
                paired.analyze(spec, bad)
        with self.assertRaises(ValueError):
            paired.analyze(spec, data[:-1])

    def test_reject_ambiguous_names_and_invalid_plans(self):
        for args in [("--primary", "testBackAndForward"), ("--guard", "testSearchResults=10"),
                     ("--pairs", "3"), ("--iterations", "0"), ("--target-ms", "20")]:
            with self.subTest(args=args), self.assertRaises(ValueError):
                plan("confirm", *args)
        with self.assertRaises(ValueError):
            plan("calibrate", "--target-ms", "10")
        for budget in ["nan", "inf", "-1"]:
            with self.assertRaises(ValueError):
                compare.milliseconds(budget)

    def test_failed_test_preserves_evidence_and_prevents_reuse(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(products.Product, "identity", return_value={}), \
                patch.object(products, "run_batch", side_effect=ValueError("failed test")) as run:
            directory = Path(tmp) / "new"
            with self.assertRaisesRegex(ValueError, "failed test"):
                compare.run(plan("calibrate"), directory)
            run.assert_called_once()
            self.assertEqual(json.loads((directory / "failure.json").read_text())["completed"], 0)
            self.assertFalse((directory / "report.json").exists())
            with self.assertRaises(FileExistsError):
                compare.run(plan("calibrate"), directory)

    def test_device_command_requires_opt_in_and_uses_the_test_selector(self):
        spec = plan("calibrate")
        product = products.Product(Path("a.xctestproducts"), "iphoneos")
        with tempfile.TemporaryDirectory() as tmp, patch("products.subprocess.run") as run:
            with self.assertRaisesRegex(ValueError, "allow-tab-reset"):
                products.run_batch(product, dict(spec, allow_tab_reset=False), Path(tmp), "test")
            run.assert_not_called()
            run.return_value.returncode = 1
            with self.assertRaisesRegex(ValueError, "command failed"):
                products.run_batch(product, spec, Path(tmp), "test")
            command = run.call_args.args[0]
            self.assertEqual(command[:5], ["mobilebuildmcp", "device", "test", "--device-id", "phone"])
            args = json.loads(command[-1])
            self.assertIn("-only-testing:PerformanceUITests/BrowserPerformanceTests/testSearchResults", args["extraArgs"])
            self.assertEqual(args["testRunnerEnv"]["DDG_PERFORMANCE_ALLOW_TAB_RESET"], "1")
            self.assertEqual(args["testRunnerEnv"]["DDG_PERFORMANCE_DELAY_PAGE"], "0")


class ProductTests(unittest.TestCase):
    def test_only_staged_candidate_uses_the_baseline_runner(self):
        def identity(product):
            return {"app": products.digest(product.binaries / products.APP),
                    "runner": products.digest(product.binaries / products.RUNNER),
                    "sdk": "test", "xcode": "test", "config": "same"}

        with tempfile.TemporaryDirectory() as tmp, patch.object(products.Product, "identity", identity):
            a, b = [products.Product(Path(tmp) / name, "iphoneos") for name in ("a", "b")]
            for product in (a, b):
                for name in (products.RUNNER, products.APP):
                    directory = product.binaries / name
                    directory.mkdir(parents=True)
                    (directory / "binary").write_text(product.path.name)
            original = identity(b)
            with products.prepare(a, b) as (staged, ids):
                self.assertEqual(ids["A"]["runner"], ids["B"]["runner"])
                self.assertEqual(original["app"], ids["B"]["app"])
                self.assertNotEqual(b.path, staged["B"].path)
                self.assertEqual(identity(staged["B"]), ids["B"])
            self.assertEqual(identity(b), original)
            self.assertFalse(staged["B"].path.exists())
            with self.assertRaisesRegex(ValueError, "identical"), products.prepare(a, a):
                self.fail("Identical builds cannot be candidates")

    def test_animation_wait_warning_keeps_the_entire_pair(self):
        spec = plan()
        data = batches(spec)
        original = paired.analyze(spec, data)
        self.assertEqual(original["animation_wait_warnings"], [])
        data[3]["animation_wait_warning"] = True
        report = paired.analyze(spec, data)
        self.assertEqual(report["animation_wait_warnings"], [{"pair": 2, "arm": data[3]["arm"]}])
        self.assertEqual(original["metrics"], report["metrics"])

    def test_verify_both_launch_paths(self):
        product = products.Product(Path("/tmp/a.xctestproducts"), "iphonesimulator")
        titles = [{"shortTitle": f"Launching from {product.binaries / name}"}
                  for name in (products.RUNNER, products.APP)]
        with patch("products.subprocess.check_output") as output:
            output.return_value = json.dumps({"children": titles})
            self.assertEqual(products.check_action_log("bundle", product),
                             {"launch_paths_verified": True, "animation_wait_warning": False})
            warning = "App animations complete notification not received, will attempt to continue."
            output.return_value = json.dumps({"children": titles, "messages": [warning, warning]})
            self.assertTrue(products.check_action_log("bundle", product)["animation_wait_warning"])
            output.return_value = json.dumps(titles[:1])
            with self.assertRaises(ValueError):
                products.check_action_log("bundle", product)
            output.return_value = "[]"
            phone = products.Product(product.path, "iphoneos")
            self.assertFalse(products.check_action_log("bundle", phone)["launch_paths_verified"])


if __name__ == "__main__":
    unittest.main()
