//
//  SubscriptionSettingsViewModel.swift
//  DuckDuckGo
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

import Combine
import Foundation
import FoundationExtensions
import SwiftUI
import StoreKit
import Subscription
import AppEnvironment
import AppRouting
import AppTelemetry
import os.log
import PrivacyConfig
import Networking
import Persistence
import FeatureFlags_iOS
import PixelKit
import AIChat
import WideEvent

enum SubscriptionSettingsViewConfiguration {
    case subscribed
    case expired
    case activating
    case trial
}

enum SubscriptionSettingsPresentationState: Equatable {
    case subscribed
    case expired
    case activating
    case trial
    case expiring

    init(initialConfiguration: SubscriptionSettingsViewConfiguration) {
        switch initialConfiguration {
        case .subscribed:
            self = .subscribed
        case .expired:
            self = .expired
        case .activating:
            self = .activating
        case .trial:
            self = .trial
        }
    }

    init(subscriptionInfo: DuckDuckGoSubscription, hasAnyEntitlements: Bool) {
        switch subscriptionInfo.status {
        case .expired, .inactive:
            self = .expired
        default:
            guard hasAnyEntitlements else {
                self = .activating
                return
            }
            self = switch subscriptionInfo.status {
            case .notAutoRenewable:
                .expiring
            default:
                subscriptionInfo.hasActiveTrialOffer ? .trial : .subscribed
            }
        }
    }

    var hasActiveSubscription: Bool {
        switch self {
        case .subscribed, .trial, .expiring:
            return true
        case .expired, .activating:
            return false
        }
    }

    var showsDevices: Bool {
        self != .activating
    }

    var showsSubscriptionManagement: Bool {
        self != .activating
    }
}

/// Status for the cancel-downgrade overlay
enum CancelDowngradeOverlayStatus {
    case planChangeInProgress
    case completingPlanChange
}

final class SubscriptionSettingsViewModel: ObservableObject {
    struct OnboardingRefreshContext: Equatable {
        let presentationState: SubscriptionSettingsPresentationState
        let entitlementStatus: EntitlementStatus?
    }


    private let subscriptionManager: SubscriptionManager
    private let userScriptsDependencies: DefaultScriptSourceProvider.Dependencies
    private var signOutObserver: Any?
    private var subscriptionChangeObserver: Any?
    private var entitlementsChangeObserver: Any?
    private let featureFlagger: FeatureFlagger
    let internalUserDecider: InternalUserDecider
    let wideEvent: WideEventManaging
    private let subscriptionFlowsExecuter: SubscriptionFlowsExecuting
    private let appStorePurchaseFlow: AppStorePurchaseFlow
    private let onboardingKeyValueStore: ThrowingKeyValueStoring
    private let aiChatSettings: AIChatSettingsProvider
    private let locale: Locale
    let cancellationInstrumentation: SubscriptionCancellationInstrumenting
    private let undoCancellationInstrumentation: SubscriptionUndoCancellationInstrumenting
    private var shouldRefreshAfterStripePortal = false
    let withdrawal: SubscriptionWithdrawalModel
    private var withdrawalCancellable: AnyCancellable?
    private var subscriptionRefreshGeneration = 0
    private var lastAppliedSubscriptionRefreshGeneration = 0
    private var entitlementRefreshGeneration = 0

    private var externalAllowedDomains = ["stripe.com"]

    struct State {
        var subscriptionDetails: String = ""
        var expiringHeaderDetails: String?
        var subscriptionEmail: String?
        var isShowingInternalSubscriptionNotice: Bool = false
        var isShowingRemovalNotice: Bool = false
        var shouldDismissView: Bool = false
        var isShowingGoogleView: Bool = false
        var isShowingFAQView: Bool = false
        var isShowingLearnMoreView: Bool = false
        var isShowingPlansView: Bool = false
        var isShowingUpgradeView: Bool = false
        var pendingUpgradeTier: String?
        var subscriptionInfo: DuckDuckGoSubscription?
        var hasCompletedSubscriptionLookup: Bool = false
        var entitlementStatus: EntitlementStatus?
        var isLoadingSubscriptionInfo: Bool = false
        var isKeepingSubscription: Bool = false
        var cancelPendingDowngradeDetails: String?
        var cancelDowngradeTransactionStatus: CancelDowngradeOverlayStatus?
        var cancelDowngradeError: SubscriptionPurchaseError?

        // Used to display stripe WebUI
        var stripeViewModel: SubscriptionExternalLinkViewModel?
        var isShowingStripeView: Bool = false

