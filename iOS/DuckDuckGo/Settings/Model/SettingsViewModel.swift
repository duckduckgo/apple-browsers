//
//  SettingsViewModel.swift
//  DuckDuckGo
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

import AppExtensionTelemetry
import AppEnvironment
import AppRouting
import AppStatistics
import AppTelemetry
import BrowserDataMigration
import BrowserUtilities
import InstallStatistics
import WebExtensions
import BrowserServicesKit
import Persistence
import PrivacyConfig
import SwiftUI
import UIComponents
import Common
import FoundationExtensions
import Combine
import SyncUI_iOS
import DuckPlayer
import Crashes

import Subscription
import VPN
import AIChat
import DataBrokerProtection_iOS
import SystemSettingsPiPTutorial
import SERPSettings
import Networking
import FeatureFlags_iOS
import PixelKit
import SitePermissions
import WideEvent

enum YouTubeAdBlockingStorageKeys: String, StorageKeyDescribing {
    case youTubeAdBlockingEnabled = "com_duckduckgo_ios_youTubeAdBlockingEnabled"
    case youTubeAnalyticsEnabled = "com_duckduckgo_ios_youTubeAnalyticsEnabled"
    case shouldHideYouTubeAdBlockingDisclosure = "com_duckduckgo_ios_shouldHideYouTubeAdBlockingDisclosure"
    case youTubeAdBlockUnavailableNoticeShown = "com_duckduckgo_ios_youTubeAdBlockUnavailableNoticeShown"

    static let youTubeAdBlockingEnabledDidChangeNotification = Notification.Name("youTubeAdBlockingEnabledDidChange")

    /// Posted whenever `youTubeAnalyticsEnabled` is written. The store backing these keys is the
    /// file-based one, which deliberately exposes no change publisher, so consumers that need to react
    /// to the opt-in — `YouTubeAdBlockingTelemetryConsentRequirement` — observe this instead.
    static let youTubeAnalyticsEnabledDidChangeNotification = Notification.Name("youTubeAnalyticsEnabledDidChange")
}

struct YouTubeAdBlockingKeys: StoringKeys {
    let youTubeAdBlockingEnabled = StorageKey<Bool>(YouTubeAdBlockingStorageKeys.youTubeAdBlockingEnabled)
    let youTubeAnalyticsEnabled = StorageKey<Bool>(YouTubeAdBlockingStorageKeys.youTubeAnalyticsEnabled)
    let shouldHideYouTubeAdBlockingDisclosure = StorageKey<Bool>(YouTubeAdBlockingStorageKeys.shouldHideYouTubeAdBlockingDisclosure)
    let youTubeAdBlockUnavailableNoticeShown = StorageKey<Bool>(YouTubeAdBlockingStorageKeys.youTubeAdBlockUnavailableNoticeShown)
}

final class SettingsViewModel: ObservableObject {

    // Dependencies
    private(set) lazy var appSettings = AppDependencyProvider.shared.appSettings
    private(set) var privacyStore = PrivacyUserDefaults()
    lazy var featureFlagger = AppDependencyProvider.shared.featureFlagger
    private var legacyViewProvider: SettingsLegacyViewProvider
    private lazy var versionProvider: AppVersion = AppVersion.shared
    private let voiceSearchHelper: VoiceSearchHelperProtocol
    private let syncPausedStateManager: any SyncPausedStateManaging
    var emailManager: EmailManager { EmailManager() }
    private(set) var historyManager: HistoryManaging
    let subscriptionDataReporter: SubscriptionDataReporting?
    let aiChatSettings: AIChatSettingsProvider
    // `var` because the SERP setting accessors have mutating setters (non-class protocol);
    // the conformer is a class, so writes go to the shared instance.
    var serpSettings: SERPSettingsProviding
    let maliciousSiteProtectionPreferencesManager: MaliciousSiteProtectionPreferencesManaging
    private let tabSwitcherSettings: TabSwitcherSettings
    private let autoplaySettings: AutoplaySettings
    let themeManager: ThemeManaging
    var experimentalAIChatManager: ExperimentalAIChatManager
    private let duckPlayerSettings: DuckPlayerSettings
    private let duckPlayerPixelHandler: DuckPlayerPixelFiring.Type
    let featureDiscovery: FeatureDiscovery
    private let urlOpener: URLOpener
    private let pixelFiring: (any PixelKitFiring)?
    private weak var runPrerequisitesDelegate: DBPIOSInterface.RunPrerequisitesDelegate?
    var dataBrokerProtectionViewControllerProvider: DBPIOSInterface.DataBrokerProtectionViewControllerProvider?
    private let freemiumPIREligibilityChecker: FreemiumPIREligibilityChecking
    private let profileStateManager: DBPProfileStateManaging
    private let freemiumDBPUserStateManager: FreemiumDBPUserStateManaging
    weak var autoClearActionDelegate: SettingsAutoClearActionDelegate?
    let mobileCustomization: MobileCustomization
    let userScriptsDependencies: DefaultScriptSourceProvider.Dependencies
    private let onboardingSearchExperienceSettingsResolver: OnboardingSearchExperienceSettingsResolver
    private let adBlockingAvailability: AdBlockingAvailabilityProviding

    private lazy var newBadgeVisibilityManager: NewBadgeVisibilityManaging = {
        NewBadgeVisibilityManager(
            keyValueStore: keyValueStore,
            configProvider: DefaultNewBadgeConfigProvider(
                featureFlagger: featureFlagger,
                privacyConfigurationManager: privacyConfigurationManager
            ),
            currentAppVersionProvider: { AppVersion.shared.versionNumber }
        )
    }()

    private var afterInactivityStorage: any ThrowingKeyedStoring<AfterInactivitySettingKeys> {
        keyValueStore.throwingKeyedStoring()
    }

    private var youTubeAdBlockingStorage: any ThrowingKeyedStoring<YouTubeAdBlockingKeys> {
        keyValueStore.throwingKeyedStoring()
    }

    private let idleReturnEligibilityManager: IdleReturnEligibilityManaging
    private let afterInactivityOptionAdapter: AfterInactivityOptionAdapter
    private let lastTabShortcutAdapter: LastTabShortcutAdapter

    // What's New Dependencies
    private let whatsNewCoordinator: ModalPromptProvider & OnDemandModalPromptProvider

    // Subscription Dependencies
    let subscriptionManager: any SubscriptionManager
    let subscriptionFeatureAvailability: SubscriptionFeatureAvailability
    private let wideEvent: WideEventManaging
    private let expirationReminderScheduler: SubscriptionExpirationReminderScheduling
    private var subscriptionSignOutObserver: Any?
    var duckPlayerContingencyHandler: DuckPlayerContingencyHandler {
        DefaultDuckPlayerContingencyHandler(privacyConfigurationManager: privacyConfigurationManager)
    }
    var blackFridayCampaignProvider: BlackFridayCampaignProviding {
        DefaultBlackFridayCampaignProvider(
            privacyConfigurationManager: privacyConfigurationManager,
            isFeatureEnabled: { [weak featureFlagger] in
                featureFlagger?.isFeatureOn(.blackFridayCampaign) ?? false
            }
        )
    }

    /// Backs the Subscriber Offers entry point. The fallback URL is resolved on each read so it
    /// follows the current subscription environment.
    private(set) lazy var partnershipsHubProvider: PartnershipsHubProviding = {
        let subscriptionManager = self.subscriptionManager
        return DefaultPartnershipsHubProvider(
            privacyConfigurationManager: privacyConfigurationManager,
            featureFlagger: featureFlagger,
            fallbackURL: { subscriptionManager.url(for: .partnershipsHub) }
        )
    }()

    private enum UserDefaultsCacheKey: String, UserDefaultsCacheKeyStore {
        case subscriptionState = "com.duckduckgo.ios.subscription.state"
    }
    // Used to cache the lasts subscription state for up to a week
    private let subscriptionStateCache = UserDefaultsCache<SettingsState.Subscription>(key: UserDefaultsCacheKey.subscriptionState,
                                                                         settings: UserDefaultsCacheSettings(defaultExpirationInterval: .days(7)))
    // Win-back offer
    let winBackOfferVisibilityManager: WinBackOfferVisibilityManaging

    /// The fake subscription state set from the debug menu, which replaces the real one in Settings.
    private lazy var subscriptionStateSimulator: SubscriptionStateSimulating = SubscriptionStateSimulator(
        keyValueStore: keyValueStore,
        isAllowed: { AppDependencyProvider.shared.internalUserDecider.isInternalUser }
    )
    
    // Properties
    lazy var isPad = UIDevice.current.userInterfaceIdiom == .pad
    private var cancellables = Set<AnyCancellable>()

    // App Data State Notification Observer
    private var textZoomObserver: Any?
    private var appForegroundObserver: Any?
    private var aiChatSettingsObserver: Any?

    private let privacyConfigurationManager: PrivacyConfigurationManaging
    let keyValueStore: ThrowingKeyValueStoring
    lazy var subscriptionOnboardingSession = AppDependencyProvider.shared.subscriptionOnboardingSession
    let contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>
    private let systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging

    // Closures to interact with legacy view controllers through the container
    var onRequestPushLegacyView: ((UIViewController, _ animated: Bool) -> Void)?
    var onRequestPresentLegacyView: ((UIViewController, _ modal: Bool) -> Void)?
    var onRequestPopLegacyView: (() -> Void)?
    var onRequestDismissSettings: (() -> Void)?
    var onRequestOpenDuckAIChat: (() -> Void)?
    /// `nil` unless a real `MainViewController` is available; the onboarding flow falls back to `SubscriptionOnboardingDuckAIChatLauncher` when unset.
    var onRequestOnboardingDuckAIChat: ((String?) -> Bool)?
    var onRequestPresentFireConfirmation: ((_ sourceRect: CGRect, _ onConfirm: @escaping (FireRequest) -> Void, _ onCancel: @escaping () -> Void) -> Void)?
    let isSitePermissionsEnabled: Bool
    @MainActor var browserToolsService: AIChatBrowserToolsService?
    @MainActor private var sitePermissionsStore: SitePermissionsStore?
    @MainActor private var sitePermissionsFavicons: SitePermissionsFaviconStore?
    @MainActor private var sitePermissionsEventHandler: (SitePermissionsEvent) -> Void = { _ in }
    @MainActor private var sitePermissionsRevocationHandler: (SitePermissionKey, Set<SitePermissionType>) -> Void = { _, _ in }

    @MainActor
    private(set) lazy var sitePermissionsSettingsViewModel = SettingsSitePermissionsViewModel(
        store: sitePermissionsStore ?? SitePermissionsStore(storage: UserDefaults.app.keyedStoring()),
        favicons: sitePermissionsFavicons,
        callbacks: makeSitePermissionsCallbacks()
    )

    @MainActor
    private(set) lazy var translationSettingsViewModel: TranslationSettingsViewModel? = legacyViewProvider.translationModels.map {
        TranslationSettingsViewModel(store: $0, appSettings: appSettings)
    }

    @MainActor
    private(set) lazy var localModelAccessSettingsViewModel: LocalModelAccessSettingsViewModel? = {
        guard let service = userScriptsDependencies.aiChatLocalModel?.service else { return nil }
        return LocalModelAccessSettingsViewModel(service: service)
    }()

    // View State
    @Published private(set) var state: SettingsState
    private var lastEnabledDuckPlayerMode: DuckPlayerMode?
    private var lastEnabledNativeYoutubeMode: NativeDuckPlayerYoutubeMode?

    // MARK: Cell Visibility
    enum Features {
        case sync
        case autofillAccessCredentialManagement
        case zoomLevel
        case voiceSearch
        case addressbarPosition
        case speechRecognition
        case networkProtection
    }

    // When true, indicates the AI Features settings was opened from the SERP settings button
    // This affects UI: shows Done button and hides Search Assist link
    var openedFromSERPSettingsButton: Bool = false

    var isPIREnabled: Bool {
        featureFlagger.isFeatureOn(.personalInformationRemoval)
    }

    var meetsLocaleRequirement: Bool {
        runPrerequisitesDelegate?.meetsLocaleRequirement ?? false
    }

    var subscriptionFlowContext: SubscriptionFlowContext {
        SubscriptionFlowContext(
            subscriptionManager: subscriptionManager,
            subscriptionFeatureAvailability: subscriptionFeatureAvailability,
            userScriptsDependencies: userScriptsDependencies,
            internalUserDecider: userScriptsDependencies.internalUserDecider,
            dataBrokerProtectionViewControllerProvider: dataBrokerProtectionViewControllerProvider,
            wideEvent: wideEvent,
            featureFlagger: featureFlagger,
            expirationReminderScheduler: expirationReminderScheduler)
    }

