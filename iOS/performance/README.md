# Local browser performance tests

Use a dedicated test installation. **Setup replaces all normal and Fire tabs in the Alpha app.** It also marks onboarding complete and enables the keyboard on new tabs.

1. Open `iOS/DuckDuckGo-iOS.xcodeproj` in Xcode.
2. Select the **iOS Performance UI Tests** scheme and an iPhone simulator.
3. Run Product → Test. The scheme runs only `BrowserPerformanceTests` in the existing `AtbUITests` target. It uses optimized Alpha with the debugger and coverage off.
4. Check the measurements in the test report. XCTest runs one warm-up and records three samples by default. Use the simulator to check the measurements. Compare app performance on a dedicated iPhone.

For a physical iPhone, use development signing for Alpha and its extensions. Set `DDG_PERFORMANCE_ALLOW_TAB_RESET=1` in the test runner environment only on a disposable installation. Use a local copy of the scheme for environment variables. Keep auto-clear and App Lock off and use the software keyboard.

To compare builds, see [Run a paired experiment](#run-a-paired-experiment). The runner requires Python 3.9 or later, Xcode and the MobileBuildMCP CLI.

## Measurements

| Test | Timed interval | Behavior check |
| --- | --- | --- |
| `testLaunchToSearchFocus` | App delegate launch callback to new-tab input focus | Type without tapping the field and check its value. |
| `testRestore1Tab`, `testRestore10Tabs`, `testRestore50Tabs`, `testRestore100Tabs` | App delegate launch callback to the saved page finishing and two animation frame callbacks | Check the selected page, working button, Back control and total tab count. |
| `testResumeToAppReady` | Return from background to the end of the app-ready callback | Check that a live page counter survives the return. |
| `testSubmitToCoverRemoved` | URL submission to removal of the page cover | Check the destination heading and tap a button. |
| `testSearchResults` | Search submission to removal of the results cover | Serve a result only for the expected query and interact with the page. |
| `testNewTabToKeyboard` | New Tab action in the switcher to the keyboard appearing | Type without tapping. Check that the first tab and its counter survived. |
| `testSwitchBetweenLoadedTabs` | Tab selection to completion of switcher dismissal | Alternate between two loaded tabs. Check each heading and its own live counter. |
| `testBackAndForward` | Each toolbar action to the destination finishing and two animation frame callbacks | Check both pages and their independent counters on every round trip. Back and Forward produce separate samples. |

All five launch tests also record XCTest's system launch duration through main-thread responsiveness. The intervals overlap. Keep them separate. These are repeat process launches with warm caches. Resume measures an immediate return from a running background process. App callbacks and animation frames approximate readiness. They cannot prove when a frame reached the display.

Each test backgrounds and terminates a blank session first. This keeps a previous idle period from opening a new tab over the page under test. The restoration, Back and Forward timers require the expected URL in the selected web view. A placeholder page cannot end them.

The restoration tests seed normal tab records in a separate process. Only the selected tab needs to load. The test follows a link, backgrounds the app and terminates it. Each measured launch uses the saved session without a launch profile. This measures the effect of more saved tabs with the same active page. It does not load 100 web views. The new-tab and tab-selection intervals exclude opening the switcher.

The test runner serves small pages on loopback. Search uses the regular query submission path with a synthetic result. It excludes live search service latency. The search and pixel base URLs point to loopback. Autocomplete and other services can still access the network. For an offline comparison, isolate the device from external traffic. Keep the configuration identical in both runs.

## Export the samples

From the repository root, set `RESULT_BUNDLE` to the path of the run's `.xcresult` bundle. Use Python 3 and the Xcode command-line tools.

```sh
python3 iOS/performance/results.py "$RESULT_BUNDLE" > samples.json
```

A full run should have 11 passing tests and 17 sets of measurements. The exporter checks each metric identifier, unit and sample count. It rejects skips, unexpected tests, duplicate runs and missing or invalid durations. Use the test name **and** metric identifier to match rows across builds. Keep the raw result bundles alongside the JSON.

For a shorter run, select one test in Xcode. Set `DDG_PERFORMANCE_ITERATIONS` in the test runner environment to change the sample count. For example, after running only the search test with five iterations, use

```sh
python3 iOS/performance/results.py "$RESULT_BUNDLE" --test testSearchResults --iterations 5
```

To check timing, run the search or URL test once normally, then repeat with `DDG_PERFORMANCE_DELAY_PAGE=1`. The fixture delays the response by 250 ms. Look for a similar increase. Remove the variable before comparing builds.

With XcodeBuildMCP, select the project, scheme, Alpha configuration and dedicated simulator by UDID. Use `test_sim` with `-parallel-testing-enabled NO` and a unique `-resultBundlePath` in `extraArgs`. For one journey, add an argument such as `-only-testing:AtbUITests/BrowserPerformanceTests/testSearchResults`. Pass iteration and calibration settings through `testRunnerEnv`. A full run can outlast the tool timeout. Check the test log and result bundle before starting another run.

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

Keep the resulting `.xctestproducts` directory. Set `BASELINE` to its absolute path. Build again after the change and set `CANDIDATE` to the second path. Keep the original baseline for final confirmation. For a phone, use `mobilebuildmcp device build --device-id "$UDID"` with the same project, scheme and build options. Pass `--device` instead of `--simulator` to the comparison runner. Simulator products cannot run on a phone.

The runner checks the product configuration and hashes the apps and test runners. If the compiled runners differ, it copies the baseline runner, including its fixtures, into a temporary copy of the candidate product. It leaves both originals unchanged. The app itself contains the timing points. Review changes around them before accepting a win.

### Calibrate

Run the baseline on both sides to estimate the noise. For a quick simulator check, create a local directory for the results and run

```sh
RUNS=$(mktemp -d /private/tmp/browser-performance.XXXXXX)
python3 iOS/performance/compare.py calibrate --simulator "$UDID" --allow-tab-reset \
  --baseline "$BASELINE" --primary testResumeToAppReady --pairs 2 \
  --minimum-ms 5 --target-ms 10 --output "$RUNS/noise"
```

Two pairs exercise the runner. Use a larger phone pilot, for example 12–20 pairs, to estimate noise for the journey you plan to optimize. Use a persistent directory for `RUNS` when keeping results across sessions. Inspect the savings in chronological order and by run order. Investigate trends, large order differences and a `check_noise` status before trusting the estimate. The runner cannot detect every source of drift or thermal throttling.

`estimated_pairs` is a planning estimate for about 80% power for one metric. The primary calculation uses the gap between the expected and minimum useful saving. For a secondary metric it assumes no change and uses the allowed slowdown. The estimate uses the pilot's paired standard deviation and a [sample-size approximation](https://www.itl.nist.gov/div898/handbook/prc/section2/prc222.htm). It cannot guarantee power for all checks together. For confirmation, calibrate with `--all`, the intended regression budgets and the same iteration count. Choose a fixed even pair count before examining any confirmation data. Budget for two full suite runs per pair.

### Screen a candidate

Choose one primary wait before editing. Use Time Profiler and the os_signpost instrument separately to locate work inside the interval and work deferred past it. Filter for subsystem `com.duckduckgo.instrumentation` and category `BrowserPerformance`. Preserve animations, privacy behavior and the first interaction after the timed action.

```sh
python3 iOS/performance/compare.py screen --device "$UDID" --allow-tab-reset \
  --baseline "$BASELINE" --candidate "$CANDIDATE" --pairs 4 \
  --primary testLaunchToSearchFocus/LaunchToSearchFocus --minimum-ms 10 \
  --guard testLaunchToSearchFocus/SystemLaunch=15 --output "$RUNS/screen-01"
```

For single-metric tests use the test name. For a launch test append `/SystemLaunch` or its local metric (`/LaunchToSearchFocus` or `/LaunchToRestoredPage`). For history append `/BackToPage` or `/ForwardToPage`. Repeat `--guard TEST/METRIC=MS` to include other tests or override a default limit. Use `--iterations` to change the three samples per batch. More iterations do not replace independent pairs.

### Confirm one finalist

Reserve fresh runs for the final candidate. Use the same primary and budgets selected before experimentation. Confirmation automatically runs all 11 tests. The following numbers illustrate the syntax. Replace them with calibrated values.

```sh
python3 iOS/performance/compare.py confirm --device "$UDID" --allow-tab-reset \
  --baseline "$BASELINE" --candidate "$CANDIDATE" --pairs 20 \
  --primary testLaunchToSearchFocus/LaunchToSearchFocus --minimum-ms 10 \
  --max-regression-ms 15 --guard testResumeToAppReady=5 --output "$RUNS/confirmation"
```

The runner writes the schedule, product identities, script hashes and thresholds to `plan.json` before launching tests. A means baseline and B means candidate. Half the pairs run AB and half BA, shuffled using the recorded seed. Each batch keeps its own log, `.xcresult` and validated JSON. Failed tests, skipped tests and invalid measurements stop the run. Check `failure.json` and the batch log. Never drop slow samples or retry until a result passes.

### Read the report

`report.json` and stdout contain the per-metric means, paired savings, standard deviation, order breakdown and confidence interval. Each pair contributes one baseline batch mean minus one candidate batch mean. Positive values mean faster. The runner uses a [paired Student t interval](https://www.itl.nist.gov/div898/handbook/prc/section3/prc311.htm) with conservative [95% critical values](https://www.itl.nist.gov/div898/handbook/eda/section3/eda3672.htm). This assumes independent, approximately normal paired differences. Zero observed variance yields no interval. Individual intervals do not provide simultaneous 95% coverage.

Only a verified phone confirmation can return `confirmed`. The primary lower bound must exceed the minimum saving. Every other lower bound must exceed the negative of its allowed slowdown. One unclear result means the suite has not established the improvement. A device log without product launch paths returns `verify_builds` if all statistical checks pass. Review build identity independently. The runner never promotes simulator, calibration or screening results.

Exit status 0 means a completed calibration or screen, a dry run, or a successful confirmation. Status 1 means confirmation did not establish a win. Status 2 indicates invalid inputs or a failed run. Keep exploration results separate and avoid trying multiple finalists on the same confirmation data.

Run the local unit tests with `python3 -B iOS/performance/test_compare.py`. They do not launch the app.
