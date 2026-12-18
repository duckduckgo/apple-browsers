#!/bin/bash
# Single entry point for verify-macos-browser, so one permission rule covers every step.
#
# Usage: verify.sh <command> <topic> [args...]
#   vm      <topic> [vm-1|vm-2|auto [prefer]]  run this topic in a VM (see VM-SETUP.md): reserve a free one (auto:
#                                       `prefer` first), reset what a run leaves there (reset.json); first
#   reset   <topic> begin|end           this Mac, prove --base: park the Debug app's data before a run, put it back
#                                       after; move the run's new Downloads files to the Trash (reset.json)
#   build   <topic> [worktree] [--automation] [--language <l> --locale <l>] [--keep-onboarding] [--no-launch]
#           [--configuration CI|Debug]
#                                       build, record source fingerprint + hashes, launch (en-US, internal user),
#                                       wait until ready, start the PixelKit stream; in a VM, copy the app there
#                                       and skip onboarding unless --keep-onboarding; --no-launch stops after the build
#   relaunch <topic> [--force]          quit the app (DuckDuckGo > Quit; --force: SIGKILL, as a crash) and open the same build with
#                                       the same launch settings and its data kept; the pixel stream follows it
#   doctor  <topic>                     fail if the source, the binaries or the process don't match the build
#   vpn     <topic>                     the system's DuckDuckGo VPN state and the default route's interface:
#                                       vpn=connected|connecting|disconnected|...|none route=<interface>
#   ax      <topic> <ax-args...>        drive the app through the accessibility tree (see ax.swift)
#   shot    <topic> <name>              screenshot of the app's window only, if the app is frontmost
#   record  <topic> start|stop          screen recording to recording.mp4: in a VM its whole screen; on this Mac
#                                       only the app's window, cut where another app came in front
#   appearance <topic> light|dark|restore   in a VM the system appearance (restore: light); on this Mac the app's
#                                       own setting, never the system's (restore: the value it had before); read back
#   window  <topic> <x> <y> <w> <h>     move and resize the app's window (points, top-left origin); read back
#   wait    <topic> <seconds>           sleep, for scripted deadlines
#   flag    <topic> <caseName> on|off   pin a FeatureFlag (validated against FeatureFlag.swift); before build
#   set-default <topic> <key> <type> <value>   other defaults, remembered for cleanup; before build
#   mark    <topic>                     telemetry counts from here: right before the action under test
#   expect-pixel <topic> <name> [key=value...] [--timeout 10]
#   expect-no-pixel <topic> <name> [--within 3]
#   expect-wide-event <topic> <feature> [--status SUCCESS] [--timeout 10]
#   web     <topic> url | eval '<js>' | navigate <url>   read, or set up, through the AutomationServer (needs --automation)
#   logs    <topic>                     write [VERIFY] lines to log.txt and the app's full log to app.log
#   cleanup <topic>                     app.log + manifest.json, stop the streams, kill the build, delete defaults,
#                                       release the VM, fail while [VERIFY] lines are left
#
# Exit codes: 0 ok · 1 a check failed · 2 error / can't tell (stale build, not ready, dead stream).
# Evidence: ~/.ddg-verify-macos/<topic>/ ($VERIFY_MACOS_HOME overrides the root, locks included; $VERIFY_RUN_DIR the folder)
set -euo pipefail

BUNDLE_ID="com.duckduckgo.macos.browser.debug"
export VERIFY_BUNDLE_ID="$BUNDLE_ID"
# CI by default: it signs with Developer ID and a match profile, which has no device list, so the app runs on any Mac
# or VM. Same .debug bundle id and app groups as Debug, and DEBUG in the app target. Xcode builds Swift packages in
# release under CI: SPM_FORCE_DEBUG=1 (as macos_pr_checks.yml sets it) keeps DEBUG in AppKitExtensions and WideEvent,
# or the app counts as a production build (real pixels, no AutomationServer) and writes no wide event validation log.
# Debug (build --configuration Debug) signs every target, the VPN's system extension included, with the team's
# development profiles: it runs only on a Mac or VM whose Provisioning UDID is registered with the team.
CONFIGURATION="CI"
# The app reads pinned flags (FeatureFlagLocalOverrides) from UserDefaults.appConfiguration: this app group's
# preferences, kept in its group container, not in the $BUNDLE_ID domain.
CONFIG_SUITE="HKE973VLUW.com.duckduckgo.macos.browser.app-configuration.debug"
VERIFY_HOME="${VERIFY_MACOS_HOME:-$HOME/.ddg-verify-macos}"
SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
SKILL_DIR="$(cd "$SCRIPTS_DIR/.." && pwd)"
AX_BIN="$SCRIPTS_DIR/../.bin/ax"
VM_LOCKS="$VERIFY_HOME/.vm-locks"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15)

usage() { sed -n '4,37p' "$0" | sed 's/^# \{0,1\}//'; exit 64; }

command=${1:-}
topic=${2:-}
[[ -n "$command" && "$topic" =~ ^[a-z0-9-]+$ ]] || usage
# shortcut: the app is named "DuckDuckGo - verify-<topic>", and a Debug app named over 35 characters quits at
# launch (callingSymbol() misreads stack lines whose module column is cut at 35); drop the cap once #8345 is in.
if (( ${#topic} > 14 )); then
    echo "topic '$topic' is ${#topic} characters; use 14 at most (a longer app name quits at launch)" >&2; exit 64
fi
shift 2

RUN_DIR="${VERIFY_RUN_DIR:-$VERIFY_HOME/$topic}"
APP_NAME="DuckDuckGo - verify-$topic"
# In a VM every run's app goes to this one path: macOS activates a system extension (the VPN's) only from an app in
# /Applications, and launches a login item (the VPN agent) from the path it was first registered at, which a run's own
# copy must therefore replace. The executable keeps the run's name.
VM_APP="/Applications/DuckDuckGo - verify.app"
mkdir -p "$RUN_DIR" "$VERIFY_HOME"
VM=$(cat "$RUN_DIR/vm" 2>/dev/null || true)

helper() {
    if [[ -n "$VM" ]]; then VERIFY_WIDE_LOG="$RUN_DIR/vm-wide.jsonl" python3 -I "$SCRIPTS_DIR/vhelp.py" "$@"
    else python3 -I "$SCRIPTS_DIR/vhelp.py" "$@"; fi
}
json_get() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2], {"json": json}, {"d": d}))' "$@"; }

