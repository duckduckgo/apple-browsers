//
//  NavigationBarViewController.swift
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import AppUpdaterShared
import BrokenSitePrompt
import BrowserServicesKit
import Cocoa
import Combine
import CombineExtensions
import Common
import DDGNavigation
import DesignResourcesKitIcons
import FoundationExtensions
import Freemium
import History
import NetworkProtectionIPC
import NetworkProtectionUI
import os.log
import PageRefreshMonitor
import PixelKit
import PrivacyConfig
import Subscription
import SubscriptionUI
import SwiftUI
import VPN
import WebExtensions

final class NavigationBarViewController: NSViewController {

    private enum Constants {
        static let downloadsButtonAutoHidingInterval: TimeInterval = 5 * 60
        static let maxDragDistanceToExpandHoveredFolder: CGFloat = 4
        static let dragOverFolderExpandDelay: TimeInterval = 0.3
    }

#if DEBUG
    /// Set to true to force downloads and password management buttons to always be visible in popup windows for testing
    private static var forceShowButtonsInPopup = false
#endif

    private(set) var goBackButton: MouseOverButton!
    private(set) var goForwardButton: MouseOverButton!
    private(set) var refreshOrStopButton: MouseOverButton!
    private(set) var optionsButton: MoreOptionsMenuButton!
    private(set) var overflowButton: MouseOverButton!
    private(set) var bookmarkListButton: MouseOverButton!
    private(set) var passwordManagementButton: MouseOverButton!
    private(set) var homeButton: MouseOverButton!
    private(set) var homeButtonSeparator: NSView!
    private(set) var downloadsButton: MouseOverButton!
    private(set) var shareButton: MouseOverButton!
    private(set) var networkProtectionButton: NetworkProtectionButton!
    private(set) var navigationButtons: NSStackView!
    private(set) var addressBarContainer: NSView!
    private(set) var daxLogo: NSImageView!
    private(set) var addressBarStack: NSStackView!

    private(set) var menuButtons: NSStackView!
    /// Holds the tab bar's Fire button and its neighbours while tabs show in the sidebar; hidden otherwise.
    let tabBarButtonsStackView = NavigationBarViewController.makeTabBarButtonsSlot()
    /// Holds the tab bar's Duck.ai controls, first of the toolbar buttons, while tabs show in the sidebar; hidden otherwise.
    let duckAIButtonsStackView = NavigationBarViewController.makeTabBarButtonsSlot()

    private static func makeTabBarButtonsSlot() -> NSStackView {
        let stack = NSStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.detachesHiddenViews = true
        stack.isHidden = true
        return stack
    }
    private(set) var addressBarLeftToNavButtonsConstraint: NSLayoutConstraint!
    private(set) var addressBarProportionalWidthConstraint: NSLayoutConstraint!
    private(set) var navigationBarRightToMenuButtonsConstraint: NSLayoutConstraint!
    private(set) var addressBarTopConstraint: NSLayoutConstraint!
    private(set) var addressBarBottomConstraint: NSLayoutConstraint!
    private(set) var navigationBarHeightConstraint: NSLayoutConstraint!
    private(set) var buttonsTopConstraint: NSLayoutConstraint!
    private(set) var addressBarMinWidthConstraint: NSLayoutConstraint?
    private(set) var logoWidthConstraint: NSLayoutConstraint!
    private(set) var backgroundColorView: ColorView!
    private(set) var backgroundBaseColorView: ColorView!

    private var feedbackButton: MouseOverButton?
    private var feedbackButtonSpacer: NSView?
    private var addressBarUpdateButton: NSView?
    private var feedbackTipController: QuickFeedbackTipController?
    private var internalUserCancellable: AnyCancellable?
    /// Owns the toolbar buttons of the loaded web extensions. `nil` when web extensions are unavailable.
    private var webExtensionNavigationBarUpdater: AnyObject?
    private var webExtensionInstalledCancellable: AnyCancellable?
    private var fireWindowBackgroundView: NSImageView?
    private(set) var goBackButtonWidthConstraint: NSLayoutConstraint!
    private var isInTabSidebarLayout = false
    private var navigationButtonsLeadingConstraint: NSLayoutConstraint!
    /// The navigation buttons' inset once any animation ends; the tab sidebar's toggle widens it.
    private var navigationButtonsLeading = LayoutConstants.navigationButtonsLeading
    /// Divides the tab sidebar's toggle from Back while the toggle sits in the bar's leading corner.
    private let tabSidebarToggleSeparator = ColorView(frame: .zero, cornerRadius: 0.5)
    private var tabSidebarToggleSeparatorLeadingConstraint: NSLayoutConstraint!
    /// Where the tab sidebar's toggle ends, while it sits in the bar's leading corner.
    private var tabSidebarToggleTrailing: CGFloat?
    private(set) var goBackButtonHeightConstraint: NSLayoutConstraint!
    private(set) var goForwardButtonWidthConstraint: NSLayoutConstraint!
    private(set) var goForwardButtonHeightConstraint: NSLayoutConstraint!
    private(set) var refreshButtonWidthConstraint: NSLayoutConstraint!
    private(set) var refreshButtonHeightConstraint: NSLayoutConstraint!
    private(set) var homeButtonWidthConstraint: NSLayoutConstraint!
    private(set) var homeButtonHeightConstraint: NSLayoutConstraint!
    private(set) var downloadsButtonWidthConstraint: NSLayoutConstraint!
    private(set) var downloadsButtonHeightConstraint: NSLayoutConstraint!
    private(set) var shareButtonWidthConstraint: NSLayoutConstraint!
    private(set) var shareButtonHeightConstraint: NSLayoutConstraint!
    private(set) var passwordsButtonWidthConstraint: NSLayoutConstraint!
    private(set) var passwordsButtonHeightConstraint: NSLayoutConstraint!
    private(set) var bookmarksButtonWidthConstraint: NSLayoutConstraint!
    private(set) var bookmarksButtonHeightConstraint: NSLayoutConstraint!
    private(set) var vpnButtonWidthConstraint: NSLayoutConstraint!
    private(set) var vpnButtonHeightConstraint: NSLayoutConstraint!
    private(set) var overflowButtonWidthConstraint: NSLayoutConstraint!
    private(set) var overflowButtonHeightConstraint: NSLayoutConstraint!
    private(set) var optionsButtonWidthConstraint: NSLayoutConstraint!
    private(set) var optionsButtonHeightConstraint: NSLayoutConstraint!

    private let downloadListCoordinator: DownloadListCoordinator

    lazy var downloadsProgressView: CircularProgressView = {
        let bounds = downloadsButton.bounds
        let width: CGFloat = 27.0
        let frame = NSRect(x: (bounds.width - width) * 0.5, y: (bounds.height - width) * 0.5, width: width, height: width)
        let progressView = CircularProgressView(frame: frame)
        downloadsButton.addSubview(progressView)
        return progressView
    }()

    private let bookmarkDragDropManager: BookmarkDragDropManager
    private let bookmarkManager: BookmarkManager
    private let historyCoordinator: HistoryCoordinator
    private let recentlyClosedCoordinator: RecentlyClosedCoordinating
    private let fireproofDomains: FireproofDomains
    private let contentBlocking: ContentBlockingProtocol
    private let permissionManager: PermissionManagerProtocol
    // swiftlint:disable weak_delegate
    private let vpnUpsellToolbarButtonPromoDelegate: VPNUpsellToolbarButtonPromoDelegate
    private let vpnUpsellDotBadgePromoDelegate: VPNUpsellDotBadgePromoDelegate
    // swiftlint:enable weak_delegate

    private var subscriptionManager: any SubscriptionStatusProviding & SubscriptionURLProviding & SubscriptionPurchasing {
        Application.appDelegate.subscriptionManager
    }

    var addressBarViewController: AddressBarViewController?

    private var tabCollectionViewModel: TabCollectionViewModel
    private var burnerMode: BurnerMode { tabCollectionViewModel.burnerMode }

    // swiftlint:disable weak_delegate
    private let goBackButtonMenuDelegate: NavigationButtonMenuDelegate
    private let goForwardButtonMenuDelegate: NavigationButtonMenuDelegate
    // swiftlint:enable weak_delegate

    private var popovers: NavigationBarPopovers

    // used to show Bookmarks when dragging over the Bookmarks button
    private var dragDestination: (mouseLocation: NSPoint, hoverStarted: Date)?

    var isDownloadsPopoverShown: Bool {
        popovers.isDownloadsPopoverShown
    }

    @Published private var allowsUserInteraction: Bool = true
    private var isAutoFillAutosaveMessageVisible: Bool = false
    private var autofillPinningPromoCompletion: ((PromoResult) -> Void)?

    private var urlCancellable: AnyCancellable?
    private var selectedTabViewModelCancellable: AnyCancellable?
    private var credentialsToSaveCancellable: AnyCancellable?
    private var vpnToggleCancellable: AnyCancellable?
    private var feedbackFormCancellable: AnyCancellable?
    private var passwordManagerNotificationCancellable: AnyCancellable?
    private var pinnedViewsNotificationCancellable: AnyCancellable?
    private var navigationButtonsCancellables = Set<AnyCancellable>()
    private var downloadsCancellables = Set<AnyCancellable>()
    private var cancellables = Set<AnyCancellable>()

    private let brokenSitePromptLimiter: BrokenSitePromptLimiter
    private let brokenSitePromptPresentationCoordinator: BrokenSitePromptPresentationCoordinating
    private let featureFlagger: FeatureFlagger
    private let adBlockingAvailability: AdBlockingAvailabilityProviding
    private let searchPreferences: SearchPreferences
    private let aiChatMenuConfig: AIChatMenuVisibilityConfigurable
    private let aiChatCoordinator: AIChatCoordinating
    private let defaultBrowserPreferences: DefaultBrowserPreferences
    private let downloadsPreferences: DownloadsPreferences
    private let tabsPreferences: TabsPreferences
    private let accessibilityPreferences: AccessibilityPreferences
    private let showTab: (Tab.TabContent) -> Void
    private let pixelFiring: (any PixelKitFiring)?
    private let pinningManager: PinningManager

    var themeManager: ThemeManaging { appThemeManager }
    private let appThemeManager: ThemeManager
    var themeUpdateCancellable: AnyCancellable?

    private var daxFadeInAnimation: DispatchWorkItem?
    private var heightChangeAnimation: DispatchWorkItem?

    private var downloadsButtonHidingTimer: Timer?

    @UserDefaultsWrapper(key: .homeButtonPosition, defaultValue: .right)
    static private var homeButtonPosition: HomeButtonPosition
    static private let homeButtonTag = 3
    static private let homeButtonLeftPosition = 0

    private let networkProtectionButtonModel: NetworkProtectionNavBarButtonModel

    private var isOnboardingReadyForPrompts: Bool {
        Application.appDelegate.isOnboardingReadyForPrompts
    }

    private let sessionRestorePromptCoordinator: SessionRestorePromptCoordinating
    private let memoryUsageDisplayer: MemoryUsageDisplayer

    var isInPopUpWindow: Bool {
        tabCollectionViewModel.isPopup
    }

    private var controlsForUserPrevention: [NSControl?] {
        return [homeButton,
                optionsButton,
                overflowButton,
                bookmarkListButton,
                downloadsButton,
                passwordManagementButton,
                addressBarViewController?.addressBarTextField,
                addressBarViewController?.passiveTextField,
                addressBarViewController?.addressBarButtonsViewController?.bookmarkButton
        ]
    }

    // MARK: View Lifecycle

    static func create(tabCollectionViewModel: TabCollectionViewModel,
                       downloadListCoordinator: DownloadListCoordinator,
                       bookmarkManager: BookmarkManager,
                       bookmarkDragDropManager: BookmarkDragDropManager,
                       historyCoordinator: HistoryCoordinator,
                       recentlyClosedCoordinator: RecentlyClosedCoordinating,
                       contentBlocking: ContentBlockingProtocol,
                       fireproofDomains: FireproofDomains,
                       permissionManager: PermissionManagerProtocol,
                       networkProtectionPopoverManager: NetPPopoverManager,
                       networkProtectionStatusReporter: NetworkProtectionStatusReporter,
                       autofillPopoverPresenter: AutofillPopoverPresenter,
                       brokenSitePromptLimiter: BrokenSitePromptLimiter,
                       brokenSitePromptPresentationCoordinator: BrokenSitePromptPresentationCoordinating = NSApp.delegateTyped.brokenSitePromptPresentationCoordinator,
                       featureFlagger: FeatureFlagger = NSApp.delegateTyped.featureFlagger,
                       adBlockingAvailability: AdBlockingAvailabilityProviding = NSApp.delegateTyped.adBlockingAvailability,
                       searchPreferences: SearchPreferences,
                       webTrackingProtectionPreferences: WebTrackingProtectionPreferences,
                       themeManager: ThemeManager = NSApp.delegateTyped.themeManager,
                       aiChatMenuConfig: AIChatMenuVisibilityConfigurable,
                       aiChatCoordinator: AIChatCoordinating,
                       vpnUpsellToolbarButtonPromoDelegate: VPNUpsellToolbarButtonPromoDelegate = NSApp.delegateTyped.vpnUpsellToolbarButtonPromoDelegate,
                       vpnUpsellDotBadgePromoDelegate: VPNUpsellDotBadgePromoDelegate = NSApp.delegateTyped.vpnUpsellDotBadgePromoDelegate,
                       vpnUpsellPopoverPresenter: VPNUpsellPopoverPresenter,
                       sessionRestorePromptCoordinator: SessionRestorePromptCoordinating,
                       defaultBrowserPreferences: DefaultBrowserPreferences,
                       downloadsPreferences: DownloadsPreferences,
                       tabsPreferences: TabsPreferences,
                       accessibilityPreferences: AccessibilityPreferences,
                       pinningManager: PinningManager,
                       memoryUsageMonitor: MemoryUsageMonitor,
                       pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
                       showTab: @escaping (Tab.TabContent) -> Void = { content in
                           Task { @MainActor in
                               Application.appDelegate.windowControllersManager.showTab(with: content)
                           }
                       }
    ) -> NavigationBarViewController {
        self.init(
            tabCollectionViewModel: tabCollectionViewModel,
            downloadListCoordinator: downloadListCoordinator,
            bookmarkManager: bookmarkManager,
            bookmarkDragDropManager: bookmarkDragDropManager,
            historyCoordinator: historyCoordinator,
            recentlyClosedCoordinator: recentlyClosedCoordinator,
            contentBlocking: contentBlocking,
            fireproofDomains: fireproofDomains,
            permissionManager: permissionManager,
            networkProtectionPopoverManager: networkProtectionPopoverManager,
            networkProtectionStatusReporter: networkProtectionStatusReporter,
            autofillPopoverPresenter: autofillPopoverPresenter,
            brokenSitePromptLimiter: brokenSitePromptLimiter,
            brokenSitePromptPresentationCoordinator: brokenSitePromptPresentationCoordinator,
            featureFlagger: featureFlagger,
            adBlockingAvailability: adBlockingAvailability,
            searchPreferences: searchPreferences,
            webTrackingProtectionPreferences: webTrackingProtectionPreferences,
            themeManager: themeManager,
            aiChatMenuConfig: aiChatMenuConfig,
            aiChatCoordinator: aiChatCoordinator,
            vpnUpsellToolbarButtonPromoDelegate: vpnUpsellToolbarButtonPromoDelegate,
            vpnUpsellDotBadgePromoDelegate: vpnUpsellDotBadgePromoDelegate,
            vpnUpsellPopoverPresenter: vpnUpsellPopoverPresenter,
            sessionRestorePromptCoordinator: sessionRestorePromptCoordinator,
            defaultBrowserPreferences: defaultBrowserPreferences,
            downloadsPreferences: downloadsPreferences,
            tabsPreferences: tabsPreferences,
            accessibilityPreferences: accessibilityPreferences,
            pinningManager: pinningManager,
            memoryUsageMonitor: memoryUsageMonitor,
            pixelFiring: pixelFiring,
            showTab: showTab
        )
    }

