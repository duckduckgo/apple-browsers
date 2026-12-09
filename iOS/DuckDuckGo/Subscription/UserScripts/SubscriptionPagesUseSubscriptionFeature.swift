//
//  SubscriptionPagesUseSubscriptionFeature.swift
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

import BrowserServicesKit
import Common
import FoundationExtensions
import Foundation
import WebKit
import UserScript
import Combine
import Subscription
import Core
import os.log
import Networking
import PixelKit
import WideEvent
import PrivacyConfig
import DataBrokerProtectionCore
import DataBrokerProtection_iOS
import UserNotifications

struct SubscriptionPagesUseSubscriptionFeatureConstants {
    static let featureName = "useSubscription"
    static let os = "ios"
    static let empty = ""
    static let token = "token"
}

private struct OriginDomains {
    static let duckduckgo = "duckduckgo.com"
    static let abrown = "abrown.duckduckgo.com"
}

private struct Handlers {
    // Auth V1
    static let getSubscription = "getSubscription"
    static let setSubscription = "setSubscription"
    // Auth V2
    static let setAuthTokens = "setAuthTokens"
    static let getAuthAccessToken = "getAuthAccessToken"
    static let getFeatureConfig = "getFeatureConfig"
    // ---
    static let backToSettings = "backToSettings"
    static let getSubscriptionTierOptions = "getSubscriptionTierOptions"
    static let subscriptionSelected = "subscriptionSelected"
    static let subscriptionChangeSelected = "subscriptionChangeSelected"
    static let activateSubscription = "activateSubscription"
    static let featureSelected = "featureSelected"
    // Cancellation flow
    static let showFeatureInfo = "showFeatureInfo"
    static let requestCancellation = "requestCancellation"
    // Notification permission & scheduling (expiration reminder experiment)
    static let getUserSettings = "getUserSettings"
    static let requestNotificationsPermission = "requestNotificationsPermission"
    static let showNotificationsDeniedDialog = "showNotificationsDeniedDialog"
    // Pixels related events
    static let subscriptionsMonthlyPriceClicked = "subscriptionsMonthlyPriceClicked"
    static let subscriptionsYearlyPriceClicked = "subscriptionsYearlyPriceClicked"
    static let subscriptionsUnknownPriceClicked = "subscriptionsUnknownPriceClicked"
    static let subscriptionsAddEmailSuccess = "subscriptionsAddEmailSuccess"
    static let subscriptionsWelcomeAddEmailClicked = "subscriptionsWelcomeAddEmailClicked"
    static let subscriptionsWelcomeFaqClicked = "subscriptionsWelcomeFaqClicked"
    static let getAccessToken = "getAccessToken"
    static let completeStripePayment = "completeStripePayment"
}

enum UseSubscriptionError: Error {
    case purchaseFailed,
         purchasePendingTransaction,
         missingEntitlements,
         failedToGetSubscriptionOptions,
         failedToSetSubscription,
         cancelledByUser,
         accountCreationFailed,
         activeSubscriptionAlreadyPresent,
         restoreFailedDueToNoSubscription,
         restoreFailedDueToExpiredSubscription,
         otherRestoreError,
         generalError
}

public enum SubscriptionTransactionStatus: String {
    case idle, purchasing, restoring, polling, changingPlan, planChangePolling
}

// https://app.asana.com/0/1205842942115003/1209254337758531/f
public struct GetFeatureConfigurationResponse: Encodable {
    let useUnifiedFeedback: Bool = true
    let useSubscriptionsAuthV2: Bool = true
    let useAlternateStripePaymentFlow: Bool
    let useGetSubscriptionTierOptions: Bool = true
}

public struct AccessTokenValue: Codable {
    let accessToken: String
}

protocol SubscriptionPagesUseSubscriptionFeature: Subfeature, ObservableObject {
    var transactionStatusPublisher: Published<SubscriptionTransactionStatus>.Publisher { get }
    var transactionStatus: SubscriptionTransactionStatus { get }
    var transactionErrorPublisher: Published<UseSubscriptionError?>.Publisher { get }
    var transactionError: UseSubscriptionError? { get }

    var onSetSubscription: (() -> Void)? { get set }
    var onBackToSettings: (() -> Void)? { get set }
    var onFeatureSelected: ((SubscriptionEntitlement) -> Void)? { get set }
    var onActivateSubscription: (() -> Void)? { get set }
    var onPurchaseCompleted: (() -> Void)? { get set }
    /// Called after the App Store transaction succeeds and before the confirm request's experiment attribution is built.
    var onAppStoreTransactionCompleted: ((_ isFreeTrial: Bool) -> Void)? { get set }
    var onShowFeatureInfo: ((SubscriptionEntitlement) -> Void)? { get set }
    var onRequestCancellation: (() -> Void)? { get set }
    var onShowNotificationsDeniedDialog: ((_ daysBeforeCancel: Int) async -> NotificationsDeniedDialogAction)? { get set }

    func with(broker: UserScriptMessageBroker)
    func handler(forMethodNamed methodName: String) -> Subfeature.Handler?

    func subscriptionSelected(params: Any, original: WKScriptMessage) async -> Encodable?
    // Subscription + Auth
    func getSubscription(params: Any, original: WKScriptMessage) async -> Encodable?
    func setSubscription(params: Any, original: WKScriptMessage) async -> Encodable?
    func setAuthTokens(params: Any, original: WKScriptMessage) async throws -> Encodable?
    func getAuthAccessToken(params: Any, original: WKScriptMessage) async throws -> Encodable?
    func getFeatureConfig(params: Any, original: WKScriptMessage) async throws -> Encodable?
    // ---
    func activateSubscription(params: Any, original: WKScriptMessage) async -> Encodable?
    func featureSelected(params: Any, original: WKScriptMessage) async -> Encodable?
    func backToSettings(params: Any, original: WKScriptMessage) async -> Encodable?
    func showFeatureInfo(params: Any, original: WKScriptMessage) async -> Encodable?
    func requestCancellation(params: Any, original: WKScriptMessage) async -> Encodable?
    func getAccessToken(params: Any, original: WKScriptMessage) async throws -> Encodable?

