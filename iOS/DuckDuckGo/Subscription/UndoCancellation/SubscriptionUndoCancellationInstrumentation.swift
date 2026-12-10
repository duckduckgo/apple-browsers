//
//  SubscriptionUndoCancellationInstrumentation.swift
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

import Common
import Foundation
import PixelKit
import Subscription
import WideEvent

protocol SubscriptionUndoCancellationInstrumenting: AnyObject {
    func keepSubscriptionShown(subscription: DuckDuckGoSubscription)
    func keepSubscriptionTapped(subscription: DuckDuckGoSubscription, productID: String)
    func keepSubscriptionFinished(with result: Result<AppStorePurchaseFlow.TransactionJWS, AppStorePurchaseFlowError>)
    func inAppPurchaseRefreshed(subscription: DuckDuckGoSubscription)
}

enum SubscriptionUndoCancellationError: Error {
    /// Found during testing: the App Store re-purchase can return success without showing a purchase sheet,
    /// and the backend confirms it, while the subscription still has auto-renewal off.
    case renewalNotRestored
}

final class SubscriptionUndoCancellationInstrumentation: SubscriptionUndoCancellationInstrumenting {

    private let pixelFiring: PixelFiring?
    private let wideEvent: WideEventManaging?
    private let notificationCenter: NotificationCenter
    private let now: () -> Date
    private var hasFiredShown = false
    private var flow: SubscriptionUndoCancellationWideEventData?
    private var subscriptionObserver: NSObjectProtocol?

    init(pixelFiring: PixelFiring? = PixelKit.shared,
         wideEvent: WideEventManaging? = nil,
         notificationCenter: NotificationCenter = .default,
         now: @escaping () -> Date = Date.init) {
        self.pixelFiring = pixelFiring
        self.wideEvent = wideEvent
        self.notificationCenter = notificationCenter
        self.now = now
    }

    deinit {
        if let subscriptionObserver {
            notificationCenter.removeObserver(subscriptionObserver)
        }
    }

    func startObservingSubscriptionChanges() {
        guard subscriptionObserver == nil else { return }
        subscriptionObserver = notificationCenter.addObserver(forName: .subscriptionDidChange, object: nil, queue: nil) { [weak self] notification in
            guard SubscriptionUndoCancellationWideEventData.isRenewalOn(notification.userInfo?[UserDefaultsCacheKey.subscription] as? DuckDuckGoSubscription) else {
                return
            }
            self?.endPendingFlowsAsRenewed()
        }
    }

    func keepSubscriptionShown(subscription: DuckDuckGoSubscription) {
        guard !hasFiredShown else { return }
        hasFiredShown = true
        pixelFiring?.fire(SubscriptionPixel.subscriptionSettingsUndoCancellationShown(isTrial: subscription.hasActiveTrialOffer),
                          frequency: .dailyAndCount)
    }

    func keepSubscriptionTapped(subscription: DuckDuckGoSubscription, productID: String) {
        pixelFiring?.fire(SubscriptionPixel.subscriptionSettingsUndoCancellationClick(isTrial: subscription.hasActiveTrialOffer),
                          frequency: .dailyAndCount)

        for openFlow in wideEvent?.getAllFlowData(SubscriptionUndoCancellationWideEventData.self) ?? [] {
            wideEvent?.completeFlow(openFlow, status: openFlow.unresolvedStatus(.retried), onComplete: { _, _ in })
        }

        let tapDate = now()
        let data = SubscriptionUndoCancellationWideEventData(
            plan: productID,
            isTrial: subscription.hasActiveTrialOffer,
            daysToExpiry: .init(from: tapDate, to: subscription.expiresOrRenewsAt),
            startDate: tapDate
        )
        flow = data
        wideEvent?.startFlow(data)
    }

