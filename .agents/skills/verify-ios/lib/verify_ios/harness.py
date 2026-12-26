"""The proof harness: the `ios` handle a proof receives, and `prove`, which runs a proof file and writes its evidence.

A proof is a short Python file written for one change, saved with its evidence, never committed. It defines `run(ios)`
and may set `DEVICES = ["iphone", "ipad"]`, `LIVE = ["duck.ai"]` (live services it depends on),
`FLAGS = {"flagName": True}` (remote feature flags to pin, on top of env.PINNED_FLAGS),
`PROFILE = {"settings": {"theme": "dark"}}` (launch profile keys other than flags, applied by `ios.reset()` and
again by `ios.launch()`; "internalUser" only with a key that needs it, see profile_problem) and
`LANGUAGE = {"language": "fr", "locale": "fr_FR"}` (only to test localization: the default, env.LANGUAGE, is en-US).
Checks made inside `with ios.on_base("fail"):` (or "pass") declare what the base build should do; `prove --base`
judges each check against a run on the base build (compare.py). Elsewhere a check should be unchanged on base.

A run passes only when the proof returned, recorded at least one passing check and no failing one, and the app was
still in the foreground at the end. Anything that goes wrong before the proof's own steps is an error, not a failure.
"""
import contextlib, functools, importlib.util, inspect, json, os, re, shlex, shutil, signal, sys, time, traceback, urllib.parse, uuid

from . import env
from .device import Device, fixture, fixture_release, flat_profile, internal_user_keys
from .env import APP, EVIDENCE, ROOT, SKILL, Busy, DeviceLock, Failed, Missed, SetupFailed, Unsupported, run
from . import gallery, page, steps, usage
from .telemetry import Pixels, WideEvents
from .video import Video
from .vt import note_gap, vtrace

TEMPLATE = '''"""What this proves, in one sentence (the user-visible behavior, not the code path)."""
from verify_ios import steps

DEVICES = ["iphone", "ipad"]
LIVE = []    # live services this proof depends on, e.g. ["duck.ai"]; empty means local fixture / app only
FLAGS = {}   # remote feature flags to pin for this proof, e.g. {"someFlag": True}
PROFILE = {} # app state for steps.fresh_start, as launch profile keys, e.g. {"settings": {"theme": "dark"}}


def run(ios):
    steps.fresh_start(ios)
    token = ios.token("demo")
    ios.mark()                                   # telemetry assertions count from here
    steps.open_fixture(ios, token)               # the action under test, through the user's path
    ios.expect_web_text("#token", token)         # an independent read of the end state
'''

LOCAL_HOSTS = {"127.0.0.1", "localhost", "::1"}
LOCAL_PORT = re.compile(r"(127\.0\.0\.1|localhost|\[::1\]):\d+")   # the fixture's port is per checkout


# Runner codes that mean "absent", as opposed to a refusal or an error that must surface.
ABSENT = {"NOT_FOUND", "TIMEOUT"}

# Actions that use a raw locator: made by the proof itself rather than inside a steps.* call, each is counted
# (raw_action) to show how far a proof had to go outside the shared steps. Waits made by assertions don't count.
RAW_ACTIONS = {"tap", "long-press", "type", "clear", "key", "swipe", "scroll-to", "alert", "wait"}

# What a check should do on the base build, for `prove --base`. Checks outside an `on_base` block are "unchanged".
BASE_OUTCOMES = ("fail", "pass", "unchanged")


def _check_kind(kind):
    """Tag the checks an assertion records with its kind (for the usage pixels' fail_kind). The outermost assertion
    wins: expect_pixel's own check() is still a pixel check."""
    def wrap(fn):
        @functools.wraps(fn)
        def inner(self, *args, **kw):
            outer = self._kind
            self._kind = outer or kind
            try:
                return fn(self, *args, **kw)
            finally:
                self._kind = outer
        return inner
    return wrap


