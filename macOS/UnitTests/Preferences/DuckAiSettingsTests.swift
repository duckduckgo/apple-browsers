//
//  DuckAiSettingsTests.swift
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

import AIChat
@_spi(Testing) import SharedTestUtilities
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Duck.ai settings in AI Features")
final class DuckAiSettingsTests {

    private let storage: DuckAiNativeStorageHandling = try! DuckAiNativeStorageHandler(.memory())
    private let historyCleaner = MockAIChatHistoryCleaner()
    private var alertAnswers: [Bool] = []
    private var alertCount = 0

    private func makeModel(storage: DuckAiNativeStorageHandling?) -> DuckAiSettingsModel {
        let model = DuckAiSettingsModel(store: DuckAiSettingsStore(storage: storage),
                                        historyCleaner: historyCleaner,
                                        confirmDisableChatHistory: { [unowned self] in
            alertCount += 1
            return alertAnswers.removeFirst()
        })
        model.reload()
        return model
    }

    @available(iOS 16, macOS 13, *)
    @Test("Absent settings show Duck.ai's defaults and are not written", .timeLimit(.minutes(1)))
    func absentSettingsShowDefaults() throws {
        let model = makeModel(storage: storage)

        #expect(model.isAvailable)
        #expect(model.isFollowUpSuggestionsOn)
        #expect(model.isChatHistoryOn)
        #expect(!model.isApproximateLocationOn)
        #expect(try storage.getAllEntries().isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Stored JSON values are shown, and null or unreadable ones fall back to the default", .timeLimit(.minutes(1)))
    func storedValuesAreShown() throws {
        try storage.putEntry(key: "duckaiReplySuggestionsEnabled", value: "false")
        try storage.putEntry(key: "isRecentChatsOn", value: "not json")
        try storage.putEntry(key: "duckaiApproxLocationPermitted", value: "null")

        let model = makeModel(storage: storage)

        #expect(!model.isFollowUpSuggestionsOn)
        #expect(model.isChatHistoryOn)
        #expect(!model.isApproximateLocationOn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A change made in Duck.ai shows the next time the page appears", .timeLimit(.minutes(1)))
    func reloadPicksUpDuckAiChanges() throws {
        let model = makeModel(storage: storage)
        try storage.putEntry(key: "duckaiApproxLocationPermitted", value: "true")

        model.reload()

        #expect(model.isApproximateLocationOn)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Changing a row writes only that setting, JSON-encoded", .timeLimit(.minutes(1)))
    func changesAreWrittenAsJSON() throws {
        let model = makeModel(storage: storage)

        model.setFollowUpSuggestionsOn(false)
        model.setApproximateLocationOn(true)

        #expect(!model.isFollowUpSuggestionsOn)
        #expect(model.isApproximateLocationOn)
        #expect(try storage.getAllEntries() as? [String: String] == [
            "duckaiReplySuggestionsEnabled": "false",
            "duckaiApproxLocationPermitted": "true"
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without native storage the rows are hidden", .timeLimit(.minutes(1)))
    func unavailableStorageHidesRows() {
        let model = makeModel(storage: nil)

        #expect(!model.isAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Cancelling the Chat History alert keeps it on and deletes nothing", .timeLimit(.minutes(1)))
    func cancellingChatHistoryAlertKeepsItOn() async throws {
        let model = makeModel(storage: storage)
        alertAnswers = [false]

        await model.setChatHistoryOn(false)

        #expect(alertCount == 1)
        #expect(model.isChatHistoryOn)
        #expect(try storage.getEntry(key: "isRecentChatsOn") == nil)
        #expect(!historyCleaner.didCleanAIChatHistory)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Disabling Chat History turns it off and deletes all chats", .timeLimit(.minutes(1)))
    func disablingChatHistoryDeletesChats() async throws {
        let model = makeModel(storage: storage)
        alertAnswers = [true]

        await model.setChatHistoryOn(false)

        #expect(!model.isChatHistoryOn)
        #expect(try storage.getEntry(key: "isRecentChatsOn") as? String == #""0""#)
        #expect(historyCleaner.didCleanAIChatHistory)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning Chat History back on needs no alert", .timeLimit(.minutes(1)))
    func enablingChatHistoryNeedsNoAlert() async throws {
        try storage.putEntry(key: "isRecentChatsOn", value: #""0""#)
        let model = makeModel(storage: storage)
        #expect(!model.isChatHistoryOn)

        await model.setChatHistoryOn(true)

        #expect(alertCount == 0)
        #expect(model.isChatHistoryOn)
        #expect(try storage.getEntry(key: "isRecentChatsOn") as? String == #""1""#)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Import Chats shows while Chat History is on and hides when it is off", .timeLimit(.minutes(1)))
    func importChatsFollowsChatHistory() async throws {
        let model = makeModel(storage: storage)
        #expect(model.showsImportChats)

        alertAnswers = [true]
        await model.setChatHistoryOn(false)
        #expect(!model.showsImportChats)

        await model.setChatHistoryOn(true)
        #expect(model.showsImportChats)
    }
}
