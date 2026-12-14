# Onboarding: Welcome flow

A new user's first window opens a Welcome tab instead of the browser. While it shows, the browser is locked: the
address bar reads "Welcome", New Tab and New Window do nothing, and the More options (⋯) button is off. The flow asks
for a few choices in order: make DuckDuckGo the default browser, keep it in the Dock, import data, show the bookmarks
bar, restore the last session at startup, show a home button, and keep Duck.ai in the address bar. It ends at a
junction where the user searches or asks Duck.ai, and that first query takes them to the results page or to Duck.ai,
where contextual onboarding's dialogs take over. Each choice changes the browser right away. Skipping one leaves the
default.

## Sub-features

- `onboarding-start`: the first window of a new install, or the next new window after Debug → Reset Onboarding,
  opens the Welcome tab at "Hi there.".
- `onboarding-locked-ui`: while the Welcome tab shows, the address bar reads "Welcome" and New Tab, New Window,
  More options and the Duck.ai entry points are off.
- `onboarding-set-default`: "Make DuckDuckGo Your Default" asks macOS to change the default web browser.
- `onboarding-dock`: "Keep in Dock" adds the app to the Dock.
- `onboarding-import`: "Import Now" opens the app's import window.
- `onboarding-customize`: "Show Bookmarks Bar", "Enable Session Restore" and "Show Home Button".
- `onboarding-address-bar-mode`: "Search & Duck.ai" or "Search Only" shows or hides the address bar's Search |
  Duck.ai toggle.
- `onboarding-top-sites`: a step that adds popular sites to favorites, for one cohort of an experiment.
- `onboarding-exit-search`: a search from the junction leaves for the duckduckgo.com results page and starts
  contextual onboarding's search path.
  The dialogs that follow have their own map: `contextual-onboarding.md`.
- `onboarding-exit-duckai`: Ask AI at the junction leaves for Duck.ai with the prompt and starts contextual
  onboarding's Duck.ai path.
