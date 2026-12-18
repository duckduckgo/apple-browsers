# New Tab Page

A blank tab lets you search, open Duck.ai or visit a favorite. After inactivity it can offer a shortcut
back to the last tab. The redesigned iPhone page has a greeting, an inline search field and controls for
adding favorites and customizing the page. The classic page on iPhone and iPad shows the DuckDuckGo logo
or a grid of favorites under the address bar. Both layouts can show messages. Fire Tabs have their own
empty state without the regular favorites grid.

## Sub-features

- `ntp-open` open a regular or Fire tab, or return to an existing blank tab.
- `ntp-design` distinguish the redesigned iPhone page, classic layout and Fire Tab empty state.
- `ntp-home` reach the start page from a loaded page without increasing the tab count.
- `ntp-input` focus the field, switch modes, submit or dismiss the keyboard.
- `ntp-favorites` add, open, edit, remove, reorder and expand favorites.
- `ntp-customize` change the iPhone start page and open Settings.
- `ntp-return` return after inactivity, resume the last tab or see all tabs.
- `ntp-messages` act on or dismiss a message on the start page.

## How to get to it (user POV)

### Open or revisit a tab

| Route | iPhone and iPad |
| --- | --- |
| Launch | Finish [onboarding](./onboarding.md), open the app with no saved tabs or return with a blank tab selected. An ordinary relaunch can restore a website instead. |
| Tab switcher | Tap the tab count, then **New Tab** (+). Choose the regular or Fire group first to open in that group. Pick an existing blank card to return to it. |
| Shortcut menus | Hold the tab count or the switcher's + and choose **New Tab** or **New Fire Tab**. With Fire Tabs off, holding the tab count opens a tab directly. |
| Browsing menu | Choose **New Tab** from a regular tab or **New Fire Tab** from a Fire tab. |
| Hardware keyboard | Try ⌘T or ⌘N in the browser or switcher. ⇧⌘N opens a Fire tab. Select an existing blank tab by number or cycle through the tabs. |
| Close or clear | Close the last page (× or ⌘W), or use Fire to delete this tab or all tabs. Fire is available from the toolbar, switcher and browsing menu. If the empty switcher stays open, use + to start again. |
| After inactivity | Choose **Open New Tab** in Settings > General > After Inactivity. Leave a page open and return after the selected interval. |
| Outside the app | Open Search from the search widget or app intent, Favorites from a widget, Add Favorite from an empty Favorites widget, or Fire from the Lock Screen or Control Center. |

- **iPhone.** Swipe left past the last tab on the address bar. In Settings > Appearance, assign **New Tab** or
  **Home** to the customizable toolbar or address-bar button, then use it from a website. New Tab adds a tab.
  Home replaces the current tab. In a [Duck.ai tab](./duck-ai-tab.md), open the **New** menu for **New Tab**,
  **New Search** or **New Fire Tab**. With `aiChatTabHandoffImprovements`, choose **Search** instead, or tap
  **Home** when `aiChatTabHomeButton` is on.
- **iPad.** Tap + in the tab strip, hold it for the mode menu, or select an existing blank tab in the strip.
  On iPadOS 26 and later, open **File** for **New Tab**, **New Fire Tab** or **Close Tab**. Under **Window**
  choose **New Tab on Right**, **Duplicate Tab** on a blank tab, **Show Previous Tab** or **Show Next Tab**.
  Home in the address bar or ⇧⌘H puts the start page in the current tab. Back can restore the website
  and Forward can revisit the start page.

### On the page

- Tap the [address bar](./address-bar.md) to search or enter a URL. Open Duck.ai from the iPhone field or
  the iPad tab bar. See [Toolbar](./toolbar.md) for bookmarks, passwords, Fire and the browsing menu.
- Tap a favorite to open it. Hold for **Edit** or **Remove**, or drag to reorder. On redesigned iPhone pages
  use **Add Favorite**, **See All** and **See Less**.
- **Customize Your Start** on iPhone opens Favorites visibility, Always Show Keyboard, the return shortcut and
  inactivity settings when available, Blue and Plain backgrounds, and **All Settings**.
