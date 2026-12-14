# Signed-in subscription

A subscriber signs in to the DuckDuckGo subscription or restores it on this Mac, completes a purchase, and manages it
in Settings. It unlocks the VPN, Personal Information Removal, Identity Theft Restoration and Duck.ai's advanced
models. The signed-out entry points, the purchase page and the activation page are verifiable: see
[Subscription](./subscription.md).

## Why it can't be verified

- Buying, signing in and restoring need an account, an emailed code or a payment. This skill never signs in or pays
  (SKILL.md, Stop and ask the user).
- Debug builds use the staging subscription backend, and this skill has no staging account (`duck-ai-tab.md`, Paid
  models).
- Everything a subscriber sees needs an active subscription, so the features it unlocks are blocked with it.
- What would unblock it: a staging subscription account the skill may use, and a sign-in that needs no person.

## How to recognize it

- Settings → Subscription Settings (pane `subscriptionSettings`), completing a purchase or a restore, and the rows of
  what it unlocks (panes `vpn`, `personalInformationRemoval`, `identityTheftRestoration`, `paidAIChat`). The
  signed-out pane `privacyPro`, the purchase page and the activation page belong to `subscription.md`.
- Source: `SharedPackages/Subscription`, `macOS/DuckDuckGo/Subscription`.

## What to do instead

- In the report: `unverified("Signed-in subscription: <claim>", "this skill can't sign in to a subscription yet
  (features/subscriptions.md)")`.
