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
    def test_paired_means_ignore_cached_summary_and_keep_search_separate_from_url(self):
        spec = plan()
        self.assertEqual(sorted(spec["orders"]), ["AB", "AB", "BA", "BA"])
        self.assertEqual(spec, plan())
        report = paired.analyze(spec, batches(spec))
        self.assertEqual(report["decision"], "confirmed")
        self.assertEqual(len(report["metrics"]), 17)
        result = report["metrics"][spec["primary"]]
        self.assertEqual(result["pair_savings_ms"], [18, 19, 20, 21])
        self.assertAlmostEqual(result["saving_ms"], 19.5)
        self.assertAlmostEqual(result["saving_percent"], 9.75)
        self.assertAlmostEqual(result["ci95_ms"][0], 19.5 - 3.183 * (5 / 3) ** 0.5 / 2)
        self.assertEqual(report["metrics"]["testSubmitToCoverRemoved/SubmitToCoverRemoved"]["saving_ms"], 0)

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

    def test_only_verified_phone_confirmation_can_win(self):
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
            self.assertIn("-only-testing:AtbUITests/BrowserPerformanceTests/testSearchResults", args["extraArgs"])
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

    def test_verify_both_launch_paths(self):
        product = products.Product(Path("/tmp/a.xctestproducts"), "iphonesimulator")
        titles = [{"shortTitle": f"Launching from {product.binaries / name}"}
                  for name in (products.RUNNER, products.APP)]
        with patch("products.subprocess.check_output") as output:
            output.return_value = json.dumps({"children": titles})
            self.assertTrue(products.check_launches("bundle", product))
            output.return_value = json.dumps(titles[:1])
            with self.assertRaises(ValueError):
                products.check_launches("bundle", product)
            output.return_value = "[]"
            phone = products.Product(product.path, "iphoneos")
            self.assertFalse(products.check_launches("bundle", phone))


if __name__ == "__main__":
    unittest.main()
