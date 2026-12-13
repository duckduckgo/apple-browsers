//
//  DebugOptionCatalog.swift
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

#if DEBUG

import Configuration
import LaunchProfile
import PrivacyConfig

/// Register each live setting or feature group here. Keep the store bindings in LiveDebugSetting+Feature.swift.
@MainActor
struct DebugOptionCatalog {
    private let settings: [LiveDebugSetting]
    private let settingsByKey: [String: LiveDebugSetting]
    private let internalUserDecider: InternalUserDecider

    init(idleReturn: IdleReturnEligibilityManaging,
         featureFlagger: FeatureFlagger,
         configurationURLs: CustomConfigurationURLProviding) {
        var settings: [LiveDebugSetting] = []
        settings.append(.idleReturnThreshold(idleReturn))
        settings += LiveDebugSetting.featureFlags(featureFlagger)
        settings += LiveDebugSetting.configurationURLs(configurationURLs)

        self.settings = settings
        self.settingsByKey = Dictionary(settings.map { ($0.key, $0) }) { first, _ in
            preconditionFailure("Live debug setting \"\(first.key)\" is declared twice.")
        }
        self.internalUserDecider = featureFlagger.internalUserDecider
    }

    var descriptors: [LaunchProfileValue] {
        let isInternalUser = internalUserDecider.isInternalUser
        return settings.map { $0.descriptor(isInternalUser: isInternalUser) }
    }

    var overrides: [String: LaunchProfileValue] {
        let isInternalUser = internalUserDecider.isInternalUser
        var result: [String: LaunchProfileValue] = [:]
        for setting in settings where setting.isAvailable(isInternalUser: isInternalUser) {
            let value = setting.readOverride()
            if value != .null { result[setting.key] = value }
        }
        return result
    }

    enum LookupError: String, Error {
        case unknownKey
        case requiresInternalUser
    }

    /// Recheck access on every request because Internal User can change while the server runs.
    func setting(for key: String) throws -> LiveDebugSetting {
        guard let setting = settingsByKey[key] else { throw LookupError.unknownKey }
        guard setting.isAvailable(isInternalUser: internalUserDecider.isInternalUser) else { throw LookupError.requiresInternalUser }
        return setting
    }
}

#endif
