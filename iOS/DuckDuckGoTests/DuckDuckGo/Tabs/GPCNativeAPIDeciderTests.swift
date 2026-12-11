//
//  GPCNativeAPIDeciderTests.swift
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

import Testing
import WebKit
import WebExtensions
import BrowserServicesKit
import BrowserServicesKitTestsUtils
import FeatureFlags_iOS
import PrivacyConfig
import PrivacyConfigTestsUtils
@testable import Core
@testable import DuckDuckGo

@Suite("GPC native WebKit API decisions")
struct GPCNativeAPIDeciderTests {

    private static let allowlistedURL = URL(string: "https://www.example.com/article")!
    private static let otherURL = URL(string: "https://example.org")!

    private static var isNativeAPIAvailable: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    // MARK: - Flag and OS gate

    @available(iOS 16, macOS 13, *)
    @Test("The native API is unused while the flag is off", .timeLimit(.minutes(1)))
    func whenFlagIsOffThenNativeAPIIsNotUsed() {
        let sut = makeSUT(enabledFlags: [])

        #expect(!sut.shouldUseNativeGPCAPI())
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag on, the native API is used only on iOS 27 and later", .timeLimit(.minutes(1)))
    func whenFlagIsOnThenNativeAPIIsUsedOnlyWhereAvailable() {
        let sut = makeSUT(enabledFlags: [.gpcApiMigration])

        #expect(sut.shouldUseNativeGPCAPI() == Self.isNativeAPIAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The flag uses the GPC subfeature and defaults to internal users only", .timeLimit(.minutes(1)))
    func flagIsRemoteReleasableFromTheGPCFeatureAndDefaultsToInternalUsersOnly() {
        let flag = FeatureFlag.gpcApiMigration
        guard case let .remoteReleasable(subfeature) = flag.source else {
            Issue.record("Expected remote-releasable source")
            return
        }
        #expect(subfeature as? GPCSubfeature == .gpcApiMigration)
        #expect(subfeature.parent == .gpc)
        guard case .internalOnly = flag.defaultValue else {
            Issue.record("Expected internal-only default")
            return
        }
        #expect(flag.supportsLocalOverriding)
    }

    // MARK: - GPC value

    @available(iOS 16, macOS 13, *)
    @Test("GPC is on for an allowlisted site when the user setting is on", .timeLimit(.minutes(1)))
    func whenSiteIsAllowlistedAndSettingIsOnThenGPCIsEnabled() {
        let sut = makeSUT()

        #expect(sut.isGPCEnabled(for: Self.allowlistedURL))
    }

    @available(iOS 16, macOS 13, *)
    @Test("GPC is off for a site that isn't allowlisted", .timeLimit(.minutes(1)))
    func whenSiteIsNotAllowlistedThenGPCIsDisabled() {
        let sut = makeSUT()

        #expect(!sut.isGPCEnabled(for: Self.otherURL))
    }

    @available(iOS 16, macOS 13, *)
    @Test("GPC is off when the user turns the setting off", .timeLimit(.minutes(1)))
    func whenUserSettingIsOffThenGPCIsDisabled() {
        let sut = makeSUT(sendDoNotSell: false)

        #expect(!sut.isGPCEnabled(for: Self.allowlistedURL))
    }

    @available(iOS 16, macOS 13, *)
    @Test("GPC is off when the gpc feature is disabled", .timeLimit(.minutes(1)))
    func whenGPCFeatureIsDisabledThenGPCIsDisabled() {
        let sut = makeSUT(featureState: "disabled")

        #expect(!sut.isGPCEnabled(for: Self.allowlistedURL))
    }

    @available(iOS 16, macOS 13, *)
    @Test("GPC is off on a domain in the gpc exception list", .timeLimit(.minutes(1)))
    func whenDomainIsAnExceptionThenGPCIsDisabled() {
        let sut = makeSUT(exceptions: ["example.com"])

        #expect(!sut.isGPCEnabled(for: Self.allowlistedURL))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The GPC value follows a config update while the app runs", .timeLimit(.minutes(1)))
    func whenConfigChangesThenGPCValueFollows() {
        let manager = MockPrivacyConfigurationManager()
        manager.privacyConfig = Self.config(featureState: "enabled", exceptions: [])
        let sut = GPCNativeAPIDecider(featureFlagger: MockFeatureFlagger(),
                                      privacyConfigurationManager: manager,
                                      appSettings: AppSettingsMock())
        #expect(sut.isGPCEnabled(for: Self.allowlistedURL))

        manager.privacyConfig = Self.config(featureState: "disabled", exceptions: [])
        #expect(!sut.isGPCEnabled(for: Self.allowlistedURL))
    }

    // MARK: - Tab navigation

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("With the flag off, an allowlisted navigation is reloaded with the header and the preference is untouched",
          .timeLimit(.minutes(1)))
    func whenFlagIsOffThenTabUsesTheHeaderPath() throws {
        let tab = try makeTab(featureFlagger: MockFeatureFlagger())
        defer { tab.prepareForDataClearing() }
        let preferences = WKWebpagePreferences()
        var decisions = [WKNavigationActionPolicy]()

        tab.webView(tab.webView, decidePolicyFor: makeAction(url: Self.allowlistedURL), preferences: preferences) { policy, returned in
            decisions.append(policy)
            #expect(returned === preferences)
        }

        #expect(decisions == [.cancel])
        if #available(iOS 27.0, *) {
            #expect(!preferences.globalPrivacyControlEnabled)
        }
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("With the flag on, an allowlisted navigation sets the preference instead of reloading", .timeLimit(.minutes(1)))
    func whenFlagIsOnThenTabSetsThePreferenceWithoutReloading() throws {
        let tab = try makeTab(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.gpcApiMigration]))
        defer { tab.prepareForDataClearing() }
        let preferences = WKWebpagePreferences()
        var decisions = [WKNavigationActionPolicy]()

        tab.webView(tab.webView, decidePolicyFor: makeAction(url: Self.allowlistedURL), preferences: preferences) { policy, returned in
            decisions.append(policy)
            #expect(returned === preferences)
        }

        guard #available(iOS 27.0, *) else {
            #expect(decisions == [.cancel], "Below iOS 27 the header path stays in place")
            return
        }
        #expect(decisions.count == 1)
        #expect(decisions.first != .cancel)
        #expect(preferences.globalPrivacyControlEnabled)
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("With the flag on, a site that isn't allowlisted gets the preference set to false", .timeLimit(.minutes(1)))
    func whenFlagIsOnAndSiteIsNotAllowlistedThenPreferenceIsExplicitlyFalse() throws {
        guard #available(iOS 27.0, *) else { return }
        let tab = try makeTab(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.gpcApiMigration]))
        defer { tab.prepareForDataClearing() }
        let preferences = WKWebpagePreferences()
        preferences.globalPrivacyControlEnabled = true
        var decisions = [WKNavigationActionPolicy]()

