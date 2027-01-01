//
//  UnifiedToggleInputCoordinator.swift
//  DuckDuckGo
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
import BrowserServicesKit
import Combine
import BrowserUtilities
import DDGSync
import FeatureFlags_iOS
import os.log
import PrivacyConfig
import Subscription
import UIKit
import UniformTypeIdentifiers

// MARK: - State Types

enum InputTextState {
    case empty
    case prefilledSelected
    case userTyped
}

enum ExternalSubmissionType {
    case query
    case prompt
}

enum SubscriptionFlowSource {
    case modelPicker
    case reasoningPicker
}

enum UpsellFlowType: String {
    case purchase
    case upgrade
}

/// Who chose the model a chat opens with.
enum UTIOpeningModelOrigin {
    /// The user, through an entry point; it is kept as their pick.
    case user
    /// Onboarding: it applies to the onboarding chat only, and that chat's first prompt reports `onboarding`.
    case onboarding

    var persistsSelection: Bool { self == .user }
}

private struct PromptSubmissionConfiguration {
    let modelId: String?
    let reasoningEffort: AIChatReasoningEffort?
}

// MARK: - Subscription State

struct SubscriptionState {
    let userTier: AIChatUserTier
    let hasActiveSubscription: Bool

    static let free = SubscriptionState(userTier: .free, hasActiveSubscription: false)
}

// MARK: - Coordinator

@MainActor
final class UnifiedToggleInputCoordinator: NSObject, AIChatInputBoxHandling {

    private var attachmentPolicy: UTIAttachmentPolicy {
        UTIAttachmentPolicy(
            attachmentLimits: modelStore.attachmentLimits,
            attachmentUsage: attachmentUsage,
            pendingAttachments: attachmentsRetainedForDismiss ?? viewController.currentAttachments,
            model: modelStore.selectedModel,
            maximumTabAttachmentCount: maximumTabAttachmentCount,
            currentPageTabID: tabAttachmentSource?.currentTabID,
            isCurrentPageAttached: isCurrentPageSelected?() ?? false
        )
    }

    // MARK: - AIChatInputBoxHandling

    let didPressFireButton = PassthroughSubject<Void, Never>()
    let didPressNewChatButton = PassthroughSubject<Void, Never>()
    let didSubmitPrompt = PassthroughSubject<String, Never>()
    let didSubmitQuery = PassthroughSubject<String, Never>()
    let didPressStopGeneratingButton = PassthroughSubject<Void, Never>()
    let didPressCustomizeResponsesButton = PassthroughSubject<Void, Never>()
    let didChangeInputFocus = PassthroughSubject<Bool, Never>()

    var aiChatStatusPublisher: Published<AIChatStatusValue>.Publisher { $aiChatStatus }
    var aiChatInputBoxVisibilityPublisher: Published<AIChatInputBoxVisibility>.Publisher { $aiChatInputBoxVisibility }
    var isVoiceSessionActivePublisher: Published<Bool>.Publisher { $isVoiceSessionActive }
    var attachmentUsagePublisher: Published<AIChatAttachmentUsage?>.Publisher { $attachmentUsage }
    var persistedReasoningEffort: AIChatReasoningEffort? {
        modelStore.submissionReasoningEffort
    }
    private var promptSubmissionModelId: String? {
        hasSubmittedPrompt ? nil : persistedModelId
    }
    private var promptSubmissionConfiguration: PromptSubmissionConfiguration {
        PromptSubmissionConfiguration(
            modelId: promptSubmissionModelId,
            reasoningEffort: persistedReasoningEffort
        )
    }
    var voicePromptSubmissionConfiguration: (modelId: String?, reasoningEffort: AIChatReasoningEffort?) {
        let modelId = promptSubmissionModelId
        return (modelId, modelId == nil ? nil : modelStore.voicePromptReasoningEffort)
    }

    @Published var aiChatStatus: AIChatStatusValue = .unknown {
        didSet {
            let wasFromEarlierDocument = isAIChatStatusFromEarlierDocument
            isAIChatStatusFromEarlierDocument = false
            guard oldValue != aiChatStatus || wasFromEarlierDocument else { return }
            refreshNewChatState()
        }
    }
    /// The bound page committed a new document that hasn't reported its state yet. Kept apart from `aiChatStatus`,
    /// which feeds prompt telemetry and must only carry what a page reported.
    private var isAIChatStatusFromEarlierDocument = false
    @Published var aiChatInputBoxVisibility: AIChatInputBoxVisibility = .unknown {
        didSet {
            guard oldValue != aiChatInputBoxVisibility else { return }
            Logger.unifiedInputState.debug("aiChatInputBoxVisibility \(oldValue.rawValue, privacy: .public) → \(self.aiChatInputBoxVisibility.rawValue, privacy: .public) [tab=\(self.currentTabUID ?? "nil", privacy: .public)]")
            persistDraftToStore()
            refreshNewChatState()
        }
    }
    @Published var isVoiceSessionActive: Bool = false {
        didSet {
            guard oldValue != isVoiceSessionActive else { return }
            persistDraftToStore()
            if oldValue, !isApplyingState { holdNewChatAfterVoiceCloses() }
            refreshNewChatState()
        }
    }
    /// Hex colour the FE sends with `voiceModeOpened` so native chrome matches the web surface exactly.
    /// Not persisted per tab (the value is constant across sessions); consumers fall back to the token.
    var voiceModeBackgroundColorHex: String?
    @Published var attachmentUsage: AIChatAttachmentUsage?

    /// Rides the draft-changed callback, which fires only on attachment mutations.
    var onAttachmentsChanged: (() -> Void)?

    @Published private(set) var isEditing: Bool = false {
        didSet {
            guard oldValue != isEditing else { return }
            applyEditMode()
            refreshNewChatState()
        }
    }

    var isSubmitBlockedByRecoveryCard: Bool = false {
        didSet {
            guard oldValue != isSubmitBlockedByRecoveryCard else { return }
            viewController.isSubmitBlockedByRecoveryCard = isSubmitBlockedByRecoveryCard
        }
    }

    var voiceInChatAvailability: AIChatVoiceInChatAvailability? {
        didSet {
            guard oldValue != voiceInChatAvailability else { return }
            persistDraftToStore()
            updateToolbarAIVoiceChat()
        }
    }

    /// The bound page sets this on every bind, so only `unbind` clears it.
    var isAIChatPromoVisible: Bool? {
        didSet {
            guard oldValue != isAIChatPromoVisible else { return }
            if isAIChatPromoVisible == true, let currentTabUID {
                newChatHintsUsage.promoShown(tab: currentTabUID)
            }
            if newChatHintsFeature.isEnabled {
                logNewChatHintsState()
            }
            refreshNewChatState()
        }
    }

    /// The hints to show above the input, in order. Empty hides the row.
    @Published private(set) var newChatHints: [NewChatHint] = []
    private(set) var promptSuggestionsPoC: [PromptSuggestionPoC] = []
    var onPromptSuggestionsPoCChanged: (([PromptSuggestionPoC]) -> Void)?
    var onContentInsetsPoC: (() -> CGFloat)?
    private var tabPromptSuggestionsRequestPoC: TabPromptSuggestionsRequestPoC?
    private var tabPromptSuggestionsTaskPoC: Task<Void, Never>?
    private let newChatHintsUsage: NewChatHintsUsage

    @Published private(set) var newChatState = NewChatState.none
    var isGuaranteedNewChat: Bool { newChatState.isGuaranteedNewChat }
    private let newChatHintsEligibility: NewChatHintsEligibility
    private let newChatHintsFeature: NewChatHintsFeatureProviding
    private var isVoiceRequestedForPage = false
    private var voiceHoldRelease: DispatchWorkItem?
    var newChatVoiceHoldAfterClose: TimeInterval = 1

    /// The bound page sets this on every bind, so only `unbind` clears it.
    var isTermsOfServiceShownOnPage: Bool = false {
        didSet {
            guard oldValue != isTermsOfServiceShownOnPage else { return }
            footerController?.setTermsOfServiceShownOnPage(isTermsOfServiceShownOnPage)
        }
    }

    // MARK: - Properties

    private(set) var viewController: UnifiedToggleInputViewController
    private(set) var contentViewController: UnifiedInputContentContainerViewController
    private(set) var floatingReturnKeyViewController: UnifiedToggleInputFloatingReturnKeyViewController
    weak var delegate: UnifiedToggleInputDelegate?

    private(set) var host: UnifiedToggleInputHost
    private(set) var isToggleEnabled: Bool
    /// Snapshot of `UnifiedToggleInputFeatureProviding.isToggleHiddenOnDuckAITab` at init.
    private let hidesToggleOnDuckAITab: Bool
    private(set) var isOnboardingLocked: Bool = false
    private let stateMachine: UTIStateMachine
    var displayState: UnifiedToggleInputDisplayState {
        get { stateMachine.displayState }
        set {
            stateMachine.transition(to: newValue)
            refreshNewChatState()
        }
    }
    var textState: InputTextState { textModel.textState }
    private var omnibarPrefilledText: String? {
        get { textModel.omnibarPrefilledText }
        set { textModel.omnibarPrefilledText = newValue }
    }
    private(set) var inputMode: TextEntryMode = .aiChat {
        didSet {
            guard oldValue != inputMode else { return }
            refreshNewChatState()
        }
    }
    private let stateStore: UnifiedInputStateStoring
    private let switchBarSubmissionMetrics: SwitchBarSubmissionMetricsProviding
    private let featureDiscovery: FeatureDiscovery
    private let aiChatSettings: AIChatSettingsProvider
    private let sessionMonitor: UTISessionMonitor
    private(set) var currentTabUID: TabUID?
    private var lastActivatedTabUID: TabUID?
    private var pendingSharedInputs: [TabUID: PendingSharedInput] = [:]
    var sharedInputModelsTimeout: TimeInterval = 10
    private var isApplyingState = false
    /// Raised only around the dismiss-time attachment strip, so that clear isn't mistaken for the
    /// user emptying the bar. Synchronous: `clearAttachments` calls back inline.
    private var isClearingAttachmentsForDismiss = false
    /// The attachments stripped from the bar at dismiss time. While this is set it — not the now
    /// empty bar — is what a snapshot reports, so a later persist (the omnibar refresh writes the
    /// new URL into the field, which persists the draft) can't overwrite the tab's attachments
    /// with an empty list. Mirrors `UTITextModel.currentText` surviving `clearForDismiss()`.
    private var attachmentsRetainedForDismiss: [UnifiedToggleInputAttachment]?
    /// Tab documents that passed the file checks, so the next one counts them.
    private var tabDocuments: [UUID: AIChatAttachmentValidator.FileDescriptor] = [:]
    private var isAttachmentErrorFooterShown: Bool
    /// Attach-time verdicts still running, cancelled when Send takes the tab or its chip leaves.
    private var tabReadVerdicts: [UUID: Task<Void, Never>] = [:]
    var evaluateTabRead: @MainActor (MultiTabAttachmentCollectionResult, UTIAttachmentPolicy) async -> MultiTabAttachmentReadVerdict = {
        await MultiTabAttachmentReadVerdict.evaluate($0, policy: $1)
    }
    /// Whether attachments are being put back from saved state, which is not the user adding one.
    private(set) var isRestoringAttachments = false
    private var isPerformingDismissCleanup: Bool { textModel.isPerformingDismissCleanup }
    private(set) var committedInputMode: TextEntryMode = .search
    /// The content takes it only while it shows a session, so a dismiss never lays the fading content out again.
    private(set) var placement: FocusedInputPlacement = .bottom {
        didSet {
            syncInputBehaviorToHandler()
            updateFloatingReturnKeyState()
        }
    }
    var cardPosition: UnifiedToggleInputCardPosition { placement.cardPosition }
    private(set) var isInputVisibleForKeyboard: Bool = true
    /// Window-space X of the resting omnibar placeholder text, captured at focus time (before the
    /// bottom floating omnibar is detached from the toolbar). Reused on dismiss to slide the UTI
    /// text back onto the omnibar's text leading edge — the omnibar can't be measured live then.
    /// Absolute window coordinate, so it only holds while the window keeps the size it was taken at.
    private var omnibarPlaceholderHandoff: (windowX: CGFloat, windowSize: CGSize)?

    func cacheOmnibarPlaceholderWindowX(_ windowX: CGFloat?, windowSize: CGSize?) {
        guard let windowX, let windowSize else {
            omnibarPlaceholderHandoff = nil
            return
        }
        omnibarPlaceholderHandoff = (windowX, windowSize)
    }

    func omnibarPlaceholderWindowX(validFor windowSize: CGSize?) -> CGFloat? {
        guard let handoff = omnibarPlaceholderHandoff, handoff.windowSize == windowSize else { return nil }
        return handoff.windowX
    }

    private var keyboardMonitor: UTIKeyboardMonitor!
    /// When focus the input asks for runs: on the next turn by default, later while a new tab makes its entrance.
    private let scheduleInputFocus: (@escaping () -> Void) -> Void
    private var omnibarFocusWorkID = UUID()
    private var isOmnibarFocusPending = false
    private var pendingOmnibarFocusRequests: [(isValid: () -> Bool, completion: ((Bool) -> Void)?, allowsInactive: Bool)] = []
    private var pixelReporter: UTIPixelReporter!
    private let resubmitDetector = CrossModeResubmitDetector()
    private var wideEventReporter: UTIWideEventReporter!
    private var modelSelector: UTIModelSelector!
    private var attachmentController: UTIAttachmentController!
    private(set) var promptLengthGate: UTIPromptLengthGate!
    private var tabAttachmentContext: MultiTabAttachmentContext?
    private var tabAttachmentPreparations: [UUID: MultiTabAttachmentPreparation] = [:]
    private var transferredTabAttachmentIDs = Set<UUID>()
    private var tabsPreparingInitialPrompt = Set<TabUID>()
    private enum LongPressImageInput: Hashable {
        case tab(TabUID)
        case contextualChat
    }
    private var longPressImagePreparations: [LongPressImageInput: UUID] = [:]

    private var currentLongPressImageInput: LongPressImageInput? {
        if host == .contextualChat {
            // This input belongs to one chat, including while its sidebar is offscreen.
            return .contextualChat
        }
        return currentTabUID.map(LongPressImageInput.tab)
    }

    var isLoadingLongPressImage: Bool {
        guard let input = currentLongPressImageInput else { return false }
        return longPressImagePreparations[input] != nil
    }
    private var isSynchronizingTabAttachments = false
    var browserTabAttachmentSourceProvider: ((TabUID) -> MultiTabAttachmentSource?)?
    private var tabAttachmentSource: MultiTabAttachmentSource?
    private var tabAttachmentFeature: AIChatContextualAttachMoreTabsFeatureProviding?
    private var tabMentionController: MultiTabMentionController?
    private var tabMentionCandidatesCancellable: AnyCancellable?
    var onTabMentionSuggestionsChanged: (([MultiTabMentionController.Suggestion]?) -> Void)?
    var isCurrentPageSelected: (() -> Bool)?
    var onPageContextRemoveRequested: (() -> Void)?

    private var isContentOverlaySuppressed = false
    /// Forces the model chip visible mid-chat for the FE's `showModelPicker` flow; cleared on prompt
    /// submit or session reset.
    private var isModelPickerForcedVisible: Bool = false {
        didSet {
            guard oldValue != isModelPickerForcedVisible else { return }
            guard !isClearingModelPickerPinWithoutPersist else { return }
            persistDraftToStore()
        }
    }
    /// Scoped guard for `hide()`: clear the live pin without writing `false` to `TabInputState`
    /// (the per-tab pin must survive so `activateForTab` can restore the recovery chip).
    private var isClearingModelPickerPinWithoutPersist = false

    private var textModel: UTITextModel!
    var currentText: String { textModel.currentText }
    var hasActiveChat: Bool { boundUserScript != nil }
    var switchBarHandler: SwitchBarHandling { viewController.handler }
    var onAnimatedDismissToOmnibar: ((_ completion: (() -> Void)?) -> Void)?

    var pageTypeProvider: (() -> UnifiedToggleInputPromptPageType?)?
    var duckAIEntrySourceProvider: (() -> AIChatEntryPointSource?)?
    var addressBarPositionProvider: (() -> AddressBarPosition?)?

    private var resolvedPromptPageType: UnifiedToggleInputPromptPageType {
        if host == .contextualChat { return .contextual }
        return pageTypeProvider?() ?? .unknown
    }

    var isOmnibarSession: Bool { stateMachine.isOmnibarSession }
    var isAITabState: Bool { stateMachine.isAITabState }
    var isAITabExpanded: Bool { stateMachine.isAITabExpanded }
    var isAITabCollapsed: Bool { stateMachine.isAITabCollapsed }
    var isContextualChatState: Bool { stateMachine.isContextualChatState }
    var isContextualChatCollapsed: Bool { stateMachine.isContextualChatCollapsed }

    /// A picker this input put up — it takes the keyboard on the way in, which is not the user leaving.
    var isPresentingAttachmentModal: Bool { attachmentPresentingViewController?.presentedViewController != nil }

    /// The input is in a window, so a keyboard change is about a surface the user can actually see.
    var isInputOnScreen: Bool { viewController.view.window != nil }
    var isOmnibarEditing: Bool { stateMachine.isOmnibarEditing }
    var omnibarState: UnifiedToggleInputDisplayState.OmnibarState? { stateMachine.omnibarState }
    var isSearchOnAITab: Bool { stateMachine.isSearchOnAITab(inputMode: inputMode) }
    var isDuckAISurfaceForAttribution: Bool { stateMachine.isDuckAISurfaceForAttribution }
    var pixelSurface: UnifiedToggleInputPixelSurface { stateMachine.pixelSurface }
    var isInputPaneExpanded: Bool { stateMachine.isInputPaneExpanded }
    var isInputEditing: Bool { stateMachine.isInputEditing }
    var isActive: Bool { stateMachine.isActive }

    var restingSurface: UTIRestingSurface { stateMachine.restingSurface }
    var isParkedOnNewTabPage: Bool { stateMachine.isParkedOnNewTabPage }

    var onWillActivateFromOmnibar: (() -> Void)?

    var onNewTabPageRestingModePicked: (() -> Void)?

    /// The lowest a bottom card's bottom rests in window space, above the keyboard or whatever holds it up instead.
    var bottomCardFloor: (() -> CGFloat)?

    private var isOmnibarNewAIChatPrompt: Bool {
        isOmnibarSession && inputMode == .aiChat && !hasSubmittedPrompt
    }

    /// The footer cards under the input, in order.
    var footerItems: [UTIFooterItem] { footerController?.currentMessages ?? [] }

    /// Only tapping Ask with the disclaimer on screen accepts the terms, so Return adds a new line instead of sending.
    private var isTermsOfServiceDisclaimerShown: Bool {
        footerController?.isTermsOfServiceVisible == true
    }

    private var isTermsOfServiceInEffect: Bool {
        footerController?.isTermsOfServiceInEffect == true
    }

    private var submitsAIChatPromptOnKeyboardReturn: Bool {
        (isOmnibarNewAIChatPrompt || isContextualChatState) && !isTermsOfServiceInEffect && !returnInsertsNewlineAboveKeyboard
    }

    /// Under the sub-flag, a card above the keyboard keeps Return as a new line and sends with the card's button.
    private var returnInsertsNewlineAboveKeyboard: Bool {
        placement.showsTopBar && featureFlagger.isFeatureOn(.unifiedToggleInputDuckAIAtBottomEnterInsertsNewline)
    }

    private var usesReturnKeySubmitButtonStyle: Bool {
        isOmnibarNewAIChatPrompt
    }

    private var usesFloatingReturnKey: Bool {
        isOmnibarEditing && isInputVisibleForKeyboard && isOmnibarNewAIChatPrompt && !isTermsOfServiceInEffect
            && !returnInsertsNewlineAboveKeyboard
    }

