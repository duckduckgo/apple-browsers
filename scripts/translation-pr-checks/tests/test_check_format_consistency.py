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

    def testTheAuditFindsBrokenTranslationsAlreadyOnTheBaseBranch(self):
        self.commit_base({ENGLISH: strings({'go.to': 'Go to %@'}), POLISH: strings({'go.to': 'Idź do'})})

        result = self.check('iOS', '--all')

        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn('pl: Missing argument 1', result.stdout)


if __name__ == '__main__':
    unittest.main()
