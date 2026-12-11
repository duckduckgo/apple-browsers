# Onboarding

A fresh install opens on onboarding before the browser. The intro greets the user with "Let’s get started!", which
walks through the setup steps; a returning user also gets "I’ve been here before", which skips them. A returning
user whose previous sync account can be restored sees the sync restore prompt in place of that intro ("Let’s pick up
where you left off"), with "Restore My Stuff" and "Skip". Skipping from either screen shows the skip dialog, "Got it! I’ll skip the other
tips.", with "Start Browsing" and "Show Tutorial".

## Sub-features

- `onboarding-intro-new` the intro as a new user: "Let’s get started!" only, with no way to skip but the debug build's
  "Skip Onboarding".
- `onboarding-intro-returning` the intro as a returning user: "Let’s get started!" and "I’ve been here before".
- `onboarding-intro-restore` the sync restore prompt as a returning user with a preserved sync account: "Let’s pick up
  where you left off", "Restore My Stuff" and "Skip". It replaces the intro; "I’ve been here before" isn't shown.
- `onboarding-skip` the skip dialog: "Got it! I’ll skip the other tips.", "Start Browsing" (to the browser) and
  "Show Tutorial" (back into onboarding).

## How to get to it (user POV)

- **First launch after install.** Onboarding shows before the browser, on iPhone and iPad alike. Driven on both, as a
  new user, a returning user, and a returning user shown the restore prompt.
- **"I’ve been here before"** on the intro opens the skip dialog. Driven on both, as a returning user.
- **The restore prompt's "Skip"** opens the same skip dialog. Driven on both.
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
  of that screen is visible (`steps.ONBOARDING_INTRO`). Plain `fresh_start(ios)` skips onboarding, so a proof
  expecting the intro fails there. Only `fresh_start` sets those two keys: `check` rejects them in `PROFILE`.
- `forceRestorePromptEligible` stands in for a preserved sync account and device authentication. It only works with
  `userType` `returningUser`: the prompt shows only to returning users.
- Buttons have no ids; use their labels, with the typographic apostrophe: `label="I’ve been here before"`,
  `label="Let’s get started!"`, `label="Restore My Stuff"`, `label="Skip"`, `label="Start Browsing"`,
  `label="Show Tutorial"`. Match the skip dialog's title with `contains="skip the other tips"`.

Steps and proof: tap the entry button, then `ios.expect_visible('contains="skip the other tips"')` and
`label="Start Browsing"`; screenshot each screen. The worked proof is `examples/t14_onboarding.py`: it checks the
default start shows no intro, lands on the new-user intro, then reaches the skip dialog through "I’ve been here
before" and through the restore prompt's "Skip", on iPhone and iPad.

## Gotchas

- The intro types its text before its buttons appear; wait for the button to be `visible`, not just to exist.
  `fresh_start` waits up to 30 seconds.
- Debug builds overlay a "Skip Onboarding" button at the bottom of each onboarding screen. It completes onboarding at
  once, without the skip dialog: never tap it in a proof of the user's path, and don't match it with a loose
  `contains="Skip"`.
- "Restore My Stuff" with `forceRestorePromptEligible` and no preserved account starts a restore that fails without
  telling the user. It drives the UI path only; it doesn't prove a restore.
- A relaunch with `ios.launch()` doesn't force onboarding on or off: the app decides from the saved step and whether
  onboarding was seen, as it does for users.
