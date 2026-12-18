#!/usr/bin/env python3
"""
Moves a platform's String Catalogs to and from Smartling, one Smartling file per catalog.

export: writes the English source of each of the platform's catalogs to <out-dir>/<path>.xcstrings, with the
        catalog's repo path in the file name ('/' as '~'), for upload with Smartling's xcstrings file type.
        Keys stay as they are: Smartling matches a string to its existing translations by key and text.
import: merges each locale's translated entries from the catalogs Smartling returns back into the repo's
        catalogs. Entries Smartling has not translated come back as English with state "needs_review"; they
        are skipped, so they never overwrite a translation. So are entries whose English has changed since the
        job was submitted, translations that lack a plural form their language uses, or one the catalog's
        translation has and the English still uses, and files that don't name a catalog in the repo.
check-extraction: fails when a build extracted a string from code that its target's catalog doesn't have, has
        marked stale, or has with other English, so a string is never left out of an export, or sent with old
        English, because its catalog wasn't synced.

Copyright © 2026 DuckDuckGo. All rights reserved.
Licensed under the Apache License, Version 2.0
"""

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Dict, Iterator, List, Optional

SEARCH_PATHS = {
    'iOS': ['iOS', 'SharedPackages'],
    'macOS': ['macOS', 'SharedPackages'],
}

PATH_SEPARATOR = '~'
POSITIONAL = re.compile(r'%(\d+)\$')
SPECIFIER = re.compile(r'%(?:(\d+)\$)?([-+ #0\'.\d]*(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfFeEgGcCsSpaA%])')
SUBSTITUTION = re.compile(r'%(?:\d+\$)?#@[^@]*@')


def repo_root() -> Path:
    return Path(__file__).resolve().parents[2]


def platform_catalogs(root: Path, platform: str) -> List[str]:
    """The repo-relative paths of the catalogs a platform sends to Smartling."""
    paths = subprocess.check_output(
        ['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--',
         *[f':(glob){p}/**/*.xcstrings' for p in SEARCH_PATHS[platform]]],
        cwd=root, text=True,
    ).split('\0')
    return sorted(p for p in paths if p and (root / p).exists())


def load(path: Path) -> Dict:
    return json.loads(path.read_text(encoding='utf-8'))


def dumps(catalog: Dict) -> str:
    """Serialize the way Xcode does: two-space indent, ' : ' separators, empty objects on two lines, no final newline."""
    text = json.dumps(catalog, indent=2, separators=(',', ' : '), ensure_ascii=False)
    return re.sub(r'^(\s*)("(?:[^"\\]|\\.)*" : )?\{\}', lambda m: f'{m.group(1)}{m.group(2) or ""}{{\n\n{m.group(1)}}}', text,
                  flags=re.M)


def export_name(path: str) -> str:
    if PATH_SEPARATOR in path:
        raise ValueError(f"Catalog path contains '{PATH_SEPARATOR}': {path}")
    return path.replace('/', PATH_SEPARATOR)


def source_localization(entry: Dict, key: str, source: str) -> Dict:
    localization = entry.get('localizations', {}).get(source)
    if localization:
        return localization
    return {'stringUnit': {'state': 'translated', 'value': key}}


def source_catalog(catalog: Dict) -> Dict:
    """The catalog with only what Smartling translates: each string's English and comment."""
    source = catalog.get('sourceLanguage', 'en')
    strings = {}
    for key, entry in catalog.get('strings', {}).items():
        if entry.get('shouldTranslate') is False or entry.get('extractionState') == 'stale':
            continue
        exported = {}
        if entry.get('comment'):
            exported['comment'] = entry['comment']
        exported['localizations'] = {'en': source_localization(entry, key, source)}
        strings[key] = exported
    return {'sourceLanguage': 'en', 'strings': strings, 'version': catalog.get('version', '1.0')}


def export(root: Path, platform: str, out_dir: Path) -> List[Path]:
    """Write one source catalog per platform catalog into out_dir, replacing what an earlier export left there."""
    out_dir.mkdir(parents=True, exist_ok=True)
    for old in out_dir.glob('*.xcstrings'):
        old.unlink()
    files = []
    for path in platform_catalogs(root, platform):
        catalog = source_catalog(load(root / path))
        if not catalog['strings']:
            continue
        file = out_dir / export_name(path)
        file.write_text(dumps(catalog), encoding='utf-8')
        files.append(file)
    return files


