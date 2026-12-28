#!/bin/bash

set -eo pipefail

if [[ -z "$1" ]]; then
	echo "Usage: $(basename "$0") <runner_macos_version>"
	exit 1
fi

runner_version="$(cut -d. -f1,2 <<< "$1")"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
environment_file="SharedPackages/SnapshotTestingSupport/Sources/SnapshotTestingSupport/SnapshotEnvironment.swift"
expected_version="$(sed -nE 's/.*ciMacOSVersion = OperatingSystemVersion\(majorVersion: ([0-9]+), minorVersion: ([0-9]+).*/\1.\2/p' "${repo_root}/${environment_file}")"

if [[ -z "${expected_version}" ]]; then
	echo "::error::Couldn't read ciMacOSVersion from ${environment_file}"
	exit 1
fi

if [[ "${runner_version}" == "${expected_version}" ]]; then
	echo "The runner's macOS version (${runner_version}) matches SnapshotEnvironment.ciMacOSVersion."
	exit 0
fi

title="macOS version changed, check this first"
message="This runner has macOS ${runner_version}, but the snapshots expect ${expected_version}. Snapshot and other test failures in this job may come from the runner update, not from this PR."
docs_url="https://github.com/duckduckgo/apple-browsers/blob/main/SharedPackages/SnapshotTestingSupport/README.md#when-the-ci-macos-version-changes"

echo "::error title=${title//,/%2C}::${message} How to fix it: ${docs_url}"

if [[ -n "${GITHUB_STEP_SUMMARY}" ]]; then
	printf '## ⚠️ %s\n\n%s [How to fix it](%s)\n\n' "${title}" "${message}" "${docs_url}" >> "${GITHUB_STEP_SUMMARY}"
fi
