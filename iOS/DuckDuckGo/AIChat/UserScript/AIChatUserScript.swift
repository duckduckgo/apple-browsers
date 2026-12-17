//
//  AIChatUserScript.swift
//  DuckDuckGo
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

import Common
import FoundationExtensions
import UserScript
import Foundation
import AIChat
import WebKit
import Combine

@MainActor
enum DuckAIChatScrollInsetStyler {

    /// `keepsEndInView` scrolls a conversation at its end back there when the inset spacer changes height.
    static func apply(_ insets: UIEdgeInsets, keepsEndInView: Bool = false, to webView: WKWebView) {
        let top = max(0, insets.top)
        let bottom = max(0, insets.bottom)
        let script = """
        (() => {
            if (location.hostname !== 'duck.ai' && !location.hostname.endsWith('.duck.ai')) return;
            const key = '__ddgNativeScrollInsets';
            let state = window[key];
            if (!state) {
                state = { top: 0, bottom: 0, target: null, scheduled: false };
                state.find = () => \(DuckAIChatScroller.expression);
                state.apply = () => {
                    if (!state.target?.isConnected) {
                        state.target = state.find();
                        if (state.target) {
                            state.lastMessage = null;
                            const style = state.target.style;
                            state.original = {
                                scrollTop: style.scrollPaddingTop,
                                scrollBottom: style.scrollPaddingBottom,
                                overscroll: style.overscrollBehaviorY
                            };
                        }
                    }
                    if (!state.target) return;
                    const style = state.target.style;
                    const scrollTop = state.top ? `${state.top}px` : state.original.scrollTop;
                    const scrollBottom = state.bottom ? `${state.bottom}px` : state.original.scrollBottom;
                    if (state.bottom > 0) {
                        const wasAtBottom = state.target.scrollTop + state.target.clientHeight >= state.target.scrollHeight - 4;
                        if (state.spacer?.parentElement !== state.target) {
                            state.spacer = document.createElement('div');
                            state.spacer.setAttribute('aria-hidden', 'true');
                            state.spacer.style.cssText = 'flex: 0 0 auto; width: 100%; pointer-events: none;';
                            state.target.appendChild(state.spacer);
                        }
                        if (state.target.lastElementChild !== state.spacer) {
                            state.target.appendChild(state.spacer);
                        }
                        const lastMessage = state.spacer.previousElementSibling;
                        const content = lastMessage?.lastElementChild || lastMessage;
                        if (state.lastMessage !== lastMessage || state.content !== content) {
                            state.resizeObserver.disconnect();
                            state.resizeObserver.observe(state.target);
                            if (content) state.resizeObserver.observe(content);
                            state.lastMessage = lastMessage;
                            state.content = content;
                        }
                        state.spacer.style.marginTop = `${-(parseFloat(getComputedStyle(state.target).rowGap) || 0)}px`;
                        const targetRect = state.target.getBoundingClientRect();
                        const contentEnd = content
                            ? content.getBoundingClientRect().bottom - targetRect.top - state.target.clientTop + state.target.scrollTop
                            : 0;
                        const targetStyle = getComputedStyle(state.target);
                        const after = getComputedStyle(state.target, '::after');
                        const afterClearance = after.display !== 'none' && !['none', 'normal'].includes(after.content)
                            ? (parseFloat(after.height) || 0) + (parseFloat(after.marginTop) || 0)
                                + (parseFloat(after.marginBottom) || 0) + (parseFloat(targetStyle.rowGap) || 0)
                            : 0;
                        const spacerTop = state.spacer.getBoundingClientRect().top - targetRect.top
                            - state.target.clientTop + state.target.scrollTop;
                        const existingClearance = Math.max(0, spacerTop - contentEnd
                            + (parseFloat(targetStyle.paddingBottom) || 0) + afterClearance);
                        const overlap = Math.max(state.bottom, targetRect.bottom + scrollY - innerHeight);
                        const height = Math.max(0, overlap - existingClearance);
                        const previousHeight = state.spacer.getBoundingClientRect().height;
                        state.spacer.style.height = `${height}px`;
                        if (Math.abs(height - previousHeight) > 0.5) {
                            if (wasAtBottom && state.keepsEndInView) state.target.scrollTop = state.target.scrollHeight;
                            // Auto margins move without resizing content.
                            state.schedule();
                        }
                    } else if (state.spacer?.parentElement === state.target) {
                        state.spacer.remove();
                    }
                    if (style.scrollPaddingTop !== scrollTop) style.scrollPaddingTop = scrollTop;
                    if (style.scrollPaddingBottom !== scrollBottom) style.scrollPaddingBottom = scrollBottom;
                    style.overscrollBehaviorY = state.top || state.bottom ? 'contain' : state.original.overscroll;
                };
                state.schedule = () => {
                    if (state.scheduled) return;
                    state.scheduled = true;
                    requestAnimationFrame(() => {
                        state.scheduled = false;
                        state.apply();
                    });
                };
                state.resizeObserver = new ResizeObserver(state.schedule);
                window.addEventListener('resize', state.schedule);
                window.visualViewport?.addEventListener('resize', state.schedule);
                new MutationObserver(state.schedule).observe(document.documentElement, { childList: true, subtree: true });
                window[key] = state;
            }
            state.top = \(top);
            state.bottom = \(bottom);
            state.keepsEndInView = \(keepsEndInView);
            state.apply();
        })();
        """
        webView.evaluateJavaScript(script)
    }
}

// MARK: - Delegate Protocol

protocol AIChatUserScriptDelegate: AnyObject {

    /// Called when the user script receives a message from the web content
    /// - Parameters:
    ///   - userScript: The user script that received the message
    ///   - message: The type of message received
    func aiChatUserScript(_ userScript: AIChatUserScript, didReceiveMessage message: AIChatUserScriptMessages)

    /// Called when the user script receives a message related to metrics
    /// - Parameters:
    ///   - userScript: The user script that received the message
    ///   - metric: The metric received
    func aiChatUserScript(_ userScript: AIChatUserScript, didReceiveMetric metric: AIChatMetric)
}

