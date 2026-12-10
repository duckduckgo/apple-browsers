//
//  AtRiskSegmentAdversaryTests.swift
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

import Bookmarks
import BrowserServicesKit
import BrowserServicesKitTestsUtils
import Core
import CoreData
import DataBrokerProtection_iOS
import DDGSync
import FeatureFlags_iOS
import Foundation
@_spi(Testing) import Persistence
import PixelKit
import Subscription
import Testing
@testable import DuckDuckGo

// Adversarial repros for the at-risk segments stack. Each test drives the real monitor, evaluator,
// ActiveDaysProvider, SearchCountStore/SearchCountMonitor and a real PixelKit (in-memory dedup store).

private let searchNotification = Notification.Name("com.duckduckgo.attributedMetric.userDidPerformDDGSearch")

private final class ForwardingFeatureUsage: FeatureUsageProviding {
    var base: FeatureUsageProviding = StubFeatureUsage(bookmarksCount: 1)
    var onRead: (() -> Void)?
    var bookmarksCount: Int { onRead?(); return base.bookmarksCount }
    var isSyncEnabled: Bool { base.isSyncEnabled }
    var isSubscriber: Bool { base.isSubscriber }
    var hasUsedDuckPlayer: Bool { base.hasUsedDuckPlayer }
    var didActivateFreemiumPIR: Bool { base.didActivateFreemiumPIR }
    var hasUsedDuckAI: Bool { base.hasUsedDuckAI }
    var hasUsedPasswords: Bool? { base.hasUsedPasswords }
    var isEmailProtectionSignedIn: Bool? { base.isEmailProtectionSignedIn }
    var hasTappedAddToDock: Bool? { base.hasTappedAddToDock }
}

private struct ClosureDefaultBrowser: DefaultBrowserStatusProviding {
    let value: () -> Bool?
    func isDefaultBrowser() -> Bool? { value() }
    func savedIsDefaultBrowser() -> Bool? { value() }
}

