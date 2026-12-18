//
//  NewTabPageDataModel+Omnibar.swift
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

public extension NewTabPageDataModel {

    // https://duckduckgo.github.io/content-scope-scripts/documents/New_Tab_Page.Omnibar_Widget.html

    // MARK: - omnibar_getConfig

    enum OmnibarMode: String, Codable {
        case search, ai
    }

    /// A reasoning-effort option for a reasoning-capable model, with localized display copy and
    /// per-effort availability. Replaces the old flat `supportedReasoningEffort: [String]` list.
    struct AIModelReasoningEffort: Codable, Equatable {
        /// Stable server key for this option (e.g. `"none"`, `"low"`, `"medium"`); round-tripped
        /// on `omnibar_submitChat`'s `reasoningEffort` param.
        public let id: String
        public let name: String
        public let description: String?
        /// Whether this option is selectable (`true`) or gated behind a subscription upsell (`false`).
        public let isAvailable: Bool
        /// `"subscribe"` or `"upgrade"`. Present only when `isAvailable == false`.
        public let upsell: String?
        /// Header for the gated section this effort starts; set on the first gated effort only.
        public let gatedSectionHeader: String?

        public init(id: String, name: String, description: String? = nil, isAvailable: Bool, upsell: String? = nil, gatedSectionHeader: String? = nil) {
            self.id = id
            self.name = name
            self.description = description
            self.isAvailable = isAvailable
            self.upsell = upsell
            self.gatedSectionHeader = gatedSectionHeader
        }
    }

    struct AIModelItem: Codable, Equatable {
        public let id: String
        public let name: String
        public let shortName: String
        /// Subtitle beneath the model name (the backend recommendation label), `nil` for unlabelled models.
        public let description: String?
        public let isAvailable: Bool
        public let supportsImageUpload: Bool
        public let supportedTools: [String]
        /// `nil` for a model with no tier requirement; set on every item, not just gated ones.
        public let accessTier: String?
        /// Empty when reasoning isn't supported, or when disabled natively (picker stays hidden).
        public var reasoningEfforts: [AIModelReasoningEffort]
        /// MIME types the model accepts as file attachments (e.g. `["application/pdf"]`). Empty
        /// when the model accepts no files; the web uses this to drive the file picker's `accept`
        /// and to clear attached files whose MIME isn't supported when the user switches models.
        public let supportedFileTypes: [String]
        /// For a gated (`isAvailable == false`) model, which upsell flow it leads to: `"subscribe"` or
        /// `"upgrade"`. `nil` for enabled models.
        public let upsell: String?

        public init(id: String, name: String, shortName: String, description: String? = nil, isAvailable: Bool, supportsImageUpload: Bool, supportedTools: [String] = [], accessTier: String? = nil, reasoningEfforts: [AIModelReasoningEffort] = [], supportedFileTypes: [String] = [], upsell: String? = nil) {
            self.id = id
            self.name = name
            self.shortName = shortName
            self.description = description
            self.isAvailable = isAvailable
            self.supportsImageUpload = supportsImageUpload
            self.supportedTools = supportedTools
            self.accessTier = accessTier
            self.reasoningEfforts = reasoningEfforts
            self.supportedFileTypes = supportedFileTypes
            self.upsell = upsell
        }
    }

    struct AIModelSection: Codable, Equatable {
        public let header: String?
        public let items: [AIModelItem]

        public init(header: String?, items: [AIModelItem]) {
            self.header = header
            self.items = items
        }
    }

    struct OmnibarCreateImageModelSwitch: Codable, Equatable {
        let message: String
        let secondaryText: String?
        let dismissible: Bool

        public init(message: String, secondaryText: String?, dismissible: Bool = true) {
            self.message = message
            self.secondaryText = secondaryText
            self.dismissible = dismissible
        }
    }

    struct OmnibarUsageLimits: Codable, Equatable {

        public enum Icon: String, Codable {
            case info, ring, alert
        }

        /// The ring's colour. Only read when `icon` is `.ring`.
        public enum Severity: String, Codable {
            case neutral, warning, critical
        }

        public struct Cta: Codable, Equatable {

