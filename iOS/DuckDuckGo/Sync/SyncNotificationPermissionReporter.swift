//
//  SyncNotificationPermissionReporter.swift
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

import DDGSync
import FeatureFlags_iOS
import Foundation
import PixelKit
import PrivacyConfig
import UserNotifications

final class SyncNotificationPermissionReporter: SyncCustomOperation {
    // Match PixelKit's daily deduplication boundary.
    private static let dailyCalendar: Calendar = {
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private let featureFlagger: FeatureFlagger
    private let pixelFiring: (any PixelKitFiring)?
    private let makeSettings: @MainActor () -> any SyncNotificationSettingsReading
    @MainActor private var lastCheck: Date?

    init(featureFlagger: FeatureFlagger,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         makeSettings: @escaping @MainActor () -> any SyncNotificationSettingsReading = { SyncNotificationSettings() }) {
        self.featureFlagger = featureFlagger
        self.pixelFiring = pixelFiring
        self.makeSettings = makeSettings
    }

    // As the last custom operation, this runs after the data sync and preceding operations succeed.
    // The permission query runs independently so it cannot delay Sync completion.
    func run() async {
        Task { @MainActor in
            await reportIfNeeded()
        }
    }

    @MainActor
    func reportIfNeeded() async {
        let now = Date()
        guard isEnabled else { return }
        if let lastCheck, Self.dailyCalendar.isDate(lastCheck, inSameDayAs: now) { return }
        lastCheck = now
        let settings = makeSettings()
        let status = await settings.authorizationStatus()
        guard isEnabled else {
            lastCheck = nil
            return
        }
        let state: SyncAuditLogPixel.PermissionState
        switch (settings.isEnabled, status) {
        case (true, .authorized): state = .enabled
        case (true, .provisional): state = .provisional
        case (true, .notDetermined): state = .notDetermined
        default: state = .disabled
        }
        pixelFiring?.fire(SyncAuditLogPixel.notificationPermission(state), frequency: .daily)
    }

    private var isEnabled: Bool {
        featureFlagger.isFeatureOn(.syncLoginAuditLog) && featureFlagger.isFeatureOn(.syncLoginNotification)
    }
}
