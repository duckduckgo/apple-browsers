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
    private var storage: TenantTokenStorage!

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: UUID().uuidString)
        state = TenantSessionState(userDefaults: userDefaults)
        owned = RecordingTokenStorage()
        inbox = RecordingTokenStorage()
        shared = RecordingTokenStorage()
        events = []
        let eventMapping = EventMapping<TenantSessionEvent> { [weak self] event, _, _, _ in
            self?.events.append(event)
        }
        storage = TenantTokenStorage(tenant: .vpn, owned: owned, inbox: inbox, shared: shared, state: state, eventMapping: eventMapping)
    }

    override func tearDown() {
        storage = nil
        owned = nil
        inbox = nil
        shared = nil
        state = nil
        userDefaults = nil
        events = nil
        super.tearDown()
    }

    // MARK: - Shared mode

    func testSharedMode_readsAndWritesShared_only() throws {
        let container = makeContainer(refreshToken: "shared")
        shared.stored = container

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

        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)

        XCTAssertEqual(owned.saves, [nil])
        XCTAssertEqual(events, [.revertedToShared])

        _ = try storage.getTokenContainer()
        XCTAssertEqual(owned.saves, [nil])
        XCTAssertEqual(events, [.revertedToShared])
    }

    func testSharedMode_ownedReadError_stillReturnsShared() throws {
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer
        owned.readError = TestError.keychain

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

        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - Owned mode, inbox

    func testOwnedMode_movesInboxToOwned_clearsNeedsSession() throws {
        state.mode = .owned
        state.setNeedsSession(true, for: .vpn)
        let container = makeContainer(refreshToken: "inbox")
        inbox.stored = container

        XCTAssertEqual(try storage.getTokenContainer(), container)

        XCTAssertEqual(owned.saves, [container])
        XCTAssertEqual(inbox.saves, [nil])
        XCTAssertNil(inbox.stored)
        XCTAssertFalse(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionCleared, .adoptedFromInbox])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testOwnedMode_inboxReplacedDuringAdoption_keepsNewInbox() throws {
        state.mode = .owned
        let first = makeContainer(refreshToken: "A")
        let second = makeContainer(refreshToken: "B")
        inbox.queuedReads = [first, second]
        inbox.stored = second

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

        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)

        XCTAssertEqual(inbox.saves, [nil])
        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertFalse(events.contains(.adoptedFromInbox))
    }

    // MARK: - Owned mode, owned container

    func testOwnedMode_ownedForAnotherAccount_isDropped_setsNeedsSession() throws {
        state.mode = .owned
        state.accountExternalID = "acct"
        owned.stored = makeContainer(refreshToken: "owned", externalID: "other")
        shared.stored = makeContainer(refreshToken: "shared", externalID: "acct")

        XCTAssertNil(try storage.getTokenContainer())

        XCTAssertEqual(owned.saves, [nil])
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet, .droppedForAnotherAccount])
        XCTAssertTrue(shared.saves.isEmpty)
    }

    func testOwnedMode_ownedPredatesSignOut_isDropped() throws {
        state.mode = .owned
        userDefaults.set(cutoff, forKey: "com.duckduckgo.subscription.signOutCutoff")
        owned.stored = makeContainer(refreshToken: "owned", issuedAt: cutoff)

        XCTAssertNil(try storage.getTokenContainer())

        XCTAssertEqual(owned.saves, [nil])
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet, .droppedForSignOut])
    }

    func testOwnedMode_saveNil_deletesOwnedOnly_neverShared() throws {
        state.mode = .owned
        owned.stored = makeContainer(refreshToken: "owned")
        shared.stored = makeContainer(refreshToken: "shared")

        let refreshed = makeContainer(refreshToken: "refreshed")
        try storage.saveTokenContainer(refreshed)
        try storage.saveTokenContainer(nil)

        XCTAssertEqual(owned.saves, [refreshed, nil])
        XCTAssertTrue(shared.saves.isEmpty)
        XCTAssertNotNil(shared.stored)
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet])
    }

    func testOwnedMode_noOwned_fallsBackToShared_saveNilIgnored() throws {
        state.mode = .owned
        let sharedContainer = makeContainer(refreshToken: "shared")
        shared.stored = sharedContainer

        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)
        XCTAssertEqual(try storage.getTokenContainer(), sharedContainer)
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet])

        let refreshed = makeContainer(refreshToken: "refreshed")
        try storage.saveTokenContainer(refreshed)
        try storage.saveTokenContainer(nil)

        XCTAssertEqual(shared.saves, [refreshed])
        XCTAssertEqual(shared.stored, refreshed)
        XCTAssertTrue(owned.saves.isEmpty)
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertEqual(events, [.needsSessionSet])
    }

    func testOwnedMode_neverWritesInbox() throws {
        state.mode = .owned
        let container = makeContainer(refreshToken: "inbox")
        inbox.stored = container

        _ = try storage.getTokenContainer()
        try storage.saveTokenContainer(makeContainer(refreshToken: "refreshed"))
        try storage.saveTokenContainer(nil)
        _ = try storage.getTokenContainer()

        XCTAssertFalse(inbox.saves.isEmpty)
        XCTAssertTrue(inbox.saves.allSatisfy { $0 == nil })
    }

    func testOwnedMode_ownedReadError_propagates_noDeletes() {
        state.mode = .owned
        owned.readError = TestError.keychain
        shared.stored = makeContainer(refreshToken: "shared")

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

    // MARK: - Helpers

    private func makeContainer(refreshToken: String, externalID: String = "test-subject", issuedAt: Date = Date()) -> TokenContainer {
        OAuthTokensFactory.makeTokenContainer(refreshToken: refreshToken, externalID: externalID, refreshTokenIssuedAt: issuedAt)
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

    func getTokenContainer() throws -> TokenContainer? {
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
