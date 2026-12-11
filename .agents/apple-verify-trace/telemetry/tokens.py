"""Token counts and model of the agent session that ran a command, read from that agent's own local log.

A flow records, per agent session, the session's running totals when the flow first saw it and when it last saw it;
the difference is what that session spent during the verification. Only per-model sums of four counts are kept:
input (not cached), output, cache read and cache write. Nothing else is taken from a log line: no message text,
no tool calls, no ids. Lines are filtered by a substring before they are parsed, so most are never decoded.

- Claude Code: CLAUDE_CODE_SESSION_ID names <config>/projects/*/<session>.jsonl (config is CLAUDE_CONFIG_DIR or
  ~/.claude), plus its subagents/*.jsonl. Each assistant message carries message.usage and message.model; one message
  is written once per content block, so counts are taken once per message id (the largest seen), across all files.
- Codex: CODEX_THREAD_ID names <codex home>/sessions/YYYY/MM/DD/rollout-*-<thread>.jsonl (CODEX_HOME, ~/.codex or
  ~/.codex-enterprise). token_count events carry the thread's running total; each increase is charged to the model of
  the latest turn_context. Codex counts cache reads and cache writes inside input_tokens, so both are subtracted.
  Its session_meta line, which names the account, is never parsed.

Reads are incremental and streamed: with a cache dir, each session keeps where it stopped in each file and the sums so
far, so a command parses only the lines written since the session's previous verify command. A file that shrank, was
replaced or was rewritten (the last line read before changed) is read again from the start. The cache, owner
only, holds digests of paths and message ids, never the ids or paths themselves.

Checked against Claude Code (desktop, 2026-12) and Codex rollouts on 2026-12-07. Anything unreadable gives None.
"""
import glob, hashlib, json, os, re, time

from .schema import MODELS
from .store import write_json

FIELDS = ("input", "output", "cache_read", "cache_write")
_ID = re.compile(r"[0-9A-Za-z_-]{8,64}")
_CLAUDE = re.compile(r"(opus|sonnet|haiku|fable)-(\d)(?:[-.](\d))?")
_GPT = re.compile(r"gpt-(\d)(?:\.(\d))?(?:-([a-z-]+))?")
MAX_IDS = 20_000   # Claude message ids kept with their counts; older ones are folded into the sums, digest kept
TAIL = 1 << 20     # at most this much of the last line read must be unchanged to resume after it
CACHE_DAYS = 7     # a session cache unused this long is deleted


def model_name(raw):
    """A model id → one of schema.MODELS: 'claude-opus-5-5[1m]' → 'opus-5.5', 'gpt-6.2-sol' → 'gpt-6.2-sol'.
    Anything else is 'other'."""
    m = str(raw or "").lower().split("[", 1)[0].strip()
    m = re.sub(r"-\d{8}$", "", m.removeprefix("claude-"))
    c = _CLAUDE.fullmatch(m)
    if c:
        name = f"{c[1]}-{c[2]}" + (f".{c[3]}" if c[3] else "")
    else:
        g = _GPT.fullmatch(m)
        name = (f"gpt-{g[1]}" + (f".{g[2]}" if g[2] else "") + (f"-{g[3]}" if g[3] else "")) if g else "other"
    return name if name in MODELS else "other"


def snapshot(environ, cache_dir=None):
    """{'key', 'agent', 'totals': {model: [input, output, cache_read, cache_write]}} for the session running this
    command, or None outside an agent or when its log can't be read. key is a digest, kept locally only. With
    cache_dir, the read resumes where this session's previous one stopped."""
    codex, claude = environ.get("CODEX_THREAD_ID", ""), environ.get("CLAUDE_CODE_SESSION_ID", "")
    if _ID.fullmatch(codex):   # first: Codex started from Claude Code inherits Claude's session variable
        agent, session, paths, read = "codex", codex, _codex_paths(environ, codex)[:1], _codex_read
    elif _ID.fullmatch(claude):
        agent, session, paths, read = "claude", claude, _claude_paths(environ, claude), _claude_read
    else:
        return None
    if not paths:
        return None
    key = hashlib.sha256(f"{agent}\0{session}".encode()).hexdigest()[:24]
    cache = _load(cache_dir, key)
    totals = read(paths, cache)
    _save(cache_dir, key, cache)
    return dict(key=key, agent=agent, totals=totals)