    init(tabCollectionViewModel: TabCollectionViewModel,
         downloadListCoordinator: DownloadListCoordinator,
         bookmarkManager: BookmarkManager,
         bookmarkDragDropManager: BookmarkDragDropManager,
         historyCoordinator: HistoryCoordinator,
         recentlyClosedCoordinator: RecentlyClosedCoordinating,
         contentBlocking: ContentBlockingProtocol,
         fireproofDomains: FireproofDomains,
         permissionManager: PermissionManagerProtocol,
         networkProtectionPopoverManager: NetPPopoverManager,
         networkProtectionStatusReporter: NetworkProtectionStatusReporter,
         autofillPopoverPresenter: AutofillPopoverPresenter,
         brokenSitePromptLimiter: BrokenSitePromptLimiter,
         brokenSitePromptPresentationCoordinator: BrokenSitePromptPresentationCoordinating,
         featureFlagger: FeatureFlagger,
         adBlockingAvailability: AdBlockingAvailabilityProviding,
         searchPreferences: SearchPreferences,
         webTrackingProtectionPreferences: WebTrackingProtectionPreferences,
         themeManager: ThemeManager,
         aiChatMenuConfig: AIChatMenuVisibilityConfigurable,
         aiChatCoordinator: AIChatCoordinating,
         vpnUpsellToolbarButtonPromoDelegate: VPNUpsellToolbarButtonPromoDelegate,
         vpnUpsellDotBadgePromoDelegate: VPNUpsellDotBadgePromoDelegate,
         vpnUpsellPopoverPresenter: VPNUpsellPopoverPresenter,
         sessionRestorePromptCoordinator: SessionRestorePromptCoordinating,
         defaultBrowserPreferences: DefaultBrowserPreferences,
         downloadsPreferences: DownloadsPreferences,
         tabsPreferences: TabsPreferences,
         accessibilityPreferences: AccessibilityPreferences,
         pinningManager: PinningManager,
         memoryUsageMonitor: MemoryUsageMonitor,
         pixelFiring: (any PixelKitFiring)?,
         showTab: @escaping (Tab.TabContent) -> Void
    ) {

        self.popovers = NavigationBarPopovers(
            bookmarkManager: bookmarkManager,
            bookmarkDragDropManager: bookmarkDragDropManager,
            contentBlocking: contentBlocking,
            fireproofDomains: fireproofDomains,
            downloadsPreferences: downloadsPreferences,
            downloadListCoordinator: downloadListCoordinator,
            webTrackingProtectionPreferences: webTrackingProtectionPreferences,
            permissionManager: permissionManager,
            networkProtectionPopoverManager: networkProtectionPopoverManager,
            autofillPopoverPresenter: autofillPopoverPresenter,
            vpnUpsellPopoverPresenter: vpnUpsellPopoverPresenter,
            pinningManager: pinningManager,
            isBurner: tabCollectionViewModel.isBurner
        )

        self.tabCollectionViewModel = tabCollectionViewModel
        self.pinningManager = pinningManager
        let vpnGatekeeper = DefaultVPNFeatureGatekeeper(
            vpnUninstaller: VPNUninstaller(pinningManager: pinningManager),
            subscriptionManager: Application.appDelegate.subscriptionManager
        )
        self.networkProtectionButtonModel = NetworkProtectionNavBarButtonModel(popoverManager: networkProtectionPopoverManager,
                                                                               pinningManager: pinningManager,
                                                                               vpnGatekeeper: vpnGatekeeper,
                                                                               statusReporter: networkProtectionStatusReporter,
                                                                               themeManager: themeManager,
                                                                               vpnUpsellToolbarButtonPromoDelegate: vpnUpsellToolbarButtonPromoDelegate,
                                                                               vpnUpsellDotBadgePromoDelegate: vpnUpsellDotBadgePromoDelegate)
        self.downloadListCoordinator = downloadListCoordinator
        self.bookmarkManager = bookmarkManager
        self.bookmarkDragDropManager = bookmarkDragDropManager
        self.historyCoordinator = historyCoordinator
        self.recentlyClosedCoordinator = recentlyClosedCoordinator
        self.contentBlocking = contentBlocking
        self.permissionManager = permissionManager
        self.fireproofDomains = fireproofDomains
        self.brokenSitePromptLimiter = brokenSitePromptLimiter
        self.brokenSitePromptPresentationCoordinator = brokenSitePromptPresentationCoordinator
        self.featureFlagger = featureFlagger
        self.adBlockingAvailability = adBlockingAvailability
        self.searchPreferences = searchPreferences
        self.appThemeManager = themeManager
        self.aiChatMenuConfig = aiChatMenuConfig
        self.aiChatCoordinator = aiChatCoordinator
        self.defaultBrowserPreferences = defaultBrowserPreferences
        self.downloadsPreferences = downloadsPreferences
        self.tabsPreferences = tabsPreferences
        self.accessibilityPreferences = accessibilityPreferences
        self.showTab = showTab
        self.pixelFiring = pixelFiring
        self.vpnUpsellToolbarButtonPromoDelegate = vpnUpsellToolbarButtonPromoDelegate
        self.vpnUpsellDotBadgePromoDelegate = vpnUpsellDotBadgePromoDelegate
        self.sessionRestorePromptCoordinator = sessionRestorePromptCoordinator
        self.memoryUsageDisplayer = MemoryUsageDisplayer(memoryUsageMonitor: memoryUsageMonitor, featureFlagger: featureFlagger)
        goBackButtonMenuDelegate = NavigationButtonMenuDelegate(
            buttonType: .back,
            tabCollectionViewModel: tabCollectionViewModel,
            historyCoordinator: historyCoordinator,
            tabsPreferences: tabsPreferences
        )
        goForwardButtonMenuDelegate = NavigationButtonMenuDelegate(
            buttonType: .forward,
            tabCollectionViewModel: tabCollectionViewModel,
            historyCoordinator: historyCoordinator,
            tabsPreferences: tabsPreferences
        )
        super.init(nibName: nil, bundle: nil)

        memoryUsageDisplayer.presenter = self
    }

    required init?(coder: NSCoder) {
        fatalError("NavigationBarViewController: Bad initializer")
    }

    deinit {
        autofillPinningPromoCompletion?(.ignored())
        autofillPinningPromoCompletion = nil

#if DEBUG
        addressBarViewController?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        if isLazyVar(named: "downloadsProgressView", initializedIn: self) {
            downloadsProgressView.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        }
        popovers.ensureObjectDeallocated(after: 1.0, do: .interrupt)

        if isViewLoaded {
            goBackButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            goForwardButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            refreshOrStopButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            optionsButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            overflowButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            bookmarkListButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            passwordManagementButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            homeButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            homeButtonSeparator.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            downloadsButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            shareButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            networkProtectionButton.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            navigationButtons.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            addressBarContainer.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            daxLogo.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            addressBarStack.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            menuButtons.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            backgroundColorView.ensureObjectDeallocated(after: 1.0, do: .interrupt)
            backgroundBaseColorView.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        }
#endif
    }

    private func makeAddressBarViewController() -> AddressBarViewController {
        let onboardingPixelReporter = OnboardingPixelReporter()
        let addressBarViewController = AddressBarViewController(tabCollectionViewModel: tabCollectionViewModel,
                                                                bookmarkManager: bookmarkManager,
                                                                historyCoordinator: historyCoordinator,
                                                                privacyConfigurationManager: contentBlocking.privacyConfigurationManager,
                                                                permissionManager: permissionManager,
                                                                burnerMode: burnerMode,
                                                                popovers: popovers,
                                                                searchPreferences: searchPreferences,
                                                                tabsPreferences: tabsPreferences,
                                                                accessibilityPreferences: accessibilityPreferences,
                                                                onboardingPixelReporter: onboardingPixelReporter,
                                                                aiChatMenuConfig: aiChatMenuConfig,
                                                                aiChatCoordinator: aiChatCoordinator,
                                                                featureFlagger: featureFlagger,
                                                                adBlockingAvailability: adBlockingAvailability)

        self.addressBarViewController = addressBarViewController
        self.addressBarViewController?.delegate = self
        return addressBarViewController
    }

    private enum LayoutConstants {
        static let contentSize = CGSize(width: 1675, height: 68)
        static let barHeight: CGFloat = 68
        static let buttonSide: CGFloat = 32
        static let buttonCornerRadius: CGFloat = 4
        static let navigationButtonsLeading: CGFloat = 14
        static let menuButtonsTrailing: CGFloat = 12
        static let addressBarStackSpacing: CGFloat = 16
        static let addressBarVerticalInset: CGFloat = 6
        static let addressBarMinWidth: CGFloat = 212
        /// Pinned views move to the overflow menu rather than squeeze the address bar below this width.
        static let addressBarOverflowWidth: CGFloat = 320
        static let addressBarSideSpacing: CGFloat = 12
        /// The address bar wants to take this share of the window width; it is a low-priority
        /// constraint so the bar keeps contracting with the window while the side gaps stay open,
        /// until `addressBarMinWidth` takes over and the gaps close instead.
        static let addressBarProportionalWidth: CGFloat = 0.6
        static let logoWidth: CGFloat = 44
        static let homeSeparatorWidth: CGFloat = 23
        static let homeSeparatorHeight: CGFloat = 20
        /// Either side of the line between the tab sidebar's toggle and Back.
        static let tabSidebarToggleSeparatorGap: CGFloat = 6
        static let tabSidebarToggleSeparatorSize = CGSize(width: 1, height: 16)
    }