    func subscriptionsMonthlyPriceClicked(params: Any, original: WKScriptMessage) async -> Encodable?
    func subscriptionsYearlyPriceClicked(params: Any, original: WKScriptMessage) async -> Encodable?
    func subscriptionsUnknownPriceClicked(params: Any, original: WKScriptMessage) async -> Encodable?
    func subscriptionsAddEmailSuccess(params: Any, original: WKScriptMessage) async -> Encodable?
    func subscriptionsWelcomeAddEmailClicked(params: Any, original: WKScriptMessage) async -> Encodable?
    func subscriptionsWelcomeFaqClicked(params: Any, original: WKScriptMessage) async -> Encodable?

    func getUserSettings(params: Any, original: WKScriptMessage) async -> Encodable?
    func requestNotificationsPermission(params: Any, original: WKScriptMessage) async -> Encodable?

    func pushPurchaseUpdate(originalMessage: WKScriptMessage, purchaseUpdate: PurchaseUpdate) async
    @MainActor func webViewDidNavigate(to url: URL)
    func pushNotificationsPermissionChanged(into webView: WKWebView?) async -> DefaultSubscriptionPagesUseSubscriptionFeature.NotificationsPermissionStatus?
    func restoreAccountFromAppStorePurchase(wideEventData: SubscriptionRestoreWideEventData?) async throws
    func cleanup()
}

final class DefaultSubscriptionPagesUseSubscriptionFeature: SubscriptionPagesUseSubscriptionFeature {

    private let subscriptionAttributionOrigin: String?
    private let wideEventOrigin: String?
    private let subscriptionManager: SubscriptionManager
    private let appStorePurchaseFlow: AppStorePurchaseFlow
    private let appStoreRestoreFlow: AppStoreRestoreFlow
    private let subscriptionFeatureAvailability: SubscriptionFeatureAvailability
    private let subscriptionDataReporter: SubscriptionDataReporting?
    private let internalUserDecider: InternalUserDecider
    private let wideEvent: WideEventManaging
    private let tierEventReporter: SubscriptionTierEventReporting
    private let pendingTransactionHandler: PendingTransactionHandling
    private let subscriptionFlowsExecuter: SubscriptionFlowsExecuting
    private let freemiumDBPUserStateManager: FreemiumDBPUserStateManaging
    private var purchaseWideEventData: SubscriptionPurchaseWideEventData?
    private var subscriptionRestoreWideEventData: SubscriptionRestoreWideEventData?
    private var planChangeWideEventData: SubscriptionPlanChangeWideEventData?
    @MainActor private var stripeCheckout: StripeCheckout = .idle
    private var subscriptionPlatform: SubscriptionEnvironment.PurchasePlatform { subscriptionManager.currentEnvironment.purchasePlatform }
    private let requestValidator: any ScriptRequestValidator
    private let userNotificationCenter: UNUserNotificationCenterRepresentable
    private let expirationReminderScheduler: SubscriptionExpirationReminderScheduling?
    private let isExpirationReminderFeatureEnabled: () -> Bool
    private let subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviding
    private let pixelFiring: PixelFiring?

    init(subscriptionManager: SubscriptionManager,
         subscriptionFeatureAvailability: SubscriptionFeatureAvailability,
         subscriptionAttributionOrigin: String?,
         planChangeEntry: String? = nil,
         appStorePurchaseFlow: AppStorePurchaseFlow,
         appStoreRestoreFlow: AppStoreRestoreFlow,
         subscriptionDataReporter: SubscriptionDataReporting? = nil,
         internalUserDecider: InternalUserDecider,
         wideEvent: WideEventManaging,
         tierEventReporter: SubscriptionTierEventReporting = DefaultSubscriptionTierEventReporter(),
         pendingTransactionHandler: PendingTransactionHandling,
         subscriptionFlowsExecuter: SubscriptionFlowsExecuting,
         requestValidator: any ScriptRequestValidator,
         freemiumDBPUserStateManager: FreemiumDBPUserStateManaging = DefaultFreemiumDBPUserStateManager(
            userDefaults: .dbp,
            isUserAuthenticated: { false },
            isFreemiumEnabled: { true }
         ),
         userNotificationCenter: UNUserNotificationCenterRepresentable = UNUserNotificationCenter.current(),
         expirationReminderScheduler: SubscriptionExpirationReminderScheduling? = nil,
         isExpirationReminderFeatureEnabled: @escaping () -> Bool = { false },
         subscriptionExperimentAttributionProvider: SubscriptionExperimentAttributionProviding,
         pixelFiring: PixelFiring? = PixelKit.shared) {
        self.subscriptionManager = subscriptionManager
        self.subscriptionFeatureAvailability = subscriptionFeatureAvailability
        self.appStorePurchaseFlow = appStorePurchaseFlow
        self.appStoreRestoreFlow = appStoreRestoreFlow
        self.subscriptionAttributionOrigin = subscriptionAttributionOrigin
        self.wideEventOrigin = subscriptionAttributionOrigin ?? planChangeEntry
        self.subscriptionDataReporter = subscriptionAttributionOrigin != nil ? subscriptionDataReporter : nil
        self.internalUserDecider = internalUserDecider
        self.wideEvent = wideEvent
        self.tierEventReporter = tierEventReporter
        self.pendingTransactionHandler = pendingTransactionHandler
        self.subscriptionFlowsExecuter = subscriptionFlowsExecuter
        self.requestValidator = requestValidator
        self.freemiumDBPUserStateManager = freemiumDBPUserStateManager
        self.userNotificationCenter = userNotificationCenter
        self.expirationReminderScheduler = expirationReminderScheduler
        self.isExpirationReminderFeatureEnabled = isExpirationReminderFeatureEnabled
        self.subscriptionExperimentAttributionProvider = subscriptionExperimentAttributionProvider
        self.pixelFiring = pixelFiring
    }

    // Transaction Status and errors are observed from ViewModels to handle errors in the UI
    @Published private(set) var transactionStatus: SubscriptionTransactionStatus = .idle
    var transactionStatusPublisher: Published<SubscriptionTransactionStatus>.Publisher { $transactionStatus }
    @Published private(set) var transactionError: UseSubscriptionError?
    var transactionErrorPublisher: Published<UseSubscriptionError?>.Publisher { $transactionError }

    // Subscription Activation Actions
    var onSetSubscription: (() -> Void)?
    var onBackToSettings: (() -> Void)?
    var onFeatureSelected: ((SubscriptionEntitlement) -> Void)?
    var onActivateSubscription: (() -> Void)?
    var onPurchaseCompleted: (() -> Void)?
    var onAppStoreTransactionCompleted: ((_ isFreeTrial: Bool) -> Void)?
    var onShowFeatureInfo: ((SubscriptionEntitlement) -> Void)?
    var onRequestCancellation: (() -> Void)?
    var onShowNotificationsDeniedDialog: ((_ daysBeforeCancel: Int) async -> NotificationsDeniedDialogAction)?

