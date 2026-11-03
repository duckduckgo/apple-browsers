//
//  TenantSessionProvisionerTests.swift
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
import Combine
import Common
@_spi(Testing) @testable import Networking
@testable import Subscription

final class TenantSessionProvisionerTests: XCTestCase {

    private var userDefaults: UserDefaults!
    private var state: TenantSessionState!
    private var log: ProvisionerCallLog!
    private var minter: RecordingTenantSessionMinter!
    private var signaling: LoggingTenantSessionSignaling!
    private var inboxes: [SubscriptionTenant: LoggingTokenStorage]!
    private var owned: [SubscriptionTenant: LoggingTokenStorage]!
    private var mainApp: LoggingTokenStorage!
    private var events: [TenantSessionProvisionerEvent]!
    private var tenantsInUse: [SubscriptionTenant]!
    private var isEnabled: Bool!

    override func setUp() {
        super.setUp()
        userDefaults = UserDefaults(suiteName: UUID().uuidString)
        state = TenantSessionState(userDefaults: userDefaults)
        log = ProvisionerCallLog()
        minter = RecordingTenantSessionMinter()
        signaling = LoggingTenantSessionSignaling(log: log)
        inboxes = Dictionary(uniqueKeysWithValues: SubscriptionTenant.allCases.map { ($0, LoggingTokenStorage(name: "inbox.\($0.rawValue)", log: log)) })
        owned = Dictionary(uniqueKeysWithValues: SubscriptionTenant.allCases.map { ($0, LoggingTokenStorage(name: "owned.\($0.rawValue)", log: log)) })
        mainApp = LoggingTokenStorage(name: "mainApp", log: log)
        events = []
        tenantsInUse = []
        isEnabled = true
    }

    override func tearDown() {
        userDefaults = nil
        state = nil
        log = nil
        minter = nil
        signaling = nil
        inboxes = nil
        owned = nil
        mainApp = nil
        events = nil
        tenantsInUse = nil
        isEnabled = nil
        super.tearDown()
    }

    private func makeProvisioner() -> TenantSessionProvisioner {
        let tenantsInUse = self.tenantsInUse!
        let isEnabled = self.isEnabled!
        let inboxes = self.inboxes!
        let owned = self.owned!
        let eventMapping = EventMapping<TenantSessionProvisionerEvent> { [weak self] event, _, _, _ in
            self?.events.append(event)
        }
        return TenantSessionProvisioner(minter: minter,
                                        mainAppStorage: mainApp,
                                        state: state,
                                        signaling: signaling,
                                        tenantsInUse: { tenantsInUse },
                                        isEnabled: { isEnabled },
                                        inboxStorage: { inboxes[$0]! },
                                        ownedStorage: { owned[$0]! },
                                        eventMapping: eventMapping)
    }

    // MARK: - Tests

    func testDisabled_setsSharedMode_mintsNothing() async {
        isEnabled = false
        tenantsInUse = [.vpn]
        state.mode = .owned
        state.setNeedsSession(true, for: .vpn)

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(state.mode, .shared)
        XCTAssertEqual(minter.requestedCounts, [])
        XCTAssertEqual(inboxes[.vpn]?.saves.count, 0)
        XCTAssertEqual(signaling.posted, [.authorityChanged])
    }

    func testDisabled_alreadyShared_postsNothing() async {
        isEnabled = false

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(state.mode, .shared)
        XCTAssertEqual(signaling.posted, [])
    }

    func testEnabled_noTenantInUse_mintsNothing_setsOwnedMode() async {
        tenantsInUse = []

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(state.mode, .owned)
        XCTAssertEqual(minter.requestedCounts, [])
        XCTAssertEqual(signaling.posted, [.authorityChanged])
    }

    func testEnabled_alreadyOwned_nothingToMint_postsNothing() async {
        state.mode = .owned
        tenantsInUse = [.vpn]
        owned[.vpn]?.stored = makeContainer("ownedVPN")

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(minter.requestedCounts, [])
        XCTAssertEqual(signaling.posted, [])
    }