# on_target <bash script> [args...]: run the script on this Mac, or in the topic's VM over ssh. Same $1.. either way.
on_target() {
    local script=$1; shift
    if [[ -z "$VM" ]]; then bash -c "$script" verify "$@"; return; fi
    local quoted=""
    (( $# )) && quoted=$(printf '%q ' "$@")
    ssh "${SSH_OPTS[@]}" "$VM" "bash -s -- $quoted" <<< "$script"
}

app_pid() { on_target 'pgrep -f "/Contents/MacOS/$1( |$)" | head -1 || true' "$APP_NAME"; }
# C locale: ps prints lstart in the session's locale (ssh forwards LANG and LC_*), and only en_US matches this format.
epoch_of_pid() { on_target 'export LC_ALL=C; date -j -f "%a %b %d %T %Y" "$(ps -o lstart= -p "$1" | sed "s/^ *//; s/ *$//")" +%s' "$1"; }

# On-screen main windows of a pid; needs neither Accessibility nor Screen Recording.
WINDOW_JS='function run(argv) { ObjC.import("CoreGraphics"); var l = ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionOnScreenOnly, 0)); var n = 0; for (var i = 0; i < l.count; i++) { var w = l.objectAtIndex(i); if (w.objectForKey("kCGWindowOwnerPID").intValue == parseInt(argv[0]) && w.objectForKey("kCGWindowLayer").intValue == 0) n++; } return n; }'
window_count() { on_target 'osascript -l JavaScript -e "$1" "$2" 2>/dev/null || echo 0' "$WINDOW_JS" "$1"; }

# Which DerivedData to build into, and why: $VERIFY_DERIVED_DATA, else <checkout>/.build/DerivedData-verify: this
# checkout's if it exists (a --base worktree has its own), else the main checkout's (worktrees share it, so a
# worktree's first build is incremental). Never Xcode's or another build's: a DerivedData keeps the package manifests
# as first evaluated, so one built without SPM_FORCE_DEBUG=1 (Xcode, a Debug build) keeps AppKitExtensions without
# DEBUG. Only verify.sh builds into this one, always with the flag.
resolve_derived_data() {
    local worktree=$1 main dd=".build/DerivedData-verify"
    if [[ -n "${VERIFY_DERIVED_DATA:-}" ]]; then echo "$VERIFY_DERIVED_DATA	VERIFY_DERIVED_DATA"; return; fi
    if [[ -d "$worktree/$dd" ]]; then echo "$worktree/$dd	this checkout"; return; fi
    main=$(git -C "$worktree" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
    if [[ -n "$main" && "$main" != "$worktree" ]]; then
        if [[ -d "$main/$dd" ]]; then echo "$main/$dd	main checkout $main"; return; fi
        echo "$main/$dd	new in the main checkout (first build is a full build)"; return
    fi
    echo "$worktree/$dd	new (first build is a full build)"
}

# build_tool <name>: compile scripts/<name>.swift to .bin/<name> when the source is newer.
build_tool() {
    local bin="$SKILL_DIR/.bin/$1"
    if [[ ! -x "$bin" || "$SCRIPTS_DIR/$1.swift" -nt "$bin" ]]; then
        mkdir -p "$SKILL_DIR/.bin"
        swiftc -O -suppress-warnings "$SCRIPTS_DIR/$1.swift" -o "$bin"
    fi
}

# Copy ax into the VM when it differs from this Mac's build.
sync_ax() {
    build_tool ax
    local want have
    want=$(shasum -a 256 "$AX_BIN" | cut -d' ' -f1)
    have=$(on_target 'mkdir -p ~/verify; shasum -a 256 ~/verify/ax 2>/dev/null | cut -d" " -f1')
    [[ "$want" == "$have" ]] || scp -q "${SSH_OPTS[@]}" "$AX_BIN" "$VM:verify/ax"
}

ax() {
    build_tool ax
    # ax.swift changed since vm/build shipped it: ship the new binary before using it.
    [[ "$RUN_DIR/ax.synced" -nt "$AX_BIN" ]] || { sync_ax; touch "$RUN_DIR/ax.synced"; }
    on_target 'cd ~/verify 2>/dev/null || true; t=$1; shift; VERIFY_APP="verify-$t" "${AX:-./ax}" "$@"' "$topic" "$@"
}
[[ -z "$VM" ]] && ax() {
    build_tool ax
    if [[ -f "$RUN_DIR/recording.cut" ]] && grep -q "SCREEN UNAVAILABLE:" "$RUN_DIR/recording.cut"; then
        cat "$RUN_DIR/recording.cut"; return 2
    fi
    VERIFY_APP="verify-$topic" "$AX_BIN" "$@"
}

capture_builtin() {
    local output=$1 pid stamp word
    if [[ ! -f "$RUN_DIR/recording.pid" ]]; then
        build_tool capture
        "$SKILL_DIR/.bin/capture" "$(json_get "$RUN_DIR/launch.json" 'd["pid"]')" "$id" "$output"
        return
    fi
    { read -r pid; read -r stamp; read -r word; } < "$RUN_DIR/recording.pid"
    rm -f "$RUN_DIR/.frame.png"
    [[ "$word" == "/.bin/capture" ]] && bash -c "$OURS_SH" verify "$pid" "$stamp" "$word" || return 2
    kill -USR1 "$pid" || return 2
    for _ in $(seq 60); do
        if [[ -s "$RUN_DIR/.frame.png" ]]; then mv "$RUN_DIR/.frame.png" "$output"; return; fi
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    echo "Missing app frame: $(tail -c 300 "$RUN_DIR/recording.log")" >&2
    return 2
}

capture_window() {
    window=$(ax winrect "${display:-main}" capture) || { echo "$window" >&2; exit 2; }
    read -r rect id <<< "$window"
    [[ "$id" =~ ^[0-9]+$ ]] || { echo "No app window ID"; exit 2; }
    export VERIFY_WINDOW_IMAGE="$RUN_DIR/$1"
    if [[ -n "$VM" ]]; then
        on_target 'screencapture -x -o -l"$1" ~/verify/shot.png' "$id"
        scp -q "${SSH_OPTS[@]}" "$VM:verify/shot.png" "$VERIFY_WINDOW_IMAGE"
    else
        if [[ -n "${display:-}" ]]; then
            capture_builtin "$VERIFY_WINDOW_IMAGE" || exit 2
        else
            screencapture -x -o -l"$id" "$VERIFY_WINDOW_IMAGE"
        fi
        current=$(ax winrect "${display:-main}" "$rect") || { echo "$current" >&2; exit 2; }
        [[ "$current" == "$window" ]] || { echo "App window changed before capture"; exit 2; }
    fi
}

# sha256 of the binary and its .debug.dylib, as vhelp hash prints them.
target_hashes() {
    if [[ -z "$VM" ]]; then helper hash "$1" "$1.debug.dylib"; return; fi
    on_target 'cd "$1/Contents/MacOS" && for f in "$2" "$2.debug.dylib"; do printf "%s\t%s\n" "$f" "$(shasum -a 256 "$f" | cut -d" " -f1)"; done' "$VM_APP" "$APP_NAME" \
        | python3 -I -c 'import json,sys; print(json.dumps(dict(l.rstrip("\n").split("\t") for l in sys.stdin if l.strip())))'
}

# A pid file holds the pid, its start time and a word its command contains, one per line: the identity recorded when
# it started. A process is signalled only while all three still match, so a reused pid is never signalled.
IDENTITY_SH='printf "%s\n%s\n%s\n" "$1" "$(ps -o lstart= -p "$1" | xargs)" "$2"'
OURS_SH='[[ -n "$2" && "$(ps -o lstart= -p "$1" 2>/dev/null | xargs)" == "$2" && "$(ps -o command= -p "$1" 2>/dev/null)" == *"$3"* ]]'
record_pid() { bash -c "$IDENTITY_SH" verify "$2" "$3" > "$RUN_DIR/$1"; }   # record_pid <file> <pid> <command word>
pid_of() { head -1 "$RUN_DIR/$1" 2>/dev/null || true; }
kill_pidfile() {
    [[ -f "$RUN_DIR/$1" ]] || return 0
    local pid start word
    { read -r pid; read -r start; read -r word; } < "$RUN_DIR/$1" || true
    if bash -c "$OURS_SH" verify "$pid" "$start" "$word"; then kill "$pid" 2>/dev/null || true
    elif kill -0 "$pid" 2>/dev/null; then echo "not signalled: pid $pid is no longer the process $1 recorded"; fi
    rm -f "$RUN_DIR/$1"
}
# Killing ssh leaves the VM's log stream running: on a pid that's gone it never writes, so never gets SIGPIPE.
PIXEL_STREAM_KILL='pkill -f "^/usr/bin/log stream .*PixelKit" || true'
stop_pixel_stream() { kill_pidfile pixel_stream.pid; [[ -z "$VM" ]] || on_target "$PIXEL_STREAM_KILL" || true; }
stop_stream() { stop_pixel_stream; kill_pidfile wide_stream.pid; kill_pidfile tunnel.pid; }

# Stop the screen recorder with SIGINT, the signal screencapture finalizes the movie on; 1 if it had to be killed.
stop_recorder() {
    kill_pidfile recording_watch.pid
    [[ -f "$RUN_DIR/recording.pid" ]] || return 0
    local pid start word
    { read -r pid; read -r start; read -r word; } < "$RUN_DIR/recording.pid" || true
    rm -f "$RUN_DIR/recording.pid"
    [[ -n "$pid" ]] || return 0
    # On the target, the identity is checked again right before each signal.
    on_target "ours() { $OURS_SH; }"'
               ours "$@" || exit 0; kill -INT "$1" 2>/dev/null
               for _ in $(seq 60); do ours "$@" || exit 0; sleep 0.5; done
               ours "$@" && kill -9 "$1"; exit 1' "$pid" "$start" "$word"
}

# Opens $target_app with the run's launch settings ($language, $locale, $port: null without automation), writes
# launch.json, follows the new process with the pixel stream and waits until it's ready; sets $pid. build and relaunch
# both launch through here. The stream appends, so a mark taken before a relaunch keeps its offset.
launch_app() {
    local launch_args=(-NSConstraintBasedLayoutVisualizeMutuallyExclusiveConstraints YES -SUEnableAutomaticChecks NO
                       -com.apple.CoreData.ConcurrencyDebug 1
                       -AppleLanguages "($language)" -AppleLocale "$locale" -isInternalUser true)
    local install_as=${install_as:-} builtin_display=${builtin_display:-} open_args=() open_env=() launched first predicate ready front
    if [[ "$port" != null ]]; then
        launch_args+=(-automationPort "$port")
        if [[ -n "$builtin_display" ]]; then launch_args+=(-verifyBuiltInDisplay YES); fi
        open_env=(--env "AUTOMATION_TOKEN=$(cat "$RUN_DIR/automation_token")")
    fi
    open_args=(${open_env[@]+"${open_env[@]}"} --args "${launch_args[@]}")
    if [[ -n "$install_as" ]]; then
        launched=$(date +%s)
        helper install "$install_as" "$app" "$builtin_display" "${open_args[@]}"
    else
        [[ -n "$VM" ]] || ax check-launch ${builtin_display:+"$builtin_display"}
        launched=$(on_target 'app=$1; shift; app=${app/#\~/$HOME}; date +%s; open -a "$app" "$@" >&2 || true' \
            "$target_app" "${open_args[@]}")
    fi
    pid=""
    for _ in $(seq 60); do pid=$(app_pid); [[ -n "$pid" ]] && break; sleep 1; done
    local amfi="is the app signed with Developer ID?"
    if [[ "$CONFIGURATION" == Debug ]]; then amfi="is this VM's Provisioning UDID registered with the team?"; fi
    [[ -n "$pid" ]] || { echo "NOT LAUNCHED: no $APP_NAME process after 60 s${VM:+ in $VM (AMFI? $amfi see SKILL.md, Signing)}"; exit 2; }
    first=$launched   # logs read from the run's first launch, so they keep the processes a relaunch replaced
    [[ -f "$RUN_DIR/launch.json" ]] && first=$(json_get "$RUN_DIR/launch.json" 'd.get("first_launched", d["launched"])')
    printf '{"pid": %s, "launched": %s, "first_launched": %s, "language": "%s", "locale": "%s", "internal_user": true, "automation_port": %s, "vm": %s}\n' \
        "$pid" "$launched" "$first" "$language" "$locale" "$port" "$([[ -n "$VM" ]] && echo "\"$VM\"" || echo null)" > "$RUN_DIR/launch.json"

    stop_pixel_stream
    predicate="subsystem == \"PixelKit\" AND processID == $pid"
    if [[ -n "$VM" ]]; then
        nohup ssh "${SSH_OPTS[@]}" "$VM" "/usr/bin/log stream --level debug --style ndjson --predicate $(printf '%q' "$predicate")" \
            >> "$RUN_DIR/pixels.ndjson" 2>"$RUN_DIR/pixel_stream.err" &
        record_pid pixel_stream.pid $! ssh
    else
        nohup /usr/bin/log stream --level debug --style ndjson \
            --predicate "$predicate" >> "$RUN_DIR/pixels.ndjson" 2>"$RUN_DIR/pixel_stream.err" &
        record_pid pixel_stream.pid $! log
    fi

    if [[ "$port" != null ]]; then
        helper ready "$RUN_DIR" 60
    else
        ready=0
        for _ in $(seq 60); do
            # Both reads: right after launch System Events can list a window the AX tree doesn't have yet (seen on a Mac).
            if (( $(window_count "$pid") > 0 )) && ax winrect > /dev/null 2>&1; then ready=1; break; fi
            sleep 1
        done
        if (( ! ready )); then   # a prompt (keychain, notifications) in front of the app blocks its first window
            front=$(on_target 'lsappinfo info -only name "$(lsappinfo front)" | sed -n "1s/^\"\([^\"]*\)\".*/\1/p"')
            echo "NOT READY: no window after 60 s${front:+; $front is in front: answer its prompt (keychain, notifications), then rerun}${VM:+ (see VM-SETUP.md)}"
            exit 2
        fi
        echo "READY window"
    fi
    kill -0 "$(pid_of pixel_stream.pid)" 2>/dev/null || { echo "PIXEL STREAM FAILED: $(head -3 "$RUN_DIR/pixel_stream.err")"; exit 2; }
}

write_app_log() {
    [[ -f "$RUN_DIR/launch.json" ]] || return 0
    local launched size
    launched=$(json_get "$RUN_DIR/launch.json" 'd.get("first_launched", d["launched"])')
    # By process name, not processImagePath: the log keeps the first path it saw for a binary's UUID, and the
    # Debug stub executable keeps its UUID across builds, so a copy at a new path logs under the old one.
    on_target '/usr/bin/log show --start "$(date -r "$1" "+%Y-%m-%d %H:%M:%S")" --style compact --predicate "process == \"$2\""' \
        "$launched" "$APP_NAME" > "$RUN_DIR/app.log.tmp" 2>&1 || true
    size=$(stat -f %z "$RUN_DIR/app.log.tmp")
    if (( size > 5000000 )); then
        { echo "# truncated: kept the last 5 MB of $size bytes"; tail -c 5000000 "$RUN_DIR/app.log.tmp"; } > "$RUN_DIR/app.log"
        rm "$RUN_DIR/app.log.tmp"
    else
        mv "$RUN_DIR/app.log.tmp" "$RUN_DIR/app.log"
    fi
}

# On the target, sets $d to the defaults domain named by $1 (app: the app's own, config: its app-configuration group's).
TARGET_DOMAIN='if [[ $1 == config ]]; then d="$HOME/Library/Group Containers/'"$CONFIG_SUITE"'/Library/Preferences/'"$CONFIG_SUITE"'"
else d='"$BUNDLE_ID"'; fi; shift'

write_default() {  # app|config key type value
    on_target "$TARGET_DOMAIN"'; mkdir -p "$(dirname "$d")"; defaults write "$d" "$1" "-$2" "$3"' "$@"
    grep -qxF "$1 $2" "$RUN_DIR/defaults_written" 2>/dev/null || echo "$1 $2" >> "$RUN_DIR/defaults_written"
}

# The system's DuckDuckGo VPN state (none: never set up here) and the interface the default route uses: utun while the
# VPN carries all traffic. A read of the system, independent of what the app shows.
VPN_STATE='state=$(scutil --nc list | grep "com.duckduckgo.macos.vpn" | grep -oE "\((Connected|Connecting|Disconnected|Disconnecting|Reasserting|Invalid)\)" | head -1 | tr -d "()" | tr "[:upper:]" "[:lower:]")
echo "vpn=${state:-none} route=$(route -n get 1.1.1.1 2>/dev/null | sed -n "s/.*interface: //p")"'

# Resets everything a run can leave in the VM, so each run (both sides of prove --base) starts from the same state:
# the app and recorders, the debug app's data and defaults (pinned flags too), its temp and cache folders, ~/Downloads
# and the pasteboard. The keychain is kept: a staging subscription signed in once stays. So do the VPN's group
# containers: its system extension runs without the app and keeps using them. Then one "check<TAB>what<TAB>ok|fail"
# line per state read back, a "kept<TAB>what" line per thing kept on purpose, and last the macOS version.
# $2 non-empty is a test seam: a file left in Downloads, so a check fails.
# bash, so an unmatched glob is just skipped.
VM_RESET='shopt -s nullglob
for _ in 1 2 3 4 5 6 7 8 9 10; do pkill -f "DuckDuckGo - verify[^/]*\.app/Contents/" || break; sleep 1; done
pkill -9 -f "DuckDuckGo - verify[^/]*\.app/Contents/"
pkill -INT -x screencapture; sleep 1; pkill -9 -x screencapture
'"$PIXEL_STREAM_KILL"'
# ddg-check-pir: a seed registers the PIR agent with launchd, which restarts a killed agent, and its teardown is skipped
# when ssh drops or the run is killed. The VM is reserved, so anything still running from ~/verify is from a dead run.
launchctl bootout "gui/$(id -u)/com.duckduckgo.macos.DBP.backgroundAgent.debug" 2>/dev/null
# The VPN agent, a login item launchd restarts: it would recreate the app groups. The browser starts it again.
launchctl bootout "gui/$(id -u)/com.duckduckgo.macos.vpn.debug" 2>/dev/null
for _ in 1 2 3 4 5; do pkill -f "$HOME/verify/" || break; sleep 1; done
pkill -9 -f "$HOME/verify/"
pkill -f "ddg-extension-update-testing-.*/serve_updates.py"   # the update test server outlives a killed app
cd ~/Library
vpn_groups() { printf "%s\n" "Group Containers/"HKE973VLUW.*network-protection* "Group Containers/"HKE973VLUW.com.ddg.ipc*; }
data() { local t c; t=$(getconf DARWIN_USER_TEMP_DIR) c=$(getconf DARWIN_USER_CACHE_DIR)
    printf "%s\n" "Application Support/$1" "Caches/$1" "Containers/$1" "WebKit/$1" "HTTPStorages/$1" \
        "Saved Application State/$1.savedState" "Group Containers/"HKE973VLUW.* Caches/wide-event-validation-log.jsonl \
        "$t$1" "$t"*"+$1" "$c$1" "$c"*"+$1" \
        "$HOME/Desktop/ddg-extension-update-testing" /tmp/ddg-extension-update-testing-* |   # the update test profile
        grep -vxF -f <(vpn_groups; echo /); }
data "$1" | while IFS= read -r p; do rm -rf "$p" 2>/dev/null; done   # macOS keeps the WebKit T/*+<bundle> folders: emptied
defaults delete "$1" >/dev/null 2>&1; defaults delete com.duckduckgo.wide-pixel.storage >/dev/null 2>&1
rm -f "Preferences/$1.plist" Preferences/com.duckduckgo.wide-pixel.storage.plist
killall -u "$USER" cfprefsd 2>/dev/null; sleep 1
find ~/Downloads -mindepth 1 -delete 2>/dev/null; [[ -n "$2" ]] && touch ~/Downloads/verify-reset-seam
pbcopy < /dev/null
mkdir -p ~/verify; for d in ~/verify/*/ "/Applications/DuckDuckGo - verify"*.app; do rm -rf "$d"; done
[[ -n "$(vpn_groups)" ]] && printf "kept\tthe VPN group containers (%s): its system extension runs without the app\n" \
    "$(vpn_groups | sed "s|.*/HKE973VLUW.||" | paste -sd, - | sed "s/,/, /g")"
check() { local what=$1; shift; if "$@" >/dev/null 2>&1; then printf "check\t%s\tok\n" "$what"; else printf "check\t%s\tfail\n" "$what"; fi; }
none() { while IFS= read -r p; do [[ -e "$p" && ( ! -d "$p" || -n "$(ls -A "$p")" ) ]] && return 1; done; return 0; }
check "app and recorders stopped" eval "! pgrep -f \"DuckDuckGo - verify[^/]*\\.app/Contents/\" && ! pgrep -x screencapture"
check "no verify app in /Applications" eval "! compgen -G \"/Applications/DuckDuckGo - verify*.app\""
check "DuckDuckGo VPN off (a run left it on: turn it off in the app)" \
    eval "! scutil --nc list | grep -qE \"\\((Connected|Connecting)\\).*com\\.duckduckgo\\.macos\\.vpn\""
check "PIR agent stopped" eval "! launchctl print \"gui/\$(id -u)/com.duckduckgo.macos.DBP.backgroundAgent.debug\" && ! pgrep -f \"\$HOME/verify/\""
check "app data and temp files removed" eval "data \"$1\" | none"
check "app defaults and pinned flags removed" eval "! defaults read \"$1\""
check "Downloads empty" eval "[[ -z \"\$(ls -A ~/Downloads)\" ]]"
check "pasteboard empty" eval "[[ -z \"\$(pbpaste)\" ]]"
sw_vers -productVersion'

case "$command" in
vm)
    want=${1:-auto}
    if [[ -n "$VM" ]]; then echo "vm=$VM (already reserved for $topic)"; exit 0; fi
    if [[ "$want" == auto ]]; then read -ra candidates <<< "${VERIFY_VMS:-vm-1 vm-2}"; else candidates=("$want"); fi
    [[ "$want" == auto && -n "${2:-}" ]] && candidates=("$2" "${candidates[@]}")   # prefer: the base run's VM
    mkdir -p "$VM_LOCKS"
    for host in "${candidates[@]}"; do
        lock="$VM_LOCKS/$host"
        if mkdir "$lock" 2>/dev/null; then
            echo "$topic" > "$lock/topic"
            if ssh "${SSH_OPTS[@]}" "$host" true 2>/dev/null; then VM=$host; break; fi
            rm -rf "$lock"
        elif [[ "$(cat "$lock/topic" 2>/dev/null)" == "$topic" ]]; then
            VM=$host; break
        fi
    done
    if [[ -z "$VM" ]]; then
        echo "NO VM FREE: ${candidates[*]} busy or unreachable"
        for host in "${candidates[@]}"; do
            [[ -f "$VM_LOCKS/$host/topic" ]] && echo "  $host: reserved by $(cat "$VM_LOCKS/$host/topic") (stale? cleanup that topic, or remove $VM_LOCKS/$host)"
        done
        exit 2
    fi
    echo "$VM" > "$RUN_DIR/vm"
    out=$(on_target "$VM_RESET" "$BUNDLE_ID" "${VERIFY_DEBUG_BREAK_RESET:-}")
    macos=$(tail -1 <<< "$out")
    helper reset-record "$RUN_DIR" "$VM" <<< "$out"
    printf '{"host": "%s", "macos": "%s"}\n' "$VM" "$macos" > "$RUN_DIR/vm.json"
    sync_ax
    echo "vm=$VM macOS $macos (reset: $(grep -c $'\tok$' <<< "$out") of $(grep -c $'^check\t' <<< "$out") checks ok)"
    ;;
build)
    install_as=""; builtin_display=""
    worktree="."; automation=0; language="en"; locale="en_US"; skip_onboarding=1; launch=1
    if [[ $# -gt 0 && "$1" != --* ]]; then worktree=$1; shift; fi
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --automation) automation=1 ;;
            --install-as) install_as=${2:?--install-as needs a name}; shift ;;
            --built-in) builtin_display=$2; shift ;;
            --language) language=$2; shift ;;
            --locale) locale=$2; shift ;;
            --keep-onboarding) skip_onboarding=0 ;;
            --no-launch) launch=0 ;;
            --configuration) CONFIGURATION=$2; shift ;;
            *) echo "build: unknown option $1"; exit 64 ;;
        esac
        shift
    done
    [[ "$CONFIGURATION" == CI || "$CONFIGURATION" == Debug ]] \
        || { echo "build: --configuration must be CI or Debug, not $CONFIGURATION"; exit 64; }
    if [[ -n "$VM" && -n "$install_as$builtin_display" ]]; then
        echo "--install-as and --built-in require --target mac"; exit 64
    fi
    [[ -z "$install_as" ]] || helper check-stopped "$CONFIGURATION" "$install_as"
    worktree=$(cd "$worktree" && pwd)
    resolved=$(resolve_derived_data "$worktree")
    DERIVED_DATA=${resolved%%	*}
    echo "DerivedData: $DERIVED_DATA (${resolved#*	})"
    pid=$(app_pid)
    if [[ -n "$pid" ]]; then
        [[ -z "$install_as" ]] || { echo "Quit $APP_NAME before continuing." >&2; exit 2; }
        on_target 'kill "$1"' "$pid"
        sleep 1
    fi
    stop_stream
    rm -f "$RUN_DIR"/{launch.json,mark.json,pixels.ndjson,pixels.json,vm-wide.jsonl,wide-events.json,pixel_stream.err}
    # One build at a time: parallel topics share DerivedData. Only the drive in the VMs runs in parallel.
    build_lock="$VERIFY_HOME/.build-lock"
    for i in $(seq 1800); do
        mkdir "$build_lock" 2>/dev/null && break
        holder=$(cat "$build_lock/pid" 2>/dev/null || true)
        [[ -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null && rm -rf "$build_lock" && continue
        (( i == 1 )) && echo "waiting for another verify build ($(cat "$build_lock/topic" 2>/dev/null || echo ?))"
        sleep 1
    done
    echo $$ > "$build_lock/pid"; echo "$topic" > "$build_lock/topic"
    build_start=$(date +%s)
    # The macOS project, as CI builds it: the workspace adds the iOS project, whose private packages macOS doesn't need.
    xcb() { (cd "$worktree" && SPM_FORCE_DEBUG=1 xcodebuild -project macOS/DuckDuckGo-macOS.xcodeproj -scheme "macOS Browser" \
                -derivedDataPath "$DERIVED_DATA" "$@"); }
    # DEPLOYMENT_LOCATION=NO: a LocalOverrides.xcconfig that installs into /Applications/DEBUG leaves only a symlink here.
    build_args=(-configuration "$CONFIGURATION" -destination "platform=macOS" -skipPackagePluginValidation -skipMacroValidation
                -skipPackageUpdates DEPLOYMENT_LOCATION=NO "PRODUCT_NAME_PREFIX=$APP_NAME" build)
    # Lets Xcode fetch a development profile it doesn't have yet.
    if [[ "$CONFIGURATION" == Debug ]]; then build_args=(-allowProvisioningUpdates "${build_args[@]}"); fi
    log="$RUN_DIR/build.log"
    if ! xcb "${build_args[@]}" > "$log" 2>&1; then
        ok=0
        # -skipPackageUpdates fetches nothing, so a pin the SwiftPM cache lacks (a new DerivedData, a bumped
        # dependency) fails until the packages are resolved once.
        if grep -q "Could not resolve package dependencies" "$log"; then
            echo "resolving packages"
            log="$RUN_DIR/resolve.log"
            if xcb -resolvePackageDependencies > "$log" 2>&1; then
                log="$RUN_DIR/build.log"
                xcb "${build_args[@]}" > "$log" 2>&1 && ok=1
            fi
        fi
        if (( ! ok )); then
            rm -rf "$build_lock"
            grep -m1 -E "error:" "$log" || tail -20 "$log"
            exit 1
        fi
    fi
    app="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"
    # The VPN agent's script phase copies the system extension into it on every build, and Xcode doesn't re-sign the
    # agent when only that changed. Building the login items from scratch signs them again.
    if [[ -d "$app" ]] && ! codesign --verify --deep --strict "$app" > /dev/null 2>&1; then
        echo "rebuilding the login items (their signature no longer matches their contents)"
        for item in "$app"/Contents/Library/LoginItems/*.app; do
            rm -rf "$DERIVED_DATA/Build/Products/$CONFIGURATION/$(basename "$item")"
        done
        if ! xcb "${build_args[@]}" > "$RUN_DIR/rebuild.log" 2>&1; then
            rm -rf "$build_lock"; grep -m1 -E "error:" "$RUN_DIR/rebuild.log" || tail -20 "$RUN_DIR/rebuild.log"; exit 1
        fi
        if ! seal=$(codesign --verify --deep --strict "$app" 2>&1); then
            rm -rf "$build_lock"; echo "BROKEN SIGNATURE after rebuilding the login items: $(tail -2 <<< "$seal")"; exit 2
        fi
    fi
    build_end=$(date +%s)
    rm -rf "$build_lock"
    # The app counts as a production build (LetsMove, real pixels, no AutomationServer) when AppKitExtensions misses
    # DEBUG. Read from the compile commands, so only a build that compiled it can tell.
    if grep -E -- '/swiftc .*-module-name AppKitExtensions ' "$RUN_DIR/build.log" | grep -qv -- '-DDEBUG'; then
        echo "PACKAGES NOT DEBUG: AppKitExtensions compiled without DEBUG (manifest evaluated without SPM_FORCE_DEBUG=1)."
        echo "  Build into a DerivedData only verify.sh uses: remove $DERIVED_DATA and build again."
        exit 2
    fi
    exe="$app/Contents/MacOS/$APP_NAME"
    [[ -x "$exe" ]] || { echo "BUILD PRODUCT MISSING: $exe"; exit 2; }
    # A build stopped halfway can leave an empty compiled asset catalog that later incremental builds reuse;
    # the app then traps at launch looking up a color (ThemeStyle). Seen at 512 bytes; a real one is MBs.
    car_size=$(stat -f %z "$app/Contents/Resources/Assets.car" 2>/dev/null || echo 0)
    if (( car_size < 1000000 )); then
        echo "BROKEN BUILD PRODUCT: Assets.car is $car_size bytes (a build stopped halfway?)."
        echo "  Remove the app target's assetcatalog_output under $DERIVED_DATA/Build/Intermediates.noindex and build again."
        exit 2
    fi
    source_json=$(helper fingerprint "$worktree")
    hashes_json=$(helper hash "$exe" "$exe.debug.dylib")
    printf '{"worktree": "%s", "configuration": "%s", "build_start": %s, "build_end": %s, "derived_data": "%s", "app": "%s", "source": %s, "hashes": %s}\n' \
        "$worktree" "$CONFIGURATION" "$build_start" "$build_end" "$DERIVED_DATA" "$app" "$source_json" "$hashes_json" \
        > "$RUN_DIR/build.json"
    (( launch )) || { echo "built $app"; exit 0; }

    target_app="$app"
    if [[ -n "$VM" && "$CONFIGURATION" == Debug ]]; then
        udid=$(on_target 'system_profiler SPHardwareDataType' | awk -F': ' '/Provisioning UDID/ {print $2}')
        if ! missing=$(helper profiles "$app" "$udid"); then
            echo "PROFILE WITHOUT THIS VM ($VM): $missing"
            echo "  Register the VM with the team, then move those profiles out of"
            echo "  ~/Library/Developer/Xcode/UserData/Provisioning Profiles and build again (VM-SETUP.md step 7)."
            exit 2
        fi
    fi
    if [[ -n "$VM" ]]; then
        # tar, not scp -r: scp follows the frameworks' symlinks and breaks the signature.
        on_target 'rm -rf "$1"' "$VM_APP"
        (cd "$(dirname "$app")" && tar -cf - -s ",^$APP_NAME.app,${VM_APP##*/}," "$APP_NAME.app") \
            | ssh "${SSH_OPTS[@]}" "$VM" "cd /Applications && tar -xf -" \
            || { echo "COPY FAILED: $VM"; exit 2; }
        copied=$(target_hashes | python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin), sort_keys=True))')
        built=$(python3 -I -c 'import json,sys; print(json.dumps(json.loads(sys.argv[1]), sort_keys=True))' "$hashes_json")
        [[ "$copied" == "$built" ]] || { echo "COPY MISMATCH: the app in $VM differs from the build"; exit 2; }
        target_app="$VM_APP"
        sync_ax
    fi

    port=null
    if (( automation )); then
        port=$(( 20000 + $(printf '%s' "$topic" | cksum | cut -d' ' -f1) % 1000 ))
        (umask 077; openssl rand -hex 16 > "$RUN_DIR/automation_token")
    fi
    if [[ -n "$VM" ]]; then   # neither follows a process, so a relaunch keeps them
        nohup ssh "${SSH_OPTS[@]}" "$VM" "tail -n +1 -F ~/Library/Caches/wide-event-validation-log.jsonl" \
            > "$RUN_DIR/vm-wide.jsonl" 2>/dev/null &
        record_pid wide_stream.pid $! ssh
        if (( automation )); then
            nohup ssh "${SSH_OPTS[@]}" -N -o ExitOnForwardFailure=yes -L "$port:localhost:$port" "$VM" >/dev/null 2>&1 &
            record_pid tunnel.pid $! ssh
        fi
    fi
    launch_app
    if [[ -n "$VM" ]] && (( skip_onboarding )); then
        # A press right after launch can land too early, and a background app gets no key events: bring the app
        # to the front, press, and confirm a regular tab replaced the onboarding one before going on.
        skipped=0
        for _ in 1 2 3 4 5; do
            ax activate >/dev/null 2>&1 || true
            ax press MainMenu.skipOnboarding >/dev/null 2>&1 || true
            sleep 2
            tabs=$(ax dump 8 | grep 'id=TabBarViewItem title=' || true)
            if [[ -n "$tabs" && "$tabs" != *'title="Welcome"'* && "$(ax front)" == yes ]]; then skipped=1; break; fi
        done
        (( skipped )) || { echo "ONBOARDING NOT SKIPPED: no regular tab, a Welcome tab left, or the app isn't frontmost"; exit 2; }
        echo "onboarding skipped"
    fi
    if [[ -n "$VM" && "$CONFIGURATION" == Debug ]]; then
        # After a CI run, the VPN agent's login item still carries the CI agent's launch constraint, so launchd refuses
        # this build's agent (VM log: "Launch Constraint Violation") and the VPN stays at Connecting. The item is
        # dropped only after the second failed spawn; the job booted out then, the app's next registration (when the
        # VPN is turned on) makes a new item for this build's agent.
        agent=$(on_target 'scutil --nc list | grep -q "com\.duckduckgo\.macos\.vpn" || { echo none; exit; }
            job="gui/$(id -u)/com.duckduckgo.macos.vpn.debug"
            for i in $(seq 40); do
                p=$(launchctl print "$job" 2>/dev/null)
                [[ -z "$p" ]] && (( i > 20 )) && { echo none; exit; }
                [[ "$p" == *"job state = running"* ]] && { echo running; exit; }
                runs=$(sed -n "s/^[[:space:]]*runs = //p" <<< "$p")
                if [[ "$p" == *"job state = spawn failed"* ]] && (( ${runs:-0} >= 2 )); then
                    launchctl bootout "$job"; echo booted-out; exit
                fi
                sleep 1
            done; echo none')
        [[ "$agent" == booted-out ]] && echo "VPN agent booted out: registered under another build's signature"
    fi
    echo "pid=$pid language=$language locale=$locale automation=$automation${VM:+ vm=$VM}"
    ;;
vpn)
    on_target "$VPN_STATE"
    ;;
