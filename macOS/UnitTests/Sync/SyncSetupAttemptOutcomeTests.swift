//
//  SyncSetupAttemptOutcomeTests.swift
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
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import Testing
@_spi(Testing) import WideEvent
@testable import DDGSync
@testable import DuckDuckGo_Privacy_Browser
@testable import SyncUI_macOS

@MainActor
@Suite("Sync setup attempt steps and outcomes")
final class SyncSetupAttemptOutcomeTests {

    private let wideEvent = WideEventMock()
    private let authenticator = OutcomeStubUserAuthenticator()
    private let syncService = MockDDGSyncing(authState: .inactive, scheduler: CapturingScheduler(), isSyncInProgress: false)
    private let connectionController = MockSyncConnectionControlling()
    private let keyValueStore = MockKeyValueStore()
    private let dialogModel = ManagementDialogModel()
    private var confirmsPairingV2 = true
    private lazy var tracker = SyncSetupAttemptTracker(wideEvent: wideEvent, isEnabled: { true })
    private lazy var controller = makeController(dialogModel: dialogModel)

    private func makeController(dialogModel: ManagementDialogModel) -> SyncDialogController {
        SyncDialogController(
            syncService: syncService,
            managementDialogModel: dialogModel,
            userAuthenticator: authenticator,
            syncPausedStateManager: MockSyncPausedStateManaging(),
            connectionControllerFactory: { [connectionController] _, _ in connectionController },
            featureFlagger: MockSyncFeatureFlagger(),
            pixelFiring: PixelKitMock(),
            keyValueStore: keyValueStore,
            confirmCloseSetup: { true },
            confirmPairingV2Setup: { [unowned self] _ in confirmsPairingV2 },
            deviceNameProvider: { "Test Mac" },
            syncSetupAttemptTracker: tracker
        )
    }

    private var completed: (attempt: SyncSetupWideEventData, status: WideEventStatus)? {
        guard wideEvent.completions.count == 1, let completion = wideEvent.completions.first,
              let attempt = completion.0 as? SyncSetupWideEventData else {
            return nil
        }
        return (attempt, completion.1)
    }

    private var openAttempt: SyncSetupWideEventData? {
        wideEvent.started.compactMap { $0 as? SyncSetupWideEventData }.last
    }

    private func waitForDialog(_ matches: (ManagementDialogKind?) -> Bool) async throws {
        for _ in 0..<200 where !matches(dialogModel.currentDialog) {
            await Task.yield()
        }
        try #require(matches(dialogModel.currentDialog))
    }

    private func expectOutcome(_ outcome: SyncSetupWideEventData.Outcome) throws {
        let completed = try #require(completed)
        #expect(completed.status == outcome.status)
        #expect(completed.attempt.statusReason == outcome.statusReason)
    }

    @available(macOS 13, *)
    @Test("Back up for this device only succeeds when the recovery code is shown", .timeLimit(.minutes(1)))
    func backUpThisDeviceOnlySucceeds() async throws {
        await controller.syncWithServerPressed()
        await controller.syncThisDeviceOnlyFromPrompt()

        let completed = try #require(completed)
        #expect(completed.status == .success())
        #expect(completed.attempt.steps == [.started, .choiceScreen, .deviceAuth, .preparingSync, .accountCreated, .recoveryCodeShown])
        #expect(completed.attempt.setupMode == .singleDevice)
        #expect(completed.attempt.deviceAuthGracePeriod == false)
    }

    @available(macOS 13, *)
    @Test("Device auth within the grace period skips the prompt and sends device_auth_grace_period true", .timeLimit(.minutes(1)))
    func gracePeriodSkipsPrompt() async throws {
        authenticator.isPromptNeeded = false

        await controller.syncWithServerPressed()
        await controller.syncThisDeviceOnlyFromPrompt()

        let completed = try #require(completed)
        #expect(completed.attempt.deviceAuthShown == false)
        #expect(completed.attempt.deviceAuthGracePeriod == true)
        #expect(!completed.attempt.steps.contains(.deviceAuth))
    }

