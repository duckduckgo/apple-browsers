#!/usr/bin/env python3

import importlib.util
import json
import sys
import unittest
from pathlib import Path


SCRIPTS_DIR = Path(__file__).parents[1]
sys.path.insert(0, str(SCRIPTS_DIR))
SPEC = importlib.util.spec_from_file_location('check_release_translations', SCRIPTS_DIR / 'check_release_translations.py')
CHECK = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = CHECK
SPEC.loader.exec_module(CHECK)

ENGLISH_STRINGS = 'iOS/DuckDuckGo/en.lproj/Localizable.strings'
GERMAN_STRINGS = 'iOS/DuckDuckGo/de.lproj/Localizable.strings'
ENGLISH_STRINGSDICT = 'iOS/DuckDuckGo/en.lproj/Localizable.stringsdict'
CZECH_STRINGSDICT = 'iOS/DuckDuckGo/cs.lproj/Localizable.stringsdict'
XCSTRINGS = 'macOS/DuckDuckGo/Localization/Localizable.xcstrings'


def strings(values):
    return ''.join(f'"{key}" = "{value}";\n' for key, value in values.items())


def stringsdict(format_key, variants, value_type='d'):
    plurals = ''.join(f'<key>{category}</key><string>{value}</string>' for category, value in variants.items())
    return ('<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>sites</key><dict>'
            f'<key>NSStringLocalizedFormatKey</key><string>{format_key}</string><key>count</key><dict>'
            '<key>NSStringFormatSpecTypeKey</key><string>NSStringPluralRuleType</string>'
            f'<key>NSStringFormatValueTypeKey</key><string>{value_type}</string>{plurals}</dict></dict></dict></plist>')


def xcstrings(english, translations):
    localizations = {'en': {'stringUnit': {'state': 'translated', 'value': english}}}
    localizations.update({locale: {'stringUnit': {'state': 'translated', 'value': value}} for locale, value in translations.items()})
    return json.dumps({'sourceLanguage': 'en', 'strings': {'open.in': {'localizations': localizations}}})


def check(head, base=None):
    english = {path: content for path, content in head.items() if CHECK.locale_of(path) in ('en', 'Base')}
    return CHECK.check(list(head), head.get, {**english, **(base or {})}.get)


class PlaceholderTests(unittest.TestCase):

    def testWhenTheSpecifiersMatchEnglishThenThereIsNoProblem(self):
        for translation, english in [
            ('Öffnen in %@', 'Open in %@'),
            ('%2$@ von %1$d', '%d of %@'),
            ('Usuń %#@items@.', 'Delete %#@items@.'),
            ('25 %', '25%'),
            ('Nur %d %% genutzt', 'Only %d%% used'),
            ('%2$@: %1$#@files@', '%#@files@ in %@'),
        ]:
            with self.subTest(translation=translation):
                self.assertIsNone(CHECK.placeholder_problem(translation, [english], plural=False))

    def testWhenTheSpecifiersDifferFromEnglishThenTheProblemIsDescribed(self):
        for translation, english, problem in [
            ('Von % @', 'From %@', 'Missing argument 1'),
            ('@@ için şifre silindi', 'Password for %@ deleted', 'Missing argument 1'),
            ('%d Element', '%@ item', 'Argument 1 is integer, English has object'),
            ('%@ und %@', 'and %@', 'Extra object argument 2'),
            ('Usuń 1$#@items@.', 'Delete %#@items@.', 'Missing plural variable items'),
            ('%#@sites@', '%#@items@', 'Unknown plural variable sites'),
            ('%@ – %#@files@', '%#@files@ in %@', 'Extra object argument 1'),
        ]:
            with self.subTest(translation=translation):
                self.assertEqual(CHECK.placeholder_problem(translation, [english], plural=False), problem)

    def testWhenAPluralVariantLeavesOutTheCountThenThereIsNoProblem(self):
        self.assertIsNone(CHECK.placeholder_problem('Eine Website', ['One site', '%d sites'], plural=True))

    def testWhenEnglishPluralVariantsNumberTheirSpecifiersDifferentlyThenEitherMatches(self):
        for translation in ['Jeden web v %@', '%d webů v %@']:
            with self.subTest(translation=translation):
                self.assertIsNone(CHECK.placeholder_problem(translation, ['One site in %@', '%d sites in %@'], plural=True))


