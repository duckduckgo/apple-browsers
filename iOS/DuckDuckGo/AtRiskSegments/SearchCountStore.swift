//
//  SearchCountStore.swift
//  DuckDuckGo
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
import FoundationExtensions

protocol DailySearchCountsProviding {
    func dailySearchCounts(endingOn date: Date) -> [Int]
}

protocol SearchCountStoring {
    func recordSearch(at date: Date)
    func deleteAll()
}

protocol SearchCountDebugWriting {
    /// `counts` are daily counts, oldest first, ending on `date`.
    func replaceCounts(_ counts: [Int], endingOn date: Date)
}

final class SearchCountStore: DailySearchCountsProviding, SearchCountStoring, SearchCountDebugWriting {

    static let numberOfDays = 30

    private static let storageKey = "com.duckduckgo.ios.atRiskSegments.searchCounts"

    private struct StoredCounts: Codable {
        let counts: RollingArray<Int>
        let lastDay: Date
    }

    private let userDefaults: UserDefaults
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    func recordSearch(at date: Date) {
        let today = calendar.startOfDay(for: date)
        guard let stored = load() else {
            save(StoredCounts(counts: makeCounts(endingWith: 1), lastDay: today))
            return
        }

        let daysSinceLastDay = days(from: stored.lastDay, to: today)
        guard daysSinceLastDay >= 0 else {
            let counts = RollingArray<Int>(capacity: Self.numberOfDays)
            dailySearchCounts(endingOn: today).forEach { counts.append($0) }
            counts[counts.lastIndex] = (counts.last ?? 0) + 1
            save(StoredCounts(counts: counts, lastDay: today))
            return
        }
        guard daysSinceLastDay > 0 else {
            stored.counts[stored.counts.lastIndex] = (stored.counts.last ?? 0) + 1
            save(stored)
            return
        }

        for _ in 1..<min(daysSinceLastDay, Self.numberOfDays + 1) {
            stored.counts.append(0)
        }
        stored.counts.append(1)
        save(StoredCounts(counts: stored.counts, lastDay: today))
    }

    func deleteAll() {
        userDefaults.removeObject(forKey: Self.storageKey)
    }

    func replaceCounts(_ counts: [Int], endingOn date: Date) {
        let rolling = RollingArray<Int>(capacity: Self.numberOfDays)
        counts.suffix(Self.numberOfDays).forEach(rolling.append)
        save(StoredCounts(counts: rolling, lastDay: calendar.startOfDay(for: date)))
    }

    func dailySearchCounts(endingOn date: Date) -> [Int] {
        var result = Array(repeating: 0, count: Self.numberOfDays)
        guard let stored = load() else { return result }

        let offsetOfLastDay = days(from: stored.lastDay, to: calendar.startOfDay(for: date))
        for (index, value) in stored.counts.values.enumerated() {
            guard case .value(let count) = value else { continue }
            let daysBeforeLastDay = stored.counts.lastIndex - index
            let resultIndex = Self.numberOfDays - 1 - offsetOfLastDay - daysBeforeLastDay
            if result.indices.contains(resultIndex) {
                result[resultIndex] = count
            }
        }
        return result
    }

    private func makeCounts(endingWith value: Int) -> RollingArray<Int> {
        let counts = RollingArray<Int>(capacity: Self.numberOfDays)
        counts.append(value)
        return counts
    }

    private func days(from start: Date, to end: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
    }

    private func load() -> StoredCounts? {
        guard let data = userDefaults.data(forKey: Self.storageKey) else { return nil }
        return try? JSONDecoder().decode(StoredCounts.self, from: data)
    }

    private func save(_ stored: StoredCounts) {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        userDefaults.set(data, forKey: Self.storageKey)
    }
}
