#!/bin/bash
# Offline integration checks. All GitHub and simulator calls use fixtures.
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd ../.. && pwd)
preview="$root/scripts/preview-ios-pr"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export FIXTURE="$work" HOME="$work/home" TMPDIR="$work/tmp" DEVELOPER_DIR="$work/Xcode/Developer"
mkdir -p "$work/bin" "$HOME" "$TMPDIR"
export PATH="$work/bin:/usr/bin:/bin"

cd "$work"
mkdir DuckDuckGo.app
printf '%s' '{"CFBundleIdentifier":"com.duckduckgo.mobile.ios","DTPlatformName":"iphonesimulator","DTSDKName":"iphonesimulator27.0"}' |
    plutil -convert binary1 -o DuckDuckGo.app/Info.plist -
tar -cJf DuckDuckGo.tar.xz DuckDuckGo.app
zip -q preview.zip DuckDuckGo.tar.xz
mkdir -p Build/Products/Debug-iphonesimulator
mv DuckDuckGo.app Build/Products/Debug-iphonesimulator/
tar -czf build-products.tar.gz Build
zip -q legacy.zip build-products.tar.gz

cat > bin/gh <<'MOCK'
#!/bin/bash
set -eu
cd "$FIXTURE"
if [[ "$1 $2" == 'auth token' ]]; then
    echo fixture-token
    exit 0
fi
[[ "$1 $2 $3" == 'api --hostname github.com' ]]
case "$4" in
    repos/duckduckgo/apple-browsers/pulls/42)
        echo '{"head":{"repo":{"full_name":"duckduckgo/apple-browsers","id":1},"sha":"abc"},"state":"open","draft":true}' |
            jq --arg repo "${REPO_NAME:-duckduckgo/apple-browsers}" --arg body "${PR_BODY:-}" \
                '.head.repo.full_name=$repo | .body=$body' ;;
    *'/ios_ui_tests.yml/runs?event=pull_request&head_sha=abc')
        jq -n --arg sha "${HEAD_SHA:-abc}" --argjson pr "${PR_NUMBER:-42}" --arg status "${RUN_STATUS:-in_progress}" '
          {workflow_runs:[{id:90,run_attempt:2,head_repository:{id:1},head_sha:$sha,pull_requests:[{number:$pr}],status:$status}]}' ;;
    *'/90/attempts/2/jobs?per_page=100')
        jq -n --arg name "${JOB:-Build UI Tests}" --arg state "${STATE:-success}" '
          {jobs:[{name:$name,status:$state}]}' ;;
    *'/90/artifacts?name=ios-preview-pr-42'|*'/90/artifacts?name=ios-ui-tests-build-90-2')
        zip=preview.zip
        if [[ "$4" == *ios-ui-tests-build-90-2 ]]; then zip=legacy.zip
        elif [[ -n "${STATE:-}" ]]; then echo '{"artifacts":[]}'; exit 0; fi
        digest=$(shasum -a 256 "$zip" | cut -d ' ' -f1)
        jq -n --arg name "${4##*=}" --arg digest "sha256:${DIGEST:-$digest}" \
            --argjson expired "${EXPIRED:-false}" --argjson size "$(stat -f %z "$zip")" '
          {artifacts:[{name:$name,id:7,digest:$digest,expired:$expired,size_in_bytes:$size}]}' ;;
    *'/artifacts/7/zip') echo fallback >> transfers; cat "${ZIP:-preview.zip}" ;;
    *) echo "Unexpected gh call: $*" >&2; exit 1 ;;
esac
MOCK

cat > bin/curl <<'MOCK'
#!/bin/bash
set -eu
if [[ "$*" == *'https://api.github.com/repos/duckduckgo/apple-browsers/actions/artifacts/7/zip' ]]; then
    grep -qx 'Authorization: Bearer fixture-token'
    echo redirect >> "$FIXTURE/transfers"
    echo 'https://storage.example.test/preview?signature=fixture'
    exit 0
fi

