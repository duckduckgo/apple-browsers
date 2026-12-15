#!/usr/bin/env python3

import contextlib
import io
import json
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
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

    def downloaded(self, locale, strings, path='macOS/A/Localizable.xcstrings'):
        file = self.root / 'download' / locale / string_catalogs.export_name(path)
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(json.dumps(catalog(strings)), encoding='utf-8')
        return self.root / 'download'

    def export(self, platform='macOS'):
        files = string_catalogs.export(self.root, platform, self.root / 'export')
        return {f.name: json.loads(f.read_text(encoding='utf-8'))['strings'] for f in files}


class SerializationTests(unittest.TestCase):

    def test_writes_an_empty_entry_with_a_quoted_key_on_two_lines(self):
        text = string_catalogs.dumps(catalog({'Tap "Done"': {}}))

        self.assertIn('"Tap \\"Done\\"" : {\n\n    }', text)

    def test_reproduces_every_catalog_in_the_repo_byte_for_byte(self):
        paths = subprocess.check_output(['git', 'ls-files', '*.xcstrings'], cwd=REPO, text=True).split()
        self.assertTrue(paths)
        for path in paths:
            raw = (REPO / path).read_text(encoding='utf-8')
            self.assertEqual(string_catalogs.dumps(json.loads(raw)), raw, path)


class ExportTests(RepoTestCase):

    def test_skips_a_catalog_deleted_but_not_yet_staged(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({'ok': {'localizations': {'en': unit('OK')}}}))
        self.write('macOS/B/Localizable.xcstrings', catalog({'ok': {'localizations': {'en': unit('OK')}}}))
        (self.root / 'macOS/B/Localizable.xcstrings').unlink()

        self.assertEqual(list(self.export()), ['macOS~A~Localizable.xcstrings'])

    def test_finds_catalogs_in_folders_with_non_ascii_names(self):
        self.write('macOS/Café/Localizable.xcstrings', catalog({'ok': {'localizations': {'en': unit('OK')}}}))

        self.assertEqual(list(self.export()), ['macOS~Café~Localizable.xcstrings'])

    def test_exports_the_catalogs_of_the_checkout_that_holds_the_script(self):
        script = REPO / 'scripts/smartling/string_catalogs.py'
        out = self.root / 'out'

        subprocess.run([sys.executable, str(script), 'export', '--platform', 'macOS', '--out-dir', str(out)],
                       cwd=self.root, check=True, capture_output=True)

        self.assertIn('macOS~DuckDuckGo~Localization~Localizable.xcstrings', [f.name for f in out.iterdir()])

    def test_writes_one_file_per_catalog_of_the_platform_with_its_keys_unchanged(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({'title': {'localizations': {'en': unit('Settings')}}}))
        self.write('SharedPackages/B/Localizable.xcstrings', catalog({'title': {'localizations': {'en': unit('Chat')}}}))
        self.write('iOS/C/Localizable.xcstrings', catalog({'title': {'localizations': {'en': unit('Tabs')}}}))

        self.assertEqual(self.export(), {
            'SharedPackages~B~Localizable.xcstrings': {'title': {'localizations': {'en': unit('Chat')}}},
            'macOS~A~Localizable.xcstrings': {'title': {'localizations': {'en': unit('Settings')}}},
        })

    def test_sends_only_english_and_comments(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({'ok': {
            'comment': 'Button', 'extractionState': 'manual',
            'localizations': {'en': unit('OK'), 'pl': unit('Dobrze')},
        }}))

        self.assertEqual(self.export()['macOS~A~Localizable.xcstrings'],
                         {'ok': {'comment': 'Button', 'localizations': {'en': unit('OK')}}})

    def test_sends_the_key_as_english_when_a_catalog_has_no_english_value(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({'Add Bookmark': {'comment': 'Menu item'}}))

        self.assertEqual(self.export()['macOS~A~Localizable.xcstrings']['Add Bookmark'],
                         {'comment': 'Menu item', 'localizations': {'en': unit('Add Bookmark')}})

    def test_leaves_out_strings_not_to_translate_stale_strings_and_catalogs_left_empty(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({
            'DuckDuckGo': {'shouldTranslate': False},
            'old.key': {'extractionState': 'stale', 'localizations': {'pl': unit('Stary')}},
            'ok': {'localizations': {'en': unit('OK')}},
        }))
        self.write('macOS/B/AppStore.xcstrings', catalog({}))

        self.assertEqual(self.export(), {'macOS~A~Localizable.xcstrings': {'ok': {'localizations': {'en': unit('OK')}}}})

    def test_keeps_plural_variations_in_the_source(self):
        source = plural({'one': '%d chat', 'other': '%d chats'}, state='new')
        self.write('macOS/A/Localizable.xcstrings', catalog({'chats': {'localizations': {'en': source}}}))

        self.assertEqual(self.export()['macOS~A~Localizable.xcstrings']['chats']['localizations']['en'], source)

    def test_replaces_files_an_earlier_export_left_behind(self):
        self.write('macOS/A/Localizable.xcstrings', catalog({'ok': {'localizations': {'en': unit('OK')}}}))
        stale = self.root / 'export' / 'macOS~Removed~Localizable.xcstrings'
        stale.parent.mkdir(parents=True)
        stale.write_text('{}', encoding='utf-8')

        self.assertEqual(list(self.export()), ['macOS~A~Localizable.xcstrings'])