- After inactivity, tap the previous page's card, open its More menu, or use the tab switcher shortcut.
  A message, when eligible, has its own action and dismiss controls.

## Driving it with verify-ios

Preconditions:

- Start with `steps.fresh_start(ios)`. Expect one blank tab with the keyboard hidden. The verifier pins
  `newTabPageRedesign` on for regular iPhone tabs. Use `FLAGS = {"newTabPageRedesign": False}` for classic
  iPhone coverage. iPad always uses the classic layout. Fire Tabs never use the redesign.
- Without an override, new installs follow `newTabPageRedesignNewUsers` (default on). Existing installs
  follow `newTabPageRedesign` (default off). The cohort is assigned once per install. The verifier’s local
  override of `newTabPageRedesign` takes precedence for both groups. The new-user flag is remote only
  and no launch profile key selects the cohort. A fresh proof can test a layout but cannot prove enrollment.
- Use `steps.open_fixture(ios, ios.token("ntp"))` for a website. The fixture works with `LIVE = []`.
  Declare `LIVE = ["duck.ai"]` for a real chat.
- Set `PROFILE = {"settings.keyboard.onNewTab": False}` for unobstructed controls. To test automatic focus,
  set it to `True`, open another tab and check `ios.expect_focused("searchEntry")` before dismissing.
- Pin `fireMode` for mode choices. For tappable Fire confirmations pin `fireButtonRefinements: True`
  and `slideToDelete: False`. Keep the initial mode and the expected count explicit.

### Opening and identifying the page

- Check `steps.expect_tab_count(ios, 1)` and `ios.expect_no_web_page()`. Look for
  `role=button label="Customize Your Start"` on the redesigned page. On iPad check that this button
  is absent and `id=Browser.TabsBar.Tab.Current` is visible. The classic logo has no reliable locator.
  With Fire Tabs enabled, the active iPad tab reads **Open new tab** or **Open fire tab**.
- For the onboarding handoff use `steps.fresh_start(ios, onboarding="returningUser")`,
  tap `steps.onboarding_intro(ios, "returningUser")`, then wait for and tap
  `role=button label="Start Browsing"`. With `"returningUserRestore"` choose **Skip** first.
- `steps.new_tab(ios)` uses the iPhone switcher or iPad ⌘T. To test the switcher itself on either device,
  tap `id=Browser.Toolbar.Button.TabSwitcher` then the switcher's `id=TabSwitcher.Button.NewTab`,
  `role=button label="New Tab"` or `label="Add 24"` depending on layout. The iPad strip's + is `label="Add 24"`.
  Hold the intended control with `ios.long_press`. Choose `id=Browser.NewTabMenu.NewTab` or
  `role=button label="New Fire Tab"`. Matching New Tab by label alone can also find the covered +.
- To reopen a blank tab, start with a blank tab and a fixture. Use `id=TabSwitcher.Tab.Open` with
  `label="Open new tab"` or `label="Open fire tab"`. With Fire Tabs off the blank card reads
  `label="Open home tab"`. On iPad the strip can duplicate the switcher label. Inspect `ios.find` before
  choosing a match. From the first tab use `ios.key("cmd+2")` or `ios.key("ctrl+tab")` for the second.
- Tap `steps.BROWSING_MENU[ios.device]` then `id=Browser.Menu.NewTab` or the Fire action by label.
  On iPhone, `ios.swipe("left", "id=searchEntry")` from the last loaded tab opens another tab.
  For hardware keys use `ios.key("cmd+t")`, `ios.key("cmd+n")` or `ios.key("cmd+shift+n")`.
- Check `steps.expect_tab_count(ios, n)` and `ios.expect_no_web_page()`. Check a page-specific control or
  the selected switcher card too. Reopening an existing tab or going Home should preserve the count.
  Use `steps.dismiss_address_bar(ios)` before tapping covered controls.
