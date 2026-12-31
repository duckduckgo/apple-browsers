# Shared steps

`lib/verify_ios/steps.py` holds each quirk once, so every proof gets it right. The ids a step uses are in
`steps.IDS`, by device.

- `fresh_start`: reinstalls and launches the app, restores default capture conditions, then leaves the address bar. A
  fresh tab sometimes opens with the bar focused and sometimes not; the step always ends with it unfocused and the
  keyboard hidden. Without that, tapping the iPhone bar on the new-tab page fires no `m_addressbar_click_ntp_*` pixel.
  `fresh_start(ios, onboarding=...)` (`"newUser"`, `"returningUser"`, `"returningUserRestore"`) leaves onboarding
  showing instead: the install doesn't mark it completed, the launch doesn't wait for the address bar (onboarding
  covers it), and the step adds that start's keys from `steps.ONBOARDING` to `PROFILE`, replacing an earlier start's.
  Every start sets `debug.onboarding.forceRestorePromptEligible`, `false` except for `"returningUserRestore"`.
  It refuses a `PROFILE` with `onboardingCompleted`, and `"returningUserRestore"` with `debug.onboarding.flowType`
  `duckAI` (that flow never shows the restore prompt), before launching.
  It returns once the screen's first button is visible (`steps.onboarding_intro(ios, start)`, which looks the label up
  in the app's strings for the proof's `LANGUAGE`): the intro types its text before the buttons appear. Later `ios.launch()` calls neither skip nor force onboarding. See [Onboarding](./onboarding.md).
  `fresh_start(ios, install_statistics=True)` writes an ATB into the `group.com.duckduckgo.statistics` app group
  between the install and the first launch, so the app starts as an existing install. The uninstall removes that
  group, so without it every fresh start is a new install. See [Return after inactivity](./return-after-inactivity.md).
- `leave_and_return`: `ios.home()`, then `ios.activate(after=away)` for a warm return, with `cold=True` a wait and
  `ios.launch()`, or with `link=url` `ios.open_link(url, after=away)`, polling until the app is in front. Each goes
  through the background transition first, so the app records when it was left: a relaunch alone (`ios.launch()`, or
  a terminate) records nothing. `launch` stops this simulator's own app first, because a suspended app keeps its
  automation port without answering. Ends with `searchEntry` present. Between `ios.home()` and the return, every read
  and action is refused with `APP_NOT_RUNNING`, SpringBoard ones included. `ios.open_link` accepts SpringBoard's
  "Open in “DuckDuckGo”?" when it shows; the app must already be launched. The CLI has `home`, `activate` and
  `open-link` for exploring.
- `dismiss_address_bar`: taps the dismiss control if it exists, and does nothing otherwise. The control differs by
  device: `UnifiedToggleInput.Button.Dismiss` (iPhone) and `Browser.OmniBar.Button.Dismiss` (iPad). A new tab opens
  with the bar focused, and on iPhone the keyboard then covers the toolbar, so its buttons are `NOT_HITTABLE` until you
  dismiss. An action's own `after.keyboard` can be stale while the keyboard animates out: prove hiding with
  `ios.expect_keyboard(shown=False)`.
- `open_url`: taps `searchEntry`, types the URL and submits, then waits until the tab's URL has changed and contains
  it. Opening the URL the tab already shows can't be told apart, so don't. Page text reaches the accessibility tree a
  moment after the URL changes, so pass `wait_for` before acting on it.
- `open_fixture`: `open_url` on the fixture page with a token, then waits for `contains="<token>"`. WebKit can expose the token in its own element or include the prefix. On load the
  page writes its token to localStorage key `verify-ios`, and `#stored` shows what was there before: `empty` or
  `present`. Check the write happened before you prove a clear.
- `new_tab`: `cmd+t` on iPad. On iPhone it taps `Browser.Toolbar.Button.TabSwitcher`, then whichever control exists of
  `role=button label="New Tab"` and `label="Add 24"`: the tab switcher ships in two layouts that alternate between
  runs (`tap_first_present` probes both). The new tab opens with the bar focused.
- `tab_count`, `expect_tab_count`: the count is the numeric label right after `Browser.Toolbar.Button.TabSwitcher` in
  the native tree. Count tabs this way, not with `ios.handles()`, which skips new-tab pages until a page loads.
- `switch_to_tab`: iPad taps the tab in the tab bar; iPhone opens the switcher first. Both pick the fixture tab with
  `nth=0` (see Driving conventions).
