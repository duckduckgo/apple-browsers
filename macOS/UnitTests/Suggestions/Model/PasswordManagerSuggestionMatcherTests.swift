//
//  PasswordManagerSuggestionMatcherTests.swift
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
import WebExtensions
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@available(macOS 15.4, *)
@MainActor
final class PasswordManagerSuggestionMatcherTests: XCTestCase {

    private var catalog: MockPasswordManagerCatalog?
    private var bitwarden: ChromeWebStoreListing!
    private var onePassword: ChromeWebStoreListing!

    override func setUp() async throws {
        try await super.setUp()
        let catalog = MockPasswordManagerCatalog()
        bitwarden = try catalog.add(.bitwarden, name: "Bitwarden")
        onePassword = try catalog.add(.onePassword, name: "1Password")
        self.catalog = catalog
    }

    override func tearDown() {
        catalog = nil
        bitwarden = nil
        onePassword = nil
        super.tearDown()
    }

    func testWhenFourCharactersOfTheNameAreTyped_ThenNothingMatches() {
        XCTAssertNil(makeMatcher().match(query: "1pas", in: phrases("1password")))
    }

    func testWhenFiveCharactersOfTheNameAreTyped_ThenThePasswordManagerMatches() {
        XCTAssertEqual(makeMatcher().match(query: "1pass", in: phrases("1password")), onePassword)
    }

    func testWhenTheNameIsTypedMidText_ThenThePasswordManagerMatches() {
        XCTAssertEqual(makeMatcher().match(query: "how to use 1pass", in: phrases("how to use 1password")), onePassword)
    }

    func testWhenSpacesCaseAndDiacriticsDiffer_ThenThePasswordManagerMatches() {
        XCTAssertEqual(makeMatcher().match(query: "BÍT WARDEN", in: phrases("Bit Warden login")), bitwarden)
    }

    func testWhenATitleNamesThePasswordManager_ThenItMatches() throws {
        let historyEntry = Suggestion.historyEntry(title: "Sign in to 1Password", url: try XCTUnwrap(URL(string: "https://example.com/signin")), score: 0)
        let result = SuggestionResult(topHits: [historyEntry], duckduckgoSuggestions: [], localSuggestions: [])

        XCTAssertEqual(makeMatcher().match(query: "1pass", in: result), onePassword)
    }

    func testWhenAURLHostNamesThePasswordManager_ThenItMatches() throws {
        let bookmark = Suggestion.bookmark(title: "Sign in", url: try XCTUnwrap(URL(string: "https://my.1password.com/signin")), isFavorite: false, score: 0)
        let result = SuggestionResult(topHits: [bookmark], duckduckgoSuggestions: [], localSuggestions: [])

        XCTAssertEqual(makeMatcher().match(query: "my.1pass", in: result), onePassword)
    }

    func testWhenTheNameSpansATitleAndAURLHost_ThenNothingMatches() throws {
        let bookmark = Suggestion.bookmark(title: "Bit", url: try XCTUnwrap(URL(string: "https://warden.example.com")), isFavorite: false, score: 0)
        let result = SuggestionResult(topHits: [bookmark], duckduckgoSuggestions: [], localSuggestions: [])

        XCTAssertNil(makeMatcher().match(query: "bitwarden", in: result))
    }

    func testWhenOnlyTheFourthSuggestionNamesThePasswordManager_ThenNothingMatches() {
        let result = phrases("one pass", "one piece", "one punch man", "1password")

        XCTAssertNil(makeMatcher().match(query: "1password", in: result))
    }

    func testWhenATwoWordNameIsOnlyPartlySuggested_ThenNothingMatches() throws {
        let catalog = MockPasswordManagerCatalog()
        let iCloudPasswords = try catalog.add(.iCloudPasswords, name: "iCloud Passwords")
        self.catalog = catalog
        let matcher = makeMatcher()

        XCTAssertNil(matcher.match(query: "icloud", in: phrases("icloud", "icloud mail", "icloud photos")))
        XCTAssertEqual(matcher.match(query: "icloud pas", in: phrases("icloud passwords app")), iCloudPasswords)
    }

    func testWhenASuggestionNamesTwoPasswordManagers_ThenTheOneNamedFirstMatches() {
        XCTAssertEqual(makeMatcher().match(query: "1password vs bitwarden", in: phrases("1password vs bitwarden")), onePassword)
    }

    func testWhenTwoSuggestionsNameDifferentPasswordManagers_ThenTheEarlierSuggestionWins() {
        XCTAssertEqual(makeMatcher().match(query: "bitwarden or 1password", in: phrases("1password", "bitwarden")), onePassword)
    }

    func testWhenTheNameIsShorterThanFiveCharacters_ThenTheWholeNameMustBeTyped() throws {
        let catalog = MockPasswordManagerCatalog()
        let nord = try catalog.add(.nordPass, name: "Nord")
        self.catalog = catalog
        let matcher = makeMatcher()

        XCTAssertNil(matcher.match(query: "nor", in: phrases("nord")))
        XCTAssertEqual(matcher.match(query: "nord", in: phrases("nord")), nord)
    }

    func testWhenTheExtensionIsNotAPasswordManager_ThenNothingMatches() throws {
        try catalog?.add(.darkReader, name: "Dark Reader")

        XCTAssertNil(makeMatcher().match(query: "dark reader", in: phrases("dark reader")))
    }

    func testWhenThereIsNoStore_ThenNothingMatches() {
        catalog = nil

        XCTAssertNil(makeMatcher().match(query: "1pass", in: phrases("1password")))
    }

    private func phrases(_ phrases: String...) -> SuggestionResult {
        SuggestionResult(topHits: [], duckduckgoSuggestions: phrases.map { .phrase(phrase: $0) }, localSuggestions: [])
    }

    private func makeMatcher() -> PasswordManagerSuggestionMatcher {
        PasswordManagerSuggestionMatcher(webExtensionManager: { [weak self] in self?.catalog })
    }
}
