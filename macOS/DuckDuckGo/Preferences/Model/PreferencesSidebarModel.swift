//
//  PreferencesSidebarModel.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import BrowserServicesKit
import Common
import FoundationExtensions
import Combine
import DDGSync
import FeatureFlags_macOS
import SwiftUI
import Networking
import Subscription
import NetworkProtectionIPC
import LoginItems
import PixelKit
import PreferencesUI_macOS
import PrivacyConfig
import SubscriptionUI
import WebExtensions
import os.log

protocol AIFeaturesStatusProviding: AnyObject {
    var isAIFeaturesEnabled: Bool { get }
    var isAIFeaturesEnabledPublisher: AnyPublisher<Bool, Never> { get }
}

extension AIChatPreferences: AIFeaturesStatusProviding {}

final class PreferencesSidebarModel: ObservableObject {

    let tabSwitcherTabs: [Tab.TabContent]

    @Published private(set) var sections: [PreferencesSection] = []

    @Published private(set) var scrollTarget: PreferencesScrollAnchor?
    @Published private(set) var websitePermissionTarget: WebsitePermissionCategory?

    @Published var syncSource: SyncSettingsLaunch?
    @Published var selectedTabIndex: Int = 0
    @Published private(set) var selectedPane: PreferencePaneIdentifier = .defaultBrowser {
        didSet {
            isInitialSelectedPanePixelFired = true

            switch selectedPane {
            case .aiChat:
                pixelFiring?.fire(AIChatPixel.aiChatSettingsDisplayed, frequency: .dailyAndCount)
            case .subscription where winBackOfferVisibilityManager.isOfferAvailable:
                pixelFiring?.fire(SubscriptionPixel.subscriptionWinBackOfferSettingsPageShown)
            case .emailProtection:
                pixelFiring?.fire(
                    SettingsPixel.settingsPaneOpened(selectedPane),
                    frequency: .dailyAndStandard,
                    options: .parameters(["subscribed": String(subscriptionManager.isUserAuthenticated)])
                )
            default:
                pixelFiring?.fire(SettingsPixel.settingsPaneOpened(selectedPane), frequency: .daily)
            }
        }
    }

    let vpnTunnelIPCClient: VPNControllerXPCClient
    let subscriptionManager: any SubscriptionManager
    let settingsIconProvider: SettingsIconsProviding
    let defaultBrowserPreferences: DefaultBrowserPreferences
    let downloadsPreferences: DownloadsPreferences
    let searchPreferences: SearchPreferences
    let tabsPreferences: TabsPreferences
    let webTrackingProtectionPreferences: WebTrackingProtectionPreferences
    let cookiePopupProtectionPreferences: CookiePopupProtectionPreferences
    let aiChatPreferences: AIChatPreferences
    let aboutPreferences: AboutPreferences
    let dockPreferences: DockPreferencesModel
    let accessibilityPreferences: AccessibilityPreferences
    let duckPlayerPreferences: DuckPlayerPreferences
    let youTubeAdBlockingPreferences: YouTubeAdBlockingPreferences

    @Published private(set) var currentSubscriptionState: PreferencesSidebarSubscriptionState = .init()

    private let personalInformationRemovalSubject = PassthroughSubject<StatusIndicator, Never>()
    public let personalInformationRemovalUpdates: AnyPublisher<StatusIndicator, Never>

    private let identityTheftRestorationSubject = PassthroughSubject<StatusIndicator, Never>()
    public let identityTheftRestorationUpdates: AnyPublisher<StatusIndicator, Never>

    private let paidAIChatSubject = PassthroughSubject<StatusIndicator, Never>()
    public let paidAIChatUpdates: AnyPublisher<StatusIndicator, Never>

    public var aiFeaturesEnabledUpdates: AnyPublisher<Bool, Never> {
        aiChatPreferences.isAIFeaturesEnabledPublisher
    }

    private let notificationCenter: NotificationCenter
    private let pixelFiring: PixelFiring?
    private var isInitialSelectedPanePixelFired = false
    private let featureFlagger: FeatureFlagger
    private let winBackOfferVisibilityManager: WinBackOfferVisibilityManaging
    private let partnershipsHubProvider: any PartnershipsHubProviding
    private let webExtensionAvailability: WebExtensionAvailabilityProviding?

    var selectedTabContent: AnyPublisher<Tab.TabContent, Never> {
        $selectedTabIndex.map { [tabSwitcherTabs] in tabSwitcherTabs[$0] }.eraseToAnyPublisher()
    }

