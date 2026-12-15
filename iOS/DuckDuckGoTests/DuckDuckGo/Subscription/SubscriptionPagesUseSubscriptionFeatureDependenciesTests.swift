//
//  SubscriptionPagesUseSubscriptionFeatureDependenciesTests.swift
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

import Testing
@_spi(Testing) import WideEvent
@testable import DuckDuckGo
@_spi(Testing) @testable import Subscription

@MainActor
@Suite("Subscription pages use subscription feature dependencies")
struct SubscriptionPagesUseSubscriptionFeatureDependenciesTests {

    private let subscriptionManager: SubscriptionManagerMock = {
        let manager = SubscriptionManagerMock()
        manager.resultStorePurchaseManager = StorePurchaseManagerMock()
        return manager
    }()
    private let wideEvent = WideEventMock()

    private func makeDependencies() -> SubscriptionPagesUseSubscriptionFeatureDependencies {
        SubscriptionPagesUseSubscriptionFeatureDependencies.make(subscriptionManager: subscriptionManager, wideEvent: wideEvent)
    }

    @available(iOS 16, macOS 13, *)
    @Test("smoke test: make builds the chain from the default App Store flow types", .timeLimit(.minutes(1)))
    func makeBuildsDefaultChainSmokeTest() {
        let dependencies = makeDependencies()

        #expect((dependencies.pendingTransactionHandler as AnyObject) === (subscriptionManager.pendingTransactionHandler as AnyObject))
        #expect(dependencies.appStoreRestoreFlow is DefaultAppStoreRestoreFlow)
        #expect(dependencies.appStorePurchaseFlow is DefaultAppStorePurchaseFlow)
    }
}
