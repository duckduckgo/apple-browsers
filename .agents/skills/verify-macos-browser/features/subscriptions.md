# Subscriptions

The user buys the DuckDuckGo subscription, signs in to it or restores it on this Mac, and manages it in Settings. It
unlocks the VPN, Personal Information Removal, Identity Theft Restoration and Duck.ai's advanced models.

## Why it can't be verified

- Buying, signing in and restoring need an account, an emailed code or a payment. This skill never signs in or pays
  (SKILL.md, Stop and ask the user).
- Debug builds use the staging subscription backend, and this skill has no staging account (`duck-ai-tab.md`, Paid
  models).
- Everything a subscriber sees needs an active subscription, so the features it unlocks are blocked with it.
- What would unblock it: a staging subscription account the skill may use, and a sign-in that needs no person.

## How to recognize it

- Settings → Subscription (pane `privacyPro`) and its subscription settings (pane `subscriptionSettings`), the
  purchase and restore pages, and the rows of what it unlocks (panes `vpn`, `personalInformationRemoval`,
  `identityTheftRestoration`, `paidAIChat`).
- Source: `SharedPackages/Subscription`, `macOS/DuckDuckGo/Subscription`.

## What to do instead

- Unit tests: `macOS/UnitTests/Subscription` and the `SharedPackages/Subscription` package.
- In the report: `unverified("Subscription: <claim>", "this skill can't sign in to a subscription yet
  (features/subscriptions.md)")`.
