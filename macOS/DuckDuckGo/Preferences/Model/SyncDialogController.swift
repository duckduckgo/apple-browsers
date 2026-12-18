//
//  SyncDialogController.swift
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

import AppKit
import Foundation
import DDGSync
import Combine
import CombineExtensions
import DesignResourcesKit
import Common
import FoundationExtensions
import SystemConfiguration
import SyncUI_macOS
import SwiftUI
import DDGNavigation
import Persistence
import PixelKit
import os.log
import PrivacyConfig
import AttributedMetric

/// Protocol for handling sync settings view interactions and device management.
/// 
/// This protocol defines the interface for managing sync-related user actions,
/// device operations, and data recovery functionality in the sync settings UI.
@MainActor
protocol SyncSettingsViewHandling {
    /// Presents the device details view for the specified sync device, authenticating the user first when required
    /// - Parameter device: The sync device to display details for
    func presentDeviceDetails(_ device: SyncDevice) async

    /// Presents the delete account confirmation dialog, authenticating the user first when required
    func presentDeleteAccount() async

    /// Initiates the sync setup flow to connect with another device
    func syncWithAnotherDevicePressed(source: SyncDeviceButtonTouchpoint?) async

    /// Initiates the sync setup flow to connect with the server
    func syncWithServerPressed() async

    /// Initiates the data recovery flow for restoring sync data
    func recoverDataPressed() async

    /// Saves the recovery code as a PDF document
    /// - Parameter requiresAuthentication: Whether the user should be authenticated before the code is exported
    func saveRecoveryPDF(requiresAuthentication: Bool)

    // These two members should probably be split out / moved to DDGSync
    /// Refreshes the list of connected sync devices
    func refreshDevices()

    /// Publisher that emits updates to the list of connected sync devices
    var devicesPublisher: AnyPublisher<[SyncDevice], Never> { get }
}

@MainActor
final class SyncDialogController {
    private let syncService: DDGSyncing
    private let managementDialogModel: ManagementDialogModel
    private let userAuthenticator: UserAuthenticating
    private let syncPausedStateManager: any SyncPausedStateManaging
    private let featureFlagger: FeatureFlagger
    private let pixelFiring: PixelFiring?
    private let keyValueStore: KeyValueStoring
    private let diagnosisHelper: SyncDiagnosisHelper
    private let deviceNameProvider: @MainActor () -> String
    private let syncSetupAttemptTracker: SyncSetupAttemptTracker?
    private var syncSetupAttemptID: SyncSetupAttemptTracker.AttemptID?

    private enum Constants {
        static let authenticationCancelledPromptCountKey = "sync.authentication-cancelled-prompt.presented-count"
        static let authenticationCancelledPromptMaxPresentationCount = 2
    }

    private static let defaultCloseSetupConfirmation: @MainActor () async -> Bool = {
        NSAlert.syncCloseSetupConfirmation().runModal() == .alertFirstButtonReturn
    }
    private let confirmCloseSetup: @MainActor () async -> Bool
    private let confirmPairingV2Setup: (@MainActor (String) async -> Bool)?

    private let connectionControllerFactory: (DDGSyncing, SyncConnectionControllerDelegate) -> SyncConnectionControlling
    private lazy var connectionController: SyncConnectionControlling = connectionControllerFactory(syncService, self)

    private var cancellables = Set<AnyCancellable>()
    private var syncPromoSource: String?
    private var syncSetupEntryPoint: SyncSetupEntryPoint?
    private var authenticationCancelledPromptContinuation: (@MainActor () -> Void)?
    private var isFlowAuthenticationDeferred = false
    private var pendingFallbackAbandonedPixel: SyncSetupPixelKitEvent?
    private var isReturningToAnotherDevicePrompt = false
    private var pairingV2PeerKind: PairingV2DeviceKind?
    private var pairingV2ConfirmationRequest: PendingPairingConfirmation?
    private var pairingV2ConfirmationWasDismissedByController = false
    private var displayedCodeSetupSource: SyncSetupSource?
    private var hostDeviceWaitCancellable: AnyCancellable?
    private var hostDeviceRefreshCancellable: AnyCancellable?
    private var pendingSyncSuccessDialog: ManagementDialogKind?
    private var startingSyncAccountUserId: String?

    @Published var stringForQR: String?
    @Published var codeForDisplayOrPasting: String?
    private var recoveryCode: String? {
        syncService.recoveryCode
    }

    private var isScreenLocked: Bool = false

    @Published var devices: [SyncDevice] = []

    weak var coordinationDelegate: DeviceSyncCoordinationDelegate?

    init(
        syncService: DDGSyncing,
        managementDialogModel: ManagementDialogModel = ManagementDialogModel(),
        userAuthenticator: UserAuthenticating = DeviceAuthenticator.shared,
        syncPausedStateManager: any SyncPausedStateManaging,
        connectionControllerFactory: ((DDGSyncing, SyncConnectionControllerDelegate) -> SyncConnectionControlling)? = nil,
        featureFlagger: FeatureFlagger? = nil,
        pixelFiring: PixelFiring? = PixelKit.shared,
        keyValueStore: KeyValueStoring = UserDefaults.standard,
        confirmCloseSetup: (@MainActor () async -> Bool)? = nil,
        confirmPairingV2Setup: (@MainActor (String) async -> Bool)? = nil,
        deviceNameProvider: (@MainActor () -> String)? = nil,
        syncSetupAttemptTracker: SyncSetupAttemptTracker? = nil
    ) {
        self.confirmCloseSetup = confirmCloseSetup ?? SyncDialogController.defaultCloseSetupConfirmation
        self.confirmPairingV2Setup = confirmPairingV2Setup
        self.syncService = syncService
        self.userAuthenticator = userAuthenticator
        self.syncPausedStateManager = syncPausedStateManager
        self.syncSetupAttemptTracker = syncSetupAttemptTracker
        self.connectionControllerFactory = connectionControllerFactory ?? { syncService, delegate in
            let device = SyncDialogController.deviceInfo()
            return syncService.createConnectionController(deviceName: device.name,
                                                          deviceType: device.type,
                                                          delegate: delegate,
                                                          attemptTracker: syncSetupAttemptTracker)
        }
        self.featureFlagger = featureFlagger ?? Application.appDelegate.featureFlagger
        self.pixelFiring = pixelFiring
        self.keyValueStore = keyValueStore
        self.deviceNameProvider = deviceNameProvider ?? { Self.deviceInfo().name }
        self.managementDialogModel = managementDialogModel
        diagnosisHelper = SyncDiagnosisHelper(syncService: syncService)

        self.managementDialogModel.delegate = self

        setUpObservables()
    }

