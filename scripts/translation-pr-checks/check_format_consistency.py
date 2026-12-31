#!/usr/bin/env python3
"""
Format Consistency Check

Verifies that translations keep the format specifiers (`%@`, `%1$d`, `%#@items@`), markdown links and HTML tags of
their English source. Smartling sometimes returns translations that mangle them (`1$@`, `[text] (url)`, a dropped
`<br />`), and the app then shows raw placeholders, loses an argument or renders a link as plain text. They only show
up in translated builds, so they go unnoticed.

Modes:
  - Default (PR check): only inspects translations that changed vs the base branch, so it flags what the PR brings in
    without failing on the existing backlog. A change to the English alone isn't checked: its translations are
    updated later, through Smartling.
  - --all (audit): scans every translation in the platform.

Supports .strings (English from en.lproj) and .xcstrings (String Catalogs).

Usage:
    python3 check_format_consistency.py --platform iOS
    python3 check_format_consistency.py --platform macOS --all

Exit code is 1 when any issue is found, 0 otherwise.

Copyright © 2026 DuckDuckGo. All rights reserved.
Licensed under the Apache License, Version 2.0
"""

import argparse
import sys
from typing import Dict, List, Tuple

from check_marker_consistency import Finding, check_all, check_changed
from translation_rules import format_problems, substitution_problems

PLURAL_CATEGORIES = {"zero", "one", "two", "few", "many", "other"}


def is_plural(sub_path: str) -> bool:
    return any(part in PLURAL_CATEGORIES for part in sub_path.split("."))


def format_rule(source_value: str, loc_value: str, sub_path: str, first_position: int = 1,
                english_variants: List[str] = None) -> List[str]:
    return format_problems(loc_value, source_value, plural=is_plural(sub_path), first_position=first_position,
                           english_variants=english_variants)


def report(findings: List[Finding], mode_label: str) -> int:
    if not findings:
        print("✅ No format specifier, link or tag issues found.")
        return 0

    by_key: Dict[Tuple[str, str], List[Tuple[str, List[str]]]] = {}
    for key, path, locale, issues in findings:
        by_key.setdefault((key, path), []).append((locale, issues))

    print(f"⚠️  Found {len(findings)} translation(s) with format issues {mode_label} "
          f"across {len(by_key)} key(s):\n")
    for (key, path), locales in sorted(by_key.items()):
        print(f"  {key}  ({path})")
        for locale, issues in sorted(locales):
            for issue in issues:
                print(f"      {locale}: {issue}")
        print()
    print("Each translation must keep the format specifiers, markdown links and HTML tags of its English source. "
          "Fix the affected translations in Smartling: a fix made only in the repo is overwritten by the next import.")
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Check translations keep the specifiers, links and tags of English.")
    parser.add_argument("--platform", required=True, choices=["iOS", "macOS"])
    parser.add_argument("--all", action="store_true", help="Audit every translation instead of only PR changes.")
    args = parser.parse_args()

    if args.all:
        return report(check_all(args.platform, rule=format_rule, localization_rule=substitution_problems),
                      mode_label="in the tree")
    return report(check_changed(args.platform, rule=format_rule, recheck_on_source_change=False,
                                localization_rule=substitution_problems),
                  mode_label="introduced by this PR")


if __name__ == "__main__":
    sys.exit(main())
