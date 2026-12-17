//
//  MainViewController+DuckAIPlaces.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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

import Combine
import Core
import DesignResourcesKit
import DesignResourcesKitIcons
import FoundationExtensions
import UIKit

/// Lets chrome that knows nothing about the main view controller ask for a place.
@MainActor
protocol DuckAIPlaceRouting: AnyObject {
    func switchPlace(to place: DuckAIPlace)
    func showChats()
}

@MainActor
enum DuckAIPlaceRouter {
    static weak var current: DuckAIPlaceRouting?
}

/// Which web tab the globe returns to.
@MainActor
final class DuckAIPlacesState {
    static let shared = DuckAIPlacesState()
    var lastWebTabUID: String?
    @Published var place: DuckAIPlace = .web
    /// Spelled out where the user is choosing what to do next: a new tab, a new chat, or typing.
    @Published var spellsOutToggle = false
    /// On a blank start: a New Tab or a new chat.
    @Published var isAtFreshStart = false
    /// Marks the globe while a chat that came from a still-open page is on screen.
    @Published var marksWeb = false
    /// The page a chat was opened in Duck.ai from, so it can go back there.
    var backToPage: BackToPage?
    var pendingBackToPage: BackToPage?
    /// Pages opened from chats, parked beside Duck.ai while the sources sheet is closed.
    var parkedPages: [DuckAIParkedPage] = []
    /// The chat the parked pages came from; nil while that chat has no ID yet.
    var parkedPagesChatID: String?
    /// Pages parked on a new chat wait for its ID until another chat is loaded.
    var parkedPagesAwaitChatID = false
    /// Pages just closed all at once, kept a few seconds for Undo.
    var recentlyClosedPages: [DuckAIParkedPage] = []
    /// A web tab opened from the sources sheet, which offers a way back to the chat.
    var backToChatTabUID: String?
    /// Set when the user left Web from the focused address bar, so coming back picks up where they were.
    var resumesWebFocus = false
    var carriedWebText: String?
    /// Each tab's tucked chat, as the way back to it shows it.
    var tuckedChatPreviews: [String: TuckedChatPreview] = [:]

    struct TuckedChatPreview {
        let title: String
        let snippet: String?
    }

    struct BackToPage {
        let tabUID: String
        let host: String
        var chatID: String?
    }
}

extension MainViewController: DuckAIPlaceRouting {

    var duckAIPlaceTab: Tab? {
        tabManager.currentTabsModel.tabs.first { $0.isAITab }
    }

    var currentPlace: DuckAIPlace {
        currentTab?.isAITab == true ? .duckAI : .web
    }

    func switchPlace(to place: DuckAIPlace) {
        guard place != currentPlace else { return }
        DuckAIPlacesPrototype.logger.debug("Switching to \(String(describing: place), privacy: .public)")
        let carried = typingToCarry()
        rememberCurrentWebTab()
        dismissOmniBar(animated: false)
        switch place {
        case .duckAI:
            if let placeTab = duckAIPlaceTab {
                animatePlaceSwitch(to: place) {
                    self.selectTab(placeTab)
                    guard let carried else { return }
                    self.unifiedToggleInputCoordinator?.activateInput()
                    if !carried.isEmpty { self.unifiedToggleInputCoordinator?.setText(carried) }
                }
            } else {
                openAIChat(source: .addressBarIcon)
            }
        case .web:
            if carried != nil { DuckAIPlacesState.shared.resumesWebFocus = true }
            animatePlaceSwitch(to: place) {
                self.showLastWebTab()
                self.resumeWebFocusIfNeeded(carrying: carried ?? "")
            }
        }
    }

