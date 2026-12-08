//
//  ContentScopeUserScript.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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

import Combine
import Common
import FoundationExtensions
import ContentScopeScripts
import Foundation
import PrivacyConfig
import TrackerRadarKit
import UserScript
import WebKit

public protocol ContentScopeUserScriptDelegate: AnyObject {
    func contentScopeUserScript(_ script: ContentScopeUserScript, didReceiveDebugFlag debugFlag: String)
}

public protocol UserScriptWithContentScope: UserScript {
    var delegate: ContentScopeUserScriptDelegate? { get set }
}

public struct ContentScopeExperimentData: Encodable, Equatable {
    public let feature: String
    public let subfeature: String
    public let cohort: String

    public init(feature: String, subfeature: String, cohort: String) {
        self.feature = feature
        self.subfeature = subfeature
        self.cohort = cohort
    }
}

public enum ContentScopeScriptContext: Equatable {
    /// Page-world content scope. Optionally carries surrogate-filtered tracker data
    /// (a TDS subset containing only trackers with surrogate rules) which is serialised
    /// as `trackerData` in the user-preferences payload for C-S-S surrogate injection.
    /// `disableScriptSurrogateInjection` is sent as `disableScriptSurrogateInjection: true`, so C-S-S keeps reporting
    /// resource loads but stops injecting surrogates (when the embedded web extension serves them instead). It is separate
    /// from the `trackerProtection.surrogateInjection` config setting.
    case contentScope(surrogateTrackerData: TrackerData? = nil, disableScriptSurrogateInjection: Bool = false)
    case contentScopeIsolated
    /// Isolated-world script for PIR's broker web views. It carries only `brokerProtection`, so it's far
    /// smaller than `contentScopeIsolated`.
    case brokerProtection
    case aiChatDataClearing
    case aiChatHistory
    /// Isolated-world script for translating a page, injected on demand. It shares the isolated
    /// message handler, so the tab's isolated script's broker carries its messages.
    case pageTranslation

    public var isIsolated: Bool {
        switch self {
        case .contentScope, .aiChatDataClearing, .aiChatHistory:
            return false
        case .contentScopeIsolated, .brokerProtection, .pageTranslation:
            return true
        }
    }

    /// Duck.ai data scripts run in hidden web views to read or clear the user's own data, so turning
    /// protections off for duck.ai must not disable them.
    var appliesUserUnprotectedDomains: Bool {
        switch self {
        case .contentScope, .contentScopeIsolated, .brokerProtection:
            return true
        case .aiChatDataClearing, .aiChatHistory, .pageTranslation:
            return false
        }
    }

    var fileName: String {
        switch self {
        case .contentScope:
            return "contentScope"
        case .contentScopeIsolated:
            return "contentScopeIsolated"
        case .brokerProtection:
            return "brokerProtection"
        case .aiChatDataClearing:
            return "duckAiDataClearing"
        case .aiChatHistory:
            return "duckAiChatHistory"
        case .pageTranslation:
            return "pageTranslation"
        }
    }

    /// Only the isolated script has a blank-frame-optimized build; page-world protections still run in blank frames.
    func fileName(isBlankFrameOptimized: Bool) -> String {
        switch self {
        case .contentScopeIsolated:
            return isBlankFrameOptimized ? "\(fileName).ios" : fileName
        case .contentScope, .brokerProtection, .aiChatDataClearing, .aiChatHistory, .pageTranslation:
            return fileName
        }
    }

    var messagingContextName: String {
        switch self {
        case .contentScope:
            return "contentScopeScripts"
        case .aiChatDataClearing:
            return "duckAiDataClearing"
        case .aiChatHistory:
            return "duckAiChatHistory"
        case .contentScopeIsolated, .brokerProtection, .pageTranslation:
            return "contentScopeScriptsIsolated"
        }
    }
}

public final class ContentScopeProperties: Encodable {
    public let globalPrivacyControlValue: Bool
    public let debug: Bool
    public let sessionKey: String
    public let messageSecret: String
    public let languageCode: String
    public let platform: ContentScopePlatform
    public let features: [String: ContentScopeFeature]
    public var currentCohorts: [ContentScopeExperimentData]
    public let themeVariant: String?

