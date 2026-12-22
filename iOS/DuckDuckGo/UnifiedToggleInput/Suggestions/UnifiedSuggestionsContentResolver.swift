//
//  UnifiedSuggestionsContentResolver.swift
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

/// Which list data source is active for a `.list` presentation.
enum SuggestionsListSourceKind: Hashable {
    case search
    case duckAI
    case recents
}

/// The presentation the unified suggestions view should render. Pure value — no view models.
enum UnifiedSuggestionsContentKind: Hashable {
    case list(SuggestionsListSourceKind)
    case favorites
    case logo
    /// Duck.ai's welcome with its input card at the bottom; recent chats live in the top bar instead.
    case duckAIWelcome

    var showsRecentChats: Bool {
        self == .list(.recents)
    }

    var isDuckAIWelcome: Bool {
        self == .duckAIWelcome
    }
}

/// What Duck.ai shows behind its input.
enum DuckAIEmptyState: Hashable {
    /// Recent chats as a list, or the logo when there are none; typing shows suggestions.
    case recentsOrLogo
    /// The welcome with the page's sections, typing included: the card stands in for the chat composer, as on Android.
    case welcome
}

/// A page section the Duck.ai welcome stacks above its input card.
enum DuckAIWelcomeSection: Hashable {
    case escapeHatch
    case syncPromo
    case messages
}

/// What the Duck.ai welcome shows above a bottom card: the logo, or the page's sections in its place.
struct DuckAIWelcomeLayout: Equatable {
    /// Nearest the card first, mirroring the page's top-down order, as on Android.
    let sectionsBottomUp: [DuckAIWelcomeSection]

    var showsLogo: Bool { sectionsBottomUp.isEmpty }
}

enum FocusedContentPlacement {
    case hidden
    case embedded
    case pinned
}

/// The complete set of facts that decide the presentation. No UIKit, no managers.
struct UnifiedSuggestionsInputs: Equatable {
    let mode: TextEntryMode
    let isTyping: Bool
    let hasFavorites: Bool
    let hasMessages: Bool
    let hasRecents: Bool
    let resultsPending: Bool
    var duckAIEmptyState: DuckAIEmptyState = .recentsOrLogo
}

/// Pure decision table. `previous` lets us hold the prior presentation while
/// duck.ai fetchers are still settling, so the logo never flashes mid-query.
enum UnifiedSuggestionsContentResolver {

    static func resolveChromePlacement(usesScrollableEscapeHatch: Bool,
                                       usesRedesignedNewTabPageLayout: Bool,
                                       showsRedesignedSearchModules: Bool,
                                       mode: TextEntryMode,
                                       isTyping: Bool,
                                       duckAIEmptyState: DuckAIEmptyState = .recentsOrLogo,
                                       isFireTab: Bool,
                                       hasEscapeHatch: Bool,
                                       showsSyncPromo: Bool) -> (escapeHatch: FocusedContentPlacement, syncPromo: FocusedContentPlacement) {
        let showsTypingSuggestions = showsTypingSuggestions(mode: mode, duckAIEmptyState: duckAIEmptyState)
        guard !(isTyping && showsTypingSuggestions), !isFireTab else { return (.hidden, .hidden) }
        // The welcome stacks every section above its bottom card, so none stays pinned under the top bar.
        let isWelcome = mode == .aiChat && duckAIEmptyState == .welcome
        let embedsHatch = isWelcome || usesScrollableEscapeHatch || (usesRedesignedNewTabPageLayout && showsRedesignedSearchModules)
        let hatchPlacement: FocusedContentPlacement = embedsHatch ? .embedded : .pinned
        let promoPlacement: FocusedContentPlacement = isWelcome || usesScrollableEscapeHatch ? .embedded : .pinned
        return (hasEscapeHatch ? hatchPlacement : .hidden, mode == .aiChat && showsSyncPromo ? promoPlacement : .hidden)
    }

    static func welcomeLayout(hasEscapeHatch: Bool, hasSyncPromo: Bool, hasMessages: Bool) -> DuckAIWelcomeLayout {
        let sections: [(DuckAIWelcomeSection, Bool)] = [(.escapeHatch, hasEscapeHatch), (.syncPromo, hasSyncPromo), (.messages, hasMessages)]
        return DuckAIWelcomeLayout(sectionsBottomUp: sections.filter(\.1).map(\.0))
    }

    static func showsEmbeddedContent(usesScrollableEscapeHatch: Bool,
                                     usesRedesignedNewTabPageLayout: Bool,
                                     showsRedesignedSearchModules: Bool,
                                     isFireTab: Bool,
                                     content: UnifiedSuggestionsContentKind) -> Bool {
        guard !isFireTab else { return false }
        guard usesScrollableEscapeHatch else {
            guard usesRedesignedNewTabPageLayout else { return content == .favorites }
            return showsRedesignedSearchModules || content.isDuckAIWelcome
        }
        switch content {
        case .duckAIWelcome:
            // The legacy page can't stack sections above the card, so the welcome draws them itself.
            return usesRedesignedNewTabPageLayout
        case .favorites, .logo, .list(.recents):
            // Pending Duck.ai results keep recents in this scroll view until the typing list is ready.
            return true
        case .list(.search), .list(.duckAI):
            return false
        }
    }

    static func resolve(_ inputs: UnifiedSuggestionsInputs,
                        previous: UnifiedSuggestionsContentKind?) -> UnifiedSuggestionsContentKind {
        switch inputs.mode {
        case .search:
            guard inputs.isTyping else {
                return (inputs.hasFavorites || inputs.hasMessages) ? .favorites : .logo
            }
            return .list(.search)

        case .aiChat:
            guard inputs.isTyping, showsTypingSuggestions(mode: inputs.mode, duckAIEmptyState: inputs.duckAIEmptyState) else {
                return duckAIEmptyContent(inputs)
            }
            if inputs.resultsPending {
                if let previous, case .list = previous { return previous }
                return .list(.duckAI)
            }
            return .list(.duckAI)
        }
    }

    private static func showsTypingSuggestions(mode: TextEntryMode, duckAIEmptyState: DuckAIEmptyState) -> Bool {
        mode == .search || duckAIEmptyState == .recentsOrLogo
    }

    private static func duckAIEmptyContent(_ inputs: UnifiedSuggestionsInputs) -> UnifiedSuggestionsContentKind {
        switch inputs.duckAIEmptyState {
        case .recentsOrLogo: return inputs.hasRecents ? .list(.recents) : .logo
        case .welcome: return .duckAIWelcome
        }
    }
}
