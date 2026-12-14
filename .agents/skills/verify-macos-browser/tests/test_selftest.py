"""Tests for selftest's pure parts: step order and stop-at-first-failure, the why and fix of each failure from canned
command output, and the JSON result. No build, VM or app.
Run: python3 -m unittest discover -s .agents/skills/verify-macos-browser/tests -p 'test_*.py'
"""
import os
import plistlib
import re
import subprocess
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "scripts"))
import selftest  # noqa: E402


def ioreg(*sessions):
    return plistlib.dumps({"IOConsoleUsers": list(sessions)}).decode()


def session(name="virtualmachine", login_done=True, locked=None, on_console=True):
    s = {"kCGSSessionUserNameKey": name, "kCGSessionLoginDoneKey": login_done, "kCGSSessionOnConsoleKey": on_console}
    if locked is not None:
        s["CGSSessionScreenIsLocked"] = locked
    return s


class RunStepsTests(unittest.TestCase):
    def run_steps(self, steps):
        return selftest.run_steps(steps, lambda _: None)

    def test_runs_in_order_and_stops_at_the_first_failure(self):
        ran = []

        def step(name, why=None):
            return name, lambda: ran.append(name) or why

        out = self.run_steps([step("ssh without a prompt"), step("display never sleeps", "display sleeps after 10 min"),
                              step("screen not locked")])
        self.assertEqual(ran, ["ssh without a prompt", "display never sleeps"])
        self.assertEqual([(s["step"], s["ok"]) for s in out], [("ssh without a prompt", True), ("display never sleeps", False)])
        self.assertEqual(out[-1]["why"], "display sleeps after 10 min")
        self.assertIn("Turn display off", out[-1]["fix"])

    def test_all_passing_steps_have_no_why(self):
        out = self.run_steps([("Xcode selected", lambda: None), ("unit tests", lambda: None)])
        self.assertEqual(out, [dict(step="Xcode selected", ok=True), dict(step="unit tests", ok=True)])

    def test_a_check_that_raises_fails_that_step_and_stops(self):
        def boom():
            raise RuntimeError("ioreg over ssh: Connection reset")
        out = self.run_steps([("auto-login session up", boom), ("screen not locked", lambda: self.fail("ran on"))])
        self.assertEqual(out, [dict(step="auto-login session up", ok=False, why="RuntimeError: ioreg over ssh: Connection reset",
                                    fix=selftest.FIX["auto-login session up"])])


class FixTests(unittest.TestCase):
    def test_launch_failures_point_at_their_setup_section(self):
        step = "app launches and shows a window"
        self.assertIn("SKILL.md, Signing", selftest.fix_for(step, "NOT LAUNCHED: no app process after 60 s in vm-1 (AMFI? …)"))
        self.assertIn("section 4", selftest.fix_for(step, "NOT READY: no window after 60 s (keychain dialog in vm-1?)"))
        self.assertIn("unlock", selftest.fix_for(step, "ONBOARDING NOT SKIPPED: no regular tab"))
        self.assertIn("build.log", selftest.fix_for(step, "COPY FAILED: vm-1"))

    def test_a_broken_build_product_gets_its_own_fix(self):
        self.assertIn("assetcatalog_output", selftest.fix_for("build is current", "BROKEN BUILD PRODUCT: Assets.car is 512 bytes"))
        self.assertIn("first error", selftest.fix_for("build is current", "error: cannot find type 'X'"))

    def test_missing_signing_assets_point_at_the_signing_setup(self):
        for why in ('error: No signing certificate "Developer ID Application" found',
                    "error: No profile for team 'HKE973VLUW' matching 'match Direct com.duckduckgo.macos.browser.debug macos' found"):
            self.assertIn("SKILL.md, Signing", selftest.fix_for("build is current", why), why)
        self.assertIn("SKILL.md, Signing", selftest.fix_for("build signed with Developer ID", "x"))

    def test_a_build_whose_packages_miss_debug_names_that_failure(self):
        run = selftest.Run("/tmp/20261119-120000-selftest-abcd")
        run.sh = lambda *a, **k: (2, "DerivedData: /dd (this checkout)\\nPACKAGES NOT DEBUG: AppKitExtensions compiled "
                                     "without DEBUG (x).\\n  Build into a DerivedData only verify.sh uses: remove /dd\\n")
        why = dict(run.host_steps())["build is current"]()
        self.assertTrue(why.startswith("PACKAGES NOT DEBUG"), why)
        self.assertIn("remove the DerivedData", selftest.fix_for("build is current", why))

    def test_every_proof_step_shares_the_proof_fix(self):
        self.assertEqual(selftest.fix_for("prove must_fail.py", "FAIL: …"), selftest.FIX["proof"])

    def test_vm_setup_steps_point_into_vm_setup(self):
        for step, section in (("ssh without a prompt", "section 3"), ("same macOS major as this Mac", "section 1"),
                              ("auto-login session up", "section 2"), ("Accessibility grant over ssh", "Accessibility"),
                              ("Screen Recording grant over ssh", "Screen & System Audio Recording")):
            self.assertIn("VM-SETUP.md", selftest.fix_for(step, "x"), step)
            self.assertIn(section, selftest.fix_for(step, "x"), step)

    def test_every_step_a_target_runs_has_a_fix(self):
        run = selftest.Run("/tmp/20261119-120000-selftest-abcd")
        setup, _, rest = run.vm_steps("vm-1", [], set())
        names = [n for n, _ in run.host_steps() + setup + rest + run.mac_steps([], set())]
        for name in names:
            self.assertTrue(selftest.fix_for(name, "why"), name)
        self.assertEqual(names[:4], ["Xcode selected", "build is current", "build signed with Developer ID", "unit tests"])
        self.assertEqual([n for n, _ in setup][:2], ["ssh without a prompt", "VM free and reserved"])
        self.assertEqual([n for n, _ in rest], ["prove must_fail.py", "prove t3_fixture_page.py", "nothing left running",
                                                "VM lock released at the end"])

    def test_vm_grant_steps_read_both_grants_from_one_ax_grants_over_ssh(self):
        run, calls = selftest.Run("/tmp/20261119-120000-selftest-abcd"), []
        run.ssh = lambda host, script, timeout=120: calls.append((host, script)) or (0, "accessibility=true screen-recording=false\n")
        steps = dict(run.vm_steps("vm-1", [], set())[0])
        self.assertIsNone(steps["Accessibility grant over ssh"]())
        self.assertEqual(steps["Screen Recording grant over ssh"](), "the process that drives has no screen-recording grant")
        self.assertEqual(calls, [("vm-1", "cd ~/verify && ./ax grants")])


