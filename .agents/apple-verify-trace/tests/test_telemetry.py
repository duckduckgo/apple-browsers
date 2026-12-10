"""Tests for the verify skills' usage telemetry. No network: every sender gets an injected transport.
Run: python3 -m unittest discover -s .agents/apple-verify-trace/tests -p 'test_*.py'
"""
import glob, io, json, os, re, shutil, subprocess, sys, tempfile, unittest, urllib.parse
from unittest import mock

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

from telemetry import Telemetry, flows, identity, schema, sender, store, tokens  # noqa: E402

FREE_TEXT = ["/Users/someone/code/app", "Pete's MacBook", "feature/secret-branch", "tap 'Settings' failed",
             "https://example.com/?q=1", "x" * 300, "pass ", "PASS", "iphone,../etc", "m3 pro", "1e3", "12abc",
             "0123456789abcdeg", "0123456789ABCDEF", ""]


class Clock:
    def __init__(self, t=1_765_000_000.0):
        self.t = t

    def __call__(self):
        return self.t


class Transport:
    """Records URLs; returns `status`, or raises `error`."""

    def __init__(self, status=200, error=None):
        self.status, self.error, self.urls = status, error, []

    def __call__(self, url, timeout):
        self.urls.append(url)
        self.timeout = timeout
        if self.error:
            raise self.error
        return self.status

    def sent(self):
        out = []
        for u in self.urls:
            p = urllib.parse.urlsplit(u)
            out.append((p.path.rsplit("/", 1)[-1], dict(urllib.parse.parse_qsl(p.query))))
        return out


class Base(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="verify-telemetry-test-")
        self.addCleanup(shutil.rmtree, self.home, True)
        self.dir = os.path.join(self.home, "telemetry")
        self.clock = Clock()
        self.net = Transport()
        self.err = io.StringIO()

    def telemetry(self, environ=None, **kw):
        t = Telemetry("ios", home=self.home, transport=self.net, environ=environ or {}, now=self.clock, stderr=self.err, **kw)
        t._common = dict(v=1, invoked_by="terminal", xcode=26)  # no xcode-select in tests
        return t


class SchemaTests(unittest.TestCase):
    def test_free_text_never_passes_any_param(self):
        """Fails if any string outside an enum gets through, for any param of any event."""
        for event, spec in schema.EVENTS.items():
            for key, rule in {**spec, **schema.COMMON}.items():
                allowed = set(getattr(rule, "values", ()))
                for text in FREE_TEXT:
                    got = schema.clean(event, {key: text}).get(key)
                    if got is None:
                        continue
                    if isinstance(rule, schema.Num):
                        self.assertRegex(got, r"^\d+$", f"{event}.{key} let {text!r} through")
                    elif isinstance(rule, schema.EnumList):
                        self.assertTrue(set(got.split(",")) <= allowed, f"{event}.{key} let {text!r} through")
                    else:
                        self.assertIn(got, allowed, f"{event}.{key} let {text!r} through")

    def test_every_string_value_on_the_wire_is_from_an_enum(self):
        params = {k: "free text" for k in list(schema.EVENTS["attempt"]) + list(schema.COMMON)}
        params.update(outcome="pass", device="iphone", total_s=12.6, flake=True, engineer="0123456789abcdef",
                      chip="m3", ram="32", macos=26)
        out = schema.clean("attempt", params)
        self.assertEqual(out, dict(outcome="pass", device="iphone", total_s="13", flake="1"))

    def test_unknown_keys_and_events_are_dropped(self):
        self.assertEqual(schema.clean("attempt", {"proof": "my_proof", "path": "/Users/x", "outcome": "fail"}),
                         {"outcome": "fail"})
        self.assertEqual(schema.clean("nope", {"outcome": "fail"}), {})
        self.assertEqual(schema.clean("flow", "not a dict"), {})

    def test_numbers_are_bounded_and_lists_are_all_or_nothing(self):
        clean = lambda **p: schema.clean("flow", p)  # noqa: E731
        self.assertEqual(clean(attempts=-1, wall_s=10**9, maps=float("nan")), {})
        self.assertEqual(clean(attempts="7"), {"attempts": "7"})
        self.assertEqual(clean(devices=["ipad", "iphone", "iphone"]), {"devices": "ipad,iphone"})
        self.assertEqual(clean(devices="iphone,android"), {})
        self.assertEqual(clean(devices=[]), {})
        self.assertEqual(clean(attempts=[1]), {})

    def test_big_numbers_keep_two_significant_figures(self):
        clean = lambda **p: schema.clean("flow", p)  # noqa: E731
        self.assertEqual(clean(wall_s=95, active_s=1234, attempts=7, checks=168), dict(wall_s="95", active_s="1200",
                                                                                    attempts="7", checks="170"))
        self.assertEqual(schema.clean("tokens", dict(input_k=1234.4, cache_read_k=9_999_999)),
                         dict(input_k="1200", cache_read_k="9999999"))

    def test_pixel_names(self):
        self.assertEqual(schema.pixel_name("ios", "flow"), "m_dev_apple_verify_ios_flow")
        self.assertEqual(schema.pixel_name("macos", "setup"), "m_dev_apple_verify_macos_setup")
        with self.assertRaises(ValueError):
            schema.pixel_name("android", "flow")


