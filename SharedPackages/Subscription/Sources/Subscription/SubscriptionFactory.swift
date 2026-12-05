//
//  SubscriptionFactory.swift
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

import Common
import Foundation
import Networking
import os.log
import WideEvent

/// What a process needs to build its subscription stack.
public struct SubscriptionConfiguration {

    /// The process the subscription stack runs in. It decides what is built.
    public enum Role {
        /// The browser. Builds StoreKit, the backup token and token recovery.
        case mainApp
        /// The iOS VPN packet tunnel extension.
        case vpnAppExtension
        /// The macOS VPN menu bar agent.
        case vpnAgent
        /// The macOS personal information removal background agent.
        case pirAgent
        /// The macOS VPN system extension.
        /// - Parameters:
        ///   - tokenStorage: Where the extension keeps its token container.
        ///   - serviceEnvironment: The service environment the VPN uses, read on every request.
        case vpnSystemExtension(tokenStorage: any AuthTokenStoring,
                                serviceEnvironment: () -> SubscriptionEnvironment.ServiceEnvironment)
    }

    /// The subscription environment.
    public var environment: SubscriptionEnvironment
    /// The process the stack runs in.
    public var role: Role
    /// The keychain holding the token containers. Not used by `.vpnSystemExtension`, which brings its own storage.
    public var keychainType: KeychainType
    /// The user defaults for the subscription state.
    public var userDefaults: UserDefaults
    /// The user agent of the subscription and auth requests.
    public var userAgent: String
    /// Receives the subscription pixels.
    public var pixelHandler: SubscriptionPixelHandling
    /// Records the subscription wide events.
    public var wideEvent: WideEventManaging
    /// The feature flags and settings the stack reads while it runs.
    public var features: SubscriptionFeatures
    /// Decides the monthly free trial eligibility, or nil for the default decider. Used by `.mainApp`.
    public var monthlyFreeTrialDecider: (any MonthlyFreeTrialDeciding)?
    /// Whether a token refresh failure should be left out of the refresh wide event.
    public var shouldSuppressTokenRefreshFailure: () -> Bool
    /// Whether the VPN is connected, reported with the refresh wide event, or nil when unknown.
    public var isVPNConnected: () -> Bool?

    /// - Parameters:
    ///   - environment: The subscription environment.
    ///   - role: The process the stack runs in.
    ///   - keychainType: The keychain holding the token containers.
    ///   - userDefaults: The user defaults for the subscription state.
    ///   - userAgent: The user agent of the subscription and auth requests.
    ///   - pixelHandler: Receives the subscription pixels.
    ///   - wideEvent: Records the subscription wide events.
    ///   - features: The feature flags and settings the stack reads while it runs.
    ///   - monthlyFreeTrialDecider: Decides the monthly free trial eligibility, or nil for the default decider.
    ///   - shouldSuppressTokenRefreshFailure: Whether a token refresh failure should be left out of the refresh wide event.
    ///   - isVPNConnected: Whether the VPN is connected, or nil when unknown.
    public init(environment: SubscriptionEnvironment,
                role: Role,
                keychainType: KeychainType,
                userDefaults: UserDefaults,
                userAgent: String,
                pixelHandler: SubscriptionPixelHandling,
                wideEvent: WideEventManaging,
                features: SubscriptionFeatures = SubscriptionFeatures(),
                monthlyFreeTrialDecider: (any MonthlyFreeTrialDeciding)? = nil,
                shouldSuppressTokenRefreshFailure: @escaping () -> Bool = { false },
                isVPNConnected: @escaping () -> Bool? = { nil }) {
        self.environment = environment
        self.role = role
        self.keychainType = keychainType
        self.userDefaults = userDefaults
        self.userAgent = userAgent
        self.pixelHandler = pixelHandler
        self.wideEvent = wideEvent
        self.features = features
        self.monthlyFreeTrialDecider = monthlyFreeTrialDecider
        self.shouldSuppressTokenRefreshFailure = shouldSuppressTokenRefreshFailure
        self.isVPNConnected = isVPNConnected
    }
}

