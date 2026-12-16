//
//  VPNUpsellVisibilityManager.swift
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

import BrowserServicesKit
import Combine
import Common
import FoundationExtensions
import Foundation
import Subscription
import VPN

extension VPNUpsellVisibilityManager {
    enum Constants {
        static let defaultBrowserPollingCount = 60
        static let defaultBrowserPollingInterval = 1.0
        static let timeIntervalBeforeShowingUpsell = 600.0
    }
}

extension VPNUpsellVisibilityManager {
    enum State: Equatable {
        case uninitialized // Initial state, before setup is called
        case notEligible // User is not new, is subscribed, or can't purchase
        case waitingForConditions // 1st launch: waiting for the user to finish contextual onboarding and set default browser
        case waitingForTimer // 1st launch: waiting for the timer to complete after meeting conditions
        case eligible // User is eligible for the upsell; the Promo Queue decides when to show it
    }
}

/// Manages whether the user is eligible for VPN upsell messaging based on the onboarding flow.
/// Presentation is owned by the VPN upsell promo delegates and the Promo Queue.
///
final class VPNUpsellVisibilityManager: ObservableObject {
    // MARK: - Output
    @Published private(set) var state: State = .uninitialized

    // MARK: - Dependencies
    private let isNewUser: Bool
    private let subscriptionManager: any SubscriptionStatusProviding & SubscriptionPurchasing
    private let defaultBrowserProvider: DefaultBrowserProvider
    private let contextualOnboardingPublisher: AnyPublisher<Bool, Never>
    private let timerDuration: TimeInterval
    private let notificationCenter: NotificationCenter

    // MARK: - State
    private let isDefaultBrowserSubject = PassthroughSubject<Bool, Never>()
    private var cancellables = Set<AnyCancellable>()
    private var defaultBrowserPollingTimer: Timer?
    private var timer: Timer?
    private var defaultBrowserPollingCount = 0
    private var canPurchase = false

    init(isNewUser: Bool,
         subscriptionManager: any SubscriptionStatusProviding & SubscriptionPurchasing,
         defaultBrowserProvider: DefaultBrowserProvider,
         contextualOnboardingPublisher: AnyPublisher<Bool, Never>,
         timerDuration: TimeInterval = Constants.timeIntervalBeforeShowingUpsell,
         notificationCenter: NotificationCenter = .default) {
        self.isNewUser = isNewUser
        self.subscriptionManager = subscriptionManager
        self.defaultBrowserProvider = defaultBrowserProvider
        self.contextualOnboardingPublisher = contextualOnboardingPublisher
        self.timerDuration = timerDuration
        self.notificationCenter = notificationCenter
    }

    public func setup(isFirstLaunch: Bool, isOnboardingFinished: Bool) {
        guard state == .uninitialized else {
            return
        }

        updateState(.notEligible)

        guard isUserEligible else {
            return
        }

        checkPurchaseEligibility(isFirstLaunch: isFirstLaunch, isOnboardingFinished: isOnboardingFinished)
    }

    private func handleCanPurchase(_ canPurchase: Bool, isFirstLaunch: Bool, isOnboardingFinished: Bool) {
        self.canPurchase = canPurchase

        guard canPurchase else {
            updateState(.notEligible)
            return
        }

        start(isFirstLaunch: isFirstLaunch, isOnboardingFinished: isOnboardingFinished)
    }

    private func start(isFirstLaunch: Bool, isOnboardingFinished: Bool) {
        guard state == .notEligible else {
            return
        }

        if isFirstLaunch {
            monitorFirstLaunchConditions()
        } else if !isOnboardingFinished {
            monitorOnboardingOnly()
        } else {
            updateState(.eligible)
        }
        monitorSubscriptionChanges()
    }

    // MARK: - Eligibility

    private var isUserEligible: Bool {
        isNewUser && !subscriptionManager.isUserAuthenticated
    }

