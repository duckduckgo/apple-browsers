//
//  AIChatContextualChatSessionState.swift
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

import AIChat
import BrowserServicesKit
import Combine
import Common
import Foundation
import os.log
import PrivacyConfig
import UIKit
import FeatureFlags_iOS

// MARK: - State Enums

/// Manages the lifecycle state of the frontend chat
enum FrontendChatState: CustomStringConvertible {
    case noChat
    case chatWithoutInitialContext
    case chatWithInitialContext
    case restoredChat

    var description: String {
        switch self {
        case .noChat: return "noChat"
        case .chatWithoutInitialContext: return "chatWithoutInitialContext"
        case .chatWithInitialContext: return "chatWithInitialContext"
        case .restoredChat: return "restoredChat"
        }
    }
}

/// Manages the current state of the context chip
enum ChipState: CustomStringConvertible, Equatable {
    case placeholder
    case attached(AIChatPageContext)

    var description: String {
        switch self {
        case .placeholder: return "placeholder"
        case .attached: return "attached"
        }
    }
}

enum SuggestionsLoadState: Equatable {
    case loading
    case loaded
}

struct SheetViewState {
    let content: ContentMode
    let isExpandButtonEnabled: Bool
    let shouldShowNewChatButton: Bool
    let chipState: ChipState
    let quickActions: [AIChatContextualQuickAction]
    let suggestions: [ContextualSuggestedPrompt]
    let suggestionsLoadState: SuggestionsLoadState
    /// Analytics-only metadata for the resolved suggestions; meaningful when `suggestionsLoadState == .loaded`.
    let suggestionsAreSmart: Bool
    let suggestionsPageType: SuggestionsPageType
    let suggestionsScope: ResolvePageSuggestionsInput.Scope

    enum ContentMode {
        case nativeInput
        case webView(restoreURL: URL?)
    }
}

enum SheetEffect {
    case submitPrompt(prompt: String, context: AIChatPageContextData?, termsAccepted: Bool, suggestionId: String?)
    case reloadWebView
    case deliverPageContext(AIChatPageContextData?, targets: PageContextDeliveryTargets)
    case clearPrompt
}

struct PageContextDeliveryTargets: OptionSet {
    let rawValue: Int

    static let utiChip = PageContextDeliveryTargets(rawValue: 1 << 0)
    static let frontendBridge = PageContextDeliveryTargets(rawValue: 1 << 1)
    static let utiSuggestedContext = PageContextDeliveryTargets(rawValue: 1 << 2)
}

// MARK: - Session State

/// Single source of truth for all contextual chat session state.
@MainActor
final class AIChatContextualChatSessionState {

    // MARK: - Dependencies

    private let aiChatSettings: AIChatSettingsProvider
    private let pixelHandler: AIChatContextualModePixelFiring
    private let featureFlagger: FeatureFlagger
    private let suggestedPromptsProvider: ContextualSuggestedPromptsProviding
    private let floatingInputFeature: AIChatContextualFloatingInputFeatureProviding

    /// When false, page-context quick actions are suppressed. Fail-open (always attachable) by default.
    private let isCurrentPageAttachable: () -> Bool

    /// Supplied from outside because the host that answers it is created after this object.
    var inputAttachmentCount: () -> Int = { 0 }
    var inputSingleImageAttachmentID: () -> UUID? = { nil }
    var inputCanEditAttachedImage: () -> Bool = { false }
    var inputHasAttachedTabs: () -> Bool = { false }
    var inputHasImageDraft: () -> Bool = { false }

    // MARK: - Core State (private(set) - mutations happen via methods)

    private(set) var frontendState: FrontendChatState = .noChat
    private(set) var chipState: ChipState = .placeholder
    private var isAttachedContextAutomatic = false
    private(set) var contextualChatURL: URL?
    private(set) var latestContext: AIChatPageContext?

    /// Most recent page read, attached or not. Suggestions resolve against this; keeping it out of
    /// `latestContext` stops an unattached page reaching the paths that would attach it.
    private(set) var lastCollectedContext: AIChatPageContext?

    /// Text selections attached from the page's selection menu, in attach order.
    private(set) var attachedSelections: [AIChatSelectionContextData] = []
    private var submittedSelectionIDs = Set<String>()

    var unsubmittedSelectionCount: Int {
        attachedSelections.filter { !submittedSelectionIDs.contains($0.id) }.count
    }

    var hasUnsubmittedSelections: Bool {
        unsubmittedSelectionCount > 0
    }

    /// URL included in the last submitted prompt with no navigation since; used to spot a stale auto-attach echo.
    private var deliveredContextURLWithNoNavigationSince: URL?

    @Published private(set) var viewState = SheetViewState(
        content: .nativeInput,
        isExpandButtonEnabled: true,
        shouldShowNewChatButton: false,
        chipState: .placeholder,
        quickActions: [.summarize],
        suggestions: [],
        suggestionsLoadState: .loaded,
        suggestionsAreSmart: false,
        suggestionsPageType: .none,
        suggestionsScope: .page
    )

    let effects = PassthroughSubject<SheetEffect, Never>()

    /// Tracks whether the user explicitly downgraded from attached to placeholder
    private(set) var userDowngradedToPlaceholder = false
    private var wasAutoAttachEnabled: Bool
    private var isUnifiedToggleInputActive = false

