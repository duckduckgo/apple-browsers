#!/bin/bash
set -euo pipefail

# Smartling Upload Script
# Uploads translation files to a Smartling job
# Supports both iOS and macOS platforms

PLATFORM="$1"
JOB_NAME="${2:-}"

if [ -z "$PLATFORM" ]; then
	echo "Error: Platform is required"
	echo "Usage: $0 <platform> [job-name]"
	echo "  platform: iOS or macOS"
	exit 1
fi

if [ -z "$JOB_NAME" ]; then
	# If no job name provided, use current git branch
	JOB_NAME="$(git rev-parse --abbrev-ref HEAD)"
fi

# Always append date suffix to prevent naming conflicts
DATE_SUFFIX="$(date +%Y-%m-%d)"
JOB_NAME="${JOB_NAME}-${DATE_SUFFIX}"

echo "Uploading translations for platform: $PLATFORM"
echo "Job name: $JOB_NAME"

if [ "$PLATFORM" = "iOS" ]; then
	# Upload iOS files (XLIFF and stringsdict)
	echo "Uploading iOS files..."
	output=$(./scripts/smartling/loc_tool.sh upload \
			--job-name "$JOB_NAME" \
			--files ./iOS/scripts/assets/loc/en.xcloc/Localized\ Contents/en.xliff \
				./iOS/DuckDuckGo/UserInterfaceResources/en.lproj/Localizable.stringsdict 2>&1) || upload_failed=1
elif [ "$PLATFORM" = "macOS" ]; then
	# Upload macOS files (one String Catalog per catalog)
	echo "Uploading macOS files..."
	output=$(./scripts/smartling/loc_tool.sh upload \
			--job-name "$JOB_NAME" \
			--files ./macOS/scripts/assets/loc/catalogs/*.xcstrings 2>&1) || upload_failed=1
else
	echo "Error: Unknown platform '$PLATFORM'. Must be 'iOS' or 'macOS'"
	exit 1
fi

echo "$output"

# Generate the message based on success/failure and set step outputs
if [ "${upload_failed:-0}" = "0" ] && echo "$output" | grep -q "JOB_ID="; then
	# Extract job ID and generate success message
	job_id=$(echo "$output" | grep -o 'JOB_ID=[^[:space:]]*' | cut -d= -f2)
	echo "JOB_ID=$job_id"  # Still output for any other consumers

	# Step outputs for GitHub Actions
	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		echo "upload_success=true" >> "$GITHUB_OUTPUT"
		echo "job_id=$job_id" >> "$GITHUB_OUTPUT"
	fi

	./scripts/smartling/smartling_messages.sh upload upload_message.txt "$PLATFORM" "$job_id" "$SMARTLING_PROJECT_ID" success
	echo "✅ Upload complete"
else
	# Step outputs for GitHub Actions (failure)
	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		echo "upload_success=false" >> "$GITHUB_OUTPUT"
		echo "job_id=" >> "$GITHUB_OUTPUT"
	fi

	# Generate error message
	./scripts/smartling/smartling_messages.sh upload upload_message.txt "$PLATFORM" "" "$SMARTLING_PROJECT_ID" failed
	echo "❌ Upload failed"
fi

# Always succeed the step; downstream logic branches on outputs
exit 0