"""Test the startup scenario and order file generation."""

import importlib.util
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import Mock, call, patch


def load_script(name):
    path = Path(__file__).parents[1] / "order-file" / f"{name}.py"
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


order_file = load_script("generate")
capture = load_script("capture")


class OrderFileTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.work = Path(directory.name)

    def save_onboarding_state(self, completed):
        preferences = self.work / "Library/Preferences" / f"{capture.BUNDLE}.plist"
        preferences.parent.mkdir(parents=True)
        preferences.write_bytes(plistlib.dumps({"com.duckduckgo.tutorials.hasSeenOnboarding": completed}))

    def test_waits_for_ios_to_save_onboarding(self):
        with patch.object(capture.time, "sleep", side_effect=lambda seconds: self.save_onboarding_state(True)):
            capture.require_onboarding_complete(self.work)

    @patch.object(capture.time, "sleep", lambda seconds: None)
    @patch.object(capture, "simctl")
    def test_incomplete_onboarding_prevents_profiling(self, simctl):
        self.save_onboarding_state(False)
        with self.assertRaisesRegex(RuntimeError, "Onboarding"):
            capture.capture(self.work, Mock(), "launch1")
        simctl.assert_not_called()

    @patch.object(capture, "simctl")
    def test_plain_launch_must_restore_the_tab_even_when_a_profile_exists(self, simctl):
        self.save_onboarding_state(True)
        profile = self.work / "tmp/ready.profraw"
        profile.parent.mkdir()
        simctl.side_effect = lambda *args: profile.write_bytes(b"profile")
        server = Mock()
        server.visible.wait.return_value = False
        with self.assertRaisesRegex(RuntimeError, "expected tab"):
            capture.capture(self.work, server, "launch4")
        server.visible.clear.assert_called_once()
        self.assertEqual(simctl.call_args_list, [call("launch", capture.BUNDLE)])

    def test_only_unique_live_functions_are_used(self):
        path = self.work / "browser.map"
        path.write_text("""# Sections:
0x100004000 0x00004000 __TEXT __text
0x100008000 0x00000010 __TEXT __stubs
# Symbols:
0x100004000 0x00000008 [  1] _main
0x100004008 0x00000008 [  1] _$sLaunch
0x100004010 0x00000008 [  1] _duplicate
0x100004018 0x00000008 [  2] _duplicate
0x100008000 0x00000010 [  0] _stub
# Dead Stripped Symbols:
0x100004020 0x00000020 [  1] _unused
""")
        functions = order_file.read_functions(path)
        self.assertEqual(functions, {"_main": 0x100004000, "_$sLaunch": 0x100004008})
        profile = "# Ordered functions\n/tmp/File.swift:$sLaunch\nmain\n$sMissing\n_$sLaunch\n_duplicate\n"
        self.assertEqual(order_file.match_symbols(profile, functions), ["_$sLaunch", "_main"])

    def test_no_matches_is_an_error(self):
        with self.assertRaisesRegex(ValueError, "No profile entries"):
            order_file.match_symbols("missing", {"_main": 0})

    @patch.object(order_file.subprocess, "run")
    def test_multiple_definitions_are_removed_and_final_warnings_fail(self, run):
        warning = "ld: warning: _foo specified in order_file but it exists in multiple .o files.\n"
        (self.work / "candidate.log").write_text(warning * 2)
        (self.work / "final.log").write_text(warning)
        self.assertEqual(order_file.link(self.work, "candidate", ["_foo", "_bar"]), {"_foo"})
        with self.assertRaisesRegex(ValueError, "multiple"):
            order_file.link(self.work, "final", ["_foo", "_bar"])
        self.assertEqual(run.call_args.args[0][-1], self.work / "DuckDuckGo.order")

    def test_linker_must_apply_the_order(self):
        functions = {"_main": 0x4000, "_foo": 0x4008, "_bar": 0x8000}
        order_file.verify_order(["_main", "_foo", "_bar"], functions)
        self.assertEqual(order_file.pages(functions, functions), 2)
        with self.assertRaisesRegex(ValueError, "adjacent pairs"):
            order_file.verify_order(["_bar", "_main", "_foo"], functions)
        with self.assertRaisesRegex(ValueError, "missing"):
            order_file.verify_order(["_main", "_deleted"], functions)
