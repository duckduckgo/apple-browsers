"""The local flow store: one verification (one proof name in one worktree) from its first command to its last attempt.

What changed between attempts is worked out here from the proof hash and the app build fingerprint, which never
leave this file; only the comparison is sent. A flow idle for more than IDLE_S is closed by the next call to the
store, from any worktree, and turned into the params of one `flow` event.

Transition of an attempt, from the last attempt before it that reached a verdict (pass or fail): an infra error or
a busy device in between (a stale-build refusal, say) says nothing about the proof or the app, so it is skipped.
  first        no verdict before it
  after_pass   the one before passed
  app_change   only the build fingerprint changed (after a fail: an issue found in the product)
  proof_edit   only the proof changed (after a fail: the proof was wrong)
  both         both changed
  retry        nothing changed
Flake: an earlier attempt with the same proof hash and build fingerprint reached the other verdict (pass vs fail).

Tokens: each command passes a snapshot of its agent session's running totals (tokens.snapshot). The flow keeps the
first and the latest per session, under a digest of the session; at close the difference per model becomes one
`tokens` event each.
"""
import hashlib, os, time

from . import store, tokens as tokens_mod

IDLE_S = 2 * 3600
MAX_FLOWS = 200
MAX_SESSIONS = 20   # agent sessions remembered per flow
VERDICTS = ("pass", "fail")
INFRA = ("error", "busy")
GAP_KEYS = ("not_found", "ambiguous", "no_change", "unsupported", "unverified", "raw_locator", "steps_calls",
            "live_declared", "live_undeclared")


def digest(*parts):
    return hashlib.sha256("\0".join(str(p) for p in parts).encode()).hexdigest()[:24]