    /// What the user was typing when they switched; nil when the keyboard was down.
    private func typingToCarry() -> String? {
        guard let coordinator = unifiedToggleInputCoordinator, coordinator.isInputEditing else { return nil }
        if currentPlace == .web && isAddressFieldUntouched { return "" }
        return coordinator.currentText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Opens the Duck.ai place on a fresh chat, as the NTP "Duck.ai" button does.
    func startNewChatInDuckAIPlace() {
        let hadPlaceTab = duckAIPlaceTab != nil
        switchPlace(to: .duckAI)
        if hadPlaceTab { startNewChat(in: currentTab) }
    }

    private func resumeWebFocusIfNeeded(carrying text: String = "") {
        let state = DuckAIPlacesState.shared
        guard state.resumesWebFocus else { return }
        state.resumesWebFocus = false
        guard presentedViewController == nil else { return }
        showBars()
        state.carriedWebText = text.isEmpty ? nil : text
        viewCoordinator.omniBar.beginEditing(animated: false)
    }

    /// A chat gets its ID and title after the page loads, so the chrome re-reads them as they arrive.
    func duckAIPlacesTabDidChange(_ tab: TabViewController) {
        guard DuckAIPlacesPrototype.isOn else { return }
        DuckAIChatActivity.shared.pageURLChanged(in: tab.webView)
        guard tab === currentTab else { return }
        publishCurrentPlace()
    }

    func publishCurrentPlace() {
        guard DuckAIPlacesPrototype.isOn else { return }
        let dbgT0 = CACurrentMediaTime()
        let state = DuckAIPlacesState.shared
        DuckAIPlacesPrototype.logger.debug("[DelayDbg] pp:let state = DuckAIPl +\(Int((CACurrentMediaTime() - dbgT0) * 1000), privacy: .public)ms")
        if state.place != currentPlace { state.place = currentPlace }
        DuckAIPlacesPrototype.logger.debug("[DelayDbg] pp:if state.place != cu +\(Int((CACurrentMediaTime() - dbgT0) * 1000), privacy: .public)ms")
        publishToggleSpelling()
        DuckAIPlacesPrototype.logger.debug("[DelayDbg] pp:if state.spellsOutTo +\(Int((CACurrentMediaTime() - dbgT0) * 1000), privacy: .public)ms")
        refreshTuckedChatPill()
        DuckAIPlacesPrototype.logger.debug("[DelayDbg] pp:refreshTuckedChatPil +\(Int((CACurrentMediaTime() - dbgT0) * 1000), privacy: .public)ms")
        refreshBackToPageChip()
        DuckAIPlacesPrototype.logger.debug("[DelayDbg] pp:refreshBackToPageChi +\(Int((CACurrentMediaTime() - dbgT0) * 1000), privacy: .public)ms")
        refreshPagesPill()
        DuckAIPlacesPrototype.logger.debug("[DelayDbg] pp:refreshPagesPill() +\(Int((CACurrentMediaTime() - dbgT0) * 1000), privacy: .public)ms")
        refreshBackToChatPill()
        DuckAIPlacesPrototype.logger.debug("[DelayDbg] pp:refreshBackToChatPil +\(Int((CACurrentMediaTime() - dbgT0) * 1000), privacy: .public)ms")
        noteChatOnScreen()
        refreshChatTitle()
        refreshNewChatWelcome()
        preloadDuckAIPlaceIfNeeded()
    }

    /// Loads the Duck.ai place in the background while the browser is showing, so the first switch lands on a drawn chat.
    private func preloadDuckAIPlaceIfNeeded() {
        let dbgTab = duckAIPlaceTab
        DuckAIPlacesPrototype.logger.debug("[PlaceDbg] preload check place=\(String(describing: self.currentPlace), privacy: .public) tab=\(dbgTab != nil, privacy: .public) cached=\(dbgTab.flatMap { self.tabManager.controller(for: $0) } != nil, privacy: .public) link=\(dbgTab?.link?.url.absoluteString ?? "nil", privacy: .public) window=\(dbgTab.flatMap { self.tabManager.controller(for: $0)?.view.window } != nil, privacy: .public)")
        guard currentPlace == .web, let placeTab = duckAIPlaceTab, tabManager.controller(for: placeTab) == nil else { return }
        let controller = tabManager.controller(for: placeTab, createIfNeeded: true)
        DuckAIPlacesPrototype.logger.debug("[PlaceDbg] preload built=\(controller != nil, privacy: .public)")
        guard let controller else { return }
        parkBehindContent(controller.view)
    }

    /// WebKit doesn't render a web view outside a window, so the preloaded page waits behind the browser until it is shown.
    private func parkBehindContent(_ placeView: UIView) {
        placeView.frame = viewCoordinator.contentContainer.frame
        view.insertSubview(placeView, at: 0)
    }

    /// Lets the chats list know which chat the user is looking at, so its reply never shows as unseen.
    private func noteChatOnScreen() {
        let activity = DuckAIChatActivity.shared
        activity.isViewing = { [weak self] chatID in
            self?.currentPlace == .duckAI && self?.currentTab?.url?.duckAIChatID == chatID
        }
        guard currentPlace == .duckAI else { return }
        activity.markSeen(currentTab?.url?.duckAIChatID)
    }

    /// Spells the toggle out at a fresh start, and in Duck.ai while the user types, so the way back to the web stays in sight.
    private func publishToggleSpelling() {
        let state = DuckAIPlacesState.shared
        let fresh = isAtFreshStart
        let typingInDuckAI = currentPlace == .duckAI && unifiedToggleInputCoordinator?.isInputEditing == true
        if state.isAtFreshStart != fresh { state.isAtFreshStart = fresh }
        let spellsOut = fresh || typingInDuckAI
        if state.spellsOutToggle != spellsOut { state.spellsOutToggle = spellsOut }
    }

    private var isAtFreshStart: Bool {
        switch currentPlace {
        case .web: currentTab?.tabModel.link == nil
        case .duckAI: isCurrentTabBlankDuckAIChat
        }
    }

    func showChats() {
        openAIChatHistory(source: .addressBar)
    }

    func rememberCurrentWebTab() {
        guard let tab = tabManager.currentTabsModel.currentTab, !tab.isAITab else { return }
        DuckAIPlacesState.shared.lastWebTabUID = tab.uid
    }

    /// Loads a Duck.ai address into the Duck.ai place, so a chat never becomes a tab of its own.
    /// Returns false when there is no place yet and the caller should build it.
    func loadIntoDuckAIPlace(_ url: URL, completion: ((Tab) -> Void)?) -> Bool {
        guard DuckAIPlacesPrototype.isOn, url.isDuckAIURL else { return false }
        let state = DuckAIPlacesState.shared
        state.backToPage = state.pendingBackToPage.map { DuckAIPlacesState.BackToPage(tabUID: $0.tabUID, host: $0.host, chatID: url.duckAIChatID) }
        state.pendingBackToPage = nil
        state.parkedPagesAwaitChatID = false
        guard let placeTab = duckAIPlaceTab else {
            rememberCurrentWebTab()
            return false
        }
        if currentTab?.tabModel !== placeTab {
            rememberCurrentWebTab()
            animatePlaceSwitch(to: .duckAI) { self.selectTab(placeTab) }
        }
        let placeURL = fullScreenChatURL(for: url)
        DuckAIPlacesPrototype.logger.debug("[PlaceDbg] load into place: \(placeURL.absoluteString, privacy: .public) currentIsPlace=\(self.currentTab?.tabModel === placeTab, privacy: .public)")
        loadUrl(placeURL)
        completion?(placeTab)
        return true
    }

    /// A chat handed over from a page's sheet carries the sheet's layout; the place shows it full screen.
    private func fullScreenChatURL(for url: URL) -> URL {
        guard let chatID = url.duckAIChatID, let placeController = currentTab else { return url }
        return placeController.aiChatContentHandler
            .buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
            .withChatID(chatID)
    }

    private func showLastWebTab() {
        let model = tabManager.currentTabsModel
        let webTabs = model.tabs.filter { !$0.isAITab }
        if let tab = webTabs.first(where: { $0.uid == DuckAIPlacesState.shared.lastWebTabUID }) ?? webTabs.last {
            selectTab(tab)
        } else {
            newTab(allowingKeyboard: false, entrance: .followsSwipe)
        }
    }

    // MARK: - Switch animation

    /// The page being left settles back and dims while the live arriving place grows in from its side of the toggle.
    /// The arriving place stays live, so anything it finishes after the switch (focus, input, page render) moves with it.
    private func animatePlaceSwitch(to place: DuckAIPlace, _ switchPlace: () -> Void) {
        guard view.window != nil, let host = view.superview,
              let leaving = view.snapshotView(afterScreenUpdates: false) else {
            return switchPlace()
        }
        UIView.performWithoutAnimation {
            switchPlace()
            view.layoutIfNeeded()
        }

        let stage = makePlaceSwitchStage(showing: leaving, in: host)
        let dim = stage.subviews.last ?? UIView()

        if UIAccessibility.isReduceMotionEnabled {
            view.alpha = 0
            UIView.animate(withDuration: 0.25, animations: { self.view.alpha = 1 }, completion: { _ in stage.removeFromSuperview() })
            return
        }

        let width = view.bounds.width
        let direction: CGFloat = place == .duckAI ? 1 : -1
        let radius = view.window?.screen.displayCornerRadius ?? 0
        setPlaceCardCorners(radius, on: view.layer)
        setPlaceCardCorners(radius, on: leaving.layer)
        view.transform = CGAffineTransform(translationX: direction * width * 0.3, y: 0).scaledBy(x: 0.86, y: 0.86)

        let spring = UISpringTimingParameters(dampingRatio: 0.9, initialVelocity: .zero)
        let animator = UIViewPropertyAnimator(duration: 0.42, timingParameters: spring)
        animator.addAnimations {
            self.view.transform = .identity
            leaving.transform = CGAffineTransform(translationX: -direction * width * 0.1, y: 0).scaledBy(x: 0.94, y: 0.94)
            dim.alpha = 0.3
        }
        animator.addCompletion { _ in
            self.setPlaceCardCorners(0, on: self.view.layer)
            stage.removeFromSuperview()
        }
        animator.startAnimation()
    }

    /// A black backdrop under the main view holding the page being left, with a dimming layer on top.
    private func makePlaceSwitchStage(showing leaving: UIView, in host: UIView) -> UIView {
        let stage = UIView(frame: view.frame)
        stage.backgroundColor = .black
        stage.isUserInteractionEnabled = false
        let dim = UIView(frame: stage.bounds)
        dim.backgroundColor = .black
        dim.alpha = 0
        leaving.frame = stage.bounds
        [leaving, dim].forEach(stage.addSubview)
        host.insertSubview(stage, belowSubview: view)
        return stage
    }

    private func setPlaceCardCorners(_ radius: CGFloat, on layer: CALayer) {
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        layer.masksToBounds = radius > 0
    }
}

private extension UIScreen {
    /// The rounded corner of the display, so the growing page reads as a whole screen.
    var displayCornerRadius: CGFloat {
        (value(forKey: "_displayCornerRadius") as? CGFloat) ?? 44
    }
}

// MARK: - Tucked chat

extension MainViewController {

