---
name: ddg-remove-feature-flag
description: Use when removing a feature flag from iOS or macOS, keeping either its enabled or its disabled code path.
---

# Remove a feature flag

Removing a flag turns one of its two code paths into the only one. Know which before you start:

- **Approved** (rolled out, "Keep Feature"): keep the path taken when the flag is on.
- **Rejected** (abandoned, "Remove Feature"): keep the path taken when the flag is off. This usually
  deletes the feature's code entirely.

- **Experiment** (has a cohort enum): "approved" doesn't say which cohort won. Keep the winning
  cohort's path, and ask if you weren't told which one it is. The experiment must already have
  ended in the remote configuration: enrolled users keep sending its metrics until it does.

If you weren't told which, ask. Don't infer it from the flag's default value.

1. **Find every use** on the target platform. Search for the flag's case name ignoring case
   (`git grep -i`): it can appear as `.flag`, `FeatureFlag.flag.rawValue`, in test stubs, launch
   arguments and doc comments. Search `.agents/skills/` too: the verify skills pin flags by name
   (step 7). The other platform can have its own flag with the same name; leave it alone.
2. **Remove the flag case** from `FeatureFlag.swift` in
   `iOS/LocalPackages/FeatureFlags-iOS/Sources/FeatureFlags/` or
   `macOS/LocalPackages/FeatureFlags-macOS/Sources/FeatureFlags/`: the case, its `///` comment, its
   `Config(...)` entry and any other `switch` over it. Note the subfeature in its
   `.remoteReleasable(<Subfeature>.case)` source. An experiment's nested cohort enum goes too.
3. **Remove the subfeature case**, but only if no other flag or code uses it (search for it first).
   Find its enum from the type in `.remoteReleasable(...)`, on either platform:
   `iOSBrowserConfigSubfeature.swift` next to the iOS `FeatureFlag.swift`, or `MacOSBrowserConfigSubfeature`
   or a shared parent such as `DataImportSubfeature` or `PrivacyProSubfeature` in
   `SharedPackages/BrowserServicesKit/Sources/PrivacyConfig/Features/PrivacyFeature.swift`.
   If that was the enum's last case, delete the enum too: Swift rejects a raw-value enum with no
   cases. Keep its `PrivacyFeature` case unless nothing else uses it.
4. **Resolve every call site** to the kept path. Replace `featureFlagger.isFeatureOn(.flag)` with the
   constant, and an experiment's `resolveCohort`/`assignedCohort` with the winning cohort, then simplify: collapse the `if`, inline the kept branch and delete code only the other
   path reached, such as views, view model properties, `UserText` strings and assets. Remove a
   `FeatureFlagger` parameter or property only when this flag was its last use.
   **Strings:** for every localized key you delete from code, find where it is stored and remove it
   there once nothing still uses it. Search the whole platform tree, not just the target (e.g.
   `git grep -F '"<key>"' -- macOS`), because local packages can read the app's table through
   `Bundle.main`. The other platform keeps its own copy, so its uses don't count, except for a
   string in `SharedPackages`: both platforms read that catalog, so search `iOS`, `macOS` and
   `SharedPackages`. A key that is the English text itself can also be reached through interpolation
   (`"Select \(name) Folder…"` resolves `Select %@ Folder…`), so search for its fixed parts too.
   - **String catalog** (`Localizable.xcstrings`, e.g. `macOS/DuckDuckGo/Localization/`, a package's
     `Resources/` or a `SharedPackages` package): delete the key's entry, translations included.
     Builds never remove catalog entries and CI doesn't flag the leftovers.
   - **Legacy `.strings`/`.stringsdict`** (most of iOS): `iOS/scripts/loc_update.sh` regenerates
     only the English `Localizable.strings` of the trees it lists, so run it for those, check it deleted
     only the keys you removed (a package can read the app's table through `Bundle.main`), and
     delete the English entry by hand everywhere else, including every `.stringsdict`. Then delete
     the same keys from every other `<lang>.lproj` file next to each English one (`.strings` and
     `.stringsdict`). Then run
     `python3 scripts/translation-pr-checks/check_deleted_string_translations.py --platform iOS` (or
     `macOS`): it diffs against `origin/main`, CI runs it as "Check for orphaned translations", and it
     must print "No orphaned translations found".
5. **Pixels:** if the deleted path fired pixels or experiment metrics, remove their definitions with
   the `ddg-add-pixel` skill, but only those no remaining code fires (search for each first: both
   paths often fire the same pixel).
6. **Update the tests.** Delete the flag's stubs (`featuresStub[...]` on macOS,
   `enabledFeatureFlags` on iOS). Delete tests that only cover the removed path. A test that compared
   both states becomes a test of the kept behaviour. Don't weaken assertions about the kept path.
