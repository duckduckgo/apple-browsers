import contextlib
from datetime import datetime, timezone
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

SKILL = Path(__file__).resolve().parents[1]
PROOF = SKILL / "examples/t13_pir_dashboard.py"
sys.path.insert(0, str(SKILL / "scripts"))
import harness
import plistlib
import vhelp


class LocalAppTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.app = self.root / "DuckDuckGo Debug PIR verify.app"
        self.source = self.root / "Debug/DuckDuckGo - verify-test.app"
        self.binary = Path("Contents/MacOS") / self.source.stem
        executable = self.source / self.binary
        executable.parent.mkdir(parents=True)
        executable.write_text("new")
        executable.chmod(0o755)
        self.app.mkdir()
        (self.app / "old").touch()

    def install(self, *args):
        with mock.patch.object(vhelp, "installed_app", return_value=self.app):
            vhelp.cmd_install("PIR", self.source, "2", *args)

    def test_install_replaces_only_a_stopped_debug_app(self):
        self.assertEqual(vhelp.installed_app("Debug", "PIR"), Path("/Applications") / self.app.name)
        with mock.patch.object(vhelp, "require_stopped") as check:
            check.side_effect = [None, SystemExit("running")]
            with self.assertRaisesRegex(SystemExit, "running"):
                self.install()
            self.assertTrue((self.app / "old").exists())
            self.assertFalse(self.app.with_suffix(".app.new").exists())
            staged = self.app.with_suffix(".app.new")
            staged.mkdir()
            (staged / "partial").touch()
            check.side_effect = None
            self.install()
        self.assertEqual((self.app / self.binary).read_text(), "new")
        self.assertFalse((self.app / "old").exists())
        self.assertFalse((self.app / "partial").exists())
        self.assertFalse(self.app.with_suffix(".app.old").exists())

    def test_install_locks_through_launch_and_rechecks_after_copy(self):
        run = subprocess.run
        launchable = False

        def launch(command, **kwargs):
            if command[0] == "ditto":
                return run(command, **kwargs)
            self.assertEqual((self.app / self.binary).read_text(), "new")
            if command[1] == "check-launch":
                self.assertEqual(command[2:], ["2"])
                return subprocess.CompletedProcess(command, 0 if launchable else 2)
            self.assertTrue(launchable)
            self.assertEqual(command, ["open", "-n", self.app, "--args"])
            with self.assertRaisesRegex(SystemExit, "Another operation"):
                self.install()
            return subprocess.CompletedProcess(command, 0)

        with mock.patch.object(vhelp, "require_stopped"), mock.patch.object(subprocess, "run", side_effect=launch) as calls:
            with self.assertRaises(SystemExit):
                self.install("--args")
            launchable = True
            self.install("--args")
            self.assertEqual(calls.call_args.args[0][0], "open")

    def test_install_name_cannot_escape_the_applications_folder(self):
        for name in ("", "../test", "Other.app", "a/b"):
            with self.assertRaises(SystemExit):
                vhelp.installed_app("Debug", name)

    def test_failed_swap_rolls_back_and_unlocks(self):
        rename = Path.rename

        def swap(source, destination):
            if destination == self.app:
                self.assertFalse(self.app.exists())
                with self.assertRaisesRegex(SystemExit, "Another operation on DuckDuckGo"):
                    self.install()
                if source == self.app.with_suffix(".app.new"):
                    raise OSError("swap failed")
            return rename(source, destination)

        with mock.patch.object(vhelp, "require_stopped"), mock.patch.object(Path, "rename", swap):
            with self.assertRaisesRegex(OSError, "swap failed"):
                self.install()
        self.assertTrue((self.app / "old").exists())
        self.assertFalse(self.app.with_name(f".{self.app.name}.lock").exists())

    def test_running_app_refuses_install(self):
        with mock.patch.object(subprocess, "run") as run:
            run.return_value.returncode = 0
            with self.assertRaisesRegex(SystemExit, "Quit DuckDuckGo"):
                self.install()
            self.assertEqual(run.call_args.args[0][0], "pgrep")
        pattern = run.call_args.args[0][-1]
        self.assertRegex(str(self.app) + "/Contents/Library/LoginItems/Agent.app/Contents/MacOS/Agent", pattern)
        self.assertNotRegex(str(self.app.with_suffix(".app.old")) + "/Contents/MacOS/x", pattern)
        self.assertTrue((self.app / "old").exists())

    def fake_display(self):
        script = self.root / "scripts/verify.sh"
        script.parent.mkdir()
        script.write_bytes((SKILL / "scripts/verify.sh").read_bytes())
        script.chmod(0o755)
        ax = self.root / ".bin/ax"
        ax.parent.mkdir()
        ax.write_text('#!/bin/sh\ncase "$1" in\nfront) echo yes;;\n'
                      'winrect) if [ "$2" = 2 ] && { [ "$OUTSIDE" = now ] || '
                      '{ [ "$OUTSIDE" = recording ] && [ -f "$VERIFY_RUN_DIR/recording.pid" ]; }; }; then\n'
                      'echo "OFF DISPLAY: Second window is outside the built-in display"; exit 2; fi\n'
                      'if [ "$2" != "$SCREEN" ] || [ "$MOVED" = yes ]; then echo "Cannot capture"; exit 2; fi\n'
                      'if [ -n "$3" ]; then echo "$RECT $(cat "$VERIFY_RUN_DIR/id" 2>/dev/null || echo 42)"; else echo "$RECT"; fi;;\nsetwin) echo "$2 $3" > "$VERIFY_RUN_DIR/frame";;\nesac\n')
        ax.chmod(0o755)
        shrink = ax.with_name("shrink")
        shrink.write_text("#!/bin/sh\ntest -s \"$1\"\n")
        shrink.chmod(0o755)
        capture = self.root / ".bin/capture"
        capture.write_text(f"""#!{sys.executable}
import signal, sys, os
from pathlib import Path
assert sys.argv[1:3] == ["135", "42"]
path = Path(sys.argv[3])
path.write_bytes(b"capture")
if path.suffix == ".png":
    assert not (path.parent / "recording.pid").exists()
    sys.exit(0)
signal.signal(signal.SIGUSR1, lambda *_: path.with_name(".frame.png").write_bytes(b"capture"))
signal.signal(signal.SIGINT, lambda *_: sys.exit(0))
print("started", flush=True)
try:
    while True: signal.pause()
finally:
    if not os.environ.get("INCOMPLETE"):
        print("finished", flush=True)
""")
        capture.chmod(0o755)
        (self.root / "run").mkdir()
        (self.root / "run/launch.json").write_text(json.dumps(dict(pid=135)))
        env = dict(os.environ, PATH=f"{ax.parent}:{os.environ['PATH']}", VERIFY_MACOS_HOME=str(self.root),
                   VERIFY_RUN_DIR=str(self.root / "run"), RECT="-900,80,800,600", SCREEN="2")
        return script, env

    def test_window_requests_usable_height_and_accepts_only_frames_on_the_laptop(self):
        script, env = self.fake_display()
        command = ["bash", script, "window", "pir", "built-in", "2"]
        result = subprocess.run(command, env=env, capture_output=True, text=True, check=True)
        self.assertEqual(Path(env["VERIFY_RUN_DIR"], "frame").read_text().strip(), "built-in 2")
        self.assertEqual(harness._readback(result.stdout, "window"), env["RECT"])
        result = subprocess.run(command, env=dict(env, MOVED="yes"), capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("Cannot capture", result.stderr)

    def test_capture_refuses_a_moved_window_or_disconnected_display(self):
        script, env = self.fake_display()
        shot = ["bash", script, "shot", "pir", "dashboard", "2"]
        result = subprocess.run(shot, env=env, capture_output=True, text=True, check=True)
        self.assertEqual(Path(env["VERIFY_RUN_DIR"], "dashboard.png").read_bytes(), b"capture")
        for changed in (dict(MOVED="yes"), dict(SCREEN="")):
            for command in (shot, ["bash", script, "record", "pir", "start", "2"]):
                result = subprocess.run(command, env={**env, **changed}, capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)
                self.assertIn("Cannot capture", result.stderr)

    def test_recording_allows_a_runner_window_at_the_same_position_but_requires_finalization(self):
        script, env = self.fake_display()
        folder = Path(env["VERIFY_RUN_DIR"])
        command = [script, "record", "pir"]
        env["INCOMPLETE"] = "1"
        subprocess.run([*command, "start", "2"], env=env, capture_output=True, check=True)
        subprocess.run([script, "shot", "pir", "dashboard", "2"], env=env, capture_output=True, check=True)
        self.assertEqual((folder / "dashboard.png").read_bytes(), b"capture")
        (folder / "id").write_text("43")
        time.sleep(0.6)
        result = subprocess.run([*command, "stop", "2"], env=env, capture_output=True, text=True)
        self.assertFalse((folder / "recording.cut").exists())
        self.assertIn("INCOMPLETE RECORDING", result.stdout)
        self.assertEqual(result.returncode, 2)

    def test_a_second_window_off_screen_blocks_capture_even_if_the_first_still_fits(self):
        script, env = self.fake_display()
        for action, outside in (("shot", "now"), ("record", "now"), ("record", "recording")):
            with self.subTest(action=action, outside=outside), mock.patch.object(
                    harness, "VERIFY_SH", str(script)), mock.patch.dict(os.environ, env, OUTSIDE=outside):
                rec = harness.Record()
                mac = harness.Mac("pir", env["VERIFY_RUN_DIR"], rec)
                mac.builtin_display = 2
                mac.check("dashboard loaded", True)
                rec.app_running = True
                if action == "shot":
                    mac.shot("dashboard")
                    self.assertFalse(rec.shots)
                else:
                    harness._record(mac, rec, "start")
                    if "error" not in rec.video:
                        harness._record(mac, rec, "stop")
                    self.assertIn("error", rec.video)
                self.assertEqual(harness.label(rec), ("FAIL", 1))

    def test_vm_build_refuses_before_copy_or_launch(self):
        (self.root / "vm").write_text("vm-1")
        result = subprocess.run([SKILL / "scripts/verify.sh", "build", "pir", "--install-as", "Example"],
                                env={**os.environ, "VERIFY_RUN_DIR": str(self.root), "VERIFY_MACOS_HOME": str(self.root)},
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 64)
        self.assertIn("--target mac", result.stdout)

    def test_refused_build_cleanup_leaves_the_running_copy_alone(self):
        process = subprocess.Popen(["sleep", "60"])
        try:
            pgrep = self.root / "pgrep"
            pgrep.write_text(f"#!/bin/sh\necho {process.pid}\n")
            pgrep.chmod(0o755)
            env = {**os.environ, "PATH": f"{self.root}:{os.environ['PATH']}",
                   "VERIFY_MACOS_HOME": str(self.root), "VERIFY_RUN_DIR": str(self.root / "run")}
            script = SKILL / "scripts/verify.sh"
            result = subprocess.run([script, "build", "pir", "--install-as", "Example"], env=env, capture_output=True, text=True)
            self.assertIn("Quit DuckDuckGo", result.stderr)
            self.assertNotEqual(result.returncode, 0)
            subprocess.run([script, "cleanup", "pir"], env=env, capture_output=True, check=True)
            self.assertIsNone(process.poll())
        finally:
            process.terminate()
            process.wait()


class AccessibilityTests(unittest.TestCase):
    def run_swift(self, body):
        source = (SKILL / "scripts/ax.swift").read_text()
        return subprocess.run(["swift", "-suppress-warnings", "-"], input=body + "\nexit(0)\n" + source,
                              capture_output=True, text=True)

    def test_laptop_frame_uses_the_usable_height_and_refuses_a_spill(self):
        for outside in ("-1440, y: 90, width: 1280, height: 920", "0, y: 90, width: 1280, height: 852"):
            result = self.run_swift(f"""
            let left = CGRect(x: -1600, y: 90, width: 1600, height: 900)
            let above = CGRect(x: 0, y: -720, width: 1100, height: 680)
            print(builtInFrame(left) == CGRect(x: -1440, y: 90, width: 1280, height: 900))
            print(builtInFrame(above) == above)
            checkCapture(above, in: above)
            checkCapture(CGRect(x: -1440, y: 90, width: 1280, height: 852), in: left)
            print("inside")
            checkCapture(CGRect(x: {outside}), in: left)
            """)
            self.assertEqual(result.returncode, 2, result.stderr)
            self.assertEqual(result.stdout.splitlines()[:3], ["true", "true", "inside"])
            self.assertIn("Cannot capture", result.stdout)

    def test_exact_placeholder_beats_partial_text_and_description_still_matches(self):
        result = self.run_swift('''
        for field in [["AXPlaceholderValue": "First name"], ["AXDescription": "First name"],
                      ["AXTitle": "First name of user"], ["AXIdentifier": "First name"]] {
            print(matchTier("First name") { field[$0] ?? "" } ?? -1, matchTier("id=First name") { field[$0] ?? "" } ?? -1)
        }
        ''')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ["1 -1", "1 -1", "2 -1", "0 0"])

    def test_click_accepts_a_laptop_point_and_rejects_the_external_screen_at_its_edge(self):
        result = self.run_swift('''
        let screen = CGRect(x: -100, y: 0, width: 100, height: 100)
        checkClick(CGPoint(x: -1, y: 50), bounds: screen)
        print("inside")
        checkClick(CGPoint(x: 0, y: 50), bounds: screen)
        ''')
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("inside", result.stdout)

    def test_screen_must_be_unlocked_and_awake_to_launch(self):
        for locked, asleep, reason in (("true", "false", "screen is locked"), ("false", "true", "display is asleep")):
            with self.subTest(reason=reason):
                result = self.run_swift(f'''
                checkScreen(session: [:], asleep: false)
                print("allowed")
                checkScreen(session: ["CGSSessionScreenIsLocked": {locked}], asleep: {asleep})
                ''')
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertEqual(result.stdout.splitlines()[0], "allowed")
                self.assertIn(reason, result.stdout)
                self.assertIn("unlock the Mac and run again", result.stdout)

    def test_launch_needs_the_saved_frame_on_the_laptop_when_the_external_display_is_primary(self):
        result = self.run_swift('''
        let laptop = CGRect(x: -1512, y: 0, width: 1512, height: 982)
        let seeded = launchFrame(visible: CGRect(x: -1512, y: 0, width: 1512, height: 949))
        print(seeded)
        checkLaunchDisplay(primaryIsBuiltIn: true, savedFrameOnBuiltIn: false)
        checkLaunchDisplay(primaryIsBuiltIn: false, savedFrameOnBuiltIn: savedFrame(seeded, isOn: laptop))
        print("allowed")
        print(savedFrame(nil, isOn: laptop), savedFrame("73 0 1280 949 0 0 1512 949", isOn: laptop))
        checkLaunchDisplay(primaryIsBuiltIn: false, savedFrameOnBuiltIn: savedFrame("73 0 1280 949 0 0 1512 949", isOn: laptop))
        ''')
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(result.stdout.splitlines()[:3],
                         ["-1396 0 1280 949 -1512 0 1512 949", "allowed", "false false"])
        self.assertIn("saved window frame is not on the built-in display", result.stdout)

    def test_menu_value_preserves_the_full_url_and_refuses_a_missing_item(self):
        url = "https://example.test/" + "a" * 150
        result = self.run_swift(f"""
        print(menuValue(["Other", "Current URL: {url}"], prefix: "Current URL:"))
        print(menuValue(["Other"], prefix: "Current URL:"))
        """)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(result.stdout.splitlines()[0], url)

    def test_only_visible_app_windows_on_the_captured_display_count(self):
        result = self.run_swift('''
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let laptop = CGRect(x: -1200, y: 0, width: 1200, height: 800)
        let browser: [String: Any] = ["kCGWindowOwnerPID": 42, "kCGWindowNumber": 7, "kCGWindowLayer": 0, "kCGWindowBounds": laptop.dictionaryRepresentation]
        let other: [String: Any] = ["kCGWindowOwnerPID": 43, "kCGWindowNumber": 7, "kCGWindowLayer": 0, "kCGWindowBounds": screen.dictionaryRepresentation]
        for display in [screen, laptop.offsetBy(dx: 1, dy: 0), laptop] {
            print(checkWindows([browser, other], pid: 42, bounds: display, builtIn: false) { print("hidden") }.count)
        }
        ''')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ["0", "0", "1"])

    def test_guard_rejects_a_second_window_crossing_the_edge_only_for_the_app_pid(self):
        result = self.run_swift('''
        let screen = CGRect(x: -100, y: 0, width: 100, height: 100)
        let inside: [String: Any] = ["kCGWindowOwnerPID": 42, "kCGWindowNumber": 7, "kCGWindowLayer": 0, "kCGWindowBounds": screen.dictionaryRepresentation]
        let outside: [String: Any] = ["kCGWindowOwnerPID": 43, "kCGWindowBounds": screen.offsetBy(dx: 1, dy: 0).dictionaryRepresentation]
        print(checkWindows([inside, outside], pid: 42, bounds: screen, builtIn: true) { print("hidden") }.count)
        var second = outside
        second["kCGWindowOwnerPID"] = 42
        _ = checkWindows([inside, second], pid: 42, bounds: screen, builtIn: true) { print("hidden") }
        ''')
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(result.stdout.splitlines()[:2], ["1", "hidden"])
        self.assertIn("outside the built-in display", result.stdout)