private final class Harness {
    static let eastern = TimeZone(identifier: "America/New_York")!
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        return calendar
    }()

    let installDay: Date
    var now: Date
    let featureFlagger: MockFeatureFlagger
    let userDefaults = UserDefaults(suiteName: UUID().uuidString)!
    let monitorStore = InMemoryThrowingKeyValueStore()
    let pixelStore = InMemoryThrowingKeyValueStore()
    let notificationCenter = NotificationCenter()
    let featureUsage = ForwardingFeatureUsage()
    lazy var storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys> = monitorStore.throwingKeyedStoring()
    lazy var searchCountStore = SearchCountStore(userDefaults: userDefaults)
    lazy var usageSegmentation = UsageSegmentationStorage(keyValueStore: userDefaults)

    lazy var installDateProvider: () -> Date? = { [unowned self] in installDay }
    var isDefaultBrowser: Bool? = false
    var deferEvaluations = false
    var pending: [() -> Void] = []
    var evaluationCount = 0
    var sentPixels: [(name: String, parameters: [String: String])] = []

    private(set) var pixelKit: PixelKit!
    private(set) var monitor: AtRiskSegmentMonitor!
    private(set) var searchCountMonitor: SearchCountMonitor!

    init(flags: [FeatureFlag], installDay: Date = Harness.date(2026, 1, 1, 12)) {
        self.installDay = installDay
        self.now = installDay
        featureFlagger = MockFeatureFlagger(enabledFeatureFlags: flags)
        launch(appVersion: "7.200.0")
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Noon (or the given time) on the Eastern day `n` days after install.
    func day(_ n: Int, hour: Int = 12, minute: Int = 0) -> Date {
        let start = Self.calendar.date(byAdding: .day, value: n, to: Self.calendar.startOfDay(for: installDay))!
        return Self.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)!
    }

    func dayIndex(of date: Date) -> Int {
        AtRiskSegmentCalendar.days(from: installDay, to: date)
    }

    func atb(forDay n: Int) -> Atb {
        let total = 400 * 7 + n
        return Atb(version: "v\(total / 7)-\(total % 7 + 1)", updateVersion: nil)
    }

    /// A fresh process: new PixelKit (same persisted dedup store), new monitor, new search count monitor.
    func launch(appVersion: String) {
        pixelKit = PixelKit(dryRun: false,
                            appVersion: appVersion,
                            session: UUID().uuidString,
                            defaultHeaders: [:],
                            defaults: pixelStore) { [unowned self] name, _, parameters, _, _, onComplete in
            sentPixels.append((name, parameters))
            onComplete(false, nil)
        }
        let evaluator = AtRiskSegmentEvaluator(featureFlagger: featureFlagger,
                                               thresholds: { AtRiskSegmentThresholds(settings: [:]) },
                                               installDateProvider: { [unowned self] in installDateProvider() },
                                               activeDays: ActiveDaysProvider(storage: storage, usageSegmentationStorage: usageSegmentation),
                                               searchCounts: searchCountStore,
                                               featureUsage: featureUsage,
                                               defaultBrowser: ClosureDefaultBrowser { [unowned self] in isDefaultBrowser },
                                               dateProvider: { [unowned self] in now })
        monitor = AtRiskSegmentMonitor(featureFlagger: featureFlagger,
                                       storage: storage,
                                       matchingSegments: { [unowned self] in evaluationCount += 1; return evaluator.matchingSegments() },
                                       pixelFiring: pixelKit,
                                       scheduleEvaluation: { [unowned self] work in
                                           if deferEvaluations { pending.append(work) } else { work() }
                                       },
                                       dateProvider: { [unowned self] in now },
                                       notificationCenter: notificationCenter)
        searchCountMonitor = SearchCountMonitor(store: searchCountStore,
                                                featureFlagger: featureFlagger,
                                                notificationCenter: notificationCenter,
                                                dateProvider: { [unowned self] in now })
    }

    func setFlags(_ flags: [FeatureFlag]) {
        featureFlagger.enabledFeatureFlags = flags
        featureFlagger.triggerUpdate()
    }

    /// Adds app-use ATBs as `UsageSegmentation` stores them when StatisticsLoader receives them.
    func recordAppUse(days: [Int]) {
        let existing = usageSegmentation.appUseAtbs
        usageSegmentation.appUseAtbs = existing + days.sorted().map(atb(forDay:))
    }

    /// What StatisticsLoader posts after a successful app-use ATB refresh.
    func receiveAppUseAtb(day n: Int) {
        notificationCenter.post(name: .appUseDAU, object: nil, userInfo: [StatisticsLoader.atbUserInfoKey: atb(forDay: n).version])
    }

    func foreground() {
        monitor.evaluateIfNeeded()
    }

    func runPending() {
        let work = pending
        pending = []
        work.forEach { $0() }
    }

    func search(_ count: Int, onDays days: ClosedRange<Int>) {
        let saved = now
        for n in days {
            now = day(n)
            for _ in 0..<count { notificationCenter.post(name: searchNotification, object: nil) }
        }
        now = saved
    }

    var lastEvaluationDate: Date? { try? storage.value(for: \.lastEvaluationDate) }
    var atbOffset: Int? { try? storage.value(for: \.atbOffset) }

    var pixelSummary: [String] {
        sentPixels.map { pixel in
            let name = pixel.name.contains("first-entered") ? "first-entered" : (pixel.name.contains("entered") ? "entered" : pixel.name)
            let value = pixel.parameters["segments"] ?? pixel.parameters["segment"] ?? ""
            return "\(name):\(value)"
        }
    }

    /// Daily user until day 26, then every 4 days: daily + weekly at day 40 (see AtRiskSegmentScenarioTests).
    static let droppedUserDays = Array(0...26) + [28, 32, 36, 40]
}

@MainActor
struct AtRiskSegmentAdversaryTests {

    // MARK: - Flag transitions

