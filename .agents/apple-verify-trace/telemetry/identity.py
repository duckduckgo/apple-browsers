"""Who sent an event, as little as that can be said: a random id that rotates every ISO week, coarse machine buckets,
and what started the command.

invoked_by checks, in order (each var was checked on 2026-12-06):
- ci: CI=true or GITHUB_ACTIONS=true.
- an explicit VERIFY_INVOKED_BY=<enum value>, for a caller that knows better (dstack can set it; see below).
- codex: CODEX_SANDBOX (set by the Codex CLI for the commands it runs), CODEX_THREAD_ID or CODEX_CI. Not CODEX_HOME
  or CODEX_COMPANION_*: Claude Code's Codex plugin exports those into Claude's own shell.
- claude: CLAUDECODE=1 or CLAUDE_CODE_ENTRYPOINT.
- terminal: anything else.
dstack has no reliable signal: the auto plugin (ddg-auto, 1.4.0) reads DDG_AUTO_HOME / DDG_AUTO_AUDIT_ROOT from the
user's environment but never exports a variable into the shells it runs, so a dstack run looks like `claude`.
Until it exports one, it can set VERIFY_INVOKED_BY=dstack.
"""
import datetime, os, platform, plistlib, re, secrets, subprocess, time

from . import store

INVOKERS = ("dstack", "claude", "codex", "terminal", "ci")


def week(now=None):
    y, w, _ = datetime.datetime.fromtimestamp(now if now is not None else time.time(), datetime.timezone.utc).isocalendar()
    return f"{y}-W{w:02d}"


def engineer_id(directory, now=None):
    """A random id for this ISO week; a new week gets a new id, with nothing linking it to the last one."""
    path = os.path.join(directory, "engineer.json")
    wk = week(now)
    with store.locked(directory):
        cur = store.read_json(path, {})
        if cur.get("week") == wk and re.fullmatch(r"[0-9a-f]{16}", str(cur.get("id", ""))):
            return cur["id"]
        new = dict(week=wk, id=secrets.token_hex(8))
        store.write_json(path, new)
        return new["id"]


def invoked_by(environ=None):
    e = os.environ if environ is None else environ
    if e.get("CI", "").lower() in ("true", "1") or e.get("GITHUB_ACTIONS", "").lower() == "true":
        return "ci"
    if e.get("VERIFY_INVOKED_BY") in INVOKERS:
        return e["VERIFY_INVOKED_BY"]
    if e.get("CODEX_SANDBOX") or e.get("CODEX_THREAD_ID") or e.get("CODEX_CI"):
        return "codex"
    if e.get("CLAUDECODE") == "1" or e.get("CLAUDE_CODE_ENTRYPOINT"):
        return "claude"
    return "terminal"


def remote(environ=None):
    e = os.environ if environ is None else environ
    return 1 if e.get("SSH_CONNECTION") or e.get("SSH_TTY") else 0


def chip_family(brand):
    """'Apple M3 Pro' -> m3; any Intel -> intel. Never the model or variant."""
    brand = brand or ""
    m = re.search(r"\bApple M(\d+)\b", brand)
    if m:
        return f"m{m.group(1)}" if 1 <= int(m.group(1)) <= 6 else "other"
    return "intel" if "Intel" in brand else "other"


def ram_bucket(nbytes):
    gb = (nbytes or 0) / 2**30
    if gb <= 0:
        return None
    for limit, name in ((8, "le8"), (16, "16"), (24, "24"), (36, "32"), (48, "48"), (64, "64"), (96, "96")):
        if gb <= limit + 0.5:
            return name
    return "128plus"


def _sysctl(name):
    try:
        return subprocess.run(["/usr/sbin/sysctl", "-n", name], capture_output=True, text=True, timeout=2).stdout.strip()
    except Exception:
        return ""


def _xcode_major(environ):
    dev = environ.get("DEVELOPER_DIR")
    if not dev:
        try:
            dev = subprocess.run(["/usr/bin/xcode-select", "-p"], capture_output=True, text=True, timeout=2).stdout.strip()
        except Exception:
            return None
    try:   # .../Xcode.app/Contents/Developer -> .../Xcode.app/Contents/Info.plist; no xcodebuild (it can be slow)
        with open(os.path.join(os.path.dirname(dev), "Info.plist"), "rb") as f:
            return int(str(plistlib.load(f)["CFBundleShortVersionString"]).split(".")[0])
    except Exception:
        return None


def machine(environ=None):
    """Coarse buckets only. Any value it can't read is left out."""
    e = os.environ if environ is None else environ
    out = dict(chip=chip_family(_sysctl("machdep.cpu.brand_string")))
    try:
        out["ram"] = ram_bucket(int(_sysctl("hw.memsize") or 0))
    except ValueError:
        pass
    try:
        out["macos"] = int(platform.mac_ver()[0].split(".")[0])
    except (ValueError, IndexError):
        pass
    out["xcode"] = _xcode_major(e)
    return {k: v for k, v in out.items() if v is not None}
