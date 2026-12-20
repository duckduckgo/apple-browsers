//
//  SubscriptionURL.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

// MARK: - URLs, ex URL+Subscription

public enum SubscriptionURL: Equatable {

    case baseURL
    case purchase
    case welcome
    case faq
    case privacyPolicy
    case helpPagesAddingEmail
    case helpPagesCancelOrChangeSubscription
    case activationFlow
    case activationFlowThisDeviceEmailStep
    case activationFlowThisDeviceActivateEmailStep
    case activationFlowThisDeviceActivateEmailOTPStep
    case activationFlowAddEmailStep
    case activationFlowLinkViaEmailStep
    case activationFlowSuccess
    case manageEmail
    case manageSubscriptionsInAppStore
    case identityTheftRestoration
    case plans
    case upgradeToTier(String)
    case addEmail
    case addEmailSuccess
    case partnershipsHub
    case cancellationFlow

    public enum StaticURLs {
        public static let defaultBaseSubscriptionURL = URL(string: "https://duckduckgo.com/subscriptions")!
        static let manageSubscriptionsInMacAppStoreURL = URL(string: "macappstores://apps.apple.com/account/subscriptions")!
        static let helpPagesURL = URL(string: "https://duckduckgo.com/duckduckgo-help-pages/privacy-pro/")!
        static let privacyPolicyURL = URL(string: "https://duckduckgo.com/pro/privacy-terms/")!
        static let helpPagesAddingEmailURL = URL(string: "https://duckduckgo.com/duckduckgo-help-pages/privacy-pro/adding-email")!
        static let helpPagesCancelOrChangeSubscriptionURL = URL(string: "https://duckduckgo.com/duckduckgo-help-pages/privacy-pro/cancel-or-change-subscription")!
    }

    public func subscriptionURL(withCustomBaseURL baseURL: URL = StaticURLs.defaultBaseSubscriptionURL, environment: SubscriptionEnvironment.ServiceEnvironment) -> URL {
        let url: URL = {
            switch self {
            case .baseURL:
                baseURL
            case .purchase:
                baseURL
            case .welcome:
                baseURL.appendingPathComponent("welcome")
            case .faq:
                StaticURLs.helpPagesURL
            case .privacyPolicy:
                StaticURLs.privacyPolicyURL
            case .helpPagesAddingEmail:
                StaticURLs.helpPagesAddingEmailURL
            case .helpPagesCancelOrChangeSubscription:
                StaticURLs.helpPagesCancelOrChangeSubscriptionURL
            case .activationFlow:
                baseURL.appendingPathComponent("activation-flow")
            case .activationFlowThisDeviceEmailStep:
                baseURL.appendingPathComponent("activation-flow/this-device/email")
            case .activationFlowThisDeviceActivateEmailStep:
                baseURL.appendingPathComponent("activation-flow/this-device/activate-by-email")
            case .activationFlowThisDeviceActivateEmailOTPStep:
                baseURL.appendingPathComponent("activation-flow/this-device/activate-by-email/otp")
            case .activationFlowAddEmailStep:
                baseURL.appendingPathComponent("activation-flow/another-device/add-email")
            case .activationFlowLinkViaEmailStep:
                baseURL.appendingPathComponent("activation-flow/another-device/email")
            case .activationFlowSuccess:
                baseURL.appendingPathComponent("activation-flow/this-device/activate-by-email/success")
            case .manageEmail:
                baseURL.appendingPathComponent("manage")
            case .manageSubscriptionsInAppStore:
                StaticURLs.manageSubscriptionsInMacAppStoreURL
            case .identityTheftRestoration:
                baseURL.replacing(path: "identity-theft-restoration")
            case .plans:
                baseURL.appendingPathComponent("plans")
            case .upgradeToTier(let tier):
                baseURL.appendingPathComponent("plans").appendingParameter(name: "tier", value: tier)
            case .addEmail:
                baseURL.appendingPathComponent("add-email")
            case .addEmailSuccess:
                baseURL.appendingPathComponent("add-email/success")
            case .partnershipsHub:
                // A top-level page, not a subscription page, so it replaces the base URL's path
                // rather than extending it - the same shape as `.identityTheftRestoration`.
                baseURL.replacing(path: "partner-benefits")
            case .cancellationFlow:
                baseURL.appendingPathComponent("cancel")
            }
        }()

        if environment == .staging, hasStagingVariant {
            return url.forStaging()
        }

        return url
    }

    private var hasStagingVariant: Bool {
        switch self {
        case .faq, .privacyPolicy, .helpPagesAddingEmail, .helpPagesCancelOrChangeSubscription, .manageSubscriptionsInAppStore:
            false
        default:
            true
        }
    }

}

extension SubscriptionURL {

