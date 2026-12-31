"""Run the same compiled browser tests against local Alpha builds."""

from contextlib import contextmanager
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

import results


SCHEME = "iOS Performance UI Tests"
TARGET = "PerformanceUITests"
RUNNER = f"{TARGET}-Runner.app"
APP = "DuckDuckGo-Alpha.app"


def digest(path):
    sha = hashlib.sha256()
    for item in sorted(path.rglob("*")) if path.is_dir() else [path]:
        if item.is_file():
            sha.update(str(item.relative_to(path)).encode() + b"\0")
            with item.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    sha.update(block)
    return sha.hexdigest()


@dataclass(frozen=True)
class Product:
    path: Path
    platform: str

    @property
    def binaries(self):
        return self.path / "Binaries" / "0" / f"Alpha-{self.platform}"

    def identity(self):
        root = self.path
        tests = plistlib.loads((root / "Info.plist").read_bytes())["Tests"]
        if len(tests) != 1 or tests[0]["Scheme"] != SCHEME:
            raise ValueError(f"Expected one {SCHEME} test configuration in {root}")
        config = root / tests[0]["xctestrun"]
        target = plistlib.loads(config.read_bytes()).get(TARGET)
        if not target:
            raise ValueError(f"Missing {TARGET} in {config}. Rebuild with the {SCHEME} scheme.")
        prefix = f"__TESTROOT__/Alpha-{self.platform}/"
        if (target["UITargetAppPath"] != prefix + APP or target["TestHostPath"] != prefix + RUNNER
                or target["OnlyTestIdentifiers"] != ["BrowserPerformanceTests"]):
            raise ValueError(f"Unexpected target or platform in {config}")
        app = self.binaries / APP
        runner = self.binaries / RUNNER
        info = plistlib.loads((app / "Info.plist").read_bytes())
        if (info["CFBundleIdentifier"] != "com.duckduckgo.mobile.ios.alpha"
                or info["DTPlatformName"] != self.platform
                or not (app / info["CFBundleExecutable"]).is_file()
                or not (runner / "PlugIns" / f"{TARGET}.xctest" / TARGET).is_file()):
            raise ValueError(f"Missing Alpha app or performance test runner in {root}")
        return {
            "app": digest(app), "runner": digest(runner), "config": digest(config),
            "sdk": info["DTSDKName"], "xcode": info["DTXcodeBuild"],
        }


@contextmanager
def prepare(baseline, candidate):
    """Keep signed products intact. Only the temporary copy uses a different runner."""
    a = baseline.identity()
    if candidate is None:
        yield {"A": baseline, "B": baseline}, {"A": a, "B": a}
        return
    b = candidate.identity()
    if a["app"] == b["app"]:
        raise ValueError("The apps are identical. Use calibrate for an A/A comparison.")
    if any(a[key] != b[key] for key in ("sdk", "xcode", "config")):
        raise ValueError("Use the same SDK, Xcode and test configuration for both builds.")
    with tempfile.TemporaryDirectory(prefix="browser-comparison-") as folder:
        if a["runner"] != b["runner"]:
            staged = Product(Path(folder) / "candidate.xctestproducts", candidate.platform)
            shutil.copytree(candidate.path, staged.path, symlinks=True, ignore=shutil.ignore_patterns(RUNNER))
            shutil.copytree(baseline.binaries / RUNNER, staged.binaries / RUNNER, symlinks=True)
            b["runner"] = a["runner"]
            if staged.identity() != b:
                raise ValueError("Staged product differs from the expected app and runner.")
            candidate = staged
        yield {"A": baseline, "B": candidate}, {"A": a, "B": b}


def check_action_log(bundle, product):
    # Simulator action logs include the full source paths. A phone may only log installed paths.
    action = json.loads(subprocess.check_output([
        "xcrun", "xcresulttool", "get", "log", "--type", "action", "--compact", "--path", str(bundle)
    ]))
    paths = set()
    animation_warning = False
    pending = [action]
    while pending:
        node = pending.pop()
        if isinstance(node, dict):
            title = node.get("shortTitle", "")
            if title.startswith("Launching from ") and ".xctestproducts/" in title:
                paths.add(Path(title[len("Launching from "):]).resolve())
            pending.extend(node.values())
        elif isinstance(node, list):
            pending.extend(node)
        elif isinstance(node, str) and "App animations complete notification not received" in node:
            animation_warning = True
    expected = {(product.binaries / name).resolve() for name in (RUNNER, APP)}
    if (paths or product.platform == "iphonesimulator") and paths != expected:
        raise ValueError(f"Launch paths did not match {product.path}. Inspect the Xcode action log.")
    return {"launch_paths_verified": bool(paths), "animation_wait_warning": animation_warning}


def run_batch(product, plan, directory, name):
    if not plan["allow_tab_reset"]:
        raise ValueError("Tests replace all Alpha tabs. Use --allow-tab-reset with a disposable installation.")
    bundle = directory / f"{name}.xcresult"
    simulator = product.platform == "iphonesimulator"
    workflow = "simulator" if simulator else "device"
    env = {
        "DDG_PERFORMANCE_ITERATIONS": str(plan["iterations"]),
        "DDG_PERFORMANCE_DELAY_PAGE": "0",
    }
    if not simulator:
        env["DDG_PERFORMANCE_ALLOW_TAB_RESET"] = "1"
    args = ["-parallel-testing-enabled", "NO", "-resultBundlePath", str(bundle)]
    args.extend(f"-only-testing:{TARGET}/BrowserPerformanceTests/{test}" for test in plan["tests"])
    command = [
        "mobilebuildmcp", workflow, "test", f"--{workflow}-id", plan["udid"],
        "--test-products-path", str(product.path), "--json",
        json.dumps({"extraArgs": args, "testRunnerEnv": env, "progress": False}),
    ]
    log = directory / f"{name}.log"
    with log.open("x") as stream:
        result = subprocess.run(command, stdout=stream, stderr=subprocess.STDOUT)
    if result.returncode or not (bundle / "Info.plist").exists():
        raise ValueError(f"Test command failed or did not finish. Inspect {log}")
    batch = results.load(bundle, plan["tests"], plan["iterations"])
    device = batch["device"]
    if (device["deviceId"] != plan["udid"] or ("Simulator" in device["platform"]) != simulator
            or not device["platform"].startswith("iOS") or not batch["environment"].startswith(SCHEME)):
        raise ValueError(f"Unexpected device or test environment in {bundle}")
    batch.update(check_action_log(bundle, product))
    batch["bundle"] = str(bundle)
    return batch
