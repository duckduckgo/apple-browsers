"""Anonymous usage pixels for the verify skills (verify-ios now, verify-macos later): m_dev_apple_verify_<skill>_*.

    from telemetry import Telemetry
    t = Telemetry("ios")
    t.emit("setup", kind="selftest", outcome="success", seconds=412)
    info = t.attempt(worktree, proof_name, proof_hash, build_fp, "fail", runs=[dict(device="iphone", outcome="fail",
                     fail_kind="check_pixel", total_s=95)])

Every value passes the allowlist in schema.py before it is logged or sent. No event carries an id: distinct Macs per
week are counted from `first_this_week` (see identity.py). Off with VERIFY_IOS_TELEMETRY=0 (or
VERIFY_MACOS_TELEMETRY=0), or `verify-ios telemetry off`; `=test` marks every event test=1. No public method raises.
"""
import json, os, sys, time

from . import flows, identity, schema, sender, store, tokens

__all__ = ["Telemetry"]

ENV = {"ios": "VERIFY_IOS_TELEMETRY", "macos": "VERIFY_MACOS_TELEMETRY"}
ABOUT = ("Anonymous: no id is stored or sent, and numbers are rounded to 2 significant figures. Pixels are sent in "
         "the background a few minutes later, in random order. first_this_week=1 marks the first event this Mac sends in an ISO week; "
         "the only state behind it is that week's name. The machine is described only by the Xcode and simulator iOS "
         "major versions. Agent token counts (thousands, by model) are read from the Claude Code or Codex session's "
         "own log; nothing else in it is read. Never paths, names or text.")
NOTICE = ("verify-{skill}: sends anonymous usage counts (outcomes, timings, agent tokens by model, Xcode and iOS major "
          "versions; no id, and never paths, names or text). See `verify-{skill} telemetry show`; turn off with `verify-{skill} telemetry off` or {env}=0.")