    /// Whether this customer can use PIR: the feature flag is on and the app exposes a PIR view controller.
    var isPIRAvailable: Bool {
        PIRAvailability.isAvailable(isPIREnabled: isPIREnabled,
                                    meetsLocaleRequirement: meetsLocaleRequirement,
                                    provider: dataBrokerProtectionViewControllerProvider)
    }

    var canShowFreemiumPIRSettingsEntryPoint: Bool {
        freemiumPIREligibilityChecker.canShowEntryPoint()
            && dataBrokerProtectionViewControllerProvider != nil
    }

    var dbpProfileStatusIndicator: StatusIndicator? {
        switch profileStateManager.profileState {
        case .hasProfile: return .on
        case .noProfile: return .off
        case .unknown: return nil
        }
    }

    /// True once the user's first freemium scan has finished (results exist, even if no
    /// matches).
    var hasCompletedFreemiumScan: Bool {
        freemiumDBPUserStateManager.firstScanResult != nil
    }

    /// True once the user has saved a profile, since the dashboard then shows results as they
    /// arrive.
    var hasStartedFreemiumScan: Bool {
        Self.hasStartedFreemiumScan(profileState: profileStateManager.profileState,
                                    firstScanResult: freemiumDBPUserStateManager.firstScanResult)
    }

    static func hasStartedFreemiumScan(profileState: DBPProfileState, firstScanResult: FreemiumFirstScanResult?) -> Bool {
        profileState == .hasProfile || firstScanResult != nil
    }

    var isDefaultOmnibarModeEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatOmnibarDefaultPosition)
    }

    var isTabSwitcherTrackerCountEnabled: Bool {
        featureFlagger.isFeatureOn(.tabSwitcherTrackerCount)
    }

    let darkReaderFeatureSettings: DarkReaderFeatureSettings

    var isForceWebsiteDarkModeAvailable: Bool {
        darkReaderFeatureSettings.isFeatureEnabled
    }

    var isBlackFridayCampaignEnabled: Bool {
        blackFridayCampaignProvider.isCampaignEnabled
    }

    var blackFridayDiscountPercent: Int {
        blackFridayCampaignProvider.discountPercent
    }

    var purchaseButtonText: String {
        if isBlackFridayCampaignEnabled {
            return UserText.blackFridayCampaignViewPlansCTA(discountPercent: blackFridayDiscountPercent)
        } else if state.subscription.isEligibleForTrialOffer {
            return UserText.trySubscriptionButton
        } else {
            return UserText.getSubscriptionButton
        }
    }

    var shouldShowNoMicrophonePermissionAlert: Bool = false
    private weak var voiceSearchPermissionReminder: UIViewController?
    @Published var shouldShowEmailAlert: Bool = false

    @Published var shouldShowRecentlyVisitedSites: Bool = true

    @Published var isInternalUser: Bool = AppDependencyProvider.shared.internalUserDecider.isInternalUser

    @Published var selectedFeedbackFlow: String?

    @Published var shouldShowSetAsDefaultBrowser: Bool = false
    @Published var shouldShowImportPasswords: Bool = false

    @Published var shouldShowAddToDockNextStep: Bool = true
    @Published var shouldShowAddWidgetNextStep: Bool = true
    @Published var shouldShowSetAddressBarPositionNextStep: Bool = true
    @Published var shouldShowEnableVoiceSearchNextStep: Bool = true
    @Published var nextStepsSectionHidden: Bool = false
    @Published var shouldShowNextStepsHideButton: Bool = false

    // MARK: - Deep linking
    // Used to automatically navigate to a specific section
    // immediately after loading the Settings View
    @Published private(set) var deepLinkTarget: SettingsDeepLinkSection?
    @MainActor var initialSubscriptionOrigin: SubscriptionFunnelOrigin?
    /// `deepLinkTarget` is cleared after navigating, so keep whether Settings opened straight to Data Clearing.
    private let opensAtDataClearing: Bool

    var afterInactivityOption: AfterInactivityOption {
        afterInactivityOptionAdapter.afterInactivityOption
    }
    @Published var afterInactivityIdleInterval: AfterInactivityIdleInterval = .default

    // MARK: Bindings

    var selectedToolbarButton: Binding<MobileCustomization.Button> {
        Binding<MobileCustomization.Button>(
            get: {
                self.state.mobileCustomization.currentToolbarButton
            },
            set: {
                guard $0 != self.state.mobileCustomization.currentToolbarButton else { return }
                self.state.mobileCustomization.currentToolbarButton = $0
                self.mobileCustomization.persist(self.state.mobileCustomization)
            }
        )
    }

    var selectedAddressBarButton: Binding<MobileCustomization.Button> {
        Binding<MobileCustomization.Button>(
            get: {
                self.state.mobileCustomization.currentAddressBarButton
            },
            set: {
                guard $0 != self.state.mobileCustomization.currentAddressBarButton else { return }
                self.state.mobileCustomization.currentAddressBarButton = $0
                self.mobileCustomization.persist(self.state.mobileCustomization)
            }
        )
    }

    var themeStyleBinding: Binding<ThemeStyle> {
        Binding<ThemeStyle>(
            get: { self.state.appThemeStyle },
            set: {
                PixelKit.fire(Pixel.Event.settingsThemeSelectorPressed)
                self.state.appThemeStyle = $0
                ThemeManager.shared.setThemeStyle($0)
                self.state.forceWebsiteDarkMode = self.darkReaderFeatureSettings.isForceDarkModeEnabled
                // Delay to allow web views to re-render with the new interface style
                // before the dark reader extension is enabled or disabled.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self.darkReaderFeatureSettings.themeDidChange()
                }
            }
        )
    }
    
    // MARK: - Child View Models
    
    @MainActor
    private(set) lazy var dataClearingViewModel: DataClearingSettingsViewModel = {
        DataClearingSettingsViewModel(
            appSettings: appSettings,
            aiChatSettings: aiChatSettings,
            fireproofing: legacyViewProvider.fireproofing,
            featureFlagger: featureFlagger,
            source: opensAtDataClearing ? .deepLink : .settings,
            delegate: self
        )
    }()

    // MARK: - Actions

    var addressBarPositionBinding: Binding<AddressBarPosition> {
        Binding<AddressBarPosition>(
            get: {
                self.state.addressBar.position
            },
            set: {
                PixelKit.fire($0 == .top ? Pixel.Event.settingsAddressBarTopSelected : .settingsAddressBarBottomSelected)
                self.appSettings.currentAddressBarPosition = $0
                self.state.addressBar.position = $0
            }
        )
    }

    var hideTabBarWhileScrollingOnIPadBinding: Binding<Bool> {
        Binding<Bool>(
            get: {
                !self.appSettings.keepAddressBarVisibleOnIPad
            },
            set: { hideWhileScrolling in
                let keepVisible = !hideWhileScrolling
                self.appSettings.keepAddressBarVisibleOnIPad = keepVisible
            }
        )
    }

    var isHomeButtonOnIPadSettingAvailable: Bool {
        isPad && featureFlagger.isFeatureOn(.iPadHomeButton)
    }

    var showHomeButtonOnIPadBinding: Binding<Bool> {
        Binding<Bool>(
            get: {
                self.appSettings.showHomeButtonOnIPad
            },
            set: {
                self.objectWillChange.send()
                Self.setShowHomeButtonOnIPad($0, appSettings: self.appSettings, pixelFiring: self.pixelFiring)
            }
        )
    }

    static func setShowHomeButtonOnIPad(_ isOn: Bool, appSettings: AppSettings, pixelFiring: (any PixelKitFiring)?) {
        appSettings.showHomeButtonOnIPad = isOn
        pixelFiring?.fire(isOn ? AddressBarHomeButtonPixel.settingOn : AddressBarHomeButtonPixel.settingOff, frequency: .daily)
    }

    var refreshButtonPositionBinding: Binding<RefreshButtonPosition> {
        Binding<RefreshButtonPosition>(
            get: {
                self.state.refreshButtonPosition
            },
            set: {
                PixelKit.fire($0 == .addressBar ? Pixel.Event.settingsRefreshButtonPositionAddressBar : .settingsRefreshButtonPositionMenu)
                self.appSettings.currentRefreshButtonPosition = $0
                self.state.refreshButtonPosition = $0
            }
        )
    }

    var autoplayBlockingModeBinding: Binding<AutoplayBlockingMode> {
        Binding<AutoplayBlockingMode>(
            get: {
                self.state.autoplayBlockingMode
            },
            set: {
                self.autoplaySettings.currentAutoplayBlockingMode = $0
                self.state.autoplayBlockingMode = $0
                PixelKit.fire(Pixel.Event.settingsAutoplayChanged,
                              options: .parameters([PixelParameters.autoplayBlockingMode: $0.rawValue]))
            }
        )
    }

    var addressBarShowsFullURL: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.showsFullURL },
            set: {
                PixelKit.fire($0 ? Pixel.Event.settingsShowFullURLOn : .settingsShowFullURLOff)
                self.state.showsFullURL = $0
                self.appSettings.showFullSiteAddress = $0
            }
        )
    }

    var showTrackersBlockedAnimationBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.showTrackersBlockedAnimation },
            set: {
                self.state.showTrackersBlockedAnimation = $0
                self.appSettings.showTrackersBlockedAnimation = $0
                PixelKit.fire(Pixel.Event.settingsTrackerCountInAddressBarToggled,
                              options: .parameters([PixelParameters.enabled: String($0)]))
            }
        )
    }

    var applicationLockBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.applicationLock },
            set: {
                self.privacyStore.authenticationEnabled = $0
                self.state.applicationLock = $0
            }
        )
    }

    var shouldShowNTPAfterIdleSetting: Bool {
        featureFlagger.isFeatureOn(.showNTPAfterIdleReturn)
    }

    var lastTabShortcutEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.lastTabShortcutAdapter.isEnabled },
            set: { newValue in
                self.lastTabShortcutAdapter.setEnabled(newValue)
                PixelKit.fire(newValue ? Pixel.Event.ntpAfterIdleLastTabShortcutSettingEnabled : .ntpAfterIdleLastTabShortcutSettingDisabled, frequency: .dailyAndCount)
            }
        )
    }

    var idleTimeInterval: String {
        formattedIdleThreshold(from: idleReturnEligibilityManager.idleThresholdSeconds())
    }

    var afterInactivityFooterText: String {
        if afterInactivityOption == .lastUsedTab || afterInactivityIdleInterval == .none {
            return UserText.settingsAfterInactivityFooterNone
        }
        return String(format: UserText.settingsAfterInactivityFooterFormat, idleTimeInterval)
    }

    var afterInactivityOptionBinding: Binding<AfterInactivityOption> {
        let upstream = afterInactivityOptionAdapter.afterInactivityOptionBinding
        return Binding<AfterInactivityOption>(
            get: { upstream.wrappedValue },
            set: { newValue in
                upstream.wrappedValue = newValue
                let pixel: Pixel.Event = newValue == .newTab
                    ? .ntpAfterIdleSettingChangedToNewTab
                    : .ntpAfterIdleSettingChangedToLastUsedTab
                PixelKit.fire(pixel, frequency: .dailyAndCount)
            }
        )
    }

    var afterInactivityIdleIntervalBinding: Binding<AfterInactivityIdleInterval> {
        Binding<AfterInactivityIdleInterval>(
            get: { self.afterInactivityIdleInterval },
            set: { newValue in
                self.afterInactivityIdleInterval = newValue
                try? self.afterInactivityStorage.set(newValue.seconds, for: \AfterInactivitySettingKeys.idleReturnIntervalSeconds)
                PixelKit.fire(Pixel.Event.ntpAfterIdleSettingIdleIntervalChanged,
                              frequency: .dailyAndCount,
                              options: .parameters(["idle_interval_seconds": String(newValue.seconds)]))
            }
        )
    }

    var autocompleteGeneralBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.autocomplete },
            set: {
                self.appSettings.autocomplete = $0
                self.state.autocomplete = $0
                self.clearHistoryIfNeeded()
                self.updateRecentlyVisitedSitesVisibility()
                
                if $0 {
                    PixelKit.fire(Pixel.Event.settingsGeneralAutocompleteOn)
                } else {
                    PixelKit.fire(Pixel.Event.settingsGeneralAutocompleteOff)
                }
            }
        )
    }

    var autocompletePrivateSearchBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.autocomplete },
            set: {
                self.appSettings.autocomplete = $0
                self.state.autocomplete = $0
                self.clearHistoryIfNeeded()
                self.updateRecentlyVisitedSitesVisibility()

                if $0 {
                    PixelKit.fire(Pixel.Event.settingsPrivateSearchAutocompleteOn)
                } else {
                    PixelKit.fire(Pixel.Event.settingsPrivateSearchAutocompleteOff)
                }
            }
        )
    }

    var autocompleteRecentlyVisitedSitesBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.recentlyVisitedSites },
            set: {
                self.appSettings.recentlyVisitedSites = $0
                self.state.recentlyVisitedSites = $0
                if $0 {
                    PixelKit.fire(Pixel.Event.settingsRecentlyVisitedOn)
                } else {
                    PixelKit.fire(Pixel.Event.settingsRecentlyVisitedOff)
                }
                self.clearHistoryIfNeeded()
            }
        )
    }

    var gpcBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.sendDoNotSell },
            set: {
                self.appSettings.sendDoNotSell = $0
                self.state.sendDoNotSell = $0
                NotificationCenter.default.post(name: AppUserDefaults.Notifications.doNotSellStatusChange, object: nil)
                if $0 {
                    PixelKit.fire(Pixel.Event.settingsGpcOn)
                } else {
                    PixelKit.fire(Pixel.Event.settingsGpcOff)
                }
            }
        )
    }

    var autoManageCookiePopupsBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.cookiePopupPreference.isAutoManageCookiePopupsEnabled },
            set: { isEnabled in
                let popUpsWithoutOptOuts = isEnabled ? self.state.cookiePopupPreference.isPopUpsWithoutOptOutsEnabled : false
                self.setCookiePopupPreference(.preference(
                    autoManageEnabled: isEnabled,
                    popUpsWithoutOptOutsEnabled: popUpsWithoutOptOuts
                ))
                PixelKit.fire(isEnabled ? Pixel.Event.autoconsentSettingsOn : .autoconsentSettingsOff)
            }
        )
    }

    var popUpsWithoutOptOutsBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.cookiePopupPreference.isPopUpsWithoutOptOutsEnabled },
            set: { isEnabled in
                self.setCookiePopupPreference(.preference(
                    autoManageEnabled: true,
                    popUpsWithoutOptOutsEnabled: isEnabled
                ))
                PixelKit.fire(isEnabled ? Pixel.Event.autoconsentSettingsMax : .autoconsentSettingsDefault)
            }
        )
    }

    private func setCookiePopupPreference(_ preference: CookiePopupPreference) {
        appSettings.cookiePopupPreference = preference
        state.cookiePopupPreference = preference
    }

    var voiceSearchEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.voiceSearchEnabled },
            set: { newValue in
                self.setVoiceSearchEnabled(to: newValue)
                if newValue {
                    PixelKit.fire(Pixel.Event.settingsVoiceSearchOn)
                } else {
                    PixelKit.fire(Pixel.Event.settingsVoiceSearchOff)
                }
            }
        )
    }

    var textZoomLevelBinding: Binding<TextZoomLevel> {
        Binding<TextZoomLevel>(
            get: { self.state.textZoom.level },
            set: { newValue in
                PixelKit.fire(Pixel.Event.settingsAccessiblityTextZoom, options: .parameters([
                    PixelParameters.textZoomInitial: String(self.appSettings.defaultTextZoomLevel.rawValue),
                    PixelParameters.textZoomUpdated: String(newValue.rawValue),
                ]))
                self.appSettings.defaultTextZoomLevel = newValue
                self.state.textZoom.level = newValue
            }
        )
    }

    var duckPlayerModeBinding: Binding<DuckPlayerMode> {
        Binding<DuckPlayerMode>(
            get: {
                return self.state.duckPlayerMode ?? .alwaysAsk
            },
            set: {
                self.appSettings.duckPlayerMode = $0
                self.state.duckPlayerMode = $0

                switch self.state.duckPlayerMode {
                case .alwaysAsk:
                    PixelKit.fire(Pixel.Event.duckPlayerSettingBackToDefault)
                case .disabled:
                    PixelKit.fire(Pixel.Event.duckPlayerSettingNeverSettings)
                case .enabled:
                    PixelKit.fire(Pixel.Event.duckPlayerSettingAlwaysSettings)
                default:
                    break
                }
            }
        )
    }

    private var resolvedDuckPlayerMode: DuckPlayerMode {
        if let lastEnabledDuckPlayerMode {
            return lastEnabledDuckPlayerMode
        }
        if let current = state.duckPlayerMode, current != .disabled {
            return current
        }
        return .alwaysAsk
    }

    private var resolvedNativeYoutubeMode: NativeDuckPlayerYoutubeMode {
        if let lastEnabledNativeYoutubeMode {
            return lastEnabledNativeYoutubeMode
        }
        let current = state.duckPlayerNativeYoutubeMode
        return current != .never ? current : .ask
    }

    var isDuckPlayerEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: {
                return self.state.duckPlayerMode != .disabled
            },
            set: { newValue in
                let oldMode = self.state.duckPlayerMode ?? .alwaysAsk

                if !newValue {
                    if oldMode != .disabled {
                        self.lastEnabledDuckPlayerMode = oldMode
                    }
                    self.appSettings.duckPlayerMode = .disabled
                    self.state.duckPlayerMode = .disabled
                } else {
                    let restoredMode = self.resolvedDuckPlayerMode
                    self.appSettings.duckPlayerMode = restoredMode
                    self.state.duckPlayerMode = restoredMode
                }

                if oldMode != self.state.duckPlayerMode {
                    switch self.state.duckPlayerMode {
                    case .enabled:
                        PixelKit.fire(Pixel.Event.duckPlayerSettingAlwaysSettings)
                    case .alwaysAsk:
                        PixelKit.fire(Pixel.Event.duckPlayerSettingBackToDefault)
                    case .disabled:
                        PixelKit.fire(Pixel.Event.duckPlayerSettingNeverSettings)
                    case .none:
                        break
                    }
                }
            }
        )
    }

    var isAlwaysOpenBinding: Binding<Bool> {
        Binding<Bool>(
            get: {
                return self.state.duckPlayerMode == .enabled
            },
            set: { newValue in
                let oldMode = self.state.duckPlayerMode ?? .alwaysAsk
                let newMode: DuckPlayerMode = newValue ? .enabled : .alwaysAsk

                self.appSettings.duckPlayerMode = newMode
                self.state.duckPlayerMode = newMode

                if oldMode != newMode {
                    switch newMode {
                    case .enabled:
                        PixelKit.fire(Pixel.Event.duckPlayerSettingAlwaysSettings)
                    case .alwaysAsk:
                        PixelKit.fire(Pixel.Event.duckPlayerSettingBackToDefault)
                    case .disabled:
                        PixelKit.fire(Pixel.Event.duckPlayerSettingNeverSettings)
                    }
                }
            }
        )
    }

    var duckPlayerOpenInNewTabBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.duckPlayerOpenInNewTab },
            set: {
                self.appSettings.duckPlayerOpenInNewTab = $0
                self.state.duckPlayerOpenInNewTab = $0
                if self.state.duckPlayerOpenInNewTab {
                    PixelKit.fire(Pixel.Event.duckPlayerNewTabSettingOn)
                } else {
                    PixelKit.fire(Pixel.Event.duckPlayerNewTabSettingOff)
                }
            }
        )
    }
    
    var duckPlayerNativeUI: Binding<Bool> {
        Binding<Bool>(
            get: {
                (self.featureFlagger.isFeatureOn(.duckPlayerNativeUI) || self.isInternalUser) &&
                UIDevice.current.userInterfaceIdiom == .phone
            },
            set: { _ in }
        )
    }
    
    var duckPlayerAutoplay: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.duckPlayerAutoplay },
            set: {
                self.appSettings.duckPlayerAutoplay = $0
                self.state.duckPlayerAutoplay = $0
            }
        )
    }

    var duckPlayerNativeUISERPEnabled: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.duckPlayerNativeUISERPEnabled },
            set: {
                self.appSettings.duckPlayerNativeUISERPEnabled = $0
                self.state.duckPlayerNativeUISERPEnabled = $0
                self.duckPlayerPixelHandler.fire($0 ? .duckPlayerNativeSettingsSerpOn : .duckPlayerNativeSettingsSerpOff)
            }
        )
    }

    var youTubeAdBlockingEnabled: Binding<Bool> {
        Binding<Bool>(
            get: {
                self.state.youTubeAdBlockingEnabled && !self.adBlockingAvailability.isDisabledUntilRelaunch
            },
            set: {
                self.adBlockingAvailability.clearDisableUntilRelaunch()
                guard $0 != self.state.youTubeAdBlockingEnabled else { return }
                let disclosureVisibleAtToggle = !self.state.youTubeAdBlockingDisclosureHidden
                try? self.youTubeAdBlockingStorage.set($0, for: \YouTubeAdBlockingKeys.youTubeAdBlockingEnabled)
                self.state.youTubeAdBlockingEnabled = $0
                if !$0 {
                    self.setYouTubeAnalyticsEnabled(false)
                } else if disclosureVisibleAtToggle {
                    self.setYouTubeAnalyticsEnabled(true)
                }
                PixelKit.fire($0 ? Pixel.Event.webExtensionAdBlockingEnabled : .webExtensionAdBlockingDisabled,
                              frequency: .dailyAndStandard)
                NotificationCenter.default.post(name: YouTubeAdBlockingStorageKeys.youTubeAdBlockingEnabledDidChangeNotification, object: nil)
            }
        )
    }

    var isYouTubeAdBlockingDisabledUntilRelaunch: Bool {
        state.youTubeAdBlockingEnabled && adBlockingAvailability.isDisabledUntilRelaunch
    }

    // MARK: - YouTube Sponsor Skipping (internal MVP)

    /// Same file-backed store as the tabs' instance, so writes here reach open YouTube tabs through its change notification.
    lazy var segmentSkipPreferences = SegmentSkipPreferences(store: keyValueStore)

    var isSegmentSkipAvailable: Bool {
        featureFlagger.isFeatureOn(.segmentSkip)
    }

    var segmentSkipSetting: Binding<SegmentSkipSetting> {
        Binding<SegmentSkipSetting>(
            get: { self.segmentSkipPreferences.setting },
            set: {
                self.objectWillChange.send()
                if self.segmentSkipPreferences.select($0) {
                    self.pixelFiring?.fire(SegmentSkipPixel.settingsUpdated($0), frequency: .dailyAndCount)
                }
            }
        )
    }

    /// Turning Segment Skip on while this is shown grants its analytics consent.
    var isSegmentSkipDisclaimerVisible: Bool {
        segmentSkipPreferences.isDisclaimerVisible
    }

    func segmentSkipPickerOpened() {
        pixelFiring?.fire(SegmentSkipPixel.settingsClicked, frequency: .dailyAndCount)
    }

    func setYouTubeAnalyticsEnabled(_ enabled: Bool) {
        try? youTubeAdBlockingStorage.set(enabled, for: \YouTubeAdBlockingKeys.youTubeAnalyticsEnabled)
        NotificationCenter.default.post(name: YouTubeAdBlockingStorageKeys.youTubeAnalyticsEnabledDidChangeNotification, object: nil)
    }

    var isYouTubeAdBlockingDisclosureHidden: Bool {
        state.youTubeAdBlockingDisclosureHidden
    }

    var isYouTubeAdBlockingRemotelyDisabled: Bool {
        adBlockingAvailability.isRemotelyDisabled
    }

    var duckPlayerNativeYoutubeModeBinding: Binding<NativeDuckPlayerYoutubeMode> {
        Binding<NativeDuckPlayerYoutubeMode>(
            get: {
                return self.state.duckPlayerNativeYoutubeMode
            },
            set: {
                self.appSettings.duckPlayerNativeYoutubeMode = $0
                self.state.duckPlayerNativeYoutubeMode = $0

                switch $0 {
                case .auto:
                    self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeAutomatic)
                case .ask:
                    self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeChoose)
                case .never:
                    self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeDontShow)
                }
            }
        )
    }

    var isShowDuckPlayerOnYoutubeBinding: Binding<Bool> {
        Binding<Bool>(
            get: {
                return self.state.duckPlayerNativeYoutubeMode != .never
            },
            set: { newValue in
                let oldMode = self.state.duckPlayerNativeYoutubeMode

                if !newValue {
                    if oldMode != .never {
                        self.lastEnabledNativeYoutubeMode = oldMode
                    }
                    self.appSettings.duckPlayerNativeYoutubeMode = .never
                    self.state.duckPlayerNativeYoutubeMode = .never
                } else {
                    let restoredMode = self.resolvedNativeYoutubeMode
                    self.appSettings.duckPlayerNativeYoutubeMode = restoredMode
                    self.state.duckPlayerNativeYoutubeMode = restoredMode
                }

                if oldMode != self.state.duckPlayerNativeYoutubeMode {
                    switch self.state.duckPlayerNativeYoutubeMode {
                    case .auto:
                        self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeAutomatic)
                    case .ask:
                        self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeChoose)
                    case .never:
                        self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeDontShow)
                    }
                }
            }
        )
    }

    var isOpenAutomaticallyBinding: Binding<Bool> {
        Binding<Bool>(
            get: {
                return self.state.duckPlayerNativeYoutubeMode == .auto
            },
            set: { newValue in
                let oldMode = self.state.duckPlayerNativeYoutubeMode
                let newMode: NativeDuckPlayerYoutubeMode = newValue ? .auto : .ask

                self.appSettings.duckPlayerNativeYoutubeMode = newMode
                self.state.duckPlayerNativeYoutubeMode = newMode

                if oldMode != newMode {
                    switch newMode {
                    case .auto:
                        self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeAutomatic)
                    case .ask:
                        self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeChoose)
                    case .never:
                        self.duckPlayerPixelHandler.fire(.duckPlayerNativeSettingsYoutubeDontShow)
                    }
                }
            }
        )
    }

    var duckPlayerVariantBinding: Binding<DuckPlayerVariant> {
        Binding<DuckPlayerVariant>(
            get: {
                return self.duckPlayerSettings.variant
            },
            set: {
                self.duckPlayerSettings.variant = $0
            }
        )
    }

    func setVoiceSearchEnabled(to value: Bool) {
        if value {
            enableVoiceSearch { [weak self] result in
                DispatchQueue.main.async {
                    self?.state.voiceSearchEnabled = result
                    self?.voiceSearchHelper.enableVoiceSearch(true)
                    if !result {
                        // Permission is denied
                        self?.showNoMicrophonePermissionAlert()
                    }
                }
            }
        } else {
            voiceSearchHelper.enableVoiceSearch(false)
            state.voiceSearchEnabled = false
        }
    }

    @MainActor
    private func showNoMicrophonePermissionAlert() {
        guard isSitePermissionsEnabled else {
            shouldShowNoMicrophonePermissionAlert = true
            return
        }
        let actionHandler = VoiceSearchPermissionPromptActionHandler(
            eventHandler: sitePermissionsEventHandler,
            disableVoiceSearch: { },
            dismiss: { [weak self] completion in
                self?.voiceSearchPermissionReminder?.dismiss(animated: true, completion: completion)
            },
            openSystemSettings: { [weak self] in
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                self?.urlOpener.open(url)
            })
        let reminder = NoMicPermissionAlert.buildReminder(viewModel: .voiceSearchSettings, onAction: actionHandler.handle)
        voiceSearchPermissionReminder = reminder
        presentViewController(reminder, modal: false)
        actionHandler.didShow()
    }

    var longPressBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.longPressPreviews },
            set: {
                self.appSettings.longPressPreviews = $0
                self.state.longPressPreviews = $0
            }
        )
    }

    var forceWebsiteDarkModeBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.forceWebsiteDarkMode },
            set: {
                self.darkReaderFeatureSettings.setForceDarkModeEnabled($0)
                self.state.forceWebsiteDarkMode = $0
                PixelKit.fire($0 ? Pixel.Event.webExtensionDarkReaderEnabled : .webExtensionDarkReaderDisabled,
                              frequency: .dailyAndStandard)
            }
        )
    }

    var universalLinksBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.allowUniversalLinks },
            set: {
                self.appSettings.allowUniversalLinks = $0
                self.state.allowUniversalLinks = $0
            }
        )
    }

    var crashCollectionOptInStatusBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.state.crashCollectionOptInStatus == .optedIn },
            set: {
                if self.appSettings.crashCollectionOptInStatus == .optedIn && $0 == false {
                    let crashCollection = CrashCollection(crashReportSender: CrashReportSender(platform: .iOS, pixelEvents: CrashReportSender.pixelEvents))
                    crashCollection.clearCRCID()
                }
                self.appSettings.crashCollectionOptInStatus = $0 ? .optedIn : .optedOut
                self.state.crashCollectionOptInStatus = $0 ? .optedIn : .optedOut
            }
        )
    }

    var autoClearAIChatHistoryBinding: Binding<Bool> {
        Binding<Bool>(
            get: {
                self.state.autoClearAIChatHistory
            },
            set: {
                self.appSettings.autoClearAIChatHistory = $0
                self.state.autoClearAIChatHistory = $0
            }
        )
    }

    var cookiePopUpProtectionStatus: StatusIndicator {
        return appSettings.cookiePopupPreference.isBlockingEnabled ? .on : .off
    }
    
    var emailProtectionStatus: StatusIndicator {
        return emailManager.isSignedIn ? .on : .off
    }
    
    var syncStatus: StatusIndicator {
        legacyViewProvider.syncService.authState != .inactive ? .on : .off
    }

    var enablesUnifiedFeedbackForm: Bool {
        subscriptionManager.isUserAuthenticated
    }

    // Indicates if the Paid AI Chat entitlement flag is available for the current user
    var isPaidAIChatAvailable: Bool {
        state.subscription.subscriptionFeatures.contains(.paidAIChat)
    }

    // Indicates if AI features are generally enabled
    var isAIChatEnabled: Bool {
        aiChatSettings.isAIChatEnabled
    }

    // MARK: Default Init
    init(state: SettingsState? = nil,
         legacyViewProvider: SettingsLegacyViewProvider,
         subscriptionManager: any SubscriptionManager,
         subscriptionFeatureAvailability: SubscriptionFeatureAvailability,
         voiceSearchHelper: VoiceSearchHelperProtocol,
         deepLink: SettingsDeepLinkSection? = nil,
         historyManager: HistoryManaging,
         syncPausedStateManager: any SyncPausedStateManaging,
         subscriptionDataReporter: SubscriptionDataReporting,
         aiChatSettings: AIChatSettingsProvider,
         serpSettings: SERPSettingsProviding,
         maliciousSiteProtectionPreferencesManager: MaliciousSiteProtectionPreferencesManaging,
         themeManager: ThemeManaging = ThemeManager.shared,
         experimentalAIChatManager: ExperimentalAIChatManager,
         duckPlayerSettings: DuckPlayerSettings = DuckPlayerSettingsDefault(),
         duckPlayerPixelHandler: DuckPlayerPixelFiring.Type = DuckPlayerPixelHandler.self,
         featureDiscovery: FeatureDiscovery = DefaultFeatureDiscovery(),
         urlOpener: URLOpener = UIApplication.shared,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         privacyConfigurationManager: PrivacyConfigurationManaging,
         keyValueStore: ThrowingKeyValueStoring,
         contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>,
         idleReturnEligibilityManager: IdleReturnEligibilityManaging,
         afterInactivityOptionAdapter: AfterInactivityOptionAdapter,
         lastTabShortcutAdapter: LastTabShortcutAdapter,
         systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging,
         runPrerequisitesDelegate: DBPIOSInterface.RunPrerequisitesDelegate?,
         dataBrokerProtectionViewControllerProvider: DBPIOSInterface.DataBrokerProtectionViewControllerProvider?,
         freemiumPIREligibilityChecker: FreemiumPIREligibilityChecking,
         profileStateManager: DBPProfileStateManaging,
         freemiumDBPUserStateManager: FreemiumDBPUserStateManaging,
         winBackOfferVisibilityManager: WinBackOfferVisibilityManaging,
         mobileCustomization: MobileCustomization,
         userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
         onboardingSearchExperienceSettingsResolver: OnboardingSearchExperienceSettingsResolver? = nil,
         whatsNewCoordinator: ModalPromptProvider & OnDemandModalPromptProvider,
         tabSwitcherSettings: TabSwitcherSettings = DefaultTabSwitcherSettings(),
         autoplaySettings: AutoplaySettings = DefaultAutoplaySettings(),
         darkReaderFeatureSettings: DarkReaderFeatureSettings,
         adBlockingAvailability: AdBlockingAvailabilityProviding,
         sitePermissionsEnabled: Bool = AppDependencyProvider.shared.isSitePermissionsEnabled,
         wideEvent: WideEventManaging,
         expirationReminderScheduler: SubscriptionExpirationReminderScheduling
    ) {

        self.isSitePermissionsEnabled = sitePermissionsEnabled
        self.darkReaderFeatureSettings = darkReaderFeatureSettings
        self.state = SettingsState.defaults
        self.tabSwitcherSettings = tabSwitcherSettings
        self.autoplaySettings = autoplaySettings
        self.legacyViewProvider = legacyViewProvider
        self.subscriptionManager = subscriptionManager
        self.subscriptionFeatureAvailability = subscriptionFeatureAvailability
        self.wideEvent = wideEvent
        self.expirationReminderScheduler = expirationReminderScheduler
        self.voiceSearchHelper = voiceSearchHelper
        self.deepLinkTarget = deepLink
        self.opensAtDataClearing = deepLink == .dataClearing
        self.historyManager = historyManager
        self.syncPausedStateManager = syncPausedStateManager
        self.subscriptionDataReporter = subscriptionDataReporter
        self.aiChatSettings = aiChatSettings
        self.serpSettings = serpSettings
        self.maliciousSiteProtectionPreferencesManager = maliciousSiteProtectionPreferencesManager
        self.themeManager = themeManager
        self.experimentalAIChatManager = experimentalAIChatManager
        self.duckPlayerSettings = duckPlayerSettings
        self.duckPlayerPixelHandler = duckPlayerPixelHandler
        self.featureDiscovery = featureDiscovery
        self.urlOpener = urlOpener
        self.pixelFiring = pixelFiring
        self.privacyConfigurationManager = privacyConfigurationManager
        self.keyValueStore = keyValueStore
        self.contentBlockingAssetsPublisher = contentBlockingAssetsPublisher
        self.idleReturnEligibilityManager = idleReturnEligibilityManager
        self.afterInactivityOptionAdapter = afterInactivityOptionAdapter
        self.lastTabShortcutAdapter = lastTabShortcutAdapter
        self.afterInactivityIdleInterval = AfterInactivityIdleInterval(rawValue: idleReturnEligibilityManager.idleThresholdSeconds()) ?? .default
        self.systemSettingsPiPTutorialManager = systemSettingsPiPTutorialManager
        self.runPrerequisitesDelegate = runPrerequisitesDelegate
        self.dataBrokerProtectionViewControllerProvider = dataBrokerProtectionViewControllerProvider
        self.freemiumPIREligibilityChecker = freemiumPIREligibilityChecker
        self.profileStateManager = profileStateManager
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.winBackOfferVisibilityManager = winBackOfferVisibilityManager
        self.mobileCustomization = mobileCustomization
        self.userScriptsDependencies = userScriptsDependencies
        self.onboardingSearchExperienceSettingsResolver = onboardingSearchExperienceSettingsResolver ?? OnboardingSearchExperienceSettingsResolver(
            onboardingProvider: OnboardingSearchExperience(),
            daxDialogsStatusProvider: legacyViewProvider.daxDialogsManager
        )
        self.whatsNewCoordinator = whatsNewCoordinator
        self.adBlockingAvailability = adBlockingAvailability
        setupNotificationObservers()
        updateRecentlyVisitedSitesVisibility()
        refreshNextStepsVisibility(animated: false)
        startForwardingAdapterWillChangeEvents(afterInactivityOptionAdapter)
        startForwardingAdapterWillChangeEvents(lastTabShortcutAdapter)
    }

    @MainActor
    func configureSitePermissions(store: SitePermissionsStore,
                                  favicons: SitePermissionsFaviconStore? = nil,
                                  eventHandler: @escaping (SitePermissionsEvent) -> Void,
                                  revocationHandler: @escaping (SitePermissionKey, Set<SitePermissionType>) -> Void) {
        sitePermissionsStore = store
        sitePermissionsFavicons = favicons
        sitePermissionsEventHandler = eventHandler
        sitePermissionsRevocationHandler = revocationHandler
    }

    @MainActor
    private func makeSitePermissionsCallbacks() -> SettingsSitePermissionsViewModel.Callbacks {
        Self.makeSitePermissionsCallbacks(
            eventHandler: sitePermissionsEventHandler,
            revocationHandler: sitePermissionsRevocationHandler
        )
    }

    @MainActor
    static func makeSitePermissionsCallbacks(
        eventHandler: @escaping (SitePermissionsEvent) -> Void,
        revocationHandler: @escaping (SitePermissionKey, Set<SitePermissionType>) -> Void
    ) -> SettingsSitePermissionsViewModel.Callbacks {
        var callbacks = SettingsSitePermissionsViewModel.Callbacks()
        callbacks.didOpen = {
            eventHandler(.settingsSitePermissionsOpen)
        }
        callbacks.didChangeGlobalDefault = { permissionType, decision in
            eventHandler(
                .settingsSitePermissionsGlobalChanged(type: permissionType, to: decision)
            )
        }
        callbacks.didChangeSiteDecision = { permissionType, from, to in
            eventHandler(
                .permissionCenterChanged(type: permissionType, from: from, to: to)
            )
        }
        callbacks.didOpenSystemSettings = {
            eventHandler(
                .permissionSystemSettingsOpened(type: .cameraAndMicrophone)
            )
        }
        callbacks.didRequestRevocation = { site, permissionTypes in
            revocationHandler(site, permissionTypes)
        }
        callbacks.didRemoveSite = {
            eventHandler(.permissionRemoveSite)
        }
        callbacks.didRemoveAll = {
            eventHandler(.permissionRemoveAll)
        }
        callbacks.didUndoRemoval = {
            eventHandler(.permissionRemoveUndo)
        }
        return callbacks
    }

    deinit {
        subscriptionSignOutObserver = nil
        textZoomObserver = nil
        aiChatSettingsObserver = nil
        if #available(iOS 18.2, *) {
            appForegroundObserver = nil
        }
    }
}

