//
//  ContentScopeUserScriptTests.swift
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

import BrowserServicesKitTestsUtils
import JavaScriptCore
import PrivacyConfig
import PrivacyConfigTestsUtils
import TrackerRadarKit
import WebKit
import XCTest
@testable import BrowserServicesKit
@testable import UserScript

@MainActor
final class ContentScopeUserScriptTests: XCTestCase {

    let generatorConfig = "generatorConfig"
    let managerConfig = "managerConfig"
    var properties: ContentScopeProperties!
    var configGenerator: MockCSSPrivacyConfigGenerator!
    var mockPrivacyConfigurationManager: MockPrivacyConfigurationManager!
    let mockMessageBody: [String: Any] = [
        "featureName": "ContentScopeScript",
        "context": "mainFrame",
        "method": "debugFlag",
        "params": [
            "flag": "debug-flag-enabled"
        ]
    ]
    let experimentData = ContentScopeExperimentData(feature: "parentExperiment", subfeature: "experiment", cohort: "aCohort")
    var experimentManager: MockContentScopeExperimentManager!

    func mockMessageBody(featureName: String) -> [String: Any] {
        let result: [String: Any] = [
            "featureName": featureName,
            "context": "mainFrame",
            "method": "debugFlag",
            "params": [
                "flag": "debug-flag-enabled"
            ]
        ]
        return result
    }

    override func setUp() async throws {
        try await super.setUp()
        properties = ContentScopeProperties(gpcEnabled: false, sessionKey: "", messageSecret: "", featureToggles: ContentScopeFeatureToggles(emailProtection: false, emailProtectionIncontextSignup: false, credentialsAutofill: false, identitiesAutofill: false, creditCardsAutofill: false, credentialsSaving: false, passwordGeneration: false, inlineIconCredentials: false, thirdPartyCredentialsProvider: false, unknownUsernameCategorization: false, partialFormSaves: false, passwordVariantCategorization: true, inputFocusApi: false, autocompleteAttributeSupport: false), currentCohorts: [experimentData])
        configGenerator = MockCSSPrivacyConfigGenerator()
        mockPrivacyConfigurationManager = MockPrivacyConfigurationManager(privacyConfig: MockPrivacyConfiguration(),
                                                                          internalUserDecider: DefaultInternalUserDecider(store: MockInternalUserStoring()))
        mockPrivacyConfigurationManager.currentConfigString = managerConfig
    }

    override func tearDown() async throws {
        configGenerator = nil
        mockPrivacyConfigurationManager = nil
        try await super.tearDown()
    }

    func testPrivacyConfigurationJSONGeneratorIsUsed() throws {
        // GIVEN
        configGenerator.config = generatorConfig

        // WHEN
        let source = try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScope(),
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: configGenerator
        )

