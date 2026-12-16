//
//  TunnelShutdownCoordinatorTests.swift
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
final class TunnelShutdownCoordinatorTests: XCTestCase {
    func testFailedStartWithoutNotificationSkipsDelayAndCancellation() async throws {
        let fixture = Fixture()
        fixture.effects.hasStartedSuccessfully = true

        let outcome = await fixture.coordinator.handleFailedStart(dueTo: TestError.accessRevoked)

        XCTAssertEqual(outcome, .onDemandDisabled)
        XCTAssertEqual(fixture.effects.events, [.disableOnDemand])
        XCTAssertEqual(try fixture.persistedStartupDecision(), .allowed)
        XCTAssertFalse(fixture.defaults.showEntitlementAlert)
        XCTAssertFalse(fixture.defaults.showEntitlementNotification)
    }

    func testSuccessfulPreparationDoesNotClearAnExistingStartupBlock() async throws {
        let fixture = Fixture()
        VPNStartupGuard(defaults: fixture.defaults).blockStartup()

        let outcome = await fixture.coordinator.handleFailedStart(dueTo: TestError.accessRevoked)

        XCTAssertEqual(outcome, .onDemandDisabled)
        XCTAssertEqual(try fixture.persistedStartupDecision(), .blocked)
        XCTAssertEqual(fixture.effects.events, [.disableOnDemand])
    }

    func testRunningShutdownWaitsForOnDemandBeforeCancellingWithOriginalError() async {
        let fixture = Fixture()
        let error = NSError(domain: "AccessRevoked", code: 42)
        let gate = Gate()
        fixture.onDemand.beforeResult = { await gate.wait() }
        let task = Task {
            await fixture.coordinator.shutdownRunningTunnel(dueTo: error, notification: .signedOut)
        }

        await fulfillment(of: [gate.entered], timeout: 1)
        XCTAssertEqual(fixture.effects.events, [.signedOutNotification, .waitForNotification, .disableOnDemand])
        XCTAssertTrue(fixture.effects.cancelledErrors.isEmpty)
        gate.open()
        await task.value

        XCTAssertEqual(fixture.effects.events, [.signedOutNotification, .waitForNotification, .disableOnDemand, .cancelTunnel])
        XCTAssertEqual(fixture.effects.cancelledErrors.count, 1)
        XCTAssertTrue(fixture.effects.cancelledErrors.first as? NSError === error)
    }

    func testExpirationEnablesMessagingBeforePresentationAndWaitsBeforeShutdown() async throws {
        let fixture = Fixture()
        let gate = Gate()
        fixture.effects.waitForNotification = { await gate.wait() }
        let task = Task {
            await fixture.coordinator.shutdownRunningTunnel(dueTo: TestError.accessRevoked, notification: .subscriptionExpired)
        }

        await fulfillment(of: [gate.entered], timeout: 1)
        XCTAssertEqual(fixture.effects.events, [.entitlementNotification, .waitForNotification])
        XCTAssertEqual(fixture.notifications.messagingAtPresentation, [MessagingState(alert: true, notification: true)])
        gate.open()
        await task.value

        XCTAssertEqual(fixture.effects.events, [.entitlementNotification, .waitForNotification, .disableOnDemand, .cancelTunnel])
        XCTAssertEqual(try fixture.persistedStartupDecision(), .allowed)
    }

    func testSignedOutPreservesEntitlementMessaging() async {
        let fixture = Fixture()
        fixture.defaults.showEntitlementAlert = true
        fixture.defaults.showEntitlementNotification = false

        await fixture.coordinator.shutdownRunningTunnel(dueTo: TestError.accessRevoked, notification: .signedOut)

        XCTAssertEqual(fixture.effects.events, [.signedOutNotification, .waitForNotification, .disableOnDemand, .cancelTunnel])
        XCTAssertEqual(fixture.notifications.messagingAtPresentation, [MessagingState(alert: true, notification: false)])
        XCTAssertTrue(fixture.defaults.showEntitlementAlert)
        XCTAssertFalse(fixture.defaults.showEntitlementNotification)
    }

    func testSuppressedEntitlementMessagingStillPresentsExpirationNotification() async {
        let fixture = Fixture()
        fixture.defaults.suppressEntitlementMessaging = true

        await fixture.coordinator.shutdownRunningTunnel(dueTo: TestError.accessRevoked, notification: .subscriptionExpired)

        XCTAssertEqual(fixture.effects.events, [.entitlementNotification, .waitForNotification, .disableOnDemand, .cancelTunnel])
        XCTAssertEqual(fixture.notifications.messagingAtPresentation, [MessagingState(alert: false, notification: false)])
        XCTAssertFalse(fixture.defaults.showEntitlementAlert)
        XCTAssertFalse(fixture.defaults.showEntitlementNotification)
        XCTAssertTrue(fixture.defaults.suppressEntitlementMessaging)
    }

