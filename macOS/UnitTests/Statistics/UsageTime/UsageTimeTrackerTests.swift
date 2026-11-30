//
//  UsageTimeTrackerTests.swift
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

final class UsageTimeTrackerTests: XCTestCase {
    // 00:00 ET, 25 November 2026.
    private let midnight = Date(timeIntervalSince1970: 1_795_582_800)

    private func reading(_ seconds: TimeInterval, uptime: TimeInterval? = nil) -> UsageTimeReading {
        UsageTimeReading(date: midnight.addingTimeInterval(seconds), uptime: uptime ?? seconds)
    }

    func testIdleDeadlineSplitsAtEasternMidnight() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(-100))
        XCTAssertEqual(tracker.record(.media(true), at: reading(-100)), [
            UsageTimeIncrement(start: reading(-100).date, open: 0, active: 0, startsSegment: true, activities: [.media])
        ])
        XCTAssertEqual(tracker.record(.activity(.search), at: reading(-100)), [
            UsageTimeIncrement(start: reading(-100).date, open: 0, active: 0, activities: [.search])
        ])
        XCTAssertEqual(tracker.record(.checkpoint, at: reading(260)), [
            UsageTimeIncrement(start: reading(-100).date, open: 100, active: 100, activeMedia: 100),
            UsageTimeIncrement(start: midnight, open: 200, active: 200, activeMedia: 200, startsSegment: true, activities: [.media]),
            UsageTimeIncrement(start: reading(200).date, open: 60, active: 0, passiveMedia: 60)
        ])
    }

    func testSleepResetsActivityAndMedia() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(0))
        _ = tracker.record(.input, at: reading(0))
        _ = tracker.record(.media(true), at: reading(0))
        XCTAssertEqual(tracker.record(.checkpoint, at: reading(10)).first?.activeMedia, 10)
        XCTAssertEqual(tracker.record(.stop, at: reading(30)).first?.activeMedia, 20)
        XCTAssertTrue(tracker.record(.checkpoint, at: reading(1000, uptime: 30)).isEmpty)
        _ = tracker.record(.start, at: reading(2000, uptime: 30))
        XCTAssertEqual(tracker.record(.checkpoint, at: reading(2020, uptime: 50)), [
            UsageTimeIncrement(start: reading(2000).date, open: 20, active: 0)
        ])
        XCTAssertEqual(tracker.record(.media(true), at: reading(2020, uptime: 50)).last,
                       UsageTimeIncrement(start: reading(2020).date, open: 0, active: 0, startsSegment: true, activities: [.media]))
    }

    func testStoppingAtMidnightLeavesNewDayToNextStart() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(-10))
        XCTAssertEqual(tracker.record(.stop, at: reading(0)), [
            UsageTimeIncrement(start: reading(-10).date, open: 10, active: 0)
        ])
        XCTAssertEqual(tracker.record(.start, at: reading(500)).first?.start, reading(500).date)
    }

    func testSecondInputExtendsDeadlineFromItsOwnTimestamp() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(0))
        _ = tracker.record(.input, at: reading(10))
        XCTAssertEqual(tracker.record(.input, at: reading(290)).first?.active, 280)
        XCTAssertEqual(tracker.record(.checkpoint, at: reading(650)).first?.active, 300)
    }

    func testStandaloneMediaStartsAStretchWithoutCreditingInteraction() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(0))
        XCTAssertEqual(tracker.record(.media(true), at: reading(10)), [
            UsageTimeIncrement(start: midnight, open: 10, active: 0),
            UsageTimeIncrement(start: reading(10).date, open: 0, active: 0, startsSegment: true, activities: [.media])
        ])
        XCTAssertEqual(tracker.record(.input, at: reading(30)), [
            UsageTimeIncrement(start: reading(10).date, open: 20, active: 0, passiveMedia: 20)
        ])
        _ = tracker.record(.media(false), at: reading(40))
        XCTAssertEqual(tracker.record(.media(true), at: reading(60)), [
            UsageTimeIncrement(start: reading(40).date, open: 20, active: 20),
            UsageTimeIncrement(start: reading(60).date, open: 0, active: 0, activities: [.media])
        ])
        XCTAssertEqual(tracker.record(.media(false), at: reading(350)), [
            UsageTimeIncrement(start: reading(60).date, open: 270, active: 270, activeMedia: 270),
            UsageTimeIncrement(start: reading(330).date, open: 20, active: 0, passiveMedia: 20)
        ])
    }

    func testSearchJoinsTheSameStretchAfterInputExpiresWhileMediaContinues() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(0))
        _ = tracker.record(.activity(.bookmark), at: reading(0))
        _ = tracker.record(.media(true), at: reading(10))
        XCTAssertEqual(tracker.record(.activity(.search), at: reading(700)), [
            UsageTimeIncrement(start: reading(10).date, open: 290, active: 290, activeMedia: 290),
            UsageTimeIncrement(start: reading(300).date, open: 400, active: 0, passiveMedia: 400),
            UsageTimeIncrement(start: reading(700).date, open: 0, active: 0, activities: [.search])
        ])
    }

    func testPlaybackGapsJoinThroughFiveMinutesWithoutCountingTheGapAsMedia() {
        for gap in [240.0, 300.0, 360.0] {
            var tracker = UsageTimeTracker()
            _ = tracker.record(.start, at: reading(0))
            _ = tracker.record(.media(true), at: reading(0))
            _ = tracker.record(.media(false), at: reading(60))
            let restart = reading(60 + gap)
            XCTAssertEqual(tracker.record(.media(true), at: restart), [
                UsageTimeIncrement(start: reading(60).date, open: gap, active: 0),
                UsageTimeIncrement(start: restart.date, open: 0, active: 0, startsSegment: gap > 300, activities: [.media])
            ])
        }
    }

    func testPassivePlaybackAcrossMidnightStartsAMediaOnlyStretchForTheNewDay() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(-20))
        _ = tracker.record(.media(true), at: reading(-20))
        XCTAssertEqual(tracker.record(.checkpoint, at: reading(10)), [
            UsageTimeIncrement(start: reading(-20).date, open: 20, active: 0, passiveMedia: 20),
            UsageTimeIncrement(start: midnight, open: 10, active: 0, passiveMedia: 10, startsSegment: true, activities: [.media])
        ])
    }

    func testActivityPulsesStartAndRenewSegmentsAtTheFiveMinuteBoundary() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(0))
        XCTAssertEqual(tracker.record(.activity(.externalLink), at: reading(0)), [
            UsageTimeIncrement(start: midnight, open: 0, active: 0, startsSegment: true, activities: [.externalLink])
        ])
        XCTAssertEqual(tracker.record(.activity(.bookmark), at: reading(300)).last,
                       UsageTimeIncrement(start: reading(300).date, open: 0, active: 0, activities: [.bookmark]))
        XCTAssertEqual(tracker.record(.activity(.duckAI), at: reading(601)).last,
                       UsageTimeIncrement(start: reading(601).date, open: 0, active: 0, startsSegment: true, activities: [.duckAI]))
    }

    func testActivityExactlyAtMidnightBelongsToNewDay() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(-30))
        _ = tracker.record(.activity(.search), at: reading(-30))
        XCTAssertEqual(tracker.record(.activity(.address), at: reading(0)), [
            UsageTimeIncrement(start: reading(-30).date, open: 30, active: 30),
            UsageTimeIncrement(start: midnight, open: 0, active: 0, startsSegment: true, activities: [.address])
        ])
    }

    func testMediaStoppingAtMidnightOnlyFlagsThePrecedingDay() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(-10))
        _ = tracker.record(.input, at: reading(-10))
        _ = tracker.record(.media(true), at: reading(-10))
        XCTAssertEqual(tracker.record(.media(false), at: reading(0)), [
            UsageTimeIncrement(start: reading(-10).date, open: 10, active: 10, activeMedia: 10),
            UsageTimeIncrement(start: midnight, open: 0, active: 0, startsSegment: true)
        ])
    }

    func testClockJumpCreditsOnlyPrecedingDate() {
        var tracker = UsageTimeTracker()
        _ = tracker.record(.start, at: reading(-10, uptime: 10))
        let result = tracker.record(.checkpoint, at: reading(90_000, uptime: 15))
        XCTAssertEqual(result, [
            UsageTimeIncrement(start: reading(-10).date, open: 5, active: 0),
            UsageTimeIncrement(start: reading(90_000).date, open: 0, active: 0)
        ])
    }
}
