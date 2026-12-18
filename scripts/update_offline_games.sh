#!/bin/bash
#
# Brings the SERP games' offline build (the frontend's `npm run build:games-offline`, published to
# staticcdn) into the OfflineGames package target, and pins the version in games-offline.json.
#
# Usage: scripts/update_offline_games.sh            update if the CDN has a new version
#        scripts/update_offline_games.sh pr-body    print the PR description for the pinned version
#
# Prints "Updated to <version>" when it changed the files, "Up to date" when not.

set -euo pipefail

CDN="${OFFLINE_GAMES_CDN:-https://staticcdn.duckduckgo.com/serp-fe/games-offline}"
MAX_BYTES=$((3 * 1024 * 1024))
ALLOWED_EXTENSIONS="css html js json mp3 png ttf woff2"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
target_dir="${repo_root}/SharedPackages/BrowserServicesKit/Sources/OfflineGames"
games_dir="${target_dir}/Resources/games"
pin_file="${target_dir}/games-offline.json"

fail() {
    echo "❌ $*" >&2
    exit 1
}

sha256() {
    shasum -a 256 "$1" | awk '{print $1}'
}

pinned() {
    [ -f "$pin_file" ] && jq -r ".$1 // empty" "$pin_file" || true
}

if [ "${1:-}" = "pr-body" ]; then
    cat <<EOF
Task/Issue URL: ${OFFLINE_GAMES_ASANA_TASK_URL:-}

### Description
Updates the offline games to version \`$(pinned version)\`, source commit \`$(pinned source_commit)\`, locales \`$(pinned locales_version)\`.

The files come from ${CDN}/games-offline-$(pinned version).zip. The update script checked its SHA-256 and the folder's contents before copying them in.

$(cat "${OFFLINE_GAMES_SUMMARY:-/dev/null}" 2>/dev/null || true)

### Testing Steps
1. Turn off the network and load any page.
2. On the error page, tap (iOS) or click (macOS) the "Play a game?" link.
3. Check that the list shows every game and that one of them plays with sound.
EOF
    exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl -fsS -H "Cache-Control: no-cache" -o "${work}/latest.json" "${CDN}/latest.json" || fail "Could not fetch ${CDN}/latest.json"
version="$(jq -r '.version // empty' "${work}/latest.json")"
expected_sha="$(jq -r '.sha256 // empty' "${work}/latest.json")"
[[ "$version" =~ ^[0-9a-f]{8,64}$ ]] || fail "latest.json has no valid version: '${version}'"
[[ "$expected_sha" =~ ^[0-9a-f]{64}$ ]] || fail "latest.json has no valid sha256"

if [ "$version" = "$(pinned version)" ]; then
    echo "Up to date (${version})"
    exit 0
fi

# Never trust the URL in latest.json: build it from the version, so the zip always comes from the CDN.
zip_url="${CDN}/games-offline-${version}.zip"
curl -fsS -o "${work}/games.zip" "$zip_url" || fail "Could not fetch ${zip_url}"
sidecar_sha="$(curl -fsS "${zip_url}.sha256" | awk '{print $1}')" || fail "Could not fetch ${zip_url}.sha256"
actual_sha="$(sha256 "${work}/games.zip")"
[ "$actual_sha" = "$expected_sha" ] || fail "SHA-256 mismatch with latest.json: ${actual_sha} != ${expected_sha}"
[ "$actual_sha" = "$sidecar_sha" ] || fail "SHA-256 mismatch with ${zip_url}.sha256"

# Check every entry before unpacking anything: no absolute paths, no "..", no links.
while IFS= read -r entry; do
    case "$entry" in
        /* | *..* ) fail "Unsafe path in zip: ${entry}" ;;
    esac
done < <(unzip -Z1 "${work}/games.zip")
if unzip -Z "${work}/games.zip" | grep -q '^l'; then
    fail "The zip holds a symbolic link"
fi

mkdir "${work}/games"
unzip -q "${work}/games.zip" -d "${work}/games"

[ -f "${work}/games/index.html" ] || fail "index.html missing at the root of the zip"
[ -f "${work}/games/manifest.json" ] || fail "manifest.json missing at the root of the zip"
game_count="$(jq '.games | length' "${work}/games/manifest.json")"
[ "$game_count" -ge 1 ] || fail "manifest.json lists no games"

while IFS= read -r file; do
    extension="${file##*.}"
    [[ " ${ALLOWED_EXTENSIONS} " == *" ${extension} "* ]] || fail "Unexpected file type: ${file#"${work}/games/"}"
done < <(find "${work}/games" -type f)

total_bytes="$(find "${work}/games" -type f -exec cat {} + | wc -c | tr -d ' ')"
[ "$total_bytes" -le "$MAX_BYTES" ] || fail "The build is ${total_bytes} bytes, over the ${MAX_BYTES} byte limit"

old_games="$( [ -f "${games_dir}/manifest.json" ] && jq -r '.games[]' "${games_dir}/manifest.json" | sort || true)"
new_games="$(jq -r '.games[]' "${work}/games/manifest.json" | sort)"
old_bytes="$( [ -d "$games_dir" ] && find "$games_dir" -type f -exec cat {} + | wc -c | tr -d ' ' || echo 0)"

mkdir -p "$games_dir"
rsync -a --delete "${work}/games/" "${games_dir}/"
jq '{version, sha256, source_commit, locales_version, built_at}' "${work}/latest.json" > "$pin_file"

added="$(comm -13 <(echo "$old_games") <(echo "$new_games") | sed '/^$/d' | paste -sd ',' - | sed 's/,/, /g')"
removed="$(comm -23 <(echo "$old_games") <(echo "$new_games") | sed '/^$/d' | paste -sd ',' - | sed 's/,/, /g')"
summary="${OFFLINE_GAMES_SUMMARY:-${work}/summary.md}"
{
    echo "- Games: ${game_count}"
    [ -n "$added" ] && echo "- Added: ${added}"
    [ -n "$removed" ] && echo "- Removed: ${removed}"
    echo "- Size: ${old_bytes} → ${total_bytes} bytes"
} > "$summary"

cat "$summary"
echo "Updated to ${version}"
