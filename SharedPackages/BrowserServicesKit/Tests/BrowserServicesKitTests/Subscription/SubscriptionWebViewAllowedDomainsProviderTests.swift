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

    func testDomainsComeFromSettingsWhenSubfeatureIsEnabled() {
        setSubfeatureEnabled(true)
        privacyConfig.subfeatureSettings = """
        { "additionalAllowedDomains": ["pay.example.com", "checkout.example.org"] }
        """

        XCTAssertEqual(provider.additionalAllowedDomains, ["pay.example.com", "checkout.example.org"])
    }

    func testDomainsAreEmptyWhenSubfeatureIsDisabled() {
        setSubfeatureEnabled(false)
        privacyConfig.subfeatureSettings = """
        { "additionalAllowedDomains": ["pay.example.com"] }
        """

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    func testDomainsFollowTheSubfeatureStateOnEachRead() {
        privacyConfig.subfeatureSettings = """
        { "additionalAllowedDomains": ["pay.example.com"] }
        """

        setSubfeatureEnabled(true)
        XCTAssertEqual(provider.additionalAllowedDomains, ["pay.example.com"])

        setSubfeatureEnabled(false)
        XCTAssertEqual(provider.additionalAllowedDomains, [])

        setSubfeatureEnabled(true)
        XCTAssertEqual(provider.additionalAllowedDomains, ["pay.example.com"])
    }

    func testDomainsComeFromThePrivacyProSubfeatureInAFullConfig() throws {
        let provider = try makeProvider(subfeatureState: "enabled")

        XCTAssertEqual(provider.additionalAllowedDomains, ["pay.example.com"])
    }

    func testDomainsAreEmptyWhenThePrivacyProSubfeatureIsDisabledInAFullConfig() throws {
        let provider = try makeProvider(subfeatureState: "disabled")

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    func testDomainsAreEmptyWhenSettingsAreAbsent() {
        setSubfeatureEnabled(true)
        privacyConfig.subfeatureSettings = nil

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    func testDomainsAreEmptyWhenSettingsAreNotValidJSON() {
        setSubfeatureEnabled(true)
        privacyConfig.subfeatureSettings = "not json"

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    func testDomainsAreEmptyWhenSettingsCarryNoDomains() {
        setSubfeatureEnabled(true)
        privacyConfig.subfeatureSettings = "{}"

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    func testDomainsAreEmptyWhenDomainsAreNotStrings() {
        setSubfeatureEnabled(true)
        privacyConfig.subfeatureSettings = """
        { "additionalAllowedDomains": [1, "pay.example.com"] }
        """

        XCTAssertEqual(provider.additionalAllowedDomains, [])
    }

    private func setSubfeatureEnabled(_ isEnabled: Bool) {
        privacyConfig.isSubfeatureEnabledCheck = { subfeature, _ in
            (subfeature as? PrivacyProSubfeature) == .subscriptionWebViewAllowedDomains && isEnabled
        }
    }

    private func makeProvider(subfeatureState: String) throws -> SubscriptionWebViewAllowedDomainsProvider {
        let json = """
        {
            "features": {
                "privacyPro": {
                    "state": "enabled",
                    "exceptions": [],
                    "features": {
                        "subscriptionWebViewAllowedDomains": {
                            "state": "\(subfeatureState)",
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
        return SubscriptionWebViewAllowedDomainsProvider(
            privacyConfigurationManager: MockPrivacyConfigurationManager(privacyConfig: config)
        )
    }
}
