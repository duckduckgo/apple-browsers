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

Checked against Claude Code (desktop, 2026-12) and Codex rollouts on 2026-12-07. Anything unreadable gives None.
"""
import glob, hashlib, json, os, re

from .schema import MODELS

FIELDS = ("input", "output", "cache_read", "cache_write")
_ID = re.compile(r"[0-9A-Za-z_-]{8,64}")
_CLAUDE = re.compile(r"(opus|sonnet|haiku|fable)-(\d)(?:[-.](\d))?")
_GPT = re.compile(r"gpt-(\d)(?:\.(\d))?(?:-([a-z-]+))?")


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


def snapshot(environ):
    """{'key', 'agent', 'totals': {model: [input, output, cache_read, cache_write]}} for the session running this
    command, or None outside an agent or when its log can't be read. key is a digest, kept locally only."""
    codex, claude = environ.get("CODEX_THREAD_ID", ""), environ.get("CLAUDE_CODE_SESSION_ID", "")
    if _ID.fullmatch(codex):   # first: Codex started from Claude Code inherits Claude's session variable
        paths = _codex_paths(environ, codex)
        return _snap("codex", codex, _codex_totals(paths[0])) if paths else None
    if _ID.fullmatch(claude):
        paths = _claude_paths(environ, claude)
        if not paths:
            return None
        return _snap("claude", claude, _claude_totals(paths))
    return None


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


def _snap(agent, session, totals):
    key = hashlib.sha256(f"{agent}\0{session}".encode()).hexdigest()[:24]
    return None if totals is None else dict(key=key, agent=agent, totals=totals)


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


def _lines(path, needles):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if any(n in line for n in needles):
                    try:
                        yield json.loads(line)
                    except ValueError:
                        pass
    except OSError:
        return


def _claude_totals(paths):
    """Across the session's file and its subagents' files: a message id seen in two files is counted once."""
    by_id = {}
    for d in (d for p in paths for d in _lines(p, ('"usage"',))):
        m = d.get("message") if d.get("type") == "assistant" else None
        u = m.get("usage") if isinstance(m, dict) else None
        if not isinstance(u, dict) or m.get("model") in (None, "<synthetic>"):
            continue
        counts = [_int(u.get("input_tokens")), _int(u.get("output_tokens")), _int(u.get("cache_read_input_tokens")),
                  _int(u.get("cache_creation_input_tokens"))]
        key = m.get("id") or id(d)
        was = by_id.get(key, (None, [0] * 4))[1]
        by_id[key] = (model_name(m.get("model")), [max(a, b) for a, b in zip(counts, was)])
    totals = {}
    for model, counts in by_id.values():
        _add(totals, {model: counts})
    return totals


def _codex_totals(path):
    totals, model, prev = {}, "other", [0] * 4
    for d in _lines(path, ('"turn_context"', '"token_count"')):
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
    return totals


def _add(totals, more):
    for model, counts in (more or {}).items():
        cur = totals.setdefault(model, [0] * 4)
        for i, n in enumerate(counts):
            cur[i] += n


def _int(v):
    return v if isinstance(v, int) and not isinstance(v, bool) and v > 0 else 0
