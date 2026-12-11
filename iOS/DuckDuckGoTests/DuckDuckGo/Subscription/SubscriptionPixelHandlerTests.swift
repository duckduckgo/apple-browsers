//
//  SubscriptionPixelHandlerTests.swift
//  DuckDuckGoTests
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
import OHHTTPStubs
import OHHTTPStubsSwift
import Networking
@testable import Core
@testable import DuckDuckGo
import Common
import FoundationExtensions
import Subscription
import PixelKit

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
        let suiteName = "SubscriptionPixelHandlerTests.\(UUID().uuidString)"
        defaultsSuiteName = suiteName
        defaults = UserDefaults(suiteName: suiteName)!

        pixelKit = makePixelKit(source: pixelSource)
    }

    private func makePixelKit(source: String) -> PixelKit {
        let fireRequest: PixelKit.FireRequest = { pixelName, _, parameters, _, _, onComplete in
            self.firedPixels.append(FiredPixel(name: pixelName, parameters: parameters))
            DispatchQueue.main.async {
                onComplete(true, nil)
            }
        }

        return PixelKit(
            dryRun: false,
            appVersion: "1.0.0",
            source: source,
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
                "source": subscriptionSource.rawValue,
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
                PixelKit.Parameters.pixelSource: pixelSource,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testOSDistributionActiveSubscription() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: pixelKit)
        handler.handle(pixel: .osDistributionActiveSubscription)

        let osMajorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let expectedName = "os_distribution_active_subscriptions_major_version_\(osMajorVersion)_ios_phone_monthly"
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
                "source": subscriptionSource.rawValue,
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
        expectedParameters["source"] = subscriptionSource.rawValue
        expectedParameters[PixelKit.Parameters.pixelSource] = pixelSource
        expectedParameters[PixelKit.Parameters.appVersion] = "1.0.0"
        expectedParameters[PixelKit.Parameters.underlyingErrorCode] = "2"
        expectedParameters[PixelKit.Parameters.errorCode] = "11003"
        expectedParameters[PixelKit.Parameters.underlyingErrorDomain] = OAuthRequest.TokenStatus.errorDomain
        expectedParameters[PixelKit.Parameters.errorDomain] = OAuthClientError.errorDomain
        XCTAssertNil(data.parameters["reason"])
        XCTAssertNil(data.parameters["token_status"])

        assertDailyAndCountPixel(
            baseName: SubscriptionAutomaticSignOutPixel.automaticSignOut(data, subscriptionSource, error).name,
            expectedParameters: expectedParameters
        )
    }

    /// The platform and form-factor markers are the only thing separating this pixel from the Android
    /// pixel of the same name, so the fired names are asserted in full.
    func testAutomaticSignOutPixelCarriesPlatformAndFormFactorMarkers() {
        let expectedMarkers: [(source: PixelKit.Source, marker: String)] = [
            (.iOS, "_ios_phone"),
            (.iPadOS, "_ios_tablet")
        ]

        for expected in expectedMarkers {
            firedPixels.removeAll()
            let data = makeAutomaticSignOutPixelData()
            let error = OAuthClientError.invalidTokenRequest(.reused)
            let handler = SubscriptionPixelHandler(source: subscriptionSource,
                                                   pixelKit: makePixelKit(source: expected.source.rawValue))

            handler.handle(pixel: .automaticSignOut(data, error))

            let baseName = "m_privacy-pro_auth_account_automatically_signed_out" + expected.marker
            XCTAssertNotNil(firedPixels.first(where: { $0.name == baseName + "_daily" }),
                            "Expected \(baseName)_daily, got \(firedPixels.map(\.name))")
            XCTAssertNotNil(firedPixels.first(where: { $0.name == baseName + "_count" }),
                            "Expected \(baseName)_count, got \(firedPixels.map(\.name))")
        }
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
                "source": subscriptionSource.rawValue,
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
                "source": subscriptionSource.rawValue,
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
                "source": subscriptionSource.rawValue,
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
                "source": subscriptionSource.rawValue,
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
                "source": subscriptionSource.rawValue,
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
                "source": subscriptionSource.rawValue,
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
                "source": subscriptionSource.rawValue,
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
                "source": subscriptionSource.rawValue,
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
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: phonePixelKit)
        handler.handle(pixel: .keychainAccessError(.getAuthToken, error, keychainErrorSource))

        assertLegacyDailyAndCountPixel(
            baseName: "m_privacy-pro_keychain_access_error", platformMarker: "_ios_phone",
            expectedParameters: [
                "access_type": "getAuthToken",
                "error": error.localizedDescription,
                "source": expectedSource,
                "authVersion": "v2",
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    // MARK: - Backup token

    /// A PixelKit for an iPhone, so the names carry the `_ios_phone` marker.
    private var phonePixelKit: PixelKit {
        makePixelKit(source: PixelKit.Source.iOS.rawValue)
    }

    func testBackupRestoredPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: phonePixelKit)
        handler.handle(pixel: .backupRestored(.missingToken))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_restored", platformMarker: "_ios_phone",
            expectedParameters: [
                "trigger": "missing_token",
                PixelKit.Parameters.pixelSource: PixelKit.Source.iOS.rawValue,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testBackupRestoreFailedPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: phonePixelKit)
        handler.handle(pixel: .backupRestoreFailed(.invalidToken, .accountMismatch, TokenBackupError.accountMismatch))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_restore_failed", platformMarker: "_ios_phone",
            expectedParameters: [
                "trigger": "invalid_token",
                "reason": "account_mismatch",
                PixelKit.Parameters.pixelSource: PixelKit.Source.iOS.rawValue,
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.errorCode: "11501",
                PixelKit.Parameters.errorDomain: TokenBackupError.errorDomain
            ]
        )
    }

    func testBackupRenewedPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: phonePixelKit)
        handler.handle(pixel: .backupRenewed)

        assertStandardPixel(
            name: "subscription_auth-backup_renewed_ios_phone",
            expectedParameters: [
                PixelKit.Parameters.pixelSource: PixelKit.Source.iOS.rawValue,
                PixelKit.Parameters.appVersion: "1.0.0"
            ]
        )
    }

    func testBackupRenewalFailedPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: phonePixelKit)
        handler.handle(pixel: .backupRenewalFailed(URLError(.timedOut)))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_renewal_failed", platformMarker: "_ios_phone",
            expectedParameters: [
                PixelKit.Parameters.pixelSource: PixelKit.Source.iOS.rawValue,
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.errorCode: String(URLError.timedOut.rawValue),
                PixelKit.Parameters.errorDomain: NSURLErrorDomain
            ]
        )
    }

    func testBackupKeychainErrorPixel() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: phonePixelKit)
        handler.handle(pixel: .backupKeychainError(.restore, .write, AccountKeychainAccessError.keychainSaveFailure(errSecIO)))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_keychain_error", platformMarker: "_ios_phone",
            expectedParameters: [
                "action": "restore",
                "operation": "write",
                PixelKit.Parameters.pixelSource: PixelKit.Source.iOS.rawValue,
                PixelKit.Parameters.appVersion: "1.0.0",
                PixelKit.Parameters.errorCode: "12404",
                PixelKit.Parameters.errorDomain: AccountKeychainAccessError.errorDomain,
                PixelKit.Parameters.underlyingErrorCode: String(errSecIO),
                PixelKit.Parameters.underlyingErrorDomain: AccountKeychainAccessError.errorDomain
            ]
        )
    }

    func testBackupKeychainErrorPixel_foundByTheStorage_reportsNoAction() {
        let handler = SubscriptionPixelHandler(source: subscriptionSource, pixelKit: phonePixelKit)
        handler.handle(pixel: .backupKeychainError(nil, .read, AccountKeychainAccessError.failedToDecodeKeychainData))

        assertDailyAndCountPixel(
            baseName: "subscription_auth-backup_keychain_error", platformMarker: "_ios_phone",
            expectedParameters: [
                "action": "none",
                "operation": "read",
                PixelKit.Parameters.pixelSource: PixelKit.Source.iOS.rawValue,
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

    private func assertDailyAndCountPixel(baseName: String, platformMarker: String = "", expectedParameters: [String: String]) {
        let dailyName = baseName + "_daily" + platformMarker
        let countName = baseName + "_count" + platformMarker

        var modifiedExpectedParameters = expectedParameters
        let daily = firedPixels.first(where: { $0.name == dailyName })
        let count = firedPixels.first(where: { $0.name == countName })

        XCTAssertNotNil(daily, "Expected daily pixel \(dailyName)")
        XCTAssertNotNil(count, "Expected count pixel \(countName)")

        if daily?.parameters[PixelKit.Parameters.test] != nil {
            modifiedExpectedParameters[PixelKit.Parameters.test] = "1"
        }

        assertParameters(modifiedExpectedParameters, in: daily?.parameters)
        assertParameters(modifiedExpectedParameters, in: count?.parameters)
    }

    private func assertLegacyDailyAndCountPixel(baseName: String, platformMarker: String = "", expectedParameters: [String: String]) {
        let dailyName = baseName + "_d" + platformMarker
        let countName = baseName + "_c" + platformMarker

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
        XCTAssertEqual(SubscriptionPixelHandler.Source.mainApp.rawValue, "MainApp")
        XCTAssertEqual(SubscriptionPixelHandler.Source.systemExtension.rawValue, "SysExt")
    }

    private func assertLegacyDailyPixel(baseName: String, expectedParameters: [String: String]) {
        let legacyDailyName = baseName + "_d"
        let legacyDaily = firedPixels.first(where: { $0.name == legacyDailyName })

        var modifiedExpectedParameters = expectedParameters
        if legacyDaily?.parameters[PixelKit.Parameters.test] != nil {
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

        XCTAssertEqual(actual.count, expected.count, "Expected \(expected.count) parameters but got \(actual.count)")
        for (key, value) in expected {
            XCTAssertEqual(actual[key], value, "Expected parameter |\(key)| to be |\(value)|")
        }
    }
}
