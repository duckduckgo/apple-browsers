#!/usr/bin/env bash
# Runs the coding agent: copies dstack's config from config/, fills in the allow and deny lists from
# config/permissions.json, runs Claude through the dstack plugin with the prompt, then writes transcript.md and
# summary.md to evidence. Claude's own output goes to evidence, never the log, since this repo's logs are public
#
# Usage: run_agent.sh   (from the checkout)
# Env: RUNNER_TEMP, GITHUB_WORKSPACE, GITHUB_ENV, DSTACK_DIR, GH_TOKEN_DIR, IDENTITY_DIR, AZURE_TOKEN_DIR and the other
# AZURE_* settings for dstack's evidence upload, AGENT_GIT_NAME, AGENT_GIT_EMAIL, MAX_TURNS, MAX_BUDGET_USD, and DEST for xc
# Writes BASE_SHA, RUN_STARTED and rc to GITHUB_ENV, bg_stopped to GITHUB_OUTPUT, and the lists to evidence for the
# tool report

set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
ev=$RUNNER_TEMP/evidence A=$DSTACK_DIR W=$RUNNER_TEMP/worktrees X=$RUNNER_TEMP/scratch
mkdir -p "$ev" "$RUNNER_TEMP/bin" "$W" "$X" "$HOME/.dstack"
ln -sf "$here/xc.sh" "$RUNNER_TEMP/bin/xc"
# The agent's config files are in config/: dstack.json sets dstack's models (Claude only, since the worker has no Codex),
# and permissions.json has the allow and deny lists, with placeholders permissions.py fills in
cp "$here/config/dstack.json" "$HOME/.dstack/config.json"
allow=$(CHECKOUT=$PWD WORKTREES=$W SCRATCH=$X python3 -I "$here/permissions.py" allow)
deny=$(CHECKOUT=$PWD WORKTREES=$W SCRATCH=$X python3 -I "$here/permissions.py" deny)

echo "BASE_SHA=$(git rev-parse HEAD)" >> "$GITHUB_ENV"
echo "RUN_STARTED=$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$GITHUB_ENV"
# For the tool report, which explains denials against these lists
printf '%s' "$allow" > "$ev/allowed-tools.txt"
printf '%s' "$deny" > "$ev/denied-tools.txt"

name=${AGENT_GIT_NAME:-Apple Agent} email=${AGENT_GIT_EMAIL:-agent@localhost}
rc=0
env -u ACTIONS_ID_TOKEN_REQUEST_URL -u ACTIONS_ID_TOKEN_REQUEST_TOKEN -u SSH_AUTH_SOCK \
  PATH="$GH_TOKEN_DIR/bin:$RUNNER_TEMP/bin:$PATH" PACKAGES="$RUNNER_TEMP/packages" VERIFY_IOS_PACKAGES="$RUNNER_TEMP/packages" \
  XC_DERIVED="$RUNNER_TEMP/derived" XC_LOGS="$RUNNER_TEMP/xc-logs" XC_CHECKOUT="$PWD" XC_WORKTREES="$W" \
  BASH_DEFAULT_TIMEOUT_MS=2700000 BASH_MAX_TIMEOUT_MS=2700000 CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=2700000 \
  GIT_AUTHOR_NAME="$name" GIT_AUTHOR_EMAIL="$email" GIT_COMMITTER_NAME="$name" GIT_COMMITTER_EMAIL="$email" \
  GIT_TERMINAL_PROMPT=0 \
  claude -p "$(cat "$RUNNER_TEMP/prompt.md")" --plugin-dir "$A" \
    --add-dir "$W" "$X" "$HOME/.dstack" \
    --permission-mode dontAsk \
    --allowedTools "$allow" \
    --disallowedTools "$deny" \
    --model opus --max-turns "${MAX_TURNS:-250}" --max-budget-usd "${MAX_BUDGET_USD:-50}" --output-format json \
    > "$ev/result.json" 2> "$ev/claude.err" || rc=$?

# The full session as Markdown, so reviewers can see how the agent worked and tune dstack or the prompt
python3 -I "$here/transcript_md.py" "$ev/result.json" "$HOME/.claude/projects" "$ev" || true
python3 -I "$here/summary_md.py" "$ev/result.json" "$ev" "$rc" || true
echo "rc=$rc" >> "$GITHUB_ENV"
# claude -p waits CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS after the agent's last turn for background subagents, then
# stops them and exits, so the agent may not have finished. The status comment says so. Only the fact goes to the
# log, never claude.err itself
if grep -q "Background tasks still running" "$ev/claude.err" 2> /dev/null; then
  echo "bg_stopped=true" >> "$GITHUB_OUTPUT"
  echo "::warning::The worker stopped a background subagent the agent was still waiting for"
fi
