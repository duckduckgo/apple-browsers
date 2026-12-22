//
//  StorePurchaseManager.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import DDGError
import StoreKit
import os.log
import Networking
import Common
import FoundationExtensions

public enum StoreError: DDGError {
    case failedVerification
    case tieredProductsNoProductsAvailable(Error?) // getAvailableProducts returned [], with the StoreKit fetch error if it threw
    case tieredProductsFeatureAPIFailed(Error) // getTierFeatures threw error
    case tieredProductsEmptyFeatures // Features map is empty
    case tieredProductsNoTiersCreated // All tier creation failed
    case tieredProductsInvalidProductData // Product data malformed

    public var description: String {
        switch self {
        case .failedVerification: "Failed verification"
        case .tieredProductsNoProductsAvailable: "No StoreKit products available."
        case .tieredProductsFeatureAPIFailed(let error): "Feature API failed: \(error)"
        case .tieredProductsEmptyFeatures: "Feature map is empty."
        case .tieredProductsNoTiersCreated: "No tiers were created."
        case .tieredProductsInvalidProductData: "Invalid product data."
        }
    }

    public static var errorDomain: String { "com.duckduckgo.subscription.StoreError" }

    public var errorCode: Int {
        switch self {
        case .failedVerification: 12200
        case .tieredProductsNoProductsAvailable: 12201
        case .tieredProductsFeatureAPIFailed: 12202
        case .tieredProductsEmptyFeatures: 12203
        case .tieredProductsNoTiersCreated: 12204
        case .tieredProductsInvalidProductData: 12205
        }
    }

    public var underlyingError: (any Error)? {
        switch self {
        case .tieredProductsFeatureAPIFailed(let error): error
        case .tieredProductsNoProductsAvailable(let error?): Self.storeKitErrorWithUnderlyingCause(error)
        default: nil
        }
    }

    private static func storeKitErrorWithUnderlyingCause(_ error: Error) -> Error {
        guard let storeKitError = error as? StoreKitError else { return error }

        let cause: Error
        switch storeKitError {
        case .networkError(let urlError): cause = urlError
        case .systemError(let systemError): cause = systemError
        default: return error
        }

        let nsError = error as NSError
        var userInfo = nsError.userInfo
        userInfo[NSUnderlyingErrorKey] = cause as NSError
        return NSError(domain: nsError.domain, code: nsError.code, userInfo: userInfo)
    }

    public static func == (lhs: StoreError, rhs: StoreError) -> Bool {
        switch (lhs, rhs) {
        case (.failedVerification, .failedVerification):
            return true
        case let (.tieredProductsNoProductsAvailable(lhsError), .tieredProductsNoProductsAvailable(rhsError)):
            return String(describing: lhsError) == String(describing: rhsError)
        case let (.tieredProductsFeatureAPIFailed(lhsError), .tieredProductsFeatureAPIFailed(rhsError)):
            return String(describing: lhsError) == String(describing: rhsError)
        case (.tieredProductsEmptyFeatures, .tieredProductsEmptyFeatures):
            return true
        case (.tieredProductsNoTiersCreated, .tieredProductsNoTiersCreated):
            return true
        case (.tieredProductsInvalidProductData, .tieredProductsInvalidProductData):
            return true
        default:
            return false
        }
    }
}

public enum StorePurchaseManagerError: DDGError {
    case productNotFound
    case externalIDisNotAValidUUID
    case purchaseFailed(Error)
    case transactionCannotBeVerified
    case transactionPendingAuthentication
    case purchaseCancelledByUser
    case unknownError

    public var description: String {
        switch self {
        case .productNotFound:
            return "Product not found"
        case .externalIDisNotAValidUUID:
            return "External ID is not a valid UUID"
        case .purchaseFailed:
            return "Purchase failed"
        case .transactionCannotBeVerified:
            return "Transaction cannot be verified"
        case .transactionPendingAuthentication:
            return "Transaction pending authentication"
        case .purchaseCancelledByUser:
            return "Purchase cancelled by user"
        case .unknownError:
            return "Unknown error"
        }
    }

    public static var errorDomain: String { "com.duckduckgo.subscription.StorePurchaseManagerError" }

