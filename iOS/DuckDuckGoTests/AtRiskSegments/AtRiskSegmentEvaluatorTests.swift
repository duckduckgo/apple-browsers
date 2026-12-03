//
//  AtRiskSegmentEvaluatorTests.swift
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
import SetDefaultBrowserCore
import Testing
@testable import DuckDuckGo

private final class StubActiveDays: ActiveDaysProviding {
    var offsets: Set<Int>? = [0]
    func activeDayOffsets(now: Date) -> Set<Int>? { offsets }
}

private final class StubSearchCounts: DailySearchCountsProviding {
    var counts = Array(repeating: 0, count: 30)
    func dailySearchCounts(endingOn date: Date) -> [Int] { counts.reversed() }
}

private final class StubDefaultBrowser: DefaultBrowserStatusProviding {
    var isDefault: Bool? = false
    private(set) var callCount = 0
    func isDefaultBrowser() -> Bool? {
        callCount += 1
        return isDefault
    }
    func savedIsDefaultBrowser() -> Bool? { isDefault }
}

private final class StubSettings {
    var values: [String: Any] = [:]
}

struct AtRiskSegmentEvaluatorTests {

    private static let eastern = TimeZone(identifier: "America/New_York")!

    private let now: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        return calendar.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 12))!
    }()

    private let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.atRiskSegments])
    private let settings = StubSettings()
    private let activeDays = StubActiveDays()
    private let searchCounts = StubSearchCounts()
    private let defaultBrowser = StubDefaultBrowser()

    private func daysBeforeNow(_ days: Int) -> Date {
        now.addingTimeInterval(TimeInterval(-days * 24 * 60 * 60))
    }

    private func makeEvaluator(installedDaysAgo: Int? = 40, featureUsage: FeatureUsageProviding = StubFeatureUsage(bookmarksCount: 1)) -> AtRiskSegmentEvaluator {
        let installDate = installedDaysAgo.map(daysBeforeNow)
        let now = self.now
        let settings = self.settings
        return AtRiskSegmentEvaluator(featureFlagger: featureFlagger,
                                      thresholds: { AtRiskSegmentThresholds(settings: settings.values) },
                                      installDateProvider: { installDate },
                                      activeDays: activeDays,
                                      searchCounts: searchCounts,
                                      featureUsage: featureUsage,
                                      defaultBrowser: defaultBrowser,
                                      dateProvider: { now })
    }

    private func arrangeHighVolumeUser() {
        searchCounts.counts = AtRiskSegmentFixtures.searchCounts(earlier: 7, recent: 3)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A matching user is returned in their segment", .timeLimit(.minutes(1)))
    func matchingUserReturnsSegment() {
        arrangeHighVolumeUser()

        #expect(makeEvaluator().matchingSegments() == [.highVolume])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The experiment flag off returns no segments", .timeLimit(.minutes(1)))
    func flagOffReturnsEmpty() {
        arrangeHighVolumeUser()
        featureFlagger.enabledFeatureFlags = []

        #expect(makeEvaluator().matchingSegments() == [])
        #expect(defaultBrowser.callCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The experiment flag turning off while the app runs returns no segments", .timeLimit(.minutes(1)))
    func flagTurnedOffWhileRunningReturnsEmpty() {
        arrangeHighVolumeUser()
        let evaluator = makeEvaluator()
        #expect(evaluator.matchingSegments() == [.highVolume])

        featureFlagger.enabledFeatureFlags = []

        #expect(evaluator.matchingSegments() == [])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Installed 27 days ago doesn't qualify, 28 days does", .timeLimit(.minutes(1)))
    func installAgeThreshold() {
        arrangeHighVolumeUser()

        #expect(makeEvaluator(installedDaysAgo: 27).matchingSegments() == [])
        #expect(defaultBrowser.callCount == 0)
        #expect(makeEvaluator(installedDaysAgo: 28).matchingSegments() == [.highVolume])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A missing install date is unknown", .timeLimit(.minutes(1)))
    func missingInstallDateIsUnknown() {
        arrangeHighVolumeUser()

        #expect(makeEvaluator(installedDaysAgo: nil).matchingSegments() == nil)
        #expect(defaultBrowser.callCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Missing activity history is unknown", .timeLimit(.minutes(1)))
    func missingActiveDaysIsUnknown() {
        arrangeHighVolumeUser()
        activeDays.offsets = nil

        #expect(makeEvaluator().matchingSegments() == nil)
        #expect(defaultBrowser.callCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Default browser status isn't checked when no segment matches", .timeLimit(.minutes(1)))
    func defaultBrowserNotCheckedWhenNoRuleMatches() {
        _ = makeEvaluator().matchingSegments()

        #expect(defaultBrowser.callCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Unknown default browser status excludes the user", .timeLimit(.minutes(1)))
    func defaultBrowserUnknownExcludes() {
        arrangeHighVolumeUser()
        defaultBrowser.isDefault = nil

        #expect(makeEvaluator().matchingSegments() == [])
    }

    @available(iOS 16, macOS 13, *)
    @Test("DuckDuckGo as the default browser excludes the user", .timeLimit(.minutes(1)))
    func defaultBrowserTrueExcludes() {
        arrangeHighVolumeUser()
        defaultBrowser.isDefault = true

        #expect(makeEvaluator().matchingSegments() == [])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A remote threshold change applies on the next check", .timeLimit(.minutes(1)))
    func remoteThresholdChangeAppliesNextCall() {
        arrangeHighVolumeUser()
        let evaluator = makeEvaluator()
        #expect(evaluator.matchingSegments() == [.highVolume])

        settings.values = ["highVolumeEarlierMinSearchesPerDay": 8]

        #expect(evaluator.matchingSegments() == [])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Every matching segment is returned", .timeLimit(.minutes(1)))
    func returnsAllMatchingSegments() {
        arrangeHighVolumeUser()
        activeDays.offsets = AtRiskSegmentFixtures.activeDays(recent: [0, 4, 8, 12])

        let segments = makeEvaluator(featureUsage: StubFeatureUsage()).matchingSegments()

        #expect(segments == [.daily, .weekly, .highVolume, .singleUse])
    }
}

private final class StubDefaultBrowserManager: DefaultBrowserManaging {
    var result: DefaultBrowserInfoResult = .failure(.notSupportedOnCurrentOSVersion)
    private(set) var callCount = 0
    func defaultBrowserInfo() -> DefaultBrowserInfoResult {
        callCount += 1
        return result
    }
}

private final class StubDefaultBrowserContextStorage: DefaultBrowserContextStorage {
    var defaultBrowserContext: DefaultBrowserContext?
}

struct DefaultBrowserStatusProviderTests {

    private let manager = StubDefaultBrowserManager()
    private let storage = StubDefaultBrowserContextStorage()

    private func context(isDefault: Bool) -> DefaultBrowserContext {
        DefaultBrowserContext(isDefaultBrowser: isDefault,
                              lastSuccessfulCheckDate: 0,
                              lastAttemptedCheckDate: 0,
                              numberOfTimesChecked: 1,
                              nextRetryAvailableDate: nil)
    }

    private func makeProvider() -> DefaultBrowserStatusProvider {
        DefaultBrowserStatusProvider(manager: manager, storage: storage)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A saved answer is used without asking the system", .timeLimit(.minutes(1)), arguments: [true, false])
    func savedAnswerSkipsSystemCheck(isDefault: Bool) {
        storage.defaultBrowserContext = context(isDefault: isDefault)
        manager.result = .success(newInfo: context(isDefault: !isDefault))

        #expect(makeProvider().isDefaultBrowser() == isDefault)
        #expect(manager.callCount == 0)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With no saved answer, the system is asked", .timeLimit(.minutes(1)))
    func noSavedAnswerAsksSystem() {
        manager.result = .success(newInfo: context(isDefault: false))

        #expect(makeProvider().isDefaultBrowser() == false)
        #expect(manager.callCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("When rate-limited with no saved answer, the status is unknown", .timeLimit(.minutes(1)))
    func rateLimitedWithoutSavedAnswer() {
        manager.result = .failure(.rateLimitReached(updatedStoredInfo: nil))

        #expect(makeProvider().isDefaultBrowser() == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unsupported OS leaves the status unknown", .timeLimit(.minutes(1)))
    func unsupportedOS() {
        manager.result = .failure(.notSupportedOnCurrentOSVersion)

        #expect(makeProvider().isDefaultBrowser() == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unknown error leaves the status unknown", .timeLimit(.minutes(1)))
    func unknownError() {
        manager.result = .failure(.unknownError(NSError(domain: "test", code: 1)))

        #expect(makeProvider().isDefaultBrowser() == nil)
    }
}

struct ActiveDaysProviderTests {

    private static let eastern = TimeZone(identifier: "America/New_York")!

    private let userDefaults = UserDefaults(suiteName: UUID().uuidString)!
    private let installDate: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        return calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
    }()

    private func atb(dayIndex: Int) -> Atb {
        let total = 400 * 7 + dayIndex
        return Atb(version: "v\(total / 7)-\(total % 7 + 1)", updateVersion: nil)
    }

    private func date(daysAfterInstall days: Int) -> Date {
        installDate.addingTimeInterval(TimeInterval(days * 24 * 60 * 60))
    }

    private func makeProvider(appUseAtbs: [Atb], hasAtbOffset: Bool = true) -> ActiveDaysProvider {
        let usageStorage = UsageSegmentationStorage(keyValueStore: userDefaults)
        usageStorage.appUseAtbs = appUseAtbs
        let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys> = InMemoryThrowingKeyValueStore().throwingKeyedStoring()
        if hasAtbOffset {
            try? storage.set(AtRiskSegmentCalendar.atbOffset(atb: atb(dayIndex: 0), receivedAt: installDate), for: \.atbOffset)
        }
        return ActiveDaysProvider(storage: storage, usageSegmentationStorage: usageStorage)
    }

    private func makeProvider(appUseDayIndexes: [Int], hasAtbOffset: Bool = true) -> ActiveDaysProvider {
        makeProvider(appUseAtbs: appUseDayIndexes.map(atb(dayIndex:)), hasAtbOffset: hasAtbOffset)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Active days are counted back from today", .timeLimit(.minutes(1)))
    func offsetsFromToday() {
        let provider = makeProvider(appUseDayIndexes: [0, 30, 38, 39, 40])

        #expect(provider.activeDayOffsets(now: date(daysAfterInstall: 40)) == [0, 1, 2, 10])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Today counts as active even before today's record is stored", .timeLimit(.minutes(1)))
    func todayAlwaysActive() {
        let provider = makeProvider(appUseDayIndexes: [0, 35])

        #expect(provider.activeDayOffsets(now: date(daysAfterInstall: 40)) == [0, 5])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Days older than 27 days are dropped", .timeLimit(.minutes(1)))
    func dropsOldDays() {
        let provider = makeProvider(appUseDayIndexes: [0, 12, 13])

        #expect(provider.activeDayOffsets(now: date(daysAfterInstall: 40)) == [0, 27])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The ATB offset is the same whichever day it's learned", .timeLimit(.minutes(1)))
    func atbOffsetIsTheSameEveryDay() {
        let learnedOnInstall = AtRiskSegmentCalendar.atbOffset(atb: atb(dayIndex: 0), receivedAt: installDate)

        for day in [1, 37, 400] {
            #expect(AtRiskSegmentCalendar.atbOffset(atb: atb(dayIndex: day), receivedAt: date(daysAfterInstall: day)) == learnedOnInstall)
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A generalised first ATB doesn't shift the active days", .timeLimit(.minutes(1)))
    func generalisedFirstAtb() {
        // Installed on day 3 of week 400, generalised by the server to day 1 of that week.
        let generalised = Atb(version: "v400-1", updateVersion: nil)
        let provider = makeProvider(appUseAtbs: [generalised] + [32, 38, 39, 40].map(atb(dayIndex:)))

        #expect(provider.activeDayOffsets(now: date(daysAfterInstall: 40)) == [0, 1, 2, 8])
    }

    @available(iOS 16, macOS 13, *)
    @Test("No ATB offset or no activity history means unknown", .timeLimit(.minutes(1)))
    func missingDataIsUnknown() {
        #expect(makeProvider(appUseDayIndexes: [0, 10], hasAtbOffset: false).activeDayOffsets(now: date(daysAfterInstall: 40)) == nil)
        #expect(makeProvider(appUseDayIndexes: []).activeDayOffsets(now: date(daysAfterInstall: 40)) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A latest ATB after today means unknown", .timeLimit(.minutes(1)))
    func latestAtbAfterTodayIsUnknown() {
        let provider = makeProvider(appUseDayIndexes: [0, 39, 40])

        #expect(provider.activeDayOffsets(now: date(daysAfterInstall: 39)) == nil)
    }
}
