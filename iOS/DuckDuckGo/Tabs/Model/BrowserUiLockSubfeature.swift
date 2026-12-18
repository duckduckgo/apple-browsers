//
//  BrowserUiLockSubfeature.swift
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
import Common
import FeatureFlags_iOS
import Foundation
import PrivacyConfig
import UserScript
import WebKit

protocol BrowserUiLockSubfeatureDelegate: AnyObject {
    @MainActor
    func browserUiLockSubfeature(_ subfeature: BrowserUiLockSubfeature, didChangeLocked isLocked: Bool)
}

/// Receives `uiLockChanged` from the content-scope-scripts `browserUiLock` feature, which reports
/// pages that handle their own vertical gestures (games, Shorts-style feeds) so browser gestures
/// such as pull-to-refresh don't fight them.
final class BrowserUiLockSubfeature: NSObject, Subfeature {

    static let featureNameValue = PrivacyFeature.browserUiLock.rawValue

    let messageOriginPolicy: MessageOriginPolicy = .all
    let featureName: String = BrowserUiLockSubfeature.featureNameValue
    weak var broker: UserScriptMessageBroker?
    weak var delegate: BrowserUiLockSubfeatureDelegate?

    func with(broker: UserScriptMessageBroker) {
        self.broker = broker
    }

    func handler(forMethodNamed methodName: String) -> Handler? {
        guard methodName == "uiLockChanged" else { return nil }
        return uiLockChanged
    }

    @MainActor
    func reset() {
        delegate?.browserUiLockSubfeature(self, didChangeLocked: false)
    }

    @MainActor
    private func uiLockChanged(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard original.frameInfo.isMainFrame,
              let payload = params as? [String: Any],
              let isLocked = payload["locked"] as? Bool else { return nil }
        delegate?.browserUiLockSubfeature(self, didChangeLocked: isLocked)
        return nil
    }
}

struct BrowserUiLockConfigPatch: CustomisedPrivacyConfigurationJSONGenerating {
    let base: CustomisedPrivacyConfigurationJSONGenerating
    private let isDetectionEnabled: () -> Bool

    /// Whether pages are asked to report that they handle their own vertical gestures. Read this on the main thread.
    static func isDetectionEnabled(featureFlagger: FeatureFlagger,
                                   devicePlatform: DevicePlatformProviding.Type = DevicePlatform.self) -> Bool {
        devicePlatform.isIphone && featureFlagger.isFeatureOn(.hideToolbarsMenuItem)
    }

    /// Reads the flag each time the configuration is generated, which must then happen on the main thread.
    init(base: CustomisedPrivacyConfigurationJSONGenerating,
         featureFlagger: FeatureFlagger,
         devicePlatform: DevicePlatformProviding.Type = DevicePlatform.self) {
        self.init(base: base, isDetectionEnabled: { Self.isDetectionEnabled(featureFlagger: featureFlagger, devicePlatform: devicePlatform) })
    }

    /// For a configuration generated off the main thread, from a value read beforehand.
    init(base: CustomisedPrivacyConfigurationJSONGenerating, isDetectionEnabled: Bool) {
        self.init(base: base, isDetectionEnabled: { isDetectionEnabled })
    }

    private init(base: CustomisedPrivacyConfigurationJSONGenerating, isDetectionEnabled: @escaping () -> Bool) {
        self.base = base
        self.isDetectionEnabled = isDetectionEnabled
    }

    private static let cache: NSCache<NSData, NSData> = {
        let cache = NSCache<NSData, NSData>()
        cache.countLimit = 1
        return cache
    }()

    var privacyConfiguration: Data? {
        guard let config = base.privacyConfiguration else { return nil }
        guard isDetectionEnabled() else { return config }
        if let cached = Self.cache.object(forKey: config as NSData) {
            return cached as Data
        }
        let featuresKey = PrivacyConfigurationData.CodingKeys.features.rawValue
        guard var json = (try? JSONSerialization.jsonObject(with: config)) as? [String: Any],
              var features = json[featuresKey] as? [String: Any] else { return config }
        let lockKey = BrowserUiLockSubfeature.featureNameValue
        var lock = features[lockKey] as? [String: Any] ?? [:]
        lock["state"] = PrivacyConfigurationData.State.enabled
        features[lockKey] = lock
        json[featuresKey] = features
        guard let patched = try? JSONSerialization.data(withJSONObject: json) else { return config }
        Self.cache.setObject(patched as NSData, forKey: config as NSData)
        return patched
    }
}
