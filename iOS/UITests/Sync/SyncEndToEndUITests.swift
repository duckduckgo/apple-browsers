//
//  SyncEndToEndUITests.swift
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

#if SYNC_MIGRATION_TESTS
import XCTest
import UITestingSupport

final class SyncEndToEndUITests: UITestCase {

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var didRunBaseSetup = false
    private let ownershipNonce = UUID().uuidString

    private var allowsOwnedDeletion: Bool {
        ProcessInfo.processInfo.environment["SYNC_TEST_ALLOW_OWNED_ACCOUNT_DELETION"] == "true"
    }

    private var allowsOwnedLocalCleanup: Bool {
        ProcessInfo.processInfo.environment["SYNC_TEST_ALLOW_OWNED_LOCAL_CLEANUP"] == "true"
    }

    private func requireFreshSyncSimulator(file: StaticString = #filePath, line: UInt = #line) throws {
        guard let expected = ProcessInfo.processInfo.environment["SYNC_TEST_FRESH_DEVICE_UDID"],
              UUID(uuidString: expected) != nil,
              let actual = ProcessInfo.processInfo.environment["SIMULATOR_UDID"],
              UUID(uuidString: actual) != nil,
              expected.caseInsensitiveCompare(actual) == .orderedSame else {
            XCTFail("Refusing Sync account operation outside the assigned fresh simulator.", file: file, line: line)
            throw XCTSkip("SYNC_TEST_FRESH_DEVICE_UDID must match SIMULATOR_UDID.")
        }
    }

    private var optInSyncMigrationRecoveryCode: String? {
        guard ProcessInfo.processInfo.environment["SYNC_TEST_ENABLE_MIGRATION_FLOWS"] == "true",
              let recoveryCode = ProcessInfo.processInfo.environment["SYNC_TEST_RECOVERY_CODE"],
              !recoveryCode.isEmpty else { return nil }
        return recoveryCode
    }

    private var isFlow01AccountCreationOptedIn: Bool {
#if SYNC_ACCOUNT_CREATION_FLOW01_TESTS
        ProcessInfo.processInfo.environment["SYNC_TEST_ENABLE_FLOW01_ACCOUNT_CREATION"] == "true"
#else
        false
#endif
    }

    private var flow02LoginRecoveryCode: String? {
#if SYNC_LOGIN_FLOW02_TESTS
        guard ProcessInfo.processInfo.environment["SYNC_TEST_ENABLE_FLOW02_LOGIN"] == "true",
              let recoveryCode = ProcessInfo.processInfo.environment["SYNC_TEST_RECOVERY_CODE"],
              !recoveryCode.isEmpty else { return nil }
        return recoveryCode
#else
        nil
#endif
    }

    private var isFlow03RecoveryOptedIn: Bool {
        ProcessInfo.processInfo.environment["SYNC_TEST_ENABLE_FLOW03_RECOVERY"] == "true"
    }

#if SYNC_ACCOUNT_DELETION_FLOW06_TESTS
    private var isFlow06DeletionOptedIn: Bool {
        ProcessInfo.processInfo.environment["SYNC_TEST_ENABLE_FLOW06_DELETION"] == "true"
    }
#else
    private var isFlow06DeletionOptedIn: Bool { false }
#endif

    private var isProtectedSyncMutationTest: Bool {
        name.contains("testFlow01CreateDevelopmentAccountAndVerifyPersistence") ||
        name.contains("testFlow03RecoverDisposableDevelopmentFixture") ||
        name.contains("testFlow04SyncDataSetup") ||
        name.contains("testFlow06DeleteDevelopmentAccountAndVerifyRecoveryFails")
    }

    private func requireProtectedSyncMutationOptIns() throws {
        try requireFreshSyncSimulator()
        let isArmed: Bool
        if name.contains("testFlow01CreateDevelopmentAccountAndVerifyPersistence") {
            isArmed = isFlow01AccountCreationOptedIn && allowsOwnedDeletion
        } else if name.contains("testFlow03RecoverDisposableDevelopmentFixture") {
            isArmed = isFlow03RecoveryOptedIn && allowsOwnedDeletion
        } else if name.contains("testFlow04SyncDataSetup") {
            isArmed = optInSyncMigrationRecoveryCode != nil && allowsOwnedLocalCleanup
        } else {
            isArmed = isFlow06DeletionOptedIn && allowsOwnedDeletion
        }
        guard isArmed else {
            XCTFail("Protected Sync mutation flow is missing its explicit opt-in.")
            throw XCTSkip("Protected Sync mutation flow is not armed for this fresh simulator.")
        }
    }

    private func requireDevelopmentAndSignedOut(file: StaticString = #filePath, line: UInt = #line) throws {
        let developmentIndicator = app.buttons["SyncDevEnvironmentIndicator"]
        let syncToggle = app.switches["SyncToggle"]
        guard developmentIndicator.waitForExistence(timeout: UITestTimeouts.navigation),
              syncToggle.waitForExistence(timeout: UITestTimeouts.navigation),
              syncToggle.value as? String == "0" else {
            XCTFail("Refusing Sync mutation unless the app confirms Development and signed-out state.", file: file, line: line)
            throw XCTSkip("Sync mutation requires a signed-out Development device.")
        }
    }

    override func setUpWithError() throws {
        if name.contains("testFlow02LoginDevelopmentFixtureAndVerifySignedInSettings") ||
            name.contains("testFlow05SyncDataCheck") {
            try requireFreshSyncSimulator()
        }
        if isProtectedSyncMutationTest {
            try requireProtectedSyncMutationOptIns()
        }
        guard optInSyncMigrationRecoveryCode != nil || flow02LoginRecoveryCode != nil || isFlow01AccountCreationOptedIn || isFlow03RecoveryOptedIn || isFlow06DeletionOptedIn else {
            throw XCTSkip("The Sync migration test class requires its explicit flow opt-in and fixture.")
        }
        try super.setUpWithError()
        didRunBaseSetup = true
    }

    override func tearDownWithError() throws {
        guard didRunBaseSetup else {
            super.tearDown()
            return
        }
        try super.tearDownWithError()
    }

    override var additionalLaunchProfile: [String: Any] {
        var profile: [String: Any] = [
            "debug.disableAnimations": true,
            "debug.syncEnvironment": "Development",
            "settings.keyboard.onNewTab": false,
            "featureFlags.slideToDelete": false,
        ]
        profile["privacyConfig.features"] = ["sync": "enabled"]
        if name.contains("testFlow04SyncDataSetup") || name.contains("testFlow05SyncDataCheck") {
            profile["featureFlags.syncCreditCards"] = true
        }
        return profile
    }

    override var attachesFailureDiagnostics: Bool {
        // The Sync success screen shows the synthetic recovery code.
        false
    }

    override var additionalLaunchEnvironment: [String: String] {
        guard optInSyncMigrationRecoveryCode != nil || flow02LoginRecoveryCode != nil || isFlow01AccountCreationOptedIn || isFlow03RecoveryOptedIn || isFlow06DeletionOptedIn else { return [:] }
        var environment = ["SYNC_TEST_ENABLE_MIGRATION_FLOWS": "true"]
        if isFlow01AccountCreationOptedIn || isFlow03RecoveryOptedIn || isFlow06DeletionOptedIn {
            environment["SYNC_TEST_OWNERSHIP_NONCE"] = ownershipNonce
            if let freshDeviceUDID = ProcessInfo.processInfo.environment["SYNC_TEST_FRESH_DEVICE_UDID"] {
                environment["SYNC_TEST_FRESH_DEVICE_UDID"] = freshDeviceUDID
            }
        }
        if allowsOwnedDeletion && (isFlow01AccountCreationOptedIn || isFlow03RecoveryOptedIn || isFlow06DeletionOptedIn) {
            environment["SYNC_TEST_ALLOW_OWNED_ACCOUNT_DELETION"] = "true"
        }
        if let recoveryCode = optInSyncMigrationRecoveryCode ?? flow02LoginRecoveryCode {
            environment["SYNC_TEST_RECOVERY_CODE"] = recoveryCode
        }
        return environment
    }