- `close_current_new_tab`: iPad taps `Close tab` or `Close Tab` in the tab bar. iPhone opens the switcher, taps
  `Close Tab`, `Close tab` or `Close "New Tab"`, then Done (`TabSwitcher.Button.Done` or `role=button label="Done"`).
- `fire`: taps the Fire button (`Browser.Toolbar.Button.Fire` on iPhone, icon label `Fire Solid 24` on iPad),
  screenshots the sheet, taps `alert.forget-data.confirm`, then waits for `searchEntry`: the app rebuilds the tab UI
  after clearing. "Closes all tabs" needs a second tab first. The remaining tab is a blank new-tab
  page, so `ios.url()` fails there by design; use `ios.expect_no_web_page()`. `m_forget-all-executed_daily_*` is a
  daily pixel: a second Fire in one run logs it `Skipped`, without the `_ios_<form factor>` suffix.
- `reset_location_permission`, `set_simulated_location`: simulator settings, so each registers its undo with
  `ios.on_cleanup`. The iOS location alert belongs to SpringBoard and has three buttons, so `ios.alert` needs
  `button=`.
- `system_permission`: `system_permission(ios, service, action)` sets the app's iOS grant for `location`,
  `camera` or `microphone` to `reset`, `grant` or `revoke`, and resets it after the proof. A reinstall forgets a
  grant or revoke, so call those after `fresh_start`, then `ios.launch()`: iOS ends the app when a grant changes. A
  reset can come first.
- `deliver_location`: the simulator sends a fix only when its location moves, and a page asks for a fresh one, so a
  location set before the request never arrives (geolocation error 3). It moves the location by a hair each second
  until the given check passes. Call `set_simulated_location` first for the undo.
- `reload`: the address bar's reload button, `Browser.OmniBar.Button.Refresh` on iPhone and
  `Browser.OmniBar.Button.RefreshExternal` on iPad. It works while a permission sheet covers the page.
- `open_site_permissions`, `open_site_permission_settings`, `choose_permission`: see
  [Site permissions](./site-permissions.md). Settings rows take taps only on their trailing value, so
  `choose_permission` taps with `at=`.
- `open_duckai_new_chat`, `send_duckai_prompt`, `read_duckai_answer`: see [Duck.ai: full-tab chat](./duck-ai-tab.md).
- `duckai_chat_id`, `new_duckai_chat_tab`, `duckai_history`, `delete_current_duckai_chat`, `duckai_storage`: see
  [Duck.ai: full-tab chat](./duck-ai-tab.md). After any manual Fire, the app covers its window with an invisible
  overlay until clearing finishes, so every control reads as not hittable until then; wait for a control to be
  `visible` again rather than retrying taps.

Duck.ai contextual chat (details in [Duck.ai: contextual chat](./duck-ai-contextual.md)):

- `CONTEXTUAL_FLAGS`: the flags a contextual proof pins; `contextualDuckAIMode` is off by default.
- `open_contextual_chat`, `attached_context`: entry button, then Ask About Page; the attached page's title or `None`.
- `send_contextual_prompt`, `read_contextual_answer`: the input is `role=textview id=searchEntry` (the address bar
  shares the id). The answer is read from the native tree, because the web channel reads the tab, not the sheet.
- `fire_contextual_chat`, `expand_contextual_chat`: the controls differ by device (`CONTEXTUAL_IDS`).

Sync & Backup (details in [Sync & Backup](./sync.md)):

- `SYNC_FLAGS`: the `FLAGS` a sync proof pins: the V2 pairing protocol (`syncCanUseV2ConnectFlow`,
  `syncCanShowV2ConnectCode`), both on.
- `SYNC_DEV_PROFILE`: the `PROFILE` a sync proof sets, `{"debug.syncEnvironment": "Development"}`. Debug builds talk
  to the production sync server otherwise.
- `open_settings`, `open_sync_settings`: the browsing menu (`Browser.Toolbar.Button.Menu` on iPhone,
  `Browser.OmniBar.Button.BrowsingMenu` on iPad), Settings, then the row whose label carries the state
  (`Sync & Backup, Off` or `, On`).
- `unlock_device`: answers the system passcode sheet when it appears: Sync's "Unlock device to set up Sync & Backup"
  and App Lock's "Unlock DuckDuckGo." alike. It
  belongs to SpringBoard, so it types into `app=springboard id="Passcode field"` and taps `app=springboard id=Done`;
  typing `0000\n` in one go reports no effect. One unlock stays valid for a while, so the next gated step may not ask:
  the step returns whether it did.
