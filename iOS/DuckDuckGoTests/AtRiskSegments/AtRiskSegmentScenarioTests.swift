//
//  AtRiskSegmentScenarioTests.swift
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

import BrowserServicesKit
import Core
import FeatureFlags_iOS
import Foundation
@_spi(Testing) import Persistence
import Testing
@testable import DuckDuckGo

private struct NotDefaultBrowser: DefaultBrowserStatusProviding {
    func isDefaultBrowser() -> Bool? { false }
    func savedIsDefaultBrowser() -> Bool? { false }
}

struct AtRiskSegmentScenarioTests {

    private static let eastern = TimeZone(identifier: "America/New_York")!
    private static let daysSinceInstall = 40

    private let userDefaults = UserDefaults(suiteName: UUID().uuidString)!
    private let installDate: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        return calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
    }()

    private var now: Date {
        date(daysBeforeToday: 0)
    }

    private func date(day: Int) -> Date {
        installDate.addingTimeInterval(TimeInterval(day * 24 * 60 * 60))
    }

    private func date(daysBeforeToday offset: Int) -> Date {
        date(day: Self.daysSinceInstall - offset)
    }

    private func atb(day: Int) -> Atb {
        let total = 400 * 7 + day
        return Atb(version: "v\(total / 7)-\(total % 7 + 1)", updateVersion: nil)
    }

    private func atb(daysBeforeToday offset: Int) -> Atb {
        atb(day: Self.daysSinceInstall - offset)
    }

    private func recordAppUse(daysBeforeToday offsets: [Int]) {
        let storage = UsageSegmentationStorage(keyValueStore: userDefaults)
        storage.appUseAtbs = [atb(daysBeforeToday: Self.daysSinceInstall)] + offsets.sorted(by: >).map(atb(daysBeforeToday:))
    }

    /// Adds app-use days, counted from the install day, to the history that is already stored.
    private func recordAppUse(days: [Int]) {
        let storage = UsageSegmentationStorage(keyValueStore: userDefaults)
        if storage.appUseAtbs.isEmpty {
            storage.appUseAtbs = [atb(day: 0)]
        }
        storage.appUseAtbs += days.filter { $0 > 0 }.map(atb(day:))
    }

    private func recordSearches(_ count: Int, days: ClosedRange<Int>) {
        let store = SearchCountStore(userDefaults: userDefaults)
        for day in days {
            for _ in 0..<count {
                store.recordSearch(at: date(day: day))
            }
        }
    }

    private func recordSearches(_ count: Int, daysBeforeToday offsets: ClosedRange<Int>) {
        let store = SearchCountStore(userDefaults: userDefaults)
        for offset in offsets.reversed() {
            for _ in 0..<count {
                store.recordSearch(at: date(daysBeforeToday: offset))
            }
        }
    }

    private func evaluate(featureUsage: FeatureUsageProviding = StubFeatureUsage(bookmarksCount: 1),
                          now: Date? = nil,
                          installDate: Date? = nil,
                          defaults: UserDefaults? = nil) -> Set<AtRiskSegment>? {
        let installDate = installDate ?? self.installDate
        let now = now ?? self.now
        let userDefaults = defaults ?? self.userDefaults
        let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys> = InMemoryThrowingKeyValueStore().throwingKeyedStoring()
        try? storage.set(AtRiskSegmentCalendar.atbOffset(atb: atb(day: 0), receivedAt: self.installDate), for: \.atbOffset)
        return AtRiskSegmentEvaluator(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.atRiskSegments]),
                                      thresholds: { AtRiskSegmentThresholds(settings: [:]) },
                                      installDateProvider: { installDate },
                                      activeDays: ActiveDaysProvider(storage: storage,
                                                                     usageSegmentationStorage: UsageSegmentationStorage(keyValueStore: userDefaults)),
                                      searchCounts: SearchCountStore(userDefaults: userDefaults),
                                      featureUsage: featureUsage,
                                      defaultBrowser: NotDefaultBrowser(),
                                      dateProvider: { now }).matchingSegments()
    }

    @available(iOS 16, macOS 13, *)
    @Test("A daily user who now opens the app every 4 days is daily and weekly", .timeLimit(.minutes(1)))
    func dailyScenario() {
        recordAppUse(daysBeforeToday: Array(14...27) + [4, 8, 12])

        #expect(evaluate() == [.daily, .weekly])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A weekly user whose activity dropped is weekly only", .timeLimit(.minutes(1)))
    func weeklyScenario() {
        recordAppUse(daysBeforeToday: [14, 15, 16, 17, 21, 22, 23, 24, 5, 9])

        #expect(evaluate() == [.weekly])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A heavy searcher whose searches dropped is high volume", .timeLimit(.minutes(1)))
    func highVolumeScenario() {
        recordAppUse(daysBeforeToday: Array(AtRiskSegmentWindow.all))
        recordSearches(7, daysBeforeToday: AtRiskSegmentWindow.earlier)
        recordSearches(3, daysBeforeToday: AtRiskSegmentWindow.recent)

        #expect(evaluate() == [.highVolume])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A user who never used a listed feature is single use", .timeLimit(.minutes(1)))
    func singleUseScenario() {
        recordAppUse(daysBeforeToday: Array(AtRiskSegmentWindow.all))

        #expect(evaluate(featureUsage: StubFeatureUsage()) == [.singleUse])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Partial search history after release counts missing days as zero", .timeLimit(.minutes(1)))
    func highVolumeNotMatchedWithPartialHistory() {
        recordAppUse(daysBeforeToday: Array(AtRiskSegmentWindow.all))
        recordSearches(16, daysBeforeToday: 14...19)
        recordSearches(1, daysBeforeToday: AtRiskSegmentWindow.recent)

        #expect(evaluate()?.contains(.highVolume) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A user is re-evaluated as their use changes over time", .timeLimit(.minutes(1)))
    func segmentsChangeOverTime() {
        // Every day until day 28, then every 4 days.
        recordAppUse(days: Array(0...28) + [30, 34, 38, 42])
        #expect(evaluate(now: date(day: 42)) == [.daily, .weekly])

        // Back to every day: no segment.
        recordAppUse(days: Array(43...56))
        #expect(evaluate(now: date(day: 56)) == [])

        // Still every day, but searches drop from a high volume to a low one: high volume only.
        recordAppUse(days: Array(57...84))
        recordSearches(7, days: 57...70)
        recordSearches(3, days: 71...84)
        #expect(evaluate(now: date(day: 84)) == [.highVolume])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A reinstalled user starts again without their earlier history", .timeLimit(.minutes(1)))
    func reinstallStartsAgain() {
        recordAppUse(daysBeforeToday: Array(14...27) + [4, 8, 12])
        #expect(evaluate() == [.daily, .weekly])

        let reinstalled = UserDefaults(suiteName: UUID().uuidString)!
        UsageSegmentationStorage(keyValueStore: reinstalled).appUseAtbs = [atb(day: 37), atb(day: 38), atb(day: 39)]

        #expect(evaluate(installDate: date(day: 37), defaults: reinstalled) == [])
    }
}
