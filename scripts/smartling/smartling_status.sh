#!/bin/bash
set -uo pipefail
python3 ./scripts/smartling/catalog_test_report.py "$1" \
	"pau/smartling-xcstrings-catalog-test/en.xcstrings" \
	"release/macos/1.221.0/current/en.xliff"
echo "status=done" > status_message.txt
