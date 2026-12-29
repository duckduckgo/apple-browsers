#!/usr/bin/env bats

setup() {
	SCRIPT="$BATS_TEST_DIRNAME/../../report_macos_version_mismatch.sh"
	export GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/summary.md"
	touch "$GITHUB_STEP_SUMMARY"
}

expected_version() {
	"$SCRIPT" 1.0 | sed -nE 's/.*the snapshots expect ([0-9]+\.[0-9]+)\..*/\1/p'
}

@test "reports a mismatch in an annotation and the job summary" {
	version="$(expected_version)"
	[ -n "$version" ]
	: > "$GITHUB_STEP_SUMMARY"

	run "$SCRIPT" "${version}9.1"

	[ "$status" -eq 0 ]
	[[ "$output" == "::error title=macOS version changed%2C check this first::This runner has macOS ${version}9, but the snapshots expect ${version}."* ]]
	grep -q "macOS version changed, check this first" "$GITHUB_STEP_SUMMARY"
}

@test "reports nothing when only the patch version differs" {
	version="$(expected_version)"
	[ -n "$version" ]
	: > "$GITHUB_STEP_SUMMARY"

	run "$SCRIPT" "$version.9"

	[ "$status" -eq 0 ]
	[[ "$output" != *"::error"* ]]
	[ ! -s "$GITHUB_STEP_SUMMARY" ]
}

@test "fails without a runner version" {
	run "$SCRIPT"

	[ "$status" -eq 1 ]
}
