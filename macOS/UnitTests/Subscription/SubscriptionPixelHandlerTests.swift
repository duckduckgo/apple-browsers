//
//  SubscriptionPixelHandlerTests.swift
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
@testable import DuckDuckGo_Privacy_Browser
@testable import PixelKit
@testable import Subscription
import Networking

final class SubscriptionPixelHandlerTests: XCTestCase {

    private let mainTokenKey = SubscriptionTokenKeychainStorage.SubscriptionKeychainField.tokenContainer.keyValue
    private let backupTokenKey = SubscriptionTokenKeychainStorage.SubscriptionKeychainField.backupTokenContainer.keyValue

    private struct FiredPixel {
        let name: String
        let parameters: [String: String]
    }

    private var firedPixels: [FiredPixel] = []
    private var defaults: UserDefaults!
    private var defaultsSuiteName: String!
    private var pixelKit: PixelKit!
    private let pixelSource = "test-source"
    private let subscriptionSource: SubscriptionPixelHandler.Source = .mainApp

    override func setUp() {
        super.setUp()
        NSError.disableSwizzledDescription = true
        let suiteName = "SubscriptionPixelHandlerTests.\(UUID().uuidString)"
        defaultsSuiteName = suiteName
        defaults = UserDefaults(suiteName: suiteName)!

        let fireRequest: PixelKit.FireRequest = { pixelName, _, parameters, _, _, onComplete in
            self.firedPixels.append(FiredPixel(name: pixelName, parameters: parameters))
            DispatchQueue.main.async {
                onComplete(true, nil)
            }
        }

        pixelKit = PixelKit(
            dryRun: false,
            appVersion: "1.0.0",
            source: pixelSource,
            defaultHeaders: [:],
            defaults: defaults,
            fireRequest: fireRequest
        )
    }

    override func tearDown() {
        pixelKit = nil
        if let defaultsSuiteName {
            defaults.removePersistentDomain(forName: defaultsSuiteName)
        }
        defaults = nil
        defaultsSuiteName = nil
        firedPixels.removeAll()
        super.tearDown()
    }

    func testInvalidRefreshTokenDetectedPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .invalidRefreshToken)

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionInvalidRefreshTokenDetected(subscriptionSource).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testSubscriptionActivePixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .subscriptionIsActive)

        assertLegacyDailyPixel(
            baseName: SubscriptionPixel.subscriptionActive.name,
            expectedParameters: [
                "auth_version": "v2",
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testOSDistributionActiveSubscription() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .osDistributionActiveSubscription)

        let osMajorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let expectedName = "os_distribution_active_subscriptions_major_version_\(osMajorVersion)_macos_desktop_monthly"
        XCTAssertTrue(firedPixels.contains { $0.name == expectedName },
                      "Expected \(expectedName). Fired: \(firedPixels.map(\.name))")
    }

    func testGetTokensErrorPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        let error = OAuthClientError.invalidTokenRequest(.reused)
        handler.handle(pixel: .getTokensError(.localValid, error))

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionAuthV2GetTokensError(.localValid, subscriptionSource, error).name,
            expectedParameters: [
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.underlyingErrorCode: "2",
                PixelKit.Parameters.errorCode: "11003",
                PixelKit.Parameters.underlyingErrorDomain: OAuthRequest.TokenStatus.errorDomain,
                PixelKit.Parameters.errorDomain: OAuthClientError.errorDomain,
                "source": subscriptionSource.description,
                "policycache": AuthTokensCachePolicy.localValid.description
            ]
        )
    }

    func testAutomaticSignOutPixel() {
        let data = makeAutomaticSignOutPixelData()
        let error = OAuthClientError.invalidTokenRequest(.reused)
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .automaticSignOut(data, error))

        var expectedParameters = data.parameters
        expectedParameters["source"] = subscriptionSource.description
        expectedParameters[PixelKit.Parameters.pixelSource] = pixelSource
        expectedParameters[PixelKit.Parameters.appVersion] = "1.0.0"
        expectedParameters[PixelKit.Parameters.underlyingErrorCode] = "2"
        expectedParameters[PixelKit.Parameters.errorCode] = "11003"
        expectedParameters[PixelKit.Parameters.underlyingErrorDomain] = OAuthRequest.TokenStatus.errorDomain
        expectedParameters[PixelKit.Parameters.errorDomain] = OAuthClientError.errorDomain
        XCTAssertNil(data.parameters["reason"])
        XCTAssertNil(data.parameters["token_status"])

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionAutomaticSignOut(data, subscriptionSource, error).name,
            expectedParameters: expectedParameters
        )
    }

    func testInvalidRefreshTokenSignedOutPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .invalidRefreshTokenSignedOut)

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionInvalidRefreshTokenSignedOut.name,
            expectedParameters: [
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testInvalidRefreshTokenRecoveredPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .invalidRefreshTokenRecovered(.backup))

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionInvalidRefreshTokenRecovered(.backup).name,
            expectedParameters: [
                "recovery_method": "backup",
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testPurchaseSuccessAfterPendingTransactionPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .purchaseSuccessAfterPendingTransaction)

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionPurchaseSuccessAfterPendingTransaction(subscriptionSource).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testPendingTransactionApprovedPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .pendingTransactionApproved)

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionPendingTransactionApproved(subscriptionSource).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testKeychainDataAddedToBacklogPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .keychainBacklog(.dataAddedToTheBacklog(key: mainTokenKey)))

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionKeychainManagerDataAddedToTheBacklog(subscriptionSource, tokenType: .main).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                "token_type": "main",
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testKeychainDeallocatedWithBacklogPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .keychainBacklog(.deallocatedWithBacklog(key: mainTokenKey)))

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionKeychainManagerDeallocatedWithBacklog(subscriptionSource, tokenType: .main).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                "token_type": "main",
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testKeychainDataWroteFromBacklogPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .keychainBacklog(.dataWroteFromBacklog(key: mainTokenKey)))

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionKeychainManagerDataWroteFromBacklog(subscriptionSource, tokenType: .main).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                "token_type": "main",
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testKeychainFailedToWriteFromBacklogPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .keychainBacklog(.failedToWriteDataFromBacklog(key: mainTokenKey)))

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionKeychainManagerFailedToWriteDataFromBacklog(subscriptionSource, tokenType: .main).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                "token_type": "main",
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testKeychainBacklogPixelForTheBackupTokenReportsTheBackupTokenType() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .keychainBacklog(.dataAddedToTheBacklog(key: backupTokenKey)))

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionKeychainManagerDataAddedToTheBacklog(subscriptionSource, tokenType: .backup).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                "token_type": "backup",
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testKeychainBacklogPixelForAnotherItemHasNoTokenType() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .keychainBacklog(.dataAddedToTheBacklog(key: "unrelated-key")))

        assertDailyAndCountPixel(
            baseName: SubscriptionPixel.subscriptionKeychainManagerDataAddedToTheBacklog(subscriptionSource, tokenType: nil).name,
            expectedParameters: [
                "source": subscriptionSource.description,
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    // MARK: - Keychain access error

    func testKeychainAccessErrorPixel_fromTheBrowser() {
        assertKeychainAccessErrorPixel(keychainErrorSource: .browser, expectedSource: "browser")
    }

    func testKeychainAccessErrorPixel_fromTheVPN() {
        assertKeychainAccessErrorPixel(keychainErrorSource: .vpn, expectedSource: "vpn")
    }

    func testKeychainAccessErrorPixel_fromPIR() {
        assertKeychainAccessErrorPixel(keychainErrorSource: .pir, expectedSource: "pir")
    }

    private func assertKeychainAccessErrorPixel(keychainErrorSource: KeychainErrorSource, expectedSource: String) {
        let error = AccountKeychainAccessError.keychainLookupFailure(errSecInteractionNotAllowed)
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .keychainAccessError(.getAuthToken, error, keychainErrorSource))

        assertLegacyDailyAndCountPixel(
            baseName: "m_mac_privacy-pro_keychain_access_error",
            expectedParameters: [
                "access_type": "getAuthToken",
                "error": error.description,
                "source": expectedSource,
                "authVersion": "v2",
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.errorCode: "12406",
                PixelKit.Parameters.errorDomain: AccountKeychainAccessError.errorDomain,
                PixelKit.Parameters.underlyingErrorCode: String(errSecInteractionNotAllowed),
                PixelKit.Parameters.underlyingErrorDomain: AccountKeychainAccessError.errorDomain
            ]
        )
    }

    // MARK: - Backup token

    func testBackupRestoredPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .backupRestored(.missingToken))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_restored_macos",
            expectedParameters: [
                "trigger": "missing_token",
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testBackupRestoreFailedPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .backupRestoreFailed(.invalidToken, .accountMismatch, TokenBackupError.accountMismatch))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_restore_failed_macos",
            expectedParameters: [
                "trigger": "invalid_token",
                "reason": "account_mismatch",
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.errorCode: "11501",
                PixelKit.Parameters.errorDomain: TokenBackupError.errorDomain
            ]
        )
    }

    func testBackupRenewedPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .backupRenewed)

        assertStandardPixel(
            name: "subscription_auth-backup_renewed_macos",
            expectedParameters: [
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testBackupRenewalFailedPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .backupRenewalFailed(URLError(.timedOut)))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_renewal_failed_macos",
            expectedParameters: [
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.errorCode: String(URLError.timedOut.rawValue),
                PixelKit.Parameters.errorDomain: NSURLErrorDomain
            ]
        )
    }

    func testBackupKeychainErrorPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .backupKeychainError(.restore, .write, AccountKeychainAccessError.keychainSaveFailure(errSecIO)))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_keychain_error_macos",
            expectedParameters: [
                "action": "restore",
                "operation": "write",
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.errorCode: "12404",
                PixelKit.Parameters.errorDomain: AccountKeychainAccessError.errorDomain,
                PixelKit.Parameters.underlyingErrorCode: String(errSecIO),
                PixelKit.Parameters.underlyingErrorDomain: AccountKeychainAccessError.errorDomain
            ]
        )
    }

    func testBackupKeychainErrorPixel_foundByTheStorage_reportsNoAction() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .backupKeychainError(nil, .read, AccountKeychainAccessError.failedToDecodeKeychainData))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_keychain_error_macos",
            expectedParameters: [
                "action": "none",
                "operation": "read",
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.errorCode: "12400",
                PixelKit.Parameters.errorDomain: AccountKeychainAccessError.errorDomain
            ]
        )
    }

    private func assertStandardPixel(name: String, expectedParameters: [String: String]) {
        let pixel = firedPixels.first(where: { $0.name == name })
        XCTAssertNotNil(pixel, "Expected pixel \(name). Fired: \(firedPixels.map(\.name))")

        var modifiedExpectedParameters = expectedParameters
        if pixel?.parameters[PixelKit.Parameters.test] != nil {
            modifiedExpectedParameters[PixelKit.Parameters.test] = "1"
        }
        assertParameters(modifiedExpectedParameters, in: pixel?.parameters)
    }

    private func assertDailyAndCountPixel(baseName: String, expectedParameters: [String: String]) {
        let dailyName = baseName + "_daily"
        let countName = baseName + "_count"

        var modifiedExpectedParameters = expectedParameters
        let daily = firedPixels.first(where: { $0.name == dailyName })
        let count = firedPixels.first(where: { $0.name == countName })

        XCTAssertNotNil(daily, "Expected daily pixel \(dailyName)")
        XCTAssertNotNil(count, "Expected count pixel \(countName)")

        if let test = daily?.parameters[PixelKit.Parameters.test] {
            modifiedExpectedParameters[PixelKit.Parameters.test] = "1"
        }

        assertParameters(modifiedExpectedParameters, in: daily?.parameters)
        assertParameters(modifiedExpectedParameters, in: count?.parameters)
    }

    private func assertLegacyDailyAndCountPixel(baseName: String, expectedParameters: [String: String]) {
        let dailyName = baseName + "_d"
        let countName = baseName + "_c"

        var modifiedExpectedParameters = expectedParameters
        let daily = firedPixels.first(where: { $0.name == dailyName })
        let count = firedPixels.first(where: { $0.name == countName })

        XCTAssertNotNil(daily, "Expected daily pixel \(dailyName). Fired: \(firedPixels.map(\.name))")
        XCTAssertNotNil(count, "Expected count pixel \(countName). Fired: \(firedPixels.map(\.name))")

        if daily?.parameters[PixelKit.Parameters.test] != nil {
            modifiedExpectedParameters[PixelKit.Parameters.test] = "1"
        }

        assertParameters(modifiedExpectedParameters, in: daily?.parameters)
        assertParameters(modifiedExpectedParameters, in: count?.parameters)
    }

    private func makeAutomaticSignOutPixelData() -> SubscriptionAutomaticSignOutPixelData {
        SubscriptionAutomaticSignOutPixelData(
            recoveryOutcome: .failed,
            backupOutcome: .rejected,
            tokenCachePolicy: .localValid,
            entitlementStateBefore: .present,
            accessTokenTimeRemainingBefore: .expired,
            refreshTokenTimeRemainingBefore: .moreThanThreeDays,
            refreshTokenAgeBefore: .oneToThreeDays,
            cachedSubscriptionStatusBefore: .autoRenewable,
            cachedSubscriptionTrialStatusBefore: .active,
            cachedSubscriptionPurchasePlatformBefore: .appStore,
            cachedSubscriptionTimeRemainingBefore: .moreThanThreeDays,
            storedRefreshTokenStateDuringAttempt: .changed,
            localTokenStateAfterSignOut: .missing)
    }

    func testAuthenticationPixelsUseLegacySourceValues() {
        XCTAssertEqual(SubscriptionPixelHandler.Source.mainApp.description, "MainApp")
        XCTAssertEqual(SubscriptionPixelHandler.Source.systemExtension.description, "SysExt")
        XCTAssertEqual(SubscriptionPixelHandler.Source.vpnApp.description, "VPNApp")
        XCTAssertEqual(SubscriptionPixelHandler.Source.dbp.description, "DBP")
    }

    private func assertLegacyDailyPixel(baseName: String, expectedParameters: [String: String]) {
        let legacyDailyName = baseName + "_d"
        let legacyDaily = firedPixels.first(where: { $0.name == legacyDailyName })

        var modifiedExpectedParameters = expectedParameters
        if let test = legacyDaily?.parameters[PixelKit.Parameters.test] {
            modifiedExpectedParameters[PixelKit.Parameters.test] = "1"
        }
        XCTAssertNotNil(legacyDaily, "Expected legacy daily pixel \(legacyDailyName)")
        assertParameters(modifiedExpectedParameters, in: legacyDaily?.parameters)
    }

    private func assertParameters(_ expected: [String: String], in actual: [String: String]?) {
        guard let actual else {
            XCTFail("Expected parameters but got nil")
            return
        }

        for (key, value) in expected {
            XCTAssertEqual(actual[key], value, "Expected parameter |\(key)| to be |\(value)|")
        }
        XCTAssertEqual(actual.count, expected.count, "Expected \(expected.count): \(expected)\n parameters but got \(actual.count): \(actual)")
    }
}
