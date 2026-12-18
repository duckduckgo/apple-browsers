# Browser menu and iPad menu bar

The Browsing Menu gives quick access to tabs, bookmarks, downloads and settings. On a website it also offers
actions for the current page. An iPhone Duck.ai tab has its own chat actions. On iPadOS 26 and later, the
system menu bar also offers browser commands and keyboard shortcuts.

## Sub-features

- `browser-menu-open` opens and dismisses the sheet on iPhone or the popover on a wide iPad.
- `browser-menu-ntp` shows shortcuts without page actions on a blank tab.
- `browser-menu-shortcuts` opens a new tab, Duck.ai, settings, saved items or data clearing.
- `browser-menu-bookmark` saves the page and offers Edit Bookmark on the next visit.
- `browser-menu-favorite` adds or removes a favorite. Removing it keeps the bookmark.
- `browser-menu-site-mode` reloads the mobile or desktop version of a site.
- `browser-menu-find` opens Find in Page and counts matches.
- `browser-menu-zoom` opens the per-site text zoom editor.
- `browser-menu-page-actions` shares, copies or prints a link, reports a problem or manages site protections.
- `browser-menu-variants` changes the available actions in Fire Tabs and on error pages.
- `browser-menu-keys` runs browser commands with a hardware keyboard.
- `browser-menu-chat` starts a chat or opens chat history and Duck.ai settings on an iPhone chat tab.
- `browser-menu-hold` goes directly to settings with a long press.
- `ipad-menu-bar` offers commands for the app, pages, tabs, Duck.ai and bookmarks.

## How to get to it (user POV)

| Where | How to open the Browsing Menu |
| --- | --- |
| iPhone, blank tab or portrait website | Tap the menu button in the bottom [toolbar](./toolbar.md), `id=Browser.Toolbar.Button.Menu`. The redesigned blank tab keeps it in landscape. |
| iPhone, landscape website with one bar | Tap `id=Browser.OmniBar.Button.BrowsingMenu` in the address bar. |
| iPhone, [Duck.ai tab](./duck-ai-tab.md) | Collapse the chat input and tap `role=button label="Browsing Menu"` beside it. |
| iPad, regular width | Tap `id=Browser.OmniBar.Button.BrowsingMenu` beside the address field. Duck.ai uses the website menu here. |
| iPad, window narrower than 678 points | Use the iPhone toolbar button when the bottom toolbar replaces the tab bar. |

Touch and hold the menu button for Settings. Debug builds and internal users go straight to the debug list.
For regular Settings in a proof, tap the menu button and then the Settings tile.

### Menu items

These are the English labels on the iOS 17+ sheet and popover. Use `id=` with the identifiers below.
Where the item has no id, use `role=button label="…"`. The last column gives a way to check the destination
or describes the state needed to make the action available. See Live coverage for the paths exercised.

