//
//  ManagementViewModel.swift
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

@MainActor
public protocol ManagementViewModel: ObservableObject {

    var isDataSyncingAvailable: Bool { get }
    var isConnectingDevicesAvailable: Bool { get }
    var isAccountCreationAvailable: Bool { get }
    var isAccountRecoveryAvailable: Bool { get }
    var isAppVersionNotSupported: Bool { get }
    var isAIChatSyncEnabled: Bool { get }
    var isImprovedPairingFlowEnabled: Bool { get }
    var deviceActivityAccountID: String? { get }
    var deviceActivityNavigationRequest: UUID? { get }
    var notificationSettings: SyncNotificationSettingsViewModel { get }
    var pendingDeviceActivity: [PendingDeviceActivity] { get }

    var isSyncEnabled: Bool { get }
    var isSyncPaused: Bool { get }
    var isSyncBookmarksPaused: Bool { get }
    var isSyncCredentialsPaused: Bool { get }
    var isSyncCreditCardsPaused: Bool { get }
    var isSyncIdentitiesPaused: Bool { get }
    var syncPausedTitle: String? { get }
    var syncPausedMessage: String? { get }
    var syncPausedButtonTitle: String? { get }
    var syncPausedButtonAction: (() -> Void)? { get }
    var syncBookmarksPausedTitle: String? { get }
    var syncBookmarksPausedMessage: String? { get }
    var syncBookmarksPausedButtonTitle: String? { get }
    var syncBookmarksPausedButtonAction: (() -> Void)? { get }
    var syncCredentialsPausedTitle: String? { get }
    var syncCredentialsPausedMessage: String? { get }
    var syncCredentialsPausedButtonTitle: String? { get }
    var syncCredentialsPausedButtonAction: (() -> Void)? { get }
    var syncCreditCardsPausedTitle: String? { get }
    var syncCreditCardsPausedMessage: String? { get }
    var syncCreditCardsPausedButtonTitle: String? { get }
    var syncCreditCardsPausedButtonAction: (() -> Void)? { get }
    var syncIdentitiesPausedTitle: String? { get }
    var syncIdentitiesPausedMessage: String? { get }
    var syncIdentitiesPausedButtonTitle: String? { get }
    var syncIdentitiesPausedButtonAction: (() -> Void)? { get }

    var invalidBookmarksTitles: [String] { get }
    var invalidCredentialsTitles: [String] { get }
    var invalidCreditCardsTitles: [String] { get }
    var invalidIdentitiesTitles: [String] { get }

    var devices: [SyncDevice] { get }
    var isFaviconsFetchingEnabled: Bool { get set }
    var isUnifiedFavoritesEnabled: Bool { get set }

    func presentDeleteAccount() async
    func presentDeviceDetails(_ device: SyncDevice) async
    func presentRemoveDevice(_ device: SyncDevice)
    func makeDeviceActivityViewModel(dismissing ids: Set<String>) -> DeviceActivityViewModel?
    func dismissPendingDeviceActivity(withIDs ids: Set<String>, for accountID: String)

    func saveRecoveryPDF()
    func refreshDevices()

    func manageBookmarks()
    func manageLogins()
    func manageCreditCards()
    func manageIdentities()

    func settingsScreenDidAppear()
    func syncWithAnotherDevicePressed() async
    func syncWithServerPressed() async
    func recoverDataPressed() async
    func turnOffSyncPressed()
}

extension ManagementViewModel {
    var isOnlyCurrentDevice: Bool {
        devices.count == 1 && devices.first?.isCurrent == true
    }
}

public enum SyncErrorType {
    case unableToSyncToServer
    case unableToSyncToOtherDevice
    case unableToMergeTwoAccounts
    case unableToUpdateDeviceName
    case unableToTurnSyncOff
    case unableToDeleteData
    case unableToRemoveDevice
    case invalidCode
    case unableCreateRecoveryPDF
    case unableToAuthenticateOnDevice
    case unableToRecognizeCode
    case updateRequired
    case unsupportedThirdPartyRecoveryCode
    case thirdPartyAccountAlreadyUpgraded
    case alreadyPairedWithAccount
    case syncCancelledFromOtherDevice

    var title: String {
        switch self {
        case .unableToAuthenticateOnDevice:
            return UserText.syncDeviceAuthenticationErrorAlertTitle
        case .unableToSyncToOtherDevice:
            return UserText.syncFailedTitle
        case .updateRequired:
            return UserText.syncUpdateRequiredTitle
        case .alreadyPairedWithAccount:
            return UserText.syncAlreadyPairedWithAccountTitle
        case .unsupportedThirdPartyRecoveryCode:
            return UserText.syncUnsupportedThirdPartyRecoveryCodeTitle
        case .invalidCode, .unableToRecognizeCode:
            return UserText.unableToRecognizeCodeTitle
        case .syncCancelledFromOtherDevice:
            return UserText.syncCancelledFromOtherDeviceTitle
        default:
            return UserText.syncErrorAlertTitle
        }
    }

    var description: String? {
        switch self {
        case .unableToSyncToServer:
            return UserText.unableToSyncToServerDescription
        case .unableToSyncToOtherDevice:
            return UserText.syncFailedDescription
        case .unableToMergeTwoAccounts:
            return UserText.unableToMergeTwoAccountsDescription
        case .unableToUpdateDeviceName:
            return UserText.unableToUpdateDeviceNameDescription
        case .unableToTurnSyncOff:
            return UserText.unableToTurnSyncOffDescription
        case .unableToDeleteData:
            return UserText.unableToDeleteDataDescription
        case .unableToRemoveDevice:
            return UserText.unableToRemoveDeviceDescription
        case .invalidCode:
            return UserText.invalidCodeDescription
        case .unableCreateRecoveryPDF:
            return UserText.unableCreateRecoveryPdfDescription
        case .unableToAuthenticateOnDevice:
            return UserText.unableToAuthenticateDevice
        case .unableToRecognizeCode:
            return UserText.unableToRecognizeCode
        case .updateRequired:
            return nil
        case .unsupportedThirdPartyRecoveryCode:
            return UserText.syncUnsupportedThirdPartyRecoveryCodeDescription
        case .thirdPartyAccountAlreadyUpgraded:
            return UserText.syncThirdPartyAccountAlreadyUpgradedDescription
        case .alreadyPairedWithAccount:
            return UserText.syncAlreadyPairedWithAccountDescription
        case .syncCancelledFromOtherDevice:
            return UserText.syncCancelledFromOtherDeviceDescription
        }
    }

    var buttonTitle: String {
        switch self {
        case .unableToAuthenticateOnDevice:
            return UserText.syncDeviceAuthenticationErrorAlertButton
        case .unableToSyncToOtherDevice, .invalidCode, .unableToRecognizeCode, .updateRequired, .unsupportedThirdPartyRecoveryCode:
            return UserText.syncSetupErrorGotItButton
        case .alreadyPairedWithAccount:
            return UserText.syncAlreadyPairedWithAccountButton
        case .syncCancelledFromOtherDevice:
            return UserText.syncCancelledFromOtherDeviceButton
        default:
            return UserText.ok
        }
    }

    @MainActor
    func onButtonPressed(delegate: ManagementDialogModelDelegate?) {
        switch self {
        case .unableToAuthenticateOnDevice:
            delegate?.openSystemPasswordSettings()
        default:
            break
        }
    }
}

public struct SyncErrorMessage {
    var type: SyncErrorType
    var errorDescription: String?

    public init(type: SyncErrorType, description: String? = nil) {
        self.type = type
        self.errorDescription = description ?? type.description
    }
}
