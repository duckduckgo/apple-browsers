//
//  SyncPreferences.swift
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
import DDGSync
import Combine
import CombineExtensions
import Common
import FoundationExtensions
import SystemConfiguration
import SyncUI_macOS
import SwiftUI
import PDFKit
import DDGNavigation
import PixelKit
import os.log
import PrivacyConfig

extension SyncDevice {
    init(_ account: SyncAccount) {
        self.init(kind: .current, name: account.deviceName, id: account.deviceId)
    }

    // Keep aligned with the RegisteredDeviceMapper placeholder type for undecryptable devices.
    private static let unknownDeviceType = "unknown"
    private static let tabletDeviceType = "tablet"
    private static let desktopDeviceType = "desktop"

    init(_ device: RegisteredDevice) {
        let kind: Kind
        if device.credentialId == SyncCredentialID.thirdParty {
            kind = .thirdParty
        } else if device.type == Self.tabletDeviceType {
            kind = .tablet
        } else if device.type == Self.unknownDeviceType {
            kind = .unknown
        } else {
            kind = device.type == Self.desktopDeviceType ? .desktop : .mobile
        }
        self.init(kind: kind, name: device.name, id: device.id)
    }
}

extension DeviceActivityEntry {
    init(_ event: SyncAuditLogEvent) {
        let action: Action = switch event.kind {
        case .synced: .synced
        case .removed: .removed
        }
        self.init(id: event.id, device: SyncDevice(event.device), date: event.occurredAt, action: action)
    }
}

/// View model for sync preferences and device management.
///
/// Manages sync-related preferences, device lists, sync feature flags, and coordinates
/// various sync operations. Acts as the main interface between the sync preferences UI
/// and the underlying sync services.
@MainActor
final class SyncPreferences: ObservableObject, SyncUI_macOS.ManagementViewModel {
    @Published var devices: [SyncDevice] = [] {
        didSet {
            syncBookmarksAdapter.isEligibleForFaviconsFetcherOnboarding = devices.count > 1
        }
    }

    /// Refreshes the list of connected sync devices
    func refreshDevices() {
        syncSettingsHandler.refreshDevices()
    }

    var syncPausedTitle: String? {
        return syncPausedStateManager.syncPausedMessageData?.title
    }

    var syncPausedMessage: String? {
        return syncPausedStateManager.syncPausedMessageData?.description
    }

    var syncPausedButtonTitle: String? {
        return syncPausedStateManager.syncPausedMessageData?.buttonTitle
    }

    var syncPausedButtonAction: (() -> Void)? {
        return syncPausedStateManager.syncPausedMessageData?.action
    }

    var syncBookmarksPausedTitle: String? {
        return syncPausedStateManager.syncBookmarksPausedMessageData?.title
    }

    var syncBookmarksPausedMessage: String? {
        return syncPausedStateManager.syncBookmarksPausedMessageData?.description
    }

    var syncBookmarksPausedButtonTitle: String? {
        return syncPausedStateManager.syncBookmarksPausedMessageData?.buttonTitle
    }

    var syncBookmarksPausedButtonAction: (() -> Void)? {
        return syncPausedStateManager.syncBookmarksPausedMessageData?.action
    }

    var syncCredentialsPausedTitle: String? {
        return syncPausedStateManager.syncCredentialsPausedMessageData?.title
    }

    var syncCredentialsPausedMessage: String? {
        return syncPausedStateManager.syncCredentialsPausedMessageData?.description
    }

    var syncCredentialsPausedButtonTitle: String? {
        return syncPausedStateManager.syncCredentialsPausedMessageData?.buttonTitle
    }

    var syncCredentialsPausedButtonAction: (() -> Void)? {
        return syncPausedStateManager.syncCredentialsPausedMessageData?.action
    }

    var syncCreditCardsPausedTitle: String? {
        return syncPausedStateManager.syncCreditCardsPausedMessageData?.title
    }

