#!/usr/bin/env python3
"""
Moves a platform's String Catalogs to and from Smartling as one String Catalog.

export: writes every catalog of the platform into one catalog with the English source, each key prefixed with
        its catalog's path ("<path>:<key>"), for upload with Smartling's xcstrings file type.
import: merges each locale's translated entries from the catalogs Smartling returns back into the platform's
        catalogs. Entries Smartling has not translated come back as English with state "needs_review"; they
        are skipped, so they never overwrite a translation.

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

KEY_SEPARATOR = '.xcstrings:'
POSITIONAL = re.compile(r'%(\d+)\$')


def repo_root() -> Path:
    return Path(subprocess.check_output(['git', 'rev-parse', '--show-toplevel'], text=True).strip())


def platform_catalogs(root: Path, platform: str) -> List[str]:
    """The repo-relative paths of the catalogs a platform sends to Smartling."""
    paths = subprocess.check_output(
        ['git', 'ls-files', '--', *[f':(glob){p}/**/*.xcstrings' for p in SEARCH_PATHS[platform]]],
        cwd=root, text=True,
    ).split('\n')
    return sorted(p for p in paths if p)


def load(path: Path) -> Dict:
    return json.loads(path.read_text(encoding='utf-8'))


def dumps(catalog: Dict) -> str:
    """Serialize the way Xcode does: two-space indent, ' : ' separators, empty objects on two lines, no final newline."""
    text = json.dumps(catalog, indent=2, separators=(',', ' : '), ensure_ascii=False)
    return re.sub(r'^(\s*)("[^"]*" : )?\{\}', lambda m: f'{m.group(1)}{m.group(2) or ""}{{\n\n{m.group(1)}}}', text,
                  flags=re.M)


def bundle_key(path: str, key: str) -> str:
    return f'{path}:{key}'


def split_bundle_key(bundle: str) -> tuple:
    index = bundle.find(KEY_SEPARATOR)
    if index < 0:
        raise ValueError(f'Not a bundled key: {bundle!r}')
    end = index + len(KEY_SEPARATOR)
    return bundle[:end - 1], bundle[end:]


def source_localization(entry: Dict, key: str, source: str) -> Dict:
    localization = entry.get('localizations', {}).get(source)
    if localization:
        return localization
    return {'stringUnit': {'state': 'translated', 'value': key}}


def export(root: Path, platform: str) -> Dict:
    strings = {}
    for path in platform_catalogs(root, platform):
        catalog = load(root / path)
        source = catalog.get('sourceLanguage', 'en')
        for key, entry in catalog.get('strings', {}).items():
            if entry.get('shouldTranslate') is False:
                continue
            bundled = {}
            if entry.get('comment'):
                bundled['comment'] = entry['comment']
            bundled['localizations'] = {'en': source_localization(entry, key, source)}
            strings[bundle_key(path, key)] = bundled
    return {'sourceLanguage': 'en', 'strings': strings, 'version': '1.0'}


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
    old_units, new_units = list(string_units(old)), list(string_units(new))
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


def find_localization(entry: Dict, smartling_locale: str, locale: str) -> Optional[Dict]:
    localizations = entry.get('localizations', {})
    return localizations.get(smartling_locale) or localizations.get(locale)


def import_locale(root: Path, smartling_locale: str, downloaded: Dict, catalogs: Dict[str, Dict], stats: Dict):
    locale = smartling_locale.split('-')[0]
    for bundled, entry in downloaded.get('strings', {}).items():
        path, key = split_bundle_key(bundled)
        localization = find_localization(entry, smartling_locale, locale)
        if localization is None:
            continue
        if not is_translated(localization):
            stats['skipped'] += 1
            continue
        if path not in catalogs:
            if not (root / path).exists():
                stats['missing'] += 1
                continue
            catalogs[path] = load(root / path)
        target = catalogs[path].get('strings', {}).get(key)
        if target is None:
            stats['missing'] += 1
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
    stats = {'imported': 0, 'skipped': 0, 'missing': 0, 'changed': set()}
    for file in sorted(import_dir.glob('*/*.xcstrings')):
        import_locale(root, file.parent.name, load(file), catalogs, stats)
    for path in sorted(stats['changed']):
        (root / path).write_text(dumps(catalogs[path]), encoding='utf-8')
    return stats


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    export_parser = sub.add_parser('export', help="Write a platform's catalogs into one catalog for Smartling")
    export_parser.add_argument('--platform', required=True, choices=sorted(SEARCH_PATHS))
    export_parser.add_argument('--out', required=True, type=Path)
    import_parser = sub.add_parser('import', help="Merge Smartling's translated catalogs into the platform's catalogs")
    import_parser.add_argument('import_dir', type=Path, help='A folder with one <locale>/<name>.xcstrings per locale')
    args = parser.parse_args(argv)

    root = repo_root()
    if args.command == 'export':
        catalog = export(root, args.platform)
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(dumps(catalog), encoding='utf-8')
        print(f'Exported {len(catalog["strings"])} strings from {len(platform_catalogs(root, args.platform))} '
              f'catalogs to {args.out}')
    else:
        stats = import_dir(root, args.import_dir)
        print(f'Imported {stats["imported"]} translations into {len(stats["changed"])} catalogs; '
              f'skipped {stats["skipped"]} not translated, {stats["missing"]} no longer in the catalogs')
    return 0


if __name__ == '__main__':
    sys.exit(main())