class CheckTests(unittest.TestCase):

    def testWhenAChangedTranslationDropsASpecifierThenItNeedsAFix(self):
        findings = check(
            {ENGLISH_STRINGS: strings({'open.in': 'Open in %@'}), GERMAN_STRINGS: strings({'open.in': 'Öffnen in'})},
            {GERMAN_STRINGS: strings({'open.in': 'Öffnen in %@'})},
        )

        self.assertEqual([(f.needs_fix, f.problem, f.locale, f.key) for f in findings], [(True, 'Missing argument 1', 'de', 'open.in')])
        self.assertEqual(CHECK.verdict(findings), 'fix')

    def testWhenAChangedTranslationBreaksALinkOrDropsATagThenItNeedsAFix(self):
        findings = check(
            {ENGLISH_STRINGS: strings({'help': '[Learn More](ddgQuickLink://duckduckgo.com/help)', 'note': 'Private.<br />Not this?'}),
             GERMAN_STRINGS: strings({'help': '[Mehr erfahren] (ddgQuickLink://duckduckgo.com/help)', 'note': 'Privat. Nicht das?'})},
            {GERMAN_STRINGS: strings({'help': '[Mehr erfahren](ddgQuickLink://duckduckgo.com/help)', 'note': 'Privat.<br />Nicht das?'})},
        )

        self.assertEqual(sorted((f.needs_fix, f.problem, f.key) for f in findings), [
            (True, 'Missing link to ddgQuickLink://duckduckgo.com/help', 'help'),
            (True, 'Missing tag <br/>', 'note'),
        ])

    def testWhenATranslationIsUnchangedThenItIsNotChecked(self):
        findings = check(
            {ENGLISH_STRINGS: strings({'open.in': 'Open in %@'}), GERMAN_STRINGS: strings({'open.in': 'Öffnen in'})},
            {GERMAN_STRINGS: strings({'open.in': 'Öffnen in'})},
        )

        self.assertEqual(findings, [])
        self.assertEqual(CHECK.verdict(findings), 'ready')

    def testWhenTheEnglishIsInBaseLprojThenItIsUsed(self):
        base_english = ENGLISH_STRINGS.replace('/en.lproj/', '/Base.lproj/')

        findings = check({base_english: strings({'open.in': 'Open in %@'}), GERMAN_STRINGS: strings({'open.in': 'Öffnen in'})})

        self.assertEqual([f.problem for f in findings], ['Missing argument 1'])

    def testWhenATranslationIsEmptyOrBecomesEnglishOrShrinksThenItIsAWarning(self):
        english = {'empty': 'Close', 'english': 'Reject optional cookies', 'short': 'Manage cookie pop-ups automatically'}
        previous = {'empty': 'Schließen', 'english': 'Optionale Cookies ablehnen', 'short': 'Cookie-Pop-ups automatisch verwalten'}
        current = {'empty': '', 'english': 'Reject optional cookies', 'short': 'Cookies'}

        findings = check({ENGLISH_STRINGS: strings(english), GERMAN_STRINGS: strings(current)}, {GERMAN_STRINGS: strings(previous)})

        self.assertEqual(sorted((f.key, f.problem) for f in findings), [
            ('empty', 'Empty translation'),
            ('english', 'Translation replaced by the English text'),
            ('short', 'Less than half its previous and English length'),
        ])
        self.assertTrue(all(not f.needs_fix for f in findings))
        self.assertEqual(CHECK.verdict(findings), 'warning')

    def testWhenEnglishGotShorterAndTheTranslationFollowsItThenItIsNotAWarning(self):
        english = {'history': 'Search your entire browsing history.'}
        previous = {'history': 'Sök bland webbplatserna du har besökt, även före den här chatten.'}
        current = {'history': 'Sök i hela din webbhistorik.'}

        findings = check({ENGLISH_STRINGS: strings(english), GERMAN_STRINGS: strings(current)}, {GERMAN_STRINGS: strings(previous)})

        self.assertEqual(findings, [])

    def testWhenATranslationIsJustUnderHalfAnOddLengthEnglishThenItIsAWarning(self):
        findings = check({ENGLISH_STRINGS: strings({'clear': 'Clear cache'}), GERMAN_STRINGS: strings({'clear': 'Cache'})},
                         {GERMAN_STRINGS: strings({'clear': 'Cache leeren'})})

        self.assertEqual([f.problem for f in findings], ['Less than half its previous and English length'])

    def testWhenAShrunkTranslationIsWarnedThenTheCommentShowsEnglishAndThePreviousTranslation(self):
        findings = check({ENGLISH_STRINGS: strings({'short': 'Manage cookie pop-ups automatically'}),
                          GERMAN_STRINGS: strings({'short': 'Cookies'})},
                         {GERMAN_STRINGS: strings({'short': 'Cookie-Pop-ups automatisch verwalten'})})

        self.assertIn('| `Cookies` | `Manage cookie pop-ups automatically`<br>Previous: `Cookie-Pop-ups automatisch verwalten` |',
                      CHECK.comment(findings, ''))

    def testWhenAShortTranslationMatchesEnglishThenItIsNotAWarning(self):
        findings = check({ENGLISH_STRINGS: strings({'tab': 'Tab'}), GERMAN_STRINGS: strings({'tab': 'Tab'})},
                         {GERMAN_STRINGS: strings({'tab': 'Reiter'})})

        self.assertEqual(findings, [])

    def testWhenBoldMarkersAreDroppedThenItIsAWarning(self):
        findings = check({ENGLISH_STRINGS: strings({'promo': 'Get **more** today'}), GERMAN_STRINGS: strings({'promo': 'Hol dir heute mehr'})})

        self.assertEqual([(f.needs_fix, f.problem.split(':')[0]) for f in findings], [(False, 'Bold markers')])

    def testWhenAStringsdictPluralVariableIsBrokenThenItNeedsAFix(self):
        findings = check({
            ENGLISH_STRINGSDICT: stringsdict('%#@count@', {'one': '%d site', 'other': '%d sites'}),
            CZECH_STRINGSDICT: stringsdict('%# @count @', {'one': 'Jeden web', 'few': '%d weby', 'other': '%d webů'}),
        })

        self.assertEqual([(f.needs_fix, f.key) for f in findings], [(True, 'sites')])

    def testWhenOnlyTheEnglishOtherVariantHasTheCountThenACorrectPluralIsNotFlagged(self):
        findings = check({
            ENGLISH_STRINGSDICT: stringsdict('%#@count@', {'one': 'One site in %@', 'other': '%d sites in %@'}),
            CZECH_STRINGSDICT: stringsdict('%#@count@', {'one': 'Jeden web v %@', 'few': '%d weby v %@', 'other': '%d webů v %@'}),
        })

        self.assertEqual(findings, [])

    def testWhenAPluralVariableIsNotTheFirstArgumentThenVariantsUseItsPosition(self):
        english = stringsdict('%1$@, %2$#@count@', {'one': '%d new', 'other': '%d new'})
        for variant, problems in [('%2$d neu', []), ('%d neu', []), ('%1$d neu', [(True, 'Extra integer argument 1')])]:
            with self.subTest(variant=variant):
                findings = check({
                    ENGLISH_STRINGSDICT: english,
                    CZECH_STRINGSDICT: stringsdict('%1$@, %2$#@count@', {'one': variant, 'other': variant}),
                })

                self.assertEqual([(f.needs_fix, f.problem) for f in findings], problems * 2)

    def testWhenAnXcstringsSubstitutionIsNotTheFirstArgumentThenVariantsUseItsPosition(self):
        def localization(variant):
            plural = {category: {'stringUnit': {'state': 'translated', 'value': variant}} for category in ('one', 'other')}
            return {'stringUnit': {'state': 'translated', 'value': '%1$@, %2$#@count@'},
                    'substitutions': {'count': {'argNum': 2, 'formatSpecifier': 'lld', 'variations': {'plural': plural}}}}

        for variant, problems in [('%2$lld neu', []), ('%lld neu', []), ('%1$lld neu', [(True, 'Extra integer argument 1')])]:
            with self.subTest(variant=variant):
                content = json.dumps({'sourceLanguage': 'en', 'strings': {'new.count': {'localizations': {
                    'en': localization('%lld new'), 'de': localization(variant)}}}})

                findings = check({XCSTRINGS: content})

                self.assertEqual([(f.needs_fix, f.problem) for f in findings], problems * 2)

    def testWhenAPluralVariantReadsItsArgumentAsAnotherTypeThanTheSubstitutionDeclaresThenItNeedsAFix(self):
        def localization(one, other):
            plural = {category: {'stringUnit': {'state': 'translated', 'value': value}}
                      for category, value in (('one', one), ('other', other))}
            return {'stringUnit': {'state': 'translated', 'value': '%#@tabs@'},
                    'substitutions': {'tabs': {'argNum': 1, 'formatSpecifier': 'd', 'variations': {'plural': plural}}}}

        for variant, problems in [('Alle %d Tabs schließen?', []), ('Alle Tabs schließen?', []),
                                  ('Alle %1$@ Tabs schließen?', [(True, 'Argument 1 is object, English has integer')])]:
            with self.subTest(variant=variant):
                content = json.dumps({'sourceLanguage': 'en', 'strings': {'close.tabs': {'localizations': {
                    'en': localization('Close this tab?', 'Close all tabs?'),
                    'de': localization('Diesen Tab schließen?', variant)}}}})

                findings = check({XCSTRINGS: content})

                self.assertEqual([(f.needs_fix, f.problem) for f in findings], problems)

    def testWhenAnXcstringsSubstitutionReadsAnotherArgumentOrTypeThanEnglishThenItNeedsAFix(self):
        def localization(argument, specifier):
            plural = {category: {'stringUnit': {'state': 'translated', 'value': '%lld new'}} for category in ('one', 'other')}
            return {'stringUnit': {'state': 'translated', 'value': '%1$@, %2$#@count@'},
                    'substitutions': {'count': {'argNum': argument, 'formatSpecifier': specifier,
                                                'variations': {'plural': plural}}}}

        for argument, specifier, problems in [
                (2, 'd', []),
                (1, 'lld', [(True, 'Plural variable count is argument 1, English has 2')]),
                (2, '@', [(True, 'Plural variable count is object, English has integer')])]:
            with self.subTest(argument=argument, specifier=specifier):
                content = json.dumps({'sourceLanguage': 'en', 'strings': {'new.count': {'localizations': {
                    'en': localization(2, 'lld'), 'de': localization(argument, specifier)}}}})

                findings = check({XCSTRINGS: content})

                self.assertEqual([(f.needs_fix, f.problem) for f in findings], problems)

    def testWhenATranslationMovesItsPluralArgumentAndKeepsItsVariantsThenTheVariantsAreChecked(self):
        def localization(argument, variant):
            value = '%1$@, %2$#@items@' if argument == 2 else '%2$@, %1$#@items@'
            return {'stringUnit': {'state': 'translated', 'value': value}, 'substitutions': {'items': {
                'argNum': argument, 'formatSpecifier': 'd', 'variations': {'plural': {
                    form: {'stringUnit': {'state': 'translated', 'value': variant}} for form in ('one', 'other')}}}}}

        def content(german_argument):
            return json.dumps({'sourceLanguage': 'en', 'strings': {'new.count': {'localizations': {
                'en': localization(1, '%d new'), 'de': localization(german_argument, '%2$d neu')}}}})

        findings = check({XCSTRINGS: content(1)}, {XCSTRINGS: content(2)})

        self.assertTrue(any(f.needs_fix for f in findings), findings)

    def testWhenATranslationMarkedForReviewIsApprovedWithItsOldPluralArgumentThenItNeedsAFix(self):
        def localization(argument, variant, state):
            value = '%1$@, %2$#@items@' if argument == 2 else '%2$@, %1$#@items@'
            return {'stringUnit': {'state': state, 'value': value}, 'substitutions': {'items': {
                'argNum': argument, 'formatSpecifier': 'd', 'variations': {'plural': {
                    form: {'stringUnit': {'state': state, 'value': variant}} for form in ('one', 'other')}}}}}

        def content(state):
            return json.dumps({'sourceLanguage': 'en', 'strings': {'new.count': {'localizations': {
                'en': localization(1, '%d new', 'translated'), 'de': localization(2, '%2$d neu', state)}}}})

        findings = check({XCSTRINGS: content('translated')}, {XCSTRINGS: content('needs_review')})

        self.assertTrue(any(f.needs_fix for f in findings), findings)

    def testWhenATranslationIsApprovedWithAnotherPluralTypeThanEnglishThenItNeedsAFix(self):
        def localization(specifier, state):
            return {'stringUnit': {'state': state, 'value': 'Close %#@tabs@?'}, 'substitutions': {'tabs': {
                'argNum': 1, 'formatSpecifier': specifier, 'variations': {'plural': {
                    form: {'stringUnit': {'state': state, 'value': 'these tabs'}} for form in ('one', 'other')}}}}}

        def content(state):
            return json.dumps({'sourceLanguage': 'en', 'strings': {'close.tabs': {'localizations': {
                'en': localization('d', 'translated'), 'de': localization('f', state)}}}})

        findings = check({XCSTRINGS: content('translated')}, {XCSTRINGS: content('needs_review')})

        self.assertTrue(any(f.needs_fix for f in findings), findings)

    def testWhenHyphenatedPluralVariablesAreReorderedThenTheyAreBoundAndAnObjectInPlaceOfOneNeedsAFix(self):
        def localization(value):
            def variable(argument, noun):
                return {'argNum': argument, 'formatSpecifier': 'd', 'variations': {'plural': {
                    form: {'stringUnit': {'state': 'translated', 'value': f'%d {noun}'}} for form in ('one', 'other')}}}
            return {'stringUnit': {'state': 'translated', 'value': value},
                    'substitutions': {'count': variable(1, 'tabs'), 'file-count': variable(2, 'files')}}

        def content(german):
            return json.dumps({'sourceLanguage': 'en', 'strings': {'downloads': {'localizations': {
                'en': localization('%#@count@ then %#@file-count@'), 'de': localization(german)}}}})

        for german, needs_fix in [('%2$#@file-count@ dann %1$#@count@', False), ('%1$#@count@ dann %1$@', True)]:
            with self.subTest(german=german):
                findings = check({XCSTRINGS: content(german)}, {XCSTRINGS: content('%1$#@count@ dann %2$#@file-count@')})

                self.assertEqual(any(f.needs_fix for f in findings), needs_fix, findings)

    def testWhenATranslationBindsAPluralVariableToAnotherArgumentThenItNeedsAFix(self):
        findings = check({
            ENGLISH_STRINGSDICT: stringsdict('%1$@, %2$#@count@', {'one': '%d new', 'other': '%d new'}),
            CZECH_STRINGSDICT: stringsdict('%1$@, %1$#@count@', {'one': '%d neu', 'other': '%d neu'}),
        })

        self.assertEqual([(f.needs_fix, f.problem) for f in findings],
                         [(True, 'Plural variable count is argument 1, English has 2')])

    def testWhenAPluralVariableReadsTwoArgumentsThenEitherOrderPasses(self):
        english = '%1$#@count@ of %2$#@count@'
        self.assertIsNone(CHECK.binding_problem('%2$#@count@ von %1$#@count@', [english]))
        self.assertEqual(CHECK.binding_problem('%1$#@count@ von %3$#@count@', [english]),
                         'Plural variable count is argument 3, English has 1 or 2')

    def testWhenAVariantReadsOnePositionAsTwoTypesThenItNeedsAFix(self):
        self.assertEqual(CHECK.placeholder_problem('%2$@, %d neu', ['%d new'], plural=True, first_position=2),
                         'Argument 2 is object and integer, English has integer')

    def testWhenAReusedVariantReadsOneArgumentThenItNeedsAFix(self):
        findings = check({
            ENGLISH_STRINGSDICT: stringsdict('%2$#@count@ of %3$#@count@', {'one': '%d item', 'other': '%d items'}),
            CZECH_STRINGSDICT: stringsdict('%2$#@count@ z %3$#@count@', {'one': '%2$d položka', 'other': '%2$d položek'}),
        })

        self.assertEqual([(f.needs_fix, f.problem) for f in findings], [(True, 'Extra integer argument 2')] * 2)

    def testWhenANestedVariableIsNumberedThenItMatchesTheEnclosingPosition(self):
        self.assertIsNone(CHECK.binding_problem('%2$#@rest@ neu', ['%#@rest@ new'], first_position=2))

    def testWhenAPluralVariableIsNamedArgThenItsBindingIsChecked(self):
        self.assertEqual(CHECK.binding_problem('%1$#@arg@', ['%2$#@arg@']), 'Plural variable arg is argument 1, English has 2')

    def testWhenAnXcstringsValueEscapesAPercentThenItIsNotBound(self):
        localization = {'substitutions': {'count': {'argNum': 2}}}
        self.assertEqual(CHECK.bind_substitutions('%%#@count@ and %#@count@', localization), '%%#@count@ and %2$#@count@')

    def testWhenXcstringsSubstitutionsAreReorderedThenTheirArgNumBindsThem(self):
        def localization(format_key, total_variant):
            def substitution(argument, variant):
                plural = {category: {'stringUnit': {'state': 'translated', 'value': variant}} for category in ('one', 'other')}
                return {'argNum': argument, 'formatSpecifier': 'lld', 'variations': {'plural': plural}}
            return {'stringUnit': {'state': 'translated', 'value': format_key},
                    'substitutions': {'done': substitution(2, '%lld done'), 'total': substitution(1, total_variant)}}

        for format_key, variant, problems in [
            ('%#@total@: %#@done@', '%1$lld gesamt', []),
            ('%#@done@ von %#@total@', '%lld gesamt', []),
            ('%#@done@ von %#@total@', '%2$lld gesamt', [(True, 'Extra integer argument 2')] * 2),
        ]:
            with self.subTest(format_key=format_key, variant=variant):
                content = json.dumps({'sourceLanguage': 'en', 'strings': {'progress': {'localizations': {
                    'en': localization('%#@done@ of %#@total@', '%lld total'), 'de': localization(format_key, variant)}}}})

                findings = check({XCSTRINGS: content})

                self.assertEqual([(f.needs_fix, f.problem) for f in findings], problems)

    def testWhenThePluralValueTypeIsAnotherIntegerTypeThenItIsNotFlagged(self):
        findings = check({
            ENGLISH_STRINGSDICT: stringsdict('%#@count@', {'one': '%d site', 'other': '%d sites'}),
            CZECH_STRINGSDICT: stringsdict('%#@count@', {'one': '%ld web', 'other': '%ld webů'}, value_type='ld'),
        })

        self.assertEqual(findings, [])

    def testWhenThePluralValueTypeIsAnotherKindThenItNeedsAFix(self):
        findings = check({
            ENGLISH_STRINGSDICT: stringsdict('%#@count@', {'one': '%d site', 'other': '%d sites'}),
            CZECH_STRINGSDICT: stringsdict('%#@count@', {'one': '%d web', 'other': '%d webů'}, value_type='@'),
        })

        self.assertEqual([(f.needs_fix, f.problem) for f in findings], [(True, 'Plural value type differs from English')])

    def testWhenThePullRequestChangesEnglishThenItIsAWarningAndTranslationsUseTheReleaseEnglish(self):
        findings = check(
            {ENGLISH_STRINGS: strings({'open.in': 'Open in'}), GERMAN_STRINGS: strings({'open.in': 'Öffnen in'})},
            {ENGLISH_STRINGS: strings({'open.in': 'Open in %@'}), GERMAN_STRINGS: strings({'open.in': 'Öffnen in %@'})},
        )

        self.assertEqual(sorted((f.needs_fix, f.problem, f.locale) for f in findings),
                         [(False, 'English changed', 'en'), (True, 'Missing argument 1', 'de')])

    def testWhenAnXcstringsEnglishValueChangesThenItIsAWarning(self):
        findings = check({XCSTRINGS: xcstrings('Open in', {'de': 'Öffnen in %@'})},
                         {XCSTRINGS: xcstrings('Open in %@', {'de': 'Öffnen in %@'})})

        self.assertEqual([(f.needs_fix, f.problem, f.translation, f.english) for f in findings],
                         [(False, 'English changed', 'Open in', 'Open in %@')])

    def testWhenAStringsFileIsMalformedThenItNeedsAFix(self):
        for content in ['"open.in" = "Öffnen "in" %@";\n', '"open.in" = "Öffnen in %@"\n']:
            with self.subTest(content=content):
                findings = check({ENGLISH_STRINGS: strings({'open.in': 'Open in %@'}), GERMAN_STRINGS: content})

                self.assertEqual([(f.needs_fix, f.problem) for f in findings], [(True, "File doesn't parse")])

    def testWhenAStringsFileHasCommentsAndEscapesThenItParses(self):
        content = '\ufeff/* Link */\n"open.in" = "Öffnen in %@ – \\"https://duckduckgo.com\\"";\n// End\n'

        findings = check({ENGLISH_STRINGS: strings({'open.in': 'Open in %@'}), GERMAN_STRINGS: content})

        self.assertEqual(findings, [])

    def testWhenThePreviousFileDoesNotParseThenTheChangesAreStillChecked(self):
        findings = check(
            {ENGLISH_STRINGS: strings({'open.in': 'Open in %@'}), GERMAN_STRINGS: strings({'open.in': 'Öffnen in'})},
            {GERMAN_STRINGS: '"open.in" = "broken'},
        )

        self.assertEqual([f.problem for f in findings], ['Missing argument 1'])

    def testWhenALocalizationFileIsDeletedThenItNeedsAFix(self):
        findings = check({ENGLISH_STRINGS: strings({'open.in': 'Open in %@'}), GERMAN_STRINGS: None},
                         {GERMAN_STRINGS: strings({'open.in': 'Öffnen in %@'})})

        self.assertEqual([(f.needs_fix, f.problem, f.locale) for f in findings], [(True, 'File deleted', 'de')])

    def testWhenATranslationIsRemovedWhileItsEnglishRemainsThenItIsAWarning(self):
        findings = check(
            {ENGLISH_STRINGS: strings({'open.in': 'Open in %@', 'close': 'Close'}), GERMAN_STRINGS: strings({'close': 'Schließen'})},
            {GERMAN_STRINGS: strings({'open.in': 'Öffnen in %@', 'close': 'Schließen', 'gone': 'Weg'})},
        )

        self.assertEqual([(f.needs_fix, f.problem, f.key) for f in findings], [(False, 'Translation removed', 'open.in')])

    def testWhenAnXcstringsLocaleIsRemovedThenItIsAWarning(self):
        findings = check({XCSTRINGS: xcstrings('Open in %@', {'de': 'Öffnen in %@'})},
                         {XCSTRINGS: xcstrings('Open in %@', {'de': 'Öffnen in %@', 'es': 'Abrir en %@'})})

        self.assertEqual([(f.needs_fix, f.problem, f.locale) for f in findings], [(False, 'Translation removed', 'es')])

    def testWhenAnXcstringsFileIsNotAStringCatalogThenItNeedsAFix(self):
        for content in ['', '{}', '[]', '{"strings": []}', '{"strings": {"open.in": "Open in %@"}}']:
            with self.subTest(content=content):
                self.assertEqual([f.problem for f in check({XCSTRINGS: content})], ["File doesn't parse"])

    def testWhenAnExistingXcstringsFileIsEmptiedThenItNeedsAFix(self):
        findings = check({XCSTRINGS: ''}, {XCSTRINGS: xcstrings('Open in %@', {'de': 'Öffnen in %@'})})

        self.assertEqual([(f.needs_fix, f.problem) for f in findings], [(True, "File doesn't parse")])

    def testWhenAStringsdictIsEmptyOrNotADictionaryThenItNeedsAFix(self):
        english = stringsdict('%#@count@', {'one': '%d site', 'other': '%d sites'})
        for content in ['', '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><array/></plist>']:
            with self.subTest(content=content):
                findings = check({ENGLISH_STRINGSDICT: english, CZECH_STRINGSDICT: content},
                                 {CZECH_STRINGSDICT: stringsdict('%#@count@', {'one': '%d web', 'other': '%d webů'})})

                self.assertEqual([(f.needs_fix, f.problem) for f in findings], [(True, "File doesn't parse")])

    def testWhenAStructuredFileIsNewThenTheMissingBaseIsNotAProblem(self):
        findings = check({
            XCSTRINGS: xcstrings('Open in %@', {'de': 'Öffnen in %@'}),
            ENGLISH_STRINGSDICT: stringsdict('%#@count@', {'one': '%d site', 'other': '%d sites'}),
            CZECH_STRINGSDICT: stringsdict('%#@count@', {'one': '%d web', 'other': '%d webů'}),
        })

        self.assertEqual(findings, [])

    def testWhenAnXcstringsTranslationHasTheWrongSpecifierThenItNeedsAFix(self):
        findings = check({XCSTRINGS: xcstrings('Open in %@', {'de': 'Öffnen in %@', 'es': 'Abrir en %d'})},
                         {XCSTRINGS: xcstrings('Open in %@', {'de': 'Öffnen in %@'})})

        self.assertEqual([(f.locale, f.problem) for f in findings], [('es', 'Argument 1 is integer, English has object')])

    def testWhenAFileDoesNotParseOrIsNotALocalizationFileThenItNeedsAFix(self):
        findings = check({XCSTRINGS: '{ not json', 'iOS/DuckDuckGo/AppDelegate.swift': 'import UIKit'})

        self.assertEqual(sorted(f.problem for f in findings), ["File doesn't parse", 'Not a localization file'])
        self.assertTrue(all(f.needs_fix for f in findings))


