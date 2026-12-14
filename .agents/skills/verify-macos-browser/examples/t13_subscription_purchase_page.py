"""Signed out, Settings' "Subscribe to DuckDuckGo" pane opens the staging purchase page in a new tab, and its "I Have a Subscription" button opens the staging activation page in that same tab."""
FLAGS = {"winBackOffer": False, "blackFridayCampaign": False}   # the pane's button keeps its default title
LIVE = ["duckduckgo.com"]   # the purchase and activation pages are live pages on the staging backend
AUTOMATION = True    # for url()


def buttons(mac, title):
    """The window's buttons titled `title`. `find` also walks the menu bar, where closed menu items (Debug >
    Subscription > "I Have a Subscription" and others) always match."""
    return [line for line in mac.find(title) if line.startswith("AXButton ")]


def run(mac):
    mac.key("cmd+,")   # Settings opens in a tab
    mac.eventually("Settings' sidebar shows", lambda: mac.find("PreferencesSidebar.scrollView"))
    # Signed in, the sidebar lists "Subscription Settings" instead of the purchase item: the claim can't be proved.
    mac.check("the Debug app is signed out (Settings shows \"Subscribe to DuckDuckGo\")",
              mac.find("PreferencesSidebar.privacyProButton"),
              "the Debug app holds a subscription. Sign out with Debug > Subscription > "
              "\"Remove Subscription From This Device\", or prove in a VM")
    mac.press("PreferencesSidebar.privacyProButton")
    mac.eventually("the purchase pane shows", lambda: buttons(mac, "I Have a Subscription"))
    settings_tabs = mac.tab_count()

    mac.mark()
    trial = bool(mac.find("Try Free"))
    mac.note(f"primary button: {'Try Free' if trial else 'Subscribe to DuckDuckGo'}")
    # Without a trial, "Subscribe to DuckDuckGo" also names the sidebar item: the button is the second match.
    mac.press("Try Free") if trial else mac.press("Subscribe to DuckDuckGo", nth=1)
    mac.expect_tab_count(settings_tabs + 1)
    mac.expect_url_contains("duckduckgo.com/subscriptions", timeout=15)
    mac.expect_url_contains("environment=staging")
    mac.expect_url_contains("origin=funnel_appsettings_macos")
    mac.expect_pixel("m_mac_direct_subscription_settings_subscription_click")
    # Second, independent read: the page itself, not its URL. The offer's wording and price come from the live page,
    # and menu items match "VPN" too: read the page's own heading.
    offer = mac.eventually("the purchase page shows its offer",
                           lambda: mac.find("Get a secure VPN") or mac.find("Try free for"), timeout=20)
    mac.note(f"offer on the page: {offer[:5]}")
    mac.shot("purchase-page")

    mac.key("cmd+,")   # back to the Settings tab, still on the pane
    mac.eventually("the purchase pane shows again", lambda: buttons(mac, "I Have a Subscription"))
    before = mac.tab_count()
    # Menu items share the title (Debug > Subscription and others): press the pane's button.
    matches = mac.find("I Have a Subscription")
    button = next(i for i, line in enumerate(matches) if line.startswith("AXButton "))
    mac.press("I Have a Subscription", nth=button)
    # The page moves itself on to activation-flow/this-device, which drops the environment query.
    mac.expect_url_contains("subscriptions/activation-flow", timeout=15)
    mac.expect_tab_count(before)   # the subscription pages share one tab: the purchase page's tab now shows this one
    mac.eventually("the activation page asks whether the user subscribed on another device",
                   lambda: mac.find("on another device"), timeout=20)
    mac.shot("activation-page")
