//
//  UsageMediaMonitorTests.swift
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

@MainActor
final class UsageMediaMonitorTests: XCTestCase {
    private final class Source: UsageMediaSource {
        var completions = [@MainActor (Bool) -> Void]()

        func checkUsageMediaPlayback(_ completion: @escaping @MainActor (Bool) -> Void) {
            completions.append(completion)
        }
    }

    func testOverlappingPlaybackInTwoTabsAndDuplicatePin() {
        let first = Source()
        let second = Source()
        var loaded = [first, second, first]
        var changes: [Bool] = []
        let monitor = UsageMediaMonitor(sources: { loaded }, onChange: { changes.append($0) })
        monitor.start()
        monitor.sample()
        XCTAssertEqual(first.completions.count, 1)
        XCTAssertEqual(second.completions.count, 1)
        first.completions[0](true)
        second.completions[0](true)
        monitor.sample()
        first.completions[1](false)
        second.completions[1](true)
        XCTAssertEqual(changes, [true])

        loaded = [first]
        monitor.sample()
        XCTAssertEqual(changes, [true, false])
        monitor.stop()
    }

    func testClosedTabReplyIsIgnoredAndNewlyLoadedTabIsSampled() {
        let closing = Source()
        let restored = Source()
        var loaded = [closing]
        var changes: [Bool] = []
        let monitor = UsageMediaMonitor(sources: { loaded }, onChange: { changes.append($0) })
        monitor.start()
        loaded = [restored]
        monitor.sample()
        closing.completions[0](true)
        XCTAssertTrue(changes.isEmpty)
        restored.completions[0](true)
        XCTAssertEqual(changes, [true])
        monitor.stop()
    }

    func testSleepResetsPlaybackAndIgnoresStaleRepliesAfterWake() {
        let tab = Source()
        var changes: [Bool] = []
        let monitor = UsageMediaMonitor(sources: { [tab] }, onChange: { changes.append($0) })
        monitor.start()
        tab.completions[0](true)
        monitor.sample()
        monitor.stop()
        monitor.sample()
        XCTAssertEqual(tab.completions.count, 2)
        monitor.start()
        tab.completions[1](true)
        XCTAssertEqual(changes, [true, false])
        tab.completions[2](true)
        XCTAssertEqual(changes, [true, false, true])
        monitor.stop()
    }

    func testUnansweredPlaybackQueryExpiresAndLateReplyIsIgnored() {
        let tab = Source()
        var changes: [Bool] = []
        let monitor = UsageMediaMonitor(sources: { [tab] }, onChange: { changes.append($0) })
        monitor.start()
        tab.completions[0](true)
        monitor.sample()
        monitor.sample()
        XCTAssertEqual(changes, [true])
        monitor.sample()
        XCTAssertEqual(changes, [true, false])
        tab.completions[1](true)
        XCTAssertEqual(changes, [true, false])
        tab.completions[2](true)
        XCTAssertEqual(changes, [true, false, true])
        monitor.stop()
    }
}
