#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || ! -d "$1" ]]; then
    echo "Usage from iOS/: $0 <archive-path>" >&2
    exit 1
fi
: "${GITHUB_OUTPUT:?A GitHub Actions step output file is required.}"
: "${IOS_SIZE_BUILD_INFO:?The measured build metadata is required.}"

archive_path=$1
work_dir=$(mktemp -d "${TMPDIR:-/tmp}/ios-app-size.XXXXXX")
trap 'rm -rf -- "$work_dir"' EXIT

export_options="$work_dir/ExportOptions.plist"
export_method=$(jq -er '.build.exportMethod' <<< "$IOS_SIZE_BUILD_INFO")
cp adhocExportOptions.plist "$export_options"
plutil -replace method -string "$export_method" "$export_options"
# Fastlane uses manual signing when the export options specify profiles.
plutil -replace signingStyle -string manual "$export_options"
plutil -replace thinning -string '<none>' "$export_options"

bundle exec fastlane sync_signing_adhoc readonly:true
xcodebuild -exportArchive \
    -archivePath "$archive_path" \
    -exportPath "$work_dir/export" \
    -exportOptionsPlist "$export_options"

universal_ipas=("$work_dir/export"/*.ipa)
if [[ ${#universal_ipas[@]} != 1 || ! -f "${universal_ipas[0]}" ]]; then
    echo "Expected one Universal IPA from the unthinned export." >&2
    exit 1
fi
universal=$(LC_ALL=C zipinfo -t "${universal_ipas[0]}" 'Payload/*' | tail -n 1 | jq -Rce '
    capture("(?<install>[0-9]+) bytes uncompressed, (?<download>[0-9]+) bytes compressed:") |
    map_values(tonumber) |
    select(.download >= 500 and .install >= .download) |
    {downloadKB: (.download / 1000 | round), installKB: (.install / 1000 | round)}')

report=$(jq -ce --argjson universal "$universal" '. + {universal: $universal}' <<< "$IOS_SIZE_BUILD_INFO")
echo "Measured the Universal IPA."
printf 'report=%s\n' "$report" >> "$GITHUB_OUTPUT"