| Item | Identifier or label | State or result |
| --- | --- | --- |
| New Tab | `Browser.Menu.NewTab` | Adds a blank tab. In Fire mode use the label New Fire Tab. |
| Duck.ai tile | `Browser.Menu.DuckAI` | Opens Duck.ai when its browsing menu setting is on. |
| Settings | `Browser.Menu.Settings` | Close with `Settings.Button.Done`. |
| Add Bookmark / Edit Bookmark | `Browser.Menu.AddBookmark` / label Edit Bookmark | The editor has `Bookmarks.Editor.Save`. Cancel returns to Bookmarks. |
| Add Favorite / Remove Favorite | `Browser.Menu.AddFavorite` / `Browser.Menu.RemoveFavorite` | Reopen on the same URL to check the new action. |
| Share | Share | System share sheet, close with `header.closeButton`. |
| Find in Page | Find in Page | Check the field, query and count using the selected Find controls. |
| Zoom | Zoom or Zoom (NN%) | A saved site level appears in the label. Use a registrable domain. |
| Desktop Site / Mobile Site | Desktop Site / Mobile Site | The label offers the other mode. Check the user agent after reload. |
| Bookmarks | `Browser.Menu.Bookmarks` | `Bookmarks.List` contains `Bookmarks.Item` rows. Close with `Bookmarks.Done`. |
| Passwords / Downloads | `Browser.Menu.Passwords` / `Browser.Menu.Downloads` | Check the saved passwords or downloads screen. |
| New Chat / New Voice Chat / Chats / Duck.ai Settings | `Browser.Menu.NewChat` for New Chat, otherwise use the label | iPhone chat actions. See [full-tab chat](./duck-ai-tab.md). |
| VPN | `role=button contains="VPN"` | Can read VPN, Try for Free and offer a subscription. |
| Fireproof This Site / Remove Fireproofing | `Browser.Menu.FireproofSite` / `Browser.Menu.RemoveFireproofing` | Outside Fire Tabs. Confirm Fireproof if prompted. |
| Delete Tabs and Data | Delete Tabs and Data | Close the Fire sheet with `Fire.Confirmation.Button.Close`. |
| Report Broken Site | Report Broken Site | Cancel closes the report form. |
| Hide Toolbars | `BrowsingMenu.HideToolbar` | Check the controls collapse as in [Toolbar](./toolbar.md). |
| Disable / Enable Privacy Protection | `Browser.Menu.PrivacyProtection.Toggle` | If asked for feedback, choose Don't Send. Check for the opposite action after reload. |
| Copy Clean Link / Copy Link | Match the current label | Read back with `steps.clipboard(ios)`. Disabling protection can change the label. |
| Print | Print | Cancel closes the system print options. |

### iPad menu bar

Tap DuckDuckGo next to the date in the status bar to reveal the menus. You can also swipe down from the
top edge or move the pointer there. Choose a menu and then a command. Hardware shortcuts are in parentheses.

| Menu | Commands |
| --- | --- |
| DuckDuckGo | DuckDuckGo Settings (⌘,), Set DuckDuckGo As Default Browser, Add DuckDuckGo to Dock and Add Widget to Home Screen when offered. |
| File | New Tab (⌘T), New Fire Tab (⇧⌘N), Voice Search (⇧⌘.), import bookmarks and passwords, Open Location (⌘L), Close Tab (⌘W), Share and Print (⌘P). |
| Edit | Find in Page (⌘F). |
| View | Stop (⌘.), Reload (⌘R), show or hide Tabs (⇧⌘\), Passwords (⇧⌘A), Downloads (⇧⌘J) and the Duck.ai button (⇧⌘Y), Zoom In (⌘+), Zoom Out (⌘−) and Actual Size (⌘0). |
| Duck.ai | Open Duck.ai, New Chat (⌥⌘N), New Voice Chat (⌥⌘V), New Image Chat (⌥⌘G), recent chats and Delete All Chats. |
| Bookmarks | Show or hide Bookmarks (⇧⌘K), Add Bookmark (⌘D), Add Favorite (⌃⌘D), import, export, Favorites (⌥⌘1–9 for the first nine), folders and saved pages. |
| Window | New Tab on Right, Duplicate Tab, Previous Tab (⇧⌘[) and Next Tab (⇧⌘]). |
| Help | About DuckDuckGo and Share Feedback. More Keyboard Shortcuts lists commands without menu items. |

### Hardware keyboard

On iPhone and iPadOS before 26 the browser registers key commands directly. On iPadOS 26+ the menu bar
provides the shortcuts above. These are the bindings to try with a hardware keyboard.

- Use `ios.key("cmd+d")` for Add Bookmark, `ios.key("ctrl+cmd+d")` for Add Favorite and
  `ios.key("shift+cmd+k")` to show or hide Bookmarks. Other panels use ⇧⌘J (Downloads) and ⇧⌘A (Passwords).
