# Launch promos

When the app launches or comes back to the foreground, it can show one modal prompt: a rating request, a
subscription offer, the address bar choice, the default browser prompt, What's New or the cookie pop-up opt-in. The
app tries them in a fixed order and shows the first one that qualifies. After any of them, no other launch prompt
shows for 24 hours. Each prompt remembers the user's answer, so most show once or only after a long gap.

## Sub-features

- `launch-promo-order` the order prompts are tried in, the 24-hour gap between them, and the launches that skip them.
- `launch-promo-default-browser` "Let DuckDuckGo protect more of what you do online": Set As Default Browser, Don't
  Ask Again and close.
- `launch-promo-default-browser-inactive` "DuckDuckGo has protections other browsers don't." for a user back after a
  week away: Open Links With DuckDuckGo, Maybe Later and close.
- `launch-promo-win-back` "We want you back! Get 25% off." after a subscription lapses: See Offer, Not Now and close.
- `launch-promo-subscription` "Did you know?" about the subscription, for an existing user or a returning user who
  skipped onboarding: Learn More (or Try it free!), No thanks and close.
- `launch-promo-address-bar-picker` "Want easy access to private AI chat in the address bar?": Search only or Toggle
  between Search and Duck.ai, then Confirm.
- `launch-promo-whats-new` What's New, a list of cards from a remote message: close, the main button and each card.
- `launch-promo-cookie-opt-in` "Tired of cookie pop-ups …": the offered protection or "I'll keep …", then Confirm.
- `launch-promo-app-rating` the system's App Store review request, on a search page after enough days of use.

## How to get to it (user POV)

Every prompt comes up by itself, about a tenth of a second after a launch or a return to the app. The app tries the
prompts from top to bottom and shows the first that qualifies. Any shown prompt starts a 24-hour gap in which no
other launch prompt shows (`promptCooldownInterval`, in hours, in the remote `iOSBrowserConfig` settings). A remote message on the new-tab page also
blocks launch prompts for 24 hours. A launch from a link, widget, shortcut or notification shows none. A return
within 30 minutes of leaving shows none either (`skipPromosOnQuickReturn`).

Two prompts outside this table come first. While one shows, the table's prompts wait for the next return to the app,
and neither starts the 24-hour gap: the crash report sheet, when a report is waiting and the user hasn't chosen whether
to send them, then Apple's age request (flag `declaredAgeRange`, off by default).