class Telemetry:
    def __init__(self, skill="ios", home=None, transport=None, environ=None, now=None, stderr=None, test=False):
        if skill not in schema.SKILLS:
            raise ValueError(f"unknown skill {skill}")
        self.skill = skill
        self.environ = os.environ if environ is None else environ
        self.dir = store.telemetry_dir(skill, home, self.environ)
        self.now = now or time.time
        self.stderr = stderr if stderr is not None else sys.stderr
        self.sender = sender.Sender(self.dir, transport, self.now)
        self.test = test or self.environ.get(ENV[skill], "").lower() == "test"
        self.flows = flows.FlowStore(self.dir, self.now, self._idle_s())
        self._common = None

    def _idle_s(self):
        """flows.IDLE_S; in test mode only, <ENV>_IDLE_S overrides it, so a real check can force an idle close."""
        try:
            return int(self.environ.get(ENV[self.skill] + "_IDLE_S")) if self.test else flows.IDLE_S
        except (TypeError, ValueError):
            return flows.IDLE_S

    # switches

    def disabled_by(self):
        """Why nothing is sent: 'env', 'setting', or None when enabled."""
        if self.environ.get(ENV[self.skill], "").lower() in ("0", "off", "false", "no"):
            return "env"
        if os.path.exists(os.path.join(self.dir, "off")):
            return "setting"
        return None

    def enabled(self):
        return self.disabled_by() is None

    def set_enabled(self, on):
        """Persist the switch. Turning it off also drops the queue, so nothing collected so far is sent later."""
        os.makedirs(self.dir, exist_ok=True)
        path = os.path.join(self.dir, "off")
        if on:
            if os.path.exists(path):
                os.unlink(path)
        else:
            with open(path, "w") as f:
                f.write("telemetry off\n")
            self.sender.clear_queue()
            with store.locked(self.dir):
                store.write_json(self.flows.path, {})
        return self.show()

    # events

    def emit(self, event, **params):
        """Send one event. Returns 'sent', 'queued', 'rejected', 'off' or 'error'."""
        try:
            if not self.enabled():
                return "off"
            self._notice()
            clean = schema.clean(event, {**self.common(test=params.get("test")), **params})
            return self.sender.send(schema.pixel_name(self.skill, event), clean)
        except Exception:
            return "error"

    def common(self, test=False):
        """The params every event carries. A flow passes its own test mark and invoked_by, recorded when its work ran:
        a test flow closed by a real command must not use up the weekly flag."""
        if self._common is None:
            self._common = dict(v=schema.VERSION, invoked_by=identity.invoked_by(self.environ),
                                **identity.toolchain(self.environ))
        out = dict(self._common)
        if self.test or test:
            out["test"] = 1   # test events leave the weekly flag for the first real event
        elif identity.first_this_week(self.dir, self.now()):
            out["first_this_week"] = 1
        return out

    # flows

    def note(self, worktree, proof, kind, active_s=0):
        """A new-proof, check or explore command (proof=None for explore). Closes and sends idle flows."""
        snap = self._tokens()
        return self._flow_call(lambda: (None, self.flows.note(worktree, proof, kind, active_s, test=self.test,
                                                              tokens=snap, invoked_by=self._invoked_by())))

    def attempt(self, worktree, proof, proof_hash, build_fp, outcome, runs=(), **flow_extra):
        """One `prove`: records it in its flow, then sends one attempt event per device run in `runs` (dicts of attempt
        params) with transition and flake filled in (attempt_n stays local, in run.json). Returns that info, or None
        when off or broken."""
        snap = self._tokens()

        def call():
            devices = [r.get("device") for r in runs if r.get("device")]
            return self.flows.record_attempt(worktree, proof, proof_hash, build_fp, outcome, devices, test=self.test,
                                             tokens=snap, invoked_by=self._invoked_by(),
                                             device_outcomes={r["device"]: r.get("outcome") for r in runs
                                                              if r.get("device")}, **flow_extra)
        info = self._flow_call(call)
        if info:
            for run in runs:
                self.emit("attempt", **{**run, **{k: v for k, v in info.items() if k != "attempt_n"}})
        return info

    def mark(self):
        """A command outside any flow (build, setup): starts its agent session's token cursor."""
        snap = self._tokens()
        return self._flow_call(lambda: (None, self.flows.mark(snap) or []))

    def close(self, worktree, proof):
        return self._flow_call(lambda: (None, self.flows.close(worktree, proof)))

    def close_idle(self):
        return self._flow_call(lambda: (None, self.flows.close_idle()))

    def _invoked_by(self):
        return self.common(test=True).get("invoked_by")

    def _tokens(self):
        """This command's agent session token totals (read outside the store's lock), or None."""
        try:
            return tokens.snapshot(self.environ, self.dir) if self.enabled() else None
        except Exception:
            return None

    def _flow_call(self, call):
        try:
            if not self.enabled():
                return None
            result, closed = call()
            for params in closed:
                spent = params.pop("_tokens", None) or ()
                self.emit("flow", **params)
                for t in spent:
                    self.emit("tokens", **t, status=params.get("status"), end_state=params.get("end_state"),
                              coverage=params.get("tokens"), test=params.get("test"))
            return result
        except Exception:
            return None

    # transparency

    def show(self, last=20):
        lines = store.read_lines(self.sender.log_path)[-last:]
        sent = []
        for ln in lines:
            try:
                sent.append(json.loads(ln))
            except ValueError:
                pass
        return dict(enabled=self.enabled(), disabledBy=self.disabled_by(), about=ABOUT, stateDir=self.dir,
                    queued=len(self.sender._queued()), openFlows=len(self.flows.open_flows()),
                    env=f"{ENV[self.skill]}=0 turns it off", lastPayloads=sent)

    def _notice(self):
        marker = os.path.join(self.dir, "notice-shown")
        if os.path.exists(marker):
            return
        os.makedirs(self.dir, exist_ok=True)
        with open(marker, "w") as f:
            f.write("1\n")
        try:
            print(NOTICE.format(skill=self.skill, env=ENV[self.skill]), file=self.stderr)
        except Exception:
            pass
