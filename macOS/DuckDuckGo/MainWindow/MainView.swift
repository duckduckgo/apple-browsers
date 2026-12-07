//
//  MainView.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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

import Cocoa
import Combine
import WebKit

final class MainView: NSView {

    private enum Constants {
        static let bookmarksBarHeight: CGFloat = 28
        static let tabBarHeight: CGFloat = 38
        static let dividerHeight: CGFloat = 1
        static let webContainerMinHeight: CGFloat = 178
        static let webContainerMinWidth: CGFloat = 512
        static let findInPageContainerWidth: CGFloat = 400
        static let findInPageContainerHeight: CGFloat = 40
        static let findInPageContainerTopOffset: CGFloat = -4
        static let fireContainerHeight: CGFloat = 32
        static let bannerHeight: CGFloat = 48
        static let aiChatOmnibarContainerMinHeight: CGFloat = 60
        static let aiChatOmnibarContainerPadding: CGFloat = 50
        static let aiChatOmnibarContainerTopOffset: CGFloat = -20
    }

    let tabBarContainerView = NSView()
    let navigationBarContainerView = NSView()
    let webContainerView = NSView()
    let findInPageContainerView = NSView().hidden()
    let bookmarksBarContainerView = NSView()
    let bannerContainerView = NSView()
    let fireContainerView = NSView()
    let aiChatOmnibarContainerView: NSView = .init()
    let aiChatOmnibarTextContainerView: PassthroughView = .init()
    /// The full height of the window's leading edge, holding the tab sidebar while it's on.
    let tabSidebarContainerView = NSView().hidden()
    /// Where the navigation bar, bookmarks bar, banners and web content sit: the window minus the tab sidebar.
    private let contentColumnGuide = NSLayoutGuide()
    /// The window material behind the tab sidebar, reaching under the page's rounded corners.
    let tabSidebarBackdropView = TabSidebarBackdropView().hidden()
    /// The page's border and shadow over the sidebar.
    let pageCardView = TabSidebarPageCardView(shadowRadius: 4).hidden()
    /// The border and shadow of the collapsed sidebar while it opens over the page on hover.
    let tabSidebarPeekCardView = TabSidebarPageCardView(shadowRadius: 12).hidden()

    let divider = ColorView(frame: .zero, backgroundColor: .separatorColor)

    private let themeManager: ThemeManager = NSApp.delegateTyped.themeManager

    private var navigationBarTopConstraint: NSLayoutConstraint!
    private var bookmarksBarHeightConstraint: NSLayoutConstraint!
    private var webContainerTopConstraint: NSLayoutConstraint!
    private var webContainerTopConstraintToNavigation: NSLayoutConstraint!
    private var tabBarHeightConstraint: NSLayoutConstraint!
    private var bannerTopConstraint: NSLayoutConstraint!
    private var bannerHeightConstraint: NSLayoutConstraint!
    private var aiChatOmnibarContainerWidthConstraint: NSLayoutConstraint!
    private var aiChatOmnibarContainerCenterXConstraint: NSLayoutConstraint!
    private var aiChatOmnibarContainerHeightConstraint: NSLayoutConstraint!
    private var aiChatOmnibarTextContainerBottomConstraint: NSLayoutConstraint!
    private var contentColumnLeadingConstraint: NSLayoutConstraint!
    private var tabSidebarLeadingConstraint: NSLayoutConstraint!
    private var tabSidebarWidthConstraint: NSLayoutConstraint!
    private var isTabBarRequested = true