    func keepSubscriptionFinished(with result: Result<AppStorePurchaseFlow.TransactionJWS, AppStorePurchaseFlowError>) {
        guard let flow else { return }

        switch result {
        case .success, .failure(.transactionPendingAuthentication):
            break
        case .failure(.cancelledByUser):
            endFlow(flow, status: .cancelled)
        case .failure(.confirmationFailed(let confirmationError)):
            recordStepFailure(flow, reason: Self.confirmationFailureReason(for: confirmationError), error: AppStorePurchaseFlowError.confirmationFailed(confirmationError))
        case .failure(let error):
            flow.method = .store
            recordStepFailure(flow, reason: Self.storeFailureReason(for: error), error: error)
        }
    }

    func inAppPurchaseRefreshed(subscription: DuckDuckGoSubscription) {
        guard let flow else { return }
        if SubscriptionUndoCancellationWideEventData.isRenewalOn(subscription) {
            endFlowAsRenewed(flow)
        } else if subscription.status == .notAutoRenewable {
            recordStepFailure(flow, reason: .renewalNotRestored, error: SubscriptionUndoCancellationError.renewalNotRestored)
            endFlow(flow, status: .failure)
        }
    }

    func checkPendingFlows(subscriptionChecker: @escaping () async throws -> DuckDuckGoSubscription?) async {
        guard let wideEvent else { return }
        for data in wideEvent.getAllFlowData(SubscriptionUndoCancellationWideEventData.self) {
            data.subscriptionChecker = subscriptionChecker
            guard case .complete(let status) = await data.completionDecision(for: .appLaunch), isPending(data) else { continue }
            if case .success = status {
                fireSuccessPixel(for: data)
            }
            _ = try? await wideEvent.completeFlow(data, status: status)
        }
    }

    private func endPendingFlowsAsRenewed() {
        for data in wideEvent?.getAllFlowData(SubscriptionUndoCancellationWideEventData.self) ?? [] {
            endFlowAsRenewed(data)
        }
    }

    private func endFlowAsRenewed(_ flow: SubscriptionUndoCancellationWideEventData) {
        guard isPending(flow) else {
            self.flow = nil
            return
        }
        flow.endActivation(at: now())
        fireSuccessPixel(for: flow)
        endFlow(flow, status: .success())
    }

    private func fireSuccessPixel(for flow: SubscriptionUndoCancellationWideEventData) {
        pixelFiring?.fire(SubscriptionPixel.subscriptionSettingsUndoCancellationSuccess(isTrial: flow.isTrial, method: flow.method),
                          frequency: .dailyAndCount)
    }

    private func recordStepFailure(_ flow: SubscriptionUndoCancellationWideEventData,
                                   reason: SubscriptionUndoCancellationFailureReason,
                                   error: Error) {
        guard isPending(flow) else {
            self.flow = nil
            return
        }
        pixelFiring?.fire(SubscriptionPixel.subscriptionSettingsUndoCancellationFailure(error: error),
                          frequency: .dailyAndCount)
        flow.markFailed(reason: reason, error: error)
        wideEvent?.updateFlow(flow)
    }

    private func endFlow(_ flow: SubscriptionUndoCancellationWideEventData, status: WideEventStatus) {
        if isPending(flow) {
            wideEvent?.completeFlow(flow, status: status, onComplete: { _, _ in })
        }
        self.flow = nil
    }

    private func isPending(_ flow: SubscriptionUndoCancellationWideEventData) -> Bool {
        guard let wideEvent else { return true }
        return wideEvent.getFlowData(SubscriptionUndoCancellationWideEventData.self, globalID: flow.globalData.id) != nil
    }

    private static func confirmationFailureReason(for error: AppStorePurchaseFlowError) -> SubscriptionUndoCancellationFailureReason {
        switch error {
        case .missingEntitlements, .purchaseFailed(AppStoreRestoreFlowError.subscriptionExpired):
            return .confirmNotActive
        default:
            return .confirmRequestFailed
        }
    }

    private static func storeFailureReason(for error: AppStorePurchaseFlowError) -> SubscriptionUndoCancellationFailureReason {
        switch error {
        case .productNotOwned:
            return .productNotOwned
        case .internalError:
            return .accountUnavailable
        case .noProductsFound:
            return .productNotFound
        default:
            return .billingFlowFailed
        }
    }
}
