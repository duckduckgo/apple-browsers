"""Settings > VPN opens the DuckDuckGo VPN screen, off, with its location, VPN Settings and FAQ rows; the location
screen marks Nearest Location selected; a VPN Settings switch keeps its new value after the screen is reopened (vpn-screen,
vpn-location, vpn-settings, vpn-faq).

Entry point: browsing menu > Settings > DuckDuckGo Subscription > VPN, with the simulated active subscription
(`steps.SIMULATED_ACTIVE`). Turning the VPN on and the country list are not driven: both need a real staging
subscription, and turning it on also a tunnel the Simulator can run (see features/vpn.md).
"""
from verify_ios import steps

DEVICES = ["iphone", "ipad"]
PROFILE = steps.SIMULATED_ACTIVE

CARRIER = 'role=switch label="Exclude Carrier Services"'


def run(ios):
    ios.note("entry point: Settings > VPN; subscription: simulated active")
    steps.fresh_start(ios)
    steps.open_vpn(ios)

    ios.expect_visible('label="DuckDuckGo VPN is Off"')
    ios.expect_visible('label="Not connected"')
    # SwiftUI's Toggle shows up as two switches at one frame; both read the same value.
    ios.check("the VPN switch is off", ios.get("role=switch nth=0") == "0")
    ios.expect_visible('label="Selected Location"')
    ios.shot("vpn-screen")

    ios.tap('role=button label="Nearest Location"')
    ios.wait('label="VPN Location"', "exists", 10)
    ios.expect_visible('label="Recommended"')
    ios.expect_visible('id=checkmark label="Selected"')
    ios.shot("vpn-location")
    ios.tap("id=BackButton")
    steps.close_vpn_widget_tip(ios)
    steps.scroll_into_view(ios, 'role=button label="VPN Settings"')

    ios.tap('role=button label="VPN Settings"')
    ios.wait(CARRIER, "exists", 10)
    ios.check("Exclude Carrier Services starts off", ios.get(CARRIER) == "0")
    steps.tap_settings_switch(ios, "Exclude Carrier Services")
    ios.check("Exclude Carrier Services turns on", ios.eventually("switch on", lambda: ios.get(CARRIER) == "1", 5))
    steps.scroll_into_view(ios, 'role=button label="DNS Server, DuckDuckGo"')
    ios.shot("vpn-settings")
    ios.tap("id=BackButton")
    steps.close_vpn_widget_tip(ios)
    steps.scroll_into_view(ios, 'role=button label="VPN Settings"')
    ios.tap('role=button label="VPN Settings"')
    ios.wait(CARRIER, "exists", 10)
    ios.check("Exclude Carrier Services is still on after reopening", ios.get(CARRIER) == "1")
    ios.tap("id=BackButton")
    steps.close_vpn_widget_tip(ios)
    steps.scroll_into_view(ios, 'role=button label="VPN Settings"')

    steps.scroll_into_view(ios, 'role=button label="FAQs and Support"')
    ios.expect_visible('role=button label="FAQs and Support"')

    ios.unverified("VPN: turning it on and off", "needs a signed-in staging subscription, which no launch profile key "
                   "sets, and a packet tunnel on the Simulator (features/vpn.md)")
    ios.unverified("VPN: picking a country", "the All Countries list stays empty without a real staging subscription "
                   "(features/vpn.md)")
