# Onboarding

A fresh install opens on onboarding before the browser. The intro greets the user with "Let’s get started!", which
walks through the setup steps; a returning user also gets "I’ve been here before", which skips them. A returning
user whose previous sync account can be restored sees the sync restore prompt in place of that intro ("Let’s pick up
where you left off"), with "Restore My Stuff" and "Skip". Skipping from either screen shows one of two screens, picked
by the `onboardingReinstallerQuickSetup` experiment: the skip dialog (`control`), "Got it! I’ll skip the other tips.", with
"Start Browsing" and "Show Tutorial"; or the setup screen (`treatment`), "Welcome back! Want to customize anything?",
with a few settings and "Start Browsing".

## Sub-features

- `onboarding-intro-new` the intro as a new user: "Let’s get started!" only, with no way to skip but the debug build's
  "Skip Onboarding".
- `onboarding-intro-returning` the intro as a returning user: "Let’s get started!" and "I’ve been here before".
- `onboarding-intro-restore` the sync restore prompt as a returning user with a preserved sync account: "Let’s pick up
  where you left off", "Restore My Stuff" and "Skip". It replaces the intro; "I’ve been here before" isn't shown.
- `onboarding-skip` the skip dialog: "Got it! I’ll skip the other tips.", "Start Browsing" (to the browser) and
  "Show Tutorial" (back into onboarding). Cohort `control`.
- `onboarding-quick-setup` the setup screen: "Set DuckDuckGo as default" (opens iOS Settings), "Add app to your Dock",
  "Address bar position" (iPhone only), sometimes "Address bar" (Search & AI or Search), and "Start Browsing" (to the
  browser). Cohort `treatment`. The rows' own actions are not driven.

## How to get to it (user POV)

- **First launch after install.** Onboarding shows before the browser, on iPhone and iPad alike. Driven on both, as a
  new user, a returning user, and a returning user shown the restore prompt.
- **"I’ve been here before"** on the intro opens the skip dialog or the setup screen. Driven on both, as a returning
  user, in both cohorts.
- **The restore prompt's "Skip"** opens the same screen as "I’ve been here before". Driven on both, in both cohorts.
- **"Restore My Stuff"** starts a restore from the preserved sync account, then continues onboarding. Not driven as a
  restore: with no preserved account (see Gotchas) it fails silently, so it proves only that the tap moves on.
- **Relaunch mid-onboarding.** The app resumes at the saved step. Reachable with `ios.launch()` after
  `fresh_start(ios, onboarding=...)`; no worked proof yet.
- **Settings > All debug options > Onboarding** resets and replays onboarding by hand; proofs use launch profile keys
  instead.

## Driving it with verify-ios

Preconditions:

- Start with `steps.fresh_start(ios, onboarding=...)`: `"newUser"`, `"returningUser"` or `"returningUserRestore"`. It
  reinstalls without skipping onboarding, sets the launch profile keys in `steps.ONBOARDING` (`debug.onboarding.userType`,
  and `debug.onboarding.forceRestorePromptEligible`, true only for the restore prompt), and returns once the first button
  of that screen is visible (`steps.onboarding_intro(ios, start)`, in the proof's `LANGUAGE`). Plain `fresh_start(ios)` skips onboarding, so a proof
  expecting the intro fails there. Only `fresh_start` sets those two keys: `check` rejects them in `PROFILE`.
- `forceRestorePromptEligible` stands in for a preserved sync account and device authentication. It only works with
  `userType` `returningUser`: the prompt shows only to returning users.
- `fresh_start` refuses `onboardingCompleted` in `PROFILE`, and the restore start with `debug.onboarding.flowType`
  `duckAI`: the Duck.ai flow never shows the restore prompt, so use `"returningUser"` there.
- Pin the experiment in any proof that skips onboarding: `PROFILE = {"experiments.onboardingReinstallerQuickSetup":
  "control"}` for the skip dialog, `"treatment"` for the setup screen. Without it each install gets either one at
  random. `FLAGS` doesn't pin it. To drive both in one proof, set the key in `ios.profile` before the next `fresh_start`.
- Buttons have no ids; use `role=button` with their labels, with the typographic apostrophe:
  `role=button label="I’ve been here before"`, `"Let’s get started!"`, `"Restore My Stuff"`, `"Skip"`,
  `"Start Browsing"`, `"Show Tutorial"`. For the intro's first button, `steps.onboarding_intro(ios, start)` gives the
  locator in the proof's `LANGUAGE`. Match the skip dialog's title with `contains="skip the other tips"` and
  the setup screen's with `contains="Want to customize anything?"`. Its rows are buttons labelled with their
  value ("Set DuckDuckGo as default, Off"): use `role=button contains=`, since two static texts repeat each label.

Steps and proof: tap the entry button, then `ios.expect_visible` the title of the cohort's screen and
`label="Start Browsing"`; screenshot each screen. The worked proof is `examples/t14_onboarding.py`: it checks the
default start shows no intro, lands on the new-user intro, then reaches the skip dialog and the setup screen
through "I’ve been here before" and through the restore prompt's "Skip", and leaves the setup screen for the browser, on
iPhone and iPad.

## Gotchas

- The intro types its text before its buttons appear; wait for the button to be `visible`, not just to exist.
  `fresh_start` waits up to 30 seconds.
- The skipped-to screen's title is found while it is still typing. Wait for "Start Browsing" before a screenshot.
- Each button also exposes a static text with the same label. A bare `label=` locator queried before the buttons
  appear, such as right after `ios.launch()`, then matches two elements ("2 matches; add nth="). Use `role=button`.
- Debug builds overlay a "Skip Onboarding" button at the bottom of each onboarding screen. It completes onboarding at
  once, without the skip dialog: never tap it in a proof of the user's path, and don't match it with a loose
  `contains="Skip"`.
- "Restore My Stuff" with `forceRestorePromptEligible` and no preserved account starts a restore that fails without
  telling the user. It drives the UI path only; it doesn't prove a restore.
- A relaunch with `ios.launch()` doesn't force onboarding on or off: the app decides from the saved step and whether
  onboarding was seen, as it does for users.
