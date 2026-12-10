#!/usr/bin/env python3
"""
Rules that compare a translation with its English: format specifiers, markdown links and HTML tags. Each returns a
description of the difference, or None when the translation keeps what English has.

Copyright © 2026 DuckDuckGo. All rights reserved.
Licensed under the Apache License, Version 2.0
"""

import re
from collections import Counter
from typing import Dict, List, Optional, Set, Tuple

SPECIFIER = re.compile(
    r"%arg|%(?:(?P<variable_position>\d+)\$)?#@(?P<variable>\w+)@|%%"
    r"|%(?:(?P<position>\d+)\$)?[-+#0']*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j|L)?(?P<type>[@dDiuUxXoOfFeEgGcCsSaAp])"
)
SPECIFIER_TYPES = {
    **dict.fromkeys('dDiuUxXoOcC', 'integer'),
    **dict.fromkeys('fFeEgGaA', 'decimal'),
    '@': 'object',
    's': 'C string',
    'S': 'C string',
    'p': 'pointer',
}

def specifiers(value: str) -> Tuple[Dict[int, str], Set[str]]:
    """Return the format specifiers by argument position, and the stringsdict and xcstrings plural variables.
    Positional specifiers keep their position; the others, plural variables included, are numbered in order among
    themselves, which is how a stringsdict plural's own %d refers to its count."""
    positions, variables, sequence = {}, set(), 0
    for match in SPECIFIER.finditer(value):
        if match[0] == '%%':
            continue
        if match[0] == '%arg':
            variables.add('arg')
        elif match['variable']:
            variables.add(match['variable'])
            if not match['variable_position']:
                sequence += 1
        else:
            if not match['position']:
                sequence += 1
            position = int(match['position']) if match['position'] else sequence
            positions[position] = SPECIFIER_TYPES.get(match['type'], match['type'])
    return positions, variables


def placeholder_problem(translation: str, english: List[str], plural: bool) -> Optional[str]:
    """Describe how the translation's format specifiers differ from English, or return None when they match. A plural
    variant is compared with each English variant of its plural, and may leave out a specifier, since languages word
    their plural categories differently. English without specifiers is never formatted, so a percent sign in its
    translation is just text."""
    english_positions: Dict[int, Set[str]] = {}
    english_variables: Set[str] = set()
    for value in english:
        value_positions, value_variables = specifiers(value)
        for position, kind in value_positions.items():
            english_positions.setdefault(position, set()).add(kind)
        english_variables |= value_variables
    if not english_positions and not english_variables:
        return None
    positions, variables = specifiers(translation)
    unknown = variables - english_variables - {'arg'}
    if unknown:
        return f"Unknown plural variable {', '.join(sorted(unknown))}"
    for position, kind in sorted(positions.items()):
        if position not in english_positions:
            return f'Extra {kind} argument {position}'
        if kind not in english_positions[position]:
            return f"Argument {position} is {kind}, English has {' or '.join(sorted(english_positions[position]))}"
    missing = sorted(set(english_positions) - set(positions))
    if missing and not plural:
        return f"Missing argument {', '.join(str(position) for position in missing)}"
    if english_variables - {'arg'} - variables and not plural:
        return f"Missing plural variable {', '.join(sorted(english_variables - {'arg'} - variables))}"
    return None


LINK = re.compile(r'\[[^\]]*\]\((?P<target>[^()\s]+)\)')
TAG = re.compile(r'<(?P<closing>/?)(?P<name>[A-Za-z][\w-]*)\b[^<>]*?(?P<self_closing>/?)>')


def link_problem(translation: str, english: str) -> Optional[str]:
    """Describe the English markdown links the translation doesn't keep. A link with a space before its target, or a
    changed target, renders as plain text, so it counts as missing."""
    missing = Counter(LINK.findall(english)) - Counter(LINK.findall(translation))
    if not missing:
        return None
    return f"Missing link to {', '.join(sorted(missing.elements()))}"


def tags(value: str) -> Counter:
    return Counter(f"<{match['closing']}{match['name'].lower()}{match['self_closing']}>" for match in TAG.finditer(value))


def tag_problem(translation: str, english: str) -> Optional[str]:
    """Describe the HTML tags the translation drops or adds compared with English, which has to have some."""
    expected = tags(english)
    if not expected:
        return None
    found = tags(translation)
    missing, extra = expected - found, found - expected
    if missing:
        names = sorted(missing.elements())
        return f"Missing tag{'s' if len(names) > 1 else ''} {', '.join(names)}"
    if extra:
        names = sorted(extra.elements(), key=lambda name: (name.lstrip('</'), name.startswith('</')))
        return f"Extra tag{'s' if len(names) > 1 else ''} {', '.join(names)}"
    return None


def format_problems(translation: str, english: str, plural: bool) -> List[str]:
    """Every rule's problem with a translation, compared with the English text at the same place."""
    problems = [placeholder_problem(translation, [english], plural), link_problem(translation, english),
                tag_problem(translation, english)]
    return [problem for problem in problems if problem]