class ImportTests(RepoTestCase):

    PATH = 'macOS/A/Localizable.xcstrings'

    def test_imports_translated_entries_into_the_locale_without_region(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK')}}}))
        folder = self.downloaded('pl-PL', {'ok': {'localizations': {'pl-PL': unit('Dobrze')}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['ok']['localizations'],
                         {'en': unit('OK'), 'pl': unit('Dobrze')})
        self.assertEqual(stats['imported'], 1)

    def test_never_overwrites_a_translation_with_an_entry_smartling_has_not_translated(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK'), 'pl': unit('Dobrze')}}}))
        folder = self.downloaded('pl-PL', {'ok': {'localizations': {'pl-PL': unit('OK', 'needs_review')}}})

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
            'chats': {'localizations': {'pl-PL': chats}},
            'tabs': {'localizations': {'pl-PL': tabs}},
        })

        string_catalogs.import_dir(self.root, folder)

        strings = self.read(self.PATH)['strings']
        self.assertEqual(strings['chats']['localizations']['pl'], chats)
        self.assertNotIn('pl', strings['tabs']['localizations'])

    def test_keeps_the_existing_value_when_smartling_only_numbers_the_specifiers(self):
        existing = unit('%@ i %d karty')
        self.write(self.PATH, catalog({'x': {'localizations': {'en': unit('%@ and %d tabs'), 'pl': existing}}}))
        before = (self.root / self.PATH).read_bytes()
        folder = self.downloaded('pl-PL', {'x': {'localizations': {'pl-PL': unit('%1$@ i %2$d karty')}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual((self.root / self.PATH).read_bytes(), before)
        self.assertEqual(stats['imported'], 0)

    def test_takes_a_plural_correction_listed_in_another_order(self):
        self.write(self.PATH, catalog({'x': {'localizations': {
            'en': plural({'one': '%d tab', 'other': '%d tabs'}),
            'de': plural({'one': '%d Tabs', 'other': '%d Tab'})}}}))
        corrected = {'variations': {'plural': {'other': unit('%d Tabs'), 'one': unit('%d Tab')}}}
        folder = self.downloaded('de-DE', {'x': {'localizations': {'de-DE': corrected}}})

        string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['x']['localizations']['de'],
                         plural({'one': '%d Tab', 'other': '%d Tabs'}))

    def test_keeps_a_translation_whose_plural_forms_the_download_lacks(self):
        existing = plural({'one': '%d czat', 'few': '%d czaty', 'many': '%d czatów', 'other': '%d czatu'})
        self.write(self.PATH, catalog({'chats': {'localizations': {
            'en': plural({'one': '%d chat', 'other': '%d chats'}), 'pl': existing}}}))
        folder = self.downloaded('pl-PL', {'chats': {'localizations': {
            'pl-PL': plural({'one': '%1$d czat!', 'other': '%1$d czatu!'})}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['chats']['localizations']['pl'], existing)
        self.assertEqual((stats['imported'], stats['incomplete']), (0, 1))

    def test_takes_a_plural_correction_without_a_form_its_language_does_not_use(self):
        self.write(self.PATH, catalog({'x': {'localizations': {
            'en': plural({'one': '%d tracker', 'other': '%d trackers'}),
            'de': plural({'one': '%d Trackers', 'many': '%d Tracker', 'other': '%d Tracker'})}}}))
        corrected = plural({'one': '%1$d Tracker', 'other': '%1$d Tracker'})
        folder = self.downloaded('de-DE', {'x': {'localizations': {'de-DE': corrected}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['x']['localizations']['de'], corrected)
        self.assertEqual((stats['imported'], stats['incomplete']), (1, 0))

    def test_takes_a_plain_translation_once_the_english_is_no_longer_plural(self):
        self.write(self.PATH, catalog({'chats': {'localizations': {
            'en': unit('Chats'),
            'pl': plural({'one': '%d czat', 'few': '%d czaty', 'many': '%d czatów', 'other': '%d czatu'})}}}))
        folder = self.downloaded('pl-PL', {'chats': {'localizations': {'pl-PL': unit('Czaty')}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['chats']['localizations']['pl'], unit('Czaty'))
        self.assertEqual((stats['imported'], stats['incomplete']), (1, 0))

    def test_skips_a_new_translation_that_lacks_a_plural_form_its_language_uses(self):
        self.write(self.PATH, catalog({
            'chats': {'localizations': {'en': plural({'one': '%d chat', 'other': '%d chats'})}},
            'tabs': {'localizations': {'en': plural({'one': '%d tab', 'other': '%d tabs'}), 'pl': unit('Karty')}},
        }))
        partial = plural({'one': '%1$d czat', 'other': '%1$d czatu'})
        folder = self.downloaded('pl-PL', {
            'chats': {'localizations': {'pl-PL': partial}},
            'tabs': {'localizations': {'pl-PL': plural({'one': '%1$d karta', 'other': '%1$d kart'})}},
        })

        stats = string_catalogs.import_dir(self.root, folder)

        strings = self.read(self.PATH)['strings']
        self.assertNotIn('pl', strings['chats']['localizations'])
        self.assertEqual(strings['tabs']['localizations']['pl'], unit('Karty'))
        self.assertEqual((stats['imported'], stats['incomplete']), (0, 2))

    def test_skips_a_new_translation_that_is_not_plural_where_the_english_is(self):
        self.write(self.PATH, catalog({'tabs': {'localizations': {'en': plural({'one': '%d tab', 'other': '%d tabs'})}}}))
        folder = self.downloaded('de-DE', {'tabs': {'localizations': {'de-DE': unit('%1$d Tabs')}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertNotIn('de', self.read(self.PATH)['strings']['tabs']['localizations'])
        self.assertEqual((stats['imported'], stats['incomplete']), (0, 1))

    def test_skips_a_translation_with_an_empty_plural_form(self):
        self.write(self.PATH, catalog({'chats': {'localizations': {'en': plural({'one': '%d chat', 'other': '%d chats'})}}}))
        empty_few = plural({'one': '%1$d czat', 'many': '%1$d czatów', 'other': '%1$d czatu'})
        empty_few['variations']['plural']['few'] = {}
        folder = self.downloaded('pl-PL', {'chats': {'localizations': {'pl-PL': empty_few}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertNotIn('pl', self.read(self.PATH)['strings']['chats']['localizations'])
        self.assertEqual((stats['imported'], stats['incomplete']), (0, 1))

    def test_imports_a_plural_with_the_forms_its_language_uses(self):
        self.write(self.PATH, catalog({'tabs': {'localizations': {'en': plural({'one': '%d tab', 'other': '%d tabs'})}}}))
        folder = self.downloaded('de-DE', {'tabs': {'localizations': {'de-DE': plural({'one': '%1$d Tab', 'other': '%1$d Tabs'})}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual(stats['imported'], 1)

    def test_takes_a_reordered_translation(self):
        self.write(self.PATH, catalog({'x': {'localizations': {'en': unit('%1$@ of %2$@'), 'pl': unit('%1$@ z %2$@')}}}))
        folder = self.downloaded('pl-PL', {'x': {'localizations': {'pl-PL': unit('%2$@: %1$@')}}})

        string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['x']['localizations']['pl'], unit('%2$@: %1$@'))

    def test_ignores_keys_and_catalogs_that_no_longer_exist(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK')}}}))
        before = (self.root / self.PATH).read_bytes()
        self.downloaded('de-DE', {'removed': {'localizations': {'de-DE': unit('Weg')}}})
        folder = self.downloaded('de-DE', {'ok': {'localizations': {'de-DE': unit('OK')}}},
                                 path='macOS/Gone/Localizable.xcstrings')

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual((self.root / self.PATH).read_bytes(), before)
        self.assertFalse((self.root / 'macOS/Gone').exists())
        self.assertEqual(stats['missing'], 1)
        self.assertEqual(stats['unknown'], {'macOS~Gone~Localizable.xcstrings'})

    def test_never_writes_outside_the_catalogs_in_the_repo(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK')}}}))
        (self.root / 'macOS/A/notes.xcstrings').write_text(string_catalogs.dumps(catalog({})), encoding='utf-8')
        folder = self.root / 'download' / 'de-DE'
        folder.mkdir(parents=True)
        strings = catalog({'ok': {'localizations': {'de-DE': unit('OK')}}})
        for name in ['..~escape.xcstrings', 'macOS~A~notes.xcstrings']:
            (folder / name).write_text(json.dumps(strings), encoding='utf-8')

        stats = string_catalogs.import_dir(self.root, folder.parent)

        self.assertFalse((self.root.parent / 'escape.xcstrings').exists())
        self.assertEqual(self.read('macOS/A/notes.xcstrings')['strings'], {})
        self.assertEqual(stats['unknown'], {'..~escape.xcstrings'})

    def test_skips_translations_of_english_whose_arguments_swapped_since_the_job_was_submitted(self):
        self.write(self.PATH, catalog({'x': {'localizations': {'en': unit('%2$@ blocked on %1$@')}}}))
        folder = self.downloaded('de-DE', {'x': {'localizations': {'en': unit('%1$@ blocked on %2$@'),
                                                                     'de-DE': unit('%1$@ auf %2$@ blockiert')}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertNotIn('de', self.read(self.PATH)['strings']['x']['localizations'])
        self.assertEqual(stats['outdated'], 1)

    def test_imports_a_plural_substitution_that_smartling_numbered_by_its_argument(self):
        new_items = {'argNum': 2, 'formatSpecifier': 'd', 'variations': {'plural': {
            'one': unit('%d new'), 'other': unit('%d new')}}}
        self.write(self.PATH, catalog({'x': {'localizations': {'en': {
            'stringUnit': unit('%1$@, %2$#@items@')['stringUnit'], 'substitutions': {'items': new_items}}}}}))
        numbered = json.loads(json.dumps(new_items).replace('%d', '%2$d'))
        german = json.loads(json.dumps(numbered).replace('new', 'neu'))
        folder = self.downloaded('de-DE', {'x': {'localizations': {
            'en': {'stringUnit': unit('%1$@, %2$#@items@')['stringUnit'], 'substitutions': {'items': numbered}},
            'de-DE': {'stringUnit': unit('%1$@, %2$#@items@')['stringUnit'], 'substitutions': {'items': german}}}}})

        stats = string_catalogs.import_dir(self.root, folder)

        self.assertEqual(stats['outdated'], 0)
        self.assertIn('de', self.read(self.PATH)['strings']['x']['localizations'])

    def test_skips_strings_no_longer_sent_for_translation(self):
        self.write(self.PATH, catalog({
            'brand': {'shouldTranslate': False, 'localizations': {'en': unit('Duck.ai')}},
            'old': {'extractionState': 'stale', 'localizations': {'en': unit('Old')}},
        }))
        before = (self.root / self.PATH).read_bytes()
        folder = self.downloaded('de-DE', {'brand': {'localizations': {'de-DE': unit('Ente.ai')}},
                                           'old': {'localizations': {'de-DE': unit('Alt')}}})

        string_catalogs.import_dir(self.root, folder)

        self.assertEqual((self.root / self.PATH).read_bytes(), before)

    def test_skips_translations_of_english_that_changed_since_the_job_was_submitted(self):
        self.write(self.PATH, catalog({
            'title': {'localizations': {'en': unit('Close tabs'), 'de': unit('Tabs schließen')}},
            'count': {'localizations': {'en': plural({'one': '%d tab', 'other': '%d tabs'})}},
        }))
        folder = self.downloaded('de-DE', {
            'title': {'localizations': {'en': unit('Close tab', 'new'), 'de-DE': unit('Tab schließen')}},
            'count': {'localizations': {'en': plural({'one': '%1$d tab', 'other': '%1$d tabs'}),
                                        'de-DE': plural({'one': '%1$d Tab', 'other': '%1$d Tabs'})}},
        })

        stats = string_catalogs.import_dir(self.root, folder)

        strings = self.read(self.PATH)['strings']
        self.assertEqual(strings['title']['localizations']['de'], unit('Tabs schließen'))
        self.assertEqual(strings['count']['localizations']['de'], plural({'one': '%1$d Tab', 'other': '%1$d Tabs'}))
        self.assertEqual(stats['outdated'], 1)

    def test_imports_each_file_into_the_catalog_it_was_exported_from(self):
        other = 'SharedPackages/B/Localizable.xcstrings'
        self.write(self.PATH, catalog({'title': {'localizations': {'en': unit('Settings')}}}))
        self.write(other, catalog({'title': {'localizations': {'en': unit('Chat')}}}))
        exported = self.export()
        self.assertEqual(sorted(exported), ['SharedPackages~B~Localizable.xcstrings', 'macOS~A~Localizable.xcstrings'])
        self.downloaded('fr-FR', {'title': {'localizations': {'fr-FR': unit('Réglages')}}})
        folder = self.downloaded('fr-FR', {'title': {'localizations': {'fr-FR': unit('Discussion')}}}, path=other)

        string_catalogs.import_dir(self.root, folder)

        self.assertEqual(self.read(self.PATH)['strings']['title']['localizations']['fr'], unit('Réglages'))
        self.assertEqual(self.read(other)['strings']['title']['localizations']['fr'], unit('Discussion'))

    def test_writes_the_catalog_in_xcode_format_with_sorted_locales(self):
        self.write(self.PATH, catalog({'ok': {'localizations': {'en': unit('OK'), 'pl': unit('Dobrze')}}}))
        folder = self.downloaded('de-DE', {'ok': {'localizations': {'de-DE': {
            'stringUnit': {'value': 'OK!', 'state': 'translated'}}}}})

        string_catalogs.import_dir(self.root, folder)

        raw = (self.root / self.PATH).read_text(encoding='utf-8')
        self.assertEqual(list(json.loads(raw)['strings']['ok']['localizations']), ['de', 'en', 'pl'])
        self.assertEqual(raw, string_catalogs.dumps(string_catalogs.sorted_keys(json.loads(raw))))
        self.assertEqual(raw, string_catalogs.dumps(json.loads(raw)))
        self.assertFalse(raw.endswith('\n'))


class CheckExtractionTests(RepoTestCase):

    PATH = 'macOS/A/Localizable.xcstrings'
    APP = 'App-macOS.build/Release/App.build'
    PACKAGE = 'Feature.build/Release/Feature-t.build'

    def setUp(self):
        super().setUp()
        self.derived_data = self.root / 'DerivedData'
        self.intermediates = self.derived_data / 'Build/Intermediates.noindex'
        self.compiles = []

    def compile(self, target, path):
        """Record in the build manifest that a target's build folder compiles a catalog."""
        self.compiles.append([str(self.intermediates / target), str(self.root / path)])
        manifest = self.intermediates / 'XCBuildData/build.xcbuilddata/manifest.json'
        manifest.parent.mkdir(parents=True, exist_ok=True)
        manifest.write_text(json.dumps({'commands': {
            f'CompileXCStrings {i}': {'args': ['/usr/bin/xcstringstool', 'compile', '--output-directory', out, catalog]}
            for i, (out, catalog) in enumerate(self.compiles)}}), encoding='utf-8')

    def build(self, source, strings, table='Localizable', target=APP):
        """A build in which a target extracted (key, line) or (key, line, English value) strings from a Swift file."""
        swift = self.root / 'macOS/A/View.swift'
        swift.write_text(source, encoding='utf-8')
        objects = self.intermediates / target / 'Objects-normal/arm64'
        objects.mkdir(parents=True, exist_ok=True)
        extracted = []
        for key, line, *value in strings:
            string = {'comment': '', 'key': key, 'location': {'startingColumn': 1, 'startingLine': line}}
            if value:
                string['value'] = value[0]
            extracted.append(string)
        (objects / 'View.stringsdata').write_text(json.dumps({'source': str(swift), 'tables': {table: extracted},
                                                              'version': 1}), encoding='utf-8')
        return self.derived_data

    def unsynced(self, derived_data):
        return [s['key'] for s in string_catalogs.unsynced_strings(self.root, 'macOS', derived_data)]

    def test_reports_a_string_in_code_that_its_catalog_does_not_have(self):
        self.write(self.PATH, catalog({'Address': {'localizations': {'en': unit('Address')}}}))
        self.compile(self.APP, self.PATH)
        derived_data = self.build('Text("Mailing address")\n', [('Mailing address', 1)])

        self.assertEqual(self.unsynced(derived_data), ['Mailing address'])
        with mock.patch.object(string_catalogs, 'repo_root', return_value=self.root), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(string_catalogs.main(['check-extraction', '--platform', 'macOS',
                                                   '--derived-data', str(derived_data)]), 1)

    def test_reports_a_string_that_only_another_targets_catalog_has(self):
        other = 'macOS/LocalPackages/Other/Sources/Other/Resources/Localizable.xcstrings'
        self.write(self.PATH, catalog({'Cancel': {'localizations': {'en': unit('Cancel')}}}))
        self.write(other, catalog({'Address': {'localizations': {'en': unit('Address')}}}))
        self.compile(self.APP, self.PATH)
        self.compile('Other.build/Release/Other_Other-b.build', other)

        self.assertEqual(self.unsynced(self.build('Text("Address")\n', [('Address', 1)])), ['Address'])

    def test_checks_a_package_target_against_its_resource_bundles_catalog(self):
        package = 'macOS/LocalPackages/Feature/Sources/Feature/Resources/Localizable.xcstrings'
        self.write(self.PATH, catalog({'Address': {'localizations': {'en': unit('Address')}}}))
        self.write(package, catalog({'Done': {'localizations': {'en': unit('Done')}}}))
        self.compile(self.APP, self.PATH)
        self.compile('Feature.build/Release/Feature_Feature-b.build', package)

        derived_data = self.build('Text("Done")\nText("Address")\n', [('Done', 1), ('Address', 2)], target=self.PACKAGE)

        self.assertEqual(self.unsynced(derived_data), ['Address'])

    def test_reports_a_string_whose_english_in_code_differs_from_its_catalog(self):
        self.write(self.PATH, catalog({
            'cancel': {'localizations': {'en': unit('Cancel')}},
            'done': {'localizations': {'en': unit('Done')}},
            'Address': {'localizations': {'en': unit('Mailing address')}},
        }))
        self.compile(self.APP, self.PATH)
        source = 'String(localized: "cancel", defaultValue: "Never mind")\nString(localized: "done", defaultValue: "Done")\nText("Address")\n'
        derived_data = self.build(source, [('cancel', 1, 'Never mind'), ('done', 2, 'Done'), ('Address', 3)])

        self.assertEqual(self.unsynced(derived_data), ['cancel'])

    def test_passes_english_that_only_numbers_its_specifiers(self):
        self.write(self.PATH, catalog({'tabs.of': {'localizations': {'en': unit('%1$lld of %2$lld')}}}))
        self.compile(self.APP, self.PATH)
        derived_data = self.build('String(localized: "tabs.of", defaultValue: "\\(a) of \\(b)")\n',
                                  [('tabs.of', 1, '%lld of %lld')])

        self.assertEqual(self.unsynced(derived_data), [])

    def test_reports_a_plural_string_whose_code_no_longer_passes_its_argument(self):
        chats = {'stringUnit': unit('%#@chats@')['stringUnit'], 'substitutions': {'chats': {
            'argNum': 1, 'formatSpecifier': 'lld', 'variations': {'plural': {
                'one': unit('%arg chat'), 'other': unit('%arg chats')}}}}}
        self.write(self.PATH, catalog({
            'chats': {'localizations': {'en': chats}},
            'tabs': {'localizations': {'en': plural({'one': '%lld tab', 'other': '%lld tabs'})}},
            'sites': {'localizations': {'en': plural({'one': '%lld site', 'other': '%lld sites'})}},
            'windows': {'localizations': {'en': chats}},
        }))
        self.compile(self.APP, self.PATH)
        source = ('String(localized: "chats", defaultValue: "Chats")\n'
                  'String(localized: "tabs", defaultValue: "\\(count) tabs")\n'
                  'String(localized: "sites", defaultValue: "\\(name) sites")\n'
                  'String(localized: "windows", defaultValue: "\\(count) windows")\n')
        derived_data = self.build(source, [('chats', 1, 'Chats'), ('tabs', 2, '%lld tabs'), ('sites', 3, '%@ sites'),
                                           ('windows', 4, '%lld windows')])

        self.assertEqual(self.unsynced(derived_data), ['chats', 'sites'])

    def test_reports_a_key_the_code_uses_with_different_english(self):
        self.write(self.PATH, catalog({'import': {'localizations': {'en': unit('Import Passwords')}}}))
        self.compile(self.APP, self.PATH)
        source = 'String(localized: "import", defaultValue: "Import Passwords")\nString(localized: "import", defaultValue: "Import From Another Browser")\n'
        derived_data = self.build(source, [('import', 1, 'Import Passwords'), ('import', 2, 'Import From Another Browser')])

        unsynced = string_catalogs.unsynced_strings(self.root, 'macOS', derived_data)

        self.assertEqual([s['line'] for s in unsynced], [1, 2])
        self.assertTrue(all('different English' in s['problem'] for s in unsynced))

    def test_reports_a_string_in_code_that_its_catalog_marks_stale(self):
        self.write(self.PATH, catalog({'Address': {'extractionState': 'stale', 'localizations': {'en': unit('Address')}}}))
        self.compile(self.APP, self.PATH)

        self.assertEqual(self.unsynced(self.build('Text("Address")\n', [('Address', 1)])), ['Address'])

    def test_reports_a_string_whose_table_has_no_catalog(self):
        self.write(self.PATH, catalog({'Address': {'localizations': {'en': unit('Address')}}}))
        self.compile(self.APP, self.PATH)

        self.assertEqual(self.unsynced(self.build('Text("Address")\n', [('Address', 1)], table='Other')), ['Address'])

    def test_fails_without_a_build_manifest(self):
        self.write(self.PATH, catalog({'Address': {'localizations': {'en': unit('Address')}}}))

        with self.assertRaises(ValueError):
            self.unsynced(self.build('Text("Address")\n', [('Address', 1)]))

    def test_passes_strings_the_catalogs_have_and_strings_in_previews(self):
        self.write(self.PATH, catalog({'Address': {'localizations': {'en': unit('Address')}}}))
        self.compile(self.APP, self.PATH)
        source = 'Text("Address")\n#Preview("Form") {\n    VStack {\n        Text("Sample")\n    }\n}\nText("After")\n'
        derived_data = self.build(source, [('Address', 1), ('Sample', 2), ('Sample', 4), ('After', 7)])

        self.assertEqual(self.unsynced(derived_data), ['After'])

if __name__ == '__main__':
    unittest.main()