7. **Update the verify skills.** `check` rejects a flag the app doesn't know, so a proof that still
   pins a removed flag fails. Remove the flag from proofs' `FLAGS`, from shared constants such as
   `SYNC_FLAGS` in `.agents/skills/verify-ios/lib/verify_ios/steps.py`, from the default pins in
   `.agents/skills/verify-ios/lib/verify_ios/env.py` (`PINNED_FLAGS`, merged into every launch), and from
   the feature docs under `features/` of `.agents/skills/verify-ios` or `.agents/skills/verify-macos-browser`.
   A proof can also exercise the removed path without pinning it (e.g. a shortcut a rejected flag
   added): change or drop those steps and keep the ones that test other behaviour. Where a doc
   explained what the flag switched, say instead that the kept behaviour is the only one. Run
   `check` on every proof you changed, and `prove` on those whose steps or assertions changed (or
   that use a changed shared step) and when you changed `PINNED_FLAGS`.
8. **Leave the remote configuration alone.** The embedded privacy configuration JSON files are
   generated copies, and the subfeature is removed from `duckduckgo/privacy-configuration`
   separately, once no supported app version reads it.
9. **Update the snapshots.** Deleting a view, or changing a kept one, changes its reference images.
   - Run `git submodule update --init SnapshotReferences` first: in a fresh worktree the tests would
     otherwise record into an empty folder.
   - Find the snapshot tests of every view you touched: search all test targets for the view and its
     preview provider (`assertSnapshot`, `assertImageSnapshot`, `assertImageSnapshots`,
     `assertSwiftUIImageSnapshot`). Package views can be snapshotted from `iOS/DuckDuckGoTests`.
   - Run them (iOS: the iOS 27.0 runtime on an @3x simulator). Inspect each failing diff and
     re-record only the changes the kept path is meant to make (`record: true` or
     `GENERATE_SNAPSHOTS=1`), then run again without recording. A local macOS run off CI's exact
     macOS version doesn't compare existing references, so on macOS the PR's checks are the proof.
   - Delete the reference images of snapshot tests you deleted and of preview states you removed
     from a test that still runs: no test reports those as stale.
   - If any reference changed, run `./scripts/open-snapshot-submodule-pr.sh`, commit the
     `SnapshotReferences` pointer it stages, and put the companion PR link it prints in the PR
     description. If nothing changed, it does nothing and there's no link to add.
   - On macOS, if your renderings don't match CI's, the `Record snapshots (macOS)` label commits CI's
     images instead (`SharedPackages/SnapshotTestingSupport/README.md`). It only adds and updates
     images, so publish deletions through the script, and copy the companion link it comments into
     the PR description.
10. **Verify:** build every platform the change touches (both when `SharedPackages` changed), run the
    tests you changed and the tests of the code you simplified, and lint the changed files.

Title the PR `iOS: Remove <flag> feature flag` or `macOS: Remove <flag> feature flag`, and describe it
in one line: the flag was approved (or rejected) and its conditional code is removed.

Done when the flag no longer appears in the target platform's code and tests or in the verify skills
(the embedded configuration JSON and the other platform's own flags don't count), no string catalog or
`.strings`/`.stringsdict` file in any language keeps a key that nothing in its target uses any more,
the snapshot references match the kept UI, every touched platform builds, and the tests cover only the
kept behaviour.
