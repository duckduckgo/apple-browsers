//
//  AppDependencyProvider.swift
//  DuckDuckGo
//
//  Copyright © 2018 DuckDuckGo. All rights reserved.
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

import Foundation
import Core
import BrowserServicesKit
import DDGSync
import Bookmarks
import Subscription
import Common
import FoundationExtensions
import VPN
import DataBrokerProtectionCore
import DataBrokerProtection_iOS
import RemoteMessaging
import PageRefreshMonitor
import PixelKit
import WideEvent
import PixelExperimentKit
import PrivacyConfig
import PrivacyDashboard
import Networking
import Configuration
import Network
import FeatureFlags_iOS

protocol DependencyProvider {
    var appSettings: AppSettings { get }
    var variantManager: VariantManager { get }
    var internalUserDecider: InternalUserDecider { get }
    var featureFlagger: FeatureFlagger { get }
    var isSitePermissionsEnabled: Bool { get }
    var isDuckAIAndInputLiquidGlassFeatureEnabledForCurrentLaunch: Bool { get }
    var findInPageImplementation: FindInPageImplementation { get }
    var segmentSkipSegmentsProvider: SegmentSkipSegmentsProvider { get }
    var configurationURLProvider: CustomConfigurationURLProviding { get }
    var contentScopeExperimentsManager: ContentScopeExperimentsManaging { get }
    var storageCache: StorageCache { get }
    var downloadManager: DownloadManager { get }
    var autofillLoginSession: AutofillLoginSession { get }
    var autofillNeverPromptWebsitesManager: AutofillNeverPromptWebsitesManager { get }
    var configurationManager: ConfigurationManager { get }
    var configurationStore: ConfigurationStore { get }
    var pageRefreshMonitor: PageRefreshMonitor { get }
    var vpnFeatureVisibility: DefaultNetworkProtectionVisibility { get }
    var networkProtectionTunnelController: NetworkProtectionTunnelController { get }
    var networkSignalsProvider: NetworkSignalsProviding { get }
    var memoryPressureProvider: MemoryPressureProviding { get }
    var connectionObserver: ConnectionStatusObserver { get }
    var serverInfoObserver: ConnectionServerInfoObserver { get }
    var connectionErrorObserver: ConnectionErrorObserver { get }
    var vpnSettings: VPNSettings { get }
    var wideEvent: WideEventManaging { get }
    var freeTrialConversionService: FreeTrialConversionInstrumentationService { get }
    var subscriptionManager: any MainAppSubscription { get }
    var tokenHandlerProvider: any SubscriptionTokenHandling { get }
    var subscriptionExpirationReminderScheduler: SubscriptionExpirationReminderScheduling { get }
    var dbpSettings: DataBrokerProtectionSettings { get }
    var syncAutoRestoreDecisionManager: SyncAutoRestoreDecisionManaging { get }
    var internalFeedbackAttachmentsProvider: InternalFeedbackAttachmentsProvider { get }
    var internalFeedbackTabCountProvider: InternalFeedbackTabCountProvider { get }
    var subscriptionOnboardingSession: SubscriptionOnboardingSessionStateManaging { get }
}

/// Provides dependencies for objects that are not directly instantiated
/// through `init` call (e.g. ViewControllers created from Storyboards).
///
/// Legacy dependency container. Do not add new consumers.
/// Inject the specific dependencies through initializers instead.
final class AppDependencyProvider: DependencyProvider {
    static var shared: DependencyProvider = AppDependencyProvider()
    let appSettings: AppSettings = AppUserDefaults()
    let variantManager: VariantManager = DefaultVariantManager()
    let internalUserDecider: InternalUserDecider = ContentBlocking.shared.privacyConfigurationManager.internalUserDecider
    let featureFlagger: FeatureFlagger
    let isSitePermissionsEnabled: Bool
    let isDuckAIAndInputLiquidGlassFeatureEnabledForCurrentLaunch: Bool
    let findInPageImplementation: FindInPageImplementation
    /// One instance for the app, so every tab and Duck Player share the segments cache.
    let segmentSkipSegmentsProvider = SegmentSkipSegmentsProvider()
    let configurationURLProvider: CustomConfigurationURLProviding
    let contentScopeExperimentsManager: ContentScopeExperimentsManaging

