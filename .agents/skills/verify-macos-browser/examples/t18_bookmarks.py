"""Bookmarks: Cmd+D bookmarks the page (the star turns Bookmarked), the first bookmark's "Show Bookmarks Bar?" prompt shows the bar with it, the Bookmarks menu lists it, Manage Bookmarks opens the manager with it, and Delete in the manager's context menu removes it everywhere."""
FLAGS = {}          # adding, the bar, the menu and the manager have no feature flag
LIVE = []           # local fixture pages only
AUTOMATION = True   # for navigate() and url()


def run(mac):
    token = mac.token("t18")
    title = f"fixture {token}"   # the fixture page's title, and so the bookmark's name
    mac.navigate(mac.fixture_url(token))   # setup: a page to bookmark
    mac.expect_url_contains(token)
    mac.eventually("the tab shows the page's title", lambda: mac.find(title))

    # bookmarks-add: Bookmarks → Bookmark This Page… by its key equivalent
    mac.key("cmd+d")
    mac.eventually("the star reads Bookmarked",
                   lambda: any('value="Bookmarked"' in l for l in mac.find("AddressBarButtonsViewController.bookmarkButton")))
    mac.eventually("the popover names the bookmark after the page",
                   lambda: any(token in l for l in mac.find("bookmark.add.name.textfield")))
    mac.shot("added-popover")
    mac.press("BookmarkDialogButtonsView.defaultButton")   # Done

    # bookmarks-bar-prompt: a wiped container's first bookmark offers the bar
    mac.eventually("Show Bookmarks Bar? asks", lambda: mac.find("BookmarksBarPopover.show"), timeout=10)
    mac.press("BookmarksBarPopover.show")
    mac.eventually("the bar shows the bookmark",
                   lambda: any(f'AXStaticText value="{title}"' in l for l in mac.find(title)))
    mac.shot("bar-shown")

    # bookmarks-menu: the Bookmarks menu lists it; its items only exist while it is open
    mac.press("MainMenu.bookmarks")
    mac.eventually("the Bookmarks menu lists the bookmark",
                   lambda: any(token in l and "@0,900" not in l for l in mac.find("openBookmark:")))
    mac.shot("bookmarks-menu")

    # bookmarks-manager: Manage Bookmarks opens duck://bookmarks in a new tab
    mac.press("MainMenu.manageBookmarksMenuItem")
    mac.expect_tab_count(2)
    mac.expect_url_contains("duck://bookmarks")
    mac.eventually("the manager lists the bookmark", lambda: mac.find("BookmarkTableCellView.favIconImageView"))
    mac.shot("manager")

    # bookmarks-delete: right-click the manager's row → Delete
    # The title also matches the bar's item, the tab and menu items: the manager's row is the widest text (824 pt).
    matches = mac.find(title)
    row = max((i for i, l in enumerate(matches) if l.lstrip().startswith("AXStaticText")),
              key=lambda i: int(matches[i].rsplit(" ", 1)[1].split("x")[0]))
    texts = sum(l.lstrip().startswith("AXStaticText") for l in matches)   # the bar's, the row's and the first tab's title
    mac.click(title, nth=row, button="right")
    mac.press("ContextualMenu.deleteBookmark")
    mac.eventually("the bookmark is gone from the bar and the manager (only the tab's title is left)",
                   lambda: sum(l.lstrip().startswith("AXStaticText") for l in mac.find(title)) == texts - 2)
    mac.check("the Bookmarks menu no longer holds it", not any("openBookmark:" in l for l in mac.find(title)))
    mac.shot("deleted")
