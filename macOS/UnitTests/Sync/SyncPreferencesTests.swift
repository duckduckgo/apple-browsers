//
//  SyncPreferencesTests.swift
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

import Bookmarks
import BrowserServicesKit
import Combine
import FeatureFlags_macOS
@_spi(Testing) import Persistence
import XCTest
@_spi(Testing) import PixelKit
import PrivacyConfig
import PrivacyConfigTestsUtils
@testable import DDGSync
@testable import DuckDuckGo_Privacy_Browser
@testable import SyncUI_macOS

private final class MockUserAuthenticator: UserAuthenticating {
    func authenticateUser(reason: DuckDuckGo_Privacy_Browser.DeviceAuthenticator.AuthenticationReason) async -> DeviceAuthenticationResult {
        .success
    }
    func authenticateUser(reason: DeviceAuthenticator.AuthenticationReason, result: @escaping (DeviceAuthenticationResult) -> Void) {
        result(.success)
    }
    func isAuthenticationPromptNeeded(reason: DeviceAuthenticator.AuthenticationReason) -> Bool {
        false
    }

    func canAuthenticate() -> Bool {
        true
    }
}

class MockSyncFeatureFlagger: FeatureFlagger {

    let updates = PassthroughSubject<Void, Never>()
    var updatesPublisher: AnyPublisher<Void, Never> { updates.eraseToAnyPublisher() }

    var internalUserDecider: InternalUserDecider = DefaultInternalUserDecider(store: MockInternalUserStoring())
    var localOverrides: FeatureFlagLocalOverriding?
    var cohort: (any FeatureFlagCohortDescribing)?

    public init() { }

    public init(internalUserDecider: InternalUserDecider) {
        self.internalUserDecider = internalUserDecider
    }

    var isFeatureOn: [String: Bool] = [:]
    func isFeatureOn<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> Bool {
        return isFeatureOn[featureFlag.rawValue] ?? false
    }

    func getCohortIfEnabled(_ subfeature: any PrivacySubfeature) -> CohortID? {
        return nil
    }

    func resolveCohort<Flag>(for featureFlag: Flag, allowOverride: Bool) -> (any FeatureFlagCohortDescribing)? where Flag: FeatureFlagDescribing {
        return cohort
    }

    func assignedCohort<Flag>(for featureFlag: Flag, allowOverride: Bool) -> (any FeatureFlagCohortDescribing)? where Flag: FeatureFlagDescribing {
        return cohort
    }

    var allActiveExperiments: Experiments = [:]
}

@MainActor
final class SyncPreferencesTests: XCTestCase {

    var scheduler: CapturingScheduler! = CapturingScheduler()
    var ddgSyncing: MockDDGSyncing!
    var syncBookmarksAdapter: SyncBookmarksAdapter!
    var syncCredentialsAdapter: SyncCredentialsAdapter!
    var syncCreditCardsAdapter: SyncCreditCardsAdapter!
    var syncIdentitiesAdapter: SyncIdentitiesAdapter!
    var appearancePersistor: MockAppearancePreferencesPersistor! = MockAppearancePreferencesPersistor()
    var appearancePreferences: AppearancePreferences!
    var syncPreferences: SyncPreferences!
    var pausedStateManager: MockSyncPausedStateManaging!
    var connectionController: MockSyncConnectionControlling!
    var pixelKitMock: PixelKitMock!
    var featureFlagger: MockSyncFeatureFlagger!
    var testRecoveryCode = "eyJyZWNvdmVyeSI6eyJ1c2VyX2lkIjoiMDZGODhFNzEtNDFBRS00RTUxLUE2UkRtRkEwOTcwMDE5QkYwIiwicHJpbWFyeV9rZXkiOiI1QTk3U3dsQVI5RjhZakJaU09FVXBzTktnSnJEYnE3aWxtUmxDZVBWazgwPSJ9fQ=="
    lazy var testRecoveryKey = try! SyncCode.decodeBase64String(testRecoveryCode).recovery!.defaultCredentialRecoveryKey()
    var cancellables: Set<AnyCancellable>!

