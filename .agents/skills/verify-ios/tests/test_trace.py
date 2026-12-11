"""Tests for the run trace (.agents/apple-verify-trace/vtrace.py) and how verify-ios writes it, with no simulator:
every start has an end on pass, fail and Ctrl-C; summarize's stage seconds and unlogged time; the gap counters; the
run registry. Run: python3 -m unittest discover -s .agents/skills/verify-ios/tests -p 'test_*.py'
"""
import json, os, signal, subprocess, sys, tempfile, textwrap, time, unittest
from unittest import mock

import test_tool   # noqa: F401  (sets the temp state dirs before verify_ios is imported, and holds the fakes)
from test_tool import TMP  # noqa: E402  (HarnessTests itself is not imported, or it would run twice)
from verify_ios import driver, env, harness, steps  # noqa: E402
from verify_ios.vt import PATH as VTRACE_PATH, vtrace  # noqa: E402


def well_formed(path):
    """(starts without an end, ends without a start) for a trace file."""
    lines = vtrace.read(path)
    starts = {ln["id"] for ln in lines if ln["ev"] == "start"}
    ends = {ln["id"] for ln in lines if ln["ev"] == "end"}
    return starts - ends, ends - starts


def trace_file():
    return os.path.join(tempfile.mkdtemp(dir=TMP), "trace.jsonl")


class WriterTests(unittest.TestCase):
    def test_spans_end_on_return_exception_and_ctrl_c(self):
        for error in (None, ValueError("boom"), KeyboardInterrupt()):
            path = trace_file()
            try:
                with vtrace.activate(path, name="run"):
                    with vtrace.span("step", "outer"):
                        with vtrace.span("process", "inner"):
                            if error:
                                raise error
            except (ValueError, KeyboardInterrupt):
                pass
            self.assertEqual(well_formed(path), (set(), set()), f"after {error!r}")
            ends = [ln for ln in vtrace.read(path) if ln["ev"] == "end"]
            self.assertEqual(all(e["ok"] for e in ends), error is None)
            if error:
                self.assertIn(type(error).__name__, ends[0]["attrs"]["error"])

    def test_a_real_sigint_still_ends_every_span(self):
        path = trace_file()
        child = subprocess.Popen([sys.executable, "-c", textwrap.dedent(f"""
            import importlib.util, signal, sys, time
            signal.signal(signal.SIGINT, signal.default_int_handler)   # a parent that ignores SIGINT passes that on
            spec = importlib.util.spec_from_file_location("vtrace", {VTRACE_PATH!r})
            vtrace = importlib.util.module_from_spec(spec); spec.loader.exec_module(vtrace)
            try:
                with vtrace.activate({path!r}):
                    with vtrace.span("step", "waiting"):
                        print("in", flush=True); time.sleep(30)
            except KeyboardInterrupt:
                print("interrupted", flush=True)
            """)], stdout=subprocess.PIPE, text=True)
        try:
            self.assertEqual(child.stdout.readline().strip(), "in")
            child.send_signal(signal.SIGINT)
            self.assertEqual(child.stdout.readline().strip(), "interrupted")
        finally:
            child.kill()
            child.wait()
        self.assertEqual(well_formed(path), (set(), set()))

    def test_close_ends_spans_left_open(self):
        path = trace_file()
        tr = vtrace.Trace(path)
        tr.start("harness", "run")
        tr.start("step", "never ended")
        tr.close()
        self.assertEqual(well_formed(path), (set(), set()))
        self.assertTrue(all(ln["attrs"].get("abandoned") for ln in vtrace.read(path) if ln["ev"] == "end"))

    def test_parents_resolve_across_a_subprocess(self):
        path = trace_file()
        with vtrace.activate(path):
            with vtrace.span("harness", "parent") as _:
                parent = vtrace.current().stack[-1][0]
                subprocess.run([sys.executable, "-c", textwrap.dedent(f"""
                    import importlib.util
                    spec = importlib.util.spec_from_file_location("vtrace", {VTRACE_PATH!r})
                    vtrace = importlib.util.module_from_spec(spec); spec.loader.exec_module(vtrace)
                    tr = vtrace.Trace.from_env()
                    with tr.span("process", "child"):
                        pass
                    tr.close()
                    """)], env={**os.environ, **vtrace.child_env()}, check=True)
        spans = vtrace.spans(vtrace.read(path))
        child = next(s for s in spans.values() if s["name"] == "child")
        self.assertEqual(child["parent"], parent)
        self.assertEqual(well_formed(path), (set(), set()))

    def test_torn_last_line_is_skipped(self):
        path = trace_file()
        with vtrace.activate(path):
            pass
        with open(path, "a") as f:
            f.write('{"v":1,"ev":"start","id":"x.1"')
        self.assertEqual(len(vtrace.read(path)), 2)

    def test_long_strings_are_capped(self):
        path = trace_file()
        with vtrace.activate(path, big="x" * 5000):
            pass
        self.assertLessEqual(len(vtrace.read(path)[0]["attrs"]["big"]), vtrace.CAP + 1)

    def test_a_trace_that_cant_be_opened_records_nothing_and_never_raises(self):
        d = tempfile.mkdtemp()
        os.mkdir(os.path.join(d, "trace.jsonl"))   # a stale directory where the file goes
        with vtrace.activate(os.path.join(d, "trace.jsonl"), "harness", "run") as out:
            with vtrace.span("harness", "setup"):
                out["status"] = "pass"
        self.assertEqual(out["status"], "pass")

    def test_no_trace_means_no_op(self):
        self.assertIsNone(vtrace.current())
        with vtrace.span("step", "nothing") as out:
            out["x"] = 1
        vtrace.count("raw_action")
        self.assertEqual(steps.dismiss_address_bar.__name__, "dismiss_address_bar")

    def test_run_command_is_a_process_span(self):
        path = trace_file()
        with vtrace.activate(path):
            env.run(["git", "--version"])
            env.run([sys.executable, "-c", "import sys; sys.stderr.write('nope'); sys.exit(3)"])
        spans = [s for s in vtrace.spans(vtrace.read(path)).values() if s["layer"] == "process"]
        self.assertEqual([s["name"] for s in spans], ["git --version", os.path.basename(sys.executable)])
        self.assertEqual(spans[0]["attrs"]["cmd"], ["git", "--version"])
        self.assertEqual((spans[1]["ok"], spans[1]["end_attrs"]["exit"], spans[1]["end_attrs"]["stderr_tail"]), (False, 3, "nope"))


