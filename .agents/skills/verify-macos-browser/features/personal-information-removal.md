# Personal Information Removal

Personal Information Removal (PIR) comes with the subscription, and some users get a free scan. The user enters
their name, birth year and addresses; a background agent scans data broker sites for matching records and submits
opt-outs; the dashboard shows what it found and removed.

## Why it can't be verified

- The dashboard needs the app in `/Applications`; elsewhere it shows "Move DuckDuckGo App to Applications"
  (`macOS/DuckDuckGo/DBP/DataBrokerPrerequisitesStatusVerifier.swift`, `LoginItem+DataBrokerProtection.swift`).
  verify runs the app from `~/verify/<topic>/` in a VM and from DerivedData on this Mac.
- The background agent is a login item. While macOS waits for the user to approve it, the dashboard shows a
  permissions error instead.
- Beyond the free scan, it needs a signed-in subscription with the PIR entitlement. Debug builds use the staging
  subscription backend, this skill has no staging account, and it never signs in.
- Scans and opt-outs send real requests to broker sites, and an opt-out can't be undone.

## How to recognize it

- Settings → Personal Information Removal (pane `personalInformationRemoval`), the dashboard, and the free-scan
  entry points.
- The "DuckDuckGo Personal Information Removal" background agent, a login item inside the browser bundle.
- Source: `SharedPackages/DataBrokerProtectionCore`, `macOS/DuckDuckGo/DBP`, `macOS/DuckDuckGoDBPBackgroundAgent`.

## What to do instead

- Broker scans and opt-outs: the `ddg-check-pir` skill (`.claude/skills/ddg-check-pir`) runs them through the PIR
  debug API, also in a local VM (`--target vm`, its `vm.md`). It sends real broker requests, so only the user invokes
  it. It doesn't cover the dashboard, the profile editor or subscription sign-in.
- Tests: `macOS/UnitTests/DBP`, the `SharedPackages/DataBrokerProtectionCore` package and `macOS/DBPE2ETests`.
- In the report: `unverified("PIR: <claim>", "this skill can't run Personal Information Removal yet
  (features/personal-information-removal.md)")`.
