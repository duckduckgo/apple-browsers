//
//  SubscriptionUndoCancellationInstrumentationSpy.swift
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
import Subscription
@testable import DuckDuckGo

final class SubscriptionUndoCancellationInstrumentationSpy: SubscriptionUndoCancellationInstrumenting {
    private(set) var shownCount = 0
    private(set) var tappedProductIDs: [String] = []
    private(set) var finishedResults: [Result<AppStorePurchaseFlow.TransactionJWS, AppStorePurchaseFlowError>] = []
    private(set) var inAppRefreshedSubscriptions: [DuckDuckGoSubscription] = []
    private(set) var storeFallbackSubscriptions: [DuckDuckGoSubscription?] = []

    func keepSubscriptionShown(subscription: DuckDuckGoSubscription) { shownCount += 1 }
    func keepSubscriptionTapped(subscription: DuckDuckGoSubscription, productID: String) { tappedProductIDs.append(productID) }
    func keepSubscriptionFinished(with result: Result<AppStorePurchaseFlow.TransactionJWS, AppStorePurchaseFlowError>) { finishedResults.append(result) }
    func inAppPurchaseRefreshed(subscription: DuckDuckGoSubscription) { inAppRefreshedSubscriptions.append(subscription) }
    func storeFallbackFinished(subscription: DuckDuckGoSubscription?) { storeFallbackSubscriptions.append(subscription) }
}
