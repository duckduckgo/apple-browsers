//
//  WebPageTranslationSettings.swift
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

import ConcurrencyExtensions
import Foundation
import PrivacyConfig

/// Remote config for web page translation, read from the top-level `pageTranslation` feature that
/// also gates the C-S-S script. Settings fall back to defaults when absent or malformed.
struct WebPageTranslationSettings {

    private enum Constants {
        static let sampleLengthKey = "sampleLength"
        static let defaultSampleLength = 4096
        static let batchCharacterLimitKey = "batchCharacterLimit"
        static let defaultBatchCharacterLimit = 2000
        static let bannerDelayKey = "bannerDelayMilliseconds"
        static let defaultBannerDelay = 500
        static let bannerDismissDelayKey = "bannerDismissDelayMilliseconds"
        static let defaultBannerDismissDelay = 5000
    }

    private let configManager: PrivacyConfigurationManaging

    init(privacyConfigurationManager: PrivacyConfigurationManaging) {
        self.configManager = privacyConfigurationManager
    }

    /// How many characters of the page's text language detection reads (default 4096).
    var sampleLength: Int {
        int(forKey: Constants.sampleLengthKey, atLeast: 1) ?? Constants.defaultSampleLength
    }

    /// How many characters of text a translation batch holds at most (default 2000).
    var batchCharacterLimit: Int {
        int(forKey: Constants.batchCharacterLimitKey, atLeast: 1) ?? Constants.defaultBatchCharacterLimit
    }

    /// How long the banner waits after the page loads, so a page that redirects at once doesn't flash it
    /// (default 500 ms; 0 shows it at once).
    var bannerDelayMilliseconds: Int {
        int(forKey: Constants.bannerDelayKey, atLeast: 0) ?? Constants.defaultBannerDelay
    }

    static func waitForBannerDelay(milliseconds: Int) async {
        guard milliseconds > 0 else { return }
        try? await Task.sleep(interval: TimeInterval(milliseconds) / 1000)
    }

    /// How long the translation offer stays before it closes on its own (default 5000 ms).
    var bannerDismissDelayMilliseconds: Int {
        int(forKey: Constants.bannerDismissDelayKey, atLeast: 1) ?? Constants.defaultBannerDismissDelay
    }

    /// Nil when the setting is absent, not an integer, or below `minimum`.
    private func int(forKey key: String, atLeast minimum: Int) -> Int? {
        guard let value = configManager.privacyConfig.settings(for: .pageTranslation)[key] as? Int,
                value >= minimum else {
            return nil
        }
        return value
    }

    /// False on sites in the feature's exceptions, the only per-site rule the C-S-S script follows:
    /// it runs without a config entry and on sites with protections off.
    func isEnabled(forDomain domain: String?) -> Bool {
        !configManager.privacyConfig.isInExceptionList(domain: domain, forFeature: .pageTranslation)
    }
}
