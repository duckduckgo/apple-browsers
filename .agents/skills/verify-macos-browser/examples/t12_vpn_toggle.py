"""The switch in the toolbar's VPN popover turns DuckDuckGo VPN on, with all traffic going through it, and off again."""
FLAGS = {}
LIVE = ["duckduckgo.com"]   # the staging subscription backend and VPN servers
AUTOMATION = False
CONFIGURATION = "Debug"     # CI embeds the system extension without its entitlement (features/vpn.md)
# Needs a VM set up once for the VPN: VM-SETUP.md, step 7.


def run(mac):
    mac.expect_vpn(False)
    mac.press("NavigationBarViewController.vpnButton")
    mac.shot("popover-off")

    mac.press("TunnelControllerView.vpnToggle")
    mac.expect_vpn(True, timeout=60)
    mac.shot("popover-on")

    mac.press("TunnelControllerView.vpnToggle")
    mac.press("Turn off VPN")   # the app asks whether a site is the problem before it turns the VPN off
    mac.expect_vpn(False)
    mac.shot("popover-off-again")