    var bookmarksDatabase: CoreDataDatabase!
    var location: URL!

    override func setUp() {
        cancellables = []
        setUpDatabase()
        appearancePreferences = AppearancePreferences(persistor: appearancePersistor,
                                                      privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                                      featureFlagger: MockFeatureFlagger(),
                                                      aiChatMenuConfig: MockAIChatConfig())
        ddgSyncing = MockDDGSyncing(authState: .inactive, scheduler: scheduler, isSyncInProgress: false)
        pausedStateManager = MockSyncPausedStateManaging()

        syncBookmarksAdapter = SyncBookmarksAdapter(database: bookmarksDatabase, bookmarkManager: MockBookmarkManager(), appearancePreferences: appearancePreferences, syncErrorHandler: SyncErrorHandler())
        syncCredentialsAdapter = SyncCredentialsAdapter(secureVaultFactory: AutofillSecureVaultFactory, syncErrorHandler: SyncErrorHandler())
        syncCreditCardsAdapter = SyncCreditCardsAdapter(syncErrorHandler: SyncErrorHandler())
        syncIdentitiesAdapter = SyncIdentitiesAdapter(syncErrorHandler: SyncErrorHandler())
        featureFlagger = MockSyncFeatureFlagger()
        featureFlagger.isFeatureOn[FeatureFlag.syncSeamlessAccountSwitching.rawValue] = true
        connectionController = MockSyncConnectionControlling()
        pixelKitMock = PixelKitMock()

        syncPreferences = makeSyncPreferences()
    }

    private func makeSyncPreferences(
        source: SyncSettingsLaunch? = nil
    ) -> SyncPreferences {
        SyncPreferences(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncIdentitiesAdapter: syncIdentitiesAdapter,
            appearancePreferences: appearancePreferences,
            userAuthenticator: MockUserAuthenticator(),
            syncPausedStateManager: pausedStateManager,
            notificationSettings: SyncNotificationSettingsViewModel(provider: SyncNotificationSettings(
                featureFlagger: featureFlagger,
                authorizationService: UserNotificationAuthorizationServiceMock(),
                defaults: .standard
            )),
            connectionControllerFactory: { [weak self] _, _ in
                guard let self else { return MockSyncConnectionControlling() }
                return connectionController
            },
            featureFlagger: featureFlagger,
            pixelFiring: pixelKitMock,
            source: source
        )
    }

    override func tearDown() {
        ddgSyncing = nil
        syncPreferences = nil
        pausedStateManager = nil
        cancellables = nil
        tearDownDatabase()
        appearancePersistor = nil
        appearancePreferences = nil
        connectionController = nil
        featureFlagger = nil
        pixelKitMock = nil
        scheduler = nil
        syncBookmarksAdapter = nil
        syncCredentialsAdapter = nil
        syncCreditCardsAdapter = nil
        syncIdentitiesAdapter = nil

        UserDefaultsWrapper<Bool>.sharedDefaults.removeObject(forKey: UserDefaultsWrapper<Any>.Key.syncIsEligibleForFaviconsFetcherOnboarding.rawValue)
        UserDefaultsWrapper<Bool>.sharedDefaults.removeObject(forKey: UserDefaultsWrapper<Any>.Key.syncIsFaviconsFetcherEnabled.rawValue)
    }

    private func setUpDatabase() {
        location = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        let bundle = Bookmarks.bundle
        guard let model = CoreDataDatabase.loadModel(from: bundle, named: "BookmarksModel") else {
            XCTFail("Failed to load model")
            return
        }
        bookmarksDatabase = CoreDataDatabase(name: className, containerLocation: location, model: model)
        bookmarksDatabase.loadStore()
    }

    private func tearDownDatabase() {
        try? bookmarksDatabase.tearDown(deleteStores: true)
        bookmarksDatabase = nil
        try? FileManager.default.removeItem(at: location)
    }

