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

/// What took the Duck.ai button from a translate offer (R10).
enum TranslateOfferSuppressor: String {
    case browserTool = "browser_tool"
    case localModel = "local_model"
}

@MainActor
final class BrowserToolPermissionPromptPresenter {

    typealias Respond = @MainActor (ClientToolPermissionPrompt, ClientToolPermissionDecision, any ClientToolPermissionPrompting) -> Void

    private struct Request {
        enum Kind {
            case toolPrompt(ToolPrompt)
            case translateOffer(languageCode: String, choice: TranslateOfferChoice)
            case translateIcon(languageCode: String)

            var isTranslatePopover: Bool {
                if case .translateOffer = self { return true }
                return false
            }

            var isTranslateIcon: Bool {
                if case .translateIcon = self { return true }
                return false
            }
        }

        struct ToolPrompt {
            let prompt: ClientToolPermissionPrompt
            weak var prompter: (any ClientToolPermissionPrompting)?
            // Kept for the prompt's life, so tools taken out stay out when its popover is rebuilt.
            let selection: BrowserToolAccessSelection
        }

        let id: String
        let ownerTabID: TabIdentifier
        weak var collection: TabCollectionViewModel?
        let kind: Kind

        @MainActor var isLive: Bool {
            guard let collection else { return false }
            switch kind {
            case .toolPrompt(let tool): return tool.prompter != nil
            case .translateOffer, .translateIcon: return collection.indexInAllTabs(where: { $0.uuid == ownerTabID }) != nil
            }
        }

        var translateOfferLanguageCode: String? {
            switch kind {
            case .translateOffer(let languageCode, _), .translateIcon(let languageCode): return languageCode
            case .toolPrompt: return nil
            }
        }

        var translateOfferChoice: TranslateOfferChoice? {
            guard case .translateOffer(_, let choice) = kind else { return nil }
            return choice
        }
    }

    private struct Shown {
        let requestID: String
        let popover: NSPopover?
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
    private var translateOfferedTabIDs: Set<TabIdentifier> = []
    /// Tabs whose current page lost its offer to another prompt; the next page may offer again.
    private var translateOfferSuppressedTabIDs: Set<TabIdentifier> = []
    private weak var localModelPromptWindow: NSWindow?
    private let translatePages: TranslatePagesSetting
    private var translatePagesChanges: AnyCancellable?
    private let pixelFiring: PixelFiring?
    private var shownTranslateOfferIDs: Set<String> = []

    init(windowControllersManager: WindowControllersManagerProtocol,
         translatePages: TranslatePagesSetting = TranslatePagesSetting(),
         pixelFiring: PixelFiring? = PixelKit.shared,
         respond: @escaping Respond) {
        self.windowControllersManager = windowControllersManager
        self.translatePages = translatePages
        self.pixelFiring = pixelFiring
        self.respond = respond
        translatePagesChanges = translatePages.changes.sink { [weak self] in self?.refresh() }
    }

    func present(_ prompt: ClientToolPermissionPrompt, chatWebView: WKWebView?, prompter: any ClientToolPermissionPrompting) -> Bool {
        guard let ownerTabID = AIChatTabPickerSource.ownerTabID(for: chatWebView, in: windowControllersManager),
              let collection = AIChatTabPickerSource.ownerCollection(for: chatWebView, ownerTabID: ownerTabID, in: windowControllersManager),
              !collection.isBurner,
              let windowController = windowController(for: collection) else { return false }

        suppressTranslateOffers(in: collection, alsoOn: ownerTabID, by: .browserTool)
        requests.append(Request(id: prompt.requestID, ownerTabID: ownerTabID, collection: collection,
                                kind: .toolPrompt(.init(prompt: prompt, prompter: prompter, selection: BrowserToolAccessSelection()))))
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
        if case .toolPrompt(let tool) = request.kind, let prompter = tool.prompter {
            respond(tool.prompt, decision, prompter)
        }
        refresh()
    }

    // MARK: - Translate offer