            /// `textOnly` carries the schema's `"none"`; the case is renamed so it can't be read as
            /// `Optional.none` at a call site.
            public enum LeadingIcon: String, Codable {
                case textOnly = "none"
                case convert
            }

            public struct Alternative: Codable, Equatable {
                public let id: String
                public let name: String

                public init(id: String, name: String) {
                    self.id = id
                    self.name = name
                }
            }

            public let label: String
            public let leadingIcon: LeadingIcon
            public let primaryModelId: String?
            public let showMenu: Bool
            /// Unset: the address bar's chevron has no heading either, bar the gated one.
            public let menuHeader: String?
            public let alternatives: [Alternative]

            public init(label: String,
                        leadingIcon: LeadingIcon = .textOnly,
                        primaryModelId: String? = nil,
                        showMenu: Bool = false,
                        menuHeader: String? = nil,
                        alternatives: [Alternative] = []) {
                self.label = label
                self.leadingIcon = leadingIcon
                self.primaryModelId = primaryModelId
                self.showMenu = showMenu
                self.menuHeader = menuHeader
                self.alternatives = alternatives
            }
        }

        public let message: String
        public let secondaryText: String?
        public let dismissible: Bool
        public let icon: Icon
        public let percent: Int?
        public let severity: Severity?
        /// The allowance is spent, so the web freezes the composer and its tools.
        public let blocksPrompt: Bool
        public let cta: Cta?

        public init(message: String,
                    secondaryText: String? = nil,
                    dismissible: Bool = false,
                    icon: Icon = .info,
                    percent: Int? = nil,
                    severity: Severity? = nil,
                    blocksPrompt: Bool = false,
                    cta: Cta? = nil) {
            self.message = message
            self.secondaryText = secondaryText
            self.dismissible = dismissible
            self.icon = icon
            self.percent = percent
            self.severity = severity
            self.blocksPrompt = blocksPrompt
            self.cta = cta
        }
    }

    /// Keeps the config provider out of the subscription flow; the client owns dialogs.
    enum OmnibarUsageLimitsCtaOutcome: Equatable {
        case handled
        case requiresSubscriptionUpsell
    }

    /// Attachment limits forwarded to the web. All optional: `files`/`images` are backend-sourced; `tabs` is a hardcoded native cap, omitted when the limit is disabled (web then applies no tab limit).
    struct AttachmentLimits: Codable, Equatable {
        public struct FileLimits: Codable, Equatable {
            let maxPerConversation: Int
            let maxFileSizeMB: Int
            let maxTotalFileSizeBytes: Int
            let maxPagesPerFile: Int

            public init(maxPerConversation: Int, maxFileSizeMB: Int, maxTotalFileSizeBytes: Int, maxPagesPerFile: Int) {
                self.maxPerConversation = maxPerConversation
                self.maxFileSizeMB = maxFileSizeMB
                self.maxTotalFileSizeBytes = maxTotalFileSizeBytes
                self.maxPagesPerFile = maxPagesPerFile
            }
        }

        public struct ImageLimits: Codable, Equatable {
            let maxPerTurn: Int
            let maxPerConversation: Int
            let maxInputCharsWithAttachments: Int

            public init(maxPerTurn: Int, maxPerConversation: Int, maxInputCharsWithAttachments: Int) {
                self.maxPerTurn = maxPerTurn
                self.maxPerConversation = maxPerConversation
                self.maxInputCharsWithAttachments = maxInputCharsWithAttachments
            }
        }

        public struct TabLimits: Codable, Equatable {
            let maxAttached: Int

            public init(maxAttached: Int) {
                self.maxAttached = maxAttached
            }
        }

        let files: FileLimits?
        let images: ImageLimits?
        let tabs: TabLimits?

        public init(files: FileLimits?, images: ImageLimits?, tabs: TabLimits?) {
            self.files = files
            self.images = images
            self.tabs = tabs
        }
    }

