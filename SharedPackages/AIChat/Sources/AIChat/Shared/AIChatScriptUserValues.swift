//
//  AIChatScriptUserValues.swift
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

import Foundation
import FoundationExtensions

/// Indicates whether the Duck.ai conversion pixel is being fired by a new or returning install.
///
/// `unknown` is reported on platforms/build channels that cannot determine this — e.g. macOS
/// App Store builds, which have no reliable reinstall signal — so it isn't conflated with `new`.
public enum AIChatInstallType: String, Codable {
    case new
    case returning
    case unknown
}

public struct AIChatNativeHandoffData: Codable {
    public let isAIChatHandoffEnabled: Bool
    public let platform: String
    public let aiChatPayload: AIChatPayload?

    enum CodingKeys: String, CodingKey {
        case isAIChatHandoffEnabled
        case platform
        case aiChatPayload
    }

    init(isAIChatHandoffEnabled: Bool, platform: String, aiChatPayload: [String: Any]?) {
        self.isAIChatHandoffEnabled = isAIChatHandoffEnabled
        self.platform = platform
        self.aiChatPayload = aiChatPayload
    }

    public static func defaultValuesWithPayload(_ payload: AIChatPayload?) -> AIChatNativeHandoffData {
        AIChatNativeHandoffData(isAIChatHandoffEnabled: true,
                                platform: Platform.name,
                                aiChatPayload: payload)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isAIChatHandoffEnabled = try container.decode(Bool.self, forKey: .isAIChatHandoffEnabled)
        platform = try container.decode(String.self, forKey: .platform)

        if let aiChatPayloadData = try? container.decodeIfPresent(Data.self, forKey: .aiChatPayload) {
            aiChatPayload = try JSONSerialization.jsonObject(with: aiChatPayloadData, options: []) as? AIChatPayload
        } else {
            aiChatPayload = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isAIChatHandoffEnabled, forKey: .isAIChatHandoffEnabled)
        try container.encode(platform, forKey: .platform)

        if let aiChatPayload = aiChatPayload,
           let data = try? JSONSerialization.data(withJSONObject: aiChatPayload, options: []),
           let jsonString = String(data: data, encoding: .utf8) {
            try container.encode(jsonString, forKey: .aiChatPayload)
        } else {
            try container.encodeNil(forKey: .aiChatPayload)
        }
    }
}

/// Native-owned attachment caps for the duck.ai web app, keyed by type; an absent entry means no limit.
public struct AIChatNativeAttachmentLimits: Codable, Equatable {
    public struct TabLimits: Codable, Equatable {
        /// Max open tabs attachable to one prompt; omit the entry for "no limit" (0/negative aren't sentinels).
        public let maxAttached: Int

        public init(maxAttached: Int) {
            self.maxAttached = maxAttached
        }
    }

    /// Cap on tabs attached via the sidebar picker; nil = no tab limit (kill switch off).
    public let tabs: TabLimits?

    public init(tabs: TabLimits?) {
        self.tabs = tabs
    }
}

public struct AIChatNativeConfigValues: Codable {
    public let isAIChatHandoffEnabled: Bool
    public let platform: String
    public let supportsClosingAIChat: Bool
    public let supportsOpeningSettings: Bool
    public let supportsNativePrompt: Bool
    public let supportsNativeChatInput: Bool
    /// `true` when native wants `responseState` updates even while Duck.ai keeps its own web input.
    public var supportsResponseStateReporting = false
    /// `true` when native shows its own chat list for the full-tab chat, so Duck.ai can leave its list out.
    /// Despite the name, iPhone sends it too: iPhone Duo's inner screen is wide enough for Duck.ai to show its list.
    public var supportsiPadNativeChatList = false
    /// `true` when native has taken Customize Responses out of its input, so Duck.ai shows it as a row in
    /// Duck.ai Settings. `nil` omits the key, which keeps today's behaviour.
    public var supportsCustomizeResponsesInSettings: Bool?
    /// `true` when native accepts the `browserToolsAnswerCompleted` and `browserToolsAnswerRated` metrics.
    /// Older apps don't decode them and log an error, so Duck.ai sends them only when this is set.
    public var supportsBrowserToolsAnswerMetrics = false
    /// `true` when native's chat input continues the open chat by voice: Duck.ai then sends
    /// `voiceInChatAvailability` and accepts `startVoiceSession` with `inCurrentChat`.
    public var supportsVoiceInChat = false
    public var supportsAskAboutPage = false
    /// `true` when native applies the user's "Default AI Model" setting to new chats, so Duck.ai shows that setting.
    public var supportsDefaultModelSetting = false
    public let supportsURLChatIDRestoration: Bool
    public let supportsFullChatRestoration: Bool
    public let supportsPageContext: Bool
    public let supportsStandaloneMigration: Bool
    public let supportsAIChatFullMode: Bool
    public let supportsAIChatContextualMode: Bool
    public let appVersion: String
    public let supportsHomePageEntryPoint: Bool
    public let supportsOpenAIChatLink: Bool
    public let supportsAIChatSync: Bool
    public let supportsMultipleContexts: Bool
    public let supportsTabPicker: Bool
    public let supportsNativeStorage: Bool
    public let supportsNativePromptEditing: Bool
    /// `true` when the native input can handle the Duck.ai promo card CTAs (model/reasoning/attachment
    /// pickers), so the FE re-enables the promo cards for native-input users.
    public let supportsPromoCards: Bool
    /// `true` when the native side supplies page-type signals so the duck.ai web app can render
    /// page-tailored suggested prompts ("suggestions").
    public let supportsSuggestions: Bool
    /// `true` when the native app renders the usage-limit messages itself, so the FE suppresses
    /// its own usage banner.
    public let supportsNativeUsageWarnings: Bool
    /// `true` when the native app handles the "voice chat start failed" remediation UI
    /// (e.g. surfaces the OS microphone-disabled prompt). When this is `true` the FE
    /// must suppress its own in-page tooltip and post `voiceChatStartFailed` to native
    /// after `getUserMedia` rejects.
    public let supportsNativeVoicePermissionHandler: Bool
    /// `true` when the native app handles the "dictation start failed" remediation UI.
    /// Mirrors `supportsNativeVoicePermissionHandler` but for the dictation flow: when this
    /// is `true` the FE must suppress its own in-page tooltip and post `dictationStartFailed`
    /// to native after `getUserMedia` rejects. Native surfaces the OS microphone-disabled
    /// prompt with dictation-specific copy.
    public let supportsNativeDictationPermissionHandler: Bool
    /// `true` when clearing Duck.ai data also removes the images' blob files from IndexedDB, so the FE
    /// can run its one-time sweep of blob files orphaned by older clears.
    public let supportsBlobSafeDataClearing: Bool
    /// Whether this is a new or returning (reinstall) install — `unknown` when the platform
    /// can't tell. Surfaced on the `web.conversion.duckai.prompt` pixel.
    public let installType: AIChatInstallType
    /// Bucketed age of the install (days since the ATB install date):
    /// 0 = same day, 1 = 1–7, 2 = 8–14, 3 = 15–21, 4 = 22–28, 5 = after day 28.
    public let installAge: Int
    /// Native-owned attachment caps read by the sidebar; nil (omitted) means no caps.
    public let attachmentLimits: AIChatNativeAttachmentLimits?
    /// `true` when native exposes the browser tools bridge, so Duck.ai may open an MCP session
    /// and discover tools. The front end must not open a session when this is false — it also
    /// serves as version-skew protection against builds that predate the bridge.
    public let supportsBrowserTools: Bool

    /// `true` when native owns how often the file-upload privacy disclosure is shown, so the web
    /// app asks before displaying it. Absent on builds that predate the handler.
    public let supportsAttachmentPrivacyDisplay: Bool
    /// `true` when the duckduckgo.com homepage may request the user's chats via `getAIChats`.
    public let supportsHomePageChatSuggestions: Bool
    /// `true` when native supports the Bonus offer messages, so Duck.ai
    /// shows the limit extension offer. Gated by the bonus offer feature flag.
    public let supportsBonusOffer: Bool
    /// `true` when native's own readers of stored chats (chat history, suggestions, export) accept the
    /// canonical chat format, so the web app may write canonical chats to native storage. Absent on
    /// builds that predate it, which must keep receiving the legacy format.
    public let supportsCanonicalChatFormat: Bool
    /// What the local model can do on this device. Left out when the local-models flag is off,
    /// which Duck.ai treats as unsupported.
    public var localModel: AIChatLocalModelConfig?
    /// Browser tools Duck.ai may call through `executeClientTool`. Omitted outside a Duck.ai chat,
    /// in Fire, and when no tool is enabled.
    public var clientTools: ClientToolsConfiguration?
    /// Modes Duck.ai offers under "Add Screenshot" and passes to `captureScreenshot`, in menu order.
    /// Omitted when the platform can't capture, which hides the menu item.
    public var screenshotModes: [String]?
    /// `true` when native answers `skills/list` and `userSkills/list` and offers `loadUserSkill`, so the sidebar takes its
    /// chips from native skills. Omitted outside a Duck.ai chat, in Fire and when the sidebar-skills flag is off.
    public var supportsSkills: Bool?

