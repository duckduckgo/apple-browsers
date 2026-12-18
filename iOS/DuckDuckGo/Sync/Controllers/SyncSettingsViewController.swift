//
//  SyncSettingsViewController.swift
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

import SwiftUI
import Core
import Combine
import SyncUI_iOS
import DDGSync
import Common
import FoundationExtensions
import os.log
import PrivacyConfig
import AttributedMetric
import FeatureFlags_iOS
import PixelKit
import Persistence

@MainActor
enum SyncUITestRecoveryCodeStore {
    static var isEnabled: Bool {
        ProcessInfo.isRunningUITests && ProcessInfo.processInfo.environment["SYNC_TEST_ENABLE_MIGRATION_FLOWS"] == "true"
    }

    static var recoveryCode: String? = isEnabled
        ? ProcessInfo.processInfo.environment["SYNC_TEST_RECOVERY_CODE"]
        : nil
}

@MainActor
class SyncSettingsViewController: UIHostingController<SimplifiedSyncSettingsView> {

    struct SourceConstants {
        static let startSyncFlow = "sync-start"
        static let startBackupFlow = "sync-backup"
        static let dataImportSummary = "data_import_summary"
        static let dataImportSummarySyncPromotion = "promotion_data_import_summary"
        static let bookmarksPromotion = "promotion_bookmarks"
        static let passwordsPromotion = "promotion_passwords"
        static let aiChatPromotion = "promotion_ai_chat"
        static let bookmarksAnotherDevicePromotion = "promotion_bookmarks_multi_device"
        static let passwordsAnotherDevicePromotion = "promotion_passwords_multi_device"
        static let passwordsImportPromotion = "promotion_passwords_import"
        static let passwordsImportPromotionAutofillSettings = "promotion_passwords_import_autofill_settings"
        static let passwordsImportPromotionDataImportHub = "promotion_passwords_import_data_import_hub"
        static let settingsPage = "settings_page"
        static let remoteMessage = "remote_message"
        static let aiChat = "ai_chat"
        static let aiChatHistory = "ai_chat_history"

        static let sourcesWithoutClassicPixelValue: Set<String> = [
            passwordsImportPromotion, passwordsImportPromotionAutofillSettings, passwordsImportPromotionDataImportHub,
            settingsPage, remoteMessage, aiChat, aiChatHistory, deepLink
        ]
        static let syncRecoveryPromptContextName = "sync_recovery_prompt"
        static let pairingFromDuckCom = "typed_url_duck_com"
        static let pairingFromDuckAI = "typed_url_duck_ai"
        static let deepLink = "deep_link"
    }

    enum AutoRestorePromptSource: String {
        case syncPairing = "sync_pairing"
        case syncBackup = "sync_backup"
        case syncRecover = "sync_recover"
    }

    lazy var authenticator = Authenticator()
    lazy var connectionController: SyncConnectionControlling = syncService.createConnectionController(deviceName: deviceName,
                                                                                                     deviceType: deviceType,
                                                                                                     delegate: self,
                                                                                                     attemptTracker: syncSetupAttemptTracker)

    let syncService: DDGSyncing
    private var didCompleteSyncMigrationOperationSuccessfully = false
    let syncBookmarksAdapter: SyncBookmarksAdapter
    let syncCredentialsAdapter: SyncCredentialsAdapter
    let syncCreditCardsAdapter: SyncCreditCardsAdapter?
    weak var scanCodeViewModel: ScanOrPasteCodeViewModel?
    weak var scanCodeNavigationController: UINavigationController?
    var codeCollectionIntent: CodeCollectionIntent?
    private var startingSyncAccountUserId: String?

    let userAuthenticator = UserAuthenticator(reason: UserText.syncUserUserAuthenticationReason,
                                              cancelTitle: UserText.autofillLoginListAuthenticationCancelButton)
    let userSession = UserSession()
    let featureFlagger: FeatureFlagger
    let syncAutoRestoreHandler: SyncAutoRestoreHandling
    let pixelFiring: (any PixelKitFiring)?
    let cameraAuthorization: SyncCameraAuthorizing
    let syncPromoStorage: any KeyedStoring<SyncPromoStorageKeys>
    let syncSetupAttemptTracker: SyncSetupAttemptTracker

    var isSyncEnabled: Bool {
        syncService.account != nil
    }

    var syncSetupDeviceAuthFailure: SyncSetupDeviceAuthFailure?
    var syncSetupDeviceAuthSystemError: NSError?

    var canShowDeviceAuthPrompt: Bool {
        userAuthenticator.canAuthenticate()
    }

    var shouldUsePreservedAccountForConnectionFlow: Bool {
        isSyncEnabled && !needsPreservedAccountCleanupBeforeServerOperation
    }

    var recoveryCode: String {
        guard let code = syncService.recoveryCode else {
            return ""
        }

        return code
    }

    var deviceName: String {
        UIDevice.current.name
    }

    var deviceType: String {
        isPad ? "tablet" : "phone"
    }

    var cancellables = Set<AnyCancellable>()
    let syncPausedStateManager: any SyncPausedStateManaging
    let viewModel: SyncSettingsViewModel

    var source: String?

    var classicPixelSource: String? {
        guard let source, !SourceConstants.sourcesWithoutClassicPixelValue.contains(source) else { return nil }
        return source
    }

    var syncSetupContextName: String? {
        switch source {
        case SourceConstants.startSyncFlow, SourceConstants.startBackupFlow:
            return SourceConstants.syncRecoveryPromptContextName
        default:
            return source
        }
    }
    var scanSetupSource: SyncSetupSource?
    var scanScreenCameraPermission: SyncCameraPermissionPixelValue?
    var pairingInfo: PairingInfo?
    var pairingV2PeerKind: PairingV2DeviceKind?
    var pairingV2JoinerCodeSource: SyncCodeSource?
    var pairingV2ConfirmationAlert: UIAlertController?
    var pairingV2ConfirmationContinuation: CheckedContinuation<Bool, Never>?
    var pairingV2ConfirmationWasDismissedByController = false
    var needsPreservedAccountCleanupBeforeServerOperation = false
    var autoRestorePromptSource: AutoRestorePromptSource?
    var isRestoreOfferVisible = false
    private var hasHandledFirstAppearance = false

    let syncSetupUIVersion: SyncSetupWideEventData.UIVersion = .v2

    var syncUIVersion: String {
        syncSetupUIVersion.rawValue
    }

    var uiVersionParameters: [String: String] {
        [PixelParameters.uiVersion: syncUIVersion]
    }

    private var sourcePixelParameters: [String: String] {
        var parameters = uiVersionParameters
        parameters[PixelParameters.source] = classicPixelSource
        return parameters
    }