    var syncCreditCardsPausedMessage: String? {
        return syncPausedStateManager.syncCreditCardsPausedMessageData?.description
    }

    var syncCreditCardsPausedButtonTitle: String? {
        return syncPausedStateManager.syncCreditCardsPausedMessageData?.buttonTitle
    }

    var syncCreditCardsPausedButtonAction: (() -> Void)? {
        return syncPausedStateManager.syncCreditCardsPausedMessageData?.action
    }

    var syncIdentitiesPausedTitle: String? {
        return syncPausedStateManager.syncIdentitiesPausedMessageData?.title
    }

    var syncIdentitiesPausedMessage: String? {
        return syncPausedStateManager.syncIdentitiesPausedMessageData?.description
    }

    var syncIdentitiesPausedButtonTitle: String? {
        return syncPausedStateManager.syncIdentitiesPausedMessageData?.buttonTitle
    }

    var syncIdentitiesPausedButtonAction: (() -> Void)? {
        return syncPausedStateManager.syncIdentitiesPausedMessageData?.action
    }

    struct Consts {
        static let syncPausedStateChanged = Notification.Name("com.duckduckgo.app.SyncPausedStateChanged")
    }

    var isSyncEnabled: Bool {
        syncService.account != nil
    }

    @Published var isFaviconsFetchingEnabled: Bool {
        didSet {
            syncBookmarksAdapter.isFaviconsFetchingEnabled = isFaviconsFetchingEnabled
            if isFaviconsFetchingEnabled {
                syncService.scheduler.notifyDataChanged()
            }
        }
    }

    @Published var isUnifiedFavoritesEnabled: Bool {
        didSet {
            appearancePreferences.favoritesDisplayMode = isUnifiedFavoritesEnabled ? .displayUnified(native: .desktop) : .displayNative(.desktop)
            if shouldRequestSyncOnFavoritesOptionChange {
                syncService.scheduler.notifyDataChanged()
            } else {
                shouldRequestSyncOnFavoritesOptionChange = true
            }
        }
    }

    @Published var isSyncPaused: Bool = false
    @Published var isSyncBookmarksPaused: Bool = false
    @Published var isSyncCredentialsPaused: Bool = false
    @Published var isSyncCreditCardsPaused: Bool = false
    @Published var isSyncIdentitiesPaused: Bool = false

    @Published var invalidBookmarksTitles: [String] = []
    @Published var invalidCredentialsTitles: [String] = []
    @Published var invalidCreditCardsTitles: [String] = []
    @Published var invalidIdentitiesTitles: [String] = []

    private var shouldRequestSyncOnFavoritesOptionChange: Bool = true

    @Published var syncFeatureFlags: SyncFeatureFlags {
        didSet {
            updateSyncFeatureFlags(syncFeatureFlags)
        }
    }

    @Published var isDataSyncingAvailable: Bool = true
    @Published var isConnectingDevicesAvailable: Bool = true
    @Published var isAccountCreationAvailable: Bool = true
    @Published var isAccountRecoveryAvailable: Bool = true
    @Published var isAppVersionNotSupported: Bool = true
    @Published var isAIChatSyncEnabled: Bool = false
    @Published var isImprovedPairingFlowEnabled: Bool = false
    @Published private(set) var deviceActivityAccountID: String?
    @Published private(set) var deviceActivityNavigationRequest: UUID?
    @Published private var pendingLoginActivity: [PendingDeviceActivity] = []

    var pendingDeviceActivity: [PendingDeviceActivity] {
        featureFlagger.isFeatureOn(.syncLoginAuditLog) ? pendingLoginActivity : []
    }

    private let syncPausedStateManager: any SyncPausedStateManaging
    let syncSettingsHandler: SyncSettingsViewHandling
    let notificationSettings: SyncNotificationSettingsViewModel
    private let pixelFiring: PixelFiring?
    private let source: SyncSettingsLaunch?

