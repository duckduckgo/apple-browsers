#!/usr/bin/env python3
"""Merge JUnit XML reports into one <testsuites> document."""

import sys
import xml.etree.ElementTree as ET


def merge(paths):
    merged = ET.Element("testsuites")
    totals = {"tests": 0, "failures": 0, "errors": 0, "skipped": 0}
    for path in paths:
        root = ET.parse(path).getroot()
        suites = [root] if root.tag == "testsuite" else list(root)
        for suite in suites:
            merged.append(suite)
            for key in totals:
                totals[key] += int(suite.get(key, 0))
    for key, value in totals.items():
        merged.set(key, str(value))
    return ET.ElementTree(merged)


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("usage: merge-junit-reports.py OUTPUT INPUT...")
    merge(sys.argv[2:]).write(sys.argv[1], encoding="UTF-8", xml_declaration=True)
