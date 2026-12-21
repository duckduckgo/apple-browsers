# Site permissions

A website that asks for the camera, the microphone, or the user's location first gets DuckDuckGo's own sheet:
Allow Once, Allow While Using Site, or Never Allow. An allow then leads to the iOS alert if iOS hasn't decided yet.
Users can review and change a site's choices from the browsing menu, and set global defaults or remove saved sites in
Settings > Site Permissions. A choice made for a site wins over the global default. When iOS denies the camera or
microphone, DuckDuckGo shows a reminder that links to iOS Settings, and Private Voice Search shows the same reminder.
Site permissions are on for every iOS 16 or later user, with no feature flag.

## Sub-features

- `sp-dialog` is the sheet a page's request opens, for camera, microphone, camera and microphone together, and
  location, with each choice and closing without a choice.
- `sp-system-alert` is the iOS alert that follows an allow the first time, and what the page gets after each answer.
- `sp-reminder` replaces the sheet when the site's saved allow meets an iOS denial. A toast reports an iOS denial
  during a combined request.
- `sp-sheet` is the browsing menu's Site Permissions sheet for the current site. It can change each permission,
  remove the site's permissions with Undo, and open iOS Settings.
- `sp-settings` is Settings > Site Permissions, with global defaults, the list of saved sites, each site's own
  screen, and Remove All.
- `sp-global-vs-site` covers how a global Never Allow and a site's own choice combine.
- `sp-persist` covers how a choice lasts across a reload, a new tab, and a relaunch.
- `sp-fire-tab` covers how a Fire tab asks, reads saved choices, and saves nothing.
- `sp-voice-search` is the reminder Private Voice Search shows when iOS denies the microphone.

## How to get to it (user POV)

| Entry point | iPhone | iPad |
| --- | --- | --- |
| A page asks for the camera, microphone, both, or location | The sheet `id=SitePermissions.Dialog` covers the page. Title `id=SitePermissions.Dialog.Title` reads “127.0.0.1” website wants to access your camera, microphone, camera and microphone, or location. Buttons are `id=SitePermissions.Dialog.AllowOnce`, `.AllowWhileUsingSite`, and `.NeverAllow`. | The same IDs, centered on the page. |
| Close the sheet without a choice | Tap the dimmed backdrop beside the card, which denies this request. Reloading or leaving the page while it shows also closes it. The address bar stays usable under the sheet. | The same. |
| The iOS alert | The alert follows an allow when iOS hasn't decided yet. It asks about the camera, then the microphone. Location shows Allow Once, Allow While Using App, and Don’t Allow. | The same. |
| Reminder after an iOS denial | `id=SitePermissions.Reminder` with `.ChangePermissions` and `.Cancel`. A combined request that iOS half-denies shows the toast `id=SitePermissions.Toast` instead. | The same. |
| The site's sheet | Browsing menu `id=Browser.Toolbar.Button.Menu`, then `id=BrowsingMenu.SitePermissions` (on a web page with a saved choice, an allow this visit, or active or paused capture). The sheet `id=SitePermissions.Sheet` has the rows `id=SitePermissions.Sheet.Camera`, `.Microphone`, and `.Geolocation`, plus `.RemovePermissions`, `.GoToSystemSettings`, and `.Close`. | Browsing menu `id=Browser.OmniBar.Button.BrowsingMenu`, then the same item and IDs. |
| Settings > Site Permissions | Browsing menu, Settings, then `id=Settings.SitePermissions`. The screen has global rows `id=Settings.SitePermissions.Global.camera`, `.microphone`, and `.geolocation`, one row per saved site `id=Settings.SitePermissions.Site.<host>`, and `id=Settings.SitePermissions.RemoveAll`. A site's screen has `id=Settings.SitePermissions.Site.camera`, and so on, plus `id=Settings.SitePermissions.RemoveSite`. | The same, in the Settings sheet. |
| Undo a removal | The toast `id=SitePermissions.Toast` with `id=SitePermissions.Toast.Undo`, after Remove Permissions, Remove Permissions on a site's screen, or Remove All. | The same. |
| Fire tab | Long-press `id=Browser.Toolbar.Button.TabSwitcher`, then New Fire Tab. The sheet offers only Allow Once and Deny. Deny is the `.NeverAllow` ID. | Long-press the tab bar's `label="Add 24"`, then New Fire Tab. |
| Private Voice Search with the microphone denied | Turn on the switch in Settings > Accessibility, or tap `id=Browser.OmniBar.Button.VoiceSearch` in the address bar. The address-bar reminder adds `id=SitePermissions.Reminder.HideVoiceSearch`. | The same. |

The address bar briefly animates the browsing-menu button after a grant. The animation has no accessibility state.
Watch for it in the video.

## Driving it with verify-ios

Preconditions:

- iOS keeps camera, microphone, and location answers outside the app. Reset them with
  `steps.system_permission(ios, "camera")`, and likewise for the microphone and location. Call it before
  `steps.fresh_start(ios)`, so a proof starts with iOS undecided. To skip the iOS alert, grant after `fresh_start`, then
  `ios.launch()`. A reinstall forgets the grant, and iOS ends the app when a grant changes. `"revoke"` denies in iOS
  the same way. Each call resets that permission again after the proof.
- The fixture page asks for each permission: `ask for camera`, `ask for microphone`, `ask for camera and microphone`
  (result in `#media-result`: `granted:<video>v<audio>a`, `denied`, or `error:<name>`), `ask for camera in a new frame`
  (a same-origin iframe made at the tap asks, with the same result), and `ask for location`
  (result in `#geo-result`: `granted`, `denied`, or `error`). Each reads `asking` while it waits.
- The simulator gives the page a working camera and microphone: a granted camera reads `granted:1v0a`, a
  microphone `granted:0v1a`. A location request needs `steps.set_simulated_location`, then `steps.deliver_location`
  after the answer: the simulator sends a fix only when the location moves.
- Saved choices live per site, under the host `127.0.0.1` for the fixture.
- The site's sheet also lists permissions requested this visit. A request alone doesn't show the browsing-menu item.
  A request blocked by a global Never Allow adds no row.
- Every pixel ends in `_ios_phone` or `_ios_tablet`: use `f"_ios_{ios.form_factor}"`.

### Live coverage

Every item below was driven on iPhone 17 Pro and iPad Pro 11-inch (M5) on iOS 27.2 by proofs that checked the page's
result, the UI, and the pixels.

- **The sheet and the iOS alert.** Camera with Allow Once and the iOS Allow gave the page a video track. Microphone
  with Allow While Using Site and the iOS Don’t Allow gave a denial. Location with Never Allow denied without an iOS
  alert, and stayed denied after a reload. Tapping the backdrop denied the request. Camera and microphone together
  showed one sheet and two iOS alerts. Denying the camera showed the toast and denied the page, and both rows stayed
  Always Allow. Location with Allow While Using Site and Allow While Using App gave the page a position. A reload
  while the sheet showed closed it.
- **Reminder.** The next microphone request after an iOS denial showed the reminder instead of the sheet. Cancel
  denied the page.
- **The site's sheet.** It showed the saved choices and the reminder. Changing Never Allow to Ask Each Time showed
  the reload caption, and the next request asked again. A tap outside a row's open menu closed it and kept the
  choice. Remove Permissions, then Undo, reopened the sheet. Go to System Settings fired its pixel, and the proof
  then relaunched DuckDuckGo.
- **Settings.** Global Never Allow for the camera denied without asking. Ask Each Time on the site's own screen
  gave the global default effect. Always Allow in the site's sheet then won over the global Never. Remove All
  emptied the list and kept the global defaults.
- **Persistence and Fire tabs.** Always Allow held in a new tab and after a relaunch. A Fire tab used the saved
  camera allow, offered only Allow Once and Deny for the microphone, and saved nothing.
- **Frames after a content-blocking update.** Turning Passwords autofill off, then asking from a new same-origin
  frame in the tab, showed the sheet, and Allow Once with the iOS Allow gave it a video track. With C-S-S 26.3.0 it
  got no sheet and `denied`.
- **Private Voice Search.** With voice search on and the microphone revoked, the address bar's microphone showed
  the reminder. Hide Voice Search removed the button. Turning voice search on in Settings with the microphone denied
  showed the reminder without Hide Voice Search. Cancel closed it. Change Permissions fired its pixel, and the proof
  then relaunched DuckDuckGo.

### Not driven

- **What iOS Settings does after Go to System Settings and Change Permissions.** These leave DuckDuckGo, and the
  runner acts only on the app.

### Related maps

- Fire clears saved site permissions, except fireproofed sites, and keeps the global defaults. See `steps.fire` and
  `examples/t7_fire_button.py`.
- Duck.ai's own microphone use (Voice Chat and dictation in the Duck.ai input) shows the same reminder with Voice Chat
  copy, and Duck.ai never asks with the site sheet. See [Duck.ai: full-tab chat](duck-ai-tab.md) and
  [Duck.ai: contextual chat](duck-ai-contextual.md). Duck.ai's browser-tool permissions share the store but not the UI.
- The address bar's microphone and reload controls belong to the [address bar](address-bar.md).
- `examples/t6_location_deny.py` proves location with Never Allow.

### Steps

- **Ask and answer.** Tap the fixture's button, wait for `id=SitePermissions.Dialog`, and read the title with
  `ios.get("id=SitePermissions.Dialog.Title", "label")`. Tap a choice. Answer the iOS alert with
  `ios.alert("accept", button="Allow")` or `ios.alert("dismiss", button="Don’t Allow")`. For location, use
  `button="Allow While Using App"`. Check `#media-result` or `#geo-result`.