def proof_hash(path):
    """The proof file's content hash, or None if it can't be read. Local only."""
    try:
        with open(path, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()[:24]
    except OSError:
        return None


def transition(prev, proof_h, build_fp):
    if prev is None:
        return "first"
    if prev["outcome"] == "pass":
        return "after_pass"
    proof_changed, app_changed = prev["h"] != proof_h, prev["fp"] != build_fp
    if proof_changed and app_changed:
        return "both"
    return "app_change" if app_changed else "proof_edit" if proof_changed else "retry"


def end_state(flow):
    attempts = flow.get("attempts", [])
    verdicts = [a for a in attempts if a["outcome"] in VERDICTS]
    if not attempts:
        return "abandoned"
    if not verdicts or verdicts[-1]["outcome"] != "pass":
        return "not_verified"
    if all(a["outcome"] == "pass" for a in verdicts):
        return "verified_first_try"   # passing again later (a rebuild, a re-run) changes nothing
    fixes = {a["transition"] for a in verdicts}
    if fixes & {"app_change", "both"}:
        return "verified_after_app_fix"
    if "proof_edit" in fixes:
        return "verified_after_proof_fixes"
    return "verified_after_retry"


STATUS = dict(verified_first_try="success", verified_after_app_fix="success", verified_after_proof_fixes="success",
              verified_after_retry="success", not_verified="failure", abandoned="abandoned")


def flow_params(flow, reason):
    state = end_state(flow)
    last_attempt = flow["attempts"][-1]["t"] if flow.get("attempts") else flow["last"]
    c = flow["counts"]
    return dict(
        test=int(bool(flow.get("test"))),   # whoever closes it: a selftest's flow stays a test, a real one stays real
        status=STATUS[state], end_state=state, reason=reason,
        attempts=len(flow.get("attempts", [])), checks=c.get("check", 0), explores=c.get("explore", 0),
        proof_edits=c.get("proof_edits", 0), app_rebuilds=c.get("app_rebuilds", 0),
        plain_retries=c.get("plain_retries", 0), flakes=c.get("flakes", 0), infra_errors=c.get("infra_errors", 0),
        base_reproduced=c.get("base_reproduced", 0),
        wall_s=max(0, last_attempt - flow["started"]), active_s=flow.get("active_s", 0),
        devices=sorted(flow.get("devices", [])) or None, maps=flow.get("maps", 0), no_map=int(flow.get("no_map", False)),
        tokens_tracked=int(bool(flow.get("tok"))), _tokens=token_params(flow),
        **{k: flow.get("gaps", {}).get(k, 0) for k in GAP_KEYS})


def token_params(flow):
    """One dict per (agent, model) the flow's sessions used: thousands of tokens of each kind, rounded."""
    spent = {}
    for s in (flow.get("tok") or {}).values():
        for model, d in tokens_mod.delta(s.get("base"), s.get("last")).items():
            cur = spent.setdefault((s.get("agent"), model), [0] * 4)
            for i, n in enumerate(d):
                cur[i] += n
    return [dict(agent=agent, model=model, **{f"{k}_k": int(round(n / 1000)) for k, n in zip(tokens_mod.FIELDS, d)})
            for (agent, model), d in sorted(spent.items(), key=lambda kv: (str(kv[0][0]), kv[0][1]))]


class FlowStore:
    def __init__(self, directory, now=None, idle_s=IDLE_S):
        self.dir = directory
        self.path = os.path.join(directory, "flows.json")
        self.now = now or time.time
        self.idle_s = idle_s

    # Every public call closes idle flows first and returns their `flow` params (the caller sends them).

    def note(self, worktree, proof, kind, active_s=0, test=False, tokens=None):
        """A command in a flow: kind is new_proof, check or explore. With proof=None (explore commands name no
        proof), it counts toward this worktree's most recently active flow, if there is one."""
        with store.locked(self.dir):
            flows, closed = self._load_and_close()
            key = self._key(flows, worktree, proof)
            if key:
                f = flows.setdefault(key, self._new(worktree, active_s))
                f["counts"][kind] = f["counts"].get(kind, 0) + 1
                f["test"] = bool(f.get("test")) or bool(test)
                self._touch(f, active_s, tokens)
            self._save(flows)
            return closed

    def record_attempt(self, worktree, proof, proof_h, build_fp, outcome, devices=(), gaps=None, active_s=0,
                       base_reproduced=False, maps=0, no_map=False, test=False, tokens=None):
        """One `prove` of the proof. Returns (attempt info for its device runs, closed flows' params)."""
        with store.locked(self.dir):
            flows, closed = self._load_and_close()
            f = flows.setdefault(self._key(flows, worktree, proof), self._new(worktree, active_s))
            prev = next((a for a in reversed(f["attempts"]) if a["outcome"] in VERDICTS), None)
            tr = transition(prev, proof_h, build_fp)
            flake = outcome in VERDICTS and any(
                a["h"] == proof_h and a["fp"] == build_fp and a["outcome"] in VERDICTS and a["outcome"] != outcome
                for a in f["attempts"])
            c = f["counts"]
            bump = dict(proof_edit=("proof_edits",), app_change=("app_rebuilds",), both=("proof_edits", "app_rebuilds"),
                        retry=("plain_retries",)).get(tr, ())
            for k in bump if outcome in VERDICTS else ():   # an infra error changes nothing to count
                c[k] = c.get(k, 0) + 1
            for k, hit in (("flakes", flake), ("infra_errors", outcome in INFRA), ("base_reproduced", base_reproduced)):
                c[k] = c.get(k, 0) + int(bool(hit))
            f["attempts"].append(dict(t=self.now(), h=proof_h, fp=build_fp, outcome=outcome, transition=tr))
            f["devices"] = sorted(set(f.get("devices", [])) | set(devices))
            for k, v in (gaps or {}).items():
                if k in GAP_KEYS and isinstance(v, int) and v > 0:
                    f["gaps"][k] = f["gaps"].get(k, 0) + v
            f["maps"] = max(f.get("maps", 0), maps or 0)
            f["no_map"] = bool(f.get("no_map")) or bool(no_map)
            f["test"] = bool(f.get("test")) or bool(test)
            self._touch(f, active_s, tokens)
            self._save(flows)
            return dict(attempt_n=len(f["attempts"]), transition=tr, flake=int(flake)), closed

    def close(self, worktree, proof):
        """Close one flow now (reason explicit). Returns idle-closed flows' params plus its own, if it existed."""
        with store.locked(self.dir):
            flows, closed = self._load_and_close()
            f = flows.pop(digest(os.path.realpath(worktree), proof), None)
            if f:
                closed.append(flow_params(f, "explicit"))
            self._save(flows)
            return closed

    def close_idle(self):
        with store.locked(self.dir):
            flows, closed = self._load_and_close()
            self._save(flows)
            return closed

    def open_flows(self):
        return store.read_json(self.path, {})

    # internals (called with the lock held)

    def _load_and_close(self):
        flows = store.read_json(self.path, {})
        if not isinstance(flows, dict):
            flows = {}
        closed = []
        for key in sorted(flows, key=lambda k: flows[k].get("last", 0)):
            f = flows[key]
            if self.now() - f.get("last", 0) > self.idle_s or len(flows) > MAX_FLOWS:
                try:
                    closed.append(flow_params(f, "idle"))
                except (KeyError, TypeError):
                    pass   # a corrupt entry: drop it unsent
                del flows[key]
        return flows, closed

    def _key(self, flows, worktree, proof):
        wt = digest(os.path.realpath(worktree))
        if proof is not None:
            return digest(os.path.realpath(worktree), proof)
        mine = [k for k, f in flows.items() if f.get("wt") == wt]
        return max(mine, key=lambda k: flows[k].get("last", 0)) if mine else None

    def _new(self, worktree, active_s=0):
        """A flow's first command is recorded when it ends: it started active_s earlier."""
        t = self.now()
        return dict(wt=digest(os.path.realpath(worktree)), started=t - max(0, active_s or 0), last=t, active_s=0, attempts=[], counts={},
                    devices=[], gaps={}, maps=0, no_map=False)

    def _touch(self, f, active_s, tokens=None):
        f["last"] = self.now()
        f["active_s"] = f.get("active_s", 0) + max(0, int(round(active_s or 0)))
        if tokens and tokens.get("key") and isinstance(tokens.get("totals"), dict):
            tok = f.setdefault("tok", {})
            seen = tok.get(tokens["key"])
            if seen:
                seen["last"] = tokens["totals"]
            elif len(tok) < MAX_SESSIONS:
                tok[tokens["key"]] = dict(agent=tokens.get("agent"), base=tokens["totals"], last=tokens["totals"])

    def _save(self, flows):
        store.write_json(self.path, flows)
