//
//  PreferencesSubscriptionSettingsModel.swift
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

import AppKit
import Subscription
import struct Combine.AnyPublisher
import enum Combine.Publishers
import class Combine.AnyCancellable
import BrowserServicesKit
import os.log
import Persistence
import PrivacyConfig

public enum PreferencesSubscriptionSettingsState: String {
    case subscriptionPendingActivation, subscriptionActive, subscriptionExpired, subscriptionFreeTrialActive
}

public final class PreferencesSubscriptionSettingsModel: ObservableObject {

    @Published var subscriptionDetails: String?
    @Published var cancelPendingDowngradeDetails: String?
    @Published var subscriptionStatus: DuckDuckGoSubscription.Status = .unknown
    @Published private var hasActiveTrialOffer: Bool = false
    @Published private var isActivationPending: Bool
    @Published private(set) var subscriptionTier: TierName?
    private var subscriptionPlatform: DuckDuckGoSubscription.Platform?
    private var isSubscriptionActive: Bool = false
    private var availableChanges: DuckDuckGoSubscription.AvailableChanges?
    private var pendingPlans: [DuckDuckGoSubscription.PendingPlan]?
    private var currentProductID: String?

    /// Returns the tier badge variant to display, or nil if badge should not be shown
    var tierBadgeToDisplay: TierBadgeView.Variant? {
        guard let tier = subscriptionTier else { return nil }
        switch tier {
        case .plus: return .plus
        case .pro: return .pro
        }
    }

    /// Returns true if "View All Plans" option should be shown
    /// Requirements:
    /// - Subscription is active
    var shouldShowViewAllPlans: Bool {
        guard isSubscriptionActive else { return false }
        return true
    }

    /// Returns true if "Upgrade" option should be shown
    /// Requirements:
    /// - Subscription is active
    /// - No pending plan (don't show upgrade if downgrade is scheduled)
    /// - There are available upgrades
    var shouldShowUpgrade: Bool {
        guard isSubscriptionActive else { return false }
        // Don't show upgrade if there's a pending plan (downgrade scheduled)
        guard pendingPlans?.isEmpty ?? true else { return false }
        return firstAvailableUpgradeTier != nil
    }

    /// Returns the first available upgrade tier name, sorted by order
    var firstAvailableUpgradeTier: String? {
        availableChanges?.upgrade
            .sorted { $0.order < $1.order }
            .first?.tier
    }

    var subscriptionManageButtonText: String {
        UserText.managePaymentOrCancelButton
    }

    @Published var email: String?
    var hasEmail: Bool { !(email?.isEmpty ?? true) }

    var expiredSubscriptionPurchaseButtonTitle: String {
        if winBackOfferVisibilityManager.isOfferAvailable {
            UserText.winBackCampaignLoggedInPreferencesCTA
        } else if blackFridayCampaignProvider.isCampaignEnabled {
            UserText.blackFridayCampaignPreferencesCTA(discountPercent: blackFridayCampaignProvider.discountPercent)
        } else {
            UserText.viewPlansExpiredButtonTitle
        }
    }

    var currentPurchasePlatform: SubscriptionEnvironment.PurchasePlatform { subscriptionManager.currentEnvironment.purchasePlatform }

    private let subscriptionManager: any SubscriptionStatusProviding & SubscriptionURLProviding & SubscriptionAccountManaging & SubscriptionPurchasing
    private let keyValueStore: ThrowingKeyValueStoring
    private let winBackOfferVisibilityManager: WinBackOfferVisibilityManaging
    private let blackFridayCampaignProvider: BlackFridayCampaignProviding
    private let userEventHandler: (PreferencesSubscriptionSettingsModel.UserEvent) -> Void
    private let cancelPendingDowngradeHandler: ((String) async -> Void)?
    private var fetchSubscriptionDetailsTask: Task<(), Never>?
    let withdrawal: PreferencesSubscriptionWithdrawalModel

    private var subscriptionChangeObserver: AnyCancellable?
    private var simulatedStateObserver: Any?
    private let subscriptionStateSimulator: SubscriptionStateSimulating?

    /// The fake subscription state set from the debug menu, or nil when the state is real.
    @Published private(set) var simulatedState: SimulatedSubscriptionState?

    @Published public var settingsState: PreferencesSubscriptionSettingsState = .subscriptionPendingActivation