- ⌘1–8 select numbered tabs, ⌘9 selects the last and ⌃Tab or ⇧⌃Tab cycles tabs. ⌘[ and ⌘] navigate history.
  ⇧⌘H goes Home on iPad with `iPadHomeButton` enabled.
- ⌘G and ⇧⌘G select the next and previous Find matches. Escape closes Find. Use `ios.key("cmd+=")`
  for Zoom In because the driver splits a key combination on `+`.
- ⇧⌘Y changes a saved setting. Press it again to restore the tab bar's Duck.ai button. ⌥⌘1–9
  opens the corresponding saved favorite.

## Driving it with verify-ios

Preconditions:

- Start with `steps.fresh_start(ios)`. Dismiss editing with `steps.dismiss_address_bar(ios)` and wait for
  `ios.expect_keyboard(shown=False)` before using the toolbar. For page actions, load
  `steps.open_fixture(ios, ios.token("menu"))` through the address bar.
- Pin the flags the chosen route needs. Use `fireMode` for Fire Tabs and `hideToolbarsMenuItem`
  for Hide Toolbars. Set `duckAI.enabled` and `duckAI.browsingMenu` in `PROFILE` for the Duck.ai tile.
  Declare `LIVE = ["duck.ai"]` when opening a real chat.

### Steps

- In portrait at full width, use `ios.tap(steps.BROWSING_MENU[ios.device])`. In iPhone landscape on a
  website, use the iPad locator. Check for `id=Browser.Menu.Settings` and a row specific to the state.
  On a website, tap `role=button label="Close"` and wait for the Settings tile to disappear. After a long
  press, look for `id=Debug.List` and return with `id=Debug.Close`.
- On a blank tab, check Bookmarks is available and Add Bookmark is absent. Dismiss with
  `ios.tap("id=PopoverDismissRegion nth=0")` after inspecting `ios.find` for duplicates. In iPhone
  landscape the sheet fills the screen. Use Close there. For New Tab compare `steps.tab_count(ios)`
  before and after and use `ios.expect_no_web_page()`. Regular and Fire Tabs have separate counts.
- **Bookmark and favorite.** Call `ios.mark()` before each action. Check `mb_abk_ios_{ios.form_factor}`
  for Add Bookmark and `mb_af_ios_{ios.form_factor}` for Add Favorite. Reopen to check Edit Bookmark
  and Remove Favorite. In Bookmarks, look for the fixture title immediately under a `Bookmarks.Item`
  in `ios.snapshot()["tree"]`. Matching only the title can also select the tab strip. The confirmation
  toast disappears quickly.
- **Site mode.** Read `ios.eval("return navigator.userAgent")`. Choose Desktop Site on iPhone or Mobile
  Site on iPad. Wait for Macintosh to appear or disappear, respectively. Check the token after reload,
  reopen the menu, select the other mode and check the original user agent and page again.
- **Find.** The worked proof `examples/t23_browser_menu_and_ipad_menu_bar.py` pins `legacyFindInPage` on
  and `legacyFindInPageUIWithSystemFindEngine` off. Use `ios.scroll_to('role=button label="Find in Page"')`
  and tap that button. Check focus with `ios.expect_focused("FindInPage.Query")`, clear any previous query
  and type the unique fixture token into `id=FindInPage.Query`. Wait for
  `id=FindInPage.ResultCount label="1 of 1"`. Tap Done and check the field and keyboard disappear.
  Read the original fixture token. Repeat with `ios.key("cmd+f")` and the Edit menu on iPad.
  With `legacyFindInPage` off, the system controls use `find.searchField`, `find.resultLabel`,
  `find.previousButton`, `find.nextButton` and `find.doneButton` (Close).

### Selecting an iPad menu bar item

The status bar, menus and commands belong to SpringBoard. Start on a loaded page with no sheets open.

```python
ios.tap('app=springboard role=statictext label="DuckDuckGo"')
ios.tap('app=springboard role=button label="Edit"')
ios.tap('app=springboard role=button label="Find in Page"')
ios.expect_focused("FindInPage.Query")
```

