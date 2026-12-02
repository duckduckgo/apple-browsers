//
//  SyncAuditLogBackgroundScheduler.swift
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

import Combine
import DDGSync
import FeatureFlags_macOS
import Foundation
import PrivacyConfig
import UserNotifications
import os.log

@MainActor
final class SyncAuditLogBackgroundScheduler {
    private let isEnabled: @MainActor () -> Bool
    private let poll: @MainActor () async throws -> Void
    private let makeActivity: () -> NSBackgroundActivityScheduler
    private var cancellables = Set<AnyCancellable>()
    private var registration: (id: UUID, activity: NSBackgroundActivityScheduler)?
    private var activePoll: Task<Void, Never>?
    private var isStarted = false
    private var isScreenLocked: Bool?

    init(isEnabled: @escaping @MainActor () -> Bool,
         poll: @escaping @MainActor () async throws -> Void,
         makeActivity: @escaping () -> NSBackgroundActivityScheduler = SyncAuditLogBackgroundScheduler.makeSystemActivity) {
        self.isEnabled = isEnabled
        self.poll = poll
        self.makeActivity = makeActivity
    }

    convenience init(syncService: DDGSyncing,
                     featureFlagger: FeatureFlagger,
                     notificationSettings: SyncNotificationSettings,
                     makeActivity: @escaping () -> NSBackgroundActivityScheduler = SyncAuditLogBackgroundScheduler.makeSystemActivity) {
        let isEnabled = {
            featureFlagger.isFeatureOn(.syncAuditLogBackgroundPolling)
                && notificationSettings.isAvailable
                && notificationSettings.isEnabled
                && syncService.featureFlags.contains(.dataSyncing)
                && (syncService.authState == .active || syncService.authState == .addingNewDevice)
        }
        self.init(isEnabled: isEnabled, poll: {
            guard await notificationSettings.authorizationStatus() == .authorized,
                  !Task.isCancelled, isEnabled() else { return }
            _ = try await syncService.pollAuditLog()
        }, makeActivity: makeActivity)
        Publishers.Merge3(
            notificationSettings.settingsUpdates,
            syncService.featureFlagsPublisher.asVoid(),
            syncService.authStatePublisher.asVoid()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.updateEligibility() }
        .store(in: &cancellables)

        notificationSettings.authorizationUpdates
            .dropFirst() // The initial cached status can be stale. Each poll reads live authorization.
            .filter { $0 != .authorized }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.activePoll?.cancel() }
            .store(in: &cancellables)
    }

    private nonisolated static func makeSystemActivity() -> NSBackgroundActivityScheduler {
        NSBackgroundActivityScheduler(identifier: "com.duckduckgo.macos.browser.sync-audit-log")
    }

    func start(isApplicationActive: Bool = false) {
        if isApplicationActive {
            confirmScreenUnlockedIfUnknown()
        }
        isStarted = true
        updateEligibility()
    }

    func updateEligibility() {
        guard isStarted, isEnabled() else {
            registration?.activity.invalidate()
            registration = nil
            activePoll?.cancel()
            return
        }
        guard registration == nil else { return }
        let activity = makeActivity()
        activity.repeats = true
        activity.interval = 3 * 60 * 60
        activity.tolerance = 30 * 60
        activity.qualityOfService = .utility
        let id = UUID()
        registration = (id, activity)
        activity.schedule { [weak self] completion in
            Task { @MainActor in
                guard let self, let registration = self.registration, registration.id == id else {
                    completion(.finished)
                    return
                }
                guard !registration.activity.shouldDefer else {
                    completion(.deferred)
                    return
                }
                self.handleActivity(completion: completion)
            }
        }
    }

    func setScreenLocked(_ locked: Bool) {
        isScreenLocked = locked
        if locked { activePoll?.cancel() }
    }

    func confirmScreenUnlockedIfUnknown() {
        if isScreenLocked == nil { isScreenLocked = false }
    }

    private func handleActivity(completion: @escaping (NSBackgroundActivityScheduler.Result) -> Void) {
        guard isScreenLocked == false, isEnabled(), activePoll == nil else {
            completion(.finished)
            return
        }
        activePoll = Task(priority: .utility) {
            defer {
                activePoll = nil
                completion(.finished)
            }
            do {
                try Task.checkCancellation()
                try await poll()
            } catch {
                if !Task.isCancelled, !(error is CancellationError) {
                    Logger.sync.error("Background audit-log polling failed: \(String(reflecting: error), privacy: .private)")
                }
            }
        }
    }
}
