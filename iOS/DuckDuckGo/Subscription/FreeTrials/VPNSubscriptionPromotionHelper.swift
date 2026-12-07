//
//  VPNSubscriptionPromotionHelper.swift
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

import PrivacyConfig
import Core
import Foundation
import PixelKit
import Subscription
import FeatureFlags_iOS

/// Protocol defining the interface for the VPN Subscription promotion helper.
///
/// Conforming types provide logic for determining how the Subscription should be promoted on the VPN menu item,
/// as well as utilities for persistence and pixel firing related to the promotion.
protocol VPNSubscriptionPromotionHelping {

    /// Status of the subscription promotion.
    var subscriptionPromoStatus: VPNSubscriptionPromotionStatus { get }

    /// Provides the URL components for subscribing as part of the promotion.
    func subscriptionURLComponents() -> URLComponents?

    /// Records when the promo has been shown to the user.
    func subscriptionPromoWasShown()

    /// Where tapping the VPN menu item should take the user.
    func vpnMenuDestination() async -> VPNDestination
}

/// Where tapping a VPN entry point takes the user.
enum VPNDestination: Equatable {
    /// The VPN screen, for users with a subscription and VPN entitlement.
    case vpn
    /// Subscription settings, for users with an account but no VPN entitlement.
    case subscriptionSettings
    /// The purchase flow, for users without a subscription.
    case subscriptionFlow(URLComponents?)

    static func resolve(subscriptionManager: any SubscriptionManager, purchaseURLComponents: URLComponents? = nil) async -> Self {
        let hasCachedSubscription = subscriptionManager.isSubscriptionPresent()
        guard hasCachedSubscription || subscriptionManager.isUserAuthenticated else {
            return .subscriptionFlow(purchaseURLComponents)
        }

        // Signed-in users can have the VPN entitlement before the subscription cache is populated.
        // If the entitlement can't be read for a cached subscriber, let the connection flow check the account.
        let hasVPNEntitlement = (try? await subscriptionManager.isFeatureEnabled(.networkProtection)) ?? hasCachedSubscription
        if hasVPNEntitlement {
            return .vpn
        }
        if hasCachedSubscription {
            return .subscriptionSettings
        }

        let subscription = try? await subscriptionManager.getSubscription()
        return subscription == nil ? .subscriptionFlow(purchaseURLComponents) : .subscriptionSettings
    }
}

enum VPNSubscriptionPromotionStatus {
    case promo
    case noPromo
    case subscribed

    var pixelParameter: String {
        switch self {
        case .promo:
            return "pill"
        case .noPromo:
            return "no_pill"
        case .subscribed:
            return "subscribed"
        }
    }
}

/// A helper struct that implements the VPNSubscriptionPromotionHelping protocol.
///
/// This struct provides the logic for determining how the Subscription should be promoted on the VPN menu item,
/// as well as handling persistence and pixel firing.
struct VPNSubscriptionPromotionHelper: VPNSubscriptionPromotionHelping {

    /// The feature flagging service used to determine if the promotion should be shown.
    private let featureFlagger: FeatureFlagger

    /// The subscription manager used to check if the user has a subscription.
    private let subscriptionManager: any SubscriptionManager

    /// The persistor used to track and check how many times the promotion has been shown.
    private let freeTrialBadgePersistor: FreeTrialBadgePersisting

    /// The pixel firing service used to track user interactions with the promotion.
    private let pixelFiring: (any PixelKitFiring)?

    private let origin: SubscriptionFunnelOrigin

    /// Initializes a new instance of the VPNSubscriptionPromotionHelper.
    ///
    /// - Parameters:
    ///   - featureFlagger: The feature flagging service. Defaults to the shared instance.
    ///   - subscriptionManager: The subscription manager. Defaults to the shared instance.
    ///   - freeTrialBadgePersistor: The persistor for tracking promotion views. Defaults to an instance using UserDefaults and a custom key prefix.
    ///   - pixelFiring: The pixel firing service. Defaults to PixelKit.shared.
    ///   - origin: The menu entry point used for subscription attribution.
    init(featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         subscriptionManager: any SubscriptionManager = AppDependencyProvider.shared.subscriptionManager,
         freeTrialBadgePersistor: FreeTrialBadgePersisting = FreeTrialBadgePersistor(keyValueStore: UserDefaults.standard, keyPrefix: "vpn-menu-item"),
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         origin: SubscriptionFunnelOrigin = .newTabMenu) {
        self.featureFlagger = featureFlagger
        self.subscriptionManager = subscriptionManager
        self.freeTrialBadgePersistor = freeTrialBadgePersistor
        self.pixelFiring = pixelFiring
        self.origin = origin
    }

    /// Status of the subscription promotion
    ///
    /// This property checks the subscription status and if the user should see the promotion and returns the status.
    var subscriptionPromoStatus: VPNSubscriptionPromotionStatus {
        if subscriptionManager.isSubscriptionPresent() {
            return .subscribed
        } else if shouldDisplayPromo {
            return .promo
        } else {
            return .noPromo
        }
    }

    /// Indicates whether the subscription promotion should be displayed to the user.
    ///
    /// This property checks:
    /// - If the feature flag is enabled
    /// - Whether the user is eligible for a free trial, so we only promote a trial we can honour
    /// - Whether the user has reached their limit for the promotion
    private var shouldDisplayPromo: Bool {
        featureFlagger.isFeatureOn(.vpnMenuItem)
            && subscriptionManager.isUserEligibleForFreeTrial()
            && !freeTrialBadgePersistor.hasReachedViewLimit
    }

    /// Provides the URL components for subscribing as part of the promotion.
    ///
    /// - Returns: URL components for the experiment, or `nil` if not applicable.
    func subscriptionURLComponents() -> URLComponents? {
        SubscriptionURL.purchaseURLComponentsWithOrigin(origin.rawValue)
    }

    /// Records when the promotion has been shown to the user.
    func subscriptionPromoWasShown() {
        guard featureFlagger.isFeatureOn(.vpnMenuItem) else { return }
        freeTrialBadgePersistor.incrementViewCount()
    }

    func vpnMenuDestination() async -> VPNDestination {
        await VPNDestination.resolve(subscriptionManager: subscriptionManager, purchaseURLComponents: subscriptionURLComponents())
    }
}
