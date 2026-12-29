# Address bar

Tap the address bar to edit the current address, open a URL, or search the web. The bar offers suggestions
as you type and shows page controls when you finish editing. On iPhone, you can put the bar at the top or bottom.
On iPad, the bar stays at the top.

## Sub-features

- `address-bar-focus` opens the input from the browser, a shortcut, or an app entry point.
- `address-bar-edit` replaces or clears the draft. Cancel leaves the current page open.
- `address-bar-navigate` opens an address or submits a web search.
- `address-bar-suggestions` opens a suggested query, site, favorite, bookmark, or history entry. An open-tab
  suggestion selects that tab.
- `address-bar-clipboard` copies or shares a page link and submits clipboard text with Paste & Go.
- `address-bar-page-controls` reloads or stops loading the page, opens its privacy dashboard, or closes its tab.
- `address-bar-placement` changes the iPhone bar's position or restores it after the browser chrome collapses.
- `address-bar-input-mode` switches between Search and Duck.ai when enabled.
- `address-bar-voice` opens Private Voice Search when enabled.

## How to get to it (user POV)

| Entry point | iPhone | iPad |
| --- | --- | --- |
| Tap the field on a blank tab | Tap the redesigned new-tab page's inline `id=searchEntry`. With the redesign off, tap the bar in browser chrome. | Tap `id=searchEntry` in the top bar. |
| Tap the current address on a page or search results | Tap `id=searchEntry` at the top or bottom. | Tap the same ID at the top. |
| Open a blank tab with Settings > General > Keyboard > New Tab on | Open New Tab from the tab switcher, the browsing menu, or the tab-switcher button's long-press menu. | Use the tab-bar plus, the tab switcher, the browsing menu, or ⌘T. The plus button also has a long-press menu. |
| Launch or return to the app | Keyboard > New Tab controls focus when the app opens on a blank tab. Keyboard > App Launch controls focus when the app opens on a web page. | The same two settings apply. |
| Press ⌘L | The browser handles the hardware shortcut. | ⌘L focuses the bar. File > Open Location in the iPad menu bar uses the same action. |
| Use a Search widget or the Search app intent | Home Screen, Lock Screen, and Control Center widgets and the app intent open `ddgNewSearch://`. It focuses an eligible blank tab or opens one. | The same deep link handles the supported widgets and app intent. |
| Start a search from Duck.ai | Use New > New Search in the chat header, or New > Search in the newer menu. The optional Home button also opens a new Search tab. | Use the Search control when Search & Duck.ai is enabled. |
| Bring back hidden browser chrome | After scrolling or choosing Hide Toolbars, tap `id=Browser.FloatingDomainCapsule`, then tap the bar to edit. | Hide Tab Bar While Scrolling can hide the top bars. Scroll back to bring them into view. |
| Touch and hold the resting bar | On a website, the menu offers Share, Copy Link or Copy Clean Link, Move Address Bar, and Close Tab. A blank tab omits the link actions. | The menu offers the page link actions and Close Tab. |
| Touch and hold the focused field | The edit menu offers Paste & Go when the clipboard contains text. | Look for Paste & Go in the edit menu. |
| Change placement | Use the resting bar's menu or Settings > Appearance > Address Bar Position. Settings also offers Set Your Address Bar Position when eligible. The iPhone onboarding placement picker also offers Top and Bottom. | Fixed at the top. |
| Clear or dismiss the draft | Use `id=Browser.OmniBar.Button.ClearText` and `id=UnifiedToggleInput.Button.Dismiss`. | Use `id=Browser.OmniBar.Button.ClearText` and `id=Browser.OmniBar.Button.Dismiss`. The browser also handles a hardware Escape command. |
| Select a suggestion | Tap a row or choose one with the arrow keys and Return. | The suggestions appear in a popover. Tap a row or use the arrow keys and Return. |
| Use a page control | Use `id=PrivacyIcon` or the reload or stop control when visible. Appearance settings affect reload placement and full-address display. | The privacy and reload or stop controls are beside the field. The optional `id=Browser.OmniBar.Button.Home` returns the current tab to the new-tab page. |
| Change input mode or open voice search | When enabled, use `id=AddressBar.Button.Search` and `id=AddressBar.Button.DuckAI`. Private Voice Search adds `id=Browser.OmniBar.Button.VoiceSearch` when eligible. | Use `id=Browser.OmniBar.Button.ModeToggle.Search` and `id=Browser.OmniBar.Button.ModeToggle.AIChat`. The microphone is `id=Browser.OmniBar.Button.VoiceSearch`. |

## Driving it with verify-ios

Preconditions:

- Start with `steps.fresh_start(ios)`. It leaves the address bar unfocused.
- Use `ios.fixture_url(token)` with a fresh token. For live search results or network suggestions, declare
  `LIVE = ["duckduckgo.com"]`.
