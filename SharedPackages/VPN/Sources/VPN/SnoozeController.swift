//
//  SnoozeController.swift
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

import ConcurrencyExtensions
import Foundation
import os.log

/// Coordinates snooze requests and expiry, delegating tunnel operations to the provider.
@MainActor
final class SnoozeController: SnoozeManaging {

    typealias ScheduleTimer = (@escaping @MainActor @Sendable () async -> Void) -> Task<Never, Error>
    typealias SnoozeAdapter = (@escaping @MainActor (Error?) -> Void) -> Void

    private let timingStore: NetworkProtectionSnoozeTimingStore
    private let notificationsPresenter: VPNNotificationsPresenting
    private let prepareForSnooze: () async -> Void
    private let snoozeAdapter: SnoozeAdapter
    private let didStartSnooze: () -> Void
    private let didFailSnooze: () -> Void
    private let isSnoozing: () -> Bool
    private let restartTunnel: () async throws -> Void
    private let scheduleTimer: ScheduleTimer

    private var timerTask: Task<Never, Error>? {
        willSet { timerTask?.cancel() }
    }
    private var requestProcessing = false
    private(set) var snoozeJustEnded = false

    init(timingStore: NetworkProtectionSnoozeTimingStore,
         notificationsPresenter: VPNNotificationsPresenting,
         prepareForSnooze: @escaping () async -> Void,
         snoozeAdapter: @escaping SnoozeAdapter,
         didStartSnooze: @escaping () -> Void,
         didFailSnooze: @escaping () -> Void,
         isSnoozing: @escaping () -> Bool,
         restartTunnel: @escaping () async throws -> Void,
         scheduleTimer: @escaping ScheduleTimer = { tick in
             Task.periodic(interval: 1) { await tick() }
         }) {
        self.timingStore = timingStore
        self.notificationsPresenter = notificationsPresenter
        self.prepareForSnooze = prepareForSnooze
        self.snoozeAdapter = snoozeAdapter
        self.didStartSnooze = didStartSnooze
        self.didFailSnooze = didFailSnooze
        self.isSnoozing = isSnoozing
        self.restartTunnel = restartTunnel
        self.scheduleTimer = scheduleTimer
    }

    deinit {
        timerTask?.cancel()
    }

    func tunnelDidConnect() {
        snoozeJustEnded = false
    }

    func startSnooze(duration: TimeInterval) async {
        guard !requestProcessing else {
            Logger.networkProtection.log("Rejecting start snooze request due to existing request processing")
            return
        }

        requestProcessing = true
        Logger.networkProtection.log("Starting snooze mode with duration: \(duration, privacy: .public)")
        await prepareForSnooze()

        snoozeAdapter { [weak self] error in
            guard let self else { return }
            defer { self.requestProcessing = false }

            if error == nil {
                self.didStartSnooze()
                self.timingStore.activeTiming = .init(startDate: Date(), duration: duration)
                self.notificationsPresenter.showSnoozingNotification(duration: duration)

                self.timerTask = self.scheduleTimer { [weak self] in
                    guard let self, self.timingStore.hasExpired else { return }
                    Logger.networkProtection.log("Snooze mode timer expired, canceling snooze now...")
                    // cancelSnooze cancels the timer; restart in a separate task so it isn't cancelled too.
                    await Task { await self.cancelSnooze() }.value
                }
            } else {
                self.didFailSnooze()
                self.timingStore.reset()
            }
        }
    }

    func cancelSnooze() async {
        guard !requestProcessing else {
            Logger.networkProtection.log("Rejecting cancel snooze request due to existing request processing")
            return
        }

        requestProcessing = true
        defer { requestProcessing = false }

        timerTask = nil

        guard isSnoozing(), timingStore.activeTiming != nil else {
            Logger.networkProtection.error("Failed to cancel snooze mode as it was not active")
            return
        }

        Logger.networkProtection.log("Canceling snooze mode")
        snoozeJustEnded = true
        try? await restartTunnel()
        timingStore.reset()
    }
}
