//
//  OnboardingPersonalizationSERPSettingsTests.swift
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

import Testing
@_spi(Testing) import Persistence
import SERPSettings
@testable import DuckDuckGo_Privacy_Browser

@Suite("Onboarding personalization – SERP settings")
struct OnboardingPersonalizationSERPSettingsTests {

    private func makeSUT() -> SERPSettingsProvider {
        SERPSettingsProvider(aiStorage: MockAIChatPreferencesStorage(),
                             keyValueStore: InMemoryThrowingKeyValueStore(),
                             eventMapper: nil)
    }

    @available(macOS 13, *)
    @Test("Search Assist is on when nothing is stored", .timeLimit(.minutes(1)))
    func searchAssistDefaultsToOn() {
        let sut = makeSUT()

        #expect(sut.isSearchAssistEnabled)
    }

    @available(macOS 13, *)
    @Test("Turning Search Assist off stores Never", .timeLimit(.minutes(1)))
    func turningSearchAssistOffStoresNever() {
        let sut = makeSUT()

        sut.isSearchAssistEnabled = false

        #expect(sut.searchAssistFrequency == .never)
        #expect(!sut.isSearchAssistEnabled)
    }

    @available(macOS 13, *)
    @Test("Turning Search Assist back on stores the default frequency", .timeLimit(.minutes(1)))
    func turningSearchAssistOnStoresDefault() {
        let sut = makeSUT()
        sut.searchAssistFrequency = .never

        sut.isSearchAssistEnabled = true

        #expect(sut.searchAssistFrequency == .sometimes)
    }

    @available(macOS 13, *)
    @Test("Hiding AI-generated images is stored as is", .timeLimit(.minutes(1)), arguments: [true, false])
    func hidingAIImagesIsStored(hidden: Bool) {
        let sut = makeSUT()

        sut.areAIGeneratedImagesHidden = hidden

        #expect(sut.hideAIGeneratedImages == hidden)
        #expect(sut.areAIGeneratedImagesHidden == hidden)
    }
}