class Ios:
    """The handle a proof receives: user actions, reads, waiting assertions, telemetry and evidence for one device."""

    def __init__(self, device, evidence, flags=None, device_obj=None, language=None, as_base=False, profile=None):
        self.target = device
        self.device = env.TARGETS[device].family  # "iphone" | "ipad"
        self.form_factor = "phone" if self.device == "iphone" else "tablet"   # pixel names end in _ios_<form_factor>
        self.d = device_obj or Device(device)
        self.evidence = evidence
        self.flags = dict(flags or {})
        self.profile = dict(profile or {})
        self.profile_applied = False             # reset() must apply PROFILE first; launch() reapplies it
        self.onboarding = False                  # the proof starts on onboarding (steps.fresh_start(onboarding=...))
        self.language = dict(language or env.LANGUAGE)
        self.checks, self.unverified_items, self.notes, self.warnings = [], [], [], []
        self.shots = []   # screenshot files in the order taken: the key frames
        self.hosts = set()                       # non-local hosts the proof saw, to check LIVE
        self.cleanups = []                       # (what, fn) undo steps, run in reverse after the proof
        self.capture = {}                        # capture conditions screenshots depend on, for the manifest
        self.pixels = None
        self.wide_events = None
        self.launched = None                     # what the last launch/reset verified (build identity, flags)
        self.as_base = as_base                   # this is the base-build run of `prove --base`
        self.base_outcome = "unchanged"          # what checks made now should do on the base build (on_base)
        self.tokens = []                         # tokens issued this run, left out of check keys
        self._checking = 0                       # inside an assertion: its polls and waits aren't gaps or raw actions
        self._kind = None                        # the kind of assertion running now (_check_kind)

    # transcript ------------------------------------------------------------------
    def _log(self, action, args, fn):
        t0 = time.time()
        entry = dict(t=time.strftime("%Y-%m-%dT%H:%M:%S%z"), device=self.target, action=action, args=args)
        if action in RAW_ACTIONS and not self._checking and not vtrace.inside("step"):
            vtrace.count("raw_action", action=action)
        try:
            with vtrace.span("proof", action) as trace:
                out = fn()
                entry.update(ok=True, result=_trim(out))
                after = out.get("after") if isinstance(out, dict) else None
                if isinstance(after, dict) and after.get("changed") is False:
                    self.warnings.append(f"{action} {args[:1]} changed nothing in the UI tree")
                    vtrace.count("no_change", action=action)
                    trace["changed"] = False
                return out
        except Exception as e:
            entry.update(ok=False, error=f"{type(e).__name__}: {e}", detail=_trim(getattr(e, "extra", None)))
            if not self._checking and not (action == "wait" and len(args) > 1 and args[1] == "hidden"):
                note_gap(e)   # an element that never showed, or Unsupported
            raise
        finally:
            entry["ms"] = int((time.time() - t0) * 1000)
            with open(os.path.join(self.evidence, "transcript.jsonl"), "a") as f:
                f.write(json.dumps(entry, default=str) + "\n")

    # session ---------------------------------------------------------------------
    def reset(self, onboarding=False, install_statistics=False):
        """Reinstall and launch: no app data, one blank tab, per-site permissions and daily pixel state cleared.
        `onboarding`: leave onboarding showing instead of skipping it; later launch() calls then don't skip it either.
        `install_statistics`: the install starts with an ATB, as an existing user's does (Device.install)."""
        self.onboarding = onboarding
        out = self._session("reset", lambda: self.d.reset(flags=self.flags, language=self.language, profile=self.profile,
                                                           onboarding=onboarding, install_statistics=install_statistics))
        self.profile_applied = True
        return out

    def launch(self, locked=False):
        """Launch with the proof's flags, language and profile. `locked=True` when App Lock is on: the launch then
        doesn't wait for the address bar, and the proof answers the passcode sheet (steps.unlock_device)."""
        return self._session("launch", lambda: self.d.launch(flags=self.flags, language=self.language, profile=self.profile,
                                                             onboarding=self.onboarding, locked=locked))

    def _session(self, action, fn):
        """A launch that fails is setup trouble (build identity, readiness, runner), not the behavior under proof."""
        try:
            self.launched = self._log(action, [self.flags, self.language], fn)
        except Failed as e:
            raise SetupFailed(f"{action}: {e}", **e.extra) from e
        return self.launched

    def home(self):
        """Leave the app with the Home button, so it runs its background transition (a relaunch skips it). Until
        activate() or launch(), every read and action is refused with APP_NOT_RUNNING."""
        return self._log("home", [], self.d.home)

    def activate(self, after=0):
        """Wait `after` seconds, then bring the app back without relaunching it: a warm return. After home(), launch()
        gives a cold launch instead."""
        time.sleep(after)
        return self._log("activate", [after], self.d.activate)

    def open_link(self, url, after=0):
        """Wait `after` seconds, then open `url` from outside the app, as a tapped link does (`simctl openurl`). The
        app must already be launched: a link that launches it would skip the proof's launch arguments."""
        time.sleep(after)
        return self._log("open_link", [url, after], lambda: self.d.open_link(url))

    def doctor(self):
        return self._log("doctor", [], self.d.doctor)

    def on_cleanup(self, what, fn):
        """Register an undo step for a change this proof makes outside the app (a simulator setting, a simulated
        location). Undo steps run in reverse order after the proof, whether it passed, failed or was cancelled; one that
        fails doesn't stop the others and is reported under Problems."""
        self.cleanups.append((what, fn))

    def _run_cleanups(self):
        problems = []
        for what, fn in reversed(self.cleanups):
            try:
                self._log("undo", [what], fn)
            except Exception as e:
                problems.append(f"undo '{what}' failed: {type(e).__name__}: {e}")
        self.cleanups = []
        return problems

    # capture conditions (each one is undone after the proof and recorded in the manifest) ---------------------
    TEXT_SIZES = ("extra-small", "small", "medium", "large", "extra-large", "extra-extra-large", "extra-extra-extra-large",
                  "accessibility-medium", "accessibility-large", "accessibility-extra-large",
                  "accessibility-extra-extra-large", "accessibility-extra-extra-extra-large")

    def appearance(self, mode):
        """Light or dark mode for the whole simulator."""
        if mode not in ("light", "dark"):
            raise Failed("appearance must be light or dark")
        self._condition("appearance", lambda: self.d.ui("appearance"), lambda v: self.d.ui("appearance", v), mode)

    def text_size(self, size):
        """Dynamic Type size: "large" is the iOS default; see Ios.TEXT_SIZES."""
        if size not in self.TEXT_SIZES:
            raise Failed(f"text size must be one of {self.TEXT_SIZES}")
        self._condition("textSize", lambda: self.d.ui("content_size"), lambda v: self.d.ui("content_size", v), size)

    ORIENTATIONS = ("portrait", "landscapeLeft", "landscapeRight")   # the app doesn't support upside-down portrait

    def rotate(self, orientation):
        """portrait, landscapeLeft or landscapeRight. Fails if the app's window didn't follow the device."""
        if orientation not in self.ORIENTATIONS:
            raise Failed(f"orientation must be one of {self.ORIENTATIONS}")

        def apply(v):
            after = self.d.driver.orientation(set_to=v)
            w, h = after.get("window") or [0, 0]
            if (w > h) != v.startswith("landscape"):   # the app's window must have followed the device
                raise Failed(f"the app did not rotate to {v} (window {w}×{h})", orientation=after)
            return after

        def read():   # before anything rotates, XCUITest reports "unknown": the simulator starts in portrait
            current = self.d.driver.orientation().get("orientation")
            return current if current in self.ORIENTATIONS else "portrait"
        self._condition("orientation", read, apply, orientation)

    def fixed_status_bar(self):
        """Status bar fixed at 9:41 with full battery and signal, so screenshots compare across runs. Read back from
        the simulator before it is recorded."""
        self.on_cleanup("clear the status bar override", lambda: self.d.status_bar(False))   # before the change
        self._setup("status bar", ["fixed"], lambda: self.d.status_bar(True))
        if not self.d.capture_conditions()["statusBar"].startswith("fixed"):
            raise SetupFailed("the status bar override did not take effect")
        self.capture["statusBar"] = "fixed (9:41)"

    def default_capture_conditions(self):
        """Light mode, default text size, portrait, live status bar: the known state every fresh start begins in, even
        if an earlier run was killed before its undo steps ran."""
        def apply():
            self.d.ui("appearance", "light")
            self.d.ui("content_size", "large")
            self.d.status_bar(False)
            self.d.driver.orientation(set_to="portrait")
        self._setup("default capture conditions", [], apply)
        self.capture = self.d.capture_conditions()

    def _condition(self, name, read, write, value):
        previous = read()
        if previous != value:   # registered before the change, so a change that fails halfway is still undone
            self.on_cleanup(f"restore {name} {previous}", lambda: write(previous))
        self._setup(name, [value], lambda: write(value))
        self.capture[name] = value

    def _setup(self, action, args, fn):
        """Run a setup step; its failure is setup trouble (INCONCLUSIVE), not the behavior under proof."""
        try:
            return self._log(action, args, fn)
        except Failed as e:
            if isinstance(e, SetupFailed):
                raise
            raise SetupFailed(f"{action}: {e}", **e.extra) from e

    def token(self, prefix="t"):
        """A fresh token for this run; never reuse one."""
        token = f"{prefix}-{uuid.uuid4().hex[:8]}"
        self.tokens.append((token, prefix))
        return token

    @contextlib.contextmanager
    def on_base(self, outcome):
        """Checks made inside this block should `outcome` ("fail", "pass" or "unchanged") on the base build, for
        `prove --base`. On the base run a check expected to fail is recorded and the proof carries on, so the checks
        after it are still observed; that check then returns False or None."""
        if outcome not in BASE_OUTCOMES:
            raise ValueError(f"on_base takes one of {BASE_OUTCOMES}, got {outcome!r}")
        outer, self.base_outcome = self.base_outcome, outcome
        try:
            yield
        finally:
            self.base_outcome = outer

    def fixture_url(self, token):
        return fixture()["url"] + token

    def mark(self):
        """Start counting pixels and wide events from here: call it just before the action under test."""
        def both():
            self.pixels.mark()
            self.wide_events.mark()
        self._log("mark", [], both)

    # native UI ---------------------------------------------------------------------
    def tap(self, locator, at=None):
        """`at=(x, y)` taps that point of the element, each 0–1 from its top left, instead of its centre."""
        if at is not None and not (len(at) == 2 and all(0 <= v <= 1 for v in at)):
            raise Failed("at must be (x, y), each between 0 and 1")
        return self._log("tap", [locator] + ([list(at)] if at else []), lambda: self.d.tap(locator, at) if at else self.d.tap(locator))

    def long_press(self, locator, ms=800):
        return self._log("long-press", [locator, ms], lambda: self.d.long_press(locator, ms))

    def type(self, locator, text, submit=False):
        """`locator` "-" types into whatever has focus (fails if nothing has)."""
        return self._log("type", [locator, text, submit], lambda: self.d.type(locator, text, submit))

    def clear(self, locator):
        return self._log("clear", [locator], lambda: self.d.clear(locator))

    def key(self, combo):
        return self._log("key", [combo], lambda: self.d.key(combo))

    def swipe(self, direction, locator=None):
        return self._log("swipe", [direction, locator], lambda: self.d.swipe(direction, locator))

    def scroll_to(self, locator):
        return self._log("scroll-to", [locator], lambda: self.d.scroll_to(locator))

    def alert(self, action="accept", button=None, timeout=5):
        """Answer an app or iOS alert. With more than two buttons, name one with `button=`."""
        return self._log("alert", [action, button], lambda: self.d.alert(action, button, timeout))

    def wait(self, locator, state="visible", timeout=5):
        """States: visible (on screen and hittable), exists, enabled, hidden (no match)."""
        return self._log("wait", [locator, state, timeout], lambda: self.d.wait(locator, state, timeout))

    def exists(self, locator, timeout=1.5):
        """True if the element appears within `timeout`, False if it doesn't. A refusal (ambiguous locator) or a driver
        error (app not running) raises: those are not "absent"."""
        try:
            self.d.wait(locator, "exists", timeout)
            return True
        except Failed as e:
            if _code(e) in ABSENT:
                return False
            raise

    def get(self, locator, attr="value"):
        return self._log("get", [locator, attr], lambda: self.d.get(locator, attr))["value"]

    def find(self, locator):
        """Matches for `locator`; [] only when nothing matches (errors raise)."""
        try:
            return self.d.find(locator)["matches"]
        except Failed as e:
            if _code(e) in ABSENT:
                return []
            raise

    def snapshot(self):
        return self.d.snapshot()

    def focused(self):
        """The accessibility id of the element with keyboard focus, or None. Fails if the tree can't be read."""
        return self.d.snapshot().get("focused")

    # web channel (setup and read-back only) ---------------------------------------
    def url(self):
        """The current tab's URL. Fails when the tab shows no web page (use page_url to test for that)."""
        return self._seen(self.d.web.url())

    def page_url(self):
        """The current tab's URL, or None when it shows no web page (the new-tab page, native Duck.ai UI)."""
        return self._seen(self.d.web.page_url())

    def _seen(self, url):
        host = urllib.parse.urlparse(url).hostname if url else None
        if host and host not in LOCAL_HOSTS:
            self.hosts.add(host)
        return url

    def eval(self, js):
        return self._log("web eval", [js[:200]], lambda: self.d.web.eval(js))

    def navigate(self, url):
        """Setup only: a proof of navigation must use the address bar (steps.open_url)."""
        self._seen(url)
        return self._log("web navigate", [url], lambda: self.d.web.navigate(url))

    def handles(self):
        return self.d.web.handles()

    # assertions ------------------------------------------------------------------
    @_check_kind("check_eventually")
    def eventually(self, what, fn, timeout=8, every=0.3):
        """Poll `fn` until it returns a truthy value; return it, or fail naming `what` and the last value.
        A Failed raised by `fn` counts as "not yet"; on timeout the failure keeps the last one's runner code, so a
        refusal is never taken for a miss. Setup trouble and anything else (a driver error, a bug) stop the proof."""
        end, last = time.time() + timeout, None
        while True:
            error = None
            self._checking += 1
            try:
                last = fn()
            except SetupFailed:
                raise
            except Failed as e:
                last, error = f"<{e}>", e
            finally:
                self._checking -= 1
            if last and not error:
                return self._record(what, True, last)
            if time.time() > end:
                missed = error is None or _expectable(error)
                return self._fail(what, last, (Missed if missed else Failed)(
                    f"{what}: not true within {timeout}s (last: {_trim(last)})", **(error.extra if error else {})))
            time.sleep(every)

    @_check_kind("check_other")
    def check(self, what, ok, detail=None):
        """Record a named check; fail the proof if it is false."""
        if not ok:
            return self._fail(what, detail, Missed(f"check failed: {what}", detail=_trim(detail)))
        self._record(what, True, detail)
        return True

    @_check_kind("check_url")
    def expect_url_contains(self, text, timeout=10):
        return self.eventually(f"URL contains {text!r}", lambda: text in (self.page_url() or "") and self.page_url(), timeout)

    @_check_kind("check_url")
    def expect_no_web_page(self, timeout=8):
        """The current tab shows no web page (e.g. the new-tab page after the Fire button)."""
        return self.eventually("current tab shows no web page", lambda: self.page_url() is None, timeout)

    @_check_kind("check_web_text")
    def expect_web_text(self, css, value, timeout=8):
        return self.eventually(f"{css} reads {value!r}", lambda: self.d.get(f"web:css={css}")["value"] == value, timeout)

    @_check_kind("check_visible")
    def expect_visible(self, locator, timeout=8):
        return self._expect(f"{locator} visible", lambda: self.wait(locator, "visible", timeout))

    @_check_kind("check_hidden")
    def expect_hidden(self, locator, timeout=8):
        return self._expect(f"{locator} gone", lambda: self.wait(locator, "hidden", timeout))

    @_check_kind("check_focus")
    def expect_keyboard(self, shown, timeout=5):
        return self._expect(f"keyboard {'shown' if shown else 'hidden'}",
                            lambda: self.wait("role=keyboard", "exists" if shown else "hidden", timeout))

    @_check_kind("check_focus")
    def expect_focused(self, element_id, timeout=5):
        return self.eventually(f"{element_id} has focus", lambda: self.focused() == element_id, timeout)

    @_check_kind("check_focus")
    def expect_not_focused(self, element_id, timeout=5):
        return self.eventually(f"{element_id} lost focus", lambda: self.focused() != element_id, timeout)

    @_check_kind("check_hidden")
    def expect_no_alert(self, within=2):
        """No app or iOS alert appears within `within` seconds."""
        try:
            self.d.alert("dismiss", None, within)
        except Failed as e:
            runner = (getattr(e, "extra", None) or {}).get("runner") or {}
            if _code(e) == "NOT_FOUND" and "alert" not in runner:   # the runner saw no alert at all
                return self._record("no alert shown", True)
            if "alert" in runner:   # an alert was on screen, just not answerable
                return self.check("no alert shown", False, runner)
            raise
        self.check("no alert shown", False, "an alert appeared (and was dismissed)")

    @_check_kind("check_pixel")
    def expect_pixel(self, name, params=None, occurrence=0, timeout=10):
        """Wait for pixel `name` to fire after ios.mark(); check `params` is a subset of what it carried."""
        what = f"pixel {name} params {params}" if params else f"pixel {name} fired"
        px = self._expect(what, lambda: self._log("pixel", [name, occurrence], lambda: self.pixels.fired(name, occurrence, timeout)),
                          record=not params)
        if params and px:
            wrong = {k: (v, px["params"].get(k)) for k, v in params.items() if px["params"].get(k) != v}
            if not self.check(what, not wrong, dict(mismatched=wrong, pixel=px)):
                return None
        return px or None

    @_check_kind("check_pixel")
    def expect_no_pixel(self, name, within=3):
        """Pixel `name` does not fire between ios.mark() and `within` seconds from now."""
        return self._expect(f"pixel {name} not fired",
                            lambda: self._log("no pixel", [name, within], lambda: self.pixels.not_fired(name, within)))

    @_check_kind("check_wide_event")
    def expect_wide_event(self, feature, status=None, occurrence=0, timeout=10):
        """Wait for a wide event of `feature` written after ios.mark(); check its status."""
        what = f"wide event {feature}" + (f" status {status}" if status else "")
        ev = self._expect(what, lambda: self._log("wide event", [feature, occurrence],
                                                  lambda: self.wide_events.wait(feature, occurrence, timeout)), record=False)
        if not ev:
            return None
        got = ev.get("feature", {}).get("status")
        return ev if self.check(what, status is None or got == status, ev) else None

    # evidence --------------------------------------------------------------------
    def shot(self, name):
        """Screenshot the simulator; take one before and after each key action."""
        if f"{name}.png" in gallery.GENERATED | {"final.png"}:
            raise Unsupported(f"shot({name!r}): that name is kept for an image prove writes itself; pick another")
        out = self._log("screenshot", [name], lambda: self.d.screenshot(os.path.join(self.evidence, f"{name}.png")))
        self.shots = [s for s in self.shots if s != f"{name}.png"] + [f"{name}.png"]
        return out

    def note(self, text):
        self.notes.append(text)

    def unverified(self, what, why):
        """Name behavior this proof could not verify, and why; it appears in the report."""
        vtrace.count("unverified")   # the count only: its text is free-form
        self.unverified_items.append(dict(what=what, why=why))

    def _expect(self, what, fn, record=True):
        """Run `fn`, an assertion that raises Failed when it doesn't hold, and record its outcome as check `what`.
        Returns what `fn` returned, or True (`record=False` leaves the passing record to the caller)."""
        self._checking += 1
        try:
            out = fn()
        except SetupFailed:
            raise
        except Failed as e:
            return self._fail(what, getattr(e, "extra", None) or str(e), e)
        finally:
            self._checking -= 1
        if record:
            self._record(what, True, out)
        return out or True

    def _fail(self, what, detail, error):
        """Record failed check `what` and raise `error`, except on the base run inside on_base("fail"). There a miss
        or an absent element is what the proof expects, so it is recorded and the proof carries on; any other failure
        (a refusal, a driver or harness error) means the check was never observed, so the base run is inconclusive."""
        if self.as_base and self.base_outcome == "fail":
            if not _expectable(error):
                raise SetupFailed(f"{what}: not observed on the base build: {error}", **error.extra) from error
            self._record(what, False, detail)
            return False
        self._record(what, False, detail)
        raise error

    def _record(self, what, ok, detail=None):
        key = LOCAL_PORT.sub(r"\1:<port>", what)   # tokens and local ports differ per run and checkout; keys don't
        for token, prefix in self.tokens:
            key = key.replace(token, f"<token:{prefix}>")
        self.checks.append(dict(check=what, ok=ok, detail=_trim(detail), base=self.base_outcome, key=key,
                                kind=self._kind or "check_other"))
        return detail if detail is not None else ok


