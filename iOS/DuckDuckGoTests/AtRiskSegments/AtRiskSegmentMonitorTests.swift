//
//  AtRiskSegmentMonitorTests.swift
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

import BrowserServicesKit
import Core
import FeatureFlags_iOS
import Foundation
@_spi(Testing) import Persistence
import Testing
@testable import DuckDuckGo

struct AtRiskSegmentMonitorTests {

    private final class Context {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var evaluations = 0
        var result: Set<AtRiskSegment>? = []
        let store = InMemoryThrowingKeyValueStore()
        let notificationCenter = NotificationCenter()

        func makeMonitor(flagOn: Bool = true) -> AtRiskSegmentMonitor {
            AtRiskSegmentMonitor(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: flagOn ? [.atRiskSegments] : []),
                                 storage: store.throwingKeyedStoring(),
                                 matchingSegments: { self.evaluations += 1; return self.result },
                                 scheduleEvaluation: { $0() },
                                 dateProvider: { self.now },
                                 notificationCenter: notificationCenter)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("The segments are evaluated once a day", .timeLimit(.minutes(1)))
    func evaluatesOncePerDay() {
        let context = Context()
        let monitor = context.makeMonitor()

        monitor.evaluateIfNeeded()
        monitor.evaluateIfNeeded()
        #expect(context.evaluations == 1)

        context.now.addTimeInterval(24 * 60 * 60)
        monitor.evaluateIfNeeded()
        #expect(context.evaluations == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unknown result is evaluated again on the next foreground the same day", .timeLimit(.minutes(1)))
    func unknownResultRetriesSameDay() {
        let context = Context()
        let monitor = context.makeMonitor()
        context.result = nil

        monitor.evaluateIfNeeded()
        #expect(context.evaluations == 1)

        context.result = []
        monitor.evaluateIfNeeded()
        #expect(context.evaluations == 2)

        monitor.evaluateIfNeeded()
        #expect(context.evaluations == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unknown result keeps the previous evaluation day", .timeLimit(.minutes(1)))
    func unknownResultKeepsPreviousDay() throws {
        let context = Context()
        let monitor = context.makeMonitor()
        let firstDay = context.now
        monitor.evaluateIfNeeded()

        context.now.addTimeInterval(24 * 60 * 60)
        context.result = nil
        monitor.evaluateIfNeeded()

        let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys> = context.store.throwingKeyedStoring()
        #expect(try storage.value(for: \.lastEvaluationDate) == firstDay)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A received app-use ATB sets the ATB offset", .timeLimit(.minutes(1)))
    func storesAtbOffset() throws {
        let context = Context()
        let monitor = context.makeMonitor()

        context.notificationCenter.post(name: .appUseDAU, object: nil, userInfo: [StatisticsLoader.atbUserInfoKey: "v500-3"])

        let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys> = context.store.throwingKeyedStoring()
        let expected = AtRiskSegmentCalendar.atbOffset(atb: Atb(version: "v500-3", updateVersion: nil), receivedAt: context.now)
        #expect(try storage.value(for: \.atbOffset) == expected)
        withExtendedLifetime(monitor) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("Nothing is evaluated or stored while the flag is off", .timeLimit(.minutes(1)))
    func flagOffDoesNothing() throws {
        let context = Context()
        let monitor = context.makeMonitor(flagOn: false)

        monitor.evaluateIfNeeded()
        context.notificationCenter.post(name: .appUseDAU, object: nil, userInfo: [StatisticsLoader.atbUserInfoKey: "v500-3"])

        #expect(context.evaluations == 0)
        let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys> = context.store.throwingKeyedStoring()
        #expect(try storage.value(for: \.lastEvaluationDate) == nil)
        #expect(try storage.value(for: \.atbOffset) == nil)
        withExtendedLifetime(monitor) {}
    }
}
