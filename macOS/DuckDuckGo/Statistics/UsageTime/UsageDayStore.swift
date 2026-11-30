//
//  UsageDayStore.swift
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
import Persistence

struct UsageDayRecord: Codable, Equatable {
    let firstSignal: Date
    var open: TimeInterval = 0
    var active: TimeInterval = 0
    // A missing breakdown means the full day's media and segments are unknown.
    var breakdown: Breakdown? = Breakdown()
    var delivery: Delivery?
    // Set only if a clock correction reopens a date whose detailed record already expired.
    var compactedActivity: UsageDayActivity?

    var headlineActiveSeconds: TimeInterval? {
        breakdown.map { min(open, active + $0.passiveMedia) }
    }

    struct Breakdown: Codable, Equatable {
        var activeMedia: TimeInterval = 0
        var passiveMedia: TimeInterval = 0
        var segments: [Set<UsageActivity>] = []
        // Older records grouped activities only while interacting, excluding passive playback.
        var hasCompleteSegmentCoverage: Bool? = true
    }

    struct Delivery: Codable, Equatable {
        let finalizedAt: Date
        let payload: DailyUsagePayload
    }

    mutating func add(_ increment: UsageTimeIncrement) {
        guard delivery == nil else { return }
        // The tracker emits intervals in chronological order, with active time first.
        let credited = min(increment.open, 86_400 - open)
        let activePart = min(increment.active, credited)
        open += credited
        active += activePart
        guard breakdown != nil else { return }
        breakdown?.activeMedia += min(increment.activeMedia, activePart)
        breakdown?.passiveMedia += min(increment.passiveMedia, credited - activePart)
        if increment.startsSegment {
            breakdown?.segments.append(increment.activities)
        } else if !increment.activities.isEmpty, let last = breakdown?.segments.indices.last {
            breakdown?.segments[last].formUnion(increment.activities)
        }
    }
}

struct UsageDayActivity: Codable, Equatable {
    let seconds: TimeInterval?
    let wasActive: Bool

    init(_ record: UsageDayRecord) {
        let current = record.headlineActiveSeconds
        if let earlier = record.compactedActivity {
            seconds = earlier.seconds.flatMap { prior in current.map { min(86_400, prior + $0) } }
            wasActive = earlier.wasActive || (current ?? record.active) > 0
        } else {
            seconds = current
            wasActive = (current ?? record.active) > 0
        }
    }
}

/// Confined to the monitor's serial queue. Dirty usage survives unsuccessful writes in memory.
final class UsageDayStore {
    private struct History: Codable {
        var byDay: [Date: UsageDayActivity] = [:]
        var observedSince: Date?
        var latestCheckpointDay: Date?
        var previousActiveDay: Date?

        func validate() throws {
            guard byDay.count <= 63 else { throw CocoaError(.coderReadCorrupt) }
            for (day, activity) in byDay {
                guard UsageTimeTracker.calendar.startOfDay(for: day) == day else { throw CocoaError(.coderReadCorrupt) }
                if let seconds = activity.seconds {
                    guard (0...86_400).contains(seconds), activity.wasActive == (seconds > 0) else { throw CocoaError(.coderReadCorrupt) }
                }
            }
        }
    }

    private struct Snapshot: Codable {
        let records: [UsageDayRecord]
        var history: History
    }

    private static let fileName = "UsageTimeKeyValueStore"
    private static let snapshotKey = "days.v1"
    private let directory: URL
    private let onDiscard: () -> Void
    private var file: KeyValueFileStore?
    // Replay observations in order if restore was delayed, including segment boundaries and the daily cap.
    private var observationsBeforeRestore: [UsageTimeIncrement] = []
    private(set) var days: [Date: UsageDayRecord] = [:]
    private var history = History()
    private var oldestDetailedDay: Date?

    init(directory: URL, onDiscard: @escaping () -> Void) {
        self.directory = directory
        self.onDiscard = onDiscard
    }