    public static var defaultValues: AIChatNativeConfigValues {
#if os(iOS)
        return AIChatNativeConfigValues(isAIChatHandoffEnabled: true,
                                        supportsClosingAIChat: true,
                                        supportsOpeningSettings: true,
                                        supportsNativePrompt: false,
                                        supportsStandaloneMigration: false,
                                        supportsNativeChatInput: false,
                                        supportsURLChatIDRestoration: true,
                                        supportsFullChatRestoration: true,
                                        supportsPageContext: false,
                                        supportsAIChatFullMode: false,
                                        supportsAIChatContextualMode: false,
                                        appVersion: "",
                                        supportsHomePageEntryPoint: true,
                                        supportsOpenAIChatLink: true,
                                        supportsAIChatSync: false,
                                        supportsMultipleContexts: false,
                                        supportsNativeStorage: false,
                                        supportsNativeVoicePermissionHandler: false,
                                        supportsNativeDictationPermissionHandler: false)
#endif

#if os(macOS)
        return AIChatNativeConfigValues(isAIChatHandoffEnabled: false,
                                        supportsClosingAIChat: true,
                                        supportsOpeningSettings: true,
                                        supportsNativePrompt: true,
                                        supportsStandaloneMigration: false,
                                        supportsNativeChatInput: false,
                                        supportsURLChatIDRestoration: false,
                                        supportsFullChatRestoration: false,
                                        supportsPageContext: false,
                                        supportsAIChatFullMode: false,
                                        supportsAIChatContextualMode: false,
                                        appVersion: "",
                                        supportsHomePageEntryPoint: true,
                                        supportsOpenAIChatLink: true,
                                        supportsAIChatSync: false,
                                        supportsMultipleContexts: false,
                                        supportsNativeStorage: false,
                                        supportsNativeVoicePermissionHandler: true,
                                        supportsNativeDictationPermissionHandler: true)
#endif
    }