    private func updateSyncFeatureFlags(_ syncFeatureFlags: SyncFeatureFlags) {
        isDataSyncingAvailable = syncFeatureFlags.contains(.dataSyncing)
        isConnectingDevicesAvailable = syncFeatureFlags.contains(.connectFlows)
        isAccountCreationAvailable = syncFeatureFlags.contains(.accountCreation)
        isAccountRecoveryAvailable = syncFeatureFlags.contains(.accountRecovery)
        isAppVersionNotSupported = syncFeatureFlags.unavailableReason == .appVersionNotSupported
    }

    private let syncService: DDGSyncing
    private let syncBookmarksAdapter: SyncBookmarksAdapter
    private let syncCredentialsAdapter: SyncCredentialsAdapter
    private let syncCreditCardsAdapter: SyncCreditCardsAdapter?
    private let syncIdentitiesAdapter: SyncIdentitiesAdapter?
    private let appearancePreferences: AppearancePreferences
    private var cancellables = Set<AnyCancellable>()
    private let featureFlagger: FeatureFlagger

    private let diagnosisHelper: SyncDiagnosisHelper

    init(
        syncService: DDGSyncing,
        syncBookmarksAdapter: SyncBookmarksAdapter,
        syncCredentialsAdapter: SyncCredentialsAdapter,
        syncCreditCardsAdapter: SyncCreditCardsAdapter?,
        syncIdentitiesAdapter: SyncIdentitiesAdapter?,
        appearancePreferences: AppearancePreferences = NSApp.delegateTyped.appearancePreferences,
        userAuthenticator: UserAuthenticating = DeviceAuthenticator.shared,
        syncPausedStateManager: any SyncPausedStateManaging,
        notificationSettings: SyncNotificationSettingsViewModel,
        connectionControllerFactory: ((DDGSyncing, SyncConnectionControllerDelegate) -> SyncConnectionControlling)? = nil,
        featureFlagger: FeatureFlagger = Application.appDelegate.featureFlagger,
        pixelFiring: PixelFiring? = PixelKit.shared,
        source: SyncSettingsLaunch? = nil
    ) {
        self.syncService = syncService
        self.syncBookmarksAdapter = syncBookmarksAdapter
        self.syncCredentialsAdapter = syncCredentialsAdapter
        self.syncCreditCardsAdapter = syncCreditCardsAdapter
        self.syncIdentitiesAdapter = syncIdentitiesAdapter
        self.appearancePreferences = appearancePreferences
        self.syncFeatureFlags = syncService.featureFlags
        self.syncPausedStateManager = syncPausedStateManager
        self.notificationSettings = notificationSettings
        self.featureFlagger = featureFlagger
        self.pixelFiring = pixelFiring
        self.source = source
        self.isAIChatSyncEnabled = featureFlagger.isFeatureOn(.aiChatSync)
        self.isImprovedPairingFlowEnabled = featureFlagger.isFeatureOn(.syncImprovedPairingFlow)

        self.isFaviconsFetchingEnabled = syncBookmarksAdapter.isFaviconsFetchingEnabled
        self.isUnifiedFavoritesEnabled = appearancePreferences.favoritesDisplayMode.isDisplayUnified

        self.syncSettingsHandler = DeviceSyncCoordinator(syncService: syncService, syncPausedStateManager: syncPausedStateManager)

        diagnosisHelper = SyncDiagnosisHelper(syncService: syncService)

        updateSyncFeatureFlags(self.syncFeatureFlags)
        setUpObservables()
        setUpSyncOptionsObservables(apperancePreferences: appearancePreferences)
        updateSyncPausedState()
    }

