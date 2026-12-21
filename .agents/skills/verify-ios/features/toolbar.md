# Toolbar

On iPhone, the bottom toolbar opens bookmarks and passwords on a new tab and shows Back and Forward on a web
page. Fire, the tab switcher, and the browsing menu are available in both states. In landscape, the phone can
combine these controls with the address bar. At regular iPad widths, the address bar carries navigation and the
browsing menu, and the tab bar carries Fire, the tab switcher, and the plus button.

## Sub-features

- `toolbar-navigation` steps through a tab's history or jumps to a page from the Back or Forward menu.
- `toolbar-library` opens bookmarks or saved passwords.
- `toolbar-fire` opens data clearing and lets the user cancel, delete, or open Data Clearing settings.
- `toolbar-tabs` opens the tab switcher, creates a tab, or opens a New Tab, New Fire Tab, or New Chat menu.
- `toolbar-menu` opens the browsing menu or jumps to settings on a long press.
- `toolbar-customize` changes the action in the iPhone toolbar's customizable slot.
- `toolbar-visibility` hides and restores the controls while browsing.

## How to get to it (user POV)

| Action | iPhone | iPad at regular width |
| --- | --- | --- |
| Back and Forward | On a webpage, tap `id=Browser.Toolbar.Button.Back` or `id=Browser.Toolbar.Button.Forward`. Touch and hold either arrow for its page history. | Use `id=Browser.OmniBar.Button.BrowseBack` or `id=Browser.OmniBar.Button.BrowseForward` beside the address field. The same history menus are available. |
| Bookmarks and Passwords | On a blank tab, tap `id=Browser.Toolbar.Button.Bookmarks` or `id=Browser.Toolbar.Button.Passwords`. | Bookmarks is `id=Browser.OmniBar.Button.Bookmarks`. Passwords is in the browsing menu. |
| Fire | Tap `id=Browser.Toolbar.Button.Fire` when the slot is set to Fire. Appearance can also assign Fire to the customizable address-bar button. | Tap `id=Browser.Toolbar.Button.Fire` in the tab bar. Both devices also have a Fire button inside the tab switcher. |
| Tab switcher | Tap `id=Browser.Toolbar.Button.TabSwitcher`. Pick a tab or use the switcher's New Tab button. | Tap the same id in the tab bar. You can also tap a tab directly in the strip. Its close button and context menu close it. The context menu can close the other tabs when more than one is open. Drag a tab along the strip to reorder it. |
| New tab without opening the switcher | Touch and hold the tab switcher. With Fire Tabs enabled, choose New Tab, New Fire Tab, or New Chat if Duck.ai is enabled. With Fire Tabs disabled, the long press opens a tab directly. | Tap the plus button (`label="Add 24"`) to open a tab in the current mode. With Fire Tabs enabled, touch and hold the plus or the tab switcher for the choices. With Fire Tabs disabled, holding the tab switcher opens a tab directly. |
| Browsing menu and settings | Tap `id=Browser.Toolbar.Button.Menu` for the browsing menu. Touch and hold it to open Settings directly. Debug builds open the debug list. | Tap or hold `id=Browser.OmniBar.Button.BrowsingMenu`. |
| Toolbar customization | Touch and hold the customizable slot and choose Customize, or open Settings > Appearance > Toolbar. Options are Delete Tabs and Data, Bookmarks, Home, New Tab, Passwords, Share, VPN, Downloads, Add Bookmark, Add Favorite, Zoom, and Duck.ai Voice when available. | The customizable slot is iPhone only. |
| Hide and restore | Scroll down a long page, then scroll back toward the top. The floating layout can show a domain capsule. Tapping it restores the controls. On an eligible loaded page, use Hide Toolbars (`id=BrowsingMenu.HideToolbar`) in the browsing menu. | Settings > Appearance > Hide Tab Bar While Scrolling lets eligible pages collapse the top bars. Scroll back toward the top to restore them. |