    public init(isAIChatHandoffEnabled: Bool,
                supportsClosingAIChat: Bool,
                supportsOpeningSettings: Bool,
                supportsNativePrompt: Bool,
                supportsStandaloneMigration: Bool,
                supportsNativeChatInput: Bool,
                supportsURLChatIDRestoration: Bool,
                supportsFullChatRestoration: Bool,
                supportsPageContext: Bool,
                supportsAIChatFullMode: Bool,
                supportsAIChatContextualMode: Bool,
                appVersion: String,
                supportsHomePageEntryPoint: Bool = true,
                supportsOpenAIChatLink: Bool = true,
                supportsAIChatSync: Bool,
                supportsMultipleContexts: Bool = false,
                supportsTabPicker: Bool = false,
                supportsNativeStorage: Bool = false,
                supportsNativePromptEditing: Bool = false,
                supportsPromoCards: Bool = false,
                supportsSuggestions: Bool = false,
                supportsNativeUsageWarnings: Bool = false,
                supportsNativeVoicePermissionHandler: Bool = false,
                supportsNativeDictationPermissionHandler: Bool = false,
                supportsBlobSafeDataClearing: Bool = false,
                installType: AIChatInstallType = .new,
                installAge: Int = 0,
                attachmentLimits: AIChatNativeAttachmentLimits? = nil,
                supportsBrowserTools: Bool = false,
                supportsAttachmentPrivacyDisplay: Bool = false,
                supportsHomePageChatSuggestions: Bool = false,
                supportsBonusOffer: Bool = false,
                supportsCanonicalChatFormat: Bool = false,
                localModel: AIChatLocalModelConfig? = nil) {
        self.isAIChatHandoffEnabled = isAIChatHandoffEnabled
        self.platform = Platform.name
        self.supportsClosingAIChat = supportsClosingAIChat
        self.supportsOpeningSettings = supportsOpeningSettings
        self.supportsNativePrompt = supportsNativePrompt
        self.supportsNativeChatInput = supportsNativeChatInput
        self.supportsURLChatIDRestoration = supportsURLChatIDRestoration
        self.supportsFullChatRestoration = supportsFullChatRestoration
        self.supportsPageContext = supportsPageContext
        self.supportsStandaloneMigration = supportsStandaloneMigration
        self.supportsAIChatFullMode = supportsAIChatFullMode
        self.supportsAIChatContextualMode = supportsAIChatContextualMode
        self.appVersion = appVersion
        self.supportsHomePageEntryPoint = supportsHomePageEntryPoint
        self.supportsOpenAIChatLink = supportsOpenAIChatLink
        self.supportsAIChatSync = supportsAIChatSync
        self.supportsMultipleContexts = supportsMultipleContexts
        self.supportsTabPicker = supportsTabPicker
        self.supportsNativeStorage = supportsNativeStorage
        self.supportsNativePromptEditing = supportsNativePromptEditing
        self.supportsPromoCards = supportsPromoCards
        self.supportsSuggestions = supportsSuggestions
        self.supportsNativeUsageWarnings = supportsNativeUsageWarnings
        self.supportsNativeVoicePermissionHandler = supportsNativeVoicePermissionHandler
        self.supportsNativeDictationPermissionHandler = supportsNativeDictationPermissionHandler
        self.supportsBlobSafeDataClearing = supportsBlobSafeDataClearing
        self.installType = installType
        self.installAge = installAge
        self.attachmentLimits = attachmentLimits
        self.supportsBrowserTools = supportsBrowserTools
        self.supportsAttachmentPrivacyDisplay = supportsAttachmentPrivacyDisplay
        self.supportsHomePageChatSuggestions = supportsHomePageChatSuggestions
        self.supportsBonusOffer = supportsBonusOffer
        self.supportsCanonicalChatFormat = supportsCanonicalChatFormat
        self.localModel = localModel
    }

    /// Buckets the days between the install date and `now` into the values expected by the
    /// `web.conversion.duckai.prompt` pixel. A `nil` install date (ATB round-trip not yet
    /// completed on a fresh install) maps to `0` (same day), as do future/negative dates.
    public static func installAgeBucket(installDate: Date?, now: Date = Date()) -> Int {
        guard let installDate else { return 0 }
        let days = Calendar.current.numberOfDaysBetween(
            Calendar.current.startOfDay(for: installDate),
            and: Calendar.current.startOfDay(for: now)) ?? 0
        switch days {
        case ..<1: return 0
        case 1...7: return 1
        case 8...14: return 2
        case 15...21: return 3
        case 22...28: return 4
        default: return 5
        }
    }
}

/// Payload form for the prompt's `pageContext` field. The duck.ai web app accepts either a
/// single `AIChatPageContextData` (the sidebar's current-page case) or an array (the
/// omnibar's multi-tab case) at the same JSON key — this enum encodes/decodes both shapes
/// without a discriminator on the wire.
///
/// Per the discriminator in the tech design: each element's `tabId` discriminates
/// tab-picker contexts (non-nil) from the current sidebar page (nil).
public enum AIChatPageContextPayload: Codable, Equatable {
    case single(AIChatPageContextData)
    case multiple([AIChatPageContextData])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        // Decode array first — a JSON object would fail array decoding cleanly, and we want
        // to disambiguate without relying on Swift's behavior of partially decoding objects.
        if let array = try? container.decode([AIChatPageContextData].self) {
            self = .multiple(array)
        } else {
            let single = try container.decode(AIChatPageContextData.self)
            self = .single(single)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .single(let value):
            try container.encode(value)
        case .multiple(let values):
            try container.encode(values)
        }
    }
}

public struct AIChatNativePrompt: Codable, Equatable {
    /// Mode value for image generation prompts.
    public static let imageGenerationMode = "image-generation"
    /// Mode value for voice-chat prompts. Duck.ai routes to the voice flow purely from this
    /// mode in the handoff payload — no `?mode=voice` URL parameter is required.
    public static let voiceMode = "voice-mode"

    public let platform: String
    public let tool: Tool?
    public let pageContext: AIChatPageContextPayload?

    /// Text selections attached to this prompt, sent alongside `pageContext` rather than folded into it.
    public let selections: [AIChatSelectionContextData]?