    var settingsLaunchSource: String {
        guard let source else { return "other" }
        let knownSources = [SourceConstants.startSyncFlow, SourceConstants.startBackupFlow,
                            SourceConstants.dataImportSummary, SourceConstants.dataImportSummarySyncPromotion,
                            SourceConstants.bookmarksPromotion, SourceConstants.passwordsPromotion,
                            SourceConstants.aiChatPromotion, SourceConstants.bookmarksAnotherDevicePromotion,
                            SourceConstants.passwordsAnotherDevicePromotion,
                            SourceConstants.pairingFromDuckCom, SourceConstants.pairingFromDuckAI]
        return knownSources.contains(source) ? source : "other"
    }

    // For some reason, on iOS 14, the viewDidLoad wasn't getting called so do some setup here
    init(
        syncService: DDGSyncing,
        syncBookmarksAdapter: SyncBookmarksAdapter,
        syncCredentialsAdapter: SyncCredentialsAdapter,
        syncCreditCardsAdapter: SyncCreditCardsAdapter?,
        appSettings: AppSettings = AppDependencyProvider.shared.appSettings,
        syncPausedStateManager: any SyncPausedStateManaging,
        source: String? = nil,
        pairingInfo: PairingInfo? = nil,
        featureFlagger: FeatureFlagger = AppDependencyProvider.shared.featureFlagger,
        syncAutoRestoreHandler: SyncAutoRestoreHandling,
        pixelFiring: (any PixelKitFiring)? = PixelKit.shared,
        cameraAuthorization: SyncCameraAuthorizing = SyncCameraAuthorization(),
        syncPromoStorage: any KeyedStoring<SyncPromoStorageKeys> = UserDefaults.app.keyedStoring(),
        syncSetupAttemptTracker: SyncSetupAttemptTracker
    ) {
        self.syncService = syncService
        self.syncBookmarksAdapter = syncBookmarksAdapter
        self.syncCredentialsAdapter = syncCredentialsAdapter
        self.syncCreditCardsAdapter = syncCreditCardsAdapter
        self.syncPausedStateManager = syncPausedStateManager
        self.source = source
        self.pairingInfo = pairingInfo
        self.featureFlagger = featureFlagger
        self.syncAutoRestoreHandler = syncAutoRestoreHandler
        self.pixelFiring = pixelFiring
        self.cameraAuthorization = cameraAuthorization
        self.syncPromoStorage = syncPromoStorage
        self.syncSetupAttemptTracker = syncSetupAttemptTracker

        let viewModel = SyncSettingsViewModel(
            isOnDevEnvironment: { syncService.serverEnvironment == .development },
            switchToProdEnvironment: {
                syncService.updateServerEnvironment(.production)
                UserDefaults.standard.set(ServerEnvironment.production.description, forKey: UserDefaultsWrapper<String>.Key.syncEnvironment.rawValue)
            },
            autoRestoreProvider: syncAutoRestoreHandler,
            deviceActivityViewModel: DeviceActivityViewModel.make(syncService: syncService),
            notificationSettingsViewModel: SyncNotificationSettingsViewModel(provider: SyncNotificationSettings())
        )
        self.viewModel = viewModel

        let rootView = SimplifiedSyncSettingsView(model: viewModel)

        super.init(rootView: rootView)

        setUpFaviconsFetcherSwitch(viewModel)
        setUpFavoritesDisplayModeSwitch(viewModel, appSettings)
        setUpSyncPaused(viewModel, syncPausedStateManager: syncPausedStateManager)
        setUpSyncInvalidObjectsInfo(viewModel)
        setUpSyncMigrationProgress(viewModel)
        setUpSyncFeatureFlags(viewModel)
        setUpAIChatSyncFeatureFlag(viewModel)
        setUpDeviceActivityFeatureFlag(viewModel)
        setUpPendingLoginEvents(viewModel)
        setUpSyncNotificationsFeatureFlag(viewModel)
        refreshForState(syncService.authState)

        syncService.authStatePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] authState in
                self?.refreshForState(authState)
            }
            .store(in: &cancellables)

        viewModel.delegate = self
        navigationItem.title = SyncUI_iOS.UserText.syncTitle
    }
    
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showDeviceActivity() {
        guard viewModel.canShowDeviceActivity else { return }
        let showActivity = { [weak self] in
            guard let self, self.viewModel.canShowDeviceActivity,
                  !self.viewModel.isDeviceActivityPresented else { return }
            self.navigationController?.popToViewController(self, animated: false)
            self.viewModel.isDeviceActivityPresented = true
        }
        let presenter: UIViewController
        if let navigationController, navigationController.presentedViewController != nil {
            presenter = navigationController
        } else {
            presenter = self
        }
        guard let sheet = presenter.presentedViewController else {
            showActivity()
            return
        }

        let dismissSheet = {
            guard presenter.presentedViewController === sheet else {
                showActivity()
                return
            }
            presenter.dismiss(animated: false, completion: showActivity)
        }
        if sheet.presentedViewController != nil {
            // Complete the nested dismissal before removing its presenter.
            sheet.dismiss(animated: false, completion: dismissSheet)
        } else {
            dismissSheet()
        }
    }

    func authenticateUser(completion: @escaping (UserAuthenticator.AuthError?) -> Void) {
        if !userSession.isSessionValid {
            userAuthenticator.logOut()
        }

        userAuthenticator.authenticate { [weak self] error in
            if error == nil {
                self?.userSession.startSession()
            }
            completion(error)
        }
    }

    private func setUpSyncFeatureFlags(_ viewModel: SyncSettingsViewModel) {
        let applyFeatureFlags: (SyncFeatureFlags) -> Void = { featureFlags in
            viewModel.isDataSyncingAvailable = featureFlags.contains(.dataSyncing)
            viewModel.isConnectingDevicesAvailable = featureFlags.contains(.connectFlows)
            viewModel.isAccountCreationAvailable = featureFlags.contains(.accountCreation)
            viewModel.isAccountRecoveryAvailable = featureFlags.contains(.accountRecovery)
            viewModel.isAppVersionNotSupported = featureFlags.unavailableReason == .appVersionNotSupported
        }
        applyFeatureFlags(syncService.featureFlags)
        syncService.featureFlagsPublisher.prepend(syncService.featureFlags)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink(receiveValue: applyFeatureFlags)
            .store(in: &cancellables)
    }

    private func setUpAIChatSyncFeatureFlag(_ viewModel: SyncSettingsViewModel) {
        featureFlagger.updatesPublisher
            .prepend(())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                viewModel.isAIChatSyncEnabled = self.featureFlagger.isFeatureOn(.aiChatSync)
            }
            .store(in: &cancellables)
    }

    private func setUpPendingLoginEvents(_ viewModel: SyncSettingsViewModel) {
        syncService.pendingLoginEventsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak viewModel] events in
                viewModel?.pendingLoginEvents = events.map { .init(id: $0.id, deviceName: $0.deviceName) }
            }
            .store(in: &cancellables)
    }

    private func setUpDeviceActivityFeatureFlag(_ viewModel: SyncSettingsViewModel) {
        viewModel.isDeviceActivityAvailable = featureFlagger.isFeatureOn(.syncLoginAuditLog)
        featureFlagger.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                let isAvailable = self.featureFlagger.isFeatureOn(.syncLoginAuditLog)
                viewModel.isDeviceActivityAvailable = isAvailable
                if !isAvailable {
                    viewModel.isDeviceActivityPresented = false
                    viewModel.deviceActivityViewModel?.cancelAndClear()
                }
            }
            .store(in: &cancellables)
    }

    private var areSyncNotificationsAvailable: Bool {
        featureFlagger.isFeatureOn(.syncLoginAuditLog) && featureFlagger.isFeatureOn(.syncLoginNotification)
    }

    private func setUpSyncNotificationsFeatureFlag(_ viewModel: SyncSettingsViewModel) {
        viewModel.areSyncNotificationsAvailable = areSyncNotificationsAvailable
        featureFlagger.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                viewModel.areSyncNotificationsAvailable = self.areSyncNotificationsAvailable
            }
            .store(in: &cancellables)
    }

    private func setUpFaviconsFetcherSwitch(_ viewModel: SyncSettingsViewModel) {
        viewModel.isFaviconsFetchingEnabled = syncBookmarksAdapter.isFaviconsFetchingEnabled

        syncBookmarksAdapter.$isFaviconsFetchingEnabled
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { isFaviconsFetchingEnabled in
                if viewModel.isFaviconsFetchingEnabled != isFaviconsFetchingEnabled {
                    viewModel.isFaviconsFetchingEnabled = isFaviconsFetchingEnabled
                }
            }
            .store(in: &cancellables)

        viewModel.$devices
            .map { $0.count > 1 }
            .removeDuplicates()
            .sink { [weak self] hasMoreThanOneDevice in
                self?.syncBookmarksAdapter.isEligibleForFaviconsFetcherOnboarding = hasMoreThanOneDevice
            }
            .store(in: &cancellables)

        viewModel.$isFaviconsFetchingEnabled
            .sink { [weak self] isFaviconsFetchingEnabled in
                self?.syncBookmarksAdapter.isFaviconsFetchingEnabled = isFaviconsFetchingEnabled
                if isFaviconsFetchingEnabled {
                    self?.syncService.scheduler.notifyDataChanged()
                }
            }
            .store(in: &cancellables)
    }

    private func setUpFavoritesDisplayModeSwitch(_ viewModel: SyncSettingsViewModel, _ appSettings: AppSettings) {
        viewModel.isUnifiedFavoritesEnabled = appSettings.favoritesDisplayMode.isDisplayUnified

        viewModel.$isUnifiedFavoritesEnabled.dropFirst().removeDuplicates()
            .sink { [weak self] isEnabled in
                appSettings.favoritesDisplayMode = isEnabled ? .displayUnified(native: .mobile) : .displayNative(.mobile)
                NotificationCenter.default.post(name: AppUserDefaults.Notifications.favoritesDisplayModeChange, object: self)
                self?.syncService.scheduler.notifyDataChanged()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: AppUserDefaults.Notifications.favoritesDisplayModeChange)
            .filter { [weak self] notification in
                guard let viewController = notification.object as? SyncSettingsViewController else {
                    return true
                }
                return viewController !== self
            }
            .receive(on: DispatchQueue.main)
            .sink { _ in
                viewModel.isUnifiedFavoritesEnabled = appSettings.favoritesDisplayMode.isDisplayUnified
            }
            .store(in: &cancellables)
    }

    private func setUpSyncPaused(_ viewModel: SyncSettingsViewModel, syncPausedStateManager: any SyncPausedStateManaging) {
        updateSyncPausedState(viewModel, syncPausedStateManager: syncPausedStateManager)
        syncPausedStateManager.syncPausedChangedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateSyncPausedState(viewModel, syncPausedStateManager: syncPausedStateManager)
            }
            .store(in: &cancellables)
    }

    private func updateSyncPausedState(_ viewModel: SyncSettingsViewModel, syncPausedStateManager: any SyncPausedStateManaging) {
        viewModel.isSyncBookmarksPaused = syncPausedStateManager.isSyncBookmarksPaused
        viewModel.isSyncCredentialsPaused = syncPausedStateManager.isSyncCredentialsPaused
        viewModel.isSyncCreditCardsPaused = syncPausedStateManager.isSyncCreditCardsPaused
        viewModel.isSyncPaused = syncPausedStateManager.isSyncPaused
    }

    private func setUpSyncInvalidObjectsInfo(_ viewModel: SyncSettingsViewModel) {
        syncService.isSyncInProgressPublisher
            .removeDuplicates()
            .filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateInvalidObjects(viewModel)
            }
            .store(in: &cancellables)
    }

    private func setUpSyncMigrationProgress(_ viewModel: SyncSettingsViewModel) {
        guard ProcessInfo.isRunningUITests,
              ProcessInfo.processInfo.environment["SYNC_TEST_ENABLE_MIGRATION_FLOWS"] == "true" else { return }

        viewModel.isSyncInProgress = syncService.isSyncInProgress
        syncService.isSyncInProgressPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isSyncInProgress in
                if isSyncInProgress && !viewModel.hasCompletedSyncOperation {
                    self?.didCompleteSyncMigrationOperationSuccessfully = false
                    viewModel.hasCompletedSyncOperation = false
                }
                viewModel.isSyncInProgress = isSyncInProgress
            }
            .store(in: &cancellables)

        syncBookmarksAdapter.syncDidCompletePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                viewModel.hasSyncedBookmarks = true
                self?.updateSyncMigrationCompletion(viewModel)
            }
            .store(in: &cancellables)
        syncCredentialsAdapter.syncDidCompletePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                viewModel.hasSyncedCredentials = true
                self?.updateSyncMigrationCompletion(viewModel)
            }
            .store(in: &cancellables)
        syncCreditCardsAdapter?.syncDidCompletePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                viewModel.hasSyncedCreditCards = true
                self?.updateSyncMigrationCompletion(viewModel)
            }
            .store(in: &cancellables)

        syncService.syncOperationResultPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] result in
                guard let self else { return }
                if case .success = result {
                    self.didCompleteSyncMigrationOperationSuccessfully = true
                } else if !viewModel.hasCompletedSyncOperation {
                    self.didCompleteSyncMigrationOperationSuccessfully = false
                    viewModel.hasCompletedSyncOperation = false
                }
                self.updateSyncMigrationCompletion(viewModel)
            }
            .store(in: &cancellables)
    }

    private func updateSyncMigrationCompletion(_ viewModel: SyncSettingsViewModel) {
        guard didCompleteSyncMigrationOperationSuccessfully,
              viewModel.hasSyncedBookmarks,
              viewModel.hasSyncedCredentials,
              viewModel.hasSyncedCreditCards else { return }
        viewModel.hasCompletedSyncOperation = true
    }

    private func updateInvalidObjects(_ viewModel: SyncSettingsViewModel) {
        viewModel.invalidBookmarksTitles = syncBookmarksAdapter.provider?
            .fetchDescriptionsForObjectsThatFailedValidation()
            .map { $0.truncated(to: 15, position: .tail) } ?? []

        let invalidCredentialsObjects: [String] = (try? syncCredentialsAdapter.provider?.fetchDescriptionsForObjectsThatFailedValidation()) ?? []
        viewModel.invalidCredentialsTitles = invalidCredentialsObjects.map({ $0.truncated(to: 15, position: .tail) })

        let invalidCreditCardObjects: [String] = (try? syncCreditCardsAdapter?.provider?.fetchDescriptionsForObjectsThatFailedValidation()) ?? []
        viewModel.invalidCreditCardsTitles = invalidCreditCardObjects
    }


    override func viewDidLoad() {
        super.viewDidLoad()
        decorate()
        startSyncWithAnotherDeviceIfNecessary()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshAutoRestoreDecisionState()
        syncService.scheduler.requestSyncImmediately()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        pixelFiring?.fire(Pixel.Event.settingsSyncOpen, options: .parameters([
            "is_enabled": isSyncEnabled ? "1" : "0",
            PixelParameters.uiVersion: syncUIVersion,
            PixelParameters.source: hasHandledFirstAppearance ? "other" : settingsLaunchSource
        ]))

        startPairingIfNecessary()

        if !hasHandledFirstAppearance {
            hasHandledFirstAppearance = true
            startPairingFromSourceIfNecessary()
        }
    }

    func updateOptions() {
        syncService.scheduler.requestSyncImmediately()
    }

    func refreshAutoRestoreDecisionState() {
        viewModel.refreshAutoRestoreDecisionState()
    }

    func refreshForState(_ authState: SyncAuthState) {
        viewModel.isSyncEnabled = authState != .inactive
        if authState == .inactive {
            didCompleteSyncMigrationOperationSuccessfully = false
            viewModel.isSyncInProgress = false
            viewModel.hasSyncedBookmarks = false
            viewModel.hasSyncedCredentials = false
            viewModel.hasSyncedCreditCards = false
            viewModel.hasCompletedSyncOperation = false
        } else {
            // Sync auto restore completion is inferred when auth transitions away from `.inactive`,
            // so dismiss the recovering sheet if it is still visible at that point.
            dismissRecoveringDataViewIfPresented()
            viewModel.syncEnabled(recoveryCode: recoveryCode)
            refreshDevices()
        }
    }

    func dismissPresentedViewController(completion: (() -> Void)? = nil) {
        viewModel.isRecoverSyncedDataSheetVisible = false
        guard let presentingViewController = navigationController,
              let presentedViewController = presentingViewController.presentedViewController,
              !(presentedViewController is SyncSettingsViewController) else {
            completion?()
            return
        }
        guard !presentedViewController.isBeingDismissed else {
            if let transitionCoordinator = presentedViewController.transitionCoordinator {
                transitionCoordinator.animate(alongsideTransition: nil) { _ in completion?() }
            } else {
                completion?()
            }
            return
        }
        presentingViewController.dismiss(animated: true, completion: completion)
    }

    @MainActor
    func dismissPresentedViewController() async {
        await withCheckedContinuation { continuation in
            dismissPresentedViewController {
                continuation.resume()
            }
        }
    }

    func refreshDevices(clearDevices: Bool = true) {
        guard syncService.authState != .inactive else { return }

        Task { @MainActor in
            if clearDevices {
                viewModel.devices = []
            }

            do {
                let devices = try await syncService.fetchDevices()
                mapDevices(devices)
            } catch {
                // Not displaying error since there is the spinner and it is called every few seconds
                Logger.sync.error("Error: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func mapDevices(_ devices: [RegisteredDevice]) {
        viewModel.devices = devices.map {
            .init(id: $0.id,
                  name: $0.name,
                  type: $0.type,
                  credentialId: $0.credentialId,
                  isThisDevice: $0.id == syncService.account?.deviceId)
        }.sorted(by: { lhs, _ in
            lhs.isThisDevice
        })
        syncPromoStorage.syncedDevicesCount = devices.count
        NotificationCenter.default.post(name: .syncDevicesUpdate, object: self, userInfo: [AttributedMetricNotificationParameter.syncCount.rawValue: devices.count])
    }

    func startPairingIfNecessary() {
        if let pairingInfo {
            captureStartingSyncAccount()
            if pairingInfo.isPairingV2 {
                startDeepLinkSyncSetupAttempt(flowVersion: syncSetupFlowVersion)
                startPairingV2DeepLink(pairingInfo)
            } else if isLegacyExchangeDeepLink(pairingInfo) {
                startDeepLinkSyncSetupAttempt(flowVersion: .v1)
                askForPairingConfirmation(deviceName: pairingInfo.deviceName)
            } else {
                startDeepLinkSyncSetupAttempt(flowVersion: syncSetupFlowVersion)
                // URL-based Sync setup should only accepts legacy v1 exchange codes.
                self.pairingInfo = nil
                syncSetupAttemptTracker.end(with: .unableToRecognizeCode, underlyingError: nil)
            }
        }
    }

    private func isLegacyExchangeDeepLink(_ pairingInfo: PairingInfo) -> Bool {
        guard let syncCode = try? SyncCode.decodeBase64String(pairingInfo.base64Code) else {
            return false
        }
        return syncCode.exchangeKey != nil
    }

    private func startSyncWithAnotherDeviceIfNecessary() {
        guard let source, syncService.authState == .inactive else {
            return
        }
        switch source {
        case SourceConstants.startSyncFlow:
            viewModel.beginPairingFlow()
        case SourceConstants.aiChatPromotion:
            viewModel.enableSyncToggleTapped()
        case SourceConstants.bookmarksPromotion, SourceConstants.passwordsPromotion:
            viewModel.enableSyncToggleTapped()
        default:
            break
        }
    }

    private func startPairingFromSourceIfNecessary() {
        guard let source else { return }
        switch source {
        case SourceConstants.pairingFromDuckCom, SourceConstants.pairingFromDuckAI:
            viewModel.beginPairingFlow()
        case SourceConstants.bookmarksAnotherDevicePromotion, SourceConstants.passwordsAnotherDevicePromotion:
            guard syncService.authState != .inactive else { return }
            viewModel.beginPairingFlow()
        default:
            break
        }
    }

    private func askForAuthThenStartPairing() {
        guard let pairingInfo = self.pairingInfo else { return }
        Task {
            do {
                try await authenticateUserForDeepLink()
                await connectionController.startPairingMode(pairingInfo)
            }
        }
        self.pairingInfo = nil
    }

    private func authenticateUserForDeepLink() async throws {
        let isPromptNeeded = isUserAuthenticationPromptNeeded
        if isPromptNeeded {
            syncSetupDeviceAuthWillAppear()
        }
        do {
            try await authenticateUser()
            syncSetupDeviceAuthPassed(withinGracePeriod: !isPromptNeeded)
            if isPromptNeeded {
                fireSyncSetupPixel(event: .authenticationResult(.succeeded, source: .deepLink))
            }
        } catch {
            if isPromptNeeded {
                let result: SyncSettingsViewModel.SetupAuthenticationResult
                switch error as? SyncSettingsViewModel.UserAuthenticationError {
                case .authUnavailable: result = .unconfigured
                case .authFailed, nil: result = .failed
                }
                fireSyncSetupPixel(event: .authenticationResult(result, source: .deepLink))
            }
            throw error
        }
    }

    private func startPairingV2DeepLink(_ pairingInfo: PairingInfo) {
        self.pairingInfo = nil

        Task {
            do {
                try await authenticateUserForDeepLink()
            } catch {
                return
            }

            PixelKit.fire(Pixel.Event.syncSetupDeepLinkFlowStarted, options: .parameters(uiVersionParameters))

            await connectionController.syncCodeEntered(
                code: pairingInfo.base64Code,
                canScanLegacyURLBarcodes: featureFlagger.isFeatureOn(.canScanUrlBasedSyncSetupBarcodes),
                codeSource: .deepLink)
        }
    }

    func askForPairingConfirmation(deviceName: String) {
        let alert = UIAlertController(title: UserText.syncAlertSyncNewDeviceTitle,
                                      message: UserText.syncAlertSyncNewDeviceMessage(deviceName),
                                      preferredStyle: .alert)
        let cancelAction = UIAlertAction(title: UserText.actionCancel, style: .cancel) { [weak self] _ in
            self?.handlePairingCancellation()
        }
        let confirmAction = UIAlertAction(title: UserText.syncAlertSyncNewDeviceButton, style: .default) { [weak self] _ in
            self?.handlePairingConfirmation()
        }
        alert.addAction(cancelAction)
        alert.addAction(confirmAction)
        syncSetupAttemptTracker.recordStep(.confirmationScreen)
        self.present(alert, animated: true)
    }

    func handlePairingConfirmation() {
        syncSetupAttemptTracker.recordStep(.syncConfirmation)
        askForAuthThenStartPairing()
        PixelKit.fire(Pixel.Event.syncSetupDeepLinkFlowStarted,
                      options: .parameters(uiVersionParameters))
    }

    func handlePairingCancellation() {
        pairingInfo = nil
        syncSetupAttemptTracker.end(.syncConfirmationDenied)
        PixelKit.fire(Pixel.Event.syncSetupDeepLinkFlowAbandoned,
                      options: .parameters(uiVersionParameters))
    }
}

extension SyncSettingsViewController: ScanOrPasteCodeViewModelDelegate {

    var pasteboardString: String? {
        SyncUITestRecoveryCodeStore.isEnabled ? SyncUITestRecoveryCodeStore.recoveryCode : UIPasteboard.general.string
    }

    func endConnectMode() {
        Task {
            await connectionController.cancel()
        }
    }

    func loginAndShowDeviceConnected(recoveryKey: SyncCode.RecoveryKey) async throws {
        let registeredDevices = try await syncService.login(recoveryKey, deviceName: deviceName, deviceType: deviceType)
        mapDevices(registeredDevices)
        PixelKit.fire(Pixel.Event.syncLogin, options: .parameters(sourcePixelParameters))
        presentSuccessScreen(destination: codeCollectionIntent == .recoverData ? .recovery : .newlySyncing)
    }

    var isPresentingConnectingSheet: Bool {
        viewModel.connectingSheetPhase != nil
    }

    func presentSuccessScreen(destination: SyncSettingsViewModel.SuccessDestination) {
        enableAutoRestoreByDefaultIfNeeded()
        refreshAutoRestoreDecisionState()
        viewModel.showSuccess(recoveryCode: recoveryCode, destination: destination)
    }

    func captureStartingSyncAccount() {
        switch syncService.authState {
        case .active, .addingNewDevice:
            startingSyncAccountUserId = syncService.account?.userId
        case .initializing, .inactive:
            startingSyncAccountUserId = nil
        }
    }

    private func successDestinationForFlow(isRecovery: Bool = false) -> SyncSettingsViewModel.SuccessDestination {
        if isRecovery {
            return .recovery
        }
        if let startingSyncAccountUserId,
           startingSyncAccountUserId == syncService.account?.userId {
            return .alreadySyncing
        }
        return .newlySyncing
    }

    func syncCodeEntered(code: String, source: CodeEntrySource) async -> Bool {
        let codeSource: SyncCodeSource
        switch source {
        case .pastedCode:
            codeSource = .pastedCode
        case .qrCode:
            codeSource = .qrCode
        }

        return await connectionController.syncCodeEntered(code: code, canScanLegacyURLBarcodes: featureFlagger.isFeatureOn(.canScanUrlBasedSyncSetupBarcodes), codeSource: codeSource)
    }

    func enableAutoRestoreByDefaultIfNeeded() {
        guard syncAutoRestoreHandler.isAutoRestoreFeatureEnabled,
              syncAutoRestoreHandler.existingDecision() == nil else { return }
        try? syncAutoRestoreHandler.persistDecision(true)
        refreshAutoRestoreDecisionState()
    }

    func codeCollectionCancelled(source: CodeCollectionSource) {
        assert(navigationController?.visibleViewController is UIHostingController<ScanQRCodeView>)
        endCodeCollection(source: source)
    }

    func endCodeCollection(source: CodeCollectionSource) {
        needsPreservedAccountCleanupBeforeServerOperation = false
        autoRestorePromptSource = nil
        syncSetupAttemptTracker.end(.userClosed)
        dismissPresentedViewController()
        endConnectMode()
        PixelKit.fire(Pixel.Event.syncSetupEndedAbandoned,
                      options: .parameters(syncSetupPixelParameters(setupSource: SyncSetupSource(codeCollectionSource: source),
                                                                      reason: SyncSetupPixelValue.scanningCancelled)))
    }

    func gotoSettings() {
        if let appSettings = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(appSettings)
        }
    }
}

extension SyncSettingsViewController: SyncConnectionControllerDelegate {

    func controllerDidCompleteAccountConnection(shouldShowSyncEnabled _: Bool, setupSource: SyncSetupSource, codeSource: SyncCodeSource) {
        sendSetupEndedSuccessfullyPixel(setupSource: setupSource, codeSource: codeSource)
        presentSuccessScreen(destination: successDestinationForFlow())
    }

    func controllerDidCreateSyncAccount(shouldShowSyncEnabled _: Bool) {
        PixelKit.fire(Pixel.Event.syncSignupConnect, options: .parameters(sourcePixelParameters))

        viewModel.syncEnabled(recoveryCode: recoveryCode)
    }
    
    func controllerWillBeginTransmittingRecoveryKey() async {
        await dismissPresentedViewController()
        viewModel.connectingSheetPhase = .connecting(isRecovery: codeCollectionIntent == .recoverData)
    }

    func controllerDidUpdatePairingV2JoinStatus(_ status: PairingV2JoinStatus) {
        guard isPresentingConnectingSheet else { return }
        switch status {
        case .waiting:
            if case .waitingForOtherDevice = viewModel.connectingSheetPhase {
                viewModel.connectingSheetPhase = .connecting(isRecovery: codeCollectionIntent == .recoverData)
            }
        case .unknown:
            viewModel.connectingSheetPhase = .waitingForOtherDevice
        }
    }

    func controllerDidSendPairingV2JoinReport(_ report: PairingV2JoinReport) {
        pixelFiring?.fire(SyncJoinReportPixel(report: report), frequency: .dailyAndCount)
    }
    
    private func waitForDevicesToChange(then action: @escaping (SyncSettingsViewController) -> Void) {
        viewModel.$devices
            .removeDuplicates()
            .dropFirst()
            .prefix(1)
            .sink { [weak self] _ in
                guard let self else { return }
                action(self)
            }.store(in: &cancellables)
    }

    func controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: Bool) {
        let parameters = syncSetupPixelParameters(setupSource: .exchange,
                                                  path: SyncSetupPixelValue.pairing,
                                                  peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                  myRole: SyncSetupPixelValue.host)
        PixelKit.fire(Pixel.Event.syncSetupEndedSuccessful,
                      options: .parameters(parameters))
        pairingV2PeerKind = nil
        let presentResult: (SyncSettingsViewController) -> Void = { $0.presentSuccessScreen(destination: $0.successDestinationForFlow()) }
        if shouldWaitForDevicesToChange {
            waitForDevicesToChange(then: presentResult)
        } else {
            presentResult(self)
        }
    }
    
    func controllerDidReceiveRecoveryKey() {
        dismissPresentedViewController { [weak self] in
            guard let self, self.viewModel.connectingSheetPhase == nil else { return }
            self.viewModel.connectingSheetPhase = .connecting(isRecovery: self.codeCollectionIntent == .recoverData)
        }
    }
    
    func controllerDidRecognizeCode(setupSource: SyncSetupSource, codeSource: SyncCodeSource, codeVersion: SyncSetupCodeVersion) async {
        pairingV2JoinerCodeSource = codeVersion == .v2 && setupSource == .exchange ? codeSource : nil
        sendCodeRecognisedPixel(setupSource: setupSource, codeSource: codeSource, codeVersion: codeVersion)
        await dismissPresentedViewController()
        viewModel.connectingSheetPhase = .connecting(isRecovery: codeCollectionIntent == .recoverData)
    }

    func controllerWillPerformServerSyncOperation(setupRole _: SyncSetupRole) async -> Bool {
        await performDeferredPreservedAccountCleanupIfNeeded()
    }

    @discardableResult
    func controllerDidFindTwoAccountsDuringRecovery(_ recoveryKey: SyncCode.RecoveryKey,
                                                    setupRole: SyncSetupRole,
                                                    shouldPromptBeforeSwitchingAccounts: Bool,
                                                    shouldDeferEndingFlow _: Bool = false) async -> Bool {
        // The connecting sheet owns the completion prompt.
        if shouldPromptBeforeSwitchingAccounts && viewModel.devices.count > 1 {
            promptToSwitchAccounts(recoveryKey: recoveryKey)
            return false
        } else {
            return await switchAccounts(recoveryKey: recoveryKey,
                                        loginFailureFallback: shouldPromptBeforeSwitchingAccounts ? .failedToLogIn : .transportFailure)
        }
    }
    
    func controllerDidCompleteLogin(registeredDevices: [RegisteredDevice], isRecovery _: Bool, setupRole: SyncSetupRole) {
        mapDevices(registeredDevices)
        PixelKit.fire(Pixel.Event.syncLogin, options: .parameters(sourcePixelParameters))
        if case .receiver(.recovery, _) = setupRole {
            Task {
                await connectionController.cancel()
            }
        }
        let isRecovery = codeCollectionIntent == .recoverData
        let destination = successDestinationForFlow(isRecovery: isRecovery)
        presentSuccessScreen(destination: destination)
        guard case .receiver(let syncSetupSource, let syncCodeSource) = setupRole else {
            // .sharer reaches here only via the connect flow (exchange-sharer terminates in controllerDidFinishTransmittingRecoveryKey).
            let parameters = syncSetupPixelParameters(setupSource: .connect,
                                                      path: SyncSetupPixelValue.pairing,
                                                      peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                      myRole: SyncSetupPixelValue.joiner)
            PixelKit.fire(Pixel.Event.syncSetupEndedSuccessful,
                          options: .parameters(parameters))
            pairingV2PeerKind = nil
            return
        }

        sendSetupEndedSuccessfullyPixel(setupSource: syncSetupSource, codeSource: syncCodeSource)
    }

    func controllerDidCompletePairingWithAlreadyConnectedAccount(setupRole: SyncSetupRole) {
        syncSetupAttemptTracker.end(.alreadyPaired)
        sendSetupEndedFailedPixel(setupRole: setupRole, reason: SyncSetupPixelValue.alreadyPaired)
        Task { @MainActor in
            await handleError(.alreadyPairedWithAccount, error: nil, event: nil)
        }
    }
    
    func controllerDidError(_ error: SyncConnectionError, underlyingError: (any Error)?, setupRole: SyncSetupRole) async {
        syncSetupAttemptTracker.end(with: error, underlyingError: underlyingError)
        switch error {
        case .unableToRecognizeCode, .unreadablePairingMessage:
            sendCodeParsingFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await handleError(.unableToRecognizeCode, error: underlyingError, event: nil)
        case .updateRequired:
            sendCodeParsingFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await handleError(.updateRequired, error: nil, event: nil)
        case .unsupportedThirdPartyRecoveryCode:
            sendCodeParsingFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await handleError(.unsupportedThirdPartyRecoveryCode, error: nil, event: nil)
        case .thirdPartyAccountAlreadyUpgraded:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await handleError(.thirdPartyAccountAlreadyUpgraded, error: nil, event: nil)
        case .syncCancelledFromOtherDevice:
            sendSyncConfirmationDeniedSetupEndedAbandonedPixel(setupRole: setupRole)
            await handleError(.syncCancelledFromOtherDevice, error: nil, event: nil)
        case .failedToFetchPublicKey,
                .failedToFetchConnectRecoveryKey,
                .failedToLogIn,
                .failedToTransmitExchangeKey,
                .failedToFetchExchangeRecoveryKey,
                .failedToTransmitConnectRecoveryKey:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await handleError(.unableToSyncWithDevice, error: underlyingError, event: .syncLoginError)
        case .failedToTransmitExchangeRecoveryKey:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await handleError(.unableToSyncWithDevice, error: underlyingError, event: .syncLoginError)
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
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason, pairingV2FailureContext: error.pairingV2FailureContext)
            await handleError(.unableToSyncWithDevice, error: underlyingError, event: .syncLoginError)
        case .failedToCreateAccount:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await handleError(.unableToSyncWithDevice, error: underlyingError, event: .syncSignupError)
        case .accountCreationFailed:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await handleError(.unableToSyncWithDevice, error: underlyingError, event: .syncSignupError)
        case .pollingForRecoveryKeyTimedOut:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason)
            await dismissPresentedViewController()
            handleRecoveryKeyPollingTimeout(setupRole: setupRole)
            await handleError(.unableToSyncWithDevice, error: underlyingError, event: nil)
        case .pairingV2SessionTimedOut:
            sendSetupEndedFailedPixel(setupRole: setupRole, reason: error.syncSetupFailureReason, timeoutStage: error.syncSetupTimeoutStage)
            await dismissPresentedViewController()
            handleRecoveryKeyPollingTimeout(setupRole: setupRole)
            await handleError(.unableToSyncWithDevice, error: underlyingError, event: nil)
        }

    }

    func sendCodeRecognisedPixel(setupSource: SyncSetupSource, codeSource: SyncCodeSource, codeVersion: SyncSetupCodeVersion) {
        guard setupSource != .unknown else { return }
        var parameters = syncSetupPixelParameters(setupSource: setupSource, codeType: setupSource.syncSetupCodeType, codeVersion: codeVersion.rawValue)
        switch codeSource {
        case .qrCode:
            parameters[SyncCameraPermissionPixelValue.parameterKey] = scanScreenCameraPermission?.rawValue
            pixelFiring?.fire(Pixel.Event.syncSetupBarcodeScannerSuccess, options: .parameters(parameters))
        case .pastedCode:
            pixelFiring?.fire(Pixel.Event.syncSetupManualCodeEnteredSuccess, options: .parameters(parameters))
        case .deepLink:
            break
        }
    }

    private func sendCodeParsingFailedPixel(setupRole: SyncSetupRole, reason: String?) {
        guard case .receiver(let setupSource, let codeSource) = setupRole else {
            return
        }
        let parameters = syncSetupPixelParameters(setupSource: setupSource, reason: reason)

        switch codeSource {
        case .qrCode:
            PixelKit.fire(Pixel.Event.syncSetupBarcodeScannerFailed, options: .parameters(parameters))
        case .pastedCode:
            PixelKit.fire(Pixel.Event.syncSetupManualCodeEnteredFailed, options: .parameters(parameters))
        case .deepLink:
            break
        }
    }

    private func sendSetupEndedSuccessfullyPixel(setupSource: SyncSetupSource, codeSource: SyncCodeSource) {
        guard setupSource != .unknown else { return }
        let parameters = syncSetupPixelParameters(setupSource: setupSource,
                                                  path: setupSource.syncSetupPath,
                                                  peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                  myRole: setupSource.syncSetupMyRole)
        switch codeSource {
        case .pastedCode, .qrCode:
            PixelKit.fire(Pixel.Event.syncSetupEndedSuccessful, options: .parameters(parameters))
            pairingV2PeerKind = nil
        case .deepLink:
            PixelKit.fire(Pixel.Event.syncSetupDeepLinkFlowSuccess,
                          options: .parameters(uiVersionParameters))
        }
    }

    private func sendSetupEndedFailedPixel(setupRole: SyncSetupRole,
                                           reason: String?,
                                           timeoutStage: String? = nil,
                                           pairingV2FailureContext: PairingV2FailureContext? = nil) {
        PixelKit.fire(Pixel.Event.syncSetupEndedFailed,
                      options: .parameters(syncSetupPixelParameters(setupRole: setupRole,
                                                                      reason: reason,
                                                                      timeoutStage: timeoutStage,
                                                                      pairingV2FailureContext: pairingV2FailureContext)))
        pairingV2PeerKind = nil
    }

    private func sendSetupEndedFailedPixel(setupSource: SyncSetupSource,
                                           myRole: String?,
                                           reason: String?,
                                           pairingV2FailureContext: PairingV2FailureContext) {
        PixelKit.fire(Pixel.Event.syncSetupEndedFailed,
                      options: .parameters(syncSetupPixelParameters(setupSource: setupSource,
                                                                      path: setupSource.syncSetupPath,
                                                                      reason: reason,
                                                                      peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                                                      myRole: myRole,
                                                                      pairingV2FailureContext: pairingV2FailureContext)))
        pairingV2PeerKind = nil
    }

    func sendPairingV2PresenterStartFailurePixelIfNeeded(_ error: Error, setupSource: SyncSetupSource) {
        guard let operationFailure = error as? PairingV2OperationFailure else {
            return
        }
        let connectionError = SyncConnectionError.pairingV2OperationFailure(operationFailure.context)
        let myRole: String?
        switch setupSource {
        case .exchange:
            myRole = SyncSetupPixelValue.host
        case .connect:
            myRole = SyncSetupPixelValue.joiner
        case .recovery, .unknown:
            myRole = nil
        }
        sendSetupEndedFailedPixel(setupSource: setupSource,
                                  myRole: myRole,
                                  reason: connectionError.syncSetupFailureReason,
                                  pairingV2FailureContext: operationFailure.context)
    }

    private func sendSetupEndedAbandonedPixel(setupRole: SyncSetupRole, reason: String?) {
        let parameters: [String: String]
        switch setupRole {
        case .receiver(let setupSource, _):
            parameters = syncSetupPixelParameters(setupSource: setupSource, reason: reason)
        case .sharer:
            parameters = syncSetupPixelParameters(setupSource: .exchange, reason: reason)
        }
        PixelKit.fire(Pixel.Event.syncSetupEndedAbandoned,
                      options: .parameters(parameters))
        pairingV2PeerKind = nil
    }

    func sendSyncConfirmationDeniedSetupEndedAbandonedPixel(setupRole: SyncSetupRole) {
        sendSetupEndedAbandonedPixel(setupRole: setupRole, reason: SyncSetupPixelValue.syncConfirmationDenied)
        sendSyncConfirmationDeniedDeepLinkFlowAbandonedPixelIfNeeded(setupRole: setupRole)
    }

    private func sendSyncConfirmationDeniedDeepLinkFlowAbandonedPixelIfNeeded(setupRole: SyncSetupRole) {
        guard case .receiver(_, .deepLink) = setupRole else {
            return
        }
        PixelKit.fire(Pixel.Event.syncSetupDeepLinkFlowAbandoned,
                      options: .parameters(uiVersionParameters))
    }

    private func syncSetupPixelParameters(setupRole: SyncSetupRole,
                                          reason: String?,
                                          timeoutStage: String? = nil,
                                          pairingV2FailureContext: PairingV2FailureContext? = nil) -> [String: String] {
        switch setupRole {
        case .receiver(let setupSource, _):
            return syncSetupPixelParameters(setupSource: setupSource,
                                            path: setupSource.syncSetupPath,
                                            reason: reason,
                                            timeoutStage: timeoutStage,
                                            peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                            myRole: setupSource.syncSetupMyRole,
                                            pairingV2FailureContext: pairingV2FailureContext)
        case .sharer:
            return syncSetupPixelParameters(setupSource: .exchange,
                                            path: SyncSetupPixelValue.pairing,
                                            reason: reason,
                                            timeoutStage: timeoutStage,
                                            peerKind: pairingV2PeerKind?.syncSetupPeerKind,
                                            myRole: SyncSetupPixelValue.host,
                                            pairingV2FailureContext: pairingV2FailureContext)
        }
    }

    private func syncSetupPixelParameters(setupSource: SyncSetupSource,
                                          codeType: String? = nil,
                                          codeVersion: String? = nil,
                                          path: String? = nil,
                                          flowVersion: String? = nil,
                                          reason: String? = nil,
                                          timeoutStage: String? = nil,
                                          peerKind: String? = nil,
                                          myRole: String? = nil,
                                          pairingV2FailureContext: PairingV2FailureContext? = nil) -> [String: String] {
        var parameters = [PixelParameters.source: classicPixelSource ?? setupSource.rawValue]
        parameters[PixelParameters.uiVersion] = syncUIVersion
        parameters[SyncSetupPixelParameter.myKind] = SyncSetupPixelValue.ddg
        parameters[SyncSetupPixelParameter.codeType] = codeType
        parameters[SyncSetupPixelParameter.codeVersion] = codeVersion
        parameters[SyncSetupPixelParameter.path] = path
        parameters[SyncSetupPixelParameter.flowVersion] = flowVersion ?? syncSetupPixelFlowVersion
        parameters[SyncSetupPixelParameter.reason] = reason
        parameters[SyncSetupPixelParameter.timeoutStage] = timeoutStage
        parameters[SyncSetupPixelParameter.peerKind] = peerKind
        parameters[SyncSetupPixelParameter.myRole] = myRole
        parameters[SyncSetupPixelParameter.pairingFailureStage] = pairingV2FailureContext?.stage.rawValue
        parameters[SyncSetupPixelParameter.pairingFailureKind] = pairingV2FailureContext?.kind?.rawValue
        return parameters
    }

    func fireBarcodeCodeCopiedPixel(for code: String, sourceHint: CodeCollectionSource?) {
        if let url = URL(string: code), PairingInfo.isPairingV2URL(url) {
            let source = sourceHint.map(SyncSetupSource.init(codeCollectionSource:)) ?? .exchange
            PixelKit.fire(Pixel.Event.syncSetupBarcodeCodeCopied,
                          options: .parameters(syncSetupPixelParameters(setupSource: source,
                                                                          codeType: SyncSetupPixelValue.linking)))
            return
        }

        guard let decoded = try? SyncCode.decodeBase64String(code) else { return }
        let source: SyncSetupSource
        if decoded.connect != nil {
            source = .connect
        } else if decoded.exchangeKey != nil {
            source = .exchange
        } else {
            return
        }
        PixelKit.fire(Pixel.Event.syncSetupBarcodeCodeCopied,
                      options: .parameters(syncSetupPixelParameters(setupSource: source,
                                                                      codeType: source.syncSetupCodeType)))
    }

    private func handleRecoveryKeyPollingTimeout(setupRole: SyncSetupRole) {
        guard case .receiver(_, let codeSource) = setupRole else {
            return
        }
        guard case .deepLink = codeSource else {
            return
        }
        PixelKit.fire(Pixel.Event.syncSetupDeepLinkFlowTimeout,
                      options: .parameters(uiVersionParameters))
    }
}

