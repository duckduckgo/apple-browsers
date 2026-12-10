# DuckDuckGo Subscription

A signed-out user meets the paid DuckDuckGo subscription (VPN, advanced Duck.ai models, Personal Information Removal,
Identity Theft Restoration) in Settings, the browsing menu, Duck.ai and launch promos. Each entry point opens the
purchase page, a DuckDuckGo web page inside Settings that lists the plans and offers a free trial when the Apple
account is eligible. "I Have a Subscription" opens the restore page, which adds an existing subscription to this
device by email or from the Apple account. Subscribers manage the subscription in Settings and use the paid
features; none of that can be proved yet (see Sub-features).

## Sub-features

Signed out. "Driven" means a live run on that device reached it and read the result.

- `subscription-settings-entry` Settings, section "DuckDuckGo Subscription": "Secure your Wi-Fi, and chat privately
  with advanced AI models", a subtitle listing what subscribers get, the button and "I Have a Subscription". The
  button reads "Try Free" when the Apple account can start a trial, "Subscribe to DuckDuckGo" when it can't, or the
  campaign text while `blackFridayCampaign` is on ("Save 40% on First Year" with the default discount, driven on
  both). The section shows only while the App Store offers products. Driven on both.
- `subscription-purchase-page` the purchase page, titled "DuckDuckGo Subscription": "A VPN to secure your Wi-Fi &
  personal info", the feature list, "ALSO INCLUDES" and "Try For Free" when a trial is on offer. Driven on both.
- `subscription-restore-page` "I Have a Subscription": "Add your DuckDuckGo subscription to this device", with "Add
  via email address" ("Get Started") and "Add via Apple Account" ("Restore Purchase"). Driven on both.