def string_units(localization: Dict) -> Iterator[Dict]:
    """Every stringUnit in a localization, including plural forms and substitutions."""
    if 'stringUnit' in localization:
        yield localization['stringUnit']
    for variations in [localization.get('variations', {})] + [
            s.get('variations', {}) for s in localization.get('substitutions', {}).values()]:
        for cases in variations.values():
            for case in cases.values():
                yield from string_units(case)


def is_translated(localization: Dict) -> bool:
    units = list(string_units(localization))
    return bool(units) and all(unit.get('state') == 'translated' for unit in units)


def variation_cases(localization: Dict, prefix: tuple = ()) -> set:
    """The path of every variation case in a localization that has a string, such as ('plural', 'few') or
    ('count', 'plural', 'many')."""
    cases = set()
    for name, variations in [('', localization.get('variations', {}))] + [
            (sub, s.get('variations', {})) for sub, s in localization.get('substitutions', {}).items()]:
        for kind, kind_cases in variations.items():
            for case, value in kind_cases.items():
                if next(string_units(value), None) is None:
                    continue
                path = prefix + ((name,) if name else ()) + (kind, case)
                cases.add(path)
                cases |= variation_cases(value, path)
    return cases


PLURAL_FORMS = {
    **{locale: {'one', 'other'} for locale in 'bg da de el en es et fi fr hu it nb nl pt sv tr'.split()},
    **{locale: {'one', 'few', 'other'} for locale in 'cs hr lt ro sk'.split()},
    **{locale: {'one', 'few', 'many', 'other'} for locale in 'pl ru uk'.split()},
    'lv': {'zero', 'one', 'other'},
    'sl': {'one', 'two', 'few', 'other'},
}


def lacks_plural_forms(localization: Dict, source: Dict, locale: str) -> bool:
    """Whether a translation lacks a plural variation the English has, or a plural variation of it lacks a form its
    language uses for whole numbers."""
    required = PLURAL_FORMS.get(locale, {'other'})
    forms: Dict[tuple, set] = {case[:-1]: set() for case in variation_cases(source) if case[-2] == 'plural'}
    for case in variation_cases(localization):
        if case[-2] == 'plural':
            forms.setdefault(case[:-1], set()).add(case[-1])
    return any(not required <= cases for cases in forms.values())


def required_cases(existing: Dict, source: Dict, locale: str) -> set:
    """The variation cases of an existing translation that the English still varies by, so a new translation must
    keep them. A case whose variation the English no longer has, or a plural form the language doesn't use for whole
    numbers, may be dropped."""
    source_variations = {case[:-1] for case in variation_cases(source)}
    forms = PLURAL_FORMS.get(locale)
    return {case for case in variation_cases(existing) if case[:-1] in source_variations and (
        forms is None or all(case[i + 1] in forms for i in range(len(case) - 1) if case[i] == 'plural'))}


def sequential_positions(value: str) -> bool:
    numbers = [int(n) for n in POSITIONAL.findall(value)]
    return numbers == list(range(1, len(numbers) + 1))


def same_format(old: Dict, new: Dict) -> bool:
    """Whether two localizations format the same, ignoring positions Smartling adds in order (%d → %1$d)."""
    if old == new:
        return True
    old_units, new_units = list(string_units(sorted_keys(old))), list(string_units(sorted_keys(new)))
    if len(old_units) != len(new_units) or json.dumps(strip_values(old)) != json.dumps(strip_values(new)):
        return False
    for o, n in zip(old_units, new_units):
        o_value, n_value = o.get('value', ''), n.get('value', '')
        if o_value != n_value and not (sequential_positions(n_value) and POSITIONAL.sub('%', n_value) == o_value):
            return False
    return True


def strip_values(localization):
    if isinstance(localization, dict):
        return {k: (None if k == 'value' else strip_values(v)) for k, v in sorted(localization.items())}
    return localization


def sorted_keys(value):
    """Xcode writes every object's keys in order."""
    if isinstance(value, dict):
        return {k: sorted_keys(value[k]) for k in sorted(value)}
    return value