Use the same button locator for the other menu names. Opening a menu can leave the app tree unchanged.
Check for one of its commands in SpringBoard, then verify the effect of selecting it in the app.
For example, File exposes New Tab and View exposes Reload. Use `role=button` because menu titles can
also match static text. The initial DuckDuckGo title needs `role=statictext` to exclude the full-screen
app card with the same label. Swiping down on that title also revealed the menu bar. Swiping down on
the app's tab switcher opened the switcher, and swiping the tab strip focused the address bar.

### Narrow iPad window

1. On a website, use `ios.swipe("down", 'app=springboard role=statictext label="DuckDuckGo"')`.
   Tap Window, Move & Resize and Left, each with `app=springboard role=button` and its label.
2. iPadOS can stash the window offscreen while offering a second app. The toolbar then exists but isn't
   hittable. Check `ios.find('app=springboard id="DuckDuckGo"')`. On the test iPad the Dock icon was
   `nth=0` at the bottom of the screen and the Home Screen icon was `nth=1`. Tap the Dock icon to
   restore the half-width window.
3. Wait for `id=Browser.Toolbar.Button.Menu` to be visible. Tap it for the sheet or hold for Debug.
   The device still reports `ipad`, so the usual device-based menu lookup picks the wrong button.
   Run this on a disposable simulator and let `prove` delete it afterwards.

### Reaching states

- A valid page adds Share, Find in Page, Zoom and the desktop/mobile site switch. Look for the target mode
  (Desktop Site on a fresh iPhone fixture, Mobile Site on iPad). Copy Link can read Copy Clean Link.
  Reload depends on refresh button placement. Use a registrable domain for the Zoom editor.
- To reach a load error, submit `http://127.0.0.1:1/` plus a fresh token through `id=searchEntry`. Open the
  menu and scroll to `role=button label="Report Broken Site"`. Add Bookmark and Find in Page are absent.
- Look for `id=Browser.Menu.FireproofSite` or `id=Browser.Menu.RemoveFireproofing` on a non-DuckDuckGo
  site outside Fire mode. The protections switch is `id=Browser.Menu.PrivacyProtection.Toggle` outside
  search results. Site Permissions (`id=BrowsingMenu.SitePermissions`) needs a site permission decision.
- Translation needs an available translation offer. The YouTube ad blocking row needs a supported playable
  video. Email Protection needs a signed-in account, VPN needs `vpnMenuItem` and available App Store products,
  and internal feedback needs an internal user.
- Use `steps.open_duckai_new_chat(ios)` with `aiChatChromeMenuButtonIPad` enabled on iPad. On iPhone,
  `steps.dismiss_address_bar` and Escape left the chat keyboard up. Tapping the heading
  (`role=statictext label="Duck.ai, by DuckDuckGo"`) collapsed the input and exposed Browsing Menu.
  Look for New Chat (`id=Browser.Menu.NewChat`), New Voice Chat, Chats and Duck.ai Settings in place
  of page utilities. Pin `aiChatNativeChatHistory` for native history. On iPad the Duck.ai menu bar
  section needs Duck.ai enabled. Its recent chats and the Bookmarks folders reflect saved content.
- To start with the Duck.ai tile and chat actions hidden, set `PROFILE = {"duckAI.browsingMenu": False}`.
  For a saved Zoom label, change the level on the site. The default `settings.textZoom` does not set a
  site-specific level.

### Live coverage

- **Both devices on 27.2** opened the blank-tab menu and chose New Tab, opened the website menu,
  saved a bookmark and reopened the menu to check Edit Bookmark. The landscape website menu opened
  and closed on the same page. Holding the portrait button opened Debug. With `fireMode` enabled,
  holding the tab switcher and choosing New Fire Tab produced the New Fire Tab tile in the browser menu.
  Both also opened the error-page menu, confirmed Report Broken Site was available without Find or Add
  Bookmark, opened and dismissed the menu on live Duck.ai and reached Debug by holding that tab's button.
