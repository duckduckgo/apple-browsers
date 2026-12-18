"""Tests for use-local-content-scope-scripts.sh: use points the content-scope-scripts pin at a local checkout, restore
puts Package.swift and Package.resolved back byte for byte, and a second use refuses. Runs against a temporary copy
of the two files. No build, no npm, no network.
Run: python3 -I -m unittest discover -s .agents/skills/verify-macos-browser/tests -p 'test_*.py'
"""
import os
import pathlib
import shutil
import subprocess
import tempfile
import unittest

SKILL = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
SCRIPT = os.path.join(SKILL, "scripts", "use-local-content-scope-scripts.sh")
PIN_FILE = "SharedPackages/BrowserServicesKit/Package.swift"
RESOLVED_FILE = "macOS/DuckDuckGo-macOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
PIN_LINE, = (line for line in (pathlib.Path(SKILL).parents[2] / PIN_FILE).read_text().splitlines()
             if "duckduckgo/content-scope-scripts.git" in line)


class LocalContentScopeScriptsTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = os.path.join(temp.name, "apple browsers")
        self.home = os.path.join(temp.name, "home")
        self.css = os.path.join(temp.name, "content-scope-scripts")
        os.makedirs(self.css)
        pathlib.Path(self.css, "Package.swift").write_text("// swift-tools-version:5.9\n")
        self.write(PIN_FILE, "let package = Package(\n    dependencies: [\n" + PIN_LINE + "\n    ]\n)\n")
        self.write(RESOLVED_FILE, '{\n  "pins" : [\n    { "identity" : "content-scope-scripts" }\n  ]\n}\n')

    def write(self, rel, text):
        path = os.path.join(self.root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        pathlib.Path(path).write_text(text)

    def read(self, rel):
        return pathlib.Path(self.root, rel).read_text()

    def package_files(self):
        return self.read(PIN_FILE), self.read(RESOLVED_FILE)

    def switch(self, *args):
        return subprocess.run([SCRIPT, *args], cwd=self.root, capture_output=True, text=True,
                              env={**os.environ, "VERIFY_MACOS_HOME": self.home})

    def test_switch_refuses_a_second_use_and_restores_exact_bytes_for_reuse(self):
        pin, resolved = (pathlib.Path(self.root, name) for name in (PIN_FILE, RESOLVED_FILE))
        pin.write_bytes((PIN_LINE + "\r\n").encode())
        resolved.write_bytes(b"local edits without a newline")
        before = pin.read_bytes(), resolved.read_bytes()
        for _ in range(2):
            used = self.switch("use", self.css, "--no-build")
            self.assertEqual(used.returncode, 0, used.stderr)
            local = self.package_files()
            self.assertIn('.package(path: "../../../content-scope-scripts"),', local[0])
            self.assertNotIn(PIN_LINE, local[0])
            self.assertNotEqual(self.switch("use", self.css, "--no-build").returncode, 0)
            self.assertEqual(self.package_files(), local)
            resolved.write_bytes(b"updated during build")
            self.assertEqual(self.switch("restore").returncode, 0)
            self.assertEqual((pin.read_bytes(), resolved.read_bytes()), before)

    def test_restore_preserves_later_manifest_edits_and_backup(self):
        before = self.package_files()
        self.assertEqual(self.switch("use", self.css, "--no-build").returncode, 0)
        local = self.read(PIN_FILE)
        self.write(PIN_FILE, local + "\nlet later = true")
        self.write(RESOLVED_FILE, "build rewrite")
        edited = self.package_files()
        self.assertNotEqual(self.switch("restore").returncode, 0)
        self.assertEqual(self.package_files(), edited)
        self.write(PIN_FILE, local)
        self.assertEqual(self.switch("restore").returncode, 0)
        self.assertEqual(self.package_files(), before)

    def test_rejected_pin_leaves_an_exact_restore(self):
        self.write(PIN_FILE, PIN_LINE + "\n" + PIN_LINE)
        before = self.package_files()
        self.assertNotEqual(self.switch("use", self.css, "--no-build").returncode, 0)
        self.assertEqual(self.switch("restore").returncode, 0)
        self.assertEqual(self.package_files(), before)

    def test_restore_without_use_refuses(self):
        restored = self.switch("restore")
        self.assertNotEqual(restored.returncode, 0)
        self.assertIn("nothing to restore", restored.stderr)

    def test_checkout_with_another_folder_name_gets_a_content_scope_scripts_link(self):
        other = os.path.join(self.root, "dstack-verify-css")
        os.makedirs(other)
        pathlib.Path(other, "Package.swift").write_text("// swift-tools-version:5.9\n")
        self.assertEqual(self.switch("use", other, "--no-build").returncode, 0)
        link, = pathlib.Path(self.home).rglob("content-scope-scripts")
        self.assertEqual(os.path.realpath(link), os.path.realpath(other))
        relative = os.path.relpath(link, pathlib.Path(self.root, PIN_FILE).parent)
        self.assertIn(f'.package(path: "{relative}"),', self.read(PIN_FILE))
        self.assertEqual(self.switch("restore").returncode, 0)
        self.assertFalse(link.is_symlink())

    def test_two_checkouts_restore_only_their_own_files(self):
        first = self.root
        second = first + " 2"
        shutil.copytree(first, second)
        before = self.package_files()
        self.assertEqual(self.switch("use", self.css, "--no-build").returncode, 0)
        local = self.package_files()
        self.root = second
        self.write(PIN_FILE, PIN_LINE + "\n")
        self.write(RESOLVED_FILE, "other lockfile")
        other = self.package_files()
        self.assertNotEqual(self.switch("restore").returncode, 0)
        self.assertEqual(self.package_files(), other)
        self.assertEqual(self.switch("use", self.css, "--no-build").returncode, 0)
        self.write(RESOLVED_FILE, "resolved locally")
        self.assertEqual(self.switch("restore").returncode, 0)
        self.assertEqual(self.package_files(), other)
        self.root = first
        self.assertEqual(self.package_files(), local)
        self.assertEqual(self.switch("restore").returncode, 0)
        self.assertEqual(self.package_files(), before)
        self.root = second
        self.assertEqual(self.package_files(), other)

    def test_restore_refuses_a_misplaced_backup(self):
        self.assertEqual(self.switch("use", self.css, "--no-build").returncode, 0)
        local = self.package_files()
        owner, = pathlib.Path(self.home).rglob("owner")
        owner.write_text("another checkout")
        restored = self.switch("restore")
        self.assertNotEqual(restored.returncode, 0)
        self.assertIn("another checkout", restored.stderr)
        self.assertEqual(self.package_files(), local)


if __name__ == "__main__":
    unittest.main()
