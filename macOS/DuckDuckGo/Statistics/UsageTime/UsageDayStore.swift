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

    struct Breakdown: Codable, Equatable {
        var activeMedia: TimeInterval = 0
        var passiveMedia: TimeInterval = 0
        var segments: [Set<UsageActivity>] = []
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

/// Confined to the monitor's serial queue. Dirty usage survives unsuccessful writes in memory.
final class UsageDayStore {
    private static let fileName = "UsageTimeKeyValueStore"
    private static let snapshotKey = "days.v1"
    private let directory: URL
    private let onDiscard: () -> Void
    private var file: KeyValueFileStore?
    // Replay observations in order if restore was delayed, including segment boundaries and the daily cap.
    private var observationsBeforeRestore: [UsageTimeIncrement] = []
    private(set) var days: [Date: UsageDayRecord] = [:]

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
        add(observationsBeforeRestore)
        observationsBeforeRestore.removeAll()
    }

    private func loadOrDiscard() throws -> (file: KeyValueFileStore, days: [Date: UsageDayRecord])? {
        let opened = try KeyValueFileStore(location: directory, name: Self.fileName)
        do {
            return (opened, try Self.read(opened))
        } catch {
            // Only remove the dedicated file after acquiring it. Never remove a directory at this path.
            let attributes = try FileManager.default.attributesOfItem(atPath: opened.fileURL.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw error }
            try FileManager.default.removeItem(at: opened.fileURL)
            onDiscard()
            return nil
        }
    }

    private static func read(_ file: KeyValueFileStore) throws -> [Date: UsageDayRecord] {
        guard let value = try file.object(forKey: snapshotKey) else { return [:] }
        guard let data = value as? Data else { throw CocoaError(.coderReadCorrupt) }
        let records = try JSONDecoder().decode([UsageDayRecord].self, from: data)
        var result: [Date: UsageDayRecord] = [:]
        for record in records {
            let day = UsageTimeTracker.calendar.startOfDay(for: record.firstSignal)
            if let breakdown = record.breakdown {
                guard breakdown.activeMedia >= 0, breakdown.activeMedia <= record.active,
                      breakdown.passiveMedia >= 0, breakdown.passiveMedia <= record.open - record.active + 0.000_001
                else { throw CocoaError(.coderReadCorrupt) }
            }
            guard record.open >= 0, record.open <= 86_400, record.active >= 0, record.active <= record.open,
                  result.updateValue(record, forKey: day) == nil else { throw CocoaError(.coderReadCorrupt) }
        }
        return result
    }

    @discardableResult
    func add(_ increments: [UsageTimeIncrement]) -> Bool {
        var created = false
        for increment in increments {
            let day = UsageTimeTracker.calendar.startOfDay(for: increment.start)
            if file == nil { rememberUntilRestore(increment) }
            if days[day] == nil { created = true }
            days[day, default: UsageDayRecord(firstSignal: increment.start)].add(increment)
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

    @discardableResult
    func checkpoint(at date: Date, finalize: ((UsageDayRecord) -> UsageDayRecord.Delivery?)? = nil) throws -> [UsageDayRecord.Delivery] {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        let calendar = UsageTimeTracker.calendar
        let today = calendar.startOfDay(for: date)
        let oldest = calendar.date(byAdding: .day, value: -7, to: today)!
        var snapshot = days.filter { $0.key >= oldest }
        var deliveries: [UsageDayRecord.Delivery] = []
        for (day, record) in snapshot where record.delivery == nil {
            if let delivery = finalize?(record) {
                snapshot[day]?.delivery = delivery
                deliveries.append(delivery)
            }
        }
        let data = try JSONEncoder().encode(Array(snapshot.values))
        try file.set(data, forKey: Self.snapshotKey)
        days = snapshot
        return deliveries
    }
}
