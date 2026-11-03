//
//  TenantTunnelSessionRecordTests.swift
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
@_spi(Testing) @testable import Networking
@testable import Subscription

final class TenantTunnelSessionRecordTests: XCTestCase {

    private var userDefaults: UserDefaults!
    private var record: TenantTunnelSessionRecord!

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: UUID().uuidString)
        record = TenantTunnelSessionRecord(userDefaults: userDefaults)
    }

    // MARK: - Minted session account

    func testLastMintedExternalID_isNilInitially() {
        XCTAssertNil(record.lastMintedExternalID)
    }

    func testRecordMinted_storesTheAccountInMemoryAndInUserDefaults() {
        record.recordMinted(makeContainer(externalID: "acct-a"))

        XCTAssertEqual(record.lastMintedExternalID, "acct-a")
        XCTAssertEqual(TenantTunnelSessionRecord(userDefaults: userDefaults).lastMintedExternalID, "acct-a")
    }

    func testRecordMinted_clearsAPendingReset() {
        record.requestReset()

        record.recordMinted(makeContainer(externalID: "acct-a"))

        XCTAssertFalse(record.isResetPending)
        XCTAssertFalse(TenantTunnelSessionRecord(userDefaults: userDefaults).isResetPending)
    }

    // MARK: - Restart decision

    func testShouldRestartTunnel_whenConnectedAndTheAdoptedAccountDiffers_returnsTrue() {
        record.recordMinted(makeContainer(externalID: "acct-a"))

        XCTAssertTrue(record.shouldRestartTunnel(adoptedExternalID: "acct-b", isTunnelConnected: true))
    }

    func testShouldRestartTunnel_whenTheAdoptedAccountMatches_returnsFalse() {
        record.recordMinted(makeContainer(externalID: "acct-a"))

        XCTAssertFalse(record.shouldRestartTunnel(adoptedExternalID: "acct-a", isTunnelConnected: true))
    }

    func testShouldRestartTunnel_whenTheTunnelIsNotConnected_returnsFalse() {
        record.recordMinted(makeContainer(externalID: "acct-a"))

        XCTAssertFalse(record.shouldRestartTunnel(adoptedExternalID: "acct-b", isTunnelConnected: false))
    }

    func testShouldRestartTunnel_whenNoMintedAccountIsRecorded_returnsFalse() {
        XCTAssertFalse(record.shouldRestartTunnel(adoptedExternalID: "acct-b", isTunnelConnected: true))
    }

    func testShouldRestartTunnel_whenTheAdoptedAccountIsUnknown_returnsFalse() {
        record.recordMinted(makeContainer(externalID: "acct-a"))

        XCTAssertFalse(record.shouldRestartTunnel(adoptedExternalID: nil, isTunnelConnected: true))
    }

    func testShouldRestartTunnel_usesTheAccountRecordedByAnEarlierProcess() {
        record.recordMinted(makeContainer(externalID: "acct-a"))
        let relaunched = TenantTunnelSessionRecord(userDefaults: userDefaults)

        XCTAssertTrue(relaunched.shouldRestartTunnel(adoptedExternalID: "acct-b", isTunnelConnected: true))
    }

    // MARK: - Reset

    func testIsResetPending_isFalseInitially() {
        XCTAssertFalse(record.isResetPending)
    }

    func testRequestReset_isPersisted() {
        record.requestReset()

        XCTAssertTrue(record.isResetPending)
        XCTAssertTrue(TenantTunnelSessionRecord(userDefaults: userDefaults).isResetPending)
    }

    func testDidSendReset_clearsThePendingResetAndTheMintedAccount() {
        record.recordMinted(makeContainer(externalID: "acct-a"))
        record.requestReset()

        record.didSendReset()

        XCTAssertFalse(record.isResetPending)
        XCTAssertNil(record.lastMintedExternalID)
        let relaunched = TenantTunnelSessionRecord(userDefaults: userDefaults)
        XCTAssertFalse(relaunched.isResetPending)
        XCTAssertNil(relaunched.lastMintedExternalID)
    }

    // MARK: - Helpers

    private func makeContainer(externalID: String) -> TokenContainer {
        OAuthTokensFactory.makeTokenContainer(refreshToken: UUID().uuidString, externalID: externalID)
    }
}
