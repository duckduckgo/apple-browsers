# Onboarding: Contextual dialogs

After the Welcome flow, onboarding goes on inside the browser: a panel slides in above the page with Dax and one tip
at a time. Each step waits for the user to do something (search, visit a site, try the Fire Button) and the next step
shows on the page that follows. A search from the Welcome flow takes the search path: "That’s DuckDuckGo Search!",
"Next, try visiting a site!", a trackers message on the first site, the Fire Button, then an ending ("You’ve got
this!", or "Chat privately with popular AIs in Duck.ai" for users who kept Duck.ai in the address bar). A Duck.ai
prompt from the Welcome flow takes the Duck.ai path: "That’s Duck.ai!" keeps the browser locked until the chat is
burned, then the same ending. Eligible signed-out users then see a subscription upsell, and onboarding is complete:
no dialog shows again.

## Sub-features

- `contextual-try-search`: "Try a search!" with suggested searches, on a new tab or a site, when contextual
  onboarding starts without a search (Debug → Reset Contextual Onboarding, or the Welcome flow's Start Browsing).
- `contextual-search-done`: "That’s DuckDuckGo Search!" above the first results page; Got it turns it into the next
  step in place.
- `contextual-try-site`: "Next, try visiting a site!" with suggested sites and Surprise me!.
- `contextual-trackers`: on the first site, a message about the trackers blocked there, or the no-tracker message;
  shown again once on the first site that has blocked trackers. Got it turns it into the Fire Button step in place.
- `contextual-fire-button`: "Instantly clear your browsing activity with the Fire Button.", Try it opens the Fire
  dialog, Skip goes to the ending.
- `contextual-ending-high-five`: "You’ve got this!" with High five!.
- `contextual-ending-try-duckai`: the ending for users who kept Duck.ai in the address bar: Try Duck.ai or Skip.
- `contextual-upsell`: "Oh, before I forget..." with Try for free! (the subscription purchase page) or No thanks.
- `contextual-duckai-path`: "That’s Duck.ai!" on Duck.ai after a Welcome flow prompt, the locked browser, and Try it
  → Delete Chat Data.
- `contextual-leaving`: X, a tab switch, a reload or a new page while a dialog shows.
- `contextual-completed`: after the upsell (or the ending, for users who can't buy), no dialog shows again.
- `contextual-pixels`: each step's shown and clicked pixels.

## How to get to it (user POV)

Strings come from source (`macOS/DuckDuckGo/Common/Localizables/UserText.swift`, `enum ContextualOnboarding`); the
dialogs are native SwiftUI above the web view, in the window's tree, not in the page. On macOS 13 and later every
dialog but "That’s Duck.ai!" has an X with AX id `onboardingDialogDismissButton` (description "Close 16"). Its
buttons have their label as AX description (`desc="Got it"`), not title. The dialog's message is one `AXStaticText`
holding the whole text, line breaks included.

- Start: the Welcome flow's exits (`onboarding.md`, `onboarding-exit-search`, `onboarding-exit-duckai`,
  `onboarding-exit-start-browsing`). Debug → "Reset Contextual Onboarding" (`resetContextualOnboarding:`) restarts
  contextual onboarding from the top of the search path, on the next page or new tab. Debug → Reset Onboarding
  resets both. Debug → Skip Onboarding ends both.
- `contextual-try-search`: "Try a search!", "Your DuckDuckGo searches are always private.", suggestions
  "how to say “duck” in spanish", "mighty ducks cast", "local weather", "Surprise me!" (en-US).
- `contextual-search-done`: "That’s DuckDuckGo Search!", "Private. Fast. Fewer ads.", "Got it". Shown on the first
  results page after a search from the Welcome flow or from Try a search.
- `contextual-try-site`: "Next, try visiting a site!", "I’ll block trackers so they can’t spy on you.", suggestions
  by region (en-US: ESPN.com, yahoo.com, eBay.com, Surprise me! → britannica.com/animal/duck). On a new tab the
  title reads "Try visiting a site!".
- `contextual-trackers`: no trackers: "As you tap and scroll, I’ll block pesky trackers.⏎⏎Go ahead - keep
  browsing!"; blocked trackers: "Google Ads (Google) was trying to track you here. I blocked them!⏎⏎☝️ Tap the
  shield for more info." (espn.com); "Got it". The privacy shield
  (`AddressBarButtonsViewController.privacyDashboardButton`) pulses.
- `contextual-fire-button`: "Instantly clear your browsing activity with the Fire Button.⏎⏎Give it a try! 🔥",
  "Try it", "Skip". The tab bar's Fire button (`TabBarViewController.fireButton`) pulses. Try it opens the Fire
  dialog ("Delete Browsing Data", `FireDialogView.burnButton` "Delete & Close").
- `contextual-ending-high-five`: "You’ve got this!", "Remember: every time you browse with me a creepy ad loses its
  wings.", "High five!".
- `contextual-ending-try-duckai`: "Chat privately with popular AIs in Duck.ai", "Chats are anonymized, no account
  required. And it’s free!", "Try Duck.ai", "Skip". Only on macOS 13 and later, with AI features on and the address
  bar's Search | Duck.ai toggle on (the Welcome flow's "Search & Duck.ai", or Settings → AI Features).
- `contextual-upsell`: "Oh, before I forget...", "DuckDuckGo also has an optional paid subscription, with a secure
  VPN and advanced, private AI.", "Try for free!", "No thanks". Only for users who can buy and aren't signed in.
- `contextual-duckai-path`: "That’s Duck.ai!", "Private AI chats you can delete anytime with the Fire Button. Give
  it a try! 🔥", "Try it". The Fire dialog it opens is titled "Delete Chat Data".
- `contextual-leaving`: the dialog's X, Cmd+T and the tab bar, Cmd+R, the address bar.
- `contextual-completed`: nothing to open: any page after onboarding ends.
- `contextual-pixels`: names as they fire, with the `m_mac_` prefix unless noted.
  - One per step and event (`event=shown|clicked`, `value=…`): `onboarding_search` (Try a search),
    `onboarding_search-results`, `onboarding_visit-site` (`custom`, `suggested`), `onboarding_trackers-blocked`,
    `onboarding_fire-button`, `onboarding_end`, `onboarding_end-try-duckai`, `onboarding_subscription-promo`.
    Got it and High five! send `engage`; an X sends `dismiss`; No thanks sends `dismiss`, Try for free! `engage`.
    Each carries `variant_search_experience` (`search_plus_duckai-search` or `…-chat`: which exit the Welcome flow
    took, not the address bar choice).
  - Older unique pixels: `onboarding_finished_u` when the ending shows, `onboarding_visit_site_custom_u`, the
    `…_dismiss_button_tapped_u` family for each X (search done's is
    `onboarding_search-result-dialog_dismiss-button-tapped_u`), `onboarding_fire_button_try_it_pressed_u`.
  - The Duck.ai path, with no `m_mac_` prefix: `onboarding_thats-duckai_trigger_macos` (`trigger=answer|timeout`).

## Driving it

Preconditions:

- Everything in `onboarding.md`'s Driving it: a VM, `onboardingFavoritesStepExperiment` pinned off,
  `onboardingSearchOrChat` pinned on, `press("resetOnboarding:")`, `mark()`, Cmd+N, then the Welcome flow to a
  search or a Duck.ai prompt. The Welcome flow's address bar step picks the ending: Search Only for High five,
  Search & Duck.ai for Try Duck.ai.
- `AUTOMATION = True`. `LIVE = ["duckduckgo.com", "improving.duckduckgo.com"]`, plus `"duck.ai"` for Duck.ai.
  Prefer the fixture page for the site visit: it has no trackers and gives the same path. A live site with trackers
  loads many hosts the report flags (espn.com: about a dozen).
- `contextualOnboarding` can't be pinned (`supportsLocalOverriding: false`) and is remote-releasable, so a run
  follows the live privacy configuration, which had it on. This is an exception to the README's rule against relying
  on the live configuration: a run whose config turns it off shows no dialog.
- A dialog types its text out, then shows its buttons. The message is in the tree at once, so it doesn't tell when
  the buttons are ready: wait for the button's exact label before pressing. `examples/t10_contextual_onboarding.py`
  has the helper.

Per sub-feature:

- `contextual-try-search`: after the Welcome flow's search, `press("resetContextualOnboarding:")` and Cmd+T. Proof:
  "Try a search!" on the new tab (`onboarding_search` `shown`); pressing "mighty ducks cast" loads its results
  (`clicked` `suggested`) and shows search done. Verified in a VM.
- `contextual-search-done`: after the Welcome flow's typed search. Proof: the title shows, and Got it swaps the panel
  to Try a site on the same results page (URL unchanged). Proved by `examples/t10_contextual_onboarding.py`.
- `contextual-try-site`: Got it on search done. Proof: the title shows; a typed URL or a suggestion loads the site
  (`visit-site` `clicked` `custom` or `suggested`). Proved by `examples/t10_contextual_onboarding.py` (typed);
  pressing `ESPN.com` verified in a VM.
- `contextual-trackers`: visit a site. The fixture page shows the no-tracker message
  (`examples/t10_contextual_onboarding.py`); espn.com showed "Google Ads (Google) …" or "Magnite and Google Ads
  (Google) …". After the no-tracker message, espn.com showed the trackers dialog again, with its trackers. Got it
  swaps to the Fire Button step in place. Verified in a VM.
- `contextual-fire-button`: Got it on trackers. Skip shows the ending in place and fires no `fire-button` click
  (`examples/t10_contextual_onboarding.py`). Try it opens the Fire dialog "Delete Browsing Data" (From this tab);
  `press("FireDialogView.burnButton")` closes the tab and selects the one left, which shows nothing; the ending
  shows on the next page (Cmd+T). `fire-button` `clicked` `engage` fires after the burn. Verified in a VM.
- `contextual-ending-high-five`: Search Only, then Skip on the Fire Button. Proof: "You’ve got this!",
  `onboarding_end` `shown`, `onboarding_finished_u`. High five! hands over to the upsell. Proved by
  `examples/t10_contextual_onboarding.py`.
- `contextual-ending-try-duckai`: Search & Duck.ai, then Skip on the Fire Button. Try Duck.ai opens duck.ai in the
  same tab (`end-try-duckai` `clicked` `engage`); no upsell on Duck.ai; the next page shows the upsell. Skip shows the
  upsell in place (`end-try-duckai` `clicked` `dismiss`). Verified in a VM.
- `contextual-upsell`: after the ending. No thanks: the panel goes, `subscription-promo` `clicked` `dismiss`, no tab
  opens (`examples/t10_contextual_onboarding.py`). Try for free!: a new selected tab (tab count +1) at
  `https://duckduckgo.com/subscriptions?origin=funnel_onboarding_macos__subscriptionupsell&environment=staging` (the
  build's subscription environment adds `environment=staging`), its
  page headed "Get a secure VPN + private, advanced AI.", `subscription-promo` `clicked` `engage`, and no dialog on
  it. Verified in a VM. Blocked: completing a purchase (`subscriptions.md`).
- `contextual-duckai-path`: the Welcome flow's "Ask AI" → "Plan a perfect day in London". Proof: "That’s Duck.ai!"
  above the chat, with no X; `onboarding_thats-duckai_trigger_macos` `trigger=timeout` while the answer was still
  searching the web (the 2-second wait ran out first); Cmd+T opens nothing; the Fire button pulses (seen in a
  screenshot, not checked). Try it
  (`onboarding_fire_button_try_it_pressed_u`) opens "Delete Chat Data"; the burn closes the chat tab and leaves a new
  tab with no dialog; the next Cmd+T opens a tab showing "You’ve got this!" (never Try Duck.ai, even with Search &
  Duck.ai kept), then the upsell. Verified in a VM. `trigger=answer` not observed.
- `contextual-leaving`: X on search done removed it and fired `search-results` `clicked` `dismiss` and
  `onboarding_search-result-dialog_dismiss-button-tapped_u`; the next site showed the trackers message (Try a site
  was never shown). Verified in a VM. Observed in a VM (notes, not checks): Cmd+T while the trackers dialog showed
  left the new tab empty, and back on the first tab nothing showed; then Cmd+R on that tab showed the Fire Button
  dialog, not nothing (Gotchas), and the next site showed "You’ve got this!". From source, not driven: leaving the
  upsell (a tab switch, a page load or closing the window) completes onboarding. Not driven: window close on other
  steps, a reload with no tab switch first, and whether a dialog shows only in the selected tab.
- `contextual-completed`: a search after No thanks shows no dialog (no `onboardingDialogDismissButton`), checked
  3 seconds after the page loads. Proved by `examples/t10_contextual_onboarding.py`.
- `contextual-pixels`: `expect_pixel` with `event` (and `value`) params. It checks params on the first pixel of that
  name after `mark()`, so `mark()` after the step's `shown` pixel and before the click: a late `shown` then fails the
  `clicked` check instead of passing it. Skip on the Fire Button fires no `fire-button` pixel (`expect_no_pixel`).
  The values above come from `pixels.ndjson`.
- Not tried yet: a relaunch while a dialog shows and the Duck.ai path's window restorer; `relaunch()` should reach both.
- Blocked: macOS 12 (the older dialogs), completing a purchase, and `contextualOnboarding` off (can't be pinned). Not
  driven: pop-ups, which show no dialog (`ContextualOnboardingDialogScheduler`), and Fire Windows, Settings, bookmarks
  and bang-redirect pages. No XCUITest covers these dialogs.

## Gotchas

- `find` matches by substring and case. Before its buttons show, `find("No thanks")` matched only a "No Thanks"
  button elsewhere in the app (another window), and `press` took it; the dialog stayed. Wait for `"No thanks"`
  quoted in `find`'s output, then press.
- The dialog's whole message is in the tree while it is still typing on screen: waiting for its last words doesn't
  wait for the buttons.
- On espn.com the trackers dialog showed (`trackers-blocked` `shown`, once) and was gone a few seconds later in two
  visits of five, with no Got it to press. Cause unknown; a "Cookies Managed" overlay was on the page, so a
  cookie-consent navigation is one hypothesis. Use the fixture page in a proof.
- Cmd+R after switching tabs and back didn't count as a reload: it showed the next step (the Fire Button, skipping
  the trackers dialog's Got it). Observed once; looks like a product bug, not a harness one.
- After Fire's "Delete & Close" (here and in the Duck.ai path), the tab left selected doesn't navigate, so no dialog
  shows until the next page.
- With the junction's "Search or ask AI" group, "Ask AI" has one exact match: `click("Ask AI")`, not `nth=1`.
- Pressing a site suggestion by AX keeps the pointer off the page. After a real click, a link tooltip became the
  app's front window and `shot` captured only the tooltip (observed once).
- After Reset Contextual Onboarding the step pixels are unique by name and parameters, so a second `search-results`
  `shown` is `Skipped`, not `Fired`. Prove a repeat by the dialog, not its pixel.
- The older `…_dismiss_button_tapped_u` pixels fired on High five! (`end_dialog_…`) and on the Fire Button's Try
  it (`fire_dialog_…`), not only on an X. Observed, not confirmed as intended: check with the pixel's owners before
  relying on them.
- While a typed URL loads, `visit-site` `clicked` `custom` and `onboarding_visit_site_custom_u` re-fire about every
  16 ms for about a second; all but the first are `Skipped`, so they don't count twice.
- The upsell needs a user who can buy: a VM run's internal user could, signed out.