// MARK: Private methods
extension SettingsViewModel {
    
    // This manual (re)initialization will go away once appSettings and
    // other dependencies are observable (Such as AppIcon and netP)
    // and we can use subscribers (Currently called from the view onAppear)
    @MainActor
    private func initState() {
        // Pin the disclosure preference based on the YouTube Ad Blocking
        // storage state. For users who made an explicit choice (storage
        // non-nil), pin once and preserve it — the rollout doesn't change
        // their effective state, so the disclosure shown at their decision
        // moment is the right one. For users with no explicit choice
        // (storage nil), re-pin to the current rollout default on every
        // Settings open so the rollout flip doesn't strand them with a stale
        // "show disclosure" pin from a pre-rollout visit. Done here — not in
        // the destination view's `onAppear` — so the resulting `@Published`
        // change can't race with a push transition and pop the screen on iPad.
        let storageEnabled = try? youTubeAdBlockingStorage.value(for: \YouTubeAdBlockingKeys.youTubeAdBlockingEnabled)
        if let storageEnabled {
            if (try? youTubeAdBlockingStorage.value(for: \YouTubeAdBlockingKeys.shouldHideYouTubeAdBlockingDisclosure)) == nil {
                try? youTubeAdBlockingStorage.set(storageEnabled, for: \YouTubeAdBlockingKeys.shouldHideYouTubeAdBlockingDisclosure)
            }
        } else {
            try? youTubeAdBlockingStorage.set(adBlockingAvailability.defaultYouTubeAdBlockingEnabled,
                                              for: \YouTubeAdBlockingKeys.shouldHideYouTubeAdBlockingDisclosure)
        }
        // Same reasoning for the Segment Skip analytics disclaimer.
        if isSegmentSkipAvailable {
            segmentSkipPreferences.pinDisclosure()
        }

        self.state = SettingsState(
            appThemeStyle: appSettings.currentThemeStyle,
            appIcon: AppIconManager.shared.appIcon,
            textZoom: SettingsState.TextZoom(level: appSettings.defaultTextZoomLevel),
            addressBar: SettingsState.AddressBar(enabled: !isPad, position: appSettings.currentAddressBarPosition),
            showsFullURL: appSettings.showFullSiteAddress,
            showTrackersBlockedAnimation: appSettings.showTrackersBlockedAnimation,
            refreshButtonPosition: appSettings.currentRefreshButtonPosition,
            mobileCustomization: mobileCustomization.state,
            forceWebsiteDarkMode: darkReaderFeatureSettings.isForceDarkModeEnabled,
            sendDoNotSell: appSettings.sendDoNotSell,
            cookiePopupPreference: appSettings.cookiePopupPreference,
            autoClearAIChatHistory: appSettings.autoClearAIChatHistory,
            applicationLock: privacyStore.authenticationEnabled,
            autocomplete: appSettings.autocomplete,
            recentlyVisitedSites: appSettings.recentlyVisitedSites,
            longPressPreviews: appSettings.longPressPreviews,
            allowUniversalLinks: appSettings.allowUniversalLinks,
            activeWebsiteAccount: nil,
            activeWebsiteCreditCard: nil,
            showCreditCardManagement: false,
            version: versionProvider.versionAndBuildNumber,
            crashCollectionOptInStatus: appSettings.crashCollectionOptInStatus,
            debugModeEnabled: isInternalUser || isDebugBuild,
            voiceSearchEnabled: voiceSearchHelper.isVoiceSearchEnabled,
            speechRecognitionAvailable: voiceSearchHelper.isSpeechRecognizerAvailable,
            loginsEnabled: featureFlagger.isFeatureOn(.autofillAccessCredentialManagement),
            sitePermissionsEnabled: isSitePermissionsEnabled,
            translationsEnabled: WebPageTranslationCapability.create(featureFlagger: featureFlagger).isWebPageTranslationEnabled,
            networkProtectionConnected: false,
            subscription: SettingsState.defaults.subscription,
            sync: getSyncState(),
            syncSource: nil,
            duckPlayerEnabled: !adBlockingAvailability.isFeatureSupported && (featureFlagger.isFeatureOn(.duckPlayer) || shouldDisplayDuckPlayerContingencyMessage),
            duckPlayerMode: duckPlayerSettings.mode,
            duckPlayerOpenInNewTab: duckPlayerSettings.openInNewTab,
            duckPlayerOpenInNewTabEnabled: featureFlagger.isFeatureOn(.duckPlayerOpenInNewTab),
            duckPlayerAutoplay: duckPlayerSettings.autoplay,
            duckPlayerNativeUISERPEnabled: duckPlayerSettings.nativeUISERPEnabled,
            duckPlayerNativeYoutubeMode: duckPlayerSettings.nativeUIYoutubeMode,
            autoplayBlockingMode: autoplaySettings.currentAutoplayBlockingMode,
            youTubeAdBlockingAvailable: adBlockingAvailability.isFeatureSupported,
            youTubeAdBlockingEnabled: (try? youTubeAdBlockingStorage.value(for: \YouTubeAdBlockingKeys.youTubeAdBlockingEnabled))
                ?? adBlockingAvailability.defaultYouTubeAdBlockingEnabled,
            youTubeAdBlockingDisclosureHidden: (try? youTubeAdBlockingStorage.value(for: \YouTubeAdBlockingKeys.shouldHideYouTubeAdBlockingDisclosure)) == true
        )

        // Subscribe to DuckPlayerSettings updates
        duckPlayerSettings.duckPlayerSettingsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateDuckPlayerState()
            }
            .store(in: &cancellables)

