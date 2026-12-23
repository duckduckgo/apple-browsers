#!/usr/bin/env python3
"""
String Extraction Verification Script

Verifies that NSLocalizedString calls in source code have been extracted to
string files (.xcstrings, .strings).

Usage:
    python3 verify_string_extraction.py --platform iOS
    python3 verify_string_extraction.py --platform macOS

Copyright © 2025 DuckDuckGo. All rights reserved.
Licensed under the Apache License, Version 2.0
"""

import argparse
import os
import re
import subprocess
import sys
from typing import Dict, List, Optional, Set, Tuple

# Import shared utilities
from localization_utils import (
    get_base_branch,
    get_changed_files,
    get_files_content_at_base,
    get_search_paths,
    parse_strings_file,
    parse_xcstrings,
)

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'smartling'))
from string_catalogs import arguments, explicit_positions, localization_arguments, source_localization

# =============================================================================
# Git Utilities
# =============================================================================

def get_file_diff(file_path: str) -> str:
    """Get the diff for a specific file."""
    base = get_base_branch()
    try:
        result = subprocess.run(
            ['git', 'diff', base, '--', file_path],
            capture_output=True, text=True, check=False
        )
        return result.stdout
    except Exception:
        return ""

def get_file_contents(file_path: str) -> Tuple[str, str]:
    """
    Get both current and base branch contents for a file.

    Returns:
        Tuple of (current_content, base_content)
    """
    try:
        with open(file_path, 'r', encoding='utf-8') as f:
            current_content = f.read()
    except FileNotFoundError:
        return "", ""

    base = get_base_branch()
    try:
        result = subprocess.run(
            ['git', 'show', f'{base}:{file_path}'],
            capture_output=True, text=True, check=False
        )
        base_content = result.stdout if result.returncode == 0 else ""
    except Exception:
        base_content = ""

    return current_content, base_content

# =============================================================================
# NSLocalizedString Extraction
# =============================================================================

def extract_nslocalized_string_keys(content: str) -> Set[str]:
    """
    Extract NSLocalizedString keys from Swift code.

    Handles various formats:
    - NSLocalizedString("key", ...)
    - NSLocalizedString("key", bundle: ..., ...)
    - NSLocalizedString("key", value: "...", ...)
    """
    keys = set()
    pattern = r'NSLocalizedString\s*\(\s*"([^"]+)"'

    for match in re.finditer(pattern, content):
        key = match.group(1)
        keys.add(key)

    return keys

def has_nslocalized_string_changes(file_path: str) -> bool:
    """
    Quickly check if a file has any NSLocalizedString changes.

    Returns True if there are any new or modified NSLocalizedString calls.
    """
    diff = get_file_diff(file_path)
    if not diff:
        return False

    current_content, base_content = get_file_contents(file_path)
    if not current_content:
        return False

    current_keys = extract_nslocalized_string_keys(current_content)
    base_keys = extract_nslocalized_string_keys(base_content)

    if current_keys - base_keys:
        return True

    for key in base_keys & current_keys:
        if call_lookup(current_content, key) != call_lookup(base_content, key):
            return True

    return False

def get_changed_nslocalized_string_keys(file_path: str) -> Tuple[Set[str], Set[str]]:
    """
    Get NSLocalizedString keys that were added or modified in a file.

    Returns:
        Tuple of (new_keys, modified_keys)
    """
    diff = get_file_diff(file_path)
    if not diff:
        return set(), set()

    current_content, base_content = get_file_contents(file_path)
    if not current_content:
        return set(), set()

    current_keys = extract_nslocalized_string_keys(current_content)
    base_keys = extract_nslocalized_string_keys(base_content)

    new_keys = current_keys - base_keys

    modified_keys = set()
    for key in base_keys & current_keys:
        if call_lookup(current_content, key) != call_lookup(base_content, key):
            modified_keys.add(key)

    return new_keys, modified_keys