        // THEN
        XCTAssertTrue(source.contains(generatorConfig))
    }

    func testFallbackToPrivacyConfigurationManagerWhenGeneratorIsNil() throws {
        // GIVEN
        configGenerator.config = nil

        // WHEN
        let source = try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScope(),
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: configGenerator
        )

        // THEN
        XCTAssertFalse(source.contains(generatorConfig))
    }

    func testThatForIsolatedContext_debugFlagsAreCaptured_and_messageIsRoutedToTheBroker() async throws {
        // GIVEN
        let contentScopeScript = try ContentScopeUserScript(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScopeIsolated,
            privacyConfigurationJSONGenerator: configGenerator
        )
        let capturingContentScopeUserScriptDelegate = CapturingContentScopeUserScriptDelegate()
        contentScopeScript.delegate = capturingContentScopeUserScriptDelegate
        let message = WKScriptMessage.mock(name: ContentScopeScriptContext.contentScopeIsolated.messagingContextName, body: mockMessageBody)

        // WHEN
        let result = await contentScopeScript.userContentController(WKUserContentController(),
                                    didReceive: message)

        // THEN
        XCTAssertEqual(capturingContentScopeUserScriptDelegate.debugFlagReceived, "debug-flag-enabled")
        // If an error is thrown means the message has been passed to the broker
        XCTAssertNotNil(result.1)
    }

    func testThatForNonIsolatedContentScopeContext_debugFlagsAreCaptured_and_messageIsNotRoutedToTheBroker() async throws {
        // GIVEN
        let contentScopeScript = try ContentScopeUserScript(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScope(),
            privacyConfigurationJSONGenerator: configGenerator
        )
        let capturingContentScopeUserScriptDelegate = CapturingContentScopeUserScriptDelegate()
        contentScopeScript.delegate = capturingContentScopeUserScriptDelegate
        let message = WKScriptMessage.mock(name: ContentScopeScriptContext.contentScope().messagingContextName, body: mockMessageBody)

        // WHEN
        let result = await contentScopeScript.userContentController(WKUserContentController(),
                                    didReceive: message)

        // THEN
        XCTAssertEqual(capturingContentScopeUserScriptDelegate.debugFlagReceived, "debug-flag-enabled")
        XCTAssertNil(result.0)
        XCTAssertNil(result.1)
    }

    func testThatForNonIsolatedContext_andNotContentScopeScriptContext_messageIsToTheBroker() async throws {
        // GIVEN
        let featureName = "dbpui"

        let contentScopeScript = try ContentScopeUserScript(mockPrivacyConfigurationManager,
                                                            properties: properties,
                                                            scriptContext: .contentScope(),
                                                            allowedNonisolatedFeatures: [featureName],
                                                            privacyConfigurationJSONGenerator: configGenerator)
        let capturingContentScopeUserScriptDelegate = CapturingContentScopeUserScriptDelegate()
        contentScopeScript.delegate = capturingContentScopeUserScriptDelegate
        let message = WKScriptMessage.mock(name: featureName, body: mockMessageBody(featureName: featureName))

        // WHEN
        let result = await contentScopeScript.userContentController(WKUserContentController(),
                                    didReceive: message)

        // THEN
        XCTAssertNotNil(result.1)
    }

    func testSourceContainsExperimentProperties() throws {
        let source = try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScope(),
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: configGenerator
        )

        XCTAssertTrue(source.contains("currentCohorts"))
        XCTAssertTrue(source.contains(experimentData.cohort))
        XCTAssertTrue(source.contains(experimentData.feature))
        XCTAssertTrue(source.contains(experimentData.subfeature))
    }

    // MARK: - User Unprotected Domains

    private let unprotectedDomain = "user-unprotected.example"

    private func source(for scriptContext: ContentScopeScriptContext) throws -> String {
        let privacyConfig = MockPrivacyConfiguration()
        privacyConfig.userUnprotectedDomains = [unprotectedDomain]
        let manager = MockPrivacyConfigurationManager(privacyConfig: privacyConfig,
                                                      internalUserDecider: DefaultInternalUserDecider(store: MockInternalUserStoring()))
        manager.currentConfigString = managerConfig
        return try ContentScopeUserScript.generateSource(
            manager,
            properties: properties,
            scriptContext: scriptContext,
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: nil
        )
    }

    func testWhenContentScopeContextThenUserUnprotectedDomainsAreInjected() throws {
        XCTAssertTrue(try source(for: .contentScope()).contains(unprotectedDomain))
    }

    func testWhenAIChatDataClearingContextThenUserUnprotectedDomainsAreNotInjected() throws {
        XCTAssertFalse(try source(for: .aiChatDataClearing).contains(unprotectedDomain))
    }

    func testWhenAIChatHistoryContextThenUserUnprotectedDomainsAreNotInjected() throws {
        XCTAssertFalse(try source(for: .aiChatHistory).contains(unprotectedDomain))
    }

    // MARK: - ContentScopeScriptContext Tests

    func testWhenAIChatDataClearingContextThenFileNameIsDuckAiDataClearing() {
        // GIVEN
        let context = ContentScopeScriptContext.aiChatDataClearing

        // THEN
        XCTAssertEqual(context.fileName, "duckAiDataClearing")
    }

    func testWhenAIChatDataClearingContextThenMessagingContextNameIsDuckAiDataClearing() {
        // GIVEN
        let context = ContentScopeScriptContext.aiChatDataClearing

        // THEN
        XCTAssertEqual(context.messagingContextName, "duckAiDataClearing")
    }

    func testWhenAIChatDataClearingContextThenIsIsolatedReturnsFalse() {
        // GIVEN
        let context = ContentScopeScriptContext.aiChatDataClearing

        // THEN
        XCTAssertFalse(context.isIsolated)
    }

    func testWhenContentScopeContextThenFileNameIsContentScope() {
        // GIVEN
        let context = ContentScopeScriptContext.contentScope()

        // THEN
        XCTAssertEqual(context.fileName, "contentScope")
    }

    func testWhenContentScopeContextThenMessagingContextNameIsContentScopeScripts() {
        // GIVEN
        let context = ContentScopeScriptContext.contentScope()

        // THEN
        XCTAssertEqual(context.messagingContextName, "contentScopeScripts")
    }

    func testWhenContentScopeContextThenIsIsolatedReturnsFalse() {
        // GIVEN
        let context = ContentScopeScriptContext.contentScope()

        // THEN
        XCTAssertFalse(context.isIsolated)
    }

    func testWhenContentScopeIsolatedContextThenFileNameIsContentScopeIsolated() {
        // GIVEN
        let context = ContentScopeScriptContext.contentScopeIsolated

        // THEN
        XCTAssertEqual(context.fileName, "contentScopeIsolated")
    }

    func testWhenBlankFrameOptimizedThenOnlyIsolatedFileNameChanges() {
        // GIVEN
        let isolated = ContentScopeScriptContext.contentScopeIsolated
        let page = ContentScopeScriptContext.contentScope()

        // THEN
        XCTAssertEqual(isolated.fileName(isBlankFrameOptimized: true), "contentScopeIsolated.ios")
        XCTAssertEqual(isolated.fileName(isBlankFrameOptimized: false), "contentScopeIsolated")
        XCTAssertEqual(page.fileName(isBlankFrameOptimized: true), "contentScope")
    }

    func testWhenBlankFrameOptimizedThenIsolatedScriptLoadsOptimizedBuild() throws {
        // WHEN
        let standard = try ContentScopeUserScript(mockPrivacyConfigurationManager, properties: properties,
                                                  scriptContext: .contentScopeIsolated,
                                                  privacyConfigurationJSONGenerator: configGenerator)
        let optimized = try ContentScopeUserScript(mockPrivacyConfigurationManager, properties: properties,
                                                   scriptContext: .contentScopeIsolated,
                                                   privacyConfigurationJSONGenerator: configGenerator,
                                                   isBlankFrameOptimized: true)

        // THEN
        XCTAssertFalse(optimized.source.isEmpty)
        XCTAssertNotEqual(optimized.source, standard.source)
    }

    func testWhenContentScopeIsolatedContextThenMessagingContextNameIsContentScopeScriptsIsolated() {
        // GIVEN
        let context = ContentScopeScriptContext.contentScopeIsolated

        // THEN
        XCTAssertEqual(context.messagingContextName, "contentScopeScriptsIsolated")
    }

    func testWhenContentScopeIsolatedContextThenIsIsolatedReturnsTrue() {
        // GIVEN
        let context = ContentScopeScriptContext.contentScopeIsolated

        // THEN
        XCTAssertTrue(context.isIsolated)
    }

    func testWhenBrokerProtectionContextThenFileNameIsBrokerProtection() {
        // GIVEN
        let context = ContentScopeScriptContext.brokerProtection

        // THEN
        XCTAssertEqual(context.fileName, "brokerProtection")
    }

    func testWhenBrokerProtectionContextThenMessagingContextNameIsContentScopeScriptsIsolated() {
        // GIVEN
        let context = ContentScopeScriptContext.brokerProtection

        // THEN
        XCTAssertEqual(context.messagingContextName, "contentScopeScriptsIsolated")
    }

    func testWhenBrokerProtectionContextThenIsIsolatedReturnsTrue() {
        // GIVEN
        let context = ContentScopeScriptContext.brokerProtection

        // THEN
        XCTAssertTrue(context.isIsolated)
    }

    func testWhenBrokerProtectionContextThenSourceIsTheBrokerProtectionBundle() throws {
        XCTAssertLessThan(try source(for: .brokerProtection).count, try source(for: .contentScopeIsolated).count)
    }

    func testPageTranslationContextRunsIsolatedOnTheIsolatedHandler() {
        // GIVEN
        let context = ContentScopeScriptContext.pageTranslation

        // THEN
        XCTAssertTrue(context.isIsolated)
        XCTAssertFalse(context.appliesUserUnprotectedDomains)
        XCTAssertEqual(context.fileName, "pageTranslation")
        XCTAssertEqual(context.messagingContextName, "contentScopeScriptsIsolated")
    }

    func testPageTranslationSourceLoads() throws {
        let source = try source(for: .pageTranslation)

        XCTAssertFalse(source.isEmpty)
        for placeholder in ["$CONTENT_SCOPE_JSON$", "$USER_PREFERENCES$", "$WEBKIT_MESSAGING_CONFIG$"] {
            XCTAssertFalse(source.contains(placeholder), placeholder)
        }
    }

    // MARK: - Surrogate tracker data encoding

    func testWhenContentScopeContextHasSurrogateTrackerDataThenItIsEncodedAsTrackerData() throws {
        let trackerData = TrackerData(
            trackers: ["tracker.example": KnownTracker(
                domain: "tracker.example",
                defaultAction: .block,
                owner: KnownTracker.Owner(name: "Tracker Inc", displayName: "Tracker Inc", ownedBy: nil),
                prevalence: 0.1,
                subdomains: nil,
                categories: nil,
                rules: nil
            )],
            entities: ["Tracker Inc": Entity(displayName: "Tracker Inc", domains: ["tracker.example"], prevalence: 0.1)],
            domains: ["tracker.example": "Tracker Inc"],
            cnames: nil
        )

        let source = try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScope(surrogateTrackerData: trackerData),
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: nil
        )

        XCTAssertTrue(source.contains("\"trackerData\""), "trackerData key should appear in the generated source")
        XCTAssertTrue(source.contains("tracker.example"), "tracker domain should appear in the generated source")
    }

    func testWhenContentScopeContextHasNoSurrogateTrackerDataThenTrackerDataKeyIsAbsent() throws {
        let source = try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScope(),
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: nil
        )

        XCTAssertFalse(source.contains("\"trackerData\""), "trackerData key should not appear when no surrogate data is supplied")
    }

    func testWhenNonContentScopeContextThenTrackerDataKeyIsAbsent() throws {
        let source = try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScopeIsolated,
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: nil
        )

        XCTAssertFalse(source.contains("\"trackerData\""), "trackerData key should never leak into non-contentScope contexts")
    }

    // MARK: - Surrogate injection argument

    private func generatedSource(for scriptContext: ContentScopeScriptContext) throws -> String {
        try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: scriptContext,
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: nil
        )
    }

    func testWhenScriptSurrogateInjectionIsDisabledThenArgIsTrue() throws {
        let source = try generatedSource(for: .contentScope(disableScriptSurrogateInjection: true))

        XCTAssertTrue(source.contains("\"disableScriptSurrogateInjection\":true"))
    }

    func testWhenScriptSurrogateInjectionIsNotDisabledThenArgIsAbsent() throws {
        let source = try generatedSource(for: .contentScope())

        XCTAssertFalse(source.contains("\"disableScriptSurrogateInjection\":"), "C-S-S injects surrogates when the arg is absent")
    }

    func testWhenNonContentScopeContextThenArgIsAbsent() throws {
        let source = try generatedSource(for: .contentScopeIsolated)

        XCTAssertFalse(source.contains("\"disableScriptSurrogateInjection\":"))
    }

    // MARK: - ContentScopeUserScript Integration Tests with aiChatDataClearing Context

    func testWhenAIChatDataClearingContextThenMessageNamesContainsDuckAiDataClearing() throws {
        // GIVEN
        let contentScopeScript = try ContentScopeUserScript(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .aiChatDataClearing,
            privacyConfigurationJSONGenerator: configGenerator
        )

        // THEN
        XCTAssertEqual(contentScopeScript.messageNames, ["duckAiDataClearing"])
    }

    func testWhenAIChatDataClearingContextThenRequiresRunInPageContentWorldIsTrue() throws {
        // GIVEN
        let contentScopeScript = try ContentScopeUserScript(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .aiChatDataClearing,
            privacyConfigurationJSONGenerator: configGenerator
        )

        // THEN
        XCTAssertTrue(contentScopeScript.requiresRunInPageContentWorld)
    }

    func testWhenAIChatDataClearingContextThenScriptContextIsAIChatDataClearing() throws {
        // GIVEN
        let contentScopeScript = try ContentScopeUserScript(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .aiChatDataClearing,
            privacyConfigurationJSONGenerator: configGenerator
        )

        // THEN
        XCTAssertEqual(contentScopeScript.scriptContext, .aiChatDataClearing)
    }

    func testWhenAIChatDataClearingContextWithAllowedFeaturesThenMessagesAreRoutedToBroker() async throws {
        // GIVEN
        let allowedFeature = "duckAiDataClearing"
        let contentScopeScript = try ContentScopeUserScript(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .aiChatDataClearing,
            allowedNonisolatedFeatures: [allowedFeature],
            privacyConfigurationJSONGenerator: configGenerator
        )

        let mockMessageBody: [String: Any] = [
            "featureName": allowedFeature,
            "context": "mainFrame",
            "method": "testMethod",
            "params": [:]
        ]
        let message = WKScriptMessage.mock(name: "duckAiDataClearing", body: mockMessageBody)

        // WHEN
        let result = await contentScopeScript.userContentController(WKUserContentController(), didReceive: message)

        // THEN
        // Message should be routed to broker (non-nil error indicates broker processed it)
        XCTAssertNotNil(result.1)
    }

    func testWhenAIChatDataClearingContextWithoutAllowedFeaturesThenMessagesAreNotRoutedToBroker() async throws {
        // GIVEN
        let contentScopeScript = try ContentScopeUserScript(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .aiChatDataClearing,
            allowedNonisolatedFeatures: [],
            privacyConfigurationJSONGenerator: configGenerator
        )

        let mockMessageBody: [String: Any] = [
            "featureName": "someOtherFeature",
            "context": "mainFrame",
            "method": "testMethod",
            "params": [:]
        ]
        let message = WKScriptMessage.mock(name: "duckAiDataClearing", body: mockMessageBody)

        // WHEN
        let result = await contentScopeScript.userContentController(WKUserContentController(), didReceive: message)

        // THEN
        // Message should NOT be routed to broker for non-isolated context without allowed features
        XCTAssertNil(result.0)
        XCTAssertNil(result.1)
    }

    func testWhenConfigIsInjectedThenItIsParsedFromAStringLiteral() throws {
        // GIVEN
        // It has a selectionTools entry, so it's injected as it is.
        configGenerator.config = #"{"features":{"selectionTools":{"state":"enabled"}}}"#

        // WHEN
        let source = try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: .contentScope(),
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: configGenerator
        )

        // THEN
        XCTAssertTrue(source.contains(#"JSON.parse("{\"features\":{\"selectionTools\":{\"state\":\"enabled\"}}}")"#))
    }

    // MARK: - Native-gated features

    private static let allScriptContexts: [ContentScopeScriptContext] = [
        .contentScope(), .contentScopeIsolated, .brokerProtection, .aiChatDataClearing, .aiChatHistory, .pageTranslation
    ]

    /// The config the page parses, read back from the generated source.
    private func injectedConfig(for scriptContext: ContentScopeScriptContext = .contentScopeIsolated,
                                generator: CustomisedPrivacyConfigurationJSONGenerating?) throws -> [String: Any] {
        let source = try ContentScopeUserScript.generateSource(
            mockPrivacyConfigurationManager,
            properties: properties,
            scriptContext: scriptContext,
            config: WebkitMessagingConfig(webkitMessageHandlerNames: [], secret: "", hasModernWebkitAPI: true),
            privacyConfigurationJSONGenerator: generator
        )
        let stringLiteralsParsed = try NSRegularExpression(pattern: #"JSON\.parse\(("(?:[^"\\]|\\.)*")\)"#)
        for match in stringLiteralsParsed.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let range = Range(match.range(at: 1), in: source),
                  let json = try? JSONDecoder().decode(String.self, from: Data(source[range].utf8)),
                  let config = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                  config["features"] != nil else { continue }
            return config
        }
        return try XCTUnwrap(nil, "No injected config found in the \(scriptContext) source")
    }

    private func selectionToolsState(_ config: [String: Any]) -> String? {
        ((config["features"] as? [String: Any])?["selectionTools"] as? [String: Any])?["state"] as? String
    }

    // A platform-specific C-S-S feature runs when its entry is missing, with nothing native listening.
    func testWhenConfigHasNoSelectionToolsEntryThenEveryScriptGetsItDisabled() throws {
        configGenerator.config = #"{"features":{"gpc":{"state":"enabled"}}}"#

        for context in Self.allScriptContexts {
            let injected = try injectedConfig(for: context, generator: configGenerator)

            XCTAssertEqual(selectionToolsState(injected), "disabled", "\(context)")
            XCTAssertEqual(((injected["features"] as? [String: Any])?["gpc"] as? [String: Any])?["state"] as? String, "enabled", "\(context)")
        }
    }

    func testWhenConfigHasASelectionToolsEntryThenItIsInjectedUnchanged() throws {
        for state in ["enabled", "disabled"] {
            let config: [String: Any] = ["features": ["selectionTools": ["state": state, "exceptions": [], "settings": ["showToolbar": true]]]]
            configGenerator.config = String(bytes: try JSONSerialization.data(withJSONObject: config), encoding: .utf8)

            let injected = try injectedConfig(generator: configGenerator)

            XCTAssertEqual(injected as NSDictionary, config as NSDictionary, state)
        }
    }

    func testWhenNoGeneratedConfigThenTheManagersConfigGetsSelectionToolsDisabled() throws {
        configGenerator.config = nil
        mockPrivacyConfigurationManager.currentConfigString = #"{"features":{"gpc":{"state":"enabled"}}}"#

        for generator: CustomisedPrivacyConfigurationJSONGenerating? in [configGenerator, nil] {
            let injected = try injectedConfig(generator: generator)

            XCTAssertEqual(selectionToolsState(injected), "disabled")
            XCTAssertNotNil((injected["features"] as? [String: Any])?["gpc"])
        }
    }

    // A tab builds its page-world and isolated scripts from different configs, one after the other.
    func testWhenConfigsAlternateThenEachKeepsItsOwnEntry() throws {
        let missing = #"{"features":{}}"#
        let enabled = #"{"features":{"selectionTools":{"state":"enabled"}}}"#

        for (config, expected) in [(missing, "disabled"), (enabled, "enabled"), (missing, "disabled"), (enabled, "enabled")] {
            configGenerator.config = config

            XCTAssertEqual(selectionToolsState(try injectedConfig(generator: configGenerator)), expected)
        }
    }

    func testPrivacyConfigReplacementsRoundTripCharactersThatNeedEscaping() throws {
        // GIVEN
        let json = #"{"quote":"\"","backslash":"\\","script":"</script>","separators":"\#u{2028}\#u{2029}","#
            + #""combined":"\#u{2028}\#u{0301}","nearSeparator":"\#u{2027}\#u{202A}\#u{20AC}","emoji":"🦆","slash":"a/b"}"#
        let expected = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary

        // WHEN
        let replacements = try ContentScopeUserScript.privacyConfigReplacements(for: json)
        let literal = try XCTUnwrap(replacements["$CONTENT_SCOPE_JSON$"])
        let olderPlaceholder = try XCTUnwrap(replacements["$CONTENT_SCOPE$"])

        // THEN
        XCTAssertFalse(literal.contains("\u{2028}"))
        XCTAssertFalse(literal.contains("\u{2029}"))
        // Bundles that read $CONTENT_SCOPE_JSON$ parse it themselves; older bundles read $CONTENT_SCOPE$ as an expression
        for source in ["JSON.parse(\(literal))", olderPlaceholder] {
            let context = try XCTUnwrap(JSContext())
            let parsed = context.evaluateScript("JSON.stringify(\(source))")?.toString()
            XCTAssertNil(context.exception)
            let actual = try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(parsed).utf8)) as? NSDictionary
            XCTAssertEqual(actual, expected)
        }
    }

    func testWhenOlderPlaceholderIsReplacedThenItParsesTheSameStringLiteral() throws {
        // WHEN
        let replacements = try ContentScopeUserScript.privacyConfigReplacements(for: #"{"features":{}}"#)

        // THEN
        XCTAssertEqual(replacements["$CONTENT_SCOPE_JSON$"], #""{\"features\":{}}""#)
        XCTAssertEqual(replacements["$CONTENT_SCOPE$"], #"JSON.parse("{\"features\":{}}")"#)
    }
}

class MockCSSPrivacyConfigGenerator: CustomisedPrivacyConfigurationJSONGenerating {
    var config: String?
    var privacyConfiguration: Data? {
        config?.data(using: .utf8)
    }
}

class CapturingContentScopeUserScriptDelegate: ContentScopeUserScriptDelegate {
    var debugFlagReceived: String?

    func contentScopeUserScript(_ script: BrowserServicesKit.ContentScopeUserScript, didReceiveDebugFlag debugFlag: String) {
        debugFlagReceived = debugFlag
    }
}
