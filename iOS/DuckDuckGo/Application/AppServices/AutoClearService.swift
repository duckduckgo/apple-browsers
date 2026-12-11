//
//  AutoClearService.swift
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

import UIKit
import AIChat

protocol AutoClearServiceProtocol {

    var autoClearTask: Task<Void, Never>? { get }
    var isClearingEnabled: Bool { get }
    var isTabClearingEnabled: Bool { get }
    func waitForDataCleared() async

}

final class AutoClearService: AutoClearServiceProtocol {

    private let autoClear: AutoClearing
    private let overlayWindowManager: OverlayWindowManaging
    private let aiChatSyncCleaner: AIChatSyncCleaning
    private let application: UIApplication
    private let sharedContentClearing: AIChatSharedContentClearing

    private(set) var autoClearTask: Task<Void, Never>?

    var isClearingEnabled: Bool {
        autoClear.isClearingEnabled
    }

    var isTabClearingEnabled: Bool {
        autoClear.isTabClearingEnabled
    }

    init(autoClear: AutoClearing,
         overlayWindowManager: OverlayWindowManaging,
         aiChatSyncCleaner: AIChatSyncCleaning,
         application: UIApplication = UIApplication.shared,
         sharedContentClearing: AIChatSharedContentClearing = AIChatSharedContentClearer()) {
        self.autoClear = autoClear
        self.overlayWindowManager = overlayWindowManager
        self.aiChatSyncCleaner = aiChatSyncCleaner
        self.application = application
        self.sharedContentClearing = sharedContentClearing

        autoClearTask = Task {
            await autoClear.clearDataIfEnabled(launching: true, applicationState: .init(with: application.applicationState))
        }
    }

    // MARK: - Resume

    func resume() {
        if autoClear.isClearingDue {
            autoClearTask = Task {
                await autoClear.clearDataDueToTimeExpired(applicationState: .active)
            }
        } else {
            overlayWindowManager.removeBlankSnapshotWindow()
        }
    }

    // MARK: - Suspend

    func suspend() {
        let now = Date()
        if autoClear.isClearingEnabled {
            overlayWindowManager.displayBlankSnapshotWindow()
            Task { [aiChatSyncCleaner] in
                await aiChatSyncCleaner.recordAutoClearBackgroundTimestamp(date: now)
            }
        }
        autoClear.startClearingTimer(now.timeIntervalSince1970)
        sharedContentClearing.recordLeftForeground(at: now)
    }

    // MARK: -

    @MainActor
    func waitForDataCleared() async {
        await autoClearTask?.value
        overlayWindowManager.removeBlankSnapshotWindow()
    }

}