    @available(macOS 13, *)
    @Test("Creating the account fails with already_signed_in or account creation failure", .timeLimit(.minutes(1)),
          arguments: [true, false])
    func accountCreationFailure(accountAlreadyExists: Bool) async throws {
        syncService.createAccountError = accountAlreadyExists ? SyncError.accountAlreadyExists : SyncError.noResponseBody

        await controller.syncWithServerPressed()
        await controller.syncThisDeviceOnlyFromPrompt()

        try expectOutcome(accountAlreadyExists ? .alreadySignedIn : SyncConnectionError.accountCreationFailed.syncSetupWideEventOutcome)
    }

    @available(macOS 13, *)
    @Test("Choosing another device from Back up switches to multi_device and closing the fallback ends the attempt", .timeLimit(.minutes(1)))
    func backUpPairingThenFallbackClosed() async throws {
        await controller.syncWithServerPressed()
        await controller.syncWithAnotherDeviceFromPrompt()
        try await waitForDialog { if case .syncWithAnotherDevice = $0 { true } else { false } }

        await dialogModel.cancelPressedWithConfirmation()
        try await waitForDialog { $0 == .syncThisDeviceFallback }
        #expect(wideEvent.completions.isEmpty)
        dialogModel.cancelPressed()

        try expectOutcome(.userClosedSyncThisDeviceFallback)
        let attempt = try #require(completed?.attempt)
        #expect(attempt.initialSetupMode == .singleDevice)
        #expect(attempt.setupMode == .multiDevice)
        #expect(attempt.syncThisDeviceFallback == true)
        #expect(attempt.steps == [.started, .choiceScreen, .deviceAuth, .codeScreen, .syncThisDeviceOffer])
    }

    @available(macOS 13, *)
    @Test("Syncing this device from the fallback switches to single_device and succeeds", .timeLimit(.minutes(1)))
    func fallbackSyncThisDeviceSucceeds() async throws {
        await controller.syncWithAnotherDevicePressed(source: nil)
        try await waitForDialog { if case .syncWithAnotherDevice = $0 { true } else { false } }
        await dialogModel.cancelPressedWithConfirmation()
        try await waitForDialog { $0 == .syncThisDeviceFallback }

        await controller.syncThisDeviceFromFallback()

        let completed = try #require(completed)
        #expect(completed.status == .success())
        #expect(completed.attempt.setupMode == .singleDevice)
        #expect(completed.attempt.steps.last == .recoveryCodeShown)
    }

    @available(macOS 13, *)
    @Test("Closing the recover screens ends the attempt as user_closed after code_entry", .timeLimit(.minutes(1)))
    func recoverClosed() async throws {
        await controller.recoverDataPressed()
        await controller.enterRecoveryCodePressed()
        try await waitForDialog { if case .enterRecoveryCode = $0 { true } else { false } }

        dialogModel.cancelPressed()

        try expectOutcome(.userClosed)
        #expect(completed?.attempt.steps == [.started, .deviceAuth, .codeEntry])
    }

    @available(macOS 13, *)
    @Test("Opening manual code entry from the code screen records code_entry", .timeLimit(.minutes(1)))
    func manualCodeEntryRecorded() async throws {
        await controller.syncWithAnotherDevicePressed(source: nil)
        try await waitForDialog { if case .syncWithAnotherDevice = $0 { true } else { false } }

        controller.enterCodeViewDidAppear()

        #expect(openAttempt?.steps == [.started, .deviceAuth, .codeScreen, .codeEntry])
    }

    @available(macOS 13, *)
    @Test("No device auth available ends the attempt as device_auth_unavailable", .timeLimit(.minutes(1)))
    func deviceAuthUnavailable() async throws {
        authenticator.isAuthAvailable = false
        authenticator.result = .noAuthAvailable

        await controller.syncWithAnotherDevicePressed(source: nil)

        try expectOutcome(.deviceAuthUnavailable)
        #expect(completed?.attempt.deviceAuthShown == false)
        #expect(completed?.attempt.steps.contains(.deviceAuth) == false)
    }

