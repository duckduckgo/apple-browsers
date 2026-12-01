//
//  UsageDayStoreTests.swift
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

import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class UsageDayStoreTests: XCTestCase {
    private var directory: URL!
    private let start = Date(timeIntervalSince1970: 1_795_582_800)
    private var discards = 0

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func store() -> UsageDayStore {
        UsageDayStore(directory: directory) { self.discards += 1 }
    }

    private func day(_ offset: Int) -> Date {
        UsageTimeTracker.calendar.date(byAdding: .day, value: offset, to: start)!
    }

    func testRestorePreservesFirstSignalAndMergesUsageObservedWhileUnavailable() throws {
        do {
            let first = store()
            try first.restore()
            first.add([.init(start: start, open: 300, active: 20)])
            try first.checkpoint(at: start)
            XCTAssertThrowsError(try store().restore())
        }
        let second = store()
        second.add([.init(start: start.addingTimeInterval(3600), open: 100, active: 5)])
        try second.restore()
        XCTAssertEqual(second.days[start], UsageDayRecord(firstSignal: start, open: 400, active: 25))
        XCTAssertEqual(discards, 0)
    }

    func testCorruptStoreIsDiscardedOnceAndNewUsagePersists() throws {
        do {
            let first = store()
            try first.restore()
            try first.checkpoint(at: start)
        }
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try Data([0xff]).write(to: file)
        do {
            let reset = store()
            try reset.restore()
            XCTAssertEqual(discards, 1)
            reset.add([.init(start: start, open: 10, active: 5)])
            try reset.checkpoint(at: start)
        }
        let recovered = store()
        try recovered.restore()
        XCTAssertEqual(recovered.days[start]?.open, 10)
        XCTAssertEqual(discards, 1)
    }

    func testFailedFinalizationLeavesPendingUsageUntilCutoff() throws {
        let item = store()
        try item.restore()
        item.add([.init(start: start, open: 90_000, active: 87_000)])
        try FileManager.default.removeItem(at: directory)
        let daySeven = start.addingTimeInterval(7 * 86_400)
        XCTAssertThrowsError(try item.checkpoint(at: daySeven) { record in
            record.reportIfEligible(asOf: daySeven)
        })
        XCTAssertNil(item.days[start]?.delivery)
        XCTAssertEqual(item.days[start]?.active, 86_400)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try item.checkpoint(at: daySeven.addingTimeInterval(86_400))
        XCTAssertTrue(item.days.isEmpty)
        XCTAssertEqual(discards, 0)
    }

    func testCapCreditsChronologicalPartitionIncludingMediaAfterDelayedRestore() throws {
        do {
            let initial = store()
            try initial.restore()
            initial.add([.init(start: start, open: 86_350, active: 0)])
            try initial.checkpoint(at: start)
        }
        let recovered = store()
        recovered.add([.init(start: start, open: 40, active: 0, passiveMedia: 40),
                       .init(start: start, open: 100, active: 100, activeMedia: 100)])
        try recovered.restore()
        let record = try XCTUnwrap(recovered.days[start])
        XCTAssertEqual(record.open, 86_400)
        XCTAssertEqual(record.active, 10)
        XCTAssertEqual(record.breakdown?.activeMedia, 10)
        XCTAssertEqual(record.breakdown?.passiveMedia, 40)
    }

    func testRelaunchPreservesSegmentsAndSearchRemovesOnlyItsOwnSegmentFromTheReport() throws {
        do {
            let first = store()
            try first.restore()
            first.add([.init(start: start, open: 60, active: 60, activeMedia: 60, startsSegment: true, activities: [.media])])
            try first.checkpoint(at: start)
        }
        let second = store()
        let later = start.addingTimeInterval(3600)
        second.add([.init(start: later, open: 0, active: 0, startsSegment: true, activities: [.address])])
        try second.restore()
        second.add([.init(start: later, open: 0, active: 0, activities: [.search])])
        let tomorrow = start.addingTimeInterval(86_400)
        let reports = try second.checkpoint(at: tomorrow) { $0.reportIfEligible(asOf: tomorrow) }
        XCTAssertEqual(reports.first?.payload.fields["no_search_segments"], .array([.array([.string("media")])]))
        XCTAssertEqual(reports.first?.payload.fields["exact_minutes"]?["media_interacting"], .int(1))
    }

    func testLegacyFinalizationStaysImmutableAndPendingDaysHaveIncompleteBreakdowns() throws {
        let yesterday = start.addingTimeInterval(-86_400)
        let originalPayload: [String: Any] = ["usage_date": "2026-11-24", "days_ago": 1, "open": "(0,30)", "active": "0"]
        let originalDelivery: [String: Any] = ["finalizedAt": start.timeIntervalSinceReferenceDate, "payload": originalPayload]
        let legacy: [[String: Any]] = [
            ["firstSignal": yesterday.timeIntervalSinceReferenceDate, "open": 10, "active": 0, "delivery": originalDelivery],
            ["firstSignal": start.timeIntervalSinceReferenceDate, "open": 300, "active": 120]
        ]
        let encoded = try JSONSerialization.data(withJSONObject: legacy)
        let outer = try PropertyListSerialization.data(fromPropertyList: ["days.v1": encoded], format: .binary, options: 0)
        try outer.write(to: directory.appendingPathComponent("UsageTimeKeyValueStore"))
        let tomorrow = start.addingTimeInterval(86_400)
        do {
            let migrated = store()
            try migrated.restore()
            migrated.add([.init(start: start, open: 60, active: 0, passiveMedia: 60)])
            let deliveries = try migrated.checkpoint(at: tomorrow) { $0.reportIfEligible(asOf: tomorrow) }
            XCTAssertEqual(deliveries.count, 1)
            let payload = try XCTUnwrap(deliveries.first?.payload)
            XCTAssertEqual(payload.fields["exact_minutes"]?.objectValue, ["total": 6, "interacting": 2])
            XCTAssertEqual(payload.fields["incomplete_measurement"], true)
            XCTAssertNil(payload.fields["media_non_interacting"])
            XCTAssertNil(payload.fields["idle"])
            XCTAssertNil(payload.fields["no_search_segments"])
        }
        let reopened = store()
        try reopened.restore()
        let old = try XCTUnwrap(reopened.days[yesterday]?.delivery)
        XCTAssertEqual(old.finalizedAt, start)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old.payload))
        XCTAssertEqual(json as? NSDictionary, originalPayload as NSDictionary)
        let repeated = try reopened.checkpoint(at: tomorrow) { $0.reportIfEligible(asOf: tomorrow) }
        XCTAssertTrue(repeated.isEmpty)
        XCTAssertEqual(discards, 0)
    }

    func testRestoredDeliveryRemainsImmutable() throws {
        let tomorrow = start.addingTimeInterval(86_400)
        let delivery = UsageDayRecord.Delivery(finalizedAt: tomorrow, payload: DailyUsagePayload(record: .init(firstSignal: start, open: 300, active: 20)))
        do {
            let first = store()
            try first.restore()
            first.add([.init(start: start, open: 300, active: 20)])
            try first.checkpoint(at: tomorrow) { _ in delivery }
        }
        let reopened = store()
        try reopened.restore()
        reopened.add([.init(start: start, open: 20, active: 10)])
        try reopened.checkpoint(at: tomorrow) { _ in
            XCTFail("Already finalized")
            return nil
        }
        XCTAssertEqual(reopened.days[start], UsageDayRecord(firstSignal: start, open: 300, active: 20, delivery: delivery))
    }

    func testMigrationKeepsKnownMediaWithoutClaimingCoverageOfPassiveSegments() throws {
        let record: [String: Any] = [
            "firstSignal": start.timeIntervalSinceReferenceDate, "open": 300, "active": 100,
            "breakdown": ["activeMedia": 20, "passiveMedia": 140, "segments": [["media"]]] as [String: Any]
        ]
        let data = try JSONSerialization.data(withJSONObject: [record])
        let file = try PropertyListSerialization.data(fromPropertyList: ["days.v1": data], format: .binary, options: 0)
        try file.write(to: directory.appendingPathComponent("UsageTimeKeyValueStore"))
        let recovered = store()
        try recovered.restore()
        let mixed = try XCTUnwrap(recovered.days[start])
        XCTAssertEqual(mixed.headlineActiveSeconds, 240)
        XCTAssertNil(mixed.breakdown?.hasCompleteSegmentCoverage)
        let payload = DailyUsagePayload(record: mixed)
        XCTAssertEqual(payload.fields["exact_minutes"]?["active"], 4)
        XCTAssertNil(payload.fields["no_search_activities"])
    }

    func testWindowHistorySurvivesPruningAndCatchUpUsesEachReportsOwnDay() throws {
        // Day zero is Wednesday. The last day in the prior week has playback without input.
        do {
            let initial = store()
            try initial.restore()
            initial.add([.init(start: day(-7), open: 120, active: 30),
                         .init(start: day(-1), open: 90, active: 0, passiveMedia: 90)])
            try initial.checkpoint(at: day(6))
            XCTAssertNil(initial.days[day(-7)])
        }
        let recovered = store()
        try recovered.restore()
        recovered.add([.init(start: day(0), open: 60, active: 60), .init(start: day(1), open: 60, active: 60)])
        let wednesday = try XCTUnwrap(recovered.days[day(0)])
        let thursday = try XCTUnwrap(recovered.days[day(1)])
        let wednesdayReport = recovered.windowReport(for: wednesday, installDay: day(-30))
        XCTAssertTrue(wednesdayReport.countAsWAU)
        XCTAssertEqual(wednesdayReport.totals["week_active"], .init(seconds: 120, activeDays: 2))
        XCTAssertFalse(recovered.windowReport(for: thursday, installDay: day(-30)).countAsWAU)
        let deliveries = try recovered.checkpoint(at: day(7)) { record in
            record.reportIfEligible(asOf: self.day(7), windows: recovered.windowReport(for: record, installDay: self.day(-30)))
        }
        XCTAssertEqual(deliveries.count, 2)
        let first = deliveries.first { $0.payload.fields["day"] == "2026-11-25" }
        XCTAssertEqual(first?.payload.fields["week_active_days"], 2)
        XCTAssertEqual(first?.payload.fields["exact_minutes"]?["week_active"], 2)
    }

    func testClockRollbackResumesAccrualWithoutReportingAPreviouslyCompactedDayAgain() throws {
        do {
            let initial = store()
            try initial.restore()
            initial.add([.init(start: day(0), open: 60, active: 60)])
            try initial.checkpoint(at: day(1)) { $0.reportIfEligible(asOf: self.day(1)) }
            initial.add([.init(start: day(60), open: 1, active: 0)])
            try initial.checkpoint(at: day(60))
        }
        let recovered = store()
        try recovered.restore()
        XCTAssertTrue(recovered.add([.init(start: day(0), open: 30, active: 30)]))
        let corrected = try XCTUnwrap(recovered.days[day(0)])
        XCTAssertEqual(corrected.active, 30)
        XCTAssertEqual(UsageDayActivity(corrected).seconds, 90)
        let repeated = try recovered.checkpoint(at: day(1)) { $0.reportIfEligible(asOf: self.day(1)) }
        XCTAssertTrue(repeated.isEmpty)
        recovered.add([.init(start: day(1), open: 90, active: 45)])
        let legitimate = try recovered.checkpoint(at: day(2)) { $0.reportIfEligible(asOf: self.day(2)) }
        XCTAssertEqual(legitimate.map { $0.payload.fields["day"] }, ["2026-11-26"])
        XCTAssertNil(recovered.days[day(60)])
    }

    func testRollbackBeyondSummaryHorizonStartsFreshCoverageAndPersistsNewUsage() throws {
        do {
            let initial = store()
            try initial.restore()
            initial.add([.init(start: day(90), open: 30, active: 30)])
            try initial.checkpoint(at: day(90))
        }
        do {
            let corrected = store()
            corrected.add([.init(start: start, open: 90, active: 30)])
            try corrected.restore()
            try corrected.checkpoint(at: start)
        }
        let reopened = store()
        try reopened.restore()
        XCTAssertEqual(reopened.days[start]?.active, 30)
        XCTAssertNil(reopened.days[day(90)])
        let projected = UsageDayRecord(firstSignal: day(7), open: 60, active: 30)
        let resumed = reopened.windowReport(for: projected, installDay: day(-100))
        XCTAssertTrue(resumed.countAsWAU)
        XCTAssertEqual(resumed.totals["week_active"], .init(seconds: 30, activeDays: 1))
    }

    func testPreviewUsesProjectedPreviousDayAtWeekRolloverWithoutChangingTheStore() throws {
        let item = store()
        try item.restore()
        item.add([.init(start: day(-7), open: 5, active: 0)])
        let newDay = UsageDayRecord(firstSignal: day(0), open: 30, active: 30)
        let previous = UsageDayRecord(firstSignal: day(-1), open: 20, active: 20)
        let preview = item.windowReport(for: newDay, installDay: day(-9), projectedDays: [day(-1): previous, day(0): newDay])
        XCTAssertEqual(preview.totals["week_active"], .init(seconds: 20, activeDays: 1))
        XCTAssertNil(item.days[day(-1)])
    }

    func testCheckpointBoundsBothHistoryAndDetailedDeliveryRecords() throws {
        struct Stored: Decodable {
            struct History: Decodable {
                struct Day: Decodable { let seconds: TimeInterval? }
                let byDay: [Date: Day]
                let previousActiveDay: Date?
                let observedSince: Date?
            }
            let history: History
        }
        let item = store()
        try item.restore()
        for offset in 0...70 {
            item.add([.init(start: day(offset), open: 30, active: offset == 6 ? 20 : 0)])
        }
        try item.checkpoint(at: day(70))
        XCTAssertEqual(Set(item.days.keys), Set((63...70).map(day)))
        let saved = try Data(contentsOf: directory.appendingPathComponent("UsageTimeKeyValueStore"))
        let outer = try XCTUnwrap(try PropertyListSerialization.propertyList(from: saved, format: nil) as? [String: Data])
        let history = try JSONDecoder().decode(Stored.self, from: XCTUnwrap(outer["days.v1"])).history
        XCTAssertEqual(Set(history.byDay.keys), Set((8...70).map(day)))
        XCTAssertEqual(history.previousActiveDay, day(6))
        XCTAssertEqual(history.observedSince, day(0))
    }

    func testInvalidInnerSnapshotAndFailedDiscard() throws {
        do {
            let first = store()
            try first.restore()
            try first.checkpoint(at: start)
        }
        let manager = FileManager.default
        let file = try XCTUnwrap(manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let invalid = try PropertyListSerialization.data(fromPropertyList: ["days.v1": Data([0xff])], format: .binary, options: 0)
        try invalid.write(to: file)
        let reopened = store()
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        XCTAssertThrowsError(try reopened.restore())
        XCTAssertEqual(discards, 0)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try reopened.restore()
        XCTAssertEqual(discards, 1)
    }
}