[[ "$*" == *'--parallel '* && "$*" == *'--parallel-max 8 '* && "$*" == *'--config -'* ]]
zip="$FIXTURE/${ZIP:-preview.zip}"
total=$(stat -f %z "$zip")
while read -r option _ value; do
    case "$option" in
        url) [[ "$value" == 'https://storage.example.test/preview?signature=fixture' ]] ;;
        output) part=$value ;;
        range) range=$value ;;
        dump-header)
            echo "$range" >> "$FIXTURE/transfers"
            first=${range%-*}
            length=$(( ${range#*-} - first + 1 ))
            status=206
            if [[ "$part" == part.1 ]]; then
                case "${RANGE_ERROR:-}" in
                    ignored) status=200 ;;
                    wrong) range=0-1 ;;
                    truncated) length=$((length - 1)) ;;
                    expired) exit 22 ;;
                    stalled) echo "$$" > "$FIXTURE/curl.pid"; exec sleep 15 ;;
                esac
            fi
            printf 'HTTP/2 %s\r\nContent-Range: bytes %s/%s\r\n\r\n' "$status" "$range" "$total" > "$value"
            dd if="$zip" of="$part" bs=1 skip="$first" count="$length" 2>/dev/null ;;
    esac
done
MOCK

cat > bin/xcrun <<'MOCK'
#!/bin/bash
set -eu
echo "$*" >> "$FIXTURE/calls"
case "$2" in
    list)
        if [[ "$3" == devices && -f "$FIXTURE/booted" ]]; then
            echo '{"devices":{"iOS":[{"udid":"NEW","state":"Booted"}]}}'
        elif [[ "$3" == devices ]]; then
            echo '{"devices":{"iOS":[{"udid":"OLD","name":"DDG PR #41"},{"udid":"OTHER","name":"DDG PR #43"}]}}'
        else
            echo '{"runtimes":[{"isAvailable":true,"version":"27.2","identifier":"iOS-27-2","supportedDeviceTypes":[{"name":"iPhone 18 Pro"},{"name":"iPad (A16)"}]}]}'
        fi ;;
    create) echo NEW ;;
    install) [[ -f "$4/Info.plist" && -z "${FAIL_INSTALL:-}" ]] ;;
    launch) [[ $# == 6 && "$5" == -launchProfile ]] ;;
    spawn)
        [[ "$3 $4 $5" == 'NEW log show' && "$*" == *LaunchProfile* ]]
        echo "DuckDuckGo [LaunchProfile] ${PROFILE_RESULT:-LAUNCH_PROFILE_APPLIED keys=onboardingCompleted,internalUser,tabs}" ;;
    bootstatus|shutdown|delete) ;;
    *) exit 1 ;;
esac
MOCK
printf '#!/bin/bash\nexit 0\n' > bin/open
chmod +x bin/*

reject() {
    local expected=$1
    shift
    if "$preview" "$@" > output 2>&1 || ! grep -qF "$expected" output; then
        echo "Expected failure containing $expected"; cat output; exit 1
    fi
}
reject "Expected a PR" https://github.com/other/repo/pull/42
reject "Unknown option" 42 --session
REPO_NAME=fork/repo reject "same-repository" 42
HEAD_SHA=old reject "No iOS UI test run" 42
PR_NUMBER=43 reject "No iOS UI test run" 42
STATE=queued reject "queued" 42
STATE=failure reject "failure" 42
STATE=skipped reject "draft" 42
JOB="Package iOS preview" STATE=in_progress reject "in progress" 42
JOB="Package iOS preview" STATE=cancelled reject "cancelled" 42
EXPIRED=true reject "expired" 42
DIGEST=$(printf '%064d' 0) reject "SHA-256" 42
if grep -qs 'simctl create' calls; then exit 1; fi
echo "PASS PR validation, CI status and checksum errors"

: > transfers
"$preview" --ipad https://github.com/duckduckgo/apple-browsers/pull/42/files --internal </dev/null > output
[[ $(grep -c '^redirect$' transfers) == 1 && $(grep -c '^[0-9]*-[0-9]*$' transfers) == 8 ]]
if grep -q fallback transfers; then exit 1; fi
grep -q 'simctl create .*iPad (A16)' calls
grep -q 'simctl launch NEW .*"internalUser":true' calls
grep -q 'simctl delete NEW' calls
STATE=success RUN_STATUS=completed ZIP=legacy.zip "$preview" 42 </dev/null > output
grep -q 'simctl install NEW .*/Build/Products/Debug-iphonesimulator/DuckDuckGo.app' calls
: > calls
FAIL_INSTALL=1 reject "Booting" 42
grep -q 'simctl delete NEW' calls
echo "PASS current and legacy packages, launch options and failure cleanup"

