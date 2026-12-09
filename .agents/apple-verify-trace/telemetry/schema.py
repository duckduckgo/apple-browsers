"""The allowlist for the verify skills' usage pixels: every event, every param, every value it may carry.

Each param is an enum, a bounded integer or a comma list of enum values. There is no id of any kind, and no param
describes the machine beyond the Xcode major version and the simulator's iOS major version. `clean()` drops any key
not listed for the event and any value that doesn't fit its spec, so free text (paths, names, messages, selectors,
URLs) can never reach the wire. `skill` (ios | macos) only picks the prefix: both skills share these params.
"""
import re

PREFIX = "m_dev_apple_verify_"
SKILLS = ("ios", "macos")
VERSION = 4   # bump when a param's meaning changes, so dashboards can split old from new.
#               2: engineer, chip, ram and macos removed; first_this_week added
#               3: tokens event and the flow's tokens_tracked added
#               4: numbers rounded to 2 significant figures; attempt_n, remote and runner_restarts removed;
#                  tokens_tracked → tokens (none/partial/full); element_missing, proof_code, comparison and the
#                  refused event added; verified_after_app_fix needs the same proof failing then passing on one device


class Enum:
    def __init__(self, *values):
        self.values = frozenset(values)

    def clean(self, v):
        if isinstance(v, bool):
            v = "1" if v else "0"
        v = str(v) if isinstance(v, (str, int)) else None
        return v if v in self.values else None


class Num:
    """An integer in [lo, hi]. Floats round; bools become 0/1; anything else, or out of range, is dropped.
    With sig, a value of 100 or more is rounded to that many significant figures (1234 → 1200), so an exact duration or
    count can't single out a run: steps of at most 10% for sig=2."""

    def __init__(self, lo, hi, sig=None):
        self.lo, self.hi, self.sig = lo, hi, sig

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
        if self.sig and abs(v) >= 10 ** self.sig:
            v = int(round(v, self.sig - len(str(abs(v)))))
        return str(min(v, self.hi))


class EnumList:
    """A comma list of enum values, sorted and deduplicated. Dropped whole if any item is outside the enum."""

    def __init__(self, *values):
        self.values = frozenset(values)

    def clean(self, v):
        items = v.split(",") if isinstance(v, str) else list(v) if isinstance(v, (list, tuple, set, frozenset)) else None
        if not items or not all(isinstance(i, str) and i in self.values for i in items):
            return None
        return ",".join(sorted(set(items)))


BOOL = Num(0, 1)
COUNT = Num(0, 10_000, sig=2)
SECONDS = Num(0, 7 * 24 * 3600, sig=2)
DEVICES = ("iphone", "ipad", "mac",   # verify-ios targets: the defaults, then the opt-in simulator matrix
           "iphone-ios18", "iphone-ios26", "iphone-duo", "ipad-ios18", "ipad-ios26")

# On every event: what started it and which toolchain, never who.
COMMON = {
    "v": Num(1, 1000),
    "test": BOOL,
    "first_this_week": Num(1, 1),                    # the first event this Mac sends in an ISO week; absent otherwise
    "invoked_by": Enum("dstack", "claude", "codex", "terminal", "ci"),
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
              "action_failed",     # a proof step (tap, type, a steps.* call) failed before any check did
              "element_missing")   # ...because an element it needed never showed (not found or timed out)
ERROR_CATEGORIES = ("stale_build", "sim_boot", "install", "launch", "runner", "telemetry_capture", "evidence",
                    "cleanup", "proof_code",   # the proof's own code raised (a NameError, say): the proof's fault
                    "other")
TRANSITIONS = ("first", "after_pass", "proof_edit", "app_change", "both", "retry")
# Models, as tokens.model_name() writes them: a family and version, never a raw id. Anything else is "other".
_V = [f"{a}{b}" for a in range(3, 10) for b in ("", *(f".{n}" for n in range(10)))]
GPT_SUFFIXES = ("", "-sol", "-luna", "-terra", "-astra", "-codex", "-codex-max", "-codex-mini", "-mini", "-nano", "-pro")
MODELS = tuple(f"{fam}-{v}" for fam in ("opus", "sonnet", "haiku", "fable") for v in _V) + \
    tuple(f"gpt-{v}{s}" for v in _V if not v.startswith("3") for s in GPT_SUFFIXES) + ("other",)
KTOKENS = Num(0, 9_999_999, sig=2)   # thousands of tokens, to 2 significant figures: up to 10 billion

COMPARISONS = ("as_expected", "unexpected", "inconclusive", "cancelled")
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
        "tokens": Enum("none", "partial", "full"),   # the agent's spend in the tokens events: none (no agent log),
        #                                              partial (some of it unseen), full (every command's share)
        **GAPS,
    },
    # Once per agent model used in a verification, sent with its flow: what the agent spent from the flow's first
    # command to its last one. Cost is worked out in Grafana from a price table.
    "tokens": {
        "agent": Enum("claude", "codex"),
        "model": Enum(*MODELS),
        "input_k": KTOKENS, "output_k": KTOKENS, "cache_read_k": KTOKENS, "cache_write_k": KTOKENS,
        "status": Enum("success", "failure", "abandoned"),
        "end_state": Enum(*END_STATES),
        "coverage": Enum("partial", "full"),   # the flow's `tokens`: cost per flow is only whole for full
    },
    # Once per device run, straight away.
    "attempt": {
        "outcome": Enum("pass", "fail", "error", "busy", "unsupported", "cancelled"),
        "fail_kind": Enum(*FAIL_KINDS),
        "error_category": Enum(*ERROR_CATEGORIES),
        "transition": Enum(*TRANSITIONS),
        "flake": BOOL,
        "device": Enum(*DEVICES),
        "runtime": Num(10, 99),    # OS major version on the device
        "base": Enum("none", "head", "base"),
        "comparison": Enum(*COMPARISONS),   # on base=head: the device's --base verdict
        "setup_s": SECONDS, "boot_s": SECONDS, "install_s": SECONDS, "launch_s": SECONDS, "drive_s": SECONDS,
        "evidence_s": SECONDS, "cleanup_s": SECONDS, "other_s": SECONDS, "unlogged_s": SECONDS, "total_s": SECONDS,
        "reaped": COUNT, "slow_simctl": COUNT, "recording_failed": BOOL,
        **GAPS,
    },
    # A `prove` that ran no device: refused before it started.
    "refused": {
        "reason": Enum("preflight", "stale_build", "busy", "cancelled", "other"),
        "base": Enum("none", "head", "base"),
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