def explicit_positions(value: str, first_argument: int = 1) -> str:
    """The value with every format specifier numbered by the argument it reads, so %@ %d reads as %1$@ %2$d."""
    implicit = iter(range(first_argument, first_argument + value.count('%') + 1))

    def number(match):
        if match.group(2) == '%':
            return match.group(0)
        return f'%{match.group(1) or next(implicit)}${match.group(2)}'
    return SPECIFIER.sub(number, value)


def argument_kind(conversion: str) -> str:
    """The kind of value a conversion reads, so %d, %ld and %lld all read an integer."""
    last = conversion[-1]
    return 'd' if last in 'dDiuUxXoO' else 'f' if last in 'fFeEgGaA' else last


def arguments(value: str, first_argument: int = 1) -> set:
    """The (position, kind) of each argument a value reads, without its plural substitutions."""
    value = SUBSTITUTION.sub('', value).replace('%arg', '')
    return {(int(m.group(1)), argument_kind(m.group(2))) for m in SPECIFIER.finditer(explicit_positions(value, first_argument))
            if m.group(2) != '%'}


def localization_arguments(localization: Dict, first_argument: int = 1) -> set:
    """The arguments a localization reads in any of its forms, including the ones its substitutions read."""
    found = arguments(localization.get('stringUnit', {}).get('value', ''), first_argument)
    for cases in localization.get('variations', {}).values():
        for case in cases.values():
            found |= localization_arguments(case, first_argument)
    for sub in localization.get('substitutions', {}).values():
        position = sub.get('argNum', 1)
        found.add((position, argument_kind(sub.get('formatSpecifier', 'd'))))
        for cases in sub.get('variations', {}).values():
            for case in cases.values():
                found |= localization_arguments(case, position)
    return found


def normalized(localization, first_argument: int = 1):
    """A localization's text and plural structure, without states or the difference between %d and %1$d.
    The variations of a substitution read from its argNum on."""
    if not isinstance(localization, dict):
        return localization
    result = {}
    for k, v in sorted(localization.items()):
        if k == 'state':
            continue
        if k == 'value' and isinstance(v, str):
            result[k] = explicit_positions(v, first_argument)
        elif k == 'substitutions' and isinstance(v, dict):
            result[k] = {name: normalized(sub, sub.get('argNum', 1)) for name, sub in sorted(v.items())}
        else:
            result[k] = normalized(v, first_argument)
    return result


def find_localization(entry: Dict, smartling_locale: str, locale: str) -> Optional[Dict]:
    localizations = entry.get('localizations', {})
    return localizations.get(smartling_locale) or localizations.get(locale)


def import_locale(root: Path, path: str, smartling_locale: str, downloaded: Dict, catalogs: Dict[str, Dict],
                  stats: Dict):
    locale = smartling_locale.split('-')[0]
    for key, entry in downloaded.get('strings', {}).items():
        localization = find_localization(entry, smartling_locale, locale)
        if localization is None:
            continue
        if not is_translated(localization):
            stats['skipped'] += 1
            continue
        if path not in catalogs:
            catalogs[path] = load(root / path)
        target = catalogs[path].get('strings', {}).get(key)
        if target is None or target.get('shouldTranslate') is False or target.get('extractionState') == 'stale':
            stats['missing'] += 1
            continue
        submitted = entry.get('localizations', {}).get('en')
        current = source_localization(target, key, catalogs[path].get('sourceLanguage', 'en'))
        if submitted is not None and normalized(submitted) != normalized(current):
            stats['outdated'] += 1
            continue
        localizations = target.setdefault('localizations', {})
        existing = localizations.get(locale)
        if existing is not None and same_format(existing, localization):
            continue
        if lacks_plural_forms(localization, current, locale) or (
                existing is not None and not required_cases(existing, current, locale) <= variation_cases(localization)):
            stats['incomplete'] += 1
            continue
        localizations[locale] = sorted_keys(localization)
        target['localizations'] = {k: localizations[k] for k in sorted(localizations)}
        stats['imported'] += 1
        stats['changed'].add(path)