class SenderTests(Base):
    def make(self, net):
        return sender.Sender(self.dir, net, self.clock)

    def test_sends_a_get_with_a_3s_timeout_and_logs_it(self):
        s = self.make(self.net)
        self.assertEqual(s.send("m_dev_apple_verify_ios_setup", {"outcome": "success"}), "sent")
        self.assertEqual(self.net.urls, ["https://improving.duckduckgo.com/t/m_dev_apple_verify_ios_setup?outcome=success"])
        self.assertEqual(self.net.timeout, 3)
        log = [json.loads(ln) for ln in store.read_lines(s.log_path)]
        self.assertEqual([(e["status"], e["pixel"]) for e in log], [("sent", "m_dev_apple_verify_ios_setup")])

    def test_a_timeout_never_raises_and_queues(self):
        s = self.make(Transport(error=TimeoutError("timed out")))
        self.assertEqual(s.send("m_dev_apple_verify_ios_setup", {"outcome": "failure"}), "queued")
        self.assertEqual(len(s._queued()), 1)

    def test_any_transport_exception_never_raises(self):
        for error in (OSError("proxy refused"), ValueError("bad"), RuntimeError("x")):
            self.assertEqual(self.make(Transport(error=error)).send("m_dev_apple_verify_ios_setup", {}), "queued")

    def test_broken_state_dir_never_raises(self):
        open(os.path.join(self.home, "file"), "w").close()
        s = sender.Sender(os.path.join(self.home, "file", "telemetry"), self.net, self.clock)
        self.assertEqual(s.send("m_dev_apple_verify_ios_setup", {}), "error")

    def test_offline_queues_without_trying_then_next_good_send_flushes(self):
        down = Transport(error=OSError("no route"))
        s = self.make(down)
        s.send("m_dev_apple_verify_ios_setup", {"outcome": "failure"})
        s.send("m_dev_apple_verify_ios_build", {"outcome": "success"})
        self.assertEqual(len(down.urls), 1, "the second send must not pay the timeout again")
        self.assertEqual(len(s._queued()), 2)
        self.clock.t += sender.OFFLINE_S + 1
        up = Transport()
        s.transport = up
        self.assertEqual(s.send("m_dev_apple_verify_ios_attempt", {"outcome": "pass"}), "sent")
        self.assertEqual([n for n, _ in up.sent()], ["m_dev_apple_verify_ios_attempt", "m_dev_apple_verify_ios_setup",
                                                     "m_dev_apple_verify_ios_build"])
        self.assertEqual(s._queued(), [])
        statuses = [json.loads(ln)["status"] for ln in store.read_lines(s.log_path)]
        self.assertEqual(statuses, ["queued", "queued", "sent", "flushed", "flushed"])

    def test_flush_stops_at_the_first_failure_and_keeps_the_rest(self):
        s = self.make(Transport(error=OSError("down")))
        for i in range(3):
            s.send("m_dev_apple_verify_ios_build", {"seconds": i})
        calls = []
        s.transport = lambda url, timeout: calls.append(url) or (200 if len(calls) == 1 else 503)
        self.assertEqual(s.flush(), 1)
        self.assertEqual([q["params"]["seconds"] for q in s._queued()], [1, 2])

    def test_flush_rechecks_the_allowlist_and_drops_foreign_entries(self):
        s = self.make(self.net)
        os.makedirs(self.dir)
        with open(s.queue_path, "w") as f:
            f.write(json.dumps(dict(t=self.clock.t, name="m_dev_apple_verify_ios_setup",
                                    params={"outcome": "success", "path": "/Users/x"})) + "\n")
            f.write(json.dumps(dict(t=self.clock.t, name="some_other_pixel", params={})) + "\n")
            f.write("not json\n")
        s.flush()
        self.assertEqual(self.net.sent(), [("m_dev_apple_verify_ios_setup", {"outcome": "success"})])
        self.assertEqual(s._queued(), [])

    def test_background_send_only_queues_and_starts_one_flusher(self):
        spawned = []
        s = sender.Sender(self.dir, self.net, self.clock, background=True, spawn=spawned.append)
        self.assertEqual(s.send("m_dev_apple_verify_ios_setup", {"outcome": "success"}), "queued")
        self.assertEqual(s.send("m_dev_apple_verify_ios_build", {"outcome": "success"}), "queued")
        self.assertEqual((self.net.urls, spawned), ([], [self.dir]), "nothing sent; one flusher for both")

        class Rng:
            def uniform(self, lo, hi):
                return hi

            def randrange(self, n):
                return n - 1   # newest first: the order isn't the order the runs happened in
        waited = []
        s.flush_later(sleep=waited.append, rng=Rng())
        self.assertEqual(waited, [sender.DELAY_S[1]])
        self.assertEqual([n for n, _ in self.net.sent()], ["m_dev_apple_verify_ios_build", "m_dev_apple_verify_ios_setup"])
        s.send("m_dev_apple_verify_ios_setup", {"outcome": "success"})
        self.assertEqual(len(spawned), 2, "a finished flusher steps aside for the next one")

    def test_the_real_transport_sends_a_fixed_user_agent(self):
        seen = {}

        class Resp:
            status = 200

            def __enter__(self):
                return self

            def __exit__(self, *a):
                return False

        def fake(req, timeout):
            seen["ua"] = req.get_header("User-agent")
            return Resp()
        real = sender.urllib.request.urlopen
        sender.urllib.request.urlopen = fake
        try:
            self.assertEqual(sender.urllib_transport("https://example.invalid/t/x", 1), 200)
        finally:
            sender.urllib.request.urlopen = real
        self.assertEqual(seen["ua"], sender.USER_AGENT)

    def test_4xx_is_not_queued_and_queue_and_log_are_capped(self):
        s = self.make(Transport(status=400))
        self.assertEqual(s.send("m_dev_apple_verify_ios_setup", {}), "rejected")
        self.assertEqual(s._queued(), [])
        s.transport = Transport(error=OSError("down"))
        big = {"seconds": 1}
        for _ in range(sender.QUEUE_MAX + 20):
            s.send("m_dev_apple_verify_ios_build", big)
        self.assertEqual(len(s._queued()), sender.QUEUE_MAX)
        self.assertLessEqual(os.path.getsize(s.log_path), sender.LOG_MAX_BYTES)
        self.clock.t += sender.QUEUE_MAX_AGE_S + 1
        self.assertEqual(s._queued(), [], "week-old entries expire")


