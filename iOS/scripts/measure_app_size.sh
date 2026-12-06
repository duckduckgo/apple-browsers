#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: $0 <app-path> [base-sha]" >&2
    exit 1
fi

app_path=$1
base_sha=${2:-}
if [[ $# -eq 1 && "${GITHUB_EVENT_NAME:-}" == pull_request ]]; then
    base_sha=$(git rev-parse HEAD^1)
fi
: "${GITHUB_OUTPUT:?A GitHub Actions step output file is required.}"

if [[ ! -d "$app_path" || -L "$app_path" ]]; then
    echo "Expected an iOS app bundle directory at $app_path." >&2
    exit 1
fi

if [[ -n "$base_sha" && ! "$base_sha" =~ ^[a-f0-9]{40}$ ]]; then
    echo "Expected a full base commit SHA." >&2
    exit 1
fi

executable_name=$(plutil -extract CFBundleExecutable raw -o - "$app_path/Info.plist")
if [[ -z "$executable_name" || "$executable_name" == */* ]]; then
    echo "Invalid CFBundleExecutable in the iOS app bundle." >&2
    exit 1
fi

executable_path="$app_path/$executable_name"
if [[ ! -f "$executable_path" || -L "$executable_path" ]]; then
    echo "Expected a regular app executable file." >&2
    exit 1
fi

executable_bytes=$(stat -f '%z' "$executable_path")
# Count the logical size of regular files. Do not follow framework or resource symlinks.
bundle_bytes=$(find "$app_path" -type f -exec stat -f '%z' {} + | awk '{ bytes += $1 } END { printf "%.0f\n", bytes }')
if [[ "$executable_bytes" -le 0 || "$bundle_bytes" -lt "$executable_bytes" ]]; then
    echo "Invalid iOS app bundle or executable size." >&2
    exit 1
fi

sha=$(git rev-parse HEAD)
sdk_build=$(xcrun --sdk iphoneos --show-sdk-build-version)
xcode_version=$(xcodebuild -version)
architectures=$(xcrun lipo -archs "$executable_path")
if [[ -z "$sdk_build" || -z "$xcode_version" || -z "$architectures" ]]; then
    echo "Missing iOS build metadata." >&2
    exit 1
fi

build=$(jq -cn \
    --arg sdkBuild "$sdk_build" \
    --arg xcode "$xcode_version" \
    --arg architectures "$architectures" \
    '{
        configuration: "Release",
        sdk: "iphoneos",
        sdkBuild: $sdkBuild,
        xcode: $xcode,
        architectures: ($architectures | [scan("\\S+")] | sort)
    }')
identity_input=$(jq -c '[.configuration, .sdk, .sdkBuild, .xcode, .architectures]' <<< "$build")
cache_identity=$(printf '%s' "$identity_input" | shasum -a 256)

report=$(jq -cn \
    --arg sha "$sha" \
    --argjson build "$build" \
    --argjson bundleBytes "$bundle_bytes" \
    --argjson executableBytes "$executable_bytes" \
    '{schemaVersion: 1, sha: $sha, build: $build, bundleBytes: $bundleBytes, executableBytes: $executableBytes}')

printf 'report=%s\nsha=%s\nbase_sha=%s\ncache_identity=%s\n' \
    "$report" "$sha" "$base_sha" "${cache_identity%% *}" >> "$GITHUB_OUTPUT"