    func restore() throws {
        guard file == nil else { return }
        let existing = try loadOrDiscard()
        let opened = try existing?.file ?? KeyValueFileStore(location: directory, name: Self.fileName)
        file = opened
        days = existing?.days ?? [:]
        history = existing?.history ?? History()
        oldestDetailedDay = history.latestCheckpointDay.map { Self.daysBefore(7, $0) }
        add(observationsBeforeRestore)
        observationsBeforeRestore.removeAll()
    }

    private func loadOrDiscard() throws -> (file: KeyValueFileStore, days: [Date: UsageDayRecord], history: History)? {
        let opened = try KeyValueFileStore(location: directory, name: Self.fileName)
        do {
            let contents = try Self.read(opened)
            return (opened, contents.days, contents.history)
        } catch {
            // Only remove the dedicated file after acquiring it. Never remove a directory at this path.
            let attributes = try FileManager.default.attributesOfItem(atPath: opened.fileURL.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw error }
            try FileManager.default.removeItem(at: opened.fileURL)
            onDiscard()
            return nil
        }
    }

    private static func read(_ file: KeyValueFileStore) throws -> (days: [Date: UsageDayRecord], history: History) {
        guard let value = try file.object(forKey: snapshotKey) else { return ([:], History()) }
        guard let data = value as? Data else { throw CocoaError(.coderReadCorrupt) }
        let decoder = JSONDecoder()
        let snapshot: Snapshot
        if let legacy = try? decoder.decode([UsageDayRecord].self, from: data) {
            snapshot = Snapshot(records: legacy, history: History())
        } else {
            snapshot = try decoder.decode(Snapshot.self, from: data)
        }
        try snapshot.history.validate()
        var result: [Date: UsageDayRecord] = [:]
        for record in snapshot.records {
            let day = UsageTimeTracker.calendar.startOfDay(for: record.firstSignal)
            if let breakdown = record.breakdown {
                guard breakdown.activeMedia >= 0, breakdown.activeMedia <= record.active,
                      breakdown.passiveMedia >= 0, breakdown.passiveMedia <= record.open - record.active + 0.000_001
                else { throw CocoaError(.coderReadCorrupt) }
            }
            guard record.open >= 0, record.open <= 86_400, record.active >= 0, record.active <= record.open,
                  result.updateValue(record, forKey: day) == nil else { throw CocoaError(.coderReadCorrupt) }
        }
        var history = snapshot.history
        if history.observedSince == nil { history.observedSince = snapshot.records.map(\.firstSignal).min() }
        return (result, history)
    }

    @discardableResult
    func add(_ increments: [UsageTimeIncrement]) -> Bool {
        var created = false
        for increment in increments {
            let day = UsageTimeTracker.calendar.startOfDay(for: increment.start)
            recoverFromClockRollback(at: increment.start, day: day)
            if history.observedSince == nil { history.observedSince = increment.start }
            if file == nil { rememberUntilRestore(increment) }
            if days[day] == nil {
                created = true
                days[day] = UsageDayRecord(firstSignal: increment.start, compactedActivity: history.byDay[day])
            }
            days[day]?.add(increment)
        }
        return created
    }

    private func rememberUntilRestore(_ increment: UsageTimeIncrement) {
        // If the file stays unavailable, ordinary mouse movements can produce many identical active intervals.
        // Coalesce those intervals, preserving activity markers, media changes and date boundaries.
        if let last = observationsBeforeRestore.last, !increment.startsSegment, increment.activities.isEmpty,
           last.open > 0, last.active == last.open, increment.open > 0, increment.active == increment.open,
           (last.activeMedia > 0) == (increment.activeMedia > 0),
           UsageTimeTracker.calendar.isDate(last.start, inSameDayAs: increment.start) {
            observationsBeforeRestore[observationsBeforeRestore.count - 1] = UsageTimeIncrement(
                start: last.start, open: last.open + increment.open, active: last.active + increment.active,
                activeMedia: last.activeMedia + increment.activeMedia,
                startsSegment: last.startsSegment, activities: last.activities
            )
        } else {
            observationsBeforeRestore.append(increment)
        }
    }

    private static func daysBefore(_ count: Int, _ day: Date) -> Date {
        UsageTimeTracker.calendar.date(byAdding: .day, value: -count, to: day)!
    }

