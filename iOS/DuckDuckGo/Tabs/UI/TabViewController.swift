//
//  TabViewController.swift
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

import OfflineGames
import WebKit
import Core
import Combine
import ConcurrencyExtensions
import CombineExtensions
import StoreKit
import LocalAuthentication
import BrowserServicesKit
import DDGNavigation
import SwiftUI
import Bookmarks
import Persistence
import Common
import FoundationExtensions
import DDGSync
import EventHub
import PrivacyDashboard
import UserScript
import ContentBlocking
import TrackerRadarKit
import Networking
import SecureStorage
import History
import ContentScopeScripts
import SpecialErrorPages
import VPN
import Onboarding
import os.log
import Subscription
import WKAbstractions
import SERPSettings
import AIChat
import PixelKit
import PrivacyConfig
import SitePermissions
import WebExtensions
import DesignResourcesKitIcons
import FeatureFlags_iOS
import WebPageTranslation

enum WebViewPreviewSnapshotGeometry {

    static func visibleRect(webViewBounds: CGRect) -> CGRect? {
        guard webViewBounds.width > 0, webViewBounds.height > 0 else { return nil }
        return webViewBounds
    }

    /// The web content rect with the top and bottom content insets removed, matching the framing the
    /// synchronous `drawHierarchy` capture produced. Nil when the insets leave no visible height.
    static func visibleRect(webViewBounds: CGRect, contentInset: UIEdgeInsets) -> CGRect? {
        let remainingHeight = webViewBounds.height - contentInset.top - contentInset.bottom
        guard webViewBounds.width > 0, remainingHeight > 0 else { return nil }

        return webViewBounds.inset(by: UIEdgeInsets(top: contentInset.top,
                                                    left: 0,
                                                    bottom: contentInset.bottom,
                                                    right: 0))
    }

    static func visibleRect(webViewBounds: CGRect, contentInset: UIEdgeInsets, capturesFullBounds: Bool) -> CGRect? {
        let cropInset = UIEdgeInsets(top: contentInset.top,
                                     left: 0,
                                     bottom: capturesFullBounds ? 0 : contentInset.bottom,
                                     right: 0)
        return visibleRect(webViewBounds: webViewBounds, contentInset: cropInset)
    }

    static func snapshotWidth(for rect: CGRect, windowSize: CGSize) -> CGFloat {
        min(rect.width, TabSwitcherGridLayoutGeometry.maximumPreviewWidth(for: windowSize))
    }
}

enum WebViewPreviewSnapshotPolicy {

    static let timeout: TimeInterval = 1

    static func shouldCapture(isLoading: Bool) -> Bool {
        !isLoading
    }
}

/// Tracks whether the page currently being committed is the one an HTTPS upgrade produced, so that
/// `upgradedHttps` on a breakage report describes that page and nothing that follows it.
///
/// Deliberately separate from `TabViewController.lastUpgradedURL`, which outlives a single navigation
/// on purpose: it stops us re-upgrading a URL the server bounced straight back to HTTP. Reusing that
/// value for reporting made one upgrade flag every later page on the same registrable domain.
struct HTTPSUpgradeNavigationTracker {

    private var upgradedURL: URL?

    /// Records the upgraded URL that is about to be requested.
    ///
    /// Must be the URL actually handed to the web view, not the raw output of the upgrader: link
    /// protection can strip tracking parameters or swap an AMP link for its canonical in between.
    mutating func didUpgrade(to url: URL) {
        upgradedURL = url
    }

    /// Forgets the upgrade as soon as the main frame heads anywhere other than the upgraded URL.
    mutating func willNavigate(mainFrameTo url: URL?) {
        if upgradedURL != url {
            upgradedURL = nil
        }
    }

    mutating func reset() {
        upgradedURL = nil
    }

    /// Whether `committedURL` is the page the upgrade produced.
    func isHTTPSForced(committedURL: URL?) -> Bool {
        guard let upgradedURL, let committedURL else { return false }
        return upgradedURL == committedURL
    }
}

class TabViewController: UIViewController {

    enum Constants {
        static let frameLoadInterruptedErrorCode = 102
        static let trackerNetworksAnimationDelay: TimeInterval = 0.7
        static let secGPCHeader = "Sec-GPC"
        static let navigationExpectationInterval = 3.0
        static let floatingRefreshControlClearance: CGFloat = 12

        /// Layout of the native error page.
        enum ErrorPage {
            static let tabTerminationImageSize = CGSize(width: 128, height: 96)

            /// Every error page except the one that offers the Reload Page reload.
            enum Standard {
                static let headerFont = UIFont.systemFont(ofSize: 20, weight: .semibold)
                static let messageFont = UIFont.systemFont(ofSize: 16)
                static let spacingAfterHeader: CGFloat = 11
                static let labelsMaxWidth: CGFloat = 400
                static let spacingAfterMessage: CGFloat = 21
                static let spacingAfterImage: CGFloat = 24
                static let spacingAfterLabels: CGFloat = 8
            }

            /// "This page keeps crashing.", which offers the Reload Page reload. Fonts follow Dynamic Type, and
            /// `errorPageText` scales the line heights with them.
            enum KeepsCrashing {
                static var headerFont: UIFont { .daxTitle2() }
                static var messageFont: UIFont { .daxCallout() }
                static var feedbackButtonFont: UIFont { .daxHeadline() }
                static let headerLineHeight: CGFloat = 28
                static let headerKern: CGFloat = 0.35
                static let messageLineHeight: CGFloat = 21
                static let spacingAfterHeader: CGFloat = 24
                static let labelsMaxWidth: CGFloat = 350
                static let spacingAfterMessage: CGFloat = 17
                static let spacingAfterImage: CGFloat = 23
                static let spacingAfterLabels: CGFloat = 32
                static let spacingAfterReloadButton: CGFloat = 24
                static let reloadButtonImagePadding: CGFloat = 8
            }
        }
    }

    /// Set by `loadVoiceMode()` so that `refreshUnifiedToggleInput` can suppress
    /// auto-expand even before the `?mode=voice` URL is committed to the web view.
    var isVoiceModeRequested = false

    var isDuckAIDeepLinkSurfaceRequested = false

    lazy var borderView = StyledTopBottomBorderView()

    var privacyDashboardAnchor: UIView!
    var error: UIView!
    /// Keep the error page clear of the floating chrome, set by `updateErrorPageInsets(for:)`.
    var errorTopConstraint: NSLayoutConstraint!
    var errorBottomConstraint: NSLayoutConstraint!
    
    var errorInfoImage: UIImageView!
    var errorInfoImageWidthConstraint: NSLayoutConstraint!
    var errorInfoImageHeightConstraint: NSLayoutConstraint!
    var errorHeader: UILabel!
    var errorMessage: UILabel!
    var errorLabelsStack: UIStackView!
    var errorLabelsStackWidthConstraint: NSLayoutConstraint!
    var errorContentStack: UIStackView!
    var errorPageOffersReloadWithoutProtections = false
    
    var containerStackView: UIStackView!
    /// Driven by `applyContextualOnboardingTopInset(_:)` to clear the floating chrome.
    var containerStackViewTopConstraint: NSLayoutConstraint?
    /// Floating UI keeps the page out of the side safe area, except beside iPhone Duo's vertical bar, where the page
    /// runs under the bar as in Safari.
    var containerStackViewSideConstraints: (safeArea: [NSLayoutConstraint], edges: [NSLayoutConstraint])?
    var outerContainer: UIView!
    var webViewContainer: UIView!
    var webViewContainerBottomConstraint: NSLayoutConstraint?
    /// Holds the native Duck.ai chat input on iPad while this tab shows a full-tab chat.
    var fullTabChatInputContainer: FullTabChatInputContainerView?
    /// Holds the native Duck.ai chats sidebar on iPad while this tab shows a full-tab chat.
    var chatListSidebarContainer: IPadChatListSidebarContainerView?
    /// Set once this tab's `sidebar=open` load has opened the chats sidebar, so later page URL changes don't reopen it.
    var hasOpenedChatListSidebarFromURL = false
    /// Opened for the iPad chats list, so its empty chat keeps the input down on every visit, as `sidebar=open` does.
    var isOpenedForChatList = false
    private lazy var firstPaintCover = FirstPaintCover()
    var webViewTopAnchorConstraint: NSLayoutConstraint?
    var webViewBottomAnchorConstraint: NSLayoutConstraint?
    private var webViewLayoutConstraints: [NSLayoutConstraint] = []
    private var isWebViewLentForPreview = false
    private var fullscreenStateObserver: NSKeyValueObservation?
    private var webViewBackgroundsBeforeFullscreen: (webView: UIColor?, scrollView: UIColor?)?
    var daxContextualOnboardingController: UIViewController? {
        didSet {
            // Floating UI reserves the obscured top region while a dialog is up, so relayout on both.
            updateContextualOnboardingLayoutForFloatingUIIfNeeded()
            updateOuterContainerClippingForFloatingUI()
        }
    }
    var lastPresentedContextualOnboardingSpec: DaxDialogs.BrowsingSpec?
    
    /// Stores the visual state of the web view
    /// Used by DuckPlayer to save and restore view appearance when switching between normal browsing and fullscreen (portrail/landscape) video modes.
    private struct ViewSettings {

        let viewBackground: UIColor?
        let webViewBackground: UIColor?
        let webViewOpaque: Bool
        let scrollViewBackground: UIColor?
        
        /// Default view settings        
        static var `default`: ViewSettings {
            ViewSettings(
                viewBackground: .systemBackground,
                webViewBackground: nil,
                webViewOpaque: true,
                scrollViewBackground: .systemBackground
            )
        }
    }
    private var savedViewSettings: ViewSettings?
    private var cachedMapper: TrackerProtectionEventMapper?
    private var cachedMapperVendor: String?
    private var cachedMapperAttributionTrackerData: TrackerData?

    var showBarsTapGestureRecogniser: UITapGestureRecognizer!

    private let instrumentation = TabInstrumentation()
    let tabInteractionStateSource: TabInteractionStateSource?

    var isLinkPreview = false
    var isLinkAttachmentPreview = false
    var isBackgroundLinkAttachment = false
    private var isLinkAttachmentPageRetired = false
    var imageLongPressMenu: ImageLongPressMenu?
    var longPressLinkPreview: LongPressLinkPreview?
    var linkPreviewNavigationCancellable: AnyCancellable?
    private var failedLinkPreviewNavigationID: UUID?

    var hasLinkAttachmentError: Bool {
        failedLinkPreviewNavigationID == pageContextNavigationID || specialErrorPageNavigationHandler.isSpecialErrorPageVisible
    }

    // A workaround for an issue when in some cases webview reports `isLoading == true` when it was stoppped.
    var isLoading: Bool {
        webView.isLoading && !wasLoadingStoppedExternally
    }

    var preventUniversalLinksOnce = false
    private var shouldUseSafariOnlyUserAgentForNextMainFrameNavigation = false
    private enum ActionableErrorPage {
        case safariRedirectLoop(URL)
        /// Kill that showed error page, sent with result pixel of the Reload Page reload.
        /// `recovery`: `immediate`(foreground)/`deferred`(background). `termination`: `1`/`2`/`3-plus` kills in time window.
        case tabTermination(recovery: TerminationReloadMonitor.Recovery, termination: TerminationReloadMonitor.Termination)
        case offlineGame
    }
    private var actionableErrorPage: ActionableErrorPage? {
        didSet { errorReportBrokenSiteButton.setNeedsUpdateConfiguration() }
    }
    var isOfferingOfflineGame: Bool {
        guard case .offlineGame = actionableErrorPage else { return false }
        return true
    }
    private var isAfterTabTermination: Bool {
        guard case .tabTermination = actionableErrorPage else { return false }
        return true
    }
    private var defaultErrorHeaderText = ""
    lazy var errorActionButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isHidden = true
        button.addTarget(self, action: #selector(onErrorPagePrimaryAction), for: .touchUpInside)
        return button
    }()
    lazy var errorReportBrokenSiteButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isHidden = true
        button.addTarget(self, action: #selector(onReportBrokenSiteFromErrorPage), for: .touchUpInside)
        return button
    }()
    lazy var errorReloadWithoutProtectionsButton: UIButton = {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isHidden = true
        button.addTarget(self, action: #selector(onReloadWithoutProtectionsFromErrorPage), for: .touchUpInside)
        return button
    }()
    var jsAlertContainerView: UIView!

    var openedByPage = false
    weak var openingTab: TabViewController? {
        didSet {
            delegate?.tabLoadingStateDidChange(tab: self)
        }
    }

    /// URL of a tab this tab opened that was just closed via the back button. When set, the forward
    /// button re-opens it (only if the web view has no forward entry). Cleared once consumed or when
    /// this tab navigates elsewhere.
    var reopenableClosedTabURL: URL? {
        didSet {
            guard reopenableClosedTabURL != oldValue else { return }
            delegate?.tabLoadingStateDidChange(tab: self)
        }
    }
    
    weak var delegate: TabDelegate?
    private(set) var isBrowserUiLocked = false
    private(set) var showsHideToolbarMenuDot = false
    var aiChatContentHandlingDelegate: AIChatContentHandlingDelegate? {
        get {
            aiChatContentHandler.delegate
        }
        set {
            aiChatContentHandler.delegate = newValue
        }
    }
    weak var chromeDelegate: BrowserChromeDelegate?

    var findInPage: FindInPage? {
        get { return findInPageScript?.findInPage }
        set { findInPageScript?.findInPage = newValue }
    }

    private var delegateSessionFindInPage: (any FindInPageSearching)?
    var delegateSessionFindInPageQuery: String { tabModel.delegateSessionFindInPageQuery }

    var customFindInPage: (any FindInPageSearching)? {
        delegateSessionFindInPage ?? findInPage
    }

    func releaseCustomFindInPage() {
        delegateSessionFindInPage = nil
        findInPage = nil
    }

    func endCustomFindInPage() {
        customFindInPage?.done()
        releaseCustomFindInPage()
    }

    private func closeDelegateSessionFindInPage() {
        guard delegateSessionFindInPage != nil else { return }
        delegate?.closeFindInPage(tab: self)
        endCustomFindInPage()
    }
    
    var daxEasterEggHandler: DaxEasterEggHandling?
    var logoCache: DaxEasterEggLogoCaching = DaxEasterEggLogoCache()

    let favicons: FaviconManaging
    let progressWorker = WebProgressWorker()

    private(set) var webView: WKWebView!
    private let autofillPromptKeyboardHandler = AutofillPromptKeyboardHandler()
    private(set) lazy var pageSignalsMonitor = PageSignalsMonitor(tld: storageCache.tld,
                                                                  eventMapping: PageSignalsEventMapper(pixelFiring: pixelFiring))
    private var hasAppliedFloatingUIScrollViewInsets = false
    private var hasDeferredFloatingUIInsets = false
    private var appliedViewportInsetRange: (minimum: UIEdgeInsets, maximum: UIEdgeInsets)?
    private var isInteractiveObscuredInsetsChangeActive = false

    private enum InteractiveObscuredInsetsChangeSelector {
        static let begin = NSSelectorFromString("_beginInteractiveObscuredInsetsChange")
        static let end = NSSelectorFromString("_endInteractiveObscuredInsetsChange")
    }
    private var lastDuckAIInnerScrollInsets: UIEdgeInsets?
    private var scrollingBeforeFloatingAIChrome: Bool?
    private var backgroundBeforeFloatingAIChrome: (view: UIColor?, outer: UIColor?, container: UIColor?, isOpaque: Bool)?
    private var scrollViewAdjustmentBehaviorBeforeFloatingUI: WebViewScrollViewInsetUpdater.AdjustmentBehavior?
    /// Last chrome visibility fraction applied, so layout can be redone outside a visibility change.
    private var lastAppliedBarsVisibilityPercent: CGFloat = 1.0
    private var appliedVerticalBarInsets: (left: CGFloat, right: CGFloat) = (0, 0)
    private var contextualOnboardingTopInset: CGFloat = 0
    let unifiedToggleInputFeature: UnifiedToggleInputFeatureProviding
    let isFloatingUIFeatureEnabledForCurrentLaunch: Bool
    lazy var floatingUIManager = FloatingUIManager(
        isFloatingUIFeatureEnabled: isFloatingUIFeatureEnabledForCurrentLaunch,
        unifiedToggleInputFeature: unifiedToggleInputFeature
    )
    @objc dynamic private(set) var floatingPageBackgroundColor: UIColor?
    lazy var aiChatTextSelectionFeature: AIChatTextSelectionFeatureProviding =
        AIChatTextSelectionFeature(featureFlagger: featureFlagger,
                                   aiChatSettings: aiChatSettings,
                                   unifiedToggleInputFeature: unifiedToggleInputFeature)
    private lazy var aiChatContextualAttachMoreTabsFeature = AIChatContextualAttachMoreTabsFeature(
        featureFlagger: featureFlagger,
        aiChatSettings: aiChatSettings,
        devicePlatform: devicePlatform
    )
    public weak var privacyDashboard: PrivacyDashboardViewController?
    
    private var storageCache: StorageCache = AppDependencyProvider.shared.storageCache
    let appSettings: AppSettings

    let privacyConfigurationManager: PrivacyConfigurationManaging

    var featureFlagger: FeatureFlagger
    let findInPageImplementation: FindInPageImplementation
    let contentScopeExperimentsManager: ContentScopeExperimentsManaging
    private lazy var internalUserDecider = AppDependencyProvider.shared.internalUserDecider

    private lazy var autofillNeverPromptWebsitesManager = AppDependencyProvider.shared.autofillNeverPromptWebsitesManager
    private lazy var autofillWebsiteAccountMatcher = AutofillWebsiteAccountMatcher(autofillUrlMatcher: AutofillDomainNameUrlMatcher(),
                                                                                   tld: TabViewController.tld)
    private(set) lazy var extensionPromotionManager: AutofillExtensionPromotionManaging = AutofillExtensionPromotionManager(keyValueStore: keyValueStore)
    private(set) var tabModel: Tab
    private(set) var viewModel: TabViewModel
    private(set) var privacyInfo: PrivacyInfo?
    private var previousPrivacyInfosByURL: [URL: PrivacyInfo] = [:]
    
    private let requeryLogic = RequeryLogic()

    private static let tld = AppDependencyProvider.shared.storageCache.tld
    private let adClickAttributionDetection = ContentBlocking.shared.makeAdClickAttributionDetection(tld: tld)
    let adClickExternalOpenDetector: AdClickExternalOpenDetector
    let adClickAttributionLogic = ContentBlocking.shared.makeAdClickAttributionLogic(tld: tld)

    private var httpsForced: Bool = false
    private(set) lazy var safariRedirectHandler: SafariRedirectHandler = {
        let handler = SafariRedirectHandler(tld: AppDependencyProvider.shared.storageCache.tld)
        handler.delegate = self
        return handler
    }()
    private var lastUpgradedURL: URL?
    private var httpsUpgradeTracker = HTTPSUpgradeNavigationTracker()
    private var httpsUpgradeTask: Task<Void, Never>?
    private var lastError: Error?
    private var lastHttpStatusCode: Int?
    private var shouldReloadOnError = false
    private var failingUrls = Set<String>()
    private var urlProvidedBasicAuthCredential: (credential: URLCredential, url: URL)?
    private var emailProtectionSignOutCancellable: AnyCancellable?

    public var inferredOpenerContext: BrokenSiteReport.OpenerContext?
    private var refreshCountSinceLoad: Int = 0
    private var breakageReportingSubfeature: BreakageReportingSubfeature?
    private var siteLoadingPerformanceSubfeature: SiteLoadingPerformanceSubfeature?

    private var detectedLoginURL: URL?
    private var fireproofingWorker: FireproofingWorking?

    private var trackersInfoWorkItem: DispatchWorkItem?
    private var lastVisitedTrackerAnimationDomain: String?
    private var lastNotifiedTrackerAnimationDomain: String?
    var shouldSuppressTrackerAnimationOnFirstLoad: Bool = false
    
    private var tabURLInterceptor: TabURLInterceptor
    private var currentlyLoadedURL: URL?

    private var addressBarURLFilter: AddressBarURLFiltering

    private let netPConnectionObserver: ConnectionStatusObserver = AppDependencyProvider.shared.connectionObserver
    private var netPConnectionObserverCancellable: AnyCancellable?
    private var netPConnectionStatus: ConnectionStatus = .default
    private var netPConnected: Bool {
        switch netPConnectionStatus {
        case .connected:
            return true
        default:
            break
        }

        return false
    }

    let subscriptionDataReporter: SubscriptionDataReporting

    // Required to know when to disable autofill, see SaveLoginViewModel / SaveCreditCardViewModel for details
    // Stored in memory on TabViewController for privacy reasons
    private var domainSaveLoginPromptLastShownOn: String?
    private var domainSaveCreditCardPromptLastShownOn: String?
    // Required to allow grace period between authentication prompts when autofilling credit cards
    // where forms are split into multiple iframes, requiring multiple prompts
    private var domainFillCreditCardPromptLastShownOn: String?
    // Required to prevent fireproof prompt presenting before autofill save login prompt
    private var saveLoginPromptLastDismissed: Date?
    private var saveLoginPromptIsPresenting: Bool = false
    // Required to determine whether to show credit card prompt or keyboard accessory
    private var fillCreditCardsPromptIsPresenting: Bool = false
    private var shouldShowCreditCardPrompt: Bool = true
    private var shouldShowAutofillExtensionPrompt: Bool = false

    private var cachedRuntimeConfigurationForDomain: [String: String?] = [:]

    // If no trackers dax dialog was shown recently in this tab, ie without the user navigating somewhere else, e.g. backgrounding or tab switcher
    private var woShownRecently = false

    // Temporary to gather some data.  Fire a follow up if no trackers dax dialog was shown and then trackers appear.
    private var fireWoFollowUp = false

    // Indicates if there was an external call to stop loading current request. Resets on new load request, refresh and failures.
    private var wasLoadingStoppedExternally = false

    // In certain conditions we try to present a dax dialog when one is already showing, so check to ensure we don't
    var isShowingFullScreenDaxDialog = false
    
    var temporaryDownloadForPreviewedFile: Download?
    var mostRecentAutoPreviewDownloadID: UUID?
    private var pendingCalendarPreview: CalendarEventPreviewHelper?
    private var pendingContactPreview: ContactPreviewHelper?
    private var blobDownloadTargetFrame: WKFrameInfo?

    // Recent request's URL if its WKNavigationAction had shouldPerformDownload set to true
    private var recentNavigationActionShouldPerformDownloadURL: URL?

    let userAgentManager: UserAgentManaging = DefaultUserAgentManager.shared
    
    let bookmarksDatabase: CoreDataDatabase
    lazy var faviconUpdater = FireproofFaviconUpdater(bookmarksDatabase: bookmarksDatabase,
                                                      tab: tabModel,
                                                      favicons: favicons,
                                                      sharedSecureVault: sharedSecureVault)

    private let refreshControl = UIRefreshControl()

    private let certificateTrustEvaluator: CertificateTrustEvaluating
    var storedSpecialErrorPageUserScript: SpecialErrorPageUserScript?
    let syncService: DDGSyncing

    let userScriptsDependencies: DefaultScriptSourceProvider.Dependencies
    let contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>

    private let daxDialogsDebouncer = Debouncer(mode: .common)
    var pullToRefreshViewAdapter: PullToRefreshViewAdapter?

    lazy var autofillCreditCardAccessoryView: CreditCardInputAccessoryView? = {
        let initialFrame = CGRect(x: 0, y: 0, width: view.frame.width, height: 58)
        let creditCardInputAccessoryView = CreditCardInputAccessoryView(frame: initialFrame)
        creditCardInputAccessoryView.onCardManagementSelected = { [weak self] in
            guard let self = self else { return }
            self.dismissKeyboardIfPresent()
            self.delegate?.tabDidRequestSettingsToCreditCardManagement(self, source: .creditCardKeyboardShortcut)
        }
        return creditCardInputAccessoryView
    }()

    lazy var credentialsImportManager: AutofillCredentialsImportPresentationManager = {
        let manager = AutofillCredentialsImportPresentationManager(loginImportStateProvider: AutofillLoginImportState(keyValueStore: keyValueStore))
        return manager
    }()

    private let urlSubject = CurrentValueSubject<URL?, Never>(nil)
    var urlPublisher: AnyPublisher<URL?, Never> {
        urlSubject.eraseToAnyPublisher()
    }
    private let didFinishURLSubject = CurrentValueSubject<URL?, Never>(nil)
    var didFinishURLPublisher: AnyPublisher<URL?, Never> {
        didFinishURLSubject.eraseToAnyPublisher()
    }

    public var url: URL? {
        willSet {
            if newValue != url {
                closeDelegateSessionFindInPage()
                delegate?.closeFindInPage(tab: self)
            }
        }
        didSet {
            updateTabModel()
            delegate?.tabLoadingStateDidChange(tab: self)
            checkLoginDetectionAfterNavigation()
            updateTrackerAnimationDomainState(for: url)
            urlSubject.send(url)
        }
    }
    
    override var title: String? {
        didSet {
            updateTabModel()
            delegate?.tabLoadingStateDidChange(tab: self)
            if let url {
                let finalURL = duckPlayerNavigationHandler.getDuckURLFor(url)
                viewModel.captureTitleDidChange(title, for: finalURL)
            }
        }
    }

    public var isError: Bool {
        return !error.isHidden
    }
    
    public var errorText: String? {
        return errorMessage.text
    }
    
    public var link: Core.Link? {
        if isError {
            if let url = url ?? webView.url ?? URL(string: "") {
                return Link(title: errorText, url: url)
            }
        }
        
        guard let url = url else {
            return tabModel.link
        }
                        
        let finalURL = duckPlayerNavigationHandler.getDuckURLFor(url)
        let activeLink = Link(title: title, url: finalURL)
        guard let storedLink = tabModel.link else {
            return activeLink
        }
        
        return activeLink.merge(with: storedLink)
    }
    
    var duckAISwipeNewChat: DuckAISwipeNewChatHandler?

    /// Convenience property which passes back the value of `isAITab` from the underlying `TabModel`
    var isAITab: Bool {
        tabModel.isAITab
    }
    
    var tabType: TabType {
        tabModel.type
    }

    var isShowingDocument: Bool {
        // Local (file://) pages aren't attachable, so don't offer the document menu for a local PDF.
        guard let url, !url.isFileURL else { return false }
        return DocumentPageContextProvider.isSupportedDocument(mimeType: lastMainFramePageContextMIMEType(for: url), url: url)
    }

    /// The tab's chat identity: written on commit and on settled same-document URL rewrites.
    /// Seeded from the stored link so a recreated controller's reload isn't a chat change.
    private lazy var lastCommittedDuckAIChatID: String? = viewModel.currentAIChatId
    let duckAIPromptAttribution: DuckAIPromptAttribution

    var emailManager: EmailManager? {
        return (parent as? MainViewController)?.emailManager
    }

    lazy var vaultManager: SecureVaultManager = {
        let manager = SecureVaultManager(shouldAllowPartialFormSaves: featureFlagger.isFeatureOn(.autofillPartialFormSaves),
                                         tld: AppDependencyProvider.shared.storageCache.tld)
        manager.delegate = self
        return manager
    }()

    private lazy var credentialIdentityStoreManager: AutofillCredentialIdentityStoreManager = {
        return AutofillCredentialIdentityStoreManager(reporter: SecureVaultReporter(),
                                                      tld: AppDependencyProvider.shared.storageCache.tld)
    }()

    private static let debugEvents = EventMapping<AMPProtectionDebugEvents> { event, _, params, onComplete in
        let domainEvent: Pixel.Event
        switch event {
        case .ampBlockingRulesCompilationFailed:
            domainEvent = .ampBlockingRulesCompilationFailed
        }
        Task {
            do {
                try await PixelKit.fireAsync(domainEvent, options: .parameters(params ?? [:]))
                onComplete(nil)
            } catch let fireError {
                onComplete(fireError)
            }
        }
    }
    
    private lazy var linkProtection: LinkProtection = {
        LinkProtection(privacyManager: privacyConfigurationManager,
                       contentBlockingManager: ContentBlocking.shared.contentBlockingManager,
                       errorReporting: Self.debugEvents,
                       isFastTrackingParameterFilterEnabled: { true })
    }()
    
    private lazy var referrerTrimming: ReferrerTrimming = {
        ReferrerTrimming(privacyManager: privacyConfigurationManager,
                         contentBlockingManager: ContentBlocking.shared.contentBlockingManager,
                         tld: AppDependencyProvider.shared.storageCache.tld)
    }()
        
    private var canDisplayJavaScriptAlert: Bool {
        return presentedViewController == nil
            && delegate?.tabCheckIfItsBeingCurrentlyPresented(self) ?? false
            && !(jsAlertView?.isShown ?? false)
    }

    func present(_ alert: WebJSAlert) {
        setupJSAlertViewIfNeeded()
        jsAlertView.present(alert)
    }

    private func dismissJSAlertIfNeeded() {
        if jsAlertView?.isShown == true {
            jsAlertView?.dismiss(animated: false)
        }
    }

    var rulesCompilationMonitor = RulesCompilationMonitor.shared
    private var navigationSetupWaitID: UUID?
    
    private var lastRenderedURL: URL?

    static func loadFromStoryboard(model: Tab,
                                   privacyConfigurationManager: PrivacyConfigurationManaging,
                                   appSettings: AppSettings = AppDependencyProvider.shared.appSettings,
                                   bookmarksDatabase: CoreDataDatabase,
                                   historyManager: HistoryManaging,
                                   syncService: DDGSyncing,
                                   userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
                                   contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>,
                                   subscriptionDataReporter: SubscriptionDataReporting,
                                   contextualOnboardingPresenter: ContextualOnboardingPresenting,
                                   contextualOnboardingLogic: ContextualOnboardingLogic,
                                   onboardingPixelReporter: OnboardingCustomInteractionPixelReporting,
                                   featureFlagger: FeatureFlagger,
                                   isFloatingUIFeatureEnabledForCurrentLaunch: Bool? = nil,
                                   contentScopeExperimentManager: ContentScopeExperimentsManaging,
                                   textZoomCoordinator: TextZoomCoordinating,
                                   autoconsentManagement: AutoconsentManaging,
                                   websiteDataManager: WebsiteDataManaging,
                                   fireproofing: Fireproofing,
                                   favicons: FaviconManaging,
                                   tabInteractionStateSource: TabInteractionStateSource?,
                                   specialErrorPageNavigationHandler: SpecialErrorPageManaging,
                                   featureDiscovery: FeatureDiscovery,
                                   keyValueStore: ThrowingKeyValueStoring,
                                   daxDialogsManager: DaxDialogsManaging,
                                   aiChatSettings: AIChatSettingsProvider,
                                   productSurfaceTelemetry: ProductSurfaceTelemetry,
                                   sharedSecureVault: (any AutofillSecureVault)? = nil,
                                   privacyStats: PrivacyStatsProviding,
                                   voiceSearchHelper: VoiceSearchHelperProtocol,
                                   darkReaderFeatureSettings: DarkReaderFeatureSettings,
                                   autoplaySettings: AutoplaySettings,
                                   duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
                                   duckAiFireModeStorageHandler: DuckAiNativeStorageHandling? = nil,
                                   usageContextProvider: UsageContextProviding,
                                   adBlockingAvailability: AdBlockingAvailabilityProviding,
                                   eventHub: EventHubManaging,
                                   webExtensionManagerProvider: @escaping () -> WebExtensionManaging? = { nil },
                                   webExtensionInitialLoadWaiterProvider: @escaping @MainActor () -> WebExtensionInitialLoadWaiter? = { nil },
                                   pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
                                   sitePermissionsEnabled: Bool = AppDependencyProvider.shared.isSitePermissionsEnabled,
                                   findInPageImplementation: FindInPageImplementation = AppDependencyProvider.shared.findInPageImplementation,
                                   sitePermissionsDependenciesProvider: @escaping @MainActor () -> SitePermissionsDependencies? = { nil }) -> TabViewController {

        return TabViewController(tabModel: model,
                                 privacyConfigurationManager: privacyConfigurationManager,
                                 appSettings: appSettings,
                                 bookmarksDatabase: bookmarksDatabase,
                                 historyManager: historyManager,
                                 syncService: syncService,
                                 userScriptsDependencies: userScriptsDependencies,
                                 contentBlockingAssetsPublisher: contentBlockingAssetsPublisher,
                                 subscriptionDataReporter: subscriptionDataReporter,
                                 contextualOnboardingPresenter: contextualOnboardingPresenter,
                                 contextualOnboardingLogic: contextualOnboardingLogic,
                                 onboardingPixelReporter: onboardingPixelReporter,
                                 featureFlagger: featureFlagger,
                                 isFloatingUIFeatureEnabledForCurrentLaunch: isFloatingUIFeatureEnabledForCurrentLaunch,
                                 contentScopeExperimentManager: contentScopeExperimentManager,
                                 textZoomCoordinator: textZoomCoordinator,
                                 autoconsentManagement: autoconsentManagement,
                                 fireproofing: fireproofing,
                                 favicons: favicons,
                                 websiteDataManager: websiteDataManager,
                                 tabInteractionStateSource: tabInteractionStateSource,
                                 specialErrorPageNavigationHandler: specialErrorPageNavigationHandler,
                                 featureDiscovery: featureDiscovery,
                                 keyValueStore: keyValueStore,
                                 daxDialogsManager: daxDialogsManager,
                                 aiChatSettings: aiChatSettings,
                                 productSurfaceTelemetry: productSurfaceTelemetry,
                                 sharedSecureVault: sharedSecureVault,
                                 privacyStats: privacyStats,
                                 voiceSearchHelper: voiceSearchHelper,
                                 darkReaderFeatureSettings: darkReaderFeatureSettings,
                                 autoplaySettings: autoplaySettings,
                                 duckAiNativeStorageHandler: duckAiNativeStorageHandler,
                                 duckAiFireModeStorageHandler: duckAiFireModeStorageHandler,
                                 usageContextProvider: usageContextProvider,
                                 adBlockingAvailability: adBlockingAvailability,
                                 eventHub: eventHub,
                                 pixelFiring: pixelFiring,
                                 webExtensionManagerProvider: webExtensionManagerProvider,
                                 sitePermissionsEnabled: sitePermissionsEnabled,
                                 findInPageImplementation: findInPageImplementation,
                                 webExtensionInitialLoadWaiterProvider: webExtensionInitialLoadWaiterProvider,
                                 sitePermissionsDependenciesProvider: sitePermissionsDependenciesProvider)
    }

    private var userContentController: UserContentController {
        (webView.configuration.userContentController as? UserContentController)!
    }

    let historyManager: HistoryManaging
    let adBlockingAvailability: AdBlockingAvailabilityProviding
    let usageContextProvider: UsageContextProviding

    let eventHub: EventHubManaging
    let webExtensionManagerProvider: () -> WebExtensionManaging?
    private let webExtensionInitialLoadWaiterProvider: @MainActor () -> WebExtensionInitialLoadWaiter?
    private let webExtensionNavigationGate = WebExtensionNavigationGate()
    private var webExtensionNavigationTask: Task<Void, Never>?

    /// This tab's EventHub identity. Derived from the tab model's UUID string, so it is stable for the
    /// tab's lifetime and unique per tab — which is what EventHub's per-tab web-event dedup keys off.
    private let eventHubTabID: EventHubTabID

    /// Owns this tab's `webEvents` subfeature. Held here rather than on `UserScripts` because
    /// `UserScripts` is rebuilt on every content-blocking update and carries no tab identity of its own.
    /// The handler is stateless, so re-registering the same instance with each new content scope script
    /// is all that is needed.
    private let eventHubWebEventsHandler: WebEventsHandler

    private(set) lazy var adBlockingNavigationHandler: AdBlockingNavigationHandling = {
        return AdBlockingNavigationHandler(
            availability: adBlockingAvailability,
            onShouldShowAdBlockingAnimation: { [weak self] in
                guard let self else { return }
                self.delegate?.tabDidRequestPresentingYouTubeAdBlockAnimation(tab: self)
            },
            onShouldShowAdBlockUnavailableDialog: { [weak self] in
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard let self else { return }
                    // Re-check the URL after the delay so the dialog doesn't
                    // present if the user navigated away from a playable
                    // YouTube video during the 2-second wait.
                    guard self.webView.url?.isPlayableYoutubeVideoContent == true else { return }
                    self.delegate?.tabDidRequestYouTubeAdBlockUnavailableDialog(tab: self)
                }
            }
        )
    }()

    private lazy var duckPlayerNavigationHandler: DuckPlayerNavigationHandling = {
        let duckPlayer = DuckPlayer(settings: DuckPlayerSettingsDefault(),
                                    featureFlagger: featureFlagger,
                                    userScriptsDependencies: userScriptsDependencies,
                                    // Same app store as ContentBlockingService's instance; instances sync through the store notification.
                                    segmentSkipPreferences: SegmentSkipPreferences(store: keyValueStore),
                                    floatingUIManager: floatingUIManager)

        if duckPlayer.settings.nativeUI {
            let handler = NativeDuckPlayerNavigationHandler(duckPlayer: duckPlayer,
                                         appSettings: appSettings,
                                         tabNavigationHandler: self)

            // Set up constraint handling if using native UI
            if let presenter = duckPlayer.nativeUIPresenter as? DuckPlayerNativeUIPresenter {
                setupDuckPlayerConstraintHandling(publisher: presenter.constraintUpdates)
            }

            return handler
        } else {
            return WebDuckPlayerNavigationHandler(duckPlayer: duckPlayer,
                                         appSettings: appSettings,
                                         tabNavigationHandler: self)
        }
    }()

    let contextualOnboardingPresenter: ContextualOnboardingPresenting
    let contextualOnboardingLogic: ContextualOnboardingLogic
    let onboardingPixelReporter: OnboardingCustomInteractionPixelReporting
    let textZoomCoordinator: TextZoomCoordinating
    let autoconsentManagement: AutoconsentManaging
    let fireproofing: Fireproofing
    let websiteDataManager: WebsiteDataManaging
    let specialErrorPageNavigationHandler: SpecialErrorPageManaging
    let featureDiscovery: FeatureDiscovery
    let productSurfaceTelemetry: ProductSurfaceTelemetry
    let keyValueStore: ThrowingKeyValueStoring
    let daxDialogsManager: DaxDialogsManaging
    let aiChatSettings: AIChatSettingsProvider
    let devicePlatform: DevicePlatformProviding.Type
    let sharedSecureVault: (any AutofillSecureVault)?
    let privacyStats: PrivacyStatsProviding
    let pixelFiring: (any PixelKitFiring)?
    private let tabTerminationErrorPageInstrumentation: any TabTerminationErrorPageInstrumenting
    private(set) lazy var terminationReloadMonitor = TerminationReloadMonitor(
        pixelFiring: pixelFiring,
        isReducedReloadOn: { [featureFlagger] in featureFlagger.isFeatureOn(.tabTerminationReducedReload) },
        blankFrameOptimizations: { [featureFlagger] in BlankFrameOptimizationsCohort(featureFlagger: featureFlagger) }
    )
    /// Which frames get our user scripts after a web content process termination.
    private(set) lazy var userScriptScope = TabUserScriptScope(
        isSameSite: Self.isSameSite,
        onLimitsSubframesChange: { [weak self] in self?.reloadGeolocationDelegateMethods() },
        apply: { [weak self] scope in self?.userContentController.setUserScriptFrameScope(scope) }
    )
    private let freezeMonitor: WebContentFreezeMonitor
    private let previewSnapshotCapturer = WebViewPreviewSnapshotCapturer()

    private(set) var aiChatContentHandler: AIChatContentHandling
    private(set) var voiceSearchHelper: VoiceSearchHelperProtocol
    let darkReaderFeatureSettings: DarkReaderFeatureSettings
    let autoplaySettings: AutoplaySettings
    let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    let duckAiFireModeStorageHandler: DuckAiNativeStorageHandling?
    let isSitePermissionsEnabled: Bool
    var sitePermissionsDependenciesProvider: @MainActor () -> SitePermissionsDependencies?

    let sitePermissionsState = SitePermissionsState()
    var contentBlockingWaitPixelTimeout: TimeInterval = 10
    var contentBlockingWaitNotificationCenter: NotificationCenter = .default

    /// Main-frame response (URL + MIME) for the page-context gate; keyed by URL to avoid stale-MIME leaks.
    private var lastMainFramePageContextResponse: (url: URL, mimeType: String?)?

    var browserToolsService: AIChatBrowserToolsService?
    var downloadMetadataStore: DownloadMetadataStore?
    private var browserToolsSurfaceVisible = false
    private var browserToolsPermissionPresenter: AIChatToolPermissionPresenter?

    func browserToolsDidBecomeActive() {
        browserToolsSurfaceVisible = true
    }

    func browserToolsWillLeaveScreen() {
        browserToolsSurfaceVisible = false
        cancelPendingBrowserToolRequests()
    }

    private func cancelPendingBrowserToolRequests() {
        if let script = userScripts?.aiChatUserScript { browserToolsService?.sourceWillDisappear(script) }
    }

    var pageTranslationOfferProvider: PageTranslationOfferProvider?
    var isTranslationBannerVisible: Bool { translationBannerPresenter.isVisible }
    private var pageTranslationInstrumentation: WebPageTranslationInstrumenting? { pageTranslationOfferProvider?.instrumentation }
    private lazy var translationBannerPresenter: TranslationBannerPresenter = {
        let presenter = TranslationBannerPresenter(appSettings: appSettings, autoDismissDelay: { [weak self] in
            guard let self else { return 5 }
            let milliseconds = WebPageTranslationSettings(privacyConfigurationManager: privacyConfigurationManager).bannerDismissDelayMilliseconds
            return TimeInterval(milliseconds) / 1000
        })
        // Only the user's swipe or the timeout: a banner closed by leaving the page leaves the next page its own offer.
        presenter.onOfferDismissed = { [weak self] in
            guard let self else { return }
            pageTranslationInstrumentation?.fire(.offerBannerDismissed(reason: $0))
            if let pageTranslationOffer {
                declinedTranslationSite = translationSite(for: pageTranslationOffer.url)
            }
        }
        presenter.onVisibilityChanged = { [weak self] _ in
            guard let self else { return }
            delegate?.tabDidChangeTranslationBannerVisibility(self)
        }
        return presenter
    }()
    var pageTranslator: PageTranslating?
    private var pageTranslationBridge: PageTranslationBridge?
    /// Made on the first Translate, for the current bridge.
    private var pageTranslationSession: PageTranslationSession?
    /// Counts main-frame loads, so work started on a page can tell the tab has left it; pushState and replaceState don't count.
    private(set) var pageLoads = 0
    private(set) var pageTranslationOffer: PageTranslationOffer? {
        // An open menu shows the Translate row only while there's an offer.
        didSet {
            guard pageTranslationOffer != oldValue else { return }
            delegate?.tabDidChangePageTranslationState(self)
        }
    }
    /// The page the user went back to the original of; it doesn't get the banner again.
    private var revertedTranslationURL: URL?
    /// The site whose banner the user let go by without translating. Its other pages don't get the banner until the
    /// tab goes to another site.
    private var declinedTranslationSite: String?

    /// Whether the menu was closed while this tab's translation showed, which retires the menu's translation dots.
    private var hasSeenTranslationInMenu = false

    /// Back-forward cache restores keep the translation, so these are looked up by the id the page carries.
    // Never pruned; each entry is tiny, and a tab rarely translates many pages.
    private var translatedPages: [String: (offer: PageTranslationOffer, state: PageTranslationSession.State)] = [:]
    private var translatedPageID: String?
    /// A restored page has no session.
    private var restoredTranslationState: PageTranslationSession.State?
    var browserToolScopeFactory: (@MainActor () -> BrowserToolScope?)?
    var tabAttachmentSource: MultiTabAttachmentSource?

    private var pageContextNavigationID = UUID()
    private var pageContextLoadedNavigationID: UUID?
    private var pageContextNavigationInProgress = false
    private var pageContextInitialRequestPending = false
    private var pageContextRestoredPageNeedsLoad = false
    private var pageContextProcessTerminated = false
    private let pageContextPageChanges = PassthroughSubject<Void, Never>()
    private let pageContextProcessTerminations = PassthroughSubject<Void, Never>()

    private lazy var pageContextHandler = makePageContextHandler()

    private func makePageContextHandler() -> AIChatPageContextHandler {
        AIChatPageContextHandler(
            webViewProvider: { [weak self] in self?.webView },
            userScriptProvider: { [weak self] in self?.userScripts?.pageContextUserScript },
            faviconProvider: { [weak self] url in self?.getFaviconBase64(for: url) },
            attachabilityPolicyProvider: { [weak self] in self?.currentPageContextAttachabilityPolicy() },
            mimeTypeProvider: { [weak self] url in self?.lastMainFramePageContextMIMEType(for: url) }
        )
    }

    func makeMultiTabAttachmentPage() -> MultiTabAttachmentPage? {
        guard let webView else { return nil }
        return MultiTabAttachmentPage(state: { [weak self] in
            guard let self, let webView = self.webView else { return nil }
            let isInitialRequestPending = self.pageContextInitialRequestPending
                || (self.pageContextRestoredPageNeedsLoad && !self.pageContextNavigationInProgress && webView.isLoading)
            return .init(identity: .init(webView: ObjectIdentifier(webView), navigation: self.pageContextNavigationID),
                         url: webView.url,
                         isLoading: self.pageContextInitialRequestPending || self.pageContextNavigationInProgress || webView.isLoading,
                         isLoaded: self.pageContextLoadedNavigationID == self.pageContextNavigationID,
                         isAttachable: self.pageContextHandler.isCurrentPageAttachable(),
                         hasTerminatedProcess: self.pageContextProcessTerminated,
                         isInitialRequestPending: isInitialRequestPending)
        }, changes: Publishers.Merge3(urlPublisher.map { _ in () }, pageContextPageChanges,
                                     webView.publisher(for: \.isLoading).map { _ in () }).eraseToAnyPublisher(),
        collect: { [weak self] url, isValid in
            guard let handler = self?.pageContextHandler else { return .unavailable }
            return await handler.collectContext(for: url, isValid: isValid)
        }, loadIfNeeded: { [weak self] in
            self?.loadPageForTabAttachmentIfNeeded()
        }, processTerminations: pageContextProcessTerminations.eraseToAnyPublisher())
    }

    private func loadPageForTabAttachmentIfNeeded() {
        guard pageContextRestoredPageNeedsLoad || pageContextProcessTerminated, !pageContextInitialRequestPending,
              !pageContextNavigationInProgress, let webView, !webView.isLoading,
              webView.url != nil, pageContextLoadedNavigationID != pageContextNavigationID else { return }
        pageContextRestoredPageNeedsLoad = false
        pageContextProcessTerminated = false
        pageContextInitialRequestPending = true
        if webView.reload() == nil {
            pageContextInitialRequestPending = false
        }
        pageContextPageChanges.send()
    }

    private weak var initializedAIChatContextualSheetCoordinator: AIChatContextualSheetCoordinator?

    lazy var aiChatContextualSheetCoordinator: AIChatContextualSheetCoordinator = {
        let coordinator = AIChatContextualSheetCoordinator(
            voiceSearchHelper: voiceSearchHelper,
            aiChatSettings: aiChatSettings,
            privacyConfigurationManager: privacyConfigurationManager,
            contentBlockingAssetsPublisher: contentBlockingAssetsPublisher,
            featureDiscovery: featureDiscovery,
            featureFlagger: featureFlagger,
            unifiedToggleInputFeature: unifiedToggleInputFeature,
            floatingUIManager: floatingUIManager,
            pageContextHandler: pageContextHandler,
            tabURLPublishers: AIChatTabURLPublishers(originating: urlPublisher, didFinish: didFinishURLPublisher),
            isFireTab: tabModel.fireTab,
            duckAiNativeStorageHandler: duckAiNativeStorageHandler,
            duckAiFireModeStorageHandler: duckAiFireModeStorageHandler,
            usageContextProvider: usageContextProvider,
            onboardingActivationRecorder: SubscriptionOnboardingActivationRecorder(keyValueStore: keyValueStore),
            onboardingExperimentMetricStore: SubscriptionOnboardingExperimentMetricStore(keyValueStore: keyValueStore),
            selectionJourneyScopeID: tabModel.uid,
            tabAttachmentSource: tabAttachmentSource
        )
        coordinator.browserToolsOwner = tabModel
        coordinator.browserToolsService = browserToolsService
        coordinator.downloadMetadataStore = downloadMetadataStore
        coordinator.browserToolScopeFactory = browserToolScopeFactory
        coordinator.delegate = self
        initializedAIChatContextualSheetCoordinator = coordinator
        return coordinator
    }()
    let subscriptionAIChatStateHandler: SubscriptionAIChatStateHandling

    init(tabModel: Tab,
         privacyConfigurationManager: PrivacyConfigurationManaging,
         appSettings: AppSettings,
         bookmarksDatabase: CoreDataDatabase,
         historyManager: HistoryManaging,
         syncService: DDGSyncing,
         userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
         contentBlockingAssetsPublisher: AnyPublisher<ContentBlockingUpdating.NewContent, Never>,
         certificateTrustEvaluator: CertificateTrustEvaluating = CertificateTrustEvaluator(),
         subscriptionDataReporter: SubscriptionDataReporting,
         contextualOnboardingPresenter: ContextualOnboardingPresenting,
         contextualOnboardingLogic: ContextualOnboardingLogic,
         onboardingPixelReporter: OnboardingCustomInteractionPixelReporting,
         urlCredentialCreator: URLCredentialCreating = URLCredentialCreator(),
         featureFlagger: FeatureFlagger,
         isFloatingUIFeatureEnabledForCurrentLaunch: Bool? = nil,
         contentScopeExperimentManager: ContentScopeExperimentsManaging,
         textZoomCoordinator: TextZoomCoordinating,
         autoconsentManagement: AutoconsentManaging,
         fireproofing: Fireproofing,
         favicons: FaviconManaging,
         websiteDataManager: WebsiteDataManaging,
         tabInteractionStateSource: TabInteractionStateSource?,
         specialErrorPageNavigationHandler: SpecialErrorPageManaging,
         featureDiscovery: FeatureDiscovery,
         keyValueStore: ThrowingKeyValueStoring,
         daxDialogsManager: DaxDialogsManaging,
         adClickExternalOpenDetector: AdClickExternalOpenDetector = AdClickExternalOpenDetector(),
         aiChatSettings: AIChatSettingsProvider,
         productSurfaceTelemetry: ProductSurfaceTelemetry,
         unifiedToggleInputFeature: UnifiedToggleInputFeatureProviding = UnifiedToggleInputFeature(),
         devicePlatform: DevicePlatformProviding.Type = DevicePlatform.self,
         sharedSecureVault: (any AutofillSecureVault)? = nil,
         privacyStats: PrivacyStatsProviding,
         voiceSearchHelper: VoiceSearchHelperProtocol,
         darkReaderFeatureSettings: DarkReaderFeatureSettings,
         autoplaySettings: AutoplaySettings,
         duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
         duckAiFireModeStorageHandler: DuckAiNativeStorageHandling? = nil,
         addressBarURLFilter: AddressBarURLFiltering = AddressBarURLFilter(),
         usageContextProvider: UsageContextProviding,
         adBlockingAvailability: AdBlockingAvailabilityProviding,
         eventHub: EventHubManaging,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         tabTerminationErrorPageInstrumentation: (any TabTerminationErrorPageInstrumenting)? = nil,
         webExtensionManagerProvider: @escaping () -> WebExtensionManaging? = { nil },
         sitePermissionsEnabled: Bool = AppDependencyProvider.shared.isSitePermissionsEnabled,
         findInPageImplementation: FindInPageImplementation = AppDependencyProvider.shared.findInPageImplementation,
         webExtensionInitialLoadWaiterProvider: @escaping @MainActor () -> WebExtensionInitialLoadWaiter? = { nil },
         sitePermissionsDependenciesProvider: @escaping @MainActor () -> SitePermissionsDependencies? = { nil }) {

        self.tabModel = tabModel
        self.viewModel = TabViewModel(tab: tabModel, historyManager: historyManager)
        self.privacyConfigurationManager = privacyConfigurationManager
        self.appSettings = appSettings
        self.bookmarksDatabase = bookmarksDatabase
        self.historyManager = historyManager
        self.syncService = syncService
        self.userScriptsDependencies = userScriptsDependencies
        self.contentBlockingAssetsPublisher = contentBlockingAssetsPublisher.map { content in
            var content = content
            content.findInPageImplementation = findInPageImplementation
            return content
        }.eraseToAnyPublisher()
        self.certificateTrustEvaluator = certificateTrustEvaluator
        self.subscriptionDataReporter = subscriptionDataReporter
        self.contextualOnboardingPresenter = contextualOnboardingPresenter
        self.contextualOnboardingLogic = contextualOnboardingLogic
        self.onboardingPixelReporter = onboardingPixelReporter
        self.featureFlagger = featureFlagger
        self.findInPageImplementation = findInPageImplementation
        self.isFloatingUIFeatureEnabledForCurrentLaunch = isFloatingUIFeatureEnabledForCurrentLaunch
            ?? featureFlagger.isFloatingUIFeatureEnabled()
        self.contentScopeExperimentsManager = contentScopeExperimentManager
        self.textZoomCoordinator = textZoomCoordinator
        self.autoconsentManagement = autoconsentManagement
        self.fireproofing = fireproofing
        self.favicons = favicons
        self.websiteDataManager = websiteDataManager
        self.tabInteractionStateSource = tabInteractionStateSource
        self.specialErrorPageNavigationHandler = specialErrorPageNavigationHandler
        self.featureDiscovery = featureDiscovery
        self.keyValueStore = keyValueStore
        self.adClickExternalOpenDetector = adClickExternalOpenDetector
        self.daxDialogsManager = daxDialogsManager
        self.sharedSecureVault = sharedSecureVault
        self.privacyStats = privacyStats
        self.pixelFiring = pixelFiring
        self.freezeMonitor = WebContentFreezeMonitor(pixelFiring: pixelFiring, featureFlagger: featureFlagger)
        self.tabTerminationErrorPageInstrumentation = tabTerminationErrorPageInstrumentation
            ?? DefaultTabTerminationErrorPageInstrumentation(pixelFiring: pixelFiring)
        let performanceOptimizedPaywallsProvider = DefaultPerformanceOptimizedPaywallsProvider(
            privacyConfigurationManager: userScriptsDependencies.privacyConfigurationManager,
            featureFlagger: featureFlagger)
        self.tabURLInterceptor = TabURLInterceptorDefault(featureFlagger: featureFlagger,
                                                          performanceOptimizedPaywalls: performanceOptimizedPaywallsProvider) {
            return AppDependencyProvider.shared.subscriptionManager.isSubscriptionPurchaseEligible
        }
        
        self.aiChatSettings = aiChatSettings
        self.unifiedToggleInputFeature = unifiedToggleInputFeature
        self.devicePlatform = devicePlatform
        let duckAIPromptAttribution = DuckAIPromptAttribution()
        self.duckAIPromptAttribution = duckAIPromptAttribution
        self.aiChatContentHandler = AIChatContentHandler(aiChatSettings: aiChatSettings,
                                                         pixelMetricHandler: AIChatPixelMetricHandler(promptContextProvider: duckAIPromptAttribution,
                                                                                                       usageContextProvider: usageContextProvider),
                                                         featureDiscovery: featureDiscovery,
                                                         productSurfaceTelemetry: productSurfaceTelemetry,
                                                         onboardingActivationRecorder: SubscriptionOnboardingActivationRecorder(keyValueStore: keyValueStore),
                                                         onboardingExperimentMetricStore: SubscriptionOnboardingExperimentMetricStore(keyValueStore: keyValueStore),
                                                         unifiedToggleInputFeature: unifiedToggleInputFeature)
        self.subscriptionAIChatStateHandler = SubscriptionAIChatStateHandler()
        self.voiceSearchHelper = voiceSearchHelper
        self.darkReaderFeatureSettings = darkReaderFeatureSettings
        self.autoplaySettings = autoplaySettings
        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        self.duckAiFireModeStorageHandler = duckAiFireModeStorageHandler
        self.isSitePermissionsEnabled = sitePermissionsEnabled
        self.sitePermissionsDependenciesProvider = sitePermissionsDependenciesProvider
        self.addressBarURLFilter = addressBarURLFilter
        self.adBlockingAvailability = adBlockingAvailability
        self.usageContextProvider = usageContextProvider
        self.eventHub = eventHub
        self.webExtensionManagerProvider = webExtensionManagerProvider
        self.webExtensionInitialLoadWaiterProvider = webExtensionInitialLoadWaiterProvider

        // Captured by value so the handler's provider closure doesn't retain the controller.
        let eventHubTabID = EventHubTabID(rawValue: UUID(uuidString: tabModel.uid) ?? UUID())
        self.eventHubTabID = eventHubTabID
        self.eventHubWebEventsHandler = WebEventsHandler(manager: eventHub, tabIDProvider: { _ in eventHubTabID })

        self.productSurfaceTelemetry = productSurfaceTelemetry

        super.init(nibName: nil, bundle: nil)

        // Reload AI Chat when subscription state changes
        subscriptionAIChatStateHandler.onSubscriptionStateChanged = { [weak self] in
            self?.reloadFullModeAIChatIfNeeded()
            self?.reloadContextualAIChatIfNeeded()
        }

        // Assign itself as tabNavigationHandler for DuckPlayer
        duckPlayerNavigationHandler.tabNavigationHandler = self

        // Assign itself as specialErrorPageNavigationDelegate for SpecialErrorPages
        specialErrorPageNavigationHandler.delegate  = self

        self.adClickExternalOpenDetector.mitigationHandler = { [weak self] in
            guard let self else { return }
            if self.tabModel.link?.title == nil {
                self.closeTab()
            } else if self.url != self.webView.url {
                self.url = self.webView.url
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("Not implemented")
    }

    override func loadView() {
        configureRootView()
    }

    /// Folding and rotating iPhone Duo moves the vertical bar, and its trait can settle after the safe area does,
    /// so the page's side layout is checked on every layout pass and reapplied only when the bar moved.
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        updateContainerSideConstraints()
        let verticalBarInsets = BrowserToolbarView.verticalBarInsets(in: view)
        if appliedVerticalBarInsets.left != verticalBarInsets.left || appliedVerticalBarInsets.right != verticalBarInsets.right {
            appliedVerticalBarInsets = verticalBarInsets
            if webView != nil {
                applyWebViewLayout(for: chromeDelegate?.currentBarsVisibility ?? lastAppliedBarsVisibilityPercent, forceFloatingUIInsets: true)
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Note: JSAlertView is intentionally NOT set up here. Instantiating its
        // UIVisualEffectView eagerly triggers a first-time CoreMaterial bundle
        // scan on the cold-launch critical path, which can trip the scene-create watchdog
        // (0x8BADF00D). It is now lazily created on first use via setupJSAlertViewIfNeeded().

        fireproofingWorker = FireproofingWorking(controller: self, fireproofing: fireproofing, favicons: favicons)
        initAttributionLogic()
        decorate()
        defaultErrorHeaderText = errorHeader.text ?? ""
        setupErrorActionButton()
        setupErrorReportBrokenSiteButton()
        addTextZoomObserver()
        if !isLinkPreview {
            featureFlagger.updatesPublisher
                .merge(with: NotificationCenter.default.publisher(for: .aiChatSettingsChanged).map { _ in () })
                .receive(on: DispatchQueue.main)
                .sink { [weak self] in self?.updateImageLongPressMenu() }
                .store(in: &cancellables)
        }

        subscribeToEmailProtectionSignOutNotification()
        registerForDownloadsNotifications()
        registerForAddressBarLocationNotifications()
        registerForAutofillNotifications()

        if #available(iOS 18.4, *) {
            registerForWebExtensionNotifications()
        }

        if #available(iOS 16.4, *) {
            registerForInspectableWebViewNotifications()
        }

        observeNetPConnectionStatusChanges()

        // Link DuckPlayer to current Tab
        duckPlayerNavigationHandler.setHostViewController(self)

        // Read tracker animation suppression flag from Tab model on first load
        // This ensures background tabs get the flag when they're loaded for the first time
        if tabModel.shouldSuppressTrackerAnimationOnFirstLoad {
            shouldSuppressTrackerAnimationOnFirstLoad = true
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        returnWebViewLentForPreview()
        setSitePermissionsGeolocationActive(true)
        installDuckAISwipeNewChatIfNeeded()
        
        registerForResignActive()
        registerForCreditCardAutofillKeyboardNotifications()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if browserToolsPermissionPresenter?.isPresentingPermission != true { cancelPendingBrowserToolRequests() }
        closeDelegateSessionFindInPage()
        setSitePermissionsGeolocationActive(false)
        duckAISwipeNewChat?.cancel()

        duckPlayerNavigationHandler.updateDuckPlayerForWebViewDisappearance(self)
        translationBannerPresenter.dismiss(animated: false)

        unregisterFromResignActive()
        unregisterFromKeyboardNotifications()
        tabInteractionStateSource?.saveState(webView.interactionState, for: tabModel)
    }

    private func registerForAddressBarLocationNotifications() {
        NotificationCenter.default.addObserver(self, selector:
                                                #selector(onAddressBarPositionChanged),
                                               name: AppUserDefaults.Notifications.addressBarPositionChanged,
                                               object: nil)
    }

    @available(iOS 18.4, *)
    private func registerForWebExtensionNotifications() {
        NotificationCenter.default
            .publisher(for: .webExtensionAutoconsentDashboardStateRefresh)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.handleWebExtensionDashboardStateRefresh(notification)
            }
            .store(in: &cancellables)
    }

    @available(iOS 18.4, *)
    private func handleWebExtensionDashboardStateRefresh(_ notification: Notification) {
        guard let url = notification.userInfo?[AutoconsentNotification.UserInfoKeys.url] as? URL,
              let consentStatus = notification.userInfo?[AutoconsentNotification.UserInfoKeys.consentStatus] as? ConsentStatusInfo else {
            return
        }

        privacyInfo?.updateCookieConsentManagedForWebExtensionDashboardState(url: url, consentStatus: consentStatus)
    }

    @available(iOS 16.4, *)
    private func registerForInspectableWebViewNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(updateWebViewInspectability),
                                               name: AppUserDefaults.Notifications.inspectableWebViewsToggled,
                                               object: nil)
    }

    @available(iOS 16.4, *) @objc
    private func updateWebViewInspectability() {
#if DEBUG
        webView.isInspectable = true
#else
        webView.isInspectable = AppUserDefaults().inspectableWebViewEnabled
#endif
    }

    @objc
    private func onAddressBarPositionChanged() {
        if floatingUIManager.isFloatingUIEnabled {
            borderView.isHidden = true
            borderView.isTopVisible = false
            borderView.isBottomVisible = false
        } else {
            borderView.isHidden = false
            borderView.updateForAddressBarPosition(appSettings.currentAddressBarPosition)
        }
        updateContextualOnboardingLayoutForFloatingUIIfNeeded()
        updateWebViewBottomAnchor()
    }

    private func updateWebViewBottomAnchor() {
        // Doesn't record the fraction: this overload assumes full chrome rather than knowing it, and
        // remembering 1.0 would replay it over a genuinely hidden bar.
        applyWebViewLayout(for: 1.0)
    }

    func applyFloatingAIChromeBackground(_ color: UIColor?) {
        guard isAITab || backgroundBeforeFloatingAIChrome != nil else { return }
        if let color {
            if backgroundBeforeFloatingAIChrome == nil {
                backgroundBeforeFloatingAIChrome = (view.backgroundColor, outerContainer.backgroundColor,
                                                    webViewContainer.backgroundColor, webView.isOpaque)
            }
            view.backgroundColor = color
            outerContainer.backgroundColor = color
            webViewContainer.backgroundColor = color
            webView.isOpaque = false
        } else if let previous = backgroundBeforeFloatingAIChrome {
            view.backgroundColor = previous.view
            outerContainer.backgroundColor = previous.outer
            webViewContainer.backgroundColor = previous.container
            if !webView.isLoading {
                webView.isOpaque = previous.isOpaque
            }
            backgroundBeforeFloatingAIChrome = nil
        }
    }

    func updateWebViewBottomAnchor(for barsVisibilityPercent: CGFloat) {
        lastAppliedBarsVisibilityPercent = barsVisibilityPercent
        applyWebViewLayout(for: barsVisibilityPercent)
    }

    func updateWebViewLayoutForKeyboard() {
        guard webView != nil,
              floatingUIManager.isFloatingUIEnabled || customFindInPage?.isDelegateSessionExperiment == true
                || hasAppliedFloatingUIScrollViewInsets else { return }
        applyWebViewLayout(for: chromeDelegate?.currentBarsVisibility ?? lastAppliedBarsVisibilityPercent, forceFloatingUIInsets: true)
    }

    func applyDeferredFloatingUIInsetsIfNeeded() {
        guard floatingUIManager.isFloatingUIEnabled, hasDeferredFloatingUIInsets, let webView,
              !WebViewScrollViewInsetUpdater.shouldDeferDuringTopBounce(webView.scrollView) else { return }
        applyWebViewLayout(for: chromeDelegate?.currentBarsVisibility ?? lastAppliedBarsVisibilityPercent)
    }

    private func applyWebViewLayout(for barsVisibilityPercent: CGFloat, forceFloatingUIInsets: Bool = false) {
        if floatingUIManager.isFloatingUIEnabled {
            updateWebViewLayoutForFloatingUI(for: barsVisibilityPercent, forceInsets: forceFloatingUIInsets)
            if translationBannerPresenter.isPresented {
                translationBannerPresenter.chromeInsets = chromeDelegate?.floatingWebViewObscuredInsets(for: 0) ?? .zero
            }
        } else {
            updateWebViewBottomConstraint(for: barsVisibilityPercent)
            updateWebViewLayoutForClassicUI(for: barsVisibilityPercent)
        }
        if translationBannerPresenter.isPresented {
            translationBannerPresenter.followAddressBar()
        }
    }

    private func updateWebViewBottomConstraint(for barsVisibilityPercent: CGFloat) {
        if appSettings.currentAddressBarPosition == .bottom && !isUnifiedToggleInputAffectingLayout {
            if chromeDelegate?.isInMinimalChromeLayout == true {
                // Minimal chrome: inset follows the bars so the slot is reclaimed when hidden. The
                // iOS 26 fixed inset is skipped; in landscape it leaves a visible gap once the bar
                // scrolls away (contentContainer is exactly the screen height).
                let targetHeight = chromeDelegate?.barsMaxHeight ?? 0.0
                webViewBottomAnchorConstraint?.constant = -targetHeight * barsVisibilityPercent
            } else {
                /// When address bar is at bottom on iPhone, offset webview to make room for the bars.
                /// AI tabs skip this inset only when unifiedToggleInput is active — that feature
                /// manages its own native bottom layout via the UnifiedToggleInput container.
                let targetHeight = chromeDelegate?.barsMaxHeight ?? 0.0
                let effectiveBarsVisibilityPercent: CGFloat
                if #available(iOS 26, *),
                   featureFlagger.isFeatureOn(.bottomBarViewportFixedElementsWorkaround) {
                    /// iOS 26 regressed fixed-bottom webpage elements when the browser continuously
                    /// resizes the webview's bottom inset while chrome hides/shows. Keep the inset
                    /// stable in bottom-address-bar mode to avoid pushing page-fixed footers offscreen.
                    effectiveBarsVisibilityPercent = 1.0
                } else {
                    effectiveBarsVisibilityPercent = barsVisibilityPercent
                }
                webViewBottomAnchorConstraint?.constant = -targetHeight * effectiveBarsVisibilityPercent
            }
        } else {
            webViewBottomAnchorConstraint?.constant = 0
        }
    }

    /// Assigns `WKWebView.obscuredContentInsets` only when the running OS actually implements it.
    ///
    /// `#available(iOS 26, *)` is not sufficient on its own: on early iOS 26 betas (e.g. build
    /// 23A5297m) the availability check passes but the `obscuredContentInsets` selector is not yet
    /// implemented, so *both* the getter and setter abort with an unrecognized-selector exception
    /// (SIGABRT). We therefore gate on the setter's `responds(to:)` and avoid touching the property
    /// at all — including the getter comparison — when it is unsupported.
    @discardableResult
    private func setWebViewObscuredContentInsetsIfSupported(_ insets: UIEdgeInsets) -> Bool {
        guard #available(iOS 26, *),
              let webView,
              webView.responds(to: #selector(setter: WKWebView.obscuredContentInsets)) else {
            return false
        }
        if webView.obscuredContentInsets != insets {
            webView.obscuredContentInsets = insets
        }
        return true
    }

    /// WebKit's unobscured area follows the chrome on every frame, so page-fixed content moves with the
    /// bar instead of jumping once the bar and the scroll have both settled.
    private func updateWebViewObscuredInsetsFollowingChrome(_ insets: UIEdgeInsets,
                                                            barsVisibilityPercent: CGFloat,
                                                            tracksChrome: Bool) {
        let isChromeMidTransition = barsVisibilityPercent > 0 && barsVisibilityPercent < 1
        let editingLayoutInsets = chromeDelegate?.floatingChromeObscuredInsets(for: barsVisibilityPercent) == nil
            ? (webView as? WebView)?.floatingChromeInsets : nil
        if tracksChrome {
            if editingLayoutInsets == nil {
                updateWebViewViewportInsetRange()
            }
            if isChromeMidTransition {
                setInteractiveObscuredInsetsChange(active: true)
            }
        }
        setWebViewObscuredContentInsetsIfSupported(Self.obscuredContentInsetsBesideVerticalBar(editingLayoutInsets?.current ?? insets))
        if !isChromeMidTransition {
            setInteractiveObscuredInsetsChange(active: false)
        }
    }

    /// The side insets are iPhone Duo's vertical bar. From iOS 27.3 WebKit covers an obscured side with its own opaque
    /// colour extension instead of the page's colour, so the bar is left out; the page still lays out beside it.
    private static func obscuredContentInsetsBesideVerticalBar(_ insets: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
    }

    /// While the chrome moves, WebKit treats inset changes like a scroll: page-fixed content follows
    /// every frame, but the page only gets one `resize` once the chrome settles instead of one per
    /// frame, which heavy pages can't keep up with. No-op if WebKit drops the selectors.
    private func setInteractiveObscuredInsetsChange(active: Bool) {
        guard active != isInteractiveObscuredInsetsChangeActive, let webView else { return }
        let selector = active ? InteractiveObscuredInsetsChangeSelector.begin : InteractiveObscuredInsetsChangeSelector.end
        guard webView.responds(to: selector) else { return }
        isInteractiveObscuredInsetsChangeActive = active
        webView.perform(selector)
    }

    /// Tells WebKit how far the chrome can move, from fully hidden to fully shown, so it can place
    /// page-fixed content continuously while the obscured insets change mid-scroll.
    private func updateWebViewViewportInsetRange() {
        guard #available(iOS 15.5, *), let webView, let chromeDelegate else { return }
        let range = Self.edgewiseRange(chromeDelegate.floatingWebViewObscuredInsets(for: 0),
                                       chromeDelegate.floatingWebViewObscuredInsets(for: 1))
        let (minimum, maximum) = Self.fitting(range, in: webView.frame.size)
        if let applied = appliedViewportInsetRange, applied.minimum == minimum, applied.maximum == maximum { return }
        appliedViewportInsetRange = (minimum, maximum)
        webView.setMinimumViewportInset(minimum, maximumViewportInset: maximum)
    }

    /// WebKit rejects a range whose minimum exceeds its maximum on any edge.
    private static func edgewiseRange(_ first: UIEdgeInsets, _ second: UIEdgeInsets) -> (minimum: UIEdgeInsets, maximum: UIEdgeInsets) {
        (UIEdgeInsets(top: min(first.top, second.top), left: min(first.left, second.left),
                      bottom: min(first.bottom, second.bottom), right: min(first.right, second.right)),
         UIEdgeInsets(top: max(first.top, second.top), left: max(first.left, second.left),
                      bottom: max(first.bottom, second.bottom), right: max(first.right, second.right)))
    }

    /// WebKit throws if an inset is negative or the maximum insets don't fit inside the web view. Mid-fold, the chrome
    /// can report insets for the new screen while the web view still has the old frame, and iPhone Duo's inner screen
    /// can pull the top bar above the safe area, so the range is trimmed to the current frame.
    static func fitting(_ range: (minimum: UIEdgeInsets, maximum: UIEdgeInsets),
                        in size: CGSize) -> (minimum: UIEdgeInsets, maximum: UIEdgeInsets) {
        var maximum = range.maximum
        maximum.top = min(max(0, maximum.top), max(0, size.height))
        maximum.bottom = min(max(0, maximum.bottom), max(0, size.height - maximum.top))
        maximum.left = min(max(0, maximum.left), max(0, size.width))
        maximum.right = min(max(0, maximum.right), max(0, size.width - maximum.left))
        let minimum = UIEdgeInsets(top: min(max(0, range.minimum.top), maximum.top),
                                   left: min(max(0, range.minimum.left), maximum.left),
                                   bottom: min(max(0, range.minimum.bottom), maximum.bottom),
                                   right: min(max(0, range.minimum.right), maximum.right))
        return (minimum, maximum)
    }

    /// Use chrome insets so the keyboard doesn't resize the layout viewport.
    @available(iOS 26, *)
    private func floatingChromeInsets(contextualOnboardingTopInset: CGFloat,
                                      barsVisibilityPercent: CGFloat,
                                      tracksChrome: Bool,
                                      preparesViewport: Bool) -> WebView.FloatingChromeInsets? {
        guard let webView = webView as? WebView, tracksChrome, !shouldUseFloatingAIChrome, !isAITab,
              webView.fullscreenState == .notInFullscreen,
              UIDevice.current.userInterfaceIdiom == .phone,
              featureFlagger.isFeatureOn(.floatingUIWebViewportInset),
              let chromeDelegate else { return nil }
        guard let hidden = chromeDelegate.floatingChromeObscuredInsets(for: 0),
              let shown = chromeDelegate.floatingChromeObscuredInsets(for: 1),
              let chrome = chromeDelegate.floatingChromeObscuredInsets(for: barsVisibilityPercent) else {
            return webView.floatingChromeInsets
        }

        let onboardingOffset = UIEdgeInsets(top: contextualOnboardingTopInset, left: 0, bottom: 0, right: 0)
        let hiddenInsets = Self.inset(hidden, by: onboardingOffset)
        let range = Self.edgewiseRange(hiddenInsets, Self.inset(shown, by: onboardingOffset))
        let chromeInsets = Self.inset(chrome, by: onboardingOffset)
        let isChromeSettled = barsVisibilityPercent == 0 || barsVisibilityPercent == 1
        var current = isChromeSettled ? chromeInsets : (webView.floatingChromeInsets?.current ?? chromeInsets)
        if preparesViewport, chromeDelegate.isToolbarHiddenByUser, barsVisibilityPercent > 0 {
            // Grow the document before WebKit sends the settled window resize.
            current = hiddenInsets
        }
        return .init(minimum: range.minimum, maximum: range.maximum, current: current)
    }

    private static func inset(_ insets: UIEdgeInsets, by offset: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: max(0, insets.top - offset.top), left: max(0, insets.left - offset.left),
                     bottom: max(0, insets.bottom - offset.bottom), right: max(0, insets.right - offset.right))
    }

    private func updateWebViewLayoutForFloatingUI(for barsVisibilityPercent: CGFloat, forceInsets: Bool = false) {
        guard #available(iOS 26, *) else {
            assertionFailure("Floating UI requires iOS 26")
            return
        }
        borderView.bottomAlpha = 0
        borderView.isHidden = true
        borderView.isTopVisible = false
        borderView.isBottomVisible = false

        let isUnifiedToggleInputAffectingLayout = self.isUnifiedToggleInputAffectingLayout
        let usesFloatingAIChrome = self.shouldUseFloatingAIChrome
        updateContainerSideConstraints()
        var obscuredInsets: UIEdgeInsets = isUnifiedToggleInputAffectingLayout
            ? .zero
            : (chromeDelegate?.floatingWebViewObscuredInsets(for: barsVisibilityPercent) ?? .zero)
        if usesFloatingAIChrome {
            obscuredInsets.top = chromeDelegate?.floatingAIChatHeaderObscuredHeight ?? 0
            obscuredInsets.bottom = chromeDelegate?.floatingWebViewBottomObscuredHeight(for: barsVisibilityPercent) ?? 0
        }

        // While a dialog is up the obscured top region offsets the stack instead of the web view, or
        // the page gets pushed down twice. Measured at full chrome visibility so the dialog (and the
        // web view frame) holds still through a bars hide/show instead of resizing every frame.
        // Floating Duck.ai chrome: the dialog clears the floating chat header, which stays in place on scroll.
        let effectiveContextualOnboardingTopInset = (isUnifiedToggleInputAffectingLayout && !usesFloatingAIChrome)
            ? 0
            : contextualOnboardingTopInset
        applyContextualOnboardingTopInset(effectiveContextualOnboardingTopInset)
        obscuredInsets.top = max(0, obscuredInsets.top - effectiveContextualOnboardingTopInset)

        let webViewLayout = FloatingUILayoutPolicy.webViewLayout(obscuredContentInsets: obscuredInsets)
        webViewTopAnchorConstraint?.constant = webViewLayout.topAnchorConstant
        webViewBottomAnchorConstraint?.constant = webViewLayout.bottomAnchorConstant
        obscuredInsets = webViewLayout.obscuredContentInsets
        updateErrorPageInsets(for: obscuredInsets)

        let refreshControlTopOffset = appSettings.currentAddressBarPosition == .top
            ? max(0, obscuredInsets.top - webViewContainer.safeAreaInsets.top) + Constants.floatingRefreshControlClearance
            : 0
        pullToRefreshViewAdapter?.setTopOffset(refreshControlTopOffset)
        if scrollViewAdjustmentBehaviorBeforeFloatingUI == nil {
            scrollViewAdjustmentBehaviorBeforeFloatingUI = WebViewScrollViewInsetUpdater.beginManaging(webView.scrollView)
        }
        if additionalSafeAreaInsets != .zero {
            additionalSafeAreaInsets = .zero
        }
        // Indicators follow the visible chrome even while page geometry is held for a bounce.
        // Apply after WebKit's inset setters as well, so they cannot leave stale indicator insets.
        defer {
            WebViewScrollViewInsetUpdater.updateScrollIndicatorInsets(webView.scrollView, insets: obscuredInsets)
        }
        // WebKit clamps overscroll when obscuredContentInsets changes, even for bottom-only changes.
        // Keep both inset types stable until the bounce ends or the gesture moves back into the page.
        if !forceInsets, hasAppliedFloatingUIScrollViewInsets,
           WebViewScrollViewInsetUpdater.shouldDeferDuringTopBounce(webView.scrollView) {
            hasDeferredFloatingUIInsets = true
            return
        }
        let hadDeferredInsets = hasDeferredFloatingUIInsets
        let animateTopAlignment = hadDeferredInsets
            && !webView.scrollView.isTracking && !webView.scrollView.isDragging && !webView.scrollView.isDecelerating
        let shouldUpdateScrollInsets = forceInsets || usesFloatingAIChrome || WebViewScrollViewInsetUpdater.shouldUpdateDuringChromeTransition(
            barsVisibilityPercent: barsVisibilityPercent,
            hasAppliedInsets: hasAppliedFloatingUIScrollViewInsets
        )
        // Clear before either setter: WebKit can synchronously call back into scrollViewDidScroll.
        hasDeferredFloatingUIInsets = false
        let tracksChrome = !isUnifiedToggleInputAffectingLayout
        let preparesViewport = featureFlagger.isFeatureOn(.hideToolbarsMenuItem) && chromeDelegate?.findInPageObscuredInsets(in: webView) == nil
        let viewportInsets = floatingChromeInsets(contextualOnboardingTopInset: effectiveContextualOnboardingTopInset,
                                                  barsVisibilityPercent: barsVisibilityPercent,
                                                  tracksChrome: tracksChrome,
                                                  preparesViewport: preparesViewport)
        func updateViewport() {
            // Before the obscured insets: changing them makes WebKit hold back an override sent in the same pass.
            (webView as? WebView)?.floatingChromeInsets = viewportInsets
            updateWebViewObscuredInsetsFollowingChrome(obscuredInsets,
                                                       barsVisibilityPercent: barsVisibilityPercent,
                                                       tracksChrome: tracksChrome)
        }
        if preparesViewport, !forceInsets, barsVisibilityPercent == 0, chromeDelegate?.isToolbarHiddenByUser == true,
           let viewportInsets, let webView = webView as? WebView {
            webView.resizeViewportIfExpanding(to: viewportInsets.current, updates: updateViewport)
        } else {
            updateViewport()
        }
        if shouldUpdateScrollInsets {
            WebViewScrollViewInsetUpdater.update(webView.scrollView, insets: obscuredInsets,
                                               isFloatingUIEnabled: true, animated: animateTopAlignment)
            hasAppliedFloatingUIScrollViewInsets = true
            updateFloatingAIChatScrolling(isEnabled: usesFloatingAIChrome, topInset: obscuredInsets.top)
            if isAITab, usesFloatingAIChrome || lastDuckAIInnerScrollInsets != nil {
                let innerInsets = usesFloatingAIChrome ? obscuredInsets : .zero
                if lastDuckAIInnerScrollInsets != innerInsets {
                    DuckAIChatScrollInsetStyler.apply(innerInsets, keepsEndInView: keepsDuckAIChatEndInView, to: webView)
                    lastDuckAIInnerScrollInsets = innerInsets
                }
            }
        }
        // A short bounce may finish before the chrome morph; preserve smooth alignment at its endpoint.
        hasDeferredFloatingUIInsets = hadDeferredInsets && !shouldUpdateScrollInsets
    }

    private func updateFloatingAIChatScrolling(isEnabled: Bool, topInset: CGFloat) {
        let host = (webView.url ?? tabModel.link?.url)?.host?.lowercased()
        let usesInnerChatScrolling = host == "duck.ai" || host?.hasSuffix(".duck.ai") == true
        guard isEnabled, usesInnerChatScrolling else {
            restoreScrollingAfterFloatingAIChrome()
            return
        }
        if scrollingBeforeFloatingAIChrome == nil {
            scrollingBeforeFloatingAIChrome = webView.scrollView.isScrollEnabled
        }
        // Chat owns scrolling. Pin the outer view.
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentOffset.y = -topInset
    }

    private func restoreScrollingAfterFloatingAIChrome() {
        guard let scrollingBeforeFloatingAIChrome else { return }
        webView.scrollView.isScrollEnabled = scrollingBeforeFloatingAIChrome
        self.scrollingBeforeFloatingAIChrome = nil
    }

    private func updateWebViewLayoutForClassicUI(for barsVisibilityPercent: CGFloat) {
        restoreScrollingAfterFloatingAIChrome()
        hasDeferredFloatingUIInsets = false
        applyContextualOnboardingTopInset(0)
        webViewTopAnchorConstraint?.constant = 0
        borderView.isHidden = false
        borderView.bottomAlpha = AppWidthObserver.shared.isLargeWidth ? 0 : barsVisibilityPercent
        pullToRefreshViewAdapter?.setTopOffset(0)
        if let insets = chromeDelegate?.findInPageObscuredInsets(in: webView) {
            if scrollViewAdjustmentBehaviorBeforeFloatingUI == nil {
                scrollViewAdjustmentBehaviorBeforeFloatingUI = WebViewScrollViewInsetUpdater.beginManaging(webView.scrollView)
            }
            WebViewScrollViewInsetUpdater.update(webView.scrollView, insets: insets)
            setWebViewObscuredContentInsetsIfSupported(insets)
            hasAppliedFloatingUIScrollViewInsets = true
            return
        }
        setWebViewObscuredContentInsetsIfSupported(.zero)
        if hasAppliedFloatingUIScrollViewInsets {
            WebViewScrollViewInsetUpdater.update(webView.scrollView, insets: .zero)
            hasAppliedFloatingUIScrollViewInsets = false
        }
        restoreScrollViewAdjustmentBehaviorAfterFloatingUI()
        if additionalSafeAreaInsets != .zero {
            additionalSafeAreaInsets = .zero
        }
    }

    /// Relayouts after the contextual onboarding dialog is added to or removed from the content stack.
    private func updateContextualOnboardingLayoutForFloatingUIIfNeeded() {
        // A non-current tab has no chrome to measure; it gets laid out again on re-selection.
        guard floatingUIManager.isFloatingUIEnabled, webView != nil, let chromeDelegate else { return }
        let chromeTopInset = shouldUseFloatingAIChrome
            ? chromeDelegate.floatingAIChatHeaderObscuredHeight
            : chromeDelegate.floatingWebViewObscuredInsets(for: 1.0).top
        let inset = daxContextualOnboardingController == nil ? 0 : max(0, chromeTopInset)
        guard contextualOnboardingTopInset != inset else { return }
        contextualOnboardingTopInset = inset
        applyWebViewLayout(for: lastAppliedBarsVisibilityPercent)
        if shouldUseFloatingAIChrome, daxContextualOnboardingController != nil {
            // Settle the header offset now, so the presenter's animation only grows the dialog
            // from under the floating chat header instead of sliding it in from the top of the screen.
            view.layoutIfNeeded()
        }
    }

    /// AI tab with the unified toggle input: the web view stays full-bleed while native controls float above it.
    var isUnifiedToggleInputAffectingLayout: Bool {
        isAITab && unifiedToggleInputFeature.isAvailable
    }

    /// AI tab on iOS 26+ with the Liquid Glass Duck.ai chrome: the chat header and input float over a full-bleed web view.
    private var shouldUseFloatingAIChrome: Bool {
        guard #available(iOS 26, *) else { return false }
        return isUnifiedToggleInputAffectingLayout && floatingUIManager.isDuckAIAndInputLiquidGlassEnabled
    }

    /// Floating UI lets the page draw outside its container so it shows behind the glass chrome.
    /// While a contextual onboarding dialog sits above the page clip it.
    private func updateOuterContainerClippingForFloatingUI() {
        guard floatingUIManager.isFloatingUIEnabled, outerContainer != nil else { return }
        outerContainer.clipsToBounds = daxContextualOnboardingController != nil
    }

    /// Offsets the content stack so the dialog — its first arranged subview — clears the floating
    /// chrome. Uses the top constraint, not stack layout margins: UIKit clamps those to the safe area.
    private func applyContextualOnboardingTopInset(_ inset: CGFloat) {
        guard let containerStackViewTopConstraint, containerStackViewTopConstraint.constant != inset else { return }
        containerStackViewTopConstraint.constant = inset
    }

    private func restoreScrollViewAdjustmentBehaviorAfterFloatingUI() {
        guard let behavior = scrollViewAdjustmentBehaviorBeforeFloatingUI else { return }
        WebViewScrollViewInsetUpdater.endManaging(webView.scrollView, restoring: behavior)
        scrollViewAdjustmentBehaviorBeforeFloatingUI = nil
        setInteractiveObscuredInsetsChange(active: false)
        (webView as? WebView)?.floatingChromeInsets = nil
        if #available(iOS 15.5, *), appliedViewportInsetRange != nil {
            appliedViewportInsetRange = nil
            webView.setMinimumViewportInset(.zero, maximumViewportInset: .zero)
        }
    }

    private func observeNetPConnectionStatusChanges() {
        netPConnectionObserverCancellable = netPConnectionObserver.publisher
            .receive(on: DispatchQueue.main)
            .assign(to: \.netPConnectionStatus, onWeaklyHeld: self)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.updateContextualOnboardingLayoutForFloatingUIIfNeeded()
            (self?.webView as? WebView)?.resendLayoutParametersOverride()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The email manager is pulled from the main view controller, so reconnect it now, otherwise, it's nil
        userScripts?.autofillUserScript.emailDelegate = emailManager

        woShownRecently = false // don't fire if the user goes somewhere else first
        updateContextualOnboardingLayoutForFloatingUIIfNeeded()
        updateWebViewBottomAnchor()
        resetNavigationBar()
        delegate?.tabDidRequestShowingMenuHighlighter(tab: self)
        tabModel.viewed = true

        // Update DuckPlayer when WebView appears
        duckPlayerNavigationHandler.updateDuckPlayerForWebViewAppearance(self)

        checkWebViewVisibilityConsistency()
    }

    override func buildActivities() -> [UIActivity] {
        let viewModel = MenuBookmarksViewModel(bookmarksDatabase: bookmarksDatabase, syncService: syncService)
        viewModel.favoritesDisplayMode = appSettings.favoritesDisplayMode

        var activities: [UIActivity] = [SaveBookmarkActivity(controller: self,
                                                             viewModel: viewModel)]

        activities.append(SaveBookmarkActivity(controller: self,
                                               isFavorite: true,
                                               viewModel: viewModel))
        activities.append(FindInPageActivity(controller: self))

        return activities
    }
    
    func initAttributionLogic() {
        adClickAttributionLogic.delegate = self
        adClickAttributionDetection.delegate = adClickAttributionLogic
    }
    
    func updateTabModel() {
        if let url = url {
            let hasTitle = title != nil && !title!.isEmpty
            let previousTitle = (tabModel.link?.url == url) ? tabModel.link?.title : nil
            let link = Link(title: hasTitle ? title : previousTitle, url: url)
            tabModel.link = link
        } else {
            tabModel.link = nil
        }
    }
        
    @objc func onApplicationWillResignActive() {
        shouldReloadOnError = true

        tabInteractionStateSource?.saveState(webView.interactionState, for: tabModel)
    }
    
    func applyInheritedAttribution(_ attribution: AdClickAttributionLogic.State?) {
        adClickAttributionLogic.applyInheritedAttribution(state: attribution)
    }

    private func checkWebViewVisibilityConsistency() {
        if webView.isHidden && error.isHidden {
            PixelKit.fire(Pixel.Event.debugWebViewInVisibleTabHidden, frequency: .dailyAndCount)
            
            // Fix inconsistent state - if webView is hidden but no error shown, show webView
            // https://app.asana.com/1/137249556945/project/414709148257752/task/1210155968610460?focus=true
            hideErrorMessage()
        }
    }

    /// Neither item is offered on Duck.ai tabs, matching macOS: there is no page there to select text from.
    var isAskAIChatSelectionItemAvailable: Bool {
        !isAITab && aiChatTextSelectionFeature.isAskAvailable
    }

    var isSearchSelectionItemAvailable: Bool {
        !isAITab && aiChatTextSelectionFeature.isSearchAvailable
    }

    /// Wired on the tab's own web view rather than the contextual sheet's, so the Duck.ai conversation
    /// itself stays menu-free.
    private func configureTextSelectionMenu(on webView: WebView?) {
        guard let webView else { return }

        webView.isAskAIChatItemAvailable = { [weak self] in
            self?.isAskAIChatSelectionItemAvailable ?? false
        }

        webView.isSearchWithDuckDuckGoItemAvailable = { [weak self] in
            self?.isSearchSelectionItemAvailable ?? false
        }

        webView.isSelectionFrameAvailable = { [weak self] in
            self?.userScripts?.selectionFrameScript.frameWithSelection != nil
        }

        webView.askAIChatHandler = { [weak self] text in
            guard let self else { return }
            self.delegate?.tab(self, didRequestAIChatForSelectedText: text)
        }

        webView.searchWithDuckDuckGoHandler = { [weak self] text in
            guard let self else { return }
            self.delegate?.tab(self, didRequestSearchForSelectedText: text)
        }

        webView.selectionFrameProvider = { [weak self] in
            self?.userScripts?.selectionFrameScript.frameWithSelection
        }
    }

    // The `consumeCookies` is legacy behaviour from the previous Fireproofing implementation. Cookies no longer need to be consumed after invocations
    // of the Fire button, but the app still does so in the event that previously persisted cookies have not yet been consumed.
    func attachWebView(configuration: WKWebViewConfiguration,
                       interactionStateData: Data? = nil,
                       andLoadRequest request: URLRequest?,
                       consumeCookies: Bool,
                       loadingInitiatedByParentTab: Bool = false,
                       customWebView: ((WKWebViewConfiguration) -> WKWebView)? = nil) {
        userScriptScope.webViewReplaced()
        lastDuckAIInnerScrollInsets = nil
        scrollingBeforeFloatingAIChrome = nil
        cancelWebExtensionNavigationWait()
        instrumentation.willPrepareWebView()
        closeDelegateSessionFindInPage()
        pageContextNavigationID = UUID()
        pageContextLoadedNavigationID = nil
        pageContextNavigationInProgress = false
        pageContextInitialRequestPending = request != nil
        pageContextRestoredPageNeedsLoad = false
        pageContextProcessTerminated = false
        let isReplacingWebView = webView != nil
        if isReplacingWebView {
            imageLongPressMenu?.detach()
            imageLongPressMenu = nil
            userScripts?.aiChatUserScript.detachBrowserTools()
            cancelPendingAIChatTabAttachmentPrompt()
        }
        let mediaCaptureUserScript = makeSitePermissionsMediaCaptureUserScript(replacingWebView: isReplacingWebView)
        let userContentController = UserContentController(
            assetsPublisher: makeTabContentBlockingAssetsPublisher(mediaCaptureUserScript: mediaCaptureUserScript),
            privacyConfigurationManager: privacyConfigurationManager,
            replyToUnavailableHandlers: isSitePermissionsEnabled
        )
        configuration.userContentController = userContentController
        userContentController.delegate = self

        if let customWebView {
            webView = customWebView(configuration)
            view.layoutIfNeeded()
        } else {
            webView = WebView(frame: view.bounds, configuration: configuration)
        }
        pageSignalsMonitor.attach(to: webView)
        sitePermissionsDidAttachWebView(replacingWebView: isReplacingWebView)
        if floatingUIManager.isFloatingUIEnabled {
            webView.scrollView.clipsToBounds = false
            webView.clipsToBounds = false
            webViewContainer.clipsToBounds = false
            updateOuterContainerClippingForFloatingUI()
        }
        textZoomCoordinator.onWebViewCreated(applyToWebView: webView)
        specialErrorPageNavigationHandler.attachWebView(webView)

        webView.allowsLinkPreview = true
        webView.allowsBackForwardNavigationGestures = true
        webView.preventFlashOnLoad()

        addObservers()

        webView.navigationDelegate = self
        webView.uiDelegate = self

        webViewContainer.addSubview(webView)
        pinWebViewToContainer()

        pullToRefreshViewAdapter = PullToRefreshViewAdapter(with: webView.scrollView,
                                                            pullableView: webViewContainer,
                                                            webView: webView,
                                                            isFloatingUIEnabled: floatingUIManager.isFloatingUIEnabled,
                                                            onRefresh: { [weak self] in
            self?.handlePullToRefresh()
        })

        if isAITab {
            pullToRefreshViewAdapter?.setRefreshControlEnabled(false)
            webView.scrollView.alwaysBounceVertical = false
            (webView as? WebView)?.setInputAccessoryViewHidden(true)
        }

        configureTextSelectionMenu(on: webView as? WebView)

        updateContentMode()

        if #available(iOS 16.4, *) {
            updateWebViewInspectability()
        }

        let didRestoreWebViewState = restoreInteractionStateToWebView(interactionStateData)
        pageContextRestoredPageNeedsLoad = didRestoreWebViewState && pageContextLoadedNavigationID == nil
        pageContextInitialRequestPending = request != nil && (consumeCookies || !didRestoreWebViewState)

        instrumentation.didPrepareWebView()

        // Initialize DuckPlayerNavigationHandler
        if let webView = webView {
            duckPlayerNavigationHandler.handleAttach(webView: webView)
        }

        if consumeCookies {
            consumeCookiesThenLoadRequest(request)
        } else if !didRestoreWebViewState, let urlRequest = request {
            var loadingStopped = false
            linkProtection.getCleanURLRequest(from: urlRequest, onStartExtracting: { [weak self] in
                if loadingInitiatedByParentTab {
                    // stop parent-initiated URL loading only if canonical URL extraction process has started
                    loadingStopped = true
                    self?.webView.stopLoading()
                }
                self?.showProgressIndicator()
            }, onFinishExtracting: {}, completion: { [weak self] cleanURLRequest in
                // restart the cleaned-up URL loading here if:
                //   link protection provided an updated URL
                //   OR if loading was stopped for a popup loaded by its parent
                //   OR for any other navigation which is not a popup loaded by its parent
                // the check is here to let an (about:blank) popup which has its loading
                // initiated by its parent to keep its active request, otherwise we would
                // break a js-initiated popup request such as printing from a popup
                guard let self, !self.isLinkAttachmentPageRetired,
                      self.url != cleanURLRequest.url || loadingStopped || !loadingInitiatedByParentTab else { return }
                self.load(urlRequest: cleanURLRequest)

            })
        }

#if DEBUG
        webView.onDeinit { [weak self] in
            self?.assertObjectDeallocated(after: 4.0)
        }
        webView.configuration.processPool.onDeinit { [weak userContentController] in
            userContentController?.assertObjectDeallocated(after: 1.0)
        }
#endif

        borderView.insertSelf(into: webView)
        updateBorderViewForFloatingUIIfNeeded()
    }

    private func updateBorderViewForFloatingUIIfNeeded() {
        if floatingUIManager.isFloatingUIEnabled {
            borderView.isHidden = true
            borderView.isTopVisible = false
            borderView.isBottomVisible = false
            borderView.bottomAlpha = 0
        } else {
            borderView.isHidden = false
            borderView.updateForAddressBarPosition(appSettings.currentAddressBarPosition)
        }
    }

    private func addObservers() {
        webView.addObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress), options: .new, context: nil)
        webView.addObserver(self, forKeyPath: #keyPath(WKWebView.url), options: .new, context: nil)
        webView.addObserver(self, forKeyPath: #keyPath(WKWebView.canGoBack), options: .new, context: nil)
        webView.addObserver(self, forKeyPath: #keyPath(WKWebView.canGoForward), options: .new, context: nil)
        webView.addObserver(self, forKeyPath: #keyPath(WKWebView.title), options: .new, context: nil)
        webView.addObserver(self, forKeyPath: #keyPath(WKWebView.isLoading), options: .new, context: nil)
        observeFullscreenStateForLayoutRestoration()
    }

    private func configureRefreshControl(_ control: UIRefreshControl) {
        refreshControl.addAction(UIAction { [weak self] _ in
            self?.handlePullToRefresh()
        }, for: .valueChanged)
        refreshControl.tintColor = .label
    }

    private func consumeCookiesThenLoadRequest(_ request: URLRequest?) {

        func doLoad() {
            if let request = request {
                load(urlRequest: request)
            }

            if request != nil {
                delegate?.tabLoadingStateDidChange(tab: self)
                onWebpageDidStartLoading(httpsForced: false)
            }
        }

        Task { @MainActor in
            await webView.configuration.websiteDataStore.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
            let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
            await websiteDataManager.consumeCookies(into: HTTPCookieStoreWrapper(wrapped: cookieStore))
            doLoad()
        }
    }

    public func executeBookmarklet(url: URL) {
        if let js = url.toDecodedBookmarklet() {
            webView.evaluateJavaScript(js)
        }
    }

    public func load(url: URL) {
        load(url: url, shouldCancelPendingAIChatTabAttachmentPrompt: true)
    }

    /// Hides the current page until the next navigation first paints, so it doesn't flash after a submit.
    func coverPageUntilFirstPaint(handoff: FirstPaintCover.Handoff = .init()) {
        guard isViewLoaded, let webView, webView.superview === webViewContainer else { return }
        webView.observeRenderingProgressEvents(FirstPaintCover.Constants.observedEvents)
        let contentTop = webView.convert(CGPoint(x: 0, y: webView.scrollView.adjustedContentInset.top), to: webViewContainer).y
        firstPaintCover.arm(in: webViewContainer, above: webView, handoff: handoff, contentTop: contentTop)
    }

    /// Snapshots the results page header at full resolution; nil unless the page is at rest at its top.
    func captureSearchPageHeader(completion: @escaping @MainActor (UIImage?) -> Void) {
        guard isViewLoaded, let webView, webView.window != nil, !webView.isLoading else { return completion(nil) }
        let scrollView = webView.scrollView
        let top = scrollView.adjustedContentInset.top
        guard abs(scrollView.contentOffset.y + top) < 1, scrollView.zoomScale == scrollView.minimumZoomScale else { return completion(nil) }

        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: 0, y: top, width: webView.bounds.width, height: SearchResultsSkeletonView.Constants.headerHeight)
        configuration.afterScreenUpdates = false
        webView.takeSnapshot(with: configuration) { image, _ in
            MainActor.assumeIsolated { completion(image) }
        }
    }

    /// Whether the results page shows its first result yet; its tabs row fills in at the same moment.
    /// Answers true once the first result or ad has been drawn, false after `timeout` or on failure.
    func waitForSearchResults(timeout: TimeInterval, completion: @escaping @MainActor (Bool) -> Void) {
        guard isViewLoaded, let webView else { return completion(true) }
        webView.callAsyncJavaScript(Self.searchResultsWaitScript,
                                    arguments: ["timeoutMs": Int(timeout * 1000)],
                                    in: nil,
                                    in: .defaultClient) { result in
            let isShowing = (try? result.get()) as? Bool ?? false
            MainActor.assumeIsolated {
                if isShowing { FirstPaintCover.signposter.emitEvent("Results drawn") }
                completion(isShowing)
            }
        }
    }

    /// Only while Instruments records: marks a results page's commit, and with no cover up, when its results are drawn.
    private func signpostSearchCommit(url: URL?) {
        guard FirstPaintCover.signposter.isEnabled, url?.isDuckDuckGoSearch == true else { return }
        FirstPaintCover.signposter.emitEvent("Commit")
        // A covered page reports its results itself.
        guard firstPaintCover.phase == .idle else { return }
        waitForSearchResults(timeout: FirstPaintCover.Constants.contentGrace) { _ in }
    }

    // Watches DOM inserts instead of polling, so a fast load isn't held back by the poll interval.
    // A result is in the DOM a frame before it's drawn; the second animation frame runs after that paint.
    private static let searchResultsWaitScript = """
        const selector = '[data-testid="result"], [data-testid="ad"]';
        const drawn = () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve(true))));
        if (document.querySelector(selector)) { return await drawn(); }
        const isIn = await new Promise((resolve) => {
            const done = (isShowing) => { observer.disconnect(); clearTimeout(timer); resolve(isShowing); };
            const observer = new MutationObserver(() => { if (document.querySelector(selector)) { done(true); } });
            observer.observe(document, { childList: true, subtree: true });
            const timer = setTimeout(() => done(false), timeoutMs);
        });
        return isIn ? await drawn() : false;
        """

    private func load(url: URL, shouldCancelPendingAIChatTabAttachmentPrompt: Bool) {
        if case .available = aiChatContextualAttachMoreTabsFeature.state {
            if initialAIChatPromptSession.willLoad(isInternalRetry: !shouldCancelPendingAIChatTabAttachmentPrompt) {
                userScripts?.aiChatUserScript.cancelPendingTabContextSubmission()
            }
        }
        replaceWebExtensionNavigationWait()
        sitePermissionsState.cancelContentBlockingWaits()
        wasLoadingStoppedExternally = false
        addressBarURLFilter.beginUserNavigation()
        webView.stopLoading()
        dismissJSAlertIfNeeded()
        safariRedirectHandler.reset()
        shouldUseSafariOnlyUserAgentForNextMainFrameNavigation = false

        load(url: url, didUpgradeURL: false)
    }
    
    public func load(backForwardListItem: WKBackForwardListItem) {
        cancelPendingAIChatTabAttachmentPrompt()
        replaceWebExtensionNavigationWait()
        sitePermissionsState.cancelContentBlockingWaits()
        addressBarURLFilter.beginUserNavigation()
        webView.stopLoading()
        dismissJSAlertIfNeeded()

        updateContentMode()
        webView.go(to: backForwardListItem)
    }
    
    private func load(url: URL, didUpgradeURL: Bool) {
        if !didUpgradeURL {
            lastUpgradedURL = nil
            httpsUpgradeTracker.reset()
            privacyInfo?.connectionUpgradedTo = nil
        }

        var url = url
        if let credential = url.basicAuthCredential {
            url = url.removingBasicAuthCredential()
            self.urlProvidedBasicAuthCredential = (credential, url)
        }

        if !url.isBookmarklet() {
            self.url = url
        }
        
        lastError = nil
        updateContentMode()
        linkProtection.getCleanURL(from: url,
                                   onStartExtracting: { showProgressIndicator() },
                                   onFinishExtracting: { },
                                   completion: { [weak self] url in
            guard let self, !self.isLinkAttachmentPageRetired else { return }
            // Arm the report here, not in `upgradeToHttps`: link protection may have stripped tracking
            // parameters or resolved an AMP link, and the tracker has to hold the URL we actually
            // request or the navigation that follows won't match it.
            if didUpgradeURL {
                self.httpsUpgradeTracker.didUpgrade(to: url)
            }
            self.load(urlRequest: .userInitiated(url))
        })
    }

    func detachBrowserTools() {
        guard let service = browserToolsService else { return }
        browserToolScopeFactory = nil
        browserToolsService = nil
        initializedAIChatContextualSheetCoordinator?.detachBrowserTools()
        service.detachSources(ownerTabID: tabModel.uid)
    }

    func prepareForDataClearing() {
        detachBrowserTools()
        closeDelegateSessionFindInPage()
        freezeMonitor.end(.fire)
        cancelPendingAIChatTabAttachmentPrompt()
        cancelWebExtensionNavigationWait()
        httpsUpgradeTask?.cancel()
        httpsUpgradeTask = nil

        pageSignalsMonitor.detach()
        prepareSitePermissionsForDataClearing()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        delegate = nil
        
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }
    
    func retireLinkAttachmentPage() {
        guard !isLinkAttachmentPageRetired else { return }
        isLinkAttachmentPageRetired = true
        prepareForDataClearing()
        // Cancelling extraction resolves its completion immediately.
        linkProtection.cancelOngoingExtraction()
    }

    private func load(urlRequest: URLRequest) {
        replaceWebExtensionNavigationWait()
        loadViewIfNeeded()

        if let url = urlRequest.url, !shouldReissueSearch(for: url) {
            requeryLogic.onNewNavigation(url: url)
        }

        assert(urlRequest.attribution == .user, "WebView requests should be user attributed")

        refreshCountSinceLoad = 0

        webView.stopLoading()
        dismissJSAlertIfNeeded()
        pendingNativeLoadURL = urlRequest.url
        webView.load(urlRequest)
    }
    
    // swiftlint:disable block_based_kvo
    open override func observeValue(forKeyPath keyPath: String?,
                                    of object: Any?,
                                    change: [NSKeyValueChangeKey: Any]?,
                                    context: UnsafeMutableRawPointer?) {
        // swiftlint:enable block_based_kvo

        guard let keyPath = keyPath,
              let webView = webView else { return }

        switch keyPath {

        case #keyPath(WKWebView.isLoading):
            if webView.isLoading, isTabCurrentlyPresented() {
                delegate?.showBars()
            }
            if #available(iOS 18.4, *) {
                notifyWebExtensionOfPropertyChange([.loading])
            }

        case #keyPath(WKWebView.estimatedProgress):
            if isTabCurrentlyPresented() {
                progressWorker.progressDidChange(webView.estimatedProgress)
            }

        case #keyPath(WKWebView.url):
            reopenableClosedTabURL = nil

            // A short delay is required here, because the URL takes some time
            // to propagate to the webView.url property accessor and might not
            // be immediately available in the observer
            let previousURL = self.url
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self else { return }
                self.webViewUrlHasChanged(previousURL: previousURL, newURL: self.webView.url)
                // Settled same-document rewrites (FE assigning a chatID) update chat identity;
                // in-flight loads are skipped — `didCommit` owns those.
                if !self.webView.isLoading {
                    self.lastCommittedDuckAIChatID = self.webView.url?.duckAIChatID
                }
                self.pullToRefreshViewAdapter?.setRefreshControlEnabled(!self.isAITab)
                self.webView.scrollView.alwaysBounceVertical = !self.isAITab
                self.duckAISwipeNewChatURLDidChange()
                (self.webView as? WebView)?.setInputAccessoryViewHidden(self.isAITab)
                if #available(iOS 18.4, *) {
                    self.notifyWebExtensionOfPropertyChange([.URL])
                }
            }

        case #keyPath(WKWebView.canGoBack):
            delegate?.tabLoadingStateDidChange(tab: self)

        case #keyPath(WKWebView.canGoForward):
            delegate?.tabLoadingStateDidChange(tab: self)

        case #keyPath(WKWebView.title):
            title = webView.title
            if #available(iOS 18.4, *) {
                notifyWebExtensionOfPropertyChange([.title])
            }
        default:
            Logger.general.debug("Unhandled keyPath \(keyPath)")
        }
    }
    
    func webViewUrlHasChanged(previousURL: URL? = nil, newURL: URL? = nil) {
        // Handle DuckPlayer Navigation URL changes
        if let currentURL = newURL ?? webView.url,
           shouldHandleUpdate(previousURL, newURL) {
            adBlockingNavigationHandler.handleURLChange(previousURL: previousURL, newURL: currentURL)
            _ = duckPlayerNavigationHandler.handleURLChange(webView: webView, previousURL: previousURL, newURL: currentURL, isNavigationError: lastError != nil)
        }

        guard let newURL = newURL else { return }

        forgetRevertedTranslationIfLeavingPage(for: newURL)
        forgetDeclinedTranslationIfLeavingSite(for: newURL)
        forgetTranslationIfLeavingPage(for: newURL)

        if url == nil {
            url = newURL
        } else if addressBarURLFilter.shouldUpdate(for: newURL) {
            url = newURL
        }
    }

    @available(iOS 18.4, *)
    private func notifyWebExtensionOfPropertyChange(_ properties: WKWebExtension.TabChangedProperties) {
        (delegate as? MainViewController)?.webExtensionEventsCoordinator?.didChangeTabProperties(properties, for: self)
    }

    func enableFireproofingForDomain(_ domain: String) {
        let displayDomain = fireproofing.displayDomain(for: domain)
        FireproofingAlert.showConfirmFireproofWebsite(usingController: self, forDomain: displayDomain) { [weak self] in
            PixelKit.fire(Pixel.Event.browsingMenuFireproof)
            self?.fireproofingWorker?.handleUserEnablingFireproofing(forDomain: domain)
        }
    }
    
    func disableFireproofingForDomain(_ domain: String) {
        fireproofingWorker?.handleUserDisablingFireproofing(forDomain: domain)
    }

    func dismissContextualDaxFireDialog() {
        guard contextualOnboardingLogic.isShowingFireDialog else { return }
        dismissContextualOnboardingIfNeeded()
    }

    func presentDuckAIOnboardingFireDialog() {
        contextualOnboardingLogic.setLastShownDialog(type: .fire(.duckAIOnboarding))
        let fireSpec = DaxDialogs.BrowsingSpec.fireDuckAIOnboarding
        presentContextualOnboarding(for: fireSpec)
    }

    private func presentContextualOnboarding(for spec: DaxDialogs.BrowsingSpec) {
        chromeDelegate?.setUnifiedInputContentOverlaySuppressed(true)
        contextualOnboardingPresenter.presentContextualOnboarding(for: spec, in: self)
    }

    private func dismissContextualOnboardingIfNeeded() {
        contextualOnboardingPresenter.dismissContextualOnboardingIfNeeded(from: self)
        chromeDelegate?.setUnifiedInputContentOverlaySuppressed(false)
    }

    private func shouldHandleUpdate(_ previousURL: URL?, _ newURL: URL?) -> Bool {
        guard let previousURL, let newURL,
              previousURL.isYoutube,
              newURL.isYoutube,
              previousURL.youtubeVideoID == newURL.youtubeVideoID,
              newURL.getParameter(named: "ra") != nil
        else { return true }

        return previousURL != newURL.removingParameters(named: ["ra"])
    }

    private func checkForReloadOnError() {
        guard shouldReloadOnError else { return }
        shouldReloadOnError = false
        reload()
    }
    
    private func shouldReissueDDGStaticNavigation(for url: URL) -> Bool {
        guard url.isDuckDuckGoStatic else { return false }
        return !url.hasCorrectSearchHeaderParams
    }
    
    private func reissueNavigationWithSearchHeaderParams(for url: URL) {
        load(url: url.applyingSearchHeaderParams(), shouldCancelPendingAIChatTabAttachmentPrompt: false)
    }
    
    private func shouldReissueSearch(for url: URL) -> Bool {
        guard url.isDuckDuckGoSearch else { return false }
        
        var shouldReissue = !url.hasCorrectMobileStatsParams || !url.hasCorrectSearchHeaderParams
        let isAIChatEnabled = delegate?.isAIChatEnabled ?? true
        shouldReissue = shouldReissue || !url.hasCorrectDuckAIParams(isDuckAIEnabled: isAIChatEnabled)
        return shouldReissue
    }

    private func reissueSearchWithRequiredParams(for url: URL) {
        var mobileSearch = url.applyingStatsParams()
        let isAIChatEnabled = delegate?.isAIChatEnabled ?? true
        mobileSearch = mobileSearch.applyingDuckAIParams(isAIChatEnabled: isAIChatEnabled)

        reissueNavigationWithSearchHeaderParams(for: mobileSearch)
    }

    private func showProgressIndicator() {
        progressWorker.didStartLoading()
    }

    private func handlePullToRefresh() {
        userDidRequestNavigation()
        reload()
        delegate?.tabDidRequestRefresh(tab: self)
        PixelKit.fire(Pixel.Event.pullToRefresh)
        if let url = webView.url {
            AppDependencyProvider.shared.pageRefreshMonitor.register(for: url)
        }
    }

    private func hideProgressIndicator() {
        progressWorker.didFinishLoading()
        webView.scrollView.refreshControl?.endRefreshing()
        pullToRefreshViewAdapter?.endRefreshing()
    }

    public func reload() {
        // A first load still held at the setup gates has nothing to reload. Cancelling it would leave the tab blank.
        let isHeldAtSetupGates = webExtensionNavigationTask != nil || !sitePermissionsState.contentBlockingWaitTasks.isEmpty
        if isHeldAtSetupGates, webView.backForwardList.currentItem == nil { return }
        closeDelegateSessionFindInPage()
        replaceWebExtensionNavigationWait()
        sitePermissionsState.cancelContentBlockingWaits()
        safariRedirectHandler.reset()
        wasLoadingStoppedExternally = false
        addressBarURLFilter.beginUserReload()
        updateContentMode()
        cachedRuntimeConfigurationForDomain = [:]
        adBlockingNavigationHandler.handleReload()
        if duckPlayerNavigationHandler.handleReload(webView: webView) == .reload {
            initialAIChatPromptSession.willRetryFailedNavigation()
            webView.reload()
        }
        delegate?.tabLoadingStateDidChange(tab: self)
        resetCreditCardPrompt()
    }
    
    func updateContentMode() {
        webView.configuration.defaultWebpagePreferences.preferredContentMode = tabModel.isDesktop ? .desktop : .mobile

        // Desktop sites expect the Fullscreen API that iPhone Safari's mobile mode doesn't expose.
        if #available(iOS 16.0, *), UIDevice.current.userInterfaceIdiom == .phone {
            webView.configuration.preferences.isElementFullscreenEnabled = tabModel.isDesktop && featureFlagger.isFeatureOn(.elementFullscreen)
        }
    }

    func goBack() {
        freezeMonitor.didAttemptNavigation()
        replaceWebExtensionNavigationWait()
        sitePermissionsState.cancelContentBlockingWaits()
        addressBarURLFilter.beginUserNavigation()
        dismissJSAlertIfNeeded()

        // Clear navigation error when going back
        lastError = nil

        if let url = url, url.isDuckPlayer {
            webView.stopLoading()
            if webView.canGoBack {
                duckPlayerNavigationHandler.handleGoBack(webView: webView)
                webView.goBack()
                chromeDelegate?.omniBar.endEditing()
                return
            }
            if openingTab != nil {
                stashReopenableStateOnOpener()
                delegate?.tabDidRequestCloseOnBack(self)
                return
            }
        }

        if handleBackFromTabTerminationErrorPage() {
            return
        }

        if isError {
            hideErrorMessage()
            if let url = webView.url, safariRedirectHandler.isAfterSuppressedXSafariRedirect(for: url), webView.canGoBack {
                webView.goBack()
            }
            url = webView.url
            onWebpageDidStartLoading(httpsForced: false)
            onWebpageDidFinishLoading()
            return
        }
        
        if webView.canGoBack {
            webView.goBack()
            duckPlayerNavigationHandler.handleGoBack(webView: webView)
            chromeDelegate?.omniBar.endEditing()
            return
        }

        if openingTab != nil {
            stashReopenableStateOnOpener()
            delegate?.tabDidRequestCloseOnBack(self)
        }

    }

    private func handleBackFromTabTerminationErrorPage() -> Bool {
        guard case .tabTermination = actionableErrorPage else { return false }

        if webView.canGoBack, webView.goBack() != nil {
            duckPlayerNavigationHandler.handleGoBack(webView: webView)
            chromeDelegate?.omniBar.endEditing()
        } else if openingTab != nil {
            stashReopenableStateOnOpener()
            delegate?.tabDidRequestCloseOnBack(self)
        } else if let url {
            load(url: url)
        }
        return true
    }

    /// Records the closed tab's URL on the opener so its forward button can re-open it.
    private func stashReopenableStateOnOpener() {
        guard let openingTab else { return }
        openingTab.reopenableClosedTabURL = webView.url
    }

    func goForward() {
        freezeMonitor.didAttemptNavigation()
        replaceWebExtensionNavigationWait()
        sitePermissionsState.cancelContentBlockingWaits()
        addressBarURLFilter.beginUserNavigation()
        dismissJSAlertIfNeeded()

        // Clear navigation error when going forward
        lastError = nil

        if webView.goForward() != nil {
            reopenableClosedTabURL = nil
            duckPlayerNavigationHandler.handleGoForward(webView: webView)
            chromeDelegate?.omniBar.endEditing()
        } else if let reopenableClosedTabURL {
            self.reopenableClosedTabURL = nil
            delegate?.tab(self, didRequestReopenClosedTabAt: reopenableClosedTabURL)
            chromeDelegate?.omniBar.endEditing()
        }
    }
    
    private func showError(message: String) {
        setNativeErrorPageVisible(true)
        setErrorInfoImage()
        errorHeader.text = defaultErrorHeaderText
        errorMessage.text = formattedErrorMessage(message)
        errorActionButton.isHidden = true
        errorReportBrokenSiteButton.isHidden = true
        errorReloadWithoutProtectionsButton.isHidden = true
        applyErrorPageStyle(offersReloadWithoutProtections: false)
        actionableErrorPage = nil
        error.layoutIfNeeded()
    }

    private func formattedErrorMessage(_ message: String) -> String {
        // The English NSURLErrorCannotFindHost description wraps awkwardly; break it after
        // "hostname" so it reads as two balanced lines.
        return message.replacingOccurrences(
            of: "A server with the specified hostname could not be found",
            with: "A server with the specified hostname\ncould not be found"
        )
    }

    private func hideErrorMessage() {
        setNativeErrorPageVisible(false)
        setErrorInfoImage()
        errorHeader.text = defaultErrorHeaderText
        errorActionButton.isHidden = true
        errorReportBrokenSiteButton.isHidden = true
        errorReloadWithoutProtectionsButton.isHidden = true
        applyErrorPageStyle(offersReloadWithoutProtections: false)
        actionableErrorPage = nil
    }

    private func showOfflineGameButton() {
        actionableErrorPage = .offlineGame
        errorReportBrokenSiteButton.setTitle(UserText.offlineGamesPlayButton, for: .normal)
        errorReportBrokenSiteButton.isHidden = false
        error.layoutIfNeeded()
    }

    private func showSafariRedirectLoopError(for url: URL) {
        actionableErrorPage = .safariRedirectLoop(url)
        setNativeErrorPageVisible(true)
        setErrorInfoImage(resource: .shieldAlert96)
        errorHeader.text = UserText.generalPageProblemTitle
        errorMessage.text = UserText.generalPageProblemMessage
        errorActionButton.setTitle(UserText.generalPageProblemOpenInBrowserButton, for: .normal)
        errorActionButton.isHidden = false
        errorReportBrokenSiteButton.setTitle(UserText.actionReportBrokenSite, for: .normal)
        errorReportBrokenSiteButton.isHidden = false
        errorReloadWithoutProtectionsButton.isHidden = true
        applyErrorPageStyle(offersReloadWithoutProtections: false)
        error.layoutIfNeeded()
        webpageDidFailToLoad()
    }

    func showTabTerminationErrorPage(recovery: TerminationReloadMonitor.Recovery, termination: TerminationReloadMonitor.Termination) {
        actionableErrorPage = .tabTermination(recovery: recovery, termination: termination)
        setNativeErrorPageVisible(true)
        let offersReloadWithoutProtections = shouldOfferReloadWithoutProtections
        setErrorInfoImage(resource: offersReloadWithoutProtections ? .pageCrash128 : .webAlert128, size: Constants.ErrorPage.tabTerminationImageSize)
        applyErrorPageStyle(offersReloadWithoutProtections: offersReloadWithoutProtections)
        if offersReloadWithoutProtections {
            errorHeader.attributedText = errorPageText(UserText.tabTerminationErrorPageKeepsCrashingTitle, font: errorHeader.font,
                                                     lineHeight: Constants.ErrorPage.KeepsCrashing.headerLineHeight,
                                                     kern: Constants.ErrorPage.KeepsCrashing.headerKern)
            errorMessage.attributedText = errorPageText(reloadWithoutProtectionsMessage, font: Constants.ErrorPage.KeepsCrashing.messageFont,
                                                      lineHeight: Constants.ErrorPage.KeepsCrashing.messageLineHeight)
        } else {
            errorHeader.text = UserText.tabTerminationErrorPageTitle
            errorMessage.text = UserText.tabTerminationErrorPageMessage
        }
        errorActionButton.setTitle(UserText.tabTerminationErrorPageReloadButton, for: .normal)
        errorActionButton.isHidden = offersReloadWithoutProtections
        let feedbackTitle = offersReloadWithoutProtections ? UserText.tabTerminationErrorPageShareFeedbackButton : UserText.tabTerminationErrorPageSendFeedbackButton
        errorReportBrokenSiteButton.setTitle(feedbackTitle, for: .normal)
        errorReportBrokenSiteButton.isHidden = false
        errorReloadWithoutProtectionsButton.setTitle(UserText.tabTerminationErrorPageReloadPageButton, for: .normal)
        errorReloadWithoutProtectionsButton.isHidden = !offersReloadWithoutProtections
        error.layoutIfNeeded()
        hideProgressIndicator()
        webpageDidFailToLoad(preservePrivacyInfo: true)
        let isReducedReloadOn = featureFlagger.isFeatureOn(.tabTerminationReducedReload)
        let blankFrameOptimizations = BlankFrameOptimizationsCohort(featureFlagger: featureFlagger)
        tabTerminationErrorPageInstrumentation.errorPageShown(reducedReload: isReducedReloadOn,
                                                              blankFrameOptimizations: blankFrameOptimizations,
                                                              lastReload: terminationReloadMonitor.takeLastReload())
    }

    /// Says tracker blocking stays on only where our protections are on.
    private var reloadWithoutProtectionsMessage: String {
        let message = UserText.tabTerminationErrorPageTryReloadingMessage
        guard privacyConfigurationManager.privacyConfig.isProtected(domain: url?.host) else { return message }
        return message + " " + UserText.tabTerminationErrorPageTrackerBlockingWillStayOn
    }

    /// Users with the reduced reload get the Reload Page reload, whether or not our protections are on for the site:
    /// other user scripts run in subframes either way. Not offered again for a page that already crashed with user scripts
    /// in the main frame only.
    private var shouldOfferReloadWithoutProtections: Bool {
        featureFlagger.isFeatureOn(.tabTerminationReducedReload) && userScriptScope.canOfferMainFrameOnly
    }

    private func setNativeErrorPageVisible(_ isVisible: Bool) {
        webView.isHidden = isVisible
        error.isHidden = !isVisible
        pullToRefreshViewAdapter?.setNativeErrorPageVisible(isVisible)
    }

    private func setErrorInfoImage(resource: ImageResource = .daxAccident,
                                   size: CGSize = CGSize(width: 296, height: 188)) {
        errorInfoImage.image = UIImage(resource: resource)
        errorInfoImageWidthConstraint.constant = size.width
        errorInfoImageHeightConstraint.constant = size.height
        errorInfoImage.isHidden = false
    }

    private func isDuckDuckGoUrl() -> Bool {
        guard let url = url else { return false }
        return url.isDuckDuckGo
    }

    var jsAlertView: JSAlertView!

    private func addTextZoomObserver() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(onTextZoomChange),
                                               name: AppUserDefaults.Notifications.textZoomChange,
                                               object: nil)
    }

    private func subscribeToEmailProtectionSignOutNotification() {
        emailProtectionSignOutCancellable = NotificationCenter.default.publisher(for: .emailDidSignOut)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.onDuckDuckGoEmailSignOut(notification)
            }
    }

    @objc func onTextZoomChange() {
        textZoomCoordinator.onTextZoomChange(applyToWebView: webView)
    }

    @objc func onDuckDuckGoEmailSignOut(_ notification: Notification) {
        guard let url = webView.url else { return }
        if url.isDuckDuckGoEmailProtection {
            webView.evaluateJavaScript("window.postMessage({ emailProtectionSignedOut: true }, window.origin);")
        }
    }

    private func resetNavigationBar() {
        chromeDelegate?.setNavigationBarHidden(false)
    }

    @IBAction func onBottomOfScreenTapped(_ sender: UITapGestureRecognizer) {
        chromeDelegate?.recordToolbarRevealBottomTap(from: self)
        showBars()
    }

    private func showBars(animated: Bool = true) {
        // resetBars syncs BarsAnimator's state; setBarsHidden alone leaves it stale and the chrome can stick hidden.
        chromeDelegate?.resetBars(animated: animated)
    }

    var canRequestHideToolbar: Bool {
        devicePlatform.isIphone && featureFlagger.isFeatureOn(.hideToolbarsMenuItem)
            && url != nil && !isAITab && !isLoading && !isError
            && !specialErrorPageNavigationHandler.isSpecialErrorPageVisible
            && chromeDelegate?.canHideBars != false
            && chromeDelegate?.isChromeScrollInteractionDisabled != true
    }

    func toolbarMenuTipDidPresent() {
        showsHideToolbarMenuDot = true
        delegate?.tabDidPresentToolbarMenuTip(self)
    }

    func clearToolbarMenuTip() {
        let hadDot = showsHideToolbarMenuDot
        showsHideToolbarMenuDot = false
        delegate?.tabDidInvalidateToolbarMenuTip(self, hadDot: hadDot)
    }

    func makeHideToolbarAction(onSuccess: (() -> Void)? = nil) -> (() -> Void)? {
        guard canRequestHideToolbar else { return nil }
        return { [weak self] in
            guard let self, self.canRequestHideToolbar, self.delegate?.tabDidRequestHideToolbar(self) == true else { return }
            onSuccess?()
        }
    }

    private func hideBars(animated: Bool = true) {
        chromeDelegate?.setBarsHidden(true, animated: animated, customAnimationDuration: nil)
    }

    func showPrivacyDashboard() {
        PixelKit.fire(Pixel.Event.privacyDashboardOpened, options: .parameters(featureDiscovery.addToParams([:], forFeature: .privacyDashboard)))
        let webExtManager = webExtensionManagerProvider()
        let controller = PrivacyDashboardViewController(
            privacyInfo: privacyInfo,
            entryPoint: .dashboard,
            privacyConfigurationManager: privacyConfigurationManager,
            contentBlockingManager: ContentBlocking.shared.contentBlockingManager,
            breakageAdditionalInfo: makeBreakageAdditionalInfo(webExtensionManager: webExtManager))

        guard let chromeDelegate = chromeDelegate else { return }

        if UIDevice.current.userInterfaceIdiom == .pad {
            controller.preferredContentSize = .init(width: 375, height: 650)
            controller.modalPresentationStyle = .popover
        } else {
            controller.modalPresentationStyle = .formSheet
        }
        present(controller: controller, fromView: chromeDelegate.omniBar.barView.privacyIconView  ?? privacyDashboardAnchor)
        self.privacyDashboard = controller

        featureDiscovery.setWasUsedBefore(.privacyDashboard)
    }

    func setRefreshControlEnabled(_ isEnabled: Bool) {
        pullToRefreshViewAdapter?.setRefreshControlEnabled(isEnabled)
    }

    private var didGoBackForward: Bool = false {
        didSet {
            if didGoBackForward {
                dismissContextualOnboardingIfNeeded()
            }
        }
    }

    /// Kind of the navigation that will commit next, read when it started.
    private var committingNavigationKind: CPMNavigationKind = .other

    private var pendingNativeLoadURL: URL?

    private lazy var navigationPixelResponder = NavigationPixelNavigationResponder(
        isErrorPageReload: { [weak self] navigationAction in
            // Keyed on URL — not just `isSpecialErrorPageVisible` — so the "error page reload" gate
            // only catches reload-like `.other` navs the error page issues against the same URL, not a
            // user-typed URL (or back/forward) initiated from the error page, which targets a different
            // URL and represents a real navigation we want to measure.
            guard let self,
                  self.specialErrorPageNavigationHandler.isSpecialErrorPageVisible,
                  let failedURL = self.specialErrorPageNavigationHandler.failedURL else {
                return false
            }
            return navigationAction.request.url == failedURL
        },
        isLoadingErrorPage: { [weak self] navigationAction in
            // Keyed on URL — not just the flag — so an unrelated main-frame nav (back/forward, URL bar)
            // initiated while the simulated error-page request is in flight isn't also dropped. The
            // simulated request always uses `failedURL` (set alongside `isSpecialErrorPageRequest`).
            guard let self,
                  self.specialErrorPageNavigationHandler.isSpecialErrorPageRequest,
                  let failedURL = self.specialErrorPageNavigationHandler.failedURL else {
                return false
            }
            return navigationAction.request.url == failedURL
        }
    )

    private func resetDashboardInfo() {
        if let url = url {
            if didGoBackForward, let privacyInfo = previousPrivacyInfosByURL[url] {
                // The cache is per URL, while the user scripts a page runs belong to its history entry.
                if let host = url.host {
                    privacyInfo.update(protectionStatus: makeProtectionStatus(for: host))
                }
                self.privacyInfo = privacyInfo
                didGoBackForward = false
            } else {
                privacyInfo = makePrivacyInfo(url: url, shouldCheckServerTrust: true)
            }
        } else {
            privacyInfo = nil
        }
        onPrivacyInfoChanged()
    }
    
    public func makePrivacyInfo(url: URL, shouldCheckServerTrust: Bool = false) -> PrivacyInfo? {
        guard let host = url.host else { return nil }

        let entity = ContentBlocking.shared.trackerDataManager.trackerData.findParentEntityOrFallback(forHost: host)

        let privacyInfo = PrivacyInfo(url: url,
                                      parentEntity: entity,
                                      protectionStatus: makeProtectionStatus(for: host),
                                      malicousSiteThreatKind: specialErrorPageNavigationHandler.currentThreatKind,
                                      shouldCheckServerTrust: shouldCheckServerTrust,
                                      allActiveContentScopeExperiments: contentScopeExperimentsManager.allActiveContentScopeExperiments)
        privacyInfo.cookieConsentManaged = CookieConsentInfo.initialCPMDiagnostics
        let isCertificateInvalid = certificateTrustEvaluator
            .evaluateCertificateTrust(trust: webView.serverTrust)
            .map { !$0 }
        let serverTrustEvaluation = ServerTrustEvaluation(securityTrust: webView.serverTrust, isCertificateInvalid: isCertificateInvalid)
        privacyInfo.serverTrustEvaluation = serverTrustEvaluation
        privacyInfo.isSpecialErrorPageVisible = specialErrorPageNavigationHandler.isSpecialErrorPageVisible

        previousPrivacyInfosByURL[url] = privacyInfo
        
        return privacyInfo
    }

    func makeProtectionStatus(for host: String) -> ProtectionStatus {
        let config = privacyConfigurationManager.privacyConfig
        
        let isTempUnprotected = config.isTempUnprotected(domain: host)
        let isAllowlisted = config.isUserUnprotected(domain: host)
        
        var enabledFeatures: [String] = []
        
        if !config.isInExceptionList(domain: host, forFeature: .contentBlocking) {
            enabledFeatures.append(PrivacyFeature.contentBlocking.rawValue)
        }
        
        return ProtectionStatus(unprotectedTemporary: isTempUnprotected,
                                enabledFeatures: enabledFeatures,
                                allowlisted: isAllowlisted,
                                denylisted: false,
                                userScriptsMainFrameOnly: userScriptScope.isMainFrameOnly)
    }
 
    private func onPrivacyInfoChanged() {
        delegate?.tab(self, didChangePrivacyInfo: privacyInfo)
        privacyDashboard?.updatePrivacyInfo(privacyInfo)
    }
    
    func didLaunchBrowsingMenu() {
        daxDialogsManager.resumeRegularFlow()
    }

    private func openExternally(url: URL) {
        self.url = webView.url
        delegate?.tabLoadingStateDidChange(tab: self)
        UIApplication.shared.open(url) { opened in
            if !opened {
                let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
                ActionMessageView.present(message: UserText.failedToOpenExternally,
                                          presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom))
            }

            // just showing a blank tab at this point, so close it
            if self.webView.url == nil {
                self.delegate?.tabDidRequestClose(self)
            }
        }
    }
    
    func presentOpenInExternalAppAlert(url: URL) {
        if safariRedirectHandler.isAfterSuppressedXSafariRedirect(for: url) { return }

        let title = UserText.customUrlSchemeTitle
        let message = UserText.customUrlSchemeMessage
        let open = UserText.customUrlSchemeOpen
        let dontOpen = UserText.customUrlSchemeDontOpen

        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: dontOpen, style: .cancel, handler: { _ in
            if self.webView.url == nil {
                self.delegate?.tabDidRequestClose(self)
            } else {
                self.url = self.webView.url
            }
        }))
        alert.addAction(UIAlertAction(title: open, style: .destructive, handler: { _ in
            self.openExternally(url: url)
        }))
        delegate?.tab(self, didRequestPresentingAlert: alert)
    }

    func dismiss() {
        // A tab closed mid-snapshot would otherwise leave its web view running behind the current tab.
        returnWebViewLentForPreview()
        browserToolsWillLeaveScreen()
        closeDelegateSessionFindInPage()
        setSitePermissionsGeolocationActive(false)
        privacyDashboard?.dismiss(animated: true)
        progressWorker.progressBar = nil
        chromeDelegate?.omniBar.cancelAllAnimations()
        cancelTrackerNetworksAnimation()
        willMove(toParent: nil)
        removeFromParent()
        view.removeFromSuperview()
    }

    private func pinWebViewToContainer() {
        webView.translatesAutoresizingMaskIntoConstraints = false

        // Retained so the fullscreen round-trip re-activates the same objects, preserving constants.
        // Rebuilt when a different web view is attached.
        if webViewLayoutConstraints.first?.firstItem !== webView {
            let topConstraint = webView.topAnchor.constraint(equalTo: webViewContainer.topAnchor)
            let bottomConstraint = webView.bottomAnchor.constraint(equalTo: webViewContainer.bottomAnchor)
            webViewTopAnchorConstraint = topConstraint
            webViewBottomAnchorConstraint = bottomConstraint
            webViewLayoutConstraints = [
                topConstraint,
                webView.leadingAnchor.constraint(equalTo: webViewContainer.leadingAnchor),
                bottomConstraint,
                webView.trailingAnchor.constraint(equalTo: webViewContainer.trailingAnchor)
            ]
        }

        NSLayoutConstraint.activate(webViewLayoutConstraints)
    }

    private func observeFullscreenStateForLayoutRestoration() {
        guard #available(iOS 16.0, *) else { return }
        fullscreenStateObserver = webView.observe(\.fullscreenState) { [weak self] webView, _ in
            self?.handleFullscreenStateChange(webView.fullscreenState)
        }
    }

    @available(iOS 16.0, *)
    private func handleFullscreenStateChange(_ state: WKWebView.FullscreenState) {
        switch state {
        case .enteringFullscreen:
            chromeDelegate?.interruptToolbarRevealAttempt(from: self)
            handOverWebViewLayoutToWebKit()
        case .notInFullscreen:
            restoreWebViewLayoutAfterFullscreen()
        default:
            break
        }
    }

    /// WebKit sizes the web view by setting its frame while it owns it in the fullscreen window.
    /// Auto Layout would zero that frame back out, leaving the fullscreen surface blank.
    private func handOverWebViewLayoutToWebKit() {
        (webView as? WebView)?.floatingChromeInsets = nil
        NSLayoutConstraint.deactivate(webViewLayoutConstraints)
        webView.translatesAutoresizingMaskIntoConstraints = true
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        // Seed only when the hand-over zeroed the frame, so a repeat transition cannot shrink content
        // WebKit has already sized.
        if webView.frame.isEmpty, let host = webView.superview {
            webView.frame = onScreenWebViewRect(in: host)
        }

        suspendWebViewHostedChrome()
        applyFullscreenWebViewBackground()
    }

    /// These are subviews of the web view, so WebKit carries them into the fullscreen window: the border
    /// would draw over the video, and a pull-down could reload the page behind it.
    private func suspendWebViewHostedChrome() {
        borderView.isHidden = true
        pullToRefreshViewAdapter?.setPullSuspended(true)
    }

    /// WebKit insets the fullscreen page by the safe area and the web view's background fills the gap,
    /// so the light theme color would frame the video. Black matches Safari.
    private func applyFullscreenWebViewBackground() {
        if webViewBackgroundsBeforeFullscreen == nil {
            webViewBackgroundsBeforeFullscreen = (webView.backgroundColor, webView.scrollView.backgroundColor)
        }
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
    }

    private func restoreWebViewBackgroundAfterFullscreen() {
        guard let previous = webViewBackgroundsBeforeFullscreen else { return }
        webView.backgroundColor = previous.webView
        webView.scrollView.backgroundColor = previous.scrollView
        webViewBackgroundsBeforeFullscreen = nil
    }

    /// Leaving the container zeroes the frame. Seeding the rect it occupied on screen keeps the already
    /// painted content valid, so WebKit animates to fullscreen instead of re-rendering from blank.
    private func onScreenWebViewRect(in host: UIView) -> CGRect {
        var rect = webViewContainer.bounds
        let topOffset = webViewTopAnchorConstraint?.constant ?? 0
        rect.origin.y += topOffset
        rect.size.height += (webViewBottomAnchorConstraint?.constant ?? 0) - topOffset
        return webViewContainer.convert(rect, to: host)
    }

    private func restoreWebViewLayoutAfterFullscreen() {
        webViewContainer.addSubview(webView)
        pinWebViewToContainer()
        webViewContainer.layoutIfNeeded()

        restoreWebViewBackgroundAfterFullscreen()
        updateBorderViewForFloatingUIIfNeeded()
        pullToRefreshViewAdapter?.setPullSuspended(false)
        // Entering fullscreen cleared the viewport sizes override; restore it without waiting for the next scroll.
        applyWebViewLayout(for: chromeDelegate?.currentBarsVisibility ?? lastAppliedBarsVisibilityPercent, forceFloatingUIInsets: true)
    }

    private func removeObservers() {
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress))
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.url))
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.canGoForward))
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.canGoBack))
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.title))
        webView.removeObserver(self, forKeyPath: #keyPath(WKWebView.isLoading))
        fullscreenStateObserver = nil
    }

    public func makeBreakageAdditionalInfo(webExtensionManager: WebExtensionManaging? = nil) -> PrivacyDashboardViewController.BreakageAdditionalInfo? {

        guard let currentURL = url else {
            return nil
        }

        var loadedWebExtensions: String?
        var adBlockingScriptletsVersion: String?
        var cpmExtensionLoaded = false
        if #available(iOS 18.4, *), let webExtensionManager {
            loadedWebExtensions = webExtensionManager.loadedWebExtensionsString()
            adBlockingScriptletsVersion = webExtensionManager.adBlockingScriptletsVersion()
            cpmExtensionLoaded = webExtensionManager.isAutoconsentExtensionLoaded
        }

        return PrivacyDashboardViewController.BreakageAdditionalInfo(currentURL: currentURL,
                                                                     httpsForced: httpsForced,
                                                                     ampURLString: linkProtection.lastAMPURLString ?? "",
                                                                     urlParametersRemoved: linkProtection.urlParametersRemoved,
                                                                     isDesktop: tabModel.isDesktop,
                                                                     error: lastError,
                                                                     httpStatusCode: lastHttpStatusCode,
                                                                     openerContext: inferredOpenerContext,
                                                                     vpnOn: netPConnected,
                                                                     userRefreshCount: refreshCountSinceLoad,
                                                                     breakageReportingSubfeature: breakageReportingSubfeature,
                                                                     isForceDarkModeEnabled: darkReaderFeatureSettings.isForceDarkModeEnabled,
                                                                     autoplayBlockingMode: autoplaySettings.currentAutoplayBlockingMode.rawValue,
                                                                     isAfterSuppressedXSafariRedirect: safariRedirectHandler.isAfterSuppressedXSafariRedirect(for: currentURL),
                                                                     isAfterTabTermination: isAfterTabTermination,
                                                                     isBlankFrameOptimized: userScriptsDependencies.isBlankFrameOptimizationEnabled,
                                                                     loadedWebExtensions: loadedWebExtensions,
                                                                     adBlockingExtensionScriptletsVersion: adBlockingScriptletsVersion,
                                                                     cpmExtensionLoaded: cpmExtensionLoaded,
                                                                     pageSignals: pageSignalsMonitor.pageSignals)
    }

    public func print() {
        let printFormatter = webView.viewPrintFormatter()

        let printInfo = UIPrintInfo(dictionary: nil)
        printInfo.jobName = Bundle.main.infoDictionary!["CFBundleName"] as? String ?? "DuckDuckGo"
        printInfo.outputType = .general
        
        let printController = UIPrintInteractionController.shared
        printController.printInfo = printInfo
        printController.printFormatter = printFormatter
        printController.present(animated: true, completionHandler: nil)
    }
    
    func onCopyAction(forUrl url: URL) {
        let url = url.urlForCopyLinkAction
        let copyText: String
        if url.isDuckDuckGo {
            let cleanURL = url.removingInternalSearchParameters()
            copyText = cleanURL.absoluteString
        } else {
            copyText = url.absoluteString
        }
        
        onCopyAction(for: copyText)
    }
    
    func onCopyAction(for text: String) {
        UIPasteboard.general.string = text
    }

    func stopLoading() {
        firstPaintCover.cancel()
        cancelPendingAIChatTabAttachmentPrompt()
        cancelWebExtensionNavigationWait()
        sitePermissionsState.cancelContentBlockingWaits()
        safariRedirectHandler.reset()
        webView.stopLoading()
        wasLoadingStoppedExternally = true

        hideProgressIndicator()
        delegate?.tabLoadingStateDidChange(tab: self)
    }

    private func cleanUpBeforeClosing() {
        let job = { [weak webView, userContentController] in
            userContentController.cleanUpBeforeClosing()

            webView?.assertObjectDeallocated(after: 4.0)
        }
        guard Thread.isMainThread else {
            DispatchQueue.main.async(execute: job)
            return
        }
        job()
    }

    deinit {
        Task { @MainActor [pageTranslationSession] in pageTranslationSession?.cancel() }
        let browserToolsScript = userScripts?.aiChatUserScript
        Task { @MainActor in browserToolsScript?.detachBrowserTools() }
        delegateSessionFindInPage?.done()
        webExtensionNavigationTask?.cancel()
        // Backstop for a removal path that never reached the extension coordinator's close call: the tab is gone,
        // so its wait for the extension ends.
        if #available(iOS 18.4, *) {
            DispatchQueue.main.asyncOrNow { [webExtensionManagerProvider, id = tabModel.uid] in
                webExtensionManagerProvider()?.cpmMessagingHealthMonitor.handle(.tabClosed(tabIdentifier: id))
            }
        }
        // Tab removal closes synchronously; this also covers controllers released outside the tab cache.
        Task { @MainActor [sitePermissionsState, freezeMonitor, rulesCompilationMonitor, navigationSetupWaitID] in
            rulesCompilationMonitor.finish(navigationSetupWaitID, outcome: .tabClosed)
            sitePermissionsState.close()
            freezeMonitor.end(.closed)
        }
        eventHub.onTabClosed(tabID: eventHubTabID)
        removeObservers()
        temporaryDownloadForPreviewedFile?.cancel()
        cleanUpBeforeClosing()
    }

    let initialAIChatPromptSession = AIChatInitialPromptSession()

    var isProtectedFromCacheEviction: Bool {
        initialAIChatPromptSession.isProtectedFromCacheEviction
    }

    func prepareInitialAIChatPrompt(_ prompt: AIChatNativePrompt, request: MultiTabAttachmentRequest,
                                    completion: @escaping (AIChatInitialPromptDelivery?) -> Void) {
        initialAIChatPromptSession.prepare(prompt, request: request, completion: completion)
    }

    func setInitialAIChatTabAttachmentPrompt(_ delivery: AIChatInitialPromptDelivery) {
        userScripts?.aiChatUserScript.cancelPendingTabContextSubmission()
        initialAIChatPromptSession.install(delivery)
    }

    func cancelPendingAIChatTabAttachmentPrompt() {
        initialAIChatPromptSession.cancel()
        userScripts?.aiChatUserScript.cancelPendingTabContextSubmission()
    }

    private var cancellables = Set<AnyCancellable>()
}

// MARK: - LoginFormDetectionDelegate
extension TabViewController: LoginFormDetectionDelegate {
    
    func loginFormDetectionUserScriptDetectedLoginForm(_ script: LoginFormDetectionUserScript) {
        detectedLoginURL = webView.url
    }
    
}

// The translation's progress shows in the translation banner; a swiped-away banner stays away.
extension TabViewController: PageTranslationProgress {

    func translationDidProgress(_ progress: PageTranslationSession.Progress) {
        translationBannerPresenter.update(TranslationBannerState(progress))
    }

    /// The check for a whole page; a failure or an empty page just closes the banner.
    func translationDidFinish() {
        if let finished = TranslationBannerState.finished(pageTranslationState) {
            translationBannerPresenter.update(finished)
        } else {
            translationBannerPresenter.dismiss(animated: true)
        }
    }

    func translationStateDidChange(_ state: PageTranslationSession.State) {
        if state == .partiallyTranslated || state == .fullyTranslated {
            pageTranslationInstrumentation?.fire(.translated)   // PixelKit sends it once per install
        }
        rememberTranslatedPage(state)
        delegate?.tabDidChangePageTranslationState(self)
    }

    /// Only on the tab the user is looking at; Retry is offered for this page only.
    func translationDidFail(_ failure: PageTranslationFailure) {
        guard view.window != nil else { return }
        let addressBarBottom = appSettings.currentAddressBarPosition.isBottom
        let location = ActionMessageView.PresentationLocation.withBottomBar(andAddressBarBottom: addressBarBottom)
        let message: String
        switch failure {
        case .offline:
            message = UserText.translationErrorOffline
        case .notEnoughStorage:
            message = UserText.translationErrorNotEnoughStorage
        case .translationFailed:
            message = UserText.translationErrorTranslationFailed
        case .downloadFailed:
            let pageLoad = pageLoads
            ActionMessageView.present(message: UserText.translationErrorDownloadFailed,
                                      actionTitle: UserText.translationErrorRetry,
                                      presentationLocation: location,
                                      onAction: { [weak self] in
                guard let self, pageLoads == pageLoad, let offer = pageTranslationOffer?.offer else { return }
                // The download was already agreed to, so it doesn't ask again.
                startTranslation(offer, downloading: true, entry: .retry)
            })
            return
        }
        ActionMessageView.present(message: message, presentationLocation: location)
    }
}

// MARK: - WKNavigationDelegate
extension TabViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView,
                 didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {

        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest:
            guard !isBackgroundLinkAttachment else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            performHTTPAuthentication(protectionSpace: challenge.protectionSpace, completionHandler: completionHandler)

        case NSURLAuthenticationMethodServerTrust:
            // Handle SSL challenge and present Special Error page if issues with SSL certificates are detected
            specialErrorPageNavigationHandler.handleWebView(webView, didReceive: challenge, completionHandler: completionHandler)

        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func performHTTPAuthentication(protectionSpace: URLProtectionSpace,
                                   completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if let urlProvidedBasicAuthCredential,
           urlProvidedBasicAuthCredential.url.matches(protectionSpace) {

            completionHandler(.useCredential, urlProvidedBasicAuthCredential.credential)
            self.urlProvidedBasicAuthCredential = nil
            return
        }

        // Update the address bar instantly when page presents a dialog to prevent spoofing attacks
        // https://app.asana.com/0/414709148257752/1208060693227754/f
        self.url = webView.url
        let isHttps = protectionSpace.protocol == "https"
        let alert = BasicAuthenticationAlert(host: protectionSpace.host,
                                             isEncrypted: isHttps,
                                             logInCompletion: { (login, password) in
            completionHandler(.useCredential, URLCredential(user: login, password: password, persistence: .forSession))
        }, cancelCompletion: {
            completionHandler(.rejectProtectionSpace, nil)
        })

        delegate?.tab(self, didRequestPresentingAlert: alert)
    }

    // Private WebKit callback (also used on macOS via DistributedNavigationDelegate).
    @objc(_webView:renderingProgressDidChange:)
    public func webView(_ webView: WKWebView, renderingProgressDidChange progressEvents: UInt) {
        guard webView === self.webView else { return }
        firstPaintCover.renderingProgressDidChange(progressEvents)
    }

    /// Called for `pushState`, `replaceState` and anchor navigations: the new history item keeps the reduced user script scope.
    @objc(_webView:navigation:didSameDocumentNavigation:)
    public func webView(_ webView: WKWebView, navigation: WKNavigation?, didSameDocumentNavigation navigationType: Int) {
        guard webView === self.webView else { return }
        userScriptScope.sameDocumentNavigated(item: webView.backForwardList.currentItem)
    }

    /// Called when the page schedules a `location` change, `location.reload()` or a meta refresh: a same-site one keeps the reduced user script scope.
    @objc(_webView:willPerformClientRedirectToURL:delay:)
    public func webView(_ webView: WKWebView, willPerformClientRedirectTo url: URL, delay: TimeInterval) {
        guard webView === self.webView else { return }
        userScriptScope.clientRedirectScheduled(to: url, from: webView.url)
    }

    /// Called when the scheduled navigation is dropped, declined or committed: stops keeping the reduced user script scope for it.
    @objc(_webViewDidCancelClientRedirect:)
    public func webViewDidCancelClientRedirect(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        userScriptScope.clientRedirectCancelled()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === self.webView {
            userScriptScope.navigationCommitted(item: webView.backForwardList.currentItem)
            userScripts?.aiChatUserScript.browserToolsDocumentDidCommit()
            browserToolsService?.ownerDidNavigate(tabID: tabModel.uid, url: webView.url)
            firstPaintCover.didCommit(navigation)
            signpostSearchCommit(url: webView.url)
            pageTranslationBridge?.documentDidChange()
            // The old page's translation may still be running; the new page gets its own session.
            cancelPageTranslation()
        }
        pageSignalsDidCommitNavigation(to: webView.url)
        pendingNativeLoadURL = nil
        sitePermissionsDidCommit(webView, navigation: navigation)
        userScripts?.selectionFrameScript.reset()
        // C-S-S may not run on the new page, so clear the previous page's lock.
        userScripts?.browserUiLockSubfeature.reset()
        tabModel.clearPendingSessionRestoration()

        if let url = webView.url {
            if #available(iOS 18.4, *), let webExtensionManager = webExtensionManagerProvider() {
                let event = Self.cpmCommitEvent(tabIdentifier: tabModel.uid,
                                                url: url,
                                                isLinkPreview: isLinkPreview,
                                                isErrorPage: specialErrorPageNavigationHandler.isSpecialErrorPageRequest,
                                                committingNavigationKind: committingNavigationKind,
                                                extensionIsLoaded: webExtensionManager.isAutoconsentExtensionLoaded)
                if let event { webExtensionManager.cpmMessagingHealthMonitor.handle(event) }
            }
            let finalURL = duckPlayerNavigationHandler.getDuckURLFor(url)
            if !isBackgroundLinkAttachment {
                viewModel.captureWebviewDidCommit(finalURL)
            }
            instrumentation.willLoad(url: url)
        }

        addressBarURLFilter.commitNavigation(for: webView.url)

        // Before `url = webView.url` — its didSet rewrites `tabModel.link`, poisoning the lazy seed.
        let committedChatID = webView.url?.duckAIChatID
        duckAIPromptAttribution.pageDidCommit(isDuckAI: webView.url?.isDuckAIURL == true,
                                              entrySource: tabModel.takeDuckAIEntrySourceForPageLoad())
        let didChangeDuckAIChat = committedChatID != lastCommittedDuckAIChatID
        lastCommittedDuckAIChatID = committedChatID

        url = webView.url
        if webView === self.webView {
            updateImageLongPressMenu(documentChanged: true)
        }

        // Before any of the new page's scripts run: its load messages can arrive after its first promo report.
        userScripts?.aiChatUserScript.isAIChatPromoVisible = nil
        userScripts?.aiChatUserScript.aiChatStatusOnPage = nil

        if isAITab {
            delegate?.tab(self, didCommitDuckAINavigationChangingChat: didChangeDuckAIChat)
        }
        onWebpageDidStartLoading(httpsForced: httpsUpgradeTracker.isHTTPSForced(committedURL: webView.url))
        textZoomCoordinator.onNavigationCommitted(applyToWebView: webView)
        
        // Check cache for instant logo display during back navigation
        checkDaxEasterEggCacheIfDuckDuckGoSearch(webView)

    }

    private func onWebpageDidStartLoading(httpsForced: Bool) {
        Logger.general.debug("webpageLoading started")

        // Only fire when on the same page that the without trackers Dax Dialog was shown
        self.fireWoFollowUp = false

        self.httpsForced = httpsForced

        resetDashboardInfo()

        tabModel.link = link
        delegate?.tabLoadingStateDidChange(tab: self)

        delegate?.tabDidLoadPageForAppRatingPrompt(self)

        // The scene check comes first so eligibility is never consumed for a request we cannot make.
        if let scene = self.view.window?.windowScene,
           webView.url?.isDuckDuckGoSearch == true,
           delegate?.tabShouldRequestAppRatingPrompt(self) == true {
            SKStoreReviewController.requestReview(in: scene)
            delegate?.tabDidRequestAppRatingPrompt(self)
        }
        
        duckPlayerNavigationHandler.handleDidStartLoading(webView: webView)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if webView === self.webView, navigationResponse.isForMainFrame {
            let statusCode = (navigationResponse.response as? HTTPURLResponse)?.statusCode
            userScriptScope.mainFrameResponseReceived(replacesDocument: ![204, 205].contains(statusCode))
        }
        if #available(iOS 18.4, *), webView === self.webView, navigationResponse.isForMainFrame,
           let url = navigationResponse.response.url, url.isHttp || url.isHttps {
            // The Network process can change after action policy. Repair before document-start scripts run.
            webExtensionManagerProvider()?.recoverEmbeddedBackgroundAfterNetworkProcessReplacement()
        }
        if #available(iOS 18.4, *), webView === self.webView, navigationResponse.isForMainFrame {
            // The response tells a non-HTML document from a page; the kind is read at commit.
            committingNavigationKind = committingNavigationKind.resolved(forMimeType: navigationResponse.response.mimeType)
        }
        if webView === self.webView {
            captureSitePermissionsGeolocationPolicy(from: navigationResponse.response,
                                                     isForMainFrame: navigationResponse.isForMainFrame)
        }
        let httpResponse = navigationResponse.response as? HTTPURLResponse
        let didMarkAsInternal = internalUserDecider.markUserAsInternalIfNeeded(forUrl: webView.url, response: httpResponse)
        if didMarkAsInternal {
            PixelKit.fire(Pixel.Event.featureFlaggingInternalUserAuthenticated)
            NotificationCenter.default.post(Notification(name: AppUserDefaults.Notifications.didVerifyInternalUser))
        }

        // If the navigation has been handled by the special error page handler, cancel navigating to the new content as the special error page will be shown.
        if !specialErrorPageNavigationHandler.isSpecialErrorPageRequest, await specialErrorPageNavigationHandler.handleDecidePolicy(for: navigationResponse, webView: webView) {
            return .cancel
        } else {
            return await handleNavigationResponse(navigationResponse)
        }
    }

    /// `nil` when the `aiPageContextBlocklist` config is absent/malformed (kill-switch, fail-open).
    private func currentPageContextAttachabilityPolicy() -> PageContextAttachabilityPolicy? {
        let settings = privacyConfigurationManager.privacyConfig.settings(for: .pageContext)
        guard let blocklist = PageContextBlocklistSettings(blocklist: settings["aiPageContextBlocklist"]) else {
            return nil
        }
        return PageContextAttachabilityPolicy(settings: blocklist)
    }

    /// Detects the page's language once per page load and shows the translation banner when it applies.
    private func offerTranslationIfNeeded(in webView: WKWebView) {
        guard let provider = pageTranslationOfferProvider, provider.isEnabled,
              webView === self.webView, !isError,
              let url = webView.url,
              PageTranslationOfferProvider.isEligible(url),
              lastMainFramePageContextMIMEType(for: url) != "application/pdf" else {
            return
        }

        let pageLoad = pageLoads
        Task { [weak self, weak webView] in
            guard let webView else { return }
            // Detecting the language of translated text would offer the wrong translation.
            // A single-page site may have shown another page since; its content isn't translated.
            if let id = await webView.translatedPageID(), let self, pageLoads == pageLoad, let page = translatedPages[id], !Self.isOtherPage(url, than: page.offer.url) {
                restoreTranslatedPage(id: id, offer: page.offer, state: page.state)
                return
            }
            // Dropped if another page started loading while detecting; a URL change within the page, such as replaceState, keeps it.
            guard let pageOffer = await provider.offer(in: webView),
                  let self, pageLoads == pageLoad else { return }
            pageTranslationOffer = pageOffer
            let userSkipped = declinedTranslationSite != nil && translationSite(for: pageOffer.url) == declinedTranslationSite
            guard pageOffer.showsBanner, !userSkipped,
                  Self.showsTranslationBanner(at: pageOffer.url, reverted: revertedTranslationURL) else { return }
            // Some pages redirect right after loading; showing the banner at once would flash it.
            let delay = WebPageTranslationSettings(privacyConfigurationManager: privacyConfigurationManager).bannerDelayMilliseconds
            await WebPageTranslationSettings.waitForBannerDelay(milliseconds: delay)
            // Another page, or a translation started from the menu meanwhile, has its own banner.
            guard pageLoads == pageLoad, pageTranslationOffer == pageOffer, pageTranslationState == .idle else { return }
            showTranslationBanner(pageOffer.offer)
        }
    }

    /// One prompt at a time, and only on the tab the user is looking at.
    private func showTranslationBanner(_ offer: TranslationOffer) {
        guard delegate?.tabIsShowingOtherPrompt(self) != true, let addressBar = translationBannerAddressBar() else {
            return
        }
        // The banner keeps the offer until translatePage knows whether a download is needed: it then shows the
        // progress, or closes for the download sheet without flashing a progress state first.
        var isTranslating = false
        translationBannerPresenter.present(offer, in: self, nextTo: addressBar) { [weak self] in
            guard !isTranslating else { return }
            isTranslating = true
            self?.translatePage(offer, entry: .banner)
        }
        pageTranslationInstrumentation?.fire(.bannerShown)
    }

    /// Shows the translation's progress, in the banner already on screen or a new one. Unlike the offer, it shows over
    /// other prompts, since the user just asked for it.
    private func showTranslationProgress(_ offer: TranslationOffer, downloading: Bool) {
        let state: TranslationBannerState = downloading ? .downloading(0) : .translating(0)
        if translationBannerPresenter.isPresented {
            translationBannerPresenter.update(state)
        } else if let addressBar = translationBannerAddressBar() {
            translationBannerPresenter.present(offer, state: state, in: self, nextTo: addressBar)
        }
    }

    /// The address bar the banner sits next to, when this tab is on screen; also keeps the banner clear of the chrome.
    private func translationBannerAddressBar() -> UIView? {
        guard view.window != nil,
              let addressBar = chromeDelegate?.addressBarChromeView,
              addressBar.window === view.window else {
            return nil
        }
        if floatingUIManager.isFloatingUIEnabled, let chromeDelegate {
            translationBannerPresenter.chromeInsets = chromeDelegate.floatingWebViewObscuredInsets(for: 0)
        }
        return addressBar
    }

    /// One bridge per tab: rebuilt scripts (a config refresh, protections toggled) keep the page and its bundle, whose
    /// replies now reach the new scripts' broker, so the same bridge re-registers there and a request in flight carries on.
    private func installPageTranslationBridge(in userScripts: UserScripts) {
        let bridge = pageTranslationBridge ?? PageTranslationBridge(inject: { [weak self] in
            guard let self, let webView, let userScripts = self.userScripts else { return }
            _ = try await webView.evaluateJavaScript(try userScripts.pageTranslationSource(), in: nil, contentWorld: .defaultClient)
        })
        bridge.webView = webView
        userScripts.contentScopeUserScriptIsolated.registerSubfeature(delegate: bridge)
        pageTranslationBridge = bridge
    }

    /// Translates at once when the pair is installed or already downloading; otherwise asks first, since the user decides on the download.
    private func translatePage(_ offer: TranslationOffer, entry: WebPageTranslationPixel.Entry) {
        guard let pageTranslator else { return }
        declinedTranslationSite = nil
        hasSeenTranslationInMenu = false
        let pageLoad = pageLoads
        Task { [weak self] in
            let needsDownload = await pageTranslator.needsDownload(offer.pairID)
            // The page can navigate on its own while this waits, or while the sheet is up; the offer was for the page that showed it.
            guard let self, pageLoads == pageLoad else { return }
            guard needsDownload else {
                startTranslation(offer, downloading: false, entry: entry)
                return
            }
            // Closing the sheet without downloading leaves no banner behind.
            translationBannerPresenter.dismiss(animated: true)
            let sheet = TranslationDownloadSheet.makeController(for: offer) { [weak self] in
                guard let self, pageLoads == pageLoad else { return }
                self.startTranslation(offer, downloading: true, entry: entry)
            }
            present(sheet, animated: true)
            pageTranslationInstrumentation?.fire(.downloadSheetShown)
        }
    }

    var pageTranslationState: PageTranslationSession.State {
        pageTranslationSession?.state ?? restoredTranslationState ?? .idle
    }

    var isPageTranslated: Bool {
        pageTranslationState == .partiallyTranslated || pageTranslationState == .fullyTranslated
    }

    /// The menu's dots point at Show Original until the user has opened and closed the menu once on the translation.
    var showsTranslationMenuDot: Bool {
        isPageTranslated && !hasSeenTranslationInMenu
    }

    func browsingMenuDidClose() {
        if isPageTranslated {
            hasSeenTranslationInMenu = true
        }
        showsHideToolbarMenuDot = false
    }

    func translatePageFromMenu(_ offer: TranslationOffer) {
        translationBannerPresenter.dismiss(animated: true)
        translatePage(offer, entry: .menu)
    }

    /// Reloading is the only way back: the page's original text isn't kept.
    func showOriginalPage() {
        cancelPageTranslation()
        revertedTranslationURL = webView.url
        pageTranslationInstrumentation?.fire(.showOriginal)
        reload()
    }

    static func showsTranslationBanner(at url: URL, reverted: URL?) -> Bool {
        guard let reverted else {
            return true
        }
        return !isSamePage(url, as: reverted)
    }

    /// Pages share a site when they share a registrable domain, so `espn.es` and `www.espn.es` are one site.
    private func translationSite(for url: URL) -> String? {
        trackerAnimationDomain(for: url)
    }

    private func startTranslation(_ offer: TranslationOffer, downloading: Bool, entry: WebPageTranslationPixel.Entry) {
        guard let bridge = pageTranslationBridge, let pageTranslator else { return }
        pageTranslationInstrumentation?.fire(.translateStarted(entry: entry, pair: offer.pairID, downloaded: downloading))
        showTranslationProgress(offer, downloading: downloading)
        let settings = WebPageTranslationSettings(privacyConfigurationManager: privacyConfigurationManager)
        let instrumentation = pageTranslationInstrumentation
        let session = pageTranslationSession ?? PageTranslationSession(bridge: bridge,
                                                                       translator: pageTranslator,
                                                                       batchCharacterLimit: { settings.batchCharacterLimit },
                                                                       progress: self,
                                                                       report: { instrumentation?.report($0) })
        pageTranslationSession = session
        session.start(offer)
    }

    /// The same URL apart from its fragment.
    static func isSamePage(_ url: URL, as page: URL) -> Bool {
        func withoutFragment(_ url: URL) -> URL? {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.fragment = nil
            return components?.url
        }
        return withoutFragment(url) == withoutFragment(page)
    }

    /// Show Original reloads the page, so the reverted page is known by its URL rather than its load; any change
    /// other than an in-page link lets the banner come back.
    private func forgetRevertedTranslationIfLeavingPage(for newURL: URL) {
        if let revertedTranslationURL, !Self.isSamePage(newURL, as: revertedTranslationURL) {
            self.revertedTranslationURL = nil
        }
    }

    /// Going to another site lets the declined site's banner come back on the way back.
    private func forgetDeclinedTranslationIfLeavingSite(for newURL: URL) {
        if let declinedTranslationSite, translationSite(for: newURL) != declinedTranslationSite {
            self.declinedTranslationSite = nil
        }
    }

    /// Single-page sites show another page without loading one. The offer stays, for the same site, so the menu can
    /// translate the new content.
    /// Remove this once single-page sites are supported properly, with new content translated as it arrives.
    private func forgetTranslationIfLeavingPage(for newURL: URL) {
        guard let pageTranslationOffer, Self.isOtherPage(newURL, than: pageTranslationOffer.url) else { return }
        self.pageTranslationOffer = PageTranslationOffer(offer: pageTranslationOffer.offer, showsBanner: false, url: newURL)
        guard isPageTranslated else {
            forgetPageTranslation()
            return
        }
        // Some sites only change the path and keep the translated text. Once the new content has had time to show,
        // it's new only if it reads in the page's language again.
        let pageLoad = pageLoads
        Task { [weak self] in
            try? await Task.sleep(interval: Self.translatedContentCheckDelay)
            guard let self, pageLoads == pageLoad, isPageTranslated, let webView, webView.url?.path == newURL.path,
                  let language = await pageTranslationOfferProvider?.pageLanguage(in: webView),
                  pageLoads == pageLoad, pageTranslationOffer.offer.isSourceLanguage(language) else { return }
            forgetPageTranslation()
        }
    }

    /// How long a single-page site gets to show the new page's content before its language is checked.
    private static let translatedContentCheckDelay: TimeInterval = 0.5

    private func forgetPageTranslation() {
        cancelPageTranslation()
        translatedPageID = nil
    }

    /// Only a new path: sites also rewrite the query and fragment of the page on screen, e.g. with replaceState.
    static func isOtherPage(_ url: URL, than page: URL) -> Bool {
        url.path != page.path
    }

    private func cancelPageTranslation() {
        pageTranslationSession?.cancel()
        pageTranslationSession = nil
        translationBannerPresenter.dismiss(animated: false)
        if restoredTranslationState != nil {
            restoredTranslationState = nil
            delegate?.tabDidChangePageTranslationState(self)
        }
    }

    private func rememberTranslatedPage(_ state: PageTranslationSession.State) {
        guard state == .partiallyTranslated || state == .fullyTranslated, let pageTranslationOffer, let webView else { return }
        let id = translatedPageID ?? UUID().uuidString
        if translatedPageID == nil {
            translatedPageID = id
            webView.markTranslatedPage(id)
        }
        translatedPages[id] = (pageTranslationOffer, state)
    }

    private func restoreTranslatedPage(id: String, offer: PageTranslationOffer, state: PageTranslationSession.State) {
        translatedPageID = id
        pageTranslationOffer = offer
        restoredTranslationState = state
        delegate?.tabDidChangePageTranslationState(self)
    }

    /// `nil` unless the last observed main-frame response was for this URL.
    private func lastMainFramePageContextMIMEType(for url: URL) -> String? {
        lastMainFramePageContextResponse.flatMap { $0.url == url ? $0.mimeType : nil }
    }

    func isTopLevelImageDocument(at url: URL) -> Bool {
        !pageContextNavigationInProgress && webView?.url == url
            && lastMainFramePageContextMIMEType(for: url)?.lowercased().hasPrefix("image/") == true
    }

    private func handleNavigationResponse(_ navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let httpResponse = navigationResponse.response as? HTTPURLResponse
        captureSitePermissionsMediaPolicy(from: navigationResponse.response,
                                          isForMainFrame: navigationResponse.isForMainFrame)
        let mimeType = MIMEType(from: navigationResponse.response.mimeType, fileExtension: navigationResponse.response.url?.pathExtension)
        // Capture main-frame MIME for the page-context attachability gate.
        if navigationResponse.isForMainFrame, let responseURL = navigationResponse.response.url {
            lastMainFramePageContextResponse = (responseURL, navigationResponse.response.mimeType)
        }
        let urlSchemeType = navigationResponse.response.url.map { SchemeHandler.schemeType(for: $0) } ?? .unknown
        let urlNavigationalScheme = navigationResponse.response.url?.scheme.map { URL.NavigationalScheme(rawValue: $0) }

        let isSuccessfulResponse = httpResponse?.isSuccessfulResponse ?? false
        lastHttpStatusCode = httpResponse?.statusCode
        if isLinkAttachmentPreview, navigationResponse.isForMainFrame {
            failedLinkPreviewNavigationID = isSuccessfulResponse ? nil : pageContextNavigationID
        }

        if isBackgroundLinkAttachment {
            guard navigationResponse.canShowMIMEType, !shouldTriggerDownloadAction(for: navigationResponse),
                  !navigationResponse.isForMainFrame || isSuccessfulResponse else { return .cancel }
            return .allow
        }

        let shape = NavigationResponseRouter.ResponseShape(
            url: navigationResponse.response.url,
            mimeType: mimeType,
            canShowMIMEType: navigationResponse.canShowMIMEType,
            suggestedFilename: navigationResponse.response.suggestedFilename,
            isContentDispositionAttachment: httpResponse?.shouldDownload ?? false,
            didNavigationActionRequestDownload: recentNavigationActionShouldPerformDownloadURL != nil
                && recentNavigationActionShouldPerformDownloadURL == navigationResponse.response.url,
            urlSchemeType: urlSchemeType,
            urlNavigationalScheme: urlNavigationalScheme,
            hasTemporaryBlobDownload: temporaryDownloadForPreviewedFile?.url == navigationResponse.response.url
        )
        let router = NavigationResponseRouter(featureFlagger: featureFlagger)

        switch router.decide(for: shape) {
        case .blobAllow:
            blobDownloadTargetFrame = nil
            return .allow

        case .blobDownload:
            return .download

        case .autoPreviewPersist:
            // Legacy URLSession path. ICS persists to Downloads. Transient types fall here when the
            // walletPassDownload failsafe is off.
            let (policy, download) = await startDownload(with: navigationResponse, origin: downloadOrigin)
            mostRecentAutoPreviewDownloadID = download?.id
            return policy

        case .autoPreviewTransient:
            // Modern WKDownload path. The didBecome download: handler picks up the response and routes
            // it through transfer() with isTemporary: true, preserving POST and session state.
            return .download

        case .dataSchemeDownload:
            return .download

        case .userPromptDownload:
            guard let downloadMetadata = try? AppDependencyProvider.shared.downloadManager.downloadMetaData(for: navigationResponse.response) else {
                // Preserve pre-extraction behavior: if metadata cannot be built, fall through to the
                // webViewPreview branch when canShowMIMEType, otherwise allow.
                if navigationResponse.canShowMIMEType {
                    return await handleWebViewPreviewBranch(navigationResponse, isSuccessfulResponse: isSuccessfulResponse)
                }
                return .allow
            }
            let origin = downloadOrigin
            switch await presentSaveToDownloadsAlert(with: downloadMetadata) {
            case .success:
                let (policy, _) = await startDownload(with: navigationResponse, origin: origin)
                return policy
            case .cancelled:
                return .cancel
            }

        case .webViewPreview:
            return await handleWebViewPreviewBranch(navigationResponse, isSuccessfulResponse: isSuccessfulResponse)

        case .allowDefault:
            return .allow
        }
    }

    private func handleWebViewPreviewBranch(_ navigationResponse: WKNavigationResponse, isSuccessfulResponse: Bool) async -> WKNavigationResponsePolicy {
        url = webView.url
        if navigationResponse.isForMainFrame, let decision = setupOrClearTemporaryDownload(for: navigationResponse.response) {
            return decision
        }
        if navigationResponse.isForMainFrame && isSuccessfulResponse {
            adClickAttributionDetection.on2XXResponse(url: url)
        }
        await adClickAttributionLogic.onProvisionalNavigation()
        return .allow
    }

    private func shouldTriggerDownloadAction(for navigationResponse: WKNavigationResponse) -> Bool {
        let mimeType = MIMEType(from: navigationResponse.response.mimeType, fileExtension: navigationResponse.response.url?.pathExtension)
        let httpResponse = navigationResponse.response as? HTTPURLResponse

        // HTTP response has "Content-Disposition: attachment" header
        let hasContentDispositionAttachment = httpResponse?.shouldDownload ?? false

        // If preceding WKNavigationAction requested to start the download (e.g. link `download` attribute or BLOB object)
        let hasNavigationActionRequestedDownload = (recentNavigationActionShouldPerformDownloadURL != nil) && recentNavigationActionShouldPerformDownloadURL == navigationResponse.response.url

        // File can be rendered by web view or in custom preview handled by FilePreviewHelper
        let canLoadOrPreviewTheFile = navigationResponse.canShowMIMEType || FilePreviewHelper.canAutoPreviewMIMEType(mimeType)

        return hasContentDispositionAttachment || hasNavigationActionRequestedDownload || !canLoadOrPreviewTheFile
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView === self.webView {
            if let navigation { userScriptScope.navigationStarted(navigation) }
            chromeDelegate?.interruptToolbarRevealAttempt(from: self)
            firstPaintCover.didStartNavigation(navigation)
            pageLoads += 1
            clearToolbarMenuTip()
            cancelPageTranslation()
            pageTranslationOffer = nil
            translatedPageID = nil
        }
        if webView === self.webView, case .available = aiChatContextualAttachMoreTabsFeature.state {
            if initialAIChatPromptSession.didStartNavigation(navigation) {
                userScripts?.aiChatUserScript.cancelPendingTabContextSubmission()
            }
        }
        if floatingUIManager.isFloatingUIEnabled {
            floatingPageBackgroundColor = nil
        }
        pageContextProcessTerminated = false
        pageContextInitialRequestPending = false
        pageContextRestoredPageNeedsLoad = false
        pageContextNavigationID = UUID()
        pageContextNavigationInProgress = true
        pageContextPageChanges.send()

        // iOS receives the raw WebKit callbacks and has no Navigation redirect history, so the
        // marker is read here and cleared at commit. A provisional load replaced before it commits
        // raises this callback again, and that replacement is still the same logical restoration —
        // macOS gets the equivalent from `redirectHistory.first`.
        let isSessionRestoration = tabModel.hasPendingSessionRestoration
        if #available(iOS 18.4, *) {
            committingNavigationKind = Self.cpmNavigationKind(
                isSessionRestoration: isSessionRestoration,
                isBackForward: didGoBackForward
            )
        }
        sitePermissionsDidStartProvisionalNavigation(webView, navigation: navigation)
        navigationPixelResponder.didStart(navigation)
        lastError = nil
        lastRenderedURL = webView.url
        cancelTrackerNetworksAnimation()
        shouldReloadOnError = false
        hideErrorMessage()
        showProgressIndicator()
        linkProtection.cancelOngoingExtraction()
        linkProtection.setMainFrameUrl(webView.url)
        referrerTrimming.onBeginNavigation(to: webView.url)
        adClickAttributionDetection.onStartNavigation(url: webView.url)
        adClickExternalOpenDetector.startNavigation()
        // Resets this tab's per-tab web-event dedup when the URL changes.
        eventHub.onNavigationStarted(tabID: eventHubTabID, url: webView.url?.absoluteString ?? "")
    }

    /// Resolves CPM attribution from the initiating navigation state.
    /// Session restoration takes precedence because WebKit may also expose restored history state.
    @available(iOS 18.4, *)
    static func cpmNavigationKind(isSessionRestoration: Bool, isBackForward: Bool) -> CPMNavigationKind {
        if isSessionRestoration {
            return .sessionRestoration
        }
        return isBackForward ? .backForward : .other
    }

    /// The commit the health monitor is told about, or nil when nothing would ever answer the page.
    /// A link preview has no extension attached; the error page reports the failed URL but never runs content scripts.
    @available(iOS 18.4, *)
    static func cpmCommitEvent(tabIdentifier: String,
                               url: URL,
                               isLinkPreview: Bool,
                               isErrorPage: Bool,
                               committingNavigationKind: CPMNavigationKind,
                               extensionIsLoaded: Bool) -> CPMMessagingHealthEvent? {
        guard !isLinkPreview else { return nil }
        return .navigationCommitted(tabIdentifier: tabIdentifier,
                                    url: url,
                                    navigationKind: isErrorPage ? .errorPage : committingNavigationKind,
                                    extensionIsLoaded: extensionIsLoaded)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === self.webView {
            firstPaintCover.didFinish(navigation)
            showReducedProtectionsToastIfNeeded()
        }
        terminationReloadMonitor.didFinish()
        if isAITab, #available(iOS 26, *),
           floatingUIManager.isDuckAIAndInputLiquidGlassEnabled {
            DuckAIChatScrollInsetStyler.apply(lastDuckAIInnerScrollInsets ?? .zero,
                                              keepsEndInView: keepsDuckAIChatEndInView,
                                              to: webView)
        }
        updateFloatingPageBackgroundColor(in: webView)
        offerTranslationIfNeeded(in: webView)
        navigationPixelResponder.didFinish(navigation)
        self.preventUniversalLinksOnce = false
        self.currentlyLoadedURL = webView.url
        pageContextLoadedNavigationID = pageContextNavigationID
        pageContextInitialRequestPending = false
        pageContextNavigationInProgress = false
        pageContextPageChanges.send()
        didFinishURLSubject.send(webView.url)
        onTextZoomChange()
        adClickAttributionDetection.onDidFinishNavigation(url: webView.url)
        adClickExternalOpenDetector.finishNavigation()
        adClickAttributionLogic.onDidFinishNavigation(host: webView.url?.host)
        hideProgressIndicator()
        onWebpageDidFinishLoading()
        adBlockingNavigationHandler.handleURLChange(previousURL: nil, newURL: webView.url)
        extractDaxEasterEggLogoIfDuckDuckGoSearch(webView)
        instrumentation.didLoadURL()
        checkLoginDetectionAfterNavigation()
        trackSecondSiteVisitIfNeeded(url: webView.url)

        fireProductTelemetry(for: webView)
        
        // definitely finished with any potential login cycle by this point, so don't try and handle it any more
        detectedLoginURL = nil
        updatePreview()
        linkProtection.setMainFrameUrl(nil)
        referrerTrimming.onFinishNavigation()
        urlProvidedBasicAuthCredential = nil

        if webView.url?.isDuckDuckGoSearch == true, case .connected = netPConnectionStatus {
            PixelKit.fire(Pixel.Event.networkProtectionEnabledOnSearch,
                          frequency: .legacyDailyAndCount)
        }

        // Notify Special Error Page Navigation handler that webview successfully finished loading
        specialErrorPageNavigationHandler.handleWebView(webView, didFinish: navigation)
    }

    private func updateFloatingPageBackgroundColor(in webView: WKWebView) {
        guard floatingUIManager.isFloatingUIEnabled else { return }

        let javaScript = """
        (() => {
            const candidates = [];
            const addAncestors = (element) => {
                while (element) {
                    candidates.push(element);
                    element = element.parentElement;
                }
            };
            addAncestors(document.elementFromPoint(innerWidth / 2, Math.max(0, innerHeight - 32)));
            addAncestors(document.elementFromPoint(innerWidth / 2, Math.min(40, innerHeight - 1)));
            addAncestors(document.elementFromPoint(innerWidth / 2, innerHeight / 2));
            candidates.push(document.body, document.documentElement);

            for (const element of candidates) {
                if (!element) continue;
                const backgroundColor = getComputedStyle(element).backgroundColor;
                if (!backgroundColor.startsWith('rgb(') && !backgroundColor.startsWith('rgba(')) continue;
                const values = backgroundColor.match(/[\\d.]+/g)?.map(Number);
                if (!values || values.length < 3) continue;
                const alpha = values.length > 3 ? values[3] : 1;
                if (alpha > 0.05) {
                    return [values[0] / 255, values[1] / 255, values[2] / 255, alpha];
                }
            }
            return null;
        })()
        """
        webView.evaluateJavaScript(javaScript) { [weak self, weak webView] result, _ in
            guard let self, webView === self.webView else { return }
            guard let components = result as? [NSNumber], components.count == 4 else {
                floatingPageBackgroundColor = nil
                return
            }
            floatingPageBackgroundColor = UIColor(red: CGFloat(truncating: components[0]),
                                                  green: CGFloat(truncating: components[1]),
                                                  blue: CGFloat(truncating: components[2]),
                                                  alpha: CGFloat(truncating: components[3]))
        }
    }

    /// Fires product telemetry related to the current URL
    private func fireProductTelemetry(for webView: WKWebView) {
        guard let url = webView.url else { return }

        if url.isDuckAIURL {
            aiChatContentHandler.fireAIChatTelemetry()
        } else {
            productSurfaceTelemetry.navigationCompleted(url: webView.url)
        }
    }

    var specialErrorPageUserScript: SpecialErrorPageUserScript? {
        get {
            return storedSpecialErrorPageUserScript ?? userScripts?.specialErrorPageUserScript
        }
        set {
            storedSpecialErrorPageUserScript = newValue
        }
    }

    /// Captures a preview of the current web content via WebKit's asynchronous `takeSnapshot`, which
    /// renders out of process rather than blocking the main thread. Falls back to `preparePreviewSync`
    /// only while a JS alert is on screen, since `takeSnapshot` captures web content but not native overlays.
    /// `reportTimeout` fires `web-content_preview-snapshot-timeout` when the snapshot times out; only the tab switcher sets it.
    func preparePreview(reportTimeout: Bool = false, completion: @escaping (UIImage?) -> Void) {
        let capturesFullBounds = floatingUIManager.isFloatingUIEnabled

        DispatchQueue.main.async { [weak self] in
            guard let self, let webView else {
                completion(nil)
                return
            }

            guard WebViewPreviewSnapshotPolicy.shouldCapture(isLoading: webView.isLoading) else {
                completion(nil)
                return
            }

            if jsAlertView?.isShown == true {
                completion(preparePreviewSync(afterScreenUpdates: true))
                return
            }

            let visibleRect = WebViewPreviewSnapshotGeometry.visibleRect(
                webViewBounds: webView.bounds,
                contentInset: webView.scrollView.contentInset,
                capturesFullBounds: capturesFullBounds
            )
            guard let visibleRect else {
                completion(nil)
                return
            }

            previewSnapshotCapturer.capture(webView: webView,
                                            rect: visibleRect,
                                            timeout: WebViewPreviewSnapshotPolicy.timeout,
                                            waitForScreenUpdates: true) { [weak self] image, result in
                if reportTimeout, result.isTimeout {
                    self?.freezeMonitor.previewSnapshotTimedOut(result: result)
                }
                completion(image)
            }
        }
    }

    /// Captures a preview of a tab that isn't on screen. WebKit draws a web view only while it's in a window, so the
    /// web view alone sits at the back of `host` until the snapshot is taken. Moving this controller's view instead
    /// would make UIKit send it appearance calls, and `viewDidAppear` would mark the tab as viewed.
    func preparePreviewOffScreen(in host: UIView, completion: @escaping (UIImage?) -> Void) {
        guard isViewLoaded, let webView, webView.window == nil, webView.superview === webViewContainer else {
            completion(nil)
            return
        }

        isWebViewLentForPreview = true
        webView.translatesAutoresizingMaskIntoConstraints = true
        // Clear of the safe area, or WebKit pads the page under the status bar and the preview starts blank.
        webView.frame = host.bounds.inset(by: host.safeAreaInsets)
        webView.accessibilityElementsHidden = true
        host.insertSubview(webView, at: 0)

        // WebKit stops drawing out of a window, so a snapshot taken at once can come back blank.
        Self.waitForNextFrame(in: webView) { [weak self] didDraw in
            guard let self else { completion(nil); return }
            // A page that hasn't drawn, such as while a context menu is open, snapshots blank.
            guard didDraw else {
                returnWebViewLentForPreview()
                completion(nil)
                return
            }
            preparePreview { [weak self, weak host] image in
                guard let self else { completion(nil); return }
                // Dropped if the tab was shown or closed, or the host was cleared, before the capture finished:
                // the image may be blank, or be saved after the closed tab's preview was deleted.
                let wasCapturedInHost = isWebViewLentForPreview && host != nil && webView.superview === host
                returnWebViewLentForPreview()
                completion(wasCapturedInHost ? image : nil)
            }
        }
    }

    /// `next` gets false if the frame wait fails or times out.
    private static func waitForNextFrame(in webView: WKWebView, timeout: TimeInterval = 1, then next: @escaping (Bool) -> Void) {
        var isDone = false
        let finish = { (didDraw: Bool) in
            guard !isDone else { return }
            isDone = true
            next(didDraw)
        }
        webView.callAsyncJavaScript("await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))",
                                    arguments: [:], in: nil, in: .defaultClient) { result in
            switch result {
            case .success: finish(true)
            case .failure: finish(false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(false) }
    }

    /// Also runs when the tab appears or is dismissed before its preview is taken.
    private func returnWebViewLentForPreview() {
        guard isWebViewLentForPreview else { return }
        isWebViewLentForPreview = false
        webView.accessibilityElementsHidden = false
        webViewContainer.addSubview(webView)
        pinWebViewToContainer()
    }

    func preparePreviewForTabTransition(completion: @escaping (UIImage?) -> Void) {
        guard let webView,
              webView.window?.windowScene?.activationState == .foregroundActive else {
            completion(nil)
            return
        }

        let capturesFullBounds = floatingUIManager.isFloatingUIEnabled
        guard let rect = WebViewPreviewSnapshotGeometry.visibleRect(
            webViewBounds: webView.bounds,
            contentInset: webView.scrollView.contentInset,
            capturesFullBounds: capturesFullBounds
        ) else {
            completion(nil)
            return
        }

        previewSnapshotCapturer.capture(webView: webView,
                                        rect: rect,
                                        timeout: WebViewPreviewSnapshotPolicy.timeout,
                                        waitForScreenUpdates: false) { image, _ in
            DispatchQueue.main.async {
                completion(image)
            }
        }
    }

    /// Renders the web view on the calling thread. `drawHierarchy` blocks until the render server
    /// commits, so this stalls the main thread — prefer `preparePreview`. Retained only to capture
    /// native overlays that `takeSnapshot` cannot see.
    private func preparePreviewSync(afterScreenUpdates: Bool = false) -> UIImage? {
        guard let webView, webView.bounds.height > 0, webView.bounds.width > 0 else { return nil }

        let capturesFullBounds = floatingUIManager.isFloatingUIEnabled
        guard let snapshotRect = WebViewPreviewSnapshotGeometry.visibleRect(
            webViewBounds: webView.bounds,
            contentInset: webView.scrollView.contentInset,
            capturesFullBounds: capturesFullBounds
        ) else { return nil }

        let renderer = UIGraphicsImageRenderer(size: snapshotRect.size)
        return renderer.image { context in
            context.cgContext.translateBy(x: -snapshotRect.origin.x, y: -snapshotRect.origin.y)
            webView.drawHierarchy(in: webView.bounds, afterScreenUpdates: afterScreenUpdates)
            if let jsAlertView {
                jsAlertView.drawHierarchy(in: jsAlertView.bounds, afterScreenUpdates: false)
            }
        }
    }

    private func updatePreview() {
        guard isTabCurrentlyPresented() else { return }

        preparePreview { image in
            if let image = image {
                self.delegate?.tab(self, didUpdatePreview: image)
            }
        }
    }
    
    private func onWebpageDidFinishLoading() {
        Logger.general.debug("webpageLoading finished")

        // Flash prevention sets this false, but that breaks some websites.
        webView?.isOpaque = true

        tabModel.link = link
        delegate?.tabLoadingStateDidChange(tab: self)
        delegate?.tabDidFinishNavigation(self)

        // Present the Dax dialog with a delay to mitigate issue where user script detec trackers after the dialog is show to the user
        // Debounce to avoid showing multiple animations on redirects. e.g. !image baby ducklings
        daxDialogsDebouncer.debounce(for: 0.8) { [weak self] in
            self?.showDaxDialogOrStartTrackerNetworksAnimationIfNeeded()
        }

        // DuckPlayer finish loading actions
        duckPlayerNavigationHandler.handleDidFinishLoading(webView: webView)

        Task { @MainActor in
            if await webView.isCurrentSiteReferredFromDuckDuckGo {
                inferredOpenerContext = .serp
            }
        }
        
        tabInteractionStateSource?.saveState(webView.interactionState, for: tabModel)

        showDuckPlayerToastIfNeeded()
    }

    private func showDuckPlayerToastIfNeeded() {
        guard UIDevice.current.userInterfaceIdiom == .pad,
              let url = webView.url,
              url.isYoutube,
              webView?.canGoBack == false else { return }

        let sanitizedURL = url.removingParameters(named: [
            WebDuckPlayerNavigationHandler.Constants.newTabParameter,
            WebDuckPlayerNavigationHandler.Constants.duckPlayerReferrerParameter,
            WebDuckPlayerNavigationHandler.Constants.allowFirstVideoParameter
        ])

        guard let youTubeAppLink = sanitizedURL.replacing(scheme: "youtube"),
              UIApplication.shared.canOpenURL(youTubeAppLink) else { return }

        ActionMessageView.present(message: UserText.duckPlayerOpenInYouTubeApp, actionTitle: UserText.actionOpen, onAction: {
            UIApplication.shared.open(youTubeAppLink)
        })

    }

    /// Check cache for DaxEasterEgg logo on commit (instant display for back navigation)
    private func checkDaxEasterEggCacheIfDuckDuckGoSearch(_ webView: WKWebView) {
        guard featureFlagger.isFeatureOn(.daxEasterEggLogos) else { return }
        
        guard let url = webView.url, url.isDuckDuckGoSearch else {
            // Clear logo when navigating away from DuckDuckGo search
            if tabModel.daxEasterEggLogoURL != nil {
                delegate?.tab(self, didExtractDaxEasterEggLogoURL: nil)
            }
            return
        }
        
        // Check cache for instant logo display
        if let searchQuery = url.searchQuery,
           let cachedLogoURL = logoCache.getLogo(for: searchQuery) {
            Logger.daxEasterEgg.debug("Using cached logo on commit for query '\(searchQuery)': \(cachedLogoURL)")
            delegate?.tab(self, didExtractDaxEasterEggLogoURL: cachedLogoURL)
        }
    }
    
    /// Trigger DaxEasterEgg extraction with cache fallback on DuckDuckGo search pages
    private func extractDaxEasterEggLogoIfDuckDuckGoSearch(_ webView: WKWebView) {
        guard featureFlagger.isFeatureOn(.daxEasterEggLogos) else { return }
        
        guard let url = webView.url, url.isDuckDuckGoSearch else {
            // Clear logo when navigating away from DuckDuckGo search
            if tabModel.daxEasterEggLogoURL != nil {
                delegate?.tab(self, didExtractDaxEasterEggLogoURL: nil)
            }
            return
        }
        
        // Check cache first - if found, use it and skip extraction
        if let searchQuery = url.searchQuery,
           let cachedLogoURL = logoCache.getLogo(for: searchQuery) {
            Logger.daxEasterEgg.debug("Using cached logo on finish for query '\(searchQuery)': \(cachedLogoURL)")
            delegate?.tab(self, didExtractDaxEasterEggLogoURL: cachedLogoURL)
            return
        }
        
        // Cache miss - proceed with JavaScript extraction
        // Ensure handler is created for new tabs that navigate directly to DuckDuckGo
        if daxEasterEggHandler == nil {
            daxEasterEggHandler = DaxEasterEggHandler(webView: webView, logoCache: logoCache)
            daxEasterEggHandler?.delegate = self
            Logger.daxEasterEgg.debug("Created DaxEasterEggHandler for new tab")
        }
        
        Logger.daxEasterEgg.debug("Extracting for tab - URL: \(url.shortDescription)")
        daxEasterEggHandler?.extractLogosForCurrentPage()
    }

    func trackSecondSiteVisitIfNeeded(url: URL?) {
        // Track second non-SERP webpage visit
        guard url?.isDuckDuckGoSearch == false else { return }
        onboardingPixelReporter.measureSecondSiteVisit()
    }

    func showDaxDialogOrStartTrackerNetworksAnimationIfNeeded() {
        guard !isLinkPreview else { return }

        if daxDialogsManager.isAddFavoriteFlow {
            delegate?.tabDidRequestShowingMenuHighlighter(tab: self)
            return
        }
              
        /// Never show onboarding Dax on Duck.ai, Youtube or DuckPlayer (unless DuckPlayer is disabled)
        guard let url = link?.url,
              !url.isDuckAIURL,
              !url.isDuckPlayer,
              !(url.isYoutube && duckPlayerNavigationHandler.duckPlayer.settings.mode != .disabled) else {
            // Do not dismiss while the fire onboarding dialog is up
            if !contextualOnboardingLogic.isShowingFireDialog {
                dismissContextualOnboardingIfNeeded()
            }
            scheduleTrackerNetworksAnimation(collapsing: true)
            return
        }

        guard let privacyInfo = self.privacyInfo,
              !isShowingFullScreenDaxDialog else {

            scheduleTrackerNetworksAnimation(collapsing: true)
            return
        }
        
        if let url = link?.url, url.isDuckDuckGoEmailProtection {
            scheduleTrackerNetworksAnimation(collapsing: true)
            return
        }
        guard let spec = daxDialogsManager.nextBrowsingMessageIfShouldShow(for: privacyInfo) else {

            // Dismiss Contextual onboarding if there's no message to show.
            dismissContextualOnboardingIfNeeded()
            // Dismiss privacy dashbooard pulse animation when no browsing dialog to show.
            delegate?.tabDidRequestPrivacyDashboardButtonPulse(tab: self, animated: false)

            if daxDialogsManager.shouldShowFireButtonPulse {
                delegate?.tabDidRequestFireButtonPulse(tab: self)
            }
            
            scheduleTrackerNetworksAnimation(collapsing: true)
            return
        }

        // In new onboarding we do not highlight the address bar so collapsing is default to true.
        scheduleTrackerNetworksAnimation(collapsing: true)
        let daxDialogSourceURL = self.url

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.presentContextualOnboardingIfURLUnchanged(spec: spec, sourceURL: daxDialogSourceURL)
        }
    }

    private func presentContextualOnboardingIfURLUnchanged(spec: DaxDialogs.BrowsingSpec, sourceURL: URL?) {
        // https://app.asana.com/0/414709148257752/1201620790053163/f
        if self.url != sourceURL && self.url?.isSameDuckDuckGoSearchURL(other: sourceURL) == false {
            daxDialogsManager.overrideShownFlagFor(spec, flag: false)
            self.isShowingFullScreenDaxDialog = false
            return
        }

        self.chromeDelegate?.omniBar.endEditing()
        self.chromeDelegate?.setBarsHidden(false, animated: true, customAnimationDuration: nil)

        // Present the contextual onboarding
        presentContextualOnboarding(for: spec)

        if spec == DaxDialogs.BrowsingSpec.withoutTrackers {
            self.woShownRecently = true
            self.fireWoFollowUp = true
        }
    }

    private func scheduleTrackerNetworksAnimation(collapsing: Bool) {
        let trackersWorkItem = DispatchWorkItem {
            guard let privacyInfo = self.privacyInfo else { return }
            guard self.shouldShowTrackersAnimation(for: privacyInfo) else { return }
            self.delegate?.tab(self, didRequestPresentingTrackerAnimation: privacyInfo, isCollapsing: collapsing)
        }
        trackersInfoWorkItem = trackersWorkItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Constants.trackerNetworksAnimationDelay,
                                      execute: trackersWorkItem)
    }
    
    private func cancelTrackerNetworksAnimation() {
        trackersInfoWorkItem?.cancel()
        trackersInfoWorkItem = nil
    }

    private func trackerAnimationDomain(for url: URL?) -> String? {
        guard let host = url?.host?.lowercased() else { return nil }
        return storageCache.tld.eTLDplus1(host) ?? host
    }

    private func updateTrackerAnimationDomainState(for url: URL?) {
        let currentDomain = trackerAnimationDomain(for: url)

        // Pre-set domain on first load to suppress tracker animation on cold start
        if shouldSuppressTrackerAnimationOnFirstLoad && url != nil {
            lastNotifiedTrackerAnimationDomain = currentDomain
            lastVisitedTrackerAnimationDomain = currentDomain
            shouldSuppressTrackerAnimationOnFirstLoad = false
            return
        }

        guard currentDomain != lastVisitedTrackerAnimationDomain else {
            return
        }
        lastVisitedTrackerAnimationDomain = currentDomain
        lastNotifiedTrackerAnimationDomain = nil
    }

    private func shouldShowTrackersAnimation(for privacyInfo: PrivacyInfo) -> Bool {
        guard appSettings.showTrackersBlockedAnimation else { return false }
        guard !privacyInfo.url.isDuckDuckGoSearch else { return false }
        guard !privacyInfo.trackerInfo.trackersBlocked.isEmpty else { return false }

        guard let currentDomain = trackerAnimationDomain(for: privacyInfo.url),
              currentDomain != lastNotifiedTrackerAnimationDomain else {
            return false
        }

        lastNotifiedTrackerAnimationDomain = currentDomain
        return true
    }
    
    private func checkLoginDetectionAfterNavigation() {
        if fireproofingWorker?.handleLoginDetection(detectedURL: detectedLoginURL,
                                                    currentURL: url,
                                                    isAutofillEnabled: AutofillSettingStatus.isAutofillEnabledInSettings,
                                                    saveLoginPromptLastDismissed: saveLoginPromptLastDismissed,
                                                    saveLoginPromptIsPresenting: saveLoginPromptIsPresenting,
                                                    shouldShowAutofillExtensionPrompt: shouldShowAutofillExtensionPrompt) ?? false {
            if shouldShowAutofillExtensionPrompt {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.presentAutofillExtensionPrompt()
                }
            }
            detectedLoginURL = nil
            saveLoginPromptLastDismissed = nil
            saveLoginPromptIsPresenting = false
            shouldShowAutofillExtensionPrompt = false
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView {
            userScriptScope.navigationFailed(navigation)
            firstPaintCover.navigationDidFail(error, navigation: navigation)
        }
        terminationReloadMonitor.didFail(with: error)
        if webView === self.webView, initialAIChatPromptSession.didFailNavigation(navigation) {
            userScripts?.aiChatUserScript.cancelQueuedTabContextSubmissions()
        }
        pageContextInitialRequestPending = false
        pageContextNavigationInProgress = false
        pageContextPageChanges.send()

        Logger.general.debug("didFailNavigation; error: \(error)")
        adClickAttributionDetection.onDidFailNavigation()
        adClickExternalOpenDetector.failNavigation(error: error)
        hideProgressIndicator()
        webpageDidFailToLoad()
        checkForReloadOnError()
        scheduleTrackerNetworksAnimation(collapsing: true)
        linkProtection.setMainFrameUrl(nil)
        referrerTrimming.onFailedNavigation()

        // Skip the site-loading failure pixel for download handoffs (WebKit error 102) — same exclusion
        // as `didFailProvisionalNavigation`.
        let nsError = error as NSError
        let isDownloadHandoff = nsError.code == 102 && nsError.domain == "WebKitErrorDomain"
        if !isDownloadHandoff {
            navigationPixelResponder.didFail(navigation, error: error)
        }

        notifyDelegateIfDuckAINavigationFailed(error: error)
    }

    private func webpageDidFailToLoad(preservePrivacyInfo: Bool = false) {
        Logger.general.debug("webpageLoading failed")

        wasLoadingStoppedExternally = false

        if isError {
            showBars(animated: true)
            if preservePrivacyInfo {
                privacyInfo?.isSpecialErrorPageVisible = true
            } else {
                privacyInfo = PrivacyInfo(url: .empty,
                                          parentEntity: nil,
                                          protectionStatus: .init(unprotectedTemporary: false,
                                                                  enabledFeatures: [],
                                                                  allowlisted: false,
                                                                  denylisted: false),
                                          isSpecialErrorPageVisible: true)
            }
            onPrivacyInfoChanged()
        }

        self.delegate?.tabLoadingStateDidChange(tab: self)
        self.delegate?.tabDidFinishNavigation(self)
    }
    
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView {
            userScriptScope.navigationFailed(navigation)
            firstPaintCover.navigationDidFail(error, navigation: navigation)
        }
        terminationReloadMonitor.didFail(with: error)
        if webView === self.webView, initialAIChatPromptSession.didFailNavigation(navigation) {
            userScripts?.aiChatUserScript.cancelQueuedTabContextSubmissions()
        }
        pageContextInitialRequestPending = false
        pageContextNavigationInProgress = false
        pageContextPageChanges.send()

        sitePermissionsDidFailProvisionalNavigation(webView, navigation: navigation)
        Logger.general.debug("didFailProvisionalNavigation; error: \(error)")
        pendingNativeLoadURL = nil
        adClickAttributionDetection.onDidFailNavigation()
        adClickExternalOpenDetector.failNavigation(error: error)
        hideProgressIndicator()
        linkProtection.setMainFrameUrl(nil)
        referrerTrimming.onFailedNavigation()
        urlProvidedBasicAuthCredential = nil
        lastError = error
        let error = error as NSError
        pageSignalsMonitor.didFailProvisionalNavigation(to: error.failedUrl, with: error)
        // A cancellation is usually the next load replacing this one, which may already carry its own door.
        if error.code != NSURLErrorCancelled {
            tabModel.discardDuckAIEntrySourceAwaitingPageLoad()
        }

        // Ignore Frame Load Interrupted that will be caused when a download starts
        if error.code == 102 && error.domain == "WebKitErrorDomain" {
            return
        }

        if let url = url,
           let domain = url.host,
           error.code == Constants.frameLoadInterruptedErrorCode {
            // prevent loops where a site keeps redirecting to itself (e.g. bbc)
            failingUrls.insert(domain)

            // Reset the URL, e.g if opened externally
            self.url = webView.url
        }

        // Fire the site-loading failure pixel after the download-handoff guard above so WebKit error 102
        // isn't miscounted as a failure. User cancellations are counted intentionally.
        navigationPixelResponder.didFail(navigation, error: error)

        // Bail out before showing error when navigation was cancelled by the user
        if error.code == NSURLErrorCancelled && error.domain == NSURLErrorDomain {
            webpageDidFailToLoad()

            // Reset url to current one, as navigation was not successful
            self.url = webView.url
            return
        }

        // wait before showing errors in case they recover automatically
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.showErrorNow()
        }

        // Notify Special Error page that webview navigation failed and show special error page if needed.
        specialErrorPageNavigationHandler.handleWebView(webView, didFailProvisionalNavigation: navigation, withError: error)

        notifyDelegateIfDuckAINavigationFailed(error: error)
    }

    private func notifyDelegateIfDuckAINavigationFailed(error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled || nsError.domain != NSURLErrorDomain else { return }

        let failingURL = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            ?? (nsError.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap(URL.init(string:))
            ?? webView.url
            ?? url

        guard let failingURL, failingURL.isDuckAIURL else { return }
        delegate?.tab(self, didFailDuckAINavigationFor: failingURL, error: error)
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        if webView === self.webView, let navigation {
            userScriptScope.navigationRedirected(navigation)
        }
        guard let url = webView.url else { return }

        self.privacyInfo = makePrivacyInfo(url: url)
        onPrivacyInfoChanged()

        if addressBarURLFilter.shouldUpdate(for: url) {
            self.url = url
        }

        checkLoginDetectionAfterNavigation()
    }
    
    private func requestForDoNotSell(basedOn incomingRequest: URLRequest) -> URLRequest? {
        let config = privacyConfigurationManager.privacyConfig
        guard var request = GPCRequestFactory().requestForGPC(basedOn: incomingRequest,
                                                              config: config,
                                                              gpcEnabled: appSettings.sendDoNotSell) else {
            return nil
        }
        
        request.attribution = .user

        return request
    }

    // swiftlint:disable cyclomatic_complexity

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {

        if isBackgroundLinkAttachment {
            let allowedSchemes: [URL.NavigationalScheme] = navigationAction.isTargetingMainFrame
                ? [.http, .https] : [.http, .https, .about, .data, .blob]
            guard let scheme = navigationAction.request.url?.navigationalScheme,
                  allowedSchemes.contains(scheme), !navigationAction.shouldDownload else {
                decisionHandler(.cancel)
                return
            }
        }

        let isSetupWaitCandidate = webView === self.webView && navigationAction.isTargetingMainFrame
            && [.http, .https].contains(navigationAction.request.url?.navigationalScheme)
        let isMainFrameOfThisTab = webView === self.webView && navigationAction.isTargetingMainFrame
        if isMainFrameOfThisTab {
            // A non-web navigation replacing a waiting one ends the sample; a web one continues it below.
            if isSetupWaitCandidate {
                replaceWebExtensionNavigationWait()
            } else {
                cancelWebExtensionNavigationWait()
            }
            sitePermissionsState.cancelContentBlockingWaits()
            firstPaintCover.willDecidePolicy()
        }

        let setupWaitID: UUID?
        if isSetupWaitCandidate {
            setupWaitID = rulesCompilationMonitor.begin(isSerp: navigationAction.request.url?.isDuckDuckGoSearch == true,
                                                        continuing: navigationSetupWaitID)
            navigationSetupWaitID = setupWaitID
        } else {
            setupWaitID = nil
        }

        // Capture the site-loading navigation type only at the moment the navigation is actually allowed.
        // Doing it any earlier — e.g. at the top of this function — would race when policy decisions
        // overlap: for instance, the content-blocking wait below can hold nav1's `decisionHandler` while
        // nav2 enters `decidePolicyFor`, and a second `willStart` would overwrite the pending type before
        // nav1's `didStartProvisionalNavigation` consumed it. WebKit serializes delegate callbacks on the
        // main queue, so firing from inside the allow branches guarantees the next event is the matching
        // `didStartProvisional` — no other `decidePolicyFor` can interleave between them.
        // WebKit moves the back/forward list to the target item before it asks, and the decision below can wait.
        let userScriptScopeDecision = isMainFrameOfThisTab ? userScriptScope.beginDecision() : nil
        let currentItemAtDecision = isMainFrameOfThisTab ? webView.backForwardList.currentItem : nil
        let wrappedHandler: (TabNavigationDecision) -> Void = { [weak self] decision in
            if let self, webView === self.webView, navigationAction.isTargetingMainFrame {
                var allowed = false
                if case .allow = decision { allowed = true }
                self.firstPaintCover.didDecidePolicy(allowed: allowed, isSameDocument: navigationAction.isSameDocumentNavigation)
                if allowed, let userScriptScopeDecision {
                    // Before WebKit gets the answer: the document gets the user scripts installed when it's created.
                    self.userScriptScope.navigationAllowed(decision: userScriptScopeDecision,
                                                           type: navigationAction.navigationType,
                                                           isSameDocument: navigationAction.isSameDocumentNavigation,
                                                           targetItem: currentItemAtDecision,
                                                           url: navigationAction.request.url)
                }
            }
            if case .allow = decision {
                self?.navigationPixelResponder.willStart(navigationAction)
                if self?.isBackgroundLinkAttachment == true {
                    decisionHandler(TabNavigationDecision.allow(appLinks: .disabled).webKitPolicy)
                    return
                }
            }
            decisionHandler(decision.webKitPolicy)
        }

        // Wait on the shared startup gate. The post-gate helper is also used by the
        // Content Blocking retry below, so that retry does not wait on extension startup twice.
        if #available(iOS 18.4, *),
           navigationAction.isTargetingMainFrame,
           [.http, .https].contains(navigationAction.request.url?.navigationalScheme),
           let initialLoadWaiter = webExtensionInitialLoadWaiterProvider() {
            rulesCompilationMonitor.beginStage(.webExtensions, for: setupWaitID)
            webExtensionNavigationTask = Task { @MainActor [weak self, webView, webExtensionNavigationGate] in
                guard !Task.isCancelled else {
                    wrappedHandler(.cancel)
                    return
                }
                let gateResult = await webExtensionNavigationGate.waitIfNeeded(isMainFrame: navigationAction.isTargetingMainFrame,
                                                                               url: navigationAction.request.url,
                                                                               initialLoadWaiter: initialLoadWaiter)
                guard !Task.isCancelled, let self, webView === self.webView else {
                    wrappedHandler(.cancel)
                    return
                }
                webExtensionNavigationTask = nil
                rulesCompilationMonitor.endStage(for: setupWaitID, extensionGateTimedOut: gateResult == .timedOut)
                decidePolicyAfterWebExtensionInitialLoad(webView,
                                                         navigationAction: navigationAction,
                                                         setupWaitID: setupWaitID,
                                                         decisionHandler: wrappedHandler)
            }
            return
        }

        decidePolicyAfterWebExtensionInitialLoad(webView,
                                                 navigationAction: navigationAction,
                                                 setupWaitID: setupWaitID,
                                                 decisionHandler: wrappedHandler)
    }

    /// For an explicit load that replaces a waiting navigation: stops its waits but keeps the setup-wait sample
    /// open for the replacing navigation, so the wait the user still sees is measured.
    func replaceWebExtensionNavigationWait() {
        navigationSetupWaitID = rulesCompilationMonitor.handOver(navigationSetupWaitID)
        webExtensionNavigationTask?.cancel()
        webExtensionNavigationTask = nil
    }

    func cancelWebExtensionNavigationWait(outcome: RulesCompilationMonitor.Outcome = .cancelled) {
        rulesCompilationMonitor.finish(navigationSetupWaitID, outcome: outcome)
        navigationSetupWaitID = nil
        webExtensionNavigationTask?.cancel()
        webExtensionNavigationTask = nil
    }

    private func decidePolicyAfterWebExtensionInitialLoad(_ webView: WKWebView,
                                                          navigationAction: WKNavigationAction,
                                                          setupWaitID: UUID?,
                                                          decisionHandler wrappedHandler: @escaping (TabNavigationDecision) -> Void) {

        var isUserInitiated = false
        if #available(iOS 18.4, *) {
            isUserInitiated = navigationAction.buttonNumber.contains(.primary)
        }
        safariRedirectHandler.willNavigate(navigationAction, isUserInitiated: isUserInitiated)

        if let url = navigationAction.request.url {
            if !tabURLInterceptor.allowsNavigatingTo(url: url) {
                rulesCompilationMonitor.finish(setupWaitID, outcome: .cancelled)
                wrappedHandler(.cancel)
                // If there is history or a page loaded keep the tab open
                if self.currentlyLoadedURL == nil {
                    delegate?.tabDidRequestClose(self)
                }
                return
            }
        }
        
        if duckPlayerNavigationHandler.handleDelegateNavigation(navigationAction: navigationAction, webView: webView) {
            rulesCompilationMonitor.finish(setupWaitID, outcome: .cancelled)
            wrappedHandler(.cancel)
            return
        }
        
        if let url = navigationAction.request.url,
           true == shouldWaitUntilContentBlockingIsLoaded({ [weak self, webView /* decision handler must be called */] shouldContinue in
               guard shouldContinue, let self, !self.isLinkAttachmentPageRetired else {
                   self?.rulesCompilationMonitor.finish(setupWaitID, outcome: .cancelled)
                   wrappedHandler(.cancel)
                   return
               }
               self.decidePolicyAfterWebExtensionInitialLoad(webView,
                                                             navigationAction: navigationAction,
                                                             setupWaitID: setupWaitID,
                                                             decisionHandler: wrappedHandler)
           }, for: url, isMainFrame: navigationAction.isTargetingMainFrame, setupWaitID: setupWaitID) {
            // will wait for Content Blocking to load and re-call on completion
            return
        }
        

        // Success means the setup gates released navigation, including an extension-gate timeout.
        // Page loading and CPM responses are outside this metric.
        rulesCompilationMonitor.finish(setupWaitID, outcome: .success)
        if navigationSetupWaitID == setupWaitID {
            navigationSetupWaitID = nil
        }

        didGoBackForward = (navigationAction.navigationType == .backForward)

        if navigationAction.navigationType != .reload && navigationAction.navigationType != .other {
            // Ignore .other actions because refresh can cause a redirect
            // This is also handled in loadRequest(_:)
            refreshCountSinceLoad = 0
        }

        if navigationAction.navigationType != .reload, webView.url != navigationAction.request.mainDocumentURL {
            delegate?.tabDidRequestNavigationToDifferentSite(tab: self)
        }

        switch Self.aiChatNewWindowDecision(currentURL: webView.url, navigationAction: navigationAction) {
        case .loadInTab(let aiChatNewWindowURL):
            wrappedHandler(.cancel)
            load(url: aiChatNewWindowURL)
            return
        case .openInNewTab(let aiChatNewWindowURL):
            wrappedHandler(.cancel)
            delegate?.tab(self,
                          didRequestNewTabForUrl: aiChatNewWindowURL,
                          openedByPage: true,
                          inheritingAttribution: adClickAttributionLogic.state)
            return
        case .ignore:
            break
        }

        let inPageDuckAIEntrySource = Self.inPageDuckAIEntrySource(currentURL: url,
                                                                   navigationAction: navigationAction,
                                                                   pendingNativeLoadURL: pendingNativeLoadURL)

        // Same-frame boundary-cross link taps spawn a new tab (cross-frame is handled by `aiChatNewWindowDecision` above). Skip when ⌘ is held.
        // Runs before tracking-link/referrer/DNS rewrites — acceptable since the new tab re-runs the full policy pipeline; only originating-frame context is lost, which a boundary cross severs anyway.
        if navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame == true,
           let linkURL = navigationAction.request.url,
           let scheme = linkURL.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           !(delegate?.tabWillRequestNewTab(self)?.contains(.command) ?? false) {
            // Use `self.isAITab` over `webView.url?.isDuckAIURL` — webView.url goes transiently nil during in-flight navigations, losing boundary protection.
            let decision = AIBoundaryNavigationDecision.forSameFrameLinkTap(
                currentIsAI: isAITab,
                targetIsAI: linkURL.isDuckAIURL,
                unifiedToggleInputAvailable: unifiedToggleInputFeature.isAvailable
            )
            if decision == .openInNewTab {
                wrappedHandler(.cancel)
                if let inPageDuckAIEntrySource {
                    delegate?.tab(self,
                                  didStartDuckAINavigationTo: linkURL,
                                  entrySource: inPageDuckAIEntrySource,
                                  opensNewTab: true,
                                  inheritingAttribution: adClickAttributionLogic.state)
                } else {
                    delegate?.tab(self,
                                  didRequestNewTabForUrl: linkURL,
                                  openedByPage: true,
                                  inheritingAttribution: adClickAttributionLogic.state)
                }
                return
            }
        }

        if let inPageDuckAIEntrySource, let targetURL = navigationAction.request.url {
            delegate?.tab(self,
                          didStartDuckAINavigationTo: targetURL,
                          entrySource: inPageDuckAIEntrySource,
                          opensNewTab: false,
                          inheritingAttribution: nil)
        }

        // This check needs to happen before GPC checks. Otherwise the navigation type may be rewritten to `.other`
        // which would skip link rewrites.
        if navigationAction.navigationType != .backForward,
           navigationAction.isTargetingMainFrame,
           !(navigationAction.request.url?.isDuckDuckGoSearch ?? false) {
            let didRewriteLink = linkProtection.requestTrackingLinkRewrite(initiatingURL: webView.url,
                                                                           destinationRequest: navigationAction.request,
                                                                           onStartExtracting: { showProgressIndicator() },
                                                                           onFinishExtracting: { },
                                                                           onLinkRewrite: { [weak self] newRequest in
                guard let self, !self.isLinkAttachmentPageRetired else { return }
                self.load(urlRequest: newRequest)
            },
                                                                           policyDecisionHandler: { [weak self] shouldAllow in
                let allowNavigation = shouldAllow && self?.isLinkAttachmentPageRetired != true
                wrappedHandler(allowNavigation ? .allow(appLinks: .enabled) : .cancel)
            })

            if didRewriteLink {
                return
            }
        }

        // Compose the synchronous main-frame request mutations (referrer trimming -> GPC) in one pass
        // and reload at most once.
        var modifiedRequest = navigationAction.request
        var didModifyRequest = false

        if navigationAction.isTargetingMainFrame,
           !(navigationAction.request.url?.isCustomURLScheme() ?? false),
           navigationAction.navigationType != .backForward,
           let trimmed = referrerTrimming.trimReferrer(forNavigation: navigationAction,
                                                       originUrl: webView.url ?? navigationAction.sourceFrame.webView?.url) {
            modifiedRequest = trimmed
            didModifyRequest = true
        }

        if navigationAction.isTargetingMainFrame,
           !navigationAction.isSameDocumentNavigation,
           !navigationAction.shouldDownload,
           !(navigationAction.request.url?.isCustomURLScheme() ?? false),
           navigationAction.navigationType != .backForward,
           let gpcRequest = requestForDoNotSell(basedOn: modifiedRequest) {
            modifiedRequest = gpcRequest
            didModifyRequest = true
        }

        if didModifyRequest {
            userScriptScope.navigationReissued()
            wrappedHandler(.cancel)
            load(urlRequest: modifiedRequest)
            return
        }

        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url,
           let modifierFlags = delegate?.tabWillRequestNewTab(self) {

            if modifierFlags.contains(.command) {
                if modifierFlags.contains(.shift) {
                    wrappedHandler(.cancel)
                    delegate?.tab(self, didRequestNewTabForFollowedLink: url, inheritingAttribution: adClickAttributionLogic.state)
                    return
                } else {
                    wrappedHandler(.cancel)
                    delegate?.tab(self, didRequestNewBackgroundTabForUrl: url, inheritingAttribution: adClickAttributionLogic.state)
                    return
                }
            }
        }

        decidePolicyFor(navigationAction: navigationAction) { [weak self] decision in
            if let self = self,
               let url = navigationAction.request.url,
               case .allow = decision,
               navigationAction.isTargetingMainFrame {
                if url.isDuckDuckGoSearch {

                    if !url.isDuckAIURL {
                        NotificationCenter.default.post(name: .userDidPerformDDGSearch, object: self)
                    }

                    let shouldSkipSearchAtbForDuckAI = url.isDuckAIURL
                    if !shouldSkipSearchAtbForDuckAI {
                        let backgroundAssertion = QRunInBackgroundAssertion(name: "StatisticsLoader background assertion - search",
                                                                            application: UIApplication.shared)
                        StatisticsLoader.shared.refreshSearchRetentionAtb {
                            DispatchQueue.main.async {
                                backgroundAssertion.release()
                            }
                        }
                    }
                    subscriptionDataReporter.saveSearchCount()
                }

                if !self.findInPageImplementation.isDelegateSessionExperiment || webView === self.webView {
                    self.closeDelegateSessionFindInPage()
                    self.delegate?.closeFindInPage(tab: self)
                }
            }
            // If navigating to the URL is allowed and we're not sideloading a special error page, forward the event to
            // the SpecialErrorPageNavigationHandler regardless of whether app links are enabled.
            if let self,
               case .allow = decision,
               !self.specialErrorPageNavigationHandler.isSpecialErrorPageRequest {
                self.specialErrorPageNavigationHandler.handleDecidePolicy(for: navigationAction, webView: webView)
            }
            wrappedHandler(decision)
        }
    }
    // swiftlint:enable cyclomatic_complexity

    func shouldWaitUntilContentBlockingIsLoaded(_ completion: @Sendable @escaping @MainActor (Bool) -> Void,
                                                for url: URL,
                                                isMainFrame: Bool = true,
                                                setupWaitID: UUID? = nil) -> Bool {
        // Ensure Content Blocking Assets (WKContentRuleList&UserScripts) are installed
        let shouldWait = Self.shouldWaitForContentBlockingAssets(
            assetsInstalled: userContentController.contentBlockingAssetsInstalled,
            contentBlockingEnabled: privacyConfigurationManager.privacyConfig.isEnabled(featureKey: .contentBlocking),
            sitePermissionsEnabled: isSitePermissionsEnabled,
            geolocationScriptInstalled: userScripts?.geolocationUserScript != nil,
            isDuckDuckGoSearch: url.isDuckDuckGoSearch
        )
        if !shouldWait {
            return false
        }

        rulesCompilationMonitor.beginStage(.contentBlocking, for: setupWaitID)
        guard isSitePermissionsEnabled else {
            // iOS 15 has no site permissions, so it keeps the existing content-blocking wait.
            if isMainFrame {
                startContentBlockingWaitTimeoutPixel(until: userContentController.$contentBlockingAssets.filter { $0 != nil })
            }
            // Retains the tab until assets install: tab deinit stops asset delivery and would strand WebKit's decision.
            Task {
                showProgressIndicator()
                await userContentController.awaitContentBlockingAssetsInstalled()
                rulesCompilationMonitor.endStage(for: setupWaitID)
                completion(true)
            }
            return true
        }

        // Geolocation must be installed before the first document, including SERP and content-blocking-off loads.
        // Like the legacy wait, this has no deadline: a slow rules compile means a slow load, not an error page.
        // Stop, a replacing navigation and tab teardown cancel these tasks, which resolves WebKit's pending decisions.
        showProgressIndicator()
        let waitID = UUID()
        let geolocationInstalled = userContentController.$contentBlockingAssets
            .filter { ($0?.userScripts as? UserScripts)?.geolocationUserScript != nil }
        if isMainFrame {
            startContentBlockingWaitTimeoutPixel(until: geolocationInstalled)
        }
        sitePermissionsState.contentBlockingWaitTasks[waitID] = Task { [weak state = sitePermissionsState, rulesCompilationMonitor] in
            // The assets publisher never finishes, so this returns nil only when the wait is cancelled.
            let isReady = await geolocationInstalled.values.first { _ in true } != nil
            let isCurrentWait = state?.contentBlockingWaitTasks.removeValue(forKey: waitID) != nil
            guard isReady, !Task.isCancelled, isCurrentWait else {
                // Cancelled, or replaced by a newer wait that owns the stage; the navigation's outcome is reported elsewhere.
                completion(false)
                return
            }
            if isMainFrame {
                state?.contentBlockingWaitTimeoutPixel = nil
            }
            rulesCompilationMonitor.endStage(for: setupWaitID)
            completion(true)
        }
        return true
    }

    /// Counts main-frame navigations still waiting for content blocking assets after the timeout in the foreground:
    /// the stall that could otherwise block page loads indefinitely. Any cancelled wait cancels this too.
    private func startContentBlockingWaitTimeoutPixel<Ready: Publisher>(until ready: Ready) where Ready.Failure == Never {
        let notificationCenter = contentBlockingWaitNotificationCenter
        let timeout = contentBlockingWaitPixelTimeout
        // Each return to the foreground restarts the timeout, so time in the background never counts.
        sitePermissionsState.contentBlockingWaitTimeoutPixel = notificationCenter.publisher(for: UIApplication.didEnterBackgroundNotification)
            .map { _ in false }
            .merge(with: notificationCenter.publisher(for: UIApplication.willEnterForegroundNotification).map { _ in true })
            .prepend(UIApplication.shared.applicationState != .background)
            .map { isForeground in
                isForeground
                    ? Just(()).delay(for: .seconds(timeout), scheduler: DispatchQueue.main).eraseToAnyPublisher()
                    : Empty(completeImmediately: false).eraseToAnyPublisher()
            }
            .switchToLatest()
            .prefix(untilOutputFrom: ready)
            .first()
            .sink(receiveCompletion: { [weak state = sitePermissionsState] _ in
                state?.contentBlockingWaitTimeoutPixel = nil
            }, receiveValue: { [pixelFiring] in
                pixelFiring?.fire(ContentBlockingPixel.rulesCompilationTimeout, frequency: .dailyAndCount)
            })
    }

    private func decidePolicyFor(navigationAction: WKNavigationAction, completion: @escaping (TabNavigationDecision) -> Void) {
        let allowDecision = determineAllowDecision()

        if navigationAction.navigationType == .linkActivated {
            delegate?.tabDidEngageWithPage(self)
        }

        let tld = storageCache.tld
        
        // If WKNavigationAction requests to shouldPerformDownload prepare for handling it in decidePolicyFor:navigationResponse:
        recentNavigationActionShouldPerformDownloadURL = navigationAction.shouldPerformDownload ? navigationAction.request.url : nil

        if navigationAction.isTargetingMainFrame {
            httpsUpgradeTracker.willNavigate(mainFrameTo: navigationAction.request.url)
        }

        if navigationAction.isTargetingMainFrame
            && tld.domain(navigationAction.request.mainDocumentURL?.host) != tld.domain(lastUpgradedURL?.host) {
            lastUpgradedURL = nil
            privacyInfo?.connectionUpgradedTo = nil
        }

        guard navigationAction.request.mainDocumentURL != nil else {
            completion(allowDecision)
            return
        }

        guard let url = navigationAction.request.url else {
            completion(allowDecision)
            return
        }

        if navigationAction.isTargetingMainFrame, navigationAction.navigationType == .backForward {
            adClickAttributionLogic.onBackForwardNavigation(mainFrameURL: webView.url)
        }

        let schemeType = SchemeHandler.schemeType(for: url)
        self.blobDownloadTargetFrame = nil

        if safariRedirectHandler.handleRedirect(to: url, isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true) {
            completion(.cancel)
            return
        }

        switch schemeType {
        case .allow:
            completion(.allow(appLinks: .enabled))
            return

        case .navigational:
            performNavigationFor(url: url,
                                 navigationAction: navigationAction,
                                 allowDecision: allowDecision,
                                 completion: completion)

        case .external(let action):
            performExternalNavigationFor(url: url, action: action)
            completion(.cancel)

        case .blob:
            performBlobNavigation(navigationAction, completion: completion)
        
        case .duck:
            handleDuckNavigation(navigationAction, to: url)
            completion(.cancel)

        case .unknown:
            if navigationAction.navigationType == .linkActivated {
                openExternally(url: url)
            } else {
                presentOpenInExternalAppAlert(url: url)
            }
            completion(.cancel)
        }
    }

    private func inferLoadContext(for navigationAction: WKNavigationAction) -> BrokenSiteReport.OpenerContext? {
        guard navigationAction.navigationType != .reload else { return nil }
        guard let currentUrl = webView.url, let newUrl = navigationAction.request.url else { return nil }

        if currentUrl.isDuckDuckGoSearch && !newUrl.isDuckDuckGoSearch {
            return .serp
        } else {
            switch navigationAction.navigationType {
            case .linkActivated, .other, .formSubmitted:
                return .navigation
            default:
                return nil
            }
        }
    }

    private func performNavigationFor(url: URL,
                                      navigationAction: WKNavigationAction,
                                      allowDecision: TabNavigationDecision,
                                      completion: @escaping (TabNavigationDecision) -> Void) {

        // when navigating to a request with basic auth username/password, cache it and redirect to a trimmed URL
        if navigationAction.isTargetingMainFrame,
           let credential = url.basicAuthCredential {
            var newRequest = navigationAction.request
            newRequest.url = url.removingBasicAuthCredential()
            self.urlProvidedBasicAuthCredential = (credential, newRequest.url!)

            completion(.cancel)
            self.load(urlRequest: newRequest)
            return

        } else if let urlProvidedBasicAuthCredential,
                  url != urlProvidedBasicAuthCredential.url {
            self.urlProvidedBasicAuthCredential = nil
        }

        inferredOpenerContext = inferLoadContext(for: navigationAction)

        if shouldReissueSearch(for: url) {
            reissueSearchWithRequiredParams(for: url)
            completion(.cancel)
            return
        }

        if shouldReissueDDGStaticNavigation(for: url) {
            reissueNavigationWithSearchHeaderParams(for: url)
            completion(.cancel)
            return
        }

        if isNewTargetBlankRequest(navigationAction: navigationAction) {
            // This will fallback to native WebView handling through webView(_:createWebViewWith:for:windowFeatures:)
            completion(allowDecision)
            return
        }

        if case .allow = allowDecision, navigationAction.isTargetingMainFrame {
            if shouldUseSafariOnlyUserAgentForNextMainFrameNavigation {
                webView.customUserAgent = userAgentManager.safariOnlyUserAgent(isDesktop: tabModel.isDesktop)
                shouldUseSafariOnlyUserAgentForNextMainFrameNavigation = false
            } else {
                userAgentManager.update(webView: webView, isDesktop: tabModel.isDesktop, url: url)
            }
        }

        if !privacyConfigurationManager.privacyConfig.isProtected(domain: url.host) {
            completion(allowDecision)
            return
        }

        if shouldUpgradeToHttps(url: url, navigationAction: navigationAction) {
            upgradeToHttps(url: url, allowDecision: allowDecision, completion: completion)
        } else {
            completion(allowDecision)
        }
    }

    private func upgradeToHttps(url: URL,
                                allowDecision: TabNavigationDecision,
                                completion: @escaping (TabNavigationDecision) -> Void) {
        httpsUpgradeTask = Task {
            let result = await PrivacyFeatures.httpsUpgrade.upgrade(url: url)
            guard !Task.isCancelled, !isLinkAttachmentPageRetired else {
                completion(.cancel)
                return
            }
            switch result {
            case let .success(upgradedUrl):
                if lastUpgradedURL != upgradedUrl {
                    lastUpgradedURL = upgradedUrl
                    privacyInfo?.connectionUpgradedTo = upgradedUrl
                    load(url: upgradedUrl, didUpgradeURL: true)
                    completion(.cancel)
                } else {
                    completion(allowDecision)
                }
            case .failure:
                completion(allowDecision)
            }
        }
    }

    private func shouldUpgradeToHttps(url: URL, navigationAction: WKNavigationAction) -> Bool {
        return url.isHttp && url.port == nil && !failingUrls.contains(url.host ?? "") && navigationAction.isTargetingMainFrame
    }

    private func performExternalNavigationFor(url: URL, action: SchemeHandler.Action) {
        switch action {
        case .open:
            openExternally(url: url)
        case .askForConfirmation:
            presentOpenInExternalAppAlert(url: url)
        case .cancel:
            break
        }
    }
    
    private func isNewTargetBlankRequest(navigationAction: WKNavigationAction) -> Bool {
        return navigationAction.navigationType == .linkActivated && navigationAction.targetFrame == nil
    }

    private func determineAllowDecision() -> TabNavigationDecision {
        if preventUniversalLinksOnce || !AppUserDefaults().allowUniversalLinks {
            return .allow(appLinks: .disabled)
        }
        return .allow(appLinks: .enabled)
    }
    
    private func showErrorNow() {
        guard let error = lastError as NSError? else { return }
        hideProgressIndicator()
        ViewHighlighter.hideAll()

        if !(error.failedUrl?.isCustomURLScheme() ?? false) {
            url = error.failedUrl
            showError(message: error.localizedDescription)
            if OfflineGame.isOffline(error), isOfflineGamesEnabled {
                showOfflineGameButton()
            }
            PixelKit.fire(Pixel.Event.webViewErrorPageShown)
        }

        webpageDidFailToLoad()
        checkForReloadOnError()
    }
    
    func dismissKeyboardIfPresent() {
        self.webView.evaluateJavaScript("document.activeElement?.blur()")
    }

    /// A pending field tap can restore focus after blur, so observe keyboard appearances while the prompt is presented.
    func prepareForAutofillPrompt(_ promptViewController: UIViewController) {
        autofillPromptKeyboardHandler.startObserving(for: promptViewController, webView: webView)
        dismissKeyboardIfPresent()
    }

    private func showLoginDetails(with account: SecureVaultModels.WebsiteAccount, source: AutofillSettingsSource) {
        delegate?.tab(self, didRequestAutofillLogins: account, source: source, extensionPromotionManager: extensionPromotionManager)
    }
    
    @objc private func dismissLoginDetails() {
        dismiss(animated: true)
    }

    private func registerForAutofillNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(autofillBreakageReport),
                                               name: .autofillFailureReport,
                                               object: nil)
    }

    private func registerForResignActive() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onApplicationWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
    }

    private func unregisterFromResignActive() {
        NotificationCenter.default.removeObserver(
            self,
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
    }

    private func registerForCreditCardAutofillKeyboardNotifications() {
        if isCreditCardAutofillEnabled() {
            NotificationCenter.default.addObserver(self,
                                                   selector: #selector(creditCardAutofillKeyboardDidHide),
                                                   name: UIResponder.keyboardDidHideNotification,
                                                   object: nil)
        }
    }

    private func unregisterFromKeyboardNotifications() {
        autofillPromptKeyboardHandler.stopObserving()

        NotificationCenter.default.removeObserver(
            self,
            name: UIResponder.keyboardDidHideNotification,
            object: nil
        )
    }

    @objc private func autofillBreakageReport(_ notification: Notification) {
        guard let tabUid = notification.userInfo?[AutofillLoginListViewModel.UserInfoKeys.tabUid] as? String,
              tabUid == tabModel.uid,
              let url = webView.url?.normalized() else {
            return
        }

        let parameters: [String: String] = [
            "website": url.absoluteString,
            "language": Locale.current.languageCode ?? "en",
            "autofill_enabled": appSettings.autofillCredentialsEnabled ? "true" : "false",
            "privacy_protection": (privacyInfo?.isFor(self.url) ?? false) ? "true" : "false",
            "email_protection": (emailManager?.isSignedIn ?? false) ? "true" : "false",
            "never_prompt": autofillNeverPromptWebsitesManager.hasNeverPromptWebsitesFor(domain: url.host ?? url.absoluteString) ? "true" : "false"
        ]

        PixelKit.fire(Pixel.Event.autofillLoginsReportFailure, options: .parameters(parameters))

        ActionMessageView.present(message: UserText.autofillSettingsReportNotWorkingSentConfirmation)
    }

    @objc private func creditCardAutofillKeyboardDidHide(_ notification: Notification) {
        if !fillCreditCardsPromptIsPresenting && isTabCurrentlyPresented() {
            autofillUserScript?.cancelAllPendingReplies()
            cleanupInputAccessoryView()
        }
    }

}

// MARK: - Downloads
extension TabViewController {

    private func performBlobNavigation(_ navigationAction: WKNavigationAction,
                                       completion: @escaping (TabNavigationDecision) -> Void) {
        self.blobDownloadTargetFrame = navigationAction.targetFrame
        completion(.allow(appLinks: .enabled))
    }

    private var downloadOrigin: DownloadOrigin {
        guard !tabModel.fireTab else { return .fire }
        var host = webView.backForwardList.currentItem?.safeURL?.host
        if host == nil, let openingTab, !openingTab.tabModel.fireTab {
            host = openingTab.webView?.backForwardList.currentItem?.safeURL?.host
        }
        return .regular(siteDomain: DownloadMetadataStore.normalizedSite(host))
    }

    private func startDownload(with navigationResponse: WKNavigationResponse, origin: DownloadOrigin) async -> (responsePolicy: WKNavigationResponsePolicy, download: Download?) {
        let downloadManager = AppDependencyProvider.shared.downloadManager
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        let url = navigationResponse.response.url!

        if case .blob = SchemeHandler.schemeType(for: url) {
            return (.download, nil)
        } else {
            // ICS files must persist; other auto-previewable types stay temporary.
            let persistICS = FilePreviewHelper.shouldPersistInDownloads(
                mimeType: MIMEType(from: navigationResponse.response.mimeType),
                url: navigationResponse.response.url,
                filename: navigationResponse.response.suggestedFilename
            )
            do {
                if let download = try downloadManager.makeDownload(navigationResponse: navigationResponse,
                                                                    cookieStore: cookieStore,
                                                                    temporary: persistICS ? false : nil,
                                                                    origin: origin) {
                    downloadManager.startDownload(download)
                    return (.cancel, download)
                }
            } catch let error as DownloadError {
                Logger.general.error("Failed to create download: \(error.localizedDescription, privacy: .public)")
                DispatchQueue.main.async {
                    let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
                    ActionMessageView.present(message: UserText.messageDownloadFailed,
                                              presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom))
                }
            } catch {
                assertionFailure("Expected DownloadError")
                Logger.general.error("Failed to create download: Unkown Error)")
            }
            
        }

        return (.cancel, nil)
    }

    /**
     Some files might be previewed by webkit but in order to share them
     we need to download them first.
     This method stores the temporary download or clears it if necessary
     
     - Returns: Navigation policy or nil if it is not a download
     */
    private func setupOrClearTemporaryDownload(for response: URLResponse) -> WKNavigationResponsePolicy? {
        let downloadManager = AppDependencyProvider.shared.downloadManager
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        guard response.url != nil,
              let downloadMetaData = try? downloadManager.downloadMetaData(for: response),
              !downloadMetaData.mimeType.isHTML,
              let download = try? downloadManager.makeDownload(response: response,
                                                               cookieStore: cookieStore,
                                                               temporary: true,
                                                               origin: downloadOrigin)
        else {
            temporaryDownloadForPreviewedFile?.cancel()
            temporaryDownloadForPreviewedFile = nil
            return nil
        }

        temporaryDownloadForPreviewedFile = download
        return .allow
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        let origin = downloadOrigin
        let delegate = InlineWKDownloadDelegate()
        // temporary delegate held strongly in callbacks
        // after destination decision WKDownload delegate will be set
        // to a WKDownloadSession and passed to Download Manager
        delegate.decideDestinationCallback = { [weak self] _, _, suggestedFilename, callback in
            withExtendedLifetime(delegate) {
                let downloadManager = AppDependencyProvider.shared.downloadManager
                guard let self = self,
                      let downloadMetadata = try? downloadManager.downloadMetaData(for: navigationResponse.response,
                                                                                   suggestedFilename: suggestedFilename)
                else {
                    callback(nil)
                    delegate.decideDestinationCallback = nil
                    delegate.downloadDidFailCallback = nil
                    self?.blobDownloadTargetFrame = nil
                    return
                }

                if self.shouldTriggerDownloadAction(for: navigationResponse) && !FilePreviewHelper.canAutoPreviewMIMEType(downloadMetadata.mimeType) {
                    // Show alert to the file download
                    self.presentSaveToDownloadsAlert(with: downloadMetadata) { [weak self] in
                        guard let self else {
                            callback(nil)
                            return
                        }
                        callback(self.transfer(download,
                                               to: downloadManager,
                                               with: navigationResponse.response,
                                               suggestedFilename: suggestedFilename,
                                               isTemporary: false,
                                               origin: origin))
                    } cancelHandler: {
                        callback(nil)
                    }

                    self.temporaryDownloadForPreviewedFile = nil
                } else {
                    // Showing file in the webview or in preview view
                    if FilePreviewHelper.canAutoPreviewMIMEType(downloadMetadata.mimeType) {
                        // If FilePreviewHelper can handle format we do not need to load as it will be handled by setting
                        // temporaryDownloadForPreviewedFile and mostRecentAutoPreviewDownloadID
                    } else if navigationResponse.canShowMIMEType {
                        // To load BLOB in web view we need to restart the request loading as it was interrupted by .download callback
                        self.webView.load(navigationResponse.response.url!, in: self.blobDownloadTargetFrame)
                    }
                    callback(self.transfer(download,
                                           to: downloadManager,
                                           with: navigationResponse.response,
                                           suggestedFilename: suggestedFilename,
                                           isTemporary: true,
                                           origin: origin))
                }

                delegate.decideDestinationCallback = nil
                delegate.downloadDidFailCallback = nil
                self.blobDownloadTargetFrame = nil
            }
        }
        delegate.downloadDidFailCallback = { _, _, _ in
            withExtendedLifetime(delegate) {
                delegate.decideDestinationCallback = nil
                delegate.downloadDidFailCallback = nil
            }
        }
        download.delegate = delegate
    }

    private func transfer(_ download: WKDownload,
                          to downloadManager: DownloadManager,
                          with response: URLResponse,
                          suggestedFilename: String,
                          isTemporary: Bool,
                          origin: DownloadOrigin) -> URL? {

        let downloadSession = WKDownloadSession(download)
        let download: Download?
        do {
            download = try downloadManager.makeDownload(response: response,
                                                    suggestedFilename: suggestedFilename,
                                                    downloadSession: downloadSession,
                                                    cookieStore: nil,
                                                    temporary: isTemporary,
                                                    origin: origin)
        } catch let error as DownloadError {
            Logger.general.error("Failed to transfer download: \(error.description, privacy: .public)")
            DispatchQueue.main.async {
                let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
                ActionMessageView.present(message: UserText.messageDownloadFailed,
                                          presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom))
            }
            return nil
        } catch {
            assertionFailure("Expected DownloadError")
            Logger.general.error("Failed to transfer download: Unkown Error)")
            return nil
        }

        self.temporaryDownloadForPreviewedFile = isTemporary ? download : nil
        self.mostRecentAutoPreviewDownloadID = isTemporary ? download?.id : nil
        if let download = download {
            downloadManager.startDownload(download)
        }

        return downloadSession.localURL
    }

    private func presentSaveToDownloadsAlert(with downloadMetadata: DownloadMetadata,
                                             saveToDownloadsHandler: @escaping () -> Void,
                                             cancelHandler: @escaping (() -> Void)) {
        let alert = SaveToDownloadsAlert.makeAlert(downloadMetadata: downloadMetadata) {
            PixelKit.fire(Pixel.Event.downloadStarted,
                          options: .parameters([PixelParameters.canAutoPreviewMIMEType: "0"]))

            if downloadMetadata.mimeType != .octetStream {
                let mimeType = downloadMetadata.mimeTypeSource
                PixelKit.fire(Pixel.Event.downloadStartedDueToUnhandledMIMEType,
                              options: .parameters([PixelParameters.mimeType: mimeType]))
            }

            saveToDownloadsHandler()
        } cancelHandler: {
            cancelHandler()
        }
        DispatchQueue.main.async {
            self.present(alert, animated: true)
        }
    }

    enum SaveToDownloadsResult {
        case success
        case cancelled
    }

    private func presentSaveToDownloadsAlert(with downloadMetadata: DownloadMetadata) async -> SaveToDownloadsResult {
        await withCheckedContinuation { continuation in
            presentSaveToDownloadsAlert(
                with: downloadMetadata,
                saveToDownloadsHandler: {
                    continuation.resume(returning: .success)
                }, cancelHandler: {
                    continuation.resume(returning: .cancelled)
                }
            )
        }
    }

    private func registerForDownloadsNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(downloadDidStart),
                                               name: .downloadStarted,
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector:
                                                #selector(downloadDidFinish),
                                               name: .downloadFinished,
                                               object: nil)
    }

    @objc private func downloadDidStart(_ notification: Notification) {
        guard let download = notification.userInfo?[DownloadManager.UserInfoKeys.download] as? Download,
              !download.temporary,
              !FilePreviewHelper.handlesDownloadNatively(mimeType: download.mimeType,
                                                         url: download.url,
                                                         filename: download.filename)
        else { return }

        let attributedMessage = DownloadActionMessageViewHelper.makeDownloadStartedMessage(for: download)

        DispatchQueue.main.async {
            ActionMessageView.present(message: attributedMessage, numberOfLines: 2, actionTitle: UserText.actionGenericShow,
                                      presentationLocation: .withBottomBar(andAddressBarBottom: self.appSettings.currentAddressBarPosition.isBottom),
                                      onAction: {
                PixelKit.fire(Pixel.Event.downloadsListOpened,
                              options: .parameters([PixelParameters.originatedFromMenu: "0"]))
                self.delegate?.tabDidRequestDownloads(tab: self)
            })
        }
    }

    @objc private func downloadDidFinish(_ notification: Notification) {
        if let error = notification.userInfo?[DownloadManager.UserInfoKeys.error] as? Error {
            let nserror = error as NSError
            let downloadWasCancelled = nserror.domain == "NSURLErrorDomain" && nserror.code == -999

            if !downloadWasCancelled {
                let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
                ActionMessageView.present(message: UserText.messageDownloadFailed,
                                          presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom))
            }

            return
        }

        guard let download = notification.userInfo?[DownloadManager.UserInfoKeys.download] as? Download else { return }

        DispatchQueue.main.async {
            let handledNatively = FilePreviewHelper.handlesDownloadNatively(mimeType: download.mimeType,
                                                                            url: download.location,
                                                                            filename: download.filename)
            if !download.temporary && !handledNatively {
                let attributedMessage = DownloadActionMessageViewHelper.makeDownloadFinishedMessage(for: download)
                let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
                ActionMessageView.present(message: attributedMessage, numberOfLines: 2, actionTitle: UserText.actionGenericShow,
                                          presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom),
                                          onAction: {
                    PixelKit.fire(Pixel.Event.downloadsListOpened,
                                  options: .parameters([PixelParameters.originatedFromMenu: "0"]))
                    self.delegate?.tabDidRequestDownloads(tab: self)
                })
            } else {
                self.previewDownloadedFileIfNecessary(download)
            }
        }
    }

    private func previewDownloadedFileIfNecessary(_ download: Download) {
        let canAutoPreview = FilePreviewHelper.canAutoPreview(mimeType: download.mimeType,
                                                              url: download.location,
                                                              filename: download.filename)
        guard let delegate = self.delegate,
              delegate.tabCheckIfItsBeingCurrentlyPresented(self),
              canAutoPreview,
              let fileHandler = FilePreviewHelper.fileHandlerForDownload(download, viewController: self)
        else { return }

        if mostRecentAutoPreviewDownloadID == download.id {
            retainCalendarPreviewIfNeeded(fileHandler)
            retainContactPreviewIfNeeded(fileHandler)
            fileHandler.preview()
        } else {
            let pixelParameters = [PixelParameters.mimeType: download.mimeType.rawValue,
                                   PixelParameters.downloadListCount: "\(AppDependencyProvider.shared.downloadManager.downloadList.count)"]
            PixelKit.fire(Pixel.Event.downloadTriedToPresentPreviewWithoutTab, options: .parameters(pixelParameters))
        }
    }

    private func retainCalendarPreviewIfNeeded(_ fileHandler: FilePreview) {
        guard let calendarHandler = fileHandler as? CalendarEventPreviewHelper else { return }
        pendingCalendarPreview = calendarHandler
        calendarHandler.onDismiss = { [weak self] in
            self?.pendingCalendarPreview = nil
        }
        calendarHandler.onSaved = { [weak self] in
            self?.showFileHandlerAddedToast(message: UserText.icsEventAddedToCalendar)
        }
        calendarHandler.onFailure = { [weak self] failure in
            self?.showCalendarAddFailureToast(for: failure)
        }
    }

    private func retainContactPreviewIfNeeded(_ fileHandler: FilePreview) {
        guard let contactHandler = fileHandler as? ContactPreviewHelper else { return }
        pendingContactPreview = contactHandler
        contactHandler.onDismiss = { [weak self] in
            self?.pendingContactPreview = nil
        }
        contactHandler.onSaved = { [weak self] in
            self?.showFileHandlerAddedToast(message: UserText.vcardContactAdded)
        }
        contactHandler.onParseFailure = { [weak self] in
            self?.showFileHandlerFailureToast(message: UserText.vcardAddContactParseFailure)
        }
    }

    private func showCalendarAddFailureToast(for failure: CalendarEventPreviewHelper.Failure) {
        let message: String
        switch failure {
        case .multipleEvents:
            message = UserText.icsAddToCalendarMultipleEvents
        case .unrecognizedTimeZone:
            message = UserText.icsAddToCalendarUnrecognizedTimeZone
        case .parseFailure:
            message = UserText.icsAddToCalendarParseFailure
        }
        showFileHandlerFailureToast(message: message)
    }

    /// Success toast for an imported file (calendar event added, contact added, etc.).
    private func showFileHandlerAddedToast(message: String) {
        ActionMessageView.present(
            message: message,
            presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom)
        )
    }

    private func showFileHandlerFailureToast(message: String) {
        ActionMessageView.present(
            message: message,
            actionTitle: UserText.actionGenericShow,
            presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom),
            duration: 10,
            onAction: { [weak self] in
                self?.openDownloadsFromToast()
            }
        )
    }

    private func openDownloadsFromToast() {
        PixelKit.fire(Pixel.Event.downloadsListOpened,
                      options: .parameters([PixelParameters.originatedFromMenu: "0"]))
        let openDownloads = { [weak self] in
            guard let self else { return }
            self.delegate?.tabDidRequestDownloads(tab: self)
        }
        if let presented = presentedViewController {
            presented.dismiss(animated: true, completion: openDownloads)
        } else {
            openDownloads()
        }
    }
}

// MARK: - WKUIDelegate
extension TabViewController: WKUIDelegate {

    public func webView(_ webView: WKWebView,
                        createWebViewWith configuration: WKWebViewConfiguration,
                        for navigationAction: WKNavigationAction,
                        windowFeatures: WKWindowFeatures) -> WKWebView? {
        return delegate?.tab(self,
                             didRequestNewWebViewWithConfiguration: configuration,
                             for: navigationAction,
                             inheritingAttribution: adClickAttributionLogic.state)
    }

    func webViewDidClose(_ webView: WKWebView) {
        if openedByPage {
            delegate?.tabDidRequestClose(self)
        }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        handleWebContentProcessDidTerminate(webView, reasonName: nil)
    }

    // WebKit invokes this in place of `webViewWebContentProcessDidTerminate(_:)` when a termination
    // reason is available, so it must reproduce that method's reporting and recovery in full.
    @objc(_webView:webContentProcessDidTerminateWithReason:)
    public func webView(_ webView: WKWebView, webContentProcessDidTerminateWith reason: Int) {
        handleWebContentProcessDidTerminate(webView, reasonName: WKProcessTerminationReason(rawValue: reason)?.pixelName ?? "unknown")
    }

    private func handleWebContentProcessDidTerminate(_ webView: WKWebView, reasonName: String?) {
        guard !findInPageImplementation.isDelegateSessionExperiment || webView === self.webView else { return }
        // Before the delegate call below, which can start the next termination reload.
        terminationReloadMonitor.didTerminate()

        if webView === self.webView {
            userScriptScope.webContentProcessTerminated()
            userScripts?.aiChatUserScript.browserToolsDocumentProcessDidTerminate()
            closeDelegateSessionFindInPage()
            firstPaintCover.cancel()
            cancelPendingAIChatTabAttachmentPrompt()
            cancelWebExtensionNavigationWait()
            freezeMonitor.end(.terminated)
        }

        pageContextProcessTerminated = true
        pageContextLoadedNavigationID = nil
        pageContextNavigationID = UUID()
        pageContextInitialRequestPending = false
        pageContextNavigationInProgress = false
        pageContextRestoredPageNeedsLoad = false
        pageContextProcessTerminations.send()
        pageContextPageChanges.send()

        if #available(iOS 18.4, *) {
            webExtensionManagerProvider()?.cpmMessagingHealthMonitor.handle(.webContentProcessTerminated(tabIdentifier: tabModel.uid))
        }
        sitePermissionsWebContentProcessDidTerminate(webView)
        userScripts?.selectionFrameScript.reset()

        let isDuckAITab = webView.url?.isDuckAIURL == true
        if isDuckAITab {
            PixelKit.fire(Pixel.Event.aiChatTabDidTerminate, frequency: .dailyAndCount, options: .parameters([:]))
        }
        PixelKit.fire(Pixel.Event.webKitDidTerminate, frequency: .dailyAndStandard)
        BlankFrameOptimizationsExperiment.fireTabTerminatedMetric()

        if let reasonName {
            PixelKit.fire(Pixel.Event.webContentProcessTerminated(reason: reasonName), frequency: .dailyAndCount)
            if isDuckAITab {
                PixelKit.fire(Pixel.Event.aiChatWebContentProcessTerminated(reason: reasonName), frequency: .dailyAndCount)
            }
        }

        delegate?.tabContentProcessDidTerminate(tab: self)
    }

    /// Recovers the current tab after its web content process terminated: shows the error page, or reloads the page
    /// with all user scripts or with fewer of them in subframes. `outcome.terminationCount` is the tab's kill count in
    /// the error page's time window, for pixels.
    func recoverFromTermination(_ outcome: TabTerminationRecovery, recovery: TerminationReloadMonitor.Recovery) {
        let termination = TerminationReloadMonitor.Termination(count: outcome.terminationCount)
        if outcome.action == .errorPage {
            showTabTerminationErrorPage(recovery: recovery, termination: termination)
            return
        }

        PixelKit.fire(Pixel.Event.webKitTerminationDidReloadCurrentTab, frequency: .dailyAndStandard)
        if url?.isDuckAIURL == true {
            PixelKit.fire(Pixel.Event.aiChatTabDidReloadAfterTermination, frequency: .dailyAndCount)
        }

        // User scripts for this reload. The result pixel reports the attempt.
        let mode: TerminationReloadMonitor.Mode = outcome.action == .reducedReload ? .reduced : .normal
        beginTerminationReload(.init(recovery: recovery, mode: mode, termination: termination))
        reload()
    }

    /// Call right before reloading after a web content process termination, to report how that reload ends.
    /// A reduced reload keeps only essential user scripts in subframes for the reloaded page.
    func beginTerminationReload(_ attempt: TerminationReloadMonitor.Attempt) {
        guard !userScriptScope.isMainFrameOnly else {
            terminationReloadMonitor.begin(.init(recovery: attempt.recovery, mode: .mainFrameOnly, termination: attempt.termination))
            limitNextReload(to: .mainFrameOnly)
            return
        }
        terminationReloadMonitor.begin(attempt)
        switch attempt.mode {
        case .normal:
            break
        case .reduced:
            limitNextReload(to: .essentialInSubframes)
        case .mainFrameOnly:
            limitNextReload(to: .mainFrameOnly)
        }
    }

    /// Limits user scripts in subframes for the next reload of the current page. Other navigations get all of them.
    func limitNextReload(to frameScope: UserContentController.UserScriptFrameScope, showsToast: Bool = false) {
        let currentItem = webView.backForwardList.currentItem
        let pageURL = currentItem?.safeURL ?? url
        // The page's Privacy Dashboard info was made with all user scripts.
        if let pageURL { previousPrivacyInfosByURL[pageURL] = nil }
        let isProtected = privacyConfigurationManager.privacyConfig.isProtected(domain: pageURL?.host)
        userScriptScope.arm(frameScope, item: currentItem, url: pageURL, showsToast: showsToast, pageWasProtected: isProtected)
    }


    /// Same registrable domain, or the same host when it has none.
    private static func isSameSite(_ url: URL, _ other: URL) -> Bool {
        guard let site = tld.eTLDplus1(url.host) else { return url.host == other.host }
        return site == tld.eTLDplus1(other.host)
    }

    // WebKit's hang detector calls this when the web content process stops answering for a few seconds.
    @objc(_webViewWebProcessDidBecomeUnresponsive:)
    func webViewWebProcessDidBecomeUnresponsive(_ webView: WKWebView) {
        // A page showing alert(), confirm() or prompt() cannot answer WebKit either, but it is waiting on the user.
        guard webView === self.webView, jsAlertView?.isShown != true else { return }
        freezeMonitor.didBecomeUnresponsive(freezePageContext(for: webView))
    }

    @objc(_webViewWebProcessDidBecomeResponsive:)
    func webViewWebProcessDidBecomeResponsive(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        freezeMonitor.processDidBecomeResponsive { completion in
            webView.evaluateJavaScript("1") { _, error in completion(error == nil) }
        }
    }

    /// The user asked to reload or leave the page; counted as an escape attempt while it is frozen.
    func userDidRequestNavigation() {
        freezeMonitor.didAttemptNavigation()
    }

    private func freezePageContext(for webView: WKWebView) -> WebContentHealthPixel.PageContext {
        let url = webView.url
        var hasWebExtension = false
        if #available(iOS 18.4, *), let webExtensionManager = webExtensionManagerProvider() {
            hasWebExtension = !webExtensionManager.loadedExtensions.isEmpty
        }
        return .init(surface: .init(url: url),
                     isLoading: webView.isLoading && !wasLoadingStoppedExternally,
                     isDesktopMode: tabModel.isDesktop,
                     isProtected: privacyConfigurationManager.privacyConfig.isProtected(domain: url?.host),
                     hasWebExtension: hasWebExtension)
    }
    
    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        
        guard canDisplayJavaScriptAlert else {
            completionHandler()
            return
        }
        
        let alert = WebJSAlert(domain: frame.safeRequest?.url?.host
                               // in case the web view is navigating to another host
                               ?? webView.backForwardList.currentItem?.safeURL?.host
                               ?? self.url?.absoluteString
                               ?? "",
                               message: message,
                               alertType: .alert(handler: completionHandler))
        self.present(alert)
    }
    
    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        
        guard canDisplayJavaScriptAlert else {
            completionHandler(false)
            return
        }
        
        let alert = WebJSAlert(domain: frame.safeRequest?.url?.host
                               // in case the web view is navigating to another host
                               ?? webView.backForwardList.currentItem?.safeURL?.host
                               ?? self.url?.absoluteString
                               ?? "",
                               message: message,
                               alertType: .confirm(handler: completionHandler))
        self.present(alert)
    }
    
    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        
        guard canDisplayJavaScriptAlert else {
            completionHandler(nil)
            return
        }
        
        let alert = WebJSAlert(domain: frame.safeRequest?.url?.host
                               // in case the web view is navigating to another host
                               ?? webView.backForwardList.currentItem?.safeURL?.host
                               ?? self.url?.absoluteString
                               ?? "",
                               message: prompt,
                               alertType: .text(handler: completionHandler,
                                                defaultText: defaultText))
        self.present(alert)
    }
    
}

// MARK: - UIGestureRecognizerDelegate
extension TabViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        isShowBarsTap(gestureRecognizer)
    }

    private func isShowBarsTap(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === showBarsTapGestureRecogniser,
              let chromeDelegate, chromeDelegate.isToolbarHidden, !chromeDelegate.isToolbarHiddenByUser else { return false }
        return isBottom(yPosition: gestureRecognizer.location(in: view).y)
    }

    private func isBottom(yPosition y: CGFloat) -> Bool {
        let webViewFrameInTabView = webView.convert(webView.bounds, to: view)
        let bottomOfWebViewInTabView = webViewFrameInTabView.maxY - webView.scrollView.contentInset.bottom

        return y > bottomOfWebViewInTabView
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherRecognizer: UIGestureRecognizer) -> Bool {
        // Claiming priority inserts this recognizer into the failure graph of every other tap
        // recognizer, including the multi-tap ones WKWebView installs over web content. Those hold
        // the second tap of a quick two-tap sequence back while they arbitrate, and it is dropped
        // rather than delivered - so typing on an on-screen keyboard loses alternate keypresses.
        // Claim nothing unless this tap could actually fire.
        guard isShowBarsTap(gestureRecognizer) else {
            return false
        }

        // Don't delay tap gestures that are inside the onboarding dialog
        if let daxContextualOnboardingController,
           let otherView = otherRecognizer.view,
           otherView.isDescendant(of: daxContextualOnboardingController.view) {
            return false
        }

        return otherRecognizer is UITapGestureRecognizer
    }

    func requestFindInPage() {
        pixelFiring?.fire(FindInPagePixel.opened, frequency: .daily)

        if #available(iOS 27.0, *), findInPageImplementation == .delegateSessionExperiment {
            if delegateSessionFindInPage == nil {
                delegateSessionFindInPage = DelegateSessionFindInPage(webView: webView, query: delegateSessionFindInPageQuery) { [weak self] query in
                    self?.tabModel.delegateSessionFindInPageQuery = query
                }
            }
            delegate?.tabDidRequestFindInPage(tab: self)
            return
        }
        if #available(iOS 16.0, *), findInPageImplementation == .system {
            webView.isFindInteractionEnabled = true
            let findInteraction = webView.findInteraction
            guard findInteraction?.isFindNavigatorVisible == false else { return }
            findInteraction?.searchText = (webView as? WebView)?.lastFindInPageQuery ?? ""
            findInteraction?.presentFindNavigator(showingReplace: false)
            (webView as? WebView)?.beginTrackingFindInPageQuery()
            return
        }

        guard findInPage == nil else { return }
        findInPage = FindInPage(webView: webView)
        delegate?.tabDidRequestFindInPage(tab: self)
    }

    func refresh() {
        requeryLogic.onRefresh()
        let url = reloadPage()

        refreshCountSinceLoad += 1
        if let url {
            AppDependencyProvider.shared.pageRefreshMonitor.register(for: url)
        }
    }

    /// Reloads the page, or retries the failed one, without counting it as a user refresh.
    @discardableResult
    private func reloadPage() -> URL? {
        userDidRequestNavigation()
        let url: URL?
        if isError || webView.url == nil {
            url = self.url
        } else {
            url = webView.url
        }

        if isError || webView.url == nil, let url = url {
            let retriesInitialPrompt = initialAIChatPromptSession.willRetryFailedNavigation()
            load(url: url, shouldCancelPendingAIChatTabAttachmentPrompt: webView.url != nil && !retriesInitialPrompt)
        } else {
            reload()
        }
        return url
    }

    func zoomIn() {
        applyTextZoomLevel(textZoomCoordinator.textZoomLevel(forHost: webView.url?.host).incremented())
    }

    func zoomOut() {
        applyTextZoomLevel(textZoomCoordinator.textZoomLevel(forHost: webView.url?.host).decremented())
    }

    func resetTextZoom() {
        applyTextZoomLevel(appSettings.defaultTextZoomLevel)
    }

    private func applyTextZoomLevel(_ level: TextZoomLevel) {
        textZoomCoordinator.set(textZoomLevel: level, forHost: webView.url?.host)
        textZoomCoordinator.onTextZoomChange(applyToWebView: webView)
    }

}

// MARK: - UserContentControllerDelegate
extension TabViewController: DaxEasterEggDelegate {
    
    func daxEasterEggHandler(_ handler: DaxEasterEggHandling, didFindLogoURL logoURL: String?, for pageURL: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            
            Logger.daxEasterEgg.debug("Handler found logo - Page: \(pageURL), Logo: \(logoURL ?? "nil")")
            self.delegate?.tab(self, didExtractDaxEasterEggLogoURL: logoURL)
        }
    }
}

extension TabViewController: UserContentControllerDelegate {

    var userScripts: UserScripts? {
        userContentController.contentBlockingAssets?.userScripts as? UserScripts
    }
    private var findInPageScript: FindInPageUserScript? {
        userScripts?.findInPageScript
    }
    private var autofillUserScript: AutofillUserScript? {
        userScripts?.autofillUserScript
    }

    func userContentController(_ userContentController: UserContentController,
                               didInstallContentRuleLists contentRuleLists: [String: WKContentRuleList],
                               userScripts: UserScriptsProvider,
                               updateEvent: ContentBlockerRulesManager.UpdateEvent) {
        guard let userScripts = userScripts as? UserScripts else { fatalError("Unexpected UserScripts") }

        userScripts.trackerProtectionSubfeature.delegate = self
        userScripts.autofillUserScript.emailDelegate = emailManager
        userScripts.autofillUserScript.vaultDelegate = vaultManager
        userScripts.autofillUserScript.passwordImportDelegate = credentialsImportManager
        userScripts.faviconScript.delegate = faviconUpdater
        userScripts.printingSubfeature.delegate = self
        userScripts.browserUiLockSubfeature.delegate = self
        if let mediaCaptureUserScript = userScripts.mediaCaptureUserScript {
            configureSitePermissionsMediaCapture(with: mediaCaptureUserScript)
        }
        userScripts.loginFormDetectionScript?.delegate = self
        userScripts.autoconsentUserScript.delegate = self
        userScripts.autoconsentUserScript.management = autoconsentManagement
        userScripts.contentScopeUserScript.delegate = self
        userScripts.registerEventHubSubfeature(eventHubWebEventsHandler)
        userScripts.serpSettingsUserScript.delegate = self
        userScripts.serpSettingsUserScript.setStore(keyValueStore)
        userScripts.serpSettingsUserScript.webView = webView
        configureSitePermissionsGeolocation(with: userScripts.geolocationUserScript)
        
        userScripts.aiChatUserScript.setFireModeProvider { [weak self] in self?.tabModel.fireTab ?? false }
        userScripts.aiChatUserScript.setFocusChatInputHandler { [weak self] in
            guard let self else { return }
            (self.parent as? MainViewController)?.focusUnifiedToggleInputForActiveChat(from: self.webView)
        }
        userScripts.duckAiNativeStorageUserScript?.fireModeStorageProvider = { [weak self] in
            guard let self else { return .notFireMode }
            return .resolve(isFireMode: self.tabModel.fireTab,
                            handler: self.duckAiFireModeStorageHandler)
        }
        aiChatContentHandler.setup(with: userScripts.aiChatUserScript, webView: webView, displayMode: .fullTab)
        if let browserToolsService, let browserToolScopeFactory,
           let webView, webView.configuration.userContentController === userContentController {
            if browserToolsPermissionPresenter == nil {
                browserToolsPermissionPresenter = AIChatToolPermissionPresenter { [weak self] in
                    guard let self, self.browserToolsSurfaceVisible, self.isTabCurrentlyPresented() else { return nil }
                    return .init(self)
                }
            }
            userScripts.aiChatUserScript.bindBrowserTools(to: browserToolsService, owner: tabModel,
                                                        presenter: browserToolsPermissionPresenter, makeScope: browserToolScopeFactory)
        }
        userScripts.aiChatUserScript.connectInitialPromptSession(initialAIChatPromptSession)
        userScripts.aiChatUserScript.setBrowserMenuAttachmentChatProvider { [weak self] in
            self?.tabModel.startedWithBrowserMenuAttachments == true
        }
        aiChatContextualSheetCoordinator.pageContextHandler.resubscribe()

        // Setup DaxEasterEgg handler only for DuckDuckGo search pages
        if daxEasterEggHandler == nil, let url = webView.url, url.isDuckDuckGoSearch {
            daxEasterEggHandler = DaxEasterEggHandler(webView: webView, logoCache: logoCache)
            daxEasterEggHandler?.delegate = self
        }

        // Special Error Page (SSL, Malicious Site protection)
        specialErrorPageNavigationHandler.setUserScript(userScripts.specialErrorPageUserScript)

        // Setup DuckPlayer Scripts
        userScripts.duckPlayer = duckPlayerNavigationHandler.duckPlayer

        // Set webView for legacy scripts only if not using native UI
        if duckPlayerNavigationHandler.duckPlayer.settings.nativeUI == false {
            userScripts.youtubeOverlayScript?.webView = webView
            userScripts.youtubePlayerUserScript?.webView = webView
        }
        
        breakageReportingSubfeature = BreakageReportingSubfeature(targetWebview: webView)
        userScripts.contentScopeUserScriptIsolated.registerSubfeature(delegate: breakageReportingSubfeature!)

        siteLoadingPerformanceSubfeature = SiteLoadingPerformanceSubfeature()
        userScripts.contentScopeUserScriptIsolated.registerSubfeature(delegate: siteLoadingPerformanceSubfeature!)

        installPageTranslationBridge(in: userScripts)

        adClickAttributionLogic.onRulesChanged(latestRules: ContentBlocking.shared.contentBlockingManager.currentRules)
        
        cachedMapper = nil
        cachedMapperVendor = nil
        cachedMapperAttributionTrackerData = nil

        let tdsKey = DefaultContentBlockerRulesListsSource.Constants.trackerDataSetRulesListName
        let notificationsTriggeringReload = [
            UserDefaultsFireproofing.Notifications.loginDetectionStateChanged,
            AppUserDefaults.Notifications.doNotSellStatusChange
        ]
        if updateEvent.changes[tdsKey]?.contains(.unprotectedSites) == true
            || notificationsTriggeringReload.contains(where: {
                updateEvent.changes[$0.rawValue]?.contains(.notification) == true
            }) {
            reloadAfterProtectionsChange()
        }
    }

    /// A page with limited user scripts keeps the limit unless our protections for its site changed.
    private func reloadAfterProtectionsChange() {
        let isProtected = privacyConfigurationManager.privacyConfig.isProtected(domain: url?.host)
        userScriptScope.armReloadKeepingLimit(item: webView.backForwardList.currentItem, url: webView.url ?? url,
                                              pageIsProtected: isProtected)
        reload()
    }

    @objc
    func onErrorPagePrimaryAction() {
        switch actionableErrorPage {
        case .safariRedirectLoop(let url):
            openExternally(url: makeXSafariHTTPSURL(from: url))
        case .tabTermination:
            let isReducedReloadOn = featureFlagger.isFeatureOn(.tabTerminationReducedReload)
            tabTerminationErrorPageInstrumentation.reloadSelected(reducedReload: isReducedReloadOn)
            terminationReloadMonitor.didReloadFromErrorPage()
            refresh()
        case .offlineGame:
            presentOfflineGames { [weak self] in self?.reloadPage() }
        case nil:
            return
        }
    }

    /// Reloads the page with all user scripts in the main frame only, until the tab leaves the page.
    /// Site protections and the Protections toggle stay as they are.
    @objc
    func onReloadWithoutProtectionsFromErrorPage() {
        guard case .tabTermination(let recovery, let termination) = actionableErrorPage, shouldOfferReloadWithoutProtections else { return }
        tabTerminationErrorPageInstrumentation.reloadWithoutProtectionsSelected()
        limitNextReload(to: .mainFrameOnly, showsToast: true)
        terminationReloadMonitor.begin(.init(recovery: recovery, mode: .mainFrameOnly, termination: termination))
        refresh()
    }

    private func showReducedProtectionsToastIfNeeded() {
        guard userScriptScope.consumeToast(), isTabCurrentlyPresented() else { return }
        ActionMessageView.present(message: UserText.tabTerminationReloadSucceededToastMessage,
                                  actionTitle: UserText.tabTerminationReloadSucceededToastDetailsButton,
                                  presentationLocation: .withBottomBar(andAddressBarBottom: appSettings.currentAddressBarPosition.isBottom),
                                  onAction: { [weak self] in self?.showPrivacyDashboard() })
    }

    private func handleDuckNavigation(_ navigationAction: WKNavigationAction, to url: URL) {
        guard navigationAction.isTargetingMainFrame else { return }
        guard url.host == OfflineGame.indexURL.host, isOfflineGamesEnabled else {
            duckPlayerNavigationHandler.handleDuckNavigation(navigationAction, webView: webView)
            return
        }
        // Only a load the app started (address bar, bookmark) opens the games, never a page navigating here.
        guard pendingNativeLoadURL?.scheme == url.scheme, pendingNativeLoadURL?.host == url.host else { return }
        pendingNativeLoadURL = nil
        // Like a URL tabURLInterceptor cancels: keep the tab's page, or close a tab that has none.
        self.url = webView.url
        presentOfflineGames { [weak self] in
            guard let self, self.currentlyLoadedURL == nil else { return }
            self.delegate?.tabDidRequestClose(self)
        }
    }

    // The games need BroadcastChannel, missing before iOS 15.4, and the app drops iOS 15 soon.
    private var isOfflineGamesEnabled: Bool {
        guard #available(iOS 16, *) else { return false }
        return featureFlagger.isFeatureOn(.offlineGames)
    }

    private func presentOfflineGames(onClose: (() -> Void)? = nil) {
        let games = OfflineGameViewController(dataStore: webView.configuration.websiteDataStore)
        games.onClose = onClose
        let navigation = UINavigationController(rootViewController: games)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    @objc
    func onReportBrokenSiteFromErrorPage() {
        let entryPoint: PrivacyDashboardEntryPoint
        switch actionableErrorPage {
        case .tabTermination:
            tabTerminationErrorPageInstrumentation.sendFeedbackSelected()
            entryPoint = .webKitTerminationErrorPage
        case .safariRedirectLoop:
            SafariRedirectPixel.reportBrokenSiteFromErrorPage.fireDailyAndCount()
            entryPoint = .errorPage
        case .offlineGame:
            presentOfflineGames { [weak self] in self?.reloadPage() }
            return
        case nil:
            return
        }

        delegate?.tabDidRequestReportBrokenSite(tab: self, entryPoint: entryPoint)
    }

}

// MARK: - TrackerProtectionSubfeatureDelegate
extension TabViewController: TrackerProtectionSubfeatureDelegate {

    func trackerProtectionShouldProcessTrackers(_ subfeature: TrackerProtectionSubfeature) -> Bool {
        return privacyInfo?.isFor(self.url) ?? false
    }

    private func makeMapper(attributionTrackerData: TrackerData?, vendor: String?) -> TrackerProtectionEventMapper? {
        if let cachedMapper,
           cachedMapperVendor == vendor,
           cachedMapperAttributionTrackerData == attributionTrackerData {
            return cachedMapper
        }

        let rules = ContentBlocking.shared.contentBlockingManager.currentRules
        let tdsName = DefaultContentBlockerRulesListsSource.Constants.trackerDataSetRulesListName
        guard let mainTrackerData = rules.first(where: { $0.name == tdsName })?.trackerData else { return nil }

        var supplementary: [TrackerData] = []
        if let attributionTrackerData {
            supplementary.append(attributionTrackerData)
        }

        let tld = AppDependencyProvider.shared.storageCache.tld
        let privacyConfig = ContentBlocking.shared.privacyConfigurationManager.privacyConfig
        let tempList = privacyConfig.tempUnprotectedDomains + privacyConfig.exceptionsList(forFeature: .contentBlocking)
        let mapper = TrackerProtectionEventMapper(tld: tld,
                                                  mainTrackerData: mainTrackerData,
                                                  supplementaryTrackerData: supplementary,
                                                  unprotectedSites: privacyConfig.userUnprotectedDomains,
                                                  tempList: tempList,
                                                  contentBlockingEnabled: privacyConfig.isEnabled(featureKey: .contentBlocking),
                                                  trackerAllowlist: privacyConfig.trackerAllowlist.entries)
        cachedMapper = mapper
        cachedMapperVendor = vendor
        cachedMapperAttributionTrackerData = attributionTrackerData
        return mapper
    }

    func trackerProtection(_ subfeature: TrackerProtectionSubfeature,
                           didObserveResource observation: TrackerProtectionSubfeature.ResourceObservation) {
        guard let mapper = makeMapper(attributionTrackerData: subfeature.currentAttributionTrackerData,
                                      vendor: subfeature.currentAdClickAttributionVendor) else { return }

        if let detected = mapper.classifyResource(observation,
                                                   adClickAttributionVendor: subfeature.currentAdClickAttributionVendor) {
            userScriptDetectedTracker(detected)
        } else if let thirdParty = mapper.makeThirdPartyRequest(from: observation) {
            privacyInfo?.trackerInfo.add(detectedThirdPartyRequest: thirdParty)
        }
    }

    func trackerProtection(_ subfeature: TrackerProtectionSubfeature,
                           didInjectSurrogate surrogate: TrackerProtectionSubfeature.SurrogateInjection) {
        guard let url = url,
              let mapper = makeMapper(attributionTrackerData: subfeature.currentAttributionTrackerData,
                                      vendor: subfeature.currentAdClickAttributionVendor),
              let detected = mapper.classifySurrogate(surrogate,
                                                      adClickAttributionVendor: subfeature.currentAdClickAttributionVendor),
              let host = mapper.surrogateHost(from: surrogate) else { return }

        // C-S-S always pairs `surrogateInjected` with a preceding `resourceObserved` for the same
        // URL, so `userScriptDetectedTracker` already ran via `didObserveResource`. Calling it
        // again here would double-count `privacyStats` and re-fire dax/attribution side-effects.
        privacyInfo?.trackerInfo.addInstalledSurrogateHost(host, for: detected, onPageWithURL: url)
    }

    fileprivate func userScriptDetectedTracker(_ tracker: DetectedRequest) {
        guard let url = url else { return }

        adClickAttributionLogic.onRequestDetected(request: tracker)

        if tracker.isBlocked && fireWoFollowUp {
            fireWoFollowUp = false
            PixelKit.fire(Pixel.Event.daxDialogsWithoutTrackersFollowUp)
        }

        privacyInfo?.trackerInfo.addDetectedTracker(tracker, onPageWithURL: url)

        guard tracker.isBlocked,
              let entityName = tracker.entityName else {
            return
        }

        Task {
            await privacyStats.recordBlockedTracker(entityName)
        }
    }
}

// MARK: - BrowserUiLockSubfeatureDelegate
extension TabViewController: BrowserUiLockSubfeatureDelegate {

    func browserUiLockSubfeature(_ subfeature: BrowserUiLockSubfeature, didChangeLocked isLocked: Bool) {
        let locksPullToRefresh = isLocked && privacyConfigurationManager.privacyConfig.isEnabled(featureKey: .browserUiLock)
        pullToRefreshViewAdapter?.setContentLocked(locksPullToRefresh)
        guard isBrowserUiLocked != isLocked else { return }
        isBrowserUiLocked = isLocked
        delegate?.tabDidChangeBrowserUiLock(self)
    }
}

// MARK: - PrintingSubfeatureDelegate
extension TabViewController: PrintingSubfeatureDelegate {

    func printingSubfeatureDidRequestPrint(for frameHandle: Any?, in webView: WKWebView?) {
        // Use explicit if-let to avoid type inference issues with IUO (WKWebView!)
        let targetWebView: WKWebView
        if let providedWebView = webView {
            targetWebView = providedWebView
        } else if let ownWebView = self.webView {
            targetWebView = ownWebView
        } else {
            return
        }

        let controller = UIPrintInteractionController.shared
        controller.printFormatter = targetWebView.viewPrintFormatter()
        controller.present(animated: true, completionHandler: nil)
    }

}

// MARK: - ContentScopeUserScriptDelegate
extension TabViewController: ContentScopeUserScriptDelegate {
    func contentScopeUserScript(_ script: BrowserServicesKit.ContentScopeUserScript, didReceiveDebugFlag debugFlag: String) {
        privacyInfo?.addDebugFlag(debugFlag)
    }
}

// MARK: - AutoconsentUserScriptDelegate
extension TabViewController: AutoconsentUserScriptDelegate {
    
    func autoconsentUserScript(consentStatus: CookieConsentInfo) {
        privacyInfo?.cookieConsentManaged = consentStatus
    }
}

@available(iOS 18.4, *)
extension PrivacyInfo {
    /// Dashboard state follows the page across query and fragment changes.
    func matchesForCPMDashboardState(_ refreshURL: URL) -> Bool {
        url.matchesCPMDashboardStatePage(refreshURL)
    }

    func updateCookieConsentManagedForWebExtensionDashboardState(url refreshURL: URL, consentStatus: ConsentStatusInfo) {
        guard matchesForCPMDashboardState(refreshURL) else {
            return
        }

        cookieConsentManaged = consentStatus.toCookieConsentInfo()
    }

}

// MARK: - ConsentStatusInfo to CookieConsentInfo Conversion

@available(iOS 18.4, *)
extension ConsentStatusInfo {
    func toCookieConsentInfo() -> CookieConsentInfo {
        CookieConsentInfo(
            consentManaged: consentManaged,
            cosmetic: cosmetic,
            optoutFailed: optoutFailed,
            selftestFailed: selftestFailed,
            consentReloadLoop: consentReloadLoop,
            consentRule: consentRule,
            consentHeuristicEnabled: consentHeuristicEnabled,
            cpmStage: cpmStage.flatMap(CookieConsentCPMStage.init(rawValue:)),
            cpmConfigVersion: cpmConfigVersion
        )
    }
}

// MARK: - AdClickAttributionLogicDelegate
extension TabViewController: AdClickAttributionLogicDelegate {

    func attributionLogic(_ logic: AdClickAttributionLogic,
                          didRequestRuleApplication rules: ContentBlockerRulesManager.Rules?,
                          forVendor vendor: String?) {
        let attributedTempListName = AdClickAttributionRulesProvider.Constants.attributedTempRuleListName

        guard privacyConfigurationManager.privacyConfig.isEnabled(featureKey: .contentBlocking)
        else {
            userContentController.removeLocalContentRuleList(withIdentifier: attributedTempListName)
            userScripts?.trackerProtectionSubfeature.currentAdClickAttributionVendor = nil
            userScripts?.trackerProtectionSubfeature.currentAttributionTrackerData = nil
            return
        }

        userScripts?.trackerProtectionSubfeature.currentAdClickAttributionVendor = vendor
        userScripts?.trackerProtectionSubfeature.currentAttributionTrackerData = rules?.trackerData

        let globalListName = DefaultContentBlockerRulesListsSource.Constants.trackerDataSetRulesListName
        let globalAttributionListName = AdClickAttributionRulesSplitter.blockingAttributionRuleListName(forListNamed: globalListName)

        if let rules, vendor != nil {
            userContentController.installLocalContentRuleList(rules.rulesList, identifier: attributedTempListName)
            try? userContentController.disableGlobalContentRuleList(withIdentifier: globalAttributionListName)
        } else if vendor == nil {
            // No active attribution — tear down any previously installed local list and
            // re-enable the global attribution list, even when `rules` is nil (e.g. on the
            // initial pre-compilation call from `AdClickAttributionLogic.applyRules`).
            userContentController.removeLocalContentRuleList(withIdentifier: attributedTempListName)
            try? userContentController.enableGlobalContentRuleList(withIdentifier: globalAttributionListName)
        }
    }

}

// MARK: - Themable
extension TabViewController {

    private func decorate() {
        let theme = ThemeManager.shared.currentTheme
        view.backgroundColor = theme.backgroundColor
        error?.backgroundColor = theme.backgroundColor
        applyErrorPageTextColor()

        if let webView {
            webView.scrollView.refreshControl?.backgroundColor = theme.mainViewBackgroundColor
            webView.scrollView.refreshControl?.tintColor = .secondaryLabel
        }
    }
    
}

// MARK: - NSError+failedUrl
extension NSError {

    var failedUrl: URL? {
        return userInfo[NSURLErrorFailingURLErrorKey] as? URL
    }
    
}

extension TabViewController: SecureVaultManagerDelegate {

    private func presentSavePasswordModal(with vault: SecureVaultManager, credentials: SecureVaultModels.WebsiteCredentials, backfilled: Bool) {
        guard AutofillSettingStatus.isAutofillEnabledInSettings,
              featureFlagger.isFeatureOn(.autofillCredentialsSaving),
              let autofillUserScript = autofillUserScript else { return }

        let manager = SaveAutofillLoginManager(credentials: credentials, vaultManager: vault, autofillScript: autofillUserScript)
        manager.prepareData { [weak self] in
            guard let self = self else { return }
            
            let saveLoginController = SaveLoginViewController(credentialManager: manager,
                                                              appSettings: self.appSettings,
                                                              domainLastShownOn: self.domainSaveLoginPromptLastShownOn,
                                                              backfilled: backfilled)
            self.domainSaveLoginPromptLastShownOn = self.url?.host
            saveLoginController.delegate = self

            if let presentationController = saveLoginController.presentationController as? UISheetPresentationController {
                if #available(iOS 16.0, *) {
                    presentationController.detents = [.custom(resolver: { _ in
                        saveLoginController.viewModel?.minHeight
                    })]
                } else {
                    presentationController.detents = [.medium()]
                }
                presentationController.prefersScrollingExpandsWhenScrolledToEdge = false
            }

            self.present(saveLoginController, animated: true, completion: nil)
        }
    }
    
    private func presentSaveCreditCardModal(with vault: SecureVaultManager, creditCard: SecureVaultModels.CreditCard) {
        guard CreditCardValidation.isValidCardNumber(creditCard.cardNumber) else {
            Logger.autofill.debug("Invalid credit card number, not presenting save prompt")
            return
        }
        
        let saveCreditCardController = SaveCreditCardViewController(creditCard: creditCard, accountDomain: self.url?.host ?? "", domainLastShownOn: self.domainSaveCreditCardPromptLastShownOn)
        self.domainSaveCreditCardPromptLastShownOn = self.url?.host
        saveCreditCardController.delegate = self
        if let presentationController = saveCreditCardController.presentationController as? UISheetPresentationController {
            if #available(iOS 16.0, *) {
                presentationController.detents = [.custom(resolver: { _ in
                    saveCreditCardController.viewModel.minHeight
                })]
            } else {
                presentationController.detents = [.medium()]
            }
            presentationController.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        
        self.present(saveCreditCardController, animated: true, completion: nil)
    }
    
    func secureVaultError(_ error: SecureStorageError) {
        SecureVaultReporter().secureVaultError(error)
    }

    func secureVaultKeyStoreEvent(_ event: SecureStorageKeyStoreEvent) {
        SecureVaultReporter().secureVaultKeyStoreEvent(event)
    }

    private func isCreditCardAutofillEnabled() -> Bool {
        return AutofillSettingStatus.isCreditCardAutofillEnabledInSettings &&
        featureFlagger.isFeatureOn(.autofillCreditCards) &&
        !isLinkPreview
    }
    
    func secureVaultManagerIsEnabledStatus(_ manager: SecureVaultManager, forType type: AutofillType?) -> Bool {
        let isCredentialsEnabled = AutofillSettingStatus.isAutofillEnabledInSettings &&
                        featureFlagger.isFeatureOn(.autofillCredentialInjecting) &&
                        !isLinkPreview
        let isCreditCardsEnabled = isCreditCardAutofillEnabled()

        let isDataProtected = !UIApplication.shared.isProtectedDataAvailable
        if (isCredentialsEnabled || isCreditCardsEnabled) && isDataProtected {
            PixelKit.fire(Pixel.Event.secureVaultIsEnabledCheckedWhenEnabledAndDataProtected,
                          frequency: .legacyDailyNoSuffix,
                          options: .parameters([PixelParameters.isDataProtected: "true"]))
        }
        return isCredentialsEnabled || isCreditCardsEnabled
    }

    func secureVaultManagerShouldSaveData(_ manager: SecureVaultManager) -> Bool {
        return secureVaultManagerIsEnabledStatus(manager, forType: nil)
    }

    func secureVaultManager(_ vault: SecureVaultManager,
                            promptUserToStoreAutofillData data: AutofillData,
                            withTrigger trigger: AutofillUserScript.GetTriggerType?) {
        
        if let credentials = data.credentials,
            AutofillSettingStatus.isAutofillEnabledInSettings,
            featureFlagger.isFeatureOn(.autofillCredentialsSaving) {
            if data.automaticallySavedCredentials, let trigger = trigger {
                if trigger == AutofillUserScript.GetTriggerType.passwordGeneration {
                    return
                } else if trigger == AutofillUserScript.GetTriggerType.formSubmission {
                    guard let accountID = credentials.account.id,
                          let accountIdInt = Int64(accountID) else { return }
                    confirmSavedCredentialsFor(credentialID: accountIdInt, message: UserText.autofillLoginSavedToastMessage)
                    return
                }
            }

            saveLoginPromptIsPresenting = true

            // Add a delay to allow propagation of pointer events to the page
            // see https://app.asana.com/0/1202427674957632/1202532842924584/f
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.presentSavePasswordModal(with: vault, credentials: credentials, backfilled: data.backfilled)
            }
        } else if let creditCard = data.creditCard, isCreditCardAutofillEnabled() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.presentSaveCreditCardModal(with: vault, creditCard: creditCard)
            }
            
        }
    }

    func secureVaultManager(_: SecureVaultManager,
                            promptUserToAutofillCredentialsForDomain domain: String,
                            withAccounts accounts: [SecureVaultModels.WebsiteAccount],
                            withTrigger trigger: AutofillUserScript.GetTriggerType,
                            onAccountSelected: @escaping (SecureVaultModels.WebsiteAccount?) -> Void,
                            completionHandler: @escaping (SecureVaultModels.WebsiteAccount?) -> Void) {
  
        if !AutofillSettingStatus.isAutofillEnabledInSettings, featureFlagger.isFeatureOn(.autofillCredentialInjecting) {
            completionHandler(nil)
            return
        }

        // if user is interacting with the searchBar, don't show the autofill prompt since it will overlay the keyboard
        if let parent = parent as? MainViewController, parent.viewCoordinator.omniBar.isTextFieldEditing {
            completionHandler(nil)
            return
        }

        if accounts.count > 0 {
            let accountMatches = autofillWebsiteAccountMatcher.findDeduplicatedSortedMatches(accounts: accounts, for: domain)

            presentAutofillPromptViewController(accountMatches: accountMatches, domain: domain, trigger: trigger, useLargeDetent: false) { [weak self] account in
                onAccountSelected(account)

                guard let domain = account?.domain else { return }
                Task {
                    await self?.credentialIdentityStoreManager.updateCredentialStore(for: domain)
                }
            } completionHandler: { account in
                if account != nil {
                    NotificationCenter.default.post(name: .autofillFillEvent, object: nil)
                }
                completionHandler(account)
            }
        } else {
            completionHandler(nil)
        }
    }

    func secureVaultManager(_: SecureVaultManager,
                            promptUserToAutofillCreditCardWith creditCards: [SecureVaultModels.CreditCard],
                            withTrigger trigger: AutofillUserScript.GetTriggerType,
                            completionHandler: @escaping (SecureVaultModels.CreditCard?) -> Void) {
        guard isCreditCardAutofillEnabled() else {
            completionHandler(nil)
            return
        }

        // if user is interacting with the searchBar, don't show the autofill prompt since it will overlay the keyboard
        if let parent = parent as? MainViewController, parent.viewCoordinator.omniBar.isTextFieldEditing {
            completionHandler(nil)
            return
        }

        promptToFill(withCreditCards: creditCards) { card in
            completionHandler(card)
        }
    }

    func secureVaultManager(_: SecureVaultManager,
                            didFocusFieldFor mainType: AutofillUserScript.GetAutofillDataMainType,
                            withCreditCards creditCards: [SecureVaultModels.CreditCard],
                            completionHandler: @escaping (SecureVaultModels.CreditCard?) -> Void) {
        guard isCreditCardAutofillEnabled(), mainType == .creditCards else {
            completionHandler(nil)
            cleanupInputAccessoryView()
            return
        }

        promptToFill(withCreditCards: creditCards) { card in
            completionHandler(card)
        }
    }

    private func promptToFill(withCreditCards creditCards: [SecureVaultModels.CreditCard], completionHandler: @escaping (SecureVaultModels.CreditCard?) -> Void) {
        if domainFillCreditCardPromptLastShownOn != url?.host {
            AppDependencyProvider.shared.autofillLoginSession.endSession()
            self.domainFillCreditCardPromptLastShownOn = self.url?.host
            resetCreditCardPrompt()
        }

        guard creditCards.count > 0 else {
            completionHandler(nil)
            cleanupInputAccessoryView()
            return
        }

        if shouldShowCreditCardPrompt {
            fillCreditCardsPromptIsPresenting = true
            presentAutofillPromptViewController(creditCards: creditCards) { [weak self] creditCard in
                completionHandler(creditCard)
                self?.fillCreditCardsPromptIsPresenting = false

                if creditCard != nil {
                    NotificationCenter.default.post(name: .autofillFillEvent, object: nil)
                }
            }
            shouldShowCreditCardPrompt = false
            autofillCreditCardAccessoryView?.updateCreditCards(creditCards)
        } else {
            addCreditCardInputAccessoryView(creditCards: creditCards) { card in
                completionHandler(card)
            }
        }
    }

    private func presentAutofillPromptViewController(creditCards: [SecureVaultModels.CreditCard],
                                                     completionHandler: @escaping (SecureVaultModels.CreditCard?) -> Void) {
        let creditCardPromptViewController = CreditCardPromptViewController(creditCards: creditCards) { creditCard in
            completionHandler(creditCard)
        }

        if let presentationController = creditCardPromptViewController.presentationController as? UISheetPresentationController {
            if #available(iOS 16.0, *) {
                presentationController.detents = [.custom(resolver: { _ in
                    AutofillViews.loginPromptMinHeight
                })]
            } else {
                presentationController.detents =  [.medium()]
            }
        }

        prepareForAutofillPrompt(creditCardPromptViewController)
        self.present(creditCardPromptViewController, animated: true, completion: nil)
    }

    private func addCreditCardInputAccessoryView(creditCards: [SecureVaultModels.CreditCard], completionHandler: @escaping (SecureVaultModels.CreditCard?) -> Void) {
        guard let webView = webView as? WebView, let autofillCreditCardAccessoryView = autofillCreditCardAccessoryView else {
            completionHandler(nil)
            return
        }
        autofillCreditCardAccessoryView.updateCreditCards(creditCards)
        webView.setAccessoryContentView(autofillCreditCardAccessoryView)

        autofillCreditCardAccessoryView.onCardSelected = { [weak self] card in
            completionHandler(card)
            if card == nil {
                self?.dismissKeyboardIfPresent()
            } else {
                NotificationCenter.default.post(name: .autofillFillEvent, object: nil)
            }

            self?.cleanupInputAccessoryView()
        }
    }

    private func cleanupInputAccessoryView() {
        guard isCreditCardAutofillEnabled(), let webView = webView as? WebView else {
            return
        }

        webView.removeAccessoryContentViewIfNecessary()
    }

    private func resetCreditCardPrompt() {
        shouldShowCreditCardPrompt = true
    }

    func secureVaultManager(_: SecureVaultManager,
                            promptUserWithGeneratedPassword password: String,
                            completionHandler: @escaping (Bool) -> Void) {

        var responseSent: Bool = false

        let sendResponse: (Bool) -> Void = { useGeneratedPassword in
            guard !responseSent else { return }
            responseSent = true
            completionHandler(useGeneratedPassword)
        }

        let passwordGenerationPromptViewController = PasswordGenerationPromptViewController(generatedPassword: password) { useGeneratedPassword in
            sendResponse(useGeneratedPassword)
        }

        if let presentationController = passwordGenerationPromptViewController.presentationController as? UISheetPresentationController {
            if #available(iOS 16.0, *) {
                presentationController.detents = [.custom(resolver: { _ in
                    AutofillViews.passwordGenerationMinHeight
                })]
            } else {
                presentationController.detents = [.medium()]
            }
        }

        prepareForAutofillPrompt(passwordGenerationPromptViewController)
        self.present(passwordGenerationPromptViewController, animated: true)
    }

    /// Using Bool for detent size parameter to be backward compatible with iOS 14
    func presentAutofillPromptViewController(accountMatches: AccountMatches,
                                             domain: String,
                                             trigger: AutofillUserScript.GetTriggerType,
                                             useLargeDetent: Bool,
                                             onAccountSelected: @escaping (SecureVaultModels.WebsiteAccount?) -> Void,
                                             completionHandler: @escaping (SecureVaultModels.WebsiteAccount?) -> Void) {

        var responseSent: Bool = false

        let sendResponse: (SecureVaultModels.WebsiteAccount?) -> Void = { [weak self] account in
            guard !responseSent else { return }
            responseSent = true
            completionHandler(account)

            if account != nil {
                self?.extensionPromotionManager.shouldShowPromotion(for: .browser, totalCredentialsCount: nil, completion: { [weak self] shouldShow in
                    if shouldShow {
                        self?.shouldShowAutofillExtensionPrompt = true
                        self?.detectedLoginURL = self?.webView.url
                    } else {
                        self?.shouldShowAutofillExtensionPrompt = false
                        self?.detectedLoginURL = nil
                    }
                })
            } else {
                self?.shouldShowAutofillExtensionPrompt = false
                self?.detectedLoginURL = nil
            }
        }

        let autofillPromptViewController = AutofillLoginPromptViewController(accounts: accountMatches,
                                                                             domain: domain,
                                                                             trigger: trigger,
                                                                             onAccountSelected: { account in
            onAccountSelected(account)
        }, completion: { account, showExpanded in
            if showExpanded {
                self.presentAutofillPromptViewController(accountMatches: accountMatches,
                                                         domain: domain,
                                                         trigger: trigger,
                                                         useLargeDetent: showExpanded,
                                                         onAccountSelected: { account in
                    onAccountSelected(account)
                },
                                                         completionHandler: { account in
                    sendResponse(account)
                })
            } else {
                sendResponse(account)
            }
        })

        if let presentationController = autofillPromptViewController.presentationController as? UISheetPresentationController {
            if #available(iOS 16.0, *) {
                presentationController.detents = [.custom(resolver: { _ in
                    AutofillViews.loginPromptMinHeight
                })]
            } else {
                presentationController.detents = useLargeDetent ? [.large()] : [.medium()]
            }
        }

        prepareForAutofillPrompt(autofillPromptViewController)
        self.present(autofillPromptViewController, animated: true, completion: nil)
    }

    func secureVaultManager(_: SecureVaultManager,
                            promptUserToImportCredentialsForDomain domain: String,
                            completionHandler: @escaping (Bool) -> Void) {
        guard let eTLDplus1 = storageCache.tld.eTLDplus1(url?.host), credentialsImportManager.domainPasswordImportLastShownOn != eTLDplus1 else {
            completionHandler(false)
            return
        }

        credentialsImportManager.domainPasswordImportLastShownOn = eTLDplus1

        let promptViewController = ImportPasswordsPromptViewController(keyValueStore: keyValueStore) { [weak self] startImport in
            guard startImport, let self = self else {
                completionHandler(false)
                return
            }

            self.delegate?.tab(self, didRequestDataImport: .inBrowserPromo, onFinished: { [weak self] in
                PixelKit.fire(Pixel.Event.importCredentialsFlowEnded)
                completionHandler(true)

                if let domainPasswordImportLastShownOn = self?.credentialsImportManager.domainPasswordImportLastShownOn,
                    let autofillUserScript = self?.autofillUserScript {
                    self?.vaultManager.autofillUserScript(autofillUserScript, didRequestAccountsForDomain: domainPasswordImportLastShownOn) { accounts, _ in
                        if !accounts.isEmpty {
                            PixelKit.fire(Pixel.Event.importCredentialsFlowHadCredentials)
                        }
                    }
                }
            }, onCancelled: {
                PixelKit.fire(Pixel.Event.importCredentialsFlowCancelled)
                completionHandler(false)
            })
        }

        if let presentationController = promptViewController.presentationController as? UISheetPresentationController {
            if #available(iOS 16.0, *) {
                presentationController.detents = [.custom(resolver: { _ in
                    AutofillViews.loginPromptMinHeight
                })]
            } else {
                presentationController.detents =  [.medium()]
            }
        }

        prepareForAutofillPrompt(promptViewController)
        self.present(promptViewController, animated: true) { [weak self] in
            guard let self else { return }
            self.delegate?.tab(self, didShowPrompt: .importPasswordsGoogle)
        }
    }

    func presentAutofillExtensionPrompt() {
        guard let eTLDplus1 = storageCache.tld.eTLDplus1(url?.host), extensionPromotionManager.domainExtensionPromptLastShownOn != eTLDplus1 else {
            return
        }

        extensionPromotionManager.domainExtensionPromptLastShownOn = eTLDplus1

        let promptViewController = AutofillExtensionPromptViewController(extensionPromotionManager: extensionPromotionManager) { [weak self] enableExtension in
            if enableExtension {
                guard let mainVC = self?.view.window?.rootViewController as? MainViewController else { return }
                mainVC.segueToSettingsAutofillWith(account: nil, card: nil, showSettingsScreen: .extensionManagement, source: .extensionEnablePrompt)
            }
        }

        if let presentationController = promptViewController.presentationController as? UISheetPresentationController {
            if #available(iOS 16.0, *) {
                presentationController.detents = [.custom(resolver: { _ in
                    AutofillViews.loginPromptMinHeight
                })]
            } else {
                presentationController.detents =  [.medium()]
            }
        }

        prepareForAutofillPrompt(promptViewController)
        self.present(promptViewController, animated: true) { [weak self] in
            guard let self else { return }
            self.delegate?.tab(self, didShowPrompt: .autofillExtensionPrompt)
        }

    }

    // Used on macOS to request authentication for individual autofill items
    func secureVaultManager(_: BrowserServicesKit.SecureVaultManager,
                            isAuthenticatedFor type: BrowserServicesKit.AutofillType,
                            completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }

    func secureVaultManager(_: SecureVaultManager, didAutofill type: AutofillType, withObjectId objectId: String) {
        // No-op, don't need to do anything here
    }

    func secureVaultManager(_: SecureVaultManager, didRequestAuthenticationWithCompletionHandler: @escaping (Bool) -> Void) {
        // We don't have auth yet
    }

    func secureVaultManager(_: BrowserServicesKit.SecureVaultManager, didRequestCreditCardsManagerForDomain domain: String) {
    }

    func secureVaultManager(_: BrowserServicesKit.SecureVaultManager, didRequestIdentitiesManagerForDomain domain: String) {
    }

    func secureVaultManager(_: BrowserServicesKit.SecureVaultManager, didRequestPasswordManagerForDomain domain: String) {
    }

    func secureVaultManager(_: SecureVaultManager, didRequestRuntimeConfigurationForDomain domain: String, completionHandler: @escaping (String?) -> Void) {
        // didRequestRuntimeConfigurationForDomain fires for every iframe loaded on a website
        // so caching the runtime configuration for the domain to prevent unnecessary re-building of the configuration
        if let runtimeConfigurationForDomain = cachedRuntimeConfigurationForDomain[domain] as? String {
            completionHandler(runtimeConfigurationForDomain)
            return
        }

        do {
            let runtimeConfiguration =
            try DefaultAutofillSourceProvider.Builder(privacyConfigurationManager: privacyConfigurationManager,
                                                      properties: buildContentScopePropertiesForDomain(domain))
            .build()
            .buildRuntimeConfigResponse()

            cachedRuntimeConfigurationForDomain = [domain: runtimeConfiguration]
            completionHandler(runtimeConfiguration)
        } catch {
            if let error = error as? UserScriptError {
                error.fireLoadJSFailedPixelIfNeeded()
            }
            fatalError("Failed to build DefaultAutofillSourceProvider: \(error.localizedDescription)")
        }
    }

    private func buildContentScopePropertiesForDomain(_ domain: String) -> ContentScopeProperties {
        var supportedFeatures = ContentScopeFeatureToggles.supportedFeaturesOniOS

        if AutofillSettingStatus.isAutofillEnabledInSettings,
           featureFlagger.isFeatureOn(.autofillCredentialsSaving),
           autofillNeverPromptWebsitesManager.hasNeverPromptWebsitesFor(domain: domain) {
            supportedFeatures.passwordGeneration = false
        }

        return ContentScopeProperties(gpcEnabled: appSettings.sendDoNotSell,
                                      sessionKey: autofillUserScript?.sessionKey ?? "",
                                      messageSecret: autofillUserScript?.messageSecret ?? "",
                                      featureToggles: supportedFeatures)
    }

    func secureVaultManager(_: SecureVaultManager, didReceivePixel pixel: AutofillUserScript.JSPixel) {
        guard !pixel.isEmailPixel else {
            // The iOS app uses a native email autofill UI, and sends its pixels separately. Ignore pixels sent from the JS layer.
            return
        }

        PixelKit.fire(Pixel.Event.autofillJSPixelFired(pixel))
    }
    
}

extension TabViewController: SaveLoginViewControllerDelegate {

    private func saveCredentials(_ credentials: SecureVaultModels.WebsiteCredentials, withSuccessMessage message: String) {
        saveLoginPromptLastDismissed = Date()
        saveLoginPromptIsPresenting = false

        do {
            let credentialID = try SaveAutofillLoginManager.saveCredentials(credentials,
                                                                            with: AutofillSecureVaultFactory)
            confirmSavedCredentialsFor(credentialID: credentialID, message: message)
            syncService.scheduler.notifyDataChanged()

            NotificationCenter.default.post(name: .autofillSaveEvent, object: nil)
        } catch {
            Logger.general.error("failed to store credentials: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func confirmSavedCredentialsFor(credentialID: Int64, message: String) {
        do {
            let vault = try AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter())
            
            if let newCredential = try vault.websiteCredentialsFor(accountId: credentialID) {
                DispatchQueue.main.async {
                    let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
                    ActionMessageView.present(message: message,
                                              actionTitle: UserText.autofillLoginSaveToastActionButton,
                                              presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom),
                                              onAction: {

                        self.showLoginDetails(with: newCredential.account, source: .viewSavedLoginPrompt)
                    })
                    self.favicons.loadFavicon(forDomain: newCredential.account.domain, intoCache: .fireproof, fromCache: .tabs)
                }

                guard let domain = newCredential.account.domain else { return }
                Task {
                    await credentialIdentityStoreManager.updateCredentialStore(for: domain)
                }
            }
        } catch {
            Logger.general.error("failed to fetch credentials: \(error.localizedDescription, privacy: .public)")
        }
    }
    
    func saveLoginViewController(_ viewController: SaveLoginViewController, didSaveCredentials credentials: SecureVaultModels.WebsiteCredentials) {
        saveCredentials(credentials, withSuccessMessage: UserText.autofillLoginSavedToastMessage)
    }
    
    func saveLoginViewController(_ viewController: SaveLoginViewController, didUpdateCredentials credentials: SecureVaultModels.WebsiteCredentials) {
        saveCredentials(credentials, withSuccessMessage: UserText.autofillLoginUpdatedToastMessage)
    }
    
    func saveLoginViewControllerDidCancel(_ viewController: SaveLoginViewController) {
        saveLoginPromptLastDismissed = Date()
        saveLoginPromptIsPresenting = false
    }

    func saveLoginViewController(_ viewController: SaveLoginViewController, didRequestNeverPromptForWebsite domain: String) {
        saveLoginPromptLastDismissed = Date()
        saveLoginPromptIsPresenting = false

        do {
            _ = try autofillNeverPromptWebsitesManager.saveNeverPromptWebsite(domain)
        } catch {
            Logger.general.error("failed to save never prompt for website: \(error.localizedDescription, privacy: .public)")
        }
    }
    
    func saveLoginViewControllerConfirmKeepUsing(_ viewController: SaveLoginViewController) {
        PixelKit.fire(Pixel.Event.autofillLoginsFillLoginInlineDisableSnackbarShown)
        DispatchQueue.main.async {
            let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
            ActionMessageView.present(message: UserText.autofillDisablePromptMessage,
                                      actionTitle: UserText.autofillDisablePromptAction,
                                      presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom),
                                      duration: 4.0,
                                      onAction: { [weak self] in
                PixelKit.fire(Pixel.Event.autofillLoginsFillLoginInlineDisableSnackbarOpenSettings)
                guard let mainVC = self?.view.window?.rootViewController as? MainViewController else { return }
                mainVC.segueToSettingsAutofillWith(account: nil, card: nil, source: .saveLoginDisablePrompt)
            })
            PixelKit.fire(Pixel.Event.autofillCardsSaveDisableSnackbarShown)
        }
    }
}

extension TabViewController: SaveCreditCardViewControllerDelegate {
    func saveCreditCardViewController(_ viewController: SaveCreditCardViewController, didSaveCreditCard card: SecureVaultModels.CreditCard) {
        let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
        ActionMessageView.present(message: UserText.autofillCreditCardSavedToastMessage,
                                  actionTitle: UserText.autofillLoginSaveToastActionButton,
                                  presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom),
                                  onAction: { [weak self] in
            guard let self = self else { return }
            self.delegate?.tab(self, didRequestSettingsToCreditCards: card, source: .viewSavedCreditCardPrompt)
        })
        syncService.scheduler.notifyDataChanged()
    }
    
    func saveCreditCardViewControllerConfirmKeepUsing(_ viewController: SaveCreditCardViewController) {
        DispatchQueue.main.async {
            let addressBarBottom = self.appSettings.currentAddressBarPosition.isBottom
            ActionMessageView.present(message: UserText.autofillCreditCardsDisablePromptMessage,
                                      actionTitle: UserText.autofillDisablePromptAction,
                                      presentationLocation: .withBottomBar(andAddressBarBottom: addressBarBottom),
                                      duration: 4.0,
                                      onAction: { [weak self] in
                
                guard let mainVC = self?.view.window?.rootViewController as? MainViewController else { return }
                mainVC.segueToSettingsAutofillWith(account: nil, card: nil, source: .saveCreditCardDisablePrompt)
                PixelKit.fire(Pixel.Event.autofillCardsSaveDisableSnackbarOpenSettings)
            })
        }
    }
}

extension TabViewController: OnboardingNavigationDelegate {

    func searchFromOnboarding(for query: String) {
        delegate?.tab(self, didRequestLoadQuery: query)
    }

    func navigateFromOnboarding(to url: URL) {
        delegate?.tab(self, didRequestLoadURL: url)
    }

}

extension TabViewController: ContextualOnboardingEventDelegate {

    func didAcknowledgeContextualOnboardingSearch() {
        contextualOnboardingLogic.setSearchMessageSeen()
    }

    func didAcknowledgeContextualOnboardingTrackersDialog() {
        // Store when Fire contextual dialog is shown to decide if final dialog needs to be shown.
        contextualOnboardingLogic.setFireEducationMessageSeen()
        delegate?.tabDidRequestFireButtonPulse(tab: self)
    }

    func didShowContextualOnboardingTrackersDialog() {
        guard contextualOnboardingLogic.shouldShowPrivacyButtonPulse else { return }
        
        delegate?.tabDidRequestPrivacyDashboardButtonPulse(tab: self, animated: true)
    }

    func didTapDismissContextualOnboardingAction() {
        // Reset last visited onboarding site and last dax dialog shown.
        contextualOnboardingLogic.setDaxDialogDismiss()

        dismissContextualOnboardingIfNeeded()

        // Chat-first path: after the user taps "Got it" on the trackers-blocked dialog the
        // phase transitions to .trackerToEOJ. Open a new tab so the NTP can surface the
        // "You've got this!" end-of-journey dialog via presentChatPathOnboardingCompletionIfNeeded.
        // setDaxDialogDismiss() does not affect chatPathPhase, so the check is still valid here.
        if contextualOnboardingLogic.chatPathPhase == .trackerToEOJ {
            delegate?.tabDidRequestNewTab(self)
        }
    }

    func didNavigateAwayFromContextualOnboardingDialog() {
        // Collapse the dialog immediately so the user isn't left looking at the visit-site bubble
        // while the chosen page is loading. Crucially this does NOT call `setDaxDialogDismiss()` —
        // we want the natural next contextual spec (trackers / no-trackers / etc.) to surface
        // once the page finishes loading, which depends on `lastShownDaxDialogType` /
        // `lastVisitedOnboardingWebsiteURL` not being cleared.
        contextualOnboardingPresenter.dismissContextualOnboardingIfNeeded(from: self)

        // Chat-first path: open a new tab so the NTP can surface the "You've got this!" end-of-journey dialog.
        if contextualOnboardingLogic.chatPathPhase == .trackerToEOJ {
            delegate?.tabDidRequestNewTab(self)
        }
    }

}

extension WKWebView {

    func load(_ url: URL, in frame: WKFrameInfo?) {
        evaluateJavaScript("window.location.href='" + url.absoluteString + "'", in: frame, in: .page)
    }

}

// MARK: - SpecialErrorPageNavigationDelegate

extension TabViewController: SpecialErrorPageNavigationDelegate {

    func closeSpecialErrorPageTab(shouldCreateNewEmptyTab: Bool) {
        let behavior: TabClosingBehavior = shouldCreateNewEmptyTab ? .createEmptyTabAtSamePosition : .onlyClose
        delegate?.tabDidRequestClose(tabModel, behavior: behavior, clearTabHistory: true)
    }
}

// MARK: - DuckPlayerTabNavigationHandling

// This Protocol allows DuckPlayerHandler access tabs
extension TabViewController: DuckPlayerTabNavigationHandling {
    
    func openTab(for url: URL) {
        delegate?.tab(self,
                      didRequestNewTabForUrl: url,
                      openedByPage: true,
                      inheritingAttribution: adClickAttributionLogic.state)
        
    }
    
    func closeTab() {
        if openingTab != nil {
            delegate?.tabDidRequestClose(self)
            return
        }
    }
    
}

private extension TabViewController {

    func restoreInteractionStateToWebView(_ interactionStateData: Data?) -> Bool {
        var didRestoreWebViewState = false
        if let interactionStateData {
            let startTime = CFAbsoluteTimeGetCurrent()
            webView.interactionState = interactionStateData
            if webView.url != nil {
                self.url = tabModel.link?.url
                didRestoreWebViewState = true
                preventUniversalLinksOnce = true
                tabInteractionStateSource?.saveState(webView.interactionState, for: tabModel)
            } else {
                pixelFiring?.fire(TabInteractionStatePixel.interactionStateFailedToRestore, frequency: .standard)
                pixelFiring?.fire(TabInteractionStatePixel.interactionStateFailedToRestoreDaily, frequency: .legacyDailyNoSuffix)
            }

            let timeElapsed = CFAbsoluteTimeGetCurrent() - startTime
            PixelKit.fire(Pixel.Event.tabInteractionStateRestorationTime(Pixel.Event.BucketAggregation(number: timeElapsed)))
        }

        return didRestoreWebViewState
    }
}

// Landscape/Portrait mode customizations
extension TabViewController {
    
    /// Stores WebView settings and
    /// Updates its properties when displaying video in landscape mode
    // This is used by DuckPlayer when rotating to landscape
    func setupWebViewForLandscapeVideo() {
        guard let webView = webView else { return }
        
        // Store original settings
        savedViewSettings = ViewSettings(
            viewBackground: view.backgroundColor,
            webViewBackground: webView.backgroundColor,
            webViewOpaque: webView.isOpaque,
            scrollViewBackground: webView.scrollView.backgroundColor
        )
        
        // Apply landscape settings
        view.backgroundColor = .black
        webView.backgroundColor = .black
        webView.isOpaque = true
        webView.scrollView.backgroundColor = .black
    }
    
    /// Resets the webview to its original settings
    /// This is used by DuckPlayer when rotating back to portrait
    func setupWebViewForPortraitVideo() {
        guard let webView = webView else { return }
        
        // Restore original settings if they were stored
        let settings = savedViewSettings ?? ViewSettings.default
        view.backgroundColor = settings.viewBackground
        webView.backgroundColor = settings.webViewBackground
        webView.isOpaque = settings.webViewOpaque
        webView.scrollView.backgroundColor = settings.scrollViewBackground
        
        // Clear stored settings
        savedViewSettings = nil
    }
}

extension TabViewController: Navigatable {
    public var canGoBack: Bool {
        let webViewCanGoBack = webView.canGoBack
        let navigatedToError = webView.url != nil && isError
        return webViewCanGoBack || navigatedToError || openingTab != nil
    }

    public var canGoForward: Bool {
        let webViewCanGoForward = webView.canGoForward
        return (webViewCanGoForward && !isError) || reopenableClosedTabURL != nil
    }

}

extension TabViewController: DuckPlayerHosting {
    var contentBottomConstraint: NSLayoutConstraint? {
        return webViewBottomAnchorConstraint
    }

    /// Read from the pill itself: its visibility notification also fires when no pill exists.
    var isDuckPlayerPillVisible: Bool {
        let duckPlayer = duckPlayerNavigationHandler.duckPlayer as? DuckPlayer
        return (duckPlayer?.nativeUIPresenter as? DuckPlayerNativeUIPresenter)?.containerViewModel?.sheetVisible == true
    }
    
    var floatingBottomChromeObscuredHeight: CGFloat {
        guard let chromeDelegate else { return 0 }
        return chromeDelegate.floatingWebViewBottomObscuredHeight(for: 1)
    }

    func showChrome() {
        showBars()
    }

    func hideChrome() {
        hideBars()
    }

    func isTabCurrentlyPresented() -> Bool {
        return delegate?.tabCheckIfItsBeingCurrentlyPresented(self) ?? false
    }

}

extension TabViewController {
        
    // This is used to handle the webView constraint changes when DuckPlayer is presented
    private func setupDuckPlayerConstraintHandling(publisher: AnyPublisher<DuckPlayerConstraintUpdate, Never>) {
        publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] update in
                guard let self = self else { return }
                
                switch update {
                case .showPill(let height):
                    if self.appSettings.currentAddressBarPosition == .bottom {
                        let targetHeight = self.chromeDelegate?.barsMaxHeight ?? 0
                        self.webViewBottomAnchorConstraint?.constant = -targetHeight - height
                    } else {
                        self.webViewBottomAnchorConstraint?.constant = -height
                    }

                case .reset:
                    let targetHeight = self.chromeDelegate?.barsMaxHeight ?? 0
                    self.webViewBottomAnchorConstraint?.constant = self.appSettings.currentAddressBarPosition == .bottom ? -targetHeight : 0
                }
                
                self.view.layoutIfNeeded()
            }
            .store(in: &cancellables)
    }
}

extension TabViewController: SERPSettingsUserScriptDelegate {

    func serpSettingsUserScriptDidRequestToCloseTab(_ userScript: SERPSettingsUserScript) {
        // macOS Only
    }

    func serpSettingsUserScriptDidRequestToOpenAIFeaturesSettings(_ userScript: SERPSettingsUserScript) {
        PixelKit.fire(SERPSettingsPixel.openDuckAIButtonClick, frequency: .dailyAndStandard)
        guard let mainVC = parent as? MainViewController else { return }
        mainVC.segueToSettingsAIChat(openedFromSERPSettingsButton: true)
    }
}

// MARK: - SafariRedirectHandlerDelegate

extension TabViewController: SafariRedirectHandlerDelegate {

    func safariRedirectHandler(_ handler: SafariRedirectHandling, didRequestLoadURL url: URL) {
        SafariRedirectPixel.loadURLRequested.fireDailyAndCount()
        shouldUseSafariOnlyUserAgentForNextMainFrameNavigation = true
        load(url: url, didUpgradeURL: false)
    }

    func safariRedirectHandler(_ handler: SafariRedirectHandling, didRequestShowSafariRedirectLoopErrorForURL url: URL) {
        if case .safariRedirectLoop = actionableErrorPage { return }
        SafariRedirectPixel.loopErrorPageShown.fireDailyAndCount()
        shouldUseSafariOnlyUserAgentForNextMainFrameNavigation = false
        showSafariRedirectLoopError(for: url)
    }
}

private extension WKProcessTerminationReason {

    var pixelName: String {
        switch self {
        case .exceededMemoryLimit: return "exceeded_memory_limit"
        case .exceededCPULimit: return "exceeded_cpu_limit"
        case .requestedByClient: return "requested_by_client"
        case .crash: return "crash"
        case .exceededSharedProcessCrashLimit: return "exceeded_shared_process_crash_limit"
        }
    }
}
