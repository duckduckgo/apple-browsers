"""Bookmarks: Cmd+D bookmarks the page (the star turns Bookmarked), the first bookmark's "Show Bookmarks Bar?" prompt shows the bar with it, the Bookmarks menu lists it and opens it (m_mac_navigation_bookmark_source-menu), Manage Bookmarks opens the manager with it, and Delete in the manager's context menu removes it everywhere."""
# VM only: it needs a profile with no bookmarks that has never seen the bar prompt, which every VM run starts from.
FLAGS = {"newSyncEntryPoints": False}   # its Sync nudge shares the popover and the promo queue with the bar prompt;
                                        # adding, the bar, the menu and the manager have no feature flag
LIVE = []           # local fixture pages only
AUTOMATION = True   # for navigate() and url()


def visible(line):
    """An element `find` lists with a frame of positive size: a closed menu's items are listed at 0x0."""
    w, h = line.rsplit(" ", 1)[1].split("x")
    return int(w) > 0 and int(h) > 0


def box(line):
    """(x, y, w, h) of an element `find` lists."""
    xy, wh = line.rsplit(" ", 2)[1:]
    x, y = xy.lstrip("@").split(",")
    w, h = wh.split("x")
    return int(x), int(y), int(w), int(h)


def on_bar(mac, title):
    """The bookmark's title inside the bookmarks bar's frame (the tab's title matches too, outside it)."""
    bars = [box(l) for l in mac.find("BookmarksBarViewController.bookmarksBarCollectionView") if visible(l)]
    items = [box(l) for l in mac.find(title) if f'AXStaticText value="{title}"' in l and visible(l)]
    return any(bx <= x < bx + bw and by <= y < by + bh for bx, by, bw, bh in bars for x, y, _, _ in items)


def in_manager(mac, title):
    """The bookmark's title on a manager row: its text level with a row's favicon (a hovered row's value adds the URL)."""
    icons = [box(l) for l in mac.find("BookmarkTableCellView.favIconImageView") if visible(l)]
    texts = [box(l) for l in mac.find(title)
             if l.lstrip().startswith("AXStaticText") and f'value="{title}' in l and visible(l)]
    return any(tx >= ix + iw and ty < iy + ih and iy < ty + th for ix, iy, iw, ih in icons for tx, ty, _, th in texts)


def run(mac):
    # the bar prompt retires itself if the bar already shows: stop before adding anything to such a profile
    mac.check("the profile starts with the bookmarks bar hidden",
              not any(visible(l) for l in mac.find("BookmarksBarViewController.bookmarksBarCollectionView")))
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
                   lambda: any(f'value="{title}"' in l for l in mac.find("bookmark.add.name.textfield")))
    mac.shot("added-popover")
    mac.press("BookmarkDialogButtonsView.defaultButton")   # Done

    # bookmarks-bar-prompt: a wiped container's first bookmark offers the bar
    mac.eventually("Show Bookmarks Bar? asks (a profile asks once, ever)",
                   lambda: mac.find("BookmarksBarPopover.show"), timeout=10)
    mac.press("BookmarksBarPopover.show")
    mac.eventually("the prompt closed", lambda: not mac.find("BookmarksBarPopover.show"))
    # the prompt reveals the bar to anchor itself: a new tab shows it only if Show saved the setting
    mac.key("cmd+t")
    mac.expect_tab_count(2)
    mac.eventually("a new tab still shows the bar with the bookmark", lambda: on_bar(mac, title))
    mac.shot("bar-shown")
    mac.key("cmd+w")
    mac.expect_tab_count(1)

    # bookmarks-menu: the Bookmarks menu lists it; its items only exist while it is open
    mac.press("MainMenu.bookmarks")
    mac.eventually("the Bookmarks menu lists the bookmark",
                   lambda: any(token in l and visible(l) for l in mac.find("openBookmark:")))
    mac.shot("bookmarks-menu")
    # opening it from the menu is the one step here that fires a pixel (adding, the bar and delete fire none)
    items = mac.find("openBookmark:")
    mac.mark()
    mac.press("openBookmark:", nth=next(i for i, l in enumerate(items) if token in l))
    mac.expect_pixel("m_mac_navigation_bookmark_source-menu")
    mac.expect_url_contains(token)

    # bookmarks-manager: Manage Bookmarks opens duck://bookmarks in a new tab
    mac.press("MainMenu.manageBookmarksMenuItem")
    mac.expect_tab_count(2)
    mac.expect_url_contains("duck://bookmarks")
    mac.eventually("the manager lists the bookmark", lambda: in_manager(mac, title))
    mac.shot("manager")

    # bookmarks-delete: right-click the manager's row → Delete
    # The title also matches the bar's item and the tab, and a hovered row's value adds the URL: aim at the row's
    # favicon instead, unique while the manager holds one bookmark.
    mac.click("BookmarkTableCellView.favIconImageView", button="right")
    mac.press("ContextualMenu.deleteBookmark")
    mac.eventually("the manager no longer lists it", lambda: not in_manager(mac, title))
    mac.check("the bar no longer shows it", not on_bar(mac, title))
    mac.eventually("the manager shows its empty state",
                   lambda: any(visible(l) for l in mac.find("BookmarksEmptyStateContent.emptyStateTitle")))
    mac.shot("deleted")
    # the menu is rebuilt when it opens: reopen it, and read a known item to be sure it is open
    mac.press("MainMenu.bookmarks")
    mac.eventually("the Bookmarks menu is open", lambda: any(visible(l) for l in mac.find("MainMenu.manageBookmarksMenuItem")))
    mac.check("the reopened Bookmarks menu no longer lists it",
              not any(token in l and visible(l) for l in mac.find("openBookmark:")))
    mac.key("escape")