        // Republish when YouTube Ad Block state changes (including the in-memory
        // disable-until-relaunch override on `adBlockingAvailability`). Refresh
        // `state.youTubeAdBlockingEnabled` from storage so the toggle binding
        // reflects writes made by other surfaces (e.g. the browsing menu).
        NotificationCenter.default.publisher(for: YouTubeAdBlockingStorageKeys.youTubeAdBlockingEnabledDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.state.youTubeAdBlockingEnabled =
                    (try? self.youTubeAdBlockingStorage.value(for: \YouTubeAdBlockingKeys.youTubeAdBlockingEnabled))
                    ?? self.adBlockingAvailability.defaultYouTubeAdBlockingEnabled
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        // Re-pin the disclosure and refresh the resolved YouTube Ad Blocking
        // state when the feature flagger emits — covers mid-session rollout
        // flips while Settings is open. Skips users with explicit storage so
        // their conscious decision is preserved.
        featureFlagger.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                // Refresh the UI for every flag flip so the contingency notice
                // (which reads `adBlockingAvailability.isRemotelyDisabled` live)
                // re-renders even for users with explicit storage who skip the
                // disclosure re-pin below.
                defer { self.objectWillChange.send() }
                guard (try? self.youTubeAdBlockingStorage.value(for: \YouTubeAdBlockingKeys.youTubeAdBlockingEnabled)) == nil else { return }
                let resolvedDefault = self.adBlockingAvailability.defaultYouTubeAdBlockingEnabled
                try? self.youTubeAdBlockingStorage.set(resolvedDefault, for: \YouTubeAdBlockingKeys.shouldHideYouTubeAdBlockingDisclosure)
                self.state.youTubeAdBlockingEnabled = resolvedDefault
                self.state.youTubeAdBlockingDisclosureHidden =
                    (try? self.youTubeAdBlockingStorage.value(for: \YouTubeAdBlockingKeys.shouldHideYouTubeAdBlockingDisclosure)) == true
            }
            .store(in: &cancellables)

        updateRecentlyVisitedSitesVisibility()
        refreshNextStepsVisibility(animated: false)

        if #available(iOS 18.2, *) {
            updateCompleteSetupSectionVisiblity()
        }

        setupSubscribers()
        Task { await refreshSubscriptionAndNavigateIfNeeded(origin: initialSubscriptionOrigin) }
    }

    /// Forward an adapter's `objectWillChange` events so derived values (e.g. `afterInactivityOption`,
    /// `lastTabShortcutEnabledBinding`) react to changes the adapter makes to the shared settings storage.
    private func startForwardingAdapterWillChangeEvents(_ adapter: some ObservableObject) {
        adapter.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    private func updateRecentlyVisitedSitesVisibility() {
        withAnimation {
            shouldShowRecentlyVisitedSites = state.autocomplete
        }
    }

    private func clearHistoryIfNeeded() {
        if !historyManager.isEnabledByUser {
            Task {
                _ = await self.historyManager.removeAllHistory()
            }
        }
    }

    private func getSyncState() -> SettingsState.SyncSettings {
        SettingsState.SyncSettings(enabled: legacyViewProvider.syncService.featureFlags.contains(.userInterface),
                                   title: {
            let syncService = legacyViewProvider.syncService
            let isDataSyncingDisabled = !syncService.featureFlags.contains(.dataSyncing)
            && syncService.authState == .active
            if isDataSyncingDisabled
                || syncPausedStateManager.isSyncPaused
                || syncPausedStateManager.isSyncBookmarksPaused
                || syncPausedStateManager.isSyncCredentialsPaused {
                return "⚠️ \(UserText.settingsSync)"
            }
            return SyncUI_iOS.UserText.syncTitle
        }())
    }

    private func firePixel(_ event: Pixel.Event,
                           withAdditionalParameters params: [String: String] = [:]) {
        PixelKit.fire(event, options: .parameters(params))
    }
    
    private func enableVoiceSearch(completion: @escaping (Bool) -> Void) {
        SpeechRecognizer.requestMicAccess { permission in
            if !permission {
                completion(false)
                return
            }
            completion(true)
        }
    }

    private func updateNetPStatus(connectionStatus: ConnectionStatus) {
        switch connectionStatus {
        case .connected:
            self.state.networkProtectionConnected = true
        default:
            self.state.networkProtectionConnected = false
        }
    }
    
    // Function to update local state from DuckPlayerSettings
    private func updateDuckPlayerState() {
        state.duckPlayerMode = duckPlayerSettings.mode
        state.duckPlayerOpenInNewTab = duckPlayerSettings.openInNewTab
        state.duckPlayerAutoplay = duckPlayerSettings.autoplay
        state.duckPlayerNativeUISERPEnabled = duckPlayerSettings.nativeUISERPEnabled
        state.duckPlayerNativeYoutubeMode = duckPlayerSettings.nativeUIYoutubeMode
    }

    @available(iOS 18.2, *)
    private func updateCompleteSetupSectionVisiblity() {
        if let didDismissBrowserPrompt = try? keyValueStore.object(forKey: Constants.didDismissSetAsDefaultBrowserKey) as? Bool {
            shouldShowSetAsDefaultBrowser = !didDismissBrowserPrompt
        } else {
            // No dismissal record found, show by default
            shouldShowSetAsDefaultBrowser = true
        }

        if let didDismissImportPrompt = try? keyValueStore.object(forKey: Constants.didDismissImportPasswordsKey) as? Bool {
            shouldShowImportPasswords = !didDismissImportPrompt
        } else {
            // No dismissal record found, show by default
            shouldShowImportPasswords = true
        }

        // Only proceed with checks if one of the rows from this section has not already been dismissed
        guard shouldShowSetAsDefaultBrowser || shouldShowImportPasswords else {
            return
        }

        if let secureVault = try? AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter()),
           let passwordsCount = try? secureVault.accountsCount(),
           passwordsCount >= 25 {
            permanentlyDismissCompleteSetupSection()
            return
        }

        nextStepsItemsVisibility.dismissSetAsDefaultIfAlreadyDefault()
        shouldShowSetAsDefaultBrowser = nextStepsItemsVisibility.isSetAsDefaultVisible
    }

    private var nextStepsItemsVisibility: NextStepsItemsVisibility {
        NextStepsItemsVisibility(keyValueStore: keyValueStore)
    }

    private func permanentlyDismissCompleteSetupSection() {
        try? keyValueStore.set(true, forKey: Constants.didDismissSetAsDefaultBrowserKey)
        try? keyValueStore.set(true, forKey: Constants.didDismissImportPasswordsKey)
        shouldShowSetAsDefaultBrowser = false
        shouldShowImportPasswords = false
    }

    private func formattedIdleThreshold(from seconds: Int) -> String {
        let oneHour = 3600
        if seconds >= oneHour {
            let hours = seconds / oneHour
            if hours == 1 {
                return UserText.settingsAfterInactivityIdleIntervalHourSingular
            }
            return String(format: UserText.settingsAfterInactivityIdleIntervalHoursFormat, hours)
        }
        let minutes = seconds / 60
        if minutes >= 1 {
            if minutes == 1 {
                return UserText.settingsAfterInactivityIdleIntervalMinuteSingular
            }
            return String(format: UserText.settingsAfterInactivityIdleIntervalMinutesFormat, minutes)
        }
        if seconds == 1 {
            return UserText.settingsAfterInactivityIdleIntervalSecondSingular
        }
        return String(format: UserText.settingsAfterInactivityIdleIntervalSecondsFormat, seconds)
    }
}

