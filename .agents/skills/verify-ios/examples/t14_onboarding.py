"""A returning user skips onboarding from the intro two ways and reaches the skip dialog
(onboarding-intro-returning, onboarding-intro-restore, onboarding-skip).

Entry points: the intro's "I've been here before" as a returning user, and the sync restore prompt's "Skip" as a
returning user shown that prompt. "Restore My Stuff" is not driven: with no preserved sync account the restore fails
silently, so it would prove nothing about a restore.
"""
from verify_ios import steps

INTRO = steps.ONBOARDING_INTRO
SKIP_DIALOG = 'contains="skip the other tips"'


def run(ios):
    steps.fresh_start(ios)
    ios.check("default start skips onboarding", not ios.exists(INTRO["returningUser"], 3)
              and not ios.exists(INTRO["returningUserRestore"], 1))

    steps.fresh_start(ios, onboarding="returningUser")
    ios.expect_visible('label="Let’s get started!"')
    ios.check("no restore prompt without forceRestorePromptEligible", not ios.exists(INTRO["returningUserRestore"], 1))
    ios.shot("intro-returning")
    ios.tap(INTRO["returningUser"])
    ios.expect_visible(SKIP_DIALOG, 15)
    ios.expect_visible('label="Start Browsing"', 10)
    ios.shot("skip-from-intro")

    steps.fresh_start(ios, onboarding="returningUserRestore")
    ios.expect_visible('label="Skip"')
    ios.check("restore prompt replaces the intro's skip button", not ios.exists(INTRO["returningUser"], 1))
    ios.shot("restore-prompt")
    ios.tap('label="Skip"')
    ios.expect_visible(SKIP_DIALOG, 15)
    ios.expect_visible('label="Start Browsing"', 10)
    ios.shot("skip-from-restore-prompt")
