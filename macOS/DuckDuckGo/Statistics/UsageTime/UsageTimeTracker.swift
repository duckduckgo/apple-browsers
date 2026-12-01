//
//  UsageTimeTracker.swift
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

struct UsageTimeReading {
    let date: Date
    let uptime: TimeInterval

    static func now() -> Self {
        Self(date: Date(), uptime: ProcessInfo.processInfo.systemUptime)
    }
}

enum UsageActivity: String, Codable, Hashable, CaseIterable {
    case search, address, externalLink, bookmark, duckAI, media
}

struct UsageTimeIncrement: Equatable {
    let start: Date
    let open: TimeInterval
    let active: TimeInterval
    var activeMedia: TimeInterval = 0
    var passiveMedia: TimeInterval = 0
    var startsSegment = false
    var activities: Set<UsageActivity> = []
}

struct UsageTimeTracker {
    private static let idleTimeout: TimeInterval = 5 * 60
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    enum Event: Equatable {
        case start, input, tick, checkpoint, stop
        case activity(UsageActivity)
        case media(Bool)
    }

    private var previous: UsageTimeReading?
    private var activeUntil: TimeInterval?
    private var segmentUntil: TimeInterval?
    private var segmentStart: Date?
    private var mediaPlaying = false

    /// Input is scoped to a frontmost browser window by the caller. Focus loss alone leaves the idle deadline intact.
    mutating func record(_ event: Event, at reading: UsageTimeReading) -> [UsageTimeIncrement] {
        guard let previous else {
            guard event == .start else { return [] }
            self.previous = reading
            return [UsageTimeIncrement(start: reading.date, open: 0, active: 0)]
        }

        var increments = account(from: previous, to: reading, stopping: event == .stop)
        self.previous = event == .stop ? nil : reading

        // Input's deadline already includes its five-minute grace. A media-only gap starts when playback ends.
        if !mediaPlaying, let segmentUntil, reading.uptime > segmentUntil {
            segmentStart = nil
        }
        var activity: UsageActivity?
        switch event {
        case .input, .activity:
            activeUntil = reading.uptime + Self.idleTimeout
            segmentUntil = activeUntil
            if case .activity(let submitted) = event { activity = submitted }
        case .media(let playing):
            if playing && !mediaPlaying { activity = .media }
            if !playing && mediaPlaying { segmentUntil = reading.uptime + Self.idleTimeout }
            mediaPlaying = playing
        case .stop:
            activeUntil = nil
            segmentUntil = nil
            segmentStart = nil
            mediaPlaying = false
        case .start, .tick, .checkpoint:
            break
        }

        if mediaPlaying || reading.uptime < (activeUntil ?? -.infinity) {
            var marker = segmentMarker(at: reading.date)
            if let activity { marker.activities.insert(activity) }
            if marker.startsSegment || !marker.activities.isEmpty {
                // An event at midnight supplies the new day's flags after its state transition.
                if increments.last?.open == 0 { increments.removeLast() }
                increments.append(marker)
            }
        }
        return increments
    }

    private mutating func segmentMarker(at date: Date) -> UsageTimeIncrement {
        var marker = UsageTimeIncrement(start: date, open: 0, active: 0)
        if segmentStart.map({ Self.calendar.isDate($0, inSameDayAs: date) }) != true {
            segmentStart = date
            marker.startsSegment = true
            if mediaPlaying { marker.activities.insert(.media) }
        }
        return marker
    }

    private mutating func account(from previous: UsageTimeReading, to reading: UsageTimeReading, stopping: Bool) -> [UsageTimeIncrement] {
        let elapsed = max(0, reading.uptime - previous.uptime)
        var activeRemaining = max(0, (activeUntil ?? previous.uptime) - previous.uptime)
        var remaining = elapsed
        var cursor = previous.date
        var result: [UsageTimeIncrement] = []

        // Every positive increment belongs to one ET date and one classification. This lets the store truncate it at its daily cap.
        func appendInterval(start: Date, open: TimeInterval, wallTimeIsContinuous: Bool) {
            let active = min(activeRemaining, open)
            if active > 0 {
                let marker = segmentMarker(at: start)
                result.append(UsageTimeIncrement(start: start, open: active, active: active,
                                                 activeMedia: mediaPlaying ? active : 0,
                                                 startsSegment: marker.startsSegment, activities: marker.activities))
                activeRemaining -= active
            }
            if open > active {
                // For clock jumps, keep both portions on the preceding observed date.
                let inactiveStart = wallTimeIsContinuous ? start.addingTimeInterval(active) : start
                let inactive = open - active
                let marker = mediaPlaying ? segmentMarker(at: inactiveStart) : nil
                result.append(UsageTimeIncrement(start: inactiveStart, open: inactive, active: 0, passiveMedia: mediaPlaying ? inactive : 0,
                                                 startsSegment: marker?.startsSegment ?? false, activities: marker?.activities ?? []))
            }
        }

        if !Self.calendar.isDate(cursor, inSameDayAs: reading.date) {
            if abs(reading.date.timeIntervalSince(cursor) - elapsed) >= 1 || reading.date <= cursor {
                appendInterval(start: cursor, open: elapsed, wallTimeIsContinuous: false)
                cursor = reading.date
                remaining = 0
            } else {
                while let midnight = Self.calendar.dateInterval(of: .day, for: cursor)?.end, midnight <= reading.date {
                    let open = min(remaining, midnight.timeIntervalSince(cursor))
                    appendInterval(start: cursor, open: open, wallTimeIsContinuous: true)
                    remaining -= open
                    cursor = midnight
                }
            }
        }
        if remaining > 0 {
            let continuous = abs(reading.date.timeIntervalSince(cursor) - remaining) < 1
            appendInterval(start: cursor, open: remaining, wallTimeIsContinuous: continuous)
        } else if cursor != previous.date && !stopping {
            result.append(UsageTimeIncrement(start: cursor, open: 0, active: 0))
        }
        return result
    }
}