    /**
     * Creates URL components for a subscription purchase URL with the specified origin parameter.
     *
     * This method constructs a subscription purchase URL by:
     * 1. Using the base purchase URL
     * 2. Appending the origin parameter to track where the subscription request originated from
     * 3. Converting the resulting URL into URLComponents
     *
     * - Parameters:
     *   - origin: A string identifying where the subscription request originated from (e.g., "funnel_appsettings_ios")
     *   - environment: The subscription environment to use (defaults to production)
     *
     * - Returns: URLComponents containing the subscription URL with the origin parameter, or nil if the URL could not be parsed
     */
    public static func purchaseURLComponentsWithOrigin(_ origin: String, environment: SubscriptionEnvironment.ServiceEnvironment = .production) -> URLComponents? {
        let url = SubscriptionURL.purchase
            .subscriptionURL(environment: environment)
            .appendingParameter(name: AttributionParameter.origin, value: origin)
        return URLComponents(url: url, resolvingAgainstBaseURL: false)
    }

    /**
     * Creates URL components for a subscription purchase URL with the specified origin and featurePage parameters.
     *
     * - Parameters:
     *   - origin: A string identifying where the subscription request originated from (optional)
     *   - featurePage: The feature page to highlight (optional)
     *   - environment: The subscription environment to use (defaults to production)
     *
     * - Returns: URLComponents containing the subscription URL with the origin and featurePage parameters, or nil if the URL could not be parsed
     */
    public static func purchaseURLComponentsWithOriginAndFeaturePage(
        origin: String?,
        featurePage: String?,
        environment: SubscriptionEnvironment.ServiceEnvironment = .production
    ) -> URLComponents? {
        var url = SubscriptionURL.purchase.subscriptionURL(environment: environment)
        if let origin = origin {
            url = url.appendingParameter(name: AttributionParameter.origin, value: origin)
        }
        if let featurePage = featurePage {
            url = url.appendingParameter(name: QueryParameter.featurePage, value: featurePage)
        }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)
    }

    /**
     * Creates URL components for the plans page with optional origin and plan change entry parameters
     *
     * - Parameters:
     *   - origin: If provided, includes origin=<value> attribution parameter for analytics
     *   - planChangeEntry: If provided, includes planChangeEntry=<value> parameter, read natively for plan change wide events only
     *   - tier: If provided, includes tier=<value> parameter for direct upgrade flow to the specified tier.
     *           The tier value should come from the backend's available upgrade tiers (e.g., "pro", "plus").
     *   - environment: The subscription environment (production/staging)
     *
     * - Returns: URLComponents containing the plans URL with the provided parameters
     */
    public static func plansURLComponents(_ origin: String? = nil, planChangeEntry: String? = nil, tier: String? = nil, environment: SubscriptionEnvironment.ServiceEnvironment = .production) -> URLComponents? {
        var url = SubscriptionURL.plans.subscriptionURL(environment: environment)
        if let origin {
            url = url.appendingParameter(name: AttributionParameter.origin, value: origin)
        }
        if let planChangeEntry {
            url = url.appendingParameter(name: PlanChangeParameter.entry, value: planChangeEntry)
        }
        if let tier {
            url = url.appendingParameter(name: "tier", value: tier)
        }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)
    }
}

public enum SubscriptionPurchaseFlowPath: String, CaseIterable, Sendable {
    case purchase = "/subscriptions"
    case plans = "/subscriptions/plans"
    case pro = "/pro"
    case proPlans = "/pro/plans"

    public static func contains(_ path: String) -> Bool {
        allCases.contains { $0.rawValue == path }
    }

    public static func isPlansPath(_ path: String) -> Bool {
        path == plans.rawValue || path == proPlans.rawValue
    }
}

extension SubscriptionURL {
    public enum FeaturePage {
        public static let winback = "winback"
        public static let duckai = "duckai"
    }

    public enum PlanChangeParameter {
        public static let entry = "planChangeEntry"
    }

    /// Query item names the subscription pages read off the URL they are opened with.
    enum QueryParameter {
        static let featurePage = "featurePage"
        /// Whether the user is eligible for a free trial. Always stated on a pre-rendered paywall.
        static let trial = "trial"
        /// Only ever `false`, and only when the offering excludes Personal Information Removal.
        static let personalInformationRemoval = "pir"

        /// The names a pre-rendered paywall URL states for itself, and so drops from the URL it is
        /// built from. Every other query item is carried over.
        static let rewritten = [featurePage, trial, personalInformationRemoval]
    }
}

fileprivate extension URL {

    enum EnvironmentParameter {
        static let name = "environment"
        static let staging = "staging"
    }

    func forStaging() -> URL {
        self.appendingParameter(name: EnvironmentParameter.name, value: EnvironmentParameter.staging)
    }

}

extension URL {

    public func forComparison() -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else {
            return self
        }

        if let queryItems = components.queryItems, !queryItems.isEmpty {
            // `experiment_mobileannualtrials2_ios` is the monthly free-trial experiment cohort param;
            // like `origin` it's appended to loaded URLs and must be ignored when matching screens.
            // `trial` and `pir` pick what a pre-rendered paywall reveals, not which page it is.
            let ignoredNames = ["environment",
                                "origin",
                                "using",
                                "experiment_mobileannualtrials2_ios",
                                "experiment_perfpaywall",
                                SubscriptionURL.QueryParameter.trial,
                                SubscriptionURL.QueryParameter.personalInformationRemoval]
            components.queryItems = queryItems.filter { !ignoredNames.contains($0.name) }
            if components.queryItems?.isEmpty ?? true {
                components.queryItems = nil
            }
        } else {
            components.queryItems = nil
        }
        return components.url ?? self
    }
}
