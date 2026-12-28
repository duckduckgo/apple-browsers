//
//  TabBarViewController.swift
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

import AIChat
import Cocoa
import Combine
import Common
import DesignResourcesKitIcons
import FoundationExtensions
import Lottie
import os.log
import PixelKit
import PrivacyConfig
import RemoteMessaging
import SwiftUI
import WebKit

final class TabBarViewController: NSViewController, TabBarRemoteMessagePresenting {

    enum HorizontalSpace: CGFloat {
        case pinnedTabsScrollViewPadding = 76
        case pinnedTabsScrollViewPaddingMacOS26 = 84
    }

    private enum AIChatPresentationMode {
        case hidden, sidebar, floating
    }

    private enum Constants {
        static let duckAISidebarOpenImageName = NSImage.Name("Sidebar-Open-16")
        static let duckAISidebarCloseImageName = NSImage.Name("Sidebar-Close-16")
        static let duckAISidebarDetachedImageName = NSImage.Name("Sidebar-Detached-16")
        static let duckAIControlSpacingBeforeFireButton: CGFloat = 5
        static let browserToolPermissionSlideDuration: TimeInterval = 0.2
        static let browserToolUsePulseDuration: TimeInterval = 0.5
        static let browserToolUsePulseScale: CGFloat = 1.3
        static let browserToolUseSlideOutDelay: TimeInterval = 0.65
        static let browserToolUseSlideOutDuration: TimeInterval = 0.3
    }

    private let standardTabHeight: CGFloat
    private let pinnedTabHeight: CGFloat
    private let pinnedTabWidth: CGFloat

    private(set) var visualEffectBackgroundView: NSVisualEffectView!
    private(set) var backgroundColorView: ColorView!
    private(set) var pinnedTabsContainerView: NSView!
    private(set) var collectionView: TabBarCollectionView!
    private var scrollView: TabBarScrollView!
    private(set) var pinnedTabsViewLeadingConstraint: NSLayoutConstraint!
    private(set) var pinnedTabsWindowDraggingView: WindowDraggingView!
    private(set) var rightScrollButton: MouseOverButton!
    private(set) var leftScrollButton: MouseOverButton!
    private(set) var rightShadowImageView: NSImageView!
    private(set) var leftShadowImageView: NSImageView!
    private(set) var fireButton: MouseOverAnimationButton!
    private(set) var draggingSpace: NSView!
    private(set) var windowDraggingViewLeadingConstraint: NSLayoutConstraint!

    private var pinnedTabsCollectionView: PinnedTabsCollectionView?

    private(set) var fireButtonWidthConstraint: NSLayoutConstraint!
    private(set) var fireButtonHeightConstraint: NSLayoutConstraint!
    private(set) var addTabButton: MouseOverButton!
    private(set) var addTabButtonWidth: NSLayoutConstraint!
    private(set) var addTabButtonHeight: NSLayoutConstraint!
    private(set) var rightScrollButtonWidth: NSLayoutConstraint!
    private(set) var rightScrollButtonHeight: NSLayoutConstraint!
    private(set) var leftScrollButtonWidth: NSLayoutConstraint!
    private(set) var leftScrollButtonHeight: NSLayoutConstraint!
    private(set) var scrollViewHeightConstraint: NSLayoutConstraint!
    private(set) var pinnedTabsContainerHeightConstraint: NSLayoutConstraint!

    private var pinnedTabsCollectionCancellable: AnyCancellable?
    private var fireButtonMouseOverCancellable: AnyCancellable?
    private var aiChatChromeSidebarFeatureFlagCancellable: AnyCancellable?
    private var duckAIChromeLayoutCancellable: AnyCancellable?
    private var aiChatSidebarPresenceCancellable: AnyCancellable?
    private var aiChatFloatingStateCancellable: AnyCancellable?
    private var deminiaturizeCancellable: AnyCancellable?
    private var aiChatMenuConfigCancellable: AnyCancellable?
    private var aiChatButtonHoverCancellable: AnyCancellable?
    private var duckAIChromeButtonsVisibilityCancellable: AnyCancellable?
    private var isChatsMenuItemEnabled = true
    private var didPerformInitialChromeSidebarApply = false
    private var duckAIChromeDividerInsetConstraint: NSLayoutConstraint?
    private var duckAIChromeDividerFullConstraint: NSLayoutConstraint?
    private var currentAIChatPresentationMode: AIChatPresentationMode = .hidden
    private var selectedTabViewModelCancellable: AnyCancellable?
    private var tabContentCancellable: AnyCancellable?
    private let duckAIChromeButtonsVisibilityManager: DuckAIChromeButtonsVisibilityManaging
    private let duckAIMenuButtonPixelFirer = AIChatMenuButtonPixelFirer()
    /// The sidebar entry the menu last offered. The item's action reads it rather than the tab's state,
    /// so it does what the item said and what the menu-shown pixel reported.
    private var duckAIMenuSidebarEntry: AIChatMenuButtonSidebarEntry?
    /// Set while the menu is open; cleared when its outcome is reported, so each open reports once.
    private var duckAIMenuContext: AIChatMenuButtonContext?
    private lazy var duckAIChromeContextMenu: NSMenu = {
        let menu = NSMenu()
        menu.delegate = self
        return menu
    }()

    private var addNewTabButtonFooter: TabBarFooter? {
        guard let indexPath = collectionView.indexPathsForVisibleSupplementaryElements(ofKind: NSCollectionView.elementKindSectionFooter).first,
              let footerView = collectionView.supplementaryView(forElementKind: NSCollectionView.elementKindSectionFooter, at: indexPath) else { return nil }
        return footerView as? TabBarFooter ?? {
            assertionFailure("Unexpected \(footerView), expected TabBarFooter")
            return nil
        }()
    }
    let tabCollectionViewModel: TabCollectionViewModel
    var isInteractionPrevented: Bool = false {
        didSet {
            addNewTabButtonFooter?.isEnabled = !isInteractionPrevented
            updateDuckAIChromeSegmentedControlState()
        }
    }

    let bookmarkManager: BookmarkManager
    let fireproofDomains: FireproofDomains
    let featureFlagger: FeatureFlagger
    private let aiChatMenuConfig: AIChatMenuVisibilityConfigurable
    private let nativeStorageHandler: DuckAiNativeStorageHandling?
    private let pinnedTabsManagerProvider: PinnedTabsManagerProviding = Application.appDelegate.pinnedTabsManagerProvider
    private var pinnedTabsDiscoveryPopover: NSPopover?
    private weak var crashPopoverViewController: PopoverMessageViewController?
    private let cookiePopupsBlockedPromoDelegate: CookiePopupsBlockedPromoDelegate? // swiftlint:disable:this weak_delegate

    let themeManager: ThemeManaging
    private let tabDragAndDropManager: TabDragAndDropManager
    var themeUpdateCancellable: AnyCancellable?

    var tabPreviewsEnabled: Bool = true

    /// Are tab previews enabled, is window key, is mouse over a tab
    private var shouldDisplayTabPreviews: Bool {
        guard tabPreviewsEnabled,
              let mouseLocation = mouseLocationInKeyWindow() else { return false }

        let isMouseOverTab = pinnedTabsContainerView.isMouseLocationInsideBounds(mouseLocation)
        || collectionView.withMouseLocationInViewCoordinates(mouseLocation, convert: collectionView.indexPathForItem(at:)) != nil

        return isMouseOverTab
    }

    private var selectionNeedsLayoutInvalidation = false

    /// Returns mouse location in window if window is key
    private func mouseLocationInKeyWindow() -> NSPoint? {
        guard let window = view.window, window.isKeyWindow else { return nil }
        let mouseLocation = window.mouseLocationOutsideOfEventStream
        return mouseLocation
    }

    /// If mouse is inside view and window is key
    private var isMouseLocationInsideBounds: Bool {
        guard let mouseLocation = mouseLocationInKeyWindow() else { return false }
        let isMouseLocationInsideBounds = view.isMouseLocationInsideBounds(mouseLocation)
        return isMouseLocationInsideBounds
    }

    private var selectionIndexCancellable: AnyCancellable?
    private var collapsesMultiSelectionOnMouseUp = false
    private var multiSelectionCancellable: AnyCancellable?
    private var groupDragImage: GroupDragImage?
    private var dragStartPoint: NSPoint = .zero
    private var dragStartIndex: TabIndex?
    private var mouseDownCancellable: AnyCancellable?
    private var touchDragHandlers = [TabBarTouchDragHandler]()
    private var cancellables = Set<AnyCancellable>()
    private var previousScrollViewWidth: CGFloat = .zero
    var aiChatCoordinator: AIChatCoordinating? {
        didSet {
            subscribeToAIChatSidebarChanges()
            updateDuckAIChromeSegmentedControlState()
        }
    }
    private var aiChatCloseWarningPresenter: WarnBeforeQuitOverlayPresenter?

    // TabBarRemoteMessagePresentable
    var tabBarRemoteMessageViewModel: TabBarRemoteMessageViewModel
    var tabBarRemoteMessagePopover: NSPopover?
    var tabBarRemoteMessagePopoverHoverTimer: Timer?
    var feedbackBarButtonHostingController: NSHostingController<TabBarRemoteMessageView>?
    var tabBarRemoteMessageCancellable: AnyCancellable?
    var foregroundBrowserWindowObserver: ForegroundBrowserWindowObserver?
    var foregroundBrowserWindowCancellable: AnyCancellable?
    lazy var tabBarRemoteMessageImpressionTracker = TabBarRemoteMessageImpressionTracker { [weak self] messageID in
        guard let self else { return }
        self.tabBarRemoteMessageViewModel.refreshRemoteMessageForPresentation()
        self.reconcileTabBarRemoteMessageImpression()
        guard self.feedbackBarButtonHostingController?.rootView.model.id == messageID,
              self.isTabBarRemoteMessageEligibleForImpression else { return }
        self.tabBarRemoteMessageViewModel.markTabBarRemoteMessageAsShown(withID: messageID)
    }

    private(set) var shadowView: TabShadowView!

    private(set) var leftSideStackLeadingConstraint: NSLayoutConstraint!
    private(set) var rightSideStackView: NSStackView!
    /// Hosts the Duck.ai controls and the Fire button instead of the tab bar, e.g. the navigation bar in tab sidebar mode.
    private weak var externalTrailingButtonsStackView: NSStackView?
    var trailingButtonsStackView: NSStackView { externalTrailingButtonsStackView ?? rightSideStackView }
    /// Hosts the Duck.ai controls ahead of the other toolbar buttons in tab sidebar mode.
    private weak var externalDuckAIStackView: NSStackView?
    private var duckAIChromeControlContainer: ColorView?
    var duckAISplitButtonContainer: NSView? { duckAIChromeControlContainer }
    private var duckAIChromeTitleButton: DuckAITitleButton?
    private var duckAIChromeSidebarButton: MouseOverButton?
    private var duckAIChromeDivider: ColorView?
    private var browserToolPermissionButton: MouseOverButton?
    private var browserToolPermissionButtonWidth: NSLayoutConstraint?
    private var browserToolPermissionAction: ((NSView) -> Void)?
    private var browserToolPermissionIcon: NSImage?
    private var browserToolPermissionHoverIcon: NSImage?
    private var isBrowserToolPermissionButtonFilled = false
    private var browserToolPermissionHover: AnyCancellable?
    private var isShowingBrowserToolUse = false
    private var browserToolPermissionsPanel: NSPopover?
    private var browserToolPermissionsPanelClose: AnyCancellable?
    private var browserToolUseSlideOut: DispatchWorkItem?
    private let browserToolPermissionCloseIcon: NSImage = {
        let icon = DesignSystemImages.Glyphs.Size16.closeSmall
        icon.isTemplate = true
        return icon
    }()

    private var isFireWindow: Bool {
        tabCollectionViewModel.isBurner
    }

    private var isChromeSidebarFeatureEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatChromeSidebar)
    }

    /// Single "Ask Duck.ai" menu pill instead of the two-part split button. Layered on the sidebar flag.
    var isMenuButtonLayout: Bool {
        isChromeSidebarFeatureEnabled && featureFlagger.isFeatureOn(.aiChatChromeMenuButton)
    }

    /// Whether the current tab is a real web page whose content can be attached to Duck.ai. When false
    /// (e.g. the new-tab page) the "Ask About Page" affordance becomes a plain "Open Sidebar".
    var isCurrentPageAttachableForAIChat: Bool {
        tabCollectionViewModel.selectedTabViewModel?.tab.content.urlForWebView?.isHttpOrHttps == true
    }

    var footerCurrentWidthDimension: CGFloat {
        if tabMode == .overflow {
            return 0.0
        }

        return theme.tabBarButtonSize + theme.addressBarStyleProvider.addTabButtonPadding
    }

    // MARK: - View Lifecycle

    static func create(
        tabCollectionViewModel: TabCollectionViewModel,
        bookmarkManager: BookmarkManager,
        fireproofDomains: FireproofDomains,
        activeRemoteMessageModel: ActiveRemoteMessageModel,
        featureFlagger: FeatureFlagger,
        aiChatMenuConfig: AIChatMenuVisibilityConfigurable = NSApp.delegateTyped.aiChatMenuConfiguration,
        nativeStorageHandler: DuckAiNativeStorageHandling? = NSApp.delegateTyped.duckAiNativeStorageHandler,
        duckAIChromeButtonsVisibilityManager: DuckAIChromeButtonsVisibilityManaging = LocalDuckAIChromeButtonsVisibilityManager(),
        tabDragAndDropManager: TabDragAndDropManager,
        cookiePopupsBlockedPromoDelegate: CookiePopupsBlockedPromoDelegate? = nil
    ) -> TabBarViewController {
        self.init(
                tabCollectionViewModel: tabCollectionViewModel,
                bookmarkManager: bookmarkManager,
                fireproofDomains: fireproofDomains,
                activeRemoteMessageModel: activeRemoteMessageModel,
                featureFlagger: featureFlagger,
                aiChatMenuConfig: aiChatMenuConfig,
                nativeStorageHandler: nativeStorageHandler,
                duckAIChromeButtonsVisibilityManager: duckAIChromeButtonsVisibilityManager,
                tabDragAndDropManager: tabDragAndDropManager,
                cookiePopupsBlockedPromoDelegate: cookiePopupsBlockedPromoDelegate
            )
    }

    required init?(coder: NSCoder) {
        fatalError("TabBarViewController: Bad initializer")
    }

    // MARK: - View construction

    private enum LayoutConstants {
        static let contentSize = CGSize(width: 845, height: 38)
        static let barHeight: CGFloat = 38
        static let scrollViewHeight: CGFloat = 36
        static let scrollViewSize = CGSize(width: 683, height: 36)
        static let pinnedTabsHeight: CGFloat = 32
        static let pinnedTabsLeading: CGFloat = 76
        static let buttonSide: CGFloat = 28
        static let buttonCornerRadius: CGFloat = 4
        static let draggingSpaceSize = CGSize(width: 40, height: 28)
        static let shadowImageWidth: CGFloat = 5
        static let rightSideStackTrailing: CGFloat = 12
        static let rightSideStackSpacing: CGFloat = 2
        static let itemSize = NSSize(width: 120, height: 32)
    }

    /// Square, image-only button with no bezel: `MouseOverButton` draws the hover and pressed fills itself.
    private func configureBarButton(_ button: MouseOverButton,
                                    image: NSImage,
                                    target: AnyObject?,
                                    action: Selector?) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setButtonType(.momentaryPushIn)
        button.isBordered = false
        button.bezelStyle = .shadowlessSquare
        button.image = image
        button.imagePosition = .imageOnly
        button.title = ""
        button.alignment = .center
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = NSColor(resource: .button)
        button.normalTintColor = button.contentTintColor
        button.mouseOverColor = NSColor(resource: .buttonMouseOver)
        button.mouseDownColor = NSColor(resource: .buttonMouseDown)
        button.cornerRadius = LayoutConstants.buttonCornerRadius
        button.target = target
        button.action = action
    }

    private func makeShadowImageView(image: NSImage) -> NSImageView {
        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.isHidden = true
        imageView.imageScaling = .scaleAxesIndependently
        imageView.imageAlignment = .alignLeft
        imageView.refusesFirstResponder = true
        imageView.image = image
        imageView.setContentHuggingPriority(.init(251), for: .horizontal)
        imageView.setContentHuggingPriority(.init(251), for: .vertical)
        return imageView
    }

    // swiftlint:disable:next function_body_length
    override func loadView() {
        let view = TabBarView(frame: NSRect(origin: .zero, size: LayoutConstants.contentSize))

        backgroundColorView = ColorView(frame: .zero, backgroundColor: NSColor(resource: .windowBackground))
        backgroundColorView.translatesAutoresizingMaskIntoConstraints = false

        visualEffectBackgroundView = NSVisualEffectView()
        visualEffectBackgroundView.translatesAutoresizingMaskIntoConstraints = false
        visualEffectBackgroundView.blendingMode = .behindWindow
        visualEffectBackgroundView.material = .sidebar
        visualEffectBackgroundView.state = .active
        visualEffectBackgroundView.addSubview(backgroundColorView)

        // Full-width dragging view behind everything else.
        let backgroundWindowDraggingView = WindowDraggingView()
        backgroundWindowDraggingView.translatesAutoresizingMaskIntoConstraints = false

        shadowView = TabShadowView()
        shadowView.translatesAutoresizingMaskIntoConstraints = false

        leftScrollButton = MouseOverButton(frame: .zero)
        configureBarButton(leftScrollButton,
                           image: NSImage(resource: .tabOverflowBack),
                           target: self,
                           action: #selector(leftScrollButtonAction(_:)))
        leftScrollButton.isHidden = true
        leftScrollButtonWidth = leftScrollButton.widthAnchor.constraint(equalToConstant: LayoutConstants.buttonSide)
        leftScrollButtonHeight = leftScrollButton.heightAnchor.constraint(equalToConstant: LayoutConstants.buttonSide)

        let leftSideStackView = NSStackView(views: [leftScrollButton])
        leftSideStackView.translatesAutoresizingMaskIntoConstraints = false
        leftSideStackView.orientation = .horizontal
        leftSideStackView.distribution = .fillEqually
        leftSideStackView.alignment = .top
        leftSideStackView.spacing = 0
        leftSideStackView.detachesHiddenViews = true

        pinnedTabsContainerView = NSView()
        pinnedTabsContainerView.translatesAutoresizingMaskIntoConstraints = false
        pinnedTabsContainerView.setContentHuggingPriority(.init(251), for: .horizontal)
        pinnedTabsContainerView.setContentCompressionResistancePriority(.init(749), for: .horizontal)
        pinnedTabsContainerHeightConstraint = pinnedTabsContainerView.heightAnchor
            .constraint(equalToConstant: LayoutConstants.pinnedTabsHeight)

        collectionView = TabBarCollectionView(frame: .zero)
        collectionView.isSelectable = true
        setupMultiSelection()
        collectionView.allowsEmptySelection = false
        collectionView.autoresizingMask = [.height]
        collectionView.backgroundColors = [.clear]
        let flowLayout = NSCollectionViewFlowLayout()
        flowLayout.scrollDirection = .horizontal
        flowLayout.itemSize = LayoutConstants.itemSize
        flowLayout.sectionInset = NSEdgeInsets(top: 2, left: 0, bottom: 0, right: 0)
        flowLayout.minimumInteritemSpacing = 0
        flowLayout.minimumLineSpacing = 0
        collectionView.collectionViewLayout = flowLayout
        // Registration has to follow the layout assignment — see `registerItemsAndDraggedTypes()`.
        collectionView.registerItemsAndDraggedTypes()
        collectionView.dataSource = self
        collectionView.delegate = self

        scrollView = TabBarScrollView(frame: NSRect(x: 0, y: 0,
                                                    width: LayoutConstants.scrollViewSize.width,
                                                    height: LayoutConstants.scrollViewSize.height))
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Sized to the scroll view and resizing with it: starting at zero would leave the collection
        // view laid out against a collapsed container.
        let clipView = NSClipView(frame: scrollView.frame)
        clipView.translatesAutoresizingMaskIntoConstraints = true
        clipView.autoresizingMask = [.width, .height]
        clipView.drawsBackground = false
        clipView.documentView = collectionView
        scrollView.wantsLayer = true
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.contentView = clipView
        scrollViewHeightConstraint = scrollView.heightAnchor
            .constraint(equalToConstant: LayoutConstants.scrollViewHeight)

        rightScrollButton = MouseOverButton(frame: .zero)
        configureBarButton(rightScrollButton,
                           image: NSImage(resource: .tabOverflowForward),
                           target: self,
                           action: #selector(rightScrollButtonAction(_:)))
        rightScrollButton.isHidden = true
        rightScrollButtonWidth = rightScrollButton.widthAnchor.constraint(equalToConstant: LayoutConstants.buttonSide)
        rightScrollButtonHeight = rightScrollButton.heightAnchor.constraint(equalToConstant: LayoutConstants.buttonSide)

        addTabButton = MouseOverButton(frame: .zero)
        configureBarButton(addTabButton, image: NSImage(resource: .add), target: nil, action: nil)
        // The Add glyph is already the right size; scaling it down blurs it.
        addTabButton.imageScaling = .scaleNone
        addTabButton.isHidden = true
        addTabButtonWidth = addTabButton.widthAnchor.constraint(equalToConstant: LayoutConstants.buttonSide)
        addTabButtonHeight = addTabButton.heightAnchor.constraint(equalToConstant: LayoutConstants.buttonSide)

        draggingSpace = NSView()
        draggingSpace.translatesAutoresizingMaskIntoConstraints = false

        // Sent up the responder chain rather than to this controller, which does not handle it.
        fireButton = MouseOverAnimationButton(frame: .zero)
        configureBarButton(fireButton,
                           image: NSImage(resource: .burn),
                           target: nil,
                           action: #selector(MainViewController.fireButtonAction(_:)))
        fireButtonWidthConstraint = fireButton.widthAnchor.constraint(equalToConstant: LayoutConstants.buttonSide)
        fireButtonHeightConstraint = fireButton.heightAnchor.constraint(equalToConstant: LayoutConstants.buttonSide)

        rightSideStackView = NSStackView(views: [rightScrollButton, addTabButton, draggingSpace, fireButton])
        rightSideStackView.translatesAutoresizingMaskIntoConstraints = false
        rightSideStackView.orientation = .horizontal
        rightSideStackView.distribution = .fillEqually
        rightSideStackView.alignment = .top
        rightSideStackView.spacing = LayoutConstants.rightSideStackSpacing
        rightSideStackView.detachesHiddenViews = true

        rightShadowImageView = makeShadowImageView(image: NSImage(resource: .tabBarShadowRight))
        leftShadowImageView = makeShadowImageView(image: NSImage(resource: .tabBarShadowLeft))

        pinnedTabsWindowDraggingView = WindowDraggingView()
        pinnedTabsWindowDraggingView.translatesAutoresizingMaskIntoConstraints = false

        // Sits in front of the tab strip so the gaps between tabs still drag the window.
        let scrollAreaWindowDraggingView = WindowDraggingView()
        scrollAreaWindowDraggingView.translatesAutoresizingMaskIntoConstraints = false

        // Order matters: the backgrounds go first, the dragging views last, so they receive clicks
        // on any area the tabs do not cover.
        view.addSubview(visualEffectBackgroundView)
        view.addSubview(backgroundWindowDraggingView)
        view.addSubview(shadowView)
        view.addSubview(leftSideStackView)
        view.addSubview(pinnedTabsContainerView)
        view.addSubview(scrollView)
        view.addSubview(rightSideStackView)
        view.addSubview(rightShadowImageView)
        view.addSubview(leftShadowImageView)
        view.addSubview(pinnedTabsWindowDraggingView)
        view.addSubview(scrollAreaWindowDraggingView)

        pinnedTabsViewLeadingConstraint = pinnedTabsContainerView.leadingAnchor
            .constraint(equalTo: view.leadingAnchor, constant: LayoutConstants.pinnedTabsLeading)
        leftSideStackLeadingConstraint = leftSideStackView.leadingAnchor
            .constraint(equalTo: pinnedTabsContainerView.trailingAnchor)
        windowDraggingViewLeadingConstraint = scrollAreaWindowDraggingView.leadingAnchor
            .constraint(equalTo: scrollView.leadingAnchor)
        windowDraggingViewLeadingConstraint.priority = .init(250)

        let leftSideStackFallbackLeading = leftSideStackView.leadingAnchor
            .constraint(equalTo: view.leadingAnchor, constant: LayoutConstants.pinnedTabsLeading)
        leftSideStackFallbackLeading.priority = .init(600)

        let draggingViewTrailing = scrollView.trailingAnchor
            .constraint(equalTo: scrollAreaWindowDraggingView.trailingAnchor, constant: -4)
        draggingViewTrailing.priority = .init(250)
        let draggingViewTop = scrollAreaWindowDraggingView.topAnchor.constraint(equalTo: view.topAnchor)
        draggingViewTop.priority = .init(750)
        let draggingViewBottom = view.bottomAnchor.constraint(equalTo: scrollAreaWindowDraggingView.bottomAnchor)
        draggingViewBottom.priority = .init(750)

        NSLayoutConstraint.activate([
            visualEffectBackgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: visualEffectBackgroundView.trailingAnchor),
            visualEffectBackgroundView.topAnchor.constraint(equalTo: view.topAnchor),
            view.bottomAnchor.constraint(equalTo: visualEffectBackgroundView.bottomAnchor),

            backgroundColorView.leadingAnchor.constraint(equalTo: visualEffectBackgroundView.leadingAnchor),
            visualEffectBackgroundView.trailingAnchor.constraint(equalTo: backgroundColorView.trailingAnchor),
            backgroundColorView.topAnchor.constraint(equalTo: visualEffectBackgroundView.topAnchor),
            visualEffectBackgroundView.bottomAnchor.constraint(equalTo: backgroundColorView.bottomAnchor),

            backgroundWindowDraggingView.heightAnchor.constraint(equalToConstant: LayoutConstants.barHeight),
            backgroundWindowDraggingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: backgroundWindowDraggingView.trailingAnchor),
            backgroundWindowDraggingView.topAnchor.constraint(equalTo: view.topAnchor),
            view.bottomAnchor.constraint(equalTo: backgroundWindowDraggingView.bottomAnchor),

            shadowView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: shadowView.trailingAnchor),
            shadowView.topAnchor.constraint(equalTo: view.topAnchor),
            view.bottomAnchor.constraint(equalTo: shadowView.bottomAnchor),

            leftScrollButtonWidth,
            leftScrollButtonHeight,
            leftSideStackView.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            leftSideStackLeadingConstraint,
            leftSideStackFallbackLeading,

            pinnedTabsContainerHeightConstraint,
            pinnedTabsViewLeadingConstraint,
            scrollView.bottomAnchor.constraint(equalTo: pinnedTabsContainerView.bottomAnchor),

            scrollViewHeightConstraint,
            scrollView.leadingAnchor.constraint(equalTo: leftSideStackView.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),

            rightScrollButtonWidth,
            rightScrollButtonHeight,
            addTabButtonWidth,
            addTabButtonHeight,
            draggingSpace.widthAnchor.constraint(equalToConstant: LayoutConstants.draggingSpaceSize.width),
            draggingSpace.heightAnchor.constraint(equalToConstant: LayoutConstants.draggingSpaceSize.height),
            fireButtonWidthConstraint,
            fireButtonHeightConstraint,
            rightSideStackView.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            view.trailingAnchor.constraint(equalTo: rightSideStackView.trailingAnchor,
                                           constant: LayoutConstants.rightSideStackTrailing),
            rightSideStackView.leadingAnchor.constraint(equalTo: scrollAreaWindowDraggingView.trailingAnchor),

            rightShadowImageView.widthAnchor.constraint(equalToConstant: LayoutConstants.shadowImageWidth),
            rightShadowImageView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            rightShadowImageView.topAnchor.constraint(equalTo: view.topAnchor),
            view.bottomAnchor.constraint(equalTo: rightShadowImageView.bottomAnchor),

            leftShadowImageView.widthAnchor.constraint(equalToConstant: LayoutConstants.shadowImageWidth),
            scrollView.leadingAnchor.constraint(equalTo: leftShadowImageView.leadingAnchor),
            leftShadowImageView.topAnchor.constraint(equalTo: view.topAnchor),
            view.bottomAnchor.constraint(equalTo: leftShadowImageView.bottomAnchor),

            pinnedTabsWindowDraggingView.leadingAnchor.constraint(equalTo: pinnedTabsContainerView.leadingAnchor),
            pinnedTabsWindowDraggingView.trailingAnchor.constraint(equalTo: pinnedTabsContainerView.trailingAnchor),
            pinnedTabsWindowDraggingView.topAnchor.constraint(equalTo: pinnedTabsContainerView.topAnchor),
            pinnedTabsWindowDraggingView.bottomAnchor.constraint(equalTo: pinnedTabsContainerView.bottomAnchor),

            windowDraggingViewLeadingConstraint,
            draggingViewTrailing,
            draggingViewTop,
            draggingViewBottom,
        ])

        self.view = view
    }

    init(tabCollectionViewModel: TabCollectionViewModel,
         bookmarkManager: BookmarkManager,
         fireproofDomains: FireproofDomains,
         activeRemoteMessageModel: ActiveRemoteMessageModel,
         featureFlagger: FeatureFlagger,
         aiChatMenuConfig: AIChatMenuVisibilityConfigurable,
         nativeStorageHandler: DuckAiNativeStorageHandling?,
         duckAIChromeButtonsVisibilityManager: DuckAIChromeButtonsVisibilityManaging,
         themeManager: ThemeManager = NSApp.delegateTyped.themeManager,
         tabDragAndDropManager: TabDragAndDropManager,
         cookiePopupsBlockedPromoDelegate: CookiePopupsBlockedPromoDelegate? = nil) {
        self.tabCollectionViewModel = tabCollectionViewModel
        self.bookmarkManager = bookmarkManager
        self.fireproofDomains = fireproofDomains
        self.featureFlagger = featureFlagger
        self.aiChatMenuConfig = aiChatMenuConfig
        self.nativeStorageHandler = nativeStorageHandler
        self.duckAIChromeButtonsVisibilityManager = duckAIChromeButtonsVisibilityManager
        let tabBarActiveRemoteMessageModel = TabBarActiveRemoteMessage(activeRemoteMessageModel: activeRemoteMessageModel)
        self.tabBarRemoteMessageViewModel = TabBarRemoteMessageViewModel(
            activeRemoteMessageModel: tabBarActiveRemoteMessageModel,
            isFireWindow: tabCollectionViewModel.isBurner
        )
        self.themeManager = themeManager
        self.tabDragAndDropManager = tabDragAndDropManager
        self.cookiePopupsBlockedPromoDelegate = cookiePopupsBlockedPromoDelegate

        standardTabHeight = themeManager.theme.tabStyleProvider.standardTabHeight
        pinnedTabHeight = themeManager.theme.tabStyleProvider.pinnedTabHeight
        pinnedTabWidth = themeManager.theme.tabStyleProvider.pinnedTabWidth

        super.init(nibName: nil, bundle: nil)

        initializePinnedTabs()
    }

    private func initializePinnedTabs() {
        guard !tabCollectionViewModel.isBurner else {
            return
        }

        initializePinnedTabsAppKitView()
    }

    private func initializePinnedTabsAppKitView() {
        pinnedTabsCollectionView = PinnedTabsCollectionView(frame: .zero)
        pinnedTabsCollectionView?.isSelectable = true
        pinnedTabsCollectionView?.backgroundColors = [.clear]

        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = NSSize(width: 120, height: 32)
        layout.sectionInset = NSEdgeInsets(top: 2, left: 0, bottom: 0, right: 0)
        layout.minimumInteritemSpacing = 0
        layout.minimumLineSpacing = 0

        pinnedTabsCollectionView?.collectionViewLayout = layout

        pinnedTabsCollectionView?.register(TabBarViewItem.self, forItemWithIdentifier: TabBarViewItem.identifier)
        pinnedTabsCollectionView?.register(NSView.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionFooter, withIdentifier: TabBarFooter.identifier)

        // Register for the dropped object types we can accept.
        pinnedTabsCollectionView?.registerForDraggedTypes([.URL, .fileURL, TabBarViewItemPasteboardWriter.utiInternalType, .string])
        // Enable dragging items within and into our CollectionView.
        pinnedTabsCollectionView?.setDraggingSourceOperationMask([.private], forLocal: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        shadowView.isHidden = theme.tabStyleProvider.shouldShowSShapedTab
        scrollView.updateScrollElasticity(with: tabMode)
        observeToScrollNotifications()
        subscribeToSelectionIndex()
        setupConstraints()
        setupFireButton()
        subscribeToChromeSidebarFeatureFlag()
        subscribeToDuckAIChromeLayoutChanges()
        subscribeToDuckAIChromeButtonsVisibilityChanges()
        deminiaturizeCancellable = NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)
            .sink { [weak self] notification in
                guard let self, notification.object as? NSWindow === view.window else { return }
                updateTranslateDot()
            }
        subscribeToNativeChats()
        setupPinnedTabsView()
        subscribeToTabModeChanges()
        setupAddTabButton()
        setupAsBurnerWindowIfNeeded()
        subscribeToPinnedTabsSettingChanged()
        setupScrollButtons()
        setupScrollInsets()
        setupTabsContainersHeight()
        subscribeToThemeChanges()
        setupTouchDragHandlers()

        applyThemeStyle()
    }

    override func viewWillAppear() {
        updateEmptyTabArea()
        tabCollectionViewModel.delegate = self
        reloadSelection()

        // Detect if tabs are clicked when the window is not in focus
        // https://app.asana.com/0/1177771139624306/1202033879471339
        addMouseMonitors()
        addTabBarRemoteMessageListener()
    }

    override func viewDidAppear() {
        // Running tests or moving Tab Bar from Title to main view on burn (animateBurningIfNeededAndClose)?
        guard let window = view.window else { return }

        let observer = ForegroundBrowserWindowObserver(window: window)
        foregroundBrowserWindowObserver = observer
        foregroundBrowserWindowCancellable = observer.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcileTabBarRemoteMessageImpression() }
        reconcileTabBarRemoteMessageImpression()

        enableScrollButtons()
        subscribeToChildWindows()
        setupAccessibility()

        performInitialChromeSidebarApplyIfNeeded()
    }

    private func performInitialChromeSidebarApplyIfNeeded() {
        guard !didPerformInitialChromeSidebarApply else { return }
        didPerformInitialChromeSidebarApply = true
        applyChromeSidebarFeatureFlagState(isEnabled: isChromeSidebarFeatureEnabled)
    }

    override func mouseDown(with event: NSEvent) {
        if showDuckAIChromeContextMenuIfNeeded(for: event) { return }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        if showDuckAIChromeContextMenuIfNeeded(for: event) { return }
        super.rightMouseDown(with: event)
    }

    private func showDuckAIChromeContextMenuIfNeeded(for event: NSEvent) -> Bool {
        guard isChromeSidebarFeatureEnabled,
              aiChatMenuConfig.shouldDisplayAnyAIChatFeature,
              let container = duckAIChromeControlContainer,
              !container.isHidden else { return false }
        let clickInContainer = container.bounds.contains(container.convert(event.locationInWindow, from: nil))
        let isContextEvent = event.isContextClick || event.type == .rightMouseDown

        guard clickInContainer, isContextEvent else { return false }
        NSMenu.popUpContextMenu(duckAIChromeContextMenu, with: event, for: container)
        return true
    }

    override func viewWillDisappear() {
        mouseDownCancellable = nil
        tabBarRemoteMessageCancellable = nil
        foregroundBrowserWindowCancellable = nil
        foregroundBrowserWindowObserver = nil
        tabBarRemoteMessageImpressionTracker.update(isEligible: false, messageID: nil)
        disableChromeSidebarObservers()
        dismissAIChatCloseWarningPresenter()
    }

    deinit {
#if DEBUG
        _tabPreviewWindowController?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        tabBarRemoteMessagePopoverHoverTimer?.ensureObjectDeallocated(after: 1.0, do: .interrupt)

        feedbackBarButtonHostingController?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        pinnedTabsDiscoveryPopover?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        tabBarRemoteMessagePopover?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        addTabButton?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
        collectionView?.ensureObjectDeallocated(after: 1.0, do: .interrupt)
#endif
        dismissAIChatCloseWarningPresenter()
    }

    override func viewDidLayout() {
        frozenLayout = isMouseLocationInsideBounds
        updateTabMode()
        updateEmptyTabArea()
        pinnedTabsCollectionView?.invalidateLayout()
        collectionView.invalidateLayout()
    }

    // MARK: - Setup

    private func subscribeToSelectionIndex() {
        selectionIndexCancellable = tabCollectionViewModel.$selectionIndex.receive(on: DispatchQueue.main).sink { [weak self] _ in
            if self?.isHiddenForTabSidebar == false {
                self?.reloadSelection()
                self?.adjustStandardTabPosition()
            }
            self?.updateDuckAIChromeSegmentedControlState()
        }
    }

    private func subscribeToSelectedTabViewModel() {
        selectedTabViewModelCancellable = tabCollectionViewModel.$selectedTabViewModel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] selectedTabViewModel in
                self?.subscribeToTabContent(selectedTabViewModel: selectedTabViewModel)
                self?.updateDuckAIChromeSegmentedControlState()
                self?.updateTranslateDot()
            }
    }

    private func subscribeToTabContent(selectedTabViewModel: TabViewModel?) {
        tabContentCancellable = selectedTabViewModel?.tab.$content
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateDuckAIChromeSegmentedControlState()
            }
    }

    private func subscribeToPinnedTabsSettingChanged() {
        pinnedTabsManagerProvider.settingChangedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }

                if tabCollectionViewModel.allTabsCount == 0 {
                    view.window?.close()
                    return
                }

                subscribeToPinnedTabsCollection()
                updatePinnedTabsViewModel()
            }.store(in: &cancellables)
    }

    private func updatePinnedTabsViewModel() {
        guard tabCollectionViewModel.pinnedTabsCollection != nil else { return }

        // Refresh tab selection
        if let selectionIndex = tabCollectionViewModel.selectionIndex {
            tabCollectionViewModel.select(at: selectionIndex)
        }
        if tabCollectionViewModel.selectionIndex == nil {
            if tabCollectionViewModel.tabs.count > 0 {
                tabCollectionViewModel.select(at: .unpinned(0))
            } else {
                tabCollectionViewModel.select(at: .pinned(0))
            }
        }
    }

    private func setupConstraints() {
        var pinnedTabsLeadingSpace: TabBarViewController.HorizontalSpace = .pinnedTabsScrollViewPadding
        if #available(macOS 26, *) {
            pinnedTabsLeadingSpace = .pinnedTabsScrollViewPaddingMacOS26
        }

        pinnedTabsViewLeadingConstraint.constant = pinnedTabsLeadingSpace.rawValue
    }

    private func setupFireButton() {
        let style = theme.iconsProvider.fireButtonStyleProvider
        fireButton.image = style.icon
        fireButton.toolTip = UserText.clearBrowsingHistoryTooltip

        fireButton.setAccessibilityElement(true)
        fireButton.setAccessibilityRole(.button)
        fireButton.setAccessibilityIdentifier("TabBarViewController.fireButton")
        fireButton.setAccessibilityTitle(UserText.clearBrowsingHistoryTooltip)

        fireButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        fireButton.animationNames = MouseOverAnimationButton.AnimationNames(aqua: style.animationName,
                                                                            dark: style.animationName)
        fireButton.sendAction(on: .leftMouseDown)
        fireButtonMouseOverCancellable = fireButton.publisher(for: \.isMouseOver)
            .first(where: { $0 }) // only interested when mouse is over
            .sink(receiveValue: { [weak self] _ in
                self?.stopFireButtonPulseAnimation()
            })

        fireButtonWidthConstraint.constant = theme.tabBarButtonSize
        fireButtonHeightConstraint.constant = theme.tabBarButtonSize
    }

    private func setupDuckAIChromeSegmentedControl() {
        guard duckAIChromeControlContainer == nil else { return }

        enableDuckAIChromeContextMenuOnTabBar()

        let container = ColorView(frame: .zero)
        container.translatesAutoresizingMaskIntoConstraints = false
        container.setAccessibilityIdentifier("TabBarViewController.duckAIChromeControlContainer")

        let titleButton = DuckAITitleButton(frame: .zero)
        titleButton.translatesAutoresizingMaskIntoConstraints = false
        titleButton.title = UserText.aiChatTitle
        titleButton.isBordered = false
        titleButton.setButtonType(.momentaryPushIn)
        titleButton.lineBreakMode = .byTruncatingTail
        titleButton.target = self
        titleButton.action = #selector(duckAITitlebarButtonAction(_:))
        titleButton.sendAction(on: .leftMouseDown)
        titleButton.setAccessibilityIdentifier("TabBarViewController.duckAIChromeTitleButton")
        titleButton.setAccessibilityTitle(UserText.aiChatOpenNewTabButton)
        titleButton.toolTip = UserText.aiChatOpenNewTabButton

        let divider = ColorView(frame: .zero)
        divider.translatesAutoresizingMaskIntoConstraints = false

        let sidebarButton = MouseOverButton(frame: .zero)
        sidebarButton.translatesAutoresizingMaskIntoConstraints = false
        sidebarButton.isBordered = false
        sidebarButton.target = self
        sidebarButton.action = #selector(duckAIChromeSidebarButtonAction(_:))
        sidebarButton.sendAction(on: .leftMouseDown)
        sidebarButton.image = duckAISidebarIcon(for: .hidden)
        sidebarButton.setAccessibilityIdentifier("TabBarViewController.duckAIChromeSidebarButton")
        sidebarButton.setAccessibilityTitle(UserText.aiChatOpenSidebarButton)
        sidebarButton.toolTip = UserText.aiChatOpenSidebarButton

        let contentStack = NSStackView(views: [titleButton, divider, sidebarButton])
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.distribution = .fill
        contentStack.spacing = 0
        container.addSubview(contentStack)

        let dividerInset = divider.heightAnchor.constraint(equalToConstant: max(12, theme.tabBarButtonSize - 12))
        let dividerFull = divider.heightAnchor.constraint(equalTo: container.heightAnchor)
        dividerInset.isActive = true

        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: container.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            container.heightAnchor.constraint(equalToConstant: theme.tabBarButtonSize),
            titleButton.heightAnchor.constraint(equalTo: container.heightAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            sidebarButton.heightAnchor.constraint(equalTo: container.heightAnchor),
            sidebarButton.widthAnchor.constraint(equalToConstant: theme.tabBarButtonSize + 4)
        ])

        duckAIChromeDividerInsetConstraint = dividerInset
        duckAIChromeDividerFullConstraint = dividerFull

        if let externalDuckAIStackView {
            externalDuckAIStackView.addArrangedSubview(container)
            externalDuckAIStackView.isHidden = false
        } else {
            let index = trailingButtonsStackView.arrangedSubviews.firstIndex(of: fireButton) ?? trailingButtonsStackView.arrangedSubviews.count
            trailingButtonsStackView.insertArrangedSubview(container, at: index)
            trailingButtonsStackView.setCustomSpacing(trailingButtonsStackView.spacing + Constants.duckAIControlSpacingBeforeFireButton, after: container)
        }

        duckAIChromeControlContainer = container
        duckAIChromeTitleButton = titleButton
        duckAIChromeSidebarButton = sidebarButton
        duckAIChromeDivider = divider

        aiChatButtonHoverCancellable = Publishers.Merge4(
            titleButton.publisher(for: \.isMouseOver),
            titleButton.publisher(for: \.isMouseDown),
            sidebarButton.publisher(for: \.isMouseOver),
            sidebarButton.publisher(for: \.isMouseDown)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.updateDuckAIChromeDividerState() }

        container.menu = duckAIChromeContextMenu

        updateDuckAIChromeSegmentedControlAppearance()
        applyDuckAIChromeButtonVisibility()
        updateDuckAIChromeSegmentedControlState()
    }

    /// True while the tab sidebar shows the tabs; the hidden tab bar skips tab updates and reloads when it comes back.
    private(set) var isHiddenForTabSidebar = false

    func setHiddenForTabSidebar(_ isHidden: Bool) {
        guard isHidden != isHiddenForTabSidebar else { return }
        isHiddenForTabSidebar = isHidden
        if isHidden {
            hideTabPreview()
        }
        view.isHidden = isHidden
        // A tab bar hidden from the start never appears, but still forwards web extension tab events.
        tabCollectionViewModel.delegate = self
        if isHidden {
            // Hiding stops the Duck.ai observers, and a hidden tab bar never runs its first apply; the moved controls need both.
            didPerformInitialChromeSidebarApply = true
            applyChromeSidebarFeatureFlagState(isEnabled: isChromeSidebarFeatureEnabled)
        } else {
            pinnedTabsCollectionView?.reloadData()
            tabCollectionViewModelDidMultipleChanges(tabCollectionViewModel)
        }
    }

    // MARK: - Trailing buttons

    /// Moves the Fire button and its neighbours to the end of `stack` and the Duck.ai controls to `duckAIStack`, or all back to the tab bar when `stack` is `nil`.
    func moveTrailingButtons(to stack: NSStackView?, duckAITo duckAIStack: NSStackView?) {
        let target = stack ?? rightSideStackView!
        guard target !== trailingButtonsStackView else { return }
        let wasHighlighted = ViewHighlighter.isViewHighlighted(fireButton)
        if wasHighlighted { stopFireButtonPulseAnimation() }
        defer { if wasHighlighted { startFireButtonPulseAnimation() } }
        let feedbackButton = feedbackBarButtonHostingController?.view
        let container = duckAIChromeControlContainer
        let movable: [NSView] = [feedbackButton, container, browserToolPermissionButton?.superview, fireButton].compactMap { $0 }
        let sources = [trailingButtonsStackView, externalDuckAIStackView].compactMap { $0 }
        let views = movable.filter { view in sources.contains { $0.arrangedSubviews.contains(view) } }
        for view in views {
            (view.superview as? NSStackView)?.removeArrangedSubview(view)
        }
        externalTrailingButtonsStackView = stack
        externalDuckAIStackView = stack == nil ? nil : duckAIStack
        for view in views {
            let destination = view === container ? (externalDuckAIStackView ?? target) : target
            destination.addArrangedSubview(view)
        }
        if let container {
            let spacing = target.spacing + Constants.duckAIControlSpacingBeforeFireButton
            if target.arrangedSubviews.contains(container) {
                target.setCustomSpacing(spacing, after: container)
            }
            if let feedbackButton, views.contains(feedbackButton) {
                target.setCustomSpacing(spacing, after: feedbackButton)
            }
        }
        reconcileTabBarRemoteMessageImpression()
    }

    // MARK: - Translate dot

    func updateTranslateDot() {
        guard let button = duckAIChromeTitleButton else { return }
        let prompts = NSApp.delegateTyped.aiChatBrowserToolsService.permissionPrompts
        let selectedTabID = tabCollectionViewModel.selectedTabViewModel?.tab.uuid
        let isVisible = isMenuButtonLayout && !button.isHiddenOrHasHiddenAncestor && view.window?.isMiniaturized == false && selectedTabID.map { prompts.showsTranslateDot(for: $0, in: tabCollectionViewModel) } == true
        button.isNotificationVisible = isVisible
        if isVisible, let selectedTabID {
            prompts.translateDotDidShow(for: selectedTabID)
        }
    }

    // MARK: - Duck.ai browser tool permission

    func showBrowserToolPermissionButton(icon: NSImage, title: String, action: @escaping (NSView) -> Void, shown: @escaping (NSView) -> Void) {
        dismissBrowserToolPermissionsPanel()
        cancelBrowserToolUseSlideOut()
        isShowingBrowserToolUse = false
        browserToolPermissionAction = action
        revealBrowserToolButton(icon: icon, hoverIcon: browserToolPermissionCloseIcon, title: title) { [weak self] button in
            self?.styleBrowserToolPermissionButton(button, filled: true)
            shown(button)
        }
    }

    func showBrowserToolUse(icon: NSImage, title: String) {
        dismissBrowserToolPermissionsPanel()
        cancelBrowserToolUseSlideOut()
        isShowingBrowserToolUse = true
        browserToolPermissionAction = nil
        revealBrowserToolButton(icon: icon, hoverIcon: nil, title: title) { [weak self] button in
            self?.styleBrowserToolPermissionButton(button, filled: false)
        }
    }

    func finishBrowserToolUse() {
        guard isShowingBrowserToolUse, browserToolUseSlideOut == nil,
              let button = browserToolPermissionButton, !button.isHidden else { return }
        pulseBrowserToolButton(button)
        let slideOut = DispatchWorkItem { [weak self] in
            self?.browserToolUseSlideOut = nil
            self?.slideOutBrowserToolButton()
        }
        browserToolUseSlideOut = slideOut
        DispatchQueue.main.asyncAfter(deadline: .now() + Constants.browserToolUseSlideOutDelay, execute: slideOut)
    }

    private func cancelBrowserToolUseSlideOut() {
        browserToolUseSlideOut?.cancel()
        browserToolUseSlideOut = nil
    }

    private func pulseBrowserToolButton(_ button: NSButton) {
        guard let layer = button.layer else { return }
        button.superview?.layer?.masksToBounds = false
        let center = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
        func scaled(_ scale: CGFloat) -> NSValue {
            let transform = CATransform3DScale(CATransform3DMakeTranslation(center.x, center.y, 0), scale, scale, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(transform, -center.x, -center.y, 0))
        }
        let pulse = CAKeyframeAnimation(keyPath: "transform")
        pulse.values = [scaled(1), scaled(Constants.browserToolUsePulseScale), scaled(1)]
        pulse.keyTimes = [0, 0.4, 1]
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        pulse.duration = Constants.browserToolUsePulseDuration
        layer.add(pulse, forKey: "pulse")
    }

    private func slideOutBrowserToolButton() {
        guard let button = browserToolPermissionButton, !button.isHidden else { return }
        button.superview?.layer?.masksToBounds = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Constants.browserToolUseSlideOutDuration
            context.allowsImplicitAnimation = true
            browserToolPermissionButtonWidth?.animator().constant = 0
            button.animator().alphaValue = 0
            trailingButtonsStackView.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self, weak button] in
            // A show during the slide brings the alpha back.
            guard let self, let button, isShowingBrowserToolUse, button.alphaValue == 0 else { return }
            isShowingBrowserToolUse = false
            button.isHidden = true
            applyDuckAIChromeButtonVisibility()
        })
    }

    private func revealBrowserToolButton(icon: NSImage, hoverIcon: NSImage?, title: String, revealed: @escaping (MouseOverButton) -> Void) {
        applyDuckAIChromeButtonVisibility()
        let button = browserToolPermissionButton ?? makeBrowserToolPermissionButton()
        icon.isTemplate = true
        browserToolPermissionIcon = icon
        browserToolPermissionHoverIcon = hoverIcon
        button.image = button.isMouseOver ? hoverIcon ?? icon : icon
        button.toolTip = title
        button.setAccessibilityTitle(title)
        guard button.isHidden || button.alphaValue == 0 || browserToolPermissionButtonWidth?.constant == 0 else {
            revealed(button)
            return
        }
        styleBrowserToolPermissionButton(button, filled: false)
        button.superview?.layer?.masksToBounds = true
        button.isHidden = false
        button.alphaValue = 0
        browserToolPermissionButtonWidth?.constant = 0
        trailingButtonsStackView.layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Constants.browserToolPermissionSlideDuration
            context.allowsImplicitAnimation = true
            browserToolPermissionButtonWidth?.animator().constant = theme.tabBarButtonSize - 2
            button.animator().alphaValue = 1
            trailingButtonsStackView.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak button] in
            guard let button, !button.isHidden else { return }
            revealed(button)
        })
    }

    func hideBrowserToolPermissionButton() {
        dismissBrowserToolPermissionsPanel()
        cancelBrowserToolUseSlideOut()
        browserToolPermissionAction = nil
        isShowingBrowserToolUse = false
        if let button = browserToolPermissionButton {
            button.layer?.removeAnimation(forKey: "pulse")
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                browserToolPermissionButtonWidth?.animator().constant = 0
                button.animator().alphaValue = 0
            }
            button.isHidden = true
        }
        applyDuckAIChromeButtonVisibility()
    }

    private func showBrowserToolPermissionsPanel() {
        // A waiting prompt or a running tool owns the button.
        guard browserToolPermissionAction == nil, !isShowingBrowserToolUse else {
            openBrowserToolPermissionsSettings()
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient
        let content = NSHostingController(rootView: BrowserToolPermissionsPanelView { [weak self] in
            self?.hideBrowserToolPermissionButton()
            self?.openBrowserToolPermissionsSettings()
        })
        popover.contentViewController = content
        popover.contentSize = content.view.fittingSize
        if #available(macOS 13.0, *) {
            // Resetting a row shrinks the panel.
            content.sizingOptions = .preferredContentSize
        }
        browserToolPermissionsPanel = popover
        browserToolPermissionsPanelClose = NotificationCenter.default.publisher(for: NSPopover.didCloseNotification, object: popover)
            .sink { [weak self] _ in self?.hideBrowserToolPermissionButton() }
        browserToolPermissionAction = { [weak self] _ in self?.hideBrowserToolPermissionButton() }
        revealBrowserToolButton(icon: DesignSystemImages.Glyphs.Size16.options, hoverIcon: browserToolPermissionCloseIcon,
                                title: UserText.browserToolPanelClose) { [weak self, weak popover] button in
            guard let self, let popover, popover === browserToolPermissionsPanel, !popover.isShown else { return }
            styleBrowserToolPermissionButton(button, filled: true)
            popover.show(positionedBelow: button.bounds.insetFromLineOfDeath(flipped: button.isFlipped), in: button)
        }
    }

    private func dismissBrowserToolPermissionsPanel() {
        guard let popover = browserToolPermissionsPanel else { return }
        browserToolPermissionsPanel = nil
        browserToolPermissionsPanelClose = nil
        popover.close()
    }

    private func openBrowserToolPermissionsSettings() {
        (parent as? MainViewController)?.openSettings(at: .browserToolPermissions)
    }

    private func makeBrowserToolPermissionButton() -> MouseOverButton {
        let size = theme.tabBarButtonSize - 4
        let slot = NSView(frame: .zero)
        slot.translatesAutoresizingMaskIntoConstraints = false
        slot.wantsLayer = true
        slot.layer?.masksToBounds = true

        let button = MouseOverButton(frame: .zero)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(browserToolPermissionButtonAction(_:))
        button.setAccessibilityIdentifier("TabBarViewController.browserToolPermissionButton")
        button.isHidden = true
        slot.addSubview(button)

        let width = slot.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            width,
            slot.heightAnchor.constraint(equalToConstant: theme.tabBarButtonSize),
            button.widthAnchor.constraint(equalToConstant: size),
            button.heightAnchor.constraint(equalToConstant: size),
            button.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            button.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
        ])

        if let contentStack = duckAIChromeTitleButton?.superview as? NSStackView {
            contentStack.addArrangedSubview(slot)
        } else {
            let index = trailingButtonsStackView.arrangedSubviews.firstIndex(of: fireButton) ?? trailingButtonsStackView.arrangedSubviews.count
            trailingButtonsStackView.insertArrangedSubview(slot, at: index)
        }

        browserToolPermissionHover = button.publisher(for: \.isMouseOver)
            .sink { [weak self, weak button] isMouseOver in
                guard let self, let button else { return }
                button.image = isMouseOver ? browserToolPermissionHoverIcon ?? browserToolPermissionIcon : browserToolPermissionIcon
            }

        browserToolPermissionButton = button
        browserToolPermissionButtonWidth = width
        return button
    }

    private func styleBrowserToolPermissionButton(_ button: MouseOverButton, filled: Bool) {
        isBrowserToolPermissionButtonFilled = filled
        let palette = theme.palette
        button.setCornerRadius(theme.toolbarButtonsCornerRadius - 2)
        guard let layer = button.layer else { return }
        // Own layer: MouseOverButton's background layer would cover the glyph.
        // Plain `cgColor` may resolve the other appearance's shade.
        var fill: CGColor?
        var border: CGColor?
        NSAppearance.withAppAppearance {
            fill = (filled ? palette.accentPrimary : .clear).cgColor
            border = palette.accentPrimary.cgColor
        }
        if layer.backgroundColor != fill {
            let fade = CABasicAnimation(keyPath: "backgroundColor")
            fade.fromValue = layer.backgroundColor
            fade.duration = Constants.browserToolPermissionSlideDuration
            layer.add(fade, forKey: "backgroundColor")
        }
        layer.backgroundColor = fill
        layer.borderColor = border
        layer.borderWidth = filled ? 0 : 1.5
        let tint = filled ? palette.accentContentPrimary : palette.accentPrimary
        button.normalTintColor = tint
        button.mouseOverTintColor = tint
        button.mouseDownTintColor = tint
    }

    @objc private func browserToolPermissionButtonAction(_ sender: NSButton) {
        browserToolPermissionAction?(sender)
    }

    private func applyDuckAIChromeButtonVisibility() {
        applyDuckAIChromeUserButtonVisibility()
        guard let container = duckAIChromeControlContainer, let titleButton = duckAIChromeTitleButton else { return }
        let showsForTools = (browserToolPermissionAction != nil || isShowingBrowserToolUse) && container.isHidden
        titleButton.isEnabled = !showsForTools
        titleButton.alphaValue = showsForTools ? 0.4 : 1
        guard showsForTools else { return }
        container.isHidden = false
        container.menu = nil
        titleButton.isHidden = false
        duckAIChromeSidebarButton?.isHidden = true
        duckAIChromeDivider?.isHidden = true
        titleButton.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        container.backgroundColor = theme.colorsProvider.buttonMouseOverColor
    }

    private func applyDuckAIChromeUserButtonVisibility() {
        guard let container = duckAIChromeControlContainer,
              let titleButton = duckAIChromeTitleButton,
              let sidebarButton = duckAIChromeSidebarButton,
              let divider = duckAIChromeDivider else { return }

        guard aiChatMenuConfig.shouldDisplayAnyAIChatFeature else {
            disableDuckAIChromeContextMenuOnTabBar()
            container.menu = nil
            titleButton.isHidden = true
            sidebarButton.isHidden = true
            divider.isHidden = true
            container.isHidden = true
            return
        }

        enableDuckAIChromeContextMenuOnTabBar()
        container.menu = duckAIChromeContextMenu

        // Menu-button layout: a single "Ask Duck.ai" pill; the sidebar sub-button and divider never render.
        if isMenuButtonLayout {
            // Runs at most once, here rather than at launch because the layout can flip on a config
            // fetch. Reading the flag straight after picks up the migrated value, so there's no flicker.
            duckAIChromeButtonsVisibilityManager.migrateVisibilityForMenuButtonLayoutIfNeeded()
            let duckAIHidden = duckAIChromeButtonsVisibilityManager.isHidden(.duckAI)
            titleButton.isHidden = duckAIHidden
            sidebarButton.isHidden = true
            divider.isHidden = true
            container.isHidden = duckAIHidden
            titleButton.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            container.backgroundColor = theme.colorsProvider.buttonMouseOverColor
            return
        }

        let duckAIHidden = duckAIChromeButtonsVisibilityManager.isHidden(.duckAI)
        let sidebarHidden = duckAIChromeButtonsVisibilityManager.isHidden(.sidebar)

        titleButton.isHidden = duckAIHidden
        sidebarButton.isHidden = sidebarHidden
        divider.isHidden = duckAIHidden || sidebarHidden
        container.isHidden = duckAIHidden && sidebarHidden

        if !duckAIHidden && !sidebarHidden {
            titleButton.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            sidebarButton.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            container.backgroundColor = theme.colorsProvider.buttonMouseOverColor
        } else if !duckAIHidden {
            titleButton.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            container.backgroundColor = theme.colorsProvider.buttonMouseOverColor
        } else if !sidebarHidden {
            sidebarButton.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            container.backgroundColor = .clear
        }
    }

    func refreshDuckAIChromeButtonsVisibility() {
        applyDuckAIChromeButtonVisibility()
        updateDuckAIChromeSegmentedControlState()
    }

    private func subscribeToDuckAIChromeButtonsVisibilityChanges() {
        duckAIChromeButtonsVisibilityCancellable = NotificationCenter.default.publisher(for: .duckAIChromeButtonsVisibilityChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshDuckAIChromeButtonsVisibility()
            }
    }

    private func updateDuckAIChromeSegmentedControlAppearance() {
        guard let duckAIChromeControlContainer, let duckAIChromeTitleButton, let duckAIChromeSidebarButton else { return }

        let colorsProvider = theme.colorsProvider
        let cornerRadius = theme.toolbarButtonsCornerRadius
        duckAIChromeControlContainer.backgroundColor = colorsProvider.buttonMouseOverColor
        duckAIChromeControlContainer.cornerRadius = cornerRadius
        duckAIChromeControlContainer.borderColor = nil
        duckAIChromeControlContainer.borderWidth = 0

        let titleFont = NSFont.systemFont(ofSize: 13)
        if isMenuButtonLayout {
            // "Ask Duck.ai" button with the AI-Chat glyph, tinted to match the title text; click opens the menu.
            let icon = DesignSystemImages.Glyphs.Size16.aiChat
            icon.isTemplate = true
            duckAIChromeTitleButton.image = icon
            duckAIChromeTitleButton.imagePosition = .imageLeading
            duckAIChromeTitleButton.imageHugsTitle = true
            duckAIChromeTitleButton.normalTintColor = colorsProvider.textPrimaryColor
            duckAIChromeTitleButton.mouseOverTintColor = colorsProvider.textPrimaryColor
            duckAIChromeTitleButton.mouseDownTintColor = colorsProvider.textPrimaryColor
            // Leading space widens the icon↔label gap (imageHugsTitle otherwise sits them flush).
            duckAIChromeTitleButton.attributedTitle = NSAttributedString(string: " " + UserText.askAIChatButtonTitle, attributes: [
                .foregroundColor: colorsProvider.textPrimaryColor,
                .font: titleFont
            ])
            duckAIChromeTitleButton.toolTip = UserText.askAIChatButtonTitle
            duckAIChromeTitleButton.setAccessibilityTitle(UserText.askAIChatButtonTitle)
            duckAIChromeTitleButton.sendAction(on: [.leftMouseDown, .otherMouseUp])
            duckAIChromeTitleButton.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        } else {
            duckAIChromeTitleButton.image = nil
            duckAIChromeTitleButton.imagePosition = .noImage
            duckAIChromeTitleButton.attributedTitle = NSAttributedString(string: UserText.aiChatTitle, attributes: [
                .foregroundColor: colorsProvider.textPrimaryColor,
                .font: titleFont
            ])
            duckAIChromeTitleButton.toolTip = UserText.aiChatOpenNewTabButton
            duckAIChromeTitleButton.setAccessibilityTitle(UserText.aiChatOpenNewTabButton)
            duckAIChromeTitleButton.sendAction(on: .leftMouseDown)
            duckAIChromeTitleButton.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        }
        duckAIChromeTitleButton.backgroundColor = .clear
        duckAIChromeTitleButton.mouseOverColor = colorsProvider.buttonMouseDownColor
        duckAIChromeTitleButton.mouseDownColor = colorsProvider.buttonMouseDownPressedColor
        duckAIChromeTitleButton.setCornerRadius(cornerRadius)
        duckAIChromeTitleButton.horizontalPadding = 16

        duckAIChromeSidebarButton.backgroundColor = .clear
        duckAIChromeSidebarButton.mouseOverColor = colorsProvider.buttonMouseDownColor
        duckAIChromeSidebarButton.mouseDownColor = colorsProvider.buttonMouseDownPressedColor
        duckAIChromeSidebarButton.normalTintColor = colorsProvider.iconsColor
        duckAIChromeSidebarButton.mouseOverTintColor = colorsProvider.iconsColor
        duckAIChromeSidebarButton.mouseDownTintColor = colorsProvider.iconsColor
        duckAIChromeSidebarButton.setCornerRadius(theme.toolbarButtonsCornerRadius)
        duckAIChromeSidebarButton.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        applyDuckAIChromeButtonVisibility()
        updateDuckAIChromeDividerState()
        updateTranslateDot()
    }

    private func updateDuckAIChromeDividerState() {
        let isInteractionEnabled = duckAIChromeTitleButton?.isEnabled == true &&
            duckAIChromeSidebarButton?.isEnabled == true
        let isInteracting = isInteractionEnabled && (
            duckAIChromeTitleButton?.isMouseOver == true ||
                            duckAIChromeTitleButton?.isMouseDown == true ||
                            duckAIChromeSidebarButton?.isMouseOver == true ||
                            duckAIChromeSidebarButton?.isMouseDown == true
        )
        let showFullHeight = isInteracting || currentAIChatPresentationMode != .hidden

        // Always deactivate the outgoing constraint before activating the incoming one so that
        // both height constraints on the divider are never simultaneously active.
        if showFullHeight {
            duckAIChromeDividerInsetConstraint?.setActive(false)
            duckAIChromeDividerFullConstraint?.setActive(true)
        } else {
            duckAIChromeDividerFullConstraint?.setActive(false)
            duckAIChromeDividerInsetConstraint?.setActive(true)
        }

        let colorsProvider = theme.colorsProvider
        duckAIChromeDivider?.backgroundColor = showFullHeight ?
            colorsProvider.separatorActiveColor : colorsProvider.separatorColor
    }

    private func removeDuckAIChromeSegmentedControl() {
        guard let duckAIChromeControlContainer else { return }
        (duckAIChromeControlContainer.superview as? NSStackView)?.removeArrangedSubview(duckAIChromeControlContainer)
        duckAIChromeControlContainer.removeFromSuperview()
        externalDuckAIStackView?.isHidden = true
        disableDuckAIChromeContextMenuOnTabBar()
        self.duckAIChromeControlContainer = nil
        self.duckAIChromeTitleButton = nil
        self.duckAIChromeSidebarButton = nil
        self.duckAIChromeDivider = nil
        browserToolPermissionButton = nil
        browserToolPermissionButtonWidth = nil
        browserToolPermissionHover = nil
        cancelBrowserToolUseSlideOut()
        isShowingBrowserToolUse = false
        self.aiChatButtonHoverCancellable = nil
        self.duckAIChromeDividerInsetConstraint = nil
        self.duckAIChromeDividerFullConstraint = nil
    }

    private func enableDuckAIChromeContextMenuOnTabBar() {
        view.menu = duckAIChromeContextMenu
        visualEffectBackgroundView.menu = duckAIChromeContextMenu
        backgroundColorView.menu = duckAIChromeContextMenu
        scrollView.menu = duckAIChromeContextMenu
        collectionView.menu = duckAIChromeContextMenu
        pinnedTabsContainerView.menu = duckAIChromeContextMenu
        pinnedTabsCollectionView?.menu = duckAIChromeContextMenu
        rightSideStackView.menu = duckAIChromeContextMenu
    }

    private func disableDuckAIChromeContextMenuOnTabBar() {
        view.menu = nil
        visualEffectBackgroundView.menu = nil
        backgroundColorView.menu = nil
        scrollView.menu = nil
        collectionView.menu = nil
        pinnedTabsContainerView.menu = nil
        pinnedTabsCollectionView?.menu = nil
        rightSideStackView.menu = nil
    }

    private func subscribeToChromeSidebarFeatureFlag() {
        aiChatChromeSidebarFeatureFlagCancellable = featureFlagger.updatesPublisher
            .map { [weak self] in
                self?.isChromeSidebarFeatureEnabled ?? false
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isEnabled in
                self?.applyChromeSidebarFeatureFlagState(isEnabled: isEnabled)
            }
    }

    /// Re-applies the layout on any feature-flag change so toggling `aiChatChromeMenuButton` switches
    /// between the pill and the split button live.
    private func subscribeToDuckAIChromeLayoutChanges() {
        duckAIChromeLayoutCancellable = featureFlagger.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyDuckAIChromeLayoutIfNeeded()
            }
    }

    private func applyDuckAIChromeLayoutIfNeeded() {
        guard duckAIChromeControlContainer != nil else { return }
        updateDuckAIChromeSegmentedControlAppearance()
        applyDuckAIChromeButtonVisibility()
        updateDuckAIChromeSegmentedControlState()
    }

    private func applyChromeSidebarFeatureFlagState(isEnabled: Bool) {
        if isEnabled {
            setupDuckAIChromeSegmentedControl()
            enableChromeSidebarObservers()
            subscribeToAIChatSidebarChanges()
            subscribeToAIChatMenuConfigChanges()
            updateDuckAIChromeSegmentedControlState()
            return
        }

        disableChromeSidebarObservers()
        aiChatSidebarPresenceCancellable = nil
        aiChatFloatingStateCancellable = nil
        aiChatMenuConfigCancellable = nil
        removeDuckAIChromeSegmentedControl()
    }

    private func subscribeToAIChatSidebarChanges() {
        aiChatSidebarPresenceCancellable = aiChatCoordinator?.sidebarPresenceDidChangePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateDuckAIChromeSegmentedControlState()
                self?.updateTranslateDot()
            }
        aiChatFloatingStateCancellable = aiChatCoordinator?.chatFloatingStateDidChangePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateDuckAIChromeSegmentedControlState()
            }
    }

    private func subscribeToAIChatMenuConfigChanges() {
        aiChatMenuConfigCancellable = aiChatMenuConfig.valuesChangedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshDuckAIChromeButtonsVisibility()
            }
    }

    private func enableChromeSidebarObservers() {
        guard selectedTabViewModelCancellable == nil else { return }
        subscribeToSelectedTabViewModel()
    }

    private func disableChromeSidebarObservers() {
        selectedTabViewModelCancellable = nil
        tabContentCancellable = nil
    }

    private func canToggleDuckAISidebar(for tab: Tab) -> Bool {
        if isChromeSidebarFeatureEnabled {
            return true
        }

        let tabID = tab.uuid
        let isSidebarOpen = aiChatCoordinator?.isSidebarOpen(for: tabID) ?? false
        let isChatFloating = aiChatCoordinator?.isChatFloating(for: tabID) ?? false

        var canToggleSidebar = false
        if isSidebarOpen || isChatFloating {
            canToggleSidebar = true
        } else if aiChatMenuConfig.shouldOpenAIChatInSidebar, case .url = tab.content {
            canToggleSidebar = true
        }

        return canToggleSidebar
    }

    private func duckAISidebarIcon(for mode: AIChatPresentationMode) -> NSImage? {
        switch mode {
        case .floating: return NSImage(named: Constants.duckAISidebarDetachedImageName)
        case .sidebar:  return NSImage(named: Constants.duckAISidebarCloseImageName)
        case .hidden:   return NSImage(named: Constants.duckAISidebarOpenImageName)
        }
    }

    private var isDuckAIChromeButtonsEnabled: Bool {
        guard let tab = tabCollectionViewModel.selectedTabViewModel?.tab else { return false }
        return tab.content != .onboarding && !isInteractionPrevented
    }

    private func updateDuckAIChromeSegmentedControlState() {
        guard let duckAIChromeTitleButton, let duckAIChromeSidebarButton else { return }

        // Menu-button layout: the pill is a plain menu trigger with no sidebar-state styling.
        if isMenuButtonLayout {
            duckAIChromeTitleButton.isEnabled = isDuckAIChromeButtonsEnabled
            return
        }

        guard let tab = tabCollectionViewModel.selectedTabViewModel?.tab,
              isDuckAIChromeButtonsEnabled else {
            currentAIChatPresentationMode = .hidden
            duckAIChromeTitleButton.isEnabled = false
            duckAIChromeSidebarButton.isEnabled = false
            duckAIChromeSidebarButton.state = .off
            duckAIChromeSidebarButton.image = duckAISidebarIcon(for: .hidden)
            duckAIChromeSidebarButton.backgroundColor = .clear
            duckAIChromeSidebarButton.toolTip = UserText.aiChatOpenSidebarButton
            duckAIChromeSidebarButton.setAccessibilityTitle(UserText.aiChatOpenSidebarButton)
            updateDuckAIChromeDividerState()
            return
        }

        let presentationMode: AIChatPresentationMode
        if aiChatCoordinator?.isChatFloating(for: tab.uuid) == true {
            presentationMode = .floating
        } else if aiChatCoordinator?.isSidebarOpen(for: tab.uuid) == true {
            presentationMode = .sidebar
        } else {
            presentationMode = .hidden
        }
        currentAIChatPresentationMode = presentationMode

        let canToggleSidebar = canToggleDuckAISidebar(for: tab)
        let tooltip: String
        switch presentationMode {
        case .floating: tooltip = UserText.aiChatShowButton
        case .sidebar:  tooltip = UserText.aiChatCloseSidebarButton
        case .hidden:   tooltip = UserText.aiChatOpenSidebarButton
        }
        duckAIChromeTitleButton.isEnabled = true
        duckAIChromeSidebarButton.image = duckAISidebarIcon(for: presentationMode)
        duckAIChromeSidebarButton.backgroundColor = presentationMode != .hidden ? theme.colorsProvider.buttonMouseDownColor : .clear
        duckAIChromeSidebarButton.isEnabled = canToggleSidebar
        duckAIChromeSidebarButton.toolTip = tooltip
        duckAIChromeSidebarButton.setAccessibilityTitle(tooltip)
        duckAIChromeSidebarButton.state = presentationMode != .hidden ? .on : .off
        updateDuckAIChromeDividerState()
    }

    @objc private func duckAITitlebarButtonAction(_ sender: NSButton) {
        // Menu-button layout: left-click opens the dropdown; middle-click and ⌘-click skip it and start a
        // new chat right away, preserving the one-click access the split button used to offer.
        if isMenuButtonLayout {
            if let gesture = AIChatMenuButtonPixelFirer.NewChatGesture(clickEventType: NSApp.currentEvent?.type,
                                                                       isCommandPressed: NSApp.isCommandPressed) {
                openNewDuckAIChatTabFromMenuButton(via: gesture)
            } else {
                presentDuckAIMenuButtonMenu(from: sender)
            }
            return
        }

        if let mainViewController = parent as? MainViewController {
            PixelKit.fire(AIChatPixel.aiChatTabbarButtonClicked, frequency: .dailyAndStandard)
            mainViewController.openNewDuckAIChatTab()
            return
        }

        Logger.general.error("TabBarViewController: Failed to find MainViewController to open Duck.ai")
    }

    // MARK: - Duck.ai menu button (single-pill layout)

    private func presentDuckAIMenuButtonMenu(from sender: NSButton) {
        let sidebarEntry = AIChatMenuButtonSidebarEntry(isChatPresented: isDuckAIChatPresented,
                                                        isPageAttachable: isCurrentPageAttachableForAIChat)
        duckAIMenuSidebarEntry = sidebarEntry
        let menu = makeDuckAIMenuButtonMenu(sidebarEntry: sidebarEntry)
        // Right-align: anchor the menu's top-right corner to the button's bottom-right.
        let origin = NSPoint(x: sender.bounds.width - menu.size.width, y: sender.bounds.height + 4)
        duckAIMenuButtonPixelFirer.fireMenuShown(sidebarEntry: sidebarEntry)
        duckAIMenuContext = makeDuckAIMenuContext()
        if let tabID = tabCollectionViewModel.selectedTabViewModel?.tab.uuid {
            NSApp.delegateTyped.aiChatBrowserToolsService.permissionPrompts.translateMenuWillOpen(for: tabID, dotShowing: duckAIChromeTitleButton?.isNotificationVisible == true)
        }
        if !menu.popUp(positioning: nil, at: origin, in: sender) {
            fireDuckAIMenuOutcome(.none)
        }
    }

    private func makeDuckAIMenuContext() -> AIChatMenuButtonContext {
        guard let tab = tabCollectionViewModel.selectedTabViewModel?.tab else {
            return AIChatMenuButtonContext(pageType: .other, chatState: .none)
        }
        let chatState: AIChatMenuButtonContext.ChatState
        if aiChatCoordinator?.isSidebarOpen(for: tab.uuid) == true {
            chatState = .sidebarOpen
        } else if aiChatCoordinator?.isChatFloating(for: tab.uuid) == true {
            chatState = .floating
        } else if aiChatCoordinator?.hasHiddenChat(for: tab.uuid) == true {
            chatState = .hidden
        } else {
            chatState = .none
        }
        return AIChatMenuButtonContext(pageType: .init(tab.content), chatState: chatState)
    }

    private func fireDuckAIMenuOutcome(_ choice: AIChatMenuButtonChoice) {
        guard let duckAIMenuContext else { return }
        self.duckAIMenuContext = nil
        duckAIMenuButtonPixelFirer.fireMenuOutcome(choice, context: duckAIMenuContext)
    }

    private func subscribeToNativeChats() {
        guard !isFireWindow else { return }
        (nativeStorageHandler as? DuckAiNativeChatsObserving)?.chatsPublisher()
            .map { !$0.isEmpty }
            .replaceError(with: true)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasChats in
                self?.isChatsMenuItemEnabled = hasChats
            }
            .store(in: &cancellables)
    }

    /// The pill's dropdown, rebuilt per press so the sidebar item's title/icon reflect the current
    /// tab and chat state.
    private func makeDuckAIMenuButtonMenu(sidebarEntry: AIChatMenuButtonSidebarEntry) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let newChatItem = NSMenuItem(title: UserText.aiChatMenuNewChat, action: #selector(duckAIMenuNewChatAction), keyEquivalent: "")
        newChatItem.target = self
        newChatItem.withImage(DesignSystemImages.Glyphs.Size12.compose, visibleOnMacOS27: true)
        // Display-only: mirror the main menu's ⌥⌘N (handling lives on the main-menu item).
        newChatItem.keyEquivalent = "n"
        newChatItem.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(newChatItem)

        let sidebarItem = NSMenuItem(title: "", action: #selector(duckAIMenuSidebarAction), keyEquivalent: "")
        sidebarItem.target = self
        switch sidebarEntry {
        case .askAboutPage:
            sidebarItem.title = UserText.aiChatMenuAskAboutPage
            sidebarItem.withImage(Self.openSidebarMenuIcon(), visibleOnMacOS27: true)
        case .openSidebar:
            sidebarItem.title = UserText.aiChatMenuOpenSidebar
            sidebarItem.withImage(Self.openSidebarMenuIcon(), visibleOnMacOS27: true)
        case .closeSidebar:
            sidebarItem.title = UserText.aiChatMenuCloseSidebar
            sidebarItem.withImage(Self.closeSidebarMenuIcon(), visibleOnMacOS27: true)
        }
        // Display-only: mirror the main menu's ⌥⌘L. This transient popup doesn't register the shortcut
        // globally (the main-menu item owns handling); it just shows the glyph for discoverability.
        sidebarItem.keyEquivalent = "l"
        sidebarItem.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(sidebarItem)

        let browserTools = NSApp.delegateTyped.aiChatBrowserToolsService
        if let tabID = tabCollectionViewModel.selectedTabViewModel?.tab.uuid,
           browserTools.permissionPrompts.showsTranslateItem(for: tabID, in: tabCollectionViewModel) {
            let translateItem = NSMenuItem(title: UserText.aiChatMenuTranslateAndSummarize, action: #selector(duckAIMenuTranslateAction), keyEquivalent: "")
            translateItem.target = self
            // The tab the menu was built for, even if a tool prompt selects another one while it is open.
            translateItem.representedObject = tabID
            translateItem.withImage(DesignSystemImages.Glyphs.Size16.translateAi, visibleOnMacOS27: true)
            menu.addItem(translateItem)
        }

        menu.addItem(.separator())

        let chatsItem = NSMenuItem(title: UserText.actionChats, action: #selector(duckAIMenuChatsAction), keyEquivalent: "")
        chatsItem.target = self
        chatsItem.isEnabled = Self.chatsMenuItemIsEnabled(
            inFireWindow: isFireWindow,
            nativeStorageHandler: nativeStorageHandler,
            observedRegularWindowValue: isChatsMenuItemEnabled
        )
        chatsItem.withImage(Self.contextMenuIcon(DesignSystemImages.Glyphs.Size24.chats), visibleOnMacOS27: true)
        menu.addItem(chatsItem)

        // Only once a browser tool has left its default.
        let enabledToolNames = Set(browserTools.catalog.enabledTools.map(\.name))
        if browserTools.permissions.storedDecisions.keys.contains(where: enabledToolNames.contains) {
            menu.addItem(.separator())

            let permissionsItem = NSMenuItem(title: UserText.browserToolSettingsTitle, action: #selector(duckAIMenuBrowserPermissionsAction), keyEquivalent: "")
            permissionsItem.target = self
            permissionsItem.withImage(Self.contextMenuIcon(DesignSystemImages.Glyphs.Size24.options), visibleOnMacOS27: true)
            menu.addItem(permissionsItem)
        }

        return menu
    }

    static func chatsMenuItemIsEnabled(
        inFireWindow isFireWindow: Bool,
        nativeStorageHandler: DuckAiNativeStorageHandling?,
        observedRegularWindowValue: Bool
    ) -> Bool {
        guard isFireWindow else { return observedRegularWindowValue }
        // Only a confirmed empty store disables Chats; unavailable storage must not block navigation.
        guard let nativeStorageHandler,
              let chats = try? nativeStorageHandler.getAllChats() else { return true }
        return !chats.isEmpty
    }

    /// The two-part control's "open sidebar" icon, copied and sized for a menu item. Copying avoids
    /// mutating the shared asset instance still used by the split button when the menu-button flag is off.
    static func openSidebarMenuIcon() -> NSImage {
        menuIcon(named: Constants.duckAISidebarOpenImageName)
    }

    /// The two-part control's "close sidebar" icon, copied and sized for a menu item.
    static func closeSidebarMenuIcon() -> NSImage {
        menuIcon(named: Constants.duckAISidebarCloseImageName)
    }

    private static func menuIcon(named name: NSImage.Name) -> NSImage {
        let named = NSImage(named: name)
        guard let icon = named?.copy() as? NSImage else { return named ?? NSImage() }
        icon.size = NSSize(width: 12, height: 12)
        return icon
    }

    /// Copies a glyph (avoids mutating the shared asset) and sizes it for the context menu. Both items
    /// use their 24pt variants resized to 16 so they share the same design grid and render at a
    /// consistent visual size.
    static func contextMenuIcon(_ image: NSImage) -> NSImage {
        guard let icon = image.copy() as? NSImage else { return image }
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    /// Whether a Duck.ai chat is currently presented for the selected tab (docked sidebar or floating).
    var isDuckAIChatPresented: Bool {
        guard let tab = tabCollectionViewModel.selectedTabViewModel?.tab else { return false }
        return aiChatCoordinator?.isSidebarOpen(for: tab.uuid) == true || aiChatCoordinator?.isChatFloating(for: tab.uuid) == true
    }

    @objc private func duckAIMenuNewChatAction() {
        fireDuckAIMenuOutcome(.newChat)
        openNewDuckAIChatTabFromMenuButton(via: .menuItem)
    }

    private func openNewDuckAIChatTabFromMenuButton(via gesture: AIChatMenuButtonPixelFirer.NewChatGesture) {
        duckAIMenuButtonPixelFirer.fireNewChat(via: gesture)
        guard let mainViewController = parent as? MainViewController else {
            Logger.general.error("TabBarViewController: Failed to find MainViewController to open Duck.ai")
            return
        }
        mainViewController.openNewDuckAIChatTab()
    }

    @objc private func duckAIMenuTranslateAction(_ sender: NSMenuItem) {
        duckAIMenuContext = nil
        guard let tabID = sender.representedObject as? TabIdentifier else { return }
        NSApp.delegateTyped.aiChatBrowserToolsService.permissionPrompts.translate(tabID: tabID, in: tabCollectionViewModel)
    }

    @objc private func duckAIMenuBrowserPermissionsAction() {
        showBrowserToolPermissionsPanel()
    }

    @objc private func duckAIMenuChatsAction() {
        fireDuckAIMenuOutcome(.chats)
        PixelKit.fire(AIChatPixel.aiChatChatsTitleBarMenu, frequency: .dailyAndStandard)
        guard let mainViewController = parent as? MainViewController else {
            Logger.general.error("TabBarViewController: Failed to find MainViewController to open Duck.ai")
            return
        }
        mainViewController.openDuckAIChatHistory()
    }

    /// Closes an open chat (sidebar or floating), otherwise opens the sidebar with the current page
    /// attached. Takes no sender: UI tests find the item by this selector's name.
    @objc private func duckAIMenuSidebarAction() {
        guard let duckAIMenuSidebarEntry else {
            assertionFailure("The Duck.ai menu's sidebar item was picked before the menu resolved its entry")
            return
        }
        fireDuckAIMenuOutcome(AIChatMenuButtonChoice(duckAIMenuSidebarEntry))
        switch duckAIMenuSidebarEntry.action {
        case .close:
            closeDuckAIChat()
        case .open(let sidebarOpenSource):
            openDuckAISidebarWithPageAttachment(sidebarOpenSource: sidebarOpenSource)
        }
    }

    /// Closes the current tab's Duck.ai chat, whether docked in the sidebar or in a floating window.
    func closeDuckAIChat() {
        guard let tab = tabCollectionViewModel.selectedTabViewModel?.tab else { return }
        let tabID = tab.uuid
        // Mirror the split button and the open path: report the docked-sidebar close. Floating-window
        // closes are reported separately by the coordinator (aiChatSidebarFloatingClosed).
        if aiChatCoordinator?.isSidebarOpen(for: tabID) == true {
            PixelKit.fire(AIChatPixel.aiChatSidebarClosed(source: .tabbarButton), frequency: .dailyAndStandard)
        }
        aiChatCoordinator?.closeChat(for: tabID, withAnimation: true)
        updateDuckAIChromeSegmentedControlState()
    }

    /// Opens the sidebar and force-attaches the current page regardless of the auto-send preference.
    func openDuckAISidebarWithPageAttachment(conversationSource: AIChatConversationSource = .askAboutPage,
                                             sidebarOpenSource: AIChatSidebarOpenSource = .askAboutPage) {
        guard let tab = tabCollectionViewModel.selectedTabViewModel?.tab else { return }
        let tabID = tab.uuid

        if aiChatCoordinator?.isChatFloating(for: tabID) == true {
            aiChatCoordinator?.focusFloatingWindow(for: tabID)
        } else {
            if aiChatCoordinator?.isSidebarOpen(for: tabID) == false {
                PixelKit.fire(
                    AIChatPixel.aiChatSidebarOpened(
                        source: sidebarOpenSource,
                        shouldAutomaticallySendPageContext: aiChatMenuConfig.shouldAutomaticallySendPageContextTelemetryValue,
                        minutesSinceSidebarHidden: aiChatCoordinator?.sidebarHiddenAt(for: tabID)?.minutesSinceNow()
                    ),
                    frequency: .dailyAndStandard
                )
                NSApp.delegateTyped.aiChatConversationSourceHandler.setData(conversationSource)
            }
            aiChatCoordinator?.revealChat()
        }

        tab.pageContext?.requestPageContextAttachment()
        updateDuckAIChromeSegmentedControlState()
    }

    @objc private func duckAIChromeSidebarButtonAction(_ sender: NSButton) {
        guard let tab = tabCollectionViewModel.selectedTabViewModel?.tab else {
            return
        }

        let tabID = tab.uuid
        let isChatFloating = aiChatCoordinator?.isChatFloating(for: tabID) ?? false
        let canToggleSidebar = canToggleDuckAISidebar(for: tab)

        if isChatFloating {
            aiChatCoordinator?.focusFloatingWindow(for: tabID)
        } else if canToggleSidebar {
            let isSidebarOpen = aiChatCoordinator?.isSidebarOpen(for: tabID) ?? false
            if isSidebarOpen {
                PixelKit.fire(AIChatPixel.aiChatSidebarClosed(source: .tabbarButton), frequency: .dailyAndStandard)
            } else {
                PixelKit.fire(
                    AIChatPixel.aiChatSidebarOpened(
                        source: .tabbarButton,
                        shouldAutomaticallySendPageContext: aiChatMenuConfig.shouldAutomaticallySendPageContextTelemetryValue,
                        minutesSinceSidebarHidden: aiChatCoordinator?.sidebarHiddenAt(for: tabID)?.minutesSinceNow()
                    ),
                    frequency: .dailyAndStandard
                )
                NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.tabBarSidebar)
            }
            aiChatCoordinator?.toggleSidebar()
        } else {
            updateDuckAIChromeSegmentedControlState()
            return
        }

        updateDuckAIChromeSegmentedControlState()
    }

    @objc private func hideDuckAITitleButtonAction() {
        duckAIChromeButtonsVisibilityManager.setHidden(true, for: .duckAI)
    }

    @objc private func showDuckAITitleButtonAction() {
        duckAIChromeButtonsVisibilityManager.setHidden(false, for: .duckAI)
    }

    @objc private func hideDuckAISidebarButtonAction() {
        duckAIChromeButtonsVisibilityManager.setHidden(true, for: .sidebar)
    }

    @objc private func showDuckAISidebarButtonAction() {
        duckAIChromeButtonsVisibilityManager.setHidden(false, for: .sidebar)
    }

    @objc private func openAISettingsAction() {
        NSApp.delegateTyped.windowControllersManager.showPreferencesTab(withSelectedPane: .aiChat)
    }

    private func setupScrollButtons() {
        leftScrollButton.setCornerRadius(theme.addressBarStyleProvider.addressBarButtonsCornerRadius)
        leftScrollButtonWidth.constant = theme.tabBarButtonSize
        leftScrollButtonHeight.constant = theme.tabBarButtonSize

        rightScrollButton.setCornerRadius(theme.addressBarStyleProvider.addressBarButtonsCornerRadius)

        rightScrollButtonWidth.constant = theme.tabBarButtonSize
        rightScrollButtonHeight.constant = theme.tabBarButtonSize
    }

    private func setupScrollInsets() {
        collectionView.horizontalScrollInset = theme.tabStyleProvider.shouldShowSShapedTab ? TabBarViewItem.horizontalInset : 0
    }

    private func setupTabsContainersHeight() {
        scrollViewHeightConstraint.constant = theme.tabStyleProvider.tabsScrollViewHeight
        pinnedTabsContainerHeightConstraint.constant = theme.tabStyleProvider.pinnedTabsContainerViewHeight
    }

    private func setupAsBurnerWindowIfNeeded() {
        guard tabCollectionViewModel.isBurner,
              !tabCollectionViewModel.isPopup else { return }

        fireButton.isAnimationEnabled = false
        fireButton.backgroundColor = NSColor(designSystemColor: .accentFireGlowPrimary)
        fireButton.mouseOverColor = NSColor(designSystemColor: .accentFireGlowSecondary)
        fireButton.mouseDownColor = NSColor(designSystemColor: .accentFireGlowSecondary)
        fireButton.normalTintColor = NSColor(designSystemColor: .accentFirePrimary)
        fireButton.mouseDownTintColor = NSColor(designSystemColor: .accentFireSecondary)
        fireButton.mouseOverTintColor = NSColor(designSystemColor: .accentFireSecondary)
    }

    private func setupAccessibility() {
        // Set up Accessibility structure:
        // AXWindow (MainWindow)
        // ↪ AXGroup “Tab Bar” (TabBarView)
        //   ↪ AXScrollView (TabBarViewController.CollectionView.ScrollView)
        //     ↪ AXTabGroup (TabBarViewController.CollectionView)
        //       ↪ AXRadioButton (TabBarViewItem)
        //         ↪ AXImage (TabBarViewItem.favicon)
        //         ↪ AXStaticText (TabBarViewItem.title)
        //         ↪ AXButton (TabBarViewItem.closeButton)
        //         ↪ AXButton (TabBarViewItem.muteButton)
        //         ↪ AXButton (TabBarViewItem.crashButton)
        //      ↪ …
        //      ↪ AXButton “Open a new tab” (NewTabButton)
        //     ↪ AXTabGroup “Pinned Tabs” (PinnedTabsView)
        //      ↪ AXButton …

        scrollView.setAccessibilityIdentifier("TabBarViewController.CollectionView.ScrollView")

        collectionView.setAccessibilityIdentifier("TabBarViewController.CollectionView")
        collectionView.setAccessibilityRole(.tabGroup) // set role to AXTabGroup
        collectionView.setAccessibilitySubrole(nil)
        collectionView.setAccessibilityTitle("Tabs")

        pinnedTabsCollectionView?.setAccessibilityIdentifier("PinnedTabsView")
        pinnedTabsCollectionView?.setAccessibilityRole(.tabGroup)
        pinnedTabsCollectionView?.setAccessibilitySubrole(nil)
        pinnedTabsCollectionView?.setAccessibilityTitle("Pinned Tabs")

        addTabButton.cell?.setAccessibilityParent(collectionView)

        leftScrollButton.setAccessibilityIdentifier("TabBarViewController.leftScrollButton")
        leftScrollButton.setAccessibilityTitle("Scroll left")

        rightScrollButton.setAccessibilityIdentifier("TabBarViewController.rightScrollButton")
        rightScrollButton.setAccessibilityTitle("Scroll right")
    }

    // MARK: - Pinned Tabs

    private func setupPinnedTabsView() {
        layoutPinnedTabsCollectionView()
        subscribeToPinnedTabsCollection()

        pinnedTabsWindowDraggingView.isHidden = true

        pinnedTabsCollectionView?.dataSource = self
        pinnedTabsCollectionView?.delegate = self
    }

    private func layoutPinnedTabsCollectionView() {
        guard let pinnedTabsCollectionView else { return }

        pinnedTabsCollectionView.translatesAutoresizingMaskIntoConstraints = false
        pinnedTabsContainerView.addSubview(pinnedTabsCollectionView)

        NSLayoutConstraint.activate([
            pinnedTabsCollectionView.leadingAnchor.constraint(equalTo: pinnedTabsContainerView.leadingAnchor),
            pinnedTabsCollectionView.topAnchor.constraint(lessThanOrEqualTo: pinnedTabsContainerView.topAnchor),
            pinnedTabsCollectionView.bottomAnchor.constraint(equalTo: pinnedTabsContainerView.bottomAnchor),
            pinnedTabsCollectionView.trailingAnchor.constraint(equalTo: pinnedTabsContainerView.trailingAnchor)
        ])
    }

    private func subscribeToPinnedTabsCollection() {
        pinnedTabsCollectionCancellable = tabCollectionViewModel.pinnedTabsCollection?.$tabs
            .removeDuplicates()
            .asVoid()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.pinnedTabsCollectionView?.reloadData()
            }
    }

    // MARK: - Actions

    @objc func addButtonAction(_ sender: NSButton) {
        cookiePopupsBlockedPromoDelegate?.dismissDueToNewTabBeingShown()
        tabCollectionViewModel.insertOrAppendNewTab()
    }

    @objc func rightScrollButtonAction(_ sender: NSButton) {
        collectionView.scrollToEnd()
    }

    @objc func leftScrollButtonAction(_ sender: NSButton) {
        collectionView.scrollToBeginning()
    }

    private func reloadSelection() {
        let isPinnedTab = tabCollectionViewModel.selectionIndex?.isPinnedTab == true

        let collectionView: TabBarCollectionView? = isPinnedTab ? pinnedTabsCollectionView : self.collectionView

        bringSelectedTabCollectionToFront()

        guard let collectionView else {
            return
        }

        defer {
            refreshPinnedTabsLastSeparator()
        }

        guard collectionView.selectionIndexPaths.first?.item != tabCollectionViewModel.selectionIndex?.item else {
            collectionView.updateItemsLeftToSelectedItems()
            return
        }

        guard let selectionIndex = tabCollectionViewModel.selectionIndex else {
            Logger.general.error("TabBarViewController: Selection index is nil")
            return
        }

        clearSelection()

        let newSelectionIndexPath = IndexPath(item: selectionIndex.item)
        if tabMode == .divided {
            invalidateLayoutIfNeeded(for: collectionView)
            collectionView.animator().selectItems(at: [newSelectionIndexPath], scrollPosition: .centeredHorizontally)
        } else {
            collectionView.selectItems(at: [newSelectionIndexPath], scrollPosition: .centeredHorizontally)
            collectionView.scrollToSelected()
        }
    }

    private func invalidateLayoutIfNeeded(for collectionView: TabBarCollectionView) {
        guard selectionNeedsLayoutInvalidation else {
            return
        }

        collectionView.invalidateLayout()
        selectionNeedsLayoutInvalidation = false
    }

    private func refreshPinnedTabsLastSeparator() {
        guard let pinnedTabsCollectionView else {
            return
        }

        pinnedTabsCollectionView.setLastItemSeparatorHidden(shouldHideLastPinnedSeparator)
    }

    private var shouldHideLastPinnedSeparator: Bool {
        let isTabModeDivided = tabMode == .divided
        let isFirstUnpinnedTabSelected = tabCollectionViewModel.selectionIndex == .unpinned(.zero)

        return isTabModeDivided && isFirstUnpinnedTabSelected
    }

    private func bringSelectedTabCollectionToFront() {
        if tabCollectionViewModel.selectionIndex?.isPinnedTab == true {
            view.addSubview(pinnedTabsContainerView, positioned: .above, relativeTo: scrollView)
        } else {
            view.addSubview(scrollView, positioned: .above, relativeTo: pinnedTabsContainerView)
        }
    }

    private func clearSelection(animated: Bool = false) {
        collectionView.clearSelection(animated: animated)
        pinnedTabsCollectionView?.clearSelection(animated: animated)
    }

    private func selectTab(with event: NSEvent) {
        let locationInWindow = event.locationInWindow

        if let indexPath = collectionView.indexPathForItemAtMouseLocation(locationInWindow) {
            // When clicking a tab in an inactive window, the selection change bypasses
            // the normal layout update path, so we flag for an explicit layout invalidation.
            selectionNeedsLayoutInvalidation = true
            tabCollectionViewModel.select(at: .unpinned(indexPath.item))
            return
        }

        if let indexPath = pinnedTabsCollectionView?.indexPathForItemAtMouseLocation(locationInWindow) {
            tabCollectionViewModel.select(at: .pinned(indexPath.item))
        }
    }

    // MARK: - Window Dragging, Floating Add Button

    private var totalTabWidth: CGFloat {
        let selectedWidth = currentTabWidth(selected: true)
        let restOfTabsWidth = CGFloat(max(collectionView.numberOfItems(inSection: 0) - 1, 0)) * currentTabWidth()
        return selectedWidth + restOfTabsWidth
    }

    private func updateEmptyTabArea() {
        let totalTabWidth = self.totalTabWidth
        let plusButtonWidth: CGFloat = 44

        // Window dragging
        let leadingSpace = min(totalTabWidth + plusButtonWidth, scrollView.frame.size.width)
        windowDraggingViewLeadingConstraint.constant = leadingSpace
    }

    private var multiSelectedTabIDs: Set<TabIdentifier> = [] {
        didSet {
            for item in collectionView.visibleItems() {
                guard let item = item as? TabBarViewItem else { continue }
                item.isMultiSelected = isMultiSelected(item)
            }
        }
    }

    private var tabIDsDraggedAlong: Set<TabIdentifier> = [] {
        didSet {
            for item in collectionView.visibleItems() {
                guard let item = item as? TabBarViewItem else { continue }
                item.isDraggedAlong = isDraggedAlong(item)
            }
        }
    }

    private func isDraggedAlong(_ item: TabBarViewItem) -> Bool {
        item.tabViewModel.map { tabIDsDraggedAlong.contains($0.uuid) } ?? false
    }

    private func isMultiSelected(_ item: TabBarViewItem) -> Bool {
        item.tabViewModel.map { multiSelectedTabIDs.contains($0.uuid) } ?? false
    }

    private func setupMultiSelection() {
        guard let collectionView = collectionView else { return }
        collectionView.shouldChangeMultiSelection = { [weak self] indexPath, event in
            self?.shouldChangeMultiSelection(forMouseDownAt: indexPath.item, modifierFlags: event.modifierFlags) ?? false
        }
        collectionView.changeMultiSelection = { [weak self] indexPath, event, isDragging in
            self?.changeMultiSelection(withClickAt: indexPath.item, isRange: event.modifierFlags.contains(.shift), isDragging: isDragging)
        }
        collectionView.didClickItem = { [weak self] in
            guard let self, collapsesMultiSelectionOnMouseUp else { return }
            multiSelectedTabIDs = []
        }
        collectionView.didMoveDrag = { [weak self] session, screenPoint in
            self?.updateGroupDragImage(in: session, at: screenPoint)
        }

        multiSelectionCancellable = Publishers.Merge3(tabCollectionViewModel.$selectionIndex.map { _ in },
                                                      tabCollectionViewModel.tabCollection.$tabs.map { _ in },
                                                      featureFlagger.updatesPublisher)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.reconcileMultiSelection()
            }
    }

    private func reconcileMultiSelection() {
        guard !multiSelectedTabIDs.isEmpty else { return }
        let reconciled = Self.reconciledMultiSelection(multiSelectedTabIDs,
                                                       tabIDs: tabCollectionViewModel.tabCollection.tabs.map(\.uuid),
                                                       activeTabID: tabCollectionViewModel.selectedTabViewModel?.uuid,
                                                       isFeatureOn: featureFlagger.isFeatureOn(.tabMultiSelection))
        if reconciled != multiSelectedTabIDs {
            multiSelectedTabIDs = reconciled
        }
    }

    static func reconciledMultiSelection(_ selection: Set<TabIdentifier>, tabIDs: [TabIdentifier], activeTabID: TabIdentifier?, isFeatureOn: Bool) -> Set<TabIdentifier> {
        let remaining = selection.intersection(tabIDs)
        guard isFeatureOn, remaining.count > 1, let activeTabID, remaining.contains(activeTabID) else { return [] }
        return remaining
    }

    private func shouldChangeMultiSelection(forMouseDownAt index: Int, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        collapsesMultiSelectionOnMouseUp = false
        guard let clickedID = tabCollectionViewModel.tabCollection.tabs[safe: index]?.uuid else { return false }

        if featureFlagger.isFeatureOn(.tabMultiSelection),
           !modifierFlags.isDisjoint(with: [.command, .shift]),
           tabCollectionViewModel.selectionIndex?.isUnpinnedTab == true {
            return true
        }

        if !multiSelectedTabIDs.contains(clickedID) {
            multiSelectedTabIDs = []
        }
        collapsesMultiSelectionOnMouseUp = true
        return false
    }

    private func changeMultiSelection(withClickAt index: Int, isRange: Bool, isDragging: Bool) {
        let tabs = tabCollectionViewModel.tabCollection.tabs
        guard case .unpinned(let activeIndex) = tabCollectionViewModel.selectionIndex,
              let activeID = tabs[safe: activeIndex]?.uuid,
              let clickedID = tabs[safe: index]?.uuid else { return }
        hideTabPreview()

        var selection = multiSelectedTabIDs
        if isDragging, selection.contains(clickedID) {
            return
        } else if isRange {
            selection = Set(tabs[min(activeIndex, index)...max(activeIndex, index)].map(\.uuid))
        } else if clickedID != activeID {
            selection.formSymmetricDifference([clickedID])
            selection.insert(activeID)
        }
        multiSelectedTabIDs = selection.count > 1 ? selection : []
    }

    private func groupedTabIDs(forDraggingTabAt index: TabIndex) -> [TabIdentifier] {
        let tabs = tabCollectionViewModel.tabCollection.tabs
        guard featureFlagger.isFeatureOn(.tabMultiSelection),
              case .unpinned(let item) = index,
              let draggedID = tabs[safe: item]?.uuid,
              multiSelectedTabIDs.contains(draggedID) else { return [] }
        let ids = tabs.map(\.uuid).filter(multiSelectedTabIDs.contains)
        return ids.count > 1 ? ids : []
    }

    private struct GroupDragImage {
        let tab: [NSDraggingImageComponent]
        let preview: [NSDraggingImageComponent]
        var showsPreview = false
    }

    private enum GroupDragMetrics {
        static let cardWidth: CGFloat = 176
        static let maxCardHeight: CGFloat = 120
        static let cornerRadius: CGFloat = 8
        static let badgeHeight: CGFloat = 22
        static let badgePadding: CGFloat = 7
        static let badgeOverhang: CGFloat = 8
        static let faviconSize: CGFloat = 16
        static let padding: CGFloat = 12
        static let pointerInset: CGFloat = 16
    }

    private func showGroup(_ ids: [TabIdentifier], in session: NSDraggingSession, draggedFrom indexPath: IndexPath, at screenPoint: NSPoint) {
        guard let draggedItem = collectionView.item(at: indexPath),
              let window = view.window,
              let draggedTab = tabCollectionViewModel.tabBarViewModel(at: .unpinned(indexPath.item)) else { return }

        tabIDsDraggedAlong = Set(ids).subtracting([draggedTab.uuid])

        let badge = groupDragBadge(tabCount: ids.count)
        let card = groupDragPreview(for: draggedTab)
        let pointer = draggedItem.view.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        let cardFrame = NSRect(x: pointer.x - card.size.width / 2,
                               y: pointer.y + GroupDragMetrics.pointerInset - card.size.height,
                               width: card.size.width,
                               height: card.size.height)

        func component(_ key: NSDraggingItem.ImageComponentKey, _ image: NSImage, in frame: NSRect) -> NSDraggingImageComponent {
            let component = NSDraggingImageComponent(key: key)
            component.contents = image
            component.frame = frame
            return component
        }
        func badgeComponent(on frame: NSRect) -> NSDraggingImageComponent {
            let origin = NSPoint(x: frame.maxX + GroupDragMetrics.badgeOverhang - badge.size.width,
                                 y: frame.maxY + GroupDragMetrics.badgeOverhang - badge.size.height)
            return component(.label, badge, in: NSRect(origin: origin, size: badge.size))
        }

        session.enumerateDraggingItems(options: [], for: collectionView, classes: [NSPasteboardItem.self], searchOptions: [:]) { [weak self] item, _, _ in
            let image = GroupDragImage(tab: (item.imageComponents ?? []) + [badgeComponent(on: draggedItem.view.bounds)],
                                       preview: [component(.icon, card, in: cardFrame), badgeComponent(on: cardFrame)])
            item.imageComponentsProvider = { image.tab }
            self?.groupDragImage = image
        }
    }

    private func updateGroupDragImage(in session: NSDraggingSession, at screenPoint: NSPoint) {
        guard var image = groupDragImage else { return }
        let showsPreview = !Self.isOverTabBar(screenPoint)
        guard showsPreview != image.showsPreview else { return }
        image.showsPreview = showsPreview
        groupDragImage = image

        session.enumerateDraggingItems(options: [], for: collectionView, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            item.imageComponentsProvider = { showsPreview ? image.preview : image.tab }
        }
    }

    private static func isOverTabBar(_ screenPoint: NSPoint) -> Bool {
        let frontmost = NSApp.orderedWindows.first { $0.windowController is MainWindowController && $0.frame.contains(screenPoint) }
        guard let window = frontmost,
              let tabBarView = (window.windowController as? MainWindowController)?.mainViewController.tabBarViewController.view,
              tabBarView.window === window else { return false }
        return window.convertToScreen(tabBarView.convert(tabBarView.bounds, to: nil)).contains(screenPoint)
    }

    private func groupDragBadge(tabCount: Int) -> NSImage {
        let count = "\(tabCount)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let countSize = count.size(withAttributes: attributes)
        let height = GroupDragMetrics.badgeHeight
        let size = NSSize(width: max(height, countSize.width + 2 * GroupDragMetrics.badgePadding), height: height)
        return NSImage(size: size, flipped: false) { rect in
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()
            count.draw(at: NSPoint(x: rect.midX - countSize.width / 2, y: rect.midY - countSize.height / 2), withAttributes: attributes)
            return true
        }
    }

    private func groupDragPreview(for tab: TabBarViewModel) -> NSImage {
        typealias Metrics = GroupDragMetrics
        let previewable = tab as? Previewable
        let snapshot = previewable?.shouldShowPreview == true ? previewable?.snapshot.flatMap { $0.size.width > 0 && $0.size.height > 0 ? $0 : nil } : nil
        let title = tab.title as NSString
        let favicon = tab.favicon
        let backgroundColor = theme.palette.surfaceTertiary
        let borderColor = theme.palette.surfaceDecorationPrimary
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byTruncatingTail
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: theme.palette.textPrimary,
            .paragraphStyle: paragraphStyle
        ]
        let appearance = view.effectiveAppearance

        let snapshotScale = snapshot.map { Metrics.cardWidth / $0.size.width } ?? 1
        let cardHeight = min(Metrics.maxCardHeight, snapshot.map { $0.size.height * snapshotScale } ?? Metrics.maxCardHeight)
        let card = NSRect(x: 0, y: 0, width: Metrics.cardWidth, height: cardHeight)

        return NSImage(size: card.size, flipped: false) { _ in
            appearance.performAsCurrentDrawingAppearance {
                let shape = NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5), xRadius: Metrics.cornerRadius, yRadius: Metrics.cornerRadius)
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                backgroundColor.setFill()
                card.fill()
                if let snapshot {
                    let visibleHeight = card.height / snapshotScale
                    snapshot.draw(in: card,
                                  from: NSRect(x: 0, y: snapshot.size.height - visibleHeight, width: snapshot.size.width, height: visibleHeight),
                                  operation: .sourceOver,
                                  fraction: 1)
                } else {
                    var titleRect = card.insetBy(dx: Metrics.padding, dy: 0)
                    if let favicon {
                        favicon.draw(in: NSRect(x: titleRect.minX, y: card.midY - Metrics.faviconSize / 2, width: Metrics.faviconSize, height: Metrics.faviconSize))
                        titleRect.origin.x += Metrics.faviconSize + Metrics.padding / 2
                        titleRect.size.width -= Metrics.faviconSize + Metrics.padding / 2
                    }
                    let titleHeight = title.size(withAttributes: titleAttributes).height
                    title.draw(in: NSRect(x: titleRect.minX, y: card.midY - titleHeight / 2, width: titleRect.width, height: titleHeight), withAttributes: titleAttributes)
                }
                NSGraphicsContext.restoreGraphicsState()
                borderColor.setStroke()
                shape.stroke()
            }
            return true
        }
    }

    private func isWholeWindow(_ ids: [TabIdentifier]) -> Bool {
        let hasPinnedTabs = tabCollectionViewModel.pinnedTabsCollection?.tabs.isEmpty == false
        return !hasPinnedTabs && ids.count >= tabCollectionViewModel.tabCollection.tabs.count
    }

    private func opensNewWindow(droppedAt screenPoint: NSPoint) -> Bool {
        guard let frame = view.window?.convertToScreen(view.convert(view.bounds, to: nil)) else { return false }
        return TabDrop.opensNewWindow(droppedAt: screenPoint, outside: frame, pastEdges: [.maxY])
    }

    private func gatherGroupIfItStaysInWindow(droppedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let sourceUnit = tabDragAndDropManager.sourceUnit,
              sourceUnit.tabCollectionViewModel === tabCollectionViewModel,
              !sourceUnit.groupedTabIDs.isEmpty else { return }

        let isDroppedInBar = operation == .private && tabDragAndDropManager.destinationUnit?.tabCollectionViewModel === tabCollectionViewModel
        let leavesWindow: Bool
        if tabCollectionViewModel.isBurner {
            leavesWindow = false
        } else if operation == .private {
            leavesWindow = !isDroppedInBar
        } else {
            leavesWindow = opensNewWindow(droppedAt: screenPoint) && !isWholeWindow(sourceUnit.groupedTabIDs)
        }
        guard !leavesWindow, isDroppedInBar || sourceUnit.index != dragStartIndex else { return }

        collectionView.visibleItems().forEach { ($0 as? TabBarViewItem)?.endHover() }
        tabDragAndDropManager.gatherGroupedTabs()
    }

    private func moveToNewWindow(groupedTabIDs ids: [TabIdentifier], draggedIndex: Int, droppingPoint: NSPoint) {
        guard !isWholeWindow(ids) else {
            if let window = view.window, !window.styleMask.contains(.fullScreen) {
                window.setFrameOrigin(NSPoint(x: window.frame.minX + droppingPoint.x - dragStartPoint.x,
                                              y: window.frame.minY + droppingPoint.y - dragStartPoint.y))
            }
            return
        }
        guard let draggedID = tabCollectionViewModel.tabCollection.tabs[safe: draggedIndex]?.uuid else { return }
        tabCollectionViewModel.selectNearestTab(notIn: ids)
        guard let newWindow = moveToNewWindow(unpinnedIndex: draggedIndex, droppingPoint: droppingPoint, burner: tabCollectionViewModel.isBurner),
              let newViewModel = (newWindow.windowController as? MainWindowController)?.mainViewController.tabCollectionViewModel,
              let position = ids.firstIndex(of: draggedID) else { return }

        tabCollectionViewModel.moveTabs(withIDs: Array(ids[..<position]), to: newViewModel, at: 0)
        tabCollectionViewModel.moveTabs(withIDs: Array(ids[(position + 1)...]), to: newViewModel, at: position + 1)
        newViewModel.select(at: .unpinned(position))
    }

    // MARK: - Drag and Drop

    private func moveItemIfNeeded(to newIndex: TabIndex) {
        let tabCollection = newIndex.isPinnedTab ? tabCollectionViewModel.pinnedTabsCollection : tabCollectionViewModel.tabCollection
        guard let tabCollection,
              tabDragAndDropManager.sourceUnit?.tabCollectionViewModel === tabCollectionViewModel,
              tabCollection.tabs.indices.contains(newIndex.item),
              let sourceUnit = tabDragAndDropManager.sourceUnit,
              case let oldIndex = sourceUnit.index,
              oldIndex != newIndex else { return }

        tabCollectionViewModel.moveTab(at: oldIndex, to: newIndex)
        tabDragAndDropManager.setSource(tabCollectionViewModel: tabCollectionViewModel, index: newIndex, groupedTabIDs: sourceUnit.groupedTabIDs)
    }

    @discardableResult
    func moveToNewWindow(unpinnedIndex: Int, droppingPoint: NSPoint? = nil, burner: Bool) -> NSWindow? {
        let sourceTab: TabIndex = .unpinned(unpinnedIndex)
        guard tabCollectionViewModel.canMoveTabToNewWindow(tabIndex: sourceTab) else {
            return nil
        }

        guard let tab = tabCollectionViewModel.materialize(at: sourceTab) else {
            assertionFailure("TabBarViewController: Failed to get tab")
            return nil
        }

        guard let oldWebExtensionIndex = tabCollectionViewModel.webExtensionIndex(for: sourceTab) else { return nil }

        // The tab moves to a new window; it isn't closed and reopened.
        var newWindow: NSWindow?
        TabCollectionViewModel.withWebExtensionTabLifecycleEventsSuppressed {
            tabCollectionViewModel.remove(at: sourceTab, published: false)
            newWindow = WindowsManager.openNewWindow(with: tab, droppingPoint: droppingPoint)
        }
        tabCollectionViewModel.notifyWebExtensionTabMoved(tab, from: oldWebExtensionIndex)
        return newWindow
    }

    // MARK: - Touch Drag

    private func setupTouchDragHandlers() {
        touchDragHandlers = [collectionView, pinnedTabsCollectionView]
            .compactMap { $0 }
            .map { TabBarTouchDragHandler(collectionView: $0) }
    }

    // MARK: - Mouse Monitor

    private func addMouseMonitors() {
        mouseDownCancellable = NSEvent.addLocalCancellableMonitor(forEventsMatching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return self.mouseDown(with: event)
        }
    }

    func mouseDown(with event: NSEvent) -> NSEvent? {
        if event.window === view.window,
           view.window?.isMainWindow == false {

            selectTab(with: event)
        }

        return event
    }

    // MARK: - Tab Width

    enum TabMode: Equatable {
        case divided
        case overflow
    }

    private var frozenLayout = false
    /// Selection an in-flight insert is about to apply. `sizeForItemAt` runs synchronously
    /// from `insertItems(at:)`, before the view model publishes the new `selectionIndex`, so
    /// it consults this to size the inserted tab as selected and the outgoing one as not.
    private var incomingSelectionIndex: TabIndex?
    @Published private var tabMode = TabMode.divided

    private func updateTabMode(for numberOfItems: Int? = nil, updateLayout: Bool? = nil) {
        let items = CGFloat(numberOfItems ?? self.layoutNumberOfItems())
        let footerWidth = footerCurrentWidthDimension
        let tabsWidth = scrollView.bounds.width

        var requiredWidth: CGFloat

        if theme.tabStyleProvider.shouldShowSShapedTab {
            requiredWidth = max(0, (items - 1)) * TabBarViewItem.Width.minimum + TabBarViewItem.Width.minimumSelected + footerWidth
        } else {
            requiredWidth = max(0, (items - 1)) * TabBarViewItem.Width.minimum + TabBarViewItem.Width.minimumSelected
        }

        let newMode: TabMode
        if requiredWidth < tabsWidth {
            newMode = .divided
        } else {
            newMode = .overflow
        }

        guard self.tabMode != newMode else { return }
        self.tabMode = newMode
        if updateLayout ?? !self.frozenLayout {
            self.updateLayout()
        }
    }

    private func updateLayout() {
        scrollView.updateScrollElasticity(with: tabMode)
        displayScrollButtons()
        updateEmptyTabArea()
        collectionView.invalidateLayout()
        frozenLayout = false
    }

    private var cachedLayoutNumberOfItems: Int?
    private func layoutNumberOfItems(removedIndex: Int? = nil) -> Int {
        let actualNumber = collectionView.numberOfItems(inSection: 0)

        guard let numberOfItems = self.cachedLayoutNumberOfItems,
              // skip updating number of items when closing not last Tab
              actualNumber > 0 && numberOfItems > actualNumber,
              tabMode == .divided,
              isMouseLocationInsideBounds
        else {
            self.cachedLayoutNumberOfItems = actualNumber
            return actualNumber
        }

        return numberOfItems
    }

    private func currentTabWidth(selected: Bool = false, removedIndex: Int? = nil) -> CGFloat {
        let numberOfItems = CGFloat(self.layoutNumberOfItems(removedIndex: removedIndex))
        guard numberOfItems > 0 else {
            return 0
        }

        let tabsWidth = scrollView.bounds.width - footerCurrentWidthDimension
        let minimumWidth = selected ? TabBarViewItem.Width.minimumSelected : TabBarViewItem.Width.minimum

        if tabMode == .divided {
            var dividedWidth = tabsWidth / numberOfItems
            // If tabs are shorter than minimumSelected, then the selected tab takes more space
            if dividedWidth < TabBarViewItem.Width.minimumSelected {
                dividedWidth = (tabsWidth - TabBarViewItem.Width.minimumSelected) / (numberOfItems - 1)
            }
            return floor(min(TabBarViewItem.Width.maximum, max(minimumWidth, dividedWidth)))
        } else {
            return minimumWidth
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)

        guard shouldDisplayTabPreviews else {
            if tabPreviewWindowController.isPresented {
                hideTabPreview(allowQuickRedisplay: true)
            }
            return
        }

        // show Tab Preview when mouse was moved over a tab when the Tab Preview was hidden before
        guard !tabPreviewWindowController.isPresented else {
            return
        }

        let locationInWindow = event.locationInWindow
        guard let tabBarViewItem = collectionView.tabBarItemAtMouseLocation(locationInWindow) ?? pinnedTabsCollectionView?.tabBarItemAtMouseLocation(locationInWindow) else {
            return
        }

        showTabPreview(for: tabBarViewItem)
    }

    override func mouseExited(with event: NSEvent) {
        // did mouse really exit or is it an event generated by a subview and called via the responder chain?
        guard !isMouseLocationInsideBounds else { return }

        self.hideTabPreview(allowQuickRedisplay: true)

        // unfreeze "frozen layout" on mouse exit
        // we‘re keeping tab width unchanged when closing the tabs when the cursor is inside the tab bar
        guard cachedLayoutNumberOfItems != collectionView.numberOfItems(inSection: 0) || frozenLayout else { return }

        cachedLayoutNumberOfItems = nil
        let shouldScroll = collectionView.isAtEndScrollPosition
        collectionView.animator().performBatchUpdates {
            if shouldScroll {
                collectionView.animator().scroll(CGPoint(x: scrollView.contentView.bounds.origin.x, y: 0))
            }
        } completionHandler: { [weak self] _ in
            guard let self else { return }
            self.updateLayout()
            self.enableScrollButtons()
        }
    }

    // MARK: - Scroll Buttons

    private func observeToScrollNotifications() {
        scrollView.contentView.postsBoundsChangedNotifications = true

        NotificationCenter.default.addObserver(self, selector: #selector(scrollViewContentRectDidChange(_:)), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(scrollViewContentRectDidChange(_:)), name: NSView.frameDidChangeNotification, object: collectionView)
        previousScrollViewWidth = scrollView.bounds.size.width
        NotificationCenter.default.addObserver(self, selector: #selector(scrollViewFrameDidChange(_:)), name: NSView.frameDidChangeNotification, object: scrollView)
    }

    @objc private func scrollViewContentRectDidChange(_ notification: Notification) {
        enableScrollButtons()
        hideTabPreview(allowQuickRedisplay: true)
    }

    @objc private func scrollViewFrameDidChange(_ notification: Notification) {
        adjustScrollPositionOnResize()
        enableScrollButtons()
        hideTabPreview(allowQuickRedisplay: true)
    }

    private func enableScrollButtons() {
        rightScrollButton.isEnabled = !collectionView.isAtEndScrollPosition
        leftScrollButton.isEnabled = !collectionView.isAtStartScrollPosition
        refreshScrollShadowsVisibility()
    }

    private func displayScrollButtons() {
        let scrollViewsAreHidden = tabMode == .divided
        rightScrollButton.isHidden = scrollViewsAreHidden
        leftScrollButton.isHidden = scrollViewsAreHidden
        addTabButton.isHidden = scrollViewsAreHidden

        refreshScrollShadowsVisibility()
        adjustStandardTabPosition()
    }

    private func refreshScrollShadowsVisibility() {
        let isOverflowing = tabMode == .overflow
        leftShadowImageView.isHidden = !isOverflowing || collectionView.isAtStartScrollPosition
        rightShadowImageView.isHidden = !isOverflowing || collectionView.isAtEndScrollPosition
    }

    private func adjustStandardTabPosition() {
        /// When we need to show the s-shaped tabs, given that the pinned tabs view is moved 12 points to the left
        /// we need to do the same with the left side scroll view (when on overflow), if not the pinned tabs container
        /// will overlap the arrow button.
        let shouldShowSShapedTabs = theme.tabStyleProvider.shouldShowSShapedTab
        let isLeftScrollButtonVisible = !leftScrollButton.isHidden

        if shouldShowSShapedTabs && !isLeftScrollButtonVisible {
            leftSideStackLeadingConstraint.constant = -12
        } else {
            leftSideStackLeadingConstraint.constant = 0
        }
    }

    /// Adjust the right edge scroll position to keep Selected Tab visible when resizing (or bring it into view expanding the right edge when it‘s behind the edge)
    private func adjustScrollPositionOnResize() {
        let newWidth = scrollView.bounds.size.width
        let resizeAmount = newWidth - previousScrollViewWidth
        previousScrollViewWidth = newWidth

        guard resizeAmount != 0,
              let selectedIndexPath = collectionView.selectionIndexPaths.first,
              collectionView.isIndexPathValid(selectedIndexPath),
              let layoutAttributes = collectionView.layoutAttributesForItem(at: selectedIndexPath) else { return }

        let visibleRect = collectionView.visibleRect
        let selectedItemFrame = layoutAttributes.frame

        let isExpanding = resizeAmount > 0

        let selectedItemLeft = selectedItemFrame.minX
        let selectedItemRight = selectedItemFrame.maxX
        let visibleLeft = visibleRect.minX
        let visibleRight = visibleRect.maxX
        let currentOriginX = scrollView.documentVisibleRect.origin.x

        // CONTRACTING: if selected item is beyond the right edge, preserve right edge
        if !isExpanding && selectedItemRight > visibleRight {
            let newOriginX = currentOriginX + abs(resizeAmount)
            collectionView.scroll(NSPoint(x: newOriginX, y: 0))

        // EXPANDING: if selected item is beyond the left edge, preserve right edge
        } else if isExpanding && selectedItemLeft < visibleLeft {
            let newOriginX = max(0, currentOriginX - abs(resizeAmount))
            collectionView.scroll(NSPoint(x: newOriginX, y: 0))
        }
    }

    private func setupAddTabButton() {
        addTabButton.delegate = self
        addTabButton.registerForDraggedTypes([.string])
        addTabButton.target = self
        addTabButton.action = #selector(addButtonAction(_:))
        addTabButton.setCornerRadius(theme.addressBarStyleProvider.addressBarButtonsCornerRadius)
        addTabButtonWidth.constant = theme.tabBarButtonSize
        addTabButtonHeight.constant = theme.tabBarButtonSize
        addTabButton.toolTip = UserText.newTabTooltip
        addTabButton.setAccessibilityIdentifier("NewTabButton")
        addTabButton.setAccessibilityTitle(UserText.newTabTooltip)
    }

    private func subscribeToTabModeChanges() {
        $tabMode
            .receive(on: DispatchQueue.main)
            .sink(receiveValue: { [weak self] _ in
            self?.displayScrollButtons()
        })
        .store(in: &cancellables)
    }

    // MARK: - Tab Preview

    private var _tabPreviewWindowController: TabPreviewWindowController?
    /// The tab the preview is shown or scheduled for: only its `mouseExited` hides the preview
    private weak var tabPreviewTabBarViewItem: TabBarViewItem?
    private var tabPreviewWindowController: TabPreviewWindowController {
        if let tabPreviewWindowController = _tabPreviewWindowController {
            return tabPreviewWindowController
        }
        let tabPreviewWindowController = TabPreviewWindowController(isAccessibilityEnabled: featureFlagger.isFeatureOn(.tabHoverAccessibilityForUITests))
        _tabPreviewWindowController = tabPreviewWindowController
        return tabPreviewWindowController
    }

    private func subscribeToChildWindows() {
        guard let window = view.window else {
            assert([.unitTests, .integrationTests].contains(AppVersion.runType), "No window set at the moment of subscription")
            return
        }
        // hide Tab Preview when a non-Tab Preview child window is shown (Suggestions, Bookmarks etc…)
        window.publisher(for: \.childWindows)
            .debounce(for: 0.05, scheduler: DispatchQueue.main)
            .sink { [weak self] childWindows in
                guard let self, let childWindows, childWindows.contains(where: {
                    !(
                        $0.windowController is TabPreviewWindowController
                        || $0 is HoveredLinkTooltipWindow
                        || $0 === self.view.window?.titlebarView?.window // fullscreen titlebar owning window
                    )
                }) else { return }

                hideTabPreview()
            }
            .store(in: &cancellables)
    }

    private func showTabPreview(for tabBarViewItem: TabBarViewItem) {
        tabPreviewTabBarViewItem = tabBarViewItem
        let isPinned = tabBarViewItem.tabViewModel?.isPinned == true
        let collectionView = isPinned ? pinnedTabsCollectionView : self.collectionView

        // don‘t show tab previews when a child window is shown (Suggestions, Bookmarks etc…)
        guard view.window?.childWindows?.contains(where: { !($0.windowController is TabPreviewWindowController || $0 is HoveredLinkTooltipWindow) }) != true,
              let collectionView,
              let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem)
        else {
            Logger.general.error("TabBarViewController: Showing tab preview window failed - cannot determine index path for tab")
            return
        }

        guard let previewable = tabCollectionViewModel.tabBarViewModel(at: tabIndex) as? Previewable else {
            Logger.general.error("TabBarViewController: Showing tab preview window failed - previewable not found for index \(String(reflecting: tabIndex))")
            return
        }

        let isSelected: Bool
        if let loadedVM = previewable as? TabViewModel {
            isSelected = tabCollectionViewModel.selectedTabViewModel === loadedVM
        } else {
            isSelected = false
        }

        if isPinned {
            let position = pinnedTabsContainerView.frame.minX + tabBarViewItem.view.frame.minX
            showTabPreview(for: previewable, isSelected: isSelected, from: position)
        } else {
            guard let clipView = collectionView.clipView else {
                Logger.general.error("TabBarViewController: Showing tab preview window failed - clip view not found")
                return
            }
            let position = scrollView.frame.minX + tabBarViewItem.view.frame.minX - clipView.bounds.origin.x
            showTabPreview(for: previewable, isSelected: isSelected, from: position)
        }
    }

    private func showTabPreview(for previewable: Previewable, isSelected: Bool, from xPosition: CGFloat) {
        guard shouldDisplayTabPreviews else {
            Logger.tabPreview.error("Not showing tab preview: shouldDisplayTabPreviews == false")
            hideTabPreview(allowQuickRedisplay: true)
            return
        }

        tabPreviewWindowController.tabPreviewViewController.display(tabViewModel: previewable,
                                                                    isSelected: isSelected)

        guard let window = view.window else {
            Logger.general.error("TabBarViewController: Showing tab preview window failed")
            return
        }

        var point = view.bounds.origin
        point.y -= TabPreviewWindowController.padding
        point.x += xPosition
        let pointInWindow = view.convert(point, to: nil)
        tabPreviewWindowController.show(parentWindow: window, topLeftPointInWindow: pointInWindow, shouldDisplayPreviewAfterDelay: { [weak self] in
            self?.shouldDisplayTabPreviews ?? false
        })
    }

    func hideTabPreview(withDelay: Bool = false, allowQuickRedisplay: Bool = false) {
        _tabPreviewWindowController?.hide(withDelay: withDelay, allowQuickRedisplay: allowQuickRedisplay)
    }

    /// The vertical tab sidebar's preview: same window and rules as for a tab, placed by the sidebar beside its row.
    func showTabPreview(for previewable: Previewable, isSelected: Bool, topLeftPointInWindow: NSPoint, isStillHovered: @escaping () -> Bool) {
        guard tabPreviewsEnabled,
              let window = view.window, window.isKeyWindow,
              window.childWindows?.contains(where: { !($0.windowController is TabPreviewWindowController || $0 is HoveredLinkTooltipWindow) }) != true else {
            hideTabPreview(allowQuickRedisplay: true)
            return
        }
        tabPreviewWindowController.tabPreviewViewController.display(tabViewModel: previewable, isSelected: isSelected)
        tabPreviewWindowController.show(parentWindow: window, topLeftPointInWindow: topLeftPointInWindow) { [weak self, weak window] in
            (self?.tabPreviewsEnabled ?? false) && window?.isKeyWindow == true && isStillHovered()
        }
    }

}
// MARK: - MouseOverButtonDelegate
extension TabBarViewController: MouseOverButtonDelegate {

