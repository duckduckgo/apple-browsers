#!/bin/bash
set -euo pipefail

usage() {
	echo "Usage: $0 <iOS|macOS> --release-branch <release/ios/x.y.z|release/macos/x.y.z|other branch> [--version x.y.z] [--dry-run] [--reimport]" >&2
	echo "A branch outside release/<platform>/ needs --version." >&2
	exit 1
}

PLATFORM="${1:-}"
shift || true

RELEASE_BRANCH=""
VERSION=""
DRY_RUN="false"
REIMPORT="false"

while [ $# -gt 0 ]; do
	case "$1" in
		--release-branch) RELEASE_BRANCH="${2:-}"; shift 2 ;;
		--version) VERSION="${2:-}"; shift 2 ;;
		--dry-run) DRY_RUN="true"; shift ;;
		--reimport) REIMPORT="true"; shift ;;
		*) usage ;;
	esac
done

# A platform exports either fixed files or one String Catalog per catalog into EXPORT_DIR.
EXPORT_DIR=""
case "$PLATFORM" in
	iOS)
		PLATFORM_SLUG="ios"
		EXPORT_FILES=(
			"./iOS/scripts/assets/loc/en.xcloc/Localized Contents/en.xliff"
			"./iOS/DuckDuckGo/UserInterfaceResources/en.lproj/Localizable.stringsdict"
		)
		;;
	macOS)
		PLATFORM_SLUG="macos"
		EXPORT_DIR="./macOS/scripts/assets/loc/catalogs"
		EXPORT_FILES=()
		;;
	*)
		usage
		;;
esac

if [[ "$RELEASE_BRANCH" =~ ^release/([^/]+)/([^/]+)$ ]]; then
	if [ "${BASH_REMATCH[1]}" != "$PLATFORM_SLUG" ]; then
		echo "Branch '$RELEASE_BRANCH' is a release branch for '${BASH_REMATCH[1]}', not '$PLATFORM_SLUG'." >&2
		exit 1
	fi
	if [ -n "$VERSION" ] && [ "$VERSION" != "${BASH_REMATCH[2]}" ]; then
		echo "Version '$VERSION' doesn't match release branch '$RELEASE_BRANCH'." >&2
		exit 1
	fi
	VERSION="${BASH_REMATCH[2]}"
elif [ -z "$RELEASE_BRANCH" ] || [ -z "$VERSION" ]; then
	usage
fi

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
	echo "Can't resolve a release version from version '$VERSION' and branch '$RELEASE_BRANCH'." >&2
	exit 1
fi

JOB_NAME="Release $PLATFORM $VERSION"
IMPORT_BRANCH="smartling/release-$PLATFORM_SLUG-$VERSION"
REFRESH_PREFIX="$RELEASE_BRANCH/current"
FILE_URIS=()

set_file_uris() {
	FILE_URIS=()
	for export_file in "${EXPORT_FILES[@]}"; do
		FILE_URIS+=("$REFRESH_PREFIX/$(basename "$export_file")")
	done
}

OUTCOME=""
REASON=""
JOB_ID=""
JOB_URL=""
JOB_STATUS=""
TOTAL_STRINGS=""
STRINGS_LEFT=""
INCOMPLETE_LOCALES=""
STRINGS_AWAITING_AUTHORIZATION=""
JOBS_AWAITING_AUTHORIZATION=""
JOBS_IN_PROGRESS=""
PR_URL=""

