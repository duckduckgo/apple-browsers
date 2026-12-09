//
//  SubscriptionWebViewAllowedDomainsProviderTests.swift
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
@testable import BrowserServicesKit

final class SubscriptionWebViewAllowedDomainsProviderTests: XCTestCase {

    private var privacyConfig: MockPrivacyConfiguration!
    private var provider: SubscriptionWebViewAllowedDomainsProvider!

    override func setUp() {
        super.setUp()
        privacyConfig = MockPrivacyConfiguration()
        let privacyConfigurationManager = MockPrivacyConfigurationManager(
            privacyConfig: privacyConfig,
            internalUserDecider: DefaultInternalUserDecider(store: MockInternalUserStoring())
        )
        provider = SubscriptionWebViewAllowedDomainsProvider(privacyConfigurationManager: privacyConfigurationManager)
    }

    override func tearDown() {
        privacyConfig = nil
        provider = nil
        super.tearDown()
    }

    func testDomainsComeFromSettings() {
        privacyConfig.subfeatureSettings = """
        { "additionalAllowedDomains": ["pay.example.com", "checkout.example.org"] }
        """

        XCTAssertEqual(provider.additionalAllowedDomains, ["pay.example.com", "checkout.example.org"])
    }

    func testDomainsComeFromThePrivacyProSubfeatureInAFullConfig() throws {
        let json = """
        {
            "features": {
                "privacyPro": {
                    "state": "enabled",
                    "exceptions": [],
                    "features": {
                        "subscriptionWebViewAllowedDomains": {
                            "state": "enabled",
                            "settings": { "additionalAllowedDomains": ["pay.example.com"] }
                        }
                    }
                }
            },
            "unprotectedTemporary": []
        }
        """
        let config = AppPrivacyConfiguration(data: try PrivacyConfigurationData(data: Data(json.utf8)),
                                             identifier: "",
                                             localProtection: MockDomainsProtectionStore(),
                                             internalUserDecider: MockInternalUserDecider())
        let provider = SubscriptionWebViewAllowedDomainsProvider(
            privacyConfigurationManager: MockPrivacyConfigurationManager(privacyConfig: config)
        )

        XCTAssertEqual(provider.additionalAllowedDomains, ["pay.example.com"])
    }

    func testDomainsAreEmptyWhenSettingsAreAbsent() {
        privacyConfig.subfeatureSettings = nil

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    func testDomainsAreEmptyWhenSettingsAreNotValidJSON() {
        privacyConfig.subfeatureSettings = "not json"

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    func testDomainsAreEmptyWhenSettingsCarryNoDomains() {
        privacyConfig.subfeatureSettings = "{}"

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    func testDomainsAreEmptyWhenDomainsAreNotStrings() {
        privacyConfig.subfeatureSettings = """
        { "additionalAllowedDomains": [1, "pay.example.com"] }
        """

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }
}