    func testFlow04SyncDataSetup() throws {
        guard optInSyncMigrationRecoveryCode != nil, allowsOwnedLocalCleanup else {
            XCTFail("Flow 04 requires its Development fixture and explicit local-cleanup opt-in.")
            throw XCTSkip("Flow 04 is not armed for its fresh-device local fixture lifecycle.")
        }
        try requireFreshSyncSimulator()
        executionTimeAllowance = 600
        openSyncSettings()
        try requireDevelopmentAndSignedOut()
        assertDevelopmentAndSignedOut()
        try prepareFlow04LocalSyncDataFixture()
        openSyncSettings()
        assertDevelopmentAndSignedOut()
        guard logInUsingCopiedRecoveryCode() else { return }
        logOutOfSyncPreservingServerData()
        assertDevelopmentAndSignedOut()
        try removeFlow04OwnedLocalRecords()
    }

    func testFlow05SyncDataCheck() throws {
        guard optInSyncMigrationRecoveryCode != nil else {
            throw XCTSkip("Flow 05 requires its ordered Development transfer fixture opt-in.")
        }
        executionTimeAllowance = 600
        assertFlow05TargetStartsWithoutSyncData()
        openSyncSettings()
        assertDevelopmentAndSignedOut()
        guard logInUsingCopiedRecoveryCode() else { return }
        assertFlow05SyncedData()
    }

#if SYNC_RECOVERY_FLOW03_TESTS
    func testFlow03RecoverDisposableDevelopmentFixture() throws {
        executionTimeAllowance = 600
        guard isFlow03RecoveryOptedIn, allowsOwnedDeletion else {
            XCTFail("Flow 03 requires its Development account and owned-deletion opt-ins.")
            throw XCTSkip("Flow 03 is not armed for a fresh test-owned account.")
        }

        try requireFreshSyncSimulator()
        openSyncSettings()
        try requireDevelopmentAndSignedOut()
        assertDevelopmentAndSignedOut()
        let syncToggle = app.switches["SyncToggle"]
        XCTAssertTrue(syncToggle.isEnabled, "Development account creation is unavailable.")
        syncToggle.tapWhenHittable(in: app)
        let thisDeviceOnly = app.buttons["SyncThisDeviceOnlyButton"]
        XCTAssertTrue(thisDeviceOnly.waitForExistence(timeout: UITestTimeouts.navigation))
        thisDeviceOnly.tapWhenHittable(in: app)
        authenticateForSyncIfNeeded(required: true)
        XCTAssertTrue(app.staticTexts["SyncSuccessTitle"].waitForExistence(timeout: UITestTimeouts.navigation))
        assertRecoveryCodeIsMasked()
        copyRecoveryCodeFromSuccessScreen()
        app.buttons["SyncSuccessDoneButton"].tapWhenHittable(in: app)
        assertDevelopmentAndSyncEnabled()
        logOutOfSyncPreservingServerData()

        let recoverButton = app.buttons["SyncRecoverSyncedDataButton"]
        XCTAssertTrue(recoverButton.isEnabled, "Development recovery is unavailable.")
        recoverButton.tapWhenHittable(in: app)
        guard app.staticTexts["Recover your synced data"].waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("The recovery instructions sheet did not appear.")
            return
        }
        let continueButton = app.buttons["RecoverSyncedDataContinueButton"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: UITestTimeouts.navigation))
        continueButton.tapWhenHittable(in: app)
        authenticateForSyncIfNeeded()

        let enterCodeTab = app.buttons["SyncEnterCodeTab"]
        XCTAssertTrue(enterCodeTab.waitForExistence(timeout: UITestTimeouts.navigation))
        enterCodeTab.tap()
        app.buttons["SyncPasteCodeButton"].tapWhenHittable(in: app)
        XCTAssertTrue(app.staticTexts["SyncSuccessTitle"].waitForExistence(timeout: UITestTimeouts.navigation))
        app.buttons["SyncSuccessDoneButton"].tapWhenHittable(in: app)
        assertDevelopmentAndSyncEnabled()
        try deleteOwnedDevelopmentAccountThroughVisibleUI()
    }
#endif

#if SYNC_ACCOUNT_DELETION_FLOW06_TESTS
    func testFlow06DeleteDevelopmentAccountAndVerifyRecoveryFails() throws {
        executionTimeAllowance = 600
        guard isFlow06DeletionOptedIn, allowsOwnedDeletion else {
            XCTFail("Flow 06 requires its explicit Development account-deletion opt-ins.")
            throw XCTSkip("Flow 06 is not armed for a fresh test-owned account.")
        }
        try requireFreshSyncSimulator()
        openSyncSettings()
        try requireDevelopmentAndSignedOut()
        assertDevelopmentAndSignedOut()
        app.switches["SyncToggle"].tapWhenHittable(in: app)
        app.buttons["SyncThisDeviceOnlyButton"].tapWhenHittable(in: app)
        authenticateForSyncIfNeeded(required: true)
        XCTAssertTrue(app.staticTexts["SyncSuccessTitle"].waitForExistence(timeout: UITestTimeouts.navigation))
        assertRecoveryCodeIsMasked()
        copyRecoveryCodeFromSuccessScreen()
        app.buttons["SyncSuccessDoneButton"].tapWhenHittable(in: app)
        assertDevelopmentAndSyncEnabled()
        try deleteOwnedDevelopmentAccountThroughVisibleUI()
        let connect = app.buttons["SyncWithAnotherDeviceButton"]
        XCTAssertTrue(connect.waitForExistence(timeout: UITestTimeouts.navigation))
        connect.tapWhenHittable(in: app)
        authenticateForSyncIfNeeded()
        let enterCode = app.buttons["SyncEnterCodeTab"]
        XCTAssertTrue(enterCode.waitForExistence(timeout: UITestTimeouts.navigation))
        enterCode.tapWhenHittable(in: app)
        app.buttons["SyncPasteCodeButton"].tapWhenHittable(in: app)
        let errorDialog = app.alerts.firstMatch
        XCTAssertTrue(errorDialog.staticTexts["Sync failed."].waitForExistence(timeout: UITestTimeouts.navigation))
        XCTAssertTrue(errorDialog.staticTexts["Please try again."].exists)
        errorDialog.buttons["Got It"].tapWhenHittable(in: app)
    }
#endif

#if SYNC_LOGIN_FLOW02_TESTS
    func testFlow02LoginDevelopmentFixtureAndVerifySignedInSettings() throws {
        executionTimeAllowance = 600
        guard flow02LoginRecoveryCode != nil else {
            throw XCTSkip("Flow 02 login requires its explicit disposable-fixture opt-in.")
        }

        openSyncSettings()
        assertDevelopmentAndSignedOut()
        guard logInUsingCopiedRecoveryCode(waitForTransferCompletion: false, failOnPreservedSession: true) else { return }

        assertDevelopmentAndSyncEnabled()
        logOutOfSyncPreservingServerData()
    }
#endif

