//
//  ContextMenuManager.swift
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

import AIChat
import AppKit
import BrowserServicesKit
import Combine
import Common
import DesignResourcesKitIcons
import Foundation
import FoundationExtensions
import OSLog
import PrivacyConfig
import WebKitExtensions

@MainActor
final class ContextMenuManager: NSObject {
    private var cancellables = Set<AnyCancellable>()

    private var onNewWindow: ((WKNavigationAction) -> NewWindowPolicyDecision?)?
    private var originalItems: [WKMenuItemIdentifier: NSMenuItem]?
    private var selectedText: String?
    private var linkURL: String?
    private var tabContent: Tab.TabContent?

    private var tabsPreferences: TabsPreferences
    private let isLoadedInSidebar: Bool
    private let internalUserDecider: InternalUserDecider
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private let aiChatLinkContextAttacher: AIChatLinkContextAttaching?
    private let aiChatSummarizer: AIChatSummarizing?
    private let aiChatTranslator: AIChatTranslating?
    private let tld: TLD

    private let selectionSkillActions: SelectionSkillActions
    private let selectionSkillPerformer: SelectionSkillPerforming?
    private let selectionToolsPixels: SelectionToolsInstrumentation
    private var selectionToolsAvailability = SelectionToolsAvailability.unavailable
    private var selectionReportPairing = SelectionMenuReportPairing()
    /// The open menu's separator above Search and its Duck.ai item, which a report landing while the menu is open can show or hide.
    private weak var duckAISeparator: NSMenuItem?
    private weak var duckAIItem: NSMenuItem?
    /// The Duck.ai item the pixel last counted as a menu opening. A report landing after its menu opened shows the same
    /// item again, and that menu still opened only once.
    private weak var countedDuckAIItem: NSMenuItem?
    private var isDuckAIItemInLinkMenu = false
    /// The selection the page last reported for the toolbar: one the user made, unlike the word or link WebKit selects
    /// under a right-click outside the selection.
    private var userSelectionText: String?
    /// `userSelectionText` as the last right-click or Control-click began, before the page saw it.
    private var userSelectionTextAtContextClick: String?

    private var isEmailAddress: Bool {
        guard let linkURL, let url = URL(string: linkURL) else {
            return false
        }
        return url.navigationalScheme == .mailto
    }

    private var isWebViewSupportedScheme: Bool {
        guard let linkURL, let scheme = URL(string: linkURL)?.scheme else {
            return false
        }
        return WKWebView.handlesURLScheme(scheme)
    }

    private var receivedScriptInitialization = false
    private var onWillShowContextMenu: (() -> Void)?

    fileprivate weak var webView: WKWebView?

    @MainActor
    init(contextMenuSubfeaturePublisher: some Publisher<ContextMenuSubfeature?, Never>,
         contentPublisher: some Publisher<Tab.TabContent, Never>,
         tabsPreferences: TabsPreferences,
         isLoadedInSidebar: Bool = false,
         internalUserDecider: InternalUserDecider,
         aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable,
         aiChatLinkContextAttacher: AIChatLinkContextAttaching? = nil,
         aiChatSummarizer: AIChatSummarizing? = nil,
         aiChatTranslator: AIChatTranslating? = nil,
         tld: TLD,
         selectionToolsAvailabilityPublisher: AnyPublisher<SelectionToolsAvailability, Never> = Just(.unavailable).eraseToAnyPublisher(),
         selectionToolsEventPublisher: AnyPublisher<SelectionToolsEvent, Never> = Empty().eraseToAnyPublisher(),
         selectionSkillActions: SelectionSkillActions? = nil,
         selectionSkillPerformer: SelectionSkillPerforming? = nil,
         selectionToolsPixels: SelectionToolsInstrumentation = SelectionToolsPixels()
    ) {
        self.tabsPreferences = tabsPreferences
        self.isLoadedInSidebar = isLoadedInSidebar
        self.internalUserDecider = internalUserDecider
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.aiChatLinkContextAttacher = aiChatLinkContextAttacher
        self.aiChatSummarizer = aiChatSummarizer
        self.aiChatTranslator = aiChatTranslator
        self.tld = tld
        self.selectionSkillActions = selectionSkillActions ?? NSApp.delegateTyped.selectionSkillActions
        self.selectionSkillPerformer = selectionSkillPerformer
        self.selectionToolsPixels = selectionToolsPixels
        super.init()

        contextMenuSubfeaturePublisher
            .sink { [weak self] contextMenuSubfeature in
                contextMenuSubfeature?.delegate = self
            }
            .store(in: &cancellables)

        contentPublisher
            .sink { [weak self] tabContent in
                self?.tabContent = tabContent
            }
            .store(in: &cancellables)

        selectionToolsAvailabilityPublisher
            .sink { [weak self] in self?.selectionToolsAvailability = $0 }
            .store(in: &cancellables)

        selectionToolsEventPublisher
            .sink { [weak self] in self?.selectionToolsEventReceived($0) }
            .store(in: &cancellables)
    }
}

extension ContextMenuManager: NewWindowPolicyDecisionMaking {

    func decideNewWindowPolicy(for navigationAction: WKNavigationAction) -> NewWindowPolicyDecision? {
        defer {
            onNewWindow = nil
        }
        return onNewWindow?(navigationAction)
    }

}

// MARK: Context Menu Modification
extension ContextMenuManager {

