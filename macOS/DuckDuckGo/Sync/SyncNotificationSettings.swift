//
//  SyncNotificationSettings.swift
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

import AppKit
import Combine
import DDGSync
import Persistence
import PrivacyConfig
import SyncUI_macOS
import UserNotifications
import os.log

@MainActor
protocol SyncNotificationSettingsReading {
    var isAvailable: Bool { get }
    var isEnabled: Bool { get }
    func authorizationStatus() async -> UNAuthorizationStatus
}

@MainActor
final class SyncNotificationSettings: SyncNotificationSettingsProviding, SyncNotificationSettingsReading {
    private static let sharedDefaults = UserDefaultsWrapper<Bool>.sharedDefaults

    private let featureFlagger: FeatureFlagger
    private let authorizationService: UserNotificationAuthorizationServicing
    private let enabledPreference: UserDefaultsWrapper<Bool>
    private let dismissedPreference: UserDefaultsWrapper<Bool>
    private let bundleIdentifier: String?
    private let openSettings: (URL) -> Void

    init(featureFlagger: FeatureFlagger,
         authorizationService: UserNotificationAuthorizationServicing,
         defaults: UserDefaults? = nil,
         bundleIdentifier: String? = Bundle.main.bundleIdentifier,
         openSettings: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.featureFlagger = featureFlagger
        self.authorizationService = authorizationService
        let defaults = defaults ?? Self.sharedDefaults
        enabledPreference = UserDefaultsWrapper(key: .syncLoginNotificationsEnabled, defaultValue: true, defaults: defaults)
        dismissedPreference = UserDefaultsWrapper(key: .syncLoginNotificationPermissionCardDismissed, defaultValue: false, defaults: defaults)
        self.bundleIdentifier = bundleIdentifier
        self.openSettings = openSettings
    }

    var isAvailable: Bool {
        featureFlagger.isFeatureOn(.syncLoginAuditLog) && featureFlagger.isFeatureOn(.syncLoginNotification)
    }

    var isEnabled: Bool {
        get { enabledPreference.wrappedValue }
        set { enabledPreference.wrappedValue = newValue }
    }

    var isPermissionCardDismissed: Bool {
        get { dismissedPreference.wrappedValue }
        set { dismissedPreference.wrappedValue = newValue }
    }

    var settingsUpdates: AnyPublisher<Void, Never> {
        let defaults = enabledPreference.defaults
        return Publishers.Merge3(
            defaults.updatesPublisher(forKey: UserDefaults.Key.syncLoginNotificationsEnabled.rawValue),
            defaults.updatesPublisher(forKey: UserDefaults.Key.syncLoginNotificationPermissionCardDismissed.rawValue),
            featureFlagger.updatesPublisher
        ).eraseToAnyPublisher()
    }

    var authorizationUpdates: AnyPublisher<UNAuthorizationStatus, Never> { authorizationService.authorizationStatusPublisher }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await authorizationService.authorizationStatus
    }

    func requestAuthorization() async {
        do {
            _ = try await authorizationService.requestAuthorization(options: [.alert, .sound])
        } catch {
            Logger.sync.error("Failed to request Sync notification permission: \(String(reflecting: error), privacy: .private)")
        }
    }

    func openNotificationSettings() {
        openSettings(.systemNotificationSettings(for: bundleIdentifier))
    }
}

final class SyncNotificationPermissionReporter: SyncCustomOperation {
    // Match PixelKit's daily deduplication boundary.
    private static let dailyCalendar: Calendar = {
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private let settings: any SyncNotificationSettingsReading
    private let instrumentation: any SyncDeviceActivityInstrumentation
    private let activeAccountID: @MainActor () -> String?
    @MainActor private var lastCheck: Date?

    init(settings: any SyncNotificationSettingsReading,
         instrumentation: any SyncDeviceActivityInstrumentation = DefaultSyncDeviceActivityInstrumentation(),
         activeAccountID: @escaping @MainActor () -> String?) {
        self.settings = settings
        self.instrumentation = instrumentation
        self.activeAccountID = activeAccountID
    }

    func run() async {
        Task { @MainActor in
            await reportIfNeeded()
        }
    }

    @MainActor
    func reportIfNeeded(now: Date = Date()) async {
        guard settings.isAvailable, let accountID = activeAccountID() else { return }
        if let lastCheck, Self.dailyCalendar.isDate(lastCheck, inSameDayAs: now) { return }
        lastCheck = now
        let status = await settings.authorizationStatus()
        guard lastCheck == now else { return }
        guard settings.isAvailable, activeAccountID() == accountID else {
            lastCheck = nil
            return
        }
        let state: SyncDeviceActivityPixel.PermissionState = settings.isEnabled && status == .authorized ? .enabled : .disabled
        instrumentation.record(.notificationPermission(state))
    }
}