def write_fixture(lines):
    path = trace_file()
    with open(path, "w") as f:
        for ln in lines:
            f.write(json.dumps({"v": 1, **ln}) + "\n")
    return path


def S(i, parent, t, name, layer="harness", **attrs):
    return dict(ev="start", id=f"f.{i}", parent=f"f.{parent}" if parent else None, t=t, layer=layer, name=name, attrs=attrs)


def E(i, t, ok=True, **attrs):
    return dict(ev="end", id=f"f.{i}", t=t, ok=ok, attrs=attrs)


def C(name, t, parent=1):
    return dict(ev="count", id=f"c.{t}", parent=f"f.{parent}", t=t, name=name, attrs={})


# A device run of 100 s: the numbers summarize must give are worked out in the test.
FIXTURE = [
    S(1, None, 1000, "device run"),
    S(2, 1, 1000, "setup", stage="setup"),
    S(3, 2, 1002, "launch", "device", stage="launch"),
    S(4, 3, 1003, "boot", "device", stage="boot"), E(4, 1008),
    S(5, 3, 1008, "install", "device", stage="install"), E(5, 1010),
    S(6, 3, 1010, "runner start", "driver"), E(6, 1015),
    E(3, 1018), E(2, 1020),
    # 1020-1022: nothing recorded (unlogged)
    S(7, 1, 1022, "run", "proof", stage="drive"),
    S(8, 7, 1023, "fresh_start", "step", map="shared-steps"), C("step_call", 1023, 7),
    S(9, 8, 1024, "launch", "device", stage="launch"),
    S(10, 9, 1025, "install", "device", stage="install"), E(10, 1027),
    E(9, 1034), E(8, 1040),
    C("raw_action", 1050, 7), C("raw_action", 1051, 7), C("unverified", 1052, 7), C("ambiguous", 1053, 7),
    S(11, 7, 1060, "simctl spawn", "process"), E(11, 1062),
    E(7, 1080),
    S(12, 1, 1080, "verdict", stage="drive"), E(12, 1081),
    S(13, 1, 1081, "evidence", stage="evidence"), E(13, 1090),
    S(14, 1, 1090, "cleanup", stage="cleanup"), E(14, 1099),
    E(1, 1100, status="pass"),
]