    struct FeatureSelection: Codable {
        let productFeature: SubscriptionEntitlement
    }

    struct FeatureInfoRequest: Decodable {
        let feature: SubscriptionEntitlement
    }

    struct SubscriptionSelection: Decodable {
        struct Experiment: Decodable {
            let name: String
            let cohort: String

            var subscriptionExperiment: SubscriptionExperiment {
                SubscriptionExperiment(experimentName: name, experimentCohort: cohort)
            }
        }

        let id: String
        let experiment: Experiment?
        let experiments: [Experiment]?
        let scheduleNotification: ScheduleNotificationPreference?
    }

    weak var broker: UserScriptMessageBroker?

    var featureName = SubscriptionPagesUseSubscriptionFeatureConstants.featureName
    lazy var messageOriginPolicy: MessageOriginPolicy = .only(rules: [
        HostnameMatchingRule.makeExactRule(for: subscriptionManager.url(for: .baseURL)) ?? .exact(hostname: OriginDomains.duckduckgo)
    ])

    var originalMessage: WKScriptMessage?
    
    var subscriptionRestoreEmailAddressWideEventData: SubscriptionRestoreWideEventData?

    func with(broker: UserScriptMessageBroker) {
        self.broker = broker
    }

    func handler(forMethodNamed methodName: String) -> Subfeature.Handler? {
        Logger.subscription.debug("WebView handler: \(methodName)")

        switch methodName {
        case Handlers.setAuthTokens: return setAuthTokens
        case Handlers.getAuthAccessToken: return getAuthAccessToken
        case Handlers.getFeatureConfig: return getFeatureConfig
        case Handlers.getSubscriptionTierOptions: return getSubscriptionTierOptions
        case Handlers.subscriptionSelected: return subscriptionSelected
        case Handlers.subscriptionChangeSelected: return subscriptionChangeSelected
        case Handlers.activateSubscription: return activateSubscription
        case Handlers.featureSelected: return featureSelected
        case Handlers.backToSettings: return backToSettings
        case Handlers.showFeatureInfo: return showFeatureInfo
        case Handlers.requestCancellation: return requestCancellation
        case Handlers.completeStripePayment: return completeStripePayment
            // Pixel related events
        case Handlers.subscriptionsMonthlyPriceClicked: return subscriptionsMonthlyPriceClicked
        case Handlers.subscriptionsYearlyPriceClicked: return subscriptionsYearlyPriceClicked
        case Handlers.subscriptionsUnknownPriceClicked: return subscriptionsUnknownPriceClicked
        case Handlers.subscriptionsAddEmailSuccess: return subscriptionsAddEmailSuccess
        case Handlers.subscriptionsWelcomeAddEmailClicked: return subscriptionsWelcomeAddEmailClicked
        case Handlers.subscriptionsWelcomeFaqClicked: return subscriptionsWelcomeFaqClicked
        case Handlers.getAccessToken: return getAccessToken
        case Handlers.getUserSettings: return getUserSettings
        case Handlers.requestNotificationsPermission: return requestNotificationsPermission
        case Handlers.showNotificationsDeniedDialog: return showNotificationsDeniedDialog
        default:
            Logger.subscription.error("Unhandled web message: \(methodName)")
            return nil
        }
    }

    /// Values that the Frontend can use to determine the current state.
    // swiftlint:disable nesting
    struct SubscriptionValues: Codable {
        enum CodingKeys: String, CodingKey {
            case token
        }
        let token: String
    }
    // swiftlint:enable nesting

    private func resetSubscriptionFlow() {
        setTransactionError(nil)
    }

    private func setTransactionError(_ error: UseSubscriptionError?) {
        transactionError = error
    }

    private func setTransactionStatus(_ status: SubscriptionTransactionStatus) {
        if status != transactionStatus {
            Logger.subscription.log("Transaction state updated: \(status.rawValue)")
            transactionStatus = status
        }
    }

    /// If the FE never redirects after we push Stripe redirect (e.g. mobile), the back button stays hidden. Reset to idle after this delay so the user can go back.
    private static let stripeRedirectSafetyTimeoutSeconds: UInt64 = 8

    private enum StripeRedirectSafetyTimeoutError: Error {
        case couldNotRedirect
    }

