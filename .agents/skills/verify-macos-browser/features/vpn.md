# VPN

DuckDuckGo VPN comes with the subscription. The user turns it on and off from the VPN button in the toolbar or the
DuckDuckGo VPN menu bar app, picks a server location, and excludes apps and sites. While it's on, the Mac's traffic
goes through a DuckDuckGo server.

## Why it can't be verified

- It needs a signed-in subscription with the VPN entitlement. Debug builds use the staging subscription backend, this
  skill has no staging account, and it never signs in (SKILL.md, Stop and ask the user).
- The tunnel runs in a system extension, and the CI configuration that `prove` builds embeds it with an ad-hoc
  signature, no team and no entitlements. `macOS/Configuration/Extensions/NetworkProtection/DuckDuckGoVPNSysex.xcconfig`
  leaves `CODE_SIGN_IDENTITY`, `CODE_SIGN_ENTITLEMENTS` and `PROVISIONING_PROFILE_SPECIFIER` empty for CI, and
  `sync_signing_ci` in `macOS/fastlane/Matchfile` has no profile for `com.duckduckgo.macos.vpn.network-extension.debug`.
  macOS doesn't run a Network Extension provider without its entitlement.
- macOS activates a system extension only from an app in `/Applications`. verify runs the app from `~/verify/<topic>/`
  in a VM and from DerivedData on this Mac.
- The first activation asks the user to allow the extension in System Settings and to allow the VPN configuration.
  Nobody answers either in an unattended run.
- What would unblock it: a Developer ID profile for the debug extension in `sync_signing_ci`, an app in `/Applications`
  in the VM (or SIP off and `systemextensionsctl developer on` there), both approvals given once in the VM image, and a
  staging subscription account the skill may use. Whether the extension also has to be notarized is untested.

## How to recognize it

- The toolbar's VPN button (`NavigationBarViewController.vpnButton`) and its status popover.
- Settings → VPN (pane `vpn`).
- The DuckDuckGo VPN menu bar app, a login item inside the browser bundle.
- Source: `SharedPackages/VPN`, `macOS/DuckDuckGo/NetworkProtection`, `macOS/DuckDuckGoVPN`,
  `macOS/NetworkProtectionSystemExtension`, `macOS/NetworkProtectionAppExtension`, `macOS/VPNProxyExtension`.

## What to do instead

- Unit tests: `macOS/UnitTests/NetworkProtection` and the `SharedPackages/VPN` package. No macOS UI test drives the VPN.
- The browser around it stays verifiable: a toolbar change that moves the VPN button can still prove the toolbar, not
  the VPN's state.
- In the report: `unverified("VPN: <claim>", "this skill can't run the VPN yet (features/vpn.md)")`.
