"""Delete This Tab replaces the current tab with a blank New Tab Page and clears cookies and site data for the domains
it visited, in every tab: another tab on the same domain is signed out, and a tab on another domain keeps its data."""
from verify_ios import steps

FLAGS = {"slideToDelete": False}   # the sheet's tappable layout; Delete This Tab is a button in both
COOKIE = "verifyios_signedin"      # stands in for a sign-in cookie
TAB = 'label="Open \\"verify-ios fixture\\" at {host}" nth=0'


def sign_in(ios, token):
    """Setup: set the cookie on the current page, and check the page wrote its token to localStorage on load."""
    ios.eval(f"document.cookie = '{COOKIE}={token}; max-age=3600; path=/'; return {{}}")
    ios.check(f"setup: {token} is signed in and stored", site_data(ios) == (f"{COOKIE}={token}", token))


def site_data(ios):
    """Read-back: the page's cookies and its localStorage token."""
    r = ios.eval("return {c: document.cookie, s: localStorage.getItem('verify-ios')}")
    return r.get("c") or "", r.get("s")


def wait_for_clearing(ios):
    """The app covers its window until clearing finishes; every control reads as not hittable until then."""
    ios.exists("id=Browser.Fire.BurningOverlay", 5)
    ios.wait("id=Browser.Fire.BurningOverlay", "hidden", 180)


def run(ios):
    steps.fresh_start(ios)
    a, c, b = ios.token("t27a"), ios.token("t27c"), ios.token("t27b")
    steps.open_fixture(ios, a)                                          # tab A: 127.0.0.1
    sign_in(ios, a)
    steps.new_tab(ios)                                                  # tab C: localhost, a domain B never visits
    steps.open_url(ios, ios.fixture_url(c).replace("127.0.0.1", "localhost"), wait_for=f'contains="{c}"')
    sign_in(ios, c)
    steps.new_tab(ios)                                                  # tab B: 127.0.0.1 again, the one burned
    steps.open_fixture(ios, b)
    ios.check("setup: B shares A's cookie", site_data(ios)[0] == f"{COOKIE}={a}")
    steps.expect_tab_count(ios, 3)
    steps.dismiss_address_bar(ios)
    ios.shot("before")

    ios.mark()
    ios.tap(steps.ids(ios)["fire"])
    ios.shot("fire-sheet")
    ios.tap("id=Fire.Confirmation.Button.ThisTab")
    wait_for_clearing(ios)
    steps.expect_tab_count(ios, 3, 10)                                  # B was replaced, not just closed
    ios.expect_no_web_page()                                            # the current tab is a blank New Tab Page
    ios.expect_pixel(f"m_single-tab-burn_executed_count_ios_{ios.form_factor}")
    ios.expect_pixel(f"m_single-tab-data_cleared_ios_{ios.form_factor}")
    ios.expect_no_pixel(f"m_forget-all-executed_daily_ios_{ios.form_factor}")   # not a Delete All
    ev = ios.expect_wide_event("data-clearing", status="SUCCESS") or {}
    scope = ev.get("feature", {}).get("data", {}).get("ext", {}).get("scope")
    ios.check("the data-clearing wide event's scope is tab", scope == "tab")
    ios.shot("after-delete-this-tab")

    steps.dismiss_address_bar(ios)                                      # the new tab opens with the bar focused
    steps.switch_to_tab(ios, TAB.format(host="127.0.0.1"))
    ios.expect_url_contains(a)                                          # A keeps its page
    ios.eventually("A is signed out: its domain's cookie and storage are gone", lambda: site_data(ios) == ("", None), 10)
    ios.shot("tab-a")

    steps.switch_to_tab(ios, TAB.format(host="localhost"))
    ios.expect_url_contains(c)
    ios.check("C keeps its cookie and storage", site_data(ios) == (f"{COOKIE}={c}", c))
    ios.shot("tab-c")
