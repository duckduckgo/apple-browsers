//
//  AIChatContextualModePixelHandler.swift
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

import AppExtensionTelemetry
import BrowserServicesKit
import AppTelemetry
import BrowserPrivacy
import Foundation
import PixelKit

/// Protocol for firing contextual mode pixels, enabling dependency injection and testing.
protocol AIChatContextualModePixelFiring {
    // MARK: - Sheet Lifecycle
    func fireSheetOpened()
    func fireSheetDismissed(hadUnsubmittedSelections: Bool)
    func fireSessionRestored()
    func fireSheetOpenedOnDeletedChat()

    // MARK: - iPad Sidebar
    func fireSidebarOpened()
    func fireSidebarClosed()

    // MARK: - Sheet Actions
    func fireExpandButtonTapped()
    func fireHeaderTitleTapped()
    func fireNewChatButtonTapped()
    func fireQuickActionSummarizeSelected()
    func fireQuickActionAskAboutPageShown()
    func fireQuickActionAskAboutPageSelected()
    func fireFireButtonTapped()
    func fireFireButtonConfirmed()

    // MARK: - Address Bar Menu
    func fireAddressBarMenuShown(context: DuckAIMenuContext)
    func fireAddressBarMenuNewChatSelected(context: DuckAIMenuContext)
    func fireAddressBarMenuAskAboutPageSelected(context: DuckAIMenuContext)
    func fireAddressBarMenuAskAboutSearchSelected(context: DuckAIMenuContext)
    func fireAddressBarMenuRecentChatsSelected(context: DuckAIMenuContext)

    // MARK: - Floating Input
    func fireFloatingInputDismissedWithoutSubmission(hadUnsubmittedSelections: Bool)
    func fireFloatingInputPromotedToSheet()

    // MARK: - Suggested Prompts
    func fireAskAboutPageSuggestionSelected(pageType: SuggestionsPageType)
    func fireSuggestionSelected(suggestionId: String, pageType: SuggestionsPageType)
    func fireSuggestionsViewed(isSmart: Bool,
                               pageType: SuggestionsPageType,
                               scope: ResolvePageSuggestionsInput.Scope,
                               surface: AIChatContextualSuggestionsSurface)
    func fireSuggestionsContextCollectionTimedOut()

    // MARK: - Recent Chats Menu
    func fireRecentChatsMenuDisplayed()
    func fireRecentChatSelected()
    func fireViewAllChatsTapped()

    // MARK: - Page Context Attachment
    func firePageContextAutoAttached()
    func firePageContextUpdatedOnNavigation(url: String)
    func firePageContextManuallyAttachedNative()
    func firePageContextManuallyAttachedFrontend()

    // MARK: - Page Context Offer
    func firePageContextOfferShown(reason: AIChatContextualPageContextOfferReason)
    func firePageContextOfferAccepted(reason: AIChatContextualPageContextOfferReason)

    // MARK: - Page Context Removal
    func firePageContextRemovedNative()
    func firePageContextRemovedFrontend()

    // MARK: - Text Selections
    func fireSelectionAttached()
    func fireSelectionLimitReached()
    func fireSelectionRemoved()
    func firePromptSubmittedWithSelections(count: Int)
    func fireSelectionToolDeliveryTimedOut()

    // MARK: - Page Context Collection
    func firePageContextCollectionEmpty()
    func firePageContextCollectionUnavailable()
    func fireTabAttachmentCollectionWaitTimedOut(reason: MultiTabCollectionWaitTimeoutPixel.Reason)

    // MARK: - Prompt Submission
    func firePromptSubmittedWithContext()
    func firePromptSubmittedWithoutContext()
    func firePromptDepth(_ bucket: AIChatContextualPromptDepthBucket)

    // MARK: - Manual Attach State
    func beginManualAttach()
    func endManualAttach()
    var isManualAttachInProgress: Bool { get }

    // MARK: - Reset
    func reset()
}

/// Handles all pixel firing for contextual AI chat mode.
/// Single source of truth for contextual mode analytics.
///
/// **Thread Safety**: This class is thread-safe. All mutable state access is synchronized using a serial queue.
final class AIChatContextualModePixelHandler: AIChatContextualModePixelFiring {