// MARK: - AIChatUserScript Class

final class AIChatUserScript: NSObject, Subfeature {
    // MARK: - Push Message Enum

    enum AIChatPushMessage {
        case submitPrompt(AIChatNativePrompt)
        case fireButtonAction
        case newChatAction
        case promptInterruption
        case openSettingsAction(AIChatOpenSettingsParams?)
        case startUsingWeeklyLimitAction
        case toggleSidebarAction
        case syncStatusChanged(AIChatSyncHandler.SyncStatus)
        case customizeResponsesAction
        case changeModelAction(modelId: String)
        case openChatProtectionAction
        case nativeInputFocused(Bool)
        case bonusRecordChanged(AIChatBonusRecordPayload)
        case openChatAction(chatId: String)
        case startVoiceSessionInCurrentChat

        struct ChangeModelActionParams: Encodable {
            let modelId: String
        }

        struct NativeInputFocusedParams: Encodable {
            let focused: Bool
        }

        struct OpenChatActionParams: Encodable {
            let chatId: String
        }

        struct StartVoiceSessionParams: Encodable {
            let inCurrentChat: Bool
        }

        var methodName: String {
            switch self {
            case .submitPrompt:
                return "submitAIChatNativePrompt"
            case .fireButtonAction:
                return "submitFireButtonAction"
            case .newChatAction:
                return "submitNewChatAction"
            case .promptInterruption:
                return "submitPromptInterruption"
            case .openSettingsAction:
                return "submitOpenSettingsAction"
            case .startUsingWeeklyLimitAction:
                return "submitStartUsingWeeklyLimitAction"
            case .toggleSidebarAction:
                return "submitToggleSidebarAction"
            case .syncStatusChanged:
                return "submitSyncStatusChanged"
            case .customizeResponsesAction:
                return "submitCustomizeResponsesAction"
            case .changeModelAction:
                return "submitChangeModelAction"
            case .openChatProtectionAction:
                return "submitOpenChatProtectionAction"
            case .nativeInputFocused:
                return "submitNativeInputFocused"
            case .bonusRecordChanged:
                return AIChatUserScriptMessages.submitAIChatBonusRecord.rawValue
            case .openChatAction:
                return AIChatUserScriptMessages.submitOpenChatAction.rawValue
            case .startVoiceSessionInCurrentChat:
                return AIChatUserScriptMessages.startVoiceSession.rawValue
            }
        }

        var params: Encodable? {
            switch self {
            case .submitPrompt(let prompt):
                return prompt
            case .syncStatusChanged(let status):
                return status
            case .changeModelAction(let modelId):
                return ChangeModelActionParams(modelId: modelId)
            case .openSettingsAction(let params):
                return params
            case .nativeInputFocused(let focused):
                return NativeInputFocusedParams(focused: focused)
            case .bonusRecordChanged(let payload):
                return payload
            case .openChatAction(let chatId):
                return OpenChatActionParams(chatId: chatId)
            case .startVoiceSessionInCurrentChat:
                return StartVoiceSessionParams(inCurrentChat: true)
            default:
                return nil
            }
        }
    }

    // MARK: - Properties

    weak var delegate: AIChatUserScriptDelegate?
    weak var broker: UserScriptMessageBroker?
    weak var webView: WKWebView? {
        didSet {
            if let webView {
                localModelRunPageID = ObjectIdentifier(webView)
            }
        }
    }

    @MainActor weak var browserToolsService: AIChatBrowserToolsService?
    private let debugSettings: AIChatDebugSettingsHandling
    private let devicePlatform: DevicePlatformProviding.Type
    private let handler: AIChatUserScriptHandling
    private let bonusMessageLog: AIChatBonusMessageLogging?
    private let localModelService: AIChatLocalModelServing?
    /// The page whose local runs this script ends when it goes. `deinit` can't ask a web view
    /// that's already gone for its identity.
    private var localModelRunPageID: ObjectIdentifier?
    /// A replaced script leaves the page's runs to the script that replaced it.
    private var isReplacedOnItsPage = false
    private let localModelAccessPrompt: LocalModelAccessAsking?
    private var suggestionIdForSubmission: String?
    private(set) var messageOriginPolicy: MessageOriginPolicy
    private(set) var messageDestinationPolicy: MessageOriginPolicy
    let messageFramePolicy: MessageFramePolicy
    private let debugHostname: String?
    private var inputBoxCancellables = Set<AnyCancellable>()
    /// Returns the page context currently attached to the chat session, queried at submit time
    /// and inlined into the `submitPrompt` payload so the FE always sees it. Set by the host that
    /// owns the attachment state (e.g. `AIChatContextualUTIHost`).
    var attachedPageContextProvider: (() -> AIChatPageContextData?)?

    /// Captures attachment ownership synchronously before waiting for supplied contexts.
    var attachedTabContextsProvider: (() -> MultiTabAttachmentRequest?)?
    private var pendingTabContextSubmission: Task<Void, Never>?
    private var tabContextSubmissionGeneration = 0
    private var latestTabContextSubmissionID: UUID?
    private var pendingOpenChat: PendingOpenChat?
    /// How long `openChat(chatId:)` waits for the page's `openChatActionHandled`.
    var openChatReplyTimeout: TimeInterval = 1.5

    /// Text selections to send on the prompt's `selections` key, alongside `pageContext` rather than in place of it.
    var attachedSelectionsProvider: (() -> [AIChatSelectionContextData])?

    /// Fired with the IDs of selections that have been dispatched.
    var onAttachedSelectionsConsumed: (([String]) -> Void)?

    /// Fires after a prompt is submitted via the multi-modal `submitPrompt(...)` path (used by
    /// the native UTI). Set by the host so the chip can flip to its post-submit silent state.
    var onPromptSubmitted: (() -> Void)?

    @MainActor var inputBoxHandler: AIChatInputBoxHandling? {
        didSet { subscribeToInputBoxEvents() }
    }

    let featureName: String = "aiChat"

    // MARK: - Initialization

