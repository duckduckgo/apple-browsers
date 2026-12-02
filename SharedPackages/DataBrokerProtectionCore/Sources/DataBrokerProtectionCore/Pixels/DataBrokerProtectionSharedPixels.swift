//
//  DataBrokerProtectionSharedPixels.swift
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

import Foundation
import PixelKit
import Common

public enum ErrorCategory: Equatable {
    case networkError
    case validationError
    case clientError(httpCode: Int)
    case serverError(httpCode: Int)
    case databaseError(domain: String, code: Int)
    case unclassified

    public var toString: String {
        switch self {
        case .networkError: return "network-error"
        case .validationError: return "validation-error"
        case .unclassified: return "unclassified"
        case .clientError(let httpCode): return "client-error-\(httpCode)"
        case .serverError(let httpCode): return "server-error-\(httpCode)"
        case .databaseError(let domain, let code): return "database-error-\(domain)-\(code)"
        }
    }
}

public enum DataBrokerProtectionSharedPixels {

    public enum ChallengeResolution: String {
        case unassisted
        case assisted
        case unknown
    }

    public enum ChallengeFailureStage: String {
        case noClick = "no_click"
        case afterClick = "after_click"
    }

    public struct Consts {
        public static let dataBrokerParamKey = "data_broker"
        public static let dataBrokerVersionKey = "broker_version"
        public static let challengeResolutionKey = "resolution"
        public static let isChallengeSolverEnabledKey = "is_solver_enabled"
        public static let appVersionParamKey = "app_version"
        public static let attemptIdParamKey = "attempt_id"
        public static let durationParamKey = "duration"
        public static let awakeDurationParamKey = "awake_duration"
        public static let bundleIDParamKey = "bundle_id"
        public static let vpnConnectionStateParamKey = "vpn_connection_state"
        public static let vpnBypassStatusParamKey = "vpn_bypass"
        public static let stageKey = "stage"
        public static let matchesFoundKey = "num_found"
        public static let triesKey = "tries"
        public static let errorCategoryKey = "error_category"
        public static let errorDetailsKey = "error_details"
        public static let errorDomainKey = "error_domain"
        public static let pattern = "pattern"
        public static let isParent = "is_parent"
        public static let parentKey = "parent"
        public static let actionIDKey = "action_id"
        public static let stepTypeKey = "stepType"
        public static let environmentKey = "environment"
        public static let subscribedKey = "subscribed"
        public static let httpCode = "http_code"
        public static let backendServiceCallSite = "backend_service_callsite"
        public static let isImmediateOperation = "is_manual_scan"
        public static let durationInMs = "duration_in_ms"
        public static let profileQueries = "profile_queries"
        public static let hasError = "has_error"
        public static let brokerURL = "broker_url"
        public static let attemptNumber = "attempt_number"
        public static let linkAgeMs = "link_age_ms"
        public static let status = "status"
        public static let errorCode = "error_code"
        public static let optOutSubmitSuccessRate = "optout_submit_success_rate"
        public static let childParentRecordDifference = "child-parent-record-difference"
        public static let calculatedOrphanedRecords = "calculated-orphaned-records"
        public static let actionTypeKey = "action_type"
        public static let userAssistedKey = "user_assisted"
        public static let keystoreField = "keystore_field"
        public static let started = "num_started"
        public static let orphaned = "num_orphaned"
        public static let completed = "num_completed"
        public static let terminated = "num_terminated"
        public static let durationMinMs = "duration_min_ms"
        public static let durationMaxMs = "duration_max_ms"
        public static let durationMedianMs = "duration_median_ms"
        public static let numTotal = "num_total"
        public static let numStalled = "num_stalled"
        public static let totalByBroker = "total_by_broker"
        public static let stalledByBroker = "stalled_by_broker"
        public static let needBackgroundAppRefresh = "need_background_app_refresh"
        public static let jsFile = "jsFile"
        public static let source = "source"
        public static let sourceDBP = "dbp"
        public static let dataBrokerJsonFileKey = "data_broker_json_file"
        public static let reasonParamKey = "reason"
        public static let removedAtParamKey = "removed_at"
        public static let isAuthenticated = "isAuthenticated"
        public static let isFreeScan = "free_scan"
        public static let isSilentFailure = "isSilentFailure"
    }

    case httpError(error: Error, code: Int, dataBroker: String, version: String, isFreeScan: Bool?)
    case actionFailedError(error: Error, actionId: String, message: String, dataBroker: String, version: String, stepType: StepType?, dataBrokerParent: String?, isFreeScan: Bool?, isSilentFailure: Bool)
    case otherError(error: Error, dataBroker: String, version: String, isFreeScan: Bool?)
    case databaseError(error: Error, functionOccurredIn: String)
    case cocoaError(error: Error, functionOccurredIn: String)
    case miscError(error: Error, functionOccurredIn: String)
    case secureVaultInitError(error: Error)
    case secureVaultKeyStoreReadError(error: Error, field: String, serviceName: String)
    case secureVaultKeyStoreUpdateError(error: Error)
    case secureVaultError(error: Error)
    case secureVaultDatabaseRecreated
    case failedToOpenDatabase(error: Error)
    case parentChildMatches(parent: String, child: String, value: Int)

    // Stage Pixels
    case optOutStart(dataBroker: String, attemptId: UUID, parent: String)

    // Process Pixels
    case optOutSubmitSuccess(dataBroker: String, attemptId: UUID, duration: Double, awakeDuration: Double, tries: Int, parent: String, emailPattern: String?, vpnConnectionState: String, vpnBypassStatus: String)
    case optOutSuccess(dataBroker: String, attemptId: UUID, duration: Double, parent: String, brokerType: DataBrokerHierarchy, vpnConnectionState: String, vpnBypassStatus: String)
    case optOutFailure(dataBroker: String, dataBrokerVersion: String, attemptId: UUID, duration: Double, awakeDuration: Double, parent: String, errorCategory: String, errorDetails: String, stage: String, tries: Int, emailPattern: String?, actionId: String, actionType: String, vpnConnectionState: String, vpnBypassStatus: String)