    private var cancellables = Set<AnyCancellable>()

    public enum UserEvent {
        case openFeedback,
             openURL(SubscriptionURL),
             openManageSubscriptionsInAppStore,
             openCustomerPortalURL(URL),
             didClickManageEmail,
             didOpenSubscriptionSettings,
             didClickChangePlanOrBilling,
             didClickRemoveSubscription,
             openWinBackOfferLandingPage,
             didClickViewAllPlans,
             didClickUpgradeToPro,
             didClickCancelPendingDowngrade,
             didClickWithdraw,
             didShowWithdrawalDialog,
             didClickConfirmWithdrawal,
             didClickKeepSubscription,
             withdrawalDidStart,
             withdrawalDidFinish,
             withdrawalDidFail(Error),
             withdrawalEligibilityDidFail(Error)
    }

    public init(userEventHandler: @escaping (PreferencesSubscriptionSettingsModel.UserEvent) -> Void,
                subscriptionManager: any SubscriptionStatusProviding & SubscriptionURLProviding & SubscriptionAccountManaging & SubscriptionPurchasing,
                subscriptionStateUpdate: AnyPublisher<PreferencesSidebarSubscriptionState, Never>,
                keyValueStore: ThrowingKeyValueStoring,
                winBackOfferVisibilityManager: WinBackOfferVisibilityManaging,
                blackFridayCampaignProvider: BlackFridayCampaignProviding,
                cancelPendingDowngradeHandler: ((String) async -> Void)? = nil,
                isWithdrawalEnabled: @escaping () -> Bool = { false },
                subscriptionStateSimulator: SubscriptionStateSimulating? = nil) {
        self.subscriptionManager = subscriptionManager
        self.subscriptionStateSimulator = subscriptionStateSimulator
        self.simulatedState = subscriptionStateSimulator?.simulatedState
        self.userEventHandler = userEventHandler
        self.keyValueStore = keyValueStore
        self.winBackOfferVisibilityManager = winBackOfferVisibilityManager
        self.blackFridayCampaignProvider = blackFridayCampaignProvider
        self.cancelPendingDowngradeHandler = cancelPendingDowngradeHandler
        self.isActivationPending = subscriptionManager.isActivationPending
        self.withdrawal = PreferencesSubscriptionWithdrawalModel(subscriptionManager: subscriptionManager,
                                                                 isFeatureEnabled: isWithdrawalEnabled,
                                                                 userEventHandler: userEventHandler)
        Task {
            await self.updateSubscription(forceRefresh: false)
        }

        self.email = subscriptionManager.userEmail

        subscriptionChangeObserver = subscriptionManager.observeSubscriptionUpdates { [weak self] update in
            guard let self else { return }
            if update.event == .activationPendingChanged {
                self.isActivationPending = update.isActivationPending
                return
            }
            guard case .subscriptionChanged = update.event else { return }
            Logger.general.debug("Subscription change received")
            guard self.fetchSubscriptionDetailsTask == nil else { return }
            self.fetchSubscriptionDetailsTask = Task { [weak self] in
                defer {
                    self?.fetchSubscriptionDetailsTask = nil
                }

                await self?.fetchEmail()
                await self?.updateSubscription(forceRefresh: false)
                await self?.fetchWithdrawalEligibility()
            }
        }

        simulatedStateObserver = NotificationCenter.default.addObserver(forName: .simulatedSubscriptionStateDidChange,
                                                                        object: nil,
                                                                        queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.updateSubscription(forceRefresh: false)
                await self?.fetchWithdrawalEligibility()
            }
        }

        Publishers.CombineLatest4($subscriptionStatus, $hasActiveTrialOffer, subscriptionStateUpdate, $isActivationPending)
            .map { status, hasTrialOffer, state, isActivationPending in

                Logger.subscription.debug("""
Update subscription state: \(state.debugDescription, privacy: .public)
hasActiveTrialOffer: \(hasTrialOffer, privacy: .public)
""")

                switch status {
                case .expired, .inactive:
                    return isActivationPending ? PreferencesSubscriptionSettingsState.subscriptionPendingActivation : PreferencesSubscriptionSettingsState.subscriptionExpired
                case .autoRenewable, .notAutoRenewable, .gracePeriod:
                    // Check for free trial first
                    if hasTrialOffer {
                        return PreferencesSubscriptionSettingsState.subscriptionFreeTrialActive
                    } else if state.hasAnyEntitlement {
                        return PreferencesSubscriptionSettingsState.subscriptionActive
                    } else {
                        return PreferencesSubscriptionSettingsState.subscriptionPendingActivation
                    }
                default:
                    return PreferencesSubscriptionSettingsState.subscriptionPendingActivation
                }

            }
            .removeDuplicates()
            .assign(to: \.settingsState, onWeaklyHeld: self)
            .store(in: &cancellables)

