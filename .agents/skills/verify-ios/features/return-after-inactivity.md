# Return after inactivity

When the user comes back to the app after being away longer than a threshold, the app shows either a New Tab Page
or the tab they left, depending on Settings > General > After Inactivity. The New Tab Page can carry a "Return to"
card that leads back to the last used tab. A return shorter than the threshold always shows the tab the user left.
iPhone and iPad choose different defaults, and on iPhone the default also depends on whether the install is new.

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
| Return to card | Tap `id=NewTabPage.escapeHatch.card` (label `Return to <title>, <host>`) to switch to the tab. `id=NewTabPage.escapeHatch.moreButton` opens Last Used Tab, Close Last Used Tab, After Inactivity (opens Settings > General) and Hide ‘Return to’ Shortcut. `id=NewTabPage.escapeHatch.fireButton` deletes the tab. | The same ids. |
| Settings | Browsing menu > Settings > General (`id=Settings.Main.General`). The After Inactivity picker is a button labelled with the current option. The Inactivity Timer and the ‘Return to’ Shortcut switch show only with Open New Tab. The footer names the threshold in use. | The same screen, in the Settings popover. |

The section exists only while `showNTPAfterIdleReturn` is on. The Inactivity Timer offers None, 1 minute, 5, 10 and
30 minutes, 1 hour and 12 hours. None means every return counts as inactive.
The New Tab Page's own content is in [Address bar](address-bar.md) and [Toolbar](toolbar.md). The card's Fire button
and the Fire confirmation it opens are covered by the Fire steps in [Toolbar](toolbar.md). Switching tabs is in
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
  the warm return.
- There are no launch profile keys for After Inactivity, the Inactivity Timer or the ‘Return to’ Shortcut. Set them
  in Settings > General during the proof. Keys for them would let a proof start on a chosen option.
- `idleThresholdSeconds` in the privacy configuration has no local override. Set it with
  `CONFIG = {"features": {"showNTPAfterIdleReturn": {"settings": {"idleThresholdSeconds": 60}}}}` and leave out
  the debug threshold. It must be one of the Inactivity Timer's values, or the app ignores it.

### Steps

- **Return past or below the threshold.** Open a fixture page, then `steps.leave_and_return`. Check the URL and the
  fixture token for a kept page, or `ios.expect_no_web_page()` and the card for a New Tab Page.
  `examples/t21_return_after_inactivity.py` does both returns on each device's default.
- **Choose the option.** Open Settings > General and tap `role=button label="Open New Tab"` or
  `role=button label="Open Last Used Tab"` (the current option). Tap the other option in the menu. Check that the
  picker shows it and that `label="Inactivity Timer"` appears only for Open New Tab. Close Settings with
  `steps.close_settings` before leaving the app.
- **Set the timer.** Tap the current interval, such as `role=button label="30 minutes"`, then the new one. Check
  the footer: `Choose what you see when you return to DuckDuckGo after 1 minute of inactivity.`, or
  `Choose what you see when you return to DuckDuckGo.` for None.
- **Turn the card off or on.** Tap the shortcut's own switch, `role=switch label="" nth=1`. Read its state from the
  labelled row: `ios.get('role=switch contains="Shortcut"')` returns `"1"` or `"0"`.
- **Use the card.** Tap the card and check the fixture URL. For the menu, tap the more button, then an item:
  `role=button contains="After Inactivity"`, `role=button contains="Hide ‘Return to’"` or
  `role=button label="Close Last Used Tab"`. After Close Last Used Tab the card collapses into a tab switcher pill:
  `id=NewTabPage.escapeHatch.showAll` on iPhone, `id=NewTabPage.escapeHatch.tabSwitcher` on iPad.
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
- Settings: `m_ntp_after_idle_setting_changed_to_new_tab` or `..._to_last_used_tab`,
  `m_ntp_after_idle_setting_idle_interval_changed` (`idle_interval_seconds`), and
  `m_ntp_after_idle_last_tab_shortcut_setting_enabled` or `..._disabled`.
- `m_app_open_tab_count_idle_ntp_daily` or `..._idle_last_tab_daily` fires once a day on the first foreground,
  before a proof's `mark()`.
