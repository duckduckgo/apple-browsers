//
//  AIChatOmnibarController.swift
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

import Cocoa
import Combine
import AIChat
import FeatureFlags_macOS
import os.log
import Persistence
import PixelKit
import PrivacyConfig
import Subscription
import URLPredictor

protocol AIChatOmnibarControllerDelegate: AnyObject {
    func aiChatOmnibarControllerDidSubmit(_ controller: AIChatOmnibarController)
    func aiChatOmnibarController(_ controller: AIChatOmnibarController, didRequestNavigationToURL url: URL)
    func aiChatOmnibarController(_ controller: AIChatOmnibarController, didSelectSuggestion suggestion: AIChatSuggestion)

    /// For surfaces whose `routesSubmissionThroughHost` is set. `query` is the plain text the tab
    /// opener needs; `payload` carries what the host re-applies once the tab is open.
    func aiChatOmnibarController(_ controller: AIChatOmnibarController,
                                 requestsSubmissionOf query: String,
                                 payload: AIChatNativePrompt)

    func aiChatOmnibarControllerRequestsVoiceSession(_ controller: AIChatOmnibarController)
}

/// Both hand-offs only fire for surfaces that opt into host routing.
extension AIChatOmnibarControllerDelegate {

    func aiChatOmnibarController(_ controller: AIChatOmnibarController,
                                 requestsSubmissionOf query: String,
                                 payload: AIChatNativePrompt) {}

    func aiChatOmnibarControllerRequestsVoiceSession(_ controller: AIChatOmnibarController) {}
}

/// Duck.ai omnibar tool selection. Preserved across tab switches via `AddressBarSharedTextState`.
enum AIChatToolMode: Equatable {
    case imageGeneration
    case webSearch

    var ragTool: AIChatRAGTool {
        switch self {
        case .imageGeneration: return .imageGeneration
        case .webSearch: return .webSearch
        }
    }
}

struct PromptSuggestionRef: Equatable {
    let set: AIChatPromptSuggestionsProvider.ChipSet
    let id: String
}

/// Controller that manages the state and actions for the AI Chat omnibar.
/// This controller is shared between AIChatOmnibarContainerViewController and AIChatOmnibarTextContainerViewController
/// to coordinate text input and submission.
@MainActor
final class AIChatOmnibarController {
    @Published private(set) var currentText: String = ""
    @Published private(set) var activeToolMode: AIChatToolMode?
    @Published var hasImageAttachments: Bool = false

    /// The picked reasoning effort, else the new-chat default's. `nil` if neither applies, or the
    /// stored raw value doesn't map to a known `AIChatReasoningEffort` case.
    var selectedReasoningEffort: AIChatReasoningEffort? {
        pickedReasoningEffort ?? newChatDefaultReasoningEffort
    }

    private var pickedReasoningEffort: AIChatReasoningEffort? {
        modelPick.reasoningEffort.flatMap(AIChatReasoningEffort.init(rawValue:))
    }

    var isImageGenerationMode: Bool { activeToolMode == .imageGeneration }
    var isWebSearchMode: Bool { activeToolMode == .webSearch }
    weak var delegate: AIChatOmnibarControllerDelegate?

    /// The surface this controller drives. Behavior differences between the address bar and the
    /// Prompt Bar are resolved through it rather than by branching at call sites.
    let surface: DuckAIPromptSurface

    private let aiChatTabOpener: AIChatTabOpening
    private let promptHandler: AIChatPromptHandler
    private let aiChatConversationSourceHandler: AIChatConversationSourceHandler
    private let draftSource: DuckAIPromptDraftSource
    /// The browser window backing page-context and voice-session scoping. `nil` for window-less surfaces.
    private let origin: DuckAIPromptOriginProviding?
    /// Not private: the container view controller reports its own prompt events through the same
    /// handler, so neither of them hardcodes a surface's pixel names.
    let pixelHandler: DuckAIPromptPixelFiring
    /// Not private: the container re-resolves the prompt limit, which the paste-text flag lifts, when flags change.
    let featureFlagger: FeatureFlagger
    private let searchPreferencesPersistor: SearchPreferencesPersistor
    private let suggestionsReader: AIChatSuggestionsReading?
    /// Burner (Fire Window) omnibars run an isolated Duck.ai session, so persisted chat-history
    /// suggestions from the regular session can't be opened here. When true, suggestions are
    /// suppressed entirely — see `isSuggestionsEnabled`.
    private let isBurner: Bool
    private let modelsService: AIChatModelsProviding
    private let subscriptionManager: any SubscriptionManager
    private let subscriptionUpsellPresenter: AIChatOmnibarSubscriptionUpselling
    private let usageLimitsStore: DuckAiUsageLimitsStore?
    private lazy var attachedTabsTracker = AIChatAttachedTabsTracker(
        origin: origin,
        windowControllersManager: Application.appDelegate.windowControllersManager
    )
    private let preferences: AIChatPreferencesPersisting
    /// Set while new chats start on the default; a pick then stays on its draft.
    private let newChatDefaults: AIChatNewChatDefaultSource?
    private lazy var modelPick: DuckAIModelPickStoring = makeModelPickStore()
    private var cancellables = Set<AnyCancellable>()
    private var draftStoreCancellable: AnyCancellable?
    private var isUpdatingFromSharedState = false
    /// True while `cleanup()` is zeroing out controller-local state. Cleanup is a teardown of transient
    /// state, not a user action, so its writes must not reach the draft store — during a tab switch they
    /// would otherwise stomp the outgoing tab's draft.
    private(set) var isCleaningUp = false
    private var currentFetchTask: Task<Void, Never>?
    private let tabPageReader: (@MainActor (AIChatTabAttachment) async -> AIChatPageContextRead)?
    /// The Send that waits for tab reads, and the draft it sends.
    private var tabReadsWait: Task<Void, Never>?
    private weak var storeAwaitingTabReads: DuckAIPromptDraftStoring?
    /// Reads that finish while the input is hidden report nothing.
    private var isInputHidden = false
    /// Counts picks, so finished picks keep the order they were picked in.
    private var pickCount = 0
    /// Picks whose read is still running; each joins its draft only once the read succeeds.
    private var pendingTabReads: [PendingTabRead] = [] {
        didSet { onPendingTabPicksChanged?() }
    }
    private struct PendingTabRead {
        weak var store: DuckAIPromptDraftStoring?
        let attachment: AIChatTabAttachment
        /// The draft's `resetCount` when the pick began; a reset since then discards the pick.
        let resetCount: Int
    }
    private var modelsFetchTask: Task<Void, Never>?
    private var hasBeenActivated = false

    /// Available AI models. Empty until successfully fetched from the API.
    @Published private(set) var models: [AIChatModel] = []

    /// Whether the user has an active paid subscription (plus or pro).
    private(set) var hasActiveSubscription = false

    /// The resolved subscription tier (honors the PoC debug override). Drives per-model and
    /// per-reasoning-effort gating in the pickers.
    private(set) var userTier: AIChatUserTier = .free

    /// Per-tier attachment limits (file size / pages / counts, image counts, input-char) from the
    /// models endpoint, resolved to the user's tier. `nil` until fetched, or when the endpoint
    /// omits the block — callers fall back to the previously shipped defaults in that case.
    private(set) var attachmentLimits: AIChatAttachmentTierLimits?

    /// `nil` when the usage-warnings feature isn't active, which differs from having nothing to show.
    private(set) var usageWarningViewModel: DuckAiUsageWarningViewModel?

    /// The panel's label, image-upload button, tool chips and reasoning picker all key off the
    /// selected model, and the picker menu is not the only thing that can change it.
    var onSelectedModelChanged: (() -> Void)?

    /// Create Image can be enabled before models finish loading. If resolving the models then
    /// requires a switch, the container presents the same notice as an immediate switch.
    var onCreateImageModelSwitchNotice: ((AIChatCreateImageModelSwitchNotice) -> Void)?

    /// The high-usage notice has no publisher of its own, so it re-resolves on the same beats the
    /// warning does — activation included, which is what `cleanup()` dropped it for.
    var onUsageWarningsRefreshed: (() -> Void)?

    var onPromptSubmitted: (() -> Void)?

    /// Counted on submit and reset when the input leaves, which are this type's to report.
    private(set) lazy var defaultModelNudge = AIChatDefaultModelNudge(
        store: defaultModelNudgeStore,
        featureFlagger: featureFlagger,
        isBurner: isBurner,
        baseline: { [weak self] in self?.defaultModelNudgeBaseline ?? .userDefault },
        selectedModelId: { [weak self] in self?.persistedModelId },
        surface: surface.usageWarningPixelSurface,
        tabOpener: aiChatTabOpener
    )
    private let defaultModelNudgeStore: DuckAiDefaultModelNudgeStore
    /// Read on its own so that a missing store keeps the nudge away: the default is then only in the page.
    private let userDefaultModel: AIChatUserDefaultModelProviding?

    /// Turns the card's lifecycle into pixels. Lives here rather than on the container VC because
    /// submit and teardown — two of the events — are this type's to report.
    private(set) lazy var usageWarningMeasurement = DuckAiUsageWarningMeasurement(
        pixelFiring: DuckAiUsageWarningPixelAdapter(surface: surface.usageWarningPixelSurface)
    )

    /// Advanced models have no allowance left until web republishes. Read off the snapshot, not the
    /// message: switching to a free model retires the message while the limit it named still stands.
    var isAdvancedModelUsageExhausted: Bool {
        usageWarningViewModel?.activeNoticeID == .weeklyReachedDegraded
    }

    /// The card's subscribe CTA. The container VC owns the dialog, and the window it has to open in.
    var onSubscriptionUpsellDialogRequested: ((SubscriptionFunnelOrigin) -> Void)?

    /// Set by the container VC from the card it renders; the text VC listens so the prompt goes
    /// inert alongside the buttons.
    @Published var isInputBlockedByUsageLimit = false

    let termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer
    private let inputOutcomePixelFiring: DuckAiInputOutcomePixelFiring?
    private(set) lazy var inputOutcomeMeasurement = DuckAiInputOutcomeMeasurement(
        pixelFiring: inputOutcomePixelFiring ?? DuckAiInputOutcomePixelAdapter()
    )

    /// Set by the container VC from the card it renders: an Ask click accepts the terms only while it's on screen.
    var isTermsOfServiceDisclaimerShown = false {
        didSet {
            guard isTermsOfServiceDisclaimerShown, !oldValue else { return }
            inputOutcomeMeasurement.termsOfServiceDisclaimerBecameVisible()
        }
    }

    private func performUsageWarningAction(_ action: DuckAiUsageAction) {
        switch action {
        case .switchToModel(let suggestion), .switchToFreeModel(let suggestion):
            usageWarningMeasurement.ctaTapped(.switchModel)
            updateSelectedModel(suggestion.modelId)
        case .tryForFree:
            // Confirms first, the same as a gated pick in either picker, rather than navigating on tap.
            usageWarningMeasurement.ctaTapped(.upsell)
            onSubscriptionUpsellDialogRequested?(surface.usageLimitFunnelOrigin)
        case .startUsingWeeklyLimit(let entries):
            usageWarningMeasurement.ctaTapped(.weeklyLimit)
            // Web reads the entry on its next hydration, so there is nothing to reload here.
            usageLimitsStore?.write(entries)
        }
    }

    /// Stops the cheaper-model CTA suggesting something that can't handle the current draft.
    private var chatCapabilityRequirements: DuckAiChatCapabilityRequirements {
        DuckAiChatCapabilityRequirements(
            needsImageUpload: hasImageAttachments,
            requiredMimeTypes: activeFileAttachments.map(\.mimeType),
            requiredTools: activeToolMode.map { [$0.ragTool] } ?? []
        )
    }

    /// Called after a successful submit so the container VC can cancel any in-flight image
    /// resize tasks (data is cleared via `persistAttachmentsToActiveTab([])`).
    var onAttachmentsClearRequested: (() -> Void)?

    /// Blocked-submit reason, for the container VC's attachments error label.
    var onAttachmentValidationFailed: ((String) -> Void)?

    /// A picked tab's page read finished in the active draft: the failure, or `nil` on success.
    var onTabReadFinished: ((AIChatTabReadFailure?) -> Void)?

    /// A picked tab PDF attached in the active draft, hidden because the selected model can't take it.
    var onTabAttachedHidden: (() -> Void)?

    /// A pick started, finished or was cancelled, which can change whether Send has anything to send.
    var onPendingTabPicksChanged: (() -> Void)?

    /// Waits for all attachment resizing to complete before proceeding.
    var waitForAttachmentsReady: (() async -> Void)?

    /// Fires whenever the active tab's unified panel attachment list changes — either because
    /// the user switched tabs (new shared state with its own list) or because they added /
    /// removed an attachment in the current tab. The container VC subscribes to this single
    /// callback to drive the unified carousel; the publisher takes care of both
    /// "restore on tab switch" and "react to mutations" in one channel.
    var onActiveTabPanelAttachmentsChanged: (([AIChatPanelAttachment]) -> Void)?

    /// Cancellable for the active tab's `$aiChatPanelAttachments` subscription. Re-subscribed
    /// every time the selected tab changes.
    private var panelAttachmentsCancellable: AnyCancellable?

    /// View model for managing chat suggestions. Always initialized, but only populated when feature flag is enabled.
    let suggestionsViewModel: AIChatSuggestionsViewModel

    /// Whether the suggestions feature is enabled.
    /// Requires both the feature flag and the autocomplete setting to be on.
    var isSuggestionsEnabled: Bool {
        !isBurner
            && surface.supportsSuggestions
            && featureFlagger.isFeatureOn(.aiChatSuggestions)
            && searchPreferencesPersistor.showAutocompleteSuggestions
    }