finish() {
	trap - ERR
	OUTCOME="$1"
	REASON="${2:-$REASON}"
	REASON="$(printf '%s' "$REASON" | tr '\r\n' '  ' | cut -c 1-300)"

	echo "OUTCOME=$OUTCOME"
	[ -z "$REASON" ] || echo "REASON=$REASON"

	if [ -n "${GITHUB_OUTPUT:-}" ]; then
		{
			echo "outcome=$OUTCOME"
			echo "version=$VERSION"
			echo "job_name=$JOB_NAME"
			echo "job_id=$JOB_ID"
			echo "job_url=$JOB_URL"
			echo "job_status=$JOB_STATUS"
			echo "total_strings=$TOTAL_STRINGS"
			echo "strings_left=$STRINGS_LEFT"
			echo "incomplete_locales=$INCOMPLETE_LOCALES"
			echo "strings_awaiting_authorization=$STRINGS_AWAITING_AUTHORIZATION"
			echo "jobs_awaiting_authorization<<JOBS_AWAITING_AUTHORIZATION_EOF"
			echo "$JOBS_AWAITING_AUTHORIZATION"
			echo "JOBS_AWAITING_AUTHORIZATION_EOF"
			echo "jobs_in_progress<<JOBS_IN_PROGRESS_EOF"
			echo "$JOBS_IN_PROGRESS"
			echo "JOBS_IN_PROGRESS_EOF"
			echo "pr_url=$PR_URL"
			echo "reason=$REASON"
		} >> "$GITHUB_OUTPUT"
	fi

	if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
		{
			echo "## $PLATFORM release translations: $VERSION"
			echo
			echo "- Outcome: \`$OUTCOME\`"
			echo "- Release branch: \`$RELEASE_BRANCH\`"
			echo "- Job: \`$JOB_NAME\` (\`${JOB_STATUS:-not found}\`)"
			[ -z "$STRINGS_LEFT" ] || echo "- String translations left: \`$STRINGS_LEFT\` of \`$TOTAL_STRINGS\`"
			[ -z "$INCOMPLETE_LOCALES" ] || echo "- Incomplete locales: \`$INCOMPLETE_LOCALES\`"
			[ -z "$STRINGS_AWAITING_AUTHORIZATION" ] || [ "$STRINGS_AWAITING_AUTHORIZATION" = "0" ] || echo "- String translations not authorized (in a job awaiting authorization or in no job): \`$STRINGS_AWAITING_AUTHORIZATION\`"
			[ -z "$JOBS_IN_PROGRESS" ] || printf -- "- Jobs in progress with the release's strings:\n  %s\n" "${JOBS_IN_PROGRESS//$'\n'/$'\n'  }"
			[ -z "$JOBS_AWAITING_AUTHORIZATION" ] || printf -- '- Jobs awaiting authorization:\n  %s\n' "${JOBS_AWAITING_AUTHORIZATION//$'\n'/$'\n'  }"
			[ -z "$PR_URL" ] || echo "- Pull request: $PR_URL"
			[ -z "$REASON" ] || echo "- Reason: $REASON"
		} >> "$GITHUB_STEP_SUMMARY"
	fi

	case "$OUTCOME" in
		error|status_error) exit 1 ;;
		*) exit 0 ;;
	esac
}

trap 'finish error "Failed at line $LINENO: $BASH_COMMAND"' ERR

echo "Release branch: $RELEASE_BRANCH"

OPEN_PR_URL=""
if [ "$REIMPORT" = "true" ]; then
	OPEN_PR_URL="$(gh pr list --head "$IMPORT_BRANCH" --state open --limit 1 --json url --jq '.[].url')"
else
	existing_pr="$(gh pr list --head "$IMPORT_BRANCH" --state all --limit 1 --json state,url --jq '.[] | "\(.state) \(.url)"')"
	if [ -n "$existing_pr" ]; then
		PR_URL="${existing_pr#* }"
		[ "${existing_pr%% *}" != "MERGED" ] || finish pr_merged "The translations pull request for $VERSION is merged, so the release branch has the translations"
		finish skipped_existing_pr "A translations pull request for $VERSION already exists (${existing_pr% *})"
	fi
fi

if [ -n "$(git status --porcelain)" ]; then
	finish error "The working tree has uncommitted changes"
fi

for export_file in ${EXPORT_FILES[@]+"${EXPORT_FILES[@]}"}; do
	git ls-files --error-unmatch -- "$export_file" > /dev/null 2>&1 || rm -f "$export_file"
done

echo "Exporting the release branch's strings..."
"./$PLATFORM/scripts/loc_export.sh" | xcbeautify
git restore --staged --worktree -- .

