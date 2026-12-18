# Personal Information Removal

- PIR changes can cross repositories.

The user opens Personal Information Removal (PIR) from the More options menu. A tab loads the PIR dashboard, a web
page served from static-pages at duckduckgo.com/dbp. There they enter their name, birth year and address, start a
scan of data broker sites, and see the records found and the removal requests in progress. Signed out, they get the
free scan, which finds records but doesn't remove them. A subscriber gets removal too.

**Where PIR lives**

- [More options](../../../../macOS/DuckDuckGo/NavigationBar/View/MoreOptionsMenu.swift) opens the free scan or subscriber dashboard.
- [The macOS browser](../../../../macOS/DuckDuckGo/DBP/DataBrokerProtectionManager.swift) connects the app to PIR.
- [DataBrokerProtection-macOS](../../../../macOS/LocalPackages/DataBrokerProtection-macOS/) runs the background agent and the Debug runner.
- [DataBrokerProtectionCore](../../../../SharedPackages/DataBrokerProtectionCore/) handles scans, opt-outs and the dashboard handshake.

## Sub-features

- `pir-dashboard-open`: the More options menu opens the PIR dashboard in a new tab at
  `duck://personal-information-removal`.
- `pir-dashboard-url`: the dashboard page loads from the Web UI URL, production or a custom URL such as a local
  static-pages build.
- `pir-profile-scan`: saving the profile on the dashboard schedules a scan of every broker the app has.
- `pir-debug-mode-scan`: the Debug menu's debug mode runner scans one broker JSON for one profile and lists the records
  found, without saving anything to the PIR database.

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/DuckDuckGo/` unless named). Menu items get their action's
selector name as AX id, with a colon when the action takes the menu item.

- `pir-dashboard-open`:
  - Signed out, choose More options (`NavigationBarViewController.optionsButton`) → "Free Personal Information Scan" (`openFreemiumDBP:`).
  - The free scan requires purchase support and, on App Store builds, a US storefront.
  - Subscribers use More options → "DuckDuckGo Subscription" → "Personal Information Removal" (`openDataBrokerProtection:`).
- `pir-dashboard-url`: Debug → Personal Information Removal → Web UI → "Use Custom URL..." (`useWebUICustomURL`)
  opens the "Custom Web UI URL" sheet.
  - Enter the full URL.
  - Press Return.
  - "Use Production URL" (`useWebUIProductionURL`) restores production.
  - "Current URL: …" shows the URL saved in the shared PIR defaults (`urlType`, `customURLValue`).
- `pir-profile-scan`: follow `.agents/skills/verify-static-pages/features/pir-dashboard.md` in the selected static-pages checkout.
  Signed-out users choose "Try for Free". Subscribers choose "Get Started". Both go to the names form.
- `pir-debug-mode-scan`: Debug → Personal Information Removal → "Run Personal Information Removal Debug Mode"
  (`runCustomJSON`). The window has a broker list, a JSON editor (`DataBrokerRunCustomJSONView.brokerJSON`), the
  fields "First name", "Last name", "City", "State (two characters format)", "Birth year (YYYY)" and "Age (years)",
  and "Run" (`macOS/LocalPackages/DataBrokerProtection-macOS/Sources/DataBrokerProtection-macOS/Debug/`).

## Driving it

Preconditions:

For dashboard-only changes, build and serve static-pages. Use its browser proofs for the web flow.
For an app check, reuse a compatible stopped Debug build when available. Record its revision and bundled dependencies.
Use [launch_settings](../examples/t13_pir_dashboard.py) to set, read back and restore the local URL and free scan flag around the app session.
Use the menu only when testing the setting itself. The URL changes the page source, not the broker list.

For native or bundled script changes, build the changed app and agent. The `prove` command below always builds.
The proof in `examples/t13_pir_dashboard.py` checks dashboard entry and the handshake. It never submits the form.

To run the example:

- Use `--target mac` because the VM cannot reach the local fake broker.
- Use a signed-out Debug build with the laptop lid open.
- Start the static-pages preview.
- Set `PIR_DASHBOARD_URL` to its local base URL, such as `http://localhost:8080/dbp`.
- Only for a separate broker diagnostic, run `pnpm start:all` in pir-fake-broker.
  - The search page uses port 3000 and the API uses port 3001.
  - The proof adds John Smith in Dallas, TX, age 63, only if the record is missing.
- To test local content-scope-scripts, run the following command from the apple-browsers root.
  - `.agents/skills/verify-macos-browser/scripts/use-local-content-scope-scripts.sh use <checkout>`
  - This builds the checkout and points BrowserServicesKit at it.
- Quit `/Applications/DuckDuckGo Debug PIR verify.app` before running the proof.
- From the apple-browsers root, set `$V` as described in [the verify skill](../SKILL.md).
- Run `$V prove .agents/skills/verify-macos-browser/examples/t13_pir_dashboard.py --target mac`.
- If you switched packages, restore them in the same checkout even if the proof failed.
  - Run `.agents/skills/verify-macos-browser/scripts/use-local-content-scope-scripts.sh restore`.
  - Restore keeps the backup if you edited `Package.swift` after switching.

Per sub-feature:

- `pir-dashboard-open` opens the free scan.
  - The proof enables `freemium.dbp.feature.flag.override` in the Debug PIR preferences and restores its previous value on exit.
  - Stop if the free scan is unavailable.
  - Never click the subscription purchase action.
  - Check that a new tab opens at `duck://personal-information-removal`.
- `pir-dashboard-url` sets and reads back the custom Web UI URL in the Debug PIR preferences before launch.
  - Check that the web view renders content at that origin and path.
  - Require a handshake reply in this app's log after opening the dashboard.
  - Report a warning when the dashboard sends version 10 and the Mac returns 12 with `success=false`.
    The page uses the returned version to discover features.
  - Reject other mismatches, malformed requests and missing or conflicting replies.
  - Restore the previous URL even if the check fails.
- `pir-profile-scan` saves the profile and schedules scans. Use an isolated empty test store.
  - Before "Scan", confirm both the app and background agent use only local fake brokers and cannot refresh real instructions. Otherwise stop and report native scan results as unproven.
  - Check the submitted profile, then the expected result in the same dashboard session. Never seed the profile when testing the form.
  - For results-only tests, [seeding](../../../../macOS/DuckDuckGo/DBP/DataBrokerProtectionManager.swift) can sign out a Debug account and start scans immediately. Before launch, require a disposable signed-out store, fake-only routing in both processes and an explicit fake broker subset. Skip seeding if any check fails. Never reset an existing user's store.
- `pir-debug-mode-scan` is a separate broker diagnostic. Only when requested, set `PIR_RUN_BROKER_DIAGNOSTIC=1` for the example. It cannot prove a dashboard result.
  - Call `mac.press("runCustomJSON")`.
  - Replace the editor text with the bundled `fakebroker.com.json`.
  - Fill in the test profile.
  - Check that Hide WebView is on and the runner has no matching result before pressing Run.
  - Check for an exact "John Smith" result in the window with the JSON editor.

## Gotchas

- The login item requires the app in `/Applications`.
  - The proof sets `CONFIGURATION = "Debug"` and `INSTALL_AS = "PIR"` for its own copy.
  - Running from DerivedData shows "Move DuckDuckGo App to Applications".
- For a permissions error, check whether macOS is waiting for approval of the "DuckDuckGo Personal Information Removal" login item.
- The fake broker proof leaves the shared Debug profile alone.
- For sign-in limits, see [Subscriptions](./subscriptions.md).
- A custom Web UI URL left behind points every later Debug run at it, even after its server stops: the dashboard tab
  stays blank.
