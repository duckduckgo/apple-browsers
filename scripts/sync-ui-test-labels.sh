#!/bin/bash
#
# Creates or updates the labels that start UI test runs on PRs:
#   "<Platform> UI Tests: All", "<Platform> UI Tests: <Folder>" for each test folder,
#   and on macOS "macOS UI Tests: App Store Sandbox".
#
# Usage: sync-ui-test-labels.sh --platform <macos|ios> [--dry-run]
#
# Safe to run again. It does not delete labels of removed folders.
# Requires an authenticated gh CLI.

set -eo pipefail

repo="duckduckgo/apple-browsers"
label_color="1d76db"
repo_root="$(cd "$(dirname "$0")/.." && pwd)"

print_usage_and_exit() {
	cat <<- EOF >&2
	Usage:
	  $(basename "$0") --platform <macos|ios> [--dry-run]

	EOF
	echo "$1" >&2
	exit 2
}

read_command_line_arguments() {
	platform=""
	dry_run=0

	while [[ $# -gt 0 ]]; do
		case "$1" in
			--platform)
				[[ -n "$2" ]] || print_usage_and_exit "--platform needs a value"
				platform="$2"
				shift 2
				;;
			--dry-run)
				dry_run=1
				shift
				;;
			-h|--help)
				print_usage_and_exit ""
				;;
			*)
				print_usage_and_exit "Unknown argument: $1"
				;;
		esac
	done

	[[ -n "$platform" ]] || print_usage_and_exit "--platform is required"
}

# Sets label_prefix, platform_name, tests_path and special_labels (name|description lines) for the platform.
configure_platform() {
	case "$platform" in
		macos)
			platform_name="macOS"
			label_prefix="macOS UI Tests: "
			tests_path="macOS/UITests"
			special_labels=("App Store Sandbox|Builds the App Store app and runs AppStoreSandboxUITests on this PR")
			;;
		ios)
			platform_name="iOS"
			label_prefix="iOS UI Tests: "
			tests_path="iOS/UITests"
			special_labels=()
			;;
		*)
			print_usage_and_exit "Unknown platform: $platform (use macos or ios)"
			;;
	esac
}

# Prints the test classes in a folder, one per line.
# Uses the same detection as .github/actions/resolve-ui-tests-label, so a label exists only for a
# folder that the workflow accepts.
test_classes_in() {
	grep -rhE "class.*:.*(UITestCase|XCTestCase)" "$1" --include="*.swift" \
		| sed -E 's/^[^c]*class[[:space:]]+([A-Za-z0-9_]+)[[:space:]]*:.*/\1/' \
		| grep -vx "UITestCase" \
		| sort -u \
		|| true
}

sync_label() {
	local name="$1"
	local description="$2"

	if [[ $dry_run -eq 1 ]]; then
		echo "[DRY RUN] Created or update: ${name} (${description})"
	else
		gh label create "$name" --color "$label_color" --description "$description" --force --repo "$repo"
		echo "Created or updated: ${name}"
	fi
}

main() {
	read_command_line_arguments "$@"
	configure_platform

	sync_label "${label_prefix}All" "Runs all ${platform_name} UI tests on this PR, the same as a full run"

	local special
	for special in "${special_labels[@]}"; do
		sync_label "${label_prefix}${special%%|*}" "${special#*|}"
	done

	local folder name
	for folder in "${repo_root}/${tests_path}"/*/; do
		name="$(basename "$folder")"
		# The workflow accepts only these characters in a folder label
		if [[ ! "$name" =~ ^[A-Za-z0-9_]+$ ]]; then
			echo "Skipping ${name}: the folder name has characters a label cannot use"
			continue
		fi
		if [[ -z "$(test_classes_in "$folder")" ]]; then
			echo "Skipping ${name}: no test classes"
			continue
		fi
		sync_label "${label_prefix}${name}" "Runs the ${platform_name} UI tests in ${tests_path}/${name} on this PR"
	done
}

main "$@"