        tab.webView(tab.webView, decidePolicyFor: makeAction(url: Self.otherURL), preferences: preferences) { policy, _ in
            decisions.append(policy)
        }

        #expect(decisions.count == 1)
        #expect(decisions.first != .cancel)
        #expect(!preferences.globalPrivacyControlEnabled)
    }

    @available(iOS 27, macOS 13, *)
    @MainActor
    @Test("A rollout during extension startup takes effect on the next navigation in the same tab", .timeLimit(.minutes(1)))
    func flagChangeDuringNavigation() async throws {
        let flagger = MockFeatureFlagger()
        let tab = try makeTab(featureFlagger: flagger) {
            guard flagger.enabledFeatureFlags.isEmpty else { return nil }
            return {
                flagger.enabledFeatureFlags = [.gpcApiMigration]
                flagger.triggerUpdate()
                return .ready
            }
        }
        defer { tab.prepareForDataClearing() }
        let webView = try #require(tab.webView as? MockWebView)
        let initialLoadCount = webView.loadedRequests.count
        let preferences = WKWebpagePreferences()
        let policy: WKNavigationActionPolicy = await withCheckedContinuation { continuation in
            tab.webView(webView, decidePolicyFor: makeAction(url: Self.allowlistedURL), preferences: preferences) { policy, _ in
                continuation.resume(returning: policy)
            }
        }
        #expect(policy == .cancel)
        #expect(!preferences.globalPrivacyControlEnabled)
        #expect(webView.loadedRequests.count == initialLoadCount + 1)
        let replacement = try #require(webView.loadedRequests.last)
        #expect(replacement.url == Self.allowlistedURL)
        #expect(replacement.value(forHTTPHeaderField: "Sec-GPC") == "1")

        let nextPreferences = WKWebpagePreferences()
        var decisions = [WKNavigationActionPolicy]()
        tab.webView(webView, decidePolicyFor: makeAction(url: Self.allowlistedURL), preferences: nextPreferences) { policy, _ in
            decisions.append(policy)
        }
        #expect(decisions.count == 1)
        #expect(decisions.first != .cancel)
        #expect(nextPreferences.globalPrivacyControlEnabled)
        #expect(webView.loadedRequests.count == initialLoadCount + 1)
    }

    // MARK: - Helpers

    private func makeSUT(enabledFlags: [FeatureFlag] = [],
                         sendDoNotSell: Bool = true,
                         featureState: String = "enabled",
                         exceptions: [String] = []) -> GPCNativeAPIDecider {
        let manager = MockPrivacyConfigurationManager()
        manager.privacyConfig = Self.config(featureState: featureState, exceptions: exceptions)
        let appSettings = AppSettingsMock()
        appSettings.sendDoNotSell = sendDoNotSell
        return GPCNativeAPIDecider(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: enabledFlags),
                                   privacyConfigurationManager: manager,
                                   appSettings: appSettings)
    }

    private static func config(featureState: String, exceptions: [String]) -> PrivacyConfiguration {
        let gpcFeature = PrivacyConfigurationData.PrivacyFeature(
            state: featureState,
            exceptions: exceptions.map { PrivacyConfigurationData.ExceptionEntry(domain: $0, reason: nil) },
            settings: ["gpcHeaderEnabledSites": ["example.com"]])
        let data = PrivacyConfigurationData(features: [PrivacyFeature.gpc.rawValue: gpcFeature],
                                            unprotectedTemporary: [],
                                            trackerAllowlist: [:])
        return AppPrivacyConfiguration(data: data,
                                       identifier: "",
                                       localProtection: MockDomainsProtectionStore(),
                                       internalUserDecider: MockInternalUserDecider())
    }

    @MainActor
    private func makeTab(featureFlagger: MockFeatureFlagger,
                         waiterProvider: @escaping @MainActor () -> WebExtensionInitialLoadWaiter? = { nil }) throws -> TabViewController {
        let tab = TabViewController.fake(customWebView: { MockWebView(frame: .zero, configuration: $0) },
                                         featureFlagger: featureFlagger,
                                         webExtensionInitialLoadWaiterProvider: waiterProvider)
        let config = try #require(tab.privacyConfigurationManager.privacyConfig as? PrivacyConfigurationMock)
        config.enabledFeaturesForVersions = [.gpc: [AppVersionProvider().appVersion() ?? ""]]
        config.enabledFeatures = [.gpc: ["www.example.com"]]
        config.settings = [.gpc: ["gpcHeaderEnabledSites": ["example.com"]]]
        return tab
    }

    @MainActor
    private func makeAction(url: URL) -> MockNavigationAction {
        var request = URLRequest(url: url)
        request.mainDocumentURL = url
        // WebKit's requests always carry headers; `GPCRequestFactory` only adds `Sec-GPC` to a request that has some.
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let frame = WKFrameInfo.mock(isMainFrame: true, securityOriginHost: url.host ?? "", request: request)
        return MockNavigationAction(request: request, navigationType: .linkActivated, targetFrame: frame)
    }
}