    public init(gpcEnabled: Bool,
                sessionKey: String,
                messageSecret: String,
                isInternalUser: Bool = false,
                debug: Bool = false,
                featureToggles: ContentScopeFeatureToggles,
                currentCohorts: [ContentScopeExperimentData] = [],
                themeVariant: String? = nil) {
        self.globalPrivacyControlValue = gpcEnabled
        self.debug = debug
        self.sessionKey = sessionKey
        self.messageSecret = messageSecret
        self.platform = ContentScopePlatform(isInternal: isInternalUser, version: AppVersion.shared.versionNumber)
        if #available(macOS 13, *) {
            languageCode = Locale.current.language.languageCode?.identifier ?? "en"
        } else {
            languageCode = Locale.current.languageCode ?? "en"
        }
        features = [
            "autofill": ContentScopeFeature(featureToggles: featureToggles)
        ]
        self.currentCohorts = currentCohorts
        self.themeVariant = themeVariant
    }

    enum CodingKeys: String, CodingKey {
        // Rename 'languageCode' to 'language' to conform to autofill.js's interface.
        case languageCode = "language"

        case globalPrivacyControlValue
        case debug
        case sessionKey
        case messageSecret
        case platform
        case features
        case currentCohorts
        case themeVariant
    }

}

public struct ContentScopeFeature: Encodable {

    public let settings: [String: ContentScopeFeatureToggles]

    public init(featureToggles: ContentScopeFeatureToggles) {
        self.settings = ["featureToggles": featureToggles]
    }
}

public struct ContentScopeFeatureToggles: Encodable {

    public let emailProtection: Bool
    public let emailProtectionIncontextSignup: Bool

    public let credentialsAutofill: Bool
    public let identitiesAutofill: Bool
    public let creditCardsAutofill: Bool

    public let credentialsSaving: Bool

    public var passwordGeneration: Bool

    public let inlineIconCredentials: Bool
    public let thirdPartyCredentialsProvider: Bool

    public let unknownUsernameCategorization: Bool

    public let partialFormSaves: Bool

    public let passwordVariantCategorization: Bool

    public let inputFocusApi: Bool

    public let autocompleteAttributeSupport: Bool

    // Explicitly defined memberwise init only so it can be public
    public init(emailProtection: Bool,
                emailProtectionIncontextSignup: Bool,
                credentialsAutofill: Bool,
                identitiesAutofill: Bool,
                creditCardsAutofill: Bool,
                credentialsSaving: Bool,
                passwordGeneration: Bool,
                inlineIconCredentials: Bool,
                thirdPartyCredentialsProvider: Bool,
                unknownUsernameCategorization: Bool,
                partialFormSaves: Bool,
                passwordVariantCategorization: Bool,
                inputFocusApi: Bool,
                autocompleteAttributeSupport: Bool) {

        self.emailProtection = emailProtection
        self.emailProtectionIncontextSignup = emailProtectionIncontextSignup
        self.credentialsAutofill = credentialsAutofill
        self.identitiesAutofill = identitiesAutofill
        self.creditCardsAutofill = creditCardsAutofill
        self.credentialsSaving = credentialsSaving
        self.passwordGeneration = passwordGeneration
        self.inlineIconCredentials = inlineIconCredentials
        self.thirdPartyCredentialsProvider = thirdPartyCredentialsProvider
        self.unknownUsernameCategorization = unknownUsernameCategorization
        self.partialFormSaves = partialFormSaves
        self.passwordVariantCategorization = passwordVariantCategorization
        self.inputFocusApi = inputFocusApi
        self.autocompleteAttributeSupport = autocompleteAttributeSupport
    }

    enum CodingKeys: String, CodingKey {
        case emailProtection = "emailProtection"
        case emailProtectionIncontextSignup = "emailProtection_incontext_signup"

        case credentialsAutofill = "inputType_credentials"
        case identitiesAutofill = "inputType_identities"
        case creditCardsAutofill = "inputType_creditCards"

        case credentialsSaving = "credentials_saving"

        case passwordGeneration = "password_generation"

        case inlineIconCredentials = "inlineIcon_credentials"
        case thirdPartyCredentialsProvider = "third_party_credentials_provider"
        case unknownUsernameCategorization = "unknown_username_categorization"
        case partialFormSaves = "partial_form_saves"
        case passwordVariantCategorization = "password_variant_categorization"
        case inputFocusApi = "input_focus_api"
        case autocompleteAttributeSupport = "autocomplete_attribute_support"
    }
}

