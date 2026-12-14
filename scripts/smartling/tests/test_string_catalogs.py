#!/usr/bin/env python3

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parents[1]))

import string_catalogs  # noqa: E402

REPO = Path(__file__).resolve().parents[3]


def unit(value, state='translated'):
    return {'stringUnit': {'state': state, 'value': value}}


def plural(forms, state='translated'):
    return {'variations': {'plural': {k: unit(v, state) for k, v in forms.items()}}}


def catalog(strings):
    return {'sourceLanguage': 'en', 'strings': strings, 'version': '1.0'}


class RepoTestCase(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        subprocess.run(['git', 'init', '-q'], cwd=self.root, check=True)

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, path, content):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(string_catalogs.dumps(content), encoding='utf-8')
        subprocess.run(['git', 'add', path], cwd=self.root, check=True)

    def read(self, path):
        return json.loads((self.root / path).read_text(encoding='utf-8'))

    def downloaded(self, locale, strings):
        file = self.root / 'download' / locale / 'en.xcstrings'
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(json.dumps(catalog(strings)), encoding='utf-8')
        return self.root / 'download'


class SerializationTests(unittest.TestCase):

    def test_reproduces_every_catalog_in_the_repo_byte_for_byte(self):
        paths = subprocess.check_output(['git', 'ls-files', '*.xcstrings'], cwd=REPO, text=True).split()
        self.assertTrue(paths)
        for path in paths:
            raw = (REPO / path).read_text(encoding='utf-8')
            self.assertEqual(string_catalogs.dumps(json.loads(raw)), raw, path)


class ExportTests(RepoTestCase):

    def test_prefixes_each_key_with_its_catalog_so_tables_with_the_same_key_stay_apart(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({'title': {'localizations': {'en': unit('Settings')}}}))
        self.write('SharedPackages/B/Localizable.xcstrings', catalog({'title': {'localizations': {'en': unit('Chat')}}}))
        self.write('iOS/C/Localizable.xcstrings', catalog({'title': {'localizations': {'en': unit('Tabs')}}}))

        exported = string_catalogs.export(self.root, 'macOS')

        self.assertEqual(exported['strings'], {
            'SharedPackages/B/Localizable.xcstrings:title': {'localizations': {'en': unit('Chat')}},
            'macOS/A/Localizable.xcstrings:title': {'localizations': {'en': unit('Settings')}},
        })

    def test_sends_the_key_as_english_when_a_catalog_has_no_english_value(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({'Add Bookmark': {'comment': 'Menu item'}}))

        exported = string_catalogs.export(self.root, 'macOS')

        self.assertEqual(exported['strings']['macOS/A/Localizable.xcstrings:Add Bookmark'],
                         {'comment': 'Menu item', 'localizations': {'en': unit('Add Bookmark')}})

    def test_leaves_out_strings_marked_not_to_translate(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({
            'DuckDuckGo': {'shouldTranslate': False},
            'ok': {'localizations': {'en': unit('OK')}},
        }))

        exported = string_catalogs.export(self.root, 'macOS')

        self.assertEqual(list(exported['strings']), ['macOS/A/Localizable.xcstrings:ok'])

    def test_keeps_plural_variations_in_the_source(self):
        source = plural({'one': '%d chat', 'other': '%d chats'}, state='new')
        self.write('macOS/A/Localizable.xcstrings', catalog({'chats': {'localizations': {'en': source}}}))

        exported = string_catalogs.export(self.root, 'macOS')

        self.assertEqual(exported['strings']['macOS/A/Localizable.xcstrings:chats']['localizations']['en'], source)


