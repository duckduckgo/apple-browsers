"""Runs the macOS PIR agent in a local VM that the verify-macos-browser harness reserves and resets."""
from __future__ import annotations

import os
from pathlib import Path
import shlex
import subprocess
import tarfile
import time

import runtime
from runtime import RuntimeError, Runtime, _run, _sha, BUNDLES, MACOS_FLAG_ARGUMENTS

SSH_OPTIONS = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=15"]
HARNESS = Path(".agents/skills/verify-macos-browser/scripts/verify.sh")
# The CI configuration signs with Developer ID and a match profile, so the app runs in any VM without device
# registration. It builds packages in release, which compiles out the PIR debug server; these flags put DEBUG back
# everywhere. -Onone because the Swift compiler crashes on swift-issue-reporting built with DEBUG under -O.
CI_BUILD_SETTINGS = ["DEPLOYMENT_LOCATION=NO", "SWIFT_OPTIMIZATION_LEVEL=-Onone",
                     "OTHER_SWIFT_FLAGS=$(inherited) -DDEBUG -DPIR_DEBUG_TOOLING"]
DEBUG_SYMBOLS = (b"DebugModeRunner", b"PIRDebugLaunchOptions", b"DebugActionSnapshots", b"StandalonePIRDebugServer")
LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
DBP_DEFAULTS = ("$HOME/Library/Group Containers/HKE973VLUW.com.duckduckgo.macos.browser.dbp.debug/Library/Preferences/"
                "HKE973VLUW.com.duckduckgo.macos.browser.dbp.debug.plist")
SNAPSHOT_INTERVAL = 10
UNIFIED_LOG_LIMIT = 5_000_000

# Reads KEY=VALUE lines from stdin, so the environment (and a supplied token) never appears in ssh arguments.
OPEN_SH = r'''set -euo pipefail
app=${1/#\~/$HOME}; out=${2/#\~/$HOME}; err=${3/#\~/$HOME}; shift 3
envs=()
while IFS= read -r line; do envs+=(--env "$line"); done
: > "$out"; : > "$err"; chmod 600 "$out" "$err"
date +%s
open -n -g -a "$app" --stdout "$out" --stderr "$err" "${envs[@]}" --args "$@"'''
IDENTITY_SH = r'''export LC_ALL=C; exe=${1/#\~/$HOME}
for _ in $(seq 60); do pid=$(pgrep -f -- "$exe" | head -1 || true); [[ -n "$pid" ]] && break; sleep 0.5; done
[[ -n "$pid" ]] || exit 3
printf "%s\n%s\n%s\n%s\n%s\n" "$pid" "$(ps -o lstart= -p "$pid" | xargs)" "$(ps -o comm= -p "$pid")" \
    "$(shasum -a 256 "$exe" | cut -d" " -f1)" "$(shasum -a 256 "$exe.debug.dylib" 2>/dev/null | cut -d" " -f1)"'''
ALIVE_SH = r'''export LC_ALL=C; [[ "$(ps -o lstart= -p "$1" 2>/dev/null | xargs)" == "$2" && "$(ps -o comm= -p "$1" 2>/dev/null)" == "$3" ]]'''
STOP_SH = r'''export LC_ALL=C
ours() { [[ "$(ps -o lstart= -p "$1" 2>/dev/null | xargs)" == "$2" && "$(ps -o comm= -p "$1" 2>/dev/null)" == "$3" ]]; }
ours "$@" || exit 0
kill -TERM "$1"
for _ in $(seq 50); do ours "$@" || exit 0; sleep 0.1; done
exit 1'''
LISTENER_SH = r'''export LC_ALL=C
pids=$(lsof -nP -a -iTCP@127.0.0.1:"$1" -sTCP:LISTEN -t | sort -u)
[[ $(wc -l <<< "$pids") -eq 1 && -n "$pids" ]] || exit 3
# launchd starts a login item with its label as argv[0], so ps shows the label; lsof's first txt entry is the executable.
printf "%s\n%s\n%s\n" "$pids" "$(ps -o lstart= -p "$pids" | xargs)" "$(lsof -a -p "$pids" -d txt -Fn | sed -n "s/^n//p" | head -1)"'''
BOOTOUT_SH = 'launchctl bootout "gui/$(id -u)/$1" 2>/dev/null'
HASH_SH = r'''shasum -a 256 "$1" | cut -d" " -f1; shasum -a 256 "$1.debug.dylib" 2>/dev/null | cut -d" " -f1'''


