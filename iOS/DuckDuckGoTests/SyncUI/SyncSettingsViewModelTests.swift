//
//  SyncSettingsViewModelTests.swift
//  DuckDuckGoTests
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

import Combine
import CoreGraphics
import XCTest
@testable import SyncUI_iOS

@MainActor
final class SyncSettingsViewModelTests: XCTestCase {

    func testWhenAutoRestoreFeatureEnabledAndExistingDecisionThenInitialStateMatchesProvider() {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        autoRestoreProvider.isAutoRestoreFeatureEnabled = true
        autoRestoreProvider.existingAutoRestoreDecision = true

        let sut = makeSut(autoRestoreProvider: autoRestoreProvider)

        XCTAssertTrue(sut.isAutoRestoreFeatureAvailable)
        XCTAssertTrue(sut.isAutoRestoreEnabled)
        XCTAssertEqual(sut.autoRestoreStatusText, UserText.autoRestoreStatusOn)
    }

    func testWhenRequestAutoRestoreUpdateAndDecisionUnchangedThenDoesNothing() {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        autoRestoreProvider.isAutoRestoreFeatureEnabled = true
        autoRestoreProvider.existingAutoRestoreDecision = false
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        sut.requestAutoRestoreUpdate(enabled: false)

        XCTAssertFalse(sut.isAutoRestoreUpdating)
        XCTAssertTrue(autoRestoreProvider.persistedDecisions.isEmpty)
    }

    func testWhenRequestAutoRestoreUpdateAndAuthenticationSucceedsThenPersistsAndUpdatesState() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        autoRestoreProvider.isAutoRestoreFeatureEnabled = true
        autoRestoreProvider.existingAutoRestoreDecision = false
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let completionExpectation = expectation(description: "Auto-restore update completes")
        var sawUpdatingState = false
        let cancellable = sut.$isAutoRestoreUpdating
            .dropFirst()
            .sink { isUpdating in
                if isUpdating {
                    sawUpdatingState = true
                } else if sawUpdatingState {
                    completionExpectation.fulfill()
                }
            }

        sut.requestAutoRestoreUpdate(enabled: true)
        await fulfillment(of: [completionExpectation], timeout: 1.0)
        _ = cancellable

