//
//  SubscriptionDebugSettings.swift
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

/// The debug overrides of the App Store products offered by the subscription flows.
///
/// The overrides apply only to internal users on the staging environment.
@_spi(SubscriptionDebug)
public struct SubscriptionDebugSettings {

    private let userDefaults: UserDefaults

    /// Creates the settings.
    /// - Parameter userDefaults: The user defaults the subscription is created with.
    public init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
    }

    /// The storefront region the products are loaded for, or `nil` to use the App Store storefront.
    public var storefrontRegionOverride: SubscriptionRegion? {
        get { userDefaults.storefrontRegionOverride }
        nonmutating set { userDefaults.storefrontRegionOverride = newValue }
    }

    /// Whether the flows behave as if the App Store returned no subscription products.
    public var noSubscriptionProductsOverride: Bool {
        get { userDefaults.noSubscriptionProductsOverride }
        nonmutating set { userDefaults.noSubscriptionProductsOverride = newValue }
    }
}