def call_arguments(content: str, start: int) -> str:
    """The arguments of the call whose opening parenthesis is at start, up to its closing parenthesis."""
    depth = 0
    index = start
    while index < len(content):
        if content.startswith('"""', index):
            end = content.find('"""', index + 3)
            index = len(content) if end == -1 else end + 3
            continue
        char = content[index]
        if char == '"':
            index += 1
            while index < len(content) and content[index] != '"':
                index += 2 if content[index] == '\\' else 1
        elif char == '(':
            depth += 1
        elif char == ')':
            depth -= 1
            if depth == 0:
                return content[start + 1:index]
        index += 1
    return content[start + 1:]


def multiline_literal(body: str, indentation: str) -> str:
    """The contents of a Swift multiline string literal as one escaped literal: each line without the closing
    delimiter's indentation, and lines that end with a backslash joined to the next."""
    lines = [line[len(indentation):] if line.startswith(indentation) else line.lstrip() for line in body.split('\n')]
    return re.sub(r'(?<!\\)((?:\\\\)*)\\\n', r'\1', '\n'.join(lines))


def key_calls(content: str, key: str) -> List[str]:
    """The arguments of each NSLocalizedString call for a key."""
    return [call_arguments(content, content.index('(', match.start()))
            for match in re.finditer(rf'NSLocalizedString\s*\(\s*"{re.escape(key)}"', content)]


def call_signature(arguments: str) -> tuple:
    """Where an NSLocalizedString call looks its string up: its bundle and table."""
    bundle = re.search(r'\bbundle:\s*(#?[\w.]+)', arguments)
    table = re.search(r'\btableName:\s*"([^"]+)"', arguments)
    return bundle.group(1) if bundle else None, table.group(1) if table else None


def call_lookup(content: str, key: str) -> tuple:
    """What each NSLocalizedString call for a key looks up and gives translators: where it looks the string up, its
    value and its comment."""
    return tuple((*call_signature(arguments), call_value(arguments), arguments_comment(arguments))
                 for arguments in key_calls(content, key))


def base_call(base_content: str, key: str, signature: tuple) -> Optional[str]:
    """The base branch's call for a key that looks the string up where a call now does, or else its first one."""
    calls = key_calls(base_content, key)
    matching = [arguments for arguments in calls if call_signature(arguments) == signature]
    return (matching or calls or [None])[0]


def arguments_comment(arguments: str) -> Optional[str]:
    """The translator comment a call's arguments give, or None when it isn't one literal."""
    comment = re.search(r'\bcomment:\s*("""[ \t]*\n.*?\n[ \t]*"""|"(?:[^"\\]|\\.)*")\s*$', arguments, re.DOTALL)
    literal = comment and call_value(comment.group(0), 'comment')
    return None if literal is None else swift_literal_value(literal)


def call_value(arguments: str, label: str = 'value') -> Optional[str]:
    """The value parameter a call's arguments give, or with another label that parameter, as written in the Swift
    literal."""
    multiline = re.search(rf'\b{label}:\s*"""[ \t]*\n(.*?)\n([ \t]*)"""', arguments, re.DOTALL)
    if multiline:
        return multiline_literal(multiline.group(1), multiline.group(2))
    value = re.search(rf'\b{label}:\s*"((?:[^"\\]|\\.)*)"', arguments)
    return value.group(1) if value else None


SWIFT_ESCAPES = {'n': '\n', 't': '\t', 'r': '\r', '0': '\0', '"': '"', "'": "'", '\\': '\\'}


def swift_literal_value(literal: str) -> str:
    """The text of a Swift string literal's contents, with its escapes resolved."""
    return re.sub(r'\\(u\{([0-9a-fA-F]+)\}|.)',
                  lambda m: chr(int(m.group(2), 16)) if m.group(2) else SWIFT_ESCAPES.get(m.group(1), m.group(0)),
                  literal)

