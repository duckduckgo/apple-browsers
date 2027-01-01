//
//  SubscriptionPixel.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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
import PixelKit
import Networking
import Subscription

/// Why a purchase that should have gotten onboarding never launched the flow.
/// This is telemetry only
enum SubscriptionOnboardingLaunchFailureReason: String {
    /// `SubscriptionFlowView` has no onboarding key-value store to read a persistor from.
    case missingPersistor
    /// The checklist came back empty — something is wrong with the entitlement read
    case emptyChecklist
    /// The screen meant to present onboarding was already presenting something else, or was no longer
    /// attached to a window, at the moment the cover tried to present.
    case notPresentable
}

enum SubscriptionCancellationEntry: String {
    case cancellation
    case manage
}

enum SubscriptionDaysSincePurchaseBucket: String, Codable {
    case d1
    case d2To7 = "d2_7"
    case d8To30 = "d8_30"
    case d31Plus = "d31_plus"
}

enum SubscriptionUndoCancellationMethod: String, Codable {
    case inApp = "in_app"
    case store
}

enum SubscriptionPixel: PixelKit.Event {
    /// This pixel signature is non-standard and not aligned to the current PixelKit defaults. This policy freezes the signature by not sending the platform marker suffix.
    var platformSuffixPolicy: PixelKitPlatformSuffixPolicy {
        switch self {
        case .subscriptionOnboardingStepClosed,
                .subscriptionCancellationCancelClick,
                .subscriptionCancellationAppStoreCancelled,
                .subscriptionCancellationFlowLoadFailure,
                .subscriptionCancellationFeatureInfoFailure,
                .subscriptionWithdrawalWithdrawClick,
                .subscriptionWithdrawalDialogShown,
                .subscriptionWithdrawalConfirmClick,
                .subscriptionWithdrawalKeepClick,
                .subscriptionWithdrawalFailure,
                .subscriptionWithdrawalEligibilityFailure,
                .subscriptionNotificationsDeniedDialogNotNowClick,
                .subscriptionNotificationsDeniedDialogOpenSettingsClick,
                .subscriptionNotificationsDeniedDialogSettingsReturn,
                .subscriptionNotificationsDeniedDialogPresentationFailure,
                .subscriptionStripePurchaseSuccess,
                .subscriptionStripePlanChangeSuccess,
                .subscriptionStripeCheckoutOpened,
                .subscriptionSettingsUndoCancellationShown,
                .subscriptionSettingsUndoCancellationClick,
                .subscriptionSettingsUndoCancellationSuccess,
                .subscriptionSettingsUndoCancellationFailure:
            return .standard
        default:
            return .legacyOmitted
        }
    }