def import_dir(root: Path, import_dir: Path) -> Dict:
    """Merge every <import_dir>/<locale>/*.xcstrings that Smartling returned into the repo's catalogs."""
    catalogs: Dict[str, Dict] = {}
    stats = {'imported': 0, 'skipped': 0, 'missing': 0, 'outdated': 0, 'incomplete': 0, 'unknown': set(), 'changed': set()}
    known = {export_name(path): path for platform in SEARCH_PATHS for path in platform_catalogs(root, platform)}
    for file in sorted(import_dir.glob('*/*.xcstrings')):
        if file.name not in known:
            stats['unknown'].add(file.name)
            continue
        import_locale(root, known[file.name], file.parent.name, load(file), catalogs, stats)
    for path in sorted(stats['changed']):
        (root / path).write_text(dumps(catalogs[path]), encoding='utf-8')
    return stats


def preview_lines(source: str) -> set:
    """The line numbers of the #Preview blocks in Swift source: from each #Preview to the brace that closes it."""
    lines, depth, in_preview, opened = set(), 0, False, False
    for number, line in enumerate(source.splitlines(), start=1):
        if not in_preview and line.lstrip().startswith('#Preview'):
            in_preview, depth, opened = True, 0, False
        if in_preview:
            lines.add(number)
            depth += line.count('{') - line.count('}')
            opened = opened or '{' in line
            if opened and depth <= 0:
                in_preview = False
    return lines


def target_dir(stringsdata: Path) -> Path:
    """The build folder of the target that compiled a source file, the one that holds Objects-normal."""
    for parent in stringsdata.parents:
        if parent.name.endswith('.build') and (parent / 'Objects-normal').is_dir():
            return parent
    return stringsdata.parent


def extracted_strings(derived_data: Path) -> Iterator[Dict]:
    """Every string the compiler extracted from code into a build's .stringsdata files, except in #Preview blocks,
    with the build folder of the target that compiled it and, when the code gives one, its English value."""
    previews: Dict[str, set] = {}
    for file in sorted((derived_data / 'Build' / 'Intermediates.noindex').rglob('*.stringsdata')):
        data = load(file)
        source = data.get('source', '')
        for table, strings in data.get('tables', {}).items():
            for string in strings:
                line = string.get('location', {}).get('startingLine', 1)
                if source not in previews:
                    path = Path(source)
                    previews[source] = preview_lines(path.read_text(encoding='utf-8')) if path.is_file() else set()
                if line in previews[source]:
                    continue
                yield {'source': source, 'table': table, 'key': string['key'], 'line': line,
                       'value': string.get('value'), 'target': target_dir(file)}


def compiled_catalogs(derived_data: Path) -> Dict[Path, set]:
    """The catalogs each target's build folder compiles, read from the build's manifests."""
    catalogs: Dict[Path, set] = {}
    for manifest in (derived_data / 'Build' / 'Intermediates.noindex' / 'XCBuildData').glob('*.xcbuilddata/manifest.json'):
        for command in load(manifest).get('commands', {}).values():
            args = command.get('args') or []
            if len(args) > 3 and args[0].endswith('xcstringstool') and args[1] == 'compile' \
                    and '--output-directory' in args:
                out = Path(os.path.realpath(args[args.index('--output-directory') + 1]))
                catalogs.setdefault(out, set()).add(Path(os.path.realpath(args[-1])))
    return catalogs


def owning_catalogs(target: Path, compiled: Dict[Path, set]) -> set:
    """The catalogs of a target: the ones its build folder compiles, and for a Swift package target, the ones of
    its resource bundle, which builds in <package>_<target>-b.build next to the target's <target>-t.build."""
    target = Path(os.path.realpath(target))
    catalogs = set(compiled.get(target, set()))
    if target.name.endswith('-t.build'):
        bundle = f"_{target.name[:-len('-t.build')]}-b.build"
        for out, paths in compiled.items():
            if out.parent == target.parent and out.name.endswith(bundle):
                catalogs |= paths
    return catalogs


