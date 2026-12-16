import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1]


class WatchdogTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.output = self.root / "outputs"
        self.diagnostics = self.root / "ui-test-stalls"
        (self.root / "collector.sh").write_text('mkdir -p "$1"\n')

    def run_case(self, script):
        # Exercise the workflow's tee pipeline and pipefail with short deadlines.
        driver = """
import sys
from pathlib import Path
import ui_test_watchdog as watchdog
watchdog.COLLECTOR = Path("collector.sh")
sys.exit(watchdog.run(["bash", "-c", sys.argv[1]], captures=(0.4, 0.8), limit=1.2, grace=0.2, poll=0.02))
"""
        result = subprocess.run(
            ["bash", "-o", "pipefail", "-c", '"$@" | tee -a xcodebuild.log | tee ui-tests.log',
             "watchdog", sys.executable, "-c", driver, script],
            cwd=self.root, env=dict(os.environ, PYTHONPATH=str(SCRIPTS), GITHUB_OUTPUT=str(self.output)),
            text=True, capture_output=True, timeout=8,
        )
        self.assertEqual(result.stdout, (self.root / "ui-tests.log").read_text())
        return result

    def events(self):
        return [json.loads(line) for line in (self.diagnostics / "events.jsonl").read_text().splitlines()]

    def test_results_reset_timer_and_preserve_exit_code(self):
        result = self.run_case("""
            for status in failed passed skipped passed passed passed; do
                sleep 0.23
                echo "Test Case 'example' $status (0.23 seconds)."
            done
            exit 65
        """)
        self.assertEqual(result.returncode, 65, result.stderr)
        self.assertFalse(self.diagnostics.exists())

    def test_stalled_startup(self):
        result = self.run_case("sleep 15")
        self.assertEqual(result.returncode, 124, result.stderr)
        self.assertIsNone(self.events()[0]["current"])

    def test_noisy_stall_ignoring_term(self):
        result = self.run_case("""
            trap '' TERM
            echo "Test Case 'one' passed (0.1 seconds)."
            echo "Test Case 'two' started."
            while true; do
                echo "app log: Test Case 'two' passed"
                sleep 0.05
            done
        """)
        self.assertEqual(result.returncode, 124, result.stderr)
        events = self.events()
        self.assertEqual([e["event"] for e in events], ["capture", "capture", "timeout", "finished"])
        self.assertEqual(events[0]["last_result"], "one")
        self.assertEqual(events[0]["current"], "two")
        self.assertEqual(len(list(self.diagnostics.glob("stall-*"))), 2)
        self.assertEqual(self.output.read_text(), "stalled=true\n")

    def test_recovery_keeps_evidence(self):
        result = self.run_case("""
            sleep 0.55
            printf "Test Case 'retry' pass"
            sleep 0.05
            echo "ed (0.6 seconds)."
            sleep 0.2
        """)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([e["event"] for e in self.events()], ["capture", "recovered", "finished"])
        self.assertTrue(self.output.exists())


if __name__ == "__main__":
    unittest.main()