    /// Offers to translate the page `tabID` just loaded in `window`, replacing its earlier offer; nil withdraws it
    /// and is sent for every new document.
    func offerTranslation(languageCode: String?, tabID: TabIdentifier, window: NSWindow? = nil) {
        if languageCode == nil { translateOfferSuppressedTabIDs.remove(tabID) }
        guard translateOfferLanguageCode(for: tabID) != languageCode else { return }
        requests.removeAll { $0.ownerTabID == tabID && $0.translateOfferLanguageCode != nil }
        if let languageCode, !translateOfferSuppressedTabIDs.contains(tabID),
           isAllowedByTranslatePages(languageCode),
           let collection = ownerCollection(ofTabID: tabID, shownIn: window),
           !collection.isBurner,
           windowController(for: collection)?.mainViewController.aiChatCoordinator.isSidebarOpen(for: tabID) != true {
            let kind: Request.Kind = translateOfferedTabIDs.contains(tabID)
                ? .translateIcon(languageCode: languageCode)
                : .translateOffer(languageCode: languageCode, choice: TranslateOfferChoice())
            if let suppressor = promptHoldingDuckAIButton(of: collection, for: tabID) {
                suppressTranslateOffer(on: tabID, by: suppressor, firesPixel: kind.isTranslatePopover)
            } else {
                requests.append(Request(id: UUID().uuidString, ownerTabID: tabID, collection: collection, kind: kind))
                observeChanges(of: collection)
            }
        }
        refresh()
    }

    /// The local-model prompt opens at `window`'s Duck.ai button.
    func localModelPromptWillShow(in window: NSWindow?) {
        localModelPromptWindow = window
        guard let collection = windowControllersManager.mainWindowControllers.first(where: { $0.window === window })?
            .mainViewController.tabCollectionViewModel else { return }
        suppressTranslateOffers(in: collection, by: .localModel)
        refresh()
    }

    func localModelPromptDidClose() {
        localModelPromptWindow = nil
        refresh()
    }

    // A tool prompt waiting on the offer's own tab would show there first, so it holds that tab's button too.
    private func promptHoldingDuckAIButton(of collection: TabCollectionViewModel, for tabID: TabIdentifier) -> TranslateOfferSuppressor? {
        if showsLocalModelPrompt(collection) {
            return .localModel
        }
        let shownID = shown[ObjectIdentifier(collection)]?.requestID
        if requests.contains(where: { $0.translateOfferLanguageCode == nil && $0.isLive && ($0.id == shownID || $0.ownerTabID == tabID) }) {
            return .browserTool
        }
        return nil
    }

    /// Closes the offer showing in `collection` and any on `tabID`; offers hidden on other tabs come back as usual (R8).
    private func suppressTranslateOffers(in collection: TabCollectionViewModel, alsoOn tabID: TabIdentifier? = nil,
                                         by suppressor: TranslateOfferSuppressor) {
        let shownID = shown[ObjectIdentifier(collection)]?.requestID
        let isSuppressed: (Request) -> Bool = { $0.translateOfferLanguageCode != nil && ($0.id == shownID || $0.ownerTabID == tabID) }
        let suppressed = requests.filter(isSuppressed)
        requests.removeAll(where: isSuppressed)
        suppressed.forEach { suppressTranslateOffer(on: $0.ownerTabID, by: suppressor, firesPixel: $0.kind.isTranslatePopover) }
    }