relaunch)
    force=0
    case "${1:-}" in --force) force=1 ;; "") ;; *) echo "relaunch: [--force]"; exit 64 ;; esac
    [[ -f "$RUN_DIR/launch.json" ]] || { echo "NO LAUNCH: run verify.sh build first"; exit 2; }
    old=$(app_pid); [[ -n "$old" ]] || { echo "NOT RUNNING: $APP_NAME${VM:+ in $VM}"; exit 2; }
    how="DuckDuckGo > Quit"; (( force )) && how="SIGKILL"
    # The menu item, not Cmd+Q: a pressed Cmd+Q only quits when held (Warn Before Quitting).
    if (( force )); then on_target 'kill -9 "$1"' "$old"; out=""
    else out=$(ax press terminate: 2>&1) || { echo "NOT QUIT: DuckDuckGo > Quit not pressed: $out"; exit 2; }; fi
    for _ in $(seq 30); do [[ -z "$(app_pid)" ]] && break; sleep 1; done
    [[ -z "$(app_pid)" ]] || { echo "NOT QUIT: $APP_NAME still running 30 s after $how${out:+ ($out)}"; exit 2; }
    # The same build and launch settings; the app's data is never touched.
    target_app=$(json_get "$RUN_DIR/build.json" 'd["app"]')
    [[ -n "$VM" ]] && target_app="$VM_APP"
    CONFIGURATION=$(json_get "$RUN_DIR/build.json" 'd.get("configuration", "CI")')
    language=$(json_get "$RUN_DIR/launch.json" 'd["language"]')
    locale=$(json_get "$RUN_DIR/launch.json" 'd["locale"]')
    port=$(json_get "$RUN_DIR/launch.json" 'json.dumps(d["automation_port"])')
    launch_app
    echo "relaunched pid=$pid old=$old quit=$how"
    ;;
