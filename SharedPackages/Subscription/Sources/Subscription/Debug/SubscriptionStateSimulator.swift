//
//  SubscriptionStateSimulator.swift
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

import Combine
import Foundation
import Networking
import Persistence

/// A fake subscription state the Settings UI shows in place of the real one, set from the debug menu.
public enum SimulatedSubscriptionState: String, CaseIterable, Codable, Sendable {
    case signedOut
    case signedOutWinBackEligible
    case signedInNoSubscription
    case expired
    case expiredWinBackEligible
    case activeMissingEntitlements
    case active
    case activeFreeTrial

    /// The name shown in the debug menu.
    public var title: String {
        switch self {
        case .signedOut: return "Signed out"
        case .signedOutWinBackEligible: return "Signed out, win-back eligible"
        case .signedInNoSubscription: return "Signed in, no subscription"
        case .expired: return "Expired"
        case .expiredWinBackEligible: return "Expired, win-back eligible"
        case .activeMissingEntitlements: return "Active, missing entitlements"
        case .active: return "Active"
        case .activeFreeTrial: return "Active free trial"
        }
    }

    /// Whether the user is signed in to a subscription account.
    public var isSignedIn: Bool {
        switch self {
        case .signedOut, .signedOutWinBackEligible: return false
        default: return true
        }
    }

    /// Whether the account has a subscription, active or not.
    public var hasSubscription: Bool {
        subscription != nil
    }

    /// Whether the subscription is active.
    public var isActive: Bool {
        subscription?.isActive ?? false
    }

    /// Whether the subscription is in a free trial.
    public var isFreeTrial: Bool {
        self == .activeFreeTrial
    }

    /// Whether the win-back offer is available.
    public var isWinBackEligible: Bool {
        self == .signedOutWinBackEligible || self == .expiredWinBackEligible
    }

    /// The features included in the subscription plan.
    public var subscriptionFeatures: [SubscriptionEntitlement] {
        hasSubscription ? Self.allFeatures : []
    }

    /// The features the user is entitled to use.
    public var entitlements: [SubscriptionEntitlement] {
        switch self {
        case .active, .activeFreeTrial: return Self.allFeatures
        default: return []
        }
    }

    /// The subscription the backend would return, or nil when there is none.
    public var subscription: DuckDuckGoSubscription? {
        makeSubscription()
    }

    /// Builds the subscription the backend would return.
    ///
    /// - Parameter now: The date the subscription start and expiry dates are relative to.
    /// - Returns: The subscription, or nil when this state has none.
    public func makeSubscription(now: Date = Date()) -> DuckDuckGoSubscription? {
        let day: TimeInterval = 24 * 60 * 60
        let status: DuckDuckGoSubscription.Status
        let startedAt: Date
        let expiresOrRenewsAt: Date
        var activeOffers: [DuckDuckGoSubscription.Offer] = []

        switch self {
        case .signedOut, .signedOutWinBackEligible, .signedInNoSubscription:
            return nil
        case .expired, .expiredWinBackEligible:
            status = .expired
            startedAt = now.addingTimeInterval(-31 * day)
            expiresOrRenewsAt = now.addingTimeInterval(-1 * day)
        case .activeMissingEntitlements, .active:
            status = .autoRenewable
            startedAt = now.addingTimeInterval(-1 * day)
            expiresOrRenewsAt = now.addingTimeInterval(29 * day)
        case .activeFreeTrial:
            status = .autoRenewable
            startedAt = now.addingTimeInterval(-1 * day)
            expiresOrRenewsAt = now.addingTimeInterval(6 * day)
            activeOffers = [DuckDuckGoSubscription.Offer(type: .trial)]
        }

        var subscription = DuckDuckGoSubscription(productId: "simulated.\(rawValue)",
                                                  name: "Simulated subscription",
                                                  billingPeriod: .monthly,
                                                  startedAt: startedAt,
                                                  expiresOrRenewsAt: expiresOrRenewsAt,
                                                  platform: .apple,
                                                  status: status,
                                                  activeOffers: activeOffers,
                                                  tier: nil,
                                                  availableChanges: nil,
                                                  pendingPlans: nil,
                                                  planCountry: nil)
        subscription.features = Self.allFeatures
        return subscription
    }

