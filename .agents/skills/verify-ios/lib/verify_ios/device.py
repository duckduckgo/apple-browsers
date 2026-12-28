"""One target on this worktree's own simulator: set up, build, launch, doctor, act, observe.

Native UI goes through the driver (driver.py); page content through the app's AutomationServer (web.py).
"""
import json, os, shlex, signal, subprocess, sys, time
from functools import cached_property

from . import env
from .driver import XCUITestRunner
from .env import APP, APP_DD, BUNDLE, HOME, KEY, ROOT, RUNNER_DD, SKILL, Failed, RuntimeUnavailable, Unsupported, run
from .vt import vtrace
from .web import SUMMARY_JS, Web

# An existing install's ATB (install statistics), for install(install_statistics=True).
STATISTICS_GROUP = "group.com.duckduckgo.statistics"
STATISTICS_ATB_KEY, STATISTICS_ATB = "com.duckduckgo.statistics.atb.key", "v500-1"


def parse_locator(s):
    """id=x | label="x" | role=button label="x" | text="x" | contains="x" | web:css=sel | web:text="x"; optional nth=<n>."""
    if s.startswith("web:"):
        k, _, v = s[4:].partition("=")
        return {"web": k, "value": v.strip('"')}
    sel = {}
    for tok in shlex.split(s):
        k, _, v = tok.partition("=")
        sel[{"name": "label"}.get(k, k)] = v
    return {"sel": sel}


def launch_profile(flags, profile=None):
    """The app's -launchProfile JSON: a proof's PROFILE plus the pinned flags, or None when there is nothing to set."""
    body = dict(profile or {})
    if flags:
        body["featureFlags"] = dict(sorted(flags.items()))
    return json.dumps(body, sort_keys=True) if body else None


def flat_profile(profile, prefix=""):
    """A profile with nested objects spelled as dotted keys, as the app reads it: {"a": {"b": 1}} -> {"a.b": 1}."""
    out = {}
    for k, v in (profile or {}).items():
        if isinstance(v, dict) and v:
            out.update(flat_profile(v, f"{prefix}{k}."))
        else:
            out[f"{prefix}{k}"] = v
    return out


def internal_user_keys(profile):
    """The keys in `profile` the app honours only with "internalUser": true in the same profile (IOSLaunchSettings'
    `requires:`). Flags and experiments don't need it in UI-test mode, which every launch here uses."""
    return sorted(k for k in flat_profile(profile) if k == "privacyConfigURL" or k.startswith("debug.configURLs."))


def config_override_line(log, url):
    """The newest CONFIG_OVERRIDE_ result for `url` in the app's log, or None. The app logs one per launch with
    privacyConfigURL: APPLIED once it fetched and applied that configuration, FAILED otherwise."""
    lines = [line[line.index("CONFIG_OVERRIDE_"):].strip() for line in log.splitlines()
             if "CONFIG_OVERRIDE_" in line and f"source={url}" in line]
    return lines[-1] if lines else None


def launch_profile_line(log):
    """The newest LAUNCH_PROFILE_ result in the app's log, or None."""
    lines = [line[line.index("LAUNCH_PROFILE_"):].strip() for line in log.splitlines() if "LAUNCH_PROFILE_" in line]
    return lines[-1] if lines else None


def native(locator):
    loc = parse_locator(locator)
    if "web" in loc:
        raise Unsupported("web:* locators are read-only; act through the native tree (use web eval for setup only)")
    return loc["sel"]


def simctl_list(item):
    p = run(["xcrun", "simctl", "list", item, "-j"])
    if p.returncode:
        raise Failed(f"simctl list {item} failed: {p.stderr.strip()}")
    return json.loads(p.stdout)[item]


def select_runtime(profile, runtimes):
    """The newest available compatible iOS runtime, or None."""
    def version(runtime):
        return tuple(map(int, runtime["version"].split(".")))

    def compatible(runtime):
        if not runtime["isAvailable"] or not runtime["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-"):
            return False
        if profile.ios_major is not None and version(runtime)[0] != profile.ios_major:
            return False
        supported = runtime.get("supportedDeviceTypes")
        if supported is None:
            # Older simctl versions omit the compatibility list. Duo needs explicit support.
            return profile.ios_major is not None or (
                profile.device_type != "iPhone-Duo" and version(runtime)[0] >= 26)
        return any(device["identifier"] == profile.type_id for device in supported)

    return max(filter(compatible, runtimes), key=version, default=None)


def webkit_overlay(runtime):
    """XCTest needs the cryptex overlay for iOS 18.4 and 18.5."""
    if runtime["version"].split(".")[:2] not in (["18", "4"], ["18", "5"]) or not runtime.get("runtimeRoot"):
        return None
    path = os.path.join(runtime["runtimeRoot"], "System/Cryptexes/OS/usr/lib/swift")
    return path if os.path.isfile(os.path.join(path, "libswiftWebKit.dylib")) else None


