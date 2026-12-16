//
//  WideEventService.swift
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

import Foundation
import BrowserServicesKit
import DDGSync
import PrivacyConfig
import WideEvent
import Subscription
import PixelKit
import VPN

actor WideEventService {
    private let wideEvent: WideEventManaging
    private let subscriptionManager: SubscriptionManager
    private let subscriptionCancellationObserver: SubscriptionWideEventObserving
    private let isSyncSetupWideEventEnabled: () -> Bool
    private let subscriptionUndoCancellationObserver: SubscriptionWideEventObserving
    private let pixelFiring: (any PixelKitFiring)?

    private var isProcessing = false
    private var isProcessingLaunchOnlyEvents = false

    init(wideEvent: WideEventManaging,
         subscriptionManager: SubscriptionManager,
         isSyncSetupWideEventEnabled: @escaping () -> Bool,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.wideEvent = wideEvent
        self.pixelFiring = pixelFiring
        self.subscriptionManager = subscriptionManager
        self.isSyncSetupWideEventEnabled = isSyncSetupWideEventEnabled
        self.subscriptionCancellationObserver = Self.makeSubscriptionCancellationObserver(wideEvent: wideEvent,
                                                                                         subscriptionManager: subscriptionManager)
        self.subscriptionUndoCancellationObserver = Self.makeSubscriptionUndoCancellationObserver(wideEvent: wideEvent,
                                                                                                 subscriptionManager: subscriptionManager,
                                                                                                 pixelFiring: pixelFiring)
    }

    nonisolated func resume() {
        Task {
            // A warm foreground is NOT a launch: the process that started any in-flight flow is still
            // alive, so launch-only events (e.g. AuthV2 token refresh / invalid-token recovery) must not
            // be reconciled here, or we'd close a journey that may still be running. They are completed
            // only on cold launch, when a restarted process proves the prior journey is genuinely stalled.
            await sendPendingEvents(trigger: .appLaunch, includingLaunchOnlyEvents: false)
        }
    }

    func sendPendingEvents(trigger: WideEventCompletionTrigger, includingLaunchOnlyEvents: Bool = true) async {
        if !isProcessing {
            isProcessing = true

            await processCompletion(SubscriptionRestoreWideEventData.self, trigger: trigger)
            await processCompletion(VPNConnectionWideEventData.self, trigger: trigger)
            await processSubscriptionPurchaseCompletion(trigger: trigger)
            await processCompletion(DataImportWideEventData.self, trigger: trigger)
            await processCompletion(PostIdleSessionWideEventData.self, trigger: trigger)
            await processCompletion(NewTabPageSessionWideEventData.self, trigger: trigger)
            await processSubscriptionCancellationCompletion(trigger: trigger)
            await processSubscriptionUndoCancellationCompletion(trigger: trigger)

            isProcessing = false
        }

        if includingLaunchOnlyEvents {
            await processLaunchOnlyEvents(trigger: trigger)
        }
    }

    private func processLaunchOnlyEvents(trigger: WideEventCompletionTrigger) async {
        guard !isProcessingLaunchOnlyEvents else { return }
        isProcessingLaunchOnlyEvents = true
        // Launch-only: only a cold launch proves a still-pending refresh is genuinely stalled.
        await processCompletion(AuthV2TokenRefreshWideEventData.self, trigger: trigger)
        await processCompletion(SyncSetupWideEventData.self, trigger: trigger, isEnabled: isSyncSetupWideEventEnabled())
        await closeUnpaidStripeCheckouts(trigger: trigger)
        isProcessingLaunchOnlyEvents = false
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
        for data in wideEvent.getAllFlowData(SubscriptionPurchaseWideEventData.self) where !Self.isUnpaidStripeCheckout(data) {
            data.entitlementsChecker = { [weak self] in
                await self?.checkForCurrentEntitlements() ?? false
            }

            if case .complete(let status) = await data.completionDecision(for: trigger) {
                _ = try? await wideEvent.completeFlow(data, status: status)
            }
        }
    }

    private func closeUnpaidStripeCheckouts(trigger: WideEventCompletionTrigger) async {
        for data in wideEvent.getAllFlowData(SubscriptionPurchaseWideEventData.self) where Self.isUnpaidStripeCheckout(data) {
            if case .complete(let status) = await data.completionDecision(for: trigger) {
                _ = try? await wideEvent.completeFlow(data, status: status)
            }
        }
    }

    private func processSubscriptionCancellationCompletion(trigger: WideEventCompletionTrigger) async {
        for data in wideEvent.getAllFlowData(SubscriptionCancellationWideEventData.self) {
            data.subscriptionChecker = { [subscriptionManager] in
                try await subscriptionManager.getSubscription(forceRefresh: true)
            }

            if case .complete(let status) = await data.completionDecision(for: trigger) {
                _ = try? await wideEvent.completeFlow(data, status: status)
            }
        }
    }

    private func processSubscriptionUndoCancellationCompletion(trigger: WideEventCompletionTrigger) async {
        for data in wideEvent.getAllFlowData(SubscriptionUndoCancellationWideEventData.self) {
            data.subscriptionChecker = { [subscriptionManager] in
                try await subscriptionManager.getSubscription(forceRefresh: true)
            }

            if case .complete(let status) = await data.completionDecision(for: trigger),
               wideEvent.getFlowData(SubscriptionUndoCancellationWideEventData.self, globalID: data.globalData.id) != nil {
                if case .success = status {
                    pixelFiring?.fire(SubscriptionPixel.subscriptionSettingsUndoCancellationSuccess(isTrial: data.isTrial, method: data.method),
                                      frequency: .dailyAndCount)
                }
                _ = try? await wideEvent.completeFlow(data, status: status)
            }
        }
    }

    private static func isUnpaidStripeCheckout(_ data: SubscriptionPurchaseWideEventData) -> Bool {
        data.purchasePlatform == .stripe && data.activateAccountDuration == nil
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

extension WideEventService {

    private static func makeSubscriptionCancellationObserver(wideEvent: WideEventManaging,
                                                             subscriptionManager: SubscriptionManager) -> SubscriptionWideEventObserving {
        let observer = SubscriptionCancellationWideEventObserver(
            wideEvent: wideEvent,
            subscriptionFetcher: { try await subscriptionManager.getSubscription() }
        )
        observer.startObservingSubscriptionChanges()
        return observer
    }

    private static func makeSubscriptionUndoCancellationObserver(wideEvent: WideEventManaging,
                                                                 subscriptionManager: SubscriptionManager,
                                                                 pixelFiring: (any PixelKitFiring)?) -> SubscriptionWideEventObserving {
        let observer = SubscriptionUndoCancellationWideEventObserver(
            wideEvent: wideEvent,
            pixelFiring: pixelFiring,
            subscriptionFetcher: { try await subscriptionManager.getSubscription() }
        )
        observer.startObservingSubscriptionChanges()
        return observer
    }
}

struct WideEventFeatureFlagAdapter: WideEventFeatureFlagProviding {
    private let featureFlagger: FeatureFlagger

    init(featureFlagger: FeatureFlagger) {
        self.featureFlagger = featureFlagger
    }

    func isEnabled(_ flag: WideEventFeatureFlag) -> Bool {
        // There are no flags defined currently, but please replace this with a switch statement when a new flag is added.
        return true
    }
}
