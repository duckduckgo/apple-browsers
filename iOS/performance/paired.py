"""Analyze one fixed sequence of paired performance batches."""

import itertools
import math
import statistics

import results


# Two-sided 95% Student t critical values, rounded up. Use the next smaller
# listed degrees of freedom between rows, so the interval stays conservative.
# https://www.itl.nist.gov/div898/handbook/eda/section3/eda3672.htm
T_975 = {
    1: 12.707, 2: 4.303, 3: 3.183, 4: 2.777, 5: 2.571, 6: 2.447, 7: 2.365,
    8: 2.307, 9: 2.263, 10: 2.229, 11: 2.201, 12: 2.179, 13: 2.161,
    14: 2.145, 15: 2.132, 16: 2.120, 17: 2.110, 18: 2.101, 19: 2.094,
    20: 2.086, 23: 2.069, 25: 2.060, 27: 2.052, 29: 2.046, 30: 2.043,
    35: 2.031, 40: 2.022, 50: 2.009, 60: 2.001, 80: 1.991, 100: 1.984,
}


def critical(pairs):
    return T_975[max(df for df in T_975 if df <= pairs - 1)]


def plan_pairs(sd, gap):
    """Approximate 80% marginal power, assuming an unchanged paired SD."""
    if not sd or gap <= 0:
        return None
    # Solve for an even batch count without iterating up to an enormous estimate.
    ratio = sd / gap
    for count in range(2, max(T_975) + 3, 2):
        width = (critical(count) + 0.842) * ratio
        if width <= math.sqrt(count):
            return count
    estimate = width * width
    return 2 * math.ceil(estimate / 2) if math.isfinite(estimate) else None


