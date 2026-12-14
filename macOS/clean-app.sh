#!/bin/bash

delete_data() {
    bundle_id="$1"

    echo "Deleting data for ${bundle_id}"

    if defaults read "${bundle_id}" &>/dev/null; then
        defaults delete "${bundle_id}"
    fi

    data_path="${HOME}/Library/Containers/${bundle_id}/Data"
    if [[ -d "${data_path}" ]]; then
        printf '%s' "    Deleting ${data_path} ... "
        rm -r "${data_path}" || { echo "❌"; exit 1; }
        echo "✅"
    else
        echo "    Nothing to do for ${data_path}"
    fi

    if [[ -n "${clear_webkit_dir}" ]]; then
        webkit_dir="${HOME}/Library/WebKit/${bundle_id}"
        if [[ -d "${webkit_dir}" ]]; then
            printf '%s' "    Deleting ${webkit_dir} ... "
            rm -r "${webkit_dir}" || { echo "❌"; exit 1; }
            echo "✅"
        else
            echo "    Nothing to do for ${webkit_dir}"
        fi
    fi
}

delete_group_containers() {
    group_ids_glob="$1"

    # shellcheck disable=SC2046
    read -r -a group_ids <<< $(
        find "${HOME}/Library/Group Containers/" \
            -type d \
            -maxdepth 1 \
            -name "${group_ids_glob}" \
            -exec basename {} \;
    )
    for group_id in "${group_ids[@]}"; do
        echo "Deleting group data for ${group_id}"
        path="${HOME}/Library/Group Containers/${group_id}"
        # cfprefsd caches these preferences and writes them back after `rm`, so clear them through `defaults` first
        for plist in "${path}"/Library/Preferences/*.plist; do
            if [[ -f "${plist}" ]]; then
                defaults delete "${plist}" &>/dev/null
            fi
        done
        printf '%s' "    Deleting ${path} ... "
        rm -r "${path}" || { echo "❌"; exit 1; }
        echo "✅"
    done
}

delete_pixel_history() {
    group_ids_glob="$1"

    # shellcheck disable=SC2046
    read -r -a group_ids <<< $(
        find "${HOME}/Library/Group Containers/" \
            -type d \
            -maxdepth 1 \
            -name "${group_ids_glob}" \
            -exec basename {} \;
    )
    for group_id in "${group_ids[@]}"; do
        plist="${HOME}/Library/Group Containers/${group_id}/Library/Preferences/${group_id}.plist"
        [[ -f "${plist}" ]] || continue
        printf '%s' "Deleting fired pixel history in ${group_id} ... "
        # Without Full Disk Access, macOS blocks reading the file but PlistBuddy reports it as empty
        cat "${plist}" &>/dev/null || { echo "❌ give Terminal Full Disk Access"; exit 1; }
        entries=$(/usr/libexec/PlistBuddy -c Print "${plist}") || { echo "❌"; exit 1; }
        # Only PixelKit's keys: the rest of this group holds VPN settings.
        # Delete through `defaults`, since cfprefsd writes its cached copy back over direct file edits.
        while IFS= read -r key; do
            [[ -n "${key}" ]] || continue
            defaults delete "${plist}" "${key}" || { echo "❌"; exit 1; }
        done <<< "$(sed -n 's/^    \(com\.duckduckgo\.network-protection\.pixel\..*\) = [^=]*$/\1/p' <<< "${entries}")"
        echo "✅"
    done
}

bundle_id=
config_ids=
pixelkit_group_ids=

case "$1" in
    debug)
        bundle_id="com.duckduckgo.macos.browser.debug"
        config_ids="*com.duckduckgo.macos.browser.app-configuration.debug"
        pixelkit_group_ids="*com.duckduckgo.macos.browser.network-protection.system-extension.debug"
        netp_bundle_ids_glob="*com.duckduckgo.macos.browser.network-protection*debug"
        clear_webkit_dir=1
        ;;
    review)
        bundle_id="com.duckduckgo.macos.browser.review"
        config_ids="*com.duckduckgo.macos.browser.app-configuration.review"
        pixelkit_group_ids="*com.duckduckgo.macos.browser.network-protection.system-extension.review"
        netp_bundle_ids_glob="*com.duckduckgo.macos.browser.network-protection*review"
        clear_webkit_dir=1
        ;;
    alpha)
        bundle_id="com.duckduckgo.macos.browser.alpha"
        config_ids="*com.duckduckgo.macos.browser.app-configuration.alpha"
        pixelkit_group_ids="*com.duckduckgo.macos.browser.network-protection.system-extension.alpha"
        netp_bundle_ids_glob="*com.duckduckgo.macos.browser.network-protection*alpha"
        clear_webkit_dir=1
        ;;
    debug-appstore)
        bundle_id="com.duckduckgo.mobile.ios.debug"
        config_ids="*com.duckduckgo.mobile.ios.app-configuration.debug"
        pixelkit_group_ids="*com.duckduckgo.macos.browser.network-protection.debug"
        ;;
    review-appstore)
        bundle_id="com.duckduckgo.mobile.ios.review"
        config_ids="*com.duckduckgo.mobile.ios.app-configuration.review"
        pixelkit_group_ids="*com.duckduckgo.macos.browser.network-protection.review"
        ;;
    alpha-appstore)
        bundle_id="com.duckduckgo.mobile.ios.alpha"
        config_ids="*com.duckduckgo.mobile.ios.app-configuration.alpha"
        pixelkit_group_ids="*com.duckduckgo.macos.browser.network-protection.alpha"
        ;;
    *)
        echo "usage: clean-app debug|review|alpha|debug-appstore|review-appstore|alpha-appstore"
        exit 1
        ;;
esac

delete_data "${bundle_id}"

delete_group_containers "${config_ids}"
delete_pixel_history "${pixelkit_group_ids}"

if [[ -n "${netp_bundle_ids_glob}" ]]; then
    # shellcheck disable=SC2046
    read -r -a netp_bundle_ids <<< $(
        find "${HOME}/Library/Containers/" \
            -type d \
            -maxdepth 1 \
            -name "${netp_bundle_ids_glob}" \
            -exec basename {} \;
    )
    for netp_bundle_id in "${netp_bundle_ids[@]}"; do
        delete_data "${netp_bundle_id}"
    done
fi
