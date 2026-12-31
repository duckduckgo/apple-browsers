//
//  TakeABreakResubscriber.swift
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

import Networking
import StoreKit
import Subscription
import UIKit
import WideEvent

@MainActor
final class TakeABreakResubscriber {

    static let shared = TakeABreakResubscriber(subscriptionManager: AppDependencyProvider.shared.subscriptionManager,
                                               wideEvent: AppDependencyProvider.shared.wideEvent)

    private let subscriptionManager: SubscriptionManager
    private let purchaseFlow: AppStorePurchaseFlow
    private weak var planController: TakeABreakPlanController?
    private var isLoadingPlan = false
    private var isPurchasing = false
    private var failure: (title: String, message: String)?

    private init(subscriptionManager: SubscriptionManager, wideEvent: WideEventManaging) {
        self.subscriptionManager = subscriptionManager
        self.purchaseFlow = SubscriptionPagesUseSubscriptionFeatureDependencies.make(subscriptionManager: subscriptionManager,
                                                                                     wideEvent: wideEvent).appStorePurchaseFlow
    }

    func showPlan(onAlreadySubscribed: @MainActor () -> Void,
                  onOpenPlans: @escaping @MainActor () -> Void) async {
        guard !isLoadingPlan, planController == nil else { return }
        isLoadingPlan = true
        defer { isLoadingPlan = false }

        await waitUntilAppIsActive()
        let subscription = try? await subscriptionManager.getSubscription(forceRefresh: true)
        if let subscription, subscription.isActive, subscription.status != .notAutoRenewable {
            onAlreadySubscribed()
            return
        }
        guard let plan = await loadPlan(for: subscription) else {
            onOpenPlans()
            return
        }

        let controller = TakeABreakPlanController(plan: plan, onResubscribe: { [weak self] in
            Task { await self?.resubscribe(productID: plan.productID) }
        }, onSeeOtherPlans: { [weak self] in
            Task {
                if let controller = self?.planController {
                    await self?.dismiss(controller)
                }
                onOpenPlans()
            }
        })
        planController = controller
        await present(controller)
    }

    private func loadPlan(for subscription: DuckDuckGoSubscription?) async -> TakeABreakPlan? {
        guard var productID = await lastPurchasedProductID() else { return nil }
        if let subscription, subscription.isActive {
            productID = subscription.availableChanges?.currentProductId ?? subscription.productId
        }

        let storePurchaseManager = subscriptionManager.storePurchaseManager()
        await storePurchaseManager.updateAvailableProducts()
        guard let availableProducts = (storePurchaseManager as? DefaultStorePurchaseManager)?.availableProducts,
              let product = availableProducts.first(where: { $0.id == productID }) else { return nil }

        let tier: TierName = product.isProTierProduct ? .pro : .plus
        let entitlements = await entitlements(for: productID, tier: tier, subscription: subscription)
        let features = Set(entitlements.compactMap(SubscriptionOnboardingChecklistItem.init(entitlement:)))
        return TakeABreakPlan(productID: productID,
                              name: tier == .pro ? "Pro Plan" : "Plus Plan",
                              price: "\(product.displayPrice) per \(product.isMonthly ? "month" : "year")",
                              features: SubscriptionOnboardingChecklistItem.allCases.filter(features.contains))
    }

    private func entitlements(for productID: String, tier: TierName, subscription: DuckDuckGoSubscription?) async -> [SubscriptionEntitlement] {
        if let subscription, subscription.productId == productID, let features = subscription.features, !features.isEmpty {
            return features
        }
        guard case .success(let options) = await subscriptionManager.storePurchaseManager().subscriptionTierOptions() else { return [] }
        return options.products.first { $0.tier == tier }?.features.map(\.product) ?? []
    }

    private func resubscribe(productID: String) async {
        guard !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }

        failure = nil

