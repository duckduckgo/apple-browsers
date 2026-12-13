---
name: ddg-ios-debug-options
description: Use scripts/ios-debug to inspect, change or reset flags, experiment cohorts, configuration URLs and other debug options in a running iOS simulator app. Use when exposing a setting through the debug server.
---

# iOS debug options

Bring the Debug app to the foreground. Each instance starts its own authenticated loopback server
and stops it in the background. No launch arguments are required. For a specific starting state or
a relaunch, use [`ddg-ios-launch-profile`](../ddg-ios-launch-profile/SKILL.md).

## Find a setting

Run from the repo root. The Bash CLI uses `curl` and `jq`. It prints the simulator name and UDID
to stderr and returns JSON on stdout. Check the target with `scripts/ios-debug list` before editing
if multiple simulators are running. The CLI uses `launch --print-target` for discovery and never
boots a simulator or launches the app. It handles credentials. Never print the session file.

To see writes in Xcode or Console, filter the app's logs by category `Agent Debugging`.
Restores appear as a set or reset. Reads are silent.

```bash
scripts/ios-debug list idle
scripts/ios-debug describe featureFlags.showNTPAfterIdleReturn
scripts/ios-debug get debug.idleReturnThresholdSeconds
scripts/ios-debug overrides
```

The default is this worktree's iPhone. Put `--device ipad` or `--udid UDID` before the command to
select the worktree's iPad or a simulator launched from Xcode. For Alpha Debug, add
`--bundle-id com.duckduckgo.mobile.ios.alpha`. Nested commands under `with` inherit the selected
simulator and bundle ID unless explicitly overridden.

- `describe` shows accepted values, availability, requirements and `takesEffect`. Flags and cohorts
  require Internal User or UI test mode. Configuration URLs require Internal User.
- `get` shows the saved `override` (`null` when absent) and `effective` value. For flags and cohorts,
  `default` shows the result without the override. Reading a cohort preserves existing assignments
  and never enrolls the user. `overrides` lists only settings available to the current user.
- `effective` shows what the app resolves now. A screen can still use a cached value. Verify the
  behavior in the app and report it separately from the CLI result.

## Compare the After Inactivity settings

For interactive testing, use `--save-before` with a new file for each change. Keep the same
simulator and bundle throughout. If you use separate shells, reuse the printed path for `before`.

```bash
before=$(mktemp -d)
printf '%s\n' "$before"
scripts/ios-debug set internalUser true --save-before "$before/user"
scripts/ios-debug set featureFlags.showNTPAfterIdleReturn false --save-before "$before/off"
```

Open Settings → General. Check that After Inactivity is absent. Capture the screen, then turn the flag on.

```bash
scripts/ios-debug set featureFlags.showNTPAfterIdleReturn true --save-before "$before/on"
```

Check that After Inactivity appears. With Open New Tab selected, also check for Inactivity Timer
and the Return to shortcut. Capture the second screen. To test a return from the background,
`debug.idleReturnThresholdSeconds` changes the delay only. It does not enable the feature or
choose the return behavior.

Restore successful changes in reverse order, including when a UI check fails. Restore Internal User
last so dependent settings remain accessible.

```bash
scripts/ios-debug restore "$before/on"
scripts/ios-debug restore "$before/off"
scripts/ios-debug restore "$before/user"
```

## Run a command with a temporary override

Use `with KEY VALUE -- COMMAND [ARGS...]` for a single command. It restores the previous override
even if the child fails. Bring the app back to the foreground before the child exits.

```bash
scripts/ios-debug describe experiments.uiTestExperiment
scripts/ios-debug with internalUser true -- \
    scripts/ios-debug with experiments.uiTestExperiment treatment -- \
    scripts/ios-debug get experiments.uiTestExperiment
```

Replace the inner `get` with a test command to exercise the treatment. Use `describe` for valid
cohort names. To clear a saved override deliberately, use `scripts/ios-debug reset KEY`.
Flag and cohort overrides reset independently. A reset discards any override that predates the test.

## Timing and recovery

- For `nextLaunch` settings such as `experiments.blankFrameOptimizations`, use a launch profile or
  `set KEY VALUE --save-before FILE` and relaunch. Keep Internal User enabled across launches.
  Review the saved change before using `scripts/ios-debug restore FILE --after-relaunch`.
  Relaunch again to apply the restored value.
- For `debug.configURLs.remoteMessagingConfig` and other configuration URLs, supply a percent-encoded
  HTTP or HTTPS URL. The change applies on the next fetch. Trigger a refresh separately if needed.
  A launch-only privacy URL takes precedence over the saved privacy URL for that session.
- `notRestorable` means `with` or `--save-before` refused to replace a value that fails current
  validation. Inspect the existing value before deciding whether to clear it.
- If a write has an unknown outcome, read the setting again before retrying. If cleanup fails
  (exit 3), inspect the current value and the recovery file named on stderr. Restore refuses to
  overwrite a conflicting edit or target a different installation.

## Register a live setting

Use `iOS/DuckDuckGo/DebugOptions/LiveDebugSetting+IdleReturn.swift` as the example for a single
setting and `LiveDebugSetting+FeatureFlags.swift` for a group. New locally overridable flags and
experiment cohorts already appear automatically.

1. In `LiveDebugSetting+<Feature>.swift`, reuse the `IOSLaunchSettings` factory for the key and
   validation. Bind its write to the service the menu uses. A launch argument alone has no live effect.
2. Choose `.boolean`, `.integer(minimum:)`, `.string`, `.choice(_:)` or `.url`. Use the same bounds or
   choices as validation. Set `takesEffect` to when the app reads the change. Use `.nextLaunch` for
   values read only at startup.
3. Return the saved override from `readOverride` (`nil` when absent) and the value the app uses from
   `effective`. If useful, supply `defaultValue` to show the result without the override. Reads must have
   no side effects. `reset` must clear only this override.
4. Add the setting to its group or register it once in `DebugOptionCatalog.init`. Pass only the
   dependencies the feature needs. The server and CLI discover the registration automatically.
5. Rebuild and run `scripts/ios-debug describe KEY`. Check the value with `scripts/ios-debug with KEY VALUE -- scripts/ios-debug get KEY`.
   Confirm that the previous override returns after the command finishes.
