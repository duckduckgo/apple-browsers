#!/bin/bash

set -euo pipefail

# Run as the main app's final build phase, after embedding the VPN and its extensions.
# Keep this separate from common-checks.sh, which runs before the app is built.
die() {
    echo "error: VPN embed validation: $*" >&2
    exit 1
}

validate_bundle() {
    local bundle_path=$1
    local contents_path=$2
    local plist_path="${bundle_path}/${contents_path}Info.plist"
    local executable_name

    [[ -d "${bundle_path}" ]] || die "Missing bundle: ${bundle_path}"
    [[ -r "${plist_path}" ]] || die "Missing or unreadable Info.plist: ${plist_path}"
    executable_name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "${plist_path}" 2>/dev/null) \
        || die "Cannot read CFBundleExecutable from ${plist_path}"
    [[ -n "${executable_name}" ]] || die "CFBundleExecutable is empty in ${plist_path}"

    local executable_path="${bundle_path}/${contents_path}${executable_name}"
    if [[ "${contents_path}" == "Contents/" ]]; then
        executable_path="${bundle_path}/Contents/MacOS/${executable_name}"
    fi
    [[ -f "${executable_path}" && -x "${executable_path}" ]] \
        || die "Missing or non-executable binary: ${executable_path}"
}

variant=${1:-}
case "${variant}" in
    ios)
        # Experimental deliberately does not embed PacketTunnelProvider.
        case "${CONFIGURATION:?}" in
            Experimental) exit 0 ;;
            Debug|"Alpha Debug"|Alpha|Release) ;;
            *) die "Unsupported iOS configuration: ${CONFIGURATION}" ;;
        esac
        validate_bundle "${TARGET_BUILD_DIR:?}/${PLUGINS_FOLDER_PATH:?}/PacketTunnelProvider.appex" ""
        ;;
    macos|macos-app-store)
        vpn_app="${TARGET_BUILD_DIR:?}/${CONTENTS_FOLDER_PATH:?}/Library/LoginItems/${AGENT_PRODUCT_NAME:?}.app"
        validate_bundle "${vpn_app}" "Contents/"
        validate_bundle "${vpn_app}/Contents/Library/SystemExtensions/${SYSEX_BUNDLE_ID:?}.systemextension" "Contents/"

        if [[ "${variant}" == "macos-app-store" ]]; then
            validate_bundle "${vpn_app}/Contents/PlugIns/NetworkProtectionAppExtension.appex" "Contents/"
            validate_bundle "${vpn_app}/Contents/PlugIns/VPNProxyExtension.appex" "Contents/"
        fi
        ;;
    *) die "Usage: $0 <ios|macos|macos-app-store>" ;;
esac

echo "VPN embed validation passed (${variant})"
