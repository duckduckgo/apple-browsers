"""A tab closed with Cmd+W comes back, selected and on the same page, from History → Reopen Last Closed Tab and again from Shift+Cmd+T."""
FLAGS = {}          # recently closed tabs have no feature flag
LIVE = []           # local fixture pages only
AUTOMATION = True   # for navigate() and url()


def run(mac):
    first, second = mac.token("t8a"), mac.token("t8b")
    mac.navigate(mac.fixture_url(first))   # setup: a page, so the window is no longer in its initial state
    mac.expect_url_contains(first)
    mac.key("cmd+t")
    mac.expect_tab_count(2)
    mac.navigate(mac.fixture_url(second))   # setup: the tab to close; an empty New Tab Page isn't kept as recently closed
    mac.expect_url_contains(second)

    mac.key("cmd+w")
    mac.expect_tab_count(1)
    mac.expect_url_contains(first)

    # The menu bar item has no id, and a closed menu holds another item titled "History": the menu bar item is nth=0.
    mac.click("History", nth=0)   # opening the menu sets its items' titles and ids
    mac.click("HistoryMenu.reopenLastClosedTab")   # "Reopen Last Closed Tab"
    mac.expect_tab_count(2)
    mac.expect_url_contains(second)   # the reopened tab is selected and shows the page it had
    mac.eventually("the reopened tab's title shows its token", lambda: mac.find(f"fixture {second}"))
    mac.shot("reopened-from-menu")

    mac.key("cmd+w")
    mac.expect_tab_count(1)
    mac.key("shift+cmd+t")   # the key equivalent: Reopen Last Closed Tab, because the window isn't in its initial state
    mac.expect_tab_count(2)
    mac.expect_url_contains(second)
    mac.shot("reopened-from-key")
