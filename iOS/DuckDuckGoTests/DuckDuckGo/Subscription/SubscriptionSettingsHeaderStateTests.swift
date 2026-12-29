//
//  SubscriptionSettingsHeaderStateTests.swift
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

import Foundation
import Testing
@_spi(Testing) @testable import Subscription
@testable import DuckDuckGo

@Suite("Subscription settings header state for active subscriptions")
struct SubscriptionSettingsHeaderStateTests {

    @available(iOS 16, macOS 13, *)
    @Test("A subscription that no longer auto-renews shows the expiring state with its details", .timeLimit(.minutes(1)), arguments: [false, true])
    func notAutoRenewableIsExpiring(isTrial: Bool) {
        let details = "Your subscription will expire on\nOctober 22, 2026."
        #expect(SubscriptionSettingsHeaderView.HeaderState.active(isTrial: isTrial, status: .notAutoRenewable, expiringDetails: details) == .expiring(details))
        #expect(SubscriptionSettingsHeaderView.HeaderState.active(isTrial: isTrial, status: .notAutoRenewable, expiringDetails: nil) == .expiring(nil))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Any other status keeps the subscribed or trial state", .timeLimit(.minutes(1)), arguments: [
        DuckDuckGoSubscription.Status.autoRenewable,
        .gracePeriod,
        .unknown,
        nil
    ])
    func otherStatusesKeepActiveState(status: DuckDuckGoSubscription.Status?) {
        #expect(SubscriptionSettingsHeaderView.HeaderState.active(isTrial: false, status: status, expiringDetails: nil) == .subscribed)
        #expect(SubscriptionSettingsHeaderView.HeaderState.active(isTrial: true, status: status, expiringDetails: nil) == .trial)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An inactive subscription is always expired", .timeLimit(.minutes(1)), arguments: [false, true], [false, true])
    func inactiveSubscriptionIsExpired(hasEntitlements: Bool, isTrial: Bool) {
        #expect(SubscriptionSettingsViewConfiguration(isActive: false, hasEntitlements: hasEntitlements, isTrial: isTrial) == .expired)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An active subscription without entitlements is activating", .timeLimit(.minutes(1)), arguments: [false, true])
    func activeSubscriptionWithoutEntitlementsIsActivating(isTrial: Bool) {
        #expect(SubscriptionSettingsViewConfiguration(isActive: true, hasEntitlements: false, isTrial: isTrial) == .activating)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An active subscription with entitlements is subscribed or trial", .timeLimit(.minutes(1)))
    func activeSubscriptionWithEntitlementsIsSubscribedOrTrial() {
        #expect(SubscriptionSettingsViewConfiguration(isActive: true, hasEntitlements: true, isTrial: false) == .subscribed)
        #expect(SubscriptionSettingsViewConfiguration(isActive: true, hasEntitlements: true, isTrial: true) == .trial)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Settings opens Subscription Settings with the state matching what it knows", .timeLimit(.minutes(1)))
    func settingsConfigurationMatchesSettingsState() {
        var subscription = SettingsState.defaults.subscription
        #expect(subscription.settingsConfiguration == nil)

        subscription.isSignedIn = true
        #expect(subscription.settingsConfiguration == .activating)

        subscription.hasSubscription = true
        #expect(subscription.settingsConfiguration == .expired)

        subscription.hasActiveSubscription = true
        #expect(subscription.settingsConfiguration == .activating)

        subscription.entitlements = [.networkProtection]
        #expect(subscription.settingsConfiguration == .subscribed)

        subscription.isActiveTrialOffer = true
        #expect(subscription.settingsConfiguration == .trial)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Viewing plans opens the default subscription page", .timeLimit(.minutes(1)))
    func showSubscriptionPlansOpensDefaultPage() {
        let coordinator = SubscriptionNavigationCoordinator()
        coordinator.redirectURLComponents = URLComponents(string: "https://example.com")

        coordinator.showSubscriptionPlans()

        #expect(coordinator.shouldPushSubscriptionWebView)
        #expect(coordinator.redirectURLComponents == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The win-back offer opens the win-back page", .timeLimit(.minutes(1)))
    func showWinBackOfferOpensWinBackPage() {
        let coordinator = SubscriptionNavigationCoordinator()

        coordinator.showWinBackOffer()

        #expect(coordinator.shouldPushSubscriptionWebView)
        #expect(coordinator.redirectURLComponents == SubscriptionURL.purchaseURLComponentsWithOriginAndFeaturePage(
            origin: SubscriptionFunnelOrigin.winBackSettings.rawValue,
            featurePage: SubscriptionURL.FeaturePage.winback))
    }
}
