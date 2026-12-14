# Web extensions: Chrome Web Store

The user adds a supported extension (today, password managers: Bitwarden, 1Password, LastPass, iCloud Passwords,
and for internal users also Proton Pass and Dashlane) from its Chrome Web Store page with "Add to
DuckDuckGo", or from Settings → Password Manager Extensions → "Get". After they confirm its permissions, the
extension gets a toolbar button that opens its popup, and the browser turns off its own autofill. In Settings they
switch it off or on, allow it in Fire Windows, read its details and remove it. An extension outside the catalog shows
"Unsupported extension"; internal users can install it anyway with "Internal override". Extensions the app ships
itself are in [bundled](./web-extensions-bundled.md).

## Sub-features

- `webext-cws-install`: "Add to DuckDuckGo" on a catalog extension's store page, then "Add Extension" in the
  permissions sheet, installs it.
- `webext-cws-internal-override`: on an extension outside the catalog, "Internal override" turns "Unsupported
  extension" into "Add to DuckDuckGo" (internal users only).
- `webext-cws-settings`: Settings → Password Manager Extensions lists Added and Available extensions; "Get" opens the
  store page; a switch turns an added extension off or on; More Options has Details and "Allow in Fire Windows".
- `webext-cws-remove`: "Remove from DuckDuckGo" (store page, toolbar button's menu, Settings) and "Remove" in the
  sheet remove it.
- `webext-cws-toolbar`: the extension's toolbar button opens its popup; its right-click menu has the extension's own
  items and "Remove from DuckDuckGo".
- `webext-cws-permissions`: an extension asking at runtime for more access shows "Allow “<name>” additional access?";
  an update that needs new permissions dims its button until "Accept Permissions".
- `webext-cws-update`: an installed extension finds a newer version, downloads and verifies it ("Ready to apply"), and
  the new version replaces it while the browser is inactive and the extension has no open pages, or at the next
  launch.

## How to get to it (user POV)

Ids and titles come from source (paths under `macOS/DuckDuckGo/` unless they say otherwise). Everything here needs
macOS 15.4 or later and `webExtensions` (on) or `webExtensionsInternal` (internal-only). The catalog comes from the
privacy configuration's `extensionsCatalog`; each catalog extension also has a flag (`webExtensionBitwarden`,
`webExtensionOnePassword`, `webExtensionICloudPasswords`, internal-only): pin it on. The store page also needs the
`chromeWebstorePatching` configuration feature, which has no Swift flag (`FLAGS` can't pin it).

- `webext-cws-install`: open `https://chromewebstore.google.com/detail/<store id>` (store ids in
  `SharedPackages/WebExtensions/Sources/WebExtensions/ChromeWebStore/ChromeWebStoreCatalog.swift`; Bitwarden is
  `nngceckbapebfimnlniiiahkandclblb`). The page's own install button is relabeled: a web AXButton titled "Add to
  DuckDuckGo" (no id). It opens a sheet over the window: "Add “<name>”?", "It can:" and the permissions, checkbox
  "Allow in Fire Windows", buttons "Cancel" and "Add Extension" (no ids;
  `WebExtensions/View/WebExtensionAlert+Configuration.swift`). A failure shows "Couldn’t Complete Extension Request".
  After install, a popover "“<name>” added!" points at the new toolbar button.
- `webext-cws-internal-override`: on a store page of an extension outside the catalog, the button reads "Unsupported
  extension"; below it is the link "Internal override" (an AXLink, plus an AXStaticText with the same text). Shown
  only to internal users.
- `webext-cws-settings`: Settings (cmd+,) → `PreferencesSidebar.extensionsButton` ("Password Manager Extensions,
  BETA"), or `duck://settings/extensions`. Sections "Added" and "Available" (password managers only). Every element of
  a row has the id `Preferences.Extensions.<catalog entry>` (`bitwarden`, `onePassword`, `lastPass`,
  `iCloudPasswords`, …): its image, name, publisher button, and either "Get" (Available) or a switch (AXToggle) and
  the "More Options" menu button (Added). More Options: "Details", "Allow in Fire Windows", "Remove from
  DuckDuckGo". Details shows Version, Source, Permissions and "Remove Extension"
  (`Preferences/View/PreferencesExtensionsManagementView.swift`).
- `webext-cws-remove`: the store page's "Remove from DuckDuckGo" (once installed); the toolbar button's right-click
  menu; Settings → More Options or Details → "Remove Extension"; Debug → Web Extensions → "<name> v<version>" →
  "Remove the extension". From Settings, a sheet asks "Remove “<name>”?" with "Remove" and "Cancel".
- `webext-cws-toolbar`: one button per extension that declares an action, next to the application menu button. Its
  AX id is the extension's install UUID and it has no title (the tooltip is the extension's name), so a proof finds it
  at run time (see Driving it); buttons hide on native pages (Settings, New Tab Page). The popup is an `NSPopover`
  below the button, in the AX tree as `AXPopover desc="<extension name>"` with its frame; a second click or a tab
  switch closes it. Internal users also get "Check for Updates…" and "Extension
  Compatibility Log…" in its menu (`WebExtensions/WebExtensionNavigationBarUpdater.swift`). In a Fire Window a
  button shows only for an extension allowed there.
- `webext-cws-permissions`: an NSAlert "Allow “<name>” additional access?" with "Allow" and "Cancel"; Return picks
  Cancel (`WebExtensions/View/WebExtensionPermissionPrompt.swift`). For an update: Debug → Web Extensions → "<name>
  v<version>" → "Simulate Update Needing New Permissions" dims the button with a "!" badge; clicking it shows
  "<name> needs new permissions" and "Accept Permissions" (`webExtensionUpdatePermissionsPrompt`, on).
- `webext-cws-update`: users get updates without doing anything. Internal users can check now from the toolbar
  button's menu ("Check for Updates…") or Debug → Web Extensions → "Check for Updates…" (`showUpdateVersions`; the
  app's own update check, also titled "Check for Updates…", is `checkForUpdates:`). Both open the "Extension Updates"
  window (id `WebExtensionUpdateVersions`): a table with Extension, Installed, Available and Status ("Installed",
  "Ready to apply", "Disabled", "Not installed") as AXStaticText without ids, and buttons "Refresh" and "Check for
  Updates". Needs `webExtensionUpdateDiscovery` (on). For testing, Debug → Web Extensions → Local Update Testing (Debug
  and CI builds, `WEB_EXTENSION_UPDATE_TESTING`) has "Start Local Server…" (`startUpdateTestServer`), "Stop Local
  Server", "Use Test Profile" (`toggleUpdateTestingProfile`; takes effect at the next launch) and "Install Test
  Extension v1" (`installUpdateTestFixture`). The test profile keeps its own extensions in
  `~/Desktop/ddg-extension-update-testing`; the server runs `/usr/bin/python3` (the Command Line Tools) on
  127.0.0.1:18765, and its control page offers 1.0, 2.0 or 3.0 (3.0 asks for extra permissions).

