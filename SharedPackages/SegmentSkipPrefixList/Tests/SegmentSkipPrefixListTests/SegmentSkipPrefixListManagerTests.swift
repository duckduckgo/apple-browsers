//
//  SegmentSkipPrefixListManagerTests.swift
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
@_spi(Testing) import Persistence
import Testing
@testable import SegmentSkipPrefixList

final class SegmentSkipPrefixListManagerTests {

    /// Mutable test state shared with the manager's `@Sendable` closures.
    private final class Environment: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_000_000)
        var isEnabled = true
        var checkCount = 0
        var checkError: Error?
        var checkWaitsForCancellation = false
        /// Holds the first check, ignoring cancellation, until set to `false`.
        var firstCheckBlocks = false
    }

    private typealias Fixtures = PrefixListFixtures

    private let environment = Environment()
    private let keyValueStore = InMemoryThrowingKeyValueStore()
    private let store = PrefixListStore(directory: Fixtures.temporaryDirectory())
    private let jitter: TimeInterval = 10

    private lazy var manager: SegmentSkipPrefixListManager = { [environment, jitter] in
        SegmentSkipPrefixListManager(
            store: store,
            keyValueStore: keyValueStore,
            isEnabled: { environment.isEnabled },
            runCheck: {
                environment.checkCount += 1
                if environment.checkCount == 1 {
                    while environment.firstCheckBlocks { await Task.yield() }
                }
                if environment.checkWaitsForCancellation { try await Task.sleep(nanoseconds: 3_600_000_000_000) }
                if let error = environment.checkError { throw error }
            },
            now: { environment.now },
            jitter: { jitter },
            // Due timers fire right away; others never fire on their own.
            sleep: { delay in try await Task.sleep(nanoseconds: delay > 0 ? 3_600_000_000_000 : 0) })
    }()

    private var now: Date { environment.now }

    private func setLastChecks(minutesAgo: Double) {
        let date = now - minutesAgo * 60
        keyValueStore.underlyingDict[PrefixListStorageKey.lastCheckAttemptDate.rawValue] = date
        keyValueStore.underlyingDict[PrefixListStorageKey.lastSuccessfulCheckDate.rawValue] = date
    }

    // MARK: - Launch

    @available(iOS 16, macOS 13, *)
    @Test("Launch with no previous check downloads right away and starts the hourly schedule", .timeLimit(.minutes(1)))
    func launchFirstCheck() async {
        await manager.start()
        #expect(environment.checkCount == 1)
        #expect(await manager.lastCheckAttemptDate == now)
        #expect(await manager.lastSuccessfulCheckDate == now)
        #expect(await manager.schedule.nextFireDate == now + 3600 + jitter)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Launch within the hour of the last success only schedules, counted from the last attempt", .timeLimit(.minutes(1)))
    func launchWithRecentCheck() async {
        setLastChecks(minutesAgo: 10)
        await manager.start()
        #expect(environment.checkCount == 0)
        #expect(await manager.schedule.nextFireDate == now - 600 + 3600 + jitter)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Launch with the feature off does nothing", .timeLimit(.minutes(1)))
    func launchDisabled() async {
        environment.isEnabled = false
        await manager.start()
        #expect(environment.checkCount == 0)
        #expect(await manager.schedule.nextFireDate == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Launch with an invalid stored file deletes it and downloads, even within the hour", .timeLimit(.minutes(1)))
    func launchWithInvalidStoredFile() async throws {
        setLastChecks(minutesAgo: 10)
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: store.fileURL)

        await manager.start()
        #expect(environment.checkCount == 1)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Waking after the scheduled check came due runs it right away", .timeLimit(.minutes(1)))
    func wakeAfterScheduledCheckCameDue() async {
        setLastChecks(minutesAgo: 10)
        await manager.start()
        #expect(environment.checkCount == 0)

        environment.now += 3600
        await manager.systemDidWake()
        while environment.checkCount == 0 { await Task.yield() }
        #expect(await manager.lastSuccessfulCheckDate == now)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Cancelling a background check stops the download without counting a failure", .timeLimit(.minutes(1)))
    func backgroundCheckCancelled() async {
        environment.checkWaitsForCancellation = true
        let manager = self.manager
        let backgroundCheck = Task { await manager.performBackgroundCheck() }
        while environment.checkCount == 0 { await Task.yield() }

        backgroundCheck.cancel()
        await backgroundCheck.value
        #expect(await manager.schedule.failedAttempts == 0)
        #expect(await manager.lastSuccessfulCheckDate == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Launch and the first foreground together run one check", .timeLimit(.minutes(1)))
    func launchThenForeground() async {
        await manager.start()
        await manager.appDidBecomeActive()
        #expect(environment.checkCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A foreground before launch handling loads the stored list and runs the launch check once", .timeLimit(.minutes(1)))
    func foregroundBeforeStart() async throws {
        try store.commitFullList(Fixtures.fullList([1], revision: 6))
        let freshStore = PrefixListStore(directory: store.fileURL.deletingLastPathComponent())
        let manager = SegmentSkipPrefixListManager(store: freshStore, keyValueStore: keyValueStore, isEnabled: { true },
                                                   runCheck: { [environment] in environment.checkCount += 1 },
                                                   now: { [environment] in environment.now }, jitter: { 0 },
                                                   // Due timers fire right away; others never fire on their own.
            sleep: { delay in try await Task.sleep(nanoseconds: delay > 0 ? 3_600_000_000_000 : 0) })
        await manager.appDidBecomeActive()
        #expect(manager.revision == 6)
        #expect(environment.checkCount == 1)
    }

    // MARK: - Foreground and background

    @available(iOS 16, macOS 13, *)
    @Test("Foreground checks only when the last success is more than an hour old, and resets the schedule", .timeLimit(.minutes(1)), arguments: [59.0, 61.0])
    func foregroundCatchUp(minutesAgo: Double) async {
        setLastChecks(minutesAgo: 30)
        await manager.start()
        environment.now += (minutesAgo - 30) * 60

        await manager.appDidBecomeActive()
        let isDue = minutesAgo > 60
        #expect(environment.checkCount == (isDue ? 1 : 0))
        let expectedNextCheck = isDue ? now + 3600 + jitter : now - minutesAgo * 60 + 3600 + jitter
        #expect(await manager.schedule.nextFireDate == expectedNextCheck)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Background refresh checks only when a catch-up is due", .timeLimit(.minutes(1)))
    func backgroundCheck() async {
        setLastChecks(minutesAgo: 30)
        await manager.performBackgroundCheck()
        #expect(environment.checkCount == 0)

        environment.now += 31 * 60
        await manager.performBackgroundCheck()
        #expect(environment.checkCount == 1)
    }

    // MARK: - Enabling and disabling

    @available(iOS 16, macOS 13, *)
    @Test("Turning the feature on downloads right away, even within the hour", .timeLimit(.minutes(1)))
    func enabling() async {
        environment.isEnabled = false
        setLastChecks(minutesAgo: 5)
        await manager.start()

        environment.isEnabled = true
        await manager.enabledStateDidChange()
        #expect(environment.checkCount == 1)
        #expect(await manager.schedule.nextFireDate == now + 3600 + jitter)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the feature off cancels the schedule and retries but keeps the stored list", .timeLimit(.minutes(1)))
    func disabling() async throws {
        try store.commitFullList(Fixtures.fullList([1]))
        environment.checkError = URLError(.notConnectedToInternet)
        await manager.start()
        #expect(await manager.schedule.nextRetry != nil)

        environment.isEnabled = false
        await manager.enabledStateDidChange()
        #expect(await manager.schedule.nextFireDate == nil)
        #expect(store.current != nil)
        #expect(FileManager.default.fileExists(atPath: store.fileURL.path))

        await manager.appDidBecomeActive()
        #expect(environment.checkCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the feature off and on again while a check runs starts a new check", .timeLimit(.minutes(1)))
    func reenablingDuringCheck() async {
        environment.firstCheckBlocks = true
        let manager = self.manager
        let launch = Task { await manager.start() }
        while environment.checkCount == 0 { await Task.yield() }

        environment.isEnabled = false
        await manager.enabledStateDidChange()
        environment.isEnabled = true
        let reenable = Task { await manager.enabledStateDidChange() }
        // Joining the blocked check would never start a second one; give up waiting and fail instead of hanging.
        let deadline = Date() + 2
        while environment.checkCount < 2, Date() < deadline { await Task.yield() }
        environment.firstCheckBlocks = false
        await reenable.value
        await launch.value

        #expect(environment.checkCount == 2)
        #expect(await manager.lastSuccessfulCheckDate == now)
        #expect(await manager.schedule.nextFireDate == now + 3600 + jitter)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A timer firing after the remote flag turned the feature off checks nothing and cancels the schedule", .timeLimit(.minutes(1)))
    func timerAfterRemoteDisable() async {
        await manager.start()
        environment.isEnabled = false
        environment.now += 3600 + jitter

        await manager.timerFired()
        #expect(environment.checkCount == 1)
        #expect(await manager.schedule.nextFireDate == nil)
    }

    // MARK: - Retries

    @available(iOS 16, macOS 13, *)
    @Test("A failed check schedules a retry that keeps the hourly schedule and the last attempt date", .timeLimit(.minutes(1)))
    func retry() async {
        environment.checkError = URLError(.notConnectedToInternet)
        await manager.start()
        let firstAttempt = now
        #expect(await manager.schedule.nextRetry == now + 60)
        #expect(await manager.lastSuccessfulCheckDate == nil)

        environment.now += 60
        environment.checkError = nil
        await manager.timerFired()
        #expect(environment.checkCount == 2)
        #expect(await manager.lastCheckAttemptDate == firstAttempt)
        #expect(await manager.lastSuccessfulCheckDate == now)
        #expect(await manager.schedule.nextFireDate == firstAttempt + 3600 + jitter)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The hourly timer runs a scheduled check", .timeLimit(.minutes(1)))
    func hourlyCheck() async {
        await manager.start()
        environment.now += 3600 + jitter
        await manager.timerFired()
        #expect(environment.checkCount == 2)
        #expect(await manager.lastCheckAttemptDate == now)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A timer that fires early checks nothing", .timeLimit(.minutes(1)))
    func earlyTimer() async {
        await manager.start()
        environment.now += 60
        await manager.timerFired()
        #expect(environment.checkCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An unsupported version is not retried and counts as a finished check", .timeLimit(.minutes(1)))
    func unsupportedVersion() async {
        environment.checkError = PrefixListUpdater.CheckError.unsupportedVersion
        await manager.start()
        #expect(await manager.schedule.nextRetry == nil)
        #expect(await manager.lastSuccessfulCheckDate == now)
    }

    // MARK: - Lookup

    @available(iOS 16, macOS 13, *)
    @Test("No stored list: no video may have segments, so no lookup is made", .timeLimit(.minutes(1)))
    func lookupFailsClosed() throws {
        #expect(!manager.mayHaveSegments(videoID: "dQw4w9WgXcQ"))
        try store.commitFullList(Fixtures.fullList([PrefixList.prefix(forVideoID: "dQw4w9WgXcQ")]))
        #expect(manager.mayHaveSegments(videoID: "dQw4w9WgXcQ"))
        #expect(!manager.mayHaveSegments(videoID: "aaaaaaaaaaa"))
    }
}
