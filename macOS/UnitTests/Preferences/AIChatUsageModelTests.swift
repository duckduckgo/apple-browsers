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
@_spi(Testing) @testable import Subscription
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
        let model = AIChatUsageModel(usageProvider: provider, subscriptionManager: subscriber())

        await model.refresh()

        #expect(model.usage == usage)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A non-subscriber gets no usage and Duck.ai isn't asked", .timeLimit(.minutes(1)))
    func nonSubscriberIsNotFetched() async {
        let provider = UsageProviderMock(result: .success(usage))
        let model = AIChatUsageModel(usageProvider: provider, subscriptionManager: nonSubscriber())

        await model.refresh()

        #expect(model.usage == nil)
        #expect(provider.fetchCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subscription without a Plus or Pro tier gets no usage", .timeLimit(.minutes(1)))
    func untieredSubscriptionIsNotFetched() async {
        let provider = UsageProviderMock(result: .success(usage))
        let model = AIChatUsageModel(usageProvider: provider, subscriptionManager: subscriber(tier: nil))

        await model.refresh()

        #expect(model.usage == nil)
        #expect(provider.fetchCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("No daily or weekly window means no usage", .timeLimit(.minutes(1)))
    func noWindowsMeansNoUsage() async {
        let model = AIChatUsageModel(usageProvider: UsageProviderMock(result: .success(nil)), subscriptionManager: subscriber())

        await model.refresh()

        #expect(model.usage == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed fetch clears usage shown before", .timeLimit(.minutes(1)))
    func failedFetchClearsUsage() async {
        let provider = UsageProviderMock(result: .success(usage))
        let model = AIChatUsageModel(usageProvider: provider, subscriptionManager: subscriber())
        await model.refresh()
        #expect(model.usage == usage)

        provider.result = .failure(URLError(.notConnectedToInternet))
        await model.refresh()

        #expect(model.usage == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A cancelled refresh that finishes last keeps the newer usage", .timeLimit(.minutes(1)))
    func cancelledRefreshDoesNotOverwriteNewerUsage() async {
        let provider = SuspendedUsageProvider()
        let model = AIChatUsageModel(usageProvider: provider, subscriptionManager: subscriber())

        let older = Task { await model.refresh() }
        await provider.waitForFetches(1)
        let newer = Task { await model.refresh() }
        await provider.waitForFetches(2)
        older.cancel()

        provider.complete(fetch: 1, with: usage)
        await newer.value
        provider.complete(fetch: 0, with: nil)
        await older.value

        #expect(model.usage == usage)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Signing out clears the meters", .timeLimit(.minutes(1)))
    func signOutClearsUsage() async {
        let notificationCenter = NotificationCenter()
        let model = AIChatUsageModel(usageProvider: UsageProviderMock(result: .success(usage)), subscriptionManager: subscriber(),
                                     notificationCenter: notificationCenter)
        await model.refresh()
        #expect(model.usage == usage)

        notificationCenter.post(name: .accountDidSignOut, object: nil)
        await drainMainQueue()

        #expect(model.usage == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A refresh started before signing out doesn't show its meters", .timeLimit(.minutes(1)))
    func refreshStartedBeforeSignOutIsDropped() async {
        let notificationCenter = NotificationCenter()
        let provider = SuspendedUsageProvider()
        let model = AIChatUsageModel(usageProvider: provider, subscriptionManager: subscriber(), notificationCenter: notificationCenter)

        let refresh = Task { await model.refresh() }
        await provider.waitForFetches(1)
        notificationCenter.post(name: .accountDidSignOut, object: nil)
        await drainMainQueue()
        provider.complete(fetch: 0, with: usage)
        await refresh.value

        #expect(model.usage == nil)
    }

    private func subscriber(tier: TierName? = .plus) -> SubscriptionManagerMock {
        let manager = SubscriptionManagerMock()
        manager.resultSubscription = .success(DuckDuckGoSubscription(productId: "test", name: "test", billingPeriod: .yearly,
                                                                     startedAt: Date().addingTimeInterval(-86_400),
                                                                     expiresOrRenewsAt: Date().addingTimeInterval(86_400 * 10),
                                                                     platform: .stripe, status: .autoRenewable, activeOffers: [],
                                                                     tier: tier, availableChanges: nil, pendingPlans: nil, planCountry: nil))
        return manager
    }

    private func nonSubscriber() -> SubscriptionManagerMock {
        let manager = SubscriptionManagerMock()
        manager.resultSubscription = .failure(SubscriptionManagerError.noTokenAvailable)
        return manager
    }

    /// Sign-out is delivered on the main queue, so this returns once it has been handled.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Reset time rounds up to hours or days like Duck.ai", .timeLimit(.minutes(1)))
    func resetText() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func text(after interval: TimeInterval) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: "en_US_POSIX")
            return AIChatUsageModel.resetsInText(resetsAt: now.addingTimeInterval(interval), now: now, calendar: calendar)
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

@MainActor
private final class SuspendedUsageProvider: AIChatUsageProviding {
    private var fetches: [CheckedContinuation<AIChatUsage?, Error>] = []

    func fetchUsage() async throws -> AIChatUsage? {
        try await withCheckedThrowingContinuation { fetches.append($0) }
    }

    func waitForFetches(_ count: Int) async {
        while fetches.count < count { await Task.yield() }
    }

    func complete(fetch index: Int, with usage: AIChatUsage?) {
        fetches[index].resume(returning: usage)
    }
}