| Prompt | Who gets it | Choices and what they do next time | iPhone | iPad |
| --- | --- | --- | --- | --- |
| App rating | Flag `appRatingPromptCoordination`. Searches on 3 separate days for the first request, 4 more for the second. At most 2 per install. Onboarding doesn't matter. | The launch only reserves the turn. The request happens on the next search results page: iOS decides whether to show its review sheet. Leaving without a search leaves the turn unused, and after 3 unused turns it waits for a search. | System sheet | System sheet |
| Win-back offer | Flag `winBackOffer`. A subscription that lapsed 3 days ago (5 seconds in a Debug build), no active one, offer not used. | See Offer opens Settings on the subscription page (`origin=funnel_applaunch_ios_winback`). Not Now and close dismiss it. Any answer, or a swipe down, uses it up for that lapse. | Sheet, 500 pt high | Same sheet |
| Subscription, skipped onboarding | Flags `subscriptionPromoForReinstallers` and `privacyProOnboardingPromotion`. Returning user (variant `ru`) who skipped onboarding, installed 7+ days ago, App Store products available. | Learn More, or Try it free! when a trial is available, opens Settings on the subscription page. No thanks, close and swipe down dismiss it. It never shows again, whatever the answer. Seeing either subscription prompt uses up both. | Sheet, 470 pt high | Sheet, 428 pt high |
| Subscription, existing user | Flags `subscriptionPromoForExistingUsers` and `privacyProOnboardingPromotion`. Installed 7+ days ago, no subscription, not in the row above. | Same as the row above (`origin=funnel_modal_ios__subscriptionnudge`). | Same | Same |
| Address bar picker | Flag `showAIChatAddressBarChoiceScreen`. Duck.ai on, installed 1+ day ago, the search/Duck.ai toggle never set, and Search only not chosen in onboarding. | Toggle between Search and Duck.ai (selected) turns the address bar toggle on and focuses the bar. Search only leaves it off. Confirm is the only way out, and it shows once. Its settings are in [Address bar](./address-bar.md). | Page sheet | Form sheet (iOS 26+) |
| Default browser | No flag. Not the default browser (iOS 18.3+ can tell; older iOS never shows it), installed 1+ day ago. Again after 4 more active days for a new or returning user, then every 14; an existing user goes straight to every 14. | Close: back after 4 more active days. Don't Ask Again: never again, either version. Set As Default Browser opens the app's page in the Settings app, and the prompt can come back. | Sheet, 541 pt high | Sheet, 514 pt high |
| Default browser, inactive user | No flag. Installed 28+ days ago and back after 7+ days without opening the app. Once per install. | Open Links With DuckDuckGo opens the Settings app. Maybe Later and close dismiss it. | Full screen | Full screen, card 542 pt wide |
| What's New | A remote message of type `cards_list` for the `modal` surface, matched by its rules. The app fetches it in the background and can show it on the same launch. | Close, a swipe down, the main button or a card dismiss it for good. The main button and cards run their action: a URL opens in a tab. It stays available under Settings > What's New. | Page sheet | Form sheet |
| Cookie pop-up opt-in | Flag `cookiePopupOptInDialog`. Installed 2+ days ago, "Accept cookies that can't be rejected" not already on. | With protection on: "Accept cookies that can't be rejected" (selected) turns that on, "I'll keep accepting them myself" changes nothing. With protection off: "Reject when possible or accept for me" (selected) turns both on, "I'll keep handling them myself" changes nothing. Confirm is the only way out and either answer ends it. Left unanswered (the app quit with it up), it comes back at a later launch, three showings at most. | Sheet | Form sheet, 480 × 744 |

Every prompt but the rating request and the subscription prompts needs onboarding finished. The existing-user
subscription prompt also shows during onboarding while no onboarding tip is on screen. A prompt shows over the
new-tab page or the current tab.

Out of scope here: first-run onboarding ([Onboarding](./onboarding.md)), sync promos inside lists ([Sync &
Backup](./sync.md)), the subscription purchase page the subscription prompts lead to (the subscription map), and the
address bar settings the picker changes ([Address bar](./address-bar.md)).

## Driving it with verify-ios

Preconditions:

- **One prompt per proof.** Pin `FLAGS = steps.promo_flags("<promo>")`: every promo flag off but the one proved
  (keys in `steps.PROMO_FLAG`), and `skipPromosOnQuickReturn` off so a relaunch isn't a quick return. The default
  browser prompt and What's New have no flag: an install younger than a day and no remote message keep them away.
- **Install age.** `PROFILE = {"debug.daysSinceInstall": n}`: 1 for the default browser prompt (`t20` uses 30), 3 for
  the cookie opt-in (2 is the minimum), 8 for the subscription prompts, 30 for the inactive-user prompt. Start with
  `steps.promo_start(ios)`, not `fresh_start`: it installs as new (no age yet, so no prompt), then puts the age back for
  the next launch. Then `ios.mark()` and `steps.relaunch_for_prompt(ios, prompt)`, which relaunches with the age and, if
  the install's first statistics request reset the install date, relaunches once more. The prompt's pixels then count.
- **Capture conditions.** `promo_start` and `fresh_start` restore the default text size, appearance and orientation,
  so an `ios.text_size(...)` set before them is lost. Set capture conditions after them and after the Debug steps,
  right before `relaunch_for_prompt`. For the address bar picker, set them while the Debug screen is open.
- **Past the 24-hour gap.** `steps.reset_modal_cooldown(ios)` presses Debug > Prompt Coordination > Reset Modal Cooldown
  (Debug Only) and checks Last Modal Appearance reads "Never". A reinstall resets it too. A proof that chains prompts
  resets it before each relaunch. To drop the gap for a whole proof, serve a privacy configuration with it set to 0
  hours instead (see "A served privacy configuration" in [shared steps](./shared-steps.md)): `CONFIG =
  steps.embedded_privacy_config()`, `CONFIG["features"]["iOSBrowserConfig"]["settings"]["promptCooldownInterval"] = 0`,
  and `"internalUser": True, "privacyConfigURL": steps.serve("privacy-config.json", CONFIG)` in `PROFILE`. This also
  works while a prompt covers the Debug menu.
