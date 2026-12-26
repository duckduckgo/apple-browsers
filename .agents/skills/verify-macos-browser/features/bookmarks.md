# Bookmarks

The user bookmarks the current page (Cmd+D, the star in the address bar, the Bookmarks menu, More options, a tab's
context menu) and edits it in the popover that opens: name, folder, Add to Favorites, Delete. They keep bookmarks in
folders, open them from the bookmarks bar, the Bookmarks menu, the bookmarks panel and the New Tab Page's Favorites,
and manage them in the bookmark manager (`duck://bookmarks`): add, edit, move, sort, search and delete. The first
bookmark offers to show the bookmarks bar. Bookmark All Tabs saves the window's tabs into a new folder.

## Sub-features

- `bookmarks-add`: bookmark the current page; the star turns Bookmarked and the popover (Bookmark Added) opens.
- `bookmarks-edit-popover`: the popover's name, Location (folder), new folder, Add to Favorites, Delete and Done.
- `bookmarks-add-dialog`: the Add Bookmark dialog (name, URL, location, favorite), from a tab's context menu and the
  manager's or panel's New Bookmark.
- `bookmarks-favorites`: Favorite This Page, Add/Remove from Favorites, the Favorites submenus and the New Tab Page's
  Favorites.
- `bookmarks-bar`: the bar under the address bar: its items and folders, Show Bookmarks Bar (Always, Only on New Tab,
  Never), left or center alignment, its context menus.
- `bookmarks-bar-prompt`: "Show Bookmarks Bar?" after the first bookmark (or an import): Show or Hide.
- `bookmarks-menu`: the Bookmarks menu bar menu: its actions and the bookmark tree, with lazy folder submenus.
- `bookmarks-panel`: the bookmarks panel popover from the pinned Bookmarks toolbar button or More options.
- `bookmarks-manager`: the bookmark manager tab: sidebar, list, New Bookmark, New Folder, Delete, Sort, search and row
  context menus.
- `bookmarks-folders`: add, edit, move and delete folders.
- `bookmarks-delete`: delete a bookmark from the popover, a tab's context menu, the manager, the panel or the bar.
- `bookmarks-all-tabs`: Bookmark All Tabs… saves the open tabs into a new folder.
- `bookmarks-import-export`: Import Bookmarks and Export Bookmarks… (HTML file).

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/DuckDuckGo/`) and were read in a verify build. Menu items get
their action's selector as AX id unless the source sets one. No feature flag gates any of this, except "Sort by Name
Permanently" (`bookmarksReorderByName`, on by default).

- `bookmarks-add`:
  - Bookmarks → "Bookmark This Page…" (`MainMenu.addBookmark`, Cmd+D; `Menus/MainMenu.swift`).
  - The star in the address bar (`AddressBarButtonsViewController.bookmarkButton`; title "Edit bookmark", value
    "Bookmarked" once the page is bookmarked). It shows only while the pointer is over the navigation bar or the page
    is already bookmarked, and never while the address bar is focused (`NavigationBar/View/AddressBarButtonsViewController.swift`).
  - More options (`NavigationBarViewController.optionsButton`) → Bookmarks (`MoreOptionsMenu.openBookmarks`) →
    "Bookmark This Page…" (`MoreOptionsMenu.bookmarkPage`).
  - A page's context menu → "Bookmark Page" (`ContextMenuManager.bookmarkPageMenuItem`): the current page.
  - A link's context menu → "Add Link to Bookmarks": the link's destination, not the page.
  - History (`duck://history`): a row's or a selection's "Add to Bookmarks" (`HistoryView.addBookmark`): every
    selected URL.
  - Cmd+D, the menu item and More options create the bookmark at once (in the last folder used) and open the
    popover; the star of an unbookmarked page does the same.
- `bookmarks-edit-popover`: the star of a bookmarked page, or Cmd+D, Bookmark This Page… or the page's Bookmark Page
  on a bookmarked page (not a link's Add Link to Bookmarks, which ignores a duplicate, nor History, which hides its
  add for a bookmarked URL). Ids:
  `bookmark.add.name.textfield`, `bookmark.add.folder.dropdown` (an `AXPopUpButton`, value the folder name; its items
  are `_popUpItemAction:` titled by folder), `bookmark.add.new.folder.button`, `bookmark.add.add.to.favorites.button`
  (checkbox, value 0/1), `BookmarkDialogButtonsView.otherButton` ("Delete"), `BookmarkDialogButtonsView.defaultButton`
  ("Done"). A "Sync Bookmarks Across Devices" row sits under them only while Sync is inactive and both
  `newSyncEntryPoints` and `syncFeatureLevel3` are on: pin both flags to assert it.