    private var cancellables = Set<AnyCancellable>()
    private weak var boundUserScript: AIChatUserScript?
    private var boundUserScriptIdentifier: ObjectIdentifier?
    /// The tab `boundUserScript` was bound for, set once the bind has reset and synced the session. A tab switch
    /// activates the incoming tab before it binds that tab's script, and in between nothing on the input is that tab's yet.
    private var boundUserScriptTabUID: TabUID?
    private let lastUsedModelProvider: DuckAiLastUsedModelProviding?
    private let lastUsedReasoningModeProvider: DuckAiLastUsedReasoningModeProviding?
    private let lastUsedModelCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 64
        return cache
    }()
    private var chatUpdatesCancellable: AnyCancellable?
    private let toolsController = UTIToolsController()
    private let toolsMenuFactory = UTIToolsMenuFactory()
    private let isUpdatedCreateImageEnabled: Bool
    private lazy var createImagePixelFiring: CreateImagePixelFiring = CreateImagePixelAdapter(
        surface: { [weak self] in self?.pixelSurface ?? .addressBar }
    )
    private lazy var createImageModelSwitcher = CreateImageModelSwitcher(
        isFeatureEnabled: isUpdatedCreateImageEnabled,
        pixelFiring: createImagePixelFiring
    )
    /// Create Image asked for before `/models` loaded, as after a launch onto a chat whose input never expanded.
    private var pendingImageGeneration: PendingImageGeneration?

    private let intentSubject = PassthroughSubject<UnifiedToggleInputIntent, Never>()
    var intentPublisher: AnyPublisher<UnifiedToggleInputIntent, Never> {
        intentSubject.eraseToAnyPublisher()
    }

    var textChangePublisher: AnyPublisher<String, Never> { textModel.textChangePublisher }

    private let modeChangeSubject = PassthroughSubject<TextEntryMode, Never>()
    var modeChangePublisher: AnyPublisher<TextEntryMode, Never> {
        modeChangeSubject.eraseToAnyPublisher()
    }

    /// Mode changes the user made with the toggle or a swipe; excludes programmatic syncs such as per-tab state restore.
    private let userModeChangeSubject = PassthroughSubject<TextEntryMode, Never>()
    var userModeChangePublisher: AnyPublisher<TextEntryMode, Never> {
        userModeChangeSubject.eraseToAnyPublisher()
    }

    private let featureFlagger: FeatureFlagger
    private let tabSwitcherMenusFeature: AIChatTabSwitcherMenusFeature
    private let simplifiedPromptBoxFeature: SimplifiedPromptBoxFeatureProviding
    private var openingChatModelId: String?
    /// The model onboarding opened this chat with, kept until its first prompt for the pixel.
    private var onboardingModelId: String?

    private let attachmentsChangeSubject = PassthroughSubject<Void, Never>()
    var attachmentsChangePublisher: AnyPublisher<Void, Never> {
        attachmentsChangeSubject.eraseToAnyPublisher()
    }

    private let duckAIWideEventFlowScope: DuckAIWideEventFlowScope?

    private let usageLimitsStore: DuckAiUsageLimitsStore?
    private let userDefaultModelStorage: (_ isFireTab: Bool) -> DuckAiNativeStorageHandling?
    private let subscriptionUpsellPresenter: DuckAISubscriptionUpselling
    var onSubscriptionUpsellAvailabilityChanged: (() -> Void)?
    var onModelsUpdated: (() -> Void)?
    var onFloatingReturnKeyAvailabilityChanged: (() -> Void)?

    var subscriptionUpsellPolicy: DuckAISubscriptionUpsellPolicy { modelStore.upsellPolicy }
    private var footerController: UTIFooterController?
    private var attachmentPrivacyNoticeSource: UTIFooterAttachmentPrivacyNoticeSource?
    private var multiTabPromotionSource: UTIFooterMultiTabPromotionSource?
    private var contextualChatHasActiveConversation: () -> Bool = { false }
    private let inputOutcomePixelFiring: UTIPixelFiring
    private var isContextualInputPresented = false
    private lazy var inputOutcomeMeasurement = DuckAiInputOutcomeMeasurement(
        pixelFiring: DuckAiInputOutcomePixelAdapter(firing: inputOutcomePixelFiring)
    )

    // MARK: - Initialization

    init(
        host: UnifiedToggleInputHost,
        isToggleEnabled: Bool,
        isFireTab: Bool = false,
        hidesToggleOnDuckAITab: Bool = false,
        duckAiNativeStorageHandler: DuckAiNativeStorageHandling? = nil,
        duckAiNativeStoragePixelFiring: DuckAiNativeStoragePixelFiring = DuckAiNativeStoragePixelAdapter(),
        lastUsedModelProvider: DuckAiLastUsedModelProviding? = nil,
        lastUsedReasoningModeProvider: DuckAiLastUsedReasoningModeProviding? = nil,
        modelsService: AIChatModelsProviding? = nil,
        preferences: AIChatPreferencesPersisting = AIChatPreferencesPersistor(),
        subscriptionManager: any SubscriptionManager = AppDependencyProvider.shared.subscriptionManager,
        toggleModeStorage: ToggleModeStoring = ToggleModeStorage(),
        stateStore: UnifiedInputStateStoring? = nil,
        syncService: DDGSyncing? = nil,
        switchBarSubmissionMetrics: SwitchBarSubmissionMetricsProviding = SwitchBarSubmissionMetrics(),
        featureDiscovery: FeatureDiscovery = DefaultFeatureDiscovery(),
        aiChatSettings: AIChatSettingsProvider = AIChatSettings(),
        aiChatSyncCleaner: AIChatSyncCleaning? = nil,
        recentModalPromptStatusProvider: RecentModalPromptStatusProviding? = nil,
        sessionStateMetrics: SessionStateMetricsProviding = SessionStateMetrics(storage: UserDefaults.standard),
        duckAIWideEventInstrumentation: DuckAIWideEventInstrumentation? = nil,
        duckAIWideEventFlowScope: DuckAIWideEventFlowScope? = nil,
        pixelFiring: UTIPixelFiring = .live,
        contextualStart: ContextualInputStart = .expandedOnExistingChat,
        attachmentPasteEnabled: Bool = false,
        placesAttachmentsAboveInput: Bool = false,
        updatedModelPickerFeature: UpdatedModelPickerFeatureProviding = UpdatedModelPickerFeature(),
        updatedCreateImageFeature: UpdatedCreateImageFeatureProviding = UpdatedCreateImageFeature(),
        usageLimitsStore: DuckAiUsageLimitsStore? = nil,
        userDefaultModelStorage: @escaping (_ isFireTab: Bool) -> DuckAiNativeStorageHandling? = { _ in nil },
        subscriptionUpsellPresenter: DuckAISubscriptionUpselling? = nil,
        featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
        floatingUIManager: FloatingUIManaging? = nil,
        nativeTermsOfServiceFeature: DuckAiNativeTermsOfServiceFeatureProviding? = nil,
        termsOfServiceStore: DuckAiTermsOfServiceStore = DuckAiTermsOfServiceStore(),
        duckAiFireModeStorageHandler: DuckAiNativeStorageHandling? = nil,
        newChatHintsFeature: NewChatHintsFeatureProviding? = nil,
        newChatHintsUsage: NewChatHintsUsage? = nil,
        scheduleInputFocus: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        let floatingUIManager = floatingUIManager ?? FloatingUIManager(
            isFloatingUIFeatureEnabled: featureFlagger.isFloatingUIFeatureEnabled()
        )
        let upsellPolicy = DuckAISubscriptionUpsellPolicy(subscriptionManager: subscriptionManager)
        let isUpdatedModelPickerEnabled = updatedModelPickerFeature.isAvailable
        self.isUpdatedCreateImageEnabled = updatedCreateImageFeature.isAvailable
        self.host = host
        self.isToggleEnabled = isToggleEnabled
        self.hidesToggleOnDuckAITab = hidesToggleOnDuckAITab
        self.featureFlagger = featureFlagger
        self.isAttachmentErrorFooterShown = featureFlagger.isFeatureOn(.aiChatPageContextErrors)
        self.tabSwitcherMenusFeature = AIChatTabSwitcherMenusFeature(featureFlagger: featureFlagger)
        let newChatHintsFeature = newChatHintsFeature ?? NewChatHintsFeature(featureFlagger: featureFlagger)
        self.newChatHintsFeature = newChatHintsFeature
        let newChatHintsUsage = newChatHintsUsage ?? NewChatHintsUsage(isFeatureEnabled: { newChatHintsFeature.isEnabled })
        self.newChatHintsUsage = newChatHintsUsage
        self.newChatHintsEligibility = NewChatHintsEligibility(storage: duckAiNativeStorageHandler,
                                                               fireModeStorage: duckAiFireModeStorageHandler,
                                                               termsOfServiceStore: termsOfServiceStore,
                                                               isCapReached: { newChatHintsUsage.isCapReached })
        self.simplifiedPromptBoxFeature = SimplifiedPromptBoxFeature(featureFlagger: featureFlagger)
        self.scheduleInputFocus = scheduleInputFocus
        self.switchBarSubmissionMetrics = switchBarSubmissionMetrics
        self.featureDiscovery = featureDiscovery
        self.aiChatSettings = aiChatSettings
        self.sessionMonitor = UTISessionMonitor(
            isEnabled: host == .omnibar,
            metrics: sessionStateMetrics,
            fireBothModesPixel: { pixelFiring.fireDailyAndCount(.aiChatExperimentalOmnibarSessionBothModes) }
        )
        self.stateMachine = UTIStateMachine(host: host, hidesToggleOnDuckAITab: hidesToggleOnDuckAITab)
        let startsNewChatsOnDefault = featureFlagger.isFeatureOn(.aiChatNewChatDefaultModel)
        let usageLimitsStore = usageLimitsStore
            ?? duckAiNativeStorageHandler.map { DuckAiUsageLimitsStore(storageHandler: $0, featureFlagger: featureFlagger) }
        self.stateStore = stateStore ?? UnifiedInputStateStore(
            preferences: preferences,
            toggleModeStorage: toggleModeStorage,
            startsNewChatsOnDefault: startsNewChatsOnDefault
        )
        self.modelStore = UTIModelStore(
            modelsService: modelsService ?? AIChatModelsService(
                baseURL: AIChatModelsService.baseURL(forChatURL: aiChatSettings.aiChatURL),
                accessTokenProvider: subscriptionManager
            ),
            preferences: preferences,
            subscriptionManager: subscriptionManager,
            isUpdatedModelPickerEnabled: isUpdatedModelPickerEnabled,
            startsNewChatsOnDefault: startsNewChatsOnDefault,
            overLimitNewChatDefaults: usageLimitsStore?.overLimitNewChatDefaultPublisher(receivingUpdatesOn: DispatchQueue.main),
            userDefaultModelStorage: userDefaultModelStorage(isFireTab)
        )
        self.userDefaultModelStorage = userDefaultModelStorage
        self.lastUsedModelProvider = lastUsedModelProvider
            ?? duckAiNativeStorageHandler.map { DuckAiLastUsedModelProvider(storage: $0, pixelFiring: duckAiNativeStoragePixelFiring) }
        self.lastUsedReasoningModeProvider = lastUsedReasoningModeProvider
            ?? duckAiNativeStorageHandler.map { DuckAiLastUsedReasoningModeProvider(storage: $0, pixelFiring: duckAiNativeStoragePixelFiring) }
        self.duckAIWideEventFlowScope = duckAIWideEventFlowScope
        let attachMoreTabsFeature = AIChatContextualAttachMoreTabsFeature(featureFlagger: featureFlagger)
        self.tabAttachmentFeature = attachMoreTabsFeature
        viewController = UnifiedToggleInputViewController(isToggleEnabled: isToggleEnabled,
                                                         isFireTab: isFireTab,
                                                         placesAttachmentsAboveInput: placesAttachmentsAboveInput,
                                                         usesCompactAttachmentLayout: attachMoreTabsFeature.usesCompactAttachmentLayout,
                                                         usesFloatingUI: floatingUIManager.isDuckAIAndInputLiquidGlassEnabled)
        self.subscriptionUpsellPresenter = subscriptionUpsellPresenter ?? DuckAISubscriptionUpsellPresenter(policy: upsellPolicy)
        // One coordinator serves both normal and fire tabs, so the fire state is read per refresh
        // rather than bound here — see `setUpFooter`.
        self.usageLimitsStore = usageLimitsStore
        contentViewController = UnifiedInputContentContainerViewController(
            switchBarHandler: viewController.handler,
            duckAiNativeStorageHandler: duckAiNativeStorageHandler,
            syncService: syncService,
            aiChatSyncCleaner: aiChatSyncCleaner,
            recentModalPromptStatusProvider: recentModalPromptStatusProvider,
            floatingUIManager: floatingUIManager
        )
        floatingReturnKeyViewController = UnifiedToggleInputFloatingReturnKeyViewController()
        self.inputOutcomePixelFiring = pixelFiring
        super.init()
        viewController.delegate = self
        let isNativeTermsOfServiceAvailable = (nativeTermsOfServiceFeature
            ?? DuckAiNativeTermsOfServiceFeature(featureFlagger: featureFlagger)).isAvailable
        setUpFooter(subscriptionManager: subscriptionManager,
                    termsOfServiceStore: isNativeTermsOfServiceAvailable ? termsOfServiceStore : nil)
        textModel = UTITextModel(sideEffects: .init(
            applyTextToView: { [weak self] in self?.viewController.text = $0 },
            persistDraft: { [weak self] in self?.persistDraftToStore() },
            updateFloatingReturnKey: { [weak self] in self?.updateFloatingReturnKeyState() },
            clearAttachmentValidationErrorIfPossible: { [weak self] in self?.attachmentController.clearValidationErrorIfPossible() },
            onTextChanged: { [weak self] in
                self?.promptLengthGate?.refresh()
                self?.refreshNewChatState()
                self?.footerController?.syncVoiceUnavailable(nil)
            }
        ))
        keyboardMonitor = UTIKeyboardMonitor(environment: .init(
            isOmnibarActiveTopCard: { [weak self] in
                guard let self else { return false }
                if case .omnibar(.active) = self.displayState, self.cardPosition == .top { return true }
                return false
            },
            isInputVisibleForKeyboard: { [weak self] in self?.isInputVisibleForKeyboard ?? false },
            isInputFirstResponder: { [weak self] in self?.viewController.isInputFirstResponder ?? false }
        ))
        keyboardMonitor.onTimeoutRequiresInactive = { [weak self] in self?.transitionOmnibarToInactive() }
        contentViewController.resubmitDelayOfSearch = { [weak self] in self?.resubmitDelay(of: $0, mode: .search) }
        pixelReporter = UTIPixelReporter(firing: pixelFiring, context: { [weak self] in
            guard let self else { return nil }
            return UTIPixelContext(
                surface: self.pixelSurface,
                isDuckAISurfaceForAttribution: self.isDuckAISurfaceForAttribution,
                inputMode: self.inputMode,
                isToggleVisible: self.isToggleVisible,
                pageType: self.resolvedPromptPageType,
                duckAIEntrySource: self.duckAIEntrySourceProvider?(),
                addressBarPosition: self.addressBarPositionProvider?(),
                usesSimplifiedPromptBox: self.simplifiedPromptBoxFeature.isAvailable
            )
        })
        wideEventReporter = UTIWideEventReporter(
            instrumentation: duckAIWideEventInstrumentation,
            flowScope: { [weak self] in self?.currentDuckAIWideEventFlowScope },
            submissionInputs: { [weak self] in
                guard let self else { return nil }
                return UTIWideEventSubmissionInputs(
                    modelId: self.persistedModelId,
                    userTier: self.subscriptionState.userTier,
                    persistedReasoningEffort: self.persistedReasoningEffort,
                    fireMode: self.viewController.handler.isFireTab,
                    hasSubmittedPrompt: self.hasSubmittedPrompt,
                    entryPoint: self.duckAIEntryPoint,
                    entrySource: self.duckAIEntrySourceProvider?()
                )
            }
        )
        modelSelector = UTIModelSelector(
            modelStore: modelStore,
            toolsController: toolsController,
            pixelReporter: pixelReporter,
            view: .init(
                setModelName: { [weak self] in self?.viewController.modelName = $0 },
                setModelIcon: { [weak self] in self?.viewController.modelIcon = $0 },
                setModelPickerMenu: { [weak self] in self?.viewController.modelPickerMenu = $0 },
                setModelChipHidden: { [weak self] in self?.viewController.isModelChipHidden = $0 },
                setModelChipMenuIndicatorHidden: { [weak self] in self?.viewController.isModelChipMenuIndicatorHidden = $0 },
                setSelectedReasoningMode: { [weak self] in self?.viewController.selectedReasoningMode = $0 },
                setReasoningButtonHidden: { [weak self] in self?.viewController.isReasoningButtonHidden = $0 },
                setReasoningPickerMenu: { [weak self] in self?.viewController.reasoningPickerMenu = $0 }
            ),
            environment: .init(
                isDuckAISurfaceForAttribution: { [weak self] in self?.isDuckAISurfaceForAttribution ?? false },
                hasSubmittedPrompt: { [weak self] in self?.hasSubmittedPrompt ?? false },
                host: { [weak self] in self?.host },
                isModelPickerForcedVisible: { [weak self] in self?.isModelPickerForcedVisible ?? false },
                unsupportedAttachmentsNotice: { [weak self] in self?.unsupportedAttachmentsNotice(for: $0) }
            ),
            callbacks: .init(
                onModelsUpdated: { [weak self] in self?.handleModelsUpdated() },
                onUserChoiceRecorded: { [weak self] in self?.recordUserChoiceToStore() },
                clearSubmitRecoveryBlock: { [weak self] in self?.isSubmitBlockedByRecoveryCard = false },
                onModelApplied: { [weak self] in self?.notifyFrontendOfActiveChatModelChange($0) },
                onModelSelectionChanged: { [weak self] previousModelId, modelId in
                    self?.footerController?.userSwitchedModel(from: previousModelId, to: modelId)
                }
            ),
            isUpdatedModelPickerEnabled: isUpdatedModelPickerEnabled,
            isUpdatedCreateImageEnabled: isUpdatedCreateImageEnabled,
            subscriptionUpsellPresenter: self.subscriptionUpsellPresenter
        )
        attachmentController = UTIAttachmentController(
            pixelReporter: pixelReporter,
            view: .init(
                currentAttachments: { [weak self] in self?.viewController.currentAttachments ?? [] },
                isGenerating: { [weak self] in self?.viewController.isGenerating ?? false },
                addAttachment: { [weak self] attachment in
                    guard let self else { return }
                    restoreAttachmentsRetainedForDismiss()
                    viewController.addAttachment(attachment)
                },
                removeAttachment: { [weak self] in self?.viewController.removeAttachment(id: $0) },
                removeAllAttachments: { [weak self] in self?.viewController.removeAllAttachments() },
                replaceAttachment: { [weak self] id, attachment in self?.viewController.replaceAttachment(id: id, with: attachment) },
                showValidationError: { [weak self] in self?.viewController.showAttachmentValidationError($0) },
                clearValidationError: { [weak self] in self?.viewController.clearAttachmentValidationError() },
                setImageButtonHidden: { [weak self] in self?.viewController.isImageButtonHidden = $0 },
                setImageButtonEnabled: { [weak self] in self?.viewController.isImageButtonEnabled = $0 },
                setAttachmentMenu: { [weak self] in self?.viewController.attachmentMenu = $0 }
            ),
            environment: .init(
                policy: { [weak self] in
                    self?.attachmentPolicy ?? UTIAttachmentPolicy(attachmentLimits: nil, attachmentUsage: nil, pendingAttachments: [], model: nil)
                },
                inputMode: { [weak self] in self?.inputMode ?? .aiChat },
                pixelSurface: { [weak self] in self?.pixelSurface ?? .addressBar },
                isContextualChatState: { [weak self] in self?.isContextualChatState ?? false },
                supportsImageUpload: { [weak self] in self?.selectedModelSupportsImageUpload ?? false },
                supportedFileTypes: { [weak self] in self?.selectedModelSupportedFileTypes ?? [] },
                hasSelectedModel: { [weak self] in self?.selectedModel != nil },
                keepsUnavailableAttachmentButtonVisible: { [weak self] in self?.isUpdatedCreateImageEnabled ?? false },
                attachmentLimits: { [weak self] in self?.modelStore.attachmentLimits },
                currentTabUID: { [weak self] in self?.currentTabUID },
                isPageContextAttachable: { [weak self] in self?.isPageContextAttachable?() },
                pageContextAttachHandler: { [weak self] in self?.onPageContextAttachRequested },
                presenterViewController: { [weak self] in self?.attachmentPresenterViewController },
                tabAttachmentSource: { [weak self] in self?.tabAttachmentSource },
                tabAttachmentFeatureState: { [weak self] in self?.tabAttachmentFeature?.state ?? .unavailable },
                pageContextRemoveHandler: { [weak self] in self?.onPageContextRemoveRequested },
                isFireTab: { [weak self] in self?.viewController.handler.isFireTab ?? false },
                isAttachmentPasteEnabled: { attachmentPasteEnabled },
                isEditing: { [weak self] in self?.isEditing ?? false },
                isVoiceSessionActive: { [weak self] in self?.isVoiceSessionActive ?? false },
                pastedTextSheetMode: { [weak self] in self?.promptLengthGate.sheetMode(for: $0) ?? .editable(limit: 0) },
                usesSimplifiedAttachMenu: { [weak self] in self?.simplifiedPromptBoxFeature.isAvailable ?? false },
                attachMenuTools: { [weak self] in self?.attachMenuTools },
                attachmentErrors: { [weak self] in self?.enabledAttachmentErrors }
            ),
            callbacks: .init(
                onDraftChanged: { [weak self] in self?.attachmentDraftDidChange() },
                onExpandIfNeeded: { [weak self] in self?.expandIfOnExpandedInputHost() },
                updateFloatingReturnKey: { [weak self] in self?.updateFloatingReturnKeyState() },
                onTabAttached: { [weak self] in
                    self?.tabAttachmentFeature?.recordTabAttachment()
                },
                onPastedTextSheetDismissed: { [weak self] in self?.restoreFocusAfterSheet() }
            )
        )
        promptLengthGate = UTIPromptLengthGate(
            inputs: .init(
                promptText: { [weak self] in self?.currentText ?? "" },
                attachments: { [weak self] in self?.viewController.currentAttachments ?? [] },
                attachmentLimits: { [weak self] in self?.modelStore.attachmentLimits },
                isEnabled: { [weak self] in
                    guard let self else { return false }
                    return inputMode == .aiChat
                }
            ),
            onOverLimitChanged: { [weak self] overLimit in
                self?.footerController?.setPromptTooLong(overLimit)
                self?.viewController.isPromptOverLimit = overLimit != nil
            }
        )
        viewController.attachmentPasteHandler = attachmentController.pasteHandler
        viewController.onAttachmentTapped = { [weak self] id in
            self?.attachmentController.presentPastedTextSheet(id: id)
        }
        modelStore.onModelsUpdated = { [weak self] in
            self?.handleModelsUpdated()
        }
        modelStore.onModelsFetchFailed = { [weak self] in
            self?.settlePendingSharedInputWithoutModels()
        }
        subscribeToGeneratingState()
        subscribeToStopGeneratingTap()
        subscribeToCustomizeResponsesTap()
        subscribeToTextInputFocus()
        subscribeToVoiceSearchTap()
        subscribeToAIVoiceChatTap()
        subscribeToClearButtonTap()
        subscribeToAttachmentUsageChanges()
        subscribeToSubscriptionChanges()
        subscribeToAppLifecycle()
        newChatHintsEligibility.updates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refreshNewChatState() }
            .store(in: &cancellables)
        featureFlagger.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshNewChatState()
                self?.attachmentErrorFooterAvailabilityMayHaveChanged()
            }
            .store(in: &cancellables)
        wideEventReporter.subscribe(
            aiChatStatus: $aiChatStatus.eraseToAnyPublisher(),
            stopGeneratingTapped: viewController.handler.stopGeneratingButtonTappedPublisher
        )
        viewController.isToolsButtonHidden = true

        if let cachedLabel = modelStore.displayShortName {
            viewController.modelName = cachedLabel
        }

        viewController.handler.prefersDictationOverVoiceChat = stateMachine.prefersDictationOverVoiceChat

        // Drives the follow-up placeholder and model chip, so an existing chat must say so.
        if host == .contextualChat {
            displayState = .contextualChat(contextualStart.startsCollapsed ? .collapsed : .expanded)
            hasSubmittedPrompt = !contextualStart.isPreSubmit
            syncHasSubmittedPromptToHandler()
            modelSelector.updateModelChipVisibility()
        }

        sessionMonitor.startObservingBackground()
    }

    // MARK: - Tab Binding

    func bindToTab(_ userScript: AIChatUserScript, hasExistingChat: Bool = false) {
        let newIdentifier = ObjectIdentifier(userScript)
        // A freed script's address can be reused by the next one, so a matching identifier alone doesn't prove it's the same script.
        if boundUserScriptIdentifier == newIdentifier, boundUserScript === userScript {
            boundUserScript = userScript
            userScript.inputBoxHandler = self
            syncChipVisibility(hasExistingChat: hasExistingChat)
            refreshToolsPresentation()
            boundUserScriptTabUID = currentTabUID
            refreshNewChatState()
            return
        }
        let hadPreviousScript = boundUserScriptIdentifier != nil
        boundUserScript?.inputBoxHandler = nil
        boundUserScript = userScript
        boundUserScriptIdentifier = newIdentifier
        if hadPreviousScript {
            resetSessionState()
        }
        // After the reset: attaching pushes the page's last reported state, which the reset must not wipe.
        userScript.inputBoxHandler = self
        syncChipVisibility(hasExistingChat: hasExistingChat)
        refreshToolsPresentation()
        // Last: until here the session state still mixes the outgoing chat with this page.
        boundUserScriptTabUID = currentTabUID
        refreshNewChatState()
        footerController?.refreshDefaultModelNudge()
    }

    func unbind() {
        boundUserScript?.inputBoxHandler = nil
        boundUserScript = nil
        boundUserScriptIdentifier = nil
        boundUserScriptTabUID = nil
        isTermsOfServiceShownOnPage = false
        isAIChatPromoVisible = nil
        resetSessionState()
        refreshNewChatState()
        footerController?.refreshDefaultModelNudge()
    }

    /// Subscribes to bridge-side chat-update events so the UTI's model/tools reflect any
    /// model change the FE makes on the active chat (e.g. user picks a different model
    /// mid-conversation). Replaces any previous subscription.
    func observeChatUpdates(_ publisher: AnyPublisher<String, Never>) {
        chatUpdatesCancellable = publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updatedChatID in
                guard let self else { return }
                guard let activeChatID = self.boundUserScript?.webView?.url?.duckAIChatID,
                      activeChatID == updatedChatID else {
                    return
                }
                // Storage changed for this chat; drop the cached model so the next read reflects it.
                self.lastUsedModelCache[activeChatID] = nil
                self.restoreLastUsedModel(forChatID: activeChatID)
                self.restoreLastUsedReasoningMode(forChatID: activeChatID)
            }
    }

    /// Reads the last-used model from native storage for `chatID` and applies it to the
    /// model store so the toolbar (model chip + tools) reflects the model the chat last
    /// used. No-op when the provider is unavailable or the chat has no recorded model.
    /// Safe to call before models have loaded — `handleModelsUpdated()` will reconcile.
    func restoreLastUsedModel(forChatID chatID: String) {
        guard let lastUsedModelProvider else {
            Logger.unifiedInputState.debug("restoreLastUsedModel [\(chatID, privacy: .public)]: no provider configured")
            return
        }
        let modelID: String?
        if let cached = lastUsedModelCache[chatID] {
            modelID = cached
        } else {
            modelID = lastUsedModelProvider.lastUsedModel(forChatId: chatID)
            if let modelID {
                lastUsedModelCache[chatID] = modelID
            }
        }
        guard let modelID else {
            Logger.unifiedInputState.debug("restoreLastUsedModel [\(chatID, privacy: .public)]: no last-used model recorded")
            return
        }
        if modelStore.currentModelId == modelID {
            Logger.unifiedInputState.debug("restoreLastUsedModel [\(chatID, privacy: .public)]: model '\(modelID, privacy: .public)' already current, skipping")
            return
        }
        Logger.unifiedInputState.debug("restoreLastUsedModel [\(chatID, privacy: .public)]: loaded model '\(modelID, privacy: .public)'")
        modelStore.updateSelectedModel(modelID, isNewChatContext: false)
        handleModelsUpdated()
    }

    /// Reads the persisted `reasoningMode` for `chatID` from the chat payload in native
    /// storage and applies it to the live reasoning picker. Mirrors `restoreLastUsedModel`.
    /// Contract:
    /// - Missing field → no-op (older chats keep current picker state).
    /// - Unknown value → no-op (same as missing).
    /// - Known value → live preferences updated + reasoning picker refreshed.
    func restoreLastUsedReasoningMode(forChatID chatID: String) {
        guard let lastUsedReasoningModeProvider else {
            Logger.unifiedInputState.debug("restoreLastUsedReasoningMode [\(chatID, privacy: .public)]: no provider configured")
            return
        }
        guard let rawValue = lastUsedReasoningModeProvider.reasoningMode(forChatId: chatID) else {
            Logger.unifiedInputState.debug("restoreLastUsedReasoningMode [\(chatID, privacy: .public)]: no reasoningMode in payload")
            return
        }
        guard let mode = AIChatReasoningMode(rawValue: rawValue) else {
            Logger.unifiedInputState.debug("restoreLastUsedReasoningMode [\(chatID, privacy: .public)]: unknown value '\(rawValue, privacy: .public)'")
            return
        }
        Logger.unifiedInputState.debug("restoreLastUsedReasoningMode [\(chatID, privacy: .public)]: applying '\(rawValue, privacy: .public)'")
        modelStore.applyChatPersistedReasoningMode(mode)
        modelSelector.updateReasoningPicker()
    }

    // MARK: - Per-Tab State

    func activateForTab(_ uid: TabUID) {
        let previous = currentTabUID
        if previous == uid {
            if !isParkedOnNewTabPage {
                restoreAttachmentsRetainedForDismiss()
            }
            synchronizeTabAttachmentPreparations()
            updateInitialPromptPreparationState()
            Logger.unifiedInputState.debug("activateForTab [\(uid)]: already active, skipping re-apply")
            return
        }
        // Before the snapshot, so the edited prompt isn't saved as the outgoing tab's draft.
        endEditMode(collapses: false)
        if let previous {
            let snapshot = snapshotCurrentState()
            Logger.unifiedInputState.debug("activateForTab [\(uid)]: flushing previous tab [\(previous)] — \(snapshot.summary)")
            stateStore.update(snapshot, for: previous)
            wideEventReporter.recordTabSwitchedAwayDuringGeneration(tabID: previous)
        } else {
            Logger.unifiedInputState.debug("activateForTab [\(uid)]: first activation, no flush")
        }
        endMultiTabPromotionOpening()
        pendingImageGeneration = nil
        currentTabUID = uid
        lastActivatedTabUID = uid
        if isTabAttachmentFeatureAvailable,
           let sourceProvider = browserTabAttachmentSourceProvider, let feature = tabAttachmentFeature {
            configureTabAttachments(source: sourceProvider(uid), feature: feature, synchronizesDraft: false)
        }
        applyState(stateStore.state(for: uid))
        settleTimedOutSharedInputIfNeeded()
        updateInitialPromptPreparationState()
        refreshNewChatState()
    }

    func applyState(_ state: TabInputState) {
        isApplyingState = true
        defer {
            isApplyingState = false
            synchronizeTabAttachmentPreparations()
            footerController?.refresh()
            updateFloatingReturnKeyState()
        }
        Logger.unifiedInputState.debug("applyState for tab [\(self.currentTabUID ?? "nil")]: \(state.summary)")

        attachmentPrivacyNoticeSource?.clear()
        footerController?.clearLongPressAttachmentFailure()
        footerController?.defaultModelNudgeLeftChat()
        aiChatInputBoxVisibility = state.aiChatInputBoxVisibility
        isVoiceSessionActive = state.isVoiceSessionActive
        isModelPickerForcedVisible = state.isModelPickerForcedVisible
        voiceInChatAvailability = state.voiceInChatAvailability
        if !isParkedOnNewTabPage {
            setText(state.text)
            syncInputModeFromExternalSource(state.toggleMode)
        }

        if isParkedOnNewTabPage {
            // The resting card stays empty; the draft comes back when the input is focused, as after Back.
            restoreAttachments([])
            attachmentsRetainedForDismiss = state.attachments.isEmpty ? nil : state.attachments
        } else {
            attachmentsRetainedForDismiss = nil
            restoreAttachments(state.attachments)
        }
        synchronizeTabAttachmentPreparations()

        // Always sync the live model store from per-tab state — including nil values —
        // so the previous tab's selections don't leak through preferences. With the
        // `if let` shape we used to skip the write when state was nil, the live
        // preferences kept the previous tab's reasoning/model and the next snapshot
        // wrote that leaked value back into this tab's stored state.
        modelStore.applyPersistedSelection(
            modelID: state.selectedModelID,
            reasoningMode: state.selectedReasoningMode,
            chatOnlyModelID: state.chatOnlyModelID
        )
        footerController?.clearModelSwitchNotice()
        footerController?.clearSharedFilesNotAttached()
        handleModelsUpdated()
        modelSelector.updateReasoningPicker()

        if let tool = state.selectedTool {
            toolsController.select(tool, for: modelStore)
        } else {
            toolsController.clearSelection()
        }
        footerController?.clearModelSwitchNotice(reason: .imageCreation)
        footerController?.syncVoiceUnavailable(nil)
        refreshToolsPresentation()
    }

    func snapshotCurrentState() -> TabInputState {
        TabInputState(
            text: currentText,
            toggleMode: inputMode,
            attachments: attachmentsRetainedForDismiss ?? attachmentController.draftAttachments,
            selectedModelID: modelSelectionForTabState.modelID,
            chatOnlyModelID: modelStore.chatOnlyModelId,
            selectedReasoningMode: modelSelectionForTabState.reasoningMode,
            selectedTool: toolsController.selectedTool,
            aiChatInputBoxVisibility: aiChatInputBoxVisibility,
            isVoiceSessionActive: isVoiceSessionActive,
            isModelPickerForcedVisible: isModelPickerForcedVisible,
            voiceInChatAvailability: voiceInChatAvailability
        )
    }

    private var modelSelectionForTabState: UTIModelSelection {
        modelStore.selectionKeptOnTab(isNewChat: isNewChatContext)
    }

    /// A committed navigation replaces the tab's FE document: FE-asserted visibility/voice state
    /// resets (unless natively pre-asserted for it), and a chat change discards the draft.
    func handleNavigationCommit(tabUID: TabUID,
                                didChangeChat: Bool,
                                isExistingChat: Bool = false,
                                startsWithHiddenInput: Bool = false) {
        Logger.unifiedInputState.debug("handleNavigationCommit [\(tabUID, privacy: .public)] didChangeChat=\(didChangeChat, privacy: .public) startsHidden=\(startsWithHiddenInput, privacy: .public) — live tab [\(self.currentTabUID ?? "nil", privacy: .public)]")
        let visibility: AIChatInputBoxVisibility = startsWithHiddenInput ? .hidden : .unknown
        if tabUID == currentTabUID {
            isAIChatStatusFromEarlierDocument = true
            aiChatInputBoxVisibility = visibility
            isVoiceSessionActive = false
            voiceInChatAvailability = nil
            if didChangeChat {
                footerController?.clearLongPressAttachmentFailure()
                if !currentText.isEmpty { setText("") }
                clearAttachments()
                pendingImageGeneration = nil
                if toolsController.selectedTool != nil { resetToolsSelection() }
                resetModelSelectionForNewChat()
            }
        }
        let current = stateStore.state(for: tabUID)
        var updated = current
        updated.aiChatInputBoxVisibility = visibility
        updated.isVoiceSessionActive = false
        updated.voiceInChatAvailability = nil
        if didChangeChat {
            updated.clearDraft()
            updated.chatOnlyModelID = nil
            let isCurrentTab = tabUID == currentTabUID
            if isExistingChat, longPressImagePreparations.removeValue(forKey: .tab(tabUID)) != nil, isCurrentTab {
                updateInitialPromptPreparationState()
            }
            if let pick = modelStore.pickForNewChat(openedWithModelId: isCurrentTab ? openingChatModelId : nil) {
                updated.startNewChat(on: pick)
            }
            if isCurrentTab { openingChatModelId = nil }
        }
        if updated != current {
            stateStore.update(updated, for: tabUID)
        }
        refreshNewChatState()
    }

    /// A different chat starts on the model it was opened with, else the default; an existing chat's own model is restored after this.
    private func resetModelSelectionForNewChat() {
        endChatOnlyModel()
        guard let pick = modelStore.pickForNewChat(openedWithModelId: openingChatModelId) else { return }
        modelStore.applyPersistedSelection(modelID: pick.modelID, reasoningMode: pick.reasoningMode)
        handleModelsUpdated()
        Logger.unifiedInputState.debug("chat changed — model selection reset to '\(self.openingChatModelId ?? "new-chat default", privacy: .public)'")
    }

    /// A model a new chat hint moved this chat to is for that chat only: every chat change goes back to the user's pick.
    private func endChatOnlyModel() {
        guard modelStore.chatOnlyModelId != nil else { return }
        modelStore.endChatOnlyModel()
        handleModelsUpdated()
    }

    /// Persists per-tab-only state — text and attachments. These are drafts the user
    /// is actively building; they belong to the tab, not to the global last-used
    /// defaults, and must not write through to global preferences.
    private func persistDraftToStore() {
        guard !isApplyingState, !isPerformingDismissCleanup, !isEditing, let uid = currentTabUID else { return }
        stateStore.update(snapshotCurrentState(), for: uid)
    }

    /// `hide()` clears the live pin without updating `TabInputState`, so submit after `hide()`
    /// (`currentTabUID` nil) must patch the stored pin directly for `lastActivatedTabUID`.
    private func persistModelPickerPinClearedAfterHideIfNeeded() {
        guard currentTabUID == nil, let uid = lastActivatedTabUID else { return }
        var state = stateStore.state(for: uid)
        guard state.isModelPickerForcedVisible else { return }
        state.isModelPickerForcedVisible = false
        stateStore.update(state, for: uid)
    }

    /// Persists a user-deliberate choice — toggle mode, model, reasoning, tool. These
    /// update the global last-used defaults and write through to the canonical global
    /// preference homes so other components (e.g. NTP omnibar) observe the change.
    private func recordUserChoiceToStore() {
        guard !isApplyingState, !isPerformingDismissCleanup, let uid = currentTabUID else { return }
        stateStore.recordUserChoice(snapshotCurrentState(), for: uid, isNewChatContext: isNewChatContext)
    }

    private var isNewChatContext: Bool {
        !hasSubmittedPrompt
    }

    /// Only the first prompt of a new chat reports where its model came from; image generation picks its own model.
    private var newChatModelSourceForSubmitPixel: DuckAINewChatModelSource? {
        guard isNewChatContext, toolsController.selectedTool != .imageGeneration else { return nil }
        return modelStore.newChatModelSource(onboardingModelId: onboardingModelId)
    }

    private func clearStoreEntryAfterSubmission() {
        textModel.resetToEmpty()
        openingChatModelId = nil
        guard let uid = currentTabUID else {
            if let uid = lastActivatedTabUID {
                var cleared = stateStore.state(for: uid)
                cleared.clearDraft()
                stateStore.update(cleared, for: uid)
            }
            return
        }
        var cleared = snapshotCurrentState()
        cleared.clearDraft()
        stateStore.recordUserChoice(cleared, for: uid, isNewChatContext: false)
        Logger.unifiedInputState.debug("submission cleared store text + attachments + tool for tab [\(uid)]")
    }

    private var isNewChatPending = false

    // MARK: - AI Tab State

    /// The display state carrying `expansion` on whichever Duck.ai surface hosts this UTI.
    private func duckAISurfaceState(_ expansion: UnifiedToggleInputDisplayState.ExpansionState) -> UnifiedToggleInputDisplayState {
        host == .contextualChat ? .contextualChat(expansion) : .aiTab(expansion)
    }

    func showCollapsed() {
        keyboardMonitor.disarm()
        let previousDisplayState = displayState
        displayState = duckAISurfaceState(.collapsed)
        setInitialInputMode(.aiChat)
        isInputVisibleForKeyboard = true

        // Pose deferred to the intent handler so the morph animates in sync with the keyboard.
        applyToolbarPresentation()
        viewController.deactivateInput()
        footerController?.resetForPoseChange()
        syncInputOutcomeMeasurement()
        intentSubject.send(.showCollapsed(from: previousDisplayState))
    }

    /// Shrinks the input to its compact bar while a menu or screen covers it. Its mode and session carry on.
    func setAside() {
        guard isAITabExpanded else { return }
        let previousDisplayState = displayState
        displayState = duckAISurfaceState(.collapsed)
        applyToolbarPresentation()
        viewController.deactivateInput()
        intentSubject.send(.showCollapsed(from: previousDisplayState))
    }

    /// Brings back input that `setAside` shrank, without counting it as opened again.
    func restoreSetAside() {
        guard isAITabCollapsed else { return }
        let previousDisplayState = displayState
        displayState = duckAISurfaceState(.expanded)
        applyToolbarPresentation()
        intentSubject.send(.showExpanded(from: previousDisplayState))
        activateInput()
    }

    func showExpanded(prefilledText: String? = nil, inputMode: TextEntryMode = .aiChat, activatesInput: Bool = true) {
        guard !isOnboardingLocked else { return }
        restoreAttachmentsRetainedForDismiss()
        keyboardMonitor.disarm()
        let previousDisplayState = displayState
        displayState = duckAISurfaceState(.expanded)
        beginMultiTabPromotionOpening()
        // Pixels fire only on a real transition into expanded — header re-entries (Plus → New Chat) call this too but don't actually show either UI.
        if host == .omnibar, previousDisplayState != .aiTab(.expanded) {
            pixelReporter.reportOmnibarInputSurfaceShown()
        }
        setInitialInputMode(inputMode)
        isInputVisibleForKeyboard = true
        viewController.handler.resetInteractionState()

        // Pose deferred to the intent handler so the morph animates in sync with the keyboard.
        applyToolbarPresentation()
        fetchModels()

        if let prefilledText, !prefilledText.isEmpty {
            textModel.setText(prefilledText)
            textModel.markPrefilledSelected()
        }
        updateFloatingReturnKeyState()
        Logger.duckAIUsageWarnings.debug("[UsageWarnings] showExpanded host=\(String(describing: self.host), privacy: .public) mode=\(String(describing: self.inputMode), privacy: .public) controller=\(self.footerController == nil ? "nil" : "present", privacy: .public)")
        refreshFooterSuppression()
        footerController?.refresh()
        syncInputOutcomeMeasurement()

        intentSubject.send(.showExpanded(from: previousDisplayState))
        guard activatesInput else { return }

        scheduleInputFocus { [weak self] in
            guard let self, self.isInputPaneExpanded else { return }
            guard !self.isOnboardingLocked else { return }
            self.viewController.activateInput()
            if !self.viewController.isInputFirstResponder {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isInputPaneExpanded else { return }
                    guard !self.isOnboardingLocked else { return }
                    self.viewController.activateInput()
                }
            }
            if self.textState == .prefilledSelected {
                self.viewController.selectAllText()
            }
        }
    }

    func submitProgrammatic(text: String, trigger: TextSubmissionTrigger = .programmatic) {
        unifiedToggleInputVC(viewController, didSubmitText: text, mode: .aiChat, trigger: trigger)
    }

    // MARK: - Edit mode

    private var editContinuation: CheckedContinuation<EditPromptReply, Never>?
    private var editHasResponsesToLose = false
    private var editCarriesPastedText = false

    func editPrompt(_ request: EditPromptRequest) async -> EditPromptReply {
        resolveEdit(.cancelled)
        pixelReporter.reportEditReceived()
        editCarriesPastedText = request.attachments.textPasted?.isEmpty == false
        beginEditMode(prompt: request.prompt,
                      attachments: makeAttachments(from: request),
                      hasResponsesToLose: request.hasResponsesToLose)
        return await withCheckedContinuation { editContinuation = $0 }
    }

    func cancelEdit() {
        endEditMode()
    }

    func beginEditMode(prompt: String, attachments: [UnifiedToggleInputAttachment] = [], hasResponsesToLose: Bool = false) {
        let wasEditing = isEditing
        editHasResponsesToLose = hasResponsesToLose
        isEditing = true
        // A re-entrant edit leaves `isEditing` already true, so its `didSet` skips
        // `applyEditMode()`; refresh here so the disclaimer reflects the new request.
        if wasEditing { applyEditMode() }
        showExpanded(prefilledText: prompt, inputMode: .aiChat, activatesInput: true)
        restoreAttachments(attachments)
        synchronizeTabAttachmentPreparations()
    }

    /// `collapses: false` when the caller sets the display state itself, e.g. on a tab change.
    func endEditMode(collapses: Bool = true) {
        guard isEditing else { return }
        exitEditMode(reply: .cancelled, collapses: collapses)
        pixelReporter.reportEditCancelled()
    }

    /// Shared teardown for leaving edit mode: resolves the pending edit with `reply` and resets the
    /// input. Callers fire the matching pixel, so submit-driven teardown isn't also counted as a cancel.
    private func exitEditMode(reply: EditPromptReply, collapses: Bool = true) {
        guard isEditing else { return }
        clearAttachments()
        isEditing = false
        editCarriesPastedText = false
        resolveEdit(reply)
        resetToolsSelection()
        setText("")
        if collapses { showCollapsed() }
    }

    private func resolveEdit(_ reply: EditPromptReply) {
        guard let continuation = editContinuation else { return }
        editContinuation = nil
        continuation.resume(returning: reply)
    }

    private func makeAttachments(from request: EditPromptRequest) -> [UnifiedToggleInputAttachment] {
        var attachments: [UnifiedToggleInputAttachment] = []
        for image in request.attachments.images ?? [] {
            guard let data = Data(base64Encoded: image.data), let uiImage = UIImage(data: data) else { continue }
            let fileName = "image.\(image.format == "png" ? "png" : "jpg")"
            attachments.append(.image(AIChatImageAttachment(image: uiImage,
                                                            fileName: fileName,
                                                            originalEncodedData: data,
                                                            originalFormat: image.format)))
        }
        for file in request.attachments.files ?? [] {
            guard let data = Data(base64Encoded: file.data) else { continue }
            attachments.append(.file(UnifiedToggleInputAttachmentPresenter.makeFileAttachment(data: data,
                                                                                              fileName: file.fileName,
                                                                                              mimeType: file.mimeType)))
        }
        if editCarriesPastedText {
            for pastedText in request.attachments.textPasted ?? [] {
                attachments.append(.pastedText(AIChatPastedText(content: pastedText.content)))
            }
        }
        return attachments
    }

    private func applyEditMode() {
        viewController.setEditMode(isEditing, showsReplaceDisclaimer: isEditing && editHasResponsesToLose)
        refreshFooterSuppression()
        promptLengthGate.refresh()
        delegate?.unifiedToggleInputDidChangeEditMode(isEditing)
    }

    // MARK: - New Chat Hints

    /// Holds new chat hints off from when a page asks for voice until the FE has closed voice for a second:
    /// the FE drops `mode=voice` from the URL before it paints, and settles the chat after it closes.
    func holdNewChatForVoice() {
        isVoiceRequestedForPage = true
        voiceHoldRelease?.cancel()
        voiceHoldRelease = nil
        refreshNewChatState()
    }

    private func holdNewChatAfterVoiceCloses() {
        isVoiceRequestedForPage = true
        voiceHoldRelease?.cancel()
        let release = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.voiceHoldRelease = nil
            self.isVoiceRequestedForPage = false
            self.refreshNewChatState()
        }
        voiceHoldRelease = release
        DispatchQueue.main.asyncAfter(deadline: .now() + newChatVoiceHoldAfterClose, execute: release)
    }

    var isNewChatHintsEligibleUser: Bool {
        newChatHintsEligibility.isEligibleUser(isFireTab: viewController.handler.isFireTab)
    }

    var isAIChatPromoClear: Bool { isAIChatPromoVisible == false }

    /// Runs with the flag off too: `aichat_new_chat_shown` counts new chats either way.
    private func refreshNewChatState() {
        defer {
            refreshNewChatHints()
            refreshPromptSuggestionsPoC()
        }
        guard newChatHintsFeature.isSupported else {
            newChatState = .none
            return
        }
        let url = boundUserScript?.webView?.url
        let state = NewChatState(
            isFullTabInput: host == .omnibar && isAITabState,
            isTabSelected: currentTabUID != nil && boundUserScript != nil && boundUserScriptTabUID == currentTabUID,
            // The page reports `ready` once it can take a prompt; it never sends `showChatInput` on a plain load.
            isInputReady: aiChatStatus == .ready && !isAIChatStatusFromEarlierDocument && aiChatInputBoxVisibility != .hidden,
            hasChat: hasSubmittedPrompt || url?.duckAIChatID != nil,
            carriesPrompt: url.map(Self.autoSubmitsPrompt) ?? false,
            isVoiceHeld: isVoiceSessionActive || isVoiceRequestedForPage || url?.isDuckAIVoiceMode == true,
            isEditing: isEditing
        )
        guard state != newChatState else { return }
        newChatState = state
        if newChatHintsFeature.isEnabled {
            logNewChatHintsState()
        }
    }

    // MARK: - P16 PoC

    private struct TabPromptSuggestionsRequestPoC: Equatable {
        let draftTabID: TabUID
        let attachmentID: UUID
        let sourceTabID: TabUID
        let url: URL
        let locale: String
        let pageSignals: AIChatPageTypeSignals?
        let isDocument: Bool
    }

    private func refreshPromptSuggestionsPoC() {
        guard attachmentController != nil, viewController.isViewLoaded else { return }
        let set = PromptSuggestionPoC.triggerSet(attachments: viewController.currentAttachments,
                                                 isCreateImageOn: toolsController.selectedTool == .imageGeneration)
        updatePlaceholderPoC(for: set)
        if let request = makeTabPromptSuggestionsRequestPoC() {
            resolveTabPromptSuggestionsPoC(request)
            return
        }
        tabPromptSuggestionsTaskPoC?.cancel()
        tabPromptSuggestionsTaskPoC = nil
        tabPromptSuggestionsRequestPoC = nil
        let isInputShown = isInputEditing || (host == .omnibar && isAITabState)
        let isVisible = isInputShown && inputMode == .aiChat && currentText.isEmpty && !viewController.isInputBlockedByUsageLimit
        setPromptSuggestionsPoC(isVisible ? set?.suggestions ?? [] : [])
    }

    private func makeTabPromptSuggestionsRequestPoC() -> TabPromptSuggestionsRequestPoC? {
        let attachments = viewController.currentAttachments
        let isFocusedOmnibarDraft = isOmnibarEditing && isOmnibarNewAIChatPrompt && restingSurface == .chrome
        let isFollowUpDraft = isAITabExpanded && newChatState.hasChat && newChatState.isSelectedTextInputReady
        guard host == .omnibar, newChatHintsFeature.isSupported, !isApplyingState, inputMode == .aiChat,
              let draftTabID = currentTabUID,
              isFocusedOmnibarDraft || ((isGuaranteedNewChat || isFollowUpDraft) && boundUserScriptTabUID == draftTabID),
              currentText.isEmpty, !viewController.isInputBlockedByUsageLimit,
              toolsController.selectedTool != .imageGeneration,
              attachments.count == 1, let attachment = attachments.first?.tabAttachment,
              attachment.linkPreview == nil, isFocusedOmnibarDraft || attachment.tabId != draftTabID,
              let preparation = tabAttachmentPreparations[attachment.id], preparation.canDeliverPreparedContext else { return nil }
        let metadata = preparation.pageSuggestionMetadata
        return TabPromptSuggestionsRequestPoC(draftTabID: draftTabID, attachmentID: attachment.id,
                                               sourceTabID: attachment.tabId, url: attachment.url, locale: Locale.current.identifier,
                                               pageSignals: metadata?.signals, isDocument: metadata?.isDocument ?? false)
    }

    private func resolveTabPromptSuggestionsPoC(_ request: TabPromptSuggestionsRequestPoC) {
        guard request != tabPromptSuggestionsRequestPoC else { return }
        tabPromptSuggestionsTaskPoC?.cancel()
        tabPromptSuggestionsRequestPoC = request
        setPromptSuggestionsPoC([])
        let input = ResolvePageSuggestionsInput(pageTypeSignals: request.pageSignals, url: request.url.absoluteString,
                                                uiLocale: request.locale, scope: .page, isDocument: request.isDocument)
        tabPromptSuggestionsTaskPoC = Task { [weak self] in
            let result = await DefaultContextualSuggestedPromptsProvider().resolveSuggestions(input)
            guard !Task.isCancelled, let self, makeTabPromptSuggestionsRequestPoC() == request else { return }
            setPromptSuggestionsPoC(result.suggestions.compactMap(PromptSuggestionPoC.init(pageSuggestion:)))
        }
    }

    private func setPromptSuggestionsPoC(_ suggestions: [PromptSuggestionPoC]) {
        guard suggestions != promptSuggestionsPoC else { return }
        promptSuggestionsPoC = suggestions
        onPromptSuggestionsPoCChanged?(suggestions)
    }

    private func updatePlaceholderPoC(for set: PromptSuggestionPoC.Set?) {
        let mode: AIChatPlaceholderState.ImageMode
        switch set {
        case .image: mode = .attachedImage
        case .file: mode = .attachedFile
        case .createImage, .none:
            guard [.attachedImage, .attachedFile].contains(viewController.handler.imagePromptMode) else { return }
            mode = toolsController.selectedTool == .imageGeneration ? .create : .none
        }
        guard viewController.handler.imagePromptMode != mode else { return }
        viewController.handler.imagePromptMode = mode
        viewController.refreshPlaceholderForCurrentMode()
    }

    /// Fills the draft and selects the part the user is meant to replace. Never sends.
    func performPromptSuggestionPoC(_ suggestion: PromptSuggestionPoC) {
        guard promptSuggestionsPoC.contains(suggestion),
              tabPromptSuggestionsRequestPoC == nil || tabPromptSuggestionsRequestPoC == makeTabPromptSuggestionsRequestPoC() else { return }
        setText(suggestion.text)
        activateInput()
        viewController.selectTextPoC(in: suggestion.selection ?? NSRange(location: suggestion.text.utf16.count, length: 0))
    }

    private var isTypeAtTipShown: Bool {
        footerController?.currentMessages.contains { $0.id == .multiTabPromotion } == true
    }

    private var isDraftEmpty: Bool {
        currentText.isEmpty && viewController.currentAttachments.isEmpty && toolsController.selectedTool == nil
    }

    /// Follows the new chat for the hint pixels and the cap, and publishes the hints to show.
    /// Only `refreshNewChatState` calls this, so the state it reads is never left over from the previous tab.
    private func refreshNewChatHints() {
        let state = newChatState
        guard let tab = currentTabUID, state.isTabSelected else {
            publishNewChatHints([])
            return
        }
        var isChatStarted = false
        if state.isGuaranteedNewChat {
            isChatStarted = newChatHintsUsage.newChatShown(tab: tab, isFireTab: viewController.handler.isFireTab)
        } else if state.isFullTabInput, state.hasChat || state.carriesPrompt {
            newChatHintsUsage.leftNewChat(tab: tab)
        }
        guard newChatHintsFeature.isEnabled, state.isGuaranteedNewChat else {
            publishNewChatHints([])
            return
        }
        // The cheap terms first: eligibility reads native storage. A spent usage limit disables the toolbar's
        // image and tools buttons, so it hides the hints they stand in for; Search mode can't use them either.
        guard isAIChatPromoClear, !isTypeAtTipShown, isDraftEmpty,
              !viewController.isInputBlockedByUsageLimit, inputMode == .aiChat else {
            publishNewChatHints([])
            return
        }
        let inputs = NewChatHintsInputs(
            isEligibleUser: isNewChatHintsEligibleUser,
            isGuaranteedNewChat: true,
            isPromoClear: true,
            isTypeAtTipHidden: true,
            isDraftEmpty: true,
            availableHints: NewChatHint.displayOrder.filter(canOfferNewChatHint)
        )
        let hints = inputs.visibleHints
        // New Chat in place starts a chat under hints already on screen; the row only reports a changed list.
        if isChatStarted, !hints.isEmpty, hints == newChatHints {
            newChatHintsDidAppear(hints)
        }
        publishNewChatHints(hints)
    }

    /// `tab` is on screen showing something other than Duck.ai, so any new chat it had is over. Not called for a tab
    /// the user only switched away from, so returning to its blank chat doesn't count it again.
    func tabLeftDuckAI(_ tab: TabUID) {
        newChatHintsUsage.leftNewChat(tab: tab)
    }

    /// The row put `hints` on screen, so they count as shown.
    /// Passed in rather than read back, as the row hears of new hints before `newChatHints` is set.
    func newChatHintsDidAppear(_ hints: [NewChatHint]) {
        guard let currentTabUID else { return }
        newChatHintsUsage.hintsShown(hints, tab: currentTabUID)
    }

    private func publishNewChatHints(_ hints: [NewChatHint]) {
        guard newChatHints != hints else { return }
        newChatHints = hints
    }

    private func capableModel(for hint: NewChatHint) -> AIChatModel? {
        NewChatHint.capableModel(for: hint, in: modelStore.models, selectedModelID: modelStore.persistedModelId)
    }

    /// A hint shows only if its tap can act: for photos and files, the picker it opens must accept the model the tap
    /// moves to. Checked against an empty chat, so it tests the attachment limits, not the room left in this chat.
    private func canOfferNewChatHint(_ hint: NewChatHint) -> Bool {
        guard let model = capableModel(for: hint) else { return false }
        let policy = UTIAttachmentPolicy(attachmentLimits: modelStore.attachmentLimits, attachmentUsage: nil, pendingAttachments: [], model: model)
        switch hint {
        case .imageGeneration: return true
        case .photo: return policy.canAttachImages
        case .documents: return policy.canAttachFiles && model.supportedFileTypes.contains { UTType(mimeType: $0) != nil }
        }
    }

    /// Ignored with the flag off: a tap can land after the flag turns off but before its update clears the row.
    func performNewChatHint(_ hint: NewChatHint) {
        guard newChatHintsFeature.isEnabled,
              let tab = currentTabUID, let index = newChatHints.firstIndex(of: hint),
              let model = capableModel(for: hint) else { return }
        newChatHintsUsage.hintTapped(hint, position: index + 1, tab: tab)
        switch hint {
        case .imageGeneration:
            // The Create Image switch shows the "Now using …" notice when it moves the model.
            if !(isUpdatedCreateImageEnabled && canSwitchModelForImageGeneration) {
                switchModel(to: model)
            }
            selectTool(.imageGeneration, createImageEntryPoint: .newChatHint)
            if isInputPaneExpanded {
                activateInput()
            } else {
                showExpanded(inputMode: .aiChat)
            }
        case .documents, .photo:
            switchModel(to: model)
            // Moving the model can change the page, so only act if this is still the same blank chat.
            guard newChatState.isGuaranteedNewChat, currentTabUID == tab, !isOnboardingLocked else { return }
            // The sheet goes up over the input as it is: expanding first would raise the keyboard under it. Closing
            // it, by a pick or a cancel, expands the input (`expandIfOnExpandedInputHost`).
            if hint == .documents {
                attachmentController.presentFilePicker(entryPoint: .newChatHint) { [weak self] in
                    self?.newChatHintsUsage.filePickerCancelled()
                }
            } else {
                attachmentController.presentPhotoPicker()
            }
        }
    }

    /// Call from every path that sends a prompt, before it marks the chat as started.
    /// `prompt` is what was sent: a voice or suggestion prompt leaves the draft's attachments and tool behind.
    private func reportNewChatPromptSubmitted(_ prompt: NewChatHintsPixel.FirstPrompt) {
        guard let tab = currentTabUID else { return }
        let state = newChatState
        newChatHintsUsage.promptSubmitted(
            tab: tab,
            isNewChat: state.isFullTabInput && !state.hasChat && !state.carriesPrompt,
            prompt: prompt
        )
    }

    /// Moves this chat to `model` without a notice. Not kept as the user's pick, so the model new chats start on stays
    /// theirs.
    private func switchModel(to model: AIChatModel) {
        guard model.id != modelStore.persistedModelId else { return }
        modelSelector.switchModelForThisChat(model.id)
    }

    private func logNewChatHintsState() {
        let state = newChatState
        let promo = isAIChatPromoVisible.map { String($0) } ?? "nil"
        let terms = "fullTab=\(state.isFullTabInput) selected=\(state.isTabSelected) "
            + "inputReady=\(state.isInputReady) hasChat=\(state.hasChat) carriesPrompt=\(state.carriesPrompt) "
            + "voice=\(state.isVoiceHeld) editing=\(state.isEditing)"
        Logger.unifiedInputState.debug("[NewChatHints] isGuaranteedNewChat=\(state.isGuaranteedNewChat, privacy: .public) promoVisible=\(promo, privacy: .public) [\(terms, privacy: .public)]")
    }

    private static func autoSubmitsPrompt(_ url: URL) -> Bool {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains {
            $0.name == AIChatURLParameters.autoSubmitPromptQueryName && $0.value == AIChatURLParameters.autoSubmitPromptQueryValue
        } == true
    }

    // MARK: - Usage Warnings

    private func setUpFooter(subscriptionManager: any SubscriptionManager, termsOfServiceStore: DuckAiTermsOfServiceStore?) {
        // The persisted id, not the live one: before a chat starts it is what a prompt would use.
        let selectedModelIdProvider: () -> String? = { [weak self] in self?.persistedModelId }
        let viewModel = usageLimitsStore?.makeWarningViewModel(
            modelSuggester: DuckAiModelSuggester(
                modelsProvider: { [weak self] in self?.models ?? [] },
                currentModelIdProvider: selectedModelIdProvider,
                requirementsProvider: { [weak self] in self?.chatCapabilityRequirements ?? .plainText }
            ),
            selectedModelId: selectedModelIdProvider,
            isTrialEligible: { subscriptionManager.isUserEligibleForFreeTrial() },
            // Re-read per refresh: an isolated fire session has no usage worth warning about, and
            // must never surface the regular session's.
            isFireMode: { [weak self] in self?.viewController.handler.isFireTab ?? false }
        )
        viewModel?.onAction = { [weak self] action in
            self?.handleUsageWarningAction(action)
        }
        attachmentPrivacyNoticeSource = UTIFooterAttachmentPrivacyNoticeSource(
            attachmentKind: { [weak self] in
                self?.viewController.currentAttachments.lazy.compactMap { UTIAttachmentPrivacyKind(attachment: $0) }.first
            },
            isEnabled: { [weak self] in
                guard let self, !isApplyingState else { return false }
                return featureFlagger.isFeatureOn(.unifiedToggleInputAttachmentPrivacy)
            }
        )
        multiTabPromotionSource = UTIFooterMultiTabPromotionSource(
            feature: { [weak self] in self?.tabAttachmentFeature },
            isEligible: { [weak self] in
                guard let self, !self.isApplyingState, !self.hasSubmittedPrompt,
                      self.attachmentController?.canUseTabAttachments == true else { return false }
                return self.isOmnibarSession || self.isAITabState
                    || (self.isContextualChatState && !self.contextualChatHasActiveConversation())
            }
        )
        footerController = UTIFooterController(viewModel: viewModel,
                                              termsOfServiceStore: termsOfServiceStore,
                                              highUsageNotice: viewModel == nil ? nil : makeHighUsageNoticeSource(),
                                              attachmentPrivacyNotice: attachmentPrivacyNoticeSource,
                                              multiTabPromotion: multiTabPromotionSource,
                                              defaultModelNudge: makeDefaultModelNudgeSource(),
                                              measurement: makeUsageWarningMeasurement(),
                                              highUsageMeasurement: makeUsageWarningMeasurement(),
                                              createImagePixelFiring: createImagePixelFiring,
                                              allowsSubscriptionUpsell: { [weak self] in
                                                  self?.modelStore.allowsSubscriptionUpsell ?? false
                                              },
                                              isAttachmentErrorEnabled: { [weak self] in
                                                  self?.isAttachmentErrorFooterEnabled ?? false
                                              })
        footerController?.onAttachmentPrivacyEvent = { [weak self] action, kind in
            self?.pixelReporter.reportAttachmentPrivacy(action, kind: kind)
        }
        footerController?.onOpenDefaultModelSettings = { [weak self] route in
            guard let self else { return }
            switch route {
            case .boundPage:
                guard let boundUserScript else { return }
                pixelReporter.reportDefaultModelNudgeSettingsTapped()
                // Settings open as a sheet over the page, which the expanded input and keyboard would cover.
                setAside()
                boundUserScript.submitOpenSettingsAction(params: .defaultModelPicker)
            case .newTab:
                pixelReporter.reportDefaultModelNudgeSettingsTapped()
                // The sheet closes as the tab opens, as for any footer link there.
                let settingsURL = AIChatURLParameters.settingsOpenURL(from: aiChatSettings.aiChatURL)
                delegate?.unifiedToggleInputDidRequestOpenInNewTab(settingsURL)
            }
        }
        footerController?.presenter = viewController
        // The "type @" tip hides the new chat hints while it shows.
        footerController?.onMessagesChanged = { [weak self] in self?.refreshNewChatState() }
        footerController?.onInputBlockChanged = { [weak self] blocked in
            self?.viewController.isInputBlockedByUsageLimit = blocked
            self?.tabMentionController?.refresh()
            self?.refreshNewChatState()
        }
        footerController?.onTermsOfServiceVisibilityChanged = { [weak self] isVisible in
            guard let self else { return }
            if isVisible { inputOutcomeMeasurement.termsOfServiceDisclaimerBecameVisible() }
            syncInputBehaviorToHandler()
            updateFloatingReturnKeyState()
            onFloatingReturnKeyAvailabilityChanged?()
        }

        // Also what brings a message back after the user has acted on the previous one.
        usageLimitsStore?.snapshotUpdates?
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.footerController?.refresh() }
            .store(in: &cancellables)
    }

    private var isAttachmentErrorFooterEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatPageContextErrors)
    }

    private var enabledAttachmentErrors: UTIAttachmentErrorSlot? {
        isAttachmentErrorFooterEnabled ? footerController?.attachmentErrors : nil
    }

    /// Why the model picker disables `model`; nil while attachment errors are off.
    private func unsupportedAttachmentsNotice(for model: AIChatModel) -> String? {
        guard enabledAttachmentErrors != nil else { return nil }
        return UTIAttachmentPolicy.unsupportedAttachmentsNotice(for: model, attachments: viewController.currentAttachments)
    }

    /// A flag change moves attachment errors between the footer and the banner, so neither keeps a stale one.
    private func attachmentErrorFooterAvailabilityMayHaveChanged() {
        guard isAttachmentErrorFooterEnabled != isAttachmentErrorFooterShown else { return }
        isAttachmentErrorFooterShown = isAttachmentErrorFooterEnabled
        if !isAttachmentErrorFooterShown {
            footerController?.attachmentErrors.reset()
            attachmentController.restoreHiddenAttachments()
        } else {
            viewController.clearAttachmentValidationError()
        }
        attachmentController.syncValidationErrorForCurrentMode()
        footerController?.refreshAttachmentError()
    }

    private func makeDefaultModelNudgeSource() -> UTIFooterDefaultModelNudgeSource {
        UTIFooterDefaultModelNudgeSource(context: { [weak self] in
            guard let self, !isApplyingState else { return nil }
            return UTIDefaultModelNudgeContext(isFeatureOn: featureFlagger.isFeatureOn(.aiChatDefaultModelNudge),
                                               isFireMode: viewController.handler.isFireTab,
                                               isPad: UIDevice.current.userInterfaceIdiom == .pad,
                                               surface: pixelSurface,
                                               newChatDefault: modelStore.newChatDefaultSelection,
                                               selectedModelId: persistedModelId,
                                               isNewChat: !hasSubmittedPrompt,
                                               settingsRoute: defaultModelNudgeSettingsRoute)
        })
    }

    /// The contextual sheet always leaves for a Duck.ai tab: before its first prompt it has no page bound.
    private var defaultModelNudgeSettingsRoute: UTIDefaultModelNudgeSettingsRoute? {
        if host == .contextualChat { return .newTab }
        return boundUserScript == nil ? nil : .boundPage
    }

    /// Stops the cheaper-model CTA suggesting something that can't handle the current draft.
    /// Invalid files are left out: they never reach a prompt, so they constrain nothing.
    private var chatCapabilityRequirements: DuckAiChatCapabilityRequirements {
        let attachments = viewController.currentAttachments
        return DuckAiChatCapabilityRequirements(
            needsImageUpload: attachments.contains(where: \.isImage),
            requiredMimeTypes: attachments.compactMap { $0.fileAttachment?.mimeType },
            requiredTools: toolsController.selectedTool.map { [$0] } ?? []
        )
    }

    /// The surface is read per fire: this one coordinator serves the address bar, the Duck.ai tab
    /// and the contextual sheet.
    private func makeUsageWarningMeasurement() -> DuckAiUsageWarningMeasurement {
        DuckAiUsageWarningMeasurement(
            pixelFiring: DuckAiUsageWarningPixelAdapter(surface: { [weak self] in self?.pixelSurface ?? .addressBar })
        )
    }

    /// The persisted id, matching what the warning's own suggester reasons about.
    private func makeHighUsageNoticeSource() -> UTIFooterHighUsageNoticeSource {
        UTIFooterHighUsageNoticeSource(modelProvider: { [weak self] in
            guard let self, let id = persistedModelId else { return (nil, nil) }
            return (id, models.first { $0.id == id }?.shortName)
        })
    }

    private func handleUsageWarningAction(_ action: DuckAiUsageAction) {
        switch action {
        case .switchToModel(let suggestion), .switchToFreeModel(let suggestion):
            // Routed through the selector so a gated suggestion still lands on the upsell — the
            // suggester only offers accessible models, so this always applies one.
            modelSelector.handleModelSelection(suggestion.modelId)
        case .tryForFree:
            subscriptionUpsellPresenter.presentPurchaseFlow(origin: usageWarningFunnelOrigin)
        case .startUsingWeeklyLimit(let entries):
            // Pushed to the live chat, the way a model change is. With no chat bound there is
            // nothing to push to, so it falls back to the entry web reads on its next hydration —
            // which is what macOS does throughout.
            if let boundUserScript {
                Logger.duckAIUsageWarnings.debug("[UsageWarnings] weekly-limit hand-off: chat is live, pushing the action")
                boundUserScript.submitStartUsingWeeklyLimitAction()
            } else {
                Logger.duckAIUsageWarnings.debug("[UsageWarnings] weekly-limit hand-off: no chat bound, writing the entry")
                usageLimitsStore?.write(entries)
            }
        }
    }

    private var usageWarningFunnelOrigin: SubscriptionFunnelOrigin {
        isDuckAISurfaceForAttribution ? .duckAIUsageLimit : .addressBarUsageLimit
    }

    private func refreshFooterSuppression() {
        let suppressed = inputMode != .aiChat
        Logger.duckAIUsageWarnings.debug("[UsageWarnings] suppression inputs: isEditing=\(self.isEditing, privacy: .public) mode=\(String(describing: self.inputMode), privacy: .public) → \(suppressed, privacy: .public)")
        footerController?.setEditing(isEditing)
        footerController?.setSuppressed(suppressed)
    }

    func hide() {
        endEditMode(collapses: false)
        cancelPendingOmnibarFocus()
        keyboardMonitor.disarm()
        displayState = .hidden
        endMultiTabPromotionOpening()
        isClearingModelPickerPinWithoutPersist = true
        isModelPickerForcedVisible = false
        isClearingModelPickerPinWithoutPersist = false
        isSubmitBlockedByRecoveryCard = false
        syncInputBehaviorToHandler()
        isInputVisibleForKeyboard = true
        // The live state is no longer authoritative for the previous tab; clearing
        // currentTabUID prevents the next activateForTab from snapshotting the
        // (now tool-cleared) live state back over the previous tab's stored entry.
        // Fire the wide-event cancellation here too — `activateForTab` skips it once
        // currentTabUID is nil, so Duck.ai → non-AI transitions would otherwise orphan.
        if let previousTabUID = currentTabUID {
            wideEventReporter.recordTabSwitchedAwayDuringGeneration(tabID: previousTabUID)
        }
        currentTabUID = nil
        refreshNewChatState()
        resetToolsSelection()
        clearAttachments()
        setText("")
        updateFloatingReturnKeyState()

        let renderState = computeRenderState()
        viewController.apply(renderState.viewConfig, animated: false)
        applyToolbarPresentation()
        viewController.deactivateInput()
        footerController?.resetForPoseChange()
        syncInputOutcomeMeasurement()
        intentSubject.send(.hide)
    }

    // MARK: - Omnibar State


    func activateFromOmnibar(prefilledText: String? = nil,
                             inputMode: TextEntryMode = .search,
                             placement: FocusedInputPlacement = .top,
                             allowsInactiveFocus: Bool = false,
                             isFocusRequestValid: @escaping () -> Bool = { true },
                             onFocus: ((Bool) -> Void)? = nil) {
        // The resting card is already expanded, and its tools carry into the session.
        let startsFromRestingCard = isParkedOnNewTabPage
        let restingCardMode = viewController.inputMode
        onWillActivateFromOmnibar?()
        restoreAttachmentsRetainedForDismiss()
        let tabAttachmentDraftText = browserTabAttachmentDraftText()
        keyboardMonitor.arm(awaiting: placement.cardPosition == .top)
        displayState = .omnibar(.active)
        beginMultiTabPromotionOpening()
        if host == .omnibar {
            pixelReporter.reportOmnibarInputSurfaceShown()
        }
        // Omnibar without a toggle UI locks to .search; inlined to avoid an ordering coupling with `effectiveInputMode`.
        setInitialInputMode(isToggleEnabled ? inputMode : .search)
        self.placement = placement
        syncContentPlacement()
        viewController.handler.hidesVoiceButton = false
        isInputVisibleForKeyboard = true
        hasSubmittedPrompt = false
        viewController.handler.resetInteractionState()
        if startsFromRestingCard {
            refreshToolsPresentation()
        } else {
            resetToolsSelection()
        }
        modelSelector.updateModelChipVisibility()
        syncHasSubmittedPromptToHandler()
        Logger.duckAIUsageWarnings.debug("[UsageWarnings] omnibar session starting mode=\(String(describing: self.inputMode), privacy: .public)")
        refreshFooterSuppression()
        footerController?.refresh()
        syncInputOutcomeMeasurement()

        if !startsFromRestingCard {
            viewController.applyCardLayout(.collapsed, animated: false)
        }
        let renderState = computeRenderState()

        // Set text before apply so clearDismissSnapshot sees the correct handler state when
        // it fires inside applyCardLayout — otherwise textRightInset starts at the no-button value.
        if let tabAttachmentDraftText {
            textModel.setText(tabAttachmentDraftText)
            omnibarPrefilledText = nil
        } else if let text = prefilledText, !text.isEmpty {
            textModel.setText(text)
            textModel.markPrefilledSelected()
            omnibarPrefilledText = text
        } else {
            omnibarPrefilledText = nil
        }
        updateFloatingReturnKeyState()

        // A mode picked on the resting card changes the card's height here; the show, not the host, sizes it.
        viewController.performInputModeChanges {
            viewController.apply(renderState.viewConfig, animated: false)
        }
        applyToolbarPresentation()
        fetchModels()

        let expandedHeight = editingHeight()

        // Pre-stage to the pose the input leaves from (the address bar, or the resting card a mode may have been
        // picked on) so the intent handler animates from initial to final height.
        if startsFromRestingCard {
            viewController.stageToolbar(for: restingCardMode)
        } else {
            viewController.prepareForOmnibarEditingShow()
        }
        let initialHeight = editingHeight()
        intentSubject.send(.showOmnibarEditing(expandedHeight: initialHeight, pendingExpandedHeight: expandedHeight))

        if placement.cardPosition == .top {
            keyboardMonitor.scheduleFallback()
        }

        requestOmnibarInputFocus(isRequestValid: isFocusRequestValid, completion: onFocus, allowsInactive: allowsInactiveFocus)
    }

    /// Leaves the input as its back control does, wherever that control sits.
    func goBack() {
        if host == .omnibar {
            pixelReporter.reportBackButtonPressed()
        }
        // Visual-only snap to the omnibar destination; then route through the shared dismiss handler.
        applyDismissSnapshotIfLandingOnOmnibar()
        contentViewController.onDismissRequested?()
    }

    /// Fires when the user picks a mode, before the logo fade that delays `modeChangePublisher`.
    var onModeChangeStarted: ((TextEntryMode) -> Void)?

    /// Runs a mode change that swaps the keyboard's keys, so its motion can wait for the new keys.
    var performKeyboardSwappingChange: ((_ mode: TextEntryMode, _ change: () -> Void) -> Void)?

    /// Places a focused omnibar card for `mode`, before anything moves it there. The content takes the mode
    /// first, so it never shows the old mode's empty state at the new placement.
    func placeOmnibarCard(at newPlacement: FocusedInputPlacement, for mode: TextEntryMode) {
        guard isOmnibarSession, placement != newPlacement else { return }
        syncContentInputMode(mode, animated: false)
        notifyingFloatingReturnKeyAvailability { placement = newPlacement }
        syncContentPlacement()
    }

    /// Beside a bottom address bar the card stays where it is, so its chrome takes the new placement at once.
    func placeOmnibarCardInPlace(at newPlacement: FocusedInputPlacement, for mode: TextEntryMode) {
        guard isOmnibarSession, placement != newPlacement else { return }
        placeOmnibarCard(at: newPlacement, for: mode)
        viewController.apply(computeRenderState().viewConfig, animated: true)
    }

    /// Commits the mode the user just picked inside the card's motion, so the card resizes, and the toggle slides,
    /// on the same timing as it moves; returns the card's new editing height.
    func commitModeForCardMove(_ inputMode: TextEntryMode) -> CGFloat {
        guard isOmnibarSession else { return editingHeight() }
        notifyingFloatingReturnKeyAvailability { updateInputMode(inputMode, animated: true) }
        viewController.apply(computeRenderState().viewConfig, animated: false)
        viewController.view.layoutIfNeeded()
        return editingHeight()
    }

    private func notifyingFloatingReturnKeyAvailability(_ change: () -> Void) {
        let usedFloatingReturnKey = usesFloatingReturnKey
        change()
        if usesFloatingReturnKey != usedFloatingReturnKey {
            onFloatingReturnKeyAvailabilityChanged?()
        }
    }

    /// Resumes the existing editor without resetting its draft, mode, tools, or entrance presentation.
    func restoreOmnibarInputOnAppOpen(isRequestValid: @escaping () -> Bool = { true }, completion: @escaping (Bool) -> Void) {
        guard isOmnibarSession, !isOnboardingLocked, isRequestValid() else {
            completion(false)
            return
        }
        if viewController.isViewLoaded, viewController.isInputFirstResponder {
            completion(true)
            return
        }
        requestOmnibarInputFocus(isRequestValid: isRequestValid, completion: completion, allowsInactive: true)
    }

    private func requestOmnibarInputFocus(isRequestValid: @escaping () -> Bool,
                                          completion: ((Bool) -> Void)?,
                                          allowsInactive: Bool) {
        pendingOmnibarFocusRequests.append((isRequestValid, completion, allowsInactive))
        guard !isOmnibarFocusPending else { return }
        isOmnibarFocusPending = true
        omnibarFocusWorkID = UUID()
        let workID = omnibarFocusWorkID
        scheduleInputFocus { [weak self] in
            guard let self, self.isOmnibarFocusPending, self.omnibarFocusWorkID == workID else { return }
            let requests = self.pendingOmnibarFocusRequests
            self.pendingOmnibarFocusRequests = []
            self.isOmnibarFocusPending = false
            let validRequests = requests.map { $0.isValid() && ($0.allowsInactive || self.isOmnibarEditing) }
            let selectsPrefill = zip(requests, validRequests).contains { !$0.0.allowsInactive && $0.1 }
            guard self.isOmnibarSession, !self.isOnboardingLocked, validRequests.contains(true) else {
                requests.forEach { $0.completion?(false) }
                return
            }
            self.viewController.activateInput()
            let didFocus = self.omnibarFocusWorkID == workID && self.viewController.isInputFirstResponder
            if didFocus, !self.isOmnibarEditing {
                self.transitionOmnibarToActive()
            }
            for (request, valid) in zip(requests, validRequests) {
                request.completion?(valid && didFocus && self.omnibarFocusWorkID == workID &&
                                    self.isOmnibarSession && !self.isOnboardingLocked &&
                                    self.viewController.isInputFirstResponder && request.isValid())
            }
            guard selectsPrefill, self.omnibarPrefilledText != nil else { return }
            self.scheduleInputFocus { [weak self] in
                guard let self, self.omnibarFocusWorkID == workID, self.isOmnibarEditing,
                      requests.contains(where: { !$0.allowsInactive && $0.isValid() }) else { return }
                self.viewController.selectAllText()
            }
        }
    }

    private func cancelPendingOmnibarFocus() {
        omnibarFocusWorkID = UUID()
        isOmnibarFocusPending = false
        let requests = pendingOmnibarFocusRequests
        pendingOmnibarFocusRequests = []
        requests.forEach { $0.completion?(false) }
    }

    private func browserTabAttachmentDraftText() -> String? {
        guard host == .omnibar, case .available = tabAttachmentFeature?.state,
              let uid = currentTabUID, tabAttachmentSource?.currentTabID == uid,
              viewController.currentAttachments.contains(where: \.isTab) else { return nil }
        return stateStore.state(for: uid).text
    }

    func deactivateToOmnibar(resetView: Bool = true,
                             animateDismiss: Bool = true,
                             reattachingOmnibar: Bool = true) {
        guard completeOmnibarDeactivation(resetView: resetView) else { return }
        intentSubject.send(.hideOmnibarEditing(animated: animateDismiss, reattachingOmnibar: reattachingOmnibar))
    }

    @discardableResult
    func completeOmnibarDeactivation(resetView: Bool = true) -> Bool {
        guard isOmnibarSession else { return false }
        cancelPendingOmnibarFocus()
        inputMode = committedInputMode
        keyboardMonitor.disarm()
        displayState = .hidden
        endMultiTabPromotionOpening()
        placement = .bottom
        isInputVisibleForKeyboard = true
        syncInputBehaviorToHandler()
        // Text clear is deferred to dismiss completion — avoids placeholder flash mid-collapse.
        resetToolsSelection()
        clearAttachmentsForDismiss()
        updateFloatingReturnKeyState()

        if resetView {
            let renderState = computeRenderState()
            viewController.apply(renderState.viewConfig, animated: false)
        }
        applyToolbarPresentation()
        syncInputOutcomeMeasurement()
        // Resign is sequenced by the dismiss animation, not here — see `hideUnifiedToggleInputOmnibar`.
        return true
    }

    func updateToggleEnabled(_ enabled: Bool) {
        guard enabled != isToggleEnabled else { return }
        isToggleEnabled = enabled
        // Pass `showsToolbar` derived from the coordinator's render-state rule rather than
        // letting the view re-derive it locally — the view doesn't know `isAITabState`, and
        // recomputing from `inputMode == .aiChat && enabled` alone would strip the AI toolbar
        // on a Duck.ai tab when the user disables the toggle.
        viewController.updateToggleEnabled(enabled, showsToolbar: computeRenderState().cardLayout.showsToolbar)
        let effective = effectiveInputMode(for: inputMode)
        let inputModeChanged = effective != inputMode
        if inputModeChanged {
            inputMode = effective
            syncInputBehaviorToHandler()
        }
        // Apply outside the inputMode gate so visibility-only flips (kill switch on Duck.ai tabs) still propagate to the view.
        viewController.apply(computeRenderState().viewConfig, animated: false)
        if inputModeChanged {
            refreshToolsPresentation()
            modeChangeSubject.send(effective)
            attachmentController.syncValidationErrorForCurrentMode()
            syncInputOutcomeMeasurement()
        }
        updateFloatingReturnKeyState()
    }

    /// Without a visible toggle the user can't switch mode — omnibar locks to `.search`, AI tabs to `.aiChat`.
    /// Keyed on `isToggleVisible` so the clamp fires when the kill switch hides the toggle, not just when the setting is off.
    private func effectiveInputMode(for requestedMode: TextEntryMode) -> TextEntryMode {
        guard !isToggleVisible else { return requestedMode }
        if isOmnibarSession { return .search }
        if isContextualChatState { return .aiChat }
        if isAITabState { return .aiChat }
        return requestedMode
    }

    func editingHeight() -> CGFloat {
        let screenWidth = viewController.view.window?.bounds.width ?? viewController.view.bounds.width
        let height = viewController.view.systemLayoutSizeFitting(
            CGSize(width: screenWidth, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return height
    }

    // MARK: - Text Management

    func setText(_ text: String) {
        textModel.setText(text)
    }

    // MARK: - Input Management

    func updateInputMode(_ mode: TextEntryMode, animated: Bool) {
        let effectiveMode = effectiveInputMode(for: mode)
        let didModeChange = inputMode != effectiveMode
        let needsViewSync = viewController.inputMode != effectiveMode
        guard didModeChange || needsViewSync else { return }

        let isDismissingOmnibarNewPromptToolbar = isOmnibarNewAIChatPrompt && effectiveMode == .search
        if isDismissingOmnibarNewPromptToolbar {
            viewController.prepareToolbarSubmitStyleForDismissal()
        }

        if didModeChange && host == .omnibar {
            pixelReporter.reportModeSwitched(to: effectiveMode, currentText: currentText, defaultOmnibarMode: aiChatSettings.defaultOmnibarMode)
        }

        inputMode = effectiveMode
        updateInitialPromptPreparationState()
        syncInputBehaviorToHandler()
        updateFloatingReturnKeyState()
        promptLengthGate.refresh()

        // Wraps toolbar-height update + content-swap broadcast in one CATransaction so they animate
        // together; otherwise the content snaps while the toolbar is still growing.
        let applyModeChange = { [self] in
            viewController.performInputModeChanges {
                applyFooterAndViewInputMode(effectiveMode, syncsView: needsViewSync, animated: animated)
            }
            if didModeChange {
                modeChangeSubject.send(effectiveMode)
                userModeChangeSubject.send(effectiveMode)
            }
        }

        if animated && UIView.inheritedAnimationDuration == 0 {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
                applyModeChange()
                // Push the new mode's content inset here (target height) so the suggestions content and
                // the logo move in the same pass as the bar — not reactively after the height callback.
                if didModeChange { self.pushContentInsets() }
            }
        } else {
            applyModeChange()
            if didModeChange { pushContentInsets() }
        }

        applyToolbarPresentation()
        if didModeChange {
            attachmentController.syncValidationErrorForCurrentMode()
            recordUserChoiceToStore()
            syncInputOutcomeMeasurement()
        }
    }

    /// Shows or suppresses the Duck.ai footer and applies `mode` to the input view, in the order the mode change needs.
    private func applyFooterAndViewInputMode(_ mode: TextEntryMode, syncsView: Bool, animated: Bool) {
        // The Duck.ai footer joins the bar before the bar resizes for the mode, so every height the
        // content follows already includes it. The first switch builds the toolbar slowly enough to show it.
        // Leaving Duck.ai, it goes after the mode: the mode moves focus to another text control, and the
        // keyboard reload lays the window out unanimated, which would stretch the card into the footer's room.
        let footerChangesFirst = mode == .aiChat
        if footerChangesFirst { refreshFooterSuppression() }
        if syncsView {
            viewController.setInputMode(mode, animated: animated)
        }
        if !footerChangesFirst { refreshFooterSuppression() }
    }

    func syncInputModeFromExternalSource(_ mode: TextEntryMode) {
        let effectiveMode = effectiveInputMode(for: mode)
        let didModeChange = inputMode != effectiveMode
        let needsViewSync = viewController.inputMode != effectiveMode
        guard didModeChange || needsViewSync else { return }

        inputMode = effectiveMode
        updateInitialPromptPreparationState()
        syncInputBehaviorToHandler()
        updateFloatingReturnKeyState()
        promptLengthGate.refresh()
        if needsViewSync {
            viewController.setInputMode(effectiveMode, animated: false)
        }
        if didModeChange {
            modeChangeSubject.send(effectiveMode)
            refreshToolsPresentation()
            syncInputOutcomeMeasurement()
        }
        updateToolbarAIVoiceChat()
    }

    func updateOmnibarInputVisibility(_ isInputVisible: Bool, isDismissingOmnibar: Bool = false) {
        guard isInputVisibleForKeyboard != isInputVisible else { return }
        isInputVisibleForKeyboard = isInputVisible
        syncInputBehaviorToHandler()
        updateFloatingReturnKeyState()
        let isAITabSearch = isSearchOnAITab

        switch (displayState, isInputVisible) {
        case (.omnibar(.active), false) where isDismissingOmnibar:
            keyboardMonitor.disarm()
        case (.omnibar(.active), false) where keyboardMonitor.isAwaitingPresentation:
            return
        case (.omnibar(.active), false) where viewController.isInputFirstResponder:
            // A hardware keyboard is connected (or the keyboard frame went off-screen)
            // while the user is still actively editing. Treat the input as in-use and
            // skip the dismissal — otherwise the bar collapses on every keystroke.
            keyboardMonitor.cancelFallback()
        case (.omnibar(.active), false):
            keyboardMonitor.cancelFallback()
            transitionOmnibarToInactive()
        case (.omnibar(.inactive), true):
            transitionOmnibarToActive()
        case (.omnibar(.active), true):
            keyboardMonitor.disarm()
        case (.aiTab(.expanded), _) where isAITabSearch:
            let renderState = computeRenderState()
            viewController.apply(renderState.viewConfig, animated: false)
        default:
            break
        }
    }

    func activateInput() {
        guard !isOnboardingLocked else { return }
        viewController.activateInput()
    }

    /// The collapsed AI-tab fire button. Exposed for `ViewHighlighter` targeting during onboarding.
    var aiTabFireButton: UIButton { viewController.aiTabFireButton }

    func setContextualCollapsedAccessories(_ accessories: UnifiedToggleInputFlankingAccessories, animated: Bool = true) {
        guard stateMachine.contextualCollapsedAccessories != accessories else { return }
        stateMachine.contextualCollapsedAccessories = accessories
        viewController.apply(computeRenderState().viewConfig, animated: animated)
    }

    /// Locks or unlocks the input bar during the Duck.ai fire onboarding path.
    /// When locked the text field cannot be activated and the collapsed bar ignores taps.
    func setOnboardingControlsLocked(_ locked: Bool) {
        isOnboardingLocked = locked
        viewController.setOnboardingDimmed(locked)
    }

    func dismissOmnibarKeyboard() {
        guard isInputPaneExpanded else { return }
        viewController.deactivateInput()
    }

    func setEscapeHatch(_ model: EscapeHatchModel) {
        contentViewController.setEscapeHatch(model)
    }

    func clearEscapeHatch() {
        contentViewController.setEscapeHatch(nil)
    }

    func updateVoiceSearchAvailability(_ enabled: Bool) {
        viewController.isVoiceSearchAvailable = enabled
    }

    func updateAIChatShortcutAvailability(_ available: Bool) {
        viewController.handler.isAIChatShortcutAvailable = available
    }

    func updateAIChatShortcutEmptyInputMenu(_ menu: UIMenu?) {
        viewController.aiChatShortcutEmptyInputMenu = menu
    }

    func updateIsFireTab(_ isFireTab: Bool) {
        guard viewController.handler.isFireTab != isFireTab else { return }
        viewController.handler.isFireTab = isFireTab
        viewController.refreshFireMode(fireMode: isFireTab)
        contentViewController.refreshFireMode(fireMode: isFireTab)
        modelStore.observeUserDefaultModel(in: userDefaultModelStorage(isFireTab))
    }

    private func transitionOmnibarToInactive() {
        keyboardMonitor.clearAwaiting()
        displayState = .omnibar(.inactive)
        let renderState = computeRenderState()
        // Animated so a concurrent mode change doesn't get snapped to final layout non-animatedly.
        viewController.apply(renderState.viewConfig, animated: true)
        intentSubject.send(.showOmnibarInactive)
    }

    private func transitionOmnibarToActive() {
        keyboardMonitor.disarm()
        displayState = .omnibar(.active)
        syncInputBehaviorToHandler()
        updateFloatingReturnKeyState()
        let renderState = computeRenderState()
        viewController.apply(renderState.viewConfig, animated: false)
        intentSubject.send(.showOmnibarActive)
    }

    func clearText() {
        textModel.clearForDismiss()
    }

    func stopGeneratingButtonTapped() {
        viewController.handler.stopGeneratingButtonTapped()
    }

    // MARK: - External Submissions

    var hasBoundUserScript: Bool {
        boundUserScript != nil
    }

    func submitVoicePrompt(_ text: String) {
        guard let userScript = boundUserScript else { return }
        // Ahead of the collapse below, which closes the input.
        inputOutcomeMeasurement.record(.promptSubmitted(.other))
        let configuration = voicePromptSubmissionConfiguration
        recordDuckAISubmissionStarted(
            reasoningEffort: configuration.reasoningEffort,
            inputMode: .voice,
            frontendDeliveryPath: .userScript,
            hasPageContext: userScript.attachedPageContextProvider?() != nil,
            toolsSelected: false,
            attachmentsSelected: false
        )
        reportNewChatPromptSubmitted(.init())
        markActiveChatPromptSubmitted()
        resetToolsSelection()
        clearStoreEntryAfterSubmission()
        showCollapsed()
        let didSendBridgeMessage = userScript.canDispatchBridgeMessages
        userScript.submitPrompt(text, attachments: .none, modelId: configuration.modelId, reasoningEffort: configuration.reasoningEffort)
        recordDuckAIPromptDelivered(wasQueued: false, didSendBridgeMessage: didSendBridgeMessage)
        featureDiscovery.markDuckAIPromptSubmitted()
    }

    /// Suggestions sent from outside the input never tap Ask, so they accept nothing.
    func prepareExternalPromptSubmission() -> (modelId: String?, reasoningEffort: AIChatReasoningEffort?) {
        Logger.aiChat.debug("[TermsOfService] External prompt submission: acceptance not recorded, termsAccepted=false")
        inputOutcomeMeasurement.record(.promptSubmitted(.other))
        let configuration = promptSubmissionConfiguration
        reportNewChatPromptSubmitted(.init())
        markActiveChatPromptSubmitted()
        return (configuration.modelId, configuration.reasoningEffort)
    }

    func reportSearchDuckDuckGoRowSelected(query: String) {
        pixelReporter.reportSearchDuckDuckGoRowSelected(resubmitDelay: resubmitDelay(of: query, mode: .search))
    }

    func clearResubmitHistory() {
        resubmitDetector.clear()
    }

    /// Fire tabs never take part, so their submissions can't be linked to normal-tab ones.
    func resubmitDelay(of text: String, mode: TextEntryMode) -> CrossModeResubmitDetector.DelayBucket? {
        guard featureFlagger.isFeatureOn(.unifiedToggleInputResubmitDetection), !viewController.handler.isFireTab else { return nil }
        return resubmitDetector.registerSubmission(text, mode: mode, canStartComparison: pixelSurface == .addressBar)
    }

    func handleExternalSubmission(_ type: ExternalSubmissionType) {
        commitCurrentToggleState()
        // External submissions (suggestion taps, voice, intent dispatch) bypass
        // unifiedToggleInputVC(_:didSubmitText:mode:), so the per-tab store entry
        // would otherwise retain the just-submitted text and be restored on the
        // next activation of the same tab. Mirror the internal-submit cleanup.
        clearStoreEntryAfterSubmission()
        switch displayState {
        case .omnibar:
            deactivateToOmnibar()
        case .contextualChat:
            resetToolsSelection()
            clearAttachments()
        case .aiTab:
            switch type {
            case .query: hide()
            case .prompt:
                resetToolsSelection()
                clearAttachments()
                showCollapsed()
            }
        case .hidden:
            break
        }
    }

    // MARK: - Toggle State Persistence

    /// A pick on the resting card is the user's mode switch. Its state commits now; the card keeps its resting layout
    /// until the session that starts from it grows the card into the mode as it travels.
    private func switchRestingCardMode(to mode: TextEntryMode) {
        let effectiveMode = effectiveInputMode(for: mode)
        guard effectiveMode != inputMode else { return }
        if host == .omnibar {
            pixelReporter.reportModeSwitched(to: effectiveMode, currentText: currentText, defaultOmnibarMode: aiChatSettings.defaultOmnibarMode)
        }
        inputMode = effectiveMode
        committedInputMode = effectiveMode
        updateInitialPromptPreparationState()
        syncInputBehaviorToHandler()
        updateFloatingReturnKeyState()
        promptLengthGate.refresh()
        attachmentController.syncValidationErrorForCurrentMode()
        recordUserChoiceToStore()
        syncInputOutcomeMeasurement()
        modeChangeSubject.send(effectiveMode)
        userModeChangeSubject.send(effectiveMode)
    }

    private func setInitialInputMode(_ mode: TextEntryMode) {
        inputMode = mode
        committedInputMode = mode
        syncInputBehaviorToHandler()
    }

    private func commitCurrentToggleState() {
        committedInputMode = inputMode
        // Only the address bar's toggle is the user's choice; a contextual chat has none and is always Duck.ai.
        if host == .omnibar {
            stateStore.commitToggleMode(inputMode)
        }
        delegate?.unifiedToggleInputDidCommitMode(inputMode)
    }

    // MARK: - Content & Layout

    func pushContentInsets() {
        // Use the deterministic target height (same source adjustUI uses for the navbar
        // constraint) while editing, so the content inset animates in lockstep with the
        // input instead of chasing transient frame values mid-animation.
        let utiHeight = (isInputEditing ? editingHeight() : viewController.view.frame.height) + (onContentInsetsPoC?() ?? 0)
        if cardPosition == .top {
            contentViewController.setContentInset(top: utiHeight, bottom: 0)
        } else {
            contentViewController.setBottomCardFloor(bottomCardFloor?())
            contentViewController.setContentInset(top: 0, bottom: utiHeight)
        }
    }

    func syncContentInputMode(_ mode: TextEntryMode, animated: Bool = true) {
        contentViewController.setInputMode(mode, animated: animated)
    }

    func syncContentPlacement() {
        contentViewController.setInputPlacement(placement)
    }

    func setContentOverlaySuppressed(_ suppressed: Bool) {
        isContentOverlaySuppressed = suppressed
    }

    // MARK: - Render State

    func computeRenderState() -> UTIRenderState {
        stateMachine.computeRenderState(
            inputMode: inputMode,
            textState: textModel.textState,
            cardPosition: cardPosition,
            isInputVisibleForKeyboard: isInputVisibleForKeyboard,
            isContentOverlaySuppressed: isContentOverlaySuppressed,
            isToggleEnabled: isToggleEnabled,
            floatingReturnKeyState: makeFloatingReturnKeyState(),
            isBackInHostTopBar: placement.movesBackToTopBar
        )
    }

    func parkOnNewTabPage(inputMode requestedMode: TextEntryMode) {
        guard stateMachine.parkOnNewTabPage() else { return }
        if !currentText.isEmpty {
            setText("")
        }
        setInitialInputMode(effectiveInputMode(for: isToggleEnabled ? requestedMode : .search))
        placement = .top
        refreshNewTabPageRestingCard()
        fetchModels()
    }

    private func refreshNewTabPageRestingCard() {
        guard isParkedOnNewTabPage else { return }
        viewController.apply(computeRenderState().viewConfig, animated: false)
        applyToolbarPresentation()
        refreshFooterSuppression()
        footerController?.refresh()
    }

    func beginReturnToNewTabPage(inputMode restingMode: TextEntryMode) {
        guard isOmnibarSession else { return }
        stateMachine.beginReturnToNewTabPage()
        refreshPromptSuggestionsPoC()
        setInitialInputMode(effectiveInputMode(for: isToggleEnabled ? restingMode : .search))
    }

    /// Call inside the travel animation.
    func applyRenderStateForReturnTravel() {
        viewController.apply(computeRenderState().viewConfig, animated: false)
        viewController.view.layoutIfNeeded()
    }

    func abandonReturnToNewTabPage() {
        guard restingSurface == .returningToNewTabPage else { return }
        stateMachine.moveToChrome()
        viewController.apply(computeRenderState().viewConfig, animated: false)
        refreshPromptSuggestionsPoC()
    }

    func unparkFromNewTabPage() {
        let previousSurface = moveSurfaceToChrome()
        switch previousSurface {
        case .chrome:
            return
        case .newTabPage:
            guard !isActive else { return }
        case .returningToNewTabPage:
            break
        }
        viewController.apply(computeRenderState().viewConfig, animated: false)
        applyToolbarPresentation()
    }

    /// Moves the surface to the chrome without rendering, for a session that applies its own pose next.
    @discardableResult
    func moveSurfaceToChrome() -> UTIRestingSurface {
        let previousSurface = restingSurface
        stateMachine.moveToChrome()
        // The resting card's top pose must not reach the Duck.ai tab, which anchors only a bottom card above the
        // safe area. Entering the Duck.ai tab can already have moved the surface to the chrome, and an omnibar
        // session sets its own position.
        if !isOmnibarSession {
            placement = .bottom
        }
        return previousSurface
    }

    /// Whether the toggle row appears in the UTI and the swipe-between-modes gesture is active.
    /// Combines user setting + Duck.ai-tab hide flag; the kill-switch term drops out on non-AI tabs.
    var isToggleVisible: Bool { stateMachine.isToggleVisible(isToggleEnabled: isToggleEnabled) }

    // MARK: - Models

    let modelStore: UTIModelStore
    /// Last `syncChipVisibility` input, so it can act on transitions rather than one-shot upgrades.
    private var lastSyncedHasExistingChat: Bool?
    private(set) var hasSubmittedPrompt = false {
        didSet {
            guard oldValue != hasSubmittedPrompt else { return }
            Logger.unifiedInputState.debug("hasSubmittedPrompt \(oldValue, privacy: .public) → \(self.hasSubmittedPrompt, privacy: .public) [tab=\(self.currentTabUID ?? "nil", privacy: .public)]")
            refreshNewChatState()
            footerController?.refreshDefaultModelNudge()
        }
    }

    var models: [AIChatModel] { modelStore.models }
    var subscriptionState: SubscriptionState { modelStore.subscriptionState }
    var persistedModelId: String? { modelStore.persistedModelId }
    var currentModelId: String? { modelStore.currentModelId }
    var persistedReasoningMode: AIChatReasoningMode? { modelStore.selectedReasoningMode }
    var selectedModel: AIChatModel? { modelStore.selectedModel }
    var selectedModelSupportsImageUpload: Bool { modelStore.selectedModelSupportsImageUpload }
    var selectedModelSupportsFileUpload: Bool { modelStore.selectedModelSupportsFileUpload }
    var selectedModelSupportedFileTypes: [String] { modelStore.selectedModelSupportedFileTypes }
    var selectedTool: AIChatRAGTool? { toolsController.selectedTool }
    private var imageEditAttachmentID: UUID?

    func fetchModels() {
        modelStore.fetchModels()
    }

    func refreshModelsAfterSubscriptionChange() {
        fetchModels()
    }

    func startVoiceSessionInCurrentChat() {
        guard hasSubmittedPrompt, toolbarVoiceButton == .available, let boundUserScript else { return }
        boundUserScript.submitStartVoiceSessionInCurrentChat()
    }

    func startNewChat() {
        Logger.unifiedInputState.debug("startNewChat [tab=\(self.currentTabUID ?? "nil", privacy: .public)]")
        // The chat this replaces is over, even when both are blank, so the new one counts and reports fresh.
        if let currentTabUID {
            newChatHintsUsage.leftNewChat(tab: currentTabUID)
        }
        footerController?.clearLongPressAttachmentFailure()
        attachmentController.resetPasteConversation()
        if host == .contextualChat {
            longPressImagePreparations.removeValue(forKey: .contextualChat)
            updateInitialPromptPreparationState()
        }
        isNewChatPending = true
        multiTabPromotionSource?.startNewChat()
        footerController?.defaultModelNudgeLeftChat()
        hasSubmittedPrompt = false
        // The context is a fresh chat now — a leftover `true` would read the settling
        // chatID-less URL as a chat exit and reset a prompt submitted in the meantime.
        lastSyncedHasExistingChat = false
        isModelPickerForcedVisible = false
        isSubmitBlockedByRecoveryCard = false
        resetToolsSelection()
        endChatOnlyModel()
        modelSelector.updateModelChipVisibility()
        syncHasSubmittedPromptToHandler()
        clearAttachments()
        setText("")
        attachmentUsage = nil
        // End voice before clearing its hold: closing voice arms the post-close hold.
        isVoiceSessionActive = false
        voiceInChatAvailability = nil
        isVoiceRequestedForPage = false
        voiceHoldRelease?.cancel()
        voiceHoldRelease = nil
        aiChatInputBoxVisibility = .visible
        refreshNewChatState()
    }

    var attachmentCount: Int {
        attachmentController.attachmentCount
    }

    private func attachmentDraftDidChange() {
        if !isClearingAttachmentsForDismiss {
            attachmentsRetainedForDismiss = nil
            if let imageEditAttachmentID, imageEditAttachmentID != singleImageAttachmentID {
                resetToolsSelection()
            }
        }
        persistDraftToStore()
        onAttachmentsChanged?()
        footerController?.refresh()
        promptLengthGate.refresh()
        refreshNewChatState()
        modelSelector.refreshModelPickerMenu()
    }

    var singleImageAttachmentID: UUID? {
        let attachments = viewController.currentAttachments
        guard attachments.count == 1, let attachment = attachments.first,
              case .image(let image) = attachment else { return nil }
        return image.id
    }

    var hasAttachedTabs: Bool {
        viewController.currentAttachments.contains { $0.tabAttachment != nil }
    }

    /// Surfaces a rejection in the input's validation banner.
    func presentRejectionBanner(_ message: String) {
        attachmentController.presentRejectionBanner(message)
    }

    func clearRejectionBanner() {
        attachmentController.clearRejectionBanner()
    }

    /// A page the user asked to attach failed; it never became a chip, so it counts as one more tab.
    func showPageReadError(_ failure: PageContextAttachFailure) {
        showPageContextError(failure, tabCount: tabAttachmentCount + 1)
    }

    /// Tab chips plus the contextual sheet's attached page, as `aichat_unified_input_tabs_sent` counts them.
    private var tabAttachmentCount: Int {
        viewController.currentAttachments.filter { $0.tabAttachment != nil }.count
            + (hasPendingPageContextProvider?() == true ? 1 : 0)
    }

    /// Measured once per failed attempt, and only while the footer shows it.
    private func showPageContextError(_ failure: PageContextAttachFailure, tabCount: Int) {
        guard enabledAttachmentErrors != nil else { return }
        switch failure {
        case .unreadable: attachmentController.presentTemporaryAttachmentError(UserText.aiChatAttachPageUnreadable)
        case .tooLarge: attachmentController.setPageTooLargeErrorShown(true)
        }
        pixelReporter.reportPageContextErrorShown(failure, tabCount: tabCount)
    }

    func setPageTooLargeErrorShown(_ shown: Bool) {
        attachmentController.setPageTooLargeErrorShown(shown)
    }

    /// The footer's attachment error, nil while the flag is off.
    var attachmentErrorMessage: String? {
        enabledAttachmentErrors?.message
    }

    /// A model an entry point opens a chat with. It wins over the default for that chat only.
    func updateSelectedModel(_ modelId: String, origin: UTIOpeningModelOrigin = .user) {
        openingChatModelId = modelId
        onboardingModelId = origin == .onboarding ? modelId : nil
        Logger.unifiedInputState.debug("opening chat with explicit model '\(modelId, privacy: .public)'")
        modelSelector.updateSelectedModel(modelId, persistsSelection: origin.persistsSelection)
    }

    /// Tells the FE to switch the active chat's model via the `submitChangeModelAction` bridge push.
    /// No-op for a new chat that hasn't submitted yet — there the model rides in the first
    /// `submitAIChatNativePrompt`.
    private func notifyFrontendOfActiveChatModelChange(_ modelId: String) {
        guard hasSubmittedPrompt, let userScript = boundUserScript else {
            return
        }
        userScript.submitChangeModel(modelId)
        guard isModelPickerForcedVisible, userScript.canDispatchBridgeMessages else {
            return
        }
        pixelReporter.reportSubmitChangeModel(modelId: modelId)
    }

    /// Expands the input if needed, then presents a picker once the toolbar is laid out.
    private func presentPickerForActiveChat(_ present: @escaping () -> Void) {
        if isInputPaneExpanded {
            applyToolbarPresentation()
            present()
            return
        }
        showExpanded(inputMode: .aiChat)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isInputPaneExpanded, self.inputMode == .aiChat else { return }
            present()
        }
    }

    /// Surfaces the native model picker on the active chat (FE `showModelPicker` / recovery card).
    func presentModelPickerForActiveChat() {
        isModelPickerForcedVisible = true
        if isSubmitBlockedByRecoveryCard,
           let supportedModel = modelStore.selectedModel,
           supportedModel.entityHasAccess {
            isSubmitBlockedByRecoveryCard = false
            notifyFrontendOfActiveChatModelChange(supportedModel.id)
        }
        presentPickerForActiveChat { [weak self] in
            guard let self else { return }
            self.pixelReporter.reportShowModelPicker()
            if self.viewController.presentModelPickerMenu() {
                self.fireModelPickerShown()
            }
        }
    }

    /// Surfaces the native reasoning picker on the active chat (FE `showReasoningPicker`).
    func presentReasoningPickerForActiveChat() {
        presentPickerForActiveChat { [weak self] in
            guard let self else { return }
            if self.viewController.presentReasoningPickerMenu() {
                self.pixelReporter.reportReasoningPickerShown()
            }
        }
    }

    /// Opens the system file picker on the active chat (FE `openFilePicker`).
    func presentFilePickerForActiveChat() {
        presentPickerForActiveChat { [weak self] in
            self?.attachmentController.presentFilePicker()
        }
    }

    func handleModelSelection(_ modelId: String) {
        modelSelector.handleModelSelection(modelId)
    }

    func updateSelectedReasoningMode(_ mode: AIChatReasoningMode) {
        modelSelector.updateSelectedReasoningMode(mode)
    }

    func handleReasoningModeSelection(_ mode: AIChatReasoningMode) {
        modelSelector.handleReasoningModeSelection(mode)
    }

    private func fireModelPickerShown() {
        pixelReporter.reportModelPickerShown()
    }

    func selectTool(_ tool: AIChatRAGTool, createImageEntryPoint: CreateImageEntryPoint? = nil) {
        if tool == .imageGeneration {
            selectImageGeneration(entryPoint: createImageEntryPoint)
        } else {
            pendingImageGeneration = nil
            toolsController.select(tool, for: modelStore)
        }
        refreshToolsPresentation()
        recordUserChoiceToStore()
    }

    var canEditAttachedImage: Bool {
        canPrepareImageEdit
            && createImageModelSwitcher.canEditAttachedImage(modelStore: modelStore, canSwitchModel: canSwitchModelForImageGeneration)
    }

    private var canPrepareImageEdit: Bool {
        isContextualChatState && !hasSubmittedPrompt && !isOnboardingLocked
    }

    func prepareImageEdit(attachmentID: UUID) {
        guard canPrepareImageEdit, !modelStore.models.isEmpty, singleImageAttachmentID == attachmentID else { return }

        let previousTool = toolsController.selectedTool
        selectImageGeneration(entryPoint: .contextualSuggestion)
        guard toolsController.selectedTool == .imageGeneration, modelStore.selectedModelSupportsImageUpload,
              singleImageAttachmentID == attachmentID else {
            attachmentController.presentRejectionBanner(UserText.aiChatToolbarImageGenerationToolUnavailableSubtitle)
            return
        }

        imageEditAttachmentID = attachmentID
        fireToolToggleTransitionPixel(previous: previousTool, current: toolsController.selectedTool)
        recordUserChoiceToStore()
        showExpanded()
    }

    func clearSelectedTool() {
        resetToolsSelection()
        recordUserChoiceToStore()
    }

    // MARK: - Attachments

    var remainingImagesInConversation: Int {
        attachmentPolicy.remainingImagesInConversation
    }

    var remainingImagesForPicker: Int {
        attachmentPolicy.remainingImagesForPicker
    }

    var isConversationImageLimitReached: Bool {
        attachmentPolicy.isConversationImageLimitReached
    }

    /// Optional override for the view controller used to present pickers (camera/photo library).
    /// Hosts that embed the UTI inside another presented stack (e.g. the contextual chat half-sheet)
    /// must set this so the picker presents from the correct level.
    weak var attachmentPresentingViewController: UIViewController?

    var isTabAttachmentFeatureAvailable: Bool {
        guard case .available = tabAttachmentFeature?.state else { return false }
        return true
    }

    private var maximumTabAttachmentCount: Int? {
        guard tabAttachmentSource != nil,
              case .available(let count) = tabAttachmentFeature?.state else { return nil }
        return count
    }

    private func beginMultiTabPromotionOpening() {
        guard host == .omnibar, isInputPaneExpanded else { return }
        multiTabPromotionSource?.beginPresentation()
    }

    private func endMultiTabPromotionOpening() {
        guard host == .omnibar else { return }
        multiTabPromotionSource?.endPresentation()
    }

    func beginContextualInputPresentation() {
        multiTabPromotionSource?.beginPresentation()
        footerController?.refreshMultiTabPromotion()
        isContextualInputPresented = true
        updateInitialPromptPreparationState()
        syncInputOutcomeMeasurement()
    }

    func endContextualInputPresentation(preservingPendingImageDraft: Bool = false) {
        multiTabPromotionSource?.endPresentation()
        footerController?.refreshMultiTabPromotion()
        isContextualInputPresented = false
        if !preservingPendingImageDraft {
            longPressImagePreparations.removeValue(forKey: .contextualChat)
        }
        updateInitialPromptPreparationState()
        syncInputOutcomeMeasurement()
    }

    func cancelContextualLongPressImagePreparation() {
        guard longPressImagePreparations.removeValue(forKey: .contextualChat) != nil else { return }
        updateInitialPromptPreparationState()
    }

    func configureTabAttachments(source: MultiTabAttachmentSource?,
                                 feature: AIChatContextualAttachMoreTabsFeatureProviding,
                                 hasActiveChat: @escaping () -> Bool = { false },
                                 synchronizesDraft: Bool = true) {
        contextualChatHasActiveConversation = hasActiveChat
        tabMentionController?.dismiss()
        tabMentionController = nil
        tabMentionCandidatesCancellable = nil
        viewController.mentionHandler = nil
        tabAttachmentPreparations.values.forEach { $0.cancel() }
        tabAttachmentPreparations.removeAll()
        cancelTabReadVerdicts { _ in true }
        tabAttachmentSource = source
        tabAttachmentFeature = feature
        tabAttachmentContext = MultiTabAttachmentContext(source: source, feature: feature, includesCurrentTab: host == .omnibar)
        viewController.tabAttachmentsRequirePromptText = false
        if source != nil, case .available = feature.state {
            viewController.tabAttachmentsRequirePromptText = host == .omnibar
            let mentionController = MultiTabMentionController(environment: .init(
                isEnabled: { [weak self] in
                    guard let self else { return false }
                    return self.attachmentController.canUseTabAttachments && self.inputMode == .aiChat
                        && !self.viewController.isGenerating && !self.viewController.isInputBlockedByUsageLimit
                },
                tabs: { [weak self] in self?.attachmentController.tabAttachmentCandidates ?? [] },
                attachedTabIds: { [weak self] in self?.attachmentPolicy.selectedTabIDs ?? [] },
                canAttach: { [weak self] in self?.attachmentPolicy.canAttachTab(withID: $0) ?? false },
                attachTab: { [weak self] in self?.attachmentController.setTabAttachment($0, isAttached: true, attachmentSource: .mention).isSuccessful ?? false }
            ))
            mentionController.pixelAttributionProvider = { [weak self] in
                guard let self, attachmentController.canUseTabAttachments else { return nil }
                return pixelReporter.currentTabPixelAttribution()
            }
            mentionController.onPickerEvent = { [weak self] action, attribution in
                guard let self, case .available = tabAttachmentFeature?.state else { return }
                pixelReporter.reportTabAttachment(action, source: .mention, attribution: attribution)
            }
            mentionController.onSuggestionsChanged = { [weak self] in self?.onTabMentionSuggestionsChanged?($0) }
            tabMentionController = mentionController
            viewController.mentionHandler = mentionController
            tabMentionCandidatesCancellable = source?.tabsPublisher?
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.tabMentionController?.refresh() }
        }
        if synchronizesDraft { synchronizeTabAttachmentPreparations() }
        updateImageButtonVisibility()
        footerController?.refreshMultiTabPromotion()
        if host == .omnibar { refreshPromptSuggestionsPoC() }
    }

    func dismissTabMentions() {
        tabMentionController?.dismiss()
    }

    func selectTabMention(_ candidate: MultiTabAttachmentCandidate) {
        tabMentionController?.accept(candidate)
    }

    func stagePageAttachmentDraft(_ attachments: [UnifiedToggleInputTabAttachment], for tabID: TabUID) {
        guard tabSwitcherMenusFeature.isAvailable else { return }
        let draftAttachments = attachments.map(UnifiedToggleInputAttachment.tab)
        if currentTabUID == tabID {
            attachmentController.replaceAllAttachments(with: draftAttachments + attachmentController.draftAttachments)
            persistDraftToStore()
            synchronizeTabAttachmentPreparations()
        } else {
            var state = stateStore.state(for: tabID)
            state.attachments = draftAttachments + state.attachments
            stateStore.update(state, for: tabID)
        }
    }

    private func tabSwitcherAttachmentContext(for attachments: [UnifiedToggleInputTabAttachment]) -> MultiTabAttachmentContext? {
        guard attachments.contains(where: \.isFromTabSwitcher), tabSwitcherMenusFeature.isAvailable,
              let currentTabUID, let source = browserTabAttachmentSourceProvider?(currentTabUID) else { return nil }
        return MultiTabAttachmentContext(source: source, includesCurrentTab: false) { [tabSwitcherMenusFeature] in
            tabSwitcherMenusFeature.isAvailable
        }
    }

    private func synchronizeTabAttachmentPreparations() {
        guard !isSynchronizingTabAttachments, !isApplyingState else { return }
        isSynchronizingTabAttachments = true
        defer { isSynchronizingTabAttachments = false }
        let tabAttachments = viewController.currentAttachments.compactMap(\.tabAttachment)
        removeDisabledLinkPreviewAttachments(from: tabAttachments)
        let attachments = tabAttachments.filter { $0.linkPreview == nil }
        let ids = Set(attachments.map(\.id))
        transferredTabAttachmentIDs.formIntersection(ids)
        for id in Array(tabAttachmentPreparations.keys) where !ids.contains(id) {
            tabAttachmentPreparations.removeValue(forKey: id)?.cancel()
        }
        tabDocuments = tabDocuments.filter { ids.contains($0.key) }
        cancelTabReadVerdicts { !ids.contains($0) }
        let canPrepareBrowserAttachments = isTabAttachmentFeatureAvailable
            && (host == .contextualChat || tabAttachmentSource?.currentTabID == currentTabUID)
        let switcherContext = tabSwitcherAttachmentContext(for: attachments)
        guard canPrepareBrowserAttachments || attachments.contains(where: \.isFromTabSwitcher) else { return }
        viewController.tabAttachmentsRequirePromptText = viewController.tabAttachmentsRequirePromptText || switcherContext != nil
        if let currentTabUID, tabsPreparingInitialPrompt.contains(currentTabUID) { return }
        let browserContext = canPrepareBrowserAttachments ? tabAttachmentContext : nil
        let candidateIDs = Set(tabAttachmentSource?.candidates().map(\.tabId) ?? [])
        for attachment in attachments {
            if attachment.isFromTabSwitcher, switcherContext == nil {
                tabAttachmentPreparations.removeValue(forKey: attachment.id)?.cancel()
                removeAttachment(id: attachment.id)
                continue
            }
            guard tabAttachmentPreparations[attachment.id] == nil,
                  !transferredTabAttachmentIDs.contains(attachment.id) else { continue }
            if attachment.isFromTabSwitcher {
                prepareTabAttachment(attachment, using: switcherContext)
            } else if canPrepareBrowserAttachments || switcherContext != nil {
                guard candidateIDs.contains(attachment.tabId) else {
                    removeAttachment(id: attachment.id)
                    continue
                }
                prepareTabAttachment(attachment, using: browserContext)
            }
        }
    }

    private func removeDisabledLinkPreviewAttachments(from attachments: [UnifiedToggleInputTabAttachment]) {
        guard !tabSwitcherMenusFeature.isAvailable else { return }
        for attachment in attachments where attachment.linkPreview != nil {
            removeAttachment(id: attachment.id)
        }
    }

    /// Footer errors only: a tab that read nothing, or a tab document that fails the file checks, leaves the draft with a reason.
    private func tabPreparationFinished(_ id: UUID, _ result: MultiTabAttachmentCollectionResult) {
        var policy = attachmentPolicy
        policy.additionalPendingFiles = tabDocuments.filter { $0.key != id }.map(\.value)
        tabReadVerdicts[id]?.cancel()
        tabReadVerdicts[id] = Task { @MainActor [weak self, evaluateTabRead] in
            let verdict = await evaluateTabRead(result, policy)
            guard !Task.isCancelled, let self, isAttachmentErrorFooterEnabled,
                  viewController.currentAttachments.contains(where: { $0.id == id }) else { return }
            tabReadVerdicts[id] = nil
            switch verdict {
            case .pending:
                return
            case .keep(let document):
                tabDocuments[id] = document
                attachmentController.setPageTooLargeErrorShown(false)
            case .reject(let message):
                removeAttachment(id: id)
                attachmentController.presentTemporaryAttachmentError(message)
            case .rejectUnreadable(let reason):
                let tabCount = tabAttachmentCount
                removeAttachment(id: id)
                showPageContextError(.unreadable(reason), tabCount: tabCount)
            case .rejectTooLarge:
                let tabCount = tabAttachmentCount
                removeAttachment(id: id)
                showPageContextError(.tooLarge, tabCount: tabCount)
            }
        }
    }

    private func cancelTabReadVerdicts(where shouldCancel: (UUID) -> Bool) {
        for id in Array(tabReadVerdicts.keys) where shouldCancel(id) {
            tabReadVerdicts.removeValue(forKey: id)?.cancel()
        }
    }

    private func prepareTabAttachment(_ attachment: UnifiedToggleInputTabAttachment, using context: MultiTabAttachmentContext?) {
        let preparation = context?.prepare(attachment) { [weak self, draftTabID = currentTabUID] updated in
            guard let self, self.currentTabUID == draftTabID,
                  self.viewController.currentAttachments.contains(where: { $0.id == attachment.id }) else { return }
            if let updated {
                self.viewController.replaceAttachment(id: attachment.id, with: .tab(updated))
                self.persistDraftToStore()
            } else {
                self.removeAttachment(id: attachment.id)
            }
        }
        guard viewController.currentAttachments.contains(where: { $0.id == attachment.id }) else {
            preparation?.cancel()
            return
        }
        if attachment.isFromTabSwitcher, preparation == nil {
            removeAttachment(id: attachment.id)
        } else {
            tabAttachmentPreparations[attachment.id] = preparation
            if isAttachmentErrorFooterEnabled {
                preparation?.onPreparationFinished = { [weak self] in self?.tabPreparationFinished(attachment.id, $0) }
            }
            if host == .omnibar, newChatHintsFeature.isSupported {
                preparation?.observePageSuggestionMetadata { [weak self] in self?.refreshPromptSuggestionsPoC() }
            }
        }
    }

    func discardTabAttachments() {
        for attachment in viewController.currentAttachments where attachment.isTab {
            removeAttachment(id: attachment.id)
        }
    }

    func takeTabAttachmentRequest() -> MultiTabAttachmentRequest? {
        let attachments = viewController.currentAttachments.compactMap(\.tabAttachment)
        let switcherContext = tabSwitcherAttachmentContext(for: attachments)
        synchronizeTabAttachmentPreparations()
        let previews = tabSwitcherMenusFeature.isAvailable ? attachments.compactMap(\.linkPreview) : []
        guard isTabAttachmentFeatureAvailable || switcherContext != nil || !previews.isEmpty else { return nil }
        let preparations = viewController.currentAttachments.compactMap { tabAttachmentPreparations[$0.id] }
        transferredTabAttachmentIDs.formUnion(preparations.map { $0.attachment.id })
        tabAttachmentPreparations.removeAll()
        cancelTabReadVerdicts { _ in true }
        let requestContext = isTabAttachmentFeatureAvailable ? tabAttachmentContext ?? switcherContext : switcherContext
        let browserRequest = requestContext?.makeRequest(
            preparations: preparations,
            didDispatch: pixelReporter.makeTabSubmissionReporter(requestedTabCount: preparations.count))
        guard !previews.isEmpty else { return browserRequest }
        let previewIDs = Set(previews.compactMap(\.tabId))

        return MultiTabAttachmentRequest(contexts: {
            let browserContexts = await browserRequest?.contexts() ?? []
            return previews + browserContexts
        }, didConsume: {
            browserRequest?.didConsume()
        }, cancel: {
            browserRequest?.cancel()
        }, validate: { [tabSwitcherMenusFeature] contexts in
            let isPreview: (AIChatPageContextData) -> Bool = { $0.tabId.map(previewIDs.contains) == true }
            let validPreviews = tabSwitcherMenusFeature.isAvailable ? contexts.filter(isPreview) : []
            let validBrowserContexts = browserRequest?.validate(contexts.filter { !isPreview($0) }) ?? []
            return validPreviews + validBrowserContexts
        }, didDispatch: { [tabSwitcherMenusFeature] result in
            let previewCount = tabSwitcherMenusFeature.isAvailable ? previews.count : 0
            browserRequest?.didDispatch(.init(totalTabCount: result.totalTabCount,
                                             deliveredAttachmentCount: max(0, result.deliveredAttachmentCount - previewCount)))
        })
    }

    var onPageContextAttachRequested: (() -> Void)?
    /// Whether the current page can be attached. When false, the "Ask about page" menu action is disabled. Host-injected; nil ⇒ attachable.
    var isPageContextAttachable: (() -> Bool)?
    /// Reports whether page context is attached but not yet submitted, for the voice-tap pixel. Host-injected; nil off the contextual sheet.
    var hasPendingPageContextProvider: (() -> Bool)?

    func showLongPressLinkAttachmentFailure() {
        footerController?.showLongPressAttachmentFailure(UserText.linkMenuAttachmentFailed)
    }

    var activeConversationSupportsImageUpload: Bool {
        guard let model = selectedModel, model.id == currentModelId else { return false }
        return model.supportsImageUpload
    }

    func prepareLongPressImage(for uid: TabUID, load: @escaping @MainActor (AIChatAttachmentFileLimits?) async -> UIImage?) {
        prepareLongPressImage(in: .tab(uid), load: load)
    }

    func prepareLongPressImage(load: @escaping @MainActor (AIChatAttachmentFileLimits?) async -> UIImage?) {
        guard isContextualInputPresented else { return }
        prepareLongPressImage(in: .contextualChat, load: load)
    }

    private func prepareLongPressImage(in input: LongPressImageInput, load: @escaping @MainActor (AIChatAttachmentFileLimits?) async -> UIImage?) {
        guard currentLongPressImageInput == input, longPressImagePreparations[input] == nil else { return }
        let preparation = UUID()
        longPressImagePreparations[input] = preparation
        updateInitialPromptPreparationState()
        if modelStore.models.isEmpty { fetchModels() }

        Task { [weak self] in
            defer {
                if let self, longPressImagePreparations[input] == preparation {
                    longPressImagePreparations.removeValue(forKey: input)
                    updateInitialPromptPreparationState()
                }
            }
            for _ in 0..<20 where self?.modelStore.models.isEmpty == true {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard self?.currentLongPressImageInput == input, self?.longPressImagePreparations[input] == preparation else { return }
            }
            guard self?.currentLongPressImageInput == input, self?.longPressImagePreparations[input] == preparation else { return }
            let image = await load(self?.modelStore.attachmentLimits?.files)
            guard let self, currentLongPressImageInput == input, longPressImagePreparations[input] == preparation else { return }
            guard let image else {
                footerController?.showLongPressAttachmentFailure(UserText.imageMenuAttachFailed)
                return
            }
            attachLoadedLongPressImage(image, preservingModel: input == .contextualChat && contextualChatHasActiveConversation())
        }
    }

    private func attachLoadedLongPressImage(_ image: UIImage, preservingModel: Bool) {
        if preservingModel {
            guard activeConversationSupportsImageUpload else {
                footerController?.showLongPressAttachmentFailure(UserText.imageMenuAttachFailed)
                return
            }
        } else {
            guard let model = capableModel(for: .photo) else {
                footerController?.showLongPressAttachmentFailure(UserText.imageMenuAttachFailed)
                return
            }
            switchModel(to: model)
        }
        if let message = attachmentPolicy.imageCapacityValidationMessage() {
            attachmentController.presentValidationError(message)
            return
        }
        guard attachmentPolicy.canAttachImages else {
            footerController?.showLongPressAttachmentFailure(UserText.imageMenuAttachFailed)
            return
        }
        addImageAttachment(image: image, fileName: "Image")
    }

    func addImageAttachment(image: UIImage, fileName: String) {
        attachmentController.addImageAttachment(image: image, fileName: fileName)
    }

    func addFileAttachment(_ fileAttachment: AIChatFileAttachment, sourceURL: URL? = nil, source: String = "file_picker") {
        attachmentController.addFileAttachment(fileAttachment, sourceURL: sourceURL, source: source)
    }

    func removeAttachment(id: UUID) {
        attachmentController.removeAttachment(id: id)
    }

    func clearAttachments() {
        attachmentsRetainedForDismiss = nil
        attachmentController.clearAttachments()
        persistDraftToStore()
    }

    private func restoreAttachmentsRetainedForDismiss() {
        guard let attachments = attachmentsRetainedForDismiss else { return }
        attachmentsRetainedForDismiss = nil
        restoreAttachments(attachments)
    }

    private func restoreAttachments(_ attachments: [UnifiedToggleInputAttachment]) {
        isRestoringAttachments = true
        defer { isRestoringAttachments = false }
        attachmentController.replaceAllAttachments(with: attachments)
    }

    /// Teardown, not a removal: the bar is stripped, but the attachments are held in
    /// `attachmentsRetainedForDismiss` so every snapshot until the tab is re-activated still
    /// reports them. Mirrors `UTITextModel.clearForDismiss()` keeping `currentText`. The host
    /// notification and the footer refresh still run.
    func clearAttachmentsForDismiss() {
        let retained = attachmentController.draftAttachments
        guard !retained.isEmpty else { return attachmentController.clearAttachments() }
        attachmentsRetainedForDismiss = retained
        isClearingAttachmentsForDismiss = true
        defer { isClearingAttachmentsForDismiss = false }
        attachmentController.clearAttachments()
    }

    func presentPasteError(_ message: String) {
        attachmentController.presentPasteError(message)
    }

    func updateImageButtonVisibility() {
        attachmentController.updateAttachButtonPresentation()
        tabMentionController?.refresh()
    }

}