    @Published var isMouseAboveWebView: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        for subview in [
            tabSidebarBackdropView,
            pageCardView,
            tabBarContainerView,
            divider,
            bookmarksBarContainerView,
            webContainerView,
            bannerContainerView,
            navigationBarContainerView,
            aiChatOmnibarContainerView,
            aiChatOmnibarTextContainerView,
            tabSidebarPeekCardView,
            tabSidebarContainerView,
            findInPageContainerView,
            fireContainerView
        ] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }

        addConstraints()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var navigationBarTopPadding: CGFloat {
        Constants.tabBarHeight + themeManager.theme.addressBarStyleProvider.tabBarBackgroundTopPadding
    }

    private func addConstraints() {
        bookmarksBarHeightConstraint = bookmarksBarContainerView.heightAnchor.constraint(equalToConstant: Constants.bookmarksBarHeight)
        tabBarHeightConstraint = tabBarContainerView.heightAnchor.constraint(equalToConstant: Constants.tabBarHeight)
        navigationBarTopConstraint = navigationBarContainerView.topAnchor.constraint(equalTo: topAnchor, constant: navigationBarTopPadding)
        webContainerTopConstraint = webContainerView.topAnchor.constraint(equalTo: bannerContainerView.bottomAnchor)
        webContainerTopConstraintToNavigation = webContainerView.topAnchor.constraint(equalTo: navigationBarContainerView.bottomAnchor)

        webContainerTopConstraint.priority = .defaultHigh
        webContainerTopConstraintToNavigation.priority = .defaultLow

        bannerTopConstraint = bannerContainerView.topAnchor.constraint(equalTo: bookmarksBarContainerView.bottomAnchor)
        bannerHeightConstraint = bannerContainerView.heightAnchor.constraint(equalToConstant: 0)

        addLayoutGuide(contentColumnGuide)
        contentColumnLeadingConstraint = contentColumnGuide.leadingAnchor.constraint(equalTo: leadingAnchor)
        tabSidebarLeadingConstraint = tabSidebarContainerView.leadingAnchor.constraint(equalTo: leadingAnchor)
        tabSidebarWidthConstraint = tabSidebarContainerView.widthAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            contentColumnLeadingConstraint,
            contentColumnGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentColumnGuide.topAnchor.constraint(equalTo: topAnchor),
            contentColumnGuide.bottomAnchor.constraint(equalTo: bottomAnchor),

            tabSidebarContainerView.topAnchor.constraint(equalTo: topAnchor),
            tabSidebarContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            tabSidebarLeadingConstraint,
            tabSidebarWidthConstraint,

            tabSidebarBackdropView.topAnchor.constraint(equalTo: topAnchor),
            tabSidebarBackdropView.bottomAnchor.constraint(equalTo: bottomAnchor),
            tabSidebarBackdropView.leadingAnchor.constraint(equalTo: tabSidebarContainerView.leadingAnchor),
            tabSidebarBackdropView.trailingAnchor.constraint(equalTo: contentColumnGuide.leadingAnchor, constant: TabSidebarPageCardView.cornerRadius),

            tabSidebarPeekCardView.topAnchor.constraint(equalTo: tabSidebarContainerView.topAnchor),
            tabSidebarPeekCardView.bottomAnchor.constraint(equalTo: tabSidebarContainerView.bottomAnchor),
            tabSidebarPeekCardView.leadingAnchor.constraint(equalTo: tabSidebarContainerView.leadingAnchor),
            tabSidebarPeekCardView.trailingAnchor.constraint(equalTo: tabSidebarContainerView.trailingAnchor),

            pageCardView.topAnchor.constraint(equalTo: topAnchor),
            pageCardView.bottomAnchor.constraint(equalTo: bottomAnchor),
            pageCardView.leadingAnchor.constraint(equalTo: contentColumnGuide.leadingAnchor),
            pageCardView.trailingAnchor.constraint(equalTo: trailingAnchor),

            tabBarContainerView.topAnchor.constraint(equalTo: topAnchor),
            tabBarContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabBarContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabBarHeightConstraint,

            divider.topAnchor.constraint(equalTo: navigationBarContainerView.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: contentColumnGuide.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),

            bookmarksBarContainerView.topAnchor.constraint(equalTo: navigationBarContainerView.bottomAnchor),
            bookmarksBarContainerView.leadingAnchor.constraint(equalTo: contentColumnGuide.leadingAnchor),
            bookmarksBarContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bookmarksBarHeightConstraint,

            navigationBarTopConstraint,
            navigationBarContainerView.leadingAnchor.constraint(equalTo: contentColumnGuide.leadingAnchor),
            navigationBarContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),

            bannerHeightConstraint,
            bannerContainerView.leadingAnchor.constraint(equalTo: contentColumnGuide.leadingAnchor),
            bannerContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),

            bannerTopConstraint,
            bannerContainerView.topAnchor.constraint(equalTo: divider.bottomAnchor).priority(900),

            webContainerTopConstraint,
            webContainerTopConstraintToNavigation,
            webContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            webContainerView.leadingAnchor.constraint(equalTo: contentColumnGuide.leadingAnchor),
            webContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webContainerView.widthAnchor.constraint(greaterThanOrEqualToConstant: Constants.webContainerMinWidth),
            webContainerView.heightAnchor.constraint(greaterThanOrEqualToConstant: Constants.webContainerMinHeight),

            findInPageContainerView.topAnchor.constraint(equalTo: bookmarksBarContainerView.bottomAnchor, constant: Constants.findInPageContainerTopOffset),
            findInPageContainerView.topAnchor.constraint(equalTo: navigationBarContainerView.bottomAnchor, constant: Constants.findInPageContainerTopOffset).priority(900),
            findInPageContainerView.centerXAnchor.constraint(equalTo: navigationBarContainerView.centerXAnchor),
            findInPageContainerView.widthAnchor.constraint(equalToConstant: Constants.findInPageContainerWidth),
            findInPageContainerView.heightAnchor.constraint(equalToConstant: Constants.findInPageContainerHeight),

            fireContainerView.topAnchor.constraint(equalTo: topAnchor),
            fireContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            fireContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            fireContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        aiChatOmnibarContainerWidthConstraint = aiChatOmnibarContainerView.widthAnchor.constraint(lessThanOrEqualToConstant: 832)
        aiChatOmnibarContainerHeightConstraint = aiChatOmnibarContainerView.heightAnchor.constraint(equalToConstant: Constants.aiChatOmnibarContainerMinHeight)
        aiChatOmnibarContainerCenterXConstraint = aiChatOmnibarContainerView.centerXAnchor.constraint(equalTo: navigationBarContainerView.centerXAnchor)
        NSLayoutConstraint.activate([
            aiChatOmnibarContainerView.topAnchor.constraint(equalTo: navigationBarContainerView.bottomAnchor, constant: Constants.aiChatOmnibarContainerTopOffset),
            aiChatOmnibarContainerCenterXConstraint,
            aiChatOmnibarContainerHeightConstraint,
            aiChatOmnibarContainerWidthConstraint,
        ])

        aiChatOmnibarTextContainerBottomConstraint = aiChatOmnibarTextContainerView.bottomAnchor.constraint(equalTo: aiChatOmnibarContainerView.bottomAnchor)
        aiChatOmnibarTextContainerBottomConstraint.isActive = true

        aiChatOmnibarContainerView.isHidden = true
        aiChatOmnibarTextContainerView.isHidden = true
    }

    private typealias CFWebServicesCopyProviderInfoType = @convention(c) (CFString, UnsafeRawPointer?) -> NSDictionary?

    // PDF Plugin context menu
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        // note, this will also handle the New Tab Page context menu
        setupSearchContextMenuItem(menu: menu)
        setupSaveAsAndPrintMenuItems(menu: menu, with: event)

        super.willOpenMenu(menu, with: event)
    }

    private func setupSearchContextMenuItem(menu: NSMenu) {
        // Intercept [_NSServiceEntry invokeWithPasteboard:] to catch selected PDF text "Search with %@" menu item
        PDFSearchTextMenuItemHandler.swizzleInvokeWithPasteboardOnce()

        // Get system default Search Engine name
        guard let CFWebServicesCopyProviderInfo: CFWebServicesCopyProviderInfoType? = dynamicSymbol(named: "_CFWebServicesCopyProviderInfo"),
              let info = CFWebServicesCopyProviderInfo?("NSWebServicesProviderWebSearch" as CFString, nil),
              let providerDisplayName = info["NSDefaultDisplayName"] as? String,
              providerDisplayName != "DuckDuckGo"
        else { return }

        // Find the "Search with %@" item and replace %@ with DuckDuckGo
        for item in menu.items {
            guard !item.isSeparatorItem else { continue }
            if item.title.contains(providerDisplayName) {
                item.title = item.title.replacingOccurrences(of: providerDisplayName, with: "DuckDuckGo")
                break
            }
        }
    }

    private func setupSaveAsAndPrintMenuItems(menu: NSMenu, with event: NSEvent) {
        guard let window else { return }

        // try to find PDF HUD view at the right-click location (it might be a frame click)
        let hudView: WKPDFHUDViewWrapper? = {
            for point in [event.locationInWindow, window.mouseLocationOutsideOfEventStream] {
                let locationInView = convert(point, from: nil)
                guard let view = self.hitTest(locationInView) else { continue }

                if let hudView = WKPDFHUDViewWrapper(view: view) {
                    return hudView
                } else if let webView = view as? WKWebView,
                          let hudView = webView.hudView(at: webView.convert(locationInView, from: self)) {
                    return hudView
                }
            }
            return (self.hitTest(bounds.center) as? WKWebView)?.hudView()
        }()
        guard let hudView else { return }

        // insert Save As… and Print… items after `Open with Preview`
        // 1. find `Copy`
        let idxAfterCopy = menu.indexOfItem(withTitle: UserText.copy) + /* will become 0 if no copy (-1 + 1) */ 1
        let insertionIdx: Int
        if idxAfterCopy > 0 {
            // 2. find separator below `Copy`
            let separatorIdx = (idxAfterCopy..<menu.items.endIndex).first(where: { menu.items[$0].isSeparatorItem }) ?? idxAfterCopy //  separator
            // 3. descend 2 items down: the separator, `Open with Preview`
            insertionIdx = min(separatorIdx + 2, menu.items.count /* just in case… */)
        } else {
            insertionIdx = min(1, menu.items.count /* just in case… */)
        }

        menu.insertItem(NSMenuItem(title: UserText.mainMenuFileSaveAs, action: #selector(MainViewController.saveAs), representedObject: hudView)
            .withAccessibilityIdentifier("PDFContextMenu.saveAs"),
                        at: insertionIdx)
        menu.insertItem(NSMenuItem(title: UserText.printMenuItem, action: #selector(MainViewController.printWebView), representedObject: hudView)
            .withAccessibilityIdentifier("PDFContextMenu.print"),
                        at: insertionIdx)
    }

    // MARK: - View Layout

    var isBookmarksBarShown: Bool {
        get {
            bookmarksBarHeightConstraint.constant > 0
        }
        set {
            bookmarksBarHeightConstraint.animator().constant = newValue ? Constants.bookmarksBarHeight : 0
            bannerTopConstraint.animator().isActive = newValue
        }
    }

    enum WebContainerTopBinding {
        case navigationBar
        case tabBar
    }
    var webContainerTopBinding: WebContainerTopBinding {
        get {
            webContainerTopConstraintToNavigation.priority == .defaultLow ? .navigationBar : .tabBar
        }
        set {
            webContainerTopConstraintToNavigation.priority = newValue == .navigationBar ? .defaultHigh : .defaultLow
            webContainerTopConstraint.priority = newValue == .navigationBar ? .defaultLow : .defaultHigh
        }
    }

    var isBannerViewShown: Bool {
        get {
            bannerHeightConstraint.constant > 0
        }
        set {
            bannerHeightConstraint.animator().constant = newValue ? Constants.bannerHeight : 0
        }
    }

    func setTabBarShown(_ newValue: Bool, animated: Bool) {
        isTabBarRequested = newValue
        updateTabBarRow(animated: animated)
    }

    private func updateTabBarRow(animated: Bool) {
        let isShown = isTabBarRequested && !isTabSidebarLayout
        var tabBarHeightConstraint = tabBarHeightConstraint
        var navigationBarTopConstraint = navigationBarTopConstraint
        if animated {
            tabBarHeightConstraint = tabBarHeightConstraint?.animator()
            navigationBarTopConstraint = navigationBarTopConstraint?.animator()
        }
        tabBarHeightConstraint?.constant = isShown ? Constants.tabBarHeight : 0
        navigationBarTopConstraint?.constant = isShown ? navigationBarTopPadding : 0
    }

    // MARK: - Tab Sidebar

    /// With the tab sidebar on, the tab bar row goes away and the navigation bar becomes the content column's top row.
    var isTabSidebarLayout = false {
        didSet {
            guard isTabSidebarLayout != oldValue else { return }
            tabSidebarContainerView.isHidden = !isTabSidebarLayout
            tabSidebarBackdropView.isHidden = !isTabSidebarLayout
            pageCardView.isHidden = !isTabSidebarLayout
            needsLayout = true
            updateTabBarRow(animated: false)
            if !isTabSidebarLayout {
                contentColumnLeadingConstraint.constant = 0
            }
        }
    }

    override func layout() {
        super.layout()
        let radius = isTabSidebarLayout ? TabSidebarPageCardView.cornerRadius : 0
        navigationBarContainerView.roundLeadingCorner(.top, radius: radius)
        webContainerView.roundLeadingCorner(.bottom, radius: radius)
    }

    /// Sizes the sidebar and the content column beside it, or slides both away. Call inside an animation group to animate.
    /// `contentLeading` keeps the content column at the rail's edge while the sidebar opens over it.
    func layoutTabSidebar(width: CGFloat, contentLeading: CGFloat? = nil, isHidden: Bool, animated: Bool) {
        let constants = [(tabSidebarWidthConstraint!, width),
                         (contentColumnLeadingConstraint!, isHidden ? 0 : contentLeading ?? width),
                         (tabSidebarLeadingConstraint!, isHidden ? -width : 0)]
        for (constraint, constant) in constants {
            (animated ? constraint.animator() : constraint).constant = constant
        }
    }

    /// Over the page, the sidebar gets rounded trailing corners and a border and shadow, like a panel.
    func setTabSidebarPeeking(_ isPeeking: Bool) {
        tabSidebarPeekCardView.isHidden = !isPeeking
        tabSidebarContainerView.wantsLayer = true
        tabSidebarContainerView.layer?.cornerRadius = isPeeking ? TabSidebarPageCardView.cornerRadius : 0
        tabSidebarContainerView.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
    }

    var isAIChatOmnibarContainerShown: Bool {
        get {
            !aiChatOmnibarContainerView.isHidden
        }
        set {
            aiChatOmnibarContainerView.isHidden = !newValue
            aiChatOmnibarTextContainerView.isHidden = !newValue
        }
    }

    func setupAIChatOmnibarTextContainerConstraints(addressBarStack: NSView) {
        aiChatOmnibarTextContainerView.translatesAutoresizingMaskIntoConstraints = false

        let styleProvider = themeManager.theme.addressBarStyleProvider
        let topPadding = styleProvider.aiChatOmnibarTextContainerTopPadding
        let leadingPadding = styleProvider.aiChatOmnibarTextContainerLeadingPadding

        NSLayoutConstraint.activate([
            aiChatOmnibarTextContainerView.topAnchor.constraint(equalTo: addressBarStack.topAnchor, constant: topPadding),
            aiChatOmnibarTextContainerView.leadingAnchor.constraint(equalTo: addressBarStack.leadingAnchor, constant: leadingPadding),
            aiChatOmnibarTextContainerView.trailingAnchor.constraint(equalTo: addressBarStack.trailingAnchor, constant: -78),
        ])

        aiChatOmnibarTextContainerBottomConstraint.constant = -5
    }

    /// Updates the text container view's passthrough region to allow clicks to reach suggestions and tool buttons.
    func updateAIChatOmnibarTextContainerPassthrough(_ passthroughHeight: CGFloat) {
        aiChatOmnibarTextContainerView.passthroughBottomHeight = passthroughHeight
    }

    /// Updates the text container's height based on text content.
    /// Note: Currently using bottom constraint approach instead
    func updateAIChatOmnibarTextContainerHeight(_ height: CGFloat) {
        // Using bottom constraint, so this is a no-op for now
    }

    func setupAIChatOmnibarContainerConstraints(addressBarStack: NSView) {
        aiChatOmnibarContainerWidthConstraint.isActive = false
        // Follow the address bar instead of forcing it to stay centered, which blocks the navigation bar overflow
        aiChatOmnibarContainerCenterXConstraint.isActive = false
        NSLayoutConstraint.activate([
            aiChatOmnibarContainerView.leadingAnchor.constraint(equalTo: addressBarStack.leadingAnchor),
            aiChatOmnibarContainerView.trailingAnchor.constraint(equalTo: addressBarStack.trailingAnchor),
        ])
    }

    func updateAIChatOmnibarContainerHeight(_ height: CGFloat, animated: Bool) {
        let clampedHeight = max(Constants.aiChatOmnibarContainerMinHeight, min(height, calculateMaxAIChatOmnibarHeight()))

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                aiChatOmnibarContainerHeightConstraint.animator().constant = clampedHeight
            }
        } else {
            aiChatOmnibarContainerHeightConstraint.constant = clampedHeight
        }
    }

    func calculateMaxAIChatOmnibarHeight() -> CGFloat {
        guard let window = window else {
            return Constants.aiChatOmnibarContainerMinHeight
        }

        // Calculate available height: window height - address bar height - padding
        let addressBarHeight = navigationBarContainerView.frame.height
        let availableHeight = window.frame.height - addressBarHeight - Constants.aiChatOmnibarContainerPadding

        return max(Constants.aiChatOmnibarContainerMinHeight, availableHeight)
    }

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ draggingInfo: NSDraggingInfo) -> NSDragOperation {
        return (nextResponder as? NSDraggingDestination)?.draggingEntered?(draggingInfo) ?? .none
    }

    override func draggingUpdated(_ draggingInfo: NSDraggingInfo) -> NSDragOperation {
        return (nextResponder as? NSDraggingDestination)?.draggingUpdated?(draggingInfo) ?? .none
    }

    override func performDragOperation(_ draggingInfo: NSDraggingInfo) -> Bool {
        return (nextResponder as? NSDraggingDestination)?.performDragOperation?(draggingInfo) ?? false
    }

    // MARK: - Mouse Tracking

    func setMouseAboveWebViewTrackingAreaEnabled(_ isEnabled: Bool) {
        if isEnabled {
            let trackingArea = makeMouseAboveViewTrackingArea()
            addTrackingArea(trackingArea)
            mouseAboveWebViewTrackingArea = trackingArea
        } else if let mouseAboveWebViewTrackingArea {
            removeTrackingArea(mouseAboveWebViewTrackingArea)
            self.mouseAboveWebViewTrackingArea = nil
            isMouseAboveWebView = false
        }
    }

    override func updateTrackingAreas() {
        if let mouseAboveWebViewTrackingArea {
            removeTrackingArea(mouseAboveWebViewTrackingArea)
            let trackingArea = makeMouseAboveViewTrackingArea()
            self.mouseAboveWebViewTrackingArea = trackingArea
            addTrackingArea(trackingArea)
        }
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        if event.type == .mouseEntered, let mouseAboveWebViewTrackingArea, event.trackingArea == mouseAboveWebViewTrackingArea {
            isMouseAboveWebView = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if event.type == .mouseExited, let mouseAboveWebViewTrackingArea, event.trackingArea == mouseAboveWebViewTrackingArea {
            isMouseAboveWebView = false
        }
    }

    private func makeMouseAboveViewTrackingArea() -> NSTrackingArea {
        var bounds = bounds
        bounds.size.height -= webContainerView.bounds.maxY
        bounds.origin.y += webContainerView.bounds.maxY
        return NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited], owner: self, userInfo: nil)
    }

    private var mouseAboveWebViewTrackingArea: NSTrackingArea?

}