# =============================================================================
# String File Parsing
# =============================================================================

def find_string_files(paths: List[str]) -> Dict[str, List[str]]:
    """
    Find English string files in the specified paths.

    For .xcstrings files: includes all (keys are language-agnostic)
    For .strings files: only includes files in en.lproj directories

    Returns:
        Dict mapping file type (xcstrings, strings) to list of file paths
    """
    files = {
        'xcstrings': [],
        'strings': []
    }

    for search_path in paths:
        if not os.path.exists(search_path):
            continue

        for root, _, filenames in os.walk(search_path):
            for filename in filenames:
                file_path = os.path.join(root, filename)
                if filename.endswith('.xcstrings'):
                    # .xcstrings files contain all locales, keys are language-agnostic
                    files['xcstrings'].append(file_path)
                elif filename.endswith('.strings'):
                    # Only check English .strings files
                    parent_dir = os.path.basename(root)
                    if parent_dir == 'en.lproj':
                        files['strings'].append(file_path)

    return files

def check_key_in_xcstrings(key: str, file_path: str) -> bool:
    """Check if a key exists in an .xcstrings file."""
    return key in current_catalog(file_path).get("strings", {})

def check_key_in_strings(key: str, file_path: str) -> bool:
    """Check if a key exists in a .strings file."""
    try:
        with open(file_path, 'r', encoding='utf-8') as f:
            content = f.read()
    except UnicodeDecodeError:
        return False
    except FileNotFoundError:
        return False

    strings = parse_strings_file(content)
    return key in strings

def catalog_english_localizations(key: str, string_files: Dict[str, List[str]]) -> Dict[str, Dict]:
    """The English localization of a key in each String Catalog that has one, by catalog path. Exports for
    Smartling under scripts/assets aren't catalogs of any target."""
    localizations = {}
    for file_path in string_files.get('xcstrings', []):
        if f'{os.sep}scripts{os.sep}assets{os.sep}' in file_path:
            continue
        english = entry_english(current_catalog(file_path).get('strings', {}).get(key), key)
        if english:
            localizations[file_path] = english
    return localizations


def entry_english(entry: Optional[Dict], key: str) -> Optional[Dict]:
    """The English a catalog entry exports: its English localization, or its key when it has none, as for a string
    extracted without a value. None when the catalog doesn't have the key or doesn't translate it."""
    if entry is None or entry.get('shouldTranslate') is False:
        return None
    return source_localization(entry, key, 'en')


_base_catalogs: Dict[str, Dict] = {}
_catalogs: Dict[str, Dict] = {}


def current_catalog(file_path: str) -> Dict:
    """A String Catalog as the change leaves it, read once per check, or empty when it can't be read."""
    if file_path not in _catalogs:
        try:
            with open(file_path, 'r', encoding='utf-8') as f:
                _catalogs[file_path] = parse_xcstrings(f.read())
        except (FileNotFoundError, UnicodeDecodeError):
            _catalogs[file_path] = {}
    return _catalogs[file_path]


def base_english(file_path: str, key: str) -> Optional[Dict]:
    """The English localization of a key in a String Catalog on the base branch, or None if it didn't have the key."""
    if file_path not in _base_catalogs:
        _base_catalogs[file_path] = parse_xcstrings(get_files_content_at_base([file_path]).get(file_path, ''))
    return entry_english(_base_catalogs[file_path].get('strings', {}).get(key), key)


def matches_english(english: Dict, code_value: str) -> bool:
    """Whether a catalog's English is the code's: the same text, or for a plural, whose catalog English reads its
    arguments through variations or substitutions, such as %#@popups@ for %d, the same arguments."""
    if explicit_positions(english.get('stringUnit', {}).get('value', '')) == explicit_positions(code_value):
        return True
    if english.get('variations') or english.get('substitutions'):
        return localization_arguments(english) == arguments(code_value)
    return False


