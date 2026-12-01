//
//  DailyUsagePayload.swift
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

import AIChat
import Foundation

/// Keeps finalized local reports immutable, including reports persisted with a different set of fields.
struct DailyUsagePayload: Codable, Equatable {
    let fields: [String: JSONValue]

    init(record: UsageDayRecord, windows: UsageWindowReport = .init()) {
        let calendar = UsageTimeTracker.calendar
        let parts = calendar.dateComponents([.year, .month, .day], from: record.firstSignal)
        var fields: [String: JSONValue] = ["day": .string(String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!))]
        if record.compactedActivity != nil { fields["incomplete_measurement"] = true }
        var minutes: [String: JSONValue] = [:]

        func duration(_ key: String, seconds: TimeInterval, window: Bool = false) {
            let value = seconds / 60
            if let integer = Int(exactly: value) {
                minutes[key] = .int(integer)
            } else {
                minutes[key] = .double(value)
            }
            fields[key] = .string(Self.bucket(seconds: seconds, window: window))
        }

        duration("total", seconds: record.open)
        duration("interacting", seconds: record.active)
        if let breakdown = record.breakdown, let active = record.headlineActiveSeconds {
            duration("active", seconds: active)
            duration("media_interacting", seconds: breakdown.activeMedia)
            duration("media_non_interacting", seconds: breakdown.passiveMedia)
            duration("idle", seconds: max(0, record.open - active))
            if breakdown.hasCompleteSegmentCoverage == true {
                let segments = breakdown.segments.filter { !$0.contains(.search) }
                fields["no_search_segments"] = .array(segments.map { .array($0.reportValues) })
                fields["no_search_activities"] = .array(Set(segments.flatMap { $0 }).reportValues)
            } else {
                fields["incomplete_measurement"] = true
            }
        } else {
            fields["incomplete_measurement"] = true
        }

        if windows.countAsWAU { fields["count_as_wau"] = true }
        if let flags = windows.countAsMAU { fields["count_as_mau_n"] = .string(flags) }
        for (key, total) in windows.totals {
            duration(key, seconds: total.seconds, window: true)
            let daysKey = key.replacingOccurrences(of: "_active", with: "_active_days")
            fields[daysKey] = .int(total.activeDays)
        }
        fields["exact_minutes"] = .object(minutes)
        self.fields = fields
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        fields = try container.decode([String: JSONValue].self)
        guard fields["day"]?.stringValue != nil || fields["usage_date"]?.stringValue != nil else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Missing usage date")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(fields)
    }

    /// Placeholder ranges in minutes. Exact minutes in the local log allow evaluation of other ranges.
    static func bucket(seconds: TimeInterval, window: Bool = false) -> String {
        guard seconds > 0 else { return "0" }
        let thresholds = window ? [60, 180, 420, 900, 1500, 2400, 4800, 9600] : [15, 30, 60, 120, 240, 480, 720]
        func bound(_ minutes: Int) -> String {
            minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h"
        }
        var lower = "0"
        for limit in thresholds {
            if seconds < Double(limit * 60) { return "\(lower)-\(bound(limit))" }
            lower = bound(limit)
        }
        return "\(lower)+"
    }
}

private extension Set where Element == UsageActivity {
    var reportValues: [JSONValue] {
        map { activity -> String in
            switch activity {
            case .address: return "typed"
            case .externalLink: return "link_from_app"
            case .duckAI: return "duck_ai"
            default: return activity.rawValue
            }
        }.sorted().map(JSONValue.string)
    }
}

extension UsageDayRecord {
    func reportIfEligible(asOf date: Date, windows: UsageWindowReport = .init()) -> Delivery? {
        let calendar = UsageTimeTracker.calendar
        guard delivery == nil,
              let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: firstSignal), to: calendar.startOfDay(for: date)).day,
              (1...7).contains(age) else { return nil }
        return Delivery(finalizedAt: date, payload: DailyUsagePayload(record: self, windows: windows))
    }
}