- Wide events: `return-session` for every return, and `post_idle_session` for a return past the threshold, with
  `surface` `ntp` or `lut`. A card tap ends both with `SUCCESS` and `status_reason` `return_to_page_tapped`.
  Leaving the app ends them as `CANCELLED`.

### Live coverage

All runs used iOS 27.2, on iPhone 17 Pro and iPad Pro 11-inch (M5), with every flag pinned. t21 covers the first
two rows; separate verify-ios runs covered the rest.

| Path | iPhone | iPad |
| --- | --- | --- |
| Below the threshold, warm | Kept the page (t21). | Kept the page (t21). |
| Past the threshold, warm, default | New install: New Tab Page with the card, and the tap returned to the page (t21). | Kept the page (t21). |
| Past the threshold, cold | Home then launch showed the New Tab Page with the card. A terminate without Home kept the page. | Home then launch kept the page. A terminate without Home kept the page. |
| Existing install, default flag off | Kept the page, and nothing was saved. | Kept the page, and nothing was saved. |
| Existing install, default flag on | New Tab Page with the card, and nothing was saved. | Kept the page. |
| Open Last Used Tab chosen | Warm and cold returns kept the page. | Kept the page after switching back. |
| Open New Tab chosen | New Tab Page with the card after switching back. | Warm and cold returns showed the New Tab Page with the card. |
| Card hidden by the setting | New Tab Page without the card. | The same. |
| Card menu | After Inactivity opened Settings > General. Hide ‘Return to’ Shortcut hid the card and turned the setting off. Close Last Used Tab closed the tab, and the card became the Show All Tabs pill. | The same, and the card became the Private Tabs pill. |
| Inactivity Timer | None: a 2-second return showed the New Tab Page. 1 minute: 3 seconds kept the page, 65 seconds showed the New Tab Page. | The same. |
| Draw flags off | Warm and cold returns still ended on the New Tab Page with the card. | The same, with Open New Tab chosen. |
| `showNTPAfterIdleReturn` off | No After Inactivity section, and warm and cold returns kept the page. | The same. |
| Privacy configuration threshold of 60 seconds | The footer named 1 minute. 3 seconds kept the page, 65 seconds showed the New Tab Page. | The same, with Open New Tab chosen. |
| Automatically Clear Data on app exit | A warm return was unchanged. A cold return opened one blank tab, without the card. | The same. |

### Not driven

- **The first frame of a return.** The draw flags decide whether the New Tab Page is drawn before the first frame or
  replaces the page just after. The checks see only the end state, which is the same either way. The recording
  shows the difference.
- **Returns with App Lock on.** On both devices the app covers itself and asks for the device passcode in a system
  sheet. A proof can't enter the simulator's passcode, so it never reaches the return.
- **`idleReturnLaunchWaitProtection`.** It is pinned on, but its case is a screen the user opens while the launch
  wait runs, which the checks can't time.

## Gotchas

- Leave with Home before a cold launch. The app records when it left only on its background transition. A terminate
  from the foreground records nothing, so the next launch reports `time_away_bucket` `cold_start` and keeps the page.
  A later terminate measures from the last Home, so it can still count as a return past the threshold.
- `fresh_start` reinstalls, and an uninstall removes the statistics app group: every plain fresh start is a new
  install. A new iPhone install saves Open New Tab on its first return, so an existing-install default needs
  `install_statistics=True`, not a second fresh start.
- With `debug.idleReturnThresholdSeconds` set, the Inactivity Timer shows 30 minutes, but the footer and
  `idle_threshold_seconds` show the debug value.
- Tapping the ‘Return to’ Shortcut row changes nothing; tap its own switch.
- On iPhone the after-idle New Tab Page opens with the address bar focused and the keyboard up. Dismiss it before
  the toolbar or the tab switcher.
- On iPad `contains="Hide"` also matches the keyboard's Hide keyboard key.
- On iPhone the closed card's element stays in the accessibility tree after Close Last Used Tab, so check the pill,
  not that the card is hidden.
- `id=Settings.General.ApplicationLock` matches the row and its switch. Tap the switch with `label=""`.
- `ios.get` returns the value as a string.
- The app's key-value store holds dates, so `plutil -convert json` fails on it; use `plistlib`.
