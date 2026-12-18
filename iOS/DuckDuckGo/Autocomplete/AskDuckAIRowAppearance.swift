//
//  AskDuckAIRowAppearance.swift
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

import DesignResourcesKitIcons
import Suggestions
import SwiftUI

/// How the Ask Duck.ai row at the bottom of the address bar suggestions looks.
/// Both suggestion surfaces (legacy autocomplete and unified input) derive it the same way.
enum AskDuckAIRowAppearance: Equatable {
    /// Today's row: the query as title, "Ask anything privately" under it, chat bubble glyph.
    case legacy
    /// Redesigned row with the one-colour Duck.ai logo: plenty of suggestions above it.
    case oneColour
    /// Redesigned row with the full-colour Duck.ai logo: few suggestions left.
    case fullColour

    /// The logo is full colour while the list shows fewer rows than this, counting the Ask Duck.ai row itself.
    /// Matches Android, which counts every suggestion row in its list.
    static let fullColourBelowRowCount = 5

    /// Cross-fade between the one-colour and full-colour logo (ease-out), the same 400 ms as Android.
    static let iconFadeDuration: TimeInterval = 0.4

    /// Counts every row the list shows: top hits, searches, sites, bookmarks, history and open tabs, or the
    /// fallback row that repeats the query when there are none, plus the Ask Duck.ai row. Section breaks don't count.
    static func make(isRedesignEnabled: Bool, result: SuggestionResult) -> Self {
        guard isRedesignEnabled else { return .legacy }
        let suggestionRows = max(result.topHits.count + result.duckduckgoSuggestions.count + result.localSuggestions.count, 1)
        let rowCount = suggestionRows + 1
        return rowCount < fullColourBelowRowCount ? .fullColour : .oneColour
    }

    /// VoiceOver label for the redesigned row: "Ask Duck.ai, <query>".
    static func accessibilityLabel(query: String) -> String {
        "\(UserText.autocompleteAskDuckAITitle), \(query)"
    }

    /// The typed query as the redesigned row shows it.
    static func subtitle(for query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The Duck.ai logo on the redesigned Ask Duck.ai row. The one-colour logo follows `tint`;
/// the full-colour logo keeps its own colours. Only the logos' opacity animates when the highlight changes.
/// A keyboard- or pointer-selected row uses the standard selected look, so it shows the one-colour logo, switching
/// at once like the row's background does.
struct AskDuckAIRowIcon: View {

    let isHighlighted: Bool
    let isSelected: Bool
    let tint: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Opacity of the full-colour logo. Held as state and changed in its own transaction, so the fade never picks up
    /// the row moving when the list above it relayouts in the same update (an `.animation(_:value:)` here would
    /// animate that move too and slide the logo in from the row's old position).
    @State private var fullColourOpacity: Double

    private static let size: CGFloat = 24

    init(isHighlighted: Bool, isSelected: Bool, tint: Color) {
        self.isHighlighted = isHighlighted
        self.isSelected = isSelected
        self.tint = tint
        _fullColourOpacity = State(initialValue: Self.fullColourOpacity(isHighlighted: isHighlighted, isSelected: isSelected))
    }

    private static func fullColourOpacity(isHighlighted: Bool, isSelected: Bool) -> Double {
        isHighlighted && !isSelected ? 1 : 0
    }

    var body: some View {
        ZStack {
            Image(uiImage: DesignSystemImages.Glyphs.Size24.duckAi)
                .resizable()
                .frame(width: Self.size, height: Self.size)
                .tintIfAvailable(tint)
                .opacity(1 - fullColourOpacity)

            Image(uiImage: DesignSystemImages.Color.Size24.duckAI)
                .renderingMode(.original)
                .resizable()
                .frame(width: Self.size, height: Self.size)
                .opacity(fullColourOpacity)
        }
        .onChange(of: isHighlighted) { isHighlighted in
            let target = Self.fullColourOpacity(isHighlighted: isHighlighted, isSelected: isSelected)
            if reduceMotion {
                fullColourOpacity = target
            } else {
                withAnimation(.easeOut(duration: AskDuckAIRowAppearance.iconFadeDuration)) { fullColourOpacity = target }
            }
        }
        .onChange(of: isSelected) { isSelected in
            fullColourOpacity = Self.fullColourOpacity(isHighlighted: isHighlighted, isSelected: isSelected)
        }
    }
}
