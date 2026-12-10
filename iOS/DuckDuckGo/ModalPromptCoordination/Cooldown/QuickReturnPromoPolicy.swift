//
//  QuickReturnPromoPolicy.swift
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

import Foundation
import FeatureFlags_iOS
import PrivacyConfig

/// Keeps launch modals away when the user comes back soon after leaving, for example after copying a password
/// in another app. Measured from the stored last background date, so it also holds after the system closed the app.
struct QuickReturnPromoPolicy {

    private enum Constants {
        static let defaultMinTimeAway: TimeInterval = 30 * 60
        static let minTimeAwaySecondsKey = "minTimeAwaySeconds"
    }

    let featureFlagger: FeatureFlagger
    let privacyConfigurationManager: PrivacyConfigurationManaging
    let lastBackgroundDate: () -> Date?
    var now: () -> Date = Date.init

    var isQuickReturn: Bool {
        guard featureFlagger.isFeatureOn(for: FeatureFlag.skipPromosOnQuickReturn),
              let lastBackgroundDate = lastBackgroundDate() else { return false }
        return (0..<minTimeAway).contains(now().timeIntervalSince(lastBackgroundDate))
    }

    /// Read from the `skipPromosOnQuickReturn` subfeature settings, falling back to the default when absent or malformed.
    private var minTimeAway: TimeInterval {
        guard let json = privacyConfigurationManager.privacyConfig.settings(for: iOSBrowserConfigSubfeature.skipPromosOnQuickReturn),
              let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = dict[Constants.minTimeAwaySecondsKey] as? NSNumber,
              value.doubleValue > 0 else {
            return Constants.defaultMinTimeAway
        }
        return value.doubleValue
    }
}
