//
//  WinBackOfferFeatureFlagger.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import Combine
import Foundation
import PrivacyConfig
import Subscription
import FeatureFlags_iOS

/// Feature flag provider for the Win-back offer.
/// 
/// Uses `FeatureFlagger` to check if the Win-back offer feature is enabled.
final class WinBackOfferFeatureFlagger: WinBackOfferFeatureFlagProvider {
    private let featureFlagger: FeatureFlagger

    public var isWinBackOfferFeatureEnabled: Bool {
        featureFlagger.isFeatureOn(.winBackOffer)
    }

    public var updatesPublisher: AnyPublisher<Void, Never> {
        featureFlagger.updatesPublisher
    }

    public init(featureFlagger: FeatureFlagger) {
        self.featureFlagger = featureFlagger
    }
}
