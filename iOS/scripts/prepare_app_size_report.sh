#!/usr/bin/env bash
set -euo pipefail

report_main() {
    jq -r '
        def kb: (. / 1000 | round);
        "## iOS app size\n\nDevice Release build `\(.sha)`.\n\n- App bundle: \(.bundleBytes | kb) KB\n- Main executable: \(.executableBytes | kb) KB"
    ' <<< "$IOS_SIZE_REPORT" >> "$GITHUB_STEP_SUMMARY"

    if [[ "${CACHE_HIT:-}" != true ]]; then
        mkdir -p "$RUNNER_TEMP/ios-app-size"
        printf '%s\n' "$IOS_SIZE_REPORT" > "$RUNNER_TEMP/ios-app-size/size.json"
        echo 'cache-ready=true' >> "$GITHUB_OUTPUT"
    fi
}

find_candidates() {
    if [[ ! "$IOS_SIZE_BASE_SHA" =~ ^[a-f0-9]{40}$ || ! "$BUILD_IDENTITY" =~ ^[a-f0-9]{64}$ ]]; then
        echo "Expected a full base commit SHA and a SHA-256 build identity." >&2
        return 1
    fi

    local repo_root ancestors ancestor
    local keys=()
    repo_root=$(git rev-parse --show-toplevel)
    ancestors=$(git -C "$repo_root" rev-list --first-parent --skip=1 --max-count=20 "$IOS_SIZE_BASE_SHA")
    while IFS= read -r ancestor; do
        [[ -n "$ancestor" ]] || continue

        # The iOS project builds from iOS, SharedPackages, and root files.
        # Only ignore the audited macOS app, test, package, and pixel paths.
        if git -C "$repo_root" diff --quiet --no-renames "$ancestor" "$IOS_SIZE_BASE_SHA" -- . \
            ':(top,exclude)macOS/DuckDuckGo/**' \
            ':(top,exclude)macOS/LocalPackages/**' \
            ':(top,exclude)macOS/PixelDefinitions/**' \
            ':(top,exclude)macOS/UnitTests/**' \
            ':(top,exclude)macOS/UITests/**'; then
            keys+=("ios-release-size-v1-$ancestor-$BUILD_IDENTITY")
        fi
    done <<< "$ancestors"

    if [[ -n "${keys[0]:-}" ]]; then
        # A cache restore accepts ten keys, including its primary key.
        {
            echo 'keys<<EOF'
            printf '%s\n' "${keys[@]}"
            echo 'EOF'
            echo "closest-key=${keys[0]}"
            echo 'closest-restore-keys<<EOF'
            printf '%s\n' "${keys[@]:1:9}"
            echo 'EOF'
            echo "older-key=${keys[10]:-}"
            echo 'older-restore-keys<<EOF'
            printf '%s\n' "${keys[@]:11:9}"
            echo 'EOF'
        } >> "$GITHUB_OUTPUT"
    fi
}

select_baseline() {
    local measured_base_sha='' baseline
    local baseline_path="$RUNNER_TEMP/ios-app-size/size.json"
    if [[ "${CACHE_HIT:-}" == true ]]; then
        measured_base_sha="${IOS_SIZE_BASE_SHA:-}"
    elif [[ "${ANCESTOR_CACHE_KEY:-}" =~ ^ios-release-size-v1-([a-f0-9]{40})-[a-f0-9]{64}$ ]] &&
        grep -Fxq -- "$ANCESTOR_CACHE_KEY" <<< "${BASELINE_CANDIDATES:-}"; then
        measured_base_sha="${BASH_REMATCH[1]}"
    fi

    if [[ ! "$measured_base_sha" =~ ^[a-f0-9]{40}$ || ! -f "$baseline_path" ]]; then
        return 0
    fi

    if ! baseline=$(jq -cse --arg sha "$measured_base_sha" '
        select(length == 1) | .[0] | select(type == "object" and .schemaVersion == 1 and .sha == $sha)
    ' "$baseline_path" 2>/dev/null); then
        echo "Cached iOS size report did not match $measured_base_sha." >&2
        return 0
    fi

    printf 'measured-base-sha=%s\nbaseline=%s\n' "$measured_base_sha" "$baseline" >> "$GITHUB_OUTPUT"
}

case "${1:-}" in
    main) report_main ;;
    candidates) find_candidates ;;
    select) select_baseline ;;
    *)
        echo "Usage: $0 {main|candidates|select}" >&2
        exit 1
        ;;
esac