    /// Defines which functions will handle matching WebKit Menu Items
    private static let menuItemHandlers: [WKMenuItemIdentifier: ((ContextMenuManager) -> @MainActor (NSMenuItem, Int, NSMenu) -> Void)] = [
        .openLink: handleOpenLinkItem,
        .openLinkInNewWindow: handleOpenLinkInNewWindowItem,
        .downloadLinkedFile: handleDownloadLinkedFileItem,
        .downloadMedia: handleDownloadLinkedFileItem,
        .copyLink: handleCopyLinkItem,
        .copyImage: handleCopyImageItem,
        .openImageInNewWindow: handleOpenImageInNewWindowItem,
        .downloadImage: handleDownloadImageItem,
        .searchWeb: handleSearchWebItem,
        .reload: handleReloadItem,
        .openFrameInNewWindow: handleOpenFrameInNewWindowItem,
        .inspectElement: handleInspectElementItem,
        .shareMenu: handleShareItem
    ]

    private static let menuItemsHiddenWhileLocked: Set<WKMenuItemIdentifier> = [
        .goBack, .goForward, .reload,
        .openLink, .openLinkInNewWindow, .openImageInNewWindow, .openFrameInNewWindow, .openMediaInNewWindow,
        .downloadLinkedFile, .downloadImage, .downloadMedia,
        .searchWeb, .shareMenu
    ]

    private var mainViewController: MainViewController? {
        (webView?.window?.windowController as? MainWindowController)?.mainViewController
    }

    private var isCurrentWindowBurner: Bool {
        mainViewController?.isBurner ?? false
    }

    private func handleOpenLinkItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        guard let openLinkInNewWindowItem = originalItems?[.openLinkInNewWindow] else {
            assertionFailure("WKMenuItemIdentifierOpenLinkInNewWindow item not found")
            return
        }