class FlowTests(Base):
    WT = "/tmp/worktree-a"

    def store(self):
        return flows.FlowStore(self.dir, self.clock)

    def attempt(self, st, h, fp, outcome, proof="p", **kw):
        self.clock.t += 60
        info, _ = st.record_attempt(self.WT, proof, h, fp, outcome, **kw)
        return info

    def test_transitions_after_a_fail(self):
        st = self.store()
        got = [self.attempt(st, *a)["transition"] for a in [
            ("h1", "b1", "fail"), ("h2", "b1", "fail"), ("h2", "b2", "fail"), ("h2", "b2", "fail"),
            ("h3", "b3", "pass"), ("h3", "b3", "pass")]]
        self.assertEqual(got, ["first", "proof_edit", "app_change", "retry", "both", "after_pass"])
        self.assertEqual([self.attempt(st, "h3", "b3", "pass", proof="q")["attempt_n"]], [1])

    def test_flake_is_same_hash_and_build_with_the_other_verdict(self):
        st = self.store()
        self.assertEqual(self.attempt(st, "h1", "b1", "fail")["flake"], 0)
        self.assertEqual(self.attempt(st, "h1", "b1", "error")["flake"], 0, "infra errors are not a verdict")
        self.assertEqual(self.attempt(st, "h1", "b1", "pass")["flake"], 1)
        self.assertEqual(self.attempt(st, "h1", "b2", "fail")["flake"], 0, "a new build is not a flake")

    def close(self, st, proof="p"):
        [params] = st.close(self.WT, proof)
        return params

    def end_state(self, *attempts):
        st = flows.FlowStore(tempfile.mkdtemp(dir=self.home), self.clock)
        for a in attempts:
            self.attempt(st, *a)
        return self.close(st)["end_state"]

    def test_end_states(self):
        self.assertEqual(self.end_state(("h1", "b1", "pass")), "verified_first_try")
        self.assertEqual(self.end_state(("h1", "b1", "error"), ("h1", "b1", "pass")), "verified_first_try")
        self.assertEqual(self.end_state(("h1", "b1", "fail"), ("h1", "b2", "pass")), "verified_after_app_fix")
        self.assertEqual(self.end_state(("h1", "b1", "fail"), ("h2", "b1", "fail"), ("h2", "b2", "pass")),
                         "verified_after_app_fix")
        self.assertEqual(self.end_state(("h1", "b1", "fail"), ("h2", "b1", "pass")), "verified_after_proof_fixes")
        self.assertEqual(self.end_state(("h1", "b1", "fail"), ("h1", "b1", "pass")), "verified_after_retry")
        self.assertEqual(self.end_state(("h1", "b1", "pass"), ("h2", "b1", "fail")), "not_verified")
        self.assertEqual(self.end_state(("h1", "b1", "error")), "not_verified")
        self.assertEqual(self.end_state(("h1", "b1", "pass"), ("h1", "b2", "pass")), "verified_first_try")
        self.assertEqual(self.end_state(("h1", "b1", "fail"), ("h1", None, "error"), ("h2", "b1", "pass")),
                         "verified_after_proof_fixes", "an infra error in between is skipped, not an app change")

    def test_infra_errors_are_skipped_by_transitions_and_counts(self):
        st = self.store()
        self.attempt(st, "h1", "b1", "fail")
        self.assertEqual(self.attempt(st, "h1", None, "error")["transition"], "app_change")
        self.assertEqual(self.attempt(st, "h1", "b1", "fail")["transition"], "retry", "compared with the last fail")
        p = self.close(st)
        self.assertEqual((p["app_rebuilds"], p["plain_retries"], p["infra_errors"]), (0, 1, 1))

    def test_wall_time_includes_the_first_command(self):
        st = self.store()
        self.attempt(st, "h1", "b1", "fail", active_s=100)
        self.attempt(st, "h2", "b1", "pass", active_s=100)
        p = self.close(st)
        self.assertEqual((p["active_s"], p["wall_s"]), (200, 160), "100 s first prove + 60 s apart")

    def test_a_flow_keeps_the_test_mark_of_whoever_opened_it(self):
        st = self.store()
        st.note(self.WT, "p", "new_proof", test=True)
        st.note(self.WT, "q", "new_proof")
        self.assertEqual(self.close(st)["test"], 1)
        self.assertEqual(self.close(st, "q")["test"], 0)

    def test_flow_params_roll_up_counts(self):
        st = self.store()
        st.note(self.WT, "p", "new_proof", active_s=1)
        st.note(self.WT, "p", "check", active_s=2)
        st.note(self.WT, None, "explore", active_s=3)   # no proof name: the worktree's latest flow
        self.attempt(st, "h1", "b1", "fail", devices=["iphone"], gaps={"not_found": 2, "bogus": 9}, active_s=100)
        self.attempt(st, "h2", "b1", "fail", devices=["ipad"], gaps={"not_found": 1}, active_s=100, maps=2)
        self.attempt(st, "h2", "b2", "pass", devices=["iphone"], active_s=100, base_reproduced=True)
        p = self.close(st)
        self.assertEqual({k: p[k] for k in ("status", "end_state", "reason", "attempts", "checks", "explores",
                                            "proof_edits", "app_rebuilds", "plain_retries", "flakes", "base_reproduced",
                                            "active_s", "wall_s", "devices", "not_found", "maps")},
                         dict(status="success", end_state="verified_after_app_fix", reason="explicit", attempts=3,
                              checks=1, explores=1, proof_edits=1, app_rebuilds=1, plain_retries=0, flakes=0,
                              base_reproduced=1, active_s=306, wall_s=181, devices=["ipad", "iphone"], not_found=3,
                              maps=2))
        self.assertEqual(schema.clean("flow", p)["devices"], "ipad,iphone")
        self.assertEqual(set(p) - set(schema.EVENTS["flow"]) - set(schema.COMMON) - {"_tokens"}, set(),
                         "every flow param is in the allowlist (_tokens becomes tokens events)")

    def test_an_app_fix_is_the_same_proof_failing_then_passing_on_one_device(self):
        def es(*attempts):
            st = flows.FlowStore(tempfile.mkdtemp(dir=self.home), self.clock)
            for h, fp, outcome, dv in attempts:
                self.attempt(st, h, fp, outcome, device_outcomes=dv)
            return self.close(st)["end_state"]
        self.assertEqual(es(("h1", "b1", "fail", {"iphone": "fail", "ipad": "pass"}),
                            ("h1", "b2", "pass", {"iphone": "pass", "ipad": "pass"})), "verified_after_app_fix")
        self.assertEqual(es(("h1", "b1", "fail", {"iphone": "fail"}), ("h1", "b2", "pass", {"ipad": "pass"})),
                         "verified_after_retry", "a fail on one device and a pass on another prove nothing")
        self.assertEqual(es(("h1", "b1", "fail", {"iphone": "fail"}), ("h2", "b2", "pass", {"iphone": "pass"})),
                         "verified_after_proof_fixes", "the proof changed with the app: no app fix is claimed")

    def test_a_long_prove_keeps_its_own_flow_open(self):
        st = self.store()
        self.attempt(st, "h1", "b1", "fail")
        self.clock.t += flows.IDLE_S + 60   # the retry started 1 min before the cutoff and ran 2 min
        info, closed = st.record_attempt(self.WT, "p", "h1", "b2", "pass", active_s=120)
        self.assertEqual((info["transition"], closed), ("app_change", []))
        self.assertEqual(self.close(st)["end_state"], "verified_after_app_fix")

    def test_explore_without_a_flow_records_nothing(self):
        st = self.store()
        st.note(self.WT, None, "explore")
        self.assertEqual(st.open_flows(), {})

    def test_hashes_and_names_stay_local(self):
        st = self.store()
        self.attempt(st, "PROOFHASH", "BUILDFP", "fail", proof="secret_proof_name")
        with open(st.path) as f:
            raw = f.read()
        self.assertNotIn("secret_proof_name", raw)
        self.assertNotIn(self.WT, raw)
        p = self.close(st, "secret_proof_name")
        self.assertNotIn("PROOFHASH", json.dumps(p))

    def test_idle_flow_closes_as_abandoned_on_a_later_call_from_anywhere(self):
        st = self.store()
        st.note(self.WT, "p", "new_proof")
        self.clock.t += flows.IDLE_S - 1
        self.assertEqual(st.close_idle(), [])
        self.clock.t += 2
        closed = st.note("/tmp/another-worktree", "other", "new_proof")
        self.assertEqual([(c["status"], c["end_state"], c["reason"]) for c in closed],
                         [("abandoned", "abandoned", "idle")])
        self.assertEqual(len(st.open_flows()), 1)

    def test_proof_hash_is_the_files_content(self):
        path = os.path.join(self.home, "proof.py")
        with open(path, "w") as f:
            f.write("a")
        h = flows.proof_hash(path)
        with open(path, "w") as f:
            f.write("b")
        self.assertNotEqual(h, flows.proof_hash(path))
        self.assertIsNone(flows.proof_hash(os.path.join(self.home, "missing.py")))