    /// `true` only for a prompt the user sent by tapping Ask in a native input, with the Terms of Service
    /// accepted. `nil` omits the key, which is how a build without native Terms of Service reads to the FE.
    public let termsAccepted: Bool?

    public enum Tool: Equatable {
        case query(Query)
        case summary(TextSummary)
        case translation(Translation)

    }

    public struct NativePromptImage: Codable, Equatable {
        public let data: String
        public let format: String

        public init(data: String, format: String) {
            self.data = data
            self.format = format
        }
    }

    public struct NativePromptFile: Codable, Equatable {
        public let data: String
        public let fileName: String
        public let mimeType: String

        public init(data: String, fileName: String, mimeType: String) {
            self.data = data
            self.fileName = fileName
            self.mimeType = mimeType
        }
    }

    public struct NativePromptPastedText: Codable, Equatable {
        public let content: String

        public init(content: String) {
            self.content = content
        }
    }

    public struct Query: Codable, Equatable {
        public static let tool = "query"

        public let prompt: String
        public let autoSubmit: Bool
        public let toolChoice: [String]?
        public let attachments: AIChatPromptAttachments
        public let modelId: String?
        public let mode: String?
        public let reasoningEffort: AIChatReasoningEffort?
        /// Set when the prompt came from a native control for a task the local model can run, such as
        /// the summarize chip, so Duck.ai can route it the way it routes its own chip.
        public let localTask: AIChatLocalModelTask?
        /// The native suggestion chip the prompt came from, such as `key-takeaways`. Duck.ai decides which
        /// chips run on the local model and with which prompt.
        public let suggestionId: String?

        public var images: [NativePromptImage]? { attachments.images }
        public var files: [NativePromptFile]? { attachments.files }

        private enum CodingKeys: String, CodingKey {
            case prompt
            case autoSubmit
            case toolChoice
            case modelId
            case mode
            case reasoningEffort
            case localTask
            case suggestionId
        }

        public init(
            prompt: String,
            autoSubmit: Bool,
            toolChoice: [String]?,
            attachments: AIChatPromptAttachments,
            modelId: String?,
            mode: String?,
            reasoningEffort: AIChatReasoningEffort?,
            localTask: AIChatLocalModelTask? = nil,
            suggestionId: String? = nil
        ) {
            self.prompt = prompt
            self.autoSubmit = autoSubmit
            self.toolChoice = toolChoice
            self.attachments = attachments
            self.modelId = modelId
            self.mode = mode
            self.reasoningEffort = reasoningEffort
            self.localTask = localTask
            self.suggestionId = suggestionId
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            prompt = try container.decode(String.self, forKey: .prompt)
            autoSubmit = try container.decode(Bool.self, forKey: .autoSubmit)
            toolChoice = try container.decodeIfPresent([String].self, forKey: .toolChoice)
            attachments = try AIChatPromptAttachments(from: decoder)
            modelId = try container.decodeIfPresent(String.self, forKey: .modelId)
            mode = try container.decodeIfPresent(String.self, forKey: .mode)
            let rawReasoningEffort = try container.decodeIfPresent(String.self, forKey: .reasoningEffort)
            reasoningEffort = rawReasoningEffort.flatMap(AIChatReasoningEffort.init(rawValue:))
            localTask = try container.decodeIfPresent(AIChatLocalModelTask.self, forKey: .localTask)
            suggestionId = try container.decodeIfPresent(String.self, forKey: .suggestionId)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(prompt, forKey: .prompt)
            try container.encode(autoSubmit, forKey: .autoSubmit)
            try container.encodeIfPresent(toolChoice, forKey: .toolChoice)
            try attachments.encode(to: encoder)
            try container.encodeIfPresent(modelId, forKey: .modelId)
            try container.encodeIfPresent(mode, forKey: .mode)
            try container.encodeIfPresent(reasoningEffort, forKey: .reasoningEffort)
            try container.encodeIfPresent(localTask, forKey: .localTask)
            try container.encodeIfPresent(suggestionId, forKey: .suggestionId)
        }
    }

    public struct TextSummary: Codable, Equatable {
        public static let tool = "summary"

        public let text: String
        public let sourceURL: String?
        public let sourceTitle: String?
    }

    public struct Translation: Codable, Equatable {
        public static let tool = "translation"

