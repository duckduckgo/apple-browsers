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
    r"%arg|%(?:(?P<variable_position>\d+)\$)?#@(?P<variable>[^@\s]+)@|%%"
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

def specifiers(value: str, first_position: int = 1) -> Tuple[Dict[int, str], Dict[str, Set[int]]]:
    """Return the format specifiers by argument position, and the stringsdict and xcstrings plural variables with the
    argument positions they read. An xcstrings variant's %arg marker is the variable '%arg', with no position.
    Positional specifiers keep their position; the others, plural variables included, are numbered in order among
    themselves from first_position. A plural variant's unnumbered specifiers start at the position of its variable in
    the format key, since Foundation formats them with the variable's argument."""
    positions, variables, sequence = {}, {}, first_position - 1
    for match in SPECIFIER.finditer(value):
        if match[0] == '%%':
            continue
        if match[0] == '%arg':
            variables.setdefault('%arg', set())
        elif match['variable']:
            if not match['variable_position']:
                sequence += 1
            position = int(match['variable_position']) if match['variable_position'] else sequence
            variables.setdefault(match['variable'], set()).add(position)
        else:
            if not match['position']:
                sequence += 1
            position = int(match['position']) if match['position'] else sequence
            kind = SPECIFIER_TYPES.get(match['type'], match['type'])
            positions[position] = kind if positions.get(position, kind) == kind else f'{positions[position]} and {kind}'
    return positions, variables


def placeholder_problem(translation: str, english: List[str], plural: bool, first_position: int = 1) -> Optional[str]:
    """Describe how the translation's format specifiers differ from English, or return None when they match. A plural
    variant is compared with each English variant of its plural, and may leave out a specifier, since languages word
    their plural categories differently. Unnumbered specifiers start at first_position, the argument position of a
    plural variant's variable. English without specifiers is never formatted, so a percent sign in its translation is
    just text."""
    english_positions: Dict[int, Set[str]] = {}
    english_variables: Set[str] = set()
    for value in english:
        value_positions, value_variables = specifiers(value, first_position)
        for position, kind in value_positions.items():
            english_positions.setdefault(position, set()).add(kind)
        english_variables |= set(value_variables)
    if not english_positions and not english_variables:
        return None
    positions, variables = specifiers(translation, first_position)
    unknown = set(variables) - english_variables - {'%arg'}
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
    missing_variables = english_variables - {'%arg'} - set(variables)
    if missing_variables and not plural:
        return f"Missing plural variable {', '.join(sorted(missing_variables))}"
    return None


def binding_problem(translation: str, english: List[str], first_position: int = 1) -> Optional[str]:
    """Describe a plural variable the translation binds to an argument that English doesn't bind it to."""
    english_variables: Dict[str, Set[int]] = {}
    for value in english:
        for variable, positions in specifiers(value, first_position)[1].items():
            english_variables.setdefault(variable, set()).update(positions)
    for variable, positions in sorted(specifiers(translation, first_position)[1].items()):
        extra = positions - english_variables.get(variable, positions)
        if extra:
            english_positions = ' or '.join(str(position) for position in sorted(english_variables[variable]))
            return f"Plural variable {variable} is argument {min(extra)}, English has {english_positions}"
    return None


def bind_substitutions(value: str, localization: dict) -> str:
    """Number each unnumbered substitution in an xcstrings value with its argNum, which binds it to its argument
    whatever its order in the text: `%#@total@` with argNum 2 becomes `%2$#@total@`."""
    substitutions = localization.get('substitutions')
    if not isinstance(substitutions, dict):
        return value
    def bind(match: re.Match) -> str:
        if match[0] == '%%':
            return match[0]
        substitution = substitutions.get(match[1])
        argument = substitution.get('argNum') if isinstance(substitution, dict) else None
        return f'%{argument}$#@{match[1]}@' if isinstance(argument, int) else match[0]
    return re.sub(r'%%|%#@([^@\s]+)@', bind, value)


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


def declared_argument(argument, specifier) -> Optional[str]:
    """The format specifier an xcstrings substitution declares for its plural variable, such as %2$d. Foundation
    formats every variant of the plural with it, so a variant may only read that argument as that type, even when no
    English variant shows it."""
    if not isinstance(argument, int) or isinstance(argument, bool):
        return None
    return f'%{argument}${specifier or "d"}'


def specifier_kind(specifier) -> str:
    return SPECIFIER_TYPES.get(str(specifier or 'd')[-1:], str(specifier))


def argument_problem(name: str, argument, english_argument) -> Optional[str]:
    if argument == english_argument:
        return None
    return f"Plural variable {name} is argument {argument}, English has {english_argument}"


def specifier_problem(name: str, specifier, english_specifier) -> Optional[str]:
    kind, english_kind = specifier_kind(specifier), specifier_kind(english_specifier)
    return None if kind == english_kind else f"Plural variable {name} is {kind}, English has {english_kind}"


def substitution_problems(translation: Dict, english: Dict) -> List[str]:
    """Describe each substitution of an xcstrings translation that reads another argument, or formats it as another
    type, than the English substitution of the same name. Foundation formats a plural variable with the translation's
    own argNum and formatSpecifier, so a different one reads the wrong argument."""
    problems = []
    english_substitutions = english.get('substitutions') if isinstance(english.get('substitutions'), dict) else {}
    substitutions = translation.get('substitutions') if isinstance(translation.get('substitutions'), dict) else {}
    for name, substitution in sorted(substitutions.items()):
        source = english_substitutions.get(name)
        if not isinstance(substitution, dict) or not isinstance(source, dict):
            continue
        problem = (argument_problem(name, substitution.get('argNum'), source.get('argNum'))
                   or specifier_problem(name, substitution.get('formatSpecifier'), source.get('formatSpecifier')))
        if problem:
            problems.append(problem)
    return problems


def format_problems(translation: str, english: str, plural: bool, first_position: int = 1,
                    english_variants: Optional[List[str]] = None) -> List[str]:
    """Every rule's problem with a translation, compared with the English text at the same place. A plural variant's
    specifiers are compared with every English variant of its plural, english_variants, since a language's plural
    categories don't match English's. Unnumbered specifiers start at first_position, the argument a plural variant's
    substitution reads."""
    problems = [placeholder_problem(translation, english_variants or [english], plural, first_position)
                or binding_problem(translation, english_variants or [english], first_position),
                link_problem(translation, english),
                tag_problem(translation, english)]
    return [problem for problem in problems if problem]
