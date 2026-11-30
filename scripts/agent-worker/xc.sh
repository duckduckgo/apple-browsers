#!/usr/bin/env bash
# The agent's build, test and lint commands, so it can check its change and fix it as it goes. The agent may
# only run this script, not xcodebuild or a shell directly. Output is trimmed to what the agent needs
#
# Usage (from the checkout):
#   xc.sh build [ios|macos]          Build for testing. The platform defaults to the one the change touches
#   xc.sh test [ios|macos] <test>... Run the named tests, in xcodebuild -only-testing form
#   xc.sh lint                       SwiftLint --strict on the changed Swift files
#   xc.sh mv <from> <to>             Move or rename a file in the checkout
#   xc.sh rm <path>...               Delete files in the checkout
#
# Env: DEST (iOS Simulator destination), PACKAGES (cloned source packages dir), XC_DERIVED (derived data dir,
# outside the checkout so build products never go into the patch), XC_LOGS (where full logs go). The result of the
# last build and test goes to $XC_LOGS/status, which the worker reads to decide between a PR and Needs attention

set -uo pipefail
cmd=${1:-}
shift || true

# A path inside the checkout or a worktree, or an error, so mv and rm can't touch anything else. The root is the
# repo's top level, which must be the checkout or under XC_WORKTREES, and its .git, .claude and .agents are off limits,
# since they hold git config and the scripts the agent runs
inside() {
  local root abs ok=""
  root=$(git rev-parse --show-toplevel 2> /dev/null) && root=$(cd "$root" && pwd -P) ||
    { echo "run xc mv and rm from the checkout or a worktree"; exit 2; }
  for allowed in ${XC_CHECKOUT:+"$XC_CHECKOUT"} ${XC_WORKTREES:+"$XC_WORKTREES"}; do
    allowed=$(cd "$allowed" 2> /dev/null && pwd -P) || continue
    [[ $root == "$allowed" || $root == "$allowed"/* ]] && ok=1
  done
  [[ -z ${XC_CHECKOUT:-} || -n $ok ]] || { echo "run xc mv and rm from the checkout or a worktree"; exit 2; }
  abs=$(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$1")
  [[ $abs == "$root"/* ]] || { echo "$1 is outside the checkout"; exit 2; }
  # Lowercased, since macOS disks ignore case and .GIT/config is .git/config there
  case $(printf '%s' "${abs#"$root"/}" | tr '[:upper:]' '[:lower:]') in
    .git | .git/* | .claude | .claude/* | .agents | .agents/*) echo "$1 is in .git, .claude or .agents, which xc can't change"; exit 2 ;;
  esac
  echo "$abs"
}

case $cmd in
  mv)
    [[ $# == 2 ]] || { echo "Usage: xc mv <from> <to>"; exit 2; }
    from=$(inside "$1") || { echo "$from"; exit 2; }
    to=$(inside "$2") || { echo "$to"; exit 2; }
    mkdir -p "$(dirname "$to")" && mv "$from" "$to" && echo "moved $1 to $2"
    exit $?
    ;;
  rm)
    [[ $# -gt 0 ]] || { echo "Usage: xc rm <path>..."; exit 2; }
    for f in "$@"; do
      abs=$(inside "$f") || { echo "$abs"; exit 2; }
      [[ -f $abs ]] || { echo "$f isn't a file"; exit 2; }
      rm "$abs" && echo "deleted $f"
    done
    # Drop directories the deletes left empty
    find . -path ./.git -prune -o -type d -empty -print 2>/dev/null | grep -v '^\./\.git' | xargs -r rmdir 2>/dev/null
    exit 0
    ;;
esac

platform=""
if [[ ${1:-} == ios || ${1:-} == macos ]]; then platform=$1; shift; fi
if [[ -z $platform ]]; then
  changed=$(git status --porcelain | cut -c4-)
  if grep -q '^macOS/' <<< "$changed" && ! grep -q '^iOS/' <<< "$changed"; then platform=macos; else platform=ios; fi
fi
if [[ $platform == ios ]]; then
  build=(-scheme 'iOS Browser' -destination "$DEST")
else
  # No signing assets on this runner, so macOS builds skip signing, like the repo's other non-release checks
  build=(-scheme 'macOS Browser' -configuration CI -destination 'platform=macOS' ENABLE_TESTABILITY=true
    CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES)
fi
# The checkout keeps one derived data dir and set of logs. Each worktree (an arena candidate, say) gets its own, so
# parallel builds don't share xcodebuild's build database and a test never runs another worktree's build
derived=$XC_DERIVED status_dir=${XC_LOGS:-/tmp}
logs=$status_dir
# Keyed on the repo's top level, so a build from a subfolder (iOS/, say) and a test from the root share one dir
top=$(cd "$(git rev-parse --show-toplevel 2> /dev/null || pwd)" && pwd -P)
if [[ -n ${XC_CHECKOUT:-} && $top != "$(cd "$XC_CHECKOUT" && pwd -P)" ]]; then
  key=wt-$(printf '%s' "$top" | cksum | cut -d' ' -f1)
  derived=$XC_DERIVED/$key logs=$status_dir/$key
fi
common=(-derivedDataPath "$derived/$platform" -clonedSourcePackagesDirPath "$PACKAGES" -disableAutomaticPackageResolution
  -skipPackagePluginValidation -skipMacroValidation)
mkdir -p "$logs"

# Tests share the simulator (or this Mac for macOS), so one test run at a time across the checkout and worktrees. The
# wait stays well under the Bash tool's 45 minute limit, so the test itself still has time to run
test_lock() {
  local holder
  lock="$status_dir/test-$platform.lock"
  for _ in $(seq 1200); do
    mkdir "$lock" 2> /dev/null && { echo $$ > "$lock/pid"; trap 'rm -rf "$lock"' EXIT; return 0; }
    holder=$(cat "$lock/pid" 2> /dev/null || true)
    # A holder killed before its trap ran leaves the lock behind. Only one waiter may clear it, and only if it still
    # names that dead holder, so two waiters can't both take over
    if [[ -n $holder ]] && ! kill -0 "$holder" 2> /dev/null && mkdir "$lock.reap" 2> /dev/null; then
      [[ $(cat "$lock/pid" 2> /dev/null) == "$holder" ]] && rm -rf "$lock"
      rmdir "$lock.reap"
      continue
    fi
    sleep 1
  done
  echo "Timed out after 20 minutes waiting for another xc test to finish"; exit 1
}

# Keeps only the latest build= or tests= line, so the worker sees how the agent's last run ended, in the checkout or a
# worktree
record() { local f="$status_dir/status"; { grep -v "^$1=" "$f" 2>/dev/null; echo "$1=$2"; } > "$f.new" && mv "$f.new" "$f"; }

errors() { grep -E ": (error|warning: unreachable)|^error:|BUILD FAILED|Testing failed|failed \(" "$1" | grep -v "^ *export " | cut -c1-400 | sort -u | head -40; }

case $cmd in
  build)
    log="$logs/build-$platform.log"
    echo "Building $platform (full log: $log)"
    if SPM_FORCE_DEBUG=1 xcodebuild build-for-testing "${build[@]}" "${common[@]}" OTHER_CODE_SIGN_FLAGS=--timestamp=none > "$log" 2>&1; then
      echo "BUILD SUCCEEDED"; record build passed
    else
      echo "BUILD FAILED"; record build failed; errors "$log"; exit 1
    fi
    ;;
  test)
    tests=("$@")
    [[ ${#tests[@]} -gt 0 ]] || { echo "Name the tests to run, like UnitTests/FooTests/testBar"; exit 2; }
    only=(); for t in "${tests[@]}"; do only+=("-only-testing:$t"); done
    log="$logs/test-$platform.log"
    test_lock
    echo "Testing $platform: ${tests[*]} (full log: $log). Run build first after changing code"
    if xcodebuild test-without-building "${build[@]}" "${common[@]}" "${only[@]}" \
        -test-timeouts-enabled YES -maximum-test-execution-time-allowance 120 > "$log" 2>&1; then r=0; else r=1; fi
    grep -E "^Test Case .*(passed|failed)|Executed [0-9]+ test|^Test .* (passed|failed)|TEST (EXECUTE )?(SUCCEEDED|FAILED)|: error:|XCTAssert|Fatal error" "$log" | cut -c1-600 | head -60
    if [[ $r == 0 ]]; then
      echo "TESTS PASSED"; record tests passed; record tests_run "${tests[*]}"
    else
      echo "TESTS FAILED"; record tests failed; record tests_run "${tests[*]}"; exit 1
    fi
    ;;
  lint)
    command -v swiftlint > /dev/null || { echo "SwiftLint isn't installed on this runner; the PR checks run it"; exit 0; }
    files=(); while read -r f; do [[ $f == *.swift && -f $f ]] && files+=("$f"); done < <(git status --porcelain | cut -c4-)
    [[ ${#files[@]} -gt 0 ]] || { echo "No changed Swift files"; exit 0; }
    swiftlint lint --strict --quiet "${files[@]}" 2>&1 | cut -c1-400 | head -60
    ;;
  *)
    sed -n '2,10p' "$0"; exit 2
    ;;
esac
