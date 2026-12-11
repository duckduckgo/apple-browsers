"""A catalog extension (Bitwarden) installs from its Chrome Web Store page with "Add to DuckDuckGo" → "Add Extension", shows under Added in Settings → Password Manager Extensions, and that pane's More Options → "Remove from DuckDuckGo" removes it."""
FLAGS = {"webExtensions": True, "webExtensionBitwarden": True}   # extension management; Bitwarden's own flag
LIVE = ["chromewebstore.google.com", "bitwarden.com"]   # the store page and its CRX download; Bitwarden opens a welcome tab
AUTOMATION = True   # for navigate() and url()

STORE_ID = "nngceckbapebfimnlniiiahkandclblb"   # Bitwarden in ChromeWebStoreCatalog
ROW = "Preferences.Extensions.bitwarden"   # every element of the Settings row has this id


def run(mac):
    mac.navigate(f"https://chromewebstore.google.com/detail/{STORE_ID}")   # setup; the action is the store's button
    mac.expect_url_contains(STORE_ID)
    mac.eventually("the store page offers Add to DuckDuckGo", lambda: mac.find("Add to DuckDuckGo"), timeout=20)

    mac.mark()
    mac.click("Add to DuckDuckGo")   # a web button that content-scope-scripts relabels
    mac.eventually("the Add sheet shows", lambda: mac.find("Add Extension"), timeout=20)
    mac.shot("add-sheet")
    mac.press("Add Extension")
    mac.expect_pixel("m_mac_web_extension_installed", timeout=20)

    mac.key("cmd+,")   # Settings opens in a tab
    mac.press("PreferencesSidebar.extensionsButton")
    mac.eventually("Bitwarden is under Added, switched on",
                   lambda: any('value="Added"' in line for line in mac.find("Added"))
                   and any("AXToggle" in line and 'value="1"' in line for line in mac.find(ROW)))
    mac.shot("settings-added")

    mac.mark()
    mac.click("More Options")   # only rows under Added have this menu
    mac.click("Remove from DuckDuckGo")
    mac.eventually("the Remove sheet shows", lambda: mac.find("Remove “Bitwarden Password Manager”?"))
    mac.press("Remove")
    mac.expect_pixel("m_mac_web_extension_uninstalled", timeout=20)
    mac.eventually("Bitwarden is back under Available, with Get",
                   lambda: any('desc="Get"' in line for line in mac.find(ROW))
                   and not any("AXToggle" in line for line in mac.find(ROW)))
    mac.shot("settings-removed")
