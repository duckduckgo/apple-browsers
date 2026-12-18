//
//  UTIStateMachine.swift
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

import Foundation

/// Where the UTI card rests, independent of the session lifecycle in `displayState`.
enum UTIRestingSurface: Equatable {
    case chrome
    /// Only while `displayState` is `.hidden`.
    case newTabPage
    /// The session travels back to the New Tab Page slot in its resting shape, whatever the keyboard does.
    case returningToNewTabPage
}

/// Owns the UTI `displayState` and derives everything that is a pure function of it: the
/// display-state booleans, the card layout, and the `UTIRenderState` snapshot pushed to the view.
/// Non-owned inputs (mode, text state, keyboard visibility, …) are passed in per call so this stays
/// a pure derivation with `displayState` as its single source of truth.
@MainActor
final class UTIStateMachine {

    private(set) var displayState: UnifiedToggleInputDisplayState
    private(set) var restingSurface: UTIRestingSurface = .chrome
    private let host: UnifiedToggleInputHost
    private let hidesToggleOnDuckAITab: Bool
    /// Accessories beside the contextual sheet's collapsed pill; none keeps the plain pill.
    var contextualCollapsedAccessories: UnifiedToggleInputFlankingAccessories = []
    /// iPhone Duo's vertical bar shows a Duck.ai tab's fire and menu buttons, so its collapsed pill takes their room.
    var hostsAITabAccessoriesElsewhere = false

    init(displayState: UnifiedToggleInputDisplayState = .hidden,
         host: UnifiedToggleInputHost,
         hidesToggleOnDuckAITab: Bool) {
        self.displayState = displayState
        self.host = host
        self.hidesToggleOnDuckAITab = hidesToggleOnDuckAITab
    }

    func transition(to newState: UnifiedToggleInputDisplayState) {
        displayState = newState
        switch newState {
        case .hidden:
            break
        case .omnibar:
            // A return travel is a live session whose keyboard flips keep writing `.omnibar` states; only a park needs hidden.
            if restingSurface == .newTabPage {
                restingSurface = .chrome
            }
        case .aiTab, .contextualChat:
            // Opening Duck.ai can end a session that was travelling back to the New Tab Page.
            restingSurface = .chrome
        }
    }

    // MARK: - Resting surface

    var isParkedOnNewTabPage: Bool {
        restingSurface == .newTabPage
    }

    /// Returns false while a session is active, which keeps the card in the chrome.
    @discardableResult
    func parkOnNewTabPage() -> Bool {
        guard displayState == .hidden else { return false }
        restingSurface = .newTabPage
        return true
    }

    /// Only an omnibar session can travel back; a Duck.ai tab that already took over stays in the chrome.
    func beginReturnToNewTabPage() {
        guard isOmnibarSession else { return }
        restingSurface = .returningToNewTabPage
    }

    func moveToChrome() {
        restingSurface = .chrome
    }

    // MARK: - Derived state (pure functions of `displayState`)

    var isOmnibarSession: Bool {
        if case .omnibar = displayState { return true }
        return false
    }

    var isAITabState: Bool {
        if case .aiTab = displayState { return true }
        return false
    }

    var isAITabExpanded: Bool {
        displayState == .aiTab(.expanded)
    }

    /// A Duck.ai tab showing the collapsed chat-input footer rather than the expanded input pane.
    var isAITabCollapsed: Bool {
        displayState == .aiTab(.collapsed)
    }

    var isContextualChatState: Bool {
        if case .contextualChat = displayState { return true }
        return false
    }

    var isContextualChatExpanded: Bool {
        displayState == .contextualChat(.expanded)
    }

    /// A contextual sheet showing the plain collapsed pill rather than the expanded input pane.
    var isContextualChatCollapsed: Bool {
        displayState == .contextualChat(.collapsed)
    }

