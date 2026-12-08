#!/usr/bin/env bash
set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
base_sha=$(git rev-parse HEAD^1)
tools_dir=$(mktemp -d "${RUNNER_TEMP:?}/ios-size-tools.XXXXXX")
trap 'rm -rf -- "$tools_dir"' EXIT

# Keep the sizing tools from the PR while building the unmodified main app.
tool_files=(
    .github/actions/measure-app-size/parse_app_size.sh
    iOS/fastlane/Fastfile
    iOS/scripts/build_release_app.sh
    iOS/scripts/measure_app_size.sh
)
git -C "$repo_root" archive -o "$tools_dir/size-tools.tar" HEAD -- "${tool_files[@]}"
git -C "$repo_root" switch --detach "$base_sha"
tar -xf "$tools_dir/size-tools.tar" -C "$repo_root"

echo "Building main commit $base_sha for the iOS size baseline."