class CommentTests(unittest.TestCase):

    FIX = CHECK.Finding(True, 'Missing argument 1', GERMAN_STRINGS, 'open.in', 'de', 'Öffnen in', 'Open in %@')
    WARNING = CHECK.Finding(False, 'Empty translation', GERMAN_STRINGS, 'close', 'de', '', 'Close')

    def testWhenEveryCheckPassesThenTheCommentSaysItIsReadyToMerge(self):
        body = CHECK.comment([], 'https://example.com/run')

        self.assertTrue(body.startswith('<!-- smartling-release-translations-check verdict=ready -->'))
        self.assertIn('## ✅ Translations ready to merge', body)
        self.assertIn('https://example.com/run', body)

    def testWhenThereAreOnlyWarningsThenTheCommentAsksToCheckThem(self):
        body = CHECK.comment([self.WARNING], '')

        self.assertIn('verdict=warning', body)
        self.assertIn('ready to merge after checking 1 warning(s)', body)
        self.assertNotIn('### Needs a fix', body)

    def testWhenSomethingNeedsAFixThenTheCommentSaysNotToMergeAndListsIt(self):
        body = CHECK.comment([self.FIX, self.WARNING], '')

        self.assertIn('verdict=fix', body)
        self.assertIn("Don't merge yet", body)
        self.assertIn("| Missing argument 1 | de | `open.in` | `Öffnen in` | `Open in %@` |", body)
        self.assertIn('### Warnings', body)

    def testWhenThereAreManyFindingsThenTheTableIsCapped(self):
        body = CHECK.comment([self.WARNING] * (CHECK.MAX_ROWS + 5), '')

        self.assertEqual(body.count('| Empty translation |'), CHECK.MAX_ROWS)
        self.assertIn('…and 5 more', body)

    def testCellsEscapePipesAndNewlines(self):
        self.assertEqual(CHECK.cell('a|b\nc'), '`a\\|b⏎c`')


if __name__ == '__main__':
    unittest.main()
