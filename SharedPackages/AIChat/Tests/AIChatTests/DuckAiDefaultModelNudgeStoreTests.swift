//
//  DuckAiDefaultModelNudgeStoreTests.swift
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
import Testing
@testable import AIChat

@Suite("Default model nudge store")
final class DuckAiDefaultModelNudgeStoreTests {

    private let suiteName = "DuckAiDefaultModelNudgeStoreTests.\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suiteName)!

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func makeStore() -> DuckAiDefaultModelNudgeStore {
        DuckAiDefaultModelNudgeStore(keyValueStore: defaults)
    }

    private let mistral = "mistral-small"
    private let claude = "claude-haiku"

    @available(iOS 16, macOS 13, *)
    @Test("A fresh device is not due for any model", .timeLimit(.minutes(1)))
    func freshDeviceIsNotDue() {
        #expect(makeStore().state == DuckAiDefaultModelNudgeState())
        #expect(!makeStore().state.isDue(for: mistral))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The first nudge is due when the model of one sent chat is picked again", .timeLimit(.minutes(1)))
    func firstNudgeAfterOneChat() {
        let store = makeStore()
        store.recordSentChat(nonDefaultModelId: mistral)

        #expect(store.state.isDue(for: mistral))
        #expect(!store.state.isDue(for: claude))
        #expect(!store.state.isDue(for: nil))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Another model or the default model restarts the streak", .timeLimit(.minutes(1)))
    func streakRestarts() {
        let store = makeStore()
        store.recordSentChat(nonDefaultModelId: mistral)
        store.recordSentChat(nonDefaultModelId: nil)
        #expect(!store.state.isDue(for: mistral))

        store.recordSentChat(nonDefaultModelId: mistral)
        store.recordSentChat(nonDefaultModelId: claude)
        #expect(!store.state.isDue(for: mistral))
        #expect(store.state.isDue(for: claude))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Once shown, the nudge comes back after two more chats on the same model", .timeLimit(.minutes(1)))
    func recurringNudgeAfterTwoChats() {
        let store = makeStore()
        store.recordSentChat(nonDefaultModelId: mistral)
        store.recordNudgeShown()
        #expect(!store.state.isDue(for: mistral))

        store.recordSentChat(nonDefaultModelId: mistral)
        #expect(!store.state.isDue(for: mistral))

        store.recordSentChat(nonDefaultModelId: mistral)
        #expect(store.state.isDue(for: mistral))
    }

    @available(iOS 16, macOS 13, *)
    @Test("One close keeps the nudge coming, a second retires it", .timeLimit(.minutes(1)))
    func twoDismissalsRetire() {
        let store = makeStore()
        store.recordSentChat(nonDefaultModelId: mistral)
        store.recordNudgeShown()
        store.recordDismissal()
        store.recordSentChat(nonDefaultModelId: mistral)
        store.recordSentChat(nonDefaultModelId: mistral)
        #expect(store.state.isDue(for: mistral))

        store.recordDismissal()
        #expect(store.state.isRetired)
        #expect(!store.state.isDue(for: mistral))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Following the Settings link retires the nudge", .timeLimit(.minutes(1)))
    func settingsRetires() {
        let store = makeStore()
        store.recordSentChat(nonDefaultModelId: mistral)
        store.recordSettingsOpened()

        #expect(store.state.isRetired)
        #expect(!store.state.isDue(for: mistral))
    }

    @available(iOS 16, macOS 13, *)
    @Test("State survives a new store on the same defaults", .timeLimit(.minutes(1)))
    func persistsAcrossInstances() {
        makeStore().recordSentChat(nonDefaultModelId: mistral)
        makeStore().recordSentChat(nonDefaultModelId: mistral)
        makeStore().recordDismissal()

        #expect(makeStore().state == DuckAiDefaultModelNudgeState(streakModelId: mistral, streakChats: 2, dismissals: 1))
    }
}

@Suite("Open settings params")
struct AIChatOpenSettingsParamsTests {

    @available(iOS 16, macOS 13, *)
    @Test("Default model picker encodes to the payload web expects", .timeLimit(.minutes(1)))
    func defaultModelPickerPayload() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(data: try encoder.encode(AIChatOpenSettingsParams.defaultModelPicker), encoding: .utf8)

        #expect(json == #"{"action":"openDefaultModelPicker","section":"chats"}"#)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Shared links encodes to the payload web expects", .timeLimit(.minutes(1)))
    func sharedLinksPayload() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(data: try encoder.encode(AIChatOpenSettingsParams.sharedLinks), encoding: .utf8)

        #expect(json == #"{"action":"openSharedLinks","section":"chats"}"#)
    }
}
