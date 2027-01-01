//
//  NotificationServiceManager.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import VPN
import Subscription
import UIKit
import NotificationCenter
import AppEnvironment
import AppTelemetry
import DDGSync
import DataBrokerProtection_iOS
import PixelKit

protocol NotificationServiceManaging: UNUserNotificationCenterDelegate {}

final class NotificationServiceManager: NSObject, NotificationServiceManaging {

    private let mainCoordinator: MainCoordinator
    private let inactivityStateStore: InactivityNotificationStateStoring
    private let launchSourceManager: LaunchSourceManaging
    private let handleAppAction: @MainActor (AppAction) -> Void

    static let notificationCategories: Set<UNNotificationCategory> = [
        DefaultSubscriptionExpirationReminderScheduler.notificationCategory,
        InactivityNotificationSchedulerService.Constants.notificationCategory,
        SyncLoginNotificationService.notificationCategory
    ]

    init(mainCoordinator: MainCoordinator,
         inactivityStateStore: InactivityNotificationStateStoring,
         launchSourceManager: LaunchSourceManaging,
         handleAppAction: @escaping @MainActor (AppAction) -> Void,
         notificationCenter: UNUserNotificationCenterRepresentable = UNUserNotificationCenter.current()) {
        self.mainCoordinator = mainCoordinator
        self.inactivityStateStore = inactivityStateStore
        self.launchSourceManager = launchSourceManager
        self.handleAppAction = handleAppAction
        super.init()
        Self.registerNotificationCategories(on: notificationCenter)
    }

    static func registerNotificationCategories(on notificationCenter: UNUserNotificationCenterRepresentable) {
        notificationCenter.setNotificationCategories(notificationCategories)
    }

    /// https://stackoverflow.com/questions/73750724/how-can-usernotificationcenter-didreceive-cause-a-crash-even-with-nothing-in
    /// TL;DR: The async UNUserNotificationCenterDelegate methods (`willPresent`, `didReceive`) can be invoked off the main thread, leading to occasional crashes during app activation.
    /// Marking this delegate @MainActor ensures they always run on the main thread. This appears to be an iOS bug.
    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let content = notification.request.content
        if content.categoryIdentifier == SyncLoginNotificationService.categoryIdentifier, content.sound != nil {
            return [.banner, .list, .sound]
        }
        return [.banner, .list]
    }

    @MainActor
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {

        Self.markOpenedWithIntentIfTapped(actionIdentifier: response.actionIdentifier, launchSourceManager: launchSourceManager)

        let id = response.notification.request.identifier

        if id == DefaultSubscriptionExpirationReminderScheduler.notificationIdentifier {
            handleSubscriptionExpirationReminder(actionIdentifier: response.actionIdentifier)
            return
        }

        if id == InactivityNotificationSchedulerService.Constants.notificationIdentifier {
            handleInactivityNotification(for: response)
            return
        }

        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }

        if id == TakeABreakReminderScheduler.notificationIdentifier {
            Task { [mainCoordinator] in
                await TakeABreakResubscriber.shared.showPlan(
                    onAlreadySubscribed: { mainCoordinator.segueToSubscriptionSettings() },
                    onOpenPlans: { mainCoordinator.segueToDuckDuckGoSubscription(origin: nil) }
                )
            }
            return
        }

        if Self.handleSyncNotification(request: response.notification.request, handleAppAction: handleAppAction) { return }

        switch id {
        case let raw where NetworkProtectionNotificationIdentifier(rawValue: raw) != nil:
            if let identifier = NetworkProtectionNotificationIdentifier(rawValue: raw) {
                handleVPNNotification(identifier: identifier)
            }
        case let raw where DataBrokerProtectionNotificationIdentifier(rawValue: raw) != nil:
            if let identifier = DataBrokerProtectionNotificationIdentifier(rawValue: raw) {
                handleDataBrokerProtectionNotification(identifier: identifier)
            }
        default:
            break
        }
    }
}


// MARK: - Testability

extension NotificationServiceManager {