        // Display error
        var isShowingConnectionError: Bool = false

        // Used to display the FAQ WebUI
        var faqViewModel: SubscriptionExternalLinkViewModel
        var learnMoreViewModel: SubscriptionExternalLinkViewModel

        let featureFlagger: FeatureFlagger
        private let initialPresentationState: SubscriptionSettingsPresentationState

        var presentationState: SubscriptionSettingsPresentationState {
            guard hasCompletedSubscriptionLookup else { return initialPresentationState }
            guard let subscriptionInfo else { return .activating }
            guard subscriptionInfo.status != .expired, subscriptionInfo.status != .inactive else { return .expired }
            guard let entitlementStatus else { return .activating }
            return SubscriptionSettingsPresentationState(subscriptionInfo: subscriptionInfo,
                                                         hasAnyEntitlements: entitlementStatus.hasAnyEntitlements)
        }

        var onboardingRefreshContext: OnboardingRefreshContext {
            OnboardingRefreshContext(presentationState: presentationState,
                                     entitlementStatus: entitlementStatus)
        }

        init(initialConfiguration: SubscriptionSettingsViewConfiguration,
             faqURL: URL,
             learnMoreURL: URL,
             userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
             featureFlagger: FeatureFlagger) {
            self.initialPresentationState = SubscriptionSettingsPresentationState(initialConfiguration: initialConfiguration)
            self.featureFlagger = featureFlagger
            self.faqViewModel = SubscriptionExternalLinkViewModel(url: faqURL, userScriptsDependencies: userScriptsDependencies, featureFlagger: featureFlagger)
            self.learnMoreViewModel = SubscriptionExternalLinkViewModel(url: learnMoreURL, userScriptsDependencies: userScriptsDependencies, featureFlagger: featureFlagger)
        }
    }

    // Publish the currently selected feature
    @Published var selectedFeature: SettingsViewModel.SettingsDeepLinkSection?

    // Read only View State - Should only be modified from the VM
    @Published private(set) var state: State

    /// Cancel-downgrade error; use this for alert binding so SwiftUI reliably updates when set from callbacks.
    @Published private(set) var cancelDowngradeError: SubscriptionPurchaseError?

    enum OnboardingSetupState {
        case hidden
        case setup(SubscriptionOnboardingProgress)
    }

    /// Whether the "Continue Setup" card and re-entry flow are available, and the checklist to show if so. See `refreshOnboardingState(isPIRAvailable:)`.
    @Published private(set) var onboardingSetupState: OnboardingSetupState = .hidden

    var onboardingPersistor: SubscriptionOnboardingProgressPersistor {
        SubscriptionOnboardingProgressPersistor(keyValueStore: onboardingKeyValueStore)
    }

    public let usesUnifiedFeedbackForm: Bool

    /// Returns the tier badge variant to display, or nil if badge should not be shown
    var tierBadgeToDisplay: TierBadgeView.Variant? {
        guard !isResolvingSubscriptionManagement,
              state.presentationState != .activating,
              let tier = state.subscriptionInfo?.tier else { return nil }
        switch tier {
        case .plus: return .plus
        case .pro: return .pro
        }
    }

    /// Returns true if "View All Plans" option should be shown
    /// Requirements:
    /// - Subscription is active
    var shouldShowViewAllPlans: Bool {
        guard !isResolvingSubscriptionManagement,
              state.presentationState.hasActiveSubscription,
              let subscriptionInfo = state.subscriptionInfo,
              subscriptionInfo.isActive else {
            return false
        }
        return true
    }

    /// Returns true if "Upgrade" section should be shown
    /// Requirements:
    /// - Subscription is active
    /// - No pending plan (don't show upgrade if downgrade is scheduled)
    /// - Backend reports available upgrades
    var shouldShowUpgrade: Bool {
        guard !isResolvingSubscriptionManagement,
              state.presentationState.hasActiveSubscription,
              let subscriptionInfo = state.subscriptionInfo,
              subscriptionInfo.isActive else {
            return false
        }
        // Don't show upgrade if there's a pending plan (downgrade scheduled)
        guard subscriptionInfo.pendingPlans?.isEmpty ?? true else { return false }
        return firstAvailableUpgradeTier != nil
    }

    var isResolvingSubscriptionManagement: Bool {
        state.isLoadingSubscriptionInfo ||
            !state.hasCompletedSubscriptionLookup ||
            (state.subscriptionInfo?.isActive == true && state.entitlementStatus == nil)
    }

