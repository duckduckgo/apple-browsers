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
import AppStatistics
import FeatureFlags_iOS
import Foundation
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import Testing
@testable import DuckDuckGo

struct AtRiskSegmentMonitorTests {

    private final class Context {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var evaluations = 0
        var result: Set<AtRiskSegment>? = []
        let store = InMemoryThrowingKeyValueStore()
        let notificationCenter = NotificationCenter()
        let pixelFiring = PixelKitMock()
        let featureFlagger = MockFeatureFlagger()
        var onEvaluate: () -> Void = {}

        func makeMonitor(flagOn: Bool = true) -> AtRiskSegmentMonitor {
            featureFlagger.enabledFeatureFlags = flagOn ? [.atRiskSegments] : []
            return AtRiskSegmentMonitor(featureFlagger: featureFlagger,
                                        storage: store.throwingKeyedStoring(),
                                        matchingSegments: { self.evaluations += 1; self.onEvaluate(); return self.result },
                                        pixelFiring: pixelFiring,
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
        context.result = [.daily]
        let monitor = context.makeMonitor(flagOn: false)

        monitor.evaluateIfNeeded()
        context.notificationCenter.post(name: .appUseDAU, object: nil, userInfo: [StatisticsLoader.atbUserInfoKey: "v500-3"])

        #expect(context.evaluations == 0)
        let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys> = context.store.throwingKeyedStoring()
        #expect(try storage.value(for: \.lastEvaluationDate) == nil)
        #expect(try storage.value(for: \.atbOffset) == nil)
        #expect(context.pixelFiring.actualFireCalls.isEmpty)
        withExtendedLifetime(monitor) {}
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the flag off during an evaluation sends nothing", .timeLimit(.minutes(1)))
    func flagTurnedOffDuringEvaluationFiresNothing() {
        let context = Context()
        context.result = [.daily]
        context.onEvaluate = { context.featureFlagger.enabledFeatureFlags = [] }

        context.makeMonitor().evaluateIfNeeded()

        #expect(context.evaluations == 1)
        #expect(context.pixelFiring.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("No segments sends nothing", .timeLimit(.minutes(1)))
    func noSegmentsFiresNothing() {
        let context = Context()
        context.makeMonitor().evaluateIfNeeded()
        #expect(context.pixelFiring.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Segments send first entered once ever and entered once per segment", .timeLimit(.minutes(1)))
    func segmentsFireBothPixels() {
        let context = Context()
        context.result = [.weekly, .daily]
        context.makeMonitor().evaluateIfNeeded()
        let calls = context.pixelFiring.actualFireCalls
        #expect(calls.map(\.pixel.name) == ["at-risk-segments_first-entered_u", "at-risk-segments_entered", "at-risk-segments_entered"])
        #expect(calls.map { $0.pixel.parameters ?? [:] } == [["segments": "daily,weekly"], ["segment": "daily"], ["segment": "weekly"]])
        #expect(calls.map(\.frequency) == [.uniqueByName, .uniqueByNameAndParameters, .uniqueByNameAndParameters])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Entered leaves out the app version, so an app update doesn't send it again", .timeLimit(.minutes(1)))
    func enteredOmitsAppVersion() {
        let context = Context()
        context.result = [.weekly, .daily]
        context.makeMonitor().evaluateIfNeeded()
        let calls = context.pixelFiring.actualFireCalls
        #expect(calls.map(\.includeAppVersionParameter) == [true, false, false])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A segment entered on a later day is sent as entered", .timeLimit(.minutes(1)))
    func laterSegmentFiresEntered() {
        let context = Context()
        let monitor = context.makeMonitor()
        context.result = [.singleUse]
        monitor.evaluateIfNeeded()
        context.now.addTimeInterval(24 * 60 * 60)
        context.result = [.singleUse, .daily]
        monitor.evaluateIfNeeded()
        let entered = context.pixelFiring.actualFireCalls.filter { $0.pixel.name == "at-risk-segments_entered" }
        #expect(entered.map { $0.pixel.parameters?["segment"] } == ["single_use", "daily", "single_use"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unknown result sends nothing, and the same-day retry sends the segments", .timeLimit(.minutes(1)))
    func unknownResultFiresOnRetry() {
        let context = Context()
        let monitor = context.makeMonitor()
        context.result = nil
        monitor.evaluateIfNeeded()
        #expect(context.pixelFiring.actualFireCalls.isEmpty)
        context.result = [.weekly]
        monitor.evaluateIfNeeded()
        #expect(context.pixelFiring.actualFireCalls.map(\.pixel.name) == ["at-risk-segments_first-entered_u", "at-risk-segments_entered"])
    }
}
