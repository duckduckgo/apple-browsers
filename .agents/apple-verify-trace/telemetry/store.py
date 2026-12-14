"""Files in the telemetry state dir, shared by every worktree's commands on this Mac: a lock and atomic JSON."""
import contextlib, fcntl, json, os, tempfile

DEFAULT_HOME = {"ios": "~/.ddg-verify-ios", "macos": "~/.ddg-verify-macos"}
HOME_ENV = {"ios": "VERIFY_IOS_HOME", "macos": "VERIFY_MACOS_HOME"}


def telemetry_dir(skill="ios", home=None, environ=None):
    environ = os.environ if environ is None else environ
    base = home or environ.get(HOME_ENV[skill]) or DEFAULT_HOME[skill]
    return os.path.join(os.path.expanduser(base), "telemetry")


@contextlib.contextmanager
def locked(directory):
    """One writer at a time across processes. Waits: every holder only touches small local files."""
    os.makedirs(directory, exist_ok=True)
    with open(os.path.join(directory, ".lock"), "a") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(f, fcntl.LOCK_UN)


def read_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def write_json(path, value):
    d = os.path.dirname(path)
    os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".tmp-")
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(value, f)
        os.replace(tmp, path)
    except BaseException:
        with contextlib.suppress(OSError):
            os.unlink(tmp)
        raise


def read_lines(path):
    try:
        with open(path) as f:
            return f.read().splitlines()
    except OSError:
        return []


def append_capped(path, line, max_bytes):
    """Append a line; past max_bytes keep the newest half, so the file never grows without bound."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "a") as f:
        f.write(line + "\n")
    try:
        if os.path.getsize(path) > max_bytes:
            lines = read_lines(path)
            keep, size = [], 0
            for ln in reversed(lines):
                size += len(ln) + 1
                if size > max_bytes // 2:
                    break
                keep.append(ln)
            fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp-")
            with os.fdopen(fd, "w") as f:
                f.write("".join(ln + "\n" for ln in reversed(keep)))
            os.replace(tmp, path)
    except OSError:
        pass
