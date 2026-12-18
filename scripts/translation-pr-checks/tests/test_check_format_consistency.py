#!/usr/bin/env python3

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).parents[1] / 'check_format_consistency.py'
ENGLISH = 'iOS/DuckDuckGo/en.lproj/Localizable.strings'
POLISH = 'iOS/DuckDuckGo/pl.lproj/Localizable.strings'
CATALOG = 'macOS/DuckDuckGo/Localizable.xcstrings'


def strings(values):
    return ''.join(f'"{key}" = "{value}";\n' for key, value in values.items())


def catalog(english, translations):
    localizations = {'en': {'stringUnit': {'state': 'translated', 'value': english}}}
    localizations.update({locale: {'stringUnit': {'state': 'translated', 'value': value}}
                          for locale, value in translations.items()})
    return json.dumps({'sourceLanguage': 'en', 'strings': {'help.link': {'localizations': localizations}}})



def new_count_catalog(german_variant, german_argument=2, german_specifier='d'):
    def localization(variant, argument, specifier):
        return {'stringUnit': {'state': 'translated', 'value': '%1$@, %2$#@items@'}, 'substitutions': {'items': {
            'argNum': argument, 'formatSpecifier': specifier, 'variations': {'plural': {
                form: {'stringUnit': {'state': 'translated', 'value': variant}} for form in ('one', 'other')}}}}}
    return json.dumps({'sourceLanguage': 'en', 'strings': {'browsing.menu.item.with.new.count': {'localizations': {
        'en': localization('%d new', 2, 'd'), 'de': localization(german_variant, german_argument, german_specifier)}}}})


def trackers_catalog(locale, variants):
    def localization(forms):
        return {'stringUnit': {'state': 'translated', 'value': '%1$#@count@'}, 'substitutions': {'count': {
            'argNum': 1, 'formatSpecifier': 'd', 'variations': {'plural': {
                form: {'stringUnit': {'state': 'translated', 'value': value}} for form, value in forms.items()}}}}}
    english = {'one': '*%2$@, %3$@* and *1 other* tracked you.', 'other': '*%2$@, %3$@* and *%d others* tracked you.'}
    return json.dumps({'sourceLanguage': 'en', 'strings': {'trackers': {'localizations': {
        'en': localization(english), locale: localization(variants)}}}})

def close_tabs_catalog(german_other):
    def localization(one, other):
        return {'stringUnit': {'state': 'translated', 'value': '%#@tabs@'}, 'substitutions': {'tabs': {
            'argNum': 1, 'formatSpecifier': 'd', 'variations': {'plural': {
                form: {'stringUnit': {'state': 'translated', 'value': value}}
                for form, value in (('one', one), ('other', other))}}}}}
    return json.dumps({'sourceLanguage': 'en', 'strings': {'alertMessageCloseAllTabs.withCount': {'localizations': {
        'en': localization('Close this tab?', 'Close all tabs?'),
        'de': localization('Diesen Tab schließen?', german_other)}}}})