    func testEnabled_twoTenantsNeedSessions_mintsOnceWithCountTwo_writesBothInboxes() async {
        tenantsInUse = [.vpn, .pir]
        state.setNeedsSession(true, for: .vpn)
        let vpnSession = makeContainer("vpnSession")
        let pirSession = makeContainer("pirSession")
        minter.result = .success([vpnSession, pirSession])

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(minter.requestedCounts, [2])
        XCTAssertEqual(inboxes[.vpn]?.saves, [vpnSession])
        XCTAssertEqual(inboxes[.pir]?.saves, [pirSession])
        XCTAssertEqual(events, [.provisioned(tenants: [.vpn, .pir])])
        XCTAssertTrue(state.needsSession(.vpn))
    }

    func testTenantWithOwnedItemAndNoFlag_isSkipped() async {
        tenantsInUse = [.vpn, .pir]
        owned[.vpn]?.stored = makeContainer("ownedVPN")
        let pirSession = makeContainer("pirSession")
        minter.result = .success([pirSession])

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(minter.requestedCounts, [1])
        XCTAssertEqual(inboxes[.vpn]?.saves.count, 0)
        XCTAssertEqual(inboxes[.pir]?.saves, [pirSession])
    }

    func testTenantWithOwnedItemAndFlag_isProvisioned() async {
        tenantsInUse = [.vpn]
        owned[.vpn]?.stored = makeContainer("ownedVPN")
        state.setNeedsSession(true, for: .vpn)
        let vpnSession = makeContainer("vpnSession")
        minter.result = .success([vpnSession])

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(minter.requestedCounts, [1])
        XCTAssertEqual(inboxes[.vpn]?.saves, [vpnSession])
    }

    func testTenantWithFilledInbox_isSkipped() async {
        tenantsInUse = [.vpn]
        state.setNeedsSession(true, for: .vpn)
        inboxes[.vpn]?.stored = makeContainer("waiting")

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(minter.requestedCounts, [])
        XCTAssertEqual(inboxes[.vpn]?.saves.count, 0)
        XCTAssertEqual(events, [.skipped(.vpn, reason: .inboxNotEmpty)])
    }

    func testTenantWithUnreadableInbox_isSkipped() async {
        tenantsInUse = [.vpn]
        state.mode = .owned
        state.setNeedsSession(true, for: .vpn)
        inboxes[.vpn]?.readError = TestError.keychain

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(minter.requestedCounts, [])
        XCTAssertEqual(inboxes[.vpn]?.saves.count, 0)
        XCTAssertEqual(events, [.skipped(.vpn, reason: .readFailed)])
        XCTAssertEqual(signaling.posted, [])
    }

    func testTenantWithUnreadableOwnedItem_isSkipped() async {
        tenantsInUse = [.vpn]
        owned[.vpn]?.readError = TestError.keychain

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(minter.requestedCounts, [])
        XCTAssertEqual(inboxes[.vpn]?.saves.count, 0)
        XCTAssertEqual(events, [.skipped(.vpn, reason: .readFailed)])
    }

    func testMintFails_writesNoInbox_flagsStaySet() async {
        tenantsInUse = [.vpn, .pir]
        state.mode = .owned
        state.setNeedsSession(true, for: .vpn)
        state.setNeedsSession(true, for: .pir)
        let incomplete = TokenForkError.incomplete(minted: [makeContainer("a"), makeContainer("b")], underlying: TestError.network)
        minter.result = .failure(incomplete)

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(minter.requestedCounts, [2])
        XCTAssertEqual(inboxes[.vpn]?.saves.count, 0)
        XCTAssertEqual(inboxes[.pir]?.saves.count, 0)
        XCTAssertTrue(state.needsSession(.vpn))
        XCTAssertTrue(state.needsSession(.pir))
        XCTAssertEqual(events.count, 1)
        guard case .mintFailed(let requested, let error) = events.first, error is TokenForkError else {
            return XCTFail("Expected an incomplete mint failure, got \(String(describing: events))")
        }
        XCTAssertEqual(requested, 2)
        XCTAssertEqual(signaling.posted, [])
    }

    func testMintReturnsWrongCount_writesNoInbox() async {
        tenantsInUse = [.vpn, .pir]
        state.mode = .owned
        minter.result = .success([makeContainer("only")])

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(inboxes[.vpn]?.saves.count, 0)
        XCTAssertEqual(inboxes[.pir]?.saves.count, 0)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(signaling.posted, [])
    }

