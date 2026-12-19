//
//  SyncSettingsViewController+SyncDelegate.swift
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

import Core
import DesignResourcesKit
import UIKit
import SwiftUI
import SyncUI_iOS
import DDGSync
import os.log
import FeatureFlags_iOS
import LocalAuthentication
import PixelKit
import PrivacyConfig

extension SyncSettingsViewController: SyncManagementViewModelDelegate {

    var syncBookmarksPausedTitle: String? {
        UserText.syncLimitExceededTitle
    }
    
    var syncCredentialsPausedTitle: String? {
        UserText.syncLimitExceededTitle
    }

    var syncCreditCardsPausedTitle: String? {
        UserText.syncLimitExceededTitle
    }

    var syncPausedTitle: String? {
        guard let error = getErrorType(from: syncPausedStateManager.currentSyncAllPausedError) else { return nil }
        switch error {
        case .invalidLoginCredentials:
            return UserText.syncLimitExceededTitle
        case .tooManyRequests:
            return UserText.syncErrorTitle
        default:
            assertionFailure("Sync Paused error should be one of those listed")
            return nil
        }
    }
    
    var syncBookmarksPausedDescription: String? {
        guard let error = getErrorType(from: syncPausedStateManager.currentSyncBookmarksPausedError) else { return nil }
        switch error {
        case .bookmarksCountLimitExceeded, .bookmarksRequestSizeLimitExceeded:
            return UserText.bookmarksLimitExceededDescription
        case .badRequestBookmarks:
            return UserText.badRequestErrorDescriptionBookmarks
        default:
            assertionFailure("Sync Bookmarks Paused error should be one of those listed")
            return nil
        }
    }
    
    var syncCredentialsPausedDescription: String? {
        guard let error = getErrorType(from: syncPausedStateManager.currentSyncCredentialsPausedError) else { return nil }
        switch error {
        case .credentialsCountLimitExceeded, .credentialsRequestSizeLimitExceeded:
            return UserText.credentialsLimitExceededDescription
        case .badRequestCredentials:
            return UserText.badRequestErrorDescriptionPasswords
        default:
            assertionFailure("Sync Bookmarks Paused error should be one of those listed")
            return nil
        }
    }

    var syncCreditCardsPausedDescription: String? {
        guard let error = getErrorType(from: syncPausedStateManager.currentSyncCreditCardsPausedError) else { return nil }
        switch error {
        case .creditCardsCountLimitExceeded, .creditCardsRequestSizeLimitExceeded:
            return UserText.creditCardsLimitExceededDescription
        case .badRequestCreditCards:
            return UserText.badRequestErrorDescriptionCreditCards
        default:
            assertionFailure("Sync Credit Cards Paused error should be one of those listed")
            return nil
        }
    }

    var syncPausedDescription: String? {
        guard let error = getErrorType(from: syncPausedStateManager.currentSyncAllPausedError) else { return nil }
        switch error {
        case .invalidLoginCredentials:
            return UserText.invalidLoginCredentialErrorDescription
        case .tooManyRequests:
            return UserText.tooManyRequestsErrorDescription
        default:
            assertionFailure("Sync Paused error should be one of those listed")
            return nil
        }
    }
    
    var syncBookmarksPausedButtonTitle: String? {
        UserText.bookmarksLimitExceededAction
    }
    
    var syncCredentialsPausedButtonTitle: String? {
        UserText.credentialsLimitExceededAction
    }

    var syncCreditCardsPausedButtonTitle: String? {
        UserText.creditCardsLimitExceededAction
    }

    var isUserAuthenticationPromptNeeded: Bool {
        !(userSession.isSessionValid && userAuthenticator.state == .loggedIn)
    }

    func syncSetupDeviceAuthWillAppear() {
        guard canShowDeviceAuthPrompt else { return }
        syncSetupAttemptTracker.recordDeviceAuthShown()
    }

    func syncSetupDeviceAuthPassed(withinGracePeriod: Bool) {
        syncSetupAttemptTracker.recordDeviceAuthPassed(withinGracePeriod: withinGracePeriod)
    }

    func authenticateUser() async throws {
        syncSetupDeviceAuthSystemError = nil
        let error: UserAuthenticator.AuthError? = await withCheckedContinuation { continuation in
            authenticateUser { error in
                continuation.resume(returning: error)
            }
        }
        switch error {
        case nil:
            return
        case .failedToAuthenticate:
            throw SyncSettingsViewModel.UserAuthenticationError.authFailed
        case .noAuthAvailable:
            throw SyncSettingsViewModel.UserAuthenticationError.authUnavailable
        case .systemError(let systemError):
            syncSetupDeviceAuthSystemError = systemError
            throw SyncSettingsViewModel.UserAuthenticationError.authFailed
        }
    }

    func launchAutofillViewController() {
        guard let mainVC = view.window?.rootViewController as? MainViewController else { return }
        dismiss(animated: true)
        mainVC.launchAutofillLogins(source: .sync)
    }

    func launchAutofillCreditCardsViewController() {
        guard let mainVC = view.window?.rootViewController as? MainViewController else { return }
        dismiss(animated: true) {
            mainVC.segueToSettingsAutofillWith(account: nil, card: nil, showCardManagement: true, source: .sync)
        }
    }

    func launchBookmarksViewController() {
        guard let mainVC = view.window?.rootViewController as? MainViewController else { return }
        dismiss(animated: true)
        mainVC.segueToBookmarks()
    }

    func updateDeviceName(_ name: String) {
        Task { @MainActor in
            viewModel.devices = []
            syncService.scheduler.cancelSyncAndSuspendSyncQueue()
            do {
                let devices = try await syncService.updateDeviceName(name)
                mapDevices(devices)
                pixelFiring?.fire(SyncDeviceDetailsPixel.thisDeviceNameUpdated)
            } catch {
                await handleError(SyncErrorMessage.unableToUpdateDeviceName, error: error, event: .syncUpdateDeviceError)
            }
            syncService.scheduler.resumeSyncQueue()
        }
    }