    private static var tuckedChatPillKey: UInt8 = 0

    private var tuckedChatPill: DuckAITuckedChatPill {
        if let pill = objc_getAssociatedObject(self, &Self.tuckedChatPillKey) as? DuckAITuckedChatPill { return pill }
        let pill = DuckAITuckedChatPill()
        pill.isHidden = true
        pill.alpha = 0
        pill.addAction(UIAction { [weak self] _ in self?.reopenTuckedChat() }, for: .touchUpInside)
        pinAsBottomTab(pill)
        objc_setAssociatedObject(self, &Self.tuckedChatPillKey, pill, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return pill
    }

    /// Shows the page's chat as a pill while it is swiped away, so it is clearly kept with this tab.
    func refreshTuckedChatPill() {
        guard DuckAIPlacesPrototype.isOn else { return }
        let shows = currentPlace == .web
            && currentTab?.hasContextualChatToReopen == true
            && !isContextualSurfacePresented
            && presentedViewController == nil
            && unifiedToggleInputCoordinator?.isInputEditing != true
        if shows, let tab = currentTab {
            tuckedChatPill.title = tuckedChatTitle(for: tab)
            view.bringSubviewToFront(tuckedChatPill)
            readTuckedChatPreview(of: tab)
        }
        tuckedChatPill.setShown(shows, animated: view.window != nil)
        liftChromeAboveBottomTab()
    }

    /// The chat's own title once it is known, otherwise what the chat is about.
    func tuckedChatTitle(for tab: TabViewController) -> String {
        if let preview = DuckAIPlacesState.shared.tuckedChatPreviews[tab.tabModel.uid] { return preview.title }
        let pageTitle = tab.tabModel.link?.displayTitle ?? tab.url?.host ?? ""
        return pageTitle.isEmpty ? "Chat about this page" : "Chat about \(pageTitle)"
    }

    private func readTuckedChatPreview(of tab: TabViewController) {
        let uid = tab.tabModel.uid
        tab.aiChatContextualSheetCoordinator.sheetViewController?.readPlacesChatPreview { [weak self] title, snippet in
            guard let self, let title = title?.trimmingCharacters(in: .whitespaces), !title.isEmpty, title != "Duck.ai" else { return }
            let cleanTitle = title.hasSuffix(" - Duck.ai") ? String(title.dropLast(10)) : title
            DuckAIPlacesState.shared.tuckedChatPreviews[uid] = .init(title: cleanTitle, snippet: snippet?.isEmpty == true ? nil : snippet)
            guard self.currentTab?.tabModel.uid == uid else { return }
            self.tuckedChatPill.title = cleanTitle
        }
    }

    private func reopenTuckedChat() {
        guard let tab = currentTab else { return }
        tuckedChatPill.setShown(false, animated: true)
        tab.presentContextualAIChatSheet(from: self)
    }
}

// MARK: - Back to Page

extension MainViewController {

    private static var backToPageChipKey: UInt8 = 0

    /// Called as a page's chat opens in Duck.ai, so the chat can find its page again.
    func noteChatLeavingPage(_ tab: TabViewController) {
        guard DuckAIPlacesPrototype.isOn else { return }
        DuckAIPlacesState.shared.pendingBackToPage = .init(tabUID: tab.tabModel.uid, host: tab.url?.host?.droppingWwwPrefix() ?? "")
    }

    private var backToPageChip: DuckAIBackToPageChip {
        if let chip = objc_getAssociatedObject(self, &Self.backToPageChipKey) as? DuckAIBackToPageChip { return chip }
        let chip = DuckAIBackToPageChip()
        chip.isHidden = true
        chip.addAction(UIAction { [weak self] _ in self?.goBackToPage() }, for: .touchUpInside)
        view.addSubview(chip)
        NSLayoutConstraint.activate([
            chip.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            chip.topAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.bottomAnchor, constant: 6),
        ])
        objc_setAssociatedObject(self, &Self.backToPageChipKey, chip, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return chip
    }

    func refreshBackToPageChip() {
        guard DuckAIPlacesPrototype.isOn else { return }
        let backToPage = DuckAIPlacesState.shared.backToPage
        let pageExists = backToPage.map { page in
            tabManager.currentTabsModel.tabs.contains { $0.uid == page.tabUID } && isShowingChat(page.chatID)
        } ?? false
        let shows = currentPlace == .duckAI && pageExists && presentedViewController == nil
        if shows, let backToPage {
            backToPageChip.host = backToPage.host
            view.bringSubviewToFront(backToPageChip)
        }
        backToPageChip.isHidden = !shows
        let marksWeb = currentPlace == .duckAI && pageExists
        if DuckAIPlacesState.shared.marksWeb != marksWeb { DuckAIPlacesState.shared.marksWeb = marksWeb }
    }

    /// Takes the chat back to the page it came from and reopens it there.
    /// The chip belongs to the one chat that left its page; another chat in Duck.ai has no page to go back to.
    private func isShowingChat(_ chatID: String?) -> Bool {
        guard let chatID else { return true }
        return currentTab?.url?.duckAIChatID == chatID
    }

    private func goBackToPage() {
        guard let page = DuckAIPlacesState.shared.backToPage,
              let pageTab = tabManager.currentTabsModel.tabs.first(where: { $0.uid == page.tabUID }) else { return }
        let chatURL = currentTab?.url
        let leftPlace = currentTab
        DuckAIPlacesState.shared.backToPage = nil
        backToPageChip.isHidden = true
        animatePlaceSwitch(to: .web) { self.selectTab(pageTab) }
        guard let controller = currentTab, controller.tabModel === pageTab else { return }
        if let chatID = chatURL?.duckAIChatID {
            pageTab.contextualChatURL = sheetChatURL(forChatID: chatID, in: controller).absoluteString
        }
        startNewChat(in: leftPlace)
        controller.presentContextualAIChatSheet(from: self)
    }

    private func sheetChatURL(forChatID chatID: String, in pageController: TabViewController) -> URL {
        pageController.aiChatContentHandler
            .buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
            .appendingParameter(name: "placement", value: "sidebar")
            .withChatID(chatID)
    }

    /// The chat now lives with its page, so the Duck.ai place starts a new one instead of keeping a copy.
    private func startNewChat(in placeController: TabViewController?) {
        guard let placeController, placeController.tabModel.isAITab else { return }
        let newChatURL = placeController.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
        placeController.load(url: newChatURL)
    }
}

// MARK: - Ask Duck.ai while typing

extension MainViewController {

    private static var askDuckAIPillKey: UInt8 = 0