class JudgeTests(unittest.TestCase):
    def test_ssh(self):
        self.assertIsNone(selftest.judge_exit(0, ""))
        self.assertEqual(selftest.judge_exit(255, "ssh: Could not resolve hostname no-such-vm: nodename nor servname provided\n"),
                         "ssh: Could not resolve hostname no-such-vm: nodename nor servname provided")
        self.assertEqual(selftest.judge_exit(255, ""), "exit 255")

    def test_same_major(self):
        self.assertIsNone(selftest.judge_same_major("27.2.1", "27.0"))
        self.assertEqual(selftest.judge_same_major("27.2.1", "26.4"), "the VM runs macOS 26.4, this Mac 27.2.1")

    def test_logged_in(self):
        self.assertIsNone(selftest.judge_logged_in(ioreg(session())))
        self.assertIsNotNone(selftest.judge_logged_in(ioreg()))
        self.assertIsNotNone(selftest.judge_logged_in(ioreg(session("loginwindow"))))
        self.assertIsNotNone(selftest.judge_logged_in(ioreg(session(login_done=False))))
        self.assertIsNotNone(selftest.judge_logged_in(ioreg(session(on_console=False))))

    def test_unlocked(self):
        self.assertIsNone(selftest.judge_unlocked(ioreg(session())))
        self.assertIsNone(selftest.judge_unlocked(ioreg(session(locked=False))))
        self.assertEqual(selftest.judge_unlocked(ioreg(session(locked=True))), "the screen is locked (session of virtualmachine)")

    def test_display_sleep(self):
        self.assertIsNone(selftest.judge_display_sleep(" sleep                 0\n displaysleep         0\n"))
        self.assertEqual(selftest.judge_display_sleep(" displaysleep         10\n"), "display sleeps after 10 min")
        self.assertEqual(selftest.judge_display_sleep(" sleep 0\n"), "pmset -g shows no displaysleep")

    def test_screen_saver(self):
        self.assertIsNone(selftest.judge_screen_saver("0\n"))
        self.assertEqual(selftest.judge_screen_saver("1200\n"), "the screen saver starts after 1200 s")
        self.assertEqual(selftest.judge_screen_saver(""),
                         "idleTime isn't set: the screen saver starts after macOS's default delay")

    def test_signing(self):
        developer_id = "Executable=/x\nAuthority=Developer ID Application: Duck Duck Go, Inc. (HKE973VLUW)\nAuthority=Developer ID Certification Authority\n"
        any_mac = plistlib.dumps({"Name": "match Direct com.duckduckgo.macos.browser.debug macos", "ProvisionsAllDevices": True}).decode()
        self.assertIsNone(selftest.judge_signing(developer_id, any_mac))
        development = "Authority=Apple Development: Someone (ABC123)\n"
        self.assertEqual(selftest.judge_signing(development, any_mac),
                         "signed by Apple Development: Someone (ABC123), not Developer ID Application")
        self.assertEqual(selftest.judge_signing("Signature=adhoc\n", any_mac), "signed by (no authority), not Developer ID Application")
        team = plistlib.dumps({"Name": "Mac Team Provisioning Profile: x", "ProvisionedDevices": ["AAA111", "fa22a9"]}).decode()
        self.assertEqual(selftest.judge_signing(developer_id, team),
                         "the profile 'Mac Team Provisioning Profile: x' lists 2 devices: the app runs only on those")

    def test_grants(self):
        both = "accessibility=true screen-recording=true\n"
        self.assertIsNone(selftest.judge_grant(both, "accessibility"))
        self.assertIsNone(selftest.judge_grant(both, "screen-recording"))
        out = "accessibility=true screen-recording=false\n"
        self.assertIsNone(selftest.judge_grant(out, "accessibility"))
        self.assertEqual(selftest.judge_grant(out, "screen-recording"), "the process that drives has no screen-recording grant")
        self.assertEqual(selftest.judge_grant("swiftc: error\n", "accessibility"), "ax grants: swiftc: error")

    def test_proof(self):
        self.assertIsNone(selftest.judge_proof(0, dict(verdict="PASS", report="/r/report.md")))
        self.assertEqual(selftest.judge_proof(2, dict(verdict="INCONCLUSIVE", reason="setup: NOT READY", report="/r/report.md")),
                         "INCONCLUSIVE: setup: NOT READY (report: /r/report.md)")

    def test_left_running(self):
        self.assertIsNone(selftest.judge_left("\n"))
        self.assertEqual(selftest.judge_left("in vm-1: 812 screencapture\n"), "still running: in vm-1: 812 screencapture")