    private static let askAboutPageSuggestionId = "ask-about-page"

    // MARK: - State

    /// Serial queue for synchronizing access to mutable state
    private let stateQueue = DispatchQueue(label: "com.duckduckgo.aichat.contextual.pixelhandler", qos: .userInitiated)

    /// Tracks whether a manual attach operation is in progress.
    private var _isManualAttachInProgress = false

    // MARK: - Dependencies

    private let firePixel: (Pixel.Event) -> Void
    private let firePixelWithParameters: (Pixel.Event, [String: String]) -> Void
    private let firePixelKitEvent: (PixelKit.Event, PixelKit.Frequency) -> Void
    private let featureDiscovery: FeatureDiscovery

    // MARK: - Public Properties

    var isManualAttachInProgress: Bool {
        stateQueue.sync { _isManualAttachInProgress }
    }

    // MARK: - Initialization

    init(firePixel: @escaping (Pixel.Event) -> Void = { PixelKit.fire($0, frequency: .dailyAndCount) },
         firePixelWithParameters: @escaping (Pixel.Event, [String: String]) -> Void = {
             PixelKit.fire($0, frequency: .dailyAndCount, options: .parameters($1))
         },
         firePixelKitEvent: @escaping (PixelKit.Event, PixelKit.Frequency) -> Void = {
             PixelKit.fire($0, frequency: $1)
         },
         featureDiscovery: FeatureDiscovery = DefaultFeatureDiscovery()) {
        self.firePixel = firePixel
        self.firePixelWithParameters = firePixelWithParameters
        self.firePixelKitEvent = firePixelKitEvent
        self.featureDiscovery = featureDiscovery
    }

    // MARK: - Sheet Lifecycle

    func fireSheetOpened() {
        firePixel(.aiChatContextualSheetOpened)
    }

    func fireSheetDismissed(hadUnsubmittedSelections: Bool) {
        firePixelWithParameters(.aiChatContextualSheetDismissed,
                                [PixelParameters.aiChatHadUnsubmittedSelections: String(hadUnsubmittedSelections)])
    }

    func fireSessionRestored() {
        firePixel(.aiChatContextualSessionRestored)
    }

    func fireSheetOpenedOnDeletedChat() {
        firePixelKitEvent(AIChatContextualSessionPixel.sheetOpenedOnDeletedChat, .dailyAndCount)
    }

    // MARK: - iPad Sidebar

    func fireSidebarOpened() {
        firePixelKitEvent(AIChatContextualSidebarPixel.opened, .dailyAndCount)
    }

    func fireSidebarClosed() {
        firePixelKitEvent(AIChatContextualSidebarPixel.closed, .dailyAndCount)
    }

    // MARK: - Sheet Actions

    func fireExpandButtonTapped() {
        firePixel(.aiChatContextualExpandButtonTapped)
    }

    func fireHeaderTitleTapped() {
        firePixel(.aiChatContextualHeaderTitleTapped)
    }

    func fireNewChatButtonTapped() {
        firePixel(.aiChatContextualNewChatButtonTapped)
    }

    func fireQuickActionSummarizeSelected() {
        firePixel(.aiChatContextualQuickActionSummarizeSelected)
    }

    func fireQuickActionAskAboutPageShown() {
        firePixel(.aiChatContextualQuickActionAskAboutPageShown)
    }

    func fireQuickActionAskAboutPageSelected() {
        firePixel(.aiChatContextualQuickActionAskAboutPageSelected)
    }

    func fireAddressBarMenuShown(context: DuckAIMenuContext) {
        firePixelWithParameters(.aiChatContextualAddressBarMenuShown, context.parametersWithPageType)
    }

    func fireAddressBarMenuNewChatSelected(context: DuckAIMenuContext) {
        firePixelWithParameters(.aiChatContextualAddressBarMenuNewChatSelected, context.parametersWithPageType)
    }

    func fireAddressBarMenuAskAboutPageSelected(context: DuckAIMenuContext) {
        firePixelWithParameters(.aiChatContextualAddressBarMenuAskAboutPageSelected, context.parameters)
    }

    func fireAddressBarMenuAskAboutSearchSelected(context: DuckAIMenuContext) {
        firePixelKitEvent(AIChatAddressBarMenuPixel.askAboutSearchSelected(context), .dailyAndCount)
    }