        withdrawal.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    deinit {
        if let simulatedStateObserver {
            NotificationCenter.default.removeObserver(simulatedStateObserver)
        }
    }

    @MainActor
    func didAppear() {
        userEventHandler(.didOpenSubscriptionSettings)
        Task { [subscriptionManager] in await subscriptionManager.activatePendingSubscriptionIfNeeded() }
        fetchAndUpdateSubscriptionDetails()
    }

    @MainActor
    func purchaseAction() {
        if winBackOfferVisibilityManager.isOfferAvailable {
            userEventHandler(.openWinBackOfferLandingPage)
        } else {
            userEventHandler(.openURL(.purchase))
        }
    }

    enum ChangePlanOrBillingAction {
        case presentSheet(ManageSubscriptionSheet)
        case navigateToManageSubscription(() -> Void)
        case showInternalSubscriptionAlert
    }

    enum ViewAllPlansAction {
        case navigateToPlans(() -> Void)
        case navigateToManageSubscription(() -> Void)
        case presentSheet(ManageSubscriptionSheet)
        case showInternalSubscriptionAlert
    }

    enum CancelPendingDowngradeAction {
        case cancelApplePendingDowngrade(() -> Void)
        case navigateToManageSubscription(() -> Void)
        case presentSheet(ManageSubscriptionSheet)
        case showInternalSubscriptionAlert
    }

    /// Returns the appropriate action for "View All Plans" or "Upgrade" based on:
    /// - Subscription platform: where the subscription was purchased
    /// - Current app platform: App Store version vs Stripe (Sparkling) version
    /// - Parameter url: The subscription URL to navigate to (defaults to `.plans`)
    @MainActor
    func viewAllPlansAction(url: SubscriptionURL = .plans) -> ViewAllPlansAction {
        // Fire appropriate event for pixel tracking
        if case .upgradeToTier = url {
            userEventHandler(.didClickUpgradeToPro)
        } else {
            userEventHandler(.didClickViewAllPlans)
        }

        guard let subscriptionPlatform = subscriptionPlatform else {
            assertionFailure("Missing or unknown subscriptionPlatform")
            return .navigateToPlans { }
        }

        switch subscriptionPlatform {
        case .apple:
            if currentPurchasePlatform == .appStore {
                // Apple subscription on App Store app → show plans/upgrade page
                return .navigateToPlans { [weak self] in
                    self?.userEventHandler(.openURL(url))
                }
            } else {
                // Apple subscription on Stripe app → show Apple dialog with instructions
                return .presentSheet(.apple)
            }
        case .stripe:
            return .navigateToPlans { [weak self] in
                self?.userEventHandler(.openURL(url))
            }
        case .google:
            return .presentSheet(.google)
        case .unknown:
            return .showInternalSubscriptionAlert
        }
    }

    private func openStripeCustomerPortal() {
        Task {
            do {
                let url = try await subscriptionManager.getCustomerPortalURL()
                userEventHandler(.openCustomerPortalURL(url))
            } catch {
                Logger.general.log("Error getting customer portal URL: \(error, privacy: .public)")
            }
        }
    }

    private func cancelApplePendingDowngrade() {
        guard let currentProductID, let cancelPendingDowngradeHandler else {
            assertionFailure("Missing product id or cancelPendingDowngradeHandler in cancelApplePendingDowngrade()")
            return
        }
        Task {
            await cancelPendingDowngradeHandler(currentProductID)
        }
    }

    @MainActor
    func changePlanOrBillingAction() async -> ChangePlanOrBillingAction {
        userEventHandler(.didClickChangePlanOrBilling)

        guard let platform = subscriptionPlatform else {
            assertionFailure("Missing or unknown subscriptionPlatform")
            return .navigateToManageSubscription { }
        }

        switch platform {
        case .apple:
            return .navigateToManageSubscription { [weak self] in
                self?.changePlanOrBilling(for: .appStore)
            }
        case .google:
            return .presentSheet(.google)
        case .stripe:
            return .navigateToManageSubscription { [weak self] in
                self?.changePlanOrBilling(for: .stripe)
            }
        case .unknown:
            return .showInternalSubscriptionAlert
        }
    }

