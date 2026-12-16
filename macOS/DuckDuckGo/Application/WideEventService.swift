//
//  WideEventService.swift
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

import Foundation
import BrowserServicesKit
import DDGSync
import WideEvent
import Subscription
import VPN

actor WideEventService {
    private let wideEvent: WideEventManaging
    private let subscriptionManager: any SubscriptionStatusProviding
    private let isSyncSetupWideEventEnabled: () -> Bool

    private var isProcessing = false

    init(wideEvent: WideEventManaging, subscriptionManager: any SubscriptionStatusProviding, isSyncSetupWideEventEnabled: @escaping () -> Bool) {
        self.wideEvent = wideEvent
        self.subscriptionManager = subscriptionManager
        self.isSyncSetupWideEventEnabled = isSyncSetupWideEventEnabled
    }

    func sendPendingEvents() async {
        await sendPendingEvents(trigger: .appLaunch)
    }

    func sendPendingEvents(trigger: WideEventCompletionTrigger) async {
        guard !isProcessing else { return }
        isProcessing = true

        await processCompletion(SubscriptionRestoreWideEventData.self, trigger: trigger)
        await processCompletion(VPNConnectionWideEventData.self, trigger: trigger)
        await processSubscriptionPurchaseCompletion(trigger: trigger)
        await processCompletion(DataImportWideEventData.self, trigger: trigger)
        await processCompletion(AuthV2TokenRefreshWideEventData.self, trigger: trigger)
        await processCompletion(SyncSetupWideEventData.self, trigger: trigger, isEnabled: isSyncSetupWideEventEnabled())

        isProcessing = false
    }

    private func processCompletion<T: WideEventData>(_ type: T.Type, trigger: WideEventCompletionTrigger, isEnabled: Bool = true) async {
        for data in wideEvent.getAllFlowData(T.self) {
            guard case .complete(let status) = await data.completionDecision(for: trigger) else { continue }
            if isEnabled {
                _ = try? await wideEvent.completeFlow(data, status: status)
            } else {
                wideEvent.discardFlow(data)
            }
        }
    }

    private func processSubscriptionPurchaseCompletion(trigger: WideEventCompletionTrigger) async {
        for data in wideEvent.getAllFlowData(SubscriptionPurchaseWideEventData.self) {
            data.entitlementsChecker = { [weak self] in
                await self?.checkForCurrentEntitlements() ?? false
            }

            if case .complete(let status) = await data.completionDecision(for: trigger) {
                _ = try? await wideEvent.completeFlow(data, status: status)
            }
        }
    }

    private func checkForCurrentEntitlements() async -> Bool {
        do {
            let entitlements = try await subscriptionManager.currentSubscriptionFeatures(forceRefresh: true)
            return !entitlements.isEmpty
        } catch {
            return false
        }
    }
}