#if SYNC_ACCOUNT_CREATION_FLOW01_TESTS
    func testFlow01CreateDevelopmentAccountAndVerifyPersistence() throws {
        executionTimeAllowance = 600
        guard isFlow01AccountCreationOptedIn, allowsOwnedDeletion else {
            XCTFail("Flow 01 requires its Development account and owned-deletion opt-ins.")
            throw XCTSkip("Flow 01 is not armed for a fresh test-owned account.")
        }
        try requireFreshSyncSimulator()

        openSyncSettings()
        try requireDevelopmentAndSignedOut()
        assertDevelopmentAndSignedOut()
        let syncToggle = app.switches["SyncToggle"]
        XCTAssertTrue(syncToggle.isEnabled, "Development account creation is unavailable.")
        syncToggle.tapWhenHittable(in: app)

        let thisDeviceOnly = app.buttons["SyncThisDeviceOnlyButton"]
        XCTAssertTrue(thisDeviceOnly.waitForExistence(timeout: UITestTimeouts.navigation))
        thisDeviceOnly.tapWhenHittable(in: app)
        authenticateForSyncIfNeeded(required: true)

        XCTAssertTrue(app.staticTexts["SyncSuccessTitle"].waitForExistence(timeout: UITestTimeouts.navigation))
        let displayedRecoveryCode = app.staticTexts["SyncRecoveryCodeValue"]
        XCTAssertTrue(displayedRecoveryCode.waitForExistence(timeout: UITestTimeouts.navigation))
        assertRecoveryCodeIsMasked()
        copyRecoveryCodeFromSuccessScreen()
        app.buttons["SyncSuccessDoneButton"].tapWhenHittable(in: app)
        assertDevelopmentAndSyncEnabled()

        relaunchAppPreservingState()
        openSyncSettings()
        assertDevelopmentAndSyncEnabled()
        try deleteOwnedDevelopmentAccountThroughVisibleUI()
    }
