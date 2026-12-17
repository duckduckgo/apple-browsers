"""An install older than a day gets the default browser prompt at launch on iPhone and iPad; Don't Ask Again closes it,
and once the 24-hour gap between launch prompts is reset, the next launch shows no prompt."""
from verify_ios import steps

FLAGS = steps.promo_flags()   # every other launch promo off, and no quick-return skip on relaunch
PROFILE = {"debug.daysSinceInstall": 30}

PROMPT = 'label="Let DuckDuckGo protect more of what you do online"'


def run(ios):
    sfx = f"_ios_{ios.form_factor}"
    steps.promo_start(ios)
    ios.mark()
    steps.relaunch_for_prompt(ios, PROMPT)
    ios.note(f"On {ios.device}, launch-promo-default-browser: the prompt shows on an aged install.")
    ios.shot("default-browser-prompt")
    ios.expect_pixel(f"m_set-as-default-prompt_modal-shown{sfx}", params={"numberOfModalsShown": "1"})
    ios.expect_pixel(f"m_prompt_shown{sfx}", params={"prompt_id": "additional_default_browser_prompts"})

    ios.tap('role=button label="Don’t Ask Again"')
    ios.expect_hidden(PROMPT, 10)
    ios.expect_pixel(f"m_set-as-default-prompt_modal-do-not-ask-again-button-action{sfx}")

    steps.reset_modal_cooldown(ios)
    ios.launch()
    steps.expect_no_prompt(ios, PROMPT)
    ios.shot("no-prompt-next-launch")
