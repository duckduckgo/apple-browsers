//
//  SubscriptionManager.swift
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

import Foundation
import Combine
import Common
import DDGError
import FoundationExtensions
import os.log
import Networking
import WideEvent

/// The auth version that subscription pixels report.
public enum SubscriptionAuthVersion {
    /// The value pixels send for the auth version parameter.
    public static let current = "v2"
}

public protocol SubscriptionManager: SubscriptionTokenProvider, SubscriptionAuthenticationStateProvider, SubscriptionTokenRefreshing {

    // MARK: - Environment and App Store

    static func loadEnvironmentFrom(userDefaults: UserDefaults) -> SubscriptionEnvironment?
    static func save(subscriptionEnvironment: SubscriptionEnvironment, userDefaults: UserDefaults)
    var currentEnvironment: SubscriptionEnvironment { get }

    @available(iOS 15.0, *) func storePurchaseManager() -> StorePurchaseManager

    /// If the user can purchase a subscription or not
    var hasAppStoreProductsAvailable: Bool { get }

    /// Publisher that emits a boolean value indicating whether the user can purchase through the App Store.
    /// Also emits when the initial product fetch finishes, even if availability is unchanged.
    var hasAppStoreProductsAvailablePublisher: AnyPublisher<Bool, Never> { get }

    /// Whether the initial App Store product fetch has finished, including an empty result or failure.
    var hasResolvedAppStoreProducts: Bool { get }

    var currentStorefrontRegion: SubscriptionRegion { get }

    // MARK: - Subscription retrieval and caching

    /// Tries to get an authentication token and the subscription
    func loadInitialData() async

    /// Retrieve the purchased subscription.
    /// - Parameter forceRefresh: When `true`, skips the cache and fetches the subscription from the remote backend. When `false`, returns the cached subscription if available, otherwise fetches remotely.
    /// - Returns: The subscription if available, or `nil` if no subscription exists on the backend.
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` if the user is not authenticated. `SubscriptionManagerError.noLocalSubscription` if the token is invalid and no cached subscription is available.
    /// - Note: This method may post `.subscriptionDidChange` notifications from an arbitrary async context. Subscribers must dispatch to the main thread if needed (e.g. `.receive(on: DispatchQueue.main)`).
    @discardableResult func getSubscription(forceRefresh: Bool) async throws -> DuckDuckGoSubscription?

    /// - Returns: true is a subscription (expired or not) is present, false otherwise.
    func isSubscriptionPresent() -> Bool

    /// Ingests a subscription by enriching it with tier features, caching it, and posting a change notification.
    func ingestSubscription(_ subscription: DuckDuckGoSubscription) async throws -> DuckDuckGoSubscription

    /// Tries to activate a subscription using a platform signature
    /// - Parameter lastTransactionJWSRepresentation: A platform signature coming from the AppStore
    /// - Returns: A subscription if found
    /// - Throws: An error if the access token is not available or something goes wrong in the api requests
    func getSubscriptionFrom(lastTransactionJWSRepresentation: String) async throws -> DuckDuckGoSubscription?

    /// Removes the subscription cache, this will trigger a remote fetch the next time `getSubscription(...)` is called
    func clearSubscriptionCache()

    func getTierProducts(location: TierProductsLocation, platform: String?) async throws -> GetTierProductsResponse

    /// Returns subscription tier options (plans and pricing) for the appropriate platform.
    func subscriptionTierOptions() async -> Result<SubscriptionTierOptions, Error>

    // MARK: - Purchase

    /// Confirm a purchase with a platform signature
    func confirmPurchase(signature: String, experimentAttribution: PurchaseExperimentAttribution?) async throws -> DuckDuckGoSubscription

    /// Checks if the user is eligible for a free trial.
    func isUserEligibleForFreeTrial() -> Bool

    // MARK: - URLs

    /// Subscription feature related URL that matches current environment
    func url(for type: SubscriptionURL) -> URL

    /// Purchase page URL when launched as a result of intercepted `/pro` navigation.
    /// It is created based on current `SubscriptionURL.purchase` and inherits designated URL components from the source page that triggered redirect.
    func urlForPurchaseFromRedirect(redirectURLComponents: URLComponents, tld: TLD) -> URL

    func getCustomerPortalURL() async throws -> URL

    func getWithdrawalEligibility() async throws -> WithdrawalEligibility

    func withdrawSubscription() async throws -> WithdrawSubscriptionResponse

    // MARK: - Authentication state

    /// The user email
    var userEmail: String? { get }

    /// Returns the state of the locally stored token without mutating account state.
    /// This does not refresh tokens, update caches, or fall back to cached authentication state.
    func localTokenState() -> LocalSubscriptionTokenState

    // MARK: - Tokens

    /// Get a token container accordingly to the policy
    /// - Parameter policy: The policy that will be used to get the token, it effects the tokens source and validity
    /// - Returns: The TokenContainer
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` when the user is signed out, and
    ///     `SubscriptionTokenError.tokenTemporarilyUnavailable` when the token can't be read, refreshed or created right now,
    ///     for example because of a network, server or keychain failure. The session is kept.
    /// - Note: For the debug menus only. Apps get the access token with `accessToken()` and the account with `account()`.
    @_spi(SubscriptionDebug)
    @discardableResult
    func getTokenContainer(policy: AuthTokensCachePolicy) async throws(SubscriptionTokenError) -> TokenContainer

