"""Trace of one verify run: an append-only `trace.jsonl` of spans, decisions and counters, plus a registry of runs.

Shared by the Apple verify skills (verify-ios today). It only records: nothing here sends anything anywhere.

Line format (v1), one JSON object per line:
  {"v":1,"ev":"start","id":"a1f3.17","parent":"a1f3.4","t":1795337820.611,"layer":"process","name":"simctl boot",
   "attrs":{"cmd":["xcrun","simctl","boot","68E7…"]}}
  {"v":1,"ev":"end","id":"a1f3.17","t":1795337842.020,"ok":true,"attrs":{"exit":0}}
  {"v":1,"ev":"decision","id":"a1f3.9","parent":"a1f3.4","t":…,"name":"simulator","by":"harness","in":"…",
   "options":["adopt","create"],"chose":"create","out":"…"}
  {"v":1,"ev":"count","id":"a1f3.12","parent":"a1f3.4","t":…,"name":"ambiguous","attrs":{…}}
Layers: cli, harness, proof, step, device, driver, runner, process, vm. A span's `attrs.stage` names the stage its own
time counts toward (see summarize); a span without one counts toward its nearest staged ancestor's.

Every start gets an end: `span` writes it on return, on any exception and on Ctrl-C (BaseException), and `close`
ends whatever is still open. A run that dies hard leaves its open spans visible, which is the point.

Context across processes: `child_env()` gives VERIFY_TRACE (the file) and VERIFY_TRACE_PARENT (the current span);
`Trace.from_env()` in the child appends to the same file under that parent.

Registry: `<APPLE_VERIFY_HOME or ~/.ddg-apple-verify>/runs/active/<run>.json` while a run is going, moved to
`runs/done/` when it ends (`register` / `finish`). A reader that finds an active entry whose pid is gone can call the
run abandoned.
"""
import contextlib, functools, itertools, json, os, secrets, time

V = 1
CAP = 600   # characters kept per string attribute: big outputs are linked by path, never copied in
ENV_FILE, ENV_PARENT = "VERIFY_TRACE", "VERIFY_TRACE_PARENT"
STAGES = ("setup", "boot", "install", "launch", "drive", "evidence", "cleanup")
COUNTERS = ("element_not_found", "ambiguous", "no_change", "unsupported", "unverified", "raw_action", "step_call")
SLOW_PROCESS_SECS = 60


def _cap(v, depth=0):
    if isinstance(v, str):
        return v if len(v) <= CAP else v[:CAP] + "…"
    if isinstance(v, (int, float, bool)) or v is None:
        return v
    if depth > 4:
        return _cap(str(v))
    if isinstance(v, dict):
        return {str(k): _cap(x, depth + 1) for k, x in list(v.items())[:50]}
    if isinstance(v, (list, tuple, set)):
        return [_cap(x, depth + 1) for x in list(v)[:50]]
    return _cap(str(v))