    // Subscription
    case subscriptionActive
    // Auth
    case subscriptionInvalidRefreshTokenDetected(SubscriptionPixelHandler.Source)
    case subscriptionInvalidRefreshTokenSignedOut
    case subscriptionInvalidRefreshTokenRecovered(TokenRecoveryMethod?)
    case subscriptionAuthV2GetTokensError(AuthTokensCachePolicy, SubscriptionPixelHandler.Source, Error)
    // Pending Transaction
    case subscriptionPurchaseSuccessAfterPendingTransaction(SubscriptionPixelHandler.Source)
    case subscriptionPendingTransactionApproved(SubscriptionPixelHandler.Source)
    // KeychainManager
    case subscriptionKeychainManagerDataAddedToTheBacklog(SubscriptionPixelHandler.Source, tokenType: SubscriptionKeychainTokenType?)
    case subscriptionKeychainManagerDeallocatedWithBacklog(SubscriptionPixelHandler.Source, tokenType: SubscriptionKeychainTokenType?)
    case subscriptionKeychainManagerDataWroteFromBacklog(SubscriptionPixelHandler.Source, tokenType: SubscriptionKeychainTokenType?)
    case subscriptionKeychainManagerFailedToWriteDataFromBacklog(SubscriptionPixelHandler.Source, tokenType: SubscriptionKeychainTokenType?)
    // VPN Subscription Funnel Entry Points
    case subscriptionVPNToolbarImpression(isSubscriptionActive: Bool?)
    case subscriptionVPNToolbarClick(isSubscriptionActive: Bool?)
    case subscriptionVPNAddressBarImpression(isSubscriptionActive: Bool?)
    case subscriptionVPNAddressBarClick(isSubscriptionActive: Bool?)
    case subscriptionVPNWidgetClick
    case subscriptionVPNShortcutClick
    case subscriptionVPNNotificationClick
    // Subscription Onboarding Flow
    case subscriptionOnboardingStepShown(step: String, entryPoint: String)
    case subscriptionOnboardingStepCompleted(step: String, entryPoint: String)
    case subscriptionOnboardingStepSkipped(step: String, entryPoint: String)
    case subscriptionOnboardingStepClosed(step: String, entryPoint: String)
    case subscriptionOnboardingConnectionInfoFailure(Error)
    case subscriptionOnboardingAIModelsFailure(Error)
    case subscriptionOnboardingSubscriptionFailure(Error)
    case subscriptionOnboardingLaunchFailure(SubscriptionOnboardingLaunchFailureReason)
    // Subscription Cancellation Flow
    case subscriptionCancellationCancelClick
    case subscriptionCancellationAppStoreCancelled(entry: SubscriptionCancellationEntry, isTrial: Bool, daysSincePurchase: SubscriptionDaysSincePurchaseBucket)
    case subscriptionCancellationFlowLoadFailure(Error)
    case subscriptionCancellationFeatureInfoFailure(entitlement: SubscriptionEntitlement)
    // Subscription Withdrawal
    case subscriptionWithdrawalWithdrawClick
    case subscriptionWithdrawalDialogShown
    case subscriptionWithdrawalConfirmClick
    case subscriptionWithdrawalKeepClick
    case subscriptionWithdrawalFailure(Error)
    case subscriptionWithdrawalEligibilityFailure(Error)
    // Notifications Denied Dialog
    case subscriptionNotificationsDeniedDialogNotNowClick
    case subscriptionNotificationsDeniedDialogOpenSettingsClick
    case subscriptionNotificationsDeniedDialogSettingsReturn(notificationsPermission: String)
    case subscriptionNotificationsDeniedDialogPresentationFailure
    // Stripe
    case subscriptionStripePurchaseSuccess
    case subscriptionStripePlanChangeSuccess
    case subscriptionStripeCheckoutOpened
    // Subscription Undo Cancellation
    case subscriptionSettingsUndoCancellationShown(isTrial: Bool)
    case subscriptionSettingsUndoCancellationClick(isTrial: Bool)
    case subscriptionSettingsUndoCancellationSuccess(isTrial: Bool, method: SubscriptionUndoCancellationMethod)
    case subscriptionSettingsUndoCancellationFailure(error: Error)