    // MARK: - Internal Flags

    /// Flag to track a manual attach flow in progress
    private(set) var isManualAttachInProgress = false
    private var isAutomaticAttachInProgress = false

    var isPageContextAttachInProgress: Bool {
        isManualAttachInProgress || isAutomaticAttachInProgress
    }
    private var isManualAttachFromFrontend = false

    /// True while the loading chip is showing;
    private var isDocumentChipLoading = false

    /// Flag to prevent duplicate navigation processing
    private var isProcessingNavigation = false

    private var pendingSignalsOnlyCollection = false
    private(set) var suggestedContext: AIChatPageContext?
    private var suggestedContextReason: AIChatContextualPageContextOfferReason = .navigation
    private var promptsInChat = 0
    private enum AutoAttachSuppression: Equatable {
        case untilNavigation
        case imageDraft(documentURL: URL?)
    }

    private var autoAttachSuppression: AutoAttachSuppression?

    var isAutoAttachSuppressedForImageDraft: Bool {
        if case .imageDraft = autoAttachSuppression { return true }
        return false
    }

    private var retainsImageDraftSuppression: Bool {
        isAutoAttachSuppressedForImageDraft && inputHasImageDraft()
    }

    private(set) var suggestionsLoadState: SuggestionsLoadState = .loaded
    private(set) var suggestions: [ContextualSuggestedPrompt] = []
    private var suggestionsAreSmart = false
    private var suggestionsPageType: SuggestionsPageType = .none
    private var suggestionsScope: ResolvePageSuggestionsInput.Scope = .page
    private var suggestionsResolveTask: Task<Void, Never>?
    private var suggestionsTimeoutTask: Task<Void, Never>?

    // MARK: - Initialization

    init(aiChatSettings: AIChatSettingsProvider,
         pixelHandler: AIChatContextualModePixelFiring,
         featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         suggestedPromptsProvider: ContextualSuggestedPromptsProviding = DefaultContextualSuggestedPromptsProvider(),
         floatingInputFeature: AIChatContextualFloatingInputFeatureProviding = AIChatContextualFloatingInputFeature(),
         isCurrentPageAttachable: @escaping () -> Bool = { true }) {
        self.aiChatSettings = aiChatSettings
        self.pixelHandler = pixelHandler
        self.featureFlagger = featureFlagger
        self.suggestedPromptsProvider = suggestedPromptsProvider
        self.floatingInputFeature = floatingInputFeature
        self.isCurrentPageAttachable = isCurrentPageAttachable
        self.wasAutoAttachEnabled = aiChatSettings.isAutomaticContextAttachmentEnabled
        rebuildViewState()
    }

    // MARK: - Derived Properties (computed, no storage)

    /// Whether there's an active chat session (frontend is loaded)
    var hasActiveChat: Bool {
        frontendState != .noChat
    }

    /// Whether the new chat button should be visible
    var isNewChatButtonVisible: Bool {
        hasActiveChat
    }

    /// Whether the expand button should be enabled
    var isExpandEnabled: Bool {
        frontendState == .noChat || contextualChatURL != nil
    }

    /// Whether showing native input (no active chat)
    var isShowingNativeInput: Bool {
        frontendState == .noChat
    }

    /// Whether context is available for display
    var hasContext: Bool {
        latestContext != nil
    }

    var visibleSuggestedContext: AIChatPageContext? {
        guard featureFlagger.isFeatureOn(.aiChatContextualAttachMoreTabs) else { return suggestedContext }
        guard let suggestedContext,
              !inputHasAttachedTabs(),
              !isStaleEchoOfDeliveredContext(suggestedContext.contextData) else { return nil }
        return suggestedContext
    }

    /// User-attached context (nil if opted out / never attached). Unlike `latestContext`,
    /// this respects X-tap downgrades — `latestContext` keeps the last collected payload regardless.
    var intendedAttachedContext: AIChatPageContext? {
        if case .attached(let context) = chipState { return context }
        return nil
    }

    /// Whether automatic context collection is enabled
    var shouldAutoCollectContext: Bool {
        aiChatSettings.isAutomaticContextAttachmentEnabled
    }

    var canAutomaticallyAttachPage: Bool {
        shouldAutoCollectContext && !isAutoAttachSuppressedForImageDraft
    }

    /// A pinned context remains tied to its original page while auto-attach is disabled, so page
    /// suggestions must remain tied to that same context until the chip is removed.
    var shouldSuspendSuggestionsRefresh: Bool {
        !canAutomaticallyAttachPage && intendedAttachedContext != nil
    }

    private var hasUserOptedOutOfContext: Bool {
        userDowngradedToPlaceholder
    }

    // MARK: - Frontend Chat State Transitions