doctor)
    [[ -f "$RUN_DIR/build.json" ]] || { echo "NO BUILD: run verify.sh build first"; exit 2; }
    pid=$(app_pid)
    [[ -n "$pid" ]] || { echo "NOT RUNNING: $APP_NAME${VM:+ in $VM}"; exit 2; }
    worktree=$(json_get "$RUN_DIR/build.json" 'd["worktree"]')
    exe="$(json_get "$RUN_DIR/build.json" 'd["app"]')/Contents/MacOS/$APP_NAME"
    [[ -z "$VM" ]] && exe=$(ps -o comm= -p "$pid")
    want_source=$(json_get "$RUN_DIR/build.json" 'd["source"]["stamp"]')
    have_source=$(helper fingerprint "$worktree" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["stamp"])')
    want_hashes=$(json_get "$RUN_DIR/build.json" 'json.dumps(d["hashes"], sort_keys=True)')
    have_hashes=$(target_hashes "$exe" | python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin), sort_keys=True))')
    # The process must have started after the build (on this Mac) or after this build's launch (VM clock).
    if [[ -n "$VM" ]]; then since=$(json_get "$RUN_DIR/launch.json" 'd["launched"]'); else since=$(json_get "$RUN_DIR/build.json" 'd["build_end"]'); fi
    started=$(epoch_of_pid "$pid")
    verify_lines=$(grep -a -c "\[VERIFY\]" "$exe.debug.dylib" || true)
    echo "pid=$pid started=$started since=$since verify_strings=$verify_lines${VM:+ vm=$VM}"
    echo "running_hashes=$have_hashes"
    [[ "$have_source" == "$want_source" ]] || { echo "STALE SOURCE: the worktree changed since the build; rebuild"; exit 2; }
    [[ "$have_hashes" == "$want_hashes" && "$have_hashes" != *null* ]] || { echo "REBUILT: the binaries changed since this build (Xcode?); rebuild"; exit 2; }
    (( started >= since - 1 )) || { echo "OLD PROCESS: started before this build's launch; rebuild"; exit 2; }
    echo "OK"
    ;;