def _stat(path):
    """[size, mtime_ns] of a build product, or None: a cheap check that it is still the one `build` made."""
    try:
        st = os.stat(path)
        return [st.st_size, st.st_mtime_ns]
    except OSError:
        return None


def _has_xctestrun():
    products = f"{RUNNER_DD}/Build/Products"
    return os.path.isdir(products) and any(f.endswith(".xctestrun") for f in os.listdir(products))


class Device:
    def __init__(self, device):
        if device not in env.TARGETS:
            raise Failed(f"unknown device {device!r}: choose from {', '.join(env.TARGETS)}")
        self.device = device
        self.profile = env.TARGETS[device]
        self.web_port, self.runner_port = env.ports(device)
        self.worktree_token = env.token()
        env.touch(device)   # keeps an explored or kept simulator from being reaped as idle while it's in use
        self._driver = None
        self._web = None
        self._udid = None
        self.language = None   # what the last launch pinned (env.LANGUAGE or a proof's own), for capture_conditions

    @property
    def name(self):
        return f"verify-ios-{KEY}-{self.device}"

    def _all(self):
        """Every simulator with this worktree's name, including unavailable ones (their runtime was removed).
        Looked up by name, never remembered across commands: each proof deletes its simulator when it ends."""
        return [dict(d, runtime=runtime) for runtime, devices in simctl_list("devices").items()
                for d in devices if d["name"] == self.name]

    @cached_property
    def runtime(self):
        return select_runtime(self.profile, simctl_list("runtimes"))

    def _find(self):
        """This worktree's usable simulator for the chosen runtime and device type, or None."""
        if self.runtime is None:
            return None
        return next((d for d in self._all() if d["isAvailable"] and d["runtime"] == self.runtime["identifier"]
                     and d["deviceTypeIdentifier"] == self.profile.type_id), None)

    @property
    def udid(self):
        if self._udid is None:
            found = self._find()
            if not found:
                raise Failed(f"no {self.device} simulator for this worktree (each proof deletes its own when it ends): "
                             f"run `--device {self.device} launch`")
            self._udid = found["udid"]
        return self._udid

    def require_runtime(self):
        if self.runtime is None:
            requirement = f"iOS {self.profile.ios_major}" if self.profile.ios_major else "iOS"
            raise RuntimeUnavailable(f"{self.device} needs an available {requirement} simulator runtime that supports "
                                     f"{self.profile.type_name}. Install it in Xcode Settings > Components, then retry.")
        return self.runtime

    def _ensure(self):
        """Find or create the simulator without booting it. True if it was created."""
        found = self._find()
        if found:
            self._udid = found["udid"]
            vtrace.decision("simulator", "adopt", options=["adopt", "create"], out=self._udid)
            return False
        vtrace.decision("simulator", "create", options=["adopt", "create"])
        runtime = self.require_runtime()
        p = run(["xcrun", "simctl", "create", self.name, self.profile.type_id, runtime["identifier"]])
        if p.returncode:
            raise Failed(f"simctl create failed for {self.device} on {self.runtime['identifier']}: {p.stderr.strip()}")
        self._udid = p.stdout.strip()
        return True

    @property
    def token(self):
        return env.device_token(self.worktree_token, self.udid)

    @property
    def web(self):
        if self._web is None:
            self._web = Web(self.web_port, self.token)
        return self._web

    @property
    def driver(self):
        if self._driver is None:
            self._driver = XCUITestRunner(self.udid, self.runner_port, self.token)
        return self._driver

    def _dev_state(self):
        return env.load_state().get("devices", {}).get(self.device, {})

    # setup / build -------------------------------------------------------------
    @vtrace.traced("device", "boot", attrs=lambda self: dict(stage="boot", device=self.device))
    def setup(self):
        """Create (or adopt) this worktree's simulator for the device, and boot it."""
        created = self._ensure()
        udid = self.udid
        run(["xcrun", "simctl", "boot", udid])
        p = run(["xcrun", "simctl", "bootstatus", udid, "-b"], timeout=300)
        if p.returncode:
            raise Failed("simulator did not finish booting", stderr=p.stderr.strip())
        self._driver = self._web = None
        return dict(udid=udid, name=self.name, created=created, runtime=self.runtime["identifier"],
                    ports=dict(web=self.web_port, runner=self.runner_port, fixture=env.fixture_port()))

    def booted(self):
        found = self._find()
        return bool(found) and found.get("state") == "Booted"

    def build(self, app=True, runner=True):
        """Build this worktree's app and the runner against this device's simulator (generic destinations fail)."""
        os.makedirs(f"{HOME}/logs", exist_ok=True)
        self._ensure()   # xcodebuild needs a concrete destination; it need not be booted
        out, jobs = {}, []
        if app:
            packages = ["-clonedSourcePackagesDirPath", env.PACKAGES, "-disableAutomaticPackageResolution"] if env.PACKAGES else []
            jobs.append(("app", ["xcodebuild", "-project", f"{ROOT}/iOS/DuckDuckGo-iOS.xcodeproj", "-scheme", "iOS Browser",
                                 "-configuration", "Debug", "-destination", f"platform=iOS Simulator,id={self.udid}",
                                 "-derivedDataPath", APP_DD, *packages, "-skipPackagePluginValidation",
                                 "-skipMacroValidation", "build"]))
        if runner:
            jobs.append(("runner", ["xcodebuild", "build-for-testing", "-project", f"{SKILL}/runner/VRunner.xcodeproj",
                                    "-scheme", "VRunner-iOS", "-destination", f"platform=iOS Simulator,id={self.udid}",
                                    "-derivedDataPath", RUNNER_DD]))
        source = env.source_stamp() if app else None
        runner_source = env.runner_stamp() if runner else None
        try:   # only for the usage pixel, so it never fails a build
            st = env.load_state()
            app_rec, runner_rec = st.get("appBuild") or {}, st.get("runnerBuild") or {}
            out["upToDate"] = [part for part, current in (
                ("app", source and app_rec.get("source") == source and app_rec.get("stat") == _stat(f"{APP}/DuckDuckGo")),
                ("runner", runner_source and runner_rec.get("source") == runner_source and _has_xctestrun()))
                if current]   # the same checks as check_build_current, from stamps computed here anyway and no hashing
        except Exception:
            pass
        for name, cmd in jobs:
            log = f"{HOME}/logs/{name}-build.log"
            t0 = time.time()
            with open(log, "w") as f:
                code = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT).returncode
            out[name] = dict(exit=code, secs=int(time.time() - t0), log=log)
            if code:
                env.update_state(lambda st: st.pop(f"{name}Build", None))
                raise Failed(f"{name} build failed (see {log})", **out)
        if runner:
            if env.runner_stamp() != runner_source:
                env.update_state(lambda st: st.pop("runnerBuild", None))
                raise Failed("the runner source changed while it was building; build again")
            env.update_state(lambda st: st.__setitem__("runnerBuild", dict(source=runner_source,
                                                                           at=time.strftime("%Y-%m-%dT%H:%M:%S%z"))))
        if app:
            if env.source_stamp() != source:
                env.update_state(lambda st: st.pop("appBuild", None))
                raise Failed("the app source changed while it was building; build again")
            built = dict(source=source, sha256=env.sha256(f"{APP}/DuckDuckGo"), stat=_stat(f"{APP}/DuckDuckGo"),
                         at=time.strftime("%Y-%m-%dT%H:%M:%S%z"))
            env.update_state(lambda st: st.__setitem__("appBuild", built))
            out["appSha"] = built["sha256"]
        return out

    @staticmethod
    def check_build_current():
        """Fail unless the app and the runner were built by `build` from their source as it is now."""
        st = env.load_state()
        stale = {}   # part → why it's stale
        built = st.get("appBuild")
        if not built:
            stale["app"] = "no record of how the app build was made"
        elif not os.path.exists(f"{APP}/DuckDuckGo") or env.sha256(f"{APP}/DuckDuckGo") != built["sha256"]:
            stale["app"] = "the app build product changed since `build` recorded it"
        elif env.source_stamp() != built["source"]:
            stale["app"] = "the app source changed since it was built"
        runner = st.get("runnerBuild")
        if not runner or not _has_xctestrun():
            stale["runner"] = "no record of a runner build"
        elif env.runner_stamp() != runner["source"]:
            stale["runner"] = "the runner source changed since it was built"
        if stale:
            fix = "build" if len(stale) == 2 else f"build --{next(iter(stale))}-only"
            raise Failed(f"stale build: {'; '.join(stale.values())}. Run `{fix}`", stale=sorted(stale))
        return built

    # app -----------------------------------------------------------------------
    def installed_sha(self):
        p = run(["xcrun", "simctl", "get_app_container", self.udid, BUNDLE, "app"])
        return None if p.returncode else env.sha256(os.path.join(p.stdout.strip(), "DuckDuckGo"))

    @vtrace.traced("device", "install", attrs=lambda self, fresh, **_: dict(stage="install", fresh=fresh))
    def install(self, fresh, onboarding=False, install_statistics=False):
        """Install this worktree's build. Every install skips onboarding (isOnboardingCompleted=true) unless
        `onboarding`. Then a fresh install deletes the key, so the app decides from its own state as it does for users,
        and a relaunch leaves it alone. `simctl spawn defaults` writes outside the app's container, so an uninstall
        keeps it. `install_statistics` (fresh only) writes an ATB into the statistics app group before the first launch,
        so the app starts as an install that already has install statistics (an existing user); an uninstall removes the
        group, so a plain fresh install never has one."""
        if not os.path.exists(APP):
            raise Failed(f"no app build at {APP}: run `build --app-only`")
        run(["xcrun", "simctl", "terminate", self.udid, BUNDLE])
        if fresh:
            run(["xcrun", "simctl", "uninstall", self.udid, BUNDLE])
        changed = fresh or self.installed_sha() != env.sha256(f"{APP}/DuckDuckGo")
        vtrace.decision("install", "fresh" if fresh else "install" if changed else "skip", options=["skip", "install", "fresh"])
        if changed:
            p = run(["xcrun", "simctl", "install", self.udid, APP])
            if p.returncode:
                raise Failed("simctl install failed", stderr=p.stderr.strip())
        writes = [("automationPort", "-int", str(self.web_port))]
        if not onboarding:
            writes.append(("isOnboardingCompleted", "-string", "true"))
        for k, t, v in writes:
            run(["xcrun", "simctl", "spawn", self.udid, "defaults", "write", BUNDLE, k, t, v], check=True)
        if fresh and install_statistics:
            p = run(["xcrun", "simctl", "get_app_container", self.udid, BUNDLE, STATISTICS_GROUP])
            if p.returncode:
                raise Failed("no statistics app group to write install statistics to", stderr=p.stderr.strip())
            prefs = os.path.join(p.stdout.strip(), "Library/Preferences", STATISTICS_GROUP)
            run(["xcrun", "simctl", "spawn", self.udid, "defaults", "write", prefs, STATISTICS_ATB_KEY, "-string",
                 STATISTICS_ATB], check=True)
        if fresh and onboarding:   # fails harmlessly when the key isn't there
            run(["xcrun", "simctl", "spawn", self.udid, "defaults", "delete", BUNDLE, "isOnboardingCompleted"])

    def identity(self, app=APP):
        p = run([f"{SKILL}/lib/ios_identity.sh", self.udid, app])
        try:
            return json.loads(p.stdout.strip().splitlines()[-1])
        except (IndexError, ValueError):
            return dict(ok=False, reason=(p.stdout[-200:] + p.stderr[-200:]).strip())

    @vtrace.traced("device", "launch", attrs=lambda self, fresh=False, **_: dict(stage="launch", fresh=fresh))
    def launch(self, fresh=False, flags=None, language=None, profile=None, onboarding=False, install_statistics=False,
               locked=False):
        """Install this worktree's build if it changed, start the runner, launch, and wait for a real ready signal.

        `flags` pins remote feature flags for this launch ({"newTabPageRedesign": True}) on top of env.PINNED_FLAGS, so
        a proof never depends on what the live privacy configuration currently says. `language` ({"language": "fr",
        "locale": "fr_FR"}) replaces env.LANGUAGE, the en-US the text locators assume. `profile` is a proof's PROFILE:
        more launch profile keys (settings, tabs, Duck.ai options), for a fresh install. `onboarding`: the proof starts on
        onboarding, so a fresh install doesn't skip it and the launch doesn't wait for the address bar.
        `install_statistics`: a fresh install starts with an ATB, as an existing user's does (see install).
        `locked`: App Lock covers the browser until the proof unlocks it, so the launch doesn't wait for the address bar.
        """
        t0 = time.time()
        flags = {**env.PINNED_FLAGS, **(flags or {})}
        language = language or env.LANGUAGE
        if not self.booted():
            self.setup()
        self._stop_runners(keep_udid=self.udid)
        for sim in self._all():
            if sim["state"] == "Booted" and sim["udid"] != self.udid:
                run(["xcrun", "simctl", "terminate", sim["udid"], BUNDLE])
        # Our own app suspended in the background (after `home`) keeps the port but doesn't answer: stop it first.
        run(["xcrun", "simctl", "terminate", self.udid, BUNDLE])
        if env.port_listening(self.web_port, "::1") and not self.web.ready_now():
            raise Failed(f"port {self.web_port} is taken by an app outside this simulator; refusing to drive it")
        self.install(fresh=fresh, onboarding=onboarding, install_statistics=install_statistics)
        started = self.driver.start()
        if started:
            env.update_state(lambda st: st.setdefault("devices", {}).setdefault(self.device, {}).setdefault("started", []).append(
                dict(processes=started, port=self.runner_port, udid=self.udid)))
        problem = env.flag_problem(flags)
        if problem:
            raise Failed(problem)
        # The app applies flag overrides only for internal users or in UI-test mode (AppDependencyProvider's
        # allowOverrides). UI-test mode is the narrower switch: it doesn't turn on internal-only features, so a profile
        # sets "internalUser" only for keys that need it (internal_user_keys; harness.profile_problem). The -ff.
        # arguments repeat the flags for builds from before launch profiles, such as an older base of `prove --base`,
        # which ignore -launchProfile.
        args = ["isRunningUITests", "-AppleLanguages", f"({language['language']})", "-AppleLocale", language["locale"]]
        launch_args = launch_profile(flags, profile)
        if launch_args:
            args += ["-launchProfile", launch_args]
        args += [a for name, on in sorted(flags.items()) for a in (f"-ff.{name}", "true" if on else "false")]
        since = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(time.time() - 1))
        launch_env = {"AUTOMATION_TOKEN": self.token}
        if overlay := webkit_overlay(self.runtime):
            launch_env["DYLD_LIBRARY_PATH"] = f"{overlay}:{RUNNER_DD}/Build/Products/Debug-iphonesimulator"
        self.driver.launch(launch_env, args)
        self.language = dict(language)
        with vtrace.span("device", "ready: contentBlockerReady") as ready:
            ready["_ok"] = is_ready = self.web.wait_ready(60) is not None
        if not is_ready:
            raise Failed(f"AutomationServer on [::1]:{self.web_port} never reported /contentBlockerReady true")
        profile_result = self.launch_profile_line(since) if launch_args else None
        if profile_result and not profile_result.startswith("LAUNCH_PROFILE_APPLIED"):
            raise Failed(f"the app rejected the launch profile: {profile_result}", profile=launch_args)
        if profile and not profile_result:   # the -ff. fallback covers flags only
            raise Failed("this build ignored -launchProfile, so PROFILE can't be applied: it needs a build with launch "
                         "profiles", profile=launch_args)
        config_url = flat_profile(profile).get("privacyConfigURL")
        override = self.config_override(since, config_url) if config_url else None
        if not (onboarding or locked):   # either covers the browser; the proof waits for its own first screen
            self.driver.wait({"id": "searchEntry"}, "exists", 20)
        ident = self.identity()
        if not ident.get("ok"):
            raise Failed("running app is not this worktree's build", build=ident)
        return dict(device=self.device, udid=self.udid, runtime=self.runtime["identifier"],
                    bundleId=BUNDLE, build=ident, driver=self.driver.name, flags=flags,
                    launchProfile=profile_result, **({"configOverride": override} if override else {}),
                    language=language, ports=dict(web=self.web_port, runner=self.runner_port),
                    readyMs=int((time.time() - t0) * 1000), runnerStarted=bool(started))

    def config_override(self, since, url, timeout=30):
        """Wait for the app to apply the privacy configuration served at `url` (privacyConfigURL); its log line."""
        deadline = time.time() + timeout
        while True:
            p = run(["xcrun", "simctl", "spawn", self.udid, "log", "show", "--start", since, "--style", "compact",
                     "--predicate", f'subsystem == "{BUNDLE}" AND category == "Configuration"'], timeout=60)
            line = config_override_line(p.stdout, url)
            if line and line.startswith("CONFIG_OVERRIDE_APPLIED"):
                return line
            if line or time.time() > deadline:
                raise Failed(f"the app didn't apply the privacy configuration at {url}: "
                             f"{line or 'no CONFIG_OVERRIDE_ line'}", hint="is the file served (steps.serve) and does the profile set internalUser?")
            time.sleep(1)

    def launch_profile_line(self, since):
        """The app's LAUNCH_PROFILE_ line logged since `since`, or None (a build from before launch profiles)."""
        p = run(["xcrun", "simctl", "spawn", self.udid, "log", "show", "--start", since, "--style", "compact",
                 "--predicate", f'subsystem == "{BUNDLE}" AND category == "LaunchProfile"'], timeout=60)
        return launch_profile_line(p.stdout)

    # capture conditions -----------------------------------------------------------
    def ui(self, option, value=None):
        """Read (or set) a simulator UI option: appearance (light|dark), content_size (Dynamic Type category)."""
        p = run(["xcrun", "simctl", "ui", self.udid, option, *([value] if value else [])])
        if p.returncode:
            raise Failed(f"simctl ui {option} {value or ''} failed", stderr=p.stderr.strip())
        return p.stdout.strip() if value is None else value

    def status_bar(self, fixed):
        """Fixed status bar (9:41, full battery and signal) so screenshots compare; or clear the override."""
        args = (["override", "--time", "9:41", "--batteryState", "charged", "--batteryLevel", "100",
                 "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4",
                 "--dataNetwork", "wifi"] if fixed else ["clear"])
        p = run(["xcrun", "simctl", "status_bar", self.udid, *args])
        if p.returncode:
            raise Failed("simctl status_bar failed", stderr=p.stderr.strip())

    def capture_conditions(self):
        """The device type, runtime and settings that affect a screenshot."""
        o = self.driver.orientation().get("orientation")
        overrides = run(["xcrun", "simctl", "status_bar", self.udid, "list"]).stdout
        return dict(runtime=self.runtime["identifier"], deviceType=self.profile.type_id,
                    appearance=self.ui("appearance"), textSize=self.ui("content_size"),
                    orientation=o if o and o != "unknown" else "portrait",
                    statusBar="fixed (9:41)" if "9:41" in overrides else "live",
                    **({"display": self.profile.capture_display} if self.profile.capture_display else {}),
                    **(self.language or {}))

    def foreground(self):
        """True if the app is running in the foreground (not crashed, not backgrounded)."""
        from .driver import APP_FOREGROUND
        return self.driver.state() == APP_FOREGROUND

    def reset(self, flags=None, language=None, profile=None, onboarding=False, install_statistics=False):
        """Known state: reinstall (clears app data, per-site permissions and pixel frequency state), launch, one blank tab,
        or the proof's PROFILE; onboarding showing instead when `onboarding`."""
        return self.launch(fresh=True, flags=flags, language=language, profile=profile, onboarding=onboarding,
                           install_statistics=install_statistics)

    def terminate(self):
        self.driver.terminate()
        return {}

    def home(self):
        return self.driver.home()

    def activate(self):
        return self.driver.activate()

    def open_link(self, url):
        p = run(["xcrun", "simctl", "openurl", self.udid, url])
        if p.returncode:
            raise Failed(f"simctl openurl failed: {(p.stderr or '').strip()[-200:]}")
        # iOS may ask "Open in “DuckDuckGo”?" (a SpringBoard prompt); not every link does.
        # SpringBoard ignores a tap while the prompt animates in, so press again when it stays up.
        prompted = False
        for last in (False, False, True):
            try:
                self.driver.alert("accept", "Open", 2 if prompted else 10)
                return dict(prompted=True)
            except Failed as e:
                code = ((e.extra or {}).get("runner") or {}).get("code")
                if code == "NOT_FOUND":
                    return dict(prompted=prompted)
                if code != "ALERT_STILL_SHOWN" or last:
                    raise
                prompted = True

    def doctor(self):
        checks = []
        found = self._find()
        checks.append(dict(name="simulator-exists", ok=bool(found), detail=found and found["udid"]))
        booted = self.booted()
        checks.append(dict(name="simulator-booted", ok=booted))
        checks.append(dict(name="app-build-present", ok=os.path.exists(APP), detail=APP))
        ident = self.identity() if booted else dict(ok=False, reason="simulator not booted")
        checks.append(dict(name="app-running", ok="pid" in ident, detail=ident.get("pid") or ident.get("reason")))
        checks.append(dict(name="build-is-this-worktree", ok=bool(ident.get("ok")), detail=ident))
        checks.append(dict(name="runner-alive", ok=booted and self.driver.alive(), detail=f"127.0.0.1:{self.runner_port}"))
        checks.append(dict(name="web-channel", ok=booted and self.web.ready_now(), detail=f"[::1]:{self.web_port}"))
        if not all(c["ok"] for c in checks):
            raise Failed("doctor found problems", checks=checks)
        return dict(checks=checks, worktree=ROOT, home=HOME)

    def _stop_runners(self, keep_udid=None):
        removed, remaining = [], []
        for record in self._dev_state().get("started", []):
            if keep_udid and record.get("udid") == keep_udid:
                remaining.append(record)
                continue
            res = XCUITestRunner.from_record(record, self.worktree_token).stop(record.get("processes", []))
            removed.append(res)
            if res.get("left"):
                remaining.append(dict(record, processes=res["left"]))
        if removed:
            env.update_state(lambda st: st["devices"][self.device].__setitem__("started", remaining))
        return removed, remaining

    def cleanup(self, shutdown=False, delete_sim=False):
        """Stop what this worktree started for the device, by recorded and re-checked process identity."""
        removed, survivors = self._stop_runners()
        sims = self._all()
        for sim in sims:
            if sim["state"] != "Booted":
                continue
            udid = sim["udid"]
            run(["xcrun", "simctl", "terminate", udid, BUNDLE])
            if shutdown or delete_sim:
                run(["xcrun", "simctl", "shutdown", udid])
                removed.append(f"shutdown:{udid}")
        if delete_sim:
            for sim in sims:
                p = run(["xcrun", "simctl", "delete", sim["udid"]])
                if p.returncode:
                    removed.append(dict(problems=[f"simctl delete {sim['udid']} failed: {p.stderr.strip()}"]))
                else:
                    removed.append(f"deleted:{sim['udid']}")
            self._udid = self._driver = self._web = None
        out = dict(removed=removed, evidenceKept=env.EVIDENCE)
        if survivors:
            out["left"] = [p["pid"] for s in survivors for p in s["processes"]]
        return out

    # observe -------------------------------------------------------------------
    def snapshot(self, web=False):
        r = self.driver.tree()
        lines = [f'{"  " * min(n["d"], 12)}{n["type"]} id={n["id"]!r} label={n["label"]!r} value={n["value"]!r} enabled={n["enabled"]}'
                 for n in r.get("nodes", []) if n["id"] or n["label"] or n["value"]]
        out = dict(focused=r.get("focused"), tree="\n".join(lines), nodes=len(r.get("nodes", [])))
        if web:
            out["web"] = json.loads(self.web.eval(SUMMARY_JS))
        return out

    def find(self, locator):
        loc = parse_locator(locator)
        matches = [m for m in [self.web.find(loc["web"], loc["value"])] if m] if "web" in loc else self.driver.find(loc["sel"])
        if not matches:
            raise Failed("no match", runner=dict(code="NOT_FOUND"))
        return dict(matches=matches)

    def get(self, locator, attr="value"):
        loc = parse_locator(locator)
        if "web" in loc:
            m = self.web.find(loc["web"], loc["value"])
            if not m:
                raise Failed("no web match", runner=dict(code="NOT_FOUND"))
            return dict(value=m["text"])
        el = self.driver.get(loc["sel"])
        return dict(value=el.get(attr or "value"), element=el)

    def wait(self, locator, state="visible", timeout=5):
        loc = parse_locator(locator)
        if "web" in loc:
            ok = {"exists": lambda m: m is not None, "visible": lambda m: bool(m and m["visible"]),
                  "enabled": lambda m: bool(m and m["visible"] and m["enabled"]),
                  "hidden": lambda m: m is None or not m["visible"]}[state]
            end = time.time() + timeout
            while time.time() < end:
                if ok(self.web.find(loc["web"], loc["value"])):
                    return {}
                time.sleep(0.25)
            raise Failed("timeout", runner=dict(code="TIMEOUT"))
        return dict(polls=self.driver.wait(loc["sel"], state, timeout).get("polls"))

    # act -------------------------------------------------------------------------
    @staticmethod
    def _result(r):
        return dict(matched=r.get("matched"), after=r.get("after"), **{k: r[k] for k in ("valueAfter", "pressed", "alert") if k in r})

    def tap(self, locator, at=None):
        return self._result(self.driver.tap(native(locator), at) if at else self.driver.tap(native(locator)))

    def long_press(self, locator, ms=800):
        return self._result(self.driver.long_press(native(locator), ms))

    def type(self, locator, text, submit=False):
        return self._result(self.driver.type(None if locator == "-" else native(locator), text + ("\n" if submit else "")))

    def clear(self, locator):
        el = self.driver.get(native(locator))
        value = el.get("value") or ""
        if not value or value == el.get("placeholder"):   # an empty field reports its placeholder as its value
            return dict(matched=el, after=None)
        return self._result(self.driver.type(native(locator), "\b" * len(value)))

    def key(self, combo):
        return self._result(self.driver.key(combo))

    def swipe(self, direction, locator=None):
        return self._result(self.driver.swipe(direction, native(locator) if locator else None))

    def scroll_to(self, locator):
        sel, height = native(locator), None
        for _ in range(12):
            matches = [m for m in self.driver.find(sel) if m.get("hittable")]
            if matches and height is None:
                height = (self.driver.orientation().get("window") or [0, float("inf")])[1]
            # XCUITest calls a list row hittable while it is still below the window, where a tap does nothing.
            if any(m["frame"][1] + m["frame"][3] <= height for m in matches):
                return dict(matched=matches[0])
            self.driver.swipe("up")
        raise Failed("not reachable by scrolling", runner=dict(code="NOT_FOUND"))

    def alert(self, action, button=None, timeout=5):
        return self._result(self.driver.alert(action, button, timeout))

    # evidence ------------------------------------------------------------------
    def screenshot(self, path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        display = self.profile.capture_display
        options = [f"--display={display}"] if display else []
        p = run(["xcrun", "simctl", "io", self.udid, "screenshot", *options, path])
        if p.returncode:
            raise Failed(f"screenshot failed: {p.stderr.strip()}")
        return path

    APP_LOG_LIMIT = 5_000_000   # characters, about 5 minutes of a proof; past it the end is kept, where a failure shows
    # The UI-test runner's accessibility queries are logged inside the app process (com.apple.dt.xctest), most of a
    # proof's log; the transcript already records every action, so they are left out.
    APP_LOG_PREDICATE = 'process == "DuckDuckGo" AND subsystem != "com.apple.dt.xctest"'

    def app_logs(self, path, since="5m", start=None):
        """The app's own log (`log show`, APP_LOG_PREDICATE) for the last `since`, or from `start` (epoch seconds)."""
        window = ["--start", time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(start))] if start else ["--last", since]
        p = run(["xcrun", "simctl", "spawn", self.udid, "log", "show", *window, "--style", "compact",
                 "--predicate", self.APP_LOG_PREDICATE], timeout=120)
        if p.returncode:
            raise Failed("log show failed", stderr=p.stderr.strip())
        out = p.stdout
        if len(out) > self.APP_LOG_LIMIT:
            out = f"[verify-ios: kept the last {self.APP_LOG_LIMIT} of {len(out)} characters]\n" + out[-self.APP_LOG_LIMIT:]
        with open(path, "w") as f:
            f.write(out)
        return path

    def data_container(self):
        p = run(["xcrun", "simctl", "get_app_container", self.udid, BUNDLE, "data"])
        if p.returncode:
            raise Failed("app not installed", stderr=p.stderr.strip())
        return p.stdout.strip()