    func testInboxFilledDuringMint_isNotOverwritten() async {
        tenantsInUse = [.vpn, .pir]
        state.mode = .owned
        let vpnSession = makeContainer("vpnSession")
        let pirSession = makeContainer("pirSession")
        let other = makeContainer("other")
        minter.result = .success([vpnSession, pirSession])
        minter.sideEffect = { [inboxes] in inboxes?[.vpn]?.stored = other }

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(inboxes[.vpn]?.saves.count, 0)
        XCTAssertEqual(inboxes[.vpn]?.stored, other)
        XCTAssertEqual(inboxes[.pir]?.saves, [pirSession])
        XCTAssertEqual(events, [.skipped(.vpn, reason: .inboxNotEmpty), .provisioned(tenants: [.pir])])
        XCTAssertEqual(signaling.posted, [.authorityChanged])
    }

    func testInboxWriteFails_writesTheOthers() async {
        tenantsInUse = [.vpn, .pir]
        state.mode = .owned
        inboxes[.vpn]?.saveError = TestError.keychain
        let pirSession = makeContainer("pirSession")
        minter.result = .success([makeContainer("vpnSession"), pirSession])

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(inboxes[.pir]?.saves, [pirSession])
        XCTAssertEqual(events, [.provisioned(tenants: [.pir])])
        XCTAssertEqual(signaling.posted, [.authorityChanged])
    }

    func testConcurrentProvisionCalls_shareOneMint() async {
        tenantsInUse = [.vpn]
        let vpnSession = makeContainer("vpnSession")
        let gate = MintGate()
        minter.result = .success([vpnSession])
        minter.gate = gate
        let provisioner = makeProvisioner()

        let first = Task { await provisioner.provisionIfNeeded() }
        await gate.waitUntilMintStarted()
        let second = Task { await provisioner.provisionIfNeeded() }
        for _ in 0..<100 {
            await Task.yield()
        }
        await gate.open()
        await first.value
        await second.value

        XCTAssertEqual(minter.requestedCounts, [1])
        XCTAssertEqual(inboxes[.vpn]?.saves, [vpnSession])
    }

    func testProvisionCalledDuringRun_runsOnceMoreAfter() async {
        state.mode = .owned
        let vpnSession = makeContainer("vpnSession")
        let mintGate = MintGate()
        let followUpGate = MintGate()
        let runs = RunCounter()
        let followUpStarted = expectation(description: "The follow-up run started")
        let followUpFinished = expectation(description: "The follow-up run finished")
        minter.result = .success([vpnSession])
        minter.gate = mintGate
        let inboxes = self.inboxes!
        let owned = self.owned!
        let provisioner = TenantSessionProvisioner(minter: minter,
                                                   mainAppStorage: mainApp,
                                                   state: state,
                                                   signaling: signaling,
                                                   tenantsInUse: {
                                                       if await runs.increment() == 2 {
                                                           followUpStarted.fulfill()
                                                           await followUpGate.enter()
                                                       }
                                                       return [.vpn]
                                                   },
                                                   isEnabled: { true },
                                                   inboxStorage: { inboxes[$0]! },
                                                   ownedStorage: { owned[$0]! },
                                                   eventMapping: EventMapping { event, _, _, _ in
                                                       if case .skipped(.vpn, reason: .inboxNotEmpty) = event {
                                                           followUpFinished.fulfill()
                                                       }
                                                   })

        let first = Task { await provisioner.provisionIfNeeded() }
        await mintGate.waitUntilMintStarted()
        let second = Task { await provisioner.provisionIfNeeded() }
        let third = Task { await provisioner.provisionIfNeeded() }
        for _ in 0..<100 {
            await Task.yield()
        }
        await mintGate.open()
        await first.value
        await second.value
        await third.value

        await fulfillment(of: [followUpStarted], timeout: 5)
        await followUpGate.open()
        await fulfillment(of: [followUpFinished], timeout: 5)
        for _ in 0..<100 {
            await Task.yield()
        }

        let runCount = await runs.count
        XCTAssertEqual(runCount, 2)
        XCTAssertEqual(minter.requestedCounts, [1])
        XCTAssertEqual(inboxes[.vpn]?.saves, [vpnSession])
    }