class TelemetryTests(Base):
    def test_emit_adds_common_params_and_no_id(self):
        t = self.telemetry()
        self.assertEqual(t.emit("setup", kind="selftest", outcome="success", seconds=41.2, message="free text"), "sent")
        [(name, params)] = self.net.sent()
        self.assertEqual(name, "m_dev_apple_verify_ios_setup")
        self.assertEqual(params, dict(kind="selftest", outcome="success", seconds="41", v="1", invoked_by="terminal",
                                      xcode="26", first_this_week="1"))

    def test_idle_window_override_only_in_test_mode(self):
        self.assertEqual(self.telemetry({"VERIFY_IOS_TELEMETRY": "test", "VERIFY_IOS_TELEMETRY_IDLE_S": "5"}).flows.idle_s, 5)
        self.assertEqual(self.telemetry({"VERIFY_IOS_TELEMETRY_IDLE_S": "5"}).flows.idle_s, flows.IDLE_S)
        self.assertEqual(self.telemetry({"VERIFY_IOS_TELEMETRY": "test", "VERIFY_IOS_TELEMETRY_IDLE_S": "x"}).flows.idle_s,
                         flows.IDLE_S)

    def test_test_mode_marks_events(self):
        self.telemetry({"VERIFY_IOS_TELEMETRY": "test"}).emit("setup", outcome="success")
        self.assertEqual(self.net.sent()[0][1]["test"], "1")

    def test_env_opt_out_sends_and_records_nothing(self):
        t = self.telemetry({"VERIFY_IOS_TELEMETRY": "0"})
        self.assertEqual(t.emit("setup", outcome="success"), "off")
        self.assertIsNone(t.attempt("/tmp/wt", "p", "h", "b", "pass", runs=[dict(device="iphone", outcome="pass")]))
        t.note("/tmp/wt", "p", "new_proof")
        self.assertEqual(self.net.urls, [])
        self.assertEqual(self.err.getvalue(), "", "no notice when off")
        self.assertFalse(os.path.exists(os.path.join(self.dir, "flows.json")))
        self.assertEqual(t.disabled_by(), "env")

    def test_persisted_off_drops_the_queue_and_on_resumes(self):
        t = self.telemetry()
        t.sender.transport = Transport(error=OSError("down"))
        t.emit("setup", outcome="failure")
        t.note("/tmp/wt", "p", "new_proof")
        out = t.set_enabled(False)
        self.assertEqual((out["enabled"], out["disabledBy"], out["queued"], out["openFlows"]), (False, "setting", 0, 0))
        t.sender.transport = self.net
        self.assertEqual(t.emit("setup", outcome="success"), "off")
        self.assertEqual(self.net.urls, [])
        self.assertTrue(t.set_enabled(True)["enabled"])
        self.clock.t += sender.OFFLINE_S + 1
        self.assertEqual(t.emit("setup", outcome="success"), "sent")

    def test_notice_shows_once(self):
        t = self.telemetry()
        t.emit("setup", outcome="success")
        t.emit("setup", outcome="success")
        self.assertEqual(self.err.getvalue().count("anonymous usage"), 1)
        self.assertIn("telemetry off", self.err.getvalue())

    def test_attempt_sends_one_event_per_device_run_with_flow_info(self):
        t = self.telemetry()
        t.attempt("/tmp/wt", "p", "h1", "b1", "fail", runs=[dict(device="iphone", outcome="fail", fail_kind="check_url")])
        self.clock.t += 60
        t.attempt("/tmp/wt", "p", "h1", "b2", "pass", runs=[dict(device="iphone", outcome="pass"),
                                                             dict(device="ipad", outcome="pass", total_s=80)])
        got = [(p["device"], p["transition"], p["flake"], "attempt_n" in p) for _, p in self.net.sent()]
        self.assertEqual(got, [("iphone", "first", "0", False), ("iphone", "app_change", "0", False),
                               ("ipad", "app_change", "0", False)], "attempt_n stays local")

    def test_idle_close_emits_the_flow_event(self):
        t = self.telemetry()
        t.note("/tmp/wt", "p", "new_proof")
        self.clock.t += flows.IDLE_S + 1
        t.close_idle()
        [(name, params)] = self.net.sent()
        self.assertEqual((name, params["status"], params["end_state"], params["reason"]),
                         ("m_dev_apple_verify_ios_flow", "abandoned", "abandoned", "idle"))

    def test_first_this_week_is_on_the_first_event_of_each_iso_week_only(self):
        t = self.telemetry()
        t.emit("setup", outcome="success")
        self.clock.t += 60
        t.emit("setup", outcome="success")
        self.clock.t += 7 * 86400
        t.emit("setup", outcome="success")
        t.emit("setup", outcome="success")
        self.assertEqual([p.get("first_this_week") for _, p in self.net.sent()], ["1", None, "1", None])
        self.assertEqual(os.listdir(self.dir).count("week.json"), 1)
        self.assertEqual(store.read_json(os.path.join(self.dir, "week.json"), None), dict(week=identity.week(self.clock.t)))

    def test_test_events_never_carry_or_use_up_the_weekly_flag(self):
        self.telemetry({"VERIFY_IOS_TELEMETRY": "test"}).emit("setup", outcome="success")
        self.telemetry().emit("setup", outcome="success")
        self.assertEqual([p.get("first_this_week") for _, p in self.net.sent()], [None, "1"])

    def test_old_engineer_id_file_is_deleted(self):
        os.makedirs(self.dir)
        old = os.path.join(self.dir, "engineer.json")
        store.write_json(old, dict(week="2026-W49", id="0123456789abcdef"))
        self.telemetry().emit("setup", outcome="success")
        self.assertFalse(os.path.exists(old))
        self.assertNotIn("engineer", self.net.sent()[0][1])

    def test_a_broken_store_never_raises(self):
        os.makedirs(self.home, exist_ok=True)
        with open(self.dir, "w") as f:
            f.write("a file where the dir should be")
        t = self.telemetry()
        self.assertEqual(t.emit("setup", outcome="success"), "error")
        self.assertIsNone(t.attempt("/tmp/wt", "p", "h", "b", "pass"))
        self.assertIsNone(t.close_idle())