    private var askDuckAIPill: UIButton {
        if let pill = objc_getAssociatedObject(self, &Self.askDuckAIPillKey) as? UIButton { return pill }
        var configuration = UIButton.Configuration.filled()
        configuration.title = "Ask Duck.ai"
        configuration.image = DesignSystemImages.Glyphs.Size16.aiChat.withRenderingMode(.alwaysTemplate)
        configuration.imagePadding = 6
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = UIColor(designSystemColor: .surfaceTertiary)
        configuration.baseForegroundColor = UIColor(designSystemColor: .accentPrimary)
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 16)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = UIFont.daxSubheadSemibold()
            return attributes
        }
        let pill = UIButton(configuration: configuration)
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.layer.shadowColor = UIColor.black.cgColor
        pill.layer.shadowOpacity = 0.12
        pill.layer.shadowRadius = 8
        pill.layer.shadowOffset = CGSize(width: 0, height: 2)
        pill.isHidden = true
        pill.alpha = 0
        pill.addAction(UIAction { [weak self] _ in self?.performKeyboardPillAction() }, for: .touchUpInside)
        view.addSubview(pill)
        let aboveKeyboard = pill.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12)
        aboveKeyboard.priority = .defaultHigh
        NSLayoutConstraint.activate([
            pill.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            aboveKeyboard,
            pill.bottomAnchor.constraint(lessThanOrEqualTo: viewCoordinator.toolbar.topAnchor, constant: -12),
        ])
        objc_setAssociatedObject(self, &Self.askDuckAIPillKey, pill, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return pill
    }

    private static var drawerKey: UInt8 = 0
    private static var drawerAnchorKey: UInt8 = 0

    /// True while the field still shows the page's own address, so the user has not typed anything yet.
    private var isAddressFieldUntouched: Bool {
        guard let coordinator = unifiedToggleInputCoordinator else { return true }
        let text = coordinator.currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let url = currentTab?.url else { return true }
        return [url.absoluteString, url.host ?? "", url.host?.droppingWwwPrefix() ?? "", url.searchQuery ?? ""].contains(text)
    }

    private var isEditingWebAddress: Bool {
        guard let coordinator = unifiedToggleInputCoordinator else { return false }
        return currentPlace == .web && coordinator.isInputEditing && coordinator.inputMode == .search
    }

    private var drawerContent: DuckAIAddressBarDrawer.Content? {
        guard isEditingWebAddress, isAddressFieldUntouched,
              let tab = currentTab, tab.tabModel.link != nil else { return nil }
        if tab.url?.isDuckDuckGoSearch == true { return .continueSearch }
        guard tab.hasContextualChatToReopen else { return .askAboutPage }
        let snippet = DuckAIPlacesState.shared.tuckedChatPreviews[tab.tabModel.uid]?.snippet
        return .pageChat(title: tuckedChatTitle(for: tab), snippet: snippet)
    }

