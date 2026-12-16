//
//  ContentBlockingUpdatingTests.swift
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

import AIChat
import BrowserServicesKit
import Combine
import Common
import FeatureFlags_macOS
import FoundationExtensions
import History
import HistoryView
@_spi(Testing) import Persistence
import Onboarding
import PrivacyConfig
import PrivacyConfigTestsUtils
import TrackerRadarKit
import SharedTestUtilities
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class ContentBlockingUpdatingTests: XCTestCase {

    @MainActor
    var preferences: WebTrackingProtectionPreferences! = WebTrackingProtectionPreferences(persistor: MockWebTrackingProtectionPreferencesPersistor(), windowControllersManager: WindowControllersManagerMock())
    var rulesManager: ContentBlockerRulesManagerMock! = ContentBlockerRulesManagerMock()
    var updating: UserContentUpdating!
    var selectionToolsAvailability: CurrentValueSubject<SelectionToolsAvailability, Never>! = CurrentValueSubject(.unavailable)

    @MainActor
    override func setUp() async throws {
        let configStore = ConfigurationStore()

        let featureFlagger = MockFeatureFlagger()
        let appearancePreferences = AppearancePreferences(
            keyValueStore: try MockKeyValueFileStore(),
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            featureFlagger: featureFlagger,
            aiChatMenuConfig: MockAIChatConfig()
        )
        let windowControllersManager = WindowControllersManagerMock()
        let startupPreferences = StartupPreferences(
            pinningManager: MockPinningManager(),
            persistor: StartupPreferencesPersistorMock(launchToCustomHomePage: false, customHomePageURL: ""),
            appearancePreferences: appearancePreferences
        )

        let fireCoordinator = FireCoordinator(tld: TLD(),
                                              featureFlagger: featureFlagger,
                                              historyCoordinating: HistoryCoordinatingMock(),
                                              visualizeFireAnimationDecider: nil,
                                              onboardingContextualDialogsManager: nil,
                                              fireproofDomains: MockFireproofDomains(),
                                              faviconManagement: FaviconManagerMock(),
                                              windowControllersManager: windowControllersManager,
                                              dataClearingPreferences: Application.appDelegate.dataClearingPreferences,
                                              pixelFiring: nil,
                                              historyProvider: MockHistoryViewDataProvider())

        let privacyConfigurationManager = MockPrivacyConfigurationManaging()
        updating = UserContentUpdating(contentBlockerRulesManager: rulesManager,
                                       privacyConfigurationManager: privacyConfigurationManager,
                                       trackerDataManager: TrackerDataManager(etag: configStore.loadEtag(for: .trackerDataSet),
                                                                              data: configStore.loadData(for: .trackerDataSet),
                                                                              embeddedDataProvider: AppTrackerDataSetProvider(),
                                                                              errorReporting: nil),
                                       configStorage: MockConfigurationStore(),
                                       webTrackingProtectionPreferences: preferences,
                                       cookiePopupProtectionPreferences: CookiePopupProtectionPreferences(persistor: MockCookiePopupProtectionPreferencesPersistor(), windowControllersManager: WindowControllersManagerMock()),
                                       duckPlayer: DuckPlayer(preferencesPersistor: DuckPlayerPreferencesPersistorMock(), privacyConfigurationManager: privacyConfigurationManager, internalUserDecider: featureFlagger.internalUserDecider),
                                       experimentManager: MockContentScopeExperimentManager(),
                                       tld: TLD(),
                                       featureFlagger: featureFlagger,
                                       onboardingNavigationDelegate: CapturingOnboardingNavigation(),
                                       onboardingPathStarter: { CapturingPathStarter() },
                                       onboardingAIModelsPrefetcher: MockOnboardingAIModelsPrefetcher(),
                                       appearancePreferences: appearancePreferences,
                                       themeManager: MockThemeManager(),
                                       startupPreferences: startupPreferences,
                                       windowControllersManager: windowControllersManager,
                                       bookmarkManager: MockBookmarkManager(),
                                       pinningManager: MockPinningManager(),
                                       historyCoordinator: CapturingHistoryDataSource(),
                                       fireproofDomains: MockFireproofDomains(domains: []),
                                       fireCoordinator: fireCoordinator,
                                       autoconsentManagement: AutoconsentManagement(),
                                       contentScopePreferences: ContentScopePreferences(windowControllersManager: WindowControllersManagerMock()),
                                       syncErrorHandler: SyncErrorHandler(),
                                       aiChatBonusOffer: AIChatBonusOfferDependencies(handler: AIChatBonusHandler(service: AIChatBonusService(), factsProvider: AIChatBonusFactsProvider()), messageLog: AIChatBonusMessageLog()),
                                       webExtensionAvailability: nil,
                                       dockCustomization: DockCustomizerMock(),
                                       reinstallUserDetection: DefaultReinstallUserDetection(keyValueStore: MockKeyValueStore()),
                                       installDateProvider: { Date() },
                                       topSitesPickerFaviconSeeder: MockTopSitesPickerFaviconSeeder(),
                                       selectionToolsAvailability: selectionToolsAvailability.eraseToAnyPublisher())
        /// Set it to any value to trigger `didSet` that unblocks updates stream
        updating.userScriptDependenciesProvider = nil
    }

    @MainActor
    override func tearDown() {
        preferences = nil
        rulesManager = nil
        updating = nil
        selectionToolsAvailability = nil
    }

    override static func setUp() {
        // WKContentRuleList uses native c++ _contentRuleList api object and calls ~ContentRuleList on dealloc
        // let it just leak
        WKContentRuleList.swizzleDealloc()
    }
    override static func tearDown() {
        WKContentRuleList.restoreDealloc()
    }

    func testInitialUpdateIsBuffered() {
        rulesManager.updatesSubject.send(Self.testUpdate())

        let e = expectation(description: "should publish rules")
        let c = updating.userContentBlockingAssets.sink { assets in
            XCTAssertTrue(assets.isValid)
            e.fulfill()
        }

        withExtendedLifetime(c) {
            waitForExpectations(timeout: 1, handler: nil)
        }
    }

    func testWhenRuleListIsRecompiledThenUpdatesAreReceived() {
        rulesManager.updatesSubject.send(Self.testUpdate())

        let e = expectation(description: "should publish rules 3 times")
        var ruleList1: WKContentRuleList?
        var ruleList2: WKContentRuleList?
        let c = updating.userContentBlockingAssets.sink { assets in
            switch (ruleList1, ruleList2) {
            case (.none, _):
                ruleList1 = assets.rules(withName: "test")
            case (.some, .none):
                ruleList2 = assets.rules(withName: "test")
            case (.some(let list1), .some(let list2)):
                XCTAssertFalse(list1 == list2)
                XCTAssertFalse(assets.rules(withName: "test") === list2)
                e.fulfill()
            }
        }

        rulesManager.updatesSubject.send(Self.testUpdate())
        rulesManager.updatesSubject.send(Self.testUpdate())

        withExtendedLifetime(c) {
            waitForExpectations(timeout: 1, handler: nil)
        }
    }

    @MainActor
    func testWhenGPCEnabledChangesThenUserScriptsAreRebuild() {
        let e = expectation(description: "should rebuild user scripts")
        var ruleList: WKContentRuleList!
        let c = updating.userContentBlockingAssets.sink { assets in
            if ruleList == nil {
                ruleList = assets.rules(withName: "test")
            } else {
                // ruleList should not be recompiled
                XCTAssertTrue(assets.rules(withName: "test") === ruleList)
                XCTAssertTrue(assets.isValid)

                e.fulfill()
            }
        }

        rulesManager.updatesSubject.send(Self.testUpdate())
        preferences.isGPCEnabled = !preferences.isGPCEnabled

        withExtendedLifetime(c) {
            waitForExpectations(timeout: 1, handler: nil)
        }
    }

    func testWhenRuleListIsRecompiledThenCompletionTokensArePublished() {
        let update1 = Self.testUpdate()
        let update2 = Self.testUpdate()
        var update1received = false
        let e = expectation(description: "2 updates received")
        let c = updating.userContentBlockingAssets.map { $0.rulesUpdate.completionTokens }.sink { tokens in
            if !update1received {
                XCTAssertEqual(tokens, update1.completionTokens)
                update1received = true
            } else {
                XCTAssertEqual(tokens, update2.completionTokens)
                e.fulfill()
            }
        }

        rulesManager.updatesSubject.send(update1)
        rulesManager.updatesSubject.send(update2)

        withExtendedLifetime(c) {
            waitForExpectations(timeout: 1, handler: nil)
        }
        c.cancel()
    }

    // Pages loaded after a change must get it in their injected config.
    @MainActor
    func testWhenSelectionToolsAvailabilityChangesThenUserScriptsAreRebuilt() {
        let e = expectation(description: "should rebuild user scripts")
        var publishCount = 0
        let c = updating.userContentBlockingAssets.sink { _ in
            publishCount += 1
            if publishCount == 2 {
                e.fulfill()
            }
        }

        rulesManager.updatesSubject.send(Self.testUpdate())
        selectionToolsAvailability.send(.toolbar)

        withExtendedLifetime(c) {
            waitForExpectations(timeout: 1, handler: nil)
        }
    }

    // C-S-S runs selectionTools in the isolated script, so its config carries the user's availability. Every other
    // script gets the feature off by default, the page-world one included, so nothing relies on that one.
    @MainActor
    func testIsolatedScriptIsInjectedWithTheSelectionToolsAvailability() throws {
        let sourceProvider = try firstAssets().sourceProvider
        let privacyConfigurationManager = try XCTUnwrap(sourceProvider.privacyConfigurationManager as? MockPrivacyConfigurationManaging)
        privacyConfigurationManager.currentConfig = AppPrivacyConfigurationDataProvider().embeddedData
        let featureFlagger = MockFeatureFlagger()
        let aiChatConfig = MockAIChatConfig()
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        let preferences = MockAIChatPreferencesStorage()
        let configs = SelectionToolsConfigs(featureFlagger: featureFlagger, aiChatMenuConfiguration: aiChatConfig, preferences: preferences,
                                            privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                            skillActions: SelectionSkillActions(skills: [], aiChatMenuConfiguration: aiChatConfig))
        let properties = ContentScopeProperties(gpcEnabled: false, sessionKey: "", messageSecret: "",
                                                featureToggles: .allTogglesOn)

        for (flag, showToolbar, state, injectedShowToolbar) in [(true, true, "enabled", true), (true, false, "enabled", false), (false, true, "disabled", false)] {
            featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = flag
            preferences.showSelectionTools = showToolbar

            let scripts = try UserScripts.makeContentScopeUserScripts(sourceProvider: sourceProvider, properties: properties,
                                                                      selectionToolsConfigs: configs)

            let isolated = try XCTUnwrap(Self.selectionToolsEntry(injectedInto: scripts.isolated.source))
            XCTAssertEqual(isolated["state"] as? String, state)
            XCTAssertEqual((isolated["settings"] as? [String: Any])?["showToolbar"] as? Bool, injectedShowToolbar)
            let pageWorld = try XCTUnwrap(Self.selectionToolsEntry(injectedInto: scripts.pageWorld.source))
            XCTAssertEqual(pageWorld["state"] as? String, "disabled")
        }
    }

    @MainActor
    private func firstAssets() throws -> UserContentUpdating.NewContent {
        let e = expectation(description: "should publish assets")
        var content: UserContentUpdating.NewContent?
        let c = updating.userContentBlockingAssets.first().sink {
            content = $0
            e.fulfill()
        }
        rulesManager.updatesSubject.send(Self.testUpdate())
        withExtendedLifetime(c) {
            waitForExpectations(timeout: 5, handler: nil)
        }
        return try XCTUnwrap(content)
    }

    /// The `selectionTools` entry of the config a script's source hands to `JSON.parse`. Scanned by hand: a regular
    /// expression gives up on a string literal the size of the config.
    private static func selectionToolsEntry(injectedInto source: String) -> [String: Any]? {
        let utf8 = source.utf8
        var searchStart = source.startIndex
        while let call = source.range(of: "JSON.parse(\"", options: .literal, range: searchStart..<source.endIndex) {
            let opening = utf8.index(before: call.upperBound)
            var cursor = call.upperBound
            var isEscaped = false
            while cursor < utf8.endIndex, isEscaped || utf8[cursor] != UInt8(ascii: "\"") {
                isEscaped = !isEscaped && utf8[cursor] == UInt8(ascii: "\\")
                cursor = utf8.index(after: cursor)
            }
            guard cursor < utf8.endIndex else { return nil }
            if let json = try? JSONDecoder().decode(String.self, from: Data(source[opening...cursor].utf8)),
               let config = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
               let features = config["features"] as? [String: Any] {
                return features["selectionTools"] as? [String: Any]
            }
            searchStart = utf8.index(after: cursor)
        }
        return nil
    }

    // MARK: - Test data

    static let tracker = KnownTracker(domain: "tracker.com",
                               defaultAction: .block,
                               owner: KnownTracker.Owner(name: "Tracker Inc",
                                                         displayName: "Tracker Inc company",
                                                         ownedBy: "Owner"),
                               prevalence: 0.1,
                               subdomains: nil,
                               categories: nil,
                               rules: nil)

    static let tds = TrackerData(trackers: ["tracker.com": tracker],
                                 entities: ["Tracker Inc": Entity(displayName: "Trackr Inc company",
                                                                  domains: ["tracker.com"],
                                                                  prevalence: 0.1)],
                                 domains: ["tracker.com": "Tracker Inc"],
                                 cnames: [:])
    static let encodedTrackerData = String(data: (try? JSONEncoder().encode(tds))!, encoding: .utf8)!

    static func testRules() -> [ContentBlockerRulesManager.Rules] {
        [.init(name: "test",
               rulesList: WKContentRuleList(),
               trackerData: tds,
               encodedTrackerData: encodedTrackerData,
               etag: "asd",
               identifier: ContentBlockerRulesIdentifier(name: "test",
                                                         tdsEtag: "asd",
                                                         tempListId: nil,
                                                         allowListId: nil,
                                                         unprotectedSitesHash: nil))]
    }

    static func testUpdate() -> ContentBlockerRulesManager.UpdateEvent {
        .init(rules: testRules(), changes: [:], completionTokens: [UUID().uuidString, UUID().uuidString])
    }

}

extension UserContentControllerNewContent {

    func rules(withName name: String) -> WKContentRuleList? {
        rulesUpdate.rules.first(where: { $0.name == name })?.rulesList
    }

    var isValid: Bool {
        return rules(withName: "test") != nil
    }
}

extension WKContentRuleList {

    private static var isSwizzled = false
    private static let originalDealloc = {
        class_getInstanceMethod(WKContentRuleList.self, NSSelectorFromString("dealloc"))!
    }()
    private static let swizzledDealloc = {
        class_getInstanceMethod(WKContentRuleList.self, #selector(swizzled_dealloc))!
    }()

    static func swizzleDealloc() {
        guard !self.isSwizzled else { return }
        self.isSwizzled = true
        method_exchangeImplementations(originalDealloc, swizzledDealloc)
    }

    static func restoreDealloc() {
        guard self.isSwizzled else { return }
        self.isSwizzled = false
        method_exchangeImplementations(originalDealloc, swizzledDealloc)
    }

    @objc
    func swizzled_dealloc() {
    }

}
