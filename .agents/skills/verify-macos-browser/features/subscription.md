# Subscription: purchase and activation

A user without a DuckDuckGo subscription finds the offer in Settings, the More options menu, the address bar
(`duckduckgo.com/pro`), Duck.ai's paid models and several promos. Each one opens the subscription purchase page, a
duckduckgo.com web page, in a new tab. "I Have a Subscription" opens the activation page instead, where an existing
subscriber restores their subscription with their email. Everything a subscriber sees once signed in (the Subscription
Settings pane, VPN, Personal Information Removal, Identity Theft Restoration, paid Duck.ai models) is blocked here:
no proof can start signed in yet.

## Sub-features

- `subscription-settings-pane`: Settings shows the "Subscribe to DuckDuckGo" pane with the offer, the services
  available in the user's region and help links.
- `subscription-purchase-from-settings`: the pane's primary button opens the purchase page in a new tab.
- `subscription-purchase-from-menu`: More options → "DuckDuckGo Subscription" opens the purchase page in a new tab.
- `subscription-purchase-from-address`: typing `duckduckgo.com/pro` in the address bar lands on the purchase page.
- `subscription-purchase-page`: the purchase page loads against the staging backend and shows its offer.
- `subscription-activation`: "I Have a Subscription" opens the activation page in the open subscription tab, or in a
  new tab when none is open.
- `subscription-help-links`: the pane's "FAQs and Support" and "Privacy Policy and Terms of Service" open their pages.
- `subscription-duckai-upsell`: a paid model in Duck.ai's model picker in the address bar offers a subscription
  dialog, which opens the purchase or activation page.
- `subscription-promos`: the promos that lead to the purchase page: the Fire Window promo, the New Tab Page card, the
  VPN toolbar upsell and the onboarding upsell.
- `subscription-campaigns`: the win-back offer for former subscribers and the Black Friday discount change the
  pane's and menu's wording and the page they open.
- `subscription-stripe-purchase`: completing a purchase on the page with Stripe.
- `subscription-signed-in`: everything after sign-in: Subscription Settings, the services' panes and apps, plan
  changes, cancellation, expiry and removing the subscription from the device.

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/`). The purchase and activation pages are duckduckgo.com web
pages; their text ships apart from the browser. Debug builds use the Stripe purchase platform and the staging
environment, so every page URL carries `environment=staging`.

- `subscription-settings-pane`: Settings (cmd+,) → sidebar "Subscribe to DuckDuckGo"
  (`PreferencesSidebar.privacyProButton`); its address is `duck://settings/privacyPro`. The pane is titled
  "DuckDuckGo Subscription" (`LocalPackages/SubscriptionUI/.../PreferencesPurchaseSubscriptionView.swift`). Its
  services list depends on the region: in the US it lists VPN, Personal Information Removal, Duck.ai and Identity
  Theft Restoration; elsewhere it leaves out Personal Information Removal.
- `subscription-purchase-from-settings`: in the pane, the primary button. It reads "Try Free" when the user is
  eligible for the free trial, otherwise "Subscribe to DuckDuckGo" (and different wording under a campaign, see
  `subscription-campaigns`). It has no AX id: press it by title.
- `subscription-purchase-from-menu`: More options (`NavigationBarViewController.optionsButton`) → "DuckDuckGo
  Subscription" (`openSubscriptionPurchasePage:`), with a "TRY FOR FREE" badge when eligible. The badge isn't in the
  accessibility tree. Signed in, the same title is a submenu
  instead (`subscription-signed-in`).
- `subscription-purchase-from-address`: type `duckduckgo.com/pro` in the address bar, Return. The browser redirects
  it to the purchase page, `https://duckduckgo.com/subscriptions?environment=staging`, with no origin.
- `subscription-purchase-page`: reached from any entry point above. Its URL is
  `https://duckduckgo.com/subscriptions?environment=staging&origin=<funnel>`, where the origin names the entry point
  (`funnel_appsettings_macos` from Settings, `funnel_appmenu_macos` from the menu).