    /// Call when user submits a prompt from native input
    func handlePromptSubmission(_ prompt: String, url: URL? = nil, termsAccepted: Bool = false, suggestionId: String? = nil) {
        guard frontendState != .restoredChat else {
            Logger.aiChat.debug("[SessionState] Chat start request ignored - preserving .restoredChat state")
            return
        }

        fireSelectionsSubmittedPixelIfNeeded()

        let contextData: AIChatPageContextData?
        switch chipState {
        case .attached(let context):
            contextData = context.contextData
            frontendState = .chatWithInitialContext
            deliveredContextURLWithNoNavigationSince = URL(string: context.contextData.url)
            pixelHandler.firePromptSubmittedWithContext()
            Logger.aiChat.debug("[SessionState] Chat started WITH initial context (chip was attached)")
        case .placeholder:
            contextData = nil
            frontendState = .chatWithoutInitialContext
            pixelHandler.firePromptSubmittedWithoutContext()
            Logger.aiChat.debug("[SessionState] Chat started WITHOUT initial context (chip was placeholder)")
        }

        if let url = url {
            contextualChatURL = url
        }

        rebuildViewState()
        emit(.submitPrompt(prompt: prompt, context: contextData, termsAccepted: termsAccepted, suggestionId: suggestionId))
    }

    /// Call when the first prompt is submitted through contextual UTI. The UTI coordinator
    /// delivers the prompt, so this only performs the contextual session transition and pixels.
    func beginChatForUTISubmission() {
        fireSelectionsSubmittedPixelIfNeeded()

        guard frontendState != .restoredChat else {
            Logger.aiChat.debug("[SessionState] UTI chat start request ignored - preserving .restoredChat state")
            return
        }

        switch chipState {
        case .attached(let context):
            frontendState = .chatWithInitialContext
            deliveredContextURLWithNoNavigationSince = URL(string: context.contextData.url)
            pixelHandler.firePromptSubmittedWithContext()
            Logger.aiChat.debug("[SessionState] UTI chat started WITH initial context")
        case .placeholder:
            frontendState = .chatWithoutInitialContext
            pixelHandler.firePromptSubmittedWithoutContext()
            Logger.aiChat.debug("[SessionState] UTI chat started WITHOUT initial context")
        }

        rebuildViewState()
    }

    private func fireSelectionsSubmittedPixelIfNeeded() {
        let unsubmittedSelections = attachedSelections.filter { !submittedSelectionIDs.contains($0.id) }
        guard !unsubmittedSelections.isEmpty else { return }
        submittedSelectionIDs.formUnion(unsubmittedSelections.map(\.id))
        pixelHandler.firePromptSubmittedWithSelections(count: unsubmittedSelections.count)
    }

    func acceptSuggestedContext() {
        guard let context = suggestedContext else { return }
        suggestedContext = nil
        pixelHandler.firePageContextOfferAccepted(reason: suggestedContextReason)
        attachContextFromSuggestionTap(context)
    }

    func attachContextFromSuggestionTap(_ context: AIChatPageContext) {
        chipState = .attached(context)
        isAttachedContextAutomatic = false
        userDowngradedToPlaceholder = false
        emitDeliveryIfNeeded(context.contextData)
        rebuildViewState()
    }

    // MARK: - Attached Text Selections

    /// At the cap a further selection is refused rather than displacing one the user already collected.
    /// Returns whether it was attached, so the caller can say why nothing appeared.
    ///
    @discardableResult
    func attachSelection(_ selection: AIChatSelectionContextData) -> Bool {
        guard !attachedSelections.contains(where: { $0.content == selection.content && $0.url == selection.url }) else {
            return true
        }
        guard attachedSelections.count < AIChatSelectionContextBuilder.maxAttachedSelections else {
            return false
        }
        attachedSelections.append(selection)
        resolveSuggestionsForScopeChange()
        rebuildViewState()
        return true
    }

    /// Page context and the other selections are untouched — each chip is independent.
    func removeAttachedSelection(id: String) {
        guard attachedSelections.contains(where: { $0.id == id }) else { return }
        attachedSelections.removeAll { $0.id == id }
        submittedSelectionIDs.remove(id)
        resolveSuggestionsForScopeChange()
        rebuildViewState()
    }

    /// Removes the selections dispatched with a prompt without touching newer attachments.
    func consumeAttachedSelections(ids: [String]) {
        guard !ids.isEmpty else { return }
        let consumedIDs = Set(ids)
        attachedSelections.removeAll { consumedIDs.contains($0.id) }
        submittedSelectionIDs.subtract(consumedIDs)
        resolveSuggestionsForScopeChange()
    }

    func clearAttachedSelections() {
        guard !attachedSelections.isEmpty else { return }
        attachedSelections = []
        submittedSelectionIDs = []
        resolveSuggestionsForScopeChange()
        rebuildViewState()
    }

    /// Call when starting a new chat (resetting frontend)
    ///
    /// `preservingSelections` is for the inactivity timer: expiring an idle chat must not destroy text
    /// the user gathered across pages. New Chat and fire are explicit start-overs, hence the default.
    func resetToNoChat(preservingSelections: Bool = false) {
        if !preservingSelections {
            attachedSelections = []
            submittedSelectionIDs = []
        }
        autoAttachSuppression = nil
        lastCollectedContext = nil
        promptsInChat = 0
        frontendState = .noChat
        chipState = .placeholder
        contextualChatURL = nil
        deliveredContextURLWithNoNavigationSince = nil
        userDowngradedToPlaceholder = false
        isAutomaticAttachInProgress = false
        isManualAttachInProgress = false
        isManualAttachFromFrontend = false
        isDocumentChipLoading = false
        isProcessingNavigation = false
        pendingSignalsOnlyCollection = false
        if suggestedContext != nil {
            suggestedContext = nil
            emit(.deliverPageContext(nil, targets: .utiSuggestedContext))
        }
        suggestionsResolveTask?.cancel()
        suggestionsTimeoutTask?.cancel()
        suggestions = []
        suggestionsAreSmart = false
        suggestionsPageType = .none
        suggestionsScope = .page
        suggestionsLoadState = .loaded
        pixelHandler.endManualAttach()
        rebuildViewState()
        emit(.clearPrompt)
        Logger.aiChat.debug("[SessionState] Reset to no chat (selections preserved: \(preservingSelections, privacy: .public))")
    }

