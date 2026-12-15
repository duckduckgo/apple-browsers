//
//  MockSubscriptionUserScriptHandler.swift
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

import UserScript
import WebKit

final class MockSubscriptionUserScriptHandler: SubscriptionUserScriptHandling {

    init() {}

    var handshakeCallCount = 0
    var subscriptionDetailsCallCount = 0
    var getAuthAccessTokenCallCount = 0
    var getFeatureConfigCallCount = 0
    var backToSettingsCallCount = 0
    var openSubscriptionActivationCallCount = 0
    var openSubscriptionPurchaseCallCount = 0
    var openSubscriptionUpgradeCallCount = 0

    // Parameter tracking
    var lastOpenSubscriptionPurchaseParams: Any?
    var lastOpenSubscriptionPurchaseMessage: (any UserScriptMessage)?
    var lastOpenSubscriptionUpgradeParams: Any?
    var lastOpenSubscriptionUpgradeMessage: (any UserScriptMessage)?

    // Setter method tracking
    var lastSetBroker: UserScriptMessagePushing?
    var lastSetWebView: WKWebView?
    var lastSetUserScript: SubscriptionUserScript?

    var handshake: (Any, any UserScriptMessage) async throws -> SubscriptionUserScript.DataModel.HandshakeResponse = { _, _ in .init(availableMessages: [.subscriptionDetails, .getAuthAccessToken, .getFeatureConfig, .backToSettings, .openSubscriptionActivation, .openSubscriptionPurchase, .openSubscriptionUpgrade, .authUpdate], platform: .ios) }
    var subscriptionDetails: (Any, any UserScriptMessage) async throws -> SubscriptionUserScript.DataModel.SubscriptionDetails = { _, _ in .notSubscribed }
    var getAuthAccessToken: (Any, any UserScriptMessage) async throws -> SubscriptionUserScript.DataModel.GetAuthAccessTokenResponse = { _, _ in .init(accessToken: "mock_token") }
    var getFeatureConfig: (Any, any UserScriptMessage) async throws -> SubscriptionUserScript.DataModel.GetFeatureConfigurationResponse = { _, _ in .init() }
    var backToSettings: (Any, any UserScriptMessage) async throws -> Encodable? = { _, _ in nil }
    var openSubscriptionActivation: (Any, any UserScriptMessage) async throws -> Encodable? = { _, _ in nil }
    var openSubscriptionPurchase: (Any, any UserScriptMessage) async throws -> Encodable? = { _, _ in nil }

    func handshake(params: Any, message: any UserScriptMessage) async throws -> SubscriptionUserScript.DataModel.HandshakeResponse {
        handshakeCallCount += 1
        return try await handshake(params, message)
    }

    func subscriptionDetails(params: Any, message: any UserScriptMessage) async throws -> SubscriptionUserScript.DataModel.SubscriptionDetails {
        subscriptionDetailsCallCount += 1
        return try await subscriptionDetails(params, message)
    }

    func getAuthAccessToken(params: Any, message: any UserScriptMessage) async throws -> SubscriptionUserScript.DataModel.GetAuthAccessTokenResponse {
        getAuthAccessTokenCallCount += 1
        return try await getAuthAccessToken(params, message)
    }

    func getFeatureConfig(params: Any, message: any UserScriptMessage) async throws -> SubscriptionUserScript.DataModel.GetFeatureConfigurationResponse {
        getFeatureConfigCallCount += 1
        return try await getFeatureConfig(params, message)
    }

    func backToSettings(params: Any, message: any UserScriptMessage) async throws -> Encodable? {
        backToSettingsCallCount += 1
        return try await backToSettings(params, message)
    }

    func openSubscriptionActivation(params: Any, message: any UserScriptMessage) async throws -> Encodable? {
        openSubscriptionActivationCallCount += 1
        return try await openSubscriptionActivation(params, message)
    }

    func openSubscriptionPurchase(params: Any, message: any UserScriptMessage) async throws -> Encodable? {
        openSubscriptionPurchaseCallCount += 1
        lastOpenSubscriptionPurchaseParams = params
        lastOpenSubscriptionPurchaseMessage = message
        return try await openSubscriptionPurchase(params, message)
    }

    func openSubscriptionUpgrade(params: Any, message: any UserScriptMessage) async throws -> (any Encodable)? {
        openSubscriptionUpgradeCallCount += 1
        lastOpenSubscriptionUpgradeParams = params
        lastOpenSubscriptionUpgradeMessage = message
        return nil
    }

    func setBroker(_ broker: any Subscription.UserScriptMessagePushing) {
        lastSetBroker = broker
    }

    func setWebView(_ webView: WKWebView?) {
        lastSetWebView = webView
    }

    func setUserScript(_ userScript: Subscription.SubscriptionUserScript) {
        lastSetUserScript = userScript
    }
}
