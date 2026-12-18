#!/usr/bin/env python3
"""
Markdown Marker Consistency Check

Verifies that markdown bold markers (`**`) in localized strings match the
English source. Smartling occasionally returns translations where the `**`
markers are dropped, unpaired, or have a stray space next to a delimiter;
because our SwiftUI rendering uses `Text(LocalizedStringKey(...))`, any of these
makes the affected words render literal asterisks or lose the bold styling.

For each key, a locale's value is flagged when:
  - its `**` count differs from the English source count, or
  - its `**` count is odd (an unpaired marker), or
  - a bold span has whitespace adjacent to a `**` delimiter (e.g. `**text **`),
    which markdown won't render as bold even though the count is balanced.

Modes:
  - Default (PR check): only inspects keys whose value changed vs the base
    branch, so it flags regressions introduced by the PR without choking on the
    pre-existing backlog.
  - --all (audit): scans every string in the platform for a full sweep.

Supports .strings (English from en.lproj) and .xcstrings (String Catalogs).

Usage:
    python3 check_marker_consistency.py --platform iOS
    python3 check_marker_consistency.py --platform macOS --all

Exit code is 1 when any issue is found, 0 otherwise.

Copyright © 2025 DuckDuckGo. All rights reserved.
Licensed under the Apache License, Version 2.0
"""

import argparse
import os
import re
import sys
from typing import Callable, Dict, List, Optional, Set, Tuple

from localization_utils import (
    get_changed_files,
    get_files_content_at_base,
    get_search_paths,
    parse_strings_file,
    parse_stringsdict_file_full,
    parse_xcstrings,
)
from translation_rules import bind_substitutions, declared_argument

MARKER = "**"

# (display_key, file, locale, issues) where issues is a list of descriptions
Finding = Tuple[str, str, str, List[str]]
# (english, translation, subpath of the value in its localization[, first_position, english_variants]) -> issues
Rule = Callable[..., List[str]]
LocalizationRule = Callable[[Dict, Dict], List[str]]


def count_markers(value: str) -> int:
    """Count non-overlapping `**` occurrences in a string value."""
    return value.count(MARKER) if value else 0


