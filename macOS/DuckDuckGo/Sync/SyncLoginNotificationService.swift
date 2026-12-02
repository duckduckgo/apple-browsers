//
//  SyncLoginNotificationService.swift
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
import UserNotifications
import os.log

@MainActor
final class SyncLoginNotificationService {
    nonisolated static let categoryIdentifier = "sync-login"
    nonisolated static let accountIDKey = "syncAccountID"

    private let settings: SyncNotificationSettingsReading
    private let notificationCenter: WebNotificationService

    init(settings: SyncNotificationSettingsReading,
         notificationCenter: WebNotificationService = UNUserNotificationCenter.current()) {
        self.settings = settings
        self.notificationCenter = notificationCenter
    }

    func deliver(_ notification: SyncLoginNotification, using syncService: DDGSyncing) async {
        guard !notification.events.isEmpty else { return }
        do {
            guard try canDeliver(using: syncService, for: notification.accountID),
                  await settings.authorizationStatus() == .authorized,
                  !Task.isCancelled,
                  try canDeliver(using: syncService, for: notification.accountID) else { return }

            let reviewedThrough = try syncService.auditLogReviewState(for: notification.accountID)?.reviewedThrough
            let events = notification.events.filter { event in
                reviewedThrough.map { event.occurredAt > $0 } ?? true
            }
            guard !events.isEmpty else { return }

            let content = UNMutableNotificationContent()
            content.title = UserText.syncLoginNotificationTitle
            content.body = events.count == 1 ? UserText.syncLoginNotificationBody : UserText.syncLoginNotificationPluralBody
            content.categoryIdentifier = Self.categoryIdentifier
            content.userInfo = [Self.accountIDKey: notification.accountID]
            content.sound = .default

            try await notificationCenter.add(UNNotificationRequest(identifier: notification.identifier, content: content, trigger: nil))
        } catch {
            Logger.sync.error("Failed to schedule Sync login notification: \(String(reflecting: error), privacy: .private)")
        }
    }

    private func canDeliver(using syncService: DDGSyncing, for accountID: String) throws -> Bool {
        guard settings.isAvailable, settings.isEnabled else { return false }
        return try syncService.isAuditLogPollingAvailable(forAccountID: accountID)
    }
}
