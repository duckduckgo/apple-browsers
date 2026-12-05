from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
import uuid

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import vm  # noqa: E402

REAL_RUN = subprocess.run

AGENT = "/Users/vm/verify/pir-x/DuckDuckGo.app/Contents/Library/LoginItems/PIR.app/Contents/MacOS/PIRAgent"
PRODUCT = {"browserPath": "/build/DuckDuckGo.app", "executable": "/build/DuckDuckGo.app/Contents/MacOS/PIRAgent",
           "sha256": "agent-sha", "debugDylibSHA256": "dylib-sha"}


class FakeVM:
    """ssh to the VM and the harness's verify.sh, answered by what each remote script does."""
    def __init__(self):
        self.calls = []
        self.agent_sha = "agent-sha"
        self.listener = AGENT
        self.listener_sha = "agent-sha"
        self.unified_log = ""
        self.no_vm_free = False
        self.unreachable = False

    def run(self, command, input=None, env=None, **options):
        if command[0] not in ("ssh", "bash"):
            return REAL_RUN(command, input=input, env=env, **options)
        self.calls.append((command, input))
        if command[0] == "bash":
            return self.harness(command[2:], Path(env["VERIFY_RUN_DIR"]))
        if self.unreachable:
            raise subprocess.TimeoutExpired(command, 5)
        remote, out = command[-1], ""
        if "open -n -g -a" in remote:
            out = "1764842400\n"
        elif "pgrep -f --" in remote:
            out = f"4242\nThu Dec  4 10:00:00 2026\nPIRAgent\n{self.agent_sha}\ndylib-sha\n"
        elif "lsof -nP" in remote:
            out = f"4343\nThu Dec  4 10:00:05 2026\n{self.listener}\n"
        elif "shasum" in remote:
            out = f"{self.listener_sha}\ndylib-sha\n"
        elif "log show" in remote:
            out = self.unified_log
        return subprocess.CompletedProcess(command, 0, out, "")

    def harness(self, args, run_dir):
        if args[0] == "vm":
            if self.no_vm_free:
                return subprocess.CompletedProcess(args, 2, "NO VM FREE: vm-1 vm-2 busy or unreachable\n", "")
            (run_dir / "vm").write_text("vm-1\n")
            (run_dir / "vm.json").write_text('{"host": "vm-1", "macos": "27.2"}')
        return subprocess.CompletedProcess(args, 0, "", "")

    def ssh_arguments(self):
        return [" ".join(command) for command, _ in self.calls if command[0] == "ssh"]

    def harness_commands(self):
        return [command[2] for command, _ in self.calls if command[0] == "bash"]


class VMRuntimeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="pir-vm-test-")
        self.addCleanup(self.temp.cleanup)
        self.evidence = Path(self.temp.name) / "evidence"
        self.evidence.mkdir()
        self.fake = FakeVM()
        for target, value in (("subprocess.run", self.fake.run), ("VMRuntime._reserve_port", lambda _: None),
                              ("VMRuntime._copy", lambda *_: ("~/verify/pir-x/PIR.app", AGENT)),
                              ("VMRuntime._start_tunnel", lambda _: None), ("VMRuntime._ready", lambda _: None),
                              ("VMRuntime._verified_build", lambda _: ({"sourceSHA256": "source"}, PRODUCT))):
            patcher = patch(f"vm.{target}", value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def runtime(self, target="vm-1"):
        runtime = vm.VMRuntime("macos", self.evidence, str(uuid.uuid4()), 8474, target=target)
        runtime.stdout, runtime.stderr = (Path(self.temp.name) / name for name in ("stdout.log", "stderr.log"))
        return runtime

    def test_only_the_macos_agent_runs_in_a_vm(self):
        with self.assertRaisesRegex(vm.RuntimeError, "only the macOS PIR agent"):
            vm.VMRuntime("ios", self.evidence, str(uuid.uuid4()), 8474)
        with self.assertRaisesRegex(vm.RuntimeError, "--keep"):
            vm.VMRuntime("macos", self.evidence, str(uuid.uuid4()), 8474, keep=True)
        self.assertEqual(self.runtime("vm").target, "auto")
        self.assertEqual(self.runtime("vm-2").target, "vm-2")

    def test_supplied_token_goes_over_ssh_stdin_never_into_arguments(self):
        token = 'private"\\token/é'
        launch = self.runtime().launch(access_token=token)
        self.assertEqual(launch["vm"]["host"], "vm-1")
        self.assertEqual(self.fake.harness_commands(), ["vm"])
        self.assertTrue(all(token not in arguments for arguments in self.fake.ssh_arguments()))
        opened = [stdin for command, stdin in self.fake.calls if "open -n -g -a" in command[-1]]
        self.assertEqual(len(opened), 1)
        self.assertIn(f"PIR_DEBUG_ACCESS_TOKEN={token}\n", opened[0])

    def test_invalid_token_is_refused_before_the_vm_is_reserved(self):
        for token in ("", "two words", "line\nbreak"):
            with self.subTest(token=token), self.assertRaisesRegex(vm.RuntimeError, "Invalid supplied PIR credential"):
                self.runtime().launch(access_token=token)
        self.assertEqual(self.fake.calls, [])

    def test_no_free_vm_reports_the_harness_reason(self):
        self.fake.no_vm_free = True
        with self.assertRaisesRegex(vm.RuntimeError, "No VM reserved: .*NO VM FREE"):
            self.runtime().launch()
        self.assertEqual(self.fake.ssh_arguments(), [])

    def test_a_copied_agent_that_does_not_match_the_build_is_refused(self):
        self.fake.agent_sha = "other-sha"
        with self.assertRaisesRegex(vm.RuntimeError, "does not match the recorded build"):
            self.runtime().launch()

    def test_vm_is_released_and_the_tunnel_closed_when_ssh_drops_during_cleanup(self):
        runtime = self.runtime()
        runtime.launch()
        runtime._tunnel = tunnel = Mock()
        tunnel.poll.return_value = None
        self.fake.unreachable = True
        with self.assertRaisesRegex(vm.RuntimeError, "timed out"):
            runtime.stop()
        tunnel.terminate.assert_called_once()
        self.assertEqual(self.fake.harness_commands(), ["vm", "cleanup"])

    def test_seed_cleanup_boots_the_login_item_out_of_launchd(self):
        runtime = self.runtime()
        runtime.launch()
        runtime._receipt_remote = "/Users/vm/verify/pir-x/scheduler-receipt.json"
        self.assertEqual(runtime.stop()["released"], True)
        self.assertTrue(any("launchctl bootout" in arguments for arguments in self.fake.ssh_arguments()))
        self.assertEqual(self.fake.harness_commands(), ["vm", "cleanup"])

    def test_token_in_the_vm_unified_log_is_redacted_and_reported(self):
        token = "secret-token"
        runtime = self.runtime()
        runtime.launch(access_token=token)
        self.fake.unified_log = f"agent read {token}\n"
        with self.assertRaisesRegex(vm.RuntimeError, "appeared in the VM's unified log"):
            runtime._pull_logs()
        log = (self.evidence / "vm-agent-unified.log").read_text()
        self.assertNotIn(token, log)
        self.assertIn("[REDACTED]", log)

    def test_scheduler_listener_must_be_this_attempts_agent(self):
        runtime = self.runtime()
        runtime.host = "vm-1"
        runtime._agent = (PRODUCT, AGENT)
        deadline = vm.time.monotonic() + 30
        self.fake.listener = "/Applications/DuckDuckGo.app/Contents/Library/LoginItems/PIR.app/Contents/MacOS/PIRAgent"
        with self.assertRaisesRegex(vm.RuntimeError, "not this attempt's PIR agent"):
            runtime.listener_identity("macos", 8474, deadline)
        self.fake.listener, self.fake.listener_sha = AGENT, "other-sha"
        with self.assertRaisesRegex(vm.RuntimeError, "does not match the recorded build"):
            runtime.listener_identity("macos", 8474, deadline)
        self.fake.listener_sha = "agent-sha"
        identity = runtime.listener_identity("macos", 8474, deadline)
        self.assertEqual((identity["pid"], identity["vmExecutable"], identity["executable"]), (4343, AGENT, PRODUCT["executable"]))


if __name__ == "__main__":
    unittest.main()
