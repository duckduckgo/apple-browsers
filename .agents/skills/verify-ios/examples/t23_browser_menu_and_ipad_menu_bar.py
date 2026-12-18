"""The browser menu saves bookmarks and favorites, changes site mode, and finds page text. iPad Edit and keyboard commands reach the same actions."""
from verify_ios import steps

DEVICES = ["iphone", "ipad"]
LIVE = []
FLAGS = {"legacyFindInPage": True, "legacyFindInPageUIWithSystemFindEngine": False}

MENU_OPEN = "id=Browser.Menu.Settings"
EDIT_BOOKMARK = 'role=button label="Edit Bookmark"'
USER_AGENT = "return navigator.userAgent"


def open_menu(ios, landscape=False):
    button = ("id=Browser.OmniBar.Button.BrowsingMenu" if landscape
              else steps.BROWSING_MENU[ios.device])
    ios.tap(button)
    ios.expect_visible(MENU_OPEN)


def close_menu(ios, landscape=False):
    ios.tap('role=button label="Close"' if landscape else "id=PopoverDismissRegion nth=0")
    ios.expect_hidden(MENU_OPEN)


def fixture_bookmark_count(ios):
    # The tab strip also shows the page title. Read the title belonging to a bookmark row.
    lines = ios.snapshot()["tree"].splitlines()
    return sum("'Bookmarks.Item'" in row and "label='verify-ios fixture'" in title
                for row, title in zip(lines, lines[1:]))


def find_and_close(ios, token, route):
    ios.expect_visible("id=FindInPage.Query")
    ios.expect_focused("FindInPage.Query")
    if ios.get("id=FindInPage.Query"):
        ios.clear("id=FindInPage.Query")
    ios.type("id=FindInPage.Query", token)
    ios.check(f"Find accepts the query through {route}", ios.get("id=FindInPage.Query") == token)
    ios.expect_visible('id=FindInPage.ResultCount label="1 of 1"', timeout=20)
    ios.expect_url_contains(token)
    ios.shot(f"{route}-one-match")
    ios.tap('role=button label="Done"')
    ios.expect_hidden("id=FindInPage.Query")
    ios.expect_keyboard(shown=False)
    ios.expect_web_text("#token", token)