#endif

    private func deleteOwnedDevelopmentAccountThroughVisibleUI(file: StaticString = #filePath, line: UInt = #line) throws {
        try requireFreshSyncSimulator(file: file, line: line)
        guard allowsOwnedDeletion else {
            XCTFail("Owned-account deletion requires SYNC_TEST_ALLOW_OWNED_ACCOUNT_DELETION=true.", file: file, line: line)
            throw XCTSkip("Owned-account deletion is not opted in.")
        }
        assertDevelopment(file: file, line: line)
        let turnOff = app.buttons["SyncTurnOffButton"]
        let list = app.descendants(matching: .any)["SyncSettings.List.Main"]
        list.swipeUpToReveal(turnOff, timeout: UITestTimeouts.navigation, file: file, line: line)
        turnOff.tapWhenHittable(in: app, file: file, line: line)
        authenticateForSyncIfNeeded(file: file, line: line)
        let deleteData = app.switches["DeleteServerDataToggle"]
        XCTAssertTrue(deleteData.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        XCTAssertEqual(deleteData.value as? String, "1", "Only the current device is synced, so the existing sheet selection must delete server data.", file: file, line: line)
        let delete = app.buttons["TurnOffAndDeleteServerDataButton"]
        XCTAssertTrue(delete.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        delete.tapWhenHittable(in: app, file: file, line: line)
        let alert = app.alerts.firstMatch
        guard alert.staticTexts["You Can’t Undo This Action."].waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("Refusing account deletion without the expected confirmation title.", file: file, line: line)
            return
        }
        let destructive = alert.buttons.matching(identifier: "SyncDeleteServerDataConfirmButton").firstMatch
        guard destructive.waitForExistence(timeout: UITestTimeouts.navigation), destructive.label == "Permanently Delete" else {
            XCTFail("Refusing account deletion without the identified action and expected visible title.", file: file, line: line)
            return
        }
        destructive.tapWhenHittable(in: app, file: file, line: line)
        let recoveryAction = app.buttons["SyncRecoverSyncedDataButton"]
        guard recoveryAction.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation) else {
            XCTFail("Expected the identified Sync recovery action to be visible after owned account deletion.", file: file, line: line)
            return
        }
        let recoveryActionTitle = recoveryAction.label
        XCTAssertEqual(recoveryActionTitle, "I Have a Recovery Code", file: file, line: line)
        guard recoveryActionTitle == "I Have a Recovery Code" else { return }
        assertDevelopmentAndSignedOut(file: file, line: line)
    }

    private func assertDevelopmentAndSignedOut(file: StaticString = #filePath, line: UInt = #line) {
        assertDevelopment(file: file, line: line)
        XCTAssertEqual(app.switches["SyncToggle"].value as? String, "0", "Expected a signed-out Sync state.", file: file, line: line)
    }

    private func assertDevelopment(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            app.buttons["SyncDevEnvironmentIndicator"].waitForExistence(timeout: UITestTimeouts.navigation),
            "Refusing a Sync account operation unless the app confirms the Development server.", file: file, line: line)
    }

    private func assertDevelopmentAndSyncEnabled(file: StaticString = #filePath, line: UInt = #line) {
        assertDevelopment(file: file, line: line)
        let status = app.descendants(matching: .any)["SyncMigrationSyncStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        XCTAssertTrue(
            status.wait(for: NSPredicate(format: "value BEGINSWITH %@", "enabled-"), timeout: UITestTimeouts.navigation),
            "Expected the Development Sync settings to show this device as signed in.",
            file: file,
            line: line)
    }

    private func logInUsingCopiedRecoveryCode(
        waitForTransferCompletion: Bool = true,
        failOnPreservedSession: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        assertDevelopmentAndSignedOut(file: file, line: line)
        let connectButton = app.buttons["SyncWithAnotherDeviceButton"]
        XCTAssertTrue(connectButton.isEnabled, "Development Sync login is unavailable.", file: file, line: line)
        connectButton.tapWhenHittable(in: app, file: file, line: line)
        authenticateForSyncIfNeeded(required: true, file: file, line: line)
        let preservedSessionTitle = app.staticTexts["Your previous Sync & Backup session is ready."]
        if failOnPreservedSession && preservedSessionTitle.waitForExistence(timeout: UITestTimeouts.elementExistence) {
            XCTFail("Flow 02 requires a fresh Development target; a preserved Sync session is available.", file: file, line: line)
            return false
        }
        let enterCodeTab = app.buttons["SyncEnterCodeTab"]
        XCTAssertTrue(enterCodeTab.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        enterCodeTab.tap()
        app.buttons["SyncPasteCodeButton"].tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(app.staticTexts["SyncSuccessTitle"].waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        app.buttons["SyncSuccessDoneButton"].tapWhenHittable(in: app, file: file, line: line)
        if waitForTransferCompletion {
            waitForSyncToComplete(file: file, line: line)
        }
        return true
    }

    private func waitForSyncToComplete(file: StaticString = #filePath, line: UInt = #line) {
        let status = app.descendants(matching: .any)["SyncMigrationSyncStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        XCTAssertTrue(
            status.wait(for: NSPredicate(format: "value == %@", "enabled-complete"), timeout: 120),
            "Sync did not finish its first transfer before the flow continued.",
            file: file,
            line: line)
    }

    private func copyRecoveryCodeFromSuccessScreen(file: StaticString = #filePath, line: UInt = #line) {
        let copyRecoveryCode = app.buttons["SyncSuccessCopyRecoveryCodeButton"]
        XCTAssertTrue(copyRecoveryCode.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        copyRecoveryCode.tapWhenHittable(in: app, file: file, line: line)
        authenticateForSyncIfNeeded(file: file, line: line)
    }

    private func assertRecoveryCodeIsMasked(file: StaticString = #filePath, line: UInt = #line) {
        let displayedRecoveryCode = app.staticTexts["SyncRecoveryCodeValue"]
        XCTAssertTrue(displayedRecoveryCode.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        let recoveryCodeIsMasked = displayedRecoveryCode.label == String(repeating: "•", count: 12)
        XCTAssertTrue(recoveryCodeIsMasked, "The test account's recovery code must remain masked.", file: file, line: line)
    }

    private func logOutOfSyncPreservingServerData(file: StaticString = #filePath, line: UInt = #line) {
        assertDevelopment(file: file, line: line)
        // The background navigation link exposes an unlabeled duplicate with this identifier.
        let thisDeviceRows = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label != %@", "SyncDeviceRow.ThisDevice", ""))
        let thisDevice = thisDeviceRows.firstMatch
        guard thisDevice.waitForExistence(timeout: UITestTimeouts.navigation),
              thisDeviceRows.count == 1 else {
            XCTFail("Expected one labeled current-device row.", file: file, line: line)
            return
        }
        thisDevice.tapWhenHittable(in: app, file: file, line: line)
        authenticateForSyncIfNeeded(file: file, line: line)

        let syncThisDevice = app.switches["SyncThisDeviceToggle"]
        XCTAssertTrue(syncThisDevice.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        XCTAssertEqual(syncThisDevice.value as? String, "1", "Expected Sync to be enabled for this device.", file: file, line: line)
        syncThisDevice.tapWhenHittable(in: app, file: file, line: line)

        let alert = app.alerts.firstMatch
        let alertTitles = alert.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^Remove .+ from Sync & Backup\\?$"))
        guard alertTitles.firstMatch.waitForExistence(timeout: UITestTimeouts.navigation), alertTitles.count == 1 else {
            XCTFail("Refusing device removal without its expected device-specific confirmation title.", file: file, line: line)
            return
        }
        let confirmation = alert.buttons["SyncRemoveDeviceConfirmButton"].firstMatch
        guard confirmation.waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("Refusing device removal without the identified confirmation action.", file: file, line: line)
            return
        }
        confirmation.tapWhenHittable(in: app, file: file, line: line)
        let syncToggle = app.switches["SyncToggle"]
        XCTAssertTrue(syncToggle.wait(for: NSPredicate(format: "value == %@", "0"), timeout: UITestTimeouts.navigation), file: file, line: line)
        XCTAssertTrue(app.buttons["SyncRecoverSyncedDataButton"].waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        assertDevelopmentAndSignedOut(file: file, line: line)
    }

    private func openSyncSettings(file: StaticString = #filePath, line: UInt = #line) {
        app.openBrowsingMenuItem("Browser.Menu.Settings", file: file, line: line)
        let settings = app.descendants(matching: .any)["Settings.List.Main"]
        XCTAssertTrue(settings.waitForExistence(timeout: UITestTimeouts.navigation), file: file, line: line)
        let sync = app.descendants(matching: .any)["Settings.Main.Sync"]
        settings.swipeUpToReveal(sync, timeout: UITestTimeouts.navigation, file: file, line: line)
        sync.tapWhenHittable(in: app, file: file, line: line)
    }

    private func authenticateForSyncIfNeeded(
        required: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // SpringBoard owns this authentication prompt and does not expose an app-owned identifier.
        let reason = springboard.staticTexts["Unlock device to set up Sync & Backup"]
        let timeout = required ? UITestTimeouts.navigation : 3
        guard reason.waitForExistence(timeout: timeout) else {
            if required {
                XCTFail("The required Sync authentication checkpoint did not appear.", file: file, line: line)
            }
            return
        }
        springboard.enterSimulatorPasscode(file: file, line: line)
        springboard.waitForSystemAuthenticationToDismiss(reason: reason, passcodeField: springboard.secureTextFields.firstMatch, file: file, line: line)
    }

    /// Creates only Flow 04's local records. The caller must provision an isolated device; this helper refuses
    /// to run while Sync is on, so creating the fixture cannot upload data to a Sync account.
    func prepareFlow04LocalSyncDataFixture(file: StaticString = #filePath, line: UInt = #line) throws {
        try requireFreshSyncSimulator()
        if !app.switches["SyncToggle"].exists {
            openSyncSettings(file: file, line: line)
        }
        guard app.buttons["SyncDevEnvironmentIndicator"].waitForExistence(timeout: UITestTimeouts.navigation),
              app.switches["SyncToggle"].exists,
              app.switches["SyncToggle"].value as? String == "0" else {
            XCTFail("Refusing fixture creation unless Flow 04 is on Development and signed out.", file: file, line: line)
            throw XCTSkip("Flow 04 fixture setup precondition failed.")
        }
        relaunchAppPreservingState(file: file, line: line)
        app.dismissAddressBarEditing(file: file, line: line)

        app.openBookmarks(file: file, line: line)
        guard !bookmarkItem(matchingTitlePattern: SyncDataMigrationFixture.setupBookmarkTitlePattern).exists else {
            XCTFail("Flow 04 Spread Privacy bookmark already exists; refusing to reuse retained data.", file: file, line: line)
            throw XCTSkip("Flow 04 refuses to reuse a pre-existing bookmark.")
        }
        app.dismissBookmarks(file: file, line: line)

        app.openNewTab(file: file, line: line)
        app.dismissAddressBarEditing(file: file, line: line)
        guard !favoriteItem(named: SyncDataMigrationFixture.setupFavorite).exists else {
            XCTFail("Flow 04 favorite already exists; refusing to reuse retained data.", file: file, line: line)
            throw XCTSkip("Flow 04 refuses to reuse a pre-existing favorite.")
        }

        navigateToSyncFixtureURL("www.duckduckgo.com", expecting: "DuckDuckGo", file: file, line: line)
        app.openBrowsingMenuItem("Browser.Menu.AddFavorite", file: file, line: line)
        navigateToSyncFixtureURL("https://\(SyncDataMigrationFixture.setupBookmarkURLHost)", expecting: "Spread Privacy", file: file, line: line)
        app.openBrowsingMenuItem("Browser.Menu.AddBookmark", file: file, line: line)

        app.openBookmarks(file: file, line: line)
        assertBookmarkPresent(matchingTitlePattern: SyncDataMigrationFixture.setupBookmarkTitlePattern, file: file, line: line)
        app.dismissBookmarks(file: file, line: line)
        app.openNewTab(file: file, line: line)
        app.dismissAddressBarEditing(file: file, line: line)
        guard favoriteItem(named: SyncDataMigrationFixture.setupFavorite).exists else {
            XCTFail("Flow 04 favorite was not created.", file: file, line: line)
            throw XCTSkip("Flow 04 requires its favorite before Fire.")
        }
        openSyncSettings(file: file, line: line)
        guard app.buttons["SyncDevEnvironmentIndicator"].waitForExistence(timeout: UITestTimeouts.navigation),
              app.switches["SyncToggle"].exists,
              app.switches["SyncToggle"].value as? String == "0",
              allowsOwnedLocalCleanup else {
            XCTFail("Refusing Flow 04 Fire unless the fresh Development device is signed out, cleanup is opted in, and both fixture records are present.", file: file, line: line)
            throw XCTSkip("Flow 04 Fire precondition failed.")
        }
        relaunchAppPreservingState(file: file, line: line)
        dismissMissingIconsPromptIfPresent()
        app.dismissAddressBarEditing(file: file, line: line)
        app.buttons["Browser.Toolbar.Button.Fire"].tapWhenHittable(in: app, file: file, line: line)
        let fireConfirmation = app.buttons["alert.forget-data.confirm"]
        guard fireConfirmation.waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("Refusing Flow 04 Fire without its confirmation action.", file: file, line: line)
            return
        }
        fireConfirmation.tapWhenHittable(in: app, file: file, line: line)
        app.openPasswordManager(file: file, line: line)
        authenticateForPasswordAccessIfNeeded(file: file, line: line)
        XCTAssertTrue(app.buttons["Autofill.Passwords.Add"].waitForExistence(timeout: UITestTimeouts.navigation), "Password list did not finish opening before the fixture check.", file: file, line: line)
        guard app.passwordList.cells.matching(identifier: "Autofill.Passwords.Item")
            .containing(.staticText, identifier: SyncDataMigrationFixture.setupLoginName).count == 0 else {
            XCTFail("Flow 04 login already exists; refusing to reuse retained data.", file: file, line: line)
            return
        }
        app.addPassword(
            named: SyncDataMigrationFixture.setupLoginName,
            username: SyncDataMigrationFixture.setupLoginUsername,
            address: SyncDataMigrationFixture.setupLoginDomain,
            file: file,
            line: line)
        app.closePasswordManager(file: file, line: line)

        app.openCreditCards(file: file, line: line)
        app.authenticateForCreditCardAccessIfNeeded(using: springboard, file: file, line: line)
        guard app.buttons.matching(identifier: "Autofill.CreditCards.Item")
            .containing(.staticText, identifier: SyncDataMigrationFixture.setupCardNickname).count == 0 else {
            XCTFail("Flow 04 card already exists; refusing to reuse retained data.", file: file, line: line)
            return
        }
        app.addCreditCard(
            number: SyncDataMigrationFixture.setupCardNumber,
            securityCode: SyncDataMigrationFixture.setupCardSecurityCode,
            cardholderName: SyncDataMigrationFixture.setupCardholder,
            nickname: SyncDataMigrationFixture.setupCardNickname,
            file: file,
            line: line)
        app.closeCreditCards(file: file, line: line)
    }

    private func removeFlow04OwnedLocalRecords(file: StaticString = #filePath, line: UInt = #line) throws {
        try requireFreshSyncSimulator()
        guard allowsOwnedLocalCleanup else {
            XCTFail("Flow 04 local cleanup requires explicit per-run authorization.", file: file, line: line)
            return
        }
        guard app.buttons["SyncDevEnvironmentIndicator"].exists,
              app.switches["SyncToggle"].value as? String == "0" else {
            XCTFail("Refusing Flow 04 cleanup unless signed out on Development.", file: file, line: line)
            return
        }
        relaunchAppPreservingState(file: file, line: line)
        dismissMissingIconsPromptIfPresent()
        app.dismissAddressBarEditing(file: file, line: line)

        app.openBookmarks(file: file, line: line)
        guard removeFlow04OwnedBookmark(file: file, line: line) else { return }
        app.closeBookmarksAfterEditing(file: file, line: line)

        app.openPasswordManager(file: file, line: line)
        guard requireAuthentication(
            reason: springboard.staticTexts["Unlock device to access passwords"],
            file: file,
            line: line) else { return }
        guard removeFlow04OwnedPassword(file: file, line: line) else { return }
        app.closePasswordManager(file: file, line: line)

        app.openCreditCards(file: file, line: line)
        guard requireAuthentication(
            reason: springboard.staticTexts["Unlock device to access credit cards"],
            file: file,
            line: line) else { return }
        guard removeFlow04OwnedCreditCard(file: file, line: line) else { return }
        app.closeCreditCards(file: file, line: line)
        XCTAssertTrue(app.searchEntry.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation), "Flow 04 cleanup did not return to the browser.", file: file, line: line)
    }

    private func removeFlow04OwnedBookmark(file: StaticString, line: UInt) -> Bool {
        let bookmarks = bookmarkItems(matchingTitlePattern: SyncDataMigrationFixture.setupBookmarkTitlePattern)
        guard bookmarks.firstMatch.waitForExistence(timeout: UITestTimeouts.navigation),
              bookmarks.count == 1 else {
            XCTFail("Refusing cleanup unless exactly one matching Flow 04 bookmark is present.", file: file, line: line)
            return false
        }
        let bookmark = bookmarks.firstMatch
        app.buttons["Bookmarks.Edit"].tapWhenHittable(in: app, file: file, line: line)
        bookmark.tapWhenHittable(in: app, file: file, line: line)
        let editor = app.tables["Bookmarks.Editor.List"]
        let urlFields = editor.textFields.matching(identifier: "Bookmarks.Editor.URL")
        let urlField = urlFields.firstMatch
        guard editor.waitForExistence(timeout: UITestTimeouts.navigation),
              urlField.waitForExistence(timeout: UITestTimeouts.navigation),
              urlFields.count == 1,
              let savedURL = urlField.value as? String,
              let actualURL = URLComponents(string: savedURL),
              actualURL.scheme == "https",
              actualURL.user == nil,
              actualURL.password == nil,
              actualURL.host == SyncDataMigrationFixture.setupBookmarkURLHost,
              actualURL.port == nil,
              actualURL.path.isEmpty || actualURL.path == "/",
              actualURL.query == nil,
              actualURL.fragment == nil else {
            XCTFail("Refusing cleanup because the Flow 04 bookmark URL does not match its exact fixture origin.", file: file, line: line)
            return false
        }
        app.deleteBookmarkFromOpenEditor(file: file, line: line)
        guard bookmark.waitForNonExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("Flow 04 bookmark remained after its verified deletion.", file: file, line: line)
            return false
        }
        return true
    }

    private func removeFlow04OwnedPassword(file: StaticString, line: UInt) -> Bool {
        guard dismissPasswordImportPromoIfPresent(file: file, line: line) else { return false }

        let password = app.passwordItem(named: SyncDataMigrationFixture.setupLoginName)
        app.passwordList.scrollVerticallyToReveal(password, file: file, line: line)
        guard password.waitForExistence(timeout: UITestTimeouts.navigation),
              app.passwordList.cells.matching(identifier: "Autofill.Passwords.Item").containing(.staticText, identifier: SyncDataMigrationFixture.setupLoginName).count == 1 else {
            XCTFail("Refusing cleanup unless exactly one matching Flow 04 login is present.", file: file, line: line)
            return false
        }
        let passwordTitles = password.staticTexts.matching(NSPredicate(format: "label == %@", SyncDataMigrationFixture.setupLoginName))
        let passwordTitle = passwordTitles.firstMatch
        guard passwordTitles.count == 1,
              passwordTitle.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation) else {
            XCTFail("Refusing cleanup unless the unique Flow 04 login title is visible in its identified row.", file: file, line: line)
            return false
        }
        passwordTitle.tapWhenHittable(in: app, file: file, line: line)
        let detailsEdit = app.buttons["Autofill.Passwords.Details.Edit"]
        guard detailsEdit.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation) else {
            let authPrompt = springboard.staticTexts["Unlock device to access passwords"]
            let passcodeField = springboard.secureTextFields.firstMatch
            let importPromo = app.buttons["Button_DismissImportPromo"]
            XCTFail("Password detail navigation failed; row_exists=\(password.exists) row_hittable=\(password.isHittable) details_edit_exists=\(detailsEdit.exists) details_edit_hittable=\(detailsEdit.isHittable) auth_prompt_exists=\(authPrompt.exists) passcode_field_exists=\(passcodeField.exists) import_promo_exists=\(importPromo.exists) password_list_exists=\(app.passwordList.exists).", file: file, line: line)
            return false
        }
        let usernames = app.staticTexts.matching(NSPredicate(format: "label == %@", SyncDataMigrationFixture.setupLoginUsername))
        let username = usernames.firstMatch
        guard username.waitForExistence(timeout: UITestTimeouts.navigation), usernames.count == 1 else {
            XCTFail("Refusing cleanup because the Flow 04 login username is absent from its details.", file: file, line: line)
            return false
        }
        detailsEdit.tapWhenHittable(in: app, file: file, line: line)
        let addressFields = app.descendants(matching: .any).matching(identifier: "Field_Address")
        let addressField = addressFields.firstMatch
        guard addressField.waitForExistence(timeout: UITestTimeouts.navigation),
              addressFields.count == 1,
              addressField.value as? String == SyncDataMigrationFixture.setupLoginDomain else {
            XCTFail("Refusing cleanup because the Flow 04 login editor address does not match its exact fixture.", file: file, line: line)
            return false
        }
        app.buttons["Autofill.Passwords.Editor.Cancel"].tapWhenHittable(in: app, file: file, line: line)
        guard detailsEdit.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation) else {
            XCTFail("The Flow 04 login details view did not return after canceling the read-only identity check.", file: file, line: line)
            return false
        }
        let delete = app.buttons["Autofill.Passwords.Details.Delete"]
        app.swipeUpToReveal(delete, timeout: UITestTimeouts.navigation, file: file, line: line)
        app.buttons["Autofill.Passwords.Details.Delete"].tapWhenHittable(in: app, file: file, line: line)
        let confirmation = app.sheets.firstMatch
        guard confirmation.staticTexts["Are you sure you want to delete this password?"].waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("Refusing password cleanup without its expected confirmation sheet.", file: file, line: line)
            return false
        }
        let deletePassword = confirmation.buttons.matching(NSPredicate(format: "label == %@", "Delete Password"))
        guard deletePassword.count == 1 else {
            XCTFail("Refusing password cleanup without one exact confirmation action.", file: file, line: line)
            return false
        }
        deletePassword.firstMatch.tapWhenHittable(in: app, file: file, line: line)
        guard app.passwordItem(named: SyncDataMigrationFixture.setupLoginName).waitForNonExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("Flow 04 login remained after its verified deletion.", file: file, line: line)
            return false
        }
        return true
    }

    private func dismissPasswordImportPromoIfPresent(file: StaticString, line: UInt) -> Bool {
        guard app.passwordList.waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("The password list did not appear before its optional import-promotion check.", file: file, line: line)
            return false
        }
        let dismissImportPromo = app.buttons["Button_DismissImportPromo"]
        guard dismissImportPromo.exists else { return true }
        guard dismissImportPromo.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation) else {
            XCTFail("The visible password import promotion could not be dismissed.", file: file, line: line)
            return false
        }
        dismissImportPromo.tapWhenHittable(in: app, file: file, line: line)
        guard dismissImportPromo.waitForNonExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("The password import promotion remained after dismissal.", file: file, line: line)
            return false
        }
        return true
    }

    private func removeFlow04OwnedCreditCard(file: StaticString, line: UInt) -> Bool {
        let card = app.creditCardItem(named: SyncDataMigrationFixture.setupCardNickname)
        app.descendants(matching: .any)["Autofill.CreditCards.List"]
            .scrollVerticallyToReveal(card, file: file, line: line)
        guard card.waitForExistence(timeout: UITestTimeouts.navigation),
              app.buttons.matching(identifier: "Autofill.CreditCards.Item").containing(.staticText, identifier: SyncDataMigrationFixture.setupCardNickname).count == 1 else {
            XCTFail("Refusing cleanup unless exactly one matching Flow 04 card is present.", file: file, line: line)
            return false
        }
        let cardTitles = card.staticTexts.matching(NSPredicate(format: "label == %@", SyncDataMigrationFixture.setupCardNickname))
        let cardTitle = cardTitles.firstMatch
        guard cardTitles.count == 1,
              cardTitle.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation) else {
            XCTFail("Refusing cleanup unless the unique Flow 04 card title is visible in its identified row.", file: file, line: line)
            return false
        }
        cardTitle.tapWhenHittable(in: app, file: file, line: line)
        XCTContext.runActivity(named: "Authenticate credit-card details if required") { _ in
            app.authenticateForCreditCardAccessIfNeeded(using: springboard, file: file, line: line)
        }
        let detailsEdit = app.buttons["Autofill.CreditCards.Details.Edit"]
        guard detailsEdit.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation) else {
            let authPrompt = springboard.staticTexts["Unlock device to access credit cards"]
            let passcodeField = springboard.secureTextFields.firstMatch
            let dismissImportPromo = app.buttons["Button_DismissImportPromo"]
            let cardList = app.tables["Autofill.CreditCards.List"]
            XCTFail("Card detail navigation failed; row_exists=\(card.exists) row_hittable=\(card.isHittable) details_edit_exists=\(detailsEdit.exists) details_edit_hittable=\(detailsEdit.isHittable) auth_prompt_exists=\(authPrompt.exists) passcode_field_exists=\(passcodeField.exists) import_promo_exists=\(dismissImportPromo.exists) card_list_exists=\(cardList.exists).", file: file, line: line)
            return false
        }
        let cardNumbers = app.staticTexts.matching(NSPredicate(format: "label == %@", "3782 822463 10005"))
        let cardNumber = cardNumbers.firstMatch
        guard cardNumber.waitForExistence(timeout: UITestTimeouts.navigation), cardNumbers.count == 1 else {
            XCTFail("Refusing card removal because its exact Flow 04 number is absent from details.", file: file, line: line)
            return false
        }
        detailsEdit.tapWhenHittable(in: app, file: file, line: line)
        let cardholderFields = app.textFields.matching(identifier: "Field_CardName")
        let cardholderField = cardholderFields.firstMatch
        guard cardholderField.waitForExistence(timeout: UITestTimeouts.navigation),
              cardholderFields.count == 1,
              cardholderField.value as? String == SyncDataMigrationFixture.setupCardholder else {
            XCTFail("Refusing card removal because the Flow 04 cardholder field does not match its exact fixture.", file: file, line: line)
            return false
        }
        app.buttons["Autofill.CreditCards.Editor.Cancel"].tapWhenHittable(in: app, file: file, line: line)
        guard detailsEdit.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation) else {
            XCTFail("The Flow 04 card details view did not return after canceling the read-only identity check.", file: file, line: line)
            return false
        }
        let delete = app.buttons["Autofill.CreditCards.Details.Delete"]
        app.swipeUpToReveal(delete, timeout: UITestTimeouts.navigation, file: file, line: line)
        app.buttons["Autofill.CreditCards.Details.Delete"].tapWhenHittable(in: app, file: file, line: line)
        let confirmation = app.sheets.firstMatch
        guard confirmation.staticTexts["Are you sure you want to delete this card?"].waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("Refusing card cleanup without its expected confirmation sheet.", file: file, line: line)
            return false
        }
        let deleteCard = confirmation.buttons.matching(NSPredicate(format: "label == %@", "Delete Card"))
        guard deleteCard.count == 1 else {
            XCTFail("Refusing card cleanup without one exact confirmation action.", file: file, line: line)
            return false
        }
        deleteCard.firstMatch.tapWhenHittable(in: app, file: file, line: line)
        guard app.creditCardItem(named: SyncDataMigrationFixture.setupCardNickname).waitForNonExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("Flow 04 card remained after its verified deletion.", file: file, line: line)
            return false
        }
        return true
    }

    /// Call on the isolated Flow 05 device before pairing. Expected imported items must be absent first,
    /// otherwise a later presence check could pass on retained local state.
    func assertFlow05TargetStartsWithoutSyncData(file: StaticString = #filePath, line: UInt = #line) {
        openSyncSettings(file: file, line: line)
        assertDevelopment(file: file, line: line)
        XCTAssertEqual(app.switches["SyncToggle"].value as? String, "0", "Flow 05 target must be signed out before pairing.", file: file, line: line)
        relaunchAppPreservingState(file: file, line: line)
        app.dismissAddressBarEditing(file: file, line: line)

        app.openBookmarks(file: file, line: line)
        app.assertBookmarksEmpty(file: file, line: line)
        for title in SyncDataMigrationFixture.checkedBookmarkTitles {
            XCTAssertFalse(bookmarkOrFolderItem(named: title).exists, "Flow 05 bookmark or folder '\(title)' is already local.", file: file, line: line)
        }
        XCTAssertFalse(
            bookmarkItem(matchingTitlePattern: SyncDataMigrationFixture.setupBookmarkTitlePattern).exists,
            "Flow 05 Spread Privacy bookmark is already local.",
            file: file,
            line: line)
        app.dismissBookmarks(file: file, line: line)

        app.openNewTab(file: file, line: line)
        app.dismissAddressBarEditing(file: file, line: line)
        for title in SyncDataMigrationFixture.checkedFavoriteTitles {
            XCTAssertFalse(favoriteItem(named: title).exists, "Flow 05 favorite '\(title)' is already local.", file: file, line: line)
        }

        app.openPasswordManager(file: file, line: line)
        authenticateForPasswordAccessIfNeeded(file: file, line: line)
        XCTAssertTrue(app.passwordList.waitForHittableInAppWindow(in: app, timeout: UITestTimeouts.navigation), "Password list did not finish opening before the retained-data check.", file: file, line: line)
        XCTAssertTrue(app.buttons["Autofill.Passwords.Add"].waitForExistence(timeout: UITestTimeouts.navigation), "Password list content did not finish loading.", file: file, line: line)
        for name in SyncDataMigrationFixture.checkedLoginNames {
            XCTAssertFalse(app.passwordItem(named: name).exists, "Flow 05 login '\(name)' is already local.", file: file, line: line)
        }
        app.closePasswordManager(file: file, line: line)

        app.openCreditCards(file: file, line: line)
        app.authenticateForCreditCardAccessIfNeeded(using: springboard, file: file, line: line)
        XCTAssertTrue(app.buttons["Autofill.CreditCards.AddEmptyState"].waitForExistence(timeout: UITestTimeouts.navigation), "Credit card list did not finish opening before the retained-data check.", file: file, line: line)
        for name in SyncDataMigrationFixture.checkedCardNames {
            XCTAssertFalse(app.creditCardItem(named: name).exists, "Flow 05 card '\(name)' is already local.", file: file, line: line)
        }
        app.closeCreditCards(file: file, line: line)
    }

    /// Call after the ordered Flow 04 account is paired on Flow 05's clean device. This checks both the
    /// assertions present in Maestro Flow 05 and Flow 04's own uploaded fixture records.
    func assertFlow05SyncedData(file: StaticString = #filePath, line: UInt = #line) {
        assertDevelopment(file: file, line: line)
        waitForSyncToComplete(file: file, line: line)
        enableUnifiedFavoritesForSync(file: file, line: line)
        relaunchAppPreservingState(file: file, line: line)
        dismissMissingIconsPromptIfPresent()
        app.dismissAddressBarEditing(file: file, line: line)
        app.openBookmarks(file: file, line: line)
        dismissMissingIconsPromptIfPresent()
        for title in SyncDataMigrationFixture.checkedRootBookmarkTitles {
            assertBookmarkPresent(title, file: file, line: line)
        }
        assertBookmarkPresent(matchingTitlePattern: SyncDataMigrationFixture.setupBookmarkTitlePattern, file: file, line: line)
        assertBookmarkFolder(
            named: "news",
            containing: ["Breaking News, Latest News and Videos | CNN", "News, sport and opinion from the Guardian's global edition | The Guardian"],
            file: file,
            line: line)
        assertBookmarkFolder(
            named: "code",
            containing: ["GitHub - duckduckgo/Android: DuckDuckGo Android App", "GitHub - duckduckgo/iOS: DuckDuckGo iOS Application"],
            file: file,
            line: line)
        assertBookmarkFolder(
            named: "sports",
            containing: ["NFL.com | Official Site of the National Football League", "AS.com - Diario online deportivo. Fútbol, motor y mucho más"],
            file: file,
            line: line)
        app.dismissBookmarks(file: file, line: line)

        app.openNewTab(file: file, line: line)
        app.dismissAddressBarEditing(file: file, line: line)
        for title in SyncDataMigrationFixture.checkedFavoriteTitles {
            assertFavoritePresent(title, file: file, line: line)
        }

        app.openPasswordManager(file: file, line: line)
        guard requireAuthentication(
            reason: springboard.staticTexts["Unlock device to access passwords"],
            file: file,
            line: line) else { return }
        guard dismissPasswordImportPromoIfPresent(file: file, line: line) else { return }
        for login in SyncDataMigrationFixture.checkedLogins {
            assertSyncedLogin(named: login.name, username: login.username, domain: login.domain, file: file, line: line)
        }
        app.closePasswordManager(file: file, line: line)

        app.openCreditCards(file: file, line: line)
        guard requireAuthentication(
            reason: springboard.staticTexts["Unlock device to access credit cards"],
            file: file,
            line: line) else { return }
        XCTAssertTrue(app.buttons["Autofill.CreditCards.Add"].waitForExistence(timeout: UITestTimeouts.navigation), "Credit card list did not finish loading.", file: file, line: line)
        for (name, number) in SyncDataMigrationFixture.checkedCards {
            app.assertCreditCard(named: name, number: number, file: file, line: line)
        }
        app.closeCreditCards(file: file, line: line)
    }

    private func enableUnifiedFavoritesForSync(file: StaticString, line: UInt) {
        let toggle = app.switches["UnifiedFavoritesToggle"]
        let syncSettingsList = app.descendants(matching: .any)["SyncSettings.List.Main"]
        syncSettingsList.swipeUpToReveal(toggle, timeout: UITestTimeouts.navigation, file: file, line: line)
        XCTAssertTrue(toggle.waitForExistence(timeout: UITestTimeouts.navigation), "Unified Favorites toggle did not appear.", file: file, line: line)
        guard toggle.label == "Share Favorites Across Devices" else {
            XCTFail("Unified Favorites did not show the expected visible title.", file: file, line: line)
            return
        }
        if (toggle.value as? String) == "0" {
            toggle.tapWhenHittable(in: app, file: file, line: line)
        }
        XCTAssertEqual(toggle.value as? String, "1", "Unified Favorites must be enabled before Flow 05 checks favorites.", file: file, line: line)
    }

    private func navigateToSyncFixtureURL(_ url: String, expecting pageText: String, file: StaticString, line: UInt) {
        app.openURL(url, expecting: pageText, file: file, line: line)
    }

    private func bookmarkItem(named title: String) -> XCUIElement {
        app.tables["Bookmarks.List"].cells.matching(identifier: "Bookmarks.Item")
            .containing(.staticText, identifier: title)
            .firstMatch
    }

    private func bookmarkItem(matchingTitlePattern pattern: String) -> XCUIElement {
        bookmarkItems(matchingTitlePattern: pattern).firstMatch
    }

    private func bookmarkItems(matchingTitlePattern pattern: String) -> XCUIElementQuery {
        app.tables["Bookmarks.List"].cells.matching(identifier: "Bookmarks.Item")
            .descendants(matching: .staticText)
            .matching(NSPredicate(format: "label MATCHES %@", pattern))
    }

    private func folderItem(named title: String) -> XCUIElement {
        app.tables["Bookmarks.List"].cells.matching(identifier: "Bookmarks.Folder")
            .containing(.staticText, identifier: title)
            .firstMatch
    }

    private func bookmarkOrFolderItem(named title: String) -> XCUIElement {
        let bookmark = bookmarkItem(named: title)
        let folder = folderItem(named: title)
        return bookmark.exists ? bookmark : folder
    }

    private func assertBookmarkPresent(_ title: String, file: StaticString, line: UInt) {
        let item = bookmarkItem(named: title)
        XCTAssertTrue(item.waitForExistence(timeout: UITestTimeouts.elementExistence), "Bookmark '\(title)' did not appear.", file: file, line: line)
    }

    private func assertBookmarkPresent(matchingTitlePattern pattern: String, file: StaticString, line: UInt) {
        let item = bookmarkItem(matchingTitlePattern: pattern)
        XCTAssertTrue(item.waitForExistence(timeout: UITestTimeouts.elementExistence), "Bookmark matching '\(pattern)' did not appear.", file: file, line: line)
    }

    private func favoriteItem(named title: String) -> XCUIElement {
        // Favorite tiles combine their title and role into one accessible button, so there is no static-text child.
        app.buttons.matching(identifier: "Favorites.Item")
            .matching(NSPredicate(format: "label == %@", "\(title). Favorite"))
            .firstMatch
    }

    private func dismissMissingIconsPromptIfPresent() {
        let title = app.staticTexts["SyncFavicons.Title"]
        let isPresent = title.waitForExistence(timeout: 1)
        XCTContext.runActivity(named: isPresent ? "Sync missing-icons prompt observed" : "Sync missing-icons prompt absent") { _ in
            guard isPresent else { return }
            app.buttons["SyncFavicons.NotNow"].tapWhenHittable(in: app)
        }
    }

    private func assertFavoritePresent(_ title: String, file: StaticString, line: UInt) {
        XCTAssertTrue(favoriteItem(named: title).waitForExistence(timeout: UITestTimeouts.elementExistence), "Favorite '\(title)' did not appear.", file: file, line: line)
    }

    private func assertBookmarkFolder(named name: String, containing titles: [String], file: StaticString, line: UInt) {
        let folder = folderItem(named: name)
        XCTAssertTrue(folder.waitForExistence(timeout: UITestTimeouts.elementExistence), "Bookmark folder '\(name)' did not appear.", file: file, line: line)
        folder.tapWhenHittable(in: app, file: file, line: line)
        for title in titles {
            assertBookmarkPresent(title, file: file, line: line)
        }
        // BackButton is UIKit's standard navigation control; Bookmarks does not expose a distinct app-owned back action.
        app.navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(app.tables["Bookmarks.List"].waitForExistence(timeout: UITestTimeouts.navigation), "Bookmarks list did not return from folder '\(name)'.", file: file, line: line)
    }

    private func authenticateForPasswordAccessIfNeeded(file: StaticString, line: UInt) {
        // SpringBoard owns this authentication prompt and does not expose an app-owned identifier.
        let reason = springboard.staticTexts["Unlock device to access passwords"]
        guard reason.waitForExistence(timeout: 3) else { return }
        let passcodeField = springboard.secureTextFields.firstMatch
        springboard.enterSimulatorPasscode(file: file, line: line)
        springboard.waitForSystemAuthenticationToDismiss(reason: reason, passcodeField: passcodeField, file: file, line: line)
    }

    private func requireAuthentication(reason: XCUIElement, file: StaticString, line: UInt) -> Bool {
        // SpringBoard owns this prompt and exposes no app-owned accessibility identifier.
        guard reason.waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("The required SpringBoard authentication prompt did not appear before accessing populated Autofill data.", file: file, line: line)
            return false
        }
        let passcodeField = springboard.secureTextFields.firstMatch
        guard passcodeField.waitForExistence(timeout: UITestTimeouts.navigation) else {
            XCTFail("The required SpringBoard authentication prompt did not expose a secure passcode field.", file: file, line: line)
            return false
        }
        springboard.enterSimulatorPasscode(file: file, line: line)
        springboard.waitForSystemAuthenticationToDismiss(reason: reason, passcodeField: passcodeField, file: file, line: line)
        return true
    }

    private func assertSyncedLogin(named name: String, username: String, domain: String, file: StaticString, line: UInt) {
        let login = app.passwordItem(named: name)
        app.passwordList.scrollVerticallyToReveal(login, file: file, line: line)
        XCTAssertTrue(login.waitForExistence(timeout: UITestTimeouts.elementExistence), "Synced login '\(name)' did not appear.", file: file, line: line)
        login.tapWhenHittable(in: app, file: file, line: line)
        XCTAssertTrue(app.staticTexts[username].waitForExistence(timeout: UITestTimeouts.elementExistence), "Synced login '\(name)' did not show username '\(username)'.", file: file, line: line)
        XCTAssertTrue(app.staticTexts[domain].exists, "Synced login '\(name)' did not show domain '\(domain)'.", file: file, line: line)
        // UIKit supplies this navigation back control without an app-owned accessibility identifier.
        app.navigationBars.buttons["BackButton"].firstMatch.tapWhenHittable(in: app, file: file, line: line)
    }
}

