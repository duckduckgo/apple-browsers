//
//  SyncSettingsViewControllerSyncSetupAttemptTests.swift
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

import Testing
import Foundation
import AppAuthentication
import FeatureFlags_iOS
@testable import DuckDuckGo
@testable import DDGSync
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
@_spi(Testing) import WideEvent
import Common
import SyncUI_iOS
import AVFoundation
import LocalAuthentication
import SwiftUI

@Suite("Sync Settings sync-setup attempts", .serialized)
@MainActor
final class SyncSettingsViewControllerSyncSetupAttemptTests {

    private typealias Constants = SyncSettingsViewController.SourceConstants

    private let ddgSyncing = MockDDGSyncing(authState: .inactive, isSyncInProgress: false)
    private let syncBookmarksAdapter: SyncBookmarksAdapter
    private let syncCredentialsAdapter: SyncCredentialsAdapter
    private let syncCreditCardsAdapter: SyncCreditCardsAdapter
    private let wideEvent = WideEventMock()
    private var isWideEventEnabled = true
    private let cameraAuthorization = MockSyncCameraAuthorization()
    private var now = Date(timeIntervalSince1970: 1_000_000)

    init() throws {
        let model = try #require(CoreDataDatabase.loadModel(from: DDGSync.bundle, named: "SyncMetadata"))
        let database = CoreDataDatabase(name: "",
                                        containerLocation: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                                        model: model,
                                        readOnly: true,
                                        options: [:])
        syncBookmarksAdapter = SyncBookmarksAdapter(database: database,
                                                    favoritesDisplayModeStorage: MockFavoritesDisplayModeStoring(),
                                                    syncErrorHandler: CapturingAdapterErrorHandler(),
                                                    faviconStoring: MockFaviconStore())
        syncCredentialsAdapter = SyncCredentialsAdapter(secureVaultErrorReporter: MockSecureVaultReporting(),
                                                        syncErrorHandler: CapturingAdapterErrorHandler(),
                                                        tld: TLD())
        syncCreditCardsAdapter = SyncCreditCardsAdapter(secureVaultErrorReporter: MockSecureVaultReporting(),
                                                        syncErrorHandler: CapturingAdapterErrorHandler())
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each entry point starts the attempt with its context.name",
          .timeLimit(.minutes(1)),
          arguments: [
            (nil, "unknown"),
            (Constants.settingsPage, "settings_page"),
            (Constants.remoteMessage, "remote_message"),
            (Constants.aiChat, "ai_chat"),
            (Constants.aiChatHistory, "ai_chat_history"),
            (Constants.passwordsImportPromotion, "promotion_passwords_import"),
            (Constants.passwordsImportPromotionAutofillSettings, "promotion_passwords_import_autofill_settings"),
            (Constants.passwordsImportPromotionDataImportHub, "promotion_passwords_import_data_import_hub"),
            (Constants.startSyncFlow, "sync_recovery_prompt"),
            (Constants.startBackupFlow, "sync_recovery_prompt"),
            (Constants.bookmarksPromotion, "promotion_bookmarks"),
            (Constants.passwordsPromotion, "promotion_passwords"),
            (Constants.bookmarksAnotherDevicePromotion, "promotion_bookmarks_multi_device"),
            (Constants.passwordsAnotherDevicePromotion, "promotion_passwords_multi_device"),
            (Constants.aiChatPromotion, "promotion_ai_chat"),
            (Constants.dataImportSummary, "data_import_summary"),
            (Constants.dataImportSummarySyncPromotion, "promotion_data_import_summary"),
            (Constants.deepLink, "deep_link")
          ] as [(String?, String)])
    func entryPointSetsContextName(source: String?, expectedContextName: String) throws {
        let vc = makeViewController(source: source)

        vc.startSyncSetupAttempt(for: .setup(.pairing))

        #expect(try startedAttempt().contextData.name == expectedContextName)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each setup action starts the attempt in its mode, with ui_version v2",
          .timeLimit(.minutes(1)),
          arguments: [
            (SyncSettingsViewModel.PreservedAccountContinuation.setup(.simplifiedToggle), SyncSetupWideEventData.SetupMode.singleDevice),
            (.setup(.pairing), .multiDevice),
            (.recover, .recovery)
          ])
    func setupActionSetsMode(continuation: SyncSettingsViewModel.PreservedAccountContinuation,
                             expectedMode: SyncSetupWideEventData.SetupMode) throws {
        let vc = makeViewController(source: Constants.settingsPage)

        vc.startSyncSetupAttempt(for: continuation)

        let attempt = try startedAttempt()
        #expect(attempt.setupMode == expectedMode)
        #expect(attempt.initialSetupMode == expectedMode)
        #expect(attempt.uiVersion == .v2)
        #expect(attempt.steps == [.started])
    }