ax)
    ax "$@"
    ;;
shot)
    name=${1:?shot needs a name}
    display=${2:-}
    build_tool shrink
    shot="$RUN_DIR/$name.png"
    if [[ -n "$VM" ]]; then
        capture_window "$name.png"
    elif [[ -n "$display" ]]; then
        trap 'rm -f "$RUN_DIR/.window.png" "$RUN_DIR/.shot.png"' EXIT
        capture_window ".window.png"
        capture_builtin "$RUN_DIR/.shot.png" || exit 2
        current=$(ax winrect "$display" capture) || { echo "$current" >&2; exit 2; }
        [[ "$current" == "$window" ]] || { echo "App window changed before capture"; exit 2; }
        shot="$RUN_DIR/.shot.png"
    else
        capture_window ".window.png"
        trap 'rm -f "$VERIFY_WINDOW_IMAGE"' EXIT
        screencapture -x -R"$rect" "$shot"
    fi
    "$SKILL_DIR/.bin/shrink" "$shot" || { rm -f "$shot"; exit 2; }
    if [[ -n "$display" ]]; then mv "$shot" "$RUN_DIR/$name.png"; fi
    echo "$RUN_DIR/$name.png"
    ;;
record)
    # In a VM its whole screen: nothing on it is the engineer's. On this Mac only the app's window, like shot.
    mov="$RUN_DIR/recording.mov"; [[ -n "$VM" ]] && mov="verify/recording.mov"
    [[ -n "${VERIFY_DEBUG_BREAK_RECORDING:-}" ]] && mov="/nonexistent/recording.mov"   # test seam: a recording that fails
    case "${1:-}" in
    start)
        [[ -f "$RUN_DIR/recording.pid" ]] && { echo "ALREADY RECORDING"; exit 2; }
        rm -f "$RUN_DIR"/recording.{mov,mp4,log,cut}
        if [[ -n "$VM" ]]; then
            ax winrect main > /dev/null || { echo "No visible app window on the VM display"; exit 2; }
            on_target 'rm -f ~/verify/recording.*; cd ~; nohup screencapture -v -x "$1" > verify/recording.log 2>&1 &
                       set -- $! screencapture; '"$IDENTITY_SH" "$mov" > "$RUN_DIR/recording.pid"
        else
            display=${2:-}
            capture_window ".recording-window.png"
            if [[ -n "$display" ]]; then
                build_tool capture
                owner=$(json_get "$RUN_DIR/launch.json" 'd["pid"]')
                nohup "$SKILL_DIR/.bin/capture" "$owner" "$id" "$mov" </dev/null > "$RUN_DIR/recording.log" 2>&1 &
                recorder=$!; record_pid recording.pid "$recorder" "/.bin/capture"
            else
                nohup screencapture -v -x -R"$rect" "$mov" > "$RUN_DIR/recording.log" 2>&1 &
                recorder=$!; record_pid recording.pid "$recorder" screencapture
            fi
            # Stop when the app leaves the front or its window leaves the recorded rectangle (moved, resized, closed):
            # either way whatever is behind could show. stop then trims the movie to the last moment all was well.
            (
                start=$(date +%s); last=$start
                while kill -0 "$recorder" 2>/dev/null; do
                    why=
                    if ! current=$(ax winrect "${display:-main}" "$rect" 2>/dev/null); then
                        why="${current:-cannot read the app windows}"
                    elif [[ -z "$display" && "$current" != "$window" ]]; then
                        why="the app's window moved, resized or closed"
                    fi
                    if [[ -z "$why" ]]; then last=$(date +%s)
                    else
                        echo "$(( last - start - 2 )) $why" > "$RUN_DIR/recording.cut"
                        if [[ -f "$RUN_DIR/recording.pid" ]]; then
                            { read -r pid; read -r stamp; read -r word; } < "$RUN_DIR/recording.pid"
                            if [[ "$pid" == "$recorder" ]] && bash -c "$OURS_SH" verify "$pid" "$stamp" "$word"; then
                                kill -INT "$pid"
                            fi
                        fi
                        break
                    fi
                    sleep 0.25
                done
            ) < /dev/null > /dev/null 2>&1 &
            record_pid recording_watch.pid $! verify.sh
        fi
        sleep 1
        pid=$(pid_of recording.pid)
        if [[ -z "$pid" ]] || ! on_target 'kill -0 "$1" 2>/dev/null' "$pid"; then
            stop_recorder > /dev/null 2>&1 || true
            [[ -z "$VM" ]] || scp -q "${SSH_OPTS[@]}" "$VM:verify/recording.log" "$RUN_DIR/recording.log" 2>/dev/null || true
            if [[ -f "$RUN_DIR/recording.cut" ]]; then read -r _ why < "$RUN_DIR/recording.cut"; echo "CUT at the start: $why"
            else echo "RECORDER EXITED: $(tail -c 300 "$RUN_DIR/recording.log" 2>/dev/null)"; fi
            exit 2
        fi
        if [[ -n "${display:-}" ]]; then
            for _ in $(seq 60); do
                grep -qx started "$RUN_DIR/recording.log" && break
                kill -0 "$pid" 2>/dev/null || break
                sleep 1
            done
            if ! grep -qx started "$RUN_DIR/recording.log"; then
                stop_recorder || true
                echo "RECORDER NOT READY: $(tail -c 300 "$RUN_DIR/recording.log")"
                exit 2
            fi
        fi
        echo "recording${VM:+ in $VM}"
        ;;
    stop)
        [[ -f "$RUN_DIR/recording.pid" ]] || { echo "NOT RECORDING"; exit 2; }
        frame=no
        if [[ -z "$VM" ]]; then
            export VERIFY_WINDOW_IMAGE="$RUN_DIR/.recording-window.png"
            trap 'rm -f "$VERIFY_WINDOW_IMAGE"' EXIT
            frame=yes
        fi
        filtered=$(sed -n '3p' "$RUN_DIR/recording.pid")
        stop_recorder || { echo "the recorder did not stop within 30 s and was killed"; exit 2; }
        if [[ "$filtered" == "/.bin/capture" && ! -f "$RUN_DIR/recording.cut" ]] && ! grep -qx finished "$RUN_DIR/recording.log"; then
            echo "INCOMPLETE RECORDING: $(tail -c 300 "$RUN_DIR/recording.log")"
            exit 2
        fi
        if [[ -n "$VM" ]]; then
            scp -q "${SSH_OPTS[@]}" "$VM:verify/recording.log" "$RUN_DIR/recording.log" 2>/dev/null || true
            scp -q "${SSH_OPTS[@]}" "$VM:$mov" "$RUN_DIR/recording.mov" 2>/dev/null || true
            on_target 'rm -f ~/verify/recording.*'
            mov="$RUN_DIR/recording.mov"
        fi
        trim=()
        if [[ -f "$RUN_DIR/recording.cut" ]]; then
            read -r cut why < "$RUN_DIR/recording.cut"
            echo "CUT: $why"
            # The cut keeps only whole seconds before it, minus the margin: nothing left means no movie, not a broken one.
            (( cut > 0 )) || { rm -f "$mov"; echo "No whole second could be kept; no movie"; exit 1; }
            trim=("$cut")
        fi
        [[ -s "$mov" ]] || { echo "NO MOVIE: the recorder wrote nothing: $(tail -c 300 "$RUN_DIR/recording.log" 2>/dev/null)"; exit 2; }
        # Small enough to upload (see shrink.swift), and read through AVFoundation, which proves it plays.
        build_tool shrink
        if ! err=$("$SKILL_DIR/.bin/shrink" "$mov" "$RUN_DIR/recording.mp4" ${trim[@]+"${trim[@]}"} 2>&1); then
            rm -f "$RUN_DIR/recording.mp4"
            echo "UNPLAYABLE: AVFoundation can't re-encode the movie: $(tail -c 300 <<< "$err")"
            exit 2
        fi
        rm -f "$mov"
        seconds=$(avmediainfo "$RUN_DIR/recording.mp4" --brief 2>/dev/null | sed -n 's/^Duration: \([0-9.]*\) seconds.*/\1/p')
        [[ -n "$seconds" ]] || { echo "UNPLAYABLE: recording.mp4 has no duration"; exit 2; }
        echo "recording.mp4 seconds=$seconds bytes=$(stat -f %z "$RUN_DIR/recording.mp4") app-frame=$frame"
        if [[ -f "$RUN_DIR/recording.cut" ]]; then exit 1; fi
        ;;
    *) echo "record: start or stop"; exit 64 ;;
    esac
    ;;
