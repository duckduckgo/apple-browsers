#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 ]]; then
    echo "Usage from iOS/: $0 [archive-path]" >&2
    exit 1
fi

build_action=(build)
if [[ -n "${1:-}" ]]; then
    build_action=(archive -archivePath "$1")
fi

bundle exec fastlane sync_signing

xcodebuild "${build_action[@]}" \
    -scheme "iOS Browser" \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath DerivedData \
    -configuration Release \
    -disableAutomaticPackageResolution \
    -skipPackageUpdates \
    -skipPackagePluginValidation \
    -skipMacroValidation \
    COMPILATION_CACHE_ENABLE_CACHING=YES \
    OTHER_CODE_SIGN_FLAGS=--timestamp=none \
    | xcbeautify
