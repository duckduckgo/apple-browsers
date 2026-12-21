#!/bin/bash

# Function to display help information
show_help() {
    echo
    echo "---HELP---"
    echo "Usage: $(basename "$0") [OPTIONS]"
    echo
    echo "Options:"
    echo "  --complete  Fail instead of leaving out a catalog that is out of date with its storyboard"
    echo
    echo "This script exports the English strings of every macOS String Catalog,"
    echo "including the shared packages, into assets/loc/catalogs for Smartling."
    echo "--- ---"
    echo
    exit 0
}

export_args=()
while [ $# -gt 0 ]; do
    key="$1"
    case $key in
        -h|--help)
            show_help
            ;;
        --complete)
            export_args+=(--complete)
            shift
            ;;
        *)
            echo "Unknown option: $1"
            show_help
            ;;
    esac
done

script_dir=$(dirname "$(readlink -f "$0")")
python3 "${script_dir}/../../scripts/smartling/string_catalogs.py" export --platform macOS --out-dir "${script_dir}/assets/loc/catalogs" "${export_args[@]}" || exit 1
