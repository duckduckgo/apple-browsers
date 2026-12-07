"""verify-ios commands → the anonymous usage pixels (m_dev_apple_verify_ios_*), and each device run's run.json.

The pixels themselves (allowlist, sender, flows, opt-out) live in the shared package .agents/apple-verify-trace/telemetry;
this module only turns what a command did into its params. Only enums and numbers are built here: a reason, a path,
a proof name or a check's text never leaves this module (proof names and hashes key the local flow store only).

Nothing here may fail, block or slow a command: every entry point catches everything and returns None.
(Not to be confused with telemetry.py next to it, which captures the *app's* pixels during a proof.)
"""
import functools, json, os, re, subprocess, sys

from . import env
from .vt import vtrace

SHARED = os.path.join(os.path.dirname(os.path.dirname(env.SKILL)), "apple-verify-trace")
ENV = "VERIFY_IOS_TELEMETRY"
RUN_FILE = "run.json"   # per device, next to result.json: what the attempt pixel says about that run

# Commands that explore the app by hand: each counts toward the worktree's current flow.
EXPLORE = {"snapshot", "find", "get", "wait", "tap", "long-press", "type", "clear", "key", "swipe", "scroll-to", "alert",
           "web", "capture", "launch", "reset", "terminate", "doctor"}
STAGES = ("setup", "boot", "install", "launch", "drive", "evidence", "cleanup", "other", "unlogged", "total")
GAPS = dict(element_not_found="not_found", ambiguous="ambiguous", no_change="no_change", unsupported="unsupported",
            unverified="unverified", raw_action="raw_locator", step_call="steps_calls")
# Selftest step names (selftest.run) → setup's failed_step.
SELFTEST_STEPS = (("simulator ready", "sim_boot"), ("built", "build"), ("tool tests", "tests"), ("must_fail", "trust"),
                  (".py", "proof"), ("prove", "proof"))
ATTEMPT_DIR = re.compile(r"\d{8}-\d{6}-(.+)-[0-9a-f]{4}$")   # harness._new_attempt's folder names

REAPED = 0      # simulators this command reaped before it ran (set by bin/verify-ios), sent on its first attempt
PROVED = False  # this process sent a prove's attempt pixels (else finished() sends `refused`)
_tel = None


def safe(fn):
    @functools.wraps(fn)
    def inner(*args, **kw):
        try:
            return fn(*args, **kw)
        except Exception:
            return None
    return inner


def tel():
    """The shared Telemetry for this process (tests swap it with use())."""
    global _tel
    if _tel is None:
        if SHARED not in sys.path:
            sys.path.insert(0, SHARED)
        from telemetry import Telemetry
        _tel = Telemetry("ios")
    return _tel


def use(t):
    global _tel
    _tel = t


def runtime_major():
    m = re.search(r"iOS-(\d+)", env.RUNTIME)
    return int(m.group(1)) if m else None


def proof_name(path):
    """The proof's stable name, the flow key: `new-proof NAME` makes <stamp>-NAME-<hex>/proof.py, and an agent often
    makes a fresh one per attempt, so the folder's NAME is the key; any other file is keyed by its own name."""
    path = os.path.realpath(path)
    stem = os.path.splitext(os.path.basename(path))[0]
    if stem == "proof":
        m = ATTEMPT_DIR.match(os.path.basename(os.path.dirname(path)))
        if m:
            return m.group(1)
    return stem


def build_fingerprint():
    """The app build `build` recorded (its binary's hash). Local only: the flow store compares it between attempts."""
    return (env.load_state().get("appBuild") or {}).get("sha256")


# ---------------------------------------------------------------- one device run → attempt params
def _failed_spans(trace):
    try:
        spans = vtrace.spans(vtrace.read(trace)).values()
    except OSError:
        return []
    return [s for s in spans if s.get("ok") is False and not s["end_attrs"].get("abandoned")]


def fail_kind(r):
    failed = [c for c in r.get("checks") or [] if not c.get("ok")]
    if failed:
        return failed[0].get("kind") or "check_other"
    stop = r.get("stop") or {}
    if stop.get("phase") == "proof":
        if stop.get("error") == "AssertionError":
            return "check_other"
        return "element_missing" if stop.get("absent") else "action_failed"
    if not any(c.get("ok") and c.get("kind") != "app_not_foreground" for c in r.get("checks") or []):
        return "no_checks"   # the harness's own foreground check doesn't count: the proof verified nothing
    return "check_other"