    func mouseOverButton(_ sender: MouseOverButton, draggingEntered info: any NSDraggingInfo, isMouseOver: UnsafeMutablePointer<Bool>) -> NSDragOperation {
        assert(sender === addTabButton || sender === addNewTabButtonFooter?.addButton)
        let pasteboard = info.draggingPasteboard

        if let types = pasteboard.types, types.contains(.string) {
            return .copy
        }
        return .none
    }

    func mouseOverButton(_ sender: MouseOverButton, performDragOperation info: any NSDraggingInfo) -> Bool {
        assert(sender === addTabButton || sender === addNewTabButtonFooter?.addButton)
        if let string = info.draggingPasteboard.string(forType: .string), let url = URL.makeURL(from: string) {
            tabCollectionViewModel.insertOrAppendNewTab(.url(url, credential: nil, source: .appOpenUrl))
            return true
        }

        return true
    }
}

// MARK: - ThemeUpdateListening
extension TabBarViewController: ThemeUpdateListening {

    func applyThemeStyle(theme: any ThemeStyleProviding) {
        setupAsBurnerWindowIfNeeded()

        let colorsProvider = theme.colorsProvider
        let isFireWindow = tabCollectionViewModel.isBurner

        backgroundColorView.backgroundColor = colorsProvider.baseBackgroundColor

        let fireWindowHoverColor = NSColor(designSystemColor: .accentFireGlowSecondary)
        fireButton.normalTintColor = isFireWindow ? NSColor(designSystemColor: .accentFirePrimary) : colorsProvider.iconsColor
        fireButton.mouseOverColor = isFireWindow ? fireWindowHoverColor : colorsProvider.buttonMouseOverColor

        leftScrollButton.normalTintColor = colorsProvider.iconsColor
        leftScrollButton.mouseOverColor = colorsProvider.buttonMouseOverColor

        rightScrollButton.normalTintColor = colorsProvider.iconsColor
        rightScrollButton.mouseOverColor = colorsProvider.buttonMouseOverColor

        addTabButton.normalTintColor = colorsProvider.iconsColor
        addTabButton.mouseOverColor = colorsProvider.buttonMouseOverColor
        updateDuckAIChromeSegmentedControlAppearance()
        if let button = browserToolPermissionButton, !button.isHidden {
            styleBrowserToolPermissionButton(button, filled: isBrowserToolPermissionButtonFilled)
        }
    }
}

