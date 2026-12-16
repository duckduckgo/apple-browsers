//
//  FreeTrialConversionInstrumentationService.swift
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

import Foundation
import Combine
import Common
import FoundationExtensions
import os.log
import WideEvent

// MARK: - Free Trial Pixel Handling

/// Represents when a feature was activated during a free trial
public enum FreeTrialActivationDay: String {
    /// Day 1 of the free trial
    case d1
    /// Days 2 through 7 of the free trial
    case d2ToD7 = "d2_to_d7"
}

/// Protocol for firing free trial tracking pixels.
/// Each platform implements this with their own pixel system and naming conventions.
public protocol FreeTrialPixelHandling {
    /// Fires when a user starts a free trial
    func fireFreeTrialStart()
    /// Fires when a user activates VPN during a free trial
    func fireFreeTrialVPNActivation(activationDay: FreeTrialActivationDay)
    /// Fires when a user activates PIR during a free trial
    func fireFreeTrialPIRActivation(activationDay: FreeTrialActivationDay)
    /// Fires when a user activates Duck.ai during a free trial
    func fireFreeTrialDuckAIActivation(activationDay: FreeTrialActivationDay)
}

// MARK: - Protocol

/// Protocol for managing the free trial conversion wide event lifecycle.
public protocol FreeTrialConversionInstrumentationService: AnyObject {
    /// Starts observing subscription changes to automatically manage the wide event lifecycle.
    /// Call this once during app initialization.
    func startObservingSubscriptionChanges()

    /// Marks VPN as activated for the current free trial flow.
    func markVPNActivated()

    /// Marks PIR as activated for the current free trial flow.
    func markPIRActivated()

    /// Marks Duck.ai as activated for the current free trial flow.
    func markDuckAIActivated()
}

/// Default implementation that manages the free trial conversion wide event lifecycle.
/// Observes subscription changes to automatically start and complete the wide event.
///
/// Call `startObservingSubscriptionChanges()` once during app initialization.
/// The service will automatically:
/// - Start tracking when a user begins a free trial
/// - Complete with success when the user converts to a paid subscription
/// - Complete with failure when the trial expires without conversion
public final class DefaultFreeTrialConversionInstrumentationService: FreeTrialConversionInstrumentationService {

    private let wideEvent: WideEventManaging
    private let subscriptionStatusProvider: any SubscriptionStatusProviding
    private let pixelHandler: FreeTrialPixelHandling?
    private let subscriptionFetcher: () async -> DuckDuckGoSubscription?
    private let isFeatureEnabled: () -> Bool
    private var subscriptionObservation: AnyCancellable?

    /// Creates the service.
    /// - Parameters:
    ///   - wideEvent: Records the free trial conversion wide event.
    ///   - subscriptionStatusProvider: Delivers the subscription changes the service reacts to.
    ///   - pixelHandler: Fires the free trial pixels.
    ///   - subscriptionFetcher: Returns the current subscription when a change carries none.
    ///   - isFeatureEnabled: Whether the wide event is enabled, read on every change.
    public init(
        wideEvent: WideEventManaging,
        subscriptionStatusProvider: any SubscriptionStatusProviding,
        pixelHandler: FreeTrialPixelHandling? = nil,
        subscriptionFetcher: @escaping () async -> DuckDuckGoSubscription?,
        isFeatureEnabled: @escaping () -> Bool = { true }
    ) {
        self.wideEvent = wideEvent
        self.subscriptionStatusProvider = subscriptionStatusProvider
        self.pixelHandler = pixelHandler
        self.subscriptionFetcher = subscriptionFetcher
        self.isFeatureEnabled = isFeatureEnabled
    }

    /// Starts observing subscription changes to automatically manage the wide event lifecycle.
    /// Call this once during app initialization.
    public func startObservingSubscriptionChanges() {
        guard subscriptionObservation == nil else { return }

        subscriptionObservation = subscriptionStatusProvider.observeSubscriptionUpdates { [weak self] update in
            guard case .subscriptionChanged(let changedSubscription) = update.event else { return }
            Task {
                guard let self else { return }
                // Use the subscription the change carries. Fall back to a cache-first fetch when it carries none.
                let subscription: DuckDuckGoSubscription
                if let changedSubscription {
                    subscription = changedSubscription
                } else if let fetched = await self.subscriptionFetcher() {
                    subscription = fetched
                } else {
                    return
                }
                await self.handleSubscriptionChange(subscription)
            }
        }
    }

    /// Handles a subscription change to start or complete the wide event as appropriate.
    private func handleSubscriptionChange(_ subscription: DuckDuckGoSubscription) async {
        guard isFeatureEnabled() else { return }

        let existingFlow = wideEvent.getAllFlowData(FreeTrialConversionWideEventData.self).first

        if subscription.isActive && subscription.hasActiveTrialOffer {
            // User is in free trial. Start flow if one does not yet exist.
            guard existingFlow == nil else { return }
            let data = FreeTrialConversionWideEventData()
            wideEvent.startFlow(data)
            pixelHandler?.fireFreeTrialStart()
            Logger.subscription.log("[FreeTrialConversion] Started flow")
        } else if subscription.isActive, let data = existingFlow {
            // User is active, but not on trial. Mark the existing flow as completed.
            _ = try? await wideEvent.completeFlow(data, status: .success)
            Logger.subscription.log("[FreeTrialConversion] Completed flow with SUCCESS (user converted to paid)")
        } else if let data = existingFlow {
            // User is no longer active. Mark the existing flow as completed.
            _ = try? await wideEvent.completeFlow(data, status: .failure)
            Logger.subscription.log("[FreeTrialConversion] Completed flow with FAILURE (trial expired)")
        }
    }

    /// Marks VPN as activated for the current free trial flow.
    public func markVPNActivated() {
        guard isFeatureEnabled(),
              let data = wideEvent.getAllFlowData(FreeTrialConversionWideEventData.self).first else {
            return
        }

        if data.shouldFireVPNActivationPixel {
            pixelHandler?.fireFreeTrialVPNActivation(activationDay: data.activationDay())
        }

        data.markVPNActivated()
        wideEvent.updateFlow(data)
        Logger.subscription.log("[FreeTrialConversion] VPN activated (D1: \(data.vpnActivatedD1), D2-D7: \(data.vpnActivatedD2ToD7))")
    }

    /// Marks PIR as activated for the current free trial flow.
    public func markPIRActivated() {
        guard isFeatureEnabled(),
              let data = wideEvent.getAllFlowData(FreeTrialConversionWideEventData.self).first else {
            return
        }

        if data.shouldFirePIRActivationPixel {
            pixelHandler?.fireFreeTrialPIRActivation(activationDay: data.activationDay())
        }

        data.markPIRActivated()
        wideEvent.updateFlow(data)
        Logger.subscription.log("[FreeTrialConversion] PIR activated (D1: \(data.pirActivatedD1), D2-D7: \(data.pirActivatedD2ToD7))")
    }

    /// Marks Duck.ai as activated for the current free trial flow.
    public func markDuckAIActivated() {
        guard isFeatureEnabled(),
              let data = wideEvent.getAllFlowData(FreeTrialConversionWideEventData.self).first else {
            return
        }

        if data.shouldFireDuckAIActivationPixel {
            pixelHandler?.fireFreeTrialDuckAIActivation(activationDay: data.activationDay())
        }

        data.markDuckAIActivated()
        wideEvent.updateFlow(data)
        Logger.subscription.log("[FreeTrialConversion] Duck.ai activated (D1: \(data.duckAIActivatedD1), D2-D7: \(data.duckAIActivatedD2ToD7))")
    }
}