class DashboardTests(unittest.TestCase):
    def setUp(self):
        with mock.patch.dict(os.environ, PIR_DASHBOARD_URL="http://localhost:8080/dbp"):
            self.proof, problems = harness.load(str(PROOF))
        self.assertEqual(problems, [])
        self.assertEqual(self.proof.CONDITIONS, dict(window="built-in"))
        self.assertEqual((self.proof.CONFIGURATION, self.proof.INSTALL_AS, self.proof.LIVE), ("Debug", "PIR", []))
        self.mac = mock.Mock()
        self.mac.check.side_effect = lambda name, ok: self.assertTrue(ok, name)
        self.mac._error.side_effect = lambda message: harness.ProofError(message)
        self.mac._act.return_value = ""
        self.mac.eventually.side_effect = self.poll

    def poll(self, what, read, **kwargs):
        result = read()
        if not result:
            raise harness.ProofError(what)
        return result

    def test_failed_url_write_restores_every_preference_before_launch(self):
        with self.preferences(dict(urlType="production")), mock.patch.object(
                subprocess, "check_output", side_effect=["1", "wrong url"]):
            with self.assertRaisesRegex(ValueError, "customURLValue"), self.proof.launch_settings():
                self.fail("launched with an unverified URL")

    def test_only_a_local_preview_base_is_accepted(self):
        for url in ("", "https://duckduckgo.com/dbp", "http://localhost", "http://localhost/",
                    "http://localhost/dbp/other", "http://localhost/dbp-other", "http://user@localhost/dbp",
                    "http://127.0.0.1:8080/dbp", "https://[::1]/dbp/"):
            with self.subTest(url=url), mock.patch.dict(os.environ, PIR_DASHBOARD_URL=url):
                proof, problems = harness.load(str(PROOF))
                self.assertEqual(proof is not None, url.startswith(("http://127.", "https://[")), problems)

    @contextlib.contextmanager
    def preferences(self, previous):
        suite = self.proof.SUITE
        with tempfile.TemporaryDirectory() as home, mock.patch.object(Path, "home", return_value=Path(home)):
            domain = Path(home, "Library/Group Containers", suite, "Library/Preferences", suite)
            plist = Path(f"{domain}.plist")
            if previous:
                domain.parent.mkdir(parents=True)
                plist.write_bytes(plistlib.dumps(previous))
            settings = previous.copy()

            def defaults(args, **kwargs):
                tool, operation, target, key, *value = args
                self.assertEqual((tool, target), ("defaults", domain))
                if operation == "read":
                    return subprocess.CompletedProcess(args, int(key not in settings))
                if operation == "delete":
                    del settings[key]
                else:
                    self.assertEqual(operation, "write")
                    kind, raw = value
                    settings[key] = raw == "true" if kind == "-bool" else raw

            def read(args, **kwargs):
                value = settings[args[-1]]
                return "1" if value is True else value

            with mock.patch.object(subprocess, "run", side_effect=defaults), \
                    mock.patch.object(subprocess, "check_output", side_effect=read):
                yield domain.parent, settings
            self.assertEqual(settings, previous)

    def test_free_scan_settings_restored_even_when_the_entry_is_unavailable(self):
        activation = "macos.browser.freemium.dbp.did.activate"
        cases = ({}, {self.proof.FREE_SCAN: True, activation: False}, {self.proof.FREE_SCAN: False, activation: True})
        for previous in cases:
            with self.subTest(previous=previous), self.preferences(previous) as (_, settings):
                self.mac.reset_mock()
                unavailable = previous.get(activation) is False
                self.mac.click.side_effect = [None, harness.ProofError("unavailable")] if unavailable else None
                with self.assertRaises(harness.ProofError) if unavailable else contextlib.nullcontext():
                    with self.proof.launch_settings():
                        self.assertIs(settings[self.proof.FREE_SCAN], True)
                        settings[activation] = True
                        self.assertEqual(settings["urlType"], "custom")
                        self.assertEqual(settings["customURLValue"], self.proof.DASHBOARD_URL)
                        self.proof.open_dashboard(self.mac)
                self.assertEqual(self.mac.click.call_args_list, [mock.call("NavigationBarViewController.optionsButton"),
                                                               mock.call("id=openFreemiumDBP:")])

    def test_lock_after_url_switch_restores_preferences_without_more_input(self):
        for previous in ({}, dict(urlType="production", customURLValue="http://localhost:9000/DBP"), dict(urlType="custom")):
            with self.subTest(previous=previous), self.preferences(previous) as (folder, settings):
                mac = harness.Mac("pir", folder, harness.Record())

                def command(_, action, *args):
                    if action == "clickel" and args[0] == "NavigationBarViewController.optionsButton":
                        self.assertEqual(settings["customURLValue"], self.proof.DASHBOARD_URL)
                        return 2, "SCREEN UNAVAILABLE: locked"
                    return 0, self.proof.DASHBOARD_URL

                mac._sh = mock.Mock(side_effect=command)
                with self.assertRaisesRegex(harness.ProofError, "SCREEN UNAVAILABLE: locked"), self.proof.launch_settings():
                    (folder / "launch.json").write_text(json.dumps(dict(pid=42)))
                    self.proof.run(mac)
                self.assertEqual(len(mac.rec.action_errors), 1)
                self.assertEqual(mac._sh.call_args, mock.call("ax", "clickel", "NavigationBarViewController.optionsButton"))

    def test_dashboard_needs_rendered_content_on_one_local_page_in_any_profile_state(self):
        for path in ("", "/dashboard", "/profile/welcome?action=onboarding", "/freemium?action=onboarding"):
            url = self.proof.DASHBOARD_URL + path
            for suffix, visible in (("", False), ("\trendered", True),
                                    ("\trendered\tpaused scans and removal requests", False)):
                with self.subTest(path=path, suffix=suffix):
                    self.mac._do.return_value = url + suffix
                    self.assertEqual(self.proof.dashboard_visible(self.mac), visible)
                    self.mac._do.assert_called_with("ax", "web-urls", self.proof.UPDATE_REQUIRED)

    def test_another_web_view_cannot_satisfy_the_dashboard_check(self):
        for other in ("http://localhost:8080/dbp-other", "http://localhost:8181/dbp", "https://duckduckgo.com/dbp",
                      "http://localhost:8080/dbp/dashboard"):
            self.mac._do.return_value = other + "\trendered\nhttp://localhost:8080/dbp"
            self.assertFalse(self.proof.dashboard_visible(self.mac))

    def test_rendered_404_at_the_local_url_fails_before_the_dashboard_screenshot(self):
        self.mac.tab_count.return_value = 1
        self.mac._do.return_value = self.proof.DASHBOARD_URL + "\trendered"
        with tempfile.TemporaryDirectory() as evidence, mock.patch.object(subprocess, "run") as log:
            self.mac.evidence = evidence
            Path(evidence, "launch.json").write_text(json.dumps(dict(pid=42)))
            log.return_value = subprocess.CompletedProcess([], 0, stdout="")
            with self.assertRaisesRegex(harness.ProofError, "handshake"):
                self.proof.run(self.mac)
            self.mac.shot.assert_not_called()

    def test_opening_pir_does_not_run_a_broker_unless_requested(self):
        self.mac.tab_count.return_value = 1
        self.mac._do.return_value = self.proof.DASHBOARD_URL + "/freemium\trendered"
        with tempfile.TemporaryDirectory() as evidence, mock.patch.object(
                self.proof, "check_handshake"), mock.patch.object(self.proof, "run_broker_diagnostic") as diagnostic:
            self.mac.evidence = evidence
            Path(evidence, "launch.json").write_text(json.dumps(dict(pid=42)))
            with mock.patch.dict(os.environ):
                os.environ.pop("PIR_RUN_BROKER_DIAGNOSTIC", None)
                self.proof.run(self.mac)
                self.mac.shot.assert_called_once_with("pir-entry")
                diagnostic.assert_not_called()
                self.mac.press.assert_not_called()
                os.environ["PIR_RUN_BROKER_DIAGNOSTIC"] = "1"
                self.proof.run(self.mac)
                diagnostic.assert_called_once_with(self.mac)

    def test_update_required_after_handshake_blocks_the_scan(self):
        mac = harness.Mac("pir", ".", harness.Record())
        with tempfile.TemporaryDirectory() as evidence, mock.patch.object(
                self.proof, "dashboard_visible", side_effect=[True, False]), mock.patch.object(
                self.proof, "handshake_reply", return_value=self.proof.KNOWN_MISMATCH):
            mac.evidence = evidence
            Path(evidence, "launch.json").write_text(json.dumps(dict(pid=42)))
            mac._do = mock.Mock(return_value="focused")
            mac.tab_count = mock.Mock(return_value=1)
            mac.expect_tab_count = mac.expect_url_contains = mock.Mock()
            mac.shot = mock.Mock()
            with self.assertRaisesRegex(harness.CheckFailed, "still visible"):
                self.proof.run(mac)
            mac.shot.assert_not_called()

    def test_handshake_requires_current_process_timestamp_and_unambiguous_versions(self):
        since = datetime(2026, 1, 1, 12, 0, 0, 500000, tzinfo=timezone.utc)
        event = dict(timestamp="2026-01-01 12:00:00.600000+0000", processID=42, eventMessage=self.proof.MATCH)
        with mock.patch.object(subprocess, "run") as run:
            run.return_value.returncode = 0
            run.return_value.stdout = "\n".join(map(json.dumps, [
                dict(event, processID=12), dict(event, timestamp="2026-01-01 12:00:00.400000+0000")]))
            self.assertFalse(self.proof.handshake_reply(42, since))
            for replies, expected in [
                    ([self.proof.MATCH], "match"), ([self.proof.KNOWN_MISMATCH], "warning"),
                    ([self.proof.MALFORMED], "fail"), ([self.proof.MISMATCH], "fail"),
                    ([self.proof.MISMATCH + ": UI=10 native=13"], "fail"),
                    ([self.proof.MATCH, self.proof.MALFORMED], "fail")]:
                with self.subTest(replies=replies):
                    run.return_value.stdout = "\n".join(json.dumps(dict(event, eventMessage=r)) for r in replies)
                    rec = harness.Record()
                    mac = harness.Mac("pir", ".", rec)
                    with self.assertRaises(harness.CheckFailed) if expected == "fail" else contextlib.nullcontext():
                        self.proof.check_handshake(mac, 42, since)
                    self.assertEqual(bool(rec.warnings), expected == "warning")
                    if expected == "warning":
                        self.assertIn("success=false", rec.warnings[0])
            run.return_value.returncode = 1
            with self.assertRaisesRegex(RuntimeError, "Cannot read"):
                self.proof.handshake_reply(42, since)

    def test_runner_requires_a_single_checked_hide_web_view_before_run(self):
        off = 'AXCheckBox desc="Hide WebView" value="0"'
        on = 'AXCheckBox desc="Hide WebView" value="1"'
        for states, presses, error in [([off, on], 1, None), ([on, on], 0, None),
                                      ([off, off], 1, harness.CheckFailed), ([""], 0, harness.ProofError),
                                      ([off + "\n" + on], 0, harness.ProofError)]:
            with self.subTest(states=states):
                mac = harness.Mac("pir", ".", harness.Record())
                mac._do = mock.Mock(side_effect=states)
                mac.press = mock.Mock()
                with self.assertRaises(error) if error else contextlib.nullcontext():
                    self.proof.hide_web_view(mac)
                self.assertEqual(mac.press.call_count, presses)

    def test_two_runs_create_one_record_and_leave_other_profiles_alone(self):
        def response(body):
            result = io.BytesIO(json.dumps(body).encode())
            result.status = 200
            return result

        other = dict(self.proof.PROFILE, age=58)
        saved = dict(self.proof.PROFILE, id=1)
        with mock.patch.object(self.proof.http.client, "HTTPConnection") as connect:
            connection = connect.return_value
            connection.getresponse.side_effect = [response(dict(profiles=[other])), response(saved),
                                                  response(dict(profiles=[other, saved]))]
            self.proof.seed_fake_broker(self.mac)
            self.proof.seed_fake_broker(self.mac)
        self.assertEqual([call.args[:2] for call in connection.request.call_args_list],
                         [("GET", "/api/profiles"), ("POST", "/api/profiles"), ("GET", "/api/profiles")])
        self.assertEqual(connection.close.call_count, 2)