- `copy_in_app`: puts text on the clipboard through Settings > All debug options > Sync > "Paste and Copy Recovery
  Code". Paste Sync Code doesn't see text written from the host with `simctl pbcopy`. Starts from the browser, ends
  on the Settings list.
- `clipboard`: reads the simulator's clipboard from the host (read-back only).
- `turn_off_and_delete_server_data`: Turn Off Sync & Backup with "Also delete server data?" on (it starts off when more
  than one device is synced), then Permanently Delete.
- `close_settings` goes back from any screen inside Settings first.
- `close_settings`, `recover_with_code`, `allow_camera`, `answer_alert`: back to the browser; recover from the browser
  with a code (True on "Sync & Backup enabled", False on "Sync failed."); allow the camera prompt each time it shows
  (it can show twice in a row); press an alert button, waiting when the runner reports the alert still up.

Launch promos (details in [Launch promos](./launch-promos.md)):

- `PROMO_FLAGS`, `PROMO_FLAG`, `promo_flags`: `skipPromosOnQuickReturn` off, so a relaunch shows prompts; each
  promo's own flag, by name; `promo_flags(*keep)` turns every promo flag off except the ones named.
- `promo_start`: reinstalls and launches without `debug.daysSinceInstall`, so no age-gated prompt covers the address
  bar, restores default capture conditions like `fresh_start` (set text size and the like after it), then puts the age
  back into `PROFILE` for the next launch. `ios.mark()` after it counts the prompt's pixels.
- `relaunch_for_prompt`: relaunches until the prompt shows (twice by default). The install's first statistics request
  can reset the install date the profile set; the next launch sets it again.
- `expect_no_prompt`: absence after a launch needs a wait, since a prompt appears a moment after the app.
- `leave_address_bar`: answers the system slide-to-type introduction (Continue) a new simulator's first keyboard
  brings, then `dismiss_address_bar`.
- `open_debug_screen`, `close_debug`, `debug_action`: hold the browsing menu for the Debug list, type the row into
  its Filter (pinned rows appear twice otherwise), open it. Back keeps the filter, and then `Debug.Close` does nothing:
  iPhone cancels the filter first, iPad taps outside the popover.
- `reset_modal_cooldown`: Debug > Prompt Coordination > Reset Modal Cooldown (Debug Only); "Last Modal Appearance"
  then reads "Never".

## Starting state: `PROFILE`

`PROFILE` sets the app's starting state as launch profile keys: settings, tabs, Debug menu values, install age.
`steps.fresh_start` applies it to the fresh install, and `ios.launch()` applies it again on each relaunch. The key
table in [ddg-ios-launch-profile](../../../../.claude/skills/ddg-ios-launch-profile/SKILL.md#keys) is the one list of
keys and their types. The app rejects an unknown key or a wrong type at launch, which fails setup (exit 2).

- Flags go in `FLAGS`, never `featureFlags`. Proofs launch in UI-test mode, which honours flag overrides without
  making the user internal.
- Onboarding starts go through `fresh_start(ios, onboarding=...)`, never `debug.onboarding.userType` or
  `debug.onboarding.forceRestorePromptEligible` in `PROFILE`, nested or dotted. `check` rejects them, since the app
  would reject a key given twice. `debug.onboarding.flowType` is fine: no start sets it.
- `"internalUser": true` goes only alongside a key that needs it: `privacyConfigURL` or `debug.configURLs.<name>`.
  `check` rejects it on its own or with only other keys, and rejects those two keys without it. Internal-only
  behaviour is then on for the whole run, so the report and manifest record it as a launch condition.
- A served privacy configuration drives remote features that take no local override, such as a flag declared
  `supportsLocalOverriding: false`. `serve(name, body)` writes the file under this worktree's state folder, in a folder
  named by its content, and returns its URL on the fixture server (`/served/...` at `127.0.0.1`);
  `embedded_privacy_config()` is the checkout's `ios-config.json` as a dict, a complete base to change:

  ```python
  CONFIG = steps.embedded_privacy_config()
  CONFIG["features"]["syncPromotion"]["features"]["bookmarks"]["state"] = "disabled"
  PROFILE = {"internalUser": True, "privacyConfigURL": steps.serve("privacy-config.json", CONFIG)}
  ```

  Each launch then waits for the app's `CONFIG_OVERRIDE_APPLIED` line for that URL and fails setup without it;
  `ios.launched["configOverride"]` holds the line.
