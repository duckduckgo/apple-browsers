---
name: verify-ios
description: Prove a change works in the DuckDuckGo iOS browser built from this worktree, on dedicated iPhone and iPad simulators, by running a short Python proof that acts like a user and checks the result, pixels and wide events. Produces PR-ready evidence per device (screen recording, key-frame screenshots, telemetry, a per-scenario report.md) in a directory you choose. Use it to verify an iOS change before opening a pull request, to reproduce an iOS bug before and after a fix, or to investigate iOS app behavior.
disable-model-invocation: true
---

# verify-ios

Proves iOS behavior in the real app (`iOS/`, the DuckDuckGo browser) and produces evidence a reviewer can check: a
screen recording and screenshots per device, raw pixels and wide events, and a `report.md` laid out as one PR
verification scenario. You write a **proof**: a short Python file for this one change, saved with its evidence and
never committed. `prove` checks it, runs it on each device, captures evidence, and always cleans up. Everything runs
from one command line, so any agent or person with a shell on a Mac with Xcode can use it.

```bash
V=.agents/skills/verify-ios/bin/verify-ios      # from the worktree root; every example below uses $V
```

**How it gets used.** Agents don't pick this skill on their own (`disable-model-invocation` in Claude Code,
`allow_implicit_invocation: false` in Codex), so name it when you start
a task ("… and verify it with verify-ios"), or invoke `/verify-ios`.

Before writing a proof, read [features/](features/README.md) (shared steps, and the feature file if the map has
one): they list the real ids, the iPhone/iPad differences and the quirks that make a naive proof fail.

## Layers

```
proof (Python, throwaway, in the evidence folder)
  └─ library  lib/verify_ios: steps.py (DuckDuckGo steps), harness.py (the `ios` handle, assertions, prove)
       ├─ driver.py → runner/ (Swift XCUITest runner, generic: find, tap, type, wait, alert…) → the app's UI
       └─ web.py → the app's AutomationServer → page content (read-back and setup only)
bin/verify-ios: command line over the same library, for setup and for exploring by hand
```

Only `driver.py` knows how the UI is driven. A different driver means a new class with the same methods, which must
pass `tests/must_fail.py` before it is used.

## Check it works here

```bash
$V selftest                    # iPhone and iPad
$V selftest --devices matrix   # opt in to the five-target matrix
```

Sets up the simulators, builds the app and runner if the build isn't current (a first build takes 3–20 minutes), runs
the tool's tests, the "must fail" trust checks and one worked proof on each device, and confirms nothing was left
running. Ends with `"ok": true` and the report paths, or names the step that failed and why. Run it on a new Mac, a
new checkout, or after an Xcode update.

## Simulator targets

| Target | Simulator | Runtime |
|---|---|---|
| `iphone` | iPhone 17 Pro | Newest compatible iOS |
| `ipad` | iPad Pro 11-inch (M5) | Newest compatible iOS |
| `iphone-ios26` | iPhone 17 Pro | iOS 26 |
| `ipad-ios26` | iPad Pro 11-inch (M5) | iOS 26 |
| `iphone-ios18` | iPhone 16 Pro | iOS 18 |
| `ipad-ios18` | iPad Pro 11-inch (M4) | iOS 18 |
| `iphone-duo` | iPhone Duo | An iOS runtime that lists iPhone Duo support |

Proofs and selftest default to `iphone,ipad`. Each target uses the newest compatible installed runtime in its
row. Set a proof's `DEVICES` list or pass a comma-separated `--devices` override to choose targets.
Use `--devices matrix` for the five iOS 18, iOS 26, and Duo targets, or `--devices all` to include the two
default targets as well.

If a compatible runtime is missing, the report marks the target SKIPPED and explains what to install in
Xcode Settings > Components. The remaining targets still run. If every target is skipped, the command
can exit successfully with no device checks. iPhone Duo screenshots and recordings use the primary display.
For an exploration command or a build, use `--device <target>` before the command.