    func dismissPendingLoginEventsOnActivityOpen() {
        do {
            // The notification can open Device Activity before the UI receives its first pending-login update.
            let ids = Set(try syncService.pendingLoginEvents().map(\.id))
            if !ids.isEmpty { dismissPendingLoginEvents(withIDs: ids) }
        } catch {
            Logger.sync.error("Failed to read pending Sync logins: \(String(reflecting: error), privacy: .private)")
        }
    }

    func dismissPendingLoginEvents(withIDs ids: Set<String>) {
        do {
            try syncService.dismissPendingLoginEvents(withIDs: ids)
        } catch {
            Logger.sync.error("Failed to dismiss pending Sync logins: \(String(reflecting: error), privacy: .private)")
        }
    }

    func simplifiedCreateAccountAndStartSyncing(optionsViewModel: SyncSettingsViewModel) {
        Task { @MainActor in
            defer { optionsViewModel.isBusy = false }
            do {
                guard await self.performDeferredPreservedAccountCleanupIfNeeded() else {
                    optionsViewModel.connectingSheetPhase = nil
                    return
                }
                syncSetupAttemptTracker.recordStep(.preparingSync)
                try await self.syncService.createAccount(deviceName: self.deviceName, deviceType: self.deviceType)
                if let createdAccount = self.syncService.account {
                    SyncOwnedAccountTestProof.bindCreatedAccount(userId: createdAccount.userId, environment: self.syncService.serverEnvironment)
                }
                syncSetupAttemptTracker.recordStep(.accountCreated)
                var additionalParameters = self.uiVersionParameters
                additionalParameters[PixelParameters.source] = self.classicPixelSource
                pixelFiring?.fire(Pixel.Event.syncSignupDirect, options: .parameters(additionalParameters))
                optionsViewModel.syncEnabled(recoveryCode: self.recoveryCode)
                self.enableAutoRestoreByDefaultIfNeeded()
                await self.refreshDevicesAfterSimplifiedSyncEnable()

                optionsViewModel.showSuccess(recoveryCode: self.recoveryCode, destination: .newlySyncing)
            } catch {
                if (error as? SyncError) == .accountAlreadyExists {
                    syncSetupAttemptTracker.end(.alreadySignedIn, underlyingError: error)
                } else {
                    syncSetupAttemptTracker.end(with: .accountCreationFailed, underlyingError: error)
                }
                optionsViewModel.connectingSheetPhase = nil
                self.firePixelIfNeededFor(event: .syncSignupError, error: error)
                ActionMessageView.present(message: UserText.simplifiedSyncSetupFailedToast)
            }
        }
    }

