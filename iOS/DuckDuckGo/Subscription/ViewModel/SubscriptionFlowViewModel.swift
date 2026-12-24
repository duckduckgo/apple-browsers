//
//  SubscriptionFlowViewModel.swift
//  DuckDuckGo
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

import UIKit
import Foundation
import UserScript
import Combine
import AppTelemetry
import BrowserServicesKit
@preconcurrency import Subscription
import PrivacyConfig
import DataBrokerProtection_iOS
import PixelKit
import WideEvent
import FeatureFlags_iOS
import Persistence

enum SubscriptionFlowType {
    case firstPurchase
    case planUpdate
    case cancellation

    var navigationTitle: String {
        switch self {
        case .firstPurchase: return UserText.subscriptionTitle
        case .planUpdate: return UserText.subscriptionPlansTitle
        case .cancellation: return UserText.subscriptionCancelSubscription
        }
    }

    var showsDaxLogo: Bool {
        self == .firstPurchase
    }

    var reportsHTTPErrors: Bool {
        self == .cancellation
    }

    var impressionPixel: Pixel.Event? {
        switch self {
        case .firstPurchase: return .subscriptionOfferScreenImpression
        case .planUpdate, .cancellation: return nil
        }
    }
}

/// What happened in a subscription flow, for the code that opened it to report.
enum SubscriptionFlowEvent: Equatable {
    /// The purchase failed, for reasons other than the user cancelling it.
    case purchaseFailed
    /// The App Store found a subscription the user already has, so the flow shows "Subscription Found".
    case subscriptionFound
    /// The user tapped Restore on "Subscription Found".
    case subscriptionFoundRestoreTapped
    /// The user tapped Cancel on "Subscription Found".
    case subscriptionFoundCancelled
    /// "Subscription Found" → Restore succeeded.
    case subscriptionRestored
}

final class SubscriptionFlowViewModel: ObservableObject {
    
    let userScript: SubscriptionPagesUserScript
    let userScriptsDependencies: DefaultScriptSourceProvider.Dependencies
    let subFeature: any SubscriptionPagesUseSubscriptionFeature
    var webViewModel: AsyncHeadlessWebViewViewModel
    let subscriptionManager: any SubscriptionManager
    weak var dataBrokerProtectionViewControllerProvider: DBPIOSInterface.DataBrokerProtectionViewControllerProvider?
    let initialURL: URL
    let flowType: SubscriptionFlowType
    var navigationErrorPublisher: Published<Error?>.Publisher { webViewModel.$navigationError }

    private let urlOpener: URLOpener
    private let featureFlagger: FeatureFlagger
    private let wideEvent: WideEventManaging
    private var cancellables = Set<AnyCancellable>()
    private var canGoBackCancellable: AnyCancellable?
    private var urlCancellable: AnyCancellable?
    private var transactionStatusTimer: Timer?
    
    enum Constants {
        static let navigationBarHideThreshold = 80.0
    }
    
    enum SelectedFeature {
        case netP, dbp, itr, none
    }
        
    struct State {
        var hasActiveSubscription = false
        var transactionStatus: SubscriptionTransactionStatus = .idle
        var userTappedRestoreButton = false
        var shouldActivateSubscription = false
        var canNavigateBack: Bool = false
        var transactionError: SubscriptionPurchaseError?
        var shouldHideBackButton = false
        var selectedFeature: SelectedFeature = .none
        var viewTitle: String = UserText.subscriptionTitle
        var shouldGoBackToSettings: Bool = false
        var shouldPresentOnboarding: Bool = false
        var notificationsDeniedDialogDays: Int?
    }
    
    // Read only View State - Should only be modified from the VM
    @Published private(set) var state = State()

    var isPIREnabled: Bool {
        featureFlagger.isFeatureOn(.personalInformationRemoval)
    }

    // MARK: - Notifications Denied Dialog

    private var notificationsDeniedDialogContinuation: CheckedContinuation<NotificationsDeniedDialogAction, Never>?
    private var didBecomeActiveCancellable: AnyCancellable?