def _code(e):
    return ((getattr(e, "extra", None) or {}).get("runner") or {}).get("code")


def _expectable(e):
    """Only a miss or an absent element can be the base build's expected failure; a refusal or an error can't."""
    return isinstance(e, Missed) or _code(e) in ABSENT


def _trim(v, n=600):
    s = v if isinstance(v, str) else json.dumps(v, default=str) if v is not None else None
    return s if s is None or len(s) <= n else s[:n] + "…"


# ---------------------------------------------------------------- preflight
def load(path):
    """Compile and import a proof without running it; return (module, problems)."""
    problems = []
    try:   # compile in memory: py_compile would write a __pycache__ into the attempt folder
        with open(path) as f:
            compile(f.read(), path, "exec")
    except SyntaxError as e:
        return None, [f"does not compile: {e.msg} (line {e.lineno})"]
    name = f"proof_{uuid.uuid4().hex[:8]}"
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(mod)
    except Exception as e:
        return None, [f"import failed: {type(e).__name__}: {e}"]
    fn = getattr(mod, "run", None)
    if not callable(fn) or len(inspect.signature(fn).parameters) != 1:
        problems.append("must define run(ios) taking exactly one argument")
    elif inspect.iscoroutinefunction(fn) or inspect.isgeneratorfunction(fn) or inspect.isasyncgenfunction(fn):
        problems.append("run(ios) must be a plain function: an async or generator run() would return without running")
    devices = getattr(mod, "DEVICES", list(env.DEFAULT_TARGETS))
    if not isinstance(devices, list) or not devices or any(not isinstance(d, str) or d not in env.TARGETS for d in devices) or len(set(devices)) != len(devices):
        problems.append(f"DEVICES must be a non-empty list of distinct {list(env.TARGETS)}")
    live = getattr(mod, "LIVE", [])
    if not isinstance(live, list) or not all(isinstance(s, str) for s in live):
        problems.append("LIVE must be a list of service names")
    language = getattr(mod, "LANGUAGE", env.LANGUAGE)
    if not isinstance(language, dict) or set(language) != {"language", "locale"} or not all(
            isinstance(v, str) and v for v in language.values()):
        problems.append('LANGUAGE must be {"language": "fr", "locale": "fr_FR"}')
    flags = getattr(mod, "FLAGS", {})
    if not isinstance(flags, dict) or not all(isinstance(k, str) and isinstance(v, bool) for k, v in flags.items()):
        problems.append("FLAGS must map feature flag names to True/False")
    elif env.flag_problem(flags):
        problems.append(f"FLAGS: {env.flag_problem(flags)}")
    problem = profile_problem(getattr(mod, "PROFILE", {}))
    if problem:
        problems.append(f"PROFILE: {problem}")
    if not (mod.__doc__ or "").strip():
        problems.append("needs a docstring saying what it proves")
    return mod, problems