    /// The voice button dictates into the field: this surface is already a chat, so voice mode is wrong.
    var prefersDictationOverVoiceChat: Bool {
        host == .contextualChat
    }

    /// The omnibar session is being edited. Distinct from `isOmnibarSession` (any omnibar state)
    /// and from `isActive` (any state other than `.hidden`).
    var isOmnibarEditing: Bool {
        displayState == .omnibar(.active)
    }

    /// The omnibar sub-state, or `nil` when the current state isn't an omnibar one.
    var omnibarState: UnifiedToggleInputDisplayState.OmnibarState? {
        if case .omnibar(let state) = displayState { return state }
        return nil
    }

    /// Folds contextual + Duck.ai tab into one "Duck.ai surface" bucket — used only for the funnel `origin`.
    var isDuckAISurfaceForAttribution: Bool {
        isAITabState || isContextualChatState
    }

    /// The hosting surface for the `surface` pixel parameter (the funnel `origin` uses `isDuckAISurfaceForAttribution`).
    var pixelSurface: UnifiedToggleInputPixelSurface {
        if isContextualChatState { return .contextualChat }
        if isAITabState { return .duckAI }
        return .addressBar
    }

    /// True when the current display state corresponds to the expanded card layout.
    /// Synchronous (driven by `displayState`) so it's safe to read before the deferred
    /// `applyCardLayout` runs from the intent handler.
    var isInputPaneExpanded: Bool {
        switch displayState {
        case .contextualChat(.expanded), .aiTab(.expanded), .omnibar(.active): return true
        default: return false
        }
    }

    var isInputEditing: Bool {
        isOmnibarSession || isAITabExpanded || isContextualChatExpanded
    }

    var isActive: Bool {
        displayState != .hidden
    }

    /// Whether the toggle row appears in the UTI and the swipe-between-modes gesture is active.
    /// Combines user setting + Duck.ai-tab hide flag; the kill-switch term drops out on non-AI tabs.
    func isToggleVisible(isToggleEnabled: Bool) -> Bool {
        isToggleEnabled && !(hidesToggleOnDuckAITab && isAITabState)
    }

    /// Search mode on an expanded Duck.ai tab — requires `.aiTab(.expanded)`, not any AI-tab state.
    /// Not reachable with default behaviour: the mode toggle isn't shown on Duck.ai tabs today.
    func isSearchOnAITab(inputMode: TextEntryMode) -> Bool {
        isAITabExpanded && inputMode == .search
    }

    // MARK: - Render

