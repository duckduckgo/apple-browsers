//
//  TakeABreakViewController.swift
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
import StoreKit
import Subscription
import UIKit
import UserNotifications
import WebKit

final class TakeABreakViewController: UIViewController {

    private let subscriptionManager: SubscriptionManager
    private let scheduler: TakeABreakReminderScheduler
    private let containerViewModel: SubscriptionContainerViewModel
    private let notificationCenter: UNUserNotificationCenterRepresentable = UNUserNotificationCenter.current()
    private let webView = WKWebView()
    private var didBecomeActiveCancellable: AnyCancellable?
    private var isHandlingAction = false

    init(subscriptionManager: SubscriptionManager,
         scheduler: TakeABreakReminderScheduler,
         containerViewModel: SubscriptionContainerViewModel) {
        self.subscriptionManager = subscriptionManager
        self.scheduler = scheduler
        self.containerViewModel = containerViewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let userContentController = webView.configuration.userContentController
        userContentController.add(TakeABreakMessageHandler { [weak self] action in
            self?.handle(action)
        }, name: TakeABreakPage.messageHandlerName)
        userContentController.addHandler(containerViewModel.userScript)
        containerViewModel.userScript.registerSubfeature(delegate: containerViewModel.subFeature)
        containerViewModel.subFeature.onRequestCancellation = { [weak self] in
            Task { @MainActor in self?.handleCancellationRequest() }
        }
        load(.reasons)
    }

    private func load(_ page: TakeABreakPage) {
        webView.loadHTMLString(page.html, baseURL: subscriptionManager.url(for: .baseURL))
    }

    private func handle(_ action: TakeABreakPage.Action) {
        guard !isHandlingAction else { return }

        if action == .skipReminder {
            scheduler.clearRequest()
            return
        }

        isHandlingAction = true
        Task {
            if action == .takeABreak {
                load(.schedule(accessEndDate: await accessEndDate()))
            } else if let months = action.months {
                await requestReminder(months: months)
            }
            isHandlingAction = false
        }
    }

    private func handleCancellationRequest() {
        guard !isHandlingAction else { return }

        isHandlingAction = true
        Task {
            await cancelSubscription()
            isHandlingAction = false
        }
    }
}

private extension TakeABreakViewController {

    func requestReminder(months: Int) async {
        switch await notificationCenter.authorizationStatus() {
        case .authorized, .ephemeral:
            await confirmReminder(months: months)
        case .notDetermined, .provisional:
            if (try? await notificationCenter.requestAuthorization(options: [.alert, .sound])) == true {
                await confirmReminder(months: months)
            } else {
                await presentOpenSettingsAlert(months: months)
            }
        case .denied:
            await presentOpenSettingsAlert(months: months)
        @unknown default:
            await presentOpenSettingsAlert(months: months)
        }
    }

    func confirmReminder(months: Int) async {
        scheduler.saveRequest(months: months)
        load(.cancel(months: months, accessEndDate: await accessEndDate(), includesReminder: true))
    }

    func continueWithoutReminder(months: Int) async {
        scheduler.clearRequest()
        load(.cancel(months: months, accessEndDate: await accessEndDate(), includesReminder: false))
    }

    func accessEndDate() async -> Date? {
        if let date = try? await subscriptionManager.getSubscription(forceRefresh: false)?.expiresOrRenewsAt, date > Date() {
            return date
        }
        guard let date = try? await subscriptionManager.getSubscription(forceRefresh: true)?.expiresOrRenewsAt, date > Date() else { return nil }
        return date
    }

    func presentOpenSettingsAlert(months: Int) async {
        let reminderTime = TakeABreakPage.reminderTime(months: months, accessEndDate: await accessEndDate())
        let alert = UIAlertController(title: "Get Notified When It's Time to Come Back?",
                                      message: "If you turn on notifications in Settings, we'll remind you \(reminderTime).",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Continue without reminder", style: .cancel) { [weak self] _ in
            Task { await self?.continueWithoutReminder(months: months) }
        })
        let openSettings = UIAlertAction(title: "Open Settings", style: .default) { [weak self] _ in
            self?.openNotificationSettings(months: months)
        }
        alert.addAction(openSettings)
        alert.preferredAction = openSettings
        present(alert, animated: true)
    }

    func openNotificationSettings(months: Int) {
        scheduler.saveRequest(months: months)
        didBecomeActiveCancellable = NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .first()
            .sink { [weak self] _ in
                Task { await self?.handleReturnFromSettings(months: months) }
            }
        Task {
            if !(await UIApplication.shared.openAppNotificationSettings()) {
                didBecomeActiveCancellable = nil
                presentCannotRemindAlert(months: months)
            }
        }
    }

    func handleReturnFromSettings(months: Int) async {
        switch await notificationCenter.authorizationStatus() {
        case .authorized, .ephemeral:
            await confirmReminder(months: months)
        default:
            presentCannotRemindAlert(months: months)
        }
    }

    func presentCannotRemindAlert(months: Int) {
        let alert = UIAlertController(title: "We Can't Remind You",
                                      message: "We cannot remind you if you have not authorized push notifications.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Continue without reminder", style: .default) { [weak self] _ in
            Task { await self?.continueWithoutReminder(months: months) }
        })
        present(alert, animated: true)
    }
}

private extension TakeABreakViewController {

    func cancelSubscription() async {
        guard let windowScene = view.window?.windowScene else { return }
        await dismissSheet()
        do {
            try await AppStore.showManageSubscriptions(in: windowScene)
        } catch {
            _ = await UIApplication.shared.open(subscriptionManager.url(for: .manageSubscriptionsInAppStore))
            return
        }

        for _ in 0..<15 {
            if await isCancelled() { return }
            try? await Task.sleep(nanoseconds: 2 * NSEC_PER_SEC)
        }
    }

    func dismissSheet() async {
        guard let presentingViewController else { return }
        await withCheckedContinuation { continuation in
            presentingViewController.dismiss(animated: true) { continuation.resume() }
        }
    }

    func isCancelled() async -> Bool {
        let subscription = try? await subscriptionManager.getSubscription(forceRefresh: true)
        await scheduler.updateReminder(forceRefresh: false)
        return subscription?.status == .notAutoRenewable
    }
}

private final class TakeABreakMessageHandler: NSObject, WKScriptMessageHandler {

    private let onAction: @MainActor (TakeABreakPage.Action) -> Void

    init(onAction: @escaping @MainActor (TakeABreakPage.Action) -> Void) {
        self.onAction = onAction
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let rawValue = message.body as? String, let action = TakeABreakPage.Action(rawValue: rawValue) else { return }
        onAction(action)
    }
}