def check_devices(devices):
    if not devices or any(not isinstance(d, str) or d not in env.TARGETS for d in devices) or len(set(devices)) != len(devices):
        raise Failed(f"devices must be distinct names from {list(env.TARGETS)}, got {devices}")
    return devices


# ---------------------------------------------------------------- evidence folders
def evidence_root(decision_log=None, evidence_dir=None):
    """Where attempt folders go: the default evidence folder; `proofs/` next to a decision log (a `decisions.tsv`
    outside the checkout), so the log can link its proofs; or any caller-supplied directory outside the checkout."""
    if decision_log and evidence_dir:
        raise Failed("pass --decision-log or --evidence-dir, not both")
    if evidence_dir:
        root, what = os.path.realpath(evidence_dir), "--evidence-dir"
    elif decision_log:
        log = os.path.realpath(decision_log)
        if not os.path.isfile(log) or not log.endswith(".tsv"):
            raise Failed(f"--decision-log must be an existing decisions .tsv file: {decision_log}")
        root, what = os.path.realpath(os.path.join(os.path.dirname(log), "proofs")), "the decision log"
    else:
        return EVIDENCE
    if (root + os.sep).startswith(os.path.realpath(ROOT) + os.sep):
        # evidence there would be untracked files that could be committed, and would change the source fingerprint
        raise Failed(f"keep {what} outside this checkout: evidence written there would land in the repo")
    return root