- **Debug screens.** `steps.open_debug_screen(ios, title)` holds the browsing menu, filters the Debug list and opens
  the row; `steps.close_debug(ios)` returns to the browser; `steps.debug_action(ios, title, button)` does both around
  one button.
- **Absence.** A prompt shows a moment after launch: prove it doesn't with `steps.expect_no_prompt(ios, prompt)`,
  which waits, never with an immediate `expect_hidden`.

### Steps

- **Default browser.** `examples/t20_launch_promos.py`: aged install, the prompt, Don't Ask Again, four more active
  days, the cooldown reset, no prompt. Without those days no prompt shows after Close either, so it proves nothing.
  Close is the sheet's only button without a label (`role=button label=""`). After close, Debug > Default Browser Prompt
  reads "Next Modal Will Show After 4 Active Days …": press Increment Number of Active Days four times, reset the
  cooldown and relaunch for the second prompt (`numberOfModalsShown` 2). Reset Prompts and Today's Date brings back the
  first. Set As Default Browser opens the Settings app: relaunch to come back.
- **Inactive user.** `promo_flags()` (no argument: the prompt has no flag), age 30, `promo_start`. Debug > Default
  Browser Prompt: Reset Prompts and Today's Date, then the date button (`"Dec 17, 2026"` style) and a day ten days on
  (the screen's date runs an hour ahead, so after 11 pm it shows tomorrow; `contains="Sunday, December 27"`; Next Month
  when it crosses a month). The calendar stays open as a popover on both: tap the hittable `PopoverDismissRegion`. Check
  "Current Date: …", reset the cooldown and relaunch with `debug.daysSinceInstall` 30.
- **Win-back.** `promo_flags("win-back")`, no age. Debug > Win-back Offer: Reset Win-back Offer, then Simulate Churn.
  Wait 6 s, reset the cooldown, relaunch: `contains="We want you back"`. See Offer opens `label="DuckDuckGo
  Subscription"` in Settings (`LIVE = ["duckduckgo.com"]`). Repeat the Debug steps before each answer.
- **Subscription.** `promo_flags("subscription-existing-user", "subscription-skipped-onboarding")` plus
  `privacyProOnboardingPromotion`, age 8. Existing user: `promo_start`. Skipped onboarding: `fresh_start(ios,
  onboarding="returningUser")`, "I’ve been here before", Start Browsing. An experiment picks the screen in between:
  `"experiments.onboardingReinstallerQuickSetup": "control"` in `PROFILE` gives the skip dialog, `"treatment"` the "Want
  to customize anything?" setup screen; `FLAGS` doesn't pin it. Start Browsing on either counts as skipping onboarding.
  The sheet is `id=subscriptionPromoSheet`, close `id=subscriptionPromoCloseButton`. The CTA lands on `label="DuckDuckGo
  Subscription"`. It shows once per install: reinstall for each answer.
- **Address bar picker.** Not at launch (see Not driven). Debug > Duck.ai Toggle Prompt > Show New Duck.ai Toggle
  Prompt shows it. Tap `role=button contains="Toggle between"` or `label="Search only"`, wait for Confirm to be
  visible (on iPad it sits over the Debug popover), Confirm. Proof: focusing the address bar shows
  `id=AddressBar.Button.DuckAI` (iPhone) or `id=Browser.OmniBar.Button.ModeToggle.AIChat` (iPad) only after the toggle
  choice. This path neither marks it shown nor focuses the bar.