In iPhone landscape with a single bar, look for `BrowseBack`, `BrowseForward`, `BookmarksLeading`, `Passwords`,
and `BrowsingMenu` under the `Browser.OmniBar.Button.` prefix. Fire and the tab switcher retain their
`Browser.Toolbar.Button.` ids.
The redesigned new-tab page keeps the bottom toolbar in landscape. A narrow iPad window can also show
the bottom toolbar in place of the tab bar.
[Full-tab chat](duck-ai-tab.md) and [Contextual chat](duck-ai-contextual.md) cover Duck.ai shortcuts and chat controls.
[Address bar](address-bar.md) covers placement, input, and swiping between tabs.

## Driving it with verify-ios

Preconditions:

- Start with `steps.fresh_start(ios)`. Dismiss address-bar input and wait for the keyboard to disappear before
  driving the iPhone toolbar.
- Use `steps.open_fixture(ios, ios.token("toolbar"))` for a loaded page. Load distinct URLs for navigation and
  use distinct page titles for history menu selection.
- Pin `fireMode` for the new-tab menu and `fireButtonRefinements` for data clearing scope choices. Pin
  `customizeNTPIcons` for customizing the blank-tab toolbar and `hideToolbarsMenuItem` for Hide Toolbars. Pin
  `slideToDelete: False` when a proof needs the tappable Delete All confirmation. For floating chrome, pin `floatingUIiOS26` or `floatingUIiOS27` for the target runtime.

### Steps

- **Navigate.** The worked proof `examples/t18_toolbar.py` opens two fixture URLs in one tab. Tap Back, then
  Forward. Check both the URL and the fixture token on each page. For a history menu, hold the relevant arrow,
  choose the page title, and check the URL. History rows include the title and URL subtitle in one
  accessibility label. On the local fixture, use `role=button contains="verify-ios fixture,"`.
- **Open the library.** Start on the new-tab page on iPhone. Tap Bookmarks or Passwords and check the destination.
  On iPad, tap Bookmarks beside the address bar or choose Passwords in the browsing menu.
- **Use Fire.** Open two fixture tabs. Tap Fire and confirm Delete All at `id=alert.forget-data.confirm`. Verify
  that one blank tab remains and that the fixture's local data is gone. `examples/t7_fire_button.py` shows how
  to check tab counts, localStorage, the daily pixel, and the data-clearing wide event. When present,
  `id=Fire.Confirmation.Button.ThisTab` clears the current tab. Check for a blank tab in its place and select
  the other tab to confirm its page survived. `id=Fire.Confirmation.Button.Settings` opens Data Clearing.
  The browsing menu also offers Delete Tabs and Data. Scroll the iPhone sheet to reach it when it is below the fold.
- **Use the tab controls.** Tap the switcher and look for Done or `id=TabSwitcher.Button.Done`. For a creation
  route, read `steps.tab_count(ios)` first. For the switcher's plus button, try `id=TabSwitcher.Button.NewTab`,
  `role=button label="New Tab"`, or `label="Add 24"` depending on the layout. After the action, check the count and verify that the new tab has no
  webpage. For New Fire Tab, check for a selected tab card titled Fire Tab. Regular and Fire Tabs have separate
  counts. On iPad, Close Other Tabs asks for confirmation. Choose Close Tabs, then check that the tab whose
  menu you opened survives.
- **Open the menu.** Look for `id=Browser.Menu.List` on iPhone and `id=Browser.Menu.Settings` in the iPad popover.
  On either device, look for `id=Debug.List` after a long press in a Debug build.
- **Customize.** Choose an option in Toolbar Button, return to the browser, then tap the slot and verify the
  destination or page change. For New Tab, Share, Add Bookmark, Add Favorite, and Zoom, start from a loaded page.
  The toolbar's Home assignment replaces the current tab with a blank tab. For Zoom, open a page on a
  registrable domain. For example, declare `LIVE = ["duckduckgo.com"]` and use the DuckDuckGo privacy page.
  The editor does not open on the loopback IP fixture.
- **Restore the toolbar.** Scroll on a long fixture and compare control availability before and after. On a phone
  with floating chrome, tap `id=Browser.FloatingDomainCapsule` when it appears and check that the controls return
  on the same URL. On iPad, with Hide Tab Bar While Scrolling on, use an app-level up swipe and check that
  `id=Browser.Toolbar.Button.Fire` is no longer hittable. Swipe down and check that Fire is hittable again.