    struct OmnibarConfig: Codable, Equatable {
        let mode: OmnibarMode
        let enableAi: Bool
        let showAiSetting: Bool?
        let showCustomizePopover: Bool?
        let enableRecentAiChats: Bool?
        let showViewAllAiChats: Bool?
        let enableAiChatTools: Bool?
        let enableImageGeneration: Bool?
        let enableWebSearch: Bool?
        /// When true, the omnibar shows the "Customize Responses" tool in the Tools menu. Selecting
        /// it sends `omnibar_openCustomizeResponses` so native opens the Customize Responses modal.
        let enableCustomizeResponses: Bool?
        /// Summary of the user's current customization (e.g. "Professional, Concise"), shown under
        /// the Customize Responses row. Omitted when responses haven't been customized.
        let customizeSubLabel: String?
        /// True once the user has customized responses; gates the row's on/off toggle.
        let hasCustomization: Bool?
        /// Whether the stored customization is currently applied; drives the toggle's checked state.
        let customizationActive: Bool?
        /// When true, the omnibar shows a 1-click voice-chat button.
        let enableVoiceChatAccess: Bool?
        /// When false, the omnibar must not render the inline "Ask Duck.ai: <query>" entry in
        /// the suggestions dropdown. Native sets this to the value of the user's "Autocomplete
        /// suggestions" preference so the dropdown matches the address bar (which hides the
        /// equivalent `.askAIChat` entry when the preference is off). Reactive over
        /// `omnibar_onConfigUpdate`. `nil` means "treat as true" for back-compat with web
        /// clients that don't know about this field yet.
        let enableAskAiSuggestion: Bool?
        let selectedModelId: String?
        let aiModelSections: [AIModelSection]?
        /// The user's persisted reasoning effort (e.g. `"none"`, `"low"`, `"medium"`). `nil` when
        /// nothing is selected or when the reasoning-effort feature is disabled natively.
        let selectedReasoningEffort: String?
        /// When true, the omnibar shows the paperclip entry point and accepts `@` mentions for
        /// attaching open tabs (and files) as context to a Duck.ai submission. Driven by the
        /// `aiChatNtpAttachMoreTabs` feature flag and reactive over `omnibar_onConfigUpdate`.
        /// `nil`/false means the affordances stay hidden and existing flows are unchanged.
        let enableAttachTabs: Bool?
        /// Backend-provided attachment limits, already tier-resolved. `nil` on older native builds
        /// or when the backend omits them, in which case the web falls back to its built-in defaults.
        let attachmentLimits: AttachmentLimits?
        /// Whether a free-tier user is eligible for a free trial — independent of `AIModelItem.upsell`
        /// (which only says which flow), used to pick "Try for Free" vs "Upgrade" copy on gated rows.
        let isEligibleForFreeTrial: Bool?
        /// When true, recent-chat suggestions show a delete button that sends `omnibar_confirmDeleteAiChat`.
        let enableAiChatDeletion: Bool?
        /// When true, history-entry suggestions show a delete button that sends `omnibar_removeSuggestion`.
        let enableSearchSuggestionDeletion: Bool?
        /// Whether the file-upload privacy disclaimer may still be shown. Native owns the one
        /// app-wide display; false or `nil` means the omnibar renders nothing.
        var showAttachmentPrivacyDisclaimer: Bool?
        /// Enables the native-driven Create Image model-switch flow in the web omnibar.
        var enableUpdatedCreateImage: Bool?
        /// Native-localized notice shown after Create Image switches away from an unsupported model.
        var createImageModelSwitch: OmnibarCreateImageModelSwitch?
        var usageLimits: OmnibarUsageLimits?
        /// True until the user accepts Duck.ai's Terms of Service. The Duck.ai tab then shows the
        /// disclaimer and an "Ask" button that sends `aiTermsAccepted` with `omnibar_submitChat`.
        /// The web echoes it back in `omnibar_setConfig`, where native ignores it.
        var requiresAiTermsAcceptance: Bool?
        var launcherPromo: OmnibarLauncherPromo?
        /// Shows the Duck.ai suggested-prompt chips below the Duck.ai input. Driven by the
        /// `aiChatNtpSuggestedPrompts` feature flag; false once the user sent enough Duck.ai prompts,
        /// which native counts from `omnibar_submitChat`. The web echoes it back in `omnibar_setConfig`,
        /// where native ignores it.
        var showSuggestedPrompts: Bool?
        /// Add Screenshot modes in display order (`dragToSelect`, `selectWindowOrDisplay`). Absent hides
        /// the screenshot UI; choosing a mode sends `omnibar_captureScreenshot`.
        var screenshotModes: [String]?
        /// Lets the page attach pasted images and copied files; absent or `false` keeps a normal paste.
        var enablePastedAttachments: Bool?
        /// Lets the page turn long text pastes into pasted-text attachments; absent or `false` keeps a normal paste.
        var enablePastedText: Bool?
        /// The paste length that becomes a chip and the cap on typed text plus pastes; absent makes the page use its built-in defaults.
        var pastedTextLimits: OmnibarPastedTextLimits?
        /// When true, each tab keeps its own model and effort pick, and `selectedModelId` and `selectedReasoningEffort` are the new-chat default.
        var enablePerTabModelPick: Bool?
        /// With per-tab picks, the model a tab uses for Create Image when its own model can't create images.
        var imageGenerationModelId: String?
        /// Native-localized chip sets for the row shown under the Duck.ai input. Absent when chips may not show.
        var promptSuggestions: OmnibarPromptSuggestions?
        /// True when the models fetch left no attachment limits, so the page shows "Attachments unavailable" like the address bar.
        var fileAttachmentsUnavailable: Bool?
        /// Lets the page ask native to inspect a picked PDF (`omnibar_inspectPdf`); absent or `false` keeps its own checks.
        var enablePdfInspection: Bool?
    }

