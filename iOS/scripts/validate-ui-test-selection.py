#!/usr/bin/env python3
"""Resolve iOS UI test selection from Xcode and verify worker reports."""

import argparse
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET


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


def require_matches(expected, actual, label):
    differences = []
    for description, identifiers in (("missing", expected - actual), ("unexpected", actual - expected)):
        if identifiers:
            differences.append(f"{description}: {', '.join(sorted(identifiers))}")
    if differences:
        raise ValueError(f"{label} differs from selection ({'; '.join(differences)})")


def resolve(selection, discovery):
    standard = selection["standard"]
    if not isinstance(standard, dict):
        raise ValueError("Expected a standard class-to-method map")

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
    nightly = {}
    for selector in sorted(compiled - standard_ids):
        name, method = selector.split("/")
        nightly.setdefault(name, []).append(method)
    return {"standard": standard, "nightly": nightly}


def native_test_ids(nodes):
    for node in nodes:
        if node["nodeType"] == "Test Case":
            yield test_id(node["nodeIdentifier"])
        else:
            yield from native_test_ids(node.get("children", []))


def verify_report(expected, native, junit):
    if not expected:
        raise ValueError("No expected XCTest methods for this job")
    # Identity sets preserve skips and collapse repeated attempts without
    # changing the result data used by the JUnit publisher.
    require_matches(expected, set(native_test_ids(native["testNodes"])), "XCResult test inventory")
    junit_ids = {
        test_id(f"{test.attrib['classname'].removeprefix('UI_Tests.')}/{test.attrib['name']}")
        for test in junit.iter("testcase")
    }
    require_matches(expected, junit_ids, "JUnit test inventory")


def read_json(path):
    return json.loads(path.read_text())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    resolve_command = commands.add_parser("resolve", help="Resolve a manifest against Xcode enumeration")
    resolve_command.add_argument("selection", type=Path)
    resolve_command.add_argument("discovery", type=Path)
    report_command = commands.add_parser("report", help="Verify XCResult and JUnit identities")
    report_command.add_argument("expected", type=Path)
    report_command.add_argument("native", type=Path)
    report_command.add_argument("junit", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "resolve":
            print(json.dumps(resolve(read_json(args.selection), read_json(args.discovery))))
        else:
            expected = {test_id(line) for line in args.expected.read_text().splitlines()}
            verify_report(expected, read_json(args.native), ET.parse(args.junit))
    except (OSError, ValueError, KeyError, TypeError, AttributeError, ET.ParseError) as error:
        sys.exit(f"::error::{error}")


if __name__ == "__main__":
    main()
