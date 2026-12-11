//
//  SyncSettingsViewControllerTests.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import AppExtensionTelemetry
import XCTest
@testable import DuckDuckGo
import AppAuthentication
import AppStatistics
import AppTelemetry
import Combine
import FeatureFlags_iOS
@testable import DDGSync
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
@_spi(Testing) import WideEvent
import Common
import FoundationExtensions
@testable import SyncUI_iOS
import SecureStorage
import SwiftUI
import UIKit

final class SyncSettingsViewControllerTests: XCTestCase {

    var cancellables: Set<AnyCancellable>!
    var vc: SyncSettingsViewController!
    var errorHandler: CapturingSyncPausedStateManager!
    var ddgSyncing: MockDDGSyncing!
    var syncBookmarksAdapter: SyncBookmarksAdapter!
    var syncCredentialsAdapter: SyncCredentialsAdapter!
    var syncCreditCardsAdapter: SyncCreditCardsAdapter!
    var featureFlagger: MockFeatureFlagger!
    var syncAutoRestoreHandler: MockSyncAutoRestoreHandler!
    var testRecoveryCode = "eyJyZWNvdmVyeSI6eyJ1c2VyX2lkIjoiMDZGODhFNzEtNDFBRS00RTUxLUE2UkRtRkEwOTcwMDE5QkYwIiwicHJpbWFyeV9rZXkiOiI1QTk3U3dsQVI5RjhZakJaU09FVXBzTktnSnJEYnE3aWxtUmxDZVBWazgwPSJ9fQ=="