- On iPadOS 26+ use `ios.tap('app=springboard role=statictext label="DuckDuckGo"')` to reveal a hidden menu bar.
  Tap `app=springboard role=button label="File"` or `app=springboard role=button label="Window"`, then
  the command with the same SpringBoard button selector and its label. Verify the effect in DuckDuckGo.
  For **New Tab on Right**, put two different fixture pages in adjacent tabs and select the first.
  Check that the blank tab sits between them using **Show Previous Tab** and **Show Next Tab** and the
  fixtures’ tokens. **Duplicate Tab** on a blank tab should add a second blank next to it.
  The runner can warn that opening a menu changed nothing in the app tree. Confirm the system
  command is visible, take a screenshot, then check the selected tab, count and page after the tap.
- For iPad Home pin `iPadHomeButton: True` and set `PROFILE = {"settings.showHomeButtonOnIPad": True}`.
  Tap `id=Browser.OmniBar.Button.Home` on a loaded fixture. Check Back against the original token.
  Use `ios.key("cmd+shift+h")` for the shortcut.
- On iPhone pin `customizeNTPIcons` and the floating UI flag for the runtime (`floatingUIiOS27` on iOS 27).
  Hold `id=Browser.Toolbar.Button.Fire` or `id=Browser.OmniBar.Button.Customizable` from a website.
  Tap **Customize**, then `label="Home"` or `label="New Tab"`. These choices are static text. Check
  `ios.find` for a covered same-name button behind Settings. Return via Back to Appearance, Back to Settings
  and Done. Tap the original slot id even when its label has changed.
- For Duck.ai on iPhone, use `steps.open_duckai_new_chat(ios)`, then `id=AIChat.Header.Button.New`
  and the desired button label. The optional Home button is `id=AIChat.Header.Button.Chevron`.
- Close the only loaded page with `id=TabSwitcher.Tab.Close` in the switcher or its **Close** button
  in the iPad strip. Check for an empty switcher or a single selected **Open new tab** before proceeding.
- With two loaded pages, tap Fire then `id=Fire.Confirmation.Button.ThisTab`. Check for a blank replacement
  and the first page still open. With only one tab the sheet can offer just Delete All. In the switcher
  use `role=button label="Close all tabs and clear data"`. In the browsing menu look for
  `role=button label="Delete Tabs and Data"`. Confirm at `id=alert.forget-data.confirm` and check for
  one blank tab.
- For widget destinations use `xcrun simctl openurl <udid> ddgNewSearch://` on the proof's own device.
  Accept **Open** if prompted. Search can focus an existing blank tab. `ddgFavorites://` requests a blank tab
  without raising the keyboard. `ddgAddFavorite://` can land on a focused blank tab. Check for the form separately.
  `ddgFireButton://` clears data. Only do this on the isolated simulator.

### Input

- Tap `id=searchEntry`. Use `id=Browser.OmniBar.Button.AIChat` for the separate Duck.ai button on
  iPhone when present. On iPad the tab strip has `id=Browser.TabsBar.AIChatMenuButton`.
- With `PROFILE = {"duckAI.searchInput": True}`, look for
  `id=AddressBar.Button.DuckAI` and `id=AddressBar.Button.Search` on iPhone. On iPad use
  `id=Browser.OmniBar.Button.ModeToggle.AIChat` and `id=Browser.OmniBar.Button.ModeToggle.Search`.
  Switch back to **Search**, check focus, then submit a fixture URL and read the token.

### Remote messages

Serve a local Remote Messaging Framework config before launch. This needs `internalUser` and no live service.
Use a fresh install so a previous dismissal cannot suppress the message. For the classic page on either
device, save this as a temporary proof outside the checkout and run `$V prove "$proof"`. To exercise the
redesigned iPhone page, change the flag to `True`.

```python
"""Got It dismisses a locally served message on the classic New Tab Page."""
from verify_ios import steps

FLAGS = {"newTabPageRedesign": False}
RMF = {"version": 1, "rules": [], "messages": [{"id": "verify-ios-ntp-1", "content": {
    "messageType": "big_single_action", "titleText": "Verify NTP message",
    "descriptionText": "Served by verify-ios", "placeholder": "Announce",
    "primaryActionText": "Got It", "primaryAction": {"type": "dismiss", "value": ""}
}}]}
PROFILE = {"internalUser": True, "debug.configURLs.remoteMessagingConfig": steps.serve("rmf.json", RMF)}


def run(ios):
    steps.fresh_start(ios)
    ios.note(f"On {ios.device}, exercise ntp-messages through the Got It action.")
    title = 'contains="Verify NTP message"'
    if not ios.exists(title, 12):
        ios.launch()
        steps.dismiss_address_bar(ios)
    ios.expect_visible(title, 20)
    action = 'role=button label="Got It"'
    ios.expect_visible(action)
    ios.shot("message")
    ios.tap(action)
    ios.expect_hidden(title)
    ios.expect_hidden(action)
    ios.expect_no_web_page()
    ios.shot("dismissed")
    ios.launch()
    steps.dismiss_address_bar(ios)
    ios.expect_no_web_page()
    ios.expect_hidden(title)
```

