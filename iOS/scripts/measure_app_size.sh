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
    echo "Expected an iPhone model identifier, such as iPhone19,2." >&2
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
cp adhocExportOptions.plist "$export_options"
plutil -replace method -string "$export_method" "$export_options"
# Fastlane uses manual signing when the export options specify profiles.
plutil -replace signingStyle -string manual "$export_options"

export_variant() {
    local thinning="$1" export_path="$2"
    plutil -replace thinning -string "$thinning" "$export_options"
    xcodebuild -exportArchive \
        -archivePath "$archive_path" \
        -exportPath "$export_path" \
        -exportOptionsPlist "$export_options"
}

bundle exec fastlane sync_signing_adhoc readonly:true
export_variant "$device_model" "$work_dir/device"
iphone_variants=$(bash ../.github/actions/measure-app-size/parse_app_size.sh \
    "$work_dir/device/App Thinning Size Report.txt" "$device_model")

# Xcode's device report only lists thinned variants. Measure the unthinned IPA's app payload separately.
export_variant '<none>' "$work_dir/universal"
universal_ipas=("$work_dir/universal"/*.ipa)
if [[ ${#universal_ipas[@]} != 1 || ! -f "${universal_ipas[0]}" ]]; then
    echo "Expected one Universal IPA from the unthinned export." >&2
    exit 1
fi
universal=$(LC_ALL=C zipinfo -t "${universal_ipas[0]}" 'Payload/*' | tail -n 1 | jq -Rce '
    capture("(?<install>[0-9]+) bytes uncompressed, (?<download>[0-9]+) bytes compressed:") |
    map_values(tonumber) |
    select(.download >= 500 and .install >= .download) |
    {downloadKB: (.download / 1000 | round), installKB: (.install / 1000 | round)}')

report=$(jq -cn \
    --arg sha "$sha" \
    --arg sdkBuild "$sdk_build" \
    --arg xcode "$xcode_version" \
    --arg deviceModel "$device_model" \
    --arg exportMethod "$export_method" \
    --argjson universal "$universal" \
    --argjson iphones "$iphone_variants" \
    '{sha: $sha, universal: $universal, iphones: $iphones, build: {
        configuration: "Release",
        sdk: "iphoneos",
        sdkBuild: $sdkBuild,
        xcode: $xcode,
        deviceModel: $deviceModel,
        exportMethod: $exportMethod
    }}')
identity_input=$(jq -c '.build | [.configuration, .sdk, .sdkBuild, .xcode, .deviceModel, .exportMethod]' <<< "$report")
cache_identity=$(printf '%s' "$identity_input" | shasum -a 256)

jq -r --arg model "$device_model" '"Measured Universal and \($model) (\(.iphones | length) iOS versions)."' <<< "$report"

printf 'report=%s\nsha=%s\nbase_sha=%s\ncache_identity=%s\n' \
    "$report" "$sha" "$base_sha" "${cache_identity%% *}" >> "$GITHUB_OUTPUT"