def evidence_args(decision_log=None, evidence_dir=None):
    """The rerun command's evidence option, so a rerun writes next to the first run."""
    if decision_log:
        return ["--decision-log", os.path.realpath(decision_log)]
    return ["--evidence-dir", os.path.realpath(evidence_dir)] if evidence_dir else []


def _new_attempt(stem, root=EVIDENCE):
    d = f"{root}/{time.strftime('%Y%m%d-%H%M%S')}-{stem}-{uuid.uuid4().hex[:4]}"
    os.makedirs(d)   # never exist_ok: two attempts never share a folder
    return d


def new_proof(name, root=EVIDENCE):
    """Create a fresh attempt folder with a proof template; return the proof path."""
    path = f"{_new_attempt(name, root)}/proof.py"
    with open(path, "w") as f:
        f.write(TEMPLATE)
    return path


def attempt_dir(path, root=EVIDENCE):
    """The proof's own folder if it is an untouched attempt folder (only the proof in it); otherwise a new attempt
    folder with a copy. A folder that has any other file (a finished or crashed attempt) is never reused."""
    path = os.path.realpath(path)
    parent = os.path.dirname(path)
    if parent.startswith(os.path.realpath(root) + os.sep) and set(os.listdir(parent)) == {os.path.basename(path)}:
        return parent, path
    d = _new_attempt(os.path.splitext(os.path.basename(path))[0], root)
    copy = f"{d}/{os.path.basename(path)}"
    shutil.copy2(path, copy)
    return d, copy


# ---------------------------------------------------------------- prove
class _Stop(BaseException):
    """Ctrl-C, SIGTERM or SIGHUP (the session that ran the proof was stopped or closed). A BaseException, so a proof's
    `except Exception` can't swallow it, and the proof's cleanup still deletes its simulators."""


STOP_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


def _on_signal(signum, _frame):
    raise _Stop(signal.Signals(signum).name)


def _catch(handler):
    """Install `handler` for STOP_SIGNALS, except any the caller ignores (`nohup` ignores SIGHUP), so a proof started
    to outlive its terminal still does. Returns the previous handlers, for _restore."""
    return {s: signal.signal(s, handler) for s in STOP_SIGNALS if signal.getsignal(s) is not signal.SIG_IGN}


def _ignore_signals():
    return {s: signal.signal(s, signal.SIG_IGN) for s in STOP_SIGNALS}


def _restore(handlers):
    for s, h in handlers.items():
        signal.signal(s, h)


def profile_problem(profile):
    """Why a proof's PROFILE can't be used, or None. The app checks the keys themselves when it launches."""
    if not isinstance(profile, dict) or not all(isinstance(k, str) for k in profile):
        return 'must be a dict of launch profile keys, e.g. {"settings": {"theme": "dark"}}'
    if any(k == "featureFlags" or k.startswith("featureFlags.") for k in profile):
        return "pin flags with FLAGS, not featureFlags"
    flat, needs = flat_profile(profile), internal_user_keys(profile)
    onboarding = sorted(steps.ONBOARDING_KEYS & set(flat))
    if onboarding:
        return f"start onboarding with steps.fresh_start(ios, onboarding=...), not {', '.join(onboarding)}"
    if needs and flat.get("internalUser") is not True:
        return f'{", ".join(needs)} needs "internalUser": true in the same profile; the app rejects it otherwise'
    if "internalUser" in flat and not needs:
        return ("set internalUser only with a key that needs it (privacyConfigURL or debug.configURLs.<name>): proofs "
                "run in UI-test mode, which covers flags without making the user internal")
    return None


def prove(path, devices=None, keep=False, decision_log=None, evidence_dir=None, video=True, as_base=False,
          report_usage=True):
    """Run one proof file on each device, always writing evidence and cleaning up. Returns (exit code, summary).
    `as_base`: this is the base-build run of `prove --base` (see Ios.on_base). `report_usage=False`: the caller
    (`prove --base`) sends this run's usage pixels itself, once it knows what the base run did."""
    t0 = time.time()
    mod, problems = load(path)
    if problems:
        return 2, dict(proof=path, ok=False, preflight=problems)
    devices = check_devices(devices if devices is not None else getattr(mod, "DEVICES", list(env.DEFAULT_TARGETS)))
    attempt, proof_path = attempt_dir(path, evidence_root(decision_log, evidence_dir))
    results = []
    # The run is listed in ~/.ddg-apple-verify/runs/active/ while it goes, so a monitor can find its traces
    entry = vtrace.register("verify-ios", ROOT, attempt, {d: f"{attempt}/{d}/{TRACE}" for d in devices},
                            proof=proof_path, devices=devices)
    try:
        _prove_devices(mod, attempt, proof_path, devices, keep, decision_log, evidence_dir, video, as_base, results)
    finally:
        statuses = [r["status"] for r in results]
        vtrace.finish(entry, next((st for st in ("cancelled", "error", "fail", "busy") if st in statuses), "pass"))
    if report_usage:   # never raises; writes each <device>/run.json and sends the attempt pixels
        usage.proved(path, mod, results, time.time() - t0, video=video, base="base" if as_base else "none")
    code = exit_code([r["status"] for r in results], any(r.get("problems") for r in results))
    return code, dict(proof=proof_path, evidence=attempt, report=f"{attempt}/report.md",
                      results=[{k: r[k] for k in ("device", "status", "reason", "problems", "warnings") if r.get(k)}
                               for r in results])


def _prove_devices(mod, attempt, proof_path, devices, keep, decision_log, evidence_dir, video, as_base, results):
    """prove's body: run each device into `results`, then write the manifest, index and report."""
    live, flags, language = getattr(mod, "LIVE", []), getattr(mod, "FLAGS", {}), getattr(mod, "LANGUAGE", env.LANGUAGE)
    profile = getattr(mod, "PROFILE", {})
    started = time.strftime("%Y-%m-%dT%H:%M:%S%z")
    build = None
    old = _catch(_on_signal)
    try:
        build_error = None
        try:
            build = Device.check_build_current()
        except Failed as e:
            build_error = e
        for dev in devices:
            results.append(_run_device(mod, dev, f"{attempt}/{dev}", keep, flags, language=language, video=video,
                                       as_base=as_base, profile=profile, build_error=build_error))
            if results[-1]["status"] == "cancelled":
                break
    except _Stop as e:   # between devices, or before the first one started
        results.append(dict(device="-", status="cancelled", reason=f"cancelled by {e}", checks=[], problems=[], evidence=None))
    finally:
        _ignore_signals()   # writing the manifest and report must not be interrupted
    try:
        add_problems(gallery.problems(gallery.compose(gallery.proof_jobs(attempt, results)), attempt, results))
        manifest = _manifest(proof_path, attempt, devices, live, flags, build, results, started, decision_log,
                             evidence_dir, video, as_base, profile, keep=keep)
        write_index(attempt, results, lambda: page.proof_page(mod, manifest, results, attempt))
        manifest["results"] = _manifest_results(results)   # with any problem writing the page
        with open(f"{attempt}/manifest.json", "w") as f:
            json.dump(manifest, f, indent=1)
        with open(f"{attempt}/report.md", "w") as f:
            f.write(_report(mod, manifest, results, attempt))
    finally:
        _restore(old)