    public var errorCode: Int {
        switch self {
        case .productNotFound: 12600
        case .externalIDisNotAValidUUID: 12601
        case .purchaseFailed: 12602
        case .transactionCannotBeVerified: 12603
        case .transactionPendingAuthentication: 12604
        case .purchaseCancelledByUser: 12605
        case .unknownError: 12606
        }
    }

    public var underlyingError: (any Error)? {
        switch self {
        case .purchaseFailed(let error): error
        default: nil
        }
    }

    public static func == (lhs: StorePurchaseManagerError, rhs: StorePurchaseManagerError) -> Bool {
        switch (lhs, rhs) {
        case (.unknownError, .unknownError),
            (.externalIDisNotAValidUUID, .externalIDisNotAValidUUID),
            (.transactionCannotBeVerified, .transactionCannotBeVerified),
            (.transactionPendingAuthentication, .transactionPendingAuthentication),
            (.productNotFound, .productNotFound),
            (.purchaseCancelledByUser, .purchaseCancelledByUser):
            return true
        case (.purchaseFailed(let lhsError), .purchaseFailed(let rhsError)):
            return String(describing: lhsError) == String(describing: rhsError)
        default:
            return false
        }
    }
}

public protocol StorePurchaseManager {
    typealias TransactionJWS = String
    typealias PurchasedTransaction = (transactionJWS: TransactionJWS, isFreeTrial: Bool)

    /// Returns the available subscription tier options.
    /// - Returns: A `Result<SubscriptionTierOptions, StoreError>` where `.success` contains the available subscription tier plans and pricing,
    ///           and `.failure` contains a `StoreError` if no options are available or cannot be fetched.
    func subscriptionTierOptions() async -> Result<SubscriptionTierOptions, StoreError>

    var purchasedProductIDs: [String] { get }
    var purchasedProductAppAccountTokens: [String: UUID] { get }
    var purchaseQueue: [String] { get }
    var areProductsAvailable: Bool { get }
    /// Publisher that emits a boolean value indicating whether products are available.
    /// The value is updated whenever the `availableProducts` array changes.
    var areProductsAvailablePublisher: AnyPublisher<Bool, Never> { get }
    var currentStorefrontRegion: SubscriptionRegion { get }

    @MainActor func syncAppleIDAccount() async throws
    @MainActor func updateAvailableProducts() async
    @MainActor func updatePurchasedProducts() async
    @MainActor func mostRecentTransaction() async -> String?
    @MainActor func hasActiveSubscription() async -> Bool
    /// Checks if the user is eligible for a free trial subscription offer.
    /// - Returns: `true` if the user is eligible for a free trial, `false` otherwise.
    func isUserEligibleForFreeTrial() -> Bool

    @MainActor func purchaseSubscription(with identifier: String, externalID: String) async -> Result<StorePurchaseManager.PurchasedTransaction, StorePurchaseManagerError>
}

@available(iOS 15.0, *) typealias Transaction = StoreKit.Transaction

@available(iOS 15.0, *)
public final class DefaultStorePurchaseManager: ObservableObject, StorePurchaseManager {

    private let storeSubscriptionConfiguration: any StoreSubscriptionConfiguration
    private let subscriptionFeatureMappingCache: any SubscriptionFeatureMappingCache
    private let subscriptionFeatureFlagger: FeatureFlaggerMapping<SubscriptionFeatureFlags>?
    private let pendingTransactionHandler: PendingTransactionHandling?
    private let monthlyFreeTrialDecider: any MonthlyFreeTrialDeciding

    @Published public private(set) var availableProducts: [any SubscriptionProduct] = []
    @Published public private(set) var purchasedProductIDs: [String] = []
    public private(set) var purchasedProductAppAccountTokens: [String: UUID] = [:]
    @Published public private(set) var purchaseQueue: [String] = []

    public var areProductsAvailable: Bool { !availableProducts.isEmpty }