- `onboarding-exit-start-browsing`: without the junction, "Start Browsing" leaves for duckduckgo.com.
- `onboarding-skip`: Debug → Skip Onboarding ends the flow at once, with no contextual onboarding after it.
- `onboarding-pixels`: each step fires its shown, clicked and completed pixels.
- `onboarding-relaunch`: quitting in the middle of the flow and opening the app again starts it over.

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/DuckDuckGo/`). The page's controls are web elements with no ids:
find them by their text. Its strings are from the onboarding special page in content-scope-scripts, which ships apart
from the browser.

- `onboarding-start`: a first launch with no onboarding finished. In a verify run, the harness skips it at launch.
  Debug → Reset Data → "Reset Onboarding" (`resetOnboarding:`) clears it and contextual onboarding's state, then
  File → New Window (Cmd+N) opens a window whose tab runs onboarding (`MainWindow/MainWindowController.swift`,
  `startOnboardingIfNeeded`). The window's tab is titled "Welcome". The page shows "Hi there." and
  "Let’s get started!".
- `onboarding-locked-ui`: nothing to open. `AddressBarViewController.passiveTextField` reads "Welcome";
  `NavigationBarViewController.optionsButton`, File → New Tab (`newTab:`) and the tab bar's
  `TabBarViewController.duckAIChromeTitleButton` are disabled.
- `onboarding-set-default`: step "Protections activated!" (1 of 4), "Make DuckDuckGo Your Default" or "Skip". The
  system dialog "Do you want to change your default web browser…" offers "Use “DuckDuckGo…”" and
  "Keep “Safari”".
  After it, the step reads "Excellent! Let’s move on." with "Next".
- `onboarding-dock`: step "Let’s get you set up!" (2 of 4), row "Keep DuckDuckGo in your Dock", "Keep in Dock" or
  "Skip". App Store builds show "Show Me How" instructions instead (row `dock-instructions`).
- `onboarding-import`: the same step's second row, "Import bookmarks and passwords", "Import Now" or "Skip". The
  rows show one at a time. A skipped row keeps a small "Keep in Dock" or "Import" button, and "Next" ends the step.
- `onboarding-customize`: step "Let’s customize a few things…" (3 of 4), one row at a time, each "Skip" or "Show
  Bookmarks Bar", "Enable Session Restore", "Show Home Button"; then "Next". Effects: the bookmarks bar
  (`BookmarksBarViewController.bookmarksBarCollectionView`), Settings → General → On Startup "Reopen all windows and
  tabs from last session" (`PreferencesGeneralView.stateRestorePicker.reopenAllWindowsFromLastSession`), and the
  home button left of the toolbar (`NavigationBarViewController.HomeButton`).
- `onboarding-address-bar-mode`: step "Want easy access to private AI Chat?" (4 of 4), "Search & Duck.ai"
  (preselected) or "Search Only", then "Next". Effect: `AddressBarButtonsViewController.searchModeToggleControl`
  shows, or not, while the address bar is focused. Settings → AI Features holds the same setting.
- `onboarding-top-sites`: "Want to add some popular sites to your favorites?", only for the treatment cohort of
  `onboardingFavoritesStepExperiment` (`Onboarding/TopSitesPickerExperiment.swift`).
- `onboarding-exit-search`: needs `onboardingSearchOrChat` (on by default) and macOS 13. After Search Only, the
  junction reads "Now, try a private search!"; after Search & Duck.ai, "Ready to get started?" with a "Search or ask
  AI" tab group ("Search" selected, "Ask AI"). Type in the "Search Privately" text area and press Return, or press a
  suggestion ("How to say "duck" in spanish", "Surprise me!").
- `onboarding-exit-duckai`: "Ready to get started?" → "Ask AI" → type in "Ask anything privately" or press a
  suggestion ("Plan a perfect day in London", "Explain the stock market like I’m 10").
- `onboarding-exit-start-browsing`: with `onboardingSearchOrChat` off, step 4's button is "Start Browsing".
- `onboarding-skip`: Debug → "Skip Onboarding" (`MainMenu.skipOnboarding`), at any step.
- `onboarding-relaunch`: quit (DuckDuckGo → Quit, or the app is killed) while a step shows, then open the app.
- `onboarding-pixels`: names as they fire, all with the `m_mac_` prefix.
  - Each step's completion, daily and count (`_daily`, `_count`): `onboarding_step-complete-welcome`,
    `…-get-started`, `…-private-by-default`, `…-system-settings`, `…-customize`; then
    `onboarding_final-step-complete` when the flow ends.
  - One per step and event (`event=shown|clicked`, `value=…`): `onboarding_welcome`, `onboarding_set-default`,
    `onboarding_add-to-dock`, `onboarding_import-data`, `onboarding_customization` (value: the rows taken, comma
    separated, or `dismiss`), `onboarding_search-experience` (`search_only`, `search_plus_duckai`),
    `onboarding_search-chat-toggle` (`custom_search`, `suggested_search`, `custom_chat`, `suggested_chat`).
  - `aichat_onboarding_toggle_preference_on|off` (daily and count) when the address bar choice is sent, and
    `aichat_onboarding_finished_toggle_on|off` when the flow ends.

## Driving it

Preconditions:

- `AUTOMATION = True` for `url()`. `LIVE = ["duckduckgo.com", "improving.duckduckgo.com"]` for a search exit, plus
  `"duck.ai"` for the Duck.ai exit. The steps themselves load nothing live.
- Pin `onboardingFavoritesStepExperiment` off, or a random cohort adds the top sites step. This covers only the
  experiment-off path: on `--target mac`, a cohort assigned earlier still shows the step. Pin
  `onboardingSearchOrChat` to the exit you prove.
- Run onboarding proofs in a VM. On `--target mac` they reset your Debug app's onboarding and leave the choices they
  made (for example Search Only in the address bar).
- In a VM, `build` skips onboarding at launch. Start each proof with `press("resetOnboarding:")` (it presses the
  item while its menu is closed and reports no change), `mark()`, then `key("cmd+n")`. The new window is the front
  window, so `tab_count()` counts only the Welcome window. The first window stays behind it with a New Tab Page.
- `--target vm-1` for the default browser and the Dock. Both live outside the app and outside the VM reset: put them
  back after a run (Gotchas).

Per sub-feature:

- `onboarding-start`: proof is `find("Hi there.")` after Cmd+N. Proved by `examples/t13_onboarding.py`.
- `onboarding-locked-ui`: `find("AddressBarViewController.passiveTextField")` has `value="Welcome"`, and
  `key("cmd+t")` leaves `tab_count()` at 1. The harness can't read an element's enabled state, and refuses to press a
  disabled one, so the lock is proved by its effect. Proved by `examples/t13_onboarding.py`. The options button and
  the address bar's Duck.ai button are covered by `macOS/UITests/OnboardingAndPromos/OnboardingUITests.swift`
  (`goToAIChatStep`, `testDuckAIIsUnavailableDuringOnboarding`, `testPassiveAddressBarShowsWelcomeMessage`).
- `onboarding-set-default`: press "Make DuckDuckGo Your Default". The system dialog belongs to CoreServicesUIAgent,
  outside the app's tree: take a screenshot of the VM's screen, then answer it with a raw `ax click` at its first
  button over ssh (on vm-1 it was at x 1120, y 476). Proof: the app macOS opens https links with is the verify app,
  read in the VM by a helper built on the host (it prints
  `NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https:")!)`; `defaults read` of the LaunchServices
  plist lags behind), and Settings opens on Default
  Browser with "DuckDuckGo is your default browser". Skipped: Safari stays the default, and Settings' sidebar shows
  Default Browser "Off". Verified in a VM; not in an example, because the dialog sits outside the app.
