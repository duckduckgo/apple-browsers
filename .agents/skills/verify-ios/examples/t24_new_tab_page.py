"""A page saved as a favorite from the browsing menu opens from its tile on the New Tab Page."""
from verify_ios import steps


def run(ios):
    steps.fresh_start(ios)
    ios.note(f"On {ios.device}, check ntp-open and ntp-design on the first blank tab.")
    steps.expect_tab_count(ios, 1)
    ios.expect_no_web_page()
    customize = 'role=button label="Customize Your Start"'
    if ios.device == "iphone":
        ios.expect_visible(customize)
    else:
        ios.expect_hidden(customize)
        ios.expect_visible("id=Browser.TabsBar.Tab.Current")
    tile = 'role=button label="verify-ios fixture. Favorite"'
    ios.expect_hidden(tile)
    ios.shot("initial-page")

    token = ios.token("favorite")
    steps.open_fixture(ios, token)
    ios.expect_web_text("#stored", "empty")
    ios.tap(steps.BROWSING_MENU[ios.device])
    ios.expect_visible("id=Browser.Menu.AddFavorite")
    ios.shot("add-favorite")
    ios.tap("id=Browser.Menu.AddFavorite")
    ios.expect_hidden("id=Browser.Menu.AddFavorite")

    entry = "Tab Switcher > New Tab" if ios.device == "iphone" else "tab strip +"
    ios.note(f"On {ios.device}, exercise ntp-favorites via {entry} and the saved favorite tile.")
    if ios.device == "ipad":
        ios.tap('role=button label="Add 24"')
    else:
        steps.new_tab(ios)
    steps.dismiss_address_bar(ios)
    steps.expect_tab_count(ios, 2)
    ios.expect_no_web_page()
    ios.expect_visible(tile)
    ios.shot("favorite-tile")
    ios.tap(tile)
    ios.expect_url_contains(token)
    ios.expect_web_text("#token", token)
    # The original tab still reads "empty". A new load sees the first visit's storage.
    ios.expect_web_text("#stored", "present")
    steps.expect_tab_count(ios, 2)
    ios.shot("favorite-opened")
