//
//  SuggestionsReaderTests.swift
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

import BrowserServicesKit
import PrivacyConfig
import PrivacyConfigTestsUtils
import XCTest
@testable import AIChat

@MainActor
final class SuggestionsReaderTests: XCTestCase {

    func testWhenTornDownWhileTheScriptSourceIsBuiltThenTheSetupIsDropped() async throws {
        let reader = SuggestionsReader(featureFlagger: MockFeatureFlagger(), privacyConfig: MockPrivacyConfigurationManager())

        // Runs on the main actor until setup suspends to build the script source in the background
        let fetch = Task { await reader.fetchSuggestions(query: nil, maxChats: 5) }
        await Task.yield()
        reader.tearDown()

        guard case .failure(let error) = await fetch.value else {
            return XCTFail("A torn down reader must not finish setting up and fetch")
        }
        guard case .operationSuperseded = error as? SuggestionsReader.ReaderError else {
            return XCTFail("Expected the setup to be superseded, got \(error)")
        }
    }

    func testWhenReadersShareAConfigurationThenTheyShareOneUserScript() async throws {
        let privacyConfig = MockPrivacyConfigurationManager()

        let first = try await SuggestionsReader.contentScopeSource(privacyConfig: privacyConfig, isInternalUser: false)
        let second = try await SuggestionsReader.contentScopeSource(privacyConfig: privacyConfig, isInternalUser: false)

        XCTAssertTrue(first === second)
        XCTAssertTrue(ContentScopeUserScript(source: first).makeWKUserScriptSync()
                      === ContentScopeUserScript(source: second).makeWKUserScriptSync())
    }

    func testWhenThePrivacyConfigurationChangesThenTheSourceIsRebuilt() async throws {
        let config = MockPrivacyConfiguration()
        let privacyConfig = MockPrivacyConfigurationManager(privacyConfig: config)

        let first = try await SuggestionsReader.contentScopeSource(privacyConfig: privacyConfig, isInternalUser: false)
        config.identifier = "updated"
        let second = try await SuggestionsReader.contentScopeSource(privacyConfig: privacyConfig, isInternalUser: false)

        XCTAssertFalse(first === second)
    }

    func testWhenTheInternalUserStateChangesThenTheSourceIsRebuilt() async throws {
        let privacyConfig = MockPrivacyConfigurationManager()

        let first = try await SuggestionsReader.contentScopeSource(privacyConfig: privacyConfig, isInternalUser: false)
        let second = try await SuggestionsReader.contentScopeSource(privacyConfig: privacyConfig, isInternalUser: true)

        XCTAssertFalse(first === second)
    }
}
