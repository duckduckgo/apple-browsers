#!/bin/bash

# Script to parse App Thinning Size Report and extract app sizes
# Usage: ./parse_app_size.sh "App Thinning Size Report.txt" [--iphone-variants]

# =============================================================================
# CONSTANTS AND REGEX PATTERNS
# =============================================================================
VARIANT_PATTERN="^Variant:.*DuckDuckGo(-Alpha)?\.ipa$"
APP_SIZE_PATTERN="^App size:"
COMPRESSED_SIZE_REGEX="^App size: \([0-9.]* [A-Z]*\) compressed.*"
UNCOMPRESSED_SIZE_REGEX="^.*compressed, \([0-9.]* [A-Z]*\) uncompressed.*"

# =============================================================================
# FUNCTION: Validate script inputs
# Returns: 0 if valid, exits with 1 if invalid
# Sets global variable: REPORT_FILE
# =============================================================================
validate_inputs() {
    if [ $# -eq 0 ] || [ $# -gt 2 ] || { [ $# -eq 2 ] && [ "$2" != --iphone-variants ]; }; then
        echo "Usage: $0 <path_to_app_thinning_size_report.txt> [--iphone-variants]"
        exit 1
    fi

    REPORT_FILE="$1"

    if [ ! -f "$REPORT_FILE" ]; then
        echo "Error: File '$REPORT_FILE' not found"
        exit 1
    fi

    return 0
}

# =============================================================================
# FUNCTION: Find the App size line for the universal variant
# Parses from bottom up to find the first (universal) variant encountered
# Returns: Outputs the App size line to stdout, returns 0 if found, 1 if not found
# =============================================================================
find_universal_app_size_line() {
    # Read file into array (from bottom up)
    local lines=()
    while IFS= read -r line; do
        lines=("$line" "${lines[@]}")
    done < "$REPORT_FILE"
    
    local target_app_size_line=""
    
    # Parse from bottom (which is now top of array)
    for line in "${lines[@]}"; do
        # If we find an App size line first, store it
        if [[ "$line" =~ $APP_SIZE_PATTERN ]]; then
            target_app_size_line="$line"
        fi
        
        # If we then find the universal variant, this App size line belongs to it
        if [[ "$line" =~ $VARIANT_PATTERN ]]; then
            echo "Found universal variant: $line" >&2
            if [ -n "$target_app_size_line" ]; then
                echo "$target_app_size_line"  # Output the line to stdout
                return 0
            fi
        fi
    done
    
    echo "Error: Universal variant App size line not found" >&2
    return 1
}

# Take device and OS pairs from the thinned variants that Xcode actually produced.
parse_iphone_variants() (
    set -o pipefail
    LC_ALL=C awk '
        function kilobytes(amount, unit) {
            if (amount !~ /^[0-9]+([.][0-9]+)?$/) return -1
            if (unit == "GB") return amount * 1000000
            if (unit == "MB") return amount * 1000
            if (unit == "KB") return amount + 0
            return -1
        }
        function round_kb(size, whole) {
            whole = int(size)
            return whole + (size - whole >= 0.5)
        }
        function finish_variant(    descriptor, fields) {
            if (!universal && !has_iphones) return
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
            universal = variant ~ /^DuckDuckGo(-(Alpha|Experimental))?\.ipa$/
            has_iphones = 0
            for (descriptor in iphones) delete iphones[descriptor]
            download = install = -1
            next
        }
        /^App size:/ && $5 == "compressed," && $8 == "uncompressed" {
            download = kilobytes($3, $4)
            install = kilobytes($6, $7)
        }
        variant ~ /\.ipa$/ && !universal {
            line = $0
            while (match(line, /\[device: iPhone[0-9]+,[0-9]+, os-version: [0-9]+([.][0-9]+)*\]/)) {
                descriptor = substr(line, RSTART, RLENGTH)
                line = substr(line, RSTART + RLENGTH)
                sub(/^\[device: /, "", descriptor)
                sub(/\]$/, "", descriptor)
                iphones[descriptor] = 1
                has_iphones = 1
            }
        }
        END { if (!failed) finish_variant() }
    ' "$REPORT_FILE" | jq -Rsc '
        def sizes: {downloadKB: (.[2] | tonumber), installKB: (.[3] | tonumber)};
        split("\n") | map(select(length > 0) | split("\t")) as $rows |
        ($rows | map(select(.[0] == "Universal") | sizes)) as $universal |
        ($rows | map(select(.[0] != "Universal") | sizes + {model: .[0], osVersion: .[1]}) |
            group_by(.model, .osVersion) | map(unique_by(.downloadKB, .installKB))) as $iphones |
        if ($universal | length) != 1 then error("Expected one universal app variant")
        elif ($iphones | length) == 0 then error("No thinned iPhone variants found")
        elif any($iphones[]; length != 1) then error("Conflicting sizes for an iPhone model and iOS version")
        else {universal: $universal[0], iphones: ($iphones | map(.[0]) |
            sort_by((.model[6:] | split(",") | map(tonumber)), (.osVersion | split(".") | map(tonumber))))}
        end
    '
)

# =============================================================================
# FUNCTION: Parse app size values from a given App size line
# Input: App size line as parameter
# Returns: 0 if successfully parsed, 1 if parsing failed
# Outputs: Sets DOWNLOAD_SIZE and INSTALLATION_SIZE variables
# =============================================================================
parse_app_size_from_line() {
    local app_size_line="$1"
    
    echo "Parsing app size line: $app_size_line"
    
    # Extract compressed size (download size) with unit
    DOWNLOAD_SIZE=$(echo "$app_size_line" | sed -n "s/$COMPRESSED_SIZE_REGEX/\1/p")
    
    # Extract uncompressed size (installation size) with unit
    INSTALLATION_SIZE=$(echo "$app_size_line" | sed -n "s/$UNCOMPRESSED_SIZE_REGEX/\1/p")
    
    if [ -n "$DOWNLOAD_SIZE" ] && [ -n "$INSTALLATION_SIZE" ]; then
        # Remove spaces from sizes to avoid URL encoding issues (space becomes +)
        DOWNLOAD_SIZE=${DOWNLOAD_SIZE/ /}
        INSTALLATION_SIZE=${INSTALLATION_SIZE/ /}
        
        echo ""
        echo "Results:"
        echo "--------"
        echo "Download size (compressed): $DOWNLOAD_SIZE"
        echo "Installation size (uncompressed): $INSTALLATION_SIZE"
        
        return 0
    else
        echo "Error: Could not extract size values from line: $app_size_line"
        return 1
    fi
}

# =============================================================================
# FUNCTION: Save values to GitHub Actions output
# =============================================================================
save_to_github_output() {
    if [ -n "$GITHUB_OUTPUT" ]; then
        printf '%s\n' "$1" >> "$GITHUB_OUTPUT" || return 1
        echo "Values saved to GitHub Actions output"
    else
        echo "Note: GITHUB_OUTPUT not set (not running in GitHub Actions)"
    fi
}

# =============================================================================
# MAIN EXECUTION
# =============================================================================

validate_inputs "$@"
if [ "${2:-}" = --iphone-variants ]; then
    parse_iphone_variants
    exit $?
fi

echo "Parsing App Thinning Size Report: $REPORT_FILE"
echo "============================================="
echo "Searching for universal variant App size line..."
APP_SIZE_LINE=$(find_universal_app_size_line) || exit 1
parse_app_size_from_line "$APP_SIZE_LINE" || exit 1
output=$(printf 'download_size=%s\ninstallation_size=%s' "$DOWNLOAD_SIZE" "$INSTALLATION_SIZE")
save_to_github_output "$output" || exit 1

echo ""
echo "Parsing completed successfully!"