    @available(iOS 16, macOS 13, *)
    @Test("existing_account is true only when Sync was on when the attempt started",
          .timeLimit(.minutes(1)),
          arguments: [
            (SyncAuthState.inactive, false, false),
            (.inactive, true, false),
            (.active, true, true)
          ])
    func existingAccountReflectsWhetherSyncWasOn(authState: SyncAuthState, hasStoredAccount: Bool, expected: Bool) throws {
        ddgSyncing.authState = authState
        ddgSyncing.account = hasStoredAccount ? makeAccount() : nil
        let vc = makeViewController(source: Constants.settingsPage)

        vc.startSyncSetupAttempt(for: .setup(.pairing))

        #expect(try startedAttempt().existingAccount == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("flow_version is the newest version the device supports",
          .timeLimit(.minutes(1)),
          arguments: [
            ([], SyncSetupWideEventData.FlowVersion.v1),
            ([.syncCanUseV2ConnectFlow], .v2),
            ([.syncCanUseV2ConnectFlow, .syncCanUseExchangeV2Point1], .v21)
          ] as [([FeatureFlag], SyncSetupWideEventData.FlowVersion)])
    func flowVersionFollowsFlags(enabledFeatureFlags: [FeatureFlag], expectedVersion: SyncSetupWideEventData.FlowVersion) throws {
        let vc = makeViewController(source: Constants.settingsPage, enabledFeatureFlags: enabledFeatureFlags)

        vc.startSyncSetupAttempt(for: .setup(.pairing))

        #expect(try startedAttempt().flowVersion == expectedVersion)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A second setup action ends the open attempt as UNKNOWN duplicated", .timeLimit(.minutes(1)))
    func secondSetupActionReplacesOpenAttempt() throws {
        let vc = makeViewController(source: Constants.settingsPage)

        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.startSyncSetupAttempt(for: .recover)

        let completion = try #require(wideEvent.completions.first)
        #expect(completion.1 == .unknown(reason: SyncSetupWideEventData.StatusReason.duplicated))
        #expect(wideEvent.started.count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off, no attempt starts", .timeLimit(.minutes(1)))
    func flagOffStartsNothing() {
        isWideEventEnabled = false
        let vc = makeViewController(source: Constants.settingsPage)

        vc.startSyncSetupAttempt(for: .setup(.pairing))

        #expect(wideEvent.started.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The connection controller reports to the app-wide attempt tracker", .timeLimit(.minutes(1)))
    func connectionControllerUsesAttemptTracker() {
        let tracker = makeTracker()
        let vc = makeViewController(source: nil, tracker: tracker)

        _ = vc.connectionController

        #expect(ddgSyncing.connectionControllerAttemptTracker === tracker)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the choice prompt ends as CANCELLED user_closed with setup_mode single_device", .timeLimit(.minutes(1)))
    func closingChoicePrompt() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.viewModel.anotherDevicePromptAppeared()

        vc.viewModel.dismissAnotherDevicePrompt()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "user_closed")
        #expect(event.parameters["feature.data.ext.setup_mode"] == "single_device")
        #expect(event.parameters["feature.data.ext.steps"] == "started,choice_screen")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Picking Sync with another device on the choice prompt switches to multi_device once the scanner flow starts",
          .timeLimit(.minutes(1)))
    func choosingAnotherDeviceSwitchesMode() async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.viewModel.anotherDevicePromptAppeared()

        await vc.viewModel.syncAnotherDeviceFromConnectingSheet()
        vc.viewModel.connectingSheetDidDismiss()

        let attempt = try startedAttempt()
        #expect(attempt.setupMode == .multiDevice)
        #expect(attempt.initialSetupMode == .singleDevice)
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Tapping Sync with another device then failing device auth ends with setup_mode multi_device", .timeLimit(.minutes(1)))
    func choosingAnotherDeviceThenFailingAuthSwitchesMode() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.fireSyncSetupPixel(event: .anotherDevicePromptOptionAccepted(.syncAnotherDevice))
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .settingsNotSynced))

        vc.viewModel.dismissAnotherDevicePrompt()