    /// Updates the contextual chat URL (for persistence/expansion)
    func updateContextualChatURL(_ url: URL?) {
        contextualChatURL = url
        rebuildViewState()

        if let url {
            Logger.aiChat.debug("[SessionState] Updated contextual chat URL: \(url.shortDescription)")
        } else {
            Logger.aiChat.debug("[SessionState] Cleared contextual chat URL")
        }
    }

    func restoreChat(with url: URL) {
        contextualChatURL = url
        frontendState = .restoredChat
        rebuildViewState()
        Logger.aiChat.debug("[SessionState] Restored chat URL: \(url.shortDescription)")
    }

    // MARK: - Chip State Transitions

    /// Handles chip removal by user (X button tap)
    func handleChipRemoval() -> Bool {
        guard case .attached = chipState else { return false }

        downgradeToPlaceholder()
        return true
    }

    /// Downgrades an attached chip to placeholder state.
    func downgradeToPlaceholder() {
        guard case .attached(let context) = chipState else { return }
        chipState = .placeholder
        userDowngradedToPlaceholder = true
        pixelHandler.firePageContextRemovedNative()
        rebuildViewState()
        pushDetachedContextToSuggestionsSurfaceIfNeeded(context)
        emitDeliveryIfNeeded(nil)
        suggestDetachedContext(context)
        Logger.aiChat.debug("[SessionState] Chip downgraded to placeholder via coordinator")
    }

    /// Keeps the page on the chip as an offer, so one tap puts it back. Deliberately not gated on
    /// `shouldOfferPageContext`: the user acted on this page just now.
    private func suggestDetachedContext(_ context: AIChatPageContext) {
        guard isUnifiedToggleInputActive else { return }
        suggestedContext = context
        suggestedContextReason = .detached
        pixelHandler.firePageContextOfferShown(reason: .detached)
        emit(.deliverPageContext(context.contextData, targets: .utiSuggestedContext))
        Logger.aiChat.debug("[SessionState] Offered the detached page back")
    }

    // MARK: - Context Management

    func beginAutomaticAttach() {
        isAutomaticAttachInProgress = true
    }

    func cancelAutomaticAttach() {
        isAutomaticAttachInProgress = false
    }

    /// A pending selection can be removed before collection has produced a visible page chip.
    func removePendingPageAttachment() {
        let wasPending = isPageContextAttachInProgress
        cancelManualAttach()
        cancelAutomaticAttach()
        if wasPending {
            userDowngradedToPlaceholder = true
            suppressAutoAttachForEntry()
        }
        downgradeToPlaceholder()
    }

    /// Begin a manual attach operation (user tapped "Attach Page")
    func beginManualAttach(fromFrontend: Bool = false) {
        Logger.aiChat.debug("[SessionState] Manual attach requested (frontend: \(fromFrontend))")
        if isAutoAttachSuppressedForImageDraft {
            pendingSignalsOnlyCollection = false
        }
        pixelHandler.beginManualAttach()
        isManualAttachInProgress = true
        isManualAttachFromFrontend = fromFrontend
    }

    /// Notify that page navigation occurred
    func notifyPageChanged(pageURL: URL? = nil) {
        Logger.aiChat.debug("[SessionState] Page navigation detected")
        isProcessingNavigation = true
        switch autoAttachSuppression {
        case .imageDraft(let documentURL):
            if inputHasImageDraft() {
                autoAttachSuppression = .imageDraft(documentURL: pageURL ?? documentURL)
                break
            }
            // A late finish for the document under the draft is not a new page to attach.
            if let documentURL, let pageURL, documentURL.equals(pageURL, by: .sameDocument) {
                break
            }
            pendingSignalsOnlyCollection = false
            autoAttachSuppression = nil
        case .untilNavigation:
            autoAttachSuppression = nil
        default:
            break
        }
        // A real navigation means any subsequent context update is fresh, even if it later
        // resolves to a URL that was already submitted (e.g. the user navigated away and back).
        deliveredContextURLWithNoNavigationSince = nil
        // Clear the offer on the chip too, or it lingers stale after navigation.
        if suggestedContext != nil {
            suggestedContext = nil
            emit(.deliverPageContext(nil, targets: .utiSuggestedContext))
        }
        if userDowngradedToPlaceholder {
            userDowngradedToPlaceholder = false
            Logger.aiChat.debug("[SessionState] Page navigation cleared temporary context removal")
        }
    }

    private func resolveSuggestionsForScopeChange() {
        guard !hasActiveChat else { return }
        beginLoadingSuggestions()
        resolveSuggestionsIfLoading(from: lastCollectedContext)
    }

    var standaloneImageAttachmentID: UUID? {
        guard !hasActiveChat,
              intendedAttachedContext == nil,
              attachedSelections.isEmpty,
              !isDocumentChipLoading,
              let attachmentID = inputSingleImageAttachmentID(),
              featureFlagger.isFeatureOn(.aiChatTabSwitcherMenus) else { return nil }
        return attachmentID
    }

