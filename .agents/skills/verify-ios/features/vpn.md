# VPN

DuckDuckGo VPN comes with the subscription. The user opens it from Settings, the browsing menu or the system's widget,
Control Center and Siri, turns it on and off, picks a server location, snoozes it, and changes its network and
notification settings. While it's on, the device's traffic goes through a DuckDuckGo server.

## Sub-features

- `vpn-screen` Settings > VPN opens the DuckDuckGo VPN screen: "DuckDuckGo VPN is Off" or "is On", a status line
  ("Not connected"), the switch, and the location, VPN Settings and FAQs and Support rows.
- `vpn-location` the location row opens VPN Location, with Nearest Location under Recommended and the countries under
  All Countries.
- `vpn-settings` VPN Settings holds VPN Notifications, the widget, Control Center and Siri shortcuts, Exclude Local
  Networks, Exclude Carrier Services, Enforce Strict Routing, DNS Server and Copy VPN Diagnostics; a changed switch
  keeps its value.
- `vpn-faq` FAQs and Support opens the VPN help.
- `vpn-connect` the switch turns the VPN on and off; the first time, iOS asks to add VPN configurations. Blocked, see
  Gotchas.
- `vpn-snooze` while on, "Snooze For 20 Minutes" pauses it and "Wake Up" resumes it. Blocked with `vpn-connect`.
- `vpn-system-entry` the home screen widget, the Control Center control, the Siri shortcuts ("Enable DuckDuckGo VPN",
  "Disable DuckDuckGo VPN") and the home screen quick action "Open VPN". Not driven: the runner drives the app, not
  the home screen or Control Center.

## How to get to it (user POV)

The VPN shows only with a subscription whose plan includes it.

- iPhone and iPad: browsing menu, Settings, DuckDuckGo Subscription, the row labelled "VPN, Off" or "VPN, On".
- iPhone and iPad: the browsing menu's VPN item. Not driven yet.
- The system entry points of `vpn-system-entry`, outside the app.
- The VPN screen and its subscreens carry no accessibility ids: drive them by label.

## Driving it with verify-ios

Preconditions:

- A subscription with the VPN entitlement: `PROFILE = steps.SIMULATED_ACTIVE`. It sets the launch profile key
  `debug.subscription.simulatedState` to `active`, which the app honours only with `"internalUser": true` in the same
  profile. The state is simulated: Settings shows the VPN row and the VPN screen opens, but there is no account or
  token, so nothing that calls the VPN backend works. Buying or signing in to a subscription is out of scope here.
- The VPN starts off; `steps.fresh_start(ios)` reinstalls the app, so settings changed by an earlier run are gone.

- **Open.** `steps.open_vpn(ios)`: Settings, the VPN row (`steps.tap_row`, since SwiftUI lists the row's button
  twice), and waits for `contains="DuckDuckGo VPN is O"`.
- **Read the state.** `label="DuckDuckGo VPN is Off"`, `label="Not connected"`, and the switch's value with
  `ios.get("role=switch nth=0")` ("0" off, "1" on). SwiftUI exposes the Toggle as two switches at one frame with no
  label, both with the same value.
- **Location.** `ios.tap('role=button label="Nearest Location"')`, then `label="VPN Location"`, `label="Recommended"`
  and the selected row's `id=checkmark label="Selected"`. Back with `id=BackButton`, then
  `steps.close_vpn_widget_tip(ios)` before scrolling the VPN screen.
- **VPN Settings.** `ios.tap('role=button label="VPN Settings"')`. Switches read by label, for example
  `role=switch label="Exclude Carrier Services"` ("0" or "1"); flip one with
  `steps.tap_settings_switch(ios, "Exclude Carrier Services")`. Prove it stuck by going back and reopening VPN
  Settings. The DNS row reads `role=button label="DNS Server, DuckDuckGo"` with the default.
- **FAQ.** `role=button label="FAQs and Support"` on the VPN screen.
- Worked proof: `examples/t19_vpn_screen.py` (iPhone and iPad).

## Gotchas

- `vpn-connect` and `vpn-snooze` are blocked. Turning the VPN on needs a signed-in staging subscription (the simulated
  state has no token, and no launch profile key signs one in) and a packet tunnel. No VPN code handles the Simulator
  specially, and whether its tunnel runs there is unverified. Report them with
  `ios.unverified("VPN: <claim>", "needs a signed-in staging subscription and a packet tunnel on the Simulator (features/vpn.md)")`.
  Don't tap the VPN switch under the simulated state: the result would show the missing account, not the VPN.
- All Countries stays empty under the simulated state: the country list comes from the VPN backend. Report picking a
  country as unverified with the same reason.
- A labelled switch in VPN Settings spans the whole row, and a tap at its centre lands on the text and changes
  nothing. The control is an unlabelled switch inside the row's frame; `steps.tap_settings_switch` picks it by frame,
  because `find` returns matches in an order that isn't the tree's.
- An "Add VPN Widget" tip can appear on the VPN screen while it is open (seen on iPad after coming back from VPN
  Location). It pushes VPN Settings below the fold mid-scroll, and XCUITest then fails the lookup with an automation
  type mismatch instead of reporting it missing. `steps.close_vpn_widget_tip(ios)` closes it with its Close button.
- On iPad, Settings is a shorter sheet, and one swipe of `ios.scroll_to` can carry a row from below the fold past the
  top. Scroll to rows with `steps.scroll_into_view(ios, locator)`, which swipes back down one screen at a time after
  a miss.
- While the VPN screen is open, the Settings list stays in the tree behind it: an unscoped `role=switch` or label can
  match elements of both.
- The "Share Feedback" row on the VPN screen appears only when the unified feedback form is enabled; it was absent in
  the worked proof's runs.
