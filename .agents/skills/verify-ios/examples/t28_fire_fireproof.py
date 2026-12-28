"""A site fireproofed from the browsing menu keeps its cookies and localStorage through Delete All, while a site that
isn't fireproofed loses them, and Data Clearing lists the fireproofed site."""
from verify_ios import steps

LIVE = ["privacy-test-pages.site"]   # fireproofing needs a registrable domain: 127.0.0.1 and localhost have none
FLAGS = {"slideToDelete": False}
SITE = "https://privacy-test-pages.site/features/local-storage.html"
DOMAIN = "privacy-test-pages.site"
COOKIE = "verifyios_signedin"
KEY = "verify-ios-fireproof"


def site_data(ios):
    """Read-back: this page's cookie and localStorage value."""
    r = ios.eval(f"return {{c: document.cookie, s: localStorage.getItem('{KEY}')}}")
    return r.get("c") or "", r.get("s")


def run(ios):
    steps.fresh_start(ios)
    token = ios.token("t28")
    steps.open_url(ios, SITE)
    ios.eval(f"document.cookie = '{COOKIE}={token}; max-age=3600; path=/'; "   # setup: stands in for a sign-in
             f"localStorage.setItem('{KEY}', '{token}'); return {{}}")
    ios.check("setup: the site is signed in and stored", site_data(ios) == (f"{COOKIE}={token}", token))
    steps.dismiss_address_bar(ios)

    ios.tap(steps.BROWSING_MENU[ios.device])
    ios.scroll_to("id=Browser.Menu.FireproofSite")
    ios.tap("id=Browser.Menu.FireproofSite")
    ios.expect_visible(f'contains="Fireproof {DOMAIN} to stay signed in?" nth=0')   # the alert and its title
    ios.shot("fireproof-alert")
    ios.tap('role=button label="Fireproof"')
    ios.expect_visible(f'contains="{DOMAIN} is now Fireproof" nth=0')

    steps.new_tab(ios)                                 # a site that isn't fireproofed
    steps.open_fixture(ios, ios.token("t28f"))
    steps.dismiss_address_bar(ios)
    ios.mark()
    steps.fire(ios)
    ios.exists("id=Browser.Fire.BurningOverlay", 5)
    ios.wait("id=Browser.Fire.BurningOverlay", "hidden", 180)
    steps.expect_tab_count(ios, 1, 10)
    ios.expect_wide_event("data-clearing", status="SUCCESS")

    steps.open_url(ios, SITE)
    ios.check("the fireproofed site kept its cookie and localStorage", site_data(ios) == (f"{COOKIE}={token}", token))
    ios.shot("fireproofed-site-after")
    steps.new_tab(ios)
    steps.open_fixture(ios, ios.token("t28g"))
    ios.expect_web_text("#stored", "empty")            # the fixture wasn't fireproofed: its localStorage went

    steps.dismiss_address_bar(ios)                     # Data Clearing lists it; the sheet's link avoids scrolling Settings
    ios.tap(steps.ids(ios)["fire"])
    ios.tap("id=Fire.Confirmation.Button.Settings")
    ios.expect_visible('role=button label="Fireproofed Sites, 1 site excluded from clearing"')
    ios.tap('role=button contains="Fireproofed Sites,"')
    ios.expect_visible(f'label="{DOMAIN}"')            # exact: on iPad the tab bar's tab also contains the domain
    ios.shot("fireproofed-sites")
    steps.close_settings(ios)
