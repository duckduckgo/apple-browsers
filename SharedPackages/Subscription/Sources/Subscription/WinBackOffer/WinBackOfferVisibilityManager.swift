//
//  WinBackOfferVisibilityManager.swift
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

import Combine
import Foundation
import Common
import FoundationExtensions

/// Manages the visibility of the win-back offer.
public protocol WinBackOfferVisibilityManaging {
    /// Whether the urgency message should be shown.
    /// 
    /// The urgency message is shown on the last day of the offer.
    var shouldShowUrgencyMessage: Bool { get }
    /// Whether the launch message should be shown.
    /// 
    /// The launch message is shown on the first launch, once the offer is available.
    var shouldShowLaunchMessage: Bool { get }
    /// Whether the offer is available.
    /// 
    /// Availability depends on feature flag, subscription status, and churn date.
    var isOfferAvailable: Bool { get }
    /// Publishes on the main thread when `shouldShowUrgencyMessage`, `shouldShowLaunchMessage` or `isOfferAvailable` may have
    /// changed: when the subscription state is known or changes, and when the feature flags change.
    var offerStateUpdates: AnyPublisher<Void, Never> { get }
    /// Whether the urgency message has been dismissed.
    /// 
    /// Use this to update the storage when the urgency message is dismissed.
    var didDismissUrgencyMessage: Bool { get set }
    /// Mark the launch message as presented.
    /// 
    /// Use this to update the storage when the launch message is presented.
    func setLaunchMessagePresented(_ newValue: Bool)
    /// Mark the offer as redeemed.
    /// 
    /// Use this to update the storage when the offer is redeemed.
    func setOfferRedeemed(_ newValue: Bool)
}

extension WinBackOfferVisibilityManager {
    enum Constants {
        // After redeeming the offer and churning again, the offer will be available again after 270 days
        static let cooldownPeriod = 270 * TimeInterval.day
        // Offer will be available for 5 days
        static let offerAvailabilityPeriod = 5 * TimeInterval.day
    }
}

/// Default implementation of the WinBackOfferVisibilityManaging protocol.
public final class WinBackOfferVisibilityManager: WinBackOfferVisibilityManaging {
    private let subscriptionManager: any SubscriptionStatusProviding
    private var winbackOfferStore: any WinbackOfferStoring
    private var winbackOfferFeatureFlagProvider: any WinBackOfferFeatureFlagProvider
    private let calendar: Calendar
    private let dateProvider: () -> Date
    // The amount of time to wait before user is eligible after initial churn
    private let timeBeforeOfferAvailability: TimeInterval

    /// Whether the user has an active subscription, as far as this manager knows.
    private enum SubscriptionActivity {
        /// Not known yet: no check has returned and no update has arrived.
        case unknown
        case active
        case inactive
    }

    private var subscriptionActivity: SubscriptionActivity = .unknown {
        didSet {
            if subscriptionActivity != oldValue {
                offerStateSubject.send()
            }
        }
    }
    private let offerStateSubject = PassthroughSubject<Void, Never>()
    /// Incremented each time an update sets `subscriptionActivity`, so a check that started before it doesn't overwrite it.
    private var subscriptionActivityGeneration = 0
    private var hasRequestedSubscriptionCheck = false
    /// The latest subscription read while the feature flag was off. Its churn is recorded once the flag is on.
    private var subscriptionAwaitingChurnCheck: DuckDuckGoSubscription?
    private var subscriptionObservation: AnyCancellable?
    private var featureFlagObservation: AnyCancellable?

    public init(subscriptionManager: any SubscriptionStatusProviding,
                winbackOfferStore: any WinbackOfferStoring,
                winbackOfferFeatureFlagProvider: any WinBackOfferFeatureFlagProvider,
                calendar: Calendar = Calendar.current,
                dateProvider: @escaping () -> Date = Date.init,
                timeBeforeOfferAvailability: TimeInterval = 3 * TimeInterval.day) {
        self.subscriptionManager = subscriptionManager
        self.winbackOfferStore = winbackOfferStore
        self.winbackOfferFeatureFlagProvider = winbackOfferFeatureFlagProvider
        self.calendar = calendar
        self.dateProvider = dateProvider
        self.timeBeforeOfferAvailability = timeBeforeOfferAvailability

        observeSubscriptionDidChange()
        observeFeatureFlagUpdates()
        if isFeatureEnabled {
            checkSubscriptionIfNeeded()
        }
    }

