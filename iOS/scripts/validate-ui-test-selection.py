#!/usr/bin/env python3
"""Check that the CI allowlists classify every conventional iOS XCTest method."""

import json
from pathlib import Path
import re
import sys


DECORATION = r"(?:\w+|@\w+(?:\([^\r\n]*?\))?)"
DECLARATION = re.compile(rf"^(?:{DECORATION}[ \t]+)*(?:class|extension|struct|enum|protocol|actor)[ \t]+(\w+)\b", re.M)
METHOD = re.compile(rf"^[ \t]*(?:{DECORATION}[ \t]+)*func\s+(test\w*)\s*\(", re.M)
IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
TEST_METHOD = re.compile(r"test[A-Za-z0-9_]*")


def selectors_for(classes):
    methods = set()
    for path in Path("iOS/UITests").rglob("*.swift"):
        source = path.read_text()
        declarations = list(DECLARATION.finditer(source))
        boundaries = [match.start() for match in declarations[1:]] + [len(source)]
        for declaration, end in zip(declarations, boundaries):
            owner = declaration[1]
            if owner in classes:
                methods.update(f"{owner}/{match[1]}" for match in METHOD.finditer(source, declaration.end(), end))
    return methods


def validate(selection, classes):
    ordinary = selection["ordinary"]
    nightly = selection["nightly"]
    if not isinstance(ordinary, dict) or not isinstance(nightly, list):
        raise ValueError("Expected ordinary class-to-method map and nightly entry list")

    registered = set()
    for name, methods in ordinary.items():
        if name not in classes or not isinstance(methods, list) or not methods:
            raise ValueError(f"Unknown ordinary class or empty method list: {name}")
        for method in methods:
            if not isinstance(method, str) or not TEST_METHOD.fullmatch(method):
                raise ValueError(f"Invalid ordinary test method: {name}/{method}")
            selector = f"{name}/{method}"
            if selector in registered:
                raise ValueError(f"Duplicate ordinary selector: {selector}")
            registered.add(selector)

    whole_classes = set()
    for entry in nightly:
        selector = entry["selector"]
        devices = entry["devices"]
        name, separator, method = selector.partition("/")
        if name not in classes or not IDENTIFIER.fullmatch(name) or (separator and not TEST_METHOD.fullmatch(method)):
            raise ValueError(f"Invalid nightly selector: {selector}")
        if (not isinstance(devices, list) or not devices
                or any(device not in ("iphone", "ipad") for device in devices)
                or len(set(devices)) != len(devices)):
            raise ValueError(f"Invalid device list for {selector}: {devices}")
        if selector in registered:
            raise ValueError(f"Duplicate or overlapping selector: {selector}")
        registered.add(selector)
        if not separator:
            whole_classes.add(name)

    for selector in registered:
        name, separator, _ = selector.partition("/")
        if separator and name in whole_classes:
            raise ValueError(f"Whole-class nightly registration overlaps {selector}")

    discovered = selectors_for(classes)
    missing = {selector for selector in discovered - registered if selector.split("/")[0] not in whole_classes}
    if missing:
        raise ValueError(f"Unclassified iOS UI tests: {', '.join(sorted(missing))}")
    unknown = {selector for selector in registered - discovered if "/" in selector}
    if unknown:
        raise ValueError(f"Selectors without a test declaration: {', '.join(sorted(unknown))}")


if __name__ == "__main__":
    try:
        validate(json.loads(Path(".github/ios-ui-test-selection.json").read_text()), set(json.loads(sys.argv[1])))
    except (ValueError, KeyError, TypeError, AttributeError) as error:
        sys.exit(f"::error::{error}")
