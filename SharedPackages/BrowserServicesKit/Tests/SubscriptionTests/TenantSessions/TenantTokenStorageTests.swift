//
//  TenantTokenStorageTests.swift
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
@testable import Subscription

final class TenantTokenStorageTests: XCTestCase {

    private let cutoff = Date(timeIntervalSince1970: 1_000_000)

    private var userDefaults: UserDefaults!
    private var state: TenantSessionState!
    private var owned: RecordingTokenStorage!
    private var inbox: RecordingTokenStorage!
    private var shared: RecordingTokenStorage!
    private var events: [TenantSessionEvent]!
    private var signaling: RecordingTenantSessionSignaling!
    private var storage: TenantTokenStorage!

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: UUID().uuidString)
        state = TenantSessionState(userDefaults: userDefaults)
        owned = RecordingTokenStorage()
        inbox = RecordingTokenStorage()
        shared = RecordingTokenStorage()
        events = []
        signaling = RecordingTenantSessionSignaling()
        let eventMapping = EventMapping<TenantSessionEvent> { [weak self] event, _, _, _ in
            self?.events.append(event)
        }
        storage = TenantTokenStorage(tenant: .vpn, owned: owned, inbox: inbox, shared: shared, state: state, eventMapping: eventMapping, signaling: signaling)
    }

    override func tearDown() {
        storage = nil
        owned = nil
        inbox = nil
        shared = nil
        state = nil
        userDefaults = nil
        events = nil
        signaling = nil
        super.tearDown()
    }

    // MARK: - Shared mode

    func testSharedMode_readsAndWritesShared_only() throws {
        let container = makeContainer(refreshToken: "shared")
        shared.stored = container

        try storage.reconcile()
        XCTAssertEqual(try storage.getTokenContainer(), container)

        let newContainer = makeContainer(refreshToken: "new")
        try storage.saveTokenContainer(newContainer)
        try storage.saveTokenContainer(nil)

        XCTAssertEqual(shared.saves, [newContainer, nil])
        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertTrue(inbox.saves.isEmpty)
        XCTAssertTrue(events.isEmpty)
    }

    func testSharedMode_deletesOwnedItem_andFiresRevertedToShared() throws {
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer
        owned.stored = makeContainer(refreshToken: "owned")
        inbox.stored = makeContainer(refreshToken: "inbox")
        state.setNeedsSession(true, for: .vpn)
        state.setHasAdopted(true, for: .vpn)

        try storage.reconcile()

        XCTAssertEqual(owned.saves, [nil])
        XCTAssertEqual(inbox.saves, [nil])
        XCTAssertFalse(state.needsSession(.vpn))
        XCTAssertFalse(state.hasAdopted(.vpn))
        XCTAssertEqual(events, [.needsSessionCleared, .revertedToShared])
        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)

        try storage.reconcile()
        XCTAssertEqual(owned.saves, [nil])
        XCTAssertEqual(inbox.saves, [nil])
        XCTAssertEqual(events, [.needsSessionCleared, .revertedToShared])
    }

    func testSharedMode_ownedReadError_stillReturnsShared() throws {
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer
        owned.readError = TestError.keychain

        try storage.reconcile()
        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)
        let newContainer = makeContainer(refreshToken: "new")
        try storage.saveTokenContainer(newContainer)

        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertEqual(shared.saves, [newContainer])
        XCTAssertTrue(events.isEmpty)
    }

    func testSharedMode_ownedDeleteError_stillReturnsShared() throws {
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer
        owned.stored = makeContainer(refreshToken: "owned")
        owned.saveError = TestError.keychain

        try storage.reconcile()
        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)
        XCTAssertTrue(events.isEmpty)
    }

    func testSharedMode_withoutReconcile_leavesOwnedItem() throws {
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer
        owned.stored = makeContainer(refreshToken: "owned")

        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)

        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - Owned mode, inbox

    func testOwnedMode_movesInboxToOwned_clearsNeedsSession() throws {
        state.mode = .owned
        state.setNeedsSession(true, for: .vpn)
        let container = makeContainer(refreshToken: "inbox")
        inbox.stored = container

        try storage.reconcile()

        XCTAssertEqual(owned.saves, [container])
        XCTAssertEqual(inbox.saves, [nil])
        XCTAssertNil(inbox.stored)
        XCTAssertFalse(state.needsSession(.vpn))
        XCTAssertTrue(state.hasAdopted(.vpn))
        XCTAssertEqual(events, [.needsSessionCleared, .adoptedFromInbox])
        XCTAssertEqual(try storage.getTokenContainer(), container)
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testOwnedMode_readWithoutReconcile_doesNotAdoptInbox() throws {
        state.mode = .owned
        inbox.stored = makeContainer(refreshToken: "inbox")
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer

        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)

        XCTAssertTrue(inbox.saves.isEmpty)
        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertFalse(state.needsSession(.vpn))
        XCTAssertTrue(events.isEmpty)
    }

    func testOwnedMode_inboxReplacedDuringAdoption_keepsNewInbox() throws {
        state.mode = .owned
        let first = makeContainer(refreshToken: "A")
        let second = makeContainer(refreshToken: "B")
        inbox.queuedReads = [first, second]
        inbox.stored = second

        try storage.reconcile()

        XCTAssertEqual(try storage.getTokenContainer(), first)
        XCTAssertEqual(owned.saves, [first])
        XCTAssertTrue(inbox.saves.isEmpty)
        XCTAssertEqual(inbox.stored, second)
        XCTAssertEqual(events, [.adoptedFromInbox])
    }

    func testOwnedMode_staleInbox_isDeleted_notAdopted() throws {
        state.mode = .owned
        userDefaults.set(cutoff, forKey: "com.duckduckgo.subscription.signOutCutoff")
        inbox.stored = makeContainer(refreshToken: "stale", issuedAt: cutoff.addingTimeInterval(-1))
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer

        try storage.reconcile()

        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)
        XCTAssertEqual(inbox.saves, [nil])
        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertFalse(state.hasAdopted(.vpn))
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet])
    }

    // MARK: - Owned mode, owned container

    func testOwnedMode_ownedForAnotherAccount_isDropped_setsNeedsSession() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        state.accountExternalID = "acct"
        owned.stored = makeContainer(refreshToken: "owned", externalID: "other")
        shared.stored = makeContainer(refreshToken: "shared", externalID: "acct")

        try storage.reconcile()

        XCTAssertNil(try storage.getTokenContainer())
        XCTAssertEqual(owned.saves, [nil])
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet, .droppedForAnotherAccount])
        XCTAssertEqual(signaling.posted, [.tenantNeedsSession])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testOwnedMode_ownedPredatesSignOut_isDropped() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        userDefaults.set(cutoff, forKey: "com.duckduckgo.subscription.signOutCutoff")
        owned.stored = makeContainer(refreshToken: "owned", issuedAt: cutoff)
        shared.stored = makeContainer(refreshToken: "shared")

        try storage.reconcile()

        XCTAssertNil(try storage.getTokenContainer())
        XCTAssertEqual(owned.saves, [nil])
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet, .droppedForSignOut])
        XCTAssertEqual(signaling.posted, [.tenantNeedsSession])
    }

    func testOwnedMode_ownedIssuedBeforePublishedCutoff_isDropped() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        state.publishSignOutCutoff(cutoff)
        owned.stored = makeContainer(refreshToken: "owned", issuedAt: cutoff.addingTimeInterval(-1))
        shared.stored = makeContainer(refreshToken: "shared")

        try storage.reconcile()

        XCTAssertNil(try storage.getTokenContainer())
        XCTAssertEqual(owned.saves, [nil])
        XCTAssertEqual(events, [.needsSessionSet, .droppedForSignOut])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    // MARK: - Owned mode, sign-out epoch

    func testOwnedSession_adoptedBeforeSignOutEpoch_isDropped() throws {
        state.mode = .owned
        let container = makeContainer(refreshToken: "inbox")
        inbox.stored = container
        try storage.reconcile()
        XCTAssertEqual(state.adoptedEpoch(.vpn), 0)

        state.incrementSignOutEpoch()
        try storage.reconcile()

        XCTAssertNil(try storage.getTokenContainer())
        XCTAssertEqual(owned.saves, [container, nil])
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.adoptedFromInbox, .needsSessionSet, .droppedForSignOut])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testOwnedSession_refreshedAfterCutoff_butOlderEpoch_isDropped() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        state.setAdoptedEpoch(0, for: .vpn)
        state.publishSignOutCutoff(cutoff)
        state.incrementSignOutEpoch()
        owned.stored = makeContainer(refreshToken: "owned", issuedAt: cutoff.addingTimeInterval(60))
        shared.stored = makeContainer(refreshToken: "shared")
        XCTAssertNil(state.accountExternalID)
        XCTAssertNil(state.isStale(owned.stored!), "The cut-off alone keeps this session")

        try storage.reconcile()

        XCTAssertNil(try storage.getTokenContainer())
        XCTAssertEqual(owned.saves, [nil])
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet, .droppedForSignOut])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testOwnedSession_adoptedInCurrentEpoch_isKept() throws {
        state.mode = .owned
        state.incrementSignOutEpoch()
        state.incrementSignOutEpoch()
        let container = makeContainer(refreshToken: "inbox")
        inbox.stored = container

        try storage.reconcile()
        try storage.reconcile()

        XCTAssertEqual(state.adoptedEpoch(.vpn), 2)
        XCTAssertEqual(try storage.getTokenContainer(), container)
        XCTAssertEqual(owned.saves, [container])
    }

    func testOwnedMode_nonNilSave_whileServingNone_recordsCurrentEpoch() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        state.incrementSignOutEpoch()
        try storage.reconcile()

        let adopted = makeContainer(refreshToken: "adopted")
        try storage.saveTokenContainer(adopted)
        try storage.reconcile()

        XCTAssertEqual(state.adoptedEpoch(.vpn), 1)
        XCTAssertEqual(try storage.getTokenContainer(), adopted)
    }

    func testOwnedMode_beforeFirstReconcile_ownedFromOlderEpoch_servesNil_withoutDeleting() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        state.incrementSignOutEpoch()
        owned.stored = makeContainer(refreshToken: "owned")
        shared.stored = makeContainer(refreshToken: "shared")

        XCTAssertNil(try storage.getTokenContainer())

        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertTrue(events.isEmpty)
    }

    func testOwnedMode_saveNil_deletesOwnedOnly_neverShared() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        owned.stored = makeContainer(refreshToken: "owned")
        shared.stored = makeContainer(refreshToken: "shared")
        try storage.reconcile()

        let refreshed = makeContainer(refreshToken: "refreshed")
        try storage.saveTokenContainer(refreshed)
        try storage.saveTokenContainer(nil)

        XCTAssertEqual(owned.saves, [refreshed, nil])
        XCTAssertTrue(shared.saves.isEmpty)
        XCTAssertNotNil(shared.stored)
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet])
        XCTAssertEqual(signaling.posted, [.tenantNeedsSession])
        XCTAssertNil(try storage.getTokenContainer(), "Serves no session, not the shared fallback")
    }

    func testOwnedMode_noOwned_fallsBackToShared_saveNilIgnored() throws {
        state.mode = .owned
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer

        try storage.reconcile()
        try storage.reconcile()
        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet])

        let refreshed = makeContainer(refreshToken: "refreshed")
        try storage.saveTokenContainer(refreshed)
        try storage.saveTokenContainer(nil)

        XCTAssertEqual(shared.saves, [refreshed])
        XCTAssertEqual(try storage.getTokenContainer(), refreshed)
        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet])
        XCTAssertEqual(signaling.posted, [.tenantNeedsSession])
    }

    func testOwnedMode_repeatedReconcile_withoutTransition_postsSignalOnce() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        shared.stored = makeContainer(refreshToken: "shared")

        try storage.reconcile()
        try storage.reconcile()

        XCTAssertEqual(signaling.posted, [.tenantNeedsSession])
    }

    func testOwnedMode_adoptingInbox_postsNoSignal() throws {
        state.mode = .owned
        inbox.stored = makeContainer(refreshToken: "inbox")

        try storage.reconcile()

        XCTAssertTrue(signaling.posted.isEmpty)
    }

    func testOwnedMode_afterFirstAdoption_missingOwned_servesNil() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        shared.stored = makeContainer(refreshToken: "shared")

        try storage.reconcile()

        XCTAssertNil(try storage.getTokenContainer())
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testOwnedMode_nonNilSave_whileServingNone_writesOwned() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        shared.stored = makeContainer(refreshToken: "shared")
        try storage.reconcile()

        let adopted = makeContainer(refreshToken: "adopted")
        try storage.saveTokenContainer(adopted)

        XCTAssertEqual(owned.saves, [adopted])
        XCTAssertTrue(shared.saves.isEmpty)
        XCTAssertFalse(state.needsSession(.vpn))
        XCTAssertTrue(state.hasAdopted(.vpn))
        XCTAssertEqual(events, [.needsSessionSet, .needsSessionCleared])
        XCTAssertEqual(try storage.getTokenContainer(), adopted)
    }

    func testOwnedMode_beforeFirstReconcile_staleOwned_servesNil_withoutDeleting() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        userDefaults.set(cutoff, forKey: "com.duckduckgo.subscription.signOutCutoff")
        owned.stored = makeContainer(refreshToken: "owned", issuedAt: cutoff)
        shared.stored = makeContainer(refreshToken: "shared")

        XCTAssertNil(try storage.getTokenContainer())

        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertFalse(state.needsSession(.vpn))
        XCTAssertTrue(events.isEmpty)
    }

    func testOwnedMode_neverWritesInbox() throws {
        state.mode = .owned
        inbox.stored = makeContainer(refreshToken: "inbox")

        try storage.reconcile()
        _ = try storage.getTokenContainer()
        try storage.saveTokenContainer(makeContainer(refreshToken: "refreshed"))
        try storage.saveTokenContainer(nil)
        try storage.reconcile()

        XCTAssertFalse(inbox.saves.isEmpty)
        XCTAssertTrue(inbox.saves.allSatisfy { $0 == nil })
    }

    func testOwnedMode_ownedReadError_propagates_noDeletes() {
        state.mode = .owned
        owned.readError = TestError.keychain
        shared.stored = makeContainer(refreshToken: "shared")

        XCTAssertThrowsError(try storage.reconcile()) { error in
            XCTAssertEqual(error as? TestError, .keychain)
        }
        XCTAssertThrowsError(try storage.getTokenContainer()) { error in
            XCTAssertEqual(error as? TestError, .keychain)
        }
        XCTAssertThrowsError(try storage.saveTokenContainer(nil)) { error in
            XCTAssertEqual(error as? TestError, .keychain)
        }

        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertTrue(inbox.saves.isEmpty)
        XCTAssertTrue(shared.saves.isEmpty)
        XCTAssertFalse(state.needsSession(.vpn))
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - Save routing

    func testOwnedMode_fallbackRefresh_savedToShared_whenInboxArrivesMidRefresh() throws {
        state.mode = .owned
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer
        try storage.reconcile()
        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)

        let inboxContainer = makeContainer(refreshToken: "inbox")
        inbox.stored = inboxContainer
        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer, "A read does not adopt the inbox")

        let refreshed = makeContainer(refreshToken: "refreshed")
        try storage.saveTokenContainer(refreshed)

        XCTAssertEqual(shared.saves, [refreshed])
        XCTAssertTrue(owned.saves.isEmpty)

        try storage.reconcile()

        XCTAssertEqual(owned.saves, [inboxContainer])
        XCTAssertEqual(shared.stored, refreshed)
        XCTAssertEqual(try storage.getTokenContainer(), inboxContainer)
    }

    func testModeFlipToShared_betweenReadAndSave_savesToOwned() throws {
        state.mode = .owned
        state.setHasAdopted(true, for: .vpn)
        let ownedContainer = makeContainer(refreshToken: "owned")
        owned.stored = ownedContainer
        try storage.reconcile()
        XCTAssertEqual(try storage.getTokenContainer(), ownedContainer)

        state.mode = .shared
        let refreshed = makeContainer(refreshToken: "refreshed")
        try storage.saveTokenContainer(refreshed)
        try storage.saveTokenContainer(nil)

        XCTAssertEqual(owned.saves, [refreshed, nil])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testModeFlipToOwned_betweenReadAndSave_savesToShared() throws {
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer
        try storage.reconcile()
        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)

        state.mode = .owned
        let refreshed = makeContainer(refreshToken: "refreshed")
        try storage.saveTokenContainer(refreshed)

        XCTAssertEqual(shared.saves, [refreshed])
        XCTAssertTrue(owned.saves.isEmpty)
    }

    // MARK: - Concurrent reads

    func testOffActorRead_duringReconcileAdoption_doesNotOverrideAdoptedSource() throws {
        state.mode = .owned
        shared.stored = makeContainer(refreshToken: "shared")
        let inboxContainer = makeContainer(refreshToken: "inbox")
        inbox.stored = inboxContainer
        let readStarted = DispatchSemaphore(value: 0)
        let reconcileDone = DispatchSemaphore(value: 0)
        owned.queuedReads = [nil]
        owned.onNextRead = {
            readStarted.signal()
            reconcileDone.wait()
        }
        let readFinished = expectation(description: "off-actor read finished")
        DispatchQueue.global().async { [storage] in
            _ = try? storage?.getTokenContainer()
            readFinished.fulfill()
        }
        readStarted.wait()

        try storage.reconcile()
        reconcileDone.signal()
        wait(for: [readFinished], timeout: 5)

        XCTAssertEqual(try storage.getTokenContainer(), inboxContainer)
        let refreshed = makeContainer(refreshToken: "refreshed")
        try storage.saveTokenContainer(refreshed)
        XCTAssertEqual(owned.saves, [inboxContainer, refreshed])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testConcurrentReads_duringReconcile_savesAfterReconcileLandInOwned() throws {
        for iteration in 0..<200 {
            let userDefaults = UserDefaults(suiteName: UUID().uuidString)!
            let state = TenantSessionState(userDefaults: userDefaults)
            state.mode = .owned
            let owned = LockedTokenStorage()
            let inbox = LockedTokenStorage()
            let shared = LockedTokenStorage()
            shared.stored = makeContainer(refreshToken: "shared")
            let inboxContainer = makeContainer(refreshToken: "inbox-\(iteration)")
            inbox.stored = inboxContainer
            let storage = TenantTokenStorage(tenant: .vpn, owned: owned, inbox: inbox, shared: shared, state: state, eventMapping: nil)

            let group = DispatchGroup()
            for _ in 0..<4 {
                DispatchQueue.global().async(group: group) {
                    for _ in 0..<5 {
                        _ = try? storage.getTokenContainer()
                    }
                }
            }
            try storage.reconcile()
            group.wait()

            let refreshed = makeContainer(refreshToken: "refreshed-\(iteration)")
            try storage.saveTokenContainer(refreshed)
            XCTAssertEqual(owned.stored, refreshed, "Iteration \(iteration)")
            XCTAssertNotEqual(shared.stored, refreshed, "Iteration \(iteration)")
        }
    }

    // MARK: - Helpers

    private func makeContainer(refreshToken: String, externalID: String = "test-subject", issuedAt: Date = Date()) -> TokenContainer {
        OAuthTokensFactory.makeTokenContainer(refreshToken: refreshToken, externalID: externalID, refreshTokenIssuedAt: issuedAt)
    }
}