appearance)
    want=${1:?appearance needs light, dark or restore}
    [[ "$want" =~ ^(light|dark|restore)$ ]] || { echo "appearance: light, dark or restore"; exit 64; }
    if [[ -n "$VM" ]]; then
        # Nothing in a VM is the engineer's: the whole system, and its default is light.
        [[ "$want" == restore ]] && want=light
        now=$(ax appearance "$want") || { echo "$now"; exit 2; }
        echo "appearance=$now (system)"
    else
        # This Mac's system setting is the engineer's: never touched. The Debug app's theme, with its earlier value kept
        # in a marker until restore, so a run killed before its undo is put back by the next run's restore.
        key=com.duckduckgo.macos.currentThemeNameKey; marker="$VERIFY_HOME/.mac-appearance"
        if [[ "$want" == restore ]]; then
            if [[ -f "$marker" ]]; then
                was=$(cat "$marker")
                if [[ "$was" == unset ]]; then defaults delete "$BUNDLE_ID" "$key" 2>/dev/null || true
                else defaults write "$BUNDLE_ID" "$key" -string "$was"; fi
                rm "$marker"
            fi
        else
            [[ -f "$marker" ]] || { defaults read "$BUNDLE_ID" "$key" 2>/dev/null || echo unset; } > "$marker"
            defaults write "$BUNDLE_ID" "$key" -string "$want"
        fi
        now=$(defaults read "$BUNDLE_ID" "$key" 2>/dev/null || echo unset)
        echo "appearance=$now (app setting)"
    fi
    [[ "$want" == restore || "$now" == "$want" ]] || { echo "APPEARANCE NOT SET: wanted $want, read back $now"; exit 2; }
    ;;
