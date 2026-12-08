#!/bin/bash
#
# Builds the "iOS Browser" test bundles once, then runs UnitTests and every other test bundle at the same time,
# each on its own simulator. Writes the outputs the iOS PR checks workflow reads: xcodebuild.log, unittests.xml
# and DerivedData/Logs/Test/iOS-UnitTests.xcresult. Run from the iOS directory.
#
# Usage: run-ios-unit-tests-concurrently.sh <xcodebuild destination for the UnitTests simulator>

set -uo pipefail

destination="${1:?usage: $0 <destination>}"
scripts_dir="$(cd "$(dirname "$0")" && pwd)"
results_dir="DerivedData/Logs/Test"
parts_dir="${results_dir}/parts"
second_simulator_name="CI Test Bundles"

common_args=(-scheme "iOS Browser" -derivedDataPath DerivedData -skipPackagePluginValidation -skipMacroValidation)
test_args=(-test-iterations 3 -retry-tests-on-failure -collect-test-diagnostics never)
build_settings=(DDG_SLOW_COMPILE_CHECK_THRESHOLD=250 COMPILATION_CACHE_ENABLE_CACHING=YES OTHER_CODE_SIGN_FLAGS=--timestamp=none)

build_for_testing() {
    xcodebuild build-for-testing "${common_args[@]}" -destination "$destination" "${build_settings[@]}" \
        2>&1 | tee xcodebuild.log | xcbeautify
}

runtime_identifier_for_destination() {
    local os_version
    os_version=$(sed -n 's/.*OS=\([0-9.]*\).*/\1/p' <<< "$destination")
    xcrun simctl list runtimes --json \
        | jq -r --arg version "$os_version" '.runtimes[] | select(.platform == "iOS" and .version == $version) | .identifier' \
        | head -n 1
}

create_second_simulator() {
    local device_type
    device_type=$(sed -n 's/.*name=\([^,]*\).*/\1/p' <<< "$destination")
    xcrun simctl create "$second_simulator_name" "$device_type" "$(runtime_identifier_for_destination)"
}

# Runs one group of test bundles, printing its output prefixed with the group name.
# Writes <name>.log, <name>.xml and <name>.xcresult under parts_dir.
run_test_group() {
    local name="$1" group_destination="$2"
    shift 2
    xcodebuild test-without-building "${common_args[@]}" -destination "$group_destination" \
        -resultBundlePath "${parts_dir}/${name}.xcresult" "${test_args[@]}" "$@" 2>&1 \
        | tee "${parts_dir}/${name}.log" \
        | xcbeautify --report junit --report-path "$parts_dir" --junit-report-filename "${name}.xml" \
        | sed -u "s/^/[${name}] /"
    return "${PIPESTATUS[0]}"
}

merge_results() {
    local logs=() reports=() bundles=() name
    for name in unittests other-bundles; do
        [ -f "${parts_dir}/${name}.log" ] && logs+=("${parts_dir}/${name}.log")
        [ -f "${parts_dir}/${name}.xml" ] && reports+=("${parts_dir}/${name}.xml")
        [ -d "${parts_dir}/${name}.xcresult" ] && bundles+=("${parts_dir}/${name}.xcresult")
    done
    [ ${#logs[@]} -gt 0 ] && cat "${logs[@]}" >> xcodebuild.log
    [ ${#reports[@]} -gt 0 ] && "${scripts_dir}/merge-junit-reports.py" unittests.xml "${reports[@]}"
    case ${#bundles[@]} in
        1) cp -R "${bundles[0]}" "${results_dir}/iOS-UnitTests.xcresult" ;;
        2) xcrun xcresulttool merge "${bundles[@]}" --output-path "${results_dir}/iOS-UnitTests.xcresult" ;;
    esac
}

mkdir -p "$parts_dir"
build_for_testing || exit $?

second_simulator=$(create_second_simulator) || exit $?

run_test_group unittests "$destination" -only-testing:UnitTests &
unittests_pid=$!
run_test_group other-bundles "platform=iOS Simulator,id=${second_simulator}" -skip-testing:UnitTests &
other_bundles_pid=$!

wait "$unittests_pid"; unittests_status=$?
wait "$other_bundles_pid"; other_bundles_status=$?
echo "UnitTests exit status: ${unittests_status}; other test bundles exit status: ${other_bundles_status}"

merge_results
xcrun simctl delete "$second_simulator" || true

[ "$unittests_status" -eq 0 ] && [ "$other_bundles_status" -eq 0 ]
