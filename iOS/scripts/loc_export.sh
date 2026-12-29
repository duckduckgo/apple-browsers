#!/bin/sh

# Exports the English strings of every iOS String Catalog, including the shared packages,
# into assets/loc/catalogs for Smartling. Pass --complete to fail instead of leaving out a catalog
# that is out of date with its storyboard.

script_dir=$(dirname "$(readlink -f "$0")")

python3 "${script_dir}/../../scripts/smartling/string_catalogs.py" export --platform iOS --out-dir "${script_dir}/assets/loc/catalogs" "$@" || exit 1
