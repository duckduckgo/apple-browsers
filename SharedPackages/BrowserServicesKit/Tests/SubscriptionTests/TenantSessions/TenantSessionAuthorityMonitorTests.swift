//
//  TenantSessionAuthorityMonitorTests.swift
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

final class TenantSessionAuthorityMonitorTests: XCTestCase {

    private var userDefaults: UserDefaults!
    private var state: TenantSessionState!
    private var signaling: RecordingTenantSessionSignaling!
    private var reader: TokenReaderStub!
    private var sessionMissing: SessionMissingRecorder!
    private var monitor: TenantSessionAuthorityMonitor!

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: UUID().uuidString)
        state = TenantSessionState(userDefaults: userDefaults)
        signaling = RecordingTenantSessionSignaling()
        reader = TokenReaderStub()
        sessionMissing = SessionMissingRecorder()
        let reader = reader!
        let sessionMissing = sessionMissing!
        monitor = TenantSessionAuthorityMonitor(state: state,
                                                signaling: signaling,
                                                getTokenContainer: { try await reader.read(policy: $0) },
                                                onSessionMissing: { await sessionMissing.record() })
    }

    override func tearDown() {
        monitor = nil
        sessionMissing = nil
        reader = nil
        signaling = nil
        state = nil
        userDefaults = nil
        super.tearDown()
    }

    func testObservesAuthorityChanged_only() {
        XCTAssertEqual(signaling.observed, [.authorityChanged])
    }

    func testSharedMode_doesNotReadTheTokenContainer() async {
        state.mode = .shared
        await reader.setError(SubscriptionManagerError.noTokenAvailable)

        await monitor.checkSession()

        let policies = await reader.policies
        let missingCount = await sessionMissing.count
        XCTAssertEqual(policies, [])
        XCTAssertEqual(missingCount, 0)
    }

    func testOwnedMode_readsTheLocalTokenContainer() async {
        state.mode = .owned

        await monitor.checkSession()

        let policies = await reader.policies
        let missingCount = await sessionMissing.count
        XCTAssertEqual(policies, [.local])
        XCTAssertEqual(missingCount, 0)
    }

    func testOwnedMode_noTokenAvailable_reportsSessionMissing() async {
        state.mode = .owned
        await reader.setError(SubscriptionManagerError.noTokenAvailable)

        await monitor.checkSession()

        let missingCount = await sessionMissing.count
        XCTAssertEqual(missingCount, 1)
    }

    func testOwnedMode_missingTokenContainer_reportsSessionMissing() async {
        state.mode = .owned
        await reader.setError(OAuthClientError.missingTokenContainer)

        await monitor.checkSession()

        let missingCount = await sessionMissing.count
        XCTAssertEqual(missingCount, 1)
    }

    func testMissingSession_markerSet_doesNotCallOnSessionMissing() async {
        state.mode = .owned
        state.accountExternalID = "acct"
        await reader.setError(SubscriptionManagerError.noTokenAvailable)

        await monitor.checkSession()

        let missingCount = await sessionMissing.count
        XCTAssertEqual(missingCount, 0)
    }

    func testMissingSession_markerNil_callsOnSessionMissing() async {
        state.mode = .owned
        state.accountExternalID = nil
        await reader.setError(SubscriptionManagerError.noTokenAvailable)

        await monitor.checkSession()

        let missingCount = await sessionMissing.count
        XCTAssertEqual(missingCount, 1)
    }

    func testOwnedMode_otherError_doesNotReportSessionMissing() async {
        state.mode = .owned
        await reader.setError(NSError(domain: "keychain", code: -25308))

        await monitor.checkSession()

        let missingCount = await sessionMissing.count
        XCTAssertEqual(missingCount, 0)
    }

    func testDeliveredSignal_checksTheSession() async {
        state.mode = .owned
        await reader.setError(SubscriptionManagerError.noTokenAvailable)
        let reported = expectation(description: "session missing reported")
        await sessionMissing.setOnRecord { reported.fulfill() }

        signaling.deliver(.authorityChanged)

        await fulfillment(of: [reported], timeout: 1)
    }

    func testCheckNow_ownedMode_readsTokenAndAppliesR18() async {
        state.mode = .owned
        state.accountExternalID = "acct"
        await reader.setError(SubscriptionManagerError.noTokenAvailable)

        await monitor.checkNow()
        let missingCountWhileSignedIn = await sessionMissing.count

        state.accountExternalID = nil
        await monitor.checkNow()

        let policies = await reader.policies
        let missingCount = await sessionMissing.count
        XCTAssertEqual(policies, [.local, .local])
        XCTAssertEqual(missingCountWhileSignedIn, 0)
        XCTAssertEqual(missingCount, 1)
    }

    func testCheckNow_sharedMode_doesNothing() async {
        state.mode = .shared
        await reader.setError(SubscriptionManagerError.noTokenAvailable)

        await monitor.checkNow()

        let policies = await reader.policies
        let missingCount = await sessionMissing.count
        XCTAssertEqual(policies, [])
        XCTAssertEqual(missingCount, 0)
    }

    func testDeallocatedMonitor_stopsObserving() {
        monitor = nil

        XCTAssertFalse(signaling.hasHandlers(for: .authorityChanged))
    }
}

private actor TokenReaderStub {
    private(set) var policies: [AuthTokensCachePolicy] = []
    private var error: Error?

    func setError(_ error: Error) {
        self.error = error
    }

    func read(policy: AuthTokensCachePolicy) throws -> TokenContainer {
        policies.append(policy)
        if let error { throw error }
        return OAuthTokensFactory.makeValidTokenContainer()
    }
}

private actor SessionMissingRecorder {
    private(set) var count = 0
    private var onRecord: (@Sendable () -> Void)?

    func setOnRecord(_ onRecord: @escaping @Sendable () -> Void) {
        self.onRecord = onRecord
    }

    func record() {
        count += 1
        onRecord?()
    }
}
