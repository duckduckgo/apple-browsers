#!/bin/bash

# Function to display help information
show_help() {
    echo
    echo "---HELP---"
    echo "Usage: $(basename "$0") [OPTIONS]"
    echo
    echo "Options:"
    echo "  -n, --name NAME    Specify the name for the exported String Catalog"
    echo
    echo "This script exports the English strings of every macOS String Catalog,"
    echo "including the shared packages, into one String Catalog for Smartling."
    echo "--- ---"
    echo
    exit 0
}

# Parse command-line options
while [ $# -gt 0 ]; do
    key="$1"
    case $key in
        -h|--help)
            show_help
            ;;
        -n|--name)
            new_name="$2"
            shift # past argument
            shift # past value
            ;;
        *)
            echo "Unknown option: $1"
            show_help
            ;;
    esac
done

script_dir=$(dirname "$(readlink -f "$0")")
export_file="${script_dir}/assets/loc/${new_name:-en}.xcstrings"

python3 "${script_dir}/../../scripts/smartling/string_catalogs.py" export --platform macOS --out "$export_file" || exit 1