    init(handler: AIChatUserScriptHandling,
         debugSettings: AIChatDebugSettingsHandling,
         devicePlatform: DevicePlatformProviding.Type = DevicePlatform.self,
         bonusMessageLog: AIChatBonusMessageLogging? = nil,
         localModelService: AIChatLocalModelServing? = nil,
         localModelAccessPrompt: LocalModelAccessAsking? = nil) {
        self.debugSettings = debugSettings
        self.devicePlatform = devicePlatform
        self.handler = handler
        self.bonusMessageLog = bonusMessageLog
        self.localModelService = localModelService
        self.localModelAccessPrompt = localModelAccessPrompt
        self.messageOriginPolicy = .only(rules: Self.buildMessageOriginRules(debugSettings: debugSettings))
        self.messageDestinationPolicy = .only(rules: Self.buildMessageDestinationRules(debugSettings: debugSettings))
        // A debug hostname may be a local http server, so only the main-frame part applies then.
        self.messageFramePolicy = debugSettings.messagePolicyHostname == nil ? .secureMainFrame : .mainFrame
        self.debugHostname = debugSettings.messagePolicyHostname
        super.init()

        // Set self as the metric reporting handler
        handler.setMetricReportingHandler(self)
        handler.setSyncStatusChangedHandler { [weak self] status in
            Task { @MainActor [weak self] in
                self?.submitSyncStatusChanged(status)
            }
        }
        handler.setBonusRecordChangedHandler { [weak self] payload in
            self?.submitBonusRecord(payload)
        }
    }

    deinit {
        pendingTabContextSubmission?.cancel()
        pendingOpenChat?.continuation.resume(returning: nil)
        // Content-blocking updates replace the script while its page stays open. The page's runs
        // carry on and reach it through the new script, so only a page that's gone ends them.
        guard let localModelService, !isReplacedOnItsPage, let pageID = localModelRunPageID else { return }
        Task { @MainActor in
            localModelService.cancelRuns(ownerID: pageID)
        }
    }

    private static func buildMessageOriginRules(debugSettings: AIChatDebugSettingsHandling) -> [HostnameMatchingRule] {
        var rules: [HostnameMatchingRule] = []

        if let ddgDomain = URL.ddg.host {
            rules.append(.exact(hostname: ddgDomain))
        }

        if let duckAiDomain = URL.duckAi.host {
            rules.append(.exact(hostname: duckAiDomain))
        }

        if let debugHostname = debugSettings.messagePolicyHostname {
            rules.append(.exact(hostname: debugHostname))
        }
        
        return rules
    }

    private static func buildMessageDestinationRules(debugSettings: AIChatDebugSettingsHandling) -> [HostnameMatchingRule] {
        var rules: [HostnameMatchingRule] = []

        if let duckAiDomain = URL.duckAi.host {
            rules.append(.exact(hostname: duckAiDomain))
        }

        if let debugHostname = debugSettings.messagePolicyHostname {
            rules.append(.exact(hostname: debugHostname))
        }
        return rules
    }

    // MARK: - Subfeature