- `onboarding-dock`: press "Keep in Dock". Proof: `defaults read com.apple.dock persistent-apps` in the VM lists the
  verify app, a screenshot of the VM's screen shows its icon in the Dock, and Settings shows "DuckDuckGo is added to
  the Dock.". Skipped: Settings → General shows "DuckDuckGo is not added to the Dock." (`examples/t13_onboarding.py`).
- `onboarding-import`: press "Import Now"; the import window opens in the app; press "Cancel". Proof: the window
  shows (screenshot) and `onboarding_import-data` fires `clicked`, with no `confirmed`. A real import is not driven.
- `onboarding-customize`: press each row's button. Proof after the exit: `find` matches the bookmarks bar and the
  home button, and Settings (Cmd+,) → `PreferencesSidebar.generalButton` shows the reopen radio with `value="1"`.
  Skipped: neither element exists and the reopen radio has `value="0"` (`examples/t13_onboarding.py`).
- `onboarding-address-bar-mode`: after the exit, `key("cmd+t")` focuses a new tab's address bar; the toggle shows
  for Search & Duck.ai and is absent for Search Only (`examples/t13_onboarding.py`).
- `onboarding-top-sites`: blocked. `FLAGS` pins flags on or off but not a cohort: the experiment's cohort override
  is a string key in the app group's defaults, which `prove` can't set. Pinned off in every proof here.
- `onboarding-exit-search`: `click("Search Privately", nth=0)`, `type(f"ducks {token}")`, `key("return")`. Proof:
  `url()` contains the token and duckduckgo.com, and the search path's first dialog, "That’s DuckDuckGo Search!"
  with "Got it", shows above the results. The UI is unlocked: Cmd+T opens a tab. Proved by
  `examples/t13_onboarding.py`; suggestions are covered by `OnboardingUITests` (`testSearchOnlyToSearch`,
  `testSearchAndDuckAIToSearch`).
- `onboarding-exit-duckai`: `click("Ask AI")`, then press "Plan a perfect day in London". Proof: `url()`
  contains duck.ai, the prompt shows in Duck.ai's page, the address bar reads "Duck.ai", and Cmd+T opens nothing:
  the Duck.ai path keeps the browser locked. Its first dialog is "That’s Duck.ai!" with "Try it", and the Fire
  button is highlighted. Verified in a VM; the answer streams from the live model, so it isn't in an example.
