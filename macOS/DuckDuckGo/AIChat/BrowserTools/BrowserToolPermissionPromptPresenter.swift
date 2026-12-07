//
//  BrowserToolPermissionPromptPresenter.swift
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

import AIChat
import AppKit
import Combine
import DesignResourcesKitIcons
import PixelKit
import SwiftUI
import WebKit

@MainActor
final class BrowserToolPermissionPromptPresenter {

    typealias Respond = @MainActor (ClientToolPermissionPrompt, ClientToolPermissionDecision, any ClientToolPermissionPrompting) -> Void

    private struct Request {
        let prompt: ClientToolPermissionPrompt
        weak var prompter: (any ClientToolPermissionPrompting)?
        // Kept for the prompt's life, so tools taken out stay out when its popover is rebuilt.
        let selection: BrowserToolAccessSelection
        let ownerTabID: TabIdentifier
        weak var collection: TabCollectionViewModel?

        var id: String { prompt.requestID }
        var isLive: Bool { collection != nil && prompter != nil }
    }

    private struct TranslatablePage {
        let languageCode: String
        var isDotCleared = false
        var isDotShownReported = false
        /// Whether the dot showed when the menu last opened, which opening clears.
        var dotShownAtMenuOpen: Bool?
    }

    private struct Shown {
        let requestID: String
        let popover: NSPopover
        weak var tabBar: TabBarViewController?
        let keyMonitor: Any?
    }

    private struct Use {
        let key: ObjectIdentifier
        weak var tabBar: TabBarViewController?
        let toolName: String
    }

    private let windowControllersManager: WindowControllersManagerProtocol
    private let respond: Respond
    private var requests: [Request] = []
    private var shown: [ObjectIdentifier: Shown] = [:]
    private var uses: [String: Use] = [:]
    private var collectionChanges: [ObjectIdentifier: AnyCancellable] = [:]
    private var translatablePages: [TabIdentifier: TranslatablePage] = [:]
    private weak var localModelPromptWindow: NSWindow?
    private let pixelFiring: PixelFiring?

    init(windowControllersManager: WindowControllersManagerProtocol, pixelFiring: PixelFiring? = PixelKit.shared, respond: @escaping Respond) {
        self.windowControllersManager = windowControllersManager
        self.pixelFiring = pixelFiring
        self.respond = respond
    }

    func present(_ prompt: ClientToolPermissionPrompt, chatWebView: WKWebView?, prompter: any ClientToolPermissionPrompting) -> Bool {
        guard let ownerTabID = AIChatTabPickerSource.ownerTabID(for: chatWebView, in: windowControllersManager),
              let collection = AIChatTabPickerSource.ownerCollection(for: chatWebView, ownerTabID: ownerTabID, in: windowControllersManager),
              !collection.isBurner,
              let windowController = windowController(for: collection) else { return false }

        requests.append(Request(prompt: prompt, prompter: prompter, selection: BrowserToolAccessSelection(),
                                ownerTabID: ownerTabID, collection: collection))
        observeChanges(of: collection)
        if collection.selectedTabViewModel?.tab.uuid != ownerTabID,
           let index = collection.indexInAllTabs(where: { $0.uuid == ownerTabID }) {
            collection.select(at: index)
        }
        windowController.window?.makeKeyAndOrderFront(nil)
        refresh()
        return true
    }

    func startUse(requestID: String, toolName: String, chatWebView: WKWebView?) {
        guard let ownerTabID = AIChatTabPickerSource.ownerTabID(for: chatWebView, in: windowControllersManager),
              let collection = AIChatTabPickerSource.ownerCollection(for: chatWebView, ownerTabID: ownerTabID, in: windowControllersManager),
              !collection.isBurner,
              let tabBar = windowController(for: collection)?.mainViewController.tabBarViewController else { return }
        let key = ObjectIdentifier(collection)
        uses[requestID] = Use(key: key, tabBar: tabBar, toolName: toolName)
        if shown[key] == nil { showUse(toolName: toolName, in: tabBar) }
    }