    @available(macOS 13, *)
    @Test("The device_auth step is recorded when the prompt appears, before the user answers it", .timeLimit(.minutes(1)))
    func deviceAuthRecordedBeforePrompt() async throws {
        var stepsDuringPrompt: [SyncSetupWideEventData.Step]?
        var shownDuringPrompt: Bool?
        authenticator.onAuthenticate = { [unowned self] in
            stepsDuringPrompt = openAttempt?.steps
            shownDuringPrompt = openAttempt?.deviceAuthShown
        }

        await controller.syncWithAnotherDevicePressed(source: nil)

        #expect(stepsDuringPrompt?.last == .deviceAuth)
        #expect(shownDuringPrompt == true)
    }

    @available(macOS 13, *)
    @Test("Cancelling device auth without the retry prompt ends the attempt as device_auth_cancelled", .timeLimit(.minutes(1)))
    func deviceAuthCancelledWithoutPrompt() async throws {
        keyValueStore.set(2, forKey: "sync.authentication-cancelled-prompt.presented-count")
        authenticator.result = .failure

        await controller.syncWithAnotherDevicePressed(source: nil)

        try expectOutcome(.deviceAuthCancelled)
        #expect(completed?.attempt.deviceAuthShown == true)
        #expect(completed?.attempt.steps.last == .deviceAuth)
    }

    @available(macOS 13, *)
    @Test("Closing the auth-cancelled prompt ends the attempt as device_auth_cancelled", .timeLimit(.minutes(1)),
          arguments: [false, true])
    func authCancelledPromptClosed(offersRetry: Bool) async throws {
        keyValueStore.set(offersRetry ? 0 : 1, forKey: "sync.authentication-cancelled-prompt.presented-count")
        authenticator.result = .failure
        await controller.syncWithAnotherDevicePressed(source: nil)
        #expect(dialogModel.currentDialog == .syncAuthenticationCancelled)
        #expect(wideEvent.completions.isEmpty)

        await controller.authenticationCancelledPromptClosePressed()

        try expectOutcome(.deviceAuthCancelled)
    }

    @available(macOS 13, *)
    @Test("Passing device auth on retry continues the attempt with device_auth_grace_period false", .timeLimit(.minutes(1)))
    func authRetrySucceeds() async throws {
        authenticator.result = .failure
        await controller.syncWithAnotherDevicePressed(source: nil)
        authenticator.result = .success

        await controller.authenticationCancelledPromptClosePressed()
        try await waitForDialog { if case .syncWithAnotherDevice = $0 { true } else { false } }

        #expect(wideEvent.completions.isEmpty)
        #expect(openAttempt?.deviceAuthGracePeriod == false)
        #expect(openAttempt?.steps == [.started, .deviceAuth, .codeScreen])
    }

    @available(macOS 13, *)
    @Test("Denying the pairing V2 confirmation ends the attempt as sync_confirmation_denied", .timeLimit(.minutes(1)))
    func pairingV2ConfirmationDenied() async throws {
        confirmsPairingV2 = false
        await controller.syncWithAnotherDevicePressed(source: nil)

        _ = await controller.controllerShouldJoinPairingV2Peer(peerName: "Phone", peerKind: .ddg)

        try expectOutcome(.syncConfirmationDenied)
    }

    @available(macOS 13, *)
    @Test("Declining the account switch ends the attempt as account_switch_declined", .timeLimit(.minutes(1)))
    func accountSwitchDeclined() async throws {
        controller.devices = [SyncDevice(kind: .desktop, name: "A", id: "a"), SyncDevice(kind: .desktop, name: "B", id: "b")]
        await controller.recoverDataPressed()

        await controller.controllerDidFindTwoAccountsDuringRecovery(Self.recoveryKey, setupRole: .sharer, shouldPromptBeforeSwitchingAccounts: true)
        dialogModel.endFlow()

        try expectOutcome(.accountSwitchDeclined)
        #expect(completed?.attempt.steps.last == .confirmationScreen)
    }