    // MARK: - Post-checkout onboarding

    /// `nil` unless this flow came from the `.subscribe` flow
    private let onboardingKeyValueStore: ThrowingKeyValueStoring?

    private let meetsPIRLocaleRequirement: () -> Bool

    /// `nil` unless this flow came from the `.subscribe` flow; falls back to `SubscriptionOnboardingDuckAIChatLauncher`.
    private let onRequestDuckAIChatHandler: ((String?) -> Bool)?
    /// Called with what happens in this flow. The restore keeps running, and still reports, if the flow is closed meanwhile.
    private let onFlowEvent: ((SubscriptionFlowEvent) -> Void)?

    private var didHandOffToDuckAI = false

    var onRequestDuckAIChat: ((String?) -> Bool)? {
        onRequestDuckAIChatHandler.map { handler in
            { [weak self] (modelID: String?) -> Bool in
                let didHandOff = handler(modelID)
                self?.didHandOffToDuckAI = didHandOff
                return didHandOff
            }
        }
    }

    var isPIRAvailable: Bool {
        PIRAvailability.isAvailable(isPIREnabled: isPIREnabled,
                                    meetsLocaleRequirement: meetsPIRLocaleRequirement(),
                                    provider: dataBrokerProtectionViewControllerProvider)
    }

    /// Latched once the flow is actually presented, so a defensive re-invocation of `onPurchaseCompleted` cannot re-offer it.
    private var didRequestOnboarding = false

    /// `nil` unless this flow came from the `.subscribe` flow.
    var onboardingPersistor: SubscriptionOnboardingProgressPersisting? {
        guard let onboardingKeyValueStore else { return nil }
        return SubscriptionOnboardingProgressPersistor(keyValueStore: onboardingKeyValueStore)
    }

    var onboardingExperimentMetricStore: SubscriptionOnboardingExperimentMetricStoring? {
        guard let onboardingKeyValueStore else { return nil }
        return SubscriptionOnboardingExperimentMetricStore(keyValueStore: onboardingKeyValueStore)
    }

    /// Shared by enrollment and presentation: only first purchases from a flow with an onboarding store qualify.
    private static func isOnboardingEligible(flowType: SubscriptionFlowType, hasOnboardingStore: Bool) -> Bool {
        flowType == .firstPurchase && hasOnboardingStore
    }

    /// Before purchase confirmation: enrolls in the free-trials or paid-subs experiment, so the confirm request carries the cohort.
    /// On fresh enrollment, also clears the duckAiPaidUsed sent flag.
    static func enrollInOnboardingExperimentIfNeeded(flowType: SubscriptionFlowType,
                                                     hasOnboardingStore: Bool,
                                                     experimentMetricStore: SubscriptionOnboardingExperimentMetricStoring?,
                                                     isFreeTrial: Bool,
                                                     featureFlagger: FeatureFlagger,
                                                     locale: Locale = .current) {
        guard isOnboardingEligible(flowType: flowType, hasOnboardingStore: hasOnboardingStore) else { return }
        let (_, isFreshlyEnrolled) = SubscriptionOnboardingExperiment.resolveCohort(using: featureFlagger, isOnFreeTrial: isFreeTrial, locale: locale)
        if isFreshlyEnrolled {
            experimentMetricStore?.resetDuckAIPaidUsedSent()
        }
        SubscriptionOnboardingExperiment.fireAIFeatureDisabledMetricIfNeeded(isFreshlyEnrolled: isFreshlyEnrolled)
    }

    /// After purchase confirmation: decides whether to present onboarding, from the cohort assigned before confirmation.
    static func shouldRequestOnboarding(flowType: SubscriptionFlowType,
                                        hasOnboardingStore: Bool,
                                        didAlreadyRequest: Bool,
                                        isFeatureEnabled: () async -> Bool) async -> Bool {
        guard !didAlreadyRequest, isOnboardingEligible(flowType: flowType, hasOnboardingStore: hasOnboardingStore) else { return false }
        return await isFeatureEnabled()
    }

