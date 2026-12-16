"""Run xcodebuild and bound the time between XCTest case results."""

import json
import os
import platform
import re
import signal
import subprocess
import sys
import time
from contextlib import suppress
from datetime import datetime, timezone
from pathlib import Path

CASE = re.compile(rb"^Test Case '([^']+)' (started|passed|failed|skipped)(?:\.| )")
DIAGNOSTICS = Path("ui-test-stalls")
COLLECTOR = Path(__file__).with_name("collect-ui-test-stall.sh")


def record(event, **fields):
    entry = dict(event=event, utc=datetime.now(timezone.utc).isoformat(), **fields)
    line = json.dumps(entry)
    print(f"UI test watchdog {line}", file=sys.stderr, flush=True)
    if DIAGNOSTICS.exists():
        with (DIAGNOSTICS / "events.jsonl").open("a") as log:
            print(line, file=log)


def stop_group(process, grace):
    with suppress(ProcessLookupError):
        os.killpg(process.pid, signal.SIGTERM)
        deadline = time.monotonic() + grace
        while time.monotonic() < deadline:
            process.poll()
            os.killpg(process.pid, 0)
            time.sleep(0.1)
        os.killpg(process.pid, signal.SIGKILL)
    with suppress(subprocess.TimeoutExpired):
        process.wait(timeout=grace)


def case_events(log):
    # tee may still be writing the last line. Read it again on the next poll.
    end = os.fstat(log.fileno()).st_size
    while log.tell() < end:
        line = log.readline()
        if not line.endswith(b"\n"):
            log.seek(-len(line), os.SEEK_CUR)
            break
        match = CASE.match(line)
        if match:
            yield match[1].decode(errors="replace"), match[2].decode()


def monitor(process, log, captures, limit, grace, poll):
    current = last_result = None
    completed = stalls = samples = 0
    longest = 0
    last_progress = time.monotonic()
    collector = None
    try:
        while True:
            now = time.monotonic()
            longest = max(longest, now - last_progress)
            for test, status in case_events(log):
                if status == "started":
                    current = test
                    continue
                if samples:
                    record("recovered", test=test, seconds=round(now - last_progress))
                last_progress = now
                completed += 1
                last_result, current = test, None
                samples = 0

            if process.poll() is not None:
                return process.returncode
            elapsed = now - last_progress
            if elapsed >= limit:
                record("timeout", seconds=round(elapsed), current=current, last_result=last_result)
                print(f"::error::No XCTest case finished in {limit}s. Stopping xcodebuild.", file=sys.stderr)
                return 124
            if samples < len(captures) and elapsed >= captures[samples]:
                if samples == 0:
                    stalls += 1
                    DIAGNOSTICS.mkdir(exist_ok=True)
                    if "GITHUB_OUTPUT" in os.environ:
                        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
                            print("stalled=true", file=output)
                record("capture", seconds=round(elapsed), current=current, last_result=last_result)
                folder = DIAGNOSTICS / f"stall-{stalls}-{captures[samples]}s"
                collector = subprocess.Popen(["bash", COLLECTOR, folder], start_new_session=True)
                samples += 1
            with suppress(subprocess.TimeoutExpired):
                process.wait(timeout=poll)
    finally:
        if process.returncode is None:
            stop_group(process, grace)
        record("finished", results=completed, stalls=stalls, max_gap_seconds=round(longest),
               exit_code=process.returncode, os_version=platform.mac_ver()[0],
               **{key: os.getenv(key) for key in (
                   "UI_TEST_ID", "UI_TEST_RUNNER", "UI_TEST_XCODE", "RUNNER_NAME",
                   "GITHUB_REPOSITORY", "GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT", "GITHUB_SHA"
               )})
        if collector:
            try:
                collector.wait(timeout=18)
            except subprocess.TimeoutExpired:
                stop_group(collector, 2)


def run(command, captures=(180, 240), limit=300, grace=5, poll=1):
    # Read the file written by tee so the timer keeps running while xcodebuild is silent.
    with open("ui-tests.log", "w+b") as log:
        process = subprocess.Popen(command, start_new_session=True)
        return monitor(process, log, captures, limit, grace, poll)


if __name__ == "__main__":
    def cancel(signum, frame):
        sys.exit(128 + signum)

    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, cancel)
    sys.exit(run(sys.argv[1:]))
