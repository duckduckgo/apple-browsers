"""A site's location request shows the permission prompt under the address bar's permission button; Allow this visit moves it to its System Settings step (Location is off in the VM), and Never allow, after a reload, is saved: the permission center lists Location as "Never allow"."""
FLAGS = {"websitePermissionsPrompts": True}   # Allow this visit / Always allow / Never allow; off shows the legacy prompt
LIVE = ["permission.site"]   # the public test page with one button per permission; no local page can ask for one
AUTOMATION = True            # for navigate() and url()

SITE = "https://permission.site"


def request_location(mac):
    mac.click("Location", nth=0)   # the page's button; nth=1 would be "Location (approximate)"
    mac.eventually("the permission prompt shows", lambda: mac.find("PermissionAuthorizationView.neverAllowButton"))


def run(mac):
    mac.navigate(SITE)   # setup; the request comes from the page's own button
    mac.expect_url_contains("permission.site")
    mac.eventually("the page shows its buttons", lambda: mac.find("Location (approximate)"), timeout=20)

    # web-permissions-prompt: the request opens our prompt, anchored to the permission button
    request_location(mac)
    mac.check("the permission button shows in the address bar",
              bool(mac.find("AddressBarButtonsViewController.permissionCenterButton")))
    mac.shot("prompt")

    # web-permissions-system-step: Allow this visit, with Location off system-wide, asks for System Settings instead
    mac.press("PermissionAuthorizationView.allowThisVisitButton")
    mac.eventually("the prompt moved to its System Settings step",
                   lambda: mac.find("PermissionAuthorizationView.systemPermissionButton"))
    # the same id is "Request Permission" or "Waiting…" while macOS can still ask: with Location off it must send to Settings
    mac.check("its button reads Open Settings",
              any("Open Settings" in line for line in mac.find("PermissionAuthorizationView.systemPermissionButton")))
    mac.check("it says Location is off for the app", bool(mac.find("Location is turned off")))
    mac.shot("system-step")
    mac.press("PermissionAuthorizationView.closeButton")
    mac.eventually("the prompt closed", lambda: not mac.find("PermissionAuthorizationView.systemPermissionButton"))

    # web-permissions-prompt: Never allow is saved for the site (needs a fresh page: one prompt per request)
    mac.key("cmd+r")
    mac.eventually("the page reloaded", lambda: mac.find("Location (approximate)"), timeout=20)
    request_location(mac)
    mac.press("PermissionAuthorizationView.neverAllowButton")
    mac.eventually("the prompt closed", lambda: not mac.find("PermissionAuthorizationView.neverAllowButton"))

    # web-permissions-center: the address bar's permission button opens the site's permissions
    mac.click("AddressBarButtonsViewController.permissionCenterButton")
    mac.eventually("the permission center lists Location as Never allow",
                   lambda: any("AXPopUpButton" in line and 'value="Never allow"' in line for line in mac.find("Never allow")))
    mac.shot("permission-center")
    mac.click("AddressBarButtonsViewController.permissionCenterButton")   # Escape doesn't close it; the button toggles
    mac.eventually("the permission center closed", lambda: not mac.find("Never allow"))

    # web-permissions-settings: both user paths (the sidebar's Website Permissions button and General's Permissions link)
    # sit below a 900-point window, and the harness can't scroll (no wheel; arrows and space don't move the sidebar)
    mac.unverified("Settings → Website Permissions lists the decision under Recents and in the Location detail",
                   "its sidebar button and General's link are OFF WINDOW in the VM's 1440x900 screen, and the harness "
                   "can't scroll to them; internal URLs can't stand in for the user's path")
