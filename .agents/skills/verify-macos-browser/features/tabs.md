# Tabs

Each browser window shows its tabs in a bar at the top: pinned tabs first as small icons, then the regular tabs. The
user opens, selects and closes tabs, duplicates one, opens a new one right of the current one, pins and unpins, and
mutes a tab that plays sound. A right-click on a tab shows these actions plus closing the tabs to its left, its right
or all others. With more tabs than fit, the bar scrolls and shows scroll buttons. Dragging a tab reorders it, drops it
onto another window's tab bar, or tears it off into a new window. Settings → General → Tabs decides whether links
open in tabs or windows, whether a new tab or window takes the front, where a new tab goes, and whether pinned tabs
are shared by every window.

## Sub-features

- `tabs-open-close`: open a tab (Cmd+T, the + button, File → New Tab), select one (click, Ctrl+Tab and
  Ctrl+Shift+Tab, Cmd+1–9), close one (Cmd+W, its close button, middle-click, Close Tab in its context menu).
- `tabs-new-tab-position`: Settings "When creating a new tab": a new tab goes at the end or right of the current tab.
- `tabs-new-tab-on-right`: New Tab on Right, from the tab's context menu or the Window menu.
- `tabs-duplicate`: Duplicate Tab, from the tab's context menu or the Window menu.
- `tabs-close-others`: the context menu's Close Other Tabs submenu: tabs to the left, to the right, or all others.
- `tabs-pinned`: Pin Tab and Unpin Tab, the pinned tabs bar, Cmd+W on a pinned tab, and Settings "Pinned tabs are"
  shared across all windows or separate in each window.
- `tabs-mute`: a tab playing sound shows a mute button; it and Mute Tab or Unmute Tab in the context menu toggle it.
- `tabs-overflow`: with more tabs than fit, tabs shrink, then the bar scrolls between Scroll left and Scroll right.
- `tabs-drag-reorder`: dragging a tab along its bar moves it there.
- `tabs-new-window`: a tab into a window of its own: dragged above the bar or off the window, or Move Tab to New
  Window from the context menu or the Window menu.
- `tabs-to-other-window`: a tab dropped onto another window's tab bar moves there; Window → Merge All Windows moves
  every window's tabs into one.
- `tabs-link-opening`: Settings "Open links in new tabs instead of new windows" and "When opening links, switch to the
  new tab or window immediately", with Cmd-click, middle-click and Shift on links.
