//
//  TenantSessionStateTests.swift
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

final class TenantSessionStateTests: XCTestCase {

    private var userDefaults: UserDefaults!
    private var state: TenantSessionState!
    private let cutoff = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: UUID().uuidString)
        state = TenantSessionState(userDefaults: userDefaults)
    }

    func testModeDefaultsToShared() {
        XCTAssertEqual(state.mode, .shared)
    }

    func testModeRoundTrips() {
        state.mode = .owned
        XCTAssertEqual(state.mode, .owned)
        XCTAssertEqual(userDefaults.string(forKey: "com.duckduckgo.subscription.tenantSessionMode"), "owned")
    }

    func testSignOutCutoffKeyMatchesTokenBackupStore() {
        userDefaults.set(cutoff, forKey: "com.duckduckgo.subscription.signOutCutoff")
        XCTAssertEqual(state.signOutCutoff, cutoff)
    }

    func testNeedsSessionIsPerTenant() {
        XCTAssertFalse(state.needsSession(.vpn))
        state.setNeedsSession(true, for: .vpn)
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertFalse(state.needsSession(.pir))
        XCTAssertTrue(userDefaults.bool(forKey: "com.duckduckgo.subscription.vpn.needsSession"))
    }

    func testHasAdoptedIsPerTenant() {
        XCTAssertFalse(state.hasAdopted(.vpn))
        state.setHasAdopted(true, for: .vpn)
        XCTAssertTrue(state.hasAdopted(.vpn))
        XCTAssertFalse(state.hasAdopted(.pir))
        XCTAssertTrue(userDefaults.bool(forKey: "com.duckduckgo.subscription.vpn.hasAdopted"))
        state.setHasAdopted(false, for: .vpn)
        XCTAssertFalse(state.hasAdopted(.vpn))
    }

    func testPublishSignOutCutoff_isReadBack() {
        state.publishSignOutCutoff(cutoff)

        XCTAssertEqual(state.signOutCutoff, cutoff)
        XCTAssertEqual(userDefaults.object(forKey: "com.duckduckgo.subscription.signOutCutoff") as? Date, cutoff)
    }

    func testPublishSignOutCutoff_nil_removesIt() {
        state.publishSignOutCutoff(cutoff)

        state.publishSignOutCutoff(nil)

        XCTAssertNil(state.signOutCutoff)
    }

    func testIsStale_issuedAtCutoff_isPredatesSignOut() {
        userDefaults.set(cutoff, forKey: "com.duckduckgo.subscription.signOutCutoff")
        let container = OAuthTokensFactory.makeTokenContainer(refreshTokenIssuedAt: cutoff)
        XCTAssertEqual(state.isStale(container), .predatesSignOut)
    }

    func testIsStale_issuedAfterCutoff_sameAccount_isNil() {
        userDefaults.set(cutoff, forKey: "com.duckduckgo.subscription.signOutCutoff")
        state.accountExternalID = "acct"
        let container = OAuthTokensFactory.makeTokenContainer(externalID: "acct", refreshTokenIssuedAt: cutoff.addingTimeInterval(1))
        XCTAssertNil(state.isStale(container))
    }

    func testIsStale_otherExternalID_isAnotherAccount() {
        state.accountExternalID = "acct"
        let container = OAuthTokensFactory.makeTokenContainer(externalID: "other")
        XCTAssertEqual(state.isStale(container), .anotherAccount)
    }

    func testIsStale_noMarker_skipsAccountCheck() {
        let container = OAuthTokensFactory.makeTokenContainer(externalID: "other")
        XCTAssertNil(state.isStale(container))
    }

    func testMainAppSessionDidChange_recordsTheAccountAndPostsAuthorityChanged() {
        let signaling = RecordingTenantSessionSignaling()

        state.mainAppSessionDidChange(to: OAuthTokensFactory.makeTokenContainer(externalID: "acct"), signaling: signaling)

        XCTAssertEqual(state.accountExternalID, "acct")
        XCTAssertEqual(signaling.posted, [.authorityChanged])
    }

    func testMainAppSessionDidChange_toNil_clearsTheAccountAndPostsAuthorityChanged() {
        let signaling = RecordingTenantSessionSignaling()
        state.accountExternalID = "acct"

        state.mainAppSessionDidChange(to: nil, signaling: signaling)

        XCTAssertNil(state.accountExternalID)
        XCTAssertEqual(signaling.posted, [.authorityChanged])
    }

    func testSignOutEpoch_defaultsToZero_andIncrements() {
        XCTAssertEqual(state.signOutEpoch, 0)

        state.incrementSignOutEpoch()
        state.incrementSignOutEpoch()

        XCTAssertEqual(state.signOutEpoch, 2)
        XCTAssertEqual(userDefaults.integer(forKey: "com.duckduckgo.subscription.signOutEpoch"), 2)
    }

    func testAdoptedEpochIsPerTenant() {
        XCTAssertEqual(state.adoptedEpoch(.vpn), 0)

        state.setAdoptedEpoch(3, for: .vpn)

        XCTAssertEqual(state.adoptedEpoch(.vpn), 3)
        XCTAssertEqual(state.adoptedEpoch(.pir), 0)
        XCTAssertEqual(userDefaults.integer(forKey: "com.duckduckgo.subscription.vpn.adoptedEpoch"), 3)
    }

    func testMainAppSessionDidChange_toNil_incrementsSignOutEpochBeforePosting() {
        var epochWhenPosted: Int?
        let signaling = RecordingTenantSessionSignaling()
        signaling.onPost = { [state] _ in epochWhenPosted = state?.signOutEpoch }

        state.mainAppSessionDidChange(to: nil, signaling: signaling)

        XCTAssertEqual(state.signOutEpoch, 1)
        XCTAssertEqual(epochWhenPosted, 1)
    }

    func testMainAppSessionDidChange_toContainer_keepsSignOutEpoch() {
        state.mainAppSessionDidChange(to: OAuthTokensFactory.makeTokenContainer(externalID: "acct"), signaling: RecordingTenantSessionSignaling())

        XCTAssertEqual(state.signOutEpoch, 0)
    }

    func testTenantFields() {
        XCTAssertEqual(SubscriptionTenant.vpn.ownedField.rawValue, "subscription.v2.tokens.vpn")
        XCTAssertEqual(SubscriptionTenant.vpn.inboxField.rawValue, "subscription.v2.tokens.vpn.inbox")
        XCTAssertEqual(SubscriptionTenant.pir.ownedField.rawValue, "subscription.v2.tokens.pir")
        XCTAssertEqual(SubscriptionTenant.pir.inboxField.rawValue, "subscription.v2.tokens.pir.inbox")
    }
}
