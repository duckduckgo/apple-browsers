# Web permissions

A site asks for the camera, microphone, location or notifications, opens a pop-up, follows a link to an external
app (`mailto:`, `zoommtg:`…), or plays video. The browser asks in a prompt anchored to the address bar's permission
button (Allow this visit, Always allow, Never allow), shows a "Pop-Up Blocked" popover for blocked pop-ups, and keeps
the button in the address bar while a permission is in use or saved for the site. Pressing it opens the permission
center: one row per permission with a decision pop-up and a remove button. Settings → Website Permissions lists
recent decisions, a default per category and every saved site.

## Sub-features

- `web-permissions-prompt`: the prompt for camera, microphone, location and notifications: Allow this visit, Always
  allow, Never allow, close.
- `web-permissions-system-step`: after an allow, while macOS hasn't granted the app its own permission, the prompt
  asks for it ("Request Permission") or sends the user to System Settings ("Open Settings").
- `web-permissions-external-app`: a link to another app's scheme asks before opening it, in the same prompt:
  Allow this visit, Always allow, Never allow, close; a link typed in the address bar gets only Allow this visit and
  close.
- `web-permissions-popups`: a pop-up the page opens without a user gesture is blocked; the "Pop-Up Blocked"
  popover opens it or allows pop-ups.
- `web-permissions-autoplay`: video on a page shows Autoplay in the permission center (Video and audio, Stop videos
  with sound, Never), and once, for a pre-existing user, the Autoplay discoverability promo.
- `web-permissions-center`: the address bar's permission button and its popover: change or remove each decision,
  Reload when a change needs it. A camera or microphone in use shows a read-only in-use indicator on its row; there is
  no pause or resume, and changing its pop-up changes the saved decision.