    func refreshForAttachmentChange() {
        rebuildViewState()
    }

    func refreshForModelChange() {
        guard standaloneImageAttachmentID != nil else { return }
        rebuildViewState()
    }

    /// Re-evaluate the sheet view state (e.g. "Ask about page" quick action) for the current page's
    /// attachability. Driven by the URL-change signal so it stays in sync on back/forward navigation.
    func refreshForCurrentPage() {
        rebuildViewState()
    }

    func updateUnifiedToggleInputActive(_ isActive: Bool, isImmediateContextual _: Bool = false) {
        isUnifiedToggleInputActive = isActive
        rebuildViewState()
    }

    private func shouldCollectPage(for pageURL: URL?) -> Bool {
        guard !hasUserOptedOutOfContext else { return false }
        guard let pageURL else { return true }
        guard let attachedContext = intendedAttachedContext,
              URL(string: attachedContext.contextData.url) == pageURL else {
            return true
        }
        return false
    }

    func shouldTriggerAutoCollect(for pageURL: URL? = nil) -> Bool {
        canAutomaticallyAttachPage && shouldCollectPage(for: pageURL)
    }

    func shouldOfferPageContext(for pageURL: URL? = nil) -> Bool {
        !shouldAutoCollectContext
            && !isAutoAttachSuppressedForImageDraft
            && isUnifiedToggleInputActive
            && hasActiveChat
            && shouldCollectPage(for: pageURL)
    }

    /// Sends a null context as a navigation signal.
    /// Used when auto-collect is OFF, so the FE can show the "Ask about page"
    /// button for the new page.
    func notifyFrontendOfMultiContextNavigation() {
        guard shouldDeliverToFrontendBridge(nil) else { return }
        emit(.deliverPageContext(nil, targets: .frontendBridge))
        Logger.aiChat.debug("[SessionState] Sent null context navigation signal")
    }

    /// Clear the navigation processing flag (called when collection can't start)
    func clearProcessingNavigationFlag() {
        isProcessingNavigation = false
        Logger.aiChat.debug("[SessionState] Cleared processing navigation flag")
    }

    /// Refresh cached auto-attach setting and clear user downgrade if toggled on.
    func refreshAutoAttachSetting() {
        let isEnabled = shouldAutoCollectContext
        if isEnabled && !wasAutoAttachEnabled {
            userDowngradedToPlaceholder = false
            Logger.aiChat.debug("[SessionState] Auto-attach enabled - cleared user downgrade")
        }
        wasAutoAttachEnabled = isEnabled
    }

    func markPendingSignalsOnlyCollection() {
        pendingSignalsOnlyCollection = true
        beginLoadingSuggestions()
    }

    /// Prevents an in-flight update from auto-attaching the page when entry skips auto-attach.
    func suppressAutoAttachForEntry() {
        autoAttachSuppression = autoAttachSuppression ?? .untilNavigation
    }

    /// Returns whether an unsent automatic attachment was cleared and page suggestions need a signals-only read.
    func beginLongPressImageDraft(sourceURL: URL?) -> Bool {
        // The source page may still be loading when its image menu is used.
        autoAttachSuppression = .imageDraft(documentURL: sourceURL)
        cancelAutomaticAttach()
        guard isAttachedContextAutomatic,
              let context = intendedAttachedContext,
              utiChipDeliveryState(forDelivering: context.contextData) == .pendingSubmit else { return false }

        chipState = .placeholder
        latestContext = nil
        emit(.deliverPageContext(nil, targets: .utiChip))
        rebuildViewState()
        return true
    }

    func allowAutoAttachForRegularEntry() {
        guard !retainsImageDraftSuppression else { return }
        autoAttachSuppression = nil
    }

    func setDocumentChipLoading(_ isLoading: Bool) {
        guard isDocumentChipLoading != isLoading else { return }
        isDocumentChipLoading = isLoading
        rebuildViewState()
    }

    func beginLoadingSuggestions() {
        guard !hasActiveChat else { return }
        suggestionsResolveTask?.cancel()
        suggestions = []
        suggestionsLoadState = .loading
        rebuildViewState()
        startSuggestionsTimeout()
    }

