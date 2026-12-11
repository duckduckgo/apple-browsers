# VPN

DuckDuckGo VPN comes with the subscription. The user turns it on and off from the VPN button in the toolbar or the
DuckDuckGo VPN menu bar app, picks a server location, and excludes apps and sites. While it's on, the Mac's traffic
goes through a DuckDuckGo server.

## Sub-features

- `vpn-popover-toggle`: the switch in the toolbar's VPN popover turns the VPN on and off.
- `vpn-location`: the popover and Settings → VPN pick a server location.
- `vpn-exclusions`: the popover and Settings → VPN exclude apps and websites from the VPN.
- `vpn-settings`: Settings → VPN (pane `vpn`) holds the VPN's options.
- `vpn-menu-bar-app`: the DuckDuckGo VPN menu bar app shows the same status and switch outside the browser.

## How to get to it (user POV)

The VPN shows only with a signed-in subscription that has the VPN entitlement. Source: `SharedPackages/VPN`,
`macOS/DuckDuckGo/NetworkProtection`, `macOS/DuckDuckGoVPN`, `macOS/NetworkProtectionSystemExtension`,
`macOS/LocalPackages/NetworkProtectionMac`.

- `vpn-popover-toggle`: the toolbar's VPN button (`NavigationBarViewController.vpnButton`) opens the popover; its
  switch is `TunnelControllerView.vpnToggle` (value 0 or 1). More options (⋯) → VPN opens the same popover. Turning
  it off first asks "Is the VPN causing problems with a website or app?": "Turn off VPN" goes on.
- `vpn-location`: the popover's Selected Location row, or the Location section of Settings → VPN.
- `vpn-exclusions`: the popover's Excluded Apps and Excluded Websites rows, or the Exclusions section of Settings →
  VPN.
- `vpn-settings`: the popover's VPN Settings row, or Settings (cmd+,) → VPN.
- `vpn-menu-bar-app`: the DuckDuckGo VPN icon in the menu bar, from the login item inside the browser bundle.

## Driving it

Preconditions: `CONFIGURATION = "Debug"` (the CI configuration embeds the system extension without its entitlement:
`macOS/Configuration/Extensions/NetworkProtection/DuckDuckGoVPNSysex.xcconfig`); a VM set up once for the VPN
(VM-SETUP.md, step 7: registered with the team, a staging subscription signed in, the system extension and the VPN
configuration allowed; `selftest --target <vm> --vpn` checks it); the VPN off at the start,
which the VM reset checks; `LIVE` naming `duckduckgo.com` for the staging subscription backend and VPN servers. A VM
only: on this Mac the app runs from DerivedData, and macOS activates a system extension only from an app in
`/Applications`.

- `vpn-popover-toggle`: press `NavigationBarViewController.vpnButton`, then `TunnelControllerView.vpnToggle`. Prove
  it with `mac.expect_vpn(True)`: the system reports the VPN Connected and the default route goes through a `utun`
  interface, a read independent of the popover. Turn it off the same way, press "Turn off VPN", and
  `mac.expect_vpn(False)`. The popover shows "DuckDuckGo VPN is ON" and the IP address while on. Worked proof:
  `examples/t12_vpn_toggle.py`.
- `vpn-location`, `vpn-exclusions`, `vpn-settings`: no worked proof yet. The popover rows are reachable as above; an
  excluded app or site needs a check that its traffic leaves outside the tunnel, which `expect_vpn` doesn't read.
- `vpn-menu-bar-app`: blocked. `ax` drives only the browser process, and the menu bar app is a separate one.

A proof that turns the VPN on turns it off before it ends. A run that ends with it on (a proof stopped halfway) has
the harness turn it off in the popover, with a Warning; only the app can, since on demand reconnects it after
`scutil --nc stop`. If that fails too, `cleanup` fails with `VPN LEFT ON`, and the next run's reset fails its
"DuckDuckGo VPN off" check until someone turns it off in the app. No XCUITest covers the VPN.

## Gotchas

- The popover shows a yellow banner in Debug: "VPN staging environment selected…". Expected: Debug uses the staging
  subscription and VPN backends.
- The system extension stays installed across runs, and the reset keeps the VPN's group containers because the
  extension keeps using them. A build whose extension changed replaces it when its VPN agent starts, without a
  prompt.
- macOS launches the VPN agent (a login item) from the path it was registered at, so every VM run installs its app at
  `/Applications/DuckDuckGo - verify.app`. A CI run's app re-registers the agent, and its login item keeps the CI
  agent's launch constraint: launchd refuses a Debug build's agent (VM log: `Launch Constraint Violation` for
  `com.duckduckgo.macos.vpn.debug`) and the popover stays at "Connecting…". launchd drops the item after the second
  failed start; `build` waits for that after a Debug launch, boots the job out and prints `VPN agent booted out`. The
  VPN's next start then registers this build's agent.
- The switch's AX value isn't the VPN's state: it read 1 before a press that turned the VPN on. Target it by its id,
  not by "0" or "1" (they match many elements), and read the state with `expect_vpn`.