    func endUse(requestID: String, completed: Bool) {
        guard let use = uses.removeValue(forKey: requestID),
              shown[use.key] == nil, !uses.values.contains(where: { $0.key == use.key }) else { return }
        if completed {
            use.tabBar?.finishBrowserToolUse()
        } else {
            use.tabBar?.hideBrowserToolPermissionButton()
        }
    }

    private func showUse(toolName: String, in tabBar: TabBarViewController) {
        tabBar.showBrowserToolUse(icon: BrowserToolPermissionPromptText.icon(toolName: toolName), title: UserText.browserToolInUse)
    }

    func withdraw(requestID: String) {
        requests.removeAll { $0.id == requestID }
        refresh()
    }

    private func answer(_ requestID: String, with decision: ClientToolPermissionDecision) {
        guard let index = requests.firstIndex(where: { $0.id == requestID }) else { return }
        let request = requests.remove(at: index)
        // Before refresh, so an allowed call's use has started when its prompt closes.
        if let prompter = request.prompter {
            respond(request.prompt, decision, prompter)
        }
        refresh()
    }

    // MARK: - Translate offer

    /// Marks the page `tabID` just loaded in `window` as translatable; nil clears it and is sent for every new document.
    func offerTranslation(languageCode: String?, tabID: TabIdentifier, window: NSWindow? = nil) {
        // Every commit sends nil, and most tabs have no page to clear.
        guard languageCode != nil || translatablePages[tabID] != nil else { return }
        if let languageCode,
           let collection = ownerCollection(ofTabID: tabID, shownIn: window),
           !collection.isBurner,
           windowController(for: collection)?.mainViewController.aiChatCoordinator.isSidebarOpen(for: tabID) != true {
            // The same language again is a re-check of the same page, which keeps a cleared dot cleared.
            if translatablePages[tabID]?.languageCode != languageCode {
                translatablePages[tabID] = TranslatablePage(languageCode: languageCode)
            }
            observeChanges(of: collection)
        } else {
            translatablePages[tabID] = nil
        }
        refresh()
    }

    /// The local-model prompt opens at `window`'s Duck.ai button.
    func localModelPromptWillShow(in window: NSWindow?) {
        localModelPromptWindow = window
        refresh()
    }

    func localModelPromptDidClose() {
        localModelPromptWindow = nil
        refresh()
    }

    // A tool prompt waiting on the tab would show there first, so it holds that tab's button too.
    private func promptHoldsDuckAIButton(of collection: TabCollectionViewModel, for tabID: TabIdentifier) -> Bool {
        let shownID = shown[ObjectIdentifier(collection)]?.requestID
        return showsLocalModelPrompt(collection) || requests.contains { $0.isLive && ($0.id == shownID || $0.ownerTabID == tabID) }
    }

    // A pinned tab is in every window's collection: its web view's window picks one, or, when it shows in none, the main window.
    private func ownerCollection(ofTabID tabID: TabIdentifier, shownIn window: NSWindow?) -> TabCollectionViewModel? {
        if let collection = (window?.windowController as? MainWindowController)?.mainViewController.tabCollectionViewModel
            ?? AIChatTabPickerSource.collection(containingTabID: tabID, in: windowControllersManager) {
            return collection
        }
        let owners = windowControllersManager.mainWindowControllers.filter {
            $0.mainViewController.tabCollectionViewModel.indexInAllTabs(where: { $0.uuid == tabID }) != nil
        }
        return (owners.first { $0.window?.isMainWindow == true } ?? owners.first)?.mainViewController.tabCollectionViewModel
    }

    func translateOfferLanguageCode(for tabID: TabIdentifier) -> String? {
        translatablePages[tabID]?.languageCode
    }

    /// Whether the Duck.ai menu offers Translate and Summarize for `tabID` in `collection`.
    func showsTranslateItem(for tabID: TabIdentifier, in collection: TabCollectionViewModel) -> Bool {
        // Read now: a tab moved to another window can have its sidebar opened there, which no observer reports.
        translatablePages[tabID] != nil && windowController(for: collection)?.mainViewController.aiChatCoordinator.isSidebarOpen(for: tabID) != true
    }

    func showsTranslateDot(for tabID: TabIdentifier, in collection: TabCollectionViewModel) -> Bool {
        showsTranslateItem(for: tabID, in: collection) && translatablePages[tabID]?.isDotCleared == false
            && !promptHoldsDuckAIButton(of: collection, for: tabID)
    }

