#!/usr/bin/env python3

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parents[1]))
import translation_rules as RULES  # noqa: E402


class LinkProblemTests(unittest.TestCase):

    def testWhenTheLinksMatchEnglishThenThereIsNoProblem(self):
        for translation, english in [
            ('[Więcej informacji](ddgQuickLink://duckduckgo.com/help)', '[Learn More](ddgQuickLink://duckduckgo.com/help)'),
            ('Bez linku', 'No link here'),
            ('Tekst [w nawiasach] (bez linku)', 'Text without a link'),
        ]:
            with self.subTest(translation=translation):
                self.assertIsNone(RULES.link_problem(translation, english))

    def testWhenALinkIsBrokenThenTheProblemNamesItsTarget(self):
        english = '[Learn More](ddgQuickLink://duckduckgo.com/help)'
        for translation in [
            '[Więcej informacji] (ddgQuickLink://duckduckgo.com/help)',
            '[naročnino],(ddgQuickLink://duckduckgo.com/help)',
            '[Więcej informacji](DDGQuickLink: //duckduckgo.com/help)',
            'Więcej informacji',
        ]:
            with self.subTest(translation=translation):
                self.assertEqual(RULES.link_problem(translation, english),
                                 'Missing link to ddgQuickLink://duckduckgo.com/help')


class TagProblemTests(unittest.TestCase):

    def testWhenTheTagsMatchEnglishThenThereIsNoProblem(self):
        for translation, english in [
            ('Prywatnie.<br />Nie chcesz? <button>Dostosuj</button>', 'Private.<br />Not this? <button>Customize</button>'),
            ('Zobacz <a href="https://duck.ai">tutaj</a>', 'See <a href="https://duck.ai">here</a>'),
            ('Mniej niż 5 MB', 'Less than < 5 MB'),
        ]:
            with self.subTest(translation=translation):
                self.assertIsNone(RULES.tag_problem(translation, english))

    def testWhenATagIsDroppedOrAddedThenTheProblemNamesIt(self):
        english = 'Private.<br />Not this? <button>Customize</button>'
        self.assertEqual(RULES.tag_problem('Prywatnie. Nie chcesz? <button>Dostosuj</button>', english), 'Missing tag <br/>')
        self.assertEqual(RULES.tag_problem('Prywatnie.<br /><b>Nie</b> chcesz? <button>Dostosuj</button>', english),
                         'Extra tags <b>, </b>')


class FormatProblemsTests(unittest.TestCase):

    def testEveryRuleContributesItsProblem(self):
        problems = RULES.format_problems('Usuń 1$@ [tutaj] (duck://x)', 'Delete %1$@ [here](duck://x)', plural=False)

        self.assertEqual(problems, ['Missing argument 1', 'Missing link to duck://x'])


if __name__ == '__main__':
    unittest.main()