    /// Square, image-only toolbar button with no bezel: `MouseOverButton` draws the hover and pressed fills.
    private func configureToolbarButton(_ button: MouseOverButton, image: NSImage?, action: Selector?) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setButtonType(.momentaryPushIn)
        button.isBordered = false
        button.bezelStyle = .shadowlessSquare
        button.image = image
        button.imagePosition = .imageOnly
        button.title = ""
        button.imageScaling = .scaleProportionallyDown
        button.alignment = .center
        button.contentTintColor = NSColor(resource: .button)
        button.normalTintColor = button.contentTintColor
        button.mouseOverColor = NSColor(resource: .buttonMouseOver)
        button.mouseDownColor = NSColor(resource: .buttonMouseDown)
        button.cornerRadius = LayoutConstants.buttonCornerRadius
        button.target = self
        button.action = action
    }

    private func sizeConstraints(for view: NSView) -> (width: NSLayoutConstraint, height: NSLayoutConstraint) {
        (view.widthAnchor.constraint(equalToConstant: LayoutConstants.buttonSide),
         view.heightAnchor.constraint(equalToConstant: LayoutConstants.buttonSide))
    }

    // swiftlint:disable:next function_body_length
    override func loadView() {
        backgroundBaseColorView = ColorView(frame: NSRect(origin: .zero, size: LayoutConstants.contentSize))
        let view = backgroundBaseColorView!

        backgroundColorView = ColorView(frame: .zero)
        backgroundColorView.translatesAutoresizingMaskIntoConstraints = false

        let windowDraggingView = WindowDraggingView()
        windowDraggingView.translatesAutoresizingMaskIntoConstraints = false

        // MARK: Navigation buttons
        let homeSeparatorBox = NSBox()
        homeSeparatorBox.translatesAutoresizingMaskIntoConstraints = false
        homeSeparatorBox.boxType = .separator
        homeSeparatorBox.setContentHuggingPriority(.init(750), for: .horizontal)

        homeButtonSeparator = NSView()
        homeButtonSeparator.translatesAutoresizingMaskIntoConstraints = false
        homeButtonSeparator.isHidden = true
        homeButtonSeparator.addSubview(homeSeparatorBox)

        goBackButton = LongPressButton(frame: .zero)
        configureToolbarButton(goBackButton, image: NSImage(resource: .back), action: #selector(goBackAction(_:)))
        goForwardButton = LongPressButton(frame: .zero)
        configureToolbarButton(goForwardButton, image: NSImage(resource: .forward), action: #selector(goForwardAction(_:)))
        goForwardButton.tag = 1
        refreshOrStopButton = MouseOverButton(frame: .zero)
        configureToolbarButton(refreshOrStopButton, image: NSImage(resource: .refresh), action: #selector(refreshOrStopAction(_:)))
        refreshOrStopButton.tag = 2
        homeButton = MouseOverButton(frame: .zero)
        configureToolbarButton(homeButton, image: NSImage(resource: .home16), action: #selector(homeButtonAction(_:)))
        homeButton.tag = 3

        navigationButtons = NSStackView(views: [homeButtonSeparator, goBackButton, goForwardButton, refreshOrStopButton, homeButton])
        navigationButtons.translatesAutoresizingMaskIntoConstraints = false
        navigationButtons.orientation = .horizontal
        navigationButtons.distribution = .fill
        navigationButtons.alignment = .centerY
        navigationButtons.spacing = 0
        navigationButtons.detachesHiddenViews = true

        // MARK: Address bar stack
        daxLogo = NSImageView()
        daxLogo.translatesAutoresizingMaskIntoConstraints = false
        daxLogo.image = NSImage(resource: .homePageLogo)
        daxLogo.imageScaling = .scaleProportionallyDown
        daxLogo.imageAlignment = .alignLeft
        daxLogo.refusesFirstResponder = true
        daxLogo.setContentHuggingPriority(.init(251), for: .horizontal)
        daxLogo.setContentHuggingPriority(.init(251), for: .vertical)

        addressBarContainer = NSView()
        addressBarContainer.translatesAutoresizingMaskIntoConstraints = false

        addressBarStack = NSStackView(views: [daxLogo, addressBarContainer])
        addressBarStack.translatesAutoresizingMaskIntoConstraints = false
        addressBarStack.orientation = .horizontal
        addressBarStack.distribution = .fill
        addressBarStack.alignment = .centerY
        addressBarStack.spacing = LayoutConstants.addressBarStackSpacing
        addressBarStack.detachesHiddenViews = true
        addressBarStack.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        addressBarStack.setContentCompressionResistancePriority(.init(250), for: .vertical)

        // MARK: Menu buttons
        shareButton = MouseOverButton(frame: .zero)
        configureToolbarButton(shareButton, image: nil, action: #selector(shareButtonAction(_:)))
        shareButton.isHidden = true
        downloadsButton = MouseOverButton(frame: .zero)
        configureToolbarButton(downloadsButton, image: NSImage(resource: .downloads), action: #selector(downloadsButtonAction(_:)))
        downloadsButton.isHidden = true
        passwordManagementButton = MouseOverButton(frame: .zero)
        configureToolbarButton(passwordManagementButton, image: NSImage(resource: .passwordManagement),
                               action: #selector(passwordManagementButtonAction(_:)))
        bookmarkListButton = MouseOverButton(frame: .zero)
        configureToolbarButton(bookmarkListButton, image: NSImage(resource: .bookmarks), action: #selector(bookmarksButtonAction(_:)))
        networkProtectionButton = NetworkProtectionButton(frame: .zero)
        configureToolbarButton(networkProtectionButton, image: nil,
                               action: #selector(networkProtectionButtonAction(_:)))
        networkProtectionButton.isHidden = true
        overflowButton = MouseOverButton(frame: .zero)
        configureToolbarButton(overflowButton, image: NSImage(resource: .chevronDoubleRight16), action: #selector(overflowButtonAction(_:)))
        optionsButton = MoreOptionsMenuButton(frame: .zero)
        configureToolbarButton(optionsButton, image: NSImage(resource: .settings), action: #selector(optionsButtonAction(_:)))

        menuButtons = NSStackView(views: [duckAIButtonsStackView, tabBarButtonsStackView, shareButton, downloadsButton, passwordManagementButton, bookmarkListButton,
                                          networkProtectionButton, overflowButton, optionsButton])
        menuButtons.translatesAutoresizingMaskIntoConstraints = false
        menuButtons.orientation = .horizontal
        menuButtons.distribution = .fill
        menuButtons.alignment = .centerY
        menuButtons.spacing = 0
        menuButtons.detachesHiddenViews = true
        menuButtons.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        menuButtons.setContentCompressionResistancePriority(.init(250), for: .vertical)

        view.addSubview(backgroundColorView)
        view.addSubview(windowDraggingView)
        view.addSubview(navigationButtons)
        tabSidebarToggleSeparator.translatesAutoresizingMaskIntoConstraints = false
        tabSidebarToggleSeparator.alphaValue = 0
        view.addSubview(tabSidebarToggleSeparator)
        view.addSubview(addressBarStack)
        view.addSubview(menuButtons)

        (goBackButtonWidthConstraint, goBackButtonHeightConstraint) = sizeConstraints(for: goBackButton)
        navigationButtonsLeadingConstraint = navigationButtons.leadingAnchor.constraint(equalTo: view.leadingAnchor,
                                                                                         constant: LayoutConstants.navigationButtonsLeading)
        tabSidebarToggleSeparatorLeadingConstraint = tabSidebarToggleSeparator.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        (goForwardButtonWidthConstraint, goForwardButtonHeightConstraint) = sizeConstraints(for: goForwardButton)
        (refreshButtonWidthConstraint, refreshButtonHeightConstraint) = sizeConstraints(for: refreshOrStopButton)
        (homeButtonWidthConstraint, homeButtonHeightConstraint) = sizeConstraints(for: homeButton)
        (shareButtonWidthConstraint, shareButtonHeightConstraint) = sizeConstraints(for: shareButton)
        (downloadsButtonWidthConstraint, downloadsButtonHeightConstraint) = sizeConstraints(for: downloadsButton)
        (passwordsButtonWidthConstraint, passwordsButtonHeightConstraint) = sizeConstraints(for: passwordManagementButton)
        (bookmarksButtonWidthConstraint, bookmarksButtonHeightConstraint) = sizeConstraints(for: bookmarkListButton)
        (vpnButtonWidthConstraint, vpnButtonHeightConstraint) = sizeConstraints(for: networkProtectionButton)
        (overflowButtonWidthConstraint, overflowButtonHeightConstraint) = sizeConstraints(for: overflowButton)
        (optionsButtonWidthConstraint, optionsButtonHeightConstraint) = sizeConstraints(for: optionsButton)

        navigationBarHeightConstraint = view.heightAnchor.constraint(equalToConstant: LayoutConstants.barHeight)
        logoWidthConstraint = daxLogo.widthAnchor.constraint(equalToConstant: LayoutConstants.logoWidth)
        addressBarMinWidthConstraint = addressBarStack.widthAnchor
            .constraint(greaterThanOrEqualToConstant: LayoutConstants.addressBarMinWidth)
        addressBarTopConstraint = addressBarStack.topAnchor
            .constraint(equalTo: view.topAnchor, constant: LayoutConstants.addressBarVerticalInset)
        addressBarBottomConstraint = view.bottomAnchor
            .constraint(equalTo: addressBarStack.bottomAnchor, constant: LayoutConstants.addressBarVerticalInset)
        addressBarLeftToNavButtonsConstraint = addressBarStack.leadingAnchor
            .constraint(greaterThanOrEqualTo: navigationButtons.trailingAnchor, constant: LayoutConstants.addressBarSideSpacing)
        navigationBarRightToMenuButtonsConstraint = menuButtons.leadingAnchor
            .constraint(greaterThanOrEqualTo: addressBarStack.trailingAnchor, constant: LayoutConstants.addressBarSideSpacing)
        addressBarProportionalWidthConstraint = addressBarStack.widthAnchor
            .constraint(equalTo: view.widthAnchor, multiplier: LayoutConstants.addressBarProportionalWidth)
        addressBarProportionalWidthConstraint.priority = .init(250)

        let addressBarCenterX = addressBarStack.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        addressBarCenterX.priority = .init(100)

        NSLayoutConstraint.activate([
            navigationBarHeightConstraint,

            backgroundColorView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: backgroundColorView.trailingAnchor),
            backgroundColorView.topAnchor.constraint(equalTo: view.topAnchor),
            view.bottomAnchor.constraint(equalTo: backgroundColorView.bottomAnchor),

            windowDraggingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: windowDraggingView.trailingAnchor),
            windowDraggingView.topAnchor.constraint(equalTo: view.topAnchor),
            view.bottomAnchor.constraint(equalTo: windowDraggingView.bottomAnchor),

            homeButtonSeparator.widthAnchor.constraint(equalToConstant: LayoutConstants.homeSeparatorWidth),
            homeButtonSeparator.heightAnchor.constraint(equalToConstant: LayoutConstants.buttonSide),
            homeSeparatorBox.heightAnchor.constraint(equalToConstant: LayoutConstants.homeSeparatorHeight),
            homeSeparatorBox.centerXAnchor.constraint(equalTo: homeButtonSeparator.centerXAnchor),
            homeSeparatorBox.centerYAnchor.constraint(equalTo: homeButtonSeparator.centerYAnchor),

            goBackButtonWidthConstraint, goBackButtonHeightConstraint,
            goForwardButtonWidthConstraint, goForwardButtonHeightConstraint,
            refreshButtonWidthConstraint, refreshButtonHeightConstraint,
            homeButtonWidthConstraint, homeButtonHeightConstraint,
            shareButtonWidthConstraint, shareButtonHeightConstraint,
            downloadsButtonWidthConstraint, downloadsButtonHeightConstraint,
            passwordsButtonWidthConstraint, passwordsButtonHeightConstraint,
            bookmarksButtonWidthConstraint, bookmarksButtonHeightConstraint,
            vpnButtonWidthConstraint, vpnButtonHeightConstraint,
            overflowButtonWidthConstraint, overflowButtonHeightConstraint,
            optionsButtonWidthConstraint, optionsButtonHeightConstraint,

            navigationButtonsLeadingConstraint,
            tabSidebarToggleSeparatorLeadingConstraint,
            tabSidebarToggleSeparator.centerYAnchor.constraint(equalTo: navigationButtons.centerYAnchor),
            tabSidebarToggleSeparator.widthAnchor.constraint(equalToConstant: LayoutConstants.tabSidebarToggleSeparatorSize.width),
            tabSidebarToggleSeparator.heightAnchor.constraint(equalToConstant: LayoutConstants.tabSidebarToggleSeparatorSize.height),
            navigationButtons.centerYAnchor.constraint(equalTo: addressBarContainer.centerYAnchor),

            logoWidthConstraint,
            addressBarMinWidthConstraint!,
            addressBarTopConstraint,
            addressBarBottomConstraint,
            addressBarLeftToNavButtonsConstraint,
            addressBarProportionalWidthConstraint,
            addressBarCenterX,

            menuButtons.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            view.trailingAnchor.constraint(equalTo: menuButtons.trailingAnchor,
                                           constant: LayoutConstants.menuButtonsTrailing),
            navigationBarRightToMenuButtonsConstraint,
        ])

        // The address bar is its own controller so it keeps its own state and lifecycle;
        // embed it as a child rather than reaching into its views from here.
        let addressBarViewController = makeAddressBarViewController()
        addChild(addressBarViewController)
        // Pinned with constraints rather than `addAndLayout`: the container has no size yet at
        // `loadView()` time, so autoresizing would have to grow the child from a zero frame.
        let addressBarView = addressBarViewController.view
        addressBarView.translatesAutoresizingMaskIntoConstraints = false
        addressBarContainer.addSubview(addressBarView)
        NSLayoutConstraint.activate([
            addressBarView.leadingAnchor.constraint(equalTo: addressBarContainer.leadingAnchor),
            addressBarContainer.trailingAnchor.constraint(equalTo: addressBarView.trailingAnchor),
            addressBarView.topAnchor.constraint(equalTo: addressBarContainer.topAnchor),
            addressBarContainer.bottomAnchor.constraint(equalTo: addressBarView.bottomAnchor),
        ])

        self.view = view
    }

    override func viewDidLoad() {
        setupAccessibility()

        view.wantsLayer = true
        view.layer?.masksToBounds = false
        addressBarContainer.wantsLayer = true
        addressBarContainer.layer?.masksToBounds = false

        setupBackgroundViewsAndColors()
        setupAsBurnerWindowIfNeeded(theme: theme)
        menuButtons.spacing = theme.navigationToolbarButtonsSpacing
        menuButtons.setCustomSpacing(8, after: duckAIButtonsStackView)
        tabBarButtonsStackView.spacing = theme.navigationToolbarButtonsSpacing

        setupNavigationButtons()
        setupOverflowMenu()
        setupNetworkProtectionButton()
        setupQuickFeedbackButton()
        setupAddressBarUpdateButton()

        subscribeToThemeChanges()
        listenToPasswordManagerNotifications()
        listenToMessageNotifications()
        listenToFeedbackFormNotifications()

        updateDownloadsButton(source: .default)
        updatePasswordManagementButton()
        updateBookmarksButton()
        updateShareButton()

        if isInPopUpWindow {
            overflowButton.isHidden = true

            addressBarTopConstraint.constant = 0
            addressBarBottomConstraint.constant = 0

            addressBarLeftToNavButtonsConstraint.isActive = false
            navigationButtons.isHidden = true

            optionsButton.isHidden = true

            addressBarProportionalWidthConstraint.isActive = false
            addressBarMinWidthConstraint?.isActive = false
            navigationBarRightToMenuButtonsConstraint.isActive = false

            // This pulls the Privacy Dashboard button to the left for the popup
            NSLayoutConstraint.activate([
                addressBarStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 72),
                addressBarStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -72),
            ])

        } else /* !isInPopUpWindow */ {
            updateHomeButton()
            addContextMenu()

            listenToVPNToggleNotifications()
            listenToPinningManagerNotifications()
            subscribeToNavigationBarWidthChanges()
            listenToSessionRestoreNotifications()

            NSLayoutConstraint.activate([
                // max width
                addressBarStack.widthAnchor.constraint(lessThanOrEqualToConstant: 832),
            ])
        }

#if DEBUG
        addDebugNotificationListeners()
#endif

        setupWebExtensionButtons()

        memoryUsageDisplayer.setUpMemoryMonitorView()
    }

    private func setupWebExtensionButtons() {
        if #available(macOS 15.4, *) {
            let updater = WebExtensionNavigationBarUpdater(webExtensionManagerProvider: { NSApp.delegateTyped.webExtensionManager },
                                                           themeManager: appThemeManager,
                                                           container: menuButtons,
                                                           isPrivateWindow: tabCollectionViewModel.isBurner,
                                                           selectedTabProvider: { [weak self] in self?.tabCollectionViewModel.selectedTabViewModel?.tab },
                                                           nativeMessagingAlertPresenter: makeNativeMessagingAlertPresenter(),
                                                           updatePermissionsPromptPresenter: DefaultWebExtensionUpdatePermissionsPromptPresenter(
                                                               presentingViewController: self,
                                                               themeManager: appThemeManager))
            updater.startUpdating()
            webExtensionNavigationBarUpdater = updater
            subscribeToWebExtensionInstalls(updater: updater)
        }
    }

    @available(macOS 15.4, *)
    private func makeNativeMessagingAlertPresenter() -> NativeMessagingAlertPresenter {
        NativeMessagingAlertPresenter(
            limitationProvider: { NSApp.delegateTyped.webExtensionManager },
            alertPresenter: WebExtensionAlertPresenter(windowProvider: { [weak self] in self?.view.window }, themeManager: appThemeManager),
            windowControllersManager: Application.appDelegate.windowControllersManager
        )
    }

    /// Only the window the install started from shows the popover.
    @available(macOS 15.4, *)
    private func subscribeToWebExtensionInstalls(updater: WebExtensionNavigationBarUpdater) {
        webExtensionInstalledCancellable = NotificationCenter.default.publisher(for: .chromeWebStoreExtensionInstalled)
            .sink { [weak self, weak updater] notification in
                guard let self, let updater,
                      let window = notification.object as? NSWindow, window === view.window,
                      let extensionId = notification.userInfo?[ChromeWebStoreUserScript.UserInfoKeys.extensionID] as? String else { return }
                updater.showAddedPopover(forChromeWebStoreID: extensionId, parent: self)
            }
    }

    override func viewWillAppear() {
        // Subscribe in viewWillAppear to prevent leaks in tests
        subscribeToSelectedTabViewModel()
        // should be called when the view is about to appear,
        // otherwise the progress indicator gets misplaced
        subscribeToDownloads()
    }

    override func viewDidAppear() {
        super.viewDidAppear()

        updateNavigationBarForCurrentWidth()
        sessionRestorePromptCoordinator.markUIReady()
        setupAsBurnerWindowIfNeeded(theme: theme)
    }

    func windowWillClose() {
        resolveAutofillPinningPromo(with: .ignored())
    }

    override func viewWillLayout() {
        super.viewWillLayout()

        updateNavigationBarForCurrentWidth()
    }

    func resizeAddressBar(for sizeClass: AddressBarSizeClass, allowsAsync: Bool = true, animated: Bool) {
        daxFadeInAnimation?.cancel()
        heightChangeAnimation?.cancel()

        let addressBarStyleProvider = theme.addressBarStyleProvider

        daxLogo.alphaValue = !sizeClass.isLogoVisible ? 1 : 0 // initial value to animate from
        daxLogo.isHidden = addressBarStyleProvider.shouldShowNewSearchIcon

        let performResize = { [weak self] in
            guard let self else { return }

            let height: NSLayoutConstraint = animated ? navigationBarHeightConstraint.animator() : navigationBarHeightConstraint
            height.constant = addressBarStyleProvider.navigationBarHeight(for: sizeClass)

            let barTop: NSLayoutConstraint = animated ? addressBarTopConstraint.animator() : addressBarTopConstraint
            barTop.constant = addressBarStyleProvider.addressBarTopPadding(for: sizeClass)

            let bottom: NSLayoutConstraint = animated ? addressBarBottomConstraint.animator() : addressBarBottomConstraint
            bottom.constant = addressBarStyleProvider.addressBarBottomPadding(for: sizeClass)

            let logoWidth: NSLayoutConstraint = animated ? logoWidthConstraint.animator() : logoWidthConstraint
            logoWidth.constant = sizeClass.logoWidth

            resizeAddressBarWidth()
        }

        let prepareNavigationBar = { [weak self] in
            guard let self else { return }

            addressBarStack.spacing = theme.addressBarStyleProvider.addressBarStackSpacing(for: sizeClass)
            daxLogoWidth = sizeClass.logoWidth + addressBarStack.spacing
        }

        let heightChange: () -> Void
        if animated, let window = view.window, window.isVisible == true {
            heightChange = {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.1
                    prepareNavigationBar()
                    performResize()
                }
            }
            let fadeIn = DispatchWorkItem { [weak self] in
                guard let self else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    self.daxLogo.alphaValue = sizeClass.isLogoVisible ? 1 : 0
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: fadeIn)
            self.daxFadeInAnimation = fadeIn
        } else {
            daxLogo.alphaValue = sizeClass.isLogoVisible ? 1 : 0
            heightChange = {
                prepareNavigationBar()
                performResize()
            }
        }

        if let window = view.window, window.isVisible, allowsAsync {
            let dispatchItem = DispatchWorkItem(block: heightChange)
            DispatchQueue.main.async(execute: dispatchItem)
            self.heightChangeAnimation = dispatchItem
            return
        }

        // Update Synchronously
        prepareNavigationBar()
        heightChange()
    }

    private func resizeAddressBarWidth() {
        addressBarViewController?.refreshAddressBarBackgroundWidth()
    }

    private func updatePasswordManagementButton() {
        if !isInPopUpWindow {
            passwordManagementButton.menu = NSMenu {
                NSMenuItem(title: pinningManager.shortcutTitle(for: .autofill),
                           action: #selector(toggleAutofillPanelPinning),
                           keyEquivalent: "")
            }
        }

        let url = tabCollectionViewModel.selectedTabViewModel?.tab.content.userEditableUrl

        passwordManagementButton.image = theme.iconsProvider.navigationToolbarIconsProvider.passwordManagerButtonImage

        if popovers.hasAnySavePopoversVisible() {
            return
        }

        if popovers.isPasswordManagementDirty {
            passwordManagementButton.image = NSImage(resource: .passwordManagementDirty)
            return
        }

#if DEBUG
        if Self.forceShowButtonsInPopup && isInPopUpWindow {
            passwordManagementButton.isHidden = false
            return
        }
#endif
        if pinningManager.isPinned(.autofill) && !isInPopUpWindow {
            passwordManagementButton.isHidden = false
        } else {
            // Keep the button visible while the onboarding popover is anchored to it, otherwise hiding the button
            // collapses the stack view and the popover detaches to a stray position.
            passwordManagementButton.isShown = popovers.isPasswordManagementPopoverShown
            || isAutoFillAutosaveMessageVisible
            || popovers.isAutofillOnboardingPopoverShown
        }

        popovers.passwordManagementDomain = nil
        guard let url = url, let hostAndPort = url.hostAndPort() else {
            return
        }

        popovers.passwordManagementDomain = hostAndPort
    }

    private func updateHomeButton() {
        defer {
            if let tabSidebarToggleTrailing {
                setTabSidebarToggleSlot(trailing: tabSidebarToggleTrailing, animated: false)
            }
        }
        guard !isInPopUpWindow,
              pinningManager.isPinned(.homeButton) else {

            homeButton.isHidden = true
            homeButtonSeparator.isHidden = true
            return
        }
        homeButton.menu = NSMenu()
        homeButton.isHidden = false

        if let homeButtonView = navigationButtons.arrangedSubviews.first(where: { $0.tag == Self.homeButtonTag }) {
            navigationButtons.removeArrangedSubview(homeButtonView)
            if Self.homeButtonPosition == .left {
                navigationButtons.insertArrangedSubview(homeButtonView, at: Self.homeButtonLeftPosition)
                homeButtonSeparator.isHidden = false
            } else {
                navigationButtons.insertArrangedSubview(homeButtonView, at: navigationButtons.arrangedSubviews.count)
                homeButtonSeparator.isHidden = true
            }
        }
    }

    private func updateNetworkProtectionButton() {
        let isPinned = pinningManager.isPinned(.networkProtection)
        vpnUpsellToolbarButtonPromoDelegate.handlePinningChange(isPinned: isPinned)
        vpnUpsellDotBadgePromoDelegate.handlePinningChange(isPinned: isPinned)
        networkProtectionButtonModel.updateVisibility()
    }

    private func updateShareButton() {
        let isPinned = pinningManager.isPinned(.share)
        shareButton.isHidden = !isPinned || isInPopUpWindow
    }

    private enum DownloadsButtonUpdateSource {
        case pinnedViewsNotification
        case popoverDidClose
        case update(DownloadListCoordinator.Update)
        case `default`
    }
    private func updateDownloadsButton(source: DownloadsButtonUpdateSource) {
        if !isInPopUpWindow {
            downloadsButton.menu = NSMenu {
                NSMenuItem(title: pinningManager.shortcutTitle(for: .downloads),
                           action: #selector(toggleDownloadsPanelPinning(_:)),
                           keyEquivalent: "")
            }
        }

#if DEBUG
        if Self.forceShowButtonsInPopup && isInPopUpWindow {
            downloadsButton.isHidden = false
            downloadsButton.image = NSImage(resource: .downloads)
            return
        }
#endif
        if pinningManager.isPinned(.downloads) && !isInPopUpWindow {
            downloadsButton.isShown = true
            return
        }

        let fireWindowSession = FireWindowSessionRef(window: view.window)
        let hasActiveDownloads = downloadListCoordinator.hasActiveDownloads(for: fireWindowSession)
        downloadsButton.image = hasActiveDownloads ? NSImage(resource: .downloadsActive) : NSImage(resource: .downloads)

        let hasDownloads = downloadListCoordinator.hasDownloads(for: fireWindowSession)
        if !hasDownloads {
            invalidateDownloadButtonHidingTimer()
        }
        let isTimerActive = downloadsButtonHidingTimer != nil

        downloadsButton.isShown = if popovers.isDownloadsPopoverShown {
            true
        } else if case .popoverDidClose = source, hasDownloads {
            true
        } else if hasDownloads, case .update(let update) = source,
                  update.item.fireWindowSession == fireWindowSession,
                  update.item.added.addingTimeInterval(Constants.downloadsButtonAutoHidingInterval) > Date() {
            true
        } else {
            hasActiveDownloads || isTimerActive
        }

        if downloadsButton.isShown {
            setDownloadButtonHidingTimer()
        }

        // If the user has selected Hide Downloads from the navigation bar context menu, and no downloads are active, then force it to be hidden
        // even if the timer is active.
        if case .pinnedViewsNotification = source {
            if !pinningManager.isPinned(.downloads) || isInPopUpWindow {
                invalidateDownloadButtonHidingTimer()
                downloadsButton.isShown = hasActiveDownloads
            }
        }
    }

    private func setDownloadButtonHidingTimer() {
        guard downloadsButtonHidingTimer == nil else { return }

        let timerBlock: (Timer) -> Void = { [weak self] _ in
            guard let self = self else { return }

            self.invalidateDownloadButtonHidingTimer()
            self.hideDownloadButtonIfPossible()
        }

        downloadsButtonHidingTimer = Timer.scheduledTimer(withTimeInterval: Constants.downloadsButtonAutoHidingInterval,
                                                          repeats: false,
                                                          block: timerBlock)
    }

    private func invalidateDownloadButtonHidingTimer() {
        self.downloadsButtonHidingTimer?.invalidate()
        self.downloadsButtonHidingTimer = nil
    }

    private func hideDownloadButtonIfPossible() {
        if (pinningManager.isPinned(.downloads) && !isInPopUpWindow) ||
            downloadListCoordinator.hasActiveDownloads(for: FireWindowSessionRef(window: view.window)) ||
            popovers.isDownloadsPopoverShown { return }

        downloadsButton.isHidden = true
    }

    private func updateBookmarksButton() {
        guard !isInPopUpWindow else {
            bookmarkListButton.isHidden = true
            return
        }

        let menu = NSMenu()
        let title = pinningManager.shortcutTitle(for: .bookmarks)
        menu.addItem(withTitle: title, action: #selector(toggleBookmarksPanelPinning(_:)), keyEquivalent: "")

        bookmarkListButton.menu = menu

        if pinningManager.isPinned(.bookmarks) {
            bookmarkListButton.isHidden = false
        } else {
            bookmarkListButton.isHidden = !popovers.bookmarkListPopoverShown
        }
    }

    private func promptToSaveAutofillData(_ data: AutofillData) {
        let autofillPreferences = AutofillPreferences()

        if autofillPreferences.isUsernamesAndPasswordsAutofillActive, let credentials = data.credentials {
            Logger.passwordManager.debug("Presenting Save Credentials popover")
            popovers.displaySaveCredentials(credentials,
                                            automaticallySaved: data.automaticallySavedCredentials,
                                            backfilled: data.backfilled,
                                            usingView: passwordManagementButton,
                                            withDelegate: self)
        } else if autofillPreferences.isPaymentMethodsAutofillActive, let card = data.creditCard {
            guard CreditCardValidation.isValidCardNumber(CreditCardValidation.extractDigits(from: card.cardNumber)) else {
                Logger.autofill.debug("Invalid credit card number, not presenting save popover")
                return
            }

            Logger.passwordManager.debug("Presenting Save Credit Card popover")
            popovers.displaySavePaymentMethod(card,
                                              usingView: passwordManagementButton,
                                              withDelegate: self)
        } else if autofillPreferences.isAddressesAutofillActive, let identity = data.identity {
            Logger.passwordManager.debug("Presenting Save Identity popover")
            popovers.displaySaveIdentity(identity,
                                         usingView: passwordManagementButton,
                                         withDelegate: self)
        } else {
            Logger.passwordManager.error("Received save autofill data call, but there was no data to present")
        }
    }

    func userInteraction(prevented: Bool) {
        allowsUserInteraction = !prevented

        controlsForUserPrevention.forEach { control in
            control?.isEnabled = !prevented
        }
        // A locked address bar shows only its text, like the welcome page.
        addressBarViewController?.buttonsContainerView.isHidden = prevented
    }

    // MARK: - Setup

    func listenToVPNToggleNotifications() {
        vpnToggleCancellable = NotificationCenter.default.publisher(for: .ToggleNetworkProtectionInMainWindow).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard self?.view.window?.isKeyWindow == true else {
                return
            }

            self?.toggleNetworkProtectionPopover()
        }
    }

    func listenToPasswordManagerNotifications() {
        passwordManagerNotificationCancellable = NotificationCenter.default.publisher(for: .PasswordManagerChanged).sink { [weak self] _ in
            self?.updatePasswordManagementButton()
        }
    }

    func listenToPinningManagerNotifications() {
        pinnedViewsNotificationCancellable = NotificationCenter.default.publisher(for: .PinnedViewsChanged).sink { [weak self] notification in
            guard let self = self else {
                return
            }

            if let userInfo = notification.userInfo as? [String: Any],
               let viewType = userInfo[LocalPinningManager.pinnedViewChangedNotificationViewTypeKey] as? String,
               let view = PinnableView(rawValue: viewType) {
                updateNavigationBarForCurrentWidth()
                switch view {
                case .autofill:
                    self.updatePasswordManagementButton()
                case .bookmarks:
                    self.updateBookmarksButton()
                case .downloads:
                    self.updateDownloadsButton(source: .pinnedViewsNotification)
                case .homeButton:
                    self.updateHomeButton()
                case .feedback:
                    self.updateQuickFeedbackButtonVisibility()
                case .networkProtection:
                    self.updateNetworkProtectionButton()
                case .share:
                    self.updateShareButton()
                }
            } else {
                assertionFailure("Failed to get changed pinned view type")
                self.updateBookmarksButton()
                self.updatePasswordManagementButton()
            }
        }
    }

    func listenToMessageNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(showFireproofingFeedback(_:)),
                                               name: FireproofDomains.Constants.newFireproofDomainNotification,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(showPrivateEmailCopiedToClipboard(_:)),
                                               name: Notification.Name.privateEmailCopiedToClipboard,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(showLoginAutosavedFeedback(_:)),
                                               name: .loginAutoSaved,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(showPasswordsAutoPinnedFeedback(_:)),
                                               name: .passwordsAutoPinned,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(showAutoconsentFeedback(_:)),
                                               name: AutoconsentUserScript.newSitePopupHiddenNotification,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(attemptToShowBrokenSitePrompt(_:)),
                                               name: .pageRefreshMonitorDidDetectRefreshPattern,
                                               object: nil)

        UserDefaults.netP
            .publisher(for: \.networkProtectionShouldShowVPNUninstalledMessage)
            .receive(on: DispatchQueue.main)
            .removeDuplicates()
            .sink { [weak self] shouldShowUninstalledMessage in
                if shouldShowUninstalledMessage {
                    self?.showVPNUninstalledFeedback()
                    UserDefaults.netP.networkProtectionShouldShowVPNUninstalledMessage = false
                }
            }
            .store(in: &cancellables)
    }

    func listenToFeedbackFormNotifications() {
        feedbackFormCancellable = NotificationCenter.default.publisher(for: .OpenUnifiedFeedbackForm).receive(on: DispatchQueue.main).sink { notification in
            let source = UnifiedFeedbackSource(userInfo: notification.userInfo)
            Application.appDelegate.windowControllersManager.showShareFeedbackModal(source: source)
        }
    }

    func listenToSessionRestoreNotifications() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(showSessionRestorePromptPopover(_:)),
                                               name: .sessionRestorePromptShouldBeShown,
                                               object: nil)
    }

    private func setupNavigationButtons() {
        goBackButton.sendAction(on: [.leftMouseUp, .otherMouseDown])
        let backButtonMenu = NSMenu()
        backButtonMenu.delegate = goBackButtonMenuDelegate
        goBackButton.menu = backButtonMenu
        goBackButton.setAccessibilityIdentifier("NavigationBarViewController.BackButton")
        goBackButton.setAccessibilityTitle(UserText.navigateBack)
        goBackButton.toolTip = ShortcutTooltip.back.value

        goForwardButton.sendAction(on: [.leftMouseUp, .otherMouseDown])
        let forwardButtonMenu = NSMenu()
        forwardButtonMenu.delegate = goForwardButtonMenuDelegate
        goForwardButton.menu = forwardButtonMenu
        goForwardButton.setAccessibilityIdentifier("NavigationBarViewController.ForwardButton")
        goForwardButton.setAccessibilityTitle(UserText.navigateForward)
        goForwardButton.toolTip = ShortcutTooltip.forward.value

        refreshOrStopButton.setAccessibilityIdentifier("NavigationBarViewController.RefreshOrStopButton")
        refreshOrStopButton.setAccessibilityTitle(UserText.reloadPage)
        refreshOrStopButton.toolTip = ShortcutTooltip.reload.value // updated on `$isLoading` value change

        homeButton.sendAction(on: [.leftMouseUp, .otherMouseDown])
        homeButton.setAccessibilityIdentifier("NavigationBarViewController.HomeButton")
        homeButton.setAccessibilityTitle(UserText.mainMenuViewHome)
        homeButton.toolTip = UserText.homeButtonTooltip

        networkProtectionButton.sendAction(on: .leftMouseDown)
        networkProtectionButton.setAccessibilityIdentifier("NavigationBarViewController.vpnButton")
        networkProtectionButton.setAccessibilityTitle(UserText.networkProtectionButtonTooltip)
        networkProtectionButton.toolTip = UserText.networkProtectionButtonTooltip

        downloadsButton.sendAction(on: .leftMouseDown)
        downloadsButton.setAccessibilityIdentifier("NavigationBarViewController.downloadsButton")
        downloadsButton.setAccessibilityTitle(ShortcutTooltip.downloads.value)
        downloadsButton.toolTip = ShortcutTooltip.downloads.value

        shareButton.sendAction(on: .leftMouseDown)
        shareButton.setAccessibilityIdentifier("NavigationBarViewController.shareButton")
        shareButton.setAccessibilityTitle(UserText.shareMenuItem)
        shareButton.toolTip = UserText.shareMenuItem

        passwordManagementButton.sendAction(on: .leftMouseDown)
        passwordManagementButton.setAccessibilityIdentifier("NavigationBarViewController.passwordsButton")
        passwordManagementButton.setAccessibilityTitle(UserText.passwordsShortcutTooltip)
        passwordManagementButton.toolTip = UserText.passwordsShortcutTooltip

        bookmarkListButton.sendAction(on: .leftMouseDown)
        bookmarkListButton.registerForDraggedTypes(BookmarkDragDropManager.draggedTypes)
        bookmarkListButton.delegate = self
        bookmarkListButton.setAccessibilityIdentifier("NavigationBarViewController.bookmarkListButton")
        bookmarkListButton.setAccessibilityTitle(UserText.bookmarksShortcutTooltip)
        bookmarkListButton.toolTip = UserText.bookmarksShortcutTooltip

        optionsButton.sendAction(on: .leftMouseDown)
        optionsButton.setAccessibilityIdentifier("NavigationBarViewController.optionsButton")
        optionsButton.setAccessibilityTitle(UserText.applicationMenuTooltip)
        optionsButton.toolTip = UserText.applicationMenuTooltip

        navigationButtons.spacing = theme.navigationToolbarButtonsSpacing
        setupNavigationButtonIcons()
        setupNavigationButtonColors()
        setupNavigationButtonsSize()
        setupNavigationButtonsCornerRadius()
    }

    private func setupNavigationButtonIcons() {
        let iconsProvider = theme.iconsProvider

        goBackButton.image = iconsProvider.navigationToolbarIconsProvider.backButtonImage
        goForwardButton.image = iconsProvider.navigationToolbarIconsProvider.forwardButtonImage
        refreshOrStopButton.image = iconsProvider.navigationToolbarIconsProvider.reloadButtonImage
        homeButton.image = iconsProvider.navigationToolbarIconsProvider.homeButtonImage

        downloadsButton.image = iconsProvider.navigationToolbarIconsProvider.downloadsButtonImage
        shareButton.image = iconsProvider.navigationToolbarIconsProvider.shareButtonImage
        passwordManagementButton.image = iconsProvider.navigationToolbarIconsProvider.passwordManagerButtonImage
        bookmarkListButton.image = iconsProvider.navigationToolbarIconsProvider.bookmarksButtonImage
        optionsButton.image = iconsProvider.navigationToolbarIconsProvider.moreOptionsbuttonImage
        overflowButton.image = iconsProvider.navigationToolbarIconsProvider.overflowButtonImage
    }

    private func setupNavigationButtonColors() {
        let allButtons: [MouseOverButton] = [
            goBackButton, goForwardButton, refreshOrStopButton, homeButton,
            downloadsButton, shareButton, passwordManagementButton, bookmarkListButton, optionsButton,
            networkProtectionButton, feedbackButton
        ].compactMap { $0 }

        let colorsProvider = theme.colorsProvider

        allButtons.forEach { button in
            button.normalTintColor = colorsProvider.iconsColor
            button.mouseOverColor = colorsProvider.buttonMouseOverColor
        }
    }

    private func setupNavigationButtonsSize() {
        let addressBarStyleProvider = theme.addressBarStyleProvider

        goBackButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        goBackButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        goForwardButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        goForwardButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        refreshButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        refreshButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        homeButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        homeButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        downloadsButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        downloadsButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        shareButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        shareButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        passwordsButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        passwordsButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        bookmarksButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        bookmarksButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        vpnButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        vpnButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        overflowButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        overflowButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        optionsButtonWidthConstraint.constant = addressBarStyleProvider.addressBarButtonSize
        optionsButtonHeightConstraint.constant = addressBarStyleProvider.addressBarButtonSize
    }

    private func setupBackgroundViewsAndColors() {
        let colorsProvider = theme.colorsProvider
        tabSidebarToggleSeparator.backgroundColor = theme.palette.surfaceDecorationSecondary

        if let topCornerRadius = theme.navigationBarStyleProvider.topCornerRadius, !isInTabSidebarLayout {
            backgroundBaseColorView.backgroundColor = colorsProvider.baseBackgroundColor
            backgroundColorView.backgroundColor = colorsProvider.navigationBackgroundColor
            backgroundColorView.cornerRadius = topCornerRadius
            backgroundColorView.roundedCorners = [.topLeft, .topRight]
            backgroundColorView.isHidden = false
        } else {
            backgroundBaseColorView.backgroundColor = colorsProvider.navigationBackgroundColor
            backgroundColorView.isHidden = true
        }
    }

    private func addFireWindowBackgroundViewIfNeeded() {
        if fireWindowBackgroundView == nil {
            let imageView = NSImageView()
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.imageScaling = .scaleAxesIndependently
            imageView.imageAlignment = .alignBottom
            imageView.isHidden = true
            fireWindowBackgroundView = imageView
        }

        guard let fireWindowBackgroundView, fireWindowBackgroundView.superview == nil else { return }

        view.addSubview(fireWindowBackgroundView, positioned: .above, relativeTo: backgroundColorView)

        NSLayoutConstraint.activate([
            fireWindowBackgroundView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fireWindowBackgroundView.topAnchor.constraint(equalTo: view.topAnchor),
            fireWindowBackgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            fireWindowBackgroundView.widthAnchor.constraint(equalToConstant: 96)
        ])
    }

    private func setupAsBurnerWindowIfNeeded(theme: (any ThemeStyleProviding)? = nil) {
        guard tabCollectionViewModel.isBurner, isInPopUpWindow else {
            return
        }

        addFireWindowBackgroundViewIfNeeded()

        guard let fireWindowBackgroundView else { return }
        let currentTheme = theme ?? self.theme
        fireWindowBackgroundView.image = currentTheme.fireWindowGraphic
        fireWindowBackgroundView.isHidden = false

        // Set blended background colors for buttons that overlap with fire graphic
        let navBarColor = currentTheme.colorsProvider.navigationBackgroundColor
        let blendedMouseOverColor = navBarColor.blended(withFraction: 0.4, of: currentTheme.colorsProvider.buttonMouseOverColor)
        let blendedMouseDownColor = navBarColor.blended(withFraction: 0.4, of: currentTheme.colorsProvider.buttonMouseDownColor)

        downloadsButton.backgroundColor = navBarColor.withAlphaComponent(0.4)
        downloadsButton.mouseOverColor = blendedMouseOverColor
        downloadsButton.mouseDownColor = blendedMouseDownColor

        passwordManagementButton.backgroundColor = navBarColor.withAlphaComponent(0.4)
        passwordManagementButton.mouseOverColor = blendedMouseOverColor
        passwordManagementButton.mouseDownColor = blendedMouseDownColor
    }

    private func setupNavigationButtonsCornerRadius() {
        goBackButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        goForwardButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        refreshOrStopButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        homeButton.setCornerRadius(theme.toolbarButtonsCornerRadius)

        downloadsButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        shareButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        passwordManagementButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        bookmarkListButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        networkProtectionButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        optionsButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        overflowButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
    }

    private func subscribeToSelectedTabViewModel() {
        guard selectedTabViewModelCancellable == nil else { return }
        selectedTabViewModelCancellable = tabCollectionViewModel.$selectedTabViewModel.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.subscribeToNavigationActionFlags()
            self?.subscribeToCredentialsToSave()
            self?.subscribeToTabContent()
        }
    }

    private func subscribeToTabContent() {
        urlCancellable = tabCollectionViewModel.selectedTabViewModel?.tab.$content
            .receive(on: DispatchQueue.main)
            .sink(receiveValue: { [weak self] content in
                self?.updatePasswordManagementButton()
                self?.updateWebExtensionButtonsVisibility(for: content)
            })
    }

    /// Web extension buttons show on web pages, extension pages and the New Tab page. Native content hides them.
    private func updateWebExtensionButtonsVisibility(for content: TabContent) {
        guard #available(macOS 15.4, *),
              let updater = webExtensionNavigationBarUpdater as? WebExtensionNavigationBarUpdater else { return }
        let isNewTab = if case .newtab = content { true } else { false }
        let isExtensionPage = if case .webExtensionUrl = content { true } else { false }
        updater.buttonsAreVisible = content.displaysContentInWebView || content.usesExternalWebView || isNewTab || isExtensionPage
        updater.refreshActions()
    }

    private func subscribeToDownloads() {
        guard downloadsCancellables.isEmpty else { return }
        // show Downloads button on download completion for downloads started from non-Fire window
        downloadListCoordinator.updates
            .filter { update in
                // filter download completion events only
                !update.item.isBurner && update.isDownloadCompletedUpdate
            }
            .throttle(for: 0.5, scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                guard let self, !self.isDownloadsPopoverShown,
                      downloadsPreferences.shouldOpenPopupOnCompletion,
                      downloadsButton.window?.isKeyWindow == true else { return }

                self.popovers.showDownloadsPopoverAndAutoHide(from: downloadsButton, popoverDelegate: self, downloadsDelegate: self)
            }
            .store(in: &downloadsCancellables)

        // update Downloads button visibility and state
        downloadListCoordinator.updates
            .throttle(for: 1.0, scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] update in
                guard let self, self.view.window?.isVisible == true else { return }
                self.updateDownloadsButton(source: .update(update))
            }
            .store(in: &downloadsCancellables)

        // update Downloads button total progress indicator
        let combinedDownloadProgress = downloadListCoordinator.combinedDownloadProgressCreatingIfNeeded(for: FireWindowSessionRef(window: view.window))
        combinedDownloadProgress.publisher(for: \.totalUnitCount)
            .combineLatest(combinedDownloadProgress.publisher(for: \.completedUnitCount))
            .map { (total, completed) -> Double? in
                guard total > 0, completed < total else { return nil }
                return Double(completed) / Double(total)
            }
            .dropFirst()
            .throttle(for: 0.2, scheduler: DispatchQueue.main, latest: true)
            .sink { [weak downloadsProgressView] progress in
                guard let downloadsProgressView else { return }
                if progress == nil, downloadsProgressView.progress != 1 {
                    // show download completed animation before hiding
                    downloadsProgressView.setProgress(1, animated: true)
                }
                downloadsProgressView.setProgress(progress, animated: true)
            }
            .store(in: &downloadsCancellables)
    }

    private func addContextMenu() {
        let menu = NSMenu()
        menu.delegate = self
        self.view.menu = menu
    }

    private func subscribeToCredentialsToSave() {
        credentialsToSaveCancellable = tabCollectionViewModel.selectedTabViewModel?.tab.autofillDataToSavePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] data in
                guard let self, let data else { return }
                self.promptToSaveAutofillData(data)
                self.tabCollectionViewModel.selectedTabViewModel?.tab.resetAutofillData()
            }
    }

    private func subscribeToNavigationActionFlags() {
        navigationButtonsCancellables.removeAll()
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else { return }

        // The navigation buttons stay disabled while the UI is locked, whatever the tab allows.
        Publishers.CombineLatest(selectedTabViewModel.$canGoBack, $allowsUserInteraction)
            .map { $0 && $1 }
            .removeDuplicates()
            .assign(to: \.isEnabled, onWeaklyHeld: goBackButton)
            .store(in: &navigationButtonsCancellables)

        Publishers.CombineLatest(selectedTabViewModel.$canGoForward, $allowsUserInteraction)
            .map { $0 && $1 }
            .removeDuplicates()
            .assign(to: \.isEnabled, onWeaklyHeld: goForwardButton)
            .store(in: &navigationButtonsCancellables)

        Publishers.CombineLatest3(selectedTabViewModel.$canReload, selectedTabViewModel.$isLoading, $allowsUserInteraction)
            .map { canReload, isLoading, allowsUserInteraction in
                (canReload || isLoading) && allowsUserInteraction
            }
            .removeDuplicates()
            .assign(to: \.isEnabled, onWeaklyHeld: refreshOrStopButton)
            .store(in: &navigationButtonsCancellables)

        selectedTabViewModel.$isLoading
            .removeDuplicates()
            .sink { [weak refreshOrStopButton] isLoading in
                refreshOrStopButton?.image = isLoading ? NSImage(resource: .stop) : NSImage(resource: .refresh)
                refreshOrStopButton?.setAccessibilityTitle(isLoading ? UserText.mainMenuViewStop : UserText.reloadPage)
                refreshOrStopButton?.toolTip = isLoading ? ShortcutTooltip.stopLoading.value : ShortcutTooltip.reload.value
            }
            .store(in: &navigationButtonsCancellables)

        selectedTabViewModel.$canShare
            .removeDuplicates()
            .assign(to: \.isEnabled, onWeaklyHeld: shareButton)
            .store(in: &navigationButtonsCancellables)
    }

    private func setupAccessibility() {
        view.setAccessibilityIdentifier("NavigationBar")
        view.setAccessibilityRole(.toolbar) // AXToolbar
        view.setAccessibilityEnabled(true) // make the view AX-visible
        view.setAccessibilityElement(true) // is AX control by itself
    }

    // MARK: - Actions

    override func mouseDown(with event: NSEvent) {
        if let menu = view.menu, event.isContextClick {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return
        }

        super.mouseDown(with: event)
    }

    @objc func goBackAction(_ sender: NSButton) {
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.navigation.error("Selected tab view model is nil")
            return
        }
        if !openBackForwardHistoryItemInNewTabIfNeeded(with: selectedTabViewModel.tab.webView.backForwardList.backItem?.safeURL) {
            selectedTabViewModel.tab.goBack()
        }
    }

    @objc func goForwardAction(_ sender: NSButton) {
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.navigation.error("Selected tab view model is nil")
            return
        }
        if !openBackForwardHistoryItemInNewTabIfNeeded(with: selectedTabViewModel.tab.webView.backForwardList.forwardItem?.safeURL) {
            selectedTabViewModel.tab.goForward()
        }
    }

    /// When ⌘+ or middle- clicked open the back/forward item in a new tab
    /// - returns:`true` if opened in a new tab
    private func openBackForwardHistoryItemInNewTabIfNeeded(with url: URL?) -> Bool {
        guard let url,
              // don‘t open a new tab when the window is cmd-clicked in background
              !NSApp.isCommandPressed || (view.window?.isKeyWindow == true && NSApp.isActive) else { return false }

        // Create behavior using current event
        let behavior = LinkOpenBehavior(
            event: NSApp.currentEvent,
            switchToNewTabWhenOpenedPreference: tabsPreferences.switchToNewTabWhenOpened,
            canOpenLinkInCurrentTab: true
        )

        lazy var tab = Tab(content: .url(url, source: .historyEntry), parentTab: tabCollectionViewModel.selectedTabViewModel?.tab, shouldLoadInBackground: true, burnerMode: tabCollectionViewModel.burnerMode)
        switch behavior {
        case .currentTab:
            return false

        case .newTab(let selected):
            tabCollectionViewModel.insert(tab, selected: selected)
        case .newWindow(let selected):
            WindowsManager.openNewWindow(with: tab, showWindow: selected)
        }
        return true
    }

    @objc func refreshOrStopAction(_ sender: NSButton) {
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.navigation.error("Selected tab view model is nil")
            return
        }

        if selectedTabViewModel.isLoading {
            selectedTabViewModel.tab.stopLoading()
        } else {
            selectedTabViewModel.reload()
        }
    }

    @objc func homeButtonAction(_ sender: NSButton) {
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.navigation.error("Selected tab view model is nil")
            return
        }

        PixelKit.fire(NavigationBarPixel.homeButtonClicked, frequency: .daily)

        let behavior = LinkOpenBehavior(
            event: NSApp.currentEvent,
            switchToNewTabWhenOpenedPreference: tabsPreferences.switchToNewTabWhenOpened,
            canOpenLinkInCurrentTab: true
        )

        let startupPreferences = NSApp.delegateTyped.startupPreferences
        let tabContent: TabContent
        if startupPreferences.launchToCustomHomePage,
           let customURL = URL(string: startupPreferences.formattedCustomHomePageURL) {
            tabContent = .contentFromURL(customURL, source: .ui)
        } else {
            tabContent = .newtab
        }

        lazy var tab = Tab(content: tabContent, parentTab: nil, shouldLoadInBackground: true, burnerMode: tabCollectionViewModel.burnerMode)
        switch behavior {
        case .currentTab:
            selectedTabViewModel.tab.openHomePage()
        case .newTab(let selected):
            tabCollectionViewModel.insert(tab, selected: selected)
        case .newWindow(let selected):
            WindowsManager.openNewWindow(with: tab, showWindow: selected)
        }
    }

    @objc func overflowButtonAction(_ sender: NSButton) {
        guard let menu = overflowButton.menu else {
            return
        }
        let location = NSPoint(x: -menu.size.width + sender.bounds.width, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: location, in: sender)
    }

    @objc func optionsButtonAction(_ sender: NSButton) {
        let internalUserDecider = NSApp.delegateTyped.internalUserDecider
        let freemiumDBPFeature = Application.appDelegate.freemiumDBPFeature
        let dockCustomization = Application.appDelegate.dockCustomization
        let menu = MoreOptionsMenu(tabCollectionViewModel: tabCollectionViewModel,
                                   bookmarkManager: bookmarkManager,
                                   historyCoordinator: historyCoordinator,
                                   recentlyClosedCoordinator: recentlyClosedCoordinator,
                                   fireproofDomains: fireproofDomains,
                                   passwordManagerCoordinator: Application.appDelegate.passwordManagerCoordinator,
                                   vpnFeatureGatekeeper: DefaultVPNFeatureGatekeeper(vpnUninstaller: VPNUninstaller(pinningManager: pinningManager), subscriptionManager: subscriptionManager),
                                   internalUserDecider: internalUserDecider,
                                   subscriptionManager: subscriptionManager,
                                   freemiumDBPFeature: freemiumDBPFeature,
                                   dockCustomizer: dockCustomization,
                                   defaultBrowserPreferences: defaultBrowserPreferences,
                                   addToDockMenuAction: AddToDockMenuAction(dockCustomization: dockCustomization,
                                                                            featureFlagger: featureFlagger,
                                                                            videoPresenter: Application.appDelegate.addToDockVideoPresenter))

        menu.actionDelegate = self
        let location = NSPoint(x: -menu.size.width + sender.bounds.width, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: location, in: sender)
    }

    @objc func bookmarksButtonAction(_ sender: NSButton) {
        popovers.bookmarksButtonPressed(bookmarkListButton, popoverDelegate: self, tab: tabCollectionViewModel.selectedTabViewModel?.tab)
        PixelKit.fire(NavigationBarPixel.bookmarksButtonClicked, frequency: .daily)
    }

    @objc func passwordManagementButtonAction(_ sender: NSButton) {
        popovers.passwordManagementButtonPressed(passwordManagementButton, withDelegate: self)
        PixelKit.fire(NavigationBarPixel.passwordsButtonClicked, frequency: .daily)
    }

    @objc func networkProtectionButtonAction(_ sender: NSButton) {
        toggleNetworkProtectionPopover()
    }

    private func toggleNetworkProtectionPopover() {
        guard Application.appDelegate.subscriptionManager.isUserAuthenticated else {
            PixelKit.fire(SubscriptionPixel.subscriptionToolbarButtonClicked)
            popovers.toggleVPNUpsellPopover(from: networkProtectionButton)
            vpnUpsellDotBadgePromoDelegate.buttonClicked()
            return
        }

        PixelKit.fire(SubscriptionPixel.subscriptionToolbarVPNButtonClicked)
        popovers.toggleNetworkProtectionPopover(from: networkProtectionButton, withDelegate: networkProtectionButtonModel)
    }

    @objc func downloadsButtonAction(_ sender: NSButton) {
        toggleDownloadsPopover(keepButtonVisible: false)
        PixelKit.fire(NavigationBarPixel.downloadsButtonClicked, frequency: .daily)
    }

    @objc func shareButtonAction(_ sender: NSButton) {
        let sharingMenu = SharingMenu(title: UserText.shareMenuItem, location: .navigationBar, delegate: self)
        let location = NSPoint(x: -sharingMenu.size.width + sender.bounds.width, y: sender.bounds.height + 4)
        sharingMenu.popUp(positioning: nil, at: location, in: sender)
        PixelKit.fire(NavigationBarPixel.shareButtonClicked, frequency: .daily)
    }

    @objc private func showVPNUninstalledFeedback() {
        // Only show the popover if we aren't already presenting one:
        guard view.window?.isKeyWindow == true, (self.presentedViewControllers ?? []).isEmpty else { return }

        DispatchQueue.main.async {
            let viewController = PopoverMessageViewController(message: UserText.vpnWasUninstalled)
            viewController.show(onParent: self, relativeTo: self.optionsButton)
        }
    }

    @objc private func showPrivateEmailCopiedToClipboard(_ sender: Notification) {
        guard view.window?.isKeyWindow == true else { return }

        DispatchQueue.main.async {
            let viewController = PopoverMessageViewController(message: UserText.privateEmailCopiedToClipboard)
            viewController.show(onParent: self, relativeTo: self.optionsButton)
        }
    }

    @objc private func showFireproofingFeedback(_ sender: Notification) {
        guard view.window?.isKeyWindow == true,
              let domain = sender.userInfo?[FireproofDomains.Constants.newFireproofDomainKey] as? String,
              AppVersion.runType == .normal else { return }

        DispatchQueue.main.async {
            let viewController = PopoverMessageViewController(message: UserText.domainIsFireproof(domain: domain))
            viewController.show(onParent: self, relativeTo: self.optionsButton)
        }
    }

    @objc private func showLoginAutosavedFeedback(_ sender: Notification) {
        guard view.window?.isKeyWindow == true,
              let account = sender.object as? SecureVaultModels.WebsiteAccount,
              let domain = account.domain else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let popoverMessage = PopoverMessageViewController(message: UserText.passwordManagerAutosavePopoverText(domain: domain), image: NSImage(resource: .passwordManagement), buttonText: UserText.passwordManagerAutosaveButtonText) { [weak self] in
                self?.showPasswordManagerPopover(selectedWebsiteAccount: account)
            } onDismiss: { [weak self] in
                guard let self else { return }

                isAutoFillAutosaveMessageVisible = false
                passwordManagementButton.isHidden = !popovers.isPasswordManagementPopoverShown
                && (!pinningManager.isPinned(.autofill) || isInPopUpWindow)
            }
            self.isAutoFillAutosaveMessageVisible = true
            self.passwordManagementButton.isHidden = false
            popoverMessage.show(onParent: self, relativeTo: self.passwordManagementButton)
        }
    }

    @objc private func showPasswordsAutoPinnedFeedback(_ sender: Notification) {
        DispatchQueue.main.async {
            let popoverMessage = PopoverMessageViewController(message: UserText.passwordManagerAutoPinnedPopoverText)
            popoverMessage.show(onParent: self, relativeTo: self.passwordManagementButton)
        }
    }

    @objc private func showAutoconsentFeedback(_ sender: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.view.window?.isKeyWindow == true,
                  let topUrl = sender.userInfo?["topUrl"] as? URL,
                  let isCosmetic = sender.userInfo?["isCosmetic"] as? Bool else { return }

            guard self.tabCollectionViewModel.selectedTabViewModel?.tab.url == topUrl,
                  self.addressBarViewController?.addressBarButtonsViewController?.shouldSuppressForAdBlocking(url: topUrl) != true else { return }

            let animationType: NavigationBarBadgeAnimationView.AnimationType = isCosmetic ? .cookiePopupHidden : .cookiePopupManaged
            self.addressBarViewController?.addressBarButtonsViewController?.showBadgeNotification(animationType)
        }
    }

    @objc private func attemptToShowBrokenSitePrompt(_ sender: Notification) {
        guard brokenSitePromptLimiter.shouldShowToast(),
              let url = tabCollectionViewModel.selectedTabViewModel?.tab.url, !url.isDuckDuckGo,
              isOnboardingReadyForPrompts else { return }

        showBrokenSitePrompt()
    }

    private func showBrokenSitePrompt() {
        guard view.window?.isKeyWindow == true,
              let privacyButton = addressBarViewController?.addressBarButtonsViewController?.privacyDashboardButton else { return }
        brokenSitePromptLimiter.didShowToast()
        PixelKit.fire(GeneralPixel.siteNotWorkingShown)
        let popoverMessage = PopoverMessageViewController(message: UserText.BrokenSitePrompt.title,
                                                          autoDismissDuration: nil,
                                                          shouldShowCloseButton: true,
                                                          buttonText: UserText.BrokenSitePrompt.buttonTitle,
                                                          buttonAction: {
            self.brokenSitePromptLimiter.didOpenReport()
            self.addressBarViewController?.addressBarButtonsViewController?.openPrivacyDashboardPopover(entryPoint: .prompt)
            PixelKit.fire(GeneralPixel.siteNotWorkingWebsiteIsBroken)
        },
                                                          onDismiss: {
            self.brokenSitePromptLimiter.didDismissToast()
            // Fires from viewDidDisappear on every close path, including the CTA, so it is the promo's single hide signal.
            self.brokenSitePromptPresentationCoordinator.promptDidHide()
        }
        )
        popoverMessage.show(onParent: self, relativeTo: privacyButton, behavior: .semitransient)
        brokenSitePromptPresentationCoordinator.promptDidShow()
    }

    func toggleDownloadsPopover(keepButtonVisible: Bool) {
        downloadsButton.isHidden = false
        if keepButtonVisible {
            setDownloadButtonHidingTimer()
        }

        popovers.toggleDownloadsPopover(from: downloadsButton, popoverDelegate: self, downloadsDelegate: self)
    }

    func showPasswordManagerPopover(selectedCategory: SecureVaultSorting.Category?, source: PasswordManagementSource) {
        popovers.showPasswordManagementPopover(selectedCategory: selectedCategory, from: passwordManagementButton, withDelegate: self, source: source)
    }

    func showPasswordManagerPopover(selectedWebsiteAccount: SecureVaultModels.WebsiteAccount) {
        popovers.showPasswordManagerPopover(selectedWebsiteAccount: selectedWebsiteAccount, from: passwordManagementButton, withDelegate: self)
    }

    @objc func showSessionRestorePromptPopover(_ sender: Notification) {
        guard let restoreAction = sender.object as? (Bool) -> Void else { return }
        popovers.showSessionRestorePromptPopover(from: optionsButton, withDelegate: self, ctaCallback: restoreAction)
    }

    // MARK: - Overflow menu

    var pinnedViews: [PinnableView] {
        PinnableView.allCases
            .filter { pinningManager.isPinned($0) && !navBarButtonViews(for: $0).isEmpty }
            .sorted { overflowOrder(of: $0) < overflowOrder(of: $1) }
    }

    /// Position of each pinned view in the overflow logic: the last visible one moves to the overflow menu first,
    /// and the first one in the overflow menu is restored first.
    private func overflowOrder(of view: PinnableView) -> Int {
        switch view {
        case .feedback: 0
        case .share: 1
        case .downloads: 2
        case .autofill: 3
        case .bookmarks: 4
        case .networkProtection: 5
        case .homeButton: 6
        }
    }

    private var visiblePinnedItems: [PinnableView] {
        pinnedViews.filter { isVisibleInNavBar($0) }
    }

    private var overflowItems: [PinnableView] {
        pinnedViews.filter { !isVisibleInNavBar($0) }
    }

    private var isAIChatButtonInOverflowMenu: Bool = false

    private var visiblePinnedViewsRequiredWidth: CGFloat {
        let visiblePinnedViewsWidth = visiblePinnedItems.map(navBarWidth).reduce(0, +)
        return visiblePinnedViewsWidth + visibleOverflowButtonWidth
    }

    private var visibleOverflowButtonWidth: CGFloat {
        overflowButton.isHidden ? 0 : overflowButton.bounds.width + menuButtons.spacing
    }

    /// Restoring the last item in the overflow menu also hides the overflow button, freeing its width.
    private func requiredWidth(restoring pinnedView: PinnableView) -> CGFloat {
        let isLastOverflowItem = overflowItems == [pinnedView] && !isAIChatButtonInOverflowMenu
        let freedOverflowButtonWidth = isLastOverflowItem ? visibleOverflowButtonWidth : 0
        return visiblePinnedViewsRequiredWidth + navBarWidth(for: pinnedView) - freedOverflowButtonWidth
    }

    private var daxLogoWidth: CGFloat = 0

    /// Width the address bar stack keeps before pinned views move to the overflow menu.
    private var addressBarStackOverflowWidth: CGFloat {
        let logoWidth = daxLogo.isHidden ? 0 : daxLogoWidth
        return logoWidth + max(LayoutConstants.addressBarOverflowWidth, addressBarViewController?.minimumWidth ?? 0)
    }

    /// Width of everything in the button stacks that can't move to the overflow menu (back, forward, reload, options,
    /// web extension buttons, unpinned buttons that are temporarily shown), including the gaps between them.
    /// Gaps next to pinned views and the overflow button are counted in `visiblePinnedViewsRequiredWidth`.
    private var nonOverflowableViewsWidth: CGFloat {
        let overflowableViews = visiblePinnedItems.flatMap(navBarButtonViews) + [overflowButton]
        return [navigationButtons, menuButtons].map { stack in
            let views = stack.arrangedSubviews.filter { !$0.isHidden && !overflowableViews.contains($0) }
            return views.map(\.bounds.width).reduce(0, +) + stack.spacing * CGFloat(max(views.count - 1, 0))
        }.reduce(0, +)
    }

    private var overflowThreshold: CGFloat {
        let horizontalInsets = navigationButtonsLeading + LayoutConstants.menuButtonsTrailing
        let addressBarSideSpacing = 2 * LayoutConstants.addressBarSideSpacing
        return view.bounds.width - horizontalInsets - addressBarSideSpacing - nonOverflowableViewsWidth - addressBarStackOverflowWidth
    }

    private func setupOverflowMenu() {
        guard !isInPopUpWindow else {
            overflowButton.isHidden = true
            return
        }

        overflowButton.menu = NSMenu()
        overflowButton.isHidden = true
        overflowButton.sendAction(on: .leftMouseDown)
    }

    private func subscribeToNavigationBarWidthChanges() {
        guard let addressBarButtonsViewController = addressBarViewController?.addressBarButtonsViewController else { return }

        addressBarButtonsViewController.$buttonsWidth.removeDuplicates()
            .merge(with: addressBarButtonsViewController.$trailingButtonsWidth.removeDuplicates())
            .sink { [weak self] _ in
                self?.updateNavigationBarForCurrentWidth()
            }
            .store(in: &cancellables)
    }

    private func updateNavigationBarForCurrentWidth() {
        guard !pinnedViews.isEmpty else {
            return
        }

        // Don't make changes while the address bar text field is active, unless we are on the home page.
        // This allows the address bar to maintain its width when activating it at narrow widths.
        guard !isInPopUpWindow,
              let addressBarViewController,
              !addressBarViewController.isSelected || addressBarViewController.isHomePage else {
            return
        }

        if visiblePinnedViewsRequiredWidth >= overflowThreshold {
            moveButtonsToOverflowMenuIfNeeded()
        } else if isAIChatButtonInOverflowMenu {
            // Restore AI chat button first, if needed
            let newMaximumWidth = visiblePinnedViewsRequiredWidth + 39
            if newMaximumWidth < overflowThreshold {
                toggleAIChatButtonVisibility(isHidden: false)
            }
        } else if !overflowItems.isEmpty {
            removeButtonsFromOverflowMenuIfPossible()
        }
    }

    private func moveButtonsToOverflowMenuIfNeeded() {
        while visiblePinnedViewsRequiredWidth >= overflowThreshold {
            guard visiblePinnedItems.count > 1 else {
                // Leave at least one visible pinned item, but hide AI chat button if needed
                toggleAIChatButtonVisibility(isHidden: true)
                break
            }
            guard let itemToOverflow = nextItemToOverflow else {
                break
            }
            updateNavBarViews(with: itemToOverflow, isHidden: true)
        }
    }

    private func removeButtonsFromOverflowMenuIfPossible() {
        while let itemToRestore = overflowItems.first {
            if requiredWidth(restoring: itemToRestore) < overflowThreshold {
                updateNavBarViews(with: itemToRestore, isHidden: false)
            } else {
                break
            }
        }
    }

    /// The last visible pinned view that can move to the overflow menu.
    /// A view anchoring a popover stays in the bar, otherwise the popover would lose its anchor.
    private var nextItemToOverflow: PinnableView? {
        visiblePinnedItems.last { !isAnchoringPopover($0) }
    }

    private func isAnchoringPopover(_ pinnedView: PinnableView) -> Bool {
        switch pinnedView {
        case .downloads:
            return popovers.isDownloadsPopoverShown
        case .autofill:
            return popovers.isPasswordManagementPopoverShown
            || popovers.isAutofillOnboardingPopoverShown
            || popovers.hasAnySavePopoversVisible()
            || isAutoFillAutosaveMessageVisible
        case .bookmarks:
            return popovers.bookmarkListPopoverShown
        case .networkProtection:
            return popovers.isNetworkProtectionPopoverShown
        case .share, .homeButton, .feedback:
            return false
        }
    }

    /// Checks whether a pinned view is visible in the navigation bar
    func isVisibleInNavBar(_ viewType: PinnableView) -> Bool {
        navBarButtonViews(for: viewType).contains { !$0.isHidden }
    }

    /// Returns the width of any navigation bar views related to the provided pinned view
    func navBarWidth(for viewType: PinnableView) -> CGFloat {
        navBarButtonViews(for: viewType).map { $0.bounds.width + stackSpacing(for: $0) }.reduce(0, +)
    }

    private func stackSpacing(for view: NSView) -> CGFloat {
        navigationButtons.arrangedSubviews.contains(view) ? navigationButtons.spacing : menuButtons.spacing
    }

    /// Moves the provided pinned view between the nav bar and overflow menu.
    /// When `isHidden` is `true`, the view is moved from the nav bar to the overflow menu, and vice versa.
    private func updateNavBarViews(with pinnedView: PinnableView, isHidden: Bool) {
        for view in navBarButtonViews(for: pinnedView) {
            view.isHidden = isHidden
        }
        updateOverflowMenu()
    }

    private func toggleAIChatButtonVisibility(isHidden: Bool) {
        guard let addressBarButtonsViewController = addressBarViewController?.addressBarButtonsViewController, isAIChatButtonInOverflowMenu != isHidden else {
            return
        }
        addressBarButtonsViewController.updateAIChatButtonVisibility(isHidden: isHidden)
        isAIChatButtonInOverflowMenu = isHidden
        updateOverflowMenu()
    }

    /// Updates the overflow menu with the expected menu items, and shows/hides the overflow button as needed.
    private func updateOverflowMenu() {
        overflowButton.menu?.removeAllItems()
        if overflowItems.isEmpty || isInPopUpWindow {
            overflowButton.isHidden = true
        } else {
            for item in overflowItems {
                let menuItem = overflowMenuItem(for: item, theme: theme)
                overflowButton.menu?.addItem(menuItem)
            }
            if isAIChatButtonInOverflowMenu {
                let aiChatItem = NSMenuItem(title: ShortcutTooltip.newAIChatTab.value, action: #selector(overflowMenuRequestedAIChat), keyEquivalent: "")
                    .targetting(self)
                    .withImage(NSImage(resource: .aiChat), visibleOnMacOS27: true)
                overflowButton.menu?.addItem(aiChatItem)
            }
            overflowButton.isHidden = false
        }
    }

    /// Provides the views to display in the navigation bar for a given pinned view.
    private func navBarButtonViews(for view: PinnableView) -> [NSView] {
        switch view {
        case .autofill:
            return [passwordManagementButton]
        case .bookmarks:
            return [bookmarkListButton]
        case .downloads:
            return [downloadsButton]
        case .feedback:
            return [feedbackButton, feedbackButtonSpacer].compactMap { $0 }
        case .share:
            return [shareButton]
        case .homeButton where Self.homeButtonPosition == .left:
            return [homeButton, homeButtonSeparator]
        case .homeButton:
            return [homeButton]
        case .networkProtection:
            return [networkProtectionButton]
        }
    }

    /// Provides the menu items to display in the overflow menu for a given pinned view.
    private func overflowMenuItem(for view: PinnableView,
                                  theme: ThemeStyleProviding) -> NSMenuItem {
        switch view {
        case .autofill:
            return NSMenuItem(title: UserText.autofill, action: #selector(overflowMenuRequestedLoginsPopover), keyEquivalent: "")
                .targetting(self)
                .withImage(theme.iconsProvider.navigationToolbarIconsProvider.passwordManagerButtonImage, visibleOnMacOS27: true)
        case .bookmarks:
            return NSMenuItem(title: UserText.bookmarks, action: #selector(overflowMenuRequestedBookmarkPopover), keyEquivalent: "")
                .targetting(self)
                .withImage(theme.iconsProvider.navigationToolbarIconsProvider.bookmarksButtonImage, visibleOnMacOS27: true)
        case .downloads:
            return NSMenuItem(title: UserText.downloads, action: #selector(overflowMenuRequestedDownloadsPopover), keyEquivalent: "")
                .targetting(self)
                .withImage(theme.iconsProvider.navigationToolbarIconsProvider.downloadsButtonImage, visibleOnMacOS27: true)
        case .feedback:
            return NSMenuItem(title: UserText.feedbackShortcutTooltip, action: #selector(quickFeedbackButtonClicked), keyEquivalent: "")
                .targetting(self)
                .withImage(DesignSystemImages.Glyphs.Size16.feedback, visibleOnMacOS27: true)
        case .share:
            return NSMenuItem(title: UserText.shareMenuItem, action: #selector(overflowMenuRequestedSharePopover), keyEquivalent: "")
                .targetting(self)
                .withImage(theme.iconsProvider.navigationToolbarIconsProvider.shareButtonImage, visibleOnMacOS27: true)
        case .homeButton:
            return NSMenuItem(title: UserText.homeButtonTooltip, action: #selector(overflowMenuRequestedHomeButton), keyEquivalent: "")
                .targetting(self)
                .withImage(theme.iconsProvider.navigationToolbarIconsProvider.homeButtonImage, visibleOnMacOS27: true)
        case .networkProtection:
            return NSMenuItem(title: UserText.networkProtection, action: #selector(overflowMenuRequestedNetworkProtectionPopover), keyEquivalent: "")
                .targetting(self)
                .withImage(networkProtectionButton.image, visibleOnMacOS27: true)
        }
    }

    /// Moves the next pinned view into the overflow menu, to make space to show the provided pinned view.
    /// This is used to ensure there is space to show a pinned view in the nav bar when it is selected from the overflow menu.
    private func makeSpaceInNavBarIfNeeded(for view: PinnableView) {
        guard requiredWidth(restoring: view) > overflowThreshold else {
            return
        }

        guard let itemToOverflow = nextItemToOverflow else {
            return
        }
        updateNavBarViews(with: itemToOverflow, isHidden: true)
    }

    @objc
    func overflowMenuRequestedLoginsPopover(_ menu: NSMenu) {
        makeSpaceInNavBarIfNeeded(for: .autofill)
        updateNavBarViews(with: .autofill, isHidden: false)
        popovers.showPasswordManagementPopover(selectedCategory: nil, from: passwordManagementButton, withDelegate: self, source: .overflow)
    }

    @objc
    func overflowMenuRequestedBookmarkPopover(_ menu: NSMenu) {
        makeSpaceInNavBarIfNeeded(for: .bookmarks)
        updateNavBarViews(with: .bookmarks, isHidden: false)
        popovers.showBookmarkListPopover(from: bookmarkListButton, withDelegate: self, forTab: tabCollectionViewModel.selectedTabViewModel?.tab)
    }

    @objc
    func overflowMenuRequestedNetworkProtectionPopover(_ menu: NSMenu) {
        makeSpaceInNavBarIfNeeded(for: .networkProtection)
        updateNavBarViews(with: .networkProtection, isHidden: false)
        toggleNetworkProtectionPopover()
    }

    @objc
    func overflowMenuRequestedHomeButton(_ menu: NSMenu) {
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel else {
            Logger.navigation.error("Selected tab view model is nil")
            return
        }
        selectedTabViewModel.tab.openHomePage()
    }

    @objc
    func overflowMenuRequestedDownloadsPopover(_ menu: NSMenu) {
        makeSpaceInNavBarIfNeeded(for: .downloads)
        updateNavBarViews(with: .downloads, isHidden: false)
        toggleDownloadsPopover(keepButtonVisible: true)
    }

    @objc
    func overflowMenuRequestedSharePopover(_ menu: NSMenu) {
        makeSpaceInNavBarIfNeeded(for: .share)
        updateNavBarViews(with: .share, isHidden: false)
        shareButtonAction(shareButton)
    }

    @objc
    func overflowMenuRequestedAIChat(_ menu: NSMenu) {
        addressBarViewController?.addressBarButtonsViewController?.aiChatButtonAction(menu)
    }
}

// MARK: - ThemeUpdateListening
extension NavigationBarViewController: ThemeUpdateListening {

    /// Beside the tab sidebar the bar drops the corners it rounds under the tab bar; the sidebar carries its own toggle.
    func setTabSidebarLayout(_ isOn: Bool) {
        guard isOn != isInTabSidebarLayout else { return }
        isInTabSidebarLayout = isOn
        setupBackgroundViewsAndColors()
        if !isOn {
            setTabSidebarToggleSlot(trailing: nil, animated: false)
        }
    }

    /// Makes room in the leading corner for the tab sidebar's toggle, which ends at `trailing`, with a line before Back.
    /// A Home button on the left joins the toggle instead, and its own line comes before Back.
    /// `nil` gives the corner back. Animates within the caller's animation group.
    func setTabSidebarToggleSlot(trailing: CGFloat?, animated: Bool) {
        tabSidebarToggleTrailing = trailing
        let gap = LayoutConstants.tabSidebarToggleSeparatorGap
        if let trailing {
            tabSidebarToggleSeparatorLeadingConstraint.constant = trailing + gap
        }
        let joinsHome = !homeButtonSeparator.isHidden
        let leading = trailing.map {
            joinsHome ? $0 + navigationButtons.spacing : $0 + gap * 2 + LayoutConstants.tabSidebarToggleSeparatorSize.width
        } ?? LayoutConstants.navigationButtonsLeading
        (animated ? navigationButtonsLeadingConstraint.animator() : navigationButtonsLeadingConstraint).constant = leading
        (animated ? tabSidebarToggleSeparator.animator() : tabSidebarToggleSeparator).alphaValue = trailing == nil || joinsHome ? 0 : 1
        guard leading != navigationButtonsLeading else { return }
        navigationButtonsLeading = leading
        updateNavigationBarForCurrentWidth()
    }

    func applyThemeStyle(theme: ThemeStyleProviding) {
        setupNavigationButtons()
        setupBackgroundViewsAndColors()
        setupAsBurnerWindowIfNeeded(theme: theme)
        refreshNotificationsColor(theme: theme)
    }

    private func refreshNotificationsColor(theme: ThemeStyleProviding) {
        let notificationColor = theme.colorsProvider.accentPrimaryColor

        optionsButton.notificationColor = notificationColor
        networkProtectionButton.notificationColor = notificationColor
    }
}

// MARK: - NSMenuDelegate
extension NavigationBarViewController: NSMenuDelegate {

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let bookmarksMenu = BookmarksBarMenuFactory.makeMenuItem(NSApp.delegateTyped.appearancePreferences, visibleOnMacOS27: true)
        bookmarksMenu.isEnabled = allowsUserInteraction
        menu.addItem(bookmarksMenu)

        let appearancePreferences = NSApp.delegateTyped.appearancePreferences
        if !isInPopUpWindow && appearancePreferences.isTabSidebarAvailable {
            let tabsItem = NSMenuItem(title: UserText.showTabsVertically, action: #selector(toggleShowTabsVertically), keyEquivalent: "")
            tabsItem.target = self
            tabsItem.state = appearancePreferences.showTabsInSidebar ? .on : .off
            menu.addItem(tabsItem)
        }

        menu.addItem(NSMenuItem.separator())

        HomeButtonMenuFactory.addToMenu(menu, prefs: NSApp.delegateTyped.appearancePreferences, pinningManager: pinningManager)
        let shareTitle = pinningManager.shortcutTitle(for: .share)
        menu.addItem(withTitle: shareTitle, action: #selector(toggleSharePanelPinning), keyEquivalent: "")
            .withImage(DesignSystemImages.Glyphs.Size12.shareApple, visibleOnMacOS27: true)

        let downloadsTitle = pinningManager.shortcutTitle(for: .downloads)
        menu.addItem(withTitle: downloadsTitle, action: #selector(toggleDownloadsPanelPinning), keyEquivalent: "J")
            .withImage(DesignSystemImages.Glyphs.Size12.download, visibleOnMacOS27: true)

        let autofillTitle = pinningManager.shortcutTitle(for: .autofill)
        menu.addItem(withTitle: autofillTitle, action: #selector(toggleAutofillPanelPinning), keyEquivalent: "A")
            .withImage(DesignSystemImages.Glyphs.Size12.keyLogin, visibleOnMacOS27: true)

        let bookmarksTitle = pinningManager.shortcutTitle(for: .bookmarks)
        menu.addItem(withTitle: bookmarksTitle, action: #selector(toggleBookmarksPanelPinning), keyEquivalent: "K")
            .withImage(DesignSystemImages.Glyphs.Size12.bookmarks, visibleOnMacOS27: true)

        if !isInPopUpWindow && DefaultVPNFeatureGatekeeper(vpnUninstaller: VPNUninstaller(pinningManager: pinningManager), subscriptionManager: subscriptionManager).isVPNVisible() {
            let networkProtectionTitle = pinningManager.shortcutTitle(for: .networkProtection)
            menu.addItem(withTitle: networkProtectionTitle, action: #selector(toggleNetworkProtectionPanelPinning), keyEquivalent: "")
                .withImage(DesignSystemImages.Glyphs.Size12.vpnUnlock, visibleOnMacOS27: true)
        }

        if !isInPopUpWindow && NSApp.delegateTyped.internalUserDecider.isInternalUser {
            let feedbackTitle = pinningManager.shortcutTitle(for: .feedback)
            menu.addItem(withTitle: feedbackTitle, action: #selector(toggleFeedbackPanelPinning), keyEquivalent: "")
                .withImage(DesignSystemImages.Glyphs.Size12.feedback, visibleOnMacOS27: true)
        }
    }

    @objc
    private func toggleShowTabsVertically(_ sender: NSMenuItem) {
        let appearancePreferences = NSApp.delegateTyped.appearancePreferences
        appearancePreferences.setShowTabsInSidebar(!appearancePreferences.showTabsInSidebar, source: .toolbarMenu)
    }

    @objc
    private func toggleAutofillPanelPinning(_ sender: NSMenuItem) {
        pinningManager.togglePinning(for: .autofill)
    }

    @objc
    private func toggleBookmarksPanelPinning(_ sender: NSMenuItem) {
        pinningManager.togglePinning(for: .bookmarks)
    }

    @objc
    private func toggleDownloadsPanelPinning(_ sender: NSMenuItem) {
        pinningManager.togglePinning(for: .downloads)
    }

    @objc
    private func toggleSharePanelPinning(_ sender: NSMenuItem) {
        pinningManager.togglePinning(for: .share)
    }

    @objc
    private func toggleNetworkProtectionPanelPinning(_ sender: NSMenuItem) {
        pinningManager.togglePinning(for: .networkProtection)
    }

    // MARK: - VPN

    func showNetworkProtectionStatus() {
        popovers.showNetworkProtectionPopover(positionedBelow: networkProtectionButton,
                                              withDelegate: networkProtectionButtonModel)
    }

    // MARK: - Address Bar Update Button

    /// Shows the prominent update button to the left of the browser menu button at the stages that call for it.
    private func setupAddressBarUpdateButton() {
        guard !isInPopUpWindow, let updateController = Application.appDelegate.updateController else { return }

        // Must receive on main before reading the title: @Published emits before the new progress value is stored.
        updateController.pendingUpdatePromptStagePublisher
            .combineLatest(updateController.updateProgressPublisher)
            .receive(on: DispatchQueue.main)
            .map { stage, _ in stage.showsToolbarButton ? updateController.addressBarUpdateButtonTitle : nil }
            .removeDuplicates()
            .sink { [weak self] title in
                self?.addressBarUpdateButton?.removeFromSuperview()
                self?.addressBarUpdateButton = nil
                if let title {
                    self?.addAddressBarUpdateButton(title: title, for: updateController)
                }
            }
            .store(in: &cancellables)
    }

    private func addAddressBarUpdateButton(title: String, for updateController: any UpdateController) {
        let button = AddressBarUpdateButton(title: title) {
            UpdateClickReporter().reportClick(on: .toolbarButton)
            updateController.runUpdateFromPrompt()
        }.embeddedInHostingView()

        let index = menuButtons.arrangedSubviews.firstIndex(of: optionsButton) ?? menuButtons.arrangedSubviews.count
        menuButtons.insertArrangedSubview(button, at: index)
        menuButtons.setCustomSpacing(8, after: button)

        addressBarUpdateButton = button
    }

    // MARK: - Quick Feedback Button

    private func setupQuickFeedbackButton() {
        guard !isInPopUpWindow else { return }

        let internalUserDecider = NSApp.delegateTyped.internalUserDecider

        if internalUserDecider.isInternalUser {
            pinFeedbackIfNeverToggledBefore()
            updateQuickFeedbackButtonVisibility()
        }

        internalUserCancellable = internalUserDecider.isInternalUserPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isInternal in
                if isInternal {
                    self?.pinFeedbackIfNeverToggledBefore()
                    self?.updateQuickFeedbackButtonVisibility()
                } else {
                    self?.removeQuickFeedbackButton()
                }
            }
    }

    private func pinFeedbackIfNeverToggledBefore() {
        guard !pinningManager.isPinned(.feedback),
              !pinningManager.wasManuallyToggled(.feedback) else { return }
        pinningManager.pin(.feedback)
    }

    private func updateQuickFeedbackButtonVisibility() {
        let isInternal = NSApp.delegateTyped.internalUserDecider.isInternalUser
        if isInternal && pinningManager.isPinned(.feedback) {
            addQuickFeedbackButton()
        } else {
            removeQuickFeedbackButton()
        }
    }

    private func addQuickFeedbackButton() {
        guard feedbackButton == nil else { return }

        let button = MouseOverButton(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .shadowlessSquare
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.toolTip = UserText.feedbackShortcutTooltip
        button.target = self
        button.action = #selector(quickFeedbackButtonClicked)

        button.image = DesignSystemImages.Glyphs.Size16.feedback
        let iconsColor = theme.colorsProvider.iconsColor
        button.contentTintColor = iconsColor
        button.normalTintColor = iconsColor
        button.mouseOverColor = theme.colorsProvider.buttonMouseOverColor
        button.setCornerRadius(theme.toolbarButtonsCornerRadius)

        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 28),
            button.heightAnchor.constraint(equalToConstant: 28),
        ])

        // After the Duck.ai slot, which leads in tab sidebar mode.
        let index = (menuButtons.arrangedSubviews.firstIndex(of: duckAIButtonsStackView) ?? -1) + 1
        menuButtons.insertArrangedSubview(button, at: index)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.widthAnchor.constraint(equalToConstant: 6).isActive = true
        menuButtons.insertArrangedSubview(spacer, at: index + 1)

        feedbackButton = button
        feedbackButtonSpacer = spacer

        let tipController = QuickFeedbackTipController()
        feedbackTipController = tipController

        DispatchQueue.main.async { [weak tipController, weak button] in
            guard let button else { return }
            tipController?.scheduleIfNeeded(anchoredTo: button)
        }
    }

    private func removeQuickFeedbackButton() {
        feedbackTipController?.dismissTip()
        feedbackTipController = nil
        feedbackButton?.removeFromSuperview()
        feedbackButton = nil
        feedbackButtonSpacer?.removeFromSuperview()
        feedbackButtonSpacer = nil
    }

    @objc private func quickFeedbackButtonClicked(_ sender: Any?) {
        feedbackTipController?.recordButtonClick()
        Application.appDelegate.quickFeedbackService.openFeedbackPopup(from: view.window)
    }

    @objc private func toggleFeedbackPanelPinning(_ sender: NSMenuItem) {
        pinningManager.togglePinning(for: .feedback)
    }

    private func setupNetworkProtectionButton() {
        guard !isInPopUpWindow else {
            networkProtectionButton.isHidden = true
            return
        }

        assert(networkProtectionButton.menu == nil)

        let menuItem = NSMenuItem(title: pinningManager.shortcutTitle(for: .networkProtection), action: #selector(toggleNetworkProtectionPanelPinning), target: self)
        let menu = NSMenu(items: [menuItem])
        networkProtectionButton.menu = menu

        networkProtectionButtonModel.$shortcutTitle
            .receive(on: RunLoop.main)
            .sink { title in
                menuItem.title = title
            }
            .store(in: &cancellables)

        networkProtectionButtonModel.$showVPNButton
            .receive(on: RunLoop.main)
            .sink { [weak self] show in
                self?.networkProtectionButton.isHidden = !show
            }
            .store(in: &cancellables)

        networkProtectionButtonModel.$buttonImage
            .receive(on: RunLoop.main)
            .sink { [weak self] image in
                self?.networkProtectionButton.image = image
            }
            .store(in: &cancellables)

        // Show notification dot when VPN upsell should be shown
        networkProtectionButtonModel.$shouldShowNotificationDot
            .receive(on: RunLoop.main)
            .sink { [weak self] shouldShowNotificationDot in
                self?.networkProtectionButton.isNotificationVisible = shouldShowNotificationDot
            }
            .store(in: &cancellables)
    }
}

// MARK: - OptionsButtonMenuDelegate
extension NavigationBarViewController: OptionsButtonMenuDelegate {

    func optionsButtonMenuRequestedDataBrokerProtection(_ menu: NSMenu) {
        Application.appDelegate.windowControllersManager.showDataBrokerProtectionTab()
    }

    func optionsButtonMenuRequestedOpenExternalPasswordManager(_ menu: NSMenu) {
        Application.appDelegate.passwordManagerCoordinator.openPasswordManager()
    }

    func optionsButtonMenuRequestedBookmarkThisPage(_ sender: NSMenuItem) {
        addressBarViewController?
            .addressBarButtonsViewController?
            .openBookmarkPopover(setFavorite: false, accessPoint: .init(sender: sender, default: .moreMenu))
    }

    func optionsButtonMenuRequestedBookmarkAllOpenTabs(_ sender: NSMenuItem) {
        let websitesInfo = tabCollectionViewModel.tabCollection.tabs.compactMap(WebsiteInfo.init)
        BookmarksDialogViewFactory.makeBookmarkAllOpenTabsView(websitesInfo: websitesInfo, bookmarkManager: bookmarkManager).show()
    }

    func optionsButtonMenuRequestedBookmarkPopover(_ menu: NSMenu) {
        popovers.showBookmarkListPopover(from: bookmarkListButton, withDelegate: self, forTab: tabCollectionViewModel.selectedTabViewModel?.tab)
    }

    func optionsButtonMenuRequestedBookmarkManagementInterface(_ menu: NSMenu) {
        Application.appDelegate.windowControllersManager.showBookmarksTab()
    }

    func optionsButtonMenuRequestedBookmarkImportInterface(_ menu: NSMenu) {
        DataImportFlowLauncher(pinningManager: pinningManager).launchDataImport()
    }

    func optionsButtonMenuRequestedBookmarkExportInterface(_ menu: NSMenu) {
        NSApp.sendAction(#selector(AppDelegate.openExportBookmarks(_:)), to: nil, from: nil)
    }

    func optionsButtonMenuRequestedLoginsPopover(_ menu: NSMenu, selectedCategory: SecureVaultSorting.Category) {
        popovers.showPasswordManagementPopover(selectedCategory: selectedCategory, from: passwordManagementButton, withDelegate: self, source: .overflow)
    }

    func optionsButtonMenuRequestedStartSync(_ menu: NSMenu) {
        pixelFiring?.fire(SyncPromoPixelKitEvent.syncPromoConfirmed, options: .parameters(["source": SyncDeviceButtonTouchpoint.moreMenu.rawValue]))
        DeviceSyncCoordinator()?.startSyncSetupFlow(source: .moreMenu)
    }

    func optionsButtonMenuRequestedNetworkProtectionPopover(_ menu: NSMenu) {
        toggleNetworkProtectionPopover()
    }

    func optionsButtonMenuRequestedDownloadsPopover(_ menu: NSMenu) {
        toggleDownloadsPopover(keepButtonVisible: true)
    }

    func optionsButtonMenuRequestedPrint(_ menu: NSMenu) {
        Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.mainViewController.printWebView(self)
    }

    func optionsButtonMenuRequestedPreferences(_ menu: NSMenu) {
        Application.appDelegate.windowControllersManager.showPreferencesTab()
    }

    func optionsButtonMenuRequestedAppearancePreferences(_ menu: NSMenu) {
        Application.appDelegate.windowControllersManager.showPreferencesTab(withSelectedPane: .appearance)
    }

    func optionsButtonMenuRequestedAccessibilityPreferences(_ menu: NSMenu) {
        Application.appDelegate.windowControllersManager.showPreferencesTab(withSelectedPane: .accessibility)
    }

    func optionsButtonMenuRequestedExtensionsPreferences(_ menu: NSMenu) {
        Application.appDelegate.windowControllersManager.showPreferencesTab(withSelectedPane: .extensions)
    }

    func optionsButtonMenuRequestedSubscriptionPurchasePage(_ menu: NSMenu) {
        let url = subscriptionManager.url(for: .purchase)
        showTab(.subscription(url.appendingParameter(name: AttributionParameter.origin, value: SubscriptionFunnelOrigin.appMenu.rawValue)))
        PixelKit.fire(SubscriptionPixel.subscriptionOfferScreenImpression(origin: SubscriptionFunnelOrigin.appMenu.rawValue))
    }

    func optionsButtonMenuRequestedWinBackOfferPurchasePage(_ menu: NSMenu) {
        guard let url = SubscriptionURL.purchaseURLComponentsWithOriginAndFeaturePage(origin: SubscriptionFunnelOrigin.winBackMenu.rawValue, featurePage: SubscriptionURL.FeaturePage.winback),
              let url = url.url else { return }
        showTab(.subscription(url))
    }

    func optionsButtonMenuRequestedSubscriptionPreferences(_ menu: NSMenu) {
        Application.appDelegate.windowControllersManager.showPreferencesTab(withSelectedPane: .subscriptionSettings)
    }

    func optionsButtonMenuRequestedPaidAIChat(_ menu: NSMenu) {
        let aiChatURL = AIChatRemoteSettings().aiChatURL
        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.moreOptionsMenuOpenDuckAI)
        NSApp.delegateTyped.aiChatTabOpener.openAIChatTab(with: .url(aiChatURL), behavior: .newTab(selected: true))
    }

    func optionsButtonMenuRequestedIdentityTheftRestoration(_ menu: NSMenu) {
        let url = subscriptionManager.url(for: .identityTheftRestoration)
        showTab(.identityTheftRestoration(url))
    }
}

// MARK: - NSPopoverDelegate
extension NavigationBarViewController: NSPopoverDelegate {

    /// We check references here because these popovers might be on other windows.
    func popoverDidClose(_ notification: Notification) {
        defer { view.needsLayout = true }

        if let popover = popovers.autofillOnboardingPopover, notification.object as AnyObject? === popover {
            popovers.autofillOnboardingPopoverClosed()
            resolveAutofillPinningPromo(with: .ignored())
            guard view.window?.isVisible == true else { return }
            updatePasswordManagementButton()
            return
        }

        guard view.window?.isVisible == true else { return }
        if let popover = popovers.downloadsPopover, notification.object as AnyObject? === popover {
            popovers.downloadsPopoverClosed()
            updateDownloadsButton(source: .popoverDidClose)
        } else if let popover = popovers.bookmarkListPopover, notification.object as AnyObject? === popover {
            popovers.bookmarkListPopoverClosed()
            updateBookmarksButton()
        } else if let popover = popovers.saveIdentityPopover, notification.object as AnyObject? === popover {
            popovers.saveIdentityPopoverClosed()
            updatePasswordManagementButton()
        } else if let popover = popovers.saveCredentialsPopover, notification.object as AnyObject? === popover {
            popovers.saveCredentialsPopoverClosed()
            updatePasswordManagementButton()
        } else if let popover = popovers.savePaymentMethodPopover, notification.object as AnyObject? === popover {
            popovers.savePaymentMethodPopoverClosed()
            updatePasswordManagementButton()
        }
    }
}

// MARK: - DownloadsViewControllerDelegate
extension NavigationBarViewController: DownloadsViewControllerDelegate {

    func clearDownloadsActionTriggered() {
        invalidateDownloadButtonHidingTimer()
        hideDownloadButtonIfPossible()
    }
}

// MARK: - MouseOverButtonDelegate
extension NavigationBarViewController: MouseOverButtonDelegate {

    func mouseOverButton(_ sender: MouseOverButton, draggingEntered info: any NSDraggingInfo, isMouseOver: UnsafeMutablePointer<Bool>) -> NSDragOperation {
        guard sender === bookmarkListButton else { return .none }
        let operation = bookmarkDragDropManager.validateDrop(info, to: PseudoFolder.bookmarks)
        isMouseOver.pointee = (operation != .none)
        return operation
    }

    func mouseOverButton(_ sender: MouseOverButton, draggingUpdatedWith info: any NSDraggingInfo, isMouseOver: UnsafeMutablePointer<Bool>) -> NSDragOperation {
        guard sender === bookmarkListButton else { return .none }
        cursorDraggedOverBookmarkListButton(with: info)

        let operation = bookmarkDragDropManager.validateDrop(info, to: PseudoFolder.bookmarks)
        isMouseOver.pointee = (operation != .none)
        return operation
    }

    private func cursorDraggedOverBookmarkListButton(with info: any NSDraggingInfo) {
        guard !popovers.bookmarkListPopoverShown else { return }
        let cursorPosition = info.draggingLocation

        // show folder bookmarks menu after 0.3
        if let dragDestination,
           dragDestination.mouseLocation.distance(to: cursorPosition) < Constants.maxDragDistanceToExpandHoveredFolder {

            if Date().timeIntervalSince(dragDestination.hoverStarted) >= Constants.dragOverFolderExpandDelay {
                popovers.showBookmarkListPopover(from: bookmarkListButton, withDelegate: self, forTab: tabCollectionViewModel.selectedTabViewModel?.tab)
            }
        } else {
            self.dragDestination = (mouseLocation: cursorPosition, hoverStarted: Date())
        }
    }
}

// MARK: - AddressBarViewControllerDelegate
extension NavigationBarViewController: AddressBarViewControllerDelegate {

    func resizeAddressBarForHomePage(_ addressBarViewController: AddressBarViewController) {
        resizeAddressBarForHomePage(addressBarViewController, allowsAsync: true)
    }

    func resizeAddressBarForHomePage(_ addressBarViewController: AddressBarViewController, allowsAsync: Bool) {
        let addressBarSizeClass: AddressBarSizeClass
        if isInPopUpWindow {
            addressBarSizeClass = .popUpWindow
        } else if tabCollectionViewModel.selectedTabViewModel?.tab.content == .newtab {
            addressBarSizeClass = .homePage
        } else {
            addressBarSizeClass = .default
        }

        if theme.addressBarStyleProvider.shouldShowNewSearchIcon {
            resizeAddressBar(for: addressBarSizeClass, allowsAsync: allowsAsync, animated: false)
        }
    }

    func addressBarViewControllerSearchModeToggleChanged(_ addressBarViewController: AddressBarViewController, isAIChatMode: Bool) {
        if let mainViewController = parent as? MainViewController {
            // When manually toggling to search mode (!isAIChatMode), keep the address bar selected
            mainViewController.updateAIChatOmnibarContainerVisibility(visible: isAIChatMode, shouldKeepSelection: !isAIChatMode)
        }
    }

    func addressBarViewControllerDidResignFocusKeepingAIChatMode(_ addressBarViewController: AddressBarViewController) {
        (parent as? MainViewController)?.hideAIChatOmnibarPanelKeepingTabState()
    }

    func addressBarViewControllerDidRefocusInAIChatMode(_ addressBarViewController: AddressBarViewController) {
        (parent as? MainViewController)?.showAIChatOmnibarPanelForRefocus()
    }

    func addressBarViewController(_ addressBarViewController: AddressBarViewController, openSettings destination: PreferencesDestination) {
        (parent as? MainViewController)?.openSettings(at: destination)
    }
}

extension NavigationBarViewController: MemoryUsagePresenting {
    func embedMemoryUsageView(_ memoryUsageView: NSView) {
        memoryUsageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(memoryUsageView)
        NSLayoutConstraint.activate([
            memoryUsageView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -1),
            memoryUsageView.trailingAnchor.constraint(equalTo: addressBarContainer.leadingAnchor, constant: -4)
        ])
    }
}

// MARK: - DEBUG
#if DEBUG
extension NavigationBarViewController {

    fileprivate func addDebugNotificationListeners() {
        NotificationCenter.default.publisher(for: .ShowSaveCredentialsPopover)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.showMockSaveCredentialsPopover()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .ShowCredentialsSavedPopover)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.showMockCredentialsSavedPopover()
            }
            .store(in: &cancellables)
    }

    fileprivate func showMockSaveCredentialsPopover() {
        let account = SecureVaultModels.WebsiteAccount(title: nil, username: "example-username", domain: "example.com")
        let mockCredentials = SecureVaultModels.WebsiteCredentials(account: account, password: "password".data(using: .utf8)!)

        popovers.displaySaveCredentials(mockCredentials,
                                        automaticallySaved: false,
                                        backfilled: false,
                                        usingView: passwordManagementButton,
                                        withDelegate: self)
    }

    fileprivate func showMockCredentialsSavedPopover() {
        let account = SecureVaultModels.WebsiteAccount(title: nil, username: "example-username", domain: "example.com")
        let mockCredentials = SecureVaultModels.WebsiteCredentials(account: account, password: "password".data(using: .utf8)!)

        popovers.displaySaveCredentials(mockCredentials,
                                        automaticallySaved: true,
                                        backfilled: false,
                                        usingView: passwordManagementButton,
                                        withDelegate: self)
    }
}
#endif

// MARK: - SharingMenuDelegate
extension NavigationBarViewController: SharingMenuDelegate {
    func sharingMenuRequestsSharingData() -> SharingMenu.SharingData? {
        guard let selectedTabViewModel = tabCollectionViewModel.selectedTabViewModel,
              selectedTabViewModel.canReload,
              !selectedTabViewModel.isShowingErrorPage,
              let url = selectedTabViewModel.tab.content.userEditableUrl else { return nil }

        return (selectedTabViewModel.title, [url])
    }
}

// MARK: -
extension Notification.Name {
    static let ToggleNetworkProtectionInMainWindow = Notification.Name("com.duckduckgo.vpn.toggle-popover-in-main-window")
    static let OpenUnifiedFeedbackForm = Notification.Name("com.duckduckgo.subscription.open-unified-feedback-form")
}

// MARK: - AutofillToolbarPinningPromoPresenting

extension NavigationBarViewController: AutofillToolbarPinningPromoPresenting {

    func presentAutofillToolbarPinningPromo(completion: @escaping (PromoResult) -> Void) {
        autofillPinningPromoCompletion = completion

        // The trigger is posted from the save popover's `viewWillDisappear`, so that popover is still
        // shown when we get here and `closeTransientPopovers()` would refuse. Presenting on the next
        // run loop lets it finish closing first.
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                completion(.noChange)
                return
            }
            guard autofillPinningPromoCompletion != nil else { return }

            let didPresent = popovers.showAutofillOnboardingPopover(from: passwordManagementButton,
                                                                    withDelegate: self,
                                                                    ctaCallback: { [weak self] didAddShortcut in
                guard let self else { return }
                resolveAutofillPinningPromo(with: didAddShortcut ? .actioned() : .ignored())
                if didAddShortcut {
                    pinningManager.pin(.autofill)
                }
                popovers.closeAutofillOnboardingPopover()
            })

            if !didPresent {
                resolveAutofillPinningPromo(with: .noChange)
            }
        }
    }

    func retractAutofillToolbarPinningPromo() {
        autofillPinningPromoCompletion = nil
        popovers.closeAutofillOnboardingPopover()
    }

    /// Both the CTA path and `popoverDidClose` funnel through here, and the completion is cleared on the
    /// way out, so whichever fires first wins and the second is inert.
    private func resolveAutofillPinningPromo(with result: PromoResult) {
        let completion = autofillPinningPromoCompletion
        autofillPinningPromoCompletion = nil
        completion?(result)
    }
}