    // MARK: - Initializers

    init(
        loadSections: @escaping (PreferencesSidebarSubscriptionState) -> [PreferencesSection],
        tabSwitcherTabs: [Tab.TabContent],
        privacyConfigurationManager: PrivacyConfigurationManaging,
        syncService: DDGSyncing,
        vpnTunnelIPCClient: VPNControllerXPCClient = .shared,
        subscriptionManager: any SubscriptionManager,
        notificationCenter: NotificationCenter = .default,
        featureFlagger: FeatureFlagger,
        settingsIconProvider: SettingsIconsProviding = NSApp.delegateTyped.themeManager.theme.iconsProvider.settingsIconProvider,
        pixelFiring: PixelFiring?,
        defaultBrowserPreferences: DefaultBrowserPreferences,
        downloadsPreferences: DownloadsPreferences,
        searchPreferences: SearchPreferences,
        tabsPreferences: TabsPreferences,
        webTrackingProtectionPreferences: WebTrackingProtectionPreferences,
        cookiePopupProtectionPreferences: CookiePopupProtectionPreferences,
        aiChatPreferences: AIChatPreferences,
        aboutPreferences: AboutPreferences,
        dockPreferences: DockPreferencesModel,
        accessibilityPreferences: AccessibilityPreferences,
        duckPlayerPreferences: DuckPlayerPreferences,
        youTubeAdBlockingPreferences: YouTubeAdBlockingPreferences,
        winBackOfferVisibilityManager: WinBackOfferVisibilityManaging,
        partnershipsHubProvider: (any PartnershipsHubProviding)? = nil,
        webExtensionAvailability: WebExtensionAvailabilityProviding? = nil,
        subscriptionStateSimulator: SubscriptionStateSimulating? = nil
    ) {
        self.loadSections = loadSections
        self.subscriptionStateSimulator = subscriptionStateSimulator
        self.tabSwitcherTabs = tabSwitcherTabs
        self.vpnTunnelIPCClient = vpnTunnelIPCClient
        self.subscriptionManager = subscriptionManager
        self.notificationCenter = notificationCenter
        self.settingsIconProvider = settingsIconProvider
        self.pixelFiring = pixelFiring
        self.featureFlagger = featureFlagger
        self.defaultBrowserPreferences = defaultBrowserPreferences
        self.downloadsPreferences = downloadsPreferences
        self.searchPreferences = searchPreferences
        self.tabsPreferences = tabsPreferences
        self.webTrackingProtectionPreferences = webTrackingProtectionPreferences
        self.cookiePopupProtectionPreferences = cookiePopupProtectionPreferences
        self.aiChatPreferences = aiChatPreferences
        self.aboutPreferences = aboutPreferences
        self.dockPreferences = dockPreferences
        self.accessibilityPreferences = accessibilityPreferences
        self.duckPlayerPreferences = duckPlayerPreferences
        self.youTubeAdBlockingPreferences = youTubeAdBlockingPreferences
        self.winBackOfferVisibilityManager = winBackOfferVisibilityManager
        self.webExtensionAvailability = webExtensionAvailability
        // Built here rather than taken from every call site: it composes dependencies this
        // initializer already has. Tests inject their own.
        self.partnershipsHubProvider = partnershipsHubProvider ?? DefaultPartnershipsHubProvider(
            privacyConfigurationManager: privacyConfigurationManager,
            featureFlagger: featureFlagger,
            fallbackURL: { subscriptionManager.url(for: .partnershipsHub) }
        )

        self.personalInformationRemovalUpdates = personalInformationRemovalSubject.eraseToAnyPublisher()
        self.identityTheftRestorationUpdates = identityTheftRestorationSubject.eraseToAnyPublisher()
        self.paidAIChatUpdates = paidAIChatSubject.eraseToAnyPublisher()

        resetTabSelectionIfNeeded()

        refreshSections()

        subscribeToFeatureFlagChanges(syncService: syncService,
                                      privacyConfigurationManager: privacyConfigurationManager)
        subscribeToPartnershipsHubChanges(privacyConfigurationManager: privacyConfigurationManager)
        subscribeToSubscriptionChanges()
        subscribeToAIChatFeaturesChanges()

        forceSelectedPanePixelIfNeeded()
    }