        public let text: String
        public let sourceURL: String?
        public let sourceTitle: String?
        public let sourceTLD: String?
        public let sourceLanguage: String?
        public let targetLanguage: String

        private enum CodingKeys: String, CodingKey {
            case text, sourceURL, sourceTitle, sourceTLD, sourceLanguage, targetLanguage
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(text, forKey: .text)
            try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
            try container.encodeIfPresent(sourceTitle, forKey: .sourceTitle)
            if let sourceTLD {
                try container.encodeIfPresent(sourceTLD, forKey: .sourceTLD)
            } else {
                // sourceTLD requires to be passed explicitly as nil if lacks value
                try container.encodeNil(forKey: .sourceTLD)
            }
            if let sourceLanguage {
                try container.encodeIfPresent(sourceLanguage, forKey: .sourceLanguage)
            } else {
                // sourceLanguage requires to be passed explicitly as nil if lacks value
                try container.encodeNil(forKey: .sourceLanguage)
            }
            try container.encode(targetLanguage, forKey: .targetLanguage)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case platform
        case tool
        case query
        case summary
        case translation
        case pageContext
        case selections
        case termsAccepted
    }

    public init(platform: String,
                tool: Tool?,
                pageContext: AIChatPageContextPayload? = nil,
                selections: [AIChatSelectionContextData]? = nil,
                termsAccepted: Bool? = nil) {
        self.platform = platform
        self.tool = tool
        self.pageContext = pageContext
        self.selections = selections
        self.termsAccepted = termsAccepted
    }

    /// The same prompt carrying `termsAccepted`.
    public func withTermsAccepted(_ termsAccepted: Bool?) -> AIChatNativePrompt {
        AIChatNativePrompt(platform: platform,
                           tool: tool,
                           pageContext: pageContext,
                           selections: selections,
                           termsAccepted: termsAccepted)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        platform = try container.decode(String.self, forKey: .platform)

        let toolString = try container.decodeIfPresent(String.self, forKey: .tool)

        switch toolString {
        case Query.tool:
            let query = try container.decode(Query.self, forKey: .query)
            tool = .query(query)
        case TextSummary.tool:
            let summary = try container.decode(TextSummary.self, forKey: .summary)
            tool = .summary(summary)
        case Translation.tool:
            let translation = try container.decode(Translation.self, forKey: .translation)
            tool = .translation(translation)
        default:
            tool = nil
        }

        pageContext = try container.decodeIfPresent(AIChatPageContextPayload.self, forKey: .pageContext)
        selections = try container.decodeIfPresent([AIChatSelectionContextData].self, forKey: .selections)
        termsAccepted = try container.decodeIfPresent(Bool.self, forKey: .termsAccepted)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(platform, forKey: .platform)

        switch tool {
        case .query(let query):
            try container.encode(Query.tool, forKey: .tool)
            try container.encode(query, forKey: .query)
        case .summary(let summary):
            try container.encode(TextSummary.tool, forKey: .tool)
            try container.encode(summary, forKey: .summary)
        case .translation(let translation):
            try container.encode(Translation.tool, forKey: .tool)
            try container.encode(translation, forKey: .translation)
        case .none:
            try container.encodeNil(forKey: .tool)
        }

        try container.encodeIfPresent(pageContext, forKey: .pageContext)
        try container.encodeIfPresent(selections, forKey: .selections)
        try container.encodeIfPresent(termsAccepted, forKey: .termsAccepted)
    }

    public static let summarizePageSuggestionId = "summarize-page"

    public static func queryPrompt(_ prompt: String, autoSubmit: Bool, toolChoice: [String]? = nil, attachments: AIChatPromptAttachments = .none, modelId: String? = nil, pageContext: AIChatPageContextPayload? = nil, selections: [AIChatSelectionContextData]? = nil, mode: String? = nil, reasoningEffort: AIChatReasoningEffort? = nil, suggestionId: String? = nil) -> AIChatNativePrompt {
        // Duck.ai builds that don't read `suggestionId` would run any `summarize` prompt as a plain page summary.
        let localTask: AIChatLocalModelTask? = suggestionId == summarizePageSuggestionId ? .summarize : nil
        return AIChatNativePrompt(platform: Platform.name, tool: .query(.init(prompt: prompt, autoSubmit: autoSubmit, toolChoice: toolChoice, attachments: attachments, modelId: modelId, mode: mode, reasoningEffort: reasoningEffort, localTask: localTask, suggestionId: suggestionId)), pageContext: pageContext, selections: selections)
    }