    /// Whether the omnibar tools (customize, search toggle, image upload) are enabled.
    var isOmnibarToolsEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatOmnibarTools)
    }

    /// Whether the image generation tool is available.
    var isImageGenerationEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatOmnibarImageGeneration)
    }

    var isUpdatedCreateImageEnabled: Bool {
        featureFlagger.isFeatureOn(.updatedCreateImage)
    }

    /// Whether the web search tool is available.
    var isWebSearchEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatOmnibarWebSearch)
    }

    /// Whether the Customize Responses tool is available in the omnibar tools menu.
    var isCustomizeResponsesEnabled: Bool {
        surface.supportsCustomizeResponses
    }

    /// Whether gated rows show the "Try for free"/"Upgrade" tag and route to the confirmation
    /// dialog. A kill switch independent of the underlying tier gating: disabling it doesn't make
    /// gated models/efforts selectable again, it just removes the tag and dialog, falling back to
    /// a plain dimmed, non-interactive row — same as before this feature shipped.
    var isSubscriptionUpsellEnabled: Bool {
        surface.supportsSubscriptionUpsell && featureFlagger.isFeatureOn(.aiChatOmnibarSubscriptionUpsell)
    }

    var allowsSubscriptionUpsell: Bool {
        userTier.allowsSubscriptionUpsell(isPurchaseEligible: subscriptionManager.isSubscriptionPurchaseEligible)
    }

    /// Whether the subscription-upsell CTA (tag + dialog primary button) should read "Try for
    /// free" rather than "Upgrade". `SubscriptionManager.isUserEligibleForFreeTrial()` reflects
    /// StoreKit's on-device introductory-offer eligibility (has this Apple ID/device already used
    /// a free trial?), not the user's tier — so this only ever applies to a free user; an existing
    /// Plus subscriber upgrading to Pro always sees "Upgrade", trial eligibility notwithstanding.
    var shouldOfferFreeTrial: Bool {
        guard userTier == .free else { return false }
        return subscriptionManager.isUserEligibleForFreeTrial()
    }

    /// Whether the omnibar's tab picker (Attach Page Content) is available.
    /// Requires both `aiChatPageContext` (the underlying extraction pipeline) and
    /// `aiChatOmnibarAttachMoreTabs` (the omnibar surface gate).
    var isOmnibarTabPickerEnabled: Bool {
        surface.supportsPageContext
            && featureFlagger.isFeatureOn(.aiChatPageContext)
            && featureFlagger.isFeatureOn(.aiChatOmnibarAttachMoreTabs)
    }

    /// "Add Screenshot" in the attach menu.
    var isOmnibarScreenshotEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatOmnibarScreenshot)
    }

    var isPasteImagesEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatPasteImages)
    }

    var isPasteTextEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatPasteText)
    }

    /// Fires when the active draft goes away: another tab is selected, or the active tab closes.
    var activeDraftChangesPublisher: AnyPublisher<Void, Never> {
        draftSource.currentDraftStorePublisher
            .map { $0.map(ObjectIdentifier.init) }
            .removeDuplicates()
            .dropFirst()
            .map { _ in () }
            .eraseToAnyPublisher()
    }

    @discardableResult
    func toggleImageGenerationMode() -> AIChatCreateImageModelSwitchNotice? {
        guard !isImageGenerationMode else {
            activeToolMode = nil
            return nil
        }

        let notice = switchToImageGenerationModelIfNeeded()
        activeToolMode = .imageGeneration
        return notice
    }

    func toggleWebSearchMode() {
        activeToolMode = isWebSearchMode ? nil : .webSearch
    }

    /// Publisher that emits when the omnibar tools enabled state changes.
    var isOmnibarToolsEnabledPublisher: AnyPublisher<Bool, Never> {
        featureFlagger.updatesPublisher
            .compactMap { [weak self] in
                self?.isOmnibarToolsEnabled
            }
            .prepend(isOmnibarToolsEnabled)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// The draft store currently in effect. Cached from the source's publisher rather than computed on
    /// demand: during a tab switch the emission arrives before the stored tab property updates, so
    /// delegate-chained callers like `onOmnibarActivated` would otherwise read the outgoing tab's draft.
    private var draftStore: DuckAIPromptDraftStoring?

    // MARK: - Initialization

    init(
        aiChatTabOpener: AIChatTabOpening,
        surface: DuckAIPromptSurface,
        draftSource: DuckAIPromptDraftSource,
        origin: DuckAIPromptOriginProviding?,
        pixelHandler: DuckAIPromptPixelFiring,
        promptHandler: AIChatPromptHandler = .shared,
        aiChatConversationSourceHandler: AIChatConversationSourceHandler = Application.appDelegate.aiChatConversationSourceHandler,
        featureFlagger: FeatureFlagger = NSApp.delegateTyped.featureFlagger,
        searchPreferencesPersistor: SearchPreferencesPersistor = SearchPreferencesUserDefaultsPersistor(),
        suggestionsReader: AIChatSuggestionsReading? = nil,
        isBurner: Bool = false,
        preferences: AIChatPreferencesPersisting = AIChatPreferencesPersistor(),
        modelsService: AIChatModelsProviding? = nil,
        subscriptionManager: any SubscriptionManager = Application.appDelegate.subscriptionManager,
        // `AIChatOmnibarSubscriptionUpsellPresenter.init` and `Application.appDelegate.subscriptionNavigationCoordinator`
        // are both @MainActor-isolated; a default *parameter value* is evaluated in a nonisolated
        // context even though this initializer's body is not, so the real default is resolved below.
        subscriptionUpsellPresenter: AIChatOmnibarSubscriptionUpselling? = nil,
        usageLimitsStore: DuckAiUsageLimitsStore? = nil,
        userDefaultModelStorage: DuckAiNativeStorageHandling? = nil,
        termsOfServiceStore: DuckAiTermsOfServiceStore = DuckAiTermsOfServiceStore(),
        inputOutcomePixelFiring: DuckAiInputOutcomePixelFiring? = nil,
        defaultModelNudgeStore: DuckAiDefaultModelNudgeStore = DuckAiDefaultModelNudgeStore(),
        tabPageReader: (@MainActor (AIChatTabAttachment) async -> AIChatPageContextRead)? = nil
    ) {
        self.aiChatTabOpener = aiChatTabOpener
        self.surface = surface
        self.draftSource = draftSource
        self.origin = origin
        self.pixelHandler = pixelHandler
        self.promptHandler = promptHandler
        self.aiChatConversationSourceHandler = aiChatConversationSourceHandler
        self.featureFlagger = featureFlagger
        self.searchPreferencesPersistor = searchPreferencesPersistor
        self.suggestionsReader = suggestionsReader
        self.isBurner = isBurner
        self.preferences = preferences
        self.newChatDefaults = featureFlagger.isFeatureOn(.aiChatNewChatDefaultModel) ? AIChatNewChatDefaultSource() : nil
        self.modelsService = modelsService ?? AIChatModelsService(baseURL: AIChatModelsService.baseURL(forChatURL: AIChatRemoteSettings().aiChatURL),
                                                                  accessTokenProvider: subscriptionManager)
        self.subscriptionManager = subscriptionManager
        self.subscriptionUpsellPresenter = subscriptionUpsellPresenter
            ?? AIChatOmnibarSubscriptionUpsellPresenter(coordinator: Application.appDelegate.subscriptionNavigationCoordinator)
        self.usageLimitsStore = usageLimitsStore
        self.termsOfServiceDisclaimer = DuckAiTermsOfServiceDisclaimer(featureFlagger: featureFlagger, store: termsOfServiceStore)
        self.inputOutcomePixelFiring = inputOutcomePixelFiring
        self.defaultModelNudgeStore = defaultModelNudgeStore
        self.tabPageReader = tabPageReader
        self.userDefaultModel = userDefaultModelStorage.map(DuckAiUserDefaultModelStore.init(storage:))
        self.suggestionsViewModel = AIChatSuggestionsViewModel(
            maxSuggestions: suggestionsReader?.maxHistoryCount ?? AIChatSuggestionsViewModel.defaultMaxSuggestions
        )

        subscribeToDraftSource()
        subscribeToPasteTextFlagChanges()
        subscribeToTextChangesForSuggestions()
        subscribeToToolModeChangesForDraftStore()
        setUpUsageWarnings()
        observeNewChatDefaults(userDefaultModelStorage: userDefaultModelStorage)
    }

    private func makeModelPickStore() -> DuckAIModelPickStoring {
        guard newChatDefaults != nil else { return PersistedModelPickStore(preferences: preferences) }
        return DraftModelPickStore(currentDraftStore: { [weak self] in self?.draftStore })
    }

    /// The persisted id, matching what the warning's own suggester reasons about.
    func makeHighUsageNoticeSource() -> AIChatHighUsageNoticeSource? {
        usageLimitsStore?.makeHighUsageNoticeSource(modelProvider: { [weak self] in
            guard let self else { return (nil, nil) }
            let modelId = persistedModelId
            return (modelId, models.first { $0.id == modelId }?.shortName ?? cachedModelShortName)
        })
    }

    private func setUpUsageWarnings() {
        let selectedModelIdProvider: () -> String? = { [weak self] in self?.currentModelId }
        usageWarningViewModel = usageLimitsStore?.makeWarningViewModel(
            modelSuggester: DuckAiModelSuggester(
                modelsProvider: { [weak self] in self?.models ?? [] },
                currentModelIdProvider: selectedModelIdProvider,
                requirementsProvider: { [weak self] in self?.chatCapabilityRequirements ?? .plainText }
            ),
            selectedModelId: selectedModelIdProvider,
            isTrialEligible: { [weak self] in self?.shouldOfferFreeTrial ?? false },
            allowsSubscriptionUpsell: { [weak self] in self?.allowsSubscriptionUpsell ?? false },
            isFireMode: { [weak self] in self?.isBurner ?? false }
        )
        usageWarningViewModel?.onAction = { [weak self] action in
            self?.performUsageWarningAction(action)
        }
        // `onOpenModelPicker` is set by the container VC, which owns the anchor the menu pops from.

        // Also what brings a message back after the user has acted on the previous one.
        usageLimitsStore?.snapshotUpdates?
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refreshUsageWarnings() }
            .store(in: &cancellables)
    }

    private func observeNewChatDefaults(userDefaultModelStorage: DuckAiNativeStorageHandling?) {
        guard let newChatDefaults else { return }
        newChatDefaults.defaultChanges
            .sink { [weak self] in self?.onSelectedModelChanged?() }
            .store(in: &cancellables)
        if let usageLimitsStore {
            newChatDefaults.observeOverLimitDefaults(usageLimitsStore.overLimitNewChatDefaultPublisher(receivingUpdatesOn: DispatchQueue.main))
        }
        newChatDefaults.observeUserDefaultModel(in: userDefaultModelStorage, receivingUpdatesOn: DispatchQueue.main)
    }

    /// Opens a voice chat. Focuses an existing voice session in the origin window when there is one;
    /// otherwise opens a new selected Duck.ai tab in `mode: voice-mode`.
    func openNewVoiceChat() {
        pixelHandler.fire(.voiceChatOpened)
        inputOutcomeMeasurement.record(.voiceStarted)

        guard !surface.routesSubmissionThroughHost else {
            delegate?.aiChatOmnibarControllerRequestsVoiceSession(self)
            return
        }

        // Defer the tab open: synchronously it tears the panel down mid-click, so the click falls through to the bookmarks bar behind.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.aiChatConversationSourceHandler.setData(.omnibarVoice)
            self.aiChatTabOpener.openVoiceSession(
                inSourceCollection: self.origin?.originTabCollectionViewModel,
                behavior: .newTab(selected: true)
            )
        }
    }

    private func subscribeToTextChangesForSuggestions() {
        $currentText
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] text in
                guard let self, self.isSuggestionsEnabled else { return }
                self.fetchSuggestionsIfNeeded(query: text)
            }
            .store(in: &cancellables)
    }

    /// Persists the user's tool selection (image generation / web search) to the draft store.
    /// Skipped while mid-restore from the store to avoid a feedback loop.
    private func subscribeToToolModeChangesForDraftStore() {
        $activeToolMode
            .dropFirst()
            .sink { [weak self] mode in
                guard let self, !self.isUpdatingFromSharedState, !self.isCleaningUp else { return }
                self.draftStore?.setAIChatToolMode(mode)
            }
            .store(in: &cancellables)
    }

    // MARK: - Suggestions Fetching

    /// Called when the duck.ai omnibar becomes visible.
    /// Triggers a models fetch (on every activation) and suggestions fetch.
    /// - Parameter shouldFetchSuggestions: pass `false` when the activation should avoid triggering an async
    ///   suggestions fetch that would visibly expand the panel height after it appears (e.g. on tab-switch
    ///   presentation). User text input will still trigger suggestions via the debounced subscription once
    ///   `hasBeenActivated` is `true`.
    func onOmnibarActivated(shouldFetchSuggestions: Bool = true) {
        hasBeenActivated = true
        isInputHidden = false
        // Before the refresh below, which resolves the card.
        defaultModelNudge.inputShown()

        // Re-sync per-tab Duck.ai state from shared state in case a prior `cleanup()` cleared the controller-local copy.
        // Toggling Duck.ai → search runs `cleanup()` (zeroing `currentText`, `activeToolMode`, the attachments view),
        // but the tab's shared state still holds the draft; without re-sync, toggling back would show an empty panel.
        if let draftStore {
            if draftStore.hasUserInteractedWithText, currentText != draftStore.text {
                isUpdatingFromSharedState = true
                currentText = draftStore.text
                isUpdatingFromSharedState = false
            }
            if activeToolMode != draftStore.aiChatToolMode {
                isUpdatingFromSharedState = true
                activeToolMode = draftStore.aiChatToolMode
                isUpdatingFromSharedState = false
            }
            // Image, file, and tab restoration on activation flows through the
            // `panelAttachmentsPublisher` subscription set up in `subscribeToDraftSource()`.
        }

        fetchModels()
        refreshUsageWarnings()
        startInputOutcomeMeasurement()

        // If feature is disabled, clear any existing suggestions and don't fetch
        if !isSuggestionsEnabled {
            suggestionsViewModel.clearAllChats()
            return
        }

        if shouldFetchSuggestions {
            fetchSuggestionsIfNeeded(query: currentText)
        }
    }

    /// After the refresh, which applies the card synchronously, so whether it shows the disclaimer is settled.
    private func startInputOutcomeMeasurement() {
        inputOutcomeMeasurement.inputOpened(surface: surface.inputOutcomePixelSurface,
                                            isTermsOfServiceDisclaimerShown: isTermsOfServiceDisclaimerShown)
    }

    private func refreshUsageWarnings() {
        // `cleanup()` clears the message on the switch back to search; without this a snapshot
        // published after that would re-resolve it under a search omnibar.
        guard hasBeenActivated else { return }

        usageWarningViewModel?.refresh()
        onUsageWarningsRefreshed?()
    }

    private func fetchModels() {
        modelsFetchTask?.cancel()
        modelsFetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Resolved before `/models` so new chats start on the tier's local default while it loads or if it fails.
                let userTier = try await self.resolveUserTier()
                guard !Task.isCancelled else { return }
                self.newChatDefaults?.userTier = userTier
                let response = try await modelsService.fetchModels()
                guard !Task.isCancelled else { return }
                self.hasActiveSubscription = userTier != .free
                self.userTier = userTier
                self.attachmentLimits = response.attachmentLimits?.limits(for: userTier)
                let models = response.models.map { AIChatModel(remoteModel: $0, userTier: userTier) }
                self.newChatDefaults?.update(models: models, serverDefault: response.newChatDefault)
                self.models = models
                self.clearStaleModelSelectionIfNeeded()
                self.clearStaleReasoningEffortIfNeeded()
                self.deactivateWebSearchIfUnsupported()
                if self.isImageGenerationMode,
                   let notice = self.switchToImageGenerationModelIfNeeded() {
                    self.onCreateImageModelSwitchNotice?(notice)
                }
                self.deactivateImageGenerationIfUnsupported()
                // Tier and models land after the activation that resolved the warning, so the first
                // banner after a tier change would otherwise show a stale tier and no CTA.
                self.refreshUsageWarnings()
            } catch is CancellationError {
                return
            } catch {
                Logger.aiChat.error("Failed to fetch models: \(error.localizedDescription)")
                PixelKit.fire(AIChatPixel.aiChatModelsFetchFailed, frequency: .dailyAndCount, includeAppVersionParameter: true)
            }
        }
    }

    private func resolveUserTier() async throws -> AIChatUserTier {
        do {
            guard let subscription = try await subscriptionManager.getSubscription(forceRefresh: false),
                  subscription.isActive else { return .free }
            switch subscription.tier {
            case .plus: return .plus
            case .pro: return .pro
            case .none: return .free
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .free
        }
    }

    private func fetchSuggestionsIfNeeded(query: String) {
        guard hasBeenActivated, isSuggestionsEnabled, let reader = suggestionsReader else { return }

        // Cancel any in-flight fetch
        currentFetchTask?.cancel()

        currentFetchTask = Task { [weak self] in
            guard let self else { return }

            let maxChats = reader.maxHistoryCount + 1
            let suggestions = await reader.fetchSuggestions(query: query.isEmpty ? nil : query, maxChats: maxChats)

            // Check if task was cancelled
            guard !Task.isCancelled else { return }

            let totalFetched = suggestions.pinned.count + suggestions.recent.count
            let showViewAllChats = totalFetched > reader.maxHistoryCount
            self.suggestionsViewModel.setChats(pinned: suggestions.pinned, recent: suggestions.recent, showViewAllChats: showViewAllChats)
        }
    }

    /// Re-fetches suggestions from the database using the current query text.
    func refreshSuggestions() {
        fetchSuggestionsIfNeeded(query: currentText)
    }

    // MARK: - Public Methods

    /// The selected model ID: the pick if it's still available and accessible for the user's tier,
    /// else the new-chat default, else the first accessible model.
    var persistedModelId: String {
        modelId(picked: modelPick.modelId)
    }

    private func modelId(picked selectedId: String?) -> String {
        if let selectedId,
           models.contains(where: { $0.id == selectedId && $0.entityHasAccess }) {
            return selectedId
        }
        if let defaultId = newChatDefaultSelection?.modelId {
            return defaultId
        }
        return models.first(where: { $0.entityHasAccess })?.id ?? ""
    }

    /// The model and effort a new chat starts on when nothing was picked; `nil` while new chats start on the last pick.
    var newChatDefaultSelection: AIChatNewChatSelection? {
        newChatDefaults?.selectionOrLocalDefaultBeforeModelsLoad
    }

    var defaultModelNudgeBaseline: AIChatDefaultModelNudge.Baseline {
        // Without native storage the user's default lives only in the page, so it can't be ruled out.
        guard let userDefaultModel, userDefaultModel.modelId == nil else { return .userDefault }
        return .newChatDefault(modelId: newChatDefaultSelection?.modelId)
    }

    private var newChatDefaultReasoningEffort: AIChatReasoningEffort? {
        newChatDefaultSelection?.reasoningEffort(onModelId: persistedModelId)
    }

    /// Before `/models` loads, only the new-chat default's own effort is known to fit the model it names.
    private var newChatDefaultReasoningEffortBeforeModelsLoad: AIChatReasoningEffort? {
        guard pickedReasoningEffort == nil else { return nil }
        return newChatDefaultSelection?.reasoningEffort(onModelId: currentModelId)
    }

    /// Sent only while new chats start on the default. Every prompt from this input opens a new chat.
    private var newChatModelPixelParameters: DuckAINewChatModelPixelParameters? {
        guard newChatDefaults != nil else { return nil }
        return DuckAINewChatModelPixelParameters(sentModelId: effectiveModelId,
                                                 sentReasoningEffort: effectiveReasoningEffort?.rawValue,
                                                 isModelPicked: modelPick.modelId != nil,
                                                 pickedReasoningEffort: pickedReasoningEffort?.rawValue,
                                                 newChatDefault: newChatDefaultSelection,
                                                 isImageGeneration: isImageGenerationMode)
    }

    /// Clears the model pick if it's no longer available or accessible.
    private func clearStaleModelSelectionIfNeeded() {
        guard let selectedId = modelPick.modelId else { return }
        if !models.contains(where: { $0.id == selectedId && $0.entityHasAccess }) {
            modelPick.modelId = nil
            modelPick.modelShortName = nil
        }
    }

    /// Clears the persisted reasoning effort if the current model no longer supports it, or if
    /// the persisted raw value doesn't map to a known `AIChatReasoningEffort` case. Runs after
    /// models are fetched, so a stale value persisted against an older model list doesn't linger
    /// and get attached to future prompts.
    private func clearStaleReasoningEffortIfNeeded() {
        guard let effort = pickedReasoningEffort else {
            // Wipe any unknown raw value we couldn't decode into the enum.
            if modelPick.reasoningEffort != nil {
                modelPick.reasoningEffort = nil
            }
            return
        }
        if !selectedModelReasoningEfforts.contains(effort) {
            modelPick.reasoningEffort = nil
        }
    }

    /// The model ID to include in the prompt: the pick, else the new-chat default. `nil` lets
    /// the backend choose (flag off and nothing picked, or models not loaded yet).
    var currentModelId: String? {
        modelPick.modelId ?? newChatDefaultSelection?.modelId
    }

    /// The cached short name of the picked model, available before models are fetched.
    var cachedModelShortName: String? {
        modelPick.modelShortName
    }

    /// Whether the currently selected model supports image upload.
    /// Returns true when models are unavailable (conservative default — image button remains visible).
    var selectedModelSupportsImageUpload: Bool {
        guard !models.isEmpty else { return true }
        return models.first(where: { $0.id == persistedModelId })?.supportsImageUpload ?? true
    }

    /// Whether the currently selected model supports the WebSearch tool.
    /// Returns true when models are unavailable (conservative default — Web Search menu item
    /// remains visible until the model list is known).
    var selectedModelSupportsWebSearch: Bool {
        guard !models.isEmpty else { return true }
        return models.first(where: { $0.id == persistedModelId })?.supportsTool(.webSearch) ?? true
    }

    /// Whether the currently selected model supports the GenerateImage tool.
    /// Returns true when models are unavailable (conservative default — Create Image menu item
    /// remains visible until the model list is known).
    var selectedModelSupportsImageGeneration: Bool {
        guard !models.isEmpty else { return true }
        return models.first(where: { $0.id == persistedModelId })?.supportsTool(.imageGeneration) ?? true
    }

    /// Image formats supported by the currently selected model (e.g. ["png", "jpeg", "webp"]).
    /// Returns a default set when models are unavailable.
    var selectedModelImageFormats: [String] {
        guard !models.isEmpty else { return ["png", "jpeg", "webp"] }
        return models.first(where: { $0.id == persistedModelId })?.supportedImageFormats ?? ["png", "jpeg", "webp"]
    }

    /// Fallback caps used until the API limits load (or when the endpoint omits them). These match
    /// the values previously hardcoded here, so a missing-limits state degrades to prior behaviour.
    static let fallbackMaxImageAttachments: Int = 3
    static let fallbackMaxFileAttachments: Int = 3

    /// Maximum images the omnibar accepts for a submission. The omnibar starts a *new* chat, so a
    /// submission is a single turn — the per-turn limit governs (bounded by the per-conversation
    /// limit as a safety net). Falls back to 3 until limits load.
    var maxImageAttachments: Int {
        guard let images = attachmentLimits?.images else { return Self.fallbackMaxImageAttachments }
        return max(0, min(images.maxPerTurn, images.maxPerConversation))
    }
    /// One above the cap — the picker / `addImageAttachmentToActiveTab` allow exactly one over
    /// so the user gets a visible "you've gone over" cue and the error label has something to
    /// anchor against. Submit blocks while in that state.
    var imageAttachmentsDisplayCap: Int { maxImageAttachments + 1 }

    /// Maximum file (PDF etc.) attachments per conversation. Files have no per-turn limit, so the
    /// per-conversation value applies directly. Falls back to 3 until limits load.
    var maxFileAttachments: Int {
        attachmentLimits?.files.maxPerConversation ?? Self.fallbackMaxFileAttachments
    }
    var fileAttachmentsDisplayCap: Int { maxFileAttachments + 1 }

    /// Hardcoded cap on tabs attached as page context (not backend-driven, unlike images/files).
    static let maxTabAttachments: Int = 3
    /// One over the cap, mirroring the image/file display cap.
    var tabAttachmentsDisplayCap: Int { Self.maxTabAttachments + 1 }

    var isActiveTabAttachmentsFull: Bool {
        activeTabAttachments.count >= Self.maxTabAttachments
    }

    /// A tab PDF the selected model hides is neither shown nor sent, so it doesn't count here.
    var hasExcessTabAttachments: Bool {
        activeTabAttachments.filter { !isHiddenByModel(.tab($0)) }.count > Self.maxTabAttachments
    }

    /// Whether the currently selected model supports file (PDF etc.) upload.
    /// Returns `false` conservatively when models are unavailable — file upload is opt-in per model
    /// and the file picker should stay hidden until we know the model can accept it.
    var selectedModelSupportsFileUpload: Bool {
        guard !models.isEmpty else { return false }
        return models.first(where: { $0.id == persistedModelId })?.supportsFileUpload ?? false
    }

    /// File types supported by the currently selected model (e.g. ["pdf"]). Empty when files
    /// aren't supported.
    var selectedModelSupportedFileTypes: [String] {
        guard !models.isEmpty else { return [] }
        return models.first(where: { $0.id == persistedModelId })?.supportedFileTypes ?? []
    }

    /// The address bar checks each file's type against the model; other surfaces, and the flag off, keep the old rule.
    private var checksFileTypesForModel: Bool {
        surface == .addressBar && featureFlagger.isFeatureOn(.aiChatPageContextErrors)
    }

    /// Without the type check, any file type passes once the model takes files, as before.
    private func selectedModelAcceptsFile(mimeType: String) -> Bool {
        guard checksFileTypesForModel else { return selectedModelSupportsFileUpload }
        return selectedModelSupportedFileTypes.contains(mimeType)
    }

    /// A picked file or tab PDF the selected model can't take stays in the draft, unseen and unsent, until a model that can is picked.
    func isHiddenByModel(_ attachment: AIChatPanelAttachment) -> Bool {
        switch attachment {
        case .file(let file):
            return !selectedModelAcceptsFile(mimeType: file.mimeType)
        case .tab(let tab):
            guard checksFileTypesForModel, let file = tab.pageRead?.file else { return false }
            return !selectedModelAcceptsFile(mimeType: file.mimeType)
        case .image, .pastedText:
            return false
        }
    }

    /// Shown while the selected model hides a file, in the address bar only; nil without the type check, where the file is dropped silently.
    var hiddenFileError: String? {
        guard activePanelAttachments.contains(where: isFileHiddenWithError) else { return nil }
        return UserText.aiChatAttachmentFileTypeNotSupportedByModel
    }

    /// Hidden by the type check, which explains itself with `hiddenFileError`; a file hidden the old way has no error.
    func isFileHiddenWithError(_ attachment: AIChatPanelAttachment) -> Bool {
        checksFileTypesForModel && isHiddenByModel(attachment)
    }

    /// Why a model picker row is disabled: `model` can't take some staged attachments, so picking it would drop them; address bar only.
    func unsupportedAttachmentsNotice(for model: AIChatModel) -> String? {
        guard checksFileTypesForModel else { return nil }
        var unsupported: Set<String> = []
        func checkFile(_ mimeType: String) {
            guard !model.supportedFileTypes.contains(mimeType) else { return }
            unsupported.insert(mimeType == AIChatPageContextData.pdfMIMEType ? UserText.aiChatPDFsNotSupportedByModel : UserText.aiChatFilesNotSupportedByModel)
        }
        // What the selected model already hides is lost under any model, so it disables none.
        for attachment in activePanelAttachments where !isHiddenByModel(attachment) {
            switch attachment {
            case .file(let file):
                checkFile(file.mimeType)
            case .tab(let tab):
                if let file = tab.pageRead?.file { checkFile(file.mimeType) }
            case .image:
                let isShown = selectedModelSupportsImageUpload || isImageGenerationMode
                if isShown && !model.supportsImageUpload { unsupported.insert(UserText.aiChatImagesNotSupportedByModel) }
            case .pastedText:
                break
            }
        }
        return unsupported.count > 1 ? UserText.aiChatAttachmentsNotSupportedByModel : unsupported.first
    }

    /// The currently selected model, or `nil` when models haven't loaded.
    var selectedModel: AIChatModel? {
        models.first(where: { $0.id == persistedModelId })
    }

    /// Builds a validator for the current model + limits against the supplied pending attachments.
    /// The omnibar is the entry point to a brand-new chat, so prior conversation usage is always
    /// zero — pending attachments are the whole picture.
    func makeAttachmentValidator(
        pendingImageCount: Int,
        pendingFiles: [AIChatAttachmentValidator.FileDescriptor],
        model: AIChatModel? = nil
    ) -> AIChatAttachmentValidator {
        AIChatAttachmentValidator(
            limits: attachmentLimits,
            model: model ?? selectedModel,
            usage: .zero,
            pendingImageCount: pendingImageCount,
            pendingFiles: pendingFiles,
            messages: Self.attachmentValidatorMessages
        )
    }

    static let attachmentValidatorMessages = AIChatAttachmentValidator.Messages(
        unsupportedFileType: UserText.aiChatAttachmentUnsupportedFileType,
        unavailable: UserText.aiChatAttachmentUnavailable,
        fileEncrypted: UserText.aiChatAttachmentFileEncrypted,
        fileUnreadable: UserText.aiChatAttachmentFileUnreadable,
        promptTooLong: UserText.aiChatAttachmentPromptTooLong,
        unsupportedFileTypeWithAccepted: { UserText.aiChatAttachmentUnsupportedFileType(acceptedFileTypes: $0) },
        fileCountLimit: { UserText.aiChatAttachmentFileCountLimit(maxFilesPerConversation: $0) },
        fileTooLarge: { UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: $0) },
        filesExceedTotalSizeLimit: { UserText.aiChatAttachmentFilesExceedTotalSizeLimit(maxTotalFileSizeMB: $0) },
        fileTooManyPages: { UserText.aiChatAttachmentFileTooManyPages(maxPagesPerFile: $0) },
        imageTurnLimit: { UserText.aiChatAttachmentImageTurnLimit(maxImagesPerTurn: $0) },
        imageCountLimit: { UserText.aiChatAttachmentImageCountLimit(maxImagesPerConversation: $0) }
    )

    /// Supported reasoning effort levels for the currently selected model. Unknown raw values
    /// returned by the backend are silently filtered out. This is the server-truth list — used to
    /// validate persisted selections and to gate what we attach to submissions, so a value the
    /// user actually picked still flows through unchanged (e.g. a stored `medium` keeps submitting
    /// `medium` even after the model gains `high` support).
    var selectedModelReasoningEfforts: [AIChatReasoningEffort] {
        models.first(where: { $0.id == persistedModelId })?.supportedReasoningEffort ?? []
    }

    /// Display-only variant of `selectedModelReasoningEfforts` for the picker menu. Picker
    /// buckets collapse to a single menu item when the model advertises both efforts in a
    /// bucket:
    /// - Fast maps to the first supported effort from `none`, then `minimal` — `.minimal` is
    ///   hidden when `.none` is also supported.
    /// - Extended Reasoning maps to the first supported effort from `high`, then `medium` —
    ///   `.medium` is hidden when `.high` is also supported.
    /// Submission and validation paths must use the un-deduped list so a previously-picked value
    /// (e.g. stored `.medium` or `.minimal`) keeps flowing to the backend unchanged.
    var pickerReasoningEfforts: [AIChatReasoningEffort] {
        var efforts = selectedModelReasoningEfforts
        if efforts.contains(.none), efforts.contains(.minimal) {
            efforts.removeAll { $0 == .minimal }
        }
        if efforts.contains(.high), efforts.contains(.medium) {
            efforts.removeAll { $0 == .medium }
        }
        return efforts
    }

    /// The effort the chip/checkmark should show for the persisted selection, mapping bucket
    /// equivalents (`.medium` → `.high`, `.minimal` → `.none`) so it matches what's submitted.
    /// Nil when the stored effort is gated above the tier, so the chip falls back to the accessible
    /// default — same guard as `effectiveReasoningEffort`.
    var displayedReasoningEffort: AIChatReasoningEffort? {
        guard let stored = selectedReasoningEffort,
              isReasoningEffortAccessible(stored) else { return nil }
        let efforts = pickerReasoningEfforts
        if efforts.contains(stored) { return stored }
        switch stored {
        case .medium where efforts.contains(.high): return .high
        case .minimal where efforts.contains(AIChatReasoningEffort.none): return AIChatReasoningEffort.none
        default: return nil
        }
    }

    func updateSelectedReasoningEffort(_ effort: AIChatReasoningEffort?) {
        modelPick.reasoningEffort = effort?.rawValue
    }

    // MARK: - Subscription gating

    /// Whether the selected model's `effort` is accessible to the current tier. Returns `true` when
    /// models haven't loaded, or the model has no per-effort gating metadata (`reasoningEffortAccess
    /// == nil` → graceful degradation, matching today's behavior for models that predate this field).
    func isReasoningEffortAccessible(_ effort: AIChatReasoningEffort) -> Bool {
        selectedModel?.isAccessible(effort) ?? true
    }

    /// The public tier required to unlock `effort` on the selected model, or `nil` when it's already
    /// accessible (or no model is selected).
    func requiredTier(for effort: AIChatReasoningEffort) -> AIChatModelPublicAccessTier? {
        guard let model = selectedModel, !model.isAccessible(effort) else { return nil }
        return model.lowestPublicAccessTier(for: effort)
    }

    enum ReasoningEffortSelectionOutcome: Equatable {
        case selected(AIChatReasoningEffort)
        /// The effort is gated at `requiredTier`. The caller is responsible for explaining the
        /// upsell (a confirmation dialog) before calling `presentSubscriptionUpsell(requiredTier:origin:)`
        /// — selecting a gated effort must not silently navigate away.
        case gated(requiredTier: AIChatModelPublicAccessTier)
    }

    /// Central handler for a reasoning-effort tap in the picker: selects it if accessible, otherwise
    /// reports the tier gating it. Never navigates or changes the selection for a gated effort.
    func handleReasoningEffortSelection(_ effort: AIChatReasoningEffort) -> ReasoningEffortSelectionOutcome {
        guard let requiredTier = requiredTier(for: effort) else {
            updateSelectedReasoningEffort(effort)
            return .selected(effort)
        }
        return .gated(requiredTier: requiredTier)
    }

    /// Routes a gated selection to the subscription flow. Called from the confirmation dialog's
    /// "Subscribe" action — both the model picker and the reasoning-effort picker show that dialog
    /// before navigating (per design review, neither surface navigates directly on a gated tap).
    func presentSubscriptionUpsell(requiredTier: AIChatModelPublicAccessTier, origin: SubscriptionFunnelOrigin) {
        subscriptionUpsellPresenter.routeGatedSelection(requiredTier: requiredTier, userTier: userTier, origin: origin)
    }

    /// The public tier required to unlock `model`, or `nil` when it's already accessible.
    func requiredTier(for model: AIChatModel) -> AIChatModelPublicAccessTier? {
        guard !model.entityHasAccess else { return nil }
        return model.lowestPublicAccessTier
    }

    /// Opens the subscription activation flow, for a user who already has a subscription (e.g.
    /// purchased on another device) and wants to sign in rather than purchase again.
    func presentSubscriptionActivationFlow() {
        subscriptionUpsellPresenter.presentSubscriptionActivation()
    }

    /// The model used for image-generation submissions: the selected model when it supports
    /// GenerateImage, otherwise the first accessible model that does. `nil` while models
    /// haven't loaded (or none supports the tool).
    ///
    /// Resolving the model natively matters: a handoff without `modelId` makes the duck.ai
    /// page fall back to its own saved model, which may not support image generation (e.g.
    /// Mistral) — the chat then starts on that model and no image is produced.
    var imageGenerationModel: AIChatModel? {
        if let selectedModel, selectedModel.supportsTool(.imageGeneration) {
            return selectedModel
        }
        return AIChatModel.preferredImageGenerationModel(in: models)
    }

    private func switchToImageGenerationModelIfNeeded() -> AIChatCreateImageModelSwitchNotice? {
        guard isUpdatedCreateImageEnabled,
              let previousModel = selectedModel,
              !previousModel.supportsTool(.imageGeneration) else {
            return nil
        }

        guard let fallbackModel = imageGenerationModel else {
            pixelHandler.fire(.createImageUnavailable)
            return nil
        }

        updateSelectedModel(fallbackModel.id)
        let notice = AIChatCreateImageModelSwitchNotice(previousModel: previousModel, newModel: fallbackModel)
        pixelHandler.fire(.createImageModelSwitched(
            fromModelId: previousModel.id,
            toModelId: fallbackModel.id,
            fromModelPrivacyPreserving: notice.previousModelHasExtraPrivacyProtections
        ))
        return notice
    }

    /// The model ID to use for the current submission. In image-generation mode an
    /// image-capable model is sent explicitly, matching iOS.
    var effectiveModelId: String? {
        isImageGenerationMode ? imageGenerationModel?.id : currentModelId
    }

    /// The mode to include in the prompt payload. Only used as the image-generation fallback
    /// when no image-capable model could be resolved (models not loaded) — the duck.ai page
    /// then routes the request itself.
    var effectiveMode: String? {
        isImageGenerationMode && imageGenerationModel == nil ? AIChatNativePrompt.imageGenerationMode : nil
    }

    /// The tool choice to include in the prompt payload (e.g., ["GenerateImage"], ["WebSearch"]).
    var effectiveToolChoice: [String]? {
        if isImageGenerationMode {
            return imageGenerationModel != nil ? [AIChatRAGTool.imageGeneration.rawValue] : nil
        }
        return isWebSearchMode ? [AIChatRAGTool.webSearch.rawValue] : nil
    }

    /// The reasoning effort to attach to the submission, or nil when it no longer applies (flag off,
    /// image-gen mode, unsupported by the model, or gated above the tier). The tier check catches a
    /// persisted effort that outlived a downgrade: still supported so not cleared as stale, but no
    /// longer accessible — submitting it would fail on the server.
    var effectiveReasoningEffort: AIChatReasoningEffort? {
        guard !isImageGenerationMode else { return nil }
        guard !models.isEmpty else { return newChatDefaultReasoningEffortBeforeModelsLoad }
        guard let effort = selectedReasoningEffort,
              selectedModelReasoningEfforts.contains(effort),
              isReasoningEffortAccessible(effort) else { return nil }
        return effort
    }

    func updateSelectedModel(_ modelId: String) {
        modelPick.modelId = modelId
        modelPick.modelShortName = models.first(where: { $0.id == modelId })?.shortName
        // The newly selected model may not support the previously persisted reasoning effort.
        // Clearing here keeps stale-effort handling in one place (see `clearStaleReasoningEffortIfNeeded`).
        clearStaleReasoningEffortIfNeeded()
        deactivateWebSearchIfUnsupported()
        deactivateImageGenerationIfUnsupported()
        onSelectedModelChanged?()
    }

    /// Clears Web Search mode if the currently selected model doesn't support the WebSearch tool.
    /// Submitting a web-search prompt to an unsupported model fails on the duck.ai page, so the
    /// mode must not remain active across a switch into such a model.
    private func deactivateWebSearchIfUnsupported() {
        guard isWebSearchMode, !selectedModelSupportsWebSearch else { return }
        activeToolMode = nil
    }

    /// Clears image-generation mode if the currently selected model doesn't support the
    /// GenerateImage tool. Mirrors `deactivateWebSearchIfUnsupported` so the tool can't stay
    /// armed for a model that can't generate images (e.g. Mistral).
    private func deactivateImageGenerationIfUnsupported() {
        guard isImageGenerationMode, !selectedModelSupportsImageGeneration else { return }
        activeToolMode = nil
    }

    /// Updates the current text being typed by the user
    /// - Parameter text: The new text value
    func updateText(_ text: String) {
        currentText = text
        if !isUpdatingFromSharedState {
            draftStore?.updateText(text, markInteraction: true)
        }
    }

    /// From a submit until its attachments are cleared: the input is already empty, but the draft is being sent.
    private(set) var isSubmitting = false

    /// Fires after `fillPrompt` replaced the text, with the range for the text view to select.
    let promptFills = PassthroughSubject<NSRange, Never>()

    /// The chip that filled the input. Outlives edits to the text, so a prompt sent after one still counts.
    /// Lives in the draft store so a tab switch or Search toggle that restores the text keeps it.
    var filledPromptSuggestion: PromptSuggestionRef? { draftStore?.filledPromptSuggestion }

    /// Fires when a prompt is sent while `filledPromptSuggestion` is set.
    var onPromptSubmittedFromSuggestion: ((PromptSuggestionRef) -> Void)?

    private func reportFilledPromptSuggestion() {
        guard let suggestion = filledPromptSuggestion else { return }
        onPromptSubmittedFromSuggestion?(suggestion)
        draftStore?.filledPromptSuggestion = nil
    }

    func fillPrompt(_ text: String, selecting selection: NSRange, from suggestion: PromptSuggestionRef? = nil) {
        updateText(text)
        draftStore?.filledPromptSuggestion = suggestion
        promptFills.send(selection)
    }

    /// Persists the prompt text view's cursor position / selection to the current tab's shared state so it
    /// can be restored when the panel is re-activated (tab switch, refocus).
    func updateSelection(_ range: NSRange) {
        draftStore?.updateSelection(range)
    }

    /// The cursor position / selection range currently persisted for this tab, or `nil` if none.
    var currentSelectionRange: NSRange? {
        draftStore?.selectionRange
    }

    /// Persists the Duck.ai image attachments for the current tab so they survive tab switches.
    /// Called by the container VC whenever the attachment list changes (add, remove, resize-complete replacement).
    func persistAttachmentsToActiveTab(_ attachments: [AIChatImageAttachment]) {
        draftStore?.setAIChatAttachments(attachments)
    }

    /// Persists the Duck.ai tab attachments (Attach Page Content) for the current tab so they survive tab switches.
    /// Called by the container VC whenever the tab attachment list changes (toggle from menu, removal from carousel).
    func persistTabAttachmentsToActiveTab(_ attachments: [AIChatTabAttachment]) {
        draftStore?.setAIChatTabAttachments(attachments)
        attachedTabsTracker.trackAttachments(of: draftStore)
    }

    /// The tab attachments persisted for the current tab, or an empty list if none / no shared state.
    var activeTabAttachments: [AIChatTabAttachment] {
        draftStore?.aiChatTabAttachments ?? []
    }

    /// The unified, insertion-ordered attachments list for the current tab — both image
    /// uploads and page-content tabs interleaved in the order the user attached them.
    var activePanelAttachments: [AIChatPanelAttachment] {
        draftStore?.aiChatPanelAttachments ?? []
    }

    /// Toggles whether a tab is attached to the current tab's prompt:
    /// adds the attachment if absent, removes it if already present (matched by `id`).
    /// Persists the resulting list to shared state — the unified-attachments publisher then
    /// fires `onActiveTabPanelAttachmentsChanged`, which drives the carousel.
    func toggleTabAttachment(_ attachment: AIChatTabAttachment) {
        var current = activeTabAttachments
        if let index = current.firstIndex(where: { $0.id == attachment.id }) {
            current.remove(at: index).pageRead?.isCancelled = true
        } else {
            // Allow one over the cap (for the over-limit cue); block beyond.
            guard current.count < tabAttachmentsDisplayCap else { return }
            current.append(attachment)
            prewarmAttachedTab(id: attachment.id)
        }
        persistTabAttachmentsToActiveTab(current)
    }

    /// Starts loading a just-attached tab whose page isn't loaded yet, so it's ready by submit time.
    /// Fire-and-forget: the submit path waits regardless, this just keeps it off the critical path.
    private func prewarmAttachedTab(id: String) {
        guard let originTabCollection = origin?.originTabCollectionViewModel,
              let resolved = AIChatTabPickerSource.materializeAttachableTab(withId: id, forOrigin: originTabCollection, in: Application.appDelegate.windowControllersManager),
              resolved.needsLoad else {
            return
        }
        resolved.tab.reload()
    }

    /// Attach/detach from a picker, whose rows are a snapshot: a tab closed since it was taken, or
    /// one that has since left the page the row showed, is no longer the thing the user picked.
    /// Returns whether the attachments changed, so callers can skip their pixel when nothing did.
    @discardableResult
    func togglePickedTabAttachment(_ attachment: AIChatTabAttachment) -> Bool {
        if pendingTabReads.contains(where: { $0.store === draftStore && $0.attachment.id == attachment.id }) {
            // Picked again before its read finished: nothing was attached, so cancel quietly (R8).
            cancelPendingPicks { $0.store === draftStore && $0.attachment.id == attachment.id }
            return true
        }
        guard !activeTabAttachments.contains(where: { $0.id == attachment.id }) else {
            toggleTabAttachment(attachment)
            return true
        }
        let offered = openTabsForOmnibarPicker().first(where: { $0.id == attachment.id })
        guard let stillOffered = offered, stillOffered.url == attachment.url else {
            // Every picker works from a snapshot, so say why the pick didn't take rather than
            // leaving the click looking ignored.
            if offered == nil, featureFlagger.isFeatureOn(.aiChatPageContextErrors) {
                onTabReadFinished?(.unreadable(.tabEvicted))
            } else {
                onAttachmentValidationFailed?(UserText.aiChatAttachTabsStaleSelection)
            }
            return false
        }
        return attachPickedTab(stillOffered)
    }

    /// Attaches a validated pick. With page context errors on, the page is read first and the chip
    /// appears only once that read succeeds, so Send can reuse the content.
    /// Returns whether the pick was taken: with the flag on, a pick beyond the cap is refused.
    @discardableResult
    func attachPickedTab(_ attachment: AIChatTabAttachment) -> Bool {
        guard featureFlagger.isFeatureOn(.aiChatPageContextErrors) else {
            toggleTabAttachment(attachment)
            return true
        }
        guard let draftStore, pickedTabAttachments.count < tabAttachmentsDisplayCap else { return false }
        pickCount += 1
        let pick = startingPageRead(of: attachment, in: draftStore, pickOrder: pickCount)
        pendingTabReads.append(PendingTabRead(store: draftStore, attachment: pick, resetCount: draftStore.resetCount))
        return true
    }

    /// The active draft's chips plus the picks still being read, which pickers show as attached.
    var pickedTabAttachments: [AIChatTabAttachment] {
        activeTabAttachments + (draftStore.map(pendingPicks(in:)) ?? [])
    }

    private func pendingPicks(in store: DuckAIPromptDraftStoring) -> [AIChatTabAttachment] {
        pendingTabReads.filter { $0.store === store }.map(\.attachment)
    }

    /// Their reads then finish silently and no longer hold a waiting Send.
    private func cancelPendingPicks(where shouldCancel: (PendingTabRead) -> Bool) {
        pendingTabReads.removeAll { pick in
            guard shouldCancel(pick) else { return false }
            pick.attachment.pageRead?.isCancelled = true
            return true
        }
    }

    /// A copy of `attachment` carrying a started read, which reports back for `store` when it finishes.
    private func startingPageRead(of attachment: AIChatTabAttachment,
                                  in store: any DuckAIPromptDraftStoring,
                                  pickOrder: Int? = nil) -> AIChatTabAttachment {
        let read = AIChatTabPageRead(pickOrder: pickOrder) { [weak self, weak store] read in
            guard let self else { return .failure(.unreadable(.tabEvicted)) }
            let outcome = Self.tabReadOutcome(await self.readPage(of: attachment))
            // Kept with the flag off too, so a PDF read during a flip still counts once the flag is back on.
            if case .success(let context) = outcome {
                read.file = await Self.pdfFile(in: context)
            }
            // Committed before the read reports, so a waiting Send sees the outcome the chip got.
            let finalOutcome = self.tabReadFinished(read, of: attachment.id, outcome: outcome, in: store)
            // A file:// page is never attachable, so its empty read is no extraction failure.
            if case .failure(.unreadable(let reason)) = finalOutcome, !attachment.url.isFileURL,
               self.featureFlagger.isFeatureOn(.aiChatPageContextErrors) {
                // Off the read: asking the tab can wait on its web view, and Send waits on this read.
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.pixelHandler.fire(.tabReadFailed(reason: reason, isDocument: await self.isDocumentTab(attachment)))
                }
            }
            return finalOutcome
        }
        return attachment.withPageRead(read)
    }

    /// Inspected off the main actor, as a picked file is.
    private nonisolated static func pdfFile(in context: AIChatPageContextData) async -> AIChatAttachmentValidator.FileDescriptor? {
        guard context.mimeType == AIChatPageContextData.pdfMIMEType, let base64 = context.data else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let data = Data(base64Encoded: base64) ?? Data()
            let inspection = AIChatPDFInspector.inspect(data: data, mimeType: AIChatPageContextData.pdfMIMEType)
            return AIChatAttachmentValidator.FileDescriptor(mimeType: AIChatPageContextData.pdfMIMEType,
                                                            fileSizeBytes: data.count,
                                                            pageCount: inspection.pageCount,
                                                            isEncrypted: inspection.isEncrypted)
        }.value
    }

    private func readPage(of attachment: AIChatTabAttachment) async -> AIChatPageContextRead {
        if let tabPageReader {
            return await tabPageReader(attachment)
        }
        guard let originTabCollection = origin?.originTabCollectionViewModel else { return .failed(.tabEvicted) }
        let windowControllersManager = Application.appDelegate.windowControllersManager
        // One deadline for the whole read: the load wait and the collect inside each have their own.
        let firstToFinish = AsyncStream<AIChatPageContextRead> { continuation in
            Task { @MainActor in
                continuation.yield(await AIChatUserScriptHandler.readPageContext(forTabId: attachment.id,
                                                                                 origin: originTabCollection,
                                                                                 in: windowControllersManager,
                                                                                 failsOnNavigationError: true))
            }
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                continuation.yield(.failed(.timeout))
            }
        }
        for await read in firstToFinish {
            return read
        }
        return .failed(.timeout)
    }

    /// A failed read doesn't say whether the page was a PDF, so ask the tab.
    private func isDocumentTab(_ attachment: AIChatTabAttachment) async -> Bool {
        guard tabPageReader == nil, featureFlagger.isFeatureOn(.aiChatPdfPageContext),
              let originTabCollection = origin?.originTabCollectionViewModel,
              let resolved = AIChatTabPickerSource.materializeAttachableTab(withId: attachment.id,
                                                                            forOrigin: originTabCollection,
                                                                            in: Application.appDelegate.windowControllersManager) else { return false }
        return DocumentPageContextProvider.isSupportedDocument(mimeType: await resolved.tab.webView.mimeType, url: attachment.url)
    }

    /// An injected reader has no real tabs to look up.
    private func isTabOpen(id: String) -> Bool {
        guard tabPageReader == nil else { return true }
        guard let originTabCollection = origin?.originTabCollectionViewModel else { return false }
        return AIChatTabPickerSource.materializeAttachableTab(withId: id,
                                                              forOrigin: originTabCollection,
                                                              in: Application.appDelegate.windowControllersManager) != nil
    }

    static func tabReadOutcome(_ read: AIChatPageContextRead) -> AIChatTabPageRead.Outcome {
        switch read {
        case .read(let context) where context.hasAttachedPage:
            return .success(context)
        case .read:
            return .failure(.unreadable(.emptyContent))
        case .tooLarge:
            return .failure(.tooLarge)
        case .failed(let reason):
            return .failure(.unreadable(reason))
        }
    }

    private func tabReadFinished(_ read: AIChatTabPageRead,
                                 of tabId: String,
                                 outcome: AIChatTabPageRead.Outcome,
                                 in store: (any DuckAIPromptDraftStoring)?) -> AIChatTabPageRead.Outcome {
        let pending = pendingTabReads.firstIndex { $0.attachment.pageRead === read }.map { pendingTabReads.remove(at: $0) }
        guard let store else { return outcome }
        // The draft was cleared (navigation, Esc twice) while this pick was read: its chip must not come back.
        if let pending, pending.resetCount != store.resetCount {
            read.isCancelled = true
            return outcome
        }
        let pick = pending?.attachment
        // Flipped off mid-read: the pick attaches as it would with the flag off, and nothing is reported.
        let isFlagOn = featureFlagger.isFeatureOn(.aiChatPageContextErrors)
        // The tab may have closed while it was read.
        var outcome: AIChatTabPageRead.Outcome = isFlagOn && (try? outcome.get()) != nil && !isTabOpen(id: tabId)
            ? .failure(.unreadable(.tabEvicted)) : outcome
        if isFlagOn, case .success = outcome, let error = fileValidationError(of: read, tabId: tabId, isPick: pick != nil, in: store) {
            outcome = .failure(.invalidFile(error))
        }
        var current = store.aiChatTabAttachments
        if let pick {
            let attaches = !isFlagOn || (try? outcome.get()) != nil
            if attaches, !current.contains(where: { $0.id == pick.id }), current.count < tabAttachmentsDisplayCap {
                let laterPick = current.firstIndex { ($0.pageRead?.pickOrder ?? 0) > (read.pickOrder ?? 0) }
                current.insert(pick, at: laterPick ?? current.endIndex)
                store.setAIChatTabAttachments(current)
                attachedTabsTracker.trackAttachments(of: store)
            }
        } else {
            // Cancelled, detached, re-attached or navigated away since: this read no longer describes a chip.
            guard isFlagOn, current.contains(where: { $0.pageRead === read }) else { return outcome }
            if case .failure = outcome {
                store.setAIChatTabAttachments(current.filter { $0.pageRead !== read })
                attachedTabsTracker.trackAttachments(of: store)
            }
        }
        if case .failure(.invalidFile(let error)) = outcome {
            pixelHandler.fire(.fileValidationFailed(reason: error.reason.rawValue))
        }
        if isFlagOn { reportTabRead(outcome, in: store) }
        if isFlagOn, store === draftStore, !isInputHidden, case .success = outcome,
           let tab = store.aiChatTabAttachments.first(where: { $0.pageRead === read }), isHiddenByModel(.tab(tab)) {
            onTabAttachedHidden?()
        }
        return outcome
    }

    /// Mirrors `addPickedAttachments`: limits reject the file outright, and a pick may go one over the count as a cue.
    private func fileValidationError(of read: AIChatTabPageRead,
                                     tabId: String,
                                     isPick: Bool,
                                     in store: any DuckAIPromptDraftStoring) -> AIChatAttachmentValidator.FileValidationError? {
        guard let file = read.file, let model = selectedModel(for: store), model.supportsFileUpload else { return nil }
        // The address bar hides a PDF the model's types exclude instead, so a switch back can bring it.
        if checksFileTypesForModel, !model.supportedFileTypes.contains(file.mimeType) { return nil }
        let others = fileDescriptors(in: store, excludingTab: tabId)
        if attachmentLimits != nil,
           let error = makeAttachmentValidator(pendingImageCount: store.aiChatAttachments.count, pendingFiles: others, model: model)
            .fileValidationError(for: file, enforceCount: false) {
            return error
        }
        guard isPick, others.count >= fileAttachmentsDisplayCap else { return nil }
        return AIChatAttachmentValidator.FileValidationError(
            reason: .countExceeded,
            message: UserText.aiChatAttachmentFileCountLimit(maxFilesPerConversation: maxFileAttachments)
        )
    }

    /// A read can finish after the user switched drafts, and each draft may pick its own model.
    private func selectedModel(for store: any DuckAIPromptDraftStoring) -> AIChatModel? {
        guard store !== draftStore, newChatDefaults != nil else { return selectedModel }
        let id = modelId(picked: store.aiChatModelPick.modelId)
        return models.first { $0.id == id }
    }

    private func reportTabRead(_ outcome: AIChatTabPageRead.Outcome, in store: any DuckAIPromptDraftStoring) {
        guard store === draftStore, !isInputHidden else { return }
        if case .failure(let failure) = outcome {
            onTabReadFinished?(failure)
        } else {
            onTabReadFinished?(nil)
        }
    }

    /// Holds Send until every attached or picked tab has been read. Returns false when Send may go ahead now.
    private func awaitTabReadsBeforeSubmit(sentWithAsk: Bool) -> Bool {
        guard featureFlagger.isFeatureOn(.aiChatPageContextErrors), let store = draftStore else { return false }
        // A second Send while this draft waits is dropped; the first one sends when the reads finish.
        guard storeAwaitingTabReads !== store else { return true }
        let picks = pendingPicks(in: store)
        guard !picks.isEmpty || !activeTabAttachments.allSatisfy({ $0.pageRead?.succeeded == true }) else { return false }
        // Tabs attached without a pick (restored drafts, a refresh to a new page) are read now.
        let attachments = activeTabAttachments.map { $0.pageRead == nil ? startingPageRead(of: $0, in: store) : $0 }
        persistTabAttachmentsToActiveTab(attachments)
        tabReadsWait?.cancel()
        storeAwaitingTabReads = store
        tabReadsWait = Task { [weak self] in
            var allSucceeded = true
            for attachment in attachments + picks {
                guard let read = attachment.pageRead, !read.isCancelled else { continue }
                if case .failure = await read.value, !read.isCancelled { allSucceeded = false }
            }
            guard let self, !Task.isCancelled else { return }
            self.tabReadsWait = nil
            self.storeAwaitingTabReads = nil
            let isFlagOn = self.featureFlagger.isFeatureOn(.aiChatPageContextErrors)
            guard allSucceeded || !isFlagOn, self.draftStore === store else { return }
            self.submit(sentWithAsk: sentWithAsk)
        }
        return true
    }

    /// Removes a tab attachment from the active tab's prompt, identified by `id`. No-op if not
    /// currently attached.
    func removeTabAttachmentFromActiveTab(id: String) {
        cancelPendingPicks { $0.store === draftStore && $0.attachment.id == id }
        var current = activeTabAttachments
        guard let index = current.firstIndex(where: { $0.id == id }) else { return }
        current.remove(at: index).pageRead?.isCancelled = true
        persistTabAttachmentsToActiveTab(current)
    }

    /// Image attachments persisted on the current tab. Empty when no tab is active.
    var activeImageAttachments: [AIChatImageAttachment] {
        draftStore?.aiChatAttachments ?? []
    }

    /// At or above the per-conversation image cap.
    var isActiveTabImageAttachmentsFull: Bool {
        activeImageAttachments.count >= maxImageAttachments
    }

    /// Strictly over the per-conversation image cap (one over, by `imageAttachmentsDisplayCap` design).
    var hasExcessActiveTabImageAttachments: Bool {
        activeImageAttachments.count > maxImageAttachments
    }

    /// Adds an image attachment to the active tab. Refused at displayCap, for a duplicate id, or
    /// with no active draft.
    /// - Returns: whether the attachment was added.
    @discardableResult
    func addImageAttachmentToActiveTab(_ attachment: AIChatImageAttachment) -> Bool {
        var current = activeImageAttachments
        guard current.count < imageAttachmentsDisplayCap,
              !current.contains(where: { $0.id == attachment.id }),
              let draftStore else { return false }
        current.append(attachment)
        draftStore.setAIChatAttachments(current)
        return true
    }

    /// Removes an image attachment from the active tab, identified by `id`. No-op if not
    /// currently attached.
    func removeImageAttachmentFromActiveTab(id: UUID) {
        guard let draftStore else { return }
        var current = draftStore.aiChatAttachments
        guard current.contains(where: { $0.id == id }) else { return }
        current.removeAll { $0.id == id }
        draftStore.setAIChatAttachments(current)
    }

    /// Replaces an image attachment in place — used when the resize task completes and swaps
    /// the placeholder for the resized `NSImage`. Just updates the data list; the carousel's
    /// `setAttachments` does the in-place thumbnail update by id.
    func replaceImageAttachmentInActiveTab(id: UUID, with newAttachment: AIChatImageAttachment) {
        guard let draftStore else { return }
        var current = draftStore.aiChatAttachments
        guard let index = current.firstIndex(where: { $0.id == id }) else { return }
        current[index] = newAttachment
        draftStore.setAIChatAttachments(current)
    }

    /// File attachments persisted on the current tab (PDFs etc.). Empty when no tab is active.
    var activeFileAttachments: [AIChatFileAttachment] {
        draftStore?.aiChatFileAttachments ?? []
    }

    /// Everything on the active tab that counts as a file and would be sent: picked files and, with page context errors on, tab PDFs.
    var activeFileDescriptors: [AIChatAttachmentValidator.FileDescriptor] {
        guard let draftStore else { return [] }
        let files = draftStore.aiChatFileAttachments.filter { !isHiddenByModel(.file($0)) }.map(AIChatAttachmentValidator.FileDescriptor.init)
        guard featureFlagger.isFeatureOn(.aiChatPageContextErrors) else { return files }
        return files + draftStore.aiChatTabAttachments.filter { !isHiddenByModel(.tab($0)) }.compactMap { $0.pageRead?.file }
    }

    private func fileDescriptors(in store: any DuckAIPromptDraftStoring,
                                 excludingTab tabId: String? = nil) -> [AIChatAttachmentValidator.FileDescriptor] {
        let files = store.aiChatFileAttachments.map(AIChatAttachmentValidator.FileDescriptor.init)
        guard featureFlagger.isFeatureOn(.aiChatPageContextErrors) else { return files }
        return files + store.aiChatTabAttachments.filter { $0.id != tabId }.compactMap { $0.pageRead?.file }
    }

    /// Persists the supplied file-attachment list onto the active tab's shared state. The
    /// publisher fires; the carousel re-renders.
    func persistFileAttachmentsToActiveTab(_ attachments: [AIChatFileAttachment]) {
        draftStore?.setAIChatFileAttachments(attachments)
    }

    /// Adds a file attachment to the active tab. No-op if at displayCap or if an attachment
    /// with the same id is already present. Mirrors `addImageAttachmentToActiveTab`'s
    /// defense-in-depth posture — the picker is the only caller today and gates on the cap
    /// before this runs, but a second guard here keeps every future caller (drag-and-drop,
    /// paste, restore paths, tests) safe from overshooting `fileAttachmentsDisplayCap`.
    func addFileAttachmentToActiveTab(_ attachment: AIChatFileAttachment) {
        var current = activeFileAttachments
        guard current.count < fileAttachmentsDisplayCap else { return }
        guard !current.contains(where: { $0.id == attachment.id }) else { return }
        current.append(attachment)
        persistFileAttachmentsToActiveTab(current)
    }

    /// Removes a file attachment from the active tab. No-op if not currently attached.
    func removeFileAttachmentFromActiveTab(id: UUID) {
        var current = activeFileAttachments
        guard current.contains(where: { $0.id == id }) else { return }
        current.removeAll { $0.id == id }
        persistFileAttachmentsToActiveTab(current)
    }

    /// Pasted-text attachments on the current tab, in paste order. Empty when no tab is active.
    var activePastedTexts: [AIChatPastedText] {
        draftStore?.aiChatPastedTexts ?? []
    }

    /// Stages a long paste as a pasted-text attachment instead of inserting it inline.
    /// - Returns: whether the text was attached; `false` means the caller should paste it inline.
    func attachPastedTextIfLong(_ text: String) -> Bool {
        guard isOmnibarToolsEnabled,
              isPasteTextEnabled,
              AIChatPromptLimits.current.convertsToPastedText(text),
              let draftStore else { return false }
        draftStore.setAIChatPastedTexts(draftStore.aiChatPastedTexts + [AIChatPastedText(content: text)])
        pixelHandler.fire(.pastedTextAttached)
        return true
    }

    /// The editor's state for a staged paste, or `nil` when it is gone. The footer measures the whole prompt,
    /// so it says how far over the limit the edited text would leave it. Save writes to the draft the editor
    /// opened on, even if another tab is selected meanwhile.
    func pastedTextEditorViewModel(id: UUID) -> AIChatPastedTextEditorViewModel? {
        guard let draftStore, let pastedText = draftStore.aiChatPastedTexts.first(where: { $0.id == id }) else { return nil }
        let openingLength = promptLength
        return AIChatPastedTextEditorViewModel(text: pastedText.content,
                                               otherCharacters: (openingLength?.count ?? 0) - pastedText.length,
                                               limit: { [weak self] in
            // Another tab's limit says nothing about this draft.
            guard let self, self.draftStore === draftStore else { return openingLength?.limit }
            return self.promptLength?.limit
        }) { [weak self] content in
            // Only a save that lands on a chip still in the draft counts as an edit.
            if let current = draftStore.aiChatPastedTexts.first(where: { $0.id == id }), current.content != content {
                self?.pixelHandler.fire(.pastedTextEdited)
            }
            Self.replacePastedTextContent(id: id, with: content, in: draftStore)
        }
    }

    private static func replacePastedTextContent(id: UUID, with content: String, in draftStore: DuckAIPromptDraftStoring) {
        let pastedTexts = draftStore.aiChatPastedTexts.map { $0.id == id ? AIChatPastedText(id: id, content: content) : $0 }
        draftStore.setAIChatPastedTexts(pastedTexts)
    }

    func removePastedTextFromActiveTab(id: UUID) {
        guard let draftStore else { return }
        draftStore.setAIChatPastedTexts(draftStore.aiChatPastedTexts.filter { $0.id != id })
    }

    private func clearPastedTextsIfDisabled() {
        guard !isPasteTextEnabled, let draftStore, !draftStore.aiChatPastedTexts.isEmpty else { return }
        draftStore.setAIChatPastedTexts([])
    }

    private func subscribeToPasteTextFlagChanges() {
        featureFlagger.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.clearPastedTextsIfDisabled() }
            .store(in: &cancellables)
    }

    /// UUID of the tab the omnibar is currently overlaid on, or `nil` when no tab is selected.
    /// Surfaced for tab pickers (both the "Attach Page Content" menu and the `@`-mention
    /// picker) so they can pin the current tab at the top and render its row with a
    /// "(Current Tab)" trailing badge.
    var currentTabUUID: String? {
        origin?.activeTabUUID
    }

    /// Returns the open browser tabs (pinned + regular) as candidate attachments, with native
    /// `NSImage` favicons resolved from the favicon manager. Used by the omnibar attach menu and
    /// the `@`-mention picker to populate their tab lists.
    ///
    /// - Note: tabs are sourced across windows via the shared `AIChatTabPickerSource`, using this
    /// controller's `tabCollectionViewModel` as the origin: a regular window surfaces tabs from all
    /// regular windows, while a Fire Window surfaces only its own tabs (Fire Windows are never
    /// pulled into a regular picker, and vice versa). Non-URL tabs and URLs ruled out by
    /// `AIChatTabMetadata.shouldExcludeFromTabPicker(_:)` are already filtered by the source.
    /// Internal testers who set a custom AI Chat URL via Debug → AI Chat → Set custom URL also get
    /// tabs at that host filtered out here — the shared helper only knows the hardcoded `duck.ai`
    /// host, so the omnibar checks the debug override too.
    ///
    /// The current tab (if it survives the filters) is hoisted to the front of the returned list
    /// so menus that pin "Current Tab" at the top get the right ordering for free.
    func openTabsForOmnibarPicker() -> [AIChatTabAttachment] {
        // Window-less surfaces have no origin to scope the picker to, so they offer no tabs.
        guard let originTabCollection = origin?.originTabCollectionViewModel else { return [] }

        let faviconManager = NSApp.delegateTyped.faviconManager
        // Resolve the custom-URL host once per pick — `keyedStoring` reads from UserDefaults
        // every access, so caching avoids hitting it per-tab.
        let debugURLSettings: any KeyedStoring<AIChatDebugURLSettings> = UserDefaults.standard.keyedStoring()
        let customAIChatURLHost = debugURLSettings.customURLHostname
        let candidates = AIChatTabPickerSource.attachableTabs(forOrigin: originTabCollection, in: Application.appDelegate.windowControllersManager)
            .enumerated()
            .sorted { lhs, rhs in
                let lhsDate = lhs.element.lastSelectedAt ?? .distantPast
                let rhsDate = rhs.element.lastSelectedAt ?? .distantPast
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                return lhs.offset < rhs.offset
            }
            .compactMap { _, tab -> AIChatTabAttachment? in
                guard case .url(let url, _, _) = tab.content else { return nil }
                if let customHost = customAIChatURLHost, !customHost.isEmpty, url.host == customHost {
                    return nil
                }
                let title = tab.title ?? url.host ?? ""
                let favicon = faviconManager.getCachedFavicon(for: url, sizeCategory: .small)?.image
                return AIChatTabAttachment(id: tab.uuid, title: title, url: url, favicon: favicon)
            }
        // Move the current tab to the front so the picker pins it on top.
        guard let currentTabUUID,
              let currentIndex = candidates.firstIndex(where: { $0.id == currentTabUUID }),
              currentIndex != 0 else {
            return candidates
        }
        var reordered = candidates
        let current = reordered.remove(at: currentIndex)
        reordered.insert(current, at: 0)
        return reordered
    }

    /// Esc, a click outside and a switch to another Duck.ai tab hide the input without `cleanup()`,
    /// which keeps the tab's draft.
    func inputHidden() {
        inputOutcomeMeasurement.inputClosed()
        defaultModelNudge.inputLeft()
        markInputHidden()
    }

    /// Hidden, the input reports no tab read, and a Send waiting for reads is dropped so it never sends unseen.
    private func markInputHidden() {
        isInputHidden = true
        tabReadsWait?.cancel()
        tabReadsWait = nil
        storeAwaitingTabReads = nil
    }

    func cleanup() {
        isCleaningUp = true
        defer { isCleaningUp = false }
        markInputHidden()
        // The draft may be cleared next, and a pick finishing after that would bring its chip back.
        if let draftStore { cancelPendingPicks { $0.store === draftStore } }
        currentText = ""
        activeToolMode = nil
        hasImageAttachments = false
        hasBeenActivated = false
        // Whatever the user was going to do about the card, they have now done it.
        usageWarningMeasurement.inputSessionEnded()
        inputOutcomeMeasurement.inputClosed()
        defaultModelNudge.inputLeft()
        usageWarningViewModel?.clear()
        suggestionsViewModel.clearAllChats()
        currentFetchTask?.cancel()
        currentFetchTask = nil
        modelsFetchTask?.cancel()
        modelsFetchTask = nil
        suggestionsReader?.tearDown()
    }

    // MARK: - Suggestion Navigation

    /// Moves selection to the next suggestion.
    /// - Returns: `true` if a suggestion was selected, `false` if navigation should continue to other UI elements.
    func selectNextSuggestion() -> Bool {
        guard isSuggestionsEnabled else { return false }
        return suggestionsViewModel.selectNext()
    }

    /// Moves selection to the previous suggestion.
    /// - Returns: `true` if selection changed, `false` if at the beginning (should return focus to text field).
    func selectPreviousSuggestion() -> Bool {
        guard isSuggestionsEnabled else { return false }
        return suggestionsViewModel.selectPrevious()
    }

    /// Submits the currently selected suggestion, if any.
    /// - Returns: `true` if a suggestion was submitted, `false` if no suggestion was selected.
    func submitSelectedSuggestion() -> Bool {
        guard isSuggestionsEnabled else { return false }

        if suggestionsViewModel.isViewAllChatsSelected {
            viewAllChats()
            currentText = ""
            return true
        }

        guard let selectedSuggestion = suggestionsViewModel.selectedSuggestion else {
            return false
        }
        delegate?.aiChatOmnibarController(self, didSelectSuggestion: selectedSuggestion)
        currentText = ""
        return true
    }

    /// Clears the current suggestion selection.
    func clearSuggestionSelection() {
        suggestionsViewModel.clearSelection()
    }

    /// Whether a suggestion is currently selected.
    var hasSuggestionSelected: Bool {
        suggestionsViewModel.selectedIndex != nil
    }

    // MARK: - Private Methods

    private func subscribeToDraftSource() {
        draftSource.currentDraftStorePublisher
            .sink { [weak self] store in
                guard let self else { return }
                let previousSelection = self.selectionSnapshot
                /// Cache the incoming store now so synchronous delegate chains driven off the same emission
                /// (e.g. AddressBarVC → MainVC → onOmnibarActivated) read it rather than the outgoing tab's.
                self.draftStore = store
                // The window's one input moved to another tab, which has not seen the nudge.
                self.defaultModelNudge.inputLeft()
                self.clearPastedTextsIfDisabled()
                self.notifySelectedModelChangedIfNeeded(since: previousSelection)
                self.subscribeToDraftStoreText(store)

                /// Restore the surface's draft. The `isUpdatingFromSharedState` guard stops the
                /// `$activeToolMode` sink writing the restored value straight back to the store.
                self.isUpdatingFromSharedState = true
                if let text = store?.text {
                    self.currentText = text
                }
                self.activeToolMode = store?.aiChatToolMode
                self.isUpdatingFromSharedState = false

                // The attachments publisher replays its current value on subscription, so this also
                // performs the initial restore — no separate restore call needed.
                self.panelAttachmentsCancellable = store?.panelAttachmentsPublisher
                    .sink { [weak self] panelAttachments in
                        self?.onActiveTabPanelAttachmentsChanged?(panelAttachments)
                    }
                self.attachedTabsTracker.trackAttachments(of: store)
                if store == nil {
                    // No store → empty carousel; nothing can deliver the empty value for us.
                    self.onActiveTabPanelAttachmentsChanged?([])
                }
            }
            .store(in: &cancellables)
    }

    private struct SelectionSnapshot: Equatable {
        let modelId: String
        let reasoningEffort: AIChatReasoningEffort?
    }

    private var selectionSnapshot: SelectionSnapshot {
        SelectionSnapshot(modelId: persistedModelId, reasoningEffort: selectedReasoningEffort)
    }

    /// A pick kept per draft changes with the draft, so the picker labels follow the selected tab.
    private func notifySelectedModelChangedIfNeeded(since previous: SelectionSnapshot) {
        guard selectionSnapshot != previous else { return }
        onSelectedModelChanged?()
    }

    private func clearModelPick(in submittedDraftStore: DuckAIPromptDraftStoring?) {
        guard let submittedDraftStore, submittedDraftStore.aiChatModelPick != .empty else { return }
        let previousSelection = selectionSnapshot
        submittedDraftStore.setAIChatModelPick(.empty)
        notifySelectedModelChangedIfNeeded(since: previousSelection)
    }

    private func subscribeToDraftStoreText(_ draftStore: DuckAIPromptDraftStoring?) {
        draftStoreCancellable?.cancel()
        draftStoreCancellable = nil

        guard let draftStore else { return }

        draftStoreCancellable = draftStore.textPublisher
            .sink { [weak self] newText in
                guard let self = self else { return }
                if self.currentText != newText && draftStore.hasUserInteractedWithText {
                    self.isUpdatingFromSharedState = true
                    self.currentText = newText
                    self.isUpdatingFromSharedState = false
                }
            }
    }

    func viewAllChats() {
        PixelKit.fire(AIChatPixel.aiChatViewAllChatsClicked, frequency: .dailyAndCount, includeAppVersionParameter: true)
        aiChatConversationSourceHandler.setData(.omnibarViewAllChats)
        aiChatTabOpener.openAIChatTab(with: .chatHistory, behavior: .newTab(selected: true))
    }

    /// Fallback when no window can host the modal: opens the customize URL in a tab.
    func openCustomizeResponses() {
        let url = AIChatURLParameters.nativeCustomizeModalURL(from: AIChatRemoteSettings().aiChatURL)
        aiChatConversationSourceHandler.setData(.omnibar)
        aiChatTabOpener.openAIChatTab(with: .url(url), behavior: .newTab(selected: true))
    }

    private var canSendImages: Bool {
        isImageGenerationMode || selectedModelSupportsImageUpload
    }

    /// Attachments that would ship with a submit, so a prompt with no text can still be sent.
    var hasSendableAttachments: Bool {
        (canSendImages && !activeImageAttachments.isEmpty)
            || activeFileAttachments.contains { !isHiddenByModel(.file($0)) }
            || activeTabAttachments.contains { !isHiddenByModel(.tab($0)) }
            || !activePastedTexts.isEmpty
            || (featureFlagger.isFeatureOn(.aiChatPageContextErrors) && draftStore.map { !pendingPicks(in: $0).isEmpty } == true)
    }

    /// Typed and pasted text measured against the prompt limit; `nil` while the paste-text flag is off,
    /// which leaves prompts unlimited.
    var promptLength: AIChatPromptLength? {
        guard isPasteTextEnabled else { return nil }
        return AIChatPromptLimits.current.evaluate(prompt: currentText,
                                                   pastedTexts: activePastedTexts,
                                                   hasImage: canSendImages && !activeImageAttachments.isEmpty,
                                                   maxCharactersWithImage: attachmentLimits?.images.maxInputCharsWithAttachments)
    }

    /// Characters over the prompt limit, or `nil` when the prompt fits.
    var promptOverLimitExcess: Int? {
        guard let promptLength, promptLength.isOverLimit else { return nil }
        return promptLength.count - promptLength.limit
    }

    /// Each picker allows one pick past its limit as a visible cue, so submitting stays held there.
    private var hasSubmitBlockingAttachmentExcess: Bool {
        if canSendImages && activeImageAttachments.count > maxImageAttachments {
            return true
        }
        if selectedModelSupportsFileUpload && activeFileDescriptors.count > maxFileAttachments {
            return true
        }
        // Unconditional, since tab cards render regardless of the picker flag.
        return hasExcessTabAttachments
    }

    /// Files accepted while `attachmentLimits` was nil were never validated, and the limits can change after a pick.
    private var fileSubmissionValidationError: AIChatAttachmentValidator.FileValidationError? {
        guard attachmentLimits != nil, selectedModelSupportsFileUpload else { return nil }

        var validated: [AIChatAttachmentValidator.FileDescriptor] = []
        for descriptor in activeFileDescriptors {
            let validator = makeAttachmentValidator(
                pendingImageCount: activeImageAttachments.count,
                pendingFiles: validated
            )
            // enforceCount off: the count limit keeps its one-over cue via `hasSubmitBlockingAttachmentExcess`.
            if let error = validator.fileValidationError(for: descriptor, enforceCount: false) {
                return error
            }
            validated.append(descriptor)
        }
        return nil
    }

    /// `sentWithAsk` is a send-button click rather than Return. Only that click accepts the Terms of Service,
    /// and only with the disclaimer on screen; the prompt carries it to the web app either way.
    func submit(sentWithAsk: Bool = false) {
        guard !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasSendableAttachments else {
            return
        }

        guard promptOverLimitExcess == nil, !hasSubmitBlockingAttachmentExcess else {
            return
        }

        if let error = fileSubmissionValidationError {
            pixelHandler.fire(.fileValidationFailed(reason: error.reason.rawValue))
            onAttachmentValidationFailed?(error.message)
            return
        }

        let trimmedText = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        // A staged paste turns a URL-like prompt into a question about the paste.
        if activePastedTexts.isEmpty, let navigableURL = classifyAsNavigableURL(trimmedText) {
            pixelHandler.fire(.urlSubmitted)
            currentText = ""
            delegate?.aiChatOmnibarController(self, didRequestNavigationToURL: navigableURL)
            return
        }

        if awaitTabReadsBeforeSubmit(sentWithAsk: sentWithAsk) {
            return
        }

        firePromptSubmissionPixels()
        // After the URL branch: navigating away is not a prompt spent against the allowance.
        usageWarningMeasurement.promptSubmitted()
        defaultModelNudge.promptSubmitted()
        inputOutcomeMeasurement.record(.promptSubmitted(sentWithAsk ? .button : .enter))
        termsOfServiceDisclaimer.acceptIfShown(sentWithAsk && isTermsOfServiceDisclaimerShown)
        onPromptSubmitted?()
        reportFilledPromptSuggestion()
        isSubmitting = true

        // Snapshot everything that could change between now and when the async submit Task
        // resumes. `await waitForAttachmentsReady?()` can take seconds for large images, and
        // `draftStore` is rebound on tab change — without the snapshot, every post-await
        // read would reflect whichever tab is active when the await resumes, not the tab the
        // user pressed submit on. That meant attachments from tab B could ship in the payload
        // for the prompt typed on tab A, and the `tabId`-stripping discriminator would be
        // computed against the wrong active tab.
        //
        // Snapshotting before the Task closure is the cheap fix: each capture is a value-type
        // copy (or a closure capture of the model state at submit time), so the task body
        // operates on a frozen view of "what the user actually clicked submit on".
        //
        // We intentionally do NOT re-check `isOmnibarTabPickerEnabled` inside the task. If the
        // privacy config remotely disables the omnibar tab picker between submit-click and
        // task resume, the in-flight `pageContext` payload still ships — the user expressed
        // clear intent before the flag flipped, and silently dropping attachments mid-submit
        // would be worse UX than the corner-case rollback. Surface gating still kicks in the
        // *next* time the user opens the omnibar.
        let modelId = effectiveModelId
        let mode = effectiveMode
        let toolChoice = effectiveToolChoice
        let reasoningEffort = effectiveReasoningEffort
        let snapshotImageAttachments: [AIChatImageAttachment] = canSendImages ? activeImageAttachments : []
        // Tab reads have all finished by now with page context errors on, so a tab PDF is known to be one.
        let snapshotTabAttachments: [AIChatTabAttachment] = activeTabAttachments.filter { !isHiddenByModel(.tab($0)) }
        let snapshotFileAttachments: [AIChatFileAttachment] = activeFileAttachments.filter { !isHiddenByModel(.file($0)) }
        let snapshotPastedTexts = activePastedTexts
        let snapshotActiveTabUUID: String? = origin?.activeTabUUID
        // Capture the *per-tab* shared text state reference itself, not just a copy of its
        // current attachments. The resize task writes the finalized image back into the same
        // tab's `aiChatAttachments` storage via this object; `self.draftStore` would
        // otherwise rebind to a different tab if the user tab-switches during the await, and
        // the post-resize lookup below would read from the wrong tab — losing the resized
        // bytes for the submission the user actually triggered.
        let snapshotDraftStore = draftStore
        let supportedImageFormats = selectedModelImageFormats

        Task { @MainActor in
            // Wait for any pending image resizes to complete. NOTE: the read of the *image
            // bytes* is deferred past this await because resize-replacement updates the same
            // `AIChatImageAttachment.id` in place — the snapshot captured the identity, the
            // resize finalizes the pixels.
            await waitForAttachmentsReady?()

            let postResizeImages: [AIChatImageAttachment] = snapshotImageAttachments.compactMap { attachment in
                // Re-read by id from the *submit-time* tab's shared state — the resize task
                // swapped the image instance on the same id, but possibly while the user
                // tab-switched away. Reading via `snapshotDraftStore` keeps us pinned
                // to the tab the user actually pressed submit on. If the attachment has been
                // removed in the meantime (shouldn't normally happen, but defend), fall back
                // to the pre-resize snapshot.
                snapshotDraftStore?.aiChatAttachments.first(where: { $0.id == attachment.id }) ?? attachment
            }
            let images = Self.nativePromptImages(from: postResizeImages, supportedFormats: supportedImageFormats)

            if !postResizeImages.isEmpty {
                pixelHandler.fire(.submittedWithImages(count: postResizeImages.count))
            }

            // Extract each picked tab's current `AIChatPageContextData` in parallel — same
            // per-tab extractor the sidebar's JS-bridge (`getAIChatTabContent`) uses, so the
            // page-content + favicon enrichment is byte-identical across both flows. Each
            // entry carries `tabId` so the duck.ai web app sees the discriminator (presence =
            // tab-picker context), except for the entry whose tab UUID matches the snapshot's
            // active tab: that one becomes the no-`tabId` form, i.e. "the page you're chatting
            // about", per the tech design.
            //
            // When there are no attached tabs we skip the `await` entirely — keeping the
            // submit Task linear in the common case.
            let pageContextPayload: AIChatPageContextPayload?
            if snapshotTabAttachments.isEmpty {
                pageContextPayload = nil
            } else {
                pageContextPayload = await self.extractPageContextsForOmnibarSubmit(
                    tabAttachments: snapshotTabAttachments,
                    activeTabUUID: snapshotActiveTabUUID,
                    promptStore: snapshotDraftStore
                )
                pixelHandler.fire(.submittedWithTabs(count: snapshotTabAttachments.count))
            }

            // Encode each `AIChatFileAttachment.data` as base64 for the JSON bridge.
            let files: [AIChatNativePrompt.NativePromptFile]? = snapshotFileAttachments.isEmpty ? nil : snapshotFileAttachments.map { attachment in
                AIChatNativePrompt.NativePromptFile(
                    data: attachment.data.base64EncodedString(),
                    fileName: attachment.fileName,
                    mimeType: attachment.mimeType
                )
            }
            if !snapshotFileAttachments.isEmpty {
                pixelHandler.fire(.submittedWithFiles(count: snapshotFileAttachments.count))
            }
            firePastedTextSubmitPixel(count: snapshotPastedTexts.count)

            let prompt = AIChatNativePrompt.queryPrompt(
                trimmedText,
                autoSubmit: true,
                toolChoice: toolChoice,
                attachments: AIChatPromptAttachments(images: images,
                                                     files: files,
                                                     textPasted: snapshotPastedTexts.isEmpty ? nil : snapshotPastedTexts.map(\.payload)),
                modelId: modelId,
                pageContext: pageContextPayload,
                mode: mode,
                reasoningEffort: reasoningEffort
            ).withTermsAccepted(sentWithAsk)

            if surface.routesSubmissionThroughHost {
                delegate?.aiChatOmnibarController(self, requestsSubmissionOf: trimmedText, payload: prompt)
            } else {
                aiChatConversationSourceHandler.setData(.omnibar)
                aiChatTabOpener.openAIChatTab(
                    with: .query(trimmedText, shouldAutoSubmit: true),
                    behavior: .currentTab
                )
                // Re-set prompt after tab opener to include images, files, tab attachments, model
                // selection, and mode (tab opener overwrites with a plain query).
                promptHandler.setData(prompt)
            }

            self.activeToolMode = nil
            // Cancel any in-flight image-resize tasks; the container VC owns those.
            onAttachmentsClearRequested?()
            // All attachment kinds live on shared state — clear each so the
            // `$aiChatPanelAttachments` publisher drives the carousel back to empty.
            self.persistAttachmentsToActiveTab([])
            self.persistTabAttachmentsToActiveTab([])
            self.persistFileAttachmentsToActiveTab([])
            if let snapshotDraftStore {
                snapshotDraftStore.setAIChatPastedTexts(snapshotDraftStore.aiChatPastedTexts.filter { !snapshotPastedTexts.contains($0) })
            }
            self.clearModelPick(in: snapshotDraftStore)
            self.isSubmitting = false
            delegate?.aiChatOmnibarControllerDidSubmit(self)
        }

        currentText = ""
    }

    private func firePastedTextSubmitPixel(count: Int) {
        guard count > 0 else { return }
        pixelHandler.fire(.submittedWithPastedText(count: count))
    }

    private func firePromptSubmissionPixels() {
        pixelHandler.fire(.promptSubmitted(newChatModel: newChatModelPixelParameters))

        switch activeToolMode {
        case .imageGeneration:
            if !selectedModelSupportsImageGeneration {
                pixelHandler.fire(.createImageSubmittedWithUnsupportedModel)
            }
            pixelHandler.fire(.imageGenerationSubmitted)
        case .webSearch:
            pixelHandler.fire(.webSearchSubmitted)
        case nil:
            break
        }
    }

    /// Eagerly extracts the page context for each omnibar-attached tab, returning a
    /// `AIChatPageContextPayload?` ready to attach to the prompt's top-level `pageContext`
    /// field. Empty list → `nil` (the field is omitted on the wire). Otherwise a
    /// `.multiple([...])` array preserving the carousel's insertion order, where each entry
    /// has `tabId` stamped EXCEPT the one whose tab matches the active tab (that one is
    /// stripped to the no-`tabId` form, marking it as "the page you're chatting about" per
    /// the tech design discriminator).
    ///
    /// Per-tab extraction runs in parallel (`withTaskGroup`). Each task resolves the tab by id via
    /// the shared cross-window source (scoped to this controller's window as origin) and **wakes a
    /// suspended tab** if needed so its content is extracted rather than dropped. Tabs that genuinely
    /// can't be loaded return `nil` and are dropped from the payload — same as the JS-bridge.
    @MainActor
    private func extractPageContextsForOmnibarSubmit(
        tabAttachments: [AIChatTabAttachment],
        activeTabUUID: String?,
        promptStore: (any DuckAIPromptDraftStoring)?
    ) async -> AIChatPageContextPayload? {
        guard !tabAttachments.isEmpty, let origin = origin?.originTabCollectionViewModel else { return nil }

        let windowControllersManager = Application.appDelegate.windowControllersManager
        let extracted: [(String, AIChatPageContextData?)] = await withTaskGroup(of: (String, AIChatPageContextData?).self) { group in
            for attachment in tabAttachments {
                let tabId: String = attachment.id
                let readAtAttach = featureFlagger.isFeatureOn(.aiChatPageContextErrors) ? try? attachment.pageRead?.outcome?.get() : nil
                group.addTask { @MainActor in
                    if let readAtAttach { return (tabId, readAtAttach) }
                    let ctx = await AIChatUserScriptHandler.extractPageContext(forTabId: tabId, origin: origin, in: windowControllersManager)
                    return (tabId, ctx)
                }
            }
            var results: [(String, AIChatPageContextData?)] = []
            for await pair in group {
                results.append(pair)
            }
            return results
        }

        // Stamp `tabId` on each successful extraction (or strip it if the entry matches the
        // active tab), then re-order to match the carousel's insertion order.
        // Extraction resolves the live tab, which may have navigated while the extraction ran, so
        // only attachments this submission made — and that are still attached — may ship.
        let submittedInstanceIDs = Dictionary(tabAttachments.map { ($0.id, $0.instanceID) }, uniquingKeysWith: { _, latest in latest })
        // Matched on instanceID, so a tab detached and reattached mid-submit is a different
        // attachment and its new page can't ride along with this prompt.
        let attachedNow = Set((promptStore?.aiChatTabAttachments ?? tabAttachments)
            .filter { submittedInstanceIDs[$0.id] == $0.instanceID }
            .map(\.id))
        var byId: [String: AIChatPageContextData] = [:]
        for (tabId, maybeContext) in extracted {
            guard let ctx = maybeContext, attachedNow.contains(tabId) else { continue }
            let stampedTabId: String? = (tabId == activeTabUUID) ? nil : tabId
            byId[tabId] = ctx.withTabId(stampedTabId)
        }
        let ordered: [AIChatPageContextData] = tabAttachments.compactMap { byId[$0.id] }
        return ordered.isEmpty ? nil : .multiple(ordered)
    }

    /// Converts image attachments to base64-encoded `NativePromptImage` values for the JS bridge.
    /// Encodes each image in a format the model supports. Prefers the source format when supported;
    /// otherwise falls back to the first supported format (typically PNG).
    private static func nativePromptImages(from attachments: [AIChatImageAttachment], supportedFormats: [String]) -> [AIChatNativePrompt.NativePromptImage]? {
        guard !attachments.isEmpty else { return nil }
        let lowercasedFormats = Set(supportedFormats.map { $0.lowercased() })

        let images = attachments.compactMap { attachment -> AIChatNativePrompt.NativePromptImage? in
            guard let tiffData = attachment.image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiffData) else {
                return nil
            }

            let ext = (attachment.fileName as NSString).pathExtension.lowercased()
            let resolvedFormat = resolveImageFormat(sourceExtension: ext, supportedFormats: lowercasedFormats)

            guard let data = bitmap.representation(using: resolvedFormat.fileType, properties: [:]) else {
                return nil
            }

            return AIChatNativePrompt.NativePromptImage(data: data.base64EncodedString(), format: resolvedFormat.formatString)
        }
        return images.isEmpty ? nil : images
    }

    private static func resolveImageFormat(sourceExtension: String, supportedFormats: Set<String>) -> (fileType: NSBitmapImageRep.FileType, formatString: String) {
        // Normalize extension aliases (e.g. "jpg" → "jpeg")
        let sourceFormat = canonicalFormatName(for: sourceExtension)

        // Use source format if the model supports it and we can encode it
        if supportedFormats.contains(sourceFormat), let fileType = bitmapFileType(for: sourceFormat) {
            return (fileType, sourceFormat)
        }

        // Fall back to the first supported format we can encode, in preference order
        let preferred = ["png", "jpeg", "gif", "bmp", "tiff"]
        for format in preferred where supportedFormats.contains(format) {
            if let fileType = bitmapFileType(for: format) {
                return (fileType, format)
            }
        }

        // Ultimate fallback
        return (.png, "png")
    }

    /// Normalizes file extensions to canonical format names used by the API.
    private static func canonicalFormatName(for extension: String) -> String {
        switch `extension` {
        case "jpg": return "jpeg"
        case "tif": return "tiff"
        default: return `extension`
        }
    }

    /// Maps a format name to NSBitmapImageRep.FileType, returning nil for formats
    /// that NSBitmapImageRep cannot encode (e.g. WebP).
    private static func bitmapFileType(for format: String) -> NSBitmapImageRep.FileType? {
        switch format {
        case "png": return .png
        case "jpeg": return .jpeg
        case "gif": return .gif
        case "bmp": return .bmp
        case "tiff": return .tiff
        default: return nil
        }
    }

    /// Checks if the input text is a navigable URL (not a search query).
    /// Returns the URL if it should be navigated to, nil if it should be treated as an AI chat query.
    /// Pre-filter: a URL cannot contain internal whitespace, so any multi-word prompt that happens to start
    /// with a URL (e.g. "https://example.com\nexplain this") is treated as a chat query. Without this the
    /// classifier (after URL construction strips the whitespace) would navigate to the concatenated string.
    private func classifyAsNavigableURL(_ text: String) -> URL? {
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        do {
            switch try Classifier.classify(input: text) {
            case .navigate(let url):
                return url
            case .search:
                return nil
            }
        } catch {
            return nil
        }
    }
}