    var name: String {
        switch self {
        case .subscriptionActive: return "m_privacy-pro_app_subscription_active"
            // Auth
        case .subscriptionInvalidRefreshTokenDetected: return "m_privacy-pro_auth_invalid_refresh_token_detected"
        case .subscriptionInvalidRefreshTokenSignedOut: return "m_privacy-pro_auth_invalid_refresh_token_signed_out"
        case .subscriptionInvalidRefreshTokenRecovered: return "m_privacy-pro_auth_invalid_refresh_token_recovered"
        case .subscriptionAuthV2GetTokensError: return "m_privacy-pro_auth_v2_get_tokens_error"
        case .subscriptionPurchaseSuccessAfterPendingTransaction: return "m_privacy-pro_purchase_success_after_pending_transaction"
        case .subscriptionPendingTransactionApproved: return "m_privacy-pro_app_subscription-purchase_pending_transaction_approved"
            // KeychainManager
        case .subscriptionKeychainManagerDataAddedToTheBacklog: return "m_privacy-pro_keychain_manager_data_added_to_backlog"
        case .subscriptionKeychainManagerDeallocatedWithBacklog: return "m_privacy-pro_keychain_manager_deallocated_with_backlog"
        case .subscriptionKeychainManagerDataWroteFromBacklog: return "m_privacy-pro_keychain_manager_data_wrote_from_backlog"
        case .subscriptionKeychainManagerFailedToWriteDataFromBacklog: return "m_privacy-pro_keychain_manager_failed_to_write_data_from_backlog"
            // VPN Subscription Funnel Entry Points
        case .subscriptionVPNToolbarImpression: return "subscription_vpn_toolbar_impression"
        case .subscriptionVPNToolbarClick: return "subscription_vpn_toolbar_click"
        case .subscriptionVPNAddressBarImpression: return "subscription_vpn_address-bar_impression"
        case .subscriptionVPNAddressBarClick: return "subscription_vpn_address-bar_click"
        case .subscriptionVPNWidgetClick: return "subscription_vpn_widget_click"
        case .subscriptionVPNShortcutClick: return "subscription_vpn_shortcut_click"
        case .subscriptionVPNNotificationClick: return "subscription_vpn_notification_click"
            // Subscription Onboarding Flow
        case .subscriptionOnboardingStepShown(let step, _): return "subscription_onboarding_step_shown_\(step)"
        case .subscriptionOnboardingStepCompleted(let step, _): return "subscription_onboarding_step_completed_\(step)"
        case .subscriptionOnboardingStepSkipped(let step, _): return "subscription_onboarding_step_skipped_\(step)"
        case .subscriptionOnboardingStepClosed(let step, _): return "subscription_onboarding_step_closed_\(step)"
        case .subscriptionOnboardingConnectionInfoFailure: return "subscription_onboarding_connection-info_failure"
        case .subscriptionOnboardingAIModelsFailure: return "subscription_onboarding_ai-models_failure"
        case .subscriptionOnboardingSubscriptionFailure: return "subscription_onboarding_subscription_failure"
        case .subscriptionOnboardingLaunchFailure: return "subscription_onboarding_post_purchase_launch_failure"
            // Subscription Cancellation Flow
        case .subscriptionCancellationCancelClick: return "subscription_cancellation_cancel_click"
        case .subscriptionCancellationAppStoreCancelled: return "subscription_cancellation_app_store_cancelled"
        case .subscriptionCancellationFlowLoadFailure: return "subscription_cancellation_flow_load_failure"
        case .subscriptionCancellationFeatureInfoFailure: return "subscription_cancellation_feature-info_failure"
            // Subscription Withdrawal
        case .subscriptionWithdrawalWithdrawClick: return "subscription_withdrawal_withdraw_click"
        case .subscriptionWithdrawalDialogShown: return "subscription_withdrawal_dialog_shown"
        case .subscriptionWithdrawalConfirmClick: return "subscription_withdrawal_confirm_click"
        case .subscriptionWithdrawalKeepClick: return "subscription_withdrawal_keep_click"
        case .subscriptionWithdrawalFailure: return "subscription_withdrawal_failure"
        case .subscriptionWithdrawalEligibilityFailure: return "subscription_withdrawal_eligibility_failure"
            // Notifications Denied Dialog
        case .subscriptionNotificationsDeniedDialogNotNowClick: return "subscription_notifications-denied-dialog_not-now_click"
        case .subscriptionNotificationsDeniedDialogOpenSettingsClick: return "subscription_notifications-denied-dialog_open-settings_click"
        case .subscriptionNotificationsDeniedDialogSettingsReturn: return "subscription_notifications-denied-dialog_settings_return"
        case .subscriptionNotificationsDeniedDialogPresentationFailure: return "subscription_notifications-denied-dialog_presentation_failure"
            // Stripe
        case .subscriptionStripePurchaseSuccess: return "subscription_stripe-purchase_success"
        case .subscriptionStripePlanChangeSuccess: return "subscription_stripe-plan-change_success"
        case .subscriptionStripeCheckoutOpened: return "subscription_stripe-checkout_opened"
            // Subscription Undo Cancellation
        case .subscriptionSettingsUndoCancellationShown: return "subscription_settings_undo_cancellation_shown"
        case .subscriptionSettingsUndoCancellationClick: return "subscription_settings_undo_cancellation_click"
        case .subscriptionSettingsUndoCancellationSuccess: return "subscription_settings_undo_cancellation_success"
        case .subscriptionSettingsUndoCancellationFailure: return "subscription_settings_undo_cancellation_failure"
        }
    }