## Driving it

Preconditions:

- `LIVE = ["chromewebstore.google.com", …]`: the store page and the extension package (from `clients2.google.com`)
  are live. Add the hosts the extension opens itself: Bitwarden opens a "Getting Started" tab on bitwarden.com.
- `AUTOMATION = True`; `navigate()` opens the store page as setup. The action under proof is the button.
- Pin `webExtensions` and the extension's own flag in `FLAGS`.
- A VM run starts with no extension installed. On this Mac, check Settings first: a row under Added means the store
  page offers "Remove from DuckDuckGo" instead.

Per sub-feature:

- `webext-cws-install`: wait (up to 20 s) for `find("Add to DuckDuckGo")`, `mark()`, `click("Add to DuckDuckGo")`
  (a real click: it's a web button), wait for `find("Add Extension")`, `press("Add Extension")`. Proof:
  `m_mac_web_extension_installed` fires (param `extension` is the catalog entry, `bitwarden`, or `other`), and the
  Settings row has an AXToggle with value 1 under "Added". Proved by `examples/t10_cws_install.py`. Not proved: the
  "added!" popover; Bitwarden's welcome tab takes the front, and the popover closes on a tab switch. The toolbar
  button is reachable after install: see `webext-cws-toolbar`.
- `webext-cws-internal-override`: not driven in a proof. By hand on vm-1, with uBlock Origin Lite
  (`ddkjiahejlhfcafbddmgiahcphecmpfh`): `click("Internal override", nth=0)` (the AXLink) turned "Unsupported
  extension" into "Add to DuckDuckGo". Covered by `ChromeWebStoreCatalogTests`
  (`testOnlyInternalUsersCanInstallExtensionsOutsideTheCatalog`).
- `webext-cws-settings`: the added state is proved by `examples/t10_cws_install.py`. Not driven: the switch (expect
  `web_extension_disabled_macos` / `web_extension_enabled_macos`, daily-and-count, so `_count`), Details
  (`web_extension_details_opened_macos`), "Get" (`web_extension_get_clicked_macos`, opens the store page in a new
  tab). Covered by `macOS/UnitTests/WebExtensions/ExtensionsManagementPreferencesTests.swift`.
- `webext-cws-remove`: from Settings, `mark()`, `click("More Options")`, `click("Remove from DuckDuckGo")`, wait for
  `find("Remove “<name>”?")`, `press("Remove")`. Proof: `m_mac_web_extension_uninstalled` fires, and the row shows
  "Get" and no AXToggle (it moved to Available). Proved by `examples/t10_cws_install.py`. The store page and toolbar
  paths aren't driven.
- `webext-cws-toolbar`: after install, on a web page (not Settings), find the button at run time: match each line of
  `find("-")` against `^AXButton id=<UUID> ` (an id shaped like
  `[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}`) and expect exactly one, then `mark()` and
  `click(<that id>)` (a real click). Proof: `web_extension_toolbar_clicked_macos_count` fires (daily-and-count), and
  `find("<extension name>")` lists `AXPopover desc="<extension name>" @x,y <w>x<h>`; read the popup's size from that
  frame. With Bitwarden 2026.11.1 the popup is 480x600. Driven on vm-1 on 2026-12-14 by a one-off proof (Bitwarden,
  base and fix of a popup-size bug); no example in `examples/` yet. Not driven: the right-click menu. Covered by
  `macOS/UnitTests/WebExtensions/WebExtensionNavigationBarUpdaterTests.swift`.
- `webext-cws-permissions`: not driven; a runtime request needs the extension's own UI. Covered by
  `WebExtensionPermissionPromptTests` and `WebExtensionNavigationBarUpdaterTests`. Reachable for an update: v1 → 3.0
  in `webext-cws-update` below.
- `webext-cws-update`: `DEFAULTS = {"web-extension-manual-update-testing": True}` (the test profile, from launch),
  `LIVE = []`. Debug → `startUpdateTestServer`, then `activate()` (the control page opens in the default browser);
  Debug → `installUpdateTestFixture`, `press("Add Extension")`; `navigate("http://127.0.0.1:18765/")`,
  `click("Offer v2 (2.0)")`; Debug → `showUpdateVersions`, `press("Check for Updates")`. Proof: the row's Status reads
  "Ready to apply" (Installed 1.0, Available 2.0). Then `press("Open Local Server")`, which leaves the app inactive, wait
  6 s, `activate()`, `press("Refresh")`: Debug → Web Extensions lists "Extension Update Test v2.0". Proved by
  `examples/t11_cws_update.py`. The test profile fires no install or update pixels. Not proved: an update from the
  Chrome Web Store itself, and applying at the next launch. Covered by `ChromeWebStoreManualUpdateTestingTests` and
  `ChromeWebStoreServiceTests`.

  An update that asks for new permissions: the same steps with `click("Offer v3 (3.0, extra permissions)")` after
  installing v1. Once 3.0 applies, the extension is disabled until the user accepts its new permissions (the
  `webext-cws-permissions` update state). From code, not run here: the installation is marked `isDisabledByUpdate`,
  the manager lists it in `updateDisabledExtensions`, its toolbar button is dimmed with a "!" badge that opens "<name>
  needs new permissions" and "Accept Permissions", and `web_extension_update_disabled_macos` fires. No worked proof;
  find the dimmed button as in `webext-cws-toolbar`.

No XCUITest covers the store page, the Settings pane or toolbar buttons.

## Gotchas

- The store page loads slowly in a VM: give the first `find` 20 s. The button reads "Add to DuckDuckGo" only after
  content-scope-scripts relabels it; until then the store's own button is hidden.
- The sheets and alerts have no AX ids, but their button titles are unique while they show. "Remove" also matches
  "Remove from DuckDuckGo" while a menu that holds it is open.
- `find("Added")` also matches Debug menu items such as "bookmark-added-sync": match `value="Added"`.
- `find` with no match is an error, not an empty list, so prove that something is gone by reading what replaced it
  (the row's "Get").
- Bitwarden opens its own tab after install. Other extensions may too: count tabs only before install.
- `shot` captures only the app window, and a popup near the window's right edge extends past it: the picture is cut
  off. Read the popup's size from its `AXPopover` frame, not from the screenshot; `recording.mp4` in a VM shows the
  whole screen.
- With `window=(…, 1280, 800)` the Settings sidebar's `PreferencesSidebar.extensionsButton` can be off-window, and an
  action on it is refused: declare a taller window, such as `window=(40, 40, 1280, 1100)`.
- A password manager's popup opens in a VM (Bitwarden shows its setup screen), but its sign-in or autofill needs
  native messaging to its desktop app, which a VM doesn't have: drive those flows on a Mac that has the desktop app,
  not in a worked proof.
- An update applies only while the app is inactive, and every harness read needs it in front: make it inactive
  through the app (a page it opens in the default browser), wait, then `activate()`. On this Mac the default browser
  may be a DuckDuckGo build, which keeps a DuckDuckGo app in front: run it in a VM.
- A test profile left from an earlier run already has Test Extension v1 ("already installed"): a VM reset deletes
  `~/Desktop/ddg-extension-update-testing` and stops a leftover server; on this Mac, delete it yourself.
- Remotely disabled extensions can't be verified locally yet. Only an extension's id in the privacy configuration's
  `extensionManagement.disabledExtensionIds` shows the Settings notice
  (`Preferences.Extensions.<id>.RemotelyDisabledNotice`); turning the extension's flag off in the Debug menu doesn't,
  and `FLAGS` can't set that list. Mark the claim unverified.
