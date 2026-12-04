//
//  SnoozeControllerTests.swift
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

import Foundation
import XCTest
@testable import VPN

@MainActor
final class SnoozeControllerTests: XCTestCase {

    func testStartSnoozeStoresTimingAndNotifiesAfterAdapterSucceeds() async throws {
        let fixture = Fixture()
        let beforeStart = Date()

        await fixture.controller.startSnooze(duration: 60)

        let timing = try XCTUnwrap(fixture.store.activeTiming)
        XCTAssertEqual(timing.duration, 60)
        XCTAssertGreaterThanOrEqual(timing.startDate, beforeStart)
        XCTAssertLessThanOrEqual(timing.startDate, Date())
        XCTAssertEqual(fixture.state.calls, ["prepare", "adapter", "started"])
        XCTAssertTrue(fixture.state.isSnoozing)
        XCTAssertEqual(fixture.notifications.durations, [60])
        XCTAssertNotNil(fixture.state.tick)
        XCTAssertFalse(fixture.controller.snoozeJustEnded)
    }

    func testTimerBeforeExpiryDoesNotRestartTunnel() async throws {
        let fixture = Fixture()
        await fixture.controller.startSnooze(duration: 3600)
        let tick = try XCTUnwrap(fixture.state.tick)

        await tick()

        XCTAssertEqual(fixture.state.restartCount, 0)
        XCTAssertNotNil(fixture.store.activeTiming)
        XCTAssertEqual(fixture.state.timer?.isCancelled, false)
    }

    func testTimerExpiryRestartsTunnelAndClearsTiming() async throws {
        let fixture = Fixture()
        await fixture.controller.startSnooze(duration: 60)
        fixture.store.activeTiming = .init(startDate: Date().addingTimeInterval(-120), duration: 60)
        let tick = try XCTUnwrap(fixture.state.tick)

        await tick()

        XCTAssertEqual(fixture.state.restartCount, 1)
        XCTAssertFalse(fixture.state.restartWasCancelled)
        XCTAssertNil(fixture.store.activeTiming)
        XCTAssertEqual(fixture.state.timer?.isCancelled, true)
        XCTAssertTrue(fixture.controller.snoozeJustEnded)
    }

    func testDefaultTimerExpiryDoesNotCancelTunnelRestart() async {
        let suiteName = "SnoozeControllerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = NetworkProtectionSnoozeTimingStore(userDefaults: defaults)
        let restarted = XCTestExpectation(description: "Tunnel restarted")
        var restartCount = 0
        var restartWasCancelled = false
        let controller = SnoozeController(
            timingStore: store,
            notificationsPresenter: Notifications(),
            prepareForSnooze: {},
            snoozeAdapter: { completion in completion(nil) },
            didStartSnooze: {},
            didFailSnooze: {},
            isSnoozing: { true },
            restartTunnel: {
                restartCount += 1
                restartWasCancelled = Task.isCancelled
                restarted.fulfill()
            }
        )

        await controller.startSnooze(duration: -1)
        await fulfillment(of: [restarted], timeout: 2)

        XCTAssertEqual(restartCount, 1)
        XCTAssertFalse(restartWasCancelled)
        XCTAssertNil(store.activeTiming)
        XCTAssertTrue(controller.snoozeJustEnded)
    }

    func testManualCancelRestartsTunnelAndCancelsTimer() async {
        let fixture = Fixture()
        await fixture.controller.startSnooze(duration: 60)

        await fixture.controller.cancelSnooze()
        await fixture.controller.cancelSnooze()

        XCTAssertEqual(fixture.state.restartCount, 1)
        XCTAssertNil(fixture.store.activeTiming)
        XCTAssertEqual(fixture.state.timer?.isCancelled, true)
        XCTAssertTrue(fixture.controller.snoozeJustEnded)

        fixture.controller.tunnelDidConnect()
        XCTAssertFalse(fixture.controller.snoozeJustEnded)
    }