// MARK: - TabCollectionViewModelDelegate
extension TabBarViewController: TabCollectionViewModelDelegate {

    func tabCollectionViewModel(_ tabCollectionViewModel: TabCollectionViewModel,
                                didMoveTab tab: Tab,
                                fromWebExtensionIndex oldIndex: Int) {
        guard #available(macOS 15.4, *),
              let oldWindow = Application.appDelegate.windowControllersManager.windowController(for: tabCollectionViewModel),
              let webExtensionManager = NSApp.delegateTyped.webExtensionManager else { return }
        webExtensionManager.eventsListener.didMoveTab(tab, from: oldIndex, in: oldWindow)
    }

    func tabCollectionViewModelDidAppend(_ tabCollectionViewModel: TabCollectionViewModel, selected: Bool) {
        guard !isHiddenForTabSidebar else { return }
        appendToCollectionView(selected: selected)
    }

    func tabCollectionViewModel(_ tabCollectionViewModel: TabCollectionViewModel, didReplaceTabAt index: TabIndex) {
        guard !isHiddenForTabSidebar else { return }
        let collectionView = index.isPinnedTab ? pinnedTabsCollectionView : self.collectionView
        guard let collectionView else {
            Logger.general.error("collection view is nil")
            return
        }
        let indexPathSet = Set(arrayLiteral: IndexPath(item: index.item))
        collectionView.reloadItems(at: indexPathSet)
    }

