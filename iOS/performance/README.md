# Local browser performance tests

Use a dedicated test installation. **Setup replaces all normal and Fire tabs in the Alpha app.** It also marks onboarding complete, enables the keyboard on new tabs and sets Alpha’s stored install date to today. This prevents the day-one address bar picker and day-seven subscription prompt from covering the keyboard.

1. Open `iOS/DuckDuckGo-iOS.xcodeproj` in Xcode.
2. Select the **iOS Performance UI Tests** scheme and an iPhone or iPad simulator running iOS 16.4 or later. Opening the app with a URL needs iOS 16.4 or later on both simulator and device.
3. Run Product → Test. The scheme runs `BrowserPerformanceTests` in the dedicated `PerformanceUITests` target. It uses optimized Alpha with the debugger and coverage off.
4. Check the measurements in the test report. XCTest runs one warm-up and records three samples by default. Use the simulator to check the measurements. Compare app performance on a dedicated iPhone or iPad.

For a physical iPhone or iPad, use development signing for Alpha and its extensions. Set `DDG_PERFORMANCE_ALLOW_TAB_RESET=1` in the test runner environment only on a disposable installation. Use a local copy of the scheme for environment variables. Keep auto-clear and App Lock off and use the software keyboard.

To compare builds, see [Run a paired experiment](#run-a-paired-experiment). The runner requires Python 3.9 or later, Xcode and the MobileBuildMCP CLI.

Use portrait orientation and the software keyboard for all runs. On iPad, use the full-width browser with its tab bar visible. Disconnect hardware keyboards. The same scheme and commands work on both platforms. Supply the intended device or simulator UDID.

## Measurements

Compare builds on the same device and layout. For typed addresses, searches and suggestions, `ToPageReady` has two endpoints.

- On iPhone, the app removes its temporary page cover.
- A full-width iPad uses no cover. The app waits for the submitted URL to finish loading in the selected web view and for two animation frame callbacks.

The tests then verify the expected page and tap its button. Do not combine the timings across layouts.

| Test | Timed interval | Behavior check |
| --- | --- | --- |
| `testLaunchToSearchFocus` | App delegate launch callback to new-tab input focus and to keyboard appearance | Type without tapping the field and check its value. |
| `testLaunchFromShareLink` | App delegate launch callback to a page opened through `ddgQuickLink` finishing and two animation frame callbacks | Launch with a saved page. Check the page heading, a tap, the tab count and one request for the new page. |
| `testLaunchFromLinkToSavedTab` | App delegate launch callback to a matching saved page finishing and two animation frame callbacks | Save a page with history, select a different tab and relaunch through a link to the first. Verify one request, a tap, Back and Forward, and two tabs. |
| `testLaunchFromExternalLink`, `testLaunchFromExternalLinkWithNoPages` | App delegate launch callback to the external page finishing and two animation frame callbacks | Launch with a local URL, with or without a saved page. Verify the new page loads once and responds to a tap. Check that a saved tab is retained or an empty tab reused. |
| `testRestore1Tab`, `testRestore10Tabs`, `testRestore50Tabs`, `testRestore100Tabs` | App delegate launch callback to the saved page finishing and two animation frame callbacks | Check the selected page, working button, Back control and total tab count. |
| `testResumeFromShareLink`, `testResumeFromShareLinkToSavedTab` | Return from background to the expected link finishing and two animation frame callbacks, and to the app-ready callback | Use the system to open a `ddgQuickLink` URL for a new or unloaded saved tab. Tap the destination and return to the original live counter. Verify that both pages loaded once. |
| `testResumeToAppReady` | Return from background to the end of the app-ready callback | Wait for the window to expand before tapping. Check that the live counter advances and the page loaded only once. |
| `testSubmitURL` | URL submission to page readiness | Check the destination heading and tap a button. |
| `testSearchResults` | Search submission to page readiness | Serve a result only for the expected query and interact with the page. |
| `testQuickSearchOnLaunchAfterIdle` | The same launch and search timings as `testQuickSearch` | Launch onto a new tab after simulated inactivity. Check the result and button. Verify the saved page loads only when selected. |
| `testQuickSearchOnResumeAfterIdle` | Return from background to app ready, keyboard and page readiness. First edit and submission to page readiness. | Background a live page. Search on the new tab after simulated inactivity. Check the result and the original live counter. |
| `testQuickSearchFromWidget` | The same launch and search timings as `testQuickSearch` | Open the `ddgNewSearch://` link that the widget uses. Start with automatic keyboard focus off, type without tapping and check the query, button and single tab. The timer excludes the widget itself. |
| `testQuickSearchAfterTap` | Search field tap on the New Tab Page to keyboard and to page readiness. First edit and submission to page readiness. | Start with the keyboard off. Tap the field, send a quick query, check the result and tap its button. |
| `testQuickSearch` | System launch, launch callback to keyboard and to page readiness, first edit and submission to page readiness | Wait for the keyboard, then send one character and Return together. Check the query, heading and button. The full interval includes the automation wait for the keyboard and typing. |
| `testPickSearchSuggestionFromLoadedPage` | Address bar tap to keyboard, typing `z` to the suggestion and selection to page readiness | Tap the suggestion text, check the result and tap its button. Confirm that Back is enabled and the original page loaded only once. |
| `testPickSearchSuggestion` | First edit to the suggestion row’s appearance callback, then submission to page readiness | Serve one local completion for `z`, select `zebras` and verify the result and button. |
| `testNavigateFromLoadedPage` | Address field editing request to keyboard appearance, then URL submission to page readiness | Replace the selected URL, interact with the new page and check Back. |
| `testOpenMenuAndSettings` | Menu button tap to menu presentation, then Settings selection to its appearance | Find Settings, open it, close it and verify the page counter. |
| `testOpenFireConfirmation` | Fire action to the confirmation sheet appearing with Slide to Delete enabled | Check both deletion choices, cancel and verify the page counter. |
| `testOpenTabSwitcherFromNewTab` | Switcher opening on a blank tab, then URL submission to page readiness after Done | Start with the keyboard off, check one tab and navigate after dismissal. |
| `testOpenTabSwitcherWith100Tabs` | Switcher request to the end of its appearance callback | Check the tab count, dismiss the switcher and verify that the selected page kept its counter. |
| `testSelectUnloadedTab`, `testSelectDistantUnloadedTab` | Switcher opening, selection to dismissal, selection to the page finishing and two frame callbacks, and selection until both finish | Select the first tab from the second or fourth tab. Check server requests before and after the tap. Verify the heading and button. |
| `testSelectUnloadedTabFromNewTab` | The same four switcher and selection timings, starting on a blank tab | Open a third, blank tab without the keyboard. Reopen the switcher and pick the first saved tab. Check that it loads only after selection and accepts a tap. |
| `testSwitchToPreviousTab` | Direct tab switch to selection, to page load plus two animation frame callbacks and to both | Swipe the iPhone address bar or tap the previous iPad tab. Check the request order, heading and tap on the destination. |
| `testNewTabToKeyboard` | New Tab action to the keyboard appearing | Type without tapping. Check that the first tab and its counter survived. |
| `testNavigateInNewTab` | First edit and URL submission to page readiness in a second tab | Open a new tab from a live page. Check both requests and interact with the destination. |
| `testQuickSearchInNewTab` | New Tab to keyboard and to page readiness. First edit and submission to page readiness. | Open a second tab. Wait for the keyboard, type one character and Return together, then verify the result and tap its button. The full interval includes the automation wait for the keyboard and typing. |
| `testOpenLinkInNewTab` | Link menu request to preview, Open in New Tab to page and until the new tab transition also ends | Long-press a link. Check one preview request and one navigation. Tap the new page and use Back to return to the original live counter. |
| `testSwitchBetweenLoadedTabs` | Tab selection to completion of switcher dismissal | Alternate between two loaded tabs. Check each heading and its own live counter. |
| `testBackAndForward` | Each Back or Forward action to the destination finishing and two animation frame callbacks | Check both pages and their independent counters on every round trip. Back and Forward produce separate samples. |

All quick searches send one character and Return together. The full interval includes test automation time. Compare it with the keyboard, first edit and submission timings to see where the wait changed. These intervals overlap. Do not add them.

The Fire confirmation and idle return tests set `UITEST_MODE=1` for launch-only feature overrides. The Fire test enables Slide to Delete and cancels the sheet. The idle tests enable the new tab on return, including drawing it at launch and before the first frame on return.

`DDG_PERFORMANCE_SIMULATE_IDLE=1` simulates one day away and selects New Tab for After Inactivity during these UI tests. The app must have recorded a real background transition first. The tests leave the stored preference, idle threshold and system clock alone. They do not reproduce memory pressure or suspension during a real day away.

Run `testResumeFromShareLink` with only the Alpha browser installed as the handler of `ddgQuickLink` links. The test checks that the original page still responds without a reload.

The launch tests also record XCTest's system launch duration through main-thread responsiveness. These are repeat process launches with warm caches. Resume measures an immediate return from a running background process. App callbacks and animation frames approximate readiness. They cannot prove when a frame reached the display.

Each test backgrounds and terminates a blank session first. This keeps a previous idle period from opening a new tab over the page under test. The restoration, external link, unloaded tab, Back and Forward timers require the expected URL in the selected web view. A placeholder page cannot end them.

The restoration tests seed normal tab records in a separate process. Only the selected tab needs to load. The test follows a link, backgrounds the app and terminates it. Each measured launch uses the saved session without a launch profile. This measures the effect of more saved tabs with the same active page. It does not load 100 web views. The new-tab and tab-selection intervals exclude opening the switcher.

The test runner serves small pages on loopback. Search uses the regular query submission path with a synthetic result. It excludes live search service latency. The search and pixel base URLs point to loopback. All tests direct autocomplete to the local server. It returns fixed suggestions for the benchmark queries. Keep Search Suggestions and link previews on. Other app services can still access the network. For an offline comparison, isolate the device from external traffic. Keep the configuration identical in both runs.

## Export the samples

From the repository root, set `RESULT_BUNDLE` to the path of the run's `.xcresult` bundle. Use Python 3 and the Xcode command-line tools.

```sh
python3 iOS/performance/results.py "$RESULT_BUNDLE" > samples.json
```

For an unloaded tab, use `SelectTabToReady` as the primary measurement. The switcher can cover a page that has already loaded. The interval ends after the switcher dismisses and the page finishes and reaches two animation frame callbacks. Check `OpenTabSwitcher` separately for added work before selection.

A full run should have 36 passing tests and 91 sets of measurements. The exporter checks each metric identifier, unit and sample count. It rejects skips, unexpected tests, duplicate runs and missing or invalid durations. Use the test name **and** metric identifier to match rows across builds. Keep the raw result bundles alongside the JSON.

For a shorter run, select one test in Xcode. Set `DDG_PERFORMANCE_ITERATIONS` in the test runner environment to change the sample count. For example, after running only the search test with five iterations, use

```sh
python3 iOS/performance/results.py "$RESULT_BUNDLE" --test testSearchResults --iterations 5
```

To check timing, run the search or URL test once normally, then repeat with `DDG_PERFORMANCE_DELAY_PAGE=1`. The fixture delays the response by 250 ms. Look for a similar increase. Remove the variable before comparing builds.

With XcodeBuildMCP, select the project, scheme, Alpha configuration and dedicated simulator by UDID. Use `test_sim` with `-parallel-testing-enabled NO` and a unique `-resultBundlePath` in `extraArgs`. For one journey, add an argument such as `-only-testing:PerformanceUITests/BrowserPerformanceTests/testSearchResults`. Pass iteration and calibration settings through `testRunnerEnv`. A full run can outlast the tool timeout. Check the test log and result bundle before starting another run.

## Run a paired experiment

Run `python3 iOS/performance/compare.py --help` from the repository root. The runner uses the Python standard library, MobileBuildMCP and Xcode's result tools. It keeps all artifacts local. Use a separate output directory for each experiment, outside the repository and build products.

**Use a disposable installation.** Both destinations require `--allow-tab-reset`. Every batch replaces normal and Fire tabs in Alpha. The runner passes the required opt-in to the physical test process. Use `--dry-run` to inspect the schedule and thresholds without building, launching, or writing files.

### Prepare the builds

Use the same Xcode, SDK, Alpha settings and signing for both builds. Keep the test code, local pages, launch profile, signposts and comparison code fixed. Record the baseline revision and candidate patch alongside the results. Use the same device and keep power, thermal state, brightness and network conditions stable. Avoid concurrent builds, profiling and other tests during measurement.

Build once before the app change. For example, set `UDID` to a dedicated simulator's identifier and run

```sh
mobilebuildmcp simulator build --simulator-id "$UDID" \
  --project-path "$PWD/iOS/DuckDuckGo-iOS.xcodeproj" \
  --scheme "iOS Performance UI Tests" --configuration Alpha --build-for-testing
```

Keep the resulting `.xctestproducts` directory. Set `BASELINE` to its absolute path. Build again after the change and set `CANDIDATE` to the second path. Keep the original baseline for final confirmation. For a physical device, use `mobilebuildmcp device build --device-id "$UDID"` with the same project, scheme and build options. Pass `--device` instead of `--simulator` to the comparison runner. Simulator products cannot run on a device.

The runner checks the product configuration and hashes the apps and test runners. If the compiled runners differ, it copies the baseline runner, including its fixtures, into a temporary copy of the candidate product. It leaves both originals unchanged. The app itself contains the timing points. Review changes around them before accepting a win.

### Calibrate

Run the baseline on both sides to estimate the noise. For a quick simulator check, create a local directory for the results and run

```sh
RUNS=$(mktemp -d /private/tmp/browser-performance.XXXXXX)
python3 iOS/performance/compare.py calibrate --simulator "$UDID" --allow-tab-reset \
  --baseline "$BASELINE" --primary testResumeToAppReady --pairs 2 \
  --minimum-ms 5 --target-ms 10 --output "$RUNS/noise"
```

Two pairs exercise the runner. Use a larger device pilot, for example 12–20 pairs, to estimate noise for the journey you plan to optimize. Use a persistent directory for `RUNS` when keeping results across sessions. Inspect the savings in chronological order and by run order. Investigate trends, large order differences and a `check_noise` status before trusting the estimate. The runner cannot detect every source of drift or thermal throttling.

`estimated_pairs` is a planning estimate for about 80% power for one metric. The primary calculation uses the gap between the expected and minimum useful saving. For a secondary metric it assumes no change and uses the allowed slowdown. The estimate uses the pilot's paired standard deviation and a [sample-size approximation](https://www.itl.nist.gov/div898/handbook/prc/section2/prc222.htm). It cannot guarantee power for all checks together. For confirmation, calibrate with `--all`, the intended regression budgets and the same iteration count. Choose a fixed even pair count before examining any confirmation data. Budget for two full suite runs per pair.

### Screen a candidate

Choose one primary wait before editing. Use Time Profiler and the os_signpost instrument separately to locate work inside the interval and work deferred past it. Filter for subsystem `com.duckduckgo.instrumentation` and category `BrowserPerformance`. Preserve animations, privacy behavior and the first interaction after the timed action.

```sh
python3 iOS/performance/compare.py screen --device "$UDID" --allow-tab-reset \
  --baseline "$BASELINE" --candidate "$CANDIDATE" --pairs 4 \
  --primary testLaunchToSearchFocus/LaunchToSearchFocus --minimum-ms 10 \
  --guard testLaunchToSearchFocus/SystemLaunch=15 --output "$RUNS/screen-01"
```

For a test with one metric, use the test name. Otherwise append `/` and the metric name.

| Test | Metric names |
| --- | --- |
| Launch to search | `SystemLaunch`, `LaunchToSearchFocus`, `LaunchToKeyboard` |
| Launch through a direct link, a share link or a link to a saved tab | `SystemLaunch`, `LaunchToExternalPage` |
| Restoring tabs | `SystemLaunch`, `LaunchToRestoredPage` |
| Quick search after tapping the field | `SearchTapToKeyboard`, `SearchTapToPageReady`, `FirstEditToPageReady`, `SubmitToPageReady` |
| Quick search on return from background after inactivity | `ResumeToAppReady`, `ResumeToKeyboard`, `ResumeToPageReady`, `FirstEditToPageReady`, `SubmitToPageReady` |
| Quick search on launch, via the widget link or after inactivity | `SystemLaunch`, `LaunchToKeyboard`, `LaunchToPageReady`, `FirstEditToPageReady`, `SubmitToPageReady` |
| Quick search in a second tab | `NewTabToKeyboard`, `NewTabToPageReady`, `FirstEditToPageReady`, `SubmitToPageReady` |
| Open a link from its context menu | `LinkMenuToPreview`, `OpenLinkToPage`, `OpenLinkToReady` |
| Navigation in a second tab | `FirstEditToPageReady`, `SubmitToPageReady` |
| Suggestion selection on a loaded page | `AddressBarToKeyboard`, `FirstEditToSuggestion`, `SubmitToPageReady` |
| Suggestion selection | `FirstEditToSuggestion`, `SubmitToPageReady` |
| Navigation from a loaded page | `AddressBarToKeyboard`, `SubmitToPageReady` |
| Menu and Settings | `OpenBrowsingMenu`, `MenuToSettings` |
| Switcher on a new tab | `OpenTabSwitcher`, `SubmitToPageReady` |
| Switching directly to the previous saved tab | `DirectTabToReady`, `DirectTabToSelection`, `DirectTabToPage` |
| Selecting an unloaded tab, near, distant or from a blank tab | `OpenTabSwitcher`, `SelectTabToReady`, `SelectTabToDismissal`, `SelectTabToPage` |
| Returning with a share link to a new or saved page | `ResumeToSharedPage`, `ResumeToAppReady` |
| Back and Forward | `BackToPage`, `ForwardToPage` |

The link menu test waits for the preview before choosing Open in New Tab. Only the actual destination tab can finish the open interval. Both page timings wait for the expected URL and two frame callbacks. Readiness also waits for the app’s new tab transition.

For a new tab, the tests tap the plus button in the switcher on iPhone and in the tab bar on iPad. Timing starts at the New Tab action on both layouts.

For each quick search, the exporter checks that the full interval covers the keyboard and first edit intervals. It also checks that each submission fits inside the corresponding first edit interval.

Check `quick_search_input` in `report.json` before interpreting a quick search. It gives the average time from keyboard appearance to the first edit and from that edit to submission for each build. These estimates come from subtracting the overlapping intervals. XCTest may wait over a second before typing. A longer wait gives the app more time to prepare. Check the full wait as well as the wait after submission. Confirm with fast manual input on a device.

Use `/DirectTabToReady` to include both the selection and the page. On iPhone, selection runs from the start of the drag until the swipe overlay clears. On iPad, selection runs from the tap handler until it finishes switching tabs. The clock also waits for the expected page to finish loading and reach two animation frame callbacks.

Use `/SelectTabToReady` for the wait after tapping a saved tab. It includes both dismissal and page rendering. Those intervals overlap. The runner rejects a sample if either interval exceeds the time to readiness. Check opening separately with `/OpenTabSwitcher`.

Repeat `--guard TEST/METRIC=MS` to include other tests or override a default limit. Use `--iterations` to change the three samples per batch. More iterations do not replace independent pairs.

### Confirm one finalist

Reserve fresh runs for the final candidate. Use the same primary and budgets selected before experimentation. Confirmation automatically runs every test. The following numbers illustrate the syntax. Replace them with calibrated values.

```sh
python3 iOS/performance/compare.py confirm --device "$UDID" --allow-tab-reset \
  --baseline "$BASELINE" --candidate "$CANDIDATE" --pairs 20 \
  --primary testLaunchToSearchFocus/LaunchToSearchFocus --minimum-ms 10 \
  --max-regression-ms 15 --guard testResumeToAppReady=5 --output "$RUNS/confirmation"
```

The runner writes the schedule, product identities, script hashes and thresholds to `plan.json` before launching tests. A means baseline and B means candidate. Half the pairs run AB and half BA, shuffled using the recorded seed. Each batch keeps its own log, `.xcresult` and validated JSON. Failed tests, skipped tests and invalid measurements stop the run. Check `failure.json` and the batch log. Never drop slow samples or retry until a result passes.

### Read the report

`animation_wait_warnings` lists batches where XCTest reported a missing animation completion. This can add a minute per action while the app is already interactive. Check the action log against the interval before interpreting the result. A wait after the interval increases the run time only. A wait between measured inputs can change the result. Keep all samples and rerun the full comparison if automation affected a measured interval.

`report.json` and stdout contain the per-metric means, paired savings, standard deviation, order breakdown and confidence interval. Each pair contributes one baseline batch mean minus one candidate batch mean. Positive values mean faster. The runner uses a [paired Student t interval](https://www.itl.nist.gov/div898/handbook/prc/section3/prc311.htm) with conservative [95% critical values](https://www.itl.nist.gov/div898/handbook/eda/section3/eda3672.htm). This assumes independent, approximately normal paired differences. Zero observed variance yields no interval. Individual intervals do not provide simultaneous 95% coverage.

For up to 20 pairs, `randomization_p` tests whether swapping the builds could explain the observed difference under the assumption of no build effect. It compares the absolute mean saving with every equally balanced AB and BA schedule. `holm_p` adjusts these two-sided p-values across all measured intervals in the run. These checks assume random assignment and no carryover between batches. They do not account for previous experiments or for picking a winner after inspecting results.

Use these values to check which waits changed in a fresh comparison. They do not test the minimum useful saving or prove that a slowdown is within budget. The smallest possible p-value with eight balanced pairs is 2/70. Both fields are `null` above 20 pairs because the number of schedules grows quickly. The decision still uses the confidence bounds.

Only a verified device confirmation can return `confirmed`. The primary lower bound must exceed the minimum saving. Every other lower bound must exceed the negative of its allowed slowdown. One unclear result means the suite has not established the improvement. A device log without product launch paths returns `verify_builds` if all statistical checks pass. Review build identity independently. The runner never promotes simulator, calibration or screening results.

Exit status 0 means a completed calibration or screen, a dry run, or a successful confirmation. Status 1 means confirmation did not establish a win. Status 2 indicates invalid inputs or a failed run. Keep exploration results separate and avoid trying multiple finalists on the same confirmation data.

Run the local unit tests with `python3 -B iOS/performance/test_compare.py`. They do not launch the app.