PBX_OBJECT = re.compile(r'^\t\t([0-9A-F]{24}) /\*[^\n]*?\*/ = \{', re.MULTILINE)
PBX_ID = re.compile(r'[0-9A-F]{24}')


def pbx_objects(content: str) -> Dict[str, str]:
    """The body of each object in a project.pbxproj, by its id."""
    objects = {}
    for match in PBX_OBJECT.finditer(content):
        depth, index, quoted = 1, match.end(), False
        while index < len(content) and depth:
            char = content[index]
            if char == '\\' and quoted:
                index += 1
            elif char == '"':
                quoted = not quoted
            elif not quoted and char in '{}':
                depth += 1 if char == '{' else -1
            index += 1
        objects[match.group(1)] = content[match.end():index - 1]
    return objects


def pbx_list(body: str, field: str) -> List[str]:
    match = re.search(rf'\b{field} = \((.*?)\);', body, re.DOTALL)
    if not match:
        return []
    items = [re.sub(r'/\*.*?\*/', '', item).strip() for item in match.group(1).split(',')]
    return [item[1:-1].replace('\\"', '"') if item.startswith('"') else item for item in items if item]


def pbx_value(body: str, field: str) -> Optional[str]:
    match = re.search(rf'\b{field} = ("(?:[^"\\]|\\.)*"|[^;]+);', body)
    if not match:
        return None
    value = match.group(1).strip()
    return value[1:-1] if value.startswith('"') else value


_project_folders: Dict[str, List[Tuple[str, Set[str], List[Tuple[str, Set[str]]]]]] = {}


def project_folders(platform_dir: str) -> List[Tuple[str, Set[str], List[Tuple[str, Set[str]]]]]:
    """The synchronized folders of a platform's Xcode project: each folder's path, the targets it belongs to, and
    its exception sets as (target, paths). For a target the folder belongs to, an exception leaves a file out of it;
    for any other target, it adds the file to that target."""
    if platform_dir not in _project_folders:
        folders = []
        for project in sorted(os.listdir(platform_dir)) if os.path.isdir(platform_dir) else []:
            pbxproj = os.path.join(platform_dir, project, 'project.pbxproj')
            if not project.endswith('.xcodeproj') or not os.path.exists(pbxproj):
                continue
            with open(pbxproj, 'r', encoding='utf-8') as f:
                objects = pbx_objects(f.read())
            owners: Dict[str, Set[str]] = {}
            for object_id, body in objects.items():
                if pbx_value(body, 'isa') == 'PBXNativeTarget':
                    for group in pbx_list(body, 'fileSystemSynchronizedGroups'):
                        owners.setdefault(PBX_ID.search(group).group(0) if PBX_ID.search(group) else group,
                                          set()).add(object_id)
            for object_id, body in objects.items():
                if pbx_value(body, 'isa') != 'PBXFileSystemSynchronizedRootGroup' or not pbx_value(body, 'path'):
                    continue
                exceptions = []
                for exception in PBX_ID.findall(' '.join(pbx_list(body, 'exceptions'))):
                    exception_body = objects.get(exception, '')
                    target = pbx_value(exception_body, 'target')
                    if target:
                        exceptions.append((PBX_ID.search(target).group(0),
                                           set(pbx_list(exception_body, 'membershipExceptions'))))
                folders.append((os.path.normpath(os.path.join(platform_dir, pbx_value(body, 'path'))),
                                owners.get(object_id, set()), exceptions))
        _project_folders[platform_dir] = folders
    return _project_folders[platform_dir]