    func testCancelWithoutActiveSnoozeDoesNotRestartTunnel() async {
        let fixture = Fixture()

        await fixture.controller.cancelSnooze()

        XCTAssertEqual(fixture.state.restartCount, 0)
        XCTAssertFalse(fixture.controller.snoozeJustEnded)
    }

    func testCancelRequiresSnoozingConnectionStatus() async {
        let fixture = Fixture()
        await fixture.controller.startSnooze(duration: 60)
        fixture.state.isSnoozing = false

        await fixture.controller.cancelSnooze()

        XCTAssertEqual(fixture.state.restartCount, 0)
        XCTAssertNotNil(fixture.store.activeTiming)
        XCTAssertEqual(fixture.state.timer?.isCancelled, true)
    }

    func testOverlappingRequestsAreRejectedWhilePreparing() async {
        let fixture = Fixture()
        let gate = Gate()
        fixture.state.prepareGate = gate
        let start = Task { await fixture.controller.startSnooze(duration: 60) }
        await fulfillment(of: [gate.entered], timeout: 1)

        await fixture.controller.startSnooze(duration: 120)
        await fixture.controller.cancelSnooze()

        XCTAssertEqual(fixture.state.calls, ["prepare"])
        XCTAssertEqual(fixture.state.restartCount, 0)
        gate.open()
        await start.value
        XCTAssertEqual(fixture.notifications.durations, [60])
    }

    func testStartReturnsBeforeAdapterCompletesAndRejectsOverlappingRequests() async {
        let fixture = Fixture()
        fixture.state.holdAdapterCompletion = true
        await fixture.controller.startSnooze(duration: 60)

        await fixture.controller.startSnooze(duration: 120)
        await fixture.controller.cancelSnooze()

        XCTAssertEqual(fixture.state.calls, ["prepare", "adapter"])
        XCTAssertNil(fixture.store.activeTiming)
        XCTAssertTrue(fixture.notifications.durations.isEmpty)
        XCTAssertNil(fixture.state.timer)
        XCTAssertEqual(fixture.state.restartCount, 0)
        fixture.state.completeAdapter()
        XCTAssertEqual(fixture.notifications.durations, [60])

        await fixture.controller.cancelSnooze()
        XCTAssertEqual(fixture.state.restartCount, 1)
    }

    func testOverlappingRequestsAreRejectedWhileRestarting() async throws {
        let fixture = Fixture()
        await fixture.controller.startSnooze(duration: 60)
        let gate = Gate()
        fixture.state.restartGate = gate
        let cancel = Task { await fixture.controller.cancelSnooze() }
        await fulfillment(of: [gate.entered], timeout: 1)
        let tick = try XCTUnwrap(fixture.state.tick)

        await fixture.controller.startSnooze(duration: 120)
        await fixture.controller.cancelSnooze()
        fixture.store.activeTiming = .init(startDate: Date().addingTimeInterval(-120), duration: 60)
        await tick()

        XCTAssertTrue(fixture.controller.snoozeJustEnded)
        XCTAssertEqual(fixture.state.restartCount, 1)
        XCTAssertEqual(fixture.notifications.durations, [60])
        gate.open()
        await cancel.value

        await fixture.controller.startSnooze(duration: 120)
        XCTAssertEqual(fixture.notifications.durations, [60, 120])
    }

    func testAdapterFailureClearsTimingAndAllowsAnotherRequest() async {
        let fixture = Fixture()
        fixture.state.adapterFails = true
        fixture.store.activeTiming = .init(startDate: Date(), duration: 60)

        await fixture.controller.startSnooze(duration: 60)

        XCTAssertEqual(fixture.state.calls, ["prepare", "adapter", "failed"])
        XCTAssertNil(fixture.store.activeTiming)
        XCTAssertFalse(fixture.state.isSnoozing)
        XCTAssertTrue(fixture.notifications.durations.isEmpty)
        XCTAssertNil(fixture.state.timer)
        XCTAssertFalse(fixture.controller.snoozeJustEnded)

        fixture.state.adapterFails = false
        await fixture.controller.startSnooze(duration: 120)

        XCTAssertEqual(fixture.notifications.durations, [120])
        XCTAssertNotNil(fixture.store.activeTiming)
    }

