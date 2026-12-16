//
//  SubscriptionManagerMock.swift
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
import FoundationExtensions
import WideEvent
@_spi(Testing) import Networking

@_spi(Testing)
public final class SubscriptionManagerMock: SubscriptionManager,
                                            SubscriptionStatusProviding,
                                            SubscriptionURLProviding,
                                            SubscriptionAccountManaging,
                                            SubscriptionPurchasing,
                                            SubscriptionAccessTokenProviding,
                                            SubscriptionSessionExporting,
                                            SubscriptionSessionAdopting,
                                            SubscriptionTokenRefreshing,
                                            SubscriptionDebugging {

    public var isEligibleForFreeTrialResult: Bool = false

    public init() {}

    private static let storedEnvironment = Locked<SubscriptionEnvironment?>(wrappedValue: nil)
    public static var environment: SubscriptionEnvironment? {
        get { storedEnvironment.wrappedValue }
        set { storedEnvironment.wrappedValue = newValue }
    }
    public static func loadEnvironmentFrom(userDefaults: UserDefaults) -> SubscriptionEnvironment? {
        return environment
    }

    public static func save(subscriptionEnvironment: SubscriptionEnvironment, userDefaults: UserDefaults) {
        environment = subscriptionEnvironment
    }

    public var currentEnvironment: SubscriptionEnvironment = .init(serviceEnvironment: .staging, purchasePlatform: .appStore)

    public func loadInitialData() async {}

    public func waitForBackupRenewal() async {}

    public private(set) var restoreMissingTokenIfPossibleCallCount = 0
    public func restoreMissingTokenIfPossible() async {
        restoreMissingTokenIfPossibleCallCount += 1
    }

    /// Whether a purchase waits for activation. Set it, then call `sendUpdate(.activationPendingChanged)` to deliver the change.
    public var isActivationPending = false

    /// The `userInitiated` value of every `activatePendingSubscriptionIfNeeded(userInitiated:)` call, in order.
    public private(set) var activatePendingSubscriptionCalls: [Bool] = []
    /// When set, `activatePendingSubscriptionIfNeeded(userInitiated:)` calls it after recording the call.
    public var onActivatePendingSubscription: ((Bool) async -> Void)?
    public func activatePendingSubscriptionIfNeeded(userInitiated: Bool) async {
        activatePendingSubscriptionCalls.append(userInitiated)
        await onActivatePendingSubscription?(userInitiated)
    }

    /// The `isFreeTrial` value of every `markActivationPending(isFreeTrial:)` call, in order.
    public private(set) var markedActivationPendingIsFreeTrial: [Bool?] = []
    /// The number of times `markActivationPending(isFreeTrial:)` was called.
    public var markActivationPendingCallCount: Int { markedActivationPendingIsFreeTrial.count }
    public func markActivationPending(isFreeTrial: Bool?) {
        markedActivationPendingIsFreeTrial.append(isFreeTrial)
        isActivationPending = true
        sendUpdate(.activationPendingChanged)
    }

    public var resultSubscription: Result<DuckDuckGoSubscription, Error>?
    /// When true, `getSubscriptionFrom(lastTransactionJWSRepresentation:)` returns nil: the account has no subscription.
    public var getSubscriptionFromReturnsNil = false
    public var onGetSubscription: (() -> Void)?
    public func getSubscriptionFrom(lastTransactionJWSRepresentation: String) async throws -> DuckDuckGoSubscription? {
        if getSubscriptionFromReturnsNil {
            return nil
        }
        switch resultSubscription {
        case .success(let success):
            return success
        case .failure(let failure):
            throw failure
        case nil:
            throw SubscriptionTokenError.noTokenAvailable
        }
    }

    private let hasAppStoreProductsAvailableSubject = PassthroughSubject<Bool, Never>()
    public var hasAppStoreProductsAvailablePublisher: AnyPublisher<Bool, Never> {
        hasAppStoreProductsAvailableSubject.eraseToAnyPublisher()
    }

    public var hasResolvedAppStoreProducts = true {
        didSet {
            guard hasResolvedAppStoreProducts != oldValue else { return }
            hasAppStoreProductsAvailableSubject.send(hasAppStoreProductsAvailable)
        }
    }

    public var hasAppStoreProductsAvailable: Bool = true {
        didSet {
            self.hasAppStoreProductsAvailableSubject.send(hasAppStoreProductsAvailable)
        }
    }

    public var resultStorePurchaseManager: (any StorePurchaseManager)?
    public func storePurchaseManager() -> any StorePurchaseManager {
        return resultStorePurchaseManager!
    }

    // MARK: - Purchase and restore flows

    /// The wide event the App Store purchase flow reports to when ``appStorePurchaseFlow`` isn't set.
    public var wideEvent: WideEventManaging?

    /// The flow returned by ``makeAppStorePurchaseFlow()``. When nil, the mock returns a real flow built around
    /// ``resultStorePurchaseManager``, ``wideEvent`` and ``pendingTransactionHandler``, or an unconfigured
    /// `AppStorePurchaseFlowMock` if there's no store purchase manager.
    public var appStorePurchaseFlow: (any AppStorePurchaseFlow)?
    public func makeAppStorePurchaseFlow() -> any AppStorePurchaseFlow {
        if let appStorePurchaseFlow { return appStorePurchaseFlow }
        guard let resultStorePurchaseManager else { return AppStorePurchaseFlowMock() }
        return DefaultAppStorePurchaseFlow(subscriptionManager: self,
                                           storePurchaseManager: resultStorePurchaseManager,
                                           appStoreRestoreFlow: makeAppStoreRestoreFlow(),
                                           wideEvent: wideEvent,
                                           pendingTransactionHandler: pendingTransactionHandler)
    }

    /// The flow returned by ``makeAppStoreRestoreFlow()``. When nil, the mock returns a real flow built around
    /// ``resultStorePurchaseManager`` and ``pendingTransactionHandler``, or an unconfigured
    /// `AppStoreRestoreFlowMock` if there's no store purchase manager.
    public var appStoreRestoreFlow: (any AppStoreRestoreFlow)?
    public func makeAppStoreRestoreFlow() -> any AppStoreRestoreFlow {
        if let appStoreRestoreFlow { return appStoreRestoreFlow }
        guard let resultStorePurchaseManager else { return AppStoreRestoreFlowMock() }
        return DefaultAppStoreRestoreFlow(subscriptionManager: self,
                                          storePurchaseManager: resultStorePurchaseManager,
                                          pendingTransactionHandler: pendingTransactionHandler)
    }

    public var stripePurchaseFlow: any StripePurchaseFlow = StripePurchaseFlowMock(prepareSubscriptionPurchaseResult: .failure(.noProductsFound))
    public func makeStripePurchaseFlow() -> any StripePurchaseFlow {
        stripePurchaseFlow
    }

    public var pendingTransactionHandler: any PendingTransactionHandling = PendingTransactionHandlerMock()

    // MARK: - App Store

    public var purchasedProductIDs: [String] {
        resultStorePurchaseManager?.purchasedProductIDs ?? []
    }

    public var syncAppleIDAccountCalled = false
    @MainActor public func syncAppleIDAccount() async throws {
        syncAppleIDAccountCalled = true
        try await resultStorePurchaseManager?.syncAppleIDAccount()
    }

    public var updateAvailableProductsCalled = false
    @MainActor public func updateAvailableProducts() async {
        updateAvailableProductsCalled = true
        await resultStorePurchaseManager?.updateAvailableProducts()
    }

    @MainActor public func hasActiveAppStoreSubscription() async -> Bool {
        await resultStorePurchaseManager?.hasActiveSubscription() ?? false
    }

    public var resultURL: URL!
    public var subscriptionURL: SubscriptionURL?
    public func url(for type: SubscriptionURL) -> URL {
        subscriptionURL = type
        if let resultURL {
            return resultURL
        }
        return type.subscriptionURL(environment: currentEnvironment.serviceEnvironment)
    }

    public var urlForPurchaseFromRedirect: URL!
    public func urlForPurchaseFromRedirect(redirectURLComponents: URLComponents, tld: TLD) -> URL {
        return urlForPurchaseFromRedirect
    }

    public var customerPortalURL: URL?
    public func getCustomerPortalURL() async throws -> URL {
        guard let customerPortalURL else {
            throw SubscriptionTokenError.noTokenAvailable
        }
        return customerPortalURL
    }

    public var getWithdrawalEligibilityResult: Result<WithdrawalEligibility, Error>?
    public func getWithdrawalEligibility() async throws -> WithdrawalEligibility {
        guard let getWithdrawalEligibilityResult else {
            throw SubscriptionTokenError.noTokenAvailable
        }
        return try getWithdrawalEligibilityResult.get()
    }

    public var withdrawSubscriptionResult: Result<WithdrawSubscriptionResponse, Error>?
    public func withdrawSubscription() async throws -> WithdrawSubscriptionResponse {
        guard let withdrawSubscriptionResult else {
            throw SubscriptionTokenError.noTokenAvailable
        }
        return try withdrawSubscriptionResult.get()
    }

    public var isUserAuthenticated: Bool {
        resultTokenContainer != nil
    }

    private lazy var updateBroadcaster = SubscriptionUpdateBroadcaster { [weak self] in
        (self?.isUserAuthenticated ?? false,
         self?.resultTokenContainer?.decodedAccessToken.subscriptionEntitlements ?? [],
         self?.isActivationPending ?? false)
    }

    public func subscriptionUpdates() -> AsyncStream<SubscriptionUpdate> {
        updateBroadcaster.updates()
    }

    /// Delivers `event` to the open update streams, with the mock's current state: `isUserAuthenticated`, the
    /// entitlements of `resultTokenContainer`, and `isActivationPending`.
    /// - Parameter event: The event to deliver.
    public func sendUpdate(_ event: SubscriptionEvent) {
        updateBroadcaster.update { [event] }
    }

    /// Delivers `update` as it is to the open update streams.
    /// - Parameter update: The update to deliver.
    public func sendUpdate(_ update: SubscriptionUpdate) {
        updateBroadcaster.deliver(update)
    }

    public var localTokenStateResult: LocalSubscriptionTokenState?
    public func localTokenState() -> LocalSubscriptionTokenState {
        if let localTokenStateResult {
            return localTokenStateResult
        }

        return resultTokenContainer == nil ? .missing : .present
    }

    public var userEmail: String? {
        resultTokenContainer?.decodedAccessToken.email
    }

    public var resultTokenContainer: Networking.TokenContainer?
    public var resultCreateAccountTokenContainer: Networking.TokenContainer?
    public private(set) var getTokenContainerCallCount = 0
    /// The policies passed to `getTokenContainer(policy:)`, in call order.
    public private(set) var getTokenContainerPolicies: [Networking.AuthTokensCachePolicy] = []
    /// When set, `getTokenContainer(policy:)` returns or throws its result instead of using `resultTokenContainer`.
    public var getTokenContainerHandler: ((Networking.AuthTokensCachePolicy) async throws(SubscriptionTokenError) -> Networking.TokenContainer)?
    @_spi(SubscriptionDebug)
    public func getTokenContainer(policy: Networking.AuthTokensCachePolicy) async throws(SubscriptionTokenError) -> Networking.TokenContainer {
        getTokenContainerCallCount += 1
        getTokenContainerPolicies.append(policy)
        if let getTokenContainerHandler {
            return try await getTokenContainerHandler(policy)
        }
        switch policy {
        case .local, .localValid, .localForceRefresh:
            guard let resultTokenContainer else {
                throw SubscriptionTokenError.noTokenAvailable
            }
            return resultTokenContainer
        case .createIfNeeded:
            guard let resultCreateAccountTokenContainer else {
                throw SubscriptionTokenError.noTokenAvailable
            }
            resultTokenContainer = resultCreateAccountTokenContainer
            return resultCreateAccountTokenContainer
        }
    }

    /// The `forceRefresh` value of every `account(forceRefresh:)` call, in order.
    public private(set) var accountForceRefreshCalls: [Bool] = []
    /// When set, `account(forceRefresh:)` returns or throws its result instead of reading the token with the `.local` policy.
    public var accountResult: Result<SubscriptionAccount, SubscriptionTokenError>?
    @discardableResult
    public func account(forceRefresh: Bool) async throws(SubscriptionTokenError) -> SubscriptionAccount {
        accountForceRefreshCalls.append(forceRefresh)
        if forceRefresh {
            _ = try? await getTokenContainer(policy: .localForceRefresh)
        }
        if let accountResult {
            return try accountResult.get()
        }
        return SubscriptionAccount(try await getTokenContainer(policy: .local))
    }

    /// When set, `entitlements()` returns or throws its result instead of reading the token with the `.localValid` policy.
    public var entitlementsResult: Result<[SubscriptionEntitlement], SubscriptionTokenError>?
    public func entitlements() async throws(SubscriptionTokenError) -> [SubscriptionEntitlement] {
        if let entitlementsResult {
            return try entitlementsResult.get()
        }
        return try await getTokenContainer(policy: .localValid).decodedAccessToken.subscriptionEntitlements
    }

    public func signOut(notifyUI: Bool, userInitiated: Bool) async {
        resultTokenContainer = nil
    }

    public func removeLocalAccount() throws {
        resultTokenContainer = nil
    }

    /// The `isFreeTrial` value of every `reportPurchase(isFreeTrial:)` call, in order.
    public private(set) var reportedPurchases: [Bool?] = []
    public func reportPurchase(isFreeTrial: Bool?) {
        reportedPurchases.append(isFreeTrial)
        sendUpdate(.purchased(isFreeTrial: isFreeTrial))
    }

    public private(set) var clearSubscriptionCacheCallCount = 0
    public func clearSubscriptionCache() {
        clearSubscriptionCacheCallCount += 1
    }

    public var ingestSubscriptionCalled: Bool = false
    public func ingestSubscription(_ subscription: DuckDuckGoSubscription) async throws -> DuckDuckGoSubscription {
        ingestSubscriptionCalled = true
        resultSubscription = .success(subscription)
        return subscription
    }

    public var confirmPurchaseResponse: Result<DuckDuckGoSubscription, Error>?
    public func confirmPurchase(signature: String, experimentAttribution: PurchaseExperimentAttribution?) async throws -> DuckDuckGoSubscription {
        switch confirmPurchaseResponse! {
        case .success(let result):
            return result
        case .failure(let error):
            throw error
        }
    }

    public private(set) var getSubscriptionCallCount = 0
    public func getSubscription(forceRefresh: Bool) async throws -> DuckDuckGoSubscription? {
        getSubscriptionCallCount += 1
        onGetSubscription?()
        switch resultSubscription {
        case .success(let success):
            return success
        case .failure(let failure):
            throw failure
        case nil:
            return nil
        }
    }

    public var tierProductsResponse: Result<GetTierProductsResponse, Error>?
    public func getTierProducts(location: TierProductsLocation, platform: String?) async throws -> GetTierProductsResponse {
        switch tierProductsResponse! {
        case .success(let result):
            return result
        case .failure(let error):
            throw error
        }
    }

    public var subscriptionTierOptionsResult: Result<SubscriptionTierOptions, Error>?
    public func subscriptionTierOptions() async -> Result<SubscriptionTierOptions, Error> {
        return subscriptionTierOptionsResult ?? .failure(SubscriptionTierOptionsProviderError.tierOptionsNotAvailableForPlatform)
    }

    /// The number of times `makeSessionHandoff()` was called.
    public private(set) var makeSessionHandoffCallCount = 0
    public func makeSessionHandoff() async throws(SubscriptionSessionHandoffError) -> SubscriptionSessionHandoff {
        makeSessionHandoffCallCount += 1
        do throws(SubscriptionTokenError) {
            let tokenContainer = try await getTokenContainer(policy: .localValid)
            do {
                return try SubscriptionSessionHandoff(tokenContainer: tokenContainer)
            } catch {
                throw SubscriptionTokenError.tokenTemporarilyUnavailable(underlying: error)
            }
        } catch {
            throw .exportFailed(error)
        }
    }

    /// The handoffs passed to `adoptSession(_:)`, in call order.
    public private(set) var adoptedSessions: [SubscriptionSessionHandoff] = []
    public func adoptSession(_ handoff: SubscriptionSessionHandoff) async throws {
        adoptedSessions.append(handoff)
        self.resultTokenContainer = handoff.tokenContainer
    }

    public func removeSession() async throws {
        try removeLocalAccount()
    }

    public var resultFeatures: [SubscriptionEntitlement] = []
    public var resultFeaturesError: Error?
    public var currentSubscriptionFeaturesCallCount: Int = 0
    public var onCurrentSubscriptionFeatures: (() async -> Void)?
    public func currentSubscriptionFeatures(forceRefresh: Bool) async throws -> [SubscriptionEntitlement] {
        currentSubscriptionFeaturesCallCount += 1
        await onCurrentSubscriptionFeatures?()
        if let resultFeaturesError {
            throw resultFeaturesError
        }
        return resultFeatures
    }

    public func isFeatureIncludedInSubscription(_ feature: Networking.SubscriptionEntitlement) async throws -> Bool {
        resultFeatures.contains(feature)
    }

    public private(set) var isFeatureEnabledCallCount = 0
    public func isFeatureEnabled(_ feature: Networking.SubscriptionEntitlement) async throws -> Bool {
        isFeatureEnabledCallCount += 1
        return resultFeatures.contains(feature)
    }

    public func getAllEntitlementStatus() async -> EntitlementStatus {
        EntitlementStatus(enabledEntitlements: resultFeatures)
    }

    // MARK: - Subscription Token Provider

    public private(set) var accessTokenCallCount = 0
    public func accessToken() async throws(SubscriptionTokenError) -> String {
        accessTokenCallCount += 1
        guard let accessToken = resultTokenContainer?.accessToken else {
            throw SubscriptionTokenError.noTokenAvailable
        }
        return accessToken
    }

    public var adoptResult: Result<Networking.TokenContainer, Error>?
    public func adopt(accessToken: String, refreshToken: String) async throws {
        switch adoptResult! {
        case .success(let result):
            self.resultTokenContainer = result
        case .failure(let error):
            throw error
        }
    }

    public func isSubscriptionPresent() -> Bool {
        switch resultSubscription {
        case .success:
            return true
        case .failure:
            return false
        case nil:
            return false
        }
    }

    public func isUserEligibleForFreeTrial() -> Bool {
        isEligibleForFreeTrialResult
    }

    public var currentStorefrontRegion: SubscriptionRegion = .usa
}