    @available(macOS 13, *)
    @Test("Closing a later flow after a declined account switch ends it as user_closed", .timeLimit(.minutes(1)))
    func laterFlowAfterDeclinedSwitch() async throws {
        controller.devices = [SyncDevice(kind: .desktop, name: "A", id: "a"), SyncDevice(kind: .desktop, name: "B", id: "b")]
        await controller.recoverDataPressed()
        await controller.controllerDidFindTwoAccountsDuringRecovery(Self.recoveryKey, setupRole: .sharer, shouldPromptBeforeSwitchingAccounts: true)
        dialogModel.endFlow()

        await controller.recoverDataPressed()
        dialogModel.cancelPressed()

        let reasons = wideEvent.completions.map { ($0.0 as? SyncSetupWideEventData)?.statusReason }
        #expect(reasons == [SyncSetupWideEventData.StatusReason.accountSwitchDeclined, SyncSetupWideEventData.StatusReason.userClosed])
    }

    @available(macOS 13, *)
    @Test("Closing a later flow after a confirmed account switch ends it as user_closed", .timeLimit(.minutes(1)))
    func laterFlowAfterConfirmedSwitch() async throws {
        controller.devices = [SyncDevice(kind: .desktop, name: "A", id: "a"), SyncDevice(kind: .desktop, name: "B", id: "b")]
        await controller.recoverDataPressed()
        await controller.controllerDidFindTwoAccountsDuringRecovery(Self.recoveryKey, setupRole: .sharer, shouldPromptBeforeSwitchingAccounts: true)
        dialogModel.userConfirmedSwitchAccounts(recoveryCode: "")
        #expect(dialogModel.shouldShowSwitchAccountsMessage == false)

        await controller.recoverDataPressed()
        dialogModel.cancelPressed()

        let reasons = wideEvent.completions.map { ($0.0 as? SyncSetupWideEventData)?.statusReason }
        #expect(!reasons.contains(SyncSetupWideEventData.StatusReason.accountSwitchDeclined))
        #expect(reasons.last == SyncSetupWideEventData.StatusReason.userClosed)
    }

    @available(macOS 13, *)
    @Test("Switching accounts records account_switch and succeeds when the recovery code is shown", .timeLimit(.minutes(1)))
    func accountSwitchSucceeds() async throws {
        await controller.recoverDataPressed()

        await controller.controllerDidFindTwoAccountsDuringRecovery(Self.recoveryKey, setupRole: .sharer, shouldPromptBeforeSwitchingAccounts: false)

        let completed = try #require(completed)
        #expect(completed.status == .success())
        #expect(completed.attempt.accountSwitch)
        #expect(completed.attempt.steps.suffix(2) == [.preparingSync, .recoveryCodeShown])
    }

    @available(macOS 13, *)
    @Test("A failed account switch ends the attempt with the login failure", .timeLimit(.minutes(1)))
    func accountSwitchLoginFails() async throws {
        syncService.spyLogin = { _, _, _ in throw SyncError.unexpectedStatusCode(401) }
        await controller.recoverDataPressed()

        await controller.controllerDidFindTwoAccountsDuringRecovery(Self.recoveryKey, setupRole: .sharer, shouldPromptBeforeSwitchingAccounts: false)

        try expectOutcome(SyncConnectionError(loginError: SyncError.unexpectedStatusCode(401)).syncSetupWideEventOutcome)
        #expect(completed?.attempt.accountSwitch == true)
    }