    /// Updates the latest page context and determines attach behavior based on internal state.
    func updateContext(_ context: AIChatPageContext?) {
        isAutomaticAttachInProgress = false
        resolveSuggestionsIfLoading(from: context)

        if pendingSignalsOnlyCollection {
            pendingSignalsOnlyCollection = false
            isProcessingNavigation = false
            // Assigned even when nil, so a page that returned nothing drops the previous page's signals
            // rather than leaving suggestions resolving against it.
            lastCollectedContext = context
            if let context {
                let payload = signalsOnlyPayload(from: context.contextData)
                emit(.deliverPageContext(payload, targets: .frontendBridge))
                if context.contextData.hasAttachedPage,
                   shouldOfferPageContext(for: URL(string: context.contextData.url)),
                   autoAttachSuppression == nil {
                    handleOfferedContext(context)
                }
            } else {
                cancelManualAttach()
            }
            return
        }

        let context = context.flatMap { $0.contextData.hasAttachedPage ? $0 : nil }

        guard let context = context else {
            guard shouldProcessNilContextUpdate else {
                Logger.aiChat.debug("[SessionState] Ignoring nil context update without active collection")
                return
            }
            Logger.aiChat.debug("[SessionState] Context collection returned nil/empty - clearing context and downgrading to placeholder")
            latestContext = nil
            lastCollectedContext = nil
            chipState = .placeholder
            // Clear the persistent UTI host chip
            emit(.deliverPageContext(nil, targets: .utiChip))
            cleanupFlags()
            rebuildViewState()
            return
        }

        latestContext = context
        lastCollectedContext = context
        Logger.aiChat.debug("[SessionState] Context updated: \(context.title)")

        if isManualAttachInProgress {
            handleManualAttach(context)
        } else if shouldAutoCollectContext, autoAttachSuppression == nil {
            handleAutoAttach(context)
        } else if shouldOfferPageContext(for: URL(string: context.contextData.url)), autoAttachSuppression == nil {
            handleOfferedContext(context)
        } else {
            Logger.aiChat.debug("[SessionState] Context updated without chip change (auto-attach OFF)")
        }

        if isProcessingNavigation {
            pixelHandler.firePageContextUpdatedOnNavigation(url: context.contextData.url)
            isProcessingNavigation = false
        }

        rebuildViewState()
    }

    /// Cancels an in-progress manual attach operation.
    func cancelManualAttach() {
        guard isManualAttachInProgress else { return }
        isManualAttachInProgress = false
        isManualAttachFromFrontend = false
        pixelHandler.endManualAttach()
        Logger.aiChat.debug("[SessionState] Manual attach cancelled")
    }

    /// Ends in-flight attach work when a sheet session ends.
    func handleSheetDismissed() {
        if isAutoAttachSuppressedForImageDraft {
            pendingSignalsOnlyCollection = false
        }
        isAutomaticAttachInProgress = false
        if isManualAttachInProgress {
            isManualAttachInProgress = false
            isManualAttachFromFrontend = false
            pixelHandler.endManualAttach()
        }

        rebuildViewState()
    }

    /// Clears manual context when reopening on a different page.
    /// Auto-attach-off manual context stays sticky while the sheet is open — across same-page reopen and
    /// navigation that still yields context — but an empty collect on navigation clears it (mirroring
    /// auto-attach on), and it should not leak into another page's sheet session.
    func clearManualContextIfStale(for currentPageURL: URL?) -> Bool {
        guard !canAutomaticallyAttachPage,
              case .attached(let context) = chipState,
              let currentPageURL,
              let attachedURL = URL(string: context.contextData.url),
              !attachedURL.equals(currentPageURL, by: .sameDocument) else {
            return false
        }

        chipState = .placeholder
        latestContext = nil
        lastCollectedContext = nil
        userDowngradedToPlaceholder = false
        rebuildViewState()
        Logger.aiChat.debug("[SessionState] Cleared stale manual context on sheet present")
        return true
    }

    /// Requests a WebView reload. ViewController should observe `effects`.
    func requestWebViewReload() {
        emit(.reloadWebView)
    }

    func shouldDeliverToUTIChip(_ context: AIChatPageContextData?) -> Bool {
        guard isUnifiedToggleInputActive else { return false }
        guard context != nil || hasActiveChat || userDowngradedToPlaceholder else { return false }
        return true
    }

    /// `.delivered` when `context` is a stale echo of the already-submitted page (chip stays hidden); else `.pendingSubmit`.
    func utiChipDeliveryState(forDelivering context: AIChatPageContextData) -> PageContextAttachmentDeliveryState {
        isStaleEchoOfDeliveredContext(context) ? .delivered : .pendingSubmit
    }

    /// Marks the attached context delivered on submit so it stops riding later prompts and the chip hides.
    func recordPromptSent() {
        promptsInChat += 1
        pixelHandler.firePromptDepth(AIChatContextualPromptDepthBucket(promptIndex: promptsInChat))
    }

    func markUTIContextDelivered() {
        guard case .attached(let context) = chipState else { return }
        deliveredContextURLWithNoNavigationSince = URL(string: context.contextData.url)
        emitDeliveryIfNeeded(context.contextData)
    }

    func shouldDeliverToFrontendBridge(_ context: AIChatPageContextData?) -> Bool {
        if isUnifiedToggleInputActive, context != nil {
            Logger.aiChat.debug("[SessionState] shouldDeliverToFrontendBridge=false (non-nil context delivered to UTI)")
            return false
        }

        let shouldDeliver: Bool
        switch frontendState {
        case .chatWithoutInitialContext, .restoredChat, .chatWithInitialContext:
            shouldDeliver = true
        case .noChat:
            shouldDeliver = false
        }
        Logger.aiChat.debug("[SessionState] shouldDeliverToFrontendBridge=\(shouldDeliver) (frontendState=\(self.frontendState), uti=\(self.isUnifiedToggleInputActive))")
        return shouldDeliver
    }

}

// MARK: - Private

private extension AIChatContextualChatSessionState {

