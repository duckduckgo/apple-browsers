"""A site's location request shows the permission prompt and the address bar's permission button; Allow this visit moves it to its System Settings step (Location is off in the VM; run it only in a VM, as on a Mac with Location it shares the real location), and Never allow, after a reload, is saved: the permission center lists Location as "Never allow", and Settings → Website Permissions, opened from the address bar's suggestion, lists it under Recents and in the Location detail."""
FLAGS = {"websitePermissionsPrompts": True}   # Allow this visit / Always allow / Never allow; off shows the legacy prompt
LIVE = ["permission.site"]   # the public test page with one button per permission; no local page can ask for one
AUTOMATION = True            # for navigate() and url()

SITE = "https://permission.site"
RECENT = "WebsitePermissions.Recent.permission.site|geolocation"   # <domain>|<PermissionType rawValue>


def request_location(mac):
    mac.click("Location", nth=0)   # the page's button; nth=1 would be "Location (approximate)"
    mac.eventually("the permission prompt shows", lambda: mac.find("PermissionAuthorizationView.neverAllowButton"))


def run(mac):
    mac.navigate(SITE)   # setup; the request comes from the page's own button
    mac.expect_url_contains("permission.site")
    mac.eventually("the page shows its buttons", lambda: mac.find("Location (approximate)"), timeout=20)

    # web-permissions-prompt: the request opens our prompt and shows the permission button (its anchor isn't checked)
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
    mac.mark()
    mac.press("PermissionAuthorizationView.closeButton")
    mac.eventually("the prompt closed", lambda: not mac.find("PermissionAuthorizationView.systemPermissionButton"))
    mac.expect_pixel("permission_authorization_geolocation_cancel_macos")   # the allow waited on macOS: closing cancels it

    # web-permissions-prompt: Never allow is saved for the site (needs a fresh page: one prompt per request)
    mac.key("cmd+r")
    mac.eventually("the page reloaded", lambda: mac.find("Location (approximate)"), timeout=20)
    request_location(mac)
    mac.mark()
    mac.press("PermissionAuthorizationView.neverAllowButton")
    mac.eventually("the prompt closed", lambda: not mac.find("PermissionAuthorizationView.neverAllowButton"))
    mac.expect_pixel("permission_authorization_geolocation_never_macos")

    # web-permissions-center: the address bar's permission button opens the site's permissions
    mac.click("AddressBarButtonsViewController.permissionCenterButton")
    mac.eventually("the permission center lists Location as Never allow",
                   lambda: any("AXPopUpButton" in line and 'value="Never allow"' in line for line in mac.find("Never allow")))
    mac.shot("permission-center")
    mac.click("AddressBarButtonsViewController.permissionCenterButton")   # Escape doesn't close it; the button toggles
    mac.eventually("the permission center closed", lambda: not mac.find("Never allow"))

    # web-permissions-settings: the sidebar's Website Permissions button and General's link sit below a 900-point window
    # and the harness can't scroll; the address bar suggests the pane, a third user path
    mac.unverified("the Settings sidebar's Website Permissions button and General's Permissions link",
                   "both are OFF WINDOW in the VM's 1440x900 screen, and the harness can't scroll to them")
    mac.key("cmd+l")
    mac.type("Website Permissions")
    # the pane's suggestion sits below the search suggestions: click it, as Down + Return picks a search
    mac.eventually("the address bar suggests the Website Permissions pane",
                   lambda: mac.find("Settings → Website Permissions"))
    mac.click("Settings → Website Permissions")
    mac.eventually("Recents lists permission.site's Location", lambda: mac.find(RECENT))
    # the row's id covers its children, so the picker's own `.Decision` id never reaches the AX tree: read the row's pop-up
    mac.check("its decision reads Never allow",
              any("AXPopUpButton" in line and 'value="Never allow"' in line for line in mac.find(RECENT)))
    mac.mark()
    mac.press("WebsitePermissions.location")
    mac.eventually("the Location detail opened", lambda: mac.find("WebsitePermissions.Detail.Default.ask"))
    mac.expect_pixel("permission_settings_detail_geolocation_macos_count")   # daily-and-count: _daily fires once a day
    # `WebsitePermissions.Detail` covers every child but the default radios: find the row's pop-up by its description
    mac.check("the Location detail lists the site as Never allow",
              any("AXPopUpButton" in line and 'value="Never allow"' in line
                  for line in mac.find("Permission for permission.site, Location")))
    mac.shot("settings-location")