    private func setUpObservables() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(launchedFromSyncPromo(_:)),
                                               name: SyncPromoManager.SyncPromoManagerNotifications.didGoToSync,
                                               object: nil)
        syncService.authStatePublisher
            .removeDuplicates()
            .asVoid()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.refreshDevices()
            }
            .store(in: &cancellables)

        let screenIsLockedPublisher = DistributedNotificationCenter.default
            .publisher(for: .init(rawValue: "com.apple.screenIsLocked"))
            .map { _ in true }
        let screenIsUnlockedPublisher = DistributedNotificationCenter.default
            .publisher(for: .init(rawValue: "com.apple.screenIsUnlocked"))
            .map { _ in false }

        Publishers.Merge(screenIsLockedPublisher, screenIsUnlockedPublisher)
            .receive(on: DispatchQueue.main)
            .assign(to: \.isScreenLocked, onWeaklyHeld: self)
            .store(in: &cancellables)
    }

    @objc
    func launchedFromSyncPromo(_ sender: Notification) {
        guard syncPromoSource.flatMap(SyncPairingURL.init(rawValue:)) == nil else { return }
        syncPromoSource = sender.userInfo?[SyncPromoManager.Constants.syncPromoSourceKey] as? String
        syncSetupEntryPoint = sender.userInfo?[SyncPromoManager.Constants.syncSetupEntryPointKey] as? SyncSetupEntryPoint
    }

    private func startSyncSetupAttempt(setupMode: SyncSetupWideEventData.SetupMode) {
        syncSetupAttemptTracker?.start(entryPoint: (syncSetupEntryPoint ?? .settingsPage).rawValue,
                                       setupMode: setupMode,
                                       existingAccount: syncService.account != nil,
                                       flowVersion: SyncSetupWideEventData.FlowVersion(rawValue: syncSetupFlowVersion) ?? .v1,
                                       uiVersion: .v2)
        syncSetupAttemptID = syncSetupAttemptTracker?.currentAttemptID
    }

    private var syncSetupAttempt: SyncSetupAttemptTracker? {
        guard let syncSetupAttemptTracker, let syncSetupAttemptID,
              syncSetupAttemptTracker.currentAttemptID == syncSetupAttemptID else {
            return nil
        }
        return syncSetupAttemptTracker
    }

    private func endSyncSetupAttempt(_ attemptID: SyncSetupAttemptTracker.AttemptID?, afterCodePreparationError error: Error) {
        guard let operationFailure = error as? PairingV2OperationFailure else {
            syncSetupAttemptTracker?.end(with: .unexpectedFailure, underlyingError: error, ifCurrentAttemptIs: attemptID)
            return
        }
        syncSetupAttemptTracker?.end(with: .pairingV2OperationFailure(operationFailure.context),
                                     underlyingError: operationFailure.underlyingError,
                                     ifCurrentAttemptIs: attemptID)
    }

    @MainActor
    func presentDeleteAccount() async {
        guard await checkAuthenticated() else {
            return
        }
        let devices = self.devices
        let thisDevice = devices.first(where: \.isCurrent)
            ?? SyncDevice(kind: .current, name: deviceNameProvider(), id: syncService.account?.deviceId ?? "")
        pixelFiring?.fire(SyncTurnOffPixelKitEvent.dialogShown)
        presentDialog(for: .turnOffSyncOptions(thisDevice: thisDevice,
                                               devices: devices,
                                               deletesServerDataByDefault: devices.count == 1))
    }

    // MARK: - Private Helper Methods

    @MainActor
    private func presentDialog(for currentDialog: ManagementDialogKind) {
        switch currentDialog {
        case .syncWithAnotherDevice:
            managementDialogModel.isSyncPairingUrlEnabled = featureFlagger.isFeatureOn(.syncPairingUrl)
        case .pairingSuccess, .saveRecoveryCode:
            managementDialogModel.thisDeviceName = deviceNameProvider()
        default:
            break
        }
        managementDialogModel.currentDialog = currentDialog
        recordSyncSetupStep(for: currentDialog)
    }

    private func recordSyncSetupStep(for dialog: ManagementDialogKind) {
        switch dialog {
        case .syncAnotherDevicePrompt where !isReturningToAnotherDevicePrompt:
            syncSetupAttempt?.recordStep(.choiceScreen)
        case .syncWithAnotherDevice:
            syncSetupAttempt?.recordStep(.codeScreen)
        case .enterRecoveryCode:
            syncSetupAttempt?.recordStep(.codeEntry)
        case .saveRecoveryCode:
            syncSetupAttempt?.succeed(.recoveryCodeShown)
        case .pairingSuccess:
            syncSetupAttempt?.succeed(.successScreenShown)
        case .syncThisDeviceFallback:
            syncSetupAttempt?.recordSyncThisDeviceOffer()
        default:
            break
        }
    }

    private func fireSetupOutcomePixel(_ event: SyncSetupPixelKitEvent) {
        let source = syncPromoSource.flatMap(SyncPairingURL.init(rawValue:))
        let parameters = source.map { [SyncSetupPixelKitEvent.ParameterKey.launchSource: $0.rawValue] } ?? [:]
        pixelFiring?.fire(event, options: .parameters(parameters))
    }

    static private func deviceInfo() -> (name: String, type: String) {
        guard let computerName = SCDynamicStoreCopyComputerName(nil, nil) as? String else {
            PixelKit.fire(SyncDeviceNamePixel.computerNameUnavailable, frequency: .dailyAndCount)
            return (name: ProcessInfo.processInfo.hostName, type: "desktop")
        }
        return (name: computerName, type: "desktop")
    }

    @MainActor
    private func mapDevices(_ registeredDevices: [RegisteredDevice]) {
        guard let deviceId = syncService.account?.deviceId else { return }
        self.devices = registeredDevices.map {
            deviceId == $0.id ? SyncDevice(kind: .current, name: $0.name, id: $0.id) : SyncDevice($0)
        }.sorted(by: { item, _ in
            item.isCurrent
        })
        NotificationCenter.default.post(name: .syncDevicesUpdate, object: self, userInfo: [AttributedMetricNotificationParameter.syncCount.rawValue: registeredDevices.count])
    }

    private func recoverDevice(recoveryCode: String, fromRecoveryScreen: Bool, codeSource: SyncCodeSource) {
        captureStartingSyncAccount()
        Task {
            await connectionController.syncCodeEntered(code: recoveryCode, canScanLegacyURLBarcodes: featureFlagger.isFeatureOn(.canScanUrlBasedSyncSetupBarcodes), codeSource: codeSource)
        }
    }

    private func completeHostFlow(shouldWaitForDevicesToChange: Bool) {
        let successDialog = successDialogForCurrentAccount()
        let complete: (SyncDialogController) -> Void = { controller in
            controller.completeAfterPreparingToSyncAnimation(successDialog)
        }

        if shouldWaitForDevicesToChange {
            waitForDevicesToChange(then: complete)
        } else {
            complete(self)
        }
    }

    private func captureStartingSyncAccount() {
        switch syncService.authState {
        case .active, .addingNewDevice:
            startingSyncAccountUserId = syncService.account?.userId
        case .initializing, .inactive:
            startingSyncAccountUserId = nil
        }
    }

    private func successDialogForCurrentAccount(isRecovery: Bool = false) -> ManagementDialogKind {
        guard !isRecovery,
              let startingSyncAccountUserId,
              startingSyncAccountUserId == syncService.account?.userId else {
            return .saveRecoveryCode(recoveryCode ?? "")
        }
        return .pairingSuccess
    }

    private func completeAfterPreparingToSyncAnimation(_ successDialog: ManagementDialogKind) {
        guard managementDialogModel.isPreparingToSyncAnimationPaused else {
            presentDialog(for: successDialog)
            return
        }

        pendingSyncSuccessDialog = successDialog
        presentDialog(for: .prepareToSync)
        managementDialogModel.isPreparingToSyncAnimationPaused = false
    }

    private func startPollingForRecoveryKey(isRecovery: Bool) {
        cancelHostDeviceWait()
        pairingV2PeerKind = nil
        captureStartingSyncAccount()
        let attemptID = syncSetupAttemptID
        Task { @MainActor in
            defer { managementDialogModel.isConnectingAnotherDevice = false }
            do {
                let pairingInfo = try await connectionController.startConnectMode()
                let codeForDisplayOrPasting = pairingInfo.base64Code
                let stringForQR = featureFlagger.isFeatureOn(.syncSetupBarcodeIsUrlBased) ? pairingInfo.url.absoluteString : pairingInfo.base64Code
                self.codeForDisplayOrPasting = codeForDisplayOrPasting
                self.stringForQR = stringForQR
                self.displayedCodeSetupSource = .connect
                if isRecovery {
                    self.presentDialog(for: .enterRecoveryCode(stringForQRCode: stringForQR))
                } else {
                    self.presentDialog(for: .syncWithAnotherDevice(codeForDisplayOrPasting: codeForDisplayOrPasting, stringForQRCode: stringForQR))
                }
                PixelKit.fire(SyncSetupPixelKitEvent.syncSetupBarcodeScreenShown(.connect, flowVersion: syncSetupFlowVersion))
            } catch {
                endSyncSetupAttempt(attemptID, afterCodePreparationError: error)
                sendPairingV2PresenterStartFailurePixelIfNeeded(error, setupSource: .connect)
                if syncService.account == nil {
                    if isRecovery {
                        managementDialogModel.syncErrorMessage = SyncErrorMessage(
                            type: .unableToSyncToServer,
                            description: error.localizedDescription
                        )
                    } else {
                        managementDialogModel.syncErrorMessage = SyncErrorMessage(
                            type: .unableToSyncToOtherDevice,
                            description: error.localizedDescription
                        )
                    }
                    PixelKit.fire(DebugEvent(GeneralPixel.syncLoginError(error: error)))
                }
            }
        }
    }

    @discardableResult
    private func switchAccounts(recoveryKey: SyncCode.RecoveryKey) async -> Bool {
        syncSetupAttempt?.recordAccountSwitch()
        syncSetupAttempt?.recordStep(.preparingSync)
        defer {
            PixelKit.fire(SyncSwitchAccountPixelKitEvent.syncUserSwitchedAccount)
        }

        do {
            try await syncService.disconnect()
        } catch {
            PixelKit.fire(SyncSwitchAccountPixelKitEvent.syncUserSwitchedLogoutError)
        }

        do {
            let device = Self.deviceInfo()
            let registeredDevices = try await syncService.login(recoveryKey, deviceName: device.name, deviceType: device.type)
            mapDevices(registeredDevices)
        } catch {
            syncSetupAttempt?.end(with: SyncConnectionError(loginError: error), underlyingError: error)
            PixelKit.fire(SyncSwitchAccountPixelKitEvent.syncUserSwitchedLoginError)
            return false
        }
        return true
    }

    private func fireCodeCopiedPixel(code: String, sourceHint: SyncSetupSource?) {
        if let url = URL(string: code), PairingInfo.isPairingV2URL(url) {
            PixelKit.fire(SyncSetupPixelKitEvent.syncSetupBarcodeCodeCopied(sourceHint ?? .exchange, flowVersion: syncSetupFlowVersion))
            return
        }

        guard let syncCode = try? SyncCode.decodeBase64String(code) else { return }
        if syncCode.exchangeKey != nil {
            PixelKit.fire(SyncSetupPixelKitEvent.syncSetupBarcodeCodeCopied(.exchange, flowVersion: syncSetupFlowVersion))
        } else if syncCode.connect != nil {
            PixelKit.fire(SyncSetupPixelKitEvent.syncSetupBarcodeCodeCopied(.connect, flowVersion: syncSetupFlowVersion))
        }
    }

    private func waitForDevicesToChange(then action: @escaping (SyncDialogController) -> Void) {
        let localDeviceID = syncService.account?.deviceId
        let knownDeviceIDs = Set(devices.map(\.id))
        cancelHostDeviceWait()

        // Pairing can start outside Settings (e.g. the More menu), where no device-list refresh timer is running.
        // Refresh while waiting so completion does not depend on Settings being open.
        hostDeviceRefreshCancellable = Timer.publish(every: 3, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refreshDevices()
            }
        hostDeviceWaitCancellable = $devices.removeDuplicates()
            .filter { devices in
                devices.contains { $0.id != localDeviceID && !knownDeviceIDs.contains($0.id) }
            }
            .prefix(1)
            .sink { [weak self] _ in
                guard let self else { return }
                self.cancelHostDeviceWait()
                Task { @MainActor in
                    guard self.syncService.account?.deviceId == localDeviceID else { return }
                    action(self)
                }
            }
    }

    private func cancelHostDeviceWait() {
        hostDeviceWaitCancellable?.cancel()
        hostDeviceWaitCancellable = nil
        hostDeviceRefreshCancellable?.cancel()
        hostDeviceRefreshCancellable = nil
    }

    private func startExchangeOrRecovery() {
        guard featureFlagger.isFeatureOn(.exchangeKeysToSyncWithAnotherDevice) else {
            startLegacyRecoveryFlow()
            return
        }
        startPollingForPublicKey()
    }

    private func startLegacyRecoveryFlow() {
        cancelHostDeviceWait()
        captureStartingSyncAccount()
        let recoveryCode = recoveryCode ?? "" // Only called if Sync enabled therefore will never be blank
        codeForDisplayOrPasting = recoveryCode
        stringForQR = recoveryCode
        displayedCodeSetupSource = .exchange
        Task {
            defer { managementDialogModel.isConnectingAnotherDevice = false }
            presentDialog(for: .syncWithAnotherDevice(codeForDisplayOrPasting: recoveryCode, stringForQRCode: recoveryCode))
        }
    }

    private func startPollingForPublicKey() {
        cancelHostDeviceWait()
        pairingV2PeerKind = nil
        captureStartingSyncAccount()
        let attemptID = syncSetupAttemptID
        Task { @MainActor in
            defer { managementDialogModel.isConnectingAnotherDevice = false }
            do {
                let pairingInfo = try await connectionController.startExchangeMode()
                let codeForDisplayOrPasting = pairingInfo.base64Code
                let stringForQR = featureFlagger.isFeatureOn(.syncSetupBarcodeIsUrlBased) ? pairingInfo.url.absoluteString : pairingInfo.base64Code
                self.codeForDisplayOrPasting = codeForDisplayOrPasting
                self.stringForQR = stringForQR
                self.displayedCodeSetupSource = .exchange
                self.presentDialog(for: .syncWithAnotherDevice(codeForDisplayOrPasting: codeForDisplayOrPasting, stringForQRCode: stringForQR))
                PixelKit.fire(SyncSetupPixelKitEvent.syncSetupBarcodeScreenShown(.exchange, flowVersion: syncSetupFlowVersion))
            } catch {
                endSyncSetupAttempt(attemptID, afterCodePreparationError: error)
                sendPairingV2PresenterStartFailurePixelIfNeeded(error, setupSource: .exchange)
                managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToOtherDevice, description: error.localizedDescription)
                PixelKit.fire(DebugEvent(GeneralPixel.syncLoginError(error: error)))
            }
        }
    }

    private func checkAuthenticated(setupSource: SyncSetupAuthenticationPixelKitEvent.Source? = nil,
                                    presentDialogOnCancel: Bool = false,
                                    continueAfterPromptRetry: (@MainActor () -> Void)? = nil) async -> Bool {
        let isPromptNeeded = userAuthenticator.isAuthenticationPromptNeeded(reason: .syncSettings)
        let attemptID = setupSource == nil ? nil : syncSetupAttemptID
        if attemptID != nil, isPromptNeeded, userAuthenticator.canAuthenticate() {
            syncSetupAttempt?.recordDeviceAuthShown()
        }
        let authenticationResult = await userAuthenticator.authenticateUser(reason: .syncSettings)
        let syncSetupAttempt = attemptID == syncSetupAttemptID ? self.syncSetupAttempt : nil
        if let setupSource, isPromptNeeded {
            pixelFiring?.fire(SyncSetupAuthenticationPixelKitEvent.result(.init(authenticationResult), source: setupSource))
        }
        guard authenticationResult.authenticated else {
            if authenticationResult == .noAuthAvailable {
                syncSetupAttempt?.end(.deviceAuthUnavailable)
                presentDialog(for: .empty)
                managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToAuthenticateOnDevice)
                coordinationDelegate?.didEndFlow()
            } else if presentDialogOnCancel, let presentationCount = incrementAuthenticationCancelledPromptCountIfWithinLimit() {
                authenticationCancelledPromptContinuation = presentationCount == 1 ? continueAfterPromptRetry : nil
                managementDialogModel.authenticationCancelledPromptOffersRetry = authenticationCancelledPromptContinuation != nil
                presentDialog(for: .syncAuthenticationCancelled)
                pixelFiring?.fire(SyncSettingsPixelKitEvent.authenticationCancelledPromptShown)
            } else {
                syncSetupAttempt?.end(.deviceAuthCancelled)
                managementDialogModel.currentDialog = nil
                isFlowAuthenticationDeferred = false
                isReturningToAnotherDevicePrompt = false
                coordinationDelegate?.didEndFlow()
            }
            return false
        }
        syncSetupAttempt?.recordDeviceAuthPassed(withinGracePeriod: !isPromptNeeded)
        return true
    }

    private func authenticateDeferredFlowIfNeeded(setupSource: SyncSetupAuthenticationPixelKitEvent.Source,
                                                  continueAfterPromptRetry: @escaping @MainActor () -> Void) async -> Bool {
        guard isFlowAuthenticationDeferred else { return true }
        managementDialogModel.isAuthenticating = true
        defer { managementDialogModel.isAuthenticating = false }
        let isAuthenticated = await checkAuthenticated(setupSource: setupSource, presentDialogOnCancel: true, continueAfterPromptRetry: { [weak self] in
            self?.isFlowAuthenticationDeferred = false
            continueAfterPromptRetry()
        })
        if isAuthenticated {
            isFlowAuthenticationDeferred = false
        }
        return isAuthenticated
    }

    private func incrementAuthenticationCancelledPromptCountIfWithinLimit() -> Int? {
        let count = keyValueStore.object(forKey: Constants.authenticationCancelledPromptCountKey) as? Int ?? 0
        guard count < Constants.authenticationCancelledPromptMaxPresentationCount else {
            return nil
        }
        let presentationCount = count + 1
        keyValueStore.set(presentationCount, forKey: Constants.authenticationCancelledPromptCountKey)
        return presentationCount
    }
}