    @MainActor
    func handleError(_ type: SyncErrorMessage, error: Error?, event: Pixel.Event?) async {
        await dismissPairingV2Scanner()
        await withCheckedContinuation { continuation in
            if type.shouldSendPixel, let event = event {
                firePixelIfNeededFor(event: event, error: error)
            }
            let alertController = UIAlertController(
                title: type.title,
                message: type.description,
                preferredStyle: .alert)
            let okAction = UIAlertAction(title: type.buttonTitle, style: .default, handler: nil)
            alertController.addAction(okAction)

            if isPresentingConnectingSheet {
                viewModel.dismissConnectingSheet()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self else {
                        continuation.resume()
                        return
                    }
                    self.topmostPresentedViewController().present(alertController, animated: true) {
                        continuation.resume()
                    }
                }
            } else if type == .unableToSyncToServer || type == .unableToSyncWithDevice || type == .unableToMergeTwoAccounts {
                // Gives time to the is syncing view to appear
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self.dismissPresentedViewController { [weak self] in
                        guard let self else {
                            continuation.resume()
                            return
                        }
                        self.present(alertController, animated: true) {
                            continuation.resume()
                        }
                    }
                }
            } else {
                self.dismissPresentedViewController { [weak self] in
                    guard let self else {
                        continuation.resume()
                        return
                    }
                    self.present(alertController, animated: true) {
                        continuation.resume()
                    }
                }
            }
        }
    }

    @MainActor
    func promptToSwitchAccounts(recoveryKey: SyncCode.RecoveryKey) {
        let alertController = UIAlertController(
            title: UserText.syncAlertSwitchAccountTitle,
            message: UserText.syncAlertSwitchAccountMessage,
            preferredStyle: .alert)
        alertController.addAction(title: UserText.syncAlertSwitchAccountButton, style: .default) { [weak self] in
            self?.syncSetupAttemptTracker.recordStep(.syncConfirmation)
            Task {
                self?.pixelFiring?.fire(Pixel.Event.syncUserAcceptedSwitchingAccount)
                await self?.switchAccounts(recoveryKey: recoveryKey)
            }
        }
        alertController.addAction(title: UserText.actionCancel, style: .cancel) { [weak self] in
            self?.syncSetupAttemptTracker.end(.accountSwitchDeclined)
            self?.pixelFiring?.fire(Pixel.Event.syncUserCancelledSwitchingAccount)
            self?.navigationController?.presentedViewController?.dismiss(animated: true)
        }

        let viewControllerToPresentFrom = navigationController?.presentedViewController ?? self
        viewControllerToPresentFrom.present(alertController, animated: true, completion: nil)
        syncSetupAttemptTracker.recordStep(.confirmationScreen)
        pixelFiring?.fire(Pixel.Event.syncAskUserToSwitchAccount)
    }

    @discardableResult
    func switchAccounts(recoveryKey: SyncCode.RecoveryKey, loginFailureFallback: SyncConnectionError = .failedToLogIn) async -> Bool {
        syncSetupAttemptTracker.recordAccountSwitch()
        syncSetupAttemptTracker.recordStep(.preparingSync)
        defer {
            pixelFiring?.fire(Pixel.Event.syncUserSwitchedAccount)
        }

        do {
            try await syncService.disconnect()
        } catch {
            pixelFiring?.fire(Pixel.Event.syncUserSwitchedLogoutError)
        }

        do {
            try await loginAndShowDeviceConnected(recoveryKey: recoveryKey)
        } catch {
            syncSetupAttemptTracker.end(with: SyncConnectionError(loginError: error, fallback: loginFailureFallback), underlyingError: error)
            pixelFiring?.fire(Pixel.Event.syncUserSwitchedLoginError)
            return false
        }
        return true
    }

    private func getErrorType(from errorString: String?) -> AsyncErrorType? {
        guard let errorString = errorString else {
            return nil
        }
        return AsyncErrorType(rawValue: errorString)
    }

    private func firePixelIfNeededFor(event: Pixel.Event, error: Error?) {
        if let syncError = error as? SyncError {
            if !syncError.isServerError {
                pixelFiring?.fire(event.withError(syncError), options: .parameters(syncError.errorParameters))
            }
        } else if let error {
            pixelFiring?.fire(event.withError(error))
        } else {
            pixelFiring?.fire(event)
        }
    }

    func isPreservedAccountPromptNeeded() -> Bool {
        // Only route through the preserved-account prompt when auto-restore is eligible.
        // If auto-restore is disabled, keep the existing setup behavior.
        syncAutoRestoreHandler.isEligibleForAutoRestore()
    }

    @MainActor
    func showAutoRestoreReady(for continuation: SyncSettingsViewModel.PreservedAccountContinuation) {
        syncSetupAttemptTracker.recordStep(.restoreOffer)
        isRestoreOfferVisible = true
        let promptSource = autoRestorePromptSource(for: continuation)
        autoRestorePromptSource = promptSource
        needsPreservedAccountCleanupBeforeServerOperation = false
        dismissPresentedViewController { [weak self] in
            guard let self else { return }
            let readyView = AutoRestoreReadyView(model: self.viewModel, onCancel: { [weak self] in
                self?.pixelFiring?.fire(Pixel.Event.syncAutoRestoreSettingsCancelled, options: .parameters([PixelParameters.source: promptSource.rawValue]))
                self?.viewModel.clearPendingPreservedAccountContinuation()
                self?.viewModel.isBusy = false
                self?.autoRestorePromptSource = nil
                self?.dismissPresentedViewController()
            })
            let controller = DismissibleHostingController(rootView: readyView, onDismiss: { [weak self] in
                self?.viewModel.clearPendingPreservedAccountContinuation()
                self?.viewModel.isBusy = false
                self?.isRestoreOfferVisible = false
                if self?.needsPreservedAccountCleanupBeforeServerOperation == false {
                    self?.autoRestorePromptSource = nil
                    self?.restoreOfferClosed()
                }
            })
            self.navigationController?.present(controller, animated: true) {
                self.pixelFiring?.fire(Pixel.Event.syncAutoRestoreSettingsReadyShown, options: .parameters([PixelParameters.source: promptSource.rawValue]))
            }
        }
    }

    @MainActor
    func continueAfterPreservedAccountRemoval(_ continuation: SyncSettingsViewModel.PreservedAccountContinuation) {
        syncSetupDeviceAuthFailure = nil
        autoRestorePromptSource = autoRestorePromptSource(for: continuation)
        needsPreservedAccountCleanupBeforeServerOperation = true
        dismissPresentedViewController { [weak self] in
            guard let self else { return }
            switch continuation {
            case .setup(let entryPoint):
                self.continueSyncSetupFlow(entryPoint: entryPoint)
            case .recover:
                self.presentRecoveryCodeScan()
            }
        }
    }

    func showRecoveringDataAutoRestore() {
        syncSetupAttemptTracker.switchMode(to: .recovery)
        syncSetupAttemptTracker.recordStep(.preparingSync)
        autoRestorePromptSource = nil
        needsPreservedAccountCleanupBeforeServerOperation = false
        dismissPresentedViewController { [weak self] in
            self?.navigationController?.present(UIHostingController(rootView: RecoveringDataView()), animated: true) { [weak self] in
                guard let self else { return }
                Task {
                    await self.performAutoRestore()
                }
            }
        }
    }

    func performAutoRestore() async {
        do {
            try await syncAutoRestoreHandler.restoreFromPreservedAccount(source: .settings)
        } catch {
            await handleError(.unableToSyncToServer, error: error, event: .syncLoginError)
        }
    }

    func dismissRecoveringDataViewIfPresented() {
        guard navigationController?.presentedViewController is UIHostingController<RecoveringDataView> else {
            return
        }
        dismissPresentedViewController()
    }

    @MainActor
    func showSyncWithAnotherDevice() {
        syncSetupAttemptTracker.switchMode(to: .multiDevice)
        collectCode(intent: .syncAnotherDevice)
    }

    func recoverSyncedDataSheetClosed() {
        endSyncSetupAttemptAsSetupSheetClosed()
    }

    func showRecoveryCodeEntry() {
        dismissRecoverSyncedDataSheetIfNeeded { [weak self] in
            self?.presentRecoveryCodeScan()
        }
    }

    func showOtherPlatformLinks() {
        let controller = UIHostingController(rootView: PlatformLinksView(model: viewModel, source: .activating))
        navigationController?.pushViewController(controller, animated: true)
    }

    func fireOtherPlatformLinksPixel(event: SyncSettingsViewModel.PlatformLinksPixelEvent, with source: SyncSettingsViewModel.PlatformLinksPixelSource) {
        PlatformLinksActions(presenter: self, pixelFiring: pixelFiring).fireOtherPlatformLinksPixel(for: event, source: source)
    }

    func fireAutoRestorePixel(event: SyncSettingsViewModel.AutoRestorePixelEvent) {
        switch event {
        case .settingsPageShown:
            pixelFiring?.fire(Pixel.Event.syncAutoRestoreSettingsPageShown)
        case .settingsPageToggleChanged(let enabled):
            if enabled {
                pixelFiring?.fire(Pixel.Event.syncAutoRestoreSettingsPageToggleEnabled)
            } else {
                pixelFiring?.fire(Pixel.Event.syncAutoRestoreSettingsPageToggleDisabled)
            }
        case .manualRecoveryShown:
            pixelFiring?.fire(Pixel.Event.syncAutoRestoreSettingsManualRecoveryShown)
        case .readyRestoreTapped:
            pixelFiring?.fire(Pixel.Event.syncAutoRestoreSettingsRestoreTapped, options: .parameters(autoRestorePromptSourceParameters))
        case .readySkipRestoreTapped:
            pixelFiring?.fire(Pixel.Event.syncAutoRestoreSettingsSkipRestoreTapped, options: .parameters(autoRestorePromptSourceParameters))
        }
    }

    func fireSyncSetupPixel(event: SyncSettingsViewModel.SyncSetupPixelEvent) {
        switch event {
        case .backUpThisDeviceTapped:
            pixelFiring?.fire(Pixel.Event.settingsSyncBackUpThisDeviceTapped,
                              options: .parameters(uiVersionParameters))
        case .signupConfirmedTapped:
            pixelFiring?.fire(Pixel.Event.settingsSyncSignupConfirmedTapped,
                              options: .parameters(uiVersionParameters))
        case .recoverSyncedDataTapped:
            pixelFiring?.fire(Pixel.Event.settingsSyncRecoverSyncedDataTapped,
                              options: .parameters(uiVersionParameters))
        case .recoveryConfirmedTapped:
            pixelFiring?.fire(Pixel.Event.settingsSyncRecoveryConfirmedTapped,
                              options: .parameters(uiVersionParameters))
        case .anotherDevicePromptShown:
            syncSetupAttemptTracker.recordStep(.choiceScreen)
            pixelFiring?.fire(Pixel.Event.settingsSyncAnotherDevicePromptShown,
                              options: .parameters(uiVersionParameters))
        case .anotherDevicePromptOptionAccepted(let option):
            switch option {
            case .syncAnotherDevice: syncSetupAttemptTracker.switchMode(to: .multiDevice)
            case .thisDeviceOnly: syncSetupAttemptTracker.switchMode(to: .singleDevice)
            }
        case .anotherDevicePromptOptionTapped(let option):
            var parameters = uiVersionParameters
            parameters[PixelParameters.syncPromptOption] = option.rawValue
            pixelFiring?.fire(Pixel.Event.settingsSyncAnotherDevicePromptOptionTapped,
                              options: .parameters(parameters))
        case .anotherDevicePromptDismissed:
            endSyncSetupAttemptAsSetupSheetClosed()
            pixelFiring?.fire(Pixel.Event.settingsSyncAnotherDevicePromptDismissed,
                              options: .parameters(uiVersionParameters))
        case .authenticationResult(let result, let source):
            endSyncSetupAttemptIfDeviceAuthDidNotPass(result)
            pixelFiring?.fire(SyncSetupAuthenticationPixel.result(result, source: source))
        }
    }

    func fireDeviceDetailsPixel(event: SyncSettingsViewModel.DeviceDetailsPixelEvent) {
        let pixel: SyncDeviceDetailsPixel
        switch event {
        case .thisDeviceScreenShown: pixel = .thisDeviceScreenShown
        case .thisDeviceTurnOffSyncTapped: pixel = .thisDeviceTurnOffSyncTapped
        case .otherDeviceScreenShown: pixel = .otherDeviceScreenShown
        case .otherDeviceRemoveDeviceTapped: pixel = .otherDeviceRemoveDeviceTapped
        }
        pixelFiring?.fire(pixel)
    }

    func fireTurnOffSyncSheetPixel(event: SyncSettingsViewModel.TurnOffSyncSheetPixelEvent) {
        let pixel: SyncTurnOffPixel
        switch event {
        case .sheetShown: pixel = .sheetShown
        case .optionSelected(let option): pixel = .optionSelected(option)
        case .deleteServerDataConfirmationConfirmed: pixel = .deleteServerDataConfirmationConfirmed
        case .deleteServerDataConfirmationDismissed: pixel = .deleteServerDataConfirmationDismissed
        }
        pixelFiring?.fire(pixel)
    }

    @MainActor
    func performDeferredPreservedAccountCleanupIfNeeded() async -> Bool {
        guard needsPreservedAccountCleanupBeforeServerOperation else {
            return true
        }
        let attemptID = syncSetupAttemptTracker.currentAttemptID

        if let preservedDeviceId = syncService.account?.deviceId {
            do {
                try await syncService.disconnect(deviceId: preservedDeviceId)
            } catch {
                Logger.sync.error("Best-effort remote disconnect failed for preserved sync account: \(error.localizedDescription, privacy: .public)")
                // Continue with local cleanup so setup can proceed even when remote logout fails.
            }
        }

        do {
            try syncService.removePreservedSyncAccount()
        } catch {
            pixelFiring?.fire(Pixel.Event.syncAutoRestorePreservedAccountClearFailed.withError(error), options: .parameters(autoRestorePromptSourceParameters))
            Logger.sync.error("Failed to clear preserved sync account before server operation: \(error.localizedDescription, privacy: .public)")
            syncSetupAttemptTracker.end(with: .localStorageFailed, underlyingError: error, ifCurrentAttemptIs: attemptID)
            presentPreservedAccountCleanupFailureAlert()
            return false
        }

        pixelFiring?.fire(Pixel.Event.syncAutoRestorePreservedAccountCleared, options: .parameters(autoRestorePromptSourceParameters))
        needsPreservedAccountCleanupBeforeServerOperation = false
        autoRestorePromptSource = nil
        return true
    }

    @MainActor
    private func continueSyncSetupFlow(entryPoint: SyncSettingsViewModel.SyncSetupEntryPoint) {
        switch entryPoint {
        case .pairing:
            showSyncWithAnotherDevice()
        case .simplifiedToggle:
            viewModel.isBusy = false
            viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
        }
    }

    @MainActor
    private func presentRecoveryCodeScan() {
        viewModel.isRecoverSyncedDataSheetVisible = false
        collectCode(intent: .recoverData)
    }

    @MainActor
    private func dismissRecoverSyncedDataSheetIfNeeded(completion: @escaping () -> Void) {
        viewModel.isRecoverSyncedDataSheetVisible = false
        if let presentedViewController = presentedViewController,
           presentedViewController is UIHostingController<RecoverSyncedDataView> {
            presentedViewController.dismiss(animated: true, completion: completion)
            return
        }

        if let presentedViewController = navigationController?.presentedViewController,
           presentedViewController is UIHostingController<RecoverSyncedDataView> {
            presentedViewController.dismiss(animated: true, completion: completion)
            return
        }

        // Nothing to dismiss in this flow, continue immediately.
        completion()
    }

    enum CodeCollectionIntent {
        case syncAnotherDevice
        case recoverData
    }

    private func collectCode(intent: CodeCollectionIntent) {
        pairingV2PeerKind = nil
        codeCollectionIntent = intent
        captureStartingSyncAccount()
        guard featureFlagger.isFeatureOn(.exchangeKeysToSyncWithAnotherDevice) else {
            legacyCollectCode(intent: intent)
            return
        }
        Task { @MainActor in
            let pairingInfo: PairingInfo
            var source: SyncSetupSource
            if shouldUsePreservedAccountForConnectionFlow {
                do {
                    pairingInfo = try await connectionController.startExchangeMode()
                    source = .exchange
                } catch {
                    endSyncSetupAttempt(afterCodePreparationError: error)
                    sendPairingV2PresenterStartFailurePixelIfNeeded(error, setupSource: .exchange)
                    await handleError(SyncErrorMessage.unableToSyncWithDevice, error: error, event: .syncLoginError)
                    return
                }
            } else {
                do {
                    pairingInfo = try await connectionController.startConnectMode()
                    source = .connect
                } catch {
                    endSyncSetupAttempt(afterCodePreparationError: error)
                    sendPairingV2PresenterStartFailurePixelIfNeeded(error, setupSource: .connect)
                    await handleError(SyncErrorMessage.unableToSyncToServer, error: error, event: .syncLoginError)
                    return
                }
            }
            if intent == .recoverData {
                source = .recovery
            }
            let stringForQRCode = featureFlagger.isFeatureOn(.syncSetupBarcodeIsUrlBased) ? pairingInfo.url.absoluteString : pairingInfo.base64Code
            presentScanOrPasteCodeView(
                codeForDisplayOrPasting: pairingInfo.base64Code,
                stringForQRCode: stringForQRCode,
                source: source)
        }
    }

    private func legacyCollectCode(intent: CodeCollectionIntent) {
        pairingV2PeerKind = nil
        Task {
            let stringForQRCode: String
            let codeForDisplayOrPasting: String
            let source: SyncSetupSource
            if shouldUsePreservedAccountForConnectionFlow {
                stringForQRCode = recoveryCode
                codeForDisplayOrPasting = recoveryCode
                source = intent == .syncAnotherDevice ? .exchange : .recovery
            } else {
                do {
                    let pairingInfo = try await connectionController.startConnectMode()
                    stringForQRCode = featureFlagger.isFeatureOn(.syncSetupBarcodeIsUrlBased) ? pairingInfo.url.absoluteString : pairingInfo.base64Code
                    codeForDisplayOrPasting = pairingInfo.base64Code
                    source = intent == .syncAnotherDevice ? .connect : .recovery
                } catch {
                    endSyncSetupAttempt(afterCodePreparationError: error)
                    sendPairingV2PresenterStartFailurePixelIfNeeded(error, setupSource: .connect)
                    await handleError(SyncErrorMessage.unableToSyncToServer, error: error, event: .syncLoginError)
                    return
                }
            }
            presentScanOrPasteCodeView(
                codeForDisplayOrPasting: codeForDisplayOrPasting,
                stringForQRCode: stringForQRCode,
                source: source)
        }
    }

    private func presentScanOrPasteCodeView(codeForDisplayOrPasting: String,
                                            stringForQRCode: String,
                                            source: SyncSetupSource) {
        scanSetupSource = source
        scanScreenCameraPermission = nil
        let model = ScanOrPasteCodeViewModel(
            codeForDisplayOrPasting: codeForDisplayOrPasting,
            qrCodeString: stringForQRCode,
            source: CodeCollectionSource(syncSetupSource: source),
            isSyncPairingUrlEnabled: featureFlagger.isFeatureOn(.syncPairingUrl))
        model.delegate = self
        scanCodeViewModel = model

        let rootView = ScanQRCodeView(model: model)
        let controller = UIHostingController(rootView: rootView)

        let navController = UIDevice.current.userInterfaceIdiom == .phone
        ? PortraitNavigationController(rootViewController: controller)
        : UINavigationController(rootViewController: controller)

        navController.overrideUserInterfaceStyle = .dark
        navController.view.backgroundColor = UIColor(singleUseColor: .syncScreenBackground)
        let transparentAppearance = UINavigationBarAppearance()
        transparentAppearance.configureWithTransparentBackground()
        navController.navigationBar.standardAppearance = transparentAppearance
        navController.navigationBar.scrollEdgeAppearance = transparentAppearance
        navController.setNeedsStatusBarAppearanceUpdate()
        if UIDevice.current.userInterfaceIdiom == .pad {
            navController.modalPresentationStyle = .formSheet
        } else {
            navController.modalPresentationStyle = .fullScreen
        }
        navController.presentationController?.delegate = self
        scanCodeNavigationController = navController
        navigationController?.present(navController, animated: true)
    }

    func requestCameraPermission(for model: ScanOrPasteCodeViewModel) {
        Task { @MainActor in
            await checkCameraPermission(model: model)
        }
    }

    @MainActor
    func checkCameraPermission(model: ScanOrPasteCodeViewModel) async {
        switch SyncCameraPermissionPixelValue(cameraAuthorization.authorizationStatus) {
        case .authorized:
            model.videoPermission = .authorised
        case .denied:
            model.videoPermission = .denied
        case .notDetermined:
            let granted = await cameraAuthorization.requestAccess()
            pixelFiring?.fire(SyncCameraPermissionPixel.promptResult(granted: granted))
            model.videoPermission = granted ? .authorised : .denied
        }
        recordSyncSetupCameraPermission()
    }

    func controllerShouldAllowPairingV2PeerToJoin(peerName: String?, peerKind: PairingV2DeviceKind) async -> Bool {
        await confirmPairingV2Peer(peerName: peerName, peerKind: peerKind, setupRole: .sharer)
    }

    func controllerShouldJoinPairingV2Peer(peerName: String?, peerKind: PairingV2DeviceKind) async -> Bool {
        let codeSource = pairingV2JoinerCodeSource ?? .qrCode
        let isConfirmed = await confirmPairingV2Peer(peerName: peerName, peerKind: peerKind, setupRole: .receiver(.exchange, codeSource))
        pairingV2JoinerCodeSource = nil
        return isConfirmed
    }

    func controllerDismissPairingV2Confirmation() async {
        guard pairingV2ConfirmationContinuation != nil else {
            return
        }
        pairingV2ConfirmationWasDismissedByController = true
        await withCheckedContinuation { continuation in
            resolvePairingV2Confirmation(false, dismissAlert: true) {
                continuation.resume()
            }
        }
    }

    private func confirmPairingV2Peer(peerName: String?, peerKind: PairingV2DeviceKind, setupRole: SyncSetupRole) async -> Bool {
        let peerName = pairingV2DisplayName(for: peerName)
        let message = UserText.syncPairingV2ConfirmationMessage(peerName, isThirdPartyPeer: peerKind == .thirdParty)
        let isConfirmed = await presentPairingV2ConfirmationAlert(message: message)
        let wasDismissedByController = pairingV2ConfirmationWasDismissedByController
        pairingV2ConfirmationWasDismissedByController = false
        guard !Task.isCancelled else {
            return false
        }
        if !isConfirmed, !wasDismissedByController {
            syncSetupAttemptTracker.end(.syncConfirmationDenied)
            sendSyncConfirmationDeniedSetupEndedAbandonedPixel(setupRole: setupRole)
            await dismissPairingV2Setup()
        } else if isConfirmed {
            pairingV2PeerKind = peerKind
        }
        return isConfirmed
    }

    private func presentPairingV2ConfirmationAlert(message: String) async -> Bool {
        guard !Task.isCancelled else {
            return false
        }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: UserText.syncPairingV2ConfirmationTitle, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: UserText.actionCancel, style: .cancel) { [weak self] _ in
                self?.resolvePairingV2Confirmation(false, dismissAlert: true)
            })
            let confirmAction = UIAlertAction(title: UserText.syncPairingV2ConfirmationAction, style: .default) { [weak self] _ in
                self?.resolvePairingV2Confirmation(true)
            }
            alert.addAction(confirmAction)
            alert.preferredAction = confirmAction

            pairingV2ConfirmationContinuation = continuation
            pairingV2ConfirmationAlert = alert
            topmostPresentedViewController().present(alert, animated: true)
        }
    }

    private func resolvePairingV2Confirmation(_ isConfirmed: Bool, dismissAlert: Bool = false, completion: (() -> Void)? = nil) {
        guard let continuation = pairingV2ConfirmationContinuation else {
            completion?()
            return
        }

        let alert = pairingV2ConfirmationAlert
        pairingV2ConfirmationContinuation = nil
        pairingV2ConfirmationAlert = nil
        if dismissAlert, let alert, alert.presentingViewController != nil {
            alert.dismiss(animated: true) {
                continuation.resume(returning: isConfirmed)
                completion?()
            }
        } else {
            continuation.resume(returning: isConfirmed)
            completion?()
        }
    }

    private func topmostPresentedViewController() -> UIViewController {
        var topController: UIViewController = view.window?.rootViewController ?? navigationController ?? self
        while let presented = topController.presentedViewController, !presented.isBeingDismissed {
            topController = presented
        }
        return topController
    }

    private func pairingV2DisplayName(for peerName: String?) -> String {
        guard let peerName = peerName?.trimmingCharacters(in: .whitespacesAndNewlines), !peerName.isEmpty else {
            return UserText.syncPairingV2UnknownPeerName
        }
        return peerName
    }

    func dismissPairingV2Setup() async {
        await dismissPairingV2Scanner()
        viewModel.dismissConnectingSheet()
    }

    private func dismissPairingV2Scanner() async {
        // Dismiss from the presenter so both the scanner and its nested QR sheet are removed.
        if let scanner = scanCodeNavigationController,
           let presenter = scanner.presentingViewController,
           presenter.presentedViewController === scanner {
            await withCheckedContinuation { continuation in
                presenter.dismiss(animated: true) {
                    continuation.resume()
                }
            }
        }
    }

    func simplifiedConfirmAndDisableSync() async -> Bool {
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: UserText.simplifiedSyncTurnOffTitle,
                                          message: UserText.simplifiedSyncTurnOffMessage,
                                          preferredStyle: .alert)
            let cancelAction = UIAlertAction(title: UserText.actionCancel, style: .cancel) { _ in
                continuation.resume(returning: false)
            }
            let turnOffAction = UIAlertAction(title: UserText.simplifiedSyncTurnOffAction, style: .default) { _ in
                Task { @MainActor in
                    continuation.resume(returning: await self.disableSync())
                }
            }
            alert.addAction(cancelAction)
            alert.addAction(turnOffAction)
            self.present(alert, animated: true)
        }
    }

    @MainActor
    func disableSync() async -> Bool {
        do {
            try await syncService.disconnect()
            pixelFiring?.fire(Pixel.Event.syncDisabled, options: .parameters(uiVersionParameters))
            syncPausedStateManager.syncDidTurnOff()
            return true
        } catch {
            await handleError(SyncErrorMessage.unableToTurnSyncOff, error: error, event: .syncLogoutError)
            return false
        }
    }

    @MainActor
    func deleteAllData() async -> Bool {
        if SyncOwnedAccountTestProof.requiresOwnedAccountProof {
            guard SyncOwnedAccountTestProof.isEnabled,
                  SyncOwnedAccountTestProof.hasFreshSimulatorOptIn,
                  syncService.serverEnvironment == .development,
                  viewModel.devices.count == 1,
                  viewModel.devices.first?.isThisDevice == true,
                  let account = syncService.account,
                  SyncOwnedAccountTestProof.matchesCreatedAccount(userId: account.userId, environment: syncService.serverEnvironment) else {
                return false
            }
        }
        var parameters = uiVersionParameters
        parameters[PixelParameters.connectedDevices] = "\(viewModel.devices.count)"
        do {
            try await syncService.deleteAccount()
            if SyncOwnedAccountTestProof.isMigrationUITest {
                SyncOwnedAccountTestProof.clear()
            }
            pixelFiring?.fire(Pixel.Event.syncDisabledAndDeleted, options: .parameters(parameters))
            viewModel.isSyncEnabled = false
            syncPausedStateManager.syncDidTurnOff()
            ActionMessageView.present(message: UserText.simplifiedSyncDataDeletedToast)
            return true
        } catch {
            await handleError(SyncErrorMessage.unableToDeleteData, error: error, event: .syncDeleteAccountError)
            return false
        }
    }

    func confirmRemoveDevice(_ device: SyncSettingsViewModel.Device) async -> Bool {
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: UserText.syncRemoveDeviceTitle,
                                          message: UserText.syncRemoveDeviceMessage(device.name),
                                          preferredStyle: .alert)
            alert.addAction(title: UserText.actionCancel, style: .cancel) {
                continuation.resume(returning: false)
            }
            alert.addAction(title: UserText.syncRemoveDeviceConfirmAction, style: .destructive) {
                continuation.resume(returning: true)
            }
            self.present(alert, animated: true)
        }
    }

    func removeDevice(_ device: SyncSettingsViewModel.Device) {
        Task { @MainActor in
            do {
                try await syncService.disconnect(deviceId: device.id)
                pixelFiring?.fire(SyncDeviceDetailsPixel.otherDeviceRemoveDeviceConfirmed)
                refreshDevices()
            } catch {
                await handleError(SyncErrorMessage.unableToRemoveDevice, error: error, event: .syncRemoveDeviceError)
            }
        }
    }

    func codeEntryScreenShown() {
        syncSetupAttemptTracker.recordStep(.codeEntry)
        pixelFiring?.fire(Pixel.Event.syncSetupManualCodeEntryScreenShown,
                          options: .parameters([
                            SyncSetupPixelInfo.Parameter.myKind: SyncSetupPixelInfo.Value.ddg,
                            SyncSetupPixelInfo.Parameter.flowVersion: syncSetupPixelFlowVersion,
                            PixelParameters.uiVersion: syncUIVersion
                          ]))
    }

    func barcodeScreenShown() {
        syncSetupAttemptTracker.recordStep(.codeScreen)
        fireScanFlowScreenShownPixel(.syncSetupBarcodeScreenShown)
    }

    func syncCodeSheetDismissed() {
        syncSetupAttemptTracker.closeCodeScreen()
    }

    func scanQRCodeScreenShown() {
        syncSetupAttemptTracker.recordStep(.codeEntry)
        recordSyncSetupCameraPermission()
        let cameraPermission = SyncCameraPermissionPixelValue(cameraAuthorization.authorizationStatus)
        if scanScreenCameraPermission == nil {
            scanScreenCameraPermission = cameraPermission
        }
        fireScanFlowScreenShownPixel(.syncSetupScanQRScreenShown,
                                     additionalParameters: [SyncCameraPermissionPixelValue.parameterKey: cameraPermission.rawValue])
    }

    private func fireScanFlowScreenShownPixel(_ pixel: Pixel.Event, additionalParameters: [String: String] = [:]) {
        var parameters = [
            SyncSetupPixelInfo.Parameter.myKind: SyncSetupPixelInfo.Value.ddg,
            SyncSetupPixelInfo.Parameter.flowVersion: syncSetupPixelFlowVersion,
            PixelParameters.uiVersion: syncUIVersion
        ]
        parameters[PixelParameters.source] = classicPixelSource ?? scanSetupSource?.rawValue
        parameters.merge(additionalParameters) { _, new in new }
        pixelFiring?.fire(pixel, options: .parameters(parameters))
    }

    func codeCopied(_ code: String, source: CodeCollectionSource) {
        fireBarcodeCodeCopiedPixel(for: code, sourceHint: source)
    }

    @MainActor
    private func presentPreservedAccountCleanupFailureAlert() {
        let alertController = UIAlertController(title: SyncErrorMessage.unknownError.title, message: SyncErrorMessage.unknownError.description, preferredStyle: .alert)
        alertController.addAction(UIAlertAction(title: UserText.syncPausedAlertOkButton, style: .default))

        dismissPresentedViewController { [weak self] in
            self?.present(alertController, animated: true)
        }
    }

    private var autoRestorePromptSourceParameters: [String: String] {
        guard let autoRestorePromptSource else {
            return [:]
        }
        return [PixelParameters.source: autoRestorePromptSource.rawValue]
    }

    private func autoRestorePromptSource(for continuation: SyncSettingsViewModel.PreservedAccountContinuation) -> AutoRestorePromptSource {
        switch continuation {
        case .setup(let entryPoint):
            switch entryPoint {
            case .pairing:
                return .syncPairing
            case .simplifiedToggle:
                return .syncBackup
            }
        case .recover:
            return .syncRecover
        }
    }
}

