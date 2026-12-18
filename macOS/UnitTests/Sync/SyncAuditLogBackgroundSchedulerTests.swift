//
//  SyncAuditLogBackgroundSchedulerTests.swift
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

import Combine
import DDGSync
import FeatureFlags_macOS
import Foundation
import UserNotifications
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class SyncAuditLogBackgroundSchedulerTests: XCTestCase {
    private var activities: [NativeActivityMock] = []
    private var onSchedule: (() -> Void)?

    override func tearDown() {
        activities.removeAll()
        onSchedule = nil
    }

    private func makeActivity(identifier: String) -> NSBackgroundActivityScheduler {
        let activity = NativeActivityMock(identifier: identifier)
        activity.onSchedule = onSchedule
        activities.append(activity)
        return activity
    }

    func testActivitySkipsUnknownAndLockedScreenThenPollsAfterUnlock() async throws {
        var calls = 0
        let scheduler = SyncAuditLogBackgroundScheduler(isEnabled: { true }, poll: { calls += 1 }, makeActivity: makeActivity)

        XCTAssertTrue(activities.isEmpty)
        scheduler.start()
        scheduler.start()
        XCTAssertEqual(activities.count, 1)
        try await runActivity()
        XCTAssertEqual(calls, 0)
        let activity = try XCTUnwrap(activities.first)
        XCTAssertTrue(activity.repeats)
        XCTAssertEqual(activity.interval, 3 * 60 * 60)
        XCTAssertEqual(activity.tolerance, 30 * 60)
        XCTAssertEqual(activity.qualityOfService, .utility)
        scheduler.setScreenLocked(true)
        scheduler.confirmScreenUnlockedIfUnknown()
        try await runActivity()
        XCTAssertEqual(calls, 0)
        scheduler.setScreenLocked(false)
        try await runActivity()
        XCTAssertEqual(calls, 1)
    }

    func testActiveStartupAllowsUnknownScreenButPreservesConfirmedLock() async throws {
        var calls = 0
        let scheduler = SyncAuditLogBackgroundScheduler(isEnabled: { true }, poll: { calls += 1 }, makeActivity: makeActivity)
        scheduler.start(isApplicationActive: true)
        try await runActivity()
        XCTAssertEqual(calls, 1)

        let previouslyLocked = SyncAuditLogBackgroundScheduler(isEnabled: { true }, poll: { calls += 1 }, makeActivity: makeActivity)
        previouslyLocked.setScreenLocked(true)
        previouslyLocked.start(isApplicationActive: true)
        try await runActivity()
        XCTAssertEqual(calls, 1)
    }

    func testLockCancelsThePollAndOverlappingCallbacksWaitForTheNextOpportunity() async throws {
        let started = expectation(description: "First poll started")
        var response: CheckedContinuation<Void, Never>?
        var calls = 0
        let scheduler = SyncAuditLogBackgroundScheduler(isEnabled: { true }, poll: {
            calls += 1
            if calls == 1 {
                await withCheckedContinuation {
                    response = $0
                    started.fulfill()
                }
                XCTAssertTrue(Task.isCancelled)
                try Task.checkCancellation()
            }
        }, makeActivity: makeActivity)
        scheduler.start()
        scheduler.setScreenLocked(false)
        let completed = try expectCompletion()
        await fulfillment(of: [started], timeout: 1)

        try await runActivity()
        scheduler.setScreenLocked(true)
        scheduler.setScreenLocked(false)
        try await runActivity()
        XCTAssertEqual(calls, 1)

        response?.resume()
        await fulfillment(of: [completed], timeout: 1)
        try await runActivity()
        XCTAssertEqual(calls, 2)
    }

    func testDisablingDuringAPollCancelsWorkAndReenablingAllowsRetry() async throws {
        let started = expectation(description: "Poll awaiting a response")
        var response: CheckedContinuation<Void, Never>?
        var calls = 0
        var enabled = true
        let scheduler = SyncAuditLogBackgroundScheduler(isEnabled: { enabled }, poll: {
            calls += 1
            if calls == 1 {
                await withCheckedContinuation {
                    response = $0
                    started.fulfill()
                }
                XCTAssertTrue(Task.isCancelled)
            }
        }, makeActivity: makeActivity)
        scheduler.start()
        scheduler.setScreenLocked(false)
        let completed = try expectCompletion()
        await fulfillment(of: [started], timeout: 1)

        let original = try XCTUnwrap(activities.last)
        enabled = false
        scheduler.refreshSchedule()
        XCTAssertTrue(original.wasInvalidated)
        response?.resume()
        await fulfillment(of: [completed], timeout: 1)
        try await runActivity()
        XCTAssertEqual(calls, 1)

        enabled = true
        scheduler.refreshSchedule()
        XCTAssertEqual(activities.count, 2)
        try await runActivity(original)
        XCTAssertEqual(calls, 1)
        try await runActivity()
        XCTAssertEqual(calls, 2)
    }

    func testDeferralSkipsThePollAndFailedPollReleasesItsSlot() async throws {
        var calls = 0
        let scheduler = SyncAuditLogBackgroundScheduler(isEnabled: { true }, poll: {
            calls += 1
            if calls == 1 { throw URLError(.notConnectedToInternet) }
        }, makeActivity: makeActivity)
        scheduler.start()
        scheduler.setScreenLocked(false)

        let activity = try XCTUnwrap(activities.last)
        activity.deferRequested = true
        try await runActivity(activity, expecting: .deferred)
        XCTAssertEqual(calls, 0)
        activity.deferRequested = false
        try await runActivity()
        try await runActivity()
        XCTAssertEqual(calls, 2)
    }

    func testDebugRequestSchedulesOneNativeActivityAndPreservesPeriodicPolling() async throws {
        var calls = 0
        let scheduler = SyncAuditLogBackgroundScheduler(isEnabled: { true }, poll: { calls += 1 }, makeActivity: makeActivity)
        scheduler.start(isApplicationActive: true)
        let periodic = try XCTUnwrap(activities.first)
        scheduler.scheduleDebugPoll(after: 10)
        let replaced = try XCTUnwrap(activities.last)
        scheduler.scheduleDebugPoll(after: 90)
        let oneShot = try XCTUnwrap(activities.last)

        XCTAssertEqual(activities.count, 3)
        XCTAssertNotEqual(periodic.identifier, oneShot.identifier)
        XCTAssertEqual(replaced.identifier, oneShot.identifier)
        XCTAssertTrue(replaced.wasInvalidated)
        XCTAssertFalse(oneShot.repeats)
        XCTAssertEqual(oneShot.interval, 90)
        XCTAssertEqual(oneShot.tolerance, 0)
        XCTAssertEqual(oneShot.qualityOfService, .utility)
        try await runActivity(replaced)
        XCTAssertEqual(calls, 0)

        oneShot.deferRequested = true
        try await runActivity(oneShot, expecting: .deferred)
        XCTAssertEqual(calls, 0)
        oneShot.deferRequested = false
        try await runActivity(oneShot)
        try await runActivity(oneShot)
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(periodic.repeats)
        XCTAssertEqual(periodic.interval, 3 * 60 * 60)
        XCTAssertFalse(periodic.wasInvalidated)
        try await runActivity(periodic)
        XCTAssertEqual(calls, 2)
    }

    func testDebugRequestHonorsLockAndEligibilityChangesBeforeTheCallback() async throws {
        var enabled = true
        var calls = 0
        let scheduler = SyncAuditLogBackgroundScheduler(isEnabled: { enabled }, poll: { calls += 1 }, makeActivity: makeActivity)
        scheduler.start(isApplicationActive: true)

        scheduler.scheduleDebugPoll(after: 10)
        let locked = try XCTUnwrap(activities.last)
        scheduler.setScreenLocked(true)
        try await runActivity(locked)
        XCTAssertEqual(calls, 0)

        scheduler.setScreenLocked(false)
        scheduler.scheduleDebugPoll(after: 30)
        let disabled = try XCTUnwrap(activities.last)
        enabled = false
        scheduler.refreshSchedule()
        try await runActivity(disabled)
        XCTAssertEqual(calls, 0)
    }

    func testProductionEligibilityRequiresEnabledAlertsAndAnActiveSyncAccount() async throws {
        let flags = MockSyncFeatureFlagger()
        let authorization = UserNotificationAuthorizationServiceMock()
        authorization.currentAuthorizationStatus = .authorized
        let settings = try makeSettings(flags: flags, authorization: authorization)
        let sync = CountingAuditLogSync(authState: .active, isSyncInProgress: false)
        let scheduler = SyncAuditLogBackgroundScheduler(syncService: sync, featureFlagger: flags, notificationSettings: settings, makeActivity: makeActivity)
        scheduler.start()
        scheduler.confirmScreenUnlockedIfUnknown()

        func verifyDisabled(while disable: () -> Void, reenable: () -> Void) async throws {
            let previous = try XCTUnwrap(activities.last)
            let invalidated = expectation(description: "Eligibility loss invalidates the activity")
            previous.onInvalidate = { invalidated.fulfill() }
            disable()
            await fulfillment(of: [invalidated], timeout: 1)
            try await runActivity(previous)
            XCTAssertEqual(sync.pollCount, 0)

            let scheduled = expectation(description: "Eligibility recovery schedules a new activity")
            onSchedule = { scheduled.fulfill() }
            reenable()
            await fulfillment(of: [scheduled], timeout: 1)
            onSchedule = nil
        }

        for flag in Self.requiredFlags {
            try await verifyDisabled {
                flags.isFeatureOn[flag.rawValue] = false
                flags.updates.send(())
            } reenable: {
                flags.isFeatureOn[flag.rawValue] = true
                flags.updates.send(())
            }
        }
        try await verifyDisabled { settings.isEnabled = false } reenable: { settings.isEnabled = true }
        try await verifyDisabled { sync.authState = .inactive } reenable: { sync.authState = .active }
        try await verifyDisabled { sync.featureFlags.remove(.dataSyncing) } reenable: { sync.featureFlags.insert(.dataSyncing) }

        try await runActivity()
        XCTAssertEqual(sync.pollCount, 1)
        sync.authState = .addingNewDevice
        try await runActivity()
        XCTAssertEqual(sync.pollCount, 2)
        XCTAssertFalse(authorization.requestAuthorizationCalled)
    }

    func testRegisteredActivityUsesLiveAuthorizationWithoutForegrounding() async throws {
        let flags = MockSyncFeatureFlagger()
        let center = MockWebNotificationService()
        center.authorizationStatusToReturn = .denied
        let authorization = UserNotificationAuthorizationService(notificationCenter: center, appActivationPublisher: Empty().eraseToAnyPublisher())
        let cachedDenial = expectation(description: "Initial system status cached")
        let observation = authorization.authorizationStatusPublisher.first { $0 == .denied }.sink { _ in cachedDenial.fulfill() }
        defer { observation.cancel() }
        await fulfillment(of: [cachedDenial], timeout: 1)

        let settings = try makeSettings(flags: flags, authorization: authorization)
        let sync = CountingAuditLogSync(authState: .active, isSyncInProgress: false)
        let scheduler = SyncAuditLogBackgroundScheduler(syncService: sync, featureFlagger: flags, notificationSettings: settings, makeActivity: makeActivity)
        scheduler.start(isApplicationActive: true)
        let activity = try XCTUnwrap(activities.first)
        for status in [UNAuthorizationStatus.denied, .notDetermined, .provisional] {
            center.authorizationStatusToReturn = status
            try await runActivity(activity)
            XCTAssertEqual(sync.pollCount, 0)
        }

        center.authorizationStatusToReturn = .authorized
        XCTAssertEqual(authorization.cachedAuthorizationStatus, .denied)
        try await runActivity(activity)
        XCTAssertEqual(sync.pollCount, 1)
        XCTAssertEqual(activities.count, 1)
        XCTAssertFalse(activity.wasInvalidated)

        center.authorizationStatusToReturn = .denied
        scheduler.scheduleDebugPoll(after: 10)
        try await runActivity()
        XCTAssertEqual(sync.pollCount, 1)
        XCTAssertFalse(center.requestAuthorizationCalled)
    }

    func testObservedRevocationCancelsCurrentPollAndKeepsRegistration() async throws {
        let flags = MockSyncFeatureFlagger()
        let authorization = UserNotificationAuthorizationServiceMock()
        authorization.currentAuthorizationStatus = .authorized
        let settings = try makeSettings(flags: flags, authorization: authorization)
        let sync = CountingAuditLogSync(authState: .active, isSyncInProgress: false)
        let started = expectation(description: "Poll awaiting a response")
        let cancelled = expectation(description: "Revocation cancels the suspended poll")
        var response: CheckedContinuation<Void, Never>?
        sync.onPoll = {
            await withTaskCancellationHandler {
                await withCheckedContinuation {
                    response = $0
                    started.fulfill()
                }
            } onCancel: {
                cancelled.fulfill()
            }
            try Task.checkCancellation()
        }
        let scheduler = SyncAuditLogBackgroundScheduler(syncService: sync, featureFlagger: flags, notificationSettings: settings, makeActivity: makeActivity)
        scheduler.start(isApplicationActive: true)
        let activity = try XCTUnwrap(activities.first)
        let completed = try expectCompletion(activity)
        await fulfillment(of: [started], timeout: 1)

        authorization.currentAuthorizationStatus = .denied
        await fulfillment(of: [cancelled], timeout: 1)
        response?.resume()
        await fulfillment(of: [completed], timeout: 1)
        try await runActivity(activity)
        XCTAssertEqual(sync.pollCount, 1)
        XCTAssertFalse(activity.wasInvalidated)
        sync.onPoll = nil
        authorization.currentAuthorizationStatus = .authorized
        try await runActivity(activity)
        XCTAssertEqual(sync.pollCount, 2)
        XCTAssertEqual(activities.count, 1)
    }

    private static let requiredFlags: [FeatureFlag] = [.syncLoginAuditLog, .syncLoginNotification, .syncAuditLogBackgroundPolling]

    private func makeSettings(flags: MockSyncFeatureFlagger, authorization: UserNotificationAuthorizationServicing) throws -> SyncNotificationSettings {
        for flag in Self.requiredFlags { flags.isFeatureOn[flag.rawValue] = true }
        let suiteName = "SyncAuditLogBackgroundSchedulerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return SyncNotificationSettings(featureFlagger: flags, authorizationService: authorization, defaults: defaults)
    }

    private func expectCompletion(_ activity: NativeActivityMock? = nil,
                                  expecting expectedResult: NSBackgroundActivityScheduler.Result = .finished) throws -> XCTestExpectation {
        let callback = try XCTUnwrap((activity ?? activities.last)?.callback)
        let completed = expectation(description: "Activity completes once")
        completed.assertForOverFulfill = true
        callback { result in
            XCTAssertEqual(result, expectedResult)
            completed.fulfill()
        }
        return completed
    }

    private func runActivity(_ activity: NativeActivityMock? = nil,
                             expecting result: NSBackgroundActivityScheduler.Result = .finished) async throws {
        let completed = try expectCompletion(activity, expecting: result)
        await fulfillment(of: [completed], timeout: 1)
    }
}

private final class NativeActivityMock: NSBackgroundActivityScheduler {
    var callback: (@Sendable (@escaping CompletionHandler) -> Void)?
    var onSchedule: (() -> Void)?
    var onInvalidate: (() -> Void)?
    var deferRequested = false
    private(set) var wasInvalidated = false

    override var shouldDefer: Bool { deferRequested }

    override func schedule(_ block: @escaping @Sendable (@escaping CompletionHandler) -> Void) {
        callback = block
        onSchedule?()
    }

    override func invalidate() {
        wasInvalidated = true
        onInvalidate?()
    }
}

private final class CountingAuditLogSync: MockDDGSyncing {
    var onPoll: (@MainActor () async throws -> Void)?
    private(set) var pollCount = 0

    override func pollAuditLog() async throws -> Bool {
        pollCount += 1
        try await onPoll?()
        return true
    }
}
