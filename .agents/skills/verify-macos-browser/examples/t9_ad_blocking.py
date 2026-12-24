"""Settings → Ad Blocking → "Block ads on YouTube" removes the bundled Content Blocker extension when switched off and installs it again when switched on: the toggle and install pixels fire, and Debug → Web Extensions lists the extension."""
FLAGS = {"adBlockingExtension": True, "adBlockingExtensionEnabledByDefault": True}   # the pane, and the toggle starts on
LIVE = []           # the extension ships in the app; no YouTube page is loaded
AUTOMATION = True   # for navigate() and url()

TOGGLE = "Preferences.YouTubeAdBlocking.enabledToggle"


def run(mac):
    def toggle_is(n):
        return lambda: any(f'value="{n}"' in line for line in mac.find(TOGGLE))

    token = mac.token("t9")
    mac.navigate(mac.fixture_url(token))   # setup: a web page open while the extension changes
    mac.expect_url_contains(token)

    mac.key("cmd+,")   # Settings opens in a tab
    mac.press("PreferencesSidebar.youTubeAdBlockingButton")   # "Ad Blocking"
    mac.eventually("the toggle shows, on", toggle_is(1))

    mac.mark()
    mac.press(TOGGLE)
    mac.eventually("the toggle is off", toggle_is(0))
    mac.expect_pixel("m_mac_web_extension_ad_blocking_disabled_count")   # daily-and-count: fires as _count and _daily

    mac.mark()
    mac.press(TOGGLE)
    mac.eventually("the toggle is on", toggle_is(1))
    mac.expect_pixel("m_mac_web_extension_ad_blocking_enabled_count")
    # Fires only for a new install: an up-to-date extension fires nothing, so this also shows that "off" removed it.
    mac.expect_pixel("m_mac_web_extension_ad_blocking_installed", timeout=20)
    mac.shot("settings")

    # Debug → Web Extensions lists each installed extension as "<name> v<version>"; its items exist once the Debug menu opens.
    mac.click("MainMenu.Debug")
    mac.eventually("Debug → Web Extensions lists the Content Blocker extension",
                   lambda: mac.find("DuckDuckGo Content Blocker Extension v"))
    mac.key("escape")