    func tabCollectionViewModelDidInsert(_ tabCollectionViewModel: TabCollectionViewModel, at index: TabIndex, selected: Bool) {
        guard !isHiddenForTabSidebar else { return }
        let collectionView = index.isPinnedTab ? pinnedTabsCollectionView : self.collectionView
        guard let collectionView else {
            Logger.general.error("collection view is nil")
            return
        }
        let indexPathSet = Set(arrayLiteral: IndexPath(item: index.item))
        if selected {
            clearSelection(animated: true)
            incomingSelectionIndex = index
        }
        defer { incomingSelectionIndex = nil }

        // A mutation re-entering between the model update and this callback leaves the
        // collection view's item count stale; an incremental insert would then raise
        // NSInternalInconsistencyException, so reconcile with a full reload instead.
        let modelCount = index.isPinnedTab
            ? (tabCollectionViewModel.pinnedTabsCollection?.tabs.count ?? 0)
            : tabCollectionViewModel.tabCollection.tabs.count
        if collectionView.numberOfItems(inSection: 0) == modelCount - 1 {
            collectionView.animator().insertItems(at: indexPathSet)
        } else {
            Logger.general.error("TabBarViewController: item count out of sync on insert, reloading")
            collectionView.reloadData()
        }
        if selected {
            collectionView.selectItems(at: indexPathSet, scrollPosition: .centeredHorizontally)
            collectionView.scrollToSelected()
        }

        hideTabPreview()

        if index.isUnpinnedTab {
            updateTabMode()
            updateEmptyTabArea()
            if tabMode == .overflow {
                let isLastItem = collectionView.numberOfItems(inSection: 0) == index.item + 1
                if isLastItem {
                    scrollCollectionViewToEnd()
                } else {
                    collectionView.scroll(to: IndexPath(item: index.item))
                }
            }
        }
    }