        let event = try sentEvent()
        #expect(event.parameters["feature.data.ext.setup_mode"] == "multi_device")
        #expect(event.parameters["feature.data.ext.initial_setup_mode"] == "single_device")
        #expect(event.parameters["feature.data.ext.status_reason"] == "device_auth_cancelled")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Tapping Sync with another device then Sync this device only ends with setup_mode single_device", .timeLimit(.minutes(1)))
    func choosingAnotherDeviceThenThisDeviceOnlySwitchesBack() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.fireSyncSetupPixel(event: .anotherDevicePromptOptionAccepted(.syncAnotherDevice))
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .settingsNotSynced))
        vc.fireSyncSetupPixel(event: .anotherDevicePromptOptionAccepted(.thisDeviceOnly))
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .thisDevice))

        vc.viewModel.dismissAnotherDevicePrompt()

        let event = try sentEvent()
        #expect(event.parameters["feature.data.ext.setup_mode"] == "single_device")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A choice prompt tap ignored while busy doesn't change setup_mode", .timeLimit(.minutes(1)))
    func ignoredChoiceTapKeepsMode() async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.viewModel.isBusy = true

        await vc.viewModel.syncAnotherDeviceFromConnectingSheet()

        #expect(try startedAttempt().setupMode == .singleDevice)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Failing to remove the preserved account when syncing this device only ends as FAILURE local_storage_failed",
          .timeLimit(.minutes(1)))
    func failingToRemovePreservedAccountWhenSyncingThisDeviceOnly() async throws {
        ddgSyncing.account = makeAccount()
        ddgSyncing.removePreservedSyncAccountError = NSError(domain: "test.local-remove", code: 7)
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.needsPreservedAccountCleanupBeforeServerOperation = true

        vc.simplifiedCreateAccountAndStartSyncing(optionsViewModel: vc.viewModel)

        let event = try await nextSentEvent()
        #expect(event.status == .failure)
        #expect(event.parameters["feature.data.ext.status_reason"] == "local_storage_failed")
        #expect(event.parameters["feature.data.ext.error.domain"] == "test.local-remove")
        #expect(event.parameters["feature.data.ext.last_step"] == "started")
        #expect(vc.viewModel.connectingSheetPhase == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Syncing this device only ends as SUCCESS once the recovery code screen appears", .timeLimit(.minutes(1)))
    func syncingThisDeviceOnly() async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.anotherDevicePromptAppeared()

        vc.simplifiedCreateAccountAndStartSyncing(optionsViewModel: vc.viewModel)

        let event = try await nextSentEvent()
        #expect(event.status == .success)
        #expect(event.parameters["feature.data.ext.steps"] == "started,choice_screen,preparing_sync,account_created,recovery_code_shown")
        #expect(event.parameters["feature.data.ext.preparing_sync_latency_ms_bucketed"] != nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Failing to create the account for this device ends as FAILURE account_creation_failed and closes the choice sheet",
          .timeLimit(.minutes(1)))
    func syncingThisDeviceOnlyFails() async throws {
        ddgSyncing.createAccountError = NSError(domain: "TestDomain", code: 7)
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))

        vc.simplifiedCreateAccountAndStartSyncing(optionsViewModel: vc.viewModel)

        let event = try await nextSentEvent()
        #expect(event.status == .failure)
        #expect(event.parameters["feature.data.ext.status_reason"] == "account_creation_failed")
        #expect(event.parameters["feature.data.ext.last_step"] == "preparing_sync")
        #expect(event.parameters["feature.data.ext.error.domain"] == "TestDomain")
        #expect(vc.viewModel.connectingSheetPhase == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Backing up while an account is already stored ends as FAILURE already_signed_in", .timeLimit(.minutes(1)))
    func syncingThisDeviceOnlyWithStoredAccountFails() async throws {
        ddgSyncing.createAccountError = SyncError.accountAlreadyExists
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))

        vc.simplifiedCreateAccountAndStartSyncing(optionsViewModel: vc.viewModel)

        let event = try await nextSentEvent()
        #expect(event.status == .failure)
        #expect(event.parameters["feature.data.ext.status_reason"] == "already_signed_in")
        #expect(event.parameters["feature.data.ext.last_step"] == "preparing_sync")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Cancelling device auth ends as CANCELLED device_auth_cancelled, timed from when the prompt appeared", .timeLimit(.minutes(1)))
    func deviceAuthCancelled() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.syncSetupDeviceAuthWillAppear()
        now = now.addingTimeInterval(4)

        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .settingsNotSynced))

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "device_auth_cancelled")
        #expect(event.parameters["feature.data.ext.device_auth_shown"] == "true")
        #expect(event.parameters["feature.data.ext.last_step"] == "device_auth")
        #expect(event.parameters["feature.data.ext.last_step_latency_ms_bucketed"] == "3000")
    }

    @available(iOS 16, macOS 13, *)
    @Test("An OS error from device auth ends with its outcome",
          .timeLimit(.minutes(1)),
          arguments: [
            (LAError.Code.invalidContext, WideEventStatus.failure, "device_auth_error"),
            (.notInteractive, .failure, "device_auth_error"),
            (.biometryLockout, .cancelled, "device_auth_unavailable"),
            (.passcodeNotSet, .cancelled, "device_auth_unavailable")
          ])
    func deviceAuthSystemError(code: LAError.Code, expectedStatus: WideEventStatus, expectedReason: String) async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.authenticationError = .systemError(NSError(domain: LAErrorDomain, code: code.rawValue))
        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.syncSetupDeviceAuthWillAppear()

        await #expect(throws: SyncSettingsViewModel.UserAuthenticationError.authFailed) {
            try await vc.authenticateUser()
        }
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .settingsNotSynced))

        let event = try sentEvent()
        #expect(event.status == expectedStatus)
        #expect(event.parameters["feature.data.ext.status_reason"] == expectedReason)
        #expect(event.parameters["feature.data.ext.error.domain"] == (expectedStatus == .failure ? LAErrorDomain : nil))
        #expect(event.parameters["feature.data.ext.error.code"] == (expectedStatus == .failure ? String(code.rawValue) : nil))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A cancelled device auth after an OS error ends as CANCELLED device_auth_cancelled", .timeLimit(.minutes(1)))
    func deviceAuthCancelledAfterSystemError() async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.authenticationError = .systemError(NSError(domain: LAErrorDomain, code: LAError.Code.invalidContext.rawValue))
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.viewModel.anotherDevicePromptAppeared()
        try? await vc.authenticateUser()
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .thisDevice))

        vc.authenticationError = .failedToAuthenticate
        try? await vc.authenticateUser()
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .thisDevice))
        vc.viewModel.dismissAnotherDevicePrompt()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "device_auth_cancelled")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing a sheet after an OS error from device auth ends as FAILURE device_auth_error", .timeLimit(.minutes(1)))
    func deviceAuthSystemErrorOnChoiceSheet() async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.authenticationError = .systemError(NSError(domain: LAErrorDomain, code: LAError.Code.invalidContext.rawValue))
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.viewModel.anotherDevicePromptAppeared()
        try? await vc.authenticateUser()
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .thisDevice))
        #expect(wideEvent.completions.isEmpty)

        vc.viewModel.dismissAnotherDevicePrompt()

        let event = try sentEvent()
        #expect(event.status == .failure)
        #expect(event.parameters["feature.data.ext.status_reason"] == "device_auth_error")
        #expect(event.parameters["feature.data.ext.error.domain"] == LAErrorDomain)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A device without a passcode ends as CANCELLED device_auth_unavailable without showing the prompt", .timeLimit(.minutes(1)))
    func deviceAuthUnavailable() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.canShowDeviceAuthPromptValue = false
        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.syncSetupDeviceAuthWillAppear()

        vc.fireSyncSetupPixel(event: .authenticationResult(.unconfigured, source: .settingsNotSynced))

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "device_auth_unavailable")
        #expect(event.parameters["feature.data.ext.device_auth_shown"] == "false")
        #expect(event.parameters["feature.data.ext.last_step"] == "started")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Failing device auth on a sheet that stays open keeps the attempt, and closing the sheet ends it with that reason",
          .timeLimit(.minutes(1)),
          arguments: [
            (SyncSettingsViewModel.SetupAuthenticationResult.failed, "device_auth_cancelled"),
            (.unconfigured, "device_auth_unavailable")
          ])
    func deviceAuthFailsOnChoiceSheet(result: SyncSettingsViewModel.SetupAuthenticationResult, expectedReason: String) throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.viewModel.anotherDevicePromptAppeared()
        vc.syncSetupDeviceAuthWillAppear()

        vc.fireSyncSetupPixel(event: .authenticationResult(result, source: .thisDevice))
        #expect(wideEvent.completions.isEmpty)

        vc.viewModel.dismissAnotherDevicePrompt()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == expectedReason)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Retrying device auth on the recover sheet and passing keeps the attempt going to the next step", .timeLimit(.minutes(1)))
    func deviceAuthRetriedOnRecoverSheet() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .recover)
        vc.viewModel.isRecoverSyncedDataSheetVisible = true
        vc.syncSetupDeviceAuthWillAppear()
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .recover))

        vc.syncSetupDeviceAuthWillAppear()
        vc.fireSyncSetupPixel(event: .authenticationResult(.succeeded, source: .recover))
        vc.recoverSyncedDataSheetClosed()

        let event = try sentEvent()
        #expect(event.parameters["feature.data.ext.status_reason"] == "user_closed")
        #expect(event.parameters["feature.data.ext.steps"] == "started,device_auth")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Passing device auth keeps the attempt open with device_auth in steps", .timeLimit(.minutes(1)))
    func deviceAuthSucceeds() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.syncSetupDeviceAuthWillAppear()

        vc.fireSyncSetupPixel(event: .authenticationResult(.succeeded, source: .settingsNotSynced))

        let attempt = try startedAttempt()
        #expect(attempt.deviceAuthShown)
        #expect(attempt.steps == [.started, .deviceAuth])
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Device auth letting the user through within the grace period is sent as device_auth_grace_period true",
          .timeLimit(.minutes(1)))
    func deviceAuthPassedWithinGracePeriod() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))

        vc.syncSetupDeviceAuthPassed(withinGracePeriod: true)
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.viewModel.anotherDevicePromptAppeared()
        vc.viewModel.dismissAnotherDevicePrompt()

        let event = try sentEvent()
        #expect(event.parameters["feature.data.ext.device_auth_grace_period"] == "true")
        #expect(event.parameters["feature.data.ext.device_auth_shown"] == "false")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Scanning, showing and entering a code record code_entry and code_screen in order", .timeLimit(.minutes(1)))
    func codeScreens() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.pairing))

        vc.scanQRCodeScreenShown()
        vc.barcodeScreenShown()
        vc.syncCodeSheetDismissed()
        vc.codeEntryScreenShown()

        #expect(try startedAttempt().steps == [.started, .codeEntry, .codeScreen, .codeEntry])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Camera permission is the state when the attempt ends",
          .timeLimit(.minutes(1)),
          arguments: [
            (true, SyncSetupWideEventData.CameraPermission.granted),
            (false, .denied)
          ])
    func cameraPermission(granted: Bool, expectedPermission: SyncSetupWideEventData.CameraPermission) async throws {
        cameraAuthorization.requestAccessResult = granted
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.scanQRCodeScreenShown()
        #expect(try startedAttempt().cameraPermission == .notDetermined)

        await vc.checkCameraPermission(model: ScanOrPasteCodeViewModel(codeForDisplayOrPasting: "", qrCodeString: "", source: .connect))

        #expect(try startedAttempt().cameraPermission == expectedPermission)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the scanner ends as CANCELLED user_closed", .timeLimit(.minutes(1)))
    func closingScanner() async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        let navigationController = UINavigationController(rootViewController: vc)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigationController
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let scanModel = ScanOrPasteCodeViewModel(codeForDisplayOrPasting: "", qrCodeString: "", source: .connect)
        await withCheckedContinuation { continuation in
            navigationController.present(UIHostingController(rootView: ScanQRCodeView(model: scanModel)), animated: false) {
                continuation.resume()
            }
        }
        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.scanQRCodeScreenShown()

        vc.codeCollectionCancelled(source: .connect)

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "user_closed")
        #expect(event.parameters["feature.data.ext.last_step"] == "code_entry")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Swiping the scanner away on iPad ends as CANCELLED user_closed", .timeLimit(.minutes(1)))
    func swipingScannerAway() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        let scanner = UINavigationController(rootViewController: UIViewController())
        scanner.modalPresentationStyle = .formSheet
        vc.scanCodeNavigationController = scanner
        vc.scanSetupSource = .connect
        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.scanQRCodeScreenShown()

        vc.presentationControllerDidDismiss(try #require(scanner.presentationController))

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "user_closed")
        #expect(event.parameters["feature.data.ext.last_step"] == "code_entry")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Dismissing another sheet leaves the attempt open", .timeLimit(.minutes(1)))
    func dismissingOtherSheet() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        let scanner = UINavigationController(rootViewController: UIViewController())
        let otherSheet = UIViewController()
        vc.scanCodeNavigationController = scanner
        vc.scanSetupSource = .connect
        vc.startSyncSetupAttempt(for: .setup(.pairing))

        vc.presentationControllerDidDismiss(try #require(otherSheet.presentationController))

        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the recover sheet ends as CANCELLED user_closed with setup_mode recovery", .timeLimit(.minutes(1)))
    func closingRecoverSheet() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .recover)

        vc.recoverSyncedDataSheetClosed()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "user_closed")
        #expect(event.parameters["feature.data.ext.setup_mode"] == "recovery")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A connection error ends the attempt with its classified outcome",
          .timeLimit(.minutes(1)),
          arguments: [
            (SyncConnectionError.unableToRecognizeCode, WideEventStatus.cancelled, "code_rejected"),
            (.thirdPartyAccountAlreadyUpgraded, .cancelled, "already_upgraded"),
            (.transportFailure, .failure, "transport_failure")
          ])
    func connectionErrorEndsAttempt(error: SyncConnectionError, expectedStatus: WideEventStatus, expectedReason: String) async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.pairing))
        vc.scanQRCodeScreenShown()

        await vc.controllerDidError(error, underlyingError: nil, setupRole: .receiver(.exchange, .qrCode))

        let event = try sentEvent()
        #expect(event.status == expectedStatus)
        #expect(event.parameters["feature.data.ext.status_reason"] == expectedReason)
        #expect(event.parameters["feature.data.ext.last_step"] == "code_entry")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Pairing with a device already in the account ends as CANCELLED already_paired", .timeLimit(.minutes(1)))
    func alreadyPaired() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.pairing))

        vc.controllerDidCompletePairingWithAlreadyConnectedAccount(setupRole: .receiver(.exchange, .qrCode))

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "already_paired")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Failing to remove the preserved account before a server call ends as FAILURE local_storage_failed", .timeLimit(.minutes(1)))
    func failingToRemovePreservedAccount() async throws {
        ddgSyncing.account = makeAccount()
        ddgSyncing.removePreservedSyncAccountError = NSError(domain: "test.local-remove", code: 7)
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .recover)
        vc.needsPreservedAccountCleanupBeforeServerOperation = true

        let allowed = await vc.controllerWillPerformServerSyncOperation(setupRole: .receiver(.recovery, .pastedCode))

        #expect(!allowed)
        let event = try sentEvent()
        #expect(event.status == .failure)
        #expect(event.parameters["feature.data.ext.status_reason"] == "local_storage_failed")
        #expect(event.parameters["feature.data.ext.error.domain"] == "test.local-remove")
        #expect(event.parameters["feature.data.ext.error.code"] == "7")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Failing to prepare the code ends as FAILURE", .timeLimit(.minutes(1)))
    func codePreparationFails() async throws {
        let vc = makeViewController(source: Constants.settingsPage)
        let connectionController = MockSyncConnectionControlling()
        connectionController.startConnectModeError = NSError(domain: "TestDomain", code: 3)
        vc.connectionController = connectionController
        vc.startSyncSetupAttempt(for: .setup(.pairing))

        vc.showSyncWithAnotherDevice()

        let event = try await nextSentEvent()
        #expect(event.status == .failure)
        #expect(event.parameters["feature.data.ext.status_reason"] == "unexpected_failure")
        #expect(event.parameters["feature.data.ext.error.domain"] == "TestDomain")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The success screen ends as SUCCESS with the step it shows",
          .timeLimit(.minutes(1)),
          arguments: [
            (SyncSettingsViewModel.PreservedAccountContinuation.setup(.simplifiedToggle), SyncSettingsViewModel.SuccessDestination.newlySyncing, "recovery_code_shown"),
            (.setup(.pairing), .newlySyncing, "recovery_code_shown"),
            (.setup(.pairing), .alreadySyncing, "success_screen_shown"),
            (.recover, .recovery, "success_screen_shown")
          ])
    func successScreen(continuation: SyncSettingsViewModel.PreservedAccountContinuation,
                       destination: SyncSettingsViewModel.SuccessDestination,
                       expectedLastStep: String) throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: continuation)

        vc.presentSuccessScreen(destination: destination)

        let event = try sentEvent()
        #expect(event.status == .success)
        #expect(event.parameters["feature.data.ext.last_step"] == expectedLastStep)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Success while the connecting animation runs ends the attempt only when the success screen appears", .timeLimit(.minutes(1)))
    func successAfterConnectingAnimation() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .recover)
        vc.viewModel.connectingSheetPhase = .connecting(isRecovery: true)

        vc.presentSuccessScreen(destination: .recovery)
        #expect(wideEvent.completions.isEmpty)

        vc.viewModel.connectingAnimationDidFinish()

        let event = try sentEvent()
        #expect(event.status == .success)
        #expect(event.parameters["feature.data.ext.last_step"] == "success_screen_shown")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed login after a pairing account switch ends as FAILURE transport_failure", .timeLimit(.minutes(1)))
    func pairingAccountSwitchLoginFails() async throws {
        ddgSyncing.account = makeAccount()
        ddgSyncing.spyLogin = { _, _, _ in throw NSError(domain: "TestDomain", code: 5) }
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.pairing))

        await vc.controllerDidFindTwoAccountsDuringRecovery(SyncCode.RecoveryKey(userId: "other-user", primaryKey: Data()),
                                                            setupRole: .receiver(.exchange, .qrCode),
                                                            shouldPromptBeforeSwitchingAccounts: false)

        let event = try sentEvent()
        #expect(event.status == .failure)
        #expect(event.parameters["feature.data.ext.status_reason"] == "transport_failure")
        #expect(event.parameters["feature.data.ext.account_switch"] == "true")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The account switch prompt is a confirmation_screen step that stops preparing sync time", .timeLimit(.minutes(1)))
    func accountSwitchPrompt() throws {
        ddgSyncing.account = makeAccount()
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .recover)
        vc.syncSetupAttemptTracker.recordStep(.preparingSync)
        now = now.addingTimeInterval(1)

        vc.promptToSwitchAccounts(recoveryKey: SyncCode.RecoveryKey(userId: "other-user", primaryKey: Data()))
        now = now.addingTimeInterval(60)
        vc.syncSetupAttemptTracker.end(.accountSwitchDeclined)

        let event = try sentEvent()
        #expect(event.parameters["feature.data.ext.steps"] == "started,preparing_sync,confirmation_screen")
        #expect(event.parameters["feature.data.ext.preparing_sync_latency_ms_bucketed"] == "1000")
        #expect(event.parameters["feature.data.ext.status_reason"] == "account_switch_declined")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Switching accounts records account_switch and ends with the login outcome",
          .timeLimit(.minutes(1)),
          arguments: [
            (nil, WideEventStatus.success, nil),
            (SyncError.unexpectedStatusCode(401), .failure, "invalid_credentials")
          ] as [(SyncError?, WideEventStatus, String?)])
    func switchingAccounts(loginError: SyncError?, expectedStatus: WideEventStatus, expectedReason: String?) async throws {
        ddgSyncing.account = makeAccount()
        ddgSyncing.spyLogin = { _, _, _ in
            if let loginError { throw loginError }
            return []
        }
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .recover)

        await vc.switchAccounts(recoveryKey: SyncCode.RecoveryKey(userId: "other-user", primaryKey: Data()))

        let event = try sentEvent()
        #expect(event.status == expectedStatus)
        #expect(event.parameters["feature.data.ext.account_switch"] == "true")
        #expect(event.parameters["feature.data.ext.status_reason"] == expectedReason)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A v2 deep link starts a deep_link attempt in multi_device and sends its code as a link", .timeLimit(.minutes(1)))
    func pairingV2DeepLinkStartsAttempt() async throws {
        let vc = makeViewController(source: nil)
        let connectionController = MockSyncConnectionControlling()
        vc.connectionController = connectionController
        vc.pairingInfo = try makePairingV2Info()

        vc.startPairingIfNecessary()

        let attempt = try startedAttempt()
        #expect(attempt.contextData.name == "deep_link")
        #expect(attempt.setupMode == .multiDevice)
        while connectionController.syncCodeEnteredCalls.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(connectionController.syncCodeEnteredCalls.first?.codeSource == .deepLink)
        #expect(attempt.steps == [.started, .deviceAuth])
        #expect(attempt.deviceAuthGracePeriod == false)
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Cancelling device auth for a v2 deep link ends as CANCELLED device_auth_cancelled", .timeLimit(.minutes(1)))
    func pairingV2DeepLinkDeviceAuthCancelled() async throws {
        let vc = makeViewController(source: nil)
        vc.authenticationError = .failedToAuthenticate
        vc.pairingInfo = try makePairingV2Info()

        vc.startPairingIfNecessary()

        let event = try await nextSentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "device_auth_cancelled")
        #expect(event.parameters["feature.data.ext.steps"] == "started,device_auth")
        #expect(event.parameters["feature.data.ext.device_auth_grace_period"] == nil)
        #expect(try startedAttempt().contextData.name == "deep_link")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Cancelling the legacy deep link confirmation ends as CANCELLED sync_confirmation_denied", .timeLimit(.minutes(1)))
    func legacyDeepLinkConfirmationCancelled() throws {
        let vc = makeViewController(source: nil, enabledFeatureFlags: [.syncCanUseV2ConnectFlow, .syncCanUseExchangeV2Point1])
        vc.pairingInfo = try makeLegacyPairingInfo(exchangeKey: SyncCode.ExchangeKey(keyId: "key-id", publicKey: Data("public-key".utf8)))

        vc.startPairingIfNecessary()
        #expect(wideEvent.completions.isEmpty)
        vc.handlePairingCancellation()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "sync_confirmation_denied")
        #expect(event.parameters["feature.data.ext.steps"] == "started,confirmation_screen")
        #expect(event.parameters["feature.data.ext.setup_mode"] == "multi_device")
        #expect(event.parameters["feature.data.ext.flow_version"] == "v1")
        #expect(try startedAttempt().contextData.name == "deep_link")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Confirming the legacy deep link keeps the attempt going through device auth", .timeLimit(.minutes(1)))
    func legacyDeepLinkConfirmed() async throws {
        let vc = makeViewController(source: nil)
        vc.authenticationError = .noAuthAvailable
        vc.canShowDeviceAuthPromptValue = false
        vc.pairingInfo = try makeLegacyPairingInfo(exchangeKey: SyncCode.ExchangeKey(keyId: "key-id", publicKey: Data("public-key".utf8)))

        vc.startPairingIfNecessary()
        vc.handlePairingConfirmation()

        let event = try await nextSentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "device_auth_unavailable")
        #expect(event.parameters["feature.data.ext.steps"] == "started,confirmation_screen,sync_confirmation")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A legacy deep link without an exchange code ends as CANCELLED code_rejected", .timeLimit(.minutes(1)))
    func legacyDeepLinkRejected() throws {
        let vc = makeViewController(source: nil)
        vc.pairingInfo = try makeLegacyPairingInfo(exchangeKey: nil)

        vc.startPairingIfNecessary()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "code_rejected")
        #expect(try startedAttempt().contextData.name == "deep_link")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Accepting the restore offer in Settings keeps the attempt, with restore_offer in steps and setup_mode recovery",
          .timeLimit(.minutes(1)))
    func acceptingRestoreOffer() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))

        vc.showAutoRestoreReady(for: .setup(.simplifiedToggle))
        vc.showRecoveringDataAutoRestore()

        let attempt = try startedAttempt()
        #expect(attempt.steps == [.started, .restoreOffer, .preparingSync])
        #expect(attempt.setupMode == .recovery)
        #expect(attempt.initialSetupMode == .singleDevice)
        #expect(attempt.contextData.name == "settings_page")
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Failing device auth after Resume keeps the restore offer's attempt, so a retry that resumes is still recorded",
          .timeLimit(.minutes(1)))
    func restoreOfferDeviceAuthRetried() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.showAutoRestoreReady(for: .setup(.simplifiedToggle))
        vc.syncSetupDeviceAuthWillAppear()

        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .sessionRestore))
        #expect(wideEvent.completions.isEmpty)

        vc.syncSetupDeviceAuthWillAppear()
        vc.fireSyncSetupPixel(event: .authenticationResult(.succeeded, source: .sessionRestore))
        vc.showRecoveringDataAutoRestore()
        vc.restoreOfferClosed()

        let attempt = try startedAttempt()
        #expect(attempt.steps == [.started, .restoreOffer, .deviceAuth, .preparingSync])
        #expect(attempt.setupMode == .recovery)
        #expect(wideEvent.completions.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the restore offer after failing device auth ends with the auth reason", .timeLimit(.minutes(1)))
    func restoreOfferClosedAfterDeviceAuthFailed() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.showAutoRestoreReady(for: .setup(.simplifiedToggle))
        vc.syncSetupDeviceAuthWillAppear()
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .sessionRestore))

        vc.restoreOfferClosed()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "device_auth_cancelled")
        #expect(event.parameters["feature.data.ext.steps"] == "started,restore_offer,device_auth")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Continuing setup after failing device auth on the restore offer doesn't carry that failure to the next sheet",
          .timeLimit(.minutes(1)))
    func restoreOfferContinueSetupAfterDeviceAuthFailed() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.showAutoRestoreReady(for: .setup(.simplifiedToggle))
        vc.fireSyncSetupPixel(event: .authenticationResult(.failed, source: .sessionRestore))

        vc.continueAfterPreservedAccountRemoval(.setup(.simplifiedToggle))
        vc.viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        vc.viewModel.anotherDevicePromptAppeared()
        vc.viewModel.dismissAnotherDevicePrompt()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "user_closed")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the restore offer without acting on it ends as CANCELLED user_closed", .timeLimit(.minutes(1)))
    func restoreOfferClosedByUser() throws {
        let vc = makeViewController(source: Constants.settingsPage)
        vc.startSyncSetupAttempt(for: .setup(.simplifiedToggle))
        vc.showAutoRestoreReady(for: .setup(.simplifiedToggle))

        vc.restoreOfferClosed()

        let event = try sentEvent()
        #expect(event.status == .cancelled)
        #expect(event.parameters["feature.data.ext.status_reason"] == "user_closed")
        #expect(event.parameters["feature.data.ext.steps"] == "started,restore_offer")
    }

    private func makePairingV2Info() throws -> PairingInfo {
        PairingInfo(pairingV2URL: try #require(URL(string: "https://duckduckgo.com/sync/pairing/#&code2=abc")), deviceName: "")
    }

    private func makeLegacyPairingInfo(exchangeKey: SyncCode.ExchangeKey?) throws -> PairingInfo {
        let connect = exchangeKey == nil ? SyncCode.ConnectCode(deviceId: "device-id", secretKey: Data("secret".utf8)) : nil
        let syncCode = SyncCode(recovery: nil, connect: connect, exchangeKey: exchangeKey)
        return PairingInfo(base64Code: try syncCode.toJSON().base64EncodedString(), deviceName: "Android")
    }

    private func sentEvent() throws -> (status: WideEventStatus, parameters: [String: String]) {
        #expect(wideEvent.completions.count == 1)
        let (data, status) = try #require(wideEvent.completions.last)
        return (status, data.pixelParameters().merging(data.errorData?.pixelParameters() ?? [:]) { _, new in new })
    }

    private func nextSentEvent() async throws -> (status: WideEventStatus, parameters: [String: String]) {
        while wideEvent.completions.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return try sentEvent()
    }

    private func startedAttempt() throws -> SyncSetupWideEventData {
        try #require(wideEvent.started.last as? SyncSetupWideEventData)
    }

    private func makeTracker() -> SyncSetupAttemptTracker {
        SyncSetupAttemptTracker(wideEvent: wideEvent,
                                isEnabled: { [unowned self] in isWideEventEnabled },
                                now: { [unowned self] in now })
    }

    private func makeViewController(source: String?,
                                    enabledFeatureFlags: [FeatureFlag] = [],
                                    tracker: SyncSetupAttemptTracker? = nil) -> SpySyncSettingsViewController {
        SpySyncSettingsViewController(syncService: ddgSyncing,
                                   syncBookmarksAdapter: syncBookmarksAdapter,
                                   syncCredentialsAdapter: syncCredentialsAdapter,
                                   syncCreditCardsAdapter: syncCreditCardsAdapter,
                                   syncPausedStateManager: CapturingSyncPausedStateManager(),
                                   source: source,
                                   featureFlagger: MockFeatureFlagger(enabledFeatureFlags: enabledFeatureFlags),
                                   syncAutoRestoreHandler: MockSyncAutoRestoreHandler(),
                                   pixelFiring: PixelKitMock(),
                                   cameraAuthorization: cameraAuthorization,
                                   syncPromoStorage: MockKeyValueStore().keyedStoring(),
                                   syncSetupAttemptTracker: tracker ?? makeTracker())
    }

    private func makeAccount() -> SyncAccount {
        SyncAccount(deviceId: "device-id",
                    deviceName: "iPhone",
                    deviceType: "iPhone",
                    userId: "user-id",
                    primaryKey: Data(),
                    secretKey: Data(),
                    token: "token",
                    state: .active)
    }
}

private final class SpySyncSettingsViewController: SyncSettingsViewController {

    var canShowDeviceAuthPromptValue = true
    var authenticationError: UserAuthenticator.AuthError?

    override var canShowDeviceAuthPrompt: Bool {
        canShowDeviceAuthPromptValue
    }

    override func authenticateUser(completion: @escaping (UserAuthenticator.AuthError?) -> Void) {
        completion(authenticationError)
    }

    override func dismissPresentedViewController(completion: (() -> Void)? = nil) {
        completion?()
    }

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        completion?()
    }
}

private final class MockSyncCameraAuthorization: SyncCameraAuthorizing {
    var authorizationStatus: AVAuthorizationStatus = .notDetermined
    var requestAccessResult = false

    func requestAccess() async -> Bool {
        authorizationStatus = requestAccessResult ? .authorized : .denied
        return requestAccessResult
    }
}