- **What's New.** Serve a remote message and point the app at it: `PROFILE = {"internalUser": True,
  "debug.configURLs.remoteMessagingConfig": steps.serve("remote-messaging.json", CONFIG)}`. `CONFIG` has `version: 1`,
  `rules: []` and one entry in `messages` with `id`, `surfaces: ["modal"]` and `content`. In `content` set `messageType:
  "cards_list"`, `titleText`, `descriptionText: ""`, `listItems`, `primaryActionText` and `primaryAction`; give each
  `two_line_list_item` an `id`, `titleText` and, for a tappable card, a `primaryAction`. Start from the first message in
  `SharedPackages/BrowserServicesKit/Tests/RemoteMessagingTests/Resources/remote-messaging-config-cards-list-items.json`
  and use `url_in_context` actions with fixture URLs (`http://127.0.0.1:{env.fixture_port()}/index.html?token=…`). It
  usually shows on the install launch, before `promo_start` returns: call `ios.mark()` before `promo_start` so its
  pixels count, check `ios.exists(prompt, 2)`, set capture conditions while it is up, and only if it isn't up call
  `relaunch_for_prompt(..., tries=3)`. Close is `role=button label="Close 24"`. On iPhone a swipe down on the title or
  close button doesn't move the sheet: swipe on `id=_TtGC7SwiftUI19UIHosting`, then with no locator. Some installs
  ignore every swipe: reinstall and try again before calling it a bug. On iPad it is a form sheet: tap outside it, the
  hittable `id=PopoverDismissRegion`, instead. A dismissed message never comes back: reinstall for each answer.
- **Cookie opt-in.** `promo_flags("cookie-opt-in")`, age 3. The default browser prompt comes first: Don't Ask Again,
  reset the cooldown, relaunch for `contains="Tired of cookie pop-ups"`. Options are text rows: tap
  `contains="Accept cookies that"` etc., then Confirm. Check Settings > `contains="Cookie Pop-Up Protection"`: the
  switches `role=switch label="Reject optional cookies"` and `label="Accept cookies that can’t be rejected"`. For the
  "protection off" version, switch off Reject optional cookies there before the prompt. For a repeat showing, serve
  the 0-hour gap, leave the opt-in unanswered and `ios.launch()`: the next launch shows it again
  (`cookie_popup_opt_in_shown_repeat`), the third too, and the fourth shows nothing. For the layout alone, Debug >
  CPM > Show opt-in dialog presents it directly; Confirm applies the choice, but this path skips eligibility, records
  no showing or confirmation, and fires no launch-prompt or opt-in pixels.

Pixels (all `_ios_phone` / `_ios_tablet`; every shown prompt also fires `m_prompt_exposure`, `m_prompt_gap` and
`m_prompt_shown` with its `prompt_id`):

| Prompt | `prompt_id` | Shown | Choices |
| --- | --- | --- | --- |
| Default browser | `additional_default_browser_prompts` | `m_set-as-default-prompt_modal-shown` (`numberOfModalsShown`) | `…_modal-closed-button-action`, `…_modal-do-not-ask-again-button-action`, `…_modal-set-as-default-browser-button-action` |
| Inactive user | `re_engagement_prompt` | `m_set-as-default-prompt_inactive-user-modal-shown` | `…_inactive-user_modal-closed-button-action` (close and Maybe Later), `…_inactive-user_modal-set-as-default-browser-button-action` |
| Win-back | `subscription_win_back_offer` | `m_privacy-pro_winback_launch_prompt_shown` | `…_clicked`, `…_dismissed` (not on a swipe down) |
| Subscription | `subscription_promo_modal` | `m_privacy-pro_existing_user_promotion_impression` or `m_privacy-pro_skipped_onboarding_promotion_impression` (`ru`, `free_trial`) | `…_tap`, `…_dismiss` (No thanks, close, swipe down) |
| Address bar picker | `new_address_bar_picker` | `m_aichat_new_address_bar_picker_v2_displayed_daily` / `_count` | `…_confirmed_daily` / `_count` (`selection` `search_and_ai` or `search_only`) |
| What's New | `remote_message_modal` | `m_remote_message_shown`, `…_shown_unique`, `…_card_shown` | `…_dismissed` (`dismiss_type`), `…_primary_action_clicked`, `…_card_clicked` |
| Cookie opt-in | `cookie_popup_opt_in` | `cookie_popup_opt_in_shown_first`, then `…_shown_repeat` (`autoconsent_enabled`) | `cookie_popup_opt_in_option_confirmed` (`cookie_popup_preference`) |
| App rating | `app_rating_prompt` | `app-rating-prompt_requested` (`request` first or second) | none: iOS owns the sheet |

### Live coverage