    func testProvisionOnTenantNeedsSession_provisionsEachTimeTheSignalArrives() async throws {
        tenantsInUse = [.vpn]
        state.mode = .owned
        let vpnSession = makeContainer("vpnSession")
        minter.result = .success([vpnSession])
        let observing = RecordingTenantSessionSignaling()
        let provisioner = makeProvisioner()

        let observation = provisioner.provisionOnTenantNeedsSession(observing: observing)
        XCTAssertEqual(observing.observed, [.tenantNeedsSession])
        XCTAssertEqual(minter.requestedCounts, [])

        observing.deliver(.tenantNeedsSession)
        for _ in 0..<200 where minter.requestedCounts.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(minter.requestedCounts, [1])
        XCTAssertEqual(inboxes[.vpn]?.saves, [vpnSession])
        observation.cancel()
    }

    func testPostsAuthorityChangedAfterWritingInboxes() async {
        tenantsInUse = [.vpn, .pir]
        state.mode = .owned
        minter.result = .success([makeContainer("vpnSession"), makeContainer("pirSession")])

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(log.writes, ["save inbox.vpn", "save inbox.pir", "post authorityChanged"])
    }

    // MARK: - Provisioning triggers

    func testTrigger_mainAppSessionDidChange_toContainer_provisions() async {
        let trigger = TenantSessionProvisioningTrigger()
        trigger.provisioner = makeProvisioner()

        let task = trigger.mainAppSessionDidChange(to: makeContainer("main"))
        await task?.value

        XCTAssertNotNil(task)
        XCTAssertEqual(state.mode, .owned)
        XCTAssertEqual(signaling.posted, [.authorityChanged])
    }

    func testTrigger_mainAppSessionDidChange_toNil_doesNotProvision() async {
        let trigger = TenantSessionProvisioningTrigger()
        trigger.provisioner = makeProvisioner()

        let task = trigger.mainAppSessionDidChange(to: nil)

        XCTAssertNil(task)
        XCTAssertEqual(state.mode, .shared)
    }

    func testTrigger_withoutProvisioner_doesNothing() {
        let trigger = TenantSessionProvisioningTrigger()

        XCTAssertNil(trigger.mainAppSessionDidChange(to: makeContainer("main")))
    }

    func testProvisionOnEachValue_provisionsWhenThePublisherEmits() async {
        let subject = PassthroughSubject<Void, Never>()
        let provisioned = expectation(description: "provisioned")
        signaling.onPost = { _ in provisioned.fulfill() }
        let provisioner = makeProvisioner()
        let cancellable = provisioner.provisionOnEachValue(of: subject)

        subject.send(())

        await fulfillment(of: [provisioned], timeout: 5)
        XCTAssertEqual(state.mode, .owned)
        cancellable.cancel()
    }

    // MARK: - Account marker seeding

    func testSeedsAccountMarker_fromMainAppSession_beforePostingTheModeChange() async {
        mainApp.stored = OAuthTokensFactory.makeTokenContainer(externalID: "acct")
        var markerWhenPosted: String?
        signaling.onPost = { [state] _ in markerWhenPosted = state?.accountExternalID }

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(state.accountExternalID, "acct")
        XCTAssertEqual(state.mode, .owned)
        XCTAssertEqual(signaling.posted, [.authorityChanged])
        XCTAssertEqual(markerWhenPosted, "acct")
        XCTAssertEqual(mainApp.saves.count, 0)
    }

    func testSeedsAccountMarker_whenDisabled() async {
        isEnabled = false
        mainApp.stored = OAuthTokensFactory.makeTokenContainer(externalID: "acct")

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(state.accountExternalID, "acct")
    }

    func testKeepsExistingAccountMarker() async {
        state.accountExternalID = "recorded"
        mainApp.stored = OAuthTokensFactory.makeTokenContainer(externalID: "acct")

        await makeProvisioner().provisionIfNeeded()

        XCTAssertEqual(state.accountExternalID, "recorded")
    }

