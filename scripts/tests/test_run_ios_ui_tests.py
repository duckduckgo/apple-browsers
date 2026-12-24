"""Exercise method-only retry orchestration, reporting and fail-closed boundaries."""
import contextlib
import copy
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

SPEC = importlib.util.spec_from_file_location("run_ui", Path(__file__).parents[1] / "run-ios-ui-tests.py")
RUN = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RUN)
PASS = "UI Tests/ExampleUITests/testPassed"
FAIL = "UI Tests/ExampleUITests/testFailed"


def case(identifier, result):
    return {"nodeType": "Test Case", "nodeIdentifier": identifier.removeprefix("UI Tests/") + "()",
            "result": result, "durationInSeconds": 1,
            "children": ([{"nodeType": "Failure Message", "name": "Expected page missing"}]
                         if result == "Failed" else [])}


def evidence(cases):
    summary = {"totalTestCount": len(cases), "expectedFailures": 0,
               **{key: sum(c["result"] == status for c in cases)
                  for key, status in (("passedTests", "Passed"), ("failedTests", "Failed"), ("skippedTests", "Skipped"))}}
    summary["result"] = "Failed" if summary["failedTests"] else "Passed"
    lines = []
    for item in cases:
        cls, method = item["nodeIdentifier"].removesuffix("()").split("/")
        lines += [f"Test Case '-[UI_Tests.{cls} {method}]' started.",
                  f"Test Case '-[UI_Tests.{cls} {method}]' {item['result'].lower()} (1.000 seconds)."]
    return summary, {"testNodes": cases}, "\n".join(lines), 65 if summary["failedTests"] else 0


SLOW = "UI Tests/ExampleUITests/testSlow"
ALLOWANCE = "exceeded execution time allowance of 5 minutes"
RESTART = "Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches."
NAMED = "Test Case '-[UI_Tests.ExampleUITests testSlow]' "
RETRY_TIMEOUTS = ("--retry-test-timeouts",)


def timeout_evidence(*peers, message="Test " + ALLOWANCE):
    slow = case(SLOW, "Failed")
    slow["children"][0]["name"] = message
    summary, tree, log, status = evidence([*peers, slow])
    summary["testFailures"] = [{"failureText": text} for node in tree["testNodes"]
                               for text in RUN.messages(node, include_location=False)]
    log =log.replace(NAMED + "failed (1.000 seconds).", f"{NAMED}{ALLOWANCE}.\n\n{RESTART}")
    return summary, tree, log, status