class IdentityTests(unittest.TestCase):
    def test_invoked_by(self):
        cases = [({}, "terminal"), ({"CLAUDECODE": "1"}, "claude"), ({"CLAUDE_CODE_ENTRYPOINT": "sdk-ts"}, "claude"),
                 ({"CLAUDECODE": "1", "CODEX_HOME": "/x", "CODEX_COMPANION_SESSION_ID": "y"}, "claude"),
                 ({"CLAUDECODE": "1", "CODEX_SANDBOX": "seatbelt"}, "codex"), ({"CODEX_THREAD_ID": "t"}, "codex"),
                 ({"CLAUDECODE": "1", "GITHUB_ACTIONS": "true"}, "ci"), ({"CI": "true"}, "ci"),
                 ({"CLAUDECODE": "1", "VERIFY_INVOKED_BY": "dstack"}, "dstack"),
                 ({"VERIFY_INVOKED_BY": "something else"}, "terminal")]
        for env, want in cases:
            self.assertEqual(identity.invoked_by(env), want, env)

    def test_toolchain_is_only_the_xcode_major(self):
        self.assertLessEqual(set(identity.toolchain()), {"xcode"})
        self.assertEqual(identity.toolchain({"DEVELOPER_DIR": "/nonexistent/Contents/Developer"}), {})


def claude_line(msg_id, model, inp, out, cr=0, cw=0, text="secret prompt text"):
    return json.dumps(dict(type="assistant", message=dict(id=msg_id, model=model, content=[dict(type="text", text=text)],
                      usage=dict(input_tokens=inp, output_tokens=out, cache_read_input_tokens=cr,
                                 cache_creation_input_tokens=cw)))) + "\n"


def codex_lines(*steps):
    """steps: ('model', name) or ('total', input incl. cached, cached, output)."""
    out = [json.dumps(dict(type="session_meta", payload=dict(creator_user_id="someone@example.com",
                           token_count=dict(info=dict(total_token_usage=dict(input_tokens=10**9))))))]
    for s in steps:
        if s[0] == "model":
            out.append(json.dumps(dict(type="turn_context", payload=dict(model=s[1], cwd="/Users/someone/app"))))
        else:
            out.append(json.dumps(dict(type="event_msg", payload=dict(type="token_count", info=dict(total_token_usage=dict(
                input_tokens=s[1], cached_input_tokens=s[2], cache_write_input_tokens=0, output_tokens=s[3]))))))
    return "\n".join(out) + "\n"