## First time in a worktree

```bash
$V --device iphone setup   # provision and boot a target for exploration
$V build                  # app (3–20 min) + runner (~20 s); rebuild the app after app changes
```

A proof deletes its simulator when it ends; `setup`, `launch`, exploring and `--keep` leave it booted. `prove`,
`launch` and `build` recreate it (~30 s). Builds live in the worktree's gitignored `DerivedData/verify-ios/`
(`cleanup --builds`). Each command first reaps orphaned or idle (2 h) simulators: see `reap.py`.

`build` targets a concrete simulator: a `generic/platform=iOS Simulator` build fails in the WebKit-workaround phase.
One app build and one runner build serve every target. `build` records a fingerprint of the source it built from (HEAD plus every
uncommitted change outside `.claude/` and `.agents/`); `prove` refuses to run (exit 2) when the source has changed
since, so a proof can't pass against a stale build. It records the runner's source the same way. After changing app code,
`build --app-only`; after pulling runner changes, `build --runner-only`. The error names which one.

## Write and run a proof

```bash
proof=$($V --json new-proof fire-clears-tabs | python3 -c 'import json,sys; print(json.load(sys.stdin)["proof"])')
# edit "$proof", then:
$V check "$proof"                      # compile + import + shape; touches no device (fast)
$V prove "$proof"                      # iPhone and iPad unless the proof selects other targets
$V prove "$proof" --devices matrix      # five-target matrix
```

A proof file:

```python
"""The Fire button closes all tabs and clears site data."""   # required: what it proves, user-visible
from verify_ios import steps

DEVICES = ["iphone", "ipad"]
LIVE = []                      # live services it depends on, e.g. ["duck.ai"]; empty = local fixture / app only
FLAGS = {}                     # remote feature flags to pin for this proof
# PROFILE = {"tabs": [url]}     # launch profile keys for fresh_start
# LANGUAGE = {"language": "fr", "locale": "fr_FR"}   # only to test localization

def run(ios):
    steps.fresh_start(ios)                         # reinstall + launch: one blank tab, address bar not focused
    steps.open_fixture(ios, ios.token("fire"))     # through the address bar, like a user
    steps.new_tab(ios)                             # a second tab: "closes all tabs" needs more than one
    steps.expect_tab_count(ios, 2)
    steps.dismiss_address_bar(ios)
    ios.mark()                                     # telemetry counts from here, not from setup
    steps.fire(ios)
    steps.expect_tab_count(ios, 1, 10)             # 2 → 1
    ios.expect_no_web_page()                       # the remaining tab is a blank new-tab page
    ios.expect_pixel(f"m_forget-all-executed_daily_ios_{ios.form_factor}")
    ios.expect_wide_event("data-clearing", status="SUCCESS")
```

`examples/` shows how to drive the harness (listed in [features/](features/README.md)); start from the closest.

