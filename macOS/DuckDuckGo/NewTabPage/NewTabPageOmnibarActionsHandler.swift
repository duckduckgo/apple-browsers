//
//  NewTabPageOmnibarActionsHandler.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import NewTabPage
import AppKit
import Suggestions
import Common
import FoundationExtensions
import AIChat
import History
import os.log
import PixelKit

final class NewTabPageOmnibarActionsHandler: NewTabPageOmnibarActionsHandling {

    private let promptHandler: AIChatPromptHandler
    private let windowControllersManager: WindowControllersManagerProtocol & AIChatTabManaging
    private let tabsPreferences: TabsPreferences
    private let historyCoordinator: HistoryCoordinating
    private let aiChatDeleter: AIChatDeleting
    private let termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer
    private let isShiftPressed: () -> Bool
    private let isCommandPressed: () -> Bool
    private let firePixel: (PixelKit.Event) -> Void
    /// Deletion-flow and suggested-prompt pixels fire at `.dailyAndCount`, matching the address-bar delete pixels.
    private let fireDailyCountPixel: (PixelKit.Event) -> Void
    private let presentDeleteConfirmation: @MainActor (String, NSWindow?) async -> Bool
    private let isPageContextErrorsEnabled: () -> Bool

    /// Called after the Customize Responses modal closes or the toggle is set, so the NTP config
    /// (sub-label + toggle state) is re-pushed to open New Tab Pages.
    var onCustomizeResponsesChanged: () -> Void = {}

    /// Resolves the submit pixel's model parameters from the sent model and effort; `nil` leaves them out.
    var newChatModelPixelParameters: (_ sentModelId: String?,
                                      _ sentReasoningEffort: String?,
                                      _ isImageGeneration: Bool) -> DuckAINewChatModelPixelParameters? = { _, _, _ in nil }

    /// Retains the Customize Responses modal host while it is presented over the NTP window.
    private var customizeResponsesModal: CustomizeResponsesModalController?

    init(promptHandler: AIChatPromptHandler = AIChatPromptHandler.shared,
         windowControllersManager: WindowControllersManagerProtocol & AIChatTabManaging,
         tabsPreferences: TabsPreferences,
         historyCoordinator: HistoryCoordinating,
         aiChatDeleter: AIChatDeleting,
         termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer,
         isShiftPressed: @escaping () -> Bool = { NSApp?.isShiftPressed ?? false },
         isCommandPressed: @escaping () -> Bool = { NSApp?.isCommandPressed ?? false },
         firePixel: @escaping (PixelKit.Event) -> Void = { PixelKit.fire($0, frequency: .dailyAndStandard) },
         fireDailyCountPixel: @escaping (PixelKit.Event) -> Void = { PixelKit.fire($0, frequency: .dailyAndCount, includeAppVersionParameter: true) },
         presentDeleteConfirmation: @escaping @MainActor (String, NSWindow?) async -> Bool = NewTabPageOmnibarActionsHandler.presentNativeDeleteConfirmation,
         isPageContextErrorsEnabled: @escaping () -> Bool) {
        self.promptHandler = promptHandler
        self.windowControllersManager = windowControllersManager
        self.tabsPreferences = tabsPreferences
        self.historyCoordinator = historyCoordinator
        self.aiChatDeleter = aiChatDeleter
        self.termsOfServiceDisclaimer = termsOfServiceDisclaimer
        self.isShiftPressed = isShiftPressed
        self.isCommandPressed = isCommandPressed
        self.firePixel = firePixel
        self.isPageContextErrorsEnabled = isPageContextErrorsEnabled
        self.fireDailyCountPixel = fireDailyCountPixel
        self.presentDeleteConfirmation = presentDeleteConfirmation
    }

