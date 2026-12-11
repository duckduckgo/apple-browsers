//
//  SyncNotificationPermissionReporter.swift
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
import Foundation
import PixelKit
import UserNotifications

final class SyncNotificationPermissionReporter: SyncCustomOperation {
    // Match PixelKit's daily deduplication boundary.
    private static let dailyCalendar: Calendar = {
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private let settings: any SyncNotificationSettingsReading
    private let pixelFiring: (any PixelKitFiring)?
    private let activeAccountID: @MainActor () -> String?
    @MainActor private var lastCheck: Date?

    init(settings: any SyncNotificationSettingsReading,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         activeAccountID: @escaping @MainActor () -> String?) {
        self.settings = settings
        self.pixelFiring = pixelFiring
        self.activeAccountID = activeAccountID
    }

    func run() async {
        Task { @MainActor in
            await reportIfNeeded()
        }
    }

    @MainActor
    func reportIfNeeded(now: Date = Date()) async {
        if let lastCheck, Self.dailyCalendar.isDate(lastCheck, inSameDayAs: now) { return }
        guard settings.isAvailable, let accountID = activeAccountID() else { return }
        lastCheck = now
        let status = await settings.authorizationStatus()
        guard lastCheck == now else { return }
        guard settings.isAvailable, activeAccountID() == accountID else {
            lastCheck = nil
            return
        }
        let state: SyncAuditLogPixel.PermissionState
        switch (settings.isEnabled, status) {
        case (true, .authorized): state = .enabled
        case (true, .notDetermined): state = .notDetermined
        default: state = .disabled
        }
        pixelFiring?.fire(SyncAuditLogPixel.notificationPermission(state), frequency: .daily)
    }
}
