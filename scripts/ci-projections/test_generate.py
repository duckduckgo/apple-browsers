import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


GENERATOR = Path(__file__).with_name("generate.py").resolve()
WORKFLOW = """name: 'Build <app> & test'
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - run: echo build
"""


class CIProjections(unittest.TestCase):
    def test_working_tree(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            workflows = root / ".github/workflows"
            workflows.mkdir(parents=True)
            old = workflows / "old.yml"
            build = workflows / "build.yaml"
            old.write_text(WORKFLOW)
            build.write_text(WORKFLOW)

            def run(*args):
                return subprocess.check_output(args, cwd=root, text=True)

            run("git", "init", "-q")
            run("git", "add", ".github")
            run("git", "-c", "user.name=Test", "-c", "user.email=test@example.com",
                "-c", "commit.gpgsign=false", "commit", "-qm", "Base")
            self.assertIn("No changes", run(sys.executable, GENERATOR, "HEAD"))

            old.unlink()
            build.write_text(WORKFLOW.replace("on: push", "on: pull_request"))
            (workflows / "new.yml").write_text(WORKFLOW)
            (workflows / "notes.md").write_text("Ignore me")
            run(sys.executable, GENERATOR, "HEAD")

            output, = (root / "build/ci-projections").iterdir()
            report = (output / "ci-changes.html").read_text()
            self.assertIn("Build &lt;app&gt; &amp; test", report)
            self.assertNotIn("notes.md", report)
            self.assertIn("Added pull_request", report)
            self.assertIn("Removed push", report)
            self.assertEqual(report.count("data:image/png;base64,"), 3)
            for name, status in [("old.yml", "Removed"), ("build.yaml", "Modified"), ("new.yml", "Added")]:
                self.assertIn(f"<b>{status}</b>", report)
                self.assertTrue((output / f"{name}.html").is_file())
                comparison = json.loads((output / f"{name}.json").read_text())
                self.assertEqual(comparison["format"], "projections.comparison")
            self.assertFalse(list((root / ".github/projections").iterdir()))


if __name__ == "__main__":
    unittest.main()