class SummarizeTests(unittest.TestCase):
    def test_stage_seconds_and_unlogged(self):
        s = vtrace.summarize(write_fixture(FIXTURE))
        self.assertEqual(s["total_secs"], 100.0)
        # setup: 20 s minus the 16 s launch inside it. launch: the first launch's own 4 s plus the runner start (no
        # stage of its own, so its 5 s count toward launch), and the second launch's own 8 s.
        expected = dict(setup_secs=4.0, boot_secs=5.0, install_secs=4.0, launch_secs=17.0,
                        # the proof's own 58 - 17 s, fresh_start's own 17 - 10 s, the verdict's 1 s
                        drive_secs=49.0, evidence_secs=9.0, cleanup_secs=9.0, other_secs=0.0,
                        unlogged_secs=3.0)   # 1020-1022 and 1099-1100
        self.assertEqual({k: s[k] for k in expected}, expected)
        self.assertAlmostEqual(sum(s[k] for k in expected), s["total_secs"])
        self.assertEqual((s["complete"], s["open_spans"], s["status"]), (True, 0, "pass"))

    def test_counters_and_maps(self):
        s = vtrace.summarize(write_fixture(FIXTURE))
        self.assertEqual({k: s[k] for k in vtrace.COUNTERS},
                         dict(element_not_found=0, ambiguous=1, no_change=0, unsupported=0, unverified=1, raw_action=2,
                              step_call=1))
        self.assertEqual((s["maps"], s["steps_without_map"], s["slow_processes"]), (["shared-steps"], 0, 0))

    def test_an_open_span_is_cut_at_the_last_line_and_reported(self):
        lines = [ln for ln in FIXTURE if not (ln["ev"] == "end" and ln["id"] in ("f.1", "f.14"))]
        s = vtrace.summarize(write_fixture(lines))
        self.assertEqual((s["complete"], s["open_spans"]), (False, 2))
        self.assertEqual(s["total_secs"], 90.0)   # to the last timestamp written, 1090

    def test_a_slow_process_is_counted(self):
        lines = FIXTURE[:-1] + [S(20, 1, 1000, "simctl bootstatus", "process"), E(20, 1070), FIXTURE[-1]]
        self.assertEqual(vtrace.summarize(write_fixture(lines))["slow_processes"], 1)


class HarnessTraceTests(unittest.TestCase):
    _h = test_tool.HarnessTests   # its fakes, not its tests
    setUp, tearDown, fake_compose, run_proof = _h.setUp, _h.tearDown, _h.fake_compose, _h.run_proof

    def trace(self, r):
        path = os.path.join(r["evidence"], harness.TRACE)
        self.assertTrue(os.path.isfile(path))
        return path

    def test_pass_fail_and_cancel_leave_a_complete_trace(self):
        def cancel(ios):
            raise harness._Stop("SIGINT")
        for status, run in (("pass", lambda ios: ios.check("ok", True)), ("fail", lambda ios: ios.check("broken", False)),
                            ("cancelled", cancel), ("error", lambda ios: 1 / 0)):
            r = self.run_proof(run)
            self.assertEqual(r["status"], status, r)
            path = self.trace(r)
            self.assertEqual(well_formed(path), (set(), set()), status)
            s = vtrace.summarize(path)
            self.assertEqual((s["complete"], s["status"]), (True, status))
            names = [ln["name"] for ln in vtrace.read(path) if ln["ev"] == "start"]
            for phase in ("device run", "setup", "run", "evidence", "cleanup"):
                self.assertIn(phase, names, status)
            self.assertIsNone(vtrace.current(), "the trace is closed after the run")

    def test_cancel_marks_the_interrupted_span(self):
        r = self.run_proof(lambda ios: (_ for _ in ()).throw(harness._Stop("SIGINT")))
        run = next(s for s in vtrace.spans(vtrace.read(self.trace(r))).values() if s["name"] == "run")
        self.assertFalse(run["ok"])
        self.assertIn("_Stop", run["end_attrs"]["error"])

    def test_gap_counters(self):
        def tap(locator):
            if locator.startswith("web:"):
                raise env.Unsupported("web:* locators are read-only")
            return dict(after=dict(changed=False))

        def run(ios):
            steps.dismiss_address_bar(ios)   # a step call; its tap is no raw action, but changed nothing
            ios.tap("id=x")                  # raw action that changed nothing
            try:
                ios.wait("id=gone")          # raw action; the element never shows
            except env.Failed:
                pass
            try:
                ios.tap("web:css=a")         # raw action; Unsupported
            except env.Unsupported:
                pass
            ios.exists("id=gone")            # a read: neither a raw action nor a gap
            ios.expect_visible("id=y")       # an assertion: its wait is no raw action
            ios.unverified("the animation", "not observable")
            ios.check("ok", True)
        self.fake.tap = tap
        self.fake.absent = {"id=gone"}
        r = self.run_proof(run)
        self.assertEqual(r["status"], "pass", r)
        s = vtrace.summarize(self.trace(r))
        self.assertEqual({k: s[k] for k in vtrace.COUNTERS},
                         dict(element_not_found=1, ambiguous=0, no_change=2, unsupported=1, unverified=1, raw_action=3,
                              step_call=1))
        self.assertEqual(s["maps"], ["shared-steps"])

    def test_a_missing_element_that_fails_the_proof_counts_once(self):
        self.fake.absent = {"id=gone"}
        r = self.run_proof(lambda ios: ios.wait("id=gone"))
        self.assertEqual(r["status"], "fail", r)
        self.assertEqual(vtrace.summarize(self.trace(r))["element_not_found"], 1)

    def test_registry_moves_to_done_on_pass_and_cancel(self):
        runs = vtrace.runs_dir()
        for body, status in (('    ios.check("ok", True)\n', "pass"), ('    raise KeyboardInterrupt\n', None)):
            proof = os.path.join(tempfile.mkdtemp(dir=TMP), "scenario.py")
            with open(proof, "w") as f:
                f.write(f'"""The thing works."""\nDEVICES = ["iphone"]\n\ndef run(ios):\n{body}')
            seen = {}
            real = harness._run_device

            def spy(*a, **kw):
                seen["active"] = os.listdir(os.path.join(runs, "active"))
                return real(*a, **kw)
            with mock.patch.object(harness, "_run_device", spy):
                try:
                    code, out = harness.prove(proof, evidence_dir=tempfile.mkdtemp(dir=TMP))
                except KeyboardInterrupt:   # no signal handler turned it into _Stop: it escapes the run
                    out = None
            self.assertEqual(len(seen["active"]), 1)
            entry = seen["active"][0]
            self.assertFalse(os.path.exists(os.path.join(runs, "active", entry)), "still active after the run ended")
            with open(os.path.join(runs, "done", entry)) as f:
                done = json.load(f)
            self.assertEqual(done["skill"], "verify-ios")
            self.assertTrue(done["traces"]["iphone"].endswith("/iphone/trace.jsonl"))
            if status:
                self.assertEqual(done["status"], status)
                self.assertTrue(os.path.isfile(done["traces"]["iphone"]))