- `subscription-activation`: in the pane, "I Have a Subscription". It opens
  `https://duckduckgo.com/subscriptions/activation-flow?environment=staging`. The page moves itself on to
  `/subscriptions/activation-flow/this-device`, without the environment query, and asks "Do you already have
  the DuckDuckGo subscription on another device?" (Yes, No, I'm not sure). The Duck.ai upsell dialog
  has the same button. Debug → Subscription → "I Have a Subscription" also opens it.
- `subscription-help-links`: at the bottom of the pane, under "Need help with your DuckDuckGo subscription?":
  "FAQs and Support" (`https://duckduckgo.com/duckduckgo-help-pages/privacy-pro?origin=funnel_appsettings_macos`)
  and "Privacy Policy and Terms of Service".
- `subscription-duckai-upsell`: focus the address bar, switch to Duck.ai (shift+Return), open the model picker (the
  current model's name with a chevron), choose a model under the menu's "Try for Free" header. A dialog titled "Upgrade
  Duck.ai with a DuckDuckGo subscription" offers "Try for Free", "I Have a Subscription" and "Not Now". Needs
  `aiChatOmnibarSubscriptionUpsell` (on by default).
- `subscription-promos`:
  - Fire Window promo: open a Fire Window (shift+cmd+N). From the third visit it can show "Boost protection beyond
    the Fire Window" with "Try for Free". It waits 28 days after a dismissal and shows at most 4
    times in 28 days. Debug → "Fire Window Subscription Promo" resets its counters and dates.
  - New Tab Page card: a Next Steps card for users who can buy, never had a subscription and didn't dismiss it.
  - VPN toolbar upsell: only for new users, after onboarding, with the browser set as default, 10 minutes into the
    first launch.
  - Onboarding upsell: at the end of the contextual onboarding, "Try for free!".
- `subscription-campaigns`: the win-back offer (flag `winBackOffer`) shows "See Offer" in the pane and a "SAVE 25%"
  badge in the menu, for former subscribers only. The Black Friday campaign (flag `blackFridayCampaign`) shows "Save
  N% on First Year" in the pane; the discount comes from the remote configuration.
- `subscription-stripe-purchase`: on the purchase page, choose a plan and pay on Stripe's page.
- `subscription-signed-in`: Settings → "Subscription Settings", the VPN, Personal Information Removal and Identity
  Theft Restoration panes, More options → "DuckDuckGo Subscription" submenu, Debug → Subscription → "Remove
  Subscription From This Device". Tracked in https://app.asana.com/0/0/1221100201197327/f.

## Driving it

Preconditions:

- Signed out: no subscription on this device. On this Mac nothing is wiped, so check Settings shows "Subscribe to
  DuckDuckGo" first; if the Debug app holds a subscription, every signed-out sub-feature is unreachable.
- `LIVE = ["duckduckgo.com"]`: the purchase, activation and help pages are live duckduckgo.com pages, on the staging
  backend. Duck.ai upsell proofs add `duck.ai`.
- `AUTOMATION = True` for `url()`.
- Pin every flag the path reads. `t13_subscription_purchase_page` pins `winBackOffer` and `blackFridayCampaign` off so
  the pane's button reads "Try Free" or "Subscribe to DuckDuckGo". `freemiumDBP` can't be pinned: it has no local
  override.
- Debug → Subscription must be on Stripe and Staging, the Debug build's defaults. A choice saved there earlier
  survives launches and overrides them: with Production and App Store, the purchase page loads without
  `environment=staging` and "I Have a Subscription" takes the App Store path. A change needs a restart.

Per sub-feature:

- `subscription-settings-pane`: `key("cmd+,")`, `press("PreferencesSidebar.privacyProButton")`. Proof: `find` has
  an `AXButton` match for "I Have a Subscription" and "Try Free" (or the pane's other purchase title); closed menu
  items match the same titles, so other matches prove nothing. Wait for Settings on `PreferencesSidebar.scrollView`,
  not on a title. Worked proof: `examples/t13_subscription_purchase_page.py`. No XCUITest covers it.
- `subscription-purchase-from-settings`: from the pane, press "Try Free", or "Subscribe to DuckDuckGo" if the trial
  isn't offered. Proof: one more tab, `url()` contains `subscriptions`, `environment=staging` and
  `funnel_appsettings_macos`, and the pixel `m_mac_direct_subscription_settings_subscription_click` fires. Worked proof:
  `examples/t13_subscription_purchase_page.py`.
- `subscription-purchase-from-menu`: `click("NavigationBarViewController.optionsButton")`, then
  `click("openSubscriptionPurchasePage:")`. Proof: one more tab, `url()` contains `environment=staging` and
  `funnel_appmenu_macos`, and the pixel `m_mac_direct_subscription_appmenu_subscription_click` fires. Driven once by an
  exploration run. The menu's items are covered by `macOS/UnitTests/Menus/MoreOptionsMenuTests.swift`, not by an
  XCUITest.
- `subscription-purchase-from-address`: `key("cmd+t")`, type `duckduckgo.com/pro`, Return. Proof: `url()` contains
  `subscriptions` and `environment=staging`. Driven once by an exploration run.
- `subscription-purchase-page`: after any entry point. Proof: the page's heading ("Get a secure VPN + private,
  advanced AI. Try free for 7 days!" when this was written) read with `find`, and the URL is the staging purchase
  page. Read the offer, don't assert a fixed price:
  it varies by region and campaign. Worked proof: `examples/t13_subscription_purchase_page.py`.
- `subscription-activation`: back on the pane, press the "I Have a Subscription" button (pass the `nth=` of its
  `AXButton` match). Proof: `url()` contains `activation-flow` (the page drops `environment=staging` as it moves on),
  the tab count is unchanged, and `find` matches "on another device". Worked proof:
  `examples/t13_subscription_purchase_page.py`. Answering the page's questions and restoring with an email is blocked: it
  needs a staging subscriber's inbox.
- `subscription-help-links`: press "FAQs and Support". Proof: `url()` contains `duckduckgo-help-pages`. Driven once by
  an exploration run.
- `subscription-duckai-upsell`: `key("cmd+t")`, `click("AddressBarViewController.addressBarTextField")` (after
  cmd+T the New Tab Page's own box has focus, and shift+Return only switches the address bar), type a word,
  `key("shift+return")`. The bar switches to Duck.ai and shows the model picker as text with the current model's short
  name ("6 Luna" when this was written), with no AX id or label: click that text. The menu lists the free models, a
  disabled "Try for Free" header, then the paid ones with id `gatedModelSelected:`: `click("gatedModelSelected:",
  nth=0)`. The dialog "Upgrade Duck.ai with a DuckDuckGo subscription" shows "Try for Free", "I Have a Subscription" and
  "Not Now"; press "Try for Free". "I Have a Subscription" also matches menu items: pick the `AXButton` match.
  Proof: choosing the paid model fires `aichat_addressbar_gated_row_click` (with
  `origin=funnel_addressbar_macos__modelpicker`) and `m_mac_aichat_addressbar_subscription_upsell_shown`, but not
  `m_mac_aichat_addressbar_subscription_upsell_triggered`; that one fires when "Try for Free" routes to the purchase
  page. Then one more tab, and `url()` contains `featurePage=duckai`, `origin=funnel_addressbar_macos__modelpicker` and
  `environment=staging`. All three pixels are daily and count. Driven in a VM with `aiChatOmnibarSubscriptionUpsell`
  on. Off hides the upsell; not driven. The flag is read each time the picker opens,
  but a proof pins it before launch, so on → off and off → on in one run are blocked: the harness can't change a flag
  while the app runs.
- `subscription-promos`: the Fire Window promo is driven in a VM: open a Fire Window (shift+cmd+N) and close it
  (shift+cmd+W) twice; the third one shows "Boost protection beyond the Fire Window" with a "Try for Free" button (no
  "Learn More" in that run). On this Mac, reset its counters first from Debug → "Fire Window Subscription Promo"; a
  wiped VM needs no reset. Proof: `find` matches the heading, pressing "Try for Free" opens one more tab whose `url()`
  contains `origin=funnel_newtab_macos__firewindowvpn`, and pixels `m_mac_fire_window_subscription_promo_displayed`,
  `m_mac_fire_window_subscription_promo_viewed` and `m_mac_fire_window_subscription_promo_cta_actioned` fired. That URL
  had no `environment=staging`, unlike the other entry points. The New Tab Page card depends on dismissals stored on
  this Mac; the VPN toolbar upsell and the onboarding upsell need a first launch, which only a wiped VM gives, and the
  toolbar upsell also waits 10 minutes. Not driven.
- `subscription-campaigns`: blocked. The win-back offer needs a former subscriber's account, which needs sign-in.
  Black Friday: on shows "Save N% on First Year", where N comes from the remote configuration, which a proof can't
  pin; off shows the default wording, which `t13` proves. Each flag is read live, but the harness pins flags before
  launch, so the on → off, off → on and full cycles can't be driven in one run. Drive "on" and "off" as two
  launches.
- `subscription-stripe-purchase`: blocked, not driven by agents. It creates a staging account and needs an email
  and card details typed into Stripe's page.
- `subscription-signed-in`: blocked. No proof can start signed in until staging test accounts exist
  (https://app.asana.com/0/0/1221100201197327/f).

## Gotchas

- On this Mac nothing is wiped. A subscription restored in the Debug app earlier hides every signed-out entry point:
  Settings lists VPN, Personal Information Removal, Duck.ai, Identity Theft Restoration and "Subscription Settings",
  and `PreferencesSidebar.privacyProButton` doesn't exist. Signed-out proofs need a VM run, or the subscription
  removed by hand (Debug → Subscription → "Remove Subscription From This Device"). `t13` fails its first check in
  this state.
- On the first launch of a new verify build, macOS shows an "App Background Activity" notification. While it's in
  front, `prove` on this Mac stops with "NOT FRONTMOST: UserNotificationCenter".
- The pane's primary button changes title with trial eligibility and campaigns. Press it by the title the pane shows,
  and pin `winBackOffer` and `blackFridayCampaign` off.
- The subscription pages share one tab: a subscription page opens in the open subscription tab, or in a new tab when
  none is open. After the purchase page, "I Have a Subscription" and "FAQs and Support" load in its tab, so the tab
  count doesn't grow.
- Menu items stay in the accessibility tree while closed. "I Have a Subscription" also matches Debug → Subscription's
  item and others, and "VPN" matches menu items: pick the `AXButton` match, and read the page's own heading.
- The page's price and currency follow the network's region (GBP from a UK connection), while the pane's services
  list follows the app's region. They can disagree; that isn't a bug.
- Claude in front: on this Mac, the Claude app came in front during runs, three times, also in a run started on its
  own: `prove` then stops with "NOT FRONTMOST: Claude is in front". Proofs past the first minute or so are better
  run in a VM; `t13` and the Duck.ai and Fire Window runs pass there.
- The New Tab Page has its own Search / Duck.ai box with a model picker. It's part of the page, not the address
  bar's picker: don't take it for `subscription-duckai-upsell`'s entry point. Both show the same model name, so read
  `find`'s output and pick the match inside the address bar's frame.
- `find("Subscribe to DuckDuckGo")` matches the sidebar and, without a trial, the pane's button: use the sidebar's
  id, and pass `nth=` only after reading `find`'s output.
- The purchase and activation pages are live web pages on the staging backend. Their text, prices and plans change
  without a browser release, and staging can be slow or down: a failure there is an environment issue, not a
  browser bug. Read the offer rather than asserting a fixed price.
- Daily and count pixels are recorded with their suffix (`m_mac_aichat_addressbar_subscription_upsell_shown_daily`,
  `..._count`), and `expect_pixel` matches the whole name: pass the suffixed one. The Settings, menu and Fire Window
  pixels have no suffix.