// MARK: - Model Picker Content

/// A fully-resolved model-picker row so the view controller only maps it to an `NSMenuItem`.
enum AIChatModelPickerItem {
    case model(AIChatModel, subtitle: String? = nil, isSelected: Bool)
    case separator
    /// Muted, uppercase section title (no CTA) — used above the gated models section.
    case sectionHeader(title: String)
    /// `routesToUpsell` is false when the upsell is unavailable (kill switch, or a surface that
    /// doesn't support it) — the row still shows, but must not open the purchase dialog.
    case gatedModel(AIChatModel, routesToUpsell: Bool)
    /// Out of allowance rather than out of subscription: the row shows, greyed, and selects nothing.
    case unavailableModel(AIChatModel, isSelected: Bool)
}

/// A fully-resolved reasoning-effort row so the view controller only maps it to an `NSMenuItem`.
struct AIChatReasoningPickerItem {
    let effort: AIChatReasoningEffort
    let isSelected: Bool
    let isGated: Bool
    /// Title of the section this effort opens, set on the first gated effort only. `nil` when the
    /// upsell is unavailable — the divider still separates the section, just without a heading.
    let gatedSectionTitle: String?
    /// See `AIChatModelPickerItem.gatedModel`'s `routesToUpsell`.
    let routesToUpsell: Bool
}

