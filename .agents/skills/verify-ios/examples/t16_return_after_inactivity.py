"""Coming back after inactivity on a fresh install: a short return keeps the page; past the threshold, iPhone shows a New Tab Page whose Return to card leads back to the page, and iPad keeps the last used tab."""
from verify_ios import steps

DEVICES = ["iphone", "ipad"]
LIVE = []
FLAGS = {"showNTPAfterIdleReturn": True, "defaultExistingIPhoneUsersToNewTabAfterIdle": False,
         "idleReturnNewTabPageOnForeground": True, "idleReturnNewTabPageAtLaunch": True,
         "idleReturnLaunchWaitProtection": True}
PROFILE = {"debug.idleReturnThresholdSeconds": 5}   # a few seconds, never the real 30 minutes
CARD = "id=NewTabPage.escapeHatch.card"


def run(ios):
    steps.fresh_start(ios)   # a fresh install: the new-user default, New Tab on iPhone and Last Used Tab on iPad
    token = ios.token("idle")
    steps.open_fixture(ios, token)
    returned = f"m_app_return_ios_{ios.form_factor}_count"

    ios.note("Below the threshold: Home, back after 1 s")
    ios.mark()
    steps.leave_and_return(ios, away=1)
    ios.shot("below-threshold")
    ios.expect_url_contains(token)
    ios.expect_hidden(CARD)
    ios.expect_pixel(returned, params={"exceeded_idle_threshold": "false", "idle_threshold_seconds": "5"})

    ios.note("Above the threshold: Home, back after 8 s")
    ios.mark()
    steps.leave_and_return(ios, away=8)
    ios.shot("above-threshold")
    if ios.device == "iphone":
        ios.expect_pixel(returned, params={"exceeded_idle_threshold": "true", "after_inactivity_option": "new_tab"})
        ios.expect_no_web_page()
        ios.expect_visible(CARD)
        ios.expect_pixel("m_ntp_after_idle_ntp_shown_after_idle_count_ios_phone")
        ios.expect_pixel("m_ntp_after_idle_escape_hatch_shown_count_ios_phone")
        ios.tap(CARD)
        ios.expect_url_contains(token)
        ios.expect_web_text("#token", token)
        ios.shot("after-card-tap")
        ios.expect_pixel("m_ntp_after_idle_return_to_page_tapped_after_idle_count_ios_phone")
        session = ios.expect_wide_event("post_idle_session", status="SUCCESS") or {}
        surface, reason = "ntp", "return_to_page_tapped"
    else:
        ios.expect_pixel(returned, params={"exceeded_idle_threshold": "true", "after_inactivity_option": "last_used_tab"})
        ios.expect_url_contains(token)
        ios.expect_web_text("#token", token)
        ios.expect_hidden(CARD)
        ios.home()   # the last-used-tab session ends when the user leaves again
        ios.activate()
        ios.wait("id=searchEntry", "exists", 20)
        session = ios.expect_wide_event("post_idle_session", status="CANCELLED") or {}
        surface, reason = "lut", "app_backgrounded"
    ext = session.get("feature", {}).get("data", {}).get("ext", {})
    ios.check(f"post-idle session on {surface} ended by {reason}",
              ext.get("surface") == surface and ext.get("status_reason") == reason, ext)
