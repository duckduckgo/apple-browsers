# Return after inactivity

When the user comes back to the app after being away for at least a threshold, the app shows either a New Tab Page
or the tab they left, depending on Settings > General > After Inactivity. The New Tab Page can carry a "Return to"
card that leads back to the last used tab. A return shorter than the threshold always shows the tab the user left.
iPhone and iPad choose different defaults, and on iPhone the default also depends on whether the install is new.
The code calls the feature idle return (`showNTPAfterIdleReturn`, `IdleReturnEvaluator`, the `ntp_after_idle`
pixels); the app calls it After Inactivity. Both names mean this feature.

## Sub-features

- `idle-return-new-tab` shows a New Tab Page on a return past the threshold when After Inactivity is Open New Tab.
- `idle-return-last-used-tab` keeps the page the user left when After Inactivity is Open Last Used Tab.
- `idle-return-default` picks the After Inactivity option when the user hasn't chosen one, by device and install.
- `idle-return-card` offers the Return to card on the after-idle New Tab Page, and its menu.
- `idle-return-settings` sets the option, the Inactivity Timer and the ‘Return to’ Shortcut in Settings > General.
- `idle-return-threshold` decides how long away counts as inactive.
- `idle-return-cold-launch` applies the same choice when the app was closed and is launched again.

## How to get to it (user POV)

| Path | iPhone | iPad |
| --- | --- | --- |
| Return below the threshold | The tab the user left, unchanged. | The same. |
| Return past the threshold, Open New Tab | A New Tab Page opens in a new tab, with the card when the shortcut is on. | The same. |
| Return past the threshold, Open Last Used Tab | The tab the user left. | The same. |
| Default with no choice saved, new install | Open New Tab, saved on the first return that reads it. | Open Last Used Tab, not saved. |
| Default with no choice saved, existing install | Open New Tab while `defaultExistingIPhoneUsersToNewTabAfterIdle` is on, otherwise Open Last Used Tab. Neither is saved. | Open Last Used Tab, not saved. |
| Return to card | Tap `id=NewTabPage.escapeHatch.card` (label `Return to <title>, <host>`) to switch to the tab. `id=NewTabPage.escapeHatch.moreButton` opens Last Used Tab, Close Last Used Tab, Delete Tab, After Inactivity (opens Settings > General) and Hide ‘Return to’ Shortcut. The card has no Fire button. Swiping the card left closes the tab. | The same card and menu ids, but the menu has no Delete Tab. The card's Fire button, `id=NewTabPage.escapeHatch.fireButton` (label `Delete Tab`), deletes the tab. iPad keeps this older card even with `newTabPageRedesign` pinned on, because the redesign is iPhone only. |
| Return from a Fire Tab | An empty Fire Tab opens, without the card. | The same. |
| Leave from an empty tab, past the threshold | A warm return leaves the empty tab as it was. A cold one adds the card for the last tab that had a page, which can be a Fire Tab (the card is then titled Last used Fire Tab). | The same. |
| Return through a link | The linked page, with no New Tab Page and no card, whatever the option. | The same. |
| Return with a screen open | Past the threshold with Open New Tab, the app closes the screen (Settings, for example) and shows the New Tab Page. Below the threshold the screen stays. | The same. |
| Return with App Lock on | The app covers itself and asks for the device passcode. After unlocking, the return goes on as without the lock. | The same. |
| Settings | Browsing menu > Settings > General (`id=Settings.Main.General`). The After Inactivity picker is a button labelled with the current option. The Inactivity Timer and the ‘Return to’ Shortcut switch show only with Open New Tab. With Open New Tab and a timer other than None, the footer names the threshold in use. | The same screen, in the Settings popover. |

The section exists only while `showNTPAfterIdleReturn` is on. The Inactivity Timer offers None, 1 minute, 5, 10 and
30 minutes, 1 hour and 12 hours. None means every return counts as inactive.
The New Tab Page's own content is in [Address bar](address-bar.md) and [Toolbar](toolbar.md). Switching tabs is in
[Toolbar](toolbar.md) too.

The `inactivityNotification` subfeature is not part of this map. It schedules a local notification after days
away, which brings the user back but doesn't decide what the app shows when they return.

## Driving it with verify-ios

Preconditions:

- Pin every flag the path depends on: `showNTPAfterIdleReturn`, `defaultExistingIPhoneUsersToNewTabAfterIdle`,
  `idleReturnNewTabPageAtLaunch`, `idleReturnNewTabPageOnForeground` and `idleReturnLaunchWaitProtection`. The two
  draw flags default to internal users only.