// MARK: Subscribers
extension SettingsViewModel {
    
    private func setupSubscribers() {

        AppDependencyProvider.shared.connectionObserver.publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                self?.updateNetPStatus(connectionStatus: status)
            }
            .store(in: &cancellables)

    }
}

// MARK: Public Methods
extension SettingsViewModel {

    enum Constants {
        static let didDismissSetAsDefaultBrowserKey = "com.duckduckgo.settings.setup.browser-default-dismissed"
        static let didDismissImportPasswordsKey = "com.duckduckgo.settings.setup.import-passwords-dismissed"
        static let shouldCheckIfDefaultBrowserKey = "com.duckduckgo.settings.setup.check-browser-default"

        // Next Steps section: timestamp (Double, timeIntervalSinceReferenceDate) of the first tap on each item.
        static let didTapAddToDockNextStepKey = "com.duckduckgo.settings.next-steps.add-to-dock-tapped-at"
        static let didTapAddWidgetNextStepKey = "com.duckduckgo.settings.next-steps.add-widget-tapped-at"
        // How long after tapping an instructional Next Steps item (Add to Dock / Add Widget) it stays visible.
        static let nextStepTapDismissalInterval: TimeInterval = 24 * 60 * 60 // 1 day
        // Whether the user has permanently hidden the entire Next Steps section.
        static let nextStepsSectionHiddenKey = "com.duckduckgo.settings.next-steps.section-hidden"
        // How long after install the "Hide" affordance for the Next Steps section becomes available.
        static let nextStepsHideMinimumInstallAge: TimeInterval = 14 * 24 * 60 * 60 // 14 days
    }

    func onFirstAppear() {
        Task {
            await initState()
            triggerDeepLinkNavigation(to: self.deepLinkTarget)
        }
    }

    func onSubsequentAppear() {
        refreshNextStepsVisibility(animated: false)
        Task {
            await setupSubscriptionEnvironment()
        }
    }

    @MainActor
    func setAsDefaultBrowser(_ source: String? = nil) {
        var parameters: [String: String] = [:]
        if let source = source {
            parameters[PixelParameters.source] = source
        }
        PixelKit.fire(Pixel.Event.settingsSetAsDefault, options: .parameters(parameters))
        systemSettingsPiPTutorialManager.playPiPTutorialAndNavigateTo(destination: .defaultBrowser)
        nextStepsItemsVisibility.recordSetAsDefaultTapped()
    }

    @available(iOS 18.2, *)
    func dismissSetAsDefaultBrowser() {
        try? keyValueStore.set(true, forKey: Constants.didDismissSetAsDefaultBrowserKey)
        updateCompleteSetupSectionVisiblity()
    }

    @available(iOS 18.2, *)
    func dismissImportPasswords() {
        try? keyValueStore.set(true, forKey: Constants.didDismissImportPasswordsKey)
        updateCompleteSetupSectionVisiblity()
    }

    // MARK: Next Steps section

    var shouldShowNextStepsSection: Bool {
        !nextStepsSectionHidden && (
            shouldShowAddToDockNextStep
                || shouldShowAddWidgetNextStep
                || shouldShowSetAddressBarPositionNextStep
                || shouldShowEnableVoiceSearchNextStep
        )
    }

    func refreshNextStepsVisibility(animated: Bool) {
        let apply = {
            self.nextStepsSectionHidden = (try? self.keyValueStore.object(forKey: Constants.nextStepsSectionHiddenKey) as? Bool) ?? false
            self.shouldShowSetAddressBarPositionNextStep = !self.isPad && self.appSettings.currentAddressBarPosition == .top
            self.shouldShowEnableVoiceSearchNextStep = self.voiceSearchHelper.isSpeechRecognizerAvailable
                && !self.voiceSearchHelper.isVoiceSearchEnabled
            self.shouldShowAddToDockNextStep = self.nextStepsItemsVisibility.isAddToDockVisible
            self.shouldShowAddWidgetNextStep = self.nextStepsItemsVisibility.isAddWidgetVisible
            self.shouldShowNextStepsHideButton = Self.hasInstallGracePeriodElapsed(
                installDate: StatisticsUserDefaults().installDate,
                requiredInterval: Constants.nextStepsHideMinimumInstallAge)
        }
        if animated {
            withAnimation { apply() }
        } else {
            apply()
        }
    }

    func hideNextStepsSection() {
        try? keyValueStore.set(true, forKey: Constants.nextStepsSectionHiddenKey)
        withAnimation { nextStepsSectionHidden = true }
    }

    func recordAddToDockNextStepTapped() {
        nextStepsItemsVisibility.recordAddToDockTapped()
    }

    func recordAddWidgetNextStepTapped() {
        nextStepsItemsVisibility.recordAddWidgetTapped()
    }

    static func recordFirstTap(forKey key: String,
                               in keyValueStore: ThrowingKeyValueStoring,
                               now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        guard (try? keyValueStore.object(forKey: key) as? Double) == nil else { return }
        try? keyValueStore.set(now, forKey: key)
    }

    static func hasTapDismissalElapsed(tappedAt: Double?,
                                       now: TimeInterval = Date().timeIntervalSinceReferenceDate,
                                       interval: TimeInterval) -> Bool {
        guard let tappedAt else { return false }
        return now - tappedAt >= interval
    }

    static func hasInstallGracePeriodElapsed(installDate: Date?,
                                             now: Date = Date(),
                                             requiredInterval: TimeInterval) -> Bool {
        guard let installDate else { return false }
        return now.timeIntervalSince(installDate) >= requiredInterval
    }

    @MainActor func shouldPresentAutofillViewWith(accountDetails: SecureVaultModels.WebsiteAccount?, card: SecureVaultModels.CreditCard?, showCreditCardManagement: Bool, showSettingsScreen: AutofillSettingsDestination? = nil, source: AutofillSettingsSource? = nil) {
        state.activeWebsiteAccount = accountDetails
        state.activeWebsiteCreditCard = card
        state.showCreditCardManagement = showCreditCardManagement
        state.showSettingsScreen = showSettingsScreen
        state.autofillSource = source
        
        presentLegacyView(.autofill)
    }

    @MainActor func shouldPresentSyncViewWithSource(_ source: String? = nil, animated: Bool = true, showDeviceActivity: Bool = false) {
        state.syncSource = source
        defer { state.syncSource = nil }
        presentLegacyView(.sync(nil, showDeviceActivity: showDeviceActivity), animated: animated)
    }

    func openEmailProtection() {
        urlOpener.open(URL.emailProtectionQuickLink)
    }

    func openEmailAccountManagement() {
        urlOpener.open(URL.emailProtectionAccountLink)
    }

    func openEmailSupport() {
        urlOpener.open(URL.emailProtectionSupportLink)
    }

    func shouldShowNewBadge(for feature: NewBadgeFeature) -> Bool {
        guard isFeatureAvailableForNewBadge(feature) else { return false }
        return newBadgeVisibilityManager.shouldShowBadge(for: feature)
    }

    func storeNewBadgeFirstImpressionDateIfNeeded(for feature: NewBadgeFeature) {
        guard isFeatureAvailableForNewBadge(feature) else { return }
        newBadgeVisibilityManager.storeFirstImpressionDateIfNeeded(for: feature)
    }

    private func isFeatureAvailableForNewBadge(_ feature: NewBadgeFeature) -> Bool {
        switch feature {
        case .personalInformationRemoval:
            return isPIRAvailable
        }
    }

    func openOtherPlatforms() {
        urlOpener.open(URL.otherDevices)
    }

    /// Whether the Subscriber Offers entry point is enabled in remote config. The caller must also
    /// require an active subscription.
    var isSubscriberOffersEnabled: Bool {
        partnershipsHubProvider.isEntryPointEnabled
    }

    var shouldShowSubscriberOffersNewBadge: Bool {
        partnershipsHubProvider.showsNewBadge
    }

    func openSubscriberOffers() {
        // The hub is a regular web page, so it opens in a new browser tab rather than inside
        // Settings. A quick link keeps that navigation in DuckDuckGo instead of handing the https
        // URL to the system default browser.
        let hubURL = partnershipsHubProvider.hubURL
        guard let quickLinkURL = URL(string: AppDeepLinkSchemes.quickLink.appending(hubURL.absoluteString)) else {
            // Fired below rather than above, so a click the user never gets a page from is not
            // counted as one that opened the hub.
            assertionFailure("Could not build a quick link for \(hubURL)")
            return
        }

        pixelFiring?.fire(SubscriptionPartnershipsHubPixel.subscriberOffersSettingsClick, frequency: .dailyAndCount)
        urlOpener.open(quickLinkURL)
    }

    func openMoreSearchSettings() {
        PixelKit.fire(Pixel.Event.settingsMoreSearchSettings)
        let url = URL.searchSettings.appendingParameter(name: SERPSettingsConstants.returnParameterKey,
                                                        value: SERPSettingsConstants.privateSearch)
        urlOpener.open(url)
    }

    func openAssistSettings() {
        PixelKit.fire(Pixel.Event.settingsOpenAssistSettings)
        let url = URL.assistSettings.appendingParameter(name: SERPSettingsConstants.returnParameterKey,
                                                        value: SERPSettingsConstants.aiFeatures)
        urlOpener.open(url)
    }

    func openAIChat() {
        urlOpener.open(AIChatEntryPointSource.paidSettingsDeepLink)
    }

    func openAIFeaturesSettings() {
        triggerDeepLinkNavigation(to: .aiChat)
    }

    func openWebTrackingProtectionLearnMore() {
        urlOpener.open(URL.webTrackingProtection)
    }
    
    func openGPCLearnMore() {
        urlOpener.open(URL.gpcLearnMore)
    }

    var shouldDisplayDuckPlayerContingencyMessage: Bool {
        duckPlayerContingencyHandler.shouldDisplayContingencyMessage
    }

    func openDuckPlayerContingencyMessageSite() {
        guard let url = duckPlayerContingencyHandler.learnMoreURL else { return }
        PixelKit.fire(Pixel.Event.duckPlayerContingencyLearnMoreClicked)
        urlOpener.open(url)
    }

    @MainActor func dismissSettings() {
        onRequestDismissSettings?()
    }

    @MainActor func openDuckAIChat() {
        onRequestOpenDuckAIChat?()
    }
}

// MARK: Legacy View Presentation
// Some UIKit views have visual issues when presented via UIHostingController so
// for all existing subviews, default to UIKit based presentation until we
// can review and migrate
extension SettingsViewModel {
    
