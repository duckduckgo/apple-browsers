#!/usr/bin/env bash
#
# Prints the Xcode invocations that Bitrise Build Cache recorded in this job,
# so that they can be compared with the Build Cache dashboard.
#
# Usage: report_bitrise_build_cache.sh [xcodebuild-log ...]
#
# Prints only the invocation ID, start time, exit code, hit rate and command of
# each invocation, and the wrapper's "Xcode invocation ID" lines from the given
# xcodebuild logs. It does not print the wrapper's own log files, because this
# repository is public.

set -uo pipefail

invocations_dir="${HOME}/.local/state/bitrise-build-cache/invocations"

echo "::group::Bitrise Build Cache invocations recorded in this job"
shopt -s nullglob
files=("${invocations_dir}"/*.ndjson)
if (( ${#files[@]} == 0 )); then
    echo "No invocation records found in ${invocations_dir}"
else
    jq -r '[.started_at, .invocation_id, "exit=\(.exit_code)", "hit_rate=\(.hit_rate // 0)", (.command // "" | .[0:400])] | @tsv' "${files[@]}"
    echo "Total invocations: $(cat "${files[@]}" | grep -c .)"
fi
echo "::endgroup::"

for log in "$@"; do
    echo "::group::Wrapper invocation lines in ${log}"
    if [[ -f "${log}" ]]; then
        grep -E "Xcode invocation ID:|Invocation (saved|succeeded|failed)" "${log}" || echo "No wrapper invocation lines found"
    else
        echo "Log file not found"
    fi
    echo "::endgroup::"
done