Omitting `surfaces` makes the message eligible for this page. The first fetch can finish after the page
appears, so allow one relaunch. Check the title and action before dismissing. The close icon has no
reliable label. Include `value` even for a dismiss action. Look for `[Remote Messaging:] PARSING ERROR`
in `app.log` if the config is ignored.

### Favorites and customization

The worked proof `examples/t24_new_tab_page.py` checks the initial layout and the absence of the fixture
tile. It saves the fixture from the browsing menu, opens another tab and taps the favorite. The URL and
`#token` identify the page. The change in `#stored` from `empty` to `present` distinguishes a new load
from switching back to the first tab. The count stays at two.

- Tap `id=Browser.Menu.AddFavorite` from a website's menu. On the start page use
  `label="verify-ios fixture. Favorite"`. The classic grid also exposes `id=Favorites.Item` on every tile.
  Use distinct titles. Hold the tile for `role=button label="Edit"` or `role=button label="Remove"`.
  Wait for `id=Bookmarks.Editor.Save` before interacting with the editor. An immediate snapshot can still
  show the menu or Bookmarks. Cancelling Edit can leave Bookmarks covering the tile. Dismiss
  `id=Bookmarks.Done` if present.
- On iPhone tap `role=button label="Add Favorite"` (a static label matches too).
  Enter an optional Name and a URL, then **Save**. Use the complete `ios.fixture_url(token)` including
  the scheme. A bare host gets HTTPS. Name and URL are placeholders with empty labels. Check
  `ios.find("role=textfield")` for a covered `searchEntry` as well. The URL field gets initial focus.
  Once the sheet settles, `ios.type("-", ios.fixture_url(token), submit=True)` saves without a name.
  Wait for **Save** to disappear and check for `label="127.0.0.1. Favorite"`. A tap on **Save** during
  the transition left the sheet open.
- On iPhone tap `role=button label="Customize Your Start"`. Use `role=switch` for **Favorites**,
  **Always Show Keyboard** and **‘Return to’ Shortcut**. Use `role=button` for **Plain**, **Blue**, **Close**
  and **All Settings**. Check the effect on the page and open another tab to check persistence.
  `ios.get('role=switch label="Favorites"')` reads the value. Tapping the named row can leave it unchanged.
  Find the unlabeled switch at the same vertical position with `ios.find("role=switch")`, tap that match
  with `nth=` and read back the named value. Compare screenshots for background changes. The greeting varies.

### After inactivity

Pin `showNTPAfterIdleReturn`, `idleReturnNewTabPageOnForeground`, `idleReturnNewTabPageAtLaunch` and
`idleReturnLaunchWaitProtection` on. Use `PROFILE = {"debug.idleReturnThresholdSeconds": 3}`.
Check for **Open New Tab** under **Customize Your Start** on iPhone. On iPad use `steps.open_settings(ios)`, scroll to
`id=Settings.Main.General`, tap it, then choose **Open New Tab** from **Open Last Used Tab**.
Check the footer for **3 seconds**. The picker can still say **30 minutes**.
Enable the ‘Return to’ Shortcut. With the fixture showing, use `xcrun simctl launch <udid> com.apple.Preferences`,
wait past the threshold (nine seconds worked), then `xcrun simctl launch <udid> com.duckduckgo.mobile.ios`.
Avoid opening a URL on return. Check `id=NewTabPage.escapeHatch.card` and the blank page before
tapping the card. Verify the original URL and token. Tap `id=NewTabPage.escapeHatch.moreButton` for **Last Used Tab**,
**Close Last Used Tab** (regular tabs), **After Inactivity** and **Hide ‘Return to’ Shortcut**.
On the redesigned page the menu also offers **Delete Tab**. The classic card has a separate
`id=NewTabPage.escapeHatch.fireButton`. Use `id=NewTabPage.escapeHatch.showAll` on redesigned pages
and `id=NewTabPage.escapeHatch.tabSwitcher` on the classic layout.

