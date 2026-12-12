#!/bin/bash
# Offline integration checks. All GitHub, Shortcuts and simulator calls use fixtures.
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd ../.. && pwd)
preview="$root/scripts/preview-ios-pr"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export FIXTURE="$work" HOME="$work/home" TMPDIR="$work/tmp" DEVELOPER_DIR="$work/Xcode/Developer"
mkdir -p "$work/bin" "$HOME" "$TMPDIR" "$work/scripts/ios-preview"
export PATH="$work/bin:/usr/bin:/bin"

# Generate an unsigned copy in isolation. Check the signed action against it
# without importing a Shortcut or sending anything to Apple.
cp "$preview" "$work/scripts/"
cp build-shortcut.sh "$work/scripts/ios-preview/"
cat > "$work/bin/shortcuts" <<'MOCK'
#!/bin/bash
[[ "$1 $2 $3 $4 $6" == "sign --mode anyone --input --output" ]] || exit 1
cp "$5" "$7"
MOCK
chmod +x "$work/bin/shortcuts"
"$work/scripts/ios-preview/build-shortcut.sh"
unsigned="$work/scripts/ios-preview/Preview iOS PR.shortcut"
signed="$root/Preview iOS PR.shortcut"
size=$(od -An -tu4 -j 8 -N 4 "$signed" | tr -d ' ')
# The AEA header contains the signing certificate chain. The last 65 bytes
# of the public key encode the uncompressed P-256 point.
key=$(dd if="$signed" bs=1 skip=12 count="$size" 2>/dev/null |
    plutil -extract SigningCertificateChain.0 raw - | base64 -D |
    openssl x509 -inform DER -pubkey -noout | openssl pkey -pubin -outform DER |
    tail -c 65 | xxd -p | tr -d '\n')
aea decrypt -i "$signed" -sign-pub-value "hex:$key" | aa extract -d "$work" -include-regex '^Shortcut\.wflow$'
actions() {
    plutil -extract WFWorkflowActions json -o - "$1" | jq -S 'del(.[].WFWorkflowActionParameters.UUID)'
}
actions "$unsigned" > "$work/expected"
actions "$work/Shortcut.wflow" > "$work/actual"
diff -q "$work/expected" "$work/actual" || { echo 'Regenerate the signed Shortcut with build-shortcut.sh'; exit 1; }
echo "PASS signed Shortcut matches the launcher"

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
[[ "$1 $2 $3" == 'api --hostname github.com' ]]
case "$4" in
    repos/duckduckgo/apple-browsers/pulls/42)
        echo '{"head":{"repo":{"full_name":"duckduckgo/apple-browsers","id":1},"sha":"abc"},"state":"open","draft":true,"user":{"login":"tester"}}' |
            jq --arg repo "${REPO_NAME:-duckduckgo/apple-browsers}" '.head.repo.full_name=$repo' ;;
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
    *'/artifacts/7/zip') cat "${ZIP:-preview.zip}" ;;
    *) echo "Unexpected gh call: $*" >&2; exit 1 ;;
esac
MOCK

cat > bin/xcrun <<'MOCK'
#!/bin/bash
set -eu
echo "$*" >> "$FIXTURE/calls"
case "$2" in
    list)
        if [[ "$3" == devices ]]; then
            echo '{"devices":{"iOS":[{"udid":"OLD","name":"DDG PR #41"},{"udid":"OTHER","name":"DDG PR #43"}]}}'
        else
            echo '{"runtimes":[{"isAvailable":true,"version":"27.2","identifier":"iOS-27-2","supportedDeviceTypes":[{"name":"iPhone 17"},{"name":"iPad (A16)"}]}]}'
        fi ;;
    create) echo NEW ;;
    install) [[ -f "$4/Info.plist" && -z "${FAIL_INSTALL:-}" ]] ;;
    bootstatus|launch|shutdown|delete) ;;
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

"$preview" --ipad https://github.com/duckduckgo/apple-browsers/pull/42/files --internal > output
grep -q 'simctl create .*iPad (A16)' calls
grep -q 'simctl launch NEW .*"internalUser":true' calls
if grep -q 'simctl delete' calls; then exit 1; fi
STATE=success RUN_STATUS=completed ZIP=legacy.zip "$preview" 42 > output
grep -q 'simctl install NEW .*/Build/Products/Debug-iphonesimulator/DuckDuckGo.app' calls
FAIL_INSTALL=1 reject "Booting" 42
grep -q 'simctl delete NEW' calls
echo "PASS current and legacy packages, launch options and failure cleanup"

# Exercise the embedded CLI in a pseudo-terminal without opening Terminal.
jq -r '.[0].WFWorkflowActionParameters.Script' actual | sed 's|^/usr/bin/open -a Terminal |echo |' > launcher
command_file=$(echo 42 | /bin/bash launcher)
sessions="$HOME/Library/Caches/duckduckgo-ios-previews"
mkdir -p "$sessions"
echo 99999999 > "$sessions/OLD.session"
echo "$$" > "$sessions/OTHER.session"
: > calls
COMMAND_FILE="$command_file" /usr/bin/expect <<'EXPECT' > output
set timeout 10
spawn $env(COMMAND_FILE)
expect_before timeout {exit 1}
expect "Remove interrupted preview" {send "y\r"}
expect "Run this build" {send "y\r"}
expect "Press Return" {send "\r"}
expect eof
exit [lindex [wait] 3]
EXPECT
grep -q '100%' output
grep -q 'simctl delete OLD' calls
grep -q 'simctl shutdown NEW' calls
grep -q 'simctl delete NEW' calls
[[ ! -e "$command_file" && ! -e "$sessions/NEW.session" && -e "$sessions/OTHER.session" ]]
if grep -q 'simctl delete OTHER' calls; then exit 1; fi
: > calls
PREVIEW="$preview" /usr/bin/expect <<'EXPECT' > output
set timeout 10
spawn $env(PREVIEW) 42 --session
expect_before timeout {exit 1}
expect "Press Return" {send "keep\r"}
expect eof
exit [lindex [wait] 3]
EXPECT
grep -q 'simctl launch NEW' calls
if grep -q 'simctl delete' calls; then exit 1; fi
: > calls
PREVIEW="$preview" /usr/bin/expect <<'EXPECT' > output
set timeout 10
spawn $env(PREVIEW) 42 --session
expect_before timeout {exit 1}
expect "Press Return" {send "\003"}
expect eof
EXPECT
grep -q 'simctl delete NEW' calls
echo "PASS download meter, session cleanup, keep, Ctrl+C and interrupted-session recovery"