    private func startStripeRedirectSafetyTimeout() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.stripeRedirectSafetyTimeoutSeconds * 1_000_000_000)
            await MainActor.run {
                guard let self = self else { return }
                self.setTransactionStatus(.idle)
                if let data = self.planChangeWideEventData {
                    data.markAsFailed(at: SubscriptionPlanChangeWideEventData.FailingStep.confirmation,
                                     error: StripeRedirectSafetyTimeoutError.couldNotRedirect)
                    self.wideEvent.completeFlow(data, status: .failure, onComplete: { _, _ in })
                    self.planChangeWideEventData = nil
                }
            }
        }
    }

    // MARK: Broker Methods (Called from WebView via UserScripts)

    // MARK: - Auth V2

    // https://app.asana.com/0/0/1209325145462549
    struct SubscriptionValuesV2: Codable {
        let accessToken: String
        let refreshToken: String
    }
    
    func setAuthTokens(params: Any, original: WKScriptMessage) async throws -> Encodable? {

        guard let subscriptionValues: SubscriptionValuesV2 = CodableHelper.decode(from: params) else {
            Logger.subscription.fault("SubscriptionPagesUserScript: expected JSON representation of SubscriptionValues")
            assertionFailure("SubscriptionPagesUserScript: expected JSON representation of SubscriptionValues")
            setTransactionError(.generalError)
            await failStripeCheckoutActivation(with: UseSubscriptionError.generalError)
            markEmailAddressRestoreWideEventFlowAsFailed(with: UseSubscriptionError.generalError)
            return nil
        }

        // Clear subscription Cache
        subscriptionManager.clearSubscriptionCache()

        guard !subscriptionValues.accessToken.isEmpty, !subscriptionValues.refreshToken.isEmpty else {
            Logger.subscription.fault("Empty access token or refresh token provided")
            await failStripeCheckoutActivation(with: UseSubscriptionError.generalError)
            markEmailAddressRestoreWideEventFlowAsFailed(with: nil)
            return nil
        }

        do {
            try await subscriptionManager.adopt(accessToken: subscriptionValues.accessToken, refreshToken: subscriptionValues.refreshToken)
            guard let subscription = try await subscriptionManager.getSubscription(forceRefresh: true) else {
                Logger.subscription.error("No subscription found after token adoption")
                setTransactionError(.failedToSetSubscription)
                await awaitStripeCheckoutActivation()
                markEmailAddressRestoreWideEventFlowAsFailed(with: UseSubscriptionError.failedToSetSubscription)
                return nil
            }
            Logger.subscription.log("Subscription retrieved: \(subscription.isActive ? "active" : "inactive", privacy: .public)")
            if subscription.platform == .stripe {
                if subscription.isActive {
                    await completeStripeCheckoutFromAuthTokens()
                } else {
                    await awaitStripeCheckoutActivation()
                }
            }
            markEmailAddressRestoreWideEventFlowAsSuccess()
        } catch {
            Logger.subscription.error("Failed to adopt V2 tokens: \(error, privacy: .public)")
            setTransactionError(.failedToSetSubscription)
            await failStripeCheckoutActivation(with: error)
            markEmailAddressRestoreWideEventFlowAsFailed(with: UseSubscriptionError.failedToSetSubscription)
        }
        return nil
    }

    func getAuthAccessToken(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard await requestValidator.canPageRequestToken(original) else {
            Logger.subscription.error("Unauthorised access to token")
            return nil
        }
        let tokenContainer = try? await subscriptionManager.getTokenContainer(policy: .localValid)
        return AccessTokenValue(accessToken: tokenContainer?.accessToken ?? "")
    }

    func getFeatureConfig(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        return GetFeatureConfigurationResponse(
            useAlternateStripePaymentFlow: subscriptionFeatureAvailability.isSupportsAlternateStripePaymentFlowEnabled,
        )
    }

    // Auth V1 unused methods

    func getSubscription(params: Any, original: WKScriptMessage) async -> Encodable? {
        assertionFailure("SubscriptionPagesUserScript: getSubscription not implemented")
        return nil
    }

    func setSubscription(params: Any, original: WKScriptMessage) async -> Encodable? {
        assertionFailure("SubscriptionPagesUserScript: setSubscription not implemented")
        return nil
    }

    // MARK: -

    func getSubscriptionTierOptions(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        tierEventReporter.reportTierOptionsRequested()

        let subscriptionTierOptionsResponse = await subscriptionManager.subscriptionTierOptions()

        switch subscriptionTierOptionsResponse {
        case .success(let subscriptionTierOptions):
            tierEventReporter.reportTierOptionsSuccess()

            guard subscriptionFeatureAvailability.isSubscriptionPurchaseAllowed else { return subscriptionTierOptions.withoutPurchaseOptions() }
            return subscriptionTierOptions

        case .failure(let error):
            Logger.subscription.error("Failed to obtain subscription tier options")
            setTransactionError(.failedToGetSubscriptionOptions)

            tierEventReporter.reportTierOptionsFailure(error: error)

            return SubscriptionTierOptions.empty
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    func subscriptionSelected(params: Any, original: WKScriptMessage) async -> Encodable? {

        PixelKit.fire(Pixel.Event.subscriptionPurchaseAttempt,
                      frequency: .legacyDailyAndCount,
                      options: .parameters(subscriptionAttributionOrigin.map { [AttributionParameter.origin: $0] } ?? [:]))
        setTransactionError(nil)
        setTransactionStatus(.purchasing)
        resetSubscriptionFlow()

        // 1: Parse subscription selection from message object
        let message = original
        guard let subscriptionSelection: SubscriptionSelection = CodableHelper.decode(from: params) else {
            assertionFailure("SubscriptionPagesUserScript: expected JSON representation of SubscriptionSelection")
            Logger.subscription.error("SubscriptionPagesUserScript: expected JSON representation of SubscriptionSelection")
            setTransactionStatus(.idle)
            return nil
        }

        let pendingScheduleNotification = subscriptionSelection.scheduleNotification

        // 2: Check for active subscriptions
        if await subscriptionManager.storePurchaseManager().hasActiveSubscription() {
            Logger.subscription.log("Subscription already active")
            setTransactionError(.activeSubscriptionAlreadyPresent)
            PixelKit.fire(Pixel.Event.subscriptionRestoreAfterPurchaseAttempt)
            setTransactionStatus(.idle)
            return nil
        }

        // 3: Configure wide event and start the flow
        let freeTrialEligible = subscriptionManager.storePurchaseManager().isUserEligibleForFreeTrial()

        let data = SubscriptionPurchaseWideEventData(
            purchasePlatform: .appStore,
            subscriptionIdentifier: subscriptionSelection.id,
            freeTrialEligible: freeTrialEligible,
            entryPoint: SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: wideEventOrigin))

        self.purchaseWideEventData = data
        wideEvent.startFlow(data)

        let purchaseTransactionJWS: String
        let purchaseIsFreeTrial: Bool

        // 4: Execute App Store purchase (account creation + StoreKit transaction) and handle the result
        switch await appStorePurchaseFlow.purchaseSubscription(with: subscriptionSelection.id) {
        case .success(let result):
            Logger.subscription.log("Subscription purchased successfully")
            purchaseTransactionJWS = result.transactionJWS
            purchaseIsFreeTrial = result.isFreeTrial

            if let accountCreationDuration = result.accountCreationDuration, let purchaseWideEventData {
                purchaseWideEventData.createAccountDuration = accountCreationDuration
            }
        case .failure(let error):
            Logger.subscription.error("App store purchase error: \(error.localizedDescription)")
            setTransactionStatus(.idle)
            switch error {
            case .cancelledByUser:
                setTransactionError(.cancelledByUser)
                await pushPurchaseUpdate(originalMessage: message, purchaseUpdate: PurchaseUpdate.canceled)

                if let purchaseWideEventData {
                    wideEvent.completeFlow(purchaseWideEventData, status: .cancelled, onComplete: { _, _ in })
                }

                return nil
            case .accountCreationFailed(let accountCreationError):
                setTransactionError(.accountCreationFailed)

                if let purchaseWideEventData {
                    purchaseWideEventData.markAsFailed(at: .accountCreate, error: accountCreationError)
                    wideEvent.completeFlow(purchaseWideEventData, status: .failure, onComplete: { _, _ in })
                }
            case .activeSubscriptionAlreadyPresent:
                // If we found a subscription, then this is not a purchase flow - discard the purchase pixel.
                if let purchaseWideEventData {
                    wideEvent.discardFlow(purchaseWideEventData)
                    self.purchaseWideEventData = nil
                }

                setTransactionError(.activeSubscriptionAlreadyPresent)
            case .internalError(let internalError):
                setTransactionError(.purchaseFailed)

                if let purchaseWideEventData {
                    purchaseWideEventData.markAsFailed(at: .accountPayment, error: internalError ?? error)
                    wideEvent.completeFlow(purchaseWideEventData, status: .failure, onComplete: { _, _ in })
                }
            case .transactionPendingAuthentication:
                pendingTransactionHandler.markPurchasePending()
                setTransactionError(.purchasePendingTransaction)
                
                if let purchaseWideEventData {
                    purchaseWideEventData.markAsFailed(at: .accountPayment, error: error)
                    wideEvent.completeFlow(purchaseWideEventData, status: .failure, onComplete: { _, _ in })
                }
            default:
                setTransactionError(.purchaseFailed)

                if let purchaseWideEventData {
                    purchaseWideEventData.markAsFailed(at: .accountPayment, error: error)
                    wideEvent.completeFlow(purchaseWideEventData, status: .failure, onComplete: { _, _ in })
                }
            }
            originalMessage = original
            return nil
        }

        setTransactionStatus(.polling)

        guard purchaseTransactionJWS.isEmpty == false else {
            Logger.subscription.fault("Purchase transaction JWS is empty")
            assertionFailure("Purchase transaction JWS is empty")
            setTransactionStatus(.idle)
            
            if let purchaseWideEventData {
                wideEvent.completeFlow(purchaseWideEventData, status: .failure, onComplete: { _, _ in })
            }
            
            return nil
        }

        onAppStoreTransactionCompleted?(purchaseIsFreeTrial)

        let experimentAttribution = subscriptionExperimentAttributionProvider.attribution(from: subscriptionSelection)

        if let purchaseWideEventData {
            purchaseWideEventData.activateAccountDuration = WideEvent.MeasuredInterval.startingNow()
            wideEvent.updateFlow(purchaseWideEventData)
        }

        switch await appStorePurchaseFlow.completeSubscriptionPurchase(with: purchaseTransactionJWS,
                                                                       isFreeTrial: purchaseIsFreeTrial,
                                                                       experimentAttribution: experimentAttribution) {
        case .success:
            Logger.subscription.log("Subscription purchase completed successfully")
            PixelKit.fire(Pixel.Event.subscriptionPurchaseSuccess,
                          frequency: .legacyDailyAndCount)
            PixelKit.fire(Pixel.Event.subscriptionActivated, frequency: .uniqueByName)
            Pixel.fireAttribution(pixel: .subscriptionSuccessfulSubscriptionAttribution, origin: subscriptionAttributionOrigin, freeTrial: freeTrialEligible, subscriptionDataReporter: subscriptionDataReporter)
            fireFreemiumUpsellPixel()
            setTransactionStatus(.idle)
            NotificationCenter.default.post(name: .subscriptionDidChange, object: self)
            NotificationCenter.default.post(name: .userDidStartNewSubscription, object: self)
            await pushPurchaseUpdate(originalMessage: message, purchaseUpdate: PurchaseUpdate.completed)

            if let purchaseWideEventData {
                purchaseWideEventData.activateAccountDuration?.complete()
                wideEvent.updateFlow(purchaseWideEventData)
                wideEvent.completeFlow(purchaseWideEventData, status: .success(reason: nil), onComplete: { _, _ in })
            }

            if let preference = pendingScheduleNotification, let scheduler = expirationReminderScheduler {
                await scheduler.scheduleReminder(daysBeforeCancel: preference.daysBeforeCancel)
            }
            onPurchaseCompleted?()

        case .failure(let error):
            Logger.subscription.error("App store complete subscription purchase error: \(error, privacy: .public)")

            await subscriptionManager.signOut(notifyUI: true)

            setTransactionStatus(.idle)
            setTransactionError(.missingEntitlements)
            await pushPurchaseUpdate(originalMessage: message, purchaseUpdate: PurchaseUpdate.completed)

            // Send the wide event error as long as the account isn't missing entitlements
            // If entitlements are missing, the app will check again later and send the pixel as a success if
            // they were fetched, or `unknown` if not
            if let purchaseWideEventData, error != .missingEntitlements {
                purchaseWideEventData.markAsFailed(at: .accountActivation, error: error)
                wideEvent.updateFlow(purchaseWideEventData)
                wideEvent.completeFlow(purchaseWideEventData, status: .failure, onComplete: { _, _ in })
            }
        }
        return nil
    }

    // MARK: - Tier Change

    func subscriptionChangeSelected(params: Any, original: WKScriptMessage) async -> Encodable? {
        struct SubscriptionChangeSelection: Decodable {
            let id: String
            let change: String?  // "upgrade" or "downgrade"
        }

        let message = original

        guard let subscriptionSelection: SubscriptionChangeSelection = CodableHelper.decode(from: params) else {
            Logger.subscription.error("SubscriptionPagesUserScript: expected JSON representation of SubscriptionChangeSelection")
            setTransactionStatus(.idle)
            return nil
        }

        Logger.subscription.log("[TierChange] Starting \(subscriptionSelection.change ?? "change", privacy: .public) for: \(subscriptionSelection.id, privacy: .public)")

        let currentSubscription = try? await subscriptionManager.getSubscription()
        let effectivePlatform: DuckDuckGoSubscription.Platform = currentSubscription?.platform ?? (subscriptionPlatform == .stripe ? .stripe : .apple)

        Logger.subscription.log("[TierChange] Starting from subscription: \(currentSubscription?.productId ?? "unknown", privacy: .public)")

        switch effectivePlatform {
        case .apple:
            await subscriptionFlowsExecuter.performTierChange(
                to: subscriptionSelection.id,
                changeType: subscriptionSelection.change,
                wideEventFunnelName: wideEventOrigin,
                setTransactionStatus: { self.setTransactionStatus($0) },
                setTransactionError: { self.setTransactionError($0.map { self.useSubscriptionError(from: $0) }) },
                pushPurchaseUpdate: { await self.pushPurchaseUpdate(originalMessage: message, purchaseUpdate: $0) }
            )
            return nil
        case .stripe:
            setTransactionError(nil)
            setTransactionStatus(.changingPlan)

            let fromPlan = currentSubscription?.productId ?? ""
            let changeType = SubscriptionPlanChangeWideEventData.ChangeType.parse(string: subscriptionSelection.change)
            let wideData = SubscriptionPlanChangeWideEventData(
                purchasePlatform: .stripe,
                changeType: changeType,
                fromPlan: fromPlan,
                toPlan: subscriptionSelection.id,
                funnelName: wideEventOrigin
            )
            planChangeWideEventData = wideData
            wideEvent.startFlow(wideData)

            let accessToken: String
            do {
                let tokenContainer = try await subscriptionManager.getTokenContainer(policy: .localValid)
                accessToken = tokenContainer.accessToken
                Logger.subscription.log("[TierChange] Retrieved access token for Stripe tier change")
            } catch {
                Logger.subscription.error("[TierChange] Failed to get token for Stripe tier change: \(error, privacy: .public)")
                setTransactionStatus(.idle)
                setTransactionError(.otherRestoreError)
                await pushPurchaseUpdate(originalMessage: message, purchaseUpdate: PurchaseUpdate(type: "canceled"))
                wideData.markAsFailed(at: SubscriptionPlanChangeWideEventData.FailingStep.payment, error: error)
                wideEvent.completeFlow(wideData, status: .failure, onComplete: { _, _ in })
                planChangeWideEventData = nil
                return nil
            }

            wideData.confirmationDuration = WideEvent.MeasuredInterval.startingNow()
            wideEvent.updateFlow(wideData)
            await pushPurchaseUpdate(originalMessage: message, purchaseUpdate: PurchaseUpdate.redirect(withToken: accessToken))
            // Spinner stays until FE redirects (completeStripePayment) or safety timeout clears it so back button reappears
            startStripeRedirectSafetyTimeout()
            return nil
        case .google, .unknown:
            setTransactionStatus(.idle)
            setTransactionError(.otherRestoreError)
            return nil
        }
    }

    private func useSubscriptionError(from error: AppStorePurchaseFlowError) -> UseSubscriptionError {
        switch error {
        case .cancelledByUser:
            return .cancelledByUser
        case .transactionPendingAuthentication:
            return .purchasePendingTransaction
        case .missingEntitlements:
            return .missingEntitlements
        default:
            return .purchaseFailed
        }
    }

    func activateSubscription(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.log("Activating Subscription")
        PixelKit.fire(Pixel.Event.subscriptionRestorePurchaseOfferPageEntry, frequency: .debounce(seconds: 2))
        onActivateSubscription?()
        return nil
    }

    func featureSelected(params: Any, original: WKScriptMessage) async -> Encodable? {
        guard let featureSelection: FeatureSelection = CodableHelper.decode(from: params) else {
            assertionFailure("SubscriptionPagesUserScript: expected JSON representation of FeatureSelection")
            Logger.subscription.error("SubscriptionPagesUserScript: expected JSON representation of FeatureSelection")
            return nil
        }

        switch featureSelection.productFeature {
        case .networkProtection:
            onFeatureSelected?(.networkProtection)
        case .dataBrokerProtection:
            onFeatureSelected?(.dataBrokerProtection)
        case .identityTheftRestoration:
            onFeatureSelected?(.identityTheftRestoration)
        case .identityTheftRestorationGlobal:
            onFeatureSelected?(.identityTheftRestorationGlobal)
        case .paidAIChat:
            onFeatureSelected?(.paidAIChat)
        case .unknown:
            break
        }

        return nil
    }

    func backToSettings(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.log("Back to settings")
        _ = try? await subscriptionManager.getTokenContainer(policy: .localForceRefresh)
        onBackToSettings?()
        return nil
    }

    func showFeatureInfo(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.log("Show feature info")
        let request: FeatureInfoRequest? = CodableHelper.decode(from: params)
        onShowFeatureInfo?(request?.feature ?? .unknown)
        return nil
    }

    func requestCancellation(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.log("Request cancellation")
        onRequestCancellation?()
        return nil
    }

    func completeStripePayment(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        struct StripePaymentCompletion: Decodable {
            let change: String?
        }
        let completion: StripePaymentCompletion? = CodableHelper.decode(from: params)
        if let changeType = completion?.change {
            Logger.subscription.log("[TierChange] Stripe \(changeType, privacy: .public) completed successfully")
        } else {
            await awaitStripeCheckoutActivation()
        }

        setTransactionError(nil)
        let isPlanChange = (planChangeWideEventData != nil)
        setTransactionStatus(isPlanChange ? .planChangePolling : .polling)

        subscriptionManager.clearSubscriptionCache()
        _ = try? await subscriptionManager.getTokenContainer(policy: .localForceRefresh)
        NotificationCenter.default.post(name: .subscriptionDidChange, object: self)
        if completion?.change == nil {
            await completeStripeCheckout()
        } else {
            pixelFiring?.fire(SubscriptionPixel.subscriptionStripePlanChangeSuccess, frequency: .dailyAndCount)
            await discardStripeCheckout()
        }

        if let data = planChangeWideEventData {
            data.confirmationDuration?.complete()
            wideEvent.updateFlow(data)
            wideEvent.completeFlow(data, status: .success, onComplete: { _, _ in })
            planChangeWideEventData = nil
        }

        setTransactionStatus(.idle)
        return [String: String]()
    }

    func getAccessToken(params: Any, original: WKScriptMessage) async throws -> Encodable? {
        guard await requestValidator.canPageRequestToken(original) else {
            Logger.subscription.error("Unauthorised access to token")
            return nil
        }
        do {
            let accessToken = try await subscriptionManager.getTokenContainer(policy: .localValid).accessToken
            return [SubscriptionPagesUseSubscriptionFeatureConstants.token: accessToken]
        } catch {
            Logger.subscription.debug("No access token available: \(error)")
            return [String: String]()
        }
    }

    // MARK: Pixel related actions

    func subscriptionsMonthlyPriceClicked(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.log("Web function called: \(#function)")
        PixelKit.fire(Pixel.Event.subscriptionOfferMonthlyPriceClick)
        return nil
    }

    func subscriptionsYearlyPriceClicked(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.log("Web function called: \(#function)")
        PixelKit.fire(Pixel.Event.subscriptionOfferYearlyPriceClick)
        return nil
    }

    func subscriptionsUnknownPriceClicked(params: Any, original: WKScriptMessage) async -> Encodable? {
        // Not used
        Logger.subscription.log("Web function called: \(#function)")
        return nil
    }

    func subscriptionsAddEmailSuccess(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.log("Web function called: \(#function)")
        PixelKit.fire(Pixel.Event.subscriptionAddEmailSuccess, frequency: .uniqueByName)
        return nil
    }

    func subscriptionsWelcomeAddEmailClicked(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.debug("Web function called: \(#function)")
        PixelKit.fire(Pixel.Event.subscriptionWelcomeAddDevice, frequency: .uniqueByName)
        return nil
    }

    func subscriptionsWelcomeFaqClicked(params: Any, original: WKScriptMessage) async -> Encodable? {
        Logger.subscription.log("Web function called: \(#function)")
        PixelKit.fire(Pixel.Event.subscriptionWelcomeFAQClick, frequency: .uniqueByName)
        return nil
    }

    // MARK: Push actions (Push Data back to WebViews)

    enum SubscribeActionName: String {
        case onPurchaseUpdate
        case onNotificationsPermissionChanged
    }

    @MainActor
    func pushPurchaseUpdate(originalMessage: WKScriptMessage, purchaseUpdate: PurchaseUpdate) async {
        guard let webView = originalMessage.webView else {
            return
        }

        pushAction(method: .onPurchaseUpdate, webView: webView, params: purchaseUpdate)
    }

    func pushNotificationsPermissionChanged(into webView: WKWebView?) async -> NotificationsPermissionStatus? {
        guard isExpirationReminderFeatureEnabled() else { return nil }
        let permission = Self.permissionStatus(from: await userNotificationCenter.authorizationStatus())
        if let webView {
            let event = NotificationsPermissionChangedEvent(notificationsPermission: permission)
            pushAction(method: .onNotificationsPermissionChanged, webView: webView, params: event)
        }
        return permission
    }

    func pushAction(method: SubscribeActionName, webView: WKWebView, params: Encodable) {
        let broker = UserScriptMessageBroker(context: SubscriptionPagesUserScript.context, requiresRunInPageContentWorld: true)
        broker.push(method: method.rawValue, params: params, for: self, into: webView)
    }

    // MARK: Native methods - Called from ViewModels

    func restoreAccountFromAppStorePurchase(wideEventData: SubscriptionRestoreWideEventData?) async throws {
        setTransactionStatus(.restoring)
        let result = await appStoreRestoreFlow.syncAndRestoreAccountFromPastPurchase(wideEventData: wideEventData)

        switch result {
        case .success:
            setTransactionStatus(.idle)
            Logger.subscription.log("Subscription restored successfully from App Store purchase")
        case .failure(let error):
            Logger.subscription.error("Failed to restore subscription from App Store purchase: \(error.localizedDescription)")
            setTransactionStatus(.idle)
            throw mapAppStoreRestoreErrorToTransactionError(error)
        }
    }

    // MARK: Utility Methods

    func mapAppStoreRestoreErrorToTransactionError(_ error: AppStoreRestoreFlowError) -> UseSubscriptionError {
        Logger.subscription.error("\(#function): \(error.localizedDescription)")
        switch error {
        case .subscriptionExpired:
            return .restoreFailedDueToExpiredSubscription
        case .missingAccountOrTransactions:
            return .restoreFailedDueToNoSubscription
        default:
            return .otherRestoreError
        }
    }

    func cleanup() {
        setTransactionStatus(.idle)
        setTransactionError(nil)
        broker = nil
        onFeatureSelected = nil
        onSetSubscription = nil
        onActivateSubscription = nil
        onBackToSettings = nil
        onPurchaseCompleted = nil
        onAppStoreTransactionCompleted = nil
        onShowFeatureInfo = nil
        onRequestCancellation = nil
        onShowNotificationsDeniedDialog = nil
    }

    private func fireFreemiumUpsellPixel() {
        guard freemiumDBPUserStateManager.didActivate, let pixelKit = PixelKit.shared else { return }
        DataBrokerProtectionSharedPixelsHandler(pixelKit: pixelKit, platform: .iOS).fire(.freemiumUpsell)
    }
}