    func fireAddressBarMenuRecentChatsSelected(context: DuckAIMenuContext) {
        firePixelKitEvent(AIChatAddressBarMenuPixel.recentChatsSelected(context), .dailyAndCount)
    }

    func fireFloatingInputDismissedWithoutSubmission(hadUnsubmittedSelections: Bool) {
        firePixelWithParameters(.aiChatContextualFloatingInputDismissedWithoutSubmission,
                                [PixelParameters.aiChatHadUnsubmittedSelections: String(hadUnsubmittedSelections)])
    }

    func fireFloatingInputPromotedToSheet() {
        firePixel(.aiChatContextualFloatingInputPromotedToSheet)
    }

    func fireFireButtonTapped() {
        firePixel(.aiChatContextualFireButtonTapped)
    }

    func fireFireButtonConfirmed() {
        firePixel(.aiChatContextualFireButtonConfirmed)
    }

    // MARK: - Page Context Attachment

    func firePageContextAutoAttached() {
        firePixel(.aiChatContextualPageContextAutoAttached)
    }

    func firePageContextUpdatedOnNavigation(url: String) {
        firePixel(.aiChatContextualPageContextUpdatedOnNavigation)
    }

    func firePageContextManuallyAttachedNative() {
        firePixel(.aiChatContextualPageContextManuallyAttachedNative)
    }

    func firePageContextManuallyAttachedFrontend() {
        firePixel(.aiChatContextualPageContextManuallyAttachedFrontend)
    }

    // MARK: - Page Context Offer

    func firePageContextOfferShown(reason: AIChatContextualPageContextOfferReason) {
        firePixelKitEvent(AIChatContextualPageContextOfferPixel.shown(reason: reason), .dailyAndCount)
    }

    func firePageContextOfferAccepted(reason: AIChatContextualPageContextOfferReason) {
        firePixelKitEvent(AIChatContextualPageContextOfferPixel.accepted(reason: reason), .dailyAndCount)
    }

    // MARK: - Page Context Removal

    func firePageContextRemovedNative() {
        firePixel(.aiChatContextualPageContextRemovedNative)
    }

    func firePageContextRemovedFrontend() {
        firePixel(.aiChatContextualPageContextRemovedFrontend)
    }

    // MARK: - Text Selections

    func fireSelectionAttached() {
        firePixelKitEvent(AIChatContextualSelectionPixel.attached, .dailyAndCount)
    }

    func fireSelectionLimitReached() {
        firePixelKitEvent(AIChatContextualSelectionPixel.limitReached, .dailyAndCount)
    }

    func fireSelectionRemoved() {
        firePixelKitEvent(AIChatContextualSelectionPixel.removed, .dailyAndCount)
    }

    func firePromptSubmittedWithSelections(count: Int) {
        let countBucket: String
        switch count {
        case 1: countBucket = "1"
        case 2: countBucket = "2"
        case 3...AIChatSelectionContextBuilder.maxAttachedSelections: countBucket = "3-5"
        default: return
        }
        firePixelKitEvent(AIChatContextualSelectionPixel.promptSubmitted(selectionCount: countBucket), .dailyAndCount)
    }

    func fireSelectionToolDeliveryTimedOut() {
        firePixelKitEvent(AIChatContextualSelectionPixel.toolDeliveryTimedOut, .dailyAndCount)
    }

    // MARK: - Page Context Collection

    func firePageContextCollectionEmpty() {
        firePixel(.aiChatContextualPageContextCollectionEmpty)
    }

    func firePageContextCollectionUnavailable() {
        firePixel(.aiChatContextualPageContextCollectionUnavailable)
    }

    func fireTabAttachmentCollectionWaitTimedOut(reason: MultiTabCollectionWaitTimeoutPixel.Reason) {
        firePixelKitEvent(MultiTabCollectionWaitTimeoutPixel(reason: reason), .dailyAndCount)
    }

    // MARK: - Prompt Submission

    func firePromptSubmittedWithContext() {
        firePromptSubmissionPixel(.aiChatContextualPromptSubmittedWithContextNative)
    }

    func firePromptSubmittedWithoutContext() {
        firePromptSubmissionPixel(.aiChatContextualPromptSubmittedWithoutContextNative)
    }