    @MainActor
    override func setUpWithError() throws {
        try super.setUpWithError()
        cancellables = []
        errorHandler = CapturingSyncPausedStateManager()
        let bundle = DDGSync.bundle
        guard let model = CoreDataDatabase.loadModel(from: bundle, named: "SyncMetadata") else {
            XCTFail("Failed to load model")
            return
        }
        let database = CoreDataDatabase(name: "",
                                        containerLocation: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                                        model: model,
                                        readOnly: true,
                                        options: [:])
        ddgSyncing = MockDDGSyncing(authState: .active, isSyncInProgress: false)
        syncBookmarksAdapter = SyncBookmarksAdapter(
            database: database,
            favoritesDisplayModeStorage: MockFavoritesDisplayModeStoring(),
            syncErrorHandler: CapturingAdapterErrorHandler(),
            faviconStoring: MockFaviconStore())
        syncCredentialsAdapter = SyncCredentialsAdapter(
            secureVaultErrorReporter: MockSecureVaultReporting(),
            syncErrorHandler: CapturingAdapterErrorHandler(),
            tld: TLD())
        syncCreditCardsAdapter = SyncCreditCardsAdapter(
            secureVaultErrorReporter: MockSecureVaultReporting(),
            syncErrorHandler: CapturingAdapterErrorHandler())
        featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [.syncSeamlessAccountSwitching])
        syncAutoRestoreHandler = MockSyncAutoRestoreHandler()
        syncAutoRestoreHandler.isAutoRestoreFeatureEnabled = true
        vc = SyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
    }

    @MainActor
    func testPairingLaunchAuthenticatesOnceForActiveAndInactiveSync() async {
        let sources = [SyncSettingsViewController.SourceConstants.pairingFromDuckCom,
                       SyncSettingsViewController.SourceConstants.pairingFromDuckAI]
        for source in sources {
            for state in [SyncAuthState.active, .inactive] {
                ddgSyncing.authState = state
                let controller = PairingLaunchSyncSettingsViewController(
                    syncService: ddgSyncing,
                    syncBookmarksAdapter: syncBookmarksAdapter,
                    syncCredentialsAdapter: syncCredentialsAdapter,
                    syncCreditCardsAdapter: syncCreditCardsAdapter,
                    appSettings: AppSettingsMock(),
                    syncPausedStateManager: errorHandler,
                    source: source,
                    featureFlagger: featureFlagger,
                    syncAutoRestoreHandler: syncAutoRestoreHandler,
                    syncPromoStorage: MockKeyValueStore().keyedStoring(),
                    syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false }))
                let authentication = expectation(description: "Authenticates before scanner presentation")
                authentication.assertForOverFulfill = true
                controller.onAuthenticate = { authentication.fulfill() }

                controller.loadViewIfNeeded()
                XCTAssertEqual(controller.authenticationCount, 0)
                for _ in 0..<2 {
                    controller.beginAppearanceTransition(true, animated: false)
                    controller.endAppearanceTransition()
                    controller.beginAppearanceTransition(false, animated: false)
                    controller.endAppearanceTransition()
                }
                await fulfillment(of: [authentication], timeout: 2)

                XCTAssertEqual(controller.authenticationCount, 1)
                XCTAssertNil(controller.scanCodeViewModel)
                XCTAssertNil(controller.pairingInfo)
                XCTAssertEqual(controller.source, source)
            }
        }
    }

    override func tearDown() {
        cancellables = nil
        errorHandler = nil
        vc = nil
        syncBookmarksAdapter = nil
        syncCredentialsAdapter = nil
        syncCreditCardsAdapter = nil
        featureFlagger = nil
        syncAutoRestoreHandler = nil
        super.tearDown()
    }

    @MainActor
    private func makeNotificationDestinationController() -> SyncSettingsViewController {
        SyncSettingsViewController(syncService: ddgSyncing, syncBookmarksAdapter: syncBookmarksAdapter,
                                   syncCredentialsAdapter: syncCredentialsAdapter, syncCreditCardsAdapter: syncCreditCardsAdapter,
                                   syncPausedStateManager: errorHandler, featureFlagger: featureFlagger,
                                   syncAutoRestoreHandler: syncAutoRestoreHandler,
                                   syncPromoStorage: MockKeyValueStore().keyedStoring(),
                                   syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false }))
    }

    @MainActor
    private func setPendingLoginEvents(_ events: [SyncLoginEvent]) async {
        let updated = expectation(description: "Pending login events updated")
        vc.viewModel.$pendingLoginEvents.filter { $0.map(\.id) == events.map(\.id) }.prefix(1)
            .sink { _ in updated.fulfill() }
            .store(in: &cancellables)
        ddgSyncing.pendingLoginEventsStub = events
        await fulfillment(of: [updated], timeout: 1)
    }

    @MainActor
    func testNewDeviceCardUsesPendingNamesAndOnlyRequiresAuditLogFlag() async {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        vc = makeNotificationDestinationController()
        await setPendingLoginEvents([.init(id: "first", occurredAt: Date(), deviceName: "Dave’s iPhone")])
        XCTAssertTrue(vc.viewModel.isNewDevicesCardVisible)
        XCTAssertEqual(vc.viewModel.newDevicesCardTitle, "New synced device")
        XCTAssertEqual(vc.viewModel.newDevicesCardMessage, "Dave’s iPhone has been added to Sync & Backup.")
        await setPendingLoginEvents([
            .init(id: "first", occurredAt: Date(), deviceName: "Dave’s iPhone"),
            .init(id: "second", occurredAt: Date(), deviceName: "MacBook Pro"),
            .init(id: "third", occurredAt: Date(), deviceName: "iPad")])
        XCTAssertEqual(vc.viewModel.newDevicesCardTitle, "New synced devices")
        for name in ["Dave’s iPhone", "MacBook Pro", "iPad"] {
            XCTAssertTrue(vc.viewModel.newDevicesCardMessage.contains(name))
        }
        XCTAssertTrue(vc.viewModel.newDevicesCardMessage.hasSuffix("have been added to Sync & Backup."))
    }

    @MainActor
    func testCardDeduplicatesNamesAndLimitsDisplayButDismissesAllEvents() async {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        vc = makeNotificationDestinationController()
        await setPendingLoginEvents((0..<2).map { .init(id: "duplicate-\($0)", occurredAt: Date(), deviceName: "Phone") })
        XCTAssertEqual(vc.viewModel.newDevicesCardTitle, "New synced device")
        XCTAssertEqual(vc.viewModel.newDevicesCardMessage, "Phone has been added to Sync & Backup.")
        let events = (0..<10).map { SyncLoginEvent(id: "event-\($0)", occurredAt: Date(), deviceName: "Device \($0)") }
        await setPendingLoginEvents(Array(events.prefix(8)))
        XCTAssertFalse(vc.viewModel.newDevicesCardMessage.contains("more"))
        await setPendingLoginEvents(events + [.init(id: "duplicate", occurredAt: Date(), deviceName: "Device 0")])
        XCTAssertTrue(vc.viewModel.newDevicesCardMessage.contains("2 more"))
        XCTAssertFalse(vc.viewModel.newDevicesCardMessage.contains("Device 8"))
        let ids = Set(vc.viewModel.pendingLoginEvents.map(\.id))
        vc.viewModel.dismissPendingLoginEvents(withIDs: ids)
        XCTAssertEqual(ddgSyncing.dismissedPendingLoginEventIDs, [ids])
        XCTAssertTrue(ddgSyncing.pendingLoginEventsStub.isEmpty)
    }

    @MainActor
    func testNewDeviceCardTracksRuntimeAuditFlagAndEmptyState() async {
        await setPendingLoginEvents([.init(id: "first", occurredAt: Date(), deviceName: "Phone")])
        XCTAssertFalse(vc.viewModel.isNewDevicesCardVisible)
        let enabled = expectation(description: "Audit flag enabled")
        vc.viewModel.$isDeviceActivityAvailable.filter { $0 }.prefix(1)
            .sink { _ in enabled.fulfill() }.store(in: &cancellables)
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        featureFlagger.triggerUpdate()
        await fulfillment(of: [enabled], timeout: 1)
        XCTAssertTrue(vc.viewModel.isNewDevicesCardVisible)

        let disabled = expectation(description: "Audit flag disabled")
        vc.viewModel.$isDeviceActivityAvailable.filter { !$0 }.prefix(1)
            .sink { _ in disabled.fulfill() }.store(in: &cancellables)
        featureFlagger.enabledFeatureFlags = [.syncLoginNotification]
        featureFlagger.triggerUpdate()
        await fulfillment(of: [disabled], timeout: 1)
        XCTAssertFalse(vc.viewModel.isNewDevicesCardVisible)
        await setPendingLoginEvents([])
        XCTAssertTrue(vc.viewModel.pendingLoginEvents.isEmpty)
    }

    @MainActor
    func testCardDismissalRemovesOnlyDisplayedIDsWithoutReviewingActivity() async throws {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        vc = makeNotificationDestinationController()
        let first = SyncLoginEvent(id: "first", occurredAt: Date(timeIntervalSince1970: 100), deviceName: "Phone")
        let later = SyncLoginEvent(id: "later", occurredAt: first.occurredAt, deviceName: "Another phone")
        await setPendingLoginEvents([first])
        let displayedIDs = Set(vc.viewModel.pendingLoginEvents.map(\.id))
        await setPendingLoginEvents([first, later])
        let updated = expectation(description: "Only the later login remains")
        vc.viewModel.$pendingLoginEvents.filter { $0.map(\.id) == ["later"] }.prefix(1)
            .sink { _ in updated.fulfill() }.store(in: &cancellables)
        vc.viewModel.dismissPendingLoginEvents(withIDs: displayedIDs)
        await fulfillment(of: [updated], timeout: 1)
        XCTAssertEqual(ddgSyncing.dismissedPendingLoginEventIDs, [["first"]])
        XCTAssertNil(try ddgSyncing.auditLogReviewState(for: "account")?.reviewedThrough)
        XCTAssertFalse(vc.viewModel.isDeviceActivityPresented)
    }

    @MainActor
    func testOpeningDeviceActivityDismissesCardWithoutReviewingActivity() async {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        vc = makeNotificationDestinationController()
        await setPendingLoginEvents([.init(id: "first", occurredAt: Date(), deviceName: "Phone")])
        vc.viewModel.showDeviceActivity()
        XCTAssertTrue(vc.viewModel.isDeviceActivityPresented)
        vc.viewModel.deviceActivityDidOpen()
        await setPendingLoginEvents([.init(id: "later", occurredAt: Date(), deviceName: "Later phone")])
        XCTAssertEqual(ddgSyncing.dismissedPendingLoginEventIDs, [["first"]])
        XCTAssertEqual(vc.viewModel.pendingLoginEvents.map(\.id), ["later"])
        XCTAssertNil(try? ddgSyncing.auditLogReviewState(for: "account"))
    }

    @MainActor
    func testNotificationOpensActivityBeforePendingLoginPublisherDelivers() async {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        ddgSyncing.pendingLoginEventsStub = [.init(id: "first", occurredAt: Date(), deviceName: "Phone")]
        vc = makeNotificationDestinationController()
        vc.showDeviceActivity()
        XCTAssertTrue(vc.viewModel.pendingLoginEvents.isEmpty)
        vc.viewModel.deviceActivityDidOpen()
        XCTAssertEqual(ddgSyncing.dismissedPendingLoginEventIDs, [["first"]])
        XCTAssertTrue(ddgSyncing.pendingLoginEventsStub.isEmpty)

        await setPendingLoginEvents([.init(id: "later", occurredAt: Date(), deviceName: "Later phone")])
        XCTAssertTrue(vc.viewModel.isNewDevicesCardVisible)
    }

    @MainActor
    func testReviewActivityNavigatesFromTheVisibleCard() async throws {
        try await assertOpeningDeviceActivityDismissesCard(fromNotification: false)
    }

    @MainActor
    func testNotificationNavigationDismissesCardWhenDestinationAppears() async throws {
        try await assertOpeningDeviceActivityDismissesCard(fromNotification: true)
    }

    @MainActor
    private func assertOpeningDeviceActivityDismissesCard(fromNotification: Bool) async throws {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        ddgSyncing.account = SyncAccount(deviceId: "this", deviceName: "Phone", deviceType: "phone", userId: "account",
                                         primaryKey: Data(), secretKey: Data(), token: "token", state: .active)
        vc = makeNotificationDestinationController()
        await setPendingLoginEvents([.init(id: "first", occurredAt: Date(), deviceName: "Phone")])
        let appeared = expectation(description: "Settings appeared")
        let host = UIHostingController(rootView: NavigationView {
            vc.rootView.onAppear { appeared.fulfill() }
        }.navigationViewStyle(.stack))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }
        await fulfillment(of: [appeared], timeout: 3)
        XCTAssertEqual(ddgSyncing.auditLogPageReadCount, 0)
        XCTAssertTrue(ddgSyncing.dismissedPendingLoginEventIDs.isEmpty)
        let loaded = expectation(description: "Device Activity appeared and loaded its page")
        let activityModel = try XCTUnwrap(vc.viewModel.deviceActivityViewModel)
        activityModel.$hasLoaded.filter { $0 }.prefix(1)
            .sink { _ in loaded.fulfill() }.store(in: &cancellables)
        if fromNotification {
            vc.showDeviceActivity()
        } else {
            // The card and the settings row use the same presentation action.
            vc.viewModel.showDeviceActivity()
        }
        await fulfillment(of: [loaded], timeout: 3)
        XCTAssertEqual(ddgSyncing.auditLogPageReadCount, 1)
        XCTAssertEqual(ddgSyncing.dismissedPendingLoginEventIDs, [["first"]])
        XCTAssertNil(try ddgSyncing.auditLogReviewState(for: "account")?.reviewedThrough)
        await setPendingLoginEvents([.init(id: "later", occurredAt: Date(), deviceName: "Later phone")])
        XCTAssertEqual(vc.viewModel.pendingLoginEvents.map(\.id), ["later"])
    }

    @MainActor
    func testFailedDismissalKeepsCardAndLogoutHidesIt() async {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        vc = makeNotificationDestinationController()
        await setPendingLoginEvents([.init(id: "first", occurredAt: Date(), deviceName: "Phone")])
        ddgSyncing.dismissPendingLoginEventsError = URLError(.cannotWriteToFile)
        vc.viewModel.dismissPendingLoginEvents(withIDs: ["first"])
        XCTAssertTrue(vc.viewModel.isNewDevicesCardVisible)
        XCTAssertEqual(ddgSyncing.pendingLoginEventsStub.count, 1)
        let loggedOut = expectation(description: "Sync disabled")
        vc.viewModel.$isSyncEnabled.filter { !$0 }.prefix(1)
            .sink { _ in loggedOut.fulfill() }.store(in: &cancellables)
        ddgSyncing.authState = .inactive
        await fulfillment(of: [loggedOut], timeout: 1)
        XCTAssertFalse(vc.viewModel.isNewDevicesCardVisible)
        await setPendingLoginEvents([])
        XCTAssertTrue(vc.viewModel.pendingLoginEvents.isEmpty)
    }

    @MainActor
    func testNotificationDestinationOpensImmediatelyAfterInitializationWithFlagEnabled() {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        let controller = makeNotificationDestinationController()
        controller.showDeviceActivity()
        XCTAssertTrue(controller.viewModel.isDeviceActivityAvailable)
        XCTAssertTrue(controller.viewModel.isDeviceActivityPresented)
    }

    @MainActor
    func testNotificationDestinationKeepsAlreadyOpenActivityInPlace() {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        let controller = makeNotificationDestinationController()
        let navigation = UINavigationController(rootViewController: controller)
        let activity = UIViewController()
        navigation.pushViewController(activity, animated: false)
        controller.viewModel.isDeviceActivityPresented = true
        controller.showDeviceActivity()
        XCTAssertTrue(navigation.topViewController === activity)
        XCTAssertTrue(controller.viewModel.isDeviceActivityPresented)
    }

    @MainActor
    func testNotificationDestinationDismissesSheetBeforeReturningToSync() async throws {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        let controller = makeNotificationDestinationController()
        let navigation = UINavigationController(rootViewController: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        let details = UIViewController()
        navigation.pushViewController(details, animated: false)
        let sheet = UIViewController()
        let presented = expectation(description: "Device sheet presented")
        navigation.present(sheet, animated: false) { presented.fulfill() }
        await fulfillment(of: [presented], timeout: 2)
        let opened = expectation(description: "Activity opens after dismissal")
        controller.viewModel.$isDeviceActivityPresented.filter { $0 }.prefix(1)
            .sink { _ in opened.fulfill() }.store(in: &cancellables)
        controller.showDeviceActivity()
        await fulfillment(of: [opened], timeout: 2)
        XCTAssertNil(navigation.presentedViewController)
        XCTAssertFalse(navigation.viewControllers.contains(details))
        XCTAssertTrue(controller.viewModel.isDeviceActivityPresented)
    }

    @MainActor
    func testNotificationDestinationDismissesPairingScannerAndCodeSheet() async throws {
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        let controller = makeNotificationDestinationController()
        let navigation = UINavigationController(rootViewController: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }

        let scanner = UINavigationController(rootViewController: UIViewController())
        scanner.modalPresentationStyle = .fullScreen
        await withCheckedContinuation { continuation in
            navigation.present(scanner, animated: false) { continuation.resume() }
        }
        let codeSheet = UIViewController()
        codeSheet.modalPresentationStyle = .pageSheet
        await withCheckedContinuation { continuation in
            scanner.present(codeSheet, animated: false) { continuation.resume() }
        }
        XCTAssertTrue(navigation.presentedViewController === scanner)
        XCTAssertTrue(scanner.presentedViewController === codeSheet)
        XCTAssertTrue(codeSheet.viewIfLoaded?.window === window)

        let opened = expectation(description: "Activity opens after both pairing screens are dismissed")
        controller.viewModel.$isDeviceActivityPresented.filter { $0 }.prefix(1)
            .sink { _ in
                XCTAssertNil(navigation.presentedViewController)
                XCTAssertNil(scanner.viewIfLoaded?.window)
                XCTAssertNil(codeSheet.viewIfLoaded?.window)
                opened.fulfill()
            }.store(in: &cancellables)
        controller.showDeviceActivity()
        await fulfillment(of: [opened], timeout: 2)
    }

    @MainActor
    func testNotificationDestinationOpensOnlyWhenDeviceActivityIsAvailable() async {
        vc.showDeviceActivity()
        XCTAssertFalse(vc.viewModel.isDeviceActivityPresented)
        let enabled = expectation(description: "Audit log enabled")
        vc.viewModel.$isDeviceActivityAvailable.filter { $0 }.prefix(1)
            .sink { _ in enabled.fulfill() }.store(in: &cancellables)
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        featureFlagger.triggerUpdate()
        await fulfillment(of: [enabled], timeout: 1)
        vc.showDeviceActivity()
        XCTAssertTrue(vc.viewModel.isDeviceActivityPresented)
        vc.showDeviceActivity()
        XCTAssertTrue(vc.viewModel.isDeviceActivityPresented)
        let disabled = expectation(description: "Audit log disabled")
        vc.viewModel.$isDeviceActivityAvailable.filter { !$0 }.prefix(1)
            .sink { _ in disabled.fulfill() }.store(in: &cancellables)
        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()
        await fulfillment(of: [disabled], timeout: 1)
        XCTAssertFalse(vc.viewModel.isDeviceActivityPresented)
    }

    @MainActor
    func testWhenSyncSettingsAreShownThenSyncUIVersionIsV2() {
        XCTAssertEqual(vc.syncUIVersion, "v2")
        XCTAssertEqual(vc.uiVersionParameters, [PixelParameters.uiVersion: "v2"])
    }

    @MainActor
    func testDeviceActivityAvailabilityTracksAuditLogFeatureFlagUpdates() async {
        XCTAssertNotNil(vc.viewModel.deviceActivityViewModel)
        XCTAssertTrue(vc.rootView.model === vc.viewModel)
        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()
        XCTAssertFalse(vc.viewModel.isDeviceActivityAvailable)

        let enabled = expectation(description: "Device Activity is enabled when the audit log flag turns on")
        vc.viewModel.$isDeviceActivityAvailable
            .filter { $0 }
            .prefix(1)
            .sink { _ in enabled.fulfill() }
            .store(in: &cancellables)

        // Login notifications remain disabled; history is gated only by the audit-log flag.
        featureFlagger.enabledFeatureFlags = [.syncLoginAuditLog]
        featureFlagger.triggerUpdate()
        await fulfillment(of: [enabled], timeout: 1.0)
        XCTAssertTrue(vc.viewModel.isDeviceActivityAvailable)

        let disabled = expectation(description: "Device Activity is hidden when the audit log flag turns off")
        vc.viewModel.$isDeviceActivityAvailable
            .filter { !$0 }
            .prefix(1)
            .sink { _ in disabled.fulfill() }
            .store(in: &cancellables)

        featureFlagger.enabledFeatureFlags = []
        featureFlagger.triggerUpdate()
        await fulfillment(of: [disabled], timeout: 1.0)
        XCTAssertFalse(vc.viewModel.isDeviceActivityAvailable)
    }

    @MainActor
    func testSyncNotificationUIRequiresBothFlagsAndTracksRuntimeChanges() async {
        XCTAssertNotNil(vc.viewModel.notificationSettingsViewModel)
        for flags: [FeatureFlag] in [[], [.syncLoginAuditLog], [.syncLoginNotification],
                                    [.syncLoginAuditLog, .syncLoginNotification], []] {
            let updated = expectation(description: "Notification settings flags applied")
            vc.viewModel.$areSyncNotificationsAvailable.dropFirst().prefix(1)
                .sink { _ in updated.fulfill() }.store(in: &cancellables)
            featureFlagger.enabledFeatureFlags = flags
            featureFlagger.triggerUpdate()
            await fulfillment(of: [updated], timeout: 1)
            XCTAssertEqual(vc.viewModel.areSyncNotificationsAvailable,
                           flags.contains(.syncLoginAuditLog) && flags.contains(.syncLoginNotification))
        }
    }

    @MainActor
    func testDeviceActivityViewReviewsHistoryAfterThreeSeconds() async throws {
        let activeScene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let accountID = UUID().uuidString
        let entries = (0..<40).map { index in
            DeviceActivityEntry(id: "\(accountID)-event-\(index)",
                                action: .synced,
                                date: Date(timeIntervalSince1970: 1_000 - Double(index)),
                                deviceName: "Device \(index)",
                                deviceType: "phone")
        }
        var isBaselineFetch = true
        var reviewState: DeviceActivityReviewState?
        let model = DeviceActivityViewModel(accountIdentifier: { accountID }, makePageFetcher: {
            {
                if isBaselineFetch {
                    return DeviceActivityPage(entries: [DeviceActivityEntry(id: "baseline",
                                                                           action: .synced,
                                                                           date: Date(timeIntervalSince1970: 100),
                                                                           deviceName: "Baseline",
                                                                           deviceType: "phone")], hasMore: false)
                }
                return DeviceActivityPage(entries: entries, hasMore: false)
            }
        }, loadReviewState: { _ in reviewState }, saveReviewState: { _, value in reviewState = value })
        await model.loadIfNeeded()
        isBaselineFetch = false
        model.cancelAndClear()

        let previousKeyWindow = activeScene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: activeScene)
        window.rootViewController = UIHostingController(rootView: NavigationView {
            DeviceActivityView(model: model)
        })
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        attachScreenshot(of: window, named: "Device Activity unseen highlight")

        let firstEntry = try XCTUnwrap(entries.first)
        XCTAssertFalse(model.isSeen(firstEntry))
        let deadline = Date().addingTimeInterval(8)
        while !model.isSeen(firstEntry), Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        XCTAssertTrue(model.isSeen(firstEntry))
        XCTAssertTrue(entries.allSatisfy { model.isSeen($0) })
        XCTAssertEqual(reviewState?.reviewedThrough, entries.first?.date)
        attachScreenshot(of: window, named: "Device Activity after three seconds on screen")
    }

    @MainActor
    func testDeviceActivityViewReviewsHistoryAfterEmptyPages() async throws {
        let activeScene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let entry = DeviceActivityEntry(id: "event", action: .synced, date: Date(timeIntervalSince1970: 101),
                                        deviceName: "iPhone", deviceType: "phone")
        var requests = 0
        var reviewState = DeviceActivityReviewState(reviewedThrough: Date(timeIntervalSince1970: 100), isInitialized: true)
        let model = DeviceActivityViewModel(accountIdentifier: { "account" }, makePageFetcher: {
            {
                requests += 1
                if requests <= 5 { return DeviceActivityPage(entries: [], hasMore: true) }
                return DeviceActivityPage(entries: [entry], hasMore: false)
            }
        }, loadReviewState: { _ in reviewState }, saveReviewState: { _, value in reviewState = value }, sleep: { duration in
            // Skip only empty-page pacing; keep the real review delay in this hosted view test.
            if duration == 2_000_000_000 { return }
            try await Task.sleep(nanoseconds: duration)
        })
        let previousKeyWindow = activeScene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: activeScene)
        window.rootViewController = UIHostingController(rootView: NavigationView {
            DeviceActivityView(model: model)
        })
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }

        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(requests, 6)
        XCTAssertEqual(model.entries, [entry])
        XCTAssertFalse(model.isLoading)
        XCTAssertNil(model.error)
        attachScreenshot(of: window, named: "Device Activity loaded automatically after empty pages")
        XCTAssertFalse(model.isSeen(entry))
        let deadline = Date().addingTimeInterval(8)
        while !model.isSeen(entry), Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(model.isSeen(entry))
        XCTAssertEqual(reviewState.reviewedThrough, entry.date)
    }

    @MainActor
    private func attachScreenshot(of window: UIWindow, named name: String) {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func test_WhenSyncPausedIsTrue_andChangePublished_isSyncPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncPaused published")
        vc.viewModel.$isSyncPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            errorHandler.isSyncPaused = true
            errorHandler.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    @MainActor
    func test_WhenSyncBookmarksPausedIsTrue_andChangePublished_isSyncBookmarksPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncBookmarksPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncBookmarksPaused published")
        vc.viewModel.$isSyncBookmarksPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            errorHandler.isSyncBookmarksPaused = true
            errorHandler.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    @MainActor
    func test_WhenSyncCredentialsPausedIsTrue_andChangePublished_isSyncCredentialsPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncCredentialsPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncCredentialsPaused published")
        vc.viewModel.$isSyncCredentialsPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            errorHandler.isSyncCredentialsPaused = true
            errorHandler.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    @MainActor
    func test_WhenSyncCreditCardsPausedIsTrue_andChangePublished_isSyncCreditCardsPausedIsUpdated() async {
        let expectation2 = XCTestExpectation(description: "isSyncCreditCardsPaused received the update")
        let expectation1 = XCTestExpectation(description: "isSyncCreditCardsPaused published")
        vc.viewModel.$isSyncCreditCardsPaused
            .dropFirst()
            .sink { isPaused in
                XCTAssertTrue(isPaused)
                expectation2.fulfill()
            }
            .store(in: &cancellables)

        Task {
            errorHandler.isSyncCreditCardsPaused = true
            errorHandler.isSyncPausedChangedPublisher.send()
            expectation1.fulfill()
        }

        await self.fulfillment(of: [expectation1, expectation2], timeout: 5.0)
    }

    @MainActor
    func test_WhenAccountRemoved_ErrorHandlerSyncDidTurnOffCalled() async {
        let deletion = Task { await vc.confirmAndDeleteAllData() }
        await Task.yield()

        vc.onConfirmAndDeleteAllData?()
        let didDelete = await deletion.value

        XCTAssertTrue(didDelete)
        XCTAssertTrue(errorHandler.syncDidTurnOffCalled)
    }

    @MainActor
    func testWhenEnablingAutoRestoreByDefaultAndFeatureEnabledAndNoExistingDecisionThenPersistsDefaultEnabledDecision() {
        syncAutoRestoreHandler.isAutoRestoreFeatureEnabled = true
        syncAutoRestoreHandler.existingAutoRestoreDecision = nil

        vc.enableAutoRestoreByDefaultIfNeeded()

        XCTAssertEqual(syncAutoRestoreHandler.persistedDecisions, [true])
    }

    @MainActor
    func testWhenEnablingAutoRestoreByDefaultAndExistingDecisionThenDoesNotPersistDefaultDecision() {
        syncAutoRestoreHandler.isAutoRestoreFeatureEnabled = true
        syncAutoRestoreHandler.existingAutoRestoreDecision = false

        vc.enableAutoRestoreByDefaultIfNeeded()

        XCTAssertTrue(syncAutoRestoreHandler.persistedDecisions.isEmpty)
    }

    @MainActor
    func testWhenViewWillAppearThenAutoRestoreDecisionIsRefreshedFromHandler() {
        syncAutoRestoreHandler.isAutoRestoreFeatureEnabled = true
        syncAutoRestoreHandler.existingAutoRestoreDecision = false
        vc.loadViewIfNeeded()

        syncAutoRestoreHandler.existingAutoRestoreDecision = true
        vc.viewWillAppear(false)

        XCTAssertEqual(vc.viewModel.isAutoRestoreEnabled, true)
    }

    @MainActor
    func testWhenAutoRestoreIsEligibleThenHasPreservedSyncAccountConflictForSetupIsTrue() {
        syncAutoRestoreHandler.isEligibleForAutoRestoreValue = true

        XCTAssertTrue(vc.isPreservedAccountPromptNeeded())
    }

    @MainActor
    func testWhenAutoRestoreIsNotEligibleThenHasPreservedSyncAccountConflictForSetupIsFalse() {
        syncAutoRestoreHandler.isEligibleForAutoRestoreValue = false

        XCTAssertFalse(vc.isPreservedAccountPromptNeeded())
    }

    @MainActor
    func testWhenPairingV2ExchangePresenterStartFailsThenFiresFailureContextPixel() async {
        featureFlagger.enabledFeatureFlags.append(.exchangeKeysToSyncWithAnotherDevice)
        ddgSyncing.account = SyncAccount(
            deviceId: "device-id",
            deviceName: "iPhone",
            deviceType: "iPhone",
            userId: "user-id",
            primaryKey: Data(),
            secretKey: Data(),
            token: "token",
            state: .active
        )
        await assertPairingV2PresenterStartFailurePixel(source: .exchange, myRole: "host") { connectionController, failure in
            connectionController.startExchangeModeError = failure
        }
    }

    @MainActor
    func testWhenPairingV2ConnectPresenterStartFailsThenFiresFailureContextPixel() async {
        featureFlagger.enabledFeatureFlags.append(.exchangeKeysToSyncWithAnotherDevice)
        ddgSyncing.account = nil
        await assertPairingV2PresenterStartFailurePixel(source: .connect, myRole: "joiner") { connectionController, failure in
            connectionController.startConnectModeError = failure
        }
    }

    @MainActor
    private func assertPairingV2PresenterStartFailurePixel(source: SyncSetupSource,
                                                           myRole: String,
                                                           configure: (MockSyncConnectionControlling, PairingV2OperationFailure) -> Void) async {
        let context = PairingV2FailureContext(stage: .presenterOpenOwnChannel, kind: .httpError)
        let connectionController = MockSyncConnectionControlling()
        let failure = PairingV2OperationFailure(
            context: context,
            underlyingError: SyncError.unexpectedStatusCode(500)
        )
        configure(connectionController, failure)
        vc.connectionController = connectionController

        // PixelKit.fire delivers through whatever PixelKit.shared was configured with, not through
        // this class's own injected pixelFiring, so the pixel is observed by configuring a real
        // PixelKit instance with a capturing fireRequest rather than by mocking a dependency.
        // The failure path is reached asynchronously, so wait for the pixel rather than reading
        // `firedPixels` straight after the call.
        let pixelExpectation = expectation(description: "fires Pairing V2 presenter start failure pixel")
        pixelExpectation.assertForOverFulfill = false
        var firedPixels: [(name: String, parameters: [String: String])] = []
        let pixelKitDefaults = UserDefaults(suiteName: "test_\(UUID().uuidString)")!
        PixelKit.setUp(dryRun: false,
                       appVersion: "1.0.0",
                       session: "test",
                       defaultHeaders: [:],
                       defaults: pixelKitDefaults) { firedPixelName, _, firedParameters, _, _, completion in
            firedPixels.append((firedPixelName, firedParameters))
            if firedPixelName.contains(Pixel.Event.syncSetupEndedFailed.name) {
                pixelExpectation.fulfill()
            }
            completion(true, nil)
        }
        defer { PixelKit.tearDown() }

        vc.showSyncWithAnotherDevice()
        await fulfillment(of: [pixelExpectation], timeout: 5)

        let pixel = firedPixels.first { $0.name.contains(Pixel.Event.syncSetupEndedFailed.name) }
        XCTAssertNotNil(pixel, "fires Pairing V2 presenter start failure pixel")
        XCTAssertEqual(pixel?.parameters[PixelParameters.reason], SyncSetupFailureReason.relayChannelFailure)
        XCTAssertEqual(pixel?.parameters[PixelParameters.source], source.rawValue)
        XCTAssertEqual(pixel?.parameters["my_role"], myRole)
        XCTAssertEqual(pixel?.parameters["pairing_failure_stage"], "presenter_open_own_channel")
        XCTAssertEqual(pixel?.parameters["pairing_failure_kind"], "http_error")
    }

    @MainActor
    func testWhenContinueAfterPreservedAccountRemovalForRecoverThenLocalRemovalIsDeferred() async {
        ddgSyncing.account = SyncAccount(
            deviceId: "device-id",
            deviceName: "iPhone",
            deviceType: "iPhone",
            userId: "user-id",
            primaryKey: Data(),
            secretKey: Data(),
            token: "token",
            state: .inactive
        )

        vc.continueAfterPreservedAccountRemoval(.recover)

        await Task.yield()

        XCTAssertEqual(ddgSyncing.disconnectedDeviceIDs, [])
        XCTAssertEqual(ddgSyncing.removePreservedSyncAccountCallCount, 0)
    }

    @MainActor
    func testWhenDeferredCleanupIsPendingThenConnectionFlowTreatsAccountAsNotReadyForReuse() {
        ddgSyncing.account = SyncAccount(
            deviceId: "device-id",
            deviceName: "iPhone",
            deviceType: "iPhone",
            userId: "user-id",
            primaryKey: Data(),
            secretKey: Data(),
            token: "token",
            state: .inactive
        )

        XCTAssertTrue(vc.shouldUsePreservedAccountForConnectionFlow)

        vc.continueAfterPreservedAccountRemoval(.recover)

        XCTAssertFalse(vc.shouldUsePreservedAccountForConnectionFlow)
    }

    @MainActor
    func testWhenDeferredCleanupIsPendingThenPreServerHookRunsCleanupOnlyOnce() async {
        ddgSyncing.account = SyncAccount(
            deviceId: "device-id",
            deviceName: "iPhone",
            deviceType: "iPhone",
            userId: "user-id",
            primaryKey: Data(),
            secretKey: Data(),
            token: "token",
            state: .inactive
        )

        vc.needsPreservedAccountCleanupBeforeServerOperation = true

        let firstAttemptAllowed = await vc.controllerWillPerformServerSyncOperation(setupRole: .receiver(.connect, .qrCode))
        let secondAttemptAllowed = await vc.controllerWillPerformServerSyncOperation(setupRole: .receiver(.connect, .qrCode))

        XCTAssertTrue(firstAttemptAllowed)
        XCTAssertTrue(secondAttemptAllowed)
        XCTAssertEqual(ddgSyncing.disconnectedDeviceIDs, ["device-id"])
        XCTAssertEqual(ddgSyncing.removePreservedSyncAccountCallCount, 1)
    }

    @MainActor
    func testWhenDeferredCleanupFailsThenPreServerHookBlocksAndRetriesOnNextAttempt() async {
        ddgSyncing.account = SyncAccount(
            deviceId: "device-id",
            deviceName: "iPhone",
            deviceType: "iPhone",
            userId: "user-id",
            primaryKey: Data(),
            secretKey: Data(),
            token: "token",
            state: .inactive
        )
        ddgSyncing.removePreservedSyncAccountError = NSError(domain: "test.local-remove", code: 1)

        vc.needsPreservedAccountCleanupBeforeServerOperation = true

        let firstAttemptAllowed = await vc.controllerWillPerformServerSyncOperation(setupRole: .receiver(.recovery, .pastedCode))

        XCTAssertFalse(firstAttemptAllowed)
        XCTAssertEqual(ddgSyncing.disconnectedDeviceIDs, ["device-id"])
        XCTAssertEqual(ddgSyncing.removePreservedSyncAccountCallCount, 1)

        ddgSyncing.removePreservedSyncAccountError = nil

        let secondAttemptAllowed = await vc.controllerWillPerformServerSyncOperation(setupRole: .receiver(.recovery, .pastedCode))

        XCTAssertTrue(secondAttemptAllowed)
        XCTAssertEqual(ddgSyncing.disconnectedDeviceIDs, ["device-id", "device-id"])
        XCTAssertEqual(ddgSyncing.removePreservedSyncAccountCallCount, 2)
    }

    @MainActor
    func testWhenControllerDidFinishTransmittingRecoveryKeyWithoutWaitingThenShowsSuccess() {
        let spyVC = SpySyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )

        spyVC.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: false)

        XCTAssertEqual(spyVC.viewModel.connectingSheetPhase, .success(.newlySyncing))
        XCTAssertEqual(spyVC.dismissPresentedViewControllerCallCount, 0)
    }

    @MainActor
    func testWhenPeerCancelsPairingThenDismissesPresentedPairingUIAndConnectingSheet() async {
        let spyVC = SpySyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
        spyVC.viewModel.connectingSheetPhase = .connecting(isRecovery: false)

        await spyVC.controllerDidError(.syncCancelledFromOtherDevice, underlyingError: nil, setupRole: .sharer)

        XCTAssertEqual(spyVC.dismissPresentedViewControllerCallCount, 0)
        XCTAssertNil(spyVC.viewModel.connectingSheetPhase)
        XCTAssertEqual(spyVC.presentCallCount, 1)
    }

    @MainActor
    func testWhenLocalConfirmationIsCancelledThenClearsConnectingSheetWithoutShowingError() async {
        let spyVC = SpySyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
        spyVC.viewModel.connectingSheetPhase = .connecting(isRecovery: false)
        spyVC.onPresent = { [weak spyVC] _ in
            let continuation = spyVC?.pairingV2ConfirmationContinuation
            spyVC?.pairingV2ConfirmationContinuation = nil
            spyVC?.pairingV2ConfirmationAlert = nil
            continuation?.resume(returning: false)
        }

        let confirmed = await spyVC.controllerShouldJoinPairingV2Peer(peerName: "Mac", peerKind: .ddg)

        XCTAssertFalse(confirmed)
        XCTAssertNil(spyVC.viewModel.connectingSheetPhase)
        XCTAssertEqual(spyVC.presentCallCount, 1)
    }

    @MainActor
    func testCancelledPairingConfirmationDoesNotPresentAlertOrEndSetup() async {
        let spyVC = SpySyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
        spyVC.viewModel.connectingSheetPhase = .connecting(isRecovery: false)
        let confirmationTask = Task { @MainActor in
            await spyVC.controllerShouldJoinPairingV2Peer(peerName: "Mac", peerKind: .ddg)
        }
        confirmationTask.cancel()
        let confirmed = await confirmationTask.value

        XCTAssertFalse(confirmed)
        XCTAssertEqual(spyVC.presentCallCount, 0)
        XCTAssertNotNil(spyVC.viewModel.connectingSheetPhase)
    }

    @MainActor
    func testWhenPairingSetupIsDismissedThenRemovesScannerAndNestedQRCodeSheet() async {
        let navigationController = UINavigationController(rootViewController: vc)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigationController
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let scanner = UINavigationController(rootViewController: UIViewController())
        vc.scanCodeNavigationController = scanner
        scanner.modalPresentationStyle = .fullScreen
        let qrSheet = UIViewController()
        await withCheckedContinuation { continuation in
            navigationController.present(scanner, animated: false) { continuation.resume() }
        }
        await withCheckedContinuation { continuation in
            scanner.present(qrSheet, animated: false) { continuation.resume() }
        }
        XCTAssertTrue(navigationController.presentedViewController === scanner)
        XCTAssertTrue(scanner.presentedViewController === qrSheet)

        await vc.dismissPairingV2Setup()

        XCTAssertNil(navigationController.presentedViewController)
        XCTAssertNil(scanner.presentingViewController)
        XCTAssertNil(qrSheet.presentingViewController)
        XCTAssertNil(vc.viewModel.connectingSheetPhase)
    }

    @MainActor
    func testWhenAccountIsCreatedDuringPairingThenKeepsSettingsOpenUntilScannerIsDismissed() async throws {
        let settingsVC = try XCTUnwrap(vc)
        let navigationController = UINavigationController(rootViewController: settingsVC)
        let rootViewController = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = rootViewController
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        await withCheckedContinuation { continuation in
            rootViewController.present(navigationController, animated: false) { continuation.resume() }
        }

        let scanner = UINavigationController(rootViewController: UIViewController())
        settingsVC.scanCodeNavigationController = scanner
        scanner.modalPresentationStyle = .fullScreen
        let qrSheet = UIViewController()
        await withCheckedContinuation { continuation in
            navigationController.present(scanner, animated: false) { continuation.resume() }
        }
        await withCheckedContinuation { continuation in
            scanner.present(qrSheet, animated: false) { continuation.resume() }
        }

        settingsVC.controllerDidCreateSyncAccount(shouldShowSyncEnabled: true)

        XCTAssertTrue(rootViewController.presentedViewController === navigationController)
        XCTAssertTrue(navigationController.presentedViewController === scanner)
        XCTAssertFalse(scanner.isBeingDismissed)

        await settingsVC.controllerWillBeginTransmittingRecoveryKey()

        XCTAssertTrue(rootViewController.presentedViewController === navigationController)
        XCTAssertTrue(navigationController.presentingViewController === rootViewController)
        XCTAssertNil(navigationController.presentedViewController)
        XCTAssertNil(scanner.presentingViewController)
        XCTAssertNil(qrSheet.presentingViewController)
        XCTAssertTrue(settingsVC.viewIfLoaded?.window === window)
        XCTAssertEqual(settingsVC.viewModel.connectingSheetPhase, .connecting(isRecovery: false))
    }

    @MainActor
    func testWhenPairingScannerHasBeenDismissedThenCleanupPreservesUnrelatedModal() async {
        let navigationController = UINavigationController(rootViewController: vc)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigationController
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let scanner = UINavigationController(rootViewController: UIViewController())
        vc.scanCodeNavigationController = scanner
        await withCheckedContinuation { continuation in
            navigationController.present(scanner, animated: false) { continuation.resume() }
        }
        await withCheckedContinuation { continuation in
            navigationController.dismiss(animated: false) { continuation.resume() }
        }
        let unrelatedModal = UIViewController()
        await withCheckedContinuation { continuation in
            navigationController.present(unrelatedModal, animated: false) { continuation.resume() }
        }

        await vc.dismissPairingV2Setup()

        XCTAssertTrue(navigationController.presentedViewController === unrelatedModal)
        XCTAssertTrue(navigationController.topViewController === vc)
        await withCheckedContinuation { continuation in
            navigationController.dismiss(animated: false) { continuation.resume() }
        }
    }

    @MainActor
    func testWhenThirdPartyAccountIsAlreadyUpgradedThenDismissesPairingSetupBeforeShowingError() async {
        let navigationController = UINavigationController(rootViewController: vc)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigationController
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let scanner = UINavigationController(rootViewController: UIViewController())
        vc.scanCodeNavigationController = scanner
        scanner.modalPresentationStyle = .fullScreen
        let qrSheet = UIViewController()
        await withCheckedContinuation { continuation in
            navigationController.present(scanner, animated: false) { continuation.resume() }
        }
        await withCheckedContinuation { continuation in
            scanner.present(qrSheet, animated: false) { continuation.resume() }
        }

        await vc.controllerDidError(.thirdPartyAccountAlreadyUpgraded, underlyingError: nil, setupRole: .sharer)

        XCTAssertNil(scanner.presentingViewController)
        XCTAssertNil(qrSheet.presentingViewController)
        let alert = navigationController.presentedViewController as? UIAlertController
        XCTAssertNotNil(alert)
        XCTAssertEqual(alert?.title, SyncErrorMessage.thirdPartyAccountAlreadyUpgraded.title)
        XCTAssertEqual(alert?.message, SyncErrorMessage.thirdPartyAccountAlreadyUpgraded.description)
        XCTAssertTrue(navigationController.topViewController === vc)
        if let alert {
            await withCheckedContinuation { continuation in
                alert.dismiss(animated: false) { continuation.resume() }
            }
        }
    }

    @MainActor
    func testWhenPairingV21StartsWaitingForJoinStatusThenPreservesRecoveryPhase() {
        vc.viewModel.connectingSheetPhase = .connecting(isRecovery: true)

        vc.controllerDidUpdatePairingV2JoinStatus(.waiting)

        XCTAssertEqual(vc.viewModel.connectingSheetPhase, .connecting(isRecovery: true))
    }

    @MainActor
    func testWhenPairingV21CompletesAfterDeviceListUpdateThenShowsSuccess() {
        vc.viewModel.connectingSheetPhase = .waitingForOtherDevice
        syncAutoRestoreHandler.isAutoRestoreFeatureEnabled = true
        syncAutoRestoreHandler.existingAutoRestoreDecision = nil
        let devices = [
            SyncSettingsViewModel.Device(id: "host", name: "Host", type: "phone", isThisDevice: true),
            SyncSettingsViewModel.Device(id: "joiner", name: "Joiner", type: "phone", isThisDevice: false)
        ]
        vc.viewModel.devices = devices

        vc.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: false)

        XCTAssertEqual(vc.viewModel.devices, devices)
        let successDestination = SyncSettingsViewModel.SuccessDestination.newlySyncing
        XCTAssertEqual(vc.viewModel.connectingSheetPhase, .connecting(isRecovery: false, successDestination: successDestination))
        XCTAssertEqual(syncAutoRestoreHandler.persistedDecisions, [true])

        vc.viewModel.connectingAnimationDidFinish()

        XCTAssertEqual(vc.viewModel.connectingSheetPhase, .success(successDestination))
    }

    @MainActor
    func testWhenJoinerWaitsThenReceivesCodeThenReturnsToConnecting() {
        for isRecovery in [false, true] {
            vc.codeCollectionIntent = isRecovery ? .recoverData : .syncAnotherDevice
            vc.viewModel.connectingSheetPhase = .connecting(isRecovery: isRecovery)
            vc.controllerDidUpdatePairingV2JoinStatus(.unknown)
            XCTAssertEqual(vc.viewModel.connectingSheetPhase, .waitingForOtherDevice)

            vc.controllerDidUpdatePairingV2JoinStatus(.waiting)

            XCTAssertEqual(vc.viewModel.connectingSheetPhase, .connecting(isRecovery: isRecovery))
        }
    }

    @MainActor
    func testWhenSyncAccountIsCreatedDuringFlowThenSuccessUsesFullRecoveryCodeScreen() {
        vc.showSyncWithAnotherDevice()
        vc.viewModel.connectingSheetPhase = .waitingForOtherDevice
        ddgSyncing.account = makeSyncAccount(userId: "new-account")
        ddgSyncing.authState = .addingNewDevice

        vc.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: false)

        XCTAssertEqual(vc.viewModel.connectingSheetPhase, .connecting(isRecovery: false, successDestination: .newlySyncing))
    }

    @MainActor
    func testWhenFlowKeepsTheSameSyncAccountThenSuccessUsesShortScreen() {
        ddgSyncing.account = makeSyncAccount(userId: "same-account")
        ddgSyncing.authState = .active
        vc.showSyncWithAnotherDevice()
        vc.viewModel.connectingSheetPhase = .waitingForOtherDevice

        vc.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: false)

        XCTAssertEqual(vc.viewModel.connectingSheetPhase, .connecting(isRecovery: false, successDestination: .alreadySyncing))
    }

    @MainActor
    func testWhenFlowKeepsTheSameSyncAccountWhileAddingDeviceThenSuccessUsesShortScreen() {
        ddgSyncing.account = makeSyncAccount(userId: "same-account")
        ddgSyncing.authState = .addingNewDevice
        vc.showSyncWithAnotherDevice()
        vc.viewModel.connectingSheetPhase = .waitingForOtherDevice

        vc.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: false)

        XCTAssertEqual(vc.viewModel.connectingSheetPhase, .connecting(isRecovery: false, successDestination: .alreadySyncing))
    }

    @MainActor
    func testWhenFlowSwitchesSyncAccountsThenSuccessUsesFullRecoveryCodeScreen() {
        ddgSyncing.account = makeSyncAccount(userId: "starting-account")
        ddgSyncing.authState = .active
        vc.showSyncWithAnotherDevice()
        vc.viewModel.connectingSheetPhase = .waitingForOtherDevice
        ddgSyncing.account = makeSyncAccount(userId: "resulting-account")

        vc.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: false)

        XCTAssertEqual(vc.viewModel.connectingSheetPhase, .connecting(isRecovery: false, successDestination: .newlySyncing))
    }

    private func makeSyncAccount(userId: String) -> SyncAccount {
        SyncAccount(deviceId: "device", deviceName: "Test Device", deviceType: "phone", userId: userId,
                    primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
    }

    @MainActor
    func testWhenControllerDidCreateSyncAccountWithoutShowingSyncEnabledThenDoesNotPresentCompletionUI() {
        let spyVC = SpySyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )

        spyVC.controllerDidCreateSyncAccount(shouldShowSyncEnabled: false)

        XCTAssertNil(spyVC.viewModel.connectingSheetPhase)
    }

    @MainActor
    func testWhenPairingCreatesSyncAccountThenWaitsForConnectionCompletion() {
        let spyVC = SpySyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )

        spyVC.controllerDidCreateSyncAccount(shouldShowSyncEnabled: true)
        XCTAssertNil(spyVC.viewModel.connectingSheetPhase)

        spyVC.controllerDidFinishTransmittingRecoveryKey(shouldWaitForDevicesToChange: false)

        XCTAssertEqual(spyVC.viewModel.connectingSheetPhase, .success(.newlySyncing))
    }

    @MainActor
    func testWhenLegacyConnectCreatesAccountWithConnectingSheetThenCompletionShowsSuccess() {
        let spyVC = SpySyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
        spyVC.viewModel.connectingSheetPhase = .connecting(isRecovery: false)
        syncAutoRestoreHandler.isAutoRestoreFeatureEnabled = true
        syncAutoRestoreHandler.existingAutoRestoreDecision = nil

        spyVC.controllerDidCreateSyncAccount(shouldShowSyncEnabled: true)
        spyVC.controllerDidCompleteAccountConnection(shouldShowSyncEnabled: false, setupSource: .connect, codeSource: .qrCode)

        XCTAssertEqual(
            spyVC.viewModel.connectingSheetPhase,
            .connecting(isRecovery: false, successDestination: .newlySyncing)
        )
        XCTAssertEqual(syncAutoRestoreHandler.persistedDecisions, [true])
    }

    @MainActor
    func testWhenLegacyConnectURLPairingInfoIsPresentThenPairingIsSilentlyDropped() throws {
        let syncCode = SyncCode(recovery: nil,
                                connect: SyncCode.ConnectCode(deviceId: "device-id", secretKey: Data("secret".utf8)),
                                exchangeKey: nil)
        let pairingURL = try legacyPairingURL(for: syncCode)
        let spyVC = try makeSpyVC(pairingURL: pairingURL)

        spyVC.viewDidAppear(false)

        XCTAssertNil(spyVC.pairingInfo)
        XCTAssertEqual(spyVC.askForPairingConfirmationCallCount, 0)
    }

    @MainActor
    func testWhenLegacyRecoveryURLPairingInfoIsPresentThenPairingIsSilentlyDropped() throws {
        let pairingURL = PairingInfo(base64Code: testRecoveryCode, deviceName: "Android")
            .toURL(baseURL: try XCTUnwrap(URL(string: "https://duckduckgo.com")))
        let spyVC = try makeSpyVC(pairingURL: pairingURL)

        spyVC.viewDidAppear(false)

        XCTAssertNil(spyVC.pairingInfo)
        XCTAssertEqual(spyVC.askForPairingConfirmationCallCount, 0)
    }

    @MainActor
    func testWhenLegacyUnparseableURLPairingInfoIsPresentThenPairingIsSilentlyDropped() throws {
        let pairingURL = PairingInfo(base64Code: "not-a-sync-code", deviceName: "Android")
            .toURL(baseURL: try XCTUnwrap(URL(string: "https://duckduckgo.com")))
        let spyVC = try makeSpyVC(pairingURL: pairingURL)

        spyVC.viewDidAppear(false)

        XCTAssertNil(spyVC.pairingInfo)
        XCTAssertEqual(spyVC.askForPairingConfirmationCallCount, 0)
    }

    @MainActor
    func testWhenLegacyExchangeURLPairingInfoIsPresentThenPairingConfirmationIsShown() throws {
        let syncCode = SyncCode(recovery: nil,
                                connect: nil,
                                exchangeKey: SyncCode.ExchangeKey(keyId: "key-id", publicKey: Data("public-key".utf8)))
        let spyVC = try makeSpyVC(pairingURL: legacyPairingURL(for: syncCode))

        spyVC.viewDidAppear(false)

        XCTAssertNotNil(spyVC.pairingInfo)
        XCTAssertEqual(spyVC.askForPairingConfirmationCallCount, 1)
    }

    func test_WhenSyncErrorMessageIsUpdateRequired_ThenDescriptionIsNilForTitleOnlyAlert() {
        XCTAssertEqual(SyncErrorMessage.updateRequired.title, UserText.syncUpdateRequiredTitle)
        XCTAssertEqual(SyncErrorMessage.updateRequired.buttonTitle, UserText.syncSetupErrorGotItButton)
        XCTAssertNil(SyncErrorMessage.updateRequired.description)
    }

    func test_WhenSyncErrorMessageIsUnableToSyncWithDevice_ThenDescriptionIsPresent() {
        XCTAssertEqual(SyncErrorMessage.unableToSyncWithDevice.title, UserText.syncFailedTitle)
        XCTAssertEqual(SyncErrorMessage.unableToSyncWithDevice.description, UserText.syncFailedDescription)
    }

    @MainActor
    func testWhenSignupPixelFailsToSendAfterAccountIsCreatedThenShowsSuccess() async {
        let pixelFiring = PixelKitMock()
        pixelFiring.expectedFireError = URLError(.notConnectedToInternet)
        let settingsVC = makeSignupVC(pixelFiring: pixelFiring)

        await runSimplifiedSignup(on: settingsVC)

        XCTAssertEqual(settingsVC.viewModel.connectingSheetPhase, .success(.newlySyncing))
    }

    @MainActor
    func testWhenSignupSucceedsThenFiresSignupDirectButNotSetupEndedSuccessful() async {
        let pixelFiring = PixelKitMock()
        let settingsVC = makeSignupVC(pixelFiring: pixelFiring)

        await runSimplifiedSignup(on: settingsVC)

        let firedPixelNames = pixelFiring.actualFireCalls.map(\.pixel.name)
        XCTAssertTrue(firedPixelNames.contains(Pixel.Event.syncSignupDirect.name))
        XCTAssertFalse(firedPixelNames.contains(Pixel.Event.syncSetupEndedSuccessful.name))
    }

    @MainActor
    private func makeSignupVC(pixelFiring: PixelKitMock) -> SyncSettingsViewController {
        SyncSettingsViewController(
            syncService: MockDDGSyncing(authState: .inactive, isSyncInProgress: false),
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            pixelFiring: pixelFiring,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
    }

    @MainActor
    private func runSimplifiedSignup(on settingsVC: SyncSettingsViewController) async {
        let viewModel = settingsVC.viewModel
        viewModel.connectingSheetPhase = .syncAnotherDevice(isConnecting: true)
        let finished = expectation(description: "signup flow finishes")
        finished.assertForOverFulfill = false
        viewModel.$connectingSheetPhase
            .dropFirst()
            .sink { phase in
                if phase == .success(.newlySyncing) || phase == .syncAnotherDevice(isConnecting: false) {
                    finished.fulfill()
                }
            }
            .store(in: &cancellables)

        settingsVC.simplifiedCreateAccountAndStartSyncing(optionsViewModel: viewModel)

        await fulfillment(of: [finished], timeout: 5)
    }

    private func legacyPairingURL(for syncCode: SyncCode) throws -> URL {
        let base64Code = try syncCode.toJSON().base64EncodedString()
        return PairingInfo(base64Code: base64Code, deviceName: "Android")
            .toURL(baseURL: try XCTUnwrap(URL(string: "https://duckduckgo.com")))
    }

    @MainActor
    func testWhenOpenedFromBookmarksPromoWithRedesignOnThenShowsSyncAnotherDevicePrompt() async {
        let vc = makeVC(source: SyncSettingsViewController.SourceConstants.bookmarksPromotion,
                        featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.syncPromotionRedesign, .syncImprovedPairingFlow]))
        let promptShown = expectSyncAnotherDevicePrompt(in: vc)

        vc.loadViewIfNeeded()

        await fulfillment(of: [promptShown], timeout: 1)
    }

    @MainActor
    func testWhenOpenedFromPasswordsPromoWithRedesignOnThenShowsSyncAnotherDevicePrompt() async {
        let vc = makeVC(source: SyncSettingsViewController.SourceConstants.passwordsPromotion,
                        featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.syncPromotionRedesign, .syncImprovedPairingFlow]))
        let promptShown = expectSyncAnotherDevicePrompt(in: vc)

        vc.loadViewIfNeeded()

        await fulfillment(of: [promptShown], timeout: 1)
    }

    @MainActor
    func testWhenOpenedFromAIChatPromoWithRedesignOnThenShowsSyncAnotherDevicePrompt() async {
        let vc = makeVC(source: SyncSettingsViewController.SourceConstants.aiChatPromotion,
                        featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.syncPromotionRedesign, .syncImprovedPairingFlow]))
        let promptShown = expectSyncAnotherDevicePrompt(in: vc)

        vc.loadViewIfNeeded()

        await fulfillment(of: [promptShown], timeout: 1)
    }

    @MainActor
    func testWhenOpenedFromAIChatPromoWithRedesignOffThenShowsSyncAnotherDevicePrompt() async {
        let vc = makeVC(source: SyncSettingsViewController.SourceConstants.aiChatPromotion,
                        featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.syncImprovedPairingFlow]))
        let promptShown = expectSyncAnotherDevicePrompt(in: vc)

        vc.loadViewIfNeeded()

        await fulfillment(of: [promptShown], timeout: 1)
    }

    @MainActor
    func testWhenOpenedFromBookmarksPromoWithRedesignOffThenDoesNotStartSetup() async {
        let vc = makeVC(source: SyncSettingsViewController.SourceConstants.bookmarksPromotion,
                        featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.syncImprovedPairingFlow]))
        let promptShown = expectSyncAnotherDevicePrompt(in: vc)
        promptShown.isInverted = true

        vc.loadViewIfNeeded()

        await fulfillment(of: [promptShown], timeout: 0.5)
        XCTAssertFalse(vc.viewModel.isBusy)
    }

    @MainActor
    func testWhenOpenedFromBookmarksPromoWithRedesignOnAndAccountCreationUnavailableThenDoesNotStartSetup() async {
        let syncService = MockDDGSyncing(authState: .inactive, isSyncInProgress: false)
        syncService.featureFlags = SyncFeatureFlags.all.subtracting(.accountCreation)
        let vc = makeVC(source: SyncSettingsViewController.SourceConstants.bookmarksPromotion,
                        featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.syncPromotionRedesign, .syncImprovedPairingFlow]),
                        syncService: syncService)
        let promptShown = expectSyncAnotherDevicePrompt(in: vc)
        promptShown.isInverted = true

        vc.loadViewIfNeeded()

        await fulfillment(of: [promptShown], timeout: 0.5)
        XCTAssertFalse(vc.viewModel.isBusy)
    }

    @MainActor
    func testWhenOpenedFromBookmarksAnotherDevicePromoAndUserAuthenticatesThenStartsSyncWithAnotherDevice() async {
        let vc = makeAuthStubVC(source: SyncSettingsViewController.SourceConstants.bookmarksAnotherDevicePromotion,
                                syncService: MockDDGSyncing(authState: .active, isSyncInProgress: false))
        vc.loadViewIfNeeded()
        XCTAssertNil(vc.codeCollectionIntent)

        vc.viewDidAppear(false)

        await waitUntil { vc.codeCollectionIntent == .syncAnotherDevice }
        XCTAssertEqual(vc.authenticationRequestCount, 1)
        XCTAssertEqual(vc.codeCollectionIntent, .syncAnotherDevice)
    }

    @MainActor
    func testWhenOpenedFromPasswordsAnotherDevicePromoAndUserAuthenticatesThenStartsSyncWithAnotherDevice() async {
        let vc = makeAuthStubVC(source: SyncSettingsViewController.SourceConstants.passwordsAnotherDevicePromotion,
                                syncService: MockDDGSyncing(authState: .active, isSyncInProgress: false))
        vc.loadViewIfNeeded()
        XCTAssertNil(vc.codeCollectionIntent)

        vc.viewDidAppear(false)

        await waitUntil { vc.codeCollectionIntent == .syncAnotherDevice }
        XCTAssertEqual(vc.authenticationRequestCount, 1)
        XCTAssertEqual(vc.codeCollectionIntent, .syncAnotherDevice)
    }

    @MainActor
    func testWhenOpenedFromBookmarksAnotherDevicePromoAndAuthenticationFailsThenDoesNotStartSyncWithAnotherDevice() async {
        let vc = makeAuthStubVC(source: SyncSettingsViewController.SourceConstants.bookmarksAnotherDevicePromotion,
                                syncService: MockDDGSyncing(authState: .active, isSyncInProgress: false))
        vc.authenticationError = .failedToAuthenticate
        vc.loadViewIfNeeded()

        vc.viewDidAppear(false)

        await waitUntil { vc.authenticationRequestCount == 1 }
        await Task.yield()
        XCTAssertNil(vc.codeCollectionIntent)
    }

    @MainActor
    func testWhenOpenedFromBookmarksAnotherDevicePromoAndConnectFlowsUnavailableThenDoesNotStartSyncWithAnotherDevice() async {
        let syncService = MockDDGSyncing(authState: .active, isSyncInProgress: false)
        syncService.featureFlags = SyncFeatureFlags.all.subtracting(.connectFlows)
        let vc = makeAuthStubVC(source: SyncSettingsViewController.SourceConstants.bookmarksAnotherDevicePromotion,
                                syncService: syncService)
        vc.loadViewIfNeeded()

        vc.viewDidAppear(false)
        await Task.yield()

        XCTAssertEqual(vc.authenticationRequestCount, 0)
        XCTAssertNil(vc.codeCollectionIntent)
    }

    @MainActor
    func testWhenOpenedFromBookmarksAnotherDevicePromoThenSyncWithAnotherDeviceStartsOnlyOnce() async {
        let vc = makeAuthStubVC(source: SyncSettingsViewController.SourceConstants.bookmarksAnotherDevicePromotion,
                                syncService: MockDDGSyncing(authState: .active, isSyncInProgress: false))
        vc.loadViewIfNeeded()
        vc.viewDidAppear(false)
        await waitUntil { vc.codeCollectionIntent == .syncAnotherDevice }
        vc.codeCollectionIntent = nil

        vc.viewDidAppear(false)
        await Task.yield()

        XCTAssertEqual(vc.authenticationRequestCount, 1)
        XCTAssertNil(vc.codeCollectionIntent)
    }

    @MainActor
    func testWhenOpenedFromBookmarksAnotherDevicePromoWithSyncInactiveThenDoesNotStartSyncWithAnotherDevice() async {
        let vc = makeAuthStubVC(source: SyncSettingsViewController.SourceConstants.bookmarksAnotherDevicePromotion,
                                syncService: MockDDGSyncing(authState: .inactive, isSyncInProgress: false))
        vc.loadViewIfNeeded()

        vc.viewDidAppear(false)
        await Task.yield()

        XCTAssertEqual(vc.authenticationRequestCount, 0)
        XCTAssertNil(vc.codeCollectionIntent)
    }

    @MainActor
    func testWhenOpenedFromBookmarksPromoWithSyncActiveThenDoesNotStartSyncWithAnotherDevice() {
        let vc = makeVC(source: SyncSettingsViewController.SourceConstants.bookmarksPromotion,
                        featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.syncPromotionRedesign]),
                        syncService: MockDDGSyncing(authState: .active, isSyncInProgress: false))
        vc.loadViewIfNeeded()

        vc.viewDidAppear(false)

        XCTAssertNil(vc.codeCollectionIntent)
    }

    @MainActor
    func testWhenDevicesAreMappedThenSyncedDevicesCountIsStored() {
        let storage: any KeyedStoring<SyncPromoStorageKeys> = MockKeyValueStore().keyedStoring()
        let vc = makeVC(source: SyncSettingsViewController.SourceConstants.bookmarksAnotherDevicePromotion,
                        featureFlagger: MockFeatureFlagger(),
                        syncService: MockDDGSyncing(authState: .active, isSyncInProgress: false),
                        syncPromoStorage: storage)
        storage.syncedDevicesCount = 1

        vc.mapDevices([
            RegisteredDevice(id: "1", name: "iPhone", type: "phone"),
            RegisteredDevice(id: "2", name: "Mac", type: "desktop")
        ])

        XCTAssertEqual(storage.syncedDevicesCount, 2)
    }

    @MainActor
    private func makeVC(source: String,
                        featureFlagger: MockFeatureFlagger,
                        syncService: MockDDGSyncing = MockDDGSyncing(authState: .inactive, isSyncInProgress: false),
                        syncPromoStorage: any KeyedStoring<SyncPromoStorageKeys> = MockKeyValueStore().keyedStoring()) -> SyncSettingsViewController {
        SyncSettingsViewController(
            syncService: syncService,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            source: source,
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: syncPromoStorage,
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
    }

    @MainActor
    private func makeAuthStubVC(source: String, syncService: MockDDGSyncing) -> AuthStubSyncSettingsViewController {
        AuthStubSyncSettingsViewController(
            syncService: syncService,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            source: source,
            featureFlagger: MockFeatureFlagger(),
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
    }

    @MainActor
    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @MainActor
    private func expectSyncAnotherDevicePrompt(in vc: SyncSettingsViewController) -> XCTestExpectation {
        let promptShown = expectation(description: "Sync another device prompt shown")
        vc.viewModel.$connectingSheetPhase
            .first { $0 == .syncAnotherDevice(isConnecting: false) }
            .sink { _ in promptShown.fulfill() }
            .store(in: &cancellables)
        return promptShown
    }

    @MainActor
    private func makeSpyVC(pairingURL: URL) throws -> SpySyncSettingsViewController {
        SpySyncSettingsViewController(
            syncService: ddgSyncing,
            syncBookmarksAdapter: syncBookmarksAdapter,
            syncCredentialsAdapter: syncCredentialsAdapter,
            syncCreditCardsAdapter: syncCreditCardsAdapter,
            syncPausedStateManager: errorHandler,
            pairingInfo: try XCTUnwrap(PairingInfo(url: pairingURL)),
            featureFlagger: featureFlagger,
            syncAutoRestoreHandler: syncAutoRestoreHandler,
            syncPromoStorage: MockKeyValueStore().keyedStoring(),
            syncSetupAttemptTracker: SyncSetupAttemptTracker(wideEvent: WideEventMock(), isEnabled: { false })
        )
    }

    @MainActor
    func testWhenAccountConflictHasMultipleDevicesThenSwitchesWithoutPrompting() async throws {
        vc.codeCollectionIntent = .recoverData
        vc.viewModel.devices = [
            SyncSettingsViewModel.Device(id: "1", name: "iPhone", type: "iPhone", isThisDevice: true),
            SyncSettingsViewModel.Device(id: "2", name: "Macbook Pro", type: "Macbook Pro", isThisDevice: false)
        ]
        var loginCalled = false
        ddgSyncing.spyLogin = { [weak self] _, _, _ in
            guard let self else { return [] }
            XCTAssert(ddgSyncing.disconnectCalled)
            loginCalled = true
            return [RegisteredDevice(id: "1", name: "iPhone", type: "iPhone"),
                    RegisteredDevice(id: "2", name: "Macbook Pro", type: "Macbook Pro")]
        }

        guard let syncCode = try? SyncCode.decodeBase64String(testRecoveryCode),
              let recovery = syncCode.recovery,
              let recoveryKey = try? recovery.defaultCredentialRecoveryKey() else {
            XCTFail("Could not create RecoveryKey from code")
            return
        }

        await vc.controllerDidFindTwoAccountsDuringRecovery(
            recoveryKey,
            setupRole: .sharer,
            shouldPromptBeforeSwitchingAccounts: false,
            shouldDeferEndingFlow: true)

        XCTAssertTrue(loginCalled)
        XCTAssertEqual(vc.viewModel.connectingSheetPhase,
                       .success(.recovery))
    }

    func x_test_syncCodeEntered_accountAlreadyExists_oneDevice_disconnectsThenLogsInAgain() async {
        await setUpWithSingleDevice(id: "1")

        var secondLoginCalled = false

        ddgSyncing.spyLogin = { [weak self] _, _, _ in
            guard let self else { return [] }
            ddgSyncing.spyLogin = { [weak self] _, _, _ in
                secondLoginCalled = true
                guard let self else { return [] }
                // Assert disconnect was called first
                XCTAssert(ddgSyncing.disconnectCalled)
                return [RegisteredDevice(id: "1", name: "iPhone", type: "iPhone"), RegisteredDevice(id: "2", name: "Macbook Pro", type: "Macbook Pro")]
            }
            throw SyncError.accountAlreadyExists
        }

        _ = await vc.syncCodeEntered(code: testRecoveryCode, source: .qrCode)

        XCTAssert(secondLoginCalled)
    }

    func x_test_syncCodeEntered_accountAlreadyExists_oneDevice_updatesDevicesWithReturnedDevices() async throws {
        await setUpWithSingleDevice(id: "1")

        ddgSyncing.spyLogin = { [weak self] _, _, _ in
            self?.ddgSyncing.spyLogin = { _, _, _ in
                return [RegisteredDevice(id: "1", name: "iPhone", type: "iPhone"), RegisteredDevice(id: "2", name: "Macbook Pro", type: "Macbook Pro")]
            }
            throw SyncError.accountAlreadyExists
        }

        _ = await vc.syncCodeEntered(code: testRecoveryCode, source: .qrCode)

        let deviceIDs = await vc.viewModel.devices.flatMap(\.id)
        XCTAssertEqual(deviceIDs, ["1", "2"])
    }

    func x_test_switchAccounts_disconnectsThenLogsInAgain() async throws {
        var loginCalled = false

        ddgSyncing.spyLogin = { [weak self] _, _, _ in
            guard let self else { return [] }
            // Assert disconnect before returning from login to ensure correct order
            XCTAssert(ddgSyncing.disconnectCalled)
            loginCalled = true
            return [RegisteredDevice(id: "1", name: "iPhone", type: "iPhone"), RegisteredDevice(id: "2", name: "Macbook Pro", type: "Macbook Pro")]
        }

        guard let syncCode = try? SyncCode.decodeBase64String(testRecoveryCode),
              let recovery = syncCode.recovery,
              let recoveryKey = try? recovery.defaultCredentialRecoveryKey() else {
            XCTFail("Could not create RecoveryKey from code")
            return
        }

        await vc.switchAccounts(recoveryKey: recoveryKey)

        XCTAssert(loginCalled)
    }

    func x_test_switchAccounts_updatesDevicesWithReturnedDevices() async throws {
        ddgSyncing.spyLogin = { [weak self] _, _, _ in
            guard let self else { return [] }
            // Assert disconnect before returning from login to ensure correct order
            XCTAssert(ddgSyncing.disconnectCalled)
            return [RegisteredDevice(id: "1", name: "iPhone", type: "iPhone"), RegisteredDevice(id: "2", name: "Macbook Pro", type: "Macbook Pro")]
        }

        guard let syncCode = try? SyncCode.decodeBase64String(testRecoveryCode),
              let recovery = syncCode.recovery,
              let recoveryKey = try? recovery.defaultCredentialRecoveryKey() else {
            XCTFail("Could not create RecoveryKey from code")
            return
        }

        await vc.switchAccounts(recoveryKey: recoveryKey)

        let deviceIDs = await vc.viewModel.devices.flatMap(\.id)
        XCTAssertEqual(deviceIDs, ["1", "2"])
    }

    @MainActor
    private func setUpWithSingleDevice(id: String) {
        ddgSyncing.account = SyncAccount(deviceId: id, deviceName: "iPhone", deviceType: "iPhone", userId: "", primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
        ddgSyncing.registeredDevices = [RegisteredDevice(id: id, name: "iPhone", type: "iPhone")]
        vc.viewModel.devices = [SyncSettingsViewModel.Device(id: id, name: "iPhone", type: "iPhone", isThisDevice: true)]
    }
}

@MainActor
private final class AuthStubSyncSettingsViewController: SyncSettingsViewController {

    var authenticationError: UserAuthenticator.AuthError?
    var authenticationRequestCount = 0

    override func authenticateUser(completion: @escaping (UserAuthenticator.AuthError?) -> Void) {
        authenticationRequestCount += 1
        completion(authenticationError)
    }
}

private final class SpySyncSettingsViewController: SyncSettingsViewController {

    var dismissPresentedViewControllerCallCount = 0
    var askForPairingConfirmationCallCount = 0
    var presentCallCount = 0
    var onPresent: ((UIViewController) -> Void)?

    override func dismissPresentedViewController(completion: (() -> Void)? = nil) {
        dismissPresentedViewControllerCallCount += 1
        completion?()
    }

    override func askForPairingConfirmation(deviceName: String) {
        askForPairingConfirmationCallCount += 1
    }

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        presentCallCount += 1
        onPresent?(viewControllerToPresent)
        completion?()
    }
}

@MainActor
private final class PairingLaunchSyncSettingsViewController: SyncSettingsViewController {
    var authenticationCount = 0
    var onAuthenticate: (() -> Void)?

    override func authenticateUser(completion: @escaping (UserAuthenticator.AuthError?) -> Void) {
        authenticationCount += 1
        onAuthenticate?()
        completion(.failedToAuthenticate)
    }
}
