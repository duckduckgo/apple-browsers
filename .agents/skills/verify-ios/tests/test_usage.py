"""Tests for the usage pixels verify-ios commands send (lib/verify_ios/usage.py), with no simulator and no network: a
fake device runs real `prove`s, and an injected transport records what would have gone out.
Run: python3 -m unittest discover -s .agents/skills/verify-ios/tests -p 'test_*.py'
"""
import io, json, os, re, subprocess, sys, tempfile, types, unittest, urllib.parse
from unittest import mock

import test_tool   # noqa: F401  (sets the temp state dirs before verify_ios is imported, and holds the fakes)
from test_tool import TMP, FakeDevice, FakePixels, FakeVideo  # noqa: E402
from verify_ios import env, gallery, harness, telemetry as app_telemetry, usage  # noqa: E402

usage.tel()   # puts the shared package on sys.path
from telemetry import Telemetry, schema  # noqa: E402

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(env.SKILL)), "apple-verify-trace", "tests"))
from test_telemetry import assert_anonymous  # noqa: E402

CLI = os.path.join(env.SKILL, "bin", "verify-ios")


class Net:
    """The injected transport: records every pixel URL; answers `status` or raises `error`."""

    def __init__(self, status=200, error=None):
        self.status, self.error, self.urls = status, error, []

    def __call__(self, url, timeout):
        self.urls.append(url)
        if self.error:
            raise self.error
        return self.status

    def sent(self, event=None):
        out = []
        for u in self.urls:
            parsed = urllib.parse.urlsplit(u)
            name = parsed.path.rsplit("/", 1)[-1]
            if event is None or name == f"m_dev_apple_verify_ios_{event}":
                out.append((name, dict(urllib.parse.parse_qsl(parsed.query))))
        return out


def allowlisted(test, name, params):
    """Every param is in the event's allowlist (or common) and its value is exactly what the allowlist keeps."""
    event = name.rsplit("_", 1)[-1]
    spec = {**schema.COMMON, **schema.EVENTS[event]}
    for k, v in params.items():
        test.assertIn(k, spec, f"{name}: {k} is not allowlisted")
        test.assertEqual(spec[k].clean(v), v, f"{name}: {k}={v!r} does not fit its spec")
        test.assertNotRegex(v, r"[/\s]|scenario", f"{name}: {k}={v!r} looks like a path, a name or text")


class UsageTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(dir=TMP)
        self.net = Net()
        self.t = Telemetry("ios", home=self.home, transport=self.net, environ={"VERIFY_IOS_TELEMETRY": "test"},
                           stderr=io.StringIO())
        usage.use(self.t)
        usage.PROVED = False
        self.fp = "build-1"
        self.fake = FakeDevice()
        self.saved = (harness.Device, harness.fixture, harness.Pixels, harness.WideEvents, harness.fixture_release,
                      harness.Video, gallery.compose, usage.build_fingerprint, usage.REAPED)
        FakeVideo.fail_start, FakeVideo.stop_problem, FakeVideo.made = False, None, []
        harness.Video = FakeVideo
        harness.Device = lambda device: self.fake
        harness.Device.check_build_current = staticmethod(lambda: {})
        harness.fixture = lambda stop=False, user=None: dict(url="http://127.0.0.1:1/index.html?token=")
        harness.fixture_release = lambda user: {}
        harness.Pixels = FakePixels
        harness.WideEvents = lambda container: app_telemetry.WideEvents(container)
        gallery.compose = lambda jobs: [open(j["out"], "w").close() for j in jobs] and {} or {}
        usage.build_fingerprint = lambda: self.fp
        self.dir = tempfile.mkdtemp(dir=TMP)
        self.proof = os.path.join(self.dir, "scenario.py")

    def tearDown(self):
        for name, params in self.net.sent():   # every pixel any test made a real command send
            assert_anonymous(self, name, params, os.environ)
        (harness.Device, harness.fixture, harness.Pixels, harness.WideEvents, harness.fixture_release, harness.Video,
         gallery.compose, usage.build_fingerprint, usage.REAPED) = self.saved
        usage.use(None)

    def write(self, body, devices='["iphone", "ipad"]'):
        with open(self.proof, "w") as f:
            f.write(f'"""The thing works."""\nDEVICES = {devices}\nLIVE = []\n\n\ndef run(ios):\n{body}')

    def prove(self, body=None, devices='["iphone", "ipad"]'):
        if body is not None:
            self.write(body, devices)
        return harness.prove(self.proof, evidence_dir=tempfile.mkdtemp(dir=TMP), video=False)

    def close(self):
        self.net.urls.clear()
        self.t.close(env.ROOT, "scenario")
        [(_, flow)] = self.net.sent("flow")
        return flow

    # attempts

    def test_a_prove_sends_one_allowlisted_attempt_per_device_and_writes_run_json(self):
        code, out = self.prove('    ios.check("the thing", True)\n')
        self.assertEqual(code, 0, out)
        sent = self.net.sent()
        self.assertEqual([(n, p["device"]) for n, p in sent],
                         [("m_dev_apple_verify_ios_attempt", "iphone"), ("m_dev_apple_verify_ios_attempt", "ipad")])
        for name, params in sent:
            allowlisted(self, name, params)
            self.assertEqual((params["outcome"], params["transition"], params["test"], "attempt_n" in params),
                             ("pass", "first", "1", False))
            self.assertIn("total_s", params)
            self.assertIn("drive_s", params, "stage seconds come from the device run's trace")
        for dev in ("iphone", "ipad"):
            with open(os.path.join(out["evidence"], dev, usage.RUN_FILE)) as f:
                run = json.load(f)
            self.assertEqual((run["device"], run["outcome"], run["attempt_n"]), (dev, "pass", 1))
            self.assertTrue(os.path.exists(os.path.join(out["evidence"], dev, "result.json")))

    def test_fail_kinds(self):
        for body, kind in (('    ios.check("the thing", False)\n', "check_other"),
                           ('    ios.expect_pixel("m_some_pixel", timeout=0)\n', "check_pixel"),
                           ('    ios.expect_visible("id=gone", timeout=0)\n', "check_visible"),
                           ('    ios.tap("id=gone")\n', "element_missing"),
                           ('    pass\n', "no_checks")):
            with self.subTest(kind):
                self.fake.absent = {"id=gone"}
                self.fake.tap = lambda loc: (_ for _ in ()).throw(env.Failed("no", runner={"code": "NOT_FOUND"}))
                self.net.urls.clear()
                code, _ = self.prove(body, '["iphone"]')
                [(_, p)] = self.net.sent("attempt")
                self.assertEqual((code, p["outcome"], p.get("fail_kind")), (1, "fail", kind))

    def test_a_stale_build_is_an_error_and_a_stale_refused_build(self):
        def stale():
            raise env.Failed("stale build: the app source changed since it was built", stale=["app"])
        harness.Device.check_build_current = staticmethod(stale)
        code, _ = self.prove('    ios.check("the thing", True)\n', '["iphone"]')
        self.assertEqual(code, 2)
        [(_, build)] = self.net.sent("build")
        self.assertEqual((build["kind"], build["outcome"]), ("app", "stale_refused"))
        [(_, attempt)] = self.net.sent("attempt")
        self.assertEqual((attempt["outcome"], attempt["error_category"]), ("error", "stale_build"))

    def test_error_categories_come_from_the_failed_span(self):
        span = lambda layer, name, error="Failed: x": dict(layer=layer, name=name, end_attrs=dict(error=error))  # noqa
        proof = dict(status="error", stop=dict(phase="proof", error="RuntimeError"))
        self.assertEqual(usage.error_category(proof, [span("runner", "wait")]), "proof_code",
                         "a failed poll is not the cause: the proof's own code raised")
        self.assertEqual(usage.error_category(proof, [span("runner", "tap", "RuntimeError: runner unreachable")]),
                         "runner")
        r = dict(status="error", stop=dict(phase="setup", error="SetupFailed"))
        self.assertEqual(usage.error_category(r, [span("device", "launch"), span("device", "boot")]), "sim_boot")
        self.assertEqual(usage.error_category(r, [span("device", "launch"), span("driver", "runner start")]), "runner")
        self.assertEqual(usage.error_category(r, [span("device", "launch"), span("runner", "wait")]), "launch")
        self.assertEqual(usage.error_category(r, [span("harness", "pixel stream start")]), "telemetry_capture")
        self.assertEqual(usage.error_category(r, []), "other")
        self.assertEqual(usage.run_params(dict(device="iphone", status="error", stop=dict(phase="proof",
                                                                                          error="Unsupported")))
                         ["outcome"], "unsupported")
        self.assertNotIn("error_category", usage.run_params(dict(device="iphone", status="error",
                                                                stop=dict(phase="proof", error="Unsupported"))),
                         "Unsupported is a gap in the tool, not infra trouble")

    # flows

    def test_a_proof_edit_after_a_fail_then_a_pass_is_verified_after_proof_fixes(self):
        self.prove('    ios.check("the thing", False)\n', '["iphone"]')
        self.prove('    ios.check("the thing", True)\n', '["iphone"]')
        [(_, p)] = self.net.sent("attempt")[-1:]
        self.assertEqual(p["transition"], "proof_edit")
        flow = self.close()
        allowlisted(self, "m_dev_apple_verify_ios_flow", flow)
        self.assertEqual((flow["end_state"], flow["attempts"], flow["proof_edits"], flow["devices"], flow["test"]),
                         ("verified_after_proof_fixes", "2", "1", "iphone", "1"))

    def test_an_app_change_after_a_fail_is_verified_after_app_fix(self):
        self.write('    import os\n    ios.check("the thing", os.environ.get("FIXED") == "1")\n', '["iphone"]')
        self.prove()
        self.fp = "build-2"
        with mock.patch.dict(os.environ, FIXED="1"):
            self.prove()
        flow = self.close()
        self.assertEqual((flow["end_state"], flow["app_rebuilds"], flow["proof_edits"]), ("verified_after_app_fix", "1", "0"))

    def test_a_stale_refusal_between_attempts_is_not_a_fix(self):
        self.prove('    ios.check("the thing", False)\n', '["iphone"]')
        self.fp = None   # the app source changed: prove refuses the stale build

        def stale():
            raise env.Failed("stale build", stale=["app"])
        harness.Device.check_build_current = staticmethod(stale)
        self.prove()
        harness.Device.check_build_current = staticmethod(lambda: {})
        self.fp = "build-1"   # the source changed back (or the rebuild made the same binary); the proof was wrong
        self.prove('    ios.check("the thing", True)\n', '["iphone"]')
        flow = self.close()
        self.assertEqual((flow["end_state"], flow["infra_errors"], flow["plain_retries"], flow["app_rebuilds"]),
                         ("verified_after_proof_fixes", "1", "0", "0"))

    def test_passing_again_is_still_verified_first_try(self):
        self.prove('    ios.check("the thing", True)\n', '["iphone"]')
        self.fp = "build-2"
        self.prove()
        self.assertEqual(self.close()["end_state"], "verified_first_try")

    def test_explore_check_and_new_proof_count_toward_the_flow(self):
        root = harness.EVIDENCE
        path = harness.new_proof("scenario", root)
        self.assertEqual(usage.proof_name(path), "scenario")
        usage.finished(types.SimpleNamespace(cmd="new-proof", name="scenario"), 0, {}, 2)
        usage.finished(types.SimpleNamespace(cmd="check", proofs=[path]), 0, {}, 1)
        for cmd in ("snapshot", "tap", "find"):
            usage.finished(types.SimpleNamespace(cmd=cmd), 0, {}, 1)
        self.assertEqual(self.net.urls, [], "commands in a flow send nothing until it closes")
        flow = self.close()
        self.assertEqual((flow["checks"], flow["explores"], flow["attempts"], flow["end_state"], flow["active_s"]),
                         ("1", "3", "0", "abandoned", "6"))

    def test_base_run_is_not_an_attempt_and_head_records_the_bug_reproduced(self):
        self.write('    ios.check("the thing", True)\n', '["iphone"]')
        base = dict(device="iphone", status="fail", checks=[dict(ok=False, kind="check_web_text")], evidence=None)
        head = dict(device="iphone", status="pass", checks=[dict(ok=True)], evidence=None)
        usage.proved(self.proof, None, [base], 10, video=False, base="base")
        self.assertEqual(self.t.flows.open_flows(), {}, "the base run is not this proof's attempt")
        usage.proved(self.proof, None, [head], 20, video=False, base="head", base_reproduced=True,
                     comparisons={"iphone": "AS EXPECTED"})
        sent = [p for _, p in self.net.sent("attempt")]
        self.assertEqual([(p["base"], p["outcome"], p.get("fail_kind"), p.get("comparison")) for p in sent],
                         [("base", "fail", "check_web_text", None), ("head", "pass", None, "as_expected")])
        flow = self.close()
        self.assertEqual((flow["base_reproduced"], flow["end_state"]), ("1", "verified_first_try"))

    def test_idle_flows_are_closed_by_the_next_command(self):
        self.prove('    ios.check("the thing", True)\n', '["iphone"]')
        self.net.urls.clear()
        self.t.flows.now = lambda: 10 ** 10
        usage.start("snapshot")
        [(_, flow)] = self.net.sent("flow")
        self.assertEqual((flow["reason"], flow["end_state"]), ("idle", "verified_first_try"))

    # commands

    def test_build_setup_and_selftest_pixels(self):
        args = types.SimpleNamespace(cmd="build", app_only=False, runner_only=True)
        usage.finished(args, 0, {"upToDate": ["runner"]}, 125.4, dict(other_builds=2))
        usage.finished(types.SimpleNamespace(cmd="setup"), 1, {}, 30)
        steps = [dict(step="iphone simulator ready", ok=True), dict(step="tool tests", ok=False)]
        usage.finished(types.SimpleNamespace(cmd="selftest"), 1, dict(steps=steps), 300)
        usage.finished(types.SimpleNamespace(cmd="build"), env.EXIT_BUSY, {}, 0)   # refused: nothing to say
        got = [(n.rsplit("_", 1)[-1], {k: p[k] for k in p if k in ("kind", "outcome", "seconds", "cached",
                                                                    "other_builds", "failed_step")})
               for n, p in self.net.sent()]
        self.assertEqual(got, [("build", dict(kind="runner", outcome="success", seconds="120", cached="1", other_builds="2")),
                               ("setup", dict(kind="setup", outcome="failure", seconds="30", failed_step="sim_boot")),
                               ("setup", dict(kind="selftest", outcome="failure", seconds="300", failed_step="tests"))])
        for name, params in self.net.sent():
            allowlisted(self, name, params)

    def test_build_does_no_extra_work_for_telemetry(self):
        args = types.SimpleNamespace(cmd="build", app_only=False, runner_only=False)
        with mock.patch("subprocess.run") as run:
            run.return_value = types.SimpleNamespace(stdout="1 2\n")
            self.assertEqual(usage.before(args), dict(other_builds=2))
            usage.tel().set_enabled(False)
            self.assertEqual(usage.before(args), {})
        self.assertEqual([c.args[0][0] for c in run.call_args_list], ["pgrep"])   # no build check, no git

    def test_a_prove_that_runs_no_device_sends_refused(self):
        for code, out, reason in ((2, dict(preflight=["x"]), "preflight"), (env.EXIT_BUSY, {}, "busy"),
                                  (130, {}, "cancelled"), (2, dict(code="BUILD_NOT_CURRENT"), "stale_build")):
            with self.subTest(reason):
                self.net.urls.clear()
                usage.PROVED = False
                usage.finished(types.SimpleNamespace(cmd="prove", base=None), code, out, 1)
                [(_, p)] = self.net.sent("refused")
                self.assertEqual((p["reason"], p["base"]), (reason, "none"))
        self.net.urls.clear()
        self.prove('    ios.check("the thing", True)\n', '["iphone"]')
        usage.finished(types.SimpleNamespace(cmd="prove", base=None), 0, {}, 1)
        self.assertEqual(self.net.sent("refused"), [], "a prove that ran sent its attempts instead")

    def test_matrix_targets_send_their_own_device_and_runtime_and_skipped_runs_send_nothing(self):
        results = [dict(device="iphone-ios18", status="pass", runtime=18, checks=[], problems=[], evidence=None),
                   dict(device="iphone-duo", status="skipped", checks=[], problems=[], evidence=None)]
        usage.proved(os.path.join(TMP, "p.py"), None, results, 10)
        [(_, p)] = self.net.sent("attempt")
        self.assertEqual((p["device"], p["runtime"]), ("iphone-ios18", "18"))

    def test_selftest_marks_everything_it_runs_as_a_test(self):
        with mock.patch.dict(os.environ, {"VERIFY_IOS_TELEMETRY": ""}):
            usage.start("selftest")
            self.assertEqual(os.environ["VERIFY_IOS_TELEMETRY"], "test", "its setup, build and prove inherit it")
        with mock.patch.dict(os.environ, {"VERIFY_IOS_TELEMETRY": "0"}):
            usage.start("selftest")
            self.assertEqual(os.environ["VERIFY_IOS_TELEMETRY"], "0", "opting out still wins")

    # never in the way

    def test_telemetry_errors_never_change_a_prove(self):
        for broken in (Net(error=OSError("no route")), Net(status=500)):
            with self.subTest(broken):
                self.t.sender.transport = broken
                self.assertEqual(self.prove('    ios.check("the thing", False)\n', '["iphone"]')[0], 1)
        with mock.patch.object(self.t, "attempt", side_effect=RuntimeError("boom")), \
                mock.patch.object(usage.vtrace, "summarize", side_effect=ValueError("torn")):
            self.assertEqual(self.prove('    ios.check("the thing", True)\n', '["iphone"]')[0], 0)
        usage.use(types.SimpleNamespace())   # no methods at all
        self.assertIsNone(usage.finished(types.SimpleNamespace(cmd="setup"), 0, {}, 1))
        self.assertIsNone(usage.start("snapshot"))
        self.assertEqual(self.prove('    ios.check("the thing", True)\n', '["iphone"]')[0], 0)

    def test_a_broken_state_dir_does_not_change_the_cli_exit_code(self):
        proof = os.path.join(self.dir, "ok.py")
        with open(proof, "w") as f:
            f.write('"""Fine."""\n\n\ndef run(ios):\n    ios.check("x", True)\n')
        home = tempfile.mkdtemp(dir=TMP)
        open(os.path.join(home, "telemetry"), "w").close()   # a file where the telemetry dir should be
        codes = []
        for setting in ("0", "test"):
            p = subprocess.run([sys.executable, CLI, "--json", "check", proof], capture_output=True, text=True,
                               env={**os.environ, "VERIFY_IOS_TELEMETRY": setting, "VERIFY_IOS_HOME": home}, timeout=60)
            codes.append((p.returncode, json.loads(p.stdout)["ok"]))
        self.assertEqual(codes, [(0, True), (0, True)])

    def test_opt_out_sends_nothing(self):
        for off in ({"VERIFY_IOS_TELEMETRY": "0"}, None):
            with self.subTest(off):
                self.t = Telemetry("ios", home=tempfile.mkdtemp(dir=TMP), transport=self.net, environ=off or {},
                                   stderr=io.StringIO())
                if off is None:
                    self.t.set_enabled(False)
                usage.use(self.t)
                self.prove('    ios.check("the thing", False)\n', '["iphone"]')
                usage.finished(types.SimpleNamespace(cmd="setup"), 0, {}, 1)
                usage.start("tap")
                self.assertEqual(self.net.urls, [])
                self.assertEqual(self.t.flows.open_flows(), {}, "not even recorded locally")


if __name__ == "__main__":
    unittest.main()