    public static func summaryPrompt(_ text: String, url: URL?, title: String?) -> AIChatNativePrompt {
        AIChatNativePrompt(platform: Platform.name, tool: .summary(.init(text: text, sourceURL: url?.absoluteString, sourceTitle: title)))
    }

    public static func translationPrompt(_ text: String, url: URL?, title: String?, sourceTLD: String?, sourceLanguage: String?, targetLanguage: String) -> AIChatNativePrompt {

        let translation = AIChatNativePrompt.Tool.translation(.init(text: text,
                                                                    sourceURL: url?.absoluteString,
                                                                    sourceTitle: title,
                                                                    sourceTLD: sourceTLD,
                                                                    sourceLanguage: sourceLanguage,
                                                                    targetLanguage: targetLanguage))

        return AIChatNativePrompt(platform: Platform.name, tool: translation)
      }
}

enum Platform {
#if os(iOS)
    static let name: String = "ios"
#endif

#if os(macOS)
    static let name: String = "macOS"
#endif
}

/// The `skills/list` reply: metadata for every skill Duck.ai may show, of every scope, in no particular order. The
/// bodies stay native until Duck.ai asks for one through `loadUserSkill`. The same shape as the Windows browser's.
public struct AIChatSkillsListResponse: Encodable, Equatable {

    public let skills: [Descriptor]

    public static let empty = AIChatSkillsListResponse(skills: [])

    /// Keeps the skills that have a `duckai` block and pass the publishing rules.
    public init(publishing skills: [AIChatSkill]) {
        self.skills = skills
            .filter { $0.hasPresentation && AIChatPublishedSkills.isEligible($0) }
            .map(Descriptor.init(skill:))
    }

    private init(skills: [Descriptor]) {
        self.skills = skills
    }

    /// Empty lists and false flags are omitted: Duck.ai's defaults say the same, and every skill pays for them.
    public struct Descriptor: Encodable, Equatable {
        public let name: String
        public let description: String?
        public let disableModelInvocation: Bool?
        public let duckai: Presentation

        init(skill: AIChatSkill) {
            name = skill.name.lowercased()
            description = skill.description
            disableModelInvocation = skill.disableModelInvocation ? true : nil
            duckai = Presentation(skill: skill)
        }
    }

    public struct Presentation: Encodable, Equatable {
        public let label: String
        public let scope: String
        public let order: Int
        public let icon: String?
        public let jsonLdType: [String]?
        public let ogType: [String]?
        public let domain: [String]?
        public let condition: String?
        public let fallbackOnly: Bool?

        init(skill: AIChatSkill) {
            label = skill.label
            scope = skill.scope.rawValue
            order = skill.order
            icon = skill.icon
            jsonLdType = skill.jsonLdType.isEmpty ? nil : skill.jsonLdType
            ogType = skill.ogType.isEmpty ? nil : skill.ogType
            domain = skill.domain.isEmpty ? nil : skill.domain
            condition = switch skill.condition {
            case .differentLanguage: "differentLanguage"
            case .unrecognized(let raw): raw
            case nil: nil
            }
            fallbackOnly = skill.fallbackOnly ? true : nil
        }
    }
}

/// The `userSkills/list` reply: the user's own skills the model may choose to load.
public struct AIChatUserSkillsListResponse: Encodable, Equatable {

    public static let maxDescriptionBytes = 512

    public let skills: [Descriptor]

    public static let empty = AIChatUserSkillsListResponse(skills: [])

    /// Keeps user skills that pass the publishing rules and have a short description, which is what the model reads.
    public init(publishing skills: [AIChatSkill]) {
        self.skills = skills.compactMap { skill in
            guard skill.origin == .user, AIChatPublishedSkills.isEligible(skill),
                  let description = skill.description,
                  !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  description.utf8.count <= Self.maxDescriptionBytes else { return nil }
            return Descriptor(name: skill.name.lowercased(), description: description, disableModelInvocation: skill.disableModelInvocation)
        }
    }

    private init(skills: [Descriptor]) {
        self.skills = skills
    }

    public struct Descriptor: Encodable, Equatable {
        public let name: String
        public let description: String
        public let disableModelInvocation: Bool
    }
}