extension AIChatOmnibarController {
    /// Resolved picker contents (accessible first, then the gated upsell section); owns the flag, copy, and ordering so the VC just renders.
    /// `freeModelsOnly` is the free-model CTA's chevron: advanced models are what it has run out of.
    /// `hidesGatedModels` is the usage card's chevron: it offers a way out of a spent allowance, so a
    /// row the user's plan can't pick has nothing to offer there.
    func modelPickerItems(selectedModelId: String?,
                          freeModelsOnly: Bool = false,
                          hidesGatedModels: Bool = false) -> [AIChatModelPickerItem] {
        let source = freeModelsOnly ? models.filter { !$0.isAdvanced } : models
        let (accessible, gated) = AIChatModelSectionBuilder.groupByAccess(models: source)
        // Recommended = backend-labelled models, shown first with the label as a subtitle.
        let (recommended, rest) = AIChatModelSectionBuilder.groupByRecommendationLabel(models: accessible)

        let advancedExhausted = isAdvancedModelUsageExhausted
        func item(for model: AIChatModel, subtitle: String? = nil) -> AIChatModelPickerItem {
            let isSelected = model.id == selectedModelId
            guard advancedExhausted, model.isAdvanced else {
                return .model(model, subtitle: subtitle, isSelected: isSelected)
            }
            return .unavailableModel(model, isSelected: isSelected)
        }

        var items: [AIChatModelPickerItem] = recommended.map { model in
            item(for: model, subtitle: AIChatPickerSectionCopy.subtitle(for: model.label))
        }
        items += rest.map { item(for: $0) }

        guard !gated.isEmpty, !freeModelsOnly, !hidesGatedModels, allowsSubscriptionUpsell else { return items }
        items.append(.separator)

        if isSubscriptionUpsellEnabled {
            items.append(.sectionHeader(title: AIChatPickerSectionCopy.gatedModelsHeader(userTier: userTier, isEligibleForFreeTrial: shouldOfferFreeTrial)))
        }

        items += gated.map { .gatedModel($0.model, routesToUpsell: isSubscriptionUpsellEnabled) }
        return items
    }

