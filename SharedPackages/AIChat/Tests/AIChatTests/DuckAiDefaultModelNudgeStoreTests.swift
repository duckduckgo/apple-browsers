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

    @available(iOS 16, macOS 13, *)
    @Test("A fresh device is not due", .timeLimit(.minutes(1)))
    func freshDeviceIsNotDue() {
        #expect(makeStore().state == DuckAiDefaultModelNudgeState(nonDefaultPicks: 0, shown: false))
        #expect(!makeStore().state.isDue)
    }

    @available(iOS 16, macOS 13, *)
    @Test("One non-default pick is not enough", .timeLimit(.minutes(1)))
    func notDueAfterOnePick() {
        let store = makeStore()
        store.recordNonDefaultPick()

        #expect(!store.state.isDue)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Due after the second non-default pick", .timeLimit(.minutes(1)))
    func dueAfterTwoPicks() {
        let store = makeStore()
        store.recordNonDefaultPick()
        store.recordNonDefaultPick()

        #expect(store.state.isDue)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Never due again once shown, however many picks follow", .timeLimit(.minutes(1)))
    func notDueOnceShown() {
        let store = makeStore()
        store.recordNonDefaultPick()
        store.recordNonDefaultPick()
        store.markShown()
        store.recordNonDefaultPick()
        store.recordNonDefaultPick()

        #expect(store.state.shown)
        #expect(!store.state.isDue)
    }

    @available(iOS 16, macOS 13, *)
    @Test("State survives a new store on the same defaults", .timeLimit(.minutes(1)))
    func persistsAcrossInstances() {
        makeStore().recordNonDefaultPick()
        makeStore().recordNonDefaultPick()
        #expect(makeStore().state.isDue)

        makeStore().markShown()
        #expect(makeStore().state == DuckAiDefaultModelNudgeState(nonDefaultPicks: 2, shown: true))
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
}