    private struct SubscriptionPixelsDefaults {
        static let policyCacheKey = "policycache"
        static let sourceKey = "source"
        static let tokenTypeKey = "token_type"
        static let platformKey = "platform"
        static let vpnSubscriptionActiveKey = "vpnSubscriptionActive"
        static let entryPointKey = "entry_point"
        static let reasonKey = "reason"
        static let entitlementKey = "entitlement"
        static let entryKey = "entry"
        static let freeTrialKey = "free_trial"
        static let daysSincePurchaseKey = "days_since_purchase"
        static let recoveryMethodKey = "recovery_method"
        static let notificationsPermissionKey = "notifications_permission"
        static let methodKey = "method"
    }

    private static func vpnSubscriptionActiveValue(_ isSubscriptionActive: Bool?) -> String {
        guard let isSubscriptionActive else {
            return "no_subscription"
        }
        return String(isSubscriptionActive)
    }

    var parameters: [String: String]? {
        switch self {
        case .subscriptionInvalidRefreshTokenDetected(let source),
                .subscriptionPurchaseSuccessAfterPendingTransaction(let source),
                .subscriptionPendingTransactionApproved(let source):
            return [SubscriptionPixelsDefaults.sourceKey: source.rawValue]
        case .subscriptionKeychainManagerDataAddedToTheBacklog(let source, let tokenType),
                .subscriptionKeychainManagerDeallocatedWithBacklog(let source, let tokenType),
                .subscriptionKeychainManagerDataWroteFromBacklog(let source, let tokenType),
                .subscriptionKeychainManagerFailedToWriteDataFromBacklog(let source, let tokenType):
            var parameters = [SubscriptionPixelsDefaults.sourceKey: source.rawValue]
            parameters[SubscriptionPixelsDefaults.tokenTypeKey] = tokenType?.rawValue
            return parameters
        case .subscriptionInvalidRefreshTokenRecovered(let method):
            return method.map { [SubscriptionPixelsDefaults.recoveryMethodKey: $0.rawValue] }
        case .subscriptionAuthV2GetTokensError(let policy, let source, _):
            return [SubscriptionPixelsDefaults.policyCacheKey: policy.description,
                    SubscriptionPixelsDefaults.sourceKey: source.rawValue]
        case .subscriptionVPNToolbarImpression(let isSubscriptionActive),
                .subscriptionVPNToolbarClick(let isSubscriptionActive),
                .subscriptionVPNAddressBarImpression(let isSubscriptionActive),
                .subscriptionVPNAddressBarClick(let isSubscriptionActive):
            return [SubscriptionPixelsDefaults.vpnSubscriptionActiveKey: Self.vpnSubscriptionActiveValue(isSubscriptionActive)]
        case .subscriptionOnboardingStepShown(_, let entryPoint),
                .subscriptionOnboardingStepCompleted(_, let entryPoint),
                .subscriptionOnboardingStepSkipped(_, let entryPoint),
                .subscriptionOnboardingStepClosed(_, let entryPoint):
            return [SubscriptionPixelsDefaults.entryPointKey: entryPoint]
        case .subscriptionOnboardingLaunchFailure(let reason):
            return [SubscriptionPixelsDefaults.reasonKey: reason.rawValue]
        case .subscriptionCancellationFeatureInfoFailure(let entitlement):
            return [SubscriptionPixelsDefaults.entitlementKey: entitlement.rawValue]
        case .subscriptionCancellationAppStoreCancelled(let entry, let isTrial, let daysSincePurchase):
            return [SubscriptionPixelsDefaults.entryKey: entry.rawValue,
                    SubscriptionPixelsDefaults.freeTrialKey: String(isTrial),
                    SubscriptionPixelsDefaults.daysSincePurchaseKey: daysSincePurchase.rawValue]
        case .subscriptionNotificationsDeniedDialogSettingsReturn(let notificationsPermission):
            return [SubscriptionPixelsDefaults.notificationsPermissionKey: notificationsPermission]
        case .subscriptionSettingsUndoCancellationShown(let isTrial),
                .subscriptionSettingsUndoCancellationClick(let isTrial):
            return [SubscriptionPixelsDefaults.freeTrialKey: String(isTrial)]
        case .subscriptionSettingsUndoCancellationSuccess(let isTrial, let method):
            return [SubscriptionPixelsDefaults.freeTrialKey: String(isTrial),
                    SubscriptionPixelsDefaults.methodKey: method.rawValue]
        default:
            return nil
        }
    }

