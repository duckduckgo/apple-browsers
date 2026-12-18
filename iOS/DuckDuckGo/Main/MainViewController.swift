//
//  MainViewController.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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

import AIChat
import AVFoundation
import Bookmarks
import BrokenSitePrompt
import BrowserServicesKit
import Combine
import Common
import FoundationExtensions
import Configuration
import Core
import CoreData
import DataBrokerProtection_iOS
import DDGSync
import DesignResourcesKit
import DesignResourcesKitIcons
import Kingfisher
import MetricBuilder
import NetworkExtension
import Networking
import Onboarding
import os.log
import PageRefreshMonitor
import Persistence
import PixelKit
import PrivacyConfig
import PrivacyDashboard
import RemoteMessaging
import SitePermissions
import Subscription
import Suggestions
import SwiftUI
import SystemSettingsPiPTutorial
import UIKitExtensions
import UserScript
import VPN
import WebExtensions
import WebKit
import WidgetKit
import FeatureFlags_iOS
import WebPageTranslation
import WideEvent

struct StartupOnboardingDecision {
    let shouldShowOnboarding: Bool

    init(onboardingStatus: LaunchOptionsHandler.OnboardingStatus,
         tutorialSettings: TutorialSettings,
         resumeStepStore: (any KeyedStoring<OnboardingStoringKeys>)? = nil) {
        let resumeStepStore: any KeyedStoring<OnboardingStoringKeys> = if let resumeStepStore { resumeStepStore } else { UserDefaults.app.keyedStoring() }
        switch resumeStepStore.resumeStep {
        case .downloadReasonSelection, .setDefaultBrowser, .aiIntro, .addToDockPromo, .appIconSelection,
             .addressBarPositionSelection, .searchExperienceSelection,
             .duckAIQuerySelection, .interludeDuckAI,
             .aiSearchSettingsSelection, .aiModelSelection,
             .toggleInputModeSelection, .keepDuckAISelection, .adBlockingPersonalization, .tryVPN, .tryVPNFollowUp,
             .quickSetup:
            shouldShowOnboarding = true
            return
        case .duckAIAnswerStep:
            shouldShowOnboarding = false
            return
        case .none:
            break
        }

        switch onboardingStatus {
        case .notOverridden:
            shouldShowOnboarding = !tutorialSettings.hasSeenOnboarding
        case let .overridden(.developer(completed: isOnboardingCompleted)):
            shouldShowOnboarding = !isOnboardingCompleted
        case let .overridden(.uiTests(completed: isOnboardingCompleted)):
            tutorialSettings.hasSeenOnboarding = isOnboardingCompleted
            shouldShowOnboarding = !tutorialSettings.hasSeenOnboarding
        }
    }
}

enum FloatingGlassAppearancePolicy {

    static func pageBackgroundColor(isNewTabPageVisible: Bool,
                                    contentBackgroundColor: UIColor?,
                                    underPageBackgroundColor: UIColor?,
                                    siteThemeColor: UIColor?) -> UIColor? {
        guard !isNewTabPageVisible else { return nil }
        return contentBackgroundColor ?? siteThemeColor ?? underPageBackgroundColor
    }

    static func interfaceStyle(isFireMode: Bool,
                               traitCollection: UITraitCollection,
                               pageBackgroundColor: UIColor?) -> UIUserInterfaceStyle {
        if isFireMode {
            return .dark
        }
        // Follow the page in both themes: forcing dark glass over a light page leaves its white icons washed out.
        guard let pageBackgroundColor else {
            return traitCollection.userInterfaceStyle == .dark ? .dark : .light
        }
        let resolvedColor = pageBackgroundColor.resolvedColor(with: traitCollection)
        return resolvedColor.brightnessPercentage < 50 ? .dark : .light
    }
}

class MainViewController: UIViewController {

    /// iOS may deliver buffered accelerometer data as a spurious shake when returning from background.
    private static let shakeIgnoreIntervalAfterForeground: TimeInterval = 1.0

    override var preferredStatusBarStyle: UIStatusBarStyle {
        if viewCoordinator?.isVoiceModeStatusBackgroundActive == true {
            return .lightContent
        }
        return ThemeManager.shared.currentTheme.statusBarStyle
    }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        let isIPad = UIDevice.current.userInterfaceIdiom == .pad

        return isIPad ? [.left, .right] : []
    }

    weak var findInPageView: FindInPageView?

    private var isFindInPageChromeLockActive = false
    private var didFindInPageHideChrome = false
    private var findInPageDismissalTimer: Timer?
    private var findResultVisibilityWorkItem: DispatchWorkItem?
    private weak var findInPagePanGestureRecognizer: UIPanGestureRecognizer?
    private var delegateFindViewport: CGRect?

    weak var notificationView: UIView?

    var chromeManager: BrowserChromeManager!

#if DEBUG || ALPHA
    var automationServer: AutomationServer?
#endif

    var allowContentUnderflow = false {
        didSet {
            viewCoordinator.constraints.contentContainerTop.constant = allowContentUnderflow ? contentUnderflow : 0
        }
    }

    var contentUnderflow: CGFloat {
        return 3 + (allowContentUnderflow ? -viewCoordinator.navigationBarContainer.frame.size.height : 0)
    }

    var isShowingAutocompleteSuggestions: Bool {
        suggestionTrayController?.isShowingAutocompleteSuggestions == true
    }

    lazy var emailManager: EmailManager = {
        let emailManager = EmailManager()
        emailManager.aliasPermissionDelegate = self
        emailManager.requestDelegate = self
        return emailManager
    }()

    var newTabPageViewController: (any NewTabPage)?
    var isAddressBarHandOffInProgress = false
    var isPerformingOnboardingInputHandoff = false
    var isPresentingNewTabInputDirectly = false

    private let daxGreetingActivity: DaxGreetingActivityStore?
    lazy var daxGreetingService = DaxGreetingServiceFactory.makeService(
        activityStore: daxGreetingActivity,
        privacyConfigurationManager: privacyConfigurationManager,
        aiChatSettings: aiChatSettings,
        adBlockingAvailability: adBlockingAvailability)

    private lazy var newTabPageControllerStore = NewTabPageControllerStore(builder: newTabPageBuilder)

    private lazy var newTabPageBuilder = NewTabPageBuilder(favoritesInteractionModel: favoritesViewModel,
                                                           homePageMessagesConfiguration: homePageConfiguration,
                                                           subscriptionDataReporting: subscriptionDataReporter,
                                                           daxDialogsManager: daxDialogsManager,
                                                           onboardingFlowProvider: onboardingManager,
                                                           faviconLoader: faviconLoader,
                                                           faviconsCache: favicons,
                                                           remoteMessagingActionHandler: remoteMessagingActionHandler,
                                                           remoteMessagingImageLoader: remoteMessagingImageLoader,
                                                           remoteMessagingPixelReporter: remoteMessagingPixelReporter,
                                                           appSettings: appSettings,
                                                           aiChatSettings: aiChatSettings,
                                                           subscriptionManager: subscriptionManager,
                                                           internalUserCommands: internalUserCommands,
                                                           floatingUIManager: floatingUIManager,
                                                           redesignFeature: NewTabPageRedesignFeature(featureFlagger: featureFlagger, keyValueStore: keyValueStore),
                                                           daxGreetingProvider: daxGreetingService,
                                                           daxGreetingChanges: (daxGreetingActivity?.changes ?? Empty().eraseToAnyPublisher())
                                                               .merge(with: daxGreetingService.debugChanges)
                                                               .eraseToAnyPublisher(),
                                                           returnSettings: NewTabPageReturnSettings(afterInactivityOptionAdapter: afterInactivityOptionAdapter,
                                                                                                    lastTabShortcutAdapter: lastTabShortcutAdapter,
                                                                                                    idleReturnEligibilityManager: idleReturnEligibilityManager,
                                                                                                    keyValueStore: keyValueStore,
                                                                                                    featureFlagger: featureFlagger))

    var tabsBarController: TabsBarViewController?
    var suggestionTrayController: SuggestionTrayViewController?

    let homePageConfiguration: HomePageConfiguration
    let remoteMessagingActionHandler: RemoteMessagingActionHandling
    let remoteMessagingImageLoader: RemoteMessagingImageLoading
    let remoteMessagingPixelReporter: RemoteMessagingPixelReporting?
    let whatsNewRepository: WhatsNewMessageRepository
    let tabManager: TabManager
    let previewsSource: TabPreviewsSource
    let appSettings: AppSettings
    private let duoSupportSettings: any KeyedStoring<DuoSupportDebugKeys> = UserDefaults.app.keyedStoring()
    let toggleModeStorage: ToggleModeStoring
    var fireExecutor: FireExecuting
    private var launchTabObserver: LaunchTabNotification.Observer?
    private var isMenuAlertVisible: Bool?
    /// Rebuilds the open website menu from its tab, so a row reflects a change while the menu is on screen.
    private var refreshOpenBrowsingMenu: (() -> Void)?
    private weak var sitePermissionAnimationTab: TabViewController?
    var isNewTabPageVisible: Bool {
        newTabPageViewController != nil
    }

    var hasInlineNewTabPageInput: Bool {
        newTabPageViewController?.hasInlineSearchInput == true
    }

    /// Allows delayed keyboard callbacks to detect cancellation.
    private(set) var appOpenKeyboardRequestID = UUID()
    /// Prevents automatic screen dismissal from cancelling the pending app-open keyboard request.
    private var isClearingNavigationForAppOpen = false

    func cancelPendingAppOpenKeyboard() {
        // Automatic dismissal can end editing or select the tab switcher's browsing mode.
        guard !isClearingNavigationForAppOpen else { return }
        // Tab transitions and the user's own cancel end the staged session themselves; dropping the flag
        // keeps a later retract from touching a session the user starts.
        hasStagedNewTabPageFocus = false
        appOpenKeyboardRequestID = UUID()
    }

    func retractStagedNewTabPageFocusAndCancelPendingAppOpenKeyboard() {
        // The retract comes first because the cancel drops the staged flag it needs.
        retractStagedNewTabPageFocus()
        cancelPendingAppOpenKeyboard()
    }

    /// After a Face ID unlock, iOS keeps the app inactive for up to about 2 s while its Face ID indicator goes away.
    /// The unlocked page can take focus during that time; iOS shows the keyboard once the app is active.
    private var isFinishingAppLockUnlock = false
    /// Set while the page was drawn focused ahead of the app-open keyboard flow, which then confirms or retracts it.
    private(set) var hasStagedNewTabPageFocus = false
    /// The app-open request whose keyboard flow focused the New Tab Page, which a launch action can still take back.
    private var newTabPageFocusedByAppOpenRequestID: UUID?
    private var appLockUnlockCancellables = Set<AnyCancellable>()

    private var isAppOpenKeyboardWindowVisible: Bool {
        let applicationState = UIApplication.shared.applicationState
        guard applicationState == .active || (applicationState == .inactive && isFinishingAppLockUnlock),
              let window = viewIfLoaded?.window, !window.isHidden, window.isKeyWindow else { return false }
        // The blank snapshot covers a browser window that remains visible and key.
        let sceneWindows = window.windowScene?.windows ?? UIApplication.shared.foregroundSceneWindows
        return !sceneWindows.contains {
            !$0.isHidden && ($0.rootViewController is AuthenticationViewController || $0.rootViewController is BlankSnapshotViewController)
        }
    }
    private var appOpenKeyboardWindowCancellable: AnyCancellable?

    /// App Lock hides this window until an unlock succeeds, which can take more than one attempt
    /// and can finish before the app is active again. Backgrounding cancels the wait.
    func runWhenAppOpenKeyboardWindowVisible(_ handler: @escaping () -> Void) {
        appOpenKeyboardWindowCancellable = nil
        guard !isAppOpenKeyboardWindowVisible else {
            handler()
            return
        }
        let requestID = appOpenKeyboardRequestID
        appOpenKeyboardWindowCancellable = NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIWindow.didBecomeHiddenNotification))
            .merge(with: NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                guard appOpenKeyboardRequestID == requestID else {
                    appOpenKeyboardWindowCancellable = nil
                    return
                }
                guard isAppOpenKeyboardWindowVisible else { return }
                appOpenKeyboardWindowCancellable = nil
                handler()
            }
    }

    var autoClearInProgress = false
    var autoClearShouldRefreshUIAfterClear = true
    private var hasLoadedInitialView = false
    private weak var burningOverlayView: UIView?
    /// While pending, the first visit is deferred. Every startup exit must call completeNewTabPageOnboarding() after dismissal.
    private(set) var isStartupOnboardingPending = false
    /// Emits when the onboarding state changes or the browser first appears, so the main menu is rebuilt with the state it can now read.
    let menuRebuildRequests = PassthroughSubject<Void, Never>()
    private var hasRequestedMenuRebuildOnFirstAppearance = false
    private(set) lazy var startupOnboardingCover = StartupOnboardingCover(
        parentViewController: self,
        fallbackBackgroundColor: themeManager.currentTheme.onboardingBackgroundColor
    )

    let privacyConfigurationManager: PrivacyConfigurationManaging

    let bookmarksDatabase: CoreDataDatabase
    private var favoritesViewModel: FavoritesListInteracting
    let syncService: DDGSyncing
    let aiChatSyncCleaner: AIChatSyncCleaning?
    let syncDataProviders: SyncDataProviders
    let syncPausedStateManager: any SyncPausedStateManaging

    let userScriptsDependencies: DefaultScriptSourceProvider.Dependencies
    let contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>
    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    /// The iPad Duck.ai chats sidebar, shared by every Duck.ai tab.
    let iPadChatListSidebarState = IPadChatListSidebarState()
    let duckAiFireModeStorageHandler: DuckAiNativeStorageHandling?
    let downloadManager: DownloadManager
    let downloadMetadataStore: DownloadMetadataStore?

    private let tutorialSettings: TutorialSettings
    private let contextualOnboardingLogic: ContextualOnboardingLogic
    let contextualOnboardingPixelReporter: OnboardingPixelReporting
    var linearOnboardingContext: OnboardingIntroContext?
    private let statisticsStore: StatisticsStore
    let voiceSearchHelper: VoiceSearchHelperProtocol
    let featureFlagger: FeatureFlagger
    let wideEvent: WideEventManaging
    let subscriptionExpirationReminderScheduler: SubscriptionExpirationReminderScheduling
    private(set) var isSelectingTabBySwipe = false
    private let longPressBarMenuBuilder = LongPressBarMenuBuilder()
    let idleReturnEligibilityManager: IdleReturnEligibilityManaging
    let afterInactivityOptionAdapter: AfterInactivityOptionAdapter
    let lastTabShortcutAdapter: LastTabShortcutAdapter
    let ntpAfterIdleInstrumentation: NTPAfterIdleInstrumentation
    let idleReturnTabCountInstrumentation: IdleReturnTabCountInstrumentation
    let postIdleSessionInstrumentation: PostIdleSessionInstrumentation
    let usageContextProvider: UsageContextProviding
    let newTabPageSessionInstrumentation: NewTabPageSessionInstrumentation
    /// Set by the data clearing path so the New Tab Page it lands on is attributed to the
    /// Fire button rather than to an ordinary new tab. Consumed by the next visit start.
    private var isAttachingNewTabPageAfterFire = false
    private var newTabPageReturnTimeAwayMs: Int?
    private var hasNotedNewTabPageReturn = false
    private var isAfterIdlePresentationPending = false
    private lazy var newTabPagePresentation = NewTabPagePresentationCoordinator { [weak self] in
        guard let self else { return false }
        return isAppOpenKeyboardWindowVisible && isNewTabPageVisible
            && presentedViewController == nil
            && (!isAfterIdlePresentationPending || hasNotedNewTabPageReturn)
    }
    /// VPN connection state as the user left the New Tab Page for the VPN screen, so a toggle made
    /// there can be told apart from a reconnect that happened on its own.
    var vpnConnectedWhenLeavingNewTabPage: Bool?
    let duckAIWideEventInstrumentation: DuckAIWideEventInstrumentation
    let duckAISessionInstrumentation: DuckAISessionInstrumentation
    let duckAIEntryInstrumentation: DuckAIEntryInstrumentation
    /// The new tab page onboarding's Try Duck.ai opened the address bar on, until the next entry.
    weak var onboardingPromoTab: Tab?
    /// Where voice search was opened from outside the address bar, e.g. a widget; nil when opened in-app.
    private var voiceSearchEntrySource: AIChatEntryPointSource?
    let syncAutoRestoreHandler: SyncAutoRestoreHandling
    let syncSetupAttemptTracker: SyncSetupAttemptTracker
    private let lastActiveTabStore: LastActiveTabStoring
    let fireModeCapability: FireModeCapable
    let pixelFiring: (any PixelKitFiring)?

    @UserDefaultsWrapper(key: .syncDidShowSyncPausedByFeatureFlagAlert, defaultValue: false)
    private var syncDidShowSyncPausedByFeatureFlagAlert: Bool

    @UserDefaultsWrapper(key: .hadVPNEntitlements, defaultValue: false)
    private var hadVPNEntitlements: Bool

    private var localUpdatesCancellable: AnyCancellable?
    private var syncUpdatesCancellable: AnyCancellable?
    private var syncFeatureFlagsCancellable: AnyCancellable?
    private var favoritesDisplayModeCancellable: AnyCancellable?
    private var duckAIChatCountCancellable: AnyCancellable?
    private var duckAIChatCount = 0
    private var emailCancellables = Set<AnyCancellable>()
    private var urlInterceptorCancellables = Set<AnyCancellable>()
    private var settingsDeepLinkcancellables = Set<AnyCancellable>()
    private let tunnelDefaults = UserDefaults.networkProtectionGroupDefaults
    private var vpnCancellables = Set<AnyCancellable>()
    private var feedbackCancellable: AnyCancellable?
    private var aiChatCancellables = Set<AnyCancellable>()
    private var aiChatChromeChipCancellables = Set<AnyCancellable>()
    private weak var boundAIChatChromeChipCoordinator: AIChatContextualSheetCoordinator?
    /// Separates "bound to no tab" from "never bound", so a launch onto a tab-less NTP still refreshes.
    private var hasBoundAIChatChromeChip = false
    /// iPad only: shows the contextual Duck.ai surface beside the page.
    lazy var contextualSidebarPresenter: AIChatContextualSidebarPresenter? = makeContextualSidebarPresenter()
    /// Watches a live window resize for its end, when the contextual surface settles where it fits.
    var contextualSurfaceResizeEndObservation: NSKeyValueObservation?
    private var settingsCancellables = Set<AnyCancellable>()
    private var webViewViewportRefreshCancellable: AnyCancellable?
    private lazy var floatingDomainCapsuleController = FloatingDomainCapsuleController { [weak self] in
        guard let self else { return }
        if let tab = self.currentTab {
            self.beginToolbarRevealAttempt(from: tab)
        }
        self.chromeManager.reset(animated: true)
    }
    private lazy var toolbarRevealInstrumentation: ToolbarRevealInstrumentation = {
#if DEBUG
        let isSampled: Bool? = ProcessInfo.isRunningUITests ? true : nil
#else
        let isSampled: Bool? = nil
#endif
        return ToolbarRevealInstrumentation(
            isEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.toolbarRevealTelemetry) },
            pixelFiring: pixelFiring,
            isSampled: isSampled
        )
    }()
    /// Drives the floating-UI capsule morph frame-by-frame during animated bar reveal/hide so the
    /// pill physically morphs into/out of the bars, matching the scroll transition.
    private let chromeMorphAnimator = ChromeMorphAnimator()
    private lazy var toolbarRevealTipPresenter = ToolbarRevealTipPresenter { [weak self] in
        self?.hasCompletedBrowserOnboarding == true
    }
    private weak var displayedTab: TabViewController?
    private let chromeMorphTraceRecorder = ProcessInfo.isRunningUITests ? ChromeMorphTraceRecorder() : nil
    /// The last true chrome-visibility fraction requested (1 = fully shown, 0 = hidden). Tracked
    /// separately from container alpha because the floating capsule morph drives chrome alpha with a
    /// non-linear handoff ramp, so alpha is no longer a reliable source for the real percent.
    private var lastChromeVisibilityPercent: CGFloat = 1
    private var isStatusBarHiddenWithCollapsedBars = false
    private(set) var isTabSwitcherTransitionOwningToolbar = false

    func beginTabSwitcherToolbarOwnership() {
        interruptToolbarRevealAttempt()
        isTabSwitcherTransitionOwningToolbar = true
    }

    func endTabSwitcherToolbarOwnership() {
        isTabSwitcherTransitionOwningToolbar = false
        guard isFloatingUIEnabled else { return }
        refreshSettledFloatingGlassAppearance()
    }

    /// Call only once transition overlays are gone: glass snapshotted mid-morph samples the wrong background and lands dark.
    func revealFloatingToolbarAfterTabSwitcherTransition() {
        isTabSwitcherTransitionOwningToolbar = false
        // Non-floating transitions never conceal the toolbar or reset chrome, so forcing
        // alpha here would desync `lastChromeVisibilityPercent` and break tap-to-show-bars.
        guard isFloatingUIEnabled else { return }

        let toolbar: BrowserToolbarView = viewCoordinator.toolbar
        _ = themeColorManager.updateThemeColor()
        refreshSettledFloatingGlassAppearance()
        toolbar.layoutIfNeeded()

        guard !UIAccessibility.isReduceMotionEnabled else {
            toolbar.transform = .identity
            toolbar.alpha = 1
            return
        }

        let revealScale = TabSwitcherTransition.Constants.floatingToolbarRevealScale
        toolbar.alpha = 0
        toolbar.transform = CGAffineTransform(scaleX: revealScale, y: revealScale)
        UIView.animate(withDuration: TabSwitcherTransition.Constants.floatingToolbarRevealDuration,
                       delay: 0,
                       usingSpringWithDamping: 0.86,
                       initialSpringVelocity: 0.35,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            toolbar.alpha = 1
            toolbar.transform = .identity
        }
    }

    private func refreshSettledFloatingGlassAppearance() {
        guard isFloatingUIEnabled else { return }
        let interfaceStyle = settledFloatingGlassInterfaceStyle
        viewCoordinator.toolbar.refreshMaterialAppearance(interfaceStyle: interfaceStyle)
        // The toolbar only refreshes an omnibar it hosts. With a top address bar the omnibar sits
        // in the navigation bar container instead, so its glass keeps the style it was snapshotted
        // with and lands opaque before flipping translucent a frame later.
        if !viewCoordinator.isOmnibarInToolbar,
           let barView = viewCoordinator.omniBar.barView as? DefaultOmniBarView {
            barView.refreshMaterialAppearance(interfaceStyle: interfaceStyle)
        }
    }

    private var settledFloatingGlassInterfaceStyle: UIUserInterfaceStyle {
        FloatingGlassAppearancePolicy.interfaceStyle(
            isFireMode: tabManager.currentBrowsingMode == .fire,
            traitCollection: UITraitCollection(userInterfaceStyle: themeManager.currentInterfaceStyle),
            pageBackgroundColor: settledFloatingGlassPageBackgroundColor)
    }

    private var settledFloatingGlassPageBackgroundColor: UIColor? {
        floatingGlassPageBackgroundColor(contentBackgroundColor: currentTab?.floatingPageBackgroundColor)
    }

    private func floatingGlassPageBackgroundColor(contentBackgroundColor: UIColor?) -> UIColor? {
        FloatingGlassAppearancePolicy.pageBackgroundColor(
            isNewTabPageVisible: isNewTabPageVisible,
            contentBackgroundColor: contentBackgroundColor,
            underPageBackgroundColor: currentTab?.webView?.underPageBackgroundColor,
            siteThemeColor: currentTab?.webView?.themeColor)
    }

    var floatingTabSwitcherTransitionBackgroundColor: UIColor {
        settledFloatingGlassPageBackgroundColor ?? themeManager.currentTheme.backgroundColor
    }

    private var lastWindowControlsRowState: (sharesRow: Bool, tabsBarHidden: Bool, topInset: CGFloat) = (false, false, -1)
    private lazy var isWindowControlsRowEnabled = WindowControlsRowLayout.isEnabled()
    private var lastForegroundEntryDate = Date.distantPast
    private var syncRecoveryPromptService: SyncRecoveryPromptService?
    private var currentNTPEscapeHatch: EscapeHatchModel?
    private var hasCompletedInitialLoad = false
    var isLoadingInitialView: Bool { hasLoadedInitialView && !hasCompletedInitialLoad }

    let subscriptionFeatureAvailability: SubscriptionFeatureAvailability
    let subscriptionDataReporter: SubscriptionDataReporting

    let contentScopeExperimentsManager: ContentScopeExperimentsManaging
    private lazy var faviconLoader: FavoritesFaviconLoading = FavoritesFaviconLoader()
    private lazy var faviconsFetcherOnboarding = FaviconsFetcherOnboarding(syncService: syncService, syncBookmarksAdapter: syncDataProviders.bookmarksAdapter)

    private lazy var browsingMenuHeaderDataSource = BrowsingMenuHeaderDataSource()
    private lazy var browsingMenuHeaderStateProvider = BrowsingMenuHeaderStateProvider()

    lazy var bookmarksFileFlow = BookmarksFileFlow(bookmarksDatabase: bookmarksDatabase, appSettings: appSettings)
    lazy var mainMenuBookmarks = MainMenuBookmarks(database: bookmarksDatabase, appSettings: appSettings)

    lazy var menuBookmarksViewModel: MenuBookmarksInteracting = {
        let viewModel = MenuBookmarksViewModel(bookmarksDatabase: bookmarksDatabase, syncService: syncService)
        viewModel.favoritesDisplayMode = appSettings.favoritesDisplayMode
        return viewModel
    }()

    var pendingTabSwitcherMultiSelection: (mode: BrowsingMode, tabIDs: Set<TabUID>)?

    weak var tabSwitcherController: TabSwitcherViewController? {
        didSet {
            if tabSwitcherController != nil {
                remoteMessageImpressionReporter.reset()
            }
        }
    }
    var tabSwitcherButton: TabSwitcherButton?
    var omniBarTabSwitcherButton: TabSwitcherButton?

    let gestureBookmarksButton = GestureToolbarButton()

    lazy var fireButtonAnimator: FireButtonAnimator = FireButtonAnimator(appSettings: appSettings)

    let bookmarksCachingSearch: BookmarksCachingSearch

    lazy var tabSwitcherTransition = TabSwitcherTransitionDelegate()
    var currentTab: TabViewController? {
        return tabManager.current(createIfNeeded: false)
    }

    var searchBarRect: CGRect {
        let view = UIApplication.shared.firstKeyWindow?.rootViewController?.view
        return viewCoordinator.omniBar.barView.searchContainer.convert(viewCoordinator.omniBar.barView.searchContainer.bounds, to: view)
    }

    var keyModifierFlags: UIKeyModifierFlags?
    var showKeyboardAfterFireButton: DispatchWorkItem?
    /// Keyboard focus that waits for the tab switcher to close, because `enterSearch()` does nothing while it's up.
    private var pendingTabSwitcherKeyboard: (tab: Tab, requestID: UUID)?
    /// Set while Fire dismisses the tab switcher: the post-Fire keyboard rule decides for the page it lands on.
    private var isDismissingTabSwitcherForFire = false

    // Duck.ai fire onboarding flow — see MainViewController+DuckAIFireOnboarding.swift
    var duckAIFireOnboardingFlow = DuckAIFireOnboardingFlowContext()

    // Skip SERP flow (focusing on autocomplete logic) and prepare for new navigation when selecting search bar
    private var skipSERPFlow = true

    var postClear: (() -> Void)?
    var clearInProgress = false

    required init?(coder: NSCoder) {
        fatalError("Use init?(code:")
    }

    let featureDiscovery: FeatureDiscovery
    let fireproofing: Fireproofing
    let favicons: FaviconManaging
    let websiteDataManager: WebsiteDataManaging
    let textZoomCoordinatorProvider: TextZoomCoordinatorProviding

    var historyManager: HistoryManaging
    var viewCoordinator: MainViewCoordinator!
    let aiChatSettings: AIChatSettingsProvider
    let aiChatAddressBarExperience: AIChatAddressBarExperienceProviding
    let privacyStats: PrivacyStatsProviding

    let customConfigurationURLProvider: CustomConfigurationURLProviding
    let experimentalAIChatManager: ExperimentalAIChatManager
    let daxDialogsManager: DaxDialogsManaging
    let onboardingSearchExperienceSettingsResolver: OnboardingSearchExperienceSettingsResolver
    // Used to suppress the post-fire search-focus keyboard for that dialog, which must appear with the keyboard down.
    private let onboardingCompletionDialogDecider: OnboardingEndOfJourneyTryAIDialogDeciding = OnboardingEndOfJourneyTryAIProvider()
    let dbpIOSPublicInterface: DBPIOSInterface.PublicInterface?
    let freemiumPIREligibilityChecker: FreemiumPIREligibilityChecking
    let freemiumPIRDebugSettings: FreemiumPIRDebugSettings
    let freemiumDBPUserStateManager: FreemiumDBPUserStateManaging
    let profileStateManager: DBPProfileStateManaging
    let remoteMessagingDebugHandler: RemoteMessagingDebugHandling

    let maliciousSiteProtectionPreferencesManager: MaliciousSiteProtectionPreferencesManaging
    private lazy var themeColorManager: SiteThemeColorManager = {
        SiteThemeColorManager(viewCoordinator: viewCoordinator,
                              currentTabViewController: { [weak self] in self?.currentTab }(),
                              appSettings: appSettings,
                              themeManager: themeManager,
                              isFloatingUIEnabled: isFloatingUIEnabled)
    }()

    // Refresh glass when page colors change.
    private var pageBackgroundColorObservation: NSKeyValueObservation?
    /// Results-page colour per appearance, so a search from any page can hand off to it.
    let searchPageColorMemory = SearchPageColorMemory()
    let searchPageHeaderMemory = SearchPageHeaderMemory()
    /// Set by a submit until its load is requested; cleared on the next runloop pass.
    var pendingFirstPaintCover: PendingFirstPaintCover?
    private var siteThemeColorObservation: NSKeyValueObservation?
    private var pageContentBackgroundColorObservation: NSKeyValueObservation?

    private func observePageBackgroundColor(for tab: TabViewController) {
        pageBackgroundColorObservation = tab.webView.observe(\.underPageBackgroundColor, options: [.initial, .new]) { [weak self, weak tab] _, _ in
            tab?.pullToRefreshViewAdapter?.webViewUnderPageBackgroundDidChange()
            self?.refreshSettledFloatingGlassAppearance()
        }
        siteThemeColorObservation = tab.webView.observe(\.themeColor, options: [.initial, .new]) { [weak self] _, _ in
            self?.refreshSettledFloatingGlassAppearance()
        }
        pageContentBackgroundColorObservation = tab.observe(\.floatingPageBackgroundColor, options: [.initial, .new]) { [weak self] _, _ in
            self?.refreshSettledFloatingGlassAppearance()
        }
    }

    private lazy var browsingMenuSheetCapability = BrowsingMenuSheetCapability.create()

    private let promptExposureReporter: PromptExposureReporting
    let translationModels: TranslationModels?
    let atRiskSegmentDebugSupport: AtRiskSegmentDebugSupport?
    let themeManager: ThemeManaging
    let keyValueStore: ThrowingKeyValueStoring
    let promoCoordinationService:
        (any RecentModalPromptStatusProviding
            & PromoCoordinationDiagnosticsProviding
            & PromoCoordinationCooldownResetting
            & AppRatingPromptGating)?
    let systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging
    let onboardingResumeStepStore: any KeyedStoring<OnboardingStoringKeys>
    var adBlockingAvailability: AdBlockingAvailabilityProviding { tabManager.adBlockingAvailability }

    private var duckPlayerEntryPointVisible = false
    let subscriptionManager = AppDependencyProvider.shared.subscriptionManager

    // Ensure the VPN entry-point impression pixels fire at most once per app launch.
    private var didFireVPNToolbarImpressionPixel = false
    private var didFireVPNAddressBarImpressionPixel = false
    
    private let daxEasterEggPresenter: DaxEasterEggPresenting
    private let daxEasterEggLogoStore: DaxEasterEggLogoStoring
    let aiChatSharedContentStores: AIChatSharedContentStoresProviding

    private let internalUserCommands: URLBasedDebugCommands = InternalUserCommands()
    private let launchSourceManager: LaunchSourceManaging
    
    let winBackOfferVisibilityManager: WinBackOfferVisibilityManaging
    let mobileCustomization: MobileCustomization
    let productSurfaceTelemetry: ProductSurfaceTelemetry

    private let devicePlatform: DevicePlatformProviding.Type
    let aiChatContextualModeFeature: AIChatContextualModeFeatureProviding
    lazy var aiChatContextualFloatingInputFeature: AIChatContextualFloatingInputFeatureProviding = AIChatContextualFloatingInputFeature()
    let duckAIAddressBarPixelHandler: AIChatContextualModePixelFiring = AIChatContextualModePixelHandler()
    lazy var unifiedToggleInputFeature: UnifiedToggleInputFeatureProviding = UnifiedToggleInputFeature()
    private let isFloatingUIFeatureEnabledForCurrentLaunch: Bool
    lazy var floatingUIManager: FloatingUIManaging = FloatingUIManager(
        isFloatingUIFeatureEnabled: isFloatingUIFeatureEnabledForCurrentLaunch,
        unifiedToggleInputFeature: unifiedToggleInputFeature
    )
    lazy var minimalChromeSettings: MinimalChromeSettingsProviding = MinimalChromeSettings()
    var unifiedToggleInputCoordinator: UnifiedToggleInputCoordinator? {
        didSet { remoteMessageImpressionReporter.observeInputVisibility(unifiedToggleInputCoordinator) }
    }
    var isParkingUnifiedToggleInput = false
    var browserTabMentionSuggestionsController: BrowserTabMentionSuggestionsController?
    var newChatHintsPresenter: NewChatHintsPresenter?
    var unifiedInputStateStore: UnifiedInputStateStore?
    var isPaidAIChatEnabledForSwipe = false
    var unifiedToggleInputCancellables = Set<AnyCancellable>()
    lazy var keyboardSwapMotionHold = KeyboardSwapMotionHold(layer: view.layer)
    var unifiedToggleInputFloatingReturnKeyKeyboardBottomConstraint: NSLayoutConstraint?
    var unifiedToggleInputFloatingReturnKeyInputTopConstraint: NSLayoutConstraint?
    var duckAIKeyboardEdgeSweepView: DuckAIKeyboardEdgeSweepView?
    var aiChatTabChatHeaderView: AIChatTabChatHeaderView?
    var focusedInputTopBar: FocusedInputTopBarView?
    /// Minimal header shown in place of `aiChatTabChatHeaderView` while editing a message.
    var aiChatEditHeaderView: AIChatEditHeaderView?
    /// The web view whitened for the current edit, so it can be restored even if the tab changes.
    weak var whitenedTranscriptWebView: WKWebView?
    /// The whitened web view's container background, captured so it can be restored after the edit.
    var whitenedContainerOriginalBackground: UIColor?

    /// Tracks live Duck.ai voice sessions per tab. Created in `setUpDuckAIVoiceSessionTracker()`.
    var duckAIVoiceSessionTracker: DuckAIVoiceSessionTracker?

    private var iPadAIChatQuery = ""
    /// Owns the iPad popover's suggestion decision + Duck.ai surface lifecycle (built in `loadSuggestionTray`).
    private var popoverSuggestionsCoordinator: PopoverSuggestionsCoordinator?
    private var homePageMessagesCancellable: AnyCancellable?

    private lazy var remoteMessageImpressionReporter = RemoteMessageImpressionReporter(
        contentDidChangePublisher: homePageConfiguration.contentDidChangePublisher,
        hasCurrentMessage: { [weak self] in self?.homePageConfiguration.currentRemoteMessageID != nil },
        snapshot: { [weak self] in self?.remoteMessageVisibilitySnapshot() },
        reportVisibleMessage: { [weak self] messageID in
            self?.homePageConfiguration.reportVisibleRemoteMessage(expectedMessageID: messageID) ?? false
        },
        messageDidStopBeingVisible: { [weak self] messageID in
            self?.homePageConfiguration.remoteMessageDidStopBeingVisible(messageID: messageID)
        }
    )

    private(set) var webExtensionEventsCoordinator: WebExtensionEventsCoordinator?
    func setWebExtensionEventsCoordinator(_ coordinator: WebExtensionEventsCoordinator?) {
        self.webExtensionEventsCoordinator = coordinator
    }

    private(set) var webExtensionManager: WebExtensionManaging?
    func setWebExtensionManager(_ manager: WebExtensionManaging?) {
        self.webExtensionManager = manager
    }

    private var webExtensionLifecycleCoordinatorStorage: Any?
    @available(iOS 18.4, *)
    var webExtensionLifecycleCoordinator: WebExtensionLifecycleCoordinator? {
        get { webExtensionLifecycleCoordinatorStorage as? WebExtensionLifecycleCoordinator }
        set { webExtensionLifecycleCoordinatorStorage = newValue }
    }
    @available(iOS 18.4, *)
    func setWebExtensionLifecycleCoordinator(_ coordinator: WebExtensionLifecycleCoordinator?) {
        webExtensionLifecycleCoordinator = coordinator
    }

    private(set) var darkReaderFeatureSettings: DarkReaderFeatureSettings

    let onboardingManager: OnboardingManaging
    
    /// Whether the ad-blocking rollout's Duck Player default (disable) should be applied at onboarding
    /// completion. It runs only when the rollout is active *and* the user didn't set Duck Player
    /// themselves during onboarding — the download-reason Block Ads flow includes a Duck
    /// Player step, and overriding it here would silently discard the user's choice.
    private var shouldApplyAdBlockingRolloutDuckPlayerDefault: Bool {
        adBlockingAvailability.areAdBlockingDefaultsActive
            && onboardingManager.currentDownloadReason != .blockAds
    }

    init(
        privacyConfigurationManager: PrivacyConfigurationManaging,
        bookmarksDatabase: CoreDataDatabase,
        historyManager: HistoryManaging,
        homePageConfiguration: HomePageConfiguration,
        syncService: DDGSyncing,
        syncDataProviders: SyncDataProviders,
        userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
        contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>,
        duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
        duckAiFireModeStorageHandler: DuckAiNativeStorageHandling? = nil,
        appSettings: AppSettings,
        previewsSource: TabPreviewsSource,
        tabManager: TabManager,
        downloadManager: DownloadManager,
        downloadMetadataStore: DownloadMetadataStore? = nil,
        syncPausedStateManager: any SyncPausedStateManaging,
        subscriptionDataReporter: SubscriptionDataReporting,
        contextualOnboardingLogic: ContextualOnboardingLogic,
        contextualOnboardingPixelReporter: OnboardingPixelReporting,
        tutorialSettings: TutorialSettings = DefaultTutorialSettings(),
        statisticsStore: StatisticsStore = StatisticsUserDefaults(),
        subscriptionFeatureAvailability: SubscriptionFeatureAvailability,
        voiceSearchHelper: VoiceSearchHelperProtocol,
        featureFlagger: FeatureFlagger,
        isFloatingUIFeatureEnabledForCurrentLaunch: Bool? = nil,
        idleReturnEligibilityManager: IdleReturnEligibilityManaging,
        afterInactivityOptionAdapter: AfterInactivityOptionAdapter,
        lastTabShortcutAdapter: LastTabShortcutAdapter,
        lastActiveTabStore: LastActiveTabStoring = LastActiveTabStore(),
        syncAutoRestoreHandler: SyncAutoRestoreHandling,
        syncSetupAttemptTracker: SyncSetupAttemptTracker,
        contentScopeExperimentsManager: ContentScopeExperimentsManaging,
        fireproofing: Fireproofing,
        favicons: FaviconManaging,
        textZoomCoordinatorProvider: TextZoomCoordinatorProviding,
        websiteDataManager: WebsiteDataManaging,
        maliciousSiteProtectionPreferencesManager: MaliciousSiteProtectionPreferencesManaging,
        aiChatSettings: AIChatSettingsProvider,
        aiChatSyncCleaner: AIChatSyncCleaning? = nil,
        aiChatAddressBarExperience: AIChatAddressBarExperienceProviding,
        experimentalAIChatManager: ExperimentalAIChatManager = ExperimentalAIChatManager(),
        featureDiscovery: FeatureDiscovery = DefaultFeatureDiscovery(wasUsedBeforeStorage: UserDefaults.standard),
        themeManager: ThemeManaging,
        keyValueStore: ThrowingKeyValueStoring,
        customConfigurationURLProvider: CustomConfigurationURLProviding,
        systemSettingsPiPTutorialManager: SystemSettingsPiPTutorialManaging,
        daxDialogsManager: DaxDialogsManaging,
        onboardingSearchExperienceSettingsResolver: OnboardingSearchExperienceSettingsResolver? = nil,
        daxEasterEggPresenter: DaxEasterEggPresenting? = nil,
        daxEasterEggLogoStore: DaxEasterEggLogoStoring = DaxEasterEggLogoStore(),
        aiChatSharedContentStores: AIChatSharedContentStoresProviding = AIChatSharedContentStores(),
        dbpIOSPublicInterface: DBPIOSInterface.PublicInterface?,
        freemiumPIREligibilityChecker: FreemiumPIREligibilityChecking,
        freemiumPIRDebugSettings: FreemiumPIRDebugSettings,
        freemiumDBPUserStateManager: FreemiumDBPUserStateManaging,
        profileStateManager: DBPProfileStateManaging,
        launchSourceManager: LaunchSourceManaging,
        winBackOfferVisibilityManager: WinBackOfferVisibilityManaging,
        mobileCustomization: MobileCustomization,
        remoteMessagingActionHandler: RemoteMessagingActionHandling,
        remoteMessagingImageLoader: RemoteMessagingImageLoading,
        remoteMessagingPixelReporter: RemoteMessagingPixelReporting?,
        productSurfaceTelemetry: ProductSurfaceTelemetry,
        fireExecutor: FireExecuting,
        remoteMessagingDebugHandler: RemoteMessagingDebugHandling,
        privacyStats: PrivacyStatsProviding,
        daxGreetingActivity: DaxGreetingActivityStore? = nil,
        devicePlatform: DevicePlatformProviding.Type = DevicePlatform.self,
        aiChatContextualModeFeature: AIChatContextualModeFeatureProviding = AIChatContextualModeFeature(),
        whatsNewRepository: WhatsNewMessageRepository,
        darkReaderFeatureSettings: DarkReaderFeatureSettings,
        toggleModeStorage: ToggleModeStoring = ToggleModeStorage(),
        onboardingResumeStepStore: (any KeyedStoring<OnboardingStoringKeys>)? = nil,
        onboardingManager: OnboardingManaging,
        promoCoordinationService: (any RecentModalPromptStatusProviding
            & PromoCoordinationDiagnosticsProviding
            & PromoCoordinationCooldownResetting
            & AppRatingPromptGating)? = nil,
        usageContextProvider: UsageContextProviding,
        pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
        promptExposureReporter: PromptExposureReporting,
        wideEvent: WideEventManaging,
        subscriptionExpirationReminderScheduler: SubscriptionExpirationReminderScheduling,
        translationModels: TranslationModels? = nil,
        atRiskSegmentDebugSupport: AtRiskSegmentDebugSupport? = nil
    ) {
        self.pixelFiring = pixelFiring
        self.wideEvent = wideEvent
        self.subscriptionExpirationReminderScheduler = subscriptionExpirationReminderScheduler
        self.translationModels = translationModels
        self.atRiskSegmentDebugSupport = atRiskSegmentDebugSupport
        self.usageContextProvider = usageContextProvider
        self.remoteMessagingActionHandler = remoteMessagingActionHandler
        self.remoteMessagingImageLoader = remoteMessagingImageLoader
        self.remoteMessagingPixelReporter = remoteMessagingPixelReporter
        self.privacyConfigurationManager = privacyConfigurationManager
        self.bookmarksDatabase = bookmarksDatabase
        self.historyManager = historyManager
        self.homePageConfiguration = homePageConfiguration
        self.syncService = syncService
        self.aiChatSyncCleaner = aiChatSyncCleaner
        self.syncDataProviders = syncDataProviders
        self.userScriptsDependencies = userScriptsDependencies
        self.contentBlockingAssetsPublisher = contentBlockingAssetsPublisher
        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        self.duckAiFireModeStorageHandler = duckAiFireModeStorageHandler
        self.favoritesViewModel = FavoritesListViewModel(bookmarksDatabase: bookmarksDatabase, favoritesDisplayMode: appSettings.favoritesDisplayMode)
        self.bookmarksCachingSearch = BookmarksCachingSearch(bookmarksStore: CoreDataBookmarksSearchStore(bookmarksStore: bookmarksDatabase))
        self.appSettings = appSettings
        self.aiChatSettings = aiChatSettings
        self.aiChatAddressBarExperience = aiChatAddressBarExperience
        self.experimentalAIChatManager = experimentalAIChatManager
        self.previewsSource = previewsSource
        self.tabManager = tabManager
        self.downloadManager = downloadManager
        self.downloadMetadataStore = downloadMetadataStore
        self.featureDiscovery = featureDiscovery
        self.themeManager = themeManager
        self.syncPausedStateManager = syncPausedStateManager
        self.subscriptionDataReporter = subscriptionDataReporter
        self.tutorialSettings = tutorialSettings
        self.contextualOnboardingLogic = contextualOnboardingLogic
        self.contextualOnboardingPixelReporter = contextualOnboardingPixelReporter
        self.statisticsStore = statisticsStore
        self.subscriptionFeatureAvailability = subscriptionFeatureAvailability
        self.voiceSearchHelper = voiceSearchHelper
        self.featureFlagger = featureFlagger
        self.isFloatingUIFeatureEnabledForCurrentLaunch = isFloatingUIFeatureEnabledForCurrentLaunch
            ?? featureFlagger.isFloatingUIFeatureEnabled()
        self.idleReturnEligibilityManager = idleReturnEligibilityManager
        self.afterInactivityOptionAdapter = afterInactivityOptionAdapter
        self.lastTabShortcutAdapter = lastTabShortcutAdapter
        self.lastActiveTabStore = lastActiveTabStore
        self.ntpAfterIdleInstrumentation = DefaultNTPAfterIdleInstrumentation(eligibilityManager: idleReturnEligibilityManager)
        self.idleReturnTabCountInstrumentation = DefaultIdleReturnTabCountInstrumentation(eligibilityManager: idleReturnEligibilityManager)
        self.postIdleSessionInstrumentation = DefaultPostIdleSessionInstrumentation(wideEvent: AppDependencyProvider.shared.wideEvent,
                                                                                    usageContextProvider: usageContextProvider)
        self.newTabPageSessionInstrumentation = DefaultNewTabPageSessionInstrumentation(
            wideEvent: AppDependencyProvider.shared.wideEvent,
            isEnabled: { featureFlagger.isFeatureOn(.newTabPageSessionInstrumentation) },
            sampleRate: {
                NewTabPageSessionSampleRate.resolve(
                    from: privacyConfigurationManager.privacyConfig.settings(for: iOSBrowserConfigSubfeature.newTabPageSessionInstrumentation)
                )
            }
        )
        self.duckAIWideEventInstrumentation = DefaultDuckAIWideEventInstrumentation(
            wideEvent: AppDependencyProvider.shared.wideEvent,
            completeOrphanedFlowsOnInit: true,
            usageContextProvider: usageContextProvider
        )
        self.duckAISessionInstrumentation = DefaultDuckAISessionInstrumentation(
            wideEvent: AppDependencyProvider.shared.wideEvent,
            isEnabled: { featureFlagger.isFeatureOn(.duckAISessionWideEvent) },
            completeOrphanedFlowsOnInit: true
        )
        self.duckAIEntryInstrumentation = DefaultDuckAIEntryInstrumentation(
            wideEvent: AppDependencyProvider.shared.wideEvent,
            completeOrphanedFlowsOnInit: true
        )
        self.syncAutoRestoreHandler = syncAutoRestoreHandler
        self.syncSetupAttemptTracker = syncSetupAttemptTracker
        self.fireproofing = fireproofing
        self.favicons = favicons
        self.textZoomCoordinatorProvider = textZoomCoordinatorProvider
        self.websiteDataManager = websiteDataManager
        self.maliciousSiteProtectionPreferencesManager = maliciousSiteProtectionPreferencesManager
        self.contentScopeExperimentsManager = contentScopeExperimentsManager
        self.keyValueStore = keyValueStore
        self.promoCoordinationService = promoCoordinationService
        self.promptExposureReporter = promptExposureReporter
        self.onboardingResumeStepStore = if let onboardingResumeStepStore { onboardingResumeStepStore } else { UserDefaults.app.keyedStoring() }
        self.customConfigurationURLProvider = customConfigurationURLProvider
        self.systemSettingsPiPTutorialManager = systemSettingsPiPTutorialManager
        self.daxDialogsManager = daxDialogsManager
        self.onboardingSearchExperienceSettingsResolver = onboardingSearchExperienceSettingsResolver ?? OnboardingSearchExperienceSettingsResolver(
            onboardingProvider: OnboardingSearchExperience(),
            daxDialogsStatusProvider: daxDialogsManager
        )
        self.daxEasterEggLogoStore = daxEasterEggLogoStore
        self.aiChatSharedContentStores = aiChatSharedContentStores
        self.daxEasterEggPresenter = daxEasterEggPresenter ?? DaxEasterEggPresenter(logoStore: daxEasterEggLogoStore, featureFlagger: featureFlagger)
        self.dbpIOSPublicInterface = dbpIOSPublicInterface
        self.freemiumPIREligibilityChecker = freemiumPIREligibilityChecker
        self.freemiumPIRDebugSettings = freemiumPIRDebugSettings
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.profileStateManager = profileStateManager
        self.launchSourceManager = launchSourceManager
        self.winBackOfferVisibilityManager = winBackOfferVisibilityManager
        self.mobileCustomization = mobileCustomization
        self.remoteMessagingDebugHandler = remoteMessagingDebugHandler
        self.productSurfaceTelemetry = productSurfaceTelemetry
        self.privacyStats = privacyStats
        self.daxGreetingActivity = daxGreetingActivity
        self.fireExecutor = fireExecutor
        self.devicePlatform = devicePlatform
        self.aiChatContextualModeFeature = aiChatContextualModeFeature
        self.whatsNewRepository = whatsNewRepository
        self.darkReaderFeatureSettings = darkReaderFeatureSettings
        self.toggleModeStorage = toggleModeStorage
        self.fireModeCapability = FireModeCapability.create()
        self.onboardingManager = onboardingManager

        super.init(nibName: nil, bundle: nil)
        
        tabManager.delegate = self
        tabManager.aiChatContentDelegate = self
        tabManager.fireModeDelegate = self
        self.fireExecutor.delegate = self
        bindSyncService()
    }

    deinit {
        if currentTab?.customFindInPage?.isDelegateSessionExperiment == true {
            currentTab?.endCustomFindInPage()
        }
        chromeMorphAnimator.cancel()
        findInPageDismissalTimer?.invalidate()
        findResultVisibilityWorkItem?.cancel()
        findInPagePanGestureRecognizer?.removeTarget(self, action: #selector(findInPageWebViewDidPan))
    }

    func loadFindInPage() {

        let view = FindInPageView.loadFromXib()
        let usesFloatingUI: Bool
        if #available(iOS 26.0, *) {
            usesFloatingUI = isFloatingUIEnabled || UIDevice.current.userInterfaceIdiom == .pad
            if usesFloatingUI {
                view.applyFloatingUI()
            }
        } else {
            usesFloatingUI = false
        }
        self.view.addSubview(view)

        let container = view.container!

        // Avoids coercion swiftlint warnings
        let superview = self.view!

        var findInPageConstraints = [

            container.bottomAnchor.constraint(equalTo: superview.keyboardLayoutGuide.topAnchor,
                                              constant: usesFloatingUI ? -12 : 0),
            view.bottomAnchor.constraint(equalTo: superview.bottomAnchor),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            view.trailingAnchor.constraint(equalTo: superview.trailingAnchor),
            view.leadingAnchor.constraint(equalTo: superview.leadingAnchor),

        ]
        if usesFloatingUI {
            findInPageConstraints.append(view.topAnchor.constraint(equalTo: superview.topAnchor))
        }
        NSLayoutConstraint.activate(findInPageConstraints)

        findInPageView = view

        findInPageView?.delegate = self

        updateFindInPage()
    }
    
    var swipeTabsCoordinator: SwipeTabsCoordinator?
    /// Released once the new page settles, so it is set only while a transition runs.
    lazy var newTabTransitions = NewTabTransitionCoordinator(host: self)
    lazy var duckAIInputFocus = DuckAIInputFocus(
        // Part of the new tab transition's keyboard choreography, so without it the input is left as before.
        isFocused: { [weak self] in
            guard let self, isNewTabTransitionEnabled else { return false }
            return currentTab?.isAITab == true && unifiedToggleInputCoordinator?.isAITabExpanded == true && isInputFocused
        },
        resign: { [weak self] in self?.setDuckAIInputAside() },
        refocus: { [weak self] in self?.unifiedToggleInputCoordinator?.restoreSetAside() }
    )

    /// Without its keyboard the Duck.ai input belongs in its compact bar; resigning alone would leave it full size.
    private func setDuckAIInputAside() {
        unifiedToggleInputCoordinator?.setAside()
    }

    /// Overlay used to render tab-swipe transitions. Hosts per-tab full-screen snapshots so
    /// the swipe moves chrome+content as a single visual unit instead of as N separately
    /// translated layers. Hidden when not swiping; populated and made visible by
    /// `SwipeTabsCoordinator` at swipe start.
    private var tabSwipeOverlayView: TabSwipeOverlayView?

    private var expandedOmniBarDismissTapGesture: UITapGestureRecognizer?

    lazy var newTabDaxDialogFactory: NewTabDaxDialogFactory = {
        NewTabDaxDialogFactory(
            delegate: self,
            daxDialogsFlowCoordinator: daxDialogsManager,
            onboardingPixelReporter: contextualOnboardingPixelReporter
        )
    }()

    lazy var newTabPageDependencies: SuggestionTrayViewController.NewTabPageDependencies = {
        SuggestionTrayViewController.NewTabPageDependencies(
            favoritesModel: favoritesViewModel,
            homePageMessagesConfiguration: homePageConfiguration,
            subscriptionDataReporting: subscriptionDataReporter,
            newTabDialogFactory: newTabDaxDialogFactory,
            newTabDaxDialogManager: daxDialogsManager,
            onboardingFlowProvider: onboardingManager,
            faviconLoader: faviconLoader,
            faviconsCache: favicons,
            remoteMessagingActionHandler: remoteMessagingActionHandler,
            remoteMessagingImageLoader: remoteMessagingImageLoader,
            remoteMessagingPixelReporter: remoteMessagingPixelReporter,
            appSettings: appSettings,
            subscriptionManager: subscriptionManager,
            internalUserCommands: internalUserCommands,
            floatingUIManager: floatingUIManager)
    }()

    lazy var suggestionTrayDependencies: SuggestionTrayDependencies = {
        SuggestionTrayDependencies(
            favoritesViewModel: favoritesViewModel,
            bookmarksDatabase: bookmarksDatabase,
            historyManager: historyManager,
            tabsModelProvider: { self.tabManager.currentTabsModel },
            featureFlagger: featureFlagger,
            appSettings: appSettings,
            aiChatSettings: aiChatSettings,
            featureDiscovery: featureDiscovery,
            newTabPageDependencies: newTabPageDependencies,
            productSurfaceTelemetry: productSurfaceTelemetry)
    }()

    /// Creates the voice-session tracker on launch so it catches sessions before the switcher opens.
    /// Always created — the rich-card flag gates rendering (in the resolver), not tracking.
    private func setUpDuckAIVoiceSessionTracker() {
        duckAIVoiceSessionTracker = DuckAIVoiceSessionTracker(tabForWebView: { [weak self] webView in
            self?.tabManager.controller(forWebView: webView)?.tabModel
        })
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        viewCoordinator = MainViewFactory.createViewHierarchy(self,
                                                              aiChatSettings: aiChatSettings,
                                                              aiChatSyncCleaner: aiChatSyncCleaner,
                                                              aiChatAddressBarExperience: aiChatAddressBarExperience,
                                                              voiceSearchHelper: voiceSearchHelper,
                                                              featureFlagger: featureFlagger,
                                                              floatingUIManager: floatingUIManager,
                                                              suggestionTrayDependencies: suggestionTrayDependencies,
                                                              appSettings: appSettings,
                                                              mobileCustomization: mobileCustomization,
                                                              duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                                                              duckAiFireModeStorageHandler: duckAiFireModeStorageHandler)

        viewCoordinator.navigationBarContainer.allowsOverflowHitTesting = true
        viewCoordinator.navigationBarCollectionView.allowsOverflowHitTesting = true

        viewCoordinator.moveAddressBarToPosition(appSettings.currentAddressBarPosition)
        floatingDomainCapsuleController.install(in: view, addressBarPosition: appSettings.currentAddressBarPosition)

        setUpToolbarButtonsActions()
        installSwipeTabs()
            
        loadSuggestionTray()
        loadTabsBarIfNeeded()
        attachOmniBar()

        view.addInteraction(UIDropInteraction(delegate: self))
        
        chromeManager = BrowserChromeManager()
        chromeManager.delegate = self
        featureFlagger.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                if self.featureFlagger.isFeatureOn(.hideToolbarsMenuItem) {
                    self.updateToolbarMenuTip()
                } else {
                    self.toolbarRevealTipPresenter.dismiss()
                    if let tab = self.currentTab, tab.showsHideToolbarMenuDot {
                        tab.clearToolbarMenuTip()
                    }
                    if self.isToolbarHiddenByUser {
                        self.chromeManager.reset(animated: false)
                    }
                }
            }
            .store(in: &settingsCancellables)
        chromeManager.onUserScrolled = { [weak self] in
            self?.postIdleSessionInstrumentation.pageEngaged()
        }
        chromeManager.onScrollStateChanged = { [weak self] in
            self?.currentTab?.applyDeferredFloatingUIInsetsIfNeeded()
        }
        chromeManager.makeToolbarRevealScrollAttempt = { [weak self] in
            self?.makeToolbarRevealScrollAttempt()
        }
        initTabButton()
        initBookmarksButton()
        setUpDuckAIVoiceSessionTracker()
        configureStartupPresentation()
        previewsSource.prepare()
        addLaunchTabNotificationObserver()
        subscribeToEmailProtectionStatusNotifications()
        subscribeToURLInterceptorNotifications()
        subscribeToSettingsDeeplinkNotifications()
        subscribeToNetworkProtectionEvents()
        subscribeToUnifiedFeedbackNotifications()
        subscribeToAIChatSettingsEvents()
        subscribeToAIChatResponseEvents()
        subscribeToDeletedAIChats()
        subscribeToDuckAIChatCount()
        subscribeToRefreshButtonSettingsEvents()
        subscribeToHomeButtonSettingsEvents()
        subscribeToCustomizationSettingsEvents()
        subscribeToDaxEasterEggLogoChanges()

        checkSubscriptionEntitlements()

        registerForKeyboardNotifications()
        registerForPageRefreshPatterns()
        registerForSyncFeatureFlagsUpdates()
        registerForAppBackgroundNotification()
        registerForAppLockUnlockNotifications()
        registerForNewTabPageSessionForegroundNotification()
        registerForDownloadMenuAlertNotifications()

        decorate()
        refreshMenuAlertState(animated: false)

        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)

        _ = AppWidthObserver.shared.willResize(toWidth: view.frame.width)
        applyWidth()
        registerForVerticalBarChanges()

        registerForApplicationEvents()
        registerForCookiesManagedNotification()
        registerForSettingsChangeNotifications()

        tabManager.cleanupTabsFaviconCache()

        // Needs to be called here to established correct view hierarchy
        refreshViewsBasedOnAddressBarPosition(appSettings.currentAddressBarPosition)
        applyCustomizationState()

        mobileCustomization.delegate = self

        installContextualSheetDismissGesture()
        remoteMessageImpressionReporter.observeVisibilityChanges()
    }

    /// Keeps the chat count current so the Fire sheet can say chats are kept without waiting on storage.
    private func subscribeToDuckAIChatCount() {
        guard featureFlagger.isFeatureOn(.aiChatNativeStorage),
              let observer = duckAiNativeStorageHandler as? DuckAiNativeChatsObserving else { return }
        // Subscribed off the main thread: creating the publisher waits for the chats database to open.
        duckAIChatCountCancellable = Deferred { observer.chatCountPublisher() }
            .subscribe(on: DispatchQueue.global(qos: .utility))
            .replaceError(with: 0)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] count in
                self?.duckAIChatCount = count
                self?.refreshEscapeHatchChatPreview()
            }
    }

    /// Deleting a chat changes the count, and the Return to card would otherwise keep offering the deleted chat.
    private func refreshEscapeHatchChatPreview() {
        guard let currentNTPEscapeHatch else { return }
        escapeHatchModelBuilder.refreshDuckAIGridItem(of: currentNTPEscapeHatch)
    }

    /// `false` when Duck.ai is turned off in Settings, since its chats aren't offered then.
    var hasDuckAIChats: Bool {
        aiChatSettings.isAIChatEnabled && duckAIChatCount > 0
    }

    private func configureStartupPresentation() {
        let onboardingStatus = LaunchOptionsHandler().onboardingStatus
        let startupOnboardingDecision = StartupOnboardingDecision(
            onboardingStatus: onboardingStatus,
            tutorialSettings: tutorialSettings,
            resumeStepStore: onboardingResumeStepStore
        )

        // Automation bypass: a UI-test override can mark onboarding already-completed without ever
        // calling onboardingCompleted(controller:), so apply the rollout Duck Player defaults here too.
        if case .overridden(.uiTests(completed: true)) = onboardingStatus, ProcessInfo.isRunningUITests {
            appSettings.applyAdBlockingRolloutDuckPlayerDefaultsIfNeeded(rolloutActive: shouldApplyAdBlockingRolloutDuckPlayerDefault)
        }

        isStartupOnboardingPending = startupOnboardingDecision.shouldShowOnboarding

        if isStartupOnboardingPending {
            startupOnboardingCover.attach()
            menuRebuildRequests.send()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateVerticalBarConfiguration()
        if !hasRequestedMenuRebuildOnFirstAppearance {
            hasRequestedMenuRebuildOnFirstAppearance = true
            menuRebuildRequests.send()
        }
        recordPendingNewTabPagePresentationIfVisible()
        remoteMessageImpressionReporter.browserDidAppear()

        loadFindInPage()

        productSurfaceTelemetry.dailyActiveUser()
        productSurfaceTelemetry.iPadUsed(isPad: isPad)

        // Always hide this, we use StyledTopBottomBorderView where needed instead
        viewCoordinator.hideToolbarSeparator()

        // Needs to be called here because sometimes the frames are not the expected size during didLoad
        refreshViewsBasedOnAddressBarPosition(appSettings.currentAddressBarPosition)
        refreshSettledFloatingGlassAppearance()

        restorePendingDuckAIAnswerStepIfNeeded()
        tabsBarController?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)

        _ = AppWidthObserver.shared.willResize(toWidth: view.frame.width)
        applyWidth()

        if daxDialogsManager.shouldShowFireButtonPulse {
            showFireButtonPulse()
        }

        presentSyncRecoveryPromptIfNeeded()
        updateToolbarMenuTip()

        // Should be safe to call anyway but only really need for this specific scenario
        if #available(iOS 26, *), isPad {
            view.setNeedsUpdateConstraints()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        remoteMessageImpressionReporter.browserWillDisappear()
    }

    override func performSegue(withIdentifier identifier: String, sender: Any?) {
        assertionFailure()
        super.performSegue(withIdentifier: identifier, sender: sender)
    }

    private func fireExperimentalAddressBarPixel() {
        let isEnabledParam = "is_enabled"
        let isEnableValue = "\(aiChatSettings.isAIChatSearchInputUserSettingsEnabled)"

        PixelKit.fire(Pixel.Event.aiChatExperimentalAddressBarIsEnabledDaily,
                      frequency: .legacyDailyNoSuffix,
                      options: .parameters([isEnabledParam: isEnableValue]))

    }

    private func fireIPadToggleStateOnAppOpenPixel() {
        guard aiChatAddressBarExperience.isIPadAIToggleExperienceEnabled else { return }

        let pixel: Pixel.Event = aiChatAddressBarExperience.shouldShowModeToggle ? .aiChatIPadToggleEnabledOnAppOpen : .aiChatIPadToggleDisabledOnAppOpen
        PixelKit.fire(pixel, frequency: .dailyAndCount)
    }

    private func fireContextualAutoAttachPixel() {
        let isEnabled = "\(aiChatSettings.isAutomaticContextAttachmentEnabled)"
        PixelKit.fire(Pixel.Event.aiChatContextualAutoAttachDAU,
                      frequency: .legacyDailyNoSuffix,
                      options: .parameters(["is_enabled": isEnabled]))
    }

    private func fireAIChatIsEnabledPixel() {
        let isEnabled = "\(aiChatSettings.isAIChatEnabled)"
        PixelKit.fire(Pixel.Event.aiChatIsEnabledDaily,
                      frequency: .legacyDailyNoSuffix,
                      options: .parameters(["is_enabled": isEnabled]))
    }
    
    private func fireKeyboardSettingsPixels() {
        let keyboardSettings = KeyboardSettings()
        let isEnabledParam = "is_enabled"
        
        let onNewTabValue = "\(keyboardSettings.onNewTab)"
        PixelKit.fire(Pixel.Event.keyboardSettingsOnNewTabEnabledDaily,
                      frequency: .legacyDailyNoSuffix,
                      options: .parameters([isEnabledParam: onNewTabValue]))
        
        let onAppLaunchValue = "\(keyboardSettings.onAppLaunch)"
        PixelKit.fire(Pixel.Event.keyboardSettingsOnAppLaunchEnabledDaily,
                      frequency: .legacyDailyNoSuffix,
                      options: .parameters([isEnabledParam: onAppLaunchValue]))
    }

    private func installSwipeTabs() {
        guard swipeTabsCoordinator == nil else { return }

        let omnibarDependencies = OmnibarDependencies(voiceSearchHelper: voiceSearchHelper,
                                                      featureFlagger: featureFlagger,
                                                      aiChatSettings: aiChatSettings,
                                                      aiChatSyncCleaner: aiChatSyncCleaner,
                                                      aiChatAddressBarExperience: aiChatAddressBarExperience,
                                                      appSettings: appSettings,
                                                      daxEasterEggPresenter: daxEasterEggPresenter,
                                                      mobileCustomization: mobileCustomization,
                                                      duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                                                      duckAiFireModeStorageHandler: duckAiFireModeStorageHandler)

        swipeTabsCoordinator = SwipeTabsCoordinator(coordinator: viewCoordinator,
                                                    tabPreviewsSource: previewsSource,
                                                    appSettings: appSettings,
                                                    omnibarDependencies: omnibarDependencies,
                                                    floatingUIManager: floatingUIManager,
                                                    liveTabControllerProvider: { [weak self] tab in
                                                        self?.tabManager.controller(for: tab, createIfNeeded: true)
                                                    },
                                                    inputStateProvider: { [weak self] tab in
                                                        self?.unifiedInputStateStore?.state(for: tab.uid) ?? TabInputState()
                                                    },
                                                    placeholderStateProvider: { [weak self] tab in
                                                        self?.duckAIPlaceholderState(for: tab) ?? .newChat
                                                    },
                                                    isPaidAIChatEnabledProvider: { [weak self] in
                                                        self?.isPaidAIChatEnabledForSwipe ?? false
                                                    },
                                                    allowsSubscriptionUpsellProvider: { [weak self] in
                                                        self?.unifiedToggleInputCoordinator?.modelStore.shouldShowHeaderUpsell ?? true
                                                    },
                                                    hasInlineSearchInput: { [weak self] tab in
                                                        guard let self, tab?.isAITab != true, tab?.link == nil,
                                                              !(tab?.fireTab ?? self.isCurrentTabFireTab()) else { return false }
                                                        if let tab, tab === self.tabManager.currentTabsModel.currentTab,
                                                           let page = self.newTabPageViewController, page.parent === self,
                                                           page.hasInlineSearchInput, page.isPresentingOnboardingDialog {
                                                            return false
                                                        }
                                                        return NewTabPageRedesignFeature(featureFlagger: self.featureFlagger, keyValueStore: self.keyValueStore).isAvailable
                                                    },
                                                    usesMinimalChromeForWebPages: { [weak self] in
                                                        self?.usesMinimalChromeForWebPages() ?? false
                                                    }) { [weak self] tab in

            guard let self else { return }
            // Swiping restores a page's previous focus; it does not start a new keyboard landing.
            // Consumed here, before the attach below clears it, so it can't outlive this arrival.
            let shouldRestoreFocus = NewTabPageKeyboardPolicy().shouldRestoreInputFocusOnTabSwipe(on: tab)
            tab.wasInputFocusedBeforeTabSwitch = false
            // A cancelled swipe selects the current tab again; only a real switch ends the visit.
            if tab !== tabManager.currentTabsModel.currentTab {
                pixelFiring?.fire(Pixel.Event.swipeTabsUsedDaily, frequency: .legacyDailyNoSuffix)
                newTabPageSessionInstrumentation.visitEnded(terminalAction: .swipeToOtherTab)
                postIdleSessionInstrumentation.sessionEnded(reason: .tabSwiped)
                currentTabWillLeaveScreen(.tabSwitched)
                if tab.isAITab {
                    // Before selecting, so the entry attaches to this tab when it is shown.
                    fireAIChatEntryPointPixel(source: .tabSwipe, opensNewTab: false, hasPrompt: false)
                }
                selectTabBySwipe(tab)
            } else {
                crossfadeDuckAIPlaceholder(toMatch: tab)
            }
            if shouldRestoreFocus {
                showKeyboardIfAllowed(restoringInputFocus: true) { _ in }
            }

        } newTab: { [weak self] in
            PixelKit.fire(Pixel.Event.swipeToOpenNewTab)
            self?.postIdleSessionInstrumentation.sessionEnded(reason: .tabSwiped)
            self?.currentTabWillLeaveScreen(.newTabOpened)
            self?.newTab(entrance: .followsSwipe)
        } onSwipeStarted: { [weak self] in
            self?.rememberNewTabPageInputFocusForTabSwitch()
            self?.performCancel(animated: false)
            self?.hideKeyboard(animated: false)
            self?.collapseDuckAIInputForTabSwipe()
            self?.updatePreviewForCurrentTab()
        }

        swipeTabsCoordinator?.auxiliarySwipeViews = [
            viewCoordinator.unifiedToggleInputContainer,
            viewCoordinator.aiChatTabChatHeaderContainer,
        ]
        swipeTabsCoordinator?.liveSwipeChromeViews = [
            viewCoordinator.unifiedToggleInputContainer,
            viewCoordinator.aiChatTabChatHeaderContainer,
            viewCoordinator.unifiedInputContentContainer,
            viewCoordinator.navigationBarCollectionView,
            viewCoordinator.toolbar,
        ]
        installTabSwipeOverlay()
    }

    private func installTabSwipeOverlay() {
        guard unifiedToggleInputFeature.isAvailable else { return }

        let overlay = TabSwipeOverlayView(frame: view.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.alpha = 0
        view.addSubview(overlay)
        tabSwipeOverlayView = overlay
        swipeTabsCoordinator?.swipeOverlayView = overlay
    }

    /// `reportingSnapshotTimeout`: see `TabViewController.preparePreview`.
    func updatePreviewForCurrentTab(reportingSnapshotTimeout: Bool = false, completion: (() -> Void)? = nil) {
        assert(Thread.isMainThread)
        // Returning by swipe also needs chrome and screen geometry when the NTP was left
        // through the tab switcher, which otherwise only saves a content-sized thumbnail.
        if newTabPageViewController?.hasInlineSearchInput == true {
            swipeTabsCoordinator?.updateFullScreenSnapshotForCurrentTab()
        }

        if !viewCoordinator.logoContainer.isHidden,
           self.tabManager.current()?.link == nil,
           let tab = self.tabManager.currentTabsModel.currentTab {
            // Preview is optional; run completion even if the snapshot fails so the switcher opens on the first tap.
            if let image = viewCoordinator.logoContainer.createImageSnapshot(inBounds: viewCoordinator.contentContainer.frame) {
                previewsSource.update(preview: image, forTab: tab)
            }
            completion?()

        } else if let currentTab = self.tabManager.current(), currentTab.link != nil {
            // Web view
            // A snapshot that never answers (a frozen page) must not keep a closed tab alive.
            currentTab.preparePreview(reportTimeout: reportingSnapshotTimeout, completion: { [weak currentTab] image in
                if let image, let currentTab {
                    self.previewsSource.update(preview: image,
                                               forTab: currentTab.tabModel)
                }
                completion?()
            })
        } else if let tab = self.tabManager.currentTabsModel.currentTab {
            // Favorites, etc
            if let image = viewCoordinator.contentContainer.createImageSnapshot() {
                previewsSource.update(preview: image, forTab: tab)
            }
            completion?()
        } else {
            completion?()
        }
    }

    func loadSuggestionTray() {

        let controller = SuggestionTrayViewController(favoritesViewModel: self.favoritesViewModel,
                                     bookmarksDatabase: self.bookmarksDatabase,
                                     historyManager: self.historyManager,
                                     tabsModelProvider: { self.tabManager.currentTabsModel },
                                     featureFlagger: self.featureFlagger,
                                     appSettings: self.appSettings,
                                     aiChatSettings: self.aiChatSettings,
                                     featureDiscovery: self.featureDiscovery,
                                     newTabPageDependencies: self.newTabPageDependencies,
                                     productSurfaceTelemetry: self.productSurfaceTelemetry,
                                     hideBorder: false)

        controller.view.frame = viewCoordinator.suggestionTrayContainer.bounds
        controller.newTabPageControllerDelegate = self
        viewCoordinator.suggestionTrayContainer.addSubview(controller.view)

        controller.dismissHandler = dismissSuggestionTray
        controller.autocompleteDelegate = self
        suggestionTrayController = controller

        if isPad {
            popoverSuggestionsCoordinator = PopoverSuggestionsCoordinator(
                dependencies: .init(
                    historyManager: historyManager,
                    bookmarksDatabase: bookmarksDatabase,
                    featureFlagger: featureFlagger,
                    aiChatSettings: aiChatSettings,
                    appSettings: appSettings,
                    privacyConfigurationManager: privacyConfigurationManager,
                    aiChatSyncCleaner: aiChatSyncCleaner,
                    duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                    tabsModelProvider: { [weak self] in self?.tabManager.currentTabsModel },
                    isFireTab: { [weak self] in self?.isCurrentTabFireTab() ?? false }),
                tray: controller,
                host: self,
                navigationDelegate: self)
        }

        observeHomePageMessageChanges()
    }

    private func remoteMessageVisibilitySnapshot() -> RemoteMessageImpressionReporter.Snapshot? {
        guard !isStartupOnboardingPending,
              let window = viewIfLoaded?.window,
              window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive,
              presentedViewController == nil,
              let tab = tabManager.currentTabsModel.currentTab,
              !tab.isAITab, !tab.fireTab,
              let messageID = homePageConfiguration.currentRemoteMessageID else {
            return nil
        }

        return RemoteMessageImpressionReporter.Snapshot(tabID: tab.uid,
                                                        messageID: messageID,
                                                        window: window,
                                                        surfaceRoot: remoteMessageSurfaceRoot,
                                                        searchDismissSurface: remoteMessageSearchDismissSurface)
    }

    private var remoteMessageSearchDismissSurface: UIViewController? {
        guard tabManager.currentTabsModel.currentTab?.link == nil,
              viewCoordinator.isOmnibarDismissInProgress,
              let coordinator = unifiedToggleInputCoordinator,
              coordinator.isOmnibarSession,
              coordinator.inputMode == .search,
              coordinator.contentViewController.isShowingFavoritesContent,
              let restingPage = newTabPageViewController else { return nil }
        return restingPage
    }

    private var remoteMessageSurfaceRoot: UIViewController? {
        if let coordinator = unifiedToggleInputCoordinator, coordinator.isOmnibarSession {
            // The focused NTP stays mounted even while Duck.ai or suggestions cover it.
            guard coordinator.inputMode == .search else { return nil }
            if coordinator.contentViewController.usesRedesignedNewTabPageLayout {
                return coordinator.contentViewController.isShowingRedesignedSearchModules ? newTabPageViewController : nil
            }
            guard coordinator.contentViewController.isShowingFavoritesContent else { return nil }
            return coordinator.contentViewController
        }
        guard !isModeToggleInAIChatMode else { return nil }
        if let tray = suggestionTrayController, isPopoverVisible {
            return tray.isShowingFavorites ? tray : nil
        }
        // Focused Search can show RMF over a loaded website. Only the resting surface requires an NTP tab.
        guard tabManager.currentTabsModel.currentTab?.link == nil else { return nil }
        return newTabPageViewController
    }

    private func observeHomePageMessageChanges() {
        homePageMessagesCancellable = homePageConfiguration.contentDidChangePublisher
            .sink { [weak self] _ in
                self?.reevaluateSuggestionTrayAfterHomeMessagesChanged()
            }
    }

    private func reevaluateSuggestionTrayAfterHomeMessagesChanged() {
        guard newTabPageViewController == nil,
              omniBar.isTextFieldEditing,
              unifiedToggleInputCoordinator?.isOmnibarSession != true else { return }

        if isPad {
            refreshPopoverSuggestions()
        } else if !isModeToggleInAIChatMode, omniBar.text?.isEmpty != false {
            if !tryToShowSuggestionTray(.favorites) {
                hideSuggestionTray()
            }
        }
    }

    func loadTabsBarIfNeeded() {
        guard isPad else { return }

        let controller = TabsBarViewController.create()

        addChild(controller)
        controller.delegate = self
        controller.historyManager = historyManager
        controller.fireproofing = fireproofing
        controller.aiChatSettings = aiChatSettings
        controller.featureFlagger = featureFlagger
        controller.keyValueStore = keyValueStore
        controller.tabManager = tabManager
        controller.daxDialogsManager = daxDialogsManager
        controller.fireModeCapability = fireModeCapability
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        viewCoordinator.tabBarContainer.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.leadingAnchor.constraint(equalTo: viewCoordinator.tabBarContainer.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: viewCoordinator.tabBarContainer.trailingAnchor),
            controller.view.topAnchor.constraint(equalTo: viewCoordinator.tabBarContainer.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: viewCoordinator.tabBarContainer.bottomAnchor),
        ])
        tabsBarController = controller
        controller.didMove(toParent: self)
        refreshAIChatChromeChip()
    }

    /// Driven by `refreshOmniBar` to cover every tab change, cold launch included. Idempotent.
    func bindAIChatChromeChipToCurrentTab() {
        reconcileContextualSidebarWithCurrentTab()
        let coordinator = currentTab?.aiChatContextualSheetCoordinator
        guard coordinator !== boundAIChatChromeChipCoordinator || !hasBoundAIChatChromeChip else { return }
        hasBoundAIChatChromeChip = true
        boundAIChatChromeChipCoordinator = coordinator
        aiChatChromeChipCancellables.removeAll()
        // Only on an actual tab change: the tab leaving refreshes the omnibar while it is still the current one.
        coordinator?.tabDidReturnToScreen(presentedFrom: self)

        guard let coordinator else {
            refreshAIChatChromeChip()
            return
        }

        // The inputs that change mid-tab, so neither the tap nor the glyph goes stale. `isHomeTab` and
        // the tab's persisted chat URL only move with navigation, which refreshes the omnibar anyway.
        let sessionState = coordinator.sessionState
        let hasActiveChat = sessionState.$viewState
            .map { _ in sessionState.hasActiveChat }
            .removeDuplicates()
        Publishers.CombineLatest3(coordinator.$isSheetPresented, coordinator.$isFloatingInputPresented, hasActiveChat)
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshAIChatChromeChip()
                self?.updateSupportedOrientationsForContextualSurface()
            }
            .store(in: &aiChatChromeChipCancellables)

        refreshAIChatChromeChip()
    }

    private func refreshAIChatChromeChip() {
        let isSheetPresented = currentTab?.aiChatContextualSheetCoordinator.isSheetPresented ?? false
        if UIDevice.current.userInterfaceIdiom == .phone || isChromeMenuButtonAvailable {
            omniBar.barView.updateAIChatButtonForContextualChat(hasContextualSession: hasContextualSession)
        }
        refreshDuckAIAddressBarMenu(type: duckAIAddressBarMenuType(for: currentTab))
        guard let tabsBarController else { return }
        tabsBarController.updateAIChatChipState(isContextualSheetPresented: isSheetPresented)
        tabsBarController.updateAIChatMenuButtonForContextualChat(hasContextualSession: hasContextualSession)
    }

    func startAddFavoriteFlow() {
        contextualOnboardingLogic.enableAddFavoriteFlow()
        if tutorialSettings.hasSeenOnboarding {
            newTab(entrance: .fromOutsideTheApp)
        }
    }
    
    func startOnboardingFlowIfNotSeenBefore() {
        guard isStartupOnboardingPending else { return }
        segueToDaxOnboarding { [weak self] in
            self?.startupOnboardingCover.detach()
        }
    }

    func presentSyncRecoveryPromptIfNeeded() {
        syncRecoveryPromptService = SyncRecoveryPromptService(
            featureFlagger: featureFlagger,
            syncService: syncService,
            keyValueStore: keyValueStore,
            isOnboardingComplete: !needsToShowOnboardingIntro()
        )

        guard let syncRecoveryPromptService = syncRecoveryPromptService else { return }

        syncRecoveryPromptService.tryPresentSyncRecoveryPrompt(
            from: self,
            onSyncFlowSelected: { [weak self] source in
                self?.segueToSettingsSync(with: source)
            }
        )
    }

    func presentNetworkProtectionStatusSettingsModal(entryPoint: VPNEntryPoint, scrollToStrictRouting: Bool = false) {
        Task {
            // An expired plan can still list VPN even after the user loses the entitlement.
            if (try? await subscriptionManager.isFeatureEnabled(.networkProtection)) == true {
                segueToVPN(source: entryPoint.screenSource, scrollToStrictRouting: scrollToStrictRouting)
                return
            }

            // The entitlement check can sign the user out if token recovery fails.
            if subscriptionManager.isUserAuthenticated {
                presentSubscriptionSettingsOrPurchaseFlow(origin: entryPoint.subscriptionFunnelOrigin)
            } else {
                segueToDuckDuckGoSubscription(origin: entryPoint.subscriptionFunnelOrigin.rawValue)
            }

            await entryPoint.fireSubscriptionFunnelClick(using: pixelFiring, subscriptionManager: subscriptionManager)
        }
    }

    private func presentSubscriptionSettingsOrPurchaseFlow(origin: SubscriptionFunnelOrigin) {
        var isNewPresentation = false
        launchSettings(completion: { settingsViewModel in
            guard !isNewPresentation else { return }
            Task { await settingsViewModel.refreshSubscriptionAndNavigateIfNeeded(origin: origin) }
        }, configure: { settingsViewModel, _ in
            isNewPresentation = true
            settingsViewModel.initialSubscriptionOrigin = origin
        })
    }

    func presentDataBrokerProtectionDashboard(freeScanEntryPoint: FreemiumDBPEntryPoint? = nil) {
        segueToDataBrokerProtection(freeScanEntryPoint: freeScanEntryPoint)
    }

    private func registerForKeyboardNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(keyboardWillChangeFrame),
                                               name: UIResponder.keyboardWillChangeFrameNotification,
                                               object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidShow),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidHide),
                                               name: UIResponder.keyboardDidHideNotification, object: nil)
    }
    
    private func duckAIAddressBarMenuType(for tab: TabViewController?) -> DuckAIAddressBarMenuType {
        guard let tab else { return .webPage }
        return DuckAIAddressBarMenuType.resolve(
            isShowingDocument: tab.isShowingDocument,
            tabType: tab.tabType,
            searchQuery: tab.url?.searchQuery
        )
    }

    var keyboardShowing = false
    /// Between keyboardWillHide and keyboardDidHide, when a hide is already under way.
    private(set) var isKeyboardHiding = false
    // Set at keyboardWillChangeFrame time (before keyboardDidShow) so the web-keyboard scroll guard
    // engages during the show animation, not just after it.
    private var isKeyboardOverlappingContent = false
    private var didSendGestureDismissPixel: Bool = false
    var latestKeyboardFrame: CGRect = .zero
    var lastShownKeyboardHeight: CGFloat = 0
    var bottomInputHoldKeyboardObserver: NSObjectProtocol?
    var bottomInputHoldTimeout: DispatchWorkItem?
    /// The full on-screen keyboard was up, not just the bar iPadOS shows above a hardware keyboard.
    private var isOnScreenKeyboardShown = false
    private static let onScreenKeyboardMinimumHeight: CGFloat = 150

    @objc
    private func keyboardDidShow() {
        keyboardShowing = true
        isKeyboardHiding = false
        productSurfaceTelemetry.keyboardActive()
        dismissContextualSheetIfKeyboardIsForBackgroundContent()
        // Keyboard up. Fix minimal chrome bar spot.
        refreshMinimalChromeBottomAnchor()
        updateWebInputChromeVisibility()
    }

    private func dismissContextualSheetIfKeyboardIsForBackgroundContent() {
        guard let currentTab,
              currentTab.aiChatContextualSheetCoordinator.isSheetPresented,
              !isContextualSurfaceInSidebar,
              let sheetVC = currentTab.aiChatContextualSheetCoordinator.sheetViewController else {
            return
        }

        // Check if first responder is within the sheet's view hierarchy
        if let firstResponder = UIResponder.currentFirstResponder(),
           firstResponder.isInViewHierarchy(ofPresentationChainFrom: sheetVC) {
            // Keyboard is for the sheet, don't dismiss
            return
        }

        // Keyboard is for background content (web view), dismiss the sheet
        currentTab.aiChatContextualSheetCoordinator.dismissSheet()
    }

    @objc
    private func keyboardWillHide() {
        isKeyboardHiding = true
        if !didSendGestureDismissPixel, newTabPageViewController?.isDragging == true, keyboardShowing {
            cancelPendingAppOpenKeyboard()
            PixelKit.fire(Pixel.Event.addressBarGestureDismiss)
            recordNewTabPageSessionAction(.dismissKeyboard)
            didSendGestureDismissPixel = true
        }
        collapseExpandedUTIOnKeyboardDismiss()
    }

    private func collapseExpandedUTIOnKeyboardDismiss() {
        guard unifiedToggleInputFeature.isFullTabChatInputAvailable,
              currentTab?.isAITab == true,
              let coordinator = unifiedToggleInputCoordinator,
              coordinator.isAITabExpanded,
              currentTab?.aiChatContextualSheetCoordinator.isSheetPresented != true else { return }
        // With a hardware keyboard connected, iOS fires keyboardWillHide even though the
        // text field is still the first responder. Treat that as "still editing" and skip
        // the collapse — otherwise the expanded bar collapses on every focus, making it
        // impossible to type.
        if coordinator.viewController.isInputFirstResponder {
            return
        }
        coordinator.showCollapsed()
    }

    /// iPad's keyboard can be put away with the input still focused, and with a hardware keyboard paired it only shrinks to
    /// the shortcut bar, so no hide is sent. Losing the full keyboard is what leaves the input nothing to type with.
    private func updateOnScreenKeyboardVisibility(_ visibleHeight: CGFloat) {
        let isShown = visibleHeight >= Self.onScreenKeyboardMinimumHeight
        defer { isOnScreenKeyboardShown = isShown }
        guard isOnScreenKeyboardShown, !isShown, isIPadFullTabChatInput, currentTab?.isAITab == true else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let coordinator = self.unifiedToggleInputCoordinator,
                  coordinator.isAITabExpanded, !coordinator.isEditing, self.presentedViewController == nil else { return }
            coordinator.showCollapsed()
        }
    }

    @objc
    private func keyboardDidHide() {
        keyboardShowing = false
        isKeyboardHiding = false
        didSendGestureDismissPixel = false

        if #available(iOS 26, *) {
            latestKeyboardFrame = .zero
            adjustUI(withKeyboardFrame: .zero)
        }

        // Checked here (not `keyboardWillHide`) so the find navigator's visibility has settled: it stays visible when a
        // search is confirmed, but is gone when the user dismisses find — which also hides the keyboard.
        if #available(iOS 16.0, *) {
            hideChromeForConfirmedFindInPage()
        }
    }

    private var isAnyAITabUTIState: Bool {
        guard unifiedToggleInputFeature.isAvailable,
              currentTab?.isAITab == true else { return false }
        return unifiedToggleInputCoordinator?.isAITabState == true
    }

    var isNavigationBarEffectivelyAtBottom: Bool {
        if appSettings.currentAddressBarPosition.isBottom {
            return true
        }
        return isAnyAITabUTIState
    }

    /// Keyboard came from omnibar, not web page.
    private var isKeyboardOwnedByOmnibar: Bool {
        if omniBar.isTextFieldEditing { return true }
        if unifiedToggleInputCoordinator?.isOmnibarSession == true { return true }
        if let firstResponder = UIResponder.currentFirstResponder(),
           firstResponder.isInViewHierarchy(of: viewCoordinator.omniBar.barView) {
            return true
        }
        return false
    }

    /// Plain bottom bar. No AI, no UTI, no floating toolbar.
    private var isStandardBottomOmnibar: Bool {
        appSettings.currentAddressBarPosition.isBottom
            && !isAnyAITabUTIState
            && unifiedToggleInputCoordinator?.isOmnibarSession != true
            && !viewCoordinator.isOmnibarInToolbar
    }

    /// Bottom bar hidden behind web keyboard.
    var isBottomAddressBarHiddenForWebKeyboard: Bool {
        if viewCoordinator.isWebInputEditing && appSettings.currentAddressBarPosition.isBottom { return true }
        return isStandardBottomOmnibar && hasVisibleKeyboard && !isKeyboardOwnedByOmnibar
    }

    private var hasVisibleKeyboard: Bool {
        BrowserKeyboardLayout.isVisible(keyboardShowing: keyboardShowing,
                                        latestFrame: latestKeyboardFrame,
                                        isOverlappingContent: isKeyboardOverlappingContent)
    }

    /// Minimal chrome bar: stick to bottom behind keyboard. Lift above keyboard only when omnibar has
    /// focus. Returns true when pinned to bottom. Safe to call any time.
    @discardableResult
    func refreshMinimalChromeBottomAnchor(duration: TimeInterval = 0.2,
                                          curve: UIView.AnimationOptions = .curveEaseInOut) -> Bool {
        guard isInMinimalChromeLayout, isStandardBottomOmnibar else { return false }
        let pinToBottom = !isKeyboardOwnedByOmnibar
        // Already right? Skip work.
        guard viewCoordinator.navigationBarContainerBottomAnchor != (pinToBottom ? .screenBottom : .keyboard) else { return pinToBottom }
        viewCoordinator.updateMinimalChromeBottomAnchor(pinnedToScreenBottom: pinToBottom)
        if pinToBottom {
            // Bar dropped to the screen bottom: clear the keyboard-driven layout left from omnibar editing.
            if !isFloatingUIEnabled {
                currentTab?.webView.scrollView.contentInset.bottom = 0
            }
            currentTab?.borderView.bottomOffset = 0
            if appSettings.currentAddressBarPosition.isBottom,
               let ntp = newTabPageViewController,
               !ntp.isShowingLogo {
                ntp.additionalSafeAreaInsets.bottom = viewCoordinator.omniBar.barView.expectedHeight
            }
        }
        UIView.animate(withDuration: duration, delay: 0, options: curve) {
            self.viewCoordinator.navigationBarContainer.superview?.layoutIfNeeded()
            self.currentTab?.borderView.layoutIfNeeded()
        }
        return pinToBottom
    }

    private func setUpToolbarButtonsActions() {

        viewCoordinator.toolbarBackButton.addTarget(self, action: #selector(onBackPressed), for: .touchUpInside)
        viewCoordinator.toolbarForwardButton.addTarget(self, action: #selector(onForwardPressed), for: .touchUpInside)
        viewCoordinator.toolbarPasswordsButton.addTarget(self, action: #selector(onPasswordsPressed), for: .touchUpInside)
        viewCoordinator.toolbarBookmarksButton.addTarget(self, action: #selector(onToolbarBookmarksPressed), for: .touchUpInside)
        viewCoordinator.menuToolbarButton.addTarget(self, action: #selector(onMenuPressed), for: .touchUpInside)

        viewCoordinator.toolbarFireButton.addTarget(self, action: #selector(performCustomizationActionForToolbar), for: .touchUpInside)

        viewCoordinator.menuToolbarButton.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(onMenuToolbarLongPressed)))
    }

    private func registerForDownloadMenuAlertNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(downloadMenuAlertStateDidChange),
                                               name: .downloadStarted,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(downloadMenuAlertStateDidChange),
                                               name: .downloadFinished,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(downloadMenuAlertStateDidChange),
                                               name: .downloadsSeen,
                                               object: nil)
    }

    @objc private func downloadMenuAlertStateDidChange() {
        refreshMenuAlertState(animated: true)
    }

    private var shouldShowMenuAlert: Bool {
        downloadManager.hasDownloadsNeedingAttention || currentTab?.showsTranslationMenuDot == true || currentTab?.showsHideToolbarMenuDot == true
    }

    private func refreshMenuAlertState(animated: Bool) {
        let isVisible = shouldShowMenuAlert
        // Preserve any site permission animation when the dot is unchanged.
        guard !animated || isMenuAlertVisible != isVisible else { return }
        isMenuAlertVisible = isVisible

        viewCoordinator.menuToolbarButton.setMenuAlertVisible(isVisible, animated: animated)
        viewCoordinator.omniBar.barView.menuButton.setMenuAlertVisible(isVisible, animated: animated)
        unifiedToggleInputCoordinator?.viewController.setMenuAlertVisible(isVisible, animated: animated)
    }

    private func registerForPageRefreshPatterns() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(attemptToShowBrokenSitePrompt(_:)),
            name: .pageRefreshMonitorDidDetectRefreshPattern,
            object: nil)
    }

    private func registerForSyncFeatureFlagsUpdates() {
        syncFeatureFlagsCancellable = syncService.featureFlagsPublisher
            .dropFirst()
            .map { $0.contains(.dataSyncing) }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isDataSyncingAvailable in
                guard let self else {
                    return
                }
                if isDataSyncingAvailable {
                    self.syncDidShowSyncPausedByFeatureFlagAlert = false
                } else if self.syncService.authState == .active, !self.syncDidShowSyncPausedByFeatureFlagAlert {
                    self.showSyncPausedByFeatureFlagAlert()
                    self.syncDidShowSyncPausedByFeatureFlagAlert = true
                }
            }
    }

    private func showSyncPausedByFeatureFlagAlert(upgradeRequired: Bool = false) {
        let title = UserText.syncPausedTitle
        let description = upgradeRequired ? UserText.syncUnavailableMessageUpgradeRequired : UserText.syncUnavailableMessage
        if self.presentedViewController is SyncSettingsViewController {
            return
        }
        self.presentedViewController?.dismiss(animated: true)
        let alert = UIAlertController(title: title,
                                      message: description,
                                      preferredStyle: .alert)
        if syncService.featureFlags.contains(.userInterface) {
            let learnMoreAction = UIAlertAction(title: UserText.syncPausedAlertLearnMoreButton, style: .default) { _ in
                self.segueToSettingsSync(with: SyncSettingsViewController.SourceConstants.settingsPage)
            }
            alert.addAction(learnMoreAction)
        }
        alert.addAction(UIAlertAction(title: UserText.syncPausedAlertOkButton, style: .cancel))
        self.present(alert, animated: true)
    }

    func registerForSettingsChangeNotifications() {
        NotificationCenter.default.addObserver(self, selector:
                                                #selector(onAddressBarPositionChanged),
                                               name: AppUserDefaults.Notifications.addressBarPositionChanged,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onShowFullURLAddressChanged),
                                               name: AppUserDefaults.Notifications.showsFullURLAddressSettingChanged,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(refreshViewsBasedOnDuckPlayerPresentation),
                                               name: DuckPlayerNativeUIPresenter.Notifications.duckPlayerPillUpdated,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onKeepAddressBarVisibleOnIPadChanged),
                                               name: AppUserDefaults.Notifications.keepAddressBarVisibleOnIPadChanged,
                                               object: nil)
    }

    @objc private func onKeepAddressBarVisibleOnIPadChanged() {
        revealChromeIfPinned()
    }

    private func registerForAppBackgroundNotification() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onAppDidEnterBackground),
                                               name: UIApplication.didEnterBackgroundNotification,
                                               object: nil)

        webViewViewportRefreshCancellable = NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard AppWidthObserver.shared.isPad else { return }
                self?.refreshCurrentWebViewViewportAfterForeground()
            }
    }

    /// App Lock removes its window only after a successful unlock.
    private func registerForAppLockUnlockNotifications() {
        NotificationCenter.default.publisher(for: UIWindow.didBecomeHiddenNotification)
            .sink { [weak self] notification in
                guard let window = notification.object as? UIWindow,
                      window.rootViewController is AuthenticationViewController,
                      UIApplication.shared.applicationState == .inactive else { return }
                self?.isFinishingAppLockUnlock = true
            }
            .store(in: &appLockUnlockCancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification))
            .sink { [weak self] _ in
                self?.isFinishingAppLockUnlock = false
            }
            .store(in: &appLockUnlockCancellables)
    }

    @objc private func onAppDidEnterBackground() {
        interruptToolbarRevealAttempt()
        retractStagedNewTabPageFocusAndCancelPendingAppOpenKeyboard()
        if newTabPagePresentation.hasPresentedPage, let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.appBackgroundedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        newTabPagePresentation.backgrounded()
        isAttachingNewTabPageAfterFire = false
        hasNotedNewTabPageReturn = false
        newTabPageReturnTimeAwayMs = nil
        postIdleSessionInstrumentation.sessionCancelledByBackground()
        duckAISessionInstrumentation.sessionCancelledByBackground()
        duckAIEntryInstrumentation.entryCancelledByBackground()
        recordNewTabPageSessionVPNChangeIfNeeded()
        newTabPageSessionInstrumentation.visitBackgrounded()

        /// Resign the web view's first responder when backgrounding with the tab switcher
        /// visible. The tab switcher uses .overCurrentContext so the WKWebView stays in the
        /// hierarchy; without this, the web process restores focus on foreground and the
        /// keyboard appears on top of the tab switcher.
        /// https://app.asana.com/1/137249556945/project/414709148257752/task/1213823670012997?focus=true
        if tabSwitcherController != nil {
            currentTab?.webView.resignFirstResponder()
        }
        remoteMessageImpressionReporter.reset()
    }

    @objc func onAddressBarPositionChanged() {
        interruptToolbarRevealAttempt()
        revealFloatingChromeImmediately()
        if !isAnyAITabUTIState {
            viewCoordinator.moveAddressBarToPosition(appSettings.currentAddressBarPosition)
            refreshViewsBasedOnAddressBarPosition(appSettings.currentAddressBarPosition)
        }
        if isInMinimalChromeLayout {
            applyMinimalChromeWidth()
        }
        updateStatusBarBackgroundColor()
        themeColorManager.updateThemeColor()
        refreshCustomizableButtonMenuPreviewContainer()
        if let coordinator = unifiedToggleInputCoordinator, !coordinator.isActive {
            coordinator.viewController.refreshFireMode(fireMode: tabManager.currentTabsModel.currentTab?.fireTab ?? false)
        }
        // The omnibar and the domain capsule have swapped screen edges, so their scroll-edge
        // interactions have to be rebuilt against the edge they now sit on.
        updateScrollInteractionIfNeeded()
    }

    @objc private func onShowFullURLAddressChanged() {
        refreshOmniBar()
    }

    @objc func refreshViewsBasedOnDuckPlayerPresentation(notification: Notification) {
        guard let isVisible = notification.userInfo?[DuckPlayerNativeUIPresenter.NotificationKeys.isVisible] as? Bool else { return }
        duckPlayerEntryPointVisible = isVisible
        // Pill visibility only drives the omnibar separator. A full address-bar refresh here would
        // clobber scroll-hidden chrome (the bar reappears over the floating capsule) and disrupt an
        // active UTI / the NTP.
        updateChromeForDuckPlayer()
    }

    func refreshViewsBasedOnAddressBarPosition(_ position: AddressBarPosition) {
        viewCoordinator.setFloatingUIEnabled(isFloatingUIEnabled, duckAIAndInputLiquidGlassEnabled: isDuckAIAndInputLiquidGlassEnabled)
        switch position {
        case .top:
            swipeTabsCoordinator?.addressBarPositionChanged(isTop: true)
            if shouldResetNavBarContainerBottomForTopPosition() {
                viewCoordinator.constraints.navigationBarContainerBottom.isActive = false
            }

        case .bottom:
            swipeTabsCoordinator?.addressBarPositionChanged(isTop: false)
        }

        omniBar.adjust(for: position)
        viewCoordinator.updateToolbarLayoutForAddressBarPosition(position)
        reconcileAIChromeForCurrentTab()
        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        adjustNewTabPageSafeAreaInsets(for: position)
        updateChromeForDuckPlayer()
        updateFloatingDomainCapsuleVisibility(for: lastChromeVisibilityPercent)
    }

    private func currentFloatingDomainText() -> String? {
        guard let host = currentTab?.url?.host?.lowercased(), !host.isEmpty else {
            return isToolbarHiddenByUser ? UserText.addressBar : nil
        }
        if host.hasPrefix("www."), host.count > 4 {
            return String(host.dropFirst(4))
        }
        return host
    }

    private func updateFloatingDomainCapsuleVisibility(for barsVisibilityPercent: CGFloat) {
        floatingDomainCapsuleController.update(addressBarPosition: appSettings.currentAddressBarPosition,
                                               isFloatingUIEnabled: isDomainCapsuleEnabled,
                                               isUnifiedToggleInputActive: unifiedToggleInputCoordinator?.isActive == true,
                                               isAITab: currentTab?.isAITab == true,
                                               isMinimalChromeLayout: isMinimalChromeLayoutWithoutDomainCapsule,
                                               domain: currentFloatingDomainText(),
                                               barsVisibilityPercent: barsVisibilityPercent,
                                               expandedFrame: floatingBarExpandedFrame(),
                                               reduceMotion: UIAccessibility.isReduceMotionEnabled || isInMinimalChromeLayout || !isFloatingUIEnabled,
                                               bottomBar: viewCoordinator.isOmnibarInToolbar ? viewCoordinator.toolbar : nil,
                                               in: view)
        if floatingDomainCapsuleController.button.isHidden {
            toolbarRevealTipPresenter.dismissCapsuleTip()
        }
        if barsVisibilityPercent < 1 {
            toolbarRevealTipPresenter.dismissMenuButtonTip(onlyIfPending: true)
        }
        updatePresentedToolbarMenuTip(for: barsVisibilityPercent)
        bringFindInPageToFrontIfNeeded()
    }

    private var isDomainCapsuleEnabled: Bool {
        (isFloatingUIEnabled || isToolbarHiddenByUser) && !isBottomAddressBarHiddenForWebKeyboard && findInPageView?.isHidden != false
    }

    /// True when the floating domain capsule morph is driving the chrome transition (floating UI on,
    /// not minimal chrome / unified toggle input / AI tab).
    private var isFloatingCapsuleActive: Bool {
        isFloatingUIEnabled && !isInMinimalChromeLayout && isFloatingCapsuleAvailable
    }

    private var isFloatingCapsuleAvailable: Bool {
        FloatingUILayoutPolicy.shouldShowFloatingDomainCapsule(
            isFloatingUIEnabled: isDomainCapsuleEnabled,
            isUnifiedToggleInputActive: unifiedToggleInputCoordinator?.isActive == true,
            isAITab: currentTab?.isAITab == true,
            isMinimalChromeLayout: isMinimalChromeLayoutWithoutDomainCapsule
        )
    }

    /// Minimal chrome has no domain capsule, unless the user hid the toolbar, or the layout is only in use because iPhone
    /// Duo's vertical bar hosts the controls.
    private var isMinimalChromeLayoutWithoutDomainCapsule: Bool {
        isInMinimalChromeLayout && !isToolbarHiddenByUser && !shouldHostControlsInVerticalBar
    }

    /// The bar's stable resting rect (in `view` coordinates) that the floating domain capsule morphs
    /// from/to. Size is the visible glass field so the capsule and address bar occupy the same pixels
    /// at hand-off; position is computed from layout metrics so it stays put while the bar slides away.
    private func floatingBarExpandedFrame() -> CGRect {
        if appSettings.currentAddressBarPosition.isBottom, viewCoordinator.isOmnibarInToolbar {
            let capsuleFrame = viewCoordinator.toolbar.restingCapsuleFrame(in: view)
            if !capsuleFrame.isEmpty {
                return capsuleFrame
            }
        }

        let barView = viewCoordinator.omniBar.barView
        let fieldSize = barView.restingSearchFieldSize
        // The navigation bar stays beside iPhone Duo's vertical bar and status items, so centre on the space it occupies.
        let sideInsets = navigationBarContainerSideInsets
        let centerX = view.bounds.inset(by: UIEdgeInsets(top: 0, left: sideInsets.left, bottom: 0, right: sideInsets.right)).midX
        let centerY: CGFloat
        switch appSettings.currentAddressBarPosition {
        case .top:
            centerY = view.safeAreaInsets.top + barView.expectedHeight / 2
        case .bottom:
            centerY = view.bounds.maxY - view.safeAreaInsets.bottom - barView.expectedHeight / 2
        }
        return CGRect(
            x: centerX - fieldSize.width / 2,
            y: centerY - fieldSize.height / 2,
            width: fieldSize.width,
            height: fieldSize.height)
    }

    private func chromeAlpha(for percent: CGFloat) -> CGFloat {
        guard isFloatingCapsuleActive, !UIAccessibility.isReduceMotionEnabled else { return percent }
        if let pose = floatingBottomMorphPose(for: percent) {
            return pose.barContentAlpha
        }
        return FloatingUILayoutPolicy.rampedProgress(percent, from: FloatingDomainCapsuleController.handoffStart, to: 1)
    }

    /// The shape the bottom bar and the domain pill share at `percent`, or nil when the bar doesn't
    /// morph into the pill (top address bar, Reduce Motion, capsule inactive).
    private func floatingBottomMorphPose(for percent: CGFloat) -> FloatingUILayoutPolicy.BottomMorphPose? {
        guard isFloatingCapsuleActive, viewCoordinator.isOmnibarInToolbar else { return nil }
        return floatingDomainCapsuleController.bottomMorphPose(
            barsVisibilityPercent: percent,
            addressBarPosition: appSettings.currentAddressBarPosition,
            domain: currentFloatingDomainText(),
            expandedFrame: floatingBarExpandedFrame(),
            reduceMotion: UIAccessibility.isReduceMotionEnabled,
            in: view)
    }

    private func toolbarAlpha(for percent: CGFloat) -> CGFloat {
        guard viewCoordinator.isOmnibarInToolbar else { return percent }
        return chromeAlpha(for: percent)
    }

    private func currentTabSelectionAlpha(for chromeAlpha: CGFloat) -> CGFloat {
        guard chromeAlpha > 0 else { return 0 }
        let fadeSpeed: CGFloat = 2
        let targetAlpha = (1 - (1 - chromeAlpha) * fadeSpeed).clamped(to: 0...1)
        return (targetAlpha / chromeAlpha).clamped(to: 0...1)
    }

    private func shouldResetNavBarContainerBottomForTopPosition() -> Bool {
        return unifiedToggleInputCoordinator?.isActive != true
    }

    private func updateChromeForDuckPlayer() {
        themeColorManager.updateThemeColor()
        let position = appSettings.currentAddressBarPosition
        switch position {
        case .top: break // no-op
        case .bottom:
            // Re-assert bottom-bar spacing so the field isn't stuck in the top-glass (clear) state.
            // A Duck Player round-trip can leave `isUsingSmallTopSpacing` stale, dropping the field's
            // opaque fill (and its contrast) until restart.
            viewCoordinator.omniBar.adjust(for: .bottom)
            viewCoordinator.omniBar.barView.restoreFloatingFieldAppearance()
            // Use higher delays then refreshViewsBasedOnAddressBarPosition
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.31) {
                if self.duckPlayerEntryPointVisible {
                    self.viewCoordinator.omniBar.hideSeparator()
                } else {
                    self.viewCoordinator.omniBar.showSeparator()
                }
            }
        }
    }

    /// True when content (web/NTP) is laid out spanning behind the glass omnibar in floating top
    /// mode, matching the coordinator's content-container top anchor. The unified toggle input owns
    /// its own top layout, so the floating-top inset must not be applied while it's active.
    var isFloatingTopContentBehindBar: Bool {
        FloatingUILayoutPolicy.shouldApplyFloatingTopContentInset(
            isFloatingUIEnabled: isFloatingUIEnabled,
            addressBarPosition: appSettings.currentAddressBarPosition,
            isUnifiedToggleInputAffectingLayout: unifiedToggleInputCoordinator?.isActive == true
        )
    }

    @objc func onShowFullSiteAddressChanged() {
        refreshOmniBar()
    }

    /// True from the start of a rotation until its eased UTI-height settle completes, so the
    /// keyboard handler defers the landscape cap to that settle instead of fighting it.
    private var isUTIRotating = false

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let keyboard = BrowserKeyboardLayout(notification: notification) else { return }
        let previousOverlap = view.bounds.intersection(view.convert(latestKeyboardFrame, from: nil)).height
        let newOverlap = view.bounds.intersection(view.convert(keyboard.frame, from: nil)).height
        let animateAccessoryChange: Bool
        if #available(iOS 26, *) {
            animateAccessoryChange = isDuckAIAndInputLiquidGlassEnabled
                && unifiedToggleInputCoordinator?.isInputEditing == true
                && unifiedToggleInputCoordinator?.cardPosition == .bottom
                && latestKeyboardFrame != .zero
                && latestKeyboardFrame.minY != keyboard.frame.minY
                && keyboard.duration == 0
        } else {
            animateAccessoryChange = false
        }
        adjustUI(withKeyboardFrame: keyboard.frame,
                 in: animateAccessoryChange ? 0.25 : keyboard.duration,
                 animationCurve: animateAccessoryChange ? .curveEaseInOut : keyboard.animationCurve,
                 keyboardTargetFrame: keyboard.frame)
        viewCoordinator.focusedCardSlot.keyboardDidChangeFrame()
        findResultVisibilityWorkItem?.cancel()
        if newOverlap > previousOverlap {
            scheduleCurrentFindResultVisibility(after: keyboard.duration + 0.15)
        }
    }

    private var floatingWebInputKeyboardFrame: CGRect {
        BrowserKeyboardLayout.webInputFrame(notificationFrame: view.convert(latestKeyboardFrame, from: nil),
                                             layoutGuideFrame: view.keyboardLayoutGuide.layoutFrame,
                                             viewBounds: view.bounds,
                                             safeAreaFrame: view.safeAreaLayoutGuide.layoutFrame)
    }

    private func updateWebInputChromeVisibility() {
        let isEditing: Bool
        if isFloatingUIEnabled, !isAnyAITabUTIState,
           hasVisibleKeyboard || !floatingWebInputKeyboardFrame.isEmpty, !isKeyboardOwnedByOmnibar,
           let webView = currentTab?.webView,
           let firstResponder = UIResponder.currentFirstResponder() {
            let hasStaleAccessoryGuide: Bool
            if #available(iOS 27, *) {
                hasStaleAccessoryGuide = false
            } else {
                // iOS 26 keeps dismissed accessory guides.
                hasStaleAccessoryGuide = !hasVisibleKeyboard && (firstResponder as? UITextInput)?.selectedTextRange == nil
            }
            isEditing = firstResponder.isInViewHierarchy(of: webView)
                && !hasStaleAccessoryGuide
        } else {
            isEditing = false
        }
        guard viewCoordinator.setWebInputEditing(isEditing) else { return }
        reconcileToolbarVisibilityForCurrentTab()
        updateFloatingDomainCapsuleVisibility(for: currentBarsVisibility)
        currentTab?.updateWebViewLayoutForKeyboard()
    }

    // swiftlint:disable:next cyclomatic_complexity
    func adjustUI(withKeyboardFrame keyboardFrame: CGRect,
                  in duration: TimeInterval = 0.2,
                  animationCurve: UIView.AnimationOptions = .curveEaseInOut,
                  keyboardTargetFrame: CGRect? = nil) {
        defer {
            if currentTab?.customFindInPage?.isDelegateSessionExperiment == true {
                currentTab?.updateWebViewLayoutForKeyboard()
            }
        }
        latestKeyboardFrame = keyboardFrame
        if keyboardFrame.height > 0 {
            lastShownKeyboardHeight = keyboardFrame.height
        }
        var keyboardHeight = keyboardFrame.size.height

        let omniBarHeight = viewCoordinator.omniBar.barView.expectedHeight
        let keyboardFrameInView = view.convert(keyboardFrame, from: nil)
        let safeAreaFrame = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 0, dy: -additionalSafeAreaInsets.bottom)
        let intersection = safeAreaFrame.intersection(keyboardFrameInView)
        let keyboardVisible = intersection.height > 0
        if keyboardVisible && !isKeyboardOverlappingContent {
            interruptToolbarRevealAttempt()
        }
        isKeyboardOverlappingContent = keyboardVisible
        keyboardHeight = keyboardFrameInView.height
        updateOnScreenKeyboardVisibility(view.bounds.intersection(keyboardFrameInView).height)
        updateUnifiedToggleInputKeyboardVisibility(keyboardVisible)
        updateDuckAIKeyboardEdgeSweep(keyboardTargetFrame: keyboardTargetFrame)
        updateWebInputChromeVisibility()
        if isFloatingUIEnabled {
            currentTab?.updateWebViewLayoutForKeyboard()
        }

        let coordinator = unifiedToggleInputCoordinator
        let isAITabCollapsed = coordinator?.isAITabCollapsed == true
        let isBottomExpandedUTIKeyboardAnchored = coordinator?.isInputEditing == true
            && coordinator?.cardPosition == .bottom
            && viewCoordinator.navigationBarContainerBottomAnchor.fixesContainerAtInputHeight

        // Keep the field's cap current as the keyboard reframes; the eased recompute owns it during rotation.
        if !isUTIRotating {
            updateLandscapeEditingCap()
        }

        let baseInputHeight: CGFloat
        if let coordinator, coordinator.isInputEditing {
            baseInputHeight = coordinator.editingHeight()
        } else {
            baseInputHeight = omniBarHeight
        }

        if !isNavigationBarEffectivelyAtBottom {
            if !isAITabCollapsed, let coordinator, coordinator.isOmnibarSession, coordinator.placement != .aboveKeyboardUnderTopBar {
                self.viewCoordinator.constraints.navigationBarContainerHeight.constant = baseInputHeight
            }
            refreshKeyboardCardContentClearance()
            return
        }

        // Minimal chrome: bar sticks to bottom. Pinned = done. Editing = fall through.
        if isInMinimalChromeLayout, isStandardBottomOmnibar {
            if refreshMinimalChromeBottomAnchor(duration: duration, curve: animationCurve) {
                return
            }
        }

        if isStandardBottomOmnibar, keyboardVisible, !isKeyboardOwnedByOmnibar {
            // Web keyboard. Leave bar at rest so keyboard hides it.
            viewCoordinator.constraints.navigationBarContainerHeight.constant = omniBarHeight
            if let currentTab {
                if !isFloatingUIEnabled {
                    currentTab.webView.scrollView.contentInset.bottom = 0
                }
                currentTab.borderView.bottomOffset = 0
            }
            UIView.animate(withDuration: duration, delay: 0, options: animationCurve) {
                self.viewCoordinator.navigationBarContainer.superview?.layoutIfNeeded()
                self.currentTab?.borderView.layoutIfNeeded()
            }
            return
        }

        let containerHeight = keyboardHeight > 0 ? intersection.height - toolbarHeight + baseInputHeight : 0
        if !isAITabCollapsed {
            let newHeight = isBottomExpandedUTIKeyboardAnchored ? baseInputHeight : max(baseInputHeight, containerHeight)
            self.viewCoordinator.constraints.navigationBarContainerHeight.constant = newHeight
        }

        if isAnyAITabUTIState, let currentTab {
            // Floating Duck.ai content runs under the input; classic chrome reserves its height.
            if isFloatingUIEnabled {
                currentTab.updateWebViewBottomAnchor(for: currentBarsVisibility)
            } else if currentTab.webView.scrollView.contentInset.bottom != 0 {
                currentTab.webView.scrollView.contentInset = .init(top: 0, left: 0, bottom: 0, right: 0)
            }
        } else if appSettings.currentAddressBarPosition.isBottom, let currentTab {
            let inset = intersection.height > 0 ? omniBarHeight : 0
            if !isFloatingUIEnabled {
                currentTab.webView.scrollView.contentInset = .init(top: 0, left: 0, bottom: inset, right: 0)
            }

            let bottomOffset = intersection.height > 0 ? containerHeight - omniBarHeight : 0
            currentTab.borderView.bottomOffset = -bottomOffset
        }

        if appSettings.currentAddressBarPosition.isBottom,
           let ntp = self.newTabPageViewController,
           !ntp.isShowingLogo {
            let restingBottomInset = newTabPageBottomAdditionalSafeAreaInset(for: .bottom)
            self.newTabPageViewController?.additionalSafeAreaInsets.bottom = max(restingBottomInset, containerHeight)
        }

        UIView.animate(withDuration: duration, delay: 0, options: animationCurve) {
            self.viewCoordinator.navigationBarContainer.superview?.layoutIfNeeded()

            if self.appSettings.currentAddressBarPosition.isBottom,
               !self.aiChatSettings.isAIChatSearchInputUserSettingsEnabled,
               let ntp = self.newTabPageViewController,
               ntp.isShowingLogo {
                let restingBottomInset = self.newTabPageBottomAdditionalSafeAreaInset(for: .bottom)
                self.newTabPageViewController?.additionalSafeAreaInsets.bottom = max(restingBottomInset, containerHeight)
            } else {
                self.newTabPageViewController?.viewSafeAreaInsetsDidChange()
            }
            self.currentTab?.borderView.layoutIfNeeded()
        }
    }

    private func initTabButton() {
        assert(tabSwitcherButton == nil)

        tabSwitcherButton = TabSwitcherStaticButton(showMenuOnLongPress: fireModeCapability.isFireModeEnabled)

        tabSwitcherButton?.delegate = self
        viewCoordinator.toolbarHandler.setTabSwitcherView(tabSwitcherButton!)

        assert(tabSwitcherButton != nil)

        viewCoordinator.toolbarTabSwitcherView.isAccessibilityElement = true
        viewCoordinator.toolbarTabSwitcherView.accessibilityTraits = .button

        // Omnibar tab switcher button (for iPhone landscape combined bar)
        let omniBarTabSwitcher = TabSwitcherStaticButton(showMenuOnLongPress: fireModeCapability.isFireModeEnabled)
        omniBarTabSwitcher.delegate = self
        omniBarTabSwitcher.translatesAutoresizingMaskIntoConstraints = false
        let container = viewCoordinator.omniBar.barView.tabSwitcherContainerView
        container.addSubview(omniBarTabSwitcher)
        NSLayoutConstraint.activate([
            omniBarTabSwitcher.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            omniBarTabSwitcher.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            omniBarTabSwitcher.widthAnchor.constraint(equalToConstant: 34),
            omniBarTabSwitcher.heightAnchor.constraint(equalToConstant: 44),
        ])
        omniBarTabSwitcherButton = omniBarTabSwitcher

        // Omnibar fire button (for iPhone landscape combined bar)
        viewCoordinator.omniBar.barView.onFirePressed = { [weak self] in
            self?.performCustomizationActionForToolbar()
        }
    }
    
    private func initBookmarksButton() {
        viewCoordinator.omniBar.barView.bookmarksButton.addGestureRecognizer(UILongPressGestureRecognizer(target: self,
                                                                                  action: #selector(quickSaveBookmarkLongPress(gesture:))))
        gestureBookmarksButton.delegate = self

        gestureBookmarksButton.image = DesignSystemImages.Glyphs.Size24.bookmarks
    }

    private func bindFavoritesDisplayMode() {
        favoritesDisplayModeCancellable = NotificationCenter.default.publisher(for: AppUserDefaults.Notifications.favoritesDisplayModeChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else {
                    return
                }
                self.menuBookmarksViewModel.favoritesDisplayMode = self.appSettings.favoritesDisplayMode
                self.favoritesViewModel.favoritesDisplayMode = self.appSettings.favoritesDisplayMode
                WidgetCenter.shared.reloadAllTimelines()
            }
    }

    private func bindSyncService() {
        localUpdatesCancellable = favoritesViewModel.localUpdates
            .sink { [weak self] in
                self?.syncService.scheduler.notifyDataChanged()
            }

        syncUpdatesCancellable = syncDataProviders.bookmarksAdapter.syncDidCompletePublisher
            .sink { [weak self] _ in
                self?.favoritesViewModel.reloadData()
            }
    }

    @objc func quickSaveBookmarkLongPress(gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began {
            quickSaveBookmark()
        }
    }

    @objc func quickSaveBookmark() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        guard currentTab != nil else {
            ActionMessageView.present(message: UserText.webSaveBookmarkNone,
                                      presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom))
            return
        }
        
        PixelKit.fire(Pixel.Event.tabBarBookmarksLongPressed)
        currentTab?.saveAsBookmark(favorite: true, viewModel: menuBookmarksViewModel)
    }
    
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if let presentedViewController {
            return presentedViewController.supportedInterfaceOrientations
        }
        // A child is never asked, so the presenter answers for it; the sheet is portrait-only too.
        if isFloatingContextualInputPresented {
            return .portrait
        }
        return needsToShowOnboardingIntro() ? [.portrait] : [.allButUpsideDown]
    }

    private var isFloatingContextualInputPresented: Bool {
        currentTab?.aiChatContextualSheetCoordinator.isFloatingInputPresented == true
    }

    /// UIKit only re-asks on a rotation, so a surface opening in landscape has to ask itself.
    private func updateSupportedOrientationsForContextualSurface() {
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    override var shouldAutorotate: Bool {
        return true
    }
        
    @objc func dismissSuggestionTray() {
        omniBar.cancel()
        dismissOmniBar()
    }

    private func addLaunchTabNotificationObserver() {
        launchTabObserver = LaunchTabNotification.addObserver(handler: { [weak self] urlString in
            guard let self = self else { return }
            viewCoordinator.omniBar.endEditing()
            if let url = URL.addressBarURL(from: urlString) {
                // Autofill posts this from its own screen, which closes on its own as the tab opens.
                self.loadUrlInNewTab(url, inheritedAttribution: nil,
                                     entrance: self.presentedViewController == nil ? .grows : .underPresentedScreen)
            } else {
                self.loadQuery(urlString)
            }
        })
    }

    private func loadInitialView(drawsIdleReturnNewTabPage: Bool) {
        if tabManager.currentTabsModel.tabs.isEmpty && tabManager.currentTabsModel.allowsEmpty {
            showTabSwitcher()
            return
        }

        if drawsIdleReturnNewTabPage {
            attachNewTabPageForIdleReturnAtLaunch()
            return
        }

        if tabManager.currentTabsModel.currentTab?.link != nil {
            guard let tab = tabManager.current(createIfNeeded: true) else {
                fatalError("Unable to create tab")
            }
            attachTab(tab: tab)
        } else {
            attachHomeScreen()
        }
    }

    /// The previous tab stays in the model; the launch handling records the arrival and raises the keyboard.
    private func attachNewTabPageForIdleReturnAtLaunch() {
        selectOrAddHomeTab(reuseExisting: true)
        // The launch handling raises the keyboard once the window is visible, so the attach doesn't.
        attachHomeScreen(isNewTab: true, allowingKeyboard: false, openedAfterIdle: true)
    }

    /// A return that will focus the page it lands on stages the focused layout before its first frame.
    func prepareFocusedNewTabPageForWarmReturnIfNeeded(lastBackgroundDate: Date?,
                                                       hasCompletedAuthentication: Bool,
                                                       drewIdleReturnPage: Bool,
                                                       hasLaunchAction: Bool) {
        guard NewTabPageKeyboardPolicy.focusesOnReturn(lastBackgroundDate: lastBackgroundDate,
                                                       hasCompletedAuthentication: hasCompletedAuthentication,
                                                       drewIdleReturnPage: drewIdleReturnPage) else { return }
        stageFocusedNewTabPageBeforeAppOpenIfAllowed(hasLaunchAction: hasLaunchAction)
    }

    /// Draws the focused layout ahead of the app-open keyboard flow, so the first frame is not the resting layout.
    func stageFocusedNewTabPageBeforeAppOpenIfAllowed(hasLaunchAction: Bool) {
        guard tabManager.currentTabsModel.currentTab?.isHomeTab == true,
              presentedViewController == nil,
              let coordinator = unifiedToggleInputCoordinator, !coordinator.isOmnibarSession,
              NewTabPageKeyboardPolicy().presentsFocusedLayoutBeforeAppOpen(
                hasInlineInput: hasInlineNewTabPageInput,
                isHeldForOnboarding: isNewTabPageKeyboardHeldForOnboarding,
                isBlockedByDialog: isNewTabPageKeyboardBlockedByDialog || daxDialogsManager.isShowingContextualOnboardingDialog,
                isAutoClearEnabled: AutoClearSettingsModel(settings: appSettings) != nil,
                hasLaunchAction: hasLaunchAction) else { return }
        hasStagedNewTabPageFocus = true
        stageFocusedNewTabPageInputBeforeAppOpen(coordinator: coordinator)
    }

    /// A page staged before its window existed was measured without one, so it is re-measured before the first frame.
    func reconcileStagedNewTabPageFocusAfterWindowAttach() {
        guard hasStagedNewTabPageFocus else { return }
        refreshFocusedNewTabPagePose(animated: false)
    }

    /// The app-open keyboard flow decided against focus, so the staged layout goes back to resting without a transition.
    func retractStagedNewTabPageFocus() {
        guard hasStagedNewTabPageFocus else { return }
        hasStagedNewTabPageFocus = false
        returnFocusedNewTabPageToResting()
    }

    /// A launch action that arrives after the keyboard flow focused the page, before its keyboard settles,
    /// takes the focus back too, so the action's page doesn't wait behind a focused layout without a keyboard.
    func retractAppOpenNewTabPageFocus() {
        let wasFocusedByCurrentAppOpen = newTabPageFocusedByAppOpenRequestID == appOpenKeyboardRequestID
        newTabPageFocusedByAppOpenRequestID = nil
        guard hasStagedNewTabPageFocus || wasFocusedByCurrentAppOpen else { return }
        hasStagedNewTabPageFocus = false
        returnFocusedNewTabPageToResting()
    }

    private func returnFocusedNewTabPageToResting() {
        guard let coordinator = unifiedToggleInputCoordinator, coordinator.isOmnibarSession else { return }
        coordinator.deactivateToOmnibar(animateDismiss: false)
    }

    private func selectOrAddHomeTab(reuseExisting: Bool, placement: TabsModel.TabPlacement = .atEnd) {
        if reuseExisting, let existing = tabManager.firstHomeTab() {
            tabManager.select(existing, dismissCurrent: false)
        } else {
            tabManager.addHomeTab(placement: placement)
        }
    }

    /// Draws the first screen; a cold start after idle can land on the New Tab Page directly.
    func loadInitialViewIfNeeded(drawsIdleReturnNewTabPage: Bool, hasLaunchAction: Bool = false) {
        loadViewIfNeeded()
        guard !hasLoadedInitialView else { return }
        hasLoadedInitialView = true
        // Not in viewDidLoad: a background scene loads the view while connecting, and this build is heavy enough
        // to hit the scene-create watchdog. The first screen waits for the foreground, and this precedes its chrome.
        setUpUnifiedToggleInputIfNeeded()
        loadInitialView(drawsIdleReturnNewTabPage: drawsIdleReturnNewTabPage)
        stageFocusedNewTabPageBeforeAppOpenIfAllowed(hasLaunchAction: hasLaunchAction)
        hasCompletedInitialLoad = true
    }

    func handlePressEvent(event: UIPressesEvent?) {
        keyModifierFlags = event?.modifierFlags
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesBegan(presses, with: event)
        handlePressEvent(event: event)
    }
    
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesEnded(presses, with: event)
        handlePressEvent(event: event)
    }

    private func attachOmniBar() {
        viewCoordinator.omniBar.omniDelegate = self
    }
    
    private lazy var escapeHatchModelBuilder = EscapeHatchModelBuilder(
        previewsSource: previewsSource,
        tabManager: tabManager,
        lastActiveTabStore: lastActiveTabStore,
        idleReturnEligibilityManager: idleReturnEligibilityManager,
        afterInactivityOptionAdapter: afterInactivityOptionAdapter,
        lastTabShortcutAdapter: lastTabShortcutAdapter,
        instrumentation: ntpAfterIdleInstrumentation,
        duckAIGridContentProvider: DuckAIGridContentResolver(featureFlagger: featureFlagger, storageHandler: duckAiNativeStorageHandler)
    )

    /// Re-presents the tab switcher after a burn. No-op when the NTP isn't showing.
    private func restoreTabSwitcherOnlyHatchAfterBurn() {
        guard let controller = newTabPageViewController,
              let currentTab = tabManager.currentTabsModel.currentTab,
              currentTab.fireTab == false else {
            return
        }
        let model = escapeHatchModelBuilder.makeTabSwitcherOnly(targetTab: currentTab, router: self)
        controller.setEscapeHatch(model)
        currentNTPEscapeHatch = model
        configureUnifiedInputEscapeHatch(model)
    }

    /// True when the address bar owns editing focus; survives a card tap that dismisses the keyboard.
    private var isAddressBarFocused: Bool {
        omniBar.isTextFieldEditing || unifiedToggleInputCoordinator?.isOmnibarSession == true
    }

    /// Either input is first responder. Unlike the observed keyboard, a hardware keyboard doesn't change this.
    var isInputFocused: Bool {
        omniBar.isInputFirstResponder || unifiedToggleInputCoordinator?.viewController.isInputFirstResponder == true
    }

    /// Restores the keyboard after an escape-hatch burn that started in focus mode, using the unified-input
    /// session when active (symmetric with `dismissOmniBar`) and the legacy omnibar otherwise.
    private func restoreFocusModeAfterBurnIfNeeded(wasInFocusMode: Bool) {
        guard wasInFocusMode, isAppOpenKeyboardWindowVisible, presentedViewController == nil else { return }
        if let coordinator = unifiedToggleInputCoordinator, coordinator.isOmnibarSession {
            recordPendingNewTabPagePresentationIfVisible()
            coordinator.activateInput()
            reportNewTabPageArrivalFocusIfNeeded(for: newTabPageViewController)
        } else {
            enterSearchAutomatically()
        }
    }

    /// True for escape-hatch burns — these handle focus themselves in `restoreFocusModeAfterBurnIfNeeded`,
    /// so the generic post-fire keyboard fallback is skipped for them.
    private func isEscapeHatchBurn(_ request: FireRequest) -> Bool {
        request.source == .escapeHatch
    }

    /// Escape-hatch burns are excluded: they record `burnTabTapped` and keep the return session going.
    private func endSessionsWithDataClearing(_ request: FireRequest) {
        guard request.trigger == .manualFire, !isEscapeHatchBurn(request) else { return }
        if request.deletesDuckAIChats {
            recordDuckAISessionPendingExit(.chatDeleted)
        }
        postIdleSessionInstrumentation.sessionEnded(reason: .dataCleared)
    }

    private func buildEscapeHatch(openedAfterIdle: Bool) -> EscapeHatchModel? {
        guard openedAfterIdle else { return nil }
        return escapeHatchModelBuilder.makeAfterIdleHatch(router: self)
    }

    func restoreEscapeHatchOnKeptNewTabPage(isFirstForeground: Bool, timeAwayMs: Int?) -> Bool {
        guard presentedViewController == nil || presentedViewController?.isBeingDismissed == true,
              let page = newTabPageViewController,
              let currentTab = tabManager.currentTabsModel.currentTab,
              let hatch = escapeHatchModelBuilder.makeAfterIdleHatchForKeptNewTabPage(isFirstForeground: isFirstForeground, router: self) else {
            return false
        }
        noteNewTabPageReturn(timeAwayMs: timeAwayMs)
        currentTab.openedAfterIdle = true
        homePageConfiguration.prepareForNTP(openedAfterIdle: true)
        page.setEscapeHatch(hatch)
        currentNTPEscapeHatch = hatch
        configureUnifiedInputEscapeHatch(hatch)
        isAfterIdlePresentationPending = true
        // Replacing the initial shown callback must retain its pixels if App Lock still hides the page.
        let recordsNewTabPixels = !newTabPagePresentation.hasPresentedPage
        newTabPagePresentation.schedule(for: page, shown: { [weak self, weak currentTab] in
            guard let self, currentTab === tabManager.currentTabsModel.currentTab else { return }
            if recordsNewTabPixels {
                fireNewTabPixels()
            }
            fireNTPShownInstrumentation(openedAfterIdle: true, hatch: hatch, focused: isInputFocused)
        })
        return true
    }

    func noteNewTabPageReturn(timeAwayMs: Int?) {
        newTabPageReturnTimeAwayMs = timeAwayMs
        hasNotedNewTabPageReturn = true
    }

    /// A cancelled unlock can leave the prepared card on the page for the next return.
    func resumePendingAfterIdlePresentation(timeAwayMs: Int?) -> Bool {
        guard isAfterIdlePresentationPending else { return false }
        noteNewTabPageReturn(timeAwayMs: timeAwayMs)
        recordPendingNewTabPagePresentationIfVisible()
        return true
    }

    /// A launch action left the drawn after-idle page in place: report it as an ordinary New Tab Page once seen.
    func releaseHeldNewTabPage() {
        guard isAfterIdlePresentationPending, let page = newTabPageViewController else { return }
        isAfterIdlePresentationPending = false
        if let tabModel = tabManager.currentTabsModel.currentTab, tabModel.openedAfterIdle {
            tabModel.openedAfterIdle = false
            // Saved like the attach saves it, so a relaunch doesn't restore the tab as after-idle.
            tabManager.save()
        }
        clearEscapeHatch()
        newTabPagePresentation.schedule(for: page, shown: { [weak self] in
            guard let self else { return }
            fireNewTabPixels()
            fireNTPShownInstrumentation(openedAfterIdle: false, hatch: nil, focused: isInputFocused)
        })
    }

    func recordPendingNewTabPagePresentationIfVisible() {
        newTabPagePresentation.recordIfVisible()
    }

    private func reportNewTabPageArrivalFocusIfNeeded(for page: (any NewTabPage)?) {
        recordPendingNewTabPagePresentationIfVisible()
        guard let page, newTabPageViewController === page, isInputFocused else { return }
        newTabPageSessionInstrumentation.keyboardRaisedOnArrival()
    }

    func scheduleNewTabPageForegroundVisit(for page: any NewTabPage) {
        newTabPagePresentation.schedule(for: page, visit: { [weak self] in
            self?.startNewTabPageSessionInstrumentation(trigger: .appOpen)
        })
    }

    private var isChatPathCompletionPending: Bool {
        daxDialogsManager.chatPathPhase == .trackerToEOJ && aiChatSettings.isAIChatEnabled
    }

    /// Suppress the keyboard on a New Tab Page when an NTP onboarding dialog is about to appear:
    /// viewDidAppear shows the dialog after the page attaches, and an editing state created first
    /// would immediately cover it.
    /// Also suppress when the chat-path completion dialog (presentChatPathOnboardingCompletionIfNeeded)
    /// is scheduled to fire: it drives its own beginEditing, and a premature activation
    /// causes the Dax logo to blink (disappear–reappear) before the completion dialog shows.
    private var isNewTabPageKeyboardBlockedByDialog: Bool {
        daxDialogsManager.subscriptionPromotionPending || isChatPathCompletionPending
    }

    /// Contextual onboarding keeps the keyboard hidden over its dialogs.
    /// The Add Favorite flow borrows those dialogs but isn't onboarding.
    private var isNewTabPageKeyboardHeldForOnboarding: Bool {
        daxDialogsManager.isStillOnboarding() && !daxDialogsManager.isAddFavoriteFlow
    }

    fileprivate func attachHomeScreen(isNewTab: Bool = false,
                                      allowingKeyboard: Bool = false,
                                      previousTab: TabViewController? = nil,
                                      openedAfterIdle: Bool = false,
                                      startsNewTabPageSessionVisit: Bool = true,
                                      sessionTrigger: NewTabPageSessionWideEventData.Trigger = .appOpen,
                                      inputMode: TextEntryMode? = nil) {
        reportDuckAISessionCurrentTab()
        guard !autoClearInProgress else { return }
        interruptToolbarRevealAttempt()

        if tabManager.currentTabsModel.tabs.isEmpty && tabManager.currentTabsModel.allowsEmpty {
            showTabSwitcher()
            return
        }

        // Normal mode should always have a current tab, but `bulkRemoveTabs` leaves the model empty until
        // the tab switcher inserts a replacement in its delete animation's completion. Backgrounding or a
        // late `webViewDidClose` from a removed tab can land in that window, so add a tab instead of crashing.
        if tabManager.currentTabsModel.currentTab == nil {
            pixelFiring?.fire(HomeScreenAttachPixel.missingCurrentTabRecovered, frequency: .dailyAndCount)
            tabManager.addHomeTab()
        }

        pageBackgroundColorObservation = nil
        siteThemeColorObservation = nil
        pageContentBackgroundColorObservation = nil
        refreshSettledFloatingGlassAppearance()

        // Reset chrome state on every NTP attach — the previous tab may have been a Duck.ai tab
        // with the AI header shown and the standard toolbar hidden. Some attach paths
        // (e.g. tab switcher long-press → newTab) don't go through `refreshControls`, so
        // without this the user lands on NTP with no visible bars.
        viewCoordinator.hideAITabChrome()
        reconcileToolbarVisibilityForCurrentTab()
        refreshMenuAlertState(animated: false)

        viewCoordinator.moveAddressBarToPosition(appSettings.currentAddressBarPosition)
        refreshViewsBasedOnAddressBarPosition(appSettings.currentAddressBarPosition)

        viewCoordinator.logoContainer.isHidden = false
        findInPageView?.isHidden = true
        chromeManager.detach()
        chromeManager.reset(animated: false)

        currentTab?.dismiss()
        removeHomeScreen()

        // Access the tab model directly as we don't want to create a new tab controller here
        guard let tabModel = tabManager.currentTabsModel.currentTab else {
            assertionFailure("No current tab after recovery")
            return
        }
        // Focus remembered for a swipe back is stale once the page is attached by any other arrival.
        tabModel.wasInputFocusedBeforeTabSwitch = false

        let hatch = buildEscapeHatch(openedAfterIdle: openedAfterIdle)
        if !tabModel.fireTab {
            homePageConfiguration.prepareForNTP(openedAfterIdle: hatch != nil)
        }
        
        let shouldSaveTabs = tabModel.viewed == false || tabModel.openedAfterIdle != openedAfterIdle

        // Attaching HomeScreen means it's going to be displayed immediately.
        // This value gets updated on didAppear so after we leave this function so **after** `refreshControls` is done already, which leads to dot being visible on tab switcher icon on newly opened tab page.
        tabModel.viewed = true
        tabModel.openedAfterIdle = openedAfterIdle
        if shouldSaveTabs {
            tabManager.save()
        }

        let newTabDaxDialogFactory = NewTabDaxDialogFactory(delegate: self, daxDialogsFlowCoordinator: daxDialogsManager, onboardingPixelReporter: contextualOnboardingPixelReporter)

        let chatPathCompletionPending = isChatPathCompletionPending
        // Keep the UI decision separate from reporting whether the input accepted focus.
        let willBeginEditing = isNewTab && allowingKeyboard && KeyboardSettings().onNewTab && !isNewTabPageKeyboardBlockedByDialog
            && !isNewTabPageKeyboardHeldForOnboarding

        let controller = newTabPageControllerStore.page(for: tabModel,
                                                        isNewTab: isNewTab,
                                                        daxDialogFactory: newTabDaxDialogFactory)

        controller.delegate = self
        controller.chromeDelegate = self

        newTabPageViewController = controller
        if let inputMode {
            // The page's input starts in the requested mode, before anything renders the input.
            redesignedNewTabPage?.selectedInputMode = inputMode
        }
        updateCompactToolbarForNewTabPage()

        controller.setEscapeHatch(hatch)
        controller.setChromeLayoutContext(isBorderSuppressed: isInMinimalChromeLayout)
        currentNTPEscapeHatch = hatch

        configureUnifiedInputEscapeHatch(hatch)

        // Suppress the NTP before it enters the view hierarchy so the Dax logo can't flash
        // on the one frame between addToContentContainer and the async alpha-0 set inside
        // presentChatPathOnboardingCompletionIfNeeded. Restored by NewTabPageOnboardingCoordinator
        // on every dismissal path.
        if daxDialogsManager.chatPathPhase == .trackerToEOJ && aiChatSettings.isAIChatEnabled {
            controller.view.alpha = 0
        }

        (controller as? RedesignedNewTabPageViewController)?.prepareForEntranceAnimation(
            if: isNewTab && !willBeginEditing && !chatPathCompletionPending)

        addToContentContainer(controller: controller)
        viewCoordinator.logoContainer.isHidden = true
        refreshUnifiedToggleInputPlacement()
        updateAddressBarSuppressionForNewTabPage()
        adjustNewTabPageSafeAreaInsets(for: appSettings.currentAddressBarPosition)

        // This has to happen after the new tab controller is created so that it knows to set the buttons correctly
        // ie remove back/forward and show bookmarks/passwords
        // but also before any other UI updates so that data from the old tab doesn't find its way into the new one
        refreshControls()
        updateScrollInteractionIfNeeded()
        toolbarRevealTipPresenter.dismissMenuButtonTip()
        presentContextualOnboardingDialogIfNeeded()

        if willBeginEditing,
           let switcher = tabSwitcherController, presentedViewController === switcher, switcher.isBeingDismissed,
           let defaultOmniBar = omniBar as? DefaultOmniBarViewController {
            let requestID = appOpenKeyboardRequestID
            let tabID = tabModel.uid
            let isRequestValid = { [weak self, weak controller, weak switcher] in
                guard let self, let controller else { return false }
                let isDismissingOriginalSwitcher = switcher?.isBeingDismissed == true && presentedViewController === switcher
                return appOpenKeyboardRequestID == requestID && isAppOpenKeyboardWindowVisible
                    && tabManager.currentTabsModel.currentTab?.uid == tabID && newTabPageViewController === controller
                    && KeyboardSettings().onNewTab && !isNewTabPageKeyboardBlockedByDialog
                    && !isNewTabPageKeyboardHeldForOnboarding
                    && !daxDialogsManager.isShowingContextualOnboardingDialog
                    && (presentedViewController == nil || isDismissingOriginalSwitcher)
            }
            let wasPresentingDirectly = isPresentingNewTabInputDirectly
            isPresentingNewTabInputDirectly = controller.hasInlineSearchInput
            defer { isPresentingNewTabInputDirectly = wasPresentingDirectly }
            defaultOmniBar.beginEditingOnNewTabPageAppOpen(isRequestValid: isRequestValid) { _ in }
        }

        scheduleAttachedNewTabPagePresentation(for: controller, trigger: sessionTrigger,
                                               startsVisit: startsNewTabPageSessionVisit,
                                               openedAfterIdle: openedAfterIdle, hatch: hatch,
                                               willBeginEditing: willBeginEditing)

        syncService.scheduler.requestSyncImmediately()
    }

    private func scheduleAttachedNewTabPagePresentation(for controller: any NewTabPage,
                                                        trigger: NewTabPageSessionWideEventData.Trigger,
                                                        startsVisit: Bool, openedAfterIdle: Bool,
                                                        hatch: EscapeHatchModel?, willBeginEditing: Bool) {
        let isAfterFire = isAttachingNewTabPageAfterFire
        let requestID = appOpenKeyboardRequestID
        let recordsShown = presentedViewController == nil || presentedViewController !== tabSwitcherController
            || presentedViewController?.isBeingDismissed == true
        isAfterIdlePresentationPending = recordsShown && openedAfterIdle
        newTabPagePresentation.schedule(for: controller, visit: startsVisit ? { [weak self] in
            guard let self else { return }
            isAttachingNewTabPageAfterFire = false
            startNewTabPageSessionInstrumentation(trigger: isAfterFire ? .newTabOpenedAfterFire : trigger)
        } : nil, shown: recordsShown ? { [weak self] in
            guard let self else { return }
            fireNewTabPixels()
            fireNTPShownInstrumentation(openedAfterIdle: openedAfterIdle, hatch: hatch, focused: isInputFocused)
        } : nil, focus: willBeginEditing ? { [weak self] in
            guard let self, appOpenKeyboardRequestID == requestID, KeyboardSettings().onNewTab,
                  !isNewTabPageKeyboardBlockedByDialog else { return }
            // Pages opened after idle defer their keyboard to the launch handling, which records the post-idle arrival.
            showKeyboardIfAllowed { _ in }
        } : nil)
    }

    private func configureUnifiedInputEscapeHatch(_ hatch: EscapeHatchModel?) {
        guard let hatch else {
            clearEscapeHatch()
            return
        }
        unifiedToggleInputCoordinator?.setEscapeHatch(hatch)
    }

    private func fireNTPShownInstrumentation(openedAfterIdle: Bool, hatch: EscapeHatchModel?, focused: Bool) {
        isAfterIdlePresentationPending = false
        ntpAfterIdleInstrumentation.ntpShown(afterIdle: openedAfterIdle)
        // Fire the card impression once per presentation here (not from the card's onAppear): the same hatch
        // model is mounted in several hosts — NTP, suggestions, AI-chat history — so a view-level hook counts
        // once per mount.
        if hatch?.isReturnToTabCardVisible == true {
            ntpAfterIdleInstrumentation.escapeHatchShown()
        }
        if openedAfterIdle {
            postIdleSessionInstrumentation.noteReturn(timeAwayMs: newTabPageReturnTimeAwayMs)
            postIdleSessionInstrumentation.sessionStarted(landedOn: .ntp, afterIdleSurface: .ntp, focused: focused,
                                                          toggleEnabled: isReturnSessionToggleEnabled,
                                                          togglePosition: returnSessionTogglePosition(focused: focused))
        }
    }

    /// Opens a New Tab Page visit for the Starting Experience Success Rate wide event.
    func startNewTabPageSessionInstrumentation(trigger: NewTabPageSessionWideEventData.Trigger) {
        // The page can appear before startup onboarding covers it. Dismissal schedules a fresh visit.
        guard !isStartupOnboardingPending else { return }

        // A sample belongs to the visit the user left, so a fresh visit never inherits one: the
        // trip to the VPN screen it was taken for ended without coming back here.
        vpnConnectedWhenLeavingNewTabPage = nil
        newTabPageSessionInstrumentation.visitStarted(
            trigger: trigger,
            launchKeyboardMode: isInputFocused ? .up : .down,
            toggleEnabled: aiChatSettings.isAIChatSearchInputUserSettingsEnabled,
            // The page on screen decides, because fire tabs and fallbacks keep the current design with the flag on.
            redesignEnabled: newTabPageViewController is RedesignedNewTabPageViewController
        )
    }

    func fireNewTabPixels() {
        PixelKit.fire(Pixel.Event.homeScreenShown, options: .parameters([:]))
        productSurfaceTelemetry.newTabPageUsed()
        let favoritesCount = favoritesViewModel.favorites.count
        let bucket = HomePageDisplayDailyPixelBucket(favoritesCount: favoritesCount)
        PixelKit.fire(Pixel.Event.newTabPageDisplayedDaily, frequency: .legacyDailyNoSuffix, options: .parameters([
            "FavoriteCount": bucket.value,
            PixelParameters.browsingMode: tabManager.currentBrowsingMode.pixelParamValue
        ]))
    }

    fileprivate func removeHomeScreen() {
        retractStagedNewTabPageFocusAndCancelPendingAppOpenKeyboard()
        newTabPagePresentation.cancel()
        isAfterIdlePresentationPending = false
        let hadInlineSearchInput = newTabPageViewController?.hasInlineSearchInput == true
        if hadInlineSearchInput {
            releaseAnyBottomInputHold()
            placeUnifiedToggleInputInChrome()
        }
        newTabPageViewController?.willMove(toParent: nil)
        newTabPageViewController?.dismiss()
        newTabPageViewController = nil
        updateCompactToolbarForNewTabPage()
        isAddressBarHandOffInProgress = false
        clearEscapeHatch()
        updateAddressBarSuppressionForNewTabPage()
        remoteMessageImpressionReporter.reset()
        // Restore the destination's chrome only when leaving a page that overrode it.
        if hadInlineSearchInput, isInMinimalChromeLayout != isMinimalChromeMode() {
            applyWidth()
        }
    }

    @IBAction func onFirePressed() {
        performFirePressed(prefersSheet: false)
    }

    func performFirePressed(prefersSheet: Bool) {
        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self] in
            self?.presentFireConfirmation(prefersSheet: prefersSheet)
        }
    }

    private func presentFireConfirmation(prefersSheet: Bool) {
        recordNewTabPageSessionAction(.tapFireButton)
        let wasContextualFireOnboardingDialogVisible = daxDialogsManager.isShowingFireDialog

        func showFireConfirmation() {
            let presenter = FireConfirmationPresenter()
            let source = fireConfirmationSource()
            presenter.presentFireConfirmation(
                on: self,
                attachPopoverTo: source,
                prefersSheet: prefersSheet,
                tabViewModel: tabManager.viewModelForCurrentTab(),
                pixelSource: .browsing,
                fireContext: .default(daxDialogsManager: daxDialogsManager),
                isSingleTab: tabManager.currentTabsModel.count == 1,
                browsingMode: tabManager.currentBrowsingMode,
                hasDuckAIChats: hasDuckAIChats,
                onConfirm: { [weak self] fireRequest in
                    guard let self else { return }
                    if wasContextualFireOnboardingDialogVisible {
                        contextualOnboardingPixelReporter.measureFireButtonOnboardingDeleteConfirmed()
                    }
                    // The EOJ Try AI dialog must appear with the keyboard down.
                    let suppressPostFireKeyboard = wasContextualFireOnboardingDialogVisible && onboardingCompletionDialogDecider.shouldPresentTryAIDialog
                    forgetAllWithAnimation(request: fireRequest, suppressPostFireKeyboard: suppressPostFireKeyboard)
                },
                onCancel: { [weak self] in
                    guard let self else { return }
                    if wasContextualFireOnboardingDialogVisible {
                        contextualOnboardingPixelReporter.measureFireButtonOnboardingDismissButtonTapped()
                    }
                },
                onOpenSettings: { [weak self] in
                    self?.segueToSettingsDataClearing()
                }
            )
        }

        let browsingModeParam = [PixelParameters.browsingMode: tabManager.currentBrowsingMode.pixelParamValue]
        PixelKit.fire(Pixel.Event.forgetAllPressedBrowsing, options: .parameters(browsingModeParam))
        PixelKit.fire(Pixel.Event.forgetAllPressedBrowsingDaily, frequency: .legacyDailyNoSuffix, options: .parameters(browsingModeParam))

        performActionIfAITab { PixelKit.fire(Pixel.Event.aiChatFireButtonTapped, frequency: .dailyAndCount) }

        hideNotificationBarIfBrokenSitePromptShown()
        wakeLazyFireButtonAnimator()

        let isDuckAIFireOnboardingFlow = duckAIFireOnboardingFlow.state == .awaitingFirstResponse ||
            duckAIFireOnboardingFlow.state == .active
        // Keep the fire onboarding dialog visible until the burn action is confirmed.
        if !isDuckAIFireOnboardingFlow {
            currentTab?.dismissContextualDaxFireDialog()
        }
        ViewHighlighter.hideAll()

        if isDuckAIFireOnboardingFlow {
            // During the Duck.ai fire onboarding: single "Delete This Chat" action only,
            // whether the contextual dialog has already appeared or is still pending.
            contextualOnboardingPixelReporter.measureDuckAIFireButtonCTAAction()
            presentDuckAIFireConfirmation()
            performCancel()
            return
        }

        showFireConfirmation()

        performCancel()
    }

    /// The visible Fire button to anchor the confirmation popover to: the tab bar's on iPad, otherwise the toolbar's.
    func fireConfirmationSource() -> UIView {
        let tabsBarFireButton = viewCoordinator.tabBarContainer.isHidden ? nil : tabsBarController?.fireButton
        return tabsBarFireButton ?? findFireButton() ?? viewCoordinator.toolbar
    }

    @objc func onPasswordsPressed() {
        recordNewTabPageSessionAction(.tapPasswordsToolbarItem)
        recordNewTabPageSessionDeparture()
        launchAutofillLogins(source: .newTabPageToolbar)
    }

    private func wakeLazyFireButtonAnimator() {
        DispatchQueue.main.async {
            _ = self.fireButtonAnimator
        }
    }

    @IBAction func onBackPressed() {
        PixelKit.fire(Pixel.Event.tabBarBackPressed)
        performCancel()
        hideSuggestionTray()
        hideNotificationBarIfBrokenSitePromptShown()
        goBackIncludingHomeButtonHistory()
    }

    @IBAction func onForwardPressed() {
        PixelKit.fire(Pixel.Event.tabBarForwardPressed)
        performCancel()
        hideSuggestionTray()
        hideNotificationBarIfBrokenSitePromptShown()
        goForwardIncludingHomeButtonHistory()
    }

    func goBackIncludingHomeButtonHistory() {
        guard newTabPageViewController == nil else {
            if restorePageFromHomeButtonHistory(goingBack: true) {
                endNewTabPageSessionWithBackButton()
            }
            return
        }
        recordDuckAISessionPendingExit(.backOrClose)
        if canGoBackInHomeButtonHistory {
            showNewTabPageFromHomeButtonHistory(goingBack: true)
        } else {
            currentTab?.goBack()
        }
    }

    func goForwardIncludingHomeButtonHistory() {
        guard newTabPageViewController == nil else {
            if restorePageFromHomeButtonHistory(goingBack: false) {
                endNewTabPageSessionWithForwardButton()
            }
            return
        }
        if canGoForwardInHomeButtonHistory {
            showNewTabPageFromHomeButtonHistory(goingBack: false)
        } else {
            currentTab?.goForward()
        }
    }

    /// Whether back leads to an entry added by the Home button: from the New Tab Page, or from the start of a page's own history.
    var canGoBackInHomeButtonHistory: Bool {
        guard let tab = tabManager.currentTabsModel.currentTab, tab.homeButtonHistory.canGoBack else { return false }
        guard newTabPageViewController == nil else { return true }
        guard let controller = currentTab else { return false }
        return !controller.webView.canGoBack
    }

    /// Whether forward leads to an entry added by the Home button: from the New Tab Page, or from the end of a page's own history.
    var canGoForwardInHomeButtonHistory: Bool {
        guard let tab = tabManager.currentTabsModel.currentTab, tab.homeButtonHistory.canGoForward else { return false }
        guard newTabPageViewController == nil else { return true }
        guard let controller = currentTab, !controller.webView.canGoForward else { return false }
        return tab.homeButtonHistory.canGoForward(fromPageEndingAt: controller.webView.backForwardList.lastItemPosition)
    }

    private func restorePageFromHomeButtonHistory(goingBack: Bool) -> Bool {
        guard let tab = tabManager.currentTabsModel.currentTab else { return false }
        let entry = goingBack ? tab.homeButtonHistory.goBack(leaving: .newTabPage) : tab.homeButtonHistory.goForward(leaving: .newTabPage)
        guard let page = entry?.page else { return false }
        tabManager.restorePage(page, in: tab)
        updateCurrentTab()
        return true
    }

    private func showNewTabPageFromHomeButtonHistory(goingBack: Bool) {
        guard let tab = tabManager.currentTabsModel.currentTab, let controller = currentTab else { return }
        // Navigating within the page since it was entered invalidates the entries that followed it.
        tab.homeButtonHistory.dropForwardEntries(unlessPageEndsAt: controller.webView.backForwardList.lastItemPosition)
        guard let page = tabManager.replacePageWithNewTabPage(in: tab) else { return }
        if goingBack {
            tab.homeButtonHistory.goBack(leaving: .page(page))
        } else {
            tab.homeButtonHistory.goForward(leaving: .page(page))
        }
        showNewTabPageInCurrentTab()
    }

    private func showNewTabPageInCurrentTab() {
        attachHomeScreen(sessionTrigger: .newTabOpened)
        themeColorManager.updateThemeColor()
        refreshTabBar()
        showBars()
    }
    
    func onForeground() {
        lastForegroundEntryDate = Date()
        reportDuckAISessionCurrentTab()

        fireExperimentalAddressBarPixel()
        fireIPadToggleStateOnAppOpenPixel()
        fireContextualAutoAttachPixel()
        fireAIChatIsEnabledPixel()
        fireKeyboardSettingsPixels()
        fireTemporaryTelemetryPixels()
        idleReturnTabCountInstrumentation.recordAppForeground(
            tabs: tabManager.allTabsModel.tabs,
            browsingMode: tabManager.currentBrowsingMode.pixelParamValue)
        skipSERPFlow = true

        /// Dismiss any keyboard restored by WKWebView when returning to foreground
        /// with the tab switcher visible. The tab switcher uses .overCurrentContext so
        /// the WKWebView remains in the hierarchy and its web process can restore focus
        /// on a text input, causing the keyboard to appear on top of the tab switcher.
        /// https://app.asana.com/1/137249556945/project/414709148257752/task/1213823670012997?focus=true
        if tabSwitcherController != nil {
            currentTab?.webView.resignFirstResponder()
        }

        // Show Fire Pulse only if Privacy button pulse should not be shown. In control group onboarding `shouldShowPrivacyButtonPulse` is always false.
        if daxDialogsManager.shouldShowFireButtonPulse && !daxDialogsManager.shouldShowPrivacyButtonPulse {
            showFireButtonPulse()
        }
    }

    /// Forces a viewport-size IPC to the WebContent process after foreground. Works around a
    /// WKWebView bug where iOS's iPad multitasking snapshot cycle can leave the page stuck on a
    /// stale `window.outerWidth` / `innerHeight`, breaking `vh`/`vw`-based layouts.
    /// https://app.asana.com/1/137249556945/project/1201011656765697/task/1214469654462812?focus=true
    private func refreshCurrentWebViewViewportAfterForeground() {
        guard let webView = currentTab?.webView else { return }
        let originalFrame = webView.frame
        guard originalFrame.width > 0, originalFrame.height > 1 else { return }

        var nudged = originalFrame
        nudged.size.height -= 1
        webView.frame = nudged

        DispatchQueue.main.async { [weak webView] in
            webView?.frame = originalFrame
        }
    }

    private func fireTemporaryTelemetryPixels() {
        // Sent as individual pixels to avoid creating parameter combinations that can identify users
        let fireButtonAnim = appSettings.currentFireButtonAnimation.rawValue
        PixelKit.fire(Pixel.Event.temporaryTelemetrySettingsClearDataAnimation(animation: fireButtonAnim), frequency: .legacyDailyNoSuffix)

        let customizationState = mobileCustomization.state
        let addressBarButton = customizationState.currentAddressBarButton.rawValue
        PixelKit.fire(Pixel.Event.temporaryTelemetrySettingsCustomizedAddressBarButton(button: addressBarButton), frequency: .legacyDailyNoSuffix)

        let toolbarButton = customizationState.currentToolbarButton.rawValue
        PixelKit.fire(Pixel.Event.temporaryTelemetrySettingsCustomizedToolbarButton(button: toolbarButton), frequency: .legacyDailyNoSuffix)
    }

    /// Represents the policy for reusing existing tabs for a query or URL being opened.
    enum ExistingTabReusePolicy: Equatable {
        /// Reuse any existing tab that matches the URL or is a New Tab Page.
        case any
        /// Reuse a specific tab identified by its ID.
        case tabWithId(String)
    }

    /// Loads a search query in a new tab, with an option to reuse an existing tab.
    ///
    /// - Parameters:
    ///   - query: The search query to be loaded.
    ///   - reuseExisting: The policy for reusing an existing tab. Defaults to `none`, meaning no reuse.
    /// - Parameter forceSearchQuery: Search for `query` even when it looks like a URL. Callers acting on
    ///   an explicit "search for this" choice should pass true, or a URL-shaped input navigates instead.
    func loadQueryInNewTab(_ query: String,
                           reuseExisting: ExistingTabReusePolicy? = .none,
                           fromExternalLink: Bool = false,
                           forceSearchQuery: Bool = false,
                           entrance: NewTabEntrance = .grows) {
        dismissOmniBar()
        guard let url = URL.makeSearchURL(query: query, forceSearchQuery: forceSearchQuery) else {
            Logger.lifecycle.error("Couldn't form URL for query: \(query, privacy: .public)")
            return
        }

        loadUrlInNewTab(url, reuseExisting: reuseExisting, inheritedAttribution: nil, fromExternalLink: fromExternalLink, entrance: entrance)
    }

    private func loadDroppedURLInNewTab(_ url: URL) {
        recordUserOpenedTab()
        let entrySource = reportDuckAIDirectNavigation(to: url, via: .drop, opensNewTab: true)
        loadUrlInNewTab(url, inheritedAttribution: nil, completion: stampingDuckAIEntrySource(entrySource, then: nil))
    }

    /// A link another app asked the browser to open.
    func loadExternalLinkInNewTab(_ url: URL) {
        guard url.isDuckAIURL else {
            loadUrlInNewTab(url, reuseExisting: .any, inheritedAttribution: nil, fromExternalLink: true, entrance: .fromOutsideTheApp)
            return
        }
        // Mirrors the reuse order in `loadUrlInNewTab`: a tab already on the URL is only selected, nothing loads.
        let reusesOpenTab = tabManager.first(withUrl: url) != nil
        let opensNewTab = !reusesOpenTab && tabManager.firstHomeTab() == nil
        let entrySource = reportDuckAIDirectNavigation(to: url, via: .external, opensNewTab: opensNewTab)
        loadUrlInNewTab(url, reuseExisting: .any, inheritedAttribution: nil, fromExternalLink: true, entrance: .fromOutsideTheApp,
                        completion: reusesOpenTab ? nil : stampingDuckAIEntrySource(entrySource, then: nil))
    }

    /// Load URL in a new tab, with option to reuse an existing tab.
    ///
    /// - Note: New user-initiated entry paths should route through `loadUrlRespectingAIBoundary` first so the Duck.ai ↔ web boundary rule is honored. Direct callers must justify the bypass.
    ///
    /// - Parameters:
    ///   - url: The URL to be loaded.
    ///   - reuseExisting: The policy for reusing an existing tab. Defaults to `none`, meaning no reuse.
    ///   - inheritedAttribution: The attribution state to be inherited from a parent tab, if any.
    ///   - fromExternalLink: A flag indicating if the URL is from an external link. Defaults to `false`.
    ///   - voiceMode: When true, marks the new tab as opened from voice search.
    ///   - entrance: How a new tab comes into view; it grows in unless the caller names why not.
    ///   - completion: Optional closure run once the new/selected tab is in place. When `clearInProgress`
    ///     is true at call time, this fires only after the data clear completes (via `postClear`).
    ///     Timing relative to UI refresh differs by exit path: the URL-reuse branch fires this before
    ///     `refreshOmniBar`/tab-bar refresh; all other branches fire it after. Callers should not rely
    ///     on chrome state being settled inside the closure.
    func loadUrlInNewTab(_ url: URL,
                         reuseExisting: ExistingTabReusePolicy? = .none,
                         inheritedAttribution: AdClickAttributionLogic.State?,
                         fromExternalLink: Bool = false,
                         voiceMode: Bool = false,
                         entrance: NewTabEntrance = .grows,
                         completion: ((Tab) -> Void)? = nil) {
        let request = NewTabURLRequest(url: url, reuseExisting: reuseExisting, inheritedAttribution: inheritedAttribution,
                                       fromExternalLink: fromExternalLink, voiceMode: voiceMode, completion: completion)
        guard !clearInProgress else {
            // Lands once the data clear ends, without growing in over the cleared page.
            deferUntilDataClearEnds { [weak self] in self?.showTab(for: request) { $0() } }
            return
        }
        let raisesKeyboard = url.isDuckAIURL && !voiceMode
        // Only a tab that is built waits for the keyboard; switching to an existing one happens at once.
        showTab(for: request) { [weak self] build in
            self?.newTabTransitions.whenReadyToOpen(entrance: entrance, raisesKeyboard: raisesKeyboard) {
                self?.newTabTransitions.open(entrance: entrance, raisesKeyboard: raisesKeyboard, build)
            }
        }
    }

    /// One transition over steps that end in `loadUrlInNewTab`. During a data clear that load waits for it,
    /// so there is nothing to grow yet.
    private func openTabLoadingURL(_ url: URL, _ steps: @escaping () -> Void) {
        guard !clearInProgress else { return steps() }
        newTabTransitions.whenReadyToOpen(raisesKeyboard: url.isDuckAIURL) { [weak self] in
            self?.newTabTransitions.open(raisesKeyboard: url.isDuckAIURL, steps)
        }
    }

    /// Switches to a tab `request` may reuse, or builds the tab through `present`.
    private func showTab(for request: NewTabURLRequest, present: (@escaping () -> Void) -> Void) {
        allowContentUnderflow = false
        viewCoordinator.navigationBarContainer.alpha = 1
        loadViewIfNeeded()

        if case .tabWithId(let id) = request.reuseExisting, let existing = tabManager.first(withId: id) {
            selectTab(existing)
            finishShowingTab(existing, completion: request.completion)
        } else if request.reuseExisting != .none, let existing = tabManager.first(withUrl: request.url) {
            selectTab(existing)
            request.completion?(existing)
        } else {
            present { [weak self] in self?.buildTab(for: request) }
        }
    }

    private func buildTab(for request: NewTabURLRequest) {
        let tab = reusedNewTabPage(for: request)
            ?? addTab(url: request.url, inheritedAttribution: request.inheritedAttribution,
                      fromExternalLink: request.fromExternalLink, voiceMode: request.voiceMode)
        finishShowingTab(tab, completion: request.completion)
    }

    /// A New Tab Page the request may load into instead of adding a tab.
    private func reusedNewTabPage(for request: NewTabURLRequest) -> Tab? {
        guard request.reuseExisting != .none, let existing = tabManager.firstHomeTab() else { return nil }
        if autoClearInProgress {
            autoClearShouldRefreshUIAfterClear = false
        }
        tabManager.select(existing, dismissCurrent: false)
        loadUrl(request.url, fromExternalLink: request.fromExternalLink)
        return existing
    }

    private func finishShowingTab(_ tab: Tab, completion: ((Tab) -> Void)?) {
        refreshOmniBar()
        refreshTabIcon()
        refreshControls()
        tabsBarController?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        completion?(tab)
    }

    /// Chains after any work already waiting, so back-to-back requests during one clear all run.
    private func deferUntilDataClearEnds(_ work: @escaping () -> Void) {
        let previous = postClear
        postClear = {
            previous?()
            work()
        }
    }

    func enterSearch() {
        if presentedViewController == nil {
            showBars()
            viewCoordinator.omniBar.beginEditing(animated: true)
        }
    }

    /// The keyboard rule for the tab the app opens onto.
    func showKeyboardOnAppOpenIfAllowed(completion: @escaping (Bool) -> Void) {
        showKeyboardIfAllowed { [weak self] didShowKeyboard in
            if didShowKeyboard, let self {
                postIdleSessionInstrumentation.keyboardRaisedOnArrival(togglePosition: returnSessionTogglePosition(focused: true))
            }
            completion(didShowKeyboard)
        }
    }

    /// In-app landings call this directly: the post-idle session's `focused` value belongs to the app open.
    private func showKeyboardIfAllowed(restoringInputFocus: Bool = false, completion: @escaping (Bool) -> Void) {
        recordPendingNewTabPagePresentationIfVisible()
        let onNewTabPage = tabManager.currentTabsModel.currentTab?.isHomeTab == true
        let requestID = appOpenKeyboardRequestID
        let tabID = tabManager.currentTabsModel.currentTab?.uid
        let isRequestValid = { [weak self] in
            self?.isAppOpenKeyboardRequestValid(requestID, tabID: tabID, onNewTabPage: onNewTabPage,
                                                restoringInputFocus: restoringInputFocus) == true
        }
        guard isRequestValid() else {
            retractStagedNewTabPageFocus()
            completion(false)
            return
        }
        let focusCompleted: (Bool) -> Void = { [weak self] didFocus in
            guard let self, didFocus, isRequestValid() else {
                self?.retractStagedNewTabPageFocus()
                completion(false)
                return
            }
            hasStagedNewTabPageFocus = false
            if onNewTabPage {
                newTabPageFocusedByAppOpenRequestID = requestID
            }
            recomputeNavigationBarContainerHeightIfNeeded()
            reportNewTabPageArrivalFocusIfNeeded(for: onNewTabPage ? newTabPageViewController : nil)
            completion(true)
        }
        if onNewTabPage, let defaultOmniBar = viewCoordinator.omniBar as? DefaultOmniBarViewController {
            if unifiedToggleInputCoordinator?.isOmnibarSession != true {
                showBars()
            }
            defaultOmniBar.beginEditingOnNewTabPageAppOpen(isRequestValid: isRequestValid, completion: focusCompleted)
        } else {
            enterSearchAutomatically(completion: focusCompleted)
        }
    }

    private func isAppOpenKeyboardRequestValid(_ requestID: UUID, tabID: String?, onNewTabPage: Bool,
                                               restoringInputFocus: Bool) -> Bool {
        guard appOpenKeyboardRequestID == requestID,
              isAppOpenKeyboardWindowVisible, presentedViewController == nil,
              tabManager.currentTabsModel.currentTab?.uid == tabID,
              (tabManager.currentTabsModel.currentTab?.isHomeTab == true) == onNewTabPage,
              (restoringInputFocus && onNewTabPage)
                || NewTabPageKeyboardPolicy().showsKeyboardOnAppOpen(onNewTabPage: onNewTabPage) else { return false }
        // The last onboarding dialog marks itself seen on appearance, so also check whether it is visible.
        return !onNewTabPage || (!isNewTabPageKeyboardHeldForOnboarding && !isNewTabPageKeyboardBlockedByDialog &&
                                !daxDialogsManager.isShowingContextualOnboardingDialog)
    }

    /// An automatic keyboard arrival. The New Tab Page visit started with the keyboard down, because
    /// focus is decided a moment later, so the visit is told the keyboard came up once an input accepts focus.
    private func enterSearchAutomatically(completion: @escaping (Bool) -> Void = { _ in }) {
        let requestID = appOpenKeyboardRequestID
        let tabID = tabManager.currentTabsModel.currentTab?.uid
        let page = newTabPageViewController
        let isRequestValid = { [weak self] in
            guard let self else { return false }
            return appOpenKeyboardRequestID == requestID && isAppOpenKeyboardWindowVisible &&
                tabManager.currentTabsModel.currentTab?.uid == tabID && newTabPageViewController === page &&
                presentedViewController == nil
        }
        guard isRequestValid() else {
            completion(false)
            return
        }
        recordPendingNewTabPagePresentationIfVisible()
        let focusCompleted: (Bool) -> Void = { [weak self] didFocus in
            guard let self, didFocus, isRequestValid() else {
                completion(false)
                return
            }
            reportNewTabPageArrivalFocusIfNeeded(for: page)
            completion(true)
        }
        if let coordinator = unifiedToggleInputCoordinator, coordinator.isOmnibarSession {
            coordinator.restoreOmnibarInputOnAppOpen(isRequestValid: isRequestValid, completion: focusCompleted)
            return
        }
        isPresentingNewTabInputDirectly = hasInlineNewTabPageInput && tabManager.currentTabsModel.currentTab?.openedAfterIdle == true
        defer { isPresentingNewTabInputDirectly = false }
        showBars()
        if let defaultOmniBar = viewCoordinator.omniBar as? DefaultOmniBarViewController {
            defaultOmniBar.beginEditingAutomatically(isRequestValid: isRequestValid, completion: focusCompleted)
        } else {
            viewCoordinator.omniBar.beginEditing(animated: true)
            focusCompleted(isInputFocused)
        }
    }

    private func rememberNewTabPageInputFocusForTabSwitch() {
        guard let tab = tabManager.currentTabsModel.currentTab else { return }
        // A suspended UTI session can outlive a user dismissal, so remember only actual input focus.
        NewTabPageKeyboardPolicy().rememberInputFocusForTabSwitch(on: tab, isInputFocused: isInputFocused)
    }

    /// Shows the keyboard on the current New Tab Page after Home, tab closing, or tab selection.
    func showKeyboardOnNewTabPageIfAllowed() {
        // New Tab, onboarding and dialog rules are checked in `isAppOpenKeyboardRequestValid`.
        guard isNewTabPageVisible,
              tabManager.currentTabsModel.currentTab?.isHomeTab == true else { return }
        // A landing restores focus even if a hardware keyboard left the previous input session inactive.
        showKeyboardIfAllowed { _ in }
    }

    func loadQuery(_ query: String, via: DuckAINavigationVia? = nil, completion: ((Tab) -> Void)? = nil) {
        guard let url = URL.makeSearchURL(query: query, queryContext: currentTab?.url) else {
            Logger.general.error("Couldn't form URL for query \"\(query, privacy: .public)\" with context \"\(self.currentTab?.url?.shortDescription ?? "<nil>", privacy: .public)\"")
            return
        }
        // Make sure that once query is submitted, we don't trigger the non-SERP flow
        skipSERPFlow = false
        endNewTabPageSessionWithLoad(of: url)
        loadUrlRespectingAIBoundary(url, via: via, completion: completion)
    }

    func postIdleSubmissionReason(for query: String) -> ReturnSessionWideEventData.StatusReason {
        guard let url = URL.makeSearchURL(query: query, queryContext: currentTab?.url) else {
            return .searchSubmitted
        }
        return url.isDuckDuckGoSearch ? .searchSubmitted : .urlSubmitted
    }

    static func hasAutoSubmittedDuckAIPrompt(query: String?, autoSend: Bool, hasAttachments: Bool) -> Bool {
        AIChatOpeningPromptInfo(query: query, autoSubmit: autoSend, hasAttachments: hasAttachments).hasAutoSubmittedPrompt
    }

    func stopLoading() {
        currentTab?.stopLoading()
    }

    func loadUrl(_ url: URL, fromExternalLink: Bool = false) {
        let chatListRequest = nativeChatListRequest(for: url)
        if chatListRequest.requestsChatList {
            openIPadChatListSidebarOnNextInstall()
        }
        prepareTabForRequest {
            self.currentTab?.isOpenedForChatList = chatListRequest.requestsChatList
            self.currentTab?.load(url: chatListRequest.url)
            if fromExternalLink {
                self.currentTab?.inferredOpenerContext = .external
            }
        }
    }
    
    func executeBookmarklet(_ url: URL) {
        if url.isBookmarklet() {
            currentTab?.executeBookmarklet(url: url)
        }
    }

    private func loadBackForwardItem(_ item: WKBackForwardListItem) {
        prepareTabForRequest {
            currentTab?.load(backForwardListItem: item)
        }
    }
    
    private func prepareTabForRequest(request: () -> Void) {
        viewCoordinator.navigationBarContainer.alpha = 1
        allowContentUnderflow = false

        guard let tab = tabManager.current(createIfNeeded: true) else {
            assertionFailure("prepareTabForRequest: no current tab available")
            return
        }

        tab.tabModel.openedAfterIdle = false
        if tab.tabModel.link == nil, !tab.tabModel.homeButtonHistory.isEmpty {
            tab.tabModel.homeButtonHistory.navigate(leaving: .newTabPage)
        }
        tab.userDidRequestNavigation()
        request()
        lastActiveTabStore.recordActiveTab(uid: tab.tabModel.uid)
        dismissOmniBar()
        transitionTo(tab: tab, from: nil)
        armPendingFirstPaintCover(on: tab)
    }

    /// Swiping back shows a tab's full-screen snapshot; without one it falls back to the tab switcher thumbnail.
    private func captureForSwipeBack(_ outgoingTab: Tab?) {
        guard featureFlagger.isFeatureOn(.aiChatTabHandoffImprovements), let outgoingTab else { return }
        swipeTabsCoordinator?.updateFullScreenSnapshot(forTab: outgoingTab)
    }

    @discardableResult
    private func addTab(url: URL?, inheritedAttribution: AdClickAttributionLogic.State?, fromExternalLink: Bool = false, voiceMode: Bool = false) -> Tab {
        captureForSwipeBack(tabManager.currentTabsModel.currentTab)
        let chatListRequest = url.map(nativeChatListRequest(for:))
        if chatListRequest?.requestsChatList == true {
            openIPadChatListSidebarOnNextInstall()
        }
        let tab = tabManager.add(url: chatListRequest?.url ?? url, inheritedAttribution: inheritedAttribution)
        tab.inferredOpenerContext = .external
        tab.isVoiceModeRequested = voiceMode
        tab.isDuckAIDeepLinkSurfaceRequested = url?.isDuckAIChatProtectionOpen == true
        tab.isOpenedForChatList = chatListRequest?.requestsChatList == true

        // Mark tab as external launch if opened from external URL or shortcut
        if fromExternalLink {
            tabManager.markTabAsExternalLaunch(tab.tabModel)
            // For external launches, only the new tab should suppress tracker animations
            tabManager.setSuppressTrackerAnimationOnFirstLoad(for: tab.tabModel, shouldSuppress: true)
        }

        currentTab?.browserToolsWillLeaveScreen()
        currentTab?.aiChatContextualSheetCoordinator.tabWillLeaveScreen()
        dismissOmniBar()
        resetUnifiedToggleInputForTabTransition(to: tab)
        attachTab(tab: tab)
        return tab.tabModel
    }

    private func resetUnifiedToggleInputForTabTransition(to tab: TabViewController) {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        coordinator.setContentOverlaySuppressed(false)
        // Page swap cuts off the dismiss fade.
        coordinator.deactivateToOmnibar(animateDismiss: false)
        if !tab.isAITab {
            coordinator.hide()
            coordinator.unbind()
        }
    }

    private func transitionTo(tab: TabViewController?, from previousTab: TabViewController?) {
        cancelPendingAppOpenKeyboard()
        guard let tab else { return }
        // Re-selecting the current tab keeps its sidebar chat open.
        if previousTab !== tab {
            previousTab?.browserToolsWillLeaveScreen()
            previousTab?.aiChatContextualSheetCoordinator.tabWillLeaveScreen()
        }
        previousTab?.tabModel.openedAfterIdle = false
        dismissSystemFindNavigator(for: previousTab)
        previousTab?.dismiss()
        hideNotificationBarIfBrokenSitePromptShown()

        resetUnifiedToggleInputForTabTransition(to: tab)

        let shouldSaveTabs = tab.tabModel.viewed == false
        tab.tabModel.viewed = true
        if shouldSaveTabs {
            tabManager.save()
        }

        if tab.link == nil {
            attachHomeScreen(previousTab: previousTab,
                             startsNewTabPageSessionVisit: shouldSaveTabs || isAttachingNewTabPageAfterFire,
                             sessionTrigger: .newTabOpened)
        } else {
            attachTab(tab: tab)
        }
        themeColorManager.updateThemeColor()
        tabsBarController?.refreshStyleInPlace(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        if daxDialogsManager.shouldShowFireButtonPulse {
            showFireButtonPulse()
        }

        if #available(iOS 18.4, *) {
            if let previousTab {
                webExtensionEventsCoordinator?.didDeselectTabs([previousTab])
            }
            webExtensionEventsCoordinator?.didSelectTabs([tab])
            webExtensionEventsCoordinator?.didActivateTab(tab, previousActiveTab: previousTab)
        }
    }

    private func attachTab(tab: TabViewController) {
        interruptToolbarRevealAttempt()
        toolbarRevealTipPresenter.dismiss()
        // Navigating away from the NTP ends this page's lifetime; switching to another tab does not.
        newTabPageControllerStore.removePage(for: tab.tabModel)
        reportDuckAISessionVisibleTab(tab.tabModel)
        // The user moved on to an existing tab, so whatever New Tab Page they reach later is not the
        // page a burn landed them on.
        isAttachingNewTabPageAfterFire = false
        newTabPagePresentation.cancel()

        if hasCompletedInitialLoad {
            lastActiveTabStore.recordActiveTab(uid: tab.tabModel.uid)
        }
        // Switching tabs invalidates the per-tab iPad suggestion surfaces; drop them so the next
        // focus rebuilds fresh (avoids a stale/empty popover carried over from the previous tab).
        teardownPopoverSuggestions()
        removeHomeScreen()
        updateFindInPage()
        hideNotificationBarIfBrokenSitePromptShown()
        currentTab?.progressWorker.progressBar = nil
        currentTab?.chromeDelegate = nil

        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled, tab.isAITab {
            let color = UIColor(singleUseColor: .duckAIWebViewBackground)
            tab.applyFloatingAIChromeBackground(color)
            tab.webView.backgroundColor = color
            tab.webView.scrollView.backgroundColor = color
            tab.webView.underPageBackgroundColor = color
        }
        addToContentContainer(controller: tab)
        tab.browserToolsDidBecomeActive()

        viewCoordinator.logoContainer.isHidden = true

        tab.progressWorker.progressBar = viewCoordinator.progress
        chromeManager.attach(to: tab.webView.scrollView)
        chromeManager.reset(animated: false)
        themeColorManager.attach(to: tab)
        observePageBackgroundColor(for: tab)
        tab.chromeDelegate = self
        tab.updateWebViewBottomAnchor(for: currentBarsVisibility)
        refreshMenuAlertState(animated: false)

        if isInMinimalChromeLayout {
            tab.borderView.isBottomVisible = appSettings.currentAddressBarPosition.isBottom
        }

        refreshControls()
        updateScrollInteractionIfNeeded()
        updateToolbarMenuTip()
    }

    /// iOS 26 scroll-edge chrome interactions, tracked together so they can be torn down and
    /// reattached as a unit whenever the visible page changes (see `updateScrollInteractionIfNeeded`).
    private var scrollEdgeInteractions: [UIInteraction] = []
    private weak var duckAIScrollEdgeScrollView: UIScrollView?

    private func addToContentContainer(controller: UIViewController) {
        if displayedTab !== controller {
            displayedTab?.clearToolbarMenuTip()
            displayedTab = controller as? TabViewController
        }
        viewCoordinator.contentContainer.isHidden = false
        addChild(controller)
        // A bare web view here is a background tab's, lent for its preview; it returns itself once the capture is done.
        viewCoordinator.contentContainer.subviews.filter { !($0 is WKWebView) }.forEach { $0.removeFromSuperview() }
        viewCoordinator.contentContainer.addSubview(controller.view)

        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.frame = viewCoordinator.contentContainer.bounds
        controller.didMove(toParent: self)
    }

    func updateCurrentTab() {
        // prepopulate VC for current tab if needed
        if let currentTab = tabManager.current(createIfNeeded: true) {
            transitionTo(tab: currentTab, from: nil)
            viewCoordinator.omniBar.endEditing()
        } else if !tabManager.currentTabsModel.allowsEmpty {
            attachHomeScreen()
        } else {
            showTabSwitcher()
        }
    }

    fileprivate func refreshControls() {
        refreshTabIcon()
        refreshMenuButtonState()
        refreshOmniBar()
        refreshBackForwardButtons()
        refreshBackForwardMenuItems()
        updateChromeForDuckPlayer()
        refreshMiddleButton()
        // Belt-and-braces reconciliation. Most explicit transitions also call this directly
        // (NTP attach, AI-tab refresh, etc.); doing it here too means any future state-change
        // hook that fires `refreshControls` self-corrects the toolbar's hidden state without
        // the caller having to remember.
        reconcileToolbarVisibilityForCurrentTab()
    }

    private func presentContextualOnboardingDialogIfNeeded() {
        // In Duck.ai tailored the completion dialog is presented explicitly from `MainViewController.onboardingCompleted`.
        // Without this gate, the flow would attempt to present the completion dialog
        // twice — once from the post-fire tab switch and again on `onboardingCompleted`.
        guard onboardingManager.currentOnboardingFlow == .default else { return }

        DispatchQueue.main.async { [weak self] in
            self?.presentChatPathOnboardingCompletionIfNeeded()
        }
    }

    private func refreshMiddleButton() {
        applyCustomizationForToolbar(mobileCustomization.state)
    }

    private func refreshTabIcon() {
        viewCoordinator.toolbarTabSwitcherView.accessibilityHint = UserText.numberOfTabs(tabManager.currentTabsModel.count)
        assert(tabSwitcherButton != nil)
        let count = tabManager.currentTabsModel.count
        let hasUnread = tabManager.currentTabsModel.hasUnread
        let isFireMode = tabManager.currentBrowsingMode == .fire
        tabSwitcherButton?.tabCount = count
        tabSwitcherButton?.hasUnread = hasUnread
        tabSwitcherButton?.isFireMode = isFireMode
        aiChatTabChatHeaderView?.setTabIconState(count: count, hasUnread: hasUnread, isFireMode: isFireMode)
        focusedInputTopBar?.setTabIconState(count: count, hasUnread: hasUnread, isFireMode: isFireMode)
        omniBarTabSwitcherButton?.tabCount = count
        omniBarTabSwitcherButton?.hasUnread = hasUnread
        omniBarTabSwitcherButton?.isFireMode = isFireMode
    }

    private func refreshTabBar() {
        tabsBarController?.refresh(tabsModel: tabManager.currentTabsModel)
    }

    func refreshTabsAfterBrowserToolOpen() {
        guard isViewLoaded else { return }
        refreshTabIcon()
        tabsBarController?.backgroundTabAdded()
        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel)
    }

    /// Home tabs consult the setting + app-wide last-used; existing tabs derive from URL.
    func initialOmnibarToggleMode(for tab: Tab) -> TextEntryMode {
        let resolved: TextEntryMode
        if tab.isHomeTab, tab === tabManager.currentTabsModel.currentTab, let pickedMode = redesignedNewTabPage?.selectedInputMode {
            resolved = pickedMode
        } else if tab.isHomeTab {
            resolved = aiChatSettings.defaultOmnibarMode
                .resolvedTextEntryMode { self.toggleModeStorage.restore() }
        } else {
            // iPad never auto-selects Duck.ai for an AI tab — the toggle starts in search.
            resolved = (tab.isAITab && !isPad) ? .aiChat : .search
        }
        return resolved.displayed(isAIChatSearchInputEnabled: aiChatSettings.isAIChatSearchInputUserSettingsEnabled)
    }

    /// A pending onboarding choice wins over the setting, so this matches the visible toggle.
    var isReturnSessionToggleEnabled: Bool {
        isAIChatSearchInputToggleEnabledForCurrentOnboardingState()
    }

    func returnSessionTogglePosition(focused: Bool) -> ReturnSessionWideEventData.TogglePosition? {
        guard let tab = tabManager.currentTabsModel.currentTab else { return nil }
        if !focused, tab.isHomeTab, let coordinator = unifiedToggleInputCoordinator, coordinator.isParkedOnNewTabPage {
            return coordinator.isToggleVisible ? ReturnSessionWideEventData.TogglePosition(coordinator.inputMode) : nil
        }
        return .onScreen(mode: liveToggleMode ?? initialOmnibarToggleMode(for: tab),
                         isToggleEnabled: isReturnSessionToggleEnabled,
                         isPad: isPad,
                         isFocused: focused,
                         isDuckAITab: tab.isAITab)
    }

    /// A restored input keeps its side rather than the initial mode.
    private var liveToggleMode: TextEntryMode? {
        if isPad { return viewCoordinator.omniBar.selectedTextEntryMode }
        guard let coordinator = unifiedToggleInputCoordinator, coordinator.isOmnibarSession else { return nil }
        return coordinator.switchBarHandler.currentToggleState
    }

    /// Whether the input is already in the mode that focusing the current tab afresh would pick.
    var isInputInInitialToggleMode: Bool {
        guard let tab = tabManager.currentTabsModel.currentTab, let mode = liveToggleMode else { return true }
        return mode == initialOmnibarToggleMode(for: tab)
    }

    func refreshOmniBar() {
        if isPad {
            viewCoordinator.omniBar.bindIPadDraft(to: tabManager.currentTabsModel.currentTab)
        }
        updateOmniBarLoadingState()
        bindAIChatChromeChipToCurrentTab()
        refreshDuckAIAddressBarMenu(type: duckAIAddressBarMenuType(for: currentTab))
        viewCoordinator.omniBar.refreshFireMode(fireMode: isCurrentTabFireTab())
        // A fresh NTP has no `TabViewController` yet; drive UTI from the tab model so fire-mode still applies.
        unifiedToggleInputCoordinator?.updateIsFireTab(isCurrentTabFireTab())

        guard let tab = currentTab, tab.link != nil else {
            refreshOmniBarWithoutURL()
            return
        }

        viewCoordinator.omniBar.refreshText(forUrl: tab.url, forceFullURL: appSettings.showFullSiteAddress)

        if tab.isError {
            viewCoordinator.omniBar.hidePrivacyIcon()
        } else if let privacyInfo = tab.privacyInfo, privacyInfo.url.host == tab.url?.host {
            viewCoordinator.omniBar.updatePrivacyIcon(for: privacyInfo)
        } else {
            viewCoordinator.omniBar.resetPrivacyIcon(for: tab.url)
        }

        let logoURL = logoURLForCurrentPage(tab: tab)
        viewCoordinator.omniBar.setDaxEasterEggLogoURL(logoURL)

        if tab.isAITab {
            viewCoordinator.omniBar.enterAIChatMode()
        } else {
            if isFloatingUIEnabled {
                // The loading-state refresh above already rendered live settings and customization.
                viewCoordinator.omniBar.startBrowsingIfNeeded()
            } else {
                viewCoordinator.omniBar.startBrowsing()
            }
            viewCoordinator.omniBar.setSelectedTextEntryMode(initialOmnibarToggleMode(for: tab.tabModel))
        }

        restorePostFireAddressBarPickerIfNeeded()

        refreshUnifiedToggleInput(for: tab)

        if isInMinimalChromeLayout != isMinimalChromeMode()
            || viewCoordinator.toolbarHandler.hostsButtonsInVerticalBar != shouldHostControlsInVerticalBar {
            applyWidth()
        }

        updateBrowsingMenuHeaderDataSource()
        updateFloatingDomainCapsuleVisibility(for: lastChromeVisibilityPercent)
    }

    private func refreshOmniBarWithoutURL() {
        // An inline NTP can have no URL, so it needs its toolbar reconciled on this path too.
        if newTabPageViewController?.hasInlineSearchInput == true, isInMinimalChromeLayout != isMinimalChromeMode() {
            applyWidth()
        }
        viewCoordinator.omniBar.stopBrowsing()
        // Clear Dax Easter Egg logo when no tab is active
        viewCoordinator.omniBar.setDaxEasterEggLogoURL(nil)
        if let tabModel = tabManager.currentTabsModel.currentTab {
            viewCoordinator.omniBar.setSelectedTextEntryMode(initialOmnibarToggleMode(for: tabModel))
            // Only activate from the model when there's no TabViewController to drive
            // refreshUnifiedToggleInput(for:) below — otherwise it would fire activateForTab
            // a second time for the same uid, causing redundant attachment teardown.
            if currentTab == nil {
                activateUnifiedToggleInput(for: tabModel)
            }
        }
        updateBrowsingMenuHeaderDataSource()
        if let tab = currentTab {
            refreshUnifiedToggleInput(for: tab)
        } else if let coordinator = unifiedToggleInputCoordinator, coordinator.isActive {
            // An active omnibar session means the address bar was just activated (e.g. by
            // launchNewSearch after a subscription promo dismissal on a tab with no VC yet).
            // Hiding the coordinator here would tear it down before the keyboard can appear.
            // refreshUnifiedToggleInput carries its own preserveOmnibarSession guard; mirror
            // that protection for this nil-tab path.
            guard !coordinator.isOmnibarSession else { return }
            coordinator.hide()
            coordinator.unbind()
            viewCoordinator.hideAITabChrome()
            applyUnifiedInputChromeBackground(.standardChrome)
            // A page attached while the coordinator was still on a Duck.ai tab could not park the input yet.
            refreshUnifiedToggleInputPlacement()
        }
        updateFloatingDomainCapsuleVisibility(for: lastChromeVisibilityPercent)
    }

    private func updateBrowsingMenuHeaderDataSource() {
        guard browsingMenuSheetCapability.isEnabled else { return }

        var easterEggLogoURL: String?
        if let tab = currentTab {
            easterEggLogoURL = logoURLForCurrentPage(tab: tab)
        }

        browsingMenuHeaderStateProvider.update(
            dataSource: browsingMenuHeaderDataSource,
            isNewTabPage: newTabPageViewController != nil,
            isAITab: currentTab?.isAITab ?? false,
            usesDuckAILogo: unifiedToggleInputFeature.isAvailable,
            isError: currentTab?.isError ?? false,
            hasLink: currentTab?.link != nil,
            url: currentTab?.url,
            title: currentTab?.title,
            easterEggLogoURL: easterEggLogoURL
        )
    }

    private func updateOmniBarLoadingState() {
        if currentTab?.isLoading == true {
            omniBar.startLoading()
        } else {
            omniBar.stopLoading()
        }
    }

    /// - Parameter animated: animate the UTI collapse; pass `false` when a full-screen surface (tab switcher / new tab) immediately follows.
    func dismissOmniBar(animated: Bool = true) {
        // Teardown first: hiding the tray reports a content change that would re-present a still-current surface.
        teardownPopoverSuggestions()
        hideSuggestionTray()
        viewCoordinator.omniBar.endEditing()
        deactivateUnifiedToggleInputOmnibarSession(animated: animated)
        refreshOmniBar()
        finishNewTabPageInputHandoff()
        updateAddressBarSuppressionForNewTabPage()
    }

    private var isModeToggleInAIChatMode: Bool {
        guard aiChatAddressBarExperience.shouldShowModeToggle,
              let omniBarVC = viewCoordinator.omniBar as? OmniBarViewController else {
            return false
        }
        return omniBarVC.selectedTextEntryMode == .aiChat
    }

    private func hideNotificationBarIfBrokenSitePromptShown(afterRefresh: Bool = false) {
        guard brokenSitePromptViewHostingController != nil else { return }
        brokenSitePromptViewHostingController = nil
        hideNotification()
    }

    func refreshBackForwardButtons() {
        if canGoBackInHomeButtonHistory {
            viewCoordinator.toolbarBackButton.isEnabled = true
        }
        if canGoForwardInHomeButtonHistory {
            viewCoordinator.toolbarForwardButton.isEnabled = true
        }
        viewCoordinator.omniBar.isBackButtonEnabled = viewCoordinator.toolbarBackButton.isEnabled
        viewCoordinator.omniBar.isForwardButtonEnabled = viewCoordinator.toolbarForwardButton.isEnabled
    }
  
    var orientationPixelWorker: DispatchWorkItem?

    /// A chrome hide/show morph left in flight by a fling just before rotating would keep scrubbing
    /// the omnibar/capsule layout each frame against mid-rotation geometry, causing a flicker.
    /// Settle it to its committed state now; the completion block resets the bars as usual.
    func cancelMorphAnimatorIfNeedded() {
        if chromeMorphAnimator.isAnimating {
            chromeMorphAnimator.cancel()
            applyBarsVisibilityState(lastChromeVisibilityPercent, postChromeVisibilityNotification: false)
        }
    }

    /// Interrupts an in-flight morph at the currently rendered fraction so scroll-linked chrome
    /// tracking can resume from what the user sees. Settled chrome is left untouched.
    func pinFloatingChromeMorphIfNeeded() {
        guard chromeMorphAnimator.isAnimating else { return }
        let percent = chromeMorphAnimator.currentValue.clamped(to: 0...1)
        lastChromeVisibilityPercent = percent
        updateStatusBarHiddenWithCollapsedBars()
        chromeMorphAnimator.cancel()
        applyBarsVisibilityState(percent, postChromeVisibilityNotification: false)
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        isUTIRotating = true
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.refreshBrowsingMenuSheetHeight()
            self?.updateVerticalBarConfiguration()
        }

        cancelMorphAnimatorIfNeedded()

        let isKeyboardShowing = omniBar.isTextFieldEditing
        if isKeyboardShowing && !AppWidthObserver.shared.isPad {
            omniBar.barView.textField.suppressResignFirstResponder = true
        }

        let wasMinimalChrome = isInMinimalChromeLayout
        // Capture a snapshot of the toolbar before applyWidth hides it, so we can animate it out.
        // We can't keep toolbar.isHidden = false because the async showBars() call in applyWidth
        // would reset toolbarBottom.constant via updateToolbarConstant.
        let toolbarSnapshot: UIView? = {
            guard !wasMinimalChrome, isMinimalChromeMode(for: size) else { return nil }
            guard let snapshot = viewCoordinator.toolbar.snapshotView(afterScreenUpdates: false) else { return nil }
            snapshot.frame = viewCoordinator.toolbar.frame
            view.addSubview(snapshot)
            return snapshot
        }()

        let needsWidthUpdate = AppWidthObserver.shared.willResize(toWidth: size.width)
        if needsWidthUpdate {
            applyWidth(for: size)
        }
        contextualSurfaceWillTransition(with: coordinator)

        let isShowingToolbar = wasMinimalChrome && !isInMinimalChromeLayout
        if isShowingToolbar {
            viewCoordinator.toolbar.alpha = 0
        }

        self.showMenuHighlighterIfNeeded()
        updateChromeForDuckPlayer()

        coordinator.animate { context in
            toolbarSnapshot?.alpha = 0
            if isShowingToolbar {
                self.viewCoordinator.toolbar.alpha = 1
            }
            // Re-sync within the rotation animation (applyWidth above resets the anchor) so the
            // UTI rides the rotation to its keyboard position instead of snapping afterwards.
            if let utiCoordinator = self.unifiedToggleInputCoordinator {
                self.syncBottomOmnibarAnchorIfNeeded(for: utiCoordinator)
            }
            self.swipeTabsCoordinator?.invalidateLayout()
            self.deferredFireOrientationPixel()
            self.refreshFocusedNewTabPagePose()
            self.placeFocusedCardForNewOrientation(alongside: context)
        } completion: { [weak self] _ in
            guard let self else {
                assertionFailure()
                return
            }
            self.viewWillTransitionAnimationComplete(
                toolbarSnapshot: toolbarSnapshot,
                isKeyboardShowing: isKeyboardShowing,
                isShowingToolbar: isShowingToolbar,
                targetSize: size)
            self.refreshFocusedNewTabPagePose()
        }

        hideNotificationBarIfBrokenSitePromptShown()
    }

    private func viewWillTransitionAnimationComplete(toolbarSnapshot: UIView?,
                                                     isKeyboardShowing: Bool,
                                                     isShowingToolbar: Bool,
                                                     targetSize: CGSize) {
        toolbarSnapshot?.removeFromSuperview()

        resetBarsAfterTransitionAnimationIfNeeded(wasKeyboardShowing: isKeyboardShowing)

        omniBar.barView.textField.suppressResignFirstResponder = false
        if isKeyboardShowing {
            omniBar.beginEditing(animated: false)
        }

        if isInMinimalChromeLayout {
            viewCoordinator.constraints.toolbarBottom.constant = minimalChromeBottomHeight
            if viewCoordinator.addressBarPosition.isBottom {
                currentTab?.updateWebViewBottomAnchor(for: currentBarsVisibility)
            }
        }

        // Re-assert the bottom floating layout now rotation has settled (the mid-transition rebuild used stale geometry).
        if isShowingToolbar, isFloatingUIEnabled, viewCoordinator.addressBarPosition.isBottom {
            viewCoordinator.updateToolbarLayoutForAddressBarPosition(.bottom)
            currentTab?.updateWebViewBottomAnchor(for: currentBarsVisibility)
            view.layoutIfNeeded()
        }
        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled, currentTab?.isAITab == true {
            view.layoutIfNeeded()
            updateScrollInteractionIfNeeded()
        }

        let sharesRow = WindowControlsRowLayout.sharesRow(in: view, for: targetSize, isEnabled: isWindowControlsRowEnabled)
        updateWindowControlsRowMetricsIfNeeded(sharesRow: sharesRow, force: true)
        DispatchQueue.main.async { [weak self] in
            self?.updateWindowControlsRowMetricsIfNeeded(sharesRow: sharesRow, force: true)
        }

        ViewHighlighter.updatePositions()
        // iOS reframes the keyboard post-rotation with no animation, so the UTI height can only
        // be corrected now; ease it so it settles into place instead of hard-snapping.
        UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseInOut) {
            self.recomputeNavigationBarContainerHeightIfNeeded()
        } completion: { _ in
            self.isUTIRotating = false
        }
        updateFloatingReturnKeyVisibility()
    }

    private func resetBarsAfterTransitionAnimationIfNeeded(wasKeyboardShowing: Bool) {
        if findInPageView?.isHidden == false {
            applyBarsVisibilityState(0, postChromeVisibilityNotification: false)
            return
        }
        if shouldKeepChromeHiddenForFindInPage {
            setBarsHidden(true, animated: false, customAnimationDuration: nil)
            return
        }
        if isToolbarHiddenByUser {
            applyBarsVisibility(0, animated: false, animationDuration: nil, hideTrigger: nil)
            return
        }

        // Rotation changes the bar geometry, so the scroll-hide state can't carry across it.
        // Reset to revealed (editing and AI chrome manage their own layout).
        if !self.isCurrentTabUsingUnifiedInputAIChrome, !wasKeyboardShowing {
            self.resetBars(animated: false)
        }
    }

    private func deferredFireOrientationPixel() {
        orientationPixelWorker?.cancel()
        orientationPixelWorker = nil
        guard UIDevice.current.orientation.isLandscape else { return }

        let worker = DispatchWorkItem { [weak self] in
            PixelKit.fire(Pixel.Event.deviceOrientationLandscape)
            self?.productSurfaceTelemetry.landscapeModeUsed()
        }
        DispatchQueue.global(qos: .default).asyncAfter(deadline: .now() + 3, execute: worker)
        orientationPixelWorker = worker
    }

    private func isMinimalChromeMode(for size: CGSize? = nil) -> Bool {
        if shouldHostControlsInVerticalBar { return true }
        // The redesigned NTP hides the resting address bar. Keep the normal toolbar rather than
        // moving its controls into the hidden minimal-chrome bar, for either floating UI setting.
        guard newTabPageViewController?.hasInlineSearchInput != true else { return false }
        return minimalChromeDecision(isAITab: currentTab?.isAITab ?? false, size: size ?? view.bounds.size)
    }

    /// Whether a web page tab would use minimal chrome at `size`, even while the NTP keeps its regular chrome.
    private func usesMinimalChromeForWebPages(in size: CGSize? = nil) -> Bool {
        minimalChromeDecision(isAITab: false, size: size ?? view.bounds.size)
    }

    private func minimalChromeDecision(isAITab: Bool, size: CGSize) -> Bool {
        MinimalChromeModeDecision.isActive(
            minimalChromeEnabled: minimalChromeSettings.shouldApplyMinimalChrome(isCurrentTabAITab: isAITab),
            isPad: AppWidthObserver.shared.isPad,
            isLandscape: size.width > size.height
        )
    }

    private func updateCompactToolbarForNewTabPage(for size: CGSize? = nil) {
        let isCompact = newTabPageViewController?.hasInlineSearchInput == true && usesMinimalChromeForWebPages(in: size)
        viewCoordinator.setCompactStandaloneToolbar(isCompact)
    }

    private var isApplyingWidth = false

    private func applyWidth(for size: CGSize? = nil) {
        // Re-entrancy guard: a refreshOmniBar side-effect calls applyWidth() with no size
        // mid-rotation, which reads stale view.bounds and re-applies the wrong chrome mode.
        guard !isApplyingWidth else { return }
        isApplyingWidth = true
        defer { isApplyingWidth = false }

        let hostsControlsInVerticalBar = shouldHostControlsInVerticalBar
        if AppWidthObserver.shared.isLargeWidth {
            applyLargeWidth()
        } else if isMinimalChromeMode(for: size) {
            applyMinimalChromeWidth()
        } else {
            applySmallWidth()
        }
        viewCoordinator.toolbarHandler.setHostsButtonsInVerticalBar(hostsControlsInVerticalBar)
        updateAIChatControlsInVerticalBar()

        updateCompactToolbarForNewTabPage(for: size)
        updateNewTabPageLayoutForCurrentChromeMode()

        DispatchQueue.main.async {
            // Do this async otherwise the toolbar buttons skew to the right
            if self.viewCoordinator.constraints.navigationBarContainerTop.constant >= 0,
               !self.isInMinimalChromeLayout,
               !self.isCurrentTabUsingUnifiedInputAIChrome,
               !self.isToolbarHiddenByUser,
               !self.shouldKeepChromeHiddenForFindInPage {
                self.showBars()
            }
            // If tabs have been udpated, do this async to make sure size calcs are current
            self.tabsBarController?.refresh(tabsModel: self.tabManager.currentTabsModel)
            // Keep the current tab in view after a resize/rotation reflows the strip.
            self.tabsBarController?.scrollCurrentTabIntoView()
            self.swipeTabsCoordinator?.refresh(tabsModel: self.tabManager.currentTabsModel)
            
            // Do this on the next UI thread pass so we definitely have the right width
            self.applyWidthToTrayController()
        }
    }

    func refreshMenuButtonState() {
        if newTabPageViewController != nil {
            viewCoordinator.omniBar.barView.menuButton.accessibilityLabel = UserText.bookmarksButtonHint
            viewCoordinator.updateToolbarWithState(.newTab)
        } else {
            viewCoordinator.omniBar.barView.menuButton.accessibilityLabel = UserText.menuButtonHint
            if let currentTab = currentTab {
                viewCoordinator.updateToolbarWithState(.pageLoaded(currentTab: currentTab))
            }
        }
    }

    private func applyWidthToTrayController() {
        if AppWidthObserver.shared.isLargeWidth {
            self.suggestionTrayController?.float(withWidth: self.viewCoordinator.omniBar.barView.searchContainerWidth)
        } else {
            self.suggestionTrayController?.coversFullScreen = isInMinimalChromeLayout
            let bottomOmniBarHeight = appSettings.currentAddressBarPosition.isBottom ? omniBar.barView.expectedHeight : 0
            self.suggestionTrayController?.fill(bottomOffset: bottomOmniBarHeight)
            // In floating top mode the tray container spans behind the glass omnibar; inset its top so
            // suggestions start below the bar instead of underneath it.
            let topOmniBarHeight = isFloatingTopContentBehindBar ? omniBar.barView.expectedHeight : 0
            self.suggestionTrayController?.additionalTopInset = topOmniBarHeight
        }
    }

    private func updateNewTabPageLayoutForCurrentChromeMode() {
        newTabPageViewController?.setChromeLayoutContext(isBorderSuppressed: isInMinimalChromeLayout)
        newTabPageViewController?.widthChanged()
    }
    
    /// Single source of truth lives on the coordinator; mutated via `setMinimalChromeMode(_:)`.
    var isInMinimalChromeLayout: Bool {
        viewCoordinator.isInMinimalChromeLayout
    }

    var isUsingSingleBar: Bool {
        AppWidthObserver.shared.isLargeWidth || isInMinimalChromeLayout
    }

#if canImport(UIKit, _version: 9127.0.85)
    /// The Debug menu can turn iPhone Duo's vertical bar off, putting the status bar along the top.
    @available(iOS 27.1, *)
    override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
        VerticalBarControlsView.isVerticalBarDisabled(in: view, duoSupportSettings: duoSupportSettings) ? .disabled : .automatic
    }
#endif

    private func updateVerticalBarConfiguration() {
#if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            setNeedsUpdateOfVerticalBarConfiguration()
        }
#endif
        updateStatusBarHiddenWithCollapsedBars()
    }

    override var prefersStatusBarHidden: Bool {
        isStatusBarHiddenWithCollapsedBars
    }

    /// Like Safari, iPhone Duo's inner screen in portrait hides the status items along the top while the bars are collapsed.
    private var hidesStatusBarWhenBarsCollapse: Bool {
#if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            return BrowserToolbarView.isOnLargePhoneScreen(view)
                && view.bounds.height > view.bounds.width
                && !VerticalBarControlsView.hasVerticalBar(in: view, duoSupportSettings: duoSupportSettings)
        }
#endif
        return false
    }

    private func updateStatusBarHiddenWithCollapsedBars() {
        let isHidden = lastChromeVisibilityPercent == 0 && hidesStatusBarWhenBarsCollapse
        guard isHidden != isStatusBarHiddenWithCollapsedBars else { return }
        isStatusBarHiddenWithCollapsedBars = isHidden
        UIView.animate(withDuration: ChromeAnimationConstants.duration) {
            self.setNeedsStatusBarAppearanceUpdate()
        }
    }

    /// Folding, unfolding and rotating iPhone Duo can move or remove the vertical bar without changing the window width.
    private func registerForVerticalBarChanges() {
        NotificationCenter.default.addObserver(forName: .duoSupportSettingsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateVerticalBarConfiguration()
                self?.applyWidth()
            }
        }
#if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) {
            registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) { (self: Self, _) in
                self.updateVerticalBarConfiguration()
                self.applyWidth()
            }
        }
#endif
    }

    /// On iPhone Duo's inner screen the top address bar sits beside the status items, as Safari's toolbar does.
    private var topBarBesideStatusItemsRegion: UIEdgeInsets? {
        guard let metrics = topBarBesideStatusItemsMetrics else { return nil }
        return BrowserToolbarView.topBarRegionBesideStatusItems(in: view,
                                                               extent: metrics.barHeight,
                                                               duoSupportSettings: duoSupportSettings)
    }

    /// Duck.ai's header is the top bar in its tabs, whichever position the address bar is set to.
    private var topBarBesideStatusItemsMetrics: (barHeight: CGFloat, fieldHeight: CGFloat)? {
        if isCurrentTabUsingUnifiedInputAIChrome {
            return (AIChatTabChatHeaderView.preferredHeight, AIChatTabChatHeaderView.buttonSize)
        }
        guard appSettings.currentAddressBarPosition == .top else { return nil }
        let barView = viewCoordinator.omniBar.barView
        return (barView.expectedHeight, barView.restingSearchFieldSize.height)
    }

    /// The bar's top that centres its search field on the status items, which a bar region of the field's height is centred on.
    private var topBarBesideStatusItemsTop: CGFloat? {
#if canImport(UIKit, _version: 9127.0.85)
        // The window's region, as the view's own moves with the safe area this sets.
        if #available(iOS 27.1, *), topBarBesideStatusItemsRegion != nil, let metrics = topBarBesideStatusItemsMetrics, let window = view.window {
            let fieldHeight = metrics.fieldHeight
            let fieldTop = window.edgeInsets(for: .bar(onEdge: UIRectEdge.top, extent: fieldHeight)).top
            return view.convert(CGPoint(x: 0, y: fieldTop), from: window).y + fieldHeight / 2 - metrics.barHeight / 2
        }
#endif
        return nil
    }

    /// The bar's top that keeps its search field clear of the rounded screen corners, where a vertical bar
    /// leaves no top safe area.
    private var topBarBelowScreenCornerTop: CGFloat? {
        guard #available(iOS 26, *), appSettings.currentAddressBarPosition == .top,
              VerticalBarControlsView.hasVerticalBar(in: view, duoSupportSettings: duoSupportSettings),
              let window = view.window else { return nil }
        let barView = viewCoordinator.omniBar.barView
        let cornerTop = window.edgeInsets(for: .safeArea(cornerAdaptation: .vertical)).top
        let fieldInset = (barView.expectedHeight - barView.restingSearchFieldSize.height) / 2
        return view.convert(CGPoint(x: 0, y: cornerTop), from: window).y - fieldInset
    }

    private func updateTopBarBesideStatusItems() {
        let systemTop = view.safeAreaInsets.top - additionalSafeAreaInsets.top
        let top = topBarBesideStatusItemsTop.map { min(0, $0 - systemTop) }
            ?? topBarBelowScreenCornerTop.map { max(0, $0 - systemTop) }
            ?? 0
        if additionalSafeAreaInsets.top != top {
            additionalSafeAreaInsets.top = top
        }
    }

    /// Keeps the full-width navigation bar out of iPhone Duo's vertical bar, so it never covers the controls there.
    private var navigationBarContainerSideInsets: (left: CGFloat, right: CGFloat) {
        var insets = BrowserToolbarView.verticalBarInsets(in: view)
        // Duck.ai's input bar takes the container to the bottom, away from the status items.
        if !isCurrentTabUsingUnifiedInputAIChrome, let region = topBarBesideStatusItemsRegion {
            insets.right = max(insets.right, region.right)
        }
        return insets
    }

    private func updateNavigationBarContainerVerticalBarInsets() {
        let insets = navigationBarContainerSideInsets
        let constraints = viewCoordinator.constraints
        if constraints.navigationBarContainerLeft.constant != insets.left {
            constraints.navigationBarContainerLeft.constant = insets.left
        }
        if constraints.navigationBarContainerRight.constant != -insets.right {
            constraints.navigationBarContainerRight.constant = -insets.right
        }
    }

    /// iPhone Duo hosts the toolbar's controls in the vertical status bar, leaving the address bar on its own,
    /// so it uses the minimal chrome layout without moving the controls into the address bar.
    private var shouldHostControlsInVerticalBar: Bool {
        isVerticalBarHostingControls
            // Duck.ai keeps its usual layout and puts its own controls in the vertical bar.
            && !isCurrentTabUsingUnifiedInputAIChrome
    }

    /// Duck.ai's header moves its back, chats and tabs buttons into the vertical bar, and its input bar its fire and menu buttons.
    private var shouldHostAIChatControlsInVerticalBar: Bool {
        isVerticalBarHostingControls && isCurrentTabUsingUnifiedInputAIChrome
    }

    private var isVerticalBarHostingControls: Bool {
        !AppWidthObserver.shared.isPad
            // The controller's traits update before its view's, so the vertical bar trait change handler sees the new state.
            && VerticalBarControlsView.hasVerticalBar(traits: traitCollection)
            && !VerticalBarControlsView.isVerticalBarDisabled(in: view, duoSupportSettings: duoSupportSettings)
            && duoSupportSettings.hostsControlsInVerticalBar
    }

    func updateAIChatControlsInVerticalBar() {
        let hosts = shouldHostAIChatControlsInVerticalBar
        aiChatTabChatHeaderView?.hostsButtonsInVerticalBar = hosts
        if let coordinator = unifiedToggleInputCoordinator, coordinator.hostsAITabAccessoriesElsewhere != hosts {
            coordinator.setHostsAITabAccessoriesElsewhere(hosts)
            coordinator.viewController.setFlankingAccessoriesVisible(!hosts && coordinator.isAITabCollapsed ? .all : [])
        }
        viewCoordinator.toolbarHandler.setVerticalBarButtonsOverride(hosts ? aiChatVerticalBarButtons : nil)
    }

    /// Back and chats at the top; Fire, tabs and menu at the bottom, in the order browsing uses.
    private var aiChatVerticalBarButtons: VerticalBarControlsView.Buttons? {
        guard let header = aiChatTabChatHeaderView else { return nil }
        let bottom = unifiedToggleInputCoordinator.map {
            [$0.verticalBarFireButton, header.verticalBarTabSwitcher, $0.verticalBarMenuButton]
        } ?? [header.verticalBarTabSwitcher]
        return VerticalBarControlsView.Buttons(top: header.verticalBarTopButtonGroups,
                                               bottom: [VerticalBarControlsView.ButtonGroup(buttons: bottom)])
    }

    private func setMinimalChromeMode(_ enabled: Bool, expandsAddressBar: Bool = true) {
        viewCoordinator.setMinimalChromeLayout(enabled)
        viewCoordinator.omniBar.isExpandedPhone = enabled && expandsAddressBar
        // Minimal chrome hides the toolbar capsule, so the single bar renders its own glass.
        viewCoordinator.omniBar.barView.setFloatingMinimalChromeBar(enabled && isFloatingUIEnabled)
    }

    private func applyLargeWidth() {
        if isInMinimalChromeLayout { tearDownMinimalChrome() }
        viewCoordinator.tabBarContainer.isHidden = false
        reconcileToolbarVisibilityForCurrentTab()
        viewCoordinator.omniBar.enterPadState()

        swipeTabsCoordinator?.isEnabled = false
    }

    private func applySmallWidth() {
        if isInMinimalChromeLayout { tearDownMinimalChrome() }
        viewCoordinator.tabBarContainer.isHidden = true
        reconcileToolbarVisibilityForCurrentTab()
        viewCoordinator.constraints.toolbarBottom.constant = 0
        viewCoordinator.omniBar.enterPhoneState()

        swipeTabsCoordinator?.isEnabled = true
    }

    private func tearDownMinimalChrome() {
        setMinimalChromeMode(false)
        viewCoordinator.navigationBarContainer.transform = .identity
        viewCoordinator.omniBar.barView.setLayoutMode(.compact, animated: false)
        viewCoordinator.resetMinimalChromeLayout()
        // Minimal chrome detached the bottom omnibar from the toolbar; fully rebuild the bottom layout
        // so it returns to the toolbar capsule correctly hosted (top is never toolbar-hosted).
        if isFloatingUIEnabled, appSettings.currentAddressBarPosition.isBottom {
            viewCoordinator.updateToolbarLayoutForAddressBarPosition(.bottom)
        }
        currentTab?.borderView.isBottomVisible = true
    }

    private func applyMinimalChromeWidth() {
        viewCoordinator.tabBarContainer.isHidden = true
        viewCoordinator.toolbar.isHidden = true
        viewCoordinator.constraints.toolbarBottom.constant = minimalChromeBottomHeight
        setMinimalChromeMode(true, expandsAddressBar: !shouldHostControlsInVerticalBar)
        // The toolbar is now hidden, so move a toolbar-hosted bottom omnibar back to the nav container.
        let didDetachOmnibarFromToolbar = viewCoordinator.isOmnibarInToolbar
        viewCoordinator.returnOmnibarToNavigationContainerIfNeeded()
        viewCoordinator.omniBar.enterPhoneState()
        viewCoordinator.moveAddressBarToPosition(appSettings.currentAddressBarPosition)

        if appSettings.currentAddressBarPosition.isBottom {
            // Bar sits at bottom. Lift it only when omnibar has focus.
            viewCoordinator.applyMinimalChromeBottomLayout(pinnedToScreenBottom: !isKeyboardOwnedByOmnibar)
        } else {
            viewCoordinator.resetMinimalChromeLayout()
        }
        currentTab?.borderView.isBottomVisible = appSettings.currentAddressBarPosition.isBottom

        swipeTabsCoordinator?.isEnabled = true

        // Detaching the shared bar view from the toolbar leaves it orphaned; the navigation `OmniBarCell`
        // only re-adds it via its `omniBar` didSet, so reload the swipe tabs now to re-host it rather
        // than relying on the deferred refresh (which can leave the address bar missing after rotation).
        if didDetachOmnibarFromToolbar {
            swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel)
        }

        // Refresh the obscured inset so moving the bar top/bottom in landscape updates it immediately.
        currentTab?.updateWebViewBottomAnchor(for: currentBarsVisibility)
    }

    @discardableResult
    func tryToShowSuggestionTray(_ type: SuggestionTrayViewController.SuggestionType) -> Bool {
        let canShow = suggestionTrayController?.canShow(for: type) ?? false
        if canShow {
            showSuggestionTray(type)
        }
        return canShow
    }
    
    private func showSuggestionTray(_ type: SuggestionTrayViewController.SuggestionType) {
        suggestionTrayController?.show(for: type)
        applyWidthToTrayController()
        if !isUsingSingleBar {
            if !daxDialogsManager.shouldShowFireButtonPulse {
                ViewHighlighter.hideAll()
            }
            if type.hideOmnibarSeparator() && appSettings.currentAddressBarPosition != .bottom {
                viewCoordinator.omniBar.hideSeparator()
            }
        }
        viewCoordinator.suggestionTrayContainer.isHidden = false
        currentTab?.webView.accessibilityElementsHidden = true
        remoteMessageImpressionReporter.scheduleCheck()
    }
    
    func hideSuggestionTray() {
        viewCoordinator.omniBar.showSeparator()
        viewCoordinator.suggestionTrayContainer.isHidden = true
        currentTab?.webView.accessibilityElementsHidden = false
        suggestionTrayController?.didHide(animated: false)
        remoteMessageImpressionReporter.scheduleCheck()
    }
    
    func launchAutofillLogins(with currentTabUrl: URL? = nil, currentTabUid: String? = nil, openSearch: Bool = false, source: AutofillSettingsSource, selectedAccount: SecureVaultModels.WebsiteAccount? = nil, extensionPromotionManager: AutofillExtensionPromotionManaging? = nil) {
        let appSettings = AppDependencyProvider.shared.appSettings
        let autofillLoginListViewController = AutofillLoginListViewController(
            appSettings: appSettings,
            currentTabUrl: currentTabUrl,
            currentTabUid: currentTabUid,
            syncService: syncService,
            syncDataProviders: syncDataProviders,
            selectedAccount: selectedAccount,
            openSearch: openSearch,
            source: source,
            bookmarksDatabase: self.bookmarksDatabase,
            favoritesDisplayMode: self.appSettings.favoritesDisplayMode,
            keyValueStore: self.keyValueStore,
            extensionPromotionManager: extensionPromotionManager,
            productSurfaceTelemetry: productSurfaceTelemetry
        )
        autofillLoginListViewController.delegate = self
        let navigationController = UINavigationController(rootViewController: autofillLoginListViewController)
        autofillLoginListViewController.navigationItem.leftBarButtonItem = UIBarButtonItem(title: UserText.autofillNavigationButtonItemTitleClose,
                                                                                          style: .plain,
                                                                                          target: self,
                                                                                          action: #selector(closeAutofillModal))
        autofillLoginListViewController.navigationItem.leftBarButtonItem?.accessibilityIdentifier = "Autofill.Passwords.Close"
        self.present(navigationController, animated: true, completion: nil)

        if selectedAccount == nil, let account = AppDependencyProvider.shared.autofillLoginSession.lastAccessedAccount {
            autofillLoginListViewController.showAccountDetails(account, animated: true)
        }
    }

    private func makeDataImportViewController(
          source: DataImportViewModel.ImportScreen,
          onFinished: (() -> Void)? = nil,
          onCancelled: (() -> Void)? = nil
      ) -> DataImportViewController {
          let dataImportManager = DataImportManager(
            reporter: SecureVaultReporter(),
            bookmarksDatabase: self.bookmarksDatabase,
            favoritesDisplayMode: self.appSettings.favoritesDisplayMode,
            tld: AppDependencyProvider.shared.storageCache.tld
          )

          return DataImportViewController(
            importManager: dataImportManager,
            importScreen: source,
            syncService: syncService,
            keyValueStore: keyValueStore,
            onFinished: onFinished,
            onCancelled: onCancelled
          )
      }

    func launchDataImport(source: DataImportViewModel.ImportScreen, onFinished: @escaping () -> Void, onCancelled: @escaping () -> Void) {
        let rootViewController: UIViewController
        switch DataImportEntryPointHandler().destination(for: source) {
        case .legacy(let importScreen):
            rootViewController = makeDataImportViewController(source: importScreen, onFinished: onFinished, onCancelled: onCancelled)
        case .hub:
            rootViewController = DataImportHubViewController(syncService: syncService,
                                                             keyValueStore: keyValueStore,
                                                             bookmarksDatabase: bookmarksDatabase,
                                                             favoritesDisplayMode: appSettings.favoritesDisplayMode,
                                                             entryPoint: source,
                                                             onFinished: onFinished,
                                                             onCancelled: onCancelled)
            PixelKit.fire(Pixel.Event.importHubEntryTapped, options: .parameters(source.importHubEntryPointParameters))
        }

        let navigationController = UINavigationController(rootViewController: rootViewController)
        rootViewController.navigationItem.leftBarButtonItem = UIBarButtonItem(title: UserText.autofillNavigationButtonItemTitleClose,
                                                                               style: .plain,
                                                                               target: self,
                                                                               action: #selector(closeAutofillModal))
        self.present(navigationController, animated: true, completion: nil)
    }

    @objc private func closeAutofillModal() {
        dismiss(animated: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateNavigationBarContainerVerticalBarInsets()
        updateTopBarBesideStatusItems()
        aiChatTabChatHeaderView?.trailingObstructionWidth = topBarBesideStatusItemsRegion?.right ?? 0
        if isFloatingUIEnabled {
            // Guide and selection settle after layout.
            DispatchQueue.main.async { [weak self] in
                self?.updateWebInputChromeVisibility()
            }
        }
        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled,
           let tab = currentTab, tab.isAITab {
            let insets = tab.webView.scrollView.contentInset
            let top = floatingAIChatHeaderObscuredHeight
            let bottom = floatingWebViewBottomObscuredHeight(for: currentBarsVisibility)
            if insets.top != top || insets.bottom != bottom {
                tab.updateWebViewBottomAnchor(for: currentBarsVisibility)
            }
        }
        updateAddressBarSuppressionForNewTabPage()
        updateWindowControlsRowMetricsIfNeeded()
        ViewHighlighter.updatePositions()
        omniBar.refreshCustomizableButton()
        updatePresentedToolbarMenuTip(for: currentBarsVisibility)
        reanchorAITabCollapsedFooterIfNeeded()
        browserTabMentionSuggestionsController?.updateLayout()
        updateWindowedAddressBarCorners()
        newTabPageViewController?.refreshContextualOnboardingDialogLayout()
        bringFindInPageToFrontIfNeeded()
        updateDelegateFindViewportIfNeeded()
    }

    // True while the address-bar move animation runs; it owns the container background. See `onMoveAddressBar`.
    private var isAddressBarMoveInProgress = false

    /// Rounds the top address bar's top corners on iPad when windowed. Uses `cornerRadius` without
    /// clipping (keeps the pill shadow and below-bar overflow) and tints the exposed container darker
    /// so the notch shows.
    private func updateWindowedAddressBarCorners() {
        // Runs every layout pass; on iPhone it can only repaint the container over the unified
        // toggle input chrome, which owns it there.
        guard AppWidthObserver.shared.isPad else { return }

        // Floating UI and the move animation own the container background; don't fight them. Both
        // re-run this via decorate().
        guard !isFloatingUIEnabled, !isAddressBarMoveInProgress else { return }

        let barView = omniBar.barView
        let isTopPosition = !appSettings.currentAddressBarPosition.isBottom
        let shouldRound = AppWidthObserver.shared.isLargeWidth && isTopPosition && barView.isWindowedPresentation

        barView.layer.cornerCurve = .continuous
        barView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        barView.layer.cornerRadius = shouldRound ? TabsBarCell.cornerRadius : 0

        let theme = ThemeManager.shared.currentTheme
        viewCoordinator.navigationBarContainer.backgroundColor = shouldRound ? theme.tabsBarBackgroundColor : theme.barBackgroundColor
    }

    /// The AI-tab collapsed footer is a bottom chat input that must sit above the keyboard/home
    /// indicator. `showUnifiedToggleInput()` defaults the nav-bar bottom to the toolbar, and the
    /// show/hide churn around opening Duck.ai (some of it outside intent handling) can leave it
    /// toolbar-anchored; in landscape the bottom toolbar is off-screen, dragging the footer off the
    /// bottom edge. Re-assert the keyboard anchor (floored at the safe area). Guarded so it's a
    /// no-op once correct — no loop, no per-frame work beyond the bool check.
    private func reanchorAITabCollapsedFooterIfNeeded() {
        guard let coordinator = unifiedToggleInputCoordinator,
              coordinator.isAITabCollapsed,
              coordinator.cardPosition == .bottom,
              !viewCoordinator.isNavigationBarContainerBottomKeyboardBased else { return }
        viewCoordinator.setNavBarContainerBottomToKeyboard()
    }

    private func showNotification(title: String, message: String, dismissHandler: @escaping NotificationView.DismissHandler) -> Bool {
        guard notificationView == nil else { return false }

        let notificationView = NotificationView.loadFromNib(dismissHandler: dismissHandler)
        notificationView.setTitle(text: title)
        notificationView.setMessage(text: message)

        return showNotification(with: notificationView)
    }

    @discardableResult
    private func showNotification(with contentView: UIView) -> Bool {
        guard viewCoordinator.topSlideContainer.subviews.isEmpty else { return false }
        viewCoordinator.topSlideContainer.addSubview(contentView)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: viewCoordinator.topSlideContainer.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: viewCoordinator.topSlideContainer.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: viewCoordinator.topSlideContainer.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: viewCoordinator.topSlideContainer.bottomAnchor),
        ])

        self.notificationView = contentView

        view.layoutIfNeeded()
        view.layoutSubviews()
        viewCoordinator.showTopSlideContainer()
        UIView.animate(withDuration: 0.3) {
            self.view.layoutIfNeeded()
        }
        return true
    }

    func hideNotification() {
        view.layoutIfNeeded()
        viewCoordinator.hideTopSlideContainer()
        UIView.animate(withDuration: 0.3) {
            self.view.layoutIfNeeded()
        } completion: { _ in
            self.notificationView?.removeFromSuperview()
            self.notificationView = nil
        }
    }

    func showHomeRowReminder() {
        // Show the reminder only if users have not seen the Add to Dock promo.
        // iPhone users would have seen Add to Dock promo during the onboarding.
        // iPad users don't see the Add to Dock promo during the onboarding.
        // Hold the reminder until Dax onboarding ends. isStillOnboarding() is false between dialogs,
        // e.g. after the first search dialog while the next site dialog is still pending.
        guard !onboardingManager.userHasSeenAddToDockPromoDuringOnboarding,
              daxDialogsManager.hasSeenOnboarding else { return }
        let feature = HomeRowReminder()
        if feature.showNow() {
            let didShow = showNotification(title: UserText.homeRowReminderTitle, message: UserText.homeRowReminderMessage) { tapped in
                if tapped {
                    self.segueToHomeRow()
                }
                self.hideNotification()
            }
            if didShow {
                promptExposureReporter.reportPromptShown(.addToDockReminder)
            }
            feature.setShown()
        }
    }

    func fireOnboardingCustomSearchPixelIfNeeded(query: String) {
        if contextualOnboardingLogic.isShowingSearchSuggestions {
            contextualOnboardingPixelReporter.measureCustomSearch()
        } else if contextualOnboardingLogic.isShowingSitesSuggestions {
            contextualOnboardingPixelReporter.measureCustomSite()
        }
    }

    private var brokenSitePromptViewHostingController: UIHostingController<BrokenSitePromptView>?
    lazy private var brokenSitePromptLimiter = BrokenSitePromptLimiter(privacyConfigManager: privacyConfigurationManager,
                                                                       store: BrokenSitePromptLimiterStore())

    @objc func attemptToShowBrokenSitePrompt(_ notification: Notification) {
        guard brokenSitePromptLimiter.shouldShowToast(),
            let url = currentTab?.url, !url.isDuckDuckGo,
            notificationView == nil,
            !isPad,
            DefaultTutorialSettings().hasSeenOnboarding,
            !daxDialogsManager.isStillOnboarding(),
            isPortrait else { return }
        // We're using async to ensure the view dismissal happens on the first runloop after a refresh. This prevents the scenario where the view briefly appears and then immediately disappears after a refresh.
        brokenSitePromptLimiter.didShowToast()
        DispatchQueue.main.async {
            self.showBrokenSitePrompt()
        }
    }

    private func showBrokenSitePrompt() {
        let host = makeBrokenSitePromptViewHostingController()
        brokenSitePromptViewHostingController = host
        PixelKit.fire(Pixel.Event.siteNotWorkingShown)
        showNotification(with: host.view)
    }

    private func makeBrokenSitePromptViewHostingController() -> UIHostingController<BrokenSitePromptView> {
        let viewModel = BrokenSitePromptViewModel(onDidDismiss: { [weak self] in
            Task { @MainActor in
                self?.hideNotification()
                self?.brokenSitePromptLimiter.didDismissToast()
                self?.brokenSitePromptViewHostingController = nil
            }
        }, onDidSubmit: { [weak self] in
            Task { @MainActor in
                self?.segueToReportBrokenSite(entryPoint: .prompt)
                self?.hideNotification()
                self?.brokenSitePromptLimiter.didOpenReport()
                self?.brokenSitePromptViewHostingController = nil
                PixelKit.fire(Pixel.Event.siteNotWorkingWebsiteIsBroken)
            }
        })
        return UIHostingController(rootView: BrokenSitePromptView(viewModel: viewModel), ignoreSafeArea: true)
    }

    func animateBackgroundTab() {
        showBars()
        tabSwitcherButton?.animateUpdate {
            self.refreshTabIcon()
        }
        tabsBarController?.backgroundTabAdded()
    }

    /// `startsNewTabPageSessionVisit` is false when the tab is only a container for something
    /// that opens immediately over it, such as Duck.ai on iPad. Starting a visit there would
    /// discard the visit the user is actually on, and would invent one when they came from a web
    /// page, so the page this tab shows is never a New Tab Page the user sees.
    /// The tab grows in unless `entrance` names why not. Returns whether it grew.
    @discardableResult
    func newTab(reuseExisting: Bool = false,
                allowingKeyboard: Bool = true,
                openedAfterIdle: Bool = false,
                startsNewTabPageSessionVisit: Bool = true,
                placement: TabsModel.TabPlacement = .atEnd,
                entrance: NewTabEntrance = .grows,
                inputMode: TextEntryMode? = nil) -> Bool {
        newTabTransitions.open(entrance: entrance, raisesKeyboard: allowingKeyboard) {
            buildNewTab(reuseExisting: reuseExisting,
                        allowingKeyboard: allowingKeyboard,
                        openedAfterIdle: openedAfterIdle,
                        startsNewTabPageSessionVisit: startsNewTabPageSessionVisit,
                        placement: placement,
                        inputMode: inputMode)
        }
    }

    private func buildNewTab(reuseExisting: Bool,
                             allowingKeyboard: Bool,
                             openedAfterIdle: Bool,
                             startsNewTabPageSessionVisit: Bool,
                             placement: TabsModel.TabPlacement,
                             inputMode: TextEntryMode?) {
        if daxDialogsManager.shouldShowFireButtonPulse {
            ViewHighlighter.hideAll()
        }
        daxDialogsManager.fireButtonPulseCancelled()
        // Tear down active editing before building the new tab; non-animated so its collapse doesn't race the new tab's focus animation.
        dismissOmniBar(animated: false)
        hideNotificationBarIfBrokenSitePromptShown()
        currentTabWillLeaveScreen(.newTabOpened)

        let previousTab = tabManager.current()
        dismissSystemFindNavigator(for: previousTab)
        captureForSwipeBack(tabManager.currentTabsModel.currentTab)
        currentTab?.dismiss()

        selectOrAddHomeTab(reuseExisting: reuseExisting, placement: placement)
        attachHomeScreen(isNewTab: true,
                         allowingKeyboard: allowingKeyboard,
                         previousTab: previousTab,
                         openedAfterIdle: openedAfterIdle,
                         startsNewTabPageSessionVisit: startsNewTabPageSessionVisit,
                         sessionTrigger: openedAfterIdle ? .appOpen : .newTabOpened,
                         inputMode: inputMode)
        tabsBarController?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        themeColorManager.updateThemeColor()
        showBars() // In case the browser chrome bars are hidden when calling this method
    }

    // MARK: - Idle return NTP (dismiss overlays so NTP is visible)

    /// Finish both input teardown and modal dismissal before starting the visit or raising the keyboard.
    /// Only `screenLeftOpen` is closed, so a launch prompt presented while App Lock was showing stays.
    func closeScreensOverNewTabPageForIdleReturn(screenLeftOpen: UIViewController?, completion: @escaping () -> Void) {
        guard let screenLeftOpen, presentedViewController === screenLeftOpen else {
            completion()
            return
        }
        // Dismissing a tab switcher on an empty Fire page switches to Fire mode with no tab to show.
        if let tabSwitcherController, !tabSwitcherController.canDismissOnEmpty, tabSwitcherController.tabsModel.isEmpty {
            completion()
            return
        }
        let requestID = appOpenKeyboardRequestID
        clearNavigationStack(dismissing: screenLeftOpen) { [weak self] in
            // Backgrounding also replaces the request, so nothing starts for a return the user already left.
            guard let self, appOpenKeyboardRequestID == requestID else { return }
            // Foregrounding skipped this visit while another screen covered the page.
            if let page = newTabPageViewController, presentedViewController == nil {
                scheduleNewTabPageForegroundVisit(for: page)
            }
            completion()
        }
    }

    /// Opens the after-idle New Tab Page. With the keyboard on New Tab Page, the launch handling raises it.
    func openNewTabPageAfterIdleReturn() {
        currentTab?.aiChatContextualSheetCoordinator.dismissFloatingInput(.systemTeardown)
        newTab(reuseExisting: true,
               allowingKeyboard: false,
               openedAfterIdle: true,
               entrance: .fromOutsideTheApp)
    }

    /// Dismisses tab switcher and any presented view controller (e.g. Settings) so the caller can then show the NTP.
    func prepareForIdleReturnNTP(completion: @escaping () -> Void) {
        // A child of this controller rather than a presented one, so it outlives the dismissal below.
        currentTab?.aiChatContextualSheetCoordinator.dismissFloatingInput(.systemTeardown)
        guard let presented = presentedViewController, !presented.isBeingDismissed else {
            completion()
            return
        }
        let requestID = appOpenKeyboardRequestID
        presented.dismiss(animated: false) { [weak self] in
            guard let self, appOpenKeyboardRequestID == requestID else { return }
            completion()
        }
    }
    
    func updateFindInPage() {
        currentTab?.customFindInPage?.delegate = self
        findInPageView?.update(with: currentTab?.customFindInPage, updateTextField: true)
        findInPageView?.updateConstraints()
        bringFindInPageToFrontIfNeeded()
        updateFindInPagePanGesture()
        if findInPageView?.isHidden == false {
            if lastChromeVisibilityPercent > 0 {
                setBarsHidden(true, animated: false, customAnimationDuration: nil)
            } else {
                updateFloatingDomainCapsuleVisibility(for: 0)
            }
        }
        scheduleCurrentFindResultVisibility()
    }

    private func updateFindInPagePanGesture() {
        let gesture = currentTab?.customFindInPage != nil ? currentTab?.webView.scrollView.panGestureRecognizer : nil
        guard gesture !== findInPagePanGestureRecognizer else { return }
        findInPagePanGestureRecognizer?.removeTarget(self, action: #selector(findInPageWebViewDidPan))
        gesture?.addTarget(self, action: #selector(findInPageWebViewDidPan))
        findInPagePanGestureRecognizer = gesture
    }

    @objc private func findInPageWebViewDidPan(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .began else { return }
        findResultVisibilityWorkItem?.cancel()
        guard findInPageView?.inputText.isFirstResponder == true else { return }
        _ = findInPageView?.resignFirstResponder()
    }

    private func scheduleCurrentFindResultVisibility(after delay: TimeInterval = 0.2) {
        findResultVisibilityWorkItem?.cancel()
        guard let findInPage = currentTab?.findInPage, findInPage.current > 0 else { return }

        let workItem = DispatchWorkItem { [weak self, weak findInPage] in
            guard let self, let findInPage, self.currentTab?.findInPage === findInPage,
                  let findInPageView = self.findInPageView, !findInPageView.isHidden,
                  let webView = self.currentTab?.webView, webView.bounds.height > 0,
                  !webView.scrollView.isTracking, !webView.scrollView.isDragging,
                  !webView.scrollView.isDecelerating else { return }
            self.view.layoutIfNeeded()
            let visibleBottom = findInPageView.container.convert(findInPageView.container.bounds, to: webView).minY
            findInPage.keepCurrentResultVisible(visibleBottomFraction: visibleBottom / webView.bounds.height)
        }
        findResultVisibilityWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func bringFindInPageToFrontIfNeeded() {
        guard let findInPageView, !findInPageView.isHidden,
              view.subviews.last !== findInPageView else { return }
        view.bringSubviewToFront(findInPageView)
    }

    func dismissSystemFindNavigator(for tab: TabViewController?) {
        guard #available(iOS 16.0, *), tab?.findInPageImplementation == .system else { return }
        rememberFindInPageQuery(for: tab)
        tab?.webView.findInteraction?.dismissFindNavigator()
        restoreChromeIfHiddenByFindInPage()
    }

    @available(iOS 16.0, *)
    private func hideChromeForConfirmedFindInPage() {
        guard currentTab?.findInPageImplementation == .system,
              currentTab?.webView.findInteraction?.isFindNavigatorVisible == true,
              !AppWidthObserver.shared.isPad || !AppWidthObserver.shared.isLargeWidth,
              !isFindInPageChromeLockActive else { return }

        isFindInPageChromeLockActive = true
        didFindInPageHideChrome = lastChromeVisibilityPercent > 0
        if didFindInPageHideChrome {
            setBarsHidden(true, animated: true, customAnimationDuration: nil)
        }

        findInPageDismissalTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            guard self.currentTab?.webView.findInteraction?.isFindNavigatorVisible != true else { return }
            self.restoreChromeIfHiddenByFindInPage()
        }
    }

    private func restoreChromeIfHiddenByFindInPage() {
        findInPageDismissalTimer?.invalidate()
        findInPageDismissalTimer = nil

        isFindInPageChromeLockActive = false
        let shouldRestoreChrome = didFindInPageHideChrome
        didFindInPageHideChrome = false
        guard shouldRestoreChrome else { return }
        setBarsHidden(false, animated: true, customAnimationDuration: nil)
    }

    private var shouldKeepChromeHiddenForFindInPage: Bool {
        guard isFindInPageChromeLockActive,
              !AppWidthObserver.shared.isPad || !AppWidthObserver.shared.isLargeWidth else { return false }
        if #available(iOS 16.0, *) {
            return currentTab?.webView.findInteraction?.isFindNavigatorVisible == true
        }
        return false
    }

    // Persist the current query so the find navigator can be prepopulated when reopened on this tab.
    @available(iOS 16.0, *)
    private func rememberFindInPageQuery(for tab: TabViewController?) {
        // Store the current query as-is (including when cleared) so a deliberate clear isn't overwritten by a stale term.
        (tab?.webView as? WebView)?.lastFindInPageQuery = tab?.webView.findInteraction?.searchText
    }

    func handleVoiceSearchOpenRequest(preferredTarget: VoiceSearchTarget? = nil, entrySource: AIChatEntryPointSource? = nil) {
        SpeechRecognizer.requestMicAccess { [weak self] permission in
            guard let self = self else { return }
            if permission {
                self.voiceSearchEntrySource = entrySource
                if let target = preferredTarget {
                    self.showVoiceSearch(preferredTarget: target)
                } else {
                    self.showVoiceSearch()
                }
            } else {
                self.showNoMicrophonePermissionAlert()
            }
        }
    }

    private func showVoiceSearch(preferredTarget: VoiceSearchTarget? = nil) {
        // https://app.asana.com/0/0/1201408131067987
        UIMenuController.shared.hideMenu()
        dismissOmniBar()
        viewCoordinator.omniBar.removeTextSelection()
        
        PixelKit.fire(Pixel.Event.openVoiceSearch)
        let voiceSearchController = VoiceSearchViewController(preferredTarget: preferredTarget)
        voiceSearchController.delegate = self
        voiceSearchController.modalTransitionStyle = .crossDissolve
        voiceSearchController.modalPresentationStyle = .overFullScreen
        present(voiceSearchController, animated: true, completion: nil)
    }
    
    private func showNoMicrophonePermissionAlert() {
        let isRedesigned = tabManager.isSitePermissionsEnabled
        guard isRedesigned else {
            let alertController = NoMicPermissionAlert.build(isRedesigned: false) { _ in }
            present(alertController, animated: true, completion: nil)
            return
        }

        let pixelHandler = tabManager.sitePermissionsPixelHandler
        let actionHandler = VoiceSearchPermissionPromptActionHandler(
            eventHandler: { pixelHandler.fire($0) },
            disableVoiceSearch: { [weak self] in
                self?.voiceSearchHelper.enableVoiceSearch(false)
            },
            dismiss: { [weak self] completion in
                self?.dismiss(animated: true, completion: completion)
            },
            openSystemSettings: {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            })
        let alertController = NoMicPermissionAlert.build(isRedesigned: isRedesigned) { action in
            actionHandler.handle(action)
        }
        present(alertController, animated: true) {
            actionHandler.didShow()
        }
    }

    private func subscribeToEmailProtectionStatusNotifications() {
        NotificationCenter.default.publisher(for: .emailDidSignIn)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.onDuckDuckGoEmailSignIn(notification)
            }
            .store(in: &emailCancellables)

        NotificationCenter.default.publisher(for: .emailDidSignOut)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.onDuckDuckGoEmailSignOut(notification)
            }
            .store(in: &emailCancellables)
    }

    private func subscribeToURLInterceptorNotifications() {
        NotificationCenter.default.publisher(for: .urlInterceptSubscription)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                let deepLinkTarget: SettingsViewModel.SettingsDeepLinkSection
                if let redirectURLComponents = notification.userInfo?[TabURLInterceptorParameter.interceptedURLComponents] as? URLComponents {
                    if SubscriptionPurchaseFlowPath.isPlansPath(redirectURLComponents.path) {
                        deepLinkTarget = .subscriptionPlanChangeFlow(redirectURLComponents: redirectURLComponents)
                    } else {
                        deepLinkTarget = .subscriptionFlow(redirectURLComponents: redirectURLComponents)
                    }
                } else {
                    deepLinkTarget = .subscriptionFlow()
                }
                self?.launchSettingsForSubscriptionInterception(deepLinkTarget)

            }
            .store(in: &urlInterceptorCancellables)

        NotificationCenter.default.publisher(for: .dataBrokerProtectionOpenSubscriptionFlow)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                let redirectURLComponents = notification.userInfo?[
                    DataBrokerProtectionSubscriptionFlowParameter.redirectURLComponents
                ] as? URLComponents
                self?.presentDataBrokerProtectionSubscriptionFlow(redirectURLComponents: redirectURLComponents)
            }
            .store(in: &urlInterceptorCancellables)

        NotificationCenter.default.publisher(for: .urlInterceptAIChat)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                let payload = notification.object as? AIChatPayload
                let requestHost = notification.userInfo?[TabURLInterceptorParameter.aiChatRequestHost] as? String
                let requestURL = notification.userInfo?[TabURLInterceptorParameter.aiChatRequestURL] as? URL
                let source = AIChatEntryPointSource.forFrontEndOpenRequest(messageHost: requestHost, pageURL: requestURL)
                    ?? .directURL
                self?.openAIChat(source: source, payload: payload)
            }
            .store(in: &urlInterceptorCancellables)
    }

    private func launchSettingsForSubscriptionInterception(_ deepLinkTarget: SettingsViewModel.SettingsDeepLinkSection) {
        // If Settings is already presented, launchSettings reuses its view model; trigger the deep link explicitly.
        launchSettings(completion: {
            $0.triggerDeepLinkNavigation(to: deepLinkTarget)
        }, deepLinkTarget: deepLinkTarget)
    }

    private func presentDataBrokerProtectionSubscriptionFlow(redirectURLComponents: URLComponents?) {
        let subscriptionFlowViewController = makeSubscriptionFlowViewController(
            redirectURLComponents: redirectURLComponents,
            includesPostPurchaseOnboarding: true,
            subscriptionExperimentAttributionProvider: DefaultSubscriptionExperimentAttributionProvider(featureFlagger: featureFlagger),
            onFlowEvent: nil
        )

        let presenter = topMostPresentedViewController() ?? self
        if let settingsNavigationController = presenter as? SettingsUINavigationController {
            settingsNavigationController.pushViewController(subscriptionFlowViewController, animated: true)
            return
        }

        let navigationController = DataBrokerProtectionSubscriptionFlowNavigationController(
            rootViewController: subscriptionFlowViewController
        )
        presenter.present(navigationController, animated: true)
    }

    /// - Parameters:
    ///   - includesPostPurchaseOnboarding: Whether a purchase can lead into the subscription onboarding.
    ///   - subscriptionExperimentAttributionProvider: The experiments sent with a purchase made in this flow.
    ///   - onFlowEvent: Called with what happens in this flow. A restore still reports if the flow was closed meanwhile.
    ///   - isPresentedFromOnboarding: Whether the onboarding flow presents the paywall, so its error alerts don't point back to Settings.
    private func makeSubscriptionFlowViewController(redirectURLComponents: URLComponents?,
                                                    includesPostPurchaseOnboarding: Bool,
                                                    subscriptionExperimentAttributionProvider: any SubscriptionExperimentAttributionProviding,
                                                    onFlowEvent: ((SubscriptionFlowEvent) -> Void)?,
                                                    isPresentedFromOnboarding: Bool = false) -> UIViewController {
        let subscriptionNavigationCoordinator = SubscriptionNavigationCoordinator()
        let performanceOptimizedPaywallsProvider = DefaultPerformanceOptimizedPaywallsProvider(
            privacyConfigurationManager: userScriptsDependencies.privacyConfigurationManager,
            featureFlagger: featureFlagger
        )
        let subscriptionDebugSettings = SubscriptionDebugSettingsUserDefaultsPersistor(keyValueStore: keyValueStore)
        let context = SubscriptionFlowContext(
            subscriptionManager: AppDependencyProvider.shared.subscriptionManager,
            subscriptionFeatureAvailability: subscriptionFeatureAvailability,
            userScriptsDependencies: userScriptsDependencies,
            internalUserDecider: userScriptsDependencies.internalUserDecider,
            dataBrokerProtectionViewControllerProvider: dbpIOSPublicInterface,
            wideEvent: wideEvent,
            featureFlagger: featureFlagger,
            expirationReminderScheduler: subscriptionExpirationReminderScheduler)
        let purchaseDependencies = SubscriptionPurchaseDependencies(
            subscriptionDataReporter: subscriptionDataReporter,
            tld: AppDependencyProvider.shared.storageCache.tld,
            isDebugOverlayEnabled: subscriptionDebugSettings.isDebugOverlayEnabled,
            performanceOptimizedPaywallsProvider: performanceOptimizedPaywallsProvider,
            onboardingKeyValueStore: includesPostPurchaseOnboarding ? keyValueStore : nil,
            meetsPIRLocaleRequirement: { [weak dbpIOSPublicInterface] in
                dbpIOSPublicInterface?.meetsLocaleRequirement ?? false
            },
            subscriptionExperimentAttributionProvider: subscriptionExperimentAttributionProvider,
            onFlowEvent: onFlowEvent,
            onRequestDuckAIChat: { [weak self] modelID in self?.requestOnboardingDuckAIChat(modelID: modelID) ?? false })
        let viewController = UIHostingController(rootView: SubscriptionContainerViewFactory.makeView(
            for: .makePlanOrSubscribeFlow(redirectURLComponents: redirectURLComponents, dependencies: purchaseDependencies),
            context: context,
            navigationCoordinator: subscriptionNavigationCoordinator
        ).environment(\.isPaywallPresentedFromOnboarding, isPresentedFromOnboarding))
        viewController.view.backgroundColor = UIColor(designSystemColor: .surface)
        return viewController
    }

    /// Dismisses whatever's presented, then opens Duck.ai chat from the subscription onboarding flow.
    /// - Returns: Always `true`; a `weak self` caller sees `false` only once `self` is deallocated.
    func requestOnboardingDuckAIChat(modelID: String?) -> Bool {
        dismiss(animated: true) {
            self.openAIChat(source: .subscriptionOnboarding, flowType: .mobileAppOnboarding, modelId: modelID)
        }
        return true
    }

    private func subscribeToSettingsDeeplinkNotifications() {
        NotificationCenter.default.publisher(for: .settingsDeepLinkNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self else { return }
                let rawCallback = notification.userInfo?[SettingsDeepLinkUserInfoKey.onPresented]
                assert(rawCallback == nil || rawCallback is SettingsDeepLinkCallback, "onPresented must be a SettingsDeepLinkCallback")
                let onPresented = (rawCallback as? SettingsDeepLinkCallback)?.onPresented
                let handleSettingsDeepLink = {
                    self.handleSettingsDeepLink(notification, onPresented: onPresented)
                }
                if let presentedViewController {
                    if !(presentedViewController is SettingsUINavigationController) {
                        presentedViewController.dismiss(animated: true, completion: handleSettingsDeepLink)
                        return
                    }
                }
                
                handleSettingsDeepLink()
            }
            .store(in: &settingsDeepLinkcancellables)
    }
    
    private func handleSettingsDeepLink(_ notification: Notification, onPresented: (() -> Void)? = nil) {
        switch notification.object as? SettingsViewModel.SettingsDeepLinkSection {
        
        case .duckPlayer:
            let deepLinkTarget: SettingsViewModel.SettingsDeepLinkSection
                deepLinkTarget = .duckPlayer
            launchSettings(deepLinkTarget: deepLinkTarget)
        case .subscriptionFlow(let components):
            launchSettings(completion: { _ in onPresented?() },
                           deepLinkTarget: .subscriptionFlow(redirectURLComponents: components))
        case .subscriptionPlanChangeFlow(let components):
            launchSettings(deepLinkTarget: .subscriptionPlanChangeFlow(redirectURLComponents: components))
        case .subscriptionSettings:
            launchSettings(deepLinkTarget: .subscriptionSettings)
        case .restoreFlow:
            launchSettings(deepLinkTarget: .restoreFlow)
        default:
            return
        }
    }

    private func subscribeToAIChatSettingsEvents() {
        NotificationCenter.default.publisher(for: .aiChatSettingsChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.mobileCustomization.refreshAvailability()
                self?.applyCustomizationState()
                self?.refreshOmniBar()
                WidgetCenter.shared.reloadAllTimelines()
            }
            .store(in: &aiChatCancellables)
    }

    private func subscribeToAIChatResponseEvents() {
        NotificationCenter.default.publisher(for: .aiChatResponseReceived)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.showFireDialogAfterAIChatResponseIfReady()
            }
            .store(in: &aiChatCancellables)
    }

    /// Closes background tabs still showing chats the user deleted. Posted on the main actor, so it runs synchronously.
    private func subscribeToDeletedAIChats() {
        NotificationCenter.default.publisher(for: .aiChatsDeletedByUser)
            .sink { [weak self] notification in
                guard let self,
                      let chatIDs = notification.userInfo?[AIChatsDeletedByUser.chatIDsKey] as? Set<String>,
                      let isFireMode = notification.userInfo?[AIChatsDeletedByUser.isFireModeKey] as? Bool else { return }
                let mode: BrowsingMode = isFireMode ? .fire : .normal
                let tabs = self.tabManager.backgroundTabs(showingChatIDs: chatIDs, in: mode)
                guard !tabs.isEmpty else { return }
                self.closeTabs(tabs, in: self.tabManager.tabsModel(for: mode)) { _ in true }
            }
            .store(in: &aiChatCancellables)
    }

    private func subscribeToHomeButtonSettingsEvents() {
        NotificationCenter.default.publisher(for: AppUserDefaults.Notifications.showHomeButtonOnIPadChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshOmniBar()
            }
            .store(in: &settingsCancellables)
    }

    private func subscribeToRefreshButtonSettingsEvents() {
        NotificationCenter.default.publisher(for: AppUserDefaults.Notifications.refreshButtonSettingsChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshOmniBar()
            }
            .store(in: &settingsCancellables)
    }

    private func subscribeToNetworkProtectionEvents() {
        if !featureDiscovery.wasUsedBefore(.vpn) {
            // If the VPN was used before we don't care about this notification any more
            NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)
                .sink { [weak self] notification in
                    self?.onVPNStatusDidChange(notification)
                }.store(in: &vpnCancellables)
        }

        // Subscribe to app foreground events to check entitlements
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Logger.networkProtection.log("App foreground notification received, checking entitlements")
                guard let self else { return }
                self.performClientCheck(trigger: .appForegrounded)
            }
            .store(in: &vpnCancellables)

        NotificationCenter.default.publisher(for: .accountDidSignIn)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.onNetworkProtectionAccountSignIn(notification)
            }
            .store(in: &vpnCancellables)

        NotificationCenter.default.publisher(for: .entitlementsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.onEntitlementsChange(notification)
            }
            .store(in: &vpnCancellables)

        NotificationCenter.default.publisher(for: .accountDidSignOut)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.onNetworkProtectionAccountSignOut(notification)
            }
            .store(in: &vpnCancellables)

        NotificationCenter.default.publisher(for: .vpnEntitlementMessagingDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.onNetworkProtectionEntitlementMessagingChange()
            }
            .store(in: &vpnCancellables)

        let notificationCallback: CFNotificationCallback = { _, _, name, _, _ in
            if let name {
                NotificationCenter.default.post(name: Notification.Name(name.rawValue as String),
                                                object: nil)
            }
        }

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque()),
                                        notificationCallback,
                                        Notification.Name.vpnEntitlementMessagingDidChange.rawValue as CFString,
                                        nil, .deliverImmediately)
    }

    private func subscribeToUnifiedFeedbackNotifications() {
        feedbackCancellable = NotificationCenter.default.publisher(for: .unifiedFeedbackNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in
                DispatchQueue.main.async { [weak self] in
                    guard let navigationController = self?.presentedViewController as? UINavigationController else { return }
                    navigationController.popToRootViewController(animated: true)
                    ActionMessageView.present(message: UserText.vpnFeedbackFormSubmittedMessage,
                                              presentationLocation: .withoutBottomBar)
                }
            }
    }

    private func onVPNStatusDidChange(_ notification: Notification) {
        guard let session = (notification.object as? NETunnelProviderSession),
           session.status == .connected else {
            return
        }
        self.featureDiscovery.setWasUsedBefore(.vpn)
    }

    private func onNetworkProtectionEntitlementMessagingChange() {
        if tunnelDefaults.showEntitlementAlert {
            presentExpiredEntitlementAlert()
        }

        presentExpiredEntitlementNotification()
    }

    private func presentExpiredEntitlementAlert() {
        let alertController = CriticalAlerts.makeExpiredEntitlementAlert { [weak self] in
            PixelKit.fire(Pixel.Event.vpnAccessRevokedAlertSubscribeButtonClicked)
            self?.segueToDuckDuckGoSubscription(origin: SubscriptionFunnelOrigin.vpnAccessRevokedAlert.rawValue)
        }
        dismiss(animated: true) {
            PixelKit.fire(Pixel.Event.vpnAccessRevokedAlertShown)
            self.present(alertController, animated: true) {
                self.tunnelDefaults.showEntitlementAlert = false
            }
        }
    }

    private func presentExpiredEntitlementNotification() {
        let presenter = VPNNotificationsPresenterTogglableDecorator(
            settings: AppDependencyProvider.shared.vpnSettings,
            defaults: .networkProtectionGroupDefaults,
            wrappee: NetworkProtectionUNNotificationPresenter()
        )
        presenter.showEntitlementNotification()
    }

    @objc
    private func onNetworkProtectionAccountSignIn(_ notification: Notification) {
        Task {
            let subscriptionManager = AppDependencyProvider.shared.subscriptionManager
            let isSubscriptionActive = (try? await subscriptionManager.getSubscription())?.isActive

            PixelKit.fire(
                VPNSubscriptionStatusPixel.signedIn(
                    isSubscriptionActive: isSubscriptionActive,
                    sourceObject: notification.object),
                frequency: .dailyAndCount)
            tunnelDefaults.resetEntitlementMessaging()
            Logger.networkProtection.info("[NetP Subscription] Reset expired entitlement messaging")
        }
    }

    var networkProtectionTunnelController: NetworkProtectionTunnelController {
        AppDependencyProvider.shared.networkProtectionTunnelController
    }

    private func performClientCheck(trigger: VPNSubscriptionClientCheckPixel.Trigger) {
        Task {
            do {
                let isSubscriptionActive = (try? await subscriptionManager.getSubscription())?.isActive
                let hasEntitlement = try await subscriptionManager.isFeatureEnabled(.networkProtection)

                if !hadVPNEntitlements && hasEntitlement {
                    PixelKit.fire(
                        VPNSubscriptionClientCheckPixel.vpnFeatureEnabled(
                            isSubscriptionActive: isSubscriptionActive,
                            trigger: trigger),
                        frequency: .dailyAndCount)
                    
                    hadVPNEntitlements = hasEntitlement
                } else if hadVPNEntitlements && !hasEntitlement {
                    PixelKit.fire(
                        VPNSubscriptionClientCheckPixel.vpnFeatureDisabled(
                            isSubscriptionActive: isSubscriptionActive,
                            trigger: trigger),
                        frequency: .dailyAndCount)
                    
                    hadVPNEntitlements = hasEntitlement
                }
            } catch {
                await handleClientCheckFailure(error: error, trigger: trigger)
            }
        }
    }

    private func handleClientCheckFailure(error: Error, trigger: VPNSubscriptionClientCheckPixel.Trigger) async {
        let isSubscriptionActive = (try? await subscriptionManager.getSubscription())?.isActive
        
        PixelKit.fire(
            VPNSubscriptionClientCheckPixel.failed(
                isSubscriptionActive: isSubscriptionActive,
                trigger: trigger,
                error: error),
            frequency: .daily)
    }

    func checkSubscriptionEntitlements() {
        performClientCheck(trigger: .appStartup)
    }

    @objc
    private func onEntitlementsChange(_ notification: Notification) {
        Task {
            guard let userInfo = notification.userInfo,
                  let payload = EntitlementsDidChangePayload(notificationUserInfo: userInfo) else {
                assertionFailure("Missing entitlements payload")
                Logger.subscription.fault("Missing entitlements payload")
                return
            }

            let userInitiatedSignOut = (userInfo[EntitlementsDidChangePayload.userInitiatedEntitlementChangeKey] as? Bool) ?? false
            let hasVPNEntitlements = payload.entitlements.contains(.networkProtection)
            let isSubscriptionActive = (try? await subscriptionManager.getSubscription())?.isActive

            if hasVPNEntitlements {
                PixelKit.fire(
                    VPNSubscriptionStatusPixel.vpnFeatureEnabled(
                        isSubscriptionActive: isSubscriptionActive,
                        sourceObject: notification.object),
                    frequency: .dailyAndCount)
            } else {
                PixelKit.fire(
                    VPNSubscriptionStatusPixel.vpnFeatureDisabled(
                        isSubscriptionActive: isSubscriptionActive,
                        sourceObject: notification.object),
                    frequency: .dailyAndCount)

                // Suppress entitlement messaging before stopping the VPN during user-initiated sign-out.
                // This prevents the extension from showing the "subscription expired" alert when it
                // detects the missing token. The suppress flag is checked in enableEntitlementMessaging().
                if userInitiatedSignOut {
                    tunnelDefaults.suppressEntitlementMessaging = true
                } else if await networkProtectionTunnelController.isInstalled {
                    tunnelDefaults.enableEntitlementMessaging()
                }

                await networkProtectionTunnelController.stop()

                if userInitiatedSignOut {
                    await networkProtectionTunnelController.removeVPN(reason: .signedOut)
                    tunnelDefaults.suppressEntitlementMessaging = false
                } else {
                    await networkProtectionTunnelController.removeVPN(reason: .entitlementCheck)
                }
            }

            hadVPNEntitlements = hasVPNEntitlements
        }
    }

    @objc
    private func onNetworkProtectionAccountSignOut(_ notification: Notification) {
        Task {
            let subscriptionManager = AppDependencyProvider.shared.subscriptionManager
            let isSubscriptionActive = (try? await subscriptionManager.getSubscription())?.isActive

            PixelKit.fire(
                VPNSubscriptionStatusPixel.signedOut(
                    isSubscriptionActive: isSubscriptionActive,
                    sourceObject: notification.object),
                frequency: .dailyAndCount)

            // Suppress entitlement messaging to prevent the "subscription expired" alert
            // from appearing during user-initiated sign-out.
            tunnelDefaults.suppressEntitlementMessaging = true

            await networkProtectionTunnelController.prepareForVPNRemoval()
            await networkProtectionTunnelController.stop()
            await networkProtectionTunnelController.removeVPN(reason: .signedOut)

            tunnelDefaults.suppressEntitlementMessaging = false
        }
    }

    @objc
    private func onDuckDuckGoEmailSignIn(_ notification: Notification) {
        fireEmailPixel(.emailEnabled, notification: notification)
        if let object = notification.object as? EmailManager,
           let emailManager = syncDataProviders.settingsAdapter.emailManager,
           object !== emailManager {

            syncService.scheduler.notifyDataChanged()
        }
    }
    
    @objc
    private func onDuckDuckGoEmailSignOut(_ notification: Notification) {
        fireEmailPixel(.emailDisabled, notification: notification)
        presentEmailProtectionSignInAlertIfNeeded(notification)
        if let object = notification.object as? EmailManager,
           let emailManager = syncDataProviders.settingsAdapter.emailManager,
           object !== emailManager {

            syncService.scheduler.notifyDataChanged()
        }
    }

    private func presentEmailProtectionSignInAlertIfNeeded(_ notification: Notification) {
        guard let userInfo = notification.userInfo as? [String: String],
            userInfo[EmailManager.NotificationParameter.isForcedSignOut] != nil else {
            return
        }
        let alertController = CriticalAlerts.makeEmailProtectionSignInAlert()
        dismiss(animated: true) {
            self.present(alertController, animated: true, completion: nil)
        }
    }

    private func fireEmailPixel(_ pixel: Pixel.Event, notification: Notification) {
        var pixelParameters: [String: String] = [:]
        
        if let userInfo = notification.userInfo as? [String: String], let cohort = userInfo[EmailManager.NotificationParameter.cohort] {
            pixelParameters[PixelParameters.emailCohort] = cohort
        }
        
        PixelKit.fire(pixel, options: .parameters(pixelParameters))
    }

    /// `source` has no default on purpose: the compiler enumerates every entry
    /// path, so a new Duck.ai entry point can't ship without attribution.
    func openAIChat(source: AIChatEntryPointSource,
                    _ query: String? = nil,
                    autoSend: Bool = false,
                    payload: Any? = nil,
                    flowType: AIChatOnboardingFlowType = .default,
                    tools: [AIChatRAGTool]? = nil,
                    modelId: String? = nil,
                    reasoningEffort: AIChatReasoningEffort? = nil,
                    attachments: AIChatPromptAttachments = .none,
                    reportsNewTab: Bool? = nil,
                    forcesNewTab: Bool = false,
                    fromDeepLink: Bool = false,
                    termsAccepted: Bool = false,
                    nativePromptFlow: DuckAIPromptFlowStart? = nil) {

        openAIChat(source: source, query, autoSend: autoSend, payload: payload, flowType: flowType,
                   tools: tools, modelId: modelId, reasoningEffort: reasoningEffort,
                   attachments: attachments, reportsNewTab: reportsNewTab, forcesNewTab: forcesNewTab,
                   fromDeepLink: fromDeepLink, termsAccepted: termsAccepted, nativePromptFlow: nativePromptFlow,
                   tabAttachmentRequest: nil)
    }

    func openAIChat(source: AIChatEntryPointSource,
                    _ query: String? = nil,
                    autoSend: Bool = false,
                    payload: Any? = nil,
                    flowType: AIChatOnboardingFlowType = .default,
                    tools: [AIChatRAGTool]? = nil,
                    modelId: String? = nil,
                    reasoningEffort: AIChatReasoningEffort? = nil,
                    attachments: AIChatPromptAttachments = .none,
                    reportsNewTab: Bool? = nil,
                    forcesNewTab: Bool = false,
                    fromDeepLink: Bool = false,
                    termsAccepted: Bool = false,
                    nativePromptFlow: DuckAIPromptFlowStart? = nil,
                    tabAttachmentRequest: MultiTabAttachmentRequest?,
                    voice: Bool = false) {

        // A query means the user asked something and a response is what they are waiting for;
        // without one they are only opening the chat surface.
        newTabPageSessionInstrumentation.visitEnded(terminalAction: query == nil ? .loadDuckai : .loadDuckaiResponse)

        openAIChatInTab(
            source: source,
            query,
            autoSend: autoSend,
            payload: payload,
            flowType: flowType,
            tools: tools,
            modelId: modelId,
            reasoningEffort: reasoningEffort,
            attachments: attachments,
            reportsNewTab: reportsNewTab,
            forcesNewTab: forcesNewTab,
            fromDeepLink: fromDeepLink,
            termsAccepted: termsAccepted,
            nativePromptFlow: nativePromptFlow,
            tabAttachmentRequest: tabAttachmentRequest,
            voice: voice
        )
    }

    /// `chatState` overrides how the entry wide event reads it, for an entry that starts a new chat in the tab on screen.
    /// Returns the source reported, which the caller stamps on the tab so its prompts report it too.
    @discardableResult
    func fireAIChatEntryPointPixel(source: AIChatEntryPointSource, opensNewTab: Bool, hasPrompt: Bool, voice: Bool = false,
                                   chatState: DuckAIEntryWideEventData.ChatState? = nil,
                                   additionalPixelParameters: [String: String] = [:]) -> AIChatEntryPointSource {
        let source = takeOnboardingPromoSource(for: source)
        AIChatEntryPointPixel.fire(source: source,
                                   duckAIEnabled: aiChatSettings.isAIChatEnabled,
                                   toggleEnabled: aiChatSettings.isAIChatSearchInputUserSettingsEnabled,
                                   opensNewTab: opensNewTab,
                                   hasPrompt: hasPrompt,
                                   voice: voice,
                                   additionalParameters: additionalPixelParameters)
        let surface = DuckAIEntryWideEventData.Surface(source: source, opensNewTab: opensNewTab,
                                                       opensInSidebar: opensContextualSurfaceInSidebar)
        // A tab entry reads its chat state once its Duck.ai tab is shown.
        let sheetChatState: DuckAIEntryWideEventData.ChatState? = surface.isContextual
            ? (currentTab?.hasContextualChatToReopen == true ? .existing : .new)
            : nil
        duckAIEntryInstrumentation.entryStarted(source: source, hasPrompt: hasPrompt, voice: voice, surface: surface,
                                                chatState: chatState ?? sheetChatState)
        if surface.isContextual {
            // Gives the sheet entry the page it opened on, so it can notice that page changing later.
            reportDuckAISessionCurrentTab()
        }
        return source
    }

    /// An address-bar prompt from the tab onboarding's Try Duck.ai opened reports the promo; any entry clears it.
    private func takeOnboardingPromoSource(for source: AIChatEntryPointSource) -> AIChatEntryPointSource {
        defer { onboardingPromoTab = nil }
        guard let promoTab = onboardingPromoTab,
              promoTab === tabManager.currentTabsModel.currentTab,
              promoTab.link == nil,
              source == .addressBarPrompt || source == .ipadTogglePrompt
        else { return source }
        return .onboardingCompletionPromo
    }

    func stampDuckAIEntrySourceOnCurrentTab(_ source: AIChatEntryPointSource) {
        tabManager.currentTabsModel.currentTab?.duckAIEntrySource = source
    }

    /// Reads the tab model, not `currentTab`: home tabs have no `TabViewController`, so
    /// resolving through the controller reports every NTP prompt as `unknown`.
    func currentPromptPageType() -> UnifiedToggleInputPromptPageType {
        tabManager.currentTabsModel.currentTab?.promptPageType ?? .unknown
    }

    func currentUsageContext() -> UsageContext? {
        usageContextProvider.currentContext
    }

    /// Voice requested from the address bar (iPad) or Unified Input.
    func onDuckAIVoiceModeRequested() {
        startDuckAIVoiceMode(from: .addressBar, entrySource: isPad ? .ipadTogglePrompt : .addressBarPrompt)
    }

    /// `opensNewTabOverContent` keeps voice from replacing the current page when Unified Input would load it in place.
    /// `staysInCurrentTab` loads voice in the current tab even over content, for an empty Duck.ai chat that voice replaces.
    func startDuckAIVoiceMode(from source: VoiceEntryPointSource, entrySource: AIChatEntryPointSource,
                              opensNewTabOverContent: Bool = false, staysInCurrentTab: Bool = false) {
        pixelFiring?.fire(Pixel.Event.voiceEntryPointTapped, options: .parameters([PixelParameters.source: source.rawValue]))
        if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.barUsedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        postIdleSessionInstrumentation.duckAIOpenedWithoutPrompt()
        openAIChatInVoiceMode(source: entrySource, fromDeepLink: false, opensNewTabOverContent: opensNewTabOverContent,
                              staysInCurrentTab: staysInCurrentTab)
    }

    func openAIVoiceChatFromDeepLink(source: AIChatEntryPointSource) {
        openAIChatInVoiceMode(source: source, fromDeepLink: true)
    }

    private func openAIChatInVoiceMode(source: AIChatEntryPointSource, fromDeepLink: Bool, opensNewTabOverContent: Bool = false,
                                       staysInCurrentTab: Bool = false) {
        guard !presentNoMicPermissionReminderIfNeeded() else { return }

        // Voice mode bypasses `openAIChat`, so fire the entry pixel directly.
        openAIChatVoiceModeInTab(source: source, fromDeepLink: fromDeepLink, opensNewTabOverContent: opensNewTabOverContent,
                                 staysInCurrentTab: staysInCurrentTab)
    }

    /// The microphone check every voice start makes first.
    /// - Returns: whether it showed the reminder instead, so voice mustn't start.
    func presentNoMicPermissionReminderIfNeeded() -> Bool {
        if let reminder = NoMicPermissionAlert.buildVoiceChatReminderIfNeeded(
            isSitePermissionsEnabled: tabManager.isSitePermissionsEnabled,
            microphoneAuthorization: AVCaptureDevice.authorizationStatus(for: .audio),
            onAction: { [weak self] action in
                self?.dismiss(animated: true) {
                    guard action == .changePermissions,
                          let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
            }) {
            present(reminder, animated: true)
            return true
        }
        return false
    }

    private func openAIChatVoiceModeInTab(source: AIChatEntryPointSource, fromDeepLink: Bool = false, opensNewTabOverContent: Bool = false,
                                          staysInCurrentTab: Bool = false) {
        guard tabManager.current(createIfNeeded: true) != nil else {
            assertionFailure("openAIChatVoiceModeInTab: no current tab available")
            return
        }

        guard let currentTab else { return }

        // Voice mode has no on-screen input; dismiss the keyboard before either branch loads.
        unifiedToggleInputCoordinator?.dismissOmnibarKeyboard()

        // Voice always opens a new tab over existing content (chat included) — voice over a chat would replace the prior conversation. NTP stays in-place via `link != nil`.
        let hasContent = currentTab.tabModel.link != nil
        let openInNewTab = hasContent && !staysInCurrentTab && (unifiedToggleInputFeature.isAvailable || fromDeepLink || opensNewTabOverContent)
        let source = fireAIChatEntryPointPixel(source: source, opensNewTab: openInNewTab, hasPrompt: false, voice: true)

        if openInNewTab {
            let voiceURL = currentTab.aiChatContentHandler.buildVoiceModeURL()
            loadUrlInNewTab(voiceURL, inheritedAttribution: nil, voiceMode: true,
                            entrance: fromDeepLink ? .fromOutsideTheApp : .grows) { $0.duckAIEntrySource = source }
            if fromDeepLink {
                // Collapse the input that was auto-expanded for the restored tab.
                // This cancels any pending async activateInput because showCollapsed
                // sets displayState to .collapsed, failing the guard in showExpanded's
                // async block.
                unifiedToggleInputCoordinator?.showCollapsed()
            }
            return
        }

        stampDuckAIEntrySourceOnCurrentTab(source)
        prepareTabForRequest {
            currentTab.loadVoiceMode()
        }
    }
    
    /// Loads AI Chat into the current tab, creating one if needed. Selects the tab when done.
    ///
    /// - Parameters:
    ///   - query: Optional initial query to send to AI Chat
    ///   - autoSend: Whether to automatically send the query
    ///   - payload: Optional payload data for AI Chat
    ///   - flowType: Optional onboarding flow type to hand off to Duck.ai.
    ///   - tools: Optional RAG tools available in AI Chat
    ///   - modelId: Optional model ID to use for AI Chat
    private func openAIChatInTab(source: AIChatEntryPointSource,
                                 _ query: String? = nil,
                                 autoSend: Bool = false,
                                 payload: Any? = nil,
                                 flowType: AIChatOnboardingFlowType = .default,
                                 tools: [AIChatRAGTool]? = nil,
                                 modelId: String? = nil,
                                 reasoningEffort: AIChatReasoningEffort? = nil,
                                 attachments: AIChatPromptAttachments = .none,
                                 reportsNewTab: Bool? = nil,
                                 forcesNewTab: Bool = false,
                                 fromDeepLink: Bool = false,
                                 termsAccepted: Bool = false,
                                 nativePromptFlow: DuckAIPromptFlowStart? = nil,
                                 tabAttachmentRequest: MultiTabAttachmentRequest? = nil,
                                 voice: Bool = false) {
        guard tabManager.current(createIfNeeded: true) != nil else {
            assertionFailure("openAIChatInTab: no current tab available")
            tabAttachmentRequest?.cancel()
            return
        }

        let shouldOpenInNewTab = shouldOpenAIChatInNewTab(forcesNewTab: forcesNewTab, fromDeepLink: fromDeepLink)
        if let tabAttachmentRequest {
            openAIChatWithTabAttachments(query: query ?? "", autoSend: autoSend, payload: payload,
                                         flowType: flowType, tools: tools, modelId: modelId,
                                         reasoningEffort: reasoningEffort, attachments: attachments,
                                         termsAccepted: termsAccepted, source: source,
                                         opensNewTab: shouldOpenInNewTab, request: tabAttachmentRequest)
            return
        }
        guard let currentTab else { return }
        let openingQuery = AIChatOpeningRequest.Query(query: query, autoSend: autoSend, flowType: flowType, tools: tools,
                                                     modelId: modelId, reasoningEffort: reasoningEffort,
                                                     attachments: attachments, termsAccepted: termsAccepted,
                                                     nativePromptFlow: nativePromptFlow)
        let opening = AIChatOpeningRequest(url: openingQuery.url(using: currentTab.aiChatContentHandler),
                                           payload: payload, source: source,
                                           opensNewTab: shouldOpenInNewTab,
                                           prompt: .sharedHandler(openingQuery, reportsNewTab: reportsNewTab, fromDeepLink: fromDeepLink),
                                           isVoice: voice)
        openAIChat(opening, from: currentTab)
    }

    private func openAIChat(_ request: AIChatOpeningRequest, from originatingTab: TabViewController) {
        var request = request
        request.source = fireAIChatEntryPointPixel(source: request.source, opensNewTab: request.reportsNewTab,
                                                   hasPrompt: request.hasEntryPrompt, voice: request.isVoice)
        // Record NTP use before ending the idle session.
        if !request.opensNewTab {
            measureAIChatUseFromNewTabPage(originatingTab)
        }
        if request.shouldMeasureOpening {
            measureAIChatOpening(request)
        }
        if request.opensNewTab {
            originatingTab.contextualOnboardingPresenter.dismissContextualOnboardingIfNeeded(from: originatingTab)
            if case .sharedHandler(let query, _, let fromDeepLink) = request.prompt {
                // This helper preserves deferred opening during clearing and configures the selected recipient in completion.
                if let prompt = query.sharedPrompt { AIChatPromptHandler.shared.setData(prompt) }
                loadUrlInNewTab(request.url, inheritedAttribution: nil,
                                entrance: fromDeepLink ? .fromOutsideTheApp : .grows) { [weak self] tab in
                    self?.prepareTabForDuckAILoad(tab, recipient: self?.currentTab, request: request)
                    self?.updateAIChatSelectedModel(for: request)
                    if let payload = request.payload {
                        self?.currentTab?.aiChatContentHandler.setPayload(payload: payload)
                    }
                }
                return
            }
        }

        let recipient = aiChatRecipient(for: request, from: originatingTab)
        prepareTabForDuckAILoad(recipient.tabModel, recipient: recipient, request: request)
        switch request.prompt {
        case .sharedHandler(let query, _, _):
            prepareTabForRequest {
                recipient.configureAIChatOpening(payload: request.payload)
                if let prompt = query.sharedPrompt { AIChatPromptHandler.shared.setData(prompt) }
                recipient.load(url: request.url)
            }
        case .tabSession(let delivery, _):
            recipient.configureAIChatOpening(payload: request.payload)
            if !request.opensNewTab {
                // Loading cancels any old delivery, so install the new one after navigation begins.
                recipient.load(url: request.url)
                recipient.setInitialAIChatTabAttachmentPrompt(delivery)
            }
            if request.shouldPresent {
                if request.opensNewTab {
                    // The chat tab was added in the background; it only comes into view here, after its prompt is ready.
                    newTabTransitions.open(raisesKeyboard: false) { selectTab(recipient.tabModel) }
                } else {
                    prepareTabForRequest {}
                }
            }
        }
        updateAIChatSelectedModel(for: request)
    }

    private func aiChatRecipient(for request: AIChatOpeningRequest, from originatingTab: TabViewController) -> TabViewController {
        guard request.opensNewTab, case .tabSession(let delivery, let context) = request.prompt else {
            return originatingTab
        }
        // Install before caching, so capacity enforcement cannot evict the recipient without its prompt.
        let recipient = tabManager.add(url: request.url, inBackground: true, inheritedAttribution: nil, in: context.tabsModel) {
            $0.setInitialAIChatTabAttachmentPrompt(delivery)
        }
        recipient.inferredOpenerContext = .external
        if var state = unifiedInputStateStore?.state(for: recipient.tabModel.uid) {
            state.selectedModelID = context.selectedModelID
            state.selectedReasoningMode = context.selectedReasoningMode
            unifiedInputStateStore?.update(state, for: recipient.tabModel.uid)
        }
        return recipient
    }

    private func measureAIChatUseFromNewTabPage(_ tab: TabViewController) {
        if tab.tabModel.link == nil {
            ntpAfterIdleInstrumentation.barUsedFromNTP(afterIdle: tab.tabModel.openedAfterIdle)
        }
    }

    private func measureAIChatOpening(_ request: AIChatOpeningRequest) {
        if request.promptInfo.hasAutoSubmittedPrompt {
            postIdleSessionInstrumentation.sessionEnded(reason: .aiPromptSubmitted, promptOrigin: request.source)
        } else {
            postIdleSessionInstrumentation.duckAIOpenedWithoutPrompt()
        }
    }

    private func updateAIChatSelectedModel(for request: AIChatOpeningRequest) {
        guard request.shouldPresent, let modelID = request.modelID else { return }
        unifiedToggleInputCoordinator?.updateSelectedModel(modelID, origin: openingModelOrigin(of: request.source))
    }

    private func openingModelOrigin(of source: AIChatEntryPointSource) -> UTIOpeningModelOrigin {
        source == .onboarding ? .onboarding : .user
    }

    /// Tags the tab about to load Duck.ai with its door, any address-bar hand-over and the native prompt flow.
    private func prepareTabForDuckAILoad(_ tab: Tab?, recipient: TabViewController?, request: AIChatOpeningRequest) {
        guard let tab else { return }
        tab.duckAIEntrySource = request.source
        // The Recent Chats widget's field opens a new chat ready to type, as the Search widget's field starts a search.
        if request.source == .widgetRecentChats, !request.hasEntryPrompt {
            tab.newChatInputRequest = DuckAINewChatInputRequest()
        }
        markAddressBarPromptHandoverIfNeeded(to: recipient, source: request.source,
                                             isAutoSubmitted: request.promptInfo.hasAutoSubmittedQuery)
        if case .sharedHandler(let query, _, _) = request.prompt {
            startNativeDuckAIPromptFlow(query.nativePromptFlow, in: tab, source: request.source)
        }
    }

    /// The page reports the handed-over prompt as its own, so its prompt pixels need to know it came from the address bar.
    private func markAddressBarPromptHandoverIfNeeded(to tab: TabViewController?, source: AIChatEntryPointSource, isAutoSubmitted: Bool) {
        guard source.handsOverAddressBarPrompt, isAutoSubmitted else { return }
        tab?.duckAIPromptAttribution.addressBarWillHandOverPrompt()
    }

    /// Address-bar search submits outside Unified Input, which fires its own.
    func fireAddressBarQuerySubmittedPixel(queryType: UnifiedToggleInputQueryType) {
        guard !unifiedToggleInputFeature.isAvailable else { return }
        UnifiedToggleInputCoordinatorPixelHelper.fireUnifiedQuerySubmittedPixel(
            surface: .addressBar,
            pageType: currentPromptPageType(),
            isToggleVisible: aiChatAddressBarExperience.shouldShowModeToggle,
            defaultMode: aiChatSettings.defaultOmnibarMode,
            queryType: queryType,
            usageContext: usageContextProvider.currentContext
        )
    }

    /// Classified by what the address bar loads for the text, so it matches the navigation.
    private func addressBarQueryType(for query: String) -> UnifiedToggleInputQueryType {
        URL.makeSearchURL(query: query, queryContext: currentTab?.url)
            .map(UnifiedToggleInputQueryType.init(loading:)) ?? .search
    }

    private func fireAddressBarSubmissionPixel(for suggestion: Suggestion) {
        switch suggestion {
        case .phrase, .unknown:
            fireAddressBarQuerySubmittedPixel(queryType: .search)
        case .website, .bookmark, .historyEntry, .internalPage, .openTab:
            fireAddressBarQuerySubmittedPixel(queryType: .url)
        case .askAIChat:
            break
        }
    }

    /// The "Ask Duck.ai" row auto-sends its text as a prompt, on both platforms.
    private func fireAskDuckAISuggestionPromptSubmittedPixel(prompt: String) {
        UnifiedToggleInputCoordinatorPixelHelper.fireUnifiedPromptSubmittedPixel(
            hasText: true,
            selectedTool: nil,
            attachments: [],
            reasoningMode: nil,
            modelId: nil,
            surface: .addressBar,
            pageType: currentPromptPageType(),
            origin: .suggestionAskAI,
            defaultMode: aiChatSettings.defaultOmnibarMode,
            isFirstPromptNewInstall: featureDiscovery.isFirstDuckAIPromptNewInstall,
            usageContext: usageContextProvider.currentContext,
            addressBarPosition: appSettings.iPhoneAddressBarPosition,
            resubmitOfSearch: unifiedToggleInputCoordinator?.resubmitDelay(of: prompt, mode: .aiChat),
            simplifiedPromptBox: SimplifiedPromptBoxFeature(featureFlagger: featureFlagger).isAvailable
        )
        featureDiscovery.markDuckAIPromptSubmitted()
    }

    private func shouldOpenAIChatInNewTab(forcesNewTab: Bool, fromDeepLink: Bool) -> Bool {
        guard let currentTab, currentTab.tabModel.link != nil else { return false }
        if fromDeepLink || forcesNewTab { return true }
        return AIBoundaryNavigationDecision.forProgrammaticNavigation(
            currentIsAI: currentTab.isAITab,
            currentHasContent: true,
            targetIsAI: true,
            unifiedToggleInputAvailable: unifiedToggleInputFeature.isAvailable
        ) == .openInNewTab
    }

    private func openAIChatWithTabAttachments(query: String,
                                              autoSend: Bool,
                                              payload: Any?,
                                              flowType: AIChatOnboardingFlowType,
                                              tools: [AIChatRAGTool]?,
                                              modelId: String?,
                                              reasoningEffort: AIChatReasoningEffort?,
                                              attachments: AIChatPromptAttachments,
                                              termsAccepted: Bool,
                                              source: AIChatEntryPointSource,
                                              opensNewTab: Bool,
                                              request: MultiTabAttachmentRequest) {
        let openingQuery = AIChatOpeningRequest.Query(query: query, autoSend: autoSend, flowType: flowType, tools: tools,
                                                     modelId: modelId, reasoningEffort: reasoningEffort,
                                                     attachments: attachments, termsAccepted: termsAccepted)
        prepareAIChatWithTabAttachments(openingQuery.nativePrompt, payload: payload, flowType: flowType, source: source,
                                       opensNewTab: opensNewTab, request: request, completion: { _ in })
    }

    func unifiedToggleInputPrepareInitialPrompt(_ prompt: AIChatNativePrompt, request: MultiTabAttachmentRequest,
                                                completion: @escaping (Bool) -> Void) {
        guard tabManager.current(createIfNeeded: true) != nil else {
            request.cancel()
            completion(false)
            return
        }
        recordNewTabPageSessionAction(.hitSubmit)
        newTabPageSessionInstrumentation.visitEnded(terminalAction: .loadDuckaiResponse)
        let opensNewTab = shouldOpenAIChatInNewTab(forcesNewTab: false, fromDeepLink: false)
        prepareAIChatWithTabAttachments(prompt, payload: nil, flowType: .default, source: .addressBarPrompt,
                                       opensNewTab: opensNewTab, request: request, completion: completion)
    }

    private func prepareAIChatWithTabAttachments(_ prompt: AIChatNativePrompt,
                                                 payload: Any?, flowType: AIChatOnboardingFlowType,
                                                 source: AIChatEntryPointSource, opensNewTab: Bool,
                                                 request: MultiTabAttachmentRequest,
                                                 completion: @escaping (Bool) -> Void) {
        guard !clearInProgress, let originatingTab = currentTab else {
            request.cancel()
            completion(false)
            return
        }
        let tabsModel = tabManager.tabsModel(for: originatingTab.tabModel.mode)
        let selectedModelID = unifiedInputStateStore?.state(for: originatingTab.tabModel.uid).selectedModelID
        let selectedReasoningMode = unifiedInputStateStore?.state(for: originatingTab.tabModel.uid).selectedReasoningMode
        let chatURL = originatingTab.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false,
                                                                       flowType: flowType, tools: nil)
        originatingTab.prepareInitialAIChatPrompt(prompt, request: request) { [weak self, weak originatingTab] delivery in
            guard let self, let originatingTab, let delivery, !self.clearInProgress,
                  tabsModel.tabs.contains(where: { $0 === originatingTab.tabModel }) else {
                delivery?.cancel()
                completion(false)
                return
            }
            let shouldPresent = self.currentTab === originatingTab
            completion(true)
            let promptModelID: String?
            if case .query(let query)? = prompt.tool {
                promptModelID = query.modelId
            } else {
                promptModelID = nil
            }
            let context = AIChatOpeningRequest.PreparedContext(tabsModel: tabsModel, shouldPresent: shouldPresent,
                                                                selectedModelID: selectedModelID,
                                                                selectedReasoningMode: selectedReasoningMode,
                                                                promptModelID: promptModelID)
            self.openAIChat(AIChatOpeningRequest(url: chatURL, payload: payload, source: source,
                                                 opensNewTab: opensNewTab, prompt: .tabSession(delivery, context)), from: originatingTab)
        }
    }

    /// Executes the closure if the current tab is an AI tab
    private func performActionIfAITab(_ action: () -> Void) {
        guard currentTab?.isAITab == true else { return }
        action()
    }
    
}

extension MainViewController: FindInPageDelegate {
    
    func updated(findInPage: any FindInPageSearching) {
        guard currentTab?.customFindInPage === findInPage else { return }
        findInPageView?.update(with: findInPage, updateTextField: false)
        scheduleCurrentFindResultVisibility()
    }

}

extension MainViewController: FindInPageViewDelegate {
    
    func done(findInPageView: FindInPageView) {
        findResultVisibilityWorkItem?.cancel()
        if currentTab?.customFindInPage === findInPageView.findInPage {
            currentTab?.releaseCustomFindInPage()
        }
        delegateFindViewport = nil
        updateFindInPagePanGesture()
        viewCoordinator.toolbar.accessibilityElementsHidden = false

        viewCoordinator.showNavigationBarWithBottomPosition()
        chromeManager.reset(animated: false)
        currentTab?.updateWebViewLayoutForKeyboard()
    }
}

extension MainViewController: BrowserChromeDelegate {

    struct ChromeAnimationConstants {
        static let duration = 0.1

        /// Longer than `duration` so the floating capsule morph is legible; the pill grows/moves into
        /// `smoothstep` rather than `easeOutCubic`: cubic front-loads its motion into the first frames,
        /// which used to compress almost all of the (now much wider) bar<->pill crossfade into 2-3
        /// frames; smoothstep spreads it evenly so a fast scroll still renders several blended frames.
        static let morphCollapseDuration = 0.30
        static let morphExpandDuration = 0.34

        /// The top address bar collapses into the pill a little slower than the bottom one, so the
        /// transformation reads as deliberate rather than a snap.
        static let topMorphCollapseDurationMultiplier = 1.25
    }

    var tabBarContainer: UIView {
        viewCoordinator.tabBarContainer
    }

    var omniBar: any OmniBar {
        viewCoordinator.omniBar
    }

    var addressBarChromeView: UIView {
        let barView = omniBar.barView
        guard let toolbar = viewCoordinator.toolbar, barView.isDescendant(of: toolbar) else { return barView }
        return toolbar.capsuleView
    }

    func setUnifiedInputContentOverlaySuppressed(_ suppressed: Bool) {
        guard let coordinator = unifiedToggleInputCoordinator else { return }
        coordinator.setContentOverlaySuppressed(suppressed)
        updateUnifiedInputContentVisibility(for: coordinator)
    }

    private func hideKeyboard(animated: Bool = true) {
        dismissOmniBar(animated: animated)
        _ = findInPageView?.resignFirstResponder()
    }

    func setBarsHidden(_ hidden: Bool, animated: Bool, customAnimationDuration: CGFloat?) {
        if hidden { hideKeyboard() }

        setBarsVisibility(hidden ? 0 : 1.0, animated: animated, animationDuration: customAnimationDuration)
    }

    func resetBars(animated: Bool) {
        chromeManager.reset(animated: animated)
    }

    func recordToolbarRevealBottomTap(from tab: TabViewController) {
        beginToolbarRevealAttempt(from: tab)
    }

    func interruptToolbarRevealAttempt(from tab: TabViewController) {
        guard currentTab === tab else { return }
        interruptToolbarRevealAttempt()
    }

    private func interruptToolbarRevealAttempt() {
        chromeManager?.cancelToolbarRevealScrollAttempt()
        toolbarRevealInstrumentation.interrupt()
    }

    private func makeToolbarRevealScrollAttempt() -> (() -> Void)? {
        guard toolbarRevealInstrumentation.canBeginAttempt,
              let tab = currentTab,
              let state = toolbarRevealState(for: tab), !state.isVisible else { return nil }
        return { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.beginToolbarRevealAttempt(from: tab, initialState: state)
        }
    }

    private func beginToolbarRevealAttempt(from tab: TabViewController,
                                           initialState: ToolbarRevealInstrumentation.State? = nil) {
        guard toolbarRevealInstrumentation.canBeginAttempt,
              let currentState = toolbarRevealState(for: tab) else { return }
        toolbarRevealInstrumentation.begin(state: initialState ?? currentState) { [weak self, weak tab] in
            guard let self, let tab else { return nil }
            return self.toolbarRevealState(for: tab)
        }
    }

    private func toolbarRevealState(for tab: TabViewController) -> ToolbarRevealInstrumentation.State? {
        guard #available(iOS 26, *), isFloatingUIEnabled, currentTab === tab, !tab.isAITab,
              !isInMinimalChromeLayout, !isTabSwitcherTransitionOwningToolbar, tabSwitcherController == nil,
              presentedViewController == nil, unifiedToggleInputCoordinator?.isActive != true,
              !keyboardShowing, !isKeyboardOverlappingContent, !isKeyboardHiding,
              findInPageView?.isHidden != false, !isFindInPageChromeLockActive,
              let window = viewIfLoaded?.window, window.windowScene?.activationState == .foregroundActive,
              let webView = tab.webView, !tab.isLoading, !webView.isHidden, webView.window === window,
              webView.fullscreenState == .notInFullscreen, webView.findInteraction?.isFindNavigatorVisible != true,
              let toolbar = viewCoordinator.toolbar, let navigationBar = viewCoordinator.navigationBarContainer else { return nil }

        func renderedAlpha(of view: UIView) -> CGFloat {
            guard !view.isHidden, view.window === window, window.bounds.intersects(view.convert(view.bounds, to: window)) else { return 0 }
            return view.layer.presentation().map { CGFloat($0.opacity) } ?? view.alpha
        }

        let toolbarAlpha = renderedAlpha(of: toolbar)
        let omnibarContainer: UIView = viewCoordinator.isOmnibarInToolbar ? toolbar : navigationBar
        let omnibarAlpha = min(renderedAlpha(of: omnibarContainer), renderedAlpha(of: omniBar.barView))
        let isVisible = currentBarsVisibility == 1 && toolbarAlpha >= 0.99 && omnibarAlpha >= 0.99

        let scrollView = webView.scrollView
        return .init(isVisible: isVisible,
                     animating: chromeMorphAnimator.isAnimating,
                     scrolling: scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating,
                     delegateAttached: chromeManager.isAttached(to: scrollView))
    }
    
    func setBarsVisibility(_ percent: CGFloat,
                           animated: Bool,
                           animationDuration: CGFloat?,
                           hideTrigger: BrowserChromeHideTrigger?) {
        guard percent == 0 || findInPageView?.isHidden != false else { return }
        if percent > 0 {
            toolbarRevealTipPresenter.dismissCapsuleTip()
        } else if hideTrigger == .menu {
            toolbarRevealTipPresenter.dismissMenuButtonTip()
        }
        applyBarsVisibility(percent, animated: animated, animationDuration: animationDuration, hideTrigger: hideTrigger)
    }

    private func applyBarsVisibility(_ percent: CGFloat,
                                     animated: Bool,
                                     animationDuration: CGFloat?,
                                     hideTrigger: BrowserChromeHideTrigger?) {
        guard isViewLoaded,
              let viewCoordinator,
              viewCoordinator.toolbar != nil,
              viewCoordinator.navigationBarContainer != nil,
              viewCoordinator.tabBarContainer != nil else { return }
        guard !animated || viewIfLoaded?.window != nil else { return }

        lastChromeVisibilityPercent = percent
        updateStatusBarHiddenWithCollapsedBars()

        if percent < 1 {
            if isAddressBarFocused {
                dismissOmniBar()
            }
            _ = findInPageView?.resignFirstResponder()
            hideMenuHighlighter()
        } else {
            showMenuHighlighterIfNeeded()
        }

        let postNotification = percent == 0 || percent == 1

        // The floating capsule morph geometry and its chrome-alpha handoff are non-linear in
        // `percent`, so a single `UIView.animate` (which only interpolates the endpoints) skips the
        // morph and the bars pop/slide in. Drive `percent` frame by frame instead.
        let useMorphScrub = animated
            && isFloatingCapsuleActive
            && !UIAccessibility.isReduceMotionEnabled

        if useMorphScrub {
            chromeMorphAnimator.setTarget(
                percent,
                duration: animationDuration.map(Double.init),
                onProgress: { [weak self] progress in
                    guard let self, self.viewIfLoaded?.window != nil else { return }
                    // Constraint changes schedule their own layout. Alpha and capsule-frame
                    // changes need no root layout pass; UIKit can coalesce the remaining work.
                    self.applyBarsVisibilityState(progress, postChromeVisibilityNotification: false)
                },
                onComplete: { [weak self] in
                    guard let self, let view = self.viewIfLoaded, view.window != nil else { return }
                    let settled = self.lastChromeVisibilityPercent
                    // onProgress already applied the endpoint, including WebKit's final insets.
                    view.layoutIfNeeded()
                    self.postChromeVisibilityNotification(for: settled)
                    self.showToolbarRevealTip(for: hideTrigger)
                })
        } else if animated {
            chromeMorphAnimator.jump(to: percent)
            self.view.layoutIfNeeded()
            UIView.animate(withDuration: animationDuration ?? ChromeAnimationConstants.duration) { [weak self] in
                guard let self, let view = self.viewIfLoaded, view.window != nil else { return }
                self.applyBarsVisibilityState(percent, postChromeVisibilityNotification: postNotification)
                view.layoutIfNeeded()
            } completion: { [weak self] finished in
                self?.showToolbarRevealTip(for: hideTrigger, transitionFinished: finished)
            }
        } else {
            chromeMorphAnimator.jump(to: percent)
            applyBarsVisibilityState(percent, postChromeVisibilityNotification: postNotification)

            if isFloatingUIEnabled, percent > 0, percent < 1 {
                self.view.setNeedsLayout()
            } else {
                // Calling this here is important as it causes the layout to run immediately inside current run loop,
                // instead of deferring it until next update block.
                // Late layout after change here could potentially cause a scroll offset update right before the next one,
                // which may cause an infitie loop layout loop in certain scenarios.
                // See https://app.asana.com/1/137249556945/project/414709148257752/task/1208671955053442 for details.
                self.view.layoutIfNeeded()
            }
            showToolbarRevealTip(for: hideTrigger)
        }
    }

    private func showToolbarRevealTip(for trigger: BrowserChromeHideTrigger?, transitionFinished: Bool = true) {
        guard devicePlatform.isIphone, transitionFinished, let trigger, lastChromeVisibilityPercent == 0,
              !toolbarRevealTipPresenter.isMenuButtonTipPresented,
              !floatingDomainCapsuleController.button.isHidden,
              featureFlagger.isFeatureOn(.hideToolbarsMenuItem) else { return }
        let button = floatingDomainCapsuleController.button
        toolbarRevealTipPresenter.show(trigger == .scroll ? .scroll : .menu, from: self, anchoredTo: { [weak button] in button })
    }

    private func updateToolbarMenuTip() {
        if toolbarRevealTipPresenter.isMenuButtonTipPresented {
            updatePresentedToolbarMenuTip(for: currentBarsVisibility)
            return
        }
        guard let tab = currentTab,
              initialToolbarMenuTipAnchor(for: tab) != nil else {
            toolbarRevealTipPresenter.dismissMenuButtonTip(onlyIfPending: true)
            return
        }
        let delay = WebPageTranslationSettings(privacyConfigurationManager: privacyConfigurationManager).bannerDelayMilliseconds
        toolbarRevealTipPresenter.show(.menuButton, from: tab, passthroughView: view, delayMilliseconds: delay, anchoredTo: { [weak self, weak tab] in
            guard let self, let tab else { return nil }
            return initialToolbarMenuTipAnchor(for: tab)
        }) { [weak tab] in
            tab?.toolbarMenuTipDidPresent()
        }
    }

    private var toolbarMenuButton: UIButton? {
        isInMinimalChromeLayout ? omniBar.barView.menuButton : viewCoordinator.menuToolbarButton
    }

    private func updatePresentedToolbarMenuTip(for barsVisibility: CGFloat) {
        guard toolbarRevealTipPresenter.isMenuButtonTipPresented, let tab = currentTab else { return }
        toolbarRevealTipPresenter.updateMenuTipAnchor(toolbarMenuTipAnchor(for: tab, barsVisibility: barsVisibility))
    }

    private func initialToolbarMenuTipAnchor(for tab: TabViewController) -> UIButton? {
        guard tab.isBrowserUiLocked, tab.canRequestHideToolbar, presentedViewController == nil else { return nil }
        return toolbarMenuTipAnchor(for: tab, barsVisibility: currentBarsVisibility)
    }

    private func toolbarMenuTipAnchor(for tab: TabViewController, barsVisibility: CGFloat) -> UIButton? {
        guard tab === currentTab, tab.viewIfLoaded?.window != nil, barsVisibility >= 1, !isAddressBarFocused,
              !isBottomAddressBarHiddenForWebKeyboard, !tab.isTranslationBannerVisible, !tabIsShowingOtherPrompt(tab),
              let button = toolbarMenuButton, button.isEnabled else { return nil }
        return button
    }

    /// Applies the chrome layout/alpha/capsule state for a given visibility `percent`. Extracted so
    /// it can be applied as a single step (legacy `UIView.animate` / non-animated) or per frame by
    /// the floating capsule morph scrub. `.browserChromeVisibilityChanged` is posted only when
    /// requested (the settled 0/1 endpoints), so intermediate scrub frames don't emit it.
    ///
    /// `morphPercent` may run slightly past `0...1` while the morph spring settles; only the shared
    /// bar/pill shape follows it there.
    private func applyBarsVisibilityState(_ morphPercent: CGFloat, postChromeVisibilityNotification: Bool) {
        let percent = morphPercent.clamped(to: 0...1)
        guard isViewLoaded,
              let viewCoordinator,
              let toolbar = viewCoordinator.toolbar,
              let navigationBarContainer = viewCoordinator.navigationBarContainer,
              let tabBarContainer = viewCoordinator.tabBarContainer else { return }

        if isFloatingUIEnabled {
            viewCoordinator.ensureBottomOmnibarAttachedToToolbarIfNeeded()
        }
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        viewCoordinator.constraints.toolbarHeight.constant = toolbar.panelHeight
        let bottomMorphPose = floatingBottomMorphPose(for: morphPercent)
        toolbar.setMorphTransform(bottomMorphPose?.barTransform ?? .identity)
        toolbar.setGlassHandedOff(bottomMorphPose?.isGlassOnPill == true)

        let standaloneCollapseProgress = isFloatingCapsuleActive && !viewCoordinator.isOmnibarInToolbar && !reduceMotion
            && !isInMinimalChromeLayout
            ? 1 - percent
            : 0
        toolbar.setStandaloneCollapseProgress(standaloneCollapseProgress, reduceMotion: reduceMotion)

        updateToolbarConstant(percent)
        updateNavBarConstant(percent)
        if isFloatingUIEnabled {
            chromeManager.followFloatingChromeBottom { self.floatingWebViewObscuredInsets(for: percent).bottom }
        }
        currentTab?.updateWebViewBottomAnchor(for: percent)
        updateFloatingTopNewTabPageInset(for: percent)

        let chromeAlpha = chromeAlpha(for: percent)
        navigationBarContainer.alpha = chromeAlpha
        tabBarContainer.alpha = chromeAlpha
        if isWindowControlsRowEnabled {
            tabsBarController?.setCurrentTabSelectionAlpha(currentTabSelectionAlpha(for: chromeAlpha))
        }
        if !isTabSwitcherTransitionOwningToolbar {
            toolbar.alpha = toolbarAlpha(for: percent)
        }
        updateFloatingDomainCapsuleVisibility(for: morphPercent)
        recordChromeMorphTraceIfNeeded(morphPercent)

        if postChromeVisibilityNotification {
            self.postChromeVisibilityNotification(for: percent)
        }
    }

    private func recordChromeMorphTraceIfNeeded(_ morphPercent: CGFloat) {
        guard let chromeMorphTraceRecorder, isFloatingCapsuleActive else { return }
        chromeMorphTraceRecorder.install(in: view)
        let pill = floatingDomainCapsuleController.button
        let bar: UIView = viewCoordinator.isOmnibarInToolbar ? viewCoordinator.toolbar : viewCoordinator.navigationBarContainer
        chromeMorphTraceRecorder.record(.init(percent: morphPercent,
                                              pillFrame: pill.frame,
                                              pillAlpha: pill.isHidden ? 0 : pill.alpha,
                                              barAlpha: bar.alpha,
                                              bottomObscuredHeight: floatingWebViewBottomObscuredHeight(for: morphPercent),
                                              timestamp: CACurrentMediaTime()))
    }

    private func postChromeVisibilityNotification(for percent: CGFloat) {
        guard percent == 0 || percent == 1 else { return }
        if toolbarRevealInstrumentation.hasPendingAttempt, let tab = currentTab, let state = toolbarRevealState(for: tab) {
            toolbarRevealInstrumentation.didUpdate(state: state)
        }
        NotificationCenter.default.post(
            name: .browserChromeVisibilityChanged,
            object: nil,
            userInfo: ["isHidden": percent == 0]
        )
        if percent == 1 {
            updateToolbarMenuTip()
        }
    }

    func setNavigationBarHidden(_ hidden: Bool) {
        lastChromeVisibilityPercent = hidden ? 0 : 1
        chromeMorphAnimator.cancel()
        if hidden { hideKeyboard() }
        if isFloatingUIEnabled {
            viewCoordinator.ensureBottomOmnibarAttachedToToolbarIfNeeded()
        }

        if viewCoordinator.addressBarPosition.isBottom {
            if hidden {
                viewCoordinator.hideNavigationBarWithBottomPosition()
            } else {
                viewCoordinator.showNavigationBarWithBottomPosition()
            }
        }

        updateNavBarConstant(hidden ? 0 : 1.0)
        // When the omnibar is locked (e.g. dimmed to 0.5 alpha during Duck.ai fire onboarding),
        // skip the chrome-hide alpha reset so we don't overwrite the dim.
        let isOmniBarLocked = !viewCoordinator.omniBar.barView.isUserInteractionEnabled
        let isBottomOmnibarHostedInToolbar = isFloatingUIEnabled && viewCoordinator.addressBarPosition.isBottom && viewCoordinator.isOmnibarInToolbar
        if !isOmniBarLocked && !isBottomOmnibarHostedInToolbar {
            viewCoordinator.omniBar.barView.alpha = hidden ? 0 : 1
        } else if isBottomOmnibarHostedInToolbar {
            // In bottom mode the omnibar is physically hosted inside the toolbar; keep it visible and
            // let toolbar offset/alpha animations own chrome visibility to avoid blank "missing" bars.
            viewCoordinator.omniBar.barView.alpha = 1
        }
        viewCoordinator.tabBarContainer.alpha = hidden ? 0 : 1
        if isWindowControlsRowEnabled {
            tabsBarController?.setCurrentTabSelectionAlpha(hidden ? 0 : 1)
        }
        let keepsStatusBackgroundVisible = isFloatingUIEnabled && viewCoordinator.addressBarPosition.isBottom
        viewCoordinator.statusBackground.alpha = hidden && !keepsStatusBackgroundVisible ? 0 : 1
        updateFloatingDomainCapsuleVisibility(for: hidden ? 0 : 1)
    }

    // Work around a Swift compiler crash when this is inlined from BrowserChromeManager to PullToRefreshViewAdapter.
    @inline(never)
    func setRefreshControlEnabled(_ isEnabled: Bool) {
        currentTab?.setRefreshControlEnabled(isEnabled)
    }

    var canHideBars: Bool {
        if currentTab?.isLoading == true { return false }
        // Keep bars shown on the error page: the webView is hidden, so scroll can't self-heal a stuck-hidden bar.
        if currentTab?.isError == true { return false }
        // Keep the warning page's viewport stable while it scrolls.
        if isFloatingUIEnabled, currentTab?.specialErrorPageNavigationHandler.isSpecialErrorPageVisible == true { return false }
        // Keep bars shown under a contextual onboarding dialog. The classic UI keeps hiding the bars on scroll.
        if isFloatingUIEnabled, currentTab?.daxContextualOnboardingController != nil { return false }
        return !shouldPinChrome && !daxDialogsManager.shouldShowFireButtonPulse
    }

    /// No hide/show bars on scroll. On when bar hides behind web keyboard (else page jerks), while the address bar
    /// is moving, and while the system find-in-page navigator is visible so swipes can't reveal the chrome.
    var isChromeScrollInteractionDisabled: Bool {
        if isAddressBarMoveInProgress { return true }
        if isBottomAddressBarHiddenForWebKeyboard { return true }
        if findInPageView?.isHidden == false { return true }
        if #available(iOS 16.0, *),
           currentTab?.webView.findInteraction?.isFindNavigatorVisible == true {
            return true
        }
        return false
    }

    /// When `true`, the omni bar and toolbar are never hidden on scroll.
    /// iPad-only (the setting is hidden on iPhone); applies in all widths, including narrow Split View / Slide Over.
    private var shouldPinChrome: Bool {
        isPad && appSettings.keepAddressBarVisibleOnIPad
    }

    /// Reveals the chrome immediately if it should now be pinned but is currently hidden.
    private func revealChromeIfPinned() {
        guard shouldPinChrome else { return }
        chromeManager?.reset(animated: true)
    }

    var isToolbarHidden: Bool {
        if isInMinimalChromeLayout {
            return viewCoordinator.navigationBarContainer.alpha < 1
        }
        return viewCoordinator.toolbar.isHidden || viewCoordinator.toolbar.alpha < 1
    }

    var isToolbarHiddenByUser: Bool {
        chromeManager?.isHiddenByUser == true
    }

    var toolbarHeight: CGFloat {
        viewCoordinator.constraints.toolbarHeight.constant
    }

    /// Matches `updateToolbarConstant`, which keeps a hidden or minimal-layout toolbar in place.
    var isToolbarParked: Bool {
        viewCoordinator.toolbar.isHidden || isInMinimalChromeLayout
    }

    var isFloatingChromeEnabled: Bool {
        isFloatingUIEnabled
    }

    var barsMaxHeight: CGFloat {
        let height = max(toolbarHeight, viewCoordinator.omniBar.barView.expectedHeight)
        if isInMinimalChromeLayout && viewCoordinator.addressBarPosition.isBottom {
            return height + view.safeAreaInsets.bottom
        }
        return height
    }

    /// Include glass that floats above the toolbar slot.
    private var floatingToolbarSlotHeight: CGFloat {
        let slotHeight = toolbarHeight + view.safeAreaInsets.bottom
        let capsuleFrame = viewCoordinator.toolbar.restingCapsuleFrame(in: view)
        guard !capsuleFrame.isEmpty else { return slotHeight }
        let capsuleObscuredHeight = view.bounds.maxY - capsuleFrame.minY
        // The slot doesn't match the glass, so measure from the glass and keep fixed footers 4pt above it.
        // The buttons-only toolbar of the top address bar gets only this clearance, not the other spacing.
        let isTopBarToolbar = !isPad && viewCoordinator.addressBarPosition == .top
        if BrowserToolbarView.usesCompactBottomSpacing, viewCoordinator.isOmnibarInToolbar || isTopBarToolbar {
            return max(view.safeAreaInsets.bottom, capsuleObscuredHeight + FloatingDomainCapsuleController.fixedElementClearance)
        }
        return max(slotHeight, capsuleObscuredHeight)
    }

    private func floatingChromeOnScreenFraction(for percent: CGFloat) -> CGFloat {
        FloatingUILayoutPolicy.chromeOnScreenFraction(
            barsVisibilityPercent: percent,
            handoffStart: FloatingDomainCapsuleController.handoffStart
        )
    }

    private func floatingToolbarOnScreenFraction(for percent: CGFloat) -> CGFloat {
        guard isFloatingCapsuleActive,
              viewCoordinator.isOmnibarInToolbar,
              !UIAccessibility.isReduceMotionEnabled else {
            return percent
        }
        return floatingChromeOnScreenFraction(for: percent)
    }

    /// Top-chrome counterpart of `floatingToolbarOnScreenFraction`, for the address bar hosted in the
    /// navigation bar rather than the toolbar.
    private func floatingTopChromeOnScreenFraction(for percent: CGFloat) -> CGFloat {
        guard isFloatingCapsuleActive,
              appSettings.currentAddressBarPosition == .top,
              !UIAccessibility.isReduceMotionEnabled else {
            return percent
        }
        return floatingChromeOnScreenFraction(for: percent)
    }

    /// The minimal chrome bottom bar holds its place through the capsule hand-off, like the top bar.
    private func minimalChromeBottomBarOnScreenFraction(for percent: CGFloat) -> CGFloat {
        guard isFloatingCapsuleActive, !UIAccessibility.isReduceMotionEnabled else { return percent }
        return floatingChromeOnScreenFraction(for: percent)
    }

    private func floatingVisibleToolbarHeight(for barsVisibilityPercent: CGFloat) -> CGFloat {
        guard !viewCoordinator.toolbar.isHidden, !isInMinimalChromeLayout else { return 0 }
        return floatingToolbarSlotHeight * floatingToolbarOnScreenFraction(for: barsVisibilityPercent)
    }

    /// Height obscured by the resting floating domain capsule, measured from the screen bottom, with a
    /// little extra clearance so a page-fixed footer doesn't sit flush against the pill. The capsule
    /// only rests at the bottom in bottom-address-bar mode, and only when it is eligible to show for a
    /// non-empty domain; otherwise a hidden footer should pin straight to the safe area.
    private var floatingBottomCapsuleObscuredHeight: CGFloat {
        guard appSettings.currentAddressBarPosition.isBottom,
              isFloatingCapsuleAvailable,
              let domain = currentFloatingDomainText(),
              !domain.isEmpty else {
            return 0
        }
        return floatingDomainCapsuleController.restObscuredHeightFromScreenEdge(
            for: .bottom,
            safeAreaInsets: view.safeAreaInsets)
            + FloatingDomainCapsuleController.fixedElementClearance
    }

    private func floatingTopCapsuleObscuredHeight(for barsVisibilityPercent: CGFloat) -> CGFloat {
        guard appSettings.currentAddressBarPosition == .top,
              isFloatingCapsuleAvailable,
              let domain = currentFloatingDomainText(),
              !domain.isEmpty else {
            return 0
        }
        return floatingDomainCapsuleController.obscuredHeightFromTop(
            barsVisibilityPercent: barsVisibilityPercent,
            safeAreaInsets: view.safeAreaInsets,
            expandedFrame: floatingBarExpandedFrame(),
            reduceMotion: UIAccessibility.isReduceMotionEnabled || isInMinimalChromeLayout)
            + FloatingDomainCapsuleController.fixedElementClearance
    }

    func floatingWebViewBottomObscuredHeight(for barsVisibilityPercent: CGFloat) -> CGFloat {
        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled, currentTab?.isAITab == true {
            // Voice chat's page fills the screen, so leave it no unpainted strip above the home indicator.
            if aiTabChromeDecision().voiceChromeActive { return 0 }
            let navigationBar = viewCoordinator.navigationBarContainer!
            guard !navigationBar.isHidden,
                  viewCoordinator.unifiedToggleInputContainer?.isHidden == false,
                  navigationBar.bounds.height > 0 else { return view.safeAreaInsets.bottom }
            return max(view.safeAreaInsets.bottom, view.bounds.maxY - navigationBar.frame.minY)
        }
        if viewCoordinator.isWebInputEditing {
            return view.safeAreaInsets.bottom
        }
        // Minimal chrome hides the toolbar: reserve the single bar's height only for a bottom address
        // bar (reclaimed as it scrolls away); a top address bar leaves just the safe area.
        if isInMinimalChromeLayout {
            guard viewCoordinator.addressBarPosition.isBottom else {
                return view.safeAreaInsets.bottom
            }
            let clampedPercent = max(0, min(1, barsVisibilityPercent))
            return max(barsMaxHeight * minimalChromeBottomBarOnScreenFraction(for: clampedPercent),
                       floatingBottomCapsuleObscuredHeight,
                       view.safeAreaInsets.bottom)
        }
        // The bar and the pill are one shrinking shape, so the obscured region shrinks with it.
        let capsuleObscuredHeight = floatingBottomCapsuleObscuredHeight
        if capsuleObscuredHeight > 0, floatingBottomMorphPose(for: barsVisibilityPercent) != nil {
            let clampedPercent = barsVisibilityPercent.clamped(to: 0...1)
            return max(view.safeAreaInsets.bottom,
                       capsuleObscuredHeight + (floatingToolbarSlotHeight - capsuleObscuredHeight) * clampedPercent)
        }
        return FloatingUILayoutPolicy.webViewBottomObscuredHeight(
            barsVisibilityPercent: barsVisibilityPercent,
            toolbarSlotHeight: floatingToolbarSlotHeight,
            visibleToolbarHeight: floatingVisibleToolbarHeight(for: barsVisibilityPercent),
            bottomCapsuleObscuredHeight: floatingBottomCapsuleObscuredHeight,
            safeAreaBottom: view.safeAreaInsets.bottom
        )
    }

    func floatingWebViewObscuredInsets(for barsVisibilityPercent: CGFloat) -> UIEdgeInsets {
        if let insets = delegateFindObscuredInsets { return insets }
        let chromeInsets = floatingBarsObscuredInsets(for: barsVisibilityPercent)
        guard isFloatingUIEnabled, !isKeyboardOwnedByOmnibar else { return chromeInsets }
        return BrowserKeyboardLayout.obscuredInsets(chromeInsets: chromeInsets,
                                                    keyboardFrame: viewCoordinator.isWebInputEditing
                                                        ? floatingWebInputKeyboardFrame
                                                        : view.convert(latestKeyboardFrame, from: nil),
                                                    viewBounds: view.bounds)
    }

    func floatingChromeObscuredInsets(for barsVisibilityPercent: CGFloat) -> UIEdgeInsets? {
        viewCoordinator.isWebInputEditing ? nil : floatingBarsObscuredInsets(for: barsVisibilityPercent)
    }

    private func floatingBarsObscuredInsets(for barsVisibilityPercent: CGFloat) -> UIEdgeInsets {
        // The page runs under iPhone Duo's vertical bar but lays out beside it, as in Safari.
        let verticalBar = BrowserToolbarView.verticalBarInsets(in: view)
        return UIEdgeInsets(top: floatingWebViewTopObscuredHeight(for: barsVisibilityPercent),
                            left: verticalBar.left,
                            bottom: floatingWebViewBottomObscuredHeight(for: barsVisibilityPercent),
                            right: verticalBar.right)
    }

    private var delegateFindObscuredInsets: UIEdgeInsets? {
        guard let webView = currentTab?.webView else { return nil }
        return findInPageObscuredInsets(in: webView)
    }

    func findInPageObscuredInsets(in webView: WKWebView) -> UIEdgeInsets? {
        guard currentTab?.customFindInPage?.isDelegateSessionExperiment == true,
              currentTab?.webView === webView,
              let findInPageView, !findInPageView.isHidden else { return nil }
        let controls = findInPageView.container.convert(findInPageView.container.bounds, to: webView)
        let safeArea = view.convert(view.safeAreaLayoutGuide.layoutFrame, to: webView)
        return UIEdgeInsets(top: max(0, safeArea.minY - webView.bounds.minY), left: 0,
                            bottom: max(0, webView.bounds.maxY - min(safeArea.maxY, controls.minY - 24)), right: 0)
    }

    private func updateDelegateFindViewportIfNeeded() {
        guard currentTab?.customFindInPage?.isDelegateSessionExperiment == true,
              let findInPageView, !findInPageView.isHidden else {
            delegateFindViewport = nil
            return
        }
        let rect = findInPageView.container.convert(findInPageView.container.bounds, to: view)
        guard delegateFindViewport != rect else { return }
        delegateFindViewport = rect
        currentTab?.updateWebViewLayoutForKeyboard()
    }

    /// Read off the card's applied constraints, so it honours the landscape cap and the hidden-chrome
    /// pose, and can't feed back when read during layout. iPhone-only, hence no tabs-bar offset.
    var floatingNewTabPageTopObscuredHeight: CGFloat {
        guard unifiedToggleInputCoordinator?.isActive == true,
              isFloatingUIEnabled,
              // Some poses (the AI-tab collapsed card) swap this out; its constant is stale then.
              viewCoordinator.constraints.navigationBarContainerTop.isActive else { return 0 }
        let cardBottomEdge = view.safeAreaInsets.top
            + viewCoordinator.constraints.navigationBarContainerTop.constant
            + viewCoordinator.constraints.navigationBarContainerHeight.constant
        return appSettings.currentAddressBarPosition == .top ? max(0, cardBottomEdge) : 0
    }

    /// Top region obscured by chrome, shrinking from the omnibar to the resting capsule clearance.
    private func floatingWebViewTopObscuredHeight(for barsVisibilityPercent: CGFloat) -> CGFloat {
        let safeAreaTop = view.safeAreaInsets.top
        guard appSettings.currentAddressBarPosition == .top else { return safeAreaTop }
        if isInMinimalChromeLayout, !isFloatingCapsuleActive {
            let clampedPercent = max(0, min(1, barsVisibilityPercent))
            return max(safeAreaTop + omniBar.barView.expectedHeight * clampedPercent,
                       floatingTopCapsuleObscuredHeight(for: barsVisibilityPercent))
        }
        let expandedChromeHeight = safeAreaTop + omniBar.barView.expectedHeight
        return FloatingUILayoutPolicy.webViewTopObscuredHeight(
            barsVisibilityPercent: barsVisibilityPercent,
            expandedChromeHeight: expandedChromeHeight,
            visibleChromeHeight: expandedChromeHeight * floatingTopChromeOnScreenFraction(for: barsVisibilityPercent),
            topCapsuleObscuredHeight: floatingTopCapsuleObscuredHeight(for: barsVisibilityPercent),
            safeAreaTop: safeAreaTop
        )
    }

    var minimalChromeBottomHeight: CGFloat {
        toolbarHeight + view.safeAreaInsets.bottom
    }

    /// Current visibility fraction of the chrome bars (1.0 = fully visible, 0.0 = hidden).
    /// We track the driven fraction directly rather than reading a container's alpha: with the
    /// floating capsule morph, `chromeAlpha(for:)` keeps the chrome alpha at 0 through the resize
    /// band and only fades it in over `[handoffStart, alphaHandoffEnd]`, so container alpha no longer
    /// reflects the real fraction mid-transition. Call sites that reapply visibility need the true
    /// fraction.
    var currentBarsVisibility: CGFloat {
        chromeMorphAnimator.isAnimating ? chromeMorphAnimator.currentValue.clamped(to: 0...1) : lastChromeVisibilityPercent
    }

    func restoreCurrentBarsVisibilityAfterLayoutRefresh() {
        applyBarsVisibilityState(lastChromeVisibilityPercent, postChromeVisibilityNotification: false)
        view.setNeedsLayout()
    }

    // 1.0 - full size, 0.0 - hidden
    func updateToolbarConstant(_ ratio: CGFloat) {
        var bottomHeight = toolbarHeight
        if viewCoordinator.addressBarPosition.isBottom && !isInMinimalChromeLayout {
            // When position is set to bottom, contentContainer is pinned to top
            // of navigationBarContainer, hence the adjustment.
            // Skip in minimal chrome — nav bar is positioned independently via keyboard constraint.
            bottomHeight += viewCoordinator.navigationBarContainer.frame.height
        }
        bottomHeight += view.safeAreaInsets.bottom
        let slideRatio = floatingToolbarOnScreenFraction(for: ratio)
        // Split-layout (top address bar) slides the pill with a container transform so Liquid Glass
        // and the icons stay locked. Combined bottom chrome still moves the layout slot.
        let usesStandaloneTransformSlide = isFloatingCapsuleActive
            && !viewCoordinator.isOmnibarInToolbar
            && !UIAccessibility.isReduceMotionEnabled
            && !(viewCoordinator.toolbar.isHidden || isInMinimalChromeLayout)
        // Minimal chrome owns the toolbar slot as a permanent offscreen spacer for the bottom
        // address bar, and on iPad the toolbar is permanently hidden (its layout slot would
        // otherwise leave a 49pt gap below the webview). Everywhere else the slot tracks
        // `ratio` (chrome-animator visibility).
        let multiplier = (viewCoordinator.toolbar.isHidden || isInMinimalChromeLayout) ? 1.0 : 1.0 - slideRatio
        viewCoordinator.constraints.toolbarBottom.constant = usesStandaloneTransformSlide ? 0 : bottomHeight * multiplier

        if isInMinimalChromeLayout, viewCoordinator.addressBarPosition.isBottom {
            let navBarHeight = viewCoordinator.navigationBarContainer.frame.height
            let onScreenFraction = minimalChromeBottomBarOnScreenFraction(for: ratio)
            viewCoordinator.navigationBarContainer.transform = CGAffineTransform(translationX: 0, y: navBarHeight * (1.0 - onScreenFraction))
        }
    }

    // 1.0 - full size, 0.0 - hidden
    private func updateNavBarConstant(_ ratio: CGFloat, sharesRow requestedSharesRow: Bool? = nil) {
        let sharesRow = requestedSharesRow ?? sharesWindowControlsRow
        let isTabsBarHidden = viewCoordinator.tabBarContainer.isHidden
        let browserTabsOffset = (isTabsBarHidden ? 0 : viewCoordinator.tabBarContainer.frame.size.height)
        let navBarTopOffset = viewCoordinator.navigationBarContainer.frame.size.height + browserTabsOffset
        // Horizontal adaptation reserves no vertical room when tabs are hidden.
        let windowControlsOffset = (sharesRow && isTabsBarHidden) ? WindowControlsRowLayout.rowHeight(in: view) : 0
        let sharedRowTopSpacing = sharesRow ? MainViewCoordinator.Constants.windowControlsRowTopSpacing : 0
        // Tabs bar and nav bar share one slide fraction so the top chrome stack stays stacked.
        let slideRatio = floatingTopChromeOnScreenFraction(for: ratio)
        if !isTabsBarHidden {
            let topBarsConstant = sharedRowTopSpacing - browserTabsOffset * (1.0 - slideRatio)
            viewCoordinator.constraints.tabBarContainerTop.constant = topBarsConstant
        }
        viewCoordinator.constraints.navigationBarContainerTop.constant =
            sharedRowTopSpacing + windowControlsOffset + browserTabsOffset + -navBarTopOffset * (1.0 - slideRatio)
    }

    private var sharesWindowControlsRow: Bool {
        WindowControlsRowLayout.sharesRow(in: view, isEnabled: isWindowControlsRowEnabled)
    }

    private func updateWindowControlsRowMetricsIfNeeded(sharesRow requestedSharesRow: Bool? = nil, force: Bool = false) {
        guard isWindowControlsRowEnabled else { return }

        let sharesRow = requestedSharesRow ?? sharesWindowControlsRow
        let state = (sharesRow: sharesRow,
                     tabsBarHidden: viewCoordinator.tabBarContainer.isHidden,
                     topInset: WindowControlsRowLayout.topInset(in: view, sharesRow: sharesRow))
        guard force || state != lastWindowControlsRowState else { return }

        lastWindowControlsRowState = state
        viewCoordinator.setChromeSharesWindowControlsRow(state.sharesRow)
        viewCoordinator.setSharedWindowControlsRowVisible(state.sharesRow && !state.tabsBarHidden)
        updateNavBarConstant(lastChromeVisibilityPercent, sharesRow: state.sharesRow)
        let chromeAlpha = chromeAlpha(for: lastChromeVisibilityPercent)
        tabsBarController?.setCurrentTabSelectionAlpha(currentTabSelectionAlpha(for: chromeAlpha))
        view.layoutIfNeeded()
    }

    func handleFavoriteSelected(_ favorite: BookmarkEntity) {
        guard let url = favorite.urlObject else { return }

        // Handle shortcuts for internal testing
        if let favUrl = favorite.url, let url = URL(string: favUrl), internalUserCommands.handle(url: url) {
            dismissSuggestionTray()
            return
        }

        postIdleSessionInstrumentation.sessionEnded(reason: .favoriteSelected)
        recordNewTabPageSessionAction(.tapFavorite)
        newTabPageViewController?.chromeDelegate = nil
        dismissOmniBar()
        favicons.loadFavicon(forDomain: url.host, intoCache: .fireproof, fromCache: .tabs)
        if url.isBookmarklet() {
            // Runs against the current page rather than navigating, so the visit continues.
            executeBookmarklet(url)
        } else {
            endNewTabPageSessionWithLoad(of: url)
            loadUrlRespectingAIBoundary(url, via: .favorite)
        }
        showHomeRowReminder()
    }

    /// `via` names how the user reached the address, so a duck.ai load reports itself as a direct navigation.
    func loadUrlRespectingAIBoundary(_ url: URL,
                                     fromExternalLink: Bool = false,
                                     via: DuckAINavigationVia? = nil,
                                     completion: ((Tab) -> Void)? = nil) {
        let decision = aiBoundaryDecision(for: url)
        let directEntrySource = via.flatMap { reportDuckAIDirectNavigation(to: url, via: $0, opensNewTab: decision == .openInNewTab) }
        let completion = stampingDuckAIEntrySource(directEntrySource, then: completion)
        switch decision {
        case .openInNewTab:
            // Dismiss contextual onboarding before duck.ai opens via UTI.
            if let tab = currentTab {
                tab.contextualOnboardingPresenter.dismissContextualOnboardingIfNeeded(from: tab)
            }
            loadUrlInNewTab(url, inheritedAttribution: nil, fromExternalLink: fromExternalLink,
                            entrance: fromExternalLink ? .fromOutsideTheApp : .grows, completion: completion)
        case .loadInPlace:
            currentTab?.isDuckAIDeepLinkSurfaceRequested = url.isDuckAIChatProtectionOpen
            loadUrl(url, fromExternalLink: fromExternalLink)
            if let currentTab = tabManager.currentTabsModel.currentTab {
                completion?(currentTab)
            }
        }
    }


    func aiBoundaryDecision(for url: URL) -> AIBoundaryNavigationDecision {
        AIBoundaryNavigationDecision.forProgrammaticNavigation(
            currentIsAI: currentTab?.isAITab == true,
            currentHasContent: currentTab?.tabModel.link != nil,
            targetIsAI: url.isDuckAIURL,
            unifiedToggleInputAvailable: unifiedToggleInputFeature.isAvailable
        )
    }

    private func stampingDuckAIEntrySource(_ source: AIChatEntryPointSource?, then completion: ((Tab) -> Void)?) -> ((Tab) -> Void)? {
        guard let source else { return completion }
        return { tab in
            tab.duckAIEntrySource = source
            completion?(tab)
        }
    }

    private func postIdleSubmissionReason(for suggestion: Suggestion) -> ReturnSessionWideEventData.StatusReason {
        switch suggestion {
        case .phrase, .unknown: return .searchSubmitted
        case .askAIChat: return .aiPromptSubmitted
        case .website, .bookmark, .historyEntry, .internalPage, .openTab: return .urlSubmitted
        }
    }

    func handleSuggestionSelected(_ suggestion: Suggestion) {
        fireAddressBarSubmissionPixel(for: suggestion)
        if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.barUsedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        var promptOrigin: AIChatEntryPointSource?
        if case .askAIChat = suggestion {
            promptOrigin = .suggestionAskAI
        }
        postIdleSessionInstrumentation.sessionEnded(reason: postIdleSubmissionReason(for: suggestion), promptOrigin: promptOrigin)
        endNewTabPageSessionWithSuggestion(suggestion)
        newTabPageViewController?.chromeDelegate = nil
        prepareFirstPaintCover(forSuggestion: suggestion)
        dismissOmniBar()
        viewCoordinator.omniBar.cancel()
        switch suggestion {
        case .phrase(phrase: let phrase):
            if let url = URL.makeSearchURL(query: phrase, forceSearchQuery: true) {
                recordDuckAISessionPendingExit(.searchStarted)
                loadUrlRespectingAIBoundary(url)
            } else {
                Logger.lifecycle.error("Couldn't form URL for suggestion: \(phrase, privacy: .public)")
            }

        case .website(url: let url):
            if url.isBookmarklet() {
                executeBookmarklet(url)
            } else {
                loadUrlRespectingAIBoundary(url, via: .suggestion)
            }

        case .bookmark(_, url: let url, _, _):
            loadUrlRespectingAIBoundary(url, via: .bookmark)

        case .historyEntry(_, url: let url, _):
            loadUrlRespectingAIBoundary(url, via: .history)

        case .openTab(title: _, url: let url, tabId: let tabId, _):
            if newTabPageViewController != nil, let tab = tabManager.currentTabsModel.currentTab {
                self.closeTab(tab, allowingKeyboard: false)
            }
            loadUrlInNewTab(url, reuseExisting: tabId.map(ExistingTabReusePolicy.tabWithId) ?? .any, inheritedAttribution: .noAttribution)

        case .askAIChat(let value):
            // We intentionally don't forward the resolved model config: the suggestion is offered
            // from Search mode where the model chip is hidden and the user hasn't chosen a model.
            _ = unifiedToggleInputCoordinator?.prepareExternalPromptSubmission()
            fireAskDuckAISuggestionPromptSubmittedPixel(prompt: value)
            openAIChat(source: .suggestionAskAI, value, autoSend: true,
                       nativePromptFlow: DuckAIPromptFlowStart(userTier: currentDuckAIUserTier))

        case .unknown(value: let value), .internalPage(title: let value, url: _, _):
            assertionFailure("Unknown suggestion: \(value)")
        }

        showHomeRowReminder()
    }
}

// MARK: - OmniBarDelegate Methods
extension MainViewController: OmniBarDelegate {

    func isSuggestionTrayVisible() -> Bool {
        suggestionTrayController?.isShowing == true
    }

    func onSelectFavorite(_ favorite: BookmarkEntity) {
        handleFavoriteSelected(favorite)
    }

    func onEditFavorite(_ favorite: BookmarkEntity) {
        segueToEditBookmark(favorite)
    }

    func onPromptSubmitted(_ query: String, tools: [AIChatRAGTool]?, controlValues: IPadDuckAIControlValues, termsAccepted: Bool) {
        // A Duck.ai submission IS Duck.ai mode — commit that directly rather than re-reading the live
        // toggle, which a refresh-on-submit can reset to the stored last-used before we read it.
        commitToggleMode(.aiChat)

        // Recorded before `openAIChat`, which ends the visit on its own terminal.
        recordNewTabPageSessionAction(.hitSubmit)

        openAIChat(source: .ipadTogglePrompt, query, autoSend: true, tools: tools ?? controlValues.selectedTools,
                   modelId: controlValues.selectedModelId,
                   reasoningEffort: controlValues.selectedReasoningEffort,
                   attachments: controlValues.selectedAttachments,
                   termsAccepted: termsAccepted,
                   nativePromptFlow: DuckAIPromptFlowStart(controlValues: controlValues, tools: tools))
    }

    func onChatHistorySelected(url: URL) {
        recordChatHistorySelection()
        loadChatFromHistory(url)
    }

    /// Ends the instrumentation a chat pick closes and fires its entry pixel, whether the chat then loads or opens in place.
    func recordChatHistorySelection() {
        postIdleSessionInstrumentation.sessionEnded(reason: .chatSelected)
        newTabPageSessionInstrumentation.visitEnded(terminalAction: .loadPreviousChat)

        // Bypasses `openAIChat` (routes via the boundary helper), so fire the entry pixel directly.
        let opensNewTab = AIBoundaryNavigationDecision.forProgrammaticNavigation(
            currentIsAI: currentTab?.isAITab == true,
            currentHasContent: currentTab?.tabModel.link != nil,
            targetIsAI: true,
            unifiedToggleInputAvailable: unifiedToggleInputFeature.isAvailable
        ) == .openInNewTab
        fireAIChatEntryPointPixel(source: .chatHistoryOpenChat, opensNewTab: opensNewTab, hasPrompt: false)
    }

    func loadChatFromHistory(_ url: URL) {
        // Route through boundary helper so NTP transforms in-place; web→chat spawns a new tab; chat→chat stays. Matches `onPromptSubmitted`.
        loadUrlRespectingAIBoundary(url) { $0.duckAIEntrySource = .chatHistoryOpenChat }
    }

    func onViewAllChatsSelected() {
        openAIChatHistory(source: .addressBar)
    }

    func onAIChatQueryUpdated(_ query: String) {
        recordNewTabPageSessionTextEntry(query)
        iPadAIChatQuery = query
        refreshPopoverSuggestions()
    }

    // Arrow keys in Duck.ai mode drive the unified Duck.ai popover (recents + URL hits + Search row).
    func isAIChatSuggestionsNavigationAvailable() -> Bool {
        guard isModeToggleInAIChatMode, !viewCoordinator.suggestionTrayContainer.isHidden else { return false }
        return suggestionTrayController?.popoverMode == .duckAI
            && suggestionTrayController?.popoverDuckAIHasContent == true
    }

    func hasAIChatSuggestionsHighlight() -> Bool {
        suggestionTrayController?.hasDuckAIHighlight ?? false
    }

    func onAIChatSuggestionsMoveSelectionDown() {
        suggestionTrayController?.duckAIKeyboardMoveSelectionDown()
    }

    func onAIChatSuggestionsMoveSelectionUp() {
        suggestionTrayController?.duckAIKeyboardMoveSelectionUp()
    }

    func onAIChatSuggestionsActivateHighlight() -> Bool {
        suggestionTrayController?.activateHighlightedDuckAISuggestion() ?? false
    }

    func onAIChatSuggestionsClearHighlight() {
        guard isModeToggleInAIChatMode else { return }
        suggestionTrayController?.clearDuckAIKeyboardSelection()
    }

    func didRequestCurrentURL() -> URL? {
        return currentTab?.url
    }
    
    func onCustomizableButtonPressed() {
        guard mobileCustomization.state.isEnabled else {
            shareCurrentURLFromAddressBar()
            return
        }

        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self] in
            self?.handleCustomizableAddressBarButtonPressed()
        }
    }

    func selectedSuggestion() -> Suggestion? {
        return suggestionTrayController?.selectedSuggestion
    }

    /// A suggestion picked with the arrow keys and Return.
    func onOmniSuggestionSelected(_ suggestion: Suggestion) {
        AutocompleteSuggestionsPixels().fireClickPixels(
            for: suggestion,
            isExperimentalAIChatExperience: aiChatSettings.isAIChatSearchInputUserSettingsEnabled,
            aiChatDiscoveryParameters: featureDiscovery.addToParams([:], forFeature: .aiChat))
        autocomplete(selectedSuggestion: suggestion)
    }

    func onOmniBarTextEdited(_ text: String) {
        recordNewTabPageSessionTextEntry(text)
    }

    func onOmniQueryUpdated(_ updatedQuery: String) {
        recordNewTabPageSessionTextEntry(updatedQuery)

        // Duck.ai text changes arrive via onAIChatQueryUpdated; don't show search here.
        if isModeToggleInAIChatMode {
            return
        }

        if isPad {
            guard omniBar.isTextFieldEditing || areSuggestionsVisible else { return }
            // iPad: the single authority decides search content for the typed text.
            refreshPopoverSuggestions()
            return
        }

        if updatedQuery.isEmpty {
            if newTabPageViewController != nil || !omniBar.isTextFieldEditing {
                hideSuggestionTray()
            } else {
                let didShow = tryToShowSuggestionTray(.favorites)
                if !didShow {
                    hideSuggestionTray()
                }
            }
        } else {
            tryToShowSuggestionTray(.autocomplete(query: updatedQuery))
        }
    }

    func onOmniQuerySubmitted(_ query: String) {
        guard !openSyncPairingIfNeeded(for: query) else { return }
        fireAddressBarQuerySubmittedPixel(queryType: addressBarQueryType(for: query))
        // A search submission IS search mode — commit directly (see onPromptSubmitted).
        commitToggleMode(.search)
        if !daxDialogsManager.shouldShowFireButtonPulse {
            ViewHighlighter.hideAll()
        }
        // Before the suggestions hide, so the previous page never shows through.
        prepareFirstPaintCover(forQuery: query)
        // Hide suggestion tray before kicking off navigation. refreshOmniBar()
        // queues an async swipe-tabs collection reload via applyWidth(); that
        // reload re-parents the OmniBar cell and fires textFieldDidEndEditing
        // on a later runloop tick, before dismissOmniBar reaches hideSuggestionTray.
        // Hiding the tray up front ensures onEditingEnd sees autocomplete=false
        // and resolves to .dismissed, not .suspended.
        hideSuggestionTray()
        omniBar.cancel()
        if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.barUsedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        postIdleSessionInstrumentation.sessionEnded(reason: postIdleSubmissionReason(for: query))
        recordNewTabPageSessionAction(.hitSubmit)
        if postIdleSubmissionReason(for: query) == .searchSubmitted {
            recordDuckAISessionPendingExit(.searchStarted)
        }
        loadQuery(query, via: .typed)
        hideNotificationBarIfBrokenSitePromptShown()
        showHomeRowReminder()
        fireOnboardingCustomSearchPixelIfNeeded(query: query)
    }

    func onPrivacyIconPressed(isHighlighted: Bool) {
        guard !isSERPPresented else { return }

        // Measure first tap of privacy icon button
        if isHighlighted {
            contextualOnboardingPixelReporter.measurePrivacyDashboardOpenedForFirstTime()
        }
        // Dismiss privacy icon animation when showing privacy dashboard
        dismissPrivacyDashboardButtonPulse()

        if !daxDialogsManager.shouldShowFireButtonPulse {
            ViewHighlighter.hideAll()
        }
        hideSuggestionTray()
        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self] in
            self?.currentTab?.showPrivacyDashboard()
        }
    }

    @objc func onMenuPressed() {
        viewCoordinator.menuToolbarButton.isEnabled = false
        omniBar.cancel()

        // Dismiss privacy icon animation when showing menu
        if !daxDialogsManager.shouldShowPrivacyButtonPulse {
            dismissPrivacyDashboardButtonPulse()
        }

        if !daxDialogsManager.shouldShowFireButtonPulse {
            ViewHighlighter.hideAll()
        }
        performCancel()
        ActionMessageView.dismissAllMessages()
        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self] in
            self?.launchBrowsingMenu()
        }
    }

    private func launchBrowsingMenu() {
        recordNewTabPageSessionAction(.openMenu)
        guard let tab = currentTab ?? tabManager.current(createIfNeeded: true) else {
            return
        }

        // Determine context for menu building
        let context: BrowsingMenuContext
        if newTabPageViewController != nil {
            context = .newTabPage
        } else if devicePlatform.isIphone && tab.isAITab {
            context = .aiChatTab
        } else {
            context = .website
        }
        
        if browsingMenuSheetCapability.isEnabled {
            launchSheetBrowsingMenu(in: context, tabController: tab)
        } else {
            launchDefaultBrowsingMenu(in: context, tabController: tab)
        }

        // Remove view highlighter in this run loop. Menu items will be highlighted after presentation
        ViewHighlighter.hideAll()

        tab.didLaunchBrowsingMenu()

        let modeParam = [PixelParameters.browsingMode: tabManager.currentBrowsingMode.pixelParamValue]
        switch context {
        case .newTabPage:
            PixelKit.fire(Pixel.Event.browsingMenuOpenedNewTabPage, options: .parameters(modeParam))
        case .aiChatTab:
            PixelKit.fire(Pixel.Event.browsingMenuOpened, options: .parameters(modeParam))
            PixelKit.fire(Pixel.Event.aiChatSettingsMenuOpened, frequency: .dailyAndCount)
        case .website:
            PixelKit.fire(Pixel.Event.browsingMenuOpened, options: .parameters(modeParam))

            if tab.isError {
                PixelKit.fire(Pixel.Event.browsingMenuOpenedError)
            }
        }
        productSurfaceTelemetry.menuUsed()
    }

    private func launchDefaultBrowsingMenu(in context: BrowsingMenuContext, tabController tab: TabViewController) {
        let menuEntries: [BrowsingMenuEntry]
        let headerEntries: [BrowsingMenuEntry]

        switch context {
        case .newTabPage:
            menuEntries = tab.buildShortcutsMenu(clearTabsAndData: onFirePressed)
            headerEntries = []

        case .aiChatTab:
            menuEntries = tab.buildAITabMenu()
            headerEntries = tab.buildAITabMenuHeaderContent()

        case .website:
            menuEntries = tab.buildBrowsingMenu(with: menuBookmarksViewModel,
                                                clearTabsAndData: onFirePressed)
            headerEntries = tab.buildBrowsingMenuHeaderContent()
        }

        let browsingMenu: BrowsingMenuViewController =
        BrowsingMenuViewController.instantiate(headerEntries: headerEntries,
                                               menuEntries: menuEntries,
                                               daxDialogsManager: daxDialogsManager)
        browsingMenu.isUsingSingleBar = isUsingSingleBar
        if context == .website {
            refreshOpenBrowsingMenu = { [weak self, weak browsingMenu, weak tab] in
                guard let self, let browsingMenu, let tab else { return }
                browsingMenu.update(menuEntries: tab.buildBrowsingMenu(with: menuBookmarksViewModel,
                                                                       clearTabsAndData: onFirePressed))
            }
        }
        browsingMenu.onDismiss = { wasActionSelected in
            self.refreshOpenBrowsingMenu = nil
            self.browsingMenuDidClose(on: tab)
            self.showMenuHighlighterIfNeeded()
            self.viewCoordinator.menuToolbarButton.isEnabled = true
            if !wasActionSelected {
                PixelKit.fire(Pixel.Event.browsingMenuDismissed)
            }
        }

        let highlightTag = menuHighlightingTag

        let controller = browsingMenu
        let presentationCompletion = {
            guard let highlightTag else { return }
            switch highlightTag {
            case .favorite:
                browsingMenu.highlightAddFavorite()

            case .fire:
                browsingMenu.highlightFireButton()

            case .openBookmarks, .sitePermissions, .newTab, .hideToolbar:
                break
            }
        }

        controller.modalPresentationStyle = .custom

        present(controller, animated: true, completion: presentationCompletion)
    }

    private func launchSheetBrowsingMenu(in context: BrowsingMenuContext, tabController tab: TabViewController) {
        guard var model = tab.buildSheetBrowsingMenu(
            context: context,
            with: menuBookmarksViewModel,
            browsingMenuSheetCapability: browsingMenuSheetCapability,
            clearTabsAndData: onFirePressed
        ) else {
            viewCoordinator.menuToolbarButton.isEnabled = true
            return
        }
        let usesRegularCloseButton = floatingUIManager.isFloatingUIEnabled
        model.usesRegularCloseButton = usesRegularCloseButton

        let highlightTag = menuHighlightingTag
        let presentationCompleted = PassthroughSubject<Void, Never>()
        func makeView(_ model: BrowsingMenuModel) -> BrowsingMenuSheetView {
            BrowsingMenuSheetView(model: model,
                                  headerDataSource: browsingMenuHeaderDataSource,
                                  highlightRowWithTag: highlightTag,
                                  presentationCompleted: presentationCompleted.eraseToAnyPublisher(),
                                  initialScrollTarget: tab.showsHideToolbarMenuDot ? .hideToolbar : nil,
                                  dismissInstantly: isNewTabTransitionEnabled ? { [weak self] in
                                      self?.dismissPresentedSheetInstantly()
                                  } : nil,
                                  onDismiss: { wasActionSelected in
                                      self.refreshOpenBrowsingMenu = nil
                                      self.browsingMenuDidClose(on: tab)
                                      self.showMenuHighlighterIfNeeded()
                                      self.viewCoordinator.menuToolbarButton.isEnabled = true
                                      if !wasActionSelected {
                                          PixelKit.fire(Pixel.Event.browsingMenuDismissed)
                                      }
                                  })
        }

        let controller = BrowsingMenuSheetViewController(rootView: makeView(model))
        if context == .website {
            refreshOpenBrowsingMenu = { [weak self, weak controller, weak tab] in
                guard let self, let controller, let tab,
                      var model = tab.buildSheetBrowsingMenu(context: context,
                                                             with: menuBookmarksViewModel,
                                                             browsingMenuSheetCapability: browsingMenuSheetCapability,
                                                             clearTabsAndData: onFirePressed) else { return }
                model.usesRegularCloseButton = usesRegularCloseButton
                controller.rootView = makeView(model)
            }
        }
        let contentHeight = model.estimatedContentHeight(
            headerDataSource: browsingMenuHeaderDataSource,
            verticalSizeClass: traitCollection.verticalSizeClass
        )

        let initialDetentHeight = model.estimatedInitialDetentHeight(
            headerDataSource: browsingMenuHeaderDataSource,
            verticalSizeClass: traitCollection.verticalSizeClass
        )

        func belowReservedRegions(_ height: CGFloat) -> CGFloat {
            min(height, view.sheetHeightLimitBelowReservedRegions() ?? height)
        }

        func configureSheetPresentationController(_ sheet: UISheetPresentationController) {
            if context == .newTabPage {
                if #available(iOS 16.0, *) {
                    // Medium height capped at the content, so a short menu can't be dragged taller than itself.
                    sheet.detents = [
                        .custom { context in
                            let mediumHeight = UISheetPresentationController.Detent.medium().resolvedValue(in: context) ?? contentHeight
                            return belowReservedRegions(min(contentHeight, mediumHeight))
                        },
                        .custom { _ in belowReservedRegions(contentHeight) }
                    ]
                } else {
                    sheet.detents = [.medium()]
                }
            } else if let openBookmarksVisibleHeight = initialDetentHeight, #available(iOS 16.0, *) {
                func mediumHeight(in context: UISheetPresentationControllerDetentResolutionContext) -> CGFloat {
                    UISheetPresentationController.Detent.medium().resolvedValue(in: context) ?? openBookmarksVisibleHeight
                }
                func fitsWithinMediumHeight(in context: UISheetPresentationControllerDetentResolutionContext) -> Bool {
                    contentHeight <= mediumHeight(in: context)
                }
                sheet.detents = [
                    .custom { context in
                        belowReservedRegions(fitsWithinMediumHeight(in: context) ? contentHeight : max(openBookmarksVisibleHeight, mediumHeight(in: context)))
                    },
                    .custom { context in
                        belowReservedRegions(fitsWithinMediumHeight(in: context) ? contentHeight : context.maximumDetentValue)
                    }
                ]
            } else if #available(iOS 16.0, *), let limit = view.sheetHeightLimitBelowReservedRegions(),
                      limit < view.bounds.height - view.safeAreaInsets.top - view.safeAreaInsets.bottom {
                // Only when the large detent could reach a reserved region; otherwise keep the system detents
                sheet.detents = [
                    .custom { context in
                        belowReservedRegions(UISheetPresentationController.Detent.medium().resolvedValue(in: context) ?? context.maximumDetentValue / 2)
                    },
                    .custom { context in belowReservedRegions(context.maximumDetentValue) }
                ]
            } else {
                sheet.detents = [.medium(), .large()]
            }
            sheet.prefersGrabberVisible = true
            sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true
            if #unavailable(iOS 26) {
                sheet.preferredCornerRadius = 24
            }
        }

        let isiPad = UIDevice.current.userInterfaceIdiom == .pad
        controller.modalPresentationStyle = isiPad ? .popover : .pageSheet
        let menuSize = CGSize(width: 391, height: contentHeight)

        if let popoverController = controller.popoverPresentationController {
            popoverController.sourceView = omniBar.barView.menuButton
            controller.preferredContentSize = menuSize

            configureSheetPresentationController(popoverController.adaptiveSheetPresentationController)
        }

#if canImport(UIKit, _version: 9127.0.85)
        let isOnDuo = !isiPad && (Self.isRegularInBothDimensions(traitCollection) || VerticalBarControlsView.hasVerticalBar(traits: traitCollection))
        if #available(iOS 27.1, *), isOnDuo {
            // On iPhone Duo's inner screen a page sheet spans the whole width; a form sheet keeps the menu at its own width,
            // on the right, and the front screen uses one too, so a menu left open while unfolding moves into that column
            controller.modalPresentationStyle = .formSheet
            controller.preferredContentSize = menuSize
            controller.sheetPresentationController?.preferredPlacement = .trailing
        }
#endif

        if let sheet = controller.sheetPresentationController {
            configureSheetPresentationController(sheet)
#if canImport(UIKit, _version: 9127.0.85)
            if #available(iOS 27.1, *), isOnDuo {
                configureDuoSheetDetents(sheet, contentHeight: contentHeight)
            }
#endif
        }

        present(controller, animated: true) {
            presentationCompleted.send()
        }
    }

#if canImport(UIKit, _version: 9127.0.85)
    private static func isRegularInBothDimensions(_ traits: UITraitCollection) -> Bool {
        traits.horizontalSizeClass == .regular && traits.verticalSizeClass == .regular
    }

    /// The inner screen's menu sits in a column beside the page, so it opens as tall as it can below the status items.
    @available(iOS 27.1, *)
    private func configureDuoSheetDetents(_ sheet: UISheetPresentationController, contentHeight: CGFloat) {
        let frontScreenDetents = sheet.detents
        guard let firstFrontScreenDetent = frontScreenDetents.first else { return }
        sheet.detents = [
            .custom { [weak self] context in
                guard Self.isRegularInBothDimensions(context.containerTraitCollection) else {
                    return firstFrontScreenDetent.resolvedValue(in: context) ?? context.maximumDetentValue
                }
                let height = min(contentHeight, context.maximumDetentValue)
                return min(height, self?.view.sheetHeightLimitBelowReservedRegions() ?? height)
            }
        ] + frontScreenDetents.dropFirst()
    }
#endif

    /// The menu's height limit depends on where the reserved regions are, which rotation moves, and a sheet only
    /// resolves its detents again when asked.
    private func refreshBrowsingMenuSheetHeight() {
        guard #available(iOS 16.0, *),
              let sheet = (presentedViewController as? BrowsingMenuSheetViewController)?.sheetPresentationController else { return }
        sheet.animateChanges {
            sheet.invalidateDetents()
        }
    }

    @objc func onBookmarksPressed() {
        if !daxDialogsManager.shouldShowFireButtonPulse {
            ViewHighlighter.hideAll()
        }
        performCancel()
        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self] in
            self?.segueToBookmarks()
        }
    }

    @objc func onToolbarBookmarksPressed() {
        recordNewTabPageSessionAction(.tapBookmarksToolbarItem)
        recordNewTabPageSessionDeparture()
        PixelKit.fire(Pixel.Event.bookmarksOpenFromToolbar)
        onBookmarksPressed()
    }

    func onBookmarkEdit() {
        ViewHighlighter.hideAll()
        hideSuggestionTray()
        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self] in
            self?.segueToEditCurrentBookmark()
        }
    }
    
    func onEnterPressed() {
        fireControllerAwarePixel(ntp: .keyboardGoWhileOnNTP,
                                 serp: .keyboardGoWhileOnSERP,
                                 website: .keyboardGoWhileOnWebsite,
                                 aiChat: .keyboardGoWhileOnAIChat)
    }

    func fireControllerAwarePixel(ntp: Pixel.Event,
                                  serp: Pixel.Event,
                                  website: Pixel.Event,
                                  aiChat: Pixel.Event,
                                  additionalParameters: [String: String] = [:]) {
        if newTabPageViewController != nil {
            PixelKit.fire(ntp, options: .parameters(additionalParameters))
        } else if let currentTab {
            if currentTab.isAITab == true {
                PixelKit.fire(aiChat, options: .parameters(additionalParameters))
            } else if currentTab.url?.isDuckDuckGoSearch == true {
                PixelKit.fire(serp, options: .parameters(additionalParameters))
            } else {
                PixelKit.fire(website, options: .parameters(additionalParameters))
            }
        }
    }

    /// Whether suggestions are actually on screen. The iPad popover's controllers persist across a focus
    /// session even while hidden, so existence (`isShowingAutocompleteSuggestions`) isn't enough — gauge
    /// by the popover container's visibility too.
    private var areSuggestionsVisible: Bool {
        isShowingAutocompleteSuggestions && !viewCoordinator.suggestionTrayContainer.isHidden
    }

    func onEditingEnd() -> OmniBarEditingEndResult {
        cancelPendingAppOpenKeyboard()
        if areSuggestionsVisible {
            return .suspended
        } else {
            newTabPageViewController?.dismissDuckAICompletionDialogIfNeededOnEditingEnd()
            dismissOmniBar()
            return .dismissed
        }
    }

    func onSettingsPressed() {
        if !daxDialogsManager.shouldShowFireButtonPulse {
            ViewHighlighter.hideAll()
        }
        segueToSettings()
    }

    @objc func onMenuToolbarLongPressed(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began else { return }
        onMenuLongPressed()
    }

    func onMenuLongPressed() {
        if featureFlagger.internalUserDecider.isInternalUser || isDebugBuild {
            segueToDebugSettings()
        } else {
            segueToSettings()
        }
    }

    func menuForOmniBarLongPress(in state: OmniBarState) -> UIMenu? {
        let isPrivacyProtectionEnabled: Bool
        if let url = currentTab?.url {
            isPrivacyProtectionEnabled = privacyConfigurationManager.privacyConfig.isProtected(domain: url.host)
        } else {
            isPrivacyProtectionEnabled = false
        }

        return longPressBarMenuBuilder.makeOmniBarMenu(context: .init(
            state: state,
            isFeatureEnabled: featureFlagger.isFeatureOn(.omniBarLongPressMenu),
            currentURL: currentTab?.url,
            isAITab: currentTab?.isAITab == true,
            isPad: isPad,
            addressBarPosition: appSettings.currentAddressBarPosition,
            isPrivacyProtectionEnabled: isPrivacyProtectionEnabled,
            onShare: { [weak self] in
                self?.shareCurrentURLFromAddressBar()
            },
            onCopy: { [weak self] url in
                self?.currentTab?.onCopyAction(forUrl: url)
            },
            onHideToolbar: currentTab?.makeHideToolbarAction().map { hideToolbar in
                { [weak self] in
                    self?.omniBar.barView.performAfterLongPressMenuDismissal(hideToolbar)
                }
            },
            onMoveAddressBar: { [weak self] in
                if self?.isFloatingUIEnabled == true {
                    self?.omniBar.barView.performAfterLongPressMenuDismissal { [weak self] in
                        self?.moveFloatingAddressBar()
                    }
                    return
                }
                // iOS 26 has broken something so we have to use an animation
                //  to get symmetry in the movement (rather than disabling animations
                //  which doesn't appear to work properly on iOS 26.4,
                if #available(iOS 18.0, *) {

                    self?.isAddressBarMoveInProgress = true
                    self?.viewCoordinator.navigationBarContainer.backgroundColor = .clear
                    self?.omniBar.prepareForMoveTransition()
                    UIView.animate(.smooth) {
                        self?.toggleAddressBarLocation()
                    } completion: {
                        self?.isAddressBarMoveInProgress = false
                        self?.omniBar.moveTransitionCompleted()
                        self?.revealFloatingChromeImmediately()
                        self?.decorate()
                    }

                } else {
                    self?.toggleAddressBarLocation()
                }

            },
            onCloseTab: { [weak self] in
                guard let tab = self?.currentTab else { return }
                self?.closeTabOnUserRequest(tab.tabModel)
            }
        ))
    }

    func onOmniBarLongPressMenuDisplayed() {
        longPressBarMenuBuilder.fireOmniBarMenuOpenPixel()
    }

    private func moveFloatingAddressBar() {
        guard !isAddressBarMoveInProgress else { return }
        isAddressBarMoveInProgress = true
        view.layoutIfNeeded()
        viewCoordinator.navigationBarContainer.backgroundColor = .clear
        omniBar.prepareForMoveTransition()

        if #available(iOS 26.0, *), newTabPageViewController != nil, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.5, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.toggleAddressBarLocation()
                self.omniBar.moveTransitionCompleted()
                self.revealFloatingChromeImmediately()
                self.decorate()
                self.view.layoutIfNeeded()
            } completion: { [weak self] _ in
                self?.isAddressBarMoveInProgress = false
            }
            return
        }

        let snapshot: UIImageView?
        if !UIAccessibility.isReduceMotionEnabled, let window = view.window, !window.bounds.isEmpty {
            // Freeze glass before rehosting.
            let format = UIGraphicsImageRendererFormat()
            format.scale = window.traitCollection.displayScale
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            snapshot = UIImageView(image: image)
            snapshot?.frame = window.bounds
            snapshot?.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            snapshot?.isUserInteractionEnabled = false
            if let snapshot {
                window.addSubview(snapshot)
            }
        } else {
            snapshot = nil
        }

        UIView.performWithoutAnimation {
            self.toggleAddressBarLocation()
            self.omniBar.moveTransitionCompleted()
            self.revealFloatingChromeImmediately()
            self.decorate()
            self.view.layoutIfNeeded()
        }

        isAddressBarMoveInProgress = false
        guard let snapshot else { return }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: {
            snapshot.alpha = 0
        }) { _ in
            snapshot.removeFromSuperview()
        }
    }

    private func toggleAddressBarLocation() {
        // The setter posts `addressBarPositionChanged`, so `onAddressBarPositionChanged` has already
        // rehosted the bar and refreshed the scroll-edge interactions by the time this returns.
        let current = appSettings.currentAddressBarPosition
        appSettings.currentAddressBarPosition = current == .top ? .bottom : .top
        self.view.layoutIfNeeded()
    }

    // Refreshes the iOS 26 scroll-edge chrome interactions so they track the currently visible
    // page. Must be called on every content change (tab switch, address bar move, NTP attach),
    // otherwise the interactions keep pointing at a dismissed tab's scroll view — or, after the bar
    // moves between top and bottom, at a container that has crossed to the opposite edge, which
    // stretches the edge effect across the whole page.
    func updateScrollInteractionIfNeeded() {
        guard #available(iOS 26, *) else { return }

        // Detach any existing interactions from whatever views they're currently installed in.
        scrollEdgeInteractions.forEach { $0.view?.removeInteraction($0) }
        scrollEdgeInteractions.removeAll()
        duckAIScrollEdgeScrollView?.topEdgeEffect.style = .automatic
        duckAIScrollEdgeScrollView?.bottomEdgeEffect.style = .automatic
        duckAIScrollEdgeScrollView?.bottomEdgeEffect.isHidden = false
        duckAIScrollEdgeScrollView = nil

        guard floatingUIManager.isFloatingUIEnabled else { return }

        // The scroll-edge chrome must track the currently visible scroll view. On the NTP (or any
        // tab without a web view) there's no scroll view to track, so we leave the interactions
        // detached rather than pointing them at a dismissed tab's scroll view.
        guard newTabPageViewController == nil, let scrollView = currentTab?.webView?.scrollView else { return }

        func attach(to view: UIView, onEdge edge: UIRectEdge) {
            let interaction = UIScrollEdgeElementContainerInteraction()
            interaction.scrollView = scrollView
            interaction.edge = edge
            view.addInteraction(interaction)
            scrollEdgeInteractions.append(interaction)
        }

        if currentTab?.isAITab == true, isDuckAIAndInputLiquidGlassEnabled {
            scrollView.topEdgeEffect.style = .soft
            scrollView.bottomEdgeEffect.isHidden = true
            duckAIScrollEdgeScrollView = scrollView
            attach(to: viewCoordinator.aiChatTabChatHeaderContainer, onEdge: .top)
            return
        }

        if appSettings.currentAddressBarPosition == .top {
            attach(to: omniBar.barView, onEdge: .top)
            attach(to: floatingDomainCapsuleController.button, onEdge: .top)
            // The split bottom pill is slid by a container transform. A scroll-edge interaction
            // on it makes UIGlassEffect move independently of the icons.
        } else {
            if currentTab?.isAITab == false {
                attach(to: viewCoordinator.statusBackground, onEdge: .top)
            }
            attach(to: floatingDomainCapsuleController.button, onEdge: .bottom)
            // The toolbar is already pinned to the concentric layout guides. A scroll-edge
            // interaction would apply a second, larger device-concentric inset.
        }
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        defer { super.motionEnded(motion, with: event) }

        guard motion == .motionShake, featureFlagger.internalUserDecider.isInternalUser || isDebugBuild else { return }
        guard AppUserDefaults().shakeToOpenDebugMenuEnabled else { return }
        guard Date().timeIntervalSince(lastForegroundEntryDate) > Self.shakeIgnoreIntervalAfterForeground else { return }

        var topVC: UIViewController = self
        while let presented = topVC.presentedViewController {
            topVC = presented
        }
        if !(topVC is DebugScreensViewController),
           !((topVC as? UINavigationController)?.viewControllers.first is DebugScreensViewController) {
            segueToDebugSettings()
        }
    }

    func performCancel(animated: Bool = true) {
        onboardingPromoTab = nil
        cancelPendingAppOpenKeyboard()
        dismissOmniBar(animated: animated)
        omniBar.cancel()
        hideSuggestionTray()
        themeColorManager.updateThemeColor()
        self.showMenuHighlighterIfNeeded()
    }

    func onCancelPressed() {
        fireControllerAwarePixel(ntp: .addressBarCancelPressedOnNTP,
                                 serp: .addressBarCancelPressedOnSERP,
                                 website: .addressBarCancelPressedOnWebsite,
                                 aiChat: .addressBarCancelPressedOnAIChat)
        if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.backButtonUsedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        postIdleSessionInstrumentation.backPressed()
        recordNewTabPageSessionAction(.utiBackArrow)
        performCancel()
    }

    func onAbortPressed() {
        PixelKit.fire(Pixel.Event.stopPageLoad)
        stopLoading()
    }

    func onClearTextPressed() {
        fireControllerAwarePixel(ntp: .addressBarClearPressedOnNTP,
                                 serp: .addressBarClearPressedOnSERP,
                                 website: .addressBarClearPressedOnWebsite,
                                 aiChat: .addressBarClearPressedOnAIChat)

        // The input is cleared programmatically, so its change delegate never fires; refresh so the
        // popover drops to recents-only / favorites (or collapses) for the now-empty query.
        if isPad {
            iPadAIChatQuery = ""
            refreshPopoverSuggestions()
        }
    }

    private func newTabShortcutAction() {
        PixelKit.fire(Pixel.Event.tabSwitchLongPressNewTab, options: .parameters([
            PixelParameters.browsingMode: tabManager.currentBrowsingMode.pixelParamValue
        ]))
        guard !duckAIFireOnboardingFlow.controlsLocked else { return }
        postIdleSessionInstrumentation.sessionEnded(reason: .tabSwitcherSelected)
        newTab()
    }

    private func newFireTabLongPressMenuAction() {
        postIdleSessionInstrumentation.sessionEnded(reason: .tabSwitcherSelected)
        recordDuckAISessionPendingExit(.fireTabOpened)
        newTabTransitions.open {
            tabManager.setBrowsingMode(.fire, source: .longPressTabsIcon)
            newTab()
        }
    }

    private func newNormalTabLongPressMenuAction() {
        postIdleSessionInstrumentation.sessionEnded(reason: .tabSwitcherSelected)
        recordDuckAISessionPendingExit(.newTabOpened)
        newTabTransitions.open {
            tabManager.setBrowsingMode(.normal, source: .longPressTabsIcon)
            newTab()
        }
    }

    func newChatLongPressMenuAction() {
        postIdleSessionInstrumentation.sessionEnded(reason: .tabSwitcherSelected)
        newTabTransitions.open { openNewChatTabFromLongPressMenu() }
    }

    func openNewChatTabFromLongPressMenu() {
        // The tab is created here, so `openAIChat` would see it blank and report no new tab.
        newTab(allowingKeyboard: false)
        openAIChat(source: .newTabLongPressMenu, reportsNewTab: true)
    }

    private var isSERPPresented: Bool {
        guard let tabURL = currentTab?.url else { return false }
        return tabURL.isDuckDuckGoSearch
    }

    func onTextFieldWillBeginEditing(_ omniBar: OmniBarView, tapped: Bool) {
        // Unified input bypasses this callback; its reveal is in activateFromOmnibarIfNeeded.
        revealAddressBarForEditing()

        if tapped {
            revealFloatingChromeImmediately()
        }

        // We don't want any action here if suggestions are still visible (existence alone isn't enough
        // on iPad, where the controllers persist hidden across the focus session).
        guard !areSuggestionsVisible else { return }

        // Dismiss contextual AI chat sheet when omni bar becomes active
        if let currentTab, tapped, !isContextualSurfaceInSidebar {
            currentTab.aiChatContextualSheetCoordinator.dismissSheet()
        }

        if let currentTab {
            viewCoordinator.omniBar.refreshText(forUrl: currentTab.url, forceFullURL: true)
        }

        if tapped {
            fireAddressBarClickPixel()
            recordNewTabPageSessionAction(.tapInputBar)
        }

        guard newTabPageViewController == nil else { return }

        prepareHomePageMessagesForOmniBar()

        if isPad {
            // iPad routes all suggestion show/hide through the focus model (favorites vs autocomplete
            // vs recents is decided there from the live state).
            refreshPopoverSuggestions()
        } else {
            guard !isModeToggleInAIChatMode else { return }
            if !skipSERPFlow, isSERPPresented, let query = omniBar.text {
                tryToShowSuggestionTray(.autocomplete(query: query))
            } else {
                tryToShowSuggestionTray(.favorites)
            }
        }
        themeColorManager.updateThemeColor()
    }

    private func prepareHomePageMessagesForOmniBar() {
        guard !isCurrentTabFireTab() else { return }

        homePageConfiguration.prepareForNTP(openedAfterIdle: escapeHatchForEditingState() != nil)
    }

    private func installContextualSheetDismissGesture() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissContextualSheetOnBackgroundTap))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        viewCoordinator.navigationBarContainer.addGestureRecognizer(tap)
    }

    @objc private func dismissContextualSheetOnBackgroundTap() {
        guard !isContextualSurfaceInSidebar else { return }
        currentTab?.aiChatContextualSheetCoordinator.dismissSheet()
    }

    /// Clears a modal sheet out of the way of what is shown next. The sidebar is beside the page, so it stays.
    func dismissContextualSheetIfNeeded(completion: @escaping () -> Void) {
        guard let coordinator = currentTab?.aiChatContextualSheetCoordinator,
              coordinator.isSheetPresented,
              !coordinator.isSheetInSidebar else {
            completion()
            return
        }
        coordinator.dismissSheet(completion: completion)
    }

    func onTextFieldDidBeginEditing(_ omniBar: OmniBarView) -> Bool {

        let selectQueryText = !(isSERPPresented && !skipSERPFlow)
        resetSERPFlowAfterOmnibarFocus()
        
        if !daxDialogsManager.shouldShowFireButtonPulse {
            ViewHighlighter.hideAll()
        }

        return selectQueryText
    }

    func resetSERPFlowAfterOmnibarFocus() {
        skipSERPFlow = false
    }

    func onHomePressed() {
        guard newTabPageViewController == nil, let tab = tabManager.currentTabsModel.currentTab else { return }
        hideSuggestionTray()
        hideNotificationBarIfBrokenSitePromptShown()
        guard let page = tabManager.replacePageWithNewTabPage(in: tab) else { return }
        pixelFiring?.fire(AddressBarHomeButtonPixel.pressed, frequency: .dailyAndCount)
        tab.homeButtonHistory.navigate(leaving: .page(page))
        showNewTabPageInCurrentTab()
        showKeyboardOnNewTabPageIfAllowed()
    }

    func onRefreshPressed() {
        hideSuggestionTray()
        currentTab?.refresh()
        hideNotificationBarIfBrokenSitePromptShown(afterRefresh: true)
    }

    func onAIChatPressed() {
        onAIChatPressed(prefilledText: nil)
    }

    func onAIChatPressed(prefilledText: String?, source: AIChatEntryPointSource = .addressBarIcon) {
        recordNewTabPageSessionAction(.tapDuckaiButton)
        ViewHighlighter.hideAll()
        hideSuggestionTray()

        guard prefilledText == nil else {
            openAIChatFromAddressBar(prefilledText: prefilledText, source: source)
            return
        }

        switch duckAIAddressBarEntry {
        case .menu:
            // Unreachable: the menu is the button's primary action, and everything the entry is derived from
            // re-attaches it on change, so a tap in this state is consumed by the menu itself.
            break
        case .contextualSheet:
            guard let currentTab else { return }
            omniBar.endEditing()
            // The sheet bypasses `openAIChat`, so fire the entry pixel directly.
            fireAIChatEntryPointPixel(source: .contextualChat, opensNewTab: false, hasPrompt: false)
            currentTab.presentContextualAIChatSheet(from: self)
        case .dismissContextualSurface:
            dismissContextualDuckAISurface()
        case .legacyDuckAI:
            openAIChatFromAddressBar(prefilledText: nil, source: source)
        }
    }

    private func shareCurrentURLFromAddressBar() {
        PixelKit.fire(Pixel.Event.addressBarShare)
        shareCurrentURL(from: viewCoordinator.omniBar.barView.customizableButton)
    }

    private func shareCurrentURLFromToolbar() {
        shareCurrentURL(from: viewCoordinator.toolbarFireButton)
    }

    private func shareCurrentURL(from source: UIView) {
        guard let tab = currentTab, let link = tab.link else { return }
        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self, weak tab] in
            guard let self, let tab, tab === currentTab else { return }
            tab.onShareAction(forLink: link, fromView: source)
        }
    }

    func openAIChatFromAddressBar(prefilledText: String?, source: AIChatEntryPointSource = .addressBarIcon) {

        let isEditing: Bool
        let textFieldValue: String?
        if let prefilledText {
            isEditing = true
            textFieldValue = prefilledText
        } else {
            isEditing = omniBar.isTextFieldEditing
            textFieldValue = omniBar.text
        }
        omniBar.endEditing()

        OpenAIChatFromAddressBarHandling().determineOpeningStrategy(
            isTextFieldEditing: isEditing,
            textFieldValue: textFieldValue,
            currentURL: currentTab?.url,
            openWithPromptAndSend: {
                openAIChat(source: source, $0, autoSend: true)
            },
            open: {
                openAIChat(source: source)
            }
        )

        fireAddressBarButtonPixels(for: source)
        featureDiscovery.setWasUsedBefore(.aiChat)
    }

    /// The tabs-bar button shares this path, but its entry pixel already reports `tabs_bar_button`.
    private func fireAddressBarButtonPixels(for source: AIChatEntryPointSource) {
        guard source != .tabsBarButton else { return }
        if !aiChatSettings.isAIChatSearchInputUserSettingsEnabled {
            PixelKit.fire(Pixel.Event.aiChatLegacyOmnibarAichatButtonPressed, frequency: .dailyAndCount)
        }
        pixelFiring?.fire(Pixel.Event.openAIChatFromAddressBar, options: .parameters(featureDiscovery.addToParams([:], forFeature: .aiChat)))
    }

    private func fireAIChatUsagePixelAndSetFeatureUsed(_ pixel: Pixel.Event) {
        PixelKit.fire(pixel, options: .parameters(featureDiscovery.addToParams([:], forFeature: .aiChat)))
        featureDiscovery.setWasUsedBefore(.aiChat)
    }

    func onVoiceSearchPressed() {
        handleVoiceSearchOpenRequest()
    }

    func onVoiceSearchPressed(preferredTarget: VoiceSearchTarget) {
        handleVoiceSearchOpenRequest(preferredTarget: preferredTarget)
    }

    func onDidBeginEditing() {
        finishNewTabPageInputHandoff()
        updateToolbarMenuTip()
        // Omnibar got focus. Lift minimal chrome bar above keyboard.
        dismissFloatingContextualInputIfPresented()
        refreshMinimalChromeBottomAnchor()
    }

    func onDidEndEditing() {
        finishNewTabPageInputHandoff()
        updateToolbarMenuTip()
        // Restore the tab's committed mode — the user may have toggled without submitting.
        if let tab = tabManager.currentTabsModel.currentTab {
            viewCoordinator.omniBar.setSelectedTextEntryMode(initialOmnibarToggleMode(for: tab))
        }
        // Omnibar lost focus. Drop minimal chrome bar back to bottom.
        refreshMinimalChromeBottomAnchor()
    }

    // MARK: - iPad Expanded Omnibar

    func onOmniBarExpandedStateChanged(isExpanded: Bool) {
        if isExpanded {
            // Entering the expanded Duck.ai input — show its suggestions. Toggling back to search is
            // handled by `onToggleModeSwitched` and dismissing by the dismiss path.
            refreshPopoverSuggestions()
            guard expandedOmniBarDismissTapGesture == nil else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(dismissExpandedOmniBar))
            tap.cancelsTouchesInView = false
            viewCoordinator.contentContainer.addGestureRecognizer(tap)
            expandedOmniBarDismissTapGesture = tap
        } else {
            // The input collapsed while still in Duck.ai mode (e.g. a reload stole focus) — hide the
            // now-orphaned popover. A toggle to search flips the mode first, so this skips it there.
            if isModeToggleInAIChatMode {
                popoverSuggestionsCoordinator?.present(.none)
            }
            if let tap = expandedOmniBarDismissTapGesture {
                viewCoordinator.contentContainer.removeGestureRecognizer(tap)
                expandedOmniBarDismissTapGesture = nil
            }
        }
    }

    /// Re-evaluates the iPad popover from the live omnibar state via the pure `IPadOmnibarFocusModel`
    /// and applies its decision. All "what should show" rules live in the model; this only snapshots
    /// state and hands the result to the coordinator.
    private func refreshPopoverSuggestions() {
        guard isPad else { return }
        let surface = IPadOmnibarFocusModel.surface(for: currentOmnibarFocusContext())
        popoverSuggestionsCoordinator?.present(surface)
    }

    /// Snapshots the omnibar/page state the focus model decides from.
    private func currentOmnibarFocusContext() -> IPadOmnibarFocusModel.Context {
        let mode: IPadOmnibarFocusModel.Mode = isModeToggleInAIChatMode ? .duckAI : .search
        let fieldText = mode == .duckAI ? currentIPadAIQuery() : (viewCoordinator.omniBar.text ?? "")
        return IPadOmnibarFocusModel.Context(
            mode: mode,
            pageKind: currentOmnibarPageKind(),
            hasFavorites: suggestionTrayController?.canShow(for: .favorites) ?? false,
            fieldText: fieldText,
            pageURL: currentTab?.url?.absoluteString,
            userHasEditedText: omnibarHasUserEdit)
    }

    private func currentOmnibarPageKind() -> IPadOmnibarFocusModel.PageKind {
        if newTabPageViewController != nil { return .newTabPage }
        if isSERPPresented { return .serp }
        return .website
    }

    /// Whether the user has typed in the omnibar since the page URL was last displayed (a tap doesn't
    /// count). False means the field shows the unedited page URL.
    private var omnibarHasUserEdit: Bool {
        (viewCoordinator.omniBar as? OmniBarViewController)?.userDidEditText ?? false
    }

    private func teardownPopoverSuggestions() {
        guard isPad else { return }
        popoverSuggestionsCoordinator?.teardown()
    }

    @objc private func dismissExpandedOmniBar() {
        performCancel()
    }

    func onOmniBarExpandedContentSizeChanged() {
        // The expanded input grew or shrank (an attachment was added/removed) while a Duck.ai popover
        // is anchored beneath it — re-apply the inset so it follows instead of leaving a gap.
        guard isPad, isPopoverVisible, isModeToggleInAIChatMode else { return }
        suggestionTrayController?.setAdditionalTopInset(duckAIPopoverTopInset(), animated: true)
    }

    /// A new tab, like the iPhone input's links, so the chat behind the bar stays where it was.
    func onOmniBarFooterLinkTapped(_ url: URL) {
        performCancel(animated: false)
        recordNewTabPageSessionDeparture()
        loadUrlInNewTab(url, inheritedAttribution: nil)
    }

    private func duckAIPopoverTopInset() -> CGFloat {
        guard let searchContainer = viewCoordinator.omniBar.barView.searchContainer else {
            return 0
        }
        let spacing: CGFloat = 12
        if let omniBarView = viewCoordinator.omniBar.barView as? DefaultOmniBarView {
            return max(0, omniBarView.expandedContentMaxY(in: viewCoordinator.contentContainer)) + spacing
        }
        let containerFrame = searchContainer.convert(searchContainer.bounds, to: viewCoordinator.contentContainer)
        return max(0, containerFrame.maxY) + spacing
    }

    private func currentIPadAIQuery() -> String {
        guard let omniBarVC = viewCoordinator.omniBar as? OmniBarViewController else {
            return iPadAIChatQuery
        }
        if let expandable = omniBarVC.expandableBarView, expandable.isSearchAreaExpanded {
            return expandable.aiChatTextView.text ?? ""
        }
        return omniBarVC.text ?? iPadAIChatQuery
    }

    // MARK: - Experimental Address Bar (pixels only)
    func onExperimentalAddressBarTapped() {
        revealFloatingChromeImmediately()
        ViewHighlighter.hideAll()
        fireAddressBarClickPixel()
        recordNewTabPageSessionAction(.tapInputBar)
    }

    /// A tap on the address bar, or ⌘L, by the kind of page it was opened over.
    func fireAddressBarClickPixel() {
        let modeParam = [PixelParameters.browsingMode: tabManager.currentBrowsingMode.pixelParamValue]
        fireControllerAwarePixel(ntp: .addressBarClickOnNTP,
                                 serp: .addressBarClickOnSERP,
                                 website: .addressBarClickOnWebsite,
                                 aiChat: .addressBarClickOnAIChat,
                                 additionalParameters: modeParam)
    }

    func onExperimentalAddressBarClearPressed() {
        fireControllerAwarePixel(ntp: .addressBarClearPressedOnNTP,
                                 serp: .addressBarClearPressedOnSERP,
                                 website: .addressBarClearPressedOnWebsite,
                                 aiChat: .addressBarClearPressedOnAIChat)
    }

    func onExperimentalAddressBarCancelPressed() {
        cancelPendingAppOpenKeyboard()
        fireControllerAwarePixel(ntp: .addressBarCancelPressedOnNTP,
                                 serp: .addressBarCancelPressedOnSERP,
                                 website: .addressBarCancelPressedOnWebsite,
                                 aiChat: .addressBarCancelPressedOnAIChat)
    }

    func escapeHatchForEditingState() -> EscapeHatchModel? {
        guard idleReturnEligibilityManager.isEligibleForNTPAfterIdle(),
              tabManager.currentTabsModel.currentTab?.link == nil,
              let model = currentNTPEscapeHatch else {
            return nil
        }
        return model
    }

    func prepareHomePageMessagesForForegroundIfNeeded() {
        guard isNewTabPageVisible,
              let currentTab = tabManager.currentTabsModel.currentTab,
              !currentTab.fireTab else {
            return
        }

        homePageConfiguration.prepareForNTP(openedAfterIdle: escapeHatchForEditingState() != nil)
    }

    private func clearEscapeHatch() {
        newTabPageViewController?.setEscapeHatch(nil)
        currentNTPEscapeHatch = nil
        unifiedToggleInputCoordinator?.clearEscapeHatch()
    }

    func onSwitchToTab(_ tab: Tab) {
        let targetTabsModel = tabManager.tabsModel(for: tab.mode)
        guard targetTabsModel.tabExists(tab: tab) else {
            clearEscapeHatch()
            viewCoordinator.omniBar.endEditing()
            return
        }
        let currentTab = tabManager.currentTabsModel.currentTab
        guard tab !== currentTab else {
            viewCoordinator.omniBar.endEditing()
            return
        }
        let wasAfterIdle = currentTab?.openedAfterIdle ?? false
        ntpAfterIdleInstrumentation.returnToPageTapped(afterIdle: wasAfterIdle)
        postIdleSessionInstrumentation.sessionEnded(reason: .returnToPageTapped)
        viewCoordinator.omniBar.endEditing()
        if let currentTab {
            closeTab(currentTab, allowingKeyboard: false)
        }
        selectTab(tab)
    }

    func onTabSwitcherRequested() {
        requestTabSwitcher()
    }

    func onToggleModeSwitched() {
        if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.toggleUsedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        postIdleSessionInstrumentation.toggleUsed()
        iPadAIChatQuery = currentIPadAIQuery()
        refreshPopoverSuggestions()
    }

    func onTextEntryModeDidChange(_ mode: TextEntryMode) {
        // Only this callback carries the direction; `onToggleModeSwitched` does not.
        recordNewTabPageSessionToggleSwitch(to: mode)
        onToggleModeSwitched()
        remoteMessageImpressionReporter.inputModeDidChange(mode)
    }

    func preferredTextEntryModeForCurrentTab() -> TextEntryMode? {
        tabManager.currentTabsModel.currentTab.map { initialOmnibarToggleMode(for: $0) }
    }

    /// Shared commit logic for iPad and unified toggle input paths.
    func commitToggleMode(_ mode: TextEntryMode) {
        toggleModeStorage.save(mode)
    }

    func isCurrentTabFireTab() -> Bool {
        tabManager.currentTabsModel.currentTab?.fireTab ?? false
    }
}

// MARK: - AutocompleteViewControllerDelegate Methods
extension MainViewController: PopoverSuggestionsHosting {

    func showPopoverSearchList(query: String) {
        // Animate the anchor only when the popover is already on screen (a mode toggle); a fresh show
        // must snap to the inset, else it slides in from the previous session's Duck.ai position.
        suggestionTrayController?.setAdditionalTopInset(0, animated: isPopoverVisible)
        tryToShowSuggestionTray(.autocomplete(query: query))
    }

    func showPopoverDuckAIList(query: String) {
        let isDuckAIInputExpanded = (viewCoordinator.omniBar as? OmniBarViewController)?
            .expandableBarView?.isSearchAreaExpanded ?? false
        guard isDuckAIInputExpanded else {
            hidePopover()
            return
        }
        suggestionTrayController?.setAdditionalTopInset(duckAIPopoverTopInset(), animated: isPopoverVisible)
        tryToShowSuggestionTray(.duckAISuggestions(query: query))
    }

    private var isPopoverVisible: Bool {
        !viewCoordinator.suggestionTrayContainer.isHidden
    }

    @discardableResult
    func showPopoverFavorites() -> Bool {
        // Favorites anchor under the collapsed search bar — reset the Duck.ai inset or a gap remains.
        suggestionTrayController?.setAdditionalTopInset(0, animated: isPopoverVisible)
        return tryToShowSuggestionTray(.favorites)
    }

    /// Hides the container but keeps the list surfaces alive, avoiding remove/reinstall flicker on toggle.
    func hidePopover() {
        suggestionTrayController?.clearKeyboardSelections()
        viewCoordinator.omniBar.showSeparator()
        viewCoordinator.suggestionTrayContainer.isHidden = true
        currentTab?.webView.accessibilityElementsHidden = false
        remoteMessageImpressionReporter.scheduleCheck()
    }
}

extension MainViewController: SuggestionTrayDuckAINavigationDelegate {

    func suggestionTrayDidSelectDuckAI(_ selection: DuckAISuggestionsSelection) {
        switch selection {
        case .chat(let chat):
            PixelKit.fire(chat.isPinned ? Pixel.Event.aiChatRecentChatSelectedPinned : .aiChatRecentChatSelected, frequency: .dailyAndCount)
            if isPad {
                PixelKit.fire(chat.isPinned ? Pixel.Event.aiChatIPadToggleRecentChatSelectedPinned : .aiChatIPadToggleRecentChatSelected, frequency: .dailyAndCount)
            }
            PixelKit.fire(Pixel.Event.autocompleteDuckAIClickChatHistory)
            onChatHistorySelected(url: aiChatSettings.aiChatURL.withChatID(chat.chatId))
        case .url(let suggestion):
            AutocompleteSuggestionsPixels().fireDuckAIClickPixel(for: suggestion)
            handleSuggestionSelected(suggestion)
        case .searchDuckDuckGo(let query):
            PixelKit.fire(Pixel.Event.autocompleteDuckAIClickSearchDuckDuckGo)
            fireAddressBarQuerySubmittedPixel(queryType: addressBarQueryType(for: query))
            postIdleSessionInstrumentation.sessionEnded(reason: .searchSubmitted)
            recordDuckAISessionPendingExit(.searchStarted)
            viewCoordinator.omniBar.endEditingInSearchMode()
            dismissOmniBar()
            loadQuery(query, via: .typed)
        case .viewAllChats:
            onViewAllChatsSelected()
        }
    }

    func suggestionTrayDidDeleteDuckAIURLSuggestion() {
        // The Duck.ai surface already refetched its own URLs; the search surface re-fetches on next query.
    }

    func suggestionTrayRequestsDuckAIChatDeletionConfirmation(for chat: AIChatSuggestion,
                                                              sourceRect: CGRect,
                                                              onConfirm: @escaping () -> Void,
                                                              onCancel: @escaping () -> Void) {
        FireConfirmationPresenter.presentFireConfirmation(suggestion: chat,
                                                          presenter: self,
                                                          sourceRect: sourceRect,
                                                          onCancel: onCancel,
                                                          onConfirm: onConfirm)
    }
}

extension MainViewController: AutocompleteViewControllerDelegate {

    func autocompleteDidEndWithUserQuery() {
        if let query = omniBar.text {
            onOmniQuerySubmitted(query
            )
        }
    }

    func autocomplete(selectedSuggestion suggestion: Suggestion) {
        handleSuggestionSelected(suggestion)
    }

    func autocomplete(deletedSuggestion suggestion: Suggestion) {
        // NO-OP
    }

    func autocomplete(pressedPlusButtonForSuggestion suggestion: Suggestion) {
        switch suggestion {
        case .phrase(phrase: let phrase), .askAIChat(let phrase):
            viewCoordinator.omniBar.updateQuery(phrase)
        case .website(url: let url):
            if url.isDuckDuckGoSearch, let query = url.searchQuery {
                viewCoordinator.omniBar.updateQuery(query)
            } else if !url.isBookmarklet() {
                viewCoordinator.omniBar.updateQuery(url.absoluteString)
            }
        case .bookmark(title: let title, _, _, _):
            viewCoordinator.omniBar.updateQuery(title)
        case .historyEntry(title: let title, _, _):
            viewCoordinator.omniBar.updateQuery(title)
        case .openTab: break // no-op
        case .unknown(value: let value), .internalPage(title: let value, url: _, _):
            assertionFailure("Unknown suggestion: \(value)")
        }
    }
    
    func autocomplete(highlighted suggestion: Suggestion, for query: String) {
        // In iPad duck.ai mode the visible editor is the chat text view, so keep the highlight on the
        // suggestion row rather than writing the hidden search field.
        guard !isModeToggleInAIChatMode else { return }

        switch suggestion {
        case .phrase(phrase: let phrase), .askAIChat(let phrase):
            viewCoordinator.omniBar.text = phrase
            if phrase.hasPrefix(query) {
                viewCoordinator.omniBar.selectTextToEnd(query.count)
            }
        case .website(url: let url):
            viewCoordinator.omniBar.text = url.absoluteString
        case .bookmark(title: let title, _, _, _), .openTab(title: let title, url: _, _, _):
            viewCoordinator.omniBar.text = title
            if title.hasPrefix(query) {
                viewCoordinator.omniBar.selectTextToEnd(query.count)
            }
        case .historyEntry(title: let title, let url, _):
            if url.isDuckDuckGoSearch, let query = url.searchQuery {
                viewCoordinator.omniBar.text = query
            }

            if (title ?? url.absoluteString).hasPrefix(query) {
                viewCoordinator.omniBar.selectTextToEnd(query.count)
            }

        case .unknown(value: let value), .internalPage(title: let value, url: _, _):
            assertionFailure("Unknown suggestion: \(value)")
        }
    }

    func autocompleteWasDismissed() {
        dismissOmniBar()
    }

}

extension MainViewController {
}

extension MainViewController: EscapeHatchActionRouter {
    func escapeHatchDidRequestSwitch(to tab: Tab) {
        guard tabManager.tabsModel(for: tab.mode).tabExists(tab: tab) else {
            clearEscapeHatch()
            return
        }

        // Hooked here rather than in `onSwitchToTab`, which the "switch to open tab" suggestion
        // row also reaches after already reporting its own terminal.
        recordNewTabPageSessionAction(.tapReturnToLast)
        newTabPageSessionInstrumentation.visitEnded(terminalAction: .lastTabLoaded)
        if tab.isAITab {
            fireAIChatEntryPointPixel(source: .returnToChatCard, opensNewTab: false, hasPrompt: false)
        }

        onSwitchToTab(tab)
    }

    func escapeHatchDidRequestClose(_ tab: Tab) {
        let targetTabsModel = tabManager.tabsModel(for: tab.mode)
        guard targetTabsModel.tabExists(tab: tab) else {
            clearEscapeHatch()
            return
        }

        if #available(iOS 18.4, *) {
            webExtensionEventsCoordinator?.didCloseTab(tab)
        }
        tabManager.remove(tab: tab, in: targetTabsModel)
        refreshTabIcon()
        refreshTabBar()
        ntpAfterIdleInstrumentation.escapeHatchCloseTabTapped()
        postIdleSessionInstrumentation.closeTabTapped()

        if targetTabsModel.hasActiveTabs {
            return
        }

        // Keep the hatch (and the current focus state) so the card collapses to the expanded pill,
        // consistent with the delete flow which also preserves focus.
    }

    func escapeHatchDidRequestBurnWithConfirmation(_ tab: Tab, sourceRect: CGRect) {
        let targetTabsModel = tabManager.tabsModel(for: tab.mode)
        guard targetTabsModel.tabExists(tab: tab) else {
            clearEscapeHatch()
            return
        }

        // Captured before the confirmation dialog steals focus, so we can restore the keyboard afterwards.
        let wasInFocusMode = isAddressBarFocused
        let tabViewModel = tabManager.viewModel(for: tab)
        let presenter = FireConfirmationPresenter()
        presenter.presentFireConfirmation(
            on: topPresentedViewController,
            sourceRect: sourceRect,
            tabViewModel: tabViewModel,
            pixelSource: .escapeHatch,
            fireContext: .singleTab,
            browsingMode: tab.mode,
            onConfirm: { [weak self] fireRequest in
                self?.forgetAllWithAnimation(request: fireRequest) { [weak self] in
                    self?.restoreTabSwitcherOnlyHatchAfterBurn()
                    self?.restoreFocusModeAfterBurnIfNeeded(wasInFocusMode: wasInFocusMode)
                }
                self?.postIdleSessionInstrumentation.burnTabTapped()
            },
            onCancel: { }
        )

        ntpAfterIdleInstrumentation.escapeHatchBurnTapped(requiredConfirmation: true)
    }

    func escapeHatchDidRequestBurnImmediately(_ tab: Tab) {
        let targetTabsModel = tabManager.tabsModel(for: tab.mode)
        guard targetTabsModel.tabExists(tab: tab) else {
            clearEscapeHatch()
            return
        }

        let wasInFocusMode = isAddressBarFocused
        let tabViewModel = tabManager.viewModel(for: tab)
        let request = FireRequest(
            options: .all,
            trigger: .manualFire,
            scope: .tab(viewModel: tabViewModel),
            source: .escapeHatch
        )

        forgetAllWithAnimation(request: request) { [weak self] in
            self?.restoreTabSwitcherOnlyHatchAfterBurn()
            self?.restoreFocusModeAfterBurnIfNeeded(wasInFocusMode: wasInFocusMode)
        }
        ntpAfterIdleInstrumentation.escapeHatchBurnTapped(requiredConfirmation: false)
        postIdleSessionInstrumentation.burnTabTapped()
    }

    func escapeHatchDidRequestTabSwitcher() {
        recordNewTabPageSessionAction(.tapTabViewerEscapeHatch)
        requestTabSwitcher()
        ntpAfterIdleInstrumentation.escapeHatchTabSwitcherTapped()
    }

    func escapeHatchDidRequestAfterInactivitySettings() {
        postIdleSessionInstrumentation.afterInactivitySettingsOpened()
        segueToGeneralSettings()
    }

}

extension MainViewController: NewTabPageControllerDelegate {

    func newTabPageDidFocusInputAutomatically(_ controller: any NewTabPage) {
        reportNewTabPageArrivalFocusIfNeeded(for: controller)
    }

    func newTabPageDidOpenDuckAIOnboardingPromo(_ controller: any NewTabPage) {
        onboardingPromoTab = tabManager.currentTabsModel.currentTab
    }

    func newTabPageDidRequestSettings(_ controller: any NewTabPage) {
        // Settings replaces the New Tab Page, the same as reaching it from the menu.
        endNewTabPageSessionWithMenuItem()
        segueToSettings()
    }

    func newTabPageDidOpenCustomization(_ controller: any NewTabPage) {
        recordNewTabPageSessionMenuEntry(.tapCustomize)
    }

    func newTabPageDidCloseCustomization(_ controller: any NewTabPage) {
        recordNewTabPageSessionReturn()
    }

    func newTabPageDidSelectFavorite(_ controller: any NewTabPage, favorite: BookmarkEntity) {
        self.onSelectFavorite(favorite)
    }

    func newTabPageDidScroll(_ controller: any NewTabPage) {
        recordNewTabPageSessionAction(.scrollView)
    }

    func newTabPage(_ controller: any NewTabPage, didInteractWithMessage interaction: NewTabPageMessageInteraction) {
        recordNewTabPageSessionMessageInteraction(interaction)
    }

    func newTabPageDidChangeFavoritesExpansion(_ controller: any NewTabPage) {
        recordNewTabPageSessionAction(.toggleFavoritesExpansion)
    }

    func newTabPageDidRequestAddFavorite(_ controller: any NewTabPage) {
        // UIKit drops a presentation while another is on screen or in flight, such as on a double
        // tap, and nothing would then report the sheet closing.
        guard presentedViewController == nil else { return }

        recordNewTabPageSessionMenuEntry(.tapAddFavorite)
        let model = AddFavoriteViewModel(bookmarks: menuBookmarksViewModel)
        model.reportOpening()
        model.onSave = { [weak self] in
            WidgetCenter.shared.reloadAllTimelines()
            self?.syncService.scheduler.notifyDataChanged()
        }
        let addFavoriteViewController = AddFavoriteViewController(model: model)
        addFavoriteViewController.onDismissed = { [weak self] in
            self?.recordNewTabPageSessionReturn()
        }
        present(addFavoriteViewController, animated: true)
    }

    func newTabPageDidEditFavorite(_ controller: any NewTabPage, favorite: BookmarkEntity) {
        segueToEditBookmark(favorite)
    }

    func newTabPageDidRequestFaviconsFetcherOnboarding(_ controller: any NewTabPage) {
        faviconsFetcherOnboarding.presentOnboardingIfNeeded(from: self)
    }

    func newTabPageDidRequestSwitchToTab(_ controller: any NewTabPage, tab: Tab) {
        let targetTabsModel = tabManager.tabsModel(for: tab.mode)
        guard targetTabsModel.tabExists(tab: tab) else {
            clearEscapeHatch()
            return
        }
        let currentTab = tabManager.currentTabsModel.currentTab
        guard tab !== currentTab else { return }
        let wasAfterIdle = currentTab?.openedAfterIdle ?? false
        ntpAfterIdleInstrumentation.returnToPageTapped(afterIdle: wasAfterIdle)
        postIdleSessionInstrumentation.sessionEnded(reason: .returnToPageTapped)
        if let currentTab {
            closeTab(currentTab, allowingKeyboard: false)
        }
        selectTab(tab)
        clearEscapeHatch()
    }

    func newTabPageDidRequestTabSwitcher(_ controller: any NewTabPage) {
        ntpAfterIdleInstrumentation.escapeHatchTabSwitcherTapped()
        requestTabSwitcher()
    }

    func newTabPageDidDismissDuckAIFireOnboardingCompletion(_ controller: any NewTabPage) {
        markSearchContextualOnboardingAsSeen()
    }

}

extension MainViewController: TabDelegate {

    /// Seeing the menu once is enough for its translation dots.
    private func browsingMenuDidClose(on tab: TabViewController) {
        tab.browsingMenuDidClose()
        guard tab === currentTab else { return }
        refreshMenuAlertState(animated: true)
    }

    func tabDidChangePageTranslationState(_ tab: TabViewController) {
        guard tab === currentTab else { return }
        refreshOpenBrowsingMenu?()
        refreshMenuAlertState(animated: true)
    }

    func tabDidChangeTranslationBannerVisibility(_ tab: TabViewController) {
        guard tab === currentTab, tab === displayedTab else { return }
        updateToolbarMenuTip()
    }

    func tabIsShowingOtherPrompt(_ tab: TabViewController) -> Bool {
        notificationView != nil || findInPageView?.isHidden == false || tab.isDuckPlayerPillVisible
            || tab.daxContextualOnboardingController != nil
    }

    func tabDidLoadPageForAppRatingPrompt(_ tab: TabViewController) {
        promoCoordinationService?.registerAppRatingPromptUsage()
    }

    func tabShouldRequestAppRatingPrompt(_ tab: TabViewController) -> Bool {
        promoCoordinationService?.shouldRequestAppRatingPrompt() ?? false
    }

    func tabDidRequestAppRatingPrompt(_ tab: TabViewController) {
        promoCoordinationService?.didRequestAppRatingPrompt()
    }

    func tab(_ tab: TabViewController, didShowPrompt id: PromptExposureID) {
        promptExposureReporter.reportPromptShown(id)
    }


    /// Far longer than any real search, short enough to keep the URL well inside server limits.
    private static let maxSelectionSearchQueryLength = 500

    var isEmailProtectionSignedIn: Bool {
        emailManager.isSignedIn
    }

    func tabDidRequestNewPrivateEmailAddress(tab: TabViewController) {
        newEmailAddress()
    }

    func tabDidRequestSetYouTubeAdBlockingEnabled(_ enabled: Bool, tab: TabViewController) {
        setYouTubeAdBlockingEnabled(enabled)
        if enabled {
            tab.reload()
        }
    }

    func tabDidRequestYouTubeAdBlockPicker(tab: TabViewController) {
        let view = YouTubeAdBlockPickerView { [weak self, weak tab] mode in
            guard let self else { return }
            switch mode {
            case .alwaysOn:
                self.adBlockingAvailability.clearDisableUntilRelaunch()
                PixelKit.fire(Pixel.Event.webExtensionAdBlockingPickerAlwaysOn,
                              frequency: .dailyAndStandard)
            case .disableUntilRelaunch:
                self.adBlockingAvailability.disableUntilRelaunch()
                PixelKit.fire(Pixel.Event.webExtensionAdBlockingPickerDisableUntilRelaunch,
                              frequency: .dailyAndStandard)
            case .alwaysOff:
                self.setYouTubeAdBlockingEnabled(false)
                PixelKit.fire(Pixel.Event.webExtensionAdBlockingPickerAlwaysOff,
                              frequency: .dailyAndStandard)
            }
            self.dismiss(animated: true) { [weak self, weak tab] in
                switch mode {
                case .disableUntilRelaunch, .alwaysOff:
                    tab?.reload()
                    self?.presentYouTubeAdBlockBreakageReport()
                case .alwaysOn:
                    // No-op: the picker is only reachable when ad blocking is fully enabled,
                    // so clearDisableUntilRelaunch() above is a no-op and no reload is needed.
                    break
                }
            }
        }
        let controller = UIHostingController(rootView: view)
        controller.view.backgroundColor = UIColor(designSystemColor: .surface)
        presentYouTubeAdBlockSheet(controller, grabberVisible: true)
    }

    func tabDidRequestYouTubeAdBlockUnavailableDialog(tab: TabViewController) {
        let storage: any ThrowingKeyedStoring<YouTubeAdBlockingKeys> = keyValueStore.throwingKeyedStoring()
        guard (try? storage.value(for: \YouTubeAdBlockingKeys.youTubeAdBlockUnavailableNoticeShown)) != true else { return }
        try? storage.set(true, for: \YouTubeAdBlockingKeys.youTubeAdBlockUnavailableNoticeShown)

        let view = YouTubeAdBlockUnavailableView(
            onAcknowledge: { [weak self] in self?.dismiss(animated: true) },
            onClose: { [weak self] in self?.dismiss(animated: true) }
        )
        let controller = UIHostingController(rootView: view)
        controller.view.backgroundColor = UIColor(designSystemColor: .surface)
        presentYouTubeAdBlockSheet(controller)
    }

    private func presentYouTubeAdBlockBreakageReport() {
        let view = YouTubeAdBlockBreakageReportView(
            onSend: { [weak self] in
                PixelKit.fire(Pixel.Event.webExtensionAdBlockingBreakageReportEntered,
                              frequency: .dailyAndStandard)
                self?.dismiss(animated: true) { [weak self] in
                    self?.segueToReportBrokenSite()
                }
            },
            onCancel: { [weak self] in self?.dismiss(animated: true) }
        )
        let controller = UIHostingController(rootView: view)
        controller.view.backgroundColor = UIColor(designSystemColor: .backgroundTertiary)
        presentYouTubeAdBlockSheet(controller)
    }

    private func presentYouTubeAdBlockSheet<Content: View>(_ controller: UIHostingController<Content>, grabberVisible: Bool = false) {
        if UIDevice.current.userInterfaceIdiom == .pad {
            controller.modalPresentationStyle = .formSheet
            let formSheetWidth: CGFloat = 540
            let contentHeight = controller.sizeThatFits(in: CGSize(width: formSheetWidth, height: .infinity)).height
            controller.preferredContentSize = CGSize(width: formSheetWidth, height: contentHeight)
        } else {
            controller.modalPresentationStyle = .pageSheet
            if let sheet = controller.sheetPresentationController {
                if #available(iOS 16.0, *) {
                    let fittingWidth = self.view.bounds.width
                    let contentHeight = controller.sizeThatFits(in: CGSize(width: fittingWidth, height: .infinity)).height
                    sheet.detents = [.custom { _ in contentHeight }]
                } else {
                    sheet.detents = [.medium()]
                }
                sheet.prefersGrabberVisible = grabberVisible
                if #unavailable(iOS 26) {
                    sheet.preferredCornerRadius = SheetMetrics.cornerRadius
                }
            }
        }
        present(controller, animated: true)
    }

    private func setYouTubeAdBlockingEnabled(_ enabled: Bool) {
        adBlockingAvailability.clearDisableUntilRelaunch()
        let storage: any ThrowingKeyedStoring<YouTubeAdBlockingKeys> = keyValueStore.throwingKeyedStoring()
        let disclosureVisibleAtToggle = (try? storage.value(for: \YouTubeAdBlockingKeys.shouldHideYouTubeAdBlockingDisclosure)) != true
        try? storage.set(enabled, for: \YouTubeAdBlockingKeys.youTubeAdBlockingEnabled)
        if !enabled {
            setYouTubeAnalyticsEnabled(false, in: storage)
        } else if disclosureVisibleAtToggle {
            setYouTubeAnalyticsEnabled(true, in: storage)
        }
        NotificationCenter.default.post(name: YouTubeAdBlockingStorageKeys.youTubeAdBlockingEnabledDidChangeNotification, object: nil)
    }

    private func setYouTubeAnalyticsEnabled(_ enabled: Bool, in storage: any ThrowingKeyedStoring<YouTubeAdBlockingKeys>) {
        try? storage.set(enabled, for: \YouTubeAdBlockingKeys.youTubeAnalyticsEnabled)
        NotificationCenter.default.post(name: YouTubeAdBlockingStorageKeys.youTubeAnalyticsEnabledDidChangeNotification, object: nil)
    }

    func tabDidEngageWithPage(_ tab: TabViewController) {
        postIdleSessionInstrumentation.pageEngaged()
    }

    func tab(_ tab: TabViewController, didSubmitDuckAIPromptWithOrigin origin: AIChatEntryPointSource?) {
        postIdleSessionInstrumentation.promptSubmittedWithoutNavigation(origin: origin)
        duckAIEntryInstrumentation.sheetPromptSubmitted()
    }

    func tabDidCloseContextualDuckAI(_ tab: TabViewController, chatDeleted: Bool) {
        duckAIEntryInstrumentation.sheetDismissed(exitTrigger: chatDeleted ? .chatDeleted : nil)
    }

    func tab(_ tab: TabViewController, didFailDuckAINavigationFor url: URL, error: Error) {
        duckAIWideEventInstrumentation.pageLoadFailed(scope: .tab(tab.tabModel.uid), error: error)
    }

    var isAIChatEnabled: Bool {
        return aiChatSettings.isAIChatEnabled
    }
    
    func tab(_ tab: TabViewController,
             didRequestNewWebViewWithConfiguration configuration: WKWebViewConfiguration,
             for navigationAction: WKNavigationAction,
             inheritingAttribution: AdClickAttributionLogic.State?) -> WKWebView? {
        capturePreviewForTab(tab)
        hideNotificationBarIfBrokenSitePromptShown()
        showBars()

        guard isNewTabTransitionEnabled else {
            currentTab?.dismiss()
            leaveForPageRequestedTab(opener: tab)
            let newTab = addPageRequestedTab(from: tab, configuration: configuration, for: navigationAction, inheritingAttribution: inheritingAttribution)
            swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
            newTabAnimation {
                guard self.tabManager.currentTabsModel.tabs.contains(newTab.tabModel) else { return }
                self.attachPageRequestedTab(newTab)
            }
            return newTab.webView
        }

        // The page needs the new web view back at once, so the tab is built now but selected only when the
        // transition opens, which waits for a keyboard to leave first. Until then the old tab stays as it is.
        let newTab = addPageRequestedTab(from: tab, configuration: configuration, for: navigationAction,
                                         inheritingAttribution: inheritingAttribution, inBackground: true)
        let raisesKeyboard = navigationAction.request.url?.isDuckAIURL == true
        newTabTransitions.whenReadyToOpen(raisesKeyboard: raisesKeyboard) { [weak self, weak tab] in
            guard let self, self.tabManager.currentTabsModel.tabs.contains(newTab.tabModel) else { return }
            self.newTabTransitions.open(raisesKeyboard: raisesKeyboard) {
                self.tabManager.select(newTab.tabModel)
                self.leaveForPageRequestedTab(opener: tab)
                self.swipeTabsCoordinator?.refresh(tabsModel: self.tabManager.currentTabsModel, scrollToSelected: true)
                self.attachPageRequestedTab(newTab)
            }
        }
        return newTab.webView
    }

    private func leaveForPageRequestedTab(opener: TabViewController?) {
        opener?.browserToolsWillLeaveScreen()
        opener?.aiChatContextualSheetCoordinator.tabWillLeaveScreen()
        themeColorManager.updateThemeColor()
    }

    /// Adds the tab a page asked for (`window.open`, `target=_blank`) without showing it.
    private func addPageRequestedTab(from tab: TabViewController,
                                     configuration: WKWebViewConfiguration,
                                     for navigationAction: WKNavigationAction,
                                     inheritingAttribution: AdClickAttributionLogic.State?,
                                     inBackground: Bool = false) -> TabViewController {
        // Don't use a request or else the page gets stuck on "about:blank"
        let newTab = tabManager.addURLRequest(nil,
                                              with: configuration,
                                              inheritedAttribution: inheritingAttribution,
                                              inBackground: inBackground)
        newTab.openedByPage = true
        newTab.openingTab = tab
        newTab.tabModel.duckAIEntrySource = reportDuckAIEntryForPageOpenedWindow(navigationAction, from: tab)
        return newTab
    }

    private func attachPageRequestedTab(_ newTab: TabViewController) {
        dismissOmniBar()
        attachTab(tab: newTab)
        refreshOmniBar()
        tabsBarController?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
    }

    func tabDidRequestCloseOnBack(_ tab: TabViewController) {
        closeTabOnUserRequest(tab.tabModel)
    }

    func tabDidRequestClose(_ tab: Tab,
                            behavior: TabClosingBehavior,
                            clearTabHistory: Bool) {
        // Fire owns focus after its burn completes, including preserving an escape-hatch dismissal.
        closeTab(tab,
                 behavior: behavior,
                 clearTabHistory: clearTabHistory,
                 allowingKeyboard: behavior != .createOrReuseEmptyTab)
    }

    func tabLoadingStateDidChange(tab: TabViewController) {
        if tab.isLoading {
            duckAIFireOnboardingFlow.triggerWorkItem?.cancel()
            duckAIFireOnboardingFlow.triggerWorkItem = nil
        } else {
            scheduleDuckAIFireOnboardingAfterLoadIfNeeded(for: tab)
            if duckAIFireOnboardingFlow.shouldForcePostFireAddressBarPickerRestore && currentTab == tab {
                restorePostFireAddressBarPickerIfNeeded()
            }
        }

        guard currentTab == tab else { return }
        if chromeManager?.isHiddenByUser == true, !canHideBars {
            chromeManager.reset(animated: false)
        }
        reportDuckAISessionVisibleTab(tab.tabModel)
        refreshControls()
        updateToolbarMenuTip()
        themeColorManager.updateThemeColor()
        tabManager.save()
        refreshTabBar()
        // note: model in swipeTabsCoordinator doesn't need to be updated here
        // https://app.asana.com/0/414235014887631/1206847376910045/f
    }

    func tabDidChangeBrowserUiLock(_ tab: TabViewController) {
        if tab === currentTab {
            updateToolbarMenuTip()
        }
    }

    func tabDidPresentToolbarMenuTip(_ tab: TabViewController) {
        guard tab === displayedTab else { return }
        refreshMenuAlertState(animated: true)
    }

    func tabDidInvalidateToolbarMenuTip(_ tab: TabViewController, hadDot: Bool) {
        guard tab === displayedTab else { return }
        toolbarRevealTipPresenter.dismissMenuButtonTip()
        guard hadDot else { return }
        refreshMenuAlertState(animated: true)
        if let menu = presentedViewController as? BrowsingMenuSheetViewController {
            menu.rootView.clearNotificationDot(for: .hideToolbar)
        }
    }

    func tabDidFinishNavigation(_ tab: TabViewController) {
        // For the current tab, `tabLoadingStateDidChange` (called immediately before this)
        // already triggers a save, so skip here to avoid a redundant save in the same run loop.
        guard currentTab != tab else { return }
        tabManager.save()
        tabsBarController?.reloadCell(for: tab.tabModel)
        updatePreviewForUnviewedBackgroundTab(tab)
    }

    /// Without this, a tab opened in the background shows blank in the tab switcher until it's opened.
    private func updatePreviewForUnviewedBackgroundTab(_ tab: TabViewController, attemptsLeft: Int = 3) {
        guard featureFlagger.isFeatureOn(.backgroundTabPreviews), !tab.tabModel.viewed,
              tabManager.tabsModel(for: tab.tabModel.mode).tabExists(tab: tab.tabModel) else { return }
        // A redirect starts its own capture. Don't save or retry the previous page's preview.
        let pageLoad = tab.pageLoads
        tab.preparePreviewOffScreen(in: viewCoordinator.contentContainer) { [weak self, weak tab] image in
            guard let self, let tab, tab.pageLoads == pageLoad else { return }
            if let image {
                previewsSource.update(preview: image, forTab: tab.tabModel)
                return
            }
            // The page may not draw for a while, such as while a context menu is open, so try again shortly.
            guard attemptsLeft > 1 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak tab] in
                guard let self, let tab, tab.pageLoads == pageLoad else { return }
                updatePreviewForUnviewedBackgroundTab(tab, attemptsLeft: attemptsLeft - 1)
            }
        }
    }

    func tab(_ tab: TabViewController, didUpdatePreview preview: UIImage) {
        previewsSource.update(preview: preview, forTab: tab.tabModel)
        learnSearchPageColorIfNeeded(from: tab, preview: preview)
        learnSearchPageHeader(from: tab)
    }

    func tabWillRequestNewTab(_ tab: TabViewController) -> UIKeyModifierFlags? {
        keyModifierFlags
    }

    func tabDidRequestNewTab(_ tab: TabViewController) {
        recordUserOpenedTab()
        endNewTabPageSessionWithMenuItem()
        _ = findInPageView?.resignFirstResponder()
        newTab()
    }

    func tabDidRequestNewVoiceChat(_ tab: TabViewController, source: AIChatEntryPointSource) {
        endNewTabPageSessionWithMenuItem()
        startDuckAIVoiceMode(from: .duckAI, entrySource: source)
    }

    private func presentChatPathOnboardingCompletionIfNeeded() {
        guard daxDialogsManager.chatPathPhase == .trackerToEOJ,
              aiChatSettings.isAIChatEnabled else { return }
        let message = UserText.Onboarding.DuckAIQuery.completionOnboardingMessage
        // Hide the NTP synchronously, before any frame is rendered, so its empty-state Dax can't
        // flash before the editing-state transition begins. Restored by NewTabPageOnboardingCoordinator
        // on every dismissal path.
        newTabPageViewController?.view.alpha = 0
        DispatchQueue.main.async { [weak self] in
            self?.newTabPageViewController?.showDuckAIOnboardingCompletionWithActiveAddressBar(message: message, textEntryMode: nil)
        }
    }
    
    func newTab(reuseExisting: Bool) {
        newTab(reuseExisting: reuseExisting, allowingKeyboard: false)
    }

    func tabDidRequestActivate(_ tab: TabViewController) {
        transitionTo(tab: tab, from: nil)
    }

    func tab(_ tab: TabViewController,
             didRequestNewBackgroundTabForUrl url: URL,
             inheritingAttribution attribution: AdClickAttributionLogic.State?) {
        _ = tabManager.add(url: url, inBackground: true, inheritedAttribution: attribution)
        animateBackgroundTab()
    }

    func tab(_ tab: TabViewController,
             didRequestNewFireTabForUrl url: URL,
             inheritingAttribution attribution: AdClickAttributionLogic.State?) {
        recordDuckAISessionPendingExit(.fireTabOpened)
        openTabLoadingURL(url) { [weak self] in
            self?.tabManager.setBrowsingMode(.fire, source: .longPressLink)
            self?.loadUrlInNewTab(url, inheritedAttribution: attribution)
        }
    }

    func capturePreviewForTab(_ tab: TabViewController) {
        // Capture source tab preview now; otherwise its thumbnail stays stale once we switch to the new tab.
        guard tab.link != nil else { return }

        tab.preparePreviewForTabTransition { [weak self, weak tab] image in
            guard let self, let tab, let image else { return }
            previewsSource.update(preview: image, forTab: tab.tabModel)
        }
    }

    func tab(_ tab: TabViewController,
             didRequestNewTabForUrl url: URL,
             openedByPage: Bool,
             inheritingAttribution attribution: AdClickAttributionLogic.State?) {
        if !openedByPage {
            recordUserOpenedTab()
        }
        openNewTab(from: tab, url: url, openedByPage: openedByPage, inheritedAttribution: attribution)
    }

    func tab(_ tab: TabViewController, didRequestNewTabClosingPresentedScreenForUrl url: URL) -> Bool {
        guard isNewTabTransitionEnabled else { return false }
        recordUserOpenedTab()
        newTabTransitions.whenReadyToOpen(raisesKeyboard: url.isDuckAIURL) { [weak self, weak tab] in
            self?.newTabTransitions.openClosingPresentedScreen { [weak self, weak tab] in
                guard let self, let tab else { return }
                self.openNewTab(from: tab, url: url, openedByPage: false, inheritedAttribution: nil)
            }
        }
        return true
    }

    func tab(_ tab: TabViewController,
             didRequestNewTabForFollowedLink url: URL,
             inheritingAttribution attribution: AdClickAttributionLogic.State?) {
        // A link opened in a new tab is the user acting on the page, so the return session goes on.
        let entrySource = AIChatEntryPointSource.forInPageNavigation(from: tab.url, to: url, isLinkActivation: true)
        if let entrySource {
            reportDuckAIInPageEntry(entrySource, to: url, opensNewTab: true)
        }
        openNewTab(from: tab, url: url, openedByPage: false, inheritedAttribution: attribution,
                   completion: stampingDuckAIEntrySource(entrySource, then: nil))
    }

    func tab(_ tab: TabViewController, didReportDuckAIEntry source: AIChatEntryPointSource, opensNewTab: Bool, hasPrompt: Bool) {
        fireAIChatEntryPointPixel(source: source, opensNewTab: opensNewTab, hasPrompt: hasPrompt)
    }

    func tab(_ tab: TabViewController,
             didRequestNewDuckAITabForUrl url: URL,
             entrySource: AIChatEntryPointSource?,
             newChatInputRequest: DuckAINewChatInputRequest?) {
        recordUserOpenedTab()
        openNewTab(from: tab, url: url, openedByPage: false, inheritedAttribution: nil) {
            $0.duckAIEntrySource = entrySource
            $0.newChatInputRequest = newChatInputRequest
        }
    }

    func tab(_ tab: TabViewController,
             didStartDuckAINavigationTo url: URL,
             entrySource: AIChatEntryPointSource,
             opensNewTab: Bool,
             inheritingAttribution attribution: AdClickAttributionLogic.State?) {
        reportDuckAIInPageEntry(entrySource, to: url, opensNewTab: opensNewTab)
        guard opensNewTab else {
            tab.tabModel.duckAIEntrySource = entrySource
            return
        }
        openNewTab(from: tab, url: url, openedByPage: true, inheritedAttribution: attribution) {
            $0.duckAIEntrySource = entrySource
        }
    }

    /// A `target=_blank` link or `window.open` into Duck.ai; the new tab has no page of its own to attribute it.
    private func reportDuckAIEntryForPageOpenedWindow(_ navigationAction: WKNavigationAction,
                                                      from tab: TabViewController) -> AIChatEntryPointSource? {
        guard let url = navigationAction.request.url,
              let entrySource = AIChatEntryPointSource.forInPageNavigation(
                from: tab.url, to: url, isLinkActivation: navigationAction.navigationType == .linkActivated) else {
            return nil
        }
        reportDuckAIInPageEntry(entrySource, to: url, opensNewTab: true)
        return entrySource
    }

    private func reportDuckAIInPageEntry(_ entrySource: AIChatEntryPointSource, to url: URL, opensNewTab: Bool) {
        fireAIChatEntryPointPixel(source: entrySource, opensNewTab: opensNewTab, hasPrompt: url.carriesDuckAIPrompt)
        if entrySource.isFollowedLink {
            fireDuckAIDirectNavigationPixel(via: .link)
        }
    }

    /// Back on a tab a page opened closes it and returns to `opener`. A data clear can delay the tab, so it is set up once it exists.
    private func setUpPageOpenedTab(_ newTab: Tab, openedFrom opener: TabViewController?) {
        guard let controller = tabManager.controller(for: newTab) else { return }
        controller.openedByPage = true
        controller.openingTab = opener
    }

    /// A tab the user opened stops the opener's ad-click check, and Back on it closes it to return to `opener`.
    private func setUpUserOpenedTab(_ newTab: Tab, openedFrom opener: TabViewController?) {
        guard let controller = tabManager.controller(for: newTab) else { return }
        controller.adClickExternalOpenDetector.invalidateForUserInitiated()
        if let opener { controller.openingTab = opener }
    }

    private func openNewTab(from tab: TabViewController,
                            url: URL,
                            openedByPage: Bool,
                            inheritedAttribution attribution: AdClickAttributionLogic.State?,
                            completion: ((Tab) -> Void)? = nil) {
        if !openedByPage {
            recordDuckAISessionPendingExit(.newTabOpened)
        }
        _ = findInPageView?.resignFirstResponder()
        hideNotificationBarIfBrokenSitePromptShown()
        tab.browserToolsWillLeaveScreen()
        tab.aiChatContextualSheetCoordinator.tabWillLeaveScreen()

        // The new tab carries a URL, so no New Tab Page attaches to supersede the visit and nothing
        // else would end it. Reached from the browsing menu's Duck.ai entry on builds where chat
        // opens in its own tab. Guarded because pages also open tabs, from surfaces of their own.
        if isNewTabPageVisible {
            endNewTabPageSessionWithLoad(of: url)
        }

        if openedByPage, isNewTabTransitionEnabled {
            capturePreviewForTab(tab)
            showBars()
            openTabLoadingURL(url) { [weak self, weak tab] in
                self?.loadUrlInNewTab(url, inheritedAttribution: attribution) { [weak self, weak tab] newTab in
                    self?.setUpPageOpenedTab(newTab, openedFrom: tab)
                    completion?(newTab)
                }
            }
        } else if openedByPage {
            capturePreviewForTab(tab)
            showBars()
            newTabAnimation {
                self.loadUrlInNewTab(url, inheritedAttribution: attribution) { [weak self, weak tab] newTab in
                    self?.setUpPageOpenedTab(newTab, openedFrom: tab)
                    completion?(newTab)
                }
            }
            tabSwitcherButton?.animateUpdate {
                self.tabSwitcherButton?.tabCount += 1
            }
            omniBarTabSwitcherButton?.animateUpdate {
                self.omniBarTabSwitcherButton?.tabCount += 1
            }
        } else {
            // The tab may open only once a keyboard has left, so it is set up when it exists.
            loadUrlInNewTab(url, inheritedAttribution: attribution) { [weak self, weak tab] newTab in
                self?.setUpUserOpenedTab(newTab, openedFrom: tab)
                completion?(newTab)
            }
        }

    }

    func tab(_ tab: TabViewController, didRequestReopenClosedTabAt url: URL) {
        self.tab(tab, didRequestNewTabForUrl: url, openedByPage: true, inheritingAttribution: nil)
    }

    func tab(_ tab: TabViewController, didChangePrivacyInfo privacyInfo: PrivacyInfo?) {
        if currentTab == tab {
            viewCoordinator.omniBar.updatePrivacyIcon(for: privacyInfo)
            themeColorManager.updateThemeColor()
        }
    }
    
    func tab(_ tab: TabViewController, didExtractDaxEasterEggLogoURL logoURL: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            tab.tabModel.daxEasterEggLogoURL = logoURL
            if self.currentTab == tab {
                let finalLogoURL = self.logoURLForCurrentPage(tab: tab)
                self.viewCoordinator.omniBar.setDaxEasterEggLogoURL(finalLogoURL)
                self.updateBrowsingMenuHeaderDataSource()
            }
        }
    }

    private func logoURLForCurrentPage(tab: TabViewController) -> String? {
        guard let url = tab.url, url.isDuckDuckGoSearch else { return nil }
        guard featureFlagger.isFeatureOn(.daxEasterEggLogos) else { return nil }
        if featureFlagger.isFeatureOn(.daxEasterEggPermanentLogo) {
            return daxEasterEggLogoStore.logoURL ?? tab.tabModel.daxEasterEggLogoURL
        }
        return tab.tabModel.daxEasterEggLogoURL
    }

    func tabDidRequestReportBrokenSite(tab: TabViewController, entryPoint: PrivacyDashboardEntryPoint) {
        segueToReportBrokenSite(entryPoint: entryPoint)
    }

    func tabDidRequestHideToolbar(_ tab: TabViewController) -> Bool {
        guard tab === currentTab, viewIfLoaded?.window != nil else { return false }
        return chromeManager.hideBarsByUser(in: tab.webView.scrollView)
    }

    func tab(_ tab: TabViewController, didRequestToggleReportWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        segueToReportBrokenSite(entryPoint: .toggleReport(completionHandler: completionHandler))
    }

    func tabDidRequestAIChat(tab: TabViewController) {
        fireAIChatUsagePixelAndSetFeatureUsed(tab.link == nil ? .browsingMenuAIChatNewTabPage : .browsingMenuAIChatWebPage)
        if tab.isAITab {
            openNewChatFromDuckAIPage(tab, source: .browsingMenuDuckAI)
            return
        }
        let source: AIChatEntryPointSource = tab.link == nil ? .browsingMenuNTP : .browsingMenuWebpage
        if DevicePlatform.isIpad {
            // The tab is created here, so `openAIChatInTab` would see it blank and report no new tab.
            newTab(allowingKeyboard: false, startsNewTabPageSessionVisit: false)
            openAIChat(source: source, reportsNewTab: true)
            return
        }
        openAIChat(source: source)
    }

    func tabDidRequestNewAIChatTab(tab: TabViewController) {
        if tab.isAITab {
            openNewChatFromDuckAIPage(tab, source: .browsingMenuDuckAI)
            return
        }
        let source: AIChatEntryPointSource = tab.link == nil ? .browsingMenuNTP : .browsingMenuWebpage
        fireAIChatEntryPointPixel(source: source, opensNewTab: true, hasPrompt: false)
        tab.openNewChatInNewTab(source: source)
    }

    /// The new tab reports the control that opened it, so its prompts carry `source` as their origin, as on Android.
    func openNewChatFromDuckAIPage(_ tab: TabViewController,
                                   source: AIChatEntryPointSource,
                                   inputRequest: DuckAINewChatInputRequest = DuckAINewChatInputRequest()) {
        let entrySource = fireAIChatEntryPointPixel(source: source, opensNewTab: true, hasPrompt: false)
        let focusRequest = featureFlagger.isFeatureOn(.aiChatTabHandoffImprovements) ? inputRequest : nil
        tab.openNewChatInNewTab(source: entrySource, inputRequest: focusRequest)
    }

    func duckAISwipeNewChatChromeState(for tab: TabViewController) -> DuckAISwipeNewChatChromeState? {
        guard tab === currentTab else { return nil }
        let aiTabChrome = aiTabChromeDecision()
        return DuckAISwipeNewChatChromeState(isGenerating: unifiedToggleInputCoordinator?.viewController.isGenerating ?? false,
                                             isVoiceSessionActive: aiTabChrome.voiceChromeActive,
                                             isInputHidden: aiTabChrome.hidesInputBar,
                                             bottomChromeMinY: bottomChromeMinYInWindow())
    }

    func tabDidRequestNewChatBySwipe(_ tab: TabViewController) {
        guard tab === currentTab else { return }
        recordDuckAISessionNewChatCreatedOnCurrentTab()
        let wasUsedBefore = featureDiscovery.addToParams([:], forFeature: .duckAISwipeNewChat)
        let source = fireAIChatEntryPointPixel(source: .swipeUpNewChat, opensNewTab: true, hasPrompt: false,
                                               additionalPixelParameters: wasUsedBefore)
        featureDiscovery.setWasUsedBefore(.duckAISwipeNewChat)
        DuckAISwipeNewChatUsage().recordSwipe()
        let focusRequest = featureFlagger.isFeatureOn(.aiChatTabHandoffImprovements) ? DuckAINewChatInputRequest() : nil
        tab.openNewChatInNewTab(source: source, inputRequest: focusRequest)
    }

    /// Top of the Duck.ai input card; nil when it isn't showing.
    private func bottomChromeMinYInWindow() -> CGFloat? {
        guard view.window != nil, viewCoordinator.isUnifiedToggleInputVisible,
              let input = unifiedToggleInputCoordinator?.viewController, input.isViewLoaded else { return nil }
        let card = input.inputCardFrame(in: view)
        guard !card.isEmpty else { return nil }
        return view.convert(card, to: nil).minY
    }

    func openChatWithLongPressLink(from tab: TabViewController, pageContext: AIChatPageContextData?) {
        guard tab === currentTab, tab.isLongPressAskDuckAIAvailable, !clearInProgress,
              unifiedToggleInputCoordinator != nil else { return }
        let chatURL = tab.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
        let attachment = pageContext.flatMap(UnifiedToggleInputTabAttachment.init(linkPreview:))
        let recipient = tabManager.add(url: chatURL, inBackground: true, inheritedAttribution: nil,
                                       in: tabManager.tabsModel(for: tab.tabModel.mode)) {
            $0.tabModel.newChatInputRequest = DuckAINewChatInputRequest()
            $0.tabModel.pendingPageAttachmentDraft = attachment.map { [$0] } ?? []
            $0.tabModel.startedWithBrowserMenuAttachments = attachment != nil
            $0.tabModel.linkPreviewAttachmentFailed = attachment == nil
        }
        newTabTransitions.open { selectTab(recipient.tabModel) }
    }

    func openChatWithLongPressImage(from tab: TabViewController,
                                    isImageDocument: Bool,
                                    isCurrentDocument: @escaping @MainActor () -> Bool,
                                    load: @escaping @MainActor (AIChatAttachmentFileLimits?) async -> UIImage?) {
        guard tab === currentTab, !clearInProgress, isCurrentDocument() else { return }
        guard isImageDocument, UIDevice.current.userInterfaceIdiom == .phone, aiChatContextualModeFeature.isAvailable else {
            openLongPressImageInNewChat(from: tab, load: load)
            return
        }

        Task { @MainActor [weak self, weak tab] in
            guard let self, let tab else { return }
            let canPresent: @MainActor () -> Bool = { [weak self, weak tab] in
                guard let self, let tab else { return false }
                return tab === self.currentTab && !self.clearInProgress && isCurrentDocument()
            }
            guard canPresent() else { return }
            if await tab.presentContextualAIChat(withLongPressImage: load, from: self, canPresent: canPresent) {
                return
            }
            guard canPresent() else { return }
            self.openLongPressImageInNewChat(from: tab, load: load)
        }
    }

    private func openLongPressImageInNewChat(from tab: TabViewController, load: @escaping @MainActor (AIChatAttachmentFileLimits?) async -> UIImage?) {
        guard let input = unifiedToggleInputCoordinator else { return }
        let chatURL = tab.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
        let mode = tab.tabModel.mode
        let sourceID = tab.tabModel.uid
        loadUrlInNewTab(chatURL, inheritedAttribution: nil) { [weak self, weak input] recipient in
            // Opening a tab clears animations in the shared input before revealing the new page.
            self?.newTabTransitions.afterNewTabOpens { [weak self, weak input] in
                guard let self, let input, !self.clearInProgress,
                      self.currentTab?.tabModel === recipient, recipient.mode == mode,
                      self.tabManager.tabsModel(for: mode).tabs.contains(where: { $0.uid == sourceID }) else { return }
                input.prepareLongPressImage(for: recipient.uid, load: load)
            }
        }
    }

    func tab(_ tab: TabViewController, didRequestAIChatForSelectedText text: String) {
        // The sheet bypasses `openAIChat`, so fire the entry pixel directly.
        fireAIChatEntryPointPixel(source: .contextualChat, opensNewTab: false, hasPrompt: true)
        Task { @MainActor in
            await tab.presentContextualAIChat(withSelectedText: text, from: self)
        }
    }

    /// Selections are uncapped by design, but on this path the query *is* the payload — select-all on a
    /// long article would otherwise build a URL no server accepts.
    func tab(_ tab: TabViewController, didRequestSearchForSelectedText text: String) {
        loadQueryInNewTab(String(text.prefix(Self.maxSelectionSearchQueryLength)), forceSearchQuery: true)
    }

    func tabDidRequestAIChatHistory(tab: TabViewController, source: AIChatHistorySource) {
        recordNewTabPageSessionMenuEntry(.menuChats)
        openAIChatHistory(source: source)
    }

    func openAIChatHistory(source: AIChatHistorySource = .browserMenu) {
        // The native chat history sheet is an iPhone-only experience; entrypoints are hidden on iPad,
        // and this guard ensures the sheet can never be presented there.
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        let viewModel = makeAIChatHistoryViewModel(
            source: source,
            isFireMode: isCurrentTabFireTab(),
            isOnBlankDuckAIChat: { [weak self] in self?.isCurrentTabBlankDuckAIChat ?? false },
            isOnDuckAITab: { [weak self] in self?.currentTab?.isAITab ?? false }
        )
        viewModel.delegate = self
        let content = AIChatHistoryViewController(viewModel: viewModel, fireButtonAnimator: fireButtonAnimator)
        let navigationController = UINavigationController(rootViewController: content)
        navigationController.modalPresentationStyle = .automatic
        duckAIInputFocus.setAside()
        present(navigationController, animated: true)
    }

    /// Shared by the iPhone Chats sheet and the iPad Duck.ai chats sidebar.
    func makeAIChatHistoryViewModel(source: AIChatHistorySource,
                                    isFireMode: Bool,
                                    isOnBlankDuckAIChat: @escaping () -> Bool = { false },
                                    isOnDuckAITab: @escaping () -> Bool = { false }) -> AIChatHistoryViewModel {
        // The disk-backed storage handler also conforms to `DuckAiNativeChatsObserving`
        // (forwarding to its GRDB `ValueObservation` backing). When storage failed to
        // configure at launch the cast yields `nil`, and the reader surfaces a
        // `.storageUnavailable` failure so the screen shows an error rather than a
        // misleading empty list. Fire mode uses isolated storage so persistent chats
        // cannot leak into a fire session.
        let storageHandler = isFireMode ? duckAiFireModeStorageHandler : duckAiNativeStorageHandler
        let reader = ChatHistoryReader(observer: storageHandler as? DuckAiNativeChatsObserving)
        let downloader = ChatHistoryDownloader(storageHandler: storageHandler,
                                               writer: ChatExportWriter(downloadMetadataStore: downloadMetadataStore))
        // The UTI model catalog, for export header attribution. `uniquingKeysWith` rather than
        // `uniqueKeysWithValues:` — the model list is server-supplied so ids may repeat, and the latter crashes on that.
        let modelDisplays: () -> [String: ModelDisplay] = { [weak self] in
            Dictionary((self?.unifiedToggleInputCoordinator?.models ?? []).map { ($0.id, $0.toModelDisplay()) },
                       uniquingKeysWith: { first, _ in first })
        }
        let pinner: ChatPinning? = storageHandler.map { storage in
            ChatPinner(storageHandler: storage, syncCleaner: isFireMode ? nil : aiChatSyncCleaner)
        }
        return AIChatHistoryViewModel(
            reader: reader,
            featureFlagger: featureFlagger,
            fireExecutor: fireExecutor,
            downloader: downloader,
            modelDisplays: modelDisplays,
            pinner: pinner,
            source: source,
            isFireMode: isFireMode,
            isOnBlankDuckAIChat: isOnBlankDuckAIChat,
            isOnDuckAITab: isOnDuckAITab
        )
    }

    func tabDidRequestBookmarks(tab: TabViewController) {
        recordNewTabPageSessionMenuEntry(.menuBookmarks)
        PixelKit.fire(Pixel.Event.bookmarksButtonPressed,
                      options: .parameters([PixelParameters.originatedFromMenu: "1"]))
        onBookmarksPressed()
    }
    
    func tabDidRequestEditBookmark(tab: TabViewController) {
        onBookmarkEdit()
    }
    
    func tabDidRequestDownloads(tab: TabViewController) {
        recordNewTabPageSessionMenuEntry(.menuDownloads)
        segueToDownloads()
    }
    
    func tab(_ tab: TabViewController,
             didRequestAutofillLogins account: SecureVaultModels.WebsiteAccount?,
             source: AutofillSettingsSource, extensionPromotionManager: AutofillExtensionPromotionManaging? = nil) {
        // In-page autofill reaches this too, so the source is what identifies the menu entry.
        if source == .overflow {
            recordNewTabPageSessionMenuEntry(.menuPasswords)
        }
        launchAutofillLogins(with: currentTab?.url, currentTabUid: tab.tabModel.uid, source: source, selectedAccount: account, extensionPromotionManager: extensionPromotionManager)
    }

    func tab(_ tab: TabViewController,
             didRequestDataImport source: DataImportViewModel.ImportScreen, onFinished: @escaping () -> Void, onCancelled: @escaping () -> Void) {
        launchDataImport(source: source, onFinished: onFinished, onCancelled: onCancelled)
    }

    func tabDidRequestSettings(tab: TabViewController) {
        endNewTabPageSessionWithMenuItem()
        segueToSettings()
    }

    func tab(_ tab: TabViewController,
             didRequestSettingsToLogins account: SecureVaultModels.WebsiteAccount,
             source: AutofillSettingsSource) {
        segueToSettingsAutofillWith(account: account, card: nil, source: source)
    }

    func tab(_ tab: TabViewController, didRequestSettingsToCreditCards card: SecureVaultModels.CreditCard, source: AutofillSettingsSource) {
        segueToSettingsAutofillWith(account: nil, card: card, source: source)
    }

    func tabDidRequestSettingsToCreditCardManagement(_ tab: TabViewController, source: AutofillSettingsSource) {
        segueToSettingsAutofillWith(account: nil, card: nil, showCardManagement: true, source: source)
    }

    func tabDidRequestSettingsToVPN(_ tab: TabViewController, origin: SubscriptionFunnelOrigin) {
        recordNewTabPageSessionMenuEntry(.menuVpn)
        noteNewTabPageSessionVPNStateBeforeLeaving()
        presentNetworkProtectionStatusSettingsModal(entryPoint: .browsingMenu(origin: origin))
    }

    func tabDidRequestSettingsToAIChat(_ tab: TabViewController) {
        segueToSettingsAIChat()
    }

    func tabDidRequestSettingsToSync(_ tab: TabViewController) {
        segueToSettingsSync(with: SyncSettingsViewController.SourceConstants.aiChat)
    }

    func tabDidRequestSettingsToDataClearing(_ tab: TabViewController) {
        segueToSettingsDataClearing()
    }

    func tabContentProcessDidTerminate(tab: TabViewController) {
        findInPageView?.done()

        // Only reload current if the app is not in the background - need to ensure we reload in
        //  in inactive state in case we're coming to the foreground
        let shouldReload = UIApplication.shared.applicationState != .background
        tabManager.invalidateCache(forController: tab, reloadCurrent: shouldReload)
    }

    func showBars() {
        chromeManager.reset()
    }

    private func revealFloatingChromeImmediately() {
        guard isFloatingUIEnabled else { return }
        chromeManager.reset(animated: false)
    }
    
    func tabDidRequestFindInPage(tab: TabViewController) {
        updateFindInPage()
        _ = findInPageView?.becomeFirstResponder()

        viewCoordinator.hideNavigationBarWithBottomPosition()
    }

    func closeFindInPage(tab: TabViewController) {
        if #available(iOS 16.0, *), tab.findInPageImplementation == .system {
            dismissSystemFindNavigator(for: tab)
            return
        }

        if tab === currentTab {
            findInPageView?.done()
        } else if let backend = tab.customFindInPage, findInPageView?.findInPage === backend {
            findInPageView?.done()
        }
        tab.endCustomFindInPage()
    }
    
    func tabDidRequestFireButtonPulse(tab: TabViewController) {
        showFireButtonPulse()
    }

    func tabDidRequestDeleteContextualChat(tab: TabViewController, chatID: String) {
        let cleaner = HistoryCleaner(featureFlagger: featureFlagger,
                                     privacyConfig: privacyConfigurationManager,
                                     nativeStorageHandler: duckAiNativeStorageHandler,
                                     featureFlagProvider: AIChatFeatureFlagProvider(featureFlagger: featureFlagger))
        Task { @MainActor in
            await cleaner.deleteAIChat(chatID: chatID)
        }
    }
    
    func tabDidRequestPrivacyDashboardButtonPulse(tab: TabViewController, animated: Bool) {
        if animated {
            showPrivacyDashboardButtonPulse()
        } else {
            dismissPrivacyDashboardButtonPulse()
        }
    }

    func tabDidRequestSearchBarRect(tab: TabViewController) -> CGRect {
        searchBarRect
    }

    func tab(_ tab: TabViewController,
             didRequestPresentingTrackerAnimation privacyInfo: PrivacyInfo,
             isCollapsing: Bool) {
        guard currentTab === tab,
              !adBlockingAvailability.shouldShowAnimation(for: privacyInfo.url)
        else { return }
        viewCoordinator.omniBar?.startTrackersAnimation(privacyInfo, forDaxDialog: !isCollapsing)
    }

    func tabDidRequestPresentingYouTubeAdBlockAnimation(tab: TabViewController) {
        guard currentTab === tab else { return }
        viewCoordinator.omniBar?.showYouTubeAdBlockNotification()
    }

    func tab(_ tab: TabViewController, didGrantSitePermissions permissionTypes: Set<SitePermissionType>) {
        guard currentTab === tab else { return }
        let orderedPermissionTypes = SitePermissionType.allCases.filter(permissionTypes.contains)
        sitePermissionAnimationTab = tab
        viewCoordinator.menuToolbarButton.animateSitePermissionGranted(orderedPermissionTypes)
        viewCoordinator.omniBar.barView.menuButton.animateSitePermissionGranted(orderedPermissionTypes)
    }

    func tabDidCancelSitePermissionAnimation(_ tab: TabViewController) {
        guard sitePermissionAnimationTab === tab else { return }
        viewCoordinator.menuToolbarButton.cancelSitePermissionAnimation()
        viewCoordinator.omniBar.barView.menuButton.cancelSitePermissionAnimation()
        sitePermissionAnimationTab = nil
    }

    func tabDidRequestShowingMenuHighlighter(tab: TabViewController) {
        showMenuHighlighterIfNeeded()
    }

    private func newTabAnimation(completion: @escaping () -> Void) {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()

        let x = view.frame.midX
        let y = view.frame.midY
        
        let theme = ThemeManager.shared.currentTheme
        let view = UIView(frame: CGRect(x: x, y: y, width: 5, height: 5))
        view.layer.borderWidth = 1
        view.layer.cornerRadius = 10
        view.layer.borderColor = theme.barTintColor.cgColor
        view.backgroundColor = theme.backgroundColor
        view.center = self.view.center
        self.view.addSubview(view)
        UIView.animate(withDuration: 0.3, animations: {
            view.frame = self.view.frame
            view.alpha = 0.9
        }, completion: { _ in
            view.removeFromSuperview()
            completion()
        })
    }
    
    func tab(_ tab: TabViewController, didRequestPresentingAlert alert: UIAlertController) {
        present(alert, animated: true)
    }

    /// Closes a tab the user asked to close; leaving the current tab ends the return session.
    func closeTabOnUserRequest(_ tab: Tab, refreshInPlace: Bool = false) {
        if tab === tabManager.currentTabsModel.currentTab {
            postIdleSessionInstrumentation.sessionEnded(reason: .tabClosed)
        }
        closeTab(tab, refreshInPlace: refreshInPlace)
    }

    /// A tab the user opened, which takes them off the current page.
    func recordUserOpenedTab() {
        postIdleSessionInstrumentation.sessionEnded(reason: .tabOpened)
    }

    /// A tab picked from the tabs bar or a keyboard shortcut, once it is on screen.
    func recordDirectTabSelection(of tab: Tab) {
        postIdleSessionInstrumentation.sessionEnded(reason: .tabSelected)
        if tab.isAITab {
            fireAIChatEntryPointPixel(source: .tabsBarExistingChat, opensNewTab: false, hasPrompt: false)
            // This tab was shown before the entry started, so report it again for the entry.
            reportDuckAISessionCurrentTab()
        }
    }

    private func selectTabBySwipe(_ tab: Tab) {
        isSelectingTabBySwipe = featureFlagger.isFeatureOn(.aiChatTabHandoffImprovements)
        defer { isSelectingTabBySwipe = false }
        selectTab(tab)
    }

    func selectTab(_ tab: Tab) {
        if tab.uid != tabManager.currentTabsModel.currentTab?.uid {
            newTabPageSessionInstrumentation.visitEnded(terminalAction: .selectOtherTab)
            recordDuckAISessionPendingExit(.tabSwitched)
        }
        viewCoordinator.navigationBarContainer.alpha = 1
        allowContentUnderflow = false

        let previousTab = tabManager.current()
        if let tab = tabManager.select(tab, dismissCurrent: false)  {
            transitionTo(tab: tab, from: previousTab)
        }
    }

    func tabCheckIfItsBeingCurrentlyPresented(_ tab: TabViewController) -> Bool {
        return currentTab === tab
    }

    func tab(_ tab: TabViewController, didRequestLoadURL url: URL) {
        loadUrlRespectingAIBoundary(url, fromExternalLink: true)
    }

    func tab(_ tab: TabViewController, didRequestLoadQuery query: String) {
        loadQuery(query)
    }
    
    func tabDidRequestRefresh(tab: TabViewController) {
        hideNotificationBarIfBrokenSitePromptShown(afterRefresh: true)
    }

    func tabDidRequestNavigationToDifferentSite(tab: TabViewController) {
        hideNotificationBarIfBrokenSitePromptShown()
    }

}

extension MainViewController: TabSwitcherDelegate {

    func tabSwitcherDidDismiss(_ tabSwitcher: TabSwitcherViewController) {
        remoteMessageImpressionReporter.scheduleCheck()
        recordPendingNewTabPagePresentationIfVisible()

        let pendingKeyboard = pendingTabSwitcherKeyboard
        pendingTabSwitcherKeyboard = nil
        if let pendingKeyboard,
           pendingKeyboard.requestID == appOpenKeyboardRequestID,
           pendingKeyboard.tab === tabManager.currentTabsModel.currentTab {
            showKeyboardOnNewTabPageIfAllowed()
        }
    }

    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, didFinishWithSelectedTab tab: Tab?) {
        defer {
            showMenuHighlighterIfNeeded()
            applyWidth()
        }
        let previousTab = currentTab
        // A New Tab Page often has no tab controller, so only the model tells Done apart from a pick.
        let previousTabModel = tabManager.currentTabsModel.currentTab
        
        guard tab !== previousTab?.tabModel else {
            // Done returns to the same page without an attach; its focus remembered on opening is stale now.
            previousTabModel?.wasInputFocusedBeforeTabSwitch = false
            if daxDialogsManager.shouldShowFireButtonPulse {
                showFireButtonPulse()
            }
            themeColorManager.updateThemeColor()
            return
        }
        
        if let tab {
            // Only a chosen tab is a terminal; dismissing with none selected creates a new tab,
            // which opens its own visit instead.
            newTabPageSessionInstrumentation.visitEnded(terminalAction: .selectOtherTab)
            if tab.isAITab {
                fireAIChatEntryPointPixel(source: .tabSwitcherExistingChat, opensNewTab: false, hasPrompt: false)
            }
            recordDuckAISessionPendingExit(.tabSwitched)
            tabManager.select(tab, dismissCurrent: false)
        }

        guard let newTab = tabManager.current(createIfNeeded: true) else {
            assertionFailure("Couldn't create new tab")
            return
        }
        let shouldFocusKeyboard = newTab.tabModel.isHomeTab
            && (newTab.tabModel !== previousTabModel
                || (pendingTabSwitcherKeyboard?.tab === newTab.tabModel
                    && pendingTabSwitcherKeyboard?.requestID == appOpenKeyboardRequestID))
            && !isDismissingTabSwitcherForFire && !isClearingNavigationForAppOpen
        transitionTo(tab: newTab, from: previousTab)
        if #available(iOS 26, *), isDuckAIAndInputLiquidGlassEnabled, newTab.isAITab {
            view.layoutIfNeeded()
            updateScrollInteractionIfNeeded()
        }
        // Transitioning invalidates the previous request; only this tab can receive focus after dismissal.
        pendingTabSwitcherKeyboard = shouldFocusKeyboard ? (newTab.tabModel, appOpenKeyboardRequestID) : nil
    }

    private func animateLogoAppearance() {
        newTabPageViewController?.view.transform = CGAffineTransform().scaledBy(x: 0.5, y: 0.5)
        newTabPageViewController?.view.alpha = 0.0
        UIView.animate(withDuration: 0.2, delay: 0.1, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.newTabPageViewController?.view.transform = .identity
            self.newTabPageViewController?.view.alpha = 1.0
        }
    }

    private func deferNTPAppearance() {
        newTabPageViewController?.view.alpha = 0.0
        UIView.animate(withDuration: 0.2, delay: 0.2, options: [.curveEaseInOut, .beginFromCurrentState]) {
            self.newTabPageViewController?.view.alpha = 1.0
        }
    }

    func tabSwitcherDidRequestNewTab(tabSwitcher: TabSwitcherViewController) {
        tabSwitcherNewTabWithAnimation()
    }

    func tabSwitcherDidRequestNewFireTab(tabSwitcher: TabSwitcherViewController, source: FireModeSwitchSource) {
        recordDuckAISessionPendingExit(.fireTabOpened)
        tabManager.setBrowsingMode(.fire, source: source)
        tabSwitcherNewTabWithAnimation()
    }

    func tabSwitcherDidRequestNewNormalTab(tabSwitcher: TabSwitcherViewController) {
        recordDuckAISessionPendingExit(.newTabOpened)
        tabManager.setBrowsingMode(.normal, source: .tabSwitcherLongPress)
        tabSwitcherNewTabWithAnimation()
    }

    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, editBookmarkForUrl url: URL) {
        guard let bookmark = self.menuBookmarksViewModel.bookmark(for: url) else { return }
        tabSwitcher.dismiss(animated: true) {
            self.segueToEditBookmark(bookmark)
        }
    }
    
    func tabSwitcherDidBulkCloseTabs(tabSwitcher: TabSwitcherViewController) {
        // Closing every tab leaves the switcher's own unseen new tab, which it then dismisses onto.
        // `updateCurrentTab()` makes that tab current first, so the dismissal reports no new selection.
        let tab = tabManager.currentTabsModel.currentTab
        let shouldFocusKeyboard = tab?.isHomeTab == true && tab?.viewed == false
        tabsBarController?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        updateCurrentTab()
        pendingTabSwitcherKeyboard = shouldFocusKeyboard ? tab.map { ($0, appOpenKeyboardRequestID) } : nil
    }

    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, willCloseTabs tabs: [Tab]) {
        notifyTabsWillClose(tabs)
    }

    /// Per-tab close side effects `bulkRemoveTabs` skips: Duck.ai generation instrumentation + (18.4+) web-extension close events.
    func notifyTabsWillClose(_ tabs: [Tab]) {
        if tabs.contains(where: { $0 === tabManager.currentTabsModel.currentTab }) {
            postIdleSessionInstrumentation.sessionEnded(reason: .tabClosed)
        }
        recordDuckAISessionCloseIfNeeded(closingTabs: tabs)
        discardNewTabPageSessionIfHostingTabClosed(tabs)

        newTabPageControllerStore.removePages(for: tabs)
        for tab in tabs {
            reportDuckAITabClosedIfNeeded(tab)
        }

        if #available(iOS 18.4, *) {
            for tab in tabs {
                webExtensionEventsCoordinator?.didCloseTab(tab)
            }
        }
    }

    @discardableResult
    func closeTabs(_ tabs: [Tab], in model: TabsModelManaging, canClose: (Tab) -> Bool) -> Set<String> {
        let selectedTab = model.currentTab
        var closedIDs = Set<String>()
        for tab in tabs where canClose(tab) {
            newTabPageControllerStore.removePage(for: tab)
            recordDuckAISessionCloseIfNeeded(closingTabs: [tab])
            if #available(iOS 18.4, *) {
                webExtensionEventsCoordinator?.didCloseTab(tab)
            }
            discardNewTabPageSessionIfHostingTabClosed([tab])
            reportDuckAITabClosedIfNeeded(tab)

            tabManager.remove(tab: tab, in: model)
            if model.indexOf(tab: tab) == nil {
                closedIDs.insert(tab.uid)
            }
        }
        guard !closedIDs.isEmpty, isViewLoaded, tabManager.currentTabsModel === model else { return closedIDs }
        hideSuggestionTray()
        hideNotificationBarIfBrokenSitePromptShown()
        if model.currentTab !== selectedTab {
            updateCurrentTab()
            showKeyboardOnNewTabPageIfAllowed()
        } else {
            themeColorManager.updateThemeColor()
            refreshTabIcon()
            refreshTabBar()
            swipeTabsCoordinator?.refresh(tabsModel: model, scrollToSelected: true)
        }
        return closedIDs
    }

    func closeCurrentTabAndOpenNewTabPage() {
        guard let tab = currentTab?.tabModel else { return }
        closeTab(tab, behavior: .createEmptyTabAtSamePosition)
    }

    func closeTab(_ tab: Tab,
                  behavior: TabClosingBehavior = .onlyClose,
                  clearTabHistory: Bool = true,
                  refreshInPlace: Bool = false,
                  allowingKeyboard: Bool = true) {
        let closesCurrentTab = tab === tabManager.currentTabsModel.currentTab
        newTabPageControllerStore.removePage(for: tab)
        recordDuckAISessionCloseIfNeeded(closingTabs: [tab])

        func replaceTabWith(newTab: Tab) {
            tabManager.replace(tab: tab, withNewTab: newTab, clearTabHistory: clearTabHistory)
            tabManager.select(newTab, dismissCurrent: false)
            showBars() // In case the browser chrome bars are hidden when calling this method
        }
        if #available(iOS 18.4, *) {
            webExtensionEventsCoordinator?.didCloseTab(tab)
        }

        discardNewTabPageSessionIfHostingTabClosed([tab])
        reportDuckAITabClosedIfNeeded(tab)

        hideSuggestionTray()
        hideNotificationBarIfBrokenSitePromptShown()
        themeColorManager.updateThemeColor()

        // Captured before removal so the tabs bar can delete exactly this cell in place.
        let removedIndex = tabManager.currentTabsModel.indexOf(tab: tab)

        switch behavior {
        case .createEmptyTabAtSamePosition:
            let newTab = Tab(fireTab: tabManager.currentTabsModel.shouldCreateFireTabs)
            replaceTabWith(newTab: newTab)
        case .createOrReuseEmptyTab:
            tabManager.remove(tab: tab, clearTabHistory: clearTabHistory)
            if let existing = tabManager.firstHomeTab() {
                tabManager.select(existing, dismissCurrent: false)
            } else {
                tabManager.addHomeTab()
            }
            showBars() // In case the browser chrome bars are hidden when calling this method
        case .createNewChat:
            let aiChatLink = Link(title: nil, url: aiChatSettings.aiChatURL)
            let newTab = Tab(link: aiChatLink, fireTab: tabManager.currentTabsModel.shouldCreateFireTabs)
            replaceTabWith(newTab: newTab)
        case .onlyClose:
            tabManager.remove(tab: tab, clearTabHistory: clearTabHistory)
        }

        // In-place close: delete the cell before updateCurrentTab() so the follow-up restyle stays in
        // place instead of reloading (a reload flashes the hover highlight on the wrong tab).
        if refreshInPlace, behavior == .onlyClose, let removedIndex {
            tabsBarController?.removeTab(at: removedIndex, tabsModel: tabManager.currentTabsModel)
            updateCurrentTab()
        } else {
            updateCurrentTab()
            refreshTabBar()
        }
        if closesCurrentTab && allowingKeyboard {
            showKeyboardOnNewTabPageIfAllowed()
        }
    }

    func tabSwitcherDidRequestForgetAll(tabSwitcher: TabSwitcherViewController, fireRequest: FireRequest) {
        self.forgetAllWithAnimation(request: fireRequest) { [weak self] in
            self?.pendingTabSwitcherKeyboard = nil
            self?.isDismissingTabSwitcherForFire = true
            tabSwitcher.dismissIfPossible(animated: false)
            self?.isDismissingTabSwitcherForFire = false
        }
    }

    func tabSwitcherDidRequestCloseAll(tabSwitcher: TabSwitcherViewController) {
        recordDuckAISessionCloseIfNeeded(closingTabs: tabSwitcher.tabsModel.tabs)
        for tab in tabSwitcher.tabsModel.tabs {
            reportDuckAITabClosedIfNeeded(tab)
        }

        endNewTabPageSessionWithDataClearing()

        let foregroundEntryDate = lastForegroundEntryDate
        Task {
            let request: FireRequest
            switch tabSwitcher.selectedBrowsingMode {
            case .fire:
                request = FireRequest(options: .all, trigger: .manualFire, scope: .fireMode, source: .tabSwitcher)
            case .normal:
                request = FireRequest(options: .tabs, trigger: .manualFire, scope: .normalMode, source: .tabSwitcher)
            }
            await fireExecutor.burn(request: request, applicationState: .unknown)
            // In normal mode the switcher dismisses onto the new tab the burn leaves.
            if case .normalMode = request.scope,
               lastForegroundEntryDate == foregroundEntryDate,
               isAppOpenKeyboardWindowVisible, presentedViewController === tabSwitcher,
               let tab = tabManager.currentTabsModel.currentTab, tab.isHomeTab {
                pendingTabSwitcherKeyboard = (tab, appOpenKeyboardRequestID)
            }
            tabSwitcher.dismissIfPossible()
        }
    }

    func tabSwitcherDidReorderTabs(tabSwitcher: TabSwitcherViewController) {
        tabsBarController?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
        swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel, scrollToSelected: true)
    }

    func tabSwitcherDidRequestAIChatTab(tabSwitcher: TabSwitcherViewController) {
        fireAIChatUsagePixelAndSetFeatureUsed(.openAIChatFromTabManager)
        // The tab is created here, so `openAIChatInTab` would see it blank and report no new tab.
        // It shows Duck.ai, not a New Tab Page, so it starts no New Tab Page visit.
        let openChatTab = {
            self.newTab(allowingKeyboard: false, startsNewTabPageSessionVisit: false)
            self.openAIChat(source: .tabSwitcher, reportsNewTab: true)
        }
        newTabTransitions.open(openChatTab)
    }

    var tabSwitcherSupportsAIChatDrafts: Bool {
        unifiedToggleInputFeature.isFullTabChatInputAvailable && aiChatSettings.isAIChatEnabled
    }

    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, didRequestAIChatWith tabs: [Tab]) {
        let mode = tabSwitcher.selectedBrowsingMode
        if tabSwitcher.isEditing {
            let tabIDs = tabSwitcher.selectedTabs.compactMap { tabSwitcher.tabsModel.get(tabAt: $0.row)?.uid }
            pendingTabSwitcherMultiSelection = (mode, Set(tabIDs))
        }
        newTabTransitions.openClosingTabManager(dismiss: { animated, completion in
            tabSwitcher.dismiss(animated: animated, completion: completion)
        }) { [weak self] in
            guard let self, self.tabManager.currentBrowsingMode == mode,
                  !self.clearInProgress, self.tabSwitcherSupportsAIChatDrafts,
                  let currentTab = self.currentTab else { return nil }
            self.setUpUnifiedToggleInputIfNeeded()
            guard self.unifiedToggleInputCoordinator != nil else { return nil }

            let tabsModel = self.tabManager.tabsModel(for: mode)
            let eligibleTabs = TabSwitcherAIChatAttachmentPolicy.eligibleTabs(in: tabs)
            let attachments = eligibleTabs.compactMap { tab -> UnifiedToggleInputTabAttachment? in
                guard let link = tab.link, tabsModel.tabs.contains(where: { $0 === tab }) else { return nil }
                return UnifiedToggleInputTabAttachment(tabId: tab.uid, title: link.displayTitle, url: link.url,
                                                       source: .tabPicker, isFromTabSwitcher: true)
            }
            guard !attachments.isEmpty else { return nil }

            let chatURL = currentTab.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
            let source = self.fireAIChatEntryPointPixel(source: .tabSwitcher, opensNewTab: true, hasPrompt: false)
            let recipient = self.tabManager.add(url: chatURL, inBackground: true, inheritedAttribution: nil,
                                                in: tabsModel) {
                $0.tabModel.duckAIEntrySource = source
                $0.tabModel.newChatInputRequest = DuckAINewChatInputRequest()
                $0.tabModel.pendingPageAttachmentDraft = attachments
                $0.tabModel.startedWithBrowserMenuAttachments = true
            }
            return { self.selectTab(recipient.tabModel) }
        }
    }

    func tabSwitcherBeginsNewTabTransition(_ tabSwitcher: TabSwitcherViewController) -> Bool {
        newTabTransitions.prepare(from: .tabManager)
    }

    func tabSwitcherDidRequestNewChatFromLongPressMenu(tabSwitcher: TabSwitcherViewController) {
        newChatLongPressMenuAction()
    }

    func tabSwitcher(_ tabSwitcher: TabSwitcherViewController, didRequestAIChat chatID: String) {
        fireAIChatUsagePixelAndSetFeatureUsed(.openAIChatFromTabManager)
        fireAIChatEntryPointPixel(source: .tabSwitcher, opensNewTab: true, hasPrompt: false)
        loadUrlInNewTab(aiChatSettings.aiChatURL.withChatID(chatID), inheritedAttribution: nil) {
            $0.duckAIEntrySource = .tabSwitcher
        }
    }

    func tabSwitcherDidRequestDataClearingSettings(_ tabSwitcher: TabSwitcherViewController) {
        tabSwitcher.dismissForDataClearingSettings {
            self.segueToSettingsDataClearing()
        }
    }

    func tabSwitcherHasDuckAIChats(_ tabSwitcher: TabSwitcherViewController) -> Bool {
        hasDuckAIChats
    }

    func tabSwitcherDidRequestAIChatHistory(_ tabSwitcher: TabSwitcherViewController) {
        openAIChatHistory(source: .tabSwitcher)
    }

    private func tabSwitcherNewTabWithAnimation() {
        // The new tab shows its own keyboard, so a pick the switcher reported just before doesn't add a second one.
        pendingTabSwitcherKeyboard = nil
        // The transition carries the new page in, so the page's own entrance would run behind it.
        if !newTab() {
            animateNewTabPageEntrance()
        }
        themeColorManager.updateThemeColor()
    }

    private func animateNewTabPageEntrance() {
        if newTabPageViewController?.isShowingLogo == true, !aiChatSettings.isAIChatSearchInputUserSettingsEnabled {
            animateLogoAppearance()
        } else if aiChatSettings.isAIChatSearchInputUserSettingsEnabled {
            deferNTPAppearance()
        }
    }
    
}

extension MainViewController: BookmarksDelegate {
    func bookmarksDidSelect(url: URL) {
        recordNewTabPageSessionAction(.selectBookmark)

        dismissOmniBar()
        if url.isBookmarklet() {
            // Runs against the current page rather than navigating, so the visit continues.
            executeBookmarklet(url)
        } else {
            endNewTabPageSessionWithLoad(of: url)
            loadUrlRespectingAIBoundary(url, via: .bookmark)
        }
    }
}

extension MainViewController: TabSwitcherButtonDelegate {

    func launchNewTabWithCurrentMode(_ button: TabSwitcherButton) {
        newTabShortcutAction()
    }
    
    func launchNewNormalTab(_ button: any TabSwitcherButton) {
        newNormalTabLongPressMenuAction()
    }

    func launchNewFireTab(_ button: TabSwitcherButton) {
        newFireTabLongPressMenuAction()
    }

    func launchNewChat(_ button: TabSwitcherButton) {
        newChatLongPressMenuAction()
    }

    var isNewChatAvailable: Bool {
        aiChatSettings.isAIChatEnabled
    }

    func showTabSwitcher(_ button: TabSwitcherButton) {
        recordNewTabPageSessionAction(.tapTabViewerToolbar)
        requestTabSwitcher()
    }

    /// Single entry point for every tab-switcher request.
    /// Fires the same counted/daily pixels and dismisses the active input state.
    /// Not `private` because the UTI extension in `MainViewController+UnifiedToggleInput`
    /// calls it from another file.
    func requestTabSwitcher() {
        PixelKit.fire(Pixel.Event.tabBarTabSwitcherOpened,
                      options: .parameters([PixelParameters.browsingMode: tabManager.currentBrowsingMode.pixelParamValue]))
        var openedDailyParams = TabSwitcherOpenDailyPixel().parameters(with: tabManager.allTabsModel.tabs)
        openedDailyParams[PixelParameters.browsingMode] = tabManager.currentBrowsingMode.pixelParamValue
        PixelKit.fire(Pixel.Event.tabSwitcherOpenedDaily, frequency: .legacyDailyNoSuffix, options: .parameters(openedDailyParams))

        performActionIfAITab { PixelKit.fire(Pixel.Event.aiChatTabSwitcherOpened, frequency: .dailyAndCount) }

        // Opening the switcher hides input programmatically; preserve the focus it had before cancellation.
        rememberNewTabPageInputFocusForTabSwitch()
        // Keyboard focus left pending by an earlier switcher that never reported its dismissal is stale now.
        pendingTabSwitcherKeyboard = nil
        // A card resting above the keyboard under a top bar leaves as Back does; snapping it away would cross the screen.
        if let coordinator = unifiedToggleInputCoordinator, coordinator.placement == .aboveKeyboardUnderTopBar {
            leaveUnifiedToggleInputAsBackDoes(coordinator) { [weak self] in self?.showTabSwitcher() }
        } else {
            UIView.performWithoutAnimation {
                performCancel(animated: false)
            }
            showTabSwitcher()
        }
    }

    func showTabSwitcher() {
        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self] in
            self?.presentTabSwitcher()
        }
    }

    private func presentTabSwitcher() {
        if !tabManager.currentTabsModel.allowsEmpty
            && tabManager.current(createIfNeeded: true) == nil {
            fatalError("Unable to get current tab")
        }
        if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
            ntpAfterIdleInstrumentation.tabSwitcherSelectedFromNTP(afterIdle: tab.openedAfterIdle)
        }
        postIdleSessionInstrumentation.sessionEnded(reason: .tabSwitcherSelected)
        // Don't clear `openedAfterIdle` on switcher open — the after-idle session
        // ends on actual tab transition (see `transitionTo`), not on peeking.
        hideNotificationBarIfBrokenSitePromptShown()
        updatePreviewForCurrentTab(reportingSnapshotTimeout: true) {
            ViewHighlighter.hideAll()
            Task { @MainActor in
                await self.segueToTabSwitcher()
            }
        }
    }
}

// MARK: - UIGestureRecognizerDelegate

extension MainViewController: UIGestureRecognizerDelegate {

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // A tab swipe owns its touch, so the input it starts on can't also read it as a tap.
        !(gestureRecognizer is UnifiedInputSwipeTabsPanGestureRecognizer && featureFlagger.isAIChatSwipeChromeRefinementsEnabled)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let pan = gestureRecognizer as? UnifiedInputSwipeTabsPanGestureRecognizer {
            return shouldBeginUnifiedInputSwipeTabsPan(pan)
        }
        return true
    }
}

extension MainViewController: GestureToolbarButtonDelegate {
    
    func singleTapDetected(in sender: GestureToolbarButton) {
        recordNewTabPageSessionAction(.tapBookmarksToolbarItem)
        recordNewTabPageSessionDeparture()
        PixelKit.fire(Pixel.Event.bookmarksButtonPressed,
                      options: .parameters([PixelParameters.originatedFromMenu: "0"]))
        onBookmarksPressed()
    }
    
    func longPressDetected(in sender: GestureToolbarButton) {
        quickSaveBookmark()
    }
    
}

// MARK: - Fire Button Logic

extension MainViewController {

    /// With `screenLeftOpen`, an app open closes only that screen and keeps any pending keyboard request.
    func clearNavigationStack(dismissing screenLeftOpen: UIViewController? = nil, completion: (() -> Void)? = nil) {
        let forAppOpen = screenLeftOpen != nil
        isClearingNavigationForAppOpen = forAppOpen
        defer { isClearingNavigationForAppOpen = false }
        dismissOmniBar(animated: !forAppOpen)

        if let presented = presentedViewController, !forAppOpen || presented === screenLeftOpen {
            presented.dismiss(animated: false) { [weak self] in
                self?.clearNavigationStack(dismissing: screenLeftOpen, completion: completion)
            }
        } else {
            completion?()
        }
    }

    func forgetAllWithAnimation(request: FireRequest,
                                transitionCompletion: (() -> Void)? = nil,
                                showNextDaxDialog: Bool = false,
                                suppressPostFireKeyboard: Bool = false) {
        let spid = Instruments.shared.startTimedEvent(.clearingData)
        let tabsCount = tabsCount(for: request.scope)
        // Tab teardown resets the keyboard request ID; keep background/return cancellation valid across the whole burn.
        let foregroundEntryDate = lastForegroundEntryDate
        // Read before the burn: the page it lands on marks onboarding's last dialog as seen as soon as it
        // appears, before the keyboard below is decided.
        let isKeyboardHeldForOnboarding = isNewTabPageKeyboardHeldForOnboarding

        firePixels(for: request)
        productSurfaceTelemetry.dataClearingUsed()
        endNewTabPageSessionWithDataClearing()
        endSessionsWithDataClearing(request)
        unifiedToggleInputCoordinator?.clearResubmitHistory()

        // When a single-tab burn lands on the New Tab Page, it attaches before `didFinishBurningTabs` runs.
        // Wider manual burns set this marker in that callback.
        if case .tab = request.scope {
            isAttachingNewTabPageAfterFire = true
        }

        fireExecutor.prepare(for: request)
        
        // The page the burn lands on attaches behind the animation. Its visit starts once the animation
        // is gone and the user can see it, so a tap made while the flames still cover it is not mistaken
        // for the user acting before the keyboard came up. With no animation, the page is uncovered at once.
        let newTabPageCover = newTabPagePresentation.beginCovering()
        let instrumentation = DefaultFireAnimationInstrumentation(request: request)
        fireButtonAnimator.animate(instrumentation: instrumentation) {
            instrumentation.burnDidStart(accepted: !self.fireExecutor.burnInProgress)
            await self.fireExecutor.burn(request: request, applicationState: .unknown)
            instrumentation.burnDidFinish()
            Instruments.shared.endTimedEvent(for: spid)
            self.daxDialogsManager.resumeRegularFlow()
        } onTransitionCompleted: { [weak self] in
            self?.presentPostBurnMessage(tabsCount: tabsCount, request: request)
            transitionCompletion?()
        } completion: {
            self.subscriptionDataReporter.saveFireCount()

            // Ideally this should happen once data clearing has finished AND the animation is finished
            if showNextDaxDialog {
                self.newTabPageViewController?.showNextDaxDialog()
            } else if request.options.contains(.tabs) && !self.isEscapeHatchBurn(request) && !suppressPostFireKeyboard {
                // Escape-hatch burns restore focus in `restoreFocusModeAfterBurnIfNeeded`.
                // Tab changes, backgrounding and user dismissals invalidate the same keyboard request.
                let requestID = self.appOpenKeyboardRequestID
                let showKeyboardAfterFireButton = DispatchWorkItem { [weak self] in
                    guard let self,
                          self.lastForegroundEntryDate == foregroundEntryDate,
                          self.appOpenKeyboardRequestID == requestID,
                          self.isAppOpenKeyboardWindowVisible,
                          self.isNewTabPageVisible,
                          self.tabManager.currentTabsModel.currentTab?.isHomeTab == true else { return }
                    let showsKeyboard = NewTabPageKeyboardPolicy().showsKeyboardAfterFire(
                        onDuckAITab: self.currentTab?.isAITab == true,
                        stillOnboarding: isKeyboardHeldForOnboarding || self.isNewTabPageKeyboardHeldForOnboarding)
                    guard showsKeyboard,
                          !self.isNewTabPageKeyboardBlockedByDialog,
                          !self.daxDialogsManager.isShowingContextualOnboardingDialog else { return }
                    self.enterSearchAutomatically()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: showKeyboardAfterFireButton)
                self.showKeyboardAfterFireButton = showKeyboardAfterFireButton
            }

            // The NTP's viewDidAppear may have fired during the fire animation and already called
            // nextHomeScreenMessageNew(), setting currentHomeSpec (e.g. to .final for the "High five!"
            // dialog). Calling clearedBrowserData() unconditionally would reset currentHomeSpec to nil,
            // making isShowingContextualOnboardingDialog return false and allowing the subscription promo
            // to appear on top of the pending dialog when the user backgrounds and foregrounds.
            //
            // When a home spec is already set, the browsing context was already cleared inside
            // nextHomeScreenMessageNew(); skip the redundant call here.
            if !self.daxDialogsManager.isShowingContextualOnboardingDialog {
                self.daxDialogsManager.clearedBrowserData()
            }
        } onOverlayRemoved: { [weak self] in
            self?.newTabPagePresentation.endCovering(newTabPageCover)
        }
    }
    
    private func tabsCount(for scope: FireRequest.Scope) -> Int {
        switch scope {
        case .tab:
            return 1
        case .fireMode:
            return tabManager.tabsModel(for: .fire).count
        case .normalMode:
            return tabManager.tabsModel(for: .normal).count
        case .all:
            return tabManager.allTabsModel.count
        }
    }
    
    @MainActor
    private func presentPostBurnMessage(tabsCount: Int, request: FireRequest) {
        let message = UserText.scopedFireConfirmationTabsDeletedToast(tabCount: tabsCount)
        // Escape-hatch-hide burns restore the keyboard, which would cover a bottom toast — show it at the top.
        let location: ActionMessageView.PresentationLocation = isEscapeHatchBurn(request)
            ? .top
            : .withBottomBar(andAddressBarBottom: self.appSettings.currentAddressBarPosition.isBottom)
        ActionMessageView.present(message: message, presentationLocation: location)
    }
    
    private func refreshUIAfterClear() {
        if tabManager.currentTabsModel.tabs.isEmpty && tabManager.currentTabsModel.allowsEmpty {
            showTabSwitcher()
            tabSwitcherController?.updateUIForSelectionMode()
            return
        }
        showBars()
        attachHomeScreen()
        refreshTabBar()

        if !autoClearInProgress {
            // We don't need to refresh tabs if autoclear is in progress as nothing has happened yet
            swipeTabsCoordinator?.refresh(tabsModel: tabManager.currentTabsModel)
        }
    }
    
    func showFireButtonPulse() {
        // During Duck.ai fire onboarding we control pulse lifecycle explicitly.
        // Avoid Dax pulse bookkeeping here, because it can immediately clear highlights.
        if duckAIFireOnboardingFlow.state != .active {
            daxDialogsManager.fireButtonPulseStarted()
        }
        guard let window = view.window else { return }
        
        let fireButtonView: UIView?
        if let utiCoordinator = unifiedToggleInputCoordinator, utiCoordinator.hostsAITabAccessoriesElsewhere {
            fireButtonView = utiCoordinator.verticalBarFireButton
        } else if let utiCoordinator = unifiedToggleInputCoordinator, !utiCoordinator.aiTabFireButton.isHidden {
            // In the AI-tab collapsed pose the fire button is the flanking pill button on the
            // left of the UTI input bar — use it instead of the (hidden) legacy toolbar.
            fireButtonView = utiCoordinator.aiTabFireButton
        } else if viewCoordinator.toolbar.isHidden { // This is the iPad case
            fireButtonView = tabsBarController?.fireButton
        } else {
            fireButtonView = findFireButton()
        }
        guard let view = fireButtonView else { return }
        
        if !ViewHighlighter.highlightedViews.contains(where: { $0.view == view }) {
            ViewHighlighter.hideAll()
            ViewHighlighter.showIn(window, focussedOnView: view)
        }
    }

    func findFireButton() -> UIView? {
        let state = mobileCustomization.state

        if state.currentToolbarButton == .fire {
            if isInMinimalChromeLayout {
                return viewCoordinator.omniBar.barView.fireButton
            }
            return viewCoordinator.toolbarFireButton
        } else if state.currentAddressBarButton == .fire {
            return viewCoordinator.omniBar.barView.customizableButton
        } else {
            if isInMinimalChromeLayout {
                return viewCoordinator.omniBar.barView.menuButton
            }
            return viewCoordinator.menuToolbarButton
        }

    }

    private func showPrivacyDashboardButtonPulse() {
        viewCoordinator.omniBar.showOrScheduleOnboardingPrivacyIconAnimation()
    }

    private func dismissPrivacyDashboardButtonPulse() {
        daxDialogsManager.setPrivacyButtonPulseSeen()
        viewCoordinator.omniBar.dismissOnboardingPrivacyIconAnimation()
    }
}

// MARK: - Data Clearing Overlay

extension MainViewController {

    /// Shows a transparent overlay that captures user interactions during data clearing.
    ///
    /// The overlay detects when users attempt to interact with the UI before clearing completes,
    /// which may indicate perceived slowness or incomplete clearing. A pixel is fired on the first
    /// interaction, then the overlay is removed to allow normal user interaction.
    ///
    /// Only shown for manual fire triggers (user-initiated), not auto-clear operations.
    private func showBurningOverlay() {
        guard let window = view.window else { return }

        hideBurningOverlay()

        let overlay = UIView(frame: window.bounds)
        overlay.backgroundColor = .clear

        let tap = UITapGestureRecognizer(target: self, action: #selector(burningOverlayTapped))
        tap.cancelsTouchesInView = false
        overlay.addGestureRecognizer(tap)

        window.addSubview(overlay)
        window.bringSubviewToFront(overlay)
        burningOverlayView = overlay
    }

    /// Removes the burning overlay if it exists.
    private func hideBurningOverlay() {
        burningOverlayView?.removeFromSuperview()
        burningOverlayView = nil
    }

    /// Removes the overlay when user taps during data clearing, and fires a pixel if possible.
    ///
    /// This indicates the user attempted to interact before clearing completed,
    /// which is a secondary SLI metric for measuring perceived clearing performance.
    /// The overlay is always removed to respect user action, even if pixel firing fails.
    @objc private func burningOverlayTapped() {
        if let fireExecutor = fireExecutor as? FireExecutor {
            fireExecutor.pixelsReporter.fireUserActionBeforeCompletionPixel()
        }
        hideBurningOverlay()
    }
}

extension MainViewController: TabManagerFireModeDelegate {

    func tabManagerDidCloseLastFireTab() {
        // # Prevent re-entrant calls
        // Burn Fire Tab, triggered from the Escape Hatch, effectively triggers a Burn sequence.
        // When burning the last Tab, we'd end up here. Purpose of this safety check is to prevent re-entrant Burn sequences
        if fireExecutor.burnInProgress {
            return
        }

        PixelKit.fire(Pixel.Event.fireModeLastTabClosedBurn, frequency: .dailyAndCount)
        Task {
            let request = FireRequest(options: [.data, .aiChats],
                                      trigger: .fireModeAutoClear,
                                      scope: .fireMode,
                                      source: .browsing)
            await fireExecutor.burn(request: request, applicationState: .unknown)
        }
    }
}

extension MainViewController: FireExecutorDelegate {
    
    func willStartBurning(fireRequest: FireRequest) {
        tabManager.longPressLinkAttachmentManager.willStartBurning(fireRequest: fireRequest)
        searchPageHeaderMemory.clear()
        switch fireRequest.trigger {
        case .manualFire:
            showBurningOverlay()
        case .autoClearOnLaunch:
            autoClearInProgress = true
        case .autoClearOnForeground:
            autoClearInProgress = true
            clearNavigationStack()
        case .fireModeAutoClear:
            break
        }
    }
    
    private func firePixels(for request: FireRequest) {
        let tabType = tabManager.viewModelForCurrentTab()?.tab.isAITab == true ? "ai" : "web"
        let browsingMode = tabManager.currentBrowsingMode.pixelParamValue
        let params: [String: String] = [
            PixelParameters.source: request.source.rawValue,
            PixelParameters.tabType: tabType,
            PixelParameters.browsingMode: browsingMode
        ]

        switch request.scope {
        case .all:
            PixelKit.fire(Pixel.Event.forgetAllExecuted, options: .parameters(params))
            PixelKit.fire(Pixel.Event.forgetAllExecutedDaily, frequency: .legacyDailyNoSuffix, options: .parameters(params))
        case .tab:
            PixelKit.fire(Pixel.Event.singleTabBurnExecuted, frequency: .dailyAndCount, options: .parameters(params))
        case .fireMode:
            PixelKit.fire(Pixel.Event.fireModeBurnExecuted, frequency: .dailyAndCount, options: .parameters(params))
        case .normalMode:
            PixelKit.fire(Pixel.Event.normalModeBurnExecuted, frequency: .dailyAndCount, options: .parameters(params))
        }
    }
    
    func willStartBurningTabs(fireRequest: FireRequest) {
        if fireRequest.options.contains(.tabs) {
            newTabPageControllerStore.removePages(for: tabsClearedByFireButton(fireRequest.scope))
        }
        omniBar.endEditing()
        findInPageView?.done()
        reportDuckAIFireButtonClearedTabsIfNeeded(fireRequest)

        if #available(iOS 18.4, *) {
            let tabs: [Tab]
            switch fireRequest.scope {
            case .all:
                tabs = tabManager.allTabsModel.tabs
            case .fireMode:
                tabs = tabManager.tabsModel(for: .fire).tabs
            case .normalMode:
                tabs = tabManager.tabsModel(for: .normal).tabs
            case .tab:
                tabs = []
            }
            for tab in tabs {
                webExtensionEventsCoordinator?.didCloseTab(tab)
            }
        }
    }
    
    func didFinishBurningTabs(fireRequest: FireRequest) {
        guard fireRequest.trigger == .manualFire else { return }
                
        switch fireRequest.scope {
        case .all, .fireMode, .normalMode:
            // Mark the visit after removing tabs and before refreshing the UI. If the refresh shows
            // an empty tab switcher, keep the marker for the New Tab Page reached from there.
            isAttachingNewTabPageAfterFire = true
            refreshUIAfterClear()
        case .tab:
            // For single tab, the UI was already updated in closeTab() → updateCurrentTab()
            return
        }
    }
    
    func willStartBurningData(fireRequest: FireRequest) {
        self.clearInProgress = true
        if #available(iOS 18.4, *) {
            webExtensionEventsCoordinator?.extensionsWillUnload()
            webExtensionManager?.unloadAllExtensions()
        }
    }
    
    func didFinishBurningData(fireRequest: FireRequest) {
        self.clearInProgress = false
        self.postClear?()
        self.postClear = nil
    }

    func didFinishBurning(fireRequest: FireRequest) {
        // Trigger sync if needed after data and aichats finish
        // because data could potentially delete a contextual chat that needs syncing
        if syncService.authState != .inactive {
            syncService.scheduler.requestSyncImmediately()
        }
        // Auto-clear on launch finishes before the app starts its deferred extension load, which waits for the
        // app to be active and protected data to be available, and then loads everything. Reloading here would
        // load WebKit extensions on the main thread at launch, ahead of that gate, and risk a watchdog kill.
        if #available(iOS 18.4, *), webExtensionLifecycleCoordinator?.hasRequestedInitialLoadAndSync == true {
            Task { @MainActor [weak self] in
                guard let self, let coordinator = self.webExtensionLifecycleCoordinator else { return }
                if self.featureFlagger.isFeatureOn(.webExtensionLightweightReload) {
                    await coordinator.reload().value
                } else {
                    await coordinator.load().value
                }
                self.webExtensionEventsCoordinator?.registerExistingTabsAndWindow()
            }
        }
        switch fireRequest.trigger {
        case .manualFire:
            hideBurningOverlay()
            return
        case .autoClearOnLaunch:
            autoClearInProgress = false
            if fireRequest.options.contains(.tabs), hasLoadedInitialView, autoClearShouldRefreshUIAfterClear {
                refreshUIAfterClear()
            }
            autoClearShouldRefreshUIAfterClear = true
        case .autoClearOnForeground:
            autoClearInProgress = false
            if autoClearShouldRefreshUIAfterClear {
                refreshUIAfterClear()
            }
            autoClearShouldRefreshUIAfterClear = true
        case .fireModeAutoClear:
            break
        }
    }
}

extension MainViewController {
    var isFloatingUIEnabled: Bool {
        floatingUIManager.isFloatingUIEnabled
    }

    var isDuckAIAndInputLiquidGlassEnabled: Bool {
        floatingUIManager.isDuckAIAndInputLiquidGlassEnabled
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)

        if !themeColorManager.updateThemeColor() {
            updateStatusBarBackgroundColor()
        }
        // Rebuilding the glass detaches its controls and can dismiss an opening button menu.
        // Unrelated trait changes must preserve that hierarchy.
        if traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle
            || traitCollection.accessibilityContrast != previousTraitCollection?.accessibilityContrast {
            refreshSettledFloatingGlassAppearance()
        }
        updateFindInPage()

        revealChromeIfPinned()
    }

    func refreshStatusBarBackgroundAfterAIChrome() {
        if !themeColorManager.updateThemeColor() {
            updateStatusBarBackgroundColor()
        }
    }

    private func updateStatusBarBackgroundColor() {
        let theme = ThemeManager.shared.currentTheme
        let color: UIColor

        if appSettings.currentAddressBarPosition == .bottom {
            color = theme.backgroundColor
        } else {
            if AppWidthObserver.shared.isPad && traitCollection.horizontalSizeClass == .regular {
                color = theme.tabsBarBackgroundColor
            } else {
                color = theme.omniBarBackgroundColor
            }
        }

        viewCoordinator.setStandardStatusBackgroundColor(color)
    }

    private func decorate() {
        let theme = ThemeManager.shared.currentTheme

        updateStatusBarBackgroundColor()

        setNeedsStatusBarAppearanceUpdate()

        view.backgroundColor = theme.mainViewBackgroundColor

        if floatingUIManager.isFloatingUIEnabled {
            viewCoordinator.navigationBarContainer.backgroundColor = .clear
        } else {
            viewCoordinator.navigationBarContainer.backgroundColor = theme.barBackgroundColor
        }
        viewCoordinator.navigationBarContainer.tintColor = theme.barTintColor
        viewCoordinator.windowControlsRowBackground?.backgroundColor = theme.tabsBarBackgroundColor

        updateWindowedAddressBarCorners()

        viewCoordinator.toolbar.tintColor = UIColor(singleUseColor: .toolbarButton)

        viewCoordinator.toolbarTabSwitcherView.tintColor = UIColor(singleUseColor: .toolbarButton)

        viewCoordinator.logoText.tintColor = theme.ddgTextTintColor

        // This may move when the feature is further developed.
        applyFloatingUIIfNeeded()
    }

    func applyFloatingUIIfNeeded() {
        guard floatingUIManager.isFloatingUIEnabled else { return }
        viewCoordinator.setFloatingUIEnabled(isFloatingUIEnabled, duckAIAndInputLiquidGlassEnabled: isDuckAIAndInputLiquidGlassEnabled)
        FloatingUIChromeStyler().decorateMainViewIfNeeded(manager: floatingUIManager, coordinator: viewCoordinator)
        viewCoordinator.omniBar.adjust(for: appSettings.currentAddressBarPosition)
        viewCoordinator.updateToolbarLayoutForAddressBarPosition(appSettings.currentAddressBarPosition)
        viewCoordinator.bringFloatingNavigationBarToFrontIfNeeded()
        (viewCoordinator.omniBar as? DefaultOmniBarViewController)?.reconcileShadowClip()
        reconcileAIChromeForCurrentTab()
    }

}

extension MainViewController: OnboardingDelegate {

    func presentSubscriptionPaywallFromOnboarding(from controller: UIViewController, onDismiss: @escaping () -> Void) {
        // The onboarding continues with its own VPN setup, so skip the subscription onboarding after purchase.
        let paywall = makeSubscriptionFlowViewController(
            redirectURLComponents: SubscriptionURL.purchaseURLComponentsWithOrigin(SubscriptionFunnelOrigin.onboarding.rawValue),
            includesPostPurchaseOnboarding: false,
            subscriptionExperimentAttributionProvider: PaywallEntryExperimentAttributionProvider(
                wrapping: DefaultSubscriptionExperimentAttributionProvider(featureFlagger: featureFlagger),
                entry: PaywallEntryExperimentAttributionProvider.vpnOnboardingPaywallEntry
            ),
            onFlowEvent: { [weak self] event in
                self?.contextualOnboardingPixelReporter.measureTryVPNPaywallEvent(event)
            },
            isPresentedFromOnboarding: true
        )
        let navigationController = OnboardingSubscriptionFlowNavigationController(rootViewController: paywall)
        navigationController.onDismiss = onDismiss
        controller.present(navigationController, animated: true)
    }

    func didStartOnboardingInterlude(_ interlude: OnboardingIntroStep.Interlude) {
        linearOnboardingContext?.activeInterlude = interlude
        UIView.animate(withDuration: 0.2) {
            self.linearOnboardingContext?.onboardingViewController?.view.alpha = 0
        } completion: { _ in
            self.linearOnboardingContext?.onboardingViewController?.dismiss(animated: false)
        }
    }

    func finishOnboardingInterlude(completion: @escaping () -> Void) {
        linearOnboardingContext?.activeInterlude = nil
        guard let viewModel = linearOnboardingContext?.onboardingViewModel else { return }
        viewModel.resumeOnboardingFromInterlude()
        let controller = OnboardingIntroFactory.makeController(
            viewModel: viewModel,
            delegate: self
        )
        linearOnboardingContext?.onboardingViewController = controller
        linearOnboardingContext?.onboardingViewModel = viewModel
        controller.modalPresentationStyle = .overFullScreen
        controller.modalTransitionStyle = .crossDissolve
        present(controller, animated: true, completion: completion)
    }

    func onboardingCompleted(controller: UIViewController) {
        markOnboardingSeen()
        daxDialogsManager.checkTimeLimit()

        appSettings.applyAdBlockingRolloutDuckPlayerDefaultsIfNeeded(rolloutActive: shouldApplyAdBlockingRolloutDuckPlayerDefault)

        // Now that linear onboarding has finished, make sure the unified toggle input is set up.
        setUpUnifiedToggleInputIfNeeded()
        if duckAIFireOnboardingFlow.state == .awaitingFirstResponse {
            onboardingCompletedWithDuckAITransition(controller: controller)
            return
        }

        if onboardingManager.currentOnboardingFlow == .duckAI && !aiChatSettings.isAIChatSearchInputUserSettingsEnabled {
            aiChatSettings.enableAIChatSearchInputUserSettings(enable: true)
        }

        // Hide redesigned resting content before the modal fades out; input still activates after dismissal.
        (newTabPageViewController as? RedesignedNewTabPageViewController)?.prepareForLinearOnboardingDismissal()
        controller.modalTransitionStyle = .crossDissolve
        controller.dismiss(animated: true) { [weak self] in
            self?.completeNewTabPageOnboarding()
        }
    }

    func completeNewTabPageOnboarding() {
        guard let page = newTabPageViewController else { return }
        // Backgrounding during onboarding can drop the original visit request.
        scheduleNewTabPageForegroundVisit(for: page)
        page.onboardingCompleted()
    }

    func markOnboardingSeen() {
        linearOnboardingContext = nil
        isStartupOnboardingPending = false
        tutorialSettings.hasSeenOnboarding = true
        clearDuckAIOnboardingResumeStepIfNeeded()
        menuRebuildRequests.send()
    }

    func needsToShowOnboardingIntro() -> Bool {
        isStartupOnboardingPending || !tutorialSettings.hasSeenOnboarding
    }

    var hasCompletedBrowserOnboarding: Bool {
        !isStartupOnboardingPending && daxDialogsManager.hasSeenOnboarding
    }

}

extension MainViewController: OnboardingNavigationDelegate {
    func navigateFromOnboarding(to url: URL) {
        // If the chat-path visit-site dialog had hidden the bars, animate them back in before
        // navigating. loadUrl → prepareTabForRequest immediately sets navigationBarContainer.alpha = 1,
        // which would cancel any in-progress UIView animation; delaying the load by one animation
        // duration lets the bars slide in visibly before the navigation begins.
        if daxDialogsManager.chatPathPhase == .visitSite {
            setBarsHidden(false, animated: true, customAnimationDuration: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + ChromeAnimationConstants.duration) { [weak self] in
                self?.loadUrl(url, fromExternalLink: true)
            }
        } else {
            loadUrl(url, fromExternalLink: true)
        }
    }

    func searchFromOnboarding(for query: String) {
        // Suppress the Search onboarding dialog when the user came from the duck.ai query selection step.
        daxDialogsManager.setTryAnonymousSearchMessageSeen()
        self.loadQuery(query)
    }
}

extension MainViewController: UIDropInteractionDelegate {
    
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        return session.canLoadObjects(ofClass: URL.self) || session.canLoadObjects(ofClass: String.self)
    }
    
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        return UIDropProposal(operation: .copy)
    }

    // won't drop on to a web view - only works by dropping on to the tabs bar or home screen
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        
        if session.canLoadObjects(ofClass: URL.self) {
            _ = session.loadObjects(ofClass: URL.self) { urls in
                // Filter out dropped content with a script scheme, such as javascript:, before loading it
                urls.filter(DroppedContentPolicy.allows).forEach { self.loadDroppedURLInNewTab($0) }
            }
            
        } else if session.canLoadObjects(ofClass: String.self) {
            _ = session.loadObjects(ofClass: String.self) { strings in
                guard let text = strings.first, DroppedContentPolicy.allows(text) else { return }
                self.loadQuery(text, via: .drop)
            }
            
        }
        
    }
}

// MARK: - VoiceSearchViewControllerDelegate

extension MainViewController: VoiceSearchViewControllerDelegate {

    func voiceSearchViewController(_ controller: VoiceSearchViewController, didFinishQuery query: String?, target: VoiceSearchTarget) {
        controller.dismiss(animated: true) { [weak self] in
            guard let self = self, let query = query else { return }
            self.handleVoiceSearchCompletion(with: query, for: target)
        }
    }

    private func handleVoiceSearchCompletion(with query: String, for target: VoiceSearchTarget) {
        switch target {
        case .SERP:
            PixelKit.fire(Pixel.Event.voiceSearchSERPDone)
            if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
                ntpAfterIdleInstrumentation.barUsedFromNTP(afterIdle: tab.openedAfterIdle)
            }
            postIdleSessionInstrumentation.sessionEnded(reason: .searchSubmitted)
            loadQuery(query)

        case .AIChat:
            PixelKit.fire(Pixel.Event.voiceSearchAIChatDone)
            if let coordinator = unifiedToggleInputCoordinator, coordinator.isAITabState, coordinator.hasBoundUserScript {
                if let tab = tabManager.currentTabsModel.currentTab, tab.link == nil {
                    ntpAfterIdleInstrumentation.barUsedFromNTP(afterIdle: tab.openedAfterIdle)
                }
                let source = tabManager.currentTabsModel.currentTab?.duckAIEntrySource
                postIdleSessionInstrumentation.sessionEnded(reason: .aiPromptSubmitted, promptOrigin: source)
                coordinator.submitVoicePrompt(query)
            } else {
                performCancel()
                let source = voiceSearchEntrySource ?? (isPad ? .ipadTogglePrompt : .addressBarPrompt)
                openAIChat(source: source, query, autoSend: true, tabAttachmentRequest: nil, voice: true)
            }
        }
    }
}

// MARK: - History UIMenu Methods

extension MainViewController {

    private func refreshBackForwardMenuItems() {
        guard let currentTab = currentTab else {
            return
        }
        
        let backMenu = historyMenu(with: currentTab.webView.backForwardList.backList.reversed())
        viewCoordinator.omniBar.barView.backButton.menu = backMenu
        viewCoordinator.toolbarBackButton.menu = backMenu

        let forwardMenu = historyMenu(with: currentTab.webView.backForwardList.forwardList)
        viewCoordinator.omniBar.barView.forwardButton.menu = forwardMenu
        viewCoordinator.toolbarForwardButton.menu = forwardMenu
    }

    private func historyMenu(with backForwardList: [WKBackForwardListItem]) -> UIMenu {
        let historyItemList = backForwardList.map { BackForwardMenuHistoryItem(backForwardItem: $0) }
        let actions = historyMenuButton(with: historyItemList)
        return UIMenu(title: "", children: actions)
    }
    
    private func historyMenuButton(with menuHistoryItemList: [BackForwardMenuHistoryItem]) -> [UIAction] {
        let menuItems: [UIAction] = menuHistoryItemList.compactMap { historyItem in
            
            return UIAction(title: historyItem.title,
                            subtitle: historyItem.sanitizedURLForDisplay,
                            discoverabilityTitle: historyItem.sanitizedURLForDisplay) { [weak self] _ in
                self?.loadBackForwardItem(historyItem.backForwardItem)
            }
        }
        
        return menuItems
    }
}

// MARK: - AutofillLoginSettingsListViewControllerDelegate
extension MainViewController: AutofillLoginListViewControllerDelegate {
    func autofillLoginListViewControllerDidSelectAccount(_ controller: AutofillLoginListViewController) {
        recordNewTabPageSessionAction(.selectPassword)
    }

    func autofillLoginListViewControllerDidFinish(_ controller: AutofillLoginListViewController) {
        controller.dismiss(animated: true)
    }
}

// MARK: - OmniBarFocuser

extension MainViewController: OmniBarFocuser {
    func beginSearch() {
        omniBar.beginEditing(animated: true)
    }
}

// MARK: - AIChatContentHandlingDelegate
extension MainViewController: AIChatContentHandlingDelegate {

    func aiChatContentHandler(_ handler: AIChatContentHandling, didUpdateChatStatus status: AIChatStatusValue) {
        reportDuckAIChatStatusOutsideUnifiedInput(status, for: handler)
    }

    func aiChatContentHandlerDidReceiveOpenSettingsRequest(_ handler:
                                                           AIChatContentHandling) {
        if let controller = tabSwitcherController {
            controller.dismiss(animated: true) {
                self.segueToSettingsAIChat()
            }
        } else {
            segueToSettingsAIChat()
        }
    }

    func aiChatContentHandlerDidReceiveOpenSyncSettingsRequest(_ handler: any AIChatContentHandling) {
        segueToSettingsSync(with: SyncSettingsViewController.SourceConstants.aiChat)
    }

    func aiChatContentHandlerDidReceiveCloseChatRequest(_ handler:
                                                        AIChatContentHandling) {
        closeCurrentTab()
    }

    func aiChatContentHandlerDidReceivePromptSubmission(_ handler: AIChatContentHandling) {
        let origin = currentTab?.aiChatContentHandler === handler ? currentTab?.tabModel.duckAIEntrySource : nil
        postIdleSessionInstrumentation.promptSubmittedWithoutNavigation(origin: origin)
        recordDuckAISessionPromptSubmitted(for: handler)
        reportDuckAIFrontendSubmissionAcknowledged()
    }

    func aiChatContentHandlerDidReceiveNewChatCreated(_ handler: AIChatContentHandling) {
        recordDuckAISessionNewChatCreated(for: handler)
        Logger.unifiedInputState.debug("FE newChatStarted received — deferring startNewChat")
        DispatchQueue.main.async { [weak self] in
            self?.unifiedToggleInputCoordinator?.startNewChat()
            self?.unifiedToggleInputCoordinator?.showExpanded(inputMode: .aiChat)
        }
    }

    func aiChatContentHandler(_ handler: AIChatContentHandling, didRequestToOpen url: URL) {
        loadUrlInNewTab(url, inheritedAttribution: nil) { [weak self] newTab in
            self?.setUpUserOpenedTab(newTab, openedFrom: nil)
        }
    }

    private func closeCurrentTab() {
        guard let tab = currentTab?.tabModel else { return }
        closeTabOnUserRequest(tab)
    }

}

/// This extension allows delegating from the RMF action button when the action type is 'navigation'.  It shadows existing functions.
extension MainViewController: MessageNavigationDelegate {

    func segueToSettingsAIChat(openedFromSERPSettingsButton: Bool, presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            segueToSettingsAIChat(openedFromSERPSettingsButton: openedFromSERPSettingsButton)
        case .withinCurrentContext:
            assertionFailure("Not implemented yet.")
        }
    }
    
    func segueToSettings(presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            segueToSettings()
        case .withinCurrentContext:
            assertionFailure("Not implemented yet.")
        }
    }

    func segueToSettingsAppearance(presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            segueToAppearanceSettings()
        case .withinCurrentContext:
            assertionFailure("Not implemented yet.")
        }
    }

    func segueToSettingsGeneral(presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            segueToGeneralSettings()
        case .withinCurrentContext:
            assertionFailure("Not implemented yet.")
        }
    }

    func segueToFeedback(presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            segueToFeedback()
        case .withinCurrentContext:
            assertionFailure("Not implemented yet.")
        }
    }
    
    func segueToSettingsSync(with source: String?, pairingInfo: PairingInfo?, presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            segueToSettingsSync(with: source, pairingInfo: pairingInfo)
        case .withinCurrentContext:
            assertionFailure("Not implemented yet.")
        }
    }
    
    func segueToImportPasswords(presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            assertionFailure("Not implemented yet.")
        case .withinCurrentContext:
            let destinationViewController: UIViewController
            switch DataImportEntryPointHandler().destination(for: .whatsNew) {
            case .legacy(let importScreen):
                destinationViewController = makeDataImportViewController(source: importScreen)
            case .hub:
                destinationViewController = DataImportHubViewController(syncService: syncService,
                                                                         keyValueStore: keyValueStore,
                                                                         bookmarksDatabase: bookmarksDatabase,
                                                                         favoritesDisplayMode: appSettings.favoritesDisplayMode,
                                                                         entryPoint: .whatsNew)
                PixelKit.fire(Pixel.Event.importHubEntryTapped, options: .parameters(DataImportViewModel.ImportScreen.whatsNew.importHubEntryPointParameters))
            }
            guard let viewController = topMostPresentedViewController() else {
                assertionFailure("No ViewController presented.")
                return
            }
            viewController.show(destinationViewController, sender: nil)
        }
    }

    func segueToPIR(presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            segueToPIRWithSubscriptionCheck()
        case .withinCurrentContext:
            assertionFailure("Not implemented yet.")
        }
    }

    func segueToSubscriptionSettings(presentationStyle: PresentationContext.Style) {
        switch presentationStyle {
        case .dismissModalsAndPresentFromRoot:
            if subscriptionManager.isUserAuthenticated {
                launchSettings(deepLinkTarget: .subscriptionSettings)
            } else {
                launchSettings()
            }
        case .withinCurrentContext:
            assertionFailure("Not implemented yet.")
        }
    }

}

// MARK: AutoClear Action Delegate
extension MainViewController: SettingsAutoClearActionDelegate {
    func performDataClearing(for request: FireRequest) {
        forgetAllWithAnimation(request: request)
    }
}

// MARK: Customization support
extension MainViewController: MobileCustomization.Delegate {

    func canEditBookmark() -> Bool {
        guard let url = currentTab?.url else { return false }
        return menuBookmarksViewModel.bookmark(for: url) != nil
    }
    
    func canEditFavorite() -> Bool {
        guard let url = currentTab?.url, let bookmark = menuBookmarksViewModel.bookmark(for: url) else { return false }
        return bookmark.isFavorite(on: .mobile)
    }

}

extension MainViewController {

    private var hasWebPageContext: Bool {
        currentTab?.link != nil
    }

    private var shouldApplyToolbarCustomization: Bool {
        !isNewTabPageVisible || featureFlagger.isFeatureOn(.customizeNTPIcons)
    }

    private func subscribeToCustomizationSettingsEvents() {
        NotificationCenter.default.publisher(for: AppUserDefaults.Notifications.customizationSettingsChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyCustomizationState()
            }
            .store(in: &settingsCancellables)

        mobileCustomization.connectionStatusPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyCustomizationState()
            }
            .store(in: &settingsCancellables)

        NotificationCenter.default.publisher(for: NSManagedObjectContext.didSaveObjectsNotification)
            .filter { [weak self] notification in
                guard let self, let context = notification.object as? NSManagedObjectContext else { return false }
                return context.persistentStoreCoordinator === bookmarksDatabase.coordinator
            }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    self?.applyCustomizationState()
                }
            }
            .store(in: &settingsCancellables)
    }

    private func subscribeToDaxEasterEggLogoChanges() {
        NotificationCenter.default.publisher(for: .logoDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshOmniBar()
            }
            .store(in: &settingsCancellables)
    }

    func applyCustomizationState() {
        applyCustomizationForToolbar(mobileCustomization.state)
        applyCustomizationForAddressBar(mobileCustomization.state)
    }

    func applyCustomizationForAddressBar(_ state: MobileCustomization.State) {
        omniBar.refreshCustomizableButton()
        let customizableButton = omniBar.barView.customizableButton
        if state.isEnabled {
            if !isNewTabPageVisible, state.currentAddressBarButton == .vpn, !didFireVPNAddressBarImpressionPixel {
                didFireVPNAddressBarImpressionPixel = true
                Task {
                    let isSubscriptionActive = (try? await subscriptionManager.getSubscription())?.isActive
                    PixelKit.fire(SubscriptionPixel.subscriptionVPNAddressBarImpression(isSubscriptionActive: isSubscriptionActive), frequency: .dailyAndCount)
                }
            }

            refreshCustomizableButtonMenuPreviewContainer()
            customizableButton?.menu = UIMenu(children: [
                UIAction(title: "Customize", image: DesignSystemImages.Glyphs.Size16.options) { [weak self] _ in
                    self?.segueToCustomizeAddressBarSettings()
                }
            ])
            customizableButton?.showsMenuAsPrimaryAction = false
        } else {
            customizableButton?.menu = nil
            (customizableButton as? BrowserChromeButton)?.menuPreviewContainer = nil
        }
    }

    private func refreshCustomizableButtonMenuPreviewContainer() {
        guard mobileCustomization.state.isEnabled,
              isFloatingUIEnabled,
              appSettings.currentAddressBarPosition == .top,
              let customizableButton = omniBar.barView.customizableButton as? BrowserChromeButton else {
            (omniBar.barView.customizableButton as? BrowserChromeButton)?.menuPreviewContainer = nil
            return
        }

        customizableButton.menuPreviewContainer = { [weak self] in
            self?.viewCoordinator.navigationBarContainer
        }
    }

    @objc private func performCustomizationActionForToolbar() {
        guard shouldApplyToolbarCustomization else {
            onFirePressed()
            return
        }

        guard mobileCustomization.state.isEnabled else {
            self.onFirePressed()
            return
        }

        toolbarRevealTipPresenter.dismissMenuButtonTip { [weak self] in
            self?.handleCustomizableToolbarButtonPressed()
        }
    }

    private func handleCustomizableToolbarButtonPressed() {
        let button = mobileCustomization.state.currentToolbarButton
        guard !button.requiresWebPage || hasWebPageContext else { return }

        // Burning reports itself from where the burn starts, so it is not one of these.
        if button != .fire {
            endNewTabPageSessionWithCustomButton()
        }

        switch button {
        case .home:
            self.closeCurrentTabAndOpenNewTabPage()

        case .newTab:
            self.recordUserOpenedTab()
            self.newTab()

        case .fire:
            self.onFirePressed()

        case .bookmarks:
            self.segueToBookmarks()

        case .passwords:
            self.launchAutofillLogins(with: currentTab?.url, currentTabUid: currentTab?.tabModel.uid, source: .customizedToolbarButton, selectedAccount: nil)

        case .vpn:
            self.noteNewTabPageSessionVPNStateBeforeLeaving()
            self.recordNewTabPageSessionDeparture()
            self.presentNetworkProtectionStatusSettingsModal(entryPoint: .toolbar)

        case .share:
            self.shareCurrentURLFromToolbar()

        case .downloads:
            self.segueToDownloads()

        case .addEditBookmark:
            addOrEditBookmarkForCurrentTab()
            applyCustomizationState()

        case .addEditFavorite:
            addOrEditFavoriteForCurrentTab()
            applyCustomizationState()

        case .zoom:
            showTextZoomEditorIfPossible()

        case .duckAIVoice:
            pixelFiring?.fire(Pixel.Event.voiceEntryPointTapped, options: .parameters([PixelParameters.source: VoiceEntryPointSource.toolbar.rawValue]))
            self.openAIChatInVoiceMode(source: .toolbarCustomButton, fromDeepLink: false)

        default:
            assertionFailure("Unexpected case \(button)")
        }
    }

    /// Applies customization if enabled, ensures default otherwise.
    private func applyCustomizationForToolbar(_ state: MobileCustomization.State) {
        let toolbarFireButton = viewCoordinator.toolbarFireButton
        customizeFireButton(toolbarFireButton, state: state)

        if let omniBarFireButton = viewCoordinator.omniBar.barView.fireButton as? BrowserChromeButton {
            customizeFireButton(omniBarFireButton, state: state)
        }

        if !isNewTabPageVisible, state.isEnabled, state.currentToolbarButton == .vpn, !didFireVPNToolbarImpressionPixel {
            didFireVPNToolbarImpressionPixel = true
            Task {
                let isSubscriptionActive = (try? await subscriptionManager.getSubscription())?.isActive
                PixelKit.fire(SubscriptionPixel.subscriptionVPNToolbarImpression(isSubscriptionActive: isSubscriptionActive), frequency: .dailyAndCount)
            }
        }
    }

    private func customizeFireButton(_ button: BrowserChromeButton, state: MobileCustomization.State) {
        if state.isEnabled && shouldApplyToolbarCustomization {
            button.setImage(mobileCustomization.largeIconForButton(state.currentToolbarButton))
            // The default Fire slot keeps its toolbar label rather than the Settings picker's wording.
            button.accessibilityLabel = state.currentToolbarButton == .fire ? UserText.actionForgetAll : mobileCustomization.accessibilityLabelForButton(state.currentToolbarButton)
            button.isEnabled = !state.currentToolbarButton.requiresWebPage || hasWebPageContext
            button.menu = UIMenu(children: [
                UIAction(title: "Customize", image: DesignSystemImages.Glyphs.Size16.options) { [weak self] _ in
                    self?.segueToCustomizeToolbarSettings()
                }
            ])
        } else {
            button.setImage(DesignSystemImages.Glyphs.Size24.fireSolid)
            button.accessibilityLabel = UserText.actionForgetAll
            button.isEnabled = true
            button.menu = nil
        }
    }

    private func handleCustomizableAddressBarButtonPressed() {
        let button = mobileCustomization.state.currentAddressBarButton
        guard !button.requiresWebPage || hasWebPageContext else { return }

        // Burning reports itself from where the burn starts, so it is not one of these.
        if button != .fire {
            endNewTabPageSessionWithCustomButton()
        }

        switch button {
        case .share:
            shareCurrentURLFromAddressBar()

        case .addEditBookmark:
            addOrEditBookmarkForCurrentTab()
            applyCustomizationState()

        case .addEditFavorite:
            addOrEditFavoriteForCurrentTab()
            applyCustomizationState()

        case .fire:
            onFirePressed()

        case .vpn:
            // No VPN state is noted here, unlike the toolbar: the button above already ended the
            // visit, so a toggle made on the VPN screen has nothing left to attach to.
            presentNetworkProtectionStatusSettingsModal(entryPoint: .addressBar)

        case .zoom:
            showTextZoomEditorIfPossible()

        case .home:
            closeCurrentTabAndOpenNewTabPage()

        case .newTab:
            recordUserOpenedTab()
            newTab()

        case .bookmarks:
            segueToBookmarks()

        case .passwords:
            launchAutofillLogins(with: currentTab?.url,
                                 currentTabUid: currentTab?.tabModel.uid,
                                 source: .customizedAddressBarButton,
                                 selectedAccount: nil)

        case .downloads:
            segueToDownloads()

        case .duckAIVoice:
            pixelFiring?.fire(Pixel.Event.voiceEntryPointTapped, options: .parameters([PixelParameters.source: VoiceEntryPointSource.addressBar.rawValue]))
            openAIChatInVoiceMode(source: .addressBarCustomButton, fromDeepLink: false)

        default:
            assertionFailure("Unexpected case: \(button)")
            return
        }

    }

    private func addOrEditBookmarkForCurrentTab() {
        guard let webView = currentTab?.webView,
              let url = webView.url else {
            assertionFailure("Expecting current tab with web view")
            return
        }
        if let bookmark = menuBookmarksViewModel.bookmark(for: url) {
            segueToEditBookmark(bookmark)
        } else {
            currentTab?.saveAsBookmark(favorite: false, viewModel: menuBookmarksViewModel)
        }
    }

    private func addOrEditFavoriteForCurrentTab() {
        guard let webView = currentTab?.webView,
              let url = webView.url else {
            assertionFailure("Expecting current tab with web view")
            return
        }

        let bookmark = menuBookmarksViewModel.bookmark(for: url)
        if bookmark?.isFavorite(on: .mobile) == true {
            segueToEditBookmark(bookmark!)
        } else {
            currentTab?.saveAsBookmark(favorite: true, viewModel: menuBookmarksViewModel)
        }
    }

    private func showTextZoomEditorIfPossible() {
        guard let currentTab, let webView = currentTab.webView else {
            assertionFailure("Expecting current tab with web view")
            return
        }
        Task { @MainActor in
            let textZoomCoordinator = textZoomCoordinatorProvider.coordinator(for: currentTab.tabModel.textZoomContext)
            await textZoomCoordinator.showTextZoomEditor(inController: self, forWebView: webView)
        }
    }

}

// MARK: - Duck.ai Wide Event

extension MainViewController {

    fileprivate var currentDuckAIWideEventFlowScope: DuckAIWideEventFlowScope? {
        currentTab.map { .tab($0.tabModel.uid) }
    }

    var currentDuckAIUserTier: AIChatUserTier {
        unifiedToggleInputCoordinator?.subscriptionState.userTier ?? omniBar.iPadDuckAIControlValues.userTier
    }

    /// Native submits outside Unified Input (iPad address bar, Ask Duck.ai row) start their flow on the receiving tab.
    fileprivate func startNativeDuckAIPromptFlow(_ start: DuckAIPromptFlowStart?, in tab: Tab, source: AIChatEntryPointSource) {
        guard let start else { return }
        duckAIWideEventInstrumentation.submissionStarted(scope: .tab(tab.uid),
                                                         modelId: start.modelId,
                                                         userTier: start.userTier,
                                                         reasoningEffort: start.reasoningEffort,
                                                         entryPoint: .omnibar,
                                                         origin: source,
                                                         inputMode: .keyboard,
                                                         fireMode: tab.fireTab,
                                                         isFirstPrompt: true,
                                                         frontendDeliveryPath: .urlAutoSubmit,
                                                         hasPageContext: false,
                                                         toolsSelected: start.toolsSelected,
                                                         attachmentsSelected: start.attachmentsSelected)
    }

    /// Unified Input feeds chat status to its own flows; everywhere else the tab's page does.
    fileprivate func reportDuckAIChatStatusOutsideUnifiedInput(_ status: AIChatStatusValue, for handler: AIChatContentHandling) {
        guard !unifiedToggleInputFeature.isFullTabChatInputAvailable,
              let tab = tabManager.currentTabsModel.tabs.first(where: { tabManager.controller(for: $0)?.aiChatContentHandler === handler }) else { return }
        duckAIWideEventInstrumentation.chatStatusChanged(status, scope: .tab(tab.uid))
    }

    fileprivate func reportDuckAITabClosedIfNeeded(_ tab: Tab) {
        DefaultDuckAISelectionJourneyInstrumentation.completeFlow(
            localScopeID: tab.uid,
            reason: .tabClosed,
            wideEvent: AppDependencyProvider.shared.wideEvent
        )
        let controller = tabManager.controller(for: tab)
        guard let closingURL = controller?.webView.url, closingURL.isDuckAIURL else { return }
        duckAIWideEventInstrumentation.tabClosedDuringGeneration(tabID: tab.uid)
    }

    fileprivate func reportDuckAIFireButtonClearedTabsIfNeeded(_ fireRequest: FireRequest) {
        guard fireRequest.trigger == .manualFire, fireRequest.options.contains(.tabs) else { return }

        for tab in tabsClearedByFireButton(fireRequest.scope) {
            DefaultDuckAISelectionJourneyInstrumentation.completeFlow(
                localScopeID: tab.uid,
                reason: .chatCleared,
                wideEvent: AppDependencyProvider.shared.wideEvent
            )
            duckAIWideEventInstrumentation.fireButtonClearedTabDuringGeneration(tabID: tab.uid)
        }
    }

    private func tabsClearedByFireButton(_ scope: FireRequest.Scope) -> [Tab] {
        switch scope {
        case .all:
            return tabManager.allTabsModel.tabs
        case .fireMode:
            return tabManager.tabsModel(for: .fire).tabs
        case .normalMode:
            return tabManager.tabsModel(for: .normal).tabs
        case .tab(let viewModel):
            return [viewModel.tab]
        }
    }

    fileprivate func reportDuckAIFrontendSubmissionAcknowledged() {
        guard let scope = currentDuckAIWideEventFlowScope else { return }
        duckAIWideEventInstrumentation.frontendSubmissionAcknowledged(scope: scope)
    }
}

/// What `loadUrlInNewTab` was asked to show, kept together while it waits for a data clear or a transition.
private struct NewTabURLRequest {
    let url: URL
    let reuseExisting: MainViewController.ExistingTabReusePolicy?
    let inheritedAttribution: AdClickAttributionLogic.State?
    let fromExternalLink: Bool
    let voiceMode: Bool
    let completion: ((Tab) -> Void)?
}