class FailedOnlyRetryTests(unittest.TestCase):
    def render_summary(self, root):
        summary = root / "summary.md"
        env = dict(os.environ, MATRIX='[{"test":"ExampleUITests","device":"iphone"}]',
                   RUN_PRODUCTION="true", RUN_INTERNAL="false", RUN_ID="42",
                   GITHUB_STEP_SUMMARY=str(summary))
        subprocess.run([sys.executable, str(Path(__file__).parents[1] / "render-ios-ui-test-attempts.py")],
                       cwd=root, env=env, check=True)
        return summary.read_text()

    def run_workflow(self, initial, retry=None, mutation=None, selected=(PASS, FAIL), report_error=False, flags=()):
        commands = []
        original_writer = RUN.write_report

        def report_writer(*args):
            if report_error:
                raise OSError("Injected report write failure")
            return original_writer(*args)
        attempts = [initial] + ([retry] if retry else [])
        with tempfile.TemporaryDirectory() as directory:
            before = Path.cwd()
            os.chdir(directory)
            try:
                def capture(command, path):
                    index = len(commands)
                    commands.append(command)
                    path.write_text(attempts[index][2])
                    return attempts[index][3]
                def native(kind, path):
                    index = len(commands) - 1
                    data = copy.deepcopy(attempts[index][0 if kind == "summary" else 1])
                    return mutation(index, kind, data) if mutation else data
                env = {"DEVICE": "iphone", "DEVICE_NAME": "iPhone 17 Pro", "IOS_VERSION": "26.5",
                       "USER_MODE": "production", "GITHUB_RUN_ATTEMPT": "1", "GITHUB_RUN_ID": "42",
                       "CHECKOUT_SHA": "tested-commit", "GITHUB_SHA": "workflow-commit"}
                argv = ["run", "--xctestrun", "matching.xctestrun", "--destination",
                        "platform=iOS Simulator,id=owned", "--test-class", "ExampleUITests", *flags]
                for selector in selected:
                    argv.extend(["--selector", selector])
                with (patch.dict(os.environ, env), patch.object(sys, "argv", argv),
                      patch.object(RUN.subprocess, "run", side_effect=AssertionError("Runner must not enumerate")),
                      patch.object(RUN, "capture", capture), patch.object(RUN, "native", native),
                      patch.object(RUN, "write_report", report_writer), contextlib.redirect_stderr(io.StringIO())):
                    code = RUN.main()
                reports = Path("reports")
                stem = "ExampleUITests-iphone-production"
                meta = json.loads((reports / f"{stem}.meta.json").read_text())
                xml_path = reports / f"{stem}.xml"
                xml = ET.parse(xml_path).getroot() if xml_path.exists() else ET.Element("testsuites")
                self.assertFalse((reports / f"{stem}.valid").exists())
                return code, commands, meta, xml, (reports / f"{stem}.invalid").exists()
            finally:
                os.chdir(before)

    def test_passed_peer_excluded_and_initial_failure_reported_as_recovered(self):
        code, commands, meta, xml, invalid = self.run_workflow(evidence([case(PASS, "Passed"), case(FAIL, "Failed")]), evidence([case(FAIL, "Passed")]))
        self.assertEqual(code, 0)
        self.assertFalse(invalid)
        self.assertTrue(meta["complete"])
        self.assertEqual([item for item in commands[0] if item.startswith("-only-testing:")],
                         ["-only-testing:" + PASS, "-only-testing:" + FAIL])
        self.assertEqual([item for item in commands[1] if item.startswith("-only-testing:")], ["-only-testing:" + FAIL])
        self.assertEqual([c.get("name") for c in xml.iter("testcase")], ["testPassed", "testFailed", "testFailed"])
        self.assertEqual(len(list(xml.iter("failure"))), 1)
        self.assertNotIn("-retry-tests-on-failure", commands[0])
        self.assertNotIn("-test-iterations", commands[0])

    def test_complete_pass_does_not_retry(self):
        code, commands, _, _, invalid = self.run_workflow(evidence([case(PASS, "Passed"), case(FAIL, "Passed")]))
        self.assertEqual((code, len(commands), invalid), (0, 1, False))

    def test_exact_native_selectors_accept_unicode_and_bare_test(self):
        names = ["test", "testCafé"]
        selected = [f"UI Tests/ExampleUITests/{name}" for name in names]
        code, commands, _, xml, invalid = self.run_workflow(
            evidence([case(identifier, "Passed") for identifier in selected]), selected=selected)
        self.assertEqual((code, len(commands), invalid), (0, 1, False))
        self.assertEqual([item.get("name") for item in xml.iter("testcase")], names)

    def test_app_output_does_not_invalidate_native_pass(self):
        summary, tree, log, status = evidence([case(PASS, "Passed"), case(FAIL, "Passed")])
        for line in ("Checking whether the previous session crashed", "Testing canceled downloads"):
            with self.subTest(line=line):
                initial = (summary, tree, log + "\n" + line, status)
                code, commands, _, _, invalid = self.run_workflow(initial)
                self.assertEqual((code, len(commands), invalid), (0, 1, False))

    def test_native_failure_control_bytes_do_not_make_junit_unreadable(self):
        failed = case(FAIL, "Failed")
        failed["children"][0]["name"] = "Expected \x1b[31mred\x1b[0m output"
        initial = evidence([case(PASS, "Passed"), failed])
        code, commands, meta, xml, invalid = self.run_workflow(initial, evidence([case(FAIL, "Passed")]))
        self.assertEqual((code, len(commands), invalid), (0, 2, False))
        self.assertNotIn("\x1b", next(xml.iter("failure")).get("message"))
        self.assertIn("\x1b", meta["attempts"][0]["cases"][1]["children"][0]["name"])

    def test_exact_subset_uses_build_and_checkout_provenance(self):
        code, commands, meta, xml, invalid = self.run_workflow(evidence([case(PASS, "Passed")]), selected=[PASS])
        self.assertEqual((code, len(commands), invalid), (0, 1, False))
        self.assertEqual([item for item in commands[0] if item.startswith("-only-testing:")], ["-only-testing:" + PASS])
        self.assertEqual(commands[0][commands[0].index("-xctestrun") + 1], "matching.xctestrun")
        self.assertEqual(commands[0][commands[0].index("-destination") + 1], "platform=iOS Simulator,id=owned")
        self.assertEqual(meta["selected_selectors"], [PASS])
        self.assertEqual(meta["checkout_sha"], "tested-commit")
        self.assertEqual(xml.find("testsuite").get("name"), "ExampleUITests (iPhone 17 Pro, iOS 26.5, production)")

    def test_second_failure_remains_failed_with_two_native_occurrences(self):
        code, commands, meta, xml, invalid = self.run_workflow(evidence([case(PASS, "Passed"), case(FAIL, "Failed")]), evidence([case(FAIL, "Failed")]))
        self.assertEqual((code, len(commands), invalid), (1, 2, False))
        self.assertEqual(meta["final_failed_selectors"], [FAIL])
        self.assertEqual(len(list(xml.iter("failure"))), 2)

    def test_skip_preserved_and_not_retried(self):
        code, commands, _, xml, invalid = self.run_workflow(evidence([case(PASS, "Passed"), case(FAIL, "Skipped")]))
        self.assertEqual((code, len(commands), invalid), (0, 1, False))
        self.assertEqual(len(list(xml.iter("skipped"))), 1)

    def test_incomplete_or_crashed_attempt_never_retries_any_method(self):
        initial = evidence([case(PASS, "Passed"), case(FAIL, "Failed")])
        variations = [evidence([case(PASS, "Passed")]), evidence([case(PASS, "Skipped"), case(FAIL, "Skipped")]),
                      (initial[0], initial[1], initial[2] + "\nRestarting after unexpected exit, crash, or test timeout", 65),
                      (initial[0], initial[1], initial[2] + "\nTest runner exited unexpectedly.", 65),
                      (initial[0], initial[1], initial[2].replace(" failed (1.000 seconds).", " exceeded execution time allowance"), 65),
                      (initial[0], initial[1], initial[2], 1),
                      evidence([case(PASS, "Passed"), case(FAIL, "Unknown")])]
        for item in variations:
            with self.subTest(item=item):
                code, commands, meta, _, invalid = self.run_workflow(item)
                self.assertEqual((code, len(commands), invalid), (1, 1, True))
                self.assertFalse(meta["complete"])

    def test_timeout_and_assertion_failures_are_retried_together_without_passed_peers(self):
        initial = timeout_evidence(case(PASS, "Passed"), case(FAIL, "Failed"))
        retry = evidence([case(FAIL, "Passed"), case(SLOW, "Passed")])
        code, commands, meta, xml, invalid = self.run_workflow(
            initial, retry, selected=(PASS, FAIL, SLOW), flags=RETRY_TIMEOUTS)
        self.assertEqual((code, len(commands), meta["complete"], invalid), (0, 2, True, False))
        self.assertEqual([item for item in commands[1] if item.startswith("-only-testing:")],
                         ["-only-testing:" + FAIL, "-only-testing:" + SLOW])
        self.assertEqual([item.get("name") for item in xml.iter("testcase")],
                         ["testPassed", "testFailed", "testSlow", "testFailed", "testSlow"])
        self.assertEqual([item.get("message").removeprefix(": ") for item in xml.iter("failure")],
                         ["Expected page missing", "Test " + ALLOWANCE])

    def test_repeated_timeout_fails_after_one_retry(self):
        code, commands, meta, xml, invalid = self.run_workflow(
            timeout_evidence(case(PASS, "Passed")), timeout_evidence(),
            selected=(PASS, SLOW), flags=RETRY_TIMEOUTS)
        self.assertEqual((code, len(commands), meta["complete"], invalid), (1, 2, True, False))
        self.assertEqual(meta["final_failed_selectors"], [SLOW])
        self.assertEqual(len(list(xml.iter("failure"))), 2)

    def test_timeout_is_not_retried_by_default_or_with_no_retry(self):
        for flags in ((), ("--no-retry",), (*RETRY_TIMEOUTS, "--no-retry")):
            with self.subTest(flags=flags):
                code, commands, meta, xml, invalid = self.run_workflow(
                    timeout_evidence(case(PASS, "Passed")), selected=(PASS, SLOW), flags=flags)
                self.assertEqual((code, len(commands), meta["complete"], invalid), (1, 1, False, True))
                self.assertEqual(len(list(xml.iter("failure"))), 1)

    def test_explanatory_text_after_the_timeout_line_is_kept_and_retried(self):
        prose = " The test may be hung. Xcode will terminate it and collect diagnostics."
        summary, tree, log, status = timeout_evidence()
        log = log.replace(ALLOWANCE + ".", f"{ALLOWANCE}.{prose}")
        code, commands, _, _, invalid = self.run_workflow(
            (summary, tree, log, status), evidence([case(SLOW, "Passed")]), selected=(SLOW,), flags=RETRY_TIMEOUTS)
        self.assertEqual((code, len(commands), invalid), (0, 2, False))
        self.assertIn(prose, RUN.fold_timeouts(log, {SLOW}))

    def test_timeout_message_with_other_minute_counts_is_retried(self):
        for message in ("Test exceeded execution time allowance of 1 minute",
                        "Test exceeded execution time allowance of 10 minutes"):
            with self.subTest(message=message):
                code, commands, _, _, invalid = self.run_workflow(
                    timeout_evidence(message=message), evidence([case(SLOW, "Passed")]),
                    selected=(SLOW,), flags=RETRY_TIMEOUTS)
                self.assertEqual((code, len(commands), invalid), (0, 2, False))

    def test_timeout_with_hard_fault_or_untrustworthy_evidence_is_not_retried(self):
        summary, tree, log, status = timeout_evidence(case(PASS, "Passed"), case(FAIL, "Failed"))
        block = f"{NAMED}{ALLOWANCE}.\n\n{RESTART}"
        logs = {
            "second restart": log + "\n" + RESTART,
            "repeated timeout block": log + "\n" + block,
            "terminal line after restart": log + "\n" + NAMED + "failed (1.000 seconds).",
            "no restart": log.replace(RESTART, ""),
            "other restart text": log.replace(RESTART, "Restarting after unexpected exit; summary will include totals."),
            "no allowance line": log.replace(NAMED + ALLOWANCE + ".", ""),
            "no start line": log.replace(NAMED + "started.", ""),
            "names another method": log.replace(NAMED + ALLOWANCE, NAMED.replace("testSlow", "testPassed") + ALLOWANCE),
            "method starts before restart": log.replace(RESTART, "Test Case '-[UI_Tests.ExampleUITests testX]' started.\n"
                                                        + RESTART),
        }
        for fault in ("Early unexpected exit", "Test runner crashed", "Lost connection to the test runner",
                      "Testing canceled"):
            logs[fault] = log + "\n" + fault
            logs[fault + " before restart"] = log.replace(RESTART, fault + "\n" + RESTART)
        variations = {name: (summary, tree, text, status) for name, text in logs.items()}
        variations["missing case"] = (summary, {"testNodes": tree["testNodes"][1:]}, log, status)
        for message in ("Expected page missing", "testSlow() " + ALLOWANCE, NAMED + ALLOWANCE,
                        "XCTAssertTrue failed - Test " + ALLOWANCE, "Test " + ALLOWANCE + " while loading"):
            variations["unrelated message: " + message] = timeout_evidence(
                case(PASS, "Passed"), case(FAIL, "Failed"), message=message)
        crashed = copy.deepcopy(tree)
        crashed["testNodes"][-1]["children"].append({"nodeType": "Failure Message", "name": "Test runner crashed"})
        variations["native crash beside timeout message"] = (summary, crashed, log, status)
        variations["unknown peer"] = timeout_evidence(case(PASS, "Unknown"), case(FAIL, "Failed"))
        for text in ("Test crashed with signal abrt.", "Crash: SIGABRT", "Test runner crashed"):
            peer = copy.deepcopy(tree)
            peer["testNodes"][1]["children"][0]["name"] = text
            variations["peer message: " + text] = (summary, peer, log, status)
            failures = [*summary["testFailures"], {"failureText": text}]
            variations["summary failure: " + text] = ({**summary, "testFailures": failures}, tree, log, status)
        for suffix in ("Test Case '-[UI_Tests.ExampleUITests testPassed]' passed (1.000 seconds).",
                       "Test Case '-[UI_Tests.ExampleUITests testUnselected]' started.", "Test Suite 'All tests' passed",
                       RESTART, "Early unexpected exit", "Test runner crashed", "Lost connection to the test runner",
                       "Testing canceled", "Test crashed with signal abrt.", "Crash: SIGABRT", "Fatal error: oops",
                       ALLOWANCE):
            text = log.replace(ALLOWANCE + ".", f"{ALLOWANCE}. See the report. {suffix}")
            variations["on the timeout line: " + suffix] = (summary, tree, text, status)
        variations["text without a period"] = (
            summary, tree, log.replace(ALLOWANCE + ".", ALLOWANCE + " while loading"), status)
        variations["restart inside another line"] = (summary, tree, log + "\nOutput: " + RESTART, status)
        for name, initial in variations.items():
            with self.subTest(name=name):
                code, commands, meta, _, invalid = self.run_workflow(
                    initial, selected=(PASS, FAIL, SLOW), flags=RETRY_TIMEOUTS)
                self.assertEqual((code, len(commands), meta["complete"], invalid), (1, 1, False, True))

    def test_skipping_a_timed_out_method_on_retry_is_invalid(self):
        code, commands, meta, xml, invalid = self.run_workflow(
            timeout_evidence(), evidence([case(SLOW, "Skipped")]), selected=(SLOW,), flags=RETRY_TIMEOUTS)
        self.assertEqual((code, len(commands), meta["complete"], invalid), (1, 2, False, True))
        self.assertEqual(len(list(xml.iter("failure"))), 1)

    def test_report_write_failure_retains_invalid_marker(self):
        code, commands, meta, _, invalid = self.run_workflow(
            evidence([case(PASS, "Passed"), case(FAIL, "Failed")]), report_error=True)
        self.assertEqual((code, len(commands), invalid), (1, 1, True))
        self.assertFalse(meta["complete"])
        self.assertEqual(meta["exit_code"], 1)

    def test_unknown_native_result_is_not_reported_as_a_pass(self):
        code, commands, _, xml, invalid = self.run_workflow(evidence([case(PASS, "Passed"), case(FAIL, "Unknown")]))
        self.assertEqual((code, len(commands), invalid), (1, 1, True))
        self.assertEqual(len(list(xml.iter("error"))), 1)

    def test_unexpected_or_malformed_native_results_are_invalid(self):
        initial = evidence([case(PASS, "Passed"), case(FAIL, "Failed")])
        code, commands, meta, _, invalid = self.run_workflow(initial, selected=[PASS])
        self.assertEqual((code, len(commands), meta["complete"], invalid), (1, 1, False, True))
        code, commands, meta, _, invalid = self.run_workflow(
            initial, mutation=lambda _, kind, data: {"testNodes": [None]} if kind == "tests" else data)
        self.assertEqual((code, len(commands), meta["complete"], invalid), (1, 1, False, True))

    def test_retry_missing_method_or_skipping_failure_is_invalid(self):
        for retry in (evidence([case(PASS, "Passed")]), evidence([case(FAIL, "Skipped")])):
            code, commands, meta, _, invalid = self.run_workflow(evidence([case(PASS, "Passed"), case(FAIL, "Failed")]), retry)
            self.assertEqual((code, len(commands), invalid), (1, 2, True))
            self.assertFalse(meta["complete"])

    def test_invalid_retry_cannot_turn_initial_failure_into_recovery(self):
        code, commands, meta, xml, invalid = self.run_workflow(
            evidence([case(PASS, "Passed"), case(FAIL, "Failed")]),
            evidence([case(FAIL, "Passed")]),
            mutation=lambda index, kind, data: ({**data, "result": "Failed"} if index == 1 and kind == "summary"
                                                else data))
        self.assertEqual((code, len(commands), invalid), (1, 2, True))
        self.assertFalse(meta["attempts"][1].get("validated", False))
        self.assertEqual([item.get("name") for item in xml.iter("testcase")], ["testPassed", "testFailed"])
        self.assertEqual(len(list(xml.iter("failure"))), 1)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            reports = root / "reports"
            reports.mkdir()
            stem = reports / "ExampleUITests-iphone-production"
            ET.ElementTree(xml).write(stem.with_suffix(".xml"))
            stem.with_suffix(".meta.json").write_text(json.dumps(meta))
            stem.with_suffix(".invalid").touch()
            summary = self.render_summary(root)
            self.assertIn("failed; no later attempt in report", summary)
            self.assertNotIn("failed, then passed", summary)
            self.assertIn("Jobs without a complete executed-test report", summary)

    def test_sigterm_during_retry_keeps_first_failure_reports(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            module = Path(__file__).parents[1] / "run-ios-ui-tests.py"
            test_module = Path(__file__).resolve()
            script = """
import importlib.util, os, sys, time
from pathlib import Path
spec = importlib.util.spec_from_file_location('run_ui', MODULE)
run = importlib.util.module_from_spec(spec)
spec.loader.exec_module(run)
spec = importlib.util.spec_from_file_location('test_ui', TEST_MODULE)
tests = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tests)
first = tests.evidence([tests.case(tests.PASS, 'Passed'), tests.case(tests.FAIL, 'Failed')])
index = 0
def capture(command, path):
    global index
    current = index
    index += 1
    path.write_text(first[2] if current == 0 else '')
    if current == 1:
        Path('retry-started').touch()
        time.sleep(20)
    return first[3]
def native(kind, path):
    data = first[0 if kind == 'summary' else 1]
    run.save(path / f'{kind}.json', data)
    return data
run.capture, run.native = capture, native
sys.argv = ['run', '--xctestrun', 'mock.xctestrun', '--destination', 'mock', '--test-class', 'ExampleUITests', '--selector', tests.PASS, '--selector', tests.FAIL]
raise SystemExit(run.main())
""".replace("TEST_MODULE", repr(str(test_module))).replace("MODULE", repr(str(module)))
            env = dict(os.environ, DEVICE="iphone", DEVICE_NAME="mock", IOS_VERSION="27.0",
                       USER_MODE="production", GITHUB_RUN_ATTEMPT="1", GITHUB_RUN_ID="42",
                       CHECKOUT_SHA="tested-commit")
            process = subprocess.Popen([sys.executable, "-c", script], cwd=root, env=env)
            try:
                deadline = time.monotonic() + 10
                while not (root / "retry-started").exists() and process.poll() is None and time.monotonic() < deadline:
                    time.sleep(.05)
                self.assertTrue((root / "retry-started").exists(), "retry did not start")
            finally:
                if process.poll() is None:
                    process.terminate()
                process.wait(timeout=5)
            stem = "ExampleUITests-iphone-production"
            reports = root / "reports"
            xml_path, meta_path = reports / f"{stem}.xml", reports / f"{stem}.meta.json"
            self.assertTrue(xml_path.is_file(), "JUnit report was not checkpointed before retry")
            self.assertTrue(meta_path.is_file(), "attempt metadata was not checkpointed before retry")
            xml = ET.parse(xml_path).getroot()
            meta = json.loads(meta_path.read_text())
            self.assertEqual(len(list(xml.iter("failure"))), 1)
            self.assertEqual(meta["attempts"][0]["name"], "initial")
            self.assertTrue(meta["attempts"][0].get("validated"))
            self.assertFalse(meta["complete"])
            self.assertTrue((reports / f"{stem}.invalid").exists())
            summary = self.render_summary(root)
            self.assertIn("failed; no later attempt in report", summary)
            self.assertNotIn("failed, then passed", summary)
            self.assertIn("Jobs without a complete executed-test report", summary)

    def test_bad_selection_fails_before_execution(self):
        for selected in ([], [PASS, PASS], ["UI Tests/Other/testOops"], [PASS + "()"], ["UI Tests/ExampleUITests"]):
            with self.subTest(selected=selected):
                code, commands, meta, _, invalid = self.run_workflow(None, selected=selected)
                self.assertEqual((code, commands, meta["complete"], invalid), (1, [], False, True))

    def test_existing_attempt_summary_renderer_retains_recovered_failure(self):
        _, _, meta, xml, _ = self.run_workflow(evidence([case(PASS, "Passed"), case(FAIL, "Failed")]), evidence([case(FAIL, "Passed")]))
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "reports").mkdir()
            ET.ElementTree(xml).write(root / "reports/ExampleUITests-iphone-production.xml")
            (root / "reports/ExampleUITests-iphone-production.meta.json").write_text(json.dumps(meta))
            text = self.render_summary(root)
            self.assertIn("failed, then passed", text)
            self.assertIn("Expected page missing", text)
            self.assertNotIn("Jobs without a complete", text)


if __name__ == "__main__":
    unittest.main()