    private func checkPurchaseEligibility(isFirstLaunch: Bool, isOnboardingFinished: Bool) {
        switch subscriptionManager.currentEnvironment.purchasePlatform {
        case .appStore:
            // Seed synchronously so returning users are eligible before PromoService restores visible promos
            // at launch. Otherwise the promo is hidden and its timeout restarts on every launch.
            subscriptionManager.hasAppStoreProductsAvailablePublisher
                .prepend(subscriptionManager.hasAppStoreProductsAvailable)
                .removeDuplicates()
                .sink { [weak self] canPurchase in
                    self?.handleCanPurchase(canPurchase, isFirstLaunch: isFirstLaunch, isOnboardingFinished: isOnboardingFinished)
                }
                .store(in: &cancellables)
        case .stripe:
            handleCanPurchase(true, isFirstLaunch: isFirstLaunch, isOnboardingFinished: isOnboardingFinished)
        }
    }

    // MARK: - Monitoring Setup

    private func monitorFirstLaunchConditions() {
        guard state == .notEligible else {
            return
        }

        let isDefaultBrowser = isDefaultBrowserSubject
            .dropFirst()

        Publishers.CombineLatest(
            contextualOnboardingPublisher,
            isDefaultBrowser
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] onboardingDone, isDefault in
            guard let self, onboardingDone, isDefault else {
                return
            }

            self.startTimerIfNeeded()
        }
        .store(in: &cancellables)

        updateState(.waitingForConditions)
        monitorDefaultBrowserChanges()
    }

    private func monitorOnboardingOnly() {
        updateState(.waitingForConditions)

        contextualOnboardingPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] onboardingDone in
                guard let self, onboardingDone else {
                    return
                }

                self.updateState(.eligible)
            }
            .store(in: &cancellables)
    }

    private func monitorSubscriptionChanges() {
        notificationCenter
            .publisher(for: .entitlementsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleSubscriptionChange()
            }
            .store(in: &cancellables)
    }

    // MARK: - Event Handling

    private func startTimerIfNeeded() {
        guard state == .waitingForConditions else {
            return
        }

        resetDefaultBrowserPolling()

        timer = Timer.scheduledTimer(withTimeInterval: timerDuration, repeats: false) { [weak self] _ in
            self?.handleTimerCompletion()
        }

        updateState(.waitingForTimer)
    }

    private func handleTimerCompletion() {
        guard state == .waitingForTimer else {
            return
        }

        updateState(.eligible)
    }

    private func handleSubscriptionChange() {
        if case .waitingForTimer = state {
            timer?.invalidate()
            timer = nil
        }

        updateState(.notEligible)
    }

    // MARK: - Default Browser Polling

    private func monitorDefaultBrowserChanges() {
        guard state == .waitingForConditions else {
            return
        }
        notificationCenter.publisher(for: .defaultBrowserPromptPresented)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.defaultBrowserPromptPresented()
            }
            .store(in: &cancellables)
    }

    private func defaultBrowserPromptPresented() {
        guard state == .waitingForConditions else {
            return
        }
        // Poll the default browser status for 60 seconds after the default browser prompt has been presented.
        defaultBrowserPollingTimer = Timer.scheduledTimer(withTimeInterval: Constants.defaultBrowserPollingInterval, repeats: true) { [weak self] _ in
            self?.handleDefaultBrowserPolling()
        }
    }

    private func handleDefaultBrowserPolling() {
        guard state == .waitingForConditions else {
            return
        }

        guard defaultBrowserPollingCount < Constants.defaultBrowserPollingCount else {
            resetDefaultBrowserPolling()
            return
        }

        defaultBrowserPollingCount += 1
        isDefaultBrowserSubject.send(defaultBrowserProvider.isDefault)
    }

    private func resetDefaultBrowserPolling() {
        defaultBrowserPollingTimer?.invalidate()
        defaultBrowserPollingTimer = nil
        defaultBrowserPollingCount = 0
    }

    // MARK: - Eligibility State

    private func updateState(_ newState: State) {
        guard newState == .eligible else {
            state = newState
            return
        }

        // Listeners started under an earlier can-purchase value can outlive it, so re-check here.
        guard isUserEligible, canPurchase else {
            state = .notEligible
            return
        }

        let previousState = state
        state = newState

        if previousState != .eligible {
            notificationCenter.post(name: .vpnUpsellBecameEligible, object: nil)
        }
    }

    deinit {
        timer?.invalidate()
        defaultBrowserPollingTimer?.invalidate()
    }
}
