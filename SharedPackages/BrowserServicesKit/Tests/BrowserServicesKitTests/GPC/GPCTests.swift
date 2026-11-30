//
//  GPCTests.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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
import PrivacyConfigTestsUtils
import XCTest

@testable import BrowserServicesKit

final class GPCTests: XCTestCase {
    var appConfig: PrivacyConfiguration!

    override func setUp() {
        super.setUp()

        appConfig = Self.makeConfig()
    }

    private static func makeConfig(state: String = "enabled", exceptions: [String] = []) -> PrivacyConfiguration {
        let gpcFeature = PrivacyConfigurationData.PrivacyFeature(state: state,
                                                                 exceptions: exceptions.map {
                                                                     PrivacyConfigurationData.ExceptionEntry(domain: $0, reason: nil)
                                                                 },
                                                                 settings: [
                "gpcHeaderEnabledSites": [
                    "washingtonpost.com",
                    "nytimes.com",
                    "global-privacy-control.glitch.me"
                ]
        ])
        let privacyData = PrivacyConfigurationData(features: [PrivacyFeature.gpc.rawValue: gpcFeature],
                                                   unprotectedTemporary: [],
                                                   trackerAllowlist: [:])
        let localProtection = MockDomainsProtectionStore()
        return AppPrivacyConfiguration(data: privacyData,
                                       identifier: "",
                                       localProtection: localProtection,
                                       internalUserDecider: MockInternalUserDecider())
    }

    func testWhenGPCEnableDomainIsHttpThenISGPCEnabledTrue() {
        let result = GPCRequestFactory().isGPCEnabled(url: URL(string: "https://www.washingtonpost.com")!, config: appConfig)
        XCTAssertTrue(result)
    }

    func testWhenGPCEnableDomainIsHttpsThenISGPCEnabledTrue() {
        let result = GPCRequestFactory().isGPCEnabled(url: URL(string: "http://www.washingtonpost.com")!, config: appConfig)
        XCTAssertTrue(result)
    }

    func testWhenGPCEnableDomainHasNoSubDomainThenISGPCEnabledTrue() {
        let result = GPCRequestFactory().isGPCEnabled(url: URL(string: "http://washingtonpost.com")!, config: appConfig)
        XCTAssertTrue(result)
    }

    func testWhenGPCEnableDomainHasPathThenISGPCEnabledTrue() {
        let result = GPCRequestFactory().isGPCEnabled(url: URL(string: "http://www.washingtonpost.com/test/somearticle.html")!, config: appConfig)
        XCTAssertTrue(result)
    }

    func testWhenGPCEnableDomainHasCorrectSubdomainThenISGPCEnabledTrue() {
        let result = GPCRequestFactory().isGPCEnabled(url: URL(string: "http://global-privacy-control.glitch.me")!, config: appConfig)
        XCTAssertTrue(result)
    }

    func testWhenGPCEnableDomainHasWrongSubdomainThenISGPCEnabledFalse() {
        let result = GPCRequestFactory().isGPCEnabled(url: URL(string: "http://glitch.me")!, config: appConfig)
        XCTAssertFalse(result)
    }

    // MARK: - shouldEnableGPCAPI

    private let allowlistedURL = URL(string: "https://www.nytimes.com/section/world")!

    func testWhenSiteIsAllowlistedAndGPCIsOnThenShouldEnableGPCAPIIsTrue() {
        let result = GPCRequestFactory().shouldEnableGPCAPI(for: allowlistedURL, config: appConfig, gpcEnabled: true)
        XCTAssertTrue(result)
    }

    func testWhenSiteIsNotAllowlistedThenShouldEnableGPCAPIIsFalse() {
        let result = GPCRequestFactory().shouldEnableGPCAPI(for: URL(string: "https://example.com")!, config: appConfig, gpcEnabled: true)
        XCTAssertFalse(result)
    }

    func testWhenGPCSettingIsOffThenShouldEnableGPCAPIIsFalse() {
        let result = GPCRequestFactory().shouldEnableGPCAPI(for: allowlistedURL, config: appConfig, gpcEnabled: false)
        XCTAssertFalse(result)
    }

    func testWhenGPCFeatureIsDisabledThenShouldEnableGPCAPIIsFalse() {
        let config = Self.makeConfig(state: "disabled")
        let result = GPCRequestFactory().shouldEnableGPCAPI(for: allowlistedURL, config: config, gpcEnabled: true)
        XCTAssertFalse(result)
    }

    func testWhenDomainIsInGPCExceptionsThenShouldEnableGPCAPIIsFalse() {
        let config = Self.makeConfig(exceptions: ["nytimes.com"])
        let result = GPCRequestFactory().shouldEnableGPCAPI(for: allowlistedURL, config: config, gpcEnabled: true)
        XCTAssertFalse(result)
    }

    func testShouldEnableGPCAPIMatchesWhetherRequestForGPCAddsHeader() {
        let configs = [appConfig!, Self.makeConfig(state: "disabled"), Self.makeConfig(exceptions: ["nytimes.com"])]
        let urls = [allowlistedURL, URL(string: "https://example.com")!]
        for config in configs {
            for url in urls {
                for gpcEnabled in [true, false] {
                    // WebKit navigation requests always carry headers; requestForGPC only edits requests that have some.
                    var incoming = URLRequest(url: url)
                    incoming.setValue("text/html", forHTTPHeaderField: "Accept")
                    let request = GPCRequestFactory().requestForGPC(basedOn: incoming, config: config, gpcEnabled: gpcEnabled)
                    let addsHeader = request?.value(forHTTPHeaderField: GPCRequestFactory.Constants.secGPCHeader) == "1"
                    XCTAssertEqual(GPCRequestFactory().shouldEnableGPCAPI(for: url, config: config, gpcEnabled: gpcEnabled),
                                   addsHeader,
                                   "url: \(url), gpcEnabled: \(gpcEnabled)")
                }
            }
        }
    }

}