    func submitSearch(_ term: String, target: NewTabPage.NewTabPageDataModel.OpenTarget) {
        // Check for the keyboard shortcut to open the chat
        if isShiftPressed() {
            submitChat(term, target: isCommandPressed() ? .newTab : .sameTab, modelId: nil, images: nil, mode: nil, toolChoice: nil, reasoningEffort: nil, pageContexts: nil, files: nil, textPasted: nil, aiTermsAccepted: false)
            return
        }

        firePixel(NewTabPagePixel.searchSubmitted)

        guard let mainWindowController = windowControllersManager.lastKeyMainWindowController else {
            Logger.newTabPageOmnibar.error("Failed to get mainWindowController in submitSearch")
            return
        }

        guard let url = Self.searchBoxURL(for: term) else {
            Logger.newTabPageOmnibar.error("Failed to create URL from term: \(term)")
            return
        }

        NewTabPageLinkOpener.open(
            url,
            source: Self.searchBoxSource(for: url),
            sender: .userScript,
            target: target.linkOpenTarget,
            sourceWindow: mainWindowController.window
        )
    }

    /// A Duck.ai URL is built as the web view will report it: HTTPS (Duck.ai serves nothing else), a lowercase
    /// host and a root path. When the tab's URL differs from the web view's, the tab replaces its content with
    /// the web view's URL and drops the source the chat was opened with.
    static func searchBoxURL(for term: String) -> URL? {
        guard let url = URL.makeURL(from: term) else { return nil }
        guard url.isDuckAIURL, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if url.isHttp, url.port == nil {
            components.scheme = URL.NavigationalScheme.https.rawValue
        }
        components.host = components.host?.lowercased()
        if components.path.isEmpty {
            components.path = "/"
        }
        return components.url ?? url
    }

    /// Duck.ai reached from the search box is a direct navigation; the box's Duck.ai mode is a separate path.
    private static func searchBoxSource(for url: URL) -> TabContent.URLSource {
        url.isDuckAIURL ? .attributedUI(.directNewTabPage) : .ui
    }

    func openSuggestion(_ suggestion: NewTabPageDataModel.Suggestion, target: NewTabPageDataModel.OpenTarget) {
        guard let mainWindowController = windowControllersManager.lastKeyMainWindowController else {
            Logger.newTabPageOmnibar.error("Failed to get mainWindowController")
            return
        }

        let appSuggestion = suggestion.toAppSuggestion()

        if let autocompletePixel = appSuggestion.autocompletePixel(from: .ntpSearchBox) {
            firePixel(autocompletePixel)
        }

        if case .internalPage(title: _, url: let url, _) = appSuggestion,
           url == .bookmarks || url.isSettingsURL {
            windowControllersManager.show(url: url,
                                          tabId: nil,
                                          source: .switchToOpenTab,
                                          newTab: true,
                                          selected: nil)
        } else if case .openTab(_, url: let url, tabId: let tabId, _) = appSuggestion {
            windowControllersManager.show(url: url,
                                          tabId: tabId,
                                          source: .switchToOpenTab,
                                          newTab: true,
                                          selected: nil)
        } else {
            URL.makeUrl(suggestion: appSuggestion, stringValueWithoutSuffix: "") { suggestionUrl, _, _ in
                guard let suggestionUrl else {
                    Logger.newTabPageOmnibar.error("Failed to convert suggestion to URL")
                    return
                }
                NewTabPageLinkOpener.open(
                    suggestionUrl,
                    source: Self.searchBoxSource(for: suggestionUrl),
                    sender: .userScript,
                    target: target.linkOpenTarget,
                    sourceWindow: mainWindowController.window
                )
            }
        }
    }