- `subscription-restore-email` "Get Started" opens the email activation page ("Do you already have the DuckDuckGo
  subscription on another device?", Yes / No / I'm not sure). Driven on both; the rest of the email flow needs a
  subscribed account and is blocked like the signed-in states below.
- `subscription-restore-apple` "Restore Purchase" looks up the Apple account's purchases. In the simulator, with no
  Apple account, the page shows "Restoring subscription..." and iOS answers with its "Sign in to Apple Account" sheet
  (`app=springboard`). Nothing past that sheet can be driven. Driven on both.
- `subscription-url-intercept` typing `duckduckgo.com/pro` (or `/subscriptions`) in the address bar opens the
  purchase page in Settings instead of a web page. Driven on both.
- `subscription-menu-vpn` the browsing menu's "VPN" item ("VPN, Try for Free" with the trial badge) opens the purchase
  page. It needs `vpnMenuItem`, off by default. Driven on both.
- `subscription-duckai-upsell` Duck.ai on the free plan shows "Free Plan · Upgrade" in the chat header; "Upgrade"
  opens the purchase page (`origin=funnel_duckai_ios__freelabel`); on iPad it first opens the page's own upgrade
  dialog, whose "Try for Free" opens the purchase page with the same origin. Driven on both. Choosing a paid model
  (marked with "…" on iPhone, "PRO" on iPad) opens it too: not driven, see Gotchas.
- `subscription-existing-user-promo` the "Did you know?" launch sheet on an install at least 7 days old: "DuckDuckGo
  also has an optional paid subscription, with a secure VPN and advanced, private AI.", "Try it free!" or "Learn
  More", and "No thanks". The CTA opens the purchase page (`origin=funnel_modal_ios__subscriptionnudge`). Shown once
  per install. Needs `subscriptionPromoForExistingUsers` and `privacyProOnboardingPromotion`. Driven on both, with
  the flag transitions below. Both runs showed "Learn More" while Settings offered "Try Free" (see Gotchas).
- `subscription-reinstaller-promo` the launch sheet for returning users who skipped onboarding
  (`subscriptionPromoForReinstallers` and `privacyProOnboardingPromotion`). Not driven: no proof can be a returning
  user (see Gotchas).
- `subscription-onboarding-promo` the onboarding paywall and the new-tab dialog that offers the subscription after
  onboarding. Not driven: proofs start with onboarding skipped.
- `subscription-win-back` after a subscription lapses (`winBackOffer`): the "We want you back! Get 25% off." launch
  sheet ("See Offer", "Not Now"); "See Offer" opens the purchase page (`origin=funnel_applaunch_ios_winback`). While
  the offer runs, the Settings section reads "Resubscribe and Save 25%" ("See Offer") instead of "Try Free". Driven
  on iPad with the churn simulated (see Driving); not on iPhone, see Gotchas.
- `subscription-debug-overrides` Settings > All debug options > Subscription: "Load no products" hides the Settings
  section; "Region override for App Store Sandbox" (None, USA, Rest of World) switches the store. With Rest of World
  the Settings subtitle drops Personal Information Removal ("Subscribers get our VPN, advanced AI models in Duck.ai,
  and Identity Theft Restoration.") and the purchase page shows "+2 more premium features" and "See Plans" instead
  of "Try For Free". Driven on both.

Blocked until staging test accounts exist ([tracked here](https://app.asana.com/0/0/1221100201197327/f)): no proof
can start signed in, and the purchase itself can't be completed in the simulator (see Gotchas). These are listed so a
change to them is not reported as verified:

- `subscription-signed-in-settings` the subscription settings page: plan, renewal, manage and plan change.
- `subscription-entitlements` VPN, Personal Information Removal, Identity Theft Restoration and paid Duck.ai models
  for a subscriber.
- `subscription-sign-out` sign out and "Remove from This Device".
- `subscription-cancellation` the cancellation flow (`subscriptionCancellationFlow`).
- `subscription-expiration-reminder` the free-trial expiration reminder notification.
- `subscription-purchase` completing a purchase or a trial, and what follows it.

## How to get to it (user POV)

- **Settings.** Browsing menu (`Browser.Toolbar.Button.Menu` on iPhone, `Browser.OmniBar.Button.BrowsingMenu` on
  iPad), Settings, then scroll to "I Have a Subscription". The button and "I Have a Subscription" have no id; each
  matches twice (pick `nth=0`). Driven on both.
- **Address bar.** `duckduckgo.com/pro`, `/pro/plans`, `/subscriptions` and `/subscriptions/plans` open the purchase
  or plans page in Settings while the App Store offers products. Driven on both with `/pro`.
- **Browsing menu "VPN".** With `vpnMenuItem` on, the menu's privacy group has "VPN, Try for Free" (or "VPN" when no
  trial is on offer). It sits below the first screen of the menu sheet: `scroll_to` it. Driven on both.
- **Duck.ai.** `steps.open_duckai_new_chat`, then the chat header's "Upgrade" (`label="Upgrade" nth=0` on iPhone;
  on iPad the page's own `label="Free Plan ⸱ Upgrade"`). A paid model in the model picker
  (`AIChat.Toolbar.Button.ModelChip` on iPhone; on iPad the page's picker, labelled with the current model such as
  "6 Luna") or a paid reasoning level, and the usage-limit card, lead to the purchase page too.
- **Launch promos.** The "Did you know?" sheet (`subscriptionPromoSheet`, close `subscriptionPromoCloseButton`), the
  reinstaller sheet and the win-back sheet appear at launch. Other launch prompts share a 24 hour cooldown with them
  (see Gotchas).
- **Not entry points to the purchase page here:** "Personal Information Removal" / "Start Free Scan" in Settings opens
  the free scan of Personal Information Removal ("In progress"), not the purchase page (driven on both); the VPN
  "access revoked" alert needs a lapsed subscriber.

## Driving it with verify-ios

Preconditions:

- **Staging, signed out.** Debug builds use the staging subscription backend and the simulator's sandbox App Store;
  `fresh_start` leaves the app signed out. Declare `LIVE = ["duckduckgo.com"]` (the purchase and restore pages load
  from it). A page that fails to load is environment, not a product bug.
- **Products.** The simulator's App Store offers the staging products (six, USA storefront) a few seconds after
  launch; until then the Settings section is missing. Wait for it with `scroll_to`.
- **Pin the flags.** Launch promos and campaigns change what Settings and the page show. Pin them off unless they are
  the behavior under test: `privacyProOnboardingPromotion`, `subscriptionPromoForExistingUsers`,
  `subscriptionPromoForReinstallers`, `winBackOffer`, `blackFridayCampaign`, `performanceOptimizedPaywalls`. All take
  local overrides, so `FLAGS` sets them.
- `steps.fresh_start(ios)`.

Steps:

- **Open the purchase page.** `steps.open_settings`, `scroll_to('contains="I Have a Subscription"')`, read which
  button shows (`role=button label="Try Free"` or `label="Subscribe to DuckDuckGo"`), `mark()`, tap it. Proof: the
  pixels `m_subscription_settings_subscription_click` and `m_privacy-pro_offer_screen_impression` with
  `origin=funnel_appsettings_ios`, and the page text `label="A VPN to secure your Wi-Fi & personal info" nth=0`
  (the page's labels can appear twice). `m_subscription_tier-options_success` fires when the page asks the app for
  the products, but not on every load: don't require it. Check the page offers "Try For
  Free" exactly when Settings said "Try Free".
- **Read the page.** The web channel can't read this page (`page_url()` and `eval()` return None, see Gotchas). Its
  text is in the native tree as labels: read it there, and use the pixels above as the second, independent read.
- **Leave it.** `id=BackButton` returns to Settings. After the address bar opened it, the back control is "Back to
  Settings"; `steps.close_settings` closes Settings from either.
- **Restore page.** From Settings, `mark()`, tap `role=button label="I Have a Subscription" nth=0`. Proof:
  `m_privacy-pro_app-settings_restore-purchase_click`, and the labels "Add your DuckDuckGo subscription to this
  device", "Add via email address", "Add via Apple Account" with the buttons "Get Started" and "Restore Purchase".
- **Email activation.** `mark()`, tap "Get Started". Proof: `m_privacy-pro_activate-subscription_enter-email_click`
  fires as a daily and count pixel (`..._click_d_ios_*` and `..._click_c_ios_*`), and the page asks "Do you already
  have the DuckDuckGo subscription on another device?". The page's back control is labelled "Back" with no id.
- **Address bar.** `ios.tap("id=searchEntry")`, `ios.type("id=searchEntry", "duckduckgo.com/pro", submit=True)`. Use
  `ios.type` with the locator: on iPad typing into the focused field with `"-"` does nothing. `steps.open_url` can't
  be used: the tab's URL never changes. Proof: the purchase page opens in Settings and
  `m_privacy-pro_offer_screen_impression` fires without an origin.
- **Menu VPN.** `FLAGS = {"vpnMenuItem": True}`. Open the browsing menu, `scroll_to('contains="VPN"')`, tap it. Proof:
  `m_subscription_appmenu_impression` when the menu opens, `m_subscription_appmenu_subscription_click` on tap, and
  `m_privacy-pro_offer_screen_impression` with `origin=funnel_appmenu_ios`.
- **Debug overrides.** Settings > All debug options > Subscription. They apply only to internal users, and a proof
  can be internal only with a served privacy configuration:

  ```python
  CONFIG = steps.embedded_privacy_config()
  PROFILE = {"internalUser": True, "privacyConfigURL": steps.serve("privacy-config.json", CONFIG)}
  ```

  "Load no products" is a switch (`role=switch nth=0` on that screen). The region menu is the button showing the
  current value (`role=button label="None"`), then the menu item (`label="Rest of World" nth=0`). No launch profile
  key sets either.
- **Simulated churn (win-back).** Settings > All debug options > "Win-back Offer" (`role=button label="Win-back Offer"
  nth=0`), then "Jump to First Day (3 days after churn)". Then `ios.launch()` straight away; that screen's back
  navigation differs between devices.
- **Signed out.** `fresh_start` reinstalls, so the app starts signed out; check it rather than assume it. Settings >
  All debug options > Subscription > "Validate Token" answers with the alert "Error Validating Token", message "No
  token available", when no account is signed in (its "Not authenticated" alert is not what shows). Token details or
  any other message means signed in or broken: fail the run. t14 does this first.

Flag and override transitions (driven in one run with `ios.flags` changes and `ios.launch()`, which keeps app state):

- Flags are read when the feature decides, but launch promos decide once per launch: change `ios.flags` and
  relaunch with `ios.launch()`. Reset the prompt cooldown before each relaunch (see Gotchas).
- Win-back, after "Jump to First Day": on, the sheet shows at the next launch and Settings shows "Resubscribe and
  Save 25%"; on to off (relaunch), Settings shows "Try Free" again; off to on (relaunch), "Resubscribe and Save 25%"
  is back and the sheet does not show again (it shows once per offer). Driven on iPad.
- "Did you know?" (both flags together), on an aged install: off from the start, no sheet; off to on, the sheet
  shows on the next launch, and its CTA fires `m_privacy-pro_existing_user_promotion_tap` then the purchase page;
  on to off, no sheet; off to on again, no sheet, because it shows once per install. Driven on both. An install
  younger than 7 days never gets it (from the code; not driven).
- "Load no products" on: the Settings section disappears as soon as Settings is shown again, no relaunch needed, and
  stays gone after a relaunch. Off again: the section stays gone until the next launch, which loads the products
  again. Driven on both.
- Region override: the store is read when the products load, at launch. Change it, then `ios.launch()`; the app log
  then says "fetched 6 products for POL" (Rest of World) or "for USA". Driven on iPad: None, Rest of World,
  relaunch, None, relaunch, with the subtitle and the logged store following each relaunch; on iPhone: Rest of World
  and a relaunch.

`examples/t14_subscription_purchase_page.py` is the worked proof: Settings, the purchase page with its offer read
twice, the restore page and the email activation page, on iPhone and iPad. Rerun it after changing this map.

## Gotchas

- **"Something Went Wrong".** The purchase page sometimes replaces its content with the alert "Something Went Wrong",
  "We’re having trouble connecting. Please try again later." (seen on both devices, in about one run in four, after
  the page had loaded). That is the staging backend or the network: report it as environment and rerun. t14 checks
  for it by name, so the failure says so.
- **No purchase in the simulator.** The simulator has no App Store sandbox account, so "Try For Free" and the plan
  buttons can't complete a purchase or a trial, and nothing in a proof should try. Prove up to the purchase page and
  record the purchase with `ios.unverified`.
- **The web channel doesn't reach Settings' web views.** The purchase, restore-by-email and plans pages run in a web
  view inside Settings, not in a tab, so `ios.page_url()` and `ios.eval()` return None there. Their text reaches the
  native tree as labels a moment after loading; on iPad "Try For Free" can be off screen (it exists but isn't
  hittable).
- **Duplicate matches.** The Settings button and "I Have a Subscription" each appear twice in the tree (the row and
  its button): use `nth=0` for taps; `exists` and `expect_visible` need a unique label, so check the subtitle instead.
- **Launch prompt cooldown.** The app shows at most one launch prompt per 24 hours. On an aged install "Set As
  Default Browser" usually comes first; answering it ("Don’t Ask Again") starts the cooldown, and the subscription
  promo doesn't show on the next launches. Settings > All debug options > "Reset Prompts Cooldown Period" clears it.
- **Aging the install.** `debug.daysSinceInstall` in `PROFILE` from the start makes `fresh_start` fail on iPhone: the
  default-browser prompt covers the address bar's dismiss control. Set it after `fresh_start`
  (`ios.profile["debug.daysSinceInstall"] = 8`), relaunch twice (the first statistics request resets the install
  date), answer the prompt, reset the cooldown, then relaunch.
- **Returning users.** Whether the install counts as a reinstall comes from items the app left in the keychain before
  the install. `prove` creates a fresh simulator, so every proof is a new user and the reinstaller promo can't be
  reached; no launch profile key sets it.
- **Duck.ai paid models can't be picked from the harness.** On iPhone the model menu opens over the keyboard and the
  paid rows (labels ending in "…") are not hittable; scrolling doesn't reach them. On iPad the page's own picker
  lists them disabled (labels ending in "PRO"). The model list comes from live Duck.ai and changes. On iPad, "Free
  Plan ⸱ Upgrade" opens the page's own dialog "Upgrade Duck.ai with a DuckDuckGo subscription" ("Try for Free", "I
  Have a Subscription"); tap `role=button label="Try for Free" nth=0` in it.
- **The "Win-back Offer" debug row doesn't open on iPhone** from the harness: both matches tap without navigating,
  so churn can't be simulated there. It opens on iPad.
- **"Learn More" on the launch sheet.** The "Did you know?" sheet picks "Try it free!" from the same trial check as
  Settings, yet it showed "Learn More" on both devices while Settings showed "Try Free". Likely the sheet is built at
  launch before the products load; inferred, not confirmed.
- **Pixels without the platform suffix in code.** Pixel names in code lack `_ios_phone` / `_ios_tablet`; add
  `ios.form_factor`. Daily-and-count pixels add `_d` and `_c` before it.
