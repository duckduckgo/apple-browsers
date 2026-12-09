//
//  AutocompleteSuggestionsPixelsTests.swift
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

import XCTest
import AppTelemetry
import Suggestions
@testable import DuckDuckGo
@_spi(Testing) import PixelKit

final class AutocompleteSuggestionsPixelsTests: XCTestCase {

    private var pixels: AutocompleteSuggestionsPixels!
    private var pixelKitMock: PixelKitMock!

    override func setUp() {
        super.setUp()
        pixelKitMock = PixelKitMock()
        pixels = AutocompleteSuggestionsPixels(pixelFiring: pixelKitMock)
    }

    override func tearDown() {
        pixelKitMock = nil
        pixels = nil
        super.tearDown()
    }

    private var firedNames: [String] { pixelKitMock.actualFireCalls.map { $0.pixel.name } }

    private func url(_ string: String) -> URL { URL(string: string)! }

    // MARK: - Display

    func testDisplayFiresOnePixelPerLocalCategoryPresent() {
        pixels.fireDisplayPixels(for: [
            .bookmark(title: "b", url: url("https://a.com"), isFavorite: false, score: 0),
            .bookmark(title: "fav", url: url("https://b.com"), isFavorite: true, score: 0),
            .historyEntry(title: "h", url: url("https://c.com"), score: 0),
            .openTab(title: "t", url: url("https://d.com"), tabId: nil, score: 0)
        ])

        XCTAssertEqual(Set(firedNames), [
            Pixel.Event.autocompleteDisplayedLocalBookmark.name,
            Pixel.Event.autocompleteDisplayedLocalFavorite.name,
            Pixel.Event.autocompleteDisplayedLocalHistory.name,
            Pixel.Event.autocompleteDisplayedOpenedTab.name
        ])
    }

    func testDisplayDedupesRepeatedCategories() {
        pixels.fireDisplayPixels(for: [
            .bookmark(title: "b1", url: url("https://a.com"), isFavorite: false, score: 0),
            .bookmark(title: "b2", url: url("https://b.com"), isFavorite: false, score: 0),
            .historyEntry(title: "h1", url: url("https://c.com"), score: 0),
            .historyEntry(title: "h2", url: url("https://d.com"), score: 0)
        ])

        XCTAssertEqual(firedNames.sorted(), [
            Pixel.Event.autocompleteDisplayedLocalBookmark.name,
            Pixel.Event.autocompleteDisplayedLocalHistory.name
        ].sorted())
    }

    func testDisplayIgnoresPhraseAndWebsite() {
        pixels.fireDisplayPixels(for: [
            .phrase(phrase: "q"),
            .website(url: url("https://a.com"))
        ])
        XCTAssertTrue(firedNames.isEmpty)
    }

    func testDisplayEmptyFiresNothing() {
        pixels.fireDisplayPixels(for: [])
        XCTAssertTrue(firedNames.isEmpty)
    }

    // MARK: - Click

    func testClickBookmark() {
        pixels.fireClickPixel(for: .bookmark(title: "b", url: url("https://a.com"), isFavorite: false, score: 0))
        XCTAssertEqual(firedNames, [Pixel.Event.autocompleteClickBookmark.name])
    }

    func testClickFavorite() {
        pixels.fireClickPixel(for: .bookmark(title: "b", url: url("https://a.com"), isFavorite: true, score: 0))
        XCTAssertEqual(firedNames, [Pixel.Event.autocompleteClickFavorite.name])
    }

    func testClickSearchHistory() {
        pixels.fireClickPixel(for: .historyEntry(title: "h", url: url("https://duckduckgo.com/?q=cats"), score: 0))
        XCTAssertEqual(firedNames, [Pixel.Event.autocompleteClickSearchHistory.name])
    }

    func testClickSiteHistory() {
        pixels.fireClickPixel(for: .historyEntry(title: "h", url: url("https://example.com/page"), score: 0))
        XCTAssertEqual(firedNames, [Pixel.Event.autocompleteClickSiteHistory.name])
    }