// MARK: - Tab sidebar chrome

/// The window's sidebar material, tinted with the theme's backdrop colour as on Windows.
final class TabSidebarBackdropView: NSView {

    private let materialView = NSVisualEffectView()
    private let tintView = ColorView(frame: .zero)
    private let tintOpacity: (light: CGFloat, dark: CGFloat)
    private var accessibilityObserver: NSObjectProtocol?

    /// The theme's backdrop colour, laid over the material.
    var tint: NSColor = .clear {
        didSet { updateTint() }
    }

    /// `.behindWindow` beside the page; `.withinWindow` over it, so the page blurs through as on Windows' hover panel.
    init(blendingMode: NSVisualEffectView.BlendingMode = .behindWindow) {
        // Light enough that the blur reads through, as the system sidebar does, while the theme still colours it.
        tintOpacity = blendingMode == .behindWindow ? (0.5, 0.6) : (0.7, 0.75)
        super.init(frame: .zero)
        materialView.material = .sidebar
        materialView.blendingMode = blendingMode
        materialView.state = .followsWindowActiveState
        tintView.resolvesStyleWithEffectiveAppearance = true
        for subview in [materialView, tintView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: trailingAnchor),
                subview.topAnchor.constraint(equalTo: topAnchor),
                subview.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeMainThread { self?.updateTint() }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarBackdropView: Bad initializer")
    }

