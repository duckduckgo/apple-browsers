# Touch ID and password prompts

Before it shows saved passwords, fills a saved card, or changes some Passwords and Sync settings, the browser asks
the user to prove it's them: with Touch ID where the Mac has it, otherwise with the Mac's account password.

## Why it can't be verified

- A VM has no Touch ID, so the prompt asks for the VM account's password. On this Mac it needs the engineer's finger
  or password. This skill never types a password, and nobody answers an unattended run.
- Auto-lock is on by default and lives in the app's encrypted store (`LocalStatisticsStore.autoLockEnabled`), not in
  defaults, so `set-default` can't turn it off, and turning it off in Settings prompts too. A wiped VM container
  starts locked.
- With auto-lock on and locked, these prompt: opening Passwords, exporting passwords, changing auto-lock, and filling
  a saved login when "lock form filling" is on. These prompt whatever auto-lock says: filling a saved card, setting up
  Sync and managing its devices or account, deleting all passwords, and Debug → View all Credentials
  (`macOS/DuckDuckGo/DeviceAuthentication/DeviceAuthenticator.swift`, `isAuthenticationPromptNeeded`).
- What would unblock it: a way for a verify run to skip the prompt, as UI test runs do (`AppVersion.runType ==
  .uiTests` returns early in `isAuthenticationPromptNeeded`).

## How to recognize it

- A change in what triggers the prompt or what it guards: Settings → Passwords (pane `autofill`) and its auto-lock
  options, the Passwords window, File → Export Passwords, Sync settings, and the autofill of saved logins and cards.
- Source: `macOS/DuckDuckGo/DeviceAuthentication` and the callers of `authenticateUser(reason:)` in
  `macOS/DuckDuckGo/Autofill`, `SecureVault`, `Preferences/Model` and `Menus`.

## What to do instead

- Unit tests: `macOS/UnitTests/DeviceAuthentication`. UI test runs skip the prompt, so the autofill UI tests cover the
  flows behind it but not the prompt itself.
- A flow behind the prompt is blocked only from the prompt on: the steps before it stay verifiable.
- In the report: `unverified("<claim>", "needs Touch ID or the account password
  (features/device-authentication.md)")`.