    func tabCollectionViewModel(_ tabCollectionViewModel: TabCollectionViewModel,
                                didRemoveTabAt removedIndex: Int,
                                andSelectTabAt selectionIndex: Int?) {
        guard !isHiddenForTabSidebar else { return }
        let removedIndexPathSet = Set(arrayLiteral: IndexPath(item: removedIndex))
        guard let selectionIndex else {
            collectionView.animator().deleteItems(at: removedIndexPathSet)
            return
        }
        let selectionIndexPathSet = Set(arrayLiteral: IndexPath(item: selectionIndex))

        self.updateTabMode(for: collectionView.numberOfItems(inSection: 0) - 1, updateLayout: false)

        // don't scroll when mouse over and removing non-last Tab
        let shouldScroll = collectionView.isAtEndScrollPosition
            && (!isMouseLocationInsideBounds || removedIndex == self.collectionView.numberOfItems(inSection: 0) - 1)
        let visiRect = collectionView.enclosingScrollView!.contentView.documentVisibleRect
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15

            collectionView.animator().performBatchUpdates {
                let tabWidth = currentTabWidth(removedIndex: removedIndex)
                if shouldScroll {
                    collectionView.animator().scroll(CGPoint(x: scrollView.contentView.bounds.origin.x - tabWidth, y: 0))
                }

                if collectionView.selectionIndexPaths != selectionIndexPathSet {
                    clearSelection()
                    collectionView.animator().selectItems(at: selectionIndexPathSet, scrollPosition: .centeredHorizontally)
                }
                collectionView.animator().deleteItems(at: removedIndexPathSet)
            } completionHandler: { [weak self] _ in
                guard let self else { return }

                self.frozenLayout = isMouseLocationInsideBounds
                if !self.frozenLayout {
                    self.updateLayout()
                }
                self.updateEmptyTabArea()
                self.enableScrollButtons()
                self.hideTabPreview()

                if !shouldScroll {
                    self.collectionView.enclosingScrollView!.contentView.scroll(to: visiRect.origin)
                }
            }
        }
    }

    /// index and newIndex are guaranteed to be from the same collection (pinned or unpinned)
    func tabCollectionViewModel(_ tabCollectionViewModel: TabCollectionViewModel, didMoveTabAt index: TabIndex, to newIndex: TabIndex) {
        guard !isHiddenForTabSidebar else { return }
        let collectionView = index.isPinnedTab ? pinnedTabsCollectionView : self.collectionView
        guard let collectionView else {
            return
        }

        let indexPath = IndexPath(item: index.item)
        let newIndexPath = IndexPath(item: newIndex.item)
        collectionView.animator().moveItem(at: indexPath, to: newIndexPath)

        if index.isUnpinnedTab {
            updateTabMode()
            hideTabPreview()
        }
    }

    func tabCollectionViewModel(_ tabCollectionViewModel: TabCollectionViewModel, didSelectAt selectionIndex: Int?) {
        guard !isHiddenForTabSidebar else { return }
        clearSelection(animated: true)
        if let selectionIndex = selectionIndex {
            let selectionIndexPathSet = Set(arrayLiteral: IndexPath(item: selectionIndex))
            collectionView.animator().selectItems(at: selectionIndexPathSet, scrollPosition: .centeredHorizontally)
            collectionView.scrollToSelected()
        }
    }

    func tabCollectionViewModelDidMultipleChanges(_ tabCollectionViewModel: TabCollectionViewModel) {
        guard !isHiddenForTabSidebar else { return }
        collectionView.reloadData()
        reloadSelection()

        updateTabMode()
        enableScrollButtons()
        hideTabPreview()
        updateEmptyTabArea()

        if frozenLayout {
            updateLayout()
        }
    }

    private func appendToCollectionView(selected: Bool) {
        let lastIndex = max(0, tabCollectionViewModel.tabCollection.tabs.count - 1)
        let lastIndexPathSet = Set(arrayLiteral: IndexPath(item: lastIndex))

        if frozenLayout {
            updateLayout()
        }

        if selected {
            clearSelection()
            incomingSelectionIndex = .unpinned(lastIndex)
        }
        defer { incomingSelectionIndex = nil }

        let collectionViewItemCount = collectionView.numberOfItems(inSection: 0)
        let modelItemCount = tabCollectionViewModel.tabCollection.tabs.count

        // See `tabCollectionViewModelDidInsert(_:at:selected:)` on the count check.
        guard collectionViewItemCount == modelItemCount - 1 else {
            Logger.general.error("TabBarViewController: item count out of sync on append, reloading")
            collectionView.reloadData()
            updateTabMode(for: modelItemCount)
            if selected {
                collectionView.selectItems(at: lastIndexPathSet, scrollPosition: .centeredHorizontally)
            } else {
                collectionView.scroll(to: IndexPath(item: lastIndex))
            }
            updateEmptyTabArea()
            hideTabPreview()
            return
        }

        updateTabMode(for: collectionViewItemCount + 1)

        if tabMode == .divided {
            collectionView.animator().insertItems(at: lastIndexPathSet)
            if selected {
                collectionView.selectItems(at: lastIndexPathSet, scrollPosition: .centeredHorizontally)
            }
        } else {
            collectionView.insertItems(at: lastIndexPathSet)
            if selected {
                collectionView.selectItems(at: lastIndexPathSet, scrollPosition: .centeredHorizontally)
            }
            scrollCollectionViewToEnd()
        }
        updateEmptyTabArea()
        hideTabPreview()
    }

    private func scrollCollectionViewToEnd() {
        // Old frameworks... need a special treatment
        collectionView.scrollToEnd { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.collectionView.scrollToEnd()
            }
        }
    }

    // MARK: - Tab Actions

    func duplicateTab(at tabIndex: TabIndex) {
        if tabIndex.isUnpinnedTab {
            clearSelection()
        }
        tabCollectionViewModel.duplicateTab(at: tabIndex)
    }

    func addBookmark(for tabViewModel: any TabBarViewModel) {
        // open Add Bookmark modal dialog
        guard let url = tabViewModel.tabContent.userEditableUrl else { return }

        let dialog = BookmarksDialogViewFactory.makeAddBookmarkView(
            currentTab: WebsiteInfo(url: url, title: tabViewModel.title),
            bookmarkManager: bookmarkManager
        )
        dialog.show(in: view.window)
    }

    func deleteBookmark(with url: URL) {
        guard let bookmark = bookmarkManager.getBookmark(for: url) else {
            Logger.general.error("TabBarViewController: Failed to fetch bookmark for url \(url)")
            return
        }
        bookmarkManager.remove(bookmark: bookmark, undoManager: nil)
    }

    func fireproof(url: URL) {
        guard let host = url.host else {
            Logger.general.error("TabBarViewController: Failed to get host from url")
            return
        }

        fireproofDomains.add(domain: host)
    }

    func removeFireproofing(url: URL) {
        guard let host = url.host else {
            Logger.general.error("TabBarViewController: Failed to get host from url")
            return
        }

        fireproofDomains.remove(domain: host)
    }

}