window)
    if [[ ${1:-} == built-in ]]; then
        [[ -z "$VM" ]] || { echo "Built-in display requires --target mac" >&2; exit 2; }
        ax setwin built-in "$2"
        sleep 0.5
        ax check-built-in "$2"
        now=$(ax winrect "$2") || { echo "$now" >&2; exit 2; }
        echo "window=$now"
        exit 0
    fi
    (( $# == 4 )) || { echo "window: x y w h"; exit 64; }
    out=$(ax setwin "$@") || echo "$out"   # the read-back decides
    sleep 0.5
    now=$(ax winrect)
    echo "window=$now"
    [[ "$now" == "$1,$2,$3,$4" ]] || { echo "WINDOW NOT SET: wanted $1,$2,$3,$4, read back $now"; exit 2; }
    ;;
wait)
    sleep "${1:?wait needs seconds}"
    ;;
flag)
    name=${1:?flag needs a FeatureFlag case name}; state=${2:?on or off}
    [[ "$state" == on || "$state" == off ]] || { echo "flag: on or off"; exit 64; }
    worktree=$(cd "${VERIFY_WORKTREE:-.}" && pwd)
    if ! key=$(helper flag "$worktree" "$name"); then echo "$key"; exit 2; fi
    [[ "$state" == on ]] && value=true || value=false
    write_default config "$key" bool "$value"
    { grep -v "^$name=" "$RUN_DIR/flags" 2>/dev/null || true; echo "$name=$state"; } > "$RUN_DIR/flags.tmp"
    mv "$RUN_DIR/flags.tmp" "$RUN_DIR/flags"
    echo "pinned $name $state ($key)${VM:+ in $VM}"
    ;;
