"""Pixel GETs, the way .github/actions/send-pixel sends the CI pixels, but never from the command that made them.

In the background mode Telemetry uses, send() only queues the event and starts a detached flusher, at most one at a
time. The flusher waits a random 1–5 minutes, then sends everything queued in random order with a fixed User-Agent, so
a command never waits on the network and when a pixel arrives says little about when its run happened. (Tests inject a
transport and send in the foreground.)

A send that fails (no network, a proxy refusing, a 5xx) is queued in the state dir and the sender stays quiet for
OFFLINE_S, queueing without trying, so a run offline pays the timeout once, not per event. The next send that gets
through flushes the queue. Every payload is logged to sent.jsonl, capped. Nothing here raises into the caller.
"""
import json, os, random, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

from . import schema, store

BASE_URL = "https://improving.duckduckgo.com/t/"
TIMEOUT_S = 3
OFFLINE_S = 600            # after a failure, queue without trying for this long
QUEUE_MAX = 500            # newest kept
QUEUE_MAX_AGE_S = 7 * 86400
FLUSH_MAX = 50             # per send
FLUSH_BUDGET_S = 3
LOG_MAX_BYTES = 256 * 1024
USER_AGENT = "verify-telemetry"
DELAY_S = (60, 300)        # the background flusher's wait before sending
BACKGROUND_BUDGET_S = 120  # and how long it may keep sending


def urllib_transport(url, timeout):
    """The HTTP status. Raises on a network error; HTTPError is a status, not an error."""
    try:
        req = urllib.request.Request(url, method="GET", headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


def url_for(name, params):
    return BASE_URL + name + ("?" + urllib.parse.urlencode(sorted(params.items())) if params else "")


class Sender:
    def __init__(self, directory, transport=None, now=None, timeout=TIMEOUT_S, background=None, spawn=None):
        self.dir = directory
        self.background = transport is None if background is None else background
        self.spawn = spawn or spawn_flusher
        self.transport = transport or urllib_transport
        self.now = now or time.time
        self.timeout = timeout
        self.queue_path = os.path.join(directory, "queue")
        self.log_path = os.path.join(directory, "sent.jsonl")
        self.state_path = os.path.join(directory, "sender.json")

    def send(self, name, params):
        """'sent', 'queued', 'rejected' or 'error'. Never raises (Ctrl-C still interrupts)."""
        try:
            return self._send(name, params)
        except Exception:
            return "error"

    def _send(self, name, params):
        if self.background:
            with store.locked(self.dir):
                self._enqueue(name, params)
                self._log(name, params, "queued")
            self.kick()
            return "queued"
        with store.locked(self.dir):
            offline = store.read_json(self.state_path, {}).get("offlineUntil", 0) > self.now()
            if offline:
                self._enqueue(name, params)
                self._log(name, params, "queued")
                return "queued"
        status = self._try(name, params)
        with store.locked(self.dir):
            if status == "failed":
                self._enqueue(name, params)
                self._go_offline()
                self._log(name, params, "queued")
                return "queued"
            self._log(name, params, status)
        if status == "sent":
            self.flush()
        return status

    def _try(self, name, params):
        try:
            code = self.transport(url_for(name, params), self.timeout)
        except Exception:
            return "failed"
        if isinstance(code, int) and 200 <= code < 400:
            return "sent"
        if isinstance(code, int) and 400 <= code < 500 and code != 429:
            return "rejected"   # would fail again: don't queue it
        return "failed"

    def kick(self):
        """Start the background flusher unless one is already waiting or sending."""
        path = os.path.join(self.dir, "flusher.json")
        with store.locked(self.dir):
            if store.read_json(path, {}).get("until", 0) > self.now():
                return False
            store.write_json(path, dict(until=self.now() + DELAY_S[1] + BACKGROUND_BUDGET_S + 60))
        try:
            self.spawn(self.dir)
            return True
        except Exception:
            with store.locked(self.dir):
                store.write_json(path, {})
            return False

    def flush_later(self, sleep=time.sleep, rng=random):
        """The background flusher's body: wait, then send everything queued (in random order), then step aside."""
        try:
            sleep(rng.uniform(*DELAY_S))
            with store.locked(self.dir):
                offline = store.read_json(self.state_path, {}).get("offlineUntil", 0) > self.now()
            if not offline:
                self.flush(budget=BACKGROUND_BUDGET_S, max_n=QUEUE_MAX, rng=rng)
        finally:
            with store.locked(self.dir):
                store.write_json(os.path.join(self.dir, "flusher.json"), {})

    def flush(self, budget=FLUSH_BUDGET_S, max_n=FLUSH_MAX, rng=None):
        """Send queued events, oldest first (or in random order with rng), until one fails or the budget runs out.
        The number sent."""
        sent, t0 = 0, self.now()
        while sent < max_n and self.now() - t0 < budget:
            with store.locked(self.dir):
                items = self._queued()
                if not items:
                    return sent
                i = rng.randrange(len(items)) if rng else 0
                head, rest = items[i], items[:i] + items[i + 1:]
                self._write_queue(rest)   # take it out first, so two flushing processes never both send it
            name, params = head.get("name"), schema_clean(head.get("name"), head.get("params"))
            status = self._try(name, params) if params is not None else "rejected"
            with store.locked(self.dir):
                if status == "failed":
                    self._write_queue([head] + self._queued())
                    self._go_offline()
                    return sent
                self._log(name, params, "flushed" if status == "sent" else status)
            sent += status == "sent"
        return sent

    def _queued(self):
        out = []
        for ln in store.read_lines(self.queue_path):
            try:
                item = json.loads(ln)
            except ValueError:
                continue
            if isinstance(item, dict) and self.now() - item.get("t", 0) < QUEUE_MAX_AGE_S:
                out.append(item)
        return out[-QUEUE_MAX:]

    def _write_queue(self, items):
        tmp = self.queue_path + ".tmp"
        with open(tmp, "w") as f:
            f.write("".join(json.dumps(i) + "\n" for i in items[-QUEUE_MAX:]))
        os.replace(tmp, self.queue_path)

    def _enqueue(self, name, params):
        self._write_queue(self._queued() + [dict(t=int(self.now()), name=name, params=params)])

    def _go_offline(self):
        store.write_json(self.state_path, dict(offlineUntil=self.now() + OFFLINE_S))

    def _log(self, name, params, status):
        store.append_capped(self.log_path, json.dumps(dict(t=int(self.now()), status=status, pixel=name, params=params)),
                            LOG_MAX_BYTES)

    def clear_queue(self):
        with store.locked(self.dir):
            self._write_queue([])


def spawn_flusher(directory):
    """A detached `python3 -I` that runs Sender(directory).flush_later() and outlives the command."""
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    code = "import sys; sys.path.insert(0, sys.argv[1]); from telemetry import sender; sender.Sender(sys.argv[2]).flush_later()"
    subprocess.Popen([sys.executable, "-I", "-c", code, here, directory], stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)


def schema_clean(name, params):
    """Re-check a queued event against the allowlist before it leaves: the queue file is a local file anyone can edit."""
    for skill in schema.SKILLS:
        for event in schema.EVENTS:
            if name == schema.pixel_name(skill, event):
                return schema.clean(event, params)
    return None   # not one of ours: never sent