def delta(base, last, monotonic=False):
    """Per model, last − base, never below 0. A count below its base is a log rewritten under us, which restarts at 0
    (then last counts whole), or with monotonic an older snapshot than the base (then it counts nothing)."""
    out = {}
    for model, now in (last or {}).items():
        was = (base or {}).get(model, [0] * 4)
        d = [n - w if n >= w else 0 if monotonic else n for n, w in zip(now, was)]
        if any(d):
            out[model] = d
    return out


def _claude_paths(environ, session):
    root = environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    main = sorted(glob.glob(os.path.join(root, "projects", "*", session + ".jsonl")))
    subs = sorted(glob.glob(os.path.join(root, "projects", "*", session, "subagents", "*.jsonl")))
    return main[:1] + subs if main else []


def _codex_paths(environ, thread):
    roots = [environ.get("CODEX_HOME"), os.path.expanduser("~/.codex"), os.path.expanduser("~/.codex-enterprise")]
    for root in filter(None, roots):
        hits = sorted(glob.glob(os.path.join(root, "sessions", "*", "*", "*", f"rollout-*-{thread}.jsonl")))
        if hits:
            return hits[-1:]
    return []


def _digest(text):
    return hashlib.sha256(text.encode("utf-8", "replace")).hexdigest()[:16]


def _resumable(path, entry):
    """Whether a file can be read on from its saved [ident, offset, n, digest of the n bytes before offset]: the end
    of the last line read, which carries its own ids and time, so a rewrite of the same size still shows."""
    if not entry:
        return True
    try:
        st = os.stat(path)
        ident, offset, n, tail = entry
        if f"{st.st_dev}:{st.st_ino}" != ident or st.st_size < offset or not 0 <= n <= min(offset, TAIL):
            return False
        with open(path, "rb") as f:
            f.seek(offset - n)
            return hashlib.sha256(f.read(n)).hexdigest()[:16] == tail
    except (OSError, ValueError, TypeError):
        return False


def _stream(path, files, needles):
    """Decoded dict lines of path containing a needle, one at a time, from its saved offset. Only whole lines are
    consumed; the saved offset moves once the file is read to its end."""
    entry = files.get(_digest(path))
    try:
        st = os.stat(path)
        with open(path, "rb") as f:
            offset, n = (entry[1], entry[2]) if entry else (0, 0)
            f.seek(offset - n)
            tail = f.read(n)
            for raw in iter(f.readline, b""):
                if not raw.endswith(b"\n"):
                    break   # still being written: left for the next read
                offset, tail = offset + len(raw), raw[-TAIL:]
                line = raw.decode("utf-8", "replace")
                if not any(n in line for n in needles):
                    continue
                try:
                    d = json.loads(line)
                except ValueError:
                    continue
                if isinstance(d, dict):
                    yield d
    except OSError:
        return
    files[_digest(path)] = [f"{st.st_dev}:{st.st_ino}", offset, len(tail), hashlib.sha256(tail).hexdigest()[:16]]


def _start(cache, paths):
    """Drops the cache unless every file can be read on from where it stopped."""
    files = cache.get("files") if isinstance(cache.get("files"), dict) else {}
    if cache.get("v") != 3 or not all(_resumable(p, files.get(_digest(p))) for p in paths):
        cache.clear()
    cache["v"] = 3
    return cache.setdefault("files", {})