// MARK: - Tools Menu Selection

extension UnifiedToggleInputCoordinator {
    
    func handleToolsMenuSelection(_ identifier: UTIToolsMenu.Item.Identifier) {
        if case .customizeResponses = identifier {
            pixelReporter.reportCustomizeResponsesSelected()
            viewController.handler.customizeResponsesButtonTapped()
            return
        }

        pendingImageGeneration = nil
        let previousTool = toolsController.selectedTool
        switch identifier {
        case .webSearch:
            toolsController.toggleSelection(for: .webSearch, modelStore: modelStore)
        case .imageGeneration:
            toggleImageGenerationSelection()
        case .customizeResponses:
            return
        }
        let currentTool = toolsController.selectedTool
        fireToolToggleTransitionPixel(previous: previousTool, current: currentTool)
        refreshToolsPresentation()
        recordUserChoiceToStore()
    }

    func handleAttachMenuToolSelection(_ identifier: UTIToolsMenu.Item.Identifier) {
        pendingImageGeneration = nil
        let previousTool = toolsController.selectedTool
        switch identifier {
        case .webSearch:
            toolsController.select(.webSearch, for: modelStore)
        case .imageGeneration:
            guard previousTool != .imageGeneration else { return }
            selectImageGeneration(entryPoint: .toolsMenu)
        case .customizeResponses:
            return
        }
        let currentTool = toolsController.selectedTool
        guard currentTool != previousTool else { return }
        fireToolToggleTransitionPixel(previous: previousTool, current: currentTool)
        refreshToolsPresentation()
        recordUserChoiceToStore()
    }

