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

@Suite("Subscription settings presentation state")
struct SubscriptionSettingsHeaderStateTests {

    @available(iOS 16, macOS 13, *)
    @Test("A refreshed inactive subscription aligns every expired presentation decision", .timeLimit(.minutes(1)), arguments: [
        DuckDuckGoSubscription.Status.expired,
        .inactive
    ])
    func refreshedInactiveSubscriptionIsExpiredEverywhere(status: DuckDuckGoSubscription.Status) {
        let subscription = SubscriptionMockFactory.subscription(status: status)

        let state = SubscriptionSettingsPresentationState(subscriptionInfo: subscription,
                                                          hasAnyEntitlements: false)

        #expect(state == .expired)
        #expect(state.headerState(subscriptionDetails: "Expired details", expiringDetails: nil) == .expired("Expired details"))
        #expect(!state.hasActiveSubscription)
        #expect(state.showsDevices)
        #expect(state.showsSubscriptionManagement)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A refreshed active subscription overrides the initial activating configuration", .timeLimit(.minutes(1)))
    func refreshedActiveSubscriptionOverridesActivatingConfiguration() {
        let subscription = SubscriptionMockFactory.subscription(status: .autoRenewable)

        let state = SubscriptionSettingsPresentationState(subscriptionInfo: subscription,
                                                          hasAnyEntitlements: true)

        #expect(state == .subscribed)
        #expect(state.hasActiveSubscription)
        #expect(state.showsDevices)
        #expect(state.showsSubscriptionManagement)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An active subscription without entitlements remains activating", .timeLimit(.minutes(1)))
    func activeSubscriptionWithoutEntitlementsRemainsActivating() {
        let subscription = SubscriptionMockFactory.subscription(status: .autoRenewable)

        let state = SubscriptionSettingsPresentationState(subscriptionInfo: subscription,
                                                          hasAnyEntitlements: false)

        #expect(state == .activating)
        #expect(state.headerState(subscriptionDetails: "", expiringDetails: nil) == .activating)
        #expect(!state.hasActiveSubscription)
        #expect(!state.showsDevices)
        #expect(!state.showsSubscriptionManagement)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The initial configuration is the default before subscription details load", .timeLimit(.minutes(1)), arguments: [
        (SubscriptionSettingsViewConfiguration.subscribed, SubscriptionSettingsPresentationState.subscribed),
        (.expired, .expired),
        (.activating, .activating),
        (.trial, .trial)
    ])
    func initialConfigurationIsLoadingDefault(
        configuration: SubscriptionSettingsViewConfiguration,
        expectedState: SubscriptionSettingsPresentationState
    ) {
        let state = SubscriptionSettingsPresentationState(initialConfiguration: configuration)

        #expect(state == expectedState)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subscription that no longer auto-renews aligns every active presentation decision", .timeLimit(.minutes(1)), arguments: [false, true])
    func notAutoRenewableIsExpiringEverywhere(isTrial: Bool) {
        let details = "Your subscription will expire on\nOctober 22, 2026."
        let subscription = SubscriptionMockFactory.subscription(status: .notAutoRenewable,
                                                                activeOffers: isTrial ? [DuckDuckGoSubscription.Offer(type: .trial)] : [])

        let state = SubscriptionSettingsPresentationState(subscriptionInfo: subscription,
                                                          hasAnyEntitlements: true)

        #expect(state == .expiring)
        #expect(state.headerState(subscriptionDetails: "", expiringDetails: details) == .expiring(details))
        #expect(state.headerState(subscriptionDetails: "", expiringDetails: nil) == .expiring(nil))
        #expect(state.hasActiveSubscription)
        #expect(state.showsDevices)
        #expect(state.showsSubscriptionManagement)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A refreshed trial overrides the initial subscribed configuration", .timeLimit(.minutes(1)))
    func refreshedTrialOverridesSubscribedConfiguration() {
        let subscription = SubscriptionMockFactory.subscription(status: .autoRenewable,
                                                                activeOffers: [DuckDuckGoSubscription.Offer(type: .trial)])

        let state = SubscriptionSettingsPresentationState(subscriptionInfo: subscription,
                                                          hasAnyEntitlements: true)

        #expect(state == .trial)
        #expect(state.headerState(subscriptionDetails: "", expiringDetails: nil) == .trial)
        #expect(state.hasActiveSubscription)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Renewing after an in-place expiration always opens subscription plans", .timeLimit(.minutes(1)))
    func renewalOpensSubscriptionPlans() {
        let coordinator = SubscriptionNavigationCoordinator()
        coordinator.redirectURLComponents = URLComponents(string: "https://example.com")

        coordinator.showSubscriptionPlans()

        #expect(coordinator.shouldPushSubscriptionWebView)
        #expect(coordinator.redirectURLComponents == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Win-back renewal after an in-place expiration opens the offer", .timeLimit(.minutes(1)))
    func renewalOpensWinBackOffer() {
        let coordinator = SubscriptionNavigationCoordinator()
        let expectedURL = SubscriptionURL.purchaseURLComponentsWithOriginAndFeaturePage(
            origin: SubscriptionFunnelOrigin.winBackSettings.rawValue,
            featurePage: SubscriptionURL.FeaturePage.winback
        )

        coordinator.showWinBackOffer()

        #expect(coordinator.shouldPushSubscriptionWebView)
        #expect(coordinator.redirectURLComponents == expectedURL)
    }
}
