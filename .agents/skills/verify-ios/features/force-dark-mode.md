# Force Dark Mode for Websites

On iPhone and iPad, users can give websites a dark background and light text when browsing in dark mode.
With System Default, the page follows the device appearance. Choosing the Light app theme hides the switch
under Settings > Appearance. Choosing Dark or System Default restores its previous value. Sites excluded by
the privacy configuration keep their own colors.

## Sub-features

- `force-dark-mode-toggle` turn Force Dark Mode for Websites on or off for the browser.
- `force-dark-mode-theme` change the app theme or let it follow the device.
- `force-dark-mode-page` see an open light-only page darken and restore its colors on the next load after switching off.
- `force-dark-mode-system` follow changes to the device appearance with the app theme set to System Default.
- `force-dark-mode-exceptions` leave excluded sites in their original colors.

## How to get to it (user POV)

- **Browsing menu, both devices.** Open Settings > Appearance. The switch is directly below Theme.
  Driven on both by t22.
- **Theme, both devices.** In Appearance, choose Dark, Light or System Default under Theme. With System Default
  and the switch on, change the device appearance in Control Center or Settings > Display & Brightness.
  The app picker was driven on both. The simulator appearance control stands in for the system UI.
- **New tab message, both devices.** If a message offers to change appearance, tap its action to go straight
  to Appearance. Driven on both with a local message. Its button text can vary.
- **iPhone shortcuts.** All driven.
  - On a new tab, dismiss the keyboard, then choose Customize Your Start > All Settings. In Settings,
    Set Your Address Bar Position under Next Steps opens Appearance when the address bar is at the top
    and the section is still showing.
  - On a page, hold the customizable button in the address bar or [toolbar](./toolbar.md), choose Customize,
    then go back one level from the button picker to Appearance.
- **Hardware keyboard, both devices.** Press Command-comma on a page, then choose Appearance. Driven on both.
- **iPad menu bar.** On iPadOS 26+, swipe down from the top of the screen and choose DuckDuckGo >
  DuckDuckGo Settings… > Appearance. Driven on iPad.
- **Hold the browsing menu, both devices.** On a non-internal release build this opens Settings directly.
  Not driven to Appearance. Both verify-ios Debug builds opened `id=Debug.List` on a long press.

## Driving it with verify-ios

Preconditions:

- Use iOS 18.4 or newer and pin `FLAGS = {"forceDarkModeOnWebsites": True}`. After `steps.fresh_start(ios)`
  the switch starts off. It has no launch profile key, so turn it on through Settings. Pin the flag to `False`
  to check the missing switch and footer with the Dark app theme (driven on both).
- For `force-dark-mode-theme`, set `PROFILE = {"settings.theme": "systemDefault"}`. Other values are `"dark"`
  and `"light"`. With System Default, call `ios.appearance("dark")` **after** `fresh_start` to make the device dark.
- Worked proof `examples/t22_force_dark_mode.py` uses only the local fixture server.

### Open Appearance and change the setting

1. Call `steps.open_settings(ios)`. This taps `id=Browser.Toolbar.Button.Menu` on iPhone or
   `id=Browser.OmniBar.Button.BrowsingMenu` on iPad, then Settings.
2. Call `ios.scroll_to('role=button label="Appearance"')`, then
   `ios.tap('role=button label="Appearance" nth=0')`. The outer row and the nested button both match.
3. For `force-dark-mode-toggle`, wait for `role=switch label="Force Dark Mode for Websites"`. Read that
   locator with `ios.get` (`"0"` off, `"1"` on). Call `ios.mark()`, tap `role=switch label="" nth=0`, then use
   `ios.eventually` to check the labeled value changed. The first unlabeled switch is the control inside
   the row. Confirm with `ios.find("role=switch")` if the layout changes.
4. Check `m_web_extension_dark_reader_enabled_ios_{ios.form_factor}` or
   `m_web_extension_dark_reader_disabled_ios_{ios.form_factor}` according to the change. Use
   `steps.close_settings(ios)` to return to the page.
5. For `force-dark-mode-theme`, tap the button labeled with the current choice, e.g.
   `role=button label="System Default"`, then `role=button label="Light"`. Check that the selected theme reads
   Light and the switch and footer are gone. Choose Dark to see the switch with its previous value.

### Check the page

