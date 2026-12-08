#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage from iOS/: $0 <archive-path> <device-model>" >&2
    exit 1
fi
: "${GITHUB_OUTPUT:?A GitHub Actions step output file is required.}"

archive_path=$1
device_model=$2
export_method=release-testing
if [[ ! -d "$archive_path" ]]; then
    echo "Expected an Xcode archive at $archive_path." >&2
    exit 1
fi
if [[ ! "$device_model" =~ ^iPhone[0-9]+,[0-9]+$ ]]; then
    echo "Expected an iPhone model identifier, such as iPhone16,1." >&2
    exit 1
fi

sha=$(git rev-parse HEAD)
base_sha=''
if [[ "${GITHUB_EVENT_NAME:-}" == pull_request ]]; then
    base_sha=$(git rev-parse HEAD^1)
fi
if [[ ! "$sha" =~ ^[a-f0-9]{40}$ || ( -n "$base_sha" && ! "$base_sha" =~ ^[a-f0-9]{40}$ ) ]]; then
    echo "Expected full commit SHAs for the measured build and its base." >&2
    exit 1
fi

sdk_build=$(xcrun --sdk iphoneos --show-sdk-build-version)
xcode_version=$(xcodebuild -version)
if [[ -z "$sdk_build" || -z "$xcode_version" ]]; then
    echo "Missing iOS build metadata." >&2
    exit 1
fi

work_dir=$(mktemp -d "${TMPDIR:-/tmp}/ios-app-size.XXXXXX")
trap 'rm -rf -- "$work_dir"' EXIT

export_options="$work_dir/ExportOptions.plist"
export_path="$work_dir/export"
cp adhocExportOptions.plist "$export_options"
plutil -replace method -string "$export_method" "$export_options"
# Fastlane uses manual signing when the export options specify profiles.
plutil -replace signingStyle -string manual "$export_options"
plutil -replace thinning -string "$device_model" "$export_options"

bundle exec fastlane sync_signing_adhoc readonly:true
if ! xcodebuild -exportArchive \
    -archivePath "$archive_path" \
    -exportPath "$export_path" \
    -exportOptionsPlist "$export_options"; then
    echo "Could not export $archive_path for $device_model using $export_method." >&2
    exit 1
fi

parser_output="$work_dir/size-output"
: > "$parser_output"
GITHUB_OUTPUT="$parser_output" bash ../.github/actions/measure-app-size/parse_app_size.sh \
    "$export_path/App Thinning Size Report.txt" "$device_model"

download_kb=$(sed -n 's/^download_kb=//p' "$parser_output")
install_kb=$(sed -n 's/^installation_kb=//p' "$parser_output")
if [[ ! "$download_kb" =~ ^[1-9][0-9]*$ || ! "$install_kb" =~ ^[1-9][0-9]*$ || "$install_kb" -lt "$download_kb" ]]; then
    echo "Invalid download or installation size in the iOS app size report." >&2
    exit 1
fi

build=$(jq -cn \
    --arg sdkBuild "$sdk_build" \
    --arg xcode "$xcode_version" \
    --arg deviceModel "$device_model" \
    --arg exportMethod "$export_method" \
    '{
        configuration: "Release",
        sdk: "iphoneos",
        sdkBuild: $sdkBuild,
        xcode: $xcode,
        deviceModel: $deviceModel,
        exportMethod: $exportMethod
    }')
identity_input=$(jq -c '[.configuration, .sdk, .sdkBuild, .xcode, .deviceModel, .exportMethod]' <<< "$build")
cache_identity=$(printf '%s' "$identity_input" | shasum -a 256)

report=$(jq -cn \
    --arg sha "$sha" \
    --argjson build "$build" \
    --argjson downloadKB "$download_kb" \
    --argjson installKB "$install_kb" \
    '{sha: $sha, build: $build, downloadKB: $downloadKB, installKB: $installKB}')

printf 'report=%s\nsha=%s\nbase_sha=%s\ncache_identity=%s\n' \
    "$report" "$sha" "$base_sha" "${cache_identity%% *}" >> "$GITHUB_OUTPUT"
