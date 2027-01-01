"""A new user lands on the intro, and a returning user skips onboarding from the intro two ways and reaches the skip
dialog or the setup screen, whichever the experiment cohort shows (onboarding-intro-new, onboarding-intro-returning,
onboarding-intro-restore, onboarding-skip, onboarding-quick-setup).

Entry points: first launch as a new user; the intro's "I've been here before" as a returning user, and the sync
restore prompt's "Skip" as a returning user shown that prompt. "Restore My Stuff" is not driven: with no preserved
sync account the restore fails silently, so it would prove nothing about a restore.
"""
from verify_ios import steps

SKIP_DIALOG = 'contains="skip the other tips"'
SETUP_SCREEN = 'contains="Want to customize anything?"'
COHORT = "experiments.onboardingReinstallerQuickSetup"   # unset, the app picks a cohort at random
PROFILE = {COHORT: "control"}


def run(ios):
    INTRO = {start: steps.onboarding_intro(ios, start) for start in steps.ONBOARDING_INTRO}
    steps.fresh_start(ios)
    ios.check("default start skips onboarding", not ios.exists(INTRO["newUser"], 3)
              and not ios.exists(INTRO["returningUserRestore"], 1))

    steps.fresh_start(ios, onboarding="newUser")
    ios.expect_visible(INTRO["newUser"])
    ios.check("a new user can't skip from the intro", not ios.exists(INTRO["returningUser"], 1)
              and not ios.exists(INTRO["returningUserRestore"], 1))
    ios.shot("intro-new")

    steps.fresh_start(ios, onboarding="returningUser")
    ios.expect_visible(INTRO["newUser"])
    ios.check("no restore prompt without forceRestorePromptEligible", not ios.exists(INTRO["returningUserRestore"], 1))
    ios.shot("intro-returning")
    ios.tap(INTRO["returningUser"])
    ios.expect_visible(SKIP_DIALOG, 15)
    ios.expect_visible('role=button label="Start Browsing"', 10)
    ios.shot("skip-from-intro")

    steps.fresh_start(ios, onboarding="returningUserRestore")
    ios.expect_visible('role=button label="Skip"')
    ios.check("restore prompt replaces the intro's skip button", not ios.exists(INTRO["returningUser"], 1))
    ios.shot("restore-prompt")
    ios.tap('role=button label="Skip"')
    ios.expect_visible(SKIP_DIALOG, 15)
    ios.expect_visible('role=button label="Start Browsing"', 10)
    ios.shot("skip-from-restore-prompt")

    ios.profile[COHORT] = "treatment"
    for start, button in (("returningUserRestore", 'role=button label="Skip"'), ("returningUser", INTRO["returningUser"])):
        steps.fresh_start(ios, onboarding=start)
        ios.tap(button)
        ios.expect_visible(SETUP_SCREEN, 15)
        ios.expect_visible('role=button label="Start Browsing"', 10)
        ios.expect_visible('role=button contains="Set DuckDuckGo as default"')
        ios.check("the setup screen replaces the skip dialog", not ios.exists(SKIP_DIALOG, 1))
        ios.shot(f"setup-screen-{start}")
    ios.tap('role=button label="Start Browsing"')
    ios.expect_visible("id=searchEntry", 15)
    ios.shot("browser-after-setup-screen")