class VMRuntime(Runtime):
    def __init__(self, platform, evidence, instance, port, target="vm", keep=False, pir_environment="production", **_):
        if platform != "macos":
            raise RuntimeError("A VM target runs only the macOS PIR agent")
        if keep:
            raise RuntimeError("--keep applies only to iOS")
        super().__init__(platform, evidence, instance, port, pir_environment=pir_environment)
        self.target = "auto" if target == "vm" else target
        self.base = self.root / "DerivedData" / "ddg-check-pir" / "vm"
        self.derived = self.base / "build"
        self.deployment = self.derived
        self.state = self.base / "build.json"
        self.stdout = self.base / f"native-{instance}.stdout.log"
        self.stderr = self.base / f"native-{instance}.stderr.log"
        self.topic = "pir-" + instance[:8]
        self.harness_dir = self.evidence / "vm-harness"
        self.host = None
        self.remote = f"~/verify/{self.topic}"
        self._tunnel = None
        self._token = None
        self._launched_at = None
        self._alive_checked = 0
        self._snapshots_copied = 0
        self._receipt_remote = None
        self._listener = None
        self._agent = None

    # Build

    def _xcode(self):
        return ["xcodebuild", "-project", str(self.root / "macOS/DuckDuckGo-macOS.xcodeproj"), "-scheme", "macOS Browser",
                "-configuration", "CI", "-destination", "platform=macOS", "-derivedDataPath", str(self.derived),
                "-skipPackagePluginValidation", "-skipMacroValidation", "-skipPackageUpdates", *CI_BUILD_SETTINGS]

    def _browser_path(self, settings):
        browser = (Path(settings["TARGET_BUILD_DIR"]) / settings["FULL_PRODUCT_NAME"]).resolve()
        if not browser.is_relative_to(self.derived.resolve()):
            raise RuntimeError("The CI browser points outside isolated DerivedData")
        return browser

    def _settings(self):
        log = self.base / f"build-settings-{self.instance}.log"
        output = _run([*self._xcode(), "-showBuildSettings", "-json"], self.root, 600, env=self._build_environment(),
                      log_path=log)
        candidates = [entry["buildSettings"] for entry in runtime._json(output)
                      if entry.get("buildSettings", {}).get("PRODUCT_BUNDLE_IDENTIFIER") == runtime.BROWSER_BUNDLE]
        if len(candidates) != 1:
            raise RuntimeError("Build settings did not identify one CI browser product", log_path=log)
        selected = {key: candidates[0][key] for key in ("TARGET_BUILD_DIR", "FULL_PRODUCT_NAME", "PRODUCT_BUNDLE_IDENTIFIER",
                                                        "BUILT_PRODUCTS_DIR")}
        self._browser_path(selected)
        return selected

    @staticmethod
    def _build_environment():
        return {**runtime._child_environment(), "SPM_FORCE_DEBUG": "1"}

    def _product(self, settings):
        product = super()._product(settings)
        executable = Path(product["executable"])
        binaries = [executable] + [path for path in [executable.with_name(executable.name + ".debug.dylib")] if path.is_file()]
        contents = b"".join(path.read_bytes() for path in binaries)
        missing = [symbol.decode() for symbol in DEBUG_SYMBOLS if symbol not in contents]
        if missing:
            raise RuntimeError(f"The CI PIR agent lacks the debug tooling ({', '.join(missing)}); "
                               "the DEBUG and PIR_DEBUG_TOOLING flags did not reach it")
        # Under -Onone the executable is a stub that keeps its hash across builds; the code is in the debug dylib.
        dylib = {"debugDylibSHA256": _sha(binaries[1])} if len(binaries) > 1 else {}
        return {**product, **dylib, "debugSymbols": [symbol.decode() for symbol in DEBUG_SYMBOLS]}

    def build(self):
        self._acquire(True)
        try:
            settings = self._settings()
            before = self._source()
            self.state.unlink(missing_ok=True)
            log = self.base / f"build-{self.instance}.log"
            _run([*self._xcode(), "build"], self.root, 3600, env=self._build_environment(), log_path=log)
            if self._source() != before:
                raise RuntimeError("Source changed during the build; rebuild before running", log_path=log)
            metadata = {"platform": "macos", "target": "vm", "configuration": "CI", "sourceSHA256": before,
                        "product": self._product(settings), "settings": settings, "builtAt": time.time(),
                        "root": str(self.root), "buildLog": str(log)}
            temporary = self.state.with_suffix(".tmp")
            temporary.write_text(runtime.json.dumps(metadata, indent=2) + "\n")
            temporary.replace(self.state)
            return metadata
        finally:
            self._release()

    # VM access

    def _ssh(self, script, *args, stdin=None, timeout=60, binary=False):
        command = ["ssh", *SSH_OPTIONS, self.host, "bash -c " + shlex.quote(script) + " verify " + shlex.join(map(str, args))]
        try:
            result = subprocess.run(command, input=stdin, capture_output=True, text=not binary, timeout=timeout)
        except subprocess.TimeoutExpired as error:
            raise RuntimeError(f"ssh to {self.host} timed out after {timeout}s") from error
        return result

    def _harness(self, *args, timeout=300):
        settings = {key: value for key, value in os.environ.items() if key.startswith("VERIFY_")}
        environment = {**runtime._child_environment(), **settings, "VERIFY_RUN_DIR": str(self.harness_dir)}
        result = subprocess.run(["bash", str(self.root / HARNESS), *args], cwd=self.root, env=environment,
                                capture_output=True, text=True, timeout=timeout)
        (self.harness_dir / f"{args[0]}.log").write_text(result.stdout + result.stderr)
        return result

    def _reserve_vm(self):
        self.harness_dir.mkdir(mode=0o700)
        result = self._harness("vm", self.topic, self.target)
        if result.returncode:
            raise RuntimeError(f"No VM reserved: {(result.stdout + result.stderr).strip().splitlines()[-1:]}")
        self.host = (self.harness_dir / "vm").read_text().strip()
        # The reservation is exclusive, so any agent left in ~/verify/pir-* or registered with launchd by a seed is from
        # an attempt that died.
        self._ssh(BOOTOUT_SH + '; pkill -f "/verify/pir-[0-9a-f]*/" || true', BUNDLES["macos"])

    def _copy(self, product):
        browser = Path(product["browserPath"])
        self._ssh('rm -rf "$HOME/verify/$1"; mkdir -p "$HOME/verify/$1"', self.topic).check_returncode()
        archive = subprocess.Popen(["tar", "-cf", "-", browser.name], cwd=browser.parent, stdout=subprocess.PIPE)
        # tar, not scp -r: scp follows the frameworks' symlinks and breaks the signature.
        copy = subprocess.run(["ssh", *SSH_OPTIONS, self.host, f"cd ~/verify/{self.topic} && tar -xf -"],
                              stdin=archive.stdout, capture_output=True, timeout=600)
        archive.stdout.close()
        if archive.wait(timeout=60) or copy.returncode:
            raise RuntimeError(f"Copying the CI browser to {self.host} failed")
        relative = Path(product["executable"]).relative_to(browser.parent)
        return f"{self.remote}/{relative.parent.parent.parent}", f"{self.remote}/{relative}"

    def _remote_path(self, product, local):
        return f"{self.remote}/{Path(local).relative_to(Path(product['browserPath']).parent)}"

    def _start_tunnel(self):
        self._tunnel = subprocess.Popen(["ssh", *SSH_OPTIONS, "-N", "-o", "ExitOnForwardFailure=yes",
                                         "-L", f"127.0.0.1:{self.port}:127.0.0.1:{self.port}", self.host],
                                        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

    def _alive(self):
        if self._tunnel is not None and self._tunnel.poll() is not None:
            raise RuntimeError(f"The ssh tunnel to {self.host} exited: {self._tunnel.stderr.read().decode(errors='replace')[-300:]}")
        if time.monotonic() - self._alive_checked < 2:
            return True
        self._alive_checked = time.monotonic()
        identity = self.identity
        return self._ssh(ALIVE_SH, identity["pid"], identity["started"], identity["executable"]).returncode == 0

    # Launch

    def launch(self, access_token=None):
        if access_token is not None and (not isinstance(access_token, str) or not access_token
                                         or len(access_token.encode("utf-8")) > 65_536
                                         or any(c.isspace() or ord(c) < 32 or 127 <= ord(c) <= 159 for c in access_token)):
            raise RuntimeError("Invalid supplied PIR credential")
        metadata, product = self._verified_build()
        self._reserve_port()
        self._token = access_token
        self._reserve_vm()
        agent_app, agent_executable = self._copy(product)
        environment = {"PIR_DEBUG_SERVER": "true", "PIR_DEBUG_PORT": str(self.port),
                       "PIR_DEBUG_INSTANCE_ID": self.instance, "PIR_DEBUG_ENVIRONMENT": self.pir_environment}
        if access_token is not None:
            environment["PIR_DEBUG_ACCESS_TOKEN"] = access_token
        if self.snapshots_enabled:
            (self.evidence / "snapshots").mkdir(mode=0o700)
            environment["PIR_DEBUG_SNAPSHOTS"] = "1"
            environment["PIR_DEBUG_SNAPSHOT_DIRECTORY"] = self._remote_home(f"{self.remote}/snapshots")
        arguments = [*MACOS_FLAG_ARGUMENTS, "-pirDebugServer", "true", "-pirDebugPort", str(self.port),
                     "-pirDebugInstanceID", self.instance, "-pirDebugEnvironment", self.pir_environment]
        self._launch_attempted = True
        opened = self._ssh(OPEN_SH, agent_app, f"{self.remote}/agent.stdout.log", f"{self.remote}/agent.stderr.log",
                           *arguments, stdin="".join(f"{key}={value}\n" for key, value in environment.items()))
        if opened.returncode:
            raise RuntimeError(f"open in {self.host} failed: {self._safe(opened.stderr)[-300:]}")
        self._launched_at = int(opened.stdout.split()[0])
        found = self._ssh(IDENTITY_SH, agent_executable, timeout=90)
        if found.returncode:
            raise RuntimeError(f"No PIR agent process in {self.host} after 30 s")
        pid, started, executable, sha, dylib_sha = (found.stdout.splitlines() + [""] * 5)[:5]
        self.app = {"pid": int(pid), "bundleId": BUNDLES["macos"]}
        self.identity = {"pid": int(pid), "started": started, "executable": executable}
        if sha != product["sha256"] or dylib_sha != product.get("debugDylibSHA256", ""):
            raise RuntimeError("The agent copied to the VM does not match the recorded build")
        self._start_tunnel()
        self._ready()
        harness = self.harness_dir / "vm.json"
        return {"platform": "macos", "target": "vm", "instanceID": self.instance, "port": self.port,
                "process": self.identity, "product": product, "simulator": None,
                "vm": {**runtime.json.loads(harness.read_text()), "topic": self.topic, "launchedAt": self._launched_at},
                "sourceSHA256": metadata["sourceSHA256"], "pirEnvironment": self.pir_environment}

    def launch_scheduler(self, mode, profile_json, brokers=()):
        """Opens the copied browser in the VM to seed its PIR store; its login item then serves the debug API on the port."""
        if mode not in ("seed", "reseed"):
            raise RuntimeError("Managed scheduler launches require seed or reseed")
        metadata, product = self._verified_build()
        try:
            self._reserve_port()
        except RuntimeError as error:
            raise RuntimeError(f"Local port {self.port} is in use, so the tunnel to the VM's agent can't open. A local seed "
                               f"leaves its agent registered; stop it with `launchctl bootout gui/{os.getuid()}/"
                               f"{BUNDLES['macos']}` and rerun.") from error
        self._reserve_vm()
        self._copy(product)
        # SMAppService reports the embedded login item as not found until LaunchServices knows the copied bundle.
        self._ssh(f'{LSREGISTER} -f -R "${{1/#\\~/$HOME}}"', self._remote_path(product, product["browserPath"])).check_returncode()
        # The VM's fresh privacy configuration has Freemium off, and the browser offboards the seed's Freemium profile.
        self._ssh(f'defaults write "{DBP_DEFAULTS}" freemium.dbp.feature.flag.override -bool true').check_returncode()
        self._receipt_remote = self._remote_home(f"{self.remote}/scheduler-receipt.json")
        self._agent = (product, self._remote_home(self._remote_path(product, product["executable"])))
        environment = {"PIR_SCHEDULER_MODE": mode, "PIR_SCHEDULER_INSTANCE_ID": self.instance,
                       "PIR_PROFILE_JSON": profile_json, "PIR_SCHEDULER_RECEIPT": self._receipt_remote}
        if brokers:
            environment["PIR_SCHEDULER_BROKERS"] = runtime.json.dumps(list(brokers))
        if any("\n" in value for value in environment.values()):
            raise RuntimeError("Scheduler launch values must fit on one line")
        self._launch_attempted = True
        opened = self._ssh(OPEN_SH, self._remote_path(product, product["browserPath"]), f"{self.remote}/agent.stdout.log",
                           f"{self.remote}/agent.stderr.log",
                           stdin="".join(f"{key}={value}\n" for key, value in environment.items()))
        if opened.returncode:
            raise RuntimeError(f"open in {self.host} failed: {opened.stderr[-300:]}")
        self._launched_at = int(opened.stdout.split()[0])
        found = self._ssh(IDENTITY_SH, self._remote_path(product, product["browserExecutable"]), timeout=90)
        if found.returncode:
            raise RuntimeError(f"No DEBUG browser process in {self.host} after 30 s")
        pid, started, executable, sha = (found.stdout.splitlines() + [""] * 4)[:4]
        self.app = {"pid": int(pid), "bundleId": runtime.BROWSER_BUNDLE}
        self.identity = {"pid": int(pid), "started": started, "executable": executable}
        if sha != product["browserSHA256"]:
            raise RuntimeError("The browser copied to the VM does not match the recorded build")
        self._start_tunnel()
        harness = self.harness_dir / "vm.json"
        return {"platform": "macos", "target": "vm", "instanceID": self.instance, "port": self.port,
                "process": self.identity, "product": product,
                "vm": {**runtime.json.loads(harness.read_text()), "topic": self.topic, "launchedAt": self._launched_at},
                "sourceSHA256": metadata["sourceSHA256"]}

    def scheduler_receipt(self):
        deadline = time.monotonic() + runtime.SCHEDULER_SETUP_TIMEOUT
        while time.monotonic() < deadline:
            raw = self._ssh('cat -- "$1" 2>/dev/null', self._receipt_remote).stdout
            if raw:
                try:
                    receipt = runtime.json.loads(raw)
                except ValueError:
                    receipt = None
                if receipt is not None:
                    (self.evidence / "scheduler-launch.json").write_text(raw)
                    return receipt
            identity = self.identity
            if self._ssh(ALIVE_SH, identity["pid"], identity["started"], identity["executable"]).returncode:
                raise RuntimeError("The DEBUG browser exited before reporting scheduler setup")
            time.sleep(1)
        raise RuntimeError(f"The DEBUG browser did not report scheduler setup within {runtime.SCHEDULER_SETUP_TIMEOUT} seconds")

    def listener_identity(self, platform, port, deadline):
        """The VM process on the debug port, checked against the recorded agent; local paths stand in for the VM's."""
        if self._tunnel is not None and self._tunnel.poll() is not None:
            raise RuntimeError(f"The ssh tunnel to {self.host} exited: {self._tunnel.stderr.read().decode(errors='replace')[-300:]}")
        timeout = min(30, max(1, deadline - time.monotonic()))
        found = self._ssh(LISTENER_SH, port, timeout=timeout)
        if found.returncode:
            raise RuntimeError("scheduler port does not identify one listening process in the VM")
        pid, started, executable = (found.stdout.splitlines() + [""] * 3)[:3]
        product, agent = self._agent
        if executable != agent:
            raise RuntimeError(f"scheduler listener in the VM is {executable!r}, not this attempt's PIR agent {agent!r}")
        if self._listener is None or self._listener[:2] != (pid, started):
            hashes = (self._ssh(HASH_SH, executable, timeout=120).stdout.splitlines() + [""] * 2)[:2]
            if hashes != [product["sha256"], product.get("debugDylibSHA256", "")]:
                raise RuntimeError("The PIR agent in the VM does not match the recorded build")
            self._listener = (pid, started)
        return {"pid": int(pid), "started": started, "executable": product["executable"], "vmExecutable": executable,
                "bundleId": BUNDLES["macos"], "bundlePath": str(Path(product["executable"]).parents[2])}

    def _remote_home(self, path):
        home = self._ssh('printf %s "$HOME"').stdout.strip()
        return path.replace("~", home, 1)

    def _safe(self, text):
        return text.replace(self._token, "[REDACTED]") if self._token else text

    # Evidence

    def collect_snapshots(self, force=False):
        if not self.snapshots_enabled or self.host is None:
            return
        if not force and time.monotonic() - self._snapshots_copied < SNAPSHOT_INTERVAL:
            return
        self._snapshots_copied = time.monotonic()
        directory = self.evidence / "snapshots"
        have = {path.name for path in directory.iterdir()}
        listing = self._ssh('cd "$HOME/verify/$1/snapshots" 2>/dev/null || exit 0; '
                            'find . -maxdepth 1 -type f \\( -name "*.png" -o -name "*.unavailable" \\) ! -name ".*" '
                            '-exec basename {} \\;', self.topic)
        wanted = sorted(set(listing.stdout.split()) - have)
        if not wanted:
            return
        staging = self.evidence / ".vm-snapshots"
        staging.mkdir(mode=0o700, exist_ok=True)
        archive = staging / "copy.tar"
        result = self._ssh('cd "$HOME/verify/$1/snapshots" && shift && tar -cf - -- "$@"', self.topic, *wanted,
                           binary=True, timeout=120)
        if result.returncode:
            raise RuntimeError(f"Copying snapshots from {self.host} failed")
        archive.write_bytes(result.stdout)
        with tarfile.open(archive) as bundle:
            members = [member for member in bundle.getmembers()
                       if member.isfile() and member.name in wanted and "/" not in member.name]
            bundle.extractall(staging, members=members)
        for name in wanted:
            source = staging / name
            if source.is_file() and not source.is_symlink() and not (directory / name).exists():
                source.replace(directory / name)
        for path in staging.iterdir():
            path.unlink()
        staging.rmdir()

    def _pull_logs(self):
        """Copies the agent's stdout, stderr and unified log next to the evidence; a token in them is redacted."""
        if self.identity is None:
            return
        script = ('cat "$HOME/verify/$1/agent.$2.log" 2>/dev/null' )
        for stream, local in (("stdout", self.stdout), ("stderr", self.stderr)):
            local.write_text(self._safe(self._ssh(script, self.topic, stream).stdout))
        shown = self._ssh('/usr/bin/log show --start "$(date -r "$1" "+%Y-%m-%d %H:%M:%S")" --style compact '
                          '--predicate "processID == $2 || processID == $3"', self._launched_at, self.identity["pid"],
                          self._listener[0] if self._listener else self.identity["pid"], timeout=300).stdout
        leaked = self._token is not None and self._token in shown
        if len(shown) > UNIFIED_LOG_LIMIT:
            shown = f"# truncated: kept the last {UNIFIED_LOG_LIMIT} characters of {len(shown)}\n" + shown[-UNIFIED_LOG_LIMIT:]
        path = self.evidence / "vm-agent-unified.log"
        path.write_text(self._safe(shown))
        path.chmod(0o600)
        if leaked:
            raise RuntimeError("The supplied credential appeared in the VM's unified log; it was redacted in evidence")

    # Cleanup

    def stop(self):
        if self._closed:
            return {"stopped": True, "alreadyStopped": True}
        problems, result = [], {"vm": self.host}

        def attempt(step, action):
            try:
                action()
            except Exception as error:
                problems.append(f"{step}: {type(error).__name__}: {error}")

        def stop_owned():
            identity = self.identity
            if self._ssh(STOP_SH, identity["pid"], identity["started"], identity["executable"], timeout=30).returncode:
                raise RuntimeError("the owned PIR process in the VM did not stop")
            self.app = None
            self._launch_attempted = False

        def stop_unidentified():
            self._ssh('pkill -f "/verify/$1/" || true', self.topic)
            self._launch_attempted = False

        def close_tunnel():
            self._tunnel.terminate()
            self._tunnel.wait(timeout=5)
            self._tunnel = None

        def release():
            if self._harness("cleanup", self.topic).returncode:
                raise RuntimeError(f"the harness did not release {self.host}")

        try:
            if self.host is not None:
                attempt("snapshots", lambda: self.collect_snapshots(force=True))
                attempt("logs", self._pull_logs)
                if self.identity is not None:
                    attempt("stop", stop_owned)
                elif self._launch_attempted:
                    attempt("stop", stop_unidentified)
                if self._receipt_remote is not None:
                    # The seed's browser registers its login item with launchd, which restarts a killed agent.
                    attempt("bootout", lambda: self._ssh(BOOTOUT_SH + '; pkill -f "/verify/$2/" || true',
                                                         BUNDLES["macos"], self.topic))
                if not problems or self.app is None:
                    attempt("delete", lambda: self._ssh('rm -rf "$HOME/verify/$1"', self.topic))
        finally:
            # A VM that stops answering mid-cleanup must still lose its tunnel and its reservation.
            if self._tunnel is not None:
                attempt("tunnel", close_tunnel)
            if self.harness_dir.is_dir() and (self.harness_dir / "vm").is_file():
                attempt("release", release)
            self._release()
        if problems:
            raise RuntimeError("; ".join(problems))
        for path in (self.stdout, self.stderr):
            path.unlink(missing_ok=True)
        self._closed = True
        return {**result, "stopped": True, "released": True}