    /// Reports whether onboarding should be presented, from the cohort assigned before purchase confirmation.
    /// Never enrolls the device itself.
    static func isOnboardingFeatureEnabled(featureFlagger: FeatureFlagger) -> Bool {
        SubscriptionOnboardingExperiment.isEnrolledInTreatment(using: featureFlagger)
    }

    /// Called when the App Store purchase itself completes
    @MainActor
    private func requestOnboardingIfNeeded() async {
        let shouldRequest = await Self.shouldRequestOnboarding(
            flowType: flowType,
            hasOnboardingStore: onboardingKeyValueStore != nil,
            didAlreadyRequest: didRequestOnboarding) {
                Self.isOnboardingFeatureEnabled(featureFlagger: self.featureFlagger)
            }
        guard shouldRequest else { return }
        state.shouldPresentOnboarding = true
    }

    /// Called once the onboarding sheet has actually appeared.
    @MainActor
    func didPresentOnboarding() {
        state.shouldPresentOnboarding = false
        didRequestOnboarding = true
    }

    /// Whether this screen should also dismiss now — false if onboarding handed off to Duck.ai chat.
    @MainActor
    func onboardingFinished() -> Bool {
        guard !didHandOffToDuckAI else {
            didHandOffToDuckAI = false
            return false
        }
        return true
    }

    /// Returns the subscription URL type based on the current flow type
    private var currentSubscriptionURL: SubscriptionURL {
        switch flowType {
        case .firstPurchase:
            return .purchase
        case .planUpdate:
            return .plans
        case .cancellation:
            return .cancellationFlow
        }
    }

    private let webViewSettings: AsyncHeadlessWebViewSettings
    private let pixelFiring: PixelFiring?

    init(initialURL: URL,
         flowType: SubscriptionFlowType,
         isInternalUser: Bool = false,
         userScript: SubscriptionPagesUserScript,
         userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
         subFeature: any SubscriptionPagesUseSubscriptionFeature,
         subscriptionManager: SubscriptionManager,
         selectedFeature: SettingsViewModel.SettingsDeepLinkSection? = nil,
         urlOpener: URLOpener = UIApplication.shared,
         featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
         wideEvent: WideEventManaging = AppDependencyProvider.shared.wideEvent,
         dataBrokerProtectionViewControllerProvider: DBPIOSInterface.DataBrokerProtectionViewControllerProvider?,
         onboardingKeyValueStore: ThrowingKeyValueStoring?,
         meetsPIRLocaleRequirement: @escaping () -> Bool,
         onFlowEvent: ((SubscriptionFlowEvent) -> Void)?,
         onRequestDuckAIChat: ((String?) -> Bool)? = nil,
         pixelFiring: PixelFiring? = PixelKit.shared) {
        self.initialURL = initialURL
        self.flowType = flowType
        self.userScript = userScript
        self.userScriptsDependencies = userScriptsDependencies
        self.subFeature = subFeature
        self.subscriptionManager = subscriptionManager
        self.urlOpener = urlOpener
        self.featureFlagger = featureFlagger
        self.wideEvent = wideEvent
        self.dataBrokerProtectionViewControllerProvider = dataBrokerProtectionViewControllerProvider
        self.onboardingKeyValueStore = onboardingKeyValueStore
        self.meetsPIRLocaleRequirement = meetsPIRLocaleRequirement
        self.onRequestDuckAIChatHandler = onRequestDuckAIChat
        self.onFlowEvent = onFlowEvent
        self.pixelFiring = pixelFiring
        let additionalAllowedDomains = SubscriptionWebViewAllowedDomainsProvider(
            privacyConfigurationManager: userScriptsDependencies.privacyConfigurationManager
        ).additionalAllowedDomains
        let allowedDomains = AsyncHeadlessWebViewSettings.makeAllowedDomains(baseURL: subscriptionManager.url(for: .baseURL),
                                                                             isInternalUser: isInternalUser,
                                                                             additionalDomains: additionalAllowedDomains)

        self.webViewSettings = AsyncHeadlessWebViewSettings(bounces: false,
                                                            allowedDomains: allowedDomains,
                                                            reportsHTTPErrors: flowType.reportsHTTPErrors,
                                                            userScriptsDependencies: nil,
                                                            featureFlagger: featureFlagger)

        self.webViewModel = AsyncHeadlessWebViewViewModel(userScript: userScript,
                                                          subFeature: subFeature,
                                                          settings: webViewSettings)

        self.state.viewTitle = flowType.navigationTitle
    }