public struct ContentScopePlatform: Encodable {
    #if os(macOS)
    let name = "macos"
    #elseif os(iOS)
    let name = "ios"
    #else
    let name = "unknown"
    #endif

    let `internal`: Bool
    let version: String

    init(isInternal: Bool = false, version: String = "") {
        self.internal = isInternal
        self.version = version
    }
}

public final class ContentScopeUserScript: NSObject, UserScript, UserScriptMessaging, UserScriptWithContentScope {

    public var broker: UserScriptMessageBroker
    public let scriptContext: ContentScopeScriptContext
    public let allowedNonisolatedFeatures: [String]
    public var messageNames: [String] = []
    public weak var delegate: ContentScopeUserScriptDelegate?

    public init(_ privacyConfigManager: PrivacyConfigurationManaging,
                properties: ContentScopeProperties,
                scriptContext: ContentScopeScriptContext = .contentScope(),
                allowedNonisolatedFeatures: [String] = [],
                privacyConfigurationJSONGenerator: CustomisedPrivacyConfigurationJSONGenerating?,
                isBlankFrameOptimized: Bool = false
    ) throws {
        self.scriptContext = scriptContext
        self.allowedNonisolatedFeatures = allowedNonisolatedFeatures

        broker = UserScriptMessageBroker(context: scriptContext.messagingContextName, requiresRunInPageContentWorld: !scriptContext.isIsolated, debug: properties.debug)

        messageNames = [scriptContext.messagingContextName]

        source = try ContentScopeUserScript.generateSource(
            privacyConfigManager,
            properties: properties,
            scriptContext: scriptContext,
            config: broker.messagingConfig(),
            privacyConfigurationJSONGenerator: privacyConfigurationJSONGenerator,
            isBlankFrameOptimized: isBlankFrameOptimized
        )
    }

    private static func userUnprotectedDomains(from privacyConfigurationManager: PrivacyConfigurationManaging,
                                               for scriptContext: ContentScopeScriptContext) -> [String] {
        scriptContext.appliesUserUnprotectedDomains ? privacyConfigurationManager.privacyConfig.userUnprotectedDomains : []
    }

    public static func generateSource(_ privacyConfigurationManager: PrivacyConfigurationManaging,
                                      properties: ContentScopeProperties,
                                      scriptContext: ContentScopeScriptContext,
                                      config: WebkitMessagingConfig,
                                      privacyConfigurationJSONGenerator: CustomisedPrivacyConfigurationJSONGenerating?,
                                      isBlankFrameOptimized: Bool = false
    ) throws -> String {
        // Here rather than in a generator, so it holds for every web view and for the fallback config.
        let privacyConfigJsonData = NativeGatedFeatures.disableMissing(
            in: privacyConfigurationJSONGenerator?.privacyConfiguration ?? privacyConfigurationManager.currentConfig)
        guard let privacyConfigJson = String(data: privacyConfigJsonData, encoding: .utf8),
              let userUnprotectedDomains = try? JSONEncoder().encode(userUnprotectedDomains(from: privacyConfigurationManager, for: scriptContext)),
              let userUnprotectedDomainsString = String(data: userUnprotectedDomains, encoding: .utf8),
              let jsonPropertiesString = try? encodeProperties(properties, scriptContext: scriptContext),
              let jsonConfig = try? JSONEncoder().encode(config),
              let jsonConfigString = String(data: jsonConfig, encoding: .utf8)
        else {
            return ""
        }

        let replacements = try privacyConfigReplacements(for: privacyConfigJson).merging([
            "$USER_UNPROTECTED_DOMAINS$": userUnprotectedDomainsString,
            "$USER_PREFERENCES$": jsonPropertiesString,
            "$WEBKIT_MESSAGING_CONFIG$": jsonConfigString
        ]) { current, _ in current }
        return try loadJS(scriptContext.fileName(isBlankFrameOptimized: isBlankFrameOptimized), from: ContentScopeScripts.Bundle, withReplacements: replacements)
    }

