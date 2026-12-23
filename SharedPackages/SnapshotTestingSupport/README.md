# SnapshotTestingSupport

DuckDuckGo wrapper around [Point-Free's `swift-snapshot-testing`](https://github.com/pointfreeco/swift-snapshot-testing) with conventions for iOS / macOS image snapshots and SwiftUI preview reuse.

This package gives shared UI snapshot tests one consistent home for rendering SwiftUI views, validating the simulator or host environment, naming generated images, and keeping preview states reusable between Xcode previews and automated tests. It keeps the app-facing preview helpers separate from the test-only assertion helpers, so production targets can share preview configuration without taking a dependency on snapshot testing libraries.

## Quick start

Reference images live in a separate repo, [`duckduckgo/apple-browsers-snapshots`](https://github.com/duckduckgo/apple-browsers-snapshots), checked out as the `SnapshotReferences` submodule. Every PR that adds or changes images therefore comes with a companion PR in that repo.

1. **Write the test and run it to record the reference.**
2. **Open the snapshots PR.** From the monorepo root, on your feature branch:

   ```bash
   ./scripts/open-snapshot-submodule-pr.sh
   ```

   It commits the new images to a branch of the same name in the snapshots repo, opens the companion PR, and stages the updated `SnapshotReferences` pointer.

3. **Open your main PR.** Commit the staged `SnapshotReferences` pointer with your code, push, and add the companion PR link the script printed to the description.

4. **Once the PR is approved, add the `Merge snapshots` label.** The label merges the companion PR and checks that your pointer is on the snapshots repo's `main`. If you push new images after this, re-run step 2 and re-add the label.

5. **Merge your PR.** Profit.



## Why snapshot testing?

Snapshot testing records the rendered output of a view, data structure, or other value as a reference artifact, then compares future test runs against that reference. For UI work, this is useful because many regressions are visual rather than purely behavioral: spacing changes, missing states, clipped text, incorrect colors, light / dark appearance differences, or unexpected layout shifts can all be caught by comparing the final rendered image.

Use snapshot tests as a focused regression safety net for stable UI states. They are especially valuable when a view has several meaningful configurations that can be represented by previews, because the same list of states can document the component, power Xcode previews, and verify the rendered output in tests. Snapshot tests complement unit and interaction tests; they prove that a known state still looks the way reviewers approved, while other tests should continue to cover logic, accessibility behavior, navigation, and user flows.

## Products

| Product | Link from | Purpose |
|---|---|---|
| `PreviewSnapshots` | App target (only when the view file exposes states) | Defines `PreviewSnapshots<State>` so a `PreviewProvider` and a test can share the same configuration list. |
| `SnapshotTestingSupport` | Test target | Re-exports `SnapshotTesting` + `InlineSnapshotTesting`, adds DDG image snapshot helpers, environment validation, and naming. |

Keep `SnapshotTestingSupport` linked only to test targets.

## Writing tests

### Direct view snapshots

```swift
import SnapshotTestingSupport
import Testing

@MainActor
@Suite("My View Tests")
final class MyViewTests {

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testMyViewSnapshot() {
        assertImageSnapshot(
            matching: MyView().snapshotBackground(),
            size: .intrinsicContentSize
        )
    }
}
```

### Preview-backed snapshots

In the view file:

```swift
struct MyView_Previews: PreviewProvider {
    typealias State = MyViewModel

    static var previews: some View {
        snapshots.previews
    }

    static let snapshots = PreviewSnapshots<State>(
        configurations: [
            .init(name: "Empty", state: .empty),
            .init(name: "Loaded", state: .loaded)
        ],
        configure: { MyView(viewModel: $0) }
    )
}
```

In the test:

```swift
@MainActor
@available(iOS 16, macOS 13, *)
@Test(.timeLimit(.minutes(1)))
func testMyViewSnapshots() {
    assertImageSnapshots(MyView_Previews.snapshots, size: .screen)
}
```

If preview states need mocks, put them in a sibling `MyView_PreviewMocks.swift` under `#if DEBUG` so the view file stays focused.

### Existing Point-Free APIs

Re-exported transitively, so JSON / inline / AppKit `NSImage` snapshots keep working:

```swift
assertSnapshot(of: value, as: .json)
```

## Size modes

`SnapshotImageSize` controls layout. Each mode resolves to one or more configurations (light + dark, sometimes phone + pad).

| Mode | Use when | Devices |
|---|---|---|
| `.intrinsicContentSize` | Compact view sized by its content | none |
| `.constrainedWidth` | Content-driven height, default iPhone width (390) | none |
| `.screen` | Full-screen layout | iPhone + iPad on iOS |
| `.tallScreen(height:)` | Full-screen layout at the device width with a taller canvas (default `1600`), for scrolling content such as settings lists | iPhone + iPad on iOS |
| `.sheet` | Sheet presentation; iPhone as a floating sheet (inset from the screen edges, rounded corners, grabber, home-indicator inset, dimmed backdrop), iPad centered with padding | iPhone + iPad on iOS |
| `.fixed(CGSize)` | Explicit size (typical for macOS windows/panels) | none |

Only `.sheet` adds a backdrop automatically (it simulates the sheet chrome). For every other mode the snapshot reflects the view as-is — call `.snapshotBackground()` on your view if you want `systemBackground` / `windowBackgroundColor` behind it.

On macOS, device variants don't apply — `.screen`/`.sheet`/`.fixed` all resolve to the configuration's size (default `800x600` if unspecified), and `.tallScreen` keeps that width with its own height.

Default appearance strategy is `.allAppearances` (light + dark). Use `.single(.light)` or `.single(.dark)` to scope, `.iPhoneAllAppearances` or `.iPhoneSingle(.dark)` to skip the iPad variants of `.screen` / `.sheet` (iPhone device on iOS regardless of size mode; plain appearances on macOS), or `.custom([...])` for full control.

## Limitations: `List`, effects, and the host-application requirement

### `List` needs a fixed-size mode

A SwiftUI `List` has no intrinsic content size, so it needs a fixed size to render: snapshot it with `.screen`, `.tallScreen()` (when it scrolls past the screen height) or `.fixed(CGSize)`.

### Effects and iPad navigation

By default the helpers render off-screen (`drawHierarchyInKeyWindow: false`), so on iOS:

- **`UIAppearance`** is not applied.
- **Untinted glass and materials** (`.buttonStyle(.glass)`, `.glassEffect()`, `.ultraThinMaterial`) are silently left out.
- **Tinted glass** (`.buttonStyle(.glassProminent)`, `.glassEffect(.regular.tint(…))`) blanks the whole snapshot, and the blank image is recorded as the reference. Snapshot these screens through the key-window path ([below](#if-you-must-snapshot-an-effect-heavy-screen)).
- **`NavigationView` on iPad** renders as a split view — use `NavigationStack` / `.navigationViewStyle(.stack)`, or snapshot iPhone only.

### macOS: glass is never rendered

macOS renders into an off-screen window with no key-window option, and an app host doesn't change that. Glass is left out (`.glass`, `.glassProminent`, `.glassEffect()`), and tinted `.glassEffect(.regular.tint(…))` blanks the whole snapshot. Snapshots of macOS screens with glass will look different from the app, so review them with that in mind and keep tinted-glass screens out of image snapshots.

### If you must snapshot an effect-heavy screen

iOS only. You need **both** `drawHierarchyInKeyWindow: true` (renders through the real key window) **and** an app-hosted test target such as `iOS/DuckDuckGoTests`: package test targets have no key window, and a hosted target without the flag renders exactly like a package target. Reach the view's `PreviewSnapshots` with `@testable import <Module>`.

```swift
assertImageSnapshots(
    SyncSuccessView_Previews.snapshots,
    strategy: .iPhoneAllAppearances,
    size: .screen,
    drawHierarchyInKeyWindow: true
)
```

Example: `iOS/DuckDuckGoTests/SyncUI/SyncSuccessViewTests.swift`.

## Environment requirements

Snapshots are pixel-strict, so the test environment is validated before each assertion:

- **iOS**: must run on **iOS 27.0** at **@3x** (simulator runtime).
- **macOS**: must run on **macOS 27**. References are compared only on the CI version, `SnapshotEnvironment.ciMacOSVersion` (**27.3**, matched on major.minor).

A mismatch on the checks above makes the helper record a failure (`XCTFail` / `Issue.record`) with an explanatory message and skip the comparison. The exception is a local Mac on another macOS major version: its snapshot assertions are skipped with a warning, so engineers who haven't upgraded can still run the suites.

iOS renders in a pinnable simulator runtime, so every machine matches CI. macOS renders on the host, and engineers install point releases (27.1, 27.2…) that can render differently from CI. CI's renderings are the source of truth, so on macOS:

| Where | OS | Behavior |
|---|---|---|
| CI (`REQUIRE_SNAPSHOT_REFERENCES=1`) | the CI version | Compares against the references. |
| CI (`REQUIRE_SNAPSHOT_REFERENCES=1`) | another 27.x | Compares against the references and prints a warning to bump `ciMacOSVersion`, so a runner update fails only the snapshots whose rendering changed. |
| CI (`REQUIRE_SNAPSHOT_REFERENCES=1`) | another major | Fails. |
| Locally | the CI version | Compares against the references. |
| Locally | another 27.x | Records missing references (and everything with `GENERATE_SNAPSHOTS`), but doesn't compare existing ones and prints a warning. `COMPARE_SNAPSHOTS=1` compares anyway. |
| Locally | another major | Skips snapshot assertions and prints a warning. Nothing is compared or recorded. |

If CI fails because a reference is missing or its renderings differ (for example, you recorded on another 27.x or didn't record at all), add the `Record snapshots (macOS)` label to the monorepo PR. It commits the images CI rendered for the failing snapshots to the snapshots PR (opening one if needed) and points the monorepo PR's `SnapshotReferences` at them, so the checks run again. It doesn't run the tests again: it takes the images from the latest macOS PR checks run on the PR's head commit, waiting for that run to finish if you add the label early. Review the new images in the snapshots PR before using `Merge snapshots`.

The images come from that run's `macos-rendered-snapshots` artifact. The Non-Sandbox unit test job uploads every image that didn't match its reference or had none, laid out like `SnapshotReferences`. `SNAPSHOT_EXPORT_DIR` turns that export on.

When the iOS simulator runtime rolls forward, bump `SnapshotEnvironment.expectedIOSVersion` and re-record affected references. For macOS, follow the steps below.

### When the CI macOS version changes

The macOS test jobs run on a Bitrise edge image (`osx-27-edge`), and Bitrise can move it to a new macOS version without a change in this repo. Snapshots then start failing on PRs that didn't touch them.

When unit tests fail and the runner's major.minor version differs from `ciMacOSVersion`, the "Report macOS version mismatch" step in the macOS PR checks adds a "macOS version changed, check this first" error to the run and to the job summary.

Bitrise doesn't update every runner at once, so jobs in the same run can have different versions. The "Print macOS version" step of each job shows which one it got. If the runner has the older version, re-run the job.

If the runner has the newer version, first check whether `main` already has it. If it does, merge `main` into your branch. If not, open a PR ([#9378](https://github.com/duckduckgo/apple-browsers/pull/9378) is an example):

1. Set `SnapshotEnvironment.ciMacOSVersion` to the new version. Update the versions in `SnapshotEnvironmentTests` and in this README.
2. Push, and add the `Record snapshots (macOS)` label. It waits for the macOS PR checks, then commits CI's images for the failing snapshots.
3. Review the images in the snapshots PR. Every difference should come from the new macOS version.
4. Fix any other test that fails on the new version in the same PR.
5. Once the PR is approved, add the `Merge snapshots` label, then merge the PR.
6. Cherry-pick the change to open macOS release branches, because their checks run on the same image.

## Comparison tolerance

Every image helper compares with two thresholds:

- `perceptualPrecision` (default `0.98`): how close a pixel's color must be to the reference to count as matching.
- `precision` (default `0.9999`): the fraction of pixels that must match. Up to 0.01% may differ — about 300 pixels on a full @3x iPhone screen.

Even with an identical OS, Xcode and simulator runtime, different CI runners can anti-alias overlapping vector shapes slightly differently. The result is deterministic per runner, so test retries don't help. The `precision` budget absorbs those few edge pixels while any real layout, text or color change still fails. macOS snapshots render in sRGB whatever display the machine has, so a Mac with a P3 display and a CI VM produce the same colors. iOS references and renderings are both redrawn into 8-bit sRGB before comparing, because the simulator renders 16-bit Display P3 or extended-range sRGB on some hosts (such as M2 Pro VMs) and the perceptual check compares raw channel values without converting color spaces. Sizes measured from the view (`.intrinsicContentSize`, or a fixed width with fitted height) round up to whole points on macOS, so a fractional text width can't produce a 1px-wider image on another machine. Override either argument on a single call only when a view needs a different budget.

## Reference storage

Reference images live in the `SnapshotReferences` git submodule at the repo root, mirroring each test's repo-relative path (`<platform>/…/__Snapshots__/<TestClass>/`). The wrapper redirects the library's `snapshotDirectory` there automatically, so references stay out of the app trees.

iOS image names carry the recording environment as a suffix (`…_iOS-27-0`). macOS names carry none, so recordings from any 27.x and CI's renderings write the same file, and moving CI to a new macOS needs no rename.

## Recording

- Missing references are recorded automatically (`.missing` mode).
- `record: true` on a specific call records that assertion.
- `GENERATE_SNAPSHOTS=1` in the test scheme's env records everything.
- `REQUIRE_SNAPSHOT_REFERENCES=1` turns off automatic recording (`.never` mode), so a missing reference fails the assertion on every attempt. The iOS and macOS PR checks set it through `TEST_RUNNER_REQUIRE_SNAPSHOT_REFERENCES`; otherwise a missing reference recorded on the first attempt would make the `-retry-tests-on-failure` retry pass. `record: true` and `GENERATE_SNAPSHOTS` still take precedence.

After re-recording, inspect every diff and commit only the intentional ones.

## Skipping

`SKIP_SNAPSHOT_TESTS=1` in the test scheme's env turns off **every** image-snapshot assertion. Skipped assertions return silently and go **green** — no `XCTFail` / `Issue.record` — so the suites still run but stop comparing images. Use it as a global kill switch when a rendering or environment change would otherwise turn snapshot suites red across the board, while you investigate. Accepts `1` / `true` / `yes` (case-insensitive) and takes precedence over `GENERATE_SNAPSHOTS`.

The `iOS Browser` scheme and the macOS schemes (`macOS Browser`, `macOS Browser CI`, `macOS Browser App Store`, `macOS Unit Tests`) set it to `0`, so snapshots run locally and in CI. To pause or resume snapshots for a platform, change the value in that platform's schemes.

## Conventions

- Snapshot tests use Swift Testing with `@MainActor`, `@Suite`, and `@Test(.timeLimit(.minutes(1)))`.
- Function names that start with `test` keep `#function`-derived snapshot paths consistent with the legacy XCTest convention.
- One `@Suite` per view test file; one `@Test` per view configuration.
- `*_PreviewMocks.swift` under `#if DEBUG` for preview-only mocks.

## Examples in the repo

Real test sites you can crib from. References mirror each test's path inside the `SnapshotReferences` submodule.

### iOS — preview-backed compact view (`.constrainedWidth`)
- View: `iOS/DuckDuckGo/AIChat/InputBox/SwitchBar/Suggestions/AIChatSyncPromoView.swift`
- Test: `iOS/DuckDuckGoTests/Core/AIChat/InputBox/SwitchBar/Suggestions/AIChatSyncPromoViewTests.swift`
- `PreviewProvider` in the same file as the view, reused directly by the test.

### iOS — preview-backed screen with mocks (`.screen`)
- View: `iOS/DuckDuckGo/VoiceSearchFeedbackView.swift`
- Preview mocks: `iOS/DuckDuckGo/VoiceSearchFeedbackView_PreviewMocks.swift`
- Test: `iOS/DuckDuckGoTests/DuckDuckGo/Application/VoiceSearchFeedbackViewTests.swift`
- Keep `PreviewProvider`, `typealias State`, and `static let snapshots` in the view file; move mocks to the sibling `_PreviewMocks.swift` under `#if DEBUG`.

### iOS — package test target, several states per view (`.screen`)
- Views: `iOS/LocalPackages/SyncUI-iOS/Sources/SyncUI-iOS/Views/SimplifiedSyncSettingsView.swift`, `SimplifiedConnectingSheetView.swift`
- Shared preview mocks: `iOS/LocalPackages/SyncUI-iOS/Sources/SyncUI-iOS/Views/Internal/SyncSettingsViewModel_PreviewMocks.swift`
- Tests: `iOS/LocalPackages/SyncUI-iOS/Tests/SyncUI-iOSTests/`
- Hostless package tests. Uses `scope: .previews` to keep states in Xcode previews but out of snapshots, and `.iPhoneAllAppearances` / `.iPhoneSingle(.dark)` to skip iPad. `List`-based settings screens use `.screen`.

### iOS — app-hosted key-window snapshot (glass effect)
- View: `iOS/LocalPackages/SyncUI-iOS/Sources/SyncUI-iOS/Views/SyncSuccessView.swift`
- Test: `iOS/DuckDuckGoTests/SyncUI/SyncSuccessViewTests.swift`
- `drawHierarchyInKeyWindow: true` from an app-hosted target, for a screen whose toolbar button uses `.glassProminent`.

### macOS — preview-backed fixed-size view (`.fixed`)
- View: `macOS/DuckDuckGo/DefaultBrowserAndAddToDockPrompts/DefaultBrowserAndDockPromptInactiveUserView.swift`
- Preview mocks: `macOS/DuckDuckGo/DefaultBrowserAndAddToDockPrompts/DefaultBrowserAndDockPromptInactiveUserView_PreviewMocks.swift`
- Test: `macOS/UnitTests/DefaultBrowserAndAddToDockPrompts/DefaultBrowserAndDockPromptInactiveUserViewTests.swift`
- Same `_PreviewMocks` pattern on macOS, with an explicit `CGSize` for a fixed canvas.

### macOS — package test target (`.intrinsicContentSize`)
- Tests: `macOS/LocalPackages/SyncUI-macOS/Tests/SyncUI-macOSTests/`
- Preview-backed snapshots from a hostless package test target.

### macOS — direct SwiftUI view (`.intrinsicContentSize`)
- Tests: `macOS/UnitTests/InfoViews/InfoViewTests.swift`, `macOS/UnitTests/URLDragPreviewProvider/URLDragPreviewProviderTests.swift`
- Direct `assertImageSnapshot(matching:)` without previews — combine with `.snapshotBackground()` to make the surface explicit.

### macOS — JSON / data snapshots
- Test: `macOS/UnitTests/DataImport/BookmarksHTMLReaderTests.swift`
- Non-UI Point-Free strategies (`as: .json`) still work via the re-exports.

## Package layout

```
SharedPackages/SnapshotTestingSupport/
├── Package.swift                       # PreviewSnapshots library + test-only helpers
├── Sources/
│   ├── PreviewSnapshots/               # SwiftUI-only product safe to link from app targets
│   └── SnapshotTestingSupport/         # Test-only helpers + Point-Free re-exports
└── Tests/SnapshotTestingSupportTests/  # Pure-logic Swift Testing suites
```