        if isEmailAddress {
            menu.removeItem(at: index)
        } else if isWebViewSupportedScheme {
            menu.replaceItem(at: index, with: self.openLinkInNewTabMenuItem(from: openLinkInNewWindowItem,
                                                                            makeBurner: isCurrentWindowBurner))
        }
    }

    private func handleOpenLinkInNewWindowItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        if !isWebViewSupportedScheme {
            menu.removeItem(at: index)
        } else if isCurrentWindowBurner {
            let newFireWindowItem = self.openLinkInNewFireWindowMenuItem(from: item)
            menu.replaceItem(at: index, with: newFireWindowItem)
        } else {
            let newWindowItem = self.openLinkInNewWindowMenuItem(from: item)
            let newFireWindowItem = self.openLinkInNewFireWindowMenuItem(from: item)
            menu.replaceItem(at: index, with: newWindowItem)
            menu.insertItem(newFireWindowItem, at: index + 1)
        }
    }

    private func handleOpenFrameInNewWindowItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        if isCurrentWindowBurner || !isWebViewSupportedScheme {
            menu.removeItem(at: index)
        } else {
            menu.replaceItem(at: index, with: self.openFrameInNewWindowMenuItem(from: item))
        }
    }

    private func handleDownloadLinkedFileItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        if isWebViewSupportedScheme {
            menu.replaceItem(at: index, with: self.downloadMenuItem(from: item))
        } else {
            menu.removeItem(at: index)
        }
    }

    private func handleCopyLinkItem(_ copyLinkItem: NSMenuItem, at index: Int, in menu: NSMenu) {
        guard let openLinkInNewWindowItem = originalItems?[.openLinkInNewWindow] else {
            assertionFailure("WKMenuItemIdentifierOpenLinkInNewWindow item not found")
            return
        }

        var currentIndex = index

        if isWebViewSupportedScheme {
            // insert Add Link to Bookmarks
            menu.insertItem(self.addLinkToBookmarksMenuItem(from: openLinkInNewWindowItem), at: currentIndex)
            menu.replaceItem(at: currentIndex + 1, with: self.copyLinkOrEmailAddressMenuItem(withTitle: copyLinkItem.title, from: openLinkInNewWindowItem))
            currentIndex += 2
        } else if isEmailAddress {
            let emailAddresses = linkURL.flatMap(URL.init(string:))?.emailAddresses ?? []
            let title = emailAddresses.count > 1 ? UserText.copyEmailAddresses : UserText.copyEmailAddress
            menu.replaceItem(at: currentIndex, with: self.copyLinkOrEmailAddressMenuItem(withTitle: title, from: openLinkInNewWindowItem))
            currentIndex += 1
        }

        // insert Separator and Copy (selection) items
        if selectedText?.isEmpty == false {
            menu.insertItem(.separator(), at: currentIndex)
            menu.insertItem(self.copySelectionMenuItem(), at: currentIndex + 1)
            currentIndex += 2
            currentIndex += insertDuckAISubmenuForSelectionInLinkMenu(at: currentIndex, in: menu)
        }

        if let askAboutLinkURL {
            menu.insertItem(.separator(), at: currentIndex)
            menu.insertItem(duckAISectionHeaderMenuItem(), at: currentIndex + 1)
            menu.insertItem(askAboutLinkMenuItem(for: askAboutLinkURL), at: currentIndex + 2)
        }
    }

    private func handleCopyImageItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        menu.insertItem(.separator(), at: index)

        guard let openImageInNewWindowItem = originalItems?[.openImageInNewWindow]  else {
            assertionFailure("WKMenuItemIdentifierOpenImageInNewWindow item not found")
            return
        }
        menu.insertItem(self.copyImageAddressMenuItem(from: openImageInNewWindowItem), at: index + 1)
    }

    private func handleOpenImageInNewWindowItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        menu.insertItem(self.openImageInNewTabMenuItem(from: item, makeBurner: isCurrentWindowBurner), at: index)
        if isCurrentWindowBurner {
            menu.removeItem(at: index + 1)
        } else {
            menu.replaceItem(at: index + 1, with: self.openImageInNewWindowMenuItem(from: item))
        }
    }

    private func handleDownloadImageItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        menu.replaceItem(at: index, with: self.downloadImageMenuItem(from: item))
    }

    private func handleSearchWebItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        guard selectionToolsAvailability == .unavailable else {
            handleSearchWebItemWithSelectionTools(at: index, in: menu)
            return
        }

        let isSummarizationAvailable = shouldShowTextSummarization
        let isAttachSelectionAvailable = shouldShowAttachSelection
        let isTranslationAvailable = shouldShowTextTranslation

        var currentIndex = index
        if isSummarizationAvailable || isAttachSelectionAvailable || isTranslationAvailable {
            menu.insertItem(.separator(), at: currentIndex)
            currentIndex += 1
        }
        menu.replaceItem(at: currentIndex, with: self.searchMenuItem(makeBurner: isCurrentWindowBurner))
        if isSummarizationAvailable {
            menu.insertItem(summarizeMenuItem(), at: currentIndex + 1)
            currentIndex += 1
        }
        if isAttachSelectionAvailable {
            menu.insertItem(attachToDuckAIMenuItem(), at: currentIndex + 1)
            currentIndex += 1
        }
        if isTranslationAvailable {
            menu.insertItem(translateMenuItem(), at: currentIndex + 1)
        }
    }

    /// With the selection tools on, every Duck.ai action on the selection is in one submenu, the toolbar's actions.
    private func handleSearchWebItemWithSelectionTools(at index: Int, in menu: NSMenu) {
        let separator = NSMenuItem.separator()
        let duckAIItem = duckAISubmenuItem()
        menu.insertItem(separator, at: index)
        menu.replaceItem(at: index + 1, with: searchMenuItem(makeBurner: isCurrentWindowBurner))
        menu.insertItem(duckAIItem, at: index + 2)
        duckAISeparator = separator
        self.duckAIItem = duckAIItem
        updateDuckAIItemVisibility()
    }

    /// WebKit leaves Search Web, where the submenu goes, out of a link's menu. Windows offers the selection's actions
    /// on a link too, so the submenu goes under Copy instead. Returns the number of items inserted.
    /// Only for a selection the user made before the click: clicking a link outside the selection selects the link.
    private func insertDuckAISubmenuForSelectionInLinkMenu(at index: Int, in menu: NSMenu) -> Int {
        guard selectionToolsAvailability != .unavailable,
              originalItems?[.searchWeb] == nil,
              userSelectionTextAtContextClick != nil else { return 0 }
        let duckAIItem = duckAISubmenuItem()
        menu.insertItem(duckAIItem, at: index)
        self.duckAIItem = duckAIItem
        isDuckAIItemInLinkMenu = true
        updateDuckAIItemVisibility()
        return 1
    }

    /// The page's report for the menu is of the selection the user had as the click began.
    private var isMenuOnUsersSelection: Bool {
        guard let text = userSelectionTextAtContextClick, let report = selectionReportPairing.report else { return false }
        return report.text == text
    }

    /// The separator and the item stay in the menu with the tools on, since the page's report can land after the menu
    /// opened and change whether the submenu offers anything.
    private func updateDuckAIItemVisibility() {
        let isHidden = selectionContextMenu.items.isEmpty || (isDuckAIItemInLinkMenu && !isMenuOnUsersSelection)
        duckAISeparator?.isHidden = isHidden
        duckAIItem?.isHidden = isHidden
        if !isHidden, let duckAIItem, duckAIItem !== countedDuckAIItem {
            countedDuckAIItem = duckAIItem
            selectionToolsPixels.contextMenuOpened()
        }
    }

    /// The submenu for the open menu's selection, with the page's report for it if one paired with the menu.
    private var selectionContextMenu: SelectionContextMenu {
        selectionSkillActions.contextMenu(selectedText: selectedText, isOnDuckAI: isOnDuckAI, report: selectionReportPairing.report)
    }

    private var isOnDuckAI: Bool {
        if case .aiChat = tabContent {
            return true
        }
        return isLoadedInSidebar
    }

    private func selectionToolsEventReceived(_ event: SelectionToolsEvent) {
        switch event {
        case .menuActionsReported(let report):
            selectionMenuReportReceived(report)
        case .toolbarRequested(let selection, forContextMenu: false):
            userSelectionText = selection.text
        case .toolbarRequested(let selection, forContextMenu: true):
            // A Control-click clears the page's report as it presses, and the menu reports the selection again.
            if selection.text == userSelectionTextAtContextClick {
                userSelectionText = selection.text
            }
        case .cleared:
            userSelectionText = nil
        case .moved, .dismissed:
            break
        }
    }

    private func selectionMenuReportReceived(_ report: SelectionMenuActionsReport) {
        selectionReportPairing.received(report, at: ProcessInfo.processInfo.systemUptime)
        updateDuckAIItemVisibility()
    }

    private func handleReloadItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        guard !isLoadedInSidebar else { return }
        menu.insertItem(self.bookmarkPageMenuItem(), at: index + 1)
    }

    private func handleInspectElementItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        guard isLoadedInSidebar, !internalUserDecider.isInternalUser else { return }
        menu.removeItem(at: index)
    }

    private func handleShareItem(_ item: NSMenuItem, at index: Int, in menu: NSMenu) {
        item.withImage(DesignSystemImages.Glyphs.Size12.shareApple, visibleOnMacOS27: true)
    }

    private var shouldShowTextSummarization: Bool {
        switch tabContent {
        case .aiChat:
            return false
        default:
            return aiChatMenuConfiguration.shouldDisplaySummarizationMenuItem
        }
    }

    private var shouldShowTextTranslation: Bool {
        switch tabContent {
        case .aiChat:
            return false
        default:
            return aiChatMenuConfiguration.shouldDisplayTranslationMenuItem
        }
    }

    private var askAboutLinkURL: URL? {
        guard !isLoadedInSidebar,
              case .url(let tabURL, _, _) = tabContent,
              LinkedPageContextLoader.isSupported(tabURL),
              let url = linkURL.flatMap(URL.init(string:)),
              LinkedPageContextLoader.isSupported(url),
              aiChatMenuConfiguration.shouldDisplayAskAboutLinkMenuItem(onSERP: tabURL.isDuckDuckGoSearch) else {
            return nil
        }
        return url
    }

    private var shouldShowAttachSelection: Bool {
        switch tabContent {
        case .aiChat:
            return false
        default:
            return aiChatMenuConfiguration.shouldDisplaySelectionContextMenuItem
        }
    }
}