if [ -n "$EXPORT_DIR" ]; then
	shopt -s nullglob
	EXPORT_FILES=("$EXPORT_DIR"/*.xcstrings)
	shopt -u nullglob
	[ ${#EXPORT_FILES[@]} -gt 0 ] || finish error "The export did not produce any catalog in $EXPORT_DIR"
fi

for export_file in "${EXPORT_FILES[@]}"; do
	[ -f "$export_file" ] || finish error "The export did not produce $export_file"
done

set_file_uris
echo "Smartling files: ${FILE_URIS[*]}"

if ! ./scripts/smartling/loc_tool.sh refresh-files --file-uri-prefix "$REFRESH_PREFIX" --files "${EXPORT_FILES[@]}"; then
	finish status_error "Could not refresh the release files in Smartling"
fi

RESULT_FILE="${RUNNER_TEMP:-/tmp}/smartling-release-status-${PLATFORM}.json"
./scripts/smartling/loc_tool.sh release-status \
	--job-name "$JOB_NAME" \
	--file-uris "${FILE_URIS[@]}" \
	--result-file "$RESULT_FILE"

status_outcome="$(jq -r '.outcome' "$RESULT_FILE")"
JOB_ID="$(jq -r '.job_id' "$RESULT_FILE")"
JOB_URL="$(jq -r '.job_url // empty' "$RESULT_FILE")"
JOB_STATUS="$(jq -r '.job_status' "$RESULT_FILE")"
TOTAL_STRINGS="$(jq -r '.total_strings // empty' "$RESULT_FILE")"
STRINGS_LEFT="$(jq -r '.strings_left // empty' "$RESULT_FILE")"
INCOMPLETE_LOCALES="$(jq -r '.incomplete_locales | join(", ")' "$RESULT_FILE")"
STRINGS_AWAITING_AUTHORIZATION="$(jq -r '.strings_awaiting_authorization // empty' "$RESULT_FILE")"
JOB_LINKS='map("- [\(.name)](\(.url))" + (if .created != "" then " (created \(.created))" else "" end)) | join("\n")'
JOBS_AWAITING_AUTHORIZATION="$(jq -r "(.jobs_awaiting_authorization // []) | $JOB_LINKS" "$RESULT_FILE")"
JOBS_IN_PROGRESS="$(jq -r "(.jobs_in_progress // []) | $JOB_LINKS" "$RESULT_FILE")"
REASON="$(jq -r '.reason' "$RESULT_FILE")"

case "$status_outcome" in
	ready) ;;
	not_ready) finish not_ready "$STRINGS_LEFT of $TOTAL_STRINGS string translations are not completed yet" ;;
	*) finish status_error ;;
esac

DOWNLOAD_DIR="$(mktemp -d)/smartling_downloads"
mkdir -p "$DOWNLOAD_DIR"
./scripts/smartling/loc_tool.sh download --file-uris "${FILE_URIS[@]}" --out-dir "$DOWNLOAD_DIR"
./scripts/smartling/smartling_import.sh "$DOWNLOAD_DIR" "$PLATFORM"
rm -rf "$DOWNLOAD_DIR"

echo "Cleaning non-localization files from working tree..."
git restore --staged --worktree -- . ':(exclude)**/*.strings' ':(exclude)**/*.stringsdict' ':(exclude)**/*.xcstrings'

if [ -z "$(git status --porcelain -- ':(glob)**/*.strings' ':(glob)**/*.stringsdict' ':(glob)**/*.xcstrings')" ]; then
	if [ -n "$OPEN_PR_URL" ]; then
		PR_URL="$OPEN_PR_URL"
		if [ "$DRY_RUN" = "true" ]; then
			finish no_changes "Dry run: the release branch already has every translation, so the open translations pull request would be closed"
		fi
		gh pr close "$OPEN_PR_URL" --comment "Closed by the Smartling release import: the release branch already has every translation from Smartling, so this pull request is out of date."
		finish pr_closed "The release branch already has every translation, so the open translations pull request was closed"
	fi
	finish no_changes "The release branch already has every translation"
fi

git diff --stat

if [ "$DRY_RUN" = "true" ]; then
	finish ready_dry_run "Dry run: the translations were imported into the working tree but not committed"
fi

git config user.name "Dax the Duck"
git config user.email "dax@duckduckgo.com"
git checkout -B "$IMPORT_BRANCH"
git add -A -- ':(glob)**/*.strings' ':(glob)**/*.stringsdict' ':(glob)**/*.xcstrings'
git commit -m "Import $PLATFORM $VERSION translations from Smartling"
git push --force origin "HEAD:refs/heads/$IMPORT_BRANCH"

if [ -n "$JOB_URL" ]; then
	job_line="- Smartling job: [$JOB_NAME]($JOB_URL)"
else
	job_line="- Smartling job: none, every string in the release was already translated by earlier jobs"
fi

workflow_line=""
if [ -n "${GITHUB_RUN_ID:-}" ]; then
	workflow_line="- Workflow: ${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
fi

TASK_URL="${TRANSLATIONS_TASK_URL:-}"
if [ -n "$OPEN_PR_URL" ]; then
	open_pr_task_url="$(gh pr view "$OPEN_PR_URL" --json body --jq '.body' | tr -d '\r' | sed -nE 's#^(Asana|Task/Issue URL):[[:space:]]*(https://[^[:space:]]*).*#\2#p' | sed -n '1p')"
	TASK_URL="${open_pr_task_url:-$TASK_URL}"
fi
[ -n "$TASK_URL" ] || echo "::warning::No Translations task to link, so the pull request has no Asana link"

PR_BODY_FILE="$(mktemp)"
cat > "$PR_BODY_FILE" <<EOF
Asana: $TASK_URL
Tech Design URL: https://app.asana.com/0/0/1219548238783890/f

### Description
Imports the $PLATFORM $VERSION translations from Smartling into \`$RELEASE_BRANCH\`.

- Smartling files: \`${FILE_URIS[*]}\`
$job_line
$workflow_line

---
*Created automatically by the Smartling release import workflow*
EOF

if [ -n "$OPEN_PR_URL" ]; then
	gh pr edit "$OPEN_PR_URL" --body-file "$PR_BODY_FILE"
	rm -f "$PR_BODY_FILE"
	PR_URL="$OPEN_PR_URL"
	echo "✅ Updated $PR_URL"
	finish pr_updated "The open translations pull request now has this import"
fi

PR_URL="$(gh pr create \
	--base "$RELEASE_BRANCH" \
	--head "$IMPORT_BRANCH" \
	--title "[$PLATFORM] Import $VERSION translations from Smartling" \
	--body-file "$PR_BODY_FILE")"
rm -f "$PR_BODY_FILE"

echo "✅ Opened $PR_URL"
finish pr_opened
