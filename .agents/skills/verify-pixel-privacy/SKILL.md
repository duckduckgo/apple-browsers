---
name: verify-pixel-privacy
description: Checks new or changed pixels and wide events on iOS, macOS or in SharedPackages against the shared pixel privacy checklist, writes the self-assessment into the PR description and decides whether and where to apply the privacy triage label. Use whenever a change touches iOS/PixelDefinitions, macOS/PixelDefinitions or code that fires pixels, before opening or marking ready a PR, and on each PR of a stack. Not for running the app or unit tests.
---

# Verify pixel privacy (iOS and macOS)

Run the procedure in the shared
[pixel privacy checklist](https://github.com/duckduckgo/pixel-schema/blob/main/docs/privacy-checklist.md):
section B for the checks, then section C to decide whether and where to request triage. Its rules
(section A) are the reference for every check. This file holds only the Apple specifics.

| | iOS and macOS |
|---|---|
| **Registry** | `iOS/PixelDefinitions/` and `macOS/PixelDefinitions/`. A pixel fired from SharedPackages needs a definition on every platform that fires it. |
| **Validate (B4)** | From `iOS/` or `macOS/`: `npm ci --include-workspace-root` once, then `npm run validate-pixel-defs`, `npm run check-wide-events` and `npm run pixel-lint.fix` |
| **Triage label (C)** | `pixel privacy review required` |
| **High-frequency code paths (B3)** | navigation callbacks (`DistributedNavigationDelegate` responders, macOS `Tab+Navigation.swift` and `TabExtensions`), tab creation and switching (iOS `TabManager`, `TabViewModel` on both), omnibar and search submission, `SyncScheduler` and other recurring jobs |
| **Counting frequent events (A3)** | Event Hub (`SharedPackages/EventHub`): send each occurrence with `handleNativeEvent` and let a remote-config `period` pixel count and bucket them. Otherwise use a persisted counter sent with a `.daily` PixelKit frequency on foreground, and reset it after a successful send. |

Apple-specific rules stay where they are: the `ddg-add-pixel` skill for writing a pixel (including
its stop on `.withRetry` and `.withATB`), and `REVIEW-pixels.md` for definition rules. Check them
alongside section A.

When the checks lead to a change in the definition or the firing code, rerun the validate commands.