    func with(broker: UserScriptMessageBroker) {
        self.broker = broker
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.localModelService?.register(self)
        }
    }

    func handler(forMethodNamed methodName: String) -> Subfeature.Handler? {
        guard let message = AIChatUserScriptMessages(rawValue: methodName) else {
            Logger.aiChat.debug("AIChatUserScript: unhandled message: \(methodName)")
            return nil
        }
        Logger.aiChat.debug("AIChatUserScript: handled message: \(methodName)")

        switch message {
        case .openAIChatSettings:
            return { @MainActor [weak self] params, message in
                guard let self else { return nil }
                let section = (params as? [String: Any])?["section"] as? String
                guard section == "browserPermissions", self.isBrowserToolsMessage(message) else {
                    self.delegate?.aiChatUserScript(self, didReceiveMessage: .openAIChatSettings)
                    return nil
                }
                if self.browserToolsService?.requestBrowserAccessSettings(from: self) != true {
                    self.delegate?.aiChatUserScript(self, didReceiveMessage: .openAIChatSettings)
                }
                return nil
            }
        case .newChatStarted, .newImageGenerationChatStarted, .closeAIChat:
            Task { @MainActor [weak self] in
                self?.cancelPendingTabContextSubmission()
            }
        default:
            break
        }

        delegate?.aiChatUserScript(self, didReceiveMessage: message)

        switch message {
        case .executeClientTool:
            return { @MainActor [weak self, handler = self.handler] params, message in
                let source = self.flatMap { $0.isBrowserToolsMessage(message) ? $0 : nil }
                return await handler.executeClientTool(params: params, source: source)
            }
        case .responseState:
            return handler.getResponseState
        case .getAIChatNativeConfigValues:
            return { @MainActor [weak self, handler = self.handler] params, message in
                guard let self else { return handler.getAIChatNativeConfigValues(params: params, message: message) }
                return self.getAIChatNativeConfigValues(params: params, message: message)
            }
        case .getAIChats:
            return handler.getAIChats
        case .getAIChatNativePrompt:
            return { [weak self] params, message in
                await self?.handler.getAIChatNativePrompt(params: params, message: message)
            }
        case .getAIChatNativeHandoffData:
            return handler.getAIChatNativeHandoffData
        case .getAIChatPageContext:
            return handler.getAIChatPageContext
        case .openAIChat:
            return handler.openAIChat
        case .openSummarizationSourceLink:
            return handler.openSummarizationSourceLink
        case .openTranslationSourceLink:
            return handler.openTranslationSourceLink
        case .openAIChatLink:
            return handler.openAIChatLink
        case .hideChatInput:
            return handler.hideChatInput
        case .showChatInput:
            return handler.showChatInput
        case .reportMetric:
            return { @MainActor [handler = self.handler] params, message in
                await handler.reportMetric(params: params, message: message)
            }
        case .responseReceived:
            return handler.responseReceived
        case .togglePageContextTelemetry:
            return handler.togglePageContextTelemetry
        case .openKeyboard:
            return { [weak self] params, message in
                await self?.handler.openKeyboard(params: params, message: message, webView: self?.webView)
            }
        case .storeMigrationData:
            return handler.storeMigrationData
        case .getMigrationDataByIndex:
            return handler.getMigrationDataByIndex
        case .getMigrationInfo:
            return handler.getMigrationInfo
        case .clearMigrationData:
            return handler.clearMigrationData
        case .getSyncStatus:
            return duckAIMainFrameOnly(handler.getSyncStatus)
        case .getScopedSyncAuthToken:
            return duckAIMainFrameOnly(handler.getScopedSyncAuthToken)
        case .encryptWithSyncMasterKey:
            return duckAIMainFrameOnly(handler.encryptWithSyncMasterKey)
        case .decryptWithSyncMasterKey:
            return duckAIMainFrameOnly(handler.decryptWithSyncMasterKey)
        case .sendToSetupSync:
            return duckAIMainFrameOnly(handler.sendToSetupSync)
        case .sendToSyncSettings:
            return duckAIMainFrameOnly(handler.sendToSyncSettings)
        case .setAIChatHistoryEnabled:
            return duckAIMainFrameOnly(handler.setAIChatHistoryEnabled)
        case .voiceSessionStarted:
            return handler.voiceSessionStarted
        case .voiceSessionEnded:
            return handler.voiceSessionEnded
        case .voiceModeOpened:
            return handler.voiceModeOpened
        case .voiceModeClosed:
            return handler.voiceModeClosed
        case .voiceInChatAvailability:
            return handler.voiceInChatAvailability
        case .newImageGenerationChatStarted:
            return handler.newImageGenerationChatStarted
        case .showModelPicker:
            return handler.showModelPicker
        case .showReasoningPicker:
            return handler.showReasoningPicker
        case .openFilePicker:
            return handler.openFilePicker
        case .disableChatInput:
            return handler.disableChatInput
        case .enableChatInput:
            return handler.enableChatInput
        case .aiChatPromoVisibility:
            return handler.aiChatPromoVisibility
        case .focusChatInput:
            return handler.focusChatInput
        case .editPrompt:
            return { [weak self] params, message in
                guard let self else { return EditPromptReply.cancelled }
                return await self.handler.editPrompt(params: params, message: message)
            }
        case .cancelEdit:
            return handler.cancelEdit
        case .attachmentPrivacyShouldDisplay:
            guard !devicePlatform.isIphone else { return nil }
            return handler.attachmentPrivacyShouldDisplay
        case .getAIChatBonusRecord:
            return handler.getAIChatBonusRecord
        case .getAIChatNewBonusRecord:
            return handler.getAIChatNewBonusRecord
        case .aiChatBonusRedeemOutcome:
            return handler.aiChatBonusRedeemOutcome
        case .aiChatBonusDismiss:
            return handler.aiChatBonusDismiss
        case .aiChatBonusEnd:
            return handler.aiChatBonusEnd
        case .openChatActionHandled:
            return { @MainActor [weak self] params, _ in
                self?.openChatActionHandled(params: params)
                return nil
            }

        // Main-actor closures, so the reply isn't held up by a hop in the middle of the handler.
        case .startAIChatLocalRun:
            return { @MainActor [weak self] params, message in
                try self?.startAIChatLocalRun(params: params, message: message)
            }
        case .cancelAIChatLocalRun:
            return { @MainActor [weak self] params, _ in
                self?.cancelAIChatLocalRun(params: params)
            }
        case .requestAIChatLocalModelAccess:
            return { @MainActor [weak self] _, message in
                try await self?.requestAIChatLocalModelAccess(message: message)
            }

        default:
            return nil
        }
    }

    @MainActor
    func getAIChatNativeConfigValues(params: Any, message: UserScriptMessage) -> Encodable? {
        let response = handler.getAIChatNativeConfigValues(params: params, message: message)
        guard var configValues = response as? AIChatNativeConfigValues else { return response }
        // The local model's state and text reach the page only through `pushToDuckAI`, so a page that
        // can't receive pushes isn't offered it: it would wait for a summary that never arrives.
        if let localModelService, isDuckAIPushDestination(message.messageWebView?.url) {
            configValues.localModel = localModelService.config()
        }
        if browserToolsService?.isEnabled == true {
            configValues.clientTools = isBrowserToolsMessage(message) ? browserToolsService?.configuration(for: self) : nil
            configValues.supportsBrowserToolsAnswerMetrics = configValues.clientTools != nil
        }
        let dbgJSON = (try? JSONEncoder().encode(configValues)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
        DuckAIPlacesPrototype.logger.debug("[ConfigDbg] final: \(dbgJSON, privacy: .public)")
        return configValues
    }

    /// Sync handlers expose sync secrets, so only Duck.ai's own main frame may call them,
    /// not any page that passes the duckduckgo.com origin policy.
    private func duckAIMainFrameOnly(_ handler: @escaping Subfeature.Handler) -> Subfeature.Handler {
        return { [debugHostname] params, message in
            guard await message.isFromDuckAIMainFrame(customHostname: debugHostname) else {
                return AIChatErrorResponse(reason: "sync unavailable")
            }
            return try await handler(params, message)
        }
    }

    func setPayloadHandler(_ payloadHandler: any AIChatConsumableDataHandling) {
        handler.setPayloadHandler(payloadHandler)
    }

    @MainActor
    func willHandOff(_ payload: AIChatPayload) {
        handler.willHandOff(payload)
    }

    @MainActor
    var isTermsOfServiceShownOnPage: Bool {
        get { handler.isTermsOfServiceShownOnPage }
        set { handler.isTermsOfServiceShownOnPage = newValue }
    }

    @MainActor
    var isAIChatPromoVisible: Bool? {
        get { handler.isAIChatPromoVisible }
        set { handler.isAIChatPromoVisible = newValue }
    }

    @MainActor
    var aiChatStatusOnPage: AIChatStatusValue? {
        get { handler.aiChatStatusOnPage }
        set { handler.aiChatStatusOnPage = newValue }
    }

    func setOpenLinkHandler(_ openLinkHandler: ((URL) -> Void)?) {
        handler.setOpenLinkHandler(openLinkHandler)
    }

    func setDisplayMode(_ displayMode: AIChatDisplayMode) {
        handler.displayMode = displayMode
    }

    func setPageContextProvider(_ provider: PageContextAsyncProvider?) {
        self.handler.setPageContextProvider(provider)
    }

    func setAttachedSelectionsProvider(_ provider: (() -> [AIChatSelectionContextData])?) {
        attachedSelectionsProvider = provider
    }

    func setAttachedSelectionsConsumedHandler(_ handler: (([String]) -> Void)?) {
        onAttachedSelectionsConsumed = handler
    }

    func setChatStatusHandler(_ handler: (@MainActor (AIChatStatusValue) -> Void)?) {
        self.handler.setChatStatusHandler(handler)
    }

    func setContextualModePixelHandler(_ pixelHandler: AIChatContextualModePixelFiring) {
        self.handler.setContextualModePixelHandler(pixelHandler)
    }

    func setFireModeProvider(_ provider: (() -> Bool)?) {
        handler.isFireModeProvider = provider
    }

    func setFocusChatInputHandler(_ handler: (@MainActor () -> Void)?) {
        self.handler.focusChatInputHandler = handler
    }

    // MARK: - Input Box Event Subscription

    @MainActor
    private func subscribeToInputBoxEvents() {
        inputBoxCancellables.removeAll()

        inputBoxHandler?.didPressNewChatButton
            .sink(receiveValue: { [weak self] _ in self?.push(.newChatAction) })
            .store(in: &inputBoxCancellables)

        inputBoxHandler?.didPressFireButton
            .sink(receiveValue: { [weak self] _ in self?.push(.fireButtonAction) })
            .store(in: &inputBoxCancellables)

        inputBoxHandler?.didPressStopGeneratingButton
            .sink(receiveValue: { [weak self] _ in self?.push(.promptInterruption) })
            .store(in: &inputBoxCancellables)

        inputBoxHandler?.didPressCustomizeResponsesButton
            .sink(receiveValue: { [weak self] _ in self?.push(.customizeResponsesAction) })
            .store(in: &inputBoxCancellables)

        // Lets the FE close its own sheets (settings, subscriptions) so nobody prompts behind them.
        inputBoxHandler?.didChangeInputFocus
            .sink(receiveValue: { [weak self] focused in self?.push(.nativeInputFocused(focused)) })
            .store(in: &inputBoxCancellables)

        handler.setAIChatInputBoxHandler(inputBoxHandler)
    }

    // MARK: - AI Chat Actions

    var canDispatchBridgeMessages: Bool {
        webView != nil && broker != nil
    }

    @MainActor
    func setTabSwitcherAttachmentChatProvider(_ provider: @escaping () -> Bool) {
        handler.isTabSwitcherAttachmentChat = provider
    }

    @MainActor
    func connectInitialPromptSession(_ session: AIChatInitialPromptSession) {
        handler.connectInitialPromptSession(session)
    }

    @MainActor
    func cleanUpForReplacement() {
        detachBrowserTools()
        handler.disconnectInitialPromptSession()
        cancelQueuedTabContextSubmissions()
        inputBoxHandler = nil
        delegate = nil
        isReplacedOnItsPage = true
        webView = nil
    }

    @MainActor
    func submitPrompt(_ prompt: String, pageContext: AIChatPageContextData?, termsAccepted: Bool) {
        submitPrompt(prompt, pageContext: pageContext, modelId: nil, termsAccepted: termsAccepted)
    }

    @MainActor
    func submitPrompt(_ prompt: String,
                      pageContext: AIChatPageContextData? = nil,
                      modelId: String?,
                      reasoningEffort: AIChatReasoningEffort? = nil,
                      termsAccepted: Bool = false) {
        let selections = attachedSelectionsPayload
        let suggestionId = suggestionIdForSubmission
        submitWithTabContexts(currentPageContext: pageContext, request: attachedTabContextsProvider?()) { context in
            AIChatNativePrompt.queryPrompt(prompt, autoSubmit: true, modelId: modelId,
                                           pageContext: context, selections: selections, reasoningEffort: reasoningEffort,
                                           suggestionId: suggestionId)
                .withTermsAccepted(termsAccepted)
        }
    }

    /// Tags a prompt submitted inside `submit` with the suggestion chip it came from.
    /// It's set only for the duration of the call: a prompt that goes out later is sent without it.
    @MainActor
    func submitting(suggestionId: String, _ submit: () -> Void) {
        suggestionIdForSubmission = suggestionId
        defer { suggestionIdForSubmission = nil }
        submit()
    }

    @MainActor
    func submitPrompt(_ prompt: String, attachments: AIChatPromptAttachments, modelId: String?, reasoningEffort: AIChatReasoningEffort? = nil) {
        submitPrompt(prompt, attachments: attachments, modelId: modelId, tools: nil, reasoningEffort: reasoningEffort)
    }

    @MainActor
    func submitPrompt(_ prompt: String,
                      attachments: AIChatPromptAttachments,
                      modelId: String?,
                      tools: [AIChatRAGTool]?,
                      pageContext: AIChatPageContextData? = nil,
                      reasoningEffort: AIChatReasoningEffort? = nil) {
        submitPrompt(prompt, attachments: attachments, modelId: modelId, tools: tools,
                     pageContext: pageContext, reasoningEffort: reasoningEffort,
                     tabAttachmentRequest: attachedTabContextsProvider?())
    }

    @MainActor
    func submitPrompt(_ prompt: String,
                      attachments: AIChatPromptAttachments,
                      modelId: String?,
                      tools: [AIChatRAGTool]?,
                      pageContext: AIChatPageContextData? = nil,
                      reasoningEffort: AIChatReasoningEffort? = nil,
                      tabAttachmentRequest: MultiTabAttachmentRequest?,
                      termsAccepted: Bool = false,
                      onPromptDispatched: (() -> Void)? = nil) {
        let currentPageContext = pageContext ?? attachedPageContextProvider?()
        let selections = attachedSelectionsPayload
        let suggestionId = suggestionIdForSubmission
        let onPromptSubmitted = onPromptSubmitted
        submitWithTabContexts(currentPageContext: currentPageContext, request: tabAttachmentRequest, didSubmit: {
            onPromptSubmitted?()
            onPromptDispatched?()
        }, makePayload: { context in
            AIChatNativePrompt.queryPrompt(
                prompt,
                autoSubmit: true,
                toolChoice: tools?.map(\.rawValue),
                attachments: attachments,
                modelId: modelId,
                pageContext: context,
                selections: selections,
                reasoningEffort: reasoningEffort,
                suggestionId: suggestionId
            ).withTermsAccepted(termsAccepted)
        })
    }

    @MainActor
    private func submitWithTabContexts(currentPageContext: AIChatPageContextData?,
                                       request: MultiTabAttachmentRequest?,
                                       didSubmit: (() -> Void)? = nil,
                                       makePayload: @escaping (AIChatPageContextPayload?) -> AIChatNativePrompt) {
        let waitForInitialPrompt = handler.captureInitialPromptWait()
        guard request != nil || pendingTabContextSubmission != nil || waitForInitialPrompt != nil else {
            guard pushPrompt(makePayload(currentPageContext.map(AIChatPageContextPayload.single))) else { return }
            didSubmit?()
            return
        }

        let previous = pendingTabContextSubmission
        let generation = tabContextSubmissionGeneration
        let submissionID = UUID()
        latestTabContextSubmissionID = submissionID
        let sourceWebView = webView
        pendingTabContextSubmission = Task { @MainActor [weak self, weak sourceWebView] in
            defer {
                request?.cancel()
                if self?.latestTabContextSubmissionID == submissionID {
                    self?.pendingTabContextSubmission = nil
                }
            }
            await withTaskCancellationHandler(operation: {
                await previous?.value
            }, onCancel: {
                previous?.cancel()
                Task { @MainActor in request?.cancel() }
            })
            guard !Task.isCancelled, self?.tabContextSubmissionGeneration == generation else { return }
            if let waitForInitialPrompt {
                guard await waitForInitialPrompt() else { return }
            }
            guard !Task.isCancelled, self?.tabContextSubmissionGeneration == generation else { return }
            let contexts = await withTaskCancellationHandler(operation: {
                await request?.contexts() ?? []
            }, onCancel: {
                Task { @MainActor in request?.cancel() }
            })
            do {
                guard !Task.isCancelled, let self, self.tabContextSubmissionGeneration == generation,
                      self.webView === sourceWebView else { return }

                let validatedContexts = request?.validate(contexts) ?? []
                let context = self.pageContextPayload(currentPageContext: currentPageContext, tabContexts: validatedContexts)
                let payload = makePayload(context)
                guard self.pushPrompt(payload) else { return }
                let totalTabCount: Int
                switch context {
                case .multiple(let pages): totalTabCount = pages.count
                case .single: totalTabCount = 1
                case nil: totalTabCount = 0
                }
                request?.didDispatch(.init(totalTabCount: totalTabCount,
                                           deliveredAttachmentCount: validatedContexts.count))
                request?.didConsume()
                didSubmit?()
            }
        }
    }

    private func pageContextPayload(currentPageContext: AIChatPageContextData?,
                                    tabContexts: [AIChatPageContextData]) -> AIChatPageContextPayload? {
        guard !tabContexts.isEmpty else {
            return currentPageContext.map(AIChatPageContextPayload.single)
        }

        if let currentPageContext {
            return .multiple([currentPageContext.withTabId(nil)] + tabContexts.filter { $0.tabId != nil })
        }
        return .multiple(tabContexts)
    }

    @MainActor
    func cancelPendingTabContextSubmission() {
        handler.cancelInitialPrompt()
        cancelQueuedTabContextSubmissions()
    }

    @MainActor
    func cancelQueuedTabContextSubmissions() {
        tabContextSubmissionGeneration += 1
        pendingTabContextSubmission?.cancel()
        pendingTabContextSubmission = nil
        latestTabContextSubmissionID = nil
    }

    /// Nil rather than empty when nothing is attached, so the key is omitted from the payload.
    private var attachedSelectionsPayload: [AIChatSelectionContextData]? {
        guard let attachedSelectionsProvider else {
            return nil
        }
        let selections = attachedSelectionsProvider()
        guard !selections.isEmpty else {
            return nil
        }

        return selections
    }

    /// Consumes the payload's selections only once it has been dispatched, so a dropped push does not
    /// destroy them. Dispatch is not acknowledgement — the frontend can still fail to receive it.
    @discardableResult
    @MainActor
    private func pushPrompt(_ prompt: AIChatNativePrompt) -> Bool {
        let payload = prompt.withTermsAccepted(handler.termsAcceptedMarker(for: prompt))
        guard push(.submitPrompt(payload)) else { return false }
        if let selectionIDs = payload.selections?.map(\.id), !selectionIDs.isEmpty {
            onAttachedSelectionsConsumed?(selectionIDs)
        }
        return true
    }

    /// Submits a start chat action to the web content, initiating a new AI Chat conversation.
    @MainActor
    func submitStartChatAction() {
        push(.newChatAction)
    }

    /// Submits an open settings action to the web content, opening the AI Chat settings.
    @MainActor
    func submitOpenSettingsAction() {
        submitOpenSettingsAction(params: nil)
    }

    /// Opens the settings where `params` says, such as at the default model picker.
    @MainActor
    func submitOpenSettingsAction(params: AIChatOpenSettingsParams?) {
        push(.openSettingsAction(params))
    }

    /// Reports that the user opted to spend their weekly allowance after the daily one ran out.
    /// Web owns what that means; native only reports the choice.
    @MainActor
    func submitStartUsingWeeklyLimitAction() {
        push(.startUsingWeeklyLimitAction)
    }

    /// Pushes a model-change action to the web content, switching the active chat's model.
    /// Used when the user picks a supported model in the native picker mid-chat.
    @MainActor
    func submitChangeModel(_ modelId: String) {
        push(.changeModelAction(modelId: modelId))
    }

    /// Submits page context to the frontend (push update).
    func submitPageContext(_ context: AIChatPageContextData?) {
        pushPageContextToFrontend(context)
    }

    @MainActor
    func submitToggleSidebarAction() {
        push(.toggleSidebarAction)
    }

    @MainActor
    func submitOpenChatProtectionAction() {
        push(.openChatProtectionAction)
    }

    /// Asks the page to continue the open chat by voice. The page checks again that it can, and
    /// hides the input itself (`hideChatInput`, `voiceModeOpened`) once voice starts.
    @MainActor
    func submitStartVoiceSessionInCurrentChat() {
        guard push(.startVoiceSessionInCurrentChat) else { return }
        handler.isVoiceRequestedInCurrentChat = true
    }

    /// Asks the page to open a chat in place, superseding any open still waiting for its answer.
    /// - Returns: the page's answer, or `nil` when the push can't be sent, is superseded or gets no answer in time.
    @MainActor
    func openChat(chatId: String) async -> AIChatOpenChatOutcome? {
        finishPendingOpenChat(with: nil)
        let requestID = UUID()
        let timeout = openChatReplyTimeout
        return await withCheckedContinuation { continuation in
            pendingOpenChat = PendingOpenChat(id: requestID, chatId: chatId, continuation: continuation)
            guard push(.openChatAction(chatId: chatId)) else {
                finishPendingOpenChat(with: nil)
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard self?.pendingOpenChat?.id == requestID else { return }
                self?.finishPendingOpenChat(with: nil)
            }
        }
    }

    @MainActor
    private func openChatActionHandled(params: Any) {
        guard let reply: OpenChatActionHandled = DecodableHelper.decode(from: params),
              reply.chatId == pendingOpenChat?.chatId else { return }
        finishPendingOpenChat(with: AIChatOpenChatOutcome(rawValue: reply.status) ?? .failed)
    }

    @MainActor
    private func finishPendingOpenChat(with outcome: AIChatOpenChatOutcome?) {
        let pending = pendingOpenChat
        pendingOpenChat = nil
        pending?.continuation.resume(returning: outcome)
    }

    /// Pushes sync status change to the web content when sync state changes (login/logout, availability).
    @MainActor
    func submitSyncStatusChanged(_ status: AIChatSyncHandler.SyncStatus) {
        // Push only to websites matching origin policy
        guard let host = webView?.url?.host,
              messageDestinationPolicy.isAllowed(host) else { return }

        push(.syncStatusChanged(status))
    }

    /// Pushes the bonus record to this tab after it changes, so Duck.ai re-derives the offer state.
    @MainActor
    func submitBonusRecord(_ payload: AIChatBonusRecordPayload) {
        // Push only to websites matching origin policy
        guard let host = webView?.url?.host,
              messageDestinationPolicy.isAllowed(host) else { return }

        guard push(.bonusRecordChanged(payload)) else { return }
        bonusMessageLog?.record(.push, method: "\(AIChatUserScriptMessages.submitAIChatBonusRecord.rawValue) → \(host)", body: payload)
    }

    // MARK: - Private Helper

    private func pushPageContextToFrontend(_ context: AIChatPageContextData?) {
        guard let webView = webView else { return }
        let response = PageContextResponse(pageContext: context)
        broker?.push(method: AIChatUserScriptMessages.submitAIChatPageContext.rawValue, params: response, for: self, into: webView)
    }

    /// - Returns: whether the message was dispatched. It is dropped when the web view or broker has gone.
    @discardableResult
    @MainActor
    private func push(_ message: AIChatPushMessage) -> Bool {
        switch message {
        case .newChatAction, .fireButtonAction, .promptInterruption:
            cancelPendingTabContextSubmission()
        default:
            break
        }
        guard let webView = webView else {
            return false
        }
        guard let broker else {
            return false
        }

        let params: Encodable? = message.params
        broker.push(method: message.methodName, params: params, for: self, into: webView)
        return true
    }
}