- `bookmarks-add-dialog`: right-click a tab → "Bookmark This Page…" (`bookmarkThisPageAction:`; "Delete Bookmark",
  `removeFromBookmarksAction:`, once bookmarked) with horizontal tabs. With vertical tabs (`verticalTabs`, View → Show
  Tabs Vertically) the sidebar's tab menu items are block-based: match them by title, not those selectors, and Bookmark
  All Tabs there needs a right-click on an unpinned tab; the manager's "New Bookmark"
  (`BookmarkManagementDetailViewController.newBookmarkButton`); the panel's new-bookmark button. Ids: the popover's,
  plus `bookmark.add.url.textfield`; buttons "Cancel" and "Add Bookmark".
- `bookmarks-favorites`: Bookmarks → Favorites → "Favorite This Page…" (`MainMenu.favoriteThisPage`, no shortcut);
  More options → Bookmarks → Favorites; the popover's checkbox; History's row menu "Add to Favorites"; the New Tab
  Page's Recent Activity add/remove favorite (which keeps the bookmark); the manager's and panel's row menu "Add to
  Favorites" / "Remove from Favorites" (`ContextualMenu.addBookmarkToFavoritesMenuItem`, then
  `ContextualMenu.removeBookmarkFromFavoritesMenuItem` once it's a favorite). Favorites list in both Favorites submenus
  (`openBookmark:`; the first nine have Opt+Cmd+1…9), the New Tab Page's "Add Favorite" tile, and as tiles (`AXLink` titled by name) on the New Tab Page, hidden by Settings →
  Appearance "Favorites" (`Preferences.AppearanceView.showFavoritesToggle`).
- `bookmarks-bar`: `BookmarksBarViewController.bookmarksBarCollectionView` (an `AXList`); each item is an `AXGroup`
  with an image ("Bookmark 16" or a folder) and an `AXStaticText` with its name. Show/hide: Bookmarks → Bookmarks Bar
  submenu (`toggleBookmarksBarFromMenu:`, no id) and View → Bookmarks Bar submenu (`MainMenu.toggleBookmarksBar`, same
  selector: press the id for View's, since the selector also matches the Bookmarks menu's copy; Shift+Cmd+B toggles; its items
  `performBlockAction:` "Always Show", "Only Show on New Tab", "Never Show", "Align Bookmarks to Left", "Align
  Bookmarks to Center"); Settings → Appearance → Bookmarks Bar (`Preferences.AppearanceView.showBookmarksBarPreferenceToggle`,
  `Preferences.AppearanceView.showBookmarksBarPopUp`). Right-click an item: open, edit, favorite, copy, delete, move
  to end; right-click the empty bar: the Bookmarks Bar submenu, Sort by Name Permanently, Add Folder…, Manage
  Bookmarks (`BookmarksBar/View/BookmarksBarMenuFactory.swift`). Clicking a folder opens a menu popover.
- `bookmarks-bar-prompt`: shows while the bar is hidden and `bookmarks.bar.prompt.shown` isn't set
  (`BookmarksBar/View/Prompt/`), after the address bar's bookmark popover closes (Cmd+D, the star, Bookmark This
  Page…) or after the import dialog closes having imported at least one bookmark: the Add Bookmark dialog and the
  manager's New Bookmark save without it. A profile whose bar already shows retires the prompt for good: run on a reset profile (every VM run is). `BookmarksBarPopover.show` ("Show"), `BookmarksBarPopover.hide` ("Hide").
- `bookmarks-menu`: the menu bar item `MainMenu.bookmarks`: "Bookmark This Page…", "Bookmark All Tabs…"
  (`bookmarkAllOpenTabs:`, Shift+Cmd+D), "Manage Bookmarks" (`MainMenu.manageBookmarksMenuItem`, Opt+Cmd+B), Bookmarks
  Bar, "Import Bookmarks" (`openImportBookmarksWindow:`), "Export Bookmarks…" (`openExportBookmarks:`), Favorites,
  then the bookmarks: each `openBookmark:` titled by name, folders as submenus with "Open in New Tabs" (`openAllInTabs:`, only when the folder holds two or more bookmarks
  directly).
- `bookmarks-panel`: View → "Show Bookmarks Shortcut" (`toggleBookmarksShortcut:`, Shift+Cmd+K) pins
  `NavigationBarViewController.bookmarkListButton` ("Bookmarks"); press it, or More options → Bookmarks → "Open
  Bookmarks Panel" (`openBookmarks:`). Ids: `BookmarkListViewController.newFolderButton`, `.sortBookmarksButton`,
  `.searchBookmarksButton`, `.searchBar`, a "Manage" button, rows with `BookmarkOutlineCellView.favIconImageView`.