def randomization_p(savings, orders):
    """Two-sided test of no build effect, over exactly the balanced run orders."""
    # Hold the first and second measurements in each pair fixed. Shuffle which
    # build ran first, preserving the plan's equal counts of AB and BA.
    differences = [d if order == "AB" else -d for d, order in zip(savings, orders)]
    total = math.fsum(differences)
    observed = abs(math.fsum(savings))
    extreme = 0
    for first in itertools.combinations(differences, len(orders) // 2):
        simulated = abs(2 * math.fsum(first) - total)
        if simulated >= observed or math.isclose(simulated, observed, abs_tol=1e-9):
            extreme += 1
    return extreme / math.comb(len(orders), len(orders) // 2)


def add_randomization_checks(metrics, orders):
    # Enumerating all balanced schedules becomes expensive above 20 pairs.
    for row in metrics.values():
        row["randomization_p"] = randomization_p(row["pair_savings_ms"], orders) if len(orders) <= 20 else None
        row["holm_p"] = None
    if len(orders) > 20:
        return
    # Holm's correction covers all measured intervals in this comparison.
    adjusted = 0
    for rank, row in enumerate(sorted(metrics.values(), key=lambda item: item["randomization_p"])):
        adjusted = max(adjusted, (len(metrics) - rank) * row["randomization_p"])
        row["holm_p"] = min(adjusted, 1.0)


def estimate(pairs, orders):
    a, b = zip(*pairs)
    savings = [x - y for x, y in pairs]
    mean = statistics.mean(savings)
    sd = statistics.stdev(savings)
    half_width = critical(len(pairs)) * sd / math.sqrt(len(pairs))
    return {
        "baseline_ms": statistics.mean(a), "candidate_ms": statistics.mean(b),
        "saving_ms": mean, "saving_percent": 100 * mean / statistics.mean(a),
        "paired_sd_ms": sd, "pair_savings_ms": savings,
        "ci95_ms": [mean - half_width, mean + half_width] if sd else None,
        "saving_by_order_ms": {
            order: statistics.mean(s for s, o in zip(savings, orders) if o == order)
            for order in ("AB", "BA")
        },
    }


def pair_means(plan, batches):
    orders = plan["orders"]
    if len(batches) != len(orders) * 2 or orders.count("AB") != orders.count("BA"):
        raise ValueError("Incomplete or unbalanced comparison.")
    names = results.metric_names()
    expected = {key: name for key, name in names.items() if name.split("/")[0] in plan["tests"]}
    pairs = {name: [] for name in expected.values()}
    previous_finish = None
    for i, batch in enumerate(batches):
        pair, position = divmod(i, 2)
        order = orders[pair]
        if batch["arm"] != order[position] or batch["pair"] != pair + 1 or batch["order"] != order:
            raise ValueError("Batch does not match the planned pair and order.")
        if batch["device"] != batches[0]["device"] or batch["environment"] != batches[0]["environment"]:
            raise ValueError("The device, OS or test environment changed during the experiment.")
        if (batch["start_time"] >= batch["finish_time"]
                or previous_finish is not None and batch["start_time"] < previous_finish):
            raise ValueError("Duplicate, overlapping or out-of-order batches.")
        previous_finish = batch["finish_time"]
        values = {(row["test"], row["metric"]): row["samples_ms"] for row in batch["metrics"]}
        if values.keys() != expected.keys() or len(values) != len(batch["metrics"]):
            raise ValueError("Missing, duplicate or unexpected measurements.")
        if position == 0:
            arms = {}
        arms[batch["arm"]] = {expected[key]: statistics.mean(samples) for key, samples in values.items()}
        if position == 1:
            for name in pairs:
                pairs[name].append((arms["A"][name], arms["B"][name]))
    return pairs


def quick_search_input(metrics):
    """Estimate how much time XCTest gave the app to prepare before submission."""
    timing = {}
    for name, total in metrics.items():
        test, interval = name.split("/")
        start = interval.removesuffix("ToPageReady")
        if start not in results.QUICK_SEARCH_STARTS:
            continue
        keyboard = metrics[f"{test}/{start}ToKeyboard"]
        edit = metrics[f"{test}/FirstEditToPageReady"]
        submit = metrics[f"{test}/SubmitToPageReady"]
        timing[test] = {}
        for arm in ("baseline", "candidate"):
            key = f"{arm}_ms"
            timing[test][arm] = {
                "keyboard_to_edit_ms": total[key] - keyboard[key] - edit[key],
                "edit_to_submit_ms": edit[key] - submit[key],
            }
    return timing


def analyze(plan, batches):
    metrics = {}
    for name, pairs in pair_means(plan, batches).items():
        row = estimate(pairs, plan["orders"])
        primary = name == plan["primary"]
        budget = plan["limits_ms"].get(name)
        threshold = -budget if budget is not None else None
        if primary:
            threshold = plan["minimum_ms"]
        row["required_saving_ms"] = threshold
        ci = row["ci95_ms"]
        if plan["mode"] == "calibrate":
            row["status"] = "check_noise" if not ci or not ci[0] <= 0 <= ci[1] else "calibration"
            if primary and plan["target_ms"] is not None:
                row["estimated_pairs"] = plan_pairs(row["paired_sd_ms"], plan["target_ms"] - threshold)
            elif budget is not None:
                row["estimated_pairs"] = plan_pairs(row["paired_sd_ms"], budget)
        elif threshold is None:
            row["status"] = "observed"
        elif ci and ci[0] > threshold:
            row["status"] = "pass"
        elif ci and ci[1] < threshold:
            row["status"] = "below_minimum" if primary else "regression"
        else:
            row["status"] = "inconclusive"
        metrics[name] = row

    add_randomization_checks(metrics, plan["orders"])
    statuses = {row["status"] for row in metrics.values()}
    verified = all(batch["launch_paths_verified"] for batch in batches)
    if plan["mode"] == "calibrate":
        decision = "calibration"
    elif plan["platform"] == "iphonesimulator":
        decision = "simulator_only"
    elif plan["mode"] == "screen":
        decision = "screen_only"
    elif "regression" in statuses:
        decision = "regression"
    elif "below_minimum" in statuses:
        decision = "below_minimum"
    elif statuses == {"pass"} and set(metrics) == set(results.metric_names().values()):
        decision = "confirmed" if verified else "verify_builds"
    else:
        decision = "inconclusive"
    return {
        "decision": decision, "pairs": len(plan["orders"]), "primary": plan["primary"],
        "launch_paths_verified": verified,
        "quick_search_input": quick_search_input(metrics),
        "animation_wait_warnings": [{"pair": b["pair"], "arm": b["arm"]} for b in batches if b.get("animation_wait_warning")],
        "device": batches[0]["device"], "metrics": metrics,
    }
