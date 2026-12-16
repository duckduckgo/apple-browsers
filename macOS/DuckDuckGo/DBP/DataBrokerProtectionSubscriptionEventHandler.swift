//
//  DataBrokerProtectionSubscriptionEventHandler.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import Subscription
import DataBrokerProtection_macOS
import DataBrokerProtectionCore
import PixelKit
import Common
import FoundationExtensions
import Networking
import os.log

final class DataBrokerProtectionSubscriptionEventHandler {

    private let authenticationManager: DataBrokerProtectionAuthenticationManaging
    private let featureDisabler: DataBrokerProtectionFeatureDisabling
    private let pixelHandler: EventMapping<DataBrokerProtectionMacOSPixels>
    private let subscriptionStatusProvider: any SubscriptionStatusProviding
    private var cancellables = Set<AnyCancellable>()

    init(featureDisabler: DataBrokerProtectionFeatureDisabling,
         authenticationManager: DataBrokerProtectionAuthenticationManaging,
         subscriptionStatusProvider: any SubscriptionStatusProviding,
         pixelHandler: EventMapping<DataBrokerProtectionMacOSPixels>) {
        self.featureDisabler = featureDisabler
        self.authenticationManager = authenticationManager
        self.pixelHandler = pixelHandler
        self.subscriptionStatusProvider = subscriptionStatusProvider
    }

    func registerForSubscriptionAccountManagerEvents() {
        subscriptionStatusProvider.observeSubscriptionUpdates { [weak self] update in
            switch update.event {
            case .authenticationChanged where !update.isAuthenticated:
                self?.featureDisabler.disableAndDelete()
            case .entitlementsChanged:
                let hasEntitlements = update.entitlements.contains(.dataBrokerProtection)
                Task { [weak self] in
                    await self?.entitlementsDidChange(hasEntitlements: hasEntitlements)
                }
            default:
                break
            }
        }
        .store(in: &cancellables)
    }

    @MainActor
    private func entitlementsDidChange(hasEntitlements: Bool) async {
        if hasEntitlements {
            pixelHandler.fire(.entitlementCheckValid)
        } else {
            pixelHandler.fire(.entitlementCheckInvalid)
            featureDisabler.disableAndDelete()
        }
    }
}