    func firePromptDepth(_ bucket: AIChatContextualPromptDepthBucket) {
        firePixelKitEvent(AIChatContextualPromptDepthPixel.promptDelivered(bucket: bucket), .dailyAndCount)
    }

    /// Marking after the fire keeps the first-prompt claim on this submission's pixel; the UTI
    /// prompt pixel for the same submission fires earlier in the flow, so it reads the same state.
    private func firePromptSubmissionPixel(_ event: Pixel.Event) {
        if featureDiscovery.isFirstDuckAIPromptNewInstall {
            firePixelWithParameters(event, [PixelParameters.aiChatFirstPromptNewInstall: "true"])
            featureDiscovery.markDuckAIPromptSubmitted()
        } else {
            firePixel(event)
        }
    }

    // MARK: - Suggested Prompts

    func fireAskAboutPageSuggestionSelected(pageType: SuggestionsPageType) {
        fireSuggestionSelected(suggestionId: Self.askAboutPageSuggestionId, pageType: pageType)
    }

    func fireSuggestionSelected(suggestionId: String, pageType: SuggestionsPageType) {
        firePixelWithParameters(.aiChatContextualSuggestionSelected, [
            PixelParameters.suggestionId: suggestionId,
            PixelParameters.suggestionsPageType: pageType.rawValue
        ])
    }

    func fireSuggestionsViewed(isSmart: Bool,
                               pageType: SuggestionsPageType,
                               scope: ResolvePageSuggestionsInput.Scope,
                               surface: AIChatContextualSuggestionsSurface) {
        firePixelWithParameters(.aiChatContextualSuggestionsViewed, [
            PixelParameters.suggestionsAreSmart: String(isSmart),
            PixelParameters.suggestionsPageType: pageType.rawValue,
            PixelParameters.aiChatSuggestionScope: scope.rawValue,
            PixelParameters.aiChatSuggestionsSurface: surface.rawValue
        ])
    }

    func fireSuggestionsContextCollectionTimedOut() {
        firePixel(.aiChatContextualSuggestionsContextCollectionTimedOut)
    }

    // MARK: - Recent Chats Menu

    func fireRecentChatsMenuDisplayed() {
        firePixel(.aiChatContextualRecentChatsPopupDisplayed)
    }

    func fireRecentChatSelected() {
        firePixel(.aiChatContextualRecentChatSelected)
    }

    func fireViewAllChatsTapped() {
        firePixel(.aiChatContextualViewAllChatsTapped)
    }

    // MARK: - Manual Attach State

    func beginManualAttach() {
        stateQueue.sync {
            _isManualAttachInProgress = true
        }
    }

    func endManualAttach() {
        stateQueue.sync {
            _isManualAttachInProgress = false
        }
    }

    // MARK: - Reset

    /// Resets state. Call when the contextual session ends.
    func reset() {
        stateQueue.sync {
            _isManualAttachInProgress = false
        }
    }
}

enum AIChatContextualSuggestionsSurface: String {
    case floatingInput = "floating_input"
    case sheet
}

enum AIChatContextualSelectionPixel: PixelKit.Event {
    /// This pixel signature is non-standard and not aligned to the current PixelKit defaults. This policy freezes the signature to a legacy, and incorrect, suffix ordering.
    var platformSuffixPolicy: PixelKitPlatformSuffixPolicy { .legacyBeforeFrequencySuffix }

    case attached
    case limitReached
    case removed
    case promptSubmitted(selectionCount: String)
    case toolDeliveryTimedOut

    var namePrefix: PixelKitNamePrefix { .none }

    var name: String {
        switch self {
        case .attached:
            return "aichat_contextual_selection_attached"
        case .limitReached:
            return "aichat_contextual_selection_limit_reached"
        case .removed:
            return "aichat_contextual_selection_removed"
        case .promptSubmitted:
            return "aichat_contextual_prompt_submitted_with_selections"
        case .toolDeliveryTimedOut:
            return "debug_aichat_contextual_selection_tool_delivery_timed_out"
        }
    }

