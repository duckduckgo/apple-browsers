"""Back and Forward in the browser toolbar revisit the previous and next pages on iPhone and iPad."""
from verify_ios import steps


def run(ios):
    steps.fresh_start(ios)
    first = ios.token("toolbar-first")
    second = ios.token("toolbar-second")
    steps.open_fixture(ios, first)
    steps.open_fixture(ios, second)
    ios.expect_web_text("#token", second)

    if ios.device == "iphone":
        back = "id=Browser.Toolbar.Button.Back"
        forward = "id=Browser.Toolbar.Button.Forward"
    else:
        back = "id=Browser.OmniBar.Button.BrowseBack"
        forward = "id=Browser.OmniBar.Button.BrowseForward"

    ios.note(f"On {ios.device}, exercise toolbar-navigation by tapping the Back and Forward buttons.")
    ios.shot("before-back")
    ios.tap(back)
    ios.expect_url_contains(first)
    ios.expect_web_text("#token", first)
    ios.shot("after-back-before-forward")

    ios.tap(forward)
    ios.expect_url_contains(second)
    ios.expect_web_text("#token", second)
    ios.shot("after-forward")
