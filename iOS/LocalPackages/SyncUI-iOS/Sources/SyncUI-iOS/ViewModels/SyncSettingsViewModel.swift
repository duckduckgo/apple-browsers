//
//  SyncSettingsViewModel.swift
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

import Foundation
import UIKit
import Combine

public protocol SyncManagementViewModelDelegate: AnyObject {

    func authenticateUser() async throws
    var isUserAuthenticationPromptNeeded: Bool { get }
    func syncSetupDeviceAuthWillAppear()
    func syncSetupDeviceAuthPassed(withinGracePeriod: Bool)
    func startSyncSetupAttempt(for continuation: SyncSettingsViewModel.PreservedAccountContinuation)
    func showAutoRestoreReady(for continuation: SyncSettingsViewModel.PreservedAccountContinuation)
    func isPreservedAccountPromptNeeded() -> Bool
    func continueAfterPreservedAccountRemoval(_ continuation: SyncSettingsViewModel.PreservedAccountContinuation)
    func showRecoveringDataAutoRestore()
    func showRecoveryCodeEntry()
    func recoverSyncedDataSheetClosed()
    func syncSetupSuccessScreenShown(_ destination: SyncSettingsViewModel.SuccessDestination)
    func showSyncWithAnotherDevice()
    func shareRecoveryPDF()
    func confirmAndDeleteAllData() async -> Bool
    func deleteAllData() async -> Bool
    func confirmRemoveDevice(_ device: SyncSettingsViewModel.Device) async -> Bool
    func removeDevice(_ device: SyncSettingsViewModel.Device)
    func updateDeviceName(_ name: String)
    func refreshDevices(clearDevices: Bool)
    func dismissPendingLoginEventsOnActivityOpen()
    func dismissPendingLoginEvents(withIDs ids: Set<String>)
    func updateOptions()
    func launchBookmarksViewController()
    func launchAutofillViewController()
    func launchAutofillCreditCardsViewController()
    func showOtherPlatformLinks()
    func fireOtherPlatformLinksPixel(event: SyncSettingsViewModel.PlatformLinksPixelEvent, with source: SyncSettingsViewModel.PlatformLinksPixelSource)
    func fireAutoRestorePixel(event: SyncSettingsViewModel.AutoRestorePixelEvent)
    func fireSyncSetupPixel(event: SyncSettingsViewModel.SyncSetupPixelEvent)
    func fireDeviceDetailsPixel(event: SyncSettingsViewModel.DeviceDetailsPixelEvent)
    func fireTurnOffSyncSheetPixel(event: SyncSettingsViewModel.TurnOffSyncSheetPixelEvent)
    func shareLink(for url: URL, with message: String, from sourceView: UIView)

    // Simplified sync setup experiment
    func simplifiedCreateAccountAndStartSyncing(optionsViewModel: SyncSettingsViewModel)
    func simplifiedConfirmAndDisableSync() async -> Bool
    func disableSync() async -> Bool
    func simplifiedCopyRecoveryCode()

    var syncBookmarksPausedTitle: String? { get }
    var syncCredentialsPausedTitle: String? { get }
    var syncCreditCardsPausedTitle: String? { get }
    var syncPausedTitle: String? { get }
    var syncBookmarksPausedDescription: String? { get }
    var syncCredentialsPausedDescription: String? { get }
    var syncCreditCardsPausedDescription: String? { get }
    var syncPausedDescription: String? { get }
    var syncBookmarksPausedButtonTitle: String? { get }
    var syncCredentialsPausedButtonTitle: String? { get }
    var syncCreditCardsPausedButtonTitle: String? { get }
}

public class SyncSettingsViewModel: ObservableObject {

    public struct LoginEvent: Equatable, Identifiable {
        public let id: String
        public let deviceName: String

        public init(id: String, deviceName: String) {
            self.id = id
            self.deviceName = deviceName
        }
    }

    public enum UserAuthenticationError: Error {
        case authFailed
        case authUnavailable
    }

    public struct Device: Identifiable, Hashable {

        public func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }

        public let id: String
        public let name: String
        public let type: String
        public let credentialId: String?
        public let isThisDevice: Bool