    enum OmnibarPromptSuggestionSet: String, Codable, Equatable, CaseIterable {
        case image, file, createImage
    }

    /// The chip the sent text came from, even when the user edited it afterwards. Decoding never throws, so a
    /// malformed reference can't fail the chat that carries it; `chipSet` and `id` are nil then.
    struct OmnibarPromptSuggestionRef: Codable, Equatable {
        public let set: String?
        public let id: String?

        public init(set: String?, id: String?) {
            self.set = set
            self.id = id
        }

        public init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            set = try? container?.decode(String.self, forKey: .set)
            id = try? container?.decode(String.self, forKey: .id)
        }

        var chipSet: OmnibarPromptSuggestionSet? { self.set.flatMap(OmnibarPromptSuggestionSet.init(rawValue:)) }
    }

    /// Params of `omnibar_promptSuggestionsShown`.
    struct OmnibarPromptSuggestionsShownAction: Codable, Equatable {
        let set: OmnibarPromptSuggestionSet
    }

    struct OmnibarPromptSuggestions: Codable, Equatable {
        public let image: [OmnibarPromptSuggestion]
        public let file: [OmnibarPromptSuggestion]
        public let createImage: [OmnibarPromptSuggestion]

        public func chips(for set: OmnibarPromptSuggestionSet) -> [OmnibarPromptSuggestion] {
            switch set {
            case .image: image
            case .file: file
            case .createImage: createImage
            }
        }

        public init(image: [OmnibarPromptSuggestion], file: [OmnibarPromptSuggestion], createImage: [OmnibarPromptSuggestion]) {
            self.image = image
            self.file = file
            self.createImage = createImage
        }
    }

    struct OmnibarPromptSuggestion: Codable, Equatable {
        public let id: String
        public let label: String
        public let text: String
        public let selection: Selection?

        public init(id: String, label: String, text: String, selection: Selection? = nil) {
            self.id = id
            self.label = label
            self.text = text
            self.selection = selection
        }

        /// A UTF-16 range in `text`.
        public struct Selection: Codable, Equatable {
            public let start: Int
            public let length: Int

            public init(start: Int, length: Int) {
                self.start = start
                self.length = length
            }
        }
    }

    /// Mirrors `AIChatPromptLimits`: lengths are UTF-16 units, and the cap covers typed text plus every paste.
    struct OmnibarPastedTextLimits: Codable, Equatable {
        public let pasteConversionThreshold: Int
        public let maxCharacters: Int

        public init(pasteConversionThreshold: Int, maxCharacters: Int) {
            self.pasteConversionThreshold = pasteConversionThreshold
            self.maxCharacters = maxCharacters
        }
    }

    struct OmnibarSetImageGenerationActive: Codable, Equatable {
        let active: Bool
        /// With per-tab picks, the model the tab was on when Create Image turned on.
        var modelId: String?
    }

    // MARK: - omnibar_selectModel

    struct OmnibarSelectModelAction: Codable, Equatable {
        let modelId: String
        let previousModelId: String?

        public init(modelId: String, previousModelId: String?) {
            self.modelId = modelId
            self.previousModelId = previousModelId
        }
    }

    // MARK: - omnibar_selectReasoningEffort

    struct OmnibarSelectReasoningEffortAction: Codable, Equatable {
        let reasoningEffort: String

        public init(reasoningEffort: String) {
            self.reasoningEffort = reasoningEffort
        }
    }

    // MARK: - omnibar_captureScreenshot

    struct OmnibarCaptureScreenshotRequest: Codable, Equatable {
        let mode: String
    }

    /// `image` when a capture was taken, `error` when it failed; neither means the user cancelled,
    /// and the page shows nothing.
    struct OmnibarCaptureScreenshotResponse: Codable, Equatable {

        public struct Image: Codable, Equatable {
            /// Base64 without a data-URL prefix, at most 1024 px on the long side.
            public let data: String
            public let format: String
            public let kind: String

            public init(data: String, format: String, kind: String) {
                self.data = data
                self.format = format
                self.kind = kind
            }
        }

        public let image: Image?
        public let error: String?

        public init(image: Image? = nil, error: String? = nil) {
            self.image = image
            self.error = error
        }

        public static let cancelled = OmnibarCaptureScreenshotResponse()
        public static let failed = OmnibarCaptureScreenshotResponse(error: "screenshotFailed")
    }

    // MARK: - Attachment privacy

    /// Which attachment the disclaimer is about. Native never sees the attach, so the page has to
    /// say, for the pixel.
    enum OmnibarAttachmentPrivacyKind: String, Codable {
        case image, file
    }

    struct OmnibarAttachmentPrivacyDisclaimerShown: Codable, Equatable {

        public let kind: OmnibarAttachmentPrivacyKind

        public init(kind: OmnibarAttachmentPrivacyKind) {
            self.kind = kind
        }
    }

    struct OmnibarOpenAttachmentPrivacyLearnMore: Codable, Equatable {

        public let kind: OmnibarAttachmentPrivacyKind

        public init(kind: OmnibarAttachmentPrivacyKind) {
            self.kind = kind
        }
    }

    struct OmnibarLauncherPromo: Codable, Equatable {
        public let message: String
        public let secondaryText: String?
        public let ctaLabel: String?
        public let dismissible: Bool?

        public init(message: String, secondaryText: String? = nil, ctaLabel: String? = nil, dismissible: Bool? = nil) {
            self.message = message
            self.secondaryText = secondaryText
            self.ctaLabel = ctaLabel
            self.dismissible = dismissible
        }
    }

    // MARK: - omnibar_selectUsageLimitsCta

    struct OmnibarSelectUsageLimitsCtaAction: Codable, Equatable {
        /// Absent for the upsell and the weekly hand-off.
        let modelId: String?

        public init(modelId: String?) {
            self.modelId = modelId
        }
    }

    // MARK: - omnibar_getSuggestions

    struct OmnibarGetSuggestionsRequest: Codable, Equatable {
        let term: String
    }

    struct SuggestionsData: Codable, Equatable {
        let suggestions: Suggestions
    }

    struct Suggestions: Codable, Equatable {
        let topHits: [Suggestion]
        let duckduckgoSuggestions: [Suggestion]
        let localSuggestions: [Suggestion]

        public init(topHits: [Suggestion], duckduckgoSuggestions: [Suggestion], localSuggestions: [Suggestion]) {
            self.topHits = topHits
            self.duckduckgoSuggestions = duckduckgoSuggestions
            self.localSuggestions = localSuggestions
        }

        public static let empty = Self(topHits: [], duckduckgoSuggestions: [], localSuggestions: [])
    }

    enum Suggestion: Codable, Equatable {
        case phrase(phrase: String)
        case website(url: String)
        case bookmark(title: String, url: String, isFavorite: Bool, score: Int)
        case historyEntry(title: String?, url: String, score: Int)
        case internalPage(title: String, url: String, score: Int)
        case openTab(title: String, tabId: String?, score: Int)

        private enum CodingKeys: String, CodingKey {
            case kind
            case phrase
            case url
            case title
            case isFavorite
            case score
            case tabId
        }

        private enum Kind: String, Codable {
            case phrase
            case website
            case bookmark
            case historyEntry
            case internalPage
            case openTab
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let kind = try container.decode(Kind.self, forKey: .kind)

            switch kind {
            case .phrase:
                let phrase = try container.decode(String.self, forKey: .phrase)
                self = .phrase(phrase: phrase)

            case .website:
                let url = try container.decode(String.self, forKey: .url)
                self = .website(url: url)

            case .bookmark:
                let title = try container.decode(String.self, forKey: .title)
                let url = try container.decode(String.self, forKey: .url)
                let isFavorite = try container.decode(Bool.self, forKey: .isFavorite)
                let score = try container.decode(Int.self, forKey: .score)
                self = .bookmark(title: title, url: url, isFavorite: isFavorite, score: score)

            case .historyEntry:
                let title = try container.decodeIfPresent(String.self, forKey: .title)
                let url = try container.decode(String.self, forKey: .url)
                let score = try container.decode(Int.self, forKey: .score)
                self = .historyEntry(title: title, url: url, score: score)

            case .internalPage:
                let title = try container.decode(String.self, forKey: .title)
                let url = try container.decode(String.self, forKey: .url)
                let score = try container.decode(Int.self, forKey: .score)
                self = .internalPage(title: title, url: url, score: score)

            case .openTab:
                let title = try container.decode(String.self, forKey: .title)
                let tabId = try container.decodeIfPresent(String.self, forKey: .tabId)
                let score = try container.decode(Int.self, forKey: .score)
                self = .openTab(title: title, tabId: tabId, score: score)
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)

            switch self {
            case .phrase(let phrase):
                try container.encode(Kind.phrase, forKey: .kind)
                try container.encode(phrase, forKey: .phrase)

            case .website(let url):
                try container.encode(Kind.website, forKey: .kind)
                try container.encode(url, forKey: .url)

            case .bookmark(let title, let url, let isFavorite, let score):
                try container.encode(Kind.bookmark, forKey: .kind)
                try container.encode(title, forKey: .title)
                try container.encode(url, forKey: .url)
                try container.encode(isFavorite, forKey: .isFavorite)
                try container.encode(score, forKey: .score)

            case .historyEntry(let title, let url, let score):
                try container.encode(Kind.historyEntry, forKey: .kind)
                try container.encodeIfPresent(title, forKey: .title)
                try container.encode(url, forKey: .url)
                try container.encode(score, forKey: .score)

            case .internalPage(let title, let url, let score):
                try container.encode(Kind.internalPage, forKey: .kind)
                try container.encode(title, forKey: .title)
                try container.encode(url, forKey: .url)
                try container.encode(score, forKey: .score)

            case .openTab(let title, let tabId, let score):
                try container.encode(Kind.openTab, forKey: .kind)
                try container.encode(title, forKey: .title)
                try container.encodeIfPresent(tabId, forKey: .tabId)
                try container.encode(score, forKey: .score)
            }
        }
    }

    // MARK: - omnibar_submitSearch

    struct SubmitSearchAction: Codable, Equatable {
        let target: OpenTarget
        let term: String
    }

    // MARK: - omnibar_openSuggestion

    struct OpenSuggestionAction: Codable, Equatable {
        let suggestion: Suggestion
        let target: OpenTarget
    }

    struct OmnibarOpenSuggestionNotification: Codable, Equatable {
        let method: String // should always be "omnibar_openSuggestion"
        let params: OpenSuggestionAction
    }

    // MARK: - omnibar_submitChat

    struct SubmitChatImage: Codable, Equatable {
        public let data: String
        public let format: String
    }

    struct SubmitChatAction: Codable, Equatable {
        let chat: String
        let target: OpenTarget
        let modelId: String?
        let images: [SubmitChatImage]?
        let mode: String?
        let toolChoice: [String]?
        /// Reasoning effort to attach to this submission. Ignored natively when the reasoning-effort
        /// feature is disabled or when the value isn't supported by the submission's model.
        let reasoningEffort: String?
        /// Page contexts attached from open tabs via the attach-tabs picker. Each entry is the
        /// same shape returned by `omnibar_getTabContent` and carries a `tabId`. Omitted when no
        /// tabs are attached so existing handlers continue to work unchanged.
        let pageContext: [OmnibarPageContext]?
        /// Files (PDFs in v1) attached via the paperclip menu. Omitted when none are attached.
        let files: [OmnibarPromptFile]?
        /// True only when the user clicked "Ask" (or "Create") with the terms disclaimer on screen.
        /// Enter, voice and the "Ask Duck.ai" suggestion never send it, because legal requires a click.
        var aiTermsAccepted: Bool?
        var launcherPromoVisible: Bool?
        /// Fixed catalog ID of the suggested-prompt chip the user picked (e.g. `jobapplication`).
        /// Omitted for typed prompts.
        var suggestedPromptId: String?
        /// Long pastes the page turned into attachments. Omitted when there are none.
        var textPasted: [OmnibarPromptPastedText]?
        /// Set when the sent text came from a prompt suggestion chip.
        var promptSuggestion: OmnibarPromptSuggestionRef?
    }

    // MARK: - omnibar_getOpenTabs / omnibar_getTabContent (attach tabs)

    /// Favicon for an attached tab. Matches the NewTab `favicon.json` shape. Native populates
    /// `src` with a base64 PNG data URL so the favicon survives the round-trip back on submit
    /// and renders without CSP issues when forwarded to the Duck.ai tab.
    struct OmnibarTabFavicon: Codable, Equatable {
        public let src: String
        public let maxAvailableSize: Int?

        public init(src: String, maxAvailableSize: Int? = nil) {
            self.src = src
            self.maxAvailableSize = maxAvailableSize
        }
    }

    /// Metadata for an open tab, returned by `omnibar_getOpenTabs`.
    struct OmnibarTabMetadata: Codable, Equatable {
        public let tabId: String
        public let title: String
        public let url: String
        public let favicon: OmnibarTabFavicon?

        public init(tabId: String, title: String, url: String, favicon: OmnibarTabFavicon?) {
            self.tabId = tabId
            self.title = title
            self.url = url
            self.favicon = favicon
        }
    }

    /// Extracted page content for a specific tab, returned by `omnibar_getTabContent` and echoed
    /// back on `omnibar_submitChat`.
    struct OmnibarPageContext: Codable, Equatable {
        public let tabId: String?
        public let title: String
        public let url: String
        public let favicon: OmnibarTabFavicon?
        public let content: String?
        public let truncated: Bool?
        public let fullContentLength: Int?
        /// Set with `data` for document pages (PDF), whose `content` is empty. Nil means HTML.
        public let mimeType: String?
        public let data: String?

        public init(tabId: String?, title: String, url: String, favicon: OmnibarTabFavicon?, content: String?, truncated: Bool?, fullContentLength: Int?, mimeType: String? = nil, data: String? = nil) {
            self.tabId = tabId
            self.title = title
            self.url = url
            self.favicon = favicon
            self.content = content
            self.truncated = truncated
            self.fullContentLength = fullContentLength
            self.mimeType = mimeType
            self.data = data
        }
    }

    /// A file attached to a Duck.ai prompt (PDFs in v1). Shape mirrors Duck.ai's `NativePromptFile`.
    struct OmnibarPromptFile: Codable, Equatable {
        public let data: String
        public let fileName: String
        public let mimeType: String

        public init(data: String, fileName: String, mimeType: String) {
            self.data = data
            self.fileName = fileName
            self.mimeType = mimeType
        }
    }

    /// Mirrors Duck.ai's `NativePromptTextPasted`: the paste, verbatim.
    struct OmnibarPromptPastedText: Codable, Equatable {
        public let content: String

        public init(content: String) {
            self.content = content
        }
    }

    struct OmnibarGetOpenTabsResponse: Codable, Equatable {
        let tabs: [OmnibarTabMetadata]

        public init(tabs: [OmnibarTabMetadata]) {
            self.tabs = tabs
        }
    }

    struct OmnibarInspectPdfRequest: Codable, Equatable {
        /// Base64 PDF bytes without a data-URL prefix.
        let data: String
    }

    struct OmnibarInspectPdfResponse: Codable, Equatable {
        enum Status: String, Codable, Equatable {
            case readable
            case encrypted
            case unreadable
        }

        let status: Status
        /// Set only when `status` is `readable`.
        let pageCount: Int?

        static let encrypted = OmnibarInspectPdfResponse(status: .encrypted, pageCount: nil)
        static let unreadable = OmnibarInspectPdfResponse(status: .unreadable, pageCount: nil)
        static func readable(pageCount: Int) -> OmnibarInspectPdfResponse { .init(status: .readable, pageCount: pageCount) }
    }

    struct OmnibarGetTabContentRequest: Codable, Equatable {
        let tabId: String
    }

    struct OmnibarGetTabContentResponse: Codable, Equatable {
        public enum Error: String, Codable, Equatable {
            case fileTooLarge
        }

        public let pageContext: OmnibarPageContext?
        public let error: Error?

        public init(pageContext: OmnibarPageContext?, error: Error? = nil) {
            self.pageContext = pageContext
            self.error = error
        }
    }

    /// Params of `omnibar_attachmentErrorShown`, passed through to the pixel as the page sent them.
    struct OmnibarAttachmentErrorShown: Codable, Equatable {
        public let error: String
        public let reason: String

        public init(error: String, reason: String) {
            self.error = error
            self.reason = reason
        }
    }

    // MARK: - omnibar_openAiChat

    enum OpenAiChatTrigger: String, Codable {
        case mouse
        case keyboard
    }

    struct OpenAiChatAction: Codable, Equatable {
        let chatId: String
        let target: OpenTarget
        let trigger: OpenAiChatTrigger?
        let isPinned: Bool?
    }

    // MARK: - omnibar_viewAllAIChats

    struct ViewAllAiChatsAction: Codable, Equatable {
        let target: OpenTarget
    }

    struct SetCustomizeResponsesActiveAction: Codable, Equatable {
        let active: Bool
    }

    // MARK: - omnibar_showSubscriptionUpsell / omnibar_showSubscriptionUpgrade

    public enum OmnibarSubscriptionUpsellSource: String, Codable, Equatable {
        case model
        case reasoning
        case usageLimit
    }

    struct ShowSubscriptionUpsellAction: Codable, Equatable {
        let source: OmnibarSubscriptionUpsellSource
    }

    struct ShowSubscriptionUpgradeAction: Codable, Equatable {
        let source: OmnibarSubscriptionUpsellSource
    }

    /// Customize Responses row state resolved for a specific window (sub-label + toggle).
    struct OmnibarCustomizeResponsesState: Equatable {
        let subLabel: String?
        let hasCustomization: Bool
        let active: Bool

        public init(subLabel: String?, hasCustomization: Bool, active: Bool) {
            self.subLabel = subLabel
            self.hasCustomization = hasCustomization
            self.active = active
        }

        public static let none = OmnibarCustomizeResponsesState(subLabel: nil, hasCustomization: false, active: false)
    }

    // MARK: - omnibar_getAiChats

    struct OmnibarGetAiChatsRequest: Codable, Equatable {
        let query: String?
    }

    struct AiChat: Codable, Equatable {
        let chatId: String
        let title: String
        let pinned: Bool?
        let lastEdit: String?
        let firstUserMessageContent: String?
        let model: String?

        public init(chatId: String, title: String, pinned: Bool? = nil, lastEdit: String? = nil, firstUserMessageContent: String? = nil, model: String? = nil) {
            self.chatId = chatId
            self.title = title
            self.pinned = pinned
            self.lastEdit = lastEdit
            self.firstUserMessageContent = firstUserMessageContent
            self.model = model
        }
    }

    struct AiChatsData: Codable, Equatable {
        let chats: [AiChat]

        public init(chats: [AiChat]) {
            self.chats = chats
        }

        public static let empty = Self(chats: [])
    }

    // MARK: - omnibar_confirmDeleteAiChat

    struct ConfirmDeleteAiChatAction: Codable, Equatable {
        let chatId: String
        let title: String
    }

    struct ConfirmDeleteAiChatResponse: Codable, Equatable {
        enum Action: String, Codable {
            case delete
            case none
        }
        let action: Action
    }

    // MARK: - omnibar_removeSuggestion

    struct RemoveSuggestionAction: Codable, Equatable {
        let url: String
    }

}