    /// Selecting Create Image on a model that can't generate images moves the user to one that can, and says so in the footer.
    private func toggleImageGenerationSelection() {
        let notice = createImageModelSwitcher.toggle(
            toolsController: toolsController,
            modelStore: modelStore,
            canSwitchModel: canSwitchModelForImageGeneration,
            entryPoint: .toolsMenu,
            applyModel: { modelSelector.updateSelectedModel($0) }
        )
        showModelSwitchNoticeIfNeeded(notice)
    }

    private func selectImageGeneration(entryPoint: CreateImageEntryPoint?) {
        // Without the model list neither the selected model's tools nor a fallback model is known.
        guard !modelStore.models.isEmpty else {
            pendingImageGeneration = PendingImageGeneration(entryPoint: entryPoint)
            fetchModels()
            return
        }
        pendingImageGeneration = nil
        let notice = createImageModelSwitcher.select(
            toolsController: toolsController,
            modelStore: modelStore,
            canSwitchModel: canSwitchModelForImageGeneration,
            entryPoint: entryPoint,
            applyModel: { modelId in
                // A suggestion or hint moves this chat only.
                if entryPoint == .newChatHint || entryPoint == .contextualSuggestion {
                    modelSelector.switchModelForThisChat(modelId)
                } else {
                    modelSelector.updateSelectedModel(modelId)
                }
            }
        )
        showModelSwitchNoticeIfNeeded(notice)
    }