extension SyncDialogController: ManagementDialogModelDelegate {
    func turnOffSync() {
        Task { @MainActor in
            do {
                try await syncService.disconnect()
                PixelKit.fire(SyncFeatureUsagePixels.syncDisabled)
                syncPausedStateManager.syncDidTurnOff()
                diagnosisHelper.didManuallyDisableSync()
                managementDialogModel.endFlow()
            } catch {
                managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToTurnSyncOff, description: error.localizedDescription)
                PixelKit.fire(DebugEvent(GeneralPixel.syncLogoutError(error: error)))
            }
        }
    }

    func deleteAccount() {
        Task { @MainActor in
            do {
                let connectedDevices = devices.count
                try await syncService.deleteAccount()
                PixelKit.fire(SyncFeatureUsagePixels.syncDisabledAndDeleted(connectedDevices: connectedDevices))
                syncPausedStateManager.syncDidTurnOff()
                diagnosisHelper.didManuallyDisableSync()
                managementDialogModel.endFlow()
            } catch {
                managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToDeleteData, description: error.localizedDescription)
                PixelKit.fire(DebugEvent(GeneralPixel.syncDeleteAccountError(error: error)))
            }
        }
    }

    func turnOffSyncRemoveDeviceSelected() {
        pixelFiring?.fire(SyncTurnOffPixelKitEvent.optionSelected(.thisDevice))
    }

    func turnOffSyncDeleteServerDataSelected() {
        pixelFiring?.fire(SyncTurnOffPixelKitEvent.optionSelected(.allDevicesAndServerData))
    }

    func turnOffSyncDeleteServerDataConfirmed() {
        pixelFiring?.fire(SyncTurnOffPixelKitEvent.deleteServerDataConfirmationConfirmed)
        deleteAccount()
    }

    func turnOffSyncDeleteServerDataCancelled() {
        pixelFiring?.fire(SyncTurnOffPixelKitEvent.deleteServerDataConfirmationDismissed)
    }

    func updateDeviceName(_ name: String) {
        Task { @MainActor in
            self.devices = []
            syncService.scheduler.cancelSyncAndSuspendSyncQueue()
            do {
                let devices = try await syncService.updateDeviceName(name)
                mapDevices(devices)
                pixelFiring?.fire(SyncSettingsPixelKitEvent.thisDeviceDetailsNameUpdated)
                managementDialogModel.endFlow()
            } catch {
                if case SyncError.unauthenticatedWhileLoggedIn = error {
                    diagnosisHelper.didManuallyDisableSync()
                }
                managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToUpdateDeviceName, description: error.localizedDescription)
                PixelKit.fire(DebugEvent(GeneralPixel.syncUpdateDeviceError(error: error)))
            }
            syncService.scheduler.resumeSyncQueue()
        }
    }

    func presentRemoveDeviceConfirmation(_ device: SyncDevice) {
        pixelFiring?.fire(device.isCurrent
                          ? SyncSettingsPixelKitEvent.thisDeviceDetailsTurnOffSyncTapped
                          : SyncSettingsPixelKitEvent.otherDeviceDetailsRemoveDeviceTapped)
        presentDialog(for: .removeDevice(device))
    }

    func removeDeviceConfirmed(_ device: SyncDevice) {
        if device.isCurrent {
            turnOffSync()
        } else {
            removeDevice(device) { [weak self] in
                self?.pixelFiring?.fire(SyncSettingsPixelKitEvent.otherDeviceDetailsRemoveDeviceConfirmed)
            }
        }
    }

    func removeDevice(_ device: SyncDevice) {
        removeDevice(device, onRemoved: {})
    }

    private func removeDevice(_ device: SyncDevice, onRemoved: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            do {
                try await syncService.disconnect(deviceId: device.id)
                onRemoved()
                refreshDevices()
                managementDialogModel.endFlow()
            } catch {
                managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToRemoveDevice, description: error.localizedDescription)
                PixelKit.fire(DebugEvent(GeneralPixel.syncRemoveDeviceError(error: error)))
            }
        }
    }

    func refreshDevices() {
        guard !isScreenLocked else {
            Logger.sync.debug("Screen is locked, skipping devices refresh")
            return
        }
        guard syncService.account != nil else {
            devices = []
            return
        }
        Task { @MainActor in
            do {
                let registeredDevices = try await syncService.fetchDevices()
                mapDevices(registeredDevices)
            } catch {
                if case SyncError.unauthenticatedWhileLoggedIn = error {
                    diagnosisHelper.didManuallyDisableSync()
                }
                PixelKit.fire(DebugEvent(GeneralPixel.syncRefreshDevicesError(error: error), error: error))
                Logger.sync.debug("Failed to refresh devices: \(error)")
            }
        }
    }

    func recoveryCodePasted(_ code: String, fromRecoveryScreen: Bool) {
        recoverDevice(recoveryCode: code, fromRecoveryScreen: fromRecoveryScreen, codeSource: .pastedCode)
    }

    func saveRecoveryPDF(requiresAuthentication: Bool) {
        guard let recoveryCode = syncService.recoveryCode else {
            assertionFailure()
            return
        }

        Task { @MainActor in
            if requiresAuthentication, await checkAuthenticated() == false {
                return
            }

            let data = RecoveryPDFGenerator()
                .generate(recoveryCode)

            let panel = NSSavePanel.savePanelWithFileTypeChooser(fileTypes: [.pdf], suggestedFilename: "Sync Data Recovery - DuckDuckGo.pdf")
            let response = await panel.begin()

            guard response == .OK,
                  let location = panel.url else { return }

            do {
                try Progress.withPublishedProgress(url: location) {
                    try data.write(to: location)
                }
            } catch {
                managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableCreateRecoveryPDF, description: error.localizedDescription)
                PixelKit.fire(DebugEvent(GeneralPixel.syncCannotCreateRecoveryPDF))
            }
        }
    }

    func syncAnotherDevicePromptDidAppear() {
        guard !isReturningToAnotherDevicePrompt else {
            isReturningToAnotherDevicePrompt = false
            return
        }
        pixelFiring?.fire(SyncSettingsPixelKitEvent.anotherDevicePromptShown)
    }

    func syncSuccessViewDidAppear() {
        pixelFiring?.fire(SyncSettingsPixelKitEvent.successScreenShown)
    }

    func syncSuccessCopyCodePressed(_ code: String) {
        pixelFiring?.fire(SyncSettingsPixelKitEvent.successScreenCopyCodeTapped)
        copyCode(code)
    }

    func syncSuccessSaveRecoveryPDFPressed() {
        pixelFiring?.fire(SyncSettingsPixelKitEvent.successScreenDownloadRecoveryPDFTapped)
        saveRecoveryPDF(requiresAuthentication: false)
    }

    func syncSuccessDonePressed() {
        pixelFiring?.fire(SyncSettingsPixelKitEvent.successScreenDoneTapped)
        managementDialogModel.endFlow()
    }

    func syncThisDeviceOnlyFromPrompt() async {
        guard !managementDialogModel.isBusy else { return }
        pixelFiring?.fire(SyncSettingsPixelKitEvent.anotherDevicePromptOptionTapped(option: .thisDeviceOnly))
        syncSetupAttempt?.switchMode(to: .singleDevice)
        guard await authenticateDeferredFlowIfNeeded(setupSource: .thisDevice, continueAfterPromptRetry: { [weak self] in
            guard let self else { return }
            managementDialogModel.isConnectingThisDeviceOnly = true
            returnToAnotherDevicePrompt()
            Task { await self.createAccountForThisDeviceOnly() }
        }) else {
            return
        }
        await createAccountForThisDeviceOnly()
    }

    @discardableResult
    private func createAccountForThisDeviceOnly() async -> Bool {
        managementDialogModel.isConnectingThisDeviceOnly = true
        defer { managementDialogModel.isConnectingThisDeviceOnly = false }
        do {
            let device = Self.deviceInfo()
            syncSetupAttempt?.recordStep(.preparingSync)
            try await syncService.createAccount(deviceName: device.name, deviceType: device.type)
            syncSetupAttempt?.recordStep(.accountCreated)
            let additionalParameters = syncPromoSource.map { ["source": $0] } ?? [:]
            pixelFiring?.fire(GeneralPixel.syncSignupDirect, options: .parameters(additionalParameters))
            presentDialog(for: .saveRecoveryCode(recoveryCode ?? ""))
            return true
        } catch {
            if (error as? SyncError) == .accountAlreadyExists {
                syncSetupAttempt?.end(.alreadySignedIn, underlyingError: error)
            } else {
                syncSetupAttempt?.end(with: .accountCreationFailed, underlyingError: error)
            }
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToServer, description: error.localizedDescription)
            pixelFiring?.fire(DebugEvent(GeneralPixel.syncSignupError(error: error)))
            return false
        }
    }

    func syncWithAnotherDeviceFromPrompt() async {
        guard !managementDialogModel.isBusy else { return }
        pixelFiring?.fire(SyncSettingsPixelKitEvent.anotherDevicePromptOptionTapped(option: .syncAnotherDevice))
        syncSetupAttempt?.switchMode(to: .multiDevice)
        guard await authenticateDeferredFlowIfNeeded(setupSource: .settingsNotSynced, continueAfterPromptRetry: { [weak self] in
            guard let self else { return }
            managementDialogModel.isConnectingAnotherDevice = true
            returnToAnotherDevicePrompt()
            startSyncWithAnotherDeviceFromPrompt()
        }) else {
            return
        }
        startSyncWithAnotherDeviceFromPrompt()
    }

    private func returnToAnotherDevicePrompt() {
        isReturningToAnotherDevicePrompt = true
        presentDialog(for: .syncAnotherDevicePrompt)
    }

    private func startSyncWithAnotherDeviceFromPrompt() {
        managementDialogModel.isConnectingAnotherDevice = true
        continueSyncWithAnotherDevice()
    }

    func enterRecoveryCodePressed() async {
        guard !managementDialogModel.isAuthenticating else { return }
        pixelFiring?.fire(SyncSettingsPixelKitEvent.recoveryConfirmedTapped)
        guard await authenticateDeferredFlowIfNeeded(setupSource: .recover, continueAfterPromptRetry: { [weak self] in
            self?.startPollingForRecoveryKey(isRecovery: true)
        }) else {
            return
        }
        startPollingForRecoveryKey(isRecovery: true)
    }

    func copyCode(_ code: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(code, forType: .string)
        fireCodeCopiedPixel(code: code, sourceHint: displayedCodeSetupSource)
    }

    func openSystemPasswordSettings() {
        NSWorkspace.shared.open(URL.touchIDAndPassword)
    }

    func userConfirmedSwitchAccounts(recoveryCode: String) {
        PixelKit.fire(SyncSwitchAccountPixelKitEvent.syncUserAcceptedSwitchingAccount)
        syncSetupAttempt?.recordStep(.syncConfirmation)
        guard let syncCode = try? SyncCode.decodeBase64String(recoveryCode),
              let recoveryKey = try? syncCode.recovery?.defaultCredentialRecoveryKey() else {
            return
        }
        Task {
            if await switchAccounts(recoveryKey: recoveryKey) {
                syncSetupAttempt?.end(SyncSetupWideEventData.Outcome(status: .success))
            }
            managementDialogModel.endFlow()
        }
    }

    func userPressedCancel(from dialog: ManagementDialogKind) {
        switch dialog {
        case .syncWithAnotherDevice, .enterRecoveryCode:
            if let pixel = setupEndedAbandonedPixel(cancelling: dialog) {
                fireSetupOutcomePixel(pixel)
            }
        case .syncThisDeviceFallback:
            syncSetupAttempt?.end(.userClosedSyncThisDeviceFallback)
            pixelFiring?.fire(SyncSettingsPixelKitEvent.syncThisDeviceFallbackCancelTapped)
        default:
            break
        }
    }

    private func setupEndedAbandonedPixel(cancelling dialog: ManagementDialogKind) -> SyncSetupPixelKitEvent? {
        switch dialog {
        case .syncWithAnotherDevice(_, let stringForQRCode), .enterRecoveryCode(let stringForQRCode):
            guard let source = syncSetupSource(for: stringForQRCode, dialog: dialog, sourceHint: displayedCodeSetupSource) else {
                return nil
            }
            return .syncSetupEndedAbandoned(source, flowVersion: syncSetupFlowVersion, reason: SyncSetupPixelKitEvent.ParameterValue.scanningCancelled)
        default:
            return nil
        }
    }

    func shouldEndFlow(from dialog: ManagementDialogKind) async -> Bool {
        guard case .syncWithAnotherDevice = dialog else {
            return true
        }

        guard await confirmCloseSetup() else {
            return false
        }
        guard syncService.account == nil else {
            return true
        }
        await showSyncThisDeviceFallback(afterCancelling: dialog)
        return false
    }

    private func showSyncThisDeviceFallback(afterCancelling dialog: ManagementDialogKind) async {
        pendingFallbackAbandonedPixel = setupEndedAbandonedPixel(cancelling: dialog)
        cancelHostDeviceWait()
        await connectionController.cancel()
        presentDialog(for: .syncThisDeviceFallback)
        pixelFiring?.fire(SyncSettingsPixelKitEvent.syncThisDeviceFallbackShown)
    }

    func syncThisDeviceFromFallback() async {
        guard !managementDialogModel.isBusy else { return }
        pixelFiring?.fire(SyncSettingsPixelKitEvent.syncThisDeviceFallbackSyncTapped)
        syncSetupAttempt?.switchMode(to: .singleDevice)
        guard await createAccountForThisDeviceOnly() else { return }
        pendingFallbackAbandonedPixel = nil
        fireSetupOutcomePixel(.syncSetupEndedSuccessfulFromFallback(flowVersion: syncSetupFlowVersion))
    }

    func switchAccountsCancelled() {
        syncSetupAttempt?.end(.accountSwitchDeclined)
        PixelKit.fire(SyncSwitchAccountPixelKitEvent.syncUserCancelledSwitchingAccount)
    }

    func enterCodeViewDidAppear() {
        syncSetupAttempt?.closeCodeScreen()
        PixelKit.fire(SyncSetupPixelKitEvent.syncSetupManualCodeEntryScreenShown(flowVersion: syncSetupFlowVersion))
    }

    func authenticationCancelledPromptClosePressed() async {
        let continuation = authenticationCancelledPromptContinuation
        authenticationCancelledPromptContinuation = nil
        managementDialogModel.currentDialog = nil
        guard let continuation else {
            syncSetupAttempt?.end(.deviceAuthCancelled)
            pixelFiring?.fire(SyncSettingsPixelKitEvent.authenticationCancelledPromptDismissed)
            managementDialogModel.endFlow()
            return
        }
        pixelFiring?.fire(SyncSettingsPixelKitEvent.authenticationCancelledPromptRetryTapped)
        syncSetupAttempt?.recordDeviceAuthShown()
        guard await userAuthenticator.authenticateUser(reason: .syncSettings).authenticated else {
            syncSetupAttempt?.end(.deviceAuthCancelled)
            pixelFiring?.fire(SyncSettingsPixelKitEvent.authenticationCancelledPromptRetryFailed)
            managementDialogModel.endFlow()
            return
        }
        syncSetupAttempt?.recordDeviceAuthPassed(withinGracePeriod: false)
        pixelFiring?.fire(SyncSettingsPixelKitEvent.authenticationCancelledPromptRetrySucceeded)
        continuation()
    }

    func didEndFlow() {
        syncSetupAttempt?.end(.userClosed)
        syncSetupAttemptID = nil
        if let pendingFallbackAbandonedPixel {
            fireSetupOutcomePixel(pendingFallbackAbandonedPixel)
            self.pendingFallbackAbandonedPixel = nil
        }
        cancelHostDeviceWait()
        isFlowAuthenticationDeferred = false
        isReturningToAnotherDevicePrompt = false
        pendingSyncSuccessDialog = nil
        managementDialogModel.isPreparingToSyncAnimationPaused = false
        let controller = self.connectionController
        let delegate = self.coordinationDelegate

        Task {
            await controller.cancel()
            delegate?.didEndFlow()
        }
    }

    func preparingToSyncAnimationDidFinish() {
        guard let successDialog = pendingSyncSuccessDialog else { return }
        pendingSyncSuccessDialog = nil
        presentDialog(for: successDialog)
    }
}