class Trace:
    """One trace file. Writes go straight to the file (O_APPEND, one write per line), so a reader sees every line as
    soon as it is written and a crash loses nothing already recorded."""

    def __init__(self, path, parent=None):
        self.path = path
        try:   # a trace that can't be opened records nothing; it must never stop the run it traces
            os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
            self.fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        except OSError:
            self.fd = None
        self.prefix = secrets.token_hex(2)
        self.seq = itertools.count(1)
        self.base_parent = parent
        self.stack = []   # open span ids, innermost last: (id, layer)

    @classmethod
    def from_env(cls):
        """The trace a parent process passed down, or None."""
        path = os.environ.get(ENV_FILE)
        return cls(path, os.environ.get(ENV_PARENT) or None) if path else None

    def _write(self, line):
        if self.fd is None:
            return
        line = {"v": V, **line}
        try:
            os.write(self.fd, (json.dumps(line, default=str, ensure_ascii=False) + "\n").encode())
        except OSError:
            pass   # tracing never breaks the run it watches

    def _parent(self):
        return self.stack[-1][0] if self.stack else self.base_parent

    def start(self, layer, name, attrs=None):
        sid = f"{self.prefix}.{next(self.seq)}"
        parent = self._parent()
        self.stack.append((sid, layer))   # before the write: an interrupt after it still leaves the span to close
        self._write(dict(ev="start", id=sid, parent=parent, t=round(time.time(), 3), layer=layer, name=name,
                         attrs=_cap(attrs or {})))
        return sid

    def end(self, sid, ok=True, attrs=None):
        """End `sid` and any span opened inside it that is still open (they end first, marked abandoned)."""
        ids = [s for s, _ in self.stack]
        if sid in ids:
            while self.stack and self.stack[-1][0] != sid:
                inner = self.stack.pop()[0]
                self._write(dict(ev="end", id=inner, t=round(time.time(), 3), ok=False, attrs={"abandoned": True}))
            self.stack.pop()
        self._write(dict(ev="end", id=sid, t=round(time.time(), 3), ok=bool(ok), attrs=_cap(attrs or {})))

    @contextlib.contextmanager
    def span(self, layer, name, **attrs):
        """A step: yields a dict; whatever the body puts in it goes on the end line."""
        sid = self.start(layer, name, attrs)
        out, ok = {}, False
        try:
            yield out
            ok = out.pop("_ok", True)
        except BaseException as e:   # Ctrl-C too: the end line is the whole point
            out["error"] = f"{type(e).__name__}: {e}"
            raise
        finally:
            self.end(sid, ok, out)

    def decision(self, name, chose, by="harness", in_=None, options=None, out=None):
        self._write(dict(ev="decision", id=f"{self.prefix}.{next(self.seq)}", parent=self._parent(), t=round(time.time(), 3),
                         name=name, by=by, **({"in": _cap(in_)} if in_ is not None else {}),
                         **({"options": list(options)} if options else {}), chose=chose,
                         **({"out": _cap(out)} if out is not None else {})))

    def count(self, name, **attrs):
        self._write(dict(ev="count", id=f"{self.prefix}.{next(self.seq)}", parent=self._parent(), t=round(time.time(), 3),
                         name=name, attrs=_cap(attrs)))

    def inside(self, layer):
        return any(lay == layer for _, lay in self.stack)

    def child_env(self):
        return {ENV_FILE: os.path.abspath(self.path), **({ENV_PARENT: self._parent()} if self._parent() else {})}

    def close(self):
        """End everything still open (innermost first), then stop writing."""
        while self.stack:
            sid = self.stack[-1][0]
            self.end(sid, False, {"abandoned": True})
        if self.fd is not None:
            os.close(self.fd)
            self.fd = None


# ---------------------------------------------------------------- the active trace of this process
_active = []


def current():
    return _active[-1] if _active else None


@contextlib.contextmanager
def activate(path, layer="harness", name="run", **attrs):
    """Open a trace at `path`, make it this process's current one, and wrap the body in one root span."""
    tr = Trace(path)
    _active.append(tr)
    try:
        with tr.span(layer, name, **attrs) as out:
            yield out
    finally:
        _active.remove(tr)
        tr.close()


@contextlib.contextmanager
def span(layer, name, **attrs):
    """A span in the current trace; without one, does nothing (yields a throwaway dict)."""
    tr = current()
    if tr is None:
        yield {}
        return
    with tr.span(layer, name, **attrs) as out:
        yield out


def traced(layer, name=None, attrs=None):
    """Decorator: run the function inside a span. `attrs(*args, **kw)` returns start attributes."""
    def wrap(fn):
        label = name or fn.__name__

        @functools.wraps(fn)
        def inner(*args, **kw):
            if current() is None:
                return fn(*args, **kw)
            with span(layer, label, **(attrs(*args, **kw) if attrs else {})):
                return fn(*args, **kw)
        inner.__wrapped_trace__ = True
        return inner
    return wrap


def decision(name, chose, **kw):
    tr = current()
    if tr:
        tr.decision(name, chose, **kw)


def count(name, **attrs):
    tr = current()
    if tr:
        tr.count(name, **attrs)


def inside(layer):
    tr = current()
    return bool(tr) and tr.inside(layer)


def child_env():
    tr = current()
    return tr.child_env() if tr else {}


# ---------------------------------------------------------------- registry
def runs_dir():
    return os.path.join(os.path.expanduser(os.environ.get("APPLE_VERIFY_HOME", "~/.ddg-apple-verify")), "runs")


def _write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.{os.getpid()}.tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=1)
    os.replace(tmp, path)


def register(skill, worktree, attempt, traces, proof=None, devices=None):
    """Record a run as active; returns its entry path. Never raises: a registry problem never stops a run."""
    run = os.path.basename(attempt.rstrip("/"))
    path = os.path.join(runs_dir(), "active", f"{run}.json")
    try:
        _write_json(path, dict(skill=skill, worktree=worktree, attempt=attempt, traces=traces, pid=os.getpid(),
                               started=time.time(), proof=proof, devices=devices or []))
        _prune(os.path.join(runs_dir(), "done"))
    except OSError:
        pass
    return path


def finish(entry, status=None):
    """Move a run's entry to done/, with when it finished and how."""
    try:
        with open(entry) as f:
            data = json.load(f)
        data.update(finished=time.time(), status=status)
        _write_json(os.path.join(runs_dir(), "done", os.path.basename(entry)), data)
        os.remove(entry)
    except (OSError, ValueError):
        pass