    private func showModelSwitchNoticeIfNeeded(_ notice: CreateImageModelSwitchNotice?) {
        guard let notice else { return }
        footerController?.showModelSwitchNotice(notice)
    }

    private func fireToolToggleTransitionPixel(previous: AIChatRAGTool?, current: AIChatRAGTool?) {
        guard previous != current else { return }
        if let previous, current == nil || current != previous {
            pixelReporter.reportToolDeselected(previous)
        }
        if let current {
            pixelReporter.reportToolSelected(current)
        }
    }
}

// MARK: - UnifiedToggleInputViewControllerDelegate

extension UnifiedToggleInputCoordinator: UnifiedToggleInputViewControllerDelegate {

    func unifiedToggleInputVCDidTapWhileCollapsed(_ vc: UnifiedToggleInputViewController) {
        guard !isOnboardingLocked else { return }
        if host == .omnibar {
            delegate?.unifiedToggleInputDidTapToActivate()
        }
        showExpanded(inputMode: inputMode)
    }

    func unifiedToggleInputVCDidRequestSubmitCurrentInput(_ vc: UnifiedToggleInputViewController) {
        submitCurrentInputFromCoordinator()
    }

    func unifiedToggleInputVCDidTapReturnKey(_ vc: UnifiedToggleInputViewController) {
        insertNewlineFromFloatingReturnKey()
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didSubmitText text: String, mode: TextEntryMode, trigger: TextSubmissionTrigger) {
        if mode == .aiChat, isLoadingLongPressImage || currentTabUID.map(tabsPreparingInitialPrompt.contains) == true { return }
        commitCurrentToggleState()

        switch mode {
        case .search:
            if !URL.isValidAddressBarURLInput(text) {
                switchBarSubmissionMetrics.process(text, for: .search)
            }
            sessionMonitor.recordActivity(mode: .search)
            pixelReporter.reportQuerySubmitted(defaultOmnibarMode: aiChatSettings.defaultOmnibarMode,
                                               queryType: UnifiedToggleInputQueryType(query: text),
                                               resubmitDelay: resubmitDelay(of: text, mode: .search))
            clearStoreEntryAfterSubmission()
            delegate?.unifiedToggleInputWillSubmitQuery(text)
            if isAITabState {
                hide()
            } else if isContextualChatState {
                hide()
            } else if isOmnibarSession {
                deactivateToOmnibar()
            }
            delegate?.unifiedToggleInputDidSubmitQuery(text)
            didSubmitQuery.send(text)
        case .aiChat:
            handleAIChatSubmission(text: text, trigger: trigger)
        }
    }

