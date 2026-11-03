//
//  OAuthClientMintTests.swift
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
@_spi(Testing) @testable import Networking

final class OAuthClientMintTests: XCTestCase {

    private var storage: MockTokenStorage!
    private var refreshEventCapture: OAuthEventCapture!
    private var mintEventCapture: MintEventCapture!

    private let current = OAuthTokensFactory.makeTokenContainer(accessToken: "currentA", refreshToken: "currentR")
    private let minted = (0..<3).map { OAuthTokensFactory.makeTokenContainer(accessToken: "mintedA\($0)", refreshToken: "mintedR\($0)") }

    override func setUp() async throws {
        storage = MockTokenStorage()
        refreshEventCapture = OAuthEventCapture()
        mintEventCapture = MintEventCapture()
    }

    override func tearDown() async throws {
        storage = nil
        refreshEventCapture = nil
        mintEventCapture = nil
    }

    private func makeClient(tokenRefresher: any TokenRefreshing, tokensStorage: (any AuthTokenStoring)? = nil) -> DefaultOAuthClient {
        DefaultOAuthClient(tokensStorage: tokensStorage ?? storage,
                           authService: MockOAuthService(),
                           refreshEventMapping: refreshEventCapture.eventMapping,
                           tokenRefresher: tokenRefresher,
                           mintEventMapping: mintEventCapture.eventMapping)
    }

