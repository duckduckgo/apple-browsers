//
//  SettingsSubscriptionStateTests.swift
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
@testable import DuckDuckGo
@_spi(Testing) @testable import Subscription
@_spi(Testing) import Networking

@Suite("Settings subscription state")
struct SettingsSubscriptionStateTests {

    @available(iOS 16, macOS 13, *)
    @Test("A purchase waiting for activation shows as activating, not expired, over a cached expired subscription", .timeLimit(.minutes(1)))
    func pendingActivationOverExpiredSubscription() async {
        let manager = SubscriptionManagerMock()
        manager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        manager.resultSubscription = .success(SubscriptionMockFactory.expiredSubscription)
        manager.isActivationPending = true

        let state = await load(manager, startingFrom: expiredState)

        #expect(state.isActivationPending)
        #expect(state.settingsConfiguration == .activating)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without a pending activation, a cached expired subscription shows as expired", .timeLimit(.minutes(1)))
    func expiredWithoutPendingActivation() async {
        let manager = SubscriptionManagerMock()
        manager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainer()
        manager.resultSubscription = .success(SubscriptionMockFactory.expiredSubscription)

        let state = await load(manager, startingFrom: expiredState)

        #expect(state.settingsConfiguration == .expired)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Once the activation is confirmed, the subscription shows as subscribed", .timeLimit(.minutes(1)))
    func activationConfirmed() async {
        let manager = SubscriptionManagerMock()
        manager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        manager.resultSubscription = .success(SubscriptionMockFactory.expiredSubscription)
        manager.isActivationPending = true
        let activating = await load(manager, startingFrom: expiredState)
        #expect(activating.settingsConfiguration == .activating)

        manager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)
        manager.resultFeatures = [.networkProtection]
        manager.isActivationPending = false
        let activated = await load(manager, startingFrom: activating)

        #expect(!activated.isActivationPending)
        #expect(activated.settingsConfiguration == .subscribed)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A pending activation never hides an active subscription with entitlements", .timeLimit(.minutes(1)))
    func pendingActivationWithActiveSubscription() async {
        let manager = SubscriptionManagerMock()
        manager.resultTokenContainer = OAuthTokensFactory.makeValidTokenContainerWithEntitlements()
        manager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)
        manager.resultFeatures = [.networkProtection]
        manager.isActivationPending = true

        let state = await load(manager, startingFrom: SettingsState.defaults.subscription)

        #expect(state.settingsConfiguration == .subscribed)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Signed out shows no subscription settings, even with a stale pending activation", .timeLimit(.minutes(1)))
    func signedOut() async {
        let manager = SubscriptionManagerMock()
        manager.isActivationPending = true

        let state = await load(manager, startingFrom: expiredState)

        #expect(state.settingsConfiguration == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The pending activation isn't cached, so it's always read again from the subscription manager", .timeLimit(.minutes(1)))
    func pendingActivationIsNotCached() throws {
        var state = SettingsState.defaults.subscription
        state.isActivationPending = true

        let decoded = try JSONDecoder().decode(SettingsState.Subscription.self, from: JSONEncoder().encode(state))

        #expect(!decoded.isActivationPending)
    }

    private var expiredState: SettingsState.Subscription {
        var state = SettingsState.defaults.subscription
        state.isSignedIn = true
        state.hasSubscription = true
        state.hasActiveSubscription = false
        return state
    }

    private func load(_ manager: SubscriptionManagerMock, startingFrom state: SettingsState.Subscription) async -> SettingsState.Subscription {
        await SettingsViewModel.loadSubscriptionState(startingFrom: state, subscriptionManager: manager, isWinBackEligible: false)
    }
}