// MARK: - Notification permission (expiration reminder experiment)

extension DefaultSubscriptionPagesUseSubscriptionFeature {

    enum NotificationsPermissionStatus: String, Encodable {
        case granted, denied, notDetermined, provisional
    }

    struct UserSettingsResponse: Encodable {
        let notificationsPermission: NotificationsPermissionStatus
        var notificationsDeniedDialog: Bool?
    }

    struct NotificationsPermissionResponse: Encodable {
        let granted: Bool
    }

    struct ScheduleNotificationPreference: Decodable, Equatable {
        let daysBeforeCancel: Int
    }

    struct NotificationsDeniedDialogResponse: Encodable {
        let action: NotificationsDeniedDialogAction
    }

    struct NotificationsPermissionChangedEvent: Encodable {
        let notificationsPermission: NotificationsPermissionStatus
    }

    func getUserSettings(params: Any, original: WKScriptMessage) async -> Encodable? {
        let status = await userNotificationCenter.authorizationStatus()
        return UserSettingsResponse(notificationsPermission: Self.permissionStatus(from: status),
                                    notificationsDeniedDialog: isExpirationReminderFeatureEnabled() && onShowNotificationsDeniedDialog != nil ? true : nil)
    }

    func showNotificationsDeniedDialog(params: Any, original: WKScriptMessage) async -> Encodable? {
        guard isExpirationReminderFeatureEnabled(),
              let preference: ScheduleNotificationPreference = CodableHelper.decode(from: params),
              preference.daysBeforeCancel > 0,
              let onShowNotificationsDeniedDialog else {
            return NotificationsDeniedDialogResponse(action: .notNow)
        }
        let action = await onShowNotificationsDeniedDialog(preference.daysBeforeCancel)
        return NotificationsDeniedDialogResponse(action: action)
    }

