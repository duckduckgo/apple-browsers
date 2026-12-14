"""Where things live for this worktree: state dir, ports, token, locks, and process identity.

Everything is keyed to the git worktree the caller runs from, so two worktrees never share simulators, ports,
build products, recorded pids or evidence. Build products live inside the worktree; the rest lives under HOME.
"""
import contextlib, fcntl, hashlib, hmac, json, os, secrets, socket, subprocess, sys, time
from dataclasses import dataclass
from typing import Optional

SKILL = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
BUNDLE = "com.duckduckgo.mobile.ios"
@dataclass(frozen=True)
class Target:
    family: str
    device_type: str
    type_name: str
    ios_major: Optional[int]
    port_offset: int
    capture_display: Optional[str] = None

    @property
    def type_id(self):
        return f"com.apple.CoreSimulator.SimDeviceType.{self.device_type}"


# The second port range keeps the original iPhone, iPad and fixture ports stable across worktrees.
TARGETS = {
    "iphone": Target("iphone", "iPhone-17-Pro", "iPhone 17 Pro", None, 0),
    "ipad": Target("ipad", "iPad-Pro-11-inch-M5-12GB", "iPad Pro 11-inch (M5)", None, 2),
    "iphone-ios18": Target("iphone", "iPhone-16-Pro", "iPhone 16 Pro", 18, 8000),
    "ipad-ios18": Target("ipad", "iPad-Pro-11-inch-M4-8GB", "iPad Pro 11-inch (M4)", 18, 8002),
    "iphone-duo": Target("iphone", "iPhone-Duo", "iPhone Duo", None, 8004, capture_display="primary"),
    "iphone-ios26": Target("iphone", "iPhone-17-Pro", "iPhone 17 Pro", 26, 6),
    "ipad-ios26": Target("ipad", "iPad-Pro-11-inch-M5-12GB", "iPad Pro 11-inch (M5)", 26, 8006),
}
DEFAULT_TARGETS = ("iphone", "ipad")
MATRIX_TARGETS = ("iphone-ios18", "iphone-ios26", "iphone-duo", "ipad-ios18", "ipad-ios26")
FIXTURE_OFFSET = 4
EXIT_BUSY = 75
# Remote feature flags pinned on every launch (through LaunchOptionsHandler's `-ff.<flag> true|false` arguments), so
# proofs never depend on the live privacy configuration. The iPhone ids in steps.py and the feature map assume these.
PINNED_FLAGS = {"newTabPageRedesign": True}

# The app's language and locale on every launch (`-AppleLanguages (<language>) -AppleLocale <locale>`), because proofs
# find elements by their English text. A proof that tests localization sets its own `LANGUAGE`.
LANGUAGE = {"language": "en", "locale": "en_US"}


class Failed(Exception):
    """A check failed or an element wasn't found (exit 1)."""

    def __init__(self, msg, **extra):
        super().__init__(msg)
        self.extra = extra


class Missed(Failed):
    """An assertion didn't hold: what the proof waited for never came, or what it ruled out happened. With an absent
    element (runner code NOT_FOUND or TIMEOUT), the only failure that can be the base build's expected one."""


class SetupFailed(Failed):
    """Setting up the device failed (launch, reset, a simulator setting), even when a proof asked for it: reported
    as an error (exit 2, INCONCLUSIVE), never as a product failure."""


class RuntimeUnavailable(Failed):
    """No installed runtime supports the requested simulator target."""


class Unsupported(Exception):
    """Not something iOS or this driver can do (exit 3)."""


class Busy(Exception):
    """Another process holds this device's lock (exit 75)."""


def run(cmd, **kw):
    """A command's result. Inside a traced device run it is a `process` span with its argv, exit code and stderr tail."""
    vtrace = sys.modules.get("vtrace")   # loaded by vt.py; looked up here because vt.py imports this module
    if vtrace is None or vtrace.current() is None:
        return subprocess.run(cmd, capture_output=True, text=True, **kw)
    with vtrace.span("process", process_name(cmd), cmd=[str(a) for a in cmd],
                     **({"timeout": kw["timeout"]} if "timeout" in kw else {})) as out:
        p = subprocess.run(cmd, capture_output=True, text=True, **kw)
        out.update(exit=p.returncode, **({"stderr_tail": (p.stderr or "")[-200:]} if p.returncode else {}))
        out["_ok"] = p.returncode == 0
        return p


