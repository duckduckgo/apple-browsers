#!/bin/bash

# Script to parse App Thinning Size Report and extract app sizes
# Usage: ./parse_app_size.sh "App Thinning Size Report.txt" [iPhone-model]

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
    if [ $# -eq 0 ] || [ $# -gt 2 ]; then
        echo "Usage: $0 <path_to_app_thinning_size_report.txt> [iPhone-model]"
        exit 1
    fi

    REPORT_FILE="$1"
    DEVICE_MODEL="${2:-}"

    if [ $# -eq 2 ] && [[ ! "$DEVICE_MODEL" =~ ^iPhone[0-9]+,[0-9]+$ ]]; then
        echo "Error: Expected an iPhone model identifier such as iPhone16,1" >&2
        exit 1
    fi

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

# Find the size from a single thinned variant that supports the requested model.
find_device_app_size_line() {
    awk -v model="$1" '
        BEGIN {
            descriptor = "\\[device: " model ", os-version: [0-9]+([.][0-9]+)*\\]"
        }
        function finish_variant() {
            # The universal variants can also list matching device descriptors.
            if (supports_model && variant !~ /^DuckDuckGo(-(Alpha|Experimental))?\.ipa$/) {
                matches++
                selected_size = app_size
            }
        }
        /^App Thinning Size Report/ && report_title == "" { report_title = $0 }
        /^Variant:/ {
            finish_variant()
            variant = $0
            sub(/^Variant:[[:space:]]*/, "", variant)
            sub(/[[:space:]]*$/, "", variant)
            if (first_variant == "") first_variant = variant
            supports_model = 0
            app_size = ""
            next
        }
        variant ~ /\.ipa$/ && $0 ~ descriptor { supports_model = 1 }
        /^App size:/ { app_size = $0 }
        END {
            finish_variant()
            if (matches == 0) {
                print "Error: No thinned variant found for " model > "/dev/stderr"
                if (report_title != "") print report_title > "/dev/stderr"
                if (first_variant != "") print "First variant in report: " first_variant > "/dev/stderr"
                exit 1
            }
            if (matches > 1) {
                print "Error: Multiple thinned variants found for " model > "/dev/stderr"
                exit 1
            }
            if (selected_size == "") {
                print "Error: App size line missing for " model > "/dev/stderr"
                exit 1
            }
            print selected_size
        }
    ' "$REPORT_FILE"
}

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

# Convert Xcode's decimal sizes to whole kilobytes for device build comparisons.
normalize_device_sizes() {
    if ! LC_ALL=C awk -v download="$DOWNLOAD_SIZE" -v installation="$INSTALLATION_SIZE" '
        function kilobytes(size) {
            if (size !~ /^[0-9]+([.][0-9]+)?(KB|MB|GB)$/) return -1
            if (size ~ /GB$/) return size * 1000000
            if (size ~ /MB$/) return size * 1000
            return size + 0
        }
        function round_kb(size, whole) {
            whole = int(size)
            return whole + (size - whole >= 0.5)
        }
        BEGIN {
            download_kb = kilobytes(download)
            installation_kb = kilobytes(installation)
            if (download_kb < 0.5 || installation_kb < download_kb || installation_kb > 9007199254740991) exit 1
            printf "download_kb=%.0f\ninstallation_kb=%.0f\n", round_kb(download_kb), round_kb(installation_kb)
        }
    '; then
        echo "Error: Expected valid positive sizes in KB, MB or GB, with installation size at least the download size" >&2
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

# Step 1: Validate inputs
validate_inputs "$@"

# Step 2: Find the selected variant App size line
echo "Parsing App Thinning Size Report: $REPORT_FILE"
echo "============================================="
if [ -n "$DEVICE_MODEL" ]; then
    echo "Searching for a thinned variant for $DEVICE_MODEL..."
    APP_SIZE_LINE=$(find_device_app_size_line "$DEVICE_MODEL") || exit 1
else
    echo "Searching for universal variant App size line..."
    APP_SIZE_LINE=$(find_universal_app_size_line) || exit 1
fi

# Step 3: Parse the app size values from that line
if ! parse_app_size_from_line "$APP_SIZE_LINE"; then
    exit 1
fi

# Step 4: Save to GitHub Actions output
if [ -n "$DEVICE_MODEL" ]; then
    output=$(normalize_device_sizes) || exit 1
else
    output=$(printf 'download_size=%s\ninstallation_size=%s' "$DOWNLOAD_SIZE" "$INSTALLATION_SIZE")
fi
save_to_github_output "$output" || exit 1

echo ""
echo "Parsing completed successfully!"