    @available(iOS 16, macOS 13, *)
    @Test("on > off > on in one monitor: nothing runs while off, pixels don't repeat when back on", .timeLimit(.minutes(1)))
    func flagOnOffOn() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Harness.droppedUserDays)
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(harness.pixelSummary == ["first-entered:daily,weekly", "entered:daily", "entered:weekly"])
        #expect(harness.lastEvaluationDate == harness.day(40))
        let offsetWhileOn = harness.atbOffset

        // Off on day 41: ATB arrives, foregrounds happen.
        harness.setFlags([])
        harness.now = harness.day(41)
        harness.recordAppUse(days: [41])
        harness.receiveAppUseAtb(day: 41)
        harness.foreground()
        harness.foreground()
        #expect(harness.evaluationCount == 1)
        #expect(harness.lastEvaluationDate == harness.day(40))
        #expect(harness.atbOffset == offsetWhileOn)
        #expect(harness.sentPixels.count == 3)

        // Back on the same day: evaluates once, sends nothing new.
        harness.setFlags([.atRiskSegments])
        harness.foreground()
        harness.foreground()
        #expect(harness.evaluationCount == 2)
        #expect(harness.sentPixels.count == 3)

        // Later, a new segment appears: only `entered` for it.
        harness.featureUsage.base = StubFeatureUsage()
        harness.now = harness.day(44)
        harness.recordAppUse(days: [44])
        harness.foreground()
        #expect(harness.pixelSummary == ["first-entered:daily,weekly", "entered:daily", "entered:weekly", "entered:single_use"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("off > on > off in one monitor: no offset learned while off, evaluation waits for the ATB", .timeLimit(.minutes(1)))
    func flagOffOnOff() {
        let harness = Harness(flags: [])
        harness.recordAppUse(days: Harness.droppedUserDays)
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(harness.evaluationCount == 0)
        #expect(harness.atbOffset == nil)
        #expect(harness.lastEvaluationDate == nil)

        harness.setFlags([.atRiskSegments])
        harness.foreground()
        // Offset unknown: fail closed, retry allowed.
        #expect(harness.evaluationCount == 1)
        #expect(harness.sentPixels.isEmpty)
        #expect(harness.lastEvaluationDate == nil)

        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(harness.evaluationCount == 2)
        #expect(harness.pixelSummary == ["first-entered:daily,weekly", "entered:daily", "entered:weekly"])

        harness.setFlags([])
        harness.now = harness.day(41)
        harness.receiveAppUseAtb(day: 41)
        harness.foreground()
        #expect(harness.evaluationCount == 2)
        #expect(harness.lastEvaluationDate == harness.day(40))
        #expect(harness.sentPixels.count == 3)
    }

    // MARK: - Flag flips mid-evaluation

    @available(iOS 16, macOS 13, *)
    @Test("Flag turned off after scheduling, before the work runs: no pixel", .timeLimit(.minutes(1)))
    func flagOffBeforeQueuedWorkRuns() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Harness.droppedUserDays)
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.deferEvaluations = true
        harness.foreground()
        harness.setFlags([])
        harness.runPending()
        #expect(harness.sentPixels.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Flag off during the queued work, back on the same day: the user is evaluated that day", .timeLimit(.minutes(1)))
    func flagOffDuringWorkThenOnSameDay() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Harness.droppedUserDays)
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.deferEvaluations = true
        harness.foreground()
        harness.setFlags([])
        harness.runPending()

        harness.setFlags([.atRiskSegments])
        harness.now = harness.day(40, hour: 18)
        harness.foreground()
        harness.runPending()
        #expect(harness.pixelSummary == ["first-entered:daily,weekly", "entered:daily", "entered:weekly"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Flag turned off while the evaluator is reading inputs: no pixel is sent", .timeLimit(.minutes(1)))
    func flagOffWhileReadingInputs() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Harness.droppedUserDays)
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.featureUsage.onRead = { harness.featureFlagger.enabledFeatureFlags = [] }
        harness.foreground()
        #expect(harness.featureFlagger.enabledFeatureFlags.isEmpty)
        #expect(harness.sentPixels.isEmpty, "pixels sent after the flag turned off: \(harness.pixelSummary)")
    }

    // MARK: - Two foregrounds

    @available(iOS 16, macOS 13, *)
    @Test("Two foregrounds before the first evaluation finishes: one evaluation, one set of pixels", .timeLimit(.minutes(1)))
    func twoQuickForegrounds() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Harness.droppedUserDays)
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.deferEvaluations = true
        harness.foreground()
        harness.foreground()
        #expect(harness.pending.count == 1)
        harness.runPending()
        harness.foreground()
        harness.runPending()
        #expect(harness.evaluationCount == 1)
        #expect(harness.sentPixels.count == 3)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A late unknown result from yesterday doesn't roll back today's evaluation date", .timeLimit(.minutes(1)))
    func lateUnknownResultAcrossMidnight() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Array(0...40))
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.deferEvaluations = true
        var installDateReads = 0
        harness.installDateProvider = {
            installDateReads += 1
            return installDateReads == 1 ? nil : harness.installDay
        }
        harness.now = harness.day(40, hour: 23, minute: 59)
        harness.foreground()                     // A: in flight
        harness.now = harness.day(41, hour: 0, minute: 1)
        harness.foreground()                     // B: new Eastern day
        harness.runPending()                     // A -> nil (restores nil), B -> []
        #expect(harness.evaluationCount == 2)
        #expect(harness.lastEvaluationDate == harness.day(41, hour: 0, minute: 1))
        harness.foreground()
        harness.runPending()
        #expect(harness.evaluationCount == 2, "re-evaluated on day 41 after B already evaluated it")
    }

    // MARK: - Eastern midnight and DST

    @available(iOS 16, macOS 13, *)
    @Test("Eastern midnight: 23:59 and 00:01 are two days, 00:01 and 23:59 are one", .timeLimit(.minutes(1)))
    func easternMidnight() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Array(0...41))
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.now = harness.day(40, hour: 23, minute: 59)
        harness.foreground()
        harness.now = harness.day(41, hour: 0, minute: 1)
        harness.foreground()
        harness.now = harness.day(41, hour: 23, minute: 59)
        harness.foreground()
        #expect(harness.evaluationCount == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("DST: a 25-hour and a 23-hour Eastern day each get one evaluation", .timeLimit(.minutes(1)))
    func dstOncePerDay() {
        func prepared(_ harness: Harness, at date: Date) {
            let today = harness.dayIndex(of: date)
            harness.recordAppUse(days: Array(0...today))
            harness.now = date
            harness.receiveAppUseAtb(day: today)
        }
        let harness = Harness(flags: [.atRiskSegments], installDay: Harness.date(2026, 1, 1, 12))
        // Fall back 2026-11-01: 00:30 EDT and 23:30 EST are 24h apart but the same Eastern day.
        prepared(harness, at: Harness.date(2026, 11, 1, 0, 30))
        harness.foreground()
        harness.now = Harness.date(2026, 11, 1, 23, 30)
        harness.foreground()
        #expect(harness.evaluationCount == 1)
        harness.now = Harness.date(2026, 11, 2, 0, 5)
        harness.foreground()
        #expect(harness.evaluationCount == 2)
        // Spring forward 2026-03-08, in a separate monitor.
        let spring = Harness(flags: [.atRiskSegments], installDay: Harness.date(2026, 1, 1, 12))
        prepared(spring, at: Harness.date(2026, 3, 8, 0, 30))
        spring.foreground()
        spring.now = Harness.date(2026, 3, 8, 23, 30)
        spring.foreground()
        #expect(spring.evaluationCount == 1)
        spring.now = Harness.date(2026, 3, 9, 0, 5)
        spring.foreground()
        #expect(spring.evaluationCount == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("DST: active days learned before spring forward are counted correctly after it", .timeLimit(.minutes(1)))
    func dstActiveDays() {
        let harness = Harness(flags: [.atRiskSegments], installDay: Harness.date(2026, 2, 1, 12))
        // Offset learned late evening before DST (2026-03-07 23:30 EST).
        let learnDay = harness.dayIndex(of: Harness.date(2026, 3, 7, 23, 30))
        harness.now = Harness.date(2026, 3, 7, 23, 30)
        harness.receiveAppUseAtb(day: learnDay)
        // Evaluate just after Eastern midnight, two weeks after DST.
        let evalDate = Harness.date(2026, 3, 22, 0, 10)
        let today = harness.dayIndex(of: evalDate)
        harness.recordAppUse(days: [0] + [today - 20, today - 12, today - 4])
        let provider = ActiveDaysProvider(storage: harness.storage, usageSegmentationStorage: harness.usageSegmentation)
        #expect(provider.activeDayOffsets(now: evalDate) == [0, 4, 12, 20])
        // Searches either side of fall-back midnight land on separate days.
        let store = SearchCountStore(userDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.recordSearch(at: Harness.date(2026, 11, 1, 23, 50))
        store.recordSearch(at: Harness.date(2026, 11, 2, 0, 10))
        store.recordSearch(at: Harness.date(2026, 11, 2, 0, 20))
        #expect(store.dailySearchCounts(daysBefore: Harness.date(2026, 11, 2, 12)).prefix(2) == [2, 1])
    }

    // MARK: - Clock moved

    @available(iOS 16, macOS 13, *)
    @Test("Clock moved back after an evaluation: at most one evaluation per (wrong) day", .timeLimit(.minutes(1)))
    func clockBackEvaluatesOncePerDay() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Array(0...40))
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(harness.evaluationCount == 1)

        harness.now = harness.day(37)
        harness.foreground()
        harness.foreground()
        harness.foreground()
        #expect(harness.sentPixels.isEmpty)
        #expect(harness.evaluationCount <= 2, "evaluations: \(harness.evaluationCount), lastEvaluationDate: \(String(describing: harness.lastEvaluationDate))")
    }

    @available(iOS 16, macOS 13, *)
    @Test("ATB received while the clock is 14 days behind, clock fixed: an everyday user enters no segment", .timeLimit(.minutes(1)))
    func atbReceivedWithClockBehind() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Array(0...40))
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(harness.sentPixels.isEmpty)

        // Clock set back 14 days; the server ATB (real day 40) arrives.
        harness.now = harness.day(26)
        harness.foreground()
        harness.receiveAppUseAtb(day: 40)

        // Clock fixed. Next real day the user opens the app; evaluation runs before the ATB refresh returns.
        harness.now = harness.day(41)
        harness.foreground()
        harness.recordAppUse(days: [41])
        harness.receiveAppUseAtb(day: 41)
        #expect(harness.sentPixels.isEmpty, "everyday user sent: \(harness.pixelSummary)")
    }

    // MARK: - Fail closed

    @available(iOS 16, macOS 13, *)
    @Test("Unknown install date, offset, ATBs or default browser: no segment, no pixel", .timeLimit(.minutes(1)))
    func failClosedInputs() {
        func dropped(_ configure: (Harness) -> Void, receiveAtb: Bool = true, recordUse: Bool = true) -> Harness {
            let harness = Harness(flags: [.atRiskSegments])
            if recordUse { harness.recordAppUse(days: Harness.droppedUserDays) }
            harness.now = harness.day(40)
            if receiveAtb { harness.receiveAppUseAtb(day: 40) }
            configure(harness)
            harness.foreground()
            return harness
        }
        let noInstall = dropped { $0.installDateProvider = { nil } }
        #expect(noInstall.sentPixels.isEmpty)
        #expect(noInstall.lastEvaluationDate == nil)

        let noOffset = dropped({ _ in }, receiveAtb: false)
        #expect(noOffset.sentPixels.isEmpty)
        #expect(noOffset.lastEvaluationDate == nil)

        let noAtbs = dropped({ _ in }, recordUse: false)
        #expect(noAtbs.sentPixels.isEmpty)

        let unknownDefault = dropped { $0.isDefaultBrowser = nil }
        #expect(unknownDefault.sentPixels.isEmpty)

        let isDefault = dropped { $0.isDefaultBrowser = true }
        #expect(isDefault.sentPixels.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Unreadable optional feature reads: no single-use", .timeLimit(.minutes(1)))
    func failClosedFeatureUsage() {
        for usage in [StubFeatureUsage(hasUsedPasswords: nil),
                      StubFeatureUsage(isEmailProtectionSignedIn: nil),
                      StubFeatureUsage(hasTappedAddToDock: nil)] {
            let harness = Harness(flags: [.atRiskSegments])
            harness.recordAppUse(days: Array(0...40))
            harness.now = harness.day(40)
            harness.receiveAppUseAtb(day: 40)
            harness.featureUsage.base = usage
            harness.foreground()
            #expect(harness.sentPixels.isEmpty, "\(harness.pixelSummary)")
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Corrupt search count storage: no high volume", .timeLimit(.minutes(1)))
    func failClosedCorruptSearchCounts() {
        let harness = Harness(flags: [.atRiskSegments, .atRiskSearchCount])
        harness.recordAppUse(days: Array(0...40))
        harness.search(10, onDays: 13...26)
        harness.search(1, onDays: 27...40)
        harness.userDefaults.set(Data("garbage".utf8), forKey: "com.duckduckgo.ios.atRiskSegments.searchCounts")
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(harness.sentPixels.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A bookmarks read failure doesn't count as no bookmarks for single use", .timeLimit(.minutes(1)))
    func bookmarksReadFailure() throws {
        let realDatabase = MockBookmarksDatabase.make()
        defer { try? realDatabase.tearDown(deleteStores: true) }
        let storeless = StorelessDatabase(model: realDatabase.model)
        let probe = storeless.makeContext(concurrencyType: .privateQueueConcurrencyType, name: nil)
        let readFails: Bool = probe.performAndWait {
            do {
                _ = try probe.count(for: BookmarkEntity.fetchRequest())
                return false
            } catch {
                return true
            }
        }
        #expect(readFails, "precondition: a storeless context must fail to count")

        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let provider = FeatureUsageProvider(bookmarksDatabase: storeless,
                                            subscriptionAuthenticationState: NotAuthenticated(),
                                            userDefaults: defaults,
                                            passwordsCount: { 0 },
                                            syncService: MockDDGSyncing(authState: .inactive, isSyncInProgress: false),
                                            featureDiscovery: DefaultFeatureDiscovery(wasUsedBeforeStorage: defaults),
                                            freemiumDBPUserStateManager: NotActivated(),
                                            usageSegmentationStorage: UsageSegmentationStorage(keyValueStore: defaults),
                                            autofillUsageStore: AutofillUsageStore(standardUserDefaults: defaults, appGroupUserDefaults: nil),
                                            emailManager: EmailManager(storage: MockEmailManagerStorage()),
                                            keyValueStore: defaults)
        let input = AtRiskSegmentFixtures.input(featureUsage: provider)
        #expect(SingleUseSegmentRule().matches(input) == false, "bookmarksCount on read failure: \(provider.bookmarksCount)")
    }

    // MARK: - Pixel semantics

    @available(iOS 16, macOS 13, *)
    @Test("entered doesn't repeat on later days or after an app update; first-entered fires once", .timeLimit(.minutes(1)))
    func pixelOncePerSegment() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Harness.droppedUserDays)
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(harness.pixelSummary == ["first-entered:daily,weekly", "entered:daily", "entered:weekly"])
        #expect(harness.sentPixels[0].parameters["appVersion"] == "7.200.0")
        #expect(harness.sentPixels[1].parameters["appVersion"] == nil)

        harness.now = harness.day(41)
        harness.foreground()
        harness.launch(appVersion: "7.201.0")
        harness.now = harness.day(42)
        harness.foreground()
        #expect(harness.evaluationCount == 3)
        #expect(harness.sentPixels.count == 3)

        // Segments change: only the new segment's entered.
        harness.featureUsage.base = StubFeatureUsage()
        harness.now = harness.day(43)
        harness.foreground()
        harness.launch(appVersion: "7.202.0")
        harness.now = harness.day(44)
        harness.foreground()
        #expect(harness.pixelSummary == ["first-entered:daily,weekly", "entered:daily", "entered:weekly", "entered:single_use"])
    }

    // MARK: - atRiskSearchCount off

    @available(iOS 16, macOS 13, *)
    @Test("atRiskSegments on, atRiskSearchCount off: no high volume, other segments still found", .timeLimit(.minutes(1)))
    func searchCountFlagOff() {
        let harness = Harness(flags: [.atRiskSegments])
        harness.recordAppUse(days: Harness.droppedUserDays)
        harness.search(10, onDays: 13...26)
        harness.search(1, onDays: 27...40)
        #expect(harness.searchCountStore.dailySearchCounts(endingOn: harness.day(40)).allSatisfy { $0 == 0 })
        harness.featureUsage.base = StubFeatureUsage()
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(harness.pixelSummary == ["first-entered:daily,single_use,weekly", "entered:daily", "entered:single_use", "entered:weekly"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("atRiskSearchCount on > off > on: counts deleted while off, no high volume from partial history", .timeLimit(.minutes(1)))
    func searchCountFlagCycle() {
        let harness = Harness(flags: [.atRiskSegments, .atRiskSearchCount])
        harness.recordAppUse(days: Array(0...40))
        harness.search(10, onDays: 13...26)
        harness.setFlags([.atRiskSegments])
        #expect(harness.searchCountStore.dailySearchCounts(endingOn: harness.day(40)).allSatisfy { $0 == 0 })
        harness.search(1, onDays: 27...32)
        harness.setFlags([.atRiskSegments, .atRiskSearchCount])
        harness.search(1, onDays: 33...40)
        harness.now = harness.day(40)
        harness.receiveAppUseAtb(day: 40)
        harness.foreground()
        #expect(!harness.pixelSummary.contains { $0.contains("high_volume") })

        // Control: the same user with the flag on throughout is high volume.
        let control = Harness(flags: [.atRiskSegments, .atRiskSearchCount])
        control.recordAppUse(days: Array(0...40))
        control.search(10, onDays: 13...26)
        control.search(1, onDays: 27...40)
        control.now = control.day(40)
        control.receiveAppUseAtb(day: 40)
        control.foreground()
        #expect(control.pixelSummary == ["first-entered:high_volume", "entered:high_volume"])
    }
}

private final class StorelessDatabase: CoreDataStoring {
    let model: NSManagedObjectModel
    let coordinator: NSPersistentStoreCoordinator
    var isDatabaseFileInitialized: Bool { true }

    init(model: NSManagedObjectModel) {
        self.model = model
        coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
    }

    func loadStore(completion: @escaping @Sendable (NSManagedObjectContext?, Swift.Error?) -> Void) {
        completion(nil, nil)
    }

    func makeContext(concurrencyType: NSManagedObjectContextConcurrencyType, name: String?) -> NSManagedObjectContext {
        let context = NSManagedObjectContext(concurrencyType: concurrencyType)
        context.persistentStoreCoordinator = coordinator
        return context
    }
}

private final class NotAuthenticated: SubscriptionAuthenticationStateProvider {
    var isUserAuthenticated = false
}

private struct NotActivated: FreemiumDBPUserStateManaging {
    var didActivate = false
    var firstProfileSavedTimestamp: Date? { nil }
    var firstScanResult: FreemiumFirstScanResult? { nil }
    var upgradeToSubscriptionTimestamp: Date? { nil }
    func recordProfileSavedIfNeeded() async {}
    func recordFirstScanResultIfNeeded(hasMatches: Bool) async {}
    func recordSubscriptionUpgradeIfEligible() async {}
    func resetAllState() {}
}