    @MainActor
    convenience init(
        tabSwitcherTabs: [Tab.TabContent] = Tab.TabContent.displayableTabTypes,
        privacyConfigurationManager: PrivacyConfigurationManaging,
        featureFlagger: FeatureFlagger,
        syncService: DDGSyncing,
        vpnGatekeeper: VPNFeatureGatekeeper,
        includeDuckPlayer: Bool,
        includeAIChat: Bool,
        userDefaults: UserDefaults = .netP,
        subscriptionManager: any SubscriptionManager,
        defaultBrowserPreferences: DefaultBrowserPreferences,
        downloadsPreferences: DownloadsPreferences,
        searchPreferences: SearchPreferences,
        tabsPreferences: TabsPreferences,
        webTrackingProtectionPreferences: WebTrackingProtectionPreferences,
        cookiePopupProtectionPreferences: CookiePopupProtectionPreferences,
        aiChatPreferences: AIChatPreferences,
        aboutPreferences: AboutPreferences,
        dockPreferences: DockPreferencesModel,
        accessibilityPreferences: AccessibilityPreferences,
        duckPlayerPreferences: DuckPlayerPreferences,
        youTubeAdBlockingPreferences: YouTubeAdBlockingPreferences,
        winBackOfferVisibilityManager: WinBackOfferVisibilityManaging,
        adBlockingAvailability: AdBlockingAvailabilityProviding,
        webExtensionAvailability: WebExtensionAvailabilityProviding,
        subscriptionStateSimulator: SubscriptionStateSimulating? = nil
    ) {
        let loadSections = { currentSubscriptionFeatures in
            return PreferencesSection.defaultSections(
                includingDuckPlayer: includeDuckPlayer,
                includingSync: syncService.featureFlags.contains(.userInterface),
                includingAIChat: includeAIChat,
                includingYouTubeAdBlocking: adBlockingAvailability.isFeatureSupported,
                includingWebsitePermissions: featureFlagger.isFeatureOn(.websitePermissionsSettings),
                includingExtensions: webExtensionAvailability.isExtensionManagementAvailable,
                subscriptionState: currentSubscriptionFeatures
            )
        }

        self.init(loadSections: loadSections,
                  tabSwitcherTabs: tabSwitcherTabs,
                  privacyConfigurationManager: privacyConfigurationManager,
                  syncService: syncService,
                  subscriptionManager: subscriptionManager,
                  featureFlagger: featureFlagger,
                  pixelFiring: PixelKit.shared,
                  defaultBrowserPreferences: defaultBrowserPreferences,
                  downloadsPreferences: downloadsPreferences,
                  searchPreferences: searchPreferences,
                  tabsPreferences: tabsPreferences,
                  webTrackingProtectionPreferences: webTrackingProtectionPreferences,
                  cookiePopupProtectionPreferences: cookiePopupProtectionPreferences,
                  aiChatPreferences: aiChatPreferences,
                  aboutPreferences: aboutPreferences,
                  dockPreferences: dockPreferences,
                  accessibilityPreferences: accessibilityPreferences,
                  duckPlayerPreferences: duckPlayerPreferences,
                  youTubeAdBlockingPreferences: youTubeAdBlockingPreferences,
                  winBackOfferVisibilityManager: winBackOfferVisibilityManager,
                  webExtensionAvailability: webExtensionAvailability,
                  subscriptionStateSimulator: subscriptionStateSimulator
        )
    }

    public func onAppear() {
        refreshSubscriptionStateAndSectionsIfNeeded()

        guard winBackOfferVisibilityManager.isOfferAvailable else {
            return
        }

        pixelFiring?.fire(SubscriptionPixel.subscriptionWinBackOfferSettingsSidebarBadgeShown)
    }

    // MARK: - Setup