    var parameters: [String: String]? {
        guard case .promptSubmitted(let selectionCount) = self else { return nil }
        return [PixelParameters.aiChatSelectionCount: selectionCount]
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}

enum AIChatContextualPageContextOfferReason: String {
    case navigation
    case detached
}

enum AIChatContextualPageContextOfferPixel: PixelKit.Event {
    case shown(reason: AIChatContextualPageContextOfferReason)
    case accepted(reason: AIChatContextualPageContextOfferReason)

    var name: String {
        switch self {
        case .shown:
            return "aichat_contextual_page_context_offer_shown"
        case .accepted:
            return "aichat_contextual_page_context_offer_accepted"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .shown(let reason), .accepted(let reason):
            return [PixelParameters.aiChatPageContextOfferReason: reason.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}

enum AIChatContextualPromptDepthBucket: String {
    case first = "1"
    case second = "2"
    case threeToFive = "3-5"
    case sixToTen = "6-10"
    case elevenPlus = "11+"

    init(promptIndex: Int) {
        switch promptIndex {
        case ..<2: self = .first
        case 2: self = .second
        case 3...5: self = .threeToFive
        case 6...10: self = .sixToTen
        default: self = .elevenPlus
        }
    }
}

enum AIChatContextualPromptDepthPixel: PixelKit.Event {
    case promptDelivered(bucket: AIChatContextualPromptDepthBucket)

    var name: String {
        switch self {
        case .promptDelivered:
            return "aichat_contextual_prompt_depth"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .promptDelivered(let bucket):
            return [PixelParameters.aiChatPromptDepthBucket: bucket.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}

enum AIChatContextualSessionPixel: PixelKit.Event {
    case sheetOpenedOnDeletedChat

    var name: String {
        switch self {
        case .sheetOpenedOnDeletedChat:
            return "aichat_contextual_sheet_opened_on_deleted_chat"
        }
    }

    var parameters: [String: String]? { nil }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}

enum AIChatContextualSidebarPixel: PixelKit.Event {
    case opened
    case closed

    var name: String {
        switch self {
        case .opened:
            return "aichat_contextual_sidebar_opened"
        case .closed:
            return "aichat_contextual_sidebar_closed"
        }
    }

    var parameters: [String: String]? { nil }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}

/// Which button opened the Duck.ai menu.
enum DuckAIMenuSource: String {
    case addressBar = "address_bar"
    case tabsBarButton = "tabs_bar_button"

    init(_ entrySource: AIChatEntryPointSource) {
        self = entrySource == .tabsBarButton ? .tabsBarButton : .addressBar
    }

}

/// The page the Duck.ai menu was opened on. Values match Android's `page_type`.
enum DuckAIMenuPageType: String {
    case ntp
    case serp
    case website

    static func resolve(isHomeTab: Bool, tabType: TabType?) -> DuckAIMenuPageType {
        if isHomeTab { return .ntp }
        return tabType == .serp ? .serp : .website
    }
}

/// Where the Duck.ai menu was opened, captured once per display so the shown and selection pixels agree.
struct DuckAIMenuContext: Equatable {
    static let pageTypeKey = "page_type"
    static let addressBarPositionKey = "address_bar_position"

    let source: DuckAIMenuSource
    let pageType: DuckAIMenuPageType
    /// Nil on iPad, where the position is fixed.
    let addressBarPosition: AddressBarPosition?

    var parameters: [String: String] {
        var parameters = [PixelParameters.source: source.rawValue]
        parameters[Self.addressBarPositionKey] = addressBarPosition?.rawValue
        return parameters
    }

    /// Ask About Page and Ask About Search already imply the page, so only the other pixels carry it.
    var parametersWithPageType: [String: String] {
        parameters.merging([Self.pageTypeKey: pageType.rawValue]) { _, new in new }
    }
}

enum AIChatAddressBarMenuPixel: PixelKit.Event {
    case recentChatsSelected(DuckAIMenuContext)
    case askAboutSearchSelected(DuckAIMenuContext)

    var name: String {
        switch self {
        case .recentChatsSelected:
            return "aichat_contextual_address_bar_menu_all_chats_selected"
        case .askAboutSearchSelected:
            return "aichat_contextual_address_bar_menu_ask_about_search_selected"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .recentChatsSelected(let context):
            return context.parametersWithPageType
        case .askAboutSearchSelected(let context):
            return context.parameters
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}