    private func changePlanOrBilling(for environment: SubscriptionEnvironment.PurchasePlatform) {
        switch environment {
        case .appStore:
            userEventHandler(.openManageSubscriptionsInAppStore)
        case .stripe:
            Task {
                do {
                    let url = try await subscriptionManager.getCustomerPortalURL()
                    userEventHandler(.openCustomerPortalURL(url))
                } catch {
                    Logger.general.log("Error getting customer portal URL: \(error, privacy: .public)")
                }
            }
        }
    }

    @MainActor
    func openLearnMore() {
        userEventHandler(.openURL(.helpPagesAddingEmail))
    }

    @MainActor
    func activationFlowAction() {
        switch (subscriptionPlatform, hasEmail) {
        case (.apple, _):
            handleEmailAction(type: .activationFlow)
        case (_, false):
            handleEmailAction(type: .activationFlowAddEmailStep)
        case (_, true):
            handleEmailAction(type: .activationFlowLinkViaEmailStep)
        }
    }

    @MainActor
    func cancelPendingDowngrade() -> CancelPendingDowngradeAction {
        userEventHandler(.didClickCancelPendingDowngrade)

        guard let platform = subscriptionPlatform else {
            assertionFailure("Missing or unknown subscriptionPlatform")
            return .navigateToManageSubscription { }
        }

        switch platform {
        case .apple:
            if currentPurchasePlatform == .appStore {
                return .cancelApplePendingDowngrade { [weak self] in
                    self?.cancelApplePendingDowngrade()
                }
            } else {
                // Apple subscription on Stripe app → show Apple dialog with instructions
                return .presentSheet(.apple)
            }
        case .google:
            return .presentSheet(.google)
        case .stripe:
            return .navigateToManageSubscription { [weak self] in
                self?.openStripeCustomerPortal()
            }
        case .unknown:
            return .showInternalSubscriptionAlert
        }
    }

    @MainActor
    func editEmailAction() {
        handleEmailAction(type: .editEmail)
    }

    private enum SubscriptionEmailActionType {
        case activationFlow, activationFlowAddEmailStep, activationFlowLinkViaEmailStep, editEmail
    }

    private func handleEmailAction(type: SubscriptionEmailActionType) {
        Task { @MainActor in
            switch type {
            case .activationFlow:
                userEventHandler(.openURL(.activationFlow))
            case .activationFlowAddEmailStep:
                userEventHandler(.openURL(.activationFlowAddEmailStep))
            case .activationFlowLinkViaEmailStep:
                userEventHandler(.openURL(.activationFlowLinkViaEmailStep))
            case .editEmail:
                userEventHandler(.didClickManageEmail)
                userEventHandler(.openURL(.manageEmail))
            }
        }
    }

    @MainActor
    func removeFromThisDeviceAction() {
        userEventHandler(.didClickRemoveSubscription)
        Task {
            await subscriptionManager.signOut(notifyUI: true, userInitiated: true)
        }
    }

    @MainActor
    func openFAQ() {
        userEventHandler(.openURL(.faq))
    }

    @MainActor
    func openUnifiedFeedbackForm() {
        userEventHandler(.openFeedback)
    }

    @MainActor
    func openPrivacyPolicy() {
        userEventHandler(.openURL(.privacyPolicy))
    }

    @MainActor
    func refreshSubscriptionPendingState() {
        Task {
            await subscriptionManager.activatePendingSubscriptionIfNeeded(userInitiated: true)
            if subscriptionManager.currentEnvironment.purchasePlatform == .appStore {
                let appStoreRestoreFlow = subscriptionManager.makeAppStoreRestoreFlow()
                await appStoreRestoreFlow.restoreAccountFromPastPurchase()
            }
            fetchAndUpdateSubscriptionDetails()
        }
    }