    /// Returns the first available upgrade tier name, sorted by order (lowest order first)
    var firstAvailableUpgradeTier: String? {
        state.subscriptionInfo?.availableChanges?.upgrade
            .sorted { $0.order < $1.order }
            .first?.tier
    }

    var subscriptionManageButtonText: String {
        if isAppleSubscriptionWithCancellationFlowEnabled {
            return UserText.subscriptionManageSubscription
        }
        return UserText.subscriptionManagePayment
    }

    var isEligibleToCancel: Bool {
        state.subscriptionInfo?.status == .autoRenewable && isAppleSubscriptionWithCancellationFlowEnabled
    }

    var isEligibleToKeepSubscription: Bool {
        state.subscriptionInfo?.status == .notAutoRenewable
            && state.subscriptionInfo?.platform == .apple
            && featureFlagger.isFeatureOn(.subscriptionUndoCancellation)
    }

    private var isAppleSubscriptionWithCancellationFlowEnabled: Bool {
        state.subscriptionInfo?.platform == .apple && locale.isEnglishUnitedStates && featureFlagger.isFeatureOn(.subscriptionCancellationFlow)
    }

    func cancelSubscriptionTapped() {
        cancellationInstrumentation.cancelSubscriptionTapped(subscription: state.subscriptionInfo)
    }

    @MainActor
    func openStoreCancellation() async {
        await manageAppleSubscription(entry: .cancellation)
    }

    /// Turns renewal back on by re-purchasing the current product, or opens Apple's Manage Subscriptions sheet
    /// if the re-purchase fails for any reason other than the user cancelling or the purchase pending approval.
    @MainActor
    func keepSubscription() async {
        guard !state.isKeepingSubscription, let subscription = state.subscriptionInfo else { return }
        state.isKeepingSubscription = true
        defer { state.isKeepingSubscription = false }

        let productID = subscription.availableChanges?.currentProductId ?? subscription.productId
        undoCancellationInstrumentation.keepSubscriptionTapped(subscription: subscription)
        await repurchase(productID: productID, retryRepurchase: true)
    }

    @MainActor
    private func repurchase(productID: String, retryRepurchase: Bool) async {
        let result = await appStorePurchaseFlow.keepSubscription(productID: productID)
        undoCancellationInstrumentation.purchaseFlowReturned(with: result)
        switch result {
        case .success:
            let didRefresh = await fetchAndUpdateSubscriptionDetails(forceRefresh: false, loadingIndicator: false)
            // The App Store can return success without showing the purchase sheet or turning renewal back on, while a second attempt works.
            if retryRepurchase,
               featureFlagger.isFeatureOn(.subscriptionUndoCancellationRetry),
               state.subscriptionInfo?.status == .notAutoRenewable {
                await repurchase(productID: productID, retryRepurchase: false)
            } else if didRefresh, let refreshedSubscription = state.subscriptionInfo {
                undoCancellationInstrumentation.subscriptionRefreshedAfterPurchase(refreshedSubscription)
            }
        case .failure(.cancelledByUser), .failure(.transactionPendingAuthentication):
            break
        case .failure(.confirmationFailed):
            _ = await fetchAndUpdateSubscriptionDetails(forceRefresh: true, loadingIndicator: false)
        case .failure:
            // No cancellation entry
            await manageAppleSubscription(entry: nil)
        }
    }

    /// Handles navigation to plans page based on subscription platform
    /// - Parameters:
    ///   - tier: The tier to upgrade to
    func navigateToPlans(tier: String? = nil) {
        guard let platform = state.subscriptionInfo?.platform else { return }

        // Fire appropriate pixel
        if tier != nil {
            PixelKit.fire(Pixel.Event.subscriptionUpgradeClick)
        } else {
            PixelKit.fire(Pixel.Event.subscriptionViewAllPlansClick)
        }

        switch platform {
        case .apple, .stripe:
            if tier != nil {
                state.pendingUpgradeTier = tier
                state.isShowingUpgradeView = true
            } else {
                state.isShowingPlansView = true
            }
        case .google:
            displayGoogleView(true)
        case .unknown:
            displayInternalSubscriptionNotice(true)
        }
    }

    func displayUpgradeView(_ value: Bool) {
        if value != state.isShowingUpgradeView {
            state.isShowingUpgradeView = value
        }
    }

    private let keyValueStorage: KeyValueStoring