    private func subscribeToFeatureFlagChanges(syncService: DDGSyncing,
                                               privacyConfigurationManager: PrivacyConfigurationManaging) {
        let duckPlayerFeatureFlagDidChange = featureFlagDidChange(with: privacyConfigurationManager, on: .duckPlayer)
        let aiChatFeatureFlagDidChange = featureFlagDidChange(with: privacyConfigurationManager, on: .aiChat)
        let youTubeAdBlockingFeatureFlagDidChange = featureFlagDidChange(with: privacyConfigurationManager, on: .adBlockingExtension)
        let websitePermissionsFeatureFlagDidChange = featureFlagger.updatesPublisher
            .map { [weak featureFlagger] in featureFlagger?.isFeatureOn(.websitePermissionsSettings) == true }
            .prepend(featureFlagger.isFeatureOn(.websitePermissionsSettings))
            .removeDuplicates()
            .dropFirst()
            .asVoid()
        let extensionsFeatureFlagDidChange = featureFlagger.updatesPublisher
            .map { [webExtensionAvailability] in webExtensionAvailability?.isExtensionManagementAvailable == true }
            .prepend(webExtensionAvailability?.isExtensionManagementAvailable == true)
            .removeDuplicates()
            .dropFirst()
            .asVoid()

        let syncFeatureFlagsDidChange = syncService.featureFlagsPublisher.map { $0.contains(.userInterface) }
            .removeDuplicates()
            .asVoid()

        Publishers.Merge(duckPlayerFeatureFlagDidChange, syncFeatureFlagsDidChange)
            .merge(with: aiChatFeatureFlagDidChange)
            .merge(with: youTubeAdBlockingFeatureFlagDidChange)
            .merge(with: websitePermissionsFeatureFlagDidChange)
            .merge(with: extensionsFeatureFlagDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshSections()
            }
            .store(in: &cancellables)

        subscribeToLocalFeatureFlagOverrideChanges()
    }

