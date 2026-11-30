#!/usr/bin/env python3
"""Write summary.md, the readable record of the agent's run, from Claude's result.json.

Usage: summary_md.py <result.json> <evidence dir> <claude exit code>

summary.md starts with the agent's final message. Later steps add the pull request text and the
changes, and the run details (outcome, turns, cost) are appended last, from run-details.md. The log
gets counts and tool names only; summary.md goes to evidence behind SSO, never the log or job summary
"""

import glob
import json
import os
import sys
from datetime import datetime


def session_stats(path):
    """The model turns (distinct assistant messages) and seconds from first to last entry in one session file, or None
    when it can't be read"""
    turns, stamps = set(), []
    try:
        with open(path, errors="replace") as f:
            for line in f:
                try:
                    entry = json.loads(line)
                except ValueError:
                    continue
                if entry.get("timestamp"):
                    stamps.append(entry["timestamp"])
                msg = entry.get("message")
                if entry.get("type") == "assistant" and isinstance(msg, dict) and msg.get("id"):
                    turns.add(msg["id"])
    except OSError:
        return None
    try:
        times = sorted(datetime.fromisoformat(s.replace("Z", "+00:00")) for s in stamps)
        secs = (times[-1] - times[0]).total_seconds() if times else None
    except ValueError:
        secs = None
    return len(turns), secs


def run_stats(evidence, r):
    """Turns and duration for the whole run. result.json has only the last of the session's results, so once the agent
    waits on a subagent or a wakeup its num_turns and duration_ms cover just the final stretch. The session files that
    transcript_md.py copied to transcript/ cover all of it; without them, fall back to result.json"""
    main_stats = session_stats(os.path.join(evidence, "transcript", "session.jsonl"))
    if not main_stats or not main_stats[0]:
        return f"{r.get('num_turns')}", (r.get("duration_ms") or 0) / 1000
    turns, secs = main_stats
    subs = [s for s in (session_stats(p) for p in glob.glob(os.path.join(evidence, "transcript", "agent-*.jsonl"))) if s]
    if subs:
        turns = f"{turns}, plus {sum(s[0] for s in subs)} in {len(subs)} subagent(s)"
    return f"{turns}", secs if secs is not None else (r.get("duration_ms") or 0) / 1000


def main():
    src, evidence, rc = sys.argv[1:4]
    summary, details = os.path.join(evidence, "summary.md"), os.path.join(evidence, "run-details.md")
    try:
        with open(src) as f:
            r = json.load(f)
    except Exception:
        print("no parsable result")
        with open(summary, "w") as f:
            f.write("# Summary\n\nThe agent wrote no parsable result. See result.json and claude.err.\n")
        with open(details, "w") as f:
            f.write(f"\n## Agent run details\n\nClaude exited with {rc}.\n")
        return

    info = {k: r.get(k) for k in ("subtype", "is_error", "num_turns", "total_cost_usd")}
    # Tool names only, never inputs, so blocked writes show up without leaking plan text
    info["permission_denials"] = sorted({d.get("tool_name", "?") for d in r.get("permission_denials") or []})
    info["models"] = sorted(r.get("modelUsage") or {})
    print(info)

    # Rendered as Markdown; the artifacts viewer sanitizes the HTML it produces
    text = (r.get("result") or "").strip() or "(none)"
    with open(summary, "w") as f:
        f.write(f"# Summary\n\n{text}\n")

    # total_cost_usd already covers the whole run, subagents included
    cost = r.get("total_cost_usd")
    turns, secs = run_stats(evidence, r)
    with open(details, "w") as f:
        f.write("\n".join([
            "", "## Agent run details", "",
            "| | |", "|---|---|",
            f"| Outcome | {r.get('subtype')}{' (error)' if r.get('is_error') else ''}, exit {rc} |",
            f"| Turns | {turns} |",
            f"| Model | {', '.join(info['models']) or '-'} |",
            f"| Cost | {'$%.2f' % cost if cost is not None else '-'} |",
            f"| Duration | {secs // 60:.0f}m {secs % 60:.0f}s |",
            f"| Denied tools | {', '.join(info['permission_denials']) or 'none'} |", "",
        ]))


if __name__ == "__main__":
    main()