    func testSyncIsEnabledReturnsCorrectValue() {
        XCTAssertFalse(syncPreferences.isSyncEnabled)

        ddgSyncing.account = SyncAccount(deviceId: "some device", deviceName: "", deviceType: "", userId: "", primaryKey: Data(), secretKey: Data(), token: nil, state: .active)

        XCTAssertTrue(syncPreferences.isSyncEnabled)
    }

    func testDeviceActivityReaderPropagatesStorageFailure() {
        let storageError = NSError(domain: NSOSStatusErrorDomain, code: -25308)
        ddgSyncing.makeAuditLogReaderError = storageError
        XCTAssertThrowsError(try syncPreferences.makeDeviceActivityPageFetcher()) {
            XCTAssertEqual($0 as NSError, storageError)
        }
    }

    func testDeviceActivityReaderCancelsWhenAccountIsGone() {
        ddgSyncing.makeAuditLogReaderError = SyncError.accountNotFound
        XCTAssertThrowsError(try syncPreferences.makeDeviceActivityPageFetcher()) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testDeviceActivityAccountTracksFlagAndReadableAccountChanges() async {
        let account = SyncAccount(deviceId: "device", deviceName: "", deviceType: "", userId: "user",
                                  primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
        ddgSyncing.account = account
        ddgSyncing.authState = .active
        XCTAssertNil(syncPreferences.deviceActivityAccountID)

        func updateAndExpect(_ id: String?, _ update: () -> Void) async {
            let change = expectation(description: "Device Activity account updated")
            let subscription = syncPreferences.$deviceActivityAccountID.dropFirst().first { $0 == id }.sink { _ in change.fulfill() }
            update()
            await fulfillment(of: [change], timeout: 2)
            subscription.cancel()
        }

        await updateAndExpect(account.userId) {
            featureFlagger.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
            featureFlagger.updates.send(())
        }
        ddgSyncing.auditLogAccountIdentifierError = NSError(domain: NSOSStatusErrorDomain, code: -25308)
        ddgSyncing.account = nil
        syncPreferences.settingsScreenDidAppear()
        XCTAssertEqual(syncPreferences.deviceActivityAccountID, account.userId)
        XCTAssertFalse(syncPreferences.isSyncEnabled)
        ddgSyncing.auditLogAccountIdentifierError = nil

        // The real service publishes inactive before removing the secure account.
        ddgSyncing.account = account
        await updateAndExpect(nil) { ddgSyncing.authState = .inactive }
        XCTAssertEqual(ddgSyncing.account?.userId, account.userId)
        syncPreferences.settingsScreenDidAppear()
        XCTAssertNil(syncPreferences.deviceActivityAccountID)
        await updateAndExpect(account.userId) {
            ddgSyncing.account = account
            ddgSyncing.authState = .active
        }
        await updateAndExpect(nil) {
            featureFlagger.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = false
            featureFlagger.updates.send(())
        }
    }

    func testNotificationTapOpensDeviceActivityOnceForTheCurrentAccount() {
        let account = SyncAccount(deviceId: "device", deviceName: "", deviceType: "", userId: "user",
                                  primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
        featureFlagger.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
        ddgSyncing.account = account
        ddgSyncing.authState = .active

        let initialLaunch = SyncSettingsLaunch(deviceActivityAccountID: account.userId)
        let model = makeSyncPreferences(source: initialLaunch)
        model.settingsScreenDidAppear()
        let firstRequest = model.deviceActivityNavigationRequest
        XCTAssertNotNil(firstRequest)

        let laterLaunch = SyncSettingsLaunch(deviceActivityAccountID: account.userId)
        model.settingsLaunchDidChange(to: laterLaunch)
        let latestRequest = model.deviceActivityNavigationRequest
        XCTAssertNotNil(latestRequest)
        XCTAssertNotEqual(latestRequest, firstRequest)
        model.settingsLaunchDidChange(to: laterLaunch)
        XCTAssertEqual(model.deviceActivityNavigationRequest, latestRequest)

        model.settingsLaunchDidChange(to: SyncSettingsLaunch(deviceActivityAccountID: "previous-account"))
        XCTAssertEqual(model.deviceActivityNavigationRequest, latestRequest)

        ddgSyncing.authState = .inactive
        model.settingsLaunchDidChange(to: SyncSettingsLaunch(deviceActivityAccountID: account.userId))
        XCTAssertEqual(model.deviceActivityNavigationRequest, latestRequest)
    }

    func testDeviceActivityEntryPreservesEventActionAndDeviceKind() {
        let device = RegisteredDevice(id: "ipad", name: "iPad", type: "tablet")
        let date = Date()
        for (kind, action): (SyncAuditLogEvent.Kind, DeviceActivityEntry.Action) in [(.synced, .synced), (.removed, .removed)] {
            let entry = DeviceActivityEntry(SyncAuditLogEvent(id: "event", kind: kind, occurredAt: date, device: device))
            XCTAssertEqual(entry.action, action)
            XCTAssertEqual(entry.device.kind, .tablet)
            XCTAssertEqual(entry.date, date)
            XCTAssertEqual(entry.id, "event")
        }
    }

    func testNewDeviceCardRequiresOnlyAuditLogFlagAndPreservesDeviceNames() {
        let event = SyncLoginEvent(id: "login", occurredAt: Date(), deviceName: "iPad")
        ddgSyncing.pendingLoginActivity = [event]

        featureFlagger.isFeatureOn[FeatureFlag.syncLoginNotification.rawValue] = true
        XCTAssertTrue(syncPreferences.pendingDeviceActivity.isEmpty)
        featureFlagger.isFeatureOn[FeatureFlag.syncLoginNotification.rawValue] = false
        featureFlagger.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
        XCTAssertEqual(syncPreferences.pendingDeviceActivity, [PendingDeviceActivity(id: "login", deviceName: "iPad")])
    }

    func testOpeningDeviceActivityDismissesOnlyDisplayedEvents() throws {
        ddgSyncing.authState = .active
        enableDeviceActivity(for: "user")
        ddgSyncing.pendingLoginActivity = [
            .init(id: "shown", occurredAt: Date(), deviceName: "iPad"),
            .init(id: "later", occurredAt: Date(), deviceName: "iPhone")
        ]

        XCTAssertNotNil(syncPreferences.makeDeviceActivityViewModel(dismissing: ["shown"]))
        XCTAssertEqual(ddgSyncing.dismissedPendingLoginEventIDs, [Set(["shown"])])
        XCTAssertEqual(syncPreferences.pendingDeviceActivity, [PendingDeviceActivity(id: "later", deviceName: "iPhone")])
        XCTAssertNil(try ddgSyncing.auditLogReviewState(for: "user"))
    }

    func testDismissalSkipsEmptyIDs() {
        enableDeviceActivity(for: "user")
        syncPreferences.dismissPendingDeviceActivity(withIDs: [], for: "user")
        XCTAssertTrue(ddgSyncing.dismissedPendingLoginEventIDs.isEmpty)
    }

    func testDismissalSkipsPreviousAccount() {
        enableDeviceActivity(for: "user")
        syncPreferences.dismissPendingDeviceActivity(withIDs: ["event"], for: "previous-account")
        XCTAssertTrue(ddgSyncing.dismissedPendingLoginEventIDs.isEmpty)
    }

    func testDismissalSkipsDisabledAuditLogFlag() {
        enableDeviceActivity(for: "user")
        featureFlagger.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = false
        syncPreferences.dismissPendingDeviceActivity(withIDs: ["event"], for: "user")
        XCTAssertTrue(ddgSyncing.dismissedPendingLoginEventIDs.isEmpty)
    }

    func testReviewStateDistinguishesUninitializedEmptyAndUnreadable() throws {
        XCTAssertEqual(syncPreferences.deviceActivityReviewState(for: "user"), .uninitialized)
        try ddgSyncing.setAuditLogReviewState(.init(reviewedThrough: nil, isInitialized: false), for: "user")
        XCTAssertEqual(syncPreferences.deviceActivityReviewState(for: "user"), .uninitialized)
        try ddgSyncing.setAuditLogReviewState(.init(reviewedThrough: nil, isInitialized: true), for: "user")
        XCTAssertEqual(syncPreferences.deviceActivityReviewState(for: "user"), .reviewed(through: nil))

        ddgSyncing.auditLogReviewStateError = CocoaError(.fileReadNoPermission)
        XCTAssertEqual(syncPreferences.deviceActivityReviewState(for: "user"), .unavailable)
    }

    func testReviewSaveRejectsAccountChangesAndDisabledAuditLog() throws {
        enableDeviceActivity(for: "user")
        let date = Date()
        XCTAssertThrowsError(try syncPreferences.saveDeviceActivityReview(through: date, for: "previous-account")) {
            XCTAssertTrue($0 is CancellationError)
        }
        try syncPreferences.saveDeviceActivityReview(through: date, for: "user")
        XCTAssertEqual(try ddgSyncing.auditLogReviewState(for: "user")?.reviewedThrough, date)

        featureFlagger.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = false
        XCTAssertThrowsError(try syncPreferences.saveDeviceActivityReview(through: date.addingTimeInterval(1), for: "user")) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(try ddgSyncing.auditLogReviewState(for: "user")?.reviewedThrough, date)
    }

    private func enableDeviceActivity(for userID: String) {
        featureFlagger.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
        featureFlagger.isFeatureOn[FeatureFlag.syncLoginNotification.rawValue] = true
        ddgSyncing.account = SyncAccount(deviceId: "mac", deviceName: "Mac", deviceType: "desktop", userId: userID,
                                         primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
        syncPreferences.settingsScreenDidAppear()
    }

    // MARK: - SYNC ERRORS
    func test_WhenSyncPausedIsTrue_andChangePublished_isSyncPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncPaused published")
        syncPreferences.$isSyncPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            pausedStateManager.isSyncPaused = true
            pausedStateManager.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    func test_WhenSyncBookmarksPausedIsTrue_andChangePublished_isSyncBookmarksPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncBookmarksPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncBookmarksPaused published")
        syncPreferences.$isSyncBookmarksPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            pausedStateManager.isSyncBookmarksPaused = true
            pausedStateManager.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    func test_WhenSyncCredentialsPausedIsTrue_andChangePublished_isSyncCredentialsPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncCredentialsPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncCredentialsPaused published")
        syncPreferences.$isSyncCredentialsPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            pausedStateManager.isSyncCredentialsPaused = true
            pausedStateManager.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    func test_WhenSyncCreditCardsPausedIsTrue_andChangePublished_isSyncCreditCardsPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncCreditCardsPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncCreditCardsPaused published")
        syncPreferences.$isSyncCreditCardsPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            pausedStateManager.isSyncCreditCardsPaused = true
            pausedStateManager.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    func test_WhenSyncIdentitiesPausedIsTrue_andChangePublished_isSyncIdentitiesPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncIdentitiesPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncIdentitiesPaused published")
        syncPreferences.$isSyncIdentitiesPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            pausedStateManager.isSyncIdentitiesPaused = true
            pausedStateManager.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    func test_ErrorHandlerReturnsExpectedSyncBookmarksPausedMetadata() {
        XCTAssertEqual(syncPreferences.syncBookmarksPausedTitle, MockSyncPausedStateManaging.syncBookmarksPausedData.title)
        XCTAssertEqual(syncPreferences.syncBookmarksPausedMessage, MockSyncPausedStateManaging.syncBookmarksPausedData.description)
        XCTAssertEqual(syncPreferences.syncBookmarksPausedButtonTitle, MockSyncPausedStateManaging.syncBookmarksPausedData.buttonTitle)
        XCTAssertNotNil(syncPreferences.syncBookmarksPausedButtonAction)
    }

    func test_ErrorHandlerReturnsExpectedSyncCredentialsPausedMetadata() {
        XCTAssertEqual(syncPreferences.syncCredentialsPausedTitle, MockSyncPausedStateManaging.syncCredentialsPausedData.title)
        XCTAssertEqual(syncPreferences.syncCredentialsPausedMessage, MockSyncPausedStateManaging.syncCredentialsPausedData.description)
        XCTAssertEqual(syncPreferences.syncCredentialsPausedButtonTitle, MockSyncPausedStateManaging.syncCredentialsPausedData.buttonTitle)
        XCTAssertNotNil(syncPreferences.syncCredentialsPausedButtonAction)
    }

    func test_ErrorHandlerReturnsExpectedSyncCreditCardsPausedMetadata() {
        XCTAssertEqual(syncPreferences.syncCreditCardsPausedTitle, MockSyncPausedStateManaging.syncCreditCardsPausedData.title)
        XCTAssertEqual(syncPreferences.syncCreditCardsPausedMessage, MockSyncPausedStateManaging.syncCreditCardsPausedData.description)
        XCTAssertEqual(syncPreferences.syncCreditCardsPausedButtonTitle, MockSyncPausedStateManaging.syncCreditCardsPausedData.buttonTitle)
        XCTAssertNotNil(syncPreferences.syncCreditCardsPausedButtonAction)
    }

    func test_ErrorHandlerReturnsExpectedSyncIdentitiesPausedMetadata() {
        XCTAssertEqual(syncPreferences.syncIdentitiesPausedTitle, MockSyncPausedStateManaging.syncIdentitiesPausedData.title)
        XCTAssertEqual(syncPreferences.syncIdentitiesPausedMessage, MockSyncPausedStateManaging.syncIdentitiesPausedData.description)
        XCTAssertEqual(syncPreferences.syncIdentitiesPausedButtonTitle, MockSyncPausedStateManaging.syncIdentitiesPausedData.buttonTitle)
        XCTAssertNotNil(syncPreferences.syncIdentitiesPausedButtonAction)
    }

    func test_ErrorHandlerReturnsExpectedSyncIsPausedMetadata() {
        XCTAssertEqual(syncPreferences.syncPausedTitle, MockSyncPausedStateManaging.syncIsPausedData.title)
        XCTAssertEqual(syncPreferences.syncPausedMessage, MockSyncPausedStateManaging.syncIsPausedData.description)
        XCTAssertEqual(syncPreferences.syncPausedButtonTitle, MockSyncPausedStateManaging.syncIsPausedData.buttonTitle)
        XCTAssertNil(syncPreferences.syncPausedButtonAction)
    }

    // MARK: - Observable Properties Behavior

    func testDevices_whenSet_updatesBookmarksAdapterEligibility() {
        let singleDevice = [SyncDevice(kind: .desktop, name: "Test Device", id: "test")]
        let multipleDevices = [
            SyncDevice(kind: .desktop, name: "Device 1", id: "test1"),
            SyncDevice(kind: .mobile, name: "Device 2", id: "test2")
        ]

        // Initially false with no devices
        XCTAssertFalse(syncBookmarksAdapter.isEligibleForFaviconsFetcherOnboarding)

        // Should remain false with single device
        syncPreferences.devices = singleDevice
        XCTAssertFalse(syncBookmarksAdapter.isEligibleForFaviconsFetcherOnboarding)

        // Should become true with multiple devices
        syncPreferences.devices = multipleDevices
        XCTAssertTrue(syncBookmarksAdapter.isEligibleForFaviconsFetcherOnboarding)
    }

    func testIsFaviconsFetchingEnabled_whenSet_updatesAdapterAndNotifiesScheduler() {
        XCTAssertFalse(scheduler.notifyDataChangedCalled)

        syncPreferences.isFaviconsFetchingEnabled = true

        XCTAssertTrue(syncBookmarksAdapter.isFaviconsFetchingEnabled)
        XCTAssertTrue(scheduler.notifyDataChangedCalled)
    }

    func testIsUnifiedFavoritesEnabled_whenSet_updatesAppearancePreferences() {
        // Initially should be display native
        XCTAssertFalse(appearancePreferences.favoritesDisplayMode.isDisplayUnified)

        syncPreferences.isUnifiedFavoritesEnabled = true

        XCTAssertTrue(appearancePreferences.favoritesDisplayMode.isDisplayUnified)
    }

    func testIsUnifiedFavoritesEnabled_whenSet_requestsSyncOnSubsequentChanges() async {
        // First change should request sync (after initialization)
        scheduler.notifyDataChangedCalled = false
        syncPreferences.isUnifiedFavoritesEnabled = true
        XCTAssertTrue(scheduler.notifyDataChangedCalled)

        // Second change should also request sync
        scheduler.notifyDataChangedCalled = false
        syncPreferences.isUnifiedFavoritesEnabled = false
        XCTAssertTrue(scheduler.notifyDataChangedCalled)
    }

    // MARK: - Reactive Subscriptions

    func testFeatureFlagsPublisher_whenChanged_updatesLocalFeatureFlags() async {
        let expectation = expectation(description: "feature flags updated")

        syncPreferences.$syncFeatureFlags.dropFirst().sink { flags in
            XCTAssertTrue(flags.contains(.dataSyncing))
            expectation.fulfill()
        }.store(in: &cancellables)

        // Update the published property directly
        ddgSyncing.featureFlags = [.dataSyncing, .connectFlows]

        await fulfillment(of: [expectation], timeout: 5.0)
    }

    func testIsSyncInProgressPublisher_whenSyncCompletes_triggersInvalidObjectsUpdate() async {
        let expectation = expectation(description: "sync completion processed")
        expectation.assertForOverFulfill = false

        // Listen for sync completion
        syncPreferences.$invalidBookmarksTitles
            .sink { _ in
                expectation.fulfill()
            }
            .store(in: &cancellables)

        // Simulate sync in progress, then completion
        ddgSyncing.isSyncInProgress = true
        ddgSyncing.isSyncInProgress = false

        await fulfillment(of: [expectation], timeout: 5.0)
    }

    func testDevicesPublisher_whenChanged_updatesLocalDevices() async {
        let testDevices = [SyncDevice(kind: .desktop, name: "Test Device", id: "test")]
        let expectation = expectation(description: "devices updated")

        syncPreferences.$devices.dropFirst().sink { devices in
            if devices.count == 1 && devices.first?.name == "Test Device" {
                expectation.fulfill()
            }
        }.store(in: &cancellables)

        // Simulate device update by directly setting devices on syncPreferences
        // (This tests the publisher subscription behavior)
        syncPreferences.devices = testDevices

        await fulfillment(of: [expectation], timeout: 5.0)
    }

    func testSyncOptionsObservables_whenFaviconFetchingChanges_updatesLocalState() async {
        let expectation = expectation(description: "favicon fetching state updated")

        syncPreferences.$isFaviconsFetchingEnabled.sink { enabled in
            if enabled {
                expectation.fulfill()
            }
        }.store(in: &cancellables)

        // Change the adapter's state to trigger the observable
        syncBookmarksAdapter.isFaviconsFetchingEnabled = true

        await fulfillment(of: [expectation], timeout: 5.0)
    }

    func testSyncOptionsObservables_whenUnifiedFavoritesChanges_updatesLocalState() async {
        let expectation = expectation(description: "unified favorites state updated")

        syncPreferences.$isUnifiedFavoritesEnabled.sink { enabled in
            if enabled {
                expectation.fulfill()
            }
        }.store(in: &cancellables)

        // Change the appearance preferences to trigger the observable
        appearancePreferences.favoritesDisplayMode = .displayUnified(native: .desktop)

        await fulfillment(of: [expectation], timeout: 5.0)
    }

    @MainActor
    func testSettingsScreenDidAppear_whenSyncDisabled_firesOpenPixelWithSyncNotEnabled() {
        ddgSyncing.account = nil

        syncPreferences.settingsScreenDidAppear()

        let fireCall = pixelKitMock.actualFireCalls.first { $0.pixel.name == "sync_settings_open_mac" }
        XCTAssertEqual(fireCall?.pixel.parameters?["is_enabled"], "0")
    }

    @MainActor
    func testSettingsScreenDidAppear_whenSyncEnabled_firesOpenPixelWithSyncEnabled() {
        ddgSyncing.account = .mock

        syncPreferences.settingsScreenDidAppear()

        let fireCall = pixelKitMock.actualFireCalls.first { $0.pixel.name == "sync_settings_open_mac" }
        XCTAssertEqual(fireCall?.pixel.parameters?["is_enabled"], "1")
    }

    @MainActor
    func testSettingsOpenPixelReportsBoundedLaunchSources() {
        let cases: [(SyncDeviceButtonTouchpoint?, String)] = [
            (nil, "other"), (.moreMenu, "other"),
            (.typedURLDuckCom, "typed_url_duck_com"), (.typedURLDuckAI, "typed_url_duck_ai")
        ]
        for (source, expected) in cases {
            let preferences = makeSyncPreferences(source: source.map { SyncSettingsLaunch(source: $0) })
            preferences.settingsScreenDidAppear()
            XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.parameters?["source"], expected)
            preferences.settingsScreenDidAppear()
            XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.parameters?["source"], "other")
        }
    }

    @MainActor
    func testTypedLaunchesInAlreadyOpenSettingsAreCountedOncePerSubmission() {
        syncPreferences.settingsScreenDidAppear()
        for source in [SyncDeviceButtonTouchpoint.typedURLDuckCom, .typedURLDuckCom, .typedURLDuckAI] {
            let launch = SyncSettingsLaunch(source: source)
            syncPreferences.settingsLaunchDidChange(to: launch)
            syncPreferences.settingsLaunchDidChange(to: launch)
        }
        syncPreferences.settingsLaunchDidChange(to: nil)

        XCTAssertEqual(pixelKitMock.actualFireCalls.compactMap { $0.pixel.parameters?["source"] },
                       ["other", "typed_url_duck_com", "typed_url_duck_com", "typed_url_duck_ai"])
    }

    // MARK: - RegisteredDevice → SyncDevice.Kind

    func testWhenMappingRegisteredDeviceThenKindFollowsTypeAndCredential() {
        XCTAssertEqual(SyncDevice(RegisteredDevice(id: "1", name: "Mac", type: "desktop")).kind, .desktop)
        XCTAssertEqual(SyncDevice(RegisteredDevice(id: "2", name: "iPhone", type: "mobile")).kind, .mobile)
        XCTAssertEqual(SyncDevice(RegisteredDevice(id: "3", name: "Unknown", type: "unknown")).kind, .unknown)
        XCTAssertEqual(SyncDevice(RegisteredDevice(id: "4", name: "iPad", type: "tablet")).kind, .tablet)
    }

    func testWhenMappingUndecryptableThirdPartyDeviceThenThirdPartyKindWins() {
        let device = RegisteredDevice(id: "4", name: "Browser", type: "unknown", credentialId: SyncCredentialID.thirdParty)

        XCTAssertEqual(SyncDevice(device).kind, .thirdParty)
    }

}

class CapturingScheduler: Scheduling {
    var notifyDataChangedCalled = false

    func notifyDataChanged() {
        notifyDataChangedCalled = true
    }

    func notifyAppLifecycleEvent() {
    }

    func requestSyncImmediately() {
    }

    func cancelSyncAndSuspendSyncQueue() {
    }

    func resumeSyncQueue() {
    }
}