// MARK: - Open chat

/// The page's answer to `submitOpenChatAction`.
enum AIChatOpenChatOutcome: String {
    case opened
    case notFound
    case failed
}

private struct PendingOpenChat {
    let id: UUID
    let chatId: String
    let continuation: CheckedContinuation<AIChatOpenChatOutcome?, Never>
}

private struct OpenChatActionHandled: Decodable {
    let chatId: String
    let status: String
}

// MARK: - Local models

extension AIChatUserScript: AIChatLocalModelPushing {

    @MainActor
    func startAIChatLocalRun(params: Any, message: UserScriptMessage) throws -> Encodable? {
        guard let localModelService, isDuckAIPushDestination(message.messageWebView?.url) else {
            throw AIChatLocalModelRequestError.unavailable
        }
        guard let request: AIChatLocalRunRequest = DecodableHelper.decode(from: params) else {
            throw AIChatLocalModelRequestError.invalidArguments
        }
        return try localModelService.startRun(request, for: self)
    }

    /// A notification, but it also answers with `{}` in case the page sends it as a request.
    @MainActor
    func cancelAIChatLocalRun(params: Any) -> Encodable? {
        if let request: AIChatLocalRunCancelRequest = DecodableHelper.decode(from: params) {
            localModelService?.cancelRun(requestId: request.requestId, for: self)
        }
        return [String: String]()
    }

