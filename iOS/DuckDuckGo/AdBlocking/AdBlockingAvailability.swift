//
//  AdBlockingAvailability.swift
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
import BrowserServicesKit
import DuckPlayer
import PrivacyConfig
import WebExtensions
import FeatureFlags_iOS

final class AdBlockingAvailability: AdBlockingAvailabilityProviding, ObservableObject {

    private let featureFlagger: FeatureFlagger
    private let isEnabledByUserProvider: () -> Bool
    private let nativeMessagingSupport: NativeMessagingSupport

    /// In-memory session-scoped override. Resets naturally on cold launch because
    /// it lives only on this instance, which is constructed once at app startup.
    @Published private(set) var isDisabledUntilRelaunch: Bool = false

    init(featureFlagger: FeatureFlagger,
         nativeMessagingSupport: NativeMessagingSupport = NativeMessagingSupport(),
         isEnabledByUserProvider: @escaping () -> Bool) {
        self.featureFlagger = featureFlagger
        self.nativeMessagingSupport = nativeMessagingSupport
        self.isEnabledByUserProvider = isEnabledByUserProvider
    }

    static var isFeatureSupported: Bool {
        guard #available(iOS 18.4, *) else { return false }
        return true
    }

    var isFeatureSupported: Bool {
        Self.isFeatureSupported
    }
    var isEnabledByUser: Bool { isEnabledByUserProvider() }

    var isRemotelyDisabled: Bool {
        isFeatureSupported && !featureFlagger.isFeatureOn(.adBlockingExtension)
    }

    /// The extension reads the user's ad blocking state over native messaging. Without it, the extension assumes
    /// ad blocking is on, so it must only be installed for users who have it on.
    var isAllUsersScriptsEnabled: Bool {
        nativeMessagingSupport.isSupported
            && featureFlagger.isFeatureOn(.adBlockingExtensionAllUsersScripts)
    }

    static func areAdBlockingDefaultsActive(featureFlagger: FeatureFlagger) -> Bool {
        isFeatureSupported
            && featureFlagger.isFeatureOn(.adBlockingExtensionEnabledByDefault)
    }

    var areAdBlockingDefaultsActive: Bool {
        Self.areAdBlockingDefaultsActive(featureFlagger: featureFlagger)
    }

    func disableUntilRelaunch() {
        guard !isDisabledUntilRelaunch else { return }
        isDisabledUntilRelaunch = true
        NotificationCenter.default.post(
            name: YouTubeAdBlockingStorageKeys.youTubeAdBlockingEnabledDidChangeNotification,
            object: nil
        )
    }

    func clearDisableUntilRelaunch() {
        guard isDisabledUntilRelaunch else { return }
        isDisabledUntilRelaunch = false
        NotificationCenter.default.post(
            name: YouTubeAdBlockingStorageKeys.youTubeAdBlockingEnabledDidChangeNotification,
            object: nil
        )
    }

    func shouldShowAnimation(for url: URL) -> Bool {
        isEnabled && url.isPlayableYoutubeVideoContent
    }
}
