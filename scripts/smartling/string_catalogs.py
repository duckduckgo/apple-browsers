#!/usr/bin/env python3
"""
Moves a platform's String Catalogs to and from Smartling, one Smartling file per catalog.

export: writes the English source of each of the platform's catalogs to <out-dir>/<path>.xcstrings, with the
        catalog's repo path in the file name ('/' as '~'), for upload with Smartling's xcstrings file type.
        Keys stay as they are: Smartling matches a string to its existing translations by key and text.
import: merges each locale's translated entries from the catalogs Smartling returns back into the repo's
        catalogs. Entries Smartling has not translated come back as English with state "needs_review"; they
        are skipped, so they never overwrite a translation. So are entries whose English has changed since the
        job was submitted, and files that don't name a catalog in the repo.

Copyright © 2026 DuckDuckGo. All rights reserved.
Licensed under the Apache License, Version 2.0
"""

import argparse
import json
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
        localizations[locale] = sorted_keys(localization)
        target['localizations'] = {k: localizations[k] for k in sorted(localizations)}
        stats['imported'] += 1
        stats['changed'].add(path)


def import_dir(root: Path, import_dir: Path) -> Dict:
    """Merge every <import_dir>/<locale>/*.xcstrings that Smartling returned into the repo's catalogs."""
    catalogs: Dict[str, Dict] = {}
    stats = {'imported': 0, 'skipped': 0, 'missing': 0, 'outdated': 0, 'unknown': set(), 'changed': set()}
    known = {export_name(path): path for platform in SEARCH_PATHS for path in platform_catalogs(root, platform)}
    for file in sorted(import_dir.glob('*/*.xcstrings')):
        if file.name not in known:
            stats['unknown'].add(file.name)
            continue
        import_locale(root, known[file.name], file.parent.name, load(file), catalogs, stats)
    for path in sorted(stats['changed']):
        (root / path).write_text(dumps(catalogs[path]), encoding='utf-8')
    return stats


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    export_parser = sub.add_parser('export', help="Write the English of a platform's catalogs for Smartling")
    export_parser.add_argument('--platform', required=True, choices=sorted(SEARCH_PATHS))
    export_parser.add_argument('--out-dir', required=True, type=Path)
    import_parser = sub.add_parser('import', help="Merge Smartling's translated catalogs into the platform's catalogs")
    import_parser.add_argument('import_dir', type=Path,
                               help='A folder with <locale>/<exported file name> for each catalog and locale')
    args = parser.parse_args(argv)

    root = repo_root()
    if args.command == 'export':
        files = export(root, args.platform, args.out_dir)
        strings = sum(len(load(file)['strings']) for file in files)
        print(f'Exported {strings} strings from {len(files)} catalogs to {args.out_dir}')
    else:
        stats = import_dir(root, args.import_dir)
        print(f'Imported {stats["imported"]} translations into {len(stats["changed"])} catalogs; '
              f'skipped {stats["skipped"]} not translated, {stats["outdated"]} with changed English, '
              f'{stats["missing"]} no longer in the catalogs')
        for name in sorted(stats['unknown']):
            print(f'Skipped {name}: no catalog in the repo has this name', file=sys.stderr)
    return 0


if __name__ == '__main__':
    sys.exit(main())