extension SyncDialogController: SyncSettingsViewHandling {
    var devicesPublisher: AnyPublisher<[SyncDevice], Never> {
        $devices.eraseToAnyPublisher()
    }

    @MainActor
    func presentDeviceDetails(_ device: SyncDevice) async {
        guard await checkAuthenticated() else {
            return
        }
        pixelFiring?.fire(device.isCurrent
                          ? SyncSettingsPixelKitEvent.thisDeviceDetailsScreenShown
                          : SyncSettingsPixelKitEvent.otherDeviceDetailsScreenShown)
        presentDialog(for: .deviceDetails(device))
    }

    @MainActor
    func syncWithAnotherDevicePressed(source: SyncDeviceButtonTouchpoint?) async {
        await syncWithAnotherDevicePressed(source: source, entryPoint: nil)
    }

    @MainActor
    func syncWithAnotherDevicePressed(source: SyncDeviceButtonTouchpoint?, entryPoint: SyncSetupEntryPoint?) async {
        if let source { // Must be if let so as not to override any existing source with nil
            syncPromoSource = source.rawValue
            syncSetupEntryPoint = entryPoint ?? SyncSetupEntryPoint(source)
        }

        startSyncSetupAttempt(setupMode: .multiDevice)
        isFlowAuthenticationDeferred = false
        guard await checkAuthenticated(setupSource: syncService.account == nil ? .settingsNotSynced : .settingsSynced,
                                       presentDialogOnCancel: true,
                                       continueAfterPromptRetry: { [weak self] in self?.continueSyncWithAnotherDevice() }) else {
            return
        }
        continueSyncWithAnotherDevice()
    }