SYSEXT = """3 extension(s)
--- com.apple.system_extension.network_extension
enabled	active	teamID	bundleID (version)	name	[state]
		HKE973VLUW	com.duckduckgo.macos.vpn.network-extension.debug (1.220.0/904.156549208)	DuckDuckGo VPN Network Extension	[terminated waiting to uninstall on reboot]
*	*	HKE973VLUW	com.duckduckgo.macos.vpn.network-extension.debug (1.220.0/904.169489389)	DuckDuckGo VPN Network Extension	[activated enabled]
"""
NC = """Available network connection services in the current set (*=enabled):
* (Disconnected)   60714000-F58B-4E6D-A166-E354AD55D4E4 VPN (com.duckduckgo.macos.vpn.debug) "DuckDuckGo VPN"   [VPN:com.duckduckgo.macos.vpn.debug]
"""


class VPNSetupTests(unittest.TestCase):
    """selftest --vpn: the VM's one-time VPN setup (VM-SETUP.md section 7) read over ssh, then the worked VPN proof."""
    def test_the_extension_must_be_activated_and_enabled(self):
        self.assertIsNone(selftest.judge_vpn_extension(SYSEXT))
        only_old = "\n".join(line for line in SYSEXT.splitlines() if "activated" not in line)
        self.assertEqual(selftest.judge_vpn_extension(only_old), "com.duckduckgo.macos.vpn.network-extension.debug is "
                                                                 "terminated waiting to uninstall on reboot")
        self.assertEqual(selftest.judge_vpn_extension("0 extension(s)\n"),
                         "no com.duckduckgo.macos.vpn.network-extension.debug in systemextensionsctl list")

    def test_the_configuration_must_be_there_and_off(self):
        self.assertIsNone(selftest.judge_vpn_configuration(NC))
        self.assertEqual(selftest.judge_vpn_configuration(NC.replace("Disconnected", "Connected")), "the VPN is on (Connected)")
        self.assertEqual(selftest.judge_vpn_configuration(NC.splitlines()[0]),
                         "no DuckDuckGo VPN configuration in scutil --nc list")

    def test_each_vpn_failure_names_its_fix(self):
        for step in ("VPN system extension activated", "VPN configuration installed and off"):
            self.assertIn("VM-SETUP.md section 7", selftest.fix_for(step, "no x"), step)
        self.assertIn("Turn off VPN", selftest.fix_for("VPN configuration installed and off", "the VPN is on (Connected)"))
        proof = "prove t12_vpn_toggle.py"
        self.assertIn("staging subscription", selftest.fix_for(
            proof, "INCONCLUSIVE: press NavigationBarViewController.vpnButton: exit 2: NOT FOUND (report: /r)"))
        self.assertIn("register the VM with the team (VM-SETUP.md section 7)",
                      selftest.fix_for(proof, "INCONCLUSIVE: setup: PROFILE WITHOUT THIS VM (vm-1)"))
        self.assertIn("features/vpn.md", selftest.fix_for(
            proof, "FAIL: proof: check failed: DuckDuckGo VPN connected, traffic through utun (report: /r)"))

    def test_vpn_checks_come_before_the_build_and_the_vpn_proof_after_the_others(self):
        run = selftest.Run("/tmp/20261119-120000-selftest-abcd", vpn=True)
        setup, _, rest = run.vm_steps("vm-1", [], set())
        names = [n for n, _ in setup]
        grants = names.index("Screen Recording grant over ssh")
        self.assertEqual(names[grants + 1:grants + 4], ["VPN system extension activated",
                                                         "VPN configuration installed and off",
                                                         "app launches and shows a window"])
        self.assertEqual([n for n, _ in rest], ["prove must_fail.py", "prove t3_fixture_page.py",
                                                "prove t12_vpn_toggle.py", "nothing left running",
                                                "VM lock released at the end"])
        for name in names + [n for n, _ in rest]:
            self.assertTrue(selftest.fix_for(name, "why"), name)

    def test_the_vpn_checks_read_over_ssh(self):
        run, calls = selftest.Run("/tmp/20261119-120000-selftest-abcd", vpn=True), []
        run.ssh = lambda host, script, timeout=120: calls.append(script) or (0, SYSEXT if "systemextensionsctl" in script else NC)
        steps = dict(run.vm_steps("vm-1", [], set())[0])
        self.assertIsNone(steps["VPN system extension activated"]())
        self.assertIsNone(steps["VPN configuration installed and off"]())
        self.assertEqual(calls, ["systemextensionsctl list", "scutil --nc list"])

    def test_vpn_needs_a_vm(self):
        bin_ = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "bin", "verify-macos-browser")
        for argv in (["--target", "mac", "--vpn"], ["--vpn", "--bogus"]):
            p = subprocess.run([sys.executable, "-I", bin_, "selftest", *argv], capture_output=True, text=True, timeout=60)
            self.assertEqual(p.returncode, 64, argv)