- `web-permissions-settings`: Settings → Website Permissions: Recents, the category rows, each category's default
  and its site list with search, decision pop-ups and remove.

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/DuckDuckGo/`). The new prompt needs `websitePermissionsPrompts`
(on by default, remote-releasable); off shows the legacy prompt (`Permissions/View/LegacyPermissionAuthorizationSwiftUIView.swift`,
`PermissionAuthorizationSwiftUIView.allowButton` / `.denyButton`). There is no menu item or key equivalent for any
of these, except Settings (cmd+,) and Debug → Permissions → Inspect (`MainMenu.inspectPermissions`, a debug page
listing stored permissions, not a user path).

- `web-permissions-prompt`: the page calls `getUserMedia`, `geolocation.getCurrentPosition` or
  `Notification.requestPermission` (notifications need `webNotifications`). The prompt is an `NSPopover`
  (`AddressBarButtonsViewController.permissionAuthorizationPopover`) under
  `AddressBarButtonsViewController.permissionCenterButton`, whose icon becomes the requested permission's. Buttons:
  `PermissionAuthorizationView.allowThisVisitButton`, `.alwaysAllowButton`, `.neverAllowButton`, `.closeButton`
  (`Permissions/ViewModel/PermissionAuthorizationViewState.swift`). Title: "“<site>” wants to know your location"
  (and the camera / microphone / notifications forms).
- `web-permissions-system-step`: Allow this visit or Always allow while the app lacks macOS's permission replaces
  the buttons with a message and `PermissionAuthorizationView.systemPermissionButton`: "Request Permission" (shows
  the macOS prompt), disabled while it waits, or "Open Settings" when macOS denied it or the service is off.
- `web-permissions-external-app`: click a link to a scheme another app handles. With `websitePermissionsPrompts` on,
  a site's link shows the same popover and buttons (Allow this visit, Always allow, Never allow, close); a link typed
  in the address bar has no site to save for, so it shows only `.allowThisVisitButton` and `.closeButton`
  (`AddressBarButtonsViewController.openPermissionAuthorizationPopover`).
  Saved as one row per scheme (`PermissionCenterView.externalSchemeDecisionPopUp`).
- `web-permissions-popups`: a page's `window.open` outside a user gesture (`popupBlocking`, on by default). The
  "Pop-Up Blocked" popover (`Permissions/View/PopupBlockedPopover.swift`) with "Open" (or "Allow Pop-ups" when the
  pop-up has no URL). In the permission center the Pop-ups row lists each blocked pop-up as an "Open …" link and a
  pop-up: "Only allow pop-ups for this visit" (only with `popupBlocking`), "Notify", "Always allow", and "Never
  allow" only while the Pop-ups default in Settings is already Never allow (a fresh VM's isn't: set it first).
- `web-permissions-autoplay`: an http(s) page that plays or autoplays video shows the permission button; the
  center's Autoplay row picks "Video and audio", "Stop videos with sound" or "Never". The discoverability promo opens
  the center once by itself with a disclaimer and a "Website Permissions" link to Settings → Website Permissions →
  Autoplay, but only for a pre-existing user: it retires itself for a new user, so a wiped VM never shows it.
- `web-permissions-center`: click `AddressBarButtonsViewController.permissionCenterButton` (it reacts on mouse
  down). Shown while the address bar isn't being edited and the site has a permission in use, requested or saved, a
  pop-up was opened, or video played. Header "Permissions for “<site>”"; per row an `AXPopUpButton` (Always ask,
  Always allow, Never allow; no id except the external-app one) and a remove button (help "Remove permission"); a
  "Reload" button under "Reload for changes to take effect".
- `web-permissions-settings`: Settings (cmd+,, `MainMenu.preferencesMenuItem`) → sidebar
  `PreferencesSidebar.websitePermissionsButton`, or Settings → General → Permissions link
  `PreferencesGeneralView.showWebsitePermissions` (its text: "Autoplay settings moved to Website Permissions."). Overview: Recents rows `WebsitePermissions.Recent.<domain>|<type>`
  (each with `.Decision` and `.Remove`), category rows `WebsitePermissions.notifications`, `.location`, `.camera`,
  `.microphone`, `.externalApps`, `.popups`, `.autoplay`. Detail (`WebsitePermissions.Detail`): `….Detail.Back`,
  default radio group `….Detail.Default` (items `….Detail.Default.<decision>`), search `….Detail.Search`, groups
  `….Detail.Group.<domain>`, rows `….Detail.Row.<domain>|<type>` with `.Decision` and `.Remove`, empty states
  `….Detail.Empty` and `….Detail.NoResults`. `<type>` is the stored raw value: `camera`, `microphone`, `geolocation`,
  `notification`, `popups`, `autoplay_policy`, `external_<scheme>`. Most of these ids never reach the AX tree
  (Gotchas): read the elements `find` actually returns.
- Not an entry point: the privacy dashboard. Its handler always sends it an empty permission list ("handled by the
  Permission Center", `PrivacyDashboard/PrivacyDashboardPermissionHandler.swift`), so check permissions in the
  address bar's permission center.

## Driving it

Preconditions:

- `FLAGS = {"websitePermissionsPrompts": True}`; add `webNotifications` for notifications and `popupBlocking` for
  the pop-up heuristics. Pop-up blocking needs `AUTOMATION = False`: an automation port makes the app a WebDriver
  session, which lets every pop-up through (`PopupHandlingTabExtension.swift`); load the page through the address bar.
- The page: `mac.navigate(mac.fixture_url(mac.token("x"), page="permissions.html"))` (`AUTOMATION = True`), no
  `LIVE`. It is served on 127.0.0.1, a secure context, and has one button per API: "request location", "request
  microphone", "request camera", "request notifications". Its "result" text reads the outcome, e.g. "microphone
  NotAllowedError". Decisions are saved for `127.0.0.1`, without the port, so they carry across a run's pages. A
  `data:` page's request shows no prompt (opaque origin).
- A VM run starts with no saved permission and Location Services off system-wide. Run `t19` only there: on a Mac
  where DuckDuckGo has Location, Allow this visit gives the page the Mac's real location.

Per sub-feature:

- `web-permissions-prompt`: on the permissions page, `click("request location")`; the popover's three buttons show
  (driven in vm-2, macOS 27.3). Never allow, then the permission center's Location pop-up reads "Never allow":
  `examples/t19_web_permissions.py`. Microphone: drivable like Location (driven by hand in a VM, not in a proof yet):
  both VMs have one (Apple Virtual Sound Device), and which step Allow this visit shows depends on macOS's microphone
  permission for the app (Gotchas). Camera: not drivable in a VM, which has none; use `--target mac`.
- `web-permissions-system-step`: Allow this visit for Location in the VM shows "Location is turned off for
  DuckDuckGo in System Settings." and "Open Settings" (driven live; `examples/t19_web_permissions.py`). Don't press
  it: it opens System Settings, another app. "Request Permission" isn't reachable for Location while the service is
  off; use the microphone: while macOS hasn't decided, Allow this visit shows "Request Permission" and macOS asks
  nothing until it is pressed. Don't press it: that shows the macOS (TCC) prompt, which the agent must not answer.
- `web-permissions-external-app`: not driven. Clicking a `mailto:` link in the VM is expected to show the prompt
  (Mail is installed); the fixture pages have no such link yet.
  `NewPermissionViewTests.test_externalSchemePermissions_whenDenied_doesNotOpenExternalApp` covers Never allow.
- `web-permissions-popups`: not driven. The fixture pages have no pop-up yet. A delayed `window.open` page is what
  `NewPermissionViewPopupTests` use (a local test page), with automation off (above).
  The pop-up counts as user-initiated until 6 s after the click (`userInitiatedPopupThreshold`); those tests lower it
  to 2 s with `POPUP_TIMEOUT_OVERRIDE`, an app environment variable the harness doesn't set, so the page must wait
  longer than 6 s (`popup-delayed.html` waits 3).
- `web-permissions-autoplay`: not driven: needs a page with autoplaying video; the promo needs a pre-existing
  profile, which a wiped VM isn't.
- `web-permissions-center`: driven by `examples/t19_web_permissions.py` (open, read the Location row, close by clicking
  the button again). Changing a decision through the pop-up and Remove: not driven.
- `web-permissions-settings`: Cmd+L, `type("Website Permissions")`, then `click("Settings → Website Permissions")`
  (the address bar's pane suggestion, below the search suggestions: Down + Return picks a search). Then the Recents
  row's pop-up, `press("WebsitePermissions.location")` and the detail's row pop-up: `examples/t19_web_permissions.py`.
  The sidebar button and General's link: not driven, OFF WINDOW (Gotchas). Defaults, search and Remove: not driven.
- Notifications: not driven. After an allow, the app asks macOS for notification authorization, a system prompt.
- Pixels, the second read for each decision (`<type>` is `camera`, `microphone`, `geolocation`, `notification`,
  `popups`, `external-scheme`, `autoplay-policy`): answering or closing the prompt fires
  `permission_authorization_<type>_<action>_macos` (`always`, `allow-once`, `never`, `deny-once`, `cancel`; an allow
  waiting at the System Settings step fires only when it resolves, so closing it there fires `cancel`). Open Settings
  fires `m_mac_permission_system_preferences_<type>`. The permission center fires
  `m_mac_permission_center_changed_<type>_to_<decision>` and `m_mac_permission_center_reset_<type>`. Settings fires
  `permission_settings_detail_<type>_macos` when a category opens, `permission_settings_default_…`,
  `permission_settings_site_changed_<type>_to_<decision>_macos` and `permission_settings_removed_<type>_macos`, each
  daily-and-count: it fires as `…_count` every time and `…_daily` once a day, so expect `…_count`. Autoplay has no
  prompt, and changing its pop-up in the permission center fires nothing (`setAutoplayDecision`); removing it fires
  `m_mac_permission_center_reset_autoplay-policy`. Changing Autoplay's default in Settings also fires
  `m_mac_autoplay_setting_<allow-all|block-audio|block-all>`, and the promo fires `m_mac_autoplay-promo_shown`,
  `_engaged`, `_auto-dismissed` and `_settings-click`. `t19` checks the `cancel`, `never` and `detail` ones.

## Gotchas

- Ids in Settings → Website Permissions are swallowed by their container's: every element of a Recents row reports the
  row's id `WebsitePermissions.Recent.<domain>|<type>` (no `.Decision`, `.Remove`), and every element of the detail
  but the default radios (`….Detail.Default.ask`, `.deny`) reports `WebsitePermissions.Detail` (no `.Title`, `.Back`,
  `.Group…`, `.Row…`). Find the row's `AXPopUpButton` by the row id in Recents, and by its description "Permission
  for <domain>, <Permission>" in the detail. Use `….Detail.Default.ask` to tell the detail opened.
- In the VM's 1440x900 screen, Settings → Website Permissions in the sidebar (y≈939) and General's link to it
  (y≈1231) are below the window: `press` stops with OFF WINDOW, and the harness can't scroll (no wheel; down arrows and
  space don't move the sidebar). Use the address bar's "Settings → Website Permissions" suggestion instead, and
  record those two paths as Unverified.
- Escape doesn't close the permission center (the run warns "changed nothing"), and it stays open across navigation:
  click `AddressBarButtonsViewController.permissionCenterButton` again to close it.
- In vm-1 (macOS 27.3) a system dialog "com.apple.sshd-session is requesting to bypass the system private window
  picker…" came up mid-run and took the front: every action then stops with `NOT FRONTMOST: UserNotificationCenter`.
  It's macOS re-confirming ssh's screen recording grant; the user answers it in the VM window, never the agent. A new
  VM shows the same for "screencapture" on its first proof run.
- macOS's own microphone decision for the app survives the verify reset. Undecided: Allow this visit shows "Request
  Permission". Allowed once by a person: Allow this visit gives the page the microphone with no system step. Off in
  System Settings → Microphone: Allow this visit goes straight to "Open Settings" with no macOS alert, and closing the
  prompt fires `permission_authorization_microphone_cancel_macos` and the page gets `NotAllowedError`. Read which one
  the VM is in before writing the expectation.
- One prompt per request: after close (or Allow this visit), the page must ask again (reload, click again) to show it.
  Never allow is saved: the next request is denied without a prompt, so remove the decision (the permission center's
  remove button) before asking again. A saved Always allow skips the site's choices but, while macOS lacks the
  permission (Location off in the VM), reopens the prompt at its System Settings step ("Open Settings").
- The prompt is an application-defined popover: clicking the page doesn't close it; use its close button.
- The permission center's decision pop-ups have no ids (except External apps): match the `AXPopUpButton` by its
  value inside the open popover.
- `find("Location")` also matches the File menu's "Open Location…": the permissions page's buttons are labelled
  "request <permission>" so a proof's `click` names one element.
- On duck.ai the button is hidden for the microphone (Duck.ai's voice chat owns it), and Settings hides duck.ai's
  microphone row. Exception: while macOS denies the microphone and the address bar isn't in chat mode, the button
  shows so the user can reach the "turn it on in System Settings" popover.
