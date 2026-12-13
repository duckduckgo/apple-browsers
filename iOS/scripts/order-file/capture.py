"""Profile five ordinary launches that restore a previously opened browser tab."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
from threading import Event, Thread
import time


BUNDLE = "com.duckduckgo.mobile.ios"
APP = "build/Build/Products/Release-iphonesimulator/DuckDuckGo.app"


class TabPage(BaseHTTPRequestHandler):
    """Confirm that WebKit displayed this run's page, even if it loaded in the background first."""

    def do_GET(self):
        if self.path == "/":
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(f"""<!doctype html><title>Browser startup</title>
                <p>Restored browser tab</p>
                <script>
                    function reportVisibility() {{
                        if (!document.hidden) fetch('/visible/{self.server.launch}');
                    }}
                    document.addEventListener('visibilitychange', reportVisibility);
                    reportVisibility();
                </script>""".encode())
            return

        if self.path == f"/visible/{self.server.launch}":
            self.server.visible.set()
        self.send_response(204)
        self.end_headers()


def simctl(command, *args):
    return subprocess.check_output(
        ["xcrun", "simctl", command, os.environ["SIMULATOR_ID"], *args], text=True
    ).strip()


def require_onboarding_complete(data):
    preferences = data / "Library/Preferences" / f"{BUNDLE}.plist"
    # iOS can flush UserDefaults to disk after the setup process has exited.
    for _ in range(15):
        if preferences.exists():
            settings = plistlib.loads(preferences.read_bytes())
            if settings.get("com.duckduckgo.tutorials.hasSeenOnboarding") is True:
                return
        time.sleep(1)
    raise RuntimeError("Onboarding did not complete during setup")


def capture(data, server, name):
    print(f"Capturing {name}", flush=True)
    profile = data / "tmp/ready.profraw"
    if profile.exists():
        raise RuntimeError(f"Unexpected profile before {name}")
    server.launch = name
    server.visible.clear()
    if name == "setup":
        # Only setup receives a URL. All measured launches must restore it without a deep link.
        simctl("launch", BUNDLE, "-isOnboardingCompleted", "true",
               "-orderFileSetupURL", f"http://127.0.0.1:{server.server_port}/")
    else:
        require_onboarding_complete(data)
        simctl("launch", BUNDLE)

    # Capture.m publishes the profile at activation. Page visibility only validates the scenario.
    for _ in range(60):
        if profile.exists() and profile.stat().st_size:
            break
        time.sleep(1)
    else:
        raise RuntimeError(f"No launch profile for {name} after 60 seconds")

    if not server.visible.wait(30):
        raise RuntimeError(f"The browser did not display the expected tab during {name}")
    if name == "setup":
        time.sleep(2)  # Allow the browser to save the tab before the first restart.
    simctl("terminate", BUNDLE)
    shutil.move(profile, f"{name}.profraw")


def order(name, *profiles):
    subprocess.run(["xcrun", "llvm-profdata", "merge", "--temporal-profile-max-trace-length=100000",
                    *profiles, "-o", f"{name}.profdata"], check=True)
    subprocess.run(["xcrun", "llvm-profdata", "order", f"{name}.profdata", "-o", f"{name}.txt"], check=True)


def main():
    os.chdir(os.environ["ORDER_FILE_WORK_DIR"])
    simctl("bootstatus", "-b")
    simctl("install", APP)
    data = Path(simctl("get_app_container", BUNDLE, "data"))
    with ThreadingHTTPServer(("127.0.0.1", 0), TabPage) as server:
        server.visible = Event()
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            capture(data, server, "setup")
            for n in range(1, 6):
                capture(data, server, f"launch{n}")
        finally:
            server.shutdown()

    order("training", "launch1.profraw", "launch2.profraw", "launch3.profraw")
    order("check1", "launch4.profraw")
    order("check2", "launch5.profraw")


if __name__ == "__main__":
    main()
