//
//  DataBrokerProtectionSubscriptionEventHandlerTests.swift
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
import Common
import DataBrokerProtection_macOS
import DataBrokerProtectionCore

@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class DataBrokerProtectionSubscriptionEventHandlerTests: XCTestCase {

    private var featureDisabler: MockFeatureDisabler!
    private var authenticationManager: MockEntitlementStatusAuthenticationManager!
    private var firedPixels: [String] = []
    private var firedParameters: [[String: String]] = []
    private var sut: DataBrokerProtectionSubscriptionEventHandler!

    override func setUp() async throws {
        featureDisabler = MockFeatureDisabler()
        authenticationManager = MockEntitlementStatusAuthenticationManager()
        firedPixels = []
        firedParameters = []
        let pixelHandler = EventMapping<DataBrokerProtectionMacOSPixels> { [weak self] event, _, _, _ in
            self?.firedPixels.append(event.name)
            self?.firedParameters.append(event.parameters ?? [:])
        }
        sut = DataBrokerProtectionSubscriptionEventHandler(featureDisabler: featureDisabler,
                                                           authenticationManager: authenticationManager,
                                                           pixelHandler: pixelHandler,
                                                           featureFlagger: EntitlementCheckErrorHandlingFlagStub())
    }

    override func tearDown() async throws {
        sut = nil
        firedPixels = []
        firedParameters = []
        authenticationManager = nil
        featureDisabler = nil
    }

    func testEntitlementLost_tokenWithoutTheEntitlement_disablesAndDeletes() async {
        authenticationManager.entitlementStatusValue = .disabled

        await sut.entitlementsDidChange(hasEntitlements: false)

        XCTAssertTrue(featureDisabler.disableAndDeleteWasCalled)
        XCTAssertEqual(firedPixels, ["m_mac_dbp_macos_entitlement_invalid"])
    }

    func testFlagOff_entitlementLost_disablesAndDeletesWithoutCheckingTheToken() async {
        authenticationManager.entitlementStatusValue = .error(.noToken)
        let sut = DataBrokerProtectionSubscriptionEventHandler(
            featureDisabler: featureDisabler,
            authenticationManager: authenticationManager,
            pixelHandler: EventMapping<DataBrokerProtectionMacOSPixels> { [weak self] event, _, _, _ in
                self?.firedPixels.append(event.name)
            },
            featureFlagger: EntitlementCheckErrorHandlingFlagStub(isEntitlementCheckErrorHandlingOn: false))

        await sut.entitlementsDidChange(hasEntitlements: false)

        XCTAssertTrue(featureDisabler.disableAndDeleteWasCalled)
        XCTAssertEqual(firedPixels, ["m_mac_dbp_macos_entitlement_invalid"])
    }

    func testEntitlementLost_userSignedOut_skipsTheCheck() async {
        authenticationManager.entitlementStatusValue = .error(.noToken)

        await sut.entitlementsDidChange(hasEntitlements: false, userInitiated: true)

        XCTAssertFalse(featureDisabler.disableAndDeleteWasCalled)
        XCTAssertEqual(firedPixels, [])
    }

    func testEntitlementLost_noTokenCanBeRead_keepsTheData() async {
        authenticationManager.entitlementStatusValue = .error(.noToken)

        await sut.entitlementsDidChange(hasEntitlements: false)

        XCTAssertFalse(featureDisabler.disableAndDeleteWasCalled)
        XCTAssertEqual(firedPixels, ["m_mac_dbp_macos_entitlement_error"])
        XCTAssertEqual(firedParameters, [["reason": "no_token"]])
    }

    func testEntitlementLost_tokenRestoredWithTheEntitlement_keepsTheData() async {
        authenticationManager.entitlementStatusValue = .enabled

        await sut.entitlementsDidChange(hasEntitlements: false)

        XCTAssertFalse(featureDisabler.disableAndDeleteWasCalled)
        XCTAssertEqual(firedPixels, ["m_mac_dbp_macos_entitlement_valid"])
    }

    func testEntitlementGained_keepsTheDataWithoutCheckingTheToken() async {
        authenticationManager.entitlementStatusValue = .disabled

        await sut.entitlementsDidChange(hasEntitlements: true)

        XCTAssertFalse(featureDisabler.disableAndDeleteWasCalled)
        XCTAssertEqual(firedPixels, ["m_mac_dbp_macos_entitlement_valid"])
        XCTAssertEqual(authenticationManager.entitlementStatusCallCount, 0)
    }

    func testSignOut_disablesAndDeletes() {
        sut.handleAccountDidSignOut()

        XCTAssertTrue(featureDisabler.disableAndDeleteWasCalled)
    }
}

private final class MockEntitlementStatusAuthenticationManager: DataBrokerProtectionAuthenticationManaging {
    var entitlementStatusValue: DataBrokerProtectionEntitlementStatus = .error(.unknown)
    private(set) var entitlementStatusCallCount = 0

    var isUserAuthenticated: Bool { get async { false } }
    var isUserEligibleForFreeTrial: Bool { false }
    func accessToken() async -> String? { nil }
    func getAuthHeader() async -> String? { nil }

    func entitlementStatus() async -> DataBrokerProtectionEntitlementStatus {
        entitlementStatusCallCount += 1
        return entitlementStatusValue
    }
}

private struct EntitlementCheckErrorHandlingFlagStub: EntitlementCheckErrorHandlingFeatureFlagging {
    var isEntitlementCheckErrorHandlingOn = true
}