def file_targets(file_path: str) -> Optional[Set[str]]:
    """The targets that build a file: its Swift package target, or the Xcode project targets of its synchronized
    folder, with the folder's exceptions applied. None when the file is in neither."""
    path = os.path.normpath(file_path)
    parts = path.split(os.sep)
    for index in range(len(parts) - 2, 0, -1):
        if parts[index] == 'Sources' and os.path.exists(os.path.join(*parts[:index], 'Package.swift')):
            return {'package:' + os.path.join(*parts[:index + 2])}
    for folder, owners, exceptions in project_folders(parts[0]):
        if not path.startswith(folder + os.sep):
            continue
        relative = path[len(folder) + 1:]
        targets = set(owners)
        for target, paths in exceptions:
            if any(relative == excepted or relative.startswith(excepted + '/') for excepted in paths):
                if target in owners:
                    targets.discard(target)
                else:
                    targets.add(target)
        return targets
    return None


MODULE_BUNDLES = {'.module', 'Bundle.module', '#bundle', '.aiChat', 'Bundle.aiChat'}
MAIN_BUNDLES = {'.main', 'Bundle.main'}


def owned_catalogs(swift_file: str, key: str, string_files: Dict[str, List[str]]) -> Optional[List[str]]:
    """The String Catalogs a call's string belongs in: the catalog of the call's table in each target that builds
    the code, so a shared source needs it in every one of their catalogs. None when that can't be read: the code
    isn't in a target, or the call reads another bundle's strings, which includes a package's call that reads the
    app's bundle rather than its own. A target that has no catalog of the table is listed by a path that doesn't
    exist, so the string counts as missing from it."""
    current_content, _ = get_file_contents(swift_file)
    targets = file_targets(swift_file)
    if not targets:
        return None
    owned = [call_catalogs(call, targets, string_files) for call in key_calls(current_content, key)]
    if all(catalogs is None for catalogs in owned):
        return None
    return sorted(set().union(*(catalogs for catalogs in owned if catalogs is not None)))


def call_bundle(call: str) -> str:
    """The bundle an NSLocalizedString call reads its string from: the main bundle unless it names another."""
    bundle = re.search(r'\bbundle:\s*(#?[\w.]+)', call)
    return bundle.group(1) if bundle else '.main'


def reads_app_bundle(swift_file: str, key: str) -> bool:
    """Whether a package's call for a key reads the bundle of the app or extension running it, not its own."""
    targets = file_targets(swift_file) or set()
    current_content, _ = get_file_contents(swift_file)
    return any(target.startswith('package:') for target in targets) and any(
        call_bundle(call) in MAIN_BUNDLES for call in key_calls(current_content, key))


def call_catalogs(call: str, targets: Set[str], string_files: Dict[str, List[str]]) -> Optional[List[str]]:
    """The String Catalogs one NSLocalizedString call's string belongs in, as owned_catalogs describes."""
    packaged = any(target.startswith('package:') for target in targets)
    if call_bundle(call) not in (MODULE_BUNDLES if packaged else MAIN_BUNDLES | {'#bundle'}):
        return None
    table = re.search(r'\btableName:\s*"([^"]+)"', call)
    name = f"{table.group(1) if table else 'Localizable'}.xcstrings"
    catalogs = {path: file_targets(path) or set() for path in sorted(string_files.get('xcstrings', []))
                if os.path.basename(path) == name and f'{os.sep}scripts{os.sep}assets{os.sep}' not in path}
    owned = [path for path, owners in catalogs.items() if owners & targets]
    owned += [f'<target {target} has no {name}>' for target in sorted(targets)
              if not any(target in owners for owners in catalogs.values())]
    return owned


def without_states(value):
    if isinstance(value, dict):
        return {k: without_states(v) for k, v in value.items() if k != 'state'}
    return value


def follows_code(path: str, key: str, english: Dict, code_value: str, wording_changed: bool) -> bool:
    """Whether a catalog's English is the code's. A plural whose catalog English only matches the code's arguments
    must also have changed when the code's English did, since the arguments alone don't show a change of wording."""
    if explicit_positions(english.get('stringUnit', {}).get('value', '')) == explicit_positions(code_value):
        return True
    if not matches_english(english, code_value):
        return False
    previous = base_english(path, key)
    return not wording_changed or previous is None or without_states(previous) != without_states(english)