class TokenTests(Base):
    SID = "6a7eaddf-c148-4f0d-b3ac-c67fa2b392cb"
    TID = "01a2474b-2126-7822-9039-d17a2422aab8"

    def setUp(self):
        super().setUp()
        self.claude = os.path.join(self.home, "claude")
        self.codex = os.path.join(self.home, "codex")
        self.cpath = os.path.join(self.claude, "projects", "-Users-someone-app", self.SID + ".jsonl")
        self.xpath = os.path.join(self.codex, "sessions", "2026", "12", "07", f"rollout-2026-12-07T10-00-00-{self.TID}.jsonl")
        for p in (self.cpath, self.xpath):
            os.makedirs(os.path.dirname(p), exist_ok=True)
        self.cenv = dict(CLAUDE_CODE_SESSION_ID=self.SID, CLAUDE_CONFIG_DIR=self.claude)
        self.xenv = dict(self.cenv, CODEX_THREAD_ID=self.TID, CODEX_HOME=self.codex)

    def write(self, path, text, mode="w"):
        with open(path, mode) as f:
            f.write(text)

    def test_model_names(self):
        for raw, want in [("claude-opus-5-5", "opus-5.5"), ("claude-opus-5-5[1m]", "opus-5.5"),
                          ("claude-haiku-4-5-20251001", "haiku-4.5"), ("claude-fable-5-2", "fable-5.2"),
                          ("gpt-6.2-sol", "gpt-6.2-sol"), ("gpt-6-astra", "gpt-6-astra"), ("gpt-5.4", "gpt-5.4"),
                          ("gpt-6-brandnew", "other"), ("someone-finetune-0123456789abcdef", "other"), (None, "other")]:
            self.assertEqual(tokens.model_name(raw), want, raw)

    def test_claude_counts_each_message_once_and_adds_subagents(self):
        self.write(self.cpath, claude_line("m1", "claude-opus-5-5", 10, 5, 1000, 200) +
                   claude_line("m1", "claude-opus-5-5", 10, 40, 1000, 200) + "not json\n" +
                   claude_line("m2", "<synthetic>", 99, 99))
        sub = os.path.join(os.path.dirname(self.cpath), self.SID, "subagents", "agent-1.jsonl")
        os.makedirs(os.path.dirname(sub))
        self.write(sub, claude_line("m3", "claude-haiku-4-5-20251001", 7, 3))
        snap = tokens.snapshot(self.cenv)
        self.assertEqual(snap["agent"], "claude")
        self.assertEqual(snap["totals"], {"opus-5.5": [10, 40, 1000, 200], "haiku-4.5": [7, 3, 0, 0]})
        self.assertNotIn(self.SID, json.dumps(snap))

    def test_codex_charges_each_increase_to_the_current_model_and_skips_session_meta(self):
        self.write(self.xpath, codex_lines(("model", "gpt-6.2-sol"), ("total", 100, 60, 10), ("total", 100, 60, 10),
                                           ("model", "gpt-6-astra"), ("total", 300, 160, 30)))
        snap = tokens.snapshot(self.xenv)   # Codex wins over the Claude variable it inherits
        self.assertEqual(snap["agent"], "codex")
        self.assertEqual(snap["totals"], {"gpt-6.2-sol": [40, 10, 60, 0], "gpt-6-astra": [100, 20, 100, 0]})

    def test_no_agent_or_no_log_or_odd_ids_give_none(self):
        self.assertIsNone(tokens.snapshot({}))
        self.assertIsNone(tokens.snapshot(dict(self.cenv)))   # no file yet
        self.assertIsNone(tokens.snapshot(dict(self.cenv, CLAUDE_CODE_SESSION_ID="../../*")))

    def sent(self):
        out = {}
        for n, p in self.net.sent():
            out.setdefault(n.rsplit("_", 1)[-1], []).append(p)
        return out

    def test_a_flow_is_charged_what_the_session_spent_since_its_previous_verify_command(self):
        self.write(self.cpath, claude_line("m0", "claude-opus-5-5", 50_000, 9_000, 4_000_000, 100_000))   # before
        t = self.telemetry(environ=self.cenv)
        t.mark()   # a build: the session's cursor starts here
        self.write(self.cpath, claude_line("m1", "claude-opus-5-5", 2_000, 3_600, 1_500_000, 40_000), "a")
        t.note("/tmp/wt", "p", "new_proof")
        self.write(self.cpath, claude_line("m2", "claude-opus-5-5", 1_000, 1_000, 500_000, 0), "a")
        self.clock.t += 60
        t.attempt("/tmp/wt", "p", "h", "b", "pass", runs=[dict(device="iphone", outcome="pass")])
        self.write(self.cpath, claude_line("m3", "claude-opus-5-5", 9_000_000, 9, 9, 9), "a")   # after: not counted
        self.clock.t += flows.IDLE_S + 1
        t.close_idle()
        sent = self.sent()
        self.assertEqual(sent["flow"][0]["tokens"], "full")
        self.assertEqual(sent["tokens"], [dict(sent["tokens"][0], agent="claude", model="opus-5.5", input_k="3",
                                               output_k="5", cache_read_k="2000", cache_write_k="40", status="success",
                                               end_state="verified_first_try", coverage="full")])
        for name, params in self.net.sent():
            assert_anonymous(self, name, params, dict(SENTINELS, CLAUDE_CODE_SESSION_ID=self.SID))

    def test_a_sessions_first_verify_command_makes_its_flow_partial(self):
        self.write(self.cpath, claude_line("m0", "claude-opus-5-5", 50_000, 9_000, 0, 0))
        t = self.telemetry(environ=self.cenv)
        t.attempt("/tmp/wt", "p", "h", "b", "pass", runs=[dict(device="iphone", outcome="pass")])
        self.clock.t += flows.IDLE_S + 1
        t.close_idle()
        sent = self.sent()
        self.assertEqual((sent["flow"][0]["tokens"], "tokens" in sent), ("partial", False))

    def test_overlapping_flows_are_each_charged_once(self):
        t = self.telemetry(environ=self.cenv)
        self.write(self.cpath, claude_line("m0", "claude-opus-5-5", 10_000, 0))
        t.mark()
        for i, proof in enumerate("abab", 1):   # A, B, A, B with 10k spent before each
            self.write(self.cpath, claude_line(f"m{i}", "claude-opus-5-5", 10_000, 0), "a")
            t.note("/tmp/wt", proof, "check")
            self.clock.t += 60
        self.clock.t += flows.IDLE_S + 1
        t.close_idle()
        self.assertEqual(sorted(p["input_k"] for p in self.sent()["tokens"]), ["20", "20"])

    def test_an_older_snapshot_saved_late_charges_nothing(self):
        st = flows.FlowStore(self.dir, self.clock)
        snap = lambda n: dict(key="k", agent="claude", totals={"opus-5.5": [n, 0, 0, 0]})  # noqa: E731
        st.mark(snap(10_000))
        st.note("/tmp/wt", "p", "check", tokens=snap(20_000))
        st.note("/tmp/wt", "p", "check", tokens=snap(15_000))   # read before the 20k one, saved after it
        st.note("/tmp/wt", "p", "check", tokens=snap(30_000))
        [p] = st.close("/tmp/wt", "p")
        self.assertEqual([t["input_k"] for t in p["_tokens"]], [20.0])

    def test_without_an_agent_log_the_flow_says_so_and_sends_no_tokens(self):
        t = self.telemetry()
        t.note("/tmp/wt", "p", "new_proof")
        self.clock.t += flows.IDLE_S + 1
        t.close_idle()
        [(name, params)] = self.net.sent()
        self.assertEqual((name, params["tokens"]), ("m_dev_apple_verify_ios_flow", "none"))

    def test_codex_input_excludes_cache_reads_and_writes(self):
        line = json.dumps(dict(type="event_msg", payload=dict(type="token_count", info=dict(total_token_usage=dict(
            input_tokens=100, cached_input_tokens=40, cache_write_input_tokens=60, output_tokens=5)))))
        self.write(self.xpath, codex_lines(("model", "gpt-6.2-sol")) + line + "\n")
        self.assertEqual(tokens.snapshot(self.xenv)["totals"], {"gpt-6.2-sol": [0, 5, 40, 60]})

    def test_a_claude_message_in_two_files_counts_once(self):
        self.write(self.cpath, claude_line("m1", "claude-opus-5-5", 10, 5))
        sub = os.path.join(os.path.dirname(self.cpath), self.SID, "subagents", "agent-1.jsonl")
        os.makedirs(os.path.dirname(sub))
        self.write(sub, claude_line("m1", "claude-opus-5-5", 10, 5))
        self.assertEqual(tokens.snapshot(self.cenv)["totals"], {"opus-5.5": [10, 5, 0, 0]})

    def test_cached_reads_parse_only_new_whole_lines_and_match_a_full_read(self):
        cache = os.path.join(self.home, "cache")
        self.write(self.cpath, claude_line("m1", "claude-opus-5-5", 10, 5))
        self.assertEqual(tokens.snapshot(self.cenv, cache)["totals"], {"opus-5.5": [10, 5, 0, 0]})
        line = claude_line("m1", "claude-opus-5-5", 10, 40) + claude_line("m2", "claude-opus-5-5", 1, 1)
        self.write(self.cpath, line[:-20], "a")   # m2 half written
        self.assertEqual(tokens.snapshot(self.cenv, cache)["totals"], {"opus-5.5": [10, 40, 0, 0]})
        self.write(self.cpath, line[-20:], "a")
        parsed = []
        real = tokens.json.loads
        with mock.patch.object(tokens.json, "loads", side_effect=lambda t, **kw: parsed.append(t) or real(t, **kw)):
            got = tokens.snapshot(self.cenv, cache)["totals"]
        self.assertEqual(got, {"opus-5.5": [11, 41, 0, 0]})
        self.assertEqual(len([t for t in parsed if '"usage"' in t]), 1)   # only m2's line
        self.assertEqual(got, tokens.snapshot(self.cenv)["totals"])

    def test_a_rewritten_log_is_read_again_from_the_start(self):
        cache = os.path.join(self.home, "cache")
        self.write(self.xpath, codex_lines(("model", "gpt-6.2-sol"), ("total", 300, 160, 30)))
        tokens.snapshot(self.xenv, cache)
        self.write(self.xpath, codex_lines(("model", "gpt-6.2-sol"), ("total", 100, 60, 10)))
        self.assertEqual(tokens.snapshot(self.xenv, cache)["totals"], tokens.snapshot(self.xenv)["totals"])

    def test_an_equal_size_rewrite_is_read_again(self):
        cache = os.path.join(self.home, "cache")
        self.write(self.cpath, claude_line("m1", "claude-opus-5-5", 10, 5))
        tokens.snapshot(self.cenv, cache)
        self.write(self.cpath, claude_line("m2", "claude-opus-5-5", 20, 6))   # same length, same inode
        self.assertEqual(tokens.snapshot(self.cenv, cache)["totals"], {"opus-5.5": [20, 6, 0, 0]})

    def test_the_cache_is_owner_only_and_holds_no_ids_or_paths(self):
        cache = os.path.join(self.home, "cache")
        self.write(self.cpath, claude_line("msg_secret_id", "claude-opus-5-5", 10, 5))
        tokens.snapshot(self.cenv, cache)
        [path] = glob.glob(os.path.join(cache, "tokens", "*.json"))
        text = open(path).read()
        self.assertEqual(os.stat(path).st_mode & 0o077, 0)
        for secret in ("msg_secret_id", self.SID, self.cpath, "someone"):
            self.assertNotIn(secret, text)

    def test_an_evicted_message_seen_again_is_not_counted_twice(self):
        cache = os.path.join(self.home, "cache")
        self.write(self.cpath, claude_line("m1", "claude-opus-5-5", 10, 5) + claude_line("m2", "claude-opus-5-5", 1, 1))
        with mock.patch.object(tokens, "MAX_IDS", 1):
            tokens.snapshot(self.cenv, cache)
            sub = os.path.join(os.path.dirname(self.cpath), self.SID, "subagents", "agent-1.jsonl")
            os.makedirs(os.path.dirname(sub))
            self.write(sub, claude_line("m1", "claude-opus-5-5", 10, 5))
            self.assertEqual(tokens.snapshot(self.cenv, cache)["totals"], {"opus-5.5": [11, 6, 0, 0]})

    def test_a_broken_log_never_breaks_a_command(self):
        os.makedirs(self.cpath + ".d")
        os.chmod(os.path.dirname(self.cpath), 0)
        self.addCleanup(os.chmod, os.path.dirname(self.cpath), 0o755)
        t = self.telemetry(environ=self.cenv)
        self.assertIsNotNone(t.attempt("/tmp/wt", "p", "h", "b", "pass", runs=[dict(device="iphone", outcome="pass")]))