    public var offerStateUpdates: AnyPublisher<Void, Never> {
        offerStateSubject.eraseToAnyPublisher()
    }

    public var shouldShowUrgencyMessage: Bool {
        // Only show if offer was already presented AND it's the last day
        guard let presentationDate = winbackOfferStore.getOfferPresentationDate(),
              isOfferAvailable,
              !didDismissUrgencyMessage else {
            return false
        }

        let now = dateProvider()
        let offerEndDate = presentationDate.addingTimeInterval(Constants.offerAvailabilityPeriod)
        let startOfUrgencyMessaging = calendar.startOfDay(for: offerEndDate.addingTimeInterval(.days(-2)))
        // Show urgency message 2 days before the offer end
        return now >= startOfUrgencyMessaging
    }

    public var shouldShowLaunchMessage: Bool {
        guard isFeatureEnabled,
              winbackOfferStore.getOfferPresentationDate() == nil,
              subscriptionActivity == .inactive,
              let churnDate = winbackOfferStore.getChurnDate(),
              !winbackOfferStore.hasRedeemedOffer() else {
            return false
        }

        let eligibilityDate = churnDate.addingTimeInterval(timeBeforeOfferAvailability)
        return dateProvider() >= eligibilityDate
    }

    public var isOfferAvailable: Bool {
        guard isFeatureEnabled, subscriptionActivity == .inactive else {
            return false
        }
        return isOfferWindowOpen
    }

    /// Whether the offer was presented, not redeemed, and its window hasn't ended. Ignores the subscription and the feature flag.
    private var isOfferWindowOpen: Bool {
        // Check if already redeemed
        guard !winbackOfferStore.hasRedeemedOffer() else {
            return false
        }

        guard let presentationDate = winbackOfferStore.getOfferPresentationDate() else {
            return false

        }

        // Offer window is active, check if within 5-day window
        let now = dateProvider()
        return now.timeIntervalSince(presentationDate) <= Constants.offerAvailabilityPeriod
    }

    public var didDismissUrgencyMessage: Bool {
        get { winbackOfferStore.didDismissUrgencyMessage }
        set { winbackOfferStore.didDismissUrgencyMessage = newValue }
    }

    private var isFeatureEnabled: Bool {
        winbackOfferFeatureFlagProvider.isWinBackOfferFeatureEnabled
    }