    private func refreshDeviceActivityAccount(authState: SyncAuthState) {
        guard authState != .inactive, featureFlagger.isFeatureOn(.syncLoginAuditLog) else {
            deviceActivityAccountID = nil
            return
        }
        do {
            deviceActivityAccountID = try syncService.auditLogAccountIdentifier()
        } catch {
            // Keep the presented visit on a transient read failure. The reader reports errors inline.
            Logger.sync.error("Failed to read the Device Activity account: \(String(reflecting: error), privacy: .private)")
        }
    }

    private func updateSyncPausedState() {
        self.isSyncPaused = syncPausedStateManager.isSyncPaused
        self.isSyncBookmarksPaused = syncPausedStateManager.isSyncBookmarksPaused
        self.isSyncCredentialsPaused = syncPausedStateManager.isSyncCredentialsPaused
        self.isSyncCreditCardsPaused = syncPausedStateManager.isSyncCreditCardsPaused
        self.isSyncIdentitiesPaused = syncPausedStateManager.isSyncIdentitiesPaused
    }

    private func updateInvalidObjects() {
        invalidBookmarksTitles = syncBookmarksAdapter.provider?
            .fetchDescriptionsForObjectsThatFailedValidation()
            .map { $0.truncated(to: 15, position: .tail) } ?? []

        let invalidCredentialsObjects: [String] = (try? syncCredentialsAdapter.provider?.fetchDescriptionsForObjectsThatFailedValidation()) ?? []
        invalidCredentialsTitles = invalidCredentialsObjects.map({ $0.truncated(to: 15, position: .tail) })

        if let syncCreditCardsAdapter = syncCreditCardsAdapter {
            let invalidCreditCardsObjects: [String] = (try? syncCreditCardsAdapter.provider?.fetchDescriptionsForObjectsThatFailedValidation()) ?? []
            invalidCreditCardsTitles = invalidCreditCardsObjects
        } else {
            invalidCreditCardsTitles = []
        }

        if let syncIdentitiesAdapter = syncIdentitiesAdapter {
            let invalidIdentitiesObjects: [String] = (try? syncIdentitiesAdapter.provider?.fetchDescriptionsForObjectsThatFailedValidation()) ?? []
            invalidIdentitiesTitles = invalidIdentitiesObjects
        } else {
            invalidIdentitiesTitles = []
        }
    }

