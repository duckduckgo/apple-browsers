//
//  AppPrivacyConfigurationDataProvider.swift
//  Core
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
        public static let embeddedDataETag = "\"fc6f555c8fc1c1c9c1c5da9a1f5d6001\""
        public static let embeddedDataSHA = "162254832b367af034effb963a82529a74bd2dde4621fbe26c46cf4b121ead0e"
    }

#if DEBUG || ALPHA
    public enum EnvironmentKeys {
        /// Used for automated testing to allow overriding Privacy Config with a local file
        public static let testPrivacyConfigPath = "TEST_PRIVACY_CONFIG_PATH"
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
#endif

    /// When true, this launch uses the bundled config with set feature states, and ignores stored and downloaded configs.
    public static var overridesFeatureStates: Bool {
#if DEBUG || ALPHA
        return featureStatesConfig != nil
#else
        return false
#endif
    }

    public var embeddedDataEtag: String {
        return Constants.embeddedDataETag
    }

    public var embeddedData: Data {
#if DEBUG || ALPHA
        if let featureStatesConfig = Self.featureStatesConfig {
            return featureStatesConfig
        }
#endif
        return Self.loadEmbeddedAsData()
    }

    static var embeddedUrl: URL {
        if let url = Bundle.main.url(forResource: "ios-config", withExtension: "json") {
            return url
        }

        return Bundle(for: self).url(forResource: "ios-config", withExtension: "json")!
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