        XCTAssertEqual(autoRestoreProvider.persistedDecisions, [true])
        XCTAssertTrue(sut.isAutoRestoreEnabled)
        XCTAssertFalse(sut.isAutoRestoreUpdating)
    }

    func testWhenRequestAutoRestoreUpdateAndAuthenticationFailsThenDoesNotPersistOrUpdateState() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        autoRestoreProvider.isAutoRestoreFeatureEnabled = true
        autoRestoreProvider.existingAutoRestoreDecision = false
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let completionExpectation = expectation(description: "Auto-restore update ends after auth failure")
        var sawUpdatingState = false
        let cancellable = sut.$isAutoRestoreUpdating
            .dropFirst()
            .sink { isUpdating in
                if isUpdating {
                    sawUpdatingState = true
                } else if sawUpdatingState {
                    completionExpectation.fulfill()
                }
            }

        sut.requestAutoRestoreUpdate(enabled: true)
        await fulfillment(of: [completionExpectation], timeout: 1.0)
        _ = cancellable

        XCTAssertTrue(autoRestoreProvider.persistedDecisions.isEmpty)
        XCTAssertFalse(sut.isAutoRestoreEnabled)
        XCTAssertFalse(sut.isAutoRestoreUpdating)
    }

    func testWhenRequestAutoRestoreUpdateAndPersistFailsThenDoesNotUpdateState() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        autoRestoreProvider.isAutoRestoreFeatureEnabled = true
        autoRestoreProvider.existingAutoRestoreDecision = false
        autoRestoreProvider.persistError = SyncSettingsViewModelTestsError.expected
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let completionExpectation = expectation(description: "Auto-restore update ends after persist failure")
        var sawUpdatingState = false
        let cancellable = sut.$isAutoRestoreUpdating
            .dropFirst()
            .sink { isUpdating in
                if isUpdating {
                    sawUpdatingState = true
                } else if sawUpdatingState {
                    completionExpectation.fulfill()
                }
            }

        sut.requestAutoRestoreUpdate(enabled: true)
        await fulfillment(of: [completionExpectation], timeout: 1.0)
        _ = cancellable

        XCTAssertTrue(autoRestoreProvider.persistedDecisions.isEmpty)
        XCTAssertFalse(sut.isAutoRestoreEnabled)
        XCTAssertFalse(sut.isAutoRestoreUpdating)
    }

    func testWhenRefreshAutoRestoreDecisionStateAndFeatureUnavailableThenStateResetsToFalse() {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        autoRestoreProvider.isAutoRestoreFeatureEnabled = false
        autoRestoreProvider.existingAutoRestoreDecision = true
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider)
        sut.isAutoRestoreEnabled = true

        sut.refreshAutoRestoreDecisionState()

        XCTAssertFalse(sut.isAutoRestoreEnabled)
    }

    func testWhenRefreshAutoRestoreDecisionStateAndDecisionChangesThenStateUpdates() {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        autoRestoreProvider.isAutoRestoreFeatureEnabled = true
        autoRestoreProvider.existingAutoRestoreDecision = false
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider)

        autoRestoreProvider.existingAutoRestoreDecision = true
        sut.refreshAutoRestoreDecisionState()

        XCTAssertTrue(sut.isAutoRestoreEnabled)
        XCTAssertEqual(sut.autoRestoreStatusText, UserText.autoRestoreStatusOn)
    }

    func testWhenStartAutoRestoreAndAuthenticationSucceedsThenRecoveringDataAutoRestoreIsShown() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let expectation = expectation(description: "Recovering data auto-restore flow shown")
        delegate.onShowRecoveringDataAutoRestore = {
            expectation.fulfill()
        }

        sut.startAutoRestore()

        await fulfillment(of: [expectation], timeout: 1.0)
        XCTAssertEqual(delegate.showRecoveringDataAutoRestoreCallCount, 1)
    }

    func testWhenStartAutoRestoreAndAuthenticationFailsThenRecoveringDataAutoRestoreIsNotShown() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let finishedExpectation = expectation(description: "Authentication flow finished")
        delegate.onAuthenticateUserFinished = {
            finishedExpectation.fulfill()
        }

        sut.startAutoRestore()

        await fulfillment(of: [finishedExpectation], timeout: 1.0)
        XCTAssertEqual(delegate.showRecoveringDataAutoRestoreCallCount, 0)
        XCTAssertFalse(sut.shouldShowPasscodeRequiredAlert)
    }

    func testWhenStartAutoRestoreAndAuthenticationUnavailableThenPasscodeAlertIsShown() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authUnavailable
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let passcodeExpectation = expectation(description: "Passcode alert shown")
        let cancellable = sut.$shouldShowPasscodeRequiredAlert
            .dropFirst()
            .sink { isShown in
                if isShown {
                    passcodeExpectation.fulfill()
                }
            }

        sut.startAutoRestore()

        await fulfillment(of: [passcodeExpectation], timeout: 1.0)
        _ = cancellable
        XCTAssertEqual(delegate.showRecoveringDataAutoRestoreCallCount, 0)
        XCTAssertTrue(sut.shouldShowPasscodeRequiredAlert)
    }

    func testWhenStartRecoveryCodeEntryAndAuthenticationSucceedsThenRecoveryCodeEntryIsShown() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let expectation = expectation(description: "Recovery code entry flow shown")
        delegate.onShowRecoveryCodeEntry = {
            expectation.fulfill()
        }

        sut.startRecoveryCodeEntry()

        await fulfillment(of: [expectation], timeout: 1.0)
        XCTAssertEqual(delegate.showRecoveryCodeEntryCallCount, 1)
    }

    func testWhenStartRecoveryCodeEntryAndAuthenticationFailsThenRecoveryCodeEntryIsNotShown() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let finishedExpectation = expectation(description: "Authentication flow finished")
        delegate.onAuthenticateUserFinished = {
            finishedExpectation.fulfill()
        }

        sut.startRecoveryCodeEntry()

        await fulfillment(of: [finishedExpectation], timeout: 1.0)
        XCTAssertEqual(delegate.showRecoveryCodeEntryCallCount, 0)
        XCTAssertFalse(sut.shouldShowPasscodeRequiredAlert)
    }

    func testWhenStartRecoveryCodeEntryAndAuthenticationUnavailableThenPasscodeAlertIsShown() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authUnavailable
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let passcodeExpectation = expectation(description: "Passcode alert shown")
        let cancellable = sut.$shouldShowPasscodeRequiredAlert
            .dropFirst()
            .sink { isShown in
                if isShown {
                    passcodeExpectation.fulfill()
                }
            }

        sut.startRecoveryCodeEntry()

        await fulfillment(of: [passcodeExpectation], timeout: 1.0)
        _ = cancellable
        XCTAssertEqual(delegate.showRecoveryCodeEntryCallCount, 0)
        XCTAssertTrue(sut.shouldShowPasscodeRequiredAlert)
    }

    func testWhenScanQRCodeAndPreservedAccountConflictExistsThenConflictPromptIsShownInsteadOfPairing() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let expectation = expectation(description: "Auto-restore ready prompt shown for pairing flow")
        delegate.onShowAutoRestoreReady = {
            expectation.fulfill()
        }

        sut.beginPairingFlow()

        await fulfillment(of: [expectation], timeout: 1.0)
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 0)
        XCTAssertEqual(delegate.showAutoRestoreReadyCallCount, 1)
        XCTAssertEqual(delegate.showAutoRestoreReadyContinuations, [.setup(.pairing)])
        XCTAssertTrue(delegate.continueAfterPreservedAccountRemovalContinuations.isEmpty)

        await sut.startAutoRestoreSecondaryAction()
        XCTAssertEqual(delegate.continueAfterPreservedAccountRemovalContinuations, [.setup(.pairing)])
        XCTAssertEqual(delegate.showRecoveryCodeEntryCallCount, 0)
    }

    func testWhenBeginRecoverFlowAndPreservedAccountPromptNeededThenSecondaryActionContinuesRecoverFlow() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let promptShownExpectation = expectation(description: "Auto-restore ready prompt shown for recover flow")
        delegate.onShowAutoRestoreReady = {
            promptShownExpectation.fulfill()
        }

        sut.beginRecoverFlow()

        await fulfillment(of: [promptShownExpectation], timeout: 1.0)
        XCTAssertEqual(delegate.showAutoRestoreReadyContinuations, [.recover])
        XCTAssertTrue(delegate.continueAfterPreservedAccountRemovalContinuations.isEmpty)

        await sut.startAutoRestoreSecondaryAction()

        XCTAssertEqual(delegate.continueAfterPreservedAccountRemovalContinuations, [.recover])
        XCTAssertEqual(delegate.showRecoveryCodeEntryCallCount, 0)
    }

    func testWhenBeginRecoverFlowAndNoPreservedAccountPromptNeededThenRecoverSheetIsShown() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        let recoverSheetExpectation = expectation(description: "Recover synced data sheet is shown")
        let cancellable = sut.$isRecoverSyncedDataSheetVisible
            .dropFirst()
            .sink { isVisible in
                if isVisible {
                    recoverSheetExpectation.fulfill()
                }
            }

        sut.beginRecoverFlow()

        await fulfillment(of: [recoverSheetExpectation], timeout: 1.0)
        _ = cancellable
        XCTAssertEqual(delegate.showAutoRestoreReadyCallCount, 0)
    }

    func testWhenContinueRecoverFlowThenRecoveryCodeEntryIsShownWithoutAuthentication() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)

        await sut.continueRecoverFlow()

        XCTAssertEqual(delegate.showRecoveryCodeEntryCallCount, 1)
        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
    }

    func testWhenBeginPairingFlowThenSyncSetupAttemptStartsBeforeDeviceAuth() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        let pairingShown = expectation(description: "Pairing shown")
        delegate.onShowSyncWithAnotherDevice = { pairingShown.fulfill() }

        sut.beginPairingFlow()

        await fulfillment(of: [pairingShown], timeout: 1.0)
        XCTAssertEqual(delegate.startedSyncSetupAttempts, [.setup(.pairing)])
        XCTAssertEqual(delegate.authenticateUserCallCountAtLastAttemptStart, 0)
        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
    }

    func testWhenBeginRecoverFlowThenRecoverySyncSetupAttemptStarts() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        let sheetShown = expectation(description: "Recover sheet shown")
        let cancellable = sut.$isRecoverSyncedDataSheetVisible
            .dropFirst()
            .sink { if $0 { sheetShown.fulfill() } }

        sut.beginRecoverFlow()

        await fulfillment(of: [sheetShown], timeout: 1.0)
        _ = cancellable
        XCTAssertEqual(delegate.startedSyncSetupAttempts, [.recover])
        XCTAssertEqual(delegate.authenticateUserCallCountAtLastAttemptStart, 0)
    }

    func testWhenEnableSyncToggleTappedThenBackUpSyncSetupAttemptStarts() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)

        await enableSyncAndWaitForAnotherDevicePrompt(sut)

        XCTAssertEqual(delegate.startedSyncSetupAttempts, [.setup(.simplifiedToggle)])
    }

    func testWhenDeviceAuthFailsThenSyncSetupAttemptHasAlreadyStarted() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        let authFinished = expectation(description: "Device auth finished")
        delegate.onAuthenticateUserFinished = { authFinished.fulfill() }

        sut.beginPairingFlow()

        await fulfillment(of: [authFinished], timeout: 1.0)
        XCTAssertEqual(delegate.startedSyncSetupAttempts, [.setup(.pairing)])
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 0)
    }

    func testWhenBeginPairingFlowAndConnectingDevicesUnavailableThenNoAuthenticationOrRoutingOccurs() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)
        sut.isConnectingDevicesAvailable = false

        sut.beginPairingFlow()
        await Task.yield()

        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 0)
        XCTAssertEqual(delegate.showAutoRestoreReadyCallCount, 0)
        XCTAssertTrue(delegate.startedSyncSetupAttempts.isEmpty)
    }

    func testWhenBeginPairingFlowAndLoggedOutAccountCreationUnavailableThenNoAuthenticationOrRoutingOccurs() async {
        let autoRestoreProvider = MockSyncAutoRestoreHandler()
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: autoRestoreProvider, delegate: delegate)
        sut.isSyncEnabled = false
        sut.isAccountCreationAvailable = false

        sut.beginPairingFlow()
        await Task.yield()

        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 0)
        XCTAssertEqual(delegate.showAutoRestoreReadyCallCount, 0)
        XCTAssertTrue(delegate.startedSyncSetupAttempts.isEmpty)
    }

    func testWhenEnablingSyncWithNoPreservedAccountThenPromptIsShownWithoutCreatingAccount() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        let promptShownExpectation = expectation(description: "Sync another device prompt is shown")
        let cancellable = sut.$connectingSheetPhase
            .dropFirst()
            .sink { phase in
                if phase == .syncAnotherDevice(isConnecting: false) {
                    promptShownExpectation.fulfill()
                }
            }

        sut.enableSyncToggleTapped()

        await fulfillment(of: [promptShownExpectation], timeout: 1.0)
        _ = cancellable
        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 0)
        XCTAssertFalse(sut.isBusy)
    }

    func testWhenEnablingSyncWithPreservedAccountNeededThenAutoRestorePromptIsShown() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        let expectation = expectation(description: "Auto-restore ready prompt shown for toggle flow")
        delegate.onShowAutoRestoreReady = {
            expectation.fulfill()
        }

        sut.enableSyncToggleTapped()

        await fulfillment(of: [expectation], timeout: 1.0)
        XCTAssertNil(sut.connectingSheetPhase)
        XCTAssertEqual(delegate.showAutoRestoreReadyContinuations, [.setup(.simplifiedToggle)])
        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 0)
    }

    func testWhenSyncThisDeviceOnlyFromConnectingSheetThenAccountCreationIsStarted() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 1)
        XCTAssertTrue(sut.isBusy)
        XCTAssertTrue(sut.isConnectingThisDeviceOnly)
        XCTAssertEqual(sut.connectingSheetPhase, .syncAnotherDevice(isConnecting: true))
    }

    func testWhenSyncAnotherDeviceFromConnectingSheetThenPairingStartsAfterDismissWithoutReauthentication() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)

        await sut.syncAnotherDeviceFromConnectingSheet()

        XCTAssertNil(sut.connectingSheetPhase)
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 0)
        XCTAssertEqual(delegate.authenticateUserCallCount, 0)

        sut.connectingSheetDidDismiss()

        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 1)
        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
    }

    func testWhenShowSuccessDuringConnectingThenFinishAnimationIsArmedInsteadOfNavigating() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        sut.connectingSheetPhase = .connecting(isRecovery: false)

        sut.showSuccess(recoveryCode: "code", destination: .newlySyncing)

        XCTAssertEqual(sut.connectingSheetPhase, .connecting(isRecovery: false, successDestination: .newlySyncing))
        XCTAssertEqual(sut.recoveryCode, "code")
    }

    func testWhenShowSuccessDuringConnectingRecoveryThenFinishAnimationIsArmedWithRecoveryFlag() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        sut.connectingSheetPhase = .connecting(isRecovery: true)

        sut.showSuccess(recoveryCode: "code", destination: .recovery)

        XCTAssertEqual(sut.connectingSheetPhase, .connecting(isRecovery: true, successDestination: .recovery))
    }

    func testWhenShowSuccessOutsideConnectingThenNavigatesToSuccessImmediately() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: true)

        sut.showSuccess(recoveryCode: "code", destination: .newlySyncing)

        XCTAssertEqual(sut.connectingSheetPhase, .success(.newlySyncing))
        XCTAssertEqual(sut.recoveryCode, "code")
    }

    func testWhenShowSuccessWithNoPhaseThenNavigatesToSuccessImmediately() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        sut.connectingSheetPhase = nil

        sut.showSuccess(recoveryCode: "code", destination: .recovery)

        XCTAssertEqual(sut.connectingSheetPhase, .success(.recovery))
    }

    func testWhenConnectingAnimationFinishesWhileFinishingThenNavigatesToSuccess() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        sut.connectingSheetPhase = .connecting(isRecovery: true, successDestination: .recovery)

        sut.connectingAnimationDidFinish()

        XCTAssertEqual(sut.connectingSheetPhase, .success(.recovery))
    }

    func testWhenConnectingAnimationFinishesWhileNotFinishingThenPhaseIsUnchanged() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        sut.connectingSheetPhase = .connecting(isRecovery: false)

        sut.connectingAnimationDidFinish()

        XCTAssertEqual(sut.connectingSheetPhase, .connecting(isRecovery: false))
    }

    func testWhenConnectingAnimationFinishesOutsideConnectingThenPhaseIsUnchanged() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: true)

        sut.connectingAnimationDidFinish()

        XCTAssertEqual(sut.connectingSheetPhase, .syncAnotherDevice(isConnecting: true))
    }

    func testWhenConnectingCompletesThenAnimationRunsBeforeNavigatingToSuccess() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        sut.connectingSheetPhase = .connecting(isRecovery: false)

        sut.showSuccess(recoveryCode: "code", destination: .newlySyncing)
        XCTAssertEqual(sut.connectingSheetPhase, .connecting(isRecovery: false, successDestination: .newlySyncing))

        sut.connectingAnimationDidFinish()
        XCTAssertEqual(sut.connectingSheetPhase, .success(.newlySyncing))
    }

    func testWhenAnotherDevicePromptAppearedThenFiresPromptShownPixel() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        sut.anotherDevicePromptAppeared()

        XCTAssertEqual(delegate.firedSyncSetupPixelEvents, [.anotherDevicePromptShown])
    }

    func testWhenSyncAnotherDeviceFromConnectingSheetThenFiresOptionTappedPixelForSyncAnotherDevice() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        await sut.syncAnotherDeviceFromConnectingSheet()

        XCTAssertEqual(delegate.firedSyncSetupPixelEvents, [
            .anotherDevicePromptOptionTapped(.syncAnotherDevice),
            .anotherDevicePromptOptionAccepted(.syncAnotherDevice)
        ])
    }

    func testWhenSyncThisDeviceOnlyFromConnectingSheetThenFiresOptionTappedPixelForThisDeviceOnly() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.firedSyncSetupPixelEvents, [
            .anotherDevicePromptOptionTapped(.thisDeviceOnly),
            .anotherDevicePromptOptionAccepted(.thisDeviceOnly)
        ])
    }

    func testWhenAnotherDevicePromptIsDismissedWithoutSelectionThenFiresPromptDismissedPixel() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        sut.anotherDevicePromptAppeared()

        sut.dismissAnotherDevicePrompt()
        sut.connectingSheetDidDismiss()

        XCTAssertEqual(delegate.firedSyncSetupPixelEvents, [.anotherDevicePromptShown, .anotherDevicePromptDismissed])
    }

    func testWhenSyncAnotherDeviceOptionIsSelectedThenDoesNotFirePromptDismissedPixel() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        sut.anotherDevicePromptAppeared()

        await sut.syncAnotherDeviceFromConnectingSheet()
        sut.connectingSheetDidDismiss()

        XCTAssertEqual(delegate.firedSyncSetupPixelEvents, [
            .anotherDevicePromptShown,
            .anotherDevicePromptOptionTapped(.syncAnotherDevice),
            .anotherDevicePromptOptionAccepted(.syncAnotherDevice)
        ])
    }

    func testWhenThisDeviceOnlyOptionIsSelectedThenDoesNotFirePromptDismissedPixel() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        sut.anotherDevicePromptAppeared()

        await sut.syncThisDeviceOnlyFromConnectingSheet()
        sut.dismissConnectingSheet()
        sut.connectingSheetDidDismiss()

        XCTAssertEqual(delegate.firedSyncSetupPixelEvents, [
            .anotherDevicePromptShown,
            .anotherDevicePromptOptionTapped(.thisDeviceOnly),
            .anotherDevicePromptOptionAccepted(.thisDeviceOnly)
        ])
    }

    func testWhenImprovedPairingFlowOnAndEnablingSyncThenPromptIsShownWithoutAuthentication() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)

        await enableSyncAndWaitForAnotherDevicePrompt(sut)

        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
        XCTAssertFalse(sut.isBusy)
    }

    func testWhenImprovedPairingFlowOnAndThisDeviceOnlyChosenThenAuthenticatesBeforeCreatingAccount() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 1)
        XCTAssertEqual(sut.connectingSheetPhase, .syncAnotherDevice(isConnecting: true))
    }

    func testWhenImprovedPairingFlowOnAndThisDeviceOnlyAuthenticationFailsThenAccountIsNotCreated() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 0)
        XCTAssertEqual(sut.connectingSheetPhase, .syncAnotherDevice(isConnecting: false))
        XCTAssertFalse(sut.isBusy)
    }

    func testWhenImprovedPairingFlowOnAndChoiceAuthenticationUnavailableThenPasscodeAlertIsShown() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authUnavailable

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertTrue(sut.shouldShowPasscodeRequiredAlert)
        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 0)
    }

    func testWhenImprovedPairingFlowOnAndThisDeviceOnlyRetriedAfterFailureThenDoesNotReauthenticate() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        await sut.syncThisDeviceOnlyFromConnectingSheet()
        sut.isBusy = false
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 2)
    }

    func testWhenImprovedPairingFlowOnAndSyncAnotherDeviceChosenThenAuthenticatesBeforePairing() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)

        await sut.syncAnotherDeviceFromConnectingSheet()
        sut.connectingSheetDidDismiss()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 1)
    }

    func testWhenImprovedPairingFlowOnAndSyncAnotherDeviceAuthenticationFailsThenPromptStaysAndPairingDoesNotStart() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed

        await sut.syncAnotherDeviceFromConnectingSheet()
        sut.connectingSheetDidDismiss()

        XCTAssertEqual(sut.connectingSheetPhase, .syncAnotherDevice(isConnecting: false))
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 0)
        XCTAssertFalse(sut.isBusy)
    }

    func testWhenImprovedPairingFlowOnAndThisDeviceOnlyAuthenticationPendingThenPromptInteractionIsDisabled() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        var isInteractionDisabledDuringAuthentication = false
        delegate.onAuthenticateUserFinished = { [unowned sut] in
            isInteractionDisabledDuringAuthentication = sut.isAnotherDevicePromptInteractionDisabled
        }

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertTrue(isInteractionDisabledDuringAuthentication)
    }

    func testWhenImprovedPairingFlowOnAndSyncAnotherDeviceAuthenticationPendingThenPromptInteractionIsDisabled() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        var isInteractionDisabledDuringAuthentication = false
        delegate.onAuthenticateUserFinished = { [unowned sut] in
            isInteractionDisabledDuringAuthentication = sut.isAnotherDevicePromptInteractionDisabled
        }

        await sut.syncAnotherDeviceFromConnectingSheet()

        XCTAssertTrue(isInteractionDisabledDuringAuthentication)
        XCTAssertFalse(sut.isBusy)
    }

    func testWhenBusyThenSyncAnotherDeviceFromConnectingSheetIsIgnored() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        sut.isBusy = true

        await sut.syncAnotherDeviceFromConnectingSheet()
        sut.connectingSheetDidDismiss()

        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 0)
        XCTAssertEqual(sut.connectingSheetPhase, .syncAnotherDevice(isConnecting: false))
    }

    func testWhenBusyThenAnotherDevicePromptDismissIsIgnored() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        sut.isBusy = true

        sut.dismissAnotherDevicePrompt()

        XCTAssertEqual(sut.connectingSheetPhase, .syncAnotherDevice(isConnecting: false))
        XCTAssertEqual(delegate.firedSyncSetupPixelEvents, [])
    }

    func testWhenImprovedPairingFlowOnAndPreservedAccountPromptNeededThenPromptIsShownWithoutAuthentication() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)

        await enableSyncAndWaitForAutoRestorePrompt(sut, delegate: delegate)

        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
        XCTAssertEqual(delegate.showAutoRestoreReadyContinuations, [.setup(.simplifiedToggle)])
    }

    func testWhenImprovedPairingFlowOnAndAutoRestoreResumedThenAuthenticatesBeforeRestoring() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAutoRestorePrompt(sut, delegate: delegate)
        let restoreShownExpectation = expectation(description: "Recovering data auto-restore flow shown")
        delegate.onShowRecoveringDataAutoRestore = {
            restoreShownExpectation.fulfill()
        }

        sut.startAutoRestore()

        await fulfillment(of: [restoreShownExpectation], timeout: 1.0)
        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .sessionRestore)])
    }

    func testWhenImprovedPairingFlowOnAndAutoRestoreResumeAuthenticationFailsThenRestoreDoesNotStart() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAutoRestorePrompt(sut, delegate: delegate)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let authenticationFinished = expectation(description: "Authentication finished")
        delegate.onAuthenticateUserFinished = { authenticationFinished.fulfill() }

        sut.startAutoRestore()

        await fulfillment(of: [authenticationFinished], timeout: 1.0)
        await Task.yield()
        XCTAssertEqual(delegate.showRecoveringDataAutoRestoreCallCount, 0)
    }

    func testWhenImprovedPairingFlowOnAndAutoRestoreSkippedFromToggleThenAuthenticatesOnlyOnChoice() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAutoRestorePrompt(sut, delegate: delegate)

        await sut.startAutoRestoreSecondaryAction()

        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
        XCTAssertEqual(delegate.continueAfterPreservedAccountRemovalContinuations, [.setup(.simplifiedToggle)])

        sut.isBusy = false
        sut.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 1)
    }

    func testWhenImprovedPairingFlowOnAndAutoRestoreSkippedFromRecoverThenAuthenticatesBeforeContinuing() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await beginRecoverFlowAndWaitForAutoRestorePrompt(sut, delegate: delegate)
        XCTAssertEqual(delegate.authenticateUserCallCount, 0)

        await sut.startAutoRestoreSecondaryAction()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.continueAfterPreservedAccountRemovalContinuations, [.recover])
        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .sessionRestore)])
    }

    func testWhenImprovedPairingFlowOnAndAutoRestoreSkippedFromRecoverAndAuthenticationFailsThenDoesNotContinue() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await beginRecoverFlowAndWaitForAutoRestorePrompt(sut, delegate: delegate)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed

        await sut.startAutoRestoreSecondaryAction()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertTrue(delegate.continueAfterPreservedAccountRemovalContinuations.isEmpty)
    }

    func testWhenImprovedPairingFlowOffAndPreservedAccountPromptNeededThenAuthenticatesUpFront() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: false)

        await enableSyncAndWaitForAutoRestorePrompt(sut, delegate: delegate)

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
    }

    func testWhenImprovedPairingFlowOffAndAutoRestoreResumeAuthenticationFailsThenTheResultIsReportedForSessionRestore() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isPreservedAccountPromptNeededValue = true
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: false)
        await enableSyncAndWaitForAutoRestorePrompt(sut, delegate: delegate)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let authenticationFinished = expectation(description: "Authentication finished")
        delegate.onAuthenticateUserFinished = { authenticationFinished.fulfill() }

        sut.startAutoRestore()

        await fulfillment(of: [authenticationFinished], timeout: 1.0)
        await Task.yield()
        XCTAssertEqual(delegate.authenticateUserCallCountsWhenDeviceAuthWillAppear.last, 1)
        XCTAssertEqual(delegate.firedAuthenticationResultEvents.last, .authenticationResult(.failed, source: .sessionRestore))
        XCTAssertEqual(delegate.showRecoveringDataAutoRestoreCallCount, 0)
    }

    func testWhenImprovedPairingFlowOnAndBeginRecoverFlowThenRecoverSheetIsShownWithoutAuthentication() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)

        await beginRecoverFlowAndWaitForSheet(sut)

        XCTAssertEqual(delegate.authenticateUserCallCount, 0)
    }

    func testWhenImprovedPairingFlowOnAndRecoverCTATappedThenAuthenticatesBeforeRecoveryCodeEntry() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await beginRecoverFlowAndWaitForSheet(sut)

        await sut.continueRecoverFlow()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.showRecoveryCodeEntryCallCount, 1)
    }

    func testWhenImprovedPairingFlowOnAndRecoverCTAAuthenticationFailsThenRecoveryCodeEntryIsNotShown() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await beginRecoverFlowAndWaitForSheet(sut)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed

        await sut.continueRecoverFlow()

        XCTAssertEqual(delegate.showRecoveryCodeEntryCallCount, 0)
    }

    func testWhenSuccessIsShownWithoutTheConnectingSheetThenDelegateIsToldTheSuccessScreenAppeared() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        sut.showSuccess(recoveryCode: "code", destination: .newlySyncing)

        XCTAssertEqual(sut.connectingSheetPhase, .success(.newlySyncing))
        XCTAssertEqual(delegate.shownSuccessScreens, [.newlySyncing])
    }

    func testWhenSuccessArrivesWhileConnectingThenDelegateIsToldOnlyOnceTheAnimationFinishes() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        sut.connectingSheetPhase = .connecting(isRecovery: true)

        sut.showSuccess(recoveryCode: "code", destination: .recovery)
        XCTAssertTrue(delegate.shownSuccessScreens.isEmpty)

        sut.connectingAnimationDidFinish()
        XCTAssertEqual(delegate.shownSuccessScreens, [.recovery])
    }

    func testWhenRecoverSheetIsDismissedWithoutContinuingThenDelegateIsToldItClosed() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await beginRecoverFlowAndWaitForSheet(sut)

        sut.recoverSyncedDataSheetDidDismiss()

        XCTAssertEqual(delegate.recoverSyncedDataSheetClosedCallCount, 1)
    }

    func testWhenRecoverSheetIsDismissedForRecoveryCodeEntryThenDelegateIsNotToldItClosed() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await beginRecoverFlowAndWaitForSheet(sut)

        await sut.continueRecoverFlow()
        sut.recoverSyncedDataSheetDidDismiss()

        XCTAssertEqual(delegate.recoverSyncedDataSheetClosedCallCount, 0)
    }

    func testWhenRecoverSheetIsShownAgainAfterRecoveryCodeEntryAndDismissedThenDelegateIsToldItClosed() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await beginRecoverFlowAndWaitForSheet(sut)
        await sut.continueRecoverFlow()
        sut.recoverSyncedDataSheetDidDismiss()

        await beginRecoverFlowAndWaitForSheet(sut)
        sut.recoverSyncedDataSheetDidDismiss()

        XCTAssertEqual(delegate.recoverSyncedDataSheetClosedCallCount, 1)
    }

    func testWhenImprovedPairingFlowOnAndBeginPairingFlowThenAuthenticatesUpFront() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        let pairingShownExpectation = expectation(description: "Sync with another device is shown")
        delegate.onShowSyncWithAnotherDevice = {
            pairingShownExpectation.fulfill()
        }

        sut.beginPairingFlow()
        await fulfillment(of: [pairingShownExpectation], timeout: 1.0)

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.showSyncWithAnotherDeviceCallCount, 1)
    }

    func testWhenImprovedPairingFlowOffAndChoiceMadeThenDoesNotReauthenticate() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: false)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        XCTAssertEqual(delegate.authenticateUserCallCount, 1)

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.simplifiedCreateAccountAndStartSyncingCallCount, 1)
    }

    func testWhenDeviceDetailsShownForThisDeviceThenFiresThisDeviceScreenShownPixel() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        sut.deviceDetailsShown(for: .init(id: "1", name: "iPhone", type: "phone", isThisDevice: true))

        XCTAssertEqual(delegate.firedDeviceDetailsPixelEvents, [.thisDeviceScreenShown])
    }

    func testWhenDeviceDetailsShownForOtherDeviceThenFiresOtherDeviceScreenShownPixel() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        sut.deviceDetailsShown(for: .init(id: "2", name: "Mac", type: "desktop", isThisDevice: false))

        XCTAssertEqual(delegate.firedDeviceDetailsPixelEvents, [.otherDeviceScreenShown])
    }

    func testWhenThisDeviceDetailsTurnOffSyncTappedThenFiresTurnOffPixelAndShowsConfirmation() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        let confirmationShown = expectation(description: "Turn off confirmation shown")
        delegate.onSimplifiedConfirmAndDisableSync = { confirmationShown.fulfill() }

        sut.thisDeviceDetailsTurnOffSyncTapped()

        await fulfillment(of: [confirmationShown], timeout: 5)
        XCTAssertEqual(delegate.firedDeviceDetailsPixelEvents, [.thisDeviceTurnOffSyncTapped])
    }

    func testWhenThisDeviceDetailsTurnOffSyncTappedWhileBusyThenDoesNotFireTurnOffPixel() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)
        sut.isBusy = true

        sut.thisDeviceDetailsTurnOffSyncTapped()

        XCTAssertTrue(delegate.firedDeviceDetailsPixelEvents.isEmpty)
    }

    func testWhenImprovedPairingFlowOnAndThisDeviceDetailsTurnOffSyncTappedThenShowsDeviceConfirmationInsteadOfTurnOffAlert() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        var isTurnOffAlertShown = false
        delegate.onSimplifiedConfirmAndDisableSync = { isTurnOffAlertShown = true }

        sut.thisDeviceDetailsTurnOffSyncTapped()
        await Task.yield()

        XCTAssertTrue(sut.isThisDeviceTurnOffConfirmationVisible)
        XCTAssertFalse(isTurnOffAlertShown)
        XCTAssertEqual(delegate.firedDeviceDetailsPixelEvents, [.thisDeviceTurnOffSyncTapped])
    }

    func testWhenImprovedPairingFlowOffAndThisDeviceDetailsTurnOffSyncTappedThenDeviceConfirmationIsNotShown() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: false)
        let turnOffAlertShown = expectation(description: "Turn off alert shown")
        delegate.onSimplifiedConfirmAndDisableSync = { turnOffAlertShown.fulfill() }

        sut.thisDeviceDetailsTurnOffSyncTapped()

        await fulfillment(of: [turnOffAlertShown], timeout: 5)
        XCTAssertFalse(sut.isThisDeviceTurnOffConfirmationVisible)
    }

    func testWhenThisDeviceDetailsTurnOffSyncConfirmedThenDisablesSyncWithoutFurtherConfirmation() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        sut.isSyncEnabled = true
        var isTurnOffAlertShown = false
        delegate.onSimplifiedConfirmAndDisableSync = { isTurnOffAlertShown = true }
        let syncDisabled = expectation(description: "Sync disabled")
        let cancellable = sut.$isSyncEnabled
            .dropFirst()
            .sink { isEnabled in
                if !isEnabled {
                    syncDisabled.fulfill()
                }
            }

        sut.thisDeviceDetailsTurnOffSyncConfirmed()

        await fulfillment(of: [syncDisabled], timeout: 5)
        XCTAssertFalse(isTurnOffAlertShown)
        cancellable.cancel()
    }

    func testWhenImprovedPairingFlowOnAndTurnOffSyncTappedThenAuthenticatesAndShowsTurnOffSheet() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        var isDeleteAllDataAlertShown = false
        delegate.onConfirmAndDeleteAllData = { isDeleteAllDataAlertShown = true }
        let sheetShown = expectation(description: "Turn off sheet shown")
        let cancellable = sut.$isTurnOffSyncSheetVisible
            .dropFirst()
            .sink { isVisible in
                if isVisible {
                    sheetShown.fulfill()
                }
            }

        sut.turnOffSyncTapped()

        await fulfillment(of: [sheetShown], timeout: 5)
        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertFalse(isDeleteAllDataAlertShown)
        XCTAssertEqual(delegate.firedTurnOffSyncSheetPixelEvents, [.sheetShown])
        cancellable.cancel()
    }

    func testWhenImprovedPairingFlowOnAndTurnOffSyncTappedTwiceThenAuthenticatesOnlyOnce() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        let sheetShown = expectation(description: "Turn off sheet shown")
        let cancellable = sut.$isTurnOffSyncSheetVisible
            .dropFirst()
            .sink { isVisible in
                if isVisible {
                    sheetShown.fulfill()
                }
            }

        sut.turnOffSyncTapped()
        sut.turnOffSyncTapped()

        await fulfillment(of: [sheetShown], timeout: 5)
        await Task.yield()
        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertEqual(delegate.firedTurnOffSyncSheetPixelEvents, [.sheetShown])
        XCTAssertFalse(sut.isBusy)
        cancellable.cancel()
    }

    func testWhenImprovedPairingFlowOnAndTurnOffSyncAuthenticationFailsThenTurnOffSheetIsNotShown() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        let authenticationFinished = expectation(description: "Authentication finished")
        delegate.onAuthenticateUserFinished = { authenticationFinished.fulfill() }

        sut.turnOffSyncTapped()

        await fulfillment(of: [authenticationFinished], timeout: 5)
        await Task.yield()
        XCTAssertFalse(sut.isTurnOffSyncSheetVisible)
        XCTAssertTrue(delegate.firedTurnOffSyncSheetPixelEvents.isEmpty)
    }

    func testWhenImprovedPairingFlowOffAndTurnOffSyncTappedThenShowsDeleteAllDataAlertInsteadOfSheet() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: false)
        let deleteAllDataAlertShown = expectation(description: "Delete all data alert shown")
        delegate.onConfirmAndDeleteAllData = { deleteAllDataAlertShown.fulfill() }

        sut.turnOffSyncTapped()

        await fulfillment(of: [deleteAllDataAlertShown], timeout: 5)
        XCTAssertFalse(sut.isTurnOffSyncSheetVisible)
    }

    func testWhenTurnOffSheetRemoveDeviceConfirmedThenDisablesSyncAfterSheetDismisses() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        sut.isSyncEnabled = true
        sut.isTurnOffSyncSheetVisible = true
        var isSyncDisabledByDelegate = false
        var isServerDataDeleted = false
        delegate.onDisableSync = { isSyncDisabledByDelegate = true }
        delegate.onDeleteAllData = { isServerDataDeleted = true }
        let syncDisabled = expectation(description: "Sync disabled")
        let cancellable = sut.$isSyncEnabled
            .dropFirst()
            .sink { isEnabled in
                if !isEnabled {
                    syncDisabled.fulfill()
                }
            }

        sut.turnOffSyncSheetRemoveDeviceConfirmed()

        XCTAssertFalse(sut.isTurnOffSyncSheetVisible)
        XCTAssertFalse(isSyncDisabledByDelegate)

        sut.turnOffSyncSheetDidDismiss()

        await fulfillment(of: [syncDisabled], timeout: 5)
        XCTAssertTrue(isSyncDisabledByDelegate)
        XCTAssertFalse(isServerDataDeleted)
        cancellable.cancel()
    }

    func testWhenTurnOffSheetDeleteServerDataConfirmedThenDeletesServerDataAfterSheetDismisses() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        sut.isSyncEnabled = true
        sut.isTurnOffSyncSheetVisible = true
        var isSyncDisabledByDelegate = false
        var isServerDataDeleted = false
        delegate.onDisableSync = { isSyncDisabledByDelegate = true }
        delegate.onDeleteAllData = { isServerDataDeleted = true }
        let syncDisabled = expectation(description: "Sync disabled")
        let cancellable = sut.$isSyncEnabled
            .dropFirst()
            .sink { isEnabled in
                if !isEnabled {
                    syncDisabled.fulfill()
                }
            }

        sut.turnOffSyncSheetDeleteServerDataConfirmed()

        XCTAssertFalse(sut.isTurnOffSyncSheetVisible)
        XCTAssertFalse(isServerDataDeleted)
        XCTAssertEqual(delegate.firedTurnOffSyncSheetPixelEvents, [.deleteServerDataConfirmationConfirmed])

        sut.turnOffSyncSheetDidDismiss()

        await fulfillment(of: [syncDisabled], timeout: 5)
        XCTAssertTrue(isServerDataDeleted)
        XCTAssertFalse(isSyncDisabledByDelegate)
        cancellable.cancel()
    }

    func testWhenTurnOffSheetClosedThenSyncStaysOn() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        sut.isSyncEnabled = true
        sut.isTurnOffSyncSheetVisible = true
        var isSyncDisabledByDelegate = false
        var isServerDataDeleted = false
        delegate.onDisableSync = { isSyncDisabledByDelegate = true }
        delegate.onDeleteAllData = { isServerDataDeleted = true }

        sut.dismissTurnOffSyncSheet()
        sut.turnOffSyncSheetDidDismiss()
        await Task.yield()

        XCTAssertFalse(sut.isTurnOffSyncSheetVisible)
        XCTAssertTrue(sut.isSyncEnabled)
        XCTAssertFalse(isSyncDisabledByDelegate)
        XCTAssertFalse(isServerDataDeleted)
        XCTAssertTrue(delegate.firedTurnOffSyncSheetPixelEvents.isEmpty)
    }

    func testWhenTurnOffSheetRemoveDeviceTappedThenFiresThisDeviceOptionSelected() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)

        sut.turnOffSyncSheetRemoveDeviceTapped()

        XCTAssertEqual(delegate.firedTurnOffSyncSheetPixelEvents, [.optionSelected(.thisDevice)])
    }

    func testWhenTurnOffSheetDeleteServerDataTappedThenFiresAllDevicesAndServerDataOptionSelected() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)

        sut.turnOffSyncSheetDeleteServerDataTapped()

        XCTAssertEqual(delegate.firedTurnOffSyncSheetPixelEvents, [.optionSelected(.allDevicesAndServerData)])
    }

    func testWhenTurnOffSheetDeleteServerDataCancelledThenFiresConfirmationDismissedAndKeepsSheetOpen() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        sut.isTurnOffSyncSheetVisible = true

        sut.turnOffSyncSheetDeleteServerDataCancelled()

        XCTAssertEqual(delegate.firedTurnOffSyncSheetPixelEvents, [.deleteServerDataConfirmationDismissed])
        XCTAssertTrue(sut.isTurnOffSyncSheetVisible)
    }

    func testWhenOtherDeviceDetailsRemoveDeviceTappedThenFiresRemoveDevicePixel() {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        sut.otherDeviceDetailsRemoveDeviceTapped()

        XCTAssertEqual(delegate.firedDeviceDetailsPixelEvents, [.otherDeviceRemoveDeviceTapped])
    }

    private func enableSyncAndWaitForAnotherDevicePrompt(_ sut: SyncSettingsViewModel) async {
        let promptShownExpectation = expectation(description: "Sync another device prompt is shown")
        let cancellable = sut.$connectingSheetPhase
            .dropFirst()
            .sink { phase in
                if phase == .syncAnotherDevice(isConnecting: false) {
                    promptShownExpectation.fulfill()
                }
            }

        sut.enableSyncToggleTapped()

        await fulfillment(of: [promptShownExpectation], timeout: 1.0)
        cancellable.cancel()
    }

    func testWhenPairingStartedWhileNotSyncedThenAuthenticationResultReportsSettingsNotSynced() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)

        await beginPairingFlowAndWaitForPairing(sut, delegate: delegate)

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .settingsNotSynced)])
    }

    func testWhenPairingStartedWhileSyncedThenAuthenticationResultReportsSettingsSynced() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        sut.isSyncEnabled = true

        await beginPairingFlowAndWaitForPairing(sut, delegate: delegate)

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .settingsSynced)])
    }

    func testWhenImprovedPairingFlowOffAndEnablingSyncThenAuthenticationResultReportsSettingsNotSynced() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        await enableSyncAndWaitForAnotherDevicePrompt(sut)

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .settingsNotSynced)])
    }

    func testWhenImprovedPairingFlowOnAndSyncAnotherDeviceChosenThenAuthenticationResultReportsSettingsNotSynced() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)

        await sut.syncAnotherDeviceFromConnectingSheet()

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .settingsNotSynced)])
    }

    func testWhenImprovedPairingFlowOnAndThisDeviceOnlyChosenThenAuthenticationResultReportsThisDevice() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .thisDevice)])
    }

    func testWhenImprovedPairingFlowOffAndRecoverStartedThenAuthenticationResultReportsRecover() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        await beginRecoverFlowAndWaitForSheet(sut)

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .recover)])
    }

    func testWhenImprovedPairingFlowOnAndRecoverContinuedThenAuthenticationResultReportsRecover() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await beginRecoverFlowAndWaitForSheet(sut)

        await sut.continueRecoverFlow()

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.succeeded, source: .recover)])
    }

    func testWhenSetupAuthenticationFailsThenAuthenticationResultReportsFailed() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.failed, source: .thisDevice)])
    }

    func testWhenSetupAuthenticationUnavailableThenAuthenticationResultReportsUnconfigured() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authUnavailable

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.firedAuthenticationResultEvents, [.authenticationResult(.unconfigured, source: .thisDevice)])
    }

    func testWhenSetupAuthenticationReusesSessionThenAuthenticationResultIsNotFired() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = false
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate, isImprovedPairingFlowEnabled: true)
        await enableSyncAndWaitForAnotherDevicePrompt(sut)

        await sut.syncThisDeviceOnlyFromConnectingSheet()

        XCTAssertEqual(delegate.authenticateUserCallCount, 1)
        XCTAssertTrue(delegate.firedAuthenticationResultEvents.isEmpty)
    }

    func testWhenSetupAuthenticationNeedsThePromptThenDelegateIsToldBeforeItAppears() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        _ = await sut.commonAuthenticate(setupSource: .settingsNotSynced)

        XCTAssertEqual(delegate.authenticateUserCallCountsWhenDeviceAuthWillAppear, [0])
    }

    func testWhenSetupAuthenticationNeedsNoPromptThenDelegateIsNotToldItAppears() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        _ = await sut.commonAuthenticate(setupSource: .settingsNotSynced)

        XCTAssertTrue(delegate.authenticateUserCallCountsWhenDeviceAuthWillAppear.isEmpty)
    }

    func testWhenNonSetupAuthenticationNeedsThePromptThenDelegateIsNotToldItAppears() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        _ = await sut.commonAuthenticate()

        XCTAssertTrue(delegate.authenticateUserCallCountsWhenDeviceAuthWillAppear.isEmpty)
    }

    func testWhenSetupAuthenticationPassesAfterThePromptThenDelegateIsToldItWasOutsideTheGracePeriod() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        _ = await sut.commonAuthenticate(setupSource: .settingsNotSynced)

        XCTAssertEqual(delegate.deviceAuthPassedWithinGracePeriod, [false])
    }

    func testWhenSetupAuthenticationPassesWithoutThePromptThenDelegateIsToldItWasWithinTheGracePeriod() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = false
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        _ = await sut.commonAuthenticate(setupSource: .settingsNotSynced)

        XCTAssertEqual(delegate.deviceAuthPassedWithinGracePeriod, [true])
    }

    func testWhenSetupAuthenticationFailsThenDelegateIsNotToldItPassed() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        delegate.authenticationError = SyncSettingsViewModel.UserAuthenticationError.authFailed
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        _ = await sut.commonAuthenticate(setupSource: .settingsNotSynced)

        XCTAssertTrue(delegate.deviceAuthPassedWithinGracePeriod.isEmpty)
    }

    func testWhenNonSetupAuthenticationPassesThenDelegateIsNotToldItPassed() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        _ = await sut.commonAuthenticate()

        XCTAssertTrue(delegate.deviceAuthPassedWithinGracePeriod.isEmpty)
    }

    func testWhenNonSetupAuthenticationSucceedsThenAuthenticationResultIsNotFired() async {
        let delegate = MockSyncSettingsViewModelDelegate()
        delegate.isUserAuthenticationPromptNeeded = true
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), delegate: delegate)

        let authenticated = await sut.commonAuthenticate()

        XCTAssertTrue(authenticated)
        XCTAssertTrue(delegate.firedAuthenticationResultEvents.isEmpty)
    }

    private func beginPairingFlowAndWaitForPairing(_ sut: SyncSettingsViewModel, delegate: MockSyncSettingsViewModelDelegate) async {
        let pairingExpectation = expectation(description: "Sync with another device is shown")
        delegate.onShowSyncWithAnotherDevice = {
            pairingExpectation.fulfill()
        }

        sut.beginPairingFlow()

        await fulfillment(of: [pairingExpectation], timeout: 1.0)
    }

    private func enableSyncAndWaitForAutoRestorePrompt(_ sut: SyncSettingsViewModel, delegate: MockSyncSettingsViewModelDelegate) async {
        let promptShownExpectation = expectation(description: "Auto-restore ready prompt shown")
        delegate.onShowAutoRestoreReady = {
            promptShownExpectation.fulfill()
        }

        sut.enableSyncToggleTapped()

        await fulfillment(of: [promptShownExpectation], timeout: 1.0)
    }

    private func beginRecoverFlowAndWaitForAutoRestorePrompt(_ sut: SyncSettingsViewModel, delegate: MockSyncSettingsViewModelDelegate) async {
        let promptShownExpectation = expectation(description: "Auto-restore ready prompt shown")
        delegate.onShowAutoRestoreReady = {
            promptShownExpectation.fulfill()
        }

        sut.beginRecoverFlow()

        await fulfillment(of: [promptShownExpectation], timeout: 1.0)
    }

    private func beginRecoverFlowAndWaitForSheet(_ sut: SyncSettingsViewModel) async {
        let recoverSheetExpectation = expectation(description: "Recover synced data sheet is shown")
        let cancellable = sut.$isRecoverSyncedDataSheetVisible
            .dropFirst()
            .sink { isVisible in
                if isVisible {
                    recoverSheetExpectation.fulfill()
                }
            }

        sut.beginRecoverFlow()

        await fulfillment(of: [recoverSheetExpectation], timeout: 1.0)
        cancellable.cancel()
    }

    func testOnlyThisDeviceIsSyncedRequiresExactlyOneDeviceAndItMustBeCurrent() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler())
        let current = SyncSettingsViewModel.Device(id: "1", name: "iPhone", type: "phone", isThisDevice: true)
        let other = SyncSettingsViewModel.Device(id: "2", name: "Mac", type: "desktop", isThisDevice: false)

        XCTAssertFalse(sut.isOnlyThisDeviceSynced)
        sut.devices = [other]
        XCTAssertFalse(sut.isOnlyThisDeviceSynced)
        sut.devices = [current]
        XCTAssertTrue(sut.isOnlyThisDeviceSynced)
        sut.devices = [current, other]
        XCTAssertFalse(sut.isOnlyThisDeviceSynced)
    }

    func testWhenOnlyThisDeviceIsSyncedThenDeleteServerDataIsSelectedByDefault() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), isImprovedPairingFlowEnabled: true)
        sut.devices = [.init(id: "1", name: "iPhone", type: "phone", isThisDevice: true)]

        XCTAssertTrue(sut.isDeleteServerDataSelectedByDefault)
    }

    func testWhenOtherDevicesAreSyncedThenDeleteServerDataIsNotSelectedByDefault() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), isImprovedPairingFlowEnabled: true)
        sut.devices = [
            .init(id: "1", name: "iPhone", type: "phone", isThisDevice: true),
            .init(id: "2", name: "Mac", type: "desktop", isThisDevice: false)
        ]

        XCTAssertFalse(sut.isDeleteServerDataSelectedByDefault)
    }

    func testWhenDevicesAreNotLoadedThenDeleteServerDataIsNotSelectedByDefault() {
        let sut = makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler(), isImprovedPairingFlowEnabled: true)

        XCTAssertFalse(sut.isDeleteServerDataSelectedByDefault)
    }

    private func makeSut(autoRestoreProvider: MockSyncAutoRestoreHandler,
                         delegate: MockSyncSettingsViewModelDelegate? = nil,
                         isImprovedPairingFlowEnabled: Bool = false) -> SyncSettingsViewModel {
        let model = SyncSettingsViewModel(
            isOnDevEnvironment: { false },
            switchToProdEnvironment: {},
            autoRestoreProvider: autoRestoreProvider,
            isImprovedPairingFlowEnabled: isImprovedPairingFlowEnabled
        )
        model.delegate = delegate
        return model
    }
}

