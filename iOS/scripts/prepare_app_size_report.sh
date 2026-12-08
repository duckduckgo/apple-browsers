#!/usr/bin/env bash
set -euo pipefail

cache_key_prefix=ios-release-size-universal

build_identity() {
    local identity_input identity
    identity_input=$(jq -ce '.build | [.configuration, .sdk, .sdkBuild, .xcode, .exportMethod]') || return 1
    identity=$(printf '%s' "$identity_input" | shasum -a 256) || return 1
    printf '%s\n' "${identity%% *}"
}

prepare_build() {
    local sha base_sha='' sdk_build xcode_version build_info identity
    sha=$(git rev-parse HEAD)
    if [[ "${GITHUB_EVENT_NAME:-}" == pull_request ]]; then
        base_sha=$(git rev-parse HEAD^1)
    fi
    sdk_build=$(xcrun --sdk iphoneos --show-sdk-build-version)
    xcode_version=$(xcodebuild -version)
    build_info=$(jq -cen --arg sha "$sha" --arg sdkBuild "$sdk_build" --arg xcode "$xcode_version" '
        select(($sdkBuild | test("\\S")) and ($xcode | test("\\S"))) |
        {sha: $sha, build: {configuration: "Release", sdk: "iphoneos", sdkBuild: $sdkBuild,
            xcode: $xcode, exportMethod: "release-testing"}}')
    identity=$(build_identity <<< "$build_info")
    printf 'sha=%s\nbase-sha=%s\nbuild-info=%s\ncache-identity=%s\ncache-key=%s\n' \
        "$sha" "$base_sha" "$build_info" "$identity" "$cache_key_prefix-${base_sha:-$sha}-$identity" >> "$GITHUB_OUTPUT"
}

validate_report() {
    local expected_sha="$1" report identity
    if ! report=$(jq -cse --arg expected_sha "$expected_sha" '
        def nonblank: type == "string" and test("\\S");
        def valid_kb: type == "number" and . > 0 and . <= 9007199254740991 and floor == .;
        def valid_sizes: type == "object" and (.downloadKB | valid_kb) and (.installKB | valid_kb) and .installKB >= .downloadKB;
        select(length == 1) | .[0] |
        select(
            type == "object" and
            (.sha | type == "string" and test("^[a-f0-9]{40}$")) and
            .sha == $expected_sha and
            (.build | type == "object" and
                .configuration == "Release" and .sdk == "iphoneos" and
                (.sdkBuild | nonblank) and (.xcode | nonblank) and
                .exportMethod == "release-testing") and
            (.universal | valid_sizes)
        )
    '); then
        return 1
    fi

    if ! identity=$(build_identity <<< "$report") || [[ "$identity" != "$BUILD_IDENTITY" ]]; then
        return 1
    fi

    printf '%s\n' "$report"
}

summarize_report() {
    jq -r '
        def mb: (. / 100 | round) as $tenths | "\($tenths / 10 | floor).\($tenths % 10)";
        "## iOS app size\n\nRelease build `\(.sha)`\n\n| Variant | Estimated download | Estimated install |\n| --- | ---: | ---: |",
        "| Universal | \(.universal.downloadKB | mb) MB | \(.universal.installKB | mb) MB |"
    ' >> "$GITHUB_STEP_SUMMARY"
}

restore_main_report() {
    local report
    if [[ -f "$IOS_SIZE_CACHE_PATH" ]] && report=$(validate_report "$IOS_SIZE_SHA" < "$IOS_SIZE_CACHE_PATH" 2>/dev/null); then
        summarize_report <<< "$report"
        printf 'cache-ready=true\nreport=%s\n' "$report" >> "$GITHUB_OUTPUT"
    fi
}

report_main() {
    local report
    if ! report=$(validate_report "$IOS_SIZE_SHA" <<< "$IOS_SIZE_REPORT"); then
        echo "The size report did not match the iOS Release build." >&2
        return 1
    fi
    summarize_report <<< "$report"
    mkdir -p "$(dirname "$IOS_SIZE_CACHE_PATH")"
    printf '%s\n' "$report" > "$IOS_SIZE_CACHE_PATH"
    echo 'cache-ready=true' >> "$GITHUB_OUTPUT"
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
            keys+=("$cache_key_prefix-$ancestor-$BUILD_IDENTITY")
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
    if [[ "${CACHE_HIT:-}" == true ]]; then
        measured_base_sha="${IOS_SIZE_BASE_SHA:-}"
    elif [[ "${ANCESTOR_CACHE_KEY:-}" =~ ^"$cache_key_prefix"-([a-f0-9]{40})-([a-f0-9]{64})$ ]] &&
        [[ "${BASH_REMATCH[2]}" == "$BUILD_IDENTITY" ]] &&
        grep -Fxq -- "$ANCESTOR_CACHE_KEY" <<< "${BASELINE_CANDIDATES:-}"; then
        measured_base_sha="${BASH_REMATCH[1]}"
    fi

    if [[ ! "$measured_base_sha" =~ ^[a-f0-9]{40}$ || ! -f "$IOS_SIZE_CACHE_PATH" ]]; then
        return 0
    fi

    if ! baseline=$(validate_report "$measured_base_sha" < "$IOS_SIZE_CACHE_PATH" 2>/dev/null); then
        echo "Cached iOS size report did not match $measured_base_sha." >&2
        return 0
    fi

    printf 'measured-base-sha=%s\nbaseline=%s\n' "$measured_base_sha" "$baseline" >> "$GITHUB_OUTPUT"
}

case "${1:-}" in
    build) prepare_build ;;
    restore) restore_main_report ;;
    main) report_main ;;
    candidates) find_candidates ;;
    select) select_baseline ;;
    *)
        echo "Usage: $0 {build|restore|main|candidates|select}" >&2
        exit 1
        ;;
esac
