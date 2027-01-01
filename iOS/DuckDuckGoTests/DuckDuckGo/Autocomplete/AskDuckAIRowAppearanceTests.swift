//
//  AskDuckAIRowAppearanceTests.swift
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

import Suggestions
import XCTest
@testable import DuckDuckGo

final class AskDuckAIRowAppearanceTests: XCTestCase {

    private func phrases(_ count: Int) -> [Suggestion] {
        (0..<count).map { .phrase(phrase: "query \($0)") }
    }

    private func appearance(topHits: [Suggestion] = [],
                            ddg: [Suggestion] = [],
                            local: [Suggestion] = [],
                            isRedesignEnabled: Bool = true) -> AskDuckAIRowAppearance {
        AskDuckAIRowAppearance.make(isRedesignEnabled: isRedesignEnabled,
                                    result: SuggestionResult(topHits: topHits, duckduckgoSuggestions: ddg, localSuggestions: local))
    }

    func testWhenRedesignIsOff_AppearanceIsLegacyWhateverTheResult() {
        XCTAssertEqual(appearance(isRedesignEnabled: false), .legacy)
        XCTAssertEqual(appearance(ddg: phrases(8), isRedesignEnabled: false), .legacy)
    }

    /// The most rows above the Ask Duck.ai row that still leave the logo full colour (the Ask row counts too).
    private let mostRowsAboveForFullColour = AskDuckAIRowAppearance.fullColourBelowRowCount - 2

    func testEmptyResult_IsFullColour() {
        // The list shows a fallback row repeating the query, plus the Ask Duck.ai row: two rows.
        XCTAssertEqual(appearance(), .fullColour)
    }

    func testFourRowsIncludingAskDuckAI_IsFullColour() {
        XCTAssertEqual(appearance(ddg: phrases(mostRowsAboveForFullColour)), .fullColour)
    }

    func testFiveRowsIncludingAskDuckAI_IsOneColour() {
        XCTAssertEqual(appearance(ddg: phrases(mostRowsAboveForFullColour + 1)), .oneColour)
    }

    func testRowsCountFromEverySection() {
        XCTAssertEqual(appearance(topHits: phrases(1), ddg: phrases(mostRowsAboveForFullColour - 1), local: phrases(1)), .oneColour)
        XCTAssertEqual(appearance(topHits: phrases(1), ddg: phrases(mostRowsAboveForFullColour - 2), local: phrases(1)), .fullColour)
    }

    func testSitesBookmarksHistoryAndOpenTabsCount() {
        // Like Android, every suggestion row counts, not only searches.
        let url = URL(string: "https://example.com")!
        let nonSearch: [Suggestion] = [
            .website(url: url),
            .bookmark(title: "Bookmark", url: url, isFavorite: false, score: 0),
            .bookmark(title: "Favorite", url: url, isFavorite: true, score: 0),
            .historyEntry(title: "History", url: url, score: 0),
            .openTab(title: "Tab", url: url, tabId: nil, score: 0)
        ]

        XCTAssertEqual(appearance(local: Array(nonSearch.prefix(mostRowsAboveForFullColour))), .fullColour)
        XCTAssertEqual(appearance(topHits: [nonSearch[0]], local: Array(nonSearch.dropFirst())), .oneColour)
    }
}