    /// The tab bar drew the dot for `tabID`. Reported once per page.
    func translateDotDidShow(for tabID: TabIdentifier) {
        guard translatablePages[tabID]?.isDotShownReported == false else { return }
        translatablePages[tabID]?.isDotShownReported = true
        pixelFiring?.fire(TranslateOfferPixel.badgeShown, frequency: .dailyAndCount)
    }

    /// The Duck.ai menu opens for `tabID`: the user has seen the dot, so it clears for this page.
    func translateMenuWillOpen(for tabID: TabIdentifier, in collection: TabCollectionViewModel) {
        guard translatablePages[tabID] != nil else { return }
        let dotShowing = showsTranslateDot(for: tabID, in: collection)
        translatablePages[tabID]?.dotShownAtMenuOpen = dotShowing
        translatablePages[tabID]?.isDotCleared = true
        refreshTranslateDots()
    }

    func translate(tabID: TabIdentifier, in collection: TabCollectionViewModel) {
        guard showsTranslateItem(for: tabID, in: collection), collection.selectedTabViewModel?.tab.uuid == tabID else { return }
        let badge = translatablePages[tabID]?.dotShownAtMenuOpen ?? showsTranslateDot(for: tabID, in: collection)
        pixelFiring?.fire(TranslateOfferPixel.translateClicked(badge: badge), frequency: .dailyAndCount)
        translatablePages[tabID]?.isDotCleared = true
        refreshTranslateDots()
        let translator = windowController(for: collection)?.mainViewController.aiChatTranslator
        Task { [weak collection] in
            // The translator reads the selected tab, which a tool prompt can change before this runs.
            guard collection?.selectedTabViewModel?.tab.uuid == tabID else { return }
            await translator?.translateCurrentPage()
        }
    }

    private func refreshTranslateDots() {
        windowControllersManager.mainWindowControllers.forEach { $0.mainViewController.tabBarViewController.updateTranslateDot() }
    }

    private func refresh() {
        requests.removeAll { !$0.isLive }
        let collections = Dictionary(requests.compactMap { request in request.collection.map { (ObjectIdentifier($0), $0) } },
                                     uniquingKeysWith: { first, _ in first })

        for (key, current) in shown {
            let next = collections[key].flatMap(oldestRequest(selectedIn:))
            guard next?.id != current.requestID else { continue }
            shown[key] = nil
            current.popover.close()
            current.keyMonitor.map(NSEvent.removeMonitor)
            guard next == nil, let tabBar = current.tabBar else { continue }
            if let use = uses.values.first(where: { $0.key == key }) {
                showUse(toolName: use.toolName, in: tabBar)
            } else {
                tabBar.hideBrowserToolPermissionButton()
            }
        }
        for (key, collection) in collections where shown[key] == nil {
            guard let request = oldestRequest(selectedIn: collection) else { continue }
            show(request, in: collection, key: key)
        }
        let windowCollections = windowControllersManager.allTabCollectionViewModels
        var translatableCollections = Set<ObjectIdentifier>()
        translatablePages = translatablePages.filter { tabID, _ in
            let owners = windowCollections.filter { $0.indexInAllTabs(where: { $0.uuid == tabID }) != nil }
            translatableCollections.formUnion(owners.map(ObjectIdentifier.init))
            return !owners.isEmpty
        }
        collectionChanges = collectionChanges.filter { collections[$0.key] != nil || translatableCollections.contains($0.key) }
        refreshTranslateDots()
    }

    private func oldestRequest(selectedIn collection: TabCollectionViewModel) -> Request? {
        guard let selectedTabID = collection.selectedTabViewModel?.tab.uuid else { return nil }
        return requests.first { $0.collection === collection && $0.ownerTabID == selectedTabID }
    }

    private func showsLocalModelPrompt(_ collection: TabCollectionViewModel) -> Bool {
        localModelPromptWindow != nil && localModelPromptWindow === windowController(for: collection)?.window
    }

