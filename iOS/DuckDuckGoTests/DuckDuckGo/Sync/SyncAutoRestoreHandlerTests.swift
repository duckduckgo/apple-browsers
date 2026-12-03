//
//  SyncAutoRestoreHandlerTests.swift
//  DuckDuckGo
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

import XCTest
import FeatureFlags_iOS
@testable import DDGSync
@testable import DuckDuckGo
@_spi(Testing) import WideEvent

@MainActor
final class SyncAutoRestoreHandlerTests: XCTestCase {

    private var mockDecisionManager: MockSyncAutoRestoreDecisionManager!
    private var mockSyncService: MockSyncAutoRestoreSyncService!
    private var wideEvent: WideEventMock!
    private var isWideEventEnabled = true
    private var tracker: SyncSetupAttemptTracker!
    private var sut: SyncAutoRestoreHandler!

    override func setUp() {
        super.setUp()
        mockDecisionManager = MockSyncAutoRestoreDecisionManager()
        mockSyncService = MockSyncAutoRestoreSyncService()
        wideEvent = WideEventMock()
        isWideEventEnabled = true
        tracker = SyncSetupAttemptTracker(wideEvent: wideEvent, isEnabled: { [unowned self] in isWideEventEnabled })
        sut = SyncAutoRestoreHandler(decisionManager: mockDecisionManager,
                                     syncService: mockSyncService,
                                     syncSetupAttemptTracker: tracker,
                                     featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.syncCanUseV2ConnectFlow]))
    }

    override func tearDown() {
        sut = nil
        tracker = nil
        wideEvent = nil
        mockSyncService = nil
        mockDecisionManager = nil
        super.tearDown()
    }

    func testExistingDecisionForwardsToDecisionManager() {
        mockDecisionManager.existingDecisionValue = true

        XCTAssertEqual(sut.existingDecision(), true)
    }

    func testPersistDecisionForwardsToDecisionManager() throws {
        try sut.persistDecision(true)
        XCTAssertEqual(mockDecisionManager.persistedDecisions, [true])
    }

    func testPersistDecisionWhenDecisionManagerThrowsThenRethrows() {
        mockDecisionManager.persistDecisionError = HandlerTestError.expected

        XCTAssertThrowsError(try sut.persistDecision(true))
        XCTAssertTrue(mockDecisionManager.persistedDecisions.isEmpty)
    }

    func testClearDecisionForwardsToDecisionManager() {
        sut.clearDecision()

        XCTAssertEqual(mockDecisionManager.clearDecisionCallCount, 1)
    }

    func testIsEligibleForAutoRestoreWhenFeatureDisabledReturnsFalse() {
        mockDecisionManager.isAutoRestoreFeatureEnabled = false
        mockDecisionManager.existingDecisionValue = true
        mockSyncService.account = makeAccount()
        mockSyncService.authState = .inactive

        XCTAssertFalse(sut.isEligibleForAutoRestore())
    }

    func testIsEligibleForAutoRestoreWhenDecisionIsFalseReturnsFalse() {
        mockDecisionManager.isAutoRestoreFeatureEnabled = true
        mockDecisionManager.existingDecisionValue = false
        mockSyncService.account = makeAccount()
        mockSyncService.authState = .inactive

        XCTAssertFalse(sut.isEligibleForAutoRestore())
    }

    func testIsEligibleForAutoRestoreWhenAccountMissingReturnsFalse() {
        mockDecisionManager.isAutoRestoreFeatureEnabled = true
        mockDecisionManager.existingDecisionValue = true
        mockSyncService.account = nil
        mockSyncService.authState = .inactive

        XCTAssertFalse(sut.isEligibleForAutoRestore())
    }

    func testIsEligibleForAutoRestoreWhenAuthStateNotInactiveReturnsFalse() {
        mockDecisionManager.isAutoRestoreFeatureEnabled = true
        mockDecisionManager.existingDecisionValue = true
        mockSyncService.account = makeAccount()
        mockSyncService.authState = .active

        XCTAssertFalse(sut.isEligibleForAutoRestore())
    }

    func testIsEligibleForAutoRestoreWhenAllConditionsMetReturnsTrue() {
        mockDecisionManager.isAutoRestoreFeatureEnabled = true
        mockDecisionManager.existingDecisionValue = true
        mockSyncService.account = makeAccount()
        mockSyncService.authState = .inactive

        XCTAssertTrue(sut.isEligibleForAutoRestore())
    }

    func testRestoreFromPreservedAccountWhenSyncThrowsThenThrowsError() async {
        mockSyncService.enableSyncFromPreservedAccountError = HandlerTestError.expected

        do {
            try await sut.restoreFromPreservedAccount(source: .settings)
            XCTFail("Expected restore to throw")
        } catch {
            XCTAssertEqual(mockSyncService.enableSyncFromPreservedAccountCallCount, 1)
        }
    }

    func testRestoreFromPreservedAccountWhenSyncSucceedsCallsThrough() async {
        do {
            try await sut.restoreFromPreservedAccount(source: .settings)
        } catch {
            XCTFail("Expected restore to succeed")
        }

        XCTAssertEqual(mockSyncService.enableSyncFromPreservedAccountCallCount, 1)
    }

    func testOnboardingRestoreSendsSessionRestoreAttemptAsSuccessWhenSyncTurnsOn() async throws {
        mockSyncService.account = makeAccount()

        try await sut.restoreFromPreservedAccount(source: .onboarding)

        XCTAssertEqual(wideEvent.started.count, 1)
        let event = try sentEvent()
        XCTAssertEqual(event.status, .success)
        XCTAssertEqual(event.parameters["context.name"], "session_restore")
        XCTAssertEqual(event.parameters["feature.data.ext.setup_mode"], "recovery")
        XCTAssertEqual(event.parameters["feature.data.ext.initial_setup_mode"], "recovery")
        XCTAssertEqual(event.parameters["feature.data.ext.steps"], "started,preparing_sync")
        XCTAssertEqual(event.parameters["feature.data.ext.last_step"], "preparing_sync")
        XCTAssertEqual(event.parameters["feature.data.ext.existing_account"], "false")
        XCTAssertEqual(event.parameters["feature.data.ext.flow_version"], "v2")
        XCTAssertEqual(event.parameters["feature.data.ext.ui_version"], "v2")
        XCTAssertNotNil(event.parameters["feature.data.ext.preparing_sync_latency_ms_bucketed"])
        XCTAssertNil(event.parameters["feature.data.ext.status_reason"])
    }

    func testOnboardingRestoreSendsUnexpectedFailureWhenSyncEngineFailsToSetUp() async throws {
        mockSyncService.enableSyncFromPreservedAccountError = SyncError.failedToSetupEngine

        try? await sut.restoreFromPreservedAccount(source: .onboarding)

        let event = try sentEvent()
        XCTAssertEqual(event.status, .failure)
        XCTAssertEqual(event.parameters["feature.data.ext.status_reason"], "unexpected_failure")
    }

    func testOnboardingRestoreSendsLocalStorageFailedWithErrorWhenStoreWriteFails() async throws {
        mockSyncService.enableSyncFromPreservedAccountError = NSError(domain: "TestDomain", code: 9)

        try? await sut.restoreFromPreservedAccount(source: .onboarding)

        let event = try sentEvent()
        XCTAssertEqual(event.status, .failure)
        XCTAssertEqual(event.parameters["context.name"], "session_restore")
        XCTAssertEqual(event.parameters["feature.data.ext.status_reason"], "local_storage_failed")
        XCTAssertEqual(event.parameters["feature.data.ext.last_step"], "preparing_sync")
        XCTAssertEqual(event.parameters["feature.data.ext.error.domain"], "TestDomain")
        XCTAssertEqual(event.parameters["feature.data.ext.error.code"], "9")
    }

    func testSettingsRestoreEndsTheOpenSettingsAttemptAsSuccessInRecovery() async throws {
        tracker.start(entryPoint: "settings_page", setupMode: .singleDevice, existingAccount: true, flowVersion: .v2, uiVersion: .v2)
        tracker.recordStep(.restoreOffer)
        tracker.switchMode(to: .recovery)

        try await sut.restoreFromPreservedAccount(source: .settings)

        XCTAssertEqual(wideEvent.started.count, 1)
        let event = try sentEvent()
        XCTAssertEqual(event.status, .success)
        XCTAssertEqual(event.parameters["context.name"], "settings_page")
        XCTAssertEqual(event.parameters["feature.data.ext.setup_mode"], "recovery")
        XCTAssertEqual(event.parameters["feature.data.ext.initial_setup_mode"], "single_device")
        XCTAssertEqual(event.parameters["feature.data.ext.steps"], "started,restore_offer,preparing_sync")
    }

    func testSettingsRestoreThatFinishesAfterANewAttemptStartedLeavesTheNewAttemptOpen() async throws {
        tracker.start(entryPoint: "settings_page", setupMode: .singleDevice, existingAccount: true, flowVersion: .v2, uiVersion: .v2)
        tracker.recordStep(.restoreOffer)
        mockSyncService.onEnableSyncFromPreservedAccount = { [unowned self] in
            tracker.start(entryPoint: "settings_page", setupMode: .multiDevice, existingAccount: true, flowVersion: .v2, uiVersion: .v2)
        }

        try await sut.restoreFromPreservedAccount(source: .settings)

        XCTAssertEqual(wideEvent.started.count, 2)
        let event = try sentEvent()
        XCTAssertEqual(event.status, .unknown(reason: "duplicated"))
        XCTAssertNotNil(tracker.currentAttemptID)
    }

    func testSettingsRestoreThatFailsAfterANewAttemptStartedLeavesTheNewAttemptOpen() async throws {
        tracker.start(entryPoint: "settings_page", setupMode: .singleDevice, existingAccount: true, flowVersion: .v2, uiVersion: .v2)
        tracker.recordStep(.restoreOffer)
        mockSyncService.enableSyncFromPreservedAccountError = HandlerTestError.expected
        mockSyncService.onEnableSyncFromPreservedAccount = { [unowned self] in
            tracker.start(entryPoint: "settings_page", setupMode: .multiDevice, existingAccount: true, flowVersion: .v2, uiVersion: .v2)
        }

        do {
            try await sut.restoreFromPreservedAccount(source: .settings)
            XCTFail("Expected the restore to throw")
        } catch {}

        let event = try sentEvent()
        XCTAssertEqual(event.status, .unknown(reason: "duplicated"))
        XCTAssertNotNil(tracker.currentAttemptID)
    }

    func testSettingsRestoreDoesNotStartAnAttemptOfItsOwn() async throws {
        try await sut.restoreFromPreservedAccount(source: .settings)

        XCTAssertTrue(wideEvent.started.isEmpty)
        XCTAssertTrue(wideEvent.completions.isEmpty)
    }

    func testOnboardingRestoreSendsNothingWithTheFlagOff() async throws {
        isWideEventEnabled = false

        try await sut.restoreFromPreservedAccount(source: .onboarding)

        XCTAssertTrue(wideEvent.started.isEmpty)
        XCTAssertTrue(wideEvent.completions.isEmpty)
    }

    private func sentEvent() throws -> (status: WideEventStatus, parameters: [String: String]) {
        XCTAssertEqual(wideEvent.completions.count, 1)
        let (data, status) = try XCTUnwrap(wideEvent.completions.last)
        let parameters = data.pixelParameters()
            .merging(data.contextData.pixelParameters()) { _, new in new }
            .merging(data.errorData?.pixelParameters() ?? [:]) { _, new in new }
        return (status, parameters)
    }

    private func makeAccount() -> SyncAccount {
        SyncAccount(
            deviceId: "device-id",
            deviceName: "iPhone",
            deviceType: "phone",
            userId: "user-id",
            primaryKey: Data(),
            secretKey: Data(),
            token: "token",
            state: .active
        )
    }
}