    private func setUpObservables() {
        syncService.authStatePublisher
            .combineLatest(featureFlagger.updatesPublisher.prepend(()))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] authState, _ in self?.refreshDeviceActivityAccount(authState: authState) }
            .store(in: &cancellables)

        syncService.pendingLoginEventsPublisher
            .map { events in events.map { PendingDeviceActivity(id: $0.id, deviceName: $0.deviceName) } }
            .removeDuplicates()
            .assign(to: \.pendingLoginActivity, onWeaklyHeld: self)
            .store(in: &cancellables)

        syncService.featureFlagsPublisher
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: \.syncFeatureFlags, onWeaklyHeld: self)
            .store(in: &cancellables)

        featureFlagger.updatesPublisher
            .prepend(())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.isAIChatSyncEnabled = self.featureFlagger.isFeatureOn(.aiChatSync)
                self.isImprovedPairingFlowEnabled = self.featureFlagger.isFeatureOn(.syncImprovedPairingFlow)
            }
            .store(in: &cancellables)

        syncService.isSyncInProgressPublisher
            .removeDuplicates()
            .filter { !$0 }
            .asVoid()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.updateInvalidObjects()
            }
            .store(in: &cancellables)

        syncPausedStateManager.syncPausedChangedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateSyncPausedState()
            }
            .store(in: &cancellables)

        syncSettingsHandler.devicesPublisher
            .receive(on: DispatchQueue.main)
            .assign(to: \.devices, onWeaklyHeld: self)
            .store(in: &cancellables)
    }

    /// Presents the bookmarks management interface
    @MainActor
    func manageBookmarks() {
        guard let mainVC = Application.appDelegate.windowControllersManager.lastKeyMainWindowController?.mainViewController else { return }
        mainVC.showManageBookmarks(self)
    }

    /// Presents the password manager interface for managing login credentials
    @MainActor
    func manageLogins() {
        guard let parentWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController else { return }
        let navigationViewController = parentWindowController.mainViewController.navigationBarViewController
        navigationViewController.showPasswordManagerPopover(selectedCategory: .allItems, source: .sync)
    }

    /// Presents the password manager interface for managing credit cards
    @MainActor
    func manageCreditCards() {
        guard let parentWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController else { return }
        let navigationViewController = parentWindowController.mainViewController.navigationBarViewController
        navigationViewController.showPasswordManagerPopover(selectedCategory: .cards, source: .sync)
    }

    /// Presents the password manager interface for managing identities
    @MainActor
    func manageIdentities() {
        guard let parentWindowController = Application.appDelegate.windowControllersManager.lastKeyMainWindowController else { return }
        let navigationViewController = parentWindowController.mainViewController.navigationBarViewController
        navigationViewController.showPasswordManagerPopover(selectedCategory: .identities, source: .sync)
    }

    private func setUpSyncOptionsObservables(apperancePreferences: AppearancePreferences) {
        syncBookmarksAdapter.$isFaviconsFetchingEnabled
            .removeDuplicates()
            .sink { [weak self] isFaviconsFetchingEnabled in
                guard let self else {
                    return
                }
                if self.isFaviconsFetchingEnabled != isFaviconsFetchingEnabled {
                    self.isFaviconsFetchingEnabled = isFaviconsFetchingEnabled
                }
            }
            .store(in: &cancellables)

        apperancePreferences.$favoritesDisplayMode
            .map(\.isDisplayUnified)
            .sink { [weak self] isUnifiedFavoritesEnabled in
                guard let self else {
                    return
                }
                if self.isUnifiedFavoritesEnabled != isUnifiedFavoritesEnabled {
                    self.shouldRequestSyncOnFavoritesOptionChange = false
                    self.isUnifiedFavoritesEnabled = isUnifiedFavoritesEnabled
                }
            }
            .store(in: &cancellables)

        apperancePreferences.$favoritesDisplayMode
            .map(\.isDisplayUnified)
            .sink { [weak self] isUnifiedFavoritesEnabled in
                guard let self else {
                    return
                }
                if self.isUnifiedFavoritesEnabled != isUnifiedFavoritesEnabled {
                    self.shouldRequestSyncOnFavoritesOptionChange = false
                    self.isUnifiedFavoritesEnabled = isUnifiedFavoritesEnabled
                }
            }
            .store(in: &cancellables)
    }

    @MainActor
    func settingsScreenDidAppear() {
        refreshDeviceActivityAccount(authState: syncService.authState)
        handleSettingsLaunch(source, screenDidAppear: true)
    }

    @MainActor
    func settingsLaunchDidChange(to launch: SyncSettingsLaunch?) {
        handleSettingsLaunch(launch, screenDidAppear: false)
    }

    private func handleSettingsLaunch(_ launch: SyncSettingsLaunch?, screenDidAppear: Bool) {
        let reason = launch?.consume()
        if case .touchpoint(let source) = reason {
            fireSettingsScreenShown(source: source)
        } else if screenDidAppear {
            fireSettingsScreenShown(source: nil)
        }

        guard case .deviceActivity(let accountID) = reason,
              SyncLoginNotificationClickHandler.canOpenActivity(for: accountID, syncService: syncService, featureFlagger: featureFlagger) else { return }
        refreshDeviceActivityAccount(authState: syncService.authState)
        guard deviceActivityAccountID == accountID else { return }
        deviceActivityNavigationRequest = UUID()
    }

    private func fireSettingsScreenShown(source: SyncDeviceButtonTouchpoint?) {
        pixelFiring?.fire(SyncSettingsPixelKitEvent.settingsScreenShown(isSyncEnabled: isSyncEnabled, source: source))
    }

    func makeDeviceActivityPageFetcher() throws -> DeviceActivityPage.Fetch {
        let reader: any SyncAuditLogReading
        do {
            reader = try syncService.makeAuditLogReader()
        } catch SyncError.accountNotFound {
            throw CancellationError()
        }
        return {
            let page = try await reader.nextPage()
            return DeviceActivityPage(entries: page.events.map(DeviceActivityEntry.init), hasMore: page.hasMore)
        }
    }

    func makeDeviceActivityViewModel(dismissing ids: Set<String>) -> DeviceActivityViewModel? {
        guard let accountID = deviceActivityAccountID else { return nil }
        let viewModel = DeviceActivityViewModel(
            makePageFetcher: makeDeviceActivityPageFetcher,
            reviewState: deviceActivityReviewState(for: accountID),
            saveReview: { [weak self] date in
                guard let self else { throw CancellationError() }
                try self.saveDeviceActivityReview(through: date, for: accountID)
            },
            onScreenShown: { [instrumentation = DefaultSyncDeviceActivityInstrumentation(pixelFiring: pixelFiring)] in
                instrumentation.record(.screenShown)
            }
        )
        dismissPendingDeviceActivity(withIDs: ids, for: accountID)
        return viewModel
    }

    func dismissPendingDeviceActivity(withIDs ids: Set<String>, for accountID: String) {
        guard !ids.isEmpty, featureFlagger.isFeatureOn(.syncLoginAuditLog) else { return }
        do {
            guard try syncService.auditLogAccountIdentifier() == accountID else { return }
            try syncService.dismissPendingLoginEvents(withIDs: ids)
        } catch {
            Logger.sync.error("Failed to dismiss pending Device Activity: \(String(reflecting: error), privacy: .private)")
        }
    }

    func deviceActivityReviewState(for accountID: String) -> DeviceActivityReviewState {
        do {
            guard let state = try syncService.auditLogReviewState(for: accountID), state.isInitialized else {
                return .uninitialized
            }
            return .reviewed(through: state.reviewedThrough)
        } catch {
            Logger.sync.error("Failed to load Device Activity review state: \(String(reflecting: error), privacy: .private)")
            return .unavailable
        }
    }

    func saveDeviceActivityReview(through date: Date?, for accountID: String) throws {
        guard featureFlagger.isFeatureOn(.syncLoginAuditLog),
              try syncService.auditLogAccountIdentifier() == accountID else { throw CancellationError() }
        do {
            try syncService.setAuditLogReviewState(.init(reviewedThrough: date, isInitialized: true), for: accountID)
        } catch {
            Logger.sync.error("Failed to save Device Activity review state: \(String(reflecting: error), privacy: .private)")
            throw error
        }
    }

    // MARK: - Delegation to syncSettingsHandler

    @MainActor
    func turnOffSyncPressed() {
        syncSettingsHandler.turnOffSyncPressed()
    }

    @MainActor
    func presentDeviceDetails(_ device: SyncDevice) async {
        await syncSettingsHandler.presentDeviceDetails(device)
    }

    @MainActor
    func presentRemoveDevice(_ device: SyncDevice) {
        syncSettingsHandler.presentRemoveDevice(device)
    }

    @MainActor
    func presentDeleteAccount() async {
        await syncSettingsHandler.presentDeleteAccount()
    }

    @MainActor
    func syncWithAnotherDevicePressed() async {
        await syncSettingsHandler.syncWithAnotherDevicePressed(source: nil)
    }

    @MainActor
    func syncWithServerPressed() async {
        await syncSettingsHandler.syncWithServerPressed()
    }

    @MainActor
    func recoverDataPressed() async {
        await syncSettingsHandler.recoverDataPressed()
    }

    @MainActor
    func saveRecoveryPDF() {
        syncSettingsHandler.saveRecoveryPDF(requiresAuthentication: true)
    }
}
