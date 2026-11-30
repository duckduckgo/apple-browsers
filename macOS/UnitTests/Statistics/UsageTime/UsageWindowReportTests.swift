//
//  UsageWindowReportTests.swift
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
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class UsageWindowReportTests: XCTestCase {
    private let calendar = UsageTimeTracker.calendar

    private func day(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    private func report(_ date: Date, seconds: TimeInterval = 1, previous: Date? = nil,
                        install: Date? = nil, observed: Date? = nil,
                        history: [Date: TimeInterval] = [:], unknown: Set<Date> = []) -> UsageWindowReport {
        UsageWindowReport.calculate(day: date, activeSeconds: seconds, previousActiveDay: previous, installDay: install,
                                    observedSince: observed ?? day(1, 1), dailySeconds: history, unknownDays: unknown)
    }

    func testInstallDayUsesServerATBEvenIfCompletionCrossesEasternMidnight() {
        let tuesday = day(11, 24)
        let wednesday = day(11, 25)
        XCTAssertEqual(UsageWindowReport.installDay(atb: "v561-7", fallback: wednesday), tuesday)
        XCTAssertEqual(UsageWindowReport.installDay(atb: "v562-6ru", fallback: nil), day(11, 30))
        XCTAssertEqual(UsageWindowReport.installDay(atb: "v563-1", fallback: nil), day(12, 2))
    }

    func testMalformedOrMissingInstallATBFallsBackToLocalEasternDate() {
        let date = day(11, 25).addingTimeInterval(3600)
        for atb: String? in [nil, "", "other", "x562-1", "v562x1", "v56-1", "v562-0", "v562-8", "v562-12"] {
            XCTAssertEqual(UsageWindowReport.installDay(atb: atb, fallback: date), day(11, 25))
        }
        XCTAssertNil(UsageWindowReport.installDay(atb: nil, fallback: nil))
    }

    func testWindowFlagsMatchBrowserServicesKitAcrossAnATBRotationAndGap() {
        let install = day(11, 25)
        let reference = UsageSegmentationCalculator(installAtb: Atb(version: "v562-1", updateVersion: nil))
        let days = [(install, "v562-1"), (day(11, 26), "v562-2"), (day(11, 30), "v562-6"),
                    (day(12, 2), "v563-1"), (day(12, 9), "v564-1"), (day(12, 16), "v565-1"),
                    (day(12, 23), "v566-1"), (day(12, 23), "v566-1"), (day(12, 31), "v567-2")]
        var previous: Date?
        for (date, version) in days {
            let expected = reference.processAtb(Atb(version: version, updateVersion: nil), forActivityType: .appUse)
            let actual = report(date, previous: previous, install: install, observed: install)
            XCTAssertEqual(actual.countAsWAU, expected?["count_as_wau"] == "true", version)
            XCTAssertEqual(actual.countAsMAU, expected?["count_as_mau_n"], version)
            if date != install { previous = date }
        }
    }

    func testFourConsecutiveWednesdaysRollTheExpectedSets() {
        for (wednesday, flag, index) in [(day(11, 25), "fftf", 2), (day(12, 2), "ffft", 3),
                                         (day(12, 9), "tfff", 0), (day(12, 16), "ftff", 1)] {
            let tuesday = calendar.date(byAdding: .day, value: -1, to: wednesday)!
            let result = report(wednesday, previous: tuesday, history: [tuesday: 15])
            XCTAssertTrue(result.countAsWAU)
            XCTAssertEqual(result.countAsMAU, flag)
            XCTAssertEqual(result.totals, ["week_active": .init(seconds: 15, activeDays: 1),
                                           "month_active_\(index)": .init(seconds: 15, activeDays: 1)])
        }
    }

    func testNoRepeatWithinWindowAndNoFlagsForIdleOrInstallDay() {
        let first = day(11, 25)
        let next = day(11, 26)
        XCTAssertEqual(report(next, previous: first), UsageWindowReport())
        XCTAssertEqual(report(next, previous: next), UsageWindowReport())
        XCTAssertEqual(report(first, seconds: 0, previous: day(11, 24)), UsageWindowReport())
        XCTAssertEqual(report(first, install: first), UsageWindowReport())
    }

    func testFirstPostInstallActivityInitializesAllFlagsAndPreinstallWindowsAreZero() {
        let install = day(11, 25)
        let result = report(day(11, 26), previous: install, install: install, observed: install)
        XCTAssertTrue(result.countAsWAU)
        XCTAssertEqual(result.countAsMAU, "tttt")
        XCTAssertEqual(result.totals.count, 5)
        XCTAssertTrue(result.totals.values.allSatisfy { $0 == UsageWindowTotal() })
    }

    func testExistingInstallUsesObservationStartAsAnchorWithoutFabricatingPriorTotals() {
        let install = day(1, 1)
        let observed = day(11, 24)
        XCTAssertEqual(report(observed, install: install, observed: observed), UsageWindowReport())
        let result = report(day(11, 25), install: install, observed: observed)
        XCTAssertTrue(result.countAsWAU)
        XCTAssertEqual(result.countAsMAU, "fftf")
        XCTAssertTrue(result.totals.isEmpty)
    }

    func testFirstActivityOnLastDateOfWindowUsesPreviousFullWindow() {
        let previous = day(11, 24)
        let reportDay = day(12, 22)  // Last day of set 2's November 25–December 22 window.
        let history: [Date: TimeInterval] = [day(10, 27): 900, day(10, 28): 10, previous: 15, reportDay: 800]
        let result = report(reportDay, previous: previous, history: history)
        XCTAssertTrue(result.countAsWAU)
        XCTAssertEqual(result.countAsMAU, "tttt")
        XCTAssertEqual(result.totals["month_active_2"], UsageWindowTotal(seconds: 25, activeDays: 2))
        XCTAssertEqual(result.totals["week_active"], UsageWindowTotal())
    }

    func testUnknownDateSuppressesOnlyAffectedTotals() {
        let result = report(day(12, 22), previous: day(11, 24), unknown: [day(10, 28)])
        XCTAssertEqual(result.countAsMAU, "tttt")
        XCTAssertNil(result.totals["month_active_2"])
        XCTAssertEqual(result.totals["week_active"], UsageWindowTotal())
        XCTAssertEqual(result.totals["month_active_3"], UsageWindowTotal())
    }

    func testUnknownPlaybackDayMayAlreadyHaveBeenActiveInThisWindow() {
        let result = report(day(11, 26), previous: day(11, 24), unknown: [day(11, 25)])
        XCTAssertEqual(result, UsageWindowReport())
    }

    func testClosedWeekUsesEasternCalendarDatesAcrossBothDSTChanges() {
        for (start, sunday, tuesday, wednesday) in [(day(3, 4), day(3, 8), day(3, 10), day(3, 11)),
                                                    (day(10, 28), day(11, 1), day(11, 3), day(11, 4))] {
            let history: [Date: TimeInterval] = [start: 60, sunday: 30, tuesday: 90, wednesday: 10_000]
            let result = report(wednesday, previous: tuesday, history: history)
            XCTAssertEqual(result.totals["week_active"], UsageWindowTotal(seconds: 180, activeDays: 3))
        }
    }
}