    /// Only an Ask tap accepts the Terms of Service. Returns whether the prompt carries `termsAccepted: true`.
    private func acceptTermsOfServiceIfAskTapped(_ trigger: TextSubmissionTrigger) -> Bool {
        guard trigger == .sendButton else {
            Logger.aiChat.debug("[TermsOfService] Prompt sent without Ask (\(trigger.rawValue, privacy: .public)): acceptance not recorded, termsAccepted=false")
            return false
        }
        return footerController?.acceptTermsIfDisclaimerShown() ?? false
    }

    private func handleAIChatSubmission(text: String, trigger: TextSubmissionTrigger) {
        let currentAttachments = viewController.currentAttachments
        if viewController.tabAttachmentsRequirePromptText || currentAttachments.hasLinkPreview,
           text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !currentAttachments.isEmpty, currentAttachments.allSatisfy(\.isTab) {
            return
        }
        guard !promptLengthGate.blocksSubmission(of: text) else { return }
        let userScript = boundUserScript

        if let validationMessage = attachmentController.submissionValidationMessage(mode: .aiChat) {
            attachmentController.presentValidationError(validationMessage)
            return
        }

        if isEditing {
            let attachments = UnifiedToggleInputAttachmentEncoder.encodeForEdit(viewController.currentAttachments,
                                                                                imagesSupported: selectedModelSupportsImageUpload,
                                                                                filesSupported: selectedModelSupportsFileUpload,
                                                                                carriesPastedText: editCarriesPastedText)
            _ = acceptTermsOfServiceIfAskTapped(trigger)
            footerController?.recordPromptSubmitted()
            pixelReporter.reportEditSubmitted()
            exitEditMode(reply: .submit(prompt: text, attachments: attachments))
            return
        }

        if trigger == .suggestedPrompt, imageEditAttachmentID != nil {
            clearSelectedTool()
        }
        let tools = toolsController.selectedToolsForSubmission()

        switchBarSubmissionMetrics.process(text, for: .aiChat)
        sessionMonitor.recordActivity(mode: .aiChat)
        pixelReporter.reportPromptSubmitted(
            hasText: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            selectedTool: toolsController.selectedTool,
            attachments: viewController.currentAttachments,
            reasoningMode: reasoningModeForSubmitPixel,
            modelId: modelStore.persistedModelId,
            defaultOmnibarMode: aiChatSettings.defaultOmnibarMode,
            isFirstPromptNewInstall: featureDiscovery.isFirstDuckAIPromptNewInstall,
            resubmitDelay: resubmitDelay(of: text, mode: .aiChat),
            modelSource: newChatModelSourceForSubmitPixel
        )
        onboardingModelId = nil
        pixelReporter.reportToolSubmittedIfNeeded(
            selectedTool: toolsController.selectedTool,
            attachments: viewController.currentAttachments
        )
        // Read before the submit clears the draft.
        let draftAttachments = viewController.currentAttachments
        reportNewChatPromptSubmitted(.init(hasImageAttachment: draftAttachments.contains(where: \.isImage),
                                           hasFileAttachment: draftAttachments.contains(where: \.isFile),
                                           selectedTool: toolsController.selectedTool))
        inputOutcomeMeasurement.record(DuckAiInputOutcome(trigger: trigger))
        let termsAccepted = acceptTermsOfServiceIfAskTapped(trigger)
        footerController?.recordPromptSubmitted()

        let configuration = promptSubmissionConfiguration
        recordDuckAISubmissionStarted(
            reasoningEffort: configuration.reasoningEffort,
            inputMode: .keyboard,
            frontendDeliveryPath: userScript != nil ? .userScript : .urlAutoSubmit,
            hasPageContext: hasAttachedPageContext(userScript: userScript),
            toolsSelected: !(tools?.isEmpty ?? true),
            attachmentsSelected: viewController.currentAttachments.hasAttachmentsSelected
        )

        let attachments = UnifiedToggleInputAttachmentEncoder.encode(viewController.currentAttachments,
                                                                     imagesSupported: selectedModelSupportsImageUpload,
                                                                     filesSupported: selectedModelSupportsFileUpload)

        let tabAttachmentRequest = isContextualChatState
            ? userScript?.attachedTabContextsProvider?()
            : takeTabAttachmentRequest()
        if !isContextualChatState, userScript == nil, let tabAttachmentRequest {
            let prompt = AIChatNativePrompt.queryPrompt(text, autoSubmit: true, toolChoice: tools?.map(\.rawValue),
                                                       attachments: attachments, modelId: configuration.modelId,
                                                       reasoningEffort: configuration.reasoningEffort)
                .withTermsAccepted(termsAccepted)
            prepareInitialPrompt(prompt, request: tabAttachmentRequest)
            return
        }
        resetToolsSelection()
        clearStoreEntryAfterSubmission()
        deliverAIChatPrompt(text: text, attachments: attachments, configuration: configuration, tools: tools,
                            termsAccepted: termsAccepted, userScript: userScript, tabAttachmentRequest: tabAttachmentRequest)
        // After delivery, so every pixel this submission fires (including the contextual
        // ones fired during delivery) still reads the pre-submission first-prompt state.
        featureDiscovery.markDuckAIPromptSubmitted()
    }