    /// Returns the signed-in account as the stored token describes it, without refreshing the token.
    /// When no token is stored, restores it from the backup if possible.
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` when the user is signed out, and
    ///   `SubscriptionTokenError.tokenTemporarilyUnavailable` when the stored token can't be read right now.
    func account() async throws(SubscriptionTokenError) -> SubscriptionAccount

    /// Returns the entitlements of a valid token, refreshing the token when it has expired or is about to.
    /// - Throws: `SubscriptionTokenError.noTokenAvailable` when the user is signed out, and
    ///   `SubscriptionTokenError.tokenTemporarilyUnavailable` when no valid token can be returned right now.
    func entitlements() async throws(SubscriptionTokenError) -> [SubscriptionEntitlement]

    /// Refreshes the token so that it carries the entitlements the server has now, for example after a purchase or a plan change.
    /// Posts `entitlementsDidChange` when they differ from the cached ones. A failure keeps the session, except a rejected
    /// refresh, which goes through token recovery as any other refresh does.
    func refreshEntitlements() async

    // MARK: - Token recovery

    /// Restores the current token from the backup when none is stored, then refreshes the cached subscription.
    /// Does nothing when a token is stored, no recovery is configured, or the restore fails.
    func restoreMissingTokenIfPossible() async

    // MARK: - Token adoption

    /// Adopt a token provided by the FE during a Subscription purchase
    func adopt(accessToken: String, refreshToken: String) async throws

    /// Exports the signed-in session for another process to adopt, then refreshes this process's token so the two
    /// stop sharing a refresh token.
    /// - Returns: A handoff holding a valid token, refreshed first when it has expired or is about to. When that refresh
    ///   rejects the exported token and the session is recovered, the handoff holds the recovered session instead.
    /// - Throws: `SubscriptionSessionHandoffError.exportFailed` when the session can't be exported, and
    ///   `SubscriptionSessionHandoffError.branchFailed` when it was exported but the refresh that follows fails,
    ///   including when it rejects the recovered session's token too.
    func makeSessionHandoff() async throws(SubscriptionSessionHandoffError) -> SubscriptionSessionHandoff

    /// Adopts a session another process exported with `makeSessionHandoff()`, then refreshes the token so the two
    /// processes stop sharing a refresh token.
    /// - Parameter handoff: The session to adopt.
    func adoptSession(_ handoff: SubscriptionSessionHandoff) async throws

    // MARK: - Sign-out and session cleanup

    /// Sign out the user, clear and invalidate the access token and clear the subscription cache
    func signOut(notifyUI: Bool, userInitiated: Bool) async

    /// Remove the stored token container and the legacy token
    func removeLocalAccount() throws

    // MARK: - Features

    /// Returns the features available for the current subscription, a feature is enabled only if the user has the corresponding entitlement.
    /// - Parameter forceRefresh: When `true`, ignores the subscription and token cache and re-downloads everything.
    /// - Returns: The subscription entitlements, or an empty array if no subscription is available.
    func currentSubscriptionFeatures(forceRefresh: Bool) async throws -> [SubscriptionEntitlement]

    /// Whether a feature is included in the Subscription.
    /// This allows us to know if a feature is included in the current subscription.
    func isFeatureIncludedInSubscription(_ feature: SubscriptionEntitlement) async throws -> Bool

    /// Whether the feature is enabled for use.
    /// This is mostly useful post-purchases.
    func isFeatureEnabled(_ feature: SubscriptionEntitlement) async throws -> Bool

    /// Returns the enabled status of all entitlements in a single token fetch.
    /// This is more efficient than calling `isFeatureEnabled` multiple times.
    func getAllEntitlementStatus() async -> EntitlementStatus

}

// MARK: -  Utilities

extension SubscriptionManager {

    /// Convenience for ``getSubscription(forceRefresh:)`` that returns the cached subscription when available.
    @discardableResult
    public func getSubscription() async throws -> DuckDuckGoSubscription? {
        try await getSubscription(forceRefresh: false)
    }

    /// Whether the current subscription has an active free-trial offer. `false` on any fetch failure.
    public func isOnFreeTrial() async -> Bool {
        (try? await getSubscription())?.hasActiveTrialOffer ?? false
    }

    /// Whether the current subscription is active. `false` on any fetch failure.
    public func isActiveSubscription() async -> Bool {
        (try? await getSubscription())?.isActive ?? false
    }

    public func signOut(notifyUI: Bool) async {
        await signOut(notifyUI: notifyUI, userInitiated: false)
    }

    /// Checks whether the user is eligible to purchase the subscription, regardless of purchase platform.
    public var isSubscriptionPurchaseEligible: Bool {
        switch currentEnvironment.purchasePlatform {
        case .appStore:
            return hasAppStoreProductsAvailable
        case .stripe:
            return true
        }
    }

    /// Whether the app knows the user's purchase eligibility: either they're eligible (possibly from a previous
    /// launch's cached products) or this launch's App Store product fetch has finished.
    public var isPurchaseEligibilityKnown: Bool {
        isSubscriptionPurchaseEligible || hasResolvedAppStoreProducts
    }
}

// MARK: -  Default implementation

/// Deduplicates concurrent async calls that share the same key, so only one in-flight
/// request runs at a time per key. Subsequent callers suspend and receive the same result.
actor SubscriptionRequestCoalescer {
    private enum FetchMode: Hashable {
        case cached
        case forceRefresh
    }

    // Keyed by FetchMode. Presence signals "work is in flight"; the array holds joiners waiting
    // for the result. Using continuations instead of Task.value prevents joiner cancellation
    // from propagating to the shared work or to other joiners.
    private var inFlight: [FetchMode: [CheckedContinuation<DuckDuckGoSubscription?, Error>]] = [:]

    /// If work for `forceRefresh` is already in flight, suspends until it completes and returns
    /// its result. Otherwise, runs `work`, resolves all waiting joiners, and returns the result.
    /// Cancelling any individual joiner does not affect the shared work or other joiners.
    func coalesce(forceRefresh: Bool, work: @Sendable @escaping () async throws -> DuckDuckGoSubscription?) async throws -> DuckDuckGoSubscription? {
        let mode: FetchMode = forceRefresh ? .forceRefresh : .cached
        if inFlight[mode] != nil {
            return try await withCheckedThrowingContinuation { continuation in
                inFlight[mode]?.append(continuation)
            }
        }

        inFlight[mode] = []

        let result: Result<DuckDuckGoSubscription?, Error>
        do {
            result = .success(try await work())
        } catch {
            result = .failure(error)
        }

        let waiters = inFlight.removeValue(forKey: mode) ?? []
        for continuation in waiters {
            continuation.resume(with: result)
        }
        return try result.get()
    }
}

/// Single entry point for everything related to Subscription. This manager is disposable, every time something related to the environment changes this need to be recreated.
public final class DefaultSubscriptionManager: SubscriptionManager {

    static let hasAppStoreProductsAvailableKey = "com.duckduckgo.subscription.hasAppStoreProductsAvailable"

    var oAuthClient: any OAuthClient
    private let _storePurchaseManager: StorePurchaseManager?
    let subscriptionEndpointService: SubscriptionEndpointService
    private let subscriptionCachingService: SubscriptionCachingService
    private let pixelHandler: SubscriptionPixelHandling
    /// Recovers the current token after a rejected refresh or when none is stored. When nil, no recovery is attempted.
    var tokenRecoveryCoordinator: TokenRecoveryCoordinator?
    public let currentEnvironment: SubscriptionEnvironment
    private let isInternalUserEnabled: () -> Bool
    private let userDefaults: UserDefaults
    private let hasAppStoreProductsAvailableSubject = PassthroughSubject<Bool, Never>()
    public private(set) var hasResolvedAppStoreProducts = false
    private var cancellables = Set<AnyCancellable>()
    private let requestCoalescer = SubscriptionRequestCoalescer()
    private let wideEvent: WideEventManaging?
    private let isAuthV2WideEventEnabled: () -> Bool
    private let authV2TokenRefreshInstrumentation: AuthV2TokenRefreshInstrumenting?
    private let tierOptionsProvider: SubscriptionTierOptionsProviding

    convenience init(storePurchaseManager: StorePurchaseManager? = nil,
                     oAuthClient: any OAuthClient,
                     userDefaults: UserDefaults,
                     subscriptionEndpointService: DefaultSubscriptionEndpointService,
                     subscriptionEnvironment: SubscriptionEnvironment,
                     pixelHandler: SubscriptionPixelHandling,
                     initForPurchase: Bool = true,
                     isInternalUserEnabled: @escaping () -> Bool = { false },
                     wideEvent: WideEventManaging? = nil,
                     isAuthV2WideEventEnabled: @escaping () -> Bool = { false },
                     authV2TokenRefreshInstrumentation: DefaultAuthV2TokenRefreshInstrumentation? = nil,
                     isStripeProductsByPlanCountryEnabled: @escaping () -> Bool = { true }) {
        self.init(storePurchaseManager: storePurchaseManager,
                  oAuthClient: oAuthClient,
                  userDefaults: userDefaults,
                  subscriptionEndpointService: subscriptionEndpointService as SubscriptionEndpointService,
                  subscriptionEnvironment: subscriptionEnvironment,
                  pixelHandler: pixelHandler,
                  initForPurchase: initForPurchase,
                  isInternalUserEnabled: isInternalUserEnabled,
                  wideEvent: wideEvent,
                  isAuthV2WideEventEnabled: isAuthV2WideEventEnabled,
                  authV2TokenRefreshInstrumentation: authV2TokenRefreshInstrumentation as AuthV2TokenRefreshInstrumenting?,
                  isStripeProductsByPlanCountryEnabled: isStripeProductsByPlanCountryEnabled)
    }

    init(storePurchaseManager: StorePurchaseManager? = nil,
         oAuthClient: any OAuthClient,
         userDefaults: UserDefaults,
         subscriptionEndpointService: SubscriptionEndpointService,
         subscriptionCachingService: SubscriptionCachingService = DefaultSubscriptionCachingService(),
         subscriptionEnvironment: SubscriptionEnvironment,
         pixelHandler: SubscriptionPixelHandling,
         initForPurchase: Bool = true,
         isInternalUserEnabled: @escaping () -> Bool = { false },
         wideEvent: WideEventManaging? = nil,
         isAuthV2WideEventEnabled: @escaping () -> Bool = { false },
         authV2TokenRefreshInstrumentation: AuthV2TokenRefreshInstrumenting? = nil,
         isStripeProductsByPlanCountryEnabled: @escaping () -> Bool = { true },
         tierOptionsProvider: SubscriptionTierOptionsProviding? = nil) {
        self._storePurchaseManager = storePurchaseManager
        self.oAuthClient = oAuthClient
        self.userDefaults = userDefaults
        self.subscriptionEndpointService = subscriptionEndpointService
        self.subscriptionCachingService = subscriptionCachingService
        self.currentEnvironment = subscriptionEnvironment
        Logger.subscription.log("Subscription manager created, \(subscriptionEnvironment.description, privacy: .public)")
        self.pixelHandler = pixelHandler
        self.isInternalUserEnabled = isInternalUserEnabled
        self.wideEvent = wideEvent
        self.isAuthV2WideEventEnabled = isAuthV2WideEventEnabled
        self.authV2TokenRefreshInstrumentation = authV2TokenRefreshInstrumentation
        self.tierOptionsProvider = tierOptionsProvider ?? DefaultSubscriptionTierOptionsProvider(
            subscriptionEnvironmentPlatform: subscriptionEnvironment.purchasePlatform,
            storePurchaseManager: storePurchaseManager,
            subscriptionEndpointService: subscriptionEndpointService,
            isStripeProductsByPlanCountryEnabled: isStripeProductsByPlanCountryEnabled
        )
        if initForPurchase {
            switch currentEnvironment.purchasePlatform {
            case .appStore:
                setupForAppStore()
            case .stripe:
                break
            }
        }
    }

    // MARK: - Environment and App Store

    static private let subscriptionEnvironmentStorageKey = "com.duckduckgo.subscription.environment"

    static public func loadEnvironmentFrom(userDefaults: UserDefaults) -> SubscriptionEnvironment? {
        if let savedData = userDefaults.object(forKey: Self.subscriptionEnvironmentStorageKey) as? Data {
            let decoder = JSONDecoder()
            if let loadedData = try? decoder.decode(SubscriptionEnvironment.self, from: savedData) {
                return loadedData
            }
        }
        return nil
    }

    static public func save(subscriptionEnvironment: SubscriptionEnvironment, userDefaults: UserDefaults) {
        let encoder = JSONEncoder()
        if let encodedData = try? encoder.encode(subscriptionEnvironment) {
            userDefaults.set(encodedData, forKey: Self.subscriptionEnvironmentStorageKey)
        }
    }

    @available(iOS 15.0, *) private func setupForAppStore() {
        storePurchaseManager().areProductsAvailablePublisher
            .sink { [weak self] value in
                self?.hasAppStoreProductsAvailableSubject.send(value)
            }
            .store(in: &cancellables)

        Task { @MainActor [weak self] in
            guard let self else { return }
            await storePurchaseManager().updateAvailableProducts()
            userDefaults.cachedHasAppStoreProductsAvailable = storePurchaseManager().areProductsAvailable
            hasResolvedAppStoreProducts = true
            hasAppStoreProductsAvailableSubject.send(hasAppStoreProductsAvailable)
        }
    }

    @available(iOS 15.0, *)
    public func storePurchaseManager() -> StorePurchaseManager {
        return _storePurchaseManager!
    }

    public var hasAppStoreProductsAvailable: Bool {
        guard let storePurchaseManager = _storePurchaseManager else { return false }
        return storePurchaseManager.areProductsAvailable || (userDefaults.cachedHasAppStoreProductsAvailable ?? false)
    }

    /// Publisher that emits a boolean value indicating whether the user can purchase through the App Store.
    /// The value is updated whenever the `areProductsAvailablePublisher` of the underlying StorePurchaseManager emits a new value.
    /// Also emits after the initial fetch resolves and its result is cached.
    public var hasAppStoreProductsAvailablePublisher: AnyPublisher<Bool, Never> {
        hasAppStoreProductsAvailableSubject.eraseToAnyPublisher()
    }

    public var currentStorefrontRegion: SubscriptionRegion {
        switch currentEnvironment.purchasePlatform {
        case .appStore:
            return storePurchaseManager().currentStorefrontRegion
        case .stripe:
            return .usa
        }
    }

    // MARK: - Subscription retrieval and caching

    public func loadInitialData() async {
        Logger.subscription.log("Loading initial data...")
        _ = await restoreMissingToken()

        do {
            if let subscription = try await getSubscription(forceRefresh: true) {
                Logger.subscription.log("Subscription is \(subscription.isActive ? "active" : "not active", privacy: .public)")
            } else {
                Logger.subscription.log("No Subscription available")
            }
        } catch SubscriptionTokenError.noTokenAvailable {
            Logger.subscription.log("No Subscription available")
            subscriptionCachingService.reset()
        } catch {
            Logger.subscription.error("Failed to load initial subscription data: \(error, privacy: .public)")
        }
    }

    @discardableResult
    public func getSubscription(forceRefresh: Bool = false) async throws -> DuckDuckGoSubscription? {
        try await requestCoalescer.coalesce(forceRefresh: forceRefresh) { [self] in
            try await fetchSubscription(forceRefresh: forceRefresh)
        }
    }

    /// The actual subscription-fetching logic, invoked at most once per `forceRefresh` value
    /// at any given time thanks to `requestCoalescer`.
    private func fetchSubscription(forceRefresh: Bool) async throws -> DuckDuckGoSubscription? {

        var subscription: DuckDuckGoSubscription

        // Return cached subscription when available and refresh not forced
        if !forceRefresh,
            let cachedSubscription = await subscriptionCachingService.get() {
            subscription = cachedSubscription
        } else {
            let previousSubscription = await subscriptionCachingService.get()

            // Obtain a valid token for the remote request
            var tokenContainer: TokenContainer
            do {
                tokenContainer = try await getTokenContainer(policy: .localValid)
            } catch .noTokenAvailable {
                subscriptionCachingService.reset()
                throw SubscriptionTokenError.noTokenAvailable
            } catch {
                // Token refresh failed — fall back to cache if available
                return try await cachedSubscriptionOrThrow(SubscriptionManagerError.noLocalSubscription)
            }

            // Fetch subscription from backend
            let remoteSubscription: DuckDuckGoSubscription
            do {
                remoteSubscription = try await subscriptionEndpointService.getSubscription(accessToken: tokenContainer.accessToken)
            } catch SubscriptionEndpointServiceError.noData {
                // No subscription on backend — clear cache and notify if state changed
                subscriptionCachingService.reset()
                if previousSubscription != nil {
                    NotificationCenter.default.post(name: .subscriptionDidChange, object: self, userInfo: nil)
                }
                return nil
            } catch {
                // Transient error (network failure, HTTP 500, etc.) — fall back to cache if available
                return try await cachedSubscriptionOrThrow(error)
            }

            // Enrich with features
            let finalSubscription: DuckDuckGoSubscription
            do {
                finalSubscription = try await enrichSubscriptionWithFeatures(remoteSubscription)
            } catch {
                // Tier-features endpoint failed — fall back to cache if available
                return try await cachedSubscriptionOrThrow(error)
            }

            // Update cache
            await subscriptionCachingService.set(finalSubscription)

            // Notify only if the subscription actually changed
            if finalSubscription != previousSubscription {
                NotificationCenter.default.post(name: .subscriptionDidChange, object: self, userInfo: [UserDefaultsCacheKey.subscription: finalSubscription])
            }
            subscription = finalSubscription
        }

        if subscription.isActive {
            pixelHandler.handle(pixel: .subscriptionIsActive)
            pixelHandler.handle(pixel: .osDistributionActiveSubscription)
        }
        return subscription
    }

    /// Returns the cached subscription if available, firing the isActive pixel as a side effect.
    /// When no cache exists, throws `fallbackError` so callers propagate the appropriate error.
    private func cachedSubscriptionOrThrow(_ fallbackError: Error) async throws -> DuckDuckGoSubscription {
        guard let cached = await subscriptionCachingService.get() else {
            throw fallbackError
        }
        if cached.isActive {
            pixelHandler.handle(pixel: .subscriptionIsActive)
            pixelHandler.handle(pixel: .osDistributionActiveSubscription)
        }
        return cached
    }

    /// Enriches a subscription with tier features fetched from the backend.
    private func enrichSubscriptionWithFeatures(_ subscription: DuckDuckGoSubscription) async throws -> DuckDuckGoSubscription {
        Logger.subscription.log("Getting features for subscription: \(subscription.productId, privacy: .public)")
        let featuresResponse = try await subscriptionEndpointService.getSubscriptionTierFeatures(for: [subscription.productId])
        let features = featuresResponse.features[subscription.productId]?.map { $0.product } ?? []
        var enrichedSubscription = subscription
        enrichedSubscription.features = features
        return enrichedSubscription
    }

    public func isSubscriptionPresent() -> Bool {
        subscriptionCachingService.isPresent
    }

    public func ingestSubscription(_ subscription: DuckDuckGoSubscription) async throws -> DuckDuckGoSubscription {
        let enrichedSubscription: DuckDuckGoSubscription
        do {
            enrichedSubscription = try await enrichSubscriptionWithFeatures(subscription)
        } catch {
            // Enrichment failed (e.g. transient tier-features error) — cache the raw subscription
            // so isSubscriptionPresent() stays truthful for a caller that just confirmed a purchase.
            await subscriptionCachingService.set(subscription)
            NotificationCenter.default.post(name: .subscriptionDidChange, object: self, userInfo: [UserDefaultsCacheKey.subscription: subscription])
            throw error
        }
        await subscriptionCachingService.set(enrichedSubscription)
        NotificationCenter.default.post(name: .subscriptionDidChange, object: self, userInfo: [UserDefaultsCacheKey.subscription: enrichedSubscription])
        return enrichedSubscription
    }

    public func getSubscriptionFrom(lastTransactionJWSRepresentation: String) async throws -> DuckDuckGoSubscription? {
        do {
            let tokenContainer = try await oAuthClient.activate(withPlatformSignature: lastTransactionJWSRepresentation)
            let remoteSubscription = try await subscriptionEndpointService.getSubscription(accessToken: tokenContainer.accessToken)
            return try await ingestSubscription(remoteSubscription)
        } catch SubscriptionEndpointServiceError.noData {
            return nil
        } catch {
            throw error
        }
    }

    public func clearSubscriptionCache() {
        subscriptionCachingService.reset()
    }

    public func getTierProducts(location: TierProductsLocation, platform: String?) async throws -> GetTierProductsResponse {
        try await subscriptionEndpointService.getTierProducts(location: location, platform: platform)
    }

    public func subscriptionTierOptions() async -> Result<SubscriptionTierOptions, Error> {
        let subscription = try? await getSubscription(forceRefresh: false)
        return await tierOptionsProvider.subscriptionTierOptions(currentSubscription: subscription)
    }

    // MARK: - Purchase

    public func confirmPurchase(signature: String, experimentAttribution: PurchaseExperimentAttribution?) async throws -> DuckDuckGoSubscription {
        Logger.subscription.log("Confirming Purchase...")
        let accessToken = try await getTokenContainer(policy: .localValid).accessToken
        let confirmation = try await subscriptionEndpointService.confirmPurchase(accessToken: accessToken,
                                                                                 signature: signature,
                                                                                 experimentAttribution: experimentAttribution)
        let subscription = try await ingestSubscription(confirmation.subscription)
        Logger.subscription.log("Purchase confirmed!")
        return subscription
    }

    /// Checks if the user is eligible for a free trial.
    ///
    /// Returns `true` for Stripe-based purchases
    /// or delegates to the store purchase manager for App Store purchases.
    ///
    /// - Returns:
    ///   - `true` for Stripe platform
    ///   - `storePurchaseManager().isUserEligibleForFreeTrial()` for App Store.
    public func isUserEligibleForFreeTrial() -> Bool {
        if currentEnvironment.purchasePlatform == .stripe {
            return true
        }
        return storePurchaseManager().isUserEligibleForFreeTrial()
    }

    // MARK: - URLs

    public func url(for type: SubscriptionURL) -> URL {
        if let customBaseSubscriptionURL = currentEnvironment.customBaseSubscriptionURL,
           isInternalUserEnabled() {
            return type.subscriptionURL(withCustomBaseURL: customBaseSubscriptionURL, environment: currentEnvironment.serviceEnvironment)
        }

        return type.subscriptionURL(environment: currentEnvironment.serviceEnvironment)
    }

    public func urlForPurchaseFromRedirect(redirectURLComponents: URLComponents, tld: TLD) -> URL {
        let defaultPurchaseURL = url(for: .purchase)

        if var purchaseURLComponents = URLComponents(url: defaultPurchaseURL, resolvingAgainstBaseURL: true) {

            purchaseURLComponents.addingSubdomain(from: redirectURLComponents, tld: tld)
            purchaseURLComponents.addingPort(from: redirectURLComponents)
            purchaseURLComponents.addingFragment(from: redirectURLComponents)
            purchaseURLComponents.addingQueryItems(from: redirectURLComponents)

            return purchaseURLComponents.url ?? defaultPurchaseURL
        }

        return defaultPurchaseURL
    }

    public func getCustomerPortalURL() async throws -> URL {
        guard isUserAuthenticated else {
            throw SubscriptionTokenError.noTokenAvailable
        }

        let tokenContainer = try await getTokenContainer(policy: .localValid)
        // Get Stripe Customer Portal URL and update the model
        let serviceResponse = try await subscriptionEndpointService.getCustomerPortalURL(accessToken: tokenContainer.accessToken, externalID: tokenContainer.decodedAccessToken.externalID)
        guard let url = URL(string: serviceResponse.customerPortalUrl) else {
            throw SubscriptionManagerError.invalidPortalURL
        }
        return url
    }

    public func getWithdrawalEligibility() async throws -> WithdrawalEligibility {
        guard isUserAuthenticated else {
            throw SubscriptionTokenError.noTokenAvailable
        }

        let tokenContainer = try await getTokenContainer(policy: .localValid)
        return try await subscriptionEndpointService.getWithdrawalEligibility(accessToken: tokenContainer.accessToken)
    }

    public func withdrawSubscription() async throws -> WithdrawSubscriptionResponse {
        guard isUserAuthenticated else {
            throw SubscriptionTokenError.noTokenAvailable
        }

        let tokenContainer = try await getTokenContainer(policy: .localValid)
        return try await subscriptionEndpointService.withdrawSubscription(accessToken: tokenContainer.accessToken)
    }

    // MARK: - Authentication state

    public var isUserAuthenticated: Bool {
        do {
            let tokenContainer = try oAuthClient.currentTokenContainer()
            return tokenContainer != nil
        } catch {
            return cachedIsUserAuthenticated
        }
    }

    public var userEmail: String? {
        return (try? oAuthClient.currentTokenContainer())?.decodedAccessToken.email
    }

    public func localTokenState() -> LocalSubscriptionTokenState {
        localTokenSnapshot().state
    }

    private func localTokenSnapshot() -> LocalTokenSnapshot {
        do {
            guard let tokenContainer = try oAuthClient.currentTokenContainer() else {
                return .missing
            }
            return .present(tokenContainer)
        } catch {
            return .readError
        }
    }

    var cachedIsUserAuthenticated: Bool {
        userDefaults.isUserAuthenticated
    }

    private func updateCachedIsUserAuthenticated(_ newValue: Bool, userInitiated: Bool = false) {
        let currentCachedIsAuthenticated = self.userDefaults.isUserAuthenticated
        self.userDefaults.isUserAuthenticated = newValue

        // Send notification when the login changes
        switch (currentCachedIsAuthenticated, newValue) {
        case (false, true):
            Logger.subscription.log("Login detected")
            NotificationCenter.default.post(name: .accountDidSignIn, object: self, userInfo: nil)
        case (true, false):
            Logger.subscription.log("Logout detected")
            NotificationCenter.default.post(name: .accountDidSignOut, object: self, userInfo: nil)
        default:
            Logger.subscription.log("Login state unchanged - Current: \(currentCachedIsAuthenticated, privacy: .public), new: \(newValue, privacy: .public)")
        }

        if newValue == false {
            self.updateCachedUserEntitlements([], userInitiated: userInitiated)
        }
    }

    var cachedUserEntitlements: [SubscriptionEntitlement] {
        userDefaults.userEntitlements
    }

    private func updateCachedUserEntitlements(_ newEntitlements: [SubscriptionEntitlement], userInitiated: Bool = false) {
        let currentCachedUserEntitlements = self.userDefaults.userEntitlements
        self.userDefaults.userEntitlements = newEntitlements

        // Send notification when entitlements change
        if !SubscriptionEntitlement.areEntitlementsEqual(currentCachedUserEntitlements, newEntitlements) {
            Logger.subscription.log("Entitlements changed - New \(String(describing: newEntitlements), privacy: .public) Old \(String(describing: currentCachedUserEntitlements), privacy: .public)")
            let payload = EntitlementsDidChangePayload(entitlements: newEntitlements)

            var userInfo = payload.notificationUserInfo
            userInfo[EntitlementsDidChangePayload.userInitiatedEntitlementChangeKey] = userInitiated
            NotificationCenter.default.post(name: .entitlementsDidChange, object: self, userInfo: userInfo)
        }
    }

    // MARK: - Tokens

    @_spi(SubscriptionDebug)
    @discardableResult public func getTokenContainer(policy: AuthTokensCachePolicy) async throws(SubscriptionTokenError) -> TokenContainer {
        try await getTokenContainerReportingRecovery(policy: policy).tokenContainer
    }

    /// Gets the token container as `getTokenContainer(policy:)` does.
    /// - Parameter policy: How to get the token.
    /// - Returns: The token container, and whether it was recovered after the token request failed rather than returned by it.
    private func getTokenContainerReportingRecovery(policy: AuthTokensCachePolicy) async throws(SubscriptionTokenError) -> (tokenContainer: TokenContainer, recovered: Bool) {
        Logger.subscriptionTokensManagement.log("Get tokens \(policy.description, privacy: .public)")
        // Snapshot of the stored token before the request, used to detect a replacement and for the sign-out pixel
        let tokenBeforeAttempt = localTokenSnapshot()

        do {
            // Get the token, refreshing it or creating an account as the policy requires, and update the cached state
            let resultTokenContainer = try await oAuthClient.getTokens(policy: policy)
            let newEntitlements = resultTokenContainer.decodedAccessToken.subscriptionEntitlements

            self.updateCachedUserEntitlements(newEntitlements)
            self.updateCachedIsUserAuthenticated(true)
            return (resultTokenContainer, false)
        } catch OAuthClientError.missingTokenContainer {
            // No token stored: restore it from the backup if possible
            if let restored = await restoreMissingToken() {
                return (restored, true)
            }
            // Expected when no tokens are available
            self.updateCachedUserEntitlements([])
            throw .noTokenAvailable
        } catch let tokenRequestError {
            // Any other failure: report it, then handle the server rejections
            pixelHandler.handle(pixel: SubscriptionPixelType.getTokensError(SubscriptionTokenCachePolicy(policy), tokenRequestError))
            Logger.subscriptionTokensManagement.error("Getting token \(policy, privacy: .public) failed: \(tokenRequestError, privacy: .public)")

            switch tokenRequestError {
            case OAuthClientError.unknownAccount:
                // The account doesn't exist on the server: sign out without trying to recover, and delete the backup of that account
                let failedRequest = await captureFailedTokenRequestState(policy: policy, tokenBeforeAttempt: tokenBeforeAttempt)
                await automaticallySignOut(recoveryOutcome: .notApplicable,
                                           backupOutcome: .notApplicable,
                                           failedRequest: failedRequest,
                                           triggeringError: tokenRequestError,
                                           notifyUI: true,
                                           removingBackup: true)
                throw .noTokenAvailable

            case OAuthClientError.invalidTokenRequest:
                // The refresh was rejected, but a new valid token was stored in the meantime (for example by another process): use it
                if case .present(let before) = tokenBeforeAttempt,
                   case .present(let stored) = localTokenSnapshot(),
                   stored.refreshToken != before.refreshToken,
                   !stored.decodedRefreshToken.isExpired() {
                    Logger.subscriptionTokensManagement.log("Refresh was rejected but the stored token was already replaced, using it")
                    authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(outcome: .succeeded,
                                                                                    method: nil,
                                                                                    backupOutcome: .notAttempted,
                                                                                    error: nil,
                                                                                    signedOut: false)
                    updateCachedUserEntitlements(stored.decodedAccessToken.subscriptionEntitlements)
                    updateCachedIsUserAuthenticated(true)
                    return (stored, true)
                }
                let failedRequest = await captureFailedTokenRequestState(policy: policy, tokenBeforeAttempt: tokenBeforeAttempt)
                pixelHandler.handle(pixel: .invalidRefreshToken)

                // Recover the token through the recovery coordinator (in the apps: backup, then App Store restore) and return it
                var recoveryReport: TokenRecoveryReport?
                do {
                    let recoveredTokenContainer = try await recoverToken(trigger: .invalidToken,
                                                                         deadPrimary: tokenBeforeAttempt.tokenContainer,
                                                                         report: &recoveryReport)
                    updateCachedUserEntitlements(recoveredTokenContainer.decodedAccessToken.subscriptionEntitlements)
                    updateCachedIsUserAuthenticated(true)
                    pixelHandler.handle(pixel: .invalidRefreshTokenRecovered(recoveryReport?.recoveredBy))
                    authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(outcome: .succeeded,
                                                                                    method: recoveryReport?.recoveredBy,
                                                                                    backupOutcome: BackupRecoveryOutcome(recoveryReport?.result(of: .backup)),
                                                                                    error: nil,
                                                                                    signedOut: false)
                    return (recoveredTokenContainer, true)
                } catch TokenBackupError.sessionChanged {
                    // The user signed out, signed in or switched account during the recovery: keep that session, don't sign out
                    Logger.subscriptionTokensManagement.log("The session changed during token recovery, keeping the current session")
                    if case .present(let current) = localTokenSnapshot(),
                       current.refreshToken != failedRequest.tokenAfterAttempt.tokenContainer?.refreshToken,
                       !current.decodedRefreshToken.isExpired() {
                        authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(outcome: .succeeded,
                                                                                        method: nil,
                                                                                        backupOutcome: .sessionChanged,
                                                                                        error: nil,
                                                                                        signedOut: false)
                        updateCachedUserEntitlements(current.decodedAccessToken.subscriptionEntitlements)
                        updateCachedIsUserAuthenticated(true)
                        return (current, true)
                    }
                    // The App Store restore didn't run, so this is `notAttempted`, as before the backup token existed
                    authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(outcome: .notAttempted,
                                                                                    method: nil,
                                                                                    backupOutcome: .sessionChanged,
                                                                                    error: nil,
                                                                                    signedOut: false)
                    // Nothing was signed out here: the error says whether the user is signed out now
                    throw isUserAuthenticated ? .tokenTemporarilyUnavailable(underlying: TokenBackupError.sessionChanged) : .noTokenAvailable
                } catch let recoveryError {
                    // The recovery failed or didn't apply: sign out.
                    // `TokenRecoveryNotAttempted` means no restore ran (no coordinator, or no strategy applied), which is a different finding from a restore that ran and failed to yield a valid token.
                    // Either way the refresh is a failure.
                    let notAttempted = recoveryError is TokenRecoveryNotAttempted
                    Logger.subscriptionTokensManagement.error("Token recovery \(notAttempted ? "not attempted" : "failed", privacy: .public), signing out: \(String(describing: recoveryError), privacy: .public)")
                    // The recovery outcome reports `failed` only when the App Store restore ran, as before the backup token existed;
                    // the backup restore is reported as the backup outcome
                    let appStoreRestoreRan = Self.appStoreRestoreRan(in: recoveryReport)
                    let backupOutcome = BackupRecoveryOutcome(recoveryReport?.result(of: .backup))
                    await automaticallySignOut(recoveryOutcome: appStoreRestoreRan ? .failed : .notAttempted,
                                               backupOutcome: backupOutcome,
                                               failedRequest: failedRequest,
                                               triggeringError: tokenRequestError,
                                               notifyUI: false,
                                               removingBackup: false)
                    pixelHandler.handle(pixel: .invalidRefreshTokenSignedOut)
                    authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(
                        outcome: appStoreRestoreRan ? .failed : .notAttempted,
                        method: nil,
                        backupOutcome: backupOutcome,
                        error: appStoreRestoreRan ? recoveryError : nil,
                        signedOut: true)
                    throw .noTokenAvailable
                }

            default:
                // Other errors, such as network or keychain failures, keep the session and are thrown
                throw .tokenTemporarilyUnavailable(underlying: tokenRequestError)
            }
        }
    }

    /// The state a failed token request leaves behind, as it stood before any recovery ran.
    private struct FailedTokenRequestState {
        let policy: AuthTokensCachePolicy
        let tokenBeforeAttempt: LocalTokenSnapshot
        let tokenAfterAttempt: LocalTokenSnapshot
        let cachedSubscription: DuckDuckGoSubscription?
        let capturedAt: Date
    }

    /// Snapshots what the sign-out pixel reports about a failed token request. Call this in the
    /// `catch`, never at sign-out time: recovery runs in between and rewrites both the stored token
    /// container and the subscription cache.
    private func captureFailedTokenRequestState(policy: AuthTokensCachePolicy,
                                                tokenBeforeAttempt: LocalTokenSnapshot) async -> FailedTokenRequestState {
        FailedTokenRequestState(policy: policy,
                                tokenBeforeAttempt: tokenBeforeAttempt,
                                tokenAfterAttempt: localTokenSnapshot(),
                                cachedSubscription: await subscriptionCachingService.get(),
                                capturedAt: Date())
    }

    // MARK: - Token recovery

    /// No recovery ran: no coordinator is set, or no recovery strategy applies.
    private struct TokenRecoveryNotAttempted: DDGError {
        static var errorDomain: String { "com.duckduckgo.subscription.SubscriptionManagerError" }
        var errorCode: Int { 12006 }
        var description: String { "Token recovery was not attempted" }
    }

    /// Runs `tokenRecoveryCoordinator` for `trigger` and returns the token it stored.
    /// - Parameters:
    ///   - trigger: What made the recovery necessary.
    ///   - deadPrimary: The token container whose refresh was rejected, or nil when none is stored.
    /// - Returns: The recovered token container.
    /// - Throws: As `recoverToken(trigger:deadPrimary:report:)`.
    private func recoverToken(trigger: TokenRecoveryTrigger, deadPrimary: TokenContainer?) async throws -> TokenContainer {
        var report: TokenRecoveryReport?
        return try await recoverToken(trigger: trigger, deadPrimary: deadPrimary, report: &report)
    }

    /// Runs `tokenRecoveryCoordinator` for `trigger` and returns the token it stored.
    /// - Parameters:
    ///   - trigger: What made the recovery necessary.
    ///   - deadPrimary: The token container whose refresh was rejected, or nil when none is stored.
    ///   - report: Set to what the recovery did. Left unchanged when no coordinator is set.
    /// - Returns: The recovered token container.
    /// - Throws: `TokenRecoveryNotAttempted` when no coordinator is set or no recovery applies,
    ///   `TokenBackupError.sessionChanged` when the session changed during the recovery,
    ///   `SubscriptionTokenError.noTokenAvailable` when the recovery left no usable token, otherwise the recovery failure.
    private func recoverToken(trigger: TokenRecoveryTrigger,
                              deadPrimary: TokenContainer?,
                              report: inout TokenRecoveryReport?) async throws -> TokenContainer {
        guard let tokenRecoveryCoordinator else {
            Logger.subscriptionTokensManagement.log("Token recovery not possible, no coordinator configured, trigger: \(trigger.rawValue, privacy: .public)")
            throw TokenRecoveryNotAttempted()
        }

        Logger.subscriptionTokensManagement.log("Attempting token recovery, trigger: \(trigger.rawValue, privacy: .public)")

        let recoveryReport = await tokenRecoveryCoordinator.recover(TokenRecoveryContext(trigger: trigger, deadPrimary: deadPrimary))
        report = recoveryReport
        switch recoveryReport.result {
        case .recovered:
            break
        case .notApplicable:
            throw TokenRecoveryNotAttempted()
        case .sessionChanged:
            throw TokenBackupError.sessionChanged
        case .failed(let error):
            throw error
        }

        guard let currentTokenContainer = try oAuthClient.currentTokenContainer(),
              !currentTokenContainer.decodedRefreshToken.isExpired() else {
            Logger.subscriptionTokensManagement.log("Recovery failed: the refresh token is missing or still expired after the recovery attempt.")
            throw SubscriptionTokenError.noTokenAvailable
        }
        return currentTokenContainer
    }

    /// Whether the App Store restore ran during a recovery.
    /// - Parameter report: What the recovery did, or nil when no recovery ran.
    /// - Returns: `true` when the App Store strategy ran and applied, even if it didn't yield a valid token.
    private static func appStoreRestoreRan(in report: TokenRecoveryReport?) -> Bool {
        guard let result = report?.result(of: .appStore) else { return false }
        if case .notApplicable = result { return false }
        return true
    }

    public func waitForBackupRenewal() async {
        await oAuthClient.waitForBackupRenewal()
    }

    public func restoreMissingTokenIfPossible() async {
        guard await restoreMissingToken() != nil else { return }
        _ = try? await getSubscription(forceRefresh: true)
    }

    /// Restores the current token from the backup when none is stored, and updates the cached entitlements and authentication state.
    /// - Returns: The restored token container, or nil when a token is stored, no recovery is configured, or the restore fails.
    private func restoreMissingToken() async -> TokenContainer? {
        guard tokenRecoveryCoordinator != nil, localTokenSnapshot() == .missing else { return nil }
        guard let restored = try? await recoverToken(trigger: .missingToken, deadPrimary: nil) else { return nil }
        updateCachedUserEntitlements(restored.decodedAccessToken.subscriptionEntitlements)
        updateCachedIsUserAuthenticated(true)
        return restored
    }

    // MARK: - Token adoption

    public func adopt(accessToken: String, refreshToken: String) async throws {
        Logger.subscriptionTokensManagement.log("Adopting and decoding token container")
        let tokenContainer = try await oAuthClient.decode(accessToken: accessToken, refreshToken: refreshToken, refreshID: nil)
        // This entry point is the subscription page email-restore flow.
        try await adopt(tokenContainer: tokenContainer, source: .webRestore)
    }

    public func makeSessionHandoff() async throws(SubscriptionSessionHandoffError) -> SubscriptionSessionHandoff {
        var tokenContainer: TokenContainer
        do throws(SubscriptionTokenError) {
            tokenContainer = try await getTokenContainer(policy: .localValid)
        } catch {
            throw .exportFailed(error)
        }

        // A branch that ends in recovery means the handed-off refresh token is no longer valid: hand off the recovered session instead, at most once
        for _ in 1...2 {
            let handoff: SubscriptionSessionHandoff
            do {
                handoff = try SubscriptionSessionHandoff(tokenContainer: tokenContainer)
            } catch {
                throw .exportFailed(.tokenTemporarilyUnavailable(underlying: error))
            }

            // It’s important to force refresh the token here to immediately branch the token kept by this process from the one handed off.
            // See discussion https://app.asana.com/0/1199230911884351/1208785842165508/f
            let branch: (tokenContainer: TokenContainer, recovered: Bool)
            do throws(SubscriptionTokenError) {
                branch = try await getTokenContainerReportingRecovery(policy: .localForceRefresh)
            } catch {
                throw .branchFailed(error)
            }
            guard branch.recovered else {
                return handoff
            }
            Logger.subscriptionTokensManagement.log("Branching the handed-off token was rejected, handing off the recovered session")
            tokenContainer = branch.tokenContainer
        }
        throw .branchFailed(.tokenTemporarilyUnavailable(underlying: OAuthClientError.invalidTokenRequest(nil)))
    }

    public func adoptSession(_ handoff: SubscriptionSessionHandoff) async throws {
        try await adopt(tokenContainer: handoff.tokenContainer, source: .vpn)
    }

    func adopt(tokenContainer: TokenContainer, source: AuthV2TokenAdoptionWideEventData.AdoptionSource?) async throws {
        let adoptionID = UUID().uuidString

        if isAuthV2WideEventEnabled(), let wideEvent {
            let globalData = WideEventGlobalData(id: adoptionID)
            let data = AuthV2TokenAdoptionWideEventData(globalData: globalData)
            data.failingStep = .adoptingToken
            data.adoptionSource = source
            wideEvent.startFlow(data)
        }

        do {
            Logger.subscriptionTokensManagement.log("Adopting token container")

            try oAuthClient.adopt(tokenContainer: tokenContainer)

            if isAuthV2WideEventEnabled(), let wideEvent {
                wideEvent.updateFlow(globalID: adoptionID) { (event: inout AuthV2TokenAdoptionWideEventData) in
                    event.failingStep = .refreshingToken
                }
            }

            // It’s important to force refresh the token to immediately branch from the one received.
            // See discussion https://app.asana.com/0/1199230911884351/1208785842165508/f
            let refreshedTokenContainer = try await oAuthClient.getTokens(policy: .localForceRefresh, trigger: .tokenAdoption)

            updateCachedIsUserAuthenticated(true)
            updateCachedUserEntitlements(refreshedTokenContainer.decodedAccessToken.subscriptionEntitlements)

            if isAuthV2WideEventEnabled(), let wideEvent, let data = wideEvent.getFlowData(AuthV2TokenAdoptionWideEventData.self, globalID: adoptionID) {
                data.failingStep = nil
                wideEvent.completeFlow(data, status: .success(reason: nil), onComplete: { _, _ in })
            }
        } catch {
            if isAuthV2WideEventEnabled(), let wideEvent, let data = wideEvent.getFlowData(AuthV2TokenAdoptionWideEventData.self, globalID: adoptionID) {
                data.errorData = WideEventErrorData(error: error)
                wideEvent.completeFlow(data, status: .failure, onComplete: { _, _ in })
            }

            throw error
        }
    }

    // MARK: - Sign-out and session cleanup

    public func signOut(notifyUI: Bool, userInitiated: Bool) async {
        await clearSession(notifyUI: notifyUI, userInitiated: userInitiated, revokeOnServer: true, removingBackup: true)
    }

    public func removeLocalAccount() throws {
        Logger.subscriptionTokensManagement.log("Removing local account")
            updateCachedIsUserAuthenticated(false)
        try oAuthClient.removeLocalAccount(includingBackup: false)
    }

    private func automaticallySignOut(recoveryOutcome: SubscriptionAutomaticSignOutPixelData.RecoveryOutcome,
                                      backupOutcome: BackupRecoveryOutcome,
                                      failedRequest: FailedTokenRequestState,
                                      triggeringError: Error,
                                      notifyUI: Bool,
                                      removingBackup: Bool) async {
        await clearSession(notifyUI: notifyUI, userInitiated: false, revokeOnServer: false, removingBackup: removingBackup)

        let data = SubscriptionAutomaticSignOutPixelData(recoveryOutcome: recoveryOutcome,
                                                         backupOutcome: backupOutcome,
                                                         policy: failedRequest.policy,
                                                         tokenBeforeAttempt: failedRequest.tokenBeforeAttempt,
                                                         tokenAfterAttempt: failedRequest.tokenAfterAttempt,
                                                         cachedSubscription: failedRequest.cachedSubscription,
                                                         localTokenStateAfterSignOut: localTokenState(),
                                                         now: failedRequest.capturedAt)
        pixelHandler.handle(pixel: .automaticSignOut(data, triggeringError))
    }

    /// Signs the user out by removing the stored tokens, the cached subscription and the cached authentication state.
    /// - Parameters:
    ///   - notifyUI: Whether to publish the authentication state change so the UI updates.
    ///   - userInitiated: Whether the user requested the sign-out. Only used when `notifyUI` is `true`.
    ///   - revokeOnServer: Whether this is an explicit sign-out. When `true`, calls `OAuthClient.logout()`, which records the sign-out cut-off,
    ///     deletes the backup token and calls `/logout`, revoking every token issued from the same login, including the ones held by other
    ///     processes. When `false`, only the local tokens are removed.
    ///   - removingBackup: Whether the backup token is deleted. Must be `true` when `revokeOnServer` is `true`, since `logout()` always
    ///     deletes it. When `false`, the backup is kept.
    private func clearSession(notifyUI: Bool, userInitiated: Bool, revokeOnServer: Bool, removingBackup: Bool) async {
        Logger.subscriptionTokensManagement.log("SignOut: Removing all traces of the subscription and account. Notify UI: \(notifyUI, privacy: .public), User Initiated: \(userInitiated, privacy: .public), Revoke on server: \(revokeOnServer, privacy: .public)")

        if revokeOnServer {
            do {
                try await oAuthClient.logout()
            } catch {
                Logger.subscriptionTokensManagement.error("SignOut: Failed to log out: \(String(describing: error), privacy: .public)")
            }
        } else {
            do {
                try oAuthClient.removeLocalAccount(includingBackup: removingBackup)
            } catch {
                Logger.subscriptionTokensManagement.error("SignOut: Failed to remove the current token: \(String(describing: error), privacy: .public)")
            }
        }
        subscriptionCachingService.reset()

        if notifyUI {
                updateCachedIsUserAuthenticated(false, userInitiated: userInitiated)
        } else {
            // skipping cached setter for avoiding notification
            userDefaults.isUserAuthenticated = false
            userDefaults.userEntitlements = []
        }
    }

    // MARK: - Features

    public func currentSubscriptionFeatures(forceRefresh: Bool) async throws -> [SubscriptionEntitlement] {
        guard let currentSubscription = try await getSubscription(forceRefresh: forceRefresh) else { return [] }
        return currentSubscription.features ?? []
    }

    public func isFeatureIncludedInSubscription(_ feature: SubscriptionEntitlement) async throws -> Bool {
        try await currentSubscriptionFeatures(forceRefresh: false).contains(feature)
    }

    public func isFeatureEnabled(_ feature: SubscriptionEntitlement) async throws -> Bool {
        do {
            guard isUserAuthenticated else { return false }
            let tokenContainer = try await getTokenContainer(policy: .localValid)
            return tokenContainer.decodedAccessToken.subscriptionEntitlements.contains(feature)
        } catch {
            // Fallback to the cached user entitlements in case of keychain reading error
            Logger.subscription.error("Failed to read user entitlements from keychain: \(error, privacy: .public)")
            return self.cachedUserEntitlements.contains(feature)
        }
    }

    public func getAllEntitlementStatus() async -> EntitlementStatus {
        do {
            guard isUserAuthenticated else { return .empty }
            let tokenContainer = try await getTokenContainer(policy: .localValid)
            let entitlements = tokenContainer.decodedAccessToken.subscriptionEntitlements
            return EntitlementStatus(enabledEntitlements: entitlements)
        } catch {
            // Fallback to the cached user entitlements in case of keychain reading error
            Logger.subscription.error("Failed to read user entitlements from keychain: \(error, privacy: .public)")
            return EntitlementStatus(enabledEntitlements: self.cachedUserEntitlements)
        }
    }

}

extension DefaultSubscriptionManager: SubscriptionTokenProvider {
    public func accessToken() async throws(SubscriptionTokenError) -> String {
        try await getTokenContainer(policy: .localValid).accessToken
    }
}

extension DefaultSubscriptionManager {

    public func account() async throws(SubscriptionTokenError) -> SubscriptionAccount {
        SubscriptionAccount(try await getTokenContainer(policy: .local))
    }

    public func entitlements() async throws(SubscriptionTokenError) -> [SubscriptionEntitlement] {
        try await getTokenContainer(policy: .localValid).decodedAccessToken.subscriptionEntitlements
    }

    public func refreshEntitlements() async {
        _ = try? await getTokenContainer(policy: .localForceRefresh)
    }
}

fileprivate extension UserDefaults {

    var cachedHasAppStoreProductsAvailable: Bool? {
        get { object(forKey: DefaultSubscriptionManager.hasAppStoreProductsAvailableKey) as? Bool }
        set { set(newValue, forKey: DefaultSubscriptionManager.hasAppStoreProductsAvailableKey) }
    }

    private static let isUserAuthenticatedKey = "com.duckduckgo.subscription.isUserAuthenticated"
    var isUserAuthenticated: Bool {
        get {
            return bool(forKey: Self.isUserAuthenticatedKey)
        }
        set {
            set(newValue, forKey: Self.isUserAuthenticatedKey)
        }
    }

    private static let userEntitlementsKey = "com.duckduckgo.subscription.userEntitlements"
    var userEntitlements: [SubscriptionEntitlement] {
        get {
            guard let data = self.data(forKey: Self.userEntitlementsKey) else {
                return []
            }
            guard let entitlements = try? JSONDecoder().decode([SubscriptionEntitlement].self, from: data) else {
                assertionFailure("Error decoding user entitlements")
                Logger.subscription.fault("Error decoding user entitlements")
                return []
            }
            return entitlements
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue)  else {
                assertionFailure("Error encoding user entitlements")
                Logger.subscription.fault("Error encoding user entitlements")
                return
            }
            self.set(data, forKey: Self.userEntitlementsKey)
        }
    }
}
