#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || ( $# -eq 2 && ! "$2" =~ ^iPhone[0-9]+,[0-9]+$ ) ]]; then
    echo "Usage: $0 <App Thinning Size Report.txt> [iPhone-model]" >&2
    exit 1
fi
report_file=$1
device_model=${2:-}
if [[ ! -f "$report_file" ]]; then
    echo "Error: File '$report_file' not found" >&2
    exit 1
fi

read_variants() {
    LC_ALL=C awk -v model="$device_model" '
        BEGIN {
            model_descriptor = "\\[device: " model ", os-version: [0-9]+([.][0-9]+)*\\]"
        }
        function kilobytes(amount, unit) {
            if (unit == "GB") return amount * 1000000
            if (unit == "MB") return amount * 1000
            if (unit == "KB") return amount + 0
            return -1
        }
        function round_kb(size, whole) {
            whole = int(size)
            return whole + (size - whole >= 0.5)
        }
        function finish_variant(    download, install, descriptor, fields) {
            if (!universal && !has_iphones) return
            if (model == "") {
                if (download_amount != "" && install_amount != "") {
                    legacy_download = download_amount download_unit
                    legacy_install = install_amount install_unit
                    legacy_variant = variant
                }
                return
            }
            download = kilobytes(download_amount, download_unit)
            install = kilobytes(install_amount, install_unit)
            if (download < 0.5 || install < download || install > 9007199254740991) {
                print "Error: Invalid App size line for " variant > "/dev/stderr"
                failed = 1
                exit 1
            }
            if (universal) {
                printf "Universal\t-\t%.0f\t%.0f\n", round_kb(download), round_kb(install)
                return
            }
            for (descriptor in iphones) {
                split(descriptor, fields, ", os-version: ")
                printf "%s\t%s\t%.0f\t%.0f\n", fields[1], fields[2], round_kb(download), round_kb(install)
            }
        }
        /^Variant:/ {
            finish_variant()
            variant = $0
            sub(/^Variant:[[:space:]]*/, "", variant)
            sub(/[[:space:]]*$/, "", variant)
            universal = model != "" ? variant ~ /^DuckDuckGo(-(Alpha|Experimental))?\.ipa$/ : variant ~ /DuckDuckGo(-Alpha)?\.ipa$/
            has_iphones = 0
            for (descriptor in iphones) delete iphones[descriptor]
            download_amount = download_unit = install_amount = install_unit = ""
            next
        }
        /^App size:/ && $5 == "compressed," && $8 == "uncompressed" {
            if ($3 ~ /^[0-9]+([.][0-9]+)?$/ && $6 ~ /^[0-9]+([.][0-9]+)?$/ && $4 ~ /^[A-Z]+$/ && $7 ~ /^[A-Z]+$/) {
                download_amount = $3
                download_unit = $4
                install_amount = $6
                install_unit = $7
            }
        }
        model != "" && variant ~ /\.ipa$/ && !universal {
            line = $0
            while (match(line, model_descriptor)) {
                descriptor = substr(line, RSTART, RLENGTH)
                line = substr(line, RSTART + RLENGTH)
                sub(/^\[device: /, "", descriptor)
                sub(/\]$/, "", descriptor)
                iphones[descriptor] = 1
                has_iphones = 1
            }
        }
        END {
            if (failed) exit 1
            finish_variant()
            if (model == "") {
                if (legacy_download == "") {
                    print "Error: Universal variant App size line not found" > "/dev/stderr"
                    exit 1
                }
                print "Found universal variant: " legacy_variant > "/dev/stderr"
                printf "download_size=%s\ninstallation_size=%s\n", legacy_download, legacy_install
            }
        }
    ' "$report_file"
}

if [[ -n "$device_model" ]]; then
    read_variants | jq -Rsc --arg model "$device_model" '
        def sizes: {downloadKB: (.[2] | tonumber), installKB: (.[3] | tonumber)};
        split("\n") | map(select(length > 0) | split("\t")) as $rows |
        ($rows | map(select(.[0] == "Universal") | sizes)) as $universal |
        ($rows | map(select(.[0] != "Universal") | sizes + {model: .[0], osVersion: .[1]}) |
            group_by(.model, .osVersion) | map(unique_by(.downloadKB, .installKB))) as $iphones |
        if ($universal | length) != 1 then error("Expected one universal app variant")
        elif ($iphones | length) == 0 then error("No thinned variants found for \($model)")
        elif any($iphones[]; length != 1) then error("Conflicting sizes for an iPhone model and iOS version")
        else {universal: $universal[0], iphones: ($iphones | map(.[0]) |
            sort_by(.osVersion | split(".") | map(tonumber)))}
        end
    '
else
    sizes=$(read_variants)
    printf '%s\n' "$sizes"
    if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
        printf '%s\n' "$sizes" >> "$GITHUB_OUTPUT"
    fi
fi