### Live coverage

On iOS 27.2, the worked proof checks the first page, saves a favorite and opens it from another tab.
The other routes below were explored separately with verify-ios.

- **Both devices.** Fresh launch, relaunch with a blank tab selected, **Start Browsing** from
  the returning-user intro and after skipping the restore prompt, switcher + and card selection,
  browsing menu, long presses on the tab count and switcher +, ⌘T, ⌘N
  and ⇧⌘N in the browser and switcher. Checked regular and Fire tabs, the direct long press with Fire
  Tabs off, and selection of an existing blank tab with ⌘2 and Control-Tab.
- **Both devices.** Focus, switch modes, dismiss, load a URL, open Edit, remove a favorite, Delete All
  from the toolbar, switcher and browsing menu with a tappable confirmation, and open the four URL
  schemes above. After inactivity, tapped the card and **More > Last Used Tab** on separate returns
  and checked the original URL each time. The third return opened the switcher via the card shortcut.
- **Messages.** Drove the served message on the classic page on both devices and on the redesigned
  iPhone page. Only classic iPhone showed it on first launch in these runs. On each layout, **Got It**
  removed the message and it stayed gone after relaunch.
- **iPhone.** Swipe past the last tab, Home and New Tab in both customizable slots, both Duck.ai
  header variants, close the last page in the switcher, Delete This Tab, Favorites visibility, keyboard
  preference, both backgrounds, All Settings, Add Favorite, See All and See Less.
- **iPad.** Reopen a blank tab in the strip, tap and hold +, Home, ⇧⌘H, Back and Forward, close the
  last tab by its ×, ⌘W or **File > Close Tab**. Delete This Tab left the original fixture and a
  selected blank tab in the strip, but the field did not become tappable before timeout.
- **iPad menu bar.** File opened regular and Fire tabs. Window inserted a blank tab between two fixture
  pages and duplicated the blank tab beside it. **Show Previous Tab** and **Show Next Tab** confirmed
  the order using the fixture tokens and the selected tab’s label.

**Not driven or inconclusive**

- Actual widget, Lock Screen, Control Center and Siri/Shortcuts interactions need configured system
  surfaces. Opening their destinations only checks what the app does with the URL.
- Dragging favorites and sliding the Fire confirmation need a drag gesture. The iPhone runner timed out
  after ⌘W on the last page. The message’s separate × control had no stable label or id.
- Other onboarding branches require their own setup. Timed clearing needs a separate clearing policy.
  The return checks left the previous tab intact, so Close, Delete and Hide on the card are unverified.
  After terminating and relaunching the app past the idle threshold, both devices restored the fixture
  without showing the card. The shortcut was verified when foregrounding the running app.

## Gotchas

- On iPad, ⌘T immediately after **Add Favorite** left only the original tab in one run, even though
  the menu item had disappeared. The worked proof taps the tab strip’s + and checks the count.
- A blank tab has no web view. `ios.url()` fails and `ios.handles()` misses it. A visible `searchEntry`
  alone is insufficient because websites have one too.
- Fire and regular counts are separate. A Fire tab is a poor starting point for a favorites check.
- Inspect the confirmation label before clearing data. `id=alert.forget-data.confirm` can mean **Slide To
  Delete All**. A tap can succeed while the sheet stays up. The runner has no drag action.
- Five favorites fill the compact redesigned row (six at regular width). With exactly a full row there
  is no Add Favorite tile. Add another page through the browsing menu to reach overflow.
- Tap `role=button label="See All"`. Check `ios.find('role=button label="See Less"')` for the
  hittable header button (`nth=0` on the test iPhone) or the tile. Collapsed controls can stay in
  the tree. Check whether the extra favorite is hittable.