def error_category(r, failed_spans=()):
    stop = r.get("stop") or {}
    if stop.get("phase") == "build":
        return "stale_build"
    if stop.get("phase") != "setup":
        # In the proof, a failed poll or wait is normal: only the spans that raised the error that stopped the run
        # say where it came from (in setup, SetupFailed wraps the original, so any failed span counts).
        cls = stop.get("error") or ""
        failed_spans = [s for s in failed_spans if str(s.get("end_attrs", {}).get("error", "")).startswith(cls + ":")]
    failed = {(s["layer"], s["name"]) for s in failed_spans}
    for span, category in ((("device", "boot"), "sim_boot"), (("device", "install"), "install"),
                           (("driver", "runner start"), "runner"), (("device", "launch"), "launch"),
                           (("harness", "pixel stream start"), "telemetry_capture")):
        if span in failed:
            return category
    if any(layer in ("runner", "driver") for layer, _ in failed):
        return "runner"
    if stop.get("phase") == "proof":
        return "proof_code"   # the proof raised with nothing underneath failing: its own code (a NameError, say)
    return "other"


def problem_category(problems):
    """A pass with problems (exit 2): cleanup when an undo step or the device cleanup failed, else evidence."""
    if not problems:
        return None
    return "cleanup" if any(re.search(r"\bundo\b|clean|left|still running|delete", p or "") for p in problems) else "evidence"


COMPARISON = {"AS EXPECTED": "as_expected", "UNEXPECTED": "unexpected", "INCONCLUSIVE": "inconclusive",
              "CANCELLED": "cancelled"}


def run_params(r, live=(), video=True, base="none", comparison=None):
    """The attempt params for one device result (harness result dict or result.json)."""
    status, stop = r.get("status"), r.get("stop") or {}
    outcome = "unsupported" if status == "error" and stop.get("error") == "Unsupported" else status
    p = dict(device=r.get("device"), outcome=outcome, base=base, runtime=runtime_major(),
             comparison=COMPARISON.get(comparison))
    trace = os.path.join(r["evidence"], vtrace_file()) if r.get("evidence") else None
    if trace and os.path.exists(trace):
        s = vtrace.summarize(trace)
        p.update({f"{k}_s": s.get(f"{k}_secs") for k in STAGES})
        p.update({ours: s.get(theirs, 0) for theirs, ours in GAPS.items()})
        p["slow_simctl"] = s.get("slow_processes", 0)
        p["_maps"], p["_no_map"] = s.get("maps") or [], s.get("steps_without_map", 0) > 0
    elif r.get("secs") is not None:
        p["total_s"] = r["secs"]
    if outcome == "fail":
        p["fail_kind"] = fail_kind(r)
    elif outcome == "error":
        p["error_category"] = error_category(r, _failed_spans(trace) if trace else ())
    elif outcome == "pass":
        p["error_category"] = problem_category(r.get("problems"))
    live = live if isinstance(live, (list, tuple)) else []
    p["live_declared"] = len(live)
    p["live_undeclared"] = sum(1 for h in r.get("liveHostsSeen") or [] if not any(str(s) in h for s in live))
    if video and r.get("evidence") and status not in ("busy",):
        p["recording_failed"] = int(not r.get("video"))
    return {k: v for k, v in p.items() if v is not None}


def vtrace_file():
    from .harness import TRACE
    return TRACE


def overall(outcomes):
    """One outcome for the flow store: any fail is a verdict, then infra trouble, then pass."""
    for o in ("fail", "error", "unsupported", "busy", "cancelled"):
        if o in outcomes:
            return o   # unsupported is neither a verdict nor an infra error
    return "pass" if outcomes else "error"


# ---------------------------------------------------------------- prove
@safe
def proved(path, mod, results, secs, video=True, base="none", base_reproduced=False, comparisons=None):
    """After `prove` (base: none | base | head): send one attempt pixel per device run, record the attempt in its flow
    (not for the base run of --base, which isn't the proof's attempt), and write each <device>/run.json.
    comparisons: {device: compare verdict} for base=head. A prove that ran no device sends `refused` instead."""
    global PROVED
    PROVED = True
    live = getattr(mod, "LIVE", []) if mod is not None else []
    pairs = [(r, run_params(r, live, video, base, (comparisons or {}).get(r.get("device"))))
             for r in results if r.get("device") in env.PORT_OFFSET]
    stale = next((r["stop"] for r in results if (r.get("stop") or {}).get("phase") == "build"), None)
    if stale:
        stale_refused(stale.get("stale"))
    if not pairs:
        cancelled = any(r.get("status") == "cancelled" for r in results)
        return refused("stale_build" if stale else "cancelled" if cancelled else "other", base)
    if pairs and REAPED:
        pairs[0][1]["reaped"] = REAPED
    runs = [{k: v for k, v in p.items() if not k.startswith("_")} for _, p in pairs]
    info = None
    t = tel()
    if base == "base":
        for run in runs:
            t.emit("attempt", **run)
    elif runs:
        gaps = {}
        for run in runs:
            for k in list(GAPS.values()) + ["live_declared", "live_undeclared"]:
                if k in ("live_declared",):
                    gaps[k] = max(gaps.get(k, 0), run.get(k, 0))
                else:
                    gaps[k] = gaps.get(k, 0) + run.get(k, 0)
        maps = sorted({m for _, p in pairs for m in p.get("_maps", [])})
        from telemetry import flows
        info = t.attempt(env.ROOT, proof_name(path), flows.proof_hash(path), build_fingerprint(),
                         overall([run["outcome"] for run in runs]), runs=runs, gaps=gaps, active_s=secs,
                         base_reproduced=base_reproduced, maps=len(maps),
                         no_map=any(p.get("_no_map") for _, p in pairs))
    for (r, _), run in zip(pairs, runs):
        if r.get("evidence") and os.path.isdir(r["evidence"]):
            with open(os.path.join(r["evidence"], RUN_FILE), "w") as f:
                json.dump({**run, **(info or {})}, f, indent=1)
    return info