    @MainActor
    func syncSetupPressed(source: SyncDeviceButtonTouchpoint) async {
        guard syncService.account == nil else {
            await syncWithAnotherDevicePressed(source: source)
            return
        }
        syncPromoSource = source.rawValue
        isFlowAuthenticationDeferred = true
        presentDialog(for: .syncAnotherDevicePrompt)
    }

    @MainActor
    private func continueSyncWithAnotherDevice() {
        if syncService.account != nil {
            startExchangeOrRecovery()
        } else {
            startPollingForRecoveryKey(isRecovery: false)
        }
    }

    @MainActor
    func syncWithServerPressed() async {
        pixelFiring?.fire(SyncSettingsPixelKitEvent.backUpThisDeviceTapped)
        startSyncSetupAttempt(setupMode: .singleDevice)
        isFlowAuthenticationDeferred = true
        presentDialog(for: .syncAnotherDevicePrompt)
    }

    @MainActor
    func recoverDataPressed() async {
        pixelFiring?.fire(SyncSettingsPixelKitEvent.recoverSyncedDataTapped)
        startSyncSetupAttempt(setupMode: .recovery)
        isFlowAuthenticationDeferred = true
        presentDialog(for: .recoverSyncedData)
    }
}

// MARK: - SyncConnectionControllerDelegate
@MainActor
extension SyncDialogController: SyncConnectionControllerDelegate {

