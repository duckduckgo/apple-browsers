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
struct SubscriptionConfiguration {

    /// The process the subscription stack runs in. It decides what is built.
    enum Role {
        /// The browser. Builds StoreKit, the backup token and token recovery.
        case mainApp
        /// The iOS VPN packet tunnel extension.
        case vpnAppExtension
        /// The macOS VPN menu bar agent.
        case vpnAgent
        /// The macOS personal information removal background agent.
        case pirAgent
        /// The macOS VPN system extension.
        case vpnSystemExtension
    }

    /// The subscription environment.
    var environment: SubscriptionEnvironment
    /// The process the stack runs in.
    var role: Role
    /// The keychain holding the token containers, or nil for `.vpnSystemExtension`, which brings its own storage.
    var keychainType: KeychainType?
    /// Where `.vpnSystemExtension` keeps its token container, or nil for the other roles.
    var tokenStorage: (any AuthTokenStoring)?
    /// The service environment `.vpnSystemExtension` uses, read on every request, or nil for the other roles.
    var serviceEnvironment: (() -> SubscriptionEnvironment.ServiceEnvironment)?
    /// The user defaults for the subscription state.
    var userDefaults: UserDefaults
    /// The user agent of the subscription and auth requests.
    var userAgent: String
    /// Receives the subscription pixels.
    var pixelHandler: SubscriptionPixelHandling
    /// Records the subscription wide events.
    var wideEvent: WideEventManaging
    /// The feature flags and settings the stack reads while it runs.
    var features = SubscriptionFeatures()
    /// Decides the monthly free trial eligibility, or nil for the default decider. Used by `.mainApp`.
    var monthlyFreeTrialDecider: (any MonthlyFreeTrialDeciding)?
    /// Whether a token refresh failure should be left out of the refresh wide event.
    var shouldSuppressTokenRefreshFailure: () -> Bool = { false }
    /// Whether the VPN is connected, reported with the refresh wide event, or nil when unknown.
    var isVPNConnected: () -> Bool? = { nil }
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

/// The roles the browser uses: the subscription state, its URLs, the account, purchases and the access token, and its background refresh.
public typealias MainAppSubscription = SubscriptionStatusProviding
    & SubscriptionURLProviding
    & SubscriptionAccountManaging
    & SubscriptionPurchasing
    & SubscriptionAccessTokenProviding
    & SubscriptionTokenRefreshing

/// Builds the subscription stack of a process.
public enum SubscriptionFactory {

    /// Builds the subscription stack of the browser, with StoreKit, the backup token and token recovery.
    /// - Parameters:
    ///   - environment: The subscription environment.
    ///   - keychainType: The keychain holding the token containers.
    ///   - userDefaults: The user defaults for the subscription state.
    ///   - userAgent: The user agent of the subscription and auth requests.
    ///   - pixelHandler: Receives the subscription pixels.
    ///   - wideEvent: Records the subscription wide events.
    ///   - features: The feature flags and settings the stack reads while it runs.
    ///   - monthlyFreeTrialDecider: Decides the monthly free trial eligibility, or nil for the default decider.
    /// - Returns: The subscription, with token recovery set up.
    public static func makeMainApp(environment: SubscriptionEnvironment,
                                   keychainType: KeychainType,
                                   userDefaults: UserDefaults,
                                   userAgent: String,
                                   pixelHandler: SubscriptionPixelHandling,
                                   wideEvent: WideEventManaging,
                                   features: SubscriptionFeatures,
                                   monthlyFreeTrialDecider: (any MonthlyFreeTrialDeciding)? = nil) -> any MainAppSubscription {
        make(SubscriptionConfiguration(environment: environment,
                                       role: .mainApp,
                                       keychainType: keychainType,
                                       userDefaults: userDefaults,
                                       userAgent: userAgent,
                                       pixelHandler: pixelHandler,
                                       wideEvent: wideEvent,
                                       features: features,
                                       monthlyFreeTrialDecider: monthlyFreeTrialDecider))
    }

