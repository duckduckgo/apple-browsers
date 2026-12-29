//
//  SubscriptionFlowViewModelAllowedDomainsTests.swift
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

import XCTest
import PrivacyConfig
import PrivacyConfigTestsUtils
@_spi(Testing) import Subscription
@_spi(Testing) import WideEvent
@testable import DuckDuckGo

final class SubscriptionFlowViewModelAllowedDomainsTests: XCTestCase {

    @MainActor
    func testPurchaseFlowAllowsConfiguredHostWhenSubfeatureIsEnabled() throws {
        let sut = try makeViewModel(subfeatureState: "enabled")

        let allowedDomains = sut.webViewModel.settings.allowedDomains ?? []

        XCTAssertTrue(allowedDomains.contains("pay.example.com"))
        XCTAssertFalse(allowedDomains.contains("*.bad.com"))
        XCTAssertTrue(allowedDomains.contains("checkout.stripe.com"))
    }

    @MainActor
    func testPurchaseFlowIgnoresConfiguredHostWhenSubfeatureIsDisabled() throws {
        let sut = try makeViewModel(subfeatureState: "disabled")

        let allowedDomains = sut.webViewModel.settings.allowedDomains ?? []

        XCTAssertFalse(allowedDomains.contains("pay.example.com"))
        XCTAssertTrue(allowedDomains.contains("checkout.stripe.com"))
    }

    // MARK: - Helper

    @MainActor
    private func makeViewModel(subfeatureState: String) throws -> SubscriptionFlowViewModel {
        let json = """
        {
            "features": {
                "privacyPro": {
                    "state": "enabled",
                    "exceptions": [],
                    "features": {
                        "subscriptionWebViewAllowedDomains": {
                            "state": "\(subfeatureState)",
                            "settings": { "additionalAllowedDomains": ["pay.example.com", "*.bad.com"] }
                        }
                    }
                }
            },
            "unprotectedTemporary": []
        }
        """
        let privacyConfigurationManager = PrivacyConfigurationManagerMock()
        privacyConfigurationManager.privacyConfig = AppPrivacyConfiguration(data: try PrivacyConfigurationData(data: Data(json.utf8)),
                                                                            identifier: "",
                                                                            localProtection: MockDomainsProtectionStore(),
                                                                            internalUserDecider: PrivacyConfig.MockInternalUserDecider())
        let subscriptionManager = SubscriptionManagerMock()
        let purchaseFlow = AppStorePurchaseFlowMock()
        let wideEvent = WideEventMock()
        let subFeature = DefaultSubscriptionPagesUseSubscriptionFeature(
            subscriptionManager: subscriptionManager,
            subscriptionFeatureAvailability: SubscriptionFeatureAvailabilityMock(isSubscriptionPurchaseAllowed: true),
            subscriptionAttributionOrigin: nil,
            appStorePurchaseFlow: purchaseFlow,
            appStoreRestoreFlow: AppStoreRestoreFlowMock(),
            subscriptionDataReporter: nil,
            internalUserDecider: PrivacyConfig.MockInternalUserDecider(isInternalUser: false),
            wideEvent: wideEvent,
            pendingTransactionHandler: MockPendingTransactionHandler(),
            subscriptionFlowsExecuter: DefaultSubscriptionFlowsExecuter(subscriptionManager: subscriptionManager,
                                                                         appStorePurchaseFlow: purchaseFlow,
                                                                         wideEvent: wideEvent,
                                                                         pendingTransactionHandler: MockPendingTransactionHandler()),
            requestValidator: ScriptRequestValidatorMock(),
            subscriptionExperimentAttributionProvider: DefaultSubscriptionExperimentAttributionProvider(featureFlagger: PrivacyConfig.MockFeatureFlagger()))
        return SubscriptionFlowViewModel(initialURL: URL(string: "https://duckduckgo.com/subscriptions")!,
                                         flowType: .firstPurchase,
                                         userScript: SubscriptionPagesUserScript(),
                                         userScriptsDependencies: .makeMock(privacyConfig: privacyConfigurationManager),
                                         subFeature: subFeature,
                                         subscriptionManager: SubscriptionManagerMock(),
                                         featureFlagger: PrivacyConfig.MockFeatureFlagger(),
                                         wideEvent: WideEventMock(),
                                         dataBrokerProtectionViewControllerProvider: nil,
                                         onboardingKeyValueStore: nil,
                                         meetsPIRLocaleRequirement: { false },
                                         onFlowEvent: nil)
    }
}