### Live coverage

- **Both devices.** On iOS 27.2, `t18` drove Back and Forward and checked the destination URL and page text after
  each tap. Separate verify-ios runs selected pages from both arrows' long-press history menus and confirmed the
  displayed fixture after each selection. Both devices also opened Bookmarks, the browsing menu, the Debug list,
  Fire confirmation and its Data Clearing settings, and the tab switcher. Both opened New Tab, New Fire Tab,
  and New Chat from the tab switcher's long-press menu. With Fire Tabs off, holding the tab switcher opened
  a blank tab directly on both devices. The switcher's own New Tab button opened a blank tab too. Fire
  confirmation also opened from the switcher and the browsing menu. Delete This Tab left a blank replacement
  and preserved the other fixture tab. Delete All cleared fixture storage and left one blank tab. The
  data-clearing wide event passed on iPad and timed out on iPhone, where a separate read confirmed storage
  was empty.
- **iPhone.** The blank-tab Passwords button opened saved passwords. A scroll and the browsing menu's Hide Toolbars
  item each collapsed the toolbar, and tapping the domain capsule restored it. Holding the customizable slot and
  using Settings > Appearance > Toolbar both opened Toolbar Button. The configurable slot opened Bookmarks, Passwords, Downloads, the share sheet, the VPN
  subscription screen, and Fire confirmation. Home replaced the loaded tab, New Tab added a blank tab, and
  Add Bookmark and Add Favorite each showed a save confirmation. Zoom opened on a page with a registrable
  domain. Duck.ai Voice opened its first-use prompt. Fire also opened from the configurable address-bar button. In the landscape single bar, Back and Forward navigated, Fire opened
  confirmation, and the tab switcher and browsing menu opened.
- **iPad.** Passwords opened from the browsing menu. The tab-bar plus opened a tab, and its long-press menu opened
  New Tab, New Fire Tab, and New Chat. Tapping a tab selected it. Tapping its close button and choosing Close Tab
  from the tab's context menu each closed it. Close Other Tabs kept only the fixture tab after confirmation.
  With Hide Tab Bar While Scrolling already on, scrolling down the page hid the top controls and scrolling
  back restored them.

### Not driven

- **iPad Hide Tab Bar While Scrolling switch.** Tapping the switch through its accessibility locator left the value
  unchanged. Scrolling with the setting already on was driven separately.
- **Slide To Delete All.** The phone showed the slide control. The driver can address the track, but it has no
  locator for the thumb and no press-and-drag action. The tappable confirmation has a separate flag setting.
- **Voice session and subscribed VPN.** The Duck.ai Voice route reached the first-use terms prompt. The VPN route
  reached the subscription screen on a simulator without a VPN entitlement.
- **Release Settings on a long press.** The verifier builds Debug, so both long presses opened the Debug list.
- **Narrow iPad windows and drag-to-reorder.** The verifier uses full-screen iPad windows and has no window resize
  or press-and-drag action. It drove tab selection and the context menu with native locators.
- **Other runtime layouts.** The live runs used iOS 27.2. The classic toolbar and the legacy new-tab page's
  landscape layout need separate runs.

## Gotchas

- The customizable slot retains `Browser.Toolbar.Button.Fire` under other assignments. Check the selected
  setting before using that id to clear data. If the assignment needs a page and its button is disabled on a blank tab,
  open a page before holding it, or use Settings > Appearance > Toolbar.
- On a blank iPhone tab, Back and Forward give way to Bookmarks and Passwords. On a loaded page, a disabled
  arrow means there is no history in that direction. Load a second page in the same tab to enable Back.
- Use `ios.find` to disambiguate duplicate iPad tab labels before choosing `nth=`. When the switcher is open
  over the iPad tab bar, both Fire buttons can report the same id. Inspect which control is hittable.
  The icon layouts can expose the switcher Fire control as `label="Close all tabs and clear data"`.
- Fire can use a sheet or popover depending on the device and feature flags. After confirming a burn, wait
  for the toolbar to become hittable again before taking another action.