- **Open page** (`force-dark-mode-page`). Before enabling the switch, load a white page with black text and no
  dark styles using `steps.serve` and `steps.open_url`. Have the page assign a random ID on each load as in
  t22. Read that ID and the body's computed background and text colors with `ios.eval`. After enabling the
  switch, wait up to 20 seconds for a dark background, light text and `data-darkreader-scheme="dark"` on
  the root element. Check that the ID stayed the same. After switching off, load the same page with a
  fresh query and check for the original colors and a new ID. Capture all three states.
- **Device appearance** (`force-dark-mode-system`). With System Default and the switch on, alternate
  `ios.appearance("light")` and `ios.appearance("dark")` on the same page. Wait for
  `matchMedia("(prefers-color-scheme: dark)").matches` and both colors to follow each change. The harness
  restores the simulator appearance.
- **Excluded domain** (`force-dark-mode-exceptions`). Keep the flag pinned. Set up a controlled exception
  before launch with the [shared steps](./shared-steps.md) for a served privacy configuration.

```python
config = steps.embedded_privacy_config()
config["features"]["forceDarkModeOnWebsites"]["exceptions"] = [{"domain": "127.0.0.1"}]
PROFILE = {
    "internalUser": True,
    "privacyConfigURL": steps.serve("privacy-config.json", config),
    "settings.theme": "systemDefault",
}
```

With the device dark and the switch on, load the light-only page first at the served URL with
`127.0.0.1` replaced by `localhost` and confirm it darkens. Then load it on `127.0.0.1` and check for
the original white background and black text. Both hosts reach the same local server.

### Other routes

- **Keyboard.** Use `ios.key("cmd+,")`, wait for `role=button label="Done"`, then follow step 2.
- **iPad menu bar.** Call `ios.swipe("down", 'app=springboard role=statictext label="DuckDuckGo"')` on
  the status bar. Tap `app=springboard role=button label="DuckDuckGo"`, then
  `app=springboard role=button label="DuckDuckGo Settings..."` (three periods). Resume with step 2
  in the app. The status label, menu button and window can all match DuckDuckGo, so include the role.
- **New tab and Next Steps on iPhone.** Use `PROFILE = {"settings.addressBarPosition": "top"}`.
  After `fresh_start`, tap `label="Customize Your Start"`. Scroll to and tap
  `label="All Settings" nth=0`. Wait for Done, then scroll to and tap
  `label="Set Your Address Bar Position" nth=0`. Both rows expose nested controls with the same label.
  Check the switch on the resulting screen.
- **Button pickers on iPhone.** With the default buttons on a loaded page, use
  `ios.long_press("id=Browser.Toolbar.Button.Fire")` or `ios.long_press("id=Browser.OmniBar.Button.Customizable")`.
  Tap `label="Customize"`, then `id=BackButton` once. Wait for the labeled switch before reading it.
- **Message.** Serve a local message with an Appearance action using the profile below. If the action is
  missing after `fresh_start` (check with `ios.exists('label="Open Appearance"', 6)`), call `steps.new_tab(ios)`
  and `steps.dismiss_address_bar(ios)`. The iPad run needed this second tab. Tap `label="Open Appearance"`
  and check for the switch. This profile requires internal-user mode.

```python
message = {
    "id": "f43fc62a-46ec-4c50-a1d4-8aa9dc76d291",
    "content": {
        "messageType": "big_single_action", "placeholder": "Announce",
        "titleText": "Website appearance", "descriptionText": "Change website colors.",
        "primaryActionText": "Open Appearance", "primaryAction": {"type": "navigation", "value": "appearance"},
    },
}
PROFILE = {
    "internalUser": True,
    "debug.configURLs.remoteMessagingConfig": steps.serve(
        "appearance.json", {"version": 1, "messages": [message], "rules": []}
    ),
}
```

## Gotchas

- Use the keyboard shortcut from a loaded page. On a fresh iPad tab, Command-comma opened iPadOS Settings
  in one run. Wait for the browser's Done button before looking for Appearance.
- Check for the labeled switch before tapping the unlabeled one. With Light selected or the flag off, the
  row and its footer disappear and the first switch controls something else.
- The standard `steps.open_fixture` page follows the device theme by itself. A dark fixture, toolbar or Settings
  sheet alone cannot prove that a website was recolored.
- A temporary style can darken the page before the dark scheme attribute appears. Wait for both. Turning
  the switch off or choosing Light can leave the open page dark until the next load.
- Under heavy load the first page can darken before the exception check completes. The lookup times out
  after 500 ms. Start with the non-excluded host, check the excluded page after loading settles and report
  any first-load miss separately from later loads.
