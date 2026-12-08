#!/usr/bin/env bash
set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
pr_sha=$(git rev-parse HEAD)
base_sha=$(git rev-parse HEAD^1)
seed_dir=$(mktemp -d "${RUNNER_TEMP:?}/ios-size-seed.XXXXXX")
step_output="${GITHUB_OUTPUT:?}"
export GITHUB_OUTPUT="$seed_dir/measurement"

tool_files=(
    iOS/fastlane/Fastfile
    iOS/scripts/build_release_app.sh
    iOS/scripts/measure_app_size.sh
    iOS/scripts/prepare_app_size_report.sh
)
checked_out_main=false

restore_checkout() {
    local result=$? tool_file
    if [[ "$checked_out_main" == true ]]; then
        for tool_file in "${tool_files[@]}"; do
            rm -f -- "$repo_root/$tool_file" || result=1
        done
        git -C "$repo_root" switch --detach --discard-changes "$pr_sha" || result=1
    fi
    rm -rf -- "$seed_dir"
    exit "$result"
}
trap restore_checkout EXIT

# Use the PR's measurement tools with the exact main app sources.
git -C "$repo_root" archive -o "$seed_dir/tools.tar" "$pr_sha" -- "${tool_files[@]}"
git -C "$repo_root" switch --detach "$base_sha"
checked_out_main=true
tar -xf "$seed_dir/tools.tar" -C "$repo_root"
echo "Measuring Universal size for main commit $base_sha."

(
    cd "$repo_root/iOS"
    bash scripts/build_release_app.sh "$seed_dir/main.xcarchive"
    GITHUB_EVENT_NAME=push bash scripts/prepare_app_size_report.sh build
    IOS_SIZE_BUILD_INFO=$(sed -n 's/^build-info=//p' "$GITHUB_OUTPUT") \
        bash scripts/measure_app_size.sh "$seed_dir/main.xcarchive"
)

cd "$repo_root"
IOS_SIZE_SHA="$base_sha" \
    BUILD_IDENTITY=$(sed -n 's/^cache-identity=//p' "$GITHUB_OUTPUT") \
    IOS_SIZE_REPORT=$(sed -n 's/^report=//p' "$GITHUB_OUTPUT") \
    bash iOS/scripts/prepare_app_size_report.sh main
grep '^cache-key=' "$GITHUB_OUTPUT" >> "$step_output"