    /// Waits for the user's answer, so the page must not time it out.
    @MainActor
    func requestAIChatLocalModelAccess(message: UserScriptMessage) async throws -> Encodable? {
        guard let localModelService, let localModelAccessPrompt,
              isDuckAIPushDestination(message.messageWebView?.url) else {
            throw AIChatLocalModelRequestError.unavailable
        }
        let window = message.messageWebView?.window
        let result = try await localModelService.requestAccess { request in
            await localModelAccessPrompt.ask(in: window, request: request)
        }
        return AIChatLocalModelAccessReply(result: result)
    }

    var localModelPage: AnyObject? {
        webView
    }

    @MainActor
    func pushLocalModelState(_ update: AIChatLocalModelStateUpdate) {
        pushToDuckAI(.submitAIChatLocalModelState, params: update)
    }

    @MainActor
    func pushLocalRunChunk(_ chunk: AIChatLocalRunChunk) {
        pushToDuckAI(.submitAIChatLocalRunChunk, params: chunk)
    }

    /// Every tab has this script, so the host is checked before anything is pushed.
    @MainActor
    private func pushToDuckAI(_ message: AIChatUserScriptMessages, params: Encodable?) {
        guard let webView, let broker, isDuckAIPushDestination(webView.url) else { return }
        broker.push(method: message.rawValue, params: params, for: self, into: webView)
    }