**Starting state:** `PROFILE` takes [launch profile keys](../../../.claude/skills/ddg-ios-launch-profile/SKILL.md#keys)
([rules](features/shared-steps.md#starting-state-profile)). Prefer a key to tapping through Settings or the Debug menu.

**When a run passes:** the proof returned, recorded at least one passing check and no failing one (a failed check
you caught still fails the run), and the app was still in the foreground at the end. A problem before the proof's
own steps (stale build, launch, identity check, telemetry capture) is an error (exit 2), not a product failure.

What `ios` gives you (`lib/verify_ios/harness.py`):
- **Target:** `ios.target` is the exact target key. `ios.device` stays `"iphone"` or `"ipad"` for layout checks.
  `ios.form_factor` stays `"phone"` or `"tablet"` for pixel names.
- **Act:** `tap`, `long_press`, `type(locator | "-", text, submit=)`, `clear`, `key("cmd+t")`, `swipe`, `scroll_to`,
  `alert("accept", button=)` (an alert with more than two buttons needs `button=`).
- **Leave and return:** `home()` leaves the app with the Home button, so it runs its background transition;
  `activate(after=seconds)` brings it back without relaunching (a warm return), and `launch()` after `home()` gives a
  cold one. A relaunch alone never runs the background transition. Between the two, every read and action is refused
  with `APP_NOT_RUNNING`. `steps.leave_and_return` wraps both. `open_link(url, after=seconds)` brings the app back
  through a link instead (`simctl openurl`), and accepts SpringBoard's "Open in “DuckDuckGo”?" when it shows; the app
  must already be launched, so it isn't a cold launch.
- **Read:** `get(locator)` (the value as a string: `"1"` or `"0"` for a switch), `find`, `exists(locator, timeout)` (False only when absent; refusals raise), `wait`,
  `snapshot()`, `focused()`, `url()` (fails when the tab shows no web page), `page_url()` (None then), `eval(js)`,
  `handles()`.
- **Assert (they wait):** `expect_url_contains`, `expect_no_web_page`, `expect_web_text(css, value)`, `expect_visible`,
  `expect_hidden`, `expect_keyboard(shown=)`, `expect_focused`, `expect_not_focused`, `expect_no_alert`,
  `eventually(what, fn)`, `check(what, ok)`.
- **Telemetry (after `mark()`):** `mark()` just before the action under test, then `expect_pixel(name, params=)`,
  `expect_no_pixel(name)`, `expect_wide_event(feature, status=)`. Without a mark they fail: setup fires pixels too.
- **Evidence:** `shot(name)`, `note(text)`, `unverified(what, why)`.
- **Setup only:** `reset()`, `navigate(url)`, `fixture_url(token)`, `token(prefix)`.
- **Capture conditions:** `appearance("dark")`, `text_size("accessibility-large")` (see `Ios.TEXT_SIZES`; `large` is
  the iOS default), `rotate("landscapeLeft")` (fails if the app's window didn't follow), `fixed_status_bar()` (9:41,
  full battery and signal). Each is undone after the proof and recorded per device in the manifest and report.
  The app always launches in en-US (`-AppleLanguages (en) -AppleLocale en_US`), because locators match English
  text; a proof that tests localization sets `LANGUAGE`, and the language and locale are recorded with the other
  conditions. They are launch arguments for the app; the simulator's own system language is left as it is.
  `fresh_start` always begins from light mode, default text size, portrait and a live status bar, even if an earlier
  run was killed before its undo ran. Text size reaches web pages on their next load. Use these so screenshots compare
  (visual-parity needs the same conditions on both sides).
- **Undo:** `on_cleanup(what, fn)` for anything the proof changes outside the app (simulator settings): undo steps
  run in reverse after the proof, pass, fail or cancel, and a failing one is reported under Problems. `reset` only
  reinstalls the app; simulator-wide settings survive it. Steps that change them register their own undo
  (`steps.reset_location_permission`, `steps.set_simulated_location`).
- Every action's `after` is checked: an action that changed nothing in the UI tree is listed under Warnings in the
  report, so you can see where the proof's own reads must carry the proof.

Shared steps (`lib/verify_ios/steps.py`) hold the app's quirks once; [features/shared-steps.md](features/shared-steps.md)
lists them. Add a step when a second proof needs a quirk handled; document every quirk there.

Locators: `id=searchEntry`, `label="Fire Solid 24"`, `role=button label="New Tab"`, `text="Done"`, `contains="token"`,
plus `nth=<n>` when several match (otherwise the action fails with AMBIGUOUS; it never guesses). `web:css=#token` and
`web:text="…"` only read.

### Proof rules

- Act through the user's path for the behavior under proof: the address bar, buttons, menus, hardware keys.
  `navigate` / `eval` set up or read back; they never stand in for the action being proved.
- Confirm every end state with a second, independent read (URL, page value, tab count, focus, pixel). An action
  returning ok is not proof.
- Telemetry: `mark()` right before the action; select by name and emission order, never by the params you expect;
  every raw payload is kept (`pixels.json`, `wide-events.json`). A pixel reported `Skipped` (frequency rule) is not
  `Fired`; PixelKit logs Skipped lines without the `_ios_phone`/`_ios_tablet` suffix, and a failed `expect_pixel`
  lists them. `reset` clears daily pixel state. Debug builds send nothing: pixels are dry-run, wide-event POSTs are
  mocked. A dead pixel stream fails the assertion; it never passes `expect_no_pixel`.
- Feature flags: proofs must not depend on the live privacy configuration. Every launch pins `env.PINNED_FLAGS`
  (`newTabPageRedesign: true`, which the iPhone ids assume); a proof pins more with `FLAGS`. The manifest records them.
  `check` rejects an unknown flag, and a flag declared `supportsLocalOverriding: false`, which the app wouldn't honour.
- Use a fresh token per run; the fixture page (`fixture/`) shows it, writes localStorage, and has a link, a disabled
  button, two buttons sharing one label, a location button and a long list. The simulator reaches the host at
  `127.0.0.1`.
- `navigate` fails on the new-tab page (no web view): load the first page through the address bar.
- Declare every live service in `LIVE`. The report flags any non-local host the proof saw that `LIVE` doesn't name.

## Evidence and report

`prove` writes, per attempt, `<state dir>/evidence/<stamp>-<name>-<id>/` (`$V info` prints the state dir):
`proof.py`, `manifest.json` (git revision and dirty flag, the build's source fingerprint and sha256, the running
binary's sha256 per device as verified at launch, pinned flags, capture conditions including language and locale,
each device's `app.log`, skill sha256, Xcode, simulators, live services and live hosts seen, video per device, rerun
command), `report.md`, and per device `recording.mp4`, `transcript.jsonl`, your screenshots, `final.png`,
`final-snapshot.txt`, `app.log`, `pixels.json`, `pixels.ndjson` (raw), `wide-events.json`, `result.json`,
`trace.jsonl` (step timings; `python3 .agents/apple-verify-trace/vtrace.py <trace>` sums them).
Then PR-ready images: per device `key-frames.png` and `poster.png` (the video's last frame), `devices.png` (final
screens side by side), with `--base` `before-after-<device>.png`; and `index.html`, the entry page (inline videos,
key frames, checks with failures first, telemetry, details). An image not drawn is a Problem (exit 2).

`app.log` is the app's own log (`log show`, process DuckDuckGo) from the start of that device's run, kept on pass,
fail and cancel, so a failed proof can be diagnosed without running it again (about 1 MB a minute; the UI-test
runner's own lines are left out). A log over 5 MB keeps its end and says so on its first line.

An attempt folder is used once: a proof inside a folder that holds anything else is copied to a new folder.

**Where evidence goes.** Pass one of these to `new-proof` and `prove` (`selftest` takes `--evidence-dir`); the
manifest and rerun command record it:
- `--evidence-dir <dir>`: any directory outside the checkout, created if missing; each run writes a fresh attempt
  folder in it. Use the directory your tooling publishes evidence from.
- `--decision-log <path>`: a `decisions.tsv` outside the checkout; attempt folders go in `proofs/` next to it, so the
  log can link them.

Either one inside the checkout is refused, so evidence never lands in the repo.

**Publishing it in a PR.** Pass `new-proof` and `prove` a fresh `--evidence-dir` per attempt from the evidence store
your PR tooling uploads, and upload the whole attempt folder (its pages use relative links). In the PR tooling's
scenario format: one sentence of what was proved; per device the `poster.png` thumbnail linking `recording.mp4` and
the `key-frames.png` thumbnail (`devices.png` for a multi-target run; `before-after-<device>.png` with `--base`); the outcome;
`index.html` as the full check.

**Video.** `prove` records each device's screen to `<device>/recording.mp4` (h264) from launch until the final
screenshot, on pass, fail and cancel. Your `shot()` screenshots and `final.png` are the key frames. A failed
recording is a Problem (exit 2), not a failed proof. `--no-video` turns it off.

**`report.md`** is one verification scenario, in the order a PR description presents it: **Verified** (the proof's
docstring), **Evidence** (relative links per device: video, key frames, screenshots, telemetry, transcript),
**Outcome** (passed and failed checks, problems and warnings per device), **Details** (revision and dirty flag, build,
devices, live services or local fixture, pinned flags, capture conditions, rerun command), then **Unverified**. Write
the docstring's first line as the claim a reviewer reads: what the user sees, under which conditions.

Report to the user from `report.md`: **passed, failed and unverified** behavior per device, whether the evidence used
live services or only the local fixture, the revision, the rerun command, and links to the evidence. The report's
**Problems** section lists cleanup and evidence failures; pass them on, never hide them.

**Run it in a subagent.** An agent verifying its own change hands the proof (writing, `check`, `prove`, retries,
build waits) to a subagent briefed with the claim, the devices and the evidence directory. It returns the verdict
per device (pass, fail or INCONCLUSIVE) and the evidence folder. The lead still reads `report.md` and looks at the
images and the video before claiming anything.

**Before and after (`--base`).** To show a change against the base build, wrap the checks that should differ there
in `with ios.on_base("fail"):` (or `"pass"`); every other check should be unchanged.

```bash
$V prove "$proof" --base "$(git merge-base HEAD origin/main)"   # adds a full app build of the base (3–20 min)
```

This builds the base revision in its own worktree (own simulators, removed afterwards), proves it there with this
checkout's skill and proof, then proves this checkout. On the base run a check expected to fail is recorded and the
proof carries on, but only for an absent element or a failed assertion; any other error makes that run
inconclusive. `report.md` and `index.html` judge each check against both runs and pair the key frames Before |
After; each run's own pages are under `before/` and `after/`. Checks line up across runs by name, with tokens left out. Exit `0` as
expected · `1` unexpected · `2` inconclusive (a run didn't finish, a check wasn't seen on both, or capture conditions
differ).

Exit codes: `0` pass · `1` a check failed (the product, or the proof) · `2` error: setup, stale build, driver, a proof
rejected by `check`, or a pass with cleanup/evidence problems · `3` not supported · `75` device busy (another proof
holds it; finish that one, never delete its lock) · `130` cancelled. When setup stays blocked after a routine fix, the
report says **INCONCLUSIVE**: the run couldn't tell either way, which is never a pass.

## Exploring by hand

Use the command line to find ids and try things before writing the proof. Commands are refused (exit 75) while a
proof owns the device.

```bash
$V --device iphone launch                  # install if the build changed, start the runner, launch, wait for ready
$V home | activate                         # leave with the Home button; bring the app back without relaunching
$V open-link <url>                         # open a URL from outside the app, as a tapped link does
$V snapshot [--web]                        # native tree (+ page summary): find ids here
$V find|get|wait '<locator>' [--state visible|exists|enabled|hidden]
$V tap|long-press|type|key|swipe|alert …   # same actions and refusals as proofs
$V web url | eval '<js>' | navigate <url>
$V capture screenshot --name step
$V doctor                                  # read-only: simulator, build identity, runner, web channel
$V cleanup [--all] [--shutdown] [--delete-sims] [--builds]
```

**Done exploring or with a `--keep` simulator: run `$V cleanup --all --delete-sims`**.

After a proof has deleted the simulator, `launch` creates a new one before the other commands work again.

`launch` is ready when AutomationServer `/contentBlockerReady` is true **and** `searchEntry` exists (no fixed sleeps),
and fails if the running binary is not this worktree's build.

## Trust guarantees (keep them)

- The build is this source: `build` records the source fingerprint, `prove` refuses a stale build, and `doctor` and
  `launch` compare the full sha256 of the running binary with the build product; a hash that can't be computed never
  matches.
- Missing, ambiguous, disabled and covered targets are refused; typing with nothing focused is refused; an action
  whose matches changed while it waited is refused; a refused action changes nothing. `wait visible` means on screen
  and hittable. Nothing is observed or acted on while the app isn't in the foreground (`APP_NOT_RUNNING`), so "gone"
  and "not focused" can't pass on a crashed app.
- Every action reports what changed (`after`); actions that changed nothing are listed in the report.
- A pass needs a passing check, no failing check, and the app in the foreground at the end.
- Telemetry counts only after `mark()`, from a stream that is checked to be alive.
- Isolation: each target has its own worktree simulator (`verify-ios-<key>-<target>`), ports and lock. Reuse
  requires the matching name, device type and runtime. Proofs delete the simulator at the end unless you pass
  `--keep`. Builds live in the worktree's gitignored `DerivedData/verify-ios/`. State and evidence live in
  `~/.ddg-verify-ios/<worktree>-<hash>/` (`VERIFY_IOS_HOME` overrides the root). The runner and app answer only to the
  token for their worktree and simulator. Builds and commands that stop the shared fixture server hold every target lock.
- Cleanup signals only processes whose recorded identity (pid + start time + command) still matches, checked again
  right before each signal; survivors stay recorded and are reported. It deletes only this worktree's simulators,
  never evidence. Simulator runtimes are never deleted.

After changing the runner, the driver or the library, run both test suites:

```bash
python3 -m unittest discover -s .agents/skills/verify-ios/tests -p 'test_*.py'   # no simulator
$V prove .agents/skills/verify-ios/tests/must_fail.py                                # every refusal on the default targets
$V prove .agents/skills/verify-ios/examples/*.py                                     # the worked proofs still pass
```

## Known environment issues (not product bugs)

- On iOS 18.4 and 18.5, the verifier finds the Swift WebKit library in the runtime's cryptex at launch, even when
  the build used a different target.
- The iOS 27.0 simulator may never deliver a location fix (geolocation error 3). Location proofs cover the
  permission sheet and the deny path; record the allow path as unverified.
- A heavily loaded Mac (load average far above the core count) makes launches and actions take minutes and can fail
  waits. Check `uptime` before treating a timeout as a product bug.
- The runner skips XCTest's animation-idle wait through a private swizzle (as WebDriverAgent does). If an Xcode
  update breaks it, long-presses take ~60 s; they don't become wrong.
- A fresh Mac may ask a human once to allow UI automation.

## Files

| path | what |
|---|---|
| `bin/verify-ios` | command line: setup, build, new-proof, check, prove, explore, doctor, cleanup (`-h`) |
| `lib/verify_ios/` | library: `harness.py` (ios handle, prove, report), `steps.py`, `compare.py` (`--base`), `device.py`, `driver.py` |
| `lib/*.sh` | runner start and running-binary sha256, called by the library |
| `runner/` | Swift XCUITest runner, XcodeGen spec and generated project; regenerate with `cd runner && xcodegen generate` |
| `examples/` | worked proofs, harness examples |
| `tests/` | `test_*.py` (no simulator), `must_fail.py` (refusals and build identity, as a proof) |
| `fixture/` | local test pages |
| `features/` | the feature map |

Swift under `runner/` must pass `mint run swiftlint lint --strict --force-exclude .agents/skills/verify-ios/runner/Sources`.
Keep the runner's fixes: the animation-idle swizzle, the `record(_:)` override, the alert handler (app + SpringBoard),
loopback-only binding and the token check.

Keep [features/](features/README.md) honest as the app changes: `/dstack:maintain-verification-skill`.