- `onboarding-exit-start-browsing`: pin `onboardingSearchOrChat` off, press "Start Browsing". Proof: one tab, `url()`
  contains duckduckgo.com, no `onboarding_search-chat-toggle`, and the default path's first dialog, "Try a search!"
  with search suggestions, shows on the home page. Verified in a VM. Covered by `OnboardingUITests`
  (`testOnboardingToBrowsing`).
- `onboarding-skip`: press `MainMenu.skipOnboarding`. Proof: the tab becomes a New Tab Page, Cmd+T opens a tab,
  `onboarding_final-step-complete_daily` doesn't fire, and a search shows no contextual dialog. Verified in a VM.
- `onboarding-pixels`: `mark()` before Cmd+N, then `expect_pixel` by name after the action that fires it. The
  values above come from `pixels.json` of these runs.
- `onboarding-relaunch`: quit after two steps ("Let’s get you set up!" showing), then `relaunch()`. Proof: the
  relaunched app opens one Welcome tab at `duck://onboarding` on "Hi there." (the flow starts over, not where it was),
  the passive address bar reads Welcome and Cmd+T still opens no tab. The same after `relaunch(force=True)`. Observed
  once in a VM, both quits; not in an example.
- Blocked: macOS 12 (Settings exit, `dismissToSettings`), the App Store Dock instructions row, and the Chrome
  extension option on "Hi there." (needs Chrome installed and `onboardingChromeExtension`). The page can send
  `requestAddToDock`, `setBlockCookiePopups` and `setDuckPlayer`, which the app doesn't handle; this flow doesn't
  send them.

## Gotchas

- A raw `ax click` that answers the default browser dialog needs the screen layout of vm-1 (2240 × 1260 points).
  Take a screenshot of the VM's screen (`screencapture` over ssh) to check the dialog before clicking.
- The default browser dialog outlives the app: `cleanup` kills the app and leaves the dialog on the VM's screen,
  where it waits until something answers it.
- The default browser and the Dock aren't part of the VM reset. After a run that changes them, make Safari the
  default again (`NSWorkspace.setDefaultApplication`, then answer "Use “Safari”") and remove the `verify-` entries
  from `com.apple.dock persistent-apps`. While DuckDuckGo stays the default, the next run gets no dialog, and a
  raw click lands on the page.
- Don't run `swift` or `osascript` in the VM: it has no developer tools, so `swift` opens their installer, and
  `osascript` waits on an automation permission prompt. Build helpers on the host and copy the binary.
- `find` matches by substring: "Ask AI" also lists the tab group "Search or ask AI", and "Search Privately" lists
  the text area and its placeholder. `click` only counts the exact match, so `click("Ask AI", nth=1)` fails.
- Search & Duck.ai is preselected. Keeping it sent nothing in these runs, so `aichat_onboarding_toggle_preference_on`
  didn't fire; only a change to Search Only fired `…_off`. Observed, not confirmed as intended: check with the pixel's
  owners before relying on either.
- `onboarding_welcome` `shown` fires on the first launch, before the harness skips onboarding, and the pixel is
  unique by name and parameters: after a reset it is `Skipped`. Prove the welcome step by
  `onboarding_step-complete-welcome_daily` instead.
- The address bar's own Duck.ai button (`AddressBarButtonsViewController.aiChatButton`) isn't on the default layout
  at all, so its absence during onboarding proves nothing there.
- The "Open a new" On Startup radio has no id on current macOS: read the reopen radio's value instead.
- Cmd+, opened Settings on Default Browser, not General, once. Press `PreferencesSidebar.generalButton` before
  reading On Startup.
- After "Start Browsing", the duckduckgo.com page's search box takes the caret, and the address bar shows no toggle
  (observed once).
- The page's texts are labels of a front end that ships apart from the browser: a copy change breaks a check that
  reads them, and it fails loudly.