def has_outdated_english(swift_file: str, key: str, string_files: Dict[str, List[str]]) -> bool:
    """Whether a String Catalog a call's string belongs in keeps other English than the call gives, for any call
    for the key. When the catalogs it belongs in can't be read, every catalog that gains the key in this change, or
    had the call's English for it on the base branch, must match. When none is found, one with the call's English
    is enough."""
    current_content, base_content = get_file_contents(swift_file)
    targets = file_targets(swift_file)
    for call in key_calls(current_content, key):
        literal = call_value(call)
        if literal is None:
            continue
        code_value = swift_literal_value(literal)
        owned = call_catalogs(call, targets, string_files) if targets else None
        if owned is not None:
            localizations = {path: english for path in owned
                             if (english := entry_english(current_catalog(path).get('strings', {}).get(key), key))}
        else:
            localizations = catalog_english_localizations(key, string_files)
        if not localizations:
            continue
        previous_call = base_call(base_content, key, call_signature(call))
        base_literal = call_value(previous_call) if previous_call is not None else None
        base_value = None if base_literal is None else swift_literal_value(base_literal)
        wording_changed = previous_call is not None and base_value != code_value
        if owned is not None:
            fed = list(localizations)
        else:
            fed = [path for path in localizations
                   if (previous := base_english(path, key)) is None
                   or (base_value is not None and matches_english(previous, base_value))]
        if fed:
            outdated = not all(follows_code(path, key, localizations[path], code_value, wording_changed) for path in fed)
        else:
            outdated = not any(follows_code(path, key, english, code_value, wording_changed)
                               for path, english in localizations.items())
        if outdated:
            return True
    return False


def has_pinned_english(swift_file: str, key: str, string_files: Dict[str, List[str]]) -> bool:
    """Whether a String Catalog a call's string belongs in marks the English of a call that gives its own as
    "translated" or "needs_review". Xcode then never updates that English from the code. Manual entries and plurals
    are meant to keep the catalog's English. False when the catalogs the string belongs in can't be read."""
    current_content, _ = get_file_contents(swift_file)
    targets = file_targets(swift_file)
    for call in key_calls(current_content, key):
        if call_value(call) is None or not targets:
            continue
        for path in call_catalogs(call, targets, string_files) or []:
            entry = current_catalog(path).get('strings', {}).get(key) or {}
            english = entry.get('localizations', {}).get('en', {})
            if entry.get('extractionState') != 'manual' and 'substitutions' not in english and \
                    english.get('stringUnit', {}).get('state') in ('translated', 'needs_review'):
                return True
    return False


def has_live_entry(key: str, path: str) -> bool:
    """Whether a String Catalog has the key in an entry that isn't stale, so it's exported for translation."""
    entry = current_catalog(path).get('strings', {}).get(key)
    return entry is not None and entry.get('extractionState') != 'stale'


def has_outdated_comment(swift_file: str, key: str, string_files: Dict[str, List[str]]) -> bool:
    """Whether the change gives a call another translator comment that a String Catalog its string belongs in, or
    when those can't be read the catalog that has the key, doesn't have, so Smartling would keep the old one."""
    current_content, base_content = get_file_contents(swift_file)
    targets = file_targets(swift_file)
    for call in key_calls(current_content, key):
        comment = arguments_comment(call)
        previous_call = base_call(base_content, key, call_signature(call))
        if comment is None or previous_call is None or arguments_comment(previous_call) == comment:
            continue
        catalogs = call_catalogs(call, targets, string_files) if targets else None
        if catalogs is None:
            found = find_key_in_string_files(key, string_files)
            catalogs = [found] if found and found.endswith('.xcstrings') else []
        entries = [current_catalog(path).get('strings', {}).get(key) for path in catalogs]
        if any(entry is not None and (entry.get('comment') or '') != comment for entry in entries):
            return True
    return False


