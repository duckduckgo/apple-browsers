//
//  SubscriptionWebViewAllowedDomainsProvider.swift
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

import Foundation
import PrivacyConfig

public struct SubscriptionWebViewAllowedDomainsProvider {

    private let privacyConfigurationManager: PrivacyConfigurationManaging

    public init(privacyConfigurationManager: PrivacyConfigurationManaging) {
        self.privacyConfigurationManager = privacyConfigurationManager
    }

    public var additionalAllowedDomains: [String] {
        let privacyConfig = privacyConfigurationManager.privacyConfig
        guard privacyConfig.isSubfeatureEnabled(PrivacyProSubfeature.subscriptionWebViewAllowedDomains),
              let settingsString = privacyConfig.settings(for: PrivacyProSubfeature.subscriptionWebViewAllowedDomains),
              let settingsData = settingsString.data(using: .utf8),
              let settings = try? JSONDecoder().decode(Settings.self, from: settingsData) else {
            return []
        }
        return settings.additionalAllowedDomains ?? []
    }

    private struct Settings: Decodable {
        let additionalAllowedDomains: [String]?
    }
}