    private static let allFeatures: [SubscriptionEntitlement] = [.networkProtection,
                                                                 .dataBrokerProtection,
                                                                 .identityTheftRestoration,
                                                                 .paidAIChat]
}

public extension Notification.Name {
    /// Posted when the simulated subscription state is set or cleared.
    static let simulatedSubscriptionStateDidChange = Notification.Name("com.duckduckgo.subscription.SimulatedSubscriptionStateDidChange")
}

/// Stores the simulated subscription state set from the debug menu.
public protocol SubscriptionStateSimulating: AnyObject {

    /// The simulated state, or nil when the real state is used. Always nil when simulation isn't allowed.
    var simulatedState: SimulatedSubscriptionState? { get set }
}

/// `SubscriptionStateSimulating` backed by a key-value store.
public final class SubscriptionStateSimulator: SubscriptionStateSimulating {

    /// The key the simulated state is stored under.
    public static let storageKey = "subscription-debug-simulated-state"

    private let keyValueStore: ThrowingKeyValueStoring
    private let isAllowed: () -> Bool
    private let notificationCenter: NotificationCenter

    /// - Parameters:
    ///   - keyValueStore: Where the simulated state is stored.
    ///   - notificationCenter: Where `simulatedSubscriptionStateDidChange` is posted.
    ///   - isAllowed: Whether simulation applies, normally whether the user is an internal user.
    public init(keyValueStore: ThrowingKeyValueStoring,
                notificationCenter: NotificationCenter = .default,
                isAllowed: @escaping () -> Bool) {
        self.keyValueStore = keyValueStore
        self.notificationCenter = notificationCenter
        self.isAllowed = isAllowed
    }

    public var simulatedState: SimulatedSubscriptionState? {
        get {
            guard isAllowed(),
                  let rawValue = (try? keyValueStore.object(forKey: Self.storageKey)) as? String else {
                return nil
            }
            return SimulatedSubscriptionState(rawValue: rawValue)
        }
        set {
            if let newValue {
                try? keyValueStore.set(newValue.rawValue, forKey: Self.storageKey)
            } else {
                try? keyValueStore.removeObject(forKey: Self.storageKey)
            }
            notificationCenter.post(name: .simulatedSubscriptionStateDidChange, object: self)
        }
    }
}

/// Reports the win-back offer as available when the simulated state says so, and defers to `base` otherwise.
public final class SimulatedWinBackOfferVisibilityManager: WinBackOfferVisibilityManaging {

    private var base: WinBackOfferVisibilityManaging
    private let simulator: SubscriptionStateSimulating

    /// - Parameters:
    ///   - base: The real visibility manager.
    ///   - simulator: Where the simulated state is read from.
    public init(base: WinBackOfferVisibilityManaging, simulator: SubscriptionStateSimulating) {
        self.base = base
        self.simulator = simulator
    }

    public var isOfferAvailable: Bool {
        simulator.simulatedState?.isWinBackEligible ?? base.isOfferAvailable
    }

    public var shouldShowUrgencyMessage: Bool { base.shouldShowUrgencyMessage }
    public var shouldShowLaunchMessage: Bool { base.shouldShowLaunchMessage }
    public var offerStateUpdates: AnyPublisher<Void, Never> { base.offerStateUpdates }

    public var didDismissUrgencyMessage: Bool {
        get { base.didDismissUrgencyMessage }
        set { base.didDismissUrgencyMessage = newValue }
    }

    public func setLaunchMessagePresented(_ newValue: Bool) {
        base.setLaunchMessagePresented(newValue)
    }

    public func setOfferRedeemed(_ newValue: Bool) {
        base.setOfferRedeemed(newValue)
    }
}