    func testRestartFailureClearsTimingAndAllowsAnotherRequest() async {
        let fixture = Fixture()
        await fixture.controller.startSnooze(duration: 60)
        fixture.state.restartFails = true

        await fixture.controller.cancelSnooze()

        XCTAssertNil(fixture.store.activeTiming)
        XCTAssertEqual(fixture.state.timer?.isCancelled, true)

        await fixture.controller.cancelSnooze()
        XCTAssertEqual(fixture.state.restartCount, 1)

        await fixture.controller.startSnooze(duration: 120)
        XCTAssertEqual(fixture.notifications.durations, [60, 120])
    }

    func testReleasingControllerCancelsTimer() async {
        let fixture = Fixture()
        await fixture.controller.startSnooze(duration: 60)

        fixture.controller = nil

        XCTAssertEqual(fixture.state.timer?.isCancelled, true)
    }
}

private extension SnoozeControllerTests {

    @MainActor
    final class Fixture {
        let defaults: UserDefaults
        let suiteName = "SnoozeControllerTests.\(UUID().uuidString)"
        let store: NetworkProtectionSnoozeTimingStore
        let notifications = Notifications()
        let state = State()
        var controller: SnoozeController!

        init() {
            defaults = UserDefaults(suiteName: suiteName)!
            store = NetworkProtectionSnoozeTimingStore(userDefaults: defaults)
            let state = state
            controller = SnoozeController(
                timingStore: store,
                notificationsPresenter: notifications,
                prepareForSnooze: {
                    state.calls.append("prepare")
                    await state.prepareGate?.wait()
                },
                snoozeAdapter: { completion in
                    state.calls.append("adapter")
                    state.adapterCompletion = completion
                    if !state.holdAdapterCompletion { state.completeAdapter() }
                },
                didStartSnooze: {
                    state.calls.append("started")
                    state.isSnoozing = true
                },
                didFailSnooze: { state.calls.append("failed") },
                isSnoozing: { state.isSnoozing },
                restartTunnel: {
                    state.restartCount += 1
                    state.restartWasCancelled = Task.isCancelled
                    await state.restartGate?.wait()
                    if state.restartFails { throw TestError.failed }
                    state.isSnoozing = false
                },
                scheduleTimer: { tick in
                    state.tick = tick
                    let timer = Task<Never, Error> {
                        try await Task.sleep(nanoseconds: UInt64.max)
                        throw CancellationError()
                    }
                    state.timer = timer
                    return timer
                }
            )
        }

        deinit {
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    @MainActor
    final class State {
        var calls: [String] = []
        var isSnoozing = false
        var adapterFails = false
        var restartFails = false
        var restartCount = 0
        var restartWasCancelled = false
        var tick: (@MainActor @Sendable () async -> Void)?
        var timer: Task<Never, Error>?
        var prepareGate: Gate?
        var holdAdapterCompletion = false
        var adapterCompletion: (@MainActor (Error?) -> Void)?
        var restartGate: Gate?

        func completeAdapter() {
            let completion = adapterCompletion
            adapterCompletion = nil
            completion?(adapterFails ? TestError.failed : nil)
        }
    }

    @MainActor
    final class Gate {
        let entered = XCTestExpectation(description: "Operation entered")
        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            await withCheckedContinuation {
                continuation = $0
                entered.fulfill()
            }
        }

        func open() {
            continuation?.resume()
            continuation = nil
        }
    }

    final class Notifications: VPNNotificationsPresenting {
        var durations: [TimeInterval] = []

        func showSnoozingNotification(duration: TimeInterval) { durations.append(duration) }
        func showConnectedNotification(serverLocation: String?, snoozeEnded: Bool) {}
        func showStrictRoutingReminderNotification() {}
        func showReconnectingNotification() {}
        func showConnectionFailureNotification() {}
        func showSupersededNotification() {}
        func showTestNotification() {}
        func showEntitlementNotification() {}
        func showSignedOutNotification() {}
        func showDebugEventNotification(message: String) {}
    }

    enum TestError: Error {
        case failed
    }
}