    /// Any notification the user taps opens the app with intent, including our own inactivity notification.
    /// A dismissal doesn't open the app.
    @MainActor
    static func markOpenedWithIntentIfTapped(actionIdentifier: String, launchSourceManager: LaunchSourceManaging) {
        if actionIdentifier == UNNotificationDefaultActionIdentifier {
            launchSourceManager.markOpenedWithIntent()
        }
    }

    @MainActor
    static func handleSyncNotification(request: UNNotificationRequest,
                                       pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
                                       handleAppAction: (AppAction) -> Void) -> Bool {
        guard let activity = SyncLoginNotificationService.activity(for: request) else { return false }
        pixelFiring?.fire(SyncAuditLogPixel.notificationTapped)
        // AppStateMachine retains actions received before the foreground/scene is ready.
        handleAppAction(.handleUserActivity(activity))
        return true
    }

    static func handleInactivityNotification(actionIdentifier: String,
                                             userInfo: [AnyHashable: Any],
                                             stateStore: InactivityNotificationStateStoring,
                                             pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        let daysInactiveKey = InactivityNotificationSchedulerService.Settings.daysInactive.rawValue
        let daysInactive = userInfo[daysInactiveKey] as? Int ?? InactivityNotificationSchedulerService.Settings.daysInactive.defaultValue

        switch actionIdentifier {
        case UNNotificationDefaultActionIdentifier:
            stateStore.recordInteraction()
            pixelFiring?.fire(Pixel.Event.inactiveUserProvisionalPushNotificationTapped, options: .parameters([daysInactiveKey: String(daysInactive)]))
            // no special navigation
        case UNNotificationDismissActionIdentifier:
            stateStore.recordInteraction()
        default:
            break
        }
    }
}

// MARK: - Helpers

private extension NotificationServiceManager {

    func handleInactivityNotification(for response: UNNotificationResponse) {
        Self.handleInactivityNotification(actionIdentifier: response.actionIdentifier,
                                          userInfo: response.notification.request.content.userInfo,
                                          stateStore: inactivityStateStore)
    }

    @MainActor
    func handleVPNNotification(identifier: NetworkProtectionNotificationIdentifier) {
        let scrollToStrictRouting = identifier == .strictRoutingReminder
        mainCoordinator.presentNetworkProtectionStatusSettingsModal(entryPoint: .notification,
                                                                    scrollToStrictRouting: scrollToStrictRouting)
    }

    @MainActor
    func handleSubscriptionExpirationReminder(actionIdentifier: String) {
        switch actionIdentifier {
        case UNNotificationDefaultActionIdentifier:
            PixelKit.fire(Pixel.Event.subscriptionExpirationReminderNotificationTapped)
            mainCoordinator.segueToSubscriptionWelcome()
        case UNNotificationDismissActionIdentifier:
            PixelKit.fire(Pixel.Event.subscriptionExpirationReminderNotificationDismissed)
        default:
            break
        }
    }

    @MainActor
    func handleDataBrokerProtectionNotification(identifier: DataBrokerProtectionNotificationIdentifier) {
        let pixel: Pixel.Event
        switch identifier {
        case .firstScanComplete:
            pixel = .dbpNotificationOpenedFirstScanComplete
        case .firstFreemiumScanComplete:
            pixel = .dbpNotificationOpenedFirstFreemiumScanComplete
        case .firstProfileRemoved:
            pixel = .dbpNotificationOpenedFirstRemoval
        case .allInfoRemoved:
            pixel = .dbpNotificationOpenedAllRecordsRemoved
        case .oneWeekCheckIn:
            pixel = .dbpNotificationOpened1WeekCheckIn
        case .goToMarketFirstScan:
            pixel = .dbpNotificationOpenedGoToMarketFirstScan
        }
        PixelKit.fire(pixel)

        let freeScanEntryPoint: FreemiumDBPEntryPoint? = identifier == .firstFreemiumScanComplete ? .scanCompleteNotification : nil
        mainCoordinator.presentDataBrokerProtectionDashboard(freeScanEntryPoint: freeScanEntryPoint)
    }
}
