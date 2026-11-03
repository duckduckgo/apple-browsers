//
//  DuckDuckGoVPNAppDelegate.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKitExtensions

import AppLauncher
import PrivacyConfig
import Cocoa
import Combine
import Common
import Configuration
import DesignResourcesKit
import FeatureFlags_macOS
import LoginItems
import Networking
import NetworkExtension
import VPN
import NetworkProtectionProxy
import NetworkProtectionUI
import os.log
import PixelKit
import WideEvent
import ServiceManagement
import Subscription
import SwiftUI
import SystemExtensionManager
import VPNAppLauncher
import VPNAppState

@objc(Application)
final class DuckDuckGoVPNApplication: NSApplication {

    public var subscriptionManager: any SubscriptionManager
    private let _delegate: DuckDuckGoVPNAppDelegate // swiftlint:disable:this weak_delegate

    override init() {
        Logger.networkProtection.log("🟢 Status Bar Agent starting\nPath: (\(Bundle.main.bundlePath, privacy: .public))\nVersion: \("\(Bundle.main.versionNumber!).\(Bundle.main.buildNumber)", privacy: .public)\nPID: \(NSRunningApplication.current.processIdentifier, privacy: .public)")

        // prevent agent from running twice
        if let anotherInstance = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).first(where: { $0 != .current }) {
            Logger.networkProtection.error("Stopping: another instance is running: \(anotherInstance.processIdentifier, privacy: .public).")
            exit(0)
        }

        // Configure Subscription
        let subscriptionAppGroup = Bundle.main.appGroup(bundle: .subs)
        let subscriptionUserDefaults = UserDefaults(suiteName: subscriptionAppGroup)!
        let subscriptionEnvironment = DefaultSubscriptionManager.getSavedOrDefaultEnvironment(userDefaults: subscriptionUserDefaults)
        let keychainType = KeychainType.dataProtection(.named(subscriptionAppGroup))
        let tenantSessionEvents = PassthroughSubject<TenantSessionEvent, Never>()
        let defaultSubscriptionManager = DefaultSubscriptionManager(keychainType: keychainType,
                                                                    environment: subscriptionEnvironment,
                                                                    userDefaults: subscriptionUserDefaults,
                                                                    pixelHandlingSource: .vpnApp,
                                                                    source: .vpn,
                                                                    tenantSessionEventHandler: { tenantSessionEvents.send($0) })
        subscriptionManager = defaultSubscriptionManager

        _delegate = DuckDuckGoVPNAppDelegate(subscriptionManager: subscriptionManager,
                                             tenantSessionMinter: defaultSubscriptionManager,
                                             tenantSessionState: TenantSessionState(userDefaults: subscriptionUserDefaults),
                                             tenantSessionEvents: tenantSessionEvents.eraseToAnyPublisher(),
                                             subscriptionEnvironment: subscriptionEnvironment)

        super.init()

        setupPixelKit()
        self.delegate = _delegate
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    private func setupPixelKit() {
        let pixelSource = AppVersion.isAppStoreBuild ? "vpnAgentAppStore" : "vpnAgent"
        let internalUserDecider = DefaultInternalUserDecider(store: UserDefaults.appConfiguration)
        let channel = StandardApplicationBuildType().channelName(isInternalUser: internalUserDecider.isInternalUser)
        let userAgent = UserAgent.duckDuckGoUserAgent()

        PixelKit.setUp(dryRun: PixelKitConfig.isDryRun(isProductionBuild: BuildFlags.isProductionBuild),
                       appVersion: AppVersion.shared.versionNumber,
                       source: pixelSource,
                       session: "vpn-agent",
                       channel: channel,
                       defaultHeaders: [:],
                       defaults: UserDefaults.netP) { (pixelName: String, headers: [String: String], parameters: [String: String], _, _, onComplete: @escaping PixelKit.CompletionBlock) in

            let url = URL.pixelUrl(forPixelNamed: pixelName)
            let apiHeaders = APIRequest.Headers(userAgent: userAgent, additionalHeaders: headers)
            let configuration = APIRequest.Configuration(url: url, method: .get, queryParameters: parameters, headers: apiHeaders)
            let request = APIRequest(configuration: configuration)

            request.fetch { _, error in
                onComplete(error == nil, error)
            }
        }
    }
}