- To set the initial iPhone position, use `PROFILE = {"settings.addressBarPosition": "top"}` or `"bottom"`.
  To prove new-tab autofocus, set `"settings.keyboard.onNewTab": True` and open a tab through the UI.
- Pin `omniBarLongPressMenu` for the resting menu. For the floating iPhone bar, pin `floatingUIiOS26` or
  `floatingUIiOS27` for the target runtime. Pin `hideToolbarsMenuItem` for the browsing-menu action, and
  `unifiedURLPredictor` for inputs near the URL and query boundary.

### Live coverage

- **Both devices.** The worked proof drove the blank-tab and web-page taps, Return on a local URL, and Cancel on
  iOS 27.2. It checked the loaded URL and fixture token after navigation and after cancelling the draft. Exploration
  also drove Command-L, Clear, web search with Return, Reload, Stop, the privacy dashboard, Copy Clean Link,
  Share, Close Tab, and the Search and Duck.ai mode buttons. Bookmark, favorite, and history suggestions
  opened distinct fixtures. A search phrase suggestion submitted the selected query. An open-tab suggestion
  selected the existing fixture tab and closed the blank tab. Paste & Go opened a fixture URL copied in
  DuckDuckGo. The Search deep link focused a blank tab from a loaded page. Cold launch into a blank tab and
  clearing tabs with Fire both focused the resulting blank tab.
- **iPhone.** The tab switcher, browsing menu, and long-press New Tab menu each opened and focused a blank tab.
  New Fire Tab in the same long-press menu focused the Fire tab's field. The legacy new-tab field also focused
  after disabling the redesign.
  The long-press placement menu moved the browsing bar to the bottom and back to the top. Settings > Appearance
  moved it to the bottom through the Top and Bottom picker.
  Scrolling and Hide Toolbars both collapsed the chrome. Tapping the domain capsule restored it on the same fixture.
  The configurable Share button opened the share sheet.
- **iPad.** Command-T, the tab-bar plus, the browsing menu, and the plus button's long-press menu opened and
  focused a blank tab. The optional Home button returned the current tab to a blank page and focused the field.

### Not driven

- **Escape dismissal, both devices.** Command-L focused the field. The runner's Escape keystroke left focus and
  the keyboard unchanged on both iOS 27.2 simulators. The Cancel buttons worked.
- **Physical widgets and the Search app intent, both devices.** These start outside DuckDuckGo. The runner
  requires the app to stay in the foreground for UI actions. Sending the deep link exercises its handler.
- **iPad menu bar’s File > Open Location and Window > New Tab on Right.** The runner sends keystrokes and
  drives app descendants. It has no action for the system menu bar.
- **App Launch on an existing web page, both devices.** The runner reached the switch in Settings > General >
  Keyboard. Tapping its accessibility row left the value off.
- **Show Full Site Address on iPad.** Settings > Appearance exposed the switch. The runner's row tap left it off.
  The Hide Tab Bar While Scrolling variant needs the same Settings setup.
- **Keyboard focus restoration on a warm return or a swipe to a previously focused tab.** These depend on the
  previous foreground or tab focus state. The worked proof starts from a fresh install.
- **Other new-tab and keyboard routes.** New Fire Tab on iPad, swipe past the last iPhone tab, and the iPad
  tab switcher's plus need separate focus checks. The live iPad runs used the tab-bar plus and its New Tab menu. Customize >
  Always Show Keyboard was not exercised through its settings sheet.
- **Input gestures and alternate Duck.ai routes.** The live mode checks used the toggle buttons. The focused
  swipe gestures, Shift+Return, the Ask Duck.ai suggestion, and the Duck.ai header actions need their own checks.
- **Private Voice Search, both devices.** The runner reached Settings > Accessibility. The labeled switch row
  kept its value off after a tap. Speaking and submitting a transcript require voice input.
- **The address-bar experience prompt.** The app suppresses the prompt in UI tests and automation.
- **Onboarding’s placement picker.** The live address-bar runs skip onboarding. The [onboarding map](onboarding.md)
  describes how to start with onboarding enabled.

### Related entry points

- The iPhone toolbar can open a New Fire Tab through its long-press menu. The iPad tab-bar plus offers the same
  choice. Keyboard > New Tab also applies to these tabs. On iPhone the redesigned new-tab page's
  Customize > Always Show Keyboard changes the same setting.
- A left swipe beyond the last tab in iPhone browsing chrome can open a new tab. Swiping back to a previously
  focused blank tab can restore its focus. Selecting a blank tab in the iPad tab bar or closing a tab to reveal
  a blank one can also focus the field. With New Tab on, clearing tabs with Fire can focus the remaining blank tab.