extension SyncSettingsViewController: UIAdaptivePresentationControllerDelegate {

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === scanCodeNavigationController, let scanSetupSource else { return }
        endCodeCollection(source: CodeCollectionSource(syncSetupSource: scanSetupSource))
    }
}

// MARK: - Simplified Sync

extension SyncSettingsViewController {
    private func refreshDevicesAfterSimplifiedSyncEnable() async {
        do {
            let devices = try await syncService.fetchDevices()
            mapDevices(devices)
        } catch {
            Logger.sync.error("Failed to fetch devices after simplified sync enable: \(error.localizedDescription, privacy: .public)")
        }
    }

    func simplifiedCopyRecoveryCode() {
        if SyncUITestRecoveryCodeStore.isEnabled {
            SyncUITestRecoveryCodeStore.recoveryCode = recoveryCode
        } else {
            UIPasteboard.general.string = recoveryCode
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        ActionMessageView.presentTracked(
            message: UserText.simplifiedRecoveryCodeCopiedToast,
            messageAccessibilityIdentifier: "SyncRecoveryCodeCopiedToast")
    }

}

// MARK: - DismissibleHostingController

private class DismissibleHostingController<Content: View>: UIHostingController<Content> {

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return ThemeManager.shared.currentTheme.statusBarStyle
    }