@main
final class DuckDuckGoVPNAppDelegate: NSObject, NSApplicationDelegate {

    private static let recentThreshold: TimeInterval = 5.0

    private let appLauncher = AppLauncher()
    private let subscriptionManager: any SubscriptionManager
    private let tenantSessionMinter: any TenantSessionMinting
    private let tenantSessionState: TenantSessionState
    private let tenantSessionEvents: AnyPublisher<TenantSessionEvent, Never>
    private let tunnelSessionRecord = TenantTunnelSessionRecord(userDefaults: .standard)
    private var tenantSessionAuthorityMonitor: TenantSessionAuthorityMonitor?
    @MainActor private var isRestartingForAdoptedSession = false

    private let configurationStore = ConfigurationStore()
    private let configurationManager: ConfigurationManager
    private var configurationSubscription: AnyCancellable?
    private let privacyConfigurationManager = VPNPrivacyConfigurationManager(internalUserDecider: DefaultInternalUserDecider(store: UserDefaults.appConfiguration))
    private let featureFlagOverridesPublishingHandler = FeatureFlagOverridesPublishingHandler<FeatureFlag>()
    private lazy var featureFlagger = DefaultFeatureFlagger(
        internalUserDecider: privacyConfigurationManager.internalUserDecider,
        privacyConfigManager: privacyConfigurationManager,
        localOverrides: FeatureFlagLocalOverrides(
            keyValueStore: UserDefaults.appConfiguration,
            actionHandler: featureFlagOverridesPublishingHandler
        ),
        experimentManager: nil,
        for: FeatureFlag.self)
    private let wideEventVPNAppStorageSuiteName: String = "com.duckduckgo.vpn.wideEvent"
    private lazy var wideEvent = WideEvent(
        useMockRequests: {
            let buildType = StandardApplicationBuildType()
            return buildType.isDebugBuild || buildType.isReviewBuild || buildType.isAlphaBuild
        }(),
        storage: WideEventUserDefaultsStorage(userDefaults: UserDefaults(suiteName: wideEventVPNAppStorageSuiteName) ?? .standard),
        featureFlagProvider: WideEventFeatureFlagAdapter(featureFlagger: featureFlagger)
    )

    public init(subscriptionManager: any SubscriptionManager,
                tenantSessionMinter: any TenantSessionMinting,
                tenantSessionState: TenantSessionState,
                tenantSessionEvents: AnyPublisher<TenantSessionEvent, Never>,
                subscriptionEnvironment: SubscriptionEnvironment) {
        self.subscriptionManager = subscriptionManager
        self.tenantSessionMinter = tenantSessionMinter
        self.tenantSessionState = tenantSessionState
        self.tenantSessionEvents = tenantSessionEvents
        self.tunnelSettings = VPNSettings(defaults: .netP)
        self.tunnelSettings.alignTo(subscriptionEnvironment: subscriptionEnvironment)
        self.configurationManager = ConfigurationManager(privacyConfigManager: privacyConfigurationManager, fetcher: ConfigurationFetcher(store: configurationStore, configurationURLProvider: VPNAgentConfigurationURLProvider(), eventMapping: ConfigurationManager.configurationDebugEvents), store: configurationStore)
        super.init()

        let tokenFound = subscriptionManager.isUserAuthenticated
        if tokenFound {
            Logger.networkProtection.debug("🟢 VPN Agent found")
        } else {
            Logger.networkProtection.error("🔴 VPN Agent found no token")
        }
    }

    private var cancellables = Set<AnyCancellable>()
    private var systemExtensionStateObserver: AnyObject?
    private lazy var networkExtensionController = NetworkExtensionController(sysexBundleID: Self.tunnelSysexBundleID, featureFlagger: featureFlagger)
    private let vpnAppState = VPNAppState(defaults: .netP)
    private let tunnelSettings: VPNSettings
    private lazy var userDefaults = UserDefaults.netP
    private let proxySettings: TransparentProxySettings = TransparentProxySettings(defaults: .netP)