        // Keep these values aligned with DDGSync.SyncCredentialID and the RegisteredDeviceMapper
        // placeholder type without coupling SyncUI_iOS to DDGSync.
        public static let defaultCredentialId = "ddg"
        public static let thirdPartyCredentialId = "3party"
        public static let unknownDeviceType = "unknown"

        public var isThirdParty: Bool {
            credentialId == Self.thirdPartyCredentialId
        }

        /// The device's metadata could not be decrypted, so its real type is not known.
        public var isUnknownType: Bool {
            type == Self.unknownDeviceType
        }

        public init(id: String, name: String, type: String, credentialId: String? = nil, isThisDevice: Bool) {
            self.id = id
            self.name = name
            self.type = type
            self.credentialId = credentialId
            self.isThisDevice = isThisDevice
        }

    }

    enum ScannedCodeValidity {
        case invalid
        case valid
    }

    public enum PlatformLinksPixelEvent {
        case appear
        case copy
        case share
    }

    public enum PlatformLinksPixelSource: String {
        case notActivated = "not_activated"
        case activating
        case activated
    }

    public enum AutoRestorePixelEvent {
        case settingsPageShown
        case settingsPageToggleChanged(enabled: Bool)
        case manualRecoveryShown
        case readyRestoreTapped
        case readySkipRestoreTapped
    }

    public enum SyncSetupPixelEvent: Equatable {
        case backUpThisDeviceTapped
        case signupConfirmedTapped
        case recoverSyncedDataTapped
        case recoveryConfirmedTapped
        case anotherDevicePromptShown
        case anotherDevicePromptOptionTapped(SyncAnotherDeviceOption)
        case anotherDevicePromptOptionAccepted(SyncAnotherDeviceOption)
        case anotherDevicePromptDismissed
        case authenticationResult(SetupAuthenticationResult, source: SetupAuthenticationSource)
    }

    public enum SetupAuthenticationResult: String {
        case succeeded
        case failed
        case unconfigured
    }

    public enum SetupAuthenticationSource: String {
        case settingsNotSynced = "settings_not_synced"
        case settingsSynced = "settings_synced"
        case thisDevice = "this_device"
        case recover
        case deepLink = "deep_link"
        case sessionRestore = "session_restore"
    }

    public enum DeviceDetailsPixelEvent: Equatable {
        case thisDeviceScreenShown
        case thisDeviceTurnOffSyncTapped
        case otherDeviceScreenShown
        case otherDeviceRemoveDeviceTapped
    }

    public enum TurnOffSyncSheetPixelEvent: Equatable {
        case sheetShown
        case optionSelected(TurnOffSyncOption)
        case deleteServerDataConfirmationConfirmed
        case deleteServerDataConfirmationDismissed
    }

    public enum TurnOffSyncOption: String {
        case thisDevice = "this_device"
        case allDevicesAndServerData = "all_devices_and_server_data"
    }

    public enum SyncAnotherDeviceOption: String {
        case thisDeviceOnly = "this_device_only"
        case syncAnotherDevice = "sync_another_device"
    }

    public enum SyncSetupEntryPoint: Equatable {
        case pairing
        case simplifiedToggle
    }

    public enum PreservedAccountContinuation: Equatable {
        case setup(SyncSetupEntryPoint)
        case recover
    }

    @Published public var isSyncEnabled = false {
        didSet {
            if !isSyncEnabled {
                devices = []
            }
        }
    }

    @Published public var devices = [Device]()
    @Published public var isFaviconsFetchingEnabled = false
    @Published public var isUnifiedFavoritesEnabled = true
    @Published public var isSyncingDevices = false
    @Published public var isSyncPaused = false
    @Published public var isSyncBookmarksPaused = false
    @Published public var isSyncCredentialsPaused = false
    @Published public var isSyncCreditCardsPaused = false
    @Published public var invalidBookmarksTitles: [String] = []
    @Published public var invalidCredentialsTitles: [String] = []
    @Published public var invalidCreditCardsTitles: [String] = []

    @Published public var isBusy = false
    @Published var recoveryCode = ""

    @Published public var isDataSyncingAvailable: Bool = true
    @Published public var isConnectingDevicesAvailable: Bool = true
    @Published public var isAccountCreationAvailable: Bool = true
    @Published public var isAccountRecoveryAvailable: Bool = true
    @Published public var isAIChatSyncEnabled: Bool = false
    @Published public var isDeviceActivityAvailable: Bool = false
    @Published public var areSyncNotificationsAvailable: Bool = false
    @Published public var isAppVersionNotSupported: Bool = false
    @Published public var isRecoverSyncedDataSheetVisible: Bool = false

    public enum SuccessDestination: Equatable {
        case newlySyncing
        case alreadySyncing
        case recovery
    }

    public enum ConnectingSheetPhase: Equatable, Identifiable {
        case connecting(isRecovery: Bool, successDestination: SuccessDestination? = nil)
        case syncAnotherDevice(isConnecting: Bool)
        case waitingForOtherDevice
        case success(SuccessDestination)

        // Constant on purpose: `.sheet(item:)` re-presents whenever the item's identity changes, so a
        // per-case id would dismiss and re-present the sheet on every phase change. A stable id keeps
        // it the same presented sheet, letting the content morph in place; only nil ↔ non-nil presents/dismisses.
        public var id: Int { 0 }
    }

    @Published public var connectingSheetPhase: ConnectingSheetPhase?

    public var isConnectingThisDeviceOnly: Bool {
        connectingSheetPhase == .syncAnotherDevice(isConnecting: true)
    }

    public var isAnotherDevicePromptInteractionDisabled: Bool {
        isBusy || isConnectingThisDeviceOnly
    }

    @Published var shouldShowPasscodeRequiredAlert: Bool = false
    @Published var isThisDeviceTurnOffConfirmationVisible: Bool = false
    @Published var isTurnOffSyncSheetVisible: Bool = false

    @Published public var isDeviceActivityPresented = false
    public let deviceActivityViewModel: DeviceActivityViewModel?
    public let notificationSettingsViewModel: SyncNotificationSettingsViewModel?
    @Published public var pendingLoginEvents: [LoginEvent] = []

    var isNewDevicesCardVisible: Bool {
        canShowDeviceActivity && !pendingLoginEvents.isEmpty
    }

    public var canShowDeviceActivity: Bool {
        isSyncEnabled && isDeviceActivityAvailable && deviceActivityViewModel != nil
    }

    private var newDevicesCardNames: [String] {
        var names = Set<String>()
        return pendingLoginEvents.map(\.deviceName).filter { names.insert($0).inserted }
    }

    var newDevicesCardTitle: String {
        newDevicesCardNames.count == 1 ? UserText.newDevicesCardTitle : UserText.newDevicesCardPluralTitle
    }

    var newDevicesCardMessage: String {
        let uniqueNames = newDevicesCardNames
        let nameLimit = 8
        var names = Array(uniqueNames.prefix(nameLimit))
        if uniqueNames.count > nameLimit {
            names.append(String(format: UserText.newDevicesCardMore, uniqueNames.count - nameLimit))
        }
        let format = uniqueNames.count == 1 ? UserText.newDevicesCardMessage : UserText.newDevicesCardPluralMessage
        return String(format: format, ListFormatter.localizedString(byJoining: names))
    }

    func showDeviceActivity() {
        guard canShowDeviceActivity else { return }
        isDeviceActivityPresented = true
    }

    func deviceActivityDidOpen() {
        // Opening dismisses the card; the review timer separately marks activity as reviewed.
        delegate?.dismissPendingLoginEventsOnActivityOpen()
    }

    func dismissPendingLoginEvents(withIDs ids: Set<String>) {
        guard !ids.isEmpty else { return }
        delegate?.dismissPendingLoginEvents(withIDs: ids)
    }

    public let isAutoRestoreFeatureAvailable: Bool
    @Published public var isAutoRestoreEnabled: Bool = false
    @Published var isAutoRestoreUpdating: Bool = false

    public var autoRestoreStatusText: String {
        isAutoRestoreEnabled ? UserText.autoRestoreStatusOn : UserText.autoRestoreStatusOff
    }

    public weak var delegate: SyncManagementViewModelDelegate?
    private(set) var isOnDevEnvironment: Bool
    private(set) var switchToProdEnvironment: () -> Void = {}
    private var cancellables = Set<AnyCancellable>()
    private var pendingPreservedAccountContinuation: PreservedAccountContinuation?
    private var isFlowAuthenticationDeferred = false
    private var isLeavingRecoverSyncedDataSheetForCodeEntry = false
    private var postConnectingSheetDismissAction: (() -> Void)?
    private var postTurnOffSyncSheetDismissAction: (() -> Void)?

    private let autoRestoreProvider: SyncAutoRestoreProviding
    let isImprovedPairingFlowEnabled: Bool

    public init(
        isOnDevEnvironment: @escaping () -> Bool,
        switchToProdEnvironment: @escaping () -> Void,
        autoRestoreProvider: SyncAutoRestoreProviding,
        isImprovedPairingFlowEnabled: Bool = false,
        deviceActivityViewModel: DeviceActivityViewModel? = nil,
        notificationSettingsViewModel: SyncNotificationSettingsViewModel? = nil
    ) {
        self.isOnDevEnvironment = isOnDevEnvironment()
        self.autoRestoreProvider = autoRestoreProvider
        self.isImprovedPairingFlowEnabled = isImprovedPairingFlowEnabled
        self.deviceActivityViewModel = deviceActivityViewModel
        self.notificationSettingsViewModel = notificationSettingsViewModel
        self.isAutoRestoreFeatureAvailable = autoRestoreProvider.isAutoRestoreFeatureEnabled
        if isAutoRestoreFeatureAvailable {
            self.isAutoRestoreEnabled = autoRestoreProvider.existingDecision() ?? false
        }
        self.switchToProdEnvironment = { [weak self] in
            switchToProdEnvironment()
            self?.isOnDevEnvironment = isOnDevEnvironment()
        }
    }

    @MainActor
    func commonAuthenticate(setupSource: SetupAuthenticationSource? = nil) async -> Bool {
        let isPromptNeeded = delegate?.isUserAuthenticationPromptNeeded == true
        if setupSource != nil, isPromptNeeded {
            delegate?.syncSetupDeviceAuthWillAppear()
        }
        do {
            try await delegate?.authenticateUser()
            if setupSource != nil {
                delegate?.syncSetupDeviceAuthPassed(withinGracePeriod: !isPromptNeeded)
            }
            fireSetupAuthenticationPixel(.succeeded, source: setupSource, isPromptNeeded: isPromptNeeded)
            return true
        } catch {
            if let error = error as? SyncSettingsViewModel.UserAuthenticationError {
                switch error {
                case .authFailed:
                    fireSetupAuthenticationPixel(.failed, source: setupSource, isPromptNeeded: isPromptNeeded)
                case .authUnavailable:
                    fireSetupAuthenticationPixel(.unconfigured, source: setupSource, isPromptNeeded: isPromptNeeded)
                    shouldShowPasscodeRequiredAlert = true
                }
            }
            return false
        }
    }

    private func fireSetupAuthenticationPixel(_ result: SetupAuthenticationResult, source: SetupAuthenticationSource?, isPromptNeeded: Bool) {
        guard let source, isPromptNeeded else { return }
        delegate?.fireSyncSetupPixel(event: .authenticationResult(result, source: source))
    }

    @MainActor
    func requestAutoRestoreUpdate(enabled: Bool) {
        guard enabled != isAutoRestoreEnabled else { return }
        guard !isAutoRestoreUpdating else { return }

        isAutoRestoreUpdating = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isAutoRestoreUpdating = false }

            guard await self.commonAuthenticate() else { return }
            do {
                try self.autoRestoreProvider.persistDecision(enabled)
            } catch {
                return
            }

            self.isAutoRestoreEnabled = enabled
            self.delegate?.fireAutoRestorePixel(event: .settingsPageToggleChanged(enabled: enabled))
        }
    }

    @MainActor
    public func refreshAutoRestoreDecisionState() {
        guard isAutoRestoreFeatureAvailable else {
            isAutoRestoreEnabled = false
            return
        }

        isAutoRestoreEnabled = autoRestoreProvider.existingDecision() == true
    }

    func autoRestoreSettingsPageShown() {
        delegate?.fireAutoRestorePixel(event: .settingsPageShown)
    }

    func autoRestoreManualRecoveryShown() {
        delegate?.fireAutoRestorePixel(event: .manualRecoveryShown)
    }

    func deleteAllData(requireAuthentication: Bool = false) {
        isBusy = true
        Task { @MainActor in
            defer { isBusy = false }
            if requireAuthentication {
                guard await commonAuthenticate() else { return }
            }
            if await delegate!.confirmAndDeleteAllData() {
                isSyncEnabled = false
            }
        }
    }

    func turnOffSyncTapped() {
        guard isImprovedPairingFlowEnabled else {
            deleteAllData(requireAuthentication: true)
            return
        }
        guard !isBusy else { return }
        isBusy = true
        Task { @MainActor in
            defer { isBusy = false }
            guard await commonAuthenticate() else { return }
            isTurnOffSyncSheetVisible = true
            delegate?.fireTurnOffSyncSheetPixel(event: .sheetShown)
        }
    }

    func turnOffSyncSheetRemoveDeviceTapped() {
        delegate?.fireTurnOffSyncSheetPixel(event: .optionSelected(.thisDevice))
    }

    func turnOffSyncSheetDeleteServerDataTapped() {
        delegate?.fireTurnOffSyncSheetPixel(event: .optionSelected(.allDevicesAndServerData))
    }

    func turnOffSyncSheetRemoveDeviceConfirmed() {
        dismissTurnOffSyncSheet { [weak self] in
            self?.disableSync()
        }
    }

    func turnOffSyncSheetDeleteServerDataConfirmed() {
        delegate?.fireTurnOffSyncSheetPixel(event: .deleteServerDataConfirmationConfirmed)
        dismissTurnOffSyncSheet { [weak self] in
            self?.deleteServerData()
        }
    }

    func turnOffSyncSheetDeleteServerDataCancelled() {
        delegate?.fireTurnOffSyncSheetPixel(event: .deleteServerDataConfirmationDismissed)
    }

    func dismissTurnOffSyncSheet(then action: (() -> Void)? = nil) {
        postTurnOffSyncSheetDismissAction = action
        isTurnOffSyncSheetVisible = false
    }

    func turnOffSyncSheetDidDismiss() {
        let action = postTurnOffSyncSheetDismissAction
        postTurnOffSyncSheetDismissAction = nil
        action?()
    }

    private func deleteServerData() {
        guard !isBusy else { return }
        isBusy = true
        Task { @MainActor in
            defer { isBusy = false }
            if await delegate?.deleteAllData() == true {
                isSyncEnabled = false
            }
        }
    }

    func saveRecoveryPDF() {
        Task { @MainActor in
            if await commonAuthenticate() {
                delegate?.shareRecoveryPDF()
            }
        }
    }

    public func scanQRCode() {
        beginPairingFlow()
    }

    public func beginPairingFlow() {
        guard isConnectingDevicesAvailable else { return }
        guard isSyncEnabled || isAccountCreationAvailable else { return }
        Task { @MainActor in
            await beginFlow(for: .setup(.pairing))
        }
    }

    public func beginRecoverFlow() {
        Task { @MainActor in
            guard isAccountRecoveryAvailable else { return }
            await beginFlow(for: .recover)
        }
    }

    @MainActor
    private func beginFlow(for continuation: PreservedAccountContinuation) async {
        delegate?.startSyncSetupAttempt(for: continuation)
        isFlowAuthenticationDeferred = shouldDeferAuthentication(for: continuation)
        if !isFlowAuthenticationDeferred {
            guard await commonAuthenticate(setupSource: setupAuthenticationSource(for: continuation)) else {
                isBusy = false
                return
            }
        }

        guard delegate?.isPreservedAccountPromptNeeded() != true else {
            pendingPreservedAccountContinuation = continuation
            delegate?.showAutoRestoreReady(for: continuation)
            return
        }

        clearPendingPreservedAccountContinuation()
        continueWithoutPreservedAccountPrompt(for: continuation)
    }

    private func setupAuthenticationSource(for continuation: PreservedAccountContinuation) -> SetupAuthenticationSource {
        switch continuation {
        case .setup(.pairing):
            return isSyncEnabled ? .settingsSynced : .settingsNotSynced
        case .setup(.simplifiedToggle):
            return .settingsNotSynced
        case .recover:
            return .recover
        }
    }

    private func shouldDeferAuthentication(for continuation: PreservedAccountContinuation) -> Bool {
        isImprovedPairingFlowEnabled && continuation != .setup(.pairing)
    }

    @MainActor
    private func authenticateDeferredFlowIfNeeded(setupSource: SetupAuthenticationSource) async -> Bool {
        guard isFlowAuthenticationDeferred else { return true }
        guard await commonAuthenticate(setupSource: setupSource) else { return false }
        isFlowAuthenticationDeferred = false
        return true
    }

    @MainActor
    private func continueWithoutPreservedAccountPrompt(for continuation: PreservedAccountContinuation) {
        switch continuation {
        case .setup(let entryPoint):
            switch entryPoint {
            case .pairing:
                delegate?.showSyncWithAnotherDevice()
            case .simplifiedToggle:
                isBusy = false
                connectingSheetPhase = .syncAnotherDevice(isConnecting: false)
            }
        case .recover:
            isRecoverSyncedDataSheetVisible = true
        }
    }

    func createEditDeviceModel(_ device: Device) -> EditDeviceViewModel {
        return EditDeviceViewModel(device: device) { [weak self] newValue in
            self?.delegate?.updateDeviceName(newValue.name)
        }
    }

    func createRemoveDeviceModel(_ device: Device) -> RemoveDeviceViewModel {
        return RemoveDeviceViewModel(device: device) { [weak self] device in
            self?.delegate?.removeDevice(device)
        }
    }

    func deviceDetailsShown(for device: Device) {
        delegate?.fireDeviceDetailsPixel(event: device.isThisDevice ? .thisDeviceScreenShown : .otherDeviceScreenShown)
    }

    func thisDeviceDetailsTurnOffSyncTapped() {
        guard !isBusy else { return }
        delegate?.fireDeviceDetailsPixel(event: .thisDeviceTurnOffSyncTapped)
        if isImprovedPairingFlowEnabled {
            isThisDeviceTurnOffConfirmationVisible = true
        } else {
            disableSyncToggleTapped()
        }
    }

    func thisDeviceDetailsTurnOffSyncConfirmed() {
        disableSync()
    }

    private func disableSync() {
        guard !isBusy else { return }
        isBusy = true
        Task { @MainActor in
            defer { isBusy = false }
            if await delegate?.disableSync() == true {
                isSyncEnabled = false
            }
        }
    }

    func otherDeviceDetailsRemoveDeviceTapped() {
        delegate?.fireDeviceDetailsPixel(event: .otherDeviceRemoveDeviceTapped)
    }

    public func syncEnabled(recoveryCode: String) {
        isBusy = false
        isSyncEnabled = true
        self.recoveryCode = recoveryCode
    }

    public func enableSyncToggleTapped() {
        guard !isBusy else { return }
        guard isAccountCreationAvailable else { return }
        isBusy = true
        Task { @MainActor in
            await beginFlow(for: .setup(.simplifiedToggle))
        }
    }

    @MainActor
    public func beginSimplifiedSyncSetup() {
        guard let delegate else { return }
        isBusy = true
        delegate.simplifiedCreateAccountAndStartSyncing(optionsViewModel: self)
    }

    public func disableSyncToggleTapped() {
        guard !isBusy else { return }
        isBusy = true
        Task { @MainActor in
            defer { isBusy = false }
            if await delegate?.simplifiedConfirmAndDisableSync() == true {
                isSyncEnabled = false
            }
        }
    }

    public var thisDeviceName: String? {
        devices.first(where: { $0.isThisDevice })?.name
    }

    var isOnlyThisDeviceSynced: Bool {
        devices.count == 1 && devices.first?.isThisDevice == true
    }

    var isDeleteServerDataSelectedByDefault: Bool {
        devices.count == 1
    }

    public func anotherDevicePromptAppeared() {
        delegate?.fireSyncSetupPixel(event: .anotherDevicePromptShown)
    }

    @MainActor
    public func syncAnotherDeviceFromConnectingSheet() async {
        delegate?.fireSyncSetupPixel(event: .anotherDevicePromptOptionTapped(.syncAnotherDevice))
        guard !isBusy else { return }
        delegate?.fireSyncSetupPixel(event: .anotherDevicePromptOptionAccepted(.syncAnotherDevice))
        isBusy = true
        let isAuthenticated = await authenticateDeferredFlowIfNeeded(setupSource: .settingsNotSynced)
        isBusy = false
        guard isAuthenticated else { return }
        postConnectingSheetDismissAction = { [weak self] in
            guard let self else { return }
            guard isConnectingDevicesAvailable else { return }
            guard isSyncEnabled || isAccountCreationAvailable else { return }
            delegate?.showSyncWithAnotherDevice()
        }
        connectingSheetPhase = nil
    }

    @MainActor
    public func syncThisDeviceOnlyFromConnectingSheet() async {
        delegate?.fireSyncSetupPixel(event: .anotherDevicePromptOptionTapped(.thisDeviceOnly))
        guard !isBusy else { return }
        delegate?.fireSyncSetupPixel(event: .anotherDevicePromptOptionAccepted(.thisDeviceOnly))
        isBusy = true
        guard await authenticateDeferredFlowIfNeeded(setupSource: .thisDevice) else {
            isBusy = false
            return
        }
        connectingSheetPhase = .syncAnotherDevice(isConnecting: true)
        beginSimplifiedSyncSetup()
    }

    public func showSuccess(recoveryCode: String, destination: SuccessDestination) {
        self.recoveryCode = recoveryCode
        let isRecovery = destination == .recovery
        switch connectingSheetPhase {
        case .connecting, .waitingForOtherDevice:
            connectingSheetPhase = .connecting(isRecovery: isRecovery, successDestination: destination)
        default:
            showSuccessScreen(destination)
        }
    }

    public func connectingAnimationDidFinish() {
        guard case .connecting(_, let successDestination?) = connectingSheetPhase else { return }
        showSuccessScreen(successDestination)
    }

    private func showSuccessScreen(_ destination: SuccessDestination) {
        connectingSheetPhase = .success(destination)
        delegate?.syncSetupSuccessScreenShown(destination)
    }

    public func doneFromConnectingSheet() {
        connectingSheetPhase = nil
    }

    public func dismissAnotherDevicePrompt() {
        guard !isBusy else { return }
        guard connectingSheetPhase == .syncAnotherDevice(isConnecting: false) else { return }
        delegate?.fireSyncSetupPixel(event: .anotherDevicePromptDismissed)
        dismissConnectingSheet()
    }

    public func dismissConnectingSheet(then action: (() -> Void)? = nil) {
        postConnectingSheetDismissAction = action
        connectingSheetPhase = nil
    }

    public func connectingSheetDidDismiss() {
        let action = postConnectingSheetDismissAction
        postConnectingSheetDismissAction = nil
        action?()
    }

    public func copyCode() {
        Task { @MainActor in
            guard await commonAuthenticate() else { return }
            UIPasteboard.general.string = recoveryCode
        }
    }

    public func simplifiedCopyRecoveryCode() {
        Task { @MainActor in
            guard await commonAuthenticate() else { return }
            delegate?.simplifiedCopyRecoveryCode()
        }
    }

    public func manageBookmarks() {
        delegate?.launchBookmarksViewController()
    }

    public func manageLogins() {
        delegate?.launchAutofillViewController()
    }

    public func manageCreditCards() {
        delegate?.launchAutofillCreditCardsViewController()
    }

    public func shareLinkPressed(for url: URL, with message: String, from sourceView: UIView) {
        delegate?.shareLink(for: url, with: message, from: sourceView)
    }

    public func showOtherPlatformsPressed() {
        delegate?.showOtherPlatformLinks()
    }

    public func fireOtherPlatformLinksPixel(for event: PlatformLinksPixelEvent, source: PlatformLinksPixelSource) {
        delegate?.fireOtherPlatformLinksPixel(event: event, with: source)
    }

    public func startRecoveryCodeEntry() {
        Task { @MainActor in
            guard await commonAuthenticate() else { return }
            delegate?.showRecoveryCodeEntry()
        }
    }

    @MainActor
    public func continueRecoverFlow() async {
        guard await authenticateDeferredFlowIfNeeded(setupSource: .recover) else { return }
        isLeavingRecoverSyncedDataSheetForCodeEntry = true
        delegate?.showRecoveryCodeEntry()
    }

    public func recoverSyncedDataSheetDidDismiss() {
        defer { isLeavingRecoverSyncedDataSheetForCodeEntry = false }
        guard !isLeavingRecoverSyncedDataSheetForCodeEntry else { return }
        delegate?.recoverSyncedDataSheetClosed()
    }

    @MainActor
    public func startAutoRestoreSecondaryAction() async {
        guard let continuation = pendingPreservedAccountContinuation else {
            assertionFailure("Secondary action fired without pending continuation")
            return
        }
        delegate?.fireAutoRestorePixel(event: .readySkipRestoreTapped)
        if continuation == .recover {
            guard await authenticateDeferredFlowIfNeeded(setupSource: .sessionRestore) else { return }
        }
        clearPendingPreservedAccountContinuation()
        delegate?.continueAfterPreservedAccountRemoval(continuation)
    }

    public func startAutoRestore() {
        Task { @MainActor in
            delegate?.fireAutoRestorePixel(event: .readyRestoreTapped)
            guard await authenticateAutoRestore() else { return }
            clearPendingPreservedAccountContinuation()
            delegate?.showRecoveringDataAutoRestore()
        }
    }

    @MainActor
    private func authenticateAutoRestore() async -> Bool {
        guard isFlowAuthenticationDeferred else {
            return await commonAuthenticate(setupSource: .sessionRestore)
        }
        return await authenticateDeferredFlowIfNeeded(setupSource: .sessionRestore)
    }

    public func clearPendingPreservedAccountContinuation() {
        pendingPreservedAccountContinuation = nil
    }

    public var syncBookmarksPausedTitle: String? {
        return delegate?.syncBookmarksPausedTitle
    }
    public var syncCredentialsPausedTitle: String? {
        delegate?.syncCredentialsPausedTitle
    }
    public var syncCreditCardsPausedTitle: String? {
        delegate?.syncCreditCardsPausedTitle
    }
    public var syncPausedTitle: String? {
        delegate?.syncPausedTitle
    }
    public var syncBookmarksPausedDescription: String? {
        delegate?.syncBookmarksPausedDescription
    }
    public var syncCredentialsPausedDescription: String? {
        delegate?.syncCredentialsPausedDescription
    }
    public var syncCreditCardsPausedDescription: String? {
        delegate?.syncCreditCardsPausedDescription
    }
    public var syncPausedDescription: String? {
        delegate?.syncPausedDescription
    }
    public var syncBookmarksPausedButtonTitle: String? {
        delegate?.syncBookmarksPausedButtonTitle
    }
    public var syncCredentialsPausedButtonTitle: String? {
        delegate?.syncCredentialsPausedButtonTitle
    }
    public var syncCreditCardsPausedButtonTitle: String? {
        delegate?.syncCreditCardsPausedButtonTitle
    }
}

public extension SyncManagementViewModelDelegate {
    func fireAutoRestorePixel(event _: SyncSettingsViewModel.AutoRestorePixelEvent) {}
    func fireSyncSetupPixel(event _: SyncSettingsViewModel.SyncSetupPixelEvent) {}
    func fireDeviceDetailsPixel(event _: SyncSettingsViewModel.DeviceDetailsPixelEvent) {}
    func fireTurnOffSyncSheetPixel(event _: SyncSettingsViewModel.TurnOffSyncSheetPixelEvent) {}
    func simplifiedCopyRecoveryCode() {}
}
