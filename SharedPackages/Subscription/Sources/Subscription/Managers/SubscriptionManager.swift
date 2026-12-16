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

/// Everything `DefaultSubscriptionManager` does. Apps and extensions depend on the role protocols instead.
protocol SubscriptionManager: SubscriptionStatusProviding,
                              SubscriptionURLProviding,
                              SubscriptionAccountManaging,
                              SubscriptionPurchasing,
                              SubscriptionAccessTokenProviding,
                              SubscriptionSessionExporting,
                              SubscriptionSessionAdopting,
                              SubscriptionTokenRefreshing,
                              SubscriptionDebugging {

    // MARK: - Subscription retrieval and caching

    /// Ingests a subscription by enriching it with tier features, caching it, and delivering a `.subscriptionChanged` update.
    func ingestSubscription(_ subscription: DuckDuckGoSubscription) async throws -> DuckDuckGoSubscription

    /// Tries to activate a subscription using a platform signature. Signs the user in with the activated account, unless the
    /// user was signed out and the subscription isn't active.
    /// - Parameter lastTransactionJWSRepresentation: A platform signature coming from the AppStore
    /// - Returns: A subscription if found
    /// - Throws: An error if the access token is not available or something goes wrong in the api requests
    func getSubscriptionFrom(lastTransactionJWSRepresentation: String) async throws -> DuckDuckGoSubscription?

    func getTierProducts(location: TierProductsLocation, platform: String?) async throws -> GetTierProductsResponse

    // MARK: - Purchase

    /// Confirm a purchase with a platform signature
    func confirmPurchase(signature: String, experimentAttribution: PurchaseExperimentAttribution?) async throws -> DuckDuckGoSubscription

    /// Delivers a `.purchased` update to the update streams, and ends any pending activation, so the activation check doesn't
    /// report the same purchase again.
    /// - Parameter isFreeTrial: Whether the purchase started a free trial, or nil when unknown.
    func reportPurchase(isFreeTrial: Bool?)

    /// Records that a completed purchase couldn't be confirmed as active yet, so the subscription shows as activating and
    /// `activatePendingSubscriptionIfNeeded(userInitiated:)` keeps checking. The check delivers `.purchased` once the
    /// subscription is active. Only the browser records it.
    /// - Parameter isFreeTrial: Whether the purchase started a free trial, or nil when unknown.
    func markActivationPending(isFreeTrial: Bool?)

    // MARK: - Sign-out and session cleanup

    /// Remove the stored token container and the legacy token
    func removeLocalAccount() throws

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

/// Runs at most one pending activation check at a time, and starts the checks the app runs on its own at most once per interval.
final class SubscriptionActivationCheckScheduler: @unchecked Sendable {

    private let lock = NSLock()
    private let automaticCheckInterval: TimeInterval
    private var inFlight: Task<Void, Never>?
    private var lastStart: Date?

    /// Creates a scheduler.
    /// - Parameter automaticCheckInterval: The shortest time between the starts of two checks the app runs on its own.
    init(automaticCheckInterval: TimeInterval) {
        self.automaticCheckInterval = automaticCheckInterval
    }

    /// Returns the check in flight, or starts `check`.
    /// - Parameters:
    ///   - userInitiated: Whether the user asked for the check. A user-initiated check starts however recently the last one did.
    ///   - check: The check to run.
    /// - Returns: The check to wait for, or nil when an automatic check started less than the interval ago.
    func run(userInitiated: Bool, _ check: @escaping @Sendable () async -> Void) -> Task<Void, Never>? {
        lock.lock()
        defer { lock.unlock() }
        if let inFlight {
            return inFlight
        }
        let now = Date()
        if !userInitiated, let lastStart, now.timeIntervalSince(lastStart) < automaticCheckInterval {
            return nil
        }
        lastStart = now
        let task = Task {
            await check()
            self.finish()
        }
        inFlight = task
        return task
    }

    private func finish() {
        lock.lock()
        defer { lock.unlock() }
        inFlight = nil
    }
}

/// Single entry point for everything related to Subscription. This manager is disposable, every time something related to the environment changes this need to be recreated.
final class DefaultSubscriptionManager: SubscriptionManager {

    static let hasAppStoreProductsAvailableKey = "com.duckduckgo.subscription.hasAppStoreProductsAvailable"

    var oAuthClient: any OAuthClient
    private let _storePurchaseManager: StorePurchaseManager?
    let subscriptionEndpointService: SubscriptionEndpointService
    private let subscriptionCachingService: SubscriptionCachingService
    private let pixelHandler: SubscriptionPixelHandling
    /// Recovers the current token after a rejected refresh or when none is stored. When nil, no recovery is attempted.
    /// Only a `.browser` manager can recover a token.
    var tokenRecoveryCoordinator: TokenRecoveryCoordinator? {
        didSet {
            if tokenRecoveryCoordinator != nil && process != .browser {
                assertionFailure("Only the browser can recover a token")
            }
        }
    }
    /// The process this manager runs in. Only `.browser` signs the user out automatically.
    private let process: SubscriptionProcess
    /// Whether a `.vpnTunnel` process has a session. Starts as true, and turns false when the tunnel's token is gone for good.
    private let tunnelAuthentication: Locked<Bool>
    private var isTunnelAuthenticated: Bool {
        get { tunnelAuthentication.wrappedValue }
        set { tunnelAuthentication.wrappedValue = newValue }
    }
    /// Reads whether this process has a session. `isUserAuthenticated` and the update streams both read it.
    private let readIsAuthenticated: () -> Bool
    public let currentEnvironment: SubscriptionEnvironment
    private let isInternalUserEnabled: () -> Bool
    private let userDefaults: UserDefaults
    private let hasAppStoreProductsAvailableSubject = PassthroughSubject<Bool, Never>()
    public private(set) var hasResolvedAppStoreProducts = false
    private var cancellables = Set<AnyCancellable>()
    private let requestCoalescer = SubscriptionRequestCoalescer()
    private let wideEvent: WideEventManaging?
    let pendingTransactionHandler: any PendingTransactionHandling
    private let isAuthV2WideEventEnabled: () -> Bool
    private let authV2TokenRefreshInstrumentation: AuthV2TokenRefreshInstrumenting?
    private let tierOptionsProvider: SubscriptionTierOptionsProviding
    /// Delivers the subscription updates. The authentication flag, the entitlements and the pending activation change only through it.
    private let updateBroadcaster: SubscriptionUpdateBroadcaster
    /// The shortest time between two pending activation checks the app starts on its own.
    static let automaticActivationCheckInterval: TimeInterval = 60
    private let activationCheckScheduler = SubscriptionActivationCheckScheduler(automaticCheckInterval: DefaultSubscriptionManager.automaticActivationCheckInterval)
    /// How long token recoveries may keep failing with errors that can't be classified before the token counts as unrecoverable.
    static let unclassifiedRecoveryFailureLimit: TimeInterval = .days(2)
    private let now: () -> Date

    convenience init(storePurchaseManager: StorePurchaseManager? = nil,
                     oAuthClient: any OAuthClient,
                     userDefaults: UserDefaults,
                     subscriptionEndpointService: DefaultSubscriptionEndpointService,
                     subscriptionEnvironment: SubscriptionEnvironment,
                     process: SubscriptionProcess,
                     pixelHandler: SubscriptionPixelHandling,
                     initForPurchase: Bool = true,
                     isInternalUserEnabled: @escaping () -> Bool = { false },
                     wideEvent: WideEventManaging? = nil,
                     isAuthV2WideEventEnabled: @escaping () -> Bool = { false },
                     authV2TokenRefreshInstrumentation: DefaultAuthV2TokenRefreshInstrumentation? = nil,
                     isStripeProductsByPlanCountryEnabled: @escaping () -> Bool = { true },
                     pendingTransactionHandler: (any PendingTransactionHandling)? = nil) {
        self.init(storePurchaseManager: storePurchaseManager,
                  oAuthClient: oAuthClient,
                  userDefaults: userDefaults,
                  subscriptionEndpointService: subscriptionEndpointService as SubscriptionEndpointService,
                  subscriptionEnvironment: subscriptionEnvironment,
                  process: process,
                  pixelHandler: pixelHandler,
                  initForPurchase: initForPurchase,
                  isInternalUserEnabled: isInternalUserEnabled,
                  wideEvent: wideEvent,
                  isAuthV2WideEventEnabled: isAuthV2WideEventEnabled,
                  authV2TokenRefreshInstrumentation: authV2TokenRefreshInstrumentation as AuthV2TokenRefreshInstrumenting?,
                  isStripeProductsByPlanCountryEnabled: isStripeProductsByPlanCountryEnabled,
                  pendingTransactionHandler: pendingTransactionHandler)
    }

    init(storePurchaseManager: StorePurchaseManager? = nil,
         oAuthClient: any OAuthClient,
         userDefaults: UserDefaults,
         subscriptionEndpointService: SubscriptionEndpointService,
         subscriptionCachingService: SubscriptionCachingService = DefaultSubscriptionCachingService(),
         subscriptionEnvironment: SubscriptionEnvironment,
         process: SubscriptionProcess,
         pixelHandler: SubscriptionPixelHandling,
         initForPurchase: Bool = true,
         isInternalUserEnabled: @escaping () -> Bool = { false },
         wideEvent: WideEventManaging? = nil,
         isAuthV2WideEventEnabled: @escaping () -> Bool = { false },
         authV2TokenRefreshInstrumentation: AuthV2TokenRefreshInstrumenting? = nil,
         isStripeProductsByPlanCountryEnabled: @escaping () -> Bool = { true },
         tierOptionsProvider: SubscriptionTierOptionsProviding? = nil,
         pendingTransactionHandler: (any PendingTransactionHandling)? = nil,
         now: @escaping () -> Date = { Date() }) {
        self._storePurchaseManager = storePurchaseManager
        self.now = now
        self.oAuthClient = oAuthClient
        self.userDefaults = userDefaults
        self.subscriptionEndpointService = subscriptionEndpointService
        self.subscriptionCachingService = subscriptionCachingService
        self.currentEnvironment = subscriptionEnvironment
        Logger.subscription.log("Subscription manager created, \(subscriptionEnvironment.description, privacy: .public)")
        self.process = process
        self.pixelHandler = pixelHandler
        self.isInternalUserEnabled = isInternalUserEnabled
        self.wideEvent = wideEvent
        self.pendingTransactionHandler = pendingTransactionHandler ?? DefaultPendingTransactionHandler(userDefaults: userDefaults, pixelHandler: pixelHandler)
        self.isAuthV2WideEventEnabled = isAuthV2WideEventEnabled
        self.authV2TokenRefreshInstrumentation = authV2TokenRefreshInstrumentation
        let tunnelAuthentication = Locked(wrappedValue: true)
        self.tunnelAuthentication = tunnelAuthentication
        let readIsAuthenticated: () -> Bool = process == .vpnTunnel
            ? { tunnelAuthentication.wrappedValue }
            : { [userDefaults] in userDefaults.isUserAuthenticated }
        self.readIsAuthenticated = readIsAuthenticated
        self.updateBroadcaster = SubscriptionUpdateBroadcaster { [userDefaults] in
            (readIsAuthenticated(),
             userDefaults.userEntitlements,
             userDefaults.pendingActivation != nil)
        }
        self.tierOptionsProvider = tierOptionsProvider ?? DefaultSubscriptionTierOptionsProvider(
            subscriptionEnvironmentPlatform: subscriptionEnvironment.purchasePlatform,
            storePurchaseManager: storePurchaseManager,
            subscriptionEndpointService: subscriptionEndpointService,
            isStripeProductsByPlanCountryEnabled: isStripeProductsByPlanCountryEnabled
        )
        reconcileAuthenticationStateIfNeeded()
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

    static func loadEnvironmentFrom(userDefaults: UserDefaults) -> SubscriptionEnvironment? {
        SubscriptionEnvironment.saved(in: userDefaults)
    }

    static func save(subscriptionEnvironment: SubscriptionEnvironment, userDefaults: UserDefaults) {
        subscriptionEnvironment.save(in: userDefaults)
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

    // MARK: - Purchase and restore flows

    @available(iOS 15.0, *)
    func makeAppStorePurchaseFlow() -> any AppStorePurchaseFlow {
        DefaultAppStorePurchaseFlow(subscriptionManager: self,
                                    storePurchaseManager: storePurchaseManager(),
                                    appStoreRestoreFlow: makeAppStoreRestoreFlow(),
                                    wideEvent: wideEvent,
                                    pendingTransactionHandler: pendingTransactionHandler)
    }

    @available(iOS 15.0, *)
    func makeAppStoreRestoreFlow() -> any AppStoreRestoreFlow {
        DefaultAppStoreRestoreFlow(subscriptionManager: self,
                                   storePurchaseManager: storePurchaseManager(),
                                   pendingTransactionHandler: pendingTransactionHandler)
    }

    func makeStripePurchaseFlow() -> any StripePurchaseFlow {
        DefaultStripePurchaseFlow(subscriptionManager: self)
    }

    // MARK: - App Store

    var purchasedProductIDs: [String] {
        _storePurchaseManager?.purchasedProductIDs ?? []
    }

    @available(iOS 15.0, *)
    @MainActor func syncAppleIDAccount() async throws {
        try await storePurchaseManager().syncAppleIDAccount()
    }

    @available(iOS 15.0, *)
    @MainActor func updateAvailableProducts() async {
        await storePurchaseManager().updateAvailableProducts()
    }

    @available(iOS 15.0, *)
    @MainActor func hasActiveAppStoreSubscription() async -> Bool {
        await storePurchaseManager().hasActiveSubscription()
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

        await activatePendingSubscriptionIfNeeded(userInitiated: false)
    }

    @discardableResult
    public func getSubscription(forceRefresh: Bool = false) async throws -> DuckDuckGoSubscription? {
        guard forceRefresh else {
            return try await requestCoalescer.coalesce(forceRefresh: false) { [self] in
                try await fetchSubscription(forceRefresh: false)
            }
        }

        let previousSubscription = subscriptionCachingService.get()
        let subscription = try await requestCoalescer.coalesce(forceRefresh: true) { [self] in
            try await fetchSubscription(forceRefresh: true)
        }
        if subscription != previousSubscription {
            await refreshEntitlements()
        }
        return subscription
    }

    /// The actual subscription-fetching logic, invoked at most once per `forceRefresh` value
    /// at any given time thanks to `requestCoalescer`.
    private func fetchSubscription(forceRefresh: Bool) async throws -> DuckDuckGoSubscription? {

        var subscription: DuckDuckGoSubscription

        // Return cached subscription when available and refresh not forced
        if !forceRefresh,
            let cachedSubscription = subscriptionCachingService.get() {
            subscription = cachedSubscription
        } else {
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
                cacheSubscription(nil, notifyingOnlyIfChanged: true)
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

            cacheSubscription(finalSubscription, notifyingOnlyIfChanged: true)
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
        guard let cached = subscriptionCachingService.get() else {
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
            cacheSubscription(subscription, notifyingOnlyIfChanged: false)
            throw error
        }
        cacheSubscription(enrichedSubscription, notifyingOnlyIfChanged: false)
        return enrichedSubscription
    }

    public func getSubscriptionFrom(lastTransactionJWSRepresentation: String) async throws -> DuckDuckGoSubscription? {
        do {
            let wasSignedIn = isUserAuthenticated
            let tokenContainer = try await oAuthClient.activate(withPlatformSignature: lastTransactionJWSRepresentation)
            let remoteSubscription = try await subscriptionEndpointService.getSubscription(accessToken: tokenContainer.accessToken)
            // A signed-out user stays signed out when the purchase has expired, so no update announces a session that ends right away
            guard wasSignedIn || remoteSubscription.isActive else {
                Logger.subscription.log("The restored subscription isn't active, not signing in")
                return remoteSubscription
            }
            markSignedIn(with: tokenContainer)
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

    public func reportPurchase(isFreeTrial: Bool?) {
        updateBroadcaster.update {
            guard process == .browser, userDefaults.pendingActivation != nil else { return [.purchased(isFreeTrial: isFreeTrial)] }
            userDefaults.pendingActivation = nil
            return [.activationPendingChanged, .purchased(isFreeTrial: isFreeTrial)]
        }
    }

    // MARK: - Pending activation

    public var isActivationPending: Bool {
        userDefaults.pendingActivation != nil
    }

    func markActivationPending(isFreeTrial: Bool?) {
        guard process == .browser else { return }
        guard case .present(let tokenContainer) = localTokenSnapshot() else {
            Logger.subscription.error("The purchase isn't active yet, but no token is stored to wait for its activation")
            return
        }
        Logger.subscription.log("The purchase isn't active yet, waiting for its activation")
        setPendingActivation(PendingActivation(externalID: tokenContainer.decodedAccessToken.externalID, isFreeTrial: isFreeTrial))
    }

    public func activatePendingSubscriptionIfNeeded(userInitiated: Bool) async {
        guard process == .browser, isActivationPending else { return }
        let check = activationCheckScheduler.run(userInitiated: userInitiated) { [weak self] in
            await self?.checkPendingActivation()
        }
        await check?.value
    }

    /// Refreshes the token and fetches the subscription. Once the subscription is active with entitlements, stops waiting for the
    /// activation and delivers `.activationPendingChanged` and `.purchased`. Any failure keeps waiting.
    private func checkPendingActivation() async {
        Logger.subscription.log("Checking whether the pending subscription is active")
        let entitlements: [SubscriptionEntitlement]
        let subscription: DuckDuckGoSubscription?
        do {
            entitlements = try await getTokenContainer(policy: .localForceRefresh).decodedAccessToken.subscriptionEntitlements
            subscription = try await getSubscription(forceRefresh: true)
        } catch {
            Logger.subscription.error("Checking the pending subscription failed, still waiting: \(error, privacy: .public)")
            return
        }
        guard let subscription, subscription.isActive, !entitlements.isEmpty else {
            Logger.subscription.log("The pending subscription isn't active yet. Subscription found: \(subscription != nil, privacy: .public), active: \(subscription?.isActive ?? false, privacy: .public), has entitlements: \(!entitlements.isEmpty, privacy: .public)")
            return
        }
        Logger.subscription.log("The pending subscription is active")
        updateBroadcaster.update {
            guard let pendingActivation = userDefaults.pendingActivation else { return [] }
            userDefaults.pendingActivation = nil
            return [.activationPendingChanged, .purchased(isFreeTrial: pendingActivation.isFreeTrial)]
        }
    }

    /// Stores the purchase waiting for activation, and delivers `.activationPendingChanged` when whether one waits changes.
    /// Only the browser stores it.
    /// - Parameter pendingActivation: The purchase waiting for activation, or nil when none waits.
    private func setPendingActivation(_ pendingActivation: PendingActivation?) {
        guard process == .browser else { return }
        updateBroadcaster.update {
            let wasPending = userDefaults.pendingActivation != nil
            userDefaults.pendingActivation = pendingActivation
            return wasPending == (pendingActivation != nil) ? [] : [.activationPendingChanged]
        }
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

    /// Once per install, marks the user as signed in when a token is stored. Retried at the next launch while the token can't be read.
    private func reconcileAuthenticationStateIfNeeded() {
        guard process == .browser, !userDefaults.isUserAuthenticatedReconciled else { return }
        switch localTokenSnapshot() {
        case .present:
            if !userDefaults.isUserAuthenticated {
                Logger.subscriptionTokensManagement.log("A token is stored, marking the user as signed in")
                userDefaults.isUserAuthenticated = true
            }
        case .missing:
            break
        case .readError:
            return
        }
        userDefaults.isUserAuthenticatedReconciled = true
    }

    public var isUserAuthenticated: Bool {
        readIsAuthenticated()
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

    /// The error a process other than the browser throws when it can't get a token and can't recover one.
    ///
    /// A `.vpnTunnel` process always gets `noTokenAvailable` and is marked as signed out. The VPN and PIR agents get
    /// `noTokenAvailable` only once the browser has signed out, and `tokenTemporarilyUnavailable` otherwise.
    /// - Parameter underlying: The error reported as `tokenTemporarilyUnavailable`.
    private func tokenGoneOutsideBrowser(underlying: Error) -> SubscriptionTokenError {
        guard process != .vpnTunnel else {
            Logger.subscriptionTokensManagement.log("No usable token in the VPN tunnel, stopping")
            isTunnelAuthenticated = false
            return .noTokenAvailable
        }
        return isUserAuthenticated ? .tokenTemporarilyUnavailable(underlying: underlying) : .noTokenAvailable
    }

    /// Stores the entitlements of a token that was just stored and marks the user as signed in, as one update that delivers
    /// `.authenticationChanged` when the user wasn't signed in, then `.entitlementsChanged` when the entitlements changed.
    /// Does nothing when `tokenContainer` is no longer the stored token, for example after a sign-out.
    /// - Parameters:
    ///   - tokenContainer: The stored token.
    ///   - wasChecked: Whether `tokenContainer` was refreshed, restored or found unexpired, which ends any run of unclassified
    ///     recovery failures. False for a token read from storage without checks, which can be one the server rejected.
    private func markSignedIn(with tokenContainer: TokenContainer, wasChecked: Bool = true) {
        let newEntitlements = tokenContainer.decodedAccessToken.subscriptionEntitlements
        var sessionChanged = false
        var stoppedWaitingForActivation = false
        var signedIn = false
        var entitlementsChange: (old: [SubscriptionEntitlement], new: [SubscriptionEntitlement])?
        updateBroadcaster.update {
            switch localTokenSnapshot() {
            case .missing:
                sessionChanged = true
                return []
            case .present(let stored) where stored.accessToken != tokenContainer.accessToken:
                sessionChanged = true
                return []
            case .present, .readError:
                break
            }
            var events: [SubscriptionEvent] = []
            switch process {
            case .browser:
                if let pendingActivation = userDefaults.pendingActivation,
                   pendingActivation.externalID != tokenContainer.decodedAccessToken.externalID {
                    userDefaults.pendingActivation = nil
                    stoppedWaitingForActivation = true
                    events.append(.activationPendingChanged)
                }
                if wasChecked, userDefaults.unclassifiedRecoveryFailureSince != nil {
                    userDefaults.unclassifiedRecoveryFailureSince = nil
                }
                if !userDefaults.isUserAuthenticated {
                    userDefaults.isUserAuthenticated = true
                    signedIn = true
                    events.append(.authenticationChanged)
                }
            case .vpnTunnel:
                // A VPN tunnel keeps its own state in memory: only the browser owns the shared flag
                isTunnelAuthenticated = true
            case .vpn, .pir:
                break
            }
            entitlementsChange = writeCachedUserEntitlements(newEntitlements)
            if entitlementsChange != nil {
                events.append(.entitlementsChanged(userInitiated: false))
            }
            return events
        }

        if sessionChanged {
            Logger.subscriptionTokensManagement.log("The session changed while the token was requested, not marking the user as signed in")
            return
        }
        if stoppedWaitingForActivation {
            Logger.subscription.log("Another account signed in, no longer waiting for the previous account's activation")
        }
        if signedIn {
            Logger.subscription.log("Login detected")
        }
        if let entitlementsChange {
            logEntitlementsChange(entitlementsChange)
        }
    }

    private func updateCachedIsUserAuthenticated(_ newValue: Bool, userInitiated: Bool = false) {
        // Only the browser owns the shared flag: other processes never sign in or out on its behalf.
        // A VPN tunnel keeps its own state in memory instead.
        guard process == .browser else {
            if process == .vpnTunnel {
                isTunnelAuthenticated = newValue
            }
            return
        }
        var currentCachedIsAuthenticated = false
        var entitlementsChange: (old: [SubscriptionEntitlement], new: [SubscriptionEntitlement])?
        updateBroadcaster.update {
            currentCachedIsAuthenticated = userDefaults.isUserAuthenticated
            userDefaults.isUserAuthenticated = newValue
            var events: [SubscriptionEvent] = []
            if currentCachedIsAuthenticated != newValue {
                events.append(.authenticationChanged)
            }
            if newValue == false {
                entitlementsChange = writeCachedUserEntitlements([])
                if entitlementsChange != nil {
                    events.append(.entitlementsChanged(userInitiated: userInitiated))
                }
            }
            return events
        }

        switch (currentCachedIsAuthenticated, newValue) {
        case (false, true):
            Logger.subscription.log("Login detected")
        case (true, false):
            Logger.subscription.log("Logout detected")
        default:
            Logger.subscription.log("Login state unchanged - Current: \(currentCachedIsAuthenticated, privacy: .public), new: \(newValue, privacy: .public)")
        }

        if let entitlementsChange {
            logEntitlementsChange(entitlementsChange)
        }
    }

    var cachedUserEntitlements: [SubscriptionEntitlement] {
        userDefaults.userEntitlements
    }

    /// Stores `newEntitlements` as the cached entitlements. Called under the update broadcaster's lock.
    /// - Parameter newEntitlements: The entitlements to store.
    /// - Returns: The old and new entitlements when they differ, otherwise nil.
    private func writeCachedUserEntitlements(_ newEntitlements: [SubscriptionEntitlement]) -> (old: [SubscriptionEntitlement], new: [SubscriptionEntitlement])? {
        let currentCachedUserEntitlements = userDefaults.userEntitlements
        userDefaults.userEntitlements = newEntitlements
        guard !SubscriptionEntitlement.areEntitlementsEqual(currentCachedUserEntitlements, newEntitlements) else { return nil }
        return (currentCachedUserEntitlements, newEntitlements)
    }

    /// Logs a change of the cached entitlements.
    /// - Parameter change: The old and new entitlements.
    private func logEntitlementsChange(_ change: (old: [SubscriptionEntitlement], new: [SubscriptionEntitlement])) {
        Logger.subscription.log("Entitlements changed - New \(String(describing: change.new), privacy: .public) Old \(String(describing: change.old), privacy: .public)")
    }

    /// Stores the subscription in the cache and delivers `.subscriptionChanged` to the update streams, as one step that no
    /// other cached subscription change can interleave with.
    /// - Parameters:
    ///   - subscription: The subscription to cache, or nil to clear the cache.
    ///   - notifyingOnlyIfChanged: Whether to deliver the update only when `subscription` differs from the cached one.
    private func cacheSubscription(_ subscription: DuckDuckGoSubscription?, notifyingOnlyIfChanged: Bool) {
        updateBroadcaster.update {
            let previousSubscription = subscriptionCachingService.get()
            if let subscription {
                subscriptionCachingService.set(subscription)
            } else {
                subscriptionCachingService.reset()
            }
            guard !notifyingOnlyIfChanged || subscription != previousSubscription else { return [] }
            return [.subscriptionChanged(subscription)]
        }
    }

    public func subscriptionUpdates() -> AsyncStream<SubscriptionUpdate> {
        updateBroadcaster.updates()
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
            markSignedIn(with: resultTokenContainer, wasChecked: policy != .local)
            return (resultTokenContainer, false)
        } catch OAuthClientError.missingTokenContainer {
            // No token stored: restore it if possible. Only an unrecoverable token signs the user out
            switch await restoreMissingToken() {
            case .recovered(let restored):
                return (restored, true)
            case .pending(let error):
                // The user may have signed out while the restore ran
                throw isUserAuthenticated ? .tokenTemporarilyUnavailable(underlying: error ?? OAuthClientError.missingTokenContainer) : .noTokenAvailable
            case .sessionChanged:
                if case .present(let current) = localTokenSnapshot() {
                    return (current, true)
                }
                throw isUserAuthenticated ? .tokenTemporarilyUnavailable(underlying: TokenBackupError.sessionChanged) : .noTokenAvailable
            case .unrecoverable:
                throw .noTokenAvailable
            case .unavailable:
                // This process can't recover a token
                throw tokenGoneOutsideBrowser(underlying: OAuthClientError.missingTokenContainer)
            case nil:
                // A token was stored meanwhile, or the keychain can't be read: neither means the token is gone
                switch localTokenSnapshot() {
                case .present(let stored):
                    return (stored, true)
                case .readError:
                    throw .tokenTemporarilyUnavailable(underlying: OAuthClientError.missingTokenContainer)
                case .missing:
                    throw tokenGoneOutsideBrowser(underlying: OAuthClientError.missingTokenContainer)
                }
            }
        } catch let tokenRequestError {
            // Any other failure: report it, then handle the server rejections
            pixelHandler.handle(pixel: SubscriptionPixelType.getTokensError(SubscriptionTokenCachePolicy(policy), tokenRequestError))
            Logger.subscriptionTokensManagement.error("Getting token \(policy, privacy: .public) failed: \(tokenRequestError, privacy: .public)")

            switch tokenRequestError {
            case OAuthClientError.unknownAccount:
                // Only the browser signs out automatically: other processes keep the token and stop
                guard process == .browser else {
                    Logger.subscriptionTokensManagement.log("Unknown account in a \(String(describing: self.process), privacy: .public) process, keeping the token")
                    throw tokenGoneOutsideBrowser(underlying: tokenRequestError)
                }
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
                    markSignedIn(with: stored)
                    return (stored, true)
                }
                // The user signed out while the refresh ran: recovering would sign them back in
                if case .present = tokenBeforeAttempt, case .missing = localTokenSnapshot(), !isUserAuthenticated {
                    Logger.subscriptionTokensManagement.log("Refresh was rejected after a sign-out, not recovering")
                    authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(outcome: .notAttempted,
                                                                                    method: nil,
                                                                                    backupOutcome: .sessionChanged,
                                                                                    error: nil,
                                                                                    signedOut: true)
                    throw .noTokenAvailable
                }
                // Only the browser recovers or signs out: other processes keep the token and stop
                guard process == .browser else {
                    pixelHandler.handle(pixel: .invalidRefreshToken)
                    Logger.subscriptionTokensManagement.log("Refresh rejected in a \(String(describing: self.process), privacy: .public) process, keeping the token")
                    authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(outcome: .notAttempted,
                                                                                    method: nil,
                                                                                    backupOutcome: .notAttempted,
                                                                                    error: nil,
                                                                                    signedOut: false)
                    throw tokenGoneOutsideBrowser(underlying: tokenRequestError)
                }
                let failedRequest = await captureFailedTokenRequestState(policy: policy, tokenBeforeAttempt: tokenBeforeAttempt)

                // Recover the token through the recovery coordinator (in the apps: backup, then App Store restore) and return it
                var recoveryReport: TokenRecoveryReport?
                let recoveryOutcome = await attemptRecovery(trigger: .invalidToken,
                                                            deadPrimary: tokenBeforeAttempt.tokenContainer,
                                                            report: &recoveryReport)
                // A deferred recovery belongs to an episode already reported
                if case .deferred = recoveryReport?.result {} else {
                    pixelHandler.handle(pixel: .invalidRefreshToken)
                }
                switch recoveryOutcome {
                case .recovered(let recoveredTokenContainer):
                    markSignedIn(with: recoveredTokenContainer)
                    pixelHandler.handle(pixel: .invalidRefreshTokenRecovered(recoveryReport?.recoveredBy))
                    authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(outcome: .succeeded,
                                                                                    method: recoveryReport?.recoveredBy,
                                                                                    backupOutcome: BackupRecoveryOutcome(recoveryReport?.result(of: .backup)),
                                                                                    error: nil,
                                                                                    signedOut: false)
                    return (recoveredTokenContainer, true)
                case .sessionChanged:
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
                        markSignedIn(with: current)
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
                case .pending(let pendingError):
                    // The recovery may still succeed later: keep the session and the dead token, so the next request tries again
                    Logger.subscriptionTokensManagement.log("Token recovery didn't finish, keeping the session: \(String(describing: pendingError), privacy: .public)")
                    let appStoreRestoreRan = Self.appStoreRestoreRan(in: recoveryReport)
                    authV2TokenRefreshInstrumentation?.completeInvalidTokenRecovery(
                        outcome: appStoreRestoreRan ? .failed : .notAttempted,
                        method: nil,
                        backupOutcome: BackupRecoveryOutcome(recoveryReport?.result(of: .backup)),
                        error: appStoreRestoreRan ? pendingError : nil,
                        signedOut: false)
                    // The user may have signed out while the recovery ran
                    throw isUserAuthenticated ? .tokenTemporarilyUnavailable(underlying: pendingError ?? tokenRequestError) : .noTokenAvailable
                case .unrecoverable, .unavailable:
                    // Nothing can recover the token: sign out.
                    // `TokenRecoveryNotAttempted` means no restore ran (no coordinator, or no strategy applied), which is a different finding from a restore that ran and failed to yield a valid token.
                    // Either way the refresh is a failure.
                    var recoveryError: Error = TokenRecoveryNotAttempted()
                    if case .unrecoverable(let unrecoverableError?) = recoveryOutcome {
                        recoveryError = unrecoverableError
                    }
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
                                cachedSubscription: subscriptionCachingService.get(),
                                capturedAt: Date())
    }

    // MARK: - Token recovery

    /// No recovery ran: no coordinator is set, or no recovery strategy applies.
    private struct TokenRecoveryNotAttempted: DDGError {
        static var errorDomain: String { "com.duckduckgo.subscription.SubscriptionManagerError" }
        var errorCode: Int { 12006 }
        var description: String { "Token recovery was not attempted" }
    }

    /// What a token recovery attempt leaves the session with.
    private enum RecoveryAttemptOutcome {
        /// A valid token was stored.
        case recovered(TokenContainer)
        /// Nothing can recover the token, with the error that showed it when there is one.
        case unrecoverable(Error?)
        /// The recovery failed for a reason that may not repeat, or was deferred after such a failure (nil error).
        case pending(Error?)
        /// The user signed out, signed in or switched account while the recovery ran.
        case sessionChanged
        /// This process has no recovery coordinator.
        case unavailable
    }

    /// Runs the token recovery for `trigger` and classifies what it left behind.
    /// - Parameters:
    ///   - trigger: What made the recovery necessary.
    ///   - deadPrimary: The token container whose refresh was rejected, or nil when none is stored.
    ///   - report: Set to what the recovery did. Left unchanged when no coordinator is set.
    /// - Returns: The outcome of the attempt.
    private func attemptRecovery(trigger: TokenRecoveryTrigger,
                                 deadPrimary: TokenContainer?,
                                 report: inout TokenRecoveryReport?) async -> RecoveryAttemptOutcome {
        guard tokenRecoveryCoordinator != nil else {
            return .unavailable
        }
        let outcome: RecoveryAttemptOutcome
        do {
            outcome = .recovered(try await recoverToken(trigger: trigger, deadPrimary: deadPrimary, report: &report))
        } catch TokenBackupError.sessionChanged {
            outcome = .sessionChanged
        } catch {
            guard let report else { return .unavailable }
            switch report.result {
            case .recovered:
                // Success with no usable token is unrecoverable, but a token that can't be read may still be there
                outcome = (error as? SubscriptionTokenError) == .noTokenAvailable ? .unrecoverable(error) : .pending(error)
            case .deferred:
                outcome = .pending(nil)
            case .notApplicable, .failed, .sessionChanged:
                outcome = report.isUnrecoverable ? .unrecoverable(error) : .pending(error)
            }
        }
        return limitingUnclassifiedFailures(outcome, report: report)
    }

    /// Tracks since when recoveries have failed with errors that can't be classified, and turns a pending outcome into an
    /// unrecoverable one once that has lasted `unclassifiedRecoveryFailureLimit`.
    /// - Parameters:
    ///   - outcome: The outcome of the recovery attempt.
    ///   - report: What the recovery did.
    /// - Returns: `outcome`, or `.unrecoverable` with the recovery failure once the limit is reached.
    private func limitingUnclassifiedFailures(_ outcome: RecoveryAttemptOutcome, report: TokenRecoveryReport?) -> RecoveryAttemptOutcome {
        switch outcome {
        case .recovered, .sessionChanged, .unrecoverable:
            userDefaults.unclassifiedRecoveryFailureSince = nil
            return outcome
        case .unavailable:
            return outcome
        case .pending(let error):
            guard report?.hasUnclassifiedFailure == true else { return outcome }
            guard let since = userDefaults.unclassifiedRecoveryFailureSince else {
                // A user who signed out while the recovery ran has nothing left to recover
                if isUserAuthenticated {
                    userDefaults.unclassifiedRecoveryFailureSince = now()
                }
                return outcome
            }
            guard now().timeIntervalSince(since) >= Self.unclassifiedRecoveryFailureLimit else { return outcome }
            Logger.subscriptionTokensManagement.log("Token recovery has failed with unclassified errors since \(since, privacy: .public), treating the token as unrecoverable")
            return .unrecoverable(error)
        }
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
        case .notApplicable, .deferred:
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
        switch result {
        case .notApplicable, .deferred: return false
        case .recovered, .sessionChanged, .failed: return true
        }
    }

    public func waitForBackupRenewal() async {
        await oAuthClient.waitForBackupRenewal()
    }

    public func restoreMissingTokenIfPossible() async {
        guard case .recovered = await restoreMissingToken() else { return }
        _ = try? await getSubscription(forceRefresh: true)
    }

    /// Restores the current token when none is stored. On success it marks the user as signed in with the restored entitlements;
    /// when nothing can recover the token it signs the user out. Any other outcome leaves the session as it is.
    /// - Returns: The outcome of the restore, or nil when a token is stored or can't be read.
    private func restoreMissingToken() async -> RecoveryAttemptOutcome? {
        guard localTokenSnapshot() == .missing else { return nil }
        var report: TokenRecoveryReport?
        let outcome = await attemptRecovery(trigger: .missingToken, deadPrimary: nil, report: &report)
        switch outcome {
        case .recovered(let restored):
            markSignedIn(with: restored)
        case .unrecoverable:
            // A session started while the restore ran is kept
            guard localTokenSnapshot() == .missing else {
                Logger.subscriptionTokensManagement.log("A token was stored during the restore, keeping that session")
                return .sessionChanged
            }
            Logger.subscriptionTokensManagement.log("The missing token can't be recovered, signing out")
            await clearSession(notifyUI: true, userInitiated: false, revokeOnServer: false, removingBackup: false)
        case .pending, .sessionChanged, .unavailable:
            break
        }
        return outcome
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

    public func removeSession() async throws {
        try removeLocalAccount()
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

            markSignedIn(with: refreshedTokenContainer)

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
        if process == .browser {
            userDefaults.unclassifiedRecoveryFailureSince = nil
        }

        if notifyUI {
            setPendingActivation(nil)
            updateCachedIsUserAuthenticated(false, userInitiated: userInitiated)
        } else {
            // Clear the state without authentication updates. Ending a pending activation is still delivered
            if process == .browser {
                updateBroadcaster.update {
                    let wasActivationPending = userDefaults.pendingActivation != nil
                    userDefaults.isUserAuthenticated = false
                    userDefaults.userEntitlements = []
                    userDefaults.pendingActivation = nil
                    return wasActivationPending ? [.activationPendingChanged] : []
                }
            } else if process == .vpnTunnel {
                isTunnelAuthenticated = false
            }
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

extension DefaultSubscriptionManager: SubscriptionAccessTokenProviding {
    public func accessToken() async throws(SubscriptionTokenError) -> String {
        try await getTokenContainer(policy: .localValid).accessToken
    }
}

extension DefaultSubscriptionManager {

    @discardableResult
    public func account(forceRefresh: Bool) async throws(SubscriptionTokenError) -> SubscriptionAccount {
        if forceRefresh {
            await refreshEntitlements()
        }
        return SubscriptionAccount(try await getTokenContainer(policy: .local))
    }

    public func entitlements() async throws(SubscriptionTokenError) -> [SubscriptionEntitlement] {
        try await getTokenContainer(policy: .localValid).decodedAccessToken.subscriptionEntitlements
    }

    /// Refreshes the token so that it carries the entitlements the server has now. A failure keeps the session, except a rejected
    /// refresh, which goes through token recovery as any other refresh does.
    func refreshEntitlements() async {
        _ = try? await getTokenContainer(policy: .localForceRefresh)
    }
}

fileprivate extension UserDefaults {

    private static let isUserAuthenticatedReconciledKey = "com.duckduckgo.subscription.isUserAuthenticatedReconciled"
    var isUserAuthenticatedReconciled: Bool {
        get { bool(forKey: Self.isUserAuthenticatedReconciledKey) }
        set { set(newValue, forKey: Self.isUserAuthenticatedReconciledKey) }
    }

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

    private static let pendingActivationKey = "com.duckduckgo.subscription.pendingActivation"
    /// The completed purchase waiting for its subscription and entitlements to be confirmed, or nil when none waits.
    var pendingActivation: PendingActivation? {
        get { data(forKey: Self.pendingActivationKey).flatMap { try? JSONDecoder().decode(PendingActivation.self, from: $0) } }
        set { set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.pendingActivationKey) }
    }

    private static let unclassifiedRecoveryFailureSinceKey = "com.duckduckgo.subscription.unclassifiedRecoveryFailureSince"
    /// When token recoveries started failing with errors that can't be classified, or nil when the last one didn't.
    var unclassifiedRecoveryFailureSince: Date? {
        get { object(forKey: Self.unclassifiedRecoveryFailureSinceKey) as? Date }
        set { set(newValue, forKey: Self.unclassifiedRecoveryFailureSinceKey) }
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

/// A completed purchase waiting for its subscription and entitlements to be confirmed.
struct PendingActivation: Codable, Equatable {
    /// The external ID of the account that made the purchase.
    let externalID: String
    /// Whether the purchase started a free trial, or nil when unknown.
    let isFreeTrial: Bool?
}