def process_name(cmd):
    """`simctl boot`, `git rev-parse`, `ios_identity.sh`: the tool and its subcommand, for trace span names."""
    parts = [os.path.basename(str(a)) for a in cmd[:3]]
    if parts[:1] == ["xcrun"]:
        parts = parts[1:]
    if parts and parts[0] == "simctl" and len(parts) > 1 or parts and parts[0] == "git":
        return " ".join(parts[:2])
    return parts[0] if parts else "?"


def git_root():
    p = run(["git", "rev-parse", "--show-toplevel"])
    return p.stdout.strip() if p.returncode == 0 else os.path.dirname(os.path.dirname(os.path.dirname(SKILL)))


ROOT = git_root()
KEY = os.path.basename(ROOT) + "-" + hashlib.sha1(ROOT.encode()).hexdigest()[:6]
BASE = os.path.expanduser(os.environ.get("VERIFY_IOS_HOME", "~/.ddg-verify-ios"))   # one folder per worktree key
HOME = os.path.join(BASE, KEY)
# Builds live in the worktree (gitignored), so removing the worktree removes them. HOME keeps state, logs and evidence,
# which must outlive it: pull requests link to the evidence.
BUILD = f"{ROOT}/DerivedData/verify-ios"
APP_DD = f"{BUILD}/app"
RUNNER_DD = f"{BUILD}/runner"
APP = f"{APP_DD}/Build/Products/Debug-iphonesimulator/DuckDuckGo.app"
RESOLVED = "iOS/DuckDuckGo-iOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
# Dir of Swift packages already resolved, for machines that can't fetch the private ones. It holds this checkout's
# versions, so `prove --base` refuses a base whose Package.resolved differs (see compare.py)
PACKAGES = os.environ.get("VERIFY_IOS_PACKAGES", "")
if PACKAGES:
    PACKAGES = os.environ["VERIFY_IOS_PACKAGES"] = os.path.abspath(os.path.expanduser(PACKAGES))
EVIDENCE = f"{HOME}/evidence"
BASE_PORT = 20000 + int(hashlib.sha1(ROOT.encode()).hexdigest(), 16) % 1000 * 8


def ports(device):
    web = BASE_PORT + TARGETS[device].port_offset
    return web, web + 1


def fixture_port():
    return BASE_PORT + FIXTURE_OFFSET


def served_dir():
    """Where steps.serve puts the files the fixture server serves at /served/ (this worktree's state, not the repo)."""
    return os.path.join(HOME, "served")


