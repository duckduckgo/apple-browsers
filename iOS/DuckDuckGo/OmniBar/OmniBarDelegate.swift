//
//  OmniBarDelegate.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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
import UIKit
import Suggestions
import Bookmarks
import AIChat

enum OmniBarEditingEndResult {
    case suspended
    case dismissed
}

protocol OmniBarDelegate: AnyObject {

    /// The user edited the text, on whichever input surface is in use. Separate from
    /// `onOmniQueryUpdated`, which also decides what the suggestion tray shows.
    func onOmniBarTextEdited(_ text: String)

    func onOmniQueryUpdated(_ query: String)
    
    func onOmniQuerySubmitted(_ query: String)

    func onOmniSuggestionSelected(_ suggestion: Suggestion)
    
    func onEditingEnd() -> OmniBarEditingEndResult

    func onPrivacyIconPressed(isHighlighted: Bool)
    
    func onMenuPressed()

    func onBookmarksPressed()

    func onPasswordsPressed()

    func onSettingsPressed()

    func onMenuLongPressed()
    
    func menuForOmniBarLongPress(in state: OmniBarState) -> UIMenu?
    func onOmniBarLongPressMenuDisplayed()

    func onClearTextPressed()

    func onAbortPressed()

    func onCancelPressed()
    
    func onEnterPressed()

    func onRefreshPressed()

    func onCustomizableButtonPressed()

    func onHomePressed()

    func onBackPressed()
    
    func onForwardPressed()
    
    func onAIChatPressed()

    func onTextFieldWillBeginEditing(_ omniBar: OmniBarView, tapped: Bool)

    // Returns whether field should select the text or not
    func onTextFieldDidBeginEditing(_ omniBar: OmniBarView) -> Bool

    func selectedSuggestion() -> Suggestion?
    
    func onVoiceSearchPressed()
    
    func onVoiceSearchPressed(preferredTarget: VoiceSearchTarget)

    func onDidBeginEditing()

    func onDidEndEditing()

    /// SwitchBar
    @MainActor
    func onPromptSubmitted(_ query: String, tools: [AIChatRAGTool]?, controlValues: IPadDuckAIControlValues, termsAccepted: Bool,
                           tabAttachmentRequest: MultiTabAttachmentRequest?)
    @MainActor
    func omnibarTabAttachmentSource(for tab: Tab) -> MultiTabAttachmentSource?

    func onSelectFavorite(_ favorite: BookmarkEntity)
    func onEditFavorite(_ favorite: BookmarkEntity)

    func didRequestCurrentURL() -> URL?

    func isSuggestionTrayVisible() -> Bool

    func onDaxLogoTapped(logoURL: URL?, image: UIImage?, sourceFrame: CGRect)

    /// Called when user selects a chat from the AI Chat history list
    func onChatHistorySelected(url: URL)

    /// Called when user taps the "View all chats" row to open the native chat history page
    func onViewAllChatsSelected()

    // MARK: - iPad Expanded Omnibar
    func onOmniBarExpandedStateChanged(isExpanded: Bool)

    /// Called when the expanded iPad omnibar changes height while staying expanded (e.g. an
    /// attachment is added or removed), so an anchored popover can be repositioned to follow it.
    func onOmniBarExpandedContentSizeChanged()

    /// A link in the expanded input's footer card, such as the Terms of Service disclaimer.
    func onOmniBarFooterLinkTapped(_ url: URL)

    /// Called when text changes in the AI Chat text view (iPad tab mode), for filtering chat history suggestions.
    func onAIChatQueryUpdated(_ query: String)

    /// The `@` tab list opened, changed its rows, or closed (`nil`) in the expanded iPad input.
    @MainActor
    func onTabMentionSuggestionsChanged(_ suggestions: [MultiTabMentionController.Suggestion]?)

    // MARK: - Experimental Address Bar
    func onExperimentalAddressBarTapped()
    func onExperimentalAddressBarClearPressed()
    func dismissContextualSheetIfNeeded(completion: @escaping () -> Void)

    // MARK: - Escape Hatch
    func escapeHatchForEditingState() -> EscapeHatchModel?
    func onSwitchToTab(_ tab: Tab)
    func onTabSwitcherRequested()