    /// Publisher that emits a boolean value indicating whether products are available.
    /// The value is updated whenever the `availableProducts` array changes.
    public var areProductsAvailablePublisher: AnyPublisher<Bool, Never> {
        $availableProducts
            .map { !$0.isEmpty }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    public private(set) var currentStorefrontRegion: SubscriptionRegion = .usa
    private var transactionUpdates: Task<Void, Never>?
    private var storefrontChanges: Task<Void, Never>?
    private var unfinishedTransactionUpdates: Task<Void, Never>?
    private var productFetcher: ProductFetching
    @MainActor private var lastProductFetchError: Error?

    public convenience init(subscriptionFeatureMappingCache: DefaultSubscriptionEndpointService,
                            subscriptionFeatureFlagger: FeatureFlaggerMapping<SubscriptionFeatureFlags>? = nil,
                            pendingTransactionHandler: PendingTransactionHandling? = nil,
                            monthlyFreeTrialDecider: (any MonthlyFreeTrialDeciding)? = nil) {
        self.init(subscriptionFeatureMappingCache: subscriptionFeatureMappingCache as any SubscriptionFeatureMappingCache,
                  subscriptionFeatureFlagger: subscriptionFeatureFlagger,
                  pendingTransactionHandler: pendingTransactionHandler,
                  monthlyFreeTrialDecider: monthlyFreeTrialDecider ?? DefaultMonthlyFreeTrialDecider())
    }

    init(subscriptionFeatureMappingCache: any SubscriptionFeatureMappingCache,
         subscriptionFeatureFlagger: FeatureFlaggerMapping<SubscriptionFeatureFlags>? = nil,
         productFetcher: ProductFetching = DefaultProductFetcher(),
         pendingTransactionHandler: PendingTransactionHandling? = nil,
         monthlyFreeTrialDecider: any MonthlyFreeTrialDeciding = DefaultMonthlyFreeTrialDecider()) {
        self.storeSubscriptionConfiguration = DefaultStoreSubscriptionConfiguration()
        self.monthlyFreeTrialDecider = monthlyFreeTrialDecider
        self.subscriptionFeatureMappingCache = subscriptionFeatureMappingCache
        self.subscriptionFeatureFlagger = subscriptionFeatureFlagger
        self.productFetcher = productFetcher
        self.pendingTransactionHandler = pendingTransactionHandler
        transactionUpdates = observeTransactionUpdates()
        storefrontChanges = observeStorefrontChanges()
        unfinishedTransactionUpdates = observeUnfinishedTransactions()
    }

    deinit {
        transactionUpdates?.cancel()
        storefrontChanges?.cancel()
        unfinishedTransactionUpdates?.cancel()
    }

    @MainActor
    public func syncAppleIDAccount() async throws {
        do {
            purchaseQueue.removeAll()

            Logger.subscriptionStorePurchaseManager.log("Before AppStore.sync()")

            try await AppStore.sync()

            Logger.subscriptionStorePurchaseManager.log("After AppStore.sync()")

            await updatePurchasedProducts()
            await updateAvailableProducts()
        } catch {
            Logger.subscriptionStorePurchaseManager.error("Error: \(String(reflecting: error), privacy: .public) (\(error.localizedDescription, privacy: .public))")
            throw error
        }
    }

    func getAvailableProducts() async -> [any SubscriptionProduct] {
        if availableProducts.isEmpty {
            await updateAvailableProducts()
        }

        Logger.subscriptionStorePurchaseManager.debug("[Store Purchase Manager] All available products: \(self.availableProducts.map(\.id))")
        return availableProducts
    }

    public func subscriptionTierOptions() async -> Result<SubscriptionTierOptions, StoreError> {
        let tierProducts = await getAvailableProducts()

        let filteredProducts = monthlyFreeTrialDecider.filteringMonthlyFreeTrialPreference(from: tierProducts)

        guard !filteredProducts.isEmpty else {
            Logger.subscriptionStorePurchaseManager.error("[Store Purchase Manager] No products available")
            return .failure(.tieredProductsNoProductsAvailable(await lastProductFetchError))
        }
        let ids = filteredProducts.map(\.self.id)
        Logger.subscriptionStorePurchaseManager.debug("[Store Purchase Manager] Returning SubscriptionTierOptions for products: \(ids)")
        return await subscriptionTierOptions(for: filteredProducts)
    }

    @MainActor
    public func updateAvailableProducts() async {
        Logger.subscriptionStorePurchaseManager.log("Update available products")

        do {
            let storefrontCountryCode: String?
            let storefrontRegion: SubscriptionRegion

            if let subscriptionFeatureFlagger, subscriptionFeatureFlagger.isFeatureOn(.useSubscriptionUSARegionOverride) {
                storefrontCountryCode = "USA"
            } else if let subscriptionFeatureFlagger, subscriptionFeatureFlagger.isFeatureOn(.useSubscriptionROWRegionOverride) {
                storefrontCountryCode = "POL"
            } else {
                storefrontCountryCode = await Storefront.current?.countryCode
            }

            storefrontRegion = SubscriptionRegion.matchingRegion(for: storefrontCountryCode ?? "USA") ?? .usa // Fallback to USA

            self.currentStorefrontRegion = storefrontRegion
            let applicableProductIdentifiers = storeSubscriptionConfiguration.subscriptionIdentifiers(for: storefrontRegion)
            let storeKitProducts = try await productFetcher.products(for: applicableProductIdentifiers)
            lastProductFetchError = nil
            var availableProducts: [AppStoreSubscriptionProduct] = []
            if subscriptionFeatureFlagger?.isFeatureOn(.useSubscriptionNoProductsOverride) != true {
                for product in storeKitProducts {
                    let product = await AppStoreSubscriptionProduct.create(product: product)
                    availableProducts.append(product)
                }
            }
            Logger.subscriptionStorePurchaseManager.log("updateAvailableProducts fetched \(availableProducts.count) products for \(storefrontCountryCode ?? "<nil>", privacy: .public)")

            if Set(availableProducts.map { $0.id }) != Set(self.availableProducts.map { $0.id }) {
                self.availableProducts = availableProducts
                NotificationCenter.default.post(name: .availableAppStoreProductsDidChange, object: self, userInfo: nil)
            }
        } catch {
            Logger.subscriptionStorePurchaseManager.error("Failed to fetch available products: \(String(reflecting: error), privacy: .public)")
            lastProductFetchError = error
        }
    }

    private func subscriptionTierOptions(for products: [any SubscriptionProduct]) async -> Result<SubscriptionTierOptions, StoreError> {
        Logger.subscription.info("[AppStorePurchaseFlow] subscriptionTierOptions")
        let platform: SubscriptionPlatformName = {
#if os(iOS)
            .ios
#else
            .macos
#endif
        }()

        // Separate products by tier
        let plusProducts = products.filter { !$0.isProTierProduct }
        let proProducts = products.filter { $0.isProTierProduct }

        // Extract representative product IDs upfront
        let plusProductId = plusProducts.first?.id
        let proProductId = proProducts.first?.id

        let productIDsToFetch = [plusProductId, proProductId].compactMap { $0 }
        guard !productIDsToFetch.isEmpty else {
            Logger.subscription.error("[AppStorePurchaseFlow] No product IDs to fetch features for")
            return .failure(.tieredProductsInvalidProductData)
        }
        Logger.subscription.debug("[AppStorePurchaseFlow] Fetching features for \(productIDsToFetch.count) representative products")
        let tierFeaturesMap: [String: [TierFeature]]
        do {
            tierFeaturesMap = try await subscriptionFeatureMappingCache.subscriptionTierFeatures(for: productIDsToFetch)
        } catch {
            Logger.subscription.error("[AppStorePurchaseFlow] Feature API failed: \(String(describing: error), privacy: .public)")
            return .failure(.tieredProductsFeatureAPIFailed(error))
        }
        Logger.subscription.debug("[AppStorePurchaseFlow] Received features for \(tierFeaturesMap.count) products")

        guard !tierFeaturesMap.isEmpty else {
            Logger.subscription.error("[AppStorePurchaseFlow] No tier features found")
            return .failure(.tieredProductsEmptyFeatures)
        }

        var tiers: [SubscriptionTier] = []

        // Create Plus tier if products exist
        if let plusProductId,
           let plusProductFeatures = tierFeaturesMap[plusProductId],
           !plusProductFeatures.isEmpty,
           let plusTier = await createTier(from: plusProducts, tierName: .plus, features: plusProductFeatures) {
            tiers.append(plusTier)
        }

        // Create Pro tier if products exist
        if let proProductId = proProductId,
           let proProductFeatures = tierFeaturesMap[proProductId],
           !proProductFeatures.isEmpty,
           let proTier = await createTier(from: proProducts, tierName: .pro, features: proProductFeatures) {
            tiers.append(proTier)
        }

        guard !tiers.isEmpty else {
            Logger.subscription.error("[AppStorePurchaseFlow] No tier products found")
            return .failure(.tieredProductsNoTiersCreated)
        }

        return .success(SubscriptionTierOptions(platform: platform, products: tiers))
    }

    private func createTier(from products: [any SubscriptionProduct], tierName: TierName, features: [TierFeature]) async -> SubscriptionTier? {
        // Create options for available products (monthly and/or yearly)
        var options: [SubscriptionOption] = []

        for product in products {
            Logger.subscription.debug("[AppStorePurchaseFlow] Product: \(product.id)")
            let option = await createOption(from: product)
            options.append(option)
        }

        guard !options.isEmpty else {
            Logger.subscription.debug("[AppStorePurchaseFlow] No options created for \(tierName.rawValue) tier")
            return nil
        }

        return SubscriptionTier(
            tier: tierName,
            features: features,
            options: options
        )
    }

    private func createOption(from product: any SubscriptionProduct) async -> SubscriptionOption {
        let cost = SubscriptionOptionCost(
            displayPrice: product.displayPrice,
            recurrence: product.isMonthly ? "monthly" : "yearly"
        )

        var offer: SubscriptionOptionOffer?
        if let introOffer = product.introductoryOffer, introOffer.isFreeTrial {
            let durationInDays = introOffer.periodInDays
            let isUserEligible = await product.checkFreshFreeTrialEligibility()

            offer = SubscriptionOptionOffer(
                type: .freeTrial,
                id: introOffer.id ?? "",
                durationInDays: durationInDays,
                isUserEligible: isUserEligible
            )
        }

        return SubscriptionOption(
            id: product.id,
            cost: cost,
            offer: offer
        )
    }

    @MainActor
    public func updatePurchasedProducts() async {
        Logger.subscriptionStorePurchaseManager.log("Update purchased products")

        var purchasedSubscriptions: [String] = []
        var appAccountTokens: [String: UUID] = [:]

        do {
            for await result in Transaction.currentEntitlements {
                let transaction = try checkVerified(result)

                guard transaction.productType == .autoRenewable else { continue }
                guard transaction.revocationDate == nil else { continue }

                if let expirationDate = transaction.expirationDate, expirationDate > .now {
                    purchasedSubscriptions.append(transaction.productID)
                    appAccountTokens[transaction.productID] = transaction.appAccountToken
                }
            }
        } catch {
            Logger.subscriptionStorePurchaseManager.error("Failed to update purchased products: \(String(reflecting: error), privacy: .public)")
        }

        Logger.subscriptionStorePurchaseManager.log("UpdatePurchasedProducts fetched \(purchasedSubscriptions.count) active subscriptions")

        if self.purchasedProductIDs != purchasedSubscriptions {
            self.purchasedProductIDs = purchasedSubscriptions
        }
        self.purchasedProductAppAccountTokens = appAccountTokens
    }

    @MainActor
    public func mostRecentTransaction() async -> String? {
        Logger.subscriptionStorePurchaseManager.log("Retrieving most recent transaction")

        var transactions: [VerificationResult<Transaction>] = []
        for await result in Transaction.all {
            transactions.append(result)
        }
        let lastTransaction = Self.mostRecentVerified(in: transactions,
                                                      isVerified: { if case .verified = $0 { true } else { false } },
                                                      purchaseDate: { $0.unsafePayloadValue.purchaseDate })
        Logger.subscriptionStorePurchaseManager.log("Most recent verified transaction fetched: \(lastTransaction?.debugDescription ?? "?") (tot: \(transactions.count) transactions)")
        return lastTransaction?.jwsRepresentation
    }

    /// Returns the verified item with the latest purchase date.
    ///
    /// - Parameters:
    ///   - items: The items to search, in any order.
    ///   - isVerified: Returns whether StoreKit verified an item. Unverified items are never returned.
    ///   - purchaseDate: Returns the purchase date of an item.
    /// - Returns: The verified item with the latest purchase date, the first of them if several share it, or `nil` if no item is verified.
    static func mostRecentVerified<Item>(in items: [Item], isVerified: (Item) -> Bool, purchaseDate: (Item) -> Date) -> Item? {
        items.filter(isVerified).max { purchaseDate($0) < purchaseDate($1) }
    }

    @MainActor
    public func hasActiveSubscription() async -> Bool {
        var transactions: [VerificationResult<Transaction>] = []
        for await result in Transaction.currentEntitlements {
            transactions.append(result)
        }
        Logger.subscriptionStorePurchaseManager.log("hasActiveSubscription fetched \(transactions.count) transactions")
        return !transactions.isEmpty
    }

    /// Checks if the user is eligible for a free trial subscription offer.
    /// - Returns: `true` if the user is eligible for a free trial, `false` otherwise.
    public func isUserEligibleForFreeTrial() -> Bool {
        Logger.subscriptionStorePurchaseManager.info("isUserEligibleForFreeTrial")
        return availableProducts.contains { $0.isEligibleForFreeTrial == true }
    }

    @MainActor
    public func purchaseSubscription(with identifier: String, externalID: String) async -> Result<PurchasedTransaction, StorePurchaseManagerError> {

        guard let product = await getAvailableProducts().first(where: { $0.id == identifier }) else { return .failure(StorePurchaseManagerError.productNotFound) }

        Logger.subscriptionStorePurchaseManager.log("Purchasing Subscription: \(product.displayName, privacy: .public) (\(externalID))")

        purchaseQueue.append(product.id)

        var options: Set<Product.PurchaseOption> = Set()

        if let token = UUID(uuidString: externalID) {
            options.insert(.appAccountToken(token))
        } else {
            Logger.subscriptionStorePurchaseManager.error("Failed to create UUID from \(externalID, privacy: .public)")
            return .failure(StorePurchaseManagerError.externalIDisNotAValidUUID)
        }

        let purchaseResult: Product.PurchaseResult
        do {
            purchaseResult = try await product.purchase(options: options)
        } catch {
            Logger.subscriptionStorePurchaseManager.error("Product purchase failed: \(error.localizedDescription, privacy: .public)")
            return .failure(StorePurchaseManagerError.purchaseFailed(error))
        }

        Logger.subscriptionStorePurchaseManager.log("PurchaseSubscription complete")

        purchaseQueue.removeAll()

        switch purchaseResult {
        case let .success(verificationResult):
            switch verificationResult {
            case let .verified(transaction):
                Logger.subscriptionStorePurchaseManager.log("PurchaseSubscription result: success")
                // Successful purchase
                await transaction.finish()
                await self.updatePurchasedProducts()
                await self.updateAvailableProductsTrialEligibility()
                return .success((transactionJWS: verificationResult.jwsRepresentation, isFreeTrial: Self.isFreeTrial(transaction)))
            case let .unverified(_, error):
                Logger.subscriptionStorePurchaseManager.log("purchaseSubscription result: success /unverified/ - \(String(reflecting: error), privacy: .public)")
                // Successful purchase but transaction/receipt can't be verified
                // Could be a jailbroken phone
                return .failure(StorePurchaseManagerError.transactionCannotBeVerified)
            }
        case .pending:
            Logger.subscriptionStorePurchaseManager.log("purchaseSubscription result: pending")
            // Transaction waiting on SCA (Strong Customer Authentication) or
            // approval from Ask to Buy
            return .failure(StorePurchaseManagerError.transactionPendingAuthentication)
        case .userCancelled:
            Logger.subscriptionStorePurchaseManager.log("purchaseSubscription result: user cancelled")
            return .failure(StorePurchaseManagerError.purchaseCancelledByUser)
        @unknown default:
            Logger.subscriptionStorePurchaseManager.log("purchaseSubscription result: unknown")
            return .failure(StorePurchaseManagerError.unknownError)
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        // Check whether the JWS passes StoreKit verification.
        switch result {
        case .unverified:
            // StoreKit parses the JWS, but it fails verification.
            throw StoreError.failedVerification
        case .verified(let safe):
            // The result is verified. Return the unwrapped value.
            return safe
        }
    }

    private func observeTransactionUpdates() -> Task<Void, Never> {

        Task.detached { [weak self] in
            for await result in Transaction.updates {
                Logger.subscriptionStorePurchaseManager.log("observeTransactionUpdates")

                if case .verified(let transaction) = result {
                    await transaction.finish()
                    self?.pendingTransactionHandler?.handlePendingTransactionApproved()
                }

                await self?.updatePurchasedProducts()
            }
        }
    }

    /// When a transaction gets approved while the app is not running,
    /// it will notify the app via Transaction.unfinished.
    private func observeUnfinishedTransactions() -> Task<Void, Never> {
        Task.detached { [weak self] in
            for await result in Transaction.unfinished {
                Logger.subscriptionStorePurchaseManager.log("observeUnfinishedTransactions")

                if case .verified(let transaction) = result {
                    self?.pendingTransactionHandler?.handlePendingTransactionApproved()
                    await transaction.finish()
                }

                await self?.updatePurchasedProducts()
            }
        }
    }

    private func observeStorefrontChanges() -> Task<Void, Never> {

        Task.detached { [weak self] in
            for await result in Storefront.updates {
                Logger.subscriptionStorePurchaseManager.log("observeStorefrontChanges: \(result.countryCode)")
                await self?.updatePurchasedProducts()
                await self?.updateAvailableProducts()
            }
        }
    }

    /// Updates the free trial eligibility status for all available subscription products.
    ///
    /// This method iterates through all products in the `availableProducts` array and refreshes
    /// their stored free trial eligibility status by querying the underlying App Store products.
    /// This ensures that the products reflect the most current trial eligibility state.
    ///
    /// This method is typically called after significant subscription events that might affect
    /// trial eligibility, such as:
    /// - Successful purchases (users typically become ineligible for trials after purchasing)
    /// - Transaction updates from the App Store
    /// - Account restoration events
    ///
    /// Note: `Internal` for testing
    internal func updateAvailableProductsTrialEligibility() async {
        for index in self.availableProducts.indices {
            Logger.subscriptionStorePurchaseManager.info("updateAvailableProductsTrialStatus subscription id: \(self.availableProducts[index].id)")
            var mutableProduct = self.availableProducts[index]
            await mutableProduct.refreshFreeTrialEligibility()
            self.availableProducts[index] = mutableProduct
        }
    }

    /// Before iOS 17.2 / macOS 14.2 StoreKit exposes only the offer type, so any introductory offer counts as a free trial.
    static func isFreeTrial(_ transaction: Transaction) -> Bool {
        if #available(iOS 17.2, macOS 14.2, *) {
            return transaction.offer?.paymentMode == .freeTrial
        }
        return transaction.offerType == .introductory
    }
}

@available(iOS 15.0, *)
private extension SubscriptionOption {

