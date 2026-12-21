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

    private var catalog: MockPasswordManagerCatalog!
    private var bitwarden: ChromeWebStoreListing!
    private var onePassword: ChromeWebStoreListing!

    override func setUp() async throws {
        try await super.setUp()
        catalog = MockPasswordManagerCatalog()
        bitwarden = try catalog.add(.bitwarden, name: "Bitwarden")
        onePassword = try catalog.add(.onePassword, name: "1Password")
    }

    override func tearDown() {
        catalog = nil
        bitwarden = nil
        onePassword = nil
        super.tearDown()
    }

    func testWhenFewerThanFourCharactersAreTyped_ThenTheCatalogIsNotQueried() {
        let matcher = PasswordManagerSuggestionMatcher {
            XCTFail("Matching should only start at four characters")
            return nil
        }

        XCTAssertNil(matcher.match(query: "1pa", in: .phrases("1password")))
        XCTAssertNil(matcher.match(query: "1 pa", in: .phrases("1password")))
    }

    func testFromFourCharactersOnward_ThenTheEntireQueryMustMatchTheNamePrefix() {
        let result = SuggestionResult.phrases("1password")

        XCTAssertEqual(matcher.match(query: "1pas", in: result), onePassword)
        XCTAssertEqual(matcher.match(query: "1 pas", in: result), onePassword)
        XCTAssertEqual(matcher.match(query: "1pass", in: result), onePassword)
        XCTAssertEqual(matcher.match(query: "1passw", in: result), onePassword)
        XCTAssertNil(matcher.match(query: "1passwz", in: result))
        XCTAssertEqual(matcher.match(query: "1password", in: result), onePassword)
        XCTAssertNil(matcher.match(query: "1password login", in: result))
    }

    func testWhenTheNameIsTypedMidText_ThenNothingMatches() {
        let result = SuggestionResult.phrases("how to use 1password", "1password")

        XCTAssertNil(matcher.match(query: "how to use 1pass", in: result))
        XCTAssertNil(matcher.match(query: "how to use 1password", in: result))
    }

    func testWhenSpacesCaseAndDiacriticsDiffer_ThenThePasswordManagerMatches() {
        XCTAssertEqual(matcher.match(query: "BÍT WARDEN", in: .phrases("Bit Warden login")), bitwarden)
    }

    func testWhenATitleNamesThePasswordManager_ThenItMatches() throws {
        let historyEntry = Suggestion.historyEntry(title: "Sign in to 1Password", url: try XCTUnwrap(URL(string: "https://example.com/signin")), score: 0)

        XCTAssertEqual(matcher.match(query: "1pass", in: topHit(historyEntry)), onePassword)
    }

    func testWhenAURLHostNamesThePasswordManager_ThenItMatches() throws {
        let bookmark = Suggestion.bookmark(title: "Sign in", url: try XCTUnwrap(URL(string: "https://my.1password.com/signin")), isFavorite: false, score: 0)

        XCTAssertEqual(matcher.match(query: "1pass", in: topHit(bookmark)), onePassword)
        XCTAssertNil(matcher.match(query: "my.1pass", in: topHit(bookmark)))
    }

    func testWhenTheNameSpansATitleAndAURLHost_ThenNothingMatches() throws {
        let bookmark = Suggestion.bookmark(title: "Bit", url: try XCTUnwrap(URL(string: "https://warden.example.com")), isFavorite: false, score: 0)

        XCTAssertNil(matcher.match(query: "bitwarden", in: topHit(bookmark)))
    }

    func testWhenOnlyTheFourthSuggestionNamesThePasswordManager_ThenNothingMatches() {
        let result = SuggestionResult.phrases("one pass", "one piece", "one punch man", "1password")

        XCTAssertNil(matcher.match(query: "1password", in: result))
    }

    func testWhenATwoWordNameIsOnlyPartlySuggested_ThenNothingMatches() throws {
        let iCloudPasswords = try catalog.add(.iCloudPasswords, name: "iCloud Passwords")

        XCTAssertNil(matcher.match(query: "icloud", in: .phrases("icloud", "icloud mail", "icloud photos")))
        XCTAssertEqual(matcher.match(query: "icloud pas", in: .phrases("icloud passwords app")), iCloudPasswords)
    }

    func testWhenTheQueryNamesTwoPasswordManagers_ThenNeitherMatches() {
        let result = SuggestionResult.phrases("1password", "bitwarden")

        XCTAssertNil(matcher.match(query: "1password vs bitwarden", in: result))
        XCTAssertNil(matcher.match(query: "bitwarden or 1password", in: result))
    }

    func testWhenTwoNamesShareAPrefix_ThenSuggestionOrderAndNamePositionBreakTies() throws {
        let other = try catalog.add(.nordPass, name: "1Passkey")

        XCTAssertEqual(matcher.match(query: "1pass", in: .phrases("1passkey", "1password")), other)
        XCTAssertEqual(matcher.match(query: "1pass", in: .phrases("1passkey vs 1password")), other)
        XCTAssertEqual(matcher.match(query: "1passw", in: .phrases("1passkey", "1password")), onePassword)
    }

    func testWhenTheNameIsFourCharacters_ThenOnlyTheFullNameMatches() throws {
        let nord = try catalog.add(.nordPass, name: "Nord")

        XCTAssertNil(matcher.match(query: "nor", in: .phrases("nord")))
        XCTAssertEqual(matcher.match(query: "nord", in: .phrases("nord")), nord)
    }

    func testWhenTheExtensionIsNotAPasswordManager_ThenNothingMatches() throws {
        try catalog.add(.darkReader, name: "Dark Reader")

        XCTAssertNil(matcher.match(query: "dark reader", in: .phrases("dark reader")))
    }

    func testWhenThereIsNoStore_ThenNothingMatches() {
        catalog = nil

        XCTAssertNil(matcher.match(query: "1pass", in: .phrases("1password")))
    }

    private func topHit(_ suggestion: Suggestion) -> SuggestionResult {
        SuggestionResult(topHits: [suggestion], duckduckgoSuggestions: [], localSuggestions: [])
    }

    private var matcher: PasswordManagerSuggestionMatcher {
        PasswordManagerSuggestionMatcher(webExtensionManager: { [catalog] in catalog })
    }
}