    private func recoverFromClockRollback(at instant: Date, day: Date) {
        guard let oldestDetailedDay, day < oldestDetailedDay else { return }
        history.observedSince = coverageStart(for: instant, day: day)
        if let predecessor = history.previousActiveDay, predecessor >= day { history.previousActiveDay = nil }
        days = days.filter { $0.key <= day }
        history.byDay = history.byDay.filter { $0.key <= day }
        history.latestCheckpointDay = day
        self.oldestDetailedDay = Self.daysBefore(7, day)
    }

    private func coverageStart(for instant: Date, day: Date) -> Date {
        let observed = history.observedSince ?? instant
        guard let oldestDetailedDay, day < oldestDetailedDay, let previous = history.latestCheckpointDay else { return observed }
        // Dates outside the old 63-day window were pruned. Missing dates there cannot count as zero.
        return min(instant, max(observed, Self.daysBefore(62, previous)))
    }

    /// A report is anchored to the usage date even when several days are finalized together.
    func windowReport(for record: UsageDayRecord, installDay: Date?, projectedDays: [Date: UsageDayRecord] = [:]) -> UsageWindowReport {
        let calendar = UsageTimeTracker.calendar
        let day = calendar.startOfDay(for: record.firstSignal)
        let install = installDay.map { calendar.startOfDay(for: $0) }
        var activities = history.byDay.merging(days.mapValues(UsageDayActivity.init)) { _, current in current }
        var projected = projectedDays
        projected[day] = record
        for (date, var candidate) in projected {
            if days[date] == nil { candidate.compactedActivity = history.byDay[date] }
            activities[date] = UsageDayActivity(candidate)
        }
        guard let active = activities[day]?.seconds else { return .init() }
        var predecessors = activities.compactMap { date, activity in activity.wasActive ? date : nil }
        if let previous = history.previousActiveDay { predecessors.append(previous) }
        let observedSince = coverageStart(for: record.firstSignal, day: day)
        let firstDay = calendar.startOfDay(for: observedSince)
        var unknownDays = Set(activities.compactMap { $0.value.seconds == nil ? $0.key : nil })
        if observedSince != firstDay, firstDay != install { unknownDays.insert(firstDay) }
        return UsageWindowReport.calculate(day: day, activeSeconds: active,
                                           previousActiveDay: predecessors.filter { $0 < day && $0 != install }.max(),
                                           installDay: install, observedSince: observedSince,
                                           dailySeconds: activities.compactMapValues(\.seconds),
                                           unknownDays: unknownDays)
    }

    @discardableResult
    func checkpoint(at date: Date, finalize: ((UsageDayRecord) -> UsageDayRecord.Delivery?)? = nil) throws -> [UsageDayRecord.Delivery] {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        let today = UsageTimeTracker.calendar.startOfDay(for: date)
        recoverFromClockRollback(at: date, day: today)
        let latest = max(today, history.latestCheckpointDay ?? today, days.keys.max() ?? today)
        let oldest = Self.daysBefore(7, latest)
        // Seven days of delayed delivery plus the current and preceding 28-day windows.
        let oldestSummary = Self.daysBefore(62, latest)
        var updated = history
        updated.latestCheckpointDay = latest
        updated.byDay.merge(days.mapValues(UsageDayActivity.init)) { _, current in current }
        for (day, activity) in updated.byDay where day < oldestSummary {
            if activity.wasActive, day > (updated.previousActiveDay ?? .distantPast) { updated.previousActiveDay = day }
            updated.byDay.removeValue(forKey: day)
        }
        var snapshot = days.filter { $0.key >= oldest }
        var deliveries: [UsageDayRecord.Delivery] = []
        for (day, record) in snapshot where record.delivery == nil && record.compactedActivity == nil {
            if let delivery = finalize?(record) {
                snapshot[day]?.delivery = delivery
                deliveries.append(delivery)
            }
        }
        let data = try JSONEncoder().encode(Snapshot(records: Array(snapshot.values), history: updated))
        try file.set(data, forKey: Self.snapshotKey)
        days = snapshot
        history = updated
        oldestDetailedDay = oldest
        return deliveries
    }
}
