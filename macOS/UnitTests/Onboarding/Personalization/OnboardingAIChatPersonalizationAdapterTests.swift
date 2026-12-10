//
//  OnboardingAIChatPersonalizationAdapterTests.swift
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

import NewTabPage
import Testing
@_spi(Testing) import Persistence
@testable import DuckDuckGo_Privacy_Browser

@Suite("Onboarding personalization – Duck.ai and new tab mode")
struct OnboardingAIChatPersonalizationAdapterTests {

    private let storage = MockAIChatPreferencesStorage()
    private let keyValueStore = InMemoryThrowingKeyValueStore()

    private func makeSUT() -> OnboardingAIChatPersonalizationAdapter {
        OnboardingAIChatPersonalizationAdapter(aiChatPreferencesStorage: storage, omnibarModeStore: NewTabPageOmnibarModeStore(keyValueStore: keyValueStore))
    }

    @available(macOS 13, *)
    @Test("Duck.ai on/off is stored as is", .timeLimit(.minutes(1)), arguments: [true, false])
    func duckAIIsStored(enabled: Bool) {
        let sut = makeSUT()

        sut.isDuckAIEnabled = enabled

        #expect(storage.isAIFeaturesEnabled == enabled)
        #expect(sut.isDuckAIEnabled == enabled)
    }

    @available(macOS 13, *)
    @Test("New tabs opening with AI chat stores AI mode", .timeLimit(.minutes(1)))
    func newTabWithAIChatOn() {
        let sut = makeSUT()
        storage.showShortcutOnNewTabPage = true

        sut.newTabTabToggleDefaultToAIChat = true

        #expect(NewTabPageOmnibarModeStore(keyValueStore: keyValueStore).mode == .ai)
        #expect(sut.newTabTabToggleDefaultToAIChat)
    }

    @available(macOS 13, *)
    @Test("New tabs opening with search stores search mode", .timeLimit(.minutes(1)))
    func newTabWithAIChatOff() {
        let sut = makeSUT()
        storage.showShortcutOnNewTabPage = true
        sut.newTabTabToggleDefaultToAIChat = true

        sut.newTabTabToggleDefaultToAIChat = false

        #expect(NewTabPageOmnibarModeStore(keyValueStore: keyValueStore).mode == .search)
        #expect(!sut.newTabTabToggleDefaultToAIChat)
    }

    @available(macOS 13, *)
    @Test("New tabs don't open with AI chat while Duck.ai is off", .timeLimit(.minutes(1)))
    func newTabWithAIChatNeedsDuckAI() {
        let sut = makeSUT()
        storage.showShortcutOnNewTabPage = true
        sut.newTabTabToggleDefaultToAIChat = true

        sut.isDuckAIEnabled = false

        #expect(!sut.newTabTabToggleDefaultToAIChat)
    }

    @available(macOS 13, *)
    @Test("New tabs don't open with AI chat while the New Tab Page shortcut is off", .timeLimit(.minutes(1)))
    func newTabWithAIChatNeedsShortcut() {
        let sut = makeSUT()
        storage.showShortcutOnNewTabPage = false

        sut.newTabTabToggleDefaultToAIChat = true

        #expect(!sut.newTabTabToggleDefaultToAIChat)
    }
}
