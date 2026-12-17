//
//  AIChatSuggestionsReaderTests.swift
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

import AIChat
import PrivacyConfigTestsUtils
import Testing
@testable import DuckDuckGo

@MainActor
@Suite("AIChatSuggestionsReader waits until the app is active")
struct AIChatSuggestionsReaderTests {

    @available(iOS 16, macOS 13, *)
    @Test("Doesn't read until the wait returns", .timeLimit(.minutes(1)))
    func readsOnlyAfterWait() async {
        let reader = CountingSuggestionsReader()
        let gate = Gate()
        let sut = makeSUT(reader: reader, gate: gate)

        let fetch = Task { await sut.fetchSuggestions(query: nil, maxChats: 5) }
        await gate.waitUntilEntered()
        #expect(reader.fetchCount == 0)

        gate.open()
        let result = await fetch.value
        #expect(reader.fetchCount == 1)
        #expect(result.recent == [CountingSuggestionsReader.chat])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A fetch cancelled while waiting never reads", .timeLimit(.minutes(1)))
    func cancelledWhileWaitingDoesNotRead() async {
        let reader = CountingSuggestionsReader()
        let gate = Gate()
        let sut = makeSUT(reader: reader, gate: gate)

        let fetch = Task { await sut.fetchSuggestions(query: nil, maxChats: 5) }
        await gate.waitUntilEntered()
        fetch.cancel()
        gate.open()

        let result = await fetch.value
        #expect(reader.fetchCount == 0)
        #expect(result.recent.isEmpty)
    }

    private func makeSUT(reader: CountingSuggestionsReader, gate: Gate) -> AIChatSuggestionsReader {
        AIChatSuggestionsReader(suggestionsReader: reader,
                                historySettings: AIChatHistorySettings(privacyConfig: MockPrivacyConfigurationManager()),
                                waitUntilActive: { await gate.enter() })
    }
}

/// Stands in for "wait until the app is active": holds callers until `open()`.
@MainActor
private final class Gate {
    private var waiter: CheckedContinuation<Void, Never>?
    private var entered: CheckedContinuation<Void, Never>?
    private var hasEntered = false

    func enter() async {
        hasEntered = true
        entered?.resume()
        entered = nil
        await withCheckedContinuation { waiter = $0 }
    }

    /// Resumes on cancellation too, so a fetch that skips the wait fails at the time limit instead of hanging the run.
    func waitUntilEntered() async {
        guard !hasEntered else { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { entered = $0 }
        } onCancel: {
            Task { @MainActor in
                self.entered?.resume()
                self.entered = nil
            }
        }
    }

    func open() {
        waiter?.resume()
        waiter = nil
    }
}

@MainActor
private final class CountingSuggestionsReader: SuggestionsReading {
    static let chat = AIChatSuggestion(id: "1", title: "Chat", isPinned: false, chatId: "c1")
    private(set) var fetchCount = 0

    func fetchSuggestions(query: String?, maxChats: Int) async -> Result<(pinned: [AIChatSuggestion], recent: [AIChatSuggestion]), Error> {
        fetchCount += 1
        return .success((pinned: [], recent: [Self.chat]))
    }

    func tearDown() {}
}
