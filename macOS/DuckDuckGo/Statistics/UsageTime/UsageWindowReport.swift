//
//  UsageWindowReport.swift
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
import Foundation

struct UsageWindowTotal: Equatable {
    var seconds: TimeInterval = 0
    var activeDays = 0
}

struct UsageWindowReport: Equatable {
    var countAsWAU = false
    var countAsMAU: String?
    var totals: [String: UsageWindowTotal] = [:]

    private static let calendar = UsageTimeTracker.calendar
    // The server reported v562-6 on Monday, November 30, 2026. ATB weeks start on Wednesday.
    private static let week562Start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 25))!

    static func installDay(atb: String?, fallback: Date?) -> Date? {
        // The shared ATB subtraction uses its numeric parser and ignores the optional two-character variant.
        guard let atb, atb.range(of: #"^v[1-9][0-9]{2}-[1-7]([a-zA-Z0-9]{2})?\z"#, options: .regularExpression) != nil else {
            return fallback.map { calendar.startOfDay(for: $0) }
        }
        let days = Atb(version: atb, updateVersion: nil) - Atb(version: "v562-1", updateVersion: nil)
        return calendar.date(byAdding: .day, value: days, to: week562Start)
    }

    /// History keys are ET midnights. A missing date during the observation period means zero usage.
    static func calculate(day: Date,
                          activeSeconds: TimeInterval,
                          previousActiveDay: Date?,
                          installDay: Date?,
                          observedSince: Date,
                          dailySeconds: [Date: TimeInterval],
                          unknownDays: Set<Date>) -> Self {
        var report = Self()
        let today = calendar.startOfDay(for: day)
        let install = installDay.map { calendar.startOfDay(for: $0) }
        let observed = calendar.startOfDay(for: observedSince)
        guard activeSeconds > 0, install.map({ today > $0 }) ?? true else { return report }
        // The install day does not advance the segmentation calculator's previous-activity state.
        let previous = previousActiveDay.map { calendar.startOfDay(for: $0) }.flatMap { $0 == install ? nil : $0 }
        guard previous.map({ $0 < today }) ?? true else { return report }

        // A legacy day without playback measurements might already have counted as active.
        let uncertainPredecessor = unknownDays.filter { date in
            date < today && (install.map { date > $0 } ?? true)
        }.max()
        let predecessor = [previous, uncertainPredecessor].compactMap { $0 }.max()
        let firstSinceInstall = predecessor == nil && (install.map { observed <= $0 } ?? false)
        // For an existing installation with no measured predecessor, the first observed window is already in progress.
        let baseline = predecessor ?? observed
        let daysSinceWednesday = (calendar.component(.weekday, from: today) + 3) % 7
        let weekStart = calendar.date(byAdding: .day, value: -daysSinceWednesday, to: today)!
        let age = calendar.dateComponents([.day], from: week562Start, to: weekStart).day!
        let week = 562 + age / 7

        func priorTotal(endingAt end: Date, length: Int) -> UsageWindowTotal? {
            var total = UsageWindowTotal()
            for offset in 1...length {
                let date = calendar.date(byAdding: .day, value: -offset, to: end)!
                if let install, date < install { continue }
                guard date >= observed, !unknownDays.contains(date) else { return nil }
                if let seconds = dailySeconds[date], seconds > 0 {
                    total.seconds += seconds
                    total.activeDays += 1
                }
            }
            return total
        }

        if firstSinceInstall || baseline < weekStart {
            report.countAsWAU = true
            report.totals["week_active"] = priorTotal(endingAt: weekStart, length: 7)
        }

        var flags = ""
        for offset in 0..<4 {
            // The segments calculator numbers each set's windows by (ATB week - offset) / 4.
            let weeksIntoWindow = ((week - offset) % 4 + 4) % 4
            let start = calendar.date(byAdding: .day, value: -7 * weeksIntoWindow, to: weekStart)!
            let startsWindow = firstSinceInstall || baseline < start
            flags += startsWindow ? "t" : "f"
            if startsWindow {
                report.totals["month_active_\(offset)"] = priorTotal(endingAt: start, length: 28)
            }
        }
        report.countAsMAU = flags == "ffff" ? nil : flags
        return report
    }
}