    init(initialConfiguration: SubscriptionSettingsViewConfiguration,
         subscriptionManager: SubscriptionManager = AppDependencyProvider.shared.subscriptionManager,
         featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         internalUserDecider: InternalUserDecider = AppDependencyProvider.shared.internalUserDecider,
         wideEvent: WideEventManaging = AppDependencyProvider.shared.wideEvent,
         keyValueStorage: KeyValueStoring = SubscriptionSettingsStore(),
         onboardingKeyValueStore: ThrowingKeyValueStoring,
         userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
         subscriptionFlowsExecuter: SubscriptionFlowsExecuting? = nil,
         appStorePurchaseFlow: AppStorePurchaseFlow? = nil,
         aiChatSettings: AIChatSettingsProvider = AIChatSettings(),
         locale: Locale = .current,
         cancellationInstrumentation: SubscriptionCancellationInstrumenting? = nil,
         undoCancellationInstrumentation: SubscriptionUndoCancellationInstrumenting? = nil,
         withdrawalInstrumentation: SubscriptionWithdrawalInstrumenting = SubscriptionWithdrawalInstrumentation()) {
        self.subscriptionManager = subscriptionManager
        self.userScriptsDependencies = userScriptsDependencies
        self.featureFlagger = featureFlagger
        self.internalUserDecider = internalUserDecider
        self.wideEvent = wideEvent
        self.onboardingKeyValueStore = onboardingKeyValueStore
        self.aiChatSettings = aiChatSettings
        self.locale = locale
        self.cancellationInstrumentation = cancellationInstrumentation ?? SubscriptionCancellationInstrumentation(wideEvent: wideEvent)
        self.undoCancellationInstrumentation = undoCancellationInstrumentation ?? SubscriptionUndoCancellationInstrumentation(wideEvent: wideEvent)
        self.withdrawal = SubscriptionWithdrawalModel(subscriptionManager: subscriptionManager,
                                                      featureFlagger: featureFlagger,
                                                      locale: locale,
                                                      instrumentation: withdrawalInstrumentation)
        let dependencies = SubscriptionPagesUseSubscriptionFeatureDependencies.make(subscriptionManager: subscriptionManager,
                                                                                     wideEvent: wideEvent)
        self.subscriptionFlowsExecuter = subscriptionFlowsExecuter ?? dependencies.subscriptionFlowsExecuter
        self.appStorePurchaseFlow = appStorePurchaseFlow ?? dependencies.appStorePurchaseFlow
        let subscriptionFAQURL = subscriptionManager.url(for: .faq)
        let learnMoreURL = subscriptionFAQURL.appendingPathComponent("adding-email")
        self.state = State(initialConfiguration: initialConfiguration,
                           faqURL: subscriptionFAQURL,
                           learnMoreURL: learnMoreURL,
                           userScriptsDependencies: userScriptsDependencies,
                           featureFlagger: featureFlagger)
        self.usesUnifiedFeedbackForm = subscriptionManager.isUserAuthenticated
        self.keyValueStorage = keyValueStorage
        setupNotificationObservers()
        withdrawalCancellable = withdrawal.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    private var dateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .long
#if DEBUG
        dateFormatter.timeStyle = .medium
#else
        dateFormatter.timeStyle = .none
#endif
        return dateFormatter
    }()

    /// Refreshes `onboardingSetupState`. Call on first appear, and again once the onboarding flow finishes —
    /// a step completed there can change what the card shows.
    @MainActor
    func refreshOnboardingState(isPIRAvailable: Bool) async {
        let refreshContext = state.onboardingRefreshContext
        let isEnabled = SubscriptionOnboardingExperiment.isSettingsReEntryEnabled(
            using: featureFlagger,
            hasStartedFlow: onboardingPersistor.postCheckoutFlowStartedAt != nil,
            hasActiveSubscription: refreshContext.presentationState.hasActiveSubscription)
        guard isEnabled else {
            onboardingSetupState = .hidden
            return
        }
        guard let entitlement = refreshContext.entitlementStatus else {
            onboardingSetupState = .hidden
            return
        }
        // Once fully done, a Duck.ai toggle flip in Settings shouldn't resurrect or alter the checklist.
        let checklist = SubscriptionOnboardingChecklistItem.checklist(isPIRAvailable: isPIRAvailable, entitlement: entitlement)
        let currentPercentage = SubscriptionOnboardingChecklistItem.completionPercentage(completed: onboardingPersistor.completedItems, checklist: checklist)
        let duckAIChatStatus: SubscriptionOnboardingDuckAIChatStatus = currentPercentage < 100
            ? (aiChatSettings.isAIChatEnabled ? .enabled : .disabled)
            : .reconciliationNotNeeded
        let progress = SubscriptionOnboardingProgress(persistor: onboardingPersistor,
                                                      isPIRAvailable: isPIRAvailable,
                                                      entitlement: entitlement,
                                                      duckAIChatStatus: duckAIChatStatus)
        guard !Task.isCancelled, state.onboardingRefreshContext == refreshContext else { return }
        onboardingSetupState = progress.checklist.isEmpty ? .hidden : .setup(progress)
    }

