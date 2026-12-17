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
/// `now` is when the foreground began, so time spent on authentication doesn't count as time away.
struct QuickReturnPromoPolicy {

    private enum Constants {
        static let defaultMinTimeAway: TimeInterval = 30 * 60
    }

    private struct Settings: Decodable {
        let minTimeAwaySeconds: Double?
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
              let settings = try? JSONDecoder().decode(Settings.self, from: Data(json.utf8)),
              let value = settings.minTimeAwaySeconds, value > 0 else {
            return Constants.defaultMinTimeAway
        }
        return value
    }
}
