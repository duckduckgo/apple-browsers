#!/bin/bash
#
# Pins the iOS and macOS fastlane setups to a release of the fastlane-plugin-ddg_apple_automation plugin.
#
# Usage: scripts/update_fastlane_plugin.sh <version>
#
# Updates fastlane/Pluginfile and Gemfile.lock in iOS and macOS.
# Prints "Updated from <old> to <new>" when it changed the files, "Up to date" when the pinned
# version is the same as or newer than <version>.

set -euo pipefail

GEM="fastlane-plugin-ddg_apple_automation"
PLATFORM_DIRS=(iOS macOS)

fail() {
    echo "❌ $*" >&2
    exit 1
}

version="${1:-}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Expected a version like 1.2.3, got '${version}'"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

pinned_version() {
    sed -n "s/^gem '${GEM}'.*tag: '\([^']*\)'.*/\1/p" "${repo_root}/$1/fastlane/Pluginfile"
}

current="$(pinned_version macOS)"
[[ -n "$current" ]] || fail "No ${GEM} tag found in macOS/fastlane/Pluginfile"
for dir in "${PLATFORM_DIRS[@]}"; do
    [[ "$(pinned_version "$dir")" == "$current" ]] || fail "iOS and macOS pin different ${GEM} versions"
done

# A release can arrive after a newer one (e.g. a patch for an older line), so never go back.
newest="$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)"
if [[ "$version" == "$current" || "$newest" != "$version" ]]; then
    echo "Up to date"
    exit 0
fi

for dir in "${PLATFORM_DIRS[@]}"; do
    pluginfile="${repo_root}/${dir}/fastlane/Pluginfile"
    lockfile="${repo_root}/${dir}/Gemfile.lock"
    platforms_before="$(sed -n '/^PLATFORMS$/,/^$/p' "$lockfile")"
    bundler_before="$(sed -n '/^BUNDLED WITH$/,$p' "$lockfile")"

    sed -i.bak "s/^\(gem '${GEM}'.*tag: '\)[^']*'/\1${version}'/" "$pluginfile"
    rm -f "${pluginfile}.bak"

    # --conservative keeps the other gems where they are unless the new plugin needs a change.
    # BUNDLE_FORCE_RUBY_PLATFORM keeps the runner's platform out of the lockfile.
    (cd "${repo_root}/${dir}" && BUNDLE_FORCE_RUBY_PLATFORM=true bundle lock --update "$GEM" --conservative >&2)

    grep -q "^  tag: ${version}$" "$lockfile" || fail "${dir}/Gemfile.lock does not pin ${GEM} ${version}"
    [[ "$(sed -n '/^PLATFORMS$/,/^$/p' "$lockfile")" == "$platforms_before" ]] \
        || fail "${dir}/Gemfile.lock PLATFORMS changed"
    [[ "$(sed -n '/^BUNDLED WITH$/,$p' "$lockfile")" == "$bundler_before" ]] \
        || fail "${dir}/Gemfile.lock BUNDLED WITH changed: use the Bundler version that the lockfile names"
done

echo "Updated from ${current} to ${version}"
