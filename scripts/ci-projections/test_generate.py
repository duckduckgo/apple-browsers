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


PIPELINE = WORKFLOW + """  check:
    runs-on: ubuntu-latest
    steps:
      - run: echo check
  archive:
    name: 'Archive <app>'
    needs: build
    runs-on: ubuntu-latest
    steps:
      - run: echo archive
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
            build.write_text(PIPELINE)
            script = workflows / "script.yml"
            script.write_text(WORKFLOW)

            def run(*args):
                return subprocess.check_output(args, cwd=root, text=True)

            run("git", "init", "-q")
            run("git", "add", ".github")
            run("git", "-c", "user.name=Test", "-c", "user.email=test@example.com",
                "-c", "commit.gpgsign=false", "commit", "-qm", "Base")
            self.assertIn("No changes", run(sys.executable, GENERATOR, "HEAD"))

            old.unlink()
            build.write_text(PIPELINE.replace("on: push", "on: pull_request").replace("needs: build", "needs: check"))
            script.write_text(WORKFLOW.replace("echo build", "echo changed"))
            (workflows / "new.yml").write_text(WORKFLOW)
            (workflows / "notes.md").write_text("Ignore me")
            run(sys.executable, GENERATOR, "HEAD")

            output, = (root / "build/ci-projections").iterdir()
            report = (output / "ci-changes.html").read_text()
            self.assertIn("Build &lt;app&gt; &amp; test", report)
            self.assertNotIn("notes.md", report)
            self.assertIn("<b>Added</b><code>pull_request", report)
            self.assertIn("<b>Removed</b><code>push", report)
            self.assertIn("Modified · Archive &lt;app&gt;", report)
            self.assertIn("<p>Needs</p>", report)
            self.assertIn("<b>Before</b><code>build</code>", report)
            self.assertIn("<b>After</b><code>check</code>", report)
            self.assertIn("Review YAML", report)
            self.assertNotIn("<img", report)
            self.assertEqual(list(output.glob("*.html")), [output / "ci-changes.html"])
            self.assertFalse(list(output.glob("*.png")))
            for name, status in [("old.yml", "Removed"), ("build.yaml", "Modified"), ("new.yml", "Added")]:
                self.assertIn(f"<b>{status}</b>", report)
                comparison = json.loads((output / f"{name}.json").read_text())
                self.assertEqual(comparison["format"], "projections.comparison")
            self.assertFalse(list((root / ".github/projections").iterdir()))


if __name__ == "__main__":
    unittest.main()