    let storageCache = StorageCache()
    let downloadManager = DownloadManager()
    let autofillLoginSession = AutofillLoginSession()
    lazy var autofillNeverPromptWebsitesManager = AutofillNeverPromptWebsitesManager()

    let configurationManager: ConfigurationManager
    let configurationStore = ConfigurationStore()

    let pageRefreshMonitor = PageRefreshMonitor(onDidDetectRefreshPattern: PageRefreshMonitor.onDidDetectRefreshPattern)

    // Subscription
    var subscriptionManager: any MainAppSubscription
    var tokenHandlerProvider: any SubscriptionTokenHandling
    let subscriptionExpirationReminderScheduler: SubscriptionExpirationReminderScheduling
    let subscriptionOnboardingSession: SubscriptionOnboardingSessionStateManaging = SubscriptionOnboardingSessionState()

    let vpnFeatureVisibility: DefaultNetworkProtectionVisibility
    let networkProtectionTunnelController: NetworkProtectionTunnelController
    let networkSignalsProvider: NetworkSignalsProviding
    let memoryPressureProvider: MemoryPressureProviding

    let subscriptionAppGroup = Bundle.main.appGroup(bundle: .subs)

    let connectionObserver: ConnectionStatusObserver = ConnectionStatusObserverThroughSession()
    let serverInfoObserver: ConnectionServerInfoObserver = ConnectionServerInfoObserverThroughSession()
    lazy var connectionErrorObserver: ConnectionErrorObserver = ConnectionErrorObserverThroughSession()
    let vpnSettings = VPNSettings(defaults: .networkProtectionGroupDefaults)
    let dbpSettings = DataBrokerProtectionSettings(defaults: .dbp)
    let wideEvent: WideEventManaging
    let freeTrialConversionService: FreeTrialConversionInstrumentationService
    let internalFeedbackAttachmentsProvider = InternalFeedbackAttachmentsProvider()
    let internalFeedbackTabCountProvider = InternalFeedbackTabCountProvider()
    lazy var syncAutoRestoreDecisionManager: SyncAutoRestoreDecisionManaging = SyncAutoRestoreDecisionManager(featureFlagger: featureFlagger)

