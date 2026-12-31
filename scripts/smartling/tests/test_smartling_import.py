#!/usr/bin/env python3

import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
SCRIPT = REPO / 'scripts/smartling/smartling_import.sh'


class SmartlingImportTests(unittest.TestCase):

    def test_rejects_a_macos_job_that_returned_xliff(self):
        with tempfile.TemporaryDirectory() as download:
            (Path(download) / 'en_de-DE.xliff').write_text('<xliff/>', encoding='utf-8')

            result = subprocess.run([str(SCRIPT), download, 'macOS'], cwd=REPO, capture_output=True, text=True)

        self.assertEqual(result.returncode, 1)
        self.assertIn('Submit the strings again', result.stdout)

    def test_rejects_an_ios_job_that_returned_only_a_stringsdict(self):
        with tempfile.TemporaryDirectory() as download:
            (Path(download) / 'Localizable_de-DE.stringsdict').write_text('<plist/>', encoding='utf-8')

            result = subprocess.run([str(SCRIPT), download, 'iOS'], cwd=REPO, capture_output=True, text=True)

        self.assertEqual(result.returncode, 1)
        self.assertIn('Submit the strings again', result.stdout)


if __name__ == '__main__':
    unittest.main()