    fileprivate func isDuckAIPushDestination(_ url: URL?) -> Bool {
        guard let host = url?.host else { return false }
        return messageDestinationPolicy.isAllowed(host)
    }
}

// MARK: - AIChatMetricReportingHandling

extension AIChatUserScript: AIChatMetricReportingHandling {
    @MainActor
    func didReportMetric(_ metric: AIChatMetric, message: UserScriptMessage) {
        switch metric.metricName {
        case .browserToolsAnswerCompleted, .browserToolsAnswerRated:
            if isBrowserToolsMessage(message) {
                browserToolsService?.reportAnswerMetric(metric, from: self)
            }
            return
        default:
            break
        }
        delegate?.aiChatUserScript(self, didReceiveMetric: metric)
    }
}

extension AIChatUserScript: ClientToolPermissionPrompting {
    @MainActor
    func bindBrowserTools(to service: AIChatBrowserToolsService, owner: Tab, presenter: (any AIChatNativePermissionPresenting)? = nil, makeScope: @escaping @MainActor () -> BrowserToolScope?) {
        detachBrowserTools()
        service.attach(self, owner: owner, presenter: presenter, makeScope: makeScope)
        browserToolsService = service
    }

    @MainActor
    func detachBrowserTools() {
        let service = browserToolsService
        browserToolsService = nil
        service?.detach(self)
    }