private final class MockSyncSettingsViewModelDelegate: SyncManagementViewModelDelegate {

    func dismissPendingLoginEventsOnActivityOpen() {}
    func dismissPendingLoginEvents(withIDs ids: Set<String>) {}

    var authenticateUserCallCount = 0
    var authenticationError: Error?
    var isUserAuthenticationPromptNeeded = false
    private(set) var authenticateUserCallCountsWhenDeviceAuthWillAppear: [Int] = []
    private(set) var deviceAuthPassedWithinGracePeriod: [Bool] = []
    var isPreservedAccountPromptNeededValue = false
    var startedSyncSetupAttempts: [SyncSettingsViewModel.PreservedAccountContinuation] = []
    var authenticateUserCallCountAtLastAttemptStart: Int?
    var continueAfterPreservedAccountRemovalContinuations: [SyncSettingsViewModel.PreservedAccountContinuation] = []
    var showAutoRestoreReadyContinuations: [SyncSettingsViewModel.PreservedAccountContinuation] = []
    var showAutoRestoreReadyCallCount = 0
    var showRecoveringDataAutoRestoreCallCount = 0
    var showRecoveryCodeEntryCallCount = 0
    var recoverSyncedDataSheetClosedCallCount = 0
    var showSyncWithAnotherDeviceCallCount = 0
    var simplifiedCreateAccountAndStartSyncingCallCount = 0
    var onShowAutoRestoreReady: (() -> Void)?
    var onShowRecoveringDataAutoRestore: (() -> Void)?
    var onShowRecoveryCodeEntry: (() -> Void)?
    var onAuthenticateUserFinished: (() -> Void)?
    var onShowSyncWithAnotherDevice: (() -> Void)?
    var firedSyncSetupPixelEvents: [SyncSettingsViewModel.SyncSetupPixelEvent] = []
    var firedAuthenticationResultEvents: [SyncSettingsViewModel.SyncSetupPixelEvent] {
        firedSyncSetupPixelEvents.filter {
            if case .authenticationResult = $0 { return true }
            return false
        }
    }
    var firedDeviceDetailsPixelEvents: [SyncSettingsViewModel.DeviceDetailsPixelEvent] = []
    var firedTurnOffSyncSheetPixelEvents: [SyncSettingsViewModel.TurnOffSyncSheetPixelEvent] = []
    var onSimplifiedConfirmAndDisableSync: (() -> Void)?
    var onDisableSync: (() -> Void)?
    var onConfirmAndDeleteAllData: (() -> Void)?
    var onDeleteAllData: (() -> Void)?