    @MainActor
    private lazy var vpnProxyLauncher = VPNProxyLauncher(
        tunnelController: tunnelController,
        proxyController: proxyController)

    @MainActor
    private lazy var proxyController: TransparentProxyController = {
        let eventHandler = TransparentProxyControllerEventHandler(logger: .transparentProxyLogger)

        let controller = TransparentProxyController(
            extensionResolver: proxyExtensionResolver,
            vpnAppState: vpnAppState,
            settings: proxySettings,
            eventHandler: eventHandler) { [weak self] manager in
                guard let self else { return }

                manager.localizedDescription = "DuckDuckGo VPN Proxy"

                if !manager.isEnabled {
                    manager.isEnabled = true
                }

                let extensionBundleID = await proxyExtensionResolver.activeExtensionBundleID

                manager.protocolConfiguration = {
                    let protocolConfiguration = manager.protocolConfiguration as? NETunnelProviderProtocol ?? NETunnelProviderProtocol()
                    protocolConfiguration.serverAddress = "127.0.0.1" // Dummy address... the NetP service will take care of grabbing a real server
                    protocolConfiguration.providerBundleIdentifier = extensionBundleID

                    // always-on
                    protocolConfiguration.disconnectOnSleep = false

                    // kill switch
                    // protocolConfiguration.enforceRoutes = false

                    // this setting breaks Connection Tester
                    // protocolConfiguration.includeAllNetworks = settings.includeAllNetworks

                    // This is intentionally not used but left here for documentation purposes.
                    // The reason for this is that we want to have full control of the routes that
                    // are excluded, so instead of using this setting we're just configuring the
                    // excluded routes through our VPNSettings class, which our extension reads directly.
                    // protocolConfiguration.excludeLocalNetworks = settings.excludeLocalNetworks

                    return protocolConfiguration
                }()
            }

        return controller
    }()

    private static let tunnelSysexBundleID = Bundle.tunnelSysexBundleID
    private static let tunnelAppexBundleID = Bundle.tunnelAppexBundleID
    private static let proxySysexBundleID = Bundle.tunnelSysexBundleID
    private static let proxyAppexBundleID = Bundle.proxyAppexBundleID

    private let tunnelExtensions: VPNExtensionResolver.AvailableExtensions = {
        if AppVersion.isAppStoreBuild {
            return .both(appexBundleID: tunnelAppexBundleID, sysexBundleID: tunnelSysexBundleID)
        } else {
            return .sysex(sysexBundleID: tunnelSysexBundleID)
        }
    }()

    private let proxyExtensions: VPNExtensionResolver.AvailableExtensions = {
        if AppVersion.isAppStoreBuild {
            return .both(appexBundleID: proxyAppexBundleID, sysexBundleID: proxySysexBundleID)
        } else {
            return .sysex(sysexBundleID: proxySysexBundleID)
        }
    }()

    @MainActor
    private lazy var proxyExtensionResolver = VPNExtensionResolver(
        availableExtensions: proxyExtensions,
        featureFlagger: featureFlagger,
        isConfigurationInstalled: tunnelController.isConfigurationInstalled(extensionBundleID:))

    @MainActor
    private lazy var tunnelController = NetworkProtectionTunnelController(
        availableExtensions: tunnelExtensions,
        networkExtensionController: networkExtensionController,
        featureFlagger: featureFlagger,
        settings: tunnelSettings,
        defaults: userDefaults,
        wideEvent: wideEvent,
        subscriptionManager: subscriptionManager,
        tenantSessionMinter: tenantSessionMinter,
        tunnelSessionRecord: tunnelSessionRecord,
        vpnAppState: vpnAppState)