    @MainActor
    private func fetchAndUpdateSubscriptionDetails() {
        guard fetchSubscriptionDetailsTask == nil else { return }

        fetchSubscriptionDetailsTask = Task { [weak self] in
            defer {
                self?.fetchSubscriptionDetailsTask = nil
            }

            await self?.fetchEmail()
            await self?.updateSubscription(forceRefresh: true)
            await self?.fetchWithdrawalEligibility()
        }
    }

    @MainActor
    private func fetchWithdrawalEligibility() async {
        guard subscriptionStateSimulator?.simulatedState == nil,
              let subscription = try? await subscriptionManager.getSubscription(forceRefresh: false) else {
            withdrawal.reset()
            return
        }
        await withdrawal.fetchEligibility(for: subscription)
    }

    @MainActor func fetchEmail() async {
        email = (try? await subscriptionManager.account())?.email
    }

    @MainActor
    private func updateSubscription(forceRefresh: Bool) async {
        let simulatedState = subscriptionStateSimulator?.simulatedState
        self.simulatedState = simulatedState
        do {
            let fetchedSubscription: DuckDuckGoSubscription?
            if let simulatedState {
                fetchedSubscription = simulatedState.subscription
            } else {
                fetchedSubscription = try await subscriptionManager.getSubscription(forceRefresh: forceRefresh)
            }
            guard let subscription = fetchedSubscription else {
                Logger.subscription.log("No subscription available")
                subscriptionDetails = nil
                cancelPendingDowngradeDetails = nil
                subscriptionStatus = .unknown
                hasActiveTrialOffer = false
                subscriptionTier = nil
                subscriptionPlatform = nil
                isSubscriptionActive = false
                availableChanges = nil
                pendingPlans = nil
                currentProductID = nil
                return
            }
            Task { @MainActor in
                updateDescription(for: subscription)
                subscriptionPlatform = subscription.platform
                subscriptionStatus = subscription.status
                hasActiveTrialOffer = subscription.hasActiveTrialOffer
                subscriptionTier = subscription.tier
                isSubscriptionActive = subscription.isActive
                availableChanges = subscription.availableChanges
                pendingPlans = subscription.pendingPlans
                currentProductID = subscription.availableChanges?.currentProductId
            }
        } catch {
            Logger.subscription.error("Error getting subscription: \(error, privacy: .public)")
        }
    }

    @MainActor
    func updateDescription(for subscription: DuckDuckGoSubscription) {
        // Clear downgrade banner unless we have a pending plan
        self.cancelPendingDowngradeDetails = nil
        // Check for pending plan first (downgrade scheduled) — only show downgrade copy when pending tier differs from current
        if let pendingPlan = subscription.firstPendingPlan,
           let currentTier = subscription.tier,
           pendingPlan.tier != currentTier {
            let effectiveDate = dateFormatter.string(from: pendingPlan.effectiveAt)
            let tierName = pendingPlan.tier.rawValue.capitalized
            self.subscriptionDetails = UserText.preferencesSubscriptionPendingDowngradeCaption(tierName: tierName, billingPeriod: pendingPlan.billingPeriod, formattedDate: effectiveDate)
            self.cancelPendingDowngradeDetails = UserText.cancelPendingDowngradeBannerInfo(tierName: tierName, effectiveDate: effectiveDate)
            return
        }

        let hasActiveTrialOffer = subscription.hasActiveTrialOffer
        let status = subscription.status
        let period = subscription.billingPeriod
        let formattedDate = dateFormatter.string(from: subscription.expiresOrRenewsAt)

        switch status {
        case .autoRenewable:
            if hasActiveTrialOffer {
                self.subscriptionDetails = UserText.preferencesTrialSubscriptionRenewingCaption(billingPeriod: period, formattedDate: formattedDate)
            } else {
                self.subscriptionDetails = UserText.preferencesSubscriptionRenewingCaption(billingPeriod: period, formattedDate: formattedDate)
            }

        case .expired, .inactive:
            self.subscriptionDetails = UserText.preferencesSubscriptionExpiredCaption(formattedDate: formattedDate)
        default:
            if hasActiveTrialOffer {
                self.subscriptionDetails = UserText.preferencesTrialSubscriptionExpiringCaption(formattedDate: formattedDate)
            } else {
                self.subscriptionDetails = UserText.preferencesSubscriptionExpiringCaption(billingPeriod: period, formattedDate: formattedDate)
            }

        }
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
}

enum ManageSubscriptionSheet: Identifiable {
    case apple, google

    var id: Self {
        return self
    }
}