def _prune(done, keep_days=30):
    if not os.path.isdir(done):
        return
    cutoff = time.time() - keep_days * 86400
    for name in os.listdir(done):
        p = os.path.join(done, name)
        try:
            if os.path.getmtime(p) < cutoff:
                os.remove(p)
        except OSError:
            pass


# ---------------------------------------------------------------- reading
def read(path):
    """The trace's lines; a torn last line (the run was killed mid-write) is skipped."""
    out = []
    with open(path) as f:
        for line in f:
            try:
                out.append(json.loads(line))
            except ValueError:
                continue
    return out


def spans(lines):
    """{id: span} with start/end times, parent, layer, name, attrs (start's, then end's merged as `end_attrs`)."""
    out = {}
    for ln in lines:
        if ln.get("ev") == "start":
            out[ln["id"]] = dict(id=ln["id"], parent=ln.get("parent"), layer=ln.get("layer"), name=ln.get("name"),
                                 attrs=ln.get("attrs") or {}, start=ln["t"], end=None, ok=None, end_attrs={})
        elif ln.get("ev") == "end" and ln.get("id") in out:
            s = out[ln["id"]]
            s.update(end=ln["t"], ok=ln.get("ok"), end_attrs=ln.get("attrs") or {})
    return out


def _union(intervals):
    total, cur_s, cur_e = 0.0, None, None
    for s, e in sorted(intervals):
        if cur_e is None or s > cur_e:
            if cur_e is not None:
                total += cur_e - cur_s
            cur_s, cur_e = s, e
        else:
            cur_e = max(cur_e, e)
    if cur_e is not None:
        total += cur_e - cur_s
    return total


def summarize(trace_path):
    """Stage seconds and gap counters for one traced run (one device run for verify-ios).

    Each span's own time (its duration minus the time its children cover) counts toward its stage: its `stage`
    attribute, or its nearest staged ancestor's. The root span's own time is `unlogged_secs`: time inside the run
    that no span below it covers. Spans with no staged ancestor count as `other_secs`. So the stages, other and
    unlogged add up to `total_secs`. A span still open at the end of the file is cut at the file's last timestamp and
    counted in `open_spans`.
    """
    lines = read(trace_path)
    all_spans = spans(lines)
    last_t = max((ln.get("t", 0) for ln in lines), default=0)
    open_spans = [s for s in all_spans.values() if s["end"] is None]
    for s in open_spans:
        s["end"] = last_t
    children = {}
    for s in all_spans.values():
        children.setdefault(s["parent"], []).append(s)
    roots = [s for s in all_spans.values() if s["parent"] not in all_spans]
    root = roots[0] if roots else None

    secs = {k: 0.0 for k in STAGES}
    other = unlogged = 0.0

    def walk(s, stage):
        nonlocal other, unlogged
        stage = s["attrs"].get("stage") or stage
        kids = children.get(s["id"], [])
        covered = _union([(max(k["start"], s["start"]), min(k["end"], s["end"])) for k in kids if k["end"] > s["start"]
                          and k["start"] < s["end"]])
        own = max(0.0, (s["end"] - s["start"]) - covered)
        if s is root:
            unlogged += own
        elif stage in secs:
            secs[stage] += own
        else:
            other += own
        for k in kids:
            walk(k, stage)

    if root:
        walk(root, None)
    counts = {k: 0 for k in COUNTERS}
    for ln in lines:
        if ln.get("ev") == "count":
            counts[ln["name"]] = counts.get(ln["name"], 0) + 1
    steps = [s for s in all_spans.values() if s["layer"] == "step"]
    out = {f"{k}_secs": round(v, 1) for k, v in secs.items()}
    out.update(total_secs=round(root["end"] - root["start"], 1) if root else 0.0, other_secs=round(other, 1),
               unlogged_secs=round(unlogged, 1), **counts,
               slow_processes=sum(1 for s in all_spans.values()
                                  if s["layer"] == "process" and s["end"] - s["start"] > SLOW_PROCESS_SECS),
               maps=sorted({s["attrs"]["map"] for s in steps if s["attrs"].get("map")}),
               steps_without_map=sum(1 for s in steps if not s["attrs"].get("map")),
               open_spans=len(open_spans), complete=bool(root) and not open_spans,
               status=(root or {}).get("end_attrs", {}).get("status"))
    return out


if __name__ == "__main__":
    import sys
    for p in sys.argv[1:] or ["trace.jsonl"]:
        print(json.dumps(summarize(p), indent=1))
