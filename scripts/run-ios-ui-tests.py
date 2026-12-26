#!/usr/bin/env python3
"""Run a UI-test class once, then retry only complete native failed methods once."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET


IDENTIFIER = r"[^/\s()\[\]]+"
SELECTOR = re.compile(rf"UI Tests/({IDENTIFIER})/{IDENTIFIER}")
CASE = re.compile(rf"Test Case '-\[(?:UI_Tests\.)?({IDENTIFIER}) ({IDENTIFIER})\]' "
                  r"(started|passed|failed|skipped)(?: \([0-9.]+ seconds\))?\.")
RUNNER_FAULT = re.compile(
    r"^[ \t]*(?:Restarting after unexpected exit|Early unexpected exit|"
    r"Test runner(?: process)? (?:crashed|exited|failed)|"
    r"(?:Lost connection to|Failed to establish communication with) (?:the )?test ?(?:runner|manager)|"
    r"Testing cancell?ed\.?[ \t]*\r?$|Test Case '-\[.*\]' exceeded (?:execution )?time allowance)",
    re.IGNORECASE | re.MULTILINE)
TIMEOUT_MESSAGE = re.compile(r"Test exceeded execution time allowance of [0-9]+ minutes?")
# The crash signatures of inject-xcresult-crashes-into-junit.py.
CRASH_MESSAGE = re.compile(r"Test crashed\b|Crash:\s")
# Text may follow the period on the timeout line. A second event or fault may not.
SUFFIX_FAULT = re.compile(
    r"Test (?:Case|Suite) '|Restarting after|unexpected exit|Test runner(?: process)? (?:crashed|exited|failed)|"
    r"Lost connection|Failed to establish communication|Testing cancell?ed|exceeded (?:execution )?time allowance|"
    r"Fatal error:|" + CRASH_MESSAGE.pattern, re.IGNORECASE)
# A timed-out method has no "failed" line. XCTest names it, then restarts the runner.
TIMEOUT_RESTART = re.compile(
    rf"^[ \t]*Test Case '-\[(?:UI_Tests\.)?({IDENTIFIER}) ({IDENTIFIER})\]' "
    r"exceeded execution time allowance of [0-9]+ minutes?(?:\.( .*)?)?\n"
    r"((?:(?!.*Test Case ').*\n)*?)"
    r"Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches\.$",
    re.MULTILINE)
INVALID_XML = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]")


def save(path, data):
    path.write_text(json.dumps(data, indent=2) + "\n")


def save_report_metadata(path, data):
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(data, indent=2) + "\n")
    temporary.replace(path)


def validate_selectors(selected, test_class):
    if not selected or len(set(selected)) != len(selected):
        raise ValueError("Selection contains zero or duplicate methods")
    for item in selected:
        match = SELECTOR.fullmatch(item)
        if not match or match[1] != test_class:
            raise ValueError(f"Invalid method selector for {test_class}: {item!r}")


def cases_from_tree(data):
    result = []

    def visit(node):
        if node.get("nodeType") == "Test Case":
            result.append(node)
        else:
            for child in node.get("children", []):
                visit(child)
    for node in data["testNodes"]:
        visit(node)
    return result


def messages(node, include_location=True):
    result = []
    if node.get("nodeType") == "Failure Message":
        text = node["name"]
        if include_location:
            location = node.get("sourceLocation", {})
            text = f"{location.get('filePath', '')}:{location.get('lineNumber', '')} {text}".strip()
        result.append(text)
    for child in node.get("children", []):
        result.extend(messages(child, include_location))
    return result


def fold_timeouts(log, timed_out):
    """Replace each natively confirmed timeout and its restart with the missing terminal line."""
    def fold(match):
        suffix = match[3] or ""
        if f"UI Tests/{match[1]}/{match[2]}" not in timed_out or SUFFIX_FAULT.search(suffix):
            return match[0]
        return f"Test Case '-[UI_Tests.{match[1]} {match[2]}]' failed.{suffix}\n{match[4]}"
    return TIMEOUT_RESTART.sub(fold, log)


def validate_attempt(summary, tree, log, expected, exit_code, retry_test_timeouts=False):
    """Reject partial/crashed runs before any retry can be selected."""
    cases = cases_from_tree(tree)
    actual = ["UI Tests/" + item["nodeIdentifier"].removesuffix("()") for item in cases]
    if len(set(actual)) != len(actual) or set(actual) != set(expected):
        raise ValueError("Native cases differ from the exact method selection")
    counts = {status: sum(case.get("result") == status for case in cases)
              for status in ("Passed", "Failed", "Skipped")}
    if sum(counts.values()) != len(cases) or counts["Skipped"] == len(cases):
        raise ValueError("Native results are unknown or contain no executed methods")
    for key, status in (("passedTests", "Passed"), ("failedTests", "Failed"), ("skippedTests", "Skipped")):
        if summary.get(key) != counts[status]:
            raise ValueError("Native summary and test tree disagree")
    if summary.get("totalTestCount") != len(cases) or summary.get("expectedFailures", 0):
        raise ValueError("Unexpected native test count or expected-failure result")
    failed = [identifier for identifier, case in zip(actual, cases) if case["result"] == "Failed"]
    if exit_code != (65 if failed else 0) or summary.get("result") != ("Failed" if failed else "Passed"):
        raise ValueError("xcodebuild exit/native outcome disagree or indicate a runner fault")
    timed_out = {identifier for identifier, case in zip(actual, cases)
                 if retry_test_timeouts and case["result"] == "Failed"
                 and any(TIMEOUT_MESSAGE.fullmatch(text) for text in messages(case, include_location=False))}
    log = fold_timeouts(log, timed_out)
    if RUNNER_FAULT.search(log) or any(
        RUNNER_FAULT.search(text) for case in cases for text in messages(case, include_location=False)
    ):
        raise ValueError("Runner fault/timeout observed; no retry is permitted")
    if timed_out:
        native = [text for node in tree["testNodes"] for text in messages(node, include_location=False)]
        native += [failure["failureText"] for failure in summary.get("testFailures", [])]
        if "Restarting after unexpected exit" in log or any(
            CRASH_MESSAGE.search(text) or RUNNER_FAULT.search(text) for text in native
        ):
            raise ValueError("Crash, fault or extra restart beside a timeout; no retry is permitted")
    events = {}
    for match in CASE.finditer(log):
        key = f"UI Tests/{match[1]}/{match[2]}"
        events.setdefault(key, []).append(match[3])
    for identifier, case in zip(actual, cases):
        state = case["result"].lower()
        if events.get(identifier) != ["started", state]:
            raise ValueError("Missing/duplicate raw method start or terminal result")
        repetitions = [child for child in case.get("children", []) if child.get("nodeType") == "Repetition"]
        if len(repetitions) > 1 or any(rep.get("result") != case["result"] for rep in repetitions):
            raise ValueError("Unexpected built-in test repetition")
    if set(events) != set(expected):
        raise ValueError("Raw log contains methods outside the exact selection")
    return cases, failed


def write_report(path, test_id, attempts):
    """Keep native failures/skips even when xcbeautify omits a timed-out method."""
    root = ET.Element("testsuites")
    report_attempts = [attempt for index, attempt in enumerate(attempts)
                       if index == 0 or attempt.get("validated")]
    cases = [case for attempt in report_attempts for case in attempt.get("cases", [])]
    suite = ET.SubElement(root, "testsuite", name=test_id, tests=str(len(cases)),
                          failures=str(sum(c.get("result") == "Failed" for c in cases)),
                          errors=str(sum(c.get("result") not in ("Passed", "Failed", "Skipped") for c in cases)),
                          skipped=str(sum(c.get("result") == "Skipped" for c in cases)))
    for case in cases:
        identifier = case.get("nodeIdentifier", "")
        cls, _, name = identifier.partition("/")
        item = ET.SubElement(suite, "testcase", classname="UI_Tests." + cls, name=name.removesuffix("()"),
                             time=str(case.get("durationInSeconds", 0)))
        if case.get("result") == "Failed":
            text = "\n".join(messages(case)) or case.get("details") or "Native XCTest failure; see retained xcresult"
            text = INVALID_XML.sub("", text)
            ET.SubElement(item, "failure", message=text).text = text
        elif case.get("result") == "Skipped":
            text = case.get("details", "Native XCTest skipped this method")
            ET.SubElement(item, "skipped", message=INVALID_XML.sub("", text))
        elif case.get("result") != "Passed":
            ET.SubElement(item, "error", message="Unknown/incomplete native result; shard marked invalid")
    ET.indent(root)
    temporary = path.with_suffix(path.suffix + ".tmp")
    ET.ElementTree(root).write(temporary, encoding="utf-8", xml_declaration=True)
    temporary.replace(path)


def capture(command, log_path):
    with log_path.open("w") as log:
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        formatter = subprocess.Popen(["xcbeautify"], stdin=subprocess.PIPE, text=True)
        for line in process.stdout:
            log.write(line)
            log.flush()
            if formatter.stdin:
                try:
                    formatter.stdin.write(line)
                    formatter.stdin.flush()
                except BrokenPipeError:
                    formatter.stdin = None
        if formatter.stdin:
            formatter.stdin.close()
        code = process.wait()
        if formatter.wait() != 0:
            raise ValueError("xcbeautify failed")
    return code


def native(command, path):
    output = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", command,
                                      "--path", str(path / "TestResults.xcresult"), "--compact"], text=True)
    data = json.loads(output)
    save(path / f"{command}.json", data)
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--xctestrun", required=True)
    parser.add_argument("--destination", required=True)
    parser.add_argument("--test-class", required=True)
    parser.add_argument("--selector", action="append", default=[], metavar="UI Tests/Class/testMethod")
    parser.add_argument("--diagnostics-mode", choices=("default", "never"), default="never")
    parser.add_argument("--no-retry", action="store_true", help="Run only the initial attempt for stateful test methods")
    parser.add_argument("--retry-test-timeouts", action="store_true",
                        help="Also retry methods that exceeded their time allowance; --no-retry wins")
    args = parser.parse_args()
    if not re.fullmatch(IDENTIFIER, args.test_class):
        parser.error("Invalid test class")
    output = Path("ui-test-attempts")
    output.mkdir()  # Never overwrite evidence from a prior invocation.
    reports = Path("reports")
    reports.mkdir(exist_ok=True)
    stem = f"{args.test_class}-{os.environ['DEVICE']}-{os.environ['USER_MODE']}"
    invalid = reports / f"{stem}.invalid"
    invalid.touch()
    metadata = {"workflow_attempt": int(os.environ["GITHUB_RUN_ATTEMPT"]),
                "run_id": os.environ["GITHUB_RUN_ID"], "checkout_sha": os.environ["CHECKOUT_SHA"],
                "device": os.environ["DEVICE"], "user_mode": os.environ["USER_MODE"],
                "destination": args.destination, "xctestrun": args.xctestrun,
                "selected_selectors": args.selector, "attempts": [], "complete": False}
    base = ["xcodebuild", "test-without-building", "-xctestrun", args.xctestrun,
            "-destination", args.destination, "-parallel-testing-enabled", "NO"]
    attempts = metadata["attempts"]
    status = 1
    try:
        validate_selectors(args.selector, args.test_class)
        selected = args.selector
        attempt_names = ("initial",) if args.no_retry else ("initial", "retry")
        for name in attempt_names:
            path = output / name
            path.mkdir()
            command = base + ["-resultBundlePath", str(path / "TestResults.xcresult")]
            command += ["-only-testing:" + identifier for identifier in selected]
            if args.diagnostics_mode == "never":
                command += ["-collect-test-diagnostics", "never"]
            record = {"name": name, "selected": selected, "cases": []}
            attempts.append(record)
            save(path / "command.json", command)
            started = time.monotonic()
            code = capture(command, path / "ui-tests.log")
            record.update(exit_code=code, seconds=time.monotonic() - started)
            summary, tree = native("summary", path), native("tests", path)
            record["cases"] = cases_from_tree(tree)  # Preserve partial evidence even if validation rejects it.
            _, failed = validate_attempt(summary, tree, (path / "ui-tests.log").read_text(), selected, code,
                                         args.retry_test_timeouts and not args.no_retry)
            if name == "retry" and any(case["result"] == "Skipped" for case in record["cases"]):
                raise ValueError("A selected failed method was skipped on retry")
            record["validated"] = True
            if not failed:
                status = 0
                break
            selected = failed  # No class fallback; only first-attempt native failures.
            if name == "initial":
                # Checkpoint a known failure before a retry can be interrupted.
                test_id = f"{args.test_class} ({os.environ['DEVICE_NAME']}, iOS {os.environ['IOS_VERSION']}, {os.environ['USER_MODE']})"
                report_path = reports / f"{stem}.xml"
                write_report(report_path, test_id, attempts)
                ET.parse(report_path)
                metadata["exit_code"] = status
                save_report_metadata(reports / f"{stem}.meta.json", metadata)
        metadata["complete"] = True
        metadata["final_failed_selectors"] = selected if status else []
    except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.SubprocessError) as error:
        metadata["error"] = str(error)
        print(f"::error::{error}", file=sys.stderr)
    finally:
        try:
            test_id = f"{args.test_class} ({os.environ['DEVICE_NAME']}, iOS {os.environ['IOS_VERSION']}, {os.environ['USER_MODE']})"
            write_report(reports / f"{stem}.xml", test_id, attempts)
            ET.parse(reports / f"{stem}.xml")
            with Path("ui-tests.log").open("w") as combined:
                for name in ("initial", "retry"):
                    path = output / name / "ui-tests.log"
                    if path.exists():
                        combined.write(path.read_text())
        except (OSError, ValueError, KeyError, TypeError, AttributeError, ET.ParseError) as error:
            metadata.update(complete=False, error=f"Report finalization failed: {error}")
            status = 1
            print(f"::error::{metadata['error']}", file=sys.stderr)
        metadata["exit_code"] = status
        save_report_metadata(reports / f"{stem}.meta.json", metadata)
        if metadata["complete"]:
            invalid.unlink()
    return status


if __name__ == "__main__":
    sys.exit(main())