- Set `PROFILE = {"debug.idleReturnThresholdSeconds": 5}` so a return past the threshold takes seconds. The debug
  value wins over the Inactivity Timer, so a proof of the timer leaves it out and reads the footer instead.
- `steps.fresh_start(ios)` gives a new install. `steps.fresh_start(ios, install_statistics=True)` gives an existing
  one: the install starts with an ATB, which is what the app checks on its first launch.
- Leave and come back with `steps.leave_and_return(ios, away=<seconds>)`. Add `cold=True` for a launch in place of
  the warm return, or `link=<url>` for a return through a link.
- There are no launch profile keys for After Inactivity, the Inactivity Timer or the ‘Return to’ Shortcut. Set them
  in Settings > General during the proof. Keys for them would let a proof start on a chosen option.
- `idleThresholdSeconds` in the privacy configuration has no local override. Serve an edited copy of the embedded
  configuration, as in [Shared steps](shared-steps.md), and leave out the debug threshold and any Inactivity Timer
  choice, which both win over it:

  ```python
  CONFIG = steps.embedded_privacy_config()
  CONFIG["features"]["iOSBrowserConfig"]["features"]["showNTPAfterIdleReturn"]["settings"]["idleThresholdSeconds"] = 60
  PROFILE = {"internalUser": True, "privacyConfigURL": steps.serve("privacy-config-idle-60.json", CONFIG)}
  ```

  The value must be one of the Inactivity Timer's values, or the app ignores it.

### Steps

- **Return through a link.** Turn the fixture URL into `ddgQuickLink://127.0.0.1:<port>/…` so the app, not Safari,
  opens it, and pass it as `steps.leave_and_return(ios, away=8, link=url)`. Check the linked token and
  `ios.expect_no_pixel(f"m_ntp_after_idle_ntp_shown_after_idle_count_ios_{ios.form_factor}")`. Pixel checks match
  the full name, so the bare stem would pass even if the pixel fired.
- **Return with App Lock on.** Turn on `id=Settings.General.ApplicationLock label=""`. After `ios.activate`, or
  `ios.launch(locked=True)` for a cold return, `steps.unlock_device(ios, timeout=20)` must return True: that proves
  the lock showed. Then check the return as usual.
- **Return with a screen open.** Leave from Settings > General with `ios.home()` and come back with `ios.activate`.

- **Return past or below the threshold.** Open a fixture page, then `steps.leave_and_return`. Check the URL and the
  fixture token for a kept page, or `ios.expect_no_web_page()` and the card for a New Tab Page.
  `examples/t16_return_after_inactivity.py` does both returns on each device's default.
- **Choose the option.** Open Settings > General. The closed picker is the button labelled with the current
  option, so read which of `role=button label="Open New Tab"` and `role=button label="Open Last Used Tab"` is
  there with `ios.find`, tap it, then tap the other option in the menu. Check that the picker shows it and that
  `label="Inactivity Timer"` appears only for Open New Tab; at large text sizes scroll to the timer before checking
  it. Close Settings with `steps.close_settings` before leaving the app.
- **Set the timer.** Tap the current interval, such as `role=button label="30 minutes"`, then the new one. Check
  the footer: `Choose what you see when you return to DuckDuckGo after 1 minute of inactivity.`, or
  `Choose what you see when you return to DuckDuckGo.` for None.
- **Turn the card off or on.** Tap the shortcut's own switch, `role=switch label="" nth=1`. Read its state from the
  labelled row: `ios.get('role=switch contains="Shortcut"')` returns `"1"` or `"0"`.
- **Use the card.** Tap the card and check the fixture URL. For the menu, tap the more button, then an item:
  `role=button contains="After Inactivity"`, `role=button contains="Hide ‘Return to’"` or
  `role=button label="Close Last Used Tab"`. After Close Last Used Tab the card collapses into a tab switcher pill:
  `id=NewTabPage.escapeHatch.showAll` on iPhone, `id=NewTabPage.escapeHatch.tabSwitcher` on iPad. Both ids are
  already there next to the card, so prove the close with `steps.expect_tab_count`.