- **iPhone** also opened the blank-tab menu in landscape and reached Debug from the landscape website button.
- **iPad** opened all eight menu bar headings through the status-bar title. Each exposed its own commands.
  Edit > Find in Page focused the search field. Command-F opened it independently. With two different
  fixture tokens, ⌘T opened a tab, ⇧⌘[ and ⇧⌘] switched tabs, ⌘1 and ⌘9 selected the first and last,
  ⌘L focused the address field and ⌘W returned to the first page. After ⌘D, the browser menu offered
  Edit Bookmark. Swiping down from the status-bar title also revealed the bar. After resizing to the
  left half, tapping the bottom toolbar button opened the sheet and holding it opened Debug.
- **Worked proof** checks the blank-tab menu, bookmarked and favorite states, Bookmarks list, site mode
  round trip, Find and landscape menu on both devices. On iPad it uses the keyboard to save a second
  page and toggle Bookmarks, and checks Find through both Command-F and Edit > Find in Page.

The command table is an inventory. The coverage above names the actions exercised inside the menus.

### Not driven

- ⌃⌥Delete for Clear Tabs and Data didn't open the confirmation sheet. The runner’s Delete key may differ
  from the expected Backspace input. Use `steps.fire(ios)` to exercise clearing through its button.
- Zoom shortcuts on a real domain, the zoom slider and Remove Fireproofing were not verified. The local
  fixture has no registrable domain. Zoom does not open there and Fireproof can leave the same action
  in the menu even after a confirmation toast. On a real site the editor's slider lacked a unique locator.
- Pointer reveal of the iPad menu bar requires moving a pointer to the top edge. The runner has no hover action.
- Holding the menu button in a non-internal release build opens regular Settings. The verifier runs a Debug
  build. The older pre-iOS 17 browser menu is outside the simulator targets.
- The conditional rows under Reaching states document what makes them appear. These runs didn't set up
  a translation offer, a supported YouTube video, a permission decision, an Email Protection account,
  App Store products or an internal-user profile. Reload Page needs the refresh button in the menu.
- The worked proof selects Find from Edit. Separate runs inspected the other headings. Selecting
  every command would require additional state, including recent chats, saved folders, a page still loading
  for Stop, and files for import. It does not exercise destructive or system setup actions such as Delete
  All Chats or changing the default browser.

## Gotchas

- On iPad `Browser.Menu.List` can exist without being hittable. Wait for the Settings tile instead.
  On iPhone, offscreen rows can leave the tree. Scroll back or reopen before checking an earlier row.
  When the scrolled header's Close button is covered, dismiss through the outside region.
- On iPad, wait for the popover to finish closing before sending ⇧⌘K. Check `id=Bookmarks.Done` after
  each toggle. Sending the shortcut during the transition can leave Bookmarks open.
- The blank-tab menu in portrait has no Close button on either device. Look for `id=Browser.Menu.List` and its tiles.
  Scroll for rows below the fold. A label can match a button and its text, so scope label queries to
  `role=button`. The landscape sheet can show Close even on a blank tab.
- On iPad the address-bar menu button can have the accessibility label Bookmarks. Use its id.
- A blank tab lacks page actions. Stop needs a loading page. Dismiss address-bar editing before Find, Zoom,
  Print or Share. Use two tabs for Previous and Next. Onboarding hides browser commands and a modal can
  disable shortcuts.
- The iPad menu bar can remain available over a sheet while its commands are disabled. Close Bookmarks
  with `id=Bookmarks.Done` before choosing Edit > Find in Page.
- Passwords depends on `autofillAccessCredentialManagement`, which rejects a local flag override. To control
  its state, use the [served configuration](./shared-steps.md#starting-state-profile) with
  `features.autofill.features.accessCredentialManagement.state` set to `enabled` or `disabled`.