- **Both devices, iOS 27.2.** Every choice below was driven by a proof that checked the screen it led to, what the
  next launch showed, and every pixel in the table above.
  - Default browser: close, then a second prompt four active days later (`numberOfModalsShown` 2) answered with
    Don't Ask Again, then no prompt even four more days on; Set As Default Browser opened the Settings app.
    `t20` is the short version.
  - Inactive user: Maybe Later, close and Open Links With DuckDuckGo, each on a date ten days on.
  - Win-back: Not Now (and no offer on the next launch), close, a swipe down (no pixel) and See Offer.
  - Subscription: No thanks, close, a swipe down and the CTA, for both the existing user and the returning user who
    skipped onboarding. The CTA read Learn More on both.
  - What's New: close dismissed it; the main button and a card each closed it and opened their fixture URL; the iPhone
    swipe down and the iPad tap outside the sheet both report `dismiss_type` `pull_down`. After close, no prompt next
    launch.
  - Cookie opt-in: both choices in both versions, each checked in Settings > Cookie Pop-Up Protection, and no
    prompt on the next launch. Left unanswered with a 0-hour gap, it showed again on the next two launches
    (`shown_repeat`) and not on the fourth.
  - App rating: on a new install a search fired neither `app-rating-prompt_requested` nor `m_prompt_shown`.
  - The 24-hour gap: Reset Modal Cooldown set Last Modal Appearance to "Never", and the next launch showed the next
    prompt in line (the cookie opt-in after the default browser prompt). Launching without the reset wasn't tested.
- **iPhone, default text size.** The address bar picker from the Debug menu: Toggle between Search and Duck.ai, then
  Confirm, shows the address bar's Duck.ai toggle; Search only, then Confirm, doesn't.
- **iPad.** The address bar picker from the Debug menu opens over the Debug popover and both choices select.

### Not driven

- **The address bar picker at launch.** verify-ios launches the app in UI-test mode, where the picker never shows
  (see Gotchas). Its choices were driven from the Debug menu.
- **The address bar picker's Confirm on iPad and at larger text sizes on iPhone.** The driver reports Confirm as not
  hittable on iPad at every text size and on iPhone at XXXL and AX5, even after scrolling, though it is on screen and
  enabled. Selecting both options was driven; Confirm only on iPhone at the default text size.
- **The App Store review sheet.** It needs searches on 3 separate days and no Debug option or launch key sets usage
  days. Whether iOS shows its sheet is the system's call, not the app's.
- **Try it free! on the subscription prompt.** Both segments read Learn More on the simulator, though their
  impression pixel reported `free_trial=true`: the button text is read when the sheet is built, before the trial
  check settles. No setting makes the check settle first.
- **The win-back offer from a real lapse.** It needs a subscription that ended; the Debug menu's Simulate Churn
  stands in for it. See Offer's subscription page is in the subscription map.

## Gotchas

- **verify-ios launches never show the address bar picker.** Every launch passes `isRunningUITests`, and the picker
  refuses to show in UI-test mode; `app.log` says "Address Bar Picker Does Not Need To Be Displayed". Drive its
  choices from the Debug menu.
- **An aged install can show a prompt on its very first launch**, over the address bar `fresh_start` would dismiss.
  Use `promo_start`.
- **The first statistics request resets the install date** to today. Debug > Default Browser Prompt shows
  "Installation Date". `relaunch_for_prompt` relaunches with the profile, which sets the age again.
- **Prompts outrank each other.** An aged install meets several at once: the subscription prompt (7+ days) hides the
  default browser prompt, which hides the cookie opt-in. Turn off the flags you don't prove; the default browser
  prompt has none, so answer it with Don't Ask Again.
- **Unlabelled close buttons.** The default browser prompts and the win-back offer close with an icon button that has
  no label (`role=button label=""`, the only one). What's New's is `label="Close 24"`.
- **Debug list Filter.** Pinned Debug screens appear twice in the list, so open rows through the Filter. Back from a
  screen keeps the filter: iPhone cancels it with the search field's `close` before `Debug.Close`; iPad ignores
  `Debug.Close` then and closes by tapping outside the popover. `steps.close_debug` handles both.
- **The win-back offer has no swipe-down pixel.** Swiping it away fires nothing, though it is used up.