# ---------------------------------------------------------------- state
@contextlib.contextmanager
def _state_lock(home):
    os.makedirs(home, exist_ok=True)
    with open(f"{home}/state.lock", "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        yield


def load_state(home=None):
    """This worktree's state, or another worktree's when `home` is its folder (the reaper reads those)."""
    try:
        with open(f"{home or HOME}/state.json") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def update_state(change, home=None):
    """Read-modify-write under a lock: commands for different targets may update state at the same time."""
    home = home or HOME
    with _state_lock(home):
        st = load_state(home)
        result = change(st)
        path = f"{home}/state.json"
        tmp = path + ".tmp"
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:   # it holds the runner token
            json.dump(st, f, indent=1)
        os.replace(tmp, path)
        return result


def touch(device):
    """Record that this worktree (at ROOT) is using its `device` simulator now. The reaper reads both: a simulator whose
    worktree is gone, or that nobody used for a while, is deleted by the next command from any worktree (reap.py)."""
    def stamp(st):
        st["root"] = ROOT
        st.setdefault("devices", {}).setdefault(device, {})["lastUsed"] = time.time()
    update_state(stamp)


FEATURE_FLAG_SWIFT = "iOS/LocalPackages/FeatureFlags-iOS/Sources/FeatureFlags/FeatureFlag.swift"


def feature_flags():
    """(every FeatureFlag case name, the ones declared `supportsLocalOverriding: false`), read from this checkout's
    source. The app ignores a `-ff.` override for the second set, so those can't be pinned."""
    import re
    with open(os.path.join(ROOT, FEATURE_FLAG_SWIFT)) as f:
        source = f.read()
    body = source.split("public enum FeatureFlag", 1)[-1].split("\n}", 1)[0]
    names = set(re.findall(r"^\s*case\s+(\w+)\s*$", body, re.M))
    config = source.split("private var config: Config {", 1)[-1]
    fixed, current = set(), []
    for line in config.splitlines():
        case = re.match(r"^\s*case\s+(\.\w+(?:\s*,\s*\.\w+)*)\s*:", line)
        if case:
            current = re.findall(r"\.(\w+)", case.group(1))
        elif re.match(r"^\s*default\s*:", line):
            current = []
        if "supportsLocalOverriding: false" in line:
            fixed.update(current)
    return names, fixed


def flag_problem(flags):
    """Why these flags can't be pinned for a launch, or None."""
    names, fixed = feature_flags()
    unknown, locked = sorted(set(flags) - names), sorted(set(flags) & fixed)
    if unknown:
        return f"not feature flags in this app: {unknown} (see {FEATURE_FLAG_SWIFT})"
    if locked:
        return f"these flags don't support local overrides, so the app would ignore the pin: {locked}"
    return None


def source_stamp():
    """Fingerprint of the app source in this worktree: HEAD plus every uncommitted change outside .claude/ and .agents/
    (where the skills live).
    Recorded when the app is built and compared before a proof, so a proof can't pass against a stale build."""
    scope = ["--", ".", ":(exclude).claude", ":(exclude).agents"]
    head = run(["git", "-C", ROOT, "rev-parse", "HEAD"]).stdout.strip()
    h = hashlib.sha256(head.encode())
    h.update(subprocess.run(["git", "-C", ROOT, "diff", "HEAD", "--binary", *scope], capture_output=True).stdout)
    for path in sorted(run(["git", "-C", ROOT, "ls-files", "--others", "--exclude-standard", *scope]).stdout.splitlines()):
        h.update(path.encode())
        try:
            h.update(sha256(os.path.join(ROOT, path)).encode())
        except OSError:
            pass
    return dict(head=head, stamp=h.hexdigest())


def runner_stamp():
    """Fingerprint of the runner's source (runner/, without Xcode's per-user files), recorded when it's built."""
    h = hashlib.sha256()
    base = os.path.join(SKILL, "runner")
    for top, dirs, files in os.walk(base):
        dirs[:] = sorted(d for d in dirs if d != "xcuserdata" and not d.startswith("."))
        for name in sorted(files):
            path = os.path.join(top, name)
            h.update(os.path.relpath(path, base).encode())
            h.update(sha256(path).encode())
    return h.hexdigest()


def token():
    st = load_state()
    if st.get("token"):
        return st["token"]
    return update_state(lambda s: s.setdefault("token", secrets.token_hex(16)))


def device_token(worktree_token, udid):
    return hmac.digest(worktree_token.encode(), udid.encode(), "sha256").hex()


# ---------------------------------------------------------------- device lock
class DeviceLock:
    """One owner per device in this worktree: a proof or an exploring CLI command. Never broken, never waited on."""

    def __init__(self, device):
        os.makedirs(f"{HOME}/locks", exist_ok=True)
        self.path = f"{HOME}/locks/{device}.lock"
        self.device = device
        self.f = None

    def acquire(self, holder):
        self.f = open(self.path, "a+")
        try:
            fcntl.flock(self.f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            self.f.seek(0)
            who = self.f.read().strip() or "unknown"
            self.f.close()
            self.f = None
            raise Busy(f"{self.device} is busy ({who}). Let that run finish; never delete {self.path}.")
        self.f.seek(0)
        self.f.truncate()
        self.f.write(f"{holder} pid {os.getpid()}\n")
        self.f.flush()
        return self

    def release(self):
        if self.f:
            self.f.close()
            self.f = None

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.release()


# ---------------------------------------------------------------- processes and ports
def port_listening(port, host="127.0.0.1"):
    fam = socket.AF_INET6 if ":" in host else socket.AF_INET
    with socket.socket(fam, socket.SOCK_STREAM) as s:
        s.settimeout(0.3)
        return s.connect_ex((host, port)) == 0


def process_identity(pid):
    """Start time + command of a live pid, or None. Recorded at start and checked before any kill, so a pid that was
    reused by an unrelated process is never signalled."""
    p = run(["ps", "-o", "lstart=,command=", "-p", str(pid)])
    line = p.stdout.strip()
    if p.returncode or not line:
        return None
    return dict(pid=int(pid), lstart=line[:24], command=line[24:].strip()[:300])


def still_ours(recorded):
    now = process_identity(recorded["pid"])
    return bool(now) and now["lstart"] == recorded["lstart"] and now["command"] == recorded["command"]


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()