final class TenantTokenStorageOAuthClientTests: XCTestCase {

    func testFallbackRefresh_withInboxFilledMidRefresh_savesToShared_thenAdoptsInbox() async throws {
        let userDefaults = UserDefaults(suiteName: UUID().uuidString)!
        let state = TenantSessionState(userDefaults: userDefaults)
        state.mode = .owned
        let owned = RecordingTokenStorage()
        let inbox = RecordingTokenStorage()
        let shared = RecordingTokenStorage()
        shared.stored = OAuthTokensFactory.makeTokenContainer(refreshToken: "shared")
        let storage = TenantTokenStorage(tenant: .vpn, owned: owned, inbox: inbox, shared: shared, state: state, eventMapping: nil)
        let refreshed = OAuthTokensFactory.makeTokenContainer(refreshToken: "refreshed")
        let refresher = GatedTokenRefresher(refreshed: refreshed)
        let client = DefaultOAuthClient(tokensStorage: storage,
                                        authService: MockOAuthService(),
                                        refreshEventMapping: nil,
                                        tokenRefresher: refresher)

        let refresh = Task { try await client.getTokens(policy: .localForceRefresh) }
        await refresher.waitUntilRefreshStarted()

        let inboxContainer = OAuthTokensFactory.makeTokenContainer(refreshToken: "inbox")
        inbox.stored = inboxContainer
        let read = Task { try await client.getTokens(policy: .local) }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(owned.saves.isEmpty, "The inbox is not adopted while the refresh is in flight")
        XCTAssertTrue(inbox.saves.isEmpty)

        refresher.openGate()
        let refreshResult = try await refresh.value
        let readResult = try await read.value

        XCTAssertEqual(refreshResult, refreshed)
        XCTAssertEqual(readResult, inboxContainer)
        XCTAssertEqual(shared.saves, [refreshed])
        XCTAssertEqual(owned.saves, [inboxContainer])
        XCTAssertEqual(inbox.saves, [nil])
    }
}