- `bookmarks-manager`: Manage Bookmarks (menu, Opt+Cmd+B, More options, the panel's Manage, the bar's context menu)
  opens `duck://bookmarks` in a new tab, or selects the manager's tab if one is open (it's a single tab): close it
  before asserting a new tab. The switcher at the top of the Settings sidebar also offers Bookmarks: it replaces
  Settings in the same tab (tab count unchanged). The sidebar's Bookmarks root has a context menu (Add Folder…, open
  all in tabs or a window) only while `bookmarksReorderByName` is on; otherwise right-clicking it shows nothing. Ids: `BookmarkManagementDetailViewController.newBookmarkButton`,
  `.newFolderButton`, `.deleteItemsButton`, `.sortItemsButton`, `.searchBar`; rows are `AXStaticText` 824 pt wide
  (`BookmarkTableCellView.favIconImageView`; on hover `BookmarkTableCellView.menuButton`, otherwise
  `BookmarkTableCellView.accessoryImageView` with value "Favorited"/"Unfavorited"). Right-click a bookmark row:
  `openBookmarkInNewTab:`, `openBookmarkInNewWindow:`, `openBookmarkInNewFireWindow:`,
  `ContextualMenu.addBookmarkToFavoritesMenuItem`, `editBookmark:`, `copyBookmark:`, `ContextualMenu.deleteBookmark`,
  `moveToEnd:`, `newFolder:`. The sidebar lists Bookmarks and its folders by title (no ids).
- `bookmarks-folders`: the manager's New Folder, the panel's new-folder button, a context menu's "Add Folder…"
  (`newFolder:`), the popover's and dialogs' new-folder button. The Add Folder dialog: `bookmark.add.name.textfield`,
  `bookmark.folder.folder.dropdown`, "Cancel", "Add Folder" ("Save" when editing). A folder row's menu:
  `openInNewTabs:`, `openAllInNewWindow:`, `editFolder:`, `deleteFolder:`, `reorderByName:`, `moveToEnd:`, `newFolder:`.
- `bookmarks-delete`: the popover's Delete; a tab's "Delete Bookmark"; `ContextualMenu.deleteBookmark`; the manager's
  Delete button on a selection; an item's Delete on the bar; a New Tab Page favorite tile's "Delete Bookmark"
  (`HomePage.Views.deleteBookmark`), next to "Remove Favorite" (`HomePage.Views.removeFavorite`), which keeps the bookmark.