    func testUnsupportedDisablingBlocksStartupBeforeStoppingMonitorsAndReassertingWithoutCancelling() async throws {
        let fixture = Fixture()
        fixture.effects.hasStartedSuccessfully = true
        fixture.onDemand.error = TestError.notSupportedByOS
        let gate = Gate()
        fixture.effects.stopMonitors = { await gate.wait() }
        let task = Task {
            await fixture.coordinator.shutdownRunningTunnel(dueTo: TestError.accessRevoked, notification: .subscriptionExpired)
        }

        await fulfillment(of: [gate.entered], timeout: 1)
        XCTAssertEqual(try fixture.persistedStartupDecision(), .blocked)
        XCTAssertEqual(fixture.effects.events, [.entitlementNotification, .waitForNotification, .disableOnDemand, .stopMonitors])
        gate.open()
        await task.value

        XCTAssertEqual(fixture.effects.events, [.entitlementNotification, .waitForNotification, .disableOnDemand, .stopMonitors, .enterReasserting])
        XCTAssertTrue(fixture.effects.cancelledErrors.isEmpty)
    }

    func testUnsupportedDisablingBeforeFirstStartBlocksStartupWithoutReassertingOrCancelling() async throws {
        let fixture = Fixture()
        fixture.onDemand.error = TestError.notSupportedByOS

        let outcome = await fixture.coordinator.handleFailedStart(dueTo: TestError.accessRevoked)

        XCTAssertEqual(outcome, .onDemandDisableFailed)
        XCTAssertEqual(try fixture.persistedStartupDecision(), .blocked)
        XCTAssertEqual(fixture.effects.events, [.disableOnDemand])
    }

    func testFailedStartWithNotificationDoesNotCancelOnSuccessfulDisabling() async {
        let fixture = Fixture()
        fixture.effects.hasStartedSuccessfully = true

        let outcome = await fixture.coordinator.handleFailedStart(dueTo: TestError.accessRevoked, notification: .signedOut)

        XCTAssertEqual(outcome, .onDemandDisabled)
        XCTAssertEqual(fixture.effects.events, [.signedOutNotification, .waitForNotification, .disableOnDemand])
        XCTAssertTrue(fixture.effects.cancelledErrors.isEmpty)
    }

    func testFailedStartWithNotificationReportsDisablingFailureWithoutCancelling() async throws {
        let fixture = Fixture()
        fixture.onDemand.error = TestError.notSupportedByOS

        let outcome = await fixture.coordinator.handleFailedStart(dueTo: TestError.accessRevoked, notification: .signedOut)

        XCTAssertEqual(outcome, .onDemandDisableFailed)
        XCTAssertEqual(try fixture.persistedStartupDecision(), .blocked)
        XCTAssertEqual(fixture.effects.events, [.signedOutNotification, .waitForNotification, .disableOnDemand])
        XCTAssertTrue(fixture.effects.cancelledErrors.isEmpty)
    }

    func testFailedStartAfterPreviousSuccessAppliesFallbackForOtherErrorsWithoutCancelling() async throws {
        let fixture = Fixture()
        fixture.effects.hasStartedSuccessfully = true
        fixture.onDemand.error = NSError(domain: "PreferencesError", code: 1)

        let outcome = await fixture.coordinator.handleFailedStart(dueTo: TestError.accessRevoked)

        XCTAssertEqual(outcome, .onDemandDisableFailed)
        XCTAssertEqual(try fixture.persistedStartupDecision(), .blocked)
        XCTAssertEqual(fixture.effects.events, [.disableOnDemand, .stopMonitors, .enterReasserting])
        XCTAssertTrue(fixture.effects.cancelledErrors.isEmpty)
    }

    func testCancelledNotificationWaitStillAttemptsShutdownAndCancellation() async {
        let fixture = Fixture()
        let gate = Gate()
        fixture.effects.waitForNotification = {
            await gate.wait()
            try Task.checkCancellation()
        }
        let task = Task {
            await fixture.coordinator.shutdownRunningTunnel(dueTo: TestError.accessRevoked, notification: .signedOut)
        }

        await fulfillment(of: [gate.entered], timeout: 1)
        task.cancel()
        gate.open()
        await task.value

        XCTAssertEqual(fixture.effects.events, [.signedOutNotification, .waitForNotification, .disableOnDemand, .cancelTunnel])
    }

