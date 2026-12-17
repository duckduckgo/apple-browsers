"""Onboarding with every choice declined: Debug → Reset Onboarding and Cmd+N open the Welcome tab with the browser UI locked; skipping each row and choosing Search Only leaves the bookmarks bar, home button and Search | Duck.ai toggle hidden and On Startup on a new window; a typed search leaves onboarding for the duckduckgo.com results page, where the search path's first contextual dialog shows."""
FLAGS = {"onboardingSearchOrChat": True,               # the search or Duck.ai junction after the address bar step
         "onboardingFavoritesStepExperiment": False}   # its random cohort could add the top sites step
LIVE = ["duckduckgo.com", "improving.duckduckgo.com"]  # the results page and its own telemetry host
AUTOMATION = True    # for url()


def run(mac):
    # A VM run skipped onboarding at launch; a reset onboarding runs in the next new window.
    mac.press("resetOnboarding:")
    mac.mark()
    mac.key("cmd+n")
    mac.eventually("the Welcome tab shows Hi there.", lambda: mac.find("Hi there."), timeout=20)

    # onboarding-locked-ui: the passive address bar reads Welcome and New Tab is off
    mac.check("the passive address bar reads Welcome",
              any('value="Welcome"' in line for line in mac.find("AddressBarViewController.passiveTextField")))
    mac.key("cmd+t")
    mac.expect_tab_count(1)
    mac.shot("welcome")

    mac.press("Let’s get started!")
    mac.eventually("Protections activated!", lambda: mac.find("Protections activated!"))
    mac.expect_pixel("m_mac_onboarding_step-complete-get-started_daily")

    # onboarding-set-default, skipped
    mac.press("Skip")
    mac.eventually("Let’s get you set up!", lambda: mac.find("Let’s get you set up!"))
    mac.expect_pixel("m_mac_onboarding_step-complete-private-by-default_daily")

    # onboarding-dock and onboarding-import, skipped: each row shows its Skip in turn
    mac.press("Skip")
    mac.eventually("the import row", lambda: mac.find("Import Now"))
    mac.press("Skip")
    mac.eventually("Next", lambda: mac.find("Next"))
    mac.press("Next")
    mac.expect_pixel("m_mac_onboarding_step-complete-system-settings_daily")

    # onboarding-customize, three rows skipped
    mac.eventually("Let’s customize a few things…", lambda: mac.find("Let’s customize a few things…"))
    for row in ("Show Bookmarks Bar", "Enable Session Restore", "Show Home Button"):
        mac.eventually(row, lambda: mac.find(row))
        mac.press("Skip")
    mac.eventually("Next", lambda: mac.find("Next"))
    mac.press("Next")
    mac.expect_pixel("m_mac_onboarding_step-complete-customize_daily")
    mac.expect_pixel("m_mac_onboarding_customization")

    # onboarding-address-bar-mode: Search Only
    mac.eventually("Want easy access to private AI Chat?", lambda: mac.find("Want easy access to private AI Chat?"))
    mac.press("Search Only")
    mac.expect_pixel("m_mac_aichat_onboarding_toggle_preference_off_daily")
    mac.press("Next")
    mac.expect_pixel("m_mac_onboarding_search-experience")

    # onboarding-exit-search: the search-only junction, a typed query
    mac.eventually("Now, try a private search!", lambda: mac.find("Now, try a private search!"))
    mac.shot("junction")
    mac.click("Search Privately", nth=0)   # the text area; nth=1 is its placeholder
    token = mac.token("t9")
    mac.type(f"ducks {token}")
    mac.key("return")
    mac.expect_url_contains(token, timeout=15)
    mac.expect_url_contains("duckduckgo.com")
    mac.expect_pixel("m_mac_onboarding_search-chat-toggle")
    mac.expect_pixel("m_mac_onboarding_final-step-complete_daily")
    mac.expect_pixel("m_mac_aichat_onboarding_finished_toggle_off_daily")
    mac.eventually("the search path's first dialog", lambda: mac.find("That’s DuckDuckGo Search!"), timeout=15)
    mac.shot("serp-dialog")

    # the declined settings, read back in the app
    mac.check("no bookmarks bar", not mac.find("BookmarksBarViewController.bookmarksBarCollectionView"))
    mac.check("no home button", not mac.find("NavigationBarViewController.HomeButton"))
    mac.key("cmd+t")   # unlocked now: a new tab, its address bar focused
    mac.expect_tab_count(2)
    mac.check("no Search | Duck.ai toggle in the focused address bar",
              not mac.find("AddressBarButtonsViewController.searchModeToggleControl"))
    mac.key("cmd+,")
    mac.press("PreferencesSidebar.generalButton")
    # The "Open a new" radio has no id of its own on this macOS: read the reopen radio, unselected.
    reopen = "PreferencesGeneralView.stateRestorePicker.reopenAllWindowsFromLastSession"
    mac.eventually("On Startup shows the reopen option", lambda: mac.find(reopen))
    mac.check("Reopen all windows isn't selected", all('value="0"' in line for line in mac.find(reopen)))
    mac.check("General says the app isn't in the Dock", bool(mac.find("DuckDuckGo is not added to the Dock.")))
    mac.shot("settings-startup")