class DriverTraceTests(unittest.TestCase):
    def test_runner_calls_are_spans_and_ambiguous_is_counted(self):
        r = driver.XCUITestRunner("-", 1, "t")
        path = trace_file()
        replies = [{"ok": True, "ms": 12}, {"ok": False, "code": "AMBIGUOUS", "message": "2 matches"}]
        with mock.patch.object(r, "_post", side_effect=lambda body, timeout: replies.pop(0)):
            with vtrace.activate(path):
                r.tap({"id": "a"})
                with self.assertRaises(env.Failed):
                    r.tap({"label": "b"})
        spans = [s for s in vtrace.spans(vtrace.read(path)).values() if s["layer"] == "runner"]
        self.assertEqual([(s["name"], s["ok"]) for s in spans], [("tap", True), ("tap", False)])
        self.assertEqual(spans[0]["attrs"]["sel"], {"id": "a"})
        self.assertEqual(spans[0]["end_attrs"]["ms"], 12)
        self.assertEqual(vtrace.summarize(path)["ambiguous"], 1)


class FeatureMapLinkTests(unittest.TestCase):
    def test_steps_link_to_their_feature_map(self):
        maps = steps._feature_maps()
        self.assertEqual(maps["fresh_start"], "shared-steps")
        self.assertEqual(maps["open_duckai_new_chat"], "duck-ai-tab")
        self.assertEqual(maps["read_duckai_answer"], "duck-ai-tab", "the map that documents it as a call wins")
        self.assertEqual(maps["open_contextual_chat"], "duck-ai-contextual")
        self.assertEqual(maps["recover_with_code"], "sync")
        known = {os.path.splitext(f)[0] for f in os.listdir(os.path.join(env.SKILL, "features"))}
        self.assertLessEqual(set(maps.values()), known)

    def test_every_step_is_wrapped_and_ids_is_not(self):
        self.assertTrue(hasattr(steps.fresh_start, "__wrapped__"))
        self.assertFalse(hasattr(steps.ids, "__wrapped__"))
        self.assertFalse(hasattr(steps.serve, "__wrapped__"), "serve takes no ios: setup, not a user action")


if __name__ == "__main__":
    unittest.main()
