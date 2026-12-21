//
//  AIChatUsageModelTests.swift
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
import Foundation
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("AI Features usage")
final class AIChatUsageModelTests {

    private let usage = AIChatUsage(daily: .init(percentUsed: 0, resetsAt: Date(timeIntervalSince1970: 1_000)),
                                    weekly: .init(percentUsed: 6, resetsAt: Date(timeIntervalSince1970: 2_000)))

    @available(iOS 16, macOS 13, *)
    @Test("A subscriber gets the meters from Duck.ai", .timeLimit(.minutes(1)))
    func subscriberGetsMeters() async {
        let provider = UsageProviderMock(result: .success(usage))
        let model = AIChatUsageModel(usageProvider: provider, isSubscriber: { true })

        await model.refresh()

        #expect(model.usage == usage)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A non-subscriber gets no usage and Duck.ai isn't asked", .timeLimit(.minutes(1)))
    func nonSubscriberIsNotFetched() async {
        let provider = UsageProviderMock(result: .success(usage))
        let model = AIChatUsageModel(usageProvider: provider, isSubscriber: { false })

        await model.refresh()

        #expect(model.usage == nil)
        #expect(provider.fetchCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("No daily or weekly window means no usage", .timeLimit(.minutes(1)))
    func noWindowsMeansNoUsage() async {
        let model = AIChatUsageModel(usageProvider: UsageProviderMock(result: .success(nil)), isSubscriber: { true })

        await model.refresh()

        #expect(model.usage == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed fetch clears usage shown before", .timeLimit(.minutes(1)))
    func failedFetchClearsUsage() async {
        let provider = UsageProviderMock(result: .success(usage))
        let model = AIChatUsageModel(usageProvider: provider, isSubscriber: { true })
        await model.refresh()
        #expect(model.usage == usage)

        provider.result = .failure(URLError(.notConnectedToInternet))
        await model.refresh()

        #expect(model.usage == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Reset time rounds up to hours or days like Duck.ai", .timeLimit(.minutes(1)))
    func resetText() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func text(after interval: TimeInterval) -> String {
            AIChatUsageModel.resetsInText(resetsAt: now.addingTimeInterval(interval), now: now)
        }

        #expect(text(after: 14.5 * 3600) == "Resets in 15h")
        #expect(text(after: 2.2 * 24 * 3600) == "Resets in 3d")
        #expect(text(after: -60) == "Resets in 0h")
        #expect(text(after: 30 * 60) == "Resets in 1h")
    }
}

@MainActor
private final class UsageProviderMock: AIChatUsageProviding {
    var result: Result<AIChatUsage?, Error>
    private(set) var fetchCount = 0

    init(result: Result<AIChatUsage?, Error>) {
        self.result = result
    }

    func fetchUsage() async throws -> AIChatUsage? {
        fetchCount += 1
        return try result.get()
    }
}