    func onFirstAppear() {
        Task {
            // Load initial state from the cache
            async let loadedEmailFromCache = await self.fetchAndUpdateAccountEmail(forceRefresh: false)
            async let loadedSubscriptionFromCache = await self.fetchAndUpdateSubscriptionDetails(forceRefresh: false,
                                                                                                 loadingIndicator: false)
            let (_, hasLoadedSubscriptionFromCache) = await (loadedEmailFromCache, loadedSubscriptionFromCache)

            async let withdrawalEligibility = await self.fetchWithdrawalEligibility()

            // Reload remote subscription and email state
            async let reloadedEmail = await self.fetchAndUpdateAccountEmail(forceRefresh: true)
            async let reloadedSubscription = await self.fetchAndUpdateSubscriptionDetails(forceRefresh: true,
                                                                                          loadingIndicator: !hasLoadedSubscriptionFromCache)
            _ = await (reloadedEmail, reloadedSubscription, withdrawalEligibility)
        }
    }

    @MainActor
    private func fetchWithdrawalEligibility() async {
        guard let subscription = state.subscriptionInfo else { return }
        await withdrawal.fetchEligibility(for: subscription)
    }

    @MainActor
    private func fetchAndUpdateSubscriptionDetails(forceRefresh: Bool, loadingIndicator: Bool) async -> Bool {
        Logger.subscription.log("Fetch and update subscription details")
        guard subscriptionManager.isUserAuthenticated else { return false }

        subscriptionRefreshGeneration += 1
        let refreshGeneration = subscriptionRefreshGeneration
        state.isLoadingSubscriptionInfo = loadingIndicator

        do {
            let subscription = try await subscriptionManager.getSubscription(forceRefresh: forceRefresh)
            guard refreshGeneration > lastAppliedSubscriptionRefreshGeneration else { return state.subscriptionInfo != nil }

            lastAppliedSubscriptionRefreshGeneration = refreshGeneration
            if refreshGeneration == subscriptionRefreshGeneration {
                state.isLoadingSubscriptionInfo = false
            }
            state.hasCompletedSubscriptionLookup = true

            guard let subscription else {
                Logger.subscription.log("No subscription available — resetting subscription state")
                state.subscriptionInfo = nil
                state.entitlementStatus = nil
                state.subscriptionDetails = ""
                state.expiringHeaderDetails = nil
                state.cancelPendingDowngradeDetails = nil
                return false
            }
            state.subscriptionInfo = subscription
            updateSubscriptionsStatusMessage(subscription: subscription,
                                             date: subscription.expiresOrRenewsAt,
                                             product: subscription.productId,
                                             billingPeriod: subscription.billingPeriod)
            await refreshEntitlements()
            return true
        } catch {
            guard refreshGeneration == subscriptionRefreshGeneration else { return false }
            Logger.subscription.error("Failed to fetch subscription details: \(error, privacy: .public)")
            state.isLoadingSubscriptionInfo = false
            state.hasCompletedSubscriptionLookup = true
            return false
        }
    }

    func fetchAndUpdateAccountEmail(forceRefresh: Bool = false) async -> Bool {
        Logger.subscription.log("Fetch and update account email")
        guard subscriptionManager.isUserAuthenticated else { return false }

        let tokensPolicy: AuthTokensCachePolicy = forceRefresh ? .localForceRefresh : .localValid

        do {
            let tokenContainer = try await subscriptionManager.getTokenContainer(policy: tokensPolicy)
            Task { @MainActor in
                self.state.subscriptionEmail = tokenContainer.decodedAccessToken.email
            }
            return true
        } catch {
            Logger.subscription.error("Failed to fetch account email: \(error, privacy: .public)")
            return false
        }
    }

    func manageSubscription() {
        Logger.subscription.log("User action: manageSubscription")

        guard let platform = state.subscriptionInfo?.platform else {
            assertionFailure("Invalid subscription platform")
            return
        }

        let entryPoint: SubscriptionCancellationWideEventData.EntryPoint = if isAppleSubscriptionWithCancellationFlowEnabled {
            .manageSubscription
        } else {
            .managePaymentOrCancel
        }
        cancellationInstrumentation.manageSubscriptionTapped(entryPoint: entryPoint, subscription: state.subscriptionInfo)

        switch platform {
        case .apple:
            Task {
                await manageAppleSubscription(entry: .manage)
            }
        case .google:
            displayGoogleView(true)
        case .stripe:
            shouldRefreshAfterStripePortal = true
            Task { await manageStripeSubscription() }
        case .unknown:
            manageInternalSubscription()
        }
    }