    func requestNotificationsPermission(params: Any, original: WKScriptMessage) async -> Encodable? {
        guard isExpirationReminderFeatureEnabled() else {
            return NotificationsPermissionResponse(granted: false)
        }
        let status = await userNotificationCenter.authorizationStatus()
        switch status {
        case .authorized, .ephemeral:
            return NotificationsPermissionResponse(granted: true)
        case .denied, .provisional:
            // OS won't show a prompt in either state — `.denied` is blocked, and `.provisional` has
            // no programmatic upgrade path (only Settings can raise it to `.authorized`).
            return NotificationsPermissionResponse(granted: false)
        case .notDetermined:
            let granted = (try? await userNotificationCenter.requestAuthorization(options: [.alert, .sound])) ?? false
            return NotificationsPermissionResponse(granted: granted)
        @unknown default:
            return NotificationsPermissionResponse(granted: false)
        }
    }

    /// Any status that requires a Settings change to become `.authorized` is reported as `.denied`,
    /// except `.provisional`, which is reported separately even though it also needs a Settings change.
    private static func permissionStatus(from status: UNAuthorizationStatus) -> NotificationsPermissionStatus {
        switch status {
        case .authorized, .ephemeral: return .granted
        case .notDetermined: return .notDetermined
        case .provisional: return .provisional
        case .denied: return .denied
        @unknown default: return .denied
        }
    }
}