    func submitChat(_ chat: String,
                    target: NewTabPage.NewTabPageDataModel.OpenTarget,
                    modelId: String?,
                    images: [NewTabPage.NewTabPageDataModel.SubmitChatImage]?,
                    mode: String?,
                    toolChoice: [String]?,
                    reasoningEffort: String?,
                    pageContexts: [NewTabPage.NewTabPageDataModel.OmnibarPageContext]?,
                    files: [NewTabPage.NewTabPageDataModel.OmnibarPromptFile]?,
                    textPasted: [NewTabPage.NewTabPageDataModel.OmnibarPromptPastedText]?,
                    aiTermsAccepted: Bool) {
        let isImageGeneration = mode == AIChatNativePrompt.imageGenerationMode || toolChoice?.contains(AIChatRAGTool.imageGeneration.rawValue) == true
        firePixel(NewTabPagePixel.promptSubmitted(hasPastedText: textPasted?.isEmpty == false,
                                                  newChatModel: newChatModelPixelParameters(modelId, reasoningEffort, isImageGeneration)))

        // The NTP sends `aiTermsAccepted` only for an Ask click with its disclaimer on screen.
        termsOfServiceDisclaimer.acceptIfShown(aiTermsAccepted)

        if let images, !images.isEmpty {
            PixelKit.fire(AIChatPixel.aiChatNtpSubmitWithImage(imageCount: images.count), frequency: .dailyAndCount, includeAppVersionParameter: true)
        }

        if isImageGeneration {
            PixelKit.fire(AIChatPixel.aiChatNtpImageGenerationSubmitted, frequency: .dailyAndCount, includeAppVersionParameter: true)
        } else if mode == AIChatNativePrompt.voiceMode {
            PixelKit.fire(AIChatPixel.aiChatNewVoiceChatOmnibarNtp, frequency: .dailyAndStandard, includeAppVersionParameter: true)
        } else if toolChoice?.contains(AIChatRAGTool.webSearch.rawValue) == true {
            PixelKit.fire(AIChatPixel.aiChatNtpWebSearchSubmitted, frequency: .dailyAndCount, includeAppVersionParameter: true)
        }

        let tabOpener = AIChatTabOpener(
            promptHandler: promptHandler,
            aiChatTabManaging: windowControllersManager
        )

        var behavior = linkOpenBehavior(for: target, using: tabsPreferences)
        // Check for keyboard modifiers opening on a new tab
        if isCommandPressed() {
            behavior = .newTab(selected: isShiftPressed())
        }

        // Voice handoff: focus an existing voice tab in the same window if one is active,
        // otherwise open a fresh tab via `.mode(voiceMode)`. We must NOT fall through to
        // `.query(chat)` + `setData(nativePrompt)` below — the existing voice tab keeps its
        // in-progress state, and pushing a stale prompt would override the user's next real
        // submission (matches the Windows-browser `WillActivateExistingVoiceTab` guard).
        if mode == AIChatNativePrompt.voiceMode {
            let sourceCollection = windowControllersManager.lastKeyMainWindowController?
                .mainViewController.tabCollectionViewModel
            NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.newTabPageVoice)
            tabOpener.openVoiceSession(inSourceCollection: sourceCollection, behavior: behavior)
            return
        }

        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.newTabPage)
        tabOpener.openAIChatTab(with: .query(chat), behavior: behavior)

        // Re-set prompt after tab opener to include images, files, pasted text, attached page contexts, mode,
        // tool choice, model selection, and reasoning effort (tab opener overwrites with a plain query)
        let nativeImages = images?.map { AIChatNativePrompt.NativePromptImage(data: $0.data, format: $0.format) }
        let nativeFiles = files?.map { AIChatNativePrompt.NativePromptFile(data: $0.data, fileName: $0.fileName, mimeType: $0.mimeType) }
        let nativeTextPasted = textPasted.flatMap { $0.isEmpty ? nil : $0.map { AIChatNativePrompt.NativePromptPastedText(content: $0.content) } }
        let nativeReasoningEffort = reasoningEffort.flatMap(AIChatReasoningEffort.init(rawValue:))
        let pageContextPayload = (pageContexts?.map(Self.pageContextData(from:))).flatMap { $0.isEmpty ? nil : AIChatPageContextPayload.multiple($0) }
        let nativePrompt = AIChatNativePrompt.queryPrompt(chat,
                                                          autoSubmit: true,
                                                          toolChoice: toolChoice,
                                                          attachments: AIChatPromptAttachments(images: nativeImages, files: nativeFiles, textPasted: nativeTextPasted),
                                                          modelId: modelId,
                                                          pageContext: pageContextPayload,
                                                          mode: mode,
                                                          reasoningEffort: nativeReasoningEffort)
        // Marks an Ask click, like the address bar's input; the bridge turns it into the `termsAccepted` duck.ai reads.
        promptHandler.setData(nativePrompt.withTermsAccepted(aiTermsAccepted))
    }

    /// Fires on top of `promptSubmitted`, so the pair gives the share of NTP prompts sent from the chips.
    func suggestedPromptSubmitted(promptId: String) {
        fireDailyCountPixel(AIChatPixel.aiChatNtpSuggestedPromptSubmitted(promptId: promptId))
    }

    /// Converts a web-echoed `OmnibarPageContext` (the shape native originally returned from
    /// `omnibar_getTabContent`) into the `AIChatPageContextData` the Duck.ai native prompt carries.
    /// The base64 favicon `src` round-trips back into a `PageContextFavicon` href.
    private static func pageContextData(from context: NewTabPage.NewTabPageDataModel.OmnibarPageContext) -> AIChatPageContextData {
        let favicon = context.favicon.map { [AIChatPageContextData.PageContextFavicon(href: $0.src, rel: "icon")] } ?? []
        return AIChatPageContextData(
            title: context.title,
            favicon: favicon,
            url: context.url,
            content: context.content ?? "",
            truncated: context.truncated ?? false,
            fullContentLength: context.fullContentLength ?? 0,
            tabId: context.tabId,
            mimeType: context.mimeType ?? AIChatPageContextData.htmlMIMEType,
            data: context.data
        )
    }

    @MainActor
    func openAiChat(_ chatId: String, isPinned: Bool, trigger: NewTabPage.NewTabPageDataModel.OpenAiChatTrigger, target: NewTabPage.NewTabPageDataModel.OpenTarget) {
        let pixel: NewTabPagePixel
        switch (isPinned, trigger) {
        case (true, .mouse): pixel = .aiChatRecentChatSelectedPinnedMouse
        case (true, .keyboard): pixel = .aiChatRecentChatSelectedPinnedKeyboard
        case (false, .mouse): pixel = .aiChatRecentChatSelectedMouse
        case (false, .keyboard): pixel = .aiChatRecentChatSelectedKeyboard
        }
        firePixel(pixel)

        let tabOpener = AIChatTabOpener(
            promptHandler: promptHandler,
            aiChatTabManaging: windowControllersManager
        )

        var behavior = linkOpenBehavior(for: target, using: tabsPreferences)
        if isCommandPressed() {
            behavior = .newTab(selected: isShiftPressed())
        }

        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.newTabPageRecentChat)
        tabOpener.openAIChatTab(with: .existingChat(chatId: chatId), behavior: behavior)
    }

    func viewAllAiChats(target: NewTabPage.NewTabPageDataModel.OpenTarget) {
        PixelKit.fire(AIChatPixel.aiChatNtpViewAllChatsClicked, frequency: .dailyAndCount, includeAppVersionParameter: true)

        let tabOpener = AIChatTabOpener(
            promptHandler: promptHandler,
            aiChatTabManaging: windowControllersManager
        )

        var behavior = linkOpenBehavior(for: target, using: tabsPreferences)
        if isCommandPressed() {
            behavior = .newTab(selected: isShiftPressed())
        }

        NSApp.delegateTyped.aiChatConversationSourceHandler.setData(.newTabPageViewAllChats)
        tabOpener.openAIChatTab(with: .chatHistory, behavior: behavior)
    }

    @MainActor
    func openAttachmentPrivacyLearnMore(kind: NewTabPageDataModel.OmnibarAttachmentPrivacyKind) {
        AttachmentPrivacyDisclosurePixelFirer(surface: .newTabPage).fireLearnMoreTapped(kind: .init(kind))
        windowControllersManager.show(url: .aiChatUploadFilesAndImagesPrivacy, tabId: nil, source: .ui, newTab: true, selected: true)
    }

    @MainActor
    func attachmentErrorShown(error: String, reason: String) {
        guard isPageContextErrorsEnabled() else { return }
        fireDailyCountPixel(AIChatPixel.aiChatNtpAttachmentErrorShown(error: error, reason: reason))
    }

    @MainActor
    func openCustomizeResponses() {
        guard customizeResponsesModal == nil else { return }
        guard let mainWindowController = windowControllersManager.lastKeyMainWindowController,
              let window = mainWindowController.window else {
            Logger.newTabPageOmnibar.error("Failed to get key window in openCustomizeResponses")
            return
        }
        PixelKit.fire(AIChatPixel.aiChatNtpCustomizeResponsesOpened, frequency: .dailyAndCount, includeAppVersionParameter: true)
        let modal = CustomizeResponsesModalController(burnerMode: mainWindowController.mainViewController.tabCollectionViewModel.burnerMode)
        modal.onClose = { [weak self] in
            self?.customizeResponsesModal = nil
            self?.onCustomizeResponsesChanged()
        }
        customizeResponsesModal = modal
        modal.present(over: window)
    }

    @MainActor
    func openPrivacyTerms() {
        windowControllersManager.show(url: .aiChatPrivacyTerms, source: .ui, newTab: true, selected: true)
    }

    @MainActor
    func setCustomizeResponsesActive(_ active: Bool) {
        let burnerMode = windowControllersManager.lastKeyMainWindowController?.mainViewController.tabCollectionViewModel.burnerMode ?? .regular
        let handler = NSApp.delegateTyped.burnerDuckAiStorageRegistry?.handler(for: burnerMode) ?? NSApp.delegateTyped.duckAiNativeStorageHandler
        CustomizeResponsesStore(storageHandler: handler).setActive(active)
        onCustomizeResponsesChanged()
    }

    private func linkOpenBehavior(for target: NewTabPageDataModel.OpenTarget, using tabsPreferences: TabsPreferences) -> LinkOpenBehavior {
        switch target {
        case .sameTab:
            return .currentTab
        case .newTab:
            return .newTab(selected: tabsPreferences.switchToNewTabWhenOpened)
        case .newWindow:
            return .newWindow(selected: tabsPreferences.switchToNewTabWhenOpened)
        }
    }

    @MainActor
    func confirmDeleteAiChat(chatId: String, title: String, sourceWindow: NSWindow?) async -> Bool {
        fireDailyCountPixel(NewTabPagePixel.ntpAiChatRecentChatDeleteButtonClicked)

        guard await presentDeleteConfirmation(title, sourceWindow) else {
            fireDailyCountPixel(NewTabPagePixel.ntpAiChatRecentChatDeleteCancelled)
            return false
        }

        fireDailyCountPixel(NewTabPagePixel.ntpAiChatRecentChatDeleteConfirmed)
        // No wait needed: the native delete is synchronous and the NTP re-fetches via omnibar_getAiChats.
        aiChatDeleter.deleteChat(chatID: chatId)
        return true
    }

    @MainActor
    func removeSuggestion(_ url: String) {
        guard let url = URL(string: url) else {
            Logger.newTabPageOmnibar.error("removeSuggestion: invalid URL string")
            return
        }
        fireDailyCountPixel(NewTabPagePixel.ntpAutocompleteResultDeleted)
        historyCoordinator.removeUrlEntry(url, completion: nil)
    }

    /// Same dialog as the address-bar delete flow: a sheet on `sourceWindow`, or app-modal when nil.
    @MainActor
    static func presentNativeDeleteConfirmation(title: String, sourceWindow: NSWindow?) async -> Bool {
        let alert = NSAlert.recentChatDeleteConfirmation(title: title)

        let response: NSApplication.ModalResponse
        if let sourceWindow {
            response = await withCheckedContinuation { continuation in
                alert.beginSheetModal(for: sourceWindow) { continuation.resume(returning: $0) }
            }
        } else {
            response = await alert.runModal()
        }
        return response == .OK
    }

}

extension NewTabPageDataModel.Suggestion {

    func toAppSuggestion() -> Suggestion {
        switch self {
        case .phrase(let phrase):
            return .phrase(phrase: phrase)

        case .website(let urlString):
            guard let url = URL(string: urlString) else {
                return .unknown(value: urlString)
            }
            return .website(url: url)

        case .bookmark(let title, let urlString, let isFavorite, let score):
            guard let url = URL(string: urlString) else {
                return .unknown(value: urlString)
            }
            return .bookmark(title: title, url: url, isFavorite: isFavorite, score: score)

        case .historyEntry(let title, let urlString, let score):
            guard let url = URL(string: urlString) else {
                return .unknown(value: urlString)
            }
            return .historyEntry(title: title, url: url, score: score)

        case .internalPage(let title, let urlString, let score):
            guard let url = URL(string: urlString) else {
                return .unknown(value: urlString)
            }
            return .internalPage(title: title, url: url, score: score)

        case .openTab(let title, let tabId, let score):
            return .openTab(title: title, url: URL.empty, tabId: tabId, score: score)
        }
    }
}