    let onDismiss: () -> Void

    init(rootView: Content, onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        super.init(rootView: rootView)
    }

    required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onDismiss()
    }
}

private class PortraitNavigationController: UINavigationController {

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        [.portrait, .portraitUpsideDown]
    }
}

private extension CodeCollectionSource {

    init(syncSetupSource: SyncSetupSource) {
        switch syncSetupSource {
        case .exchange:
            self = .exchange
        case .recovery:
            self = .recovery
        case .connect, .unknown:
            self = .connect
        }
    }
}

private enum SyncSetupPixelInfo {
    enum Parameter {
        static let flowVersion = "flow_version"
        static let myKind = "my_kind"
    }

    enum Value {
        static let ddg = "ddg"
    }
}

extension SyncSettingsViewController {

    var syncSetupFlowVersion: SyncSetupWideEventData.FlowVersion {
        featureFlagger.syncSetupFlowVersion
    }

    var syncSetupPixelFlowVersion: String {
        syncSetupFlowVersion.rawValue
    }

    func startSyncSetupAttempt(for continuation: SyncSettingsViewModel.PreservedAccountContinuation) {
        syncSetupDeviceAuthFailure = nil
        syncSetupAttemptTracker.start(entryPoint: syncSetupContextName,
                                      setupMode: SyncSetupWideEventData.SetupMode(continuation),
                                      existingAccount: syncService.authState != .inactive,
                                      flowVersion: syncSetupFlowVersion,
                                      uiVersion: syncSetupUIVersion)
    }