IDENTITY_VARS = ("CLAUDE_CODE_USER_EMAIL", "CLAUDE_CODE_ACCOUNT_UUID", "CLAUDE_CODE_ORGANIZATION_UUID", "USER", "HOME")
SENTINELS = {"CLAUDE_CODE_USER_EMAIL": "someone@example.com", "CLAUDE_CODE_ACCOUNT_UUID": "6f1c2d3e-4a5b-4c6d-8e7f-0a1b2c3d4e5f",
             "CLAUDE_CODE_ORGANIZATION_UUID": "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", "USER": "someone",
             "HOME": "/Users/someone"}
ID_LIKE = [(re.compile(r"[0-9a-fA-F]{8,}"), "a hex id"),
           (re.compile(r"[0-9a-fA-F]{8}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{12}"), "a uuid"),
           (re.compile(r"[^@\s]+@[^@\s]+"), "an email"), (re.compile(r"/|\\|~"), "a path")]
TELEMETRY_SOURCES = [*glob.glob(os.path.join(os.path.dirname(HERE), "telemetry", "*.py")),
                     os.path.join(os.path.dirname(os.path.dirname(HERE)), "skills", "verify-ios", "lib", "verify_ios",
                                  "usage.py"),
                     os.path.join(os.path.dirname(os.path.dirname(HERE)), "skills", "verify-ios", "bin", "verify-ios")]