extension SyncSettingsViewController {

    private func decorate() {
        let theme = ThemeManager.shared.currentTheme
        view.backgroundColor = theme.backgroundColor

        decorateNavigationBar()

    }

}

private enum SyncSetupPixelParameter {
    static let flowVersion = "flow_version"
    static let myKind = "my_kind"
    static let codeType = "code_type"
    static let codeVersion = "code_version"
    static let path = "path"
    static let reason = "reason"
    static let timeoutStage = "timeout_stage"
    static let peerKind = "peer_kind"
    static let myRole = "my_role"
    static let pairingFailureStage = "pairing_failure_stage"
    static let pairingFailureKind = "pairing_failure_kind"
}

private enum SyncSetupPixelValue {
    static let ddg = "ddg"
    static let recovery = "recovery"
    static let pairing = "pairing"
    static let linking = "linking"
    static let scanningCancelled = "scanning_cancelled"
    static let syncConfirmationDenied = "sync_confirmation_denied"
    static let alreadyPaired = "already_paired"
    static let host = "host"
    static let joiner = "joiner"
}

private extension SyncSetupSource {

    init(codeCollectionSource: CodeCollectionSource) {
        switch codeCollectionSource {
        case .connect:
            self = .connect
        case .exchange:
            self = .exchange
        case .recovery:
            self = .recovery
        }
    }

    var syncSetupCodeType: String? {
        switch self {
        case .recovery:
            return SyncSetupPixelValue.recovery
        case .exchange, .connect:
            return SyncSetupPixelValue.linking
        case .unknown:
            return nil
        }
    }

    var syncSetupPath: String? {
        switch self {
        case .recovery:
            return SyncSetupPixelValue.recovery
        case .exchange, .connect:
            return SyncSetupPixelValue.pairing
        case .unknown:
            return nil
        }
    }

    var syncSetupMyRole: String? {
        switch self {
        case .connect:
            return SyncSetupPixelValue.host
        case .exchange:
            return SyncSetupPixelValue.joiner
        case .recovery, .unknown:
            return nil
        }
    }
}

private extension PairingV2DeviceKind {

    var syncSetupPeerKind: String {
        rawValue
    }
}
