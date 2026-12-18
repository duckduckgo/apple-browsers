//
//  AIChatUserScriptHandling.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import AppKitExtensions
import AppKit
import BrowserServicesKit
import Combine
import Common
import FoundationExtensions
import Foundation
import PixelExperimentKit
import PixelKit
import Subscription
import UserScript
import OSLog
import PrivacyConfig
import DDGSync
import WebKit

/// One read of a tab's page context, with why it failed when it did.
enum AIChatPageContextRead {
    case read(AIChatPageContextData)
    /// A document over `DocumentPageContextProvider.maxDocumentBytes`: metadata only, no bytes.
    case tooLarge(AIChatPageContextData)
    case failed(PageContextExtractionOutcome.FailureReason)

    var pageContext: AIChatPageContextData? {
        switch self {
        case .read(let context), .tooLarge(let context): return context
        case .failed: return nil
        }
    }
}

protocol AIChatMetricReportingHandling {
    func didReportMetric(_ metric: AIChatMetric, completion: (() -> Void)?)
}

enum AIChatUserScriptErrorFailureReason: String {
    case keyNotFound = "key_not_found"
    case typeMismatch = "type_mismatch"
    case valueNotFound = "value_not_found"
    case dataCorrupted = "data_corrupted"
    case unknownDecodingError = "unknown_decoding_error"

    init(error: Error) {
        switch error {
        case DecodingError.keyNotFound(_, _):
            self = .keyNotFound
        case DecodingError.typeMismatch(_, _):
            self = .typeMismatch
        case DecodingError.valueNotFound(_, _):
            self = .valueNotFound
        case DecodingError.dataCorrupted(_):
            self = .dataCorrupted
        default:
            self = .unknownDecodingError
        }
    }
}

enum AIChatUserScriptErrorEvent: Equatable {
    case reportMetricDecodingFailed(error: Error?, failureReason: AIChatUserScriptErrorFailureReason)

    static func == (lhs: AIChatUserScriptErrorEvent, rhs: AIChatUserScriptErrorEvent) -> Bool {
        switch (lhs, rhs) {
        case (.reportMetricDecodingFailed, .reportMetricDecodingFailed):
            return true
        }
    }
}

final class AIChatUserScriptErrorEventMapper: EventMapping<AIChatUserScriptErrorEvent> {

    init(pixelFiring: PixelFiring?) {
        super.init { event, _, _, _ in
            switch event {
            case .reportMetricDecodingFailed(let error, let failureReason):
                let nsError = error.map { $0 as NSError }
                pixelFiring?.fire(
                    AIChatPixel.aiChatReportMetricDecodeError(nsError, failureReason: failureReason),
                    frequency: .dailyAndCount
                )
            }
        }
    }

    @available(*, unavailable, message: "Use init(pixelFiring:) instead")
    override init(mapping: @escaping EventMapping<AIChatUserScriptErrorEvent>.Mapping) {
        fatalError("Use init(pixelFiring:) instead")
    }
}