    func startDeepLinkSyncSetupAttempt(flowVersion: SyncSetupWideEventData.FlowVersion) {
        syncSetupDeviceAuthFailure = nil
        syncSetupAttemptTracker.start(entryPoint: SourceConstants.deepLink,
                                      setupMode: .multiDevice,
                                      existingAccount: syncService.authState != .inactive,
                                      flowVersion: flowVersion,
                                      uiVersion: syncSetupUIVersion)
    }

    func syncSetupSuccessScreenShown(_ destination: SyncSettingsViewModel.SuccessDestination) {
        syncSetupAttemptTracker.succeed(destination == .newlySyncing ? .recoveryCodeShown : .successScreenShown)
    }

    fileprivate func endSyncSetupAttemptIfDeviceAuthDidNotPass(_ result: SyncSettingsViewModel.SetupAuthenticationResult) {
        let failure: SyncSetupDeviceAuthFailure
        switch result {
        case .succeeded:
            syncSetupDeviceAuthFailure = nil
            return
        case .failed:
            failure = syncSetupDeviceAuthSystemError.map(SyncSetupDeviceAuthFailure.init(systemError:)) ?? .cancelled
        case .unconfigured:
            failure = .unavailable
        }
        if isSetupSheetOfferingRetry {
            syncSetupDeviceAuthFailure = failure
        } else {
            syncSetupAttemptTracker.end(failure.outcome, underlyingError: failure.error)
        }
    }