    @MainActor
    func browserToolsDocumentDidCommit() {
        browserToolsService?.documentDidCommit(self)
    }

    @MainActor
    func browserToolsDocumentProcessDidTerminate() {
        browserToolsService?.documentProcessDidTerminate(self)
    }

    @MainActor
    var browserToolsDocumentURL: URL? {
        guard let url = webView?.url, url.isDuckAIURL || debugSettings.matchesCustomURL(url),
              let host = url.host else { return nil }
        let policyHost = url.port.map { "\(host):\($0)" } ?? host
        guard messageOriginPolicy.isAllowed(policyHost) else { return nil }
        return url
    }

    @MainActor
    func invokeBrowserTool(_ request: ExecuteClientToolRequest) async -> ExecuteClientToolResponse {
        guard let browserToolsService else { return .failure(callId: request.callId, error: .unavailable) }
        return await browserToolsService.invoke(request, from: self)
    }

    @MainActor
    func presentClientToolPermissionPrompt(_ prompt: ClientToolPermissionPrompt) -> Bool {
        browserToolsService?.presentPermissionPrompt(prompt, from: self) ?? false
    }

    @MainActor
    func withdrawClientToolPermissionPrompt(requestID: String) {
        browserToolsService?.withdrawPermissionPrompt(requestID: requestID, from: self)
    }

    @MainActor
    func pushClientToolsChanged(_ data: ClientToolsChangedData) -> Bool {
        guard browserToolsService?.canPushConfiguration(from: self) == true, let broker, let webView else { return false }
        broker.push(method: AIChatUserScriptMessages.clientToolsChanged.rawValue, params: data, for: self, into: webView)
        return true
    }

    @MainActor
    func pushBrowserToolsTabChanged(_ data: AIChatTabChangedData) {
        guard handler.displayMode == .contextual, browserToolsService?.canPushMetadata(from: self) == true, browserToolsDocumentURL != nil, let broker, let webView else { return }
        let metadata = AIChatTabChangedData(tabId: data.tabId, url: data.url, isAttachable: data.url.flatMap(URL.init(string:)).map {
            !AIChatTabMetadata.shouldExcludeFromTabPicker($0) && !debugSettings.matchesCustomURL($0)
        })
        broker.push(method: AIChatUserScriptMessages.aiChatTabChanged.rawValue, params: metadata, for: self, into: webView)
    }

    @MainActor
    private func isBrowserToolsMessage(_ message: UserScriptMessage) -> Bool {
        guard let message = message as? WKScriptMessage, let webView, message.webView === webView else { return false }
        let origin = message.frameInfo.securityOrigin
        return acceptsBrowserToolsMessage(message, senderScheme: origin.protocol, senderHost: origin.host, senderPort: origin.port)
    }

    @MainActor
    func acceptsBrowserToolsMessage(_ message: UserScriptMessage, senderScheme: String, senderHost: String, senderPort: Int) -> Bool {
        guard let webView, message.messageWebView === webView, message.isMainFrame,
              let document = browserToolsDocumentURL,
              messageOriginPolicy.isAllowed(message.messageHost) else { return false }
        return Self.browserToolsOriginMatches(scheme: senderScheme, host: senderHost, port: senderPort, document: document)
    }

    static func browserToolsOriginMatches(scheme: String, host: String, port: Int, document: URL) -> Bool {
        func effectivePort(_ port: Int?, scheme: String) -> Int? {
            if let port, port != 0 { return port }
            switch scheme.lowercased() {
            case "https": return 443
            case "http": return 80
            default: return nil
            }
        }
        guard let documentScheme = document.scheme, let documentHost = document.host else { return false }
        return scheme.lowercased() == documentScheme.lowercased() &&
            host.lowercased() == documentHost.lowercased() &&
            effectivePort(port, scheme: scheme) == effectivePort(document.port, scheme: documentScheme)
    }
}