for error in ignored wrong truncated expired; do
    : > transfers
    RANGE_ERROR=$error "$preview" 42 </dev/null > output 2>&1
    [[ $(grep -c '^fallback$' transfers) == 1 ]]
    grep -q 'Verified SHA-256' output
done
RANGE_ERROR=expired DIGEST=$(printf '%064d' 0) reject "SHA-256" 42
echo "PASS concurrent ranges, single-download fallback and integrity checks"

: > calls
: > transfers
RANGE_ERROR=stalled "$preview" 42 </dev/null > output 2>&1 &
pid=$!
for ((i=0; i<100; i++)); do
    if [[ -s curl.pid ]]; then break; fi
    sleep 0.05
done
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
[[ "$status" == 143 && -s curl.pid ]]
if kill -0 "$(cat curl.pid)" 2>/dev/null || grep -q fallback transfers; then exit 1; fi
if grep -q 'simctl create' calls || compgen -G "$TMPDIR/preview-ios-pr.*" >/dev/null; then exit 1; fi
echo "PASS interrupt cancels the transfer and cleans up partial files"

# Background previews stay up until stopped, even with no interactive input.
: > calls
touch booted
"$preview" 42 </dev/null > output &
pid=$!
for ((i=0; i<100; i++)); do
    if grep -q 'simctl list devices' calls; then break; fi
    sleep 0.05
done
kill -TERM "$pid"
status=0
wait "$pid" || status=$?
[[ "$status" == 143 ]]
grep -q 'simctl list devices' calls
grep -q 'simctl shutdown NEW' calls
grep -q 'simctl delete NEW' calls
rm booted
echo "PASS background preview termination"