    private var isSetupSheetOfferingRetry: Bool {
        viewModel.connectingSheetPhase == .syncAnotherDevice(isConnecting: false)
            || viewModel.isRecoverSyncedDataSheetVisible
            || isRestoreOfferVisible
    }

    func restoreOfferClosed() {
        syncSetupAttemptTracker.closeRestoreOffer(outcome: syncSetupDeviceAuthFailure?.outcome ?? .userClosed,
                                                  underlyingError: syncSetupDeviceAuthFailure?.error)
    }

    fileprivate func endSyncSetupAttemptAsSetupSheetClosed() {
        syncSetupAttemptTracker.end(syncSetupDeviceAuthFailure?.outcome ?? .userClosed,
                                    underlyingError: syncSetupDeviceAuthFailure?.error)
    }

    fileprivate func recordSyncSetupCameraPermission() {
        let permission = SyncCameraPermissionPixelValue(cameraAuthorization.authorizationStatus)
        syncSetupAttemptTracker.recordCameraPermission(SyncSetupWideEventData.CameraPermission(permission))
    }

    fileprivate func endSyncSetupAttempt(afterCodePreparationError error: Error) {
        guard let operationFailure = error as? PairingV2OperationFailure else {
            syncSetupAttemptTracker.end(with: .unexpectedFailure, underlyingError: error)
            return
        }
        syncSetupAttemptTracker.end(with: .pairingV2OperationFailure(operationFailure.context), underlyingError: operationFailure.underlyingError)
    }
}