    private var drawer: DuckAIAddressBarDrawer {
        if let drawer = objc_getAssociatedObject(self, &Self.drawerKey) as? DuckAIAddressBarDrawer { return drawer }
        let drawer = DuckAIAddressBarDrawer()
        drawer.isHidden = true
        drawer.onAskAboutPage = { [weak self] in self?.askAboutCurrentPage(attachingPage: true) }
        drawer.onOpenPageChat = { [weak self] in self?.askAboutCurrentPage(attachingPage: false) }
        drawer.onNewPageChat = { [weak self] in self?.startNewChatAboutCurrentPage() }
        drawer.onContinueSearch = { [weak self] in self?.continueCurrentSearchInDuckAI() }
        drawer.onBackToChat = { [weak self] in
            self?.dismissOmniBar(animated: false)
            self?.goBackToChat()
        }
        view.addSubview(drawer)
        NSLayoutConstraint.activate([
            drawer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            drawer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
        ])
        objc_setAssociatedObject(self, &Self.drawerKey, drawer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return drawer
    }

    /// Hangs the drawer under the input card. The card is rebuilt with the input, which drops the old
    /// constraint, so the anchor is renewed whenever it is no longer active.
    @discardableResult
    private func anchorDrawerBelowInputCard() -> Bool {
        let existing = objc_getAssociatedObject(self, &Self.drawerAnchorKey) as? NSLayoutConstraint
        if existing?.isActive == true { return true }
        guard let inputViewController = viewCoordinator.unifiedToggleInputViewController else { return false }
        let top = drawer.topAnchor.constraint(equalTo: inputViewController.cardBottomAnchor,
                                              constant: DuckAIAddressBarDrawer.gapBelowField)
        top.isActive = true
        objc_setAssociatedObject(self, &Self.drawerAnchorKey, top, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return true
    }

    /// Offers Duck.ai from the focused address bar: the page in a drawer, typed words in a small pill.
    func refreshAskDuckAIPill() {
        guard DuckAIPlacesPrototype.isOn else { return }
        publishToggleSpelling()
        refreshAddressBarDrawer()
        refreshFocusedHeader()
        refreshTuckedChatPill()
        refreshFieldLeadingIcon()
        let shows = isEditingWebAddress && !isAddressFieldUntouched
        let pill = askDuckAIPill
        if shows { view.bringSubviewToFront(pill) }
        guard shows != !pill.isHidden else { return }
        if shows { pill.isHidden = false }
        UIView.animate(withDuration: 0.2, animations: {
            pill.alpha = shows ? 1 : 0
            pill.transform = shows ? .identity : CGAffineTransform(scaleX: 0.9, y: 0.9)
        }, completion: { _ in
            if !shows { pill.isHidden = true }
        })
    }

    private static var pageBlurKey: UInt8 = 0
    private static var focusedHeaderKey: UInt8 = 0

    private var focusedHeader: DuckAIFocusedHeaderView {
        if let header = objc_getAssociatedObject(self, &Self.focusedHeaderKey) as? DuckAIFocusedHeaderView { return header }
        let header = DuckAIFocusedHeaderView()
        header.isHidden = true
        header.alpha = 0
        header.onClose = { [weak self] in
            DuckAIPlacesPrototype.logger.debug("[HeaderDbg] close tapped, coordinator=\(self?.unifiedToggleInputCoordinator != nil, privacy: .public)")
            self?.unifiedToggleInputCoordinator?.requestInlineDismiss()
        }
        header.onPlaceSelected = { [weak self] place in self?.focusedHeaderDidSelect(place) }
        header.onHidden = { [weak self] in self?.restingPlaceToggle?.alpha = 1 }
        view.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: DuckAIPlacesPrototype.focusedHeaderSideMargin),
            header.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -DuckAIPlacesPrototype.focusedHeaderSideMargin),
            // The safe area, not the input container: the container moves while focus animates, the header must not.
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: DuckAIPlacesPrototype.focusedHeaderTopMargin),
        ])
        objc_setAssociatedObject(self, &Self.focusedHeaderKey, header, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return header
    }

    private static var tapProbeKey: UInt8 = 0

    private func installTapProbeIfNeeded() {
        guard objc_getAssociatedObject(self, &Self.tapProbeKey) == nil, let window = view.window else { return }
        let probe = UITapGestureRecognizer(target: self, action: #selector(logTapOwner(_:)))
        probe.cancelsTouchesInView = false
        probe.delaysTouchesBegan = false
        probe.delaysTouchesEnded = false
        probe.delegate = TapProbeDelegate.shared
        window.addGestureRecognizer(probe)
        objc_setAssociatedObject(self, &Self.tapProbeKey, probe, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    @objc private func logTapOwner(_ probe: UITapGestureRecognizer) {
        guard let window = probe.view else { return }
        var chain: [String] = []
        var current = window.hitTest(probe.location(in: window), with: nil)
        while let node = current, chain.count < 8 {
            chain.append("\(type(of: node))(a=\(node.alpha) h=\(node.isHidden))")
            current = node.superview
        }
        DuckAIPlacesPrototype.logger.debug("[HeaderDbg] tap at \(String(describing: probe.location(in: window)), privacy: .public) owner=\(chain.joined(separator: " < "), privacy: .public)")
    }

    private func refreshFocusedHeader() {
        installTapProbeIfNeeded()
        let shows = currentPlace == .web && unifiedToggleInputCoordinator?.isInputEditing == true
        if shows {
            view.bringSubviewToFront(focusedHeader)
            restingPlaceToggle?.alpha = 0
        }
        focusedHeader.setShown(shows, animated: currentPlace == .web)
        logHeaderHitOwner()
    }

    /// The omnibar's switch; the focused header grows from the same spot and hands it back when it shrinks.
    private var restingPlaceToggle: DuckAIPlaceToggleView? {
        (viewCoordinator.omniBar.barView as? DefaultOmniBarView)?.placeToggle
    }

    /// Leaving the focused field: the header shrinks with the field rather than after it has landed.
    func placesFocusWillEnd() {
        guard DuckAIPlacesPrototype.isOn else { return }
        focusedHeader.setShown(false, animated: true)
        unifiedToggleInputCoordinator?.placesFocusWillEnd()
        (newTabPageViewController as? RedesignedNewTabPageViewController)?.revealRestingHeaderButtons()
    }

    /// The resting field's icons cross-fade with the focused field's while the field travels between the two.
    func beginPlacesOmnibarIconHandoff(toInput: Bool, duration: TimeInterval) {
        guard DuckAIPlacesPrototype.isOn, !viewCoordinator.addressBarPosition.isBottom,
              viewCoordinator.newTabPageInputPresentation.transition != .inlineInput,
              let barView = viewCoordinator.omniBar.barView as? DefaultOmniBarView,
              let input = viewCoordinator.unifiedToggleInputViewController,
              let collection = viewCoordinator.navigationBarCollectionView else { return }
        barView.setPlacesHandoffChromeHidden(true)
        barView.placeToggle?.alpha = 0
        collection.alpha = 1
        viewCoordinator.navigationBarContainer.bringSubviewToFront(collection)
        barView.setIconContainersAlpha(toInput ? 1 : 0)
        input.setPlacesFieldIconsAlpha(toInput ? 0 : 1)
        UIView.animate(withDuration: duration * 0.6, delay: toInput ? 0 : duration * 0.4,
                       options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            barView.setIconContainersAlpha(toInput ? 0 : 1)
            input.setPlacesFieldIconsAlpha(toInput ? 1 : 0)
        } completion: { [weak self] _ in
            barView.setPlacesHandoffChromeHidden(false)
            input.setPlacesFieldIconsAlpha(1)
            guard toInput, let self, self.unifiedToggleInputCoordinator?.isInputEditing == true else { return }
            collection.alpha = 0
            barView.setIconContainersAlpha(1)
            self.viewCoordinator.navigationBarContainer.bringSubviewToFront(self.viewCoordinator.unifiedToggleInputContainer)
        }
    }

    private func logHeaderHitOwner() {
        let header = focusedHeader
        let point = header.convert(CGPoint(x: 22, y: 22), to: view)
        let owner = view.hitTest(point, with: nil)
        var chain: [String] = []
        var current = owner
        while let node = current, chain.count < 6 { chain.append(String(describing: type(of: node))); current = node.superview }
        let container = viewCoordinator.unifiedToggleInputContainer
        DuckAIPlacesPrototype.logger.debug("[LayoutDbg] container=\(String(describing: container?.frame), privacy: .public) safe=\(String(describing: self.view.safeAreaInsets), privacy: .public) extra=\(String(describing: self.additionalSafeAreaInsets), privacy: .public) kb=\(String(describing: self.view.keyboardLayoutGuide.layoutFrame), privacy: .public) navBar=\(String(describing: self.viewCoordinator.navigationBarContainer.frame), privacy: .public) ty=\(container?.transform.ty ?? -1, privacy: .public) navTy=\(self.viewCoordinator.navigationBarContainer.transform.ty, privacy: .public) cons=\((container?.superview?.constraints ?? []).filter { $0.firstItem === container || $0.secondItem === container }.map { c in let other = (c.firstItem === container ? c.secondItem : c.firstItem) as? UIView; return "\(c.firstAttribute.rawValue)/\(c.secondAttribute.rawValue)=\(c.constant) \(other.map { String(describing: type(of: $0)) } ?? "nil")@\(other?.frame.debugDescription ?? "")" }.joined(separator: ","), privacy: .public)")
        DuckAIPlacesPrototype.logger.debug("[HeaderDbg] refresh hidden=\(header.isHidden, privacy: .public) alpha=\(header.alpha, privacy: .public) frame=\(String(describing: header.frame), privacy: .public) owner=\(chain.joined(separator: " < "), privacy: .public)")
    }

    /// The page's favicon while the field still shows its address, a magnifier once the user types.
    private func refreshFieldLeadingIcon() {
        guard let inputViewController = viewCoordinator.unifiedToggleInputViewController else { return }
        guard isEditingWebAddress else { return inputViewController.setPlacesLeadingIcon(nil, tinted: false) }
        if !isAddressFieldUntouched {
            return inputViewController.setPlacesLeadingIcon(DesignSystemImages.Glyphs.Size24.findSearch, tinted: true)
        }
        guard currentTab?.tabModel.link != nil, let host = currentTab?.url?.host else {
            return inputViewController.setPlacesLeadingIcon(nil, tinted: false)
        }
        let favicon = FaviconsHelper.loadFaviconSync(forDomain: host, usingCache: .tabs, useFakeFavicon: true).image
        inputViewController.setPlacesLeadingIcon(favicon, tinted: false)
    }

    private func continueCurrentSearchInDuckAI() {
        guard let query = currentTab?.url?.searchQuery else { return }
        dismissOmniBar(animated: false)
        openAIChat(source: .addressBarPrompt, query, autoSend: true)
    }

    /// On search results the focused field shows the query, not the results URL.
    func placesPrefilledText(for currentText: String?) -> String? {
        if let carried = DuckAIPlacesState.shared.carriedWebText {
            DuckAIPlacesState.shared.carriedWebText = nil
            return carried
        }
        guard DuckAIPlacesPrototype.isOn, let url = currentTab?.url, currentText == url.absoluteString,
              let query = url.searchQuery else { return currentText }
        return query
    }

    /// Picking Duck.ai while typing carries the words over as a new prompt.
    private func focusedHeaderDidSelect(_ place: DuckAIPlace) {
        DuckAIPlacesPrototype.logger.debug("[HeaderDbg] place selected \(String(describing: place), privacy: .public)")
        guard place == .duckAI else { return }
        let text = unifiedToggleInputCoordinator?.currentText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !isAddressFieldUntouched, !text.isEmpty else {
            switchPlace(to: .duckAI)
            DuckAIPlacesState.shared.resumesWebFocus = true
            return
        }
        dismissOmniBar(animated: false)
        openNewChat(prefilledText: text)
    }

    /// Opens a new chat with the words already in its input, ready to edit and send.
    private func openNewChat(prefilledText: String) {
        guard let currentTab else { return }
        let url = currentTab.aiChatContentHandler.buildQueryURL(query: nil, autoSend: false, flowType: .default, tools: nil)
        loadUrlInNewTab(url, inheritedAttribution: nil) { [weak self] tab in
            tab.duckAIEntrySource = .addressBarPrompt
            tab.newChatInputRequest = DuckAINewChatInputRequest(prefilledText: prefilledText)
            guard let self, let tabController = self.currentTab, tabController.tabModel === tab,
                  let coordinator = self.unifiedToggleInputCoordinator else { return }
            self.applyNewChatInputRequest(of: tabController, to: coordinator)
            self.applyAITabRefreshBehavior(.showCollapsed(expandAfterRefresh: true), coordinator: coordinator)
        }
    }

    private func refreshAddressBarDrawer() {
        let content = anchorDrawerBelowInputCard() ? drawerContent : nil
        if let content {
            drawer.setContent(content, backToChatTitle: backToChatTitle)
            if !drawer.isShown {
                view.insertSubview(drawer, belowSubview: viewCoordinator.navigationBarContainer)
                view.layoutIfNeeded()
            }
        }
        drawer.setShown(content != nil, animated: true)
        setPageBlurred(content != nil)
    }

    /// While the drawer is out, the page stays in view behind a blur instead of the logo screen.
    private func setPageBlurred(_ blurred: Bool) {
        let blur: UIVisualEffectView
        if let existing = objc_getAssociatedObject(self, &Self.pageBlurKey) as? UIVisualEffectView {
            blur = existing
        } else {
            guard blurred else { return }
            blur = UIVisualEffectView(effect: nil)
            blur.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(blurredPageTapped)))
            blur.frame = view.bounds
            blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            objc_setAssociatedObject(self, &Self.pageBlurKey, blur, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        let contentContainer = viewCoordinator.unifiedInputContentContainer!
        let focusedBackground = viewCoordinator.focusedStateBackground
        blur.isUserInteractionEnabled = blurred
        if blurred {
            let lowest = lowestOf(contentContainer, viewCoordinator.navigationBarContainer)
            view.insertSubview(blur, belowSubview: focusedBackground?.superview == view ? lowestOf(lowest, focusedBackground!) : lowest)
        }
        UIView.animate(withDuration: 0.25, animations: {
            blur.effect = blurred ? UIBlurEffect(style: .systemThinMaterial) : nil
            contentContainer.alpha = blurred ? 0 : 1
            focusedBackground?.alpha = blurred ? 0 : 1
        }, completion: { _ in
            if !blurred { blur.removeFromSuperview() }
        })
    }

    /// The page under the focused address bar is only a backdrop: tapping it closes the focus, as ✕ does.
    @objc private func blurredPageTapped() {
        unifiedToggleInputCoordinator?.requestInlineDismiss()
    }

    private func lowestOf(_ first: UIView, _ second: UIView) -> UIView {
        let firstIndex = view.subviews.firstIndex(of: first) ?? .max
        let secondIndex = view.subviews.firstIndex(of: second) ?? .max
        return firstIndex <= secondIndex ? first : second
    }

    private func performKeyboardPillAction() {
        askDuckAIWithTypedText()
    }

    private func startNewChatAboutCurrentPage() {
        guard let tab = currentTab else { return }
        tab.aiChatContextualSheetCoordinator.clearActiveChat(reason: .newChat)
        tab.tabModel.contextualChatURL = nil
        askAboutCurrentPage(attachingPage: true)
    }

    func askAboutCurrentPageFromMenu() {
        askAboutCurrentPage(attachingPage: true)
    }

    private func askAboutCurrentPage(attachingPage: Bool) {
        guard let tab = currentTab else { return }
        dismissOmniBar(animated: false)
        tab.presentContextualAIChatSheet(from: self, attachingPage: attachingPage)
    }

    private func askDuckAIWithTypedText() {
        guard let text = unifiedToggleInputCoordinator?.currentText.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return }
        DuckAIPlacesPrototype.logger.debug("Asking Duck.ai with the typed text")
        dismissOmniBar(animated: false)
        openAIChat(source: .addressBarPrompt, text, autoSend: true)
    }
}

// MARK: - Sources

extension MainViewController {

    private static var sourcesSheetKey: UInt8 = 0
    private static var pagesPillKey: UInt8 = 0
    private static var parkedPagesTabKey: UInt8 = 0
    private static var backToChatPillKey: UInt8 = 0
    private static var undoTimerKey: UInt8 = 0

    private var sourcesSheet: DuckAISourcesSheetViewController? {
        get { objc_getAssociatedObject(self, &Self.sourcesSheetKey) as? DuckAISourcesSheetViewController }
        set { objc_setAssociatedObject(self, &Self.sourcesSheetKey, newValue, .OBJC_ASSOCIATION_ASSIGN) }
    }

    /// A web link from a chat opens beside it in the sources sheet, so Duck.ai never spawns tabs.
    func openInSourcesSheet(_ url: URL) -> Bool {
        guard DuckAIPlacesPrototype.isOn, currentTab?.isAITab == true, !url.isDuckAIURL else { return false }
        if let sheet = sourcesSheet {
            sheet.open(url)
            return true
        }
        let state = DuckAIPlacesState.shared
        let parked = state.parkedPages.map(\.url).filter { $0 != url }
        presentSourcesSheet(pages: parked + [url], selecting: url)
        return true
    }

    private func presentSourcesSheet(pages: [URL], selecting url: URL?) {
        dismissOmniBar(animated: false)
        let sheet = DuckAISourcesSheetViewController(pages: pages, selecting: url)
        sheet.onFinish = { [weak self] kept, closed in self?.sourcesSheetDidFinish(keeping: kept, closed: closed) }
        sheet.onOpenInBrowser = { [weak self] url in self?.openSourceInBrowser(url) }
        sourcesSheet = sheet
        DuckAIPlacesState.shared.parkedPages = []
        pagesPill.setShown(false, animated: true)
        parkedPagesTab.setShown(false, animated: true)
        present(sheet, animated: true)
    }

    private func sourcesSheetDidFinish(keeping kept: [DuckAIParkedPage], closed: [DuckAIParkedPage]) {
        let state = DuckAIPlacesState.shared
        sourcesSheet = nil
        state.parkedPages = kept
        state.parkedPagesChatID = currentTab?.url?.duckAIChatID
        state.parkedPagesAwaitChatID = state.parkedPagesChatID == nil
        state.recentlyClosedPages = closed
        if !closed.isEmpty { scheduleUndoExpiry() }
        refreshPagesPill()
    }

    private func openSourceInBrowser(_ url: URL) {
        DuckAIPlacesPrototype.logger.debug("Opening a source in the browser")
        animatePlaceSwitch(to: .web) {
            self.loadUrlInNewTab(url, inheritedAttribution: nil, entrance: .followsSwipe) { tab in
                DuckAIPlacesState.shared.backToChatTabUID = tab.uid
                self.refreshBackToChatPill()
            }
        }
    }

    // MARK: Pages pill

    private var pagesPill: DuckAITuckedChatPill {
        if let pill = objc_getAssociatedObject(self, &Self.pagesPillKey) as? DuckAITuckedChatPill { return pill }
        let pill = DuckAITuckedChatPill()
        pill.icon = DesignSystemImages.Glyphs.Size16.globe
        pill.isHidden = true
        pill.alpha = 0
        pill.addAction(UIAction { [weak self] _ in self?.pagesPillTapped() }, for: .touchUpInside)
        pinAsBottomTab(pill)
        objc_setAssociatedObject(self, &Self.pagesPillKey, pill, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return pill
    }

    /// Parked pages wait as one tab above the Duck.ai input; right after Close All a pill offers Undo instead.
    func refreshPagesPill() {
        guard DuckAIPlacesPrototype.isOn else { return }
        let state = DuckAIPlacesState.shared
        let inDuckAI = currentPlace == .duckAI && sourcesSheet == nil && presentedViewController == nil
        let showsUndo = inDuckAI && !state.recentlyClosedPages.isEmpty
        bindParkedPagesToNewChatID()
        let showsPages = inDuckAI && !showsUndo && !state.parkedPages.isEmpty && isShowingParkedPagesChat()
        if showsUndo {
            pagesPill.title = state.recentlyClosedPages.count == 1 ? "Page closed · Undo" : "\(state.recentlyClosedPages.count) pages closed · Undo"
            pagesPill.icon = DesignSystemImages.Glyphs.Size16.arrowLeft
            view.bringSubviewToFront(pagesPill)
        }
        if showsPages {
            parkedPagesTab.setPages(state.parkedPages)
            view.bringSubviewToFront(parkedPagesTab)
        }
        let animated = view.window != nil
        pagesPill.setShown(showsUndo, animated: animated)
        parkedPagesTab.setShown(showsPages, animated: animated)
        liftChromeAboveBottomTab()
    }

    /// A new chat gets its ID once its first answer starts; its parked pages follow it from then on.
    private func bindParkedPagesToNewChatID() {
        let state = DuckAIPlacesState.shared
        guard state.parkedPagesAwaitChatID, let chatID = currentTab?.url?.duckAIChatID else { return }
        state.parkedPagesChatID = chatID
        state.parkedPagesAwaitChatID = false
    }

    /// Pages from a chat that never got an ID stay with new chats only.
    private func isShowingParkedPagesChat() -> Bool {
        let currentChatID = currentTab?.url?.duckAIChatID
        guard let owner = DuckAIPlacesState.shared.parkedPagesChatID else { return currentChatID == nil }
        return currentChatID == owner
    }

    private var parkedPagesTab: DuckAIParkedPagesTab {
        if let tab = objc_getAssociatedObject(self, &Self.parkedPagesTabKey) as? DuckAIParkedPagesTab { return tab }
        let tab = DuckAIParkedPagesTab()
        tab.isHidden = true
        tab.alpha = 0
        tab.onOpen = { [weak self] in self?.pagesPillTapped() }
        pinAsBottomTab(tab)
        objc_setAssociatedObject(self, &Self.parkedPagesTabKey, tab, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return tab
    }

    private func pagesPillTapped() {
        let state = DuckAIPlacesState.shared
        if !state.recentlyClosedPages.isEmpty {
            state.parkedPages = state.recentlyClosedPages
            state.recentlyClosedPages = []
            refreshPagesPill()
            return
        }
        guard !state.parkedPages.isEmpty else { return }
        presentSourcesSheet(pages: state.parkedPages.map(\.url), selecting: state.parkedPages.first?.url)
    }

    private func scheduleUndoExpiry() {
        (objc_getAssociatedObject(self, &Self.undoTimerKey) as? Timer)?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                DuckAIPlacesState.shared.recentlyClosedPages = []
                self?.refreshPagesPill()
            }
        }
        objc_setAssociatedObject(self, &Self.undoTimerKey, timer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    // MARK: Back to Chat

    private var backToChatPill: DuckAITuckedChatPill {
        if let pill = objc_getAssociatedObject(self, &Self.backToChatPillKey) as? DuckAITuckedChatPill { return pill }
        let pill = DuckAITuckedChatPill()
        pill.icon = DesignSystemImages.Glyphs.Size16.arrowLeft
        pill.title = "Back to Chat"
        pill.isHidden = true
        pill.alpha = 0
        pill.addAction(UIAction { [weak self] _ in self?.goBackToChat() }, for: .touchUpInside)
        view.addSubview(pill)
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pill.bottomAnchor.constraint(equalTo: viewCoordinator.toolbar.topAnchor, constant: -8),
        ])
        objc_setAssociatedObject(self, &Self.backToChatPillKey, pill, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return pill
    }

    func refreshBackToChatPill() {
        guard DuckAIPlacesPrototype.isOn else { return }
        backToChatPill.setShown(false, animated: false)
    }

    /// The chat this page was opened from, when the page still remembers it.
    var backToChatTitle: String? {
        guard isOnPageOpenedFromChat, let chatTab = duckAIPlaceTab else { return nil }
        guard chatTab.link?.url.duckAIChatID != nil, let title = chatTab.link?.title, !title.isEmpty else { return "New Chat" }
        return title.hasSuffix(" - Duck.ai") ? String(title.dropLast(10)) : title
    }

    private var isOnPageOpenedFromChat: Bool {
        guard let uid = DuckAIPlacesState.shared.backToChatTabUID else { return false }
        return currentPlace == .web && currentTab?.tabModel.uid == uid
    }

    private func goBackToChat() {
        backToChatPill.setShown(false, animated: true)
        switchPlace(to: .duckAI)
    }
}

private final class TapProbeDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = TapProbeDelegate()
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        DuckAIPlacesPrototype.logger.debug("[HeaderDbg] probe touch view=\(String(describing: touch.view.map { type(of: $0) }), privacy: .public) window=\(String(describing: touch.window.map { type(of: $0) }), privacy: .public)")
        return true
    }
}