    /// An IPC server that provides access to the tunnel controller.
    ///
    /// This is used by our main app to control the tunnel through the VPN login item.
    ///
    @MainActor
    private lazy var tunnelControllerIPCService: TunnelControllerIPCService = {
        let ipcServer = TunnelControllerIPCService(
            tunnelController: tunnelController,
            uninstaller: vpnUninstaller,
            networkExtensionController: networkExtensionController,
            statusReporter: statusReporter)
        ipcServer.activate()
        return ipcServer
    }()

    @MainActor
    private lazy var statusObserver = ConnectionStatusObserverThroughSession(
        tunnelSessionProvider: tunnelController,
        platformSnoozeTimingStore: NetworkProtectionSnoozeTimingStore(userDefaults: .netP),
        platformNotificationCenter: NSWorkspace.shared.notificationCenter,
        platformDidWakeNotification: NSWorkspace.didWakeNotification)

    @MainActor
    private lazy var statusReporter: NetworkProtectionStatusReporter = {
        let vpnEnabledObserver = VPNEnabledObserverThroughSession(
            tunnelSessionProvider: tunnelController,
            extensionResolver: tunnelController.extensionResolver,
            platformSnoozeTimingStore: NetworkProtectionSnoozeTimingStore(userDefaults: .netP),
            platformNotificationCenter: NSWorkspace.shared.notificationCenter,
            platformDidWakeNotification: NSWorkspace.didWakeNotification)

        let errorObserver = ConnectionErrorObserverThroughSession(
            tunnelSessionProvider: tunnelController,
            platformNotificationCenter: NSWorkspace.shared.notificationCenter,
            platformDidWakeNotification: NSWorkspace.didWakeNotification)

        let serverInfoObserver = ConnectionServerInfoObserverThroughSession(
            tunnelSessionProvider: tunnelController,
            platformNotificationCenter: NSWorkspace.shared.notificationCenter,
            platformDidWakeNotification: NSWorkspace.didWakeNotification)

        let dataVolumeObserver = DataVolumeObserverThroughSession(
            tunnelSessionProvider: tunnelController,
            platformNotificationCenter: NSWorkspace.shared.notificationCenter,
            platformDidWakeNotification: NSWorkspace.didWakeNotification)

        return DefaultNetworkProtectionStatusReporter(
            vpnEnabledObserver: vpnEnabledObserver,
            statusObserver: statusObserver,
            serverInfoObserver: serverInfoObserver,
            connectionErrorObserver: errorObserver,
            connectivityIssuesObserver: DisabledConnectivityIssueObserver(),
            controllerErrorMessageObserver: ControllerErrorMesssageObserverThroughDistributedNotifications(),
            dataVolumeObserver: dataVolumeObserver,
            knownFailureObserver: KnownFailureObserverThroughDistributedNotifications()
        )
    }()

    private let vpnNotificationsObserver = VPNNotificationsObserver()

    @MainActor
    private lazy var vpnAppEventsHandler = {
        VPNAppEventsHandler(tunnelController: tunnelController, appState: vpnAppState)
    }()

    @MainActor
    private lazy var vpnUninstaller: VPNUninstaller = {
        VPNUninstaller(
            tunnelController: tunnelController,
            networkExtensionController: networkExtensionController)
    }()

    /// The status bar NetworkProtection menu
    ///
    /// For some reason the App will crash if this is initialized right away, which is why it was changed to be lazy.
    ///
    @MainActor
    private lazy var networkProtectionMenu: StatusBarMenu = {
        makeStatusBarMenu()
    }()

    // MARK: - VPN Update offering

    private func refreshVPNUpdateOffered() {
        refreshVPNUpdateOffered(isUsingSystemExtension: vpnAppState.isUsingSystemExtension)
    }

    private func refreshVPNUpdateOffered(isUsingSystemExtension: Bool) {
        let newValue = featureFlagger.isFeatureOn(.networkProtectionAppStoreSysexMessage) && !isUsingSystemExtension

        isExtensionUpdateOfferedSubject.send(newValue)
    }