// MARK: - NSCollectionViewDelegateFlowLayout

extension TabBarViewController: NSCollectionViewDelegateFlowLayout {

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> NSSize {
        guard collectionView != pinnedTabsCollectionView else {
            return NSSize(width: pinnedTabWidth, height: pinnedTabHeight)
        }
        // During an insert the view model's `selectionIndex` is not updated yet — the
        // delegate is notified first so the item count stays in sync — so prefer the
        // in-flight selection when there is one.
        let selectionIndex = incomingSelectionIndex ?? tabCollectionViewModel.selectionIndex
        let isItemSelected = selectionIndex == .unpinned(indexPath.item)
        return NSSize(width: self.currentTabWidth(selected: isItemSelected), height: standardTabHeight)
    }

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout, insetForSectionAt section: Int) -> NSEdgeInsets {
        let isPinnedTabs = collectionView == pinnedTabsCollectionView
        if isPinnedTabs {
            return NSEdgeInsetsZero
        }
        if theme.tabStyleProvider.shouldShowSShapedTab {
            // With no right scroll button, the trailing ramp bleeds under the footer instead.
            let inset = TabBarViewItem.horizontalInset
            return NSEdgeInsets(top: 0, left: inset, bottom: 0, right: rightScrollButton.isHidden ? -inset : inset)

        } else if let flowLayout = collectionViewLayout as? NSCollectionViewFlowLayout {
            return flowLayout.sectionInset
        } else {
            return NSEdgeInsetsZero
        }
    }
}

// MARK: - NSCollectionViewDataSource

extension TabBarViewController: NSCollectionViewDataSource {

    func numberOfSections(in collectionView: NSCollectionView) -> Int {
        return 1
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        if collectionView == pinnedTabsCollectionView {
            return tabCollectionViewModel.pinnedTabsCollection?.tabs.count ?? 0
        }
        return tabCollectionViewModel.tabCollection.tabs.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: TabBarViewItem.identifier, for: indexPath)
        guard let tabBarViewItem = item as? TabBarViewItem else {
            assertionFailure("TabBarViewController: Failed to get reusable TabBarViewItem instance")
            return item
        }

        let tabIndex: TabIndex = collectionView == pinnedTabsCollectionView ? .pinned(indexPath.item) : .unpinned(indexPath.item)

        guard let viewModel = tabCollectionViewModel.tabBarViewModel(at: tabIndex) else {
            tabBarViewItem.clear()
            return tabBarViewItem
        }

        tabBarViewItem.fireproofDomains = fireproofDomains
        tabBarViewItem.delegate = self
        tabBarViewItem.isBurner = tabCollectionViewModel.isBurner
        tabBarViewItem.subscribe(to: viewModel)
        tabBarViewItem.isMultiSelected = tabIndex.isUnpinnedTab && isMultiSelected(tabBarViewItem)
        tabBarViewItem.isDraggedAlong = tabIndex.isUnpinnedTab && isDraggedAlong(tabBarViewItem)

        if let pinnedTabsCollectionView, pinnedTabsCollectionView == collectionView {
            tabBarViewItem.isLeftToSelected = pinnedTabsCollectionView.isLastItemInSection(indexPath: indexPath) && shouldHideLastPinnedSeparator
        }

        return tabBarViewItem
    }

    func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind, at indexPath: IndexPath) -> NSView {
        let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: TabBarFooter.identifier, for: indexPath)
        if let tabBarFooter = view as? TabBarFooter {
            tabBarFooter.target = self
        }
        return view
    }

    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        (item as? TabBarViewItem)?.clear()
    }

}

// MARK: - NSCollectionViewDelegate

extension TabBarViewController: NSCollectionViewDelegate {

    func collectionView(_ collectionView: NSCollectionView,
                        didChangeItemsAt indexPaths: Set<IndexPath>,
                        to highlightState: NSCollectionViewItem.HighlightState) {
        guard indexPaths.count == 1, let indexPath = indexPaths.first else {
            assertionFailure("TabBarViewController: More than 1 item highlighted")
            return
        }

        if highlightState == .forSelection {
            clearSelection()

            let tabIndex: TabIndex = collectionView == pinnedTabsCollectionView ? .pinned(indexPath.item) : .unpinned(indexPath.item)
            tabCollectionViewModel.select(at: tabIndex)

            // Poor old NSCollectionView
            DispatchQueue.main.async {
                self.collectionView.scrollToSelected()
            }
        }

        hideTabPreview()
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        TabBarViewItemPasteboardWriter()
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        session.animatesToStartingPositionsOnCancelOrFail = false

        assert(indexPaths.count == 1, "TabBarViewController: More than 1 dragging index path")
        guard let indexPath = indexPaths.first else { return }

        let tabIndex: TabIndex = collectionView == pinnedTabsCollectionView ? .pinned(indexPath.item) : .unpinned(indexPath.item)

        collapsesMultiSelectionOnMouseUp = false
        dragStartPoint = screenPoint
        dragStartIndex = tabIndex
        let groupedTabIDs = groupedTabIDs(forDraggingTabAt: tabIndex)
        tabDragAndDropManager.setSource(tabCollectionViewModel: tabCollectionViewModel, index: tabIndex, groupedTabIDs: groupedTabIDs)
        if !groupedTabIDs.isEmpty {
            showGroup(groupedTabIDs, in: session, draggedFrom: indexPath, at: screenPoint)
        }
        hideTabPreview()
    }

    func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: NSDraggingInfo, proposedIndexPath proposedDropIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation proposedDropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        switch (collectionView, draggingInfo.draggingSource as? NSCollectionView) {
        case (self.collectionView, pinnedTabsCollectionView), (pinnedTabsCollectionView, self.collectionView):
            /// drag & drop between pinned and unpinned collection is not supported yet
            return .none
        default:
            break
        }

        // allow dropping URLs, files and text; otherwise only a tab
        switch TabDrop.payload(of: draggingInfo) {
        case .url, .text: return .copy
        case .tab: break
        case nil: return .none
        }

        let tabIndex: TabIndex = collectionView == pinnedTabsCollectionView ? .pinned(proposedDropIndexPath.pointee.item) : .unpinned(proposedDropIndexPath.pointee.item)

        // move tab within one window if needed: bail out if we're outside the CollectionView Bounds!
        let locationInView = collectionView.convert(draggingInfo.draggingLocation, from: nil)

        guard collectionView.frame.contains(locationInView) else {
            return .none
        }

        moveItemIfNeeded(to: tabIndex)

        return .private
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: NSDraggingInfo, indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        let tabCollection = collectionView == pinnedTabsCollectionView ? tabCollectionViewModel.pinnedTabsCollection : tabCollectionViewModel.tabCollection
        guard let tabCollection else {
            return false
        }

        let newIndex = min(indexPath.item + 1, tabCollection.tabs.count)
        let tabIndex: TabIndex = collectionView == pinnedTabsCollectionView ? .pinned(newIndex) : .unpinned(newIndex)

        switch TabDrop.payload(of: draggingInfo) {
        case .url(let url):
            // dropping URL or file
            tabCollectionViewModel.insert(Tab(content: .url(url, source: .appOpenUrl), burnerMode: tabCollectionViewModel.burnerMode),
                                          at: tabIndex,
                                          selected: true)
            return true
        case .text:
            guard let string = draggingInfo.draggingPasteboard.string(forType: .string), let url = URL.makeURL(from: string) else { return false }
            tabCollectionViewModel.insertOrAppendNewTab(.url(url, credential: nil, source: .appOpenUrl))
            return true
        case .tab:
            break
        case nil:
            return false
        }

        // update drop destination
        tabDragAndDropManager.setDestination(tabCollectionViewModel: tabCollectionViewModel, index: tabIndex)

        return true
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        // dropping a tab, dropping of url handled in collectionView:acceptDrop:
        guard TabDrop.carriesTab(session.draggingPasteboard) else { return }

        tabIDsDraggedAlong = []
        groupDragImage = nil
        multiSelectedTabIDs = []