    private func updateInitialPromptPreparationState() {
        let isPreparing = inputMode == .aiChat
            && currentTabUID.map(tabsPreparingInitialPrompt.contains) == true
        let isLoadingImage = inputMode == .aiChat && isLoadingLongPressImage
        viewController.isPreparingInitialPrompt = isPreparing
        viewController.setLongPressImageLoading(isLoadingImage)
        viewController.isInputFrozenForInitialPromptPreparation = isPreparing
    }

    private func prepareInitialPrompt(_ prompt: AIChatNativePrompt, request: MultiTabAttachmentRequest) {
        guard let uid = currentTabUID, let delegate else {
            request.cancel()
            return
        }
        persistDraftToStore()
        tabsPreparingInitialPrompt.insert(uid)
        updateInitialPromptPreparationState()
        delegate.unifiedToggleInputPrepareInitialPrompt(prompt, request: request) { [weak self] didPreparePrompt in
            guard let self else { return }
            self.tabsPreparingInitialPrompt.remove(uid)
            self.updateInitialPromptPreparationState()
            let isCurrentInput = self.currentTabUID == uid
            if didPreparePrompt {
                if isCurrentInput {
                    self.resetToolsSelection()
                    self.clearStoreEntryAfterSubmission()
                    self.clearAttachments()
                    if self.isOmnibarNewAIChatPrompt {
                        self.viewController.prepareToolbarSubmitStyleForDismissal()
                    }
                    self.markActiveChatPromptSubmitted()
                    if self.isOmnibarSession { self.deactivateToOmnibar() } else { self.showCollapsed() }
                } else {
                    var cleared = self.stateStore.state(for: uid)
                    cleared.clearDraft()
                    self.stateStore.update(cleared, for: uid)
                }
            }
            if isCurrentInput {
                self.transferredTabAttachmentIDs.removeAll()
                if didPreparePrompt { self.synchronizeTabAttachmentPreparations() }
            }
        }
        recordDuckAIPromptDelivered(wasQueued: false, didSendBridgeMessage: nil)
        featureDiscovery.markDuckAIPromptSubmitted()
    }

    private func hasAttachedPageContext(userScript: AIChatUserScript?) -> Bool {
        if let userScript {
            return userScript.attachedPageContextProvider?() != nil
        }
        return hasPendingPageContextProvider?() ?? false
    }

    private func deliverAIChatPrompt(text: String,
                                     attachments: AIChatPromptAttachments,
                                     configuration: PromptSubmissionConfiguration,
                                     tools: [AIChatRAGTool]?,
                                     termsAccepted: Bool,
                                     userScript: AIChatUserScript?,
                                     tabAttachmentRequest: MultiTabAttachmentRequest?) {
        if isContextualChatState, userScript == nil {
            markActiveChatPromptSubmitted()
            delegate?.unifiedToggleInputDidSubmitPrompt(
                text,
                modelId: configuration.modelId,
                tools: tools,
                reasoningEffort: configuration.reasoningEffort,
                attachments: attachments,
                termsAccepted: termsAccepted
            )
            delegate?.unifiedToggleInputDidSubmitDuckAIPrompt(origin: pixelReporter.currentPromptOrigin())
            recordDuckAIPromptDelivered(wasQueued: false, didSendBridgeMessage: nil)
            clearAttachments()
            setText("")
            dismissOmnibarKeyboard()
            return
        }

        if isContextualChatState {
            // Ahead of the collapse below, which takes the keyboard and the surface with it.
            delegate?.unifiedToggleInputDidSubmitPromptToBoundChat()
        }
        clearAttachments()
        if isOmnibarNewAIChatPrompt {
            viewController.prepareToolbarSubmitStyleForDismissal()
        }
        markActiveChatPromptSubmitted()
        if isOmnibarSession {
            deactivateToOmnibar()
        } else {
            // showCollapsed has no dismiss hook; it resigns the input, which takes the keyboard.
            setText("")
            showCollapsed()
        }
        if let userScript {
            let origin = pixelReporter.currentPromptOrigin()
            userScript.submitPrompt(text, attachments: attachments, modelId: configuration.modelId, tools: tools,
                                    reasoningEffort: configuration.reasoningEffort, tabAttachmentRequest: tabAttachmentRequest,
                                    termsAccepted: termsAccepted,
                                    onPromptDispatched: { [weak self] in
                self?.delegate?.unifiedToggleInputDidSubmitDuckAIPrompt(origin: origin)
                self?.recordDuckAIPromptDelivered(wasQueued: false, didSendBridgeMessage: true)
            })
        } else {
            delegate?.unifiedToggleInputDidSubmitPrompt(text, modelId: configuration.modelId, tools: tools, reasoningEffort: configuration.reasoningEffort,
                                                        attachments: attachments, termsAccepted: termsAccepted,
                                                        tabAttachmentRequest: tabAttachmentRequest)
            recordDuckAIPromptDelivered(wasQueued: false, didSendBridgeMessage: nil)
        }
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didChangeText text: String) {
        textModel.handleUserTextChange(text)
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didChangeMode mode: TextEntryMode) {
        if isParkedOnNewTabPage {
            switchRestingCardMode(to: mode)
            onNewTabPageRestingModePicked?()
            return
        }
        let swapsKeys = vc.switchKeyboardAhead(to: mode)
        if swapsKeys, let performKeyboardSwappingChange {
            performKeyboardSwappingChange(mode) { changeInputMode(to: mode, in: vc) }
        } else {
            changeInputMode(to: mode, in: vc)
        }
    }

    private func changeInputMode(to mode: TextEntryMode, in vc: UnifiedToggleInputViewController) {
        onModeChangeStarted?(mode)
        contentViewController.performInputModeChange(to: mode, onResizeStarted: { [weak vc] in
            guard let vc else { return }
            if vc.isInputExpanded {
                vc.activateInput()
            }
        }) { [self] in
            updateInputMode(mode, animated: true)
        }
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, isDraggingToggle isDragging: Bool) {
        // While the toggle pill is in flight, suppress the content swipe-between-modes gesture so the
        // two animations can't run concurrently and glitch each other. On release, restore swipe to
        // whatever toggle visibility dictates (the single source of truth for the gesture).
        contentViewController.isSwipeEnabled = isDragging ? false : isToggleVisible
    }

    func unifiedToggleInputVCDidShowModelPicker(_ vc: UnifiedToggleInputViewController) {
        fireModelPickerShown()
    }

    func unifiedToggleInputVCDidShowReasoningPicker(_ vc: UnifiedToggleInputViewController) {
        pixelReporter.reportReasoningPickerShown()
    }

    func unifiedToggleInputVCDidShowAttachMenu(_ vc: UnifiedToggleInputViewController) {
        pixelReporter.reportAttachMenuShown()
    }

    func unifiedToggleInputVCDidClearSelectedTool(_ vc: UnifiedToggleInputViewController) {
        let previousTool = toolsController.selectedTool
        clearSelectedTool()
        if let previousTool {
            pixelReporter.reportToolDeselected(previousTool)
        }
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didRemoveAttachment id: UUID, attachment: UnifiedToggleInputAttachment, isUserInitiated: Bool) {
        removeAttachment(id: id)
        if isUserInitiated, !attachment.isTab || attachmentController.canUseTabAttachments {
            pixelReporter.reportAttachmentRemoved(attachment)
            if isEditing {
                pixelReporter.reportEditAttachmentRemoved(attachment)
            }
        }
    }

    func unifiedToggleInputVCDidChangeAttachments(_ vc: UnifiedToggleInputViewController) {
        synchronizeTabAttachmentPreparations()
        if host == .omnibar { refreshPromptSuggestionsPoC() }
        attachmentsChangeSubject.send()
        updateImageButtonEnabledState()
        updateFloatingReturnKeyState()
        promptLengthGate.refresh()
    }

    private func restoreFocusAfterSheet() {
        guard displayState != .hidden else { return }
        expandIfOnExpandedInputHost()
        activateInput()
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didTapFooterPrimaryAction id: UTIFooterItem.ID) {
        footerController?.performPrimaryAction(id)
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didDismissFooter id: UTIFooterItem.ID) {
        footerController?.dismiss(id)
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didChangeFooterVisibility ids: [UTIFooterItem.ID]) {
        footerController?.footerVisibilityChanged(visible: ids)
    }

    func unifiedToggleInputVC(_ vc: UnifiedToggleInputViewController, didTapFooterLink url: URL, messageID: UTIFooterItem.ID) {
        // The nudge's settings open where the input can reach them, not at the link's URL.
        if messageID == .defaultModelNudge {
            footerController?.openDefaultModelSettings()
            return
        }
        footerController?.recordLinkTapped(messageID)
        delegate?.unifiedToggleInputDidRequestOpenInNewTab(url)
    }

    func unifiedToggleInputVCDidChangeHeight(_ vc: UnifiedToggleInputViewController) {
        delegate?.unifiedToggleInputDidChangeHeight()
    }

    func unifiedToggleInputVCDidTapInlineDismiss(_ vc: UnifiedToggleInputViewController) {
        goBack()
    }

    func unifiedToggleInputVCDidTapAIChatShortcut(_ vc: UnifiedToggleInputViewController) {
        // Non-omnibar chip can't dismiss-to-omnibar; hand off current text to avoid wrong-destination collapses.
        guard isOmnibarSession else {
            delegate?.unifiedToggleInputDidRequestAIChat(prefilledText: currentText)
            return
        }
        // Untouched prefill (== omnibarPrefilledText) opens Duck.ai with no prompt; typed/edited text is the prompt.
        let isUnmodifiedPrefill = omnibarPrefilledText.map { !$0.isEmpty && currentText == $0 } ?? false
        let prefilledText = isUnmodifiedPrefill ? "" : currentText
        // Defer to the dismiss completion — its side-effects clobber the in-flight UTI mid-collapse otherwise.
        applyDismissSnapshotIfLandingOnOmnibar()
        onAnimatedDismissToOmnibar?({ [weak self] in
            self?.delegate?.unifiedToggleInputDidRequestAIChat(prefilledText: prefilledText)
        })
    }

    func applyDismissSnapshotIfLandingOnOmnibar() {
        switch delegate?.unifiedToggleInputDismissDestination() ?? .omnibar(.empty) {
        case .omnibar(let snapshot):
            viewController.applyDismissSnapshot(snapshot)
        case .newTabPageRestingCard:
            break
        }
    }

    func unifiedToggleInputVCDidTapFire(_ vc: UnifiedToggleInputViewController) {
        delegate?.unifiedToggleInputDidRequestFire()
    }

    func unifiedToggleInputVCDidTapAppMenu(_ vc: UnifiedToggleInputViewController) {
        guard !isOnboardingLocked else { return }
        delegate?.unifiedToggleInputDidRequestAppMenu()
    }

    func unifiedToggleInputVCDidLongPressAppMenu(_ vc: UnifiedToggleInputViewController) {
        guard !isOnboardingLocked else { return }
        delegate?.unifiedToggleInputDidRequestAppMenuLongPress()
    }
}

extension UnifiedToggleInputCoordinator {

    func insertNewlineFromFloatingReturnKey() {
        pixelReporter.reportFloatingReturnPressed()
        viewController.insertNewlineAtCursor()
    }

}

private extension UnifiedToggleInputCoordinator {

    func submitCurrentInputFromCoordinator() {
        if inputMode == .aiChat, isLoadingLongPressImage || currentTabUID.map(tabsPreparingInitialPrompt.contains) == true { return }
        let hasText = !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasValidAttachment = inputMode == .aiChat && viewController.currentAttachments.contains { !$0.isInvalid }
        let hasInvalidAttachment = inputMode == .aiChat && viewController.currentAttachments.contains(where: \.isInvalid)

        guard !hasInvalidAttachment && (hasText || hasValidAttachment) else {
            if hasInvalidAttachment {
                attachmentController.syncValidationErrorForCurrentMode()
            }
            return
        }

        if let validationMessage = attachmentController.submissionValidationMessage(mode: inputMode) {
            attachmentController.presentValidationError(validationMessage)
            return
        }

        if currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, inputMode == .aiChat {
            viewController.handler.submitAIChatAttachmentOnlyPrompt()
        } else {
            viewController.handler.submitText(currentText, trigger: .sendButton)
        }
    }

    // MARK: Attachments

    func expandIfOnExpandedInputHost() {
        if isAITabState {
            showExpanded()
        } else if isContextualChatState {
            showExpanded()
        }
    }

    var attachmentPresenterViewController: UIViewController? {
        if let attachmentPresentingViewController {
            return attachmentPresentingViewController
        }
        guard let scene = viewController.view.window?.windowScene else { return nil }
        return scene.keyWindow?.rootViewController
    }

    func makeFloatingReturnKeyState() -> UnifiedToggleInputFloatingReturnKeyState {
        UnifiedToggleInputFloatingReturnKeyState(
            text: currentText,
            mode: inputMode,
            usesFloatingReturnKey: usesFloatingReturnKey)
    }

    func updateFloatingReturnKeyState() {
        floatingReturnKeyViewController.updateState(makeFloatingReturnKeyState())
    }

    // MARK: Session State