    func controllerWillBeginTransmittingRecoveryKey() async {
        cancelHostDeviceWait()
        if let currentDialog = managementDialogModel.currentDialog {
            if case .prepareToSync = currentDialog { return }
            if case .waitForOtherDevice = currentDialog { return }
        }
        presentDialog(for: .prepareToSync)
    }

    func controllerDidUpdatePairingV2JoinStatus(_ status: PairingV2JoinStatus) {
        guard let currentDialog = managementDialogModel.currentDialog else {
            return
        }

        switch (currentDialog, status) {
        case (.waitForOtherDevice, .waiting):
            presentDialog(for: .prepareToSync)
        case (.prepareToSync, .unknown):
            presentDialog(for: .waitForOtherDevice)
        default:
            break
        }
    }

    func controllerDidSendPairingV2JoinReport(_ report: PairingV2JoinReport) {
        pixelFiring?.fire(SyncJoinReportPixel(report: report), frequency: .dailyAndCount)
    }

    func controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: Bool) {
        fireSetupOutcomePixel(.syncSetupEndedSuccessful(.exchange,
                                                        flowVersion: syncSetupFlowVersion,
                                                        peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                        myRole: SyncSetupPixelKitEvent.ParameterValue.host))
        pairingV2PeerKind = nil

        completeHostFlow(shouldWaitForDevicesToChange: shouldWaitForDevicesToChange)
    }

    func controllerDidReceiveRecoveryKey() {
        presentDialog(for: .prepareToSync)
    }

    func controllerDidRecognizeCode(setupSource: SyncSetupSource, codeSource: SyncCodeSource, codeVersion: SyncSetupCodeVersion) async {
        sendCodeRecognisedPixel(setupSource: setupSource, codeSource: codeSource, codeVersion: codeVersion)
        managementDialogModel.isPreparingToSyncAnimationPaused = setupSource == .exchange && codeVersion == .v2
        presentDialog(for: .prepareToSync)
    }

    func controllerShouldAllowPairingV2PeerToJoin(peerName: String?, peerKind: PairingV2DeviceKind) async -> Bool {
        await confirmPairingV2Peer(peerName: peerName, peerKind: peerKind, setupRole: .sharer)
    }

    func controllerShouldJoinPairingV2Peer(peerName: String?, peerKind: PairingV2DeviceKind) async -> Bool {
        // codeSource is unused for the abandonment pixel; only the source/role matter.
        await confirmPairingV2Peer(peerName: peerName, peerKind: peerKind, setupRole: .receiver(.exchange, .qrCode))
    }

    func controllerDismissPairingV2Confirmation() async {
        guard let pairingV2ConfirmationRequest else {
            return
        }
        pairingV2ConfirmationWasDismissedByController = true
        pairingV2ConfirmationRequest.dismiss()
        self.pairingV2ConfirmationRequest = nil
    }

    private func confirmPairingV2Peer(peerName: String?, peerKind: PairingV2DeviceKind, setupRole: SyncSetupRole) async -> Bool {
        guard !Task.isCancelled else {
            return false
        }
        let peerName = pairingV2DisplayName(for: peerName)
        let message = UserText.syncPairingV2ConfirmationMessage(peerName, isThirdPartyPeer: peerKind == .thirdParty)
        managementDialogModel.isPreparingToSyncAnimationPaused = true
        let isConfirmed: Bool
        if let confirmPairingV2Setup {
            isConfirmed = await confirmPairingV2Setup(message)
        } else {
            isConfirmed = await showPairingV2Confirmation(message: message)
        }
        let wasDismissedByController = pairingV2ConfirmationWasDismissedByController
        pairingV2ConfirmationWasDismissedByController = false
        guard !Task.isCancelled else {
            return false
        }
        if !isConfirmed, !wasDismissedByController {
            syncSetupAttempt?.end(.syncConfirmationDenied)
            sendSetupEndedAbandonedPixel(setupRole: setupRole, reason: SyncSetupPixelKitEvent.ParameterValue.syncConfirmationDenied)
            managementDialogModel.endFlow()
        } else if isConfirmed {
            pairingV2PeerKind = peerKind
            presentDialog(for: .prepareToSync)
        }
        return isConfirmed
    }

    private func pairingV2DisplayName(for peerName: String?) -> String {
        guard let peerName = peerName?.trimmingCharacters(in: .whitespacesAndNewlines), !peerName.isEmpty else {
            return UserText.syncPairingV2UnknownPeerName
        }
        return peerName
    }

    func controllerDidCreateSyncAccount(shouldShowSyncEnabled: Bool) {
        let additionalParameters = syncPromoSource.map { ["source": $0] } ?? [:]
        pixelFiring?.fire(GeneralPixel.syncSignupConnect, options: .parameters(additionalParameters))
    }

    func controllerDidCompleteAccountConnection(shouldShowSyncEnabled: Bool, setupSource: SyncSetupSource, codeSource: SyncCodeSource) {
        sendSetupEndedSuccessfullyPixel(setupSource: setupSource, codeSource: codeSource)

        completeHostFlow(shouldWaitForDevicesToChange: false)
    }

    func controllerDidCompleteLogin(registeredDevices: [RegisteredDevice], isRecovery: Bool, setupRole: SyncSetupRole) {
        self.codeForDisplayOrPasting = self.recoveryCode
        self.stringForQR = self.recoveryCode
        mapDevices(registeredDevices)
        pixelFiring?.fire(GeneralPixel.syncLogin, options: .parameters(syncPromoSource.map { ["source": $0] } ?? [:]))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let successDialog = self.successDialogForCurrentAccount(isRecovery: isRecovery)
            self.completeAfterPreparingToSyncAnimation(successDialog)
        }
        guard case .receiver(let syncSetupSource, let syncCodeSource) = setupRole else {
            fireSetupOutcomePixel(.syncSetupEndedSuccessful(.connect,
                                                            flowVersion: syncSetupFlowVersion,
                                                            peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                            myRole: SyncSetupPixelKitEvent.ParameterValue.joiner))
            pairingV2PeerKind = nil
            return
        }
        sendSetupEndedSuccessfullyPixel(setupSource: syncSetupSource, codeSource: syncCodeSource)
    }

    func controllerDidCompletePairingWithAlreadyConnectedAccount(setupRole: SyncSetupRole) {
        syncSetupAttempt?.end(.alreadyPaired)
        managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .alreadyPairedWithAccount)
        sendSetupEndedFailedPixel(setupRole: setupRole, reason: SyncSetupPixelKitEvent.ParameterValue.alreadyPaired)
    }

    @discardableResult
    func controllerDidFindTwoAccountsDuringRecovery(_ recoveryKey: SyncCode.RecoveryKey,
                                                    setupRole _: SyncSetupRole,
                                                    shouldPromptBeforeSwitchingAccounts: Bool,
                                                    shouldDeferEndingFlow: Bool = false) async -> Bool {
        await handleAccountAlreadyExists(recoveryKey,
                                         shouldPromptBeforeSwitchingAccounts: shouldPromptBeforeSwitchingAccounts,
                                         shouldDeferEndingFlow: shouldDeferEndingFlow)
    }

    func controllerDidFinishReportingAccountSwitch(didSucceed: Bool) {
        if didSucceed {
            completeAfterPreparingToSyncAnimation(.saveRecoveryCode(recoveryCode ?? ""))
        } else if managementDialogModel.syncErrorMessage == nil {
            managementDialogModel.endFlow()
        }
    }

    func controllerDidError(_ error: SyncConnectionError, underlyingError: (any Error)?, setupRole: SyncSetupRole) async {
        syncSetupAttempt?.end(with: error, underlyingError: underlyingError)
        switch error {
        case .unableToRecognizeCode, .unreadablePairingMessage:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToRecognizeCode)
            sendCodeParsingFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
        case .updateRequired:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .updateRequired)
            sendCodeParsingFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
        case .unsupportedThirdPartyRecoveryCode:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unsupportedThirdPartyRecoveryCode)
            sendCodeParsingFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
        case .thirdPartyAccountAlreadyUpgraded:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .thirdPartyAccountAlreadyUpgraded)
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
        case .syncCancelledFromOtherDevice:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .syncCancelledFromOtherDevice)
            sendSetupEndedAbandonedPixel(setupRole: setupRole, reason: SyncSetupPixelKitEvent.ParameterValue.syncConfirmationDenied)
        case .failedToFetchPublicKey,
                .failedToFetchConnectRecoveryKey,
                .failedToLogIn,
                .failedToTransmitExchangeKey,
                .failedToFetchExchangeRecoveryKey,
                .failedToTransmitConnectRecoveryKey:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToOtherDevice, description: underlyingError?.localizedDescription)
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            PixelKit.fire(DebugEvent(GeneralPixel.syncLoginError(error: underlyingError ?? error)))
        case .failedToTransmitExchangeRecoveryKey:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToOtherDevice, description: underlyingError?.localizedDescription)
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            PixelKit.fire(DebugEvent(GeneralPixel.syncLoginError(error: underlyingError ?? error)))
        case .accountUpgradeFailed,
                .transportFailure,
                .protocolError,
                .unexpectedSecondHello,
                .unexpectedEvent,
                .pairingSessionNotReady,
                .pairingV2OperationFailure,
                .relayChannelUnavailable,
                .recoveryCodePreparationFailed,
                .peerRecoveryCodeUnavailable,
                .unexpectedFailure,
                .missingThirdPartyCredential,
                .undecryptableThirdPartyCredential,
                .accountExtendFailed,
                .missingThirdPartyKey,
                .localStorageFailed,
                .invalidCredentials:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToOtherDevice, description: underlyingError?.localizedDescription)
            sendSetupEndedFailedPixel(setupRole: setupRole,
                                      reason: error.syncSetupFailureReason,
                                      pairingV2FailureContext: error.pairingV2FailureContext)
            PixelKit.fire(DebugEvent(GeneralPixel.syncLoginError(error: underlyingError ?? error)))
        case .failedToCreateAccount:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToOtherDevice, description: underlyingError?.localizedDescription)
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            PixelKit.fire(DebugEvent(GeneralPixel.syncSignupError(error: underlyingError ?? error)))
        case .accountCreationFailed:
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToOtherDevice, description: underlyingError?.localizedDescription)
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            PixelKit.fire(DebugEvent(GeneralPixel.syncSignupError(error: underlyingError ?? error)))
        case .pollingForRecoveryKeyTimedOut:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToOtherDevice)
        case .pairingV2SessionTimedOut:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason, timeoutStage: error.syncSetupTimeoutStage)
            managementDialogModel.syncErrorMessage = SyncErrorMessage(type: .unableToSyncToOtherDevice)
        }
    }

    @discardableResult
    private func handleAccountAlreadyExists(_ recoveryKey: SyncCode.RecoveryKey,
                                            shouldPromptBeforeSwitchingAccounts: Bool,
                                            shouldDeferEndingFlow: Bool) async -> Bool {
        defer {
            PixelKit.fire(DebugEvent(GeneralPixel.syncLoginExistingAccountError(error: SyncError.accountAlreadyExists)))
        }

        // For V2 we're intentionally not showing prompt here
        if shouldPromptBeforeSwitchingAccounts && devices.count > 1 {
            managementDialogModel.showSwitchAccountsMessage()
            syncSetupAttempt?.recordStep(.confirmationScreen)
            PixelKit.fire(SyncSwitchAccountPixelKitEvent.syncAskUserToSwitchAccount)
            return false
        } else {
            let didSwitchAccounts = await switchAccounts(recoveryKey: recoveryKey)
            if !shouldDeferEndingFlow {
                if didSwitchAccounts {
                    completeAfterPreparingToSyncAnimation(.saveRecoveryCode(recoveryCode ?? ""))
                } else {
                    managementDialogModel.endFlow()
                }
            }
            return didSwitchAccounts
        }
    }

    private func sendCodeRecognisedPixel(setupSource: SyncSetupSource, codeSource: SyncCodeSource, codeVersion: SyncSetupCodeVersion) {
        guard case .pastedCode = codeSource else {
            // Others not supported by macOS
            return
        }
        guard setupSource != .unknown else { return }
        PixelKit.fire(SyncSetupPixelKitEvent.syncSetupManualCodeEnteredSuccess(setupSource,
                                                                               flowVersion: syncSetupFlowVersion,
                                                                               codeVersion: codeVersion.rawValue))
    }

    private func sendCodeParsingFailedPixel(setupRole: SyncSetupRole, reason: String?) {
        guard case .receiver(let setupSource, let codeSource) = setupRole, case .pastedCode = codeSource else {
            return
        }
        PixelKit.fire(SyncSetupPixelKitEvent.syncSetupManualCodeEnteredFailed(setupSource, flowVersion: syncSetupFlowVersion, reason: reason))
    }

    private func sendSetupEndedFailedPixel(setupRole: SyncSetupRole,
                                           reason: String?,
                                           timeoutStage: String? = nil,
                                           pairingV2FailureContext: PairingV2FailureContext? = nil) {
        switch setupRole {
        case .receiver(let setupSource, _):
            fireSetupOutcomePixel(.syncSetupEndedFailed(setupSource,
                                                        flowVersion: syncSetupFlowVersion,
                                                        peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                        myRole: setupSource.syncSetupMyRole,
                                                        reason: reason,
                                                        timeoutStage: timeoutStage,
                                                        pairingV2FailureContext: pairingV2FailureContext))
        case .sharer:
            fireSetupOutcomePixel(.syncSetupEndedFailed(.exchange,
                                                        flowVersion: syncSetupFlowVersion,
                                                        peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                        myRole: SyncSetupPixelKitEvent.ParameterValue.host,
                                                        reason: reason,
                                                        timeoutStage: timeoutStage,
                                                        pairingV2FailureContext: pairingV2FailureContext))
        }
        pairingV2PeerKind = nil
    }

    private func sendSetupEndedFailedPixel(setupSource: SyncSetupSource,
                                           myRole: String?,
                                           reason: String?,
                                           pairingV2FailureContext: PairingV2FailureContext) {
        fireSetupOutcomePixel(.syncSetupEndedFailed(setupSource,
                                                    flowVersion: syncSetupFlowVersion,
                                                    peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                    myRole: myRole,
                                                    reason: reason,
                                                    timeoutStage: nil,
                                                    pairingV2FailureContext: pairingV2FailureContext))
        pairingV2PeerKind = nil
    }

    private func sendPairingV2PresenterStartFailurePixelIfNeeded(_ error: Error, setupSource: SyncSetupSource) {
        guard let operationFailure = error as? PairingV2OperationFailure else {
            return
        }
        let connectionError = SyncConnectionError.pairingV2OperationFailure(operationFailure.context)
        let myRole: String?
        switch setupSource {
        case .exchange:
            myRole = SyncSetupPixelKitEvent.ParameterValue.host
        case .connect:
            myRole = SyncSetupPixelKitEvent.ParameterValue.joiner
        case .recovery, .unknown:
            myRole = nil
        }
        sendSetupEndedFailedPixel(setupSource: setupSource,
                                  myRole: myRole,
                                  reason: connectionError.syncSetupFailureReason,
                                  pairingV2FailureContext: operationFailure.context)
    }

    private func sendSetupEndedAbandonedPixel(setupRole: SyncSetupRole, reason: String?) {
        switch setupRole {
        case .receiver(let setupSource, _):
            fireSetupOutcomePixel(.syncSetupEndedAbandoned(setupSource, flowVersion: syncSetupFlowVersion, reason: reason))
        case .sharer:
            fireSetupOutcomePixel(.syncSetupEndedAbandoned(.exchange, flowVersion: syncSetupFlowVersion, reason: reason))
        }
        pairingV2PeerKind = nil
    }

    private func sendSetupEndedSuccessfullyPixel(setupSource: SyncSetupSource, codeSource: SyncCodeSource) {
        guard case .pastedCode = codeSource else {
            // Others not supported by macOS
            return
        }
        guard setupSource != .unknown else { return }
        fireSetupOutcomePixel(.syncSetupEndedSuccessful(setupSource,
                                                        flowVersion: syncSetupFlowVersion,
                                                        peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                        myRole: setupSource.syncSetupMyRole))
        pairingV2PeerKind = nil
    }

    var syncSetupFlowVersion: String {
        guard featureFlagger.isFeatureOn(.syncCanUseV2ConnectFlow) else { return SyncSetupPixelKitEvent.ParameterValue.v1 }
        return featureFlagger.isFeatureOn(.syncCanUseExchangeV2Point1)
            ? SyncSetupPixelKitEvent.ParameterValue.v2Point1 : SyncSetupPixelKitEvent.ParameterValue.v2
    }

    private func syncSetupSource(for code: String, dialog: ManagementDialogKind, sourceHint: SyncSetupSource?) -> SyncSetupSource? {
        let decodedCode: SyncCode?
        if let url = URL(string: code), PairingInfo.isPairingV2URL(url) {
            return sourceHint ?? .exchange
        } else if let url = URL(string: code), let pairingInfo = PairingInfo(url: url) {
            decodedCode = try? SyncCode.decodeBase64String(pairingInfo.base64Code)
        } else {
            decodedCode = try? SyncCode.decodeBase64String(code)
        }

        guard let decodedCode else {
            return nil
        }
        if decodedCode.connect != nil {
            return .connect
        }
        if decodedCode.exchangeKey != nil {
            return .exchange
        }
        if decodedCode.recovery != nil {
            switch dialog {
            case .syncWithAnotherDevice:
                return .exchange
            case .enterRecoveryCode:
                return .recovery
            default:
                return nil
            }
        }
        return nil
    }

    private func showPairingV2Confirmation(message: String) async -> Bool {
        guard !Task.isCancelled else {
            return false
        }
        guard let parentWindow = Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.window else {
            return false
        }

        let presentationWindow = parentWindow.attachedSheet ?? parentWindow
        return await withCheckedContinuation { continuation in
            let request = PendingPairingConfirmation(continuation: continuation, parentWindow: presentationWindow)
            let confirmationView = SyncPairingConfirmationView(
                title: UserText.syncPairingV2ConfirmationTitle,
                message: message,
                cancelButtonTitle: UserText.cancel,
                confirmButtonTitle: UserText.syncPairingV2ConfirmationAction,
                onCancel: { request.decision = false },
                onConfirm: { request.decision = true }
            )
            let sheetWindow = SheetHostingWindow(rootView: confirmationView)
            request.sheetWindow = sheetWindow
            pairingV2ConfirmationRequest = request
            if !presentationWindow.isKeyWindow {
                presentationWindow.makeKeyAndOrderFront(nil)
            }
            presentationWindow.beginSheet(sheetWindow) { [weak self, weak request] _ in
                guard let request else {
                    return
                }
                request.resolve(request.decision)
                if self?.pairingV2ConfirmationRequest === request {
                    self?.pairingV2ConfirmationRequest = nil
                }
            }
        }
    }

}

@MainActor
private final class PendingPairingConfirmation {
    private var continuation: CheckedContinuation<Bool, Never>?
    private weak var parentWindow: NSWindow?
    weak var sheetWindow: NSWindow?
    var decision = false

    init(continuation: CheckedContinuation<Bool, Never>, parentWindow: NSWindow, sheetWindow: NSWindow? = nil) {
        self.continuation = continuation
        self.parentWindow = parentWindow
        self.sheetWindow = sheetWindow
    }

    func resolve(_ isConfirmed: Bool) {
        guard let continuation else {
            return
        }
        self.continuation = nil
        continuation.resume(returning: isConfirmed)
    }

    func dismiss() {
        resolve(false)
        if let sheetWindow {
            parentWindow?.endSheet(sheetWindow)
        }
    }
}
