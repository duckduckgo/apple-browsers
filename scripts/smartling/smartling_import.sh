#!/bin/bash
set -euo pipefail

DOWNLOAD_DIR="${1:-}"
PLATFORM="${2:-}"

if [ -z "$DOWNLOAD_DIR" ] || [ -z "$PLATFORM" ]; then
	echo "Usage: $0 <download-dir> <iOS|macOS> [--require-complete]"
	exit 1
fi

IMPORT_DIR="$(mktemp -d)/smartling_import"
mkdir -p "$IMPORT_DIR"

# Reorganize files into locale folders as expected by string_catalogs.py import
# Files are downloaded as: name_locale.extension
# Need to reorganize as: locale/name.extension

echo "Reorganizing downloaded files into locale folders..."

for file in "$DOWNLOAD_DIR"/*; do
	if [ -f "$file" ]; then
		filename=$(basename "$file")

		# Extract locale from filename (format: name_locale.extension)
		if [[ "$filename" =~ ^(.+)_([a-z]{2}(-[A-Z]{2})?)\.(.+)$ ]]; then
			base_name="${BASH_REMATCH[1]}"
			locale="${BASH_REMATCH[2]}"
			extension="${BASH_REMATCH[4]}"

			# Create locale directory
			mkdir -p "$IMPORT_DIR/$locale"

			# Copy file with original name (without locale suffix)
			cp "$file" "$IMPORT_DIR/$locale/${base_name}.${extension}"
			echo "  Moved $filename -> $locale/${base_name}.${extension}"
		fi
	fi
done

if compgen -G "$IMPORT_DIR/*/*.xliff" >/dev/null || compgen -G "$IMPORT_DIR/*/*.stringsdict" >/dev/null; then
	echo "::error::This Smartling job returned XLIFF or stringsdict files. $PLATFORM now sends String Catalogs, so jobs submitted before that change can't be imported. Submit the strings again and import the new job."
	rm -rf "$IMPORT_DIR"
	exit 1
fi

echo "Importing String Catalogs..."
status=0
python3 ./scripts/smartling/string_catalogs.py import "$IMPORT_DIR" "${@:3}" || status=$?

rm -rf "$IMPORT_DIR"
exit "$status"