extension FeatureFlagger {

    var syncSetupFlowVersion: SyncSetupWideEventData.FlowVersion {
        guard isFeatureOn(.syncCanUseV2ConnectFlow) else { return .v1 }
        return isFeatureOn(.syncCanUseExchangeV2Point1) ? .v21 : .v2
    }
}

private extension SyncSetupWideEventData.CameraPermission {
    init(_ permission: SyncCameraPermissionPixelValue) {
        switch permission {
        case .authorized: self = .granted
        case .denied: self = .denied
        case .notDetermined: self = .notDetermined
        }
    }
}

private extension SyncSetupWideEventData.SetupMode {
    init(_ continuation: SyncSettingsViewModel.PreservedAccountContinuation) {
        switch continuation {
        case .setup(.pairing): self = .multiDevice
        case .setup(.simplifiedToggle): self = .singleDevice
        case .recover: self = .recovery
        }
    }
}

struct SyncSetupDeviceAuthFailure {
    let outcome: SyncSetupWideEventData.Outcome
    let error: Error?

    static var cancelled: SyncSetupDeviceAuthFailure {
        SyncSetupDeviceAuthFailure(outcome: .deviceAuthCancelled, error: nil)
    }

    static var unavailable: SyncSetupDeviceAuthFailure {
        SyncSetupDeviceAuthFailure(outcome: .deviceAuthUnavailable, error: nil)
    }

    init(outcome: SyncSetupWideEventData.Outcome, error: Error?) {
        self.outcome = outcome
        self.error = error
    }

    init(systemError: NSError) {
        let code = systemError.domain == LAErrorDomain ? LAError.Code(rawValue: systemError.code) : nil
        switch code {
        case .biometryLockout?, .biometryNotAvailable?, .biometryNotEnrolled?, .passcodeNotSet?:
            self.init(outcome: .deviceAuthUnavailable, error: nil)
        default:
            self.init(outcome: .deviceAuthError, error: systemError)
        }
    }
}
