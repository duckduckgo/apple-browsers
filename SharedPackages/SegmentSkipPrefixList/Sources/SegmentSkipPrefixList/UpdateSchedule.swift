//
//  UpdateSchedule.swift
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

/// When the next update check runs: hourly (plus jitter) from the last scheduled check, and retries with exponential backoff in between.
///
/// A retry never moves the hourly schedule, and a retry that would land after the next hourly check is dropped.
struct UpdateSchedule: Equatable {
    static let interval: TimeInterval = 60 * 60
    static let jitterRange: ClosedRange<TimeInterval> = 0.001...(5 * 60)
    static let firstRetryDelay: TimeInterval = 60
    static let maxRetryDelay: TimeInterval = 5 * 60 * 60

    private(set) var nextScheduledCheck: Date?
    private(set) var nextRetry: Date?
    private(set) var failedAttempts = 0

    var nextFireDate: Date? {
        [nextScheduledCheck, nextRetry].compactMap { $0 }.min()
    }

    static func randomJitter() -> TimeInterval {
        .random(in: jitterRange)
    }

    func isScheduledCheckDue(at now: Date) -> Bool {
        nextScheduledCheck.map { $0 <= now } ?? false
    }

    func isRetryDue(at now: Date) -> Bool {
        nextRetry.map { $0 <= now } ?? false
    }

    /// A scheduled, catch-up or user-triggered check started at `attempt`: the hourly schedule restarts from it.
    mutating func scheduleNextCheck(after attempt: Date, jitter: TimeInterval) {
        nextScheduledCheck = attempt + Self.interval + jitter
        nextRetry = nil
    }

    mutating func checkSucceeded() {
        failedAttempts = 0
        nextRetry = nil
    }

    mutating func checkFailed(at now: Date) {
        // Capping the exponent keeps the Double finite; 2^9 minutes is already past the 5 h cap.
        let delay = min(Self.firstRetryDelay * pow(2, Double(min(failedAttempts, 9))), Self.maxRetryDelay)
        failedAttempts += 1
        let retry = now + delay
        if let nextScheduledCheck, retry >= nextScheduledCheck {
            nextRetry = nil
        } else {
            nextRetry = retry
        }
    }
}