/// The feature flags and settings the subscription stack reads each time it uses them, so a change applies without a restart.
public struct SubscriptionFeatures {
    /// Whether the backup token is kept and used to recover the current one.
    public var isBackupTokenEnabled: () -> Bool
    /// Whether the user is an internal user.
    public var isInternalUser: () -> Bool
    /// Whether Stripe products are fetched by plan country.
    public var isStripeProductsByPlanCountryEnabled: () -> Bool

    /// - Parameters:
    ///   - isBackupTokenEnabled: Whether the backup token is kept and used to recover the current one.
    ///   - isInternalUser: Whether the user is an internal user.
    ///   - isStripeProductsByPlanCountryEnabled: Whether Stripe products are fetched by plan country.
    public init(isBackupTokenEnabled: @escaping () -> Bool = { false },
                isInternalUser: @escaping () -> Bool = { false },
                isStripeProductsByPlanCountryEnabled: @escaping () -> Bool = { true }) {
        self.isBackupTokenEnabled = isBackupTokenEnabled
        self.isInternalUser = isInternalUser
        self.isStripeProductsByPlanCountryEnabled = isStripeProductsByPlanCountryEnabled
    }
}

/// Builds the subscription stack of a process.
public enum SubscriptionFactory {

    /// Builds the subscription stack described by `configuration`.
    /// - Parameter configuration: The process and the dependencies it provides.
    /// - Returns: The subscription manager, with token recovery set up when the role uses it.
    public static func make(_ configuration: SubscriptionConfiguration) -> DefaultSubscriptionManager {
        let environment = configuration.environment
        let pixelHandler = configuration.pixelHandler
        let userDefaults = configuration.userDefaults
        let role = configuration.role

        let isAuthV2WideEventEnabled: () -> Bool
        let isRefreshInstrumentationEnabled: () -> Bool
        let tokenStorage: any AuthTokenStoring
        var keychainManager: KeychainManager?
        let authService: OAuthService
        let resolveServiceURL: () -> URL
        switch role {
        case .vpnSystemExtension(let storage, let serviceEnvironment):
            tokenStorage = storage
            authService = EnvironmentResolvingOAuthService(apiService: APIServiceFactory.makeAPIServiceForAuthV2(withUserAgent: configuration.userAgent)) {
                serviceEnvironment() == .production ? .production : .staging
            }
            resolveServiceURL = { serviceEnvironment().url }
            isAuthV2WideEventEnabled = { serviceEnvironment() == .production }
            isRefreshInstrumentationEnabled = { true }
        case .mainApp, .vpnAppExtension, .vpnAgent, .pirAgent:
            let manager = KeychainManager(attributes: SubscriptionTokenKeychainStorage.defaultAttributes(keychainType: configuration.keychainType),
                                          pixelHandler: pixelHandler)
            keychainManager = manager
            let source = role.keychainErrorSource
            tokenStorage = SubscriptionTokenKeychainStorage(keychainManager: manager, userDefaults: userDefaults) { accessType, error in
                pixelHandler.handle(pixel: .keychainAccessError(accessType, error, source))
            }
            authService = DefaultOAuthService(baseURL: environment.authEnvironment.url,
                                              apiService: APIServiceFactory.makeAPIServiceForAuthV2(withUserAgent: configuration.userAgent))
            let serviceURL = environment.serviceEnvironment.url
            resolveServiceURL = { serviceURL }
            isAuthV2WideEventEnabled = {
#if DEBUG
                return true
#else
                return environment.serviceEnvironment == .production
#endif
            }
            isRefreshInstrumentationEnabled = isAuthV2WideEventEnabled
        }

        let refreshInstrumentation = DefaultAuthV2TokenRefreshInstrumentation(wideEvent: configuration.wideEvent,
                                                                              isFeatureEnabled: isRefreshInstrumentationEnabled,
                                                                              shouldSuppressFailure: configuration.shouldSuppressTokenRefreshFailure,
                                                                              netpIsRunningProvider: configuration.isVPNConnected)

        let authClient: DefaultOAuthClient
        if role.isMainApp, let keychainManager {
            let backupStorage = SubscriptionTokenKeychainStorage(keychainManager: keychainManager,
                                                                 userDefaults: userDefaults,
                                                                 field: .backupTokenContainer,
                                                                 errorEventsHandler: pixelHandler.backupKeychainErrorHandler())
            authClient = DefaultOAuthClient(tokensStorage: tokenStorage,
                                            authService: authService,
                                            refreshEventMapping: refreshInstrumentation.eventMapping,
                                            backupStorage: backupStorage,
                                            isBackupEnabled: configuration.features.isBackupTokenEnabled,
                                            backupUserDefaults: userDefaults,
                                            backupEventMapping: pixelHandler.backupEventMapping())
        } else {
            authClient = DefaultOAuthClient(tokensStorage: tokenStorage,
                                            authService: authService,
                                            refreshEventMapping: refreshInstrumentation.eventMapping)
        }

        var subscriptionAPIService = APIServiceFactory.makeAPIServiceForSubscription(withUserAgent: configuration.userAgent)
        if role.refreshesTokenOnUnauthorizedResponse {
            subscriptionAPIService.authorizationRefresherCallback = { _ in
                try await accessTokenAfterUnauthorizedResponse(tokenStorage: tokenStorage, authClient: authClient)
            }
        }
        let subscriptionEndpointService = DefaultSubscriptionEndpointService(apiService: subscriptionAPIService, resolveBaseURL: resolveServiceURL)

        let features = configuration.features
        let pendingTransactionHandler = DefaultPendingTransactionHandler(userDefaults: userDefaults, pixelHandler: pixelHandler)
        let storePurchaseManager: StorePurchaseManager?
        switch role {
        case .mainApp, .vpnAgent, .pirAgent:
            storePurchaseManager = DefaultStorePurchaseManager(
                subscriptionFeatureMappingCache: subscriptionEndpointService,
                subscriptionFeatureFlagger: purchaseOverrideFlags(environment: environment, userDefaults: userDefaults, isInternalUser: features.isInternalUser),
                pendingTransactionHandler: pendingTransactionHandler,
                monthlyFreeTrialDecider: role.isMainApp ? configuration.monthlyFreeTrialDecider : nil)
        case .vpnAppExtension:
            storePurchaseManager = DefaultStorePurchaseManager(subscriptionFeatureMappingCache: subscriptionEndpointService)
        case .vpnSystemExtension:
            storePurchaseManager = nil
        }

        let subscriptionManager: DefaultSubscriptionManager
        switch role {
        case .mainApp:
            subscriptionManager = DefaultSubscriptionManager(storePurchaseManager: storePurchaseManager,
                                                             oAuthClient: authClient,
                                                             userDefaults: userDefaults,
                                                             subscriptionEndpointService: subscriptionEndpointService,
                                                             subscriptionEnvironment: environment,
                                                             pixelHandler: pixelHandler,
                                                             isInternalUserEnabled: features.isInternalUser,
                                                             wideEvent: configuration.wideEvent,
                                                             isAuthV2WideEventEnabled: isAuthV2WideEventEnabled,
                                                             authV2TokenRefreshInstrumentation: refreshInstrumentation,
                                                             isStripeProductsByPlanCountryEnabled: features.isStripeProductsByPlanCountryEnabled)
            subscriptionManager.tokenRecoveryCoordinator = makeRecoveryCoordinator(subscriptionManager: subscriptionManager,
                                                                                   authClient: authClient,
                                                                                   pendingTransactionHandler: pendingTransactionHandler,
                                                                                   pixelHandler: pixelHandler)
        case .vpnAgent, .pirAgent:
            subscriptionManager = DefaultSubscriptionManager(storePurchaseManager: storePurchaseManager,
                                                             oAuthClient: authClient,
                                                             userDefaults: userDefaults,
                                                             subscriptionEndpointService: subscriptionEndpointService,
                                                             subscriptionEnvironment: environment,
                                                             pixelHandler: pixelHandler,
                                                             isInternalUserEnabled: features.isInternalUser,
                                                             authV2TokenRefreshInstrumentation: refreshInstrumentation)
        case .vpnAppExtension, .vpnSystemExtension:
            subscriptionManager = DefaultSubscriptionManager(storePurchaseManager: storePurchaseManager,
                                                             oAuthClient: authClient,
                                                             userDefaults: userDefaults,
                                                             subscriptionEndpointService: subscriptionEndpointService,
                                                             subscriptionEnvironment: environment,
                                                             pixelHandler: pixelHandler,
                                                             initForPurchase: false,
                                                             wideEvent: configuration.wideEvent,
                                                             isAuthV2WideEventEnabled: isAuthV2WideEventEnabled,
                                                             authV2TokenRefreshInstrumentation: refreshInstrumentation)
        }
        return subscriptionManager
    }

