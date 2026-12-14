# Toolbar

The toolbar holds the browser's buttons other than the address field. On iPhone it is the bar along the bottom: on a
new-tab page it shows Bookmarks, Passwords, Fire, the tab switcher and the menu; on a web page Back and Forward replace
Bookmarks and Passwords. Long-pressing Back or Forward lists the tab's history, long-pressing the tab switcher offers a
new tab, a Fire Tab or a new chat, and the Fire slot can be swapped for another action. Scrolling a page, or "Hide
Toolbars" in the menu, hides it, and the user brings it back. iPad has no bottom toolbar: Back, Forward, Bookmarks and
the menu sit in the address bar's row, and Fire, the tab switcher and New Tab sit in the tab bar. iPhone in landscape
puts the same buttons in the address bar's row. The address field itself (typing, suggestions, the privacy icon, the
reload and share buttons) is the address bar's map, [tracked here](https://app.asana.com/0/0/1221497646456152/f).

## Sub-features

- `toolbar-layout` the buttons follow the page: Bookmarks and Passwords on a new-tab page, Back and Forward (enabled
  only when there is history that way) on a web page; iPad and iPhone landscape move them into the address bar's row.
- `toolbar-back-forward` Back and Forward move through the tab's history.
- `toolbar-history-menu` long-pressing Back or Forward lists the pages that way; picking one jumps straight to it.
- `toolbar-tab-switcher` tapping the tab switcher opens the tab switcher; its badge is the tab count.
- `toolbar-new-tab-menu` long-pressing the tab switcher (or iPad's tab bar +) offers New Chat, New Fire Tab and New
  Tab.
- `toolbar-bookmarks-passwords` (iPhone new-tab page, iPad always) Bookmarks opens the bookmarks screen; iPhone's
  Passwords opens the passwords screen.
- `toolbar-menu-button` tapping the menu button opens the browsing menu; long-pressing it opens Settings (Debug
  settings in debug and internal builds).
- `toolbar-custom-button` the Fire slot can be set to another action (Settings > Appearance > Toolbar); long-pressing
  the slot offers "Customize".
- `toolbar-hide` (iPhone) scrolling a page down hides the toolbar, and "Hide Toolbars" in the menu hides it on
  purpose; the floating domain capsule (floating toolbar) or scrolling back brings it back.

## How to get to it (user POV)

Ids come from source and from a live run on iPhone 17 Pro and iPad Pro 11-inch (M5), iOS 27.2. "Driven" means a
live run on that device reached it.

- **iPhone toolbar container**: `Browser.Toolbar.Floating` with the floating toolbar, `Browser.Toolbar.Regular`
  without it. Buttons: `Browser.Toolbar.Button.Back`, `.Forward`, `.Bookmarks`, `.Passwords`, `.Fire` (label "Clear
  Tabs and Data"), `.TabSwitcher` (its count is the next element's label), `.Menu` (label "Browsing Menu").
- **iPad**: `Browser.OmniBar.Button.BrowseBack`, `Browser.OmniBar.Button.BrowseForward`,
  `Browser.OmniBar.Button.Bookmarks`, `Browser.OmniBar.Button.BrowsingMenu` in the address bar's row;
  `Browser.Toolbar.Button.Fire` (label "Fire Solid 24"), `Browser.Toolbar.Button.TabSwitcher` and `label="Add 24"`
  (New Tab) in the tab bar.
- **iPhone landscape**: no bottom toolbar. The address bar's row shows `Browser.OmniBar.Button.BrowseBack`,
  `.BrowseForward`, `Browser.Toolbar.Button.Fire` (empty label), `Browser.Toolbar.Button.TabSwitcher` and
  `Browser.OmniBar.Button.BrowsingMenu`.

Entry points:

- Back and Forward, tap: driven on both (`examples/t16_toolbar.py`). Driven on iPhone landscape by tree only (the
  buttons are there; not tapped).
- Back, long-press, then a history row: driven on both (t16). Rows are labelled "<page title>, <host/path…>", no ids.
  Forward's long-press menu (same menu, the pages ahead): not driven.
- Tab switcher, tap: driven on iPad by hand (opens the switcher, `TabSwitcher.Button.Done` closes it); on iPhone
  `steps.new_tab` taps it, used by `examples/t4_tabs.py` and t7.
- Tab switcher, long-press, then New Tab: driven on both (t16). New Fire Tab: driven on iPhone by hand. New Chat:
  belongs to [Duck.ai: full-tab chat](./duck-ai-tab.md); not driven here. iPad tab bar +, long-press, then New Tab:
  driven by hand.
- Bookmarks: driven on both by hand (`Bookmarks.Done` closes it). Passwords (iPhone new-tab page): driven by hand
  (`role=button label=Close` closes it). What those screens do is outside this map.
- Menu button, tap: driven on both; opens the browsing menu (`Browser.Menu.List`), a sheet on iPhone and a popover on
  iPad. Its items belong to the browser menu map, [tracked here](https://app.asana.com/0/0/1221497549583539/f).
- Menu button, long-press: driven on both in a debug build: opens Debug settings. A release build opens Settings;
  not driven.
- Fire, tap: opens the Fire confirmation, driven on iPad by hand (Close: `Fire.Confirmation.Button.Close`). Clearing
  itself is the Fire map's: `steps.fire`, `examples/t7_fire_button.py`.
- Fire slot, long-press, then "Customize": driven on iPhone by hand; opens Settings > Appearance > Toolbar Button
  with options Add Bookmark, Add Favorite, Bookmarks, Delete Tabs and Data, Downloads, Duck.ai Voice, Home, New Tab,
  Passwords, Share, VPN and Zoom (`text="New Tab"` etc., no ids). Choosing "New Tab", then tapping the slot on a web
  page opened a second tab: driven on iPhone by hand. The other actions: not driven.
- Settings > Appearance > Toolbar: the same picker; not driven from Settings (reached through "Customize").
- Hide on scroll (iPhone): `ios.swipe("up")` on a web page hides the toolbar. With the floating toolbar,
  `Browser.FloatingDomainCapsule` (label: the host) appears and tapping it brings the toolbar back: driven by hand.
  With `Browser.Toolbar.Regular` and a bottom address bar, the whole chrome hides with no capsule: driven by a
  throwaway proof.
- "Hide Toolbars" (iPhone, a web page that has finished loading): menu button, then `id=BrowsingMenu.HideToolbar`
  (`ios.scroll_to` it first: it is below the first screen of the sheet). Driven on iPhone by hand; the capsule brings
  the toolbar back. iPad has no such item: checked on iPad.
- Toolbar reveal tip ("Give this site the whole screen with Hide Toolbars…"): needs a page that locks the browser UI;
  not driven (see Reaching states).
- Hardware keyboard: ⌘[ or ⌘← goes back, ⌘] or ⌘→ forward; not driven here.
- iPhone address bar at the bottom (`PROFILE = {"settings.addressBarPosition": "bottom"}`): the address bar sits
  above the toolbar, which keeps the same buttons. Driven by a throwaway proof.

## Driving it with verify-ios

Preconditions:

- `steps.fresh_start(ios)`: one blank tab, so the toolbar starts in its new-tab-page layout.
- The tab switcher's long-press menu needs `fireMode` (on by default, remote); pin `FLAGS = {"fireMode": True}`.
  Without it a long-press skips the menu and opens a new tab straight away.
- The iOS 27 simulators show the floating toolbar (`floatingUIiOS27`, internal-only by default, which debug builds
  get). Pin `FLAGS = {"floatingUIiOS26": False, "floatingUIiOS27": False}` for the regular toolbar; the iOS 26 target
  uses `floatingUIiOS26`.
- "Hide Toolbars" needs `hideToolbarsMenuItem` (on by default) and a loaded, non-error, non-Duck.ai page.

### Steps

- **Two pages of history**: `steps.open_fixture` twice with different tokens.
- **Back / Forward**: tap the device's id (see How to get to it); proof `ios.expect_url_contains(token)` and
  `ios.expect_web_text("#token", token)`. Pixels `mt_bk_ios_<form factor>` and `mt_fw_ios_<form factor>`.
- **History menu**: `ios.long_press(back)`, then `ios.tap('contains="verify-ios fixture, 127.0.0.1"')` (the fixture
  page's title); proof: the URL, and `ios.wait(forward, "enabled")`. It fires no pixel.
- **New tab from the tab switcher**: `ios.long_press("id=Browser.Toolbar.Button.TabSwitcher")`, then
  `id=Browser.NewTabMenu.NewTab` (`label="New Fire Tab"` and `label="New Chat"` have no ids); proof
  `steps.expect_tab_count(ios, 2)` and `ios.expect_no_web_page()`. Pixels `m_tab_long_press_menu_displayed_ios_<ff>`
  and `m_tab_long_press_menu_new_normal_tab_ios_<ff>`, with `source=toolbar` on both devices (iPad's tab-bar tab
  switcher counts as the toolbar; its + reports `tabs_bar`).
- **Hide and reveal** (iPhone): menu, `ios.scroll_to("id=BrowsingMenu.HideToolbar")`, tap it; proof
  `ios.expect_hidden("id=Browser.Toolbar.Button.Fire")` and `ios.expect_visible("id=Browser.FloatingDomainCapsule")`;
  pixel `browsing_menu_hide_toolbar_ios_phone` (not checked in a run yet). Tap the capsule, then
  `ios.wait("id=Browser.Toolbar.Button.Fire")`.
- **Custom button**: long-press `Browser.Toolbar.Button.Fire`, tap `label="Customize"`, tap the option's text, then
  `id=BackButton` twice and `role=button label="Done"` back to the browser. The slot keeps its id.
- Worked proof: `examples/t16_toolbar.py` (Back, Forward, the history menu and the tab switcher's New Tab, with
  pixels, on iPhone and iPad).

### Reaching states

- **Regular vs floating toolbar**: pin the two `floatingUI` flags (Preconditions). Only the floating toolbar has the
  domain capsule.
- **Bottom address bar**: `PROFILE = {"settings.addressBarPosition": "bottom"}` (iPhone only; iPad is always top).
- **Landscape**: `ios.rotate("landscapeLeft")`; the bottom toolbar goes away and its buttons join the address bar's
  row.
- **Reveal tip**: `PROFILE = {"debug.resetToolbarRevealTip": True}`, but it shows only on a page that locks the
  browser UI and asks for the toolbar to hide, which the local fixture doesn't do.
  `iOS/AtbUITests/FloatingUIXCUITests.swift` (`verifyToolbarTipDismissal`, `verifyScrollLockToolbarTip`) covers it.
- **A custom button**: no launch profile key sets it; go through "Customize" (Steps).
- **VPN, Share, Duck.ai Voice and other custom actions**: VPN needs a subscription and Duck.ai Voice the live
  service; not driven.

### Already covered elsewhere

- `iOS/UITests/Browsing/BrowsingUITests.swift`: Forward after a relaunch restores history (toolbar Back and Forward).
- `iOS/AtbUITests/FloatingUIXCUITests.swift`: the floating chrome's long-press menus, landscape, the domain
  capsule, Hide Toolbars and its tips (and its absence on iPad), the default customizable Fire button.
- Maestro `.maestro/privacy_tests/08_navigation_with_back_forward.yaml`, `.maestro/release_tests/tabswitcher.yaml`
  and `firebutton.yaml`.

## Gotchas

- Labels don't follow the icon: after the Fire slot is customized it still reads "Clear Tabs and Data", and in
  iPhone landscape the Fire button has an empty label. Use the ids.
- On iPhone the keyboard covers the toolbar while a new tab's address bar is focused; `steps.dismiss_address_bar`
  first, or the buttons are `NOT_HITTABLE`.
- Back is disabled on the first page loaded from a new-tab page: Back doesn't return to the new-tab page.
- The tab switcher's long-press menu and Back's history menu are context menus: nothing in the tree closes them.
  Pick an item rather than trying to dismiss them. The iPad browsing menu popover closes with
  `id=PopoverDismissRegion`; the iPhone sheet didn't close with `swipe down` on its grabber or list in this run.
- A Fire Tab counts separately: after New Fire Tab the badge still read 1.
- On a Duck.ai tab the iPhone toolbar is different: see [Duck.ai: full-tab chat](./duck-ai-tab.md).
- Long-pressing the menu button in a debug build opens Debug settings, which close with `label="close"` on iPad.
- `ios.get(locator)` returns the element's value string, not a dict: use `ios.wait(locator, "enabled")` to check a
  button is enabled.