def _run_device(mod, device, evidence, keep, flags, device_obj=None, language=None, video=True, as_base=False, profile=None,
                build_error=None):
    lock = DeviceLock(device)
    try:
        lock.acquire(f"prove {os.path.basename(os.path.dirname(evidence))}")
    except Busy as e:
        return dict(device=device, status="busy", reason=str(e), checks=[], problems=[], evidence=None)
    os.makedirs(evidence, exist_ok=True)
    with vtrace.activate(f"{evidence}/{TRACE}", "harness", "device run", device=device, base=as_base) as run_out:
        result = _traced_device_run(mod, device, evidence, keep, flags, device_obj, language, video, as_base, profile, lock,
                                    build_error)
        run_out.update(status=result["status"])
    return result


def _absent(e):
    """The run stopped because an element never showed (runner NOT_FOUND or TIMEOUT), for the usage pixels."""
    from .vt import ABSENT
    return ((getattr(e, "extra", None) or {}).get("runner") or {}).get("code") in ABSENT


def _runtime_major(device_obj):
    """The iOS major version of the runtime the device ran on, for the usage pixels, or None."""
    try:
        return int(device_obj.runtime["version"].split(".")[0]) if device_obj and device_obj.runtime else None
    except Exception:
        return None


TRACE = "trace.jsonl"   # per device: every step of the run with its timing (.agents/apple-verify-trace/vtrace.py)


def _traced_device_run(mod, device, evidence, keep, flags, device_obj, language, video, as_base, profile, lock,
                       build_error=None):
    """_run_device inside its trace. Each phase is a span whose `stage` the trace summary adds up (vtrace.summarize):
    setup, drive, evidence, cleanup; boot, install and launch are Device's own spans, inside whichever phase ran them."""
    t0 = time.time()
    status, reason, ios, phase, recording, problems = "error", None, None, "setup", None, []
    stop = None   # where and how the run stopped early: {phase, error class}, for the usage pixels' categories
    try:
        try:
            with vtrace.span("harness", "setup", stage="setup"):
                device_obj = device_obj or Device(device)
                device_obj.require_runtime()
                if build_error is not None:
                    stop = dict(phase="build", error="stale_build", stale=(build_error.extra or {}).get("stale"))
                    raise SetupFailed(str(build_error))
                ios = Ios(device, evidence, flags, device_obj, language, as_base, profile)
                fixture(user=device)   # before the first launch: a PROFILE's privacyConfigURL may be served by it
                ios.launch()
                if video:   # a recording that fails is an evidence problem, never a proof failure
                    try:
                        with vtrace.span("harness", "recording start"):
                            recording = Video(ios.d.udid, f"{evidence}/{Video.FILE}",
                                              display=env.TARGETS[device].capture_display).start()
                    except Exception as e:
                        problems.append(f"could not start the screen recording: {type(e).__name__}: {e}")
                ios.capture = ios.d.capture_conditions()   # the defaults this run starts from; setters update it
                with vtrace.span("harness", "pixel stream start"):
                    ios.pixels = Pixels(ios.d.udid, f"{evidence}/pixels.ndjson")
                    ios.pixels.start()
                ios.wide_events = WideEvents(ios.d.data_container)
            phase = "proof"
            with vtrace.span("proof", "run", stage="drive"):
                returned = mod.run(ios)
                if inspect.isawaitable(returned) or inspect.isgenerator(returned):
                    raise Unsupported("run(ios) returned a coroutine or generator: its body never ran")
            phase = "after"
            with vtrace.span("harness", "verdict", stage="drive") as out:
                if ios.profile and not ios.profile_applied:
                    raise Failed("PROFILE was never applied: start the proof with steps.fresh_start (ios.reset)")
                status, reason = _verdict(ios)
                out["status"] = status
        except _Stop as e:
            status, reason = "cancelled", f"cancelled by {e}"
        except env.RuntimeUnavailable as e:
            status, reason = "skipped", str(e)
        except SetupFailed as e:
            status, reason = "error", f"setup: {e}"
            stop = stop or dict(phase="setup", error=type(e).__name__)   # a stale build set its own
        except (Failed, AssertionError) as e:
            stop = dict(phase=phase, error=type(e).__name__, absent=_absent(e))
            status = "fail" if phase == "proof" else "error"
            reason = f"{'' if phase == 'proof' else phase + ': '}{type(e).__name__}: {e}"
            note_gap(e)
        except Exception as e:
            stop = dict(phase=phase, error=type(e).__name__)
            status, reason = "error", f"{phase}: {type(e).__name__}: {e}"
            note_gap(e)
            with open(f"{evidence}/traceback.txt", "w") as f:
                f.write(traceback.format_exc())
    finally:
        handlers = _ignore_signals()   # a second Ctrl-C must not interrupt evidence collection or cleanup
        try:
            with vtrace.span("harness", "evidence", stage="evidence"):
                if ios:
                    problems += _collect(ios, since=t0)   # the final state first, before anything is undone
                if recording:
                    with vtrace.span("harness", "recording stop"):
                        problems += recording.stop()       # after the final capture, so the video ends on the final state
            with vtrace.span("harness", "cleanup", stage="cleanup"):
                if ios:
                    problems += ios._run_cleanups()
        finally:
            with vtrace.span("harness", "cleanup", stage="cleanup", part="device"):
                try:
                    if ios and ios.pixels:
                        ios.pixels.stop()
                finally:
                    if ios and not keep:
                        problems += _cleanup(device)
                    lock.release()
                    _restore(handlers)
        result = dict(device=device, status=status, reason=reason, secs=round(time.time() - t0, 1),
                      checks=ios.checks if ios else [], unverified=ios.unverified_items if ios else [],
                      notes=ios.notes if ios else [], warnings=[reason] if status == "skipped" else (ios.warnings if ios else []), problems=problems,
                      shots=ios.shots if ios else [],
                      liveHostsSeen=sorted(ios.hosts) if ios else [], launched=ios.launched if ios else None,
                      capture=ios.capture if ios else {}, evidence=evidence,
                      appLog=os.path.exists(f"{evidence}/app.log"),
                      video=Video.FILE if recording and recording.ok else None, stop=stop,
                      runtime=_runtime_major(device_obj))
        with open(f"{evidence}/result.json", "w") as f:
            json.dump(result, f, indent=1, default=str)
    return result