def lacks_entry(swift_file: str, key: str, string_files: Dict[str, List[str]], string_file: Optional[str]) -> bool:
    """Whether a String Catalog the string belongs in doesn't have its key, or has only a stale entry. When those
    can't be read, whether no string file of the platform has the key, or only stale String Catalog entries do."""
    owned = owned_catalogs(swift_file, key, string_files)
    if owned is None:
        if not string_file or not string_file.endswith('.xcstrings'):
            return not string_file
        return not any(has_live_entry(key, path) for path in string_files.get('xcstrings', []))
    return any(not has_live_entry(key, path) for path in owned)


def find_key_in_string_files(key: str, string_files: Dict[str, List[str]]) -> Optional[str]:
    """
    Find which string file contains the given key.

    Returns:
        Path to the file containing the key, or None if not found
    """
    for file_path in string_files.get('xcstrings', []):
        if check_key_in_xcstrings(key, file_path):
            return file_path

    for file_path in string_files.get('strings', []):
        if check_key_in_strings(key, file_path):
            return file_path

    return None

def is_file_changed(file_path: str) -> bool:
    """Check if a file was changed in the PR."""
    base = get_base_branch()
    try:
        result = subprocess.run(
            ['git', 'diff', '--name-only', base, '--', file_path],
            capture_output=True, text=True, check=False
        )
        return bool(result.stdout.strip())
    except Exception:
        return False

# =============================================================================
# Main Verification Logic
# =============================================================================

def has_any_nslocalized_string_changes(platform: str) -> bool:
    """
    Check if there are any NSLocalizedString changes in the PR.

    Returns True if any changed Swift files contain NSLocalizedString changes.
    """
    paths = get_search_paths(platform)
    changed_swift_files = get_changed_files(['.swift'], paths)

    if not changed_swift_files:
        return False

    for swift_file in changed_swift_files:
        if os.path.exists(swift_file) and has_nslocalized_string_changes(swift_file):
            return True

    return False

def verify_string_changes(platform: str) -> Tuple[List[str], List[str], List[str], List[str]]:
    """
    Verify that NSLocalizedString calls have been extracted to string files.

    Returns:
        Tuple of (missing_new_keys, missing_modified_keys, app_bundle_keys, pinned_keys)
        Each is a list of strings in format "file_path::key". app_bundle_keys are the changed keys a package reads
        from the app's bundle, which only a warning reports, since which apps' catalogs need them isn't checked.
        pinned_keys are the changed keys whose English Xcode can't update from the code.
    """
    paths = get_search_paths(platform)
    changed_swift_files = get_changed_files(['.swift'], paths)

    if not changed_swift_files:
        return [], [], [], []

    has_changes = False
    files_with_changes = []
    for swift_file in changed_swift_files:
        if os.path.exists(swift_file) and has_nslocalized_string_changes(swift_file):
            has_changes = True
            files_with_changes.append(swift_file)

    if not has_changes:
        return [], [], [], []

    print(f"   Found {len(files_with_changes)} file(s) with NSLocalizedString changes:")
    for swift_file in files_with_changes:
        print(f"     • {swift_file}")

    string_files = find_string_files(paths)

    missing_new_keys = []
    missing_modified_keys = []
    app_bundle_keys = []
    pinned_keys = []

    changed_string_files_cache: Dict[str, bool] = {}
    for swift_file in files_with_changes:
        print(f"\n   Verifying {swift_file}...")
        new_keys, modified_keys = get_changed_nslocalized_string_keys(swift_file)
        app_bundle_keys += [f"{swift_file}::{key}" for key in sorted(new_keys | modified_keys)
                            if reads_app_bundle(swift_file, key)]
        pinned_keys += [f"{swift_file}::{key}" for key in sorted(new_keys | modified_keys)
                        if has_pinned_english(swift_file, key, string_files)]

        for key in new_keys:
            string_file = find_key_in_string_files(key, string_files)
            if lacks_entry(swift_file, key, string_files, string_file):
                missing_new_keys.append(f"{swift_file}::{key}")
            elif has_outdated_english(swift_file, key, string_files):
                missing_modified_keys.append(f"{swift_file}::{key}")
            else:
                print(f"     ✓ Key '{key}' found")

        for key in modified_keys:
            string_file = find_key_in_string_files(key, string_files)
            if lacks_entry(swift_file, key, string_files, string_file):
                missing_modified_keys.append(f"{swift_file}::{key}")
            elif string_file is None or string_file.endswith('.xcstrings'):
                if has_outdated_english(swift_file, key, string_files) or \
                        has_outdated_comment(swift_file, key, string_files):
                    missing_modified_keys.append(f"{swift_file}::{key}")
                else:
                    print(f"     ✓ Key '{key}' found with updated value")
            else:
                if string_file not in changed_string_files_cache:
                    changed_string_files_cache[string_file] = is_file_changed(string_file)
                if changed_string_files_cache[string_file]:
                    print(f"     ✓ Key '{key}' found with updated value")
                else:
                    missing_modified_keys.append(f"{swift_file}::{key}")

    return missing_new_keys, missing_modified_keys, app_bundle_keys, pinned_keys


