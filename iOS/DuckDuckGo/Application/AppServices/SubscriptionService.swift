//
//  SubscriptionService.swift
//  DuckDuckGo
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

import Subscription
import Combine
import BrowserServicesKit
import PrivacyConfig
import WebKit
import Core
import WKAbstractions

final class SubscriptionService {

    let subscriptionFeatureAvailability: DefaultSubscriptionFeatureAvailability
    private let subscriptionManager = AppDependencyProvider.shared.subscriptionManager
    private let tenantSessionProvisioner = AppDependencyProvider.shared.tenantSessionProvisioner
    private var cancellables: Set<AnyCancellable> = []

    init(application: UIApplication = UIApplication.shared,
         privacyConfigurationManager: PrivacyConfigurationManaging,
         featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger) {
        subscriptionFeatureAvailability = DefaultSubscriptionFeatureAvailability(
                    privacyConfigurationManager: privacyConfigurationManager,
                    purchasePlatform: .appStore,
                    featureFlagProvider: SubscriptionPageFeatureFlagAdapter(featureFlagger: featureFlagger)
                )
        Task { [subscriptionManager, tenantSessionProvisioner] in
            await subscriptionManager.loadInitialData()
            await tenantSessionProvisioner?.provisionIfNeeded()
        }
    }

    // MARK: - Resume

    func resume() {
        Task { [subscriptionManager, tenantSessionProvisioner] in
            await subscriptionManager.restoreMissingTokenIfPossible()
            await tenantSessionProvisioner?.provisionIfNeeded()
        }
    }
}