def run(ios):
    steps.fresh_start(ios)
    suffix = f"_ios_{ios.form_factor}"

    ios.note(f"Exercise browser-menu-ntp on {ios.device} by opening and dismissing the blank-tab menu.")
    open_menu(ios)
    ios.expect_visible("id=Browser.Menu.Bookmarks")
    ios.expect_hidden("id=Browser.Menu.AddBookmark", timeout=2)
    ios.shot("new-tab-page-menu")
    close_menu(ios)

    token = ios.token("browser-menu")
    steps.open_fixture(ios, token)
    steps.dismiss_address_bar(ios)
    ios.shot("fixture-before-menu")

    ios.note(f"Exercise browser-menu-bookmark and browser-menu-favorite on {ios.device} through the menu.")
    open_menu(ios)
    ios.shot("web-page-menu")
    ios.mark()
    ios.tap("id=Browser.Menu.AddBookmark")
    ios.expect_hidden(MENU_OPEN)
    ios.expect_pixel("mb_abk" + suffix)
    open_menu(ios)
    ios.expect_visible(EDIT_BOOKMARK)
    ios.expect_hidden("id=Browser.Menu.AddBookmark", timeout=2)
    ios.mark()
    ios.tap("id=Browser.Menu.AddFavorite")
    ios.expect_hidden(MENU_OPEN)
    ios.expect_pixel("mb_af" + suffix)
    open_menu(ios)
    ios.expect_visible("id=Browser.Menu.RemoveFavorite")
    ios.shot("bookmarked-and-favorite")

    ios.tap("id=Browser.Menu.Bookmarks")
    ios.expect_visible("id=Bookmarks.Item")
    ios.eventually("The Bookmarks list contains the page title", lambda: fixture_bookmark_count(ios) == 1)
    ios.shot("bookmarks-screen")
    ios.tap("id=Bookmarks.Done")
    ios.expect_hidden("id=Bookmarks.Done")
    ios.expect_web_text("#token", token)

    ios.note(f"Exercise browser-menu-site-mode on {ios.device} by changing site mode and restoring it.")
    mobile_first = ios.device == "iphone"
    first, second = ("Desktop Site", "Mobile Site") if mobile_first else ("Mobile Site", "Desktop Site")
    original = ios.eval(USER_AGENT)
    ios.check("The page starts with its default user agent", bool(original) and ("Macintosh" in original) != mobile_first)

    def mode_changed():
        current = ios.eval(USER_AGENT)
        return bool(current) and ("Macintosh" in current) == mobile_first

    open_menu(ios)
    ios.tap(f'role=button label="{first}"')
    ios.eventually("The page gets the other user agent", mode_changed, timeout=20)
    ios.expect_web_text("#token", token)
    open_menu(ios)
    ios.expect_visible(f'role=button label="{second}"')
    ios.shot("site-mode-flipped")
    ios.tap(f'role=button label="{second}"')
    ios.eventually("The page gets its default user agent back", lambda: ios.eval(USER_AGENT) == original, timeout=20)
    ios.expect_web_text("#token", token)

    ios.note(f"Exercise browser-menu-find on {ios.device} by finding the page's unique token.")
    open_menu(ios)
    ios.scroll_to('role=button label="Find in Page"')
    ios.tap('role=button label="Find in Page"')
    find_and_close(ios, token, "browser-menu")

    ios.note(f"Exercise browser-menu-open on {ios.device} in landscape.")
    ios.rotate("landscapeLeft")
    open_menu(ios, landscape=True)
    ios.expect_visible(EDIT_BOOKMARK)
    ios.expect_visible("id=Browser.Menu.RemoveFavorite")
    ios.shot("landscape-menu")
    close_menu(ios, landscape=True)
    ios.expect_web_text("#token", token)
    ios.rotate("portrait")

    if ios.device != "ipad":
        return

    ios.note("Exercise ipad-menu-bar on ipad with the Find in Page command's Cmd-F shortcut.")
    ios.key("cmd+f")
    find_and_close(ios, token, "ipad-command-f")

    runtime_major = int(ios.launched["runtime"].split(".iOS-")[1].split("-")[0])
    if runtime_major >= 26:
        ios.note("Exercise ipad-menu-bar on ipad by selecting Edit then Find in Page in the system menu bar.")
        ios.tap('app=springboard role=statictext label="DuckDuckGo"')
        ios.tap('app=springboard role=button label="Edit"')
        ios.expect_visible('app=springboard role=button label="Find in Page"')
        ios.shot("ipad-edit-menu")
        ios.tap('app=springboard role=button label="Find in Page"')
        find_and_close(ios, token, "ipad-edit-menu")
    else:
        ios.unverified("iPad Edit menu", "The system menu bar requires iPadOS 26 or later.")

    ios.note("Exercise browser-menu-keys on ipad by bookmarking and favoriting another page from the keyboard.")
    other = ios.token("browser-menu-keys")
    steps.open_fixture(ios, other)
    ios.key("cmd+d")
    ios.key("ctrl+cmd+d")
    ios.key("shift+cmd+k")
    ios.expect_visible("id=Bookmarks.Done")
    ios.eventually("The keyboard-saved page appears in Bookmarks", lambda: fixture_bookmark_count(ios) == 2)
    ios.shot("bookmarks-from-keyboard")
    ios.key("shift+cmd+k")
    ios.expect_hidden("id=Bookmarks.Done")
    ios.expect_web_text("#token", other)
    open_menu(ios)
    ios.expect_visible(EDIT_BOOKMARK)
    ios.expect_visible("id=Browser.Menu.RemoveFavorite")
    ios.shot("bookmarked-from-keyboard")
    close_menu(ios)