    private func show(_ request: Request, in collection: TabCollectionViewModel, key: ObjectIdentifier) {
        guard let tabBar = windowController(for: collection)?.mainViewController.tabBarViewController else { return }
        let prompt = request.prompt
        let selection = request.selection
        let content = NSHostingController(rootView: BrowserToolPermissionPromptView(prompt: prompt, selection: selection) { [weak self] decision in
            self?.answer(prompt.requestID, with: decision)
        })
        if #available(macOS 13.0, *), prompt.accessToolNames != nil {
            // Taking a tool out or undoing it changes the height.
            content.sizingOptions = .preferredContentSize
        }
        // A waiting prompt shows the AI icon; only tools that run without asking show their own.
        let icon = DesignSystemImages.Glyphs.Size16.aiGeneral
        let title = BrowserToolPermissionPromptText.title(toolName: prompt.toolName, targetsOtherTab: prompt.targetsOtherTab)
        let dismiss: () -> Void = { [weak self] in self?.answer(prompt.requestID, with: .dismiss) }
        let primary: () -> Void = { [weak self] in
            let decision: ClientToolPermissionDecision
            if prompt.accessToolNames != nil {
                decision = .allowAccess(excluding: Set(selection.removed))
            } else {
                decision = prompt.offersAllowForChat ? .allowForChat : .allowOnce
            }
            self?.answer(prompt.requestID, with: decision)
        }
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.contentViewController = content
        // Resized after showing, a popover drifts off its anchor.
        popover.contentSize = content.view.fittingSize
        let requestID = request.id
        let open: (NSView) -> Void = { [weak self, weak popover] anchor in
            guard let popover, !popover.isShown,
                  self?.shown.values.contains(where: { $0.requestID == requestID }) == true else { return }
            popover.show(positionedBelow: anchor.bounds.insetFromLineOfDeath(flipped: anchor.isFlipped), in: anchor)
            // Key, so its shortcuts only answer it and never a key press meant for the page or address bar.
            popover.contentViewController?.view.window?.makeKey()
        }
        // Before the button: it may call `open` right away.
        shown[key] = Shown(requestID: requestID, popover: popover, tabBar: tabBar,
                           keyMonitor: keyMonitor(dismiss: dismiss, primary: primary, popover: popover, ownerWindow: tabBar.view.window))
        tabBar.showBrowserToolPermissionButton(icon: icon, title: title, action: { _ in dismiss() }, shown: open)
    }

    // The browser window takes focus back from the popover, so its key presses answer too,
    // unless a text field such as the address bar has focus.
    private func keyMonitor(dismiss: @escaping () -> Void, primary: @escaping () -> Void, popover: NSPopover,
                            ownerWindow: NSWindow?) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak popover, weak ownerWindow] event in
            guard let popover, popover.isShown, let window = event.window else { return event }
            let inOwnerWindow = window === ownerWindow && !(window.firstResponder is NSText)
            guard window === popover.contentViewController?.view.window || inOwnerWindow else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            switch (event.keyCode, modifiers) {
            case (53, []): // Esc
                dismiss()
            case (36, .command), (76, .command): // ⌘Return, ⌘Enter
                primary()
            default:
                return event
            }
            return nil
        }
    }

    private func observeChanges(of collection: TabCollectionViewModel) {
        let key = ObjectIdentifier(collection)
        guard collectionChanges[key] == nil else { return }
        let selection = collection.$selectedTabViewModel.dropFirst().map { _ in TabIdentifier?.none }
        // Docking a floating chat opens the sidebar on the same session, which nothing else reports.
        let sidebarShown = (windowController(for: collection)?.mainViewController.aiChatCoordinator.sidebarPresenceDidChangePublisher
                            ?? Empty().eraseToAnyPublisher())
            .filter(\.isShown)
            .map { Optional($0.tabID) }
        collectionChanges[key] = selection.merge(with: sidebarShown)
            .sink { [weak self] sidebarTabID in
                Task { @MainActor in
                    if let sidebarTabID {
                        self?.translatablePages[sidebarTabID]?.isDotCleared = true
                    }
                    self?.refresh()
                }
            }
    }

    private func windowController(for collection: TabCollectionViewModel) -> MainWindowController? {
        windowControllersManager.mainWindowControllers.first { $0.mainViewController.tabCollectionViewModel === collection }
    }
}