    func testClickPhrase() {
        pixels.fireClickPixel(for: .phrase(phrase: "q"))
        XCTAssertEqual(firedNames, [Pixel.Event.autocompleteClickPhrase.name])
    }

    func testClickPhraseAndSearchHistoryCarryTheResubmitDelay() {
        pixels.fireClickPixel(for: .phrase(phrase: "q"), resubmitOfPrompt: .upTo15s)
        pixels.fireClickPixel(for: .historyEntry(title: "h", url: url("https://duckduckgo.com/?q=cats"), score: 0), resubmitOfPrompt: .upTo30s)

        XCTAssertEqual(pixelKitMock.actualFireCalls.map { $0.additionalParameters?["resubmit_of_prompt"] }, ["0-15", "16-30"])
    }

    func testClickWithoutResubmitSendsNoResubmitParameter() {
        pixels.fireClickPixel(for: .phrase(phrase: "q"))
        XCTAssertNil(pixelKitMock.actualFireCalls.last?.additionalParameters?["resubmit_of_prompt"])
    }

    func testSearchQueryTextIsOnlyTheSearchedTextForSearches() {
        XCTAssertEqual(Suggestion.phrase(phrase: "weather").searchQueryText, "weather")
        XCTAssertEqual(Suggestion.historyEntry(title: nil, url: url("https://duckduckgo.com/?q=cats"), score: 0).searchQueryText, "cats")
        XCTAssertNil(Suggestion.historyEntry(title: nil, url: url("https://example.com/page"), score: 0).searchQueryText)
    }

    func testClickWebsite() {
        pixels.fireClickPixel(for: .website(url: url("https://a.com")))
        XCTAssertEqual(firedNames, [Pixel.Event.autocompleteClickWebsite.name])
    }

    func testClickSwitchToTab() {
        pixels.fireClickPixel(for: .openTab(title: "t", url: url("https://a.com"), tabId: "1", score: 0))
        XCTAssertEqual(firedNames, [Pixel.Event.autocompleteClickOpenTab.name])
    }

    func testClickAskAIChatIsHandledSeparately() {
        pixels.fireClickPixel(for: .askAIChat(value: "q"))
        XCTAssertTrue(firedNames.isEmpty)
    }

    // MARK: - Click (total entry point)

    func testClickPixelsFiresOnlyTheStandardPixelForANonAIChatSuggestion() {
        pixels.fireClickPixels(for: .phrase(phrase: "q"),
                               isExperimentalAIChatExperience: true,
                               aiChatDiscoveryParameters: [:])

        XCTAssertEqual(firedNames, [Pixel.Event.autocompleteClickPhrase.name])
    }

    func testClickPixelsFiresTheDailyPixelForAskAIChat() {
        pixels.fireClickPixels(for: .askAIChat(value: "q"),
                               isExperimentalAIChatExperience: true,
                               aiChatDiscoveryParameters: ["was_used_before": "1"])

        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name,
                       Pixel.Event.autocompleteAskAIChatExperimentalExperience.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.additionalParameters?["was_used_before"], "1")
    }

    /// The AI-chat context reads settings and feature-discovery state, so it must stay unevaluated on
    /// the common (non-AI-chat) tap.
    func testClickPixelsDoesNotResolveTheAIChatContextForOtherSuggestions() {
        var didResolveContext = false
        pixels.fireClickPixels(for: .website(url: url("https://a.com")),
                               isExperimentalAIChatExperience: { didResolveContext = true; return true }(),
                               aiChatDiscoveryParameters: [:])

        XCTAssertFalse(didResolveContext)
    }

    // MARK: - Ask AI Chat (daily)

    func testAskAIChatExperimentalDailyPixel() {
        pixels.fireAskAIChatClickPixel(isExperimentalExperience: true, additionalParameters: [:])
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name,
                       Pixel.Event.autocompleteAskAIChatExperimentalExperience.name)
    }

    func testAskAIChatLegacyDailyPixel() {
        pixels.fireAskAIChatClickPixel(isExperimentalExperience: false, additionalParameters: [:])
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name,
                       Pixel.Event.autocompleteAskAIChatLegacyExperience.name)
    }
}