    /// Returns the access token to retry a request the subscription API rejected as unauthorized.
    /// - Parameters:
    ///   - tokenStorage: The storage of the current token container.
    ///   - authClient: Refreshes the token when the stored access token has expired.
    /// - Returns: A refreshed access token when the stored one has expired, otherwise the stored one.
    /// - Throws: `OAuthClientError.internalError` when no current token can be read, or the refresh failure.
    static func accessTokenAfterUnauthorizedResponse(tokenStorage: any AuthTokenStoring, authClient: any OAuthClient) async throws -> String {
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

    /// The debug overrides of the App Store products, which apply only to internal users on staging.
    /// - Parameters:
    ///   - environment: The subscription environment.
    ///   - userDefaults: The user defaults holding the overrides.
    ///   - isInternalUser: Whether the user is an internal user, read on every check.
    /// - Returns: The flags the store purchase manager reads.
    static func purchaseOverrideFlags(environment: SubscriptionEnvironment,
                                      userDefaults: UserDefaults,
                                      isInternalUser: @escaping () -> Bool) -> FeatureFlaggerMapping<SubscriptionFeatureFlags> {
        FeatureFlaggerMapping { feature in
            guard isInternalUser(), environment.serviceEnvironment == .staging else { return false }
            switch feature {
            case .useSubscriptionUSARegionOverride:
                return userDefaults.storefrontRegionOverride == .usa
            case .useSubscriptionROWRegionOverride:
                return userDefaults.storefrontRegionOverride == .restOfWorld
            case .useSubscriptionNoProductsOverride:
                return userDefaults.noSubscriptionProductsOverride
            }
        }
    }

    private static func makeRecoveryCoordinator(subscriptionManager: DefaultSubscriptionManager,
                                                authClient: DefaultOAuthClient,
                                                pendingTransactionHandler: PendingTransactionHandling,
                                                pixelHandler: SubscriptionPixelHandling) -> TokenRecoveryCoordinator {
        let restoreFlow = DefaultAppStoreRestoreFlow(subscriptionManager: subscriptionManager,
                                                     storePurchaseManager: subscriptionManager.storePurchaseManager(),
                                                     pendingTransactionHandler: pendingTransactionHandler)
        let backupRecovery = BackupTokenRecovery(oAuthClient: authClient, pixelHandler: pixelHandler)
        let appStoreRecovery = AppStoreTokenRecovery(purchasePlatform: subscriptionManager.currentEnvironment.purchasePlatform,
                                                     restoreFlow: restoreFlow)
        return TokenRecoveryCoordinator(invalidTokenStrategies: [backupRecovery, appStoreRecovery],
                                        missingTokenStrategies: [backupRecovery])
    }
}

extension SubscriptionConfiguration.Role {

    var isMainApp: Bool {
        if case .mainApp = self { return true }
        return false
    }

    /// The process reported with the current token's keychain errors.
    var keychainErrorSource: KeychainErrorSource {
        switch self {
        case .mainApp: .browser
        case .vpnAppExtension, .vpnAgent, .vpnSystemExtension: .vpn
        case .pirAgent: .pir
        }
    }

    /// Whether a request the subscription API rejects as unauthorized is retried with a refreshed token.
    var refreshesTokenOnUnauthorizedResponse: Bool {
        switch self {
        case .mainApp, .vpnAgent, .pirAgent: true
        case .vpnAppExtension, .vpnSystemExtension: false
        }
    }
}