class ImportTests(RepoTestCase):

    PATH = 'macOS/A/Localizable.xcstrings'

    def test_imports_translated_entries_into_the_locale_without_region(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK')}}}))
        folder = self.downloaded('pl-PL', {f'{self.PATH}:ok': {'localizations': {'pl-PL': unit('Dobrze')}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['ok']['localizations'],
                         {'en': unit('OK'), 'pl': unit('Dobrze')})
        self.assertEqual(stats['imported'], 1)

    def test_never_overwrites_a_translation_with_an_entry_smartling_has_not_translated(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK'), 'pl': unit('Dobrze')}}}))
        folder = self.downloaded('pl-PL', {f'{self.PATH}:ok': {'localizations': {'pl-PL': unit('OK', 'needs_review')}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['ok']['localizations']['pl'], unit('Dobrze'))
        self.assertEqual(stats['skipped'], 1)

    def test_imports_every_plural_form_and_skips_partly_translated_plurals(self):
        self.write(self.PATH, catalog({
            'chats': {'localizations': {'en': plural({'one': '%d chat', 'other': '%d chats'})}},
            'tabs': {'localizations': {'en': plural({'one': '%d tab', 'other': '%d tabs'})}},
        }))
        chats = plural({'one': '%1$d czat', 'few': '%1$d czaty', 'many': '%1$d czatów', 'other': '%1$d czatu'})
        tabs = plural({'one': '%1$d karta', 'other': '%1$d kart'})
        tabs['variations']['plural']['few'] = unit('%d tabs', 'needs_review')
        folder = self.downloaded('pl-PL', {
            f'{self.PATH}:chats': {'localizations': {'pl-PL': chats}},
            f'{self.PATH}:tabs': {'localizations': {'pl-PL': tabs}},
        })

        string_catalogs.import_dir(self.root, folder)

        strings = self.read(self.PATH)['strings']
        self.assertEqual(strings['chats']['localizations']['pl'], chats)
        self.assertNotIn('pl', strings['tabs']['localizations'])

    def test_keeps_the_existing_value_when_smartling_only_numbers_the_specifiers(self):
        existing = unit('%@ i %d karty')
        self.write(self.PATH, catalog({'x': {'localizations': {'en': unit('%@ and %d tabs'), 'pl': existing}}}))
        before = (self.root / self.PATH).read_bytes()
        folder = self.downloaded('pl-PL', {f'{self.PATH}:x': {'localizations': {'pl-PL': unit('%1$@ i %2$d karty')}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual((self.root / self.PATH).read_bytes(), before)
        self.assertEqual(stats['imported'], 0)

    def test_takes_a_reordered_translation(self):
        self.write(self.PATH, catalog({'x': {'localizations': {'en': unit('%1$@ of %2$@'), 'pl': unit('%1$@ z %2$@')}}}))
        folder = self.downloaded('pl-PL', {f'{self.PATH}:x': {'localizations': {'pl-PL': unit('%2$@: %1$@')}}})

        string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['x']['localizations']['pl'], unit('%2$@: %1$@'))

    def test_ignores_keys_and_catalogs_that_no_longer_exist(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK')}}}))
        before = (self.root / self.PATH).read_bytes()
        folder = self.downloaded('de-DE', {
            f'{self.PATH}:removed': {'localizations': {'de-DE': unit('Weg')}},
            'macOS/Gone/Localizable.xcstrings:ok': {'localizations': {'de-DE': unit('OK')}},
        })

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual((self.root / self.PATH).read_bytes(), before)
        self.assertFalse((self.root / 'macOS/Gone').exists())
        self.assertEqual(stats['missing'], 2)

    def test_round_trips_keys_that_contain_colons(self):
        key = 'Open: %@.xcstrings:x'
        self.write(self.PATH, catalog({key: {'localizations': {'en': unit(key)}}}))
        exported = string_catalogs.export(self.root, 'macOS')
        bundled = next(iter(exported['strings']))
        folder = self.downloaded('fr-FR', {bundled: {'localizations': {'fr-FR': unit('Ouvrir : %@.xcstrings:x')}}})

        string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings'][key]['localizations']['fr'], unit('Ouvrir : %@.xcstrings:x'))

    def test_writes_the_catalog_in_xcode_format_with_sorted_locales(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK'), 'pl': unit('Dobrze')}}}))
        folder = self.downloaded('de-DE', {f'{self.PATH}:ok': {'localizations': {'de-DE': {
            'stringUnit': {'value': 'OK!', 'state': 'translated'}}}}})

        string_catalogs.import_dir(self.root, folder)

        raw = (self.root / self.PATH).read_text(encoding='utf-8')
        self.assertEqual(list(json.loads(raw)['strings']['ok']['localizations']), ['de', 'en', 'pl'])
        self.assertEqual(raw, string_catalogs.dumps(string_catalogs.sorted_keys(json.loads(raw))))
        self.assertEqual(raw, string_catalogs.dumps(json.loads(raw)))
        self.assertFalse(raw.endswith('\n'))


if __name__ == '__main__':
    unittest.main()