- `tabs-drop-content`: a link, file or text dropped on the tab bar opens a new tab; text dropped on a tab loads there.

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/DuckDuckGo/`) and were read in a verify build. Menu items get
their action's selector as AX id. No feature flag gates any of these; Show Tabs Vertically in the context menu is
the `verticalTabs` flag (internal only), not mapped here.

- The bar: pinned tabs in `PinnedTabsView` ("Pinned Tabs"), regular tabs in `TabBarViewController.CollectionView`
  ("Tabs") inside `TabBarViewController.CollectionView.ScrollView`. Each tab is an `AXRadioButton`
  `TabBarViewItem`, titled with its page title, value `1` when selected. Its parts: `TabBarViewItem.closeButton`
  ("Close Tab"), `TabBarViewItem.muteButton`, `TabBarViewItem.favicon`, `TabBarViewItem.title`.
- The context menu (right-click or Ctrl-click a tab; `TabBar/View/TabBarViewItem.swift`): `newToTheRightAction:`,
  `duplicateAction:`, `pinAction:` (titled Pin Tab or Unpin Tab; not in Fire Windows), `muteUnmuteSiteAction:`,
  fireproofing and bookmark items, `closeButtonAction:`, the "Close Other Tabs" submenu (regular tabs only:
  `closeToTheLeftAction:`, `closeToTheRightAction:`, `closeOtherAction:`), `moveToNewWindowAction:` (regular tabs
  outside Fire Windows).
- The Window menu (`Menus/MainMenu.swift`): `newTabNextToActive:`, `duplicateTab:`, `pinOrUnpinTab:`,
  `moveTabToNewWindow:`, `mergeAllWindows:` (more than one regular window), `showPreviousTab:`, `showNextTab:`.
- `tabs-open-close`: `NewTabButton` ("Open a new tab"), File → New Tab (`newTab:`, Cmd+T), File → Close Tab
  (`closeTab:`, Cmd+W), Cmd+1–8 select by position across pinned then regular tabs and Cmd+9 the last tab.
- `tabs-new-tab-position`: Settings (Cmd+,) → General → Tabs, pop-up "When creating a new tab" (no AX id; its value is
  "Add to the right of other tabs" or "Add to the right of the current tab"), default at the end. It places Cmd+T,
  the + button and More options → New Tab, not tabs a link opens (those go right after the tab that opened them).
- `tabs-new-tab-on-right`: `newToTheRightAction:` or `newTabNextToActive:`; it ignores `tabs-new-tab-position`.
- `tabs-duplicate`: `duplicateAction:` or `duplicateTab:`; disabled on Settings, subscription, release notes and
  onboarding tabs.
- `tabs-close-others`: right-click a regular tab → Close Other Tabs → one of the three items.
- `tabs-pinned`: `pinAction:` or `pinOrUnpinTab:`. A pinned tab moves to the end of the pinned bar; an unpinned one
  goes first among the regular tabs. Cmd+W on a pinned tab asks to hold or press again while
  `PreferencesGeneralView.warnBeforeClosingPinnedTabs` is on (default); Close Tab and middle-click close it at once.
  Settings → General → Tabs → `PreferencesGeneralView.pinnedTabsModePicker`: "Shared across all windows" or "Separate
  in each window"; switching to shared while windows hold different pinned tabs asks to confirm.
- `tabs-mute`: `TabBarViewItem.muteButton` exists only while the tab plays sound or is muted, titled "Mute Tab" or
  "Unmute Tab"; `muteUnmuteSiteAction:` in the context menu does the same. No main menu item.
- `tabs-overflow`: `TabBarViewController.leftScrollButton` ("Scroll left") and
  `TabBarViewController.rightScrollButton` ("Scroll right") appear once the tabs no longer fit, each disabled at its
  end; `NewTabButton` moves right of them. Debug → Append Tabs → 10 to 500 Tabs (`addDebugTabs:`) fills the bar.
- `tabs-drag-reorder`: drag a tab along its bar, regular or pinned. A tab doesn't cross between the two bars.
- `tabs-new-window`: drag a regular tab more than 10 points above the tab bar, or more than 100 points from it off
  the window; the new window opens with the tab under the pointer. Or `moveToNewWindowAction:`, `moveTabToNewWindow:`.
  The only tab of a window with no pinned tabs doesn't move out.
- `tabs-to-other-window`: drag a regular tab onto another regular window's tab bar; it lands where dropped, selected,
  and a window left with no tabs closes. Merge All Windows appends every other window's regular tabs to the front one
  and closes those windows; pinned tabs aren't merged.
- `tabs-link-opening`: Settings → General → Tabs: the checkbox "Open links in new tabs instead of new windows whenever
  possible" (no AX id, default on) and `PreferencesGeneralView.switchToNewTabWhenOpened` (default off). Cmd-click and
  middle-click open a background tab, Shift flips which; Cmd+Option opens a window. Off, Cmd-click opens a window.
- `tabs-drop-content`: drag a link, file or text from another app or the page onto the tab bar, the + button or a tab.

## Driving it

Preconditions:

- `LIVE = []`, no flags to pin. `AUTOMATION = True` only to set up a page with `navigate()`.
- A proof with two windows sets `CONDITIONS = dict(window=…)` so the second window opens beside the first, not over
  its tab bar: a pointer action on something another window covers is refused (`COVERED`).
- Pinned tabs start Separate in a VM (see Gotchas).

Per sub-feature:

- `tabs-open-close`: `key("cmd+t")` and `key("cmd+w")`, read back with `expect_tab_count` (`examples/t2_tabs.py`).
  `click("TabBarViewItem", nth=n, button="middle")` closes tab n (`examples/t16_tab_pointer.py`). Selection: a tab's
  value is `1`. `macOS/UITests/Tabs/TabBarTests.swift` uses Cmd+1; no UI test covers Ctrl+Tab or Cmd+9.
- `tabs-duplicate`: `click("TabBarViewItem", button="right")`, `press("duplicateAction:")`, then one more tab, the
  duplicate selected (`examples/t16_tab_pointer.py`). Also `macOS/UITests/Tabs/DuplicateTabTests.swift`.
- `tabs-new-window`: `drag("TabBarViewItem", nth=n, by=(1100, 0))` off the window's right side; proof is a second
  `TabBarViewController.CollectionView.ScrollView` and the front window's `tab_count()` of 1
  (`examples/t16_tab_pointer.py`). `by=(0, -100)` above the bar works the same. The menu items were pressed by hand in
  a VM, not in a proof. Also `macOS/UITests/Tabs/PinnedTabsTests.swift`
  (`testUnpinnedTabCanBeDraggedIntoNewWindowAndMapsIntoAnUnpinnedTab`,
  `testDraggingOnlyTabAboveWindowDoesNotResultInNewWindowBeingCreated`).
- `tabs-to-other-window`: `drag("TabBarViewItem", nth=0, to="TabBarViewController.CollectionView.ScrollView",
  to_nth=1)` drops the front window's tab onto the other window's bar; proof is one bar left and its tab count
  (`examples/t16_tab_pointer.py`). Merge All Windows was pressed by hand in a VM, not in a proof; no UI test covers it.
- `tabs-mute`: `navigate()` a `data:` page whose button starts a Web Audio tone, `click` the button, wait for
  `TabBarViewItem.muteButton`, then right-click → `press("muteUnmuteSiteAction:")`; proof is the button titled "Unmute
  Tab" (`examples/t16_tab_pointer.py`). No UI test covers mute.
- `tabs-pinned`: right-click → `press("pinAction:")`; proof is a `TabBarViewItem` inside `PinnedTabsView` (38×38) and
  one fewer regular tab. Driven by hand in a VM, not in a proof. Covered by `macOS/UITests/Tabs/PinnedTabsTests.swift`
  and `macOS/UITests/WarnBeforeQuitUITests.swift` (Cmd+W confirmation); Shared vs Separate by `DuplicateTabTests`
  (`testDuplicatePinnedTabWithSharedPinnedTabs`, `testDuplicatePinnedTabWithSeparatePinnedTabs`).
- `tabs-drag-reorder`: `drag("TabBarViewItem", nth=a, to="TabBarViewItem", to_nth=b)`; tabs with the same title
  can only be told apart by which one is selected. Driven by hand in a VM. Covered by `PinnedTabsTests`
  (`testPinnedTabsFunctionality`) and `DuplicateTabTests`.
- `tabs-overflow`: Debug → Append Tabs → `press("50 Tabs", nth=0)` with the Debug menu open; proof is both scroll
  buttons present, Scroll right disabled at the end. Driven by hand in a VM. `DuplicateTabTests` opens 40 tabs.
- `tabs-new-tab-on-right`, `tabs-close-others`: reached by hand in a VM (the items exist and run); not proved. No UI
  test covers them.
- `tabs-new-tab-position`, `tabs-link-opening`: not driven. The checkboxes and pop-up are in Settings → General;
  `set-default` before `build` sets `preferences.tabs.new-tab-position` (`atEnd` or `nextToCurrent`),
  `preferences.tabs.prefer-new-tabs-to-windows` and `preferences.tabs.switch-to-new-tab-when-opened`. Link opening is
  covered by `macOS/UITests/Tabs/TabNavigationInterfaceTests.swift`, `TabNavigationMenuItemTests.swift` and
  `TabNavigationPopupTests.swift`.
- `tabs-drop-content`: not driven: `drag` moves within the app, and nothing here starts a drag from another app.

## Gotchas

- A tab dropped below the tab bar lands on the web view, which takes it as a link: no new window. Tear a tab off above
  the bar or beside the window.
- The torn-off window has the source window's size and opens under the pointer, so above the bar it covers the first
  window's tab bar. Drag beside the window instead, or set `CONDITIONS` so there is room.
- Every window has its own bar and tabs with the same ids, front window first: pass `nth=` after reading `find`.
- In overflow, only the tabs on screen are in the accessibility tree, and right after Debug → Append Tabs the bar's
  children are empty until it scrolls: `tab_count()` and `find` count only what is shown.
- New tabs are all titled "New Tab": tell tabs apart by the selected one (value `1`) or give them pages.
- A fresh profile (every VM run) gets "Separate in each window" pinned tabs: at first launch the app picks Shared only
  when pinned tabs were restored. To start Shared, `set-default` both `preferences.tabs.shared-pinned-tabs bool true`
  and `pinned.tabs.migrated bool true`.
- Once, after Close Other Tabs from a right-clicked tab that wasn't selected (51 tabs), the next accessibility read of
  the menu bar crashed the verify build: `assertionFailure` in `MainViewController.getActiveTabAndIndex()`
  (`Menus/MainMenuActions.swift`), reached from `validateMenuItem`. Verify builds have `DEBUG`, so assertions stop the
  app; release builds don't. In a VM, macOS then shows "quit unexpectedly" in front, and every action is refused as
  `NOT FRONTMOST` until someone clicks Ignore there.