// MARK: - NSMenuDelegate
extension ContextMenuManager: WebViewContextMenuDelegate {

    func webViewWillReceiveContextClick(_ webView: WebView) {
        userSelectionTextAtContextClick = userSelectionText
    }

    func webView(_ webView: WebView, willOpenContextMenu menu: NSMenu, with event: NSEvent) {

        originalItems = menu.items.reduce(into: [WKMenuItemIdentifier: NSMenuItem]()) { partialResult, item in
            if let identifier = item.identifier.flatMap(WKMenuItemIdentifier.init) {
                partialResult[identifier] = item
            }
        }

        self.webView = webView

        /// Workaround:
        /// `willShowContextMenu` might be invoked after this API. We'll defer the NSMenu Initialization, when appropriate
        if receivedScriptInitialization {
            refreshMenuItemsAndResetScriptState(menu: menu)
            return
        }

        onWillShowContextMenu = { [weak self, weak menu] in
            guard let self, let menu else {
                return
            }

            self.refreshMenuItemsAndResetScriptState(menu: menu)
        }
    }

    func webView(_ webView: WebView, didCloseContextMenu menu: NSMenu, with event: NSEvent?) {
        onWillShowContextMenu = nil
        receivedScriptInitialization = false

        DispatchQueue.main.async { [weak self] in
            self?.selectedText = nil
            self?.linkURL = nil
            self?.originalItems = nil
        }
    }
}

// MARK: - Duck.ai submenu
extension ContextMenuManager: NSMenuDelegate {

    /// Filled again as it opens, so a report that landed after the context menu opened is used.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let selection = selectionContextMenu
        menu.items = selection.items.map { selectionActionMenuItem($0, in: selection) }
    }
}

/// What a Duck.ai submenu item runs. The menu's selected text is gone by the time the item is clicked.
private struct SelectionMenuItemAction {
    let actionID: String
    let parameter: String?
    let text: String
    let sourceLanguage: String?
    let selectionType: SelectionType?
    let editable: Bool?
}

private extension ContextMenuManager {

    func refreshMenuItems(menu: NSMenu) {
        selectionReportPairing.menuOpened(selectedText: selectedText ?? "", at: ProcessInfo.processInfo.systemUptime)
        duckAISeparator = nil
        duckAIItem = nil
        isDuckAIItemInLinkMenu = false

        // While onboarding locks the window, the page menu only offers items that stay on the page.
        if mainViewController?.allowsUserInteraction == false {
            menu.items
                .filter { $0.identifier.flatMap(WKMenuItemIdentifier.init).map(Self.menuItemsHiddenWhileLocked.contains) == true }
                .forEach(menu.removeItem)
            return
        }

        for (index, item) in menu.items.enumerated().reversed() {
            guard let identifier = item.identifier.flatMap(WKMenuItemIdentifier.init) else { continue }
            Self.menuItemHandlers[identifier]?(self)(item, index, menu)
        }

        /// We're "forcing relayout" as this invocation may occur late in the NSMenu Initialization, and we may end up with incorrect left padding on some items
        menu.forceRelayout()
    }

    func refreshMenuItemsAndResetScriptState(menu: NSMenu) {
        refreshMenuItems(menu: menu)
        receivedScriptInitialization = false
    }
}

// MARK: - Make Context Menu Items
private extension ContextMenuManager {

    func openLinkInNewTabMenuItem(from item: NSMenuItem, makeBurner: Bool) -> NSMenuItem {
        let title = makeBurner ? UserText.openLinkInNewBurnerTab : UserText.openLinkInNewTab
        let action = makeBurner ? #selector(openLinkInNewBurnerTab) : #selector(openLinkInNewTab)
        return makeMenuItem(withTitle: title, action: action, from: item, with: .openLinkInNewWindow).withImage(DesignSystemImages.Glyphs.Size12.tabNew, visibleOnMacOS27: true)
    }