enum NotificationsDeniedDialogAction: String, Encodable {
    case openSettings, notNow
}

// MARK: - Wide Pixel

private extension DefaultSubscriptionPagesUseSubscriptionFeature {
    
    func markEmailAddressRestoreWideEventFlowAsSuccess() {
        guard let restoreWideEventData = self.subscriptionRestoreEmailAddressWideEventData else { return }
        restoreWideEventData.emailAddressRestoreDuration?.complete()
        wideEvent.completeFlow(restoreWideEventData, status: .success, onComplete: { _, _ in })
        self.subscriptionRestoreEmailAddressWideEventData = nil
    }
    
    func markEmailAddressRestoreWideEventFlowAsFailed(with error: Error?) {
        guard let restoreWideEventData = self.subscriptionRestoreEmailAddressWideEventData else { return }
        restoreWideEventData.emailAddressRestoreDuration?.complete()
        if let error {
            restoreWideEventData.errorData = .init(error: error)
        }
        wideEvent.completeFlow(restoreWideEventData, status: .failure, onComplete: { _, _ in })
        self.subscriptionRestoreEmailAddressWideEventData = nil
    }
}

// MARK: - Stripe Checkout

extension DefaultSubscriptionPagesUseSubscriptionFeature {

    fileprivate enum StripeCheckout {
        case idle
        case opened(SubscriptionPurchaseWideEventData)
        case completed
        case failed
    }