    // Scan/Search pixels
#if os(iOS)
    case scanStarted(dataBroker: String)
#endif
    case scanSuccess(dataBroker: String, matchesFound: Int, duration: Double, awakeDuration: Double, tries: Int, isImmediateOperation: Bool, vpnConnectionState: String, vpnBypassStatus: String, parent: String, isAuthenticated: Bool, isFreeScan: Bool?)
    case scanNoResults(dataBroker: String, dataBrokerVersion: String, duration: Double, awakeDuration: Double, tries: Int, isImmediateOperation: Bool, vpnConnectionState: String, vpnBypassStatus: String, parent: String, actionID: String, actionType: String, isAuthenticated: Bool, isFreeScan: Bool?)
    case scanError(dataBroker: String, dataBrokerVersion: String, duration: Double, awakeDuration: Double, category: String, details: String, isImmediateOperation: Bool, vpnConnectionState: String, vpnBypassStatus: String, parent: String, actionId: String, actionType: String, isAuthenticated: Bool, isFreeScan: Bool?)
    case scanStage(dataBroker: String, dataBrokerVersion: String, tries: Int, parent: String, actionId: String, actionType: String, isFreeScan: Bool?)

    // Stage Pixels
    case optOutEmailGenerate(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutCaptchaParse(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutCaptchaSend(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutCaptchaSolve(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutSubmit(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutEmailReceive(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutEmailConfirm(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutEmailGetData(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutValidate(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutFillForm(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutConditionFound(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutConditionNotFound(dataBroker: String, attemptId: UUID, duration: Double, dataBrokerVersion: String, tries: Int, parent: String, actionId: String)
    case optOutFinish(dataBroker: String, attemptId: UUID, duration: Double, parent: String)

    // engagement
    case dailyActiveUser(isAuthenticated: Bool, needBackgroundAppRefresh: Bool?, isFreeScan: Bool?)
    case weeklyActiveUser(isAuthenticated: Bool, isFreeScan: Bool?)
    case monthlyActiveUser(isAuthenticated: Bool, isFreeScan: Bool?)

    // user interaction (PIR dashboard presentations)
    case dailyInteractedUser(isAuthenticated: Bool, isFreeScan: Bool?)
    case weeklyInteractedUser(isAuthenticated: Bool, isFreeScan: Bool?)
    case monthlyInteractedUser(isAuthenticated: Bool, isFreeScan: Bool?)

    // dashboard opens
    case dashboardOpen(isAuthenticated: Bool, isFreeScan: Bool?)

    // first scan
    case firstScan(isAuthenticated: Bool, isFreeScan: Bool?)

    // freemium → paid upsell
    case freemiumUpsell

    // Challenge baseline pixels
    case mainFrameChallengeDetected(dataBroker: String, brokerVersion: String, isSolverEnabled: Bool)
    case challengeClearanceObserved(dataBroker: String, brokerVersion: String, resolution: ChallengeResolution, isSolverEnabled: Bool)
    case challengeSolved(dataBroker: String, brokerVersion: String, resolution: ChallengeResolution)
    case challengeFailed(dataBroker: String, brokerVersion: String, stage: ChallengeFailureStage)

    // events
    case weeklyReportBackgroundTaskSession(started: Int, orphaned: Int, completed: Int, terminated: Int, durationMinMs: Double, durationMaxMs: Double, durationMedianMs: Double, isAuthenticated: Bool)
    case weeklyReportStalledScans(numTotal: Int, numStalled: Int, totalByBroker: String, stalledByBroker: String, isAuthenticated: Bool)
    case weeklyReportStalledOptOuts(numTotal: Int, numStalled: Int, totalByBroker: String, stalledByBroker: String, isAuthenticated: Bool)
    case scanningEventNewMatch(dataBrokerURL: String)
    case scanningEventReAppearance(dataBrokerURL: String)

    // Additional opt out metrics
    case optOutJobAt7DaysConfirmed(dataBroker: String)
    case optOutJobAt7DaysUnconfirmed(dataBroker: String)
    case optOutJobAt14DaysConfirmed(dataBroker: String)
    case optOutJobAt14DaysUnconfirmed(dataBroker: String)
    case optOutJobAt21DaysConfirmed(dataBroker: String)
    case optOutJobAt21DaysUnconfirmed(dataBroker: String)
    case optOutJobAt42DaysConfirmed(dataBroker: String)
    case optOutJobAt42DaysUnconfirmed(dataBroker: String)

    // Backend service errors
    case generateEmailHTTPErrorDaily(statusCode: Int, environment: String)
    case emptyAccessTokenDaily(environment: String, callSite: BackendServiceCallSite, dataBroker: String?, brokerVersion: String?)

    // Initial scans pixels
    // https://app.asana.com/0/1204006570077678/1206981742767458/f
    case initialScanTotalDuration(duration: Double, profileQueries: Int, isFreeScan: Bool?)
    case initialScanSiteLoadDuration(duration: Double, hasError: Bool, brokerURL: String, isFreeScan: Bool?)
    case initialScanPostLoadingDuration(duration: Double, hasError: Bool, brokerURL: String, isFreeScan: Bool?)
    case initialScanPreStartDuration(duration: Double)

    // Custom stats
    case customDataBrokerStatsOptoutSubmit(dataBrokerURL: String, optOutSubmitSuccessRate: Double)
    case customGlobalStatsOptoutSubmit(optOutSubmitSuccessRate: Double)
    case weeklyChildBrokerOrphanedOptOuts(dataBrokerURL: String, childParentRecordDifference: Int, calculatedOrphanedRecords: Int, isAuthenticated: Bool)

    // UserScript
    case userScriptLoadJSFailed(jsFile: String, error: Error)

    // Email confirmation decoupling
    case serviceEmailConfirmationLinkClientReceived(dataBrokerURL: String, brokerVersion: String, linkAgeMs: Double)
    case serviceEmailConfirmationLinkBackendStatusError(dataBrokerURL: String, brokerVersion: String, status: String, errorCode: String?)
    case optOutStageSubmitAwaitingEmailConfirmation(dataBrokerURL: String, brokerVersion: String, attemptId: UUID, actionId: String, duration: Double, tries: Int)
    case serviceEmailConfirmationAttemptStart(dataBrokerURL: String, brokerVersion: String, attemptNumber: Int, attemptId: UUID, actionId: String?)
    case serviceEmailConfirmationAttemptSuccess(dataBrokerURL: String, brokerVersion: String, attemptNumber: Int, duration: Double, attemptId: UUID, actionId: String?)
    case serviceEmailConfirmationAttemptFailure(dataBrokerURL: String, brokerVersion: String, attemptNumber: Int, duration: Double, attemptId: UUID, actionId: String?)
    case serviceEmailConfirmationMaxRetriesExceeded(dataBrokerURL: String, brokerVersion: String, attemptId: UUID, actionId: String?)
    case serviceEmailConfirmationJobSuccess(dataBrokerURL: String, brokerVersion: String)

    // Broker update pixels
    case updateDataBrokersSuccess(dataBrokerFileName: String, removedAt: Int64?, isFreeScan: Bool?)
    case updateDataBrokersFailure(dataBrokerFileName: String, removedAt: Int64?, isFreeScan: Bool?, error: Error)
    case bundleVerificationFailure(reason: BrokerBundleVerificationError)
    case bundleVerificationSuccess
}

extension DataBrokerProtectionSharedPixels: PixelKit.Event {
    /// This pixel signature is non-standard and not aligned to the current PixelKit defaults. This policy freezes the signature by not sending the platform marker suffix.
    public var platformSuffixPolicy: PixelKitPlatformSuffixPolicy { .legacyOmitted }

    // Select errors explicitly so reflection cannot pick up metric values as errors.
    public var error: NSError? {
        switch self {
        case .httpError(let error, _, _, _, _),
                .actionFailedError(let error, _, _, _, _, _, _, _, _),
                .otherError(let error, _, _, _),
                .databaseError(let error, _),
                .cocoaError(let error, _),
                .miscError(let error, _),
                .secureVaultInitError(let error),
                .secureVaultKeyStoreReadError(let error, _, _),
                .secureVaultKeyStoreUpdateError(let error),
                .secureVaultError(let error),
                .failedToOpenDatabase(let error),
                .userScriptLoadJSFailed(_, let error),
                .updateDataBrokersFailure(_, _, _, let error):
            return error as NSError
        case .bundleVerificationFailure(let reason):
            return reason as NSError
        default:
            return nil
        }
    }

    public var name: String {
        switch self {
        case .parentChildMatches: return "dbp_parent-child-broker-matches"
            // SLO and SLI Pixels: https://app.asana.com/0/1203581873609357/1205337273100857/f
            // Stage Pixels
        case .optOutStart: return "dbp_optout_stage_start"
        case .optOutEmailGenerate: return "dbp_optout_stage_email-generate"
        case .optOutCaptchaParse: return "dbp_optout_stage_captcha-parse"
        case .optOutCaptchaSend: return "dbp_optout_stage_captcha-send"
        case .optOutCaptchaSolve: return "dbp_optout_stage_captcha-solve"
        case .optOutSubmit: return "dbp_optout_stage_submit"
        case .optOutEmailReceive: return "dbp_optout_stage_email-receive"
        case .optOutEmailConfirm: return "dbp_optout_stage_email-confirm"
        case .optOutEmailGetData: return "dbp_optout_stage_email-get-data"
        case .optOutValidate: return "dbp_optout_stage_validate"
        case .optOutFillForm: return "dbp_optout_stage_fill-form"
        case .optOutConditionFound: return "dbp_optout_stage_condition-found"
        case .optOutConditionNotFound: return "dbp_optout_stage_condition-not-found"
        case .optOutFinish: return "dbp_optout_stage_finish"

            // Process Pixels
        case .optOutSubmitSuccess: return "dbp_optout_process_submit-success"
        case .optOutSuccess: return "dbp_optout_process_success"
        case .optOutFailure: return "dbp_optout_process_failure"

            // Scan/Search pixels: https://app.asana.com/0/1203581873609357/1205337273100855/f
#if os(iOS)
        case .scanStarted: return "dbp_scan_started"
#endif
        case .scanSuccess: return "dbp_search_stage_main_status_success"
        case .scanNoResults: return "dbp_search_stage_main_status_no_results"
        case .scanError: return "dbp_search_stage_main_status_error"
        case .scanStage: return "dbp_scan_stage"

            // Debug Pixels
        case .httpError: return "dbp_data_broker_http_error"
        case .actionFailedError: return "dbp_data_broker_action-failed_error"
        case .otherError: return "dbp_data_broker_other_error"
        case .databaseError: return "dbp_data_broker_database_error"
        case .cocoaError: return "dbp_data_broker_cocoa_error"
        case .miscError: return "dbp_data_broker_misc_client_error"
        case .secureVaultInitError: return "dbp_secure_vault_init_error"
        case .secureVaultKeyStoreReadError: return "dbp_secure_vault_keystore_read_error"
        case .secureVaultKeyStoreUpdateError: return "dbp_secure_vault_keystore_update_error"
        case .secureVaultError: return "dbp_secure_vault_error"
        case .secureVaultDatabaseRecreated: return "dbp_secure_vault_database_recreated"
        case .failedToOpenDatabase: return "dbp_failed-to-open-database_error"

            // engagement
        case .dailyActiveUser: return "dbp_engagement_dau"
        case .weeklyActiveUser: return "dbp_engagement_wau"
        case .monthlyActiveUser: return "dbp_engagement_mau"

            // user interaction
        case .dailyInteractedUser: return "dbp_interaction_dau"
        case .weeklyInteractedUser: return "dbp_interaction_wau"
        case .monthlyInteractedUser: return "dbp_interaction_mau"

            // dashboard opens
        case .dashboardOpen: return "dbp_dashboard_open"

            // first scan
        case .firstScan: return "dbp_first_scan_u"

            // freemium upsell
        case .freemiumUpsell: return "dbp_freemium_upsell_u"

            // Challenge baseline pixels
        case .mainFrameChallengeDetected: return "dbp_challenge_main-frame_detected_macos"
        case .challengeClearanceObserved: return "dbp_challenge_clearance_observed_macos"
        case .challengeSolved: return "dbp_challenge_solved_macos"
        case .challengeFailed: return "dbp_challenge_failed_macos"

        case .weeklyReportBackgroundTaskSession: return "dbp_event_weekly-report_background-task_session"
        case .weeklyReportStalledScans: return "dbp_event_weekly-report_stalled-scans"
        case .weeklyReportStalledOptOuts: return "dbp_event_weekly-report_stalled-optouts"
        case .scanningEventNewMatch: return "dbp_event_scanning-events_new-match"
        case .scanningEventReAppearance: return "dbp_event_scanning-events_re-appearance"

            // Additional opt out metrics
        case .optOutJobAt7DaysConfirmed: return "dbp_optoutjob_at-7-days_confirmed"
        case .optOutJobAt7DaysUnconfirmed: return "dbp_optoutjob_at-7-days_unconfirmed"
        case .optOutJobAt14DaysConfirmed: return "dbp_optoutjob_at-14-days_confirmed"
        case .optOutJobAt14DaysUnconfirmed: return "dbp_optoutjob_at-14-days_unconfirmed"
        case .optOutJobAt21DaysConfirmed: return "dbp_optoutjob_at-21-days_confirmed"
        case .optOutJobAt21DaysUnconfirmed: return "dbp_optoutjob_at-21-days_unconfirmed"
        case .optOutJobAt42DaysConfirmed: return "dbp_optoutjob_at-42-days_confirmed"
        case .optOutJobAt42DaysUnconfirmed: return "dbp_optoutjob_at-42-days_unconfirmed"

            // Backend service errors
        case .generateEmailHTTPErrorDaily: return "dbp_service_email-generate-http-error"
        case .emptyAccessTokenDaily: return "dbp_service_empty-auth-token"

            // Initial scans pixels
        case .initialScanTotalDuration: return "dbp_initial_scan_duration"
        case .initialScanSiteLoadDuration: return "dbp_scan_broker_site_loaded"
        case .initialScanPostLoadingDuration: return "dbp_initial_scan_broker_post_loading"
        case .initialScanPreStartDuration: return "dbp_initial_scan_pre_start_duration"

            // Various monitoring pixels
        case .customDataBrokerStatsOptoutSubmit: return "dbp_databroker_custom_stats_optoutsubmit"
        case .customGlobalStatsOptoutSubmit: return "dbp_custom_stats_optoutsubmit"
        case .weeklyChildBrokerOrphanedOptOuts: return "dbp_weekly_child-broker_orphaned-optouts"

            // UserScript
        case .userScriptLoadJSFailed: return "debug_user_script_load_js_failed"

            // Email confirmation decoupling
        case .serviceEmailConfirmationLinkClientReceived: return "dbp_service_email-confirmation-link_client-received"
        case .serviceEmailConfirmationLinkBackendStatusError: return "dbp_service_email-confirmation-link_backend-status_error"
        case .optOutStageSubmitAwaitingEmailConfirmation: return "dbp_optout_stage_submit-awaiting-email-confirmation"
        case .serviceEmailConfirmationAttemptStart: return "dbp_service_email-confirmation_attempt-start"
        case .serviceEmailConfirmationAttemptSuccess: return "dbp_service_email-confirmation_attempt-success"
        case .serviceEmailConfirmationAttemptFailure: return "dbp_service_email-confirmation_attempt-failure"
        case .serviceEmailConfirmationMaxRetriesExceeded: return "dbp_service_email-confirmation_max-retries-exceeded"
        case .serviceEmailConfirmationJobSuccess: return "dbp_service_email-confirmation_job-success"

            // Broker update pixels
        case .updateDataBrokersSuccess: return "dbp_update_databrokers_success"
        case .updateDataBrokersFailure: return "dbp_update_databrokers_failure"
        case .bundleVerificationFailure: return "dbp_bundle_verification_failure"
        case .bundleVerificationSuccess: return "dbp_bundle_verification_success"
        }
    }

    public var params: [String: String]? {
        parameters
    }

    public var parameters: [String: String]? {
        switch self {
        case .httpError(_, let code, let dataBroker, let version, let isFreeScan):
            let params = ["code": String(code),
                          Consts.dataBrokerParamKey: dataBroker,
                          Consts.dataBrokerVersionKey: version]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .actionFailedError(_, let actionId, let message, let dataBroker, let version, let stepType, let dataBrokerParent, let isFreeScan, let isSilentFailure):
            let params = ["actionID": actionId,
                          "message": message,
                          Consts.dataBrokerParamKey: dataBroker,
                          Consts.dataBrokerVersionKey: version,
                          Consts.stepTypeKey: stepType?.rawValue ?? "unknown",
                          Consts.parentKey: dataBrokerParent ?? "",
                          Consts.isSilentFailure: isSilentFailure.description]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .otherError(let error, let dataBroker, let version, let isFreeScan):
            let params = ["kind": (error as? DataBrokerProtectionError)?.name ?? "unknown",
                          Consts.dataBrokerParamKey: dataBroker,
                          Consts.dataBrokerVersionKey: version]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .databaseError(_, let functionOccurredIn),
                .cocoaError(_, let functionOccurredIn),
                .miscError(_, let functionOccurredIn):
            return ["functionOccurredIn": functionOccurredIn]
        case .parentChildMatches(let parent, let child, let value):
            return ["parent": parent, "child": child, "value": String(value)]
        case .optOutStart(let dataBroker, let attemptId, let parent):
            return [Consts.dataBrokerParamKey: dataBroker,
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.parentKey: parent]
        case .optOutEmailGenerate(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutCaptchaParse(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutCaptchaSend(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutCaptchaSolve(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutEmailReceive(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutEmailConfirm(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutEmailGetData(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutValidate(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutFillForm(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutConditionFound(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId),
             .optOutConditionNotFound(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId):
            return [Consts.dataBrokerParamKey: dataBroker,
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.durationParamKey: String(duration),
                    Consts.dataBrokerVersionKey: dataBrokerVersion,
                    Consts.triesKey: String(tries),
                    Consts.parentKey: parent,
                    Consts.actionIDKey: actionId]
        case .optOutSubmit(let dataBroker, let attemptId, let duration, let dataBrokerVersion, let tries, let parent, let actionId):
            return [Consts.dataBrokerParamKey: dataBroker,
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.durationParamKey: String(duration),
                    Consts.dataBrokerVersionKey: dataBrokerVersion,
                    Consts.triesKey: String(tries),
                    Consts.parentKey: parent,
                    Consts.actionIDKey: actionId]
        case .optOutFinish(let dataBroker, let attemptId, let duration, let parent):
            return [Consts.dataBrokerParamKey: dataBroker,
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.durationParamKey: String(duration),
                    Consts.parentKey: parent]
        case .optOutSubmitSuccess(let dataBroker, let attemptId, let duration, let awakeDuration, let tries, let parent, let pattern, let vpnConnectionState, let vpnBypassStatus):
            var params = [Consts.dataBrokerParamKey: dataBroker, Consts.attemptIdParamKey: attemptId.uuidString, Consts.durationParamKey: String(duration), Consts.awakeDurationParamKey: String(awakeDuration), Consts.triesKey: String(tries), Consts.parentKey: parent, Consts.vpnConnectionStateParamKey: vpnConnectionState, Consts.vpnBypassStatusParamKey: vpnBypassStatus]
            if let pattern = pattern {
                params[Consts.pattern] = pattern
            }
            return params
        case .optOutSuccess(let dataBroker, let attemptId, let duration, let parent, let type, let vpnConnectionState, let vpnBypassStatus):
            return [Consts.dataBrokerParamKey: dataBroker,
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.durationParamKey: String(duration),
                    Consts.parentKey: parent,
                    Consts.isParent: String(type.rawValue),
                    Consts.vpnConnectionStateParamKey: vpnConnectionState,
                    Consts.vpnBypassStatusParamKey: vpnBypassStatus]
        case .optOutFailure(let dataBroker, let dataBrokerVersion, let attemptId, let duration, let awakeDuration, let parent, let errorCategory, let errorDetails, let stage, let tries, let pattern, let actionId, let actionType, let vpnConnectionState, let vpnBypassStatus):
            var params = [Consts.dataBrokerParamKey: dataBroker,
                          Consts.dataBrokerVersionKey: dataBrokerVersion,
                          Consts.attemptIdParamKey: attemptId.uuidString,
                          Consts.durationParamKey: String(duration),
                          Consts.awakeDurationParamKey: String(awakeDuration),
                          Consts.parentKey: parent,
                          Consts.errorCategoryKey: errorCategory,
                          Consts.errorDetailsKey: errorDetails,
                          Consts.actionIDKey: actionId,
                          Consts.actionTypeKey: actionType,
                          Consts.stageKey: stage,
                          Consts.triesKey: String(tries),
                          Consts.vpnConnectionStateParamKey: vpnConnectionState,
                          Consts.vpnBypassStatusParamKey: vpnBypassStatus]
            if let pattern = pattern {
                params[Consts.pattern] = pattern
            }
            return params
#if os(iOS)
        case .scanStarted(let dataBroker):
            return [Consts.dataBrokerParamKey: dataBroker]
#endif
        case .scanSuccess(let dataBroker, let matchesFound, let duration, let awakeDuration, let tries, let isImmediateOperation, let vpnConnectionState, let vpnBypassStatus, let parent, let isAuthenticated, let isFreeScan):
            let params = [Consts.dataBrokerParamKey: dataBroker,
                          Consts.matchesFoundKey: String(matchesFound),
                          Consts.durationParamKey: String(duration),
                          Consts.awakeDurationParamKey: String(awakeDuration),
                          Consts.triesKey: String(tries),
                          Consts.isImmediateOperation: isImmediateOperation.description,
                          Consts.vpnConnectionStateParamKey: vpnConnectionState,
                          Consts.vpnBypassStatusParamKey: vpnBypassStatus,
                          Consts.parentKey: parent,
                          Consts.isAuthenticated: isAuthenticated.description]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .scanNoResults(let dataBroker, let dataBrokerVersion, let duration, let awakeDuration, let tries, let isImmediateOperation, let vpnConnectionState, let vpnBypassStatus, let parent, let actionID, let actionType, let isAuthenticated, let isFreeScan):
            let params = [Consts.dataBrokerParamKey: dataBroker,
                          Consts.dataBrokerVersionKey: dataBrokerVersion,
                          Consts.durationParamKey: String(duration),
                          Consts.awakeDurationParamKey: String(awakeDuration),
                          Consts.triesKey: String(tries),
                          Consts.isImmediateOperation: isImmediateOperation.description,
                          Consts.vpnConnectionStateParamKey: vpnConnectionState,
                          Consts.vpnBypassStatusParamKey: vpnBypassStatus,
                          Consts.parentKey: parent,
                          Consts.actionIDKey: actionID,
                          Consts.actionTypeKey: actionType,
                          Consts.isAuthenticated: isAuthenticated.description]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .scanError(let dataBroker, let dataBrokerVersion, let duration, let awakeDuration, let category, let details, let isImmediateOperation, let vpnConnectionState, let vpnBypassStatus, let parent, let actionId, let actionType, let isAuthenticated, let isFreeScan):
            let params = [Consts.dataBrokerParamKey: dataBroker,
                          Consts.dataBrokerVersionKey: dataBrokerVersion,
                          Consts.durationParamKey: String(duration),
                          Consts.awakeDurationParamKey: String(awakeDuration),
                          Consts.errorCategoryKey: category,
                          Consts.errorDetailsKey: details,
                          Consts.isImmediateOperation: isImmediateOperation.description,
                          Consts.vpnConnectionStateParamKey: vpnConnectionState,
                          Consts.vpnBypassStatusParamKey: vpnBypassStatus,
                          Consts.parentKey: parent,
                          Consts.actionIDKey: actionId,
                          Consts.actionTypeKey: actionType,
                          Consts.isAuthenticated: isAuthenticated.description]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .scanStage(let dataBroker, let dataBrokerVersion, let tries, let parent, let actionId, let actionType, let isFreeScan):
            let params = [Consts.dataBrokerParamKey: dataBroker,
                          Consts.dataBrokerVersionKey: dataBrokerVersion,
                          Consts.triesKey: String(tries),
                          Consts.parentKey: parent,
                          Consts.actionIDKey: actionId,
                          Consts.actionTypeKey: actionType]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .weeklyReportBackgroundTaskSession(let started, let orphaned, let completed, let terminated, let durationMinMs, let durationMaxMs, let durationMedianMs, let isAuthenticated):
            return [Consts.started: String(started),
                    Consts.orphaned: String(orphaned),
                    Consts.completed: String(completed),
                    Consts.terminated: String(terminated),
                    Consts.durationMinMs: String(durationMinMs),
                    Consts.durationMaxMs: String(durationMaxMs),
                    Consts.durationMedianMs: String(durationMedianMs),
                    Consts.isAuthenticated: isAuthenticated.description]
        case .weeklyReportStalledScans(let numTotal, let numStalled, let totalByBroker, let stalledByBroker, let isAuthenticated):
            return [Consts.numTotal: String(numTotal),
                    Consts.numStalled: String(numStalled),
                    Consts.totalByBroker: totalByBroker,
                    Consts.stalledByBroker: stalledByBroker,
                    Consts.isAuthenticated: isAuthenticated.description]
        case .weeklyReportStalledOptOuts(let numTotal, let numStalled, let totalByBroker, let stalledByBroker, let isAuthenticated):
            return [Consts.numTotal: String(numTotal),
                    Consts.numStalled: String(numStalled),
                    Consts.totalByBroker: totalByBroker,
                    Consts.stalledByBroker: stalledByBroker,
                    Consts.isAuthenticated: isAuthenticated.description]
        case .optOutJobAt7DaysConfirmed(let dataBroker),
                .optOutJobAt7DaysUnconfirmed(let dataBroker),
                .optOutJobAt14DaysConfirmed(let dataBroker),
                .optOutJobAt14DaysUnconfirmed(let dataBroker),
                .optOutJobAt21DaysConfirmed(let dataBroker),
                .optOutJobAt21DaysUnconfirmed(let dataBroker),
                .optOutJobAt42DaysConfirmed(let dataBroker),
                .optOutJobAt42DaysUnconfirmed(let dataBroker):
            return [Consts.dataBrokerParamKey: dataBroker]
        case .dailyActiveUser(let isAuthenticated, let needBackgroundAppRefresh, let isFreeScan):
            var params = [Consts.isAuthenticated: isAuthenticated.description]
            if let needBackgroundAppRefresh {
                params[Consts.needBackgroundAppRefresh] = needBackgroundAppRefresh.description
            }
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .weeklyActiveUser(isAuthenticated: let isAuthenticated, isFreeScan: let isFreeScan),
                .monthlyActiveUser(isAuthenticated: let isAuthenticated, isFreeScan: let isFreeScan),
                .dailyInteractedUser(isAuthenticated: let isAuthenticated, isFreeScan: let isFreeScan),
                .weeklyInteractedUser(isAuthenticated: let isAuthenticated, isFreeScan: let isFreeScan),
                .monthlyInteractedUser(isAuthenticated: let isAuthenticated, isFreeScan: let isFreeScan),
                .dashboardOpen(isAuthenticated: let isAuthenticated, isFreeScan: let isFreeScan),
                .firstScan(isAuthenticated: let isAuthenticated, isFreeScan: let isFreeScan):
            return addingFreeScanParamIfNeeded(to: [Consts.isAuthenticated: isAuthenticated.description], isFreeScan: isFreeScan)
        case .freemiumUpsell:
            return [:]
        case .mainFrameChallengeDetected(let dataBroker, let brokerVersion, let isSolverEnabled):
            return [
                Consts.dataBrokerParamKey: dataBroker,
                Consts.dataBrokerVersionKey: brokerVersion,
                Consts.isChallengeSolverEnabledKey: isSolverEnabled.description
            ]
        case .challengeClearanceObserved(let dataBroker, let brokerVersion, let resolution, let isSolverEnabled):
            return [
                Consts.dataBrokerParamKey: dataBroker,
                Consts.dataBrokerVersionKey: brokerVersion,
                Consts.challengeResolutionKey: resolution.rawValue,
                Consts.isChallengeSolverEnabledKey: isSolverEnabled.description
            ]
        case .challengeSolved(let dataBroker, let brokerVersion, let resolution):
            return [
                Consts.dataBrokerParamKey: dataBroker,
                Consts.dataBrokerVersionKey: brokerVersion,
                Consts.challengeResolutionKey: resolution.rawValue
            ]
        case .challengeFailed(let dataBroker, let brokerVersion, let stage):
            return [
                Consts.dataBrokerParamKey: dataBroker,
                Consts.dataBrokerVersionKey: brokerVersion,
                Consts.stageKey: stage.rawValue
            ]
        case .scanningEventNewMatch(let dataBrokerURL),
                .scanningEventReAppearance(let dataBrokerURL):
            return [Consts.dataBrokerParamKey: dataBrokerURL]
        case .secureVaultInitError,
                .secureVaultKeyStoreUpdateError,
                .secureVaultError,
                .secureVaultDatabaseRecreated,
                .failedToOpenDatabase:
            return [:]
        case .secureVaultKeyStoreReadError(_, let field, _):
            return [Consts.keystoreField: field]
        case .generateEmailHTTPErrorDaily(let statusCode, let environment):
            return [Consts.environmentKey: environment,
                    Consts.httpCode: String(statusCode)]
        case .emptyAccessTokenDaily(let environment, let backendServiceCallSite, let dataBroker, let brokerVersion):
            return [Consts.environmentKey: environment,
                    Consts.backendServiceCallSite: backendServiceCallSite.rawValue,
                    Consts.dataBrokerParamKey: dataBroker ?? "unknown",
                    Consts.dataBrokerVersionKey: brokerVersion ?? "unknown"]
        case .initialScanTotalDuration(let duration, let profileQueries, let isFreeScan):
            let params = [Consts.durationInMs: String(duration), Consts.profileQueries: String(profileQueries)]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .initialScanSiteLoadDuration(let duration, let hasError, let brokerURL, let isFreeScan):
            let params = [Consts.durationInMs: String(duration), Consts.hasError: hasError.description, Consts.brokerURL: brokerURL]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .initialScanPostLoadingDuration(let duration, let hasError, let brokerURL, let isFreeScan):
            let params = [Consts.durationInMs: String(duration), Consts.hasError: hasError.description, Consts.brokerURL: brokerURL]
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .initialScanPreStartDuration(let duration):
            return [Consts.durationInMs: String(duration)]
        case .customDataBrokerStatsOptoutSubmit(let dataBrokerURL, let optOutSubmitSuccessRate):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.optOutSubmitSuccessRate: String(optOutSubmitSuccessRate)]
        case .customGlobalStatsOptoutSubmit(let optOutSubmitSuccessRate):
            return [Consts.optOutSubmitSuccessRate: String(optOutSubmitSuccessRate)]
        case .weeklyChildBrokerOrphanedOptOuts(let dataBrokerURL, let childParentRecordDifference, let calculatedOrphanedRecords, let isAuthenticated):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.childParentRecordDifference: String(childParentRecordDifference),
                    Consts.calculatedOrphanedRecords: String(calculatedOrphanedRecords),
                    Consts.isAuthenticated: isAuthenticated ? "true" : "false"]
        case .userScriptLoadJSFailed(let jsFile, _):
            return [Consts.jsFile: jsFile, Consts.source: Consts.sourceDBP]
        case .serviceEmailConfirmationLinkClientReceived(let dataBrokerURL, let brokerVersion, let linkAgeMs):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.dataBrokerVersionKey: brokerVersion,
                    Consts.linkAgeMs: String(linkAgeMs.rounded(.towardZero))]
        case .serviceEmailConfirmationLinkBackendStatusError(let dataBrokerURL, let brokerVersion, let status, let errorCode):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.dataBrokerVersionKey: brokerVersion,
                    Consts.status: status,
                    Consts.errorCode: errorCode ?? "unknown"]
        case .optOutStageSubmitAwaitingEmailConfirmation(let dataBrokerURL, let brokerVersion, let attemptId, let actionId, let duration, let tries):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.dataBrokerVersionKey: brokerVersion,
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.actionIDKey: actionId,
                    Consts.durationParamKey: String(duration.rounded(.towardZero)),
                    Consts.triesKey: String(tries)]
        case .serviceEmailConfirmationAttemptStart(let dataBrokerURL, let brokerVersion, let attemptNumber, let attemptId, let actionId):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.dataBrokerVersionKey: brokerVersion,
                    Consts.attemptNumber: String(attemptNumber),
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.actionIDKey: actionId ?? "unknown"]
        case .serviceEmailConfirmationAttemptSuccess(let dataBrokerURL, let brokerVersion, let attemptNumber, let duration, let attemptId, let actionId):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.dataBrokerVersionKey: brokerVersion,
                    Consts.attemptNumber: String(attemptNumber),
                    Consts.durationParamKey: String(duration.rounded(.towardZero)),
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.actionIDKey: actionId ?? "unknown"]
        case .serviceEmailConfirmationAttemptFailure(let dataBrokerURL, let brokerVersion, let attemptNumber, let duration, let attemptId, let actionId):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.dataBrokerVersionKey: brokerVersion,
                    Consts.attemptNumber: String(attemptNumber),
                    Consts.durationParamKey: String(duration.rounded(.towardZero)),
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.actionIDKey: actionId ?? "unknown"]
        case .serviceEmailConfirmationMaxRetriesExceeded(let dataBrokerURL, let brokerVersion, let attemptId, let actionId):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.dataBrokerVersionKey: brokerVersion,
                    Consts.attemptIdParamKey: attemptId.uuidString,
                    Consts.actionIDKey: actionId ?? "unknown"]
        case .serviceEmailConfirmationJobSuccess(let dataBrokerURL, let brokerVersion):
            return [Consts.dataBrokerParamKey: dataBrokerURL,
                    Consts.dataBrokerVersionKey: brokerVersion]
        case .updateDataBrokersSuccess(let dataBrokerFileName, let removedAt, let isFreeScan):
            var params = [Consts.dataBrokerJsonFileKey: dataBrokerFileName]
            if let removedAt = removedAt {
                params[Consts.removedAtParamKey] = String(removedAt)
            }
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .updateDataBrokersFailure(let dataBrokerFileName, let removedAt, let isFreeScan, _):
            var params = [Consts.dataBrokerJsonFileKey: dataBrokerFileName]
            if let removedAt = removedAt {
                params[Consts.removedAtParamKey] = String(removedAt)
            }
            return addingFreeScanParamIfNeeded(to: params, isFreeScan: isFreeScan)
        case .bundleVerificationFailure(let reason):
            return [Consts.reasonParamKey: reason.rawValue]
        case .bundleVerificationSuccess:
            return [:]
        }
    }

    public var namePrefix: PixelKitNamePrefix {
        switch self {
        case .mainFrameChallengeDetected,
                .challengeClearanceObserved,
                .challengeSolved,
                .challengeFailed:
            return .none
        default:
            return .platformDefault
        }
    }

    public var standardParameters: [PixelKitStandardParameter]? {
        switch self {
        case .httpError,
                .actionFailedError,
                .otherError,
                .databaseError,
                .cocoaError,
                .miscError,
                .secureVaultInitError,
                .secureVaultKeyStoreReadError,
                .secureVaultKeyStoreUpdateError,
                .secureVaultError,
                .secureVaultDatabaseRecreated,
                .failedToOpenDatabase,
                .parentChildMatches,
                .optOutStart,
                .optOutSubmitSuccess,
                .optOutSuccess,
                .optOutFailure,
                .scanSuccess,
                .scanNoResults,
                .scanError,
                .scanStage,
                .optOutEmailGenerate,
                .optOutCaptchaParse,
                .optOutCaptchaSend,
                .optOutCaptchaSolve,
                .optOutSubmit,
                .optOutEmailReceive,
                .optOutEmailConfirm,
                .optOutEmailGetData,
                .optOutValidate,
                .optOutFillForm,
                .optOutConditionFound,
                .optOutConditionNotFound,
                .optOutFinish,
                .dailyActiveUser,
                .weeklyActiveUser,
                .monthlyActiveUser,
                .dailyInteractedUser,
                .weeklyInteractedUser,
                .monthlyInteractedUser,
                .dashboardOpen,
                .firstScan,
                .freemiumUpsell,
                .mainFrameChallengeDetected,
                .challengeClearanceObserved,
                .challengeSolved,
                .challengeFailed,
                .weeklyReportBackgroundTaskSession,
                .weeklyReportStalledScans,
                .weeklyReportStalledOptOuts,
                .scanningEventNewMatch,
                .scanningEventReAppearance,
                .optOutJobAt7DaysConfirmed,
                .optOutJobAt7DaysUnconfirmed,
                .optOutJobAt14DaysConfirmed,
                .optOutJobAt14DaysUnconfirmed,
                .optOutJobAt21DaysConfirmed,
                .optOutJobAt21DaysUnconfirmed,
                .optOutJobAt42DaysConfirmed,
                .optOutJobAt42DaysUnconfirmed,
                .generateEmailHTTPErrorDaily,
                .emptyAccessTokenDaily,
                .initialScanTotalDuration,
                .initialScanSiteLoadDuration,
                .initialScanPostLoadingDuration,
                .initialScanPreStartDuration,
                .customDataBrokerStatsOptoutSubmit,
                .customGlobalStatsOptoutSubmit,
                .weeklyChildBrokerOrphanedOptOuts,
                .userScriptLoadJSFailed,
                .serviceEmailConfirmationLinkClientReceived,
                .serviceEmailConfirmationLinkBackendStatusError,
                .optOutStageSubmitAwaitingEmailConfirmation,
                .serviceEmailConfirmationAttemptStart,
                .serviceEmailConfirmationAttemptSuccess,
                .serviceEmailConfirmationAttemptFailure,
                .serviceEmailConfirmationMaxRetriesExceeded,
                .serviceEmailConfirmationJobSuccess,
                .updateDataBrokersSuccess,
                .updateDataBrokersFailure,
                .bundleVerificationFailure,
                .bundleVerificationSuccess:
            return [.pixelSource]

#if os(iOS)
        case .scanStarted:
            return [.pixelSource]
#endif
        }
    }
}

extension DataBrokerProtectionSharedPixels {
    private func addingFreeScanParamIfNeeded(to params: [String: String], isFreeScan: Bool?) -> [String: String] {
        guard let isFreeScan else { return params }
        var newParams = params
        newParams[Consts.isFreeScan] = isFreeScan.description
        return newParams
    }
}

public class DataBrokerProtectionSharedPixelsHandler: EventMapping<DataBrokerProtectionSharedPixels> {

    public enum Platform {
        case macOS
        case iOS

        var pixelNamePrefix: String {
            switch self {
            case .macOS: return "m_mac_"
            case .iOS: return "m_ios_"
            }
        }
    }

    let pixelKit: PixelKit
    let platform: Platform

    public init(pixelKit: PixelKit, platform: Platform) {
        self.pixelKit = pixelKit
        self.platform = platform
        super.init { event, _, parameters, _ in
            switch event {
            case .generateEmailHTTPErrorDaily:
                pixelKit.fire(event.prefixed(platform.pixelNamePrefix), frequency: .legacyDaily)
            case .emptyAccessTokenDaily:
                pixelKit.fire(event.prefixed(platform.pixelNamePrefix), frequency: .legacyDaily)
            case .secureVaultDatabaseRecreated:
                pixelKit.fire(event.prefixed(platform.pixelNamePrefix), frequency: .dailyAndCount, withAdditionalParameters: parameters)
            case .httpError(let error, _, _, _, _),
                    .actionFailedError(let error, _, _, _, _, _, _, _, _),
                    .otherError(let error, _, _, _):
                pixelKit.fire(DebugEvent(event, error: error).prefixed(platform.pixelNamePrefix), frequency: .dailyAndCount)
            case .databaseError(let error, _),
                    .cocoaError(let error, _),
                    .miscError(let error, _),
                    .userScriptLoadJSFailed(_, let error):
                pixelKit.fire(DebugEvent(event, error: error).prefixed(platform.pixelNamePrefix), frequency: .dailyAndCount)
            case .secureVaultInitError(let error),
                    .secureVaultError(let error),
                    .secureVaultKeyStoreReadError(let error, _, _),
                    .secureVaultKeyStoreUpdateError(let error),
                    .failedToOpenDatabase(let error):
                pixelKit.fire(DebugEvent(event, error: error).prefixed(platform.pixelNamePrefix), frequency: .dailyAndStandard)
            case .parentChildMatches,
                    .optOutStart,
                    .optOutEmailGenerate,
                    .optOutCaptchaParse,
                    .optOutCaptchaSend,
                    .optOutCaptchaSolve,
                    .optOutSubmit,
                    .optOutEmailReceive,
                    .optOutEmailConfirm,
                    .optOutEmailGetData,
                    .optOutValidate,
                    .optOutFinish,
                    .optOutSubmitSuccess,
                    .optOutFillForm,
                    .optOutSuccess,
                    .optOutFailure,
                    .optOutConditionFound,
                    .optOutConditionNotFound,
                    .scanSuccess,
                    .scanNoResults,
                    .scanError,
                    .scanStage,
                    .dailyActiveUser,
                    .weeklyActiveUser,
                    .monthlyActiveUser,
                    .dailyInteractedUser,
                    .weeklyInteractedUser,
                    .monthlyInteractedUser,
                    .dashboardOpen,
                    .weeklyReportBackgroundTaskSession,
                    .weeklyReportStalledScans,
                    .weeklyReportStalledOptOuts,
                    .optOutJobAt7DaysConfirmed,
                    .optOutJobAt7DaysUnconfirmed,
                    .optOutJobAt14DaysConfirmed,
                    .optOutJobAt14DaysUnconfirmed,
                    .optOutJobAt21DaysConfirmed,
                    .optOutJobAt21DaysUnconfirmed,
                    .optOutJobAt42DaysConfirmed,
                    .optOutJobAt42DaysUnconfirmed,
                    .scanningEventNewMatch,
                    .scanningEventReAppearance,
                    .initialScanTotalDuration,
                    .initialScanSiteLoadDuration,
                    .initialScanPostLoadingDuration,
                    .initialScanPreStartDuration,
                    .customDataBrokerStatsOptoutSubmit,
                    .customGlobalStatsOptoutSubmit,
                    .weeklyChildBrokerOrphanedOptOuts,
                    .serviceEmailConfirmationLinkClientReceived,
                    .serviceEmailConfirmationLinkBackendStatusError,
                    .optOutStageSubmitAwaitingEmailConfirmation,
                    .serviceEmailConfirmationAttemptStart,
                    .serviceEmailConfirmationAttemptSuccess,
                    .serviceEmailConfirmationAttemptFailure,
                    .serviceEmailConfirmationMaxRetriesExceeded,
                    .serviceEmailConfirmationJobSuccess,
                    .updateDataBrokersSuccess:

                pixelKit.fire(event.prefixed(platform.pixelNamePrefix), withAdditionalParameters: parameters)
            case .mainFrameChallengeDetected,
                    .challengeClearanceObserved,
                    .challengeSolved,
                    .challengeFailed:
                pixelKit.fire(event, frequency: .dailyAndCount, withAdditionalParameters: parameters)
            case .bundleVerificationFailure:
                pixelKit.fire(event.prefixed(platform.pixelNamePrefix), frequency: .dailyAndCount)
            case .bundleVerificationSuccess:
                pixelKit.fire(event.prefixed(platform.pixelNamePrefix), frequency: .daily)
            case .firstScan, .freemiumUpsell:
                pixelKit.fire(event.prefixed(platform.pixelNamePrefix), frequency: .uniqueByName)
            case .updateDataBrokersFailure(_, _, _, let error):
                pixelKit.fire(DebugEvent(event, error: error).prefixed(platform.pixelNamePrefix), frequency: .dailyAndCount)
#if os(iOS)
            case .scanStarted:
                pixelKit.fire(event.prefixed(platform.pixelNamePrefix))
#endif

            }
        }
    }

    override init(mapping: @escaping EventMapping<DataBrokerProtectionSharedPixels>.Mapping) {
        fatalError("Use init()")
    }
}