    func testSuccessfulStartStateIsReadAfterDisablingFails() async {
        let fixture = Fixture()
        let gate = Gate()
        fixture.onDemand.beforeResult = { await gate.wait() }
        fixture.onDemand.error = TestError.notSupportedByOS
        let task = Task { await fixture.coordinator.handleFailedStart(dueTo: TestError.accessRevoked) }

        await fulfillment(of: [gate.entered], timeout: 1)
        fixture.effects.hasStartedSuccessfully = true
        gate.open()
        let outcome = await task.value

        XCTAssertEqual(outcome, .onDemandDisableFailed)
        XCTAssertEqual(fixture.effects.events, [.disableOnDemand, .stopMonitors, .enterReasserting])
    }
}

private enum TestError: Error {
    case accessRevoked
    case notSupportedByOS
}

private enum Event: Equatable {
    case entitlementNotification
    case signedOutNotification
    case waitForNotification
    case disableOnDemand
    case cancelTunnel
    case stopMonitors
    case enterReasserting
}

private struct MessagingState: Equatable {
    let alert: Bool
    let notification: Bool
}

private final class Effects {
    var events: [Event] = []
    var hasStartedSuccessfully = false
    var cancelledErrors: [Error] = []
    var waitForNotification: (@MainActor () async throws -> Void)?
    var stopMonitors: (@MainActor () async -> Void)?
}

@MainActor
private final class Fixture {
    let suiteName = "TunnelShutdownCoordinatorTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let effects = Effects()
    let notifications: Notifications
    let onDemand: OnDemandStub
    let coordinator: TunnelShutdownCoordinator

    init() {
        let defaults = UserDefaults(suiteName: suiteName)!
        self.defaults = defaults
        let effects = effects
        notifications = Notifications(defaults: defaults, effects: effects)
        onDemand = OnDemandStub(effects: effects)
        coordinator = TunnelShutdownCoordinator(
            defaults: defaults,
            startupGuard: VPNStartupGuard(defaults: defaults),
            notificationsPresenter: notifications,
            onDemandController: onDemand,
            cancelTunnel: { error in
                effects.events.append(.cancelTunnel)
                effects.cancelledErrors.append(error)
            },
            hasStartedSuccessfully: { effects.hasStartedSuccessfully },
            stopMonitors: {
                effects.events.append(.stopMonitors)
                await effects.stopMonitors?()
            },
            enterReasserting: { effects.events.append(.enterReasserting) },
            waitForNotification: {
                effects.events.append(.waitForNotification)
                try await effects.waitForNotification?()
            }
        )
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func persistedStartupDecision() throws -> VPNStartupGuard.StartupDecision {
        let restartedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        return VPNStartupGuard(defaults: restartedDefaults).prepareForStartup(startupMethod: .automaticOnDemand)
    }
}

@MainActor
private final class OnDemandStub: OnDemandControlling {
    let effects: Effects
    var error: Error?
    var beforeResult: (@MainActor () async -> Void)?

    init(effects: Effects) {
        self.effects = effects
    }

    func disableOnDemandIfSupportedByOS() async throws {
        effects.events.append(.disableOnDemand)
        await beforeResult?()
        if let error { throw error }
    }
}

private final class Notifications: VPNNotificationsPresenting {
    let defaults: UserDefaults
    let effects: Effects
    var messagingAtPresentation: [MessagingState] = []

    init(defaults: UserDefaults, effects: Effects) {
        self.defaults = defaults
        self.effects = effects
    }

    func showEntitlementNotification() {
        effects.events.append(.entitlementNotification)
        recordMessagingState()
    }

    func showSignedOutNotification() {
        effects.events.append(.signedOutNotification)
        recordMessagingState()
    }

    private func recordMessagingState() {
        messagingAtPresentation.append(MessagingState(alert: defaults.showEntitlementAlert, notification: defaults.showEntitlementNotification))
    }

    func showConnectedNotification(serverLocation: String?, snoozeEnded: Bool) {}
    func showStrictRoutingReminderNotification() {}
    func showReconnectingNotification() {}
    func showConnectionFailureNotification() {}
    func showSnoozingNotification(duration: TimeInterval) {}
    func showSupersededNotification() {}
    func showTestNotification() {}
    func showDebugEventNotification(message: String) {}
}

@MainActor
private final class Gate {
    let entered = XCTestExpectation(description: "operation suspended")
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait() async {
        await withCheckedContinuation { continuation in
            if isOpen {
                continuation.resume()
            } else {
                self.continuation = continuation
            }
            entered.fulfill()
        }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}
