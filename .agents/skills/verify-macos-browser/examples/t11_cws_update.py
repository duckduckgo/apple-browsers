"""On the local update test profile, an installed extension (Extension Update Test 1.0) finds the 2.0 the local server offers with Check for Updates ("Ready to apply"), and 2.0 replaces it while the browser is inactive."""
import time

FLAGS = {"webExtensions": True, "webExtensionUpdateDiscovery": True}
DEFAULTS = {"web-extension-manual-update-testing": True}   # Debug → Web Extensions → Local Update Testing → Use Test Profile
LIVE = []           # the update server runs on this machine's loopback (127.0.0.1:18765); nothing is live
AUTOMATION = True   # for navigate() and url()

CONTROL_PAGE = "http://127.0.0.1:18765/"   # ChromeWebStoreManualUpdateTesting.controlPageURL
NAME = "Extension Update Test"


def run(mac):
    def back_in_front(what):
        # The app opens the control page in the default browser (Safari in a VM), which can take the front a moment
        # later: bring the app back until it stays there.
        mac.eventually(what, lambda: (mac.activate(), mac.find("MainMenu.Debug"))[1], timeout=15)

    def debug_menu_lists(version):
        mac.click("MainMenu.Debug")
        mac.eventually(f"Debug → Web Extensions lists {NAME} v{version}", lambda: mac.find(f"{NAME} v{version}"))
        mac.key("escape")

    mac.click("MainMenu.Debug")
    mac.press("startUpdateTestServer")   # Local Update Testing → "Start Local Server…"
    back_in_front("the app is back in front after the server opened its control page")

    mac.click("MainMenu.Debug")
    mac.press("installUpdateTestFixture")   # Local Update Testing → "Install Test Extension v1"
    mac.eventually("the Add sheet shows", lambda: mac.find(f"Add “{NAME}”?"))
    mac.press("Add Extension")
    debug_menu_lists("1.0")

    mac.navigate(CONTROL_PAGE)   # setup: the server's control page, where a tester picks the offered version
    mac.eventually("the control page shows its offers", lambda: mac.find("Offer v2 (2.0)"))
    mac.click("Offer v2 (2.0)")
    mac.eventually("the server offers 2.0", lambda: any('value="2.0"' in line for line in mac.find("2.0")))

    mac.click("MainMenu.Debug")
    mac.press("showUpdateVersions")   # "Check for Updates…" (the app's own update check is `checkForUpdates:`)
    mac.eventually("the Extension Updates window shows the local test profile", lambda: mac.find("Local test profile"))
    mac.press("Check for Updates")   # the window's button
    mac.eventually("the update is ready to apply", lambda: mac.find("Ready to apply"), timeout=20)
    mac.shot("ready-to-apply")

    mac.press("Open Local Server")   # opens the control page in the default browser: the app is no longer active
    time.sleep(6)   # updates apply while the browser is inactive; any read would bring it back to the front
    back_in_front("the app is back in front after the update had time to apply")
    mac.press("Refresh")
    debug_menu_lists("2.0")
    mac.shot("applied")