- `bookmarks-all-tabs`: Bookmarks → "Bookmark All Tabs…", More options → Bookmarks, a tab's context menu
  (`bookmarkAllOpenTabsAction:`). The dialog: a folder name field (no id; default "<yyyy-MM-dd> - Tabs (<n>)"),
  `bookmark.add.folder.dropdown`, "Cancel", "Save Bookmarks". Disabled until two tabs can be bookmarked (web pages; the
  New Tab Page doesn't count): open two pages first.
- `bookmarks-import-export`: Bookmarks → Import Bookmarks, File → Import Bookmarks and Passwords…, File → Export →
  Bookmarks…, Bookmarks → Export Bookmarks…, More options → Bookmarks.

## Driving it

Preconditions:

- `FLAGS = {"newSyncEntryPoints": False}`: that flag adds the Sync nudge to the popover, through the same promo queue
  as the bar prompt. Pin `bookmarksReorderByName` too if you drive Sort by Name Permanently or the manager's Bookmarks
  root menu.
- `AUTOMATION = True` and a fixture page (`LIVE = []`): bookmark a loaded web page; the bookmark is named after the
  page title (`fixture <token>`). History, Settings, the bookmark manager, the New Tab Page and error pages can't be
  bookmarked: Bookmark This Page… and Cmd+D are disabled there.
- A VM run starts with no bookmarks, the bar hidden and the bar prompt not yet shown. On this Mac the Debug app keeps
  the engineer's bookmarks: never assume an empty list, and give every bookmark a fresh `token()`. `t18_bookmarks`
  runs only in a VM: it needs the bar prompt, which a profile shows once, and a manager holding one bookmark.
- To skip the bar prompt, `DEFAULTS = {"bookmarks.bar.prompt.shown": True}`.

Per sub-feature (driven by hand in vm-1 with `verify.sh` unless the worked proof is named):

- `bookmarks-add`: `key("cmd+d")`. Proof: `find("AddressBarButtonsViewController.bookmarkButton")` reads
  `value="Bookmarked"` and `bookmark.add.name.textfield` holds the page title. Proved by `examples/t18_bookmarks.py`.
  Also driven: Bookmarks → Bookmark This Page… (press), More options → Bookmarks → Bookmark This Page… (press). The star
  of an unbookmarked page: driven in vm-2 (macOS 27.3) with `verify.sh`'s `ax hover
  NavigationBarViewController.optionsButton`, which reveals it; pressing it then bookmarks the page (value
  "Bookmarked"). Not in a proof: the Python harness has no `hover()`. The page and link
  context menus and History's Add to Bookmarks: not driven. The star and the page's context menu are covered by
  `macOS/UITests/Bookmarks/BookmarksAndFavoritesTests.swift` (`test_bookmarks_canBeAddedTo_*`). History's Add to
  Bookmarks is unit-tested up to the bookmark handler for one and several rows
  (`HistoryViewActionsHandlerTests.testThatAddBookmarksFor*`), but nothing checks the entries reach the manager. A
  link's Add Link to Bookmarks has no test (check the saved URL is the link's).
- `bookmarks-edit-popover`: press the star of a bookmarked page; press `bookmark.add.folder.dropdown`, then
  `press("_popUpItemAction:", nth=)` on the folder (find lists Bookmarks, a separator, then folders); Done. Proof: the
  dropdown's value is the folder, and the bar's top level no longer shows the bookmark. Driven.
- `bookmarks-add-dialog`: tab right-click → `bookmarkThisPageAction:` opens the dialog with name and URL filled; "Add
  Bookmark" adds it to the bar. Driven. The manager's New Bookmark: not driven (needs typing a URL; same dialog).
- `bookmarks-favorites`: Bookmarks → press `Favorites` (nth= while the View menu's copy is closed) →
  `MainMenu.favoriteThisPage` opens the popover with the checkbox at 1; the manager row's Add to Favorites; the
  bookmark then shows in the Favorites submenu (`openBookmark:`) and as a New Tab Page tile; pressing the Favorites
  submenu's item opens it in the current tab. Driven. The New Tab Page tile menu: not driven. Remove Favorite is covered
  by `test_favorites_canBeRemovedFromNewTabViaContextClick`, which only checks the tile goes; neither it nor any test
  checks that Remove Favorite keeps the bookmark in the manager, or that Delete Bookmark removes it from the manager.
- `bookmarks-bar`: driven: Bookmarks → Bookmarks Bar → "Align Bookmarks to Left" (`press("Align Bookmarks to Left",
  nth=1)`), Shift+Cmd+B hides and shows the bar (`find` of the collection view empty, then back). Not driven: clicking
  or right-clicking a bar item or folder, and the empty bar's menu: the harness refuses them (Gotchas). Settings →
  Appearance → Bookmarks Bar: not driven: the section is below the fold of the default window and the harness can't
  scroll. Visibility modes are covered by `macOS/UITests/Bookmarks/BookmarksBarTests.swift`.
- `bookmarks-bar-prompt`: after the first bookmark's popover closes, `eventually` find `BookmarksBarPopover.show`,
  press it; the bar shows the bookmark's name. Proved by `examples/t18_bookmarks.py`. Hide: covered by
  `macOS/UITests/Bookmarks/BookmarksBarVisibilityTests.swift`.
- `bookmarks-menu`: `press("MainMenu.bookmarks")`, then `find("openBookmark:")` for a line with the name and a real
  frame (a closed menu's items read `@0,900 0x0`). Proved by `examples/t18_bookmarks.py`.
- `bookmarks-panel`: Shift+Cmd+K pins the button; pressing it opens the panel (`BookmarkListViewController.*` found);
  the panel's new-folder button adds a folder after typing its name and pressing "Add Folder". Driven. Search and sort:
  not driven (covered by `BookmarkSearchTests`, `BookmarkSortTests`).
- `bookmarks-manager`: `press("MainMenu.manageBookmarksMenuItem")` opens a new tab at `duck://bookmarks` listing the
  bookmark: its title's `AXStaticText` level with a row's `BookmarkTableCellView.favIconImageView`. Proved by
  `examples/t18_bookmarks.py`. Row context menus driven by `click(name, nth=, button="right")` on the row's text (the
  widest match).
- `bookmarks-folders`: driven: add from the panel, Edit… from the manager's folder row (`editFolder:`, Save/Cancel),
  move a bookmark into it from the popover. Delete folder: not driven.
- `bookmarks-delete`: driven: the popover's Delete (the star returns to hover-only, the menu loses the item), a tab's
  `removeFromBookmarksAction:`, and the manager row's `ContextualMenu.deleteBookmark` (proved by
  `examples/t18_bookmarks.py`: the bar item and the row disappear, the menu no longer lists it).
