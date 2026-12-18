//
//  AIChatUserScriptHandling.swift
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

import UserScript
import Foundation
import Combine
import PrivacyConfig
import RemoteMessaging
import AIChat
import OSLog
import WebKit
import Common
import FoundationExtensions
import DDGSync
import Core
import Persistence
import FeatureFlags_iOS
import PixelKit

/// The current display mode of the AI Chat interface.
enum AIChatDisplayMode {
    case fullTab
    case contextual
}

// MARK: - Response Types

/// Response structure for openKeyboard request
struct OpenKeyboardResponse: Encodable {
    let success: Bool
    let error: String?

    init(success: Bool, error: String? = nil) {
        self.success = success
        self.error = error
    }
}

/// Request structure for getAIChatPageContext
struct GetPageContextRequest: Codable {
    let reason: String
}

/// Reason for page context request from frontend.
enum PageContextRequestReason: String {
    case userAction
    case other

    init(rawValue: String?) {
        self = rawValue == "userAction" ? .userAction : .other
    }
}

/// Provides page context for a `getAIChatPageContext` request.
typealias PageContextAsyncProvider = @MainActor (PageContextRequestReason) async -> AIChatPageContextData?

/// Response structure for getAIChatPageContext
struct PageContextResponse: Encodable {
    let pageContext: AIChatPageContextData?
}

protocol AIChatMetricReportingHandling: AnyObject {
    @MainActor func didReportMetric(_ metric: AIChatMetric, message: UserScriptMessage)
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
    case responseStateDecodingFailed(error: Error?, failureReason: AIChatUserScriptErrorFailureReason)

    static func == (lhs: AIChatUserScriptErrorEvent, rhs: AIChatUserScriptErrorEvent) -> Bool {
        switch (lhs, rhs) {
        case (.reportMetricDecodingFailed, .reportMetricDecodingFailed),
             (.responseStateDecodingFailed, .responseStateDecodingFailed):
            return true
        default:
            return false
        }
    }
}

final class AIChatUserScriptErrorEventMapper: EventMapping<AIChatUserScriptErrorEvent> {