    private func suppressTranslateOffer(on tabID: TabIdentifier, by suppressor: TranslateOfferSuppressor, firesPixel: Bool) {
        guard translateOfferSuppressedTabIDs.insert(tabID).inserted, firesPixel else { return }
        pixelFiring?.fire(TranslateOfferPixel.suppressed(by: suppressor), frequency: .dailyAndCount)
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

    private func isAllowedByTranslatePages(_ languageCode: String) -> Bool {
        translatePages.mode == .alwaysAsk && !translatePages.isExcluded(languageCode: languageCode)
    }

    /// The box's state lives with the offer, so a popover rebuilt on a tab switch keeps it.
    func translateOfferChoice(for tabID: TabIdentifier) -> TranslateOfferChoice? {
        requests.lazy.compactMap { $0.ownerTabID == tabID ? $0.translateOfferChoice : nil }.first
    }

    func translateOfferLanguageCode(for tabID: TabIdentifier) -> String? {
        requests.lazy.compactMap { $0.ownerTabID == tabID ? $0.translateOfferLanguageCode : nil }.first
    }

    func answerTranslateOffer(for tabID: TabIdentifier, _ answer: TranslateOfferAnswer) {
        guard let index = requests.firstIndex(where: { $0.ownerTabID == tabID && $0.translateOfferChoice != nil }) else { return }
        let request = requests.remove(at: index)
        shownTranslateOfferIDs.remove(request.id)
        translateOfferedTabIDs.insert(tabID)
        let dontAskAgain = request.translateOfferChoice?.dontAskAgain == true
        pixelFiring?.fire(TranslateOfferPixel.answered(answer, dontAskAgain: dontAskAgain), frequency: .dailyAndCount)
        if dontAskAgain, let languageCode = request.translateOfferLanguageCode {
            translatePages.exclude(languageCode: languageCode)
        }
        if answer == .translate {
            translate(request)
        }
        refresh()
    }

    /// The icon's click, which translates like the offer's Translate (R3).
    func translateWithIcon(for tabID: TabIdentifier) {
        guard let index = requests.firstIndex(where: { $0.ownerTabID == tabID && $0.kind.isTranslateIcon }) else { return }
        pixelFiring?.fire(TranslateOfferPixel.iconClicked, frequency: .dailyAndCount)
        translate(requests.remove(at: index))
        refresh()
    }

    /// The icon finished revealing. Only the request on the button counts: a stale reveal can finish after another tab took it. A tab switch back to the same page reveals it again, which doesn't count.
    func iconRevealed(for tabID: TabIdentifier) {
        guard let request = requests.first(where: { $0.ownerTabID == tabID && $0.kind.isTranslateIcon }),
              shown.values.contains(where: { $0.requestID == request.id }),
              shownTranslateOfferIDs.insert(request.id).inserted else { return }
        pixelFiring?.fire(TranslateOfferPixel.iconShown, frequency: .dailyAndCount)
    }

    private func translate(_ request: Request) {
        let collection = request.collection
        let translator = collection.flatMap(windowController(for:))?.mainViewController.aiChatTranslator
        Task {
            // The translator reads the selected tab, which a tool prompt can change before this runs.
            guard collection?.selectedTabViewModel?.tab.uuid == request.ownerTabID else { return }
            await translator?.translateCurrentPage()
        }
    }

    private var isRefreshing = false

    private func refresh() {
        // Showing an offer records its language, and that write notifies back here.
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        requests.removeAll { !$0.isLive || !($0.translateOfferLanguageCode.map(isAllowedByTranslatePages) ?? true) }
        shownTranslateOfferIDs.formIntersection(requests.map(\.id))
        let collections = Dictionary(requests.compactMap { request in request.collection.map { (ObjectIdentifier($0), $0) } },
                                     uniquingKeysWith: { first, _ in first })

        for (key, current) in shown {
            let next = collections[key].flatMap(oldestRequest(selectedIn:))
            guard next?.id != current.requestID else { continue }
            shown[key] = nil
            current.popover?.close()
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
        collectionChanges = collectionChanges.filter { collections[$0.key] != nil }
    }

    private func oldestRequest(selectedIn collection: TabCollectionViewModel) -> Request? {
        guard let selectedTabID = collection.selectedTabViewModel?.tab.uuid else { return nil }
        // An offer on a tab switched to under the local-model prompt waits until that prompt closes.
        let holdsOffers = showsLocalModelPrompt(collection)
        return requests.first { $0.collection === collection && $0.ownerTabID == selectedTabID && !(holdsOffers && $0.translateOfferLanguageCode != nil) }
    }

    private func showsLocalModelPrompt(_ collection: TabCollectionViewModel) -> Bool {
        localModelPromptWindow != nil && localModelPromptWindow === windowController(for: collection)?.window
    }

    private func show(_ request: Request, in collection: TabCollectionViewModel, key: ObjectIdentifier) {
        guard let tabBar = windowController(for: collection)?.mainViewController.tabBarViewController else { return }
        let tabID = request.ownerTabID
        let content: NSViewController
        let icon: NSImage
        let title: String
        let dismiss: () -> Void
        let close: () -> Void
        let primary: () -> Void
        switch request.kind {
        case .toolPrompt(let tool):
            let prompt = tool.prompt
            let selection = tool.selection
            let hosting = NSHostingController(rootView: BrowserToolPermissionPromptView(prompt: prompt, selection: selection) { [weak self] decision in
                self?.answer(prompt.requestID, with: decision)
            })
            if #available(macOS 13.0, *), prompt.accessToolNames != nil {
                // Taking a tool out or undoing it changes the height.
                hosting.sizingOptions = .preferredContentSize
            }
            content = hosting
            // A waiting prompt shows the AI icon; only tools that run without asking show their own.
            icon = DesignSystemImages.Glyphs.Size16.aiGeneral
            title = BrowserToolPermissionPromptText.title(toolName: prompt.toolName, targetsOtherTab: prompt.targetsOtherTab)
            dismiss = { [weak self] in self?.answer(prompt.requestID, with: .dismiss) }
            close = dismiss
            primary = { [weak self] in
                let decision: ClientToolPermissionDecision
                if prompt.accessToolNames != nil {
                    decision = .allowAccess(excluding: Set(selection.removed))
                } else {
                    decision = prompt.offersAllowForChat ? .allowForChat : .allowOnce
                }
                self?.answer(prompt.requestID, with: decision)
            }
        case .translateOffer(let languageCode, let choice):
            content = NSHostingController(rootView: TranslateOfferPromptView(
                pageLanguageName: TranslateOfferLanguage.name(of: languageCode) ?? languageCode,
                userLanguageName: TranslateOfferLanguage.name(of: Locale.preferredLanguages.first) ?? "",
                choice: choice
            ) { [weak self] translate in
                self?.answerTranslateOffer(for: tabID, translate ? .translate : .noThanks)
            })
            icon = DesignSystemImages.Glyphs.Size16.translateAi
            title = UserText.translateOfferTitle
            dismiss = { [weak self] in self?.answerTranslateOffer(for: tabID, .escape) }
            close = { [weak self] in self?.answerTranslateOffer(for: tabID, .close) }
            primary = { [weak self] in self?.answerTranslateOffer(for: tabID, .translate) }
        case .translateIcon(let languageCode):
            shown[key] = Shown(requestID: request.id, popover: nil, tabBar: tabBar, keyMonitor: nil)
            translatePages.recordOffered(languageCode: languageCode)
            tabBar.showBrowserToolShortcut(icon: DesignSystemImages.Glyphs.Size16.translateAi, title: UserText.aiChatTranslate, action: { [weak self] in
                self?.translateWithIcon(for: tabID)
            }, shown: { [weak self] in
                self?.iconRevealed(for: tabID)
            })
            return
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
            // AppKit skips the popover for a hidden window; only an offer that opened counts.
            guard popover.isShown else { return }
            // Only an offer the user could see counts, and the reveal can be cut short by a tab switch.
            if let languageCode = request.translateOfferLanguageCode {
                self?.translateOfferedTabIDs.insert(tabID)
                self?.translatePages.recordOffered(languageCode: languageCode)
                if self?.shownTranslateOfferIDs.insert(requestID).inserted == true {
                    self?.pixelFiring?.fire(TranslateOfferPixel.shown, frequency: .dailyAndCount)
                }
            }
        }
        // Before the button: it may call `open` right away.
        shown[key] = Shown(requestID: requestID, popover: popover, tabBar: tabBar,
                           keyMonitor: keyMonitor(dismiss: dismiss, primary: primary, popover: popover, ownerWindow: tabBar.view.window))
        tabBar.showBrowserToolPermissionButton(icon: icon, title: title, action: { _ in close() }, shown: open)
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
                        self?.requests.removeAll { $0.ownerTabID == sidebarTabID && $0.translateOfferLanguageCode != nil }
                    }
                    self?.refresh()
                }
            }
    }

    private func windowController(for collection: TabCollectionViewModel) -> MainWindowController? {
        windowControllersManager.mainWindowControllers.first { $0.mainViewController.tabCollectionViewModel === collection }
    }
}