def _claude_read(paths, cache):
    """Across the session's file and its subagents' files: a message id seen in two files is counted once, at the
    largest counts any of its lines carry."""
    files = _start(cache, paths)
    ids, base, gone = cache.setdefault("ids", {}), cache.setdefault("base", {}), set(cache.get("gone", ()))
    for d in (d for p in paths for d in _stream(p, files, ('"usage"',))):
        m = d.get("message") if d.get("type") == "assistant" else None
        u = m.get("usage") if isinstance(m, dict) else None
        if not isinstance(u, dict) or m.get("model") in (None, "<synthetic>"):
            continue
        counts = [_int(u.get("input_tokens")), _int(u.get("output_tokens")), _int(u.get("cache_read_input_tokens")),
                  _int(u.get("cache_creation_input_tokens"))]
        model = model_name(m.get("model"))
        if not isinstance(m.get("id"), str):
            _add(base, {model: counts})
            continue
        mid = _digest(m["id"])
        if mid in gone:
            continue   # folded into base long ago: counted once already
        was = ids.pop(mid, [model, 0, 0, 0, 0])
        ids[mid] = [was[0]] + [max(a, b) for a, b in zip(counts, was[1:])]   # re-inserted: newest last
    while len(ids) > MAX_IDS:
        oldest = next(iter(ids))
        model, *counts = ids.pop(oldest)
        _add(base, {model: counts})
        gone.add(oldest)
    cache["gone"] = sorted(gone)
    totals = {m: list(c) for m, c in base.items()}
    for model, *counts in ids.values():
        _add(totals, {model: counts})
    return totals


def _codex_read(paths, cache):
    path = paths[0]
    if set(cache.get("files") or {}) - {_digest(path)}:   # a newer rollout of the thread: its totals start over
        cache.clear()
    files = _start(cache, paths)
    totals, model = cache.setdefault("totals", {}), cache.get("model", "other")
    prev = cache.get("prev", [0] * 4)
    for d in _stream(path, files, ('"turn_context"', '"token_count"')):
        if d.get("type") == "session_meta":
            continue
        p = d.get("payload") if isinstance(d.get("payload"), dict) else {}
        if d.get("type") == "turn_context":
            model = model_name(p.get("model"))
        elif p.get("type") == "token_count" and isinstance(p.get("info"), dict):
            t = p["info"].get("total_token_usage")
            if not isinstance(t, dict):
                continue
            cached, written = _int(t.get("cached_input_tokens")), _int(t.get("cache_write_input_tokens"))
            now = [max(0, _int(t.get("input_tokens")) - cached - written), _int(t.get("output_tokens")), cached, written]
            _add(totals, {model: [n - w if n >= w else n for n, w in zip(now, prev)]})
            prev = now
    cache["model"], cache["prev"] = model, prev
    return {m: list(c) for m, c in totals.items()}


def _cache_path(cache_dir, key):
    return os.path.join(cache_dir, "tokens", key + ".json") if cache_dir else None


def _load(cache_dir, key):
    try:
        with open(_cache_path(cache_dir, key)) as f:
            cache = json.load(f)
        return cache if isinstance(cache, dict) else {}
    except (OSError, ValueError, TypeError):
        return {}


def _save(cache_dir, key, cache):
    """Written whole (owner only) and renamed into place, so a reader sees one consistent read; a lost race only costs
    a re-read. Prunes other sessions' caches unused for CACHE_DAYS."""
    path = _cache_path(cache_dir, key)
    if not path:
        return
    try:
        write_json(path, cache)
        cutoff = time.time() - CACHE_DAYS * 86400
        for other in glob.glob(os.path.join(os.path.dirname(path), "*.json")):
            if os.path.getmtime(other) < cutoff:
                os.remove(other)
    except OSError:
        pass


def _add(totals, more):
    for model, counts in (more or {}).items():
        cur = totals.setdefault(model, [0] * 4)
        for i, n in enumerate(counts):
            cur[i] += n


def _int(v):
    return v if isinstance(v, int) and not isinstance(v, bool) and v > 0 else 0
