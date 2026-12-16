//
//  OnboardingSubscriptionPromotionHelper.swift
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

import AppExtensionTelemetry
import BrowserServicesKit
import AppStatistics
import AppTelemetry
import InstallStatistics
import Foundation
import Onboarding
import PixelKit
import PrivacyConfig
import Subscription
import FeatureFlags_iOS

/// Landing-page hint appended to the subscription purchase URL so the web flow can deep-link to a specific feature of the Subscription.
///
/// Raw values are passed to the subscription web flow as the `featurePage` query parameter via
/// `SubscriptionURL.purchaseURLComponentsWithOriginAndFeaturePage(origin:featurePage:)`.
/// Add a new case here whenever a new onboarding flow needs its own dedicated landing page; the raw value
/// must match what the subscription web flow expects.
enum OnboardingSubscriptionPromotionPage: String {
    case duckAI = "duckai"
}

/// Protocol defining the interface for the Subscription onboarding promotion helper.
///
/// Conforming types provide logic for determining when the Subscription promotion should be shown during onboarding,
/// as well as utilities for experiment tracking and pixel firing related to the promotion.
protocol OnboardingSubscriptionPromotionHelping {

    /// Text to display on the promotion proceed button
    var proceedButtonText: String { get }

    /// Indicates whether the Subscription promotion should be displayed to the user during onboarding.
    var shouldDisplay: Bool { get }

    /// `true` when the user started an AI chat at the onboarding Search/Duck.ai step.
    /// The promotion then shows the Duck.ai copy and opens the Duck.ai page of the purchase flow.
    var isDuckAIPromotion: Bool { get }

    /// Provides the URL components for redirecting as part of the onboarding promotion experiment.
    ///
    /// - Parameter featurePage: Optional landing-page hint appended to the purchase URL as the
    ///   `featurePage` query parameter. Pass `nil` for the default purchase landing page; pass a
    ///   case (e.g. `.duckAI`) when an onboarding flow should deep-link into a feature-specific page.
    /// - Returns: URL components for the experiment, or `nil` if not applicable.
    func redirectURLComponents(featurePage: OnboardingSubscriptionPromotionPage?) -> URLComponents?

    /// Fires a pixel when the onboarding promotion is shown to the user.
    func fireImpressionPixel()

    /// Fires a pixel when the onboarding promotion is tapped by the user.
    func fireTapPixel()

    /// Fires a pixel when the onboarding promotion is dismissed by the user.
    func fireDismissPixel()
}

/// A helper struct that implements the OnboardingSubscriptionPromotionHelping protocol.
///
/// This struct provides the logic for determining when to show the Subscription promotion during onboarding,
/// as well as handling experiment tracking and pixel firing.
struct OnboardingSubscriptionPromotionHelper: OnboardingSubscriptionPromotionHelping {

    /// The feature flagging service used to determine if the promotion should be shown.
    private let featureFlagger: FeatureFlagger

    /// The subscription manager used to check if the user can purchase a subscription.
    private let subscriptionManager: any SubscriptionManager

    /// The pixel firing service used to track user interactions with the promotion.
    private let pixelFiring: (any PixelKitFiring)?

    /// The statistics store used to determine if the user is a returning user.
    private let statisticsStore: StatisticsStore

    /// The reason the user gave on the onboarding Download Screen, if any.
    private let downloadReasonProvider: () -> OnboardingDownloadReason?

    /// Whether the user started an AI chat at the onboarding Search/Duck.ai step.
    private let didStartAIChatDuringOnboarding: () -> Bool

