# App state restoration

The user quits the browser and opens it again. With "Reopen all windows and tabs from last session" on, their windows
come back where they were, with their tabs, in order, the same tab selected and each tab's back and forward history.
Otherwise one new window (or Fire Window) opens; the last session waits in History → "Reopen All Windows and Tabs From
Last Session" until something replaces it. Pinned tabs come back at every launch either way. Fire Windows and popup
windows never come back, and burning data with the Fire button (or on quit) drops the last session. If the browser
didn't quit as expected and the setting is off, it offers to restore the session. During a session, the user reopens
the last closed tab or window from the History menu or with Shift+Cmd+T.

## Sub-features

- `session-restore-setting`: Settings → General → On Startup picks between reopening the last session and opening a
  new Window or Fire Window.
- `session-restore-at-launch`: with the setting on, a relaunch brings back the regular windows, their frames and
  minimized state, tabs, tab order, selected tab and back/forward history.
- `session-pinned-tabs`: pinned tabs come back at every launch, whatever the setting.
- `session-reopen-last-session`: with the setting off, History → Reopen All Windows and Tabs From Last Session brings
  the last session back after launch.
- `session-reopen-last-closed`: History → Reopen Last Closed Tab (or Window), Shift+Cmd+T and History → Recently
  Closed reopen what this session closed.
- `session-crash-prompt`: after an unexpected exit, with the setting off, a popover offers Restore Session or No
  Thanks.