    func handleManualAttach(_ context: AIChatPageContext) {
        if isShowingNativeInput || isUnifiedToggleInputActive {
            chipState = .attached(context)
            isAttachedContextAutomatic = false
            userDowngradedToPlaceholder = false
            if autoAttachSuppression == .untilNavigation {
                autoAttachSuppression = nil
            }
            // A manual attach is always fresh: clear the delivered marker so it is not read as a stale echo.
            deliveredContextURLWithNoNavigationSince = nil
            Logger.aiChat.debug("[SessionState] Manually attached context")
        }

        emitDeliveryIfNeeded(context.contextData)

        if isManualAttachFromFrontend {
            pixelHandler.firePageContextManuallyAttachedFrontend()
        } else {
            pixelHandler.firePageContextManuallyAttachedNative()
        }

        isManualAttachInProgress = false
        isManualAttachFromFrontend = false
        pixelHandler.endManualAttach()
    }

    func handleOfferedContext(_ context: AIChatPageContext) {
        guard !isStaleEchoOfDeliveredContext(context.contextData) else {
            Logger.aiChat.debug("[SessionState] Ignoring stale echo for already-delivered context")
            return
        }
        if suggestedContext?.contextData.url != context.contextData.url {
            suggestedContextReason = .navigation
            pixelHandler.firePageContextOfferShown(reason: .navigation)
        }
        suggestedContext = context
        emit(.deliverPageContext(context.contextData, targets: .utiSuggestedContext))
        Logger.aiChat.debug("[SessionState] Offered page context")
    }

    func handleAutoAttach(_ context: AIChatPageContext) {
        var didUpdateAttachment = false

        if isShowingNativeInput || isUnifiedToggleInputActive {
            switch chipState {
            case .placeholder:
                if shouldAllowAutomaticUpgrade() {
                    chipState = .attached(context)
                    isAttachedContextAutomatic = true
                    userDowngradedToPlaceholder = false
                    didUpdateAttachment = true
                    Logger.aiChat.debug("[SessionState] Auto-attached context (setting ON)")
                    pixelHandler.firePageContextAutoAttached()
                }

            case .attached(let previousContext):
                if isStaleEchoOfDeliveredContext(context.contextData) {
                    Logger.aiChat.debug("[SessionState] Ignoring stale auto-attach echo for already-delivered context")
                } else {
                    chipState = .attached(context)
                    if !isSamePageDocument(previousContext.contextData.url, context.contextData.url) {
                        isAttachedContextAutomatic = true
                    }
                    didUpdateAttachment = true
                    Logger.aiChat.debug("[SessionState] Updated attached context (setting ON)")
                }
            }
        } else {
            Logger.aiChat.debug("[SessionState] Context updated on navigation (WebView active, chip not updated)")
        }

        if didUpdateAttachment || shouldDeliverToFrontendBridge(context.contextData) {
            emitDeliveryIfNeeded(context.contextData)
        }
    }

    private func isSamePageDocument(_ first: String, _ second: String) -> Bool {
        guard first != second else { return true }
        guard let firstURL = URL(string: first), let secondURL = URL(string: second) else { return false }
        return firstURL.equals(secondURL, by: .sameDocument)
    }

    /// Whether `context` is a passive same-page re-collection already submitted with no navigation since.
    func isStaleEchoOfDeliveredContext(_ context: AIChatPageContextData) -> Bool {
        guard let deliveredContextURLWithNoNavigationSince,
              let contextURL = URL(string: context.url) else { return false }
        return contextURL.equals(deliveredContextURLWithNoNavigationSince, by: .sameDocument)
    }

    func cleanupFlags() {
        Logger.aiChat.debug("[SessionState] Context update - nil result")

        if isManualAttachInProgress {
            isManualAttachInProgress = false
            pixelHandler.endManualAttach()
        }
        if isProcessingNavigation {
            isProcessingNavigation = false
        }
    }

    func shouldAllowAutomaticUpgrade() -> Bool {
        return !userDowngradedToPlaceholder
    }

    func pushDetachedContextToSuggestionsSurfaceIfNeeded(_ context: AIChatPageContext) {
        guard frontendState == .noChat else { return }
        let payload = signalsOnlyPayload(from: context.contextData)
        emit(.deliverPageContext(nil, targets: .frontendBridge))
        emit(.deliverPageContext(payload, targets: .frontendBridge))
    }

    /// Strips page content / document bytes, keeping metadata + page-type signals so the FE can
    /// show suggestions without attaching content.
    func signalsOnlyPayload(from context: AIChatPageContextData) -> AIChatPageContextData {
        AIChatPageContextData(
            title: context.title,
            favicon: [],
            url: context.url,
            content: "",
            truncated: false,
            fullContentLength: 0,
            attachable: true,
            pageTypeSignals: context.pageTypeSignals,
            attached: false,
            mimeType: context.mimeType,
            data: nil
        )
    }

    var shouldProcessNilContextUpdate: Bool {
        shouldAutoCollectContext || isManualAttachInProgress || isProcessingNavigation
    }

    private var attachmentCount: Int {
        let pageContextCount = if case .attached = chipState { 1 } else { 0 }
        return pageContextCount + attachedSelections.count + inputAttachmentCount()
    }

    /// Beyond one attachment a single-line suggestion can no longer say which part of the prompt it
    /// acts on.
    private var shouldHideSuggestions: Bool {
        attachmentCount > 1 || isDocumentChipLoading
    }

    private var shouldHidePageContextSuggestions: Bool {
        featureFlagger.isFeatureOn(.aiChatContextualAttachMoreTabs) && inputHasAttachedTabs()
    }