    func syncChipVisibility(hasExistingChat: Bool) {
        if isNewChatPending && hasExistingChat {
            return
        }
        isNewChatPending = false
        defer { lastSyncedHasExistingChat = hasExistingChat }
        if hasExistingChat, !hasSubmittedPrompt {
            hasSubmittedPrompt = true
            modelSelector.updateModelChipVisibility()
            syncHasSubmittedPromptToHandler()
            footerController?.refreshMultiTabPromotion()
        } else if !hasExistingChat, lastSyncedHasExistingChat == true, hasSubmittedPrompt {
            // The page left a chat with an ID for a fresh chat without announcing it (e.g. the
            // context-limit banner's Start New Chat). A just-submitted prompt can't hit this:
            // its URL never had a chatID yet, so there is no true → false transition to see.
            hasSubmittedPrompt = false
            multiTabPromotionSource?.startNewChat()
            footerController?.defaultModelNudgeLeftChat()
            endChatOnlyModel()
            modelSelector.updateModelChipVisibility()
            syncHasSubmittedPromptToHandler()
            footerController?.refreshMultiTabPromotion()
        }
    }

    func syncHasSubmittedPromptToHandler() {
        syncInputBehaviorToHandler()
        switchBarHandler.hasSubmittedPrompt = hasSubmittedPrompt
        updateToolbarAIVoiceChat()
        // Beat the view's async sink so the flanked UTI's first frame uses the new placeholder.
        viewController.refreshPlaceholderForCurrentMode()
        updateFloatingReturnKeyState()
    }

    private func markActiveChatPromptSubmitted() {
        let wasInRecoveryPickerSession = isModelPickerForcedVisible
        hasSubmittedPrompt = true
        footerController?.clearModelSwitchNotice()
        isModelPickerForcedVisible = false
        persistModelPickerPinClearedAfterHideIfNeeded()
        modelSelector.updateModelChipVisibility()
        refreshToolsPresentation()
        syncHasSubmittedPromptToHandler()
        if wasInRecoveryPickerSession {
            pixelReporter.reportSubmitChangeModelPromptSent()
        }
    }

    func syncInputBehaviorToHandler() {
        viewController.handler.submitsAIChatOnKeyboardReturn = submitsAIChatPromptOnKeyboardReturn
        viewController.handler.usesReturnKeySubmitButtonStyle = usesReturnKeySubmitButtonStyle
        syncTermsOfServiceSendButtonToHandler()
        if isTabAttachmentFeatureAvailable {
            attachmentController?.updateAttachButtonPresentation()
        }
        tabMentionController?.refresh()
    }

    /// The input is measured while it's open in Duck.ai mode. The sheet's input stays open while collapsed,
    /// since its suggested prompts can still be tapped.
    var isDuckAIInputOpen: Bool {
        guard inputMode == .aiChat else { return false }
        guard host == .contextualChat else { return isInputEditing }
        return isContextualInputPresented && isContextualChatState
    }

    /// Only a chat without a prompt is measured, so follow-ups in the Duck.ai tab and the sheet aren't counted.
    func syncInputOutcomeMeasurement() {
        guard isDuckAIInputOpen else {
            inputOutcomeMeasurement.inputClosed()
            return
        }
        guard !hasSubmittedPrompt else { return }
        inputOutcomeMeasurement.inputOpened(surface: DuckAiInputSurface(pixelSurface),
                                            isTermsOfServiceDisclaimerShown: isTermsOfServiceDisclaimerShown)
    }

    func syncTermsOfServiceSendButtonToHandler() {
        viewController.handler.termsOfServiceSendButton = isTermsOfServiceInEffect ? termsOfServiceSendButton : nil
        viewController.handler.reservesTermsOfServiceSendButton = footerController?.isTermsOfServicePending == true
    }

    /// The disclaimer and the send button name the same button: "Create" while Create Image is selected.
    var termsOfServiceSendButton: DuckAiTermsOfServiceSendButton {
        DuckAiTermsOfServiceSendButton(selectedTool: toolsController.selectedTool)
    }

    func resetSessionState() {
        endEditMode(collapses: false)
        isNewChatPending = false
        isVoiceRequestedForPage = false
        aiChatStatus = .unknown
        attachmentUsage = nil
        hasSubmittedPrompt = false
        footerController?.defaultModelNudgeLeftChat()
        lastSyncedHasExistingChat = nil
        // Do not clear the model-picker pin here. It is stored per tab in TabInputState and
        // restored by applyState during activateForTab. bindToTab calls resetSessionState
        // immediately after that restore when switching Duck.ai tabs, so resetting the pin
        // here would undo the value we just loaded for the incoming tab.
        isSubmitBlockedByRecoveryCard = false
        modelSelector.updateModelChipVisibility()
        syncHasSubmittedPromptToHandler()
    }

    // MARK: Toolbar

    private var continuesChatsByVoice: Bool {
        host == .omnibar && featureFlagger.isFeatureOn(.aiChatVoiceInExistingChat)
    }

    var toolbarVoiceButton: UnifiedToggleInputVoiceButton {
        UnifiedToggleInputVoiceButton(isDuckAIMode: inputMode == .aiChat,
                                      hasSubmittedPrompt: hasSubmittedPrompt,
                                      continuesChatsByVoice: continuesChatsByVoice,
                                      isCreatingImage: toolsController.selectedTool == .imageGeneration,
                                      availability: voiceInChatAvailability)
    }

    func updateToolbarAIVoiceChat() {
        let button = toolbarVoiceButton
        viewController.toolbarVoiceButton = button
        if case .unavailable(let message) = button {
            footerController?.syncVoiceUnavailable(message)
        } else {
            footerController?.syncVoiceUnavailable(nil)
        }
    }

    func applyToolbarPresentation() {
        refreshToolsPresentation()
        modelSelector.updateReasoningPicker()
        updateToolbarAIVoiceChat()
    }

    // MARK: Tools

    func handleModelsUpdated() {
        defer { onModelsUpdated?() }
        onSubscriptionUpsellAvailabilityChanged?()
        applyPendingImageGenerationIfPossible()
        toolsController.clearSelectionIfUnsupported(for: modelStore)
        attachmentController.removeUnsupportedAttachmentsForSelectedModel()
        applyPendingSharedInputIfReady()
        promptLengthGate.refresh()
        // The model-switch CTA needs the fetched list, so the card is resolved again once it lands.
        footerController?.refresh()
        modelSelector.updateModelChipLabel()
        modelSelector.updateReasoningPicker()
        if modelSelector.applyPendingGatedModelSelectionIfPossible() {
            return
        }
        modelSelector.applyPendingGatedReasoningSelectionIfPossible()
        updateImageButtonVisibility()
        refreshToolsPresentation()
    }

    func refreshToolsPresentation() {
        updateToolbarAIVoiceChat()
        let usesSimplifiedPromptBox = simplifiedPromptBoxFeature.isAvailable
        let wasSimplifiedPromptBox = viewController.usesSimplifiedPromptBox
        let presentation = toolsPresentation
        if toolsController.selectedTool != .imageGeneration {
            imageEditAttachmentID = nil
            footerController?.clearModelSwitchNotice(reason: .imageCreation)
        }
        footerController?.clearSharedFilesModelSwitchNotice(ifNotUsing: selectedModel?.shortName)
        viewController.usesSimplifiedPromptBox = usesSimplifiedPromptBox
        if usesSimplifiedPromptBox {
            viewController.applyToolsPresentation(
                isToolsButtonHidden: true,
                selectedTool: presentation.selectedTool,
                toolsMenu: nil
            )
        } else {
            let toolsMenu = presentation.toolsMenu.map { [weak self] menu in
                self?.toolsMenuFactory.makeMenu(menu) { identifier in
                    self?.handleToolsMenuSelection(identifier)
                }
            } ?? nil
            viewController.applyToolsPresentation(
                isToolsButtonHidden: presentation.isToolsButtonHidden,
                selectedTool: presentation.selectedTool,
                toolsMenu: toolsMenu
            )
        }
        if usesSimplifiedPromptBox || wasSimplifiedPromptBox {
            attachmentController?.updateAttachButtonPresentation()
        }
        // Tool selection toggles the model-chip + reasoning-picker visibility. Route through the
        // canonical updaters so we don't clobber the other signals (`hasSubmittedPrompt`, `host`).
        modelSelector.updateModelChipVisibility()
        let imageMode: AIChatPlaceholderState.ImageMode
        if imageEditAttachmentID != nil {
            imageMode = .edit
        } else {
            imageMode = toolsController.selectedTool == .imageGeneration ? .create : .none
        }
        viewController.handler.imagePromptMode = imageMode
        viewController.refreshPlaceholderForCurrentMode()
        footerController?.setTermsOfServiceSendButton(termsOfServiceSendButton)
        syncTermsOfServiceSendButtonToHandler()
        refreshNewChatState()
    }

    func resetToolsSelection() {
        pendingImageGeneration = nil
        toolsController.clearSelection()
        refreshToolsPresentation()
    }

    private func applyPendingImageGenerationIfPossible() {
        guard let pending = pendingImageGeneration, !modelStore.models.isEmpty else { return }
        selectImageGeneration(entryPoint: pending.entryPoint)
        recordUserChoiceToStore()
    }

    private var toolsPresentation: UTIToolsController.Presentation {
        toolsController.presentation(
            isActive: isActive || isParkedOnNewTabPage,
            modelStore: modelStore,
            canShowCustomizeResponses: canShowCustomizeResponsesMenuItem && !simplifiedPromptBoxFeature.isAvailable,
            createImagePolicy: createImageMenuPolicy
        )
    }

    var attachMenuTools: UTIAttachMenuTools? {
        guard simplifiedPromptBoxFeature.isAvailable, let menu = toolsPresentation.toolsMenu else { return nil }
        return UTIAttachMenuTools(menu: menu) { [weak self] identifier in
            self?.handleAttachMenuToolSelection(identifier)
        }
    }

    var createImageMenuPolicy: CreateImageMenuPolicy {
        guard isUpdatedCreateImageEnabled else { return .legacy }
        return .updated(canSwitchModel: canSwitchModelForImageGeneration)
    }

    var canSwitchModelForImageGeneration: Bool {
        !hasSubmittedPrompt && modelStore.imageGenerationFallbackModel != nil
    }

    var canShowCustomizeResponsesMenuItem: Bool {
        switch displayState {
        case .aiTab:
            return true
        case .contextualChat:
            return hasSubmittedPrompt && boundUserScript?.canDispatchBridgeMessages == true
        case .hidden, .omnibar:
            return false
        }
    }

    func updateImageButtonEnabledState() {
        attachmentController.updateAttachButtonPresentation()
        tabMentionController?.refresh()
    }

    /// Reasoning mode to report in submit-time pixels.
    /// Returns `nil` ( "none") whenever the reasoning picker is hidden in the UI:
    /// selected tool hides it, or the model doesn't support a reasoning picker.
    var reasoningModeForSubmitPixel: AIChatReasoningMode? {
        if let tool = toolsController.selectedTool,
           let identifier = UTIToolsMenu.Item.Identifier(tool: tool),
           identifier.hidesReasoningPicker {
            return nil
        }
        guard selectedModel?.supportsReasoningPicker == true else { return nil }
        return modelSelector.resolvedSelectedReasoningMode
    }

    // MARK: - Subscriptions

    func subscribeToGeneratingState() {
        $aiChatStatus
            .map { status in
                status == .loading || status == .streaming || status == .startStreamNewPrompt
            }
            .removeDuplicates()
            .sink { [weak self] isGenerating in
                guard let self else { return }
                self.viewController.isGenerating = isGenerating
                self.updateImageButtonEnabledState()
            }
            .store(in: &cancellables)
    }

    func subscribeToStopGeneratingTap() {
        viewController.handler.stopGeneratingButtonTappedPublisher
            .sink { [weak self] in
                guard let self else { return }
                self.pixelReporter.reportStopGenerationTapped()
                self.didPressStopGeneratingButton.send()
            }
            .store(in: &cancellables)
    }

    func subscribeToAttachmentUsageChanges() {
        $attachmentUsage
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.updateImageButtonVisibility()
            }
            .store(in: &cancellables)
    }

    func subscribeToCustomizeResponsesTap() {
        viewController.handler.customizeResponsesButtonTappedPublisher
            .sink { [weak self] in
                guard let self else { return }
                if self.isContextualChatState {
                    self.viewController.deactivateInput()
                }
                self.didPressCustomizeResponsesButton.send()
                self.showCollapsed()
            }
            .store(in: &cancellables)
    }

    func subscribeToTextInputFocus() {
        viewController.handler.textInputFocusChangedPublisher
            .sink { [weak self] isFocused in
                if !isFocused { self?.footerController?.syncVoiceUnavailable(nil) }
                self?.didChangeInputFocus.send(isFocused)
            }
            .store(in: &cancellables)
    }

    func subscribeToVoiceSearchTap() {
        viewController.handler.microphoneButtonTappedPublisher
            .sink { [weak self] in
                guard let self else { return }
                let isCollapsedAIVoiceChatButton = viewController.inputMode == .aiChat
                    && !isInputPaneExpanded
                    && !stateMachine.prefersDictationOverVoiceChat
                if isCollapsedAIVoiceChatButton {
                    inputOutcomeMeasurement.record(.voiceStarted)
                    delegate?.unifiedToggleInputDidRequestAIVoiceChat()
                } else {
                    guard viewController.handler.isVoiceSearchEnabled else { return }
                    delegate?.unifiedToggleInputDidRequestVoiceSearch()
                }
            }
            .store(in: &cancellables)
    }

    func subscribeToAIVoiceChatTap() {
        viewController.handler.aiVoiceChatButtonTappedPublisher
            .sink { [weak self] in
                self?.handleAIVoiceChatTap()
            }
            .store(in: &cancellables)
    }

    private func handleAIVoiceChatTap() {
        switch (hasSubmittedPrompt, toolbarVoiceButton) {
        case (true, .unavailable(let message)):
            footerController?.showVoiceUnavailable(message)
            if case .unavailable(let reason) = voiceInChatAvailability {
                pixelReporter.reportVoiceInChatUnavailableTapped(reason: reason)
            }
        case (true, .available):
            reportVoiceStarted()
            delegate?.unifiedToggleInputDidRequestAIVoiceChatInCurrentChat()
        default:
            reportVoiceStarted()
            delegate?.unifiedToggleInputDidRequestAIVoiceChat()
        }
    }

    private func reportVoiceStarted() {
        pixelReporter.reportVoiceTapped(hasPendingPageContext: hasPendingPageContextProvider?() ?? false)
        inputOutcomeMeasurement.record(.voiceStarted)
    }

    func subscribeToClearButtonTap() {
        viewController.handler.clearButtonTappedPublisher
            .sink { [weak self] in
                guard let self, host == .omnibar else { return }
                delegate?.unifiedToggleInputDidTapClearText()
            }
            .store(in: &cancellables)
    }

    func subscribeToSubscriptionChanges() {
        NotificationCenter.default.publisher(for: .subscriptionDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshModelsAfterSubscriptionChange()
            }
            .store(in: &cancellables)
    }

    func subscribeToAppLifecycle() {
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.endEditMode()
                self?.inputOutcomeMeasurement.inputClosed()
                self?.resubmitDetector.clear()
            }
            .store(in: &cancellables)
        // An input still open on return counts as a new opening.
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncInputOutcomeMeasurement()
            }
            .store(in: &cancellables)
    }

}

private extension NSCache where KeyType == NSString, ObjectType == NSString {
    subscript(key: String) -> String? {
        get { object(forKey: key as NSString) as String? }
        set {
            if let newValue {
                setObject(newValue as NSString, forKey: key as NSString)
            } else {
                removeObject(forKey: key as NSString)
            }
        }
    }
}

// MARK: - Duck.ai Wide Event

extension UnifiedToggleInputCoordinator {

    private var currentDuckAIWideEventFlowScope: DuckAIWideEventFlowScope? {
        switch host {
        case .contextualChat:
            return duckAIWideEventFlowScope
        case .omnibar:
            return (currentTabUID ?? lastActivatedTabUID).map(DuckAIWideEventFlowScope.tab)
        }
    }

    private var duckAIEntryPoint: DuckAIPromptWideEventData.EntryPoint {
        switch host {
        case .contextualChat: return .contextualChat
        case .omnibar: return isOmnibarSession ? .omnibar : .aiTab
        }
    }

    /// Records a submission for the user's primary input path (voice or keyboard) - opens the
    /// wide-event flow with the snapshot of state at submit time.
    func recordDuckAISubmissionStarted(reasoningEffort: AIChatReasoningEffort?,
                                       inputMode: DuckAIPromptWideEventData.InputMode,
                                       frontendDeliveryPath: DuckAIPromptWideEventData.FrontendDeliveryPath,
                                       hasPageContext: Bool,
                                       toolsSelected: Bool,
                                       attachmentsSelected: Bool) {
        wideEventReporter.recordSubmissionStarted(
            reasoningEffort: reasoningEffort,
            inputMode: inputMode,
            frontendDeliveryPath: frontendDeliveryPath,
            hasPageContext: hasPageContext,
            toolsSelected: toolsSelected,
            attachmentsSelected: attachmentsSelected
        )
    }

    func recordDuckAIPromptDelivered(wasQueued: Bool?, didSendBridgeMessage: Bool?) {
        wideEventReporter.recordPromptDelivered(wasQueued: wasQueued, didSendBridgeMessage: didSendBridgeMessage)
    }

    func recordDuckAIPromptInterpretedAsURL() {
        wideEventReporter.recordPromptInterpretedAsURL()
    }

    /// Called by the contextual sheet's native-input path, which submits its initial prompt
    /// outside the UTI (no `userScript` bound yet).
    func recordExternalPromptSubmitted(entryPoint: DuckAIPromptWideEventData.EntryPoint,
                                       inputMode: DuckAIPromptWideEventData.InputMode,
                                       isFirstPrompt: Bool,
                                       hasPageContext: Bool) {
        wideEventReporter.recordExternalPromptSubmitted(
            entryPoint: entryPoint,
            inputMode: inputMode,
            isFirstPrompt: isFirstPrompt,
            hasPageContext: hasPageContext
        )
    }
}

// MARK: - Voice Button

extension UnifiedToggleInputVoiceButton {

    init(isDuckAIMode: Bool,
         hasSubmittedPrompt: Bool,
         continuesChatsByVoice: Bool,
         isCreatingImage: Bool,
         availability: AIChatVoiceInChatAvailability?) {
        guard isDuckAIMode else { self = .hidden; return }
        guard hasSubmittedPrompt else { self = .available; return }
        // The page doesn't know about the native Create Image tool until the prompt is sent.
        guard continuesChatsByVoice, !isCreatingImage else { self = .hidden; return }
        switch availability {
        case .available:
            self = .available
        case .unavailable(let reason):
            self = reason.unavailableVoiceMessage.map { .unavailable(message: $0) } ?? .hidden
        case nil:
            self = .hidden
        }
    }
}

extension AIChatVoiceInChatAvailability.Reason {

    var unavailableVoiceMessage: String? {
        switch self {
        case .files: return UserText.aiChatVoiceUnavailableFiles
        case .encryptedModel: return UserText.aiChatVoiceUnavailableEncryptedModel
        case .unsupportedContent: return UserText.aiChatVoiceUnavailableUnsupportedContent
        case .unavailable: return nil
        }
    }
}

// MARK: - Shared content

extension UnifiedToggleInputCoordinator {

    struct PendingSharedInput {
        let id = UUID()
        let input: AIChatSharedInput
        let tabUID: TabUID
        let instrumentation: AIChatShareInstrumentation
        let onSettled: () -> Void
        let isStillShared: () -> Bool
        var timedOutWithoutModels = false
    }

    static let sharedFileAttachmentSource = "share_sheet"

    /// Puts shared content into `tabUID`'s input, unsent, once the model list has loaded; without it only the text lands.
    func attachSharedInput(_ input: AIChatSharedInput, toTab tabUID: TabUID, instrumentation: AIChatShareInstrumentation,
                           isStillShared: @escaping () -> Bool = { true }, onSettled: @escaping () -> Void = {}) {
        if let replaced = pendingSharedInputs[tabUID] {
            settleWithoutModels(replaced)
        }
        let pending = PendingSharedInput(input: input, tabUID: tabUID, instrumentation: instrumentation, onSettled: onSettled,
                                         isStillShared: isStillShared)
        pendingSharedInputs[tabUID] = pending
        applyPendingSharedInputIfReady()
        DispatchQueue.main.asyncAfter(deadline: .now() + sharedInputModelsTimeout) { [weak self] in
            self?.handleSharedInputModelsTimeout(pendingID: pending.id, tabUID: tabUID)
        }
    }

    private func handleSharedInputModelsTimeout(pendingID: UUID, tabUID: TabUID) {
        guard let waiting = pendingSharedInputs[tabUID], waiting.id == pendingID, modelStore.models.isEmpty else { return }
        Logger.aiChat.error("Ask Duck.ai: the model list didn't load in time for a share")
        if tabUID == currentTabUID {
            settleWithoutModels(waiting)
        } else {
            pendingSharedInputs[tabUID]?.timedOutWithoutModels = true
        }
    }

    private func settleTimedOutSharedInputIfNeeded() {
        guard modelStore.models.isEmpty, let tabUID = currentTabUID, let pending = pendingSharedInputs[tabUID],
              pending.timedOutWithoutModels else { return }
        settleWithoutModels(pending)
    }

    private func applyPendingSharedInputIfReady() {
        guard let tabUID = currentTabUID, let pending = pendingSharedInputs[tabUID], !modelStore.models.isEmpty else { return }
        pendingSharedInputs[tabUID] = nil
        defer { pending.onSettled() }
        guard pending.isStillShared() else { return }
        let input = pending.input
        let selectedModelID = modelStore.persistedModelId
        if !input.files.isEmpty,
           let model = input.capableModel(in: modelStore.models, selectedModelID: selectedModelID),
           model.id != selectedModelID {
            let previousModel = modelStore.models.first { $0.id == selectedModelID }
            switchModel(to: model)
            if let previousModel {
                footerController?.showModelSwitchNotice(CreateImageModelSwitchNotice(previousModel: previousModel, newModel: model,
                                                                                     reason: .sharedFiles))
            }
        }
        var imagesOverLimit = 0
        var filesNotAttached = 0
        for file in input.files {
            let countBefore = attachmentCount
            switch file.content {
            case .image(let image):
                addImageAttachment(image: image, fileName: file.fileName)
            case .file(let attachment):
                addFileAttachment(attachment, source: Self.sharedFileAttachmentSource)
            }
            guard attachmentCount == countBefore else {
                if file.kind == .image {
                    pixelReporter.reportImageAttached(source: Self.sharedFileAttachmentSource)
                }
                continue
            }
            if file.kind == .image, selectedModel?.supportsImageUpload == true {
                imagesOverLimit += 1
            } else {
                filesNotAttached += 1
            }
        }
        if let text = input.text {
            applySharedText(text)
        }
        if displayState == .aiTab(.collapsed) {
            expandIfOnExpandedInputHost()
        }
        reportFilesLeftOut(imagesOverLimit: imagesOverLimit, filesNotAttached: filesNotAttached,
                           unreadable: input.unreadableFileCount, instrumentation: pending.instrumentation)
    }

    /// Long shared text lands as a pasted-text attachment, as the same text pasted would.
    private func applySharedText(_ text: String) {
        guard !attachmentController.pasteHandler.attachInsertedTextIfLong(text) else { return }
        setText(text)
    }

    private func settlePendingSharedInputWithoutModels() {
        guard modelStore.models.isEmpty, let tabUID = currentTabUID, let pending = pendingSharedInputs[tabUID] else { return }
        Logger.aiChat.error("Ask Duck.ai: the model list failed to load for a share")
        settleWithoutModels(pending)
    }

    private func settleWithoutModels(_ pending: PendingSharedInput) {
        pendingSharedInputs[pending.tabUID] = nil
        defer { pending.onSettled() }
        guard pending.isStillShared() else { return }
        let input = pending.input
        let hasFiles = !input.files.isEmpty || input.unreadableFileCount > 0
        if hasFiles {
            pending.instrumentation.attachFailed(.modelsUnavailable)
        }
        guard pending.tabUID == currentTabUID else { return }
        if let text = input.text {
            applySharedText(text)
        }
        if displayState == .aiTab(.collapsed) {
            expandIfOnExpandedInputHost()
        }
        if hasFiles {
            footerController?.showSharedFilesNotAttached()
        }
    }

    private func reportFilesLeftOut(imagesOverLimit: Int, filesNotAttached: Int, unreadable: Int,
                                    instrumentation: AIChatShareInstrumentation) {
        if imagesOverLimit > 0 {
            instrumentation.attachFailed(.overLimit)
            if let message = attachmentController.imageCapacityMessage() {
                DispatchQueue.main.async { [weak self] in
                    self?.presentRejectionBanner(message)
                }
            }
        }
        if filesNotAttached > 0 {
            instrumentation.attachFailed(.notAttached)
        }
        if unreadable > 0 {
            footerController?.showSharedFilesNotAttached()
        }
    }
}

private struct PendingImageGeneration {
    let entryPoint: CreateImageEntryPoint?
}