    // Observe transaction status
    func setupTransactionObserver() async {
        
        subFeature.transactionStatusPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let strongSelf = self else { return }
                Task {
                    await strongSelf.setTransactionStatus(status)
                }
            }
            .store(in: &cancellables)
        
        
        subFeature.onBackToSettings = { [weak self] in
            DispatchQueue.main.async {
                self?.state.shouldGoBackToSettings = true
            }
        }

        subFeature.onActivateSubscription = { [weak self] in
            DispatchQueue.main.async {
                self?.state.shouldActivateSubscription = true
                self?.setTransactionStatus(.idle)
            }
        }

        subFeature.onAppStoreTransactionCompleted = { [weak self] isFreeTrial in
            guard let self else { return }
            Self.enrollInOnboardingExperimentIfNeeded(flowType: self.flowType,
                                                      hasOnboardingStore: self.onboardingKeyValueStore != nil,
                                                      experimentMetricStore: self.onboardingExperimentMetricStore,
                                                      isFreeTrial: isFreeTrial,
                                                      featureFlagger: self.featureFlagger)
        }

        subFeature.onPurchaseCompleted = { [weak self] in
            guard let strongSelf = self else { return }
            Task { await strongSelf.requestOnboardingIfNeeded() }
        }

         subFeature.onFeatureSelected = { [weak self] feature in
             DispatchQueue.main.async {
                 guard let self else { return }
                 switch feature {
                 case .networkProtection:
                     PixelKit.fire(Pixel.Event.subscriptionWelcomeVPN, frequency: .uniqueByName)
                     self.state.selectedFeature = .netP
                 case .dataBrokerProtection:
                     PixelKit.fire(Pixel.Event.subscriptionWelcomePersonalInformationRemoval, frequency: .uniqueByName)
                     self.state.selectedFeature = .dbp
                 case .identityTheftRestoration, .identityTheftRestorationGlobal:
                     PixelKit.fire(Pixel.Event.subscriptionWelcomeIdentityRestoration, frequency: .uniqueByName)
                     self.state.selectedFeature = .itr
                 case .paidAIChat:
                     PixelKit.fire(Pixel.Event.subscriptionWelcomeAIChat, frequency: .uniqueByName)
                     self.urlOpener.open(AIChatEntryPointSource.paidSettingsDeepLink)
                 case .unknown:
                     break
                 }
             }
         }

