//
//  TabViewControllerGPCTests.swift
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
import BrowserServicesKit
import BrowserServicesKitTestsUtils
import FeatureFlags_iOS
import PrivacyConfig
import PrivacyConfigTestsUtils
import WebKit
@testable import DuckDuckGo

@MainActor
final class TabViewControllerGPCTests: XCTestCase {

    private let allowlistedURL = URL(string: "https://www.nytimes.com/")!
    private let otherURL = URL(string: "https://example.com/")!

    // MARK: - Flag off: legacy Sec-GPC header reload

    func testWhenMigrationFlagIsOffThenAllowlistedNavigationIsCancelledAndReloadedWithGPCHeader() async throws {
        let (tab, webView) = try makeTab(enabledFlags: [])
        defer { tab.prepareForDataClearing() }
        let preferences = WKWebpagePreferences()

        let policy = await decidePolicy(tab: tab, webView: webView, url: allowlistedURL, preferences: preferences)

        XCTAssertEqual(policy, .cancel)
        XCTAssertEqual(webView.lastLoadedRequest?.value(forHTTPHeaderField: GPCRequestFactory.Constants.secGPCHeader), "1")
        if #available(iOS 27, *) {
            XCTAssertFalse(preferences.globalPrivacyControlEnabled)
        }
    }

    // MARK: - Flag on: WebKit GPC preference

    func testWhenMigrationFlagIsOnThenAllowlistedNavigationEnablesGPCPreferenceWithoutReload() async throws {
        guard #available(iOS 27, *) else { throw XCTSkip("WebKit GPC preference requires iOS 27") }
        let (tab, webView) = try makeTab(enabledFlags: [.gpcApiMigration])
        defer { tab.prepareForDataClearing() }
        let preferences = WKWebpagePreferences()

        let policy = await decidePolicy(tab: tab, webView: webView, url: allowlistedURL, preferences: preferences)

        XCTAssertNotEqual(policy, .cancel)
        XCTAssertEqual(webView.loadCallCount, 0, "The Sec-GPC header reload must be skipped")
        XCTAssertTrue(preferences.globalPrivacyControlEnabled)
    }

    func testWhenMigrationFlagIsOnAndSiteIsNotAllowlistedThenGPCPreferenceIsDisabled() async throws {
        guard #available(iOS 27, *) else { throw XCTSkip("WebKit GPC preference requires iOS 27") }
        let (tab, webView) = try makeTab(enabledFlags: [.gpcApiMigration])
        defer { tab.prepareForDataClearing() }
        let preferences = WKWebpagePreferences()
        preferences.globalPrivacyControlEnabled = true

        let policy = await decidePolicy(tab: tab, webView: webView, url: otherURL, preferences: preferences)

        XCTAssertNotEqual(policy, .cancel)
        XCTAssertEqual(webView.loadCallCount, 0)
        XCTAssertFalse(preferences.globalPrivacyControlEnabled)
    }

    // MARK: - Helpers

    private func makeTab(enabledFlags: [FeatureFlag]) throws -> (TabViewController, MockWebView) {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = enabledFlags
        let configManager = PrivacyConfigurationManagerMock()
        configManager.privacyConfig = makeGPCConfig()
        let tab = TabViewController.fake(customWebView: { MockWebView(frame: .zero, configuration: $0) },
                                         featureFlagger: featureFlagger,
                                         privacyConfigurationManager: configManager)
        tab.specialErrorPageNavigationHandler.delegate = nil
        let webView = try XCTUnwrap(tab.webView as? MockWebView)
        return (tab, webView)
    }

    private func makeGPCConfig() -> PrivacyConfiguration {
        let gpcFeature = PrivacyConfigurationData.PrivacyFeature(state: "enabled",
                                                                 exceptions: [],
                                                                 settings: ["gpcHeaderEnabledSites": ["nytimes.com"]])
        let privacyData = PrivacyConfigurationData(features: [PrivacyFeature.gpc.rawValue: gpcFeature],
                                                   unprotectedTemporary: [],
                                                   trackerAllowlist: [:])
        return AppPrivacyConfiguration(data: privacyData,
                                       identifier: "",
                                       localProtection: MockDomainsProtectionStore(),
                                       internalUserDecider: PrivacyConfig.MockInternalUserDecider())
    }

    private func decidePolicy(tab: TabViewController,
                              webView: WKWebView,
                              url: URL,
                              preferences: WKWebpagePreferences) async -> WKNavigationActionPolicy? {
        var request = URLRequest(url: url)
        // WebKit navigation requests always carry headers; the legacy GPC path only edits requests that have some.
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let action = MockNavigationAction(request: request,
                                          navigationType: .other,
                                          targetFrame: .mock(isMainFrame: true, securityOriginHost: url.host ?? "", request: request))
        let decided = expectation(description: "Policy decided")
        var decidedPolicy: WKNavigationActionPolicy?
        tab.webView(webView, decidePolicyFor: action, preferences: preferences) { policy, returnedPreferences in
            XCTAssertTrue(returnedPreferences === preferences)
            decidedPolicy = policy
            decided.fulfill()
        }
        await fulfillment(of: [decided], timeout: 30)
        return decidedPolicy
    }
}