    private func subscribeToLocalFeatureFlagOverrideChanges() {
        if let overridesHandler = featureFlagger.localOverrides?.actionHandler as? FeatureFlagOverridesPublishingHandler<FeatureFlag> {
            overridesHandler.flagDidChangePublisher
                .filter { flag, _ in flag == .adBlockingExtension }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.refreshSections()
                }
                .store(in: &cancellables)

            // Goes through the subscription-state refresh rather than `refreshSections()`, because
            // the Subscriber Offers entry point's visibility is carried in the subscription state.
            overridesHandler.flagDidChangePublisher
                .filter { flag, _ in flag == .partnershipsHub }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.refreshSubscriptionStateAndSectionsIfNeeded()
                }
                .store(in: &cancellables)
        }
    }

    /// `featureFlagDidChange(with:on:)` watches a parent feature's enabled state, which does not move
    /// when a subfeature is rolled out, so this watches the resolved entry-point state instead.
    private func subscribeToPartnershipsHubChanges(privacyConfigurationManager: PrivacyConfigurationManaging) {
        let partnershipsHubProvider = self.partnershipsHubProvider
        privacyConfigurationManager.updatesPublisher
            .map { partnershipsHubProvider.isEntryPointEnabled }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshSubscriptionStateAndSectionsIfNeeded()
            }
            .store(in: &cancellables)
    }

    private func subscribeToSubscriptionChanges() {
        subscriptionEventsPublisher()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshSubscriptionStateAndSectionsIfNeeded()
            }
            .store(in: &cancellables)
    }

    private func subscribeToAIChatFeaturesChanges() {
        aiChatPreferences.isAIFeaturesEnabledPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                paidAIChatSubject.send(currentSubscriptionState.isPaidAIChatEnabled && aiChatPreferences.isAIFeaturesEnabled ? .on : .off)
            }
            .store(in: &cancellables)
    }

    private func forceSelectedPanePixelIfNeeded() {
        if !isInitialSelectedPanePixelFired {
            selectedPane = selectedPane
        }
    }

    func isSidebarItemEnabled(for pane: PreferencePaneIdentifier) -> Bool {
        switch pane {
        case .vpn:
            currentSubscriptionState.isNetworkProtectionRemovalEnabled
        case .personalInformationRemoval:
            currentSubscriptionState.isPersonalInformationRemovalEnabled
        case .paidAIChat:
            currentSubscriptionState.isPaidAIChatEnabled
        case .identityTheftRestoration:
            currentSubscriptionState.isIdentityTheftRestorationEnabled
        default:
            true
        }
    }

    func protectionStatus(for pane: PreferencePaneIdentifier) -> PrivacyProtectionStatus? {
        switch pane {
        case .defaultBrowser:
            return PrivacyProtectionStatus(statusPublisher: defaultBrowserPreferences.$isDefault) { isDefault in
                isDefault ? .on : .off
            }
        case .privateSearch:
            return PrivacyProtectionStatus(statusIndicator: .on)
        case .webTrackingProtection:
            return PrivacyProtectionStatus(statusIndicator: .on)
        case .threatProtection:
            return PrivacyProtectionStatus(statusIndicator: .on)
        case .cookiePopupProtection:
            return  PrivacyProtectionStatus(statusPublisher: cookiePopupProtectionPreferences.$cookiePopupPreference) { preference in
                preference.isBlockingEnabled ? .on : .off
            }
        case .emailProtection:
            let publisher = Publishers.Merge(
                notificationCenter.publisher(for: .emailDidSignIn),
                notificationCenter.publisher(for: .emailDidSignOut)
            )
            return PrivacyProtectionStatus(statusPublisher: publisher, initialValue: EmailManager().isSignedIn ? .on : .off) { _ in
                EmailManager().isSignedIn ? .on : .off
            }
        case .youTubeAdBlocking:
            return PrivacyProtectionStatus(statusIndicator: .on)
        case .vpn:
            return vpnProtectionStatus()
        case .personalInformationRemoval:
            return personalInformationRemovalStatus()
        case .paidAIChat:
            let initialStatus = currentSubscriptionState.isPaidAIChatEnabled && aiChatPreferences.isAIFeaturesEnabled
            return PrivacyProtectionStatus(statusPublisher: paidAIChatUpdates, initialValue: initialStatus ? .on : .off) { status in
                status
            }
        case .identityTheftRestoration:
            return PrivacyProtectionStatus(statusIndicator: currentSubscriptionState.isIdentityTheftRestorationEnabled ? .on : .off)
        default:
            return nil
        }
    }

    func personalInformationRemovalStatus() -> PrivacyProtectionStatus {
        PrivacyProtectionStatus(statusIndicator: LoginItem.dbpBackgroundAgent.isRunning ? .on : .off)
    }

    func vpnProtectionStatus() -> PrivacyProtectionStatus {
        let recentConnectionStatus = vpnTunnelIPCClient.connectionStatusObserver.recentValue
        let initialValue: Bool

        if case .connected = recentConnectionStatus {
            initialValue = true
        } else {
            initialValue = false
        }

        return PrivacyProtectionStatus(
            statusPublisher: vpnTunnelIPCClient.connectionStatusObserver.publisher.receive(on: RunLoop.main),
            initialValue: initialValue ? .on : .off
        ) { newStatus in
            if case .connected = newStatus {
                return .on
            } else {
                return .off
            }
        }
    }

    // MARK: - Refreshing logic

    private func featureFlagDidChange(with privacyConfigurationManager: PrivacyConfigurationManaging,
                                      on featureKey: PrivacyFeature) -> AnyPublisher<Void, Never> {
        return privacyConfigurationManager.updatesPublisher
            .map { [weak privacyConfigurationManager] in
                privacyConfigurationManager?.privacyConfig.isEnabled(featureKey: featureKey) == true
            }
            .removeDuplicates()
            .asVoid()
            .eraseToAnyPublisher()
    }

    private func subscriptionEventsPublisher() -> AnyPublisher<Void, Never> {
        return Publishers.Merge8(notificationCenter.publisher(for: .simulatedSubscriptionStateDidChange),
                                 notificationCenter.publisher(for: .accountDidSignIn),
                                 notificationCenter.publisher(for: .accountDidSignOut),
                                 notificationCenter.publisher(for: .availableAppStoreProductsDidChange),
                                 notificationCenter.publisher(for: .subscriptionDidChange),
                                 notificationCenter.publisher(for: .entitlementsDidChange),
                                 notificationCenter.publisher(for: .dbpLoginItemEnabled).delay(for: 2, scheduler: RunLoop.main),
                                 notificationCenter.publisher(for: .dbpLoginItemDisabled).delay(for: 2, scheduler: RunLoop.main))
        .debounce(for: .seconds(0.5), scheduler: RunLoop.main)
        .asVoid()
        .eraseToAnyPublisher()
    }

    private var hasLoadedInitialSubscriptionState: Bool = false

    /// The fake subscription state set from the debug menu, which replaces the real one in Settings.
    private let subscriptionStateSimulator: SubscriptionStateSimulating?

    private func refreshSubscriptionStateAndSectionsIfNeeded() {
        Task { @MainActor in
            let shouldHideSubscriptionPurchase = subscriptionManager.currentEnvironment.purchasePlatform == .appStore && subscriptionManager.hasAppStoreProductsAvailable == false

            var updatedState: PreferencesSidebarSubscriptionState
            if let simulatedState = subscriptionStateSimulator?.simulatedState {
                let entitlements = simulatedState.entitlements
                let features = simulatedState.subscriptionFeatures
                updatedState = PreferencesSidebarSubscriptionState(
                    hasSubscription: simulatedState.hasSubscription,
                    shouldHideSubscriptionPurchase: shouldHideSubscriptionPurchase,
                    isNetworkProtectionRemovalEnabled: entitlements.contains(.networkProtection),
                    isPersonalInformationRemovalEnabled: entitlements.contains(.dataBrokerProtection),
                    isIdentityTheftRestorationEnabled: entitlements.contains(.identityTheftRestoration),
                    isPaidAIChatEnabled: entitlements.contains(.paidAIChat),
                    isNetworkProtectionRemovalAvailable: features.contains(.networkProtection),
                    isPersonalInformationRemovalAvailable: features.contains(.dataBrokerProtection),
                    isIdentityTheftRestorationAvailable: features.contains(.identityTheftRestoration),
                    isPaidAIChatAvailable: features.contains(.paidAIChat),
                    isPartnershipsHubAvailable: simulatedState.isActive && partnershipsHubProvider.isEntryPointEnabled)
            } else if subscriptionManager.isUserAuthenticated {
                do {
                    let entitlementStatus = await subscriptionManager.getAllEntitlementStatus()
                    let subscriptionFeatures = try await subscriptionManager.currentSubscriptionFeatures(forceRefresh: true)

                    // Re-check after the async fetch: forceRefresh: true may have discovered no
                    // subscription on the backend, cleared the cache, and returned [] without
                    // throwing. isSubscriptionPresent() now reflects the post-fetch cache state.
                    if subscriptionManager.isSubscriptionPresent() {
                        // Subscriber Offers goes to active subscribers only, which unlike
                        // `isSubscriptionPresent()` excludes expired ones. Free trials are active
                        // subscriptions, so this already covers "subscribers, full and trial".
                        // Reads the cache the fetch above just populated, and is `false` rather than
                        // throwing if that read fails, so it cannot disturb the states below.
                        let isSubscriptionActive = await subscriptionManager.isActiveSubscription()

                        updatedState = PreferencesSidebarSubscriptionState(
                            hasSubscription: true,
                            shouldHideSubscriptionPurchase: shouldHideSubscriptionPurchase,
                            isNetworkProtectionRemovalEnabled: entitlementStatus.networkProtection,
                            isPersonalInformationRemovalEnabled: entitlementStatus.dataBrokerProtection,
                            isIdentityTheftRestorationEnabled: entitlementStatus.identityTheftRestoration || entitlementStatus.identityTheftRestorationGlobal,
                            isPaidAIChatEnabled: entitlementStatus.paidAIChat,
                            isNetworkProtectionRemovalAvailable: subscriptionFeatures.contains(.networkProtection),
                            isPersonalInformationRemovalAvailable: subscriptionFeatures.contains(.dataBrokerProtection),
                            isIdentityTheftRestorationAvailable: subscriptionFeatures.contains(.identityTheftRestoration) || subscriptionFeatures.contains(.identityTheftRestorationGlobal),
                            isPaidAIChatAvailable: subscriptionFeatures.contains(.paidAIChat),
                            isPartnershipsHubAvailable: isSubscriptionActive && partnershipsHubProvider.isEntryPointEnabled)
                    } else {
                        updatedState = PreferencesSidebarSubscriptionState(shouldHideSubscriptionPurchase: shouldHideSubscriptionPurchase)
                    }
                } catch SubscriptionManagerError.noTokenAvailable {
                    // Token gone — treat as signed out
                    updatedState = PreferencesSidebarSubscriptionState(shouldHideSubscriptionPurchase: shouldHideSubscriptionPurchase)
                } catch {
                    // Transient error (network failure, 500, etc.) — keep current state so feature
                    // flags don't flip to false while the subscription is still valid in the cache.
                    Logger.general.error("Failed to refresh subscription state, keeping current: \(error, privacy: .public)")
                    return
                }
            } else {
                updatedState = PreferencesSidebarSubscriptionState(shouldHideSubscriptionPurchase: shouldHideSubscriptionPurchase)
            }

            let isInitialLoad = !hasLoadedInitialSubscriptionState
            hasLoadedInitialSubscriptionState = true

            guard self.currentSubscriptionState != updatedState else {
                // On the first settled load, correct any pane parked on a subscription-gated pane
                // even when the resolved state equals the default (e.g. signed-out App Store build
                // with no products). `adjustSelectedPaneIfNeeded()` was suppressed until now because
                // the initial state hadn't loaded; without this it would never run for the
                // equal-to-default case. Later equal refreshes short-circuit here and churn nothing.
                if isInitialLoad {
                    self.refreshSections()
                }
                return
            }

            if self.currentSubscriptionState.isPersonalInformationRemovalEnabled != updatedState.isPersonalInformationRemovalEnabled {
                personalInformationRemovalSubject.send(personalInformationRemovalStatus().status ?? .off)
            }

            if self.currentSubscriptionState.isPaidAIChatEnabled != updatedState.isPaidAIChatEnabled {
                paidAIChatSubject.send(updatedState.isPaidAIChatEnabled && aiChatPreferences.isAIFeaturesEnabled ? .on : .off)
            }

            if self.currentSubscriptionState.isIdentityTheftRestorationEnabled != updatedState.isIdentityTheftRestorationEnabled {
                identityTheftRestorationSubject.send(updatedState.isIdentityTheftRestorationEnabled ? .on : .off)
            }

            self.currentSubscriptionState = updatedState
            self.refreshSections()
        }
    }

    func refreshSections() {
        sections = loadSections(currentSubscriptionState)
        adjustSelectedPaneIfNeeded()
    }

    /// Panes whose visibility and correct target depend on subscription entitlement state, which
    /// loads asynchronously.
    private static let subscriptionGatedPanes: Set<PreferencePaneIdentifier> = [
        .vpn, .personalInformationRemoval, .identityTheftRestoration, .paidAIChat, .subscription, .subscriptionSettings
    ]

    func adjustSelectedPaneIfNeeded() {
        let allPanes = sections.flatMap(\.panes)

        // Keep the requested pane as-is until entitlement state has loaded. Adjusting against the
        // initial (empty) state can bounce a deep link to a subscription-gated pane (e.g. `.vpn`)
        // onto the subscription pane, depending on whether the entitlements happened to load first.
        // `refreshSections()` calls this again once the state arrives.
        if !hasLoadedInitialSubscriptionState, Self.subscriptionGatedPanes.contains(selectedPane) {
            return
        }

        if !allPanes.contains(selectedPane) {

            // Adjust Subscription selection when subscribed/unsubscribed state changes
            if selectedPane == .subscriptionSettings, allPanes.contains(.subscription) {
                selectedPane = .subscription
            } else if selectedPane == .subscription, allPanes.contains(.subscriptionSettings) {
                selectedPane = .subscriptionSettings
            } else if let firstPane = sections.first?.panes.first {
                selectedPane = firstPane
            }
        }

        if (selectedPane == .vpn && !currentSubscriptionState.isNetworkProtectionRemovalEnabled) ||
            (selectedPane == .personalInformationRemoval && !currentSubscriptionState.isPersonalInformationRemovalEnabled) ||
            (selectedPane == .identityTheftRestoration && !currentSubscriptionState.isIdentityTheftRestorationEnabled) ||
            (selectedPane == .paidAIChat && !currentSubscriptionState.isPaidAIChatEnabled) {
            selectedPane = currentSubscriptionState.hasSubscription ? .subscriptionSettings : .subscription
        }
    }

    /// Opens the Partnerships Hub in a new tab and records the interaction.
    ///
    /// Subscriber Offers is a link dressed as a sidebar item, so it gets its own intent method
    /// rather than going through `selectPane(_:)`: that keeps the pixel on the click, where the
    /// subscription panes fire theirs too, instead of on every route to the identifier.
    ///
    /// `otherPlatforms`, the other link in this sidebar, predates this and works differently — its
    /// URL is its raw value, opened by `selectPane(_:)`, which then also selects it and leaves the
    /// pane blank. Deliberately not copied: that shape fires its pixel from pane selection, so a
    /// deep link counts as a click. Unifying the two would move an existing pixel's trigger, so it
    /// belongs in its own change.
    @MainActor
    func openSubscriberOffers() {
        pixelFiring?.fire(SubscriptionPixel.subscriptionPartnerBenefitsSettings, frequency: .dailyAndCount)
        Application.appDelegate.windowControllersManager.show(url: partnershipsHubProvider.hubURL,
                                                              source: .ui,
                                                              newTab: true)
    }

    @MainActor
    func selectPane(_ identifier: PreferencePaneIdentifier, syncSource: SyncSettingsLaunch? = nil) {
        self.syncSource = identifier == .sync ? syncSource : nil
        // Not a pane, so there is nothing to select: `openSubscriberOffers()` is the way in. A
        // `duck://settings/partnershipsHub` deep link therefore does nothing rather than selecting
        // an empty pane.
        guard identifier != .partnershipsHub else { return }

        resetScrollRequest()
        resetWebsitePermissionRequest()

        // Open a new tab in case of special panes
        if identifier.rawValue.hasPrefix(URL.NavigationalScheme.https.rawValue),
           let url = URL(string: identifier.rawValue) {
            Application.appDelegate.windowControllersManager.show(url: url,
                                                                  source: .ui,
                                                                  newTab: true)
        }

        // Subscription-gated panes are absent from `sections` until entitlement state loads, so a
        // deep link to one (e.g. `.vpn` from the VPN status view) would otherwise no-op and leave
        // Settings on the default pane. Remember the requested pane so it survives the async load;
        // `adjustSelectedPaneIfNeeded()` preserves it until the sections include it.
        if !hasLoadedInitialSubscriptionState, Self.subscriptionGatedPanes.contains(identifier) {
            selectedPane = identifier
            return
        }

        let visiblePanes = sections.flatMap(\.panes)
        let resolvedIdentifier = Self.resolveTargetPane(identifier, visiblePanes: visiblePanes)

        if visiblePanes.contains(resolvedIdentifier), resolvedIdentifier != selectedPane {
            selectedPane = resolvedIdentifier
        }
    }

    @MainActor
    func navigate(to destination: PreferencesDestination) {
        selectPane(destination.pane)
        guard destination.pane == selectedPane else { return }

        websitePermissionTarget = destination.websitePermissionCategory
        scrollTarget = destination.scrollAnchor
    }

    @MainActor
    func resetWebsitePermissionRequest() {
        websitePermissionTarget = nil
    }

    @MainActor
    func resetScrollRequest() {
        scrollTarget = nil
    }

    /// Redirect navigations targeting panes that have been folded into a parent surface.
    /// Currently: `.duckPlayer` → `.youTubeAdBlocking` when ad blocking is available, since
    /// Duck Player settings live as a sub-section of YouTube Ad Blocking in that build.
    /// Without this, deep links from Duck Player's web UI (e.g. `duck://settings/duckplayer`)
    /// silently no-op because the standalone `.duckPlayer` pane is hidden from the sidebar.
    private static func resolveTargetPane(_ identifier: PreferencePaneIdentifier,
                                          visiblePanes: [PreferencePaneIdentifier]) -> PreferencePaneIdentifier {
        if identifier == .duckPlayer,
           !visiblePanes.contains(.duckPlayer),
           visiblePanes.contains(.youTubeAdBlocking) {
            return .youTubeAdBlocking
        }
        return identifier
    }

    func resetTabSelectionIfNeeded() {
        if let preferencesTabIndex = tabSwitcherTabs.firstIndex(of: .anySettingsPane) {
            if preferencesTabIndex != selectedTabIndex {
                selectedTabIndex = preferencesTabIndex
            }
        }
    }

    /// Determines which preference panes display "New" badges for feature discovery.
    ///
    ///
    /// - Parameter pane: The preference pane to evaluate
    /// - Returns: `true` if a "New" badge should be displayed
    ///
    /// - Important: Remember to remove features from this method after they're no
    ///   longer considered new (typically 1-2 app releases after launch)
    func isPaneNew(pane: PreferencePaneIdentifier) -> Bool {
        switch pane {
        case .youTubeAdBlocking:
            true
        case .partnershipsHub:
            partnershipsHubProvider.showsNewBadge
        default:
            false
        }
    }

    /// Determines which preference panes display "Beta" badges.
    func isPaneBeta(pane: PreferencePaneIdentifier) -> Bool {
        switch pane {
        case .extensions:
            true
        default:
            false
        }
    }

    func shouldShowWinBackCampaignBadge(pane: PreferencePaneIdentifier) -> Bool {
        switch pane {
        case .subscriptionSettings, .subscription:
            winBackOfferVisibilityManager.isOfferAvailable
        default:
            false
        }
    }

    private let loadSections: (PreferencesSidebarSubscriptionState) -> [PreferencesSection]
    private var cancellables = Set<AnyCancellable>()
}