    @MainActor func presentLegacyView(_ view: SettingsLegacyViewProvider.LegacyView, animated: Bool = true) {
        
        switch view {
        
        case .addToDock:
            presentViewController(legacyViewProvider.addToDock, modal: true)
        case .sync(let pairingInfo, let showDeviceActivity):
            let controller = legacyViewProvider.syncSettings(source: state.syncSource, pairingInfo: pairingInfo)
            if showDeviceActivity { controller.showDeviceActivity() }
            pushViewController(controller, animated: animated)
        case .appIcon: pushViewController(legacyViewProvider.appIconSettings(onChange: { [weak self] appIcon in
            self?.state.appIcon = appIcon
        }))
        case .unprotectedSites: pushViewController(legacyViewProvider.unprotectedSites)
        case .fireproofSites: pushViewController(legacyViewProvider.fireproofSites)
        case .keyboard: pushViewController(legacyViewProvider.keyboard)
        case .debug: pushViewController(legacyViewProvider.debug)
            
        case .feedback:
            presentViewController(legacyViewProvider.feedback, modal: false)
        case .autofill:
            pushViewController(legacyViewProvider.loginSettings(delegate: self,
                                                                selectedAccount: state.activeWebsiteAccount,
                                                                selectedCard: state.activeWebsiteCreditCard,
                                                                showPasswordManagement: false,
                                                                showCreditCardManagement: state.showCreditCardManagement,
                                                                showSettingsScreen: state.showSettingsScreen,
                                                                source: state.autofillSource))

        case .passwordsImport:
            pushViewController(legacyViewProvider.importPasswords(importScreen: .completeSetup,
                                                                  delegate: self,
                                                                  onFinished: { [weak self] in
                                                                      Task { @MainActor [weak self] in
                                                                          self?.handleDataImportCompletion()
                                                                      }
                                                                  }))
        }
    }
 
    @MainActor
    private func pushViewController(_ view: UIViewController, animated: Bool = true) {
        onRequestPushLegacyView?(view, animated)
    }
    
    @MainActor
    private func presentViewController(_ view: UIViewController, modal: Bool) {
        onRequestPresentLegacyView?(view, modal)
    }

    @MainActor
    private func handleDataImportCompletion() {
        AppDependencyProvider.shared.autofillLoginSession.startSession()
        pushViewController(legacyViewProvider.loginSettings(delegate: self,
                                                            selectedAccount: nil,
                                                            selectedCard: nil,
                                                            showPasswordManagement: true,
                                                            showCreditCardManagement: false,
                                                            showSettingsScreen: nil,
                                                            source: state.autofillSource))
    }
    
}

// MARK: AutofillLoginSettingsListViewControllerDelegate
extension SettingsViewModel: AutofillSettingsViewControllerDelegate {
    
    @MainActor
    func autofillSettingsViewControllerDidFinish(_ controller: AutofillSettingsViewController) {
        onRequestPopLegacyView?()
    }
}

// MARK: DataImportViewControllerDelegate
extension SettingsViewModel: DataImportViewControllerDelegate {
    @MainActor
    func dataImportViewControllerDidFinish(_ controller: DataImportViewController) {
        handleDataImportCompletion()
    }
}


// MARK: DeepLinks
extension SettingsViewModel {

    enum SettingsDeepLinkSection: Identifiable, Equatable {
        case netP(source: VPNConnectionWideEventData.ScreenSource,
                  scrollToStrictRouting: Bool = false)
        case dbp(freeScanEntryPoint: FreemiumDBPEntryPoint? = nil)
        case itr
        case subscriptionFlow(redirectURLComponents: URLComponents? = nil)
        case subscriptionPlanChangeFlow(redirectURLComponents: URLComponents? = nil)
        case restoreFlow
        case duckPlayer
        case aiChat
        case privateSearch
        case subscriptionSettings
        case subscriptionWelcome
        case customizeToolbarButton
        case customizeAddressBarButton
        case appearance
        case general
        case cookiePopupProtection
        case dataClearing
        case about
        // Add other cases as needed

        var id: String {
            switch self {
            case let .netP(source, _): return "netP-\(source.rawValue)"
            case .dbp: return "dbp"
            case .itr: return "itr"
            case .subscriptionFlow: return "subscriptionFlow"
            case .subscriptionPlanChangeFlow: return "subscriptionPlanChangeFlow"
            case .restoreFlow: return "restoreFlow"
            case .duckPlayer: return "duckPlayer"
            case .aiChat: return "aiChat"
            case .privateSearch: return "privateSearch"
            case .subscriptionSettings: return "subscriptionSettings"
            case .subscriptionWelcome: return "subscriptionWelcome"
            case .customizeToolbarButton: return "customizeToolbarButton"
            case .customizeAddressBarButton: return "customizeAddressButton"
            case .appearance: return "appearance"
            case .general: return "general"
            case .cookiePopupProtection: return "cookiePopupProtection"
            case .dataClearing: return "dataClearing"
            case .about: return "about"
            // Ensure all cases are covered
            }
        }

        // Define the presentation type: .sheet or .push
        // Default to .sheet, specify .push where needed
        var type: DeepLinkType {
            switch self {
            case .netP, .dbp, .itr, .subscriptionFlow, .subscriptionPlanChangeFlow, .restoreFlow, .duckPlayer, .aiChat, .privateSearch, .subscriptionSettings, .subscriptionWelcome, .customizeToolbarButton, .customizeAddressBarButton, .appearance, .general, .cookiePopupProtection, .dataClearing, .about:
                return .navigationLink
            }
        }

        static func subscriptionFlow(origin: String?) -> Self {
            guard let origin else { return .subscriptionFlow() }
            var components = URLComponents()
            components.queryItems = [URLQueryItem(name: AttributionParameter.origin, value: origin)]
            return .subscriptionFlow(redirectURLComponents: components)
        }

        static func subscriptionDestination(for subscription: SettingsState.Subscription, origin: SubscriptionFunnelOrigin) -> Self {
            // An interrupted purchase can leave a signed-in account without a subscription.
            guard subscription.isSignedIn, subscription.hasSubscription else {
                return .subscriptionFlow(origin: origin.rawValue)
            }
            return .subscriptionSettings
        }

        // A subscription purchase flow launched from onboarding (carries the onboarding funnel origin).
        var isOnboardingSubscriptionFlow: Bool {
            guard case .subscriptionFlow(let redirectURLComponents) = self else { return false }
            let origin = redirectURLComponents?.queryItems?.first { $0.name == AttributionParameter.origin }?.value
            return origin == SubscriptionFunnelOrigin.onboarding.rawValue
        }
    }

    // Define DeepLinkType outside the enum if not already defined
    enum DeepLinkType {
        case sheet
        case navigationLink
    }
            
    // Navigate to a section in settings
    func triggerDeepLinkNavigation(to target: SettingsDeepLinkSection?) {
        guard let target else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.deepLinkTarget = target
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self.deepLinkTarget = nil
            }
        }
    }
}

// MARK: Subscriptions
extension SettingsViewModel {

    @MainActor
    func refreshSubscriptionAndNavigateIfNeeded(origin: SubscriptionFunnelOrigin?) async {
        await setupSubscriptionEnvironment()
        guard let origin else { return }
        triggerDeepLinkNavigation(to: .subscriptionDestination(for: state.subscription, origin: origin))
    }

    /// Fetches the current subscription from the backend and updates `state.subscription` and the cache.
    /// Handles three outcomes: active subscription (populates entitlements), nil/no subscription, and no token (unauthenticated).
    @MainActor
    private func setupSubscriptionEnvironment() async {
        // 1. Start from cached state or defaults
        var updatedSubscriptionState = subscriptionStateCache.get() ?? SettingsState.defaults.subscription

        // 2. Set store availability, auth status, and offer eligibility (independent of backend subscription)
        updatedSubscriptionState.hasAppStoreProductsAvailable = subscriptionManager.hasAppStoreProductsAvailable
        updatedSubscriptionState.isSignedIn = subscriptionManager.isUserAuthenticated
        updatedSubscriptionState.isEligibleForTrialOffer = await isUserEligibleForTrialOffer()
        updatedSubscriptionState.isWinBackEligible = winBackOfferVisibilityManager.isOfferAvailable

        do {
            // 3. Fetch subscription from backend (returns nil if no subscription exists)
            guard let subscription = try await subscriptionManager.getSubscription() else {
                // 3a. No subscription on backend — reset subscription fields and exit early
                Logger.subscription.debug("No subscription data available")
                applyNoSubscriptionState(&updatedSubscriptionState)
                PixelKit.fire(Pixel.Event.settingsSubscriptionAccountWithNoSubscriptionFound, frequency: .dailyAndCount)
                applySubscriptionState(updatedSubscriptionState)
                return
            }

            // 4. Populate subscription details from backend response
            updatedSubscriptionState.platform = subscription.platform
            updatedSubscriptionState.hasSubscription = true
            updatedSubscriptionState.hasActiveSubscription = subscription.isActive
            updatedSubscriptionState.isActiveTrialOffer = subscription.hasActiveTrialOffer

            // 5. Check which features are enabled for the user (entitlements present in the access token)
            let featuresToCheck: [SubscriptionEntitlement] = [.networkProtection, .dataBrokerProtection, .identityTheftRestoration, .identityTheftRestorationGlobal, .paidAIChat]
            var enabledFeatures: [SubscriptionEntitlement] = []
            for feature in featuresToCheck {
                if let isEnabled = try? await subscriptionManager.isFeatureEnabled(feature),
                    isEnabled {
                    enabledFeatures.append(feature)
                }
            }

            // 6. Set enabled features and plan-included features
            updatedSubscriptionState.entitlements = enabledFeatures
            updatedSubscriptionState.subscriptionFeatures = subscription.features ?? []
        } catch SubscriptionManagerError.noTokenAvailable {
            // 3b. User is not authenticated — reset subscription fields (no pixel: user has no account)
            Logger.subscription.debug("No subscription data available - user not authenticated")
            updatedSubscriptionState.isSignedIn = false
            applyNoSubscriptionState(&updatedSubscriptionState)
        } catch {
            // 3c. Transient error — keep cached state as-is
            Logger.subscription.error("Failed to fetch Subscription: \(error, privacy: .public)")
        }

        // 7. Persist updated state
        applySubscriptionState(updatedSubscriptionState)
    }

    /// Caches the real subscription state and publishes it, replaced by the simulated state when one is set.
    @MainActor
    private func applySubscriptionState(_ realState: SettingsState.Subscription) {
        var realState = realState
        realState.simulatedState = nil
        subscriptionStateCache.set(realState)
        state.subscription = Self.applyingSimulatedState(subscriptionStateSimulator.simulatedState, to: realState)
    }

    /// Returns `subscription` with the fields `simulatedState` decides replaced, or unchanged when it is nil.
    static func applyingSimulatedState(_ simulatedState: SimulatedSubscriptionState?,
                                       to subscription: SettingsState.Subscription) -> SettingsState.Subscription {
        guard let simulatedState else { return subscription }
        var subscription = subscription
        subscription.simulatedState = simulatedState
        subscription.isSignedIn = simulatedState.isSignedIn
        subscription.hasSubscription = simulatedState.hasSubscription
        subscription.hasActiveSubscription = simulatedState.isActive
        subscription.isActiveTrialOffer = simulatedState.isFreeTrial
        subscription.isWinBackEligible = simulatedState.isWinBackEligible
        subscription.entitlements = simulatedState.entitlements
        subscription.subscriptionFeatures = simulatedState.subscriptionFeatures
        subscription.platform = simulatedState.subscription?.platform ?? .unknown
        return subscription
    }

    /// Resets subscription-dependent fields to their "no subscription" defaults.
    private func applyNoSubscriptionState(_ subscription: inout SettingsState.Subscription) {
        subscription.hasSubscription = false
        subscription.hasActiveSubscription = false
        subscription.entitlements = []
        subscription.platform = .unknown
        subscription.isActiveTrialOffer = false
        subscription.subscriptionFeatures = []
    }
    