    private lazy var isExtensionUpdateOfferedSubject: CurrentValueSubject<Bool, Never> = {
        guard AppVersion.isAppStoreBuild else {
            return CurrentValueSubject(false)
        }

        let initialValue = featureFlagger.isFeatureOn(.networkProtectionAppStoreSysexMessage)
            && !vpnAppState.isUsingSystemExtension

        let isExtensionUpdateOfferedSubject = CurrentValueSubject<Bool, Never>(initialValue)

        return isExtensionUpdateOfferedSubject
    }()

    private func statusViewSubmenu() -> [StatusBarMenu.MenuItem] {
        let appLauncher = AppLauncher()
        let proxySettings = TransparentProxySettings(defaults: .netP)
        let excludedAppsMinusDBPAgent = proxySettings.excludedApps.filter { $0 != Bundle.main.dbpBackgroundAgentBundleId }

        var menuItems = [StatusBarMenu.MenuItem]()

        if UserDefaults.netP.networkProtectionOnboardingStatus == .completed {
            menuItems.append(
                .text(icon: Image(.settings16), title: UserText.vpnStatusViewVPNSettingsMenuItemTitle, action: {
                    try? await appLauncher.launchApp(withCommand: VPNAppLaunchCommand.showSettings)
                }))
        }

        if vpnAppState.isUsingSystemExtension {
            menuItems.append(contentsOf: [
                .textWithDetail(
                    icon: Image(.window16),
                    title: UserText.vpnStatusViewExcludedAppsMenuItemTitle,
                    detail: "(\(excludedAppsMinusDBPAgent.count))",
                    action: { [weak self] in

                        try? await self?.appLauncher.launchApp(withCommand: VPNAppLaunchCommand.manageExcludedApps)
                    }),
                .textWithDetail(
                    icon: Image(.globe16),
                    title: UserText.vpnStatusViewExcludedDomainsMenuItemTitle,
                    detail: "(\(proxySettings.excludedDomains.count))",
                    action: { [weak self] in

                        try? await self?.appLauncher.launchApp(withCommand: VPNAppLaunchCommand.manageExcludedDomains)
                    }),
                .divider()
            ])
        }

        menuItems.append(contentsOf: [
            .text(icon: Image(.help16), title: UserText.vpnStatusViewFAQMenuItemTitle, action: { [weak self] in
                try? await self?.appLauncher.launchApp(withCommand: VPNAppLaunchCommand.showFAQ)
            }),
            .text(icon: Image(.support16), title: UserText.vpnStatusViewSendFeedbackMenuItemTitle, action: { [weak self] in
                try? await self?.appLauncher.launchApp(withCommand: VPNAppLaunchCommand.shareFeedback)
            })
        ])

        return menuItems
    }