# ---------------------------------------------------------------- fixture server (shared by all targets)
def _fixture_lock():
    import fcntl
    os.makedirs(HOME, exist_ok=True)
    lock = open(f"{HOME}/fixture.lock", "w")   # proofs for different targets may start or release it at the same time
    fcntl.flock(lock, fcntl.LOCK_EX)
    return lock


def _stop_fixture(fx):
    if fx and env.still_ours(fx):
        os.kill(fx["pid"], signal.SIGTERM)
    env.update_state(lambda st: st.pop("fixture", None))


def fixture(stop=False, user=None):
    """Serve the skill's fixture pages on this worktree's fixture port; returns the page URL prefix.
    `user` (a device, or "cli") records who needs the server, so a proof finishing on one device never stops it under
    a proof running on another. `stop=True` stops it regardless (callers hold every target lock)."""
    port = env.fixture_port()
    url = f"http://127.0.0.1:{port}/index.html?token="
    with _fixture_lock():
        fx, carried = env.load_state().get("fixture"), []
        if stop:
            _stop_fixture(fx)
            return dict(stopped=bool(fx))
        if fx and env.still_ours(fx) and "fixture_server.py" not in fx.get("command", ""):
            _stop_fixture(fx)   # a server from before /served/ existed; start the current one in its place
            carried, fx = fx.get("users", []), None
            for _ in range(50):
                if not env.port_listening(port):
                    break
                time.sleep(0.1)
        if fx and env.still_ours(fx) and env.port_listening(port):
            if user and user not in fx.get("users", []):
                env.update_state(lambda st: st["fixture"].setdefault("users", []).append(user))
            return dict(url=url, port=port, pid=fx["pid"], started=False)
        if env.port_listening(port):
            raise Failed(f"fixture port {port} is taken by something this worktree did not start")
        os.makedirs(f"{HOME}/logs", exist_ok=True)
        os.makedirs(env.served_dir(), exist_ok=True)
        p = subprocess.Popen([sys.executable, "-I", f"{SKILL}/lib/verify_ios/fixture_server.py", str(port), f"{SKILL}/fixture",
                              env.served_dir()],
                             stdout=open(f"{HOME}/logs/fixture.log", "a"), stderr=subprocess.STDOUT, start_new_session=True)
        for _ in range(100):
            if env.port_listening(port):
                break
            if p.poll() is not None:
                break
            time.sleep(0.1)
        if not env.port_listening(port):
            p.terminate()   # never leave an unrecorded server behind that would later block the port
            p.wait(5)
            raise Failed("fixture server did not start (see logs/fixture.log)")
        users = sorted(set(carried) | ({user} if user else set()))
        ident = dict(env.process_identity(p.pid), users=users)
        env.update_state(lambda st: st.__setitem__("fixture", ident))
        return dict(url=url, port=port, pid=p.pid, started=True)


def fixture_release(user):
    """`user` no longer needs the fixture server; stop it when nobody does."""
    with _fixture_lock():
        fx = env.load_state().get("fixture")
        if not fx:
            return dict(stopped=False)
        users = [u for u in fx.get("users", []) if u != user]
        if users:
            env.update_state(lambda st: st["fixture"].__setitem__("users", users))
            return dict(stopped=False, stillUsedBy=users)
        _stop_fixture(fx)
        return dict(stopped=True)


def info():
    sims = {d: (Device(d)._find() or {}).get("udid") for d in env.TARGETS}
    return dict(worktree=ROOT, key=KEY, home=HOME, app=APP, evidence=env.EVIDENCE, sims=sims,
                ports={d: dict(zip(("web", "runner"), env.ports(d))) for d in env.TARGETS} | {"fixture": env.fixture_port()})