    func testMint_returnsCountPairs_andStoresOneMoreAsCurrent() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: minted) { }

        let result = try await makeClient(tokenRefresher: stub).mintSessions(count: 2)

        XCTAssertEqual(result, [minted[0], minted[1]])
        XCTAssertEqual(try storage.getTokenContainer(), minted[2])
        XCTAssertEqual(stub.forkCalls.map(\.refreshToken), ["currentR"])
        XCTAssertEqual(stub.forkCalls.map(\.count), [3])
        XCTAssertTrue(refreshEventCapture.capturedEvents.isEmpty)
    }

    func testMint_concurrentRefresh_awaitsMint_noSecondSpend() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: minted) { }
        let client = makeClient(tokenRefresher: stub)
        var refresh: Task<TokenContainer, Error>?
        stub.sideEffect = {
            refresh = Task { try await client.getTokens(policy: .localForceRefresh) }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        _ = try await client.mintSessions(count: 2)
        let refreshed = try await XCTUnwrap(refresh).value

        XCTAssertEqual(refreshed, minted[2])
        XCTAssertEqual(stub.forkCalls.count, 1)
        XCTAssertEqual(stub.refreshCount, 0)
    }

    func testMint_refreshInFlight_awaitsItThenForksTheRefreshedPair() async throws {
        try storage.saveTokenContainer(current)
        let refreshedPair = OAuthTokensFactory.makeTokenContainer(refreshToken: "refreshedR")
        let stub = SideEffectForkRefresher(minted: minted) { }
        stub.refreshed = refreshedPair
        let client = makeClient(tokenRefresher: stub)
        var mint: Task<[TokenContainer], Error>?
        stub.refreshSideEffect = {
            mint = Task { try await client.mintSessions(count: 2) }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        _ = try await client.getTokens(policy: .localForceRefresh)
        let result = try await XCTUnwrap(mint).value

        XCTAssertEqual(result, [minted[0], minted[1]])
        XCTAssertEqual(stub.forkCalls.map(\.refreshToken), ["refreshedR"])
        XCTAssertEqual(try storage.getTokenContainer(), minted[2])
    }

    func testMint_sessionChangedDuringFork_storesNothing_throwsSessionChanged() async throws {
        try storage.saveTokenContainer(current)
        let otherAccount = OAuthTokensFactory.makeTokenContainer(refreshToken: "otherR", externalID: "other")
        let stub = SideEffectForkRefresher(minted: minted) { }
        let client = makeClient(tokenRefresher: stub)
        stub.sideEffect = { try? await client.adopt(tokenContainer: otherAccount) }

        do {
            _ = try await client.mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? TokenBackupError, .sessionChanged)
        }
        XCTAssertEqual(try storage.getTokenContainer(), otherAccount)
    }

    func testMint_currentReplacedByAnotherWriterDuringFork_storesNothing_throwsSessionChanged() async throws {
        try storage.saveTokenContainer(current)
        let otherWriter = OAuthTokensFactory.makeTokenContainer(refreshToken: "otherWriterR")
        let storage = storage!
        let stub = SideEffectForkRefresher(minted: minted) { try? storage.saveTokenContainer(otherWriter) }

        do {
            _ = try await makeClient(tokenRefresher: stub).mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? TokenBackupError, .sessionChanged)
        }
        XCTAssertEqual(try storage.getTokenContainer(), otherWriter)
    }

    func testMint_incompleteFork_storesLastMinted_rethrows() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: [minted[0], minted[1]], failAfterMinted: URLError(.timedOut)) { }

        do {
            _ = try await makeClient(tokenRefresher: stub).mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? TokenForkError, .incomplete(minted: [minted[0], minted[1]], underlying: URLError(.timedOut)))
        }
        XCTAssertEqual(try storage.getTokenContainer(), minted[1])
    }

    func testMint_incompleteForkWithStoredPair_joiningRefreshSucceedsWithStoredPair() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: [minted[0]], failAfterMinted: URLError(.timedOut)) { }
        let client = makeClient(tokenRefresher: stub)
        var refresh: Task<TokenContainer, Error>?
        stub.sideEffect = {
            refresh = Task { try await client.getTokens(policy: .localForceRefresh) }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        do {
            _ = try await client.mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? TokenForkError, .incomplete(minted: [minted[0]], underlying: URLError(.timedOut)))
        }
        let refreshed = try await XCTUnwrap(refresh).value

        XCTAssertEqual(refreshed, minted[0])
        XCTAssertEqual(try storage.getTokenContainer(), minted[0])
        XCTAssertEqual(stub.refreshCount, 0)
    }

    func testMint_firstCallRejected_joiningRefreshThrowsInvalidTokenRequest() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: [], failAfterMinted: OAuthClientError.invalidTokenRequest(nil)) { }
        let client = makeClient(tokenRefresher: stub)
        var refresh: Task<TokenContainer, Error>?
        stub.sideEffect = {
            refresh = Task { try await client.getTokens(policy: .localForceRefresh) }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        _ = try? await client.mintSessions(count: 2)

        do {
            _ = try await XCTUnwrap(refresh).value
            XCTFail("Expected error")
        } catch {
            guard case OAuthClientError.invalidTokenRequest = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        XCTAssertEqual(try storage.getTokenContainer(), current)
        XCTAssertEqual(stub.refreshCount, 0)
    }

    func testMint_guardFails_joiningRefreshGetsStoredContainer() async throws {
        try storage.saveTokenContainer(current)
        let otherAccount = OAuthTokensFactory.makeTokenContainer(refreshToken: "otherR", externalID: "other")
        let stub = SideEffectForkRefresher(minted: minted) { }
        let client = makeClient(tokenRefresher: stub)
        var refresh: Task<TokenContainer, Error>?
        stub.sideEffect = {
            refresh = Task { try await client.getTokens(policy: .localForceRefresh) }
            try? await Task.sleep(nanoseconds: 50_000_000)
            try? await client.adopt(tokenContainer: otherAccount)
        }

        do {
            _ = try await client.mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? TokenBackupError, .sessionChanged)
        }
        let refreshed = try await XCTUnwrap(refresh).value

        XCTAssertEqual(refreshed, otherAccount)
        XCTAssertEqual(try storage.getTokenContainer(), otherAccount)
        XCTAssertEqual(stub.refreshCount, 0)
    }

    func testMint_guardFails_nothingStored_joiningRefreshThrowsMissingTokenContainer() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: minted) { }
        let client = makeClient(tokenRefresher: stub)
        let storage = storage!
        var refresh: Task<TokenContainer, Error>?
        stub.sideEffect = {
            refresh = Task { try await client.getTokens(policy: .localForceRefresh) }
            try? await Task.sleep(nanoseconds: 50_000_000)
            try? storage.saveTokenContainer(nil)
        }

        do {
            _ = try await client.mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? TokenBackupError, .sessionChanged)
        }
        do {
            _ = try await XCTUnwrap(refresh).value
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? OAuthClientError, .missingTokenContainer)
        }
        XCTAssertNil(try storage.getTokenContainer())
    }

    func testMint_forkReturnsWrongCount_storesLastPair_throwsInternalError() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: [minted[0], minted[1]]) { }

        do {
            _ = try await makeClient(tokenRefresher: stub).mintSessions(count: 3)
            XCTFail("Expected error")
        } catch {
            guard case OAuthClientError.internalError = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        XCTAssertEqual(try storage.getTokenContainer(), minted[1])
    }

    func testMint_incompleteForkAfterSessionChange_storesNothing_throwsSessionChanged() async throws {
        try storage.saveTokenContainer(current)
        let otherAccount = OAuthTokensFactory.makeTokenContainer(refreshToken: "otherR", externalID: "other")
        let stub = SideEffectForkRefresher(minted: [minted[0]], failAfterMinted: URLError(.timedOut)) { }
        let client = makeClient(tokenRefresher: stub)
        stub.sideEffect = { try? await client.adopt(tokenContainer: otherAccount) }

        do {
            _ = try await client.mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? TokenBackupError, .sessionChanged)
        }
        XCTAssertEqual(try storage.getTokenContainer(), otherAccount)
    }

    func testMint_firstCallFails_storesNothing_rethrowsUnderlying() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: [], failAfterMinted: URLError(.timedOut)) { }

        do {
            _ = try await makeClient(tokenRefresher: stub).mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
        XCTAssertEqual(try storage.getTokenContainer(), current)
    }

    func testMint_noCurrent_throwsMissingTokenContainer() async throws {
        let stub = SideEffectForkRefresher(minted: minted) { }

        do {
            _ = try await makeClient(tokenRefresher: stub).mintSessions(count: 2)
            XCTFail("Expected error")
        } catch {
            XCTAssertEqual(error as? OAuthClientError, .missingTokenContainer)
        }
        XCTAssertTrue(stub.forkCalls.isEmpty)
    }

    func testMint_countBelowOne_throwsWithoutForking() async throws {
        try storage.saveTokenContainer(current)
        let stub = SideEffectForkRefresher(minted: minted) { }

        do {
            _ = try await makeClient(tokenRefresher: stub).mintSessions(count: 0)
            XCTFail("Expected error")
        } catch {
            guard case OAuthClientError.internalError = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        XCTAssertTrue(stub.forkCalls.isEmpty)
        XCTAssertEqual(try storage.getTokenContainer(), current)
    }

    func testMint_firesMintedAndFailedEvents() async throws {
        try storage.saveTokenContainer(current)
        _ = try await makeClient(tokenRefresher: SideEffectForkRefresher(minted: minted) { }).mintSessions(count: 2)

        let failing = SideEffectForkRefresher(minted: [minted[0]], failAfterMinted: URLError(.timedOut)) { }
        _ = try? await makeClient(tokenRefresher: failing).mintSessions(count: 2)

        XCTAssertEqual(mintEventCapture.capturedEvents.count, 2)
        guard case .minted(let count, let duration) = mintEventCapture.capturedEvents.first else {
            return XCTFail("Expected a minted event first")
        }
        XCTAssertEqual(count, 2)
        XCTAssertGreaterThanOrEqual(duration, 0)
        guard case .failed(let mintedBeforeFailure, let requested, let error) = mintEventCapture.capturedEvents.last else {
            return XCTFail("Expected a failed event last")
        }
        XCTAssertEqual(mintedBeforeFailure, 1)
        XCTAssertEqual(requested, 2)
        XCTAssertEqual(error as? TokenForkError, .incomplete(minted: [minted[0]], underlying: URLError(.timedOut)))
        XCTAssertTrue(refreshEventCapture.capturedEvents.isEmpty)
    }

    func testMint_withReconcilingStorage_reconcilesBeforeReading() async throws {
        let reconcilingStorage = ReconcilingTokenStorage()
        reconcilingStorage.container = current
        let stub = SideEffectForkRefresher(minted: minted) { }

        _ = try await makeClient(tokenRefresher: stub, tokensStorage: reconcilingStorage).mintSessions(count: 2)

        XCTAssertEqual(reconcilingStorage.log, [.reconcile, .get, .get, .save])
        XCTAssertEqual(reconcilingStorage.container, minted[2])
    }
}

/// Records the mint events a client reports.
private final class MintEventCapture {
    private(set) var capturedEvents: [OAuthClientMintEvent] = []

    var eventMapping: EventMapping<OAuthClientMintEvent> {
        EventMapping { [weak self] event, _, _, _ in
            self?.capturedEvents.append(event)
        }
    }
}