    var standardParameters: [PixelKitStandardParameter]? {
        switch self {
        case .subscriptionActive,
                .subscriptionInvalidRefreshTokenDetected,
                .subscriptionInvalidRefreshTokenSignedOut,
                .subscriptionInvalidRefreshTokenRecovered,
                .subscriptionAuthV2GetTokensError,
                .subscriptionPurchaseSuccessAfterPendingTransaction,
                .subscriptionPendingTransactionApproved,
                .subscriptionKeychainManagerDataAddedToTheBacklog,
                .subscriptionKeychainManagerDeallocatedWithBacklog,
                .subscriptionKeychainManagerDataWroteFromBacklog,
                .subscriptionKeychainManagerFailedToWriteDataFromBacklog,
                .subscriptionVPNToolbarImpression,
                .subscriptionVPNToolbarClick,
                .subscriptionVPNAddressBarImpression,
                .subscriptionVPNAddressBarClick,
                .subscriptionVPNWidgetClick,
                .subscriptionVPNShortcutClick,
                .subscriptionVPNNotificationClick,
                .subscriptionOnboardingStepShown,
                .subscriptionOnboardingStepCompleted,
                .subscriptionOnboardingStepSkipped,
                .subscriptionOnboardingStepClosed,
                .subscriptionOnboardingConnectionInfoFailure,
                .subscriptionOnboardingAIModelsFailure,
                .subscriptionOnboardingSubscriptionFailure,
                .subscriptionOnboardingLaunchFailure,
                .subscriptionCancellationCancelClick,
                .subscriptionCancellationAppStoreCancelled,
                .subscriptionCancellationFlowLoadFailure,
                .subscriptionCancellationFeatureInfoFailure,
                .subscriptionWithdrawalWithdrawClick,
                .subscriptionWithdrawalDialogShown,
                .subscriptionWithdrawalConfirmClick,
                .subscriptionWithdrawalKeepClick,
                .subscriptionWithdrawalFailure,
                .subscriptionWithdrawalEligibilityFailure,
                .subscriptionNotificationsDeniedDialogNotNowClick,
                .subscriptionNotificationsDeniedDialogOpenSettingsClick,
                .subscriptionNotificationsDeniedDialogSettingsReturn,
                .subscriptionNotificationsDeniedDialogPresentationFailure,
                .subscriptionStripePurchaseSuccess,
                .subscriptionStripePlanChangeSuccess,
                .subscriptionStripeCheckoutOpened,
                .subscriptionSettingsUndoCancellationShown,
                .subscriptionSettingsUndoCancellationClick,
                .subscriptionSettingsUndoCancellationSuccess,
                .subscriptionSettingsUndoCancellationFailure:
            return [.pixelSource]
        }
    }
}