    /// Site permissions requires iOS 16; iOS 15 keeps WebKit's own permission flow.
    private static func isSitePermissionsSupportedOS() -> Bool {
        if #available(iOS 16.0, *) {
            true
        } else {
            false
        }
    }

    private init() {

        // Configuring PixelKit
        let isTablet = UIDevice.current.userInterfaceIdiom == .pad
        let source = isTablet ? PixelKit.Source.iPadOS : PixelKit.Source.iOS
        let pixelKitDefaults = UserDefaults(suiteName: Global.appConfigurationGroupName) ?? UserDefaults()
        PixelKit.setUp(dryRun: PixelKitConfig.isDryRun(isProductionBuild: BuildFlags.isProductionBuild),
                       appVersion: AppVersion.shared.versionNumber,
                       source: source.rawValue,
                       session: "ios-browser",
                       defaultHeaders: [:],
                       defaults: pixelKitDefaults,
                       parameterProvider: IOSPixelKitParameterProvider()) { (pixelName: String, headers: [String: String], parameters: [String: String], _, _, onComplete: @escaping PixelKit.CompletionBlock) in

            let url = URL.pixelUrl(forPixelNamed: pixelName)
            // `PixelKit.Options.userAgent` arrives under this key, and overrides the pixel one.
            let apiHeaders = APIRequestV2.HeadersV2(userAgent: headers[PixelKit.Header.userAgent] ?? PixelUserAgent.default,
                                                    additionalHeaders: headers)
            guard let request = APIRequestV2(url: url, method: .get, queryItems: parameters.toQueryItems(), headers: apiHeaders) else {
                assertionFailure("Invalid Pixel request")
                onComplete(false, nil)
                return
            }
            Task {
                do {
                    _ = try await DefaultAPIService().fetch(request: request)
                    onComplete(true, nil)
                } catch {
                    onComplete(false, error)
                }
            }
        }

        // Carries legacy pixel last-fire dates into PixelKit's throttle store; must run after `setUp`.
        LegacyPixelStateMigration(
            destination: pixelKitDefaults,
            dailyStore: UserDefaultsLegacyPixelStore(suiteName: LegacyPixelStateMigration.LegacySuiteName.daily),
            uniqueStore: UserDefaultsLegacyPixelStore(suiteName: LegacyPixelStateMigration.LegacySuiteName.unique),
            debounceStore: UserDefaultsLegacyPixelStore(suiteName: LegacyPixelStateMigration.LegacySuiteName.debounce),
            completionFlagStore: pixelKitDefaults
        ).run()

        let featureFlagOverrideStore = UserDefaults(suiteName: FeatureFlag.localOverrideStoreName)!
        let featureFlaggerOverrides = FeatureFlagLocalOverrides(keyValueStore: featureFlagOverrideStore,
                                                                actionHandler: FeatureFlagOverridesPublishingHandler<FeatureFlag>()
        )
        let experimentManager = ExperimentCohortsManager(store: ExperimentsDataStore(), fireCohortAssigned: PixelKit.fireExperimentEnrollmentPixel(subfeatureID:experiment:))

        let launchOptionsHandler = LaunchOptionsHandler()
        let isUITesting = launchOptionsHandler.isUITesting
        var featureFlagger: FeatureFlagger

        if [.unitTests, .integrationTests, .xcPreviews].contains(AppVersion.runType) {
            let mockFeatureFlagger = MockFeatureFlagger()
            self.contentScopeExperimentsManager = MockContentScopeExperimentManager()
            self.featureFlagger = mockFeatureFlagger
            featureFlagger = mockFeatureFlagger
        } else {
            let defaultFeatureFlagger = DefaultFeatureFlagger(internalUserDecider: internalUserDecider,
                                                              privacyConfigManager: ContentBlocking.shared.privacyConfigurationManager,
                                                              localOverrides: featureFlaggerOverrides,
                                                              allowOverrides: { [internalUserDecider] in
                                                                  internalUserDecider.isInternalUser || isUITesting
                                                              },
                                                              experimentManager: experimentManager,
                                                              for: FeatureFlag.self,
                                                              clearOverridesForNonInternalUser: true)
            self.contentScopeExperimentsManager = defaultFeatureFlagger

            // Applied after DefaultFeatureFlagger.init, which clears local overrides for non-internal users.
            // Writing overrides afterwards keeps them intact for UI test mode where allowOverrides also returns true.
            launchOptionsHandler.applyUITestOverrides(
                featureFlagOverrideStore: featureFlagOverrideStore,
                configRolloutStore: .standard
            )
            self.featureFlagger = defaultFeatureFlagger
            featureFlagger = defaultFeatureFlagger
        }

        isSitePermissionsEnabled = Self.isSitePermissionsSupportedOS()
        isDuckAIAndInputLiquidGlassFeatureEnabledForCurrentLaunch = featureFlagger.isFeatureOn(.duckAIAndInputLiquidGlass)
        findInPageImplementation = FindInPageImplementation(featureFlagger: featureFlagger)

        // Configure PixelKit Experiments
        PixelKit.configureExperimentKit(featureFlagger: featureFlagger,
                                        eventTracker: ExperimentEventTracker(store: UserDefaults(suiteName: Global.appConfigurationGroupName) ?? UserDefaults()))

        self.wideEvent = WideEvent(
            useMockRequests: isUITesting || AppVersion.runType != .normal,
            isDevMode: !BuildFlags.isProductionBuild,
            featureFlagProvider: WideEventFeatureFlagAdapter(featureFlagger: featureFlagger)
        )
        configurationURLProvider = ConfigurationURLProvider(defaultProvider: AppConfigurationURLProvider(featureFlagger: featureFlagger), internalUserDecider: internalUserDecider, store: CustomConfigurationURLStorage(defaults: UserDefaults(suiteName: Global.appConfigurationGroupName) ?? UserDefaults()))
        configurationManager = ConfigurationManager(fetcher: ConfigurationFetcher(store: configurationStore, configurationURLProvider: configurationURLProvider, eventMapping: ConfigurationManager.configurationDebugEvents), store: configurationStore)

        // Configure Subscription
        let pixelHandler = SubscriptionPixelHandler(source: .mainApp, pixelKit: PixelKit.shared)
        let subscriptionUserDefaults = UserDefaults(suiteName: subscriptionAppGroup)!
        let subscriptionEnvironment = SubscriptionEnvironment.savedOrDefault(userDefaults: subscriptionUserDefaults)
        var tokenHandler: any SubscriptionTokenHandling
        var authenticationStateProvider: (any SubscriptionAuthenticationStateProvider)!

        vpnSettings.alignTo(subscriptionEnvironment: subscriptionEnvironment)
        dbpSettings.alignTo(subscriptionEnvironment: subscriptionEnvironment)

        Logger.subscription.debug("Configuring Subscription")

        let subscriptionFeatures = SubscriptionFeatures(
            isBackupTokenEnabled: { featureFlagger.isFeatureOn(.authBackupToken) },
            isInternalUser: { ContentBlocking.shared.privacyConfigurationManager.internalUserDecider.isInternalUser },
            isStripeProductsByPlanCountryEnabled: { featureFlagger.isFeatureOn(.stripeProductsByPlanCountry) })
        let subscriptionManager = SubscriptionFactory.makeMainApp(
            environment: subscriptionEnvironment,
            keychainType: .dataProtection(.named(subscriptionAppGroup)),
            userDefaults: subscriptionUserDefaults,
            userAgent: DefaultUserAgentManager.duckDuckGoUserAgent,
            pixelHandler: pixelHandler,
            wideEvent: wideEvent,
            features: subscriptionFeatures,
            monthlyFreeTrialDecider: IOSMonthlyFreeTrialDecider(featureFlagger: featureFlagger))
        self.tokenHandlerProvider = subscriptionManager

        self.subscriptionManager = subscriptionManager
        tokenHandler = subscriptionManager
        authenticationStateProvider = subscriptionManager
        self.subscriptionExpirationReminderScheduler = DefaultSubscriptionExpirationReminderScheduler(
            subscriptionManager: subscriptionManager,
            isFeatureEnabled: { featureFlagger.isFeatureOn(.subscriptionExpirationReminderNotification) }
        )
        self.freeTrialConversionService = DefaultFreeTrialConversionInstrumentationService(
            wideEvent: wideEvent,
            subscriptionStatusProvider: subscriptionManager,
            pixelHandler: FreeTrialPixelHandler(),
            subscriptionFetcher: { try? await subscriptionManager.getSubscription() },
            isFeatureEnabled: { featureFlagger.isFeatureOn(.freeTrialConversionWideEvent) }
        )
        self.freeTrialConversionService.startObservingSubscriptionChanges()

        vpnFeatureVisibility = DefaultNetworkProtectionVisibility(authenticationStateProvider: authenticationStateProvider)
        networkProtectionTunnelController = NetworkProtectionTunnelController(tokenHandler: tokenHandler,
                                                                              localTokenState: { subscriptionManager.localTokenState() },
                                                                              featureFlagger: featureFlagger,
                                                                              settings: vpnSettings,
                                                                              wideEvent: wideEvent,
                                                                              freeTrialConversionService: freeTrialConversionService
        )

        networkSignalsProvider = NetworkSignalsProvider(
            pathProvider: NetworkPathMonitor(),
            vpnConnectivityIssuesProvider: TunnelConnectivityIssuesProvider(sessionProvider: networkProtectionTunnelController),
            pingQualityProvider: HostnamePinger(host: NetworkSignalsProvider.pingHost, timeout: NetworkSignalsProvider.lookupTimeout))

        memoryPressureProvider = MemoryPressureMonitor()
    }

}