    private func setupNotificationObservers() {
        subscriptionSignOutObserver = NotificationCenter.default.addObserver(forName: .accountDidSignOut,
                                                                             object: nil,
                                                                             queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            Task {
                strongSelf.subscriptionStateCache.reset()
                await strongSelf.setupSubscriptionEnvironment()
            }
        }
        
        textZoomObserver = NotificationCenter.default.addObserver(forName: AppUserDefaults.Notifications.textZoomChange,
                                                                  object: nil,
                                                                  queue: .main, using: { [weak self] _ in
            guard let self = self else { return }
            self.state.textZoom = SettingsState.TextZoom(level: self.appSettings.defaultTextZoomLevel)
        })
        
        aiChatSettingsObserver = NotificationCenter.default.addObserver(forName: .aiChatSettingsChanged,
                                                                  object: nil,
                                                                  queue: .main, using: { [weak self] _ in
            guard let self = self else { return }
            self.mobileCustomization.refreshAvailability()
            self.state.mobileCustomization = self.mobileCustomization.state
            Task { @MainActor in
                self.refreshAutoClearOptionsIfNeeded()
            }
        })

        if #available(iOS 18.2, *) {
            appForegroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self = self else { return }
                if self.shouldShowSetAsDefaultBrowser, let shouldCheckIfDefaultBrowser = try? keyValueStore.object(forKey: Constants.shouldCheckIfDefaultBrowserKey) as? Bool, shouldCheckIfDefaultBrowser {
                    self.updateCompleteSetupSectionVisiblity()
                }
            }
        }
    }

    func forgetAll(fireRequest: FireRequest) {
        autoClearActionDelegate?.performDataClearing(for: fireRequest)
    }

    func restoreAccountPurchase() async {
        await restoreAccountPurchaseV2()
    }

    func restoreAccountPurchaseV2() async {
        DispatchQueue.main.async { self.state.subscription.isRestoring = true }

        let appStoreRestoreFlow = DefaultAppStoreRestoreFlow(subscriptionManager: subscriptionManager,
                                                             storePurchaseManager: subscriptionManager.storePurchaseManager())
        let result = await appStoreRestoreFlow.syncAndRestoreAccountFromPastPurchase(wideEventData: nil)
        switch result {
        case .success:
            DispatchQueue.main.async {
                self.state.subscription.isRestoring = false
            }
            await self.setupSubscriptionEnvironment()

        case .failure(let restoreFlowError):
            DispatchQueue.main.async {
                self.state.subscription.isRestoring = false
                self.state.subscription.shouldDisplayRestoreSubscriptionError = true

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self.state.subscription.shouldDisplayRestoreSubscriptionError = false
                }
            }

            switch restoreFlowError {
            case .missingAccountOrTransactions:
                PixelKit.fire(Pixel.Event.subscriptionActivatingRestoreErrorMissingAccountOrTransactions, frequency: .dailyAndCount)
            case .pastTransactionAuthenticationError:
                PixelKit.fire(Pixel.Event.subscriptionActivatingRestoreErrorPastTransactionAuthenticationError, frequency: .dailyAndCount)
            case .failedToObtainAccessToken:
                PixelKit.fire(Pixel.Event.subscriptionActivatingRestoreErrorFailedToObtainAccessToken, frequency: .dailyAndCount)
            case .failedToFetchAccountDetails:
                PixelKit.fire(Pixel.Event.subscriptionActivatingRestoreErrorFailedToFetchAccountDetails, frequency: .dailyAndCount)
            case .failedToFetchSubscriptionDetails:
                PixelKit.fire(Pixel.Event.subscriptionActivatingRestoreErrorFailedToFetchSubscriptionDetails, frequency: .dailyAndCount)
            case .subscriptionExpired:
                PixelKit.fire(Pixel.Event.subscriptionActivatingRestoreErrorSubscriptionExpired, frequency: .dailyAndCount)
            }
        }
    }

    /// Checks if the user is eligible for a free trial subscription offer.
    /// - Returns: `true` if free trials are available and the user is eligible for a free trial, `false` otherwise.
    private func isUserEligibleForTrialOffer() async -> Bool {
        return subscriptionManager.storePurchaseManager().isUserEligibleForFreeTrial()
    }

}

// Deeplink notification handling
extension NSNotification.Name {
    static let settingsDeepLinkNotification: NSNotification.Name = Notification.Name(rawValue: "com.duckduckgo.notification.settingsDeepLink")
}

enum SettingsDeepLinkUserInfoKey {
    static let onPresented = "onPresented"
}

/// Typed wrapper for the post-presentation callback passed via `settingsDeepLinkNotification`
/// userInfo. Using a concrete type instead of a bare closure makes signature mismatches a
/// build error rather than a silent runtime nil.
struct SettingsDeepLinkCallback {
    let onPresented: () -> Void
}

// MARK: - AI Chat
extension SettingsViewModel {

    var isAiChatEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isAIChatEnabled },
            set: { newValue in
                withAnimation {
                    self.objectWillChange.send()
                    self.aiChatSettings.enableAIChat(enable: newValue)
                }
            }
        )
    }

    var aiChatBrowsingMenuEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isAIChatBrowsingMenuUserSettingsEnabled },
            set: { newValue in
                self.aiChatSettings.enableAIChatBrowsingMenuUserSettings(enable: newValue)
            }
        )
    }

    var aiChatAddressBarEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isAIChatAddressBarUserSettingsEnabled },
            set: { newValue in
                self.aiChatSettings.enableAIChatAddressBarUserSettings(enable: newValue)
            }
        )
    }

    var aiChatSearchInputEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: {
                self.onboardingSearchExperienceSettingsResolver.deferredValue ?? self.aiChatSettings.isAIChatSearchInputUserSettingsEnabled
            },
            set: { newValue in
                if self.onboardingSearchExperienceSettingsResolver.shouldUseDeferredOnboardingChoice {
                    if self.onboardingSearchExperienceSettingsResolver.storeIfDeferred(newValue) {
                        self.objectWillChange.send()
                    }
                } else {
                    guard newValue != self.aiChatSettings.isAIChatSearchInputUserSettingsEnabled else { return }
                    withAnimation {
                        self.objectWillChange.send()
                        self.aiChatSettings.enableAIChatSearchInputUserSettings(enable: newValue)
                    }
                }
            }
        )
    }

    var aiChatVoiceSearchEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isAIChatVoiceSearchUserSettingsEnabled },
            set: { newValue in
                self.aiChatSettings.enableAIChatVoiceSearchUserSettings(enable: newValue)
            }
        )
    }

    var aiChatTabSwitcherEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isAIChatTabSwitcherUserSettingsEnabled },
            set: { newValue in
                self.aiChatSettings.enableAIChatTabSwitcherUserSettings(enable: newValue)
            }
        )
    }

    var aiChatTabBarEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isAIChatTabBarUserSettingsEnabled },
            set: { newValue in
                self.aiChatSettings.enableAIChatTabBarUserSettings(enable: newValue)
                PixelKit.fire(newValue ? Pixel.Event.aiChatSettingsNavigationBarTurnedOn : .aiChatSettingsNavigationBarTurnedOff, frequency: .dailyAndCount)
            }
        )
    }

    var isKeyboardAnimationSettingVisible: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && featureFlagger.isFeatureOn(.unifiedToggleInputKeyboardEdgeSweep)
    }

    var isKeyboardAnimationEnabledBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isKeyboardAnimationEnabled },
            set: { newValue in
                self.objectWillChange.send()
                self.aiChatSettings.enableKeyboardAnimation(enable: newValue)
            }
        )
    }

    var isAutomaticContextAttachmentEnabled: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isAutomaticContextAttachmentEnabled },
            set: { newValue in
                withAnimation {
                    self.objectWillChange.send()
                    self.aiChatSettings.enableAutomaticContextAttachment(enable: newValue)
                }
            }
        )
    }

    var defaultOmnibarModeBinding: Binding<DefaultOmnibarMode> {
        Binding<DefaultOmnibarMode>(
            get: { self.aiChatSettings.defaultOmnibarMode },
            set: { newValue in
                guard newValue != self.aiChatSettings.defaultOmnibarMode else { return }
                self.objectWillChange.send()
                self.aiChatSettings.setDefaultOmnibarMode(newValue)
            }
        )
    }

    var searchAssistFrequencyBinding: Binding<SearchAssistFrequency> {
        Binding<SearchAssistFrequency>(
            get: { self.serpSettings.searchAssistFrequency },
            set: { newValue in
                guard newValue != self.serpSettings.searchAssistFrequency else { return }
                self.objectWillChange.send()
                self.serpSettings.searchAssistFrequency = newValue
                PixelKit.fire(Self.searchAssistPixel(for: newValue), frequency: .dailyAndCount)
            }
        )
    }

    var hideAIImagesBinding: Binding<HideAIImagesOption> {
        Binding<HideAIImagesOption>(
            get: { HideAIImagesOption(hidden: self.serpSettings.hideAIGeneratedImages) },
            set: { newValue in
                guard newValue.hidden != self.serpSettings.hideAIGeneratedImages else { return }
                self.objectWillChange.send()
                self.serpSettings.hideAIGeneratedImages = newValue.hidden
                PixelKit.fire(newValue.hidden ? Pixel.Event.aiFeaturesHideImagesOn : .aiFeaturesHideImagesOff, frequency: .dailyAndCount)
            }
        )
    }

    /// Maps a Search Assist frequency to its value-in-name AI Features pixel.
    private static func searchAssistPixel(for frequency: SearchAssistFrequency) -> Pixel.Event {
        switch frequency {
        case .never: return .aiFeaturesSearchAssistNever
        case .onDemand: return .aiFeaturesSearchAssistOnDemand
        case .sometimes: return .aiFeaturesSearchAssistSometimes
        case .often: return .aiFeaturesSearchAssistOften
        }
    }

    /// True when Duck.ai is off and both SERP AI settings are at their most-restrictive values.
    /// Hides the "Disable AI Features" button once everything is already disabled.
    var isAllAIDisabled: Bool {
        !aiChatSettings.isAIChatEnabled
            && serpSettings.searchAssistFrequency == .never
            && serpSettings.hideAIGeneratedImages
    }

    func disableAllAI() {
        objectWillChange.send()
        aiChatSettings.enableAIChat(enable: false)
        serpSettings.searchAssistFrequency = .never
        serpSettings.hideAIGeneratedImages = true
        PixelKit.fire(Pixel.Event.aiFeaturesDisabled, frequency: .dailyAndCount)
    }

    var isChatSuggestionsEnabled: Binding<Bool> {
        Binding<Bool>(
            get: { self.aiChatSettings.isChatSuggestionsEnabled },
            set: { newValue in
                withAnimation {
                    self.objectWillChange.send()
                    self.aiChatSettings.enableChatSuggestions(enable: newValue)
                }
            }
        )
    }

    var showTrackerCountInTabSwitcherBinding: Binding<Bool> {
        Binding<Bool>(
            get: { self.tabSwitcherSettings.showTrackerCountInTabSwitcher },
            set: { newValue in
                self.tabSwitcherSettings.showTrackerCountInTabSwitcher = newValue
                PixelKit.fire(Pixel.Event.settingsTrackerCountInTabSwitcherToggled,
                              options: .parameters([PixelParameters.enabled: String(newValue)]))
            }
        )
    }

    func launchAIFeaturesLearnMore() {
        urlOpener.open(URL.aiFeaturesLearnMore)
    }

}

@MainActor
extension SettingsViewModel: DataClearingSettingsViewModelDelegate {

    func navigateToFireproofSites() {
        presentLegacyView(.fireproofSites)
    }

    func navigateToAutoClearData() {
        let viewModel = AutoClearSettingsViewModel(
            appSettings: appSettings,
            aiChatSettings: aiChatSettings
        )
        let view = AutoClearSettingsView(viewModel: viewModel)
            .environmentObject(self)
        let hostingController = UIHostingController(rootView: view)
        pushViewController(hostingController)
    }

    func presentFireConfirmation(from sourceRect: CGRect) {
        onRequestPresentFireConfirmation?(sourceRect, { [weak self] fireRequest in
            self?.forgetAll(fireRequest: fireRequest)
        }, {
            // Cancelled - no action needed
        })
    }
    
    private func refreshAutoClearOptionsIfNeeded() {
        if !aiChatSettings.isAIChatEnabled {
            appSettings.autoClearAction = appSettings.autoClearAction.subtracting(.aiChats)
        }
    }
}

// MARK: - Settings + What's New

extension SettingsViewModel {

    @MainActor
    var shouldShowWhatsNew: Bool {
        featureFlagger.isFeatureOn(.showWhatsNewPromptOnDemand) && whatsNewCoordinator.canShowPromptOnDemand
    }

    @MainActor
    func openWhatsNew() {
        guard let viewController = whatsNewCoordinator.provideModalPrompt()?.viewController else {
            assertionFailure("Prompt should not be nil")
            return
        }

        PixelKit.fire(Pixel.Event.settingsWhatsNewOpen)
        // Set Modal false to prevent caller to set fullScreen modal presentation style.
        // Coordinator already sets the appropriate presentation style for iPhone and iPad.
        presentViewController(viewController, modal: false)
    }
    
}