// MARK: - New chat welcome

extension MainViewController {

    private static var newChatWelcomeKey: UInt8 = 0
    private static var newsDismissedKey: UInt8 = 0

    private var newChatWelcome: DuckAINewChatWelcomeView {
        if let welcome = objc_getAssociatedObject(self, &Self.newChatWelcomeKey) as? DuckAINewChatWelcomeView { return welcome }
        let welcome = DuckAINewChatWelcomeView()
        welcome.isHidden = true
        welcome.alpha = 0
        welcome.onChip = { [weak self] chip in self?.newChatWelcomeDidTap(chip) }
        welcome.onTryNews = { [weak self] in self?.aiChatTabChatHeaderDidTapNewVoiceChat() }
        welcome.onDismissNews = { [weak self] in
            guard let self else { return }
            objc_setAssociatedObject(self, &Self.newsDismissedKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            UIView.animate(withDuration: 0.25) { self.newChatWelcome.setNewsShown(false) }
        }
        view.insertSubview(welcome, aboveSubview: viewCoordinator.contentContainer)
        // Fills the gap above the input; just below the keyboard-riding bar (750) so it never pushes the input.
        let fillsDownToInput = welcome.bottomAnchor.constraint(equalTo: viewCoordinator.unifiedToggleInputContainer.topAnchor)
        fillsDownToInput.priority = .defaultHigh - 1
        NSLayoutConstraint.activate([
            welcome.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            welcome.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            welcome.topAnchor.constraint(equalTo: viewCoordinator.aiChatTabChatHeaderContainer.bottomAnchor),
            fillsDownToInput,
        ])
        objc_setAssociatedObject(self, &Self.newChatWelcomeKey, welcome, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return welcome
    }

    /// Duck.ai's top bar names the chat; a new chat has nothing to name yet.
    func refreshChatTitle() {
        let title = currentPlace == .duckAI && !isCurrentTabBlankDuckAIChat ? (currentTab?.title ?? currentTab?.tabModel.link?.title) : nil
        let chatTitle = title.map { $0.hasSuffix(" - Duck.ai") ? String($0.dropLast(10)) : $0 }
        aiChatTabChatHeaderView?.placesChatTitle = chatTitle == "Duck.ai" ? nil : chatTitle
    }

    /// A new chat starts on Duck.ai's own welcome, covering the page's, until something is asked.
    func refreshNewChatWelcome() {
        guard DuckAIPlacesPrototype.isOn else { return }
        let shows = currentPlace == .duckAI && isCurrentTabBlankDuckAIChat && presentedViewController == nil
        if shows {
            let newsDismissed = objc_getAssociatedObject(self, &Self.newsDismissedKey) as? Bool ?? false
            newChatWelcome.setNewsShown(!newsDismissed)
        }
        newChatWelcome.setShown(shows, animated: view.window != nil)
    }

    private func newChatWelcomeDidTap(_ chip: DuckAINewChatWelcomeView.Chip) {
        switch chip {
        case .chatSuggestions:
            unifiedToggleInputCoordinator?.activateInput()
        case .createImages:
            unifiedToggleInputCoordinator?.selectTool(.imageGeneration, createImageEntryPoint: .newChatHint)
            unifiedToggleInputCoordinator?.activateInput()
        case .voiceChat:
            aiChatTabChatHeaderDidTapNewVoiceChat()
        case .howItWorks:
            if let url = URL(string: "https://duckduckgo.com/duckduckgo-help-pages/duckai") { _ = openInSourcesSheet(url) }
        }
    }
}

// MARK: - Bottom tabs

extension MainViewController {

    private static var chromeLiftKey: UInt8 = 0

    private var bottomTabs: [UIView] {
        [tuckedChatPill, pagesPill, parkedPagesTab].filter { $0.superview != nil }
    }

    private static var bottomTabHeightKey: UInt8 = 0
    private static var pageEndKey: UInt8 = 0
    /// As in Mail, the toolbar floats this far above the page's rounded end.
    private static let toolbarAbovePageEnd: CGFloat = 12

    func pinAsBottomTab(_ tab: UIView) {
        view.addSubview(tab)
        let height = tab.heightAnchor.constraint(equalToConstant: DuckAIBottomTabBackground.height(bottomInset: 0))
        objc_setAssociatedObject(tab, &Self.bottomTabHeightKey, height, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        NSLayoutConstraint.activate([
            tab.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tab.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tab.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
        ])
    }

    private var pageEnd: (view: DuckAIPageEndView, height: NSLayoutConstraint) {
        if let existing = objc_getAssociatedObject(self, &Self.pageEndKey) as? PageEnd { return (existing.view, existing.height) }
        let pageEndView = DuckAIPageEndView()
        pageEndView.isHidden = true
        view.insertSubview(pageEndView, aboveSubview: viewCoordinator.contentContainer)
        let height = pageEndView.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            pageEndView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pageEndView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageEndView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
        ])
        objc_setAssociatedObject(self, &Self.pageEndKey, PageEnd(view: pageEndView, height: height), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return (pageEndView, height)
    }

    private final class PageEnd {
        let view: DuckAIPageEndView
        let height: NSLayoutConstraint
        init(view: DuckAIPageEndView, height: NSLayoutConstraint) { self.view = view; self.height = height }
    }

    /// Ends the page above whichever tab waits at the bottom edge, and raises the toolbar and the input with it.
    func liftChromeAboveBottomTab() {
        let showsTab = bottomTabs.contains { !$0.isHidden && $0.alpha > 0 }
        let systemInset = view.safeAreaInsets.bottom - additionalSafeAreaInsets.bottom
        let tabHeight = DuckAIBottomTabBackground.height(bottomInset: systemInset)
        let pageBottom = tabHeight + DuckAIBottomTabBackground.gap
        sizeBottomTabs(to: tabHeight)
        let lift = showsTab ? max(0, pageBottom - systemInset) : 0
        let glassWasLifted = viewCoordinator.toolbar.minimumFloatingBottomMargin > 0
        guard additionalSafeAreaInsets.bottom != lift || glassWasLifted != showsTab else { return }
        DuckAIPlacesPrototype.logger.debug("[PlaceDbg] chrome lift \(lift, privacy: .public)")
        additionalSafeAreaInsets.bottom = lift
        let pageEnd = self.pageEnd
        pageEnd.height.constant = pageBottom + DuckAIBottomTabBackground.cornerRadius
        if showsTab, pageEnd.view.isHidden {
            pageEnd.view.isHidden = false
            pageEnd.view.transform = CGAffineTransform(translationX: 0, y: DuckAIBottomTabBackground.hiddenOffset)
        }
        let applyLift = {
            self.view.layoutIfNeeded()
            self.keepToolbarGlass(above: showsTab ? pageBottom + Self.toolbarAbovePageEnd : 0)
            self.view.layoutIfNeeded()
            pageEnd.view.transform = showsTab ? .identity : CGAffineTransform(translationX: 0, y: DuckAIBottomTabBackground.hiddenOffset)
            self.viewCoordinator.applyAITabCollapsedBarFloatingOffset()
        }
        let finish: (Bool) -> Void = { _ in if !showsTab { pageEnd.view.isHidden = true } }
        guard view.window != nil else {
            applyLift()
            return finish(true)
        }
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState], animations: applyLift, completion: finish)
    }

    private func sizeBottomTabs(to height: CGFloat) {
        for tab in bottomTabs {
            (objc_getAssociatedObject(tab, &Self.bottomTabHeightKey) as? NSLayoutConstraint)?.constant = height
        }
    }

    /// The glass floats by its own margin from the device bottom; this sits it on top of the tab, one unit with it.
    private func keepToolbarGlass(above height: CGFloat) {
        viewCoordinator.toolbar?.minimumFloatingBottomMargin = height
        DuckAIPlacesPrototype.logger.debug("[PlaceDbg] glass margin \(height, privacy: .public)")
    }
}