def assert_anonymous(test, name, params, environ=SENTINELS):
    """Fails if a sent value looks like an id, an email or a path, or carries any identity variable's value. Shared with
    the verify-ios usage tests, which run every command's real params through it."""
    spec = schema.EVENTS.get(name.rsplit("_", 1)[-1], {})
    for k, v in params.items():
        for pattern, what in ID_LIKE:
            test.assertIsNone(pattern.search(v), f"{name}: {k}={v!r} looks like {what}")
        # A value the schema fixes for this param (an enum member, or a list of them) can't come from the user, even
        # when it happens to equal $USER: CI's user is "runner", which is also a build kind.
        fixed = getattr(spec.get(k), "values", frozenset())
        if v in fixed or (v and set(v.split(",")) <= fixed):
            continue
        for var in IDENTITY_VARS:
            val = environ.get(var)
            if val and (val in v if len(val) >= 6 else val == v):   # a short $USER is only caught whole, not inside an enum
                test.fail(f"{name}: {k} carries ${var}")
    test.assertFalse({"engineer", "chip", "ram", "macos"} & set(params), f"{name}: a removed param is back")


class AnonymityTests(Base):
    """No event can single a person out: no id, nothing read from the identity variables, and nothing id-shaped."""

    def sample(self, rule):
        if isinstance(rule, schema.Num):
            return rule.hi
        values = sorted(rule.values)
        return values if isinstance(rule, schema.EnumList) else values[0]

    def test_every_event_with_every_param_at_its_widest_is_anonymous(self):
        env = dict(SENTINELS, CLAUDECODE="1", DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer")
        t = Telemetry("ios", home=self.home, transport=self.net, environ=env, now=self.clock, stderr=self.err)
        for event, spec in schema.EVENTS.items():
            params = {k: self.sample(r) for k, r in spec.items()}
            t.emit(event, **params)
            # and every param handed each identity value, or an id, in case a caller ever passes one through
            for bad in [*SENTINELS.values(), "0123456789abcdef", 1234567890]:
                t.emit(event, **{k: bad for k in spec})
        t.attempt("/Users/someone/wt", "someone_proof", "0123456789abcdef", "fedcba9876543210", "pass",
                  runs=[dict(device="iphone", outcome="pass", runtime=26)])
        self.clock.t += flows.IDLE_S + 1
        t.close_idle()
        sent = self.net.sent()
        self.assertGreater(len(sent), 8 * len(schema.EVENTS))
        self.assertEqual(sum("first_this_week" in p for _, p in sent), 1)
        for name, params in sent:
            assert_anonymous(self, name, params, env)

    def test_the_check_catches_ids(self):
        for bad in ("0123456789abcdef", SENTINELS["CLAUDE_CODE_ACCOUNT_UUID"], "a@b.co", "/Users/x", "someone-wt"):
            with self.assertRaises(AssertionError, msg=bad):
                assert_anonymous(self, "x", {"k": bad})

    def test_no_allowlisted_value_can_look_like_an_id(self):
        for event, spec in schema.EVENTS.items():
            for key, rule in {**spec, **schema.COMMON}.items():
                self.assertNotIsInstance(rule, (str, type(None)))
                if isinstance(rule, schema.Num):
                    self.assertLess(rule.hi, 10**7, f"{event}.{key}: a number this wide could carry an id")
                else:
                    for v in rule.values:
                        assert_anonymous(self, f"{event}.{key}", {key: v})

    def test_the_code_never_reads_the_identity_variables(self):
        self.assertEqual(len(TELEMETRY_SOURCES), len([p for p in TELEMETRY_SOURCES if os.path.exists(p)]))
        for path in TELEMETRY_SOURCES:
            with open(path) as f:
                src = f.read()
            for var in IDENTITY_VARS:
                self.assertNotRegex(src, rf"['\"]{var}['\"]", f"{os.path.basename(path)} names ${var}")
            for call in ("getpass", "getuser", "getlogin", "gethostname", "uuid", "pwd.", "sysctl", "ioreg",
                         "IOPlatform", "platform.node", "mac_ver"):
                self.assertNotIn(call, src, f"{os.path.basename(path)} reads {call}")


class CliTests(unittest.TestCase):
    def test_verify_ios_telemetry_show_off_on(self):
        home = tempfile.mkdtemp(prefix="verify-telemetry-cli-")
        self.addCleanup(shutil.rmtree, home, True)
        cli = os.path.join(os.path.dirname(os.path.dirname(HERE)), "skills", "verify-ios", "bin", "verify-ios")
        env = dict(os.environ, VERIFY_IOS_HOME=home, VERIFY_IOS_REAP="0")
        env.pop("VERIFY_IOS_TELEMETRY", None)
        run = lambda sub: json.loads(subprocess.run([cli, "--json", "telemetry", sub], env=env, capture_output=True,  # noqa: E731
                                                    text=True, check=True).stdout)
        self.assertTrue(run("show")["enabled"])
        self.assertEqual(run("off")["disabledBy"], "setting")
        self.assertFalse(run("show")["enabled"])
        self.assertTrue(run("on")["enabled"])


if __name__ == "__main__":
    unittest.main()
