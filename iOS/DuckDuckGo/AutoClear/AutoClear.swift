//
//  AutoClear.swift
//  DuckDuckGo
//
//  Copyright © 2019 DuckDuckGo. All rights reserved.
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

import AppEnvironment
import Foundation
import Persistence
import UIKit

protocol AutoClearing {

    var isClearingEnabled: Bool { get }
    var isTabClearingEnabled: Bool { get }
    func clearDataIfEnabled(launching: Bool, applicationState: DataStoreWarmup.ApplicationState) async

    var isClearingDue: Bool { get }
    func clearDataDueToTimeExpired(applicationState: DataStoreWarmup.ApplicationState) async
    func startClearingTimer(_ time: TimeInterval)

}

/// Key namespace for auto-clear debug overrides (typed storage, no dotted keys).
enum AutoClearDebugStorageKeys: String, StorageKeyDescribing {
    case delaySecondsDebugOverride = "auto-clear-delay-seconds-debug-override"
}

/// StoringKeys for auto-clear debug overrides.
struct AutoClearDebugOverridesKeys: StoringKeys {
    let delaySecondsOverride = StorageKey<Int>(AutoClearDebugStorageKeys.delaySecondsDebugOverride)
}

final class AutoClear: AutoClearing {

    private let worker: FireExecuting
    private var timestamp: TimeInterval?
    private let appSettings: AppSettings
    private let debugOverrides: any KeyedStoring<AutoClearDebugOverridesKeys>

    var isClearingEnabled: Bool {
        return AutoClearSettingsModel(settings: appSettings) != nil
    }

    var isTabClearingEnabled: Bool {
        guard let settings = AutoClearSettingsModel(settings: appSettings) else { return false }
        return settings.action.contains(.tabs)
    }

    init(worker: FireExecuting,
         appSettings: AppSettings = AppDependencyProvider.shared.appSettings,
         debugOverrides: any KeyedStoring<AutoClearDebugOverridesKeys> = UserDefaults.app.keyedStoring()) {
        self.worker = worker
        self.appSettings = appSettings
        self.debugOverrides = debugOverrides
    }

    @MainActor
    func clearDataIfEnabled(launching: Bool = false, applicationState: DataStoreWarmup.ApplicationState = .unknown) async {
        guard let options = AutoClearSettingsModel(settings: appSettings)?.action else { return }
        let trigger: FireRequest.Trigger = launching ? .autoClearOnLaunch : .autoClearOnForeground
        let request = FireRequest(options: options, trigger: trigger, scope: .all, source: .autoClear)
        await worker.burn(request: request, applicationState: applicationState)
    }

    /// Note: function is parametrised because of tests.
    func startClearingTimer(_ time: TimeInterval = Date().timeIntervalSince1970) {
        timestamp = time
    }

    private func shouldClearData(elapsedTime: TimeInterval) -> Bool {
        guard let settings = AutoClearSettingsModel(settings: appSettings) else { return false }

        // The debug.autoClearDelaySeconds launch key replaces every inactivity delay, so a UI test can wait it out.
        if settings.timing != .termination, let seconds = debugOverrides.delaySecondsOverride, seconds > 0 {
            return elapsedTime > TimeInterval(seconds)
        }

        switch settings.timing {
        case .termination:
            return false
        case .delay5min:
            let acceleratesFiveMinuteDelay = ProcessInfo.processInfo.arguments.contains("autoclear-ui-test")
            return elapsedTime > (acceleratesFiveMinuteDelay ? 5 : 5 * 60)
        case .delay15min:
            return elapsedTime > 15 * 60
        case .delay30min:
            return elapsedTime > 30 * 60
        case .delay60min:
            return elapsedTime > 60 * 60
        }
    }

    var isClearingDue: Bool {
        guard isClearingEnabled, let timestamp = timestamp else { return false }
        return shouldClearData(elapsedTime: Date().timeIntervalSince1970 - timestamp)
    }

    @MainActor
    func clearDataDueToTimeExpired(applicationState: DataStoreWarmup.ApplicationState) async {
        timestamp = nil
        await clearDataIfEnabled(applicationState: applicationState)
    }
}

extension DataStoreWarmup.ApplicationState {

    init(with state: UIApplication.State) {
        switch state {
        case .inactive:
            self = .inactive
        case .active:
            self = .active
        case .background:
            self = .background
        @unknown default:
            self = .unknown
        }
    }
}
