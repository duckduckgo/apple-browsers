"""Tests for relaunch on this Mac, with `open` and the AutomationServer faked: a forced relaunch opens the same app with
the run's launch settings, keeps the app's data and the telemetry already streamed, and follows the new process.
Run: python3 -I -m unittest discover -s .agents/skills/verify-macos-browser/tests -p 'test_*.py'
"""
import http.server
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest

sys.dont_write_bytecode = True
SKILL = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
VERIFY = os.path.join(SKILL, "scripts", "verify.sh")
TOPIC = "relaunch-test"
APP_NAME = f"DuckDuckGo - verify-{TOPIC}"

# Plays `open -a <app> [--env K=V] --args ...`: records what it was given, then starts the app's executable.
FAKE_OPEN = r'''#!/bin/bash
[[ $1 == -a ]] || exit 1
app=$2; shift 2
printf '%s\n' "$*" >> "$FAKE_OPEN_CALLS"
envs=()
while [[ $1 == --env ]]; do envs+=("$2"); shift 2; done
[[ $1 == --args ]] && shift
name=$(basename "$app" .app)
env ${envs[@]+"${envs[@]}"} nohup "$app/Contents/MacOS/$name" "$@" >/dev/null 2>&1 &
'''


class Ready(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps({"message": "true"}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class V6Server(http.server.ThreadingHTTPServer):
    address_family = __import__("socket").AF_INET6


class RelaunchTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp()
        self.run_dir = os.path.join(self.home, "run")
        fake_bin = os.path.join(self.home, "bin")
        os.makedirs(self.run_dir)
        os.makedirs(fake_bin)
        with open(os.path.join(fake_bin, "open"), "w") as f:
            f.write(FAKE_OPEN)
        os.chmod(os.path.join(fake_bin, "open"), 0o755)
        self.app = os.path.join(self.home, f"{APP_NAME}.app")
        os.makedirs(os.path.join(self.app, "Contents", "MacOS"))
        # Compiled, not a copy of /bin/sleep: macOS kills a platform binary run from another path.
        subprocess.run(["cc", "-x", "c", "-", "-o", os.path.join(self.app, "Contents", "MacOS", APP_NAME)],
                       input="#include <unistd.h>\nint main(void) { sleep(60); }\n", text=True, check=True)
        self.server = V6Server(("::1", 0), Ready)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.port = self.server.server_address[1]
        self.calls = os.path.join(self.home, "open-calls")
        self.env = {**os.environ, "PATH": fake_bin + ":" + os.environ["PATH"], "HOME": self.home,
                    "VERIFY_MACOS_HOME": self.home, "VERIFY_RUN_DIR": self.run_dir, "FAKE_OPEN_CALLS": self.calls}
        with open(os.path.join(self.run_dir, "build.json"), "w") as f:
            json.dump(dict(app=self.app), f)
        with open(os.path.join(self.run_dir, "automation_token"), "w") as f:
            f.write("secret-token\n")
        self.first_launched = int(time.time()) - 100
        self.old = subprocess.Popen([os.path.join(self.app, "Contents", "MacOS", APP_NAME)])
        with open(os.path.join(self.run_dir, "launch.json"), "w") as f:
            json.dump(dict(pid=self.old.pid, launched=self.first_launched, language="de", locale="de_DE",
                           internal_user=True, automation_port=self.port, vm=None), f)
        with open(os.path.join(self.run_dir, "pixels.ndjson"), "w") as f:
            f.write('{"eventMessage": "before the relaunch"}\n')
        self.data = os.path.join(self.home, "Library", "Containers", "com.duckduckgo.macos.browser.debug", "kept")
        os.makedirs(os.path.dirname(self.data))
        open(self.data, "w").close()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        subprocess.run([VERIFY, "cleanup", TOPIC], env=self.env, capture_output=True, timeout=60)
        subprocess.run(["pkill", "-9", "-f", f"{APP_NAME}.app/Contents/MacOS"])
        self.old.wait()

    def relaunch(self, *args):
        return subprocess.run([VERIFY, "relaunch", TOPIC, *args], env=self.env, capture_output=True, text=True,
                              timeout=120)

    def test_a_forced_relaunch_opens_the_same_app_with_the_same_settings_and_keeps_its_data(self):
        p = self.relaunch("--force")
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        self.assertIsNotNone(self.old.poll(), "the old process was killed")
        with open(self.calls) as f:
            calls = f.read().splitlines()
        self.assertEqual(len(calls), 1)
        args = calls[0].split()
        self.assertEqual(args[:2], ["--env", "AUTOMATION_TOKEN=secret-token"])
        for k, v in (("-AppleLanguages", "(de)"), ("-AppleLocale", "de_DE"), ("-isInternalUser", "true"),
                     ("-automationPort", str(self.port))):
            self.assertEqual(args[args.index(k) + 1], v, k)
        self.assertTrue(os.path.exists(self.data), "the app's data is kept")

        with open(os.path.join(self.run_dir, "launch.json")) as f:
            launch = json.load(f)
        new = int(subprocess.run(["pgrep", "-f", f"{APP_NAME}.app/Contents/MacOS"], capture_output=True,
                                 text=True).stdout.split()[0])
        self.assertNotEqual(new, self.old.pid)
        self.assertEqual(launch["pid"], new)
        self.assertIn(f"relaunched pid={new} old={self.old.pid} quit=SIGKILL", p.stdout)
        self.assertEqual(launch["first_launched"], self.first_launched, "logs still read from the first launch")
        self.assertEqual((launch["language"], launch["locale"], launch["automation_port"]), ("de", "de_DE", self.port))
        with open(os.path.join(self.run_dir, "pixels.ndjson")) as f:
            self.assertTrue(f.readline().startswith('{"eventMessage": "before the relaunch"}'),
                            "pixels streamed before the relaunch are kept, so an earlier mark's offset still holds")
        with open(os.path.join(self.run_dir, "pixel_stream.pid")) as f:
            stream = int(f.readline())
        command = subprocess.run(["ps", "-o", "command=", "-p", str(stream)], capture_output=True, text=True).stdout
        self.assertIn(f"processID == {new}", command, "the pixel stream follows the new process")

    def test_nothing_running_is_an_error_and_nothing_is_opened(self):
        self.old.kill()
        self.old.wait()
        p = self.relaunch("--force")
        self.assertEqual(p.returncode, 2)
        self.assertIn("NOT RUNNING", p.stdout)
        self.assertFalse(os.path.exists(self.calls))


if __name__ == "__main__":
    unittest.main()