    @MainActor
    private func makeStatusBarMenu() -> StatusBarMenu {
        let buildType = StandardApplicationBuildType()
        let iconProvider: IconProvider
        if buildType.isDebugBuild {
            iconProvider = DebugMenuIconProvider()
        } else if buildType.isReviewBuild {
            iconProvider = ReviewMenuIconProvider()
        } else {
            iconProvider = MenuIconProvider()
        }

        let onboardingStatusPublisher = UserDefaults.netP.publisher(for: \.networkProtectionOnboardingStatusRawValue).map { rawValue in
            OnboardingStatus(rawValue: rawValue) ?? .default
        }.eraseToAnyPublisher()

        let model = StatusBarMenuModel(vpnSettings: .init(defaults: .netP))
        let uiActionHandler = VPNUIActionHandler(
            appLauncher: appLauncher,
            proxySettings: proxySettings)

        let menuItems = { [weak self] () -> [NetworkProtectionStatusView.Model.MenuItem] in
            guard let self else { return [] }
            return statusViewSubmenu()
        }

        let isExtensionUpdateOfferedPublisher = CurrentValuePublisher<Bool, Never>(
            initialValue: isExtensionUpdateOfferedSubject.value,
            publisher: isExtensionUpdateOfferedSubject.eraseToAnyPublisher())

        // Make sure that if the user switches to sysex or vice-versa, we update
        // the offering message.
        vpnAppState.isUsingSystemExtensionPublisher
            .sink { [weak self] value in
                self?.refreshVPNUpdateOffered(isUsingSystemExtension: value)
            }
            .store(in: &cancellables)

        return StatusBarMenu(
            model: model,
            onboardingStatusPublisher: onboardingStatusPublisher,
            statusReporter: statusReporter,
            controller: tunnelController,
            iconProvider: iconProvider,
            uiActionHandler: uiActionHandler,
            menuItems: menuItems,
            agentLoginItem: nil,
            isMenuBarStatusView: true,
            isExtensionUpdateOfferedPublisher: isExtensionUpdateOfferedPublisher,
            userDefaults: .netP,
            locationFormatter: DefaultVPNLocationFormatter(),
            isStrictRoutingAvailable: featureFlagger.isFeatureOn(.vpnStrictRoutingToggle),
            onWillShowPopover: { [weak self] in
                await self?.tunnelController.refreshSystemState()
            },
            uninstallHandler: { [weak self] _ in
                guard let self else { return }

                do {
                    try await self.vpnUninstaller.uninstall(showNotification: true)
                    exit(EXIT_SUCCESS)
                } catch {
                    // Intentional no-op: we already anonymously track VPN uninstallation failures using
                    // pixels within the vpn uninstaller.
                }
            },
            buttonClickedHandler: {
                PixelKit.fire(SubscriptionPixel.subscriptionMenuBarVPNButtonClicked)
            },
            popoverShownHandler: {
                PixelKit.fire(SubscriptionPixel.subscriptionMenuBarVPNPopoverShown)
            },
            subscriptionExpiredViewAppearHandler: {
                PixelKit.fire(SubscriptionPixel.subscriptionMenuBarVPNPopoverExpiredViewShown)
            },
            subscriptionExpiredViewSubscribeButtonClickPixelHandler: {
                PixelKit.fire(SubscriptionPixel.subscriptionMenuBarVPNPopoverExpiredViewSubscribeButtonClicked)
            },
            subscribeButtonOrigin: SubscriptionFunnelOrigin.vpnMenuBarRevoked.rawValue
        )
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {

        APIRequest.Headers.setUserAgent(UserAgent.duckDuckGoUserAgent())
        Logger.networkProtection.log("DuckDuckGoVPN started")

        vpnNotificationsObserver.startObservingVPNStatusChanges()

        // Setup Remote Configuration
        configurationManager.start()
        // Load cached config (if any)
        privacyConfigurationManager.reload(etag: configurationStore.loadEtag(for: .privacyConfiguration), data: configurationStore.loadData(for: .privacyConfiguration))

        // It's important for this to be set-up after the privacy configuration is loaded
        // as it relies on it for the remote feature flag.
        TipKitAppEventHandler(featureFlagger: featureFlagger).appDidFinishLaunching()

        setupMenuVisibility()

        Task { @MainActor in
            // Initialize lazy properties
            _ = tunnelControllerIPCService
            _ = vpnProxyLauncher

            setupSystemExtensionStateObserver()
            await tunnelController.refreshSystemState()

            vpnAppEventsHandler.appDidFinishLaunching()

            let launchInformation = LoginItemLaunchInformation(agentBundleID: Bundle.main.bundleIdentifier!, defaults: .netP)
            let launchedOnStartup = launchInformation.wasLaunchedByStartup
            launchInformation.update()

            setUpSubscriptionMonitoring()
            setUpTenantSessionReactions()

            if launchedOnStartup {
                Task {
                    let isConnected = await tunnelController.isConnected

                    if !isConnected && tunnelSettings.connectOnLogin {
                        await tunnelController.start()
                    }
                }
            }
        }
    }

    @MainActor
    private func setupSystemExtensionStateObserver() {
        guard #available(macOS 15.1, *),
              systemExtensionStateObserver == nil else {
            return
        }

        let observer = networkExtensionController.makeSystemExtensionActivationStateObserver { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                await self?.tunnelController.refreshSystemState()
            }
        }

        do {
            try observer.start()
            systemExtensionStateObserver = observer
        } catch {
            Logger.networkProtection.error("Failed to observe VPN system extension state: \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    private func setupMenuVisibility() {
        if tunnelSettings.showInMenuBar {
            refreshVPNUpdateOffered()
            networkProtectionMenu.show()
        } else {
            networkProtectionMenu.hide()
        }

        tunnelSettings.showInMenuBarPublisher.sink { [weak self] showInMenuBar in
            Task { @MainActor in
                if showInMenuBar {
                    self?.networkProtectionMenu.show()
                } else {
                    self?.networkProtectionMenu.hide()
                }
            }
        }.store(in: &cancellables)
    }

    private lazy var entitlementMonitor = NetworkProtectionEntitlementMonitor()

    private func setUpSubscriptionMonitoring() {

        var isUserAuthenticated: Bool
        let entitlementsCheck: () async -> Swift.Result<Bool, Error>
        isUserAuthenticated = subscriptionManager.isUserAuthenticated
        entitlementsCheck = {
            do {
                let tokenContainer = try await self.subscriptionManager.getTokenContainer(policy: .localValid)
                let isNetworkProtectionEnabled = tokenContainer.decodedAccessToken.hasEntitlement(.networkProtection)
                Logger.networkProtection.log("NetworkProtectionEnabled if: \( isNetworkProtectionEnabled ? "Enabled" : "Disabled", privacy: .public)")
                return .success(isNetworkProtectionEnabled)
            } catch {
                return .failure(error)
            }
        }
        guard isUserAuthenticated else { return }

        Task {
            await entitlementMonitor.start(entitlementCheck: entitlementsCheck) { [weak self] result in
                switch result {
                case .validEntitlement:
                    UserDefaults.netP.networkProtectionEntitlementsExpired = false
                case .invalidEntitlement:
                    UserDefaults.netP.networkProtectionEntitlementsExpired = true

                    guard let self else { return }
                    Task {
                        let isConnected = await self.tunnelController.isConnected
                        if isConnected {
                            await self.tunnelController.stop()
                            DistributedNotificationCenter.default().post(.showExpiredEntitlementNotification)
                        }
                    }
                case .error:
                    break
                }
            }
        }
    }

    // MARK: - Tenant Session

    @MainActor
    private func setUpTenantSessionReactions() {
        let subscriptionManager = self.subscriptionManager
        tenantSessionAuthorityMonitor = TenantSessionAuthorityMonitor(
            state: tenantSessionState,
            signaling: DarwinTenantSessionSignaling(),
            getTokenContainer: { try await subscriptionManager.getTokenContainer(policy: $0) },
            onSessionMissing: { [weak self] in await self?.handleMissingTenantSession() })

        tenantSessionEvents
            .filter { $0 == .adoptedFromInbox }
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.restartTunnelIfAdoptedSessionChangedAccount()
                }
            }
            .store(in: &cancellables)
    }

