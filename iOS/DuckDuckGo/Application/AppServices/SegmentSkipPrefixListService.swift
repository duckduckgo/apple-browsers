//
//  SegmentSkipPrefixListService.swift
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

import BackgroundTasks
import BrowserServicesKit
import Combine
import Common
import AppEnvironment
import FeatureFlags_iOS
import FoundationExtensions
import os.log
import Persistence
import PrivacyConfig
import SegmentSkipPrefixList
import UIKit

/// Keeps the Segment Skip hash-prefix list current: on launch, on foreground, when the feature is turned on,
/// on the manager's hourly schedule while the app runs, and from a background task while it does not.
final class SegmentSkipPrefixListService {

    static let backgroundTaskIdentifier = "com.duckduckgo.app.segmentSkipPrefixListRefresh"

    let manager: SegmentSkipPrefixListManager

    private let isEnabled: @Sendable () -> Bool
    private let backgroundTaskScheduler: BGTaskScheduling
    private let application: BackgroundRefreshCapable
    private var cancellables = Set<AnyCancellable>()

    init(featureFlagger: FeatureFlagger,
         keyValueStore: ThrowingKeyValueStoring,
         backgroundTaskScheduler: BGTaskScheduling = BGTaskScheduler.shared,
         application: BackgroundRefreshCapable = UIApplication.shared) {
        guard let applicationSupportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            fatalError("Could not find the Application Support directory for the Segment Skip prefix list")
        }
        let preferences = SegmentSkipPreferences(store: keyValueStore)
        let isEnabled: @Sendable () -> Bool = { featureFlagger.isFeatureOn(.segmentSkip) && preferences.setting != .off }
        self.isEnabled = isEnabled
        self.manager = SegmentSkipPrefixListManager(directory: applicationSupportDirectory,
                                                    keyValueStore: keyValueStore,
                                                    isEnabled: isEnabled)
        self.backgroundTaskScheduler = backgroundTaskScheduler
        self.application = application

        registerBackgroundTask()

        preferences.updates
            .sink { [weak self] in self?.enabledStateDidChange() }
            .store(in: &cancellables)
        (featureFlagger.localOverrides?.actionHandler as? FeatureFlagOverridesPublishingHandler<FeatureFlag>)?
            .flagDidChangePublisher
            .filter { $0.0 == .segmentSkip }
            .sink { [weak self] _ in self?.enabledStateDidChange() }
            .store(in: &cancellables)

        Task { [manager] in await manager.start() }
    }

    // MARK: - Resume

    func resume() {
        Task { [manager] in await manager.appDidBecomeActive() }
        updateBackgroundTask()
    }

    private func enabledStateDidChange() {
        Task { [manager] in await manager.enabledStateDidChange() }
        updateBackgroundTask()
    }

    // MARK: - Background refresh

    private func registerBackgroundTask() {
        backgroundTaskScheduler.register(forTaskWithIdentifier: Self.backgroundTaskIdentifier) { [weak self] backgroundTask in
            guard let self else {
                backgroundTask.setTaskCompleted(success: true)
                return
            }
            let check = Task { @MainActor [manager] in
                await manager.performBackgroundCheck()
                // After expiry the task is already completed as failed.
                if !Task.isCancelled {
                    backgroundTask.setTaskCompleted(success: true)
                }
                self.updateBackgroundTask()
            }
            backgroundTask.expirationHandler = {
                check.cancel()
                backgroundTask.setTaskCompleted(success: false)
            }
        }
    }

    /// Keeps one pending refresh task while the feature is on; cancels it when off.
    private func updateBackgroundTask() {
        guard isEnabled() else {
            backgroundTaskScheduler.cancel(taskRequestWithIdentifier: Self.backgroundTaskIdentifier)
            return
        }
        guard application.backgroundRefreshStatus == .available else { return }

        backgroundTaskScheduler.getPendingTaskRequests { [weak self] tasks in
            // Submitting replaces a pending request, which would keep pushing it back; submit only when none is pending.
            guard let self, !tasks.contains(where: { $0.identifier == Self.backgroundTaskIdentifier }) else { return }
            let request = BGProcessingTaskRequest(identifier: Self.backgroundTaskIdentifier)
            request.requiresNetworkConnectivity = true
            request.earliestBeginDate = Date(timeIntervalSinceNow: .hours(1))

            // Simulators reject background task requests outside UI tests.
            #if targetEnvironment(simulator)
            guard ProcessInfo().arguments.contains("testing") else { return }
            #endif
            do {
                try self.backgroundTaskScheduler.submit(request)
            } catch {
                Logger.general.error("Segment Skip prefix list background task submission failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
