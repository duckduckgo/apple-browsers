//
//  SubscriptionManager+StandardConfiguration.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import AppKitExtensions

import Foundation
import Subscription
import Common
import FoundationExtensions
import PixelKit
import WideEvent
import PrivacyConfig
import FeatureFlags_macOS
import Networking
import os.log

extension SubscriptionFactory {

    /// Builds the subscription stack of a macOS helper agent, to be used only in the dependencies tree root.
    /// - Parameters:
    ///   - role: The agent, `.vpnAgent` or `.pirAgent`.
    ///   - keychainType: The keychain holding the token container.
    ///   - environment: The subscription environment.
    ///   - userDefaults: The user defaults for the subscription state.
    ///   - pixelHandlingSource: The process reported with the subscription pixels.
    /// - Returns: The subscription manager.
    static func makeHelperSubscriptionManager(role: SubscriptionConfiguration.Role,
                                              keychainType: KeychainType,
                                              environment: SubscriptionEnvironment,
                                              userDefaults: UserDefaults,
                                              pixelHandlingSource: SubscriptionPixelHandler.Source) -> DefaultSubscriptionManager {
        let wideEvent: WideEventManaging = WideEvent(isDevMode: !BuildFlags.isProductionBuild,
                                                     featureFlagProvider: StaticWideEventFeatureFlagProvider())
        return make(SubscriptionConfiguration(environment: environment,
                                              role: role,
                                              keychainType: keychainType,
                                              userDefaults: userDefaults,
                                              userAgent: UserAgent.duckDuckGoUserAgent(),
                                              pixelHandler: SubscriptionPixelHandler(source: pixelHandlingSource, pixelKit: PixelKit.shared),
                                              wideEvent: wideEvent))
    }
}

private struct StaticWideEventFeatureFlagProvider: WideEventFeatureFlagProviding {
    func isEnabled(_ flag: WideEventFeatureFlag) -> Bool {
        // There are no flags defined currently, but please replace this with a switch statement when a new flag is added.
        return true
    }
}