    /// Builds the subscription stack of the iOS VPN packet tunnel extension.
    /// - Parameters:
    ///   - environment: The subscription environment.
    ///   - keychainType: The keychain holding the token container.
    ///   - userDefaults: The user defaults for the subscription state.
    ///   - userAgent: The user agent of the subscription and auth requests.
    ///   - pixelHandler: Receives the subscription pixels.
    ///   - wideEvent: Records the subscription wide events.
    ///   - shouldSuppressTokenRefreshFailure: Whether a token refresh failure should be left out of the refresh wide event.
    ///   - isVPNConnected: Whether the VPN is connected, or nil when unknown.
    /// - Returns: The subscription manager.
    public static func makeVPNAppExtension(environment: SubscriptionEnvironment,
                                           keychainType: KeychainType,
                                           userDefaults: UserDefaults,
                                           userAgent: String,
                                           pixelHandler: SubscriptionPixelHandling,
                                           wideEvent: WideEventManaging,
                                           shouldSuppressTokenRefreshFailure: @escaping () -> Bool,
                                           isVPNConnected: @escaping () -> Bool?) -> any SubscriptionStatusProviding & SubscriptionAccessTokenProviding & SubscriptionSessionAdopting {
        make(SubscriptionConfiguration(environment: environment,
                                       role: .vpnAppExtension,
                                       keychainType: keychainType,
                                       userDefaults: userDefaults,
                                       userAgent: userAgent,
                                       pixelHandler: pixelHandler,
                                       wideEvent: wideEvent,
                                       shouldSuppressTokenRefreshFailure: shouldSuppressTokenRefreshFailure,
                                       isVPNConnected: isVPNConnected))
    }

    /// Builds the subscription stack of the macOS VPN menu bar agent.
    /// - Parameters:
    ///   - environment: The subscription environment.
    ///   - keychainType: The keychain holding the token container.
    ///   - userDefaults: The user defaults for the subscription state.
    ///   - userAgent: The user agent of the subscription and auth requests.
    ///   - pixelHandler: Receives the subscription pixels.
    ///   - wideEvent: Records the token refresh wide events.
    /// - Returns: The subscription manager.
    public static func makeVPNAgent(environment: SubscriptionEnvironment,
                                    keychainType: KeychainType,
                                    userDefaults: UserDefaults,
                                    userAgent: String,
                                    pixelHandler: SubscriptionPixelHandling,
                                    wideEvent: WideEventManaging) -> any SubscriptionStatusProviding & SubscriptionSessionExporting {
        make(SubscriptionConfiguration(environment: environment,
                                       role: .vpnAgent,
                                       keychainType: keychainType,
                                       userDefaults: userDefaults,
                                       userAgent: userAgent,
                                       pixelHandler: pixelHandler,
                                       wideEvent: wideEvent))
    }

    /// Builds the subscription stack of the macOS personal information removal background agent.
    /// - Parameters:
    ///   - environment: The subscription environment.
    ///   - keychainType: The keychain holding the token container.
    ///   - userDefaults: The user defaults for the subscription state.
    ///   - userAgent: The user agent of the subscription and auth requests.
    ///   - pixelHandler: Receives the subscription pixels.
    ///   - wideEvent: Records the token refresh wide events.
    /// - Returns: The subscription state and the access token.
    public static func makePIRAgent(environment: SubscriptionEnvironment,
                                    keychainType: KeychainType,
                                    userDefaults: UserDefaults,
                                    userAgent: String,
                                    pixelHandler: SubscriptionPixelHandling,
                                    wideEvent: WideEventManaging) -> any SubscriptionStatusProviding & SubscriptionAccessTokenProviding {
        make(SubscriptionConfiguration(environment: environment,
                                       role: .pirAgent,
                                       keychainType: keychainType,
                                       userDefaults: userDefaults,
                                       userAgent: userAgent,
                                       pixelHandler: pixelHandler,
                                       wideEvent: wideEvent))
    }

    /// Builds the subscription stack of the macOS VPN system extension.
    /// - Parameters:
    ///   - environment: The subscription environment.
    ///   - tokenStorage: Where the extension keeps its token container.
    ///   - serviceEnvironment: The service environment the VPN uses, read on every request.
    ///   - userDefaults: The user defaults for the subscription state.
    ///   - userAgent: The user agent of the subscription and auth requests.
    ///   - pixelHandler: Receives the subscription pixels.
    ///   - wideEvent: Records the subscription wide events.
    ///   - shouldSuppressTokenRefreshFailure: Whether a token refresh failure should be left out of the refresh wide event.
    ///   - isVPNConnected: Whether the VPN is connected, or nil when unknown.
    /// - Returns: The subscription manager.
    public static func makeVPNSystemExtension(environment: SubscriptionEnvironment,
                                              tokenStorage: any AuthTokenStoring,
                                              serviceEnvironment: @escaping () -> SubscriptionEnvironment.ServiceEnvironment,
                                              userDefaults: UserDefaults,
                                              userAgent: String,
                                              pixelHandler: SubscriptionPixelHandling,
                                              wideEvent: WideEventManaging,
                                              shouldSuppressTokenRefreshFailure: @escaping () -> Bool,
                                              isVPNConnected: @escaping () -> Bool?) -> any SubscriptionStatusProviding & SubscriptionAccessTokenProviding & SubscriptionSessionAdopting {
        make(SubscriptionConfiguration(environment: environment,
                                       role: .vpnSystemExtension,
                                       tokenStorage: tokenStorage,
                                       serviceEnvironment: serviceEnvironment,
                                       userDefaults: userDefaults,
                                       userAgent: userAgent,
                                       pixelHandler: pixelHandler,
                                       wideEvent: wideEvent,
                                       shouldSuppressTokenRefreshFailure: shouldSuppressTokenRefreshFailure,
                                       isVPNConnected: isVPNConnected))
    }