def read_file(path: str) -> str:
    try:
        with open(path, "r", encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        return ""


def flatten_localization(entry: Dict, prefix: str = "", field: str = "value") -> Dict[str, str]:
    """Flatten one .xcstrings localization entry to {subpath: value}.

    Recurses through stringUnit, variations (plural/device), and substitutions
    (named plural arguments, which themselves nest variations), so every
    translatable leaf is captured.
    """
    leaves: Dict[str, str] = {}
    if not isinstance(entry, dict):
        return leaves
    string_unit = entry.get("stringUnit")
    if isinstance(string_unit, dict) and isinstance(string_unit.get(field), str):
        leaves[prefix] = string_unit[field]
    variations = entry.get("variations")
    if isinstance(variations, dict):
        for kind, cases in variations.items():
            if not isinstance(cases, dict):
                continue
            for case_name, case_entry in cases.items():
                key = f"{prefix}.{kind}.{case_name}" if prefix else f"{kind}.{case_name}"
                leaves.update(flatten_localization(case_entry, key, field))
    substitutions = entry.get("substitutions")
    if isinstance(substitutions, dict):
        for name, sub_entry in substitutions.items():
            key = f"{prefix}.sub:{name}" if prefix else f"sub:{name}"
            leaves.update(flatten_localization(sub_entry, key, field))
    return leaves


_WS_ESCAPES = (("\\n", "\n"), ("\\t", "\t"), ("\\r", "\r"))


PLURAL_CATEGORIES = {"zero", "one", "two", "few", "many", "other"}


def plural_group(sub_path: str) -> Optional[str]:
    """The subpath without its plural category, which every variant of the same plural shares, or None."""
    parts = sub_path.split(".") if sub_path else []
    for index in range(1, len(parts)):
        if parts[index - 1] == "plural" and parts[index] in PLURAL_CATEGORIES:
            return ".".join(parts[:index] + parts[index + 1:])
    return None


def english_counterparts(sub_path: str, source_leaves: Dict[str, str]) -> Tuple[Optional[str], List[str]]:
    """The English to compare a translation with, as the release check does: a plural variant's specifiers with every
    English variant of its plural, since English has no "few" and its "one" may say "1", and its other rules with the
    same or the "other" variant. Anything else with the English at the same subpath."""
    group = plural_group(sub_path)
    variants = {path: value for path, value in source_leaves.items() if group and plural_group(path) == group}
    if not variants:
        same = source_leaves.get(sub_path)
        return same, [same] if same is not None else []
    same = source_leaves.get(sub_path)
    if same is None:
        same = next((value for path, value in variants.items() if path.split(".")[-1] == "other"), None)
    return same, list(variants.values())


def without_states(value):
    """A localization without its review states, which change without changing what the app shows."""
    if isinstance(value, dict):
        return {k: without_states(v) for k, v in value.items() if k != "state"}
    return value


def substitution_bindings(localization) -> Dict[str, tuple]:
    """The argument and format each substitution of a localization reads, by its path."""
    bindings: Dict[str, tuple] = {}
    for sub_path in flatten_localization(localization or {}):
        parts = sub_path.split(".")
        for index, part in enumerate(parts):
            if part.startswith("sub:"):
                substitution = substitution_at(localization, ".".join(parts[:index + 1])) or {}
                bindings[".".join(parts[:index + 1])] = (substitution.get("argNum"), substitution.get("formatSpecifier"))
    return bindings


def substitution_at(localization: Dict, sub_path: str) -> Optional[Dict]:
    """The innermost substitution on the path of a value at sub_path, or None outside a substitution."""
    node, substitution, parts, index = localization, None, sub_path.split(".") if sub_path else [], 0
    while index < len(parts) and isinstance(node, dict):
        if parts[index].startswith("sub:"):
            node = node.get("substitutions", {}).get(parts[index][len("sub:"):])
            substitution = node if isinstance(node, dict) else substitution
            index += 1
        else:
            cases = node.get("variations", {}).get(parts[index], {})
            node = cases.get(parts[index + 1]) if index + 1 < len(parts) and isinstance(cases, dict) else None
            index += 2
    return substitution


def argument_position(localization: Dict, sub_path: str) -> Optional[int]:
    """The argument a value at sub_path reads its unnumbered specifiers from: the argNum of the innermost
    substitution on its path, or None outside a substitution."""
    argument = (substitution_at(localization, sub_path) or {}).get("argNum")
    return argument if isinstance(argument, int) and not isinstance(argument, bool) else None


def _edge_whitespace(segment: str) -> bool:
    """True if a bold-content segment starts/ends with whitespace.

    Counts literal .strings escapes (\\n, \\t, \\r) as whitespace: the regex
    .strings parser keeps them escaped, but they decode to real whitespace at
    runtime, so `**Text\\n**` renders broken just like `**Text **`.
    """
    probe = segment
    for escape, real in _WS_ESCAPES:
        probe = probe.replace(escape, real)
    return bool(probe) and probe != probe.strip()


def marker_issues(source_value: str, loc_value: str) -> List[str]:
    """Return a list of problem descriptions for a translation. Empty == fine.

    Detects three classes:
      - count mismatch / unpaired markers (vs the English source), and
      - whitespace adjacent to a `**` delimiter (won't render as bold).
    """
    en = count_markers(source_value)
    loc = count_markers(loc_value)
    issues: List[str] = []

    if loc != en or loc % 2 != 0:
        if loc % 2 != 0:
            category = "UNPAIRED"
        elif en == 0 and loc > 0:
            category = "ADDED"
        elif loc > en:
            category = "EXTRA"
        else:
            category = "DROPPED"
        issues.append(f"{loc} marker(s) vs {en} in source [{category}]")

    # Whitespace next to a delimiter: split into segments; odd-index segments are
    # the bold content. Any leading/trailing whitespace there means a `**` sits
    # next to a space and won't render. Only meaningful when markers are paired.
    if loc % 2 == 0 and loc > 0:
        segments = loc_value.split(MARKER)
        bad = [segments[i] for i in range(1, len(segments), 2)
               if _edge_whitespace(segments[i])]
        if bad:
            rendered = ", ".join(repr(b) for b in bad)
            issues.append(f"space inside bold delimiter: {rendered} [WHITESPACE]")

    return issues


def marker_rule(source_value: str, loc_value: str, _sub_path: str, _first_position: int = 1,
                _english_variants: List[str] = None) -> List[str]:
    return marker_issues(source_value, loc_value)


def en_sibling_path(strings_path: str) -> str:
    """en.lproj sibling of a <locale>.lproj/<name>.strings path."""
    parent = os.path.dirname(os.path.dirname(strings_path))
    return os.path.join(parent, "en.lproj", os.path.basename(strings_path))


# =============================================================================
# .strings
# =============================================================================

def check_strings_file(path: str, only_changed_keys=None, rule: Rule = marker_rule) -> List[Finding]:
    locale_dir = os.path.basename(os.path.dirname(path))
    if locale_dir in ("en.lproj", "Base.lproj"):
        return []
    en_path = en_sibling_path(path)
    if not os.path.exists(en_path):
        return []
    english = parse_strings_file(read_file(en_path))
    translated = parse_strings_file(read_file(path))
    locale = locale_dir[: -len(".lproj")]
    findings: List[Finding] = []
    for key, value in translated.items():
        if only_changed_keys is not None and key not in only_changed_keys:
            continue
        if key not in english:
            continue
        issues = rule(english[key], value, "")
        if issues:
            findings.append((key, path, locale, issues))
    return findings


# =============================================================================
# .xcstrings
# =============================================================================

def unescape_strings_value(value: str) -> str:
    escapes = {'n': '\n', 't': '\t', 'r': '\r', '"': '"', '\\': '\\'}
    return re.sub(r'\\(u[0-9a-fA-F]{4}|U[0-9a-fA-F]{4}|.)',
                  lambda m: chr(int(m.group(1)[1:], 16)) if len(m.group(1)) == 5 else escapes.get(m.group(1), m.group(1)),
                  value)


def plist_strings(value) -> Set[str]:
    if isinstance(value, str):
        return {value}
    if isinstance(value, dict):
        return set().union(*[plist_strings(v) for v in value.values()]) if value else set()
    return set()


def legacy_translations(catalog_path: str, locales: List[str]) -> Dict[str, Dict[str, Set[str]]]:
    """The base branch's .strings and .stringsdict translations for a catalog that replaced them in this PR."""
    parent, table = os.path.dirname(catalog_path), os.path.splitext(os.path.basename(catalog_path))[0]
    files = {locale: [os.path.join(parent, f"{locale}.lproj", f"{table}{suffix}") for suffix in (".strings", ".stringsdict")]
             for locale in locales}
    base = get_files_content_at_base([file for pair in files.values() for file in pair])
    translations: Dict[str, Dict[str, Set[str]]] = {}
    for locale, (strings_file, stringsdict_file) in files.items():
        values = translations.setdefault(locale, {})
        for key, value in parse_strings_file(base.get(strings_file, "")).items():
            values.setdefault(unescape_strings_value(key), set()).add(unescape_strings_value(value))
        for key, entry in parse_stringsdict_file_full(base.get(stringsdict_file, "")).items():
            values.setdefault(key, set()).update(plist_strings(entry))
    return translations


def check_xcstrings_data(new_data: Dict, path: str, old_data: Dict = None, rule: Rule = marker_rule,
                         recheck_on_source_change: bool = True,
                         carried_over: Dict[str, Dict[str, Set[str]]] = None,
                         localization_rule: Optional[LocalizationRule] = None) -> List[Finding]:
    source_lang = new_data.get("sourceLanguage", "en")
    findings: List[Finding] = []
    old_strings = (old_data or {}).get("strings", {})
    for key, entry in new_data.get("strings", {}).items():
        localizations = entry.get("localizations", {})
        if not isinstance(localizations, dict):
            continue
        if source_lang in localizations:
            source_leaves = flatten_localization(localizations[source_lang])
        else:
            source_leaves = {"": key}
        old_locs = old_strings.get(key, {}).get("localizations", {}) if old_data is not None else {}
        # If the English source for this key changed, every locale leaf must be
        # re-checked — not just leaves that themselves changed — because a
        # source-only marker edit now mismatches the untouched translations.
        old_source_leaves = (flatten_localization(old_locs.get(source_lang, {}))
                             if source_lang in old_locs else {"": key})
        source_changed = recheck_on_source_change and old_data is not None and old_source_leaves != source_leaves
        for locale, loc_entry in localizations.items():
            if locale == source_lang:
                continue
            new_leaves = flatten_localization(loc_entry)
            old_leaves = flatten_localization(old_locs.get(locale, {})) if old_data is not None else {}
            old_states = flatten_localization(old_locs.get(locale, {}), field="state")
            approved = {sub_path for sub_path, state in flatten_localization(loc_entry, field="state").items()
                        if state == "translated" and old_states.get(sub_path, "translated") != "translated"}
            if localization_rule and (old_data is None or source_changed or approved
                                      or without_states(old_locs.get(locale)) != without_states(loc_entry)):
                issues = localization_rule(loc_entry, localizations.get(source_lang, {}))
                if issues:
                    findings.append((key, path, locale, issues))
            rebound = substitution_bindings(loc_entry) != substitution_bindings(old_locs.get(locale))
            for sub_path, loc_value in new_leaves.items():
                if old_data is not None and not source_changed and not rebound and sub_path not in approved \
                        and old_leaves.get(sub_path) == loc_value:
                    continue
                if loc_value in (carried_over or {}).get(locale, {}).get(key, set()):
                    continue
                source_value, english_variants = english_counterparts(sub_path, source_leaves)
                if source_value is None:
                    continue
                english_localization = localizations.get(source_lang, {})
                position = argument_position(english_localization, sub_path) or argument_position(loc_entry, sub_path) or 1
                english_substitution = substitution_at(english_localization, sub_path)
                declared = english_substitution and declared_argument(english_substitution.get("argNum"),
                                                                      english_substitution.get("formatSpecifier"))
                if declared and english_variants and plural_group(sub_path):
                    english_variants = english_variants + [declared]
                issues = rule(bind_substitutions(source_value, english_localization),
                              bind_substitutions(loc_value, loc_entry), sub_path, position,
                              [bind_substitutions(value, english_localization) for value in english_variants])
                if issues:
                    display_key = f"{key} [{sub_path}]" if sub_path else key
                    findings.append((display_key, path, locale, issues))
    return findings


# =============================================================================
# Modes
# =============================================================================

def check_changed(platform: str, rule: Rule = marker_rule, recheck_on_source_change: bool = True,
                  localization_rule: Optional[LocalizationRule] = None) -> List[Finding]:
    """PR mode: keys changed vs the base branch, plus, with recheck_on_source_change, every locale of any key
    whose English source changed — a source-only marker edit must re-check the
    existing (unchanged) translations against the new source."""
    paths = get_search_paths(platform)
    findings: List[Finding] = []

    # ---- .strings ----
    # A "unit" is one (lproj-parent, filename) the PR touched via en.lproj or any
    # locale. For each, check every sibling locale for the union of
    # (source-changed keys) and (that locale's own changed keys).
    units = set()
    for path in get_changed_files([".strings"], paths):
        if os.path.basename(os.path.dirname(path)) == "Base.lproj":
            continue
        units.add((os.path.dirname(os.path.dirname(path)), os.path.basename(path)))

    for parent, filename in sorted(units):
        en_path = os.path.join(parent, "en.lproj", filename)
        if not os.path.exists(en_path):
            continue
        locale_paths = [os.path.join(parent, d, filename)
                        for d in sorted(os.listdir(parent))
                        if d.endswith(".lproj") and d not in ("en.lproj", "Base.lproj")
                        and os.path.exists(os.path.join(parent, d, filename))]
        base = get_files_content_at_base([en_path] + locale_paths)
        en_old = parse_strings_file(base.get(en_path, ""))
        en_new = parse_strings_file(read_file(en_path))
        source_changed = {k for k in set(en_old) | set(en_new) if en_old.get(k) != en_new.get(k)}
        for loc_path in locale_paths:
            loc_old = parse_strings_file(base.get(loc_path, ""))
            loc_new = parse_strings_file(read_file(loc_path))
            loc_changed = {k for k, v in loc_new.items() if loc_old.get(k) != v}
            keys = (source_changed if recheck_on_source_change else set()) | loc_changed
            if keys:
                findings.extend(check_strings_file(loc_path, only_changed_keys=keys, rule=rule))

    # ---- .xcstrings ----
    xcstrings_files = get_changed_files([".xcstrings"], paths)
    base_xc = get_files_content_at_base(xcstrings_files)
    for path in xcstrings_files:
        new_data = parse_xcstrings(read_file(path))
        old_data = parse_xcstrings(base_xc.get(path, ""))
        carried_over = None
        if not base_xc.get(path):
            locales = sorted({locale for entry in new_data.get("strings", {}).values()
                              for locale in entry.get("localizations", {})})
            carried_over = legacy_translations(path, locales)
        findings.extend(check_xcstrings_data(new_data, path, old_data=old_data, rule=rule,
                                             recheck_on_source_change=recheck_on_source_change,
                                             carried_over=carried_over,
                                             localization_rule=localization_rule))

    return findings


def check_all(platform: str, rule: Rule = marker_rule,
              localization_rule: Optional[LocalizationRule] = None) -> List[Finding]:
    """Audit mode: every string in the platform."""
    findings: List[Finding] = []
    for root_path in get_search_paths(platform):
        for dirpath, _dirs, filenames in os.walk(root_path):
            if any(skip in dirpath for skip in (".build", "DerivedData", "node_modules")):
                continue
            for filename in filenames:
                full = os.path.join(dirpath, filename)
                if filename.endswith(".strings"):
                    findings.extend(check_strings_file(full, rule=rule))
                elif filename.endswith(".xcstrings"):
                    findings.extend(check_xcstrings_data(parse_xcstrings(read_file(full)), full, rule=rule,
                                                         localization_rule=localization_rule))
    return findings


def report(findings: List[Finding], mode_label: str) -> int:
    if not findings:
        print("✅ No markdown marker issues found.")
        return 0

    by_key: Dict[Tuple[str, str], List[Tuple[str, List[str]]]] = {}
    for key, path, locale, issues in findings:
        by_key.setdefault((key, path), []).append((locale, issues))

    print(f"⚠️  Found {len(findings)} markdown marker issue(s) {mode_label} "
          f"across {len(by_key)} key(s):\n")
    for (key, path), locales in sorted(by_key.items()):
        print(f"  {key}  ({path})")
        for locale, issues in sorted(locales):
            for issue in issues:
                print(f"      {locale}: {issue}")
        print()
    print("Each translation's ** bold markers must match the English source. "
          "Fix the affected translations at the Smartling source.")
    print("Legend: UNPAIRED = odd marker count; DROPPED = fewer markers than "
          "source (missing); EXTRA = more markers than source; ADDED = source has "
          "none but translation does (often wrong content); WHITESPACE = a space "
          "sits next to a ** delimiter so it won't render as bold.")
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Check markdown bold marker consistency.")
    parser.add_argument("--platform", required=True, choices=["iOS", "macOS"])
    parser.add_argument("--all", action="store_true",
                        help="Audit every string instead of only PR changes.")
    args = parser.parse_args()

    if args.all:
        return report(check_all(args.platform), mode_label="in the tree")
    return report(check_changed(args.platform), mode_label="introduced by this PR")


if __name__ == "__main__":
    sys.exit(main())