- In iPhone's focused layout, swiping down can dismiss the input. When Search & Duck.ai is on, the suggestions
  surface also supports a left swipe for Duck.ai and a right swipe for Search. On iPad, Shift+Return can switch
  the focused Search input to Duck.ai.
- The address bar's configurable button, `id=Browser.OmniBar.Button.Customizable`, can offer direct Share.
  Its current action depends on Appearance settings. Use the button's label to confirm which action is set.
- The address-bar experience prompt can focus the field after you choose to enable Search & Duck.ai. The app
  suppresses this prompt in UI tests and automation. Use `duckAI.enabled` and `duckAI.searchInput` in `PROFILE`
  to start with the mode control enabled for a separate test.

### Steps

- **Focus and cancel.** Tap `id=searchEntry` and check `ios.expect_focused("searchEntry")`. Type a draft, then
  call `steps.dismiss_address_bar(ios)`. Check that focus left the field and that the page URL stayed the same.
- **Submit.** Use `ios.type("-", text, submit=True)` to type and press Return in the focused field. For a local
  URL, check the URL and `ios.expect_web_text("#token", token)`. For a query, read the search results URL and its
  query parameter. `steps.open_fixture(ios, token)` drives the direct URL path.
- **Select a suggestion.** Visit a fixture or save a bookmark or favorite to seed the state. Type a distinguishing
  prefix. Read `ios.snapshot()` to discover the full `Autocomplete.Suggestions.ListItem.` IDs. Look for
  `SearchPhrase-`, `Website-`, `Favorite-`, `Bookmark-`, `History-`, `SERPHistory-`, `OpenTab-`, or
  `AskAIChat-` after that prefix. Tap the full ID for plain rows. For rows with a trailing action, use the
  suggestion's static text label so the tap lands on the title. Check the destination by reading the URL or fixture token.
  For `OpenTab-`, check the selected page and the tab count. If you searched from a blank tab, the app
  closes that blank tab as it selects the existing one.
- **Open a new search from outside the app.** Run `xcrun simctl openurl <udid> ddgNewSearch://`. If iOS asks to
  open DuckDuckGo, accept with `ios.alert("accept", button="Open")`. This prompt can belong to SpringBoard.
  Give the prompt time to appear. The iPad retry allowed 20 seconds. Check focus on a blank tab.
- **Reveal or move the bar.** On a long fixture, swipe up within the loaded page and tap the iPhone domain
  capsule. If the web view is ambiguous, use the app-wide swipe while the fixture is visible. To collapse the bar
  from the browsing menu, choose `id=BrowsingMenu.HideToolbar` on a loaded page. Check that the bar is visible and the same fixture is loaded. For placement, long-press the resting bar and
  tap the Move Address Bar action. Compare the bar's frame before and after on the same page.
- **Use the menus.** Long-press the resting field and check the clipboard after Copy Link or the selected tab after
  Close Tab. For Share on iOS 27.2, check for `id=ActivityListView`. The iPhone sheet also exposes
  `id=actionGroupCell label="Copy"`. For Paste & Go, use Copy Clean Link on a fixture, open a blank tab, and
  long-press its focused field. Select `label="Paste & Go"` and check the fixture token.
- **Open the privacy dashboard.** Inspect `id=PrivacyIcon` and `id=privacy-icon-shield.button` with `ios.find`.
  Tap the hittable shield on the current layout.
  Check for View Connection Information and the fixture's host. Tap Done to return to the page.
- **Reload or stop.** Change the fixture status, tap `id=Browser.OmniBar.Button.Refresh` or
  `id=Browser.OmniBar.Button.RefreshExternal`, and check that the status returned to `idle`. For Stop, serve a
  slow page and tap `id=Browser.OmniBar.Button.StopLoading` while it is loading.
- Worked proof `examples/t17_address_bar.py` covers focus, cancel, and direct URL navigation.

## Gotchas

- The resting and focused fields share `searchEntry`. On iPhone, the input can move into a different native
  element during focus. After verifying focus, type into `"-"`. If the ID is ambiguous, inspect `ios.find` and
  choose the hittable match.
- The resting field can display the site name or the search query. Focusing a site exposes its editable URL.
  Read the web channel to confirm the address the selected tab loaded.
- A fresh iPhone can show the system's Slide to Type introduction. Tap Continue before submitting.
- Touch and hold the resting field for page actions, or the focused field for text actions.
- Use the title's static text to tap a history or search phrase suggestion. Tapping the whole iPhone row by ID
  can activate the trailing control. In the live run that removed the history row or filled the search draft.
- `FloatingUIXCUITests.swift` covers placement and scrolling on iPhone. See the [onboarding map](onboarding.md)
  for onboarding and the [Duck.ai maps](README.md#features) for chat entry points.
