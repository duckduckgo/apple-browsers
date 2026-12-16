"""The toolbar's Back and Forward buttons, their history menus and ⌘[ / ⌘] move through the tab's pages, and long-pressing the tab switcher opens a new tab."""
from verify_ios import steps

FLAGS = {"fireMode": True}   # the tab switcher's long-press menu needs it (on by default, remote)

# iPhone: the bottom toolbar. iPad: Back and Forward sit in the address bar's row, the tab switcher in the tab bar.
TOOLBAR = {
    "iphone": dict(back="id=Browser.Toolbar.Button.Back", forward="id=Browser.Toolbar.Button.Forward"),
    "ipad": dict(back="id=Browser.OmniBar.Button.BrowseBack", forward="id=Browser.OmniBar.Button.BrowseForward"),
}


def run(ios):
    ids = TOOLBAR[ios.device]
    steps.fresh_start(ios)
    if ios.device == "iphone":                            # a new-tab page shows Bookmarks and Passwords, not Back
        ios.expect_visible("id=Browser.Toolbar.Button.Bookmarks")
        ios.expect_hidden(ids["back"])
    first, second = ios.token("t16a"), ios.token("t16b")
    steps.open_fixture(ios, first)
    steps.open_fixture(ios, second)
    ios.shot("second-page")

    ios.mark()
    ios.tap(ids["back"])
    ios.expect_url_contains(first)
    ios.expect_web_text("#token", first)
    ios.tap(ids["forward"])
    ios.expect_url_contains(second)

    ios.long_press(ids["back"])                           # the history menu lists the pages behind this one
    ios.shot("back-history-menu")
    ios.tap('contains="verify-ios fixture, 127.0.0.1"')
    ios.expect_url_contains(first)
    ios.wait(ids["forward"], "enabled")                   # the page we jumped from is now ahead
    ios.long_press(ids["forward"])                        # Forward's history menu lists the pages ahead
    ios.shot("forward-history-menu")
    ios.tap('contains="verify-ios fixture, 127.0.0.1"')
    ios.expect_url_contains(second)

    ios.key("cmd+[")                                      # hardware-keyboard Back and Forward
    ios.expect_url_contains(first)
    ios.key("cmd+]")
    ios.expect_url_contains(second)

    steps.expect_tab_count(ios, 1)
    ios.long_press("id=Browser.Toolbar.Button.TabSwitcher")
    ios.expect_visible('label="New Fire Tab"')
    ios.shot("new-tab-menu")
    ios.tap("id=Browser.NewTabMenu.NewTab")
    steps.expect_tab_count(ios, 2)
    ios.expect_no_web_page()                              # the new tab is a blank new-tab page
    suffix = f"_ios_{ios.form_factor}"
    ios.expect_pixel("mt_bk" + suffix)                    # Back, once: the history menu fires no pixel
    ios.expect_pixel("mt_fw" + suffix)
    # iPad's tab-bar tab switcher reports "toolbar" too; only the tab bar's + reports "tabs_bar".
    ios.expect_pixel("m_tab_long_press_menu_displayed" + suffix, params={"source": "toolbar"})
    ios.expect_pixel("m_tab_long_press_menu_new_normal_tab" + suffix, params={"source": "toolbar"})
