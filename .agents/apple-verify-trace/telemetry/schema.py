"""The allowlist for the verify skills' usage pixels: every event, every param, every value it may carry.

Each param is an enum, a bounded integer, a comma list of enum values, or (only `engineer`) the exact shape of the
weekly random id. `clean()` drops any key not listed for the event and any value that doesn't fit its spec, so free
text (paths, names, messages, selectors, URLs) can never reach the wire. `skill` (ios | macos) only picks the prefix:
both skills share these params.
"""
import re

PREFIX = "m_dev_apple_verify_"
SKILLS = ("ios", "macos")
VERSION = 1   # bump when a param's meaning changes, so dashboards can split old from new


class Enum:
    def __init__(self, *values):
        self.values = frozenset(values)

    def clean(self, v):
        if isinstance(v, bool):
            v = "1" if v else "0"
        v = str(v) if isinstance(v, (str, int)) else None
        return v if v in self.values else None


class Num:
    """An integer in [lo, hi]. Floats round; bools become 0/1; anything else, or out of range, is dropped."""

    def __init__(self, lo, hi):
        self.lo, self.hi = lo, hi

    def clean(self, v):
        if isinstance(v, bool):
            v = int(v)
        elif isinstance(v, float):
            if v != v:   # NaN
                return None
            v = int(round(v))
        elif isinstance(v, str) and re.fullmatch(r"-?\d{1,12}", v):
            v = int(v)
        if not isinstance(v, int) or not self.lo <= v <= self.hi:
            return None
        return str(v)


class EnumList:
    """A comma list of enum values, sorted and deduplicated. Dropped whole if any item is outside the enum."""

    def __init__(self, *values):
        self.values = frozenset(values)

    def clean(self, v):
        items = v.split(",") if isinstance(v, str) else list(v) if isinstance(v, (list, tuple, set, frozenset)) else None
        if not items or not all(isinstance(i, str) and i in self.values for i in items):
            return None
        return ",".join(sorted(set(items)))


class RandomId:
    """Only the weekly engineer id: 16 lowercase hex characters, made by identity.engineer_id()."""

    def clean(self, v):
        return v if isinstance(v, str) and re.fullmatch(r"[0-9a-f]{16}", v) else None


BOOL = Num(0, 1)
COUNT = Num(0, 10_000)
SECONDS = Num(0, 7 * 24 * 3600)
DEVICES = ("iphone", "ipad", "mac")

# On every event: who and on what, coarsely.
COMMON = {
    "v": Num(1, 1000),
    "test": BOOL,
    "engineer": RandomId(),
    "invoked_by": Enum("dstack", "claude", "codex", "terminal", "ci"),
    "remote": BOOL,                                  # over SSH
    "chip": Enum("m1", "m2", "m3", "m4", "m5", "m6", "intel", "other"),
    "ram": Enum("le8", "16", "24", "32", "48", "64", "96", "128plus"),
    "macos": Num(10, 99),                            # major version
    "xcode": Num(10, 99),                            # major version
}

# Gap counters, on attempts and summed on flows.
GAPS = {
    "not_found": COUNT,        # element not found
    "ambiguous": COUNT,        # AMBIGUOUS matches
    "no_change": COUNT,        # actions that changed nothing (harness warnings)
    "unsupported": COUNT,      # Unsupported (exit 3)
    "unverified": COUNT,       # ios.unverified() calls (count only: their text is free-form)
    "raw_locator": COUNT,      # raw-locator actions
    "steps_calls": COUNT,      # steps.* calls
    "live_declared": COUNT,    # LIVE services declared
    "live_undeclared": COUNT,  # undeclared live hosts seen
}

FAIL_KINDS = ("check_pixel", "check_wide_event", "check_visible", "check_hidden", "check_url", "check_web_text",
              "check_focus", "check_eventually", "check_other", "no_checks", "app_not_foreground",
              "action_failed")   # a proof step (tap, type, a steps.* call) failed before any check did
ERROR_CATEGORIES = ("stale_build", "sim_boot", "install", "launch", "runner", "telemetry_capture", "evidence",
                    "cleanup", "other")
TRANSITIONS = ("first", "after_pass", "proof_edit", "app_change", "both", "retry")
END_STATES = ("verified_first_try", "verified_after_app_fix", "verified_after_proof_fixes", "verified_after_retry",
              "not_verified", "abandoned")

EVENTS = {
    # Once per verification (one proof name in one worktree), when it closes.
    "flow": {
        "status": Enum("success", "failure", "abandoned"),
        "end_state": Enum(*END_STATES),
        "reason": Enum("idle", "explicit"),
        "attempts": COUNT,
        "checks": COUNT,           # `check` runs
        "explores": COUNT,         # snapshot/find/tap/... commands
        "proof_edits": COUNT,
        "app_rebuilds": COUNT,
        "plain_retries": COUNT,
        "flakes": COUNT,
        "infra_errors": COUNT,     # attempts that ended error or busy
        "base_reproduced": COUNT,  # --base runs where base failed and head passed
        "wall_s": SECONDS,         # first command -> last attempt
        "active_s": SECONDS,       # sum of command durations
        "devices": EnumList(*DEVICES),
        "maps": COUNT,             # feature maps used
        "no_map": BOOL,            # touched an area with no feature map
        **GAPS,
    },
    # Once per device run, straight away.
    "attempt": {
        "outcome": Enum("pass", "fail", "error", "busy", "unsupported", "cancelled"),
        "fail_kind": Enum(*FAIL_KINDS),
        "error_category": Enum(*ERROR_CATEGORIES),
        "transition": Enum(*TRANSITIONS),
        "flake": BOOL,
        "attempt_n": Num(1, 10_000),
        "device": Enum(*DEVICES),
        "runtime": Num(10, 99),    # OS major version on the device
        "base": Enum("none", "head", "base"),
        "setup_s": SECONDS, "boot_s": SECONDS, "install_s": SECONDS, "launch_s": SECONDS, "drive_s": SECONDS,
        "evidence_s": SECONDS, "cleanup_s": SECONDS, "other_s": SECONDS, "unlogged_s": SECONDS, "total_s": SECONDS,
        "reaped": COUNT, "runner_restarts": COUNT, "slow_simctl": COUNT, "recording_failed": BOOL,
        **GAPS,
    },
    # Once per build.
    "build": {
        "kind": Enum("app", "runner", "both"),
        "outcome": Enum("success", "failure", "stale_refused", "cancelled"),
        "seconds": SECONDS,
        "cached": BOOL,
        "other_builds": Num(0, 50),   # other xcodebuilds running
    },
    # Once per setup or selftest.
    "setup": {
        "kind": Enum("setup", "selftest"),
        "outcome": Enum("success", "failure", "cancelled"),
        "failed_step": Enum("xcode", "sim_boot", "build", "tests", "trust", "proof", "install", "runner", "other"),
        "seconds": SECONDS,
    },
}


def pixel_name(skill, event):
    if skill not in SKILLS or event not in EVENTS:
        raise ValueError(f"unknown pixel {skill}/{event}")
    return f"{PREFIX}{skill}_{event}"


def clean(event, params):
    """Only the params the allowlist knows, with values that fit. Never raises; an unknown event yields {}."""
    spec = EVENTS.get(event)
    if spec is None or not isinstance(params, dict):
        return {}
    out = {}
    for k, v in params.items():
        rule = spec.get(k) or COMMON.get(k)
        if rule is None or v is None:
            continue
        try:
            c = rule.clean(v)
        except Exception:
            c = None
        if c is not None:
            out[k] = c
    return out