    private func observeFeatureFlagUpdates() {
        featureFlagObservation = winbackOfferFeatureFlagProvider.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.handleFeatureFlagUpdate()
            }
    }

    /// Once the feature flag is on, starts the subscription check if it hasn't run yet and records the churn read while it was off.
    private func handleFeatureFlagUpdate() {
        defer { offerStateSubject.send() }
        guard isFeatureEnabled else { return }
        checkSubscriptionIfNeeded()
        if let subscription = subscriptionAwaitingChurnCheck {
            subscriptionAwaitingChurnCheck = nil
            storeChurnDateIfNeeded(subscription: subscription)
        }
    }

    public func setLaunchMessagePresented(_ newValue: Bool) {
        if newValue && winbackOfferStore.getOfferPresentationDate() == nil {
            // Record presentation timestamp
            winbackOfferStore.storeOfferPresentationDate(dateProvider())
        } else if !newValue {
            // Clear presentation
            winbackOfferStore.storeOfferPresentationDate(nil)
        }
    }

    public func setOfferRedeemed(_ newValue: Bool) {
        winbackOfferStore.setHasRedeemedOffer(newValue)
    }

    private func offerStartDate(churnDate: Date) -> Date {
        return churnDate.addingTimeInterval(timeBeforeOfferAvailability)
    }

    private func isLastDayOfOffer(startDate: Date) -> Bool {
        let now = dateProvider()
        return now.timeIntervalSince(startDate) >= Constants.offerAvailabilityPeriod - 1 * TimeInterval.day
    }

    /// Reads the current subscription, the first time the feature flag is on and again after a check that couldn't tell.
    private func checkSubscriptionIfNeeded() {
        guard !hasRequestedSubscriptionCheck else { return }
        hasRequestedSubscriptionCheck = true
        let generation = subscriptionActivityGeneration

        Task { @MainActor [weak self, subscriptionManager] in
            let result: Result<DuckDuckGoSubscription?, Error>
            do {
                result = .success(try await subscriptionManager.getSubscription())
            } catch {
                result = .failure(error)
            }
            guard let self, generation == subscriptionActivityGeneration else { return }

            switch result {
            case .success(let currentSubscription?):
                subscriptionActivity = currentSubscription.status.isActive ? .active : .inactive
                recordChurnWhenFlagIsOn(subscription: currentSubscription)
            case .success(nil), .failure(SubscriptionTokenError.noTokenAvailable):
                subscriptionActivity = .inactive
                subscriptionAwaitingChurnCheck = nil
            case .failure:
                // Unknown until the next check or update.
                hasRequestedSubscriptionCheck = false
            }
        }
    }

    private func observeSubscriptionDidChange() {
        subscriptionObservation = subscriptionManager.observeSubscriptionUpdates { [weak self] update in
            guard let self else { return }
            switch update.event {
            case .subscriptionChanged(let subscription):
                handleSubscriptionChange(subscription)
            case .authenticationChanged where update.isAuthenticated:
                // A different account may have signed in: unknown until the subscription is read again.
                subscriptionActivityGeneration += 1
                subscriptionActivity = .unknown
                subscriptionAwaitingChurnCheck = nil
                hasRequestedSubscriptionCheck = false
                if isFeatureEnabled {
                    checkSubscriptionIfNeeded()
                }
            case .authenticationChanged:
                subscriptionActivityGeneration += 1
                subscriptionActivity = .inactive
                subscriptionAwaitingChurnCheck = nil
            default:
                break
            }
        }
    }

    private func handleSubscriptionChange(_ subscription: DuckDuckGoSubscription?) {
        subscriptionActivityGeneration += 1

        // A nil subscription means it was cleared (no subscription on backend)
        guard let newSubscription = subscription else {
            subscriptionActivity = .inactive
            subscriptionAwaitingChurnCheck = nil
            return
        }

        let wasActive = subscriptionActivity == .active
        let isNowActive = newSubscription.status.isActive

        switch (wasActive, isNowActive) {
        case (false, true) where isFeatureEnabled && isOfferWindowOpen:
            // User subscribed during the win-back offer
            completeOfferRedemption()
        case (false, true):
            // User subscribed regardless of the win-back offer
            winbackOfferStore.storeOfferPresentationDate(nil)
            winbackOfferStore.didDismissUrgencyMessage = false
        default:
            break
        }

        subscriptionActivity = isNowActive ? .active : .inactive
        recordChurnWhenFlagIsOn(subscription: newSubscription)
    }

    /// Records the churn of `subscription` now when the feature flag is on, otherwise the next time the flag is read as on.
    private func recordChurnWhenFlagIsOn(subscription: DuckDuckGoSubscription) {
        if isFeatureEnabled {
            subscriptionAwaitingChurnCheck = nil
            storeChurnDateIfNeeded(subscription: subscription)
        } else {
            subscriptionAwaitingChurnCheck = subscription
        }
    }

    private func storeChurnDateIfNeeded(subscription: DuckDuckGoSubscription) {
        guard subscription.status == .expired else {
            return
        }

        let expiryDate = subscription.expiresOrRenewsAt

        guard let lastStoredChurnDate = winbackOfferStore.getChurnDate() else {
            // No stored churn date, mark churn.
            resetOffer(using: expiryDate)
            return
        }

        let now = dateProvider()
        let timeSinceLastChurn = now.timeIntervalSince(lastStoredChurnDate)
        let cooldownHasPassed = timeSinceLastChurn > Constants.cooldownPeriod

        if cooldownHasPassed {
            // Cooldown period has passed, mark churn.
            resetOffer(using: expiryDate)
            return
        }

        // Mark new churn date if previous offer was redeemed.
        if winbackOfferStore.hasRedeemedOffer() {
            winbackOfferStore.storeChurnDate(expiryDate)
        }
    }

    private func completeOfferRedemption() {
        setOfferRedeemed(true)
        winbackOfferStore.storeOfferPresentationDate(nil)
        didDismissUrgencyMessage = false
    }

    private func resetOffer(using churnDate: Date) {
        winbackOfferStore.storeChurnDate(churnDate)
        winbackOfferStore.setHasRedeemedOffer(false)
        winbackOfferStore.storeOfferPresentationDate(nil)
        didDismissUrgencyMessage = false
    }
}

// MARK: - Helpers

extension DuckDuckGoSubscription.Status {
    var isActive: Bool {
        switch self {
        case .autoRenewable, .gracePeriod, .notAutoRenewable:
            return true
        default:
            return false
        }
    }
}
