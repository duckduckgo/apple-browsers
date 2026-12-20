"""Closing the site's permissions sheet after closing a row's menu without a pick fires the dirty-dismiss pixel.

The camera is saved as Always Allow. Closing the browsing menu's Site Permissions sheet without touching a row fires
no dirty pixel. In the sheet, the Camera row's menu is then opened
and closed with a tap outside it: the row keeps Always Allow, and Close fires `permission_center_dismissed_dirty`.
Picking Never Allow in the same menu and closing fires `permission_center_changed_camera_to_deny` and no dirty pixel.
"""
from verify_ios import steps

# A point outside the open menu on `id=PopoverDismissRegion`: the window on iPad, three windows wide and tall on iPhone.
OUTSIDE_MENU = {"iphone": (0.5, 0.37), "ipad": (0.5, 0.05)}


def run(ios):
    sfx = f"_ios_{ios.form_factor}"
    steps.fresh_start(ios)
    steps.system_permission(ios, "camera", "grant")   # skip the iOS alert; reset again after the proof
    ios.launch()
    steps.open_fixture(ios, ios.token("t26"))
    ios.tap('role=button label="ask for camera"')
    ios.tap("id=SitePermissions.Dialog.AllowWhileUsingSite")
    ios.expect_web_text("#media-result", "granted:1v0a", 15)

    ios.note(f"On {ios.device}, sp-sheet: open the sheet and close it without touching a row.")
    steps.open_site_permissions(ios)
    ios.check("the camera is Always Allow", ios.get("id=SitePermissions.Sheet.Camera") == "Always Allow")
    ios.mark()
    ios.tap("id=SitePermissions.Sheet.Close")
    ios.expect_hidden("id=SitePermissions.Sheet.Title", 6)
    ios.expect_no_pixel(f"permission_center_dismissed_dirty{sfx}")

    ios.note(f"On {ios.device}, sp-sheet: open the Camera row's menu, close it without a pick, then close the sheet.")
    steps.open_site_permissions(ios)
    ios.mark()
    ios.tap("id=SitePermissions.Sheet.Camera", at=(0.85, 0.5))
    ios.expect_visible('role=button label="Never Allow"', 5)
    ios.shot("row-menu-open")
    ios.tap("id=PopoverDismissRegion nth=0", at=OUTSIDE_MENU[ios.device])
    ios.expect_hidden('role=button label="Never Allow"', 5)
    ios.check("the camera is still Always Allow", ios.get("id=SitePermissions.Sheet.Camera") == "Always Allow")
    ios.tap("id=SitePermissions.Sheet.Close")
    ios.expect_hidden("id=SitePermissions.Sheet.Title", 6)
    with ios.on_base("fail"):
        ios.expect_pixel(f"permission_center_dismissed_dirty{sfx}")
    ios.expect_no_pixel(f"permission_center_changed_camera_to_deny{sfx}")

    ios.note(f"On {ios.device}, sp-sheet: pick Never Allow in the Camera row's menu, then close the sheet.")
    steps.open_site_permissions(ios)
    ios.mark()
    steps.choose_permission(ios, "id=SitePermissions.Sheet.Camera", "Never Allow")
    ios.shot("never-allow-picked")
    ios.tap("id=SitePermissions.Sheet.Close")
    ios.expect_hidden("id=SitePermissions.Sheet.Title", 6)
    ios.expect_pixel(f"permission_center_changed_camera_to_deny{sfx}")
    ios.expect_no_pixel(f"permission_center_dismissed_dirty{sfx}")