    func addLinkToBookmarksMenuItem(from item: NSMenuItem) -> NSMenuItem {
        makeMenuItem(withTitle: UserText.addLinkToBookmarks, action: #selector(addLinkToBookmarks), from: item, with: .openLinkInNewWindow, keyEquivalent: "").withImage(DesignSystemImages.Glyphs.Size12.bookmarks, visibleOnMacOS27: true)
    }

    func bookmarkPageMenuItem() -> NSMenuItem {
        NSMenuItem(title: UserText.bookmarkPage, action: #selector(MainViewController.bookmarkThisPage), target: nil, keyEquivalent: "")
            .withImage(DesignSystemImages.Glyphs.Size12.bookmarkAdd, visibleOnMacOS27: true)
            .withAccessibilityIdentifier("ContextMenuManager.bookmarkPageMenuItem")
    }

    func openLinkInNewWindowMenuItem(from item: NSMenuItem) -> NSMenuItem {
        makeMenuItem(withTitle: item.title, action: #selector(openLinkInNewWindow), from: item, with: .openLinkInNewWindow).withImage(DesignSystemImages.Glyphs.Size12.windowNew, visibleOnMacOS27: true)
    }

    func openLinkInNewFireWindowMenuItem(from item: NSMenuItem) -> NSMenuItem {
        let menuItem = makeMenuItem(withTitle: UserText.openLinkInNewBurnerWindow, action: #selector(openLinkInNewFireWindow), from: item, with: .openLinkInNewWindow).withImage(DesignSystemImages.Glyphs.Size12.fireWindow, visibleOnMacOS27: true)
        return menuItem
    }

    func openFrameInNewWindowMenuItem(from item: NSMenuItem) -> NSMenuItem {
        makeMenuItem(withTitle: item.title, action: #selector(openFrameInNewWindow), from: item, with: .openFrameInNewWindow)
    }

    private func downloadMenuItemTitle(for item: NSMenuItem) -> String {
        switch item.identifier.flatMap(WKMenuItemIdentifier.init) {
        case .downloadLinkedFile:
            return UserText.downloadLinkedFileAs
        default:
            return item.title
        }
    }
    func downloadMenuItem(from item: NSMenuItem) -> NSMenuItem {
        makeMenuItem(withTitle: downloadMenuItemTitle(for: item),
                     action: #selector(downloadLinkedFileAs),
                     from: item,
                     withIdentifierIn: [.downloadLinkedFile, .downloadMedia])
    }

    func copyLinkOrEmailAddressMenuItem(withTitle title: String, from openLinkItem: NSMenuItem) -> NSMenuItem {
        makeMenuItem(withTitle: title, action: #selector(copyLinkOrEmailAddress), from: openLinkItem, with: .openLinkInNewWindow)
            .withImage(.init(systemSymbolName: "document.on.document", accessibilityDescription: title), visibleOnMacOS27: true)
    }

    func copySelectionMenuItem() -> NSMenuItem {
        NSMenuItem(title: UserText.copySelection, action: #selector(copySelection), target: self)
            .withImage(.init(systemSymbolName: "document.on.document", accessibilityDescription: UserText.copySelection), visibleOnMacOS27: true)
    }

    func copyImageAddressMenuItem(from item: NSMenuItem) -> NSMenuItem {
        makeMenuItem(withTitle: UserText.copyImageAddress, action: #selector(copyImageAddress), from: item, with: .openImageInNewWindow, keyEquivalent: "")
    }

    func openImageInNewTabMenuItem(from item: NSMenuItem, makeBurner: Bool) -> NSMenuItem {
        let title = makeBurner ? UserText.openImageInNewBurnerTab : UserText.openImageInNewTab
        let action = makeBurner ? #selector(openImageInNewBurnerTab) : #selector(openImageInNewTab)
        return makeMenuItem(withTitle: title, action: action, from: item, with: .openImageInNewWindow, keyEquivalent: "")
    }

    func openImageInNewWindowMenuItem(from item: NSMenuItem) -> NSMenuItem {
        makeMenuItem(withTitle: item.title, action: #selector(openImageInNewWindow), from: item, with: .openImageInNewWindow)
    }

    func downloadImageMenuItem(from item: NSMenuItem) -> NSMenuItem {
        makeMenuItem(withTitle: UserText.saveImageAs, action: #selector(saveImageAs), from: item, with: .downloadImage)
    }

    func searchMenuItem(makeBurner: Bool) -> NSMenuItem {
        let action = makeBurner ? #selector(searchInBurner) : #selector(search)
        return NSMenuItem(title: UserText.searchWithDuckDuckGo, action: action, target: self).withImage(DesignSystemImages.Glyphs.Size12.searchFind, visibleOnMacOS27: true)
    }

    func summarizeMenuItem() -> NSMenuItem {
        NSMenuItem(title: UserText.aiChatSummarize, action: #selector(summarize), target: self, keyEquivalent: [.command, .shift, "\r"]).withImage(DesignSystemImages.Glyphs.Size12.aiChat, visibleOnMacOS27: true)
    }

    func translateMenuItem() -> NSMenuItem {
        NSMenuItem(title: UserText.aiChatTranslate, action: #selector(translate), target: self, keyEquivalent: [.option, .command, "t"]).withImage(DesignSystemImages.Glyphs.Size12.translateAi, visibleOnMacOS27: true)
    }

    func attachToDuckAIMenuItem() -> NSMenuItem {
        NSMenuItem(title: UserText.aiChatAttachSelection, action: #selector(attachToDuckAI), target: self, keyEquivalent: [.option, .command, "k"])
            .withImage(DesignSystemImages.Glyphs.Size12.textSelectedRight, visibleOnMacOS27: true)
    }

    func duckAISectionHeaderMenuItem() -> NSMenuItem {
        if #available(macOS 14.0, *) {
            return .sectionHeader(title: UserText.aiChatTitle)
        }
        let item = NSMenuItem(title: UserText.aiChatTitle)
        item.isEnabled = false
        return item
    }

    /// `linkURL` is gone by the time the item is clicked, so the item carries the link.
    func askAboutLinkMenuItem(for url: URL) -> NSMenuItem {
        NSMenuItem(title: UserText.aiChatMenuAskAboutPage, action: #selector(askAboutLink), target: self, representedObject: url)
            .withImage(DesignSystemImages.Glyphs.Size12.aiChat, visibleOnMacOS27: true)
            .withAccessibilityIdentifier("ContextMenuManager.askAboutLinkMenuItem")
    }

    func duckAISubmenuItem() -> NSMenuItem {
        let submenu = NSMenu(title: UserText.aiChatTitle)
        submenu.delegate = self
        menuNeedsUpdate(submenu)
        return NSMenuItem(title: UserText.aiChatTitle)
            .withImage(DesignSystemImages.Glyphs.Size12.aiChat, visibleOnMacOS27: true)
            .withSubmenu(submenu)
    }

    /// The shortcuts the separate items showed. The main menu still runs them.
    private static let selectionActionKeyEquivalents: [String: NSEvent.KeyEquivalent] = [
        SelectionAction.askID: [.option, .command, "k"],
        AIChatBundledSkills.summarizeSelection: [.command, .shift, "\r"],
        AIChatBundledSkills.translateSelection: [.option, .command, "t"],
    ]

    /// An action with choices opens them beside it. Choices have no icon or shortcut.
    func selectionActionMenuItem(_ item: SelectionActionItem, in selection: SelectionContextMenu) -> NSMenuItem {
        let menuItem = item.choices.isEmpty
            ? selectionActionRunItem(item, in: selection, keyEquivalent: Self.selectionActionKeyEquivalents[item.actionID.lowercased()] ?? [])
            : NSMenuItem(title: item.title, items: item.choices.map { selectionActionRunItem($0, in: selection, keyEquivalent: []) })
        let icon = item.actionID == SelectionAction.askID
            ? DesignSystemImages.Glyphs.Size12.textSelectedRight
            : SelectionSkillIcons.menuImage(named: item.iconName)
        return menuItem.withImage(icon, visibleOnMacOS27: true)
    }

    func selectionActionRunItem(_ item: SelectionActionItem, in selection: SelectionContextMenu, keyEquivalent: NSEvent.KeyEquivalent) -> NSMenuItem {
        let action = SelectionMenuItemAction(actionID: item.actionID, parameter: item.parameter, text: selection.text, sourceLanguage: selection.sourceLanguage,
                                             selectionType: selection.selectionType, editable: selection.editable)
        return NSMenuItem(title: item.title, action: #selector(runSelectionAction), target: self, keyEquivalent: keyEquivalent, representedObject: action)
    }

    private func makeMenuItem(withTitle title: String, action: Selector, from item: NSMenuItem, with identifier: WKMenuItemIdentifier, keyEquivalent: String? = nil) -> NSMenuItem {
        return makeMenuItem(withTitle: title, action: action, from: item, withIdentifierIn: [identifier], keyEquivalent: keyEquivalent)
    }

    /// Creates a new NSMenuItem and sets the Reference Menu Item as its representedObject
    /// Provided WKMenuItemIdentifier-s are here just to validate correctness of the Reference Item and avoid copy-pasting mistakes
    /// Reference Item‘s keyEquivalent is used if nil is provided, providing non-nil values may be useful for new items (not replacing the original item)
    private func makeMenuItem(withTitle title: String, action: Selector, from item: NSMenuItem, withIdentifierIn validIdentifiers: [WKMenuItemIdentifier], keyEquivalent: String? = nil) -> NSMenuItem {
        let identifier = item.identifier.flatMap(WKMenuItemIdentifier.init)
        assert(identifier != nil && validIdentifiers.contains(identifier!))

        return NSMenuItem(title: title, action: action, target: self, keyEquivalent: [.charCode(keyEquivalent ?? item.keyEquivalent)], representedObject: item).withImage(item.image, visibleOnMacOS27: true)
    }

}

// MARK: - Handle Context Menu Items
@objc extension ContextMenuManager {

    func search(_ sender: NSMenuItem) {
        searchCommon(sender, burner: false)
    }

    func searchInBurner(_ sender: NSMenuItem) {
        searchCommon(sender, burner: true)
    }

    private func searchCommon(_ sender: NSMenuItem, burner: Bool) {
        guard let selectedText,
              let url = URL.makeSearchUrl(from: selectedText),
              let webView
        else {
            assertionFailure("Failed to get search term")
            return
        }

        self.onNewWindow = { navigationAction in
            guard navigationAction.request.url?.equals(url, by: .fuzzyIdentity) ?? false else {
                Logger.navigation.debug("ContextMenuManager.onNewWindow: ignoring `\(navigationAction.request.url?.shortDescription ??? "<nil>")`")
                return nil
            }
            Logger.navigation.debug("ContextMenuManager.onNewWindow: allowing new tab for `\(url.shortDescription)`")
            return .allow(.tab(selected: true, burner: burner))
        }
        webView.loadInNewWindow(url)
    }

    func copySelection(_ sender: NSMenuItem) {
        guard let selectedText else {
            assertionFailure("Failed to get selected text")
            return
        }

        NSPasteboard.general.copy(selectedText)
    }

    func summarize(_ sender: NSMenuItem) {
        guard let selectedText else {
            assertionFailure("Failed to get selected text")
            return
        }

        let request = AIChatTextSummarizationRequest(text: selectedText, websiteURL: webView?.url, websiteTitle: webView?.title, source: .contextMenu)
        (aiChatSummarizer ?? mainViewController?.aiChatSummarizer)?.summarize(request)
    }

    func attachToDuckAI(_ sender: NSMenuItem) {
        guard let selectedText else {
            assertionFailure("Failed to get selected text")
            return
        }

        mainViewController?.aiChatSelectionContextAttacher.attach(text: selectedText, url: webView?.url, source: .contextMenu)
    }

    func askAboutLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else {
            assertionFailure("Ask About Page item without a link")
            return
        }
        let linkType: AIChatLinkAskAboutPageType = tabContent?.urlForWebView?.isDuckDuckGoSearch == true ? .serp : .other
        (aiChatLinkContextAttacher ?? mainViewController?.aiChatLinkContextAttacher)?.askAboutLink(url, linkType: linkType, source: .contextMenu)
    }

    func translate(_ sender: NSMenuItem) {
        guard let selectedText else {
            assertionFailure("Failed to get selected text")
            return
        }

        Task { @MainActor in
            let request = await AIChatTextTranslationRequest.make(text: selectedText, in: webView, tld: tld, source: .contextMenu)
            (aiChatTranslator ?? mainViewController?.aiChatTranslator)?.translate(request)
        }
    }

    func runSelectionAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? SelectionMenuItemAction else {
            assertionFailure("Duck.ai item without its action")
            return
        }
        // Without a page report the menu knows no source language, so Translate asks the web view, as the old item did.
        guard action.sourceLanguage == nil, action.actionID.caseInsensitiveCompare(AIChatBundledSkills.translateSelection) == .orderedSame else {
            performSelectionAction(action, sourceLanguage: action.sourceLanguage)
            return
        }
        Task { @MainActor in
            performSelectionAction(action, sourceLanguage: await webView?.currentSelectionLanguage)
        }
    }

    @nonobjc private func performSelectionAction(_ action: SelectionMenuItemAction, sourceLanguage: String?) {
        // A setting turned off while the menu was open refuses the request.
        guard let request = selectionSkillActions.request(for: action.actionID, parameter: action.parameter, text: action.text,
                                                          sourceLanguage: sourceLanguage) else {
            return
        }
        (selectionSkillPerformer ?? mainViewController?.selectionSkillExecutor)?
            .perform(request, text: action.text, websiteURL: webView?.url, websiteTitle: webView?.title, source: .contextMenu)
        selectionToolsPixels.actionPicked(action.actionID, parameter: action.parameter, surface: .contextMenu, selectionType: action.selectionType,
                                          editable: action.editable)
    }

    func openLinkInNewTab(_ sender: NSMenuItem) {
        openLinkInNewTabCommon(sender, burner: false)
    }

    func openLinkInNewBurnerTab(_ sender: NSMenuItem) {
        openLinkInNewTabCommon(sender, burner: true)
    }

    private func openLinkInNewTabCommon(_ sender: NSMenuItem, burner: Bool) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .openLinkInNewWindow,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        let switchToNewTabWhenOpened = tabsPreferences.switchToNewTabWhenOpened
        onNewWindow = { navigationAction in
            // We don‘t have the URL for the context menu item, so we can‘t check if it matches the navigation action URL
            Logger.navigation.debug("ContextMenuManager.onNewWindow: allowing new tab for `\(navigationAction.request.url?.shortDescription ??? "<nil>")`")
            return .allow(.tab(selected: switchToNewTabWhenOpened, burner: burner, contextMenuInitiated: true))
        }
        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func openLinkInNewWindow(_ sender: NSMenuItem) {
        openLinkInNewWindowCommon(sender, burner: false)
    }

    func openLinkInNewFireWindow(_ sender: NSMenuItem) {
        openLinkInNewWindowCommon(sender, burner: true)
    }

    func openLinkInNewWindowCommon(_ sender: NSMenuItem, burner: Bool) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .openLinkInNewWindow,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        onNewWindow = { navigationAction in
            // We don‘t have the URL for the context menu item, so we can‘t check if it matches the navigation action URL
            if burner {
                Logger.navigation.debug("ContextMenuManager.onNewWindow: opening new burner window for `\(navigationAction.request.url?.shortDescription ??? "<nil>")`")
                WindowsManager.openNewWindow(with: navigationAction.request.url ?? .blankPage, source: .link, isBurner: true)
                return .cancel
            } else {
                Logger.navigation.debug("ContextMenuManager.onNewWindow: allowing new window for `\(navigationAction.request.url?.shortDescription ??? "<nil>")`")
                return .allow(.window(active: true, burner: false))
            }
        }
        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func openFrameInNewWindow(_ sender: NSMenuItem) {
        openFrameInNewWindowCommon(sender, burner: false)
    }

    func openFrameInNewBurnerWindow(_ sender: NSMenuItem) {
        openFrameInNewWindowCommon(sender, burner: true)
    }

    private func openFrameInNewWindowCommon(_ sender: NSMenuItem, burner: Bool) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .openFrameInNewWindow,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        onNewWindow = { navigationAction in
            // We don‘t have the URL for the context menu item, so we can‘t check if it matches the navigation action URL
            Logger.navigation.debug("ContextMenuManager.onNewWindow: allowing new window for `\(navigationAction.request.url?.shortDescription ??? "<nil>")`")
            return .allow(.window(active: true, burner: burner))
        }
        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func downloadLinkedFileAs(_ sender: NSMenuItem) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              [.downloadLinkedFile, .downloadMedia].contains(identifier),
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func addLinkToBookmarks(_ sender: NSMenuItem) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .openLinkInNewWindow,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        onNewWindow = { [selectedText] navigationAction in
            // We don‘t have the URL for the context menu item, so we can‘t check if it matches the navigation action URL
            guard let url = navigationAction.request.url else {
                Logger.navigation.error("ContextMenuManager.onNewWindow: could not get URL for navigation action `\(String(describing: navigationAction))`")
                return .cancel
            }

            Logger.navigation.debug("ContextMenuManager.onNewWindow: adding bookmark for `\(url.shortDescription)`")
            let title = selectedText ?? url.absoluteString
            NSApp.delegateTyped.bookmarkManager.makeBookmark(for: url, title: title, isFavorite: false)

            return .cancel
        }
        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func copyLinkOrEmailAddress(_ sender: NSMenuItem) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .openLinkInNewWindow,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        let isEmailAddress = self.isEmailAddress

        onNewWindow = { navigationAction in
            // We don‘t have the URL for the context menu item, so we can‘t check if it matches the navigation action URL
            guard let url = navigationAction.request.url else {
                Logger.navigation.error("ContextMenuManager.onNewWindow: could not get URL for navigation action `\(String(describing: navigationAction))`")
                return .cancel
            }

            Logger.navigation.debug("ContextMenuManager.onNewWindow: copying \(isEmailAddress ? "email addresses" : "link"): `\(url.shortDescription)`")
            if isEmailAddress {
                let emailAddresses = url.emailAddresses
                if !emailAddresses.isEmpty {
                    NSPasteboard.general.copy(emailAddresses.joined(separator: ", "))
                }
            } else {
                NSPasteboard.general.copy(url)
            }

            return .cancel
        }
        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func openImageInNewTab(_ sender: NSMenuItem) {
        openImageInNewTabCommon(sender, burner: false)
    }

    func openImageInNewBurnerTab(_ sender: NSMenuItem) {
        openImageInNewTabCommon(sender, burner: true)
    }

    func openImageInNewTabCommon(_ sender: NSMenuItem, burner: Bool) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .openImageInNewWindow,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        onNewWindow = { navigationAction in
            // We don‘t have the URL for the context menu item, so we can‘t check if it matches the navigation action URL
            Logger.navigation.debug("ContextMenuManager.onNewWindow: allowing new tab for `\(navigationAction.request.url?.shortDescription ??? "<nil>")`")
            return .allow(.tab(selected: true, burner: burner))
        }
        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func openImageInNewWindow(_ sender: NSMenuItem) {
        openImageInNewWindowCommon(sender, burner: false)
    }

    func openImageInNewBurnerWindow(_ sender: NSMenuItem) {
        openImageInNewWindowCommon(sender, burner: true)
    }

    func openImageInNewWindowCommon(_ sender: NSMenuItem, burner: Bool) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .openImageInNewWindow,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        onNewWindow = { navigationAction in
            // We don‘t have the URL for the context menu item, so we can‘t check if it matches the navigation action URL
            Logger.navigation.debug("ContextMenuManager.onNewWindow: allowing new window for `\(navigationAction.request.url?.shortDescription ??? "<nil>")`")
            return .allow(.window(active: true, burner: burner))
        }
        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func saveImageAs(_ sender: NSMenuItem) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .downloadImage,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

    func copyImageAddress(_ sender: NSMenuItem) {
        guard let originalItem = sender.representedObject as? NSMenuItem,
              let identifier = originalItem.identifier.map(WKMenuItemIdentifier.init),
              identifier == .openImageInNewWindow,
              let action = originalItem.action
        else {
            assertionFailure("Original WebKit Menu Item is missing")
            return
        }

        onNewWindow = { navigationAction in
            // We don‘t have the URL for the context menu item, so we can‘t check if it matches the navigation action URL
            guard let url = navigationAction.request.url else {
                Logger.navigation.error("ContextMenuManager.onNewWindow: could not get URL for navigation action `\(String(describing: navigationAction))`")
                return .cancel
            }

            Logger.navigation.debug("ContextMenuManager.onNewWindow: copying image address: `\(url.shortDescription)`")
            NSPasteboard.general.copy(url)

            return .cancel
        }
        NSApp.sendAction(action, to: originalItem.target, from: originalItem)
    }

}

// MARK: - ContextMenuUserScriptDelegate
extension ContextMenuManager: ContextMenuUserScriptDelegate {
    func willShowContextMenu(withSelectedText selectedText: String?, linkURL: String?) {
        self.selectedText = selectedText
        self.linkURL = linkURL
        self.receivedScriptInitialization = true

        /// Run deferred NSMenu Initialization (if needed)
        self.onWillShowContextMenu?()
        self.onWillShowContextMenu = nil
    }
}

// MARK: - TabExtensions

protocol ContextMenuManagerProtocol: NewWindowPolicyDecisionMaking, WebViewContextMenuDelegate {
    func decideNewWindowPolicy(for navigationAction: WKNavigationAction) -> NewWindowPolicyDecision?
}

extension ContextMenuManager: TabExtension, ContextMenuManagerProtocol {
    func getPublicProtocol() -> ContextMenuManagerProtocol { self }
}

extension TabExtensions {
    var contextMenuManager: ContextMenuManagerProtocol? {
        resolve(ContextMenuManager.self)
    }
}
