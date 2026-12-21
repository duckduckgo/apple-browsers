//
//  AppPrivacyConfigurationDataProvider.swift
//  EmbeddedPrivacyConfiguration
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

import Foundation
import PrivacyConfig

final public class AppPrivacyConfigurationDataProvider: EmbeddedDataProvider {

    public struct Constants {
        public static let embeddedDataETag = "\"7427996c7c15c6f1b304ac76bb1013e1\""
        public static let embeddedDataSHA = "a5363cab02e1073580a6d35cd25770d49b920db94b12bb8d124361acf19a317a"
    }

    /// Set by the `privacyConfig.features` launch profile key, for one launch: a JSON object of feature names to states.
    public static let featureStatesLaunchArgument = "privacyConfigFeatureStates"

    public enum FeatureStatesError: Error, CustomStringConvertible {
        case unknownFeature(String)
        case unknownState(feature: String, state: String)

        public var description: String {
            switch self {
            case .unknownFeature(let name): return "\(name) is not a feature in the bundled privacy config."
            case .unknownState(let name, let state): return "\(name): \(state) is not a state; use enabled, disabled or internal."
            }
        }
    }

    private static let validStates: Set = [PrivacyConfigurationData.State.enabled,
                                           PrivacyConfigurationData.State.disabled,
                                           PrivacyConfigurationData.State.internal]

    /// The bundled config with this launch's feature states. A value that isn't valid crashes, so a test never runs on the wrong config.
    private static let featureStatesConfig: Data? = {
        switch Bundle.main.object(forInfoDictionaryKey: "DuckDuckGoBuildChannel") as? String {
        case "debug", "alpha", "alpha-debug", "experimental": break
#if DEBUG
        case nil: break
#endif
        default: return nil
        }
        guard let json = UserDefaults.standard.string(forKey: featureStatesLaunchArgument) else { return nil }
        do {
            let states = try JSONDecoder().decode([String: String].self, from: Data(json.utf8))
            return try bundledConfig(applying: states)
        } catch {
            fatalError("Invalid \(featureStatesLaunchArgument) \(json): \(error)")
        }
    }()

    /// The bundled config with each named feature's `state` replaced.
    public static func bundledConfig(applying states: [String: String]) throws -> Data {
        var config = try JSONSerialization.jsonObject(with: loadEmbeddedAsData()) as? [String: Any] ?? [:]
        var features = config["features"] as? [String: Any] ?? [:]
        for (name, state) in states {
            guard var feature = features[name] as? [String: Any] else { throw FeatureStatesError.unknownFeature(name) }
            guard validStates.contains(state) else { throw FeatureStatesError.unknownState(feature: name, state: state) }
            feature["state"] = state
            features[name] = feature
        }
        config["features"] = features
        return try JSONSerialization.data(withJSONObject: config)
    }
    /// When true, this launch uses the bundled config with set feature states, and ignores stored and downloaded configs.
    public static var overridesFeatureStates: Bool {
        featureStatesConfig != nil
    }

    public var embeddedDataEtag: String {
        return Constants.embeddedDataETag
    }

    public var embeddedData: Data {
        Self.featureStatesConfig ?? Self.loadEmbeddedAsData()
    }

    static var embeddedUrl: URL {
        if let url = Bundle.main.url(forResource: "ios-config", withExtension: "json") {
            return url
        }

        return Bundle.module.url(forResource: "ios-config", withExtension: "json")!
    }

    static func loadEmbeddedAsData() -> Data {
        do {
            return try Data(contentsOf: embeddedUrl)
        } catch {
            fatalError("Failed to load embedded privacy config: \(error.localizedDescription)")
        }
    }

    public init() {}
}

public extension URL {
    static let privacyConfig = URL(string: "https://staticcdn.duckduckgo.com/trackerblocking/config/v6/ios-config.json")!
}
