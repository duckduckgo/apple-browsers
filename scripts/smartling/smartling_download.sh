#!/bin/bash
set -euo pipefail

# Test-only: keeps Smartling's raw files and the import result on this throwaway branch.
JOB_ID="$1"
PLATFORM="$2"
ALLOW_UNFINISHED="${3:-false}"
OUT="smartling-test/$JOB_ID"
mkdir -p "$OUT/raw"
ALLOW_FLAG=""
[ "$ALLOW_UNFINISHED" = "true" ] && ALLOW_FLAG="--allow-unfinished"
./scripts/smartling/loc_tool.sh download --job-id "$JOB_ID" --out-dir "$OUT/raw" $ALLOW_FLAG
./scripts/smartling/smartling_import.sh "$OUT/raw" "$PLATFORM" > "$OUT/import.log" 2>&1 || echo "import failed" >> "$OUT/import.log"
git restore --staged --worktree -- . ':(exclude)**/*.xcstrings' ':(exclude)smartling-test/**'
git config user.name "Dax the Duck"
git config user.email "dax@duckduckgo.com"
git add -A -- smartling-test ':(glob)**/*.xcstrings'
git commit -m "Smartling catalog test: raw download and import of job $JOB_ID"
git push origin HEAD
echo "download_result=success" >> "${GITHUB_OUTPUT:-/dev/null}"
./scripts/smartling/smartling_messages.sh download download_message.txt "$PLATFORM" "$JOB_ID" "$SMARTLING_PROJECT_ID" success || true
