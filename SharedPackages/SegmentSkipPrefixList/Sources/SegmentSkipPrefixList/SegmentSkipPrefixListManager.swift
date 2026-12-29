//
//  SegmentSkipPrefixListManager.swift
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
import Networking
import os.log
import Persistence
import PixelKit

struct PrefixListSettings: StoringKeys {
    let lastCheckAttemptDate = StorageKey<Date>(PrefixListStorageKey.lastCheckAttemptDate)
    let lastSuccessfulCheckDate = StorageKey<Date>(PrefixListStorageKey.lastSuccessfulCheckDate)
}

enum PrefixListStorageKey: String, StorageKeyDescribing {
    /// Start of the last scheduled, catch-up or user-triggered check; retries do not move it.
    case lastCheckAttemptDate = "segmentSkipPrefixListLastCheckAttemptDate"
    /// End of the last check that finished, with or without a new revision.
    case lastSuccessfulCheckDate = "segmentSkipPrefixListLastSuccessfulCheckDate"
}

/// Keeps the local list of video hash prefixes that have segments, and answers whether a video may have any.
///
/// Checks run only from app events (launch, foreground, enabling the feature, background refresh) and the
/// hourly schedule, never from YouTube activity, so their timing says nothing about what the user watches.
public actor SegmentSkipPrefixListManager {

    private let store: PrefixListStore
    private let settings: any ThrowingKeyedStoring<PrefixListSettings>
    private let isEnabled: @Sendable () -> Bool
    private let runCheck: @Sendable () async throws -> Void
    private let now: @Sendable () -> Date
    private let jitter: @Sendable () -> TimeInterval
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    private(set) var schedule = UpdateSchedule()
    private var hasStarted = false
    private var wasEnabled = false
    private var timer: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?

    /// - Parameters:
    ///   - directory: where the list file lives; it is created on first download.
    ///   - keyValueStore: keeps the check dates.
    ///   - isEnabled: feature flag on and the user setting is not Off.
    ///   - pixelFiring: provides the pixel reporter for each update check.
    public init(directory: URL,
                keyValueStore: ThrowingKeyValueStoring,
                isEnabled: @escaping @Sendable () -> Bool,
                pixelFiring: @escaping @Sendable () -> PixelFiring? = { PixelKit.shared }) {
        let store = PrefixListStore(directory: directory)
        let session = Self.makeURLSession()
        self.init(store: store,
                  keyValueStore: keyValueStore,
                  isEnabled: isEnabled) {
            let updater = PrefixListUpdater(service: DefaultAPIService(urlSession: session),
                                            store: store,
                                            pixelFiring: pixelFiring())
            try await updater.check()
        }
    }

    init(store: PrefixListStore,
         keyValueStore: ThrowingKeyValueStoring,
         isEnabled: @escaping @Sendable () -> Bool,
         runCheck: @escaping @Sendable () async throws -> Void,
         now: @escaping @Sendable () -> Date = { Date() },
         jitter: @escaping @Sendable () -> TimeInterval = { UpdateSchedule.randomJitter() },
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.store = store
        self.settings = keyValueStore.throwingKeyedStoring()
        self.isEnabled = isEnabled
        self.runCheck = runCheck
        self.now = now
        self.jitter = jitter
        self.sleep = sleep
    }

    // MARK: - Lookup

    /// Whether the video may have segments. `false` while no valid list is stored: no list, no lookup.
    public nonisolated func mayHaveSegments(videoID: String) -> Bool {
        store.current?.contains(videoID: videoID) ?? false
    }

    // MARK: - App events

    /// Call on app launch. Loads the stored list and runs the launch catch-up; later calls do nothing.
    /// Other entry points start the manager first, so a background launch never checks without the stored list.
    public func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        let storedListRejected = store.load() != nil
        wasEnabled = isEnabled()
        guard wasEnabled else { return }
        if storedListRejected || isCatchUpDue {
            await check()
        } else {
            schedule.scheduleNextCheck(after: lastCheckAttemptDate ?? now(), jitter: jitter())
            armTimer()
        }
    }

    /// Call when the app comes to the foreground.
    public func appDidBecomeActive() async {
        guard hasStarted else { return await start() }
        if await handleEnabledStateChange() { return }
        if isEnabled(), isCatchUpDue {
            await check()
        }
    }

    /// Call when the feature flag or the user setting changes.
    public func enabledStateDidChange() async {
        guard hasStarted else { return await start() }
        await handleEnabledStateChange()
    }

    /// Call when the computer wakes from sleep. The timer does not count time asleep, so a check that came due runs now.
    public func systemDidWake() {
        // A running check sets the timer again when it ends; setting it now would cancel that check.
        guard checkTask == nil else { return }
        armTimer()
    }

    /// Runs a catch-up check from an OS background task, if one is due.
    public func performBackgroundCheck() async {
        await start()
        guard isEnabled(), isCatchUpDue else { return }
        await check()
    }

    // MARK: - Debug

    public nonisolated var revision: UInt32? {
        store.current?.revision
    }

    public var lastCheckAttemptDate: Date? {
        try? settings.lastCheckAttemptDate
    }

    public var lastSuccessfulCheckDate: Date? {
        try? settings.lastSuccessfulCheckDate
    }

    /// Checks now, even if the feature is off.
    public func forceRefresh() async {
        await check()
    }

    /// Deletes the stored list. Lookups are skipped until the next check downloads it again.
    public func clearStoredList() {
        store.clear()
    }

    // MARK: - Checks

    private var isCatchUpDue: Bool {
        guard let lastSuccess = lastSuccessfulCheckDate else { return true }
        // Absolute, so a date in the future (clock change) does not block checks.
        return abs(now().timeIntervalSince(lastSuccess)) > UpdateSchedule.interval
    }

    /// - Returns: whether the state changed. Enabling checks right away; disabling cancels everything but keeps the stored list.
    @discardableResult
    private func handleEnabledStateChange() async -> Bool {
        let enabled = isEnabled()
        guard enabled != wasEnabled else { return false }
        wasEnabled = enabled
        if enabled {
            await check()
        } else {
            timer?.cancel()
            checkTask?.cancel()
            // Turning the feature on again before the cancelled check ends must start a new check, not join it.
            checkTask = nil
            schedule = UpdateSchedule()
        }
        return true
    }

    /// A scheduled, catch-up or user-triggered check. It restarts the hourly schedule.
    private func check() async {
        await performCheck(isRetry: false)
    }

    private func performCheck(isRetry: Bool) async {
        // Callers arriving during a check share its result.
        if let checkTask {
            await Self.waitForCheck(checkTask)
            return
        }
        if !isRetry {
            let attempt = now()
            schedule.scheduleNextCheck(after: attempt, jitter: jitter())
            try? settings.set(attempt, for: \.lastCheckAttemptDate)
        }

        let task = Task { await runAndRecordCheck() }
        checkTask = task
        await Self.waitForCheck(task)
        if checkTask == task {
            checkTask = nil
        }
        armTimer()
    }

    /// Cancelling the caller cancels the check, e.g. when an iOS background task runs out of time.
    private static func waitForCheck(_ task: Task<Void, Never>) async {
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func runAndRecordCheck() async {
        do {
            try await runCheck()
            recordSuccess()
        } catch PrefixListUpdater.CheckError.unsupportedVersion {
            // Not retried; counts as done so foreground catch-ups do not download the same file again within the hour.
            recordSuccess()
        } catch {
            guard !Task.isCancelled else { return }
            schedule.checkFailed(at: now())
            Logger.segmentSkipPrefixList.debug("check failed, attempt \(self.schedule.failedAttempts)")
        }
    }

    private func recordSuccess() {
        schedule.checkSucceeded()
        try? settings.set(now(), for: \.lastSuccessfulCheckDate)
    }

    // MARK: - Timer

    private func armTimer() {
        timer?.cancel()
        guard isEnabled(), let fireDate = schedule.nextFireDate else { return }
        let delay = max(0, fireDate.timeIntervalSince(now()))
        let sleep = self.sleep
        timer = Task {
            do {
                try await sleep(delay)
            } catch {
                return
            }
            await timerFired()
        }
    }

    func timerFired() async {
        // The remote flag can turn off without a call to `enabledStateDidChange()`.
        if await handleEnabledStateChange() { return }
        let now = now()
        if schedule.isScheduledCheckDue(at: now) {
            await performCheck(isRetry: false)
        } else if schedule.isRetryDue(at: now) {
            await performCheck(isRetry: true)
        } else {
            // Woke early (suspended clock); wait again for the remaining time.
            armTimer()
        }
    }

    /// No cookies and no cache, like the segment lookup.
    private static func makeURLSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }
}