        subFeature.transactionErrorPublisher
            .receive(on: DispatchQueue.main)
            .removeDuplicates()
            .sink { [weak self] value in
                guard let strongSelf = self else { return }
                Task { await strongSelf.setTransactionStatus(.idle) }
                if let value {
                    Task { await strongSelf.handleTransactionError(error: value) }
                }
            }
        .store(in: &cancellables)
       
    }

    /// Reports `.purchaseFailed` for the same errors as the purchase failure pixels.
    @MainActor
    private func handleTransactionError(error: UseSubscriptionError) {
        // Reset the transaction Status
        self.setTransactionStatus(.idle)
        
        switch error {
        case .purchaseFailed:
            PixelKit.fire(Pixel.Event.subscriptionPurchaseFailureStoreError,
                          frequency: .legacyDailyAndCount)
            state.transactionError = .purchaseFailed
            onFlowEvent?(.purchaseFailed)
        case .purchasePendingTransaction:
            PixelKit.fire(Pixel.Event.subscriptionPurchaseFailureStoreError,
                          frequency: .legacyDailyAndCount)
            state.transactionError = .purchasePendingTransaction
            onFlowEvent?(.purchaseFailed)
        case .missingEntitlements:
            PixelKit.fire(Pixel.Event.subscriptionPurchaseFailureBackendError,
                          frequency: .legacyDailyAndCount)
            state.transactionError = .missingEntitlements
            onFlowEvent?(.purchaseFailed)
        case .failedToGetSubscriptionOptions:
            state.transactionError = .failedToGetSubscriptionOptions
        case .failedToSetSubscription:
            state.transactionError = .failedToSetSubscription
        case .cancelledByUser:
            state.transactionError = .cancelledByUser
        case .accountCreationFailed:
            PixelKit.fire(Pixel.Event.subscriptionPurchaseFailureAccountNotCreated,
                          frequency: .legacyDailyAndCount)
            state.transactionError = .generalError
            onFlowEvent?(.purchaseFailed)
        case .activeSubscriptionAlreadyPresent:
            state.transactionError = .hasActiveSubscription
            onFlowEvent?(.subscriptionFound)
        case .restoreFailedDueToNoSubscription:
            // Pixel handled in SubscriptionRestoreViewModel.handleRestoreError(error:)
            state.transactionError = .generalError
        case .restoreFailedDueToExpiredSubscription:
            // Pixel handled in SubscriptionRestoreViewModel.handleRestoreError(error:)
            state.transactionError = .subscriptionExpired
        case .otherRestoreError:
            // Pixel handled in SubscriptionRestoreViewModel.handleRestoreError(error:)
            state.transactionError = .failedToRestorePastPurchase
        case .generalError:
            PixelKit.fire(Pixel.Event.subscriptionPurchaseFailureOther,
                          frequency: .legacyDailyAndCount)
            state.transactionError = .generalError
            onFlowEvent?(.purchaseFailed)
        }
    }
    
    private func setupWebViewObservers() async {
        webViewModel.$navigationError
            .receive(on: DispatchQueue.main)
            .sink { [weak self] error in
                guard let strongSelf = self else { return }
                DispatchQueue.main.async {
                    strongSelf.state.transactionError = error != nil ? .generalError : nil
                    strongSelf.setTransactionStatus(.idle)
                }
                
            }
            .store(in: &cancellables)
        
        canGoBackCancellable = webViewModel.$canGoBack
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let strongSelf = self else { return }
                strongSelf.state.canNavigateBack = false
                guard let currentURL = self?.webViewModel.url else { return }
                if strongSelf.shouldAllowWebViewBackNavigationForURL(currentURL: currentURL) {
                    DispatchQueue.main.async {
                        strongSelf.state.canNavigateBack = value
                    }
                }
            }
        
        urlCancellable = webViewModel.$url
            .receive(on: DispatchQueue.main)
            .sink { [weak self] url in
                guard let strongSelf = self else { return }
                strongSelf.state.canNavigateBack = false
                Task { await strongSelf.setTransactionStatus(.idle) }
                if let url, strongSelf.flowType == .firstPurchase {
                    Task { await strongSelf.subFeature.webViewDidNavigate(to: url) }
                }

                if strongSelf.flowType == .firstPurchase && strongSelf.isCurrentURLMatchingPostPurchaseAddEmailFlow() {
                    strongSelf.state.viewTitle = UserText.subscriptionRestoreAddEmailTitle
                } else {
                    strongSelf.state.viewTitle = strongSelf.flowType.navigationTitle
                }
            }
    }

    private func shouldAllowWebViewBackNavigationForURL(currentURL: URL) -> Bool {
        return !currentURL.shouldPreventBackNavigation &&
        // A performance-optimized paywall such as `/subscriptions/new/mobile/vpn` does not match
        // `.purchase` (`/subscriptions`), so treat the URL that started the flow as an additional navigation root.
        !isCurrentURL(matching: initialURL) &&
        !isCurrentURL(matching: .purchase) &&
        !isCurrentURL(matching: .plans) &&
        !isCurrentURL(matching: .welcome) &&
        !isCurrentURL(matching: .activationFlowSuccess) &&
        !isCurrentURL(matching: subscriptionManager.url(for: .addEmailSuccess))
    }

    private func isCurrentURLMatchingPostPurchaseAddEmailFlow() -> Bool {
        let addEmailURL = subscriptionManager.url(for: .addEmail)
        let addEmailSuccessURL = subscriptionManager.url(for: .addEmailSuccess)
        return isCurrentURL(matching: addEmailURL) || isCurrentURL(matching: addEmailSuccessURL)
    }

    private func isCurrentURL(matching subscriptionURL: SubscriptionURL) -> Bool {
        let urlToCheck = subscriptionManager.url(for: subscriptionURL)
        return isCurrentURL(matching: urlToCheck)
    }

    private func isCurrentURL(matching url: URL) -> Bool {
        guard let currentURL = webViewModel.url else { return false }
        return currentURL.forComparison() == url.forComparison()
    }

    private func cleanUp() {
        transactionStatusTimer?.invalidate()
        canGoBackCancellable?.cancel()
        urlCancellable?.cancel()
        cancellables.removeAll()
        notificationsDeniedDialogContinuation?.resume(returning: .notNow)
        notificationsDeniedDialogContinuation = nil
    }

    @MainActor
    func resetState() {
        self.setTransactionStatus(.idle)
        self.state = State()
    }
    
    deinit {
        Task { [subFeature] in await subFeature.cancelUnpaidStripePurchaseWideEvent() }
        cleanUp()
        transactionStatusTimer = nil
        canGoBackCancellable = nil
        urlCancellable = nil
    }
    
    @MainActor
    private func setTransactionStatus(_ status: SubscriptionTransactionStatus) {
        self.state.transactionStatus = status
        
        // Invalidate existing timer if any
        transactionStatusTimer?.invalidate()
        
        if status != .idle {
            // Schedule a new timer
            transactionStatusTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
                guard let strongSelf = self else { return }
                strongSelf.transactionStatusTimer?.invalidate()
                strongSelf.transactionStatusTimer = nil
            }
        }
    }
        
    @MainActor
    private func backButtonEnabled(_ enabled: Bool) {
        state.canNavigateBack = enabled
    }

    // MARK: -
    
    func onAppear() {
        self.state.selectedFeature = .none
        self.state.shouldGoBackToSettings = false
        subFeature.onShowNotificationsDeniedDialog = { [weak self] daysBeforeTrialCancel in
            await self?.showNotificationsDeniedDialog(daysBeforeTrialCancel: daysBeforeTrialCancel) ?? .notNow
        }
    }
    
    func onFirstAppear() async {
        DispatchQueue.main.async {
            self.resetState()
        }

        let isInitialPurchaseOfferScreen = flowType.impressionPixel != nil
            && initialURL.forComparison() != subscriptionManager.url(for: .welcome).forComparison()

        if webViewModel.url != subscriptionManager.url(for: currentSubscriptionURL).forComparison() {
            // Only enroll users into experiment for initial purchase offer.
            let urlToLoad = isInitialPurchaseOfferScreen
                ? MonthlyFreeTrialExperiment.appendingCohortParameter(
                    to: initialURL,
                    resolvedBy: featureFlagger,
                    isEligibleForFreeTrial: subscriptionManager.isUserEligibleForFreeTrial()
                  )
                : initialURL
            self.webViewModel.navigationCoordinator.navigateTo(url: urlToLoad)
        }
        await self.setupTransactionObserver()
        await self.setupWebViewObservers()
        if isInitialPurchaseOfferScreen, let pixel = flowType.impressionPixel {
            let origin = URLComponents(url: initialURL, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == AttributionParameter.origin })?
                .value
            PixelKit.fire(pixel,
                          options: .parameters(origin.map { [AttributionParameter.origin: $0] } ?? [:]))
        }
    }

    /// Restore on "Subscription Found".
    @MainActor
    func restoreAppstoreTransaction() {
        onFlowEvent?(.subscriptionFoundRestoreTapped)
        let data = SubscriptionRestoreWideEventData(
            restorePlatform: .purchaseBackgroundTask,
            funnelName: SubscriptionRestoreFunnelOrigin.prePurchaseCheck.rawValue
        )
        
        clearTransactionError()
        
        Task {
            data.appleAccountRestoreDuration = WideEvent.MeasuredInterval.startingNow()
            wideEvent.startFlow(data)
            
            do {
                try await subFeature.restoreAccountFromAppStorePurchase(wideEventData: data)
                
                data.appleAccountRestoreDuration?.complete()
                wideEvent.completeFlow(data, status: .success, onComplete: { _, _ in })
                onFlowEvent?(.subscriptionRestored)
                
                backButtonEnabled(false)
                await webViewModel.navigationCoordinator.reload()
                backButtonEnabled(true)
            } catch let error {
                if let specificError = error as? UseSubscriptionError {
                    data.errorData = .init(error: specificError)
                    handleTransactionError(error: specificError)
                } else {
                    data.errorData = .init(error: error)
                }
                
                data.appleAccountRestoreDuration?.complete()
                wideEvent.completeFlow(data, status: .failure, onComplete: { _, _ in })
            }
        }
    }
    
    @MainActor
    func navigateBack() async {
        await webViewModel.navigationCoordinator.goBack()
    }
    
    @MainActor
    func clearTransactionError() {
        state.transactionError = nil
    }

    /// Cancel on "Subscription Found".
    @MainActor
    func subscriptionFoundCancelled() {
        onFlowEvent?(.subscriptionFoundCancelled)
    }
    
}