reset)
    [[ -z "$VM" ]] || { echo "reset: this Mac only; vm resets the VM when it reserves it"; exit 64; }
    helper reset "${1:?reset: begin or end}" "$RUN_DIR" "$VERIFY_HOME" "$APP_NAME"
    ;;
set-default)
    key=${1:?key}; type=${2:?type, e.g. bool}; value=${3:?value}
    write_default app "$key" "$type" "$value"
    echo "wrote $key${VM:+ in $VM}"
    ;;
mark)
    helper mark "$RUN_DIR"
    ;;
expect-pixel)
    helper expect-pixel "$RUN_DIR" "$@"
    ;;
expect-no-pixel)
    helper expect-no-pixel "$RUN_DIR" "$@"
    ;;
expect-wide-event)
    helper expect-wide-event "$RUN_DIR" "$@"
    ;;
web)
    # Like ax: nothing is read or set up while the app isn't running and in front.
    front=$(ax front || true); [[ "$front" == yes ]] || { echo "${front/#no/NOT FRONTMOST: nothing read or done}"; exit 2; }
    helper web "$RUN_DIR" "$@"
    ;;
logs)
    [[ -f "$RUN_DIR/launch.json" ]] || { echo "NO LAUNCH: run verify.sh build first"; exit 2; }
    # A run launched in a VM keeps its logs there: after cleanup released the VM, reading here would overwrite them.
    if [[ -z "$VM" && "$(json_get "$RUN_DIR/launch.json" 'd.get("vm")')" != None ]]; then
        echo "VM RELEASED: this run's logs were written by cleanup; run logs before cleanup"; exit 2
    fi
    launched=$(json_get "$RUN_DIR/launch.json" 'd.get("first_launched", d["launched"])')
    on_target '/usr/bin/log show --start "$(date -r "$1" "+%Y-%m-%d %H:%M:%S")" --predicate "process == \"$2\" AND eventMessage CONTAINS \"[VERIFY]\"" --style compact' \
        "$launched" "$APP_NAME" > "$RUN_DIR/log.txt" 2>&1
    write_app_log
    echo "VERIFY lines: $(grep -c "\[VERIFY\]" "$RUN_DIR/log.txt" || true) · app.log: $(wc -l < "$RUN_DIR/app.log" | tr -d ' ') lines"
    tail -20 "$RUN_DIR/log.txt"
    ;;
cleanup)
    stop_recorder > /dev/null 2>&1 || true   # still running only when the harness died before stopping it
    rm -f "$RUN_DIR"/.{window,recording-window}.png
    write_app_log
    helper manifest "$RUN_DIR" "$SKILL_DIR" "$topic" > /dev/null || echo "MANIFEST FAILED"
    stop_stream
    pid=$(app_pid)
    if [[ -n "$pid" && -f "$RUN_DIR/launch.json" && "$pid" == "$(json_get "$RUN_DIR/launch.json" 'd["pid"]')" ]]; then
        on_target 'kill "$1"' "$pid"
        echo "killed $pid${VM:+ in $VM}"
    fi
    if [[ -f "$RUN_DIR/defaults_written" ]]; then
        while read -r where key; do
            on_target "$TARGET_DOMAIN"'; defaults delete "$d" "$1" 2>/dev/null' "$where" "$key" && echo "deleted default $key"
        done < "$RUN_DIR/defaults_written"
        rm "$RUN_DIR/defaults_written"
    fi
    rm -f "$RUN_DIR/automation_token" "$RUN_DIR/flags"
    vpn_left=""
    if [[ -n "$VM" ]]; then
        state=$(on_target "$VPN_STATE")
        [[ "$state" == vpn=connect* ]] && vpn_left="VPN LEFT ON in $VM ($state): a proof that turns it on turns it off at the end"
        [[ "$(cat "$VM_LOCKS/$VM/topic" 2>/dev/null)" == "$topic" ]] && rm -rf "$VM_LOCKS/$VM"
        rm -f "$RUN_DIR/vm"
        echo "released $VM"
    fi
    if [[ -f "$RUN_DIR/build.json" ]]; then
        worktree=$(json_get "$RUN_DIR/build.json" 'd["worktree"]')
        # This skill's own files mention the tag; only the app's code matters here.
        leftovers=$(git -C "$worktree" grep -n "\[VERIFY\]" -- . ':(exclude).claude' ':(exclude).agents' || true)
        if [[ -n "$leftovers" ]]; then echo "[VERIFY] lines left:"; echo "$leftovers"; exit 1; fi
    fi
    echo "evidence: $RUN_DIR"
    [[ -z "$vpn_left" ]] || { echo "$vpn_left"; exit 1; }
    ;;
*)
    usage
    ;;
esac