    // MARK: - Toggle
    func onToggleModeSwitched()
    func onTextEntryModeDidChange(_ mode: TextEntryMode)
    func preferredTextEntryModeForCurrentTab() -> TextEntryMode?

    // MARK: - Voice Mode
    func onDuckAIVoiceModeRequested()

    // MARK: - Fire Mode
    func isCurrentTabFireTab() -> Bool

    // MARK: - AI Chat suggestions keyboard navigation (iPad)
    func isAIChatSuggestionsNavigationAvailable() -> Bool
    func hasAIChatSuggestionsHighlight() -> Bool
    func onAIChatSuggestionsMoveSelectionDown()
    func onAIChatSuggestionsMoveSelectionUp()
    /// Activates the highlighted row; returns whether one was activated.
    func onAIChatSuggestionsActivateHighlight() -> Bool
    /// Clears the highlight, e.g. when the user taps back into the text view.
    func onAIChatSuggestionsClearHighlight()

    /// The page behind the address bar, for the `page_type` param on prompt pixels.
    func currentPromptPageType() -> UnifiedToggleInputPromptPageType

    /// Keyboard and layout context for prompt pixels.
    func currentUsageContext() -> UsageContext?
}

extension OmniBarDelegate {

    func omnibarTabAttachmentSource(for tab: Tab) -> MultiTabAttachmentSource? { nil }

    func onOmniBarTextEdited(_ text: String) {

    }

    func currentPromptPageType() -> UnifiedToggleInputPromptPageType {
        .unknown
    }

    func currentUsageContext() -> UsageContext? {
        nil
    }

    func onOmniQueryUpdated(_ query: String) {
        
    }
    
    func onOmniQuerySubmitted(_ query: String) {
        
    }
    
    func onPrivacyIconPressed(isHighlighted: Bool) {

    }

    func isAIChatSuggestionsNavigationAvailable() -> Bool { false }
    func hasAIChatSuggestionsHighlight() -> Bool { false }
    func onAIChatSuggestionsMoveSelectionDown() { }
    func onAIChatSuggestionsMoveSelectionUp() { }
    func onAIChatSuggestionsActivateHighlight() -> Bool { false }
    func onAIChatSuggestionsClearHighlight() { }

    func onMenuPressed() {
        
    }

    func onBookmarksPressed() {

    }

    func onPasswordsPressed() {

    }

    func onSettingsPressed() {
        
    }

    func onMenuLongPressed() {

    }

    func menuForOmniBarLongPress(in state: OmniBarState) -> UIMenu? {
        nil
    }

    func onOmniBarLongPressMenuDisplayed() {
    }

    func onCancelPressed() {
        
    }
    
    func onRefreshPressed() {
    
    }

    func onAIChatPressed() {
    }

    func onHomePressed() {
    }

    func onBackPressed() {
    }
    
    func onForwardPressed() {
    }
    
    func onVoiceSearchPressed(preferredTarget: VoiceSearchTarget) {
        onVoiceSearchPressed()
    }

    func onDaxLogoTapped(logoURL: URL?, image: UIImage?, sourceFrame: CGRect) {
    }

    func onChatHistorySelected(url: URL) {
    }

    func onViewAllChatsSelected() {
    }

    func onOmniBarExpandedStateChanged(isExpanded: Bool) {}

    func onOmniBarExpandedContentSizeChanged() {}

    func onOmniBarFooterLinkTapped(_ url: URL) {}

    func onAIChatQueryUpdated(_ query: String) {}
    func onTabMentionSuggestionsChanged(_ suggestions: [MultiTabMentionController.Suggestion]?) {}

    // Default no-op implementations for experimental address bar pixel hooks
    func onExperimentalAddressBarTapped() {}
    func onExperimentalAddressBarClearPressed() {}

    func dismissContextualSheetIfNeeded(completion: @escaping () -> Void) {
        completion()
    }

    func onSwitchToTab(_ tab: Tab) {}

    func onTabSwitcherRequested() {}

    func onToggleModeSwitched() {}

    func onTextEntryModeDidChange(_ mode: TextEntryMode) {}

    func preferredTextEntryModeForCurrentTab() -> TextEntryMode? { nil }

    func escapeHatchForEditingState() -> EscapeHatchModel? {
        nil
    }

    func onDuckAIVoiceModeRequested() {}
}
