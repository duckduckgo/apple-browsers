# Web extensions: bundled

The browser ships some of its own features as web extensions inside the app. The user never installs them and never
sees them as extensions: there is no toolbar button and no row in Settings → Password Manager Extensions. The user
turns on a feature, and the app installs, upgrades or removes the matching extension at launch and whenever the
feature's flag or setting changes. Two are covered here: the Embedded extension (Cookie Pop-Up Protection and
surrogates) and the Content Blocker extension (Ad Blocking on YouTube). Extensions the user adds from the Chrome Web
Store are in [Chrome Web Store](./web-extensions-chrome-web-store.md).

## Sub-features

- `webext-bundled-ad-blocking`: Settings → Ad Blocking → "Block ads on YouTube" installs the Content Blocker
  extension, which blocks video ads on YouTube, and removes it when switched off; on YouTube pages the address bar
  shows a button for it.
- `webext-bundled-cpm`: the Embedded extension handles cookie consent pop-ups on every page (Cookie Pop-Up
  Protection).

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/DuckDuckGo/` unless they say otherwise). Extension management
needs macOS 15.4 or later. A bundled extension shows only in the internal Debug menu: Debug → Web Extensions lists
each installed extension as "<name> v<version>" ("DuckDuckGo Content Blocker Extension v…", "DuckDuckGo Embedded
Extension v…").

- `webext-bundled-ad-blocking`: Settings (cmd+,) → `PreferencesSidebar.youTubeAdBlockingButton` ("Ad Blocking") →
  toggle `Preferences.YouTubeAdBlocking.enabledToggle` ("Block ads on YouTube",
  `Preferences/View/PreferencesYouTubeAdBlockingView.swift`). On a YouTube video the address bar shows
  `AddressBarButtonsViewController.youTubeAdBlockButton`; its popover offers "Always on", "Disable until relaunch" and
  "Always off". Needs `adBlockingExtension` (internal-only); `adBlockingExtensionEnabledByDefault` sets the toggle's
  first value. Remotely disabled, the pane shows `Preferences.YouTubeAdBlocking.unavailableMessage`.
- `webext-bundled-cpm`: no control of its own. It runs while `embeddedExtension` is on (bundled configuration:
  `webExtensions.embedded` enabled) and Settings → Cookie Pop-Up Protection is on. On macOS 26 and later it also
  serves surrogates when `appleSurrogateRedirection` is on (off by default).

## Driving it

Preconditions:

- `AUTOMATION = True`, and the page comes from the local fixture: `navigate(fixture_url(token("x")))`.
- Pin the feature's flags in `FLAGS`. Read the setting's current value before you change it: on this Mac it is
  whatever the engineer left.
- In a VM, a fresh run installs the Embedded and Content Blocker extensions at launch. Launch installs fire before
  the proof's `mark()`, so a proof can't check them: it must change a setting.

Per sub-feature:

- `webext-bundled-ad-blocking`: pin `adBlockingExtension` and `adBlockingExtensionEnabledByDefault`, open Settings
  with `key("cmd+,")`, `press("PreferencesSidebar.youTubeAdBlockingButton")`, check that the toggle's value is 1.
  Then `mark()`, `press` the toggle: its value is 0 and `m_mac_web_extension_ad_blocking_disabled_count`
  (daily-and-count, so also `_daily`) fires. Then `mark()`, `press` it again: its value is 1,
  `m_mac_web_extension_ad_blocking_enabled_count` and `m_mac_web_extension_ad_blocking_installed` fire, and
  `click("MainMenu.Debug")` then `find("DuckDuckGo Content Blocker Extension v")` finds the Debug → Web Extensions
  item. The install pixel fires only for a new install, so it also shows that switching off removed the extension.
  Proved by `examples/t9_ad_blocking.py`. Not proved: blocking on YouTube (live). Covered by
  `macOS/UITests/PrivacyProtections/YouTubeAdBlockingUITests.swift` (settings entry, toggle default, address bar
  button and popover).
- `webext-bundled-cpm`: not driven here; it needs a live page. Reachable: open
  `http://privacy-test-pages.site/features/autoconsent/` through the address bar (`LIVE = ["privacy-test-pages.site"]`);
  proof is a page button that reads "I was clicked!" and "Cookies Managed" in the Privacy Dashboard. Covered by
  `macOS/UITests/PrivacyProtections/AutoconsentUITests.swift` (`testAutoconsent_PrivacyTestPages_ManagesCookieConsent`
  and others).

## Gotchas

- `prove` launches as an internal user, so internal-only flags are on unless `FLAGS` pins them off.
- The sync after a setting change runs asynchronously: wait for the install pixel, don't read the Debug menu at once.
- Debug → Web Extensions items exist in the AX tree once the Debug menu opened; the submenu itself needn't be open.
  The title "Web Extensions" matches twice (the submenu's item and an item of the closed menu): use `nth=` if you
  click it.
- A bundled extension has no toolbar button and no enable/disable item in its Debug submenu. Don't look for it in
  Settings → Password Manager Extensions.
- An up-to-date extension fires no install pixel at launch or on a sync (it only logs "👌 Embedded extension … is up
  to date"). To see an install, remove it first by switching its setting off.
