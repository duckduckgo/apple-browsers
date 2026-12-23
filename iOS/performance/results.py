"""Validate a browser performance run and print the raw samples and summaries in milliseconds."""

import argparse
import json
import math
from pathlib import Path
import statistics
import subprocess


LAUNCH = "ApplicationLaunch-ApplicationFirstFramePresentationResponsive"
RESTORE = {LAUNCH, "OSSignpost-LaunchToRestoredPage"}
EXPECTED = {
    "testLaunchToSearchFocus": {LAUNCH, "OSSignpost-LaunchToSearchFocus"},
    "testRestore1Tab": RESTORE,
    "testRestore10Tabs": RESTORE,
    "testRestore50Tabs": RESTORE,
    "testRestore100Tabs": RESTORE,
    "testResumeToAppReady": {"OSSignpost-ResumeToAppReady"},
    "testSubmitToCoverRemoved": {"OSSignpost-SubmitToCoverRemoved"},
    "testSearchResults": {"OSSignpost-SubmitToCoverRemoved"},
    "testNewTabToKeyboard": {"OSSignpost-NewTabToKeyboard"},
    "testSwitchBetweenLoadedTabs": {"OSSignpost-SelectTabToDismissal"},
    "testBackAndForward": {"OSSignpost-BackToPage", "OSSignpost-ForwardToPage"},
}


def metric_names():
    """Return stable test/metric names even when two tests share a signpost."""
    return {
        (f"BrowserPerformanceTests/{test}()", f"com.apple.dt.XCTMetric_{metric}.duration"):
            f"{test}/{'SystemLaunch' if metric == LAUNCH else metric.split('-', 1)[1]}"
        for test, metrics in EXPECTED.items() for metric in sorted(metrics)
    }


def read_result(bundle, section):
    return json.loads(subprocess.check_output([
        "xcrun", "xcresulttool", "get", "test-results", section, "--path", str(bundle), "--compact"
    ]))


def summarize(summary, tests, selected, iterations):
    if (summary["result"] != "Passed" or summary["passedTests"] != len(selected)
            or summary["totalTestCount"] != len(selected) or summary["skippedTests"]
            or summary["failedTests"] or summary.get("expectedFailures")):
        raise ValueError(f"Expected {len(selected)} passing tests without skips. Check the Xcode report.")
    if len(summary["devicesAndConfigurations"]) != 1:
        raise ValueError("Run on one device with one configuration.")
    device = summary["devicesAndConfigurations"][0]["device"]
    expected = {
        (f"BrowserPerformanceTests/{test}()", f"com.apple.dt.XCTMetric_{metric}.duration")
        for test in selected for metric in EXPECTED[test]
    }
    rows = []
    for test in tests:
        name = test["testIdentifier"]
        if len(test["testRuns"]) != 1:
            raise ValueError(f"Expected one run without retries for {name}")
        run = test["testRuns"][0]
        if run["device"]["deviceId"] != device["deviceId"]:
            raise ValueError(f"Device mismatch for {name}")
        for metric in run["metrics"]:
            key = (name, metric["identifier"])
            if key not in expected:
                raise ValueError(f"Unexpected or duplicate metric {key}")
            expected.remove(key)
            values = metric["measurements"]
            if (metric["unitOfMeasurement"] != "s" or len(values) != iterations
                    or not all(type(v) in (float, int) and math.isfinite(v) and v > 0 for v in values)):
                raise ValueError(f"Expected {iterations} positive durations in seconds for {key}")
            ms = [v * 1000 for v in values]
            rows.append({
                "test": name, "metric": metric["identifier"], "samples_ms": ms,
                "mean_ms": statistics.mean(ms), "median_ms": statistics.median(ms),
                "sd_ms": statistics.stdev(ms) if iterations > 1 else None,
            })
    if expected:
        raise ValueError(f"Missing metrics {sorted(expected)}")
    return {
        "device": device, "environment": summary["environmentDescription"],
        "start_time": summary["startTime"], "finish_time": summary["finishTime"],
        "tests": summary["passedTests"], "metrics": rows,
    }


def load(bundle, selected, iterations):
    return summarize(read_result(bundle, "summary"), read_result(bundle, "metrics"), selected, iterations)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--iterations", type=int, default=3, help="Expected samples per metric")
    parser.add_argument("--test", action="append", choices=EXPECTED, help="Expected test for a partial run. Repeat for more.")
    args = parser.parse_args()
    if args.iterations < 1:
        parser.error("Expected at least one sample.")
    try:
        result = load(args.bundle, args.test or EXPECTED, args.iterations)
    except (KeyError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
