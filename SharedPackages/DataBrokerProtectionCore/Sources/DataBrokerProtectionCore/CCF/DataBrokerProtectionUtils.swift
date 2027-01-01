//
//  DataBrokerProtectionUtils.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import WebKit
import PrivacyConfig
import BrowserServicesKit
import UserScript
import os.log
import Combine
import TrackerRadarKit

final class DataBrokerUserContentController: WKUserContentController {

    @MainActor
    var dataBrokerUserScripts: DataBrokerUserScript?

    @MainActor
    init(with sources: DataBrokerUserScriptSources,
         delegate: CCFCommunicationDelegate,
         executionConfig: BrokerJobExecutionConfig,
         shouldContinueActionHandler: @escaping () -> Bool,
         contentBlocking: DBPWebViewContentBlocking?,
         rejectsStaleReplies: Bool = false) {
        super.init()

        dataBrokerUserScripts = DataBrokerUserScript(sources: sources,
                                                     delegate: delegate,
                                                     executionConfig: executionConfig,
                                                     shouldContinueActionHandler: shouldContinueActionHandler,
                                                     rejectsStaleReplies: rejectsStaleReplies)
        dataBrokerUserScripts?.userScripts.forEach {
            let userScript = $0.makeWKUserScriptSync()
            self.installUserScripts([userScript], handlers: [$0])
        }

        if let contentBlocking {
            for ruleList in contentBlocking.contentRuleLists {
                self.add(ruleList)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    private func installUserScripts(_ wkUserScripts: [WKUserScript], handlers: [UserScript]) {
        handlers.forEach { self.addHandler($0) }
        wkUserScripts.forEach(self.addUserScript)
    }

    @MainActor
    public func cleanUpBeforeClosing() {
        Logger.dataBrokerProtection.log("Cleaning up DBP user scripts")

        self.removeAllUserScripts()
        self.removeAllScriptMessageHandlers()

        self.removeAllContentRuleLists()
        dataBrokerUserScripts = nil
    }

    deinit {
        Logger.dataBrokerProtection.log("DataBrokerUserContentController Deinit")
    }
}

/// The Content Scope Scripts sources for a broker web view.
///
/// The tracker protection script embeds the whole privacy configuration, and the broker protection script parses and
/// re-encodes it to add the override, so both are generated off the main thread.
struct DataBrokerUserScriptSources {
    let brokerProtection: ContentScopeScriptSource
    let trackerProtection: ContentScopeScriptSource?

    static func make(privacyConfig: PrivacyConfigurationManaging,
                     prefs: ContentScopeProperties,
                     surrogateTrackerData: TrackerData?,
                     includesTrackerProtection: Bool,
                     visualizeActions: Bool = false) async throws -> DataBrokerUserScriptSources {
        let brokerProtection = try await ContentScopeScriptSource.make(privacyConfigurationManager: privacyConfig.withDataBrokerProtectionFeatureOverride(visualizeActions: visualizeActions),
                                                                       properties: prefs,
                                                                       scriptContext: .brokerProtection,
                                                                       privacyConfigurationJSONGenerator: nil)
        guard includesTrackerProtection else {
            return DataBrokerUserScriptSources(brokerProtection: brokerProtection, trackerProtection: nil)
        }
        let trackerProtection = try await ContentScopeScriptSource.make(privacyConfigurationManager: privacyConfig,
                                                                        properties: prefs,
                                                                        scriptContext: .contentScope(surrogateTrackerData: surrogateTrackerData),
                                                                        privacyConfigurationJSONGenerator: nil)
        return DataBrokerUserScriptSources(brokerProtection: brokerProtection, trackerProtection: trackerProtection)
    }
}

@MainActor
final class DataBrokerUserScript: UserScriptsProvider {
    lazy var userScripts: [UserScript] = {
        var scripts: [UserScript] = [contentScopeUserScriptIsolated]
        if let contentScopeUserScriptForTrackerProtection {
            scripts.append(contentScopeUserScriptForTrackerProtection)
        }
        return scripts
    }()

    let contentScopeUserScriptIsolated: ContentScopeUserScript
    let contentScopeUserScriptForTrackerProtection: ContentScopeUserScript?
    var dataBrokerFeature: DataBrokerProtectionFeature

    init(sources: DataBrokerUserScriptSources,
         delegate: CCFCommunicationDelegate,
         executionConfig: BrokerJobExecutionConfig,
         shouldContinueActionHandler: @escaping () -> Bool,
         rejectsStaleReplies: Bool = false) {
        contentScopeUserScriptIsolated = ContentScopeUserScript(source: sources.brokerProtection)
        dataBrokerFeature = DataBrokerProtectionFeature(delegate: delegate,
                                                        executionConfig: executionConfig,
                                                        shouldContinueActionHandler: shouldContinueActionHandler,
                                                        rejectsStaleReplies: rejectsStaleReplies)
        dataBrokerFeature.broker = contentScopeUserScriptIsolated.broker
        contentScopeUserScriptIsolated.registerSubfeature(delegate: dataBrokerFeature)

        contentScopeUserScriptForTrackerProtection = sources.trackerProtection.map {
            ContentScopeUserScript(source: $0, allowedNonisolatedFeatures: [TrackerProtectionSubfeature.featureNameValue])
        }
    }

    @MainActor
    func loadWKUserScripts() async -> [WKUserScript] {
        return await withTaskGroup(of: WKUserScriptBox.self) { @MainActor group in
            var wkUserScripts = [WKUserScript]()
            userScripts.forEach { userScript in
                group.addTask { @MainActor in
                    await userScript.makeWKUserScript()
                }
            }
            for await result in group {
                wkUserScripts.append(result.wkUserScript)
            }

            return wkUserScripts
        }
    }
}

final class WebViewSchemeHandler: NSObject, WKURLSchemeHandler {

    static let dataBrokerProtectionScheme = "dbp"

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let request = urlSchemeTask.request
        let response = URLResponse(url: request.url!, mimeType: "text/plain", expectedContentLength: 200, textEncodingName: nil)
        let responseData = "This is a simulated response".data(using: .utf8)!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(responseData)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

@MainActor
extension WKUserContentController {

    func addHandler(_ userScript: UserScript) {
        for messageName in userScript.messageNames {
            let contentWorld: WKContentWorld = userScript.getContentWorld()
            if let handlerWithReply = userScript as? WKScriptMessageHandlerWithReply {
                addScriptMessageHandler(handlerWithReply, contentWorld: contentWorld, name: messageName)
            } else {
                add(userScript, contentWorld: contentWorld, name: messageName)
            }
        }
    }
}

extension WKWebViewConfiguration {

    @MainActor
    func applyDataBrokerConfiguration(sources: DataBrokerUserScriptSources,
                                      delegate: CCFCommunicationDelegate,
                                      executionConfig: BrokerJobExecutionConfig,
                                      shouldContinueActionHandler: @escaping () -> Bool,
                                      contentBlocking: DBPWebViewContentBlocking?,
                                      rejectsStaleReplies: Bool) {
        setURLSchemeHandler(WebViewSchemeHandler(), forURLScheme: WebViewSchemeHandler.dataBrokerProtectionScheme)
        preferences.isFraudulentWebsiteWarningEnabled = false
        let userContentController = DataBrokerUserContentController(with: sources,
                                                                    delegate: delegate,
                                                                    executionConfig: executionConfig,
                                                                    shouldContinueActionHandler: shouldContinueActionHandler,
                                                                    contentBlocking: contentBlocking,
                                                                    rejectsStaleReplies: rejectsStaleReplies)
        self.userContentController = userContentController
    }
}

public extension WKWebView {
    func load(_ url: URL) {
        // Occasionally, the web view will try to load a URL but will find itself with no cookies, even if they've been restored.
        // The consumeCookies call is finishing before this line executes, but if you're fast enough it can happen that WKWebView still hasn't
        // processed the cookies that have been set. Pushing the load to the next iteration of the run loops seems to fix this most of the time.
        DispatchQueue.main.async {
            let request = URLRequest(url: url)
            self.load(request)
        }
    }
}

/// This function applies an override for the Data Broker Protection (DBP) feature.
/// The override is necessary because we only want to inject the DBP feature into detached webViews.
/// These detached webviews are the ones that run the DBP code inside, and we don't want to enable this feature in standard webViews inside the browser.
private extension PrivacyConfigurationManaging {
    func withDataBrokerProtectionFeatureOverride(visualizeActions: Bool) -> PrivacyConfigurationManaging {
        return PrivacyConfigurationDataBrokerProtectionConfigOverride(manager: self, visualizeActions: visualizeActions)
    }
}

private class PrivacyConfigurationDataBrokerProtectionConfigOverride: PrivacyConfigurationManaging {
    var base: Data
    var updatesPublisher: AnyPublisher<(), Never>
    var userUnprotectedDomainsPublisher: AnyPublisher<Void, Never>
    var privacyConfig: PrivacyConfiguration
    var internalUserDecider: InternalUserDecider
    /// Has the page script show each action on the page, so a user watching an assisted opt-out can follow along.
    private let visualizeActions: Bool

    var currentConfig: Data {
        return updateConfigWithBrokerProtection()
    }

    func reload(etag: String?, data: Data?) -> PrivacyConfigurationManager.ReloadResult {
        fatalError("reload(etag:data:) has not been implemented")
    }

    init(manager: PrivacyConfigurationManaging, visualizeActions: Bool) {
        self.visualizeActions = visualizeActions
        base = manager.currentConfig
        updatesPublisher = manager.updatesPublisher
        userUnprotectedDomainsPublisher = manager.userUnprotectedDomainsPublisher
        privacyConfig = manager.privacyConfig
        internalUserDecider = manager.internalUserDecider
    }

    /// Each broker web view builds its own override, so the patched config is remembered across instances.
    private static let configPatcher = DataBrokerProtectionConfigPatcher()

    private func updateConfigWithBrokerProtection() -> Data {
        Self.configPatcher.patchedConfig(base: base, visualizeActions: visualizeActions)
    }
}

/// Adds the Data Broker Protection feature to a privacy configuration.
///
/// Patching parses and re-encodes the whole configuration, and every broker web view needs the result, so the last
/// result is kept and reused until the configuration or the settings change.
final class DataBrokerProtectionConfigPatcher: @unchecked Sendable {

    private struct Entry {
        let base: Data
        let visualizeActions: Bool
        let patched: Data
    }

    private let patch: (Data, Bool) -> Data?
    private let lock = NSLock()
    private var lastEntry: Entry?

    /// - Parameter patch: Returns the patched configuration, or `nil` when the configuration can't be patched.
    init(patch: @escaping (Data, Bool) -> Data? = DataBrokerProtectionConfigPatcher.addBrokerProtection(to:visualizeActions:)) {
        self.patch = patch
    }

    /// Returns `base` with the Data Broker Protection feature added, or `base` unchanged when it can't be patched.
    func patchedConfig(base: Data, visualizeActions: Bool) -> Data {
        if let cached = cachedConfig(base: base, visualizeActions: visualizeActions) {
            return cached
        }

        guard let patched = autoreleasepool(invoking: { patch(base, visualizeActions) }) else {
            return base
        }

        lock.lock()
        lastEntry = Entry(base: base, visualizeActions: visualizeActions, patched: patched)
        lock.unlock()
        return patched
    }

    private func cachedConfig(base: Data, visualizeActions: Bool) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let lastEntry, lastEntry.visualizeActions == visualizeActions, lastEntry.base == base else {
            return nil
        }
        return lastEntry.patched
    }

    static func addBrokerProtection(to base: Data, visualizeActions: Bool) -> Data? {
        let jsonOverride = jsonOverride(visualizeActions: visualizeActions)

        guard var original = try? JSONSerialization.jsonObject(with: base, options: []) as? [String: Any],
              let override = try? JSONSerialization.jsonObject(with: jsonOverride, options: []) as? [String: Any],
              var features = original["features"] as? [String: Any] else {
            print("Couldn't deserialize the config")
            return nil
        }

        features["brokerProtection"] = override
        original["features"] = features

        return try? JSONSerialization.data(withJSONObject: original, options: [])
    }

    private static func jsonOverride(visualizeActions: Bool) -> Data {
        let settings = visualizeActions ? #"{ "visualizeActions": "enabled" }"# : "{}"
        return """
        {
          "exceptions": [],
          "state": "enabled",
          "settings": \(settings)
        }
        """.data(using: .utf8)!
    }
}