    private enum Parameters {
        static let failureReason = "failureReason"
    }

    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        super.init { event, _, _, _ in
            switch event {
            case .reportMetricDecodingFailed(let error, let failureReason):
                pixelFiring?.fire(
                    Pixel.Event.aiChatReportMetricDecodeError.withError(error),
                    frequency: .dailyAndCount,
                    options: .parameters([Parameters.failureReason: failureReason.rawValue])
                )
            case .responseStateDecodingFailed(let error, let failureReason):
                pixelFiring?.fire(
                    Pixel.Event.aiChatResponseStateDecodeError.withError(error),
                    frequency: .dailyAndCount,
                    options: .parameters([Parameters.failureReason: failureReason.rawValue])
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
    var displayMode: AIChatDisplayMode? { get set }
    var isFireModeProvider: (() -> Bool)? { get set }
    var isBrowserMenuAttachmentChat: (() -> Bool)? { get set }
    var focusChatInputHandler: (@MainActor () -> Void)? { get set }
    func setPageContextProvider(_ provider: PageContextAsyncProvider?)
    func setChatStatusHandler(_ handler: (@MainActor (AIChatStatusValue) -> Void)?)
    func setContextualModePixelHandler(_ pixelHandler: AIChatContextualModePixelFiring)
    @MainActor func executeClientTool(params: Any, source: AIChatUserScript?) async -> ExecuteClientToolResponse
    @MainActor func getAIChatNativeConfigValues(params: Any, message: UserScriptMessage) -> Encodable?
    @MainActor func getAIChatNativePrompt(params: Any, message: UserScriptMessage) -> Encodable?
    @MainActor func connectInitialPromptSession(_ session: AIChatInitialPromptSession)
    @MainActor func disconnectInitialPromptSession()
    @MainActor func captureInitialPromptWait() -> (@MainActor () async -> Bool)?
    @MainActor func cancelInitialPrompt()
    /// The `termsAccepted` value `prompt` carries across the bridge.
    func termsAcceptedMarker(for prompt: AIChatNativePrompt) -> Bool?
    @MainActor func getAIChatNativeHandoffData(params: Any, message: UserScriptMessage) -> Encodable?
    func getAIChatPageContext(params: Any, message: UserScriptMessage) async -> Encodable?
    func openAIChat(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func openSummarizationSourceLink(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func openTranslationSourceLink(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func openAIChatLink(params: Any, message: UserScriptMessage) async -> Encodable?
    func setPayloadHandler(_ payloadHandler: (any AIChatConsumableDataHandling)?)
    /// The payload the page will ask for once it loads.
    @MainActor func willHandOff(_ payload: AIChatPayload)
    /// Whether the page holds a handed-off prompt behind its own Terms of Service card.
    @MainActor var isTermsOfServiceShownOnPage: Bool { get set }
    /// What the page last said about its promos (`aiChatPromoVisibility`), `nil` until it says anything.
    @MainActor var isAIChatPromoVisible: Bool? { get set }
    /// What the page last said about its response state (`responseState`), `nil` until it says anything.
    @MainActor var aiChatStatusOnPage: AIChatStatusValue? { get set }
    func setOpenLinkHandler(_ handler: ((URL) -> Void)?)
    @MainActor func setAIChatInputBoxHandler(_ inputBoxHandler: (any AIChatInputBoxHandling)?)
    func setMetricReportingHandler(_ metricHandler: (any AIChatMetricReportingHandling)?)
    func setSyncStatusChangedHandler(_ handler: ((AIChatSyncHandler.SyncStatus) -> Void)?)
    func getResponseState(params: Any, message: UserScriptMessage) async -> Encodable?
    func hideChatInput(params: Any, message: UserScriptMessage) async -> Encodable?
    func showChatInput(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func reportMetric(params: Any, message: UserScriptMessage) async -> Encodable?
    func responseReceived(params: Any, message: UserScriptMessage) async -> Encodable?
    func togglePageContextTelemetry(params: Any, message: UserScriptMessage) async -> Encodable?
    func openKeyboard(params: Any, message: UserScriptMessage, webView: WKWebView?) async -> Encodable?
    func storeMigrationData(params: Any, message: UserScriptMessage) -> Encodable?
    func getMigrationDataByIndex(params: Any, message: UserScriptMessage) -> Encodable?
    func getMigrationInfo(params: Any, message: UserScriptMessage) -> Encodable?
    func clearMigrationData(params: Any, message: UserScriptMessage) -> Encodable?
    func voiceSessionStarted(params: Any, message: UserScriptMessage) async -> Encodable?
    func voiceSessionEnded(params: Any, message: UserScriptMessage) async -> Encodable?
    func voiceModeOpened(params: Any, message: UserScriptMessage) async -> Encodable?
    func voiceModeClosed(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func voiceInChatAvailability(params: Any, message: UserScriptMessage) async -> Encodable?
    /// Set when native asks the page to continue the open chat by voice; the next started session
    /// reports it, and a closed voice surface or a page load clears it.
    @MainActor var isVoiceRequestedInCurrentChat: Bool { get set }
    func newImageGenerationChatStarted(params: Any, message: UserScriptMessage) async -> Encodable?
    func showModelPicker(params: Any, message: UserScriptMessage) async -> Encodable?
    func showReasoningPicker(params: Any, message: UserScriptMessage) async -> Encodable?
    func openFilePicker(params: Any, message: UserScriptMessage) async -> Encodable?
    func disableChatInput(params: Any, message: UserScriptMessage) async -> Encodable?
    func enableChatInput(params: Any, message: UserScriptMessage) async -> Encodable?
    func aiChatPromoVisibility(params: Any, message: UserScriptMessage) async -> Encodable?
    func focusChatInput(params: Any, message: UserScriptMessage) async -> Encodable?
    func editPrompt(params: Any, message: UserScriptMessage) async -> Encodable?
    func cancelEdit(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func getAIChats(params: Any, message: UserScriptMessage) async -> Encodable?
    @MainActor func attachmentPrivacyShouldDisplay(params: Any, message: UserScriptMessage) async -> Encodable?

    // Sync
    func getSyncStatus(params: Any, message: UserScriptMessage) -> Encodable?
    func getScopedSyncAuthToken(params: Any, message: UserScriptMessage) async -> Encodable?
    func encryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable?
    func decryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable?
    func sendToSyncSettings(params: Any, message: UserScriptMessage) -> Encodable?
    func sendToSetupSync(params: Any, message: UserScriptMessage) -> Encodable?
    func setAIChatHistoryEnabled(params: Any, message: UserScriptMessage) -> Encodable?

    // Bonus offer
    func setBonusRecordChangedHandler(_ handler: (@MainActor (AIChatBonusRecordPayload) -> Void)?)
    func getAIChatBonusRecord(params: Any, message: UserScriptMessage) -> Encodable?
    func getAIChatNewBonusRecord(params: Any, message: UserScriptMessage) -> Encodable?
    func aiChatBonusRedeemOutcome(params: Any, message: UserScriptMessage) -> Encodable?
    func aiChatBonusDismiss(params: Any, message: UserScriptMessage) -> Encodable?
    func aiChatBonusEnd(params: Any, message: UserScriptMessage) -> Encodable?
}

final class AIChatUserScriptHandler: AIChatUserScriptHandling {
    @MainActor
    func executeClientTool(params: Any, source: AIChatUserScript?) async -> ExecuteClientToolResponse {
        guard let request = ExecuteClientToolRequest.parse(rawParams: params) else {
            if let source {
                source.browserToolsService?.reportMalformedCall(params, from: source)
            }
            return .invalidRequest(rawParams: params)
        }
        guard let source else { return .failure(callId: request.callId, error: .unavailable) }
        return await source.invokeBrowserTool(request)
    }


    @MainActor private var initialPromptConnection: AIChatInitialPromptSession.Connection?

    private var payloadHandler: (any AIChatConsumableDataHandling)?
    private let promptHandler: any AIChatConsumableDataHandling
    private var inputBoxHandler: (any AIChatInputBoxHandling)?
    private var openLinkHandler: ((URL) -> Void)?
    private var chatStatusHandler: (@MainActor (AIChatStatusValue) -> Void)?
    private weak var metricReportingHandler: (any AIChatMetricReportingHandling)?
    private let experimentalAIChatManager: ExperimentalAIChatManager
    private let syncHandler: AIChatSyncHandling
    private let bonusHandler: AIChatBonusHandling
    private let featureFlagger: FeatureFlagger
    private let simplifiedPromptBoxFeature: SimplifiedPromptBoxFeatureProviding
    private let unifiedToggleInputFeature: UnifiedToggleInputFeatureProviding
    private let iPadDuckAIControlsFeature: IPadDuckAIControlsFeatureProviding
    private var syncStatusChangedHandler: ((AIChatSyncHandler.SyncStatus) -> Void)?
    private var bonusRecordChangedHandler: (@MainActor (AIChatBonusRecordPayload) -> Void)?
    private let bonusMessageLog: AIChatBonusMessageLogging?
    private var cancellables = Set<AnyCancellable>()
    private let migrationStore = AIChatMigrationStore()
    private let devicePlatform: DevicePlatformProviding.Type
    private let aichatContextualModeFeature: AIChatContextualModeFeatureProviding
    private var contextualModePixelHandler: AIChatContextualModePixelFiring?
    private let termsOfServiceStore: DuckAiTermsOfServiceStore
    private let isNativeStorageBridgeAvailable: Bool
    private let aiChatUserScriptErrorEventMapper: EventMapping<AIChatUserScriptErrorEvent>
    private let installDateProvider: () -> Date?
    private let installTypeProvider: () -> AIChatInstallType
    private let homepageAiChatsProvider: HomepageAiChatsProvider?
    private let attachmentPrivacyDisplayStore: AttachmentPrivacyDisclosureStore
    private let attachmentPrivacyWebKeySource: DuckAiNativeStorageHandling?
    private let termsOfServiceWebRecordSource: DuckAiNativeStorageHandling?
    private let pixelFiring: (any PixelKitFiring)?
    private var termsOfServicePageLoadState: DuckAiTermsOfServicePageLoadState = .unknown
    @MainActor var isTermsOfServiceShownOnPage = false {
        didSet { inputBoxHandler?.isTermsOfServiceShownOnPage = isTermsOfServiceShownOnPage }
    }
    @MainActor var isAIChatPromoVisible: Bool? {
        didSet { inputBoxHandler?.isAIChatPromoVisible = isAIChatPromoVisible }
    }
    /// The page reports a state only when it changes, so a returning input box needs the last one.
    @MainActor var aiChatStatusOnPage: AIChatStatusValue? {
        didSet {
            guard let aiChatStatusOnPage else { return }
            inputBoxHandler?.aiChatStatus = aiChatStatusOnPage
        }
    }

    private var isAttachmentPrivacyEnabled: Bool {
        !devicePlatform.isIphone && featureFlagger.isFeatureOn(.aiChatAttachmentPrivacyIPad)
    }

    private var isBonusOfferEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatLimitExtensionPromo)
    }

    @MainActor private lazy var attachmentPrivacyDisclosure = AttachmentPrivacyDisclosure(
        store: attachmentPrivacyDisplayStore,
        webKeySource: attachmentPrivacyWebKeySource,
        isEnabled: { [weak self] in self?.isAttachmentPrivacyEnabled == true }
    )

    /// Set externally via `AIChatContentHandler.setup()`.
    var displayMode: AIChatDisplayMode?

    /// Provider that returns whether the current context is fire mode.
    /// Each owner (tab, contextual sheet, modal) is responsible for setting this.
    var isFireModeProvider: (() -> Bool)?
    var isBrowserMenuAttachmentChat: (() -> Bool)?

    /// Called when the FE requests focus on the native address bar via `focusChatInput`.
    var focusChatInputHandler: (@MainActor () -> Void)?

    /// Closure that provides page context on getAIChatPageContext requests.
    /// Parameter is the request reason (e.g., `.userAction` for manual attach).
    private var pageContextProvider: PageContextAsyncProvider?

    init(experimentalAIChatManager: ExperimentalAIChatManager,
         syncHandler: AIChatSyncHandling,
         bonusHandler: AIChatBonusHandling,
         featureFlagger: FeatureFlagger,
         keyValueStore: KeyValueStoring = UserDefaults(suiteName: Global.appConfigurationGroupName) ?? UserDefaults(),
         promptHandler: any AIChatConsumableDataHandling = AIChatPromptHandler.shared,
         devicePlatform: DevicePlatformProviding.Type = DevicePlatform.self,
         aichatContextualModeFeature: AIChatContextualModeFeatureProviding = AIChatContextualModeFeature(),
         unifiedToggleInputFeature: UnifiedToggleInputFeatureProviding = UnifiedToggleInputFeature(),
         iPadDuckAIControlsFeature: IPadDuckAIControlsFeatureProviding = IPadDuckAIControlsFeature(),
         aiChatUserScriptErrorEventMapper: EventMapping<AIChatUserScriptErrorEvent> = AIChatUserScriptErrorEventMapper(),
         isNativeStorageBridgeAvailable: Bool = false,
         attachmentPrivacyDisplayStore: AttachmentPrivacyDisclosureStore = AttachmentPrivacyDisclosureStore(),
         attachmentPrivacyWebKeySource: DuckAiNativeStorageHandling? = nil,
         termsOfServiceWebRecordSource: DuckAiNativeStorageHandling? = nil,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         installDateProvider: @escaping () -> Date? = { StatisticsUserDefaults().installDate },
         installTypeProvider: @escaping () -> AIChatInstallType = {
             StatisticsUserDefaults().variant == VariantIOS.returningUser.name ? .returning : .new
         },
         homepageAiChatsProvider: HomepageAiChatsProvider? = nil,
         bonusMessageLog: AIChatBonusMessageLogging? = nil) {
        self.experimentalAIChatManager = experimentalAIChatManager
        self.syncHandler = syncHandler
        self.bonusHandler = bonusHandler
        self.bonusMessageLog = bonusMessageLog
        self.featureFlagger = featureFlagger
        self.termsOfServiceStore = DuckAiTermsOfServiceStore(keyValueStore: keyValueStore)
        self.promptHandler = promptHandler
        self.devicePlatform = devicePlatform
        self.simplifiedPromptBoxFeature = SimplifiedPromptBoxFeature(featureFlagger: featureFlagger, devicePlatform: devicePlatform)
        self.aichatContextualModeFeature = aichatContextualModeFeature
        self.unifiedToggleInputFeature = unifiedToggleInputFeature
        self.iPadDuckAIControlsFeature = iPadDuckAIControlsFeature
        self.aiChatUserScriptErrorEventMapper = aiChatUserScriptErrorEventMapper
        self.isNativeStorageBridgeAvailable = isNativeStorageBridgeAvailable
        self.attachmentPrivacyDisplayStore = attachmentPrivacyDisplayStore
        self.attachmentPrivacyWebKeySource = attachmentPrivacyWebKeySource
        self.termsOfServiceWebRecordSource = termsOfServiceWebRecordSource
        self.pixelFiring = pixelFiring
        self.installDateProvider = installDateProvider
        self.installTypeProvider = installTypeProvider
        self.homepageAiChatsProvider = homepageAiChatsProvider
        setUpSyncStatusObserver()
        setUpBonusRecordObserver()
    }

    @MainActor
    func attachmentPrivacyShouldDisplay(params: Any, message: UserScriptMessage) async -> Encodable? {
        AttachmentPrivacyShouldDisplayResponse(show: attachmentPrivacyDisclosure.claim())
    }

    enum AIChatKeys {
        static let aiChatPayload = "aiChatPayload"
    }

    /// Invoked by the front-end code when it intends to open the AI Chat interface.
    /// The front-end can provide a payload that will be used the next time the AI Chat view is displayed.
    /// This function stores the payload and triggers a notification to handle the AI Chat opening process.
    @MainActor
    func openAIChat(params: Any, message: UserScriptMessage) async -> Encodable? {
        var payload: AIChatPayload?
        if let paramsDict = params as? AIChatPayload {
            payload = paramsDict[AIChatKeys.aiChatPayload] as? AIChatPayload
        }

        var userInfo: [AnyHashable: Any] = [TabURLInterceptorParameter.aiChatRequestHost: message.messageHost]
        if let pageURL = message.messageWebView?.url {
            userInfo[TabURLInterceptorParameter.aiChatRequestURL] = pageURL
        }
        NotificationCenter.default.post(name: .urlInterceptAIChat, object: payload, userInfo: userInfo)

        return nil
    }

    @MainActor func openSummarizationSourceLink(params: Any, message: UserScriptMessage) async -> Encodable? {
        return await openAIChatLink(params: params, message: message)
    }

    @MainActor func openTranslationSourceLink(params: Any, message: UserScriptMessage) async -> Encodable? {
        return await openAIChatLink(params: params, message: message)
    }

    @MainActor func openAIChatLink(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard let openLinkParams: OpenLink = DecodableHelper.decode(from: params),
              let url = URL(string: openLinkParams.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }

        openLinkHandler?(url)
        return nil
    }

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
            handleTermsAcceptedIfNeeded(metric)
            metricReportingHandler?.didReportMetric(metric, message: message)
        } catch {
            Logger.aiChat.debug("Failed to decode metric JSON in AIChatUserScript: \(error)")
            aiChatUserScriptErrorEventMapper.fire(.reportMetricDecodingFailed(
                error: error,
                failureReason: AIChatUserScriptErrorFailureReason(error: error)
            ))
        }
        return nil
    }

    func responseReceived(params: Any, message: UserScriptMessage) async -> Encodable? {
        let payload = params as? [String: Any]
        NotificationCenter.default.post(name: .aiChatResponseReceived, object: nil, userInfo: payload)
        return nil
    }

    // MARK: - Terms and Conditions

    private func handleTermsAcceptedIfNeeded(_ metric: AIChatMetric) {
        guard metric.metricName == .userDidAcceptTermsAndConditions else { return }
        guard termsOfServiceStore.recordWebReport() == .alreadyAccepted else { return }

        let pixel: Pixel.Event = syncHandler.isSyncTurnedOn()
            ? .aiChatTermsAcceptedDuplicateSyncOn
            : .aiChatTermsAcceptedDuplicateSyncOff
        PixelKit.fire(pixel, frequency: .dailyAndCount)

        let context = DuplicateAcceptanceContext(isNativeStorageBridgeAvailable: isNativeStorageBridgeAvailable,
                                                 isFireTab: isFireModeProvider?() ?? false,
                                                 pageLoad: termsOfServicePageLoadState)
        pixelFiring?.fire(DuckAiTermsOfServicePixel.duplicateAcceptanceContext(context), frequency: .dailyAndCount)
    }

    /// The app's acceptance outlives the web app's record, which a Fire tab or a restored device can lack.
    /// The page reads its records once it has this config, so the restored record is in place before then.
    private func restoreTermsOfServiceRecordIfNeeded() {
        guard featureFlagger.isFeatureOn(.duckAITermsOfServiceRecordRestore),
              isNativeStorageBridgeAvailable,
              termsOfServiceStore.hasAccepted,
              let source = termsOfServiceWebRecordSource else { return }

        let key = DuckAiNativeStorageConsent.termsOfServiceEntryKey
        do {
            guard !DuckAiNativeStorageConsent.isTermsOfServiceAccepted(try source.getEntry(key: key)) else { return }
            try source.putEntry(key: key, value: "true")
            Logger.aiChat.debug("[TermsOfService] Restored the web app's record from the app's acceptance")
        } catch {
            Logger.aiChat.error("[TermsOfService] Failed to restore the web app's record: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Read when the page asks for the native config, before the web app writes its own acceptance.
    private func readTermsOfServicePageLoadState() -> DuckAiTermsOfServicePageLoadState {
        guard isNativeStorageBridgeAvailable, let source = termsOfServiceWebRecordSource else { return .unknown }

        let webRecord: DuckAiTermsOfServicePageLoadState.WebRecord
        do {
            let value = try source.getEntry(key: DuckAiNativeStorageConsent.termsOfServiceEntryKey)
            webRecord = DuckAiNativeStorageConsent.isTermsOfServiceAccepted(value) ? .accepted : .missing
        } catch {
            webRecord = .unknown
        }

        let entriesMigration: DuckAiTermsOfServicePageLoadState.EntriesMigration
        if let isDone = try? source.isMigrationDone(key: DuckAiMigrationKey.entries) {
            entriesMigration = isDone ? .done : .pending
        } else {
            entriesMigration = .unknown
        }

        return DuckAiTermsOfServicePageLoadState(webRecord: webRecord, entriesMigration: entriesMigration)
    }

    /// `true` only when the prompt was sent with Ask and the acceptance is on record; every other prompt
    /// reads `false`. `nil` omits the key wherever native Terms of Service is off.
    func termsAcceptedMarker(for prompt: AIChatNativePrompt) -> Bool? {
        guard sendsTermsAcceptedMarker else {
            Logger.aiChat.debug("[TermsOfService] Prompt crosses the bridge without termsAccepted: native Terms of Service is off")
            return nil
        }
        let sentWithAsk = prompt.termsAccepted == true
        let termsAccepted = sentWithAsk && termsOfServiceStore.hasAccepted
        Logger.aiChat.debug("[TermsOfService] Prompt crosses the bridge with termsAccepted=\(termsAccepted, privacy: .public) (sentWithAsk=\(sentWithAsk, privacy: .public), hasAccepted=\(self.termsOfServiceStore.hasAccepted, privacy: .public))")
        return termsAccepted
    }

    /// iPhone shows the disclaimer in its native chat input; iPad shows it in the address bar and the
    /// contextual sheet whenever the flag is on, including over a full-tab chat.
    private var sendsTermsAcceptedMarker: Bool {
        guard featureFlagger.isFeatureOn(.duckAINativeTermsOfService) else { return false }
        return devicePlatform.isIphone ? nativeModeSupport.supportsNativeChatInput : true
    }

    func togglePageContextTelemetry(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard self.displayMode == .contextual else { return nil }
        guard let paramsDict = params as? [String: Any],
              let enabled = paramsDict["enabled"] as? Int else { return nil }

        if enabled != 0 {
            self.contextualModePixelHandler?.firePageContextManuallyAttachedFrontend()
        } else {
            self.contextualModePixelHandler?.firePageContextRemovedFrontend()
        }

        return nil
    }

    private var nativeModeSupport: (supportsFullMode: Bool, supportsContextualMode: Bool, supportsNativeChatInput: Bool) {
        let defaults = AIChatNativeConfigValues.defaultValues

        let supportsFullMode: Bool
        let supportsContextualMode: Bool

        switch displayMode {
        case .fullTab:
            supportsFullMode = devicePlatform.isIphone
            supportsContextualMode = false
        case .contextual:
            supportsFullMode = false
            supportsContextualMode = aichatContextualModeFeature.isAvailable
        case .none:
            supportsFullMode = devicePlatform.isIphone || defaults.supportsAIChatFullMode
            supportsContextualMode = aichatContextualModeFeature.isAvailable || defaults.supportsAIChatContextualMode
        }

        // Full mode also hands the chat header to native, which iPad doesn't have: its full-tab chat takes only the input.
        let ownsIPadFullTabInput = displayMode == .fullTab && !devicePlatform.isIphone
        let supportsNativeChatInput = (supportsFullMode || supportsContextualMode || ownsIPadFullTabInput) && isNativeChatInputAvailable
        return (supportsFullMode, supportsContextualMode, supportsNativeChatInput)
    }

    /// With its native chat input on, iPad hands the page's header to native in every display mode.
    private var isIPadNativeChatInputOn: Bool {
        !devicePlatform.isIphone && unifiedToggleInputFeature.isFullTabChatInputAvailable
    }

    /// The iPad native chat list reads chats from native storage, so it needs that flag as well as the native input.
    private var isIPadNativeChatListOn: Bool {
        isIPadNativeChatInputOn && featureFlagger.isFeatureOn(.aiChatNativeStorage)
    }

    /// iPhone Duo's inner screen is wide enough for Duck.ai to show its own chat list. iPhone opens the native chat
    /// history from every Chats entry point once these flags are on, so Duck.ai can leave its list out there too.
    private var isIPhoneNativeChatListOn: Bool {
#if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *) else { return false }
        return devicePlatform.isIphone
            && unifiedToggleInputFeature.isAvailable
            && featureFlagger.isFeatureOn(.aiChatNativeSidebar)
            && featureFlagger.isFeatureOn(.aiChatNativeChatHistory)
#else
        return false
#endif
    }

    /// iPad's contextual sheet and sidebar always use the native input; its full-tab chat does once the iPad flag is on.
    private var isNativeChatInputAvailable: Bool {
        unifiedToggleInputFeature.isFullTabChatInputAvailable || displayMode == .contextual
    }

    private var supportsBrowserTabContexts: Bool {
        guard displayMode == .fullTab, nativeModeSupport.supportsNativeChatInput else { return false }
        let feature = AIChatContextualAttachMoreTabsFeature(featureFlagger: featureFlagger, devicePlatform: devicePlatform)
        guard case .available = feature.state else { return false }
        return true
    }

    @MainActor
    public func getAIChatNativeConfigValues(params: Any, message: UserScriptMessage) -> Encodable? {
        let defaults = AIChatNativeConfigValues.defaultValues
        let (supportsFullMode, supportsContextualMode, supportsNativeChatInput) = nativeModeSupport
        let supportsBrowserMenuContexts = displayMode == .fullTab && supportsNativeChatInput
            && isBrowserMenuAttachmentChat?() == true && featureFlagger.isFeatureOn(.aiChatTabSwitcherMenus)
        let supportsTabContexts = supportsContextualMode || supportsBrowserTabContexts || supportsBrowserMenuContexts
        let supportsNativePrompt = supportsNativeChatInput || defaults.supportsNativePrompt || iPadDuckAIControlsFeature.isAvailable
        let fireMode = isFireModeProvider?() ?? false
        restoreTermsOfServiceRecordIfNeeded()
        termsOfServicePageLoadState = readTermsOfServicePageLoadState()

        // Every native input shows the warnings, so the page hides its own banner wherever native takes the input.
        let supportsNativeUsageWarnings = featureFlagger.isFeatureOn(.utiDuckAIWarnings)
            && supportsNativeChatInput
            && isNativeStorageBridgeAvailable
        var config = AIChatNativeConfigValues(
            isAIChatHandoffEnabled: defaults.isAIChatHandoffEnabled,
            supportsClosingAIChat: defaults.supportsClosingAIChat,
            supportsOpeningSettings: defaults.supportsOpeningSettings,
            supportsNativePrompt: supportsNativePrompt,
            supportsStandaloneMigration: experimentalAIChatManager.isStandaloneMigrationSupported,
            supportsNativeChatInput: supportsNativeChatInput,
            supportsURLChatIDRestoration: defaults.supportsURLChatIDRestoration,
            supportsFullChatRestoration: defaults.supportsFullChatRestoration,
            supportsPageContext: supportsTabContexts,
            supportsAIChatFullMode: supportsFullMode || isIPadNativeChatInputOn,
            supportsAIChatContextualMode: supportsContextualMode,
            appVersion: AppVersion.shared.versionAndBuildNumber,
            supportsHomePageEntryPoint: defaults.supportsHomePageEntryPoint,
            supportsOpenAIChatLink: defaults.supportsOpenAIChatLink,
            supportsAIChatSync: featureFlagger.isFeatureOn(.aiChatSync) && !fireMode,
            supportsMultipleContexts: supportsTabContexts,
            supportsNativeStorage: featureFlagger.isFeatureOn(.aiChatNativeStorage) && isNativeStorageBridgeAvailable,
            supportsNativePromptEditing: featureFlagger.isFeatureOn(.nativeAIPromptEditing) && supportsNativeChatInput,
            supportsPromoCards: supportsNativeChatInput,
            supportsSuggestions: supportsContextualMode,
            supportsNativeUsageWarnings: supportsNativeUsageWarnings,
            supportsBlobSafeDataClearing: true,
            installType: installTypeProvider(),
            installAge: AIChatNativeConfigValues.installAgeBucket(installDate: installDateProvider()),
            supportsAttachmentPrivacyDisplay: isAttachmentPrivacyEnabled,
            supportsHomePageChatSuggestions: supportsHomePageChatSuggestions(for: message),
            supportsBonusOffer: isBonusOfferEnabled,
            supportsCanonicalChatFormat: true
        )
        config.supportsResponseStateReporting = true
        config.supportsiPadNativeChatList = isIPadNativeChatListOn || isIPhoneNativeChatListOn
        config.supportsVoiceInChat = featureFlagger.isFeatureOn(.aiChatVoiceInExistingChat)
            && displayMode == .fullTab && supportsNativeChatInput
        isVoiceRequestedInCurrentChat = false
        if simplifiedPromptBoxFeature.isAvailable {
            config.supportsCustomizeResponsesInSettings = true
        }
        config.supportsDefaultModelSetting = featureFlagger.isFeatureOn(.aiChatNewChatDefaultModel)
        return config
    }

    // MARK: - Homepage chat suggestions

    private func supportsHomePageChatSuggestions(for message: UserScriptMessage) -> Bool {
        HomepageAiChatsProvider.isHomepageMessage(host: message.messageHost) && homepageAiChatsProvider?.isSupported == true
    }

    @MainActor
    func getAIChats(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard HomepageAiChatsProvider.isHomepageMessage(host: message.messageHost),
              let homepageAiChatsProvider else {
            return HomepageAiChatsResponse.empty
        }
        let request: HomepageAiChatsRequest = DecodableHelper.decode(from: params) ?? HomepageAiChatsRequest()
        return await homepageAiChatsProvider.chats(for: request)
    }

    @MainActor
    public func getResponseState(params: Any, message: UserScriptMessage) async -> Encodable? {
        do {
            let jsonData = try JSONSerialization.data(withJSONObject: params, options: [])
            let decodedStatus = try JSONDecoder().decode(AIChatStatus.self, from: jsonData)
            aiChatStatusOnPage = decodedStatus.status
            chatStatusHandler?(decodedStatus.status)
            if let attachments = decodedStatus.attachments {
                inputBoxHandler?.attachmentUsage = attachments
            }
            return nil
        } catch {
            Logger.aiChat.debug("Failed to decode response state JSON in AIChatUserScript: \(error)")
            aiChatUserScriptErrorEventMapper.fire(.responseStateDecodingFailed(
                error: error,
                failureReason: AIChatUserScriptErrorFailureReason(error: error)
            ))
            return nil
        }
    }

    @MainActor
    func hideChatInput(params: Any, message: UserScriptMessage) async -> Encodable? {
        inputBoxHandler?.aiChatInputBoxVisibility = .hidden
        return nil
    }

    @MainActor
    func showChatInput(params: Any, message: UserScriptMessage) async -> Encodable? {
        inputBoxHandler?.aiChatInputBoxVisibility = .visible
        return nil
    }

    @MainActor func getAIChatNativePrompt(params: Any, message: UserScriptMessage) -> Encodable? {
        guard !Task.isCancelled else { return nil }
        let prompt: AIChatNativePrompt?
        switch initialPromptConnection?.consumeInitialPrompt() ?? .sharedHandler {
        case .sharedHandler:
            prompt = promptHandler.consumeData() as? AIChatNativePrompt
        case .tabSession(let initialPrompt):
            prompt = initialPrompt
        }
        return prompt.map { $0.withTermsAccepted(termsAcceptedMarker(for: $0)) }
    }

    @MainActor
    func connectInitialPromptSession(_ session: AIChatInitialPromptSession) {
        guard initialPromptConnection?.isConnected(to: session) != true else { return }
        initialPromptConnection?.disconnect()
        initialPromptConnection = session.connect()
    }

    @MainActor
    func disconnectInitialPromptSession() {
        // Keep the invalid connection so a stale script cannot fall back to the shared prompt.
        initialPromptConnection?.disconnect()
    }

    @MainActor
    func captureInitialPromptWait() -> (@MainActor () async -> Bool)? {
        initialPromptConnection?.captureInitialPromptWait()
    }

    @MainActor
    func cancelInitialPrompt() {
        initialPromptConnection?.cancel()
    }

    /// The page asks for this once per load, so it also tells whether the page holds a prompt behind its own Terms of Service card.
    @MainActor
    public func getAIChatNativeHandoffData(params: Any, message: UserScriptMessage) -> Encodable? {
        let payload = payloadHandler?.consumeData() as? AIChatPayload
        updateTermsOfServiceShownOnPage(for: payload, when: "Page load")
        return AIChatNativeHandoffData.defaultValuesWithPayload(payload)
    }

    /// Lets the input stand its disclaimer down while the page is still loading.
    @MainActor
    func willHandOff(_ payload: AIChatPayload) {
        updateTermsOfServiceShownOnPage(for: payload, when: "Handoff before page load")
    }

    @MainActor
    private func updateTermsOfServiceShownOnPage(for payload: AIChatPayload?, when moment: String) {
        isTermsOfServiceShownOnPage = !termsOfServiceStore.hasAccepted && Self.autoSubmitsPrompt(payload)
        Logger.aiChat.debug("[TermsOfService] \(moment, privacy: .public) holds a prompt behind the page's own card: \(self.isTermsOfServiceShownOnPage, privacy: .public)")
    }

    /// The web app sends such a prompt by itself, and asks for the terms on its own card first.
    private static func autoSubmitsPrompt(_ payload: AIChatPayload?) -> Bool {
        guard let prompt = payload?["aiChatPrompt"] as? String, !prompt.isEmpty else { return false }
        return payload?["aiChatAutoPrompt"] as? Bool == true
    }

    func getAIChatPageContext(params: Any, message: UserScriptMessage) async -> Encodable? {
        let request: GetPageContextRequest? = DecodableHelper.decode(from: params)
        let reason = PageContextRequestReason(rawValue: request?.reason)
        let pageContext = await pageContextProvider?(reason)
        return PageContextResponse(pageContext: pageContext)
    }

    func setPayloadHandler(_ payloadHandler: (any AIChatConsumableDataHandling)?) {
        self.payloadHandler = payloadHandler
    }

    func setOpenLinkHandler(_ handler: ((URL) -> Void)?) {
        openLinkHandler = handler
    }

    func setChatStatusHandler(_ handler: (@MainActor (AIChatStatusValue) -> Void)?) {
        chatStatusHandler = handler
    }

    @MainActor
    func setAIChatInputBoxHandler(_ inputBoxHandler: (any AIChatInputBoxHandling)?) {
        self.inputBoxHandler = inputBoxHandler
        self.inputBoxHandler?.isTermsOfServiceShownOnPage = isTermsOfServiceShownOnPage
        self.inputBoxHandler?.isAIChatPromoVisible = isAIChatPromoVisible
        if let aiChatStatusOnPage {
            self.inputBoxHandler?.aiChatStatus = aiChatStatusOnPage
        }
    }

    func setMetricReportingHandler(_ metricHandler: (any AIChatMetricReportingHandling)?) {
        self.metricReportingHandler = metricHandler
    }

    func setPageContextProvider(_ provider: PageContextAsyncProvider?) {
        self.pageContextProvider = provider
    }

    func setContextualModePixelHandler(_ pixelHandler: AIChatContextualModePixelFiring) {
        self.contextualModePixelHandler = pixelHandler
    }

    func setSyncStatusChangedHandler(_ handler: ((AIChatSyncHandler.SyncStatus) -> Void)?) {
        self.syncStatusChangedHandler = handler
    }

    // Workaround for WKWebView: see https://app.asana.com/1/137249556945/task/1211361207345641/comment/1211365575147531?focus=true
    func openKeyboard(params: Any, message: UserScriptMessage, webView: WKWebView?) async -> Encodable? {
        guard let paramsDict = params as? [String: Any] else {
            Logger.aiChat.error("Invalid params format for openKeyboard")
            return OpenKeyboardResponse(success: false, error: "Invalid parameters format")
        }
        guard let cssSelector = paramsDict["selector"] as? String, !cssSelector.isEmpty else {
            Logger.aiChat.error("Missing or empty CSS selector for openKeyboard")
            return OpenKeyboardResponse(success: false, error: "Missing or empty CSS selector")
        }

        guard let webView = webView else {
            Logger.aiChat.error("WebView not available for openKeyboard")
            return OpenKeyboardResponse(success: false, error: "WebView not available")
        }

        return await focusElement(matching: cssSelector, in: webView)
    }

    /// The selector is passed as a script argument, never interpolated into the source, so page-supplied text cannot run as code.
    @MainActor
    private func focusElement(matching selector: String, in webView: WKWebView) async -> OpenKeyboardResponse {
        let javascript = """
        try {
            document.querySelector(selector)?.focus?.();
            return true;
        } catch (error) {
            console.error('Error focusing element:', error);
            return false;
        }
        """

        do {
            _ = try await webView.callAsyncJavaScript(javascript, arguments: ["selector": selector], in: nil, contentWorld: .page)
            return OpenKeyboardResponse(success: true)
        } catch {
            Logger.aiChat.error("Failed to execute openKeyboard JavaScript: \(error.localizedDescription)")
            return OpenKeyboardResponse(success: false, error: "JavaScript execution failed")
        }
    }

    func editPrompt(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard featureFlagger.isFeatureOn(.nativeAIPromptEditing) else {
            return EditPromptReply.cancelled
        }
        guard let request: EditPromptRequest = DecodableHelper.decode(from: params) else {
            Logger.aiChat.error("editPrompt: invalid params")
            return EditPromptReply.cancelled
        }
        guard let inputBoxHandler else { return EditPromptReply.cancelled }
        return await inputBoxHandler.editPrompt(request)
    }

    @MainActor
    func cancelEdit(params: Any, message: UserScriptMessage) async -> Encodable? {
        inputBoxHandler?.cancelEdit()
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

    // MARK: - Voice Session

    @MainActor
    func voiceSessionStarted(params: Any, message: UserScriptMessage) async -> Encodable? {
        // `object` carries the source webView so listeners can route per-tab (matches macOS).
        NotificationCenter.default.post(name: .aiChatVoiceSessionStarted, object: message.messageWebView)
        let inCurrentChat = isVoiceRequestedInCurrentChat
        isVoiceRequestedInCurrentChat = false
        pixelFiring?.fire(Pixel.Event.voiceSessionStarted,
                          options: .parameters([PixelParameters.inCurrentChat: inCurrentChat ? "true" : "false"]))
        return nil
    }

    @MainActor
    func voiceSessionEnded(params: Any, message: UserScriptMessage) async -> Encodable? {
        NotificationCenter.default.post(name: .aiChatVoiceSessionEnded, object: message.messageWebView)
        return nil
    }

    @MainActor
    func voiceModeOpened(params: Any, message: UserScriptMessage) async -> Encodable? {
        var userInfo: [String: Any] = [:]
        if let backgroundColor = (params as? [String: Any])?[AIChatNotificationUserInfoKey.voiceModeBackgroundColor] as? String {
            userInfo[AIChatNotificationUserInfoKey.voiceModeBackgroundColor] = backgroundColor
        }
        NotificationCenter.default.post(name: .aiChatVoiceModeOpened, object: message.messageWebView, userInfo: userInfo)
        return nil
    }

    @MainActor
    func voiceModeClosed(params: Any, message: UserScriptMessage) async -> Encodable? {
        isVoiceRequestedInCurrentChat = false
        NotificationCenter.default.post(name: .aiChatVoiceModeClosed, object: message.messageWebView)
        return nil
    }

    @MainActor var isVoiceRequestedInCurrentChat = false

    /// Only the bound tab's script has an input box handler, so a background tab's update is dropped
    /// until the page resends it.
    @MainActor
    func voiceInChatAvailability(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard let availability = AIChatVoiceInChatAvailability(params: params) else {
            Logger.aiChat.debug("Ignoring malformed voiceInChatAvailability")
            return nil
        }
        inputBoxHandler?.voiceInChatAvailability = availability
        return nil
    }

    // MARK: - Image Generation Chat

    @MainActor
    func newImageGenerationChatStarted(params: Any, message: UserScriptMessage) async -> Encodable? {
        NotificationCenter.default.post(name: .aiChatNewImageGenerationChatStarted, object: message.messageWebView)
        return nil
    }

    // MARK: - Model Picker

    @MainActor
    func showModelPicker(params: Any, message: UserScriptMessage) async -> Encodable? {
        NotificationCenter.default.post(name: .aiChatShowModelPicker, object: message.messageWebView)
        return nil
    }
    
    @MainActor
    func showReasoningPicker(params: Any, message: UserScriptMessage) async -> Encodable? {
        NotificationCenter.default.post(name: .aiChatShowReasoningPicker, object: message.messageWebView)
        return nil
    }

    @MainActor
    func openFilePicker(params: Any, message: UserScriptMessage) async -> Encodable? {
        NotificationCenter.default.post(name: .aiChatOpenFilePicker, object: message.messageWebView)
        return nil
    }

    // MARK: - Recovery-Card Submit Block

    @MainActor
    func disableChatInput(params: Any, message: UserScriptMessage) async -> Encodable? {
        inputBoxHandler?.isSubmitBlockedByRecoveryCard = true
        return nil
    }

    @MainActor
    func enableChatInput(params: Any, message: UserScriptMessage) async -> Encodable? {
        inputBoxHandler?.isSubmitBlockedByRecoveryCard = false
        return nil
    }

    // MARK: - Promo Visibility

    private struct PromoVisibility: Decodable {
        let visible: Bool
    }

    /// Only the full-tab input shows new chat hints, so the contextual sheet's page is ignored.
    @MainActor
    func aiChatPromoVisibility(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard displayMode == .fullTab else { return nil }
        guard let visibility: PromoVisibility = DecodableHelper.decode(from: params) else {
            Logger.aiChat.debug("[NewChatHints] aiChatPromoVisibility ignored: unreadable params")
            return nil
        }
        Logger.aiChat.debug("[NewChatHints] aiChatPromoVisibility visible=\(visibility.visible, privacy: .public)")
        isAIChatPromoVisible = visibility.visible
        return nil
    }

    @MainActor
    func focusChatInput(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard isNativeChatInputAvailable else { return nil }
        focusChatInputHandler?()
        return nil
    }

    // MARK: - Bonus offer

    func setBonusRecordChangedHandler(_ handler: (@MainActor (AIChatBonusRecordPayload) -> Void)?) {
        self.bonusRecordChangedHandler = handler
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

    private func setUpBonusRecordObserver() {
        // Already delivered on the main queue, so the push runs right away and keeps the order of the changes.
        bonusHandler.recordPayloadPublisher
            .sink { [weak self] payload in
                MainActor.assumeIsolated {
                    guard let self, self.isBonusOfferEnabled else { return }
                    self.bonusRecordChangedHandler?(payload)
                }
            }
            .store(in: &cancellables)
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
            note: "Dropped: aiChatLimitExtensionPromo is off"
        )
    }

    // MARK: - Sync

    private func setUpSyncStatusObserver() {
        syncHandler.authStatePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleSyncStatusChanged()
            }
            .store(in: &cancellables)
    }

    private func handleSyncStatusChanged() {
        guard let syncStatusChangedHandler else { return }
        do {
            let status = try syncHandler.getSyncStatus(featureAvailable: featureFlagger.isFeatureOn(.aiChatSync))
            syncStatusChangedHandler(status)
        } catch {
            return
        }
    }

    func getSyncStatus(params: Any, message: UserScriptMessage) -> Encodable? {
        do {
            return AIChatPayloadResponse(payload: try syncHandler.getSyncStatus(featureAvailable: featureFlagger.isFeatureOn(.aiChatSync)))
        } catch {
            return AIChatErrorResponse(reason: "internal error")
        }
    }

    @MainActor func getScopedSyncAuthToken(params: Any, message: UserScriptMessage) async -> Encodable? {
        guard featureFlagger.isFeatureOn(.aiChatSync) else {
            return AIChatErrorResponse(reason: "sync unavailable")
        }

        do {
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

            fireSyncDailyAndCountPixel(.aiChatSyncScopedSyncTokenError, withAdditionalParameters: ["reason": reason])
            return AIChatErrorResponse(reason: reason)
        }
    }

    func encryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable? {
        guard featureFlagger.isFeatureOn(.aiChatSync) else {
            return AIChatErrorResponse(reason: "sync unavailable")
        }

        guard syncHandler.isSyncTurnedOn() else {
            return AIChatErrorResponse(reason: "sync off")
        }

        guard let dict = params as? [String: Any], let data = dict["data"] as? String else {
            Task { @MainActor [weak self] in
                self?.fireSyncDailyAndCountPixel(.aiChatSyncEncryptionError, withAdditionalParameters: ["reason": "invalid parameters"])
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
                self?.fireSyncDailyAndCountPixel(.aiChatSyncEncryptionError, withAdditionalParameters: ["reason": reason])
            }
            return AIChatErrorResponse(reason: reason)
        }
    }

    func decryptWithSyncMasterKey(params: Any, message: UserScriptMessage) -> Encodable? {
        guard featureFlagger.isFeatureOn(.aiChatSync) else {
            return AIChatErrorResponse(reason: "sync unavailable")
        }

        guard syncHandler.isSyncTurnedOn() else {
            return AIChatErrorResponse(reason: "sync off")
        }

        guard let dict = params as? [String: Any], let data = dict["data"] as? String else {
            Task { @MainActor [weak self] in
                self?.fireSyncDailyAndCountPixel(.aiChatSyncDecryptionError, withAdditionalParameters: ["reason": "invalid parameters"])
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
                self?.fireSyncDailyAndCountPixel(.aiChatSyncDecryptionError, withAdditionalParameters: ["reason": reason])
            }
            return AIChatErrorResponse(reason: "internal error")
        }
    }

    public func sendToSyncSettings(params: Any, message: UserScriptMessage) -> Encodable? {
        return AIChatOKResponse()
    }

    public func sendToSetupSync(params: Any, message: UserScriptMessage) -> Encodable? {
        return AIChatOKResponse()
    }

    func setAIChatHistoryEnabled(params: Any, message: UserScriptMessage) -> Encodable? {
        guard let dict = params as? [String: Any],
              let enabled = dict["enabled"] as? Bool else {
            Task { @MainActor [weak self] in
                self?.fireSyncDailyAndCountPixel(.aiChatSyncHistoryEnabledError, withAdditionalParameters: ["reason": "invalid parameters"])
            }
            return AIChatErrorResponse(reason: "invalid parameters")
        }

        syncHandler.setAIChatHistoryEnabled(enabled)
        return nil
    }

    @MainActor
    private func fireSyncAiChatActiveDailyIfNeeded() {
        PixelKit.fire(Pixel.Event.syncAiChatActiveDaily, frequency: .legacyDailyNoSuffix)
    }

    @MainActor
    private func fireSyncDailyAndCountPixel(_ pixel: Pixel.Event,
                                            withAdditionalParameters params: [String: String]) {
        PixelKit.fire(pixel, frequency: .dailyAndCount, options: .parameters(params))
    }
}
// swiftlint:enable inclusive_language

extension AIChatUserScriptHandler {

    struct OpenLink: Codable, Equatable {
        let url: String
    }
}
