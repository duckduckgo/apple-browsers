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

extension DefaultSubscriptionManager {
    // Init the SubscriptionManager using the standard dependencies and configuration, to be used only in the dependencies tree root
    public convenience init(keychainType: KeychainType,
                            environment: SubscriptionEnvironment,
                            featureFlagger: FeatureFlagger? = nil,
                            userDefaults: UserDefaults,
                            pixelHandlingSource: SubscriptionPixelHandler.Source,
                            source: KeychainErrorSource) {

        let pixelHandler: SubscriptionPixelHandling = SubscriptionPixelHandler(source: pixelHandlingSource, pixelKit: PixelKit.shared)
        let keychainManager = KeychainManager(attributes: SubscriptionTokenKeychainStorage.defaultAttributes(keychainType: keychainType), pixelHandler: pixelHandler)
        let authService = DefaultOAuthService(baseURL: environment.authEnvironment.url,
                                              apiService: APIServiceFactory.makeAPIServiceForAuthV2(withUserAgent: UserAgent.duckDuckGoUserAgent()))
        let tokenStorage = SubscriptionTokenKeychainStorage(keychainManager: keychainManager,
                                                              userDefaults: userDefaults) { accessType, error in
            PixelKit.fire(SubscriptionErrorPixel.subscriptionKeychainAccessError(accessType: accessType,
                                                                             accessError: error,
                                                                             source: source,
                                                                             authVersion: KeychainErrorAuthVersion.v2),
                          frequency: .legacyDailyAndCount)
        }

        let featureFlagProvider: WideEventFeatureFlagProviding = featureFlagger.map {
            WideEventFeatureFlagAdapter(featureFlagger: $0)
        } ?? StaticWideEventFeatureFlagProvider()

        let buildType = StandardApplicationBuildType()
        let wideEvent: WideEventManaging = WideEvent(useMockRequests: buildType.isDebugBuild || buildType.isReviewBuild || buildType.isAlphaBuild,
                                                     featureFlagProvider: featureFlagProvider)
        let isAuthV2WideEventEnabled = {
#if DEBUG
            return true
#else
            return environment.serviceEnvironment == .production
#endif
        }
        let authV2RefreshInstrumentation = DefaultAuthV2TokenRefreshInstrumentation(wideEvent: wideEvent,
                                                                                    isFeatureEnabled: isAuthV2WideEventEnabled,
                                                                                    process: SubscriptionProcess(source))
        let authClient = DefaultOAuthClient(tokensStorage: tokenStorage,
                                            authService: authService,
                                            refreshEventMapping: authV2RefreshInstrumentation.eventMapping)
        var apiServiceForSubscription = APIServiceFactory.makeAPIServiceForSubscription(withUserAgent: UserAgent.duckDuckGoUserAgent())
        let subscriptionEndpointService = DefaultSubscriptionEndpointService(apiService: apiServiceForSubscription,
                                                                               baseURL: environment.serviceEnvironment.url)
        apiServiceForSubscription.authorizationRefresherCallback = { _ in

            guard let tokenContainer = try? tokenStorage.getTokenContainer() else {
                Logger.subscriptionTokensManagement.error("Unauthorized response, but no current token can be read to refresh")
                throw OAuthClientError.internalError("Missing refresh token")
            }

            if tokenContainer.decodedAccessToken.isExpired() {
                Logger.subscriptionTokensManagement.log("Unauthorized response with an expired access token, refreshing it")
                let tokens = try await authClient.getTokens(policy: .localForceRefresh, trigger: .backend)
                return tokens.accessToken
            } else {
                Logger.subscriptionTokensManagement.log("Unauthorized response with an unexpired access token, retrying with it")
                return tokenContainer.accessToken
            }
        }
        let subscriptionFeatureFlagger: FeatureFlaggerMapping<SubscriptionFeatureFlags> = FeatureFlaggerMapping { feature in
            guard let featureFlagger else {
                // With no featureFlagger provided there is no gating of features
                return feature.defaultState
            }

            switch feature {
            case .useSubscriptionUSARegionOverride:
                return (featureFlagger.internalUserDecider.isInternalUser &&
                        environment.serviceEnvironment == .staging &&
                        userDefaults.storefrontRegionOverride == .usa)
            case .useSubscriptionROWRegionOverride:
                return (featureFlagger.internalUserDecider.isInternalUser &&
                        environment.serviceEnvironment == .staging &&
                        userDefaults.storefrontRegionOverride == .restOfWorld)
            case .useSubscriptionNoProductsOverride:
                return (featureFlagger.internalUserDecider.isInternalUser &&
                        environment.serviceEnvironment == .staging &&
                        userDefaults.noSubscriptionProductsOverride)
            }
        }
        let isInternalUserEnabled = { featureFlagger?.internalUserDecider.isInternalUser ?? false }

        let pendingTransactionHandler = DefaultPendingTransactionHandler(userDefaults: userDefaults,
                                                                         pixelHandler: pixelHandler)
        self.init(storePurchaseManager: DefaultStorePurchaseManager(subscriptionFeatureMappingCache: subscriptionEndpointService,
                                                                    subscriptionFeatureFlagger: subscriptionFeatureFlagger,
                                                                    pendingTransactionHandler: pendingTransactionHandler),
                  oAuthClient: authClient,
                  userDefaults: userDefaults,
                  subscriptionEndpointService: subscriptionEndpointService,
                  subscriptionEnvironment: environment,
                  pixelHandler: pixelHandler,
                  isInternalUserEnabled: isInternalUserEnabled,
                  authV2TokenRefreshInstrumentation: authV2RefreshInstrumentation)
    }
}

private struct StaticWideEventFeatureFlagProvider: WideEventFeatureFlagProviding {
    func isEnabled(_ flag: WideEventFeatureFlag) -> Bool {
        // There are no flags defined currently, but please replace this with a switch statement when a new flag is added.
        return true
    }
}

private extension SubscriptionProcess {
    init(_ source: KeychainErrorSource) {
        switch source {
        case .browser: self = .mainApp
        case .vpn: self = .macosVPNAgent
        case .pir: self = .macosPIRAgent
        }
    }
}