// MARK: - Notifications Denied Dialog

@MainActor
extension SubscriptionFlowViewModel {

    func notificationsDeniedDialogDidSelect(_ action: NotificationsDeniedDialogAction) {
        switch action {
        case .notNow: pixelFiring?.fire(SubscriptionPixel.subscriptionNotificationsDeniedDialogNotNowClick)
        case .openSettings: pixelFiring?.fire(SubscriptionPixel.subscriptionNotificationsDeniedDialogOpenSettingsClick)
        }
        resolveNotificationsDeniedDialog(with: action)

        if action == .openSettings {
            openNotificationSettings()
        }
    }

    func notificationsDeniedDialogFailedToPresent() {
        pixelFiring?.fire(SubscriptionPixel.subscriptionNotificationsDeniedDialogPresentationFailure, frequency: .dailyAndCount)
        resolveNotificationsDeniedDialog(with: .notNow)
    }

    func onDisappear() {
        subFeature.onShowNotificationsDeniedDialog = nil
        resolveNotificationsDeniedDialog(with: .notNow)
    }

    private func resolveNotificationsDeniedDialog(with action: NotificationsDeniedDialogAction) {
        state.notificationsDeniedDialogDays = nil
        notificationsDeniedDialogContinuation?.resume(returning: action)
        notificationsDeniedDialogContinuation = nil
    }

    private func showNotificationsDeniedDialog(daysBeforeTrialCancel: Int) async -> NotificationsDeniedDialogAction {
        notificationsDeniedDialogContinuation?.resume(returning: .notNow)
        return await withCheckedContinuation { continuation in
            notificationsDeniedDialogContinuation = continuation
            state.notificationsDeniedDialogDays = daysBeforeTrialCancel
        }
    }

    private func openNotificationSettings() {
        didBecomeActiveCancellable = NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { await self?.handleReturnFromNotificationSettings() }
            }
        Task { [weak self] in
            if !(await UIApplication.shared.openAppNotificationSettings()) {
                self?.didBecomeActiveCancellable = nil
            }
        }
    }

    private func handleReturnFromNotificationSettings() async {
        guard didBecomeActiveCancellable != nil else { return }
        didBecomeActiveCancellable = nil
        guard let permission = await subFeature.pushNotificationsPermissionChanged(into: webViewModel.navigationCoordinator.webView) else { return }
        pixelFiring?.fire(SubscriptionPixel.subscriptionNotificationsDeniedDialogSettingsReturn(notificationsPermission: permission.rawValue))
    }
}