    func computeRenderState(inputMode: TextEntryMode,
                            textState: InputTextState,
                            cardPosition: UnifiedToggleInputCardPosition,
                            isInputVisibleForKeyboard: Bool,
                            isContentOverlaySuppressed: Bool,
                            isToggleEnabled: Bool,
                            floatingReturnKeyState: UnifiedToggleInputFloatingReturnKeyState,
                            isBackInHostTopBar: Bool = false) -> UTIRenderState {
        let isExpanded: Bool
        let isInputVisible: Bool
        let isContentVisible: Bool
        let inactiveAppearance: Bool

        switch displayState {
        case .hidden:
            isExpanded = false
            isInputVisible = false
            isContentVisible = false
            inactiveAppearance = false

        case .contextualChat(.expanded):
            isExpanded = true
            isInputVisible = true
            isContentVisible = false
            inactiveAppearance = false

        case .contextualChat(.collapsed):
            isExpanded = false
            isInputVisible = true
            isContentVisible = false
            inactiveAppearance = false

        case .aiTab(.collapsed):
            isExpanded = false
            isInputVisible = true
            isContentVisible = false
            inactiveAppearance = false

        case .aiTab(.expanded):
            isExpanded = true
            isInputVisible = true
            let isAIChatOnAITab = isAITabState && inputMode == .aiChat
            let isSearchOnAITab = self.isSearchOnAITab(inputMode: inputMode)
            // Toggling to Search on a chat tab without visible text is a mode switch — keep the
            // chat web view; `textState` (not `currentText`) excludes preserved drafts from
            // dismiss-cleanup.
            let isSearchOnAITabWithoutText = isSearchOnAITab && textState == .empty
            isContentVisible = !(isAIChatOnAITab || isSearchOnAITabWithoutText)
            let isSearchKeyboardHidden = isSearchOnAITab && !isInputVisibleForKeyboard
            inactiveAppearance = isSearchKeyboardHidden

        case .omnibar(.active):
            isExpanded = true
            isInputVisible = true
            isContentVisible = true
            inactiveAppearance = false

        case .omnibar(.inactive):
            isExpanded = true
            isInputVisible = true
            isContentVisible = true
            inactiveAppearance = (cardPosition == .bottom)
        }

        let canShowFloatingReturnKey = floatingReturnKeyState.canInsertReturn
        let shouldSuppressContentOverlay = isOmnibarSession && isContentOverlaySuppressed && textState != .userTyped
        let effectiveContentVisible = isContentVisible && !shouldSuppressContentOverlay

        let renderState = UTIRenderState(
            isInputVisible: isInputVisible,
            isContentVisible: effectiveContentVisible,
            cardLayout: cardLayout(forIsExpanded: isExpanded, inputMode: inputMode, isToggleEnabled: isToggleEnabled),
            cardPosition: cardPosition,
            usesOmnibarMargins: cardPosition == .top && isOmnibarSession,
            inactiveAppearance: inactiveAppearance,
            isFloatingReturnKeyVisible: canShowFloatingReturnKey,
            contentInputMode: inputMode,
            inputMode: inputMode,
            isInlineDismissHidden: isAITabState || isContextualChatState || isBackInHostTopBar,
            isAITab: isAITabState
        )
        // Keyboard changes during the return travel re-render the session; it must keep the resting shape.
        guard restingSurface != .chrome else { return renderState }
        return newTabPageRestingRenderState(from: renderState, inputMode: inputMode, isToggleEnabled: isToggleEnabled)
    }

    private func newTabPageRestingRenderState(from renderState: UTIRenderState,
                                              inputMode: TextEntryMode,
                                              isToggleEnabled: Bool) -> UTIRenderState {
        var restingState = renderState
        restingState.isInputVisible = true
        restingState.isContentVisible = false
        restingState.cardLayout = .expanded(showsToggle: isToggleVisible(isToggleEnabled: isToggleEnabled),
                                            showsToolbar: inputMode == .aiChat && isToggleEnabled)
        restingState.cardPosition = .top
        restingState.usesOmnibarMargins = false
        restingState.inactiveAppearance = false
        restingState.isFloatingReturnKeyVisible = false
        restingState.isInlineDismissHidden = true
        return restingState
    }

    /// Decides which card components are visible right now, based on host + display state +
    /// toggle setting + input mode. Centralised here so the view layer just renders.
    private func cardLayout(forIsExpanded isExpanded: Bool,
                            inputMode: TextEntryMode,
                            isToggleEnabled: Bool) -> UnifiedToggleInputCardLayout {
        guard isExpanded else {
            if isAITabState { return .flanked(hostsAITabAccessoriesElsewhere ? [] : .aiTab) }
            if isContextualChatState, !contextualCollapsedAccessories.isEmpty { return .flanked(contextualCollapsedAccessories) }
            return .collapsed
        }
        switch host {
        case .contextualChat:
            return .expanded(showsToggle: false, showsToolbar: true)
        case .omnibar:
            // Keep the AI-chat toolbar on Duck.ai tabs even when the toggle is hidden,
            // so the user retains the model selector / attachments / send affordances.
            let showsToolbar = inputMode == .aiChat && (isToggleEnabled || isAITabState)
            return .expanded(showsToggle: isToggleVisible(isToggleEnabled: isToggleEnabled), showsToolbar: showsToolbar)
        }
    }
}
