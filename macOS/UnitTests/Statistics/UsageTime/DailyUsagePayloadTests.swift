//
//  DailyUsagePayloadTests.swift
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

final class DailyUsagePayloadTests: XCTestCase {
    private func date(_ iso: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
    }

    func testLateReportUsesOriginalEasternDate() throws {
        let first = try date("2026-11-25T04:30:00Z")
        let record = UsageDayRecord(firstSignal: first)
        XCTAssertNil(record.reportIfEligible(asOf: try date("2026-11-25T04:59:59Z")))
        XCTAssertNotNil(record.reportIfEligible(asOf: try date("2026-11-25T05:00:00Z")))
        let payload = try XCTUnwrap(record.reportIfEligible(asOf: date("2026-11-26T15:00:00Z"))?.payload)
        XCTAssertEqual(payload.fields["day"], "2026-11-24")
        XCTAssertNil(payload.fields["days_ago"])
        XCTAssertNotNil(record.reportIfEligible(asOf: first.addingTimeInterval(7 * 86_400)))
        XCTAssertNil(record.reportIfEligible(asOf: first.addingTimeInterval(8 * 86_400)))
    }

    func testDayEndsAtEasternMidnightAcrossDST() throws {
        let spring = UsageDayRecord(firstSignal: try date("2026-03-08T05:00:00Z"))
        XCTAssertNil(spring.reportIfEligible(asOf: try date("2026-03-09T03:59:59Z")))
        XCTAssertNotNil(spring.reportIfEligible(asOf: try date("2026-03-09T04:00:00Z")))
        let fall = UsageDayRecord(firstSignal: try date("2026-11-01T04:00:00Z"))
        XCTAssertNil(fall.reportIfEligible(asOf: try date("2026-11-02T04:00:00Z")))
        XCTAssertNotNil(fall.reportIfEligible(asOf: try date("2026-11-02T05:00:00Z")))
    }

    func testTimePartitionsAndBothNoSearchSummaries() {
        let start = Date(timeIntervalSince1970: 1_795_582_800)
        var record = UsageDayRecord(firstSignal: start)
        record.add(.init(start: start, open: 60, active: 60, activeMedia: 60, startsSegment: true, activities: [.media, .address]))
        record.add(.init(start: start, open: 180, active: 0, passiveMedia: 180))
        record.add(.init(start: start, open: 120, active: 120, startsSegment: true, activities: [.bookmark]))
        record.add(.init(start: start, open: 0, active: 0, activities: [.search]))
        record.add(.init(start: start, open: 60, active: 60, startsSegment: true, activities: [.duckAI, .address]))
        record.add(.init(start: start, open: 240, active: 0))

        let fields = DailyUsagePayload(record: record).fields
        XCTAssertEqual(fields["exact_minutes"], ["total": 11, "active": 7, "interacting": 4,
                                                "media_interacting": 1, "media_non_interacting": 3, "idle": 4])
        for key in ["active", "interacting", "media_interacting", "media_non_interacting", "idle", "total"] {
            XCTAssertEqual(fields[key], "0-15m", key)
        }
        XCTAssertEqual(fields["no_search_segments"], [["media", "typed"], ["duck_ai", "typed"]])
        XCTAssertEqual(fields["no_search_activities"], ["duck_ai", "media", "typed"])
    }

    func testActiveAndWindowTotalsAreBucketedAfterSummingExactSeconds() throws {
        let start = try date("2026-11-29T05:00:00Z")
        var record = UsageDayRecord(firstSignal: start)
        record.add(.init(start: start, open: 1200, active: 1200))
        record.add(.init(start: start, open: 600, active: 0, passiveMedia: 600))
        let windows = UsageWindowReport(countAsWAU: true, countAsMAU: "tfff",
                                        totals: ["week_active": .init(seconds: 8 * 3600, activeDays: 5),
                                                 "month_active_0": .init(seconds: 30 * 3600, activeDays: 18)])
        let payload = DailyUsagePayload(record: record, windows: windows)
        let fields = payload.fields
        XCTAssertEqual(fields["day"], "2026-11-29")
        XCTAssertEqual(fields["active"], "30m-1h")
        XCTAssertEqual(fields["interacting"], "15m-30m")
        XCTAssertEqual(fields["count_as_wau"], true)
        XCTAssertEqual(fields["count_as_mau_n"], "tfff")
        XCTAssertEqual(fields["week_active"], "7h-15h")
        XCTAssertEqual(fields["week_active_days"], 5)
        XCTAssertEqual(fields["month_active_0"], "25h-40h")
        XCTAssertEqual(fields["month_active_days_0"], 18)
        XCTAssertNil(fields["month_active_1"])
        XCTAssertEqual(fields["exact_minutes"]?.objectValue?["month_active_0"], 1800)
        XCTAssertEqual(try JSONDecoder().decode(DailyUsagePayload.self, from: JSONEncoder().encode(payload)), payload)
    }

    func testBucketsUseExactSecondsAtBoundaries() {
        XCTAssertEqual(DailyUsagePayload.bucket(seconds: 0), "0")
        XCTAssertEqual(DailyUsagePayload.bucket(seconds: 899.99), "0-15m")
        XCTAssertEqual(DailyUsagePayload.bucket(seconds: 900), "15m-30m")
        XCTAssertEqual(DailyUsagePayload.bucket(seconds: 1800), "30m-1h")
        XCTAssertEqual(DailyUsagePayload.bucket(seconds: 3600), "1h-2h")
        XCTAssertEqual(DailyUsagePayload.bucket(seconds: 720 * 60), "12h+")
    }
}