private enum SyncDataMigrationFixture {
    struct CheckedLogin {
        let name: String
        let username: String
        let domain: String
    }

    static let setupFavorite = "DuckDuckGo - Protection. Privacy. Peace of mind."
    static let setupBookmarkTitlePattern = ".*Spread Privacy.*"
    static let setupBookmarkURLHost = "www.spreadprivacy.com"
    static let setupLoginName = "My Personal Website"
    static let setupLoginUsername = "me@mypersonalwebsite.com"
    static let setupLoginDomain = "mypersonalwebsite.com"
    static let setupCardNickname = "Maestro Test Card"
    static let setupCardholder = "Maestro Test"
    static let setupCardNumber = "378282246310005"
    static let setupCardSecurityCode = "123"

    static let checkedRootBookmarkTitles = [
        "Stack Overflow - Where Developers Learn, Share, & Build Careers",
        "DuckDuckGo — Privacy, simplified.",
        "DuckDuckGo · GitHub",
        "Wolfram|Alpha: Computational Intelligence",
    ]

    static let checkedFolderNames = [
        "news",
        "code",
        "sports",
    ]

    static let checkedBookmarkTitles = checkedRootBookmarkTitles + checkedFolderNames + [
        "Breaking News, Latest News and Videos | CNN",
        "News, sport and opinion from the Guardian's global edition | The Guardian",
        "GitHub - duckduckgo/Android: DuckDuckGo Android App",
        "GitHub - duckduckgo/iOS: DuckDuckGo iOS Application",
        "NFL.com | Official Site of the National Football League",
        "AS.com - Diario online deportivo. Fútbol, motor y mucho más",
    ]

    static let checkedFavoriteTitles = [
        setupFavorite,
        "NFL.com | Official Site of the National Football League",
        "DuckDuckGo · GitHub",
        "Stack Overflow - Where Developers Learn, Share, & Build Careers",
    ]

    static let checkedLogins: [CheckedLogin] = [
        CheckedLogin(name: "Dax Login", username: "daxthetest", domain: "duckduckgo.com"),
        CheckedLogin(name: "Github", username: "githubusername", domain: "github.com"),
        CheckedLogin(name: "StackOverflow", username: "stacker", domain: "stackoverflow.com"),
        CheckedLogin(name: setupLoginName, username: setupLoginUsername, domain: setupLoginDomain),
    ]

    static let checkedLoginNames = checkedLogins.map { $0.name }

    static let checkedCards: [(name: String, number: String)] = [
        ("Credit card", "5101 6737 0209 1308"),
        ("Debit card", "4242 4242 4242 4242"),
        (setupCardNickname, "3782 822463 10005"),
    ]

    static let checkedCardNames = checkedCards.map { $0.name }
}

#endif