def unsynced_strings(root: Path, platform: str, derived_data: Path) -> List[Dict]:
    """The extracted strings that their target's catalog for the string's table doesn't have as a live string, or
    has with English other than the code's."""
    compiled = compiled_catalogs(derived_data)
    if not compiled:
        raise ValueError(f'No build manifest with compiled String Catalogs in {derived_data}')
    real_root = Path(os.path.realpath(root))
    catalogs = {Path(os.path.realpath(root / path)): load(root / path) for path in platform_catalogs(root, platform)}
    strings = []
    values: Dict[tuple, set] = {}
    for string in extracted_strings(derived_data):
        string['owners'] = tuple(sorted(path for path in owning_catalogs(string.pop('target'), compiled)
                                        if path in catalogs and path.stem == string['table']))
        strings.append(string)
        if string['value'] is not None:
            values.setdefault((string['owners'], string['key']), set()).add(explicit_positions(string['value']))
    unsynced = []
    for string in strings:
        owners = string.pop('owners')
        entry = next((catalogs[path].get('strings', {}).get(string['key']) for path in owners
                      if string['key'] in catalogs[path].get('strings', {})), None)
        if not owners:
            string['problem'] = f"its target has no {string['table']}.xcstrings"
        elif entry is None or entry.get('extractionState') == 'stale':
            string['problem'] = f"it is missing from {string['table']}.xcstrings or marked stale there"
        elif len(values.get((owners, string['key']), ())) > 1:
            string['problem'] = "the code uses this key with different English values; give each its own key"
        else:
            english = source_localization(entry, string['key'], 'en')
            if string['value'] is None:
                continue
            if english.get('variations') or english.get('substitutions'):
                if localization_arguments(english) == arguments(string['value']):
                    continue
                string['problem'] = (f"its English in {string['table']}.xcstrings reads other arguments than the code's "
                                     f"\"{string['value']}\"")
            else:
                unit = english.get('stringUnit', {})
                if explicit_positions(unit.get('value', '')) == explicit_positions(string['value']):
                    continue
                string['problem'] = f"its English in {string['table']}.xcstrings is \"{unit.get('value')}\", not the code's"
        source = Path(os.path.realpath(string['source']))
        string['source'] = str(source.relative_to(real_root)) if source.is_relative_to(real_root) else string['source']
        if string not in unsynced:
            unsynced.append(string)
    return unsynced


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    export_parser = sub.add_parser('export', help="Write the English of a platform's catalogs for Smartling")
    export_parser.add_argument('--platform', required=True, choices=sorted(SEARCH_PATHS))
    export_parser.add_argument('--out-dir', required=True, type=Path)
    import_parser = sub.add_parser('import', help="Merge Smartling's translated catalogs into the platform's catalogs")
    import_parser.add_argument('import_dir', type=Path,
                               help='A folder with <locale>/<exported file name> for each catalog and locale')
    check_parser = sub.add_parser('check-extraction',
                                  help="Fail when a build extracted strings the platform's catalogs don't have")
    check_parser.add_argument('--platform', required=True, choices=sorted(SEARCH_PATHS))
    check_parser.add_argument('--derived-data', required=True, type=Path,
                              help='The derived data folder of a build with SWIFT_EMIT_LOC_STRINGS on')
    args = parser.parse_args(argv)

    root = repo_root()
    if args.command == 'check-extraction':
        try:
            unsynced = unsynced_strings(root, args.platform, args.derived_data)
        except ValueError as error:
            print(f'::error::{error}')
            return 1
        for string in unsynced:
            print(f"::error file={string['source']},line={string['line']}::"
                  f"\"{string['key']}\" won't be translated as written: {string['problem']}. "
                  f"Build the target in Xcode to sync the catalog, then commit it.")
        print(f'{len(unsynced)} strings in code are missing from the {args.platform} String Catalogs')
        return 1 if unsynced else 0
    if args.command == 'export':
        files = export(root, args.platform, args.out_dir)
        strings = sum(len(load(file)['strings']) for file in files)
        print(f'Exported {strings} strings from {len(files)} catalogs to {args.out_dir}')
    else:
        stats = import_dir(root, args.import_dir)
        print(f'Imported {stats["imported"]} translations into {len(stats["changed"])} catalogs; '
              f'skipped {stats["skipped"]} not translated, {stats["outdated"]} with changed English, '
              f'{stats["missing"]} no longer in the catalogs, '
              f'{stats["incomplete"]} missing plural forms the catalog has')
        for name in sorted(stats['unknown']):
            print(f'Skipped {name}: no catalog in the repo has this name', file=sys.stderr)
    return 0


if __name__ == '__main__':
    sys.exit(main())