def _verdict(ios):
    """Pass needs at least one passing check, no failing check, and the app still in the foreground."""
    failed = [c["check"] for c in ios.checks if not c["ok"]]
    checked = any(c["ok"] for c in ios.checks)
    try:   # observed on a failing run too, so `prove --base` can compare it with the other run
        foreground = ios.d.foreground()
    except Exception:
        if not failed and checked:
            raise
        foreground = None   # the run has already failed: don't turn that into an error
    if foreground is not None:
        ios._kind = "app_not_foreground"
        try:
            ios._record("app still in the foreground at the end", foreground)
        finally:
            ios._kind = None
    if failed:
        return "fail", f"recorded checks failed: {failed}"
    if not checked:
        return "fail", "the proof recorded no checks: nothing was verified"
    if not foreground:
        return "fail", "the app was not in the foreground at the end (crashed or backgrounded)"
    return "pass", None


def exit_code(statuses, problems=False):
    """cancelled 130 > error 2 > fail 1 > busy 75 > pass or skipped 0. A pass with cleanup or evidence problems exits 2."""
    for status, code in (("cancelled", 130), ("error", 2), ("fail", 1), ("busy", env.EXIT_BUSY)):
        if status in statuses:
            return code
    return 2 if problems else 0


def _collect(ios, since):
    """Final state, whatever happened: screenshot, native tree, the app's log since `since` (epoch seconds), decoded
    pixels, wide events. Returns problems."""
    problems = []
    steps = [("final screenshot", lambda: ios.d.screenshot(f"{ios.evidence}/final.png")),
             ("final UI tree", lambda: _write(f"{ios.evidence}/final-snapshot.txt", ios.d.snapshot()["tree"])),
             ("app log", lambda: ios.d.app_logs(f"{ios.evidence}/app.log", start=since))]
    if ios.pixels:
        steps.append(("pixels", lambda: _write(f"{ios.evidence}/pixels.json", json.dumps(ios.pixels.all(), indent=1))))
    if ios.wide_events:
        steps.append(("wide events", lambda: _write(f"{ios.evidence}/wide-events.json", json.dumps(ios.wide_events.all(), indent=1))))
    for name, fn in steps:
        try:
            fn()
        except Exception as e:
            problems.append(f"could not capture {name}: {type(e).__name__}: {e}")
    return problems


def _write(path, text):
    with open(path, "w") as f:
        f.write(text)


def _cleanup(device):
    """Stop what this proof started for the device, delete its simulator, and, if no other device's proof is running,
    stop the fixture server. Returns problems (survivors, errors); never raises."""
    problems = []
    try:
        res = Device(device).cleanup(delete_sim=True)
        if res.get("left"):
            problems.append(f"cleanup left processes running: {res['left']} (recorded; `cleanup` retries them)")
        problems += [p for r in res.get("removed", []) if isinstance(r, dict) for p in r.get("problems", [])]
    except Exception as e:
        problems.append(f"cleanup failed: {type(e).__name__}: {e}")
    try:   # the server is shared: it stops only when no other device's proof still uses it (no lock taken)
        fixture_release(device)
    except Exception as e:
        problems.append(f"fixture server stop failed: {type(e).__name__}: {e}")
    return problems


def _git(*args):
    return run(["git", "-C", ROOT, *args]).stdout.strip()


def _skill_hash():
    import hashlib
    h = hashlib.sha256()
    for base, dirs, files in sorted(os.walk(SKILL)):
        dirs[:] = sorted(d for d in dirs if d not in ("__pycache__", "xcuserdata"))
        for name in sorted(files):
            p = os.path.join(base, name)
            h.update(os.path.relpath(p, SKILL).encode())
            with open(p, "rb") as f:
                h.update(f.read())
    return h.hexdigest()


def _manifest(proof_path, attempt, devices, live, flags, build, results, started, decision_log=None, evidence_dir=None,
              video=True, as_base=False, profile=None, keep=False):
    xcode = run(["xcodebuild", "-version"]).stdout.split()
    hosts = sorted({h for r in results for h in r.get("liveHostsSeen", [])})
    return dict(
        proof=os.path.relpath(proof_path, attempt),
        revision=_git("rev-parse", "HEAD"), branch=_git("rev-parse", "--abbrev-ref", "HEAD"),
        dirty=bool(_git("status", "--porcelain")), worktree=ROOT,
        appBuild=build,   # source fingerprint and sha256 the build was made from, checked before running
        launched={r["device"]: ((r.get("launched") or {}).get("build") or {}).get("runningSha") for r in results if r.get("device") != "-"},
        flags={**env.PINNED_FLAGS, **flags},
        profile=profile or {},
        # a launch condition: internal-only behaviour is on for the whole run, not only for the keys that needed it
        internalUser=flat_profile(profile).get("internalUser") is True,
        capture={r["device"]: r.get("capture") for r in results if r.get("device") != "-"},
        appLogs={r["device"]: f"{r['device']}/app.log" if r.get("appLog") else None for r in results if r.get("device") != "-"},
        skillSha256=_skill_hash(), xcode=" ".join(xcode[:4]),
        simulators={d: dict(udid=(r.get("launched") or {}).get("udid"), type=env.TARGETS[d].type_name,
                            runtime=(r.get("launched") or {}).get("runtime"))
                    for r in results if (d := r.get("device")) in env.TARGETS},
        live=live or [], liveHostsSeen=hosts,
        evidenceKind="live services: " + ", ".join(live) if live else "local fixture and app only",
        # the checkout comes from the working directory, so the rerun names it (a before/after run proves another one)
        rerun=f"cd {shlex.quote(ROOT)} && " + shlex.join([f"{SKILL}/bin/verify-ios", "prove", proof_path,
                                                          "--devices", ",".join(devices)]
                                                         + evidence_args(decision_log, evidence_dir)
                                                         + ([] if video else ["--no-video"])
                                                         + (["--keep"] if keep else [])
                                                         + (["--as-base"] if as_base else [])),
        role="base" if as_base else "this checkout",
        decisionLog=os.path.realpath(decision_log) if decision_log else None,
        evidenceDir=os.path.realpath(evidence_dir) if evidence_dir else None,
        video={r["device"]: f"{r['device']}/{r['video']}" if r.get("video") else None
               for r in results if r.get("device") != "-"} if video else "off (--no-video)",
        started=started, finished=time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        results=_manifest_results(results))


def _manifest_results(results):
    return [{k: r.get(k) for k in ("device", "status", "reason", "secs", "problems", "warnings")} for r in results]


def add_problems(pairs):
    """Add each (result, problem) to the result and its result.json, so the run exits 2 like any evidence problem."""
    for r, problem in pairs:
        r["problems"] = (r.get("problems") or []) + [problem]
        if r.get("evidence"):
            try:
                with open(f"{r['evidence']}/result.json", "w") as f:
                    json.dump(r, f, indent=1, default=str)
            except OSError:
                pass


def write_index(attempt, results, render):
    """Write index.html from `render()`. A page that fails is an evidence problem of the first device; report.md is
    still written."""
    try:
        text = render()
        with open(f"{attempt}/index.html", "w") as f:
            f.write(text)
    except Exception as e:
        runs = [r for r in results if r.get("evidence")] or results
        add_problems([(runs[0], f"could not write index.html: {type(e).__name__}: {e}")] if runs else [])