    /// The privacy config as script source, for both the current and the older placeholder.
    ///
    /// Every frame compiles its own copy of the script. A large object literal compiles to code that builds each object,
    /// which stays in memory for as long as the frame keeps any of the script's functions alive; a string literal is one constant.
    /// - `$CONTENT_SCOPE_JSON$`: a string literal holding the JSON, which the bundle passes to `JSON.parse`.
    /// - `$CONTENT_SCOPE$`: bundles from before `$CONTENT_SCOPE_JSON$` expect an expression for the config object,
    ///   so it is parsed here too. Remove once every bundled Content Scope Scripts version reads `$CONTENT_SCOPE_JSON$`.
    static func privacyConfigReplacements(for json: String) throws -> [String: String] {
        let literal = try javaScriptStringLiteral(for: json)
        return [
            "$CONTENT_SCOPE_JSON$": literal,
            "$CONTENT_SCOPE$": "JSON.parse(\(literal))"
        ]
    }

    static func javaScriptStringLiteral(for string: String) throws -> String {
        guard let literal = String(data: try JSONEncoder().encode(string), encoding: .utf8) else {
            throw EncodingError.invalidValue(string, EncodingError.Context(codingPath: [], debugDescription: "Failed to encode a string literal"))
        }
        // A JSON string is a valid JavaScript string literal, except that engines before ES2019 reject raw U+2028 and U+2029
        // `.literal` matches code units: without it the search compares whole character clusters, which is slow on a config this size
        return literal
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028", options: .literal)
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029", options: .literal)
    }

    private static func encodeProperties(_ properties: ContentScopeProperties, scriptContext: ContentScopeScriptContext) throws -> String {
        let jsonProperties = try JSONEncoder().encode(properties)
        var dict = try JSONSerialization.jsonObject(with: jsonProperties, options: []) as? [String: Any] ?? [:]
        dict["messagingContextName"] = scriptContext.messagingContextName

        if case .contentScope(_, disableScriptSurrogateInjection: true) = scriptContext {
            dict["disableScriptSurrogateInjection"] = true
        }

        if case .contentScope(let surrogateTrackerData?, _) = scriptContext,
           let encodedTrackerData = try? JSONEncoder().encode(surrogateTrackerData),
           let trackerDataDict = try? JSONSerialization.jsonObject(with: encodedTrackerData, options: []) as? [String: Any] {
            // Failure here is non-fatal: surrogate tracker data is optional metadata. If
            // encoding fails we omit the key rather than aborting the whole content-scope
            // script, which would disable all on-page protections.
            dict["trackerData"] = trackerDataDict
        }

        let encoded = try JSONSerialization.data(withJSONObject: dict, options: [])
        guard let result = String(data: encoded, encoding: .utf8) else {
            throw EncodingError.invalidValue(properties, EncodingError.Context(codingPath: [], debugDescription: "Failed to convert ContentScopeProperties to dictionary" ))
        }
        return result
    }

    public let source: String
    public let injectionTime: WKUserScriptInjectionTime = .atDocumentStart
    public let forMainFrameOnly: Bool = false
    public var requiresRunInPageContentWorld: Bool { !self.scriptContext.isIsolated }
}

@available(macOS 11.0, iOS 14.0, *)
extension ContentScopeUserScript: WKScriptMessageHandlerWithReply {
    @MainActor
    public func userContentController(_ userContentController: WKUserContentController,
                                      didReceive message: WKScriptMessage) async -> (Any?, String?) {
        propagateDebugFlag(message)

        // Don't propagate the message for ContentScopeScript non isolated context
        if !scriptContext.isIsolated && !isAllowedNonisolatedFeature(message) {
            return (nil, nil)
        }
        // Propagate the message for ContentScopeScriptIsolated and other context like "dbpui"
        let action = broker.messageHandlerFor(message)
        do {
            let json = try await broker.execute(action: action, original: message)
            return (json, nil)
        } catch {
            // forward uncaught errors to the client
            return (nil, error.localizedDescription)
        }
    }

    private func isAllowedNonisolatedFeature(_ message: WKScriptMessage) -> Bool {
        guard !allowedNonisolatedFeatures.isEmpty else {
            return false
        }
        guard let featureName = (message.messageBody as? [String: Any])?["featureName"] as? String else {
            return false
        }
        return allowedNonisolatedFeatures.contains(featureName)
    }

    @MainActor
    private func propagateDebugFlag(_ message: WKScriptMessage) {
        if let messageDictionary = message.body as? [String: Any],
           let parameters = messageDictionary["params"] as? [String: String],
           let flag = parameters["flag"] {
            delegate?.contentScopeUserScript(self, didReceiveDebugFlag: flag)
        }
    }
}

// MARK: - Fallback for macOS 10.15
extension ContentScopeUserScript: WKScriptMessageHandler {
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // unsupported
    }
}