    func testSignedOut_leavesAccountMarkerNil() async {
        await makeProvisioner().provisionIfNeeded()

        XCTAssertNil(state.accountExternalID)
    }

    func testMainAppReadFails_leavesAccountMarkerNil_andStillProvisions() async {
        mainApp.readError = TestError.keychain
        tenantsInUse = [.vpn]
        let vpnSession = makeContainer("vpnSession")
        minter.result = .success([vpnSession])

        await makeProvisioner().provisionIfNeeded()

        XCTAssertNil(state.accountExternalID)
        XCTAssertEqual(inboxes[.vpn]?.stored, vpnSession)
    }

    // MARK: - Helpers

    private func makeContainer(_ refreshToken: String) -> TokenContainer {
        OAuthTokensFactory.makeTokenContainer(refreshToken: refreshToken)
    }
}

extension TenantSessionProvisionerEvent: Equatable {
    public static func == (lhs: TenantSessionProvisionerEvent, rhs: TenantSessionProvisionerEvent) -> Bool {
        switch (lhs, rhs) {
        case (.provisioned(let lhsTenants), .provisioned(let rhsTenants)):
            return lhsTenants == rhsTenants
        case (.mintFailed(let lhsCount, let lhsError), .mintFailed(let rhsCount, let rhsError)):
            return lhsCount == rhsCount && String(describing: lhsError) == String(describing: rhsError)
        case (.skipped(let lhsTenant, let lhsReason), .skipped(let rhsTenant, let rhsReason)):
            return lhsTenant == rhsTenant && lhsReason == rhsReason
        default:
            return false
        }
    }
}

private enum TestError: Error {
    case keychain
    case network
}

private final class ProvisionerCallLog {
    private(set) var writes: [String] = []

    func append(_ entry: String) {
        writes.append(entry)
    }
}

private final class LoggingTokenStorage: AuthTokenStoring {
    let name: String
    let log: ProvisionerCallLog
    var stored: TokenContainer?
    var readError: Error?
    var saveError: Error?
    private(set) var saves: [TokenContainer?] = []

    init(name: String, log: ProvisionerCallLog) {
        self.name = name
        self.log = log
    }

    func getTokenContainer() throws -> TokenContainer? {
        if let readError {
            throw readError
        }
        return stored
    }

    func saveTokenContainer(_ tokenContainer: TokenContainer?) throws {
        if let saveError {
            throw saveError
        }
        saves.append(tokenContainer)
        log.append("save \(name)")
        stored = tokenContainer
    }
}

private final class LoggingTenantSessionSignaling: TenantSessionSignaling {
    let log: ProvisionerCallLog
    private(set) var posted: [TenantSessionSignal] = []
    /// Called with each posted signal, before it is recorded.
    var onPost: ((TenantSessionSignal) -> Void)?

    init(log: ProvisionerCallLog) {
        self.log = log
    }

    func post(_ signal: TenantSessionSignal) {
        onPost?(signal)
        posted.append(signal)
        log.append("post \(signal == .authorityChanged ? "authorityChanged" : "tenantNeedsSession")")
    }

    func observe(_ signal: TenantSessionSignal, handler: @escaping @Sendable () -> Void) -> AnyCancellable {
        AnyCancellable {}
    }
}

private actor MintGate {
    private var started = false
    private var isOpen = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var openWaiters: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters = []
        guard !isOpen else { return }
        await withCheckedContinuation { openWaiters.append($0) }
    }

    func waitUntilMintStarted() async {
        guard !started else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func open() {
        isOpen = true
        openWaiters.forEach { $0.resume() }
        openWaiters = []
    }
}

private actor RunCounter {
    private(set) var count = 0

    func increment() -> Int {
        count += 1
        return count
    }
}

private final class RecordingTenantSessionMinter: TenantSessionMinting {
    var result: Result<[TokenContainer], Error> = .success([])
    var gate: MintGate?
    var sideEffect: (() -> Void)?
    private(set) var requestedCounts: [Int] = []

    func mintTenantSessions(count: Int) async throws -> [TokenContainer] {
        requestedCounts.append(count)
        await gate?.enter()
        sideEffect?()
        return try result.get()
    }
}