/// The AuthV2 backup token pixels: restores from the backup, its renewal and its keychain item.
enum SubscriptionBackupTokenPixel: PixelKit.Event {
    /// The backup restored the session, in a recovery with the associated trigger.
    case restored(TokenRecoveryTrigger)
    /// A backup restore was tried, in a recovery with the associated trigger, and failed or was discarded.
    case restoreFailed(TokenRecoveryTrigger, BackupRestoreFailureReason, Error)
    /// A new backup was stored after a refresh.
    case renewed
    /// Renewing the backup failed.
    case renewalFailed(Error)
    /// Reading, writing or deleting the backup's keychain item failed, during the client action given, or nil when the keychain storage
    /// found the problem on its own.
    case keychainError(TokenBackupAction?, TokenBackupStorageOperation, Error)

    private static let triggerKey = "trigger"
    private static let reasonKey = "reason"
    private static let actionKey = "action"
    private static let operationKey = "operation"

    var name: String {
        switch self {
        case .restored: return "subscription_auth-backup_restored"
        case .restoreFailed: return "subscription_auth-backup_restore_failed"
        case .renewed: return "subscription_auth-backup_renewed"
        case .renewalFailed: return "subscription_auth-backup_renewal_failed"
        case .keychainError: return "subscription_auth-backup_keychain_error"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .restored(let trigger):
            return [Self.triggerKey: trigger.rawValue]
        case .restoreFailed(let trigger, let reason, _):
            return [Self.triggerKey: trigger.rawValue, Self.reasonKey: reason.rawValue]
        case .keychainError(let action, let operation, _):
            return [Self.actionKey: action?.rawValue ?? "none", Self.operationKey: operation.rawValue]
        case .renewed, .renewalFailed:
            return nil
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }
}

/// The AuthV2 token recovery pixels that aren't about a single recovery method.
enum SubscriptionTokenRecoveryPixel: PixelKit.Event {
    /// The refresh was rejected again right after a successful recovery, so the recovery was deferred.
    case deferred

    var name: String {
        switch self {
        case .deferred: return "subscription_auth-recovery_deferred"
        }
    }

    var parameters: [String: String]? { nil }

    var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }
}

// This is a separate definition in order to get the correct platform and form factor suffixes, which the subscription pixels above do not have.
enum SubscriptionAutomaticSignOutPixel: PixelKit.Event {
    /// This pixel signature is non-standard and not aligned to the current PixelKit defaults. This policy freezes the signature to a legacy, and incorrect, suffix ordering.
    var platformSuffixPolicy: PixelKitPlatformSuffixPolicy { .legacyBeforeFrequencySuffix }

    case automaticSignOut(SubscriptionAutomaticSignOutPixelData, SubscriptionPixelHandler.Source, Error)

    private static let sourceKey = "source"

    var namePrefix: PixelKitNamePrefix { .none }

    var name: String {
        switch self {
        case .automaticSignOut: return "m_privacy-pro_auth_account_automatically_signed_out"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .automaticSignOut(let data, let source, _):
            var parameters = data.parameters
            parameters[Self.sourceKey] = source.rawValue
            return parameters
        }
    }

    var standardParameters: [PixelKitStandardParameter]? {
        switch self {
        case .automaticSignOut: return [.pixelSource]
        }
    }
}

// A separate definition so the name stays byte-identical to the other platforms': `SubscriptionPixel`
// above omits the platform marker, which this pixel's siblings (`app-settings_vpn_click` and friends)
// carry.
enum SubscriptionPartnershipsHubPixel: PixelKit.Event {
    /// Fired when the user taps Subscriber Offers in the DuckDuckGo Subscription section of Settings.
    case subscriberOffersSettingsClick

    /// The name is already fully qualified: it is shared verbatim with Android and Windows, which is
    /// also why it keeps the `m_` prefix and the `partner-benefits` segment that predate the
    /// "Subscriber Offers" rename.
    var namePrefix: PixelKitNamePrefix { .none }

    var name: String {
        switch self {
        case .subscriberOffersSettingsClick: return "m_privacy-pro_app-settings_partner-benefits_click"
        }
    }

    var parameters: [String: String]? { nil }

    var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }
}