    init(from product: any SubscriptionProduct, withRecurrence recurrence: String) async {
        var offer: SubscriptionOptionOffer?

        if let introOffer = product.introductoryOffer, introOffer.isFreeTrial {
            let durationInDays = introOffer.periodInDays

            // Get fresh eligibility data
            let isUserEligible = await product.checkFreshFreeTrialEligibility()

            offer = .init(type: .freeTrial, id: introOffer.id ?? "", durationInDays: durationInDays, isUserEligible: isUserEligible)
        }

        self.init(id: product.id, cost: .init(displayPrice: product.displayPrice, recurrence: recurrence), offer: offer)
    }
}

public extension UserDefaults {

    enum Constants {
        static let storefrontRegionOverrideKey = "Subscription.debug.storefrontRegionOverride"
        static let noSubscriptionProductsOverrideKey = "Subscription.debug.noProductsOverride"
        static let usaValue = "usa"
        static let rowValue = "row"
        static let hasPurchasePendingTransactionKey = "Subscription.hasPurchasePendingTransaction"
    }

    dynamic var storefrontRegionOverride: SubscriptionRegion? {
        get {
            switch string(forKey: Constants.storefrontRegionOverrideKey) {
            case "usa":
                return .usa
            case "row":
                return .restOfWorld
            default:
                return nil
            }
        }

        set {
            switch newValue {
            case .usa:
                set(Constants.usaValue, forKey: Constants.storefrontRegionOverrideKey)
            case .restOfWorld:
                set(Constants.rowValue, forKey: Constants.storefrontRegionOverrideKey)
            default:
                removeObject(forKey: Constants.storefrontRegionOverrideKey)
            }
        }
    }

    dynamic var noSubscriptionProductsOverride: Bool {
        get { bool(forKey: Constants.noSubscriptionProductsOverrideKey) }
        set { set(newValue, forKey: Constants.noSubscriptionProductsOverrideKey) }
    }

    /// Indicates that a subscription purchase entered the pending state (e.g., Ask to Buy, payment issues).
    /// This flag is set when StoreKit returns a pending transaction and is used to track
    /// whether users successfully complete their purchases after resolving the pending state.
    var hasPurchasePendingTransaction: Bool {
        get { bool(forKey: Constants.hasPurchasePendingTransactionKey) }
        set { set(newValue, forKey: Constants.hasPurchasePendingTransactionKey) }
    }
}