    // MARK: - Cancel Pending Downgrade

    /// Handles cancel pending downgrade based on subscription platform (mirrors navigateToPlans pattern).
    func cancelPendingDowngrade() {
        guard let platform = state.subscriptionInfo?.platform else {
            if state.subscriptionInfo != nil {
                assertionFailure("Missing or unknown subscription platform")
            }
            displayInternalSubscriptionNotice(true)
            return
        }

        switch platform {
        case .apple:
            guard state.cancelDowngradeTransactionStatus == nil else { return }
            state.cancelDowngradeTransactionStatus = .planChangeInProgress
            state.cancelDowngradeError = nil
            cancelDowngradeError = nil
            PixelKit.fire(Pixel.Event.subscriptionCancelPendingDowngradeClick)
            Task { await self.runCancelHandler() }
        case .google:
            displayGoogleView(true)
        case .stripe:
            Task { await manageStripeSubscription() }
        case .unknown:
            displayInternalSubscriptionNotice(true)
        }
    }

    @MainActor
    private func runCancelHandler() async {
        guard let productId = state.subscriptionInfo?.availableChanges?.currentProductId else {
            state.cancelDowngradeTransactionStatus = nil
            setCancelDowngradeError(nil)
            return
        }
        let setError: (AppStorePurchaseFlowError?) -> Void = { [weak self] in self?.setCancelDowngradeError($0) }
        let setStatus: (SubscriptionTransactionStatus) -> Void = { [weak self] in self?.setCancelDowngradeStatus($0) }
        await subscriptionFlowsExecuter.performTierChange(to: productId,
                                                          changeType: "upgrade",
                                                          wideEventFunnelName: SubscriptionPlanChangeOrigin.cancelDowngrade.rawValue,
                                                          setTransactionStatus: setStatus,
                                                          setTransactionError: setError,
                                                          pushPurchaseUpdate: nil)
    }

    /// Called by the cancel-downgrade performer callbacks when transaction status changes (e.g. .idle when done).
    @MainActor
    func setCancelDowngradeStatus(_ status: SubscriptionTransactionStatus) {
        switch status {
        case .changingPlan:
            state.cancelDowngradeTransactionStatus = .planChangeInProgress
        case .planChangePolling:
            state.cancelDowngradeTransactionStatus = .completingPlanChange
        default:
            state.cancelDowngradeTransactionStatus = nil
        }
    }

    /// Called by the cancel-downgrade performer callbacks when an error occurs.
    /// Maps AppStorePurchaseFlowError to SubscriptionPurchaseError so the view can reuse the same alert logic as the purchase flow.
    @MainActor
    func setCancelDowngradeError(_ error: AppStorePurchaseFlowError?) {
        let mapped = subscriptionPurchaseError(from: error)
        state.cancelDowngradeError = mapped
        cancelDowngradeError = mapped
    }

    private func subscriptionPurchaseError(from error: AppStorePurchaseFlowError?) -> SubscriptionPurchaseError? {
        guard let error = error else { return nil }
        switch error {
        case .cancelledByUser:
            return .cancelledByUser
        case .transactionPendingAuthentication:
            return .purchasePendingTransaction
        case .missingEntitlements:
            return .missingEntitlements
        case .purchaseFailed:
            return .purchaseFailed
        case .internalError:
            return .generalError
        default:
            return .purchaseFailed
        }
    }

    /// Called by the view when the user dismisses the cancel-downgrade error alert.
    func clearCancelDowngradeError() {
        state.cancelDowngradeError = nil
        cancelDowngradeError = nil
    }

    // MARK: -

    private func setupNotificationObservers() {
        signOutObserver = NotificationCenter.default.addObserver(forName: .accountDidSignOut, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async {
                self?.state.shouldDismissView = true
            }
        }

        subscriptionChangeObserver = NotificationCenter.default.addObserver(forName: .subscriptionDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { [weak self] in
                _ = await self?.fetchAndUpdateSubscriptionDetails(forceRefresh: false, loadingIndicator: false)
            }
        }

        entitlementsChangeObserver = NotificationCenter.default.addObserver(forName: .entitlementsDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { [weak self] in
                await self?.refreshEntitlements()
            }
        }
    }