# Exercise the interactive prompts in a pseudo-terminal.
sessions="$HOME/Library/Caches/duckduckgo-ios-previews"
mkdir -p "$sessions"
echo 99999999 > "$sessions/OLD.session"
echo "$$" > "$sessions/OTHER.session"
: > calls
PREVIEW="$preview" /usr/bin/expect <<'EXPECT' > output
set timeout 10
spawn $env(PREVIEW) 42
expect_before timeout {exit 1}
expect -exact {Remove interrupted preview DDG PR #41? [y/N]} {send "\r"}
expect -exact "Press Return to shut down and delete the preview's simulator" {send "\r"}
expect eof
exit [lindex [wait] 3]
EXPECT
grep -q '100%' output
grep -q 'simctl create .* iPhone 18 Pro iOS-27-2$' calls
[[ -e "$sessions/OLD.session" ]]
if grep -q 'simctl delete OLD' calls; then exit 1; fi
grep -q 'simctl shutdown NEW' calls
grep -q 'simctl delete NEW' calls
[[ ! -e "$sessions/NEW.session" && -e "$sessions/OTHER.session" ]]
if grep -q 'simctl delete OTHER' calls; then exit 1; fi

# Explicitly remove the old preview. The former keep command cannot bypass cleanup.
: > calls
PREVIEW="$preview" /usr/bin/expect <<'EXPECT' > output
set timeout 10
spawn $env(PREVIEW) 42
expect_before timeout {exit 1}
expect "Remove interrupted preview" {send "y\r"}
expect "Press Return" {send "keep\r"}
expect eof
exit [lindex [wait] 3]
EXPECT
grep -q 'simctl launch NEW' calls
grep -q 'simctl delete OLD' calls
[[ ! -e "$sessions/NEW.session" ]]
grep -q 'simctl shutdown NEW' calls
grep -q 'simctl delete NEW' calls
: > calls
PREVIEW="$preview" /usr/bin/expect <<'EXPECT' > output
set timeout 10
spawn $env(PREVIEW) 42
expect_before timeout {exit 1}
expect "Press Return" {send "\003"}
expect eof
EXPECT
grep -q 'simctl delete NEW' calls
echo "PASS download meter, cleanup on Return and Ctrl+C, and interrupted-session recovery"

preview_with_profile() {
    : > calls
    PREVIEW="$preview" ANSWER="$1" OPTIONS="${2:-}" /usr/bin/expect <<'EXPECT' > output
set timeout 10
spawn $env(PREVIEW) 42 {*}$env(OPTIONS)
expect_before timeout {exit 1}
expect {
    -exact "Apply this PR's launch profile?" {send "$env(ANSWER)\r"; exp_continue}
    -exact "Press Return" {send "\r"}
    eof {exit [lindex [wait] 3]}
}
expect eof
exit [lindex [wait] 3]
EXPECT
}

export PR_BODY
PR_BODY=$(cat <<'BODY'
### Testing Steps
<details><summary>Launch profile</summary>

```json
{
  "settings": { "theme": "dark", "addressBarPosition": "bottom" },
  "tabs": ["https://duckduckgo.com/", "https://duckduckgo.com/?q=swift+lang"]
}
```

</details>
BODY
)
preview_with_profile ""
grep -qF "Apply this PR's launch profile? [Y/n]" output
grep -qF 'LAUNCH_PROFILE_APPLIED' output
sed -n 's/^simctl launch .* -launchProfile //p' calls | jq -e '
    .onboardingCompleted == true and .settings.theme == "dark"
    and .tabs[-1] == "https://duckduckgo.com/?q=swift+lang"
' >/dev/null
PR_BODY="$PR_BODY$PR_BODY" preview_with_profile y
grep -qF 'Skipping PR launch profile' output
grep -qF -- '-launchProfile {"onboardingCompleted":true}' calls

# Only the named block counts. GitHub descriptions can use CRLF line endings.
PR_BODY=$(awk '{printf "%s\r\n", $0}' <<'BODY'
### Testing Steps
<!-- <details><summary>Launch profile</summary>example</details> -->
<details><summary>Other JSON</summary>
```json
{"other":true}
```
</details>
<details>
<summary>Launch profile</summary>

```json
{
  "onboardingCompleted": false,
  "internalUser": false,
  "tabs": ["https://example.com/?q=one+two&ia=images"]
}
```
</details>
BODY
)
preview_with_profile y --internal
grep -qF 'Apply this PR' output
grep -qF 'LAUNCH_PROFILE_APPLIED' output
grep -qF -- '-launchProfile {"onboardingCompleted":false,"internalUser":true,"tabs":["https://example.com/?q=one+two&ia=images"]}' calls
preview_with_profile n --internal
grep -qF 'Apply this PR' output
grep -qF -- '-launchProfile {"onboardingCompleted":true,"internalUser":true}' calls
if grep -q 'simctl spawn' calls; then exit 1; fi
: > calls
"$preview" 42 </dev/null > output
grep -qF 'no terminal' output
grep -qF -- '-launchProfile {"onboardingCompleted":true}' calls
if PROFILE_RESULT='LAUNCH_PROFILE_FAILED Unknown key' preview_with_profile yes; then exit 1; fi
grep -qF 'LAUNCH_PROFILE_FAILED Unknown key' output
grep -qF 'simctl delete NEW' calls
if grep -q 'is ready' output; then exit 1; fi
echo "PASS launch profile confirmation, CLI override, opt-out and app rejection"

for invalid in '"/some/path.json"' '{invalid}' '[]'; do
    PR_BODY=$(cat <<'BODY'
<details><summary>Launch profile</summary>
```json
INVALID_JSON
```
</details>
BODY
)
    PR_BODY=${PR_BODY/INVALID_JSON/$invalid}
    preview_with_profile y --internal
    grep -qF 'Skipping PR launch profile' output
    grep -qF -- '-launchProfile {"onboardingCompleted":true,"internalUser":true}' calls
done
echo "PASS invalid PR profiles use the usual preview"