- `session-fire-interaction`: Fire Windows are never restored, and a burn (Fire button, or automatic clearing on
  quit) removes the last session; Settings warns about both.

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/DuckDuckGo/`). No feature flag gates any of these.

- `session-restore-setting`: Settings (cmd+,) → General → "On Startup" (`Preferences/View/PreferencesGeneralView.swift`),
  a radio group `PreferencesGeneralView.stateRestorePicker`:
  - "Reopen all windows and tabs from last session",
    `PreferencesGeneralView.stateRestorePicker.reopenAllWindowsFromLastSession`. Off by default.
  - "Open a new" followed by a pop-up with "Window" (default) or "Fire Window",
    `PreferencesGeneralView.stateRestorePicker.openANewWindow`, items `….openANewWindow.regular` and
    `….openANewWindow.fireWindow`. The pop-up is disabled while the reopen option is selected.
  - With reopen on and "Automatically Delete Data" or "Open Fire Window by default" on, a warning shows under the
    picker ("Your session won't be restored if Automatically Delete Data is turned on. …") with a "Go to Data
    Clearing Settings" button.
- `session-restore-at-launch`: turn the setting on, then quit (Cmd+Q, or DuckDuckGo → Quit) and open the app again.
  An automatic relaunch after an update restores the tabs whatever the setting.
- `session-pinned-tabs`: pin a tab (right-click the tab → "Pin Tab"), quit, open the app again. With the setting off,
  a window comes back only if it holds per-window pinned tabs, and with no regular tabs.
- `session-reopen-last-session`: History → "Reopen All Windows and Tabs From Last Session"
  (`HistoryMenu.reopenAllWindowsFromLastSessionMenuItem`, `Menus/HistoryMenu.swift`). Enabled only when this launch
  found a last session; it restores the regular tabs whatever the setting. Shift+Cmd+T reaches this item instead of
  Reopen Last Closed Tab while the app is in its initial state: one window, one New Tab Page, no pinned tabs.
- `session-reopen-last-closed`: History → "Reopen Last Closed Tab" (`HistoryMenu.reopenLastClosedTab`), titled
  "Reopen Last Closed Window" (`HistoryMenu.reopenLastClosedWindow`) when a window was closed last. Shift+Cmd+T outside
  the initial state. History → "Recently Closed" lists closed tabs and windows, and is disabled while empty. The
  menu's titles and ids are set when the menu opens.
- `session-crash-prompt`: the app exits without a normal quit (a crash, a force quit, `kill`), the setting is off and a
  last session exists. At the next launch a popover shows below the More options (⋯) button: "The browser didn't quit
  as expected", "Would you like to restore tabs from your previous session?", buttons "Restore Session"
  (`session.restore.prompt.accept`) and "No Thanks" (`session.restore.prompt.reject`)
  (`StateRestoration/View/SessionRestorePromptView.swift`). Debug → "Simulate crash" makes the app crash.
- `session-fire-interaction`: open a Fire Window (shift+cmd+N; cmd+N with "Open Fire Window by default"), or burn data with the Fire button, or turn on Settings
  → Data Clearing → "Automatically Delete Data" and quit. Data Clearing shows "Fire Windows won't be restored with
  your session." with a "Go to Startup Settings" button when "Open Fire Window by default"
  (`PreferencesDataClearingView.openFireWindowByDefault`) and the reopen setting are both on.

## Driving it

Preconditions:

- `LIVE = []` and `AUTOMATION = True`: set up pages with `navigate(fixture_url(token(…)))`.
- No flags to pin.
- A second launch is `relaunch()` (DuckDuckGo → Quit) or `relaunch(force=True)` (SIGKILL); `cleanup` stops the app
  with `kill`. The sub-features below marked "needs a second launch" are reachable that way but not proved yet.

Per sub-feature:

- `session-reopen-last-closed`: on one fixture page, `key("cmd+t")` and `navigate()` a second fixture page with
  another token, then `key("cmd+w")`. `click("History", nth=0)` (the menu bar item; see Gotchas), then
  `click("HistoryMenu.reopenLastClosedTab")`. Proof: the tab count is back to 2, `url()` contains the closed tab's
  token (the reopened tab is selected), and its tab title shows the token. Close it again and `key("shift+cmd+t")`
  for the same proof through the key equivalent. Proved by `examples/t8_reopen_closed_tab.py`. Reopen Last Closed
  Window is covered by `macOS/UITests/BrowsingHistoryTests.swift`
  (`test_reopenLastClosedWindowMenuItem_canReopenTabsOfLastClosedWindow`). Recently Closed is not driven.
- `session-restore-setting`: reachable but not driven: open Settings, press
  `PreferencesGeneralView.stateRestorePicker.reopenAllWindowsFromLastSession`. On its own it changes nothing the user
  sees until the next launch (see Preconditions); `verify.sh set-default <topic>
  preferences.startup.restore-previous-session bool true` before `build` sets it up for a run. The UI tests switch it
  with `preferencesSetRestorePreviousSession(to:)` in `macOS/UITests/Common/XCUIApplicationExtension.swift`.
- `session-restore-at-launch`: not proved yet: needs a second launch. Covered by
  `macOS/UITests/StateRestorationTests.swift`
  (`test_tabStateAtRelaunch_shouldContainTwoSitesVisitedInPreviousSession_whenReopenAllWindowsFromLastSessionIsSet`,
  `…_shouldContainNoSitesVisitedInPreviousSession_whenReopenAllWindowsFromLastSessionIsUnset`), which quit with
  Cmd+Q and relaunch. A future proof: tabs on two fixture pages, the second one selected, Cmd+Q, launch; proof is the
  tab count, the selected tab's `url()` and both tab titles.
- `session-pinned-tabs`: not proved yet: needs a second launch. No UI test relaunches with pinned tabs.
- `session-reopen-last-session`: not proved yet: the item is enabled only when the launch found a last session, and a
  VM run starts from a wiped container with none, so it needs a second launch. On this Mac the engineer's last session
  can enable it, but a proof must not depend on that. Covered only through the prompt tests below, which restore the
  same session.
- `session-crash-prompt`: blocked in every verify build: the app hides the prompt in a build with `DEBUG` that isn't
  a test run, and the CI configuration `prove` builds is such a build. Covered by
  `macOS/UITests/StateRestorationPromptTests.swift`
  (`test_sessionCanBeRestored_whenSessionRestoreDisabled_andAppRelaunchesAfterCrash`,
  `test_sessionRestorePromptCanBeClosed_whenSessionRestoreDisabled_andAppRelaunchesAfterCrash`), which launch with
  `CRASH_RESTORE_TEST`, force-terminate and relaunch.
- `session-fire-interaction`: not proved yet: needs a second launch. Covered by `macOS/UITests/Fire/FireWindowTests.swift`
  (`testFireWindowStateIsNotSavedAfterRestart`) and `macOS/UITests/Fire/FireWindowByDefaultTests.swift`
  (`testFireWindowByDefaultSessionRestoreInteraction`). The Settings warnings need no relaunch and are not driven.

## Gotchas

- An empty New Tab Page and Fire Window tabs aren't kept as recently closed: close a tab that shows a page, or
  Reopen Last Closed Tab stays disabled (the harness refuses a disabled target).
- The History menu bar item has no AX id, and a closed menu holds another item titled exactly "History" (0x0, off
  screen): `click("History")` is refused as ambiguous. The menu bar item is `nth=0`.
- The History menu sets Reopen Last Closed's title and id each time it opens: `click("History", nth=0)` first. Before the
  first open the item has neither `HistoryMenu.` id, so a `press` by that id finds nothing.
- Shift+Cmd+T is two entry points: Reopen All Windows and Tabs From Last Session in the initial state with a last
  session, Reopen Last Closed Tab otherwise. On this Mac the engineer's last session can make it restore their tabs:
  load a page before the first Shift+Cmd+T.
- A quit while the app is in its initial state deletes the last session instead of saving it, so a relaunch proof
  must leave a page open before Cmd+Q.
- The app saves its session about 1 second after a window or tab change, and again on a normal quit. After `kill` or
  a crash, only the last save remains.
- A session that two launches in a row found but didn't replace counts as stale and isn't restored automatically
  (crash-loop protection): a second relaunch with no change in between restores nothing.
- `cleanup` stops the app with `kill`, so on this Mac the next launch counts as an unexpected exit and fires
  `m_mac_unclean-exit_detected` at launch, before any `mark()`. The prompt itself stays hidden (verify builds are
  `DEBUG`). A VM run starts from a wiped container, which doesn't count as an unexpected exit.
- `m_mac_session_restored` fires daily and as a count (`m_mac_session_restored_daily`, `m_mac_session_restored_count`)
  only when regular tabs come back, not when only pinned tabs do.