    /// Initializes a new instance of the OnboardingSubscriptionPromotionHelper.
    ///
    /// - Parameters:
    ///   - featureFlagger: The feature flagging service. Defaults to the shared instance.
    ///   - subscriptionManager: The subscription manager. Defaults to the shared instance.
    ///   - pixelFiring: The pixel firing service. Defaults to PixelKit.shared.
    ///   - statisticsStore: The statistics store. Defaults to StatisticsUserDefaults.
    ///   - downloadReasonProvider: The onboarding download reason. Defaults to the persisted tutorial setting.
    ///   - didStartAIChatDuringOnboarding: Whether the user started an AI chat during onboarding. Defaults to the persisted value.
    init(featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         subscriptionManager: any SubscriptionManager = AppDependencyProvider.shared.subscriptionManager,
         pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
         statisticsStore: StatisticsStore = StatisticsUserDefaults(),
         downloadReasonProvider: @escaping () -> OnboardingDownloadReason? = { DefaultTutorialSettings().onboardingDownloadReason },
         didStartAIChatDuringOnboarding: @escaping () -> Bool = { OnboardingSearchExperience().didStartAIChatDuringOnboarding }) {
        self.featureFlagger = featureFlagger
        self.subscriptionManager = subscriptionManager
        self.pixelFiring = pixelFiring
        self.statisticsStore = statisticsStore
        self.downloadReasonProvider = downloadReasonProvider
        self.didStartAIChatDuringOnboarding = didStartAIChatDuringOnboarding
    }
    
    /// Text to display on the promotion proceed button
    ///
    /// This property checks if the user is eligible for a free trial and returns a suitable string to match their free trial eligibility.
    var proceedButtonText: String {
        subscriptionManager.isUserEligibleForFreeTrial() ? UserText.SubscriptionPromotionOnboarding.Buttons.Rebranding.tryItFree : UserText.SubscriptionPromotionOnboarding.Buttons.learnMore
    }

    /// Indicates whether the Subscription promotion should be displayed to the user during onboarding.
    ///
    /// This property checks if the feature flag is enabled and if the user can purchase a subscription.
    /// Users who chose VPN as their download reason already saw the subscription offer during onboarding.
    var shouldDisplay: Bool {
        guard downloadReasonProvider() != .vpn else { return false }
        return featureFlagger.isFeatureOn(for: FeatureFlag.privacyProOnboardingPromotion, allowOverride: true) && subscriptionManager.hasAppStoreProductsAvailable
    }

    var isDuckAIPromotion: Bool {
        didStartAIChatDuringOnboarding()
    }

    /// Provides the URL components for redirecting as part of the onboarding promotion experiment.
    ///
    /// - Parameter featurePage: Optional landing-page hint appended to the purchase URL as the
    ///   `featurePage` query parameter. Pass `nil` for the default purchase landing page; pass a
    ///   case (e.g. `.duckAI`) when an onboarding flow should deep-link into a feature-specific page.
    /// - Returns: URL components for the experiment, or `nil` if not applicable.
    func redirectURLComponents(featurePage: OnboardingSubscriptionPromotionPage?) -> URLComponents? {
        SubscriptionURL.purchaseURLComponentsWithOriginAndFeaturePage(origin: SubscriptionFunnelOrigin.onboarding.rawValue, featurePage: featurePage?.rawValue)
    }

    /// Fires a pixel when the onboarding promotion is shown to the user.
    func fireImpressionPixel() {
        pixelFiring?.fire(Pixel.Event.subscriptionOnboardingPromotionImpression, options: .parameters(pixelParameters))
    }

    /// Fires a pixel when the onboarding promotion is tapped by the user.
    func fireTapPixel() {
        pixelFiring?.fire(Pixel.Event.subscriptionOnboardingPromotionTap, options: .parameters(pixelParameters))
    }

    /// Fires a pixel when the onboarding promotion is dismissed by the user.
    func fireDismissPixel() {
        pixelFiring?.fire(Pixel.Event.subscriptionOnboardingPromotionDismiss, options: .parameters(pixelParameters))
    }

    // MARK: - Private

    private var isReturningUser: Bool {
        statisticsStore.variant == VariantIOS.returningUser.name
    }

    private var isFreeTrialEligible: Bool {
        subscriptionManager.isUserEligibleForFreeTrial()
    }

    private var pixelParameters: [String: String] {
        [
            PixelParameters.returningUser: isReturningUser ? "true" : "false",
            PixelParameters.freeTrial: isFreeTrialEligible ? "true" : "false"
        ]
    }
}