class FormatConsistencyCheckTests(unittest.TestCase):

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.repo = Path(directory.name)
        self.git('init', '-q')
        self.git('config', 'user.name', 'Test')
        self.git('config', 'user.email', 'test@example.com')

    def git(self, *args):
        subprocess.run(['git', *args], cwd=self.repo, check=True, capture_output=True)

    def write(self, path, content):
        file = self.repo / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(content, encoding='utf-8')

    def commit_base(self, files):
        for path, content in files.items():
            self.write(path, content)
        self.git('add', '.')
        self.git('commit', '-q', '-m', 'Base')
        self.git('update-ref', 'refs/remotes/origin/main', 'HEAD')

    def check(self, platform, *args):
        environment = {key: value for key, value in os.environ.items() if key != 'GITHUB_BASE_REF'}
        return subprocess.run([sys.executable, str(SCRIPT_PATH), '--platform', platform, *args],
                              cwd=self.repo, capture_output=True, text=True, check=False, env=environment)

    def testWhenAPullRequestBreaksAPlaceholderThenTheCheckFails(self):
        self.commit_base({ENGLISH: strings({'go.to': 'Go to %1$@ > %2$@'}), POLISH: strings({'go.to': 'Idź do %1$@ > %2$@'})})
        self.write(POLISH, strings({'go.to': 'Idź do 1$@ > %2$@'}))

        result = self.check('iOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('go.to', result.stdout)
        self.assertIn('pl: Missing argument 1', result.stdout)

    def testWhenABrokenTranslationIsAlreadyOnTheBaseBranchThenTheCheckPasses(self):
        self.commit_base({ENGLISH: strings({'go.to': 'Go to %@', 'other': 'Other'}), POLISH: strings({'go.to': 'Idź do', 'other': 'Inne'})})
        self.write(POLISH, strings({'go.to': 'Idź do', 'other': 'Inny'}))

        self.assertEqual(self.check('iOS').returncode, 0)

    def testWhenOnlyTheEnglishGainsAPlaceholderThenTheCheckPasses(self):
        self.commit_base({ENGLISH: strings({'go.to': 'Go there'}), POLISH: strings({'go.to': 'Idź tam'})})
        self.write(ENGLISH, strings({'go.to': 'Go to %@'}))

        self.assertEqual(self.check('iOS').returncode, 0)

    def testWhenAPullRequestBreaksAStringCatalogLinkThenTheCheckFails(self):
        english = 'See the [help center](duck://help).'
        self.commit_base({CATALOG: catalog(english, {'es': 'Consulta el [centro de ayuda](duck://help).'})})
        self.write(CATALOG, catalog(english, {'es': 'Consulta el [centro de ayuda] (duck://help).'}))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('es: Missing link to duck://help', result.stdout)

    def testWhenAPluralVariantReadsItsSubstitutionsArgumentThenTheCheckPasses(self):
        self.commit_base({CATALOG: new_count_catalog('%2$d neu')})
        self.write(CATALOG, new_count_catalog('%2$d neue Einträge'))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAPluralVariantReadsAnotherArgumentThanItsSubstitutionThenTheCheckFails(self):
        self.commit_base({CATALOG: new_count_catalog('%2$d neu')})
        self.write(CATALOG, new_count_catalog('%1$d neue Einträge'))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('de: Extra integer argument 1', result.stdout)

    def testWhenATranslationsSubstitutionReadsAnotherArgumentAndItsVariantFollowsThenTheCheckFails(self):
        self.commit_base({CATALOG: new_count_catalog('%2$d neu')})
        self.write(CATALOG, new_count_catalog('%1$d neue Einträge', german_argument=1))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('de: Plural variable items is argument 1, English has 2', result.stdout)
        self.assertIn('de: Extra integer argument 1', result.stdout)

    def testWhenAPluralVariantReadsTheCountAsAnObjectWhileEnglishShowsNoCountThenTheCheckFails(self):
        self.commit_base({CATALOG: close_tabs_catalog('Alle Tabs schließen?')})
        self.write(CATALOG, close_tabs_catalog('Alle %1$@ Tabs schließen?'))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('de: Argument 1 is object, English has integer', result.stdout)

    def testWhenAPluralVariantShowsTheCountEnglishLeavesOutThenTheCheckPasses(self):
        self.commit_base({CATALOG: close_tabs_catalog('Alle Tabs schließen?')})
        self.write(CATALOG, close_tabs_catalog('Alle %d Tabs schließen?'))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenATranslationBindsItsPluralVariableToAnotherArgumentThenTheCheckFails(self):
        self.commit_base({CATALOG: new_count_catalog('%d neu')})
        catalog_data = json.loads(new_count_catalog('%d neu'))
        catalog_data['strings']['browsing.menu.item.with.new.count']['localizations']['de']['stringUnit']['value'] = \
            '%1$@, %1$#@items@'
        self.write(CATALOG, json.dumps(catalog_data))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('de: Plural variable items is argument 1, English has 2', result.stdout)

    def testWhenEnglishMovesItsPluralArgumentAndTranslationsAreOnlyMarkedForReviewThenTheCheckPasses(self):
        def marked_for_review(data):
            catalog_data = json.loads(data)
            german = catalog_data['strings']['browsing.menu.item.with.new.count']['localizations']['de']
            german['stringUnit']['state'] = 'needs_review'
            for form in german['substitutions']['items']['variations']['plural'].values():
                form['stringUnit']['state'] = 'needs_review'
            return catalog_data
        self.commit_base({CATALOG: new_count_catalog('%d neu')})
        catalog_data = marked_for_review(new_count_catalog('%d neu'))
        english = catalog_data['strings']['browsing.menu.item.with.new.count']['localizations']['en']
        english['stringUnit']['value'] = '%2$@, %1$#@items@'
        english['substitutions']['items']['argNum'] = 1
        self.write(CATALOG, json.dumps(catalog_data))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenATranslationMarkedForReviewIsApprovedWithItsOldPluralArgumentThenTheCheckFails(self):
        def moved_english(state):
            catalog_data = json.loads(new_count_catalog('%2$d neu'))
            localizations = catalog_data['strings']['browsing.menu.item.with.new.count']['localizations']
            localizations['en']['stringUnit']['value'] = '%2$@, %1$#@items@'
            localizations['en']['substitutions']['items']['argNum'] = 1
            localizations['de']['stringUnit']['state'] = state
            for form in localizations['de']['substitutions']['items']['variations']['plural'].values():
                form['stringUnit']['state'] = state
            return json.dumps(catalog_data)
        self.commit_base({CATALOG: moved_english('needs_review')})
        self.write(CATALOG, moved_english('translated'))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)

    def testWhenOnlyATranslationsSubstitutionArgumentChangesThenTheCheckFails(self):
        self.commit_base({CATALOG: new_count_catalog('%d neu')})
        self.write(CATALOG, new_count_catalog('%d neu', german_argument=1))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('de: Plural variable items is argument 1, English has 2', result.stdout)

    def testWhenATranslationMovesItsPluralArgumentAndKeepsItsVariantsThenTheVariantsAreChecked(self):
        def moved_count_catalog(german_argument):
            def localization(argument, variant):
                value = '%1$@, %2$#@items@' if argument == 2 else '%2$@, %1$#@items@'
                return {'stringUnit': {'state': 'translated', 'value': value}, 'substitutions': {'items': {
                    'argNum': argument, 'formatSpecifier': 'd', 'variations': {'plural': {
                        form: {'stringUnit': {'state': 'translated', 'value': variant}} for form in ('one', 'other')}}}}}
            return json.dumps({'sourceLanguage': 'en', 'strings': {'new.count': {'localizations': {
                'en': localization(1, '%d new'), 'de': localization(german_argument, '%2$d neu')}}}})
        self.commit_base({CATALOG: moved_count_catalog(2)})
        self.write(CATALOG, moved_count_catalog(1))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)

    def testWhenATranslationsSubstitutionFormatsAnotherTypeThenTheCheckFails(self):
        self.commit_base({CATALOG: new_count_catalog('%d neu')})
        self.write(CATALOG, new_count_catalog('%d neu', german_specifier='@'))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('de: Plural variable items is object, English has integer', result.stdout)

    def testWhenATranslationsSubstitutionUsesAnotherIntegerSpecifierThenTheCheckPasses(self):
        self.commit_base({CATALOG: new_count_catalog('%d neu')})
        self.write(CATALOG, new_count_catalog('%d neue', german_specifier='lld'))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAOneVariantKeepsTheCountEnglishWritesAsOneThenTheCheckPasses(self):
        slovak = {'one': '*%2$@, %3$@* a *%1$d ďalší* vás sledoval', 'few': '*%2$@, %3$@* a *%1$d ďalšie* vás sledovali',
                  'other': '*%2$@, %3$@* a *%1$d ďalších* vás sledovalo'}
        self.commit_base({CATALOG: trackers_catalog('sk', slovak)})
        self.write(CATALOG, trackers_catalog('sk', {**slovak, 'one': slovak['one'] + '.'}))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 0, result.stdout)

    def testWhenAVariantEnglishDoesNotHaveChangesItsCountTypeThenTheCheckFails(self):
        polish = {'one': '*%2$@, %3$@* i *1 inny* Cię śledził', 'few': '*%2$@, %3$@* i *%1$d inne* Cię śledziły',
                  'many': '*%2$@, %3$@* i *%1$d innych* Cię śledziło', 'other': '*%2$@, %3$@* i *%1$d innego* Cię śledziło'}
        self.commit_base({CATALOG: trackers_catalog('pl', polish)})
        self.write(CATALOG, trackers_catalog('pl', {**polish, 'few': '*%2$@, %3$@* i *%1$@ inne* Cię śledziły'}))

        result = self.check('macOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('pl: Argument 1 is', result.stdout)

    def testWhenStringsFilesMoveToACatalogThenOnlyTranslationsTheMoveChangedAreChecked(self):
        moved = 'iOS/DuckDuckGo/Localizable.xcstrings'
        self.commit_base({
            ENGLISH: strings({'help.link': 'Go to %@'}),
            POLISH: strings({'help.link': 'Idź do'}),
            'iOS/DuckDuckGo/es.lproj/Localizable.strings': strings({'help.link': 'Ve a\\n%@'}),
        })
        self.git('rm', '-q', '-r', 'iOS/DuckDuckGo')
        self.write(moved, catalog('Go to %@', {'pl': 'Idź do', 'es': 'Ve a\n%@'}))
        self.git('add', moved)
        self.assertEqual(self.check('iOS').returncode, 0)

        self.write(moved, catalog('Go to %@', {'pl': 'Idź do', 'es': 'Ve a'}))
        self.git('add', moved)
        result = self.check('iOS')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('es: Missing argument 1', result.stdout)
        self.assertNotIn('pl:', result.stdout)

    def testTheAuditFindsBrokenTranslationsAlreadyOnTheBaseBranch(self):
        self.commit_base({ENGLISH: strings({'go.to': 'Go to %@'}), POLISH: strings({'go.to': 'Idź do'})})

        result = self.check('iOS', '--all')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('pl: Missing argument 1', result.stdout)


if __name__ == '__main__':
    unittest.main()