    @MainActor
    func webViewDidNavigate(to url: URL) {
        guard url.host == "checkout.stripe.com", planChangeWideEventData == nil else { return }
        switch stripeCheckout {
        case .opened, .failed: return
        case .idle, .completed: break
        }

        if let restoreData = subscriptionRestoreEmailAddressWideEventData {
            wideEvent.discardFlow(restoreData)
            subscriptionRestoreEmailAddressWideEventData = nil
        }
        let data = SubscriptionPurchaseWideEventData(purchasePlatform: .stripe,
                                                     subscriptionIdentifier: nil,
                                                     freeTrialEligible: true,
                                                     entryPoint: SubscriptionFunnelOrigin.purchaseWideEventEntryPoint(for: wideEventOrigin))
        wideEvent.startFlow(data)
        pixelFiring?.fire(SubscriptionPixel.subscriptionStripeCheckoutOpened, frequency: .dailyAndCount)
        stripeCheckout = .opened(data)
    }

    @MainActor
    fileprivate func completeStripeCheckoutFromAuthTokens() {
        guard subscriptionRestoreEmailAddressWideEventData == nil, case .opened = stripeCheckout else { return }
        completeStripeCheckout()
    }

    @MainActor
    fileprivate func completeStripeCheckout() {
        switch stripeCheckout {
        case .completed, .failed:
            return
        case .idle:
            break
        case .opened(let data):
            if data.activateAccountDuration == nil {
                data.activateAccountDuration = WideEvent.MeasuredInterval.startingNow()
            }
            data.activateAccountDuration?.complete()
            wideEvent.completeFlow(data, status: .success, onComplete: { _, _ in })
        }

        pixelFiring?.fire(SubscriptionPixel.subscriptionStripePurchaseSuccess, frequency: .dailyAndCount)
        stripeCheckout = .completed
    }

    @MainActor
    fileprivate func failStripeCheckoutActivation(with error: Error) {
        guard subscriptionRestoreEmailAddressWideEventData == nil, case .opened(let data) = stripeCheckout else { return }

        data.markAsFailed(at: .accountActivation, error: error)
        wideEvent.completeFlow(data, status: .failure, onComplete: { _, _ in })
        stripeCheckout = .failed
    }

    @MainActor
    fileprivate func awaitStripeCheckoutActivation() {
        guard subscriptionRestoreEmailAddressWideEventData == nil, case .opened(let data) = stripeCheckout, data.activateAccountDuration == nil else { return }

        data.activateAccountDuration = WideEvent.MeasuredInterval.startingNow()
        wideEvent.updateFlow(data)
    }

    @MainActor
    fileprivate func discardStripeCheckout() {
        guard case .opened(let data) = stripeCheckout else { return }

        wideEvent.discardFlow(data)
        stripeCheckout = .idle
    }
}

extension Pixel {

    enum AttributionParameters {
        static let origin = "origin"
        static let locale = "locale"
        static let freeTrial = "free_trial"
    }

    static func fireAttribution(pixel: Pixel.Event, origin: String?, freeTrial: Bool? = nil, locale: Locale = .current, subscriptionDataReporter: SubscriptionDataReporting?) {
        var parameters: [String: String] = [:]
        parameters[AttributionParameters.locale] = locale.identifier
        if let origin {
            parameters[AttributionParameters.origin] = origin
        }
        if let freeTrial {
            parameters[AttributionParameters.freeTrial] = String(freeTrial)
        }
        PixelKit.fire(
            pixel,
            options: .parameters(subscriptionDataReporter?.mergeRandomizedParameters(for: .origin(origin), with: parameters) ?? parameters)
        )
    }

}

extension NSNotification.Name {
    /// A purchase started a new subscription. Unlike `.userDidPurchaseSubscription`, plan changes and restores of an
    /// existing subscription don't post it.
    static let userDidStartNewSubscription = Notification.Name("com.duckduckgo.subscription.userDidStartNewSubscription")
}
