//
//  UpdateScheduleTests.swift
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

import Foundation
import Testing
@testable import SegmentSkipPrefixList

struct UpdateScheduleTests {

    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let minute: TimeInterval = 60

    @available(iOS 16, macOS 13, *)
    @Test("Jitter stays between 1 ms and 5 minutes", .timeLimit(.minutes(1)))
    func jitterRange() {
        for _ in 0..<1000 {
            let jitter = UpdateSchedule.randomJitter()
            #expect(jitter >= 0.001 && jitter <= 300)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("The next check is 1 h plus jitter after the check attempt", .timeLimit(.minutes(1)))
    func hourlySchedule() {
        var schedule = UpdateSchedule()
        schedule.scheduleNextCheck(after: start, jitter: 42)
        #expect(schedule.nextFireDate == start + 3600 + 42)
        #expect(!schedule.isScheduledCheckDue(at: start + 3641))
        #expect(schedule.isScheduledCheckDue(at: start + 3642))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Retries back off from 1 minute, doubling, and do not move the hourly schedule", .timeLimit(.minutes(1)))
    func backoff() {
        var schedule = UpdateSchedule()
        schedule.scheduleNextCheck(after: start, jitter: 0)
        var now = start
        for expectedDelay in [1.0, 2, 4, 8, 16] {
            schedule.checkFailed(at: now)
            #expect(schedule.nextRetry == now + expectedDelay * minute)
            #expect(schedule.nextScheduledCheck == start + 3600)
            now += expectedDelay * minute
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A retry that would land after the hourly check is dropped; the hourly check replaces it", .timeLimit(.minutes(1)))
    func hourlyReplacesLaterRetry() {
        var schedule = UpdateSchedule()
        schedule.scheduleNextCheck(after: start, jitter: 0)
        schedule.checkFailed(at: start + 59 * minute)
        #expect(schedule.nextRetry == nil)
        #expect(schedule.nextFireDate == start + 3600)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Starting a scheduled check clears a pending retry and keeps the failure count", .timeLimit(.minutes(1)))
    func scheduledCheckClearsRetry() {
        var schedule = UpdateSchedule()
        schedule.scheduleNextCheck(after: start, jitter: 0)
        schedule.checkFailed(at: start)
        schedule.scheduleNextCheck(after: start + 3600, jitter: 0)
        #expect(schedule.nextRetry == nil)
        #expect(schedule.failedAttempts == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Backoff is capped at 5 hours", .timeLimit(.minutes(1)))
    func backoffCap() {
        var schedule = UpdateSchedule()
        for _ in 0..<50 {
            schedule.checkFailed(at: start)
        }
        #expect(schedule.nextRetry == start + 5 * 3600)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Success resets the backoff", .timeLimit(.minutes(1)))
    func successResetsBackoff() {
        var schedule = UpdateSchedule()
        schedule.scheduleNextCheck(after: start, jitter: 0)
        schedule.checkFailed(at: start)
        schedule.checkFailed(at: start)
        schedule.checkSucceeded()
        #expect(schedule.nextRetry == nil)
        #expect(schedule.failedAttempts == 0)
        schedule.checkFailed(at: start)
        #expect(schedule.nextRetry == start + minute)
    }
}
