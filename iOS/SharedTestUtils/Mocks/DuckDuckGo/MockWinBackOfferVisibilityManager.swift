//
//  MockWinBackOfferVisibilityManager.swift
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
import Subscription

final class MockWinBackOfferVisibilityManager: WinBackOfferVisibilityManaging {
    var isOfferAvailable = false
    var shouldShowUrgencyMessage = false
    var shouldShowLaunchMessage = false
    var didDismissUrgencyMessage = false
    let offerStateSubject = PassthroughSubject<Void, Never>()
    var offerStateUpdates: AnyPublisher<Void, Never> { offerStateSubject.eraseToAnyPublisher() }

    var lastReceivedLaunchMessagePresented = false
    var lastReceivedOfferRedeemed = false

    func setLaunchMessagePresented(_ newValue: Bool) {
        lastReceivedLaunchMessagePresented = newValue
    }

    func setOfferRedeemed(_ newValue: Bool) {
        lastReceivedOfferRedeemed = newValue
    }
}
