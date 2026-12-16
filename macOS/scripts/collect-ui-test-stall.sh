#!/bin/bash
# Run probes independently. The display server may itself be unresponsive.
set -uo pipefail

output="$1"
mkdir -p "$output" || exit 1
exec > "$output/collection.log" 2>&1
timeout_bin=$(command -v gtimeout || command -v timeout) || exit 1

probe() {
    "$timeout_bin" -k 2s 12s "$@" || echo "$1 failed (exit $?)" >&2
}

for process in "UI Tests-Runner" "$UI_TEST_APP" testmanagerd WindowServer; do
    probe sample "$process" 3 -file "$output/$process.sample.txt" &
done

probe screenresolution get > "$output/display.txt" &
probe sw_vers > "$output/os.txt" &
probe xcodebuild -version > "$output/xcode.txt" &
probe git rev-parse HEAD > "$output/commit.txt" &

# Keep automation events only. Session logs can also contain typed text and page data.
bundle=DerivedData/Logs/Test/macOS-UI-Tests.xcresult
probe find "$bundle" -name 'Session-UI Tests-*.log' -exec tail -c 1048576 {} \; |
    grep -E 'getting screen (bounds|scale|identifiers)|Got event completion callback|kAXError|SpindumpProvider|currentProcessAccessibilityActive' |
    tail -n 100 > "$output/xctest.txt" &

predicate='(process == "WindowServer" OR process == "testmanagerd" OR process == "AXUIServer" OR process == "accessibilityd") AND (logType == "error" OR logType == "fault" OR composedMessage CONTAINS[c] "display" OR composedMessage CONTAINS[c] "timeout")'
probe /usr/bin/log show --style compact --last 4m --predicate "$predicate" |
    tail -c 262144 > "$output/system.log" &
wait