    /// Resolved reasoning-effort rows; owns the current-effort fallback and the
    /// flag/eligibility/tier decisions so the VC just renders.
    func reasoningPickerItems() -> [AIChatReasoningPickerItem] {
        // Falls back to the first (always-accessible) effort before models load, so the menu and
        // the chip agree on what's "current".
        let current = displayedReasoningEffort ?? pickerReasoningEfforts.first
        var items: [AIChatReasoningPickerItem] = []
        var titledGatedSection = false
        for effort in pickerReasoningEfforts {
            let requiredTier = requiredTier(for: effort)
            let isGated = requiredTier != nil
            if isGated && !allowsSubscriptionUpsell { continue }
            // Only the first gated effort heads the section.
            let sectionTitle = isGated && isSubscriptionUpsellEnabled && !titledGatedSection
                ? AIChatPickerSectionCopy.gatedEffortsHeader(requiredTier: requiredTier, userTier: userTier, isEligibleForFreeTrial: shouldOfferFreeTrial)
                : nil
            titledGatedSection = titledGatedSection || sectionTitle != nil
            items.append(AIChatReasoningPickerItem(
                effort: effort,
                isSelected: effort == current && !isGated,
                isGated: isGated,
                gatedSectionTitle: sectionTitle,
                routesToUpsell: isGated && isSubscriptionUpsellEnabled
            ))
        }
        return items
    }
}