// swiftlint:disable inclusive_language
protocol AIChatUserScriptHandling: AnyObject {
    @MainActor func openAIChatSettings(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func getAIChatNativeConfigValues(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func attachmentPrivacyShouldDisplay(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func captureScreenshot(params: Any, message: UserScriptMessage) async -> Encodable?
    func closeAIChat(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func getAIChatNativePrompt(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func openAIChat(params: Any, message: UserScriptMessage) async -> Encodable?
    func getAIChatNativeHandoffData(params: Any, message: UserScriptMessage) -> Encodable?
    func recordChat(params: Any, message: UserScriptMessage) -> Encodable?
    func restoreChat(params: Any, message: UserScriptMessage) -> Encodable?
    func removeChat(params: Any, message: UserScriptMessage) -> Encodable?
    @MainActor func openSummarizationSourceLink(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func openTranslationSourceLink(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func openAIChatLink(params: Any, message: UserScriptMessage) async -> Encodable?
    var aiChatNativePromptPublisher: AnyPublisher<AIChatNativePrompt, Never> { get }

    @MainActor func getAIChatPageContext(params: Any, message: UserScriptMessage) async -> Encodable?
    func getAIChatSelectionContext(params: Any, message: UserScriptMessage) -> Encodable?
    var pageContextPublisher: AnyPublisher<PageContextResponse, Never> { get }
    var selectionContextPublisher: AnyPublisher<AIChatSelectionContextData, Never> { get }
    var pageContextRequestedPublisher: AnyPublisher<Void, Never> { get }
    var pageContextConsumedPublisher: AnyPublisher<Void, Never> { get }
    var pageContextRemovedPublisher: AnyPublisher<Void, Never> { get }
    var pageContextAddedPublisher: AnyPublisher<Void, Never> { get }
    var chatRestorationDataPublisher: AnyPublisher<AIChatRestorationData?, Never> { get }
    var responseReceivedPublisher: AnyPublisher<Void, Never> { get }
    var syncStatusPublisher: AnyPublisher<AIChatSyncHandler.SyncStatus, Never> { get }

    var messageHandling: AIChatMessageHandling { get }

    var isFireWindowProvider: (() -> Bool)? { get set }
    var isSidebarProvider: (() -> Bool)? { get set }
    var attachmentPrivacyDisclosureProvider: (() -> AttachmentPrivacyDisclosure)? { get set }
    var isLinkedPageLoadingProvider: (() -> Bool)? { get set }
    var directNavigationFallback: AIChatConversationSource? { get set }

    func submitAIChatNativePrompt(_ prompt: AIChatNativePrompt)
    func submitAIChatPageContext(_ response: PageContextResponse)
    func submitAIChatSelectionContext(_ selection: AIChatSelectionContextData)
    func resetConversationSourceForNewDocument()

    @MainActor func getAIChatOpenTabs(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func getAIChatTabContent(params: Any, message: UserScriptMessage) async -> Encodable?

    // MARK: Browser tools

    @MainActor func executeClientTool(params: Any, message: UserScriptMessage, permissionPrompter: (any ClientToolPermissionPrompting)?) async -> Encodable?
    func togglePageContextTelemetry(params: Any, message: UserScriptMessage) -> Encodable?
    func responseReceived(params: Any, message: UserScriptMessage) -> Encodable?
    @MainActor func reportMetric(params: Any, message: UserScriptMessage) async -> Encodable?
    func storeMigrationData(params: Any, message: UserScriptMessage) -> Encodable?
    func getMigrationDataByIndex(params: Any, message: UserScriptMessage) -> Encodable?
    func getMigrationInfo(params: Any, message: UserScriptMessage) -> Encodable?
    func clearMigrationData(params: Any, message: UserScriptMessage) -> Encodable?

    // Sync
    func getSyncStatus(params: Any, message: UserScriptMessage) -> Encodable?
    func getScopedSyncAuthToken(params: Any, message: UserScriptMessage) async -> Encodable?
    func encryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable?
    func decryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable?
    func sendToSyncSettings(params: Any, message: UserScriptMessage) -> Encodable?
    func sendToSetupSync(params: Any, message: UserScriptMessage) -> Encodable?
    func setAIChatHistoryEnabled(params: Any, message: UserScriptMessage) -> Encodable?

    /// Voice-session lifecycle messages from Duck.ai. Native rebroadcasts them as
    /// `aiChatVoiceSessionStarted` / `aiChatVoiceSessionEnded` notifications carrying the
    /// source `WKWebView` as `object`, so observers (`VoiceSessionTracker`) can map back
    /// to the owning `Tab` and decide whether to focus it instead of opening a new one.
    @MainActor func voiceSessionStarted(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func voiceSessionEnded(params: Any, message: UserScriptMessage) async -> Encodable?

    /// Posted by Duck.ai when `getUserMedia()` rejects while starting voice chat. Native uses
    /// the carried `reason` (the JS error name, e.g. `"NotAllowedError"`) to decide whether
    /// to surface a system-permission remediation prompt.
    @MainActor func voiceChatStartFailed(params: Any, message: UserScriptMessage) async -> Encodable?

    /// Posted by Duck.ai when `getUserMedia()` rejects while starting dictation. Mirrors
    /// `voiceChatStartFailed` but surfaces dictation-specific remediation copy.
    @MainActor func dictationStartFailed(params: Any, message: UserScriptMessage) async -> Encodable?

    /// Posted by the Customize Responses card placement when the user dismisses it.
    @MainActor func customizeResponsesModalClosed(params: Any, message: UserScriptMessage) async -> Encodable?

    /// Requested by the duckduckgo.com homepage for the chats it lists under its chat box.
    @MainActor func getAIChats(params: Any, message: UserScriptMessage) async -> Encodable?

    @MainActor func askAboutPage(params: Any, message: UserScriptMessage) async -> Encodable?

    // Bonus offer
    /// The record to push to Duck.ai after every change, while the offer is enabled.
    var bonusRecordPayloadPublisher: AnyPublisher<AIChatBonusRecordPayload, Never> { get }
    func getAIChatBonusRecord(params: Any, message: UserScriptMessage) -> Encodable?
    func getAIChatNewBonusRecord(params: Any, message: UserScriptMessage) -> Encodable?
    func aiChatBonusRedeemOutcome(params: Any, message: UserScriptMessage) -> Encodable?
    func aiChatBonusDismiss(params: Any, message: UserScriptMessage) -> Encodable?
    func aiChatBonusEnd(params: Any, message: UserScriptMessage) -> Encodable?
}

final class AIChatUserScriptHandler: AIChatUserScriptHandling {
    public let messageHandling: AIChatMessageHandling
    public let aiChatNativePromptPublisher: AnyPublisher<AIChatNativePrompt, Never>
    public let pageContextPublisher: AnyPublisher<PageContextResponse, Never>
    public let selectionContextPublisher: AnyPublisher<AIChatSelectionContextData, Never>
    public let pageContextRequestedPublisher: AnyPublisher<Void, Never>
    public let pageContextConsumedPublisher: AnyPublisher<Void, Never>
    public let pageContextRemovedPublisher: AnyPublisher<Void, Never>
    public let pageContextAddedPublisher: AnyPublisher<Void, Never>
    public let chatRestorationDataPublisher: AnyPublisher<AIChatRestorationData?, Never>
    public let responseReceivedPublisher: AnyPublisher<Void, Never>
    public let syncStatusPublisher: AnyPublisher<AIChatSyncHandler.SyncStatus, Never>

    private let aiChatNativePromptSubject = PassthroughSubject<AIChatNativePrompt, Never>()
    private let pageContextSubject = PassthroughSubject<PageContextResponse, Never>()
    private var pageContextError: PageContextResponse.PageContextError?
    /// Duck.ai pulls once per document, then takes pushes live.
    private var hasPulledPageContext = false
    private let selectionContextSubject = PassthroughSubject<AIChatSelectionContextData, Never>()
    private let pageContextRequestedSubject = PassthroughSubject<Void, Never>()
    private let pageContextConsumedSubject = PassthroughSubject<Void, Never>()
    private let pageContextRemovedSubject = PassthroughSubject<Void, Never>()
    private let pageContextAddedSubject = PassthroughSubject<Void, Never>()
    private let chatRestorationDataSubject = PassthroughSubject<AIChatRestorationData?, Never>()
    private let responseReceivedSubject = PassthroughSubject<Void, Never>()
    private let syncStatusSubject = PassthroughSubject<AIChatSyncHandler.SyncStatus, Never>()
    private var syncObserverCancellable: AnyCancellable?
    private var storage: AIChatPreferencesStorage
    private let windowControllersManager: WindowControllersManagerProtocol
    private let notificationCenter: NotificationCenter
    private let pixelFiring: PixelFiring?
    private let aiChatUserScriptErrorEventMapper: EventMapping<AIChatUserScriptErrorEvent>
    private let statisticsLoader: DuckAIPromptAtbRefreshing?
    private let syncServiceProvider: () -> DDGSyncing?
    private let syncErrorHandler: SyncErrorHandling
    private let featureFlagger: FeatureFlagger
    private let freeTrialConversionService: FreeTrialConversionInstrumentationService
    private let migrationStore = AIChatMigrationStore()
    private let voiceChatFailureHandler: DuckAiVoiceChatFailureHandling
    private let browserTools: AIChatBrowserToolsService
    private let localModelService: AIChatLocalModelServing?
    private let fireNewAIChatExperimentPixels: () -> Void
    private let featureDiscovery: FeatureDiscovery
    private let termsOfServiceStore: DuckAiTermsOfServiceStore
    private let bonusHandler: AIChatBonusHandling
    private let bonusMessageLog: AIChatBonusMessageLogging?
    private let isSparkleBuild: Bool
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    /// The attacher for the tab whose web view sent the message, or nil when that tab isn't its window's selected one.
    private let linkContextAttacherProvider: @MainActor (WKWebView) -> AIChatLinkContextAttaching?
    private var screenshotProvider: AIChatScreenshotProviding?

    var isFireWindowProvider: (() -> Bool)?
    var isSidebarProvider: (() -> Bool)?
    var attachmentPrivacyDisclosureProvider: (() -> AttachmentPrivacyDisclosure)?
    var isLinkedPageLoadingProvider: (() -> Bool)?

    /// Surface that opened this chat, consumed once per document and retained for its pixels.
    private var conversationSource: AIChatConversationSource?
    private var didConsumeConversationSource = false
    private let conversationSourceHandler: AIChatConversationSourceHandler
    private let homepageAiChatsProvider: HomepageAiChatsProvider?

    /// How this document was reached, such as a direct navigation to Duck.ai or a link from a
    /// DuckDuckGo page; used only when no surface stamped the chat. The navigation can commit after
    /// the chat already loaded, so a late value is still adopted.
    var directNavigationFallback: AIChatConversationSource? {
        didSet {
            if didConsumeConversationSource, conversationSource == nil {
                conversationSource = directNavigationFallback
            }
        }
    }

    /// Set when a native composer hands this chat a prompt to send on its own, so the next prompt
    /// pixel reports that composer instead of the chat's own window.
    private var hasPendingNativePrompt = false

    /// Whether page context with content is currently attached to this chat — set by the native
    /// auto-attach push and updated by the frontend's add/remove toggle. Read at prompt submit for
    /// the conversation pixels' `hasPageContext`. Best-effort, mirroring Windows: only sidebar chats
    /// (whose underlying page is attachable) can report true.
    private var hasAttachedPageContext = false

    /// An unstamped chat reports `.unattributed` rather than dropping the parameter.
    private var pixelConversationSource: AIChatConversationSource { conversationSource ?? .unattributed }

    init(
        storage: AIChatPreferencesStorage,
        messageHandling: AIChatMessageHandling = AIChatMessageHandler(),
        windowControllersManager: WindowControllersManagerProtocol,
        pixelFiring: PixelFiring?,
        statisticsLoader: DuckAIPromptAtbRefreshing?,
        syncServiceProvider: @escaping () -> DDGSyncing?,
        syncErrorHandler: SyncErrorHandling,
        featureFlagger: FeatureFlagger,
        aiChatUserScriptErrorEventMapper: EventMapping<AIChatUserScriptErrorEvent>? = nil,
        freeTrialConversionService: FreeTrialConversionInstrumentationService = Application.appDelegate.freeTrialConversionService,
        notificationCenter: NotificationCenter = .default,
        voiceChatFailureHandler: DuckAiVoiceChatFailureHandling? = nil,
        conversationSourceHandler: AIChatConversationSourceHandler = Application.appDelegate.aiChatConversationSourceHandler,
        browserTools: AIChatBrowserToolsService = Application.appDelegate.aiChatBrowserToolsService,
        fireNewAIChatExperimentPixels: @escaping () -> Void = PixelKit.fireNewAIChatExperimentPixels,
        featureDiscovery: FeatureDiscovery = DefaultFeatureDiscovery(),
        homepageAiChatsProvider: HomepageAiChatsProvider? = nil,
        termsOfServiceStore: DuckAiTermsOfServiceStore = DuckAiTermsOfServiceStore(),
        localModelService: AIChatLocalModelServing? = nil,
        bonusHandler: AIChatBonusHandling = Application.appDelegate.aiChatBonusOffer.handler,
        bonusMessageLog: AIChatBonusMessageLogging? = nil,
        isSparkleBuild: Bool = StandardApplicationBuildType().isSparkleBuild,
        aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable = Application.appDelegate.aiChatMenuConfiguration,
        linkContextAttacherProvider: @escaping @MainActor (WKWebView) -> AIChatLinkContextAttaching? = AIChatUserScriptHandler.selectedTabLinkContextAttacher,
        screenshotProvider: AIChatScreenshotProviding? = nil
    ) {
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.linkContextAttacherProvider = linkContextAttacherProvider
        self.storage = storage
        self.screenshotProvider = screenshotProvider
        self.localModelService = localModelService
        self.termsOfServiceStore = termsOfServiceStore
        self.bonusHandler = bonusHandler
        self.bonusMessageLog = bonusMessageLog
        self.isSparkleBuild = isSparkleBuild
        self.messageHandling = messageHandling
        self.windowControllersManager = windowControllersManager
        self.browserTools = browserTools
        self.featureDiscovery = featureDiscovery
        self.pixelFiring = pixelFiring
        self.aiChatUserScriptErrorEventMapper = aiChatUserScriptErrorEventMapper ?? AIChatUserScriptErrorEventMapper(pixelFiring: pixelFiring)
        self.statisticsLoader = statisticsLoader
        self.syncServiceProvider = syncServiceProvider
        self.syncErrorHandler = syncErrorHandler
        self.notificationCenter = notificationCenter
        self.featureFlagger = featureFlagger
        self.freeTrialConversionService = freeTrialConversionService
        self.conversationSourceHandler = conversationSourceHandler
        self.homepageAiChatsProvider = homepageAiChatsProvider
        self.fireNewAIChatExperimentPixels = fireNewAIChatExperimentPixels
        self.voiceChatFailureHandler = voiceChatFailureHandler ?? DuckAiVoiceChatFailureHandler(
            permissionCenterPresenter: NotificationCenterPermissionCenterPresenter(
                notificationCenter: notificationCenter,
                // Posting the notification is enough — the address-bar observer dedupes
                // against its own popover state. From here we can't see UI state without
                // pulling AppKit in, so the probe defaults to `false`.
                isPresentedProvider: { _ in false }
            )
        )
        self.aiChatNativePromptPublisher = aiChatNativePromptSubject.eraseToAnyPublisher()
        self.pageContextPublisher = pageContextSubject.eraseToAnyPublisher()
        self.selectionContextPublisher = selectionContextSubject.eraseToAnyPublisher()
        self.pageContextRequestedPublisher = pageContextRequestedSubject.eraseToAnyPublisher()
        self.pageContextConsumedPublisher = pageContextConsumedSubject.eraseToAnyPublisher()
        self.pageContextRemovedPublisher = pageContextRemovedSubject.eraseToAnyPublisher()
        self.pageContextAddedPublisher = pageContextAddedSubject.eraseToAnyPublisher()
        self.chatRestorationDataPublisher = chatRestorationDataSubject.eraseToAnyPublisher()
        self.responseReceivedPublisher = responseReceivedSubject.eraseToAnyPublisher()
        self.syncStatusPublisher = syncStatusSubject.eraseToAnyPublisher()

        setUpSyncStatusObserverIfNeeded()
    }

    enum AIChatKeys {
        static let aiChatPayload = "aiChatPayload"
        static let serializedChatData = "serializedChatData"
    }

    @MainActor public func openAIChatSettings(params: Any, message: UserScriptMessage) async -> Encodable? {
        windowControllersManager.showTab(with: .settings(pane: .aiChat))
        return nil
    }

    @MainActor public func getAIChatNativeConfigValues(params: Any, message: UserScriptMessage) async -> Encodable? {
        // Consume exactly once per document, at load, before the user can submit a prompt. Guarded by
        // a flag (not by `conversationSource == nil`) so a chat that loaded with an empty mailbox
        // can't later steal a different chat's pending source on a subsequent config fetch.
        if !didConsumeConversationSource {
            didConsumeConversationSource = true
            let url = message.messageWebView?.url
            // Only a chat may claim the stamp: duckduckgo.com's other pages fetch this config too, and
            // the mailbox is app-wide. A nil URL can't be told apart from a chat, so it consumes.
            if url == nil || url?.isDuckAIURL == true {
                conversationSource = conversationSourceHandler.consumeData()
                    ?? (url?.isDuckAIOpenedFromHomepage == true ? .duckduckgoHomepage : nil)
                    ?? directNavigationFallback
            }
        }
        let isFireWindow = isFireWindowProvider?() ?? false
        var config = messageHandling.getNativeConfigValues(isFireWindow: isFireWindow)
        config.localModel = localModelService?.config()
        config.supportsAskAboutPage = canAskAboutPage(from: message)
        config.screenshotModes = resolvedScreenshotProvider().screenshotModes
        return config
    }

    // MARK: - Ask about a search result

    @MainActor public func askAboutPage(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard canAskAboutPage(from: message),
              let payload: AskAboutPage = DecodableHelper.decode(from: params),
              let url = URL(string: payload.url),
              LinkedPageContextLoader.isSupported(url),
              let webView = message.messageWebView,
              let attacher = linkContextAttacherProvider(webView) else {
            return nil
        }
        attacher.askAboutLink(url, linkType: .serp, source: .serpMenu)
        return nil
    }

    /// Only DuckDuckGo search results in a tab's main frame may ask, and only where a link's context menu
    /// would offer "Ask About Page" on them.
    @MainActor
    private func canAskAboutPage(from message: UserScriptMessage) -> Bool {
        guard message.isMainFrame,
              isSidebarProvider?() != true,
              let url = message.messageWebView?.url,
              url.isDuckDuckGoSearch, !url.isDuckAIURL else {
            return false
        }
        return aiChatMenuConfiguration.shouldDisplayAskAboutLinkMenuItem(onSERP: true)
    }

    @MainActor
    static func selectedTabLinkContextAttacher(for webView: WKWebView) -> AIChatLinkContextAttaching? {
        guard let mainViewController = (webView.window?.windowController as? MainWindowController)?.mainViewController,
              mainViewController.tabCollectionViewModel.selectedTabViewModel?.tab.webView === webView else {
            return nil
        }
        return mainViewController.aiChatLinkContextAttacher
    }

    @MainActor
    public func attachmentPrivacyShouldDisplay(params: Any, message: UserScriptMessage) async -> Encodable? {
        AttachmentPrivacyShouldDisplayResponse(show: attachmentPrivacyDisclosureProvider?().claim() ?? false)
    }

    // MARK: - Screenshot

    @MainActor
    public func captureScreenshot(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard let request: AIChatCaptureScreenshotRequest = DecodableHelper.decode(from: params) else {
            return AIChatCaptureScreenshotResponse.cancelled
        }
        return await resolvedScreenshotProvider().captureScreenshot(mode: request.mode,
                                                                    requestingWebView: message.messageWebView,
                                                                    source: isSidebarProvider?() == true ? .sidebar : .duckai)
    }

    @MainActor
    private func resolvedScreenshotProvider() -> AIChatScreenshotProviding {
        if let screenshotProvider { return screenshotProvider }
        let provider = AIChatScreenshotProvider(featureFlagger: featureFlagger)
        screenshotProvider = provider
        return provider
    }

    // MARK: - Homepage chat suggestions

    @MainActor public func getAIChats(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard HomepageAiChatsProvider.isHomepageMessage(host: message.messageHost),
              let homepageAiChatsProvider else {
            return HomepageAiChatsResponse.empty
        }
        let request: HomepageAiChatsRequest = DecodableHelper.decode(from: params) ?? HomepageAiChatsRequest()
        return await homepageAiChatsProvider.chats(for: request)
    }

    /// A committed document is a new conversation as far as attribution goes — a tab reused for a
    /// second chat must not keep the first one's source.
    func resetConversationSourceForNewDocument() {
        didConsumeConversationSource = false
        conversationSource = nil
        directNavigationFallback = nil
        hasPendingNativePrompt = false
        hasPulledPageContext = false
    }

    func closeAIChat(params: Any, message: UserScriptMessage) async -> Encodable? {
        if let floatingWindow = await message.messageWebView?.window as? AIChatFloatingWindow {
            await MainActor.run {
                floatingWindow.close()
            }
            return nil
        }

        let isSidebar = await message.messageWebView?.url?.hasAIChatSidebarPlacementParameter == true

        if isSidebar {
            guard let mainViewController = await windowControllersManager.mainWindowController?.mainViewController else {
                return nil
            }

            if let currentTabID = await mainViewController.tabCollectionViewModel.selectedTabViewModel?.tab.uuid {
                await mainViewController.aiChatCoordinator.closeChat(for: currentTabID, withAnimation: true)
            }
        } else {
            await windowControllersManager.mainWindowController?.mainViewController.closeTab(nil)
        }
        return nil
    }

    @MainActor
    func getAIChatNativePrompt(params: Any, message: UserScriptMessage) async -> Encodable? {
        let prompt = messageHandling.getDataForMessageType(.nativePrompt)
        guard let nativePrompt = prompt as? AIChatNativePrompt else { return prompt }
        notePendingNativePromptIfNeeded(nativePrompt)
        return nativePrompt.withTermsAccepted(termsAcceptedMarker(for: nativePrompt))
    }

    @MainActor
    func getAIChatPageContext(params: Any, message: any UserScriptMessage) async -> Encodable? {
        guard let payload: GetPageContext = DecodableHelper.decode(from: params) else {
            return nil
        }
        hasPulledPageContext = true

        let pageContext = messageHandling.getDataForMessageType(.pageContext) as? AIChatPageContextData
        let pageContextError = pageContextError
        self.pageContextError = nil

        // On an explicit user action (Ask-About-Page chip or tapping a suggestion), the user wants
        // the page CONTENT attached. If we only have a signals-only payload (auto-attach off) or no
        // context, trigger a fresh collection and await it so the content is returned directly in
        // this response instead of arriving later via the submit push.
        if payload.reason == "userAction" {
            let hasAttachedContent = pageContext?.attached != false
                && pageContext?.hasAttachedPage == true
            if !hasAttachedContent {
                // The user asked for this page, so coming back empty-handed is a failed read: say so,
                // rather than a bare nil Duck.ai can't tell from "no page".
                guard let collected = await requestPageContextAndWait() else {
                    // A linked page still loading answers later with its own push.
                    return isLinkedPageLoadingProvider?() == true ? PageContextResponse(pageContext: nil) : .collectionFailed(.unavailable)
                }
                guard collected.pageContext != nil || collected.pageContextError != nil else {
                    return PageContextResponse.collectionFailed(.unavailable)
                }
                return collected
            }
        }

        return PageContextResponse(pageContext: pageContext, pageContextError: pageContextError)
    }

    /// Triggers a fresh page-context collection and awaits the collected result, so
    /// `getAIChatPageContext` can return the content directly via request/response instead of
    /// returning `nil` and relying on the later `submitAIChatPageContext` push. The pushed context
    /// arrives back through `pageContextSubject`; we subscribe before firing the request so a fast
    /// collection can't slip through, and race the result against `timeout`. The submit push still
    /// fires (it serves auto-collect/navigation flows), so the FE may also receive it that way.
    /// Mirrors `PageContextUserScript.collectAndWait`.
    @MainActor
    private func requestPageContextAndWait(timeout: TimeInterval = 5) async -> PageContextResponse? {
        let collectedContext = AsyncStream<PageContextResponse?> { continuation in
            var cancellable: AnyCancellable?
            cancellable = pageContextSubject
                // An unavailable linked page isn't this collection's result; a failed collect is.
                .filter { $0.pageContextError == nil || $0.isCollectionFailure }
                .first()
                .sink { result in
                    continuation.yield(result)
                    continuation.finish()
                }
            continuation.onTermination = { _ in cancellable?.cancel() }
            pageContextRequestedSubject.send()
        }

        return await withTaskGroup(of: PageContextResponse?.self) { group in
            group.addTask {
                for await result in collectedContext { return result }
                return nil
            }
            group.addTask {
                try? await Task.sleep(interval: timeout)
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }

    func getAIChatSelectionContext(params: Any, message: any UserScriptMessage) -> Encodable? {
        // Mirrors `getAIChatPageContext`: the FE pulls this on init to retrieve selections attached
        // before it was ready to receive pushes. Returned non-destructively — the FE dedupes by `id`.
        return SelectionContextResponse(selections: messageHandling.getSelectionContexts())
    }

    @MainActor
    func openAIChat(params: Any, message: UserScriptMessage) async -> Encodable? {
        var payload: AIChatPayload?
        if let paramsDict = params as? AIChatPayload {
            payload = paramsDict[AIChatKeys.aiChatPayload] as? AIChatPayload
        }

        notificationCenter.post(name: .aiChatNativeHandoffData, object: payload, userInfo: nil)
        return nil
    }

    public func getAIChatNativeHandoffData(params: Any, message: UserScriptMessage) -> Encodable? {
       messageHandling.getDataForMessageType(.nativeHandoffData)
    }

    public func recordChat(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        guard let params = params as? [String: String],
              let data = params[AIChatKeys.serializedChatData]
        else { return nil }

        messageHandling.setData(data, forMessageType: .chatRestorationData)
        chatRestorationDataSubject.send(data)
        return nil
    }

    public func restoreChat(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        guard let data = messageHandling.getDataForMessageType(.chatRestorationData) as? String
        else { return nil }

        return [AIChatKeys.serializedChatData: data]
    }

    public func removeChat(params: Any, message: any UserScriptMessage) -> (any Encodable)? {
        messageHandling.setData(nil, forMessageType: .chatRestorationData)
        chatRestorationDataSubject.send(nil)
        return nil
    }

    @MainActor func openSummarizationSourceLink(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        var modifiedParams = params as? [String: Any] ?? [:]
        modifiedParams["name"] = "summarization"
        return await openAIChatLink(params: modifiedParams, message: message)
    }

    @MainActor func openTranslationSourceLink(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        var modifiedParams = params as? [String: Any] ?? [:]
        modifiedParams["name"] = "translation"
        return await openAIChatLink(params: modifiedParams, message: message)
    }

    @MainActor func openAIChatLink(params: Any, message: any UserScriptMessage) async -> (any Encodable)? {
        guard let openLinkParams: OpenLink = DecodableHelper.decode(from: params),
              let url = openLinkParams.url.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }

        let isSidebar = message.messageWebView?.url?.hasAIChatSidebarPlacementParameter == true
        // Duck.ai linking to itself isn't a direct navigation; the chat it opens is attributed to the link.
        let duckAILinkSource: TabContent.URLSource? = url.isDuckAIURL ? .attributedUI(.duckAILink) : nil

        switch openLinkParams.target {
        case .sameTab where isSidebar == false: // for same tab outside of sidebar we force opening new tab to keep the AI chat tab
            windowControllersManager.show(url: url, source: duckAILinkSource ?? .switchToOpenTab, newTab: true, selected: true)
        default:
            windowControllersManager.open(url, source: duckAILinkSource ?? .link, target: nil, with: NSApp.currentEvent)
        }

        // Fire appropriate pixel based on the name parameter
        if let name = openLinkParams.name {
            switch name {
            case .summarization:
                pixelFiring?.fire(AIChatPixel.aiChatSummarizeSourceLinkClicked, frequency: .dailyAndStandard)
            case .translation:
                pixelFiring?.fire(AIChatPixel.aiChatTranslationSourceLinkClicked, frequency: .dailyAndStandard)
            case .pageContext:
                pixelFiring?.fire(AIChatPixel.aiChatPageContextSourceLinkClicked, frequency: .dailyAndStandard)
            }
        }

        return nil
    }

    func submitAIChatNativePrompt(_ prompt: AIChatNativePrompt) {
        notePendingNativePromptIfNeeded(prompt)
        aiChatNativePromptSubject.send(prompt.withTermsAccepted(termsAcceptedMarker(for: prompt)))
    }

    /// `true` only when the prompt was sent with Ask and the acceptance is on record; every other prompt
    /// reads `false`. `nil` omits the key wherever native Terms of Service is off.
    private func termsAcceptedMarker(for prompt: AIChatNativePrompt) -> Bool? {
        guard featureFlagger.isFeatureOn(.aiChatNativeTermsOfService) else { return nil }
        let sentWithAsk = prompt.termsAccepted == true
        let termsAccepted = sentWithAsk && termsOfServiceStore.hasAccepted
        Logger.aiChat.debug("[TermsOfService] Prompt crosses the bridge with termsAccepted=\(termsAccepted, privacy: .public) (sentWithAsk=\(sentWithAsk, privacy: .public))")
        return termsAccepted
    }

    private func notePendingNativePromptIfNeeded(_ prompt: AIChatNativePrompt?) {
        guard case .query(let query) = prompt?.tool, query.autoSubmit else { return }
        hasPendingNativePrompt = true
    }

    func submitAIChatPageContext(_ response: PageContextResponse) {
        messageHandling.setData(response.pageContext, forMessageType: .pageContext)
        // After its first pull Duck.ai has the failure from this push; keeping it would replay it on a later pull.
        pageContextError = response.isCollectionFailure && hasPulledPageContext ? nil : response.pageContextError
        hasAttachedPageContext = response.pageContext.map { $0.attached != false && $0.hasAttachedPage } ?? false
        pageContextSubject.send(response)
    }

    func submitAIChatSelectionContext(_ selection: AIChatSelectionContextData) {
        selectionContextSubject.send(selection)
    }

    /// Main-actor so the web view's window is read without suspending: a mid-body hop can stall the
    /// reply to the page on older toolchains.
    @MainActor
    func reportMetric(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard let paramsDict = params as? [String: Any] else {
            aiChatUserScriptErrorEventMapper.fire(.reportMetricDecodingFailed(
                error: nil,
                failureReason: .typeMismatch
            ))
            return nil
        }

        do {
            let jsonData = try JSONSerialization.data(withJSONObject: paramsDict, options: [])
            let metric = try JSONDecoder().decode(AIChatMetric.self, from: jsonData)
            didReportMetric(metric, windowSurface: promptWindowSurface(for: message), completion: nil)
        } catch {
            Logger.aiChat.debug("Failed to decode metric JSON in AIChatUserScript: \(error)")
            aiChatUserScriptErrorEventMapper.fire(.reportMetricDecodingFailed(
                error: error,
                failureReason: AIChatUserScriptErrorFailureReason(error: error)
            ))
        }
        return nil
    }

    // MARK: - Tab Picker

    @MainActor
    func getAIChatOpenTabs(params: Any, message: UserScriptMessage) async -> Encodable? {
        // Every regular window's tabs relative to the one the picker was opened in; a Fire Window
        // sees only its own — see `AIChatTabPickerSource`.
        guard let origin = AIChatTabPickerSource.originTabCollectionViewModel(for: message.messageWebView, in: windowControllersManager) else {
            return AIChatOpenTabsResponse(tabs: [])
        }
        let currentTabId = origin.selectedTabViewModel?.tab.uuid

        let faviconManager = NSApp.delegateTyped.faviconManager
        let tabMetadata: [AIChatTabMetadata] = AIChatTabPickerSource.attachableTabs(forOrigin: origin, in: windowControllersManager).compactMap { tab in
            guard case .url(let url, _, _) = tab.content else { return nil }
            let favicon: [AIChatPageContextData.PageContextFavicon]
            if let image = faviconManager.getCachedFavicon(for: url, sizeCategory: .small)?.image,
               let base64 = image.base64PNGDataURL {
                favicon = [AIChatPageContextData.PageContextFavicon(href: base64, rel: "icon")]
            } else {
                favicon = []
            }
            return AIChatTabMetadata(
                tabId: tab.uuid,
                title: tab.title ?? url.host ?? "",
                url: url.absoluteString,
                favicon: favicon,
                isCurrentTab: tab.uuid == currentTabId
            )
        }

        return AIChatOpenTabsResponse(tabs: tabMetadata)
    }

    @MainActor
    func getAIChatTabContent(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard let params: AIChatTabContentParams = DecodableHelper.decode(from: params) else {
            return AIChatTabContentResponse(pageContext: nil)
        }

        guard let origin = AIChatTabPickerSource.originTabCollectionViewModel(for: message.messageWebView, in: windowControllersManager) else {
            return AIChatTabContentResponse(pageContext: nil, pageContextError: .unavailable)
        }

        // Wakes the tab if it's suspended so its content can be extracted instead of being dropped.
        // The JS-bridge consumer is always a tab-picker flow (sidebar's `@` picker), so the result
        // is always a tab-picker context — stamp `tabId` so the duck.ai web app sees the
        // discriminator and treats it as "additional context", not "current page".
        switch await Self.readPageContext(forTabId: params.tabId, origin: origin, in: windowControllersManager) {
        case .read(let context):
            guard !PageContextTabExtension.isFailedCollection(context, wasForced: true) else {
                return AIChatTabContentResponse(pageContext: nil, pageContextError: .unavailable)
            }
            return AIChatTabContentResponse(pageContext: context.withTabId(params.tabId))
        case .tooLarge:
            return AIChatTabContentResponse(pageContext: nil, pageContextError: .tooLarge)
        case .failed:
            return AIChatTabContentResponse(pageContext: nil, pageContextError: .unavailable)
        }
    }

    /// Extracts a fresh `AIChatPageContextData` from the given `Tab` by invoking its
    /// `PageContextUserScript`. Returns `nil` if the user script isn't attached or the
    /// page-context script's webView has been released (e.g. suspended tab).
    ///
    /// The returned page context carries **no `tabId`** — callers stamp it themselves
    /// (`getAIChatTabContent` always stamps; the omnibar submit path strips for the active
    /// tab and stamps for the rest).
    ///
    /// Shared by the JS-bridge consumer (`getAIChatTabContent`) and the omnibar's submit
    /// path so both go through the exact same extraction + favicon-enrichment logic.
    @MainActor
    static func extractPageContext(from tab: Tab,
                                   timeout: TimeInterval = 5,
                                   featureFlagger: FeatureFlagger = NSApp.delegateTyped.featureFlagger) async -> AIChatPageContextData? {
        await readPageContext(from: tab, timeout: timeout, featureFlagger: featureFlagger).pageContext
    }

    /// `extractPageContext(from:)` that says why a read failed.
    @MainActor
    static func readPageContext(from tab: Tab,
                                timeout: TimeInterval = 5,
                                featureFlagger: FeatureFlagger = NSApp.delegateTyped.featureFlagger) async -> AIChatPageContextRead {
        // A local (file://) page is never attachable: hand back a non-attachable context rather
        // than nil, which callers would treat as "nothing to attach" or fall through to a collect.
        if case .url(let url, _, _) = tab.content, url.isFileURL {
            return .read(AIChatPageContextData(
                title: tab.title ?? "",
                favicon: [],
                url: url.absoluteString,
                content: "",
                truncated: false,
                fullContentLength: 0,
                attachable: false,
                mimeType: await tab.webView.mimeType ?? AIChatPageContextData.htmlMIMEType
            ))
        }

        // A document tab (PDF) is handed over as bytes — the user script can't read it, so this
        // bypasses collection entirely. Covers both consumers: the sidebar's `@` picker
        // (`getAIChatTabContent`) and the omnibar's submit path.
        if let documentRead = await documentRead(for: tab, timeout: timeout, featureFlagger: featureFlagger) {
            return documentRead
        }

        // Access the tab's PageContextUserScript via its content blocking assets
        guard let userScripts = tab.userContentController?.contentBlockingAssets?.userScripts as? UserScripts,
              let pageContextScript = userScripts.pageContextUserScript else {
            return .failed(.noWebView)
        }

        // Ensure the webView is set — it may have been released for background tabs
        if pageContextScript.webView == nil {
            pageContextScript.webView = tab.webView
        }

        // If webView is still nil (e.g. suspended tab), return immediately instead of waiting for timeout
        guard pageContextScript.webView != nil else {
            return .failed(.noWebView)
        }

        switch await pageContextScript.collectResultAndWait(timeout: timeout) {
        case .collected(let pageContext):
            // Replace favicon URLs with base64-encoded data to avoid CSP blocking in the sidebar
            return .read(withEncodedFavicon(pageContext))
        case .scriptError:
            return .failed(.scriptError)
        case .decodeFailed:
            return .failed(.deserializeFailed)
        case nil:
            return .failed(.timeout)
        }
    }

    /// Reads a document (PDF) context for the tab, or nil when the tab isn't a document — in which
    /// case the caller falls back to collecting page markdown as usual.
    @MainActor
    private static func documentRead(for tab: Tab,
                                     timeout: TimeInterval,
                                     featureFlagger: FeatureFlagger) async -> AIChatPageContextRead? {
        guard featureFlagger.isFeatureOn(.aiChatPdfPageContext),
              case .url(let url, _, _) = tab.content,
              DocumentPageContextProvider.isSupportedDocument(mimeType: await tab.webView.mimeType, url: url) else {
            return nil
        }

        switch await DocumentPageContextProvider.makeDocumentContext(webView: tab.webView,
                                                                     url: url,
                                                                     title: tab.title ?? "",
                                                                     timeout: timeout) {
        case .document(let context):
            return .read(withEncodedFavicon(context))
        case .tooLarge(let context):
            return .tooLarge(withEncodedFavicon(context))
        case .unavailable:
            // Flag off, an unreadable document falls through to page collection as it always did.
            return featureFlagger.isFeatureOn(.aiChatPageContextErrors) ? .failed(.documentUnavailable) : nil
        }
    }

    /// Swaps a context's favicon for base64 data — raw favicon URLs get CSP-blocked in the sidebar.
    @MainActor
    private static func withEncodedFavicon(_ context: AIChatPageContextData) -> AIChatPageContextData {
        guard let pageURL = URL(string: context.url),
              let favicon = NSApp.delegateTyped.faviconManager.getCachedFavicon(for: pageURL, sizeCategory: .small)?.image,
              let base64 = favicon.base64PNGDataURL else {
            return context
        }
        return context.withFavicon([AIChatPageContextData.PageContextFavicon(href: base64, rel: "icon")])
    }

    /// Resolves `tabId` to a live `Tab` in the origin scope and extracts its page context, loading the
    /// tab first (or waiting out a load in flight) so content isn't collected from a blank page.
    @MainActor
    static func extractPageContext(forTabId tabId: String,
                                   origin: TabCollectionViewModel,
                                   in windowControllersManager: WindowControllersManagerProtocol,
                                   navigationTimeout: TimeInterval = 5,
                                   collectTimeout: TimeInterval = 5) async -> AIChatPageContextData? {
        await readPageContext(forTabId: tabId,
                              origin: origin,
                              in: windowControllersManager,
                              navigationTimeout: navigationTimeout,
                              collectTimeout: collectTimeout).pageContext
    }

    /// `extractPageContext(forTabId:)` that says why a read failed.
    @MainActor
    static func readPageContext(forTabId tabId: String,
                                origin: TabCollectionViewModel,
                                in windowControllersManager: WindowControllersManagerProtocol,
                                navigationTimeout: TimeInterval = 5,
                                collectTimeout: TimeInterval = 5,
                                failsOnNavigationError: Bool = false) async -> AIChatPageContextRead {
        guard let resolved = AIChatTabPickerSource.materializeAttachableTab(withId: tabId, forOrigin: origin, in: windowControllersManager) else {
            return .failed(.tabEvicted)
        }

        // The tab shows a navigation error page: there is nothing to read, so don't wait out the timeout.
        if failsOnNavigationError, resolved.tab.error != nil { return .failed(.navigationFailed) }

        // `needsLoad` goes false as soon as a navigation starts, so check for a load in flight first —
        // otherwise the load started at attach time gets restarted here.
        if resolved.tab.isLoading {
            let didLoad = await waitForLoadingFinish(tab: resolved.tab, timeout: navigationTimeout) {}
            guard didLoad else { return .failed(.timeout) }
        } else if resolved.needsLoad {
            let didLoad = await waitForLoadingFinish(tab: resolved.tab, timeout: navigationTimeout) {
                resolved.tab.reload()
            }
            guard didLoad else { return .failed(.timeout) }
        }

        // A load that finished by failing ends here too.
        if failsOnNavigationError, resolved.tab.error != nil { return .failed(.navigationFailed) }

        return await readPageContext(from: resolved.tab, timeout: collectTimeout)
    }

    /// Runs `start()` and waits (bounded) for the tab's first completed load; pass an empty `start` to
    /// wait on a load already in flight. Same signal `TabLazyLoader` uses for restored pinned tabs.
    @MainActor
    private static func waitForLoadingFinish(tab: Tab,
                                             timeout: TimeInterval,
                                             start: @escaping @MainActor () -> Void) async -> Bool {
        // `AsyncStream` rather than a continuation so cancelling on timeout tears the waiter down.
        let loadingFinished = AsyncStream<Void> { continuation in
            var cancellable: AnyCancellable?
            cancellable = tab.loadingFinishedPublisher
                .first()
                .sink { _ in
                    continuation.yield(())
                    continuation.finish()
                }
            continuation.onTermination = { _ in cancellable?.cancel() }
            start()
        }

        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in loadingFinished { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(interval: timeout)
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
    }

    func responseReceived(params: Any, message: UserScriptMessage) -> Encodable? {
        responseReceivedSubject.send()
        return nil
    }

    func togglePageContextTelemetry(params: Any, message: UserScriptMessage) -> Encodable? {
        guard let payload: TogglePageContextTelemetry = DecodableHelper.decode(from: params) else {
            return nil
        }
        hasAttachedPageContext = payload.enabled
        let automaticEnabled = featureFlagger.isFeatureOn(.aiChatPageContextAutoAttach) || storage.shouldAutomaticallySendPageContext
        let pixel: PixelKit.Event = {
            if payload.enabled {
                return AIChatPixel.aiChatPageContextAdded(automaticEnabled: automaticEnabled)
            }
            return AIChatPixel.aiChatPageContextRemoved(automaticEnabled: automaticEnabled)
        }()
        pixelFiring?.fire(pixel, frequency: .dailyAndStandard)

        if payload.enabled {
            pageContextAddedSubject.send()
        } else {
            pageContextRemovedSubject.send()
        }

        return nil
    }

    func storeMigrationData(params: Any, message: UserScriptMessage) -> Encodable? {
        guard let dict = params as? [String: Any] else {
            return AIChatErrorResponse(reason: "invalid_params")
        }
        guard dict.keys.contains(AIChatMigrationParamKeys.serializedMigrationFile) else {
            return AIChatErrorResponse(reason: "invalid_params")
        }
        let serialized = dict[AIChatMigrationParamKeys.serializedMigrationFile] as? String
        return migrationStore.store(serialized)
    }

    func getMigrationDataByIndex(params: Any, message: UserScriptMessage) -> Encodable? {
        guard let dict = params as? [String: Any] else {
            return migrationStore.item(at: nil)
        }
        let index = dict[AIChatMigrationParamKeys.index] as? Int
        return migrationStore.item(at: index)
    }

    func getMigrationInfo(params: Any, message: UserScriptMessage) -> Encodable? {
        return migrationStore.info()
    }

    func clearMigrationData(params: Any, message: UserScriptMessage) -> Encodable? {
        return migrationStore.clear()
    }

    // MARK: - Bonus offer

    /// Only Sparkle builds can tell a new install from a reinstall, which the offer's eligibility needs.
    private var isBonusOfferEnabled: Bool {
        isSparkleBuild && featureFlagger.isFeatureOn(.aiChatLimitExtensionPromo)
    }

    var bonusRecordPayloadPublisher: AnyPublisher<AIChatBonusRecordPayload, Never> {
        bonusHandler.recordPayloadPublisher
            .filter { [weak self] _ in self?.isBonusOfferEnabled == true }
            .eraseToAnyPublisher()
    }

    func getAIChatBonusRecord(params: Any, message: UserScriptMessage) -> Encodable? {
        let method = AIChatUserScriptMessages.getAIChatBonusRecord.rawValue
        guard isBonusOfferEnabled else {
            logIgnoredBonusMessage(.request, method: method, params: params)
            return nil
        }
        // The bonus requests reply `nil` on failure, so the bridge sends an error and Duck.ai treats it like a timeout.
        let reply = bonusHandler.getAIChatBonusRecord()
        logBonusRequest(method, params: params, reply: reply)
        return reply
    }

    func getAIChatNewBonusRecord(params: Any, message: UserScriptMessage) -> Encodable? {
        let method = AIChatUserScriptMessages.getAIChatNewBonusRecord.rawValue
        guard isBonusOfferEnabled else {
            logIgnoredBonusMessage(.request, method: method, params: params)
            return nil
        }
        // The bonus requests reply `nil` on failure, so the bridge sends an error and Duck.ai treats it like a timeout.
        let reply = bonusHandler.getAIChatNewBonusRecord(params: params)
        logBonusRequest(method, params: params, reply: reply)
        return reply
    }

    func aiChatBonusRedeemOutcome(params: Any, message: UserScriptMessage) -> Encodable? {
        bonusMessageLog?.record(.notification, method: AIChatUserScriptMessages.aiChatBonusRedeemOutcome.rawValue, params: params)
        bonusHandler.aiChatBonusRedeemOutcome(params: params)
        return nil
    }

    func aiChatBonusDismiss(params: Any, message: UserScriptMessage) -> Encodable? {
        bonusMessageLog?.record(.notification, method: AIChatUserScriptMessages.aiChatBonusDismiss.rawValue, params: params)
        bonusHandler.aiChatBonusDismiss(params: params)
        return nil
    }

    func aiChatBonusEnd(params: Any, message: UserScriptMessage) -> Encodable? {
        bonusMessageLog?.record(.notification, method: AIChatUserScriptMessages.aiChatBonusEnd.rawValue, params: params)
        bonusHandler.aiChatBonusEnd()
        return nil
    }

    private func logBonusRequest(_ method: String, params: Any, reply: Encodable?) {
        bonusMessageLog?.record(
            .request,
            method: method,
            params: params,
            body: reply,
            note: reply == nil ? "No reply: invalid params, or the record couldn't be read or written" : nil
        )
    }

    private func logIgnoredBonusMessage(_ kind: AIChatBonusMessageLog.Kind, method: String, params: Any) {
        bonusMessageLog?.record(
            kind,
            method: method,
            params: params,
            note: "Dropped: aiChatLimitExtensionPromo is off, or not a Sparkle build"
        )
    }

    // MARK: - Sync

    private func setUpSyncStatusObserverIfNeeded(syncService: DDGSyncing? = nil) {
        guard syncObserverCancellable == nil else { return }
        guard let syncService = syncService ?? syncServiceProvider() else { return }

        syncObserverCancellable = syncService.authStatePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleSyncStatusChanged()
            }
    }

    private func handleSyncStatusChanged() {
        guard let syncHandler = makeSyncHandler() else { return }
        do {
            let status = try syncHandler.getSyncStatus(featureAvailable: featureFlagger.isFeatureOn(.aiChatSync))
            syncStatusSubject.send(status)
        } catch {
            return
        }
    }

    func getSyncStatus(params: Any, message: UserScriptMessage) -> Encodable? {
        do {
            guard let syncHandler = makeSyncHandler() else {
                return AIChatErrorResponse(reason: "internal error")
            }
            return AIChatPayloadResponse(payload: try syncHandler.getSyncStatus(featureAvailable: featureFlagger.isFeatureOn(.aiChatSync)))
        } catch {
            return AIChatErrorResponse(reason: "internal error")
        }
    }

    @MainActor func getScopedSyncAuthToken(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard featureFlagger.isFeatureOn(.aiChatSync) else {
            return AIChatErrorResponse(reason: "sync unavailable")
        }

        func makeErrorResponse(_ reason: String) -> AIChatErrorResponse {
            fireSyncDailyAndStandardPixel(AIChatPixel.aiChatSyncScopedSyncTokenError(reason: reason))
            return AIChatErrorResponse(reason: reason)
        }

        do {
            guard let syncHandler = makeSyncHandler() else {
                return makeErrorResponse("internal error")
            }
            let payload = try await syncHandler.getScopedToken()
            fireSyncAiChatActiveDailyIfNeeded()
            return AIChatPayloadResponse(payload: payload)
        } catch {
            let reason: String
            switch error {
            case SyncError.accountNotFound:
                reason = "sync off"
            case SyncError.unauthenticatedWhileLoggedIn:
                reason = "sync off"
            case SyncError.noToken:
                reason = "token unavailable"
            case SyncError.invalidDataInResponse:
                reason = "invalid response"
            case SyncError.unexpectedStatusCode:
                reason = "unexpected status code"
            case AIChatSyncHandler.Errors.emptyResponse:
                reason = "empty response"
            default:
                reason = "internal error"
            }
            return makeErrorResponse(reason)
        }
    }

    func encryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable? {
        guard featureFlagger.isFeatureOn(.aiChatSync) else {
            return AIChatErrorResponse(reason: "sync unavailable")
        }

        guard let syncHandler = makeSyncHandler(), syncHandler.isSyncTurnedOn() else {
            return AIChatErrorResponse(reason: "sync off")
        }

        guard let dict = params as? [String: Any], let data = dict["data"] as? String else {
            Task { @MainActor [weak self] in
                self?.fireSyncDailyAndStandardPixel(AIChatPixel.aiChatSyncEncryptionError(reason: "invalid parameters"))
            }
            return AIChatErrorResponse(reason: "invalid parameters")
        }

        do {
            let payload = try syncHandler.encrypt(data)
            Task { @MainActor [weak self] in
                self?.fireSyncAiChatActiveDailyIfNeeded()
            }
            return AIChatPayloadResponse(payload: payload)
        } catch {
            let reason: String
            switch error {
            case SyncError.failedToEncryptValue:
                reason = "encryption failed"
            default:
                reason = "internal error"
            }
            Task { @MainActor [weak self] in
                self?.fireSyncDailyAndStandardPixel(AIChatPixel.aiChatSyncEncryptionError(reason: reason))
            }
            return AIChatErrorResponse(reason: reason)
        }
    }

    func decryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable? {
        guard featureFlagger.isFeatureOn(.aiChatSync) else {
            return AIChatErrorResponse(reason: "sync unavailable")
        }

        guard let syncHandler = makeSyncHandler(), syncHandler.isSyncTurnedOn() else {
            return AIChatErrorResponse(reason: "sync off")
        }

        guard let dict = params as? [String: Any], let data = dict["data"] as? String else {
            Task { @MainActor [weak self] in
                self?.fireSyncDailyAndStandardPixel(AIChatPixel.aiChatSyncDecryptionError(reason: "invalid parameters"))
            }
            return AIChatErrorResponse(reason: "invalid parameters")
        }

        do {
            let payload = try syncHandler.decrypt(data)
            Task { @MainActor [weak self] in
                self?.fireSyncAiChatActiveDailyIfNeeded()
            }
            return AIChatPayloadResponse(payload: payload)
        } catch {
            let reason = error.localizedDescription
            Task { @MainActor [weak self] in
                self?.fireSyncDailyAndStandardPixel(AIChatPixel.aiChatSyncDecryptionError(reason: reason))
            }
            return AIChatErrorResponse(reason: "internal error")
        }
    }

    public func sendToSyncSettings(params: Any, message: UserScriptMessage) -> Encodable? {
        Task { @MainActor [weak self] in
            self?.windowControllersManager.showTab(with: .settings(pane: .sync))
        }
        return AIChatOKResponse()
    }

    public func sendToSetupSync(params: Any, message: UserScriptMessage) -> Encodable? {
        guard featureFlagger.isFeatureOn(.aiChatSync), let syncHandler = makeSyncHandler() else {
            return AIChatErrorResponse(reason: "setup disabled")
        }

        guard syncHandler.isSyncTurnedOn() == false else {
            return AIChatErrorResponse(reason: "sync already on")
        }

        pixelFiring?.fire(SyncPromoPixelKitEvent.syncPromoConfirmed, options: .parameters(["source": SyncDeviceButtonTouchpoint.aiChat.rawValue]))
        Task { @MainActor in
            DeviceSyncCoordinator()?.startDeviceSyncFlow(source: .aiChat, completion: nil)
        }
        return AIChatOKResponse()
    }

    func setAIChatHistoryEnabled(params: Any, message: UserScriptMessage) -> Encodable? {
        guard let dict = params as? [String: Any],
              let enabled = dict["enabled"] as? Bool else {
            Task { @MainActor [weak self] in
                self?.fireSyncDailyAndStandardPixel(AIChatPixel.aiChatSyncHistoryEnabledError(reason: "invalid parameters"))
            }
            return AIChatErrorResponse(reason: "invalid parameters")
        }

        syncServiceProvider()?.setAIChatHistoryEnabled(enabled)
        return nil
    }

    // MARK: - Voice Session

    @MainActor
    func voiceSessionStarted(params: Any, message: UserScriptMessage) async -> Encodable? {
        notificationCenter.post(name: .aiChatVoiceSessionStarted, object: message.messageWebView)
        return nil
    }

    @MainActor
    func voiceSessionEnded(params: Any, message: UserScriptMessage) async -> Encodable? {
        notificationCenter.post(name: .aiChatVoiceSessionEnded, object: message.messageWebView)
        return nil
    }

    @MainActor
    func voiceChatStartFailed(params: Any, message: UserScriptMessage) async -> Encodable? {
        voiceChatFailureHandler.handleVoiceChatStartFailed(reason: Self.failureReason(from: params), sourceWebView: message.messageWebView)
        return nil
    }

    @MainActor
    func dictationStartFailed(params: Any, message: UserScriptMessage) async -> Encodable? {
        // The carried `reason` drives the same OS-mic-denied check as voice chat;
        // only the remediation copy differs.
        voiceChatFailureHandler.handleDictationStartFailed(reason: Self.failureReason(from: params), sourceWebView: message.messageWebView)
        return nil
    }

    @MainActor
    func customizeResponsesModalClosed(params: Any, message: UserScriptMessage) async -> Encodable? {
        notificationCenter.post(name: .aiChatCustomizeResponsesModalClosed, object: message.messageWebView)
        return nil
    }

    private static func failureReason(from params: Any) -> String {
        guard let dict = params as? [String: Any], let value = dict["reason"] as? String else {
            return ""
        }
        return value
    }

    private func makeSyncHandler() -> AIChatSyncHandler? {
        guard let sync = syncServiceProvider() else {
            return nil
        }
        setUpSyncStatusObserverIfNeeded(syncService: sync)
        guard sync.authState != .initializing else {
            return nil
        }
        return AIChatSyncHandler(sync: sync, httpRequestErrorHandler: syncErrorHandler.handleAiChatsError)
    }

    @MainActor
    private func fireSyncAiChatActiveDailyIfNeeded() {
        pixelFiring?.fire(GeneralPixel.syncAiChatActiveDaily, frequency: .legacyDailyNoSuffix)
    }

    @MainActor
    private func fireSyncDailyAndStandardPixel(_ pixel: PixelKit.Event) {
        pixelFiring?.fire(pixel, frequency: .dailyAndStandard)
    }

}
// swiftlint:enable inclusive_language

extension NSNotification.Name {
    static let aiChatNativeHandoffData: NSNotification.Name = Notification.Name(rawValue: "com.duckduckgo.notification.aiChatNativeHandoffData")
}

extension AIChatUserScriptHandler {

    struct OpenLink: Codable, Equatable {
        let url: String
        let target: OpenTarget
        let name: Name?

        enum OpenTarget: String, Codable, Equatable {
            case sameTab = "same-tab"
            case newTab = "new-tab"
            case newWindow = "new-window"
        }

        enum Name: String, Codable, Equatable {
            case summarization
            case translation
            case pageContext
        }
    }

    struct GetPageContext: Codable, Equatable {
        let reason: String
    }

    struct AskAboutPage: Codable, Equatable {
        let url: String
    }

    struct TogglePageContextTelemetry: Codable, Equatable {
        let enabled: Bool
    }
}

extension AIChatUserScriptHandler: AIChatMetricReportingHandling {

    /// Maps each frontend-reported funnel metric to its origin and click flag. Native-only
    /// surfaces (address bar / NTP / prompt bar picker impressions) are intentionally absent —
    /// instrumented natively elsewhere, not via `reportMetric`.
    private static let funnelMetrics: [AIChatMetricName: (origin: SubscriptionFunnelOrigin, isClick: Bool)] = [
        .userDidViewAiSidebarUpgradeButton: (.duckAIAiSidebar, false),
        .userDidClickAiSidebarUpgradeButton: (.duckAIAiSidebar, true),
        .userDidViewActivateSubscriptionBanner: (.duckAIActivateSubscription, false),
        .userDidClickActivateSubscriptionButton: (.duckAIActivateSubscription, true),
        .userDidViewFreePlanBadge: (.duckAIFreeLabel, false),
        .userDidClickFreePlanUpgradeButton: (.duckAIFreeLabel, true),
        .userDidViewFreeLimitMessage: (.duckAIFreeLimit, false),
        .userDidClickFreeLimitSubscribeLink: (.duckAIFreeLimit, true),
        .userDidViewImageGenerationLimitMessage: (.duckAIImageGenerationLimit, false),
        .userDidClickImageGenerationLimitSubscribeButton: (.duckAIImageGenerationLimit, true),
        .userDidViewPlusLimitMessage: (.duckAIPlusLimit, false),
        .userDidClickPlusLimitUpgradeLink: (.duckAIPlusLimit, true),
        .userDidViewPromotionCard: (.duckAIPromotionCard, false),
        .userDidClickPromotionCardButton: (.duckAIPromotionCard, true),
        .userDidViewSettingsSubscribeButton: (.duckAISettings, false),
        .userDidClickSettingsSubscribeButton: (.duckAISettings, true),
        .userDidViewProUpgradeDisclaimerBanner: (.duckAIDisclaimerBanner, false),
        .userDidClickProUpgradeDisclaimerBannerButton: (.duckAIDisclaimerBanner, true),
        .userDidViewVoiceChatLimitModal: (.duckAIVoiceChatLimit, false),
        .userDidClickVoiceChatLimitModalSubscribeButton: (.duckAIVoiceChatLimit, true),
        .userDidViewVoiceChatDurationLimitModal: (.duckAIVoiceChatDurationLimit, false),
        .userDidClickVoiceChatDurationLimitModalSubscribeButton: (.duckAIVoiceChatDurationLimit, true),
        .userDidViewModelPickerUpgrade: (.duckAIModelPicker, false),
        .userDidClickModelPickerUpgrade: (.duckAIModelPicker, true),
        .userDidViewReasoningDropdownUpgrade: (.duckAIReasoningDropdown, false),
        .userDidClickReasoningDropdownUpgrade: (.duckAIReasoningDropdown, true),
        .userDidViewSwitchModelUpgrade: (.duckAISwitchModel, false),
        .userDidClickSwitchModelUpgrade: (.duckAISwitchModel, true),
    ]

    /// The modal metrics, each building its pixel from the origin the modal was opened from.
    private static let modalFunnelPixels: [AIChatMetricName: (String) -> AIChatPixel] = [
        .userDidOpenSubscribeModal: AIChatPixel.aiChatSubscriptionFunnelSubscribeModalImpression,
        .userDidClickSubscribeOnSubscribeModal: AIChatPixel.aiChatSubscriptionFunnelSubscribeModalSubscribeClick,
        .userDidClickActivateOnSubscribeModal: AIChatPixel.aiChatSubscriptionFunnelSubscribeModalActivateClick,
        .userDidOpenUpgradeToProModal: AIChatPixel.aiChatSubscriptionFunnelUpgradeToProModalImpression,
        .userDidClickUpgradeOnUpgradeToProModal: AIChatPixel.aiChatSubscriptionFunnelUpgradeToProModalUpgradeClick,
    ]

    /// Entry points a modal can be opened from. Allow-listed rather than interpolated into an origin so
    /// an unrecognised frontend slug can't reach the pixel's origin parameter.
    private static let modalFunnelOrigins: [String: SubscriptionFunnelOrigin] = [
        "activatesubscription": .duckAIActivateSubscription,
        "aisidebar": .duckAIAiSidebar,
        "disclaimerbanner": .duckAIDisclaimerBanner,
        "freelabel": .duckAIFreeLabel,
        "freelimit": .duckAIFreeLimit,
        "imagegenerationlimit": .duckAIImageGenerationLimit,
        "modelpicker": .duckAIModelPicker,
        "pluslimit": .duckAIPlusLimit,
        "promotioncard": .duckAIPromotionCard,
        "reasoningdropdown": .duckAIReasoningDropdown,
        "switchmodel": .duckAISwitchModel,
        "voicechatdurationlimit": .duckAIVoiceChatDurationLimit,
        "voicechatlimit": .duckAIVoiceChatLimit,
        "unknown": .duckAIUnknown,
    ]

    /// Without a message there is no web view to place the chat, so prompts count as a Duck.ai tab.
    func didReportMetric(_ metric: AIChatMetric, completion: (() -> Void)? = nil) {
        didReportMetric(metric, windowSurface: .duckAI, completion: completion)
    }

    private func didReportMetric(_ metric: AIChatMetric, windowSurface: AIChatPromptSurface, completion: (() -> Void)?) {
        if let funnel = Self.funnelMetrics[metric.metricName] {
            let pixel: AIChatPixel = funnel.isClick
                ? .aiChatSubscriptionFunnelClick(origin: funnel.origin.rawValue)
                : .aiChatSubscriptionFunnelImpression(origin: funnel.origin.rawValue)
            pixelFiring?.fire(pixel, frequency: .dailyAndCount)
            completion?()
            return
        }

        if let makePixel = Self.modalFunnelPixels[metric.metricName] {
            // Without a recognised entry point the pixel would carry no usable attribution, so skip it.
            if let source = metric.source, let origin = Self.modalFunnelOrigins[source] {
                pixelFiring?.fire(makePixel(origin.rawValue), frequency: .dailyAndCount)
            }
            completion?()
            return
        }

        switch metric.metricName {
        case .browserToolsAnswerCompleted, .browserToolsAnswerRated:
            if isFireWindowProvider?() != true {
                BrowserToolsPixel.answerPixels(for: metric).forEach { pixelFiring?.fire($0) }
            }
            completion?()
        case .userDidSubmitFirstPrompt:
            notificationCenter.post(name: .aiChatUserDidSubmitPrompt, object: nil)
            markDuckAIActivatedIfNeeded(metric)
            pageContextConsumedSubject.send()
            // Selections were consumed by the prompt; clear the pull-store so a later init doesn't resurrect them.
            messageHandling.clearSelectionContexts()
            // PixelKit dedupes the daily copy on the name alone, so it reports the source of the day's
            // first new chat.
            firePromptPixel(windowSurface: windowSurface, frequency: .dailyAndStandard) { surface, isFirstPromptNewInstall in
                AIChatPixel.aiChatMetricStartNewConversation(source: pixelConversationSource,
                                                             hasPageContext: hasAttachedPageContext,
                                                             surface: surface,
                                                             firstPromptNewInstall: isFirstPromptNewInstall)
            }
            // The first prompt is what actually starts a chat, so `duck_ai_new_chat` hangs off it
            // rather than off the new-chat page being opened.
            fireNewAIChatExperimentPixels()
            DispatchQueue.main.async { [self] in
                refreshAtbs(completion: completion)
            }
        case .userDidSubmitPrompt:
            notificationCenter.post(name: .aiChatUserDidSubmitPrompt, object: nil)
            markDuckAIActivatedIfNeeded(metric)
            pageContextConsumedSubject.send()
            messageHandling.clearSelectionContexts()
            firePromptPixel(windowSurface: windowSurface, frequency: .standard) { surface, isFirstPromptNewInstall in
                AIChatPixel.aiChatMetricSentPromptOngoingChat(source: pixelConversationSource,
                                                              hasPageContext: hasAttachedPageContext,
                                                              surface: surface,
                                                              firstPromptNewInstall: isFirstPromptNewInstall)
            }
            DispatchQueue.main.async { [self] in
                refreshAtbs(completion: completion)
            }
        case .userDidAcceptTermsAndConditions:
            handleTermsAccepted()
            completion?()
        case .userDidSelectSuggestion:
            pixelFiring?.fire(
                AIChatPixel.aiChatSuggestionSelected(
                    suggestionId: AIChatPixel.suggestionPixelID(metric.suggestionId ?? ""),
                    pageType: metric.pageType ?? "none"
                ),
                frequency: .dailyAndStandard
            )
            completion?()
        case .userDidViewSuggestions:
            pixelFiring?.fire(
                AIChatPixel.aiChatSuggestionsViewed(
                    isSmart: metric.isSmart ?? false,
                    pageType: metric.pageType ?? "none"
                ),
                frequency: .dailyAndStandard
            )
            completion?()
        default:
            completion?()
            return
        }
    }

    /// A report owed for an acceptance made natively is the same acceptance, not a duplicate.
    private func handleTermsAccepted() {
        guard termsOfServiceStore.recordWebReport() == .alreadyAccepted else { return }

        let syncIsOn = makeSyncHandler()?.isSyncTurnedOn() ?? false
        let pixel: AIChatPixel = syncIsOn
            ? .aiChatTermsAcceptedDuplicateSyncOn
            : .aiChatTermsAcceptedDuplicateSyncOff
        Task { @MainActor [weak self] in
            self?.pixelFiring?.fire(pixel, frequency: .dailyAndStandard)
        }
    }

    private func refreshAtbs(completion: (() -> Void)? = nil) {
        statisticsLoader?.refreshRetentionAtbOnDuckAiPromptSubmition {
            completion?()
        }
    }

    /// Reads the install's first-prompt flag before marking it, so only the first prompt ever reports it.
    private func firePromptPixel(windowSurface: AIChatPromptSurface,
                                 frequency: PixelKit.Frequency,
                                 _ makePixel: (AIChatPromptSurface, Bool) -> AIChatPixel) {
        let surface = consumePendingNativePromptSurface() ?? windowSurface
        let isFirstPromptNewInstall = !featureDiscovery.wasUsedBefore(.duckAIPrompt)
        pixelFiring?.fire(makePixel(surface, isFirstPromptNewInstall), frequency: frequency)
        featureDiscovery.setWasUsedBefore(.duckAIPrompt)
    }

    /// The chat's source is read here rather than when the prompt arrives: by the time a prompt is
    /// sent, the chat has loaded and claimed its source.
    private func consumePendingNativePromptSurface() -> AIChatPromptSurface? {
        guard hasPendingNativePrompt else { return nil }
        hasPendingNativePrompt = false
        return conversationSource.flatMap(AIChatPromptSurface.init(nativeComposerSource:))
    }

    /// A detached sidebar keeps its sidebar placement, so the floating window is checked first.
    @MainActor
    private func promptWindowSurface(for message: UserScriptMessage) -> AIChatPromptSurface {
        if message.messageWebView?.window is AIChatFloatingWindow {
            return .floating
        }
        if isSidebarProvider?() == true {
            return .sidebar
        }
        return .duckAI
    }

    private func markDuckAIActivatedIfNeeded(_ metric: AIChatMetric) {
        guard let tier = metric.modelTier, case .plus = tier else { return }
        freeTrialConversionService.markDuckAIActivated()
    }

}

// MARK: - Browser tools

extension AIChatUserScriptHandler {

    /// Always replies with the request's `callId`, including for an invalid payload.
    /// - Parameter permissionPrompter: asks for the chat that made the call. `nil` means the page may not
    ///   use client tools, so the call is `unavailable`.
    @MainActor
    func executeClientTool(params: Any, message: UserScriptMessage, permissionPrompter: (any ClientToolPermissionPrompting)?) async -> Encodable? {
        let reportsProtocolErrors = isFireWindowProvider?() != true
        guard let request = ExecuteClientToolRequest.parse(rawParams: params) else {
            if reportsProtocolErrors {
                let name = ((params as? [String: Any])?["capability"] as? [String: Any])?["name"] as? String
                pixelFiring?.fire(BrowserToolsPixel.protocolError(.invalidRequest, tool: name))
            }
            return ExecuteClientToolResponse.invalidRequest(rawParams: params)
        }
        // A name or version this app has never shipped; a known tool turned off remotely is not one.
        guard (ClientToolCapability.browserTools + [.requestAccess, .loadUserSkill]).contains(request.capability) else {
            if reportsProtocolErrors {
                pixelFiring?.fire(BrowserToolsPixel.protocolError(.unknownCapability, tool: request.capability.name))
            }
            return ExecuteClientToolResponse.failure(callId: request.callId, error: .unavailable)
        }

        // Scoped by the owner tab, never the key window, so a backgrounded chat cannot act on another window.
        guard let permissionPrompter,
              let ownerTabID = ownerTabID(for: message),
              let ownerCollection = AIChatTabPickerSource.ownerCollection(for: message.messageWebView,
                                                                          ownerTabID: ownerTabID,
                                                                          in: windowControllersManager) else {
            return ExecuteClientToolResponse.failure(callId: request.callId, error: .unavailable)
        }
        let context = BrowserToolCallContext(
            ownerTabID: ownerTabID,
            ownerWindowToken: AIChatTabPickerSource.windowToken(forCollection: ownerCollection),
            isBurner: ownerCollection.isBurner,
            isDetached: message.messageWebView?.window is AIChatFloatingWindow
        )
        let (response, trace) = await browserTools.invoker.invokeClientToolWithTrace(request, context: context, permissionPrompter: permissionPrompter)
        // Reported after the size limit, so an oversized success counts as the `execution_failed` Duck.ai receives.
        let limitedResponse = response.limitedToResultBytes()
        if let trace {
            BrowserToolsPixelInstrumentation(pixelFiring: pixelFiring)
                .toolCallDidFinish(tool: request.capability.name, response: limitedResponse, trace: trace)
        }
        return limitedResponse
    }

    /// The Duck.ai owner tab this message belongs to — the host tab for a sidebar or detached
    /// window, the chat's own tab otherwise. Tool access is scoped to it.
    @MainActor
    private func ownerTabID(for message: UserScriptMessage) -> TabIdentifier? {
        AIChatTabPickerSource.ownerTabID(for: message.messageWebView, in: windowControllersManager)
    }
}

private extension AIChatPromptSurface {

    /// Native composers stamp the chat they hand a prompt to, so the stamp names the composer.
    init?(nativeComposerSource source: AIChatConversationSource) {
        switch source {
        case .omnibar, .addressBar, .addressBarSuggestion, .addressBarContextMenu:
            self = .addressBar
        case .newTabPage:
            self = .newTabPage
        case .promptBar:
            self = .promptBar
        default:
            return nil
        }
    }
}
