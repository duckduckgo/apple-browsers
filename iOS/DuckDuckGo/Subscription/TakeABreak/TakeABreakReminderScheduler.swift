//
//  TakeABreakReminderScheduler.swift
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

import Combine
import Foundation
import Subscription
import UIKit
import UserNotifications
import os.log

@MainActor
final class TakeABreakReminderScheduler {

    static let shared = TakeABreakReminderScheduler(subscriptionManager: AppDependencyProvider.shared.subscriptionManager)

    nonisolated static let notificationIdentifier = "com.duckduckgo.subscriptions.take-a-break.reminder"

    private let subscriptionManager: SubscriptionManager
    private let store = TakeABreakReminderStore()
    private let notificationCenter: UNUserNotificationCenterRepresentable = UNUserNotificationCenter.current()
    private var cancellables: Set<AnyCancellable> = []

    private init(subscriptionManager: SubscriptionManager) {
        self.subscriptionManager = subscriptionManager
    }

    func startObservingSubscriptionChanges() {
        guard cancellables.isEmpty else { return }

        NotificationCenter.default.publisher(for: .subscriptionDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.updateReminder(forceRefresh: false) }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { await self?.updateReminder(forceRefresh: true) }
            }
            .store(in: &cancellables)
    }

    func saveRequest(months: Int) {
        removePendingNotification()
        store.reminder = TakeABreakReminder(requestedAt: Date(), months: months)
    }

    func clearRequest() {
        removePendingNotification()
        store.reminder = nil
    }

    func updateReminder(forceRefresh: Bool) async {
        guard await hasReminder(),
              let subscription = try? await subscriptionManager.getSubscription(forceRefresh: forceRefresh) else { return }

        switch subscription.status {
        case .autoRenewable:
            removePendingNotification()
            if store.reminder?.isStale == true {
                store.reminder = nil
            }
        case .notAutoRenewable, .expired:
            if let reminder = store.reminder {
                store.reminder = nil
                await schedule(reminder, accessEndDate: subscription.expiresOrRenewsAt)
            }
        case .gracePeriod, .inactive, .unknown:
            break
        }
    }

    private func hasReminder() async -> Bool {
        if store.reminder != nil { return true }
        return await notificationCenter.pendingNotificationRequests().contains { $0.identifier == Self.notificationIdentifier }
    }

    private func schedule(_ reminder: TakeABreakReminder, accessEndDate: Date) async {
        guard let fireDate = TakeABreakReminder.fireDate(months: reminder.months, accessEndDate: accessEndDate) else { return }
        guard fireDate > Date() else { return }

        let content = UNMutableNotificationContent()
        content.title = "Ready to come back?"
        content.body = "Your break is over. Tap to see everything that comes back with your DuckDuckGo subscription."
        content.sound = .default

        let request = UNNotificationRequest(identifier: Self.notificationIdentifier,
                                            content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(reminder.months * 60), repeats: false))
        do {
            try await notificationCenter.add(request)
            Logger.subscription.log("👀 Take a break reminder scheduled, fires in \(reminder.months, privacy: .public) min")
        } catch {
            store.reminder = reminder
        }
    }

    private func removePendingNotification() {
        notificationCenter.removePendingNotificationRequests(withIdentifiers: [Self.notificationIdentifier])
    }
}