    @MainActor
    private func refreshEntitlements() async {
        entitlementRefreshGeneration += 1
        let refreshGeneration = entitlementRefreshGeneration
        let entitlementStatus = await subscriptionManager.getAllEntitlementStatus()
        guard refreshGeneration == entitlementRefreshGeneration else { return }
        state.entitlementStatus = entitlementStatus
    }

    @MainActor
    private func updateSubscriptionsStatusMessage(subscription: DuckDuckGoSubscription,
                                                  date: Date,
                                                  product: String,
                                                  billingPeriod: DuckDuckGoSubscription.BillingPeriod) {
        state.cancelPendingDowngradeDetails = nil
        state.expiringHeaderDetails = nil
        if isEligibleToKeepSubscription {
            undoCancellationInstrumentation.keepSubscriptionShown(subscription: subscription)
        }

        // Check for pending plan first (downgrade scheduled) — only show downgrade copy when pending tier differs from current
        if let pendingPlan = subscription.firstPendingPlan,
           let currentTier = subscription.tier,
           pendingPlan.tier != currentTier {
            let effectiveDate = dateFormatter.string(from: pendingPlan.effectiveAt)
            let tierName = pendingPlan.tier.rawValue.capitalized
            state.subscriptionDetails = UserText.pendingDowngradeInfo(tierName: tierName, billingPeriod: pendingPlan.billingPeriod, effectiveDate: effectiveDate)
            state.cancelPendingDowngradeDetails = UserText.cancelPendingDowngradeBannerInfo(tierName: tierName, effectiveDate: effectiveDate)
            return
        }

        let date = dateFormatter.string(from: date)

        let hasActiveTrialOffer = subscription.hasActiveTrialOffer

        switch subscription.status {
        case .autoRenewable:
            if hasActiveTrialOffer {
                state.subscriptionDetails = UserText.renewingTrialSubscriptionInfo(billingPeriod: billingPeriod, renewalDate: date)
            } else {
                state.subscriptionDetails = UserText.renewingSubscriptionInfo(billingPeriod: billingPeriod, renewalDate: date)
            }
        case .notAutoRenewable:
            state.expiringHeaderDetails = UserText.expiringSubscriptionHeaderInfo(expiryDate: date)
            if hasActiveTrialOffer {
                state.subscriptionDetails = UserText.expiringTrialSubscriptionInfo(expiryDate: date)
            } else {
                state.subscriptionDetails = UserText.expiringSubscriptionInfo(billingPeriod: billingPeriod, expiryDate: date)
            }
        case .expired, .inactive:
            state.subscriptionDetails = UserText.expiredSubscriptionInfo(expiration: date)
        default:
            state.subscriptionDetails = UserText.expiringSubscriptionInfo(billingPeriod: billingPeriod, expiryDate: date)
        }
    }

    func removeSubscription() {
        Logger.subscription.log("Remove subscription")

        Task {
            await subscriptionManager.signOut(notifyUI: true, userInitiated: true)
            _ = await ActionMessageView()
            await ActionMessageView.present(message: UserText.subscriptionRemovalConfirmation,
                                            presentationLocation: .withoutBottomBar)
        }
    }

    func displayGoogleView(_ value: Bool) {
        Logger.subscription.log("Show google")
        if value != state.isShowingGoogleView {
            state.isShowingGoogleView = value
        }
    }

    func displayStripeView(_ value: Bool) {
        Logger.subscription.log("Show stripe")
        if value != state.isShowingStripeView {
            state.isShowingStripeView = value
        }
        if !value, shouldRefreshAfterStripePortal {
            shouldRefreshAfterStripePortal = false
            Task { @MainActor in
                _ = await fetchAndUpdateSubscriptionDetails(forceRefresh: true, loadingIndicator: false)
            }
        }
    }

    func displayInternalSubscriptionNotice(_ value: Bool) {
        if value != state.isShowingInternalSubscriptionNotice {
            state.isShowingInternalSubscriptionNotice = value
        }
    }

    func displayRemovalNotice(_ value: Bool) {
        if value != state.isShowingRemovalNotice {
            state.isShowingRemovalNotice = value
        }
    }

    func displayPlansView(_ value: Bool) {
        if value != state.isShowingPlansView {
            state.isShowingPlansView = value
        }
    }

    func displayFAQView(_ value: Bool) {
        Logger.subscription.log("Show faq")
        if value != state.isShowingFAQView {
            state.isShowingFAQView = value
        }
    }