def keys_by_file_lines(items: List[str]) -> List[str]:
    """Report lines for "file_path::key" items, grouped by file."""
    keys_by_file: Dict[str, List[str]] = {}
    for item in items:
        file_path, key = item.rsplit('::', 1)
        keys_by_file.setdefault(file_path, []).append(key)
    lines = []
    for file_path in sorted(keys_by_file):
        lines.append(f"   • {file_path}")
        lines.extend(f"     Key: {key}" for key in sorted(keys_by_file[file_path]))
    return lines

def main():
    """Main entry point."""
    parser = argparse.ArgumentParser(
        description='Verify NSLocalizedString calls have been extracted to string files'
    )
    parser.add_argument(
        '--platform',
        required=True,
        choices=['iOS', 'macOS'],
        help='Platform to check (iOS or macOS)'
    )

    args = parser.parse_args()

    print(f"🔍 Verifying string extraction for {args.platform}...")

    # Check if there are any NSLocalizedString changes first
    if not has_any_nslocalized_string_changes(args.platform):
        print("\n✅ No NSLocalizedString changes detected")
        sys.exit(0)

    print()

    missing_new_keys, missing_modified_keys, app_bundle_keys, pinned_keys = verify_string_changes(args.platform)

    if app_bundle_keys:
        print("\n⚠️  Package strings read from the app's bundle:")
        print("\n".join(keys_by_file_lines(app_bundle_keys)))
        print("   Each app or extension that runs this code reads these from its own catalog, which this check "
              "doesn't verify. Add them to those catalogs, or read them from the package with bundle: .module.")

    if not missing_new_keys and not missing_modified_keys and not pinned_keys:
        print("\n✅ All NSLocalizedString calls have been extracted to string files")
        sys.exit(0)

    # Report issues
    lines = []

    if missing_new_keys:
        lines.append("\n❌ New strings missing from string files:")
        lines.extend(keys_by_file_lines(missing_new_keys))

    if missing_modified_keys:
        lines.append("\n❌ Modified strings not updated in string files:")
        lines.extend(keys_by_file_lines(missing_modified_keys))

    if pinned_keys:
        lines.append("\n❌ Strings whose English Xcode can't update from the code:")
        lines.extend(keys_by_file_lines(pinned_keys))
        lines.append("   Their String Catalog entries mark English as \"translated\" or \"needs_review\". Change that state to \"new\".")

    lines.append("\n💡 Please build the app and commit the corresponding string files.")

    print("\n".join(lines))
    sys.exit(1)

if __name__ == '__main__':
    main()

