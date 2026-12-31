"""Run a fixed, balanced series of paired iOS performance tests locally."""

import argparse
import json
import math
from pathlib import Path
import random
import secrets
import subprocess
import sys

import paired
import products
import results


def metric_name(value):
    matches = [name for name in results.metric_names().values()
               if value == name or value == name.split("/")[0]]
    if len(matches) != 1:
        raise ValueError(f"Specify one metric. Choose from {', '.join(matches or results.metric_names().values())}")
    return matches[0]


def milliseconds(number):
    value = float(number)
    if not math.isfinite(value) or value < 0:
        raise ValueError("Durations must be finite and non-negative.")
    return value


def make_plan(args):
    if args.pairs < 2 or args.pairs % 2 or args.iterations < 1:
        raise ValueError("Use an even number of pairs (at least two) and positive iterations.")
    if (args.mode == "calibrate") != (args.candidate is None):
        raise ValueError("Only calibrate runs without --candidate.")
    if not args.allow_tab_reset and not args.dry_run:
        raise ValueError("Tests replace all Alpha tabs. Use --allow-tab-reset only on a dedicated installation.")
    if args.mode == "confirm" and (args.minimum_ms is None or args.max_regression_ms is None):
        raise ValueError("Confirmation requires --minimum-ms and --max-regression-ms.")
    minimum = args.minimum_ms or 0
    if args.target_ms is not None and (args.mode != "calibrate" or args.target_ms <= minimum):
        raise ValueError("--target-ms is for calibration and must exceed --minimum-ms.")
    primary = metric_name(args.primary)
    tests = set(results.EXPECTED) if args.all or args.mode == "confirm" else {primary.split("/")[0]}
    limits = {}
    for guard in args.guard:
        key, separator, budget = guard.partition("=")
        name = metric_name(key)
        if not separator or name == primary or name in limits:
            raise ValueError("Specify each secondary metric once with --guard TEST/METRIC=MS.")
        tests.add(name.split("/")[0])
        limits[name] = milliseconds(budget)
    if args.max_regression_ms is not None:
        for name in results.metric_names().values():
            if name != primary and name.split("/")[0] in tests:
                limits.setdefault(name, args.max_regression_ms)
    seed = args.seed if args.seed is not None else secrets.randbits(32)
    orders = ["AB", "BA"] * (args.pairs // 2)
    random.Random(seed).shuffle(orders)
    return {
        "mode": args.mode, "primary": primary, "tests": sorted(tests),
        "iterations": args.iterations, "seed": seed, "orders": orders,
        "minimum_ms": minimum, "target_ms": args.target_ms, "limits_ms": limits,
        "platform": "iphoneos" if args.device else "iphonesimulator",
        "udid": args.device or args.simulator, "allow_tab_reset": args.allow_tab_reset,
        "baseline": str(args.baseline.resolve()),
        "candidate": str(args.candidate.resolve()) if args.candidate else None,
    }


def write(path, data):
    with path.open("x") as stream:
        json.dump(data, stream, indent=2, allow_nan=False)
        stream.write("\n")


def run(plan, directory):
    for source in (plan["baseline"], plan["candidate"]):
        if source and (Path(source) == directory or Path(source) in directory.parents):
            raise ValueError("Keep result files outside the test products.")
    directory.mkdir(parents=True)
    a = products.Product(Path(plan["baseline"]), plan["platform"])
    b = products.Product(Path(plan["candidate"]), plan["platform"]) if plan["candidate"] else None
    batches = []
    current = "setup"
    try:
        with products.prepare(a, b) as (staged, ids):
            plan["products"] = ids
            plan["analysis"] = {Path(m.__file__).name: products.digest(Path(m.__file__))
                                for m in (products, paired, results, sys.modules[__name__])}
            write(directory / "plan.json", plan)
            for index, order in enumerate(plan["orders"], 1):
                for position, arm in enumerate(order, 1):
                    current = f"{index:03d}-{position}-{arm}"
                    print(f"{current} on {plan['platform']} {plan['udid']}", file=sys.stderr, flush=True)
                    product = staged[arm]
                    if product.identity() != ids[arm]:
                        raise ValueError(f"Product {arm} changed after planning.")
                    batch = products.run_batch(product, plan, directory, current)
                    batch.update(pair=index, arm=arm, order=order)
                    write(directory / f"{current}.json", batch)
                    batches.append(batch)
            current = "analysis"
            for arm, product in staged.items():
                if product.identity() != ids[arm]:
                    raise ValueError(f"Product {arm} changed during the experiment.")
            report = paired.analyze(plan, batches)
            write(directory / "report.json", report)
            return report
    except (Exception, KeyboardInterrupt) as error:
        write(directory / "failure.json", {"batch": current, "completed": len(batches),
                                           "error": str(error) or type(error).__name__})
        raise


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__, epilog="Every test replaces normal and Fire tabs in Alpha.")
    parser.add_argument("mode", choices=["calibrate", "screen", "confirm"])
    parser.add_argument("--baseline", type=Path, required=True, help="Baseline .xctestproducts")
    parser.add_argument("--candidate", type=Path, help="Candidate .xctestproducts for screen or confirm")
    parser.add_argument("--output", type=Path, required=True, help="New directory for this experiment")
    destination = parser.add_mutually_exclusive_group(required=True)
    destination.add_argument("--simulator", metavar="UDID")
    destination.add_argument("--device", metavar="UDID")
    parser.add_argument("--allow-tab-reset", action="store_true", help="Allow replacing Alpha tabs on the selected destination")
    parser.add_argument("--primary", required=True, help="TEST/METRIC or a single-metric test")
    parser.add_argument("--minimum-ms", type=milliseconds, help="Minimum useful saving")
    parser.add_argument("--target-ms", type=milliseconds, help="Expected saving for calibration sample planning")
    parser.add_argument("--max-regression-ms", type=milliseconds, help="Default limit for other measured metrics")
    parser.add_argument("--guard", action="append", default=[], metavar="TEST/METRIC=MS",
                        help="Include this metric and set its maximum allowed slowdown")
    parser.add_argument("--all", action="store_true", help="Run all tests. Automatic in confirm.")
    parser.add_argument("--pairs", type=int, required=True, help="Even number of paired batches")
    parser.add_argument("--iterations", type=int, default=3, help="Measured samples per batch")
    parser.add_argument("--seed", type=int, help="Reproduce the random order")
    parser.add_argument("--dry-run", action="store_true", help="Print the plan without touching products or devices")
    return parser.parse_args()


def main():
    args = parse_args()
    try:
        plan = make_plan(args)
        if args.dry_run:
            print(json.dumps(plan, indent=2))
            return 0
        report = run(plan, args.output.resolve())
        print(json.dumps(report, indent=2))
        return int(args.mode == "confirm" and report["decision"] != "confirmed")
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as error:
        print(f"Comparison failed: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
