//
//  SearchCountStoreTests.swift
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
import Testing
@testable import DuckDuckGo

final class SearchCountStoreTests {

    private static let eastern = TimeZone(identifier: "America/New_York")!

    private let suiteName = UUID().uuidString
    private let userDefaults: UserDefaults

    init() {
        userDefaults = UserDefaults(suiteName: suiteName)!
    }

    deinit {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func makeStore() -> SearchCountStore {
        SearchCountStore(userDefaults: userDefaults)
    }

    private func easternDate(day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.eastern
        return calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    @available(iOS 16, macOS 13, *)
    @Test("Searches on the same day add up", .timeLimit(.minutes(1)))
    func recordsMultipleSearchesOnSameDay() {
        let store = makeStore()
        let day = easternDate(day: 1)

        store.recordSearch(at: day)
        store.recordSearch(at: day)
        store.recordSearch(at: day)

        let counts = store.dailySearchCounts(endingOn: day)
        #expect(counts.count == 30)
        #expect(counts.last == 3)
        #expect(counts.dropLast().allSatisfy { $0 == 0 })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Days without searches read as zero", .timeLimit(.minutes(1)))
    func fillsMissingDaysWithZero() {
        let store = makeStore()

        store.recordSearch(at: easternDate(day: 1))
        store.recordSearch(at: easternDate(day: 1))
        store.recordSearch(at: easternDate(day: 4))

        let counts = store.dailySearchCounts(endingOn: easternDate(day: 4))
        #expect(Array(counts.suffix(4)) == [2, 0, 0, 1])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Days after the last search up to the requested day read as zero", .timeLimit(.minutes(1)))
    func readsZeroUpToRequestedDay() {
        let store = makeStore()

        store.recordSearch(at: easternDate(day: 1))

        let counts = store.dailySearchCounts(endingOn: easternDate(day: 6))
        #expect(counts.count == 30)
        #expect(Array(counts.suffix(6)) == [1, 0, 0, 0, 0, 0])
    }

    @available(iOS 16, macOS 13, *)
    @Test("In the first 28 days after release, each recorded day lands on its own date", .timeLimit(.minutes(1)))
    func firstDaysAfterReleaseAlignByDate() {
        let store = makeStore()
        func expected(endingOnDay endDay: Int, _ countsByDay: [Int: Int]) -> [Int] {
            (0..<30).map { index in countsByDay[endDay - (29 - index)] ?? 0 }
        }

        store.recordSearch(at: easternDate(day: 1))
        store.recordSearch(at: easternDate(day: 1))
        #expect(store.dailySearchCounts(endingOn: easternDate(day: 1)) == expected(endingOnDay: 1, [1: 2]))

        store.recordSearch(at: easternDate(day: 10))
        #expect(store.dailySearchCounts(endingOn: easternDate(day: 27)) == expected(endingOnDay: 27, [1: 2, 10: 1]))

        store.recordSearch(at: easternDate(day: 28))
        store.recordSearch(at: easternDate(day: 28))
        store.recordSearch(at: easternDate(day: 28))
        #expect(store.dailySearchCounts(endingOn: easternDate(day: 28)) == expected(endingOnDay: 28, [1: 2, 10: 1, 28: 3]))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Days older than 30 days are dropped", .timeLimit(.minutes(1)))
    func dropsDaysOlderThan30() {
        let store = makeStore()

        store.recordSearch(at: easternDate(day: 1))
        store.recordSearch(at: easternDate(day: 31))

        let counts = store.dailySearchCounts(endingOn: easternDate(day: 31))
        #expect(counts.first == 0)
        #expect(counts.last == 1)
        #expect(counts.reduce(0, +) == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A search after a long absence leaves only that day's count", .timeLimit(.minutes(1)))
    func longAbsenceLeavesOnlyToday() {
        let store = makeStore()
        let later = easternDate(day: 1).addingTimeInterval(45 * 24 * 60 * 60)

        for _ in 0..<5 {
            store.recordSearch(at: easternDate(day: 1))
        }
        store.recordSearch(at: later)

        let counts = store.dailySearchCounts(endingOn: later)
        #expect(counts.reduce(0, +) == 1)
        #expect(counts.last == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Days are split at midnight Eastern time", .timeLimit(.minutes(1)))
    func usesEasternDayBoundaries() {
        let store = makeStore()
        let beforeMidnight = easternDate(day: 1, hour: 23, minute: 59)
        let afterMidnight = easternDate(day: 2, hour: 0, minute: 1)

        store.recordSearch(at: beforeMidnight)
        store.recordSearch(at: afterMidnight)

        let counts = store.dailySearchCounts(endingOn: afterMidnight)
        #expect(Array(counts.suffix(2)) == [1, 1])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A search after the clock is set back counts on the corrected day", .timeLimit(.minutes(1)))
    func clockSetBackCountsOnCorrectedDay() {
        let store = makeStore()

        store.recordSearch(at: easternDate(day: 1))
        store.recordSearch(at: easternDate(day: 10))
        store.recordSearch(at: easternDate(day: 5))
        store.recordSearch(at: easternDate(day: 6))

        let counts = store.dailySearchCounts(endingOn: easternDate(day: 6))
        #expect(counts[29] == 1)
        #expect(counts[28] == 1)
        #expect(counts[24] == 1)
        #expect(counts.reduce(0, +) == 3)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Deleting clears every day", .timeLimit(.minutes(1)))
    func deleteAllClearsData() {
        let store = makeStore()
        store.recordSearch(at: easternDate(day: 1))
        store.recordSearch(at: easternDate(day: 2))

        store.deleteAll()

        #expect(store.dailySearchCounts(endingOn: easternDate(day: 2)).allSatisfy { $0 == 0 })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Counts persist across store instances", .timeLimit(.minutes(1)))
    func persistsAcrossInstances() {
        makeStore().recordSearch(at: easternDate(day: 1))
        makeStore().recordSearch(at: easternDate(day: 1))

        #expect(makeStore().dailySearchCounts(endingOn: easternDate(day: 1)).last == 2)
    }
}