    /// Builds the subscription stack described by `configuration`.
    /// - Parameters:
    ///   - configuration: The process and the dependencies it provides.
    ///   - keychainOperations: The keychain the token containers are read from and written to. Not used by `.vpnSystemExtension`.
    /// - Returns: The subscription manager, with token recovery set up when the role uses it.
    static func make(_ configuration: SubscriptionConfiguration,
                     keychainOperations: KeychainOperationsProviding = DefaultKeychainOperations()) -> DefaultSubscriptionManager {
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
        case .vpnSystemExtension:
            guard let storage = configuration.tokenStorage, let serviceEnvironment = configuration.serviceEnvironment else {
                preconditionFailure("The \(role) role needs a token storage and a service environment")
            }
            tokenStorage = storage
            authService = EnvironmentResolvingOAuthService(apiService: APIServiceFactory.makeAPIServiceForAuthV2(withUserAgent: configuration.userAgent)) {
                serviceEnvironment() == .production ? .production : .staging
            }
            resolveServiceURL = { serviceEnvironment().url }
            isAuthV2WideEventEnabled = { serviceEnvironment() == .production }
            isRefreshInstrumentationEnabled = { true }
        case .mainApp, .vpnAppExtension, .vpnAgent, .pirAgent:
            guard let keychainType = configuration.keychainType else {
                preconditionFailure("The \(role) role needs a keychain type")
            }
            let manager = KeychainManager(keychainOperations: keychainOperations,
                                          attributes: SubscriptionTokenKeychainStorage.defaultAttributes(keychainType: keychainType),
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
                                                             process: role.subscriptionProcess,
                                                             pixelHandler: pixelHandler,
                                                             isInternalUserEnabled: features.isInternalUser,
                                                             wideEvent: configuration.wideEvent,
                                                             isAuthV2WideEventEnabled: isAuthV2WideEventEnabled,
                                                             authV2TokenRefreshInstrumentation: refreshInstrumentation,
                                                             isStripeProductsByPlanCountryEnabled: features.isStripeProductsByPlanCountryEnabled,
                                                             pendingTransactionHandler: pendingTransactionHandler)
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
                                                             process: role.subscriptionProcess,
                                                             pixelHandler: pixelHandler,
                                                             isInternalUserEnabled: features.isInternalUser,
                                                             authV2TokenRefreshInstrumentation: refreshInstrumentation,
                                                             pendingTransactionHandler: pendingTransactionHandler)
        case .vpnAppExtension, .vpnSystemExtension:
            subscriptionManager = DefaultSubscriptionManager(storePurchaseManager: storePurchaseManager,
                                                             oAuthClient: authClient,
                                                             userDefaults: userDefaults,
                                                             subscriptionEndpointService: subscriptionEndpointService,
                                                             subscriptionEnvironment: environment,
                                                             process: role.subscriptionProcess,
                                                             pixelHandler: pixelHandler,
                                                             initForPurchase: false,
                                                             wideEvent: configuration.wideEvent,
                                                             isAuthV2WideEventEnabled: isAuthV2WideEventEnabled,
                                                             authV2TokenRefreshInstrumentation: refreshInstrumentation,
                                                             pendingTransactionHandler: pendingTransactionHandler)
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

    /// The process the subscription manager runs in. Only the main app signs the user out automatically.
    var subscriptionProcess: SubscriptionProcess {
        switch self {
        case .mainApp: .browser
        case .vpnAgent: .vpn
        case .vpnAppExtension, .vpnSystemExtension: .vpnTunnel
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