@safe
def refused(reason, base="none"):
    """A prove that ran no device (preflight problems, a stale build, every device busy, cancelled first)."""
    global PROVED
    PROVED = True
    return tel().emit("refused", reason=reason, base=base)


@safe
def stale_refused(stale):
    parts = set(stale or [])
    kind = "both" if parts == {"app", "runner"} or not parts else next(iter(parts))
    return tel().emit("build", kind=kind, outcome="stale_refused", seconds=0)


# ---------------------------------------------------------------- the CLI around every command
@safe
def start(cmd):
    """Before any command: selftest marks everything it runs as a test; then idle flows are closed and sent."""
    global PROVED
    PROVED = False
    if cmd == "telemetry":
        return None   # `telemetry off` must not send anything first
    if cmd == "selftest" and os.environ.get(ENV, "").lower() not in ("0", "off", "false", "no"):
        os.environ[ENV] = "test"   # the setup, build and prove it runs inherit it
    return tel().close_idle()


@safe
def before(args):
    """What a command's pixel needs from before it ran: for `build`, whether the build was already current and how
    many other xcodebuilds are running."""
    if args.cmd != "build":
        return {}
    from .device import Device
    try:
        Device.check_build_current()
        stale = set()
    except env.Failed as e:
        stale = set((e.extra or {}).get("stale") or ["app", "runner"])
    parts = {"app"} if args.app_only else {"runner"} if args.runner_only else {"app", "runner"}
    try:
        p = subprocess.run(["pgrep", "-x", "xcodebuild"], capture_output=True, text=True, timeout=2)
        others = len(p.stdout.split())
    except (OSError, subprocess.SubprocessError):
        others = None
    return dict(cached=int(not (parts & stale)), other_builds=others)


def _outcome(code):
    return "success" if code == 0 else "cancelled" if code == 130 else "failure"


@safe
def finished(args, code, out, secs, pre=None):
    """After a command (prove sends its own pixels from the harness)."""
    c, t = args.cmd, tel()
    if c == "prove" and not PROVED:   # it stopped before any device ran: preflight problems, busy, a bad --base ref
        return refused("busy" if code == env.EXIT_BUSY else "cancelled" if code == 130 else
                       "preflight" if (out or {}).get("preflight") else
                       "stale_build" if (out or {}).get("code") == "BUILD_NOT_CURRENT" else "other",
                       "head" if getattr(args, "base", None) else "none")
    if code == env.EXIT_BUSY:
        return None   # refused before it did anything
    if c == "new-proof":
        return t.note(env.ROOT, args.name, "new_proof", secs)
    if c == "check":
        for p in args.proofs:
            t.note(env.ROOT, proof_name(p), "check", secs / max(1, len(args.proofs)))
        return None
    if c in EXPLORE:
        return t.note(env.ROOT, None, "explore", secs)
    if c in ("build", "setup", "selftest"):
        t.mark()   # starts the agent session's token cursor, so the next flow is charged from here
    if c == "build":
        kind = "app" if args.app_only else "runner" if args.runner_only else "both"
        return t.emit("build", kind=kind, outcome=_outcome(code), seconds=secs, **(pre or {}))
    if c == "setup":
        return t.emit("setup", kind="setup", outcome=_outcome(code), seconds=secs,
                      failed_step=None if code == 0 else "sim_boot" if code == 1 else "other")
    if c == "selftest":
        failed = next((s["step"] for s in (out or {}).get("steps", []) if not s.get("ok")), None)
        step = next((cat for key, cat in SELFTEST_STEPS if key in failed), "other") if failed else None
        if code and not step:
            step = "other"
        return t.emit("setup", kind="selftest", outcome=_outcome(code), seconds=secs, failed_step=step)
    return None
