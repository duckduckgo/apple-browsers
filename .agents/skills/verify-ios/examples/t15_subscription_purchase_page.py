"""Subscription, signed out (checked first), on staging: Settings > DuckDuckGo Subscription opens the purchase
page, whose offer agrees with the Settings button (a free trial or not); "I Have a Subscription" opens the restore
page with its two ways in, and "Get Started" opens the email activation page. Sub-features:
subscription-settings-entry, subscription-purchase-page, subscription-restore-page, subscription-restore-email."""
from verify_ios import steps

DEVICES = ["iphone", "ipad"]
LIVE = ["duckduckgo.com"]
# Promos that could cover Settings at launch, and the campaign and paywall variants that change the button and page.
FLAGS = {
    "privacyProOnboardingPromotion": False,
    "subscriptionPromoForExistingUsers": False,
    "subscriptionPromoForReinstallers": False,
    "winBackOffer": False,
    "blackFridayCampaign": False,
    "performanceOptimizedPaywalls": False,
}

TRY_FREE = 'role=button label="Try Free"'
SUBSCRIBE = 'role=button label="Subscribe to DuckDuckGo"'
RESTORE_ROW = 'role=button label="I Have a Subscription" nth=0'


def expect_signed_out(ios):
    """Settings > All debug options > Subscription > Validate Token: with no account signed in the app has no token and
    answers "No token available"; token details, any other error, or no answer fails the run. Ends with Settings
    closed."""
    ios.scroll_to('label="All debug options"')
    ios.tap('role=button label="All debug options"')
    ios.scroll_to('role=button label="Subscription"')
    ios.tap('role=button label="Subscription"')
    ios.scroll_to('label="Validate Token"')
    ios.tap('label="Validate Token"')
    ios.wait("role=alert", "exists", 10)
    ios.check("no subscription account is signed in", ios.exists('label="No token available"'))
    ios.shot("signed-out")
    ios.tap('role=button label="OK"')
    ios.tap("id=BackButton")
    steps.close_settings(ios)


def run(ios):
    steps.fresh_start(ios)
    ios.note("entry point: Settings > DuckDuckGo Subscription; environment: staging (debug build); signed out")

    steps.open_settings(ios)
    expect_signed_out(ios)
    steps.open_settings(ios)
    ios.scroll_to('contains="I Have a Subscription"')
    ios.check("Settings shows the subscription section",
              ios.exists('label="Secure your Wi-Fi, and chat privately with advanced AI models"'))
    trial = ios.exists(TRY_FREE)
    ios.check("Settings offers the subscription", trial or ios.exists(SUBSCRIBE))
    ios.note(f"Settings button: {'Try Free' if trial else 'Subscribe to DuckDuckGo'}")
    ios.shot("settings-subscription")

    ios.mark()
    ios.tap(TRY_FREE if trial else SUBSCRIBE)
    ios.expect_pixel(f"m_subscription_settings_subscription_click_ios_{ios.form_factor}")
    ios.expect_pixel(f"m_privacy-pro_offer_screen_impression_ios_{ios.form_factor}",
                     params={"origin": "funnel_appsettings_ios"})
    ios.wait('label="A VPN to secure your Wi-Fi & personal info" nth=0', "exists", 30)
    ios.check("the page is titled DuckDuckGo Subscription", ios.exists('label="DuckDuckGo Subscription" nth=0'))
    ios.check("the staging page did not show Something Went Wrong",
              not ios.exists('label="Something Went Wrong" nth=0', 1))
    # Without a trial the page offers its plans ("See Plans") instead of the trial.
    if trial:
        ios.check("the page offers the free trial, as Settings does", ios.exists('label="Try For Free" nth=0', 10))
    else:
        ios.check("the page offers its plans, as Settings does", ios.exists('label="See Plans" nth=0', 10))
        ios.check("the page offers no free trial, as Settings doesn't", not ios.exists('label="Try For Free" nth=0', 1))
    ios.shot("purchase-page")

    ios.tap("id=BackButton")
    ios.scroll_to('contains="I Have a Subscription"')
    ios.mark()
    ios.tap(RESTORE_ROW)
    ios.expect_pixel(f"m_privacy-pro_app-settings_restore-purchase_click_ios_{ios.form_factor}")
    ios.expect_visible('label="Add your DuckDuckGo subscription to this device"')
    ios.expect_visible('label="Add via email address"')
    ios.expect_visible('role=button label="Get Started"')
    ios.expect_visible('label="Add via Apple Account"')
    ios.expect_visible('role=button label="Restore Purchase"')
    ios.shot("restore-page")

    ios.mark()
    ios.tap('role=button label="Get Started"')
    ios.expect_pixel(f"m_privacy-pro_activate-subscription_enter-email_click_c_ios_{ios.form_factor}")
    ios.wait('label="Do you already have the DuckDuckGo subscription on another device?" nth=0', "exists", 30)
    ios.expect_visible('role=button label="Yes"')
    ios.shot("email-activation-page")