- `bookmarks-all-tabs`: Bookmarks → `bookmarkAllOpenTabs:`, "Save Bookmarks": a folder "<date> - Tabs (2)" appears on
  the bar. Driven. The name is counted before saving, so it doesn't prove both pages were saved: open two distinct
  fixture pages and check both entries in the folder in the manager.
- `bookmarks-import-export`: not driven. HTML-file import and export go through a file open or save panel. Export
  Bookmarks… is disabled while there are no bookmarks (a wiped VM): add one first. Import
  from a browser starts without a panel when one supported browser profile is readable and bookmarks are selected; the
  wiped VM has no such profile. Covered elsewhere by data import tests.
- Drag and drop (reorder on the bar, in the manager or panel; a link onto the bar; onto the panel button): not driven:
  the bar's items can't be targeted (Gotchas), and `drag` needs AX-targetable ends.
- Sync of bookmarks: blocked: needs a second device and a sync account.
- Pixels, the second read. Adding, editing, moving and deleting a bookmark, the bar prompt and the bar itself fire
  none (none in `Bookmarks/` or `BookmarksBar/`). Opening a bookmark fires `m_mac_navigation_bookmark_<source>`, or
  `m_mac_navigation_favorite_<source>` for a favorite: `source-menu` (the Bookmarks and Favorites menus),
  `source-list-interface` (the panel and the manager) and `source-new-tab` (a New Tab Page tile); a bar item fires
  none. The pinned Bookmarks button fires `m_mac_toolbar_shortcut_bookmarks_daily`; More options → Bookmarks' panel
  and manager items fire `m_mac_browser_menu_bookmarks_daily` (PixelKit adds `m_mac_` to names without it). Sort and
  search in the panel and the manager fire `m_mac_sort_bookmarks_button_clicked`,
  `m_mac_sort_bookmarks_button_dismissed`, `m_mac_sort_bookmarks_by_name`, `m_mac_search_bookmarks_executed_d` (once a
  day) and `m_mac_search_result_clicked`, each with `origin=panel` or `origin=manager`. Bookmark All Tabs fires
  `m_mac_bookmarks_save-all-open-tabs_count` (and `_daily` once a day). A bookmark picked from the address bar's
  suggestions fires `m_mac_autocomplete_click_bookmark`. `t18` checks `m_mac_navigation_bookmark_source-menu`.

## Gotchas

- The bar's items and folders aren't hit-testable: `click` refuses them as "COVERED: nothing is over its center", and
  `press` on their text fails (-25206, unsupported). Read the bar through `find`, act on bookmarks through the menu,
  the manager or the panel. The XCUITests click them by coordinate for the same reason.
- A tab's hover preview (the page title, URL and thumbnail) stays over the bar's left items after a click or
  right-click on a tab, covering them; move the pointer away (click elsewhere) first.
- The star isn't in the AX tree while hidden: on an unbookmarked page `find` returns nothing for
  `AddressBarButtonsViewController.bookmarkButton`. Seen once: after opening a bookmark from the Favorites menu in the
  manager's tab, neither the star of the (bookmarked) page nor the pinned Bookmarks button showed until a reload.
- The first bookmark in a wiped container opens "Show Bookmarks Bar?" after its popover closes. Press Show or Hide, or
  set `DEFAULTS = {"bookmarks.bar.prompt.shown": True}`, before the next step: the prompt is a popover over the bar.
- Bookmarks Bar's items exist twice (Bookmarks menu and View menu) with the same `performBlockAction:` id and titles,
  and "Favorites" matches several items: pass `nth=` after reading `find`, and open the submenu with `press`.
- `find(title)` matches the bar item, the manager row, the tab's title, the History menu and `openBookmark:` items:
  filter by role and frame.
- Settings → Appearance's Bookmarks Bar section is off the default window (`OFF WINDOW`): the harness can't scroll.
- VM (macOS 27.3): a system prompt '"com.apple.sshd-session" is requesting to bypass the system private window
  picker…' appeared over the screen's center after a `shot`, although `ax grants` reported both grants. Its window
  took keyboard focus after a popover closed (Cmd+T and Escape went to it; a Return would press Allow), and it covers
  any element under it. A click in the app gives the app focus back. Don't answer it from a proof; the VM's owner
  must. It was gone by the run of `examples/t18_bookmarks.py`.
- With no bookmarks left, the bar shows an "Import Bookmarks" item instead of disappearing, and the manager shows
  "No bookmarks yet": check the bookmark's own name, not that the bar is empty. Items are centered by default.