    deinit {
        accessibilityObserver.map(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    /// Reduce Transparency turns the material solid grey, so the tint goes opaque and the theme colour holds.
    private func updateTint() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let opacity = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : (isDark ? tintOpacity.dark : tintOpacity.light)
        tintView.backgroundColor = tint.withAlphaComponent(opacity)
    }
}

/// A one-point border and soft shadow just outside a rounded panel: the page beside the sidebar, or the sidebar over the page.
final class TabSidebarPageCardView: NSView {

    /// The window's own corner radius, so the page's leading corners mirror its trailing ones.
    static var cornerRadius: CGFloat {
        if #available(macOS 26, *) { 17.5 } else { 10 }
    }
    private let borderLayer = CAShapeLayer()

    /// Draws both the border and the shadow.
    var color: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    init(shadowRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowOffset = .zero
        layer?.shadowRadius = shadowRadius
        layer?.shadowOpacity = 1
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1
        layer?.addSublayer(borderLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("TabSidebarPageCardView: Bad initializer")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        super.updateLayer()
        var resolved = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        layer?.shadowColor = resolved
        borderLayer.strokeColor = resolved
    }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        let outline = bounds.insetBy(dx: -0.5, dy: -0.5)
        borderLayer.path = CGPath(roundedRect: outline, cornerWidth: Self.cornerRadius + 0.5, cornerHeight: Self.cornerRadius + 0.5, transform: nil)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private extension NSView {

    enum Edge { case top, bottom }

    /// Rounds one leading corner with a mask that reaches far past the other edges, so shadows and popovers
    /// drawn outside the view's bounds aren't clipped.
    func roundLeadingCorner(_ edge: Edge, radius: CGFloat) {
        wantsLayer = true
        guard let layer else { return }
        guard radius > 0 else {
            layer.mask = nil
            return
        }
        let reach: CGFloat = 10_000
        let isTop = (edge == .top) != isFlipped
        let cornerY = isTop ? bounds.maxY : bounds.minY
        let inward: CGFloat = isTop ? -1 : 1
        let path = CGMutablePath()
        path.addRect(CGRect(x: bounds.minX, y: -reach, width: reach, height: 2 * reach))
        // The square outside the arc, cut out with the even-odd rule.
        path.move(to: CGPoint(x: bounds.minX, y: cornerY))
        path.addLine(to: CGPoint(x: bounds.minX + radius, y: cornerY))
        path.addArc(tangent1End: CGPoint(x: bounds.minX, y: cornerY),
                    tangent2End: CGPoint(x: bounds.minX, y: cornerY + inward * radius),
                    radius: radius)
        path.closeSubpath()
        let mask = (layer.mask as? CAShapeLayer) ?? CAShapeLayer()
        mask.fillRule = .evenOdd
        mask.path = path
        mask.frame = layer.bounds
        layer.mask = mask
    }
}
