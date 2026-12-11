"""Contextual onboarding's search path to the end: after a typed search from the Welcome flow (Search Only), the results page shows "That’s DuckDuckGo Search!", whose Got it turns into "Next, try visiting a site!"; a site with no trackers shows the no-tracker message, whose Got it turns into the Fire Button dialog; Skip there shows "You’ve got this!", High five! shows the subscription upsell, and No thanks ends onboarding: the next page shows no dialog."""
import time

FLAGS = {"onboardingSearchOrChat": True,               # the search or Duck.ai junction after the address bar step
         "onboardingFavoritesStepExperiment": False}   # its random cohort could add the top sites step
LIVE = ["duckduckgo.com", "improving.duckduckgo.com"]  # the results page and its own telemetry host
AUTOMATION = True    # for url() and the fixture page

DIALOG = "onboardingDialogDismissButton"   # every contextual dialog's X


def welcome_flow_to_search(mac, token):
    """The Welcome flow with every row skipped and Search Only, left by a typed search."""
    mac.press("resetOnboarding:")
    mac.mark()
    mac.key("cmd+n")
    mac.eventually("the Welcome tab shows Hi there.", lambda: mac.find("Hi there."), timeout=20)
    mac.press("Let’s get started!")
    mac.eventually("Protections activated!", lambda: mac.find("Protections activated!"))
    mac.press("Skip")
    mac.eventually("the Dock row", lambda: mac.find("Keep in Dock"))
    mac.press("Skip")
    mac.eventually("the import row", lambda: mac.find("Import Now"))
    mac.press("Skip")
    mac.eventually("Next", lambda: mac.find("Next"))
    mac.press("Next")
    mac.eventually("Let’s customize a few things…", lambda: mac.find("Let’s customize a few things…"))
    for row in ("Show Bookmarks Bar", "Enable Session Restore", "Show Home Button"):
        mac.eventually(row, lambda: mac.find(row))
        mac.press("Skip")
    mac.eventually("Next", lambda: mac.find("Next"))
    mac.press("Next")
    mac.eventually("Want easy access to private AI Chat?", lambda: mac.find("Want easy access to private AI Chat?"))
    mac.press("Search Only")
    mac.press("Next")
    mac.eventually("Now, try a private search!", lambda: mac.find("Now, try a private search!"))
    mac.click("Search Privately", nth=0)   # the text area; nth=1 is its placeholder
    mac.type(f"ducks {token}")
    mac.key("return")
    mac.expect_url_contains(token, timeout=15)
    return token


def press_when_shown(mac, button):
    """A dialog types its text out, then shows its buttons. Wait for the button's exact label: `find` also matches
    by substring and case, and another window can hold a "No Thanks" that `press` would take instead."""
    mac.eventually(f"{button} shows", lambda: any(f'"{button}"' in line for line in mac.find(button)), timeout=15)
    mac.press(button)


def run(mac):
    # expect_pixel checks params on the first matching pixel after mark(), so each mark() follows the shown pixel a
    # clicked check must not see.
    token = welcome_flow_to_search(mac, mac.token("t10"))

    # contextual-search-done, then contextual-try-site in place
    mac.eventually("That’s DuckDuckGo Search!", lambda: mac.find("That’s DuckDuckGo Search!"), timeout=15)
    mac.check("the dialog has its X", mac.find(DIALOG))
    mac.expect_pixel("m_mac_onboarding_search-results", {"event": "shown"})
    mac.shot("search-done")
    mac.mark()
    press_when_shown(mac, "Got it")
    mac.eventually("Next, try visiting a site!", lambda: mac.find("Next, try visiting a site!"))
    mac.expect_url_contains(token)   # same results page
    mac.expect_pixel("m_mac_onboarding_search-results", {"event": "clicked", "value": "engage"})
    mac.expect_pixel("m_mac_onboarding_visit-site", {"event": "shown"})
    mac.shot("try-site")

    # contextual-trackers: a local page has no trackers
    site = mac.token("site")
    mac.key("cmd+l")
    mac.type(mac.fixture_url(site))
    mac.key("return")
    mac.expect_url_contains(site, timeout=15)
    mac.eventually("the no-tracker message", lambda: mac.find("As you tap and scroll"), timeout=15)
    mac.expect_pixel("m_mac_onboarding_trackers-blocked", {"event": "shown"})
    mac.shot("trackers")
    press_when_shown(mac, "Got it")

    # contextual-fire-button, skipped
    mac.eventually("the Fire Button dialog", lambda: mac.find("Instantly clear your browsing activity"))
    mac.expect_pixel("m_mac_onboarding_fire-button", {"event": "shown"})
    mac.shot("fire-button")
    mac.mark()
    press_when_shown(mac, "Skip")

    # contextual-ending-high-five, then contextual-upsell
    mac.eventually("You’ve got this!", lambda: mac.find("You’ve got this!"))
    mac.expect_pixel("m_mac_onboarding_end", {"event": "shown"})
    mac.expect_pixel("m_mac_onboarding_finished_u")
    mac.expect_no_pixel("m_mac_onboarding_fire-button")   # Skip isn't a click
    mac.shot("high-five")
    press_when_shown(mac, "High five!")
    mac.eventually("the upsell", lambda: mac.find("Oh, before I forget..."))
    mac.expect_pixel("m_mac_onboarding_subscription-promo", {"event": "shown"})
    mac.shot("upsell")
    mac.mark()
    press_when_shown(mac, "No thanks")
    mac.eventually("the upsell is gone", lambda: not mac.find("Oh, before I forget..."))
    mac.expect_pixel("m_mac_onboarding_subscription-promo", {"event": "clicked", "value": "dismiss"})
    mac.expect_tab_count(1)   # No thanks opens nothing

    # completed: the next page shows no dialog
    mac.key("cmd+l")
    mac.type(f"geese {mac.token('after')}")
    mac.key("return")
    mac.expect_url_contains("geese", timeout=15)
    time.sleep(3)   # a dialog shows within a second of the page loading
    mac.check("no dialog after onboarding ends", not mac.find(DIALOG))
    mac.shot("completed")
