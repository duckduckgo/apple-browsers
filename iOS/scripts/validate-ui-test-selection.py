#!/usr/bin/env python3
"""Resolve iOS UI test selection from compiled Xcode tests."""

import argparse
import json
from pathlib import Path
import sys


def test_id(raw):
    parts = raw.removesuffix("()").split("/")
    if len(parts) != 2 or not all(parts) or any(c.isspace() for c in raw):
        raise ValueError(f"Invalid XCTest class/method identifier: {raw!r}")
    return "/".join(parts)


def compiled_tests(discovery):
    if discovery["errors"]:
        raise ValueError(f"Xcode test enumeration failed: {discovery['errors']}")
    tests = set()
    for plan in discovery["values"]:
        for key in ("enabledTests", "disabledTests"):
            for test in plan.get(key, []):
                target, _, identifier = test["identifier"].partition("/")
                if target != "UI Tests" or not identifier:
                    raise ValueError(f"Expected a UI Tests identifier: {test['identifier']}")
                # Xcode can list a class with no test methods, including the base class.
                if "/" not in identifier:
                    continue
                tests.add(test_id(identifier))
    if not tests:
        raise ValueError("Xcode did not discover any compiled iOS UI tests")
    return tests


def plan_selectors(plan, device, compiled):
    try:
        target = plan["testTargets"][0]
    except (KeyError, IndexError, TypeError):
        raise ValueError(f"Expected one UI Tests target in the {device} test plan") from None
    if not isinstance(target, dict):
        raise ValueError(f"Expected a UI Tests target in the {device} test plan")

    selected = target.get("selectedTests")
    skipped = target.get("skippedTests")
    if skipped is None:
        skipped = []
    if device == "ipad" and not isinstance(selected, list):
        raise ValueError("iPad requires an explicit selectedTests list")
    if selected is not None and not isinstance(selected, list):
        raise ValueError(f"Expected selectedTests to be a list in the {device} test plan")
    if not isinstance(skipped, list):
        raise ValueError(f"Expected skippedTests to be a list in the {device} test plan")

    def parse(values, field):
        parsed = []
        for raw in values:
            if not isinstance(raw, str):
                raise ValueError(f"Expected a string in {field} for the {device} test plan")
            normalized = raw.removesuffix("()")
            parts = normalized.split("/")
            if len(parts) not in (1, 2) or not all(parts) or any(c.isspace() for c in normalized):
                raise ValueError(f"Invalid XCTest {field} identifier in {device} test plan: {raw!r}")
            if field == "selectedTests" and len(parts) != 1:
                raise ValueError(f"Test plan selections must be whole classes: {raw}")
            class_name = parts[0]
            if not any(test.startswith(class_name + "/") for test in compiled):
                raise ValueError(f"{field} references unknown compiled class: {class_name}")
            if len(parts) == 2 and "/".join(parts) not in compiled:
                raise ValueError(f"{field} references unknown compiled test: {'/'.join(parts)}")
            parsed.append(tuple(parts))
        return parsed

    selected = None if selected is None else parse(selected, "selectedTests")
    skipped = parse(skipped, "skippedTests")

    def enabled(test):
        class_name, method = test.split("/")
        is_selected = selected is None or any(
            item[0] == class_name and (len(item) == 1 or item[1] == method)
            for item in selected
        )
        is_skipped = any(
            item[0] == class_name and (len(item) == 1 or item[1] == method)
            for item in skipped
        )
        return is_selected and not is_skipped

    return enabled


def resolve(selection, discovery, phone_plan, ipad_plan):
    standard = selection["standard"]
    if not isinstance(standard, dict):
        raise ValueError("Expected a standard class-to-method map")

    sync_class = selection.get("sync")
    if not isinstance(sync_class, str) or not sync_class.isidentifier():
        raise ValueError("Expected a single Sync UI test class name")
    if sync_class in standard:
        raise ValueError(f"{sync_class} is reserved for the dedicated Sync workflow")

    compiled = compiled_tests(discovery)
    standard_ids = set()
    for name, methods in standard.items():
        if not isinstance(methods, list) or not methods:
            raise ValueError(f"Empty or invalid standard method list: {name}")
        for method in methods:
            if not isinstance(method, str) or method.endswith("()"):
                raise ValueError(f"Expected a plain method name: {name}/{method}")
            selector = test_id(f"{name}/{method}")
            if selector in standard_ids:
                raise ValueError(f"Duplicate standard selector: {selector}")
            standard_ids.add(selector)

    missing = standard_ids - compiled
    if missing:
        raise ValueError(f"Standard iOS UI tests missing from compiled inventory: {', '.join(sorted(missing))}")
    nightly = {
        selector for selector in compiled - standard_ids
        if selector.partition("/")[0] != sync_class
    }
    enabled = {
        "iphone": plan_selectors(phone_plan, "iphone", compiled),
        "ipad": plan_selectors(ipad_plan, "ipad", compiled),
    }
    nightly_by_device = {device: {} for device in enabled}
    eligible = set()
    for selector in sorted(nightly):
        class_name, method = selector.split("/")
        for device, is_enabled in enabled.items():
            if is_enabled(selector):
                nightly_by_device[device].setdefault(class_name, []).append(method)
                eligible.add(selector)

    ineligible = nightly - eligible
    if ineligible:
        raise ValueError("Compiled nightly tests are ineligible on both device plans: "
                         + ", ".join(sorted(ineligible)))
    return {"standard": standard, "nightlyByDevice": nightly_by_device}


def read_json(path):
    return json.loads(path.read_text())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("selection", type=Path)
    parser.add_argument("discovery", type=Path)
    parser.add_argument("phone_plan", type=Path)
    parser.add_argument("ipad_plan", type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(resolve(read_json(args.selection), read_json(args.discovery),
                                 read_json(args.phone_plan), read_json(args.ipad_plan))))
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        sys.exit(f"::error::{error}")


if __name__ == "__main__":
    main()