    /// Stops the tunnel when it's connected, and makes its next start delete the tunnel's token session.
    @MainActor
    private func handleMissingTenantSession() async {
        Logger.networkProtection.log("Tenant session missing after a sign-out, the next tunnel start deletes the tunnel token container")
        tunnelSessionRecord.requestReset()
        if await tunnelController.isConnected {
            Logger.networkProtection.log("Tenant session missing after a sign-out, stopping the tunnel")
            await tunnelController.stop()
        }
    }

    /// Restarts the connected tunnel when the adopted token session belongs to another account than the session last sent to the tunnel.
    @MainActor
    private func restartTunnelIfAdoptedSessionChangedAccount() async {
        guard !isRestartingForAdoptedSession else { return }
        isRestartingForAdoptedSession = true
        defer { isRestartingForAdoptedSession = false }

        guard let adoptedSession = try? await subscriptionManager.getTokenContainer(policy: .local) else { return }
        let isConnected = await tunnelController.isConnected
        guard tunnelSessionRecord.shouldRestartTunnel(adoptedExternalID: adoptedSession.decodedAccessToken.externalID,
                                                      isTunnelConnected: isConnected) else {
            return
        }
        Logger.networkProtection.log("Adopted a tenant session for another account, restarting the tunnel")
        await tunnelController.restart()
    }
}
