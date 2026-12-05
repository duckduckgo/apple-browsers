//
//  GPCNativeAPIDecider.swift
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

import BrowserServicesKit
import FeatureFlags_iOS
import Foundation
import PrivacyConfig

/// Decides whether a navigation sends GPC through WebKit's `WKWebpagePreferences.globalPrivacyControlEnabled`
/// instead of the `Sec-GPC` header, and which value it sends.
struct GPCNativeAPIDecider {

    let featureFlagger: FeatureFlagger
    let privacyConfigurationManager: PrivacyConfigurationManaging
    let appSettings: AppSettings

    func shouldUseNativeGPCAPI() -> Bool {
        guard featureFlagger.isFeatureOn(.gpcApiMigration) else { return false }
        if #available(iOS 27.0, *) {
            return true
        }
        return false
    }

    /// Same rule that decides whether `GPCRequestFactory` adds the `Sec-GPC` header.
    func isGPCEnabled(for url: URL) -> Bool {
        let config = privacyConfigurationManager.privacyConfig
        return appSettings.sendDoNotSell
            && config.isEnabled(featureKey: .gpc)
            && GPCRequestFactory().isGPCEnabled(url: url, config: config)
    }
}