        await restartSubscription(productID: productID)
        let isRestarted = (try? await subscriptionManager.getSubscription(forceRefresh: false))?.status == .autoRenewable
        if isRestarted, let planController {
            await dismiss(planController)
        }
        presentFailureIfNeeded()
    }

    private func restartSubscription(productID: String) async {
        let subscription = try? await subscriptionManager.getSubscription(forceRefresh: true)
        if let subscription, subscription.isActive {
            guard subscription.status == .notAutoRenewable else { return }
            await keep(productID: productID, canRetry: true)
        } else {
            await repurchase(productID: productID)
        }
        await TakeABreakReminderScheduler.shared.updateReminder(forceRefresh: false)
    }

    private func keep(productID: String, canRetry: Bool) async {
        switch await purchaseFlow.keepSubscription(productID: productID) {
        case .success:
            let refreshed = try? await subscriptionManager.getSubscription(forceRefresh: false)
            if canRetry, refreshed?.status == .notAutoRenewable {
                await keep(productID: productID, canRetry: false)
            }
        case .failure(.cancelledByUser), .failure(.transactionPendingAuthentication):
            break
        case .failure(.confirmationFailed(let error)):
            setFailure(error)
        case .failure:
            await showManageSubscriptions()
        }
    }

    private func repurchase(productID: String) async {
        switch await purchaseFlow.purchaseSubscription(with: productID) {
        case .success(let purchase):
            if case .failure(let error) = await purchaseFlow.completeSubscriptionPurchase(with: purchase.transactionJWS,
                                                                                         isFreeTrial: purchase.isFreeTrial,
                                                                                         experimentAttribution: nil) {
                setFailure(error)
            }
        case .failure(.activeSubscriptionAlreadyPresent):
            if let subscription = try? await subscriptionManager.getSubscription(forceRefresh: true),
               subscription.status == .notAutoRenewable {
                await keep(productID: productID, canRetry: true)
            }
        case .failure(.cancelledByUser), .failure(.transactionPendingAuthentication):
            break
        case .failure(let error):
            setFailure(error)
        }
    }

    private func lastPurchasedProductID() async -> String? {
        let accountID = (try? await subscriptionManager.getTokenContainer(policy: .local))
            .flatMap { UUID(uuidString: $0.decodedAccessToken.externalID) }
        var latest: StoreKit.Transaction?
        for await result in StoreKit.Transaction.all {
            guard case .verified(let transaction) = result,
                  transaction.productType == .autoRenewable,
                  transaction.revocationDate == nil else { continue }
            if let accountID, let token = transaction.appAccountToken, token != accountID { continue }
            if transaction.purchaseDate > latest?.purchaseDate ?? .distantPast {
                latest = transaction
            }
        }
        return latest?.productID
    }

    private func showManageSubscriptions() async {
        guard let windowScene = UIApplication.shared.firstKeyWindow?.windowScene else { return }
        try? await AppStore.showManageSubscriptions(in: windowScene)
        _ = try? await subscriptionManager.getSubscription(forceRefresh: true)
    }

    private func waitUntilAppIsActive() async {
        for _ in 0..<100 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(nanoseconds: 100 * NSEC_PER_MSEC)
        }
    }

    private var topViewController: UIViewController? {
        UIApplication.shared.firstKeyWindow?.rootViewController?.topPresentedViewController
    }

    private func setFailure(_ error: AppStorePurchaseFlowError) {
        failure = (title: "Couldn't Restart Your Subscription", message: error.description)
    }

    private func present(_ controller: UIViewController) async {
        topViewController?.present(controller, animated: true)
        repeat {
            try? await Task.sleep(nanoseconds: 100 * NSEC_PER_MSEC)
        } while controller.isBeingPresented
    }

    private func dismiss(_ controller: UIViewController) async {
        guard let presenter = controller.presentingViewController else { return }
        await withCheckedContinuation { continuation in
            presenter.dismiss(animated: true) { continuation.resume() }
        }
    }

    private func presentFailureIfNeeded() {
        guard let failure else { return }
        let alert = UIAlertController(title: failure.title, message: failure.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        topViewController?.present(alert, animated: true)
    }
}