    var syncBookmarksPausedTitle: String?
    var syncCredentialsPausedTitle: String?
    var syncCreditCardsPausedTitle: String?
    var syncPausedTitle: String?
    var syncBookmarksPausedDescription: String?
    var syncCredentialsPausedDescription: String?
    var syncCreditCardsPausedDescription: String?
    var syncPausedDescription: String?
    var syncBookmarksPausedButtonTitle: String?
    var syncCredentialsPausedButtonTitle: String?
    var syncCreditCardsPausedButtonTitle: String?

    func startSyncSetupAttempt(for continuation: SyncSettingsViewModel.PreservedAccountContinuation) {
        startedSyncSetupAttempts.append(continuation)
        authenticateUserCallCountAtLastAttemptStart = authenticateUserCallCount
    }

    func syncSetupDeviceAuthWillAppear() {
        authenticateUserCallCountsWhenDeviceAuthWillAppear.append(authenticateUserCallCount)
    }

    func syncSetupDeviceAuthPassed(withinGracePeriod: Bool) {
        deviceAuthPassedWithinGracePeriod.append(withinGracePeriod)
    }

    func authenticateUser() async throws {
        authenticateUserCallCount += 1
        defer { onAuthenticateUserFinished?() }
        if let authenticationError {
            throw authenticationError
        }
    }

