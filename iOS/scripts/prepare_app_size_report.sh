#!/usr/bin/env bash
set -euo pipefail

cache_key_prefix=ios-release-size

validate_report() {
    local expected_sha="${1:-}" report identity_input identity
    if ! report=$(jq -cse --arg expected_sha "$expected_sha" '
        def nonblank: type == "string" and test("\\S");
        def valid_kb: type == "number" and . > 0 and . <= 9007199254740991 and floor == .;
        def valid_sizes: type == "object" and (.downloadKB | valid_kb) and (.installKB | valid_kb) and .installKB >= .downloadKB;
        select(length == 1) | .[0] |
        select(
            type == "object" and
            (.sha | type == "string" and test("^[a-f0-9]{40}$")) and
            ($expected_sha == "" or .sha == $expected_sha) and
            (.build | type == "object" and
                .configuration == "Release" and .sdk == "iphoneos" and
                (.sdkBuild | nonblank) and (.xcode | nonblank) and
                (.deviceModel | type == "string" and test("^iPhone[0-9]+,[0-9]+$")) and
                .exportMethod == "release-testing") and
            (.universal | valid_sizes) and
            (.iphones | type == "array" and length > 0 and all(.[];
                valid_sizes and (.model | type == "string" and test("^iPhone[0-9]+,[0-9]+$")) and
                (.osVersion | type == "string" and test("^[0-9]+(\\.[0-9]+)*$")))) and
            ([.iphones[] | [.model, .osVersion]] | unique | length) == (.iphones | length)
        )
    '); then
        return 1
    fi

    identity_input=$(jq -c '.build | [.configuration, .sdk, .sdkBuild, .xcode, .deviceModel, .exportMethod]' <<< "$report")
    identity=$(printf '%s' "$identity_input" | shasum -a 256)
    if [[ "${identity%% *}" != "$BUILD_IDENTITY" ]]; then
        return 1
    fi

    printf '%s\n' "$report"
}

report_main() {
    local report
    if ! report=$(validate_report <<< "$IOS_SIZE_REPORT"); then
        echo "The iOS size report did not match the Release device build." >&2
        return 1
    fi

    jq -r '
        def mb: (. / 100 | round) as $tenths | "\($tenths / 10 | floor).\($tenths % 10)";
        "## iOS app size\n\nRelease build `\(.sha)`\n\n| Variant | iOS | Estimated download | Estimated install |\n| --- | --- | ---: | ---: |",
        "| Universal | — | \(.universal.downloadKB | mb) MB | \(.universal.installKB | mb) MB |",
        (.iphones[] | "| `\(.model)` | \(.osVersion) | \(.downloadKB | mb) MB | \(.installKB | mb) MB |")
    ' <<< "$report" >> "$GITHUB_STEP_SUMMARY"

    if [[ "${CACHE_HIT:-}" != true ]]; then
        mkdir -p "$RUNNER_TEMP/ios-app-size"
        printf '%s\n' "$report" > "$RUNNER_TEMP/ios-app-size/size.json"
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
    local baseline_path="$RUNNER_TEMP/ios-app-size/size.json"
    if [[ "${CACHE_HIT:-}" == true ]]; then
        measured_base_sha="${IOS_SIZE_BASE_SHA:-}"
    elif [[ "${ANCESTOR_CACHE_KEY:-}" =~ ^"$cache_key_prefix"-([a-f0-9]{40})-([a-f0-9]{64})$ ]] &&
        [[ "${BASH_REMATCH[2]}" == "$BUILD_IDENTITY" ]] &&
        grep -Fxq -- "$ANCESTOR_CACHE_KEY" <<< "${BASELINE_CANDIDATES:-}"; then
        measured_base_sha="${BASH_REMATCH[1]}"
    fi

    if [[ ! "$measured_base_sha" =~ ^[a-f0-9]{40}$ || ! -f "$baseline_path" ]]; then
        return 0
    fi

    if ! baseline=$(validate_report "$measured_base_sha" < "$baseline_path" 2>/dev/null); then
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