- **Close without a choice.** Tap `ios.tap("id=SitePermissions.Dialog", at=(0.05, 0.5))`: the element is the whole
  screen and its center is the card, which ignores taps. The page gets a denial. Or reload (the shared `reload`
  step) while the sheet shows, then check that the sheet is gone and that `#status` reads `idle`.
- **Change a choice.** `steps.open_site_permissions(ios)`, then
  `steps.choose_permission(ios, "id=SitePermissions.Sheet.Microphone", "Ask Each Time")`. In Settings, use
  `steps.open_site_permission_settings(ios)` and the same step on `Settings.SitePermissions.Global.<type>` or
  `Settings.SitePermissions.Site.<type>`. The step reads the row's value back. The shared `close_settings` step returns
  from a site's screen too.
- **Close a row's menu without a pick.** Tap `id=PopoverDismissRegion nth=0` at a point outside the menu:
  `at=(0.5, 0.05)` on iPad, where the region is the window, and `at=(0.5, 0.37)` on iPhone, where it is three windows
  wide and tall, centred on the screen. Then check that the option buttons are gone.
- **Prove a reload.** Tap `change status`, reload with the shared `reload` step, and wait for `#status` to read
  `idle`. A saved choice that answers at once can't show `asking` first, so wait for the answer only.
- **Pixels.** Call `ios.mark()` before the action. The sheet fires `permission_dialog_impression_<type>` and
  `permission_dialog_click_<type>_<allow_once|allow_always|never|dismissed>`. `<type>` is `camera`, `microphone`,
  `camera_and_microphone`, or `geolocation`. The iOS alert fires
  `permission_system_prompt_result_<camera|microphone|geolocation>_<granted|denied>`. Closing without a choice fires
  `debug_permission_dialog_closed_without_choice_<type>`. The reminder fires
  `permission_reminder_dialog_<type>_<shown|settings|cancel>`. The site's sheet fires `permission_center_opened`,
  `permission_center_changed_<type>_to_<ask|allow|deny>` with `from`, `permission_center_dismissed_dirty` (a row's
  menu was opened and the sheet closed without a pick),
  `permission_remove_site`, `permission_remove_undo`, and `permission_system_settings_opened_<type>`. Settings fires
  `settings_site_permissions_open`, `settings_site_permissions_global_changed_<type>_to_<ask|deny>`,
  `permission_remove_all`, and `permission_center_changed_*` for a site's own screen. Private Voice Search fires
  `voice_search_permission_prompt_<shown|settings|hide|cancel>`.
- **Update content blocking without a reload.** `steps.open_settings(ios)`, tap `id=Settings.Main.Passwords`, then
  tap `role=switch label="Passwords"` at `at=(0.9, 0.5)` and close Settings. Each change builds new user scripts
  with a new message secret, and open tabs keep their page. Turning protection off for a site reloads every tab.
- The worked proof `examples/t25_site_permissions.py` asks for the camera, allows it in DuckDuckGo and iOS, checks the
  site's sheet, and reloads without a new prompt.

## Gotchas

- `ios.get` reads an element's value. The sheet and reminder titles are static text, so read them with
  `ios.get(locator, "label")`. Rows read their choice as the value.
- The permission rows in Settings take taps only on their trailing value. A tap at the row's center does nothing.
  `steps.choose_permission` taps at `at=(0.85, 0.5)`. The Private Voice Search switch needs `at=(0.9, 0.5)`.
- The option buttons in a row's menu are plain `role=button label="Always Allow"`, `"Never Allow"`, and
  `"Ask Each Time"`. They carry no ID on iOS 27. To check that the menu opened, wait for an option with
  `role=button label=`. `text=` also matches the row's current value.
- An open row menu covers the sheet's Close button. Escape and a tap on the window don't close it; a tap on
  `id=PopoverDismissRegion` does. XCUITest reports that region as not hittable, and the runner taps it anyway.
- Global Settings rows offer only Ask Each Time and Never Allow. A site's rows offer all three. A Fire tab's sheet
  labels the deny button Deny.
- A Settings row near the bottom can report hittable while it's below the screen. `scroll_to` now waits until the
  row is on screen.
- A new user script set reaches only documents and frames loaded after it. A frame made after an update runs other
  scripts than its parent. `examples/t26_site_permissions_frame_after_update.py` proves the camera still asks then.
- iPad's reload button is `id=Browser.OmniBar.Button.RefreshExternal`. iPhone's is
  `id=Browser.OmniBar.Button.Refresh`. `steps.reload` taps whichever exists.
- The iOS camera alert's body reads "Allows you to upload photographs and videos". This is the app's
  `NSCameraUsageDescription` and is expected in screenshots.
- A combined request that iOS half-denies shows its toast for about three seconds. Check it right after the second
  alert.
