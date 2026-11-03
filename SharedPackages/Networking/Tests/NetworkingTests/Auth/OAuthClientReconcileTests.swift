//
//  OAuthClientReconcileTests.swift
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

final class OAuthClientReconcileTests: XCTestCase {

    private var storage: ReconcilingTokenStorage!
    private var refresher: GatedTokenRefresher!
    private var client: DefaultOAuthClient!

    override func setUp() async throws {
        storage = ReconcilingTokenStorage()
        refresher = GatedTokenRefresher(refreshed: OAuthTokensFactory.makeTokenContainer(refreshToken: "refreshed"))
        client = DefaultOAuthClient(tokensStorage: storage,
                                    authService: MockOAuthService(),
                                    refreshEventMapping: nil,
                                    tokenRefresher: refresher)
    }

    override func tearDown() async throws {
        client = nil
        refresher = nil
        storage = nil
    }

    func testLocal_reconcilesBeforeReading() async throws {
        storage.container = OAuthTokensFactory.makeValidTokenContainer()

        _ = try await client.getTokens(policy: .local)

        XCTAssertEqual(storage.log, [.reconcile, .get])
    }

    func testLocalValid_reconcilesBeforeReading() async throws {
        storage.container = OAuthTokensFactory.makeValidTokenContainer()

        _ = try await client.getTokens(policy: .localValid)

        XCTAssertEqual(storage.log, [.reconcile, .get])
    }

    func testCreateIfNeeded_reconcilesBeforeFirstRead() async throws {
        storage.container = OAuthTokensFactory.makeValidTokenContainer()

        _ = try await client.getTokens(policy: .createIfNeeded)

        XCTAssertEqual(storage.log.first, .reconcile)
        XCTAssertEqual(storage.log.prefix(2), [.reconcile, .get])
    }

    func testAdopt_reconcilesBeforeSaving() async throws {
        try await client.adopt(tokenContainer: OAuthTokensFactory.makeValidTokenContainer())

        XCTAssertEqual(storage.log, [.reconcile, .save])
    }

    func testReconcileError_propagates_withoutReading() async {
        storage.reconcileError = ReconcileTestError.keychain

        do {
            _ = try await client.getTokens(policy: .local)
            XCTFail("Expected the reconcile error")
        } catch {
            XCTAssertEqual(error as? ReconcileTestError, .keychain)
        }
        XCTAssertEqual(storage.log, [.reconcile])
    }

    func testLocal_whileRefreshInFlight_reconcilesAfterRefreshCompletes() async throws {
        storage.container = OAuthTokensFactory.makeTokenContainer(refreshToken: "current")

        let refresh = Task { try await client.getTokens(policy: .localForceRefresh) }
        await refresher.waitUntilRefreshStarted()
        XCTAssertEqual(storage.log, [.reconcile, .get])

        let read = Task { try await client.getTokens(policy: .local) }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(storage.log, [.reconcile, .get], "No reconcile while the refresh is in flight")

        refresher.openGate()
        _ = try await refresh.value
        let readContainer = try await read.value

        XCTAssertEqual(storage.log, [.reconcile, .get, .save, .reconcile, .get])
        XCTAssertEqual(readContainer.refreshToken, "refreshed")
    }

    func testLocalForceRefresh_joinsRefreshInFlight_withoutReconciling() async throws {
        storage.container = OAuthTokensFactory.makeTokenContainer(refreshToken: "current")

        let first = Task { try await client.getTokens(policy: .localForceRefresh) }
        await refresher.waitUntilRefreshStarted()
        let second = Task { try await client.getTokens(policy: .localForceRefresh) }
        try await Task.sleep(nanoseconds: 50_000_000)

        refresher.openGate()
        let results = try await [first.value, second.value]

        XCTAssertEqual(results.map(\.refreshToken), ["refreshed", "refreshed"])
        XCTAssertEqual(refresher.refreshCount, 1)
        XCTAssertEqual(storage.log, [.reconcile, .get, .save])
    }
}

private enum ReconcileTestError: Error, Equatable {
    case keychain
}

/// Token storage that conforms to `TokenStorageReconciling` and logs every call.
private final class ReconcilingTokenStorage: TokenStorageReconciling {

    enum Call: Equatable {
        case reconcile, get, save
    }

    var container: TokenContainer?
    var reconcileError: Error?
    private(set) var log: [Call] = []

    func reconcile() throws {
        log.append(.reconcile)
        if let reconcileError {
            throw reconcileError
        }
    }

    func getTokenContainer() throws -> TokenContainer? {
        log.append(.get)
        return container
    }

    func saveTokenContainer(_ tokenContainer: TokenContainer?) throws {
        log.append(.save)
        container = tokenContainer
    }
}

/// A token refresher whose refresh suspends until `openGate()` is called.
private final class GatedTokenRefresher: TokenRefreshing, @unchecked Sendable {

    private let refreshed: TokenContainer
    private let gate: AsyncStream<Void>
    private let gateContinuation: AsyncStream<Void>.Continuation
    private let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private(set) var refreshCount = 0

    init(refreshed: TokenContainer) {
        self.refreshed = refreshed
        (gate, gateContinuation) = AsyncStream<Void>.makeStream()
        (started, startedContinuation) = AsyncStream<Void>.makeStream()
    }

    func waitUntilRefreshStarted() async {
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
    }

    func openGate() {
        gateContinuation.finish()
    }

    func decode(accessToken: String, refreshToken: String, refreshID: String?) async throws -> TokenContainer {
        refreshed
    }

    func refresh(_ tokenContainer: TokenContainer, refreshID: String?) async throws -> TokenContainer {
        refreshCount += 1
        startedContinuation.yield()
        for await _ in gate {}
        return refreshed
    }

    func fork(_ tokenContainer: TokenContainer, count: Int, refreshID: String?) async throws(TokenForkError) -> [TokenContainer] {
        [refreshed]
    }
}
