"""Automatically Delete Data set to App Exit, Inactive for 5 Minutes keeps tabs and site data on a short return, and
clears them on a return past the delay and on a launch after the app was closed. A launch profile key shortens the
delay to 10 seconds."""
from verify_ios import steps

PROFILE = {"settings.autoClear.options": ["tabs", "data"],
           "settings.autoClear.timing": "delay5min",
           "debug.autoClearDelaySeconds": 10}   # the 5 minutes, in seconds, so a proof can wait it out


def two_fixture_tabs(ios, prefix):
    steps.open_fixture(ios, ios.token(f"{prefix}a"))
    steps.new_tab(ios)
    token = ios.token(f"{prefix}b")
    steps.open_fixture(ios, token)
    steps.expect_tab_count(ios, 2)
    return token


def expect_cleared(ios, trigger):
    """One blank tab is left, the wide event names the trigger, and the fixture's localStorage is gone."""
    steps.expect_tab_count(ios, 1, 30)
    ios.expect_no_web_page()
    ev = ios.expect_wide_event("data-clearing", status="SUCCESS", timeout=30) or {}
    ext = ev.get("feature", {}).get("data", {}).get("ext", {})
    ios.check(f"cleared by auto-clear on {trigger}", (ext.get("source"), ext.get("trigger")) == ("autoClear", trigger))
    steps.open_fixture(ios, ios.token(f"{trigger}-check"))
    ios.expect_web_text("#stored", "empty")


def run(ios):
    steps.fresh_start(ios)
    token = two_fixture_tabs(ios, "t29")
    ios.shot("before")

    ios.mark()
    steps.leave_and_return(ios, away=2)                     # below the delay: nothing changes
    steps.expect_tab_count(ios, 2)
    ios.expect_url_contains(token)
    ios.shot("short-return")

    ios.mark()
    steps.leave_and_return(ios, away=15)                    # past the delay
    expect_cleared(ios, "autoClearOnForeground")
    ios.shot("after-inactivity")

    two_fixture_tabs(ios, "t29c")
    ios.mark()
    steps.leave_and_return(ios, away=2, cold=True)          # app exit, then launch: clears whatever the delay
    expect_cleared(ios, "autoClearOnLaunch")
    ios.shot("after-exit")