    func displayLearnMoreView(_ value: Bool) {
        Logger.subscription.log("Show learn more")
        if value != state.isShowingLearnMoreView {
            state.isShowingLearnMoreView = value
        }
    }

    func showConnectionError(_ value: Bool) {
        if value != state.isShowingConnectionError {
            DispatchQueue.main.async {
                self.state.isShowingConnectionError = value
            }
        }
    }

    @MainActor
    func showTermsOfService() {
        let privacyPolicyQuickLinkURL = URL(string: AppDeepLinkSchemes.quickLink.appending(SettingsSubscriptionView.ViewConstants.privacyPolicyURL.absoluteString))!
        openURL(privacyPolicyQuickLinkURL)
    }

    // MARK: -

    @MainActor private func manageAppleSubscription(entry: SubscriptionCancellationEntry?) async {
        Logger.subscription.log("Managing Apple Subscription")
        if let subscriptionBefore = state.subscriptionInfo, subscriptionBefore.isActive {
            let url = subscriptionManager.url(for: .manageSubscriptionsInAppStore)
            if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                do {
                    try await AppStore.showManageSubscriptions(in: windowScene)
                    if entry != nil {
                        cancellationInstrumentation.manageSubscriptionSheetShown()
                    }
                    await refetchAndDetectCancellation(since: subscriptionBefore, entry: entry)
                } catch {
                    if entry != nil {
                        cancellationInstrumentation.appStoreSheetFailed(error)
                    }
                    self.openURL(url)
                }
            } else {
                self.openURL(url)
            }
        }
    }

    @MainActor private func refetchAndDetectCancellation(since subscriptionBefore: DuckDuckGoSubscription, entry: SubscriptionCancellationEntry?) async {
        // Force a refetch so the status reflects any change made in the App Store, and update Settings with it.
        _ = await fetchAndUpdateSubscriptionDetails(forceRefresh: true, loadingIndicator: false)
        guard let entry,
              subscriptionBefore.status == .autoRenewable,
              state.subscriptionInfo?.status == .notAutoRenewable else { return }
        cancellationInstrumentation.appStoreSubscriptionCancelled(entry: entry, subscription: subscriptionBefore)
    }

    private func manageStripeSubscription() async {
        Logger.subscription.log("Managing Stripe Subscription")

        guard subscriptionManager.isUserAuthenticated else { return }

        do {
            // Get Stripe Customer Portal URL and update the model
            let url = try await subscriptionManager.getCustomerPortalURL()
            cancellationInstrumentation.manageSubscriptionSheetShown()
            if let existingModel = state.stripeViewModel {
                existingModel.url = url
            } else {
                let model = SubscriptionExternalLinkViewModel(url: url,
                                                              allowedDomains: externalAllowedDomains,
                                                              userScriptsDependencies: userScriptsDependencies,
                                                              featureFlagger: featureFlagger)
                Task { @MainActor in
                    self.state.stripeViewModel = model
                }
            }
        } catch {
            Logger.subscription.error("Failed to get Stripe customer portal URL: \(error, privacy: .public)")
            cancellationInstrumentation.stripePortalFailed(error)
        }
        Task { @MainActor in
            self.displayStripeView(true)
        }
    }

    private func manageInternalSubscription() {
        Logger.subscription.log("Managing Internal Subscription")

        Task { @MainActor in
            self.displayInternalSubscriptionNotice(true)
        }
    }

    @MainActor
    private func openURL(_ url: URL) {
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }
    }

    deinit {
        signOutObserver = nil
        subscriptionChangeObserver = nil
        entitlementsChangeObserver = nil
    }
}

private extension EntitlementStatus {

    var hasAnyEntitlements: Bool {
        networkProtection || dataBrokerProtection || identityTheftRestoration || identityTheftRestorationGlobal || paidAIChat
    }
}

public struct SubscriptionSettingsStore: KeyValueStoring {
    private let keyValueFileStore: KeyValueFileStore?

    public init() {
        if let appSupportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            self.keyValueFileStore = try? KeyValueFileStore(location: appSupportDir, name: "com.duckduckgo.app.subscriptionSettingsStore")
        } else {
            self.keyValueFileStore = nil
        }
    }

    public func object(forKey defaultName: String) -> Any? {
        try? keyValueFileStore?.object(forKey: defaultName)
    }
    public func set(_ value: Any?, forKey defaultName: String) {
        try? keyValueFileStore?.set(value, forKey: defaultName)
    }
    public func removeObject(forKey defaultName: String) {
        try? keyValueFileStore?.removeObject(forKey: defaultName)
    }
}