    private func resolveQuickActions() -> [AIChatContextualQuickAction] {
        if isDocumentChipLoading {
            return []
        }
        if !attachedSelections.isEmpty, frontendState == .noChat {
            return []
        }
        // No "Ask about page" for pages that can't be attached — it would no-op on tap.
        guard isCurrentPageAttachable() else { return [] }
        // An explicit removal is the user declining page context: re-attaching is the attachment
        // menu's job from then on, so offering it here as well would talk them back out of it.
        let actions = quickActionsForChipState()
        guard floatingInputFeature.isAvailable, userDowngradedToPlaceholder else { return actions }
        return actions.filter { $0 != .askAboutPage }
    }

    private func quickActionsForChipState() -> [AIChatContextualQuickAction] {
        switch chipState {
        case .placeholder: return [.askAboutPage]
        case .attached: return []
        }
    }

    func startSuggestionsTimeout() {
        suggestionsTimeoutTask?.cancel()
        let timeout = AIChatContextualSheetCoordinator.contextualContextCollectionTimeout
        suggestionsTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            guard self.suggestionsLoadState == .loading, !self.hasActiveChat else { return }
            self.pixelHandler.fireSuggestionsContextCollectionTimedOut()
            self.resolveSuggestionsIfLoading(from: nil)
        }
    }

    func resolveSuggestionsIfLoading(from context: AIChatPageContext?) {
        guard suggestionsLoadState == .loading,
              !hasActiveChat else { return }

        suggestionsTimeoutTask?.cancel()

        // Signals still travel under selection scope: translate compares the source page's language
        // against the UI language, and a selection's source is that page.
        let input = ResolvePageSuggestionsInput(
            pageTypeSignals: context?.contextData.pageTypeSignals,
            url: context?.contextData.url,
            uiLocale: Locale.current.identifier,
            scope: attachedSelections.isEmpty ? .page : .selection,
            isDocument: context?.contextData.mimeType == AIChatPageContextData.pdfMIMEType
        )

        suggestionsResolveTask?.cancel()
        suggestionsResolveTask = Task { [weak self] in
            guard let resolved = await self?.suggestedPromptsProvider.resolveSuggestions(input) else { return }
            // A prompt submission may start a chat while the resolve is in flight; submission
            // methods don't cancel this task, so drop late results to keep chat view state intact.
            guard let self, !Task.isCancelled, !self.hasActiveChat else { return }
            self.suggestions = resolved.suggestions
            self.suggestionsAreSmart = resolved.isSmart
            self.suggestionsPageType = resolved.pageType
            self.suggestionsScope = input.scope
            self.suggestionsLoadState = .loaded
            self.rebuildViewState()
        }
    }

    func rebuildViewState() {
        let content: SheetViewState.ContentMode
        switch frontendState {
        case .noChat:
            content = .nativeInput
        case .chatWithInitialContext, .chatWithoutInitialContext, .restoredChat:
            content = .webView(restoreURL: contextualChatURL)
        }

        let hidePageContextSuggestions = shouldHidePageContextSuggestions
        let imageSuggestions = standaloneImageAttachmentID.map {
            ContextualSuggestedPrompt.imageSuggestions(for: $0, canEdit: inputCanEditAttachedImage())
        }
        let quickActions = hidePageContextSuggestions || imageSuggestions != nil ? [] : resolveQuickActions()
        viewState = SheetViewState(
            content: content,
            isExpandButtonEnabled: frontendState == .noChat || contextualChatURL != nil,
            shouldShowNewChatButton: frontendState != .noChat,
            chipState: chipState,
            quickActions: quickActions,
            suggestions: imageSuggestions ?? (hidePageContextSuggestions || shouldHideSuggestions ? [] : visibleSuggestions(reserving: quickActions.count)),
            suggestionsLoadState: imageSuggestions != nil || hidePageContextSuggestions || isDocumentChipLoading ? .loaded : suggestionsLoadState,
            suggestionsAreSmart: imageSuggestions == nil && suggestionsAreSmart,
            suggestionsPageType: imageSuggestions == nil ? suggestionsPageType : .none,
            suggestionsScope: imageSuggestions == nil ? suggestionsScope : .image
        )
    }

    func visibleSuggestions(reserving slots: Int) -> [ContextualSuggestedPrompt] {
        let cap = max(0, suggestedPromptsProvider.maxSuggestedPrompts - slots)
        guard suggestions.count > cap else { return suggestions }

        let prioritySuggestionIDs = suggestedPromptsProvider.prioritySuggestionIDs
        let prioritySuggestions = suggestions.filter { prioritySuggestionIDs.contains($0.id) }
        let regularSuggestions = suggestions.filter { !prioritySuggestionIDs.contains($0.id) }
        let priorityCount = min(prioritySuggestions.count, cap)

        return Array(regularSuggestions.prefix(cap - priorityCount)) + Array(prioritySuggestions.prefix(priorityCount))
    }

    func emit(_ effect: SheetEffect) {
        effects.send(effect)
    }

    func emitDeliveryIfNeeded(_ context: AIChatPageContextData?) {
        var targets: PageContextDeliveryTargets = []
        if shouldDeliverToUTIChip(context) {
            targets.insert(.utiChip)
        }
        if shouldDeliverToFrontendBridge(context) {
            targets.insert(.frontendBridge)
        }
        guard !targets.isEmpty else { return }
        emit(.deliverPageContext(context, targets: targets))
    }
}
