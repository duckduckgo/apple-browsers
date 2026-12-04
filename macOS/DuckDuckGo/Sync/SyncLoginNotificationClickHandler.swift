//
//  SyncLoginNotificationClickHandler.swift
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
import PrivacyConfig
import UserNotifications

@MainActor
final class SyncLoginNotificationClickHandler {
    private let featureFlagger: FeatureFlagger
    private let syncService: () -> DDGSyncing?
    private let windowControllers: WindowControllersManagerProtocol
    private let instrumentation: any SyncDeviceActivityInstrumentation
    private var sheetObserver: AnyCancellable?

    init(featureFlagger: FeatureFlagger,
         syncService: @escaping () -> DDGSyncing?,
         windowControllers: WindowControllersManagerProtocol,
         instrumentation: any SyncDeviceActivityInstrumentation = DefaultSyncDeviceActivityInstrumentation()) {
        self.featureFlagger = featureFlagger
        self.syncService = syncService
        self.windowControllers = windowControllers
        self.instrumentation = instrumentation
    }

    func handle(_ response: UNNotificationResponse) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let accountID = response.notification.request.content.userInfo[SyncLoginNotificationService.accountIDKey] as? String else { return }

        instrumentation.record(.notificationTapped)

        let target = windowControllers.mainWindowController ?? windowControllers.lastKeyMainWindowController
        if let target, let window = target.window {
            openWhenReady(for: accountID, in: window) { [weak self, weak target] in
                guard let self, let target,
                      windowControllers.mainWindowControllers.contains(where: { $0 === target }) else { return }
                windowControllers.showTab(with: Self.settingsContent(for: accountID), in: target)
            }
        } else {
            openWhenReady(for: accountID, in: nil) { [weak self] in
                self?.windowControllers.showTab(with: Self.settingsContent(for: accountID))
            }
        }
    }

    func openWhenReady(for accountID: String, in window: NSWindow?, present: @escaping @MainActor () -> Void) {
        guard let syncService = syncService(),
              Self.canOpenActivity(for: accountID, syncService: syncService, featureFlagger: featureFlagger) else { return }

        sheetObserver = nil
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        guard let window, window.attachedSheet != nil else {
            present()
            return
        }

        let center = NotificationCenter.default
        sheetObserver = center.publisher(for: NSWindow.didEndSheetNotification, object: window)
            .merge(with: center.publisher(for: NSWindow.willCloseNotification, object: window))
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak window] notification in
                guard let self else { return }
                sheetObserver = nil
                guard notification.name == NSWindow.didEndSheetNotification, let window else { return }
                openWhenReady(for: accountID, in: window, present: present)
            }
    }

    private static func settingsContent(for accountID: String) -> Tab.TabContent {
        .settings(pane: .sync, syncSource: SyncSettingsLaunch(deviceActivityAccountID: accountID))
    }

    static func canOpenActivity(for accountID: String, syncService: DDGSyncing, featureFlagger: FeatureFlagger) -> Bool {
        featureFlagger.isFeatureOn(.syncLoginAuditLog)
            && (syncService.authState == .active || syncService.authState == .addingNewDevice)
            && syncService.account?.userId == accountID
    }
}