def _report(mod, m, results, attempt):
    """One scenario per proof: what it verifies, evidence, outcome, details, then what it left unverified."""
    doc = (mod.__doc__ or "").strip()
    undeclared = [h for h in m["liveHostsSeen"] if not any(s in h for s in m["live"])]
    built = m.get("appBuild") or {}
    runs = [r for r in results if r["device"] != "-"]
    lines = [f"# Proof: {doc.splitlines()[0]}", "", "## Verified", "", doc, "", "## Evidence", "",
             "Paths are relative to this report. [index.html](index.html) shows the same evidence with the videos "
             "playing in the page.", ""]
    if os.path.isfile(os.path.join(attempt, gallery.DEVICES)):
        lines += [f"Final screen per device: {thumbnail(gallery.DEVICES, 'Final screen per device')}", ""]
    lines += ["| Device | Video | Key frames | Screenshots | Telemetry | Transcript and app log |", "|---|---|---|---|---|---|"]
    for r in runs:
        lines.append(f"| {r['device']} | " + " | ".join(_evidence_links(r)) + " |")
    lines += ["", "## Outcome", ""]
    for r in results:
        label = "INCONCLUSIVE" if r["status"] == "error" and (r.get("reason") or "").startswith("setup") else r["status"].upper()
        reason = f" ({r['reason']})" if r.get("reason") and r["status"] != "skipped" else ""
        lines.append(f"### {r['device']}: {label}{reason}")
        if r["status"] == "skipped":
            lines += ["", f"**Warning:** {r['reason']}", ""]
            continue
        passed = [c["check"] for c in r.get("checks", []) if c["ok"]]
        failed = [c["check"] for c in r.get("checks", []) if not c["ok"]]
        lines += ["", "Passed:"] + [f"- {c}" for c in passed or ["(none)"]]
        lines += ["", "Failed:"] + [f"- {c}" for c in failed or (["(the run stopped: see reason)"] if r["status"] != "pass" else ["(none)"])]
        if r.get("problems"):
            lines += ["", "**Problems (cleanup or evidence):**"] + [f"- {p}" for p in r["problems"]]
        if r.get("warnings"):
            lines += ["", "Warnings (actions that changed nothing; check the proof confirmed their effect):"] + [f"- {w}" for w in r["warnings"]]
        if r.get("notes"):
            lines += ["", "Notes:"] + [f"- {n}" for n in r["notes"]]
        lines.append("")
    lines += ["## Details", "",
              f"- Revision: `{m['revision'][:12]}` on `{m['branch']}`{' (uncommitted changes)' if m['dirty'] else ' (clean)'}",
              f"- App build: `{(built.get('sha256') or '?')[:16]}…`, built from this source (checked before running); "
              f"running binary per device: " + ", ".join(f"{d} `{(s or '?')[:16]}…`" for d, s in m["launched"].items()),
              "- Devices: " + ", ".join(f"{d} ({s['type']}, {(s['runtime'] or 'runtime not recorded').rsplit('.', 1)[-1]})" for d, s in m["simulators"].items()),
              f"- Evidence: {m['evidenceKind']}" + (f". **Undeclared live hosts seen: {', '.join(undeclared)}**" if undeclared else ""),
              f"- Pinned flags: {', '.join(f'{k}={v}' for k, v in m['flags'].items()) or '(none)'}"]
    if m.get("profile"):
        lines.append(f"- Launch profile: `{json.dumps(m['profile'], sort_keys=True)}`")
    if m.get("internalUser"):
        lines.append(f"- Internal user: on, for {', '.join(internal_user_keys(m['profile']))}. Internal-only behaviour "
                     "was on for this run")
    lines += [f"- Capture conditions, {r['device']}: " + ", ".join(f"{k} {v}" for k, v in r["capture"].items() if k != "window")
              for r in runs if r.get("capture")]
    lines += [f"- Rerun: `{m['rerun']}`", "", "## Unverified", ""]
    unverified = [f"- {r['device']}: {u['what']}: {u['why']}" for r in runs for u in r.get("unverified", [])]
    unverified += [f"- {r['device']}: skipped because its runtime is unavailable" for r in runs if r["status"] == "skipped"]
    lines += unverified or ["- (none)"]
    return "\n".join(lines) + "\n"


def thumbnail(path, alt, target=None):
    """A linked 200px thumbnail in the PR evidence format; `target` (default: the image) is what it opens."""
    url = urllib.parse.quote(path)
    alt = alt.replace("|", "-").replace('"', "'")
    return f'[<img src="{url}" width="200" alt="{alt}">]({urllib.parse.quote(target or path)})'


def watch(path):
    return f"[▶ Watch video]({urllib.parse.quote(path)})"


def _evidence_links(r):
    """Markdown cells, relative to the attempt folder, for one device's evidence; "-" where there is none."""
    ev, dev = r.get("evidence"), r["device"]
    if not ev or not os.path.isdir(ev):
        return ["-"] * 5
    def link(name, label=None):
        return f"[{label or name}]({dev}/{name})" if os.path.isfile(f"{ev}/{name}") else "-"
    video = "-"
    if r.get("video"):
        poster = f"{dev}/{gallery.POSTER}"
        video = (thumbnail(poster, f"Recording on {dev}", f"{dev}/{r['video']}") + " "
                 if os.path.isfile(f"{ev}/{gallery.POSTER}") else "") + watch(f"{dev}/{r['video']}")
    strip = next((f"{dev}/{n}" for n in (gallery.KEY_FRAMES, "final.png") if os.path.isfile(f"{ev}/{n}")), None)
    telemetry = [x for x in (link("pixels.json"), link("wide-events.json")) if x != "-"]
    return [video, thumbnail(strip, f"Key frames on {dev}") if strip else "-",
            ", ".join(link(f) for f in gallery.key_frames(ev, r.get("shots"))) or "-", ", ".join(telemetry) or "-",
            ", ".join(x for x in (link("transcript.jsonl"), link("app.log")) if x != "-") or "-"]


def check_only(paths):
    out = []
    for p in paths:
        mod, problems = load(p)
        out.append(dict(proof=p, ok=not problems, problems=problems,
                        devices=getattr(mod, "DEVICES", list(env.DEFAULT_TARGETS)) if mod else None, live=getattr(mod, "LIVE", []) if mod else None))
    return out


def run_proofs(paths, devices=None, keep=False, decision_log=None, evidence_dir=None, video=True, as_base=False):
    """Preflight every file first: a broken proof fails before any device is touched."""
    evidence_root(decision_log, evidence_dir)   # a bad --decision-log or --evidence-dir fails before anything runs
    if devices is not None:
        check_devices(devices)
    checked = check_only(paths)
    if not all(c["ok"] for c in checked):
        return 2, dict(ok=False, preflight=checked)
    codes, summaries = [], []
    for p in paths:
        code, s = prove(p, devices, keep, decision_log, evidence_dir, video, as_base)
        codes.append(code)
        summaries.append(s)
        if code == 130:
            break
    worst = next((c for c in (130, 2, 1, env.EXIT_BUSY) if c in codes), 0)
    return worst, dict(ok=worst == 0, proofs=summaries)


if __name__ == "__main__":
    sys.exit("use bin/verify-ios prove")