    @available(macOS 13, *)
    @Test("Every connection error ends the attempt with its classified outcome", .timeLimit(.minutes(1)),
          arguments: [SyncConnectionError.unableToRecognizeCode, .syncCancelledFromOtherDevice, .pollingForRecoveryKeyTimedOut, .failedToLogIn])
    func connectionErrorEndsAttempt(error: SyncConnectionError) async throws {
        await controller.syncWithAnotherDevicePressed(source: nil)

        await controller.controllerDidError(error, underlyingError: nil, setupRole: .sharer)

        try expectOutcome(error.syncSetupWideEventOutcome)
    }

    @available(macOS 13, *)
    @Test("Pairing with the account this device already uses ends the attempt as already_paired", .timeLimit(.minutes(1)))
    func alreadyPaired() async throws {
        await controller.syncWithAnotherDevicePressed(source: nil)

        controller.controllerDidCompletePairingWithAlreadyConnectedAccount(setupRole: .sharer)

        try expectOutcome(.alreadyPaired)
    }

    @available(macOS 13, *)
    @Test("A failure to prepare the code ends the attempt as unexpected_failure", .timeLimit(.minutes(1)))
    func codePreparationFails() async throws {
        connectionController.startConnectModeError = SyncError.noResponseBody

        await controller.syncWithAnotherDevicePressed(source: nil)
        for _ in 0..<200 where wideEvent.completions.isEmpty {
            await Task.yield()
        }

        try expectOutcome(SyncConnectionError.unexpectedFailure.syncSetupWideEventOutcome)
    }

    @available(macOS 13, *)
    @Test("A code preparation failure after the user closed the flow doesn't end the next attempt", .timeLimit(.minutes(1)))
    func lateCodePreparationFailureKeepsNextAttempt() async throws {
        var finishCodePreparation: CheckedContinuation<Void, Never>?
        connectionController.startConnectModeError = SyncError.noResponseBody
        connectionController.startConnectModeWillFinish = {
            await withCheckedContinuation { finishCodePreparation = $0 }
        }
        await controller.syncWithAnotherDevicePressed(source: nil)
        for _ in 0..<200 where finishCodePreparation == nil {
            await Task.yield()
        }

        dialogModel.cancelPressed()
        await controller.syncWithServerPressed()
        try #require(finishCodePreparation).resume()
        for _ in 0..<200 {
            await Task.yield()
        }

        let reasons = wideEvent.completions.map { ($0.0 as? SyncSetupWideEventData)?.statusReason }
        #expect(reasons == [SyncSetupWideEventData.StatusReason.userClosed])
        #expect(openAttempt?.setupMode == .singleDevice)
    }

    @available(macOS 13, *)
    @Test("Closing a flow doesn't end an attempt another window started", .timeLimit(.minutes(1)))
    func closingStaleFlowKeepsNewAttempt() async throws {
        let otherController = makeController(dialogModel: ManagementDialogModel())
        await controller.syncWithServerPressed()
        await otherController.recoverDataPressed()

        dialogModel.cancelPressed()

        #expect(wideEvent.completions.count == 1)
        #expect(openAttempt?.setupMode == .recovery)
        #expect(wideEvent.completions.first?.1 == .unknown(reason: SyncSetupWideEventData.StatusReason.duplicated))
    }

    private static let recoveryKey = SyncCode.RecoveryKey(userId: "user", primaryKey: Data())
}

private final class OutcomeStubUserAuthenticator: UserAuthenticating {
    var result = DeviceAuthenticationResult.success
    var isPromptNeeded = true
    var isAuthAvailable = true
    var onAuthenticate: (() -> Void)?

    func authenticateUser(reason: DeviceAuthenticator.AuthenticationReason) async -> DeviceAuthenticationResult {
        onAuthenticate?()
        return result
    }

    func authenticateUser(reason: DeviceAuthenticator.AuthenticationReason, result: @escaping (DeviceAuthenticationResult) -> Void) {
        result(self.result)
    }

    func isAuthenticationPromptNeeded(reason: DeviceAuthenticator.AuthenticationReason) -> Bool {
        isPromptNeeded
    }

    func canAuthenticate() -> Bool {
        isAuthAvailable
    }
}
