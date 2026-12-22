"""A page asking for the camera shows DuckDuckGo's sheet, then the iOS alert; Allow While Using Site is remembered.

The page gets a video track, the browsing menu's Site Permissions sheet shows Always Allow for the site, and after a
reload the page gets the camera again without any prompt.
"""
from verify_ios import steps


def run(ios):
    sfx = f"_ios_{ios.form_factor}"
    steps.system_permission(ios, "camera")        # iOS undecided, so its alert shows; reset again after the proof
    steps.fresh_start(ios)                        # the reinstall also clears DuckDuckGo's saved choices
    steps.open_fixture(ios, ios.token("t25"))
    ios.note(f"On {ios.device}, sp-dialog and sp-system-alert: camera, Allow While Using Site, then iOS Allow.")

    ios.mark()
    ios.tap('role=button label="ask for camera"')
    ios.expect_web_text("#media-result", "asking", 4)
    ios.expect_visible("id=SitePermissions.Dialog", 6)
    ios.check("the sheet names the site and the camera", ios.get("id=SitePermissions.Dialog.Title", "label")
              == "“127.0.0.1” website wants to access your camera")
    ios.expect_no_alert(within=1)                 # DuckDuckGo asks before iOS does
    ios.shot("site-sheet")
    ios.tap("id=SitePermissions.Dialog.AllowWhileUsingSite")
    ios.alert("accept", button="Allow", timeout=10)
    ios.expect_web_text("#media-result", "granted:1v0a", 15)
    ios.shot("camera-granted")
    ios.expect_pixel(f"permission_dialog_impression_camera{sfx}")
    ios.expect_pixel(f"permission_dialog_click_camera_allow_always{sfx}")
    ios.expect_pixel(f"permission_system_prompt_result_camera_granted{sfx}")

    ios.note(f"On {ios.device}, sp-sheet: the browsing menu's Site Permissions shows the saved choice.")
    steps.open_site_permissions(ios)
    ios.check("the sheet is for this site",
              ios.get("id=SitePermissions.Sheet.Title", "label") == "Permissions for “127.0.0.1”")
    ios.check("the camera is Always Allow", ios.get("id=SitePermissions.Sheet.Camera") == "Always Allow")
    ios.shot("site-permissions-sheet")
    ios.tap("id=SitePermissions.Sheet.Close")
    ios.expect_hidden("id=SitePermissions.Sheet.Title", 6)

    ios.note(f"On {ios.device}, sp-persist: after a reload the camera is granted with no prompt.")
    ios.tap('role=button label="change status"')
    ios.expect_web_text("#status", "changed", 4)
    steps.reload(ios)
    ios.expect_web_text("#status", "idle", 10)    # a new document: the earlier answer is gone
    ios.mark()
    ios.tap('role=button label="ask for camera"')
    ios.expect_web_text("#media-result", "granted:1v0a", 15)
    ios.expect_hidden("id=SitePermissions.Dialog")
    ios.expect_no_alert(within=1)
    ios.expect_no_pixel(f"permission_dialog_impression_camera{sfx}")
    ios.shot("granted-after-reload")