- **Delete the tab from the card.** On iPhone tap the more button, then `role=button label="Delete Tab"`. On iPad tap
  `id=NewTabPage.escapeHatch.fireButton`. A regular tab asks first: `id=Fire.Confirmation.Button.ThisTab` deletes, and
  `id=Fire.Confirmation.Button.Close` keeps the tab. A Fire Tab is deleted without asking. Check the
  tab count, then wait up to 180 seconds for `id=NewTabPage.escapeHatch.tabSwitcher` to be `visible` (the pill's id on
  both devices after a delete): the app covers its window until the clearing finishes. To prove the site data went too,
  open the fixture again and expect `#stored` to be `empty`; after a close it is `present`.
- **Read what the app saved.** The choice lives in the app's key-value store,
  `<data container>/Library/Application Support/AppKeyValueStore`, a binary plist. Its keys start with
  `idle-return-`. Read it with `plistlib` as read-back only.

### Telemetry

- Every return to the foreground: `m_app_return_ios_<form factor>_count` with `exceeded_idle_threshold`,
  `idle_threshold_seconds`, `after_inactivity_option`, `feature_eligible` and `time_away_bucket` (`cold_start` when
  no background time was recorded). The `_daily` copy fires once.
- After-idle New Tab Page: `m_ntp_after_idle_ntp_shown_after_idle`, `m_ntp_after_idle_escape_hatch_shown`, and on
  a card tap `m_ntp_after_idle_return_to_page_tapped_after_idle`. Each has `_daily` and `_count`, then the
  `_ios_<form factor>` suffix.
- Card menu: `m_ntp_after_idle_escape_hatch_menu_shown`, `..._hidden_from_menu` and
  `..._close_tab_tapped_from_menu` (`_count_ios_<form factor>`). After Inactivity fires
  `ntp_after_idle_escape_hatch_after_inactivity_settings_tapped_from_menu_count_ios_<form factor>`, with no `m_`
  prefix, as its definition names it.
- Delete from the card: `m_ntp_after_idle_escape_hatch_burn_with_confirmation_tapped` or `..._burn_immediately_tapped`
  (Fire Tab), plus where it was tapped: the same name with `_from_menu` on iPhone, `..._burn_tapped_from_button` on
  iPad. A swipe fires `m_ntp_after_idle_escape_hatch_swipe_action_performed`. All end in `_count_ios_<form factor>`.
- Settings: `m_ntp_after_idle_setting_changed_to_new_tab` or `..._to_last_used_tab`,
  `m_ntp_after_idle_setting_idle_interval_changed` (`idle_interval_seconds`), and
  `m_ntp_after_idle_last_tab_shortcut_setting_enabled` or `..._disabled`.
- `m_app_open_tab_count_idle_ntp_daily` or `..._idle_last_tab_daily` fires once a day on the first foreground,
  before a proof's `mark()`.
- Wide events: `return-session` for every return, and `post_idle_session` for a return past the threshold, with
  `surface` `ntp` or `lut`. A card tap ends both with `SUCCESS` and `status_reason` `return_to_page_tapped`.
  Leaving the app ends them as `CANCELLED`.

### Live coverage

All runs used iOS 27.2, on iPhone 17 Pro and iPad Pro 11-inch (M5), with every flag pinned. t16 covers the first
two rows; separate verify-ios runs covered the rest.

| Path | iPhone | iPad |
| --- | --- | --- |
| Below the threshold, warm | Kept the page (t16). | Kept the page (t16). |
| Past the threshold, warm, default | New install: New Tab Page with the card, and the tap returned to the page (t16). | Kept the page (t16). |
| Past the threshold, cold | Home then launch showed the New Tab Page with the card. A terminate without Home kept the page. | Home then launch kept the page. A terminate without Home kept the page. |
| Existing install, default flag off | Kept the page, and nothing was saved. | Kept the page, and nothing was saved. |
| Existing install, default flag on | New Tab Page with the card, and nothing was saved. | Kept the page. |
| Open Last Used Tab chosen | Warm and cold returns kept the page. | Kept the page after switching back. |
| Open New Tab chosen | New Tab Page with the card after switching back. | Warm and cold returns showed the New Tab Page with the card. |
| Card hidden by the setting | New Tab Page without the card. | The same. |
| Card menu | After Inactivity opened Settings > General. Hide ‘Return to’ Shortcut hid the card and turned the setting off. Close Last Used Tab closed the tab, and the card became the Show All Tabs pill. | The same, and the card became the Private Tabs pill. |
| Delete Tab on the card, regular tab | From the menu. Closing the sheet kept the tab. Confirming deleted the tab and its site data. | From the card's Fire button, with the same results. The menu had no Delete Tab. |
| Delete Tab on the card, Fire Tab | After a cold return to an empty regular tab, it deleted the Fire Tab without asking. | The same. |
| Swipe the card | Closed the tab and kept its site data. | Not driven, see below. |
| Return from a Fire Tab | An empty Fire Tab, without the card. | The same, with Open New Tab chosen. |
| Inactivity Timer | None: a 2-second return showed the New Tab Page. 1 minute: 3 seconds kept the page, 65 seconds showed the New Tab Page. | The same. |
| Draw flags off | Warm and cold returns still ended on the New Tab Page with the card. | The same, with Open New Tab chosen. |
| `showNTPAfterIdleReturn` off | No After Inactivity section, and warm and cold returns kept the page. | The same. |
| Privacy configuration threshold of 60 seconds | The footer named 1 minute. 3 seconds kept the page, 65 seconds showed the New Tab Page. | The same, with Open New Tab chosen. |
| Return through a link | The linked page in a new tab, with no New Tab Page, no card and no after-idle pixels. | The same, with Open New Tab chosen. |
| Return with Settings open | Below the threshold Settings stayed open. Past it, Settings closed and the New Tab Page showed with the card. | The same, with Open New Tab chosen. |
| App Lock on | Warm and cold returns asked for the passcode. After unlocking, the New Tab Page showed with the card. | Warm and cold returns asked for the passcode, then kept the page. |
| Automatically Clear Data on app exit | A warm return was unchanged. A cold return opened one blank tab, without the card. | The same. |