class LeftRunningTests(unittest.TestCase):
    def test_the_pattern_matches_this_macs_app_and_the_vm_app(self):
        for command in ("/Users/me/dd/Build/Products/Debug/DuckDuckGo - verify-t1.app/Contents/MacOS/DuckDuckGo - verify-t1",
                        "/Applications/DuckDuckGo - verify.app/Contents/MacOS/DuckDuckGo - verify-t1 -AppleLanguages (en)",
                        "/Applications/DuckDuckGo - verify.app/Contents/Library/LoginItems/DuckDuckGo VPN.app/Contents/MacOS/DuckDuckGo VPN"):
            self.assertTrue(re.search(selftest.LEFT_RUNNING, command), command)
        self.assertFalse(re.search(selftest.LEFT_RUNNING, "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"))


class ResultTests(unittest.TestCase):
    def test_ok_lists_every_report(self):
        out = selftest.result([dict(step="unit tests", ok=True)],
                              {"vm-1": dict(steps=[dict(step="prove t3_fixture_page.py", ok=True)], reports=["/a/report.md"]),
                               "vm-2": dict(steps=[dict(step="prove t3_fixture_page.py", ok=True)], reports=["/b/report.md"])},
                              "/sel", 90)
        self.assertTrue(out["ok"])
        self.assertNotIn("failed", out)
        self.assertEqual(out["reports"], ["/a/report.md", "/b/report.md"])
        self.assertEqual(out["minutes"], 1.5)

    def test_a_failed_target_step_is_named_with_its_target(self):
        bad = dict(step="screen not locked", ok=False, why="the screen is locked", fix="unlock it")
        out = selftest.result([dict(step="unit tests", ok=True)],
                              {"vm-1": dict(steps=[dict(step="ssh without a prompt", ok=True)], reports=[]),
                               "vm-2": dict(steps=[dict(step="ssh without a prompt", ok=True), bad], reports=[])}, "/sel", 1)
        self.assertFalse(out["ok"])
        self.assertEqual(out["failed"], dict(target="vm-2", **bad))

    def test_a_failed_host_step_has_no_target(self):
        bad = dict(step="build is current", ok=False, why="error: x", fix="fix it")
        out = selftest.result([dict(step="Xcode selected", ok=True), bad], {}, "/sel", 1)
        self.assertFalse(out["ok"])
        self.assertEqual(out["failed"], dict(target=None, **bad))


if __name__ == "__main__":
    unittest.main()