private enum HandlerTestError: Error {
    case expected
}

private final class MockSyncAutoRestoreDecisionManager: SyncAutoRestoreDecisionManaging {

    var isAutoRestoreFeatureEnabled = true
    var existingDecisionValue: Bool?
    var persistDecisionError: Error?
    private(set) var persistedDecisions: [Bool] = []
    private(set) var clearDecisionCallCount = 0

    func existingDecision() -> Bool? {
        existingDecisionValue
    }

    func persistDecision(_ decision: Bool) throws {
        if let persistDecisionError {
            throw persistDecisionError
        }
        persistedDecisions.append(decision)
    }

    func clearDecision() {
        clearDecisionCallCount += 1
    }

    func shouldPreserveAccountWhenSyncDisabled() -> Bool {
        isAutoRestoreFeatureEnabled && existingDecisionValue == true
    }
}

private final class MockSyncAutoRestoreSyncService: SyncAutoRestoreSyncing {

    var account: SyncAccount?
    var authState: SyncAuthState = .inactive
    var enableSyncFromPreservedAccountError: Error?
    var onEnableSyncFromPreservedAccount: (@MainActor () -> Void)?
    private(set) var enableSyncFromPreservedAccountCallCount = 0

    func enableSyncFromPreservedAccount() async throws {
        enableSyncFromPreservedAccountCallCount += 1
        await onEnableSyncFromPreservedAccount?()

        if let enableSyncFromPreservedAccountError {
            throw enableSyncFromPreservedAccountError
        }
    }
}