        gatherGroupIfItStaysInWindow(droppedAt: screenPoint, operation: operation)

        // Don't allow drag and drop from Burner Window
        guard !tabCollectionViewModel.burnerMode.isBurner else { return }

        defer {
            tabDragAndDropManager.clear()
        }

        if case .private = operation {
            // Perform the drag and drop between multiple windows
            tabDragAndDropManager.performDragAndDropIfNeeded()
            DispatchQueue.main.async {
                self.collectionView.scrollToSelected()
            }
            return
        }
        // dropping not on a tab bar
        guard case .none = operation else { return }

        // Create a new window if dragged upward or too distant
        let frameRelativeToWindow = view.convert(view.bounds, to: nil)
        guard tabDragAndDropManager.sourceUnit?.tabCollectionViewModel === tabCollectionViewModel,
              let sourceUnit = tabDragAndDropManager.sourceUnit,
              let frameRelativeToScreen = view.window?.convertToScreen(frameRelativeToWindow) else {
            return
        }

        // Create new window if dropped more than 10pt above the tab bar or too far away
        // But not for pinned tabs
        if collectionView != pinnedTabsCollectionView && TabDrop.opensNewWindow(droppedAt: screenPoint, outside: frameRelativeToScreen, pastEdges: [.maxY]) {
            guard sourceUnit.groupedTabIDs.isEmpty else {
                moveToNewWindow(groupedTabIDs: sourceUnit.groupedTabIDs, draggedIndex: sourceUnit.index.item, droppingPoint: screenPoint)
                return
            }
            moveToNewWindow(unpinnedIndex: sourceUnit.index.item,
                           droppingPoint: screenPoint,
                           burner: tabCollectionViewModel.isBurner)
        }
    }

    func collectionView(_ collectionView: NSCollectionView,
                        layout collectionViewLayout: NSCollectionViewLayout,
                        referenceSizeForFooterInSection section: Int) -> NSSize {
        guard collectionView != pinnedTabsCollectionView else {
            return .zero
        }
        if tabMode == .overflow {
            return .zero
        } else {
            let width = footerCurrentWidthDimension
            return NSSize(width: width, height: collectionView.frame.size.height)
        }
    }

}

// MARK: - TabBarViewItemDelegate

extension TabBarViewController: TabBarViewItemDelegate {

    func tabBarViewItemSelectTab(_ tabBarViewItem: TabBarViewItem) {
        guard let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }
        tabCollectionViewModel.select(at: tabIndex)
    }

    func tabBarViewItemCrashAction(_ tabBarViewItem: TabBarViewItem) {
        guard let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }
        tabCollectionViewModel.tabViewModel(at: tabIndex)?.tab.killWebContentProcess()
    }

    func tabBarViewItemCrashMultipleTimesAction(_ tabBarViewItem: TabBarViewItem) {
        guard let tab = (tabBarViewItem.tabViewModel as? TabViewModel)?.tab else {
            assertionFailure("TabBarViewController: Failed to get tab for tab bar view item")
            return
        }
        tab.killWebContentProcessMultipleTimes()
    }

    func tabBarViewItemDidUpdateCrashInfoPopoverVisibility(_ tabBarViewItem: TabBarViewItem, sender: NSButton, shouldShow: Bool) {
        // The tab sidebar shows it while the tab bar is hidden.
        guard shouldShow, !view.isHidden else {
            crashPopoverViewController?.dismiss()
            return
        }

        DispatchQueue.main.async {
            let viewController = PopoverMessageViewController(
                title: UserText.tabCrashPopoverTitle,
                message: UserText.tabCrashPopoverMessage,
                autoDismissDuration: nil,
                maxWidth: TabCrashIndicatorModel.Const.popoverWidth,
                presentMultiline: true,
                clickAction: {
                    tabBarViewItem.hideCrashIndicatorButton()
                },
                onDismiss: {
                    tabBarViewItem.hideCrashIndicatorButton()
                }
            )
            self.crashPopoverViewController = viewController
            viewController.show(onParent: self, relativeTo: sender, behavior: .semitransient)
        }
    }

    func tabBarViewItem(_ tabBarViewItem: TabBarViewItem, isMouseOver: Bool) {
        if isMouseOver {
            // Show tab preview for visible tab bar items
            let sourceCollectionView = tabBarViewItem.isPinned ? pinnedTabsCollectionView : collectionView
            if sourceCollectionView?.visibleRect.intersects(tabBarViewItem.view.frame) == true {
                showTabPreview(for: tabBarViewItem)
            }
        } else {
            // The mouse left the tab, or a window of another process (notification…) took the mouse while the cursor
            // is still over the tab. Other tabs don‘t hide the preview: `mouseEntered` of the next tab may arrive
            // before this `mouseExited`. The hiding is delayed: `mouseEntered` of the next tab cancels it.
            guard tabBarViewItem === tabPreviewTabBarViewItem else { return }
            hideTabPreview(withDelay: true, allowQuickRedisplay: true)
        }
    }

    func tabBarViewItemShouldHideSeparator(_ tabBarViewItem: TabBarViewItem) -> Bool {
        guard
            let sourceCollectionView = tabBarViewItem.isPinned ? pinnedTabsCollectionView : collectionView,
            let sourceIndexPath = sourceCollectionView.indexPath(for: tabBarViewItem) else { return false }

        // Scenario: Last Pinned Item
        if tabBarViewItem.isPinned && sourceCollectionView.isLastItemInSection(indexPath: sourceIndexPath) {
            return shouldHideLastPinnedSeparator
        }

        // Scenario: The Item itself is Highlighted
        if tabBarViewItem.isMouseOver || tabBarViewItem.isSelected {
            return true
        }

        // Scenario: Item on the Right Hand Side Exists
        if let rightItem = sourceCollectionView.nextItem(for: sourceIndexPath) as? TabBarViewItem {
            return rightItem.isSelected || rightItem.isMouseOver
        }

        return false
    }

    func tabBarViewItemCanBeDuplicated(_ tabBarViewItem: TabBarViewItem) -> Bool {
        guard let tabViewModel = tabBarViewItem.tabViewModel else {
            assertionFailure("TabBarViewController: Failed to get tab view model for tab bar view item")
            return false
        }
        return tabViewModel.tabContent.canBeDuplicated
    }

    func tabBarViewItemNewToTheRightAction(_ tabBarViewItem: TabBarViewItem) {
        guard let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        insertNewTab(nextTo: tabIndex)
    }

    func tabBarViewItemDuplicateAction(_ tabBarViewItem: TabBarViewItem) {
        guard let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }
        duplicateTab(at: tabIndex)
    }

    func tabBarViewItemCanBePinned(_ tabBarViewItem: TabBarViewItem) -> Bool {
        guard let tabViewModel = tabBarViewItem.tabViewModel else {
            assertionFailure("TabBarViewController: Failed to get tab view model for tab bar view item")
            return false
        }
        return !tabViewModel.isPinned && tabViewModel.tabContent.canBePinned
    }

    func tabBarViewItemPinAction(_ tabBarViewItem: TabBarViewItem) {
        guard let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        clearSelection()

        switch tabIndex {
        case .pinned(let index):
            tabCollectionViewModel.unpinTab(at: index)
        case .unpinned(let index):
            tabCollectionViewModel.pinTab(at: index)
            presentPinnedTabsDiscoveryPopoverIfNecessary()
        }
    }

    func cell(forPinnedTabAt index: Int) -> NSView? {
        guard let pinnedTabsCollectionView,
              let item = pinnedTabsCollectionView.item(at: IndexPath(item: index, section: 0)) as? TabBarViewItem else {
            return nil
        }
        return item.view
    }

    func cell(forTabAt index: Int) -> NSView? {
        guard let item = collectionView.item(at: IndexPath(item: index, section: 0)) as? TabBarViewItem else {
            return nil
        }
        return item.view
    }

    func presentPinnedTabsDiscoveryPopoverIfNecessary() {
        guard !PinnedTabsDiscoveryPopover.popoverPresented else { return }
        PinnedTabsDiscoveryPopover.popoverPresented = true

        // Present only in case shared pinned tabs are set
        guard pinnedTabsManagerProvider.pinnedTabsMode == .shared else { return }

        // Wait until pinned tab change is applied to pinned tabs view
        DispatchQueue.main.asyncAfter(deadline: .now() + 1/3) { [weak self] in
            guard let self else { return }

            let popover = self.pinnedTabsDiscoveryPopover ?? PinnedTabsDiscoveryPopover(callback: { [weak self ] _ in
                self?.pinnedTabsDiscoveryPopover?.close()
            })

            self.pinnedTabsDiscoveryPopover = popover

            guard let view = self.pinnedTabsCollectionView else { return }
            let pinnedTabWidth = theme.tabStyleProvider.pinnedTabWidth
            popover.show(relativeTo: NSRect(x: view.bounds.maxX - pinnedTabWidth,
                                            y: view.bounds.minY,
                                            width: pinnedTabWidth,
                                            height: view.bounds.height),
                         of: view,
                         preferredEdge: .maxY)
        }
    }

    func tabBarViewItemCanBeBookmarked(_ tabBarViewItem: TabBarViewItem) -> Bool {
        guard let tabViewModel = tabBarViewItem.tabViewModel else {
            assertionFailure("TabBarViewController: Failed to get tab view model for tab bar view item")
            return false
        }
        return tabViewModel.tabContent.canBeBookmarked
    }

    func tabBarViewItemIsAlreadyBookmarked(_ tabBarViewItem: TabBarViewItem) -> Bool {
        guard let tabViewModel = tabBarViewItem.tabViewModel,
              let url = tabViewModel.tabContent.userEditableUrl else { return false }

        return bookmarkManager.isUrlBookmarked(url: url)
    }

    func tabBarViewItemBookmarkThisPageAction(_ tabBarViewItem: TabBarViewItem) {
        guard let tabViewModel = tabBarViewItem.tabViewModel else { return }
        addBookmark(for: tabViewModel)
    }

    func tabBarViewItemRemoveBookmarkAction(_ tabBarViewItem: TabBarViewItem) {
        guard let tabViewModel = tabBarViewItem.tabViewModel,
              let url = tabViewModel.tabContent.userEditableUrl else { return }

        deleteBookmark(with: url)
    }

    func tabBarViewAllItemsCanBeBookmarked(_ tabBarViewItem: TabBarViewItem) -> Bool {
        tabCollectionViewModel.canBookmarkAllOpenTabs()
    }

    func tabBarViewItemBookmarkAllOpenTabsAction(_ tabBarViewItem: TabBarViewItem) {
        let websitesInfo = tabCollectionViewModel.tabCollection.tabs.compactMap(WebsiteInfo.init)
        BookmarksDialogViewFactory.makeBookmarkAllOpenTabsView(
            websitesInfo: websitesInfo,
            bookmarkManager: bookmarkManager
        ).show()
    }

    func tabBarViewItemWillOpenContextMenu(_: TabBarViewItem) {
        hideTabPreview()
    }

    func tabBarViewItemCloseAction(_ tabBarViewItem: TabBarViewItem) {
        guard let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        if tryPresentWarnBeforeCloseForFloatingAIChatIfNeeded(for: tabIndex) {
            return
        }

        if let tabID = tabCollectionViewModel.tabBarViewModel(at: tabIndex)?.uuid {
            aiChatCoordinator?.closeFloatingWindow(for: tabID)
        }
        tabCollectionViewModel.close(at: tabIndex)
    }

    private func shouldWarnBeforeClosingFloatingAIChat(tabID: String) -> Bool {
        aiChatCoordinator?.isChatFloating(for: tabID) == true
    }

    @discardableResult
    func tryPresentWarnBeforeCloseForFloatingAIChatIfNeeded(for tabIndex: TabIndex) -> Bool {
        guard let tabID = tabCollectionViewModel.tabBarViewModel(at: tabIndex)?.uuid,
              shouldWarnBeforeClosingFloatingAIChat(tabID: tabID) else {
            return false
        }

        dismissAIChatCloseWarningPresenter()

        let manager = WarnBeforeQuitManager(
            action: .closeTabWithFloatingAIChat,
            isWarningEnabled: { true }
        )

        let presenter = WarnBeforeQuitOverlayPresenter(
            action: .closeTabWithFloatingAIChat,
            buttonHandlers: [.closeTab: { [weak self] in
                self?.dismissAIChatCloseWarningPresenter()
                self?.closeTab(for: tabID)
            },
            .dismiss: { [weak self] in
                self?.dismissAIChatCloseWarningPresenter()
            }],
            onHoverChange: { [weak manager] isHovering in
                manager?.setMouseHovering(isHovering)
            },
            // With tabs in the sidebar there's no cell, and the balloon falls back to the top centre.
            anchorViewProvider: { [weak self] in
                self?.tabBarViewItem(for: tabIndex)?.view
            }
        )

        aiChatCloseWarningPresenter = presenter
        presenter.bindForManualPresentation(to: manager) { }
        return true
    }

    private func dismissAIChatCloseWarningPresenter() {
        aiChatCloseWarningPresenter?.dismiss()
        aiChatCloseWarningPresenter = nil
    }

    private func tabBarViewItem(for tabIndex: TabIndex) -> TabBarViewItem? {
        switch tabIndex {
        case .pinned(let index):
            return pinnedTabsCollectionView?.item(at: IndexPath(item: index, section: 0)) as? TabBarViewItem
        case .unpinned(let index):
            return collectionView.item(at: IndexPath(item: index, section: 0)) as? TabBarViewItem
        }
    }

    private func closeTab(for tabID: String) {
        aiChatCoordinator?.closeFloatingWindow(for: tabID)
        guard let tabIndex = tabCollectionViewModel.indexInAllTabs(where: { $0.uuid == tabID }) else { return }
        tabCollectionViewModel.close(at: tabIndex)
    }

    func tabBarViewItemCloseOtherAction(_ tabBarViewItem: TabBarViewItem) {
        guard let indexPath = collectionView.indexPath(for: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        tabCollectionViewModel.removeAllTabs(except: indexPath.item)
    }

    func tabBarViewItemCloseToTheLeftAction(_ tabBarViewItem: TabBarViewItem) {
        guard let indexPath = collectionView.indexPath(for: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        tabCollectionViewModel.removeTabs(before: indexPath.item)
    }

    func tabBarViewItemCloseToTheRightAction(_ tabBarViewItem: TabBarViewItem) {
        guard let indexPath = collectionView.indexPath(for: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        tabCollectionViewModel.removeTabs(after: indexPath.item)
    }

    func tabBarViewItemMoveToNewWindowAction(_ tabBarViewItem: TabBarViewItem) {
        guard let indexPath = collectionView.indexPath(for: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        moveToNewWindow(unpinnedIndex: indexPath.item, burner: false)
    }

    func tabBarViewItemMoveToNewBurnerWindowAction(_ tabBarViewItem: TabBarViewItem) {
        guard let indexPath = collectionView.indexPath(for: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        moveToNewWindow(unpinnedIndex: indexPath.item, burner: true)
    }

    func tabBarViewItemFireproofSite(_ tabBarViewItem: TabBarViewItem) {
        guard let url = (tabBarViewItem.tabViewModel as? TabViewModel)?.tab.url else {
            assertionFailure("TabBarViewController: Failed to get URL for tab bar view item")
            return
        }
        fireproof(url: url)
    }

    func tabBarViewItemMuteUnmuteSite(_ tabBarViewItem: TabBarViewItem) {
        guard let tab = (tabBarViewItem.tabViewModel as? TabViewModel)?.tab else {
            assertionFailure("TabBarViewController: Failed to get tab for tab bar view item")
            return
        }
        tab.muteUnmuteTab()
    }

    func tabBarViewItemRemoveFireproofing(_ tabBarViewItem: TabBarViewItem) {
        guard let url = (tabBarViewItem.tabViewModel as? TabViewModel)?.tab.url else {
            assertionFailure("TabBarViewController: Failed to get URL for tab bar view item")
            return
        }
        removeFireproofing(url: url)
    }

    func tabBarViewItemSuspendAction(_ tabBarViewItem: TabBarViewItem) {
        guard featureFlagger.isFeatureOn(.tabSuspension), featureFlagger.isFeatureOn(.tabSuspensionDebugging) else { return }

        guard let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return
        }

        if tabBarViewItem.tabViewModel is UnloadedTabViewModel {
            tabCollectionViewModel.resumeTab(at: tabIndex)
        } else {
            tabCollectionViewModel.suspendTab(at: tabIndex)
        }
    }

    func tabBarViewItem(_ tabBarViewItem: TabBarViewItem, replaceContentWithDroppedStringValue stringValue: String) {
        guard let tabIndex = tabIndex(forTabBarViewItem: tabBarViewItem),
              let tab = tabCollectionViewModel.materialize(at: tabIndex) else { return }

        if let url = URL.makeURL(from: stringValue) {
            tab.setContent(.url(url, credential: nil, source: .userEntered(stringValue, downloadRequested: false)))
        }
    }

    func otherTabBarViewItemsState(for tabBarViewItem: TabBarViewItem) -> OtherTabBarViewItemsState {
        let isPinned = tabBarViewItem.tabViewModel?.isPinned == true
        let collectionView = isPinned ? pinnedTabsCollectionView : self.collectionView
        let tabCollection = isPinned ? tabCollectionViewModel.pinnedTabsCollection : tabCollectionViewModel.tabCollection

        guard let indexPath = collectionView?.indexPath(for: tabBarViewItem) else {
            assertionFailure("TabBarViewController: Failed to get index path of tab bar view item")
            return .init(hasItemsToTheLeft: false, hasItemsToTheRight: false)
        }
        return .init(hasItemsToTheLeft: indexPath.item > 0,
                     hasItemsToTheRight: indexPath.item + 1 < (tabCollection?.tabs.count ?? 0))
    }

}

extension TabBarViewController {

    /// Shared with the vertical tab sidebar's "New Tab Below".
    func insertNewTab(nextTo tabIndex: TabIndex) {
        /// `New Tab Next to Pinned`:  We'll create a new Tab at the location `0`
        let targetIndex: TabIndex = tabIndex.isPinnedTab
            ? .unpinned(.zero)
            : tabIndex.makeNext()

        let tab = Tab(content: .newtab, burnerMode: tabCollectionViewModel.burnerMode)
        tabCollectionViewModel.insert(tab, at: targetIndex, selected: true)
    }
}

private extension TabBarViewController {

    func tabIndex(forTabBarViewItem item: TabBarViewItem) -> TabIndex? {
        let isPinned = item.tabViewModel?.isPinned == true
        let collectionView = isPinned ? pinnedTabsCollectionView : collectionView
        guard let indexPath = collectionView?.indexPath(for: item) else {
            return nil
        }

        return isPinned ? .pinned(indexPath.item) : .unpinned(indexPath.item)
    }
}

extension TabBarViewController {

    func startFireButtonPulseAnimation() {
        // The pulse must live in the Fire button's container: the tab bar is hidden while the button sits in the navigation bar.
        ViewHighlighter.highlight(view: fireButton, inParent: externalTrailingButtonsStackView?.superview ?? view)
    }

    func stopFireButtonPulseAnimation() {
        ViewHighlighter.stopHighlighting(view: fireButton)
    }

}

// MARK: - Duck.ai Chrome Context Menu

extension TabBarViewController: NSMenuDelegate {

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === duckAIChromeContextMenu else { return }
        menu.removeAllItems()

        guard isChromeSidebarFeatureEnabled, aiChatMenuConfig.shouldDisplayAnyAIChatFeature else {
            return
        }

        let duckAIHidden = duckAIChromeButtonsVisibilityManager.isHidden(.duckAI)

        // Menu-button layout: single "Ask Duck.ai" pill, so the hide item uses the "Ask Duck.ai"
        // wording and there's no separate sidebar-button toggle.
        let duckAIItem = NSMenuItem(
            title: isMenuButtonLayout
                ? (duckAIHidden ? UserText.aiChatChromeShowAskDuckAIButton : UserText.aiChatChromeHideAskDuckAIButton)
                : (duckAIHidden ? UserText.aiChatChromeShowDuckAIButton : UserText.aiChatChromeHideDuckAIButton),
            action: duckAIHidden ? #selector(showDuckAITitleButtonAction) : #selector(hideDuckAITitleButtonAction),
            keyEquivalent: "Y"
        )
        duckAIItem.target = self
        duckAIItem.withImage(Self.contextMenuIcon(DesignSystemImages.Glyphs.Size24.aiChat), visibleOnMacOS27: true)
        menu.addItem(duckAIItem)

        if !isMenuButtonLayout {
            let sidebarHidden = duckAIChromeButtonsVisibilityManager.isHidden(.sidebar)
            let sidebarItem = NSMenuItem(
                title: sidebarHidden ? UserText.aiChatChromeShowSidebarButton : UserText.aiChatChromeHideSidebarButton,
                action: sidebarHidden ? #selector(showDuckAISidebarButtonAction) : #selector(hideDuckAISidebarButtonAction),
                keyEquivalent: "U"
            )
            sidebarItem.target = self
            menu.addItem(sidebarItem)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: UserText.aiChatChromeOpenAISettings,
            action: #selector(openAISettingsAction),
            keyEquivalent: ""
        )
        settingsItem.target = self
        settingsItem.withImage(Self.contextMenuIcon(DesignSystemImages.Glyphs.Size24.settingsAiChat), visibleOnMacOS27: true)
        menu.addItem(settingsItem)
    }

}

// MARK: - TabBarViewItemPasteboardWriter

final class TabBarViewItemPasteboardWriter: NSObject, NSPasteboardWriting {

    static let utiInternalType = NSPasteboard.PasteboardType(rawValue: "com.duckduckgo.tab.internal")

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [Self.utiInternalType]
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        [String: Any]()
    }

}
