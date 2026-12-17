"""Tap the address bar to open a URL, then cancel a draft without leaving the page. Command-L also focuses it on iPad."""
from verify_ios import steps


def run(ios):
    steps.fresh_start(ios)
    ios.note(f"On {ios.device}, exercise address-bar-focus and address-bar-navigate from the new-tab page.")
    token = ios.token("address-bar")
    ios.shot("new-tab")
    ios.tap("id=searchEntry")
    ios.expect_focused("searchEntry")
    ios.expect_keyboard(shown=True)
    ios.shot("new-tab-focused")
    ios.type("id=searchEntry", ios.fixture_url(token), submit=True)
    ios.expect_url_contains(token)
    ios.expect_web_text("#token", token)
    ios.expect_not_focused("searchEntry")
    ios.expect_keyboard(shown=False)
    ios.shot("url-loaded")

    ios.note(f"On {ios.device}, exercise address-bar-focus and address-bar-edit by tapping the bar and cancelling.")
    ios.tap("id=searchEntry")
    ios.expect_focused("searchEntry")
    ios.expect_keyboard(shown=True)
    draft = "cancel this draft"
    ios.type("id=searchEntry", draft)
    ios.eventually("the address bar shows the draft", lambda: draft in (ios.get("id=searchEntry") or ""))
    ios.shot("draft")
    ios.tap(steps.ids(ios)["dismiss"])
    ios.expect_not_focused("searchEntry")
    ios.expect_keyboard(shown=False)
    ios.expect_url_contains(token)
    ios.expect_web_text("#token", token)
    ios.shot("draft-cancelled")

    if ios.device == "ipad":
        ios.note("On iPad, exercise address-bar-focus via Command-L on a web page.")
        ios.key("cmd+l")
        ios.expect_focused("searchEntry")
        ios.expect_visible(steps.ids(ios)["dismiss"])
        ios.shot("command-l-focused")
        ios.tap(steps.ids(ios)["dismiss"])
        ios.expect_not_focused("searchEntry")
        ios.expect_web_text("#token", token)