### Not driven

- **Swiping the card on iPad.** The runner swipes inside the element's frame. The iPad card's frame stops before its
  buttons, so the swipe ends short of the distance that closes the tab, and the card springs back.
- **The first frame of a return.** The draw flags decide whether the New Tab Page is drawn before the first frame or
  replaces the page just after. The checks see only the end state, which is the same either way. The recording
  shows the difference.
- **`idleReturnLaunchWaitProtection`.** It keeps a screen the user opens after unlocking and before launch handling
  runs. With App Lock on, the address bar and the card were already there on the runner's first read after the
  passcode sheet closed (about 0.1 seconds), on both devices, so no action fits in that window.
- **Home-screen quick actions and other system entry points.** The app handles them like a link, but they start on
  SpringBoard while the app is in the background, and the runner refuses every action then, SpringBoard ones
  included (`APP_NOT_RUNNING` on `long-press 'app=springboard label="DuckDuckGo"'`). Driving them needs a runner
  change. Handoff also needs a second device.

## Gotchas

- Leave with Home before a cold launch. The app records when it left only on its background transition. A terminate
  from the foreground records nothing, so the next launch reports `time_away_bucket` `cold_start` and keeps the page.
  A later terminate measures from the last Home, so it can still count as a return past the threshold.
- `fresh_start` reinstalls, and an uninstall removes the statistics app group: every plain fresh start is a new
  install. A new iPhone install saves Open New Tab on its first return, so an existing-install default needs
  `install_statistics=True`, not a second fresh start.
- With `debug.idleReturnThresholdSeconds` set to a value that isn't one of the Inactivity Timer's, such as 5, the
  Inactivity Timer shows 30 minutes, but the footer and `idle_threshold_seconds` show the debug value.
- On iPhone the after-idle New Tab Page opens with the address bar focused and the keyboard up. Dismiss it before
  the toolbar or the tab switcher.
- On iPad `contains="Hide"` also matches the keyboard's Hide keyboard key.
- On iPhone the closed card's element stays in the accessibility tree after Close Last Used Tab, and Show All Tabs is
  visible before the close too, so check the tab count.
- The card's menu has no `id=PopoverDismissRegion` on iPad. Close it with
  `ios.tap("id=Browser.Window.Main", at=(0.1, 0.5))`.
- `id=Settings.General.ApplicationLock` matches the row and its switch. Tap the switch with `label=""`.
- On iPad with Fire Mode on, an empty current tab's accessibility label is "Open new tab". In Polish it is the same
  text as the Open New Tab option, so `role=button label=` for the option also matches the tab bar: a tap fails as
  AMBIGUOUS, and `ios.exists` can pass on the tab alone. Open a fixture page first, or pick from `ios.find` by
  `hittable` and an id other than `Browser.TabsBar.Tab.Current`.
- With App Lock on, a cover hides the browser until the passcode is entered. Checks that something is hidden pass
  under it, so check `unlock_device` returned True. A cold launch needs `ios.launch(locked=True)`: a plain launch
  waits for the address bar and times out.
- The app's key-value store holds dates, so `plutil -convert json` fails on it; use `plistlib`.
