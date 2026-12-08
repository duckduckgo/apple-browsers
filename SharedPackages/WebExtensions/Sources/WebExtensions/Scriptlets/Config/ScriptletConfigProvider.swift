//
//  ScriptletConfigProvider.swift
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

import Combine
import Foundation
import PrivacyConfig
import os.log

@available(macOS 15.4, iOS 18.4, *)
public final class ScriptletConfigProvider: ScriptletConfigProviding {

    /// The only `scriptlets` entry read for `.webScriptlets`. The bundled extension's manifest loads this file.
    static let webScriptletsPath = "web-scriptlets/main/scriptlets.js"

    private let privacyConfigManager: PrivacyConfigurationManaging

    public init(privacyConfigManager: PrivacyConfigurationManaging) {
        self.privacyConfigManager = privacyConfigManager
    }

    public func currentManifest(for extensionType: DuckDuckGoWebExtensionType) -> ScriptletManifest? {
        guard let feature = privacyFeature(for: extensionType) else { return nil }

        let privacyConfig = privacyConfigManager.privacyConfig
        if extensionType == .webScriptlets, !privacyConfig.isEnabled(featureKey: feature) {
            return nil
        }

        let settings = privacyConfig.settings(for: feature)

        guard let version = settings["version"] as? String,
              let scriptletsDict = settings["scriptlets"] as? [String: [String: Any]] else {
            return nil
        }

        let descriptors = scriptletsDict.compactMap { (name, scriptletDict) -> ScriptletDescriptor? in
            if extensionType == .webScriptlets, name != Self.webScriptletsPath {
                return nil
            }
            guard let urlString = scriptletDict["url"] as? String,
                  let url = URL(string: urlString),
                  let signature = scriptletDict["signature"] as? String else {
                return nil
            }
            do {
                try ScriptletPathSafety.validateName(name)
            } catch {
                Logger.webExtensions.error("[Scriptlets] Rejecting descriptor with unsafe name '\(name)'")
                return nil
            }
            return ScriptletDescriptor(name: name, url: url, signature: signature)
        }

        guard !descriptors.isEmpty else {
            Logger.webExtensions.warning("[Scriptlets] Manifest found but no valid descriptors for '\(extensionType.rawValue)'")
            return nil
        }

        let rulesJSON = extensionType == .webScriptlets ? Self.rulesJSON(from: settings["rules"]) : nil
        return ScriptletManifest(version: version, scriptlets: descriptors, rulesJSON: rulesJSON)
    }

    public var configUpdatedPublisher: AnyPublisher<Void, Never> {
        privacyConfigManager.updatesPublisher
    }

    private func privacyFeature(for extensionType: DuckDuckGoWebExtensionType) -> PrivacyFeature? {
        switch extensionType {
        case .adBlockingExtension:
            return .adBlockingExtension
        case .webScriptlets:
            return .webScriptlets
        case .embedded, .darkReader, .searchToken:
            return nil
        }
    }

    /// Serialises the `rules` setting with sorted keys, so the same rules always give the same JSON.
    /// A missing or invalid value gives an empty array, so no scriptlets run.
    static func rulesJSON(from rules: Any?) -> String {
        guard let rules else { return "[]" }
        guard let rulesArray = rules as? [Any],
              JSONSerialization.isValidJSONObject(rulesArray),
              let data = try? JSONSerialization.data(withJSONObject: rulesArray, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            Logger.webExtensions.error("[Scriptlets] Ignoring web scriptlets rules that aren't a JSON array")
            return "[]"
        }
        return json
    }
}
