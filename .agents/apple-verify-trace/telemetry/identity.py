"""What started the command and on which toolchain, never who ran it. No id, stored or sent: distinct machines per
week are counted from `first_this_week`, set on the first event this state dir sends in each ISO week. The only state
behind it is that week's name (week.json). The engineer.json of earlier versions, a weekly random id, is deleted.

The only machine fact sent is the Xcode major version, read from the selected Xcode's Info.plist.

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
import contextlib, datetime, os, plistlib, subprocess, time

from . import store

INVOKERS = ("dstack", "claude", "codex", "terminal", "ci")


def week(now=None):
    y, w, _ = datetime.datetime.fromtimestamp(now if now is not None else time.time(), datetime.timezone.utc).isocalendar()
    return f"{y}-W{w:02d}"


def first_this_week(directory, now=None):
    """1 for the first call in an ISO week, None after it. Stores only the week's name; removes any old engineer.json."""
    path = os.path.join(directory, "week.json")
    wk = week(now)
    with store.locked(directory):
        with contextlib.suppress(OSError):
            os.unlink(os.path.join(directory, "engineer.json"))
        if store.read_json(path, {}).get("week") == wk:
            return None
        store.write_json(path, dict(week=wk))
        return 1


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


def toolchain(environ=None):
    """The Xcode major version, or {} when it can't be read."""
    x = _xcode_major(os.environ if environ is None else environ)
    return {} if x is None else dict(xcode=x)
