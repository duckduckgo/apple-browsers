//
//  VPNService.swift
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
import Combine
import Core
import PixelKit

final class VPNService: NSObject {

    private let tunnelController = AppDependencyProvider.shared.networkProtectionTunnelController
    private let widgetRefreshModel = NetworkProtectionWidgetRefreshModel()
    private let tunnelDefaults = UserDefaults.networkProtectionGroupDefaults
    private let vpnFeatureVisibility: DefaultNetworkProtectionVisibility = AppDependencyProvider.shared.vpnFeatureVisibility
    private let tipKitAppEventsHandler = TipKitAppEventHandler()
    private let notificationServiceManager: NotificationServiceManaging
    private var cancellables = Set<AnyCancellable>()

    private let mainCoordinator: MainCoordinator
    private let subscriptionManager: any SubscriptionStatusProviding & SubscriptionAccountManaging
    private let application: UIApplication
    private let onboardingActivationRecorder: SubscriptionOnboardingActivationRecording
    private let onboardingVPNExperimentMetrics: OnboardingVPNDownloadReasonExperimentMetrics
    init(mainCoordinator: MainCoordinator,
         subscriptionManager: any SubscriptionStatusProviding & SubscriptionAccountManaging = AppDependencyProvider.shared.subscriptionManager,
         application: UIApplication = UIApplication.shared,
         notificationCenter: UNUserNotificationCenterRepresentable = UNUserNotificationCenter.current(),
         notificationServiceManager: NotificationServiceManaging,
         onboardingActivationRecorder: SubscriptionOnboardingActivationRecording,
         onboardingVPNExperimentMetrics: OnboardingVPNDownloadReasonExperimentMetrics,
    ) {
        self.mainCoordinator = mainCoordinator
        self.subscriptionManager = subscriptionManager
        self.application = application
        self.notificationServiceManager = notificationServiceManager
        self.onboardingActivationRecorder = onboardingActivationRecorder
        self.onboardingVPNExperimentMetrics = onboardingVPNExperimentMetrics

        notificationCenter.delegate = notificationServiceManager

        super.init()

        widgetRefreshModel.beginObservingVPNStatus()
        tipKitAppEventsHandler.appDidFinishLaunching()
        subscribeToVPNConfigurationChanges()
    }

    // MARK: - Experiment metrics

    private func subscribeToVPNConfigurationChanges() {
        tunnelController.configurationInstalledPublisher
            .sink { [weak self] in
                Task { await self?.reportVPNActivatedExperimentMetricIfNeeded() }
            }
            .store(in: &cancellables)
    }

    private func reportVPNActivatedExperimentMetricIfNeeded() async {
        let wasAlreadyActivated = onboardingActivationRecorder.recordVPNActivatedIfNeeded()
        if !wasAlreadyActivated {
            onboardingVPNExperimentMetrics.fireVPNActivated()
        }
        SubscriptionOnboardingExperiment.fireVPNActivatedMetricIfNeeded(
            isSubscriptionActive: await subscriptionManager.isActiveSubscription(),
            isAlreadyActivated: wasAlreadyActivated)
    }

    // MARK: - Resume

    @MainActor
    func resume() {
        widgetRefreshModel.refreshVPNWidget()
        presentExpiredEntitlementAlertIfNeeded()
        presentExpiredEntitlementNotificationIfNeeded()

        Task {
            await stopAndRemoveVPNIfNotAuthenticated()

            if await tunnelController.isTunnelUp {
                onboardingVPNExperimentMetrics.fireVPNUse()
            }

            if #available(iOS 17.0, *) {
                await VPNSnoozeLiveActivityManager().endSnoozeActivityIfNecessary()
            }
        }
    }

    private func presentExpiredEntitlementNotificationIfNeeded() {
        let presenter = VPNNotificationsPresenterTogglableDecorator(
            settings: AppDependencyProvider.shared.vpnSettings,
            defaults: .networkProtectionGroupDefaults,
            wrappee: NetworkProtectionUNNotificationPresenter()
        )
        presenter.showEntitlementNotification()
    }

    @MainActor
    private func presentExpiredEntitlementAlertIfNeeded() {
        if tunnelDefaults.showEntitlementAlert {
            presentExpiredEntitlementAlert()
        }
    }

    @MainActor
    private func presentExpiredEntitlementAlert() {
        let alertController = CriticalAlerts.makeExpiredEntitlementAlert {
            PixelKit.fire(Pixel.Event.vpnAccessRevokedAlertSubscribeButtonClicked)
            self.mainCoordinator.segueToDuckDuckGoSubscription(origin: SubscriptionFunnelOrigin.vpnAccessRevokedAlert.rawValue)
        }
        guard let rootViewController = application.firstKeyWindow?.rootViewController else { return }
        PixelKit.fire(Pixel.Event.vpnAccessRevokedAlertShown)
        rootViewController.present(alertController, animated: true) {
            self.tunnelDefaults.showEntitlementAlert = false
        }
    }

    private func stopAndRemoveVPNIfNotAuthenticated() async {
        let tunnelController = tunnelController
        let remover = VPNSignedOutRemover(subscriptionManager: subscriptionManager,
                                          isVPNInstalled: { await tunnelController.isInstalled },
                                          stopAndRemoveVPN: {
            await tunnelController.stop()
            await tunnelController.removeVPN(reason: .didBecomeActiveCheck)
        })
        await remover.removeVPNIfSignedOut()
    }

    // MARK: - Suspend

    func suspend() {
        // No-op
    }

    @MainActor
    var isSubscriptionPresent: Bool {
        subscriptionManager.isSubscriptionPresent()
    }

    /// Checks if the shortcut item should be shown by asking if a subscription is present, and if so, is the network protection feature included - avoiding calls to the API.
    @MainActor
    func shortcutItem() async -> UIApplicationShortcutItem? {
        guard subscriptionManager.isSubscriptionPresent(),
           let canShowVPNInUI = try? await subscriptionManager.isFeatureIncludedInSubscription(.networkProtection),
           canShowVPNInUI else {
            return nil
        }

        return UIApplicationShortcutItem(type: ShortcutKey.openVPNSettings,
                                  localizedTitle: UserText.netPOpenVPNQuickAction,
                                  localizedSubtitle: nil,
                                  icon: UIApplicationShortcutIcon(templateImageName: "ApplicationShortcutItemVPN"),
                                  userInfo: nil)
    }

}
