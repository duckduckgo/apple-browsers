"""A same-origin frame created after a content-blocking update still gets DuckDuckGo's camera sheet.

Turning Passwords autofill off in Settings builds new user scripts with a new message secret, without reloading open
tabs. A frame the fixture creates afterwards asks for the camera: the sheet shows, and Allow Once with the iOS Allow
gives it a video track. The control asks the same way with no update in between.
"""
from verify_ios import steps

DIALOG = "id=SitePermissions.Dialog"


def ask_in_new_frame_and_allow(ios, sfx, name):
    ios.mark()
    ios.tap('role=button label="ask for camera in a new frame"')
    shown = ios.exists(DIALOG, 6)
    ios.shot(f"{name}-request")
    ios.check(f"{name}: DuckDuckGo's sheet shows for the new frame", shown,
              detail=f"#media-result reads {ios.get('web:css=#media-result')!r}")
    ios.check(f"{name}: the sheet names the site and the camera", ios.get("id=SitePermissions.Dialog.Title", "label")
              == "“127.0.0.1” website wants to access your camera")
    ios.tap("id=SitePermissions.Dialog.AllowOnce")
    ios.alert("accept", button="Allow", timeout=10)
    ios.expect_web_text("#media-result", "granted:1v0a", 15)
    ios.shot(f"{name}-granted")
    ios.expect_pixel(f"permission_dialog_impression_camera{sfx}")


def run(ios):
    sfx = f"_ios_{ios.form_factor}"

    ios.note(f"On {ios.device}, control: a new frame asks for the camera with no update since the page loaded.")
    steps.system_permission(ios, "camera")
    steps.fresh_start(ios)
    steps.open_fixture(ios, ios.token("t26a"))
    ask_in_new_frame_and_allow(ios, sfx, "control")

    ios.note(f"On {ios.device}, after an update: Settings > Passwords & Autofill turns Passwords off, then a new frame "
             "asks in the tab that was never reloaded.")
    steps.system_permission(ios, "camera")
    steps.fresh_start(ios)                        # the reinstall also forgets the iOS grant from the control
    steps.open_fixture(ios, ios.token("t26b"))
    ios.tap('role=button label="change status"')
    ios.expect_web_text("#status", "changed", 4)
    steps.open_settings(ios)
    ios.scroll_to("id=Settings.Main.Passwords")
    ios.tap("id=Settings.Main.Passwords")
    autofill = 'role=switch label="Passwords"'
    ios.wait(autofill, "visible", 10)
    ios.tap(autofill, at=(0.9, 0.5))              # the switch takes taps only at its trailing end
    ios.eventually("Passwords autofill is off", lambda: ios.get(autofill) == "0", 5)
    ios.shot("autofill-off")
    steps.close_settings(ios)
    ios.expect_web_text("#status", "changed", 4)  # the update didn't reload the page
    ask_in_new_frame_and_allow(ios, sfx, "after-update")