    func showAutoRestoreReady(for continuation: SyncSettingsViewModel.PreservedAccountContinuation) {
        showAutoRestoreReadyCallCount += 1
        showAutoRestoreReadyContinuations.append(continuation)
        onShowAutoRestoreReady?()
    }
    func isPreservedAccountPromptNeeded() -> Bool {
        isPreservedAccountPromptNeededValue
    }
    func continueAfterPreservedAccountRemoval(_ continuation: SyncSettingsViewModel.PreservedAccountContinuation) {
        continueAfterPreservedAccountRemovalContinuations.append(continuation)
    }
    func showRecoveringDataAutoRestore() {
        showRecoveringDataAutoRestoreCallCount += 1
        onShowRecoveringDataAutoRestore?()
    }
    func showRecoveryCodeEntry() {
        showRecoveryCodeEntryCallCount += 1
        onShowRecoveryCodeEntry?()
    }

    func recoverSyncedDataSheetClosed() {
        recoverSyncedDataSheetClosedCallCount += 1
    }

    private(set) var shownSuccessScreens: [SyncSettingsViewModel.SuccessDestination] = []
    func syncSetupSuccessScreenShown(_ destination: SyncSettingsViewModel.SuccessDestination) {
        shownSuccessScreens.append(destination)
    }
    func showSyncWithAnotherDevice() {
        showSyncWithAnotherDeviceCallCount += 1
        onShowSyncWithAnotherDevice?()
    }
    func shareRecoveryPDF() {}
    func simplifiedCreateAccountAndStartSyncing(optionsViewModel: SyncSettingsViewModel) {
        simplifiedCreateAccountAndStartSyncingCallCount += 1
    }
    func simplifiedConfirmAndDisableSync() async -> Bool {
        onSimplifiedConfirmAndDisableSync?()
        return true
    }
    func disableSync() async -> Bool {
        onDisableSync?()
        return true
    }
    func confirmAndDeleteAllData() async -> Bool {
        onConfirmAndDeleteAllData?()
        return true
    }
    func deleteAllData() async -> Bool {
        onDeleteAllData?()
        return true
    }
    func confirmRemoveDevice(_ device: SyncSettingsViewModel.Device) async -> Bool { true }
    func removeDevice(_ device: SyncSettingsViewModel.Device) {}
    func updateDeviceName(_ name: String) {}
    func refreshDevices(clearDevices: Bool) {}
    func updateOptions() {}
    func launchBookmarksViewController() {}
    func launchAutofillViewController() {}
    func launchAutofillCreditCardsViewController() {}
    func showOtherPlatformLinks() {}
    func fireOtherPlatformLinksPixel(event: SyncSettingsViewModel.PlatformLinksPixelEvent, with source: SyncSettingsViewModel.PlatformLinksPixelSource) {}
    func shareLink(for url: URL, with message: String, from sourceView: UIView) {}
    func fireSyncSetupPixel(event: SyncSettingsViewModel.SyncSetupPixelEvent) {
        firedSyncSetupPixelEvents.append(event)
    }
    func fireDeviceDetailsPixel(event: SyncSettingsViewModel.DeviceDetailsPixelEvent) {
        firedDeviceDetailsPixelEvents.append(event)
    }
    func fireTurnOffSyncSheetPixel(event: SyncSettingsViewModel.TurnOffSyncSheetPixelEvent) {
        firedTurnOffSyncSheetPixelEvents.append(event)
    }
}

private enum SyncSettingsViewModelTestsError: Error {
    case expected
}