private enum TestError: Error, Equatable {
    case keychain
}

/// Token storage that records every save and can return queued reads or throw.
private final class RecordingTokenStorage: AuthTokenStoring {

    /// The container returned once `queuedReads` is empty.
    var stored: TokenContainer?
    /// Containers returned by the next reads, in order, before falling back to `stored`.
    var queuedReads: [TokenContainer?] = []
    /// When set, every read throws it.
    var readError: Error?
    /// When set, every save throws it after recording the attempt.
    var saveError: Error?
    /// Every container passed to `saveTokenContainer(_:)`, in order.
    private(set) var saves: [TokenContainer?] = []
    /// Called once, at the start of the next read.
    var onNextRead: (() -> Void)?

    func getTokenContainer() throws -> TokenContainer? {
        if let onNextRead {
            self.onNextRead = nil
            onNextRead()
        }
        if let readError {
            throw readError
        }
        if !queuedReads.isEmpty {
            return queuedReads.removeFirst()
        }
        return stored
    }

    func saveTokenContainer(_ tokenContainer: TokenContainer?) throws {
        saves.append(tokenContainer)
        if let saveError {
            throw saveError
        }
        stored = tokenContainer
    }
}

/// Token storage that can be read and written from several threads.
private final class LockedTokenStorage: AuthTokenStoring, @unchecked Sendable {

    private let lock = NSLock()
    private var container: TokenContainer?

    var stored: TokenContainer? {
        get { lock.withLock { container } }
        set { lock.withLock { container = newValue } }
    }

    func getTokenContainer() throws -> TokenContainer? {
        stored
    }

    func saveTokenContainer(_ tokenContainer: TokenContainer?) throws {
        stored = tokenContainer
    }
}

/// A token refresher whose refresh suspends until `openGate()` is called.
private final class GatedTokenRefresher: TokenRefreshing, @unchecked Sendable {

    private let refreshed: TokenContainer
    private let gate: AsyncStream<Void>
    private let gateContinuation: AsyncStream<Void>.Continuation
    private let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation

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
        startedContinuation.yield()
        for await _ in gate {}
        return refreshed
    }

    func fork(_ tokenContainer: TokenContainer, count: Int, refreshID: String?) async throws(TokenForkError) -> [TokenContainer] {
        [refreshed]
    }
}
