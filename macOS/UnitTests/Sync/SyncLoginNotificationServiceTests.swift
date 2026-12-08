//
//  SyncLoginNotificationServiceTests.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import FeatureFlags_macOS
import UserNotifications
import XCTest
@_spi(Testing) import PixelKit
@testable import DDGSync
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class SyncLoginNotificationServiceTests: XCTestCase {
    private let suiteName = "SyncLoginNotificationServiceTests.\(UUID().uuidString)"
    private var flags: MockSyncFeatureFlagger!
    private var authorization: UserNotificationAuthorizationServiceMock!
    private var center: MockWebNotificationService!
    private var pixelFiring: PixelKitMock!
    private var sync: MockDDGSyncing!
    private var defaults: UserDefaults!
    private var settings: SyncNotificationSettings!
    private var service: SyncLoginNotificationService!
    private let event = SyncLoginEvent(id: "new-device", occurredAt: Date(), deviceName: "Phone")

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        flags = MockSyncFeatureFlagger()
        authorization = UserNotificationAuthorizationServiceMock()
        center = MockWebNotificationService()
        sync = MockDDGSyncing(authState: .active, scheduler: CapturingScheduler(), isSyncInProgress: false)
        flags.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
        flags.isFeatureOn[FeatureFlag.syncLoginNotification.rawValue] = true
        authorization.currentAuthorizationStatus = .authorized
        sync.account = SyncAccount(deviceId: "device", deviceName: "", deviceType: "", userId: "user",
                                   primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
        sync.auditLogPollingAvailable = true
        settings = SyncNotificationSettings(featureFlagger: flags, authorizationService: authorization, defaults: defaults)
        pixelFiring = PixelKitMock()
        service = SyncLoginNotificationService(
            settings: settings,
            notificationCenter: center,
            pixelFiring: pixelFiring,
            now: { [event] in event.occurredAt.addingTimeInterval(60) }
        )
    }

    override func tearDown() {
        defaults?.removePersistentDomain(forName: suiteName)
        service = nil
        settings = nil
        sync = nil
        pixelFiring = nil
        center = nil
        authorization = nil
        flags = nil
        defaults = nil
    }

    func testAuthorizedAlertUsesDefaultSound() async throws {
        await deliver(events: [event])
        let content = try XCTUnwrap(center.addedRequests.first?.content)
        XCTAssertEqual(content.sound, UNNotificationSound.default)
        XCTAssertEqual(content.body, UserText.syncLoginNotificationBody)
        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.pixel.name), ["sync_device_login_notification_shown_mac"])
        XCTAssertEqual(pixelFiring.actualFireCalls.first?.pixel.parameters, ["delay_bucket": "1-5m"])
        XCTAssertEqual(pixelFiring.actualFireCalls.first?.frequency, .standard)
    }

    func testOptOutSuppressesAlerts() async {
        settings.isEnabled = false
        await deliver(events: [event])
        XCTAssertTrue(center.addedRequests.isEmpty)
        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.pixel.name), ["sync_device_login_notification_disabled_mac"])
        XCTAssertEqual(pixelFiring.actualFireCalls.first?.frequency, .daily)
    }

    func testProvisionalAuthorizationSuppressesAlerts() async {
        authorization.currentAuthorizationStatus = .provisional
        await deliver(events: [event])
        XCTAssertTrue(center.addedRequests.isEmpty)
        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.pixel.name), ["sync_device_login_notification_disabled_mac"])
    }

    func testNotificationPixelUsesOldestUnreviewedLogin() async {
        let older = SyncLoginEvent(id: "older", occurredAt: event.occurredAt.addingTimeInterval(-240), deviceName: "Tablet")
        await deliver(events: [event, older])

        XCTAssertEqual(pixelFiring.actualFireCalls.first?.pixel.parameters, ["delay_bucket": "5-30m"])
    }

    func testPermissionReporterResamplesOnTheNextDayWithAlertsOff() async {
        var accountLookups = 0
        let reporter = SyncNotificationPermissionReporter(
            settings: settings,
            pixelFiring: pixelFiring
        ) {
            accountLookups += 1
            return "user"
        }
        let now = Date(timeIntervalSince1970: 0)

        await reporter.reportIfNeeded(now: now)
        XCTAssertEqual(accountLookups, 2)
        settings.isEnabled = false
        await reporter.reportIfNeeded(now: now.addingTimeInterval(60))
        XCTAssertEqual(accountLookups, 2)
        await reporter.reportIfNeeded(now: now.addingTimeInterval(86_400))

        XCTAssertEqual(accountLookups, 4)
        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.pixel.name), Array(repeating: "sync_device_login_notification_permission_mac", count: 2))
        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.frequency), [.daily, .daily])
        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.pixel.parameters), [["state": "enabled"], ["state": "disabled"]])
    }

    func testPermissionReporterDistinguishesUndeterminedFromOptOutAndProvisional() async {
        let reporter = SyncNotificationPermissionReporter(settings: settings, pixelFiring: pixelFiring) { "user" }
        let now = Date(timeIntervalSince1970: 0)
        authorization.currentAuthorizationStatus = .notDetermined

        await reporter.reportIfNeeded(now: now)
        settings.isEnabled = false
        await reporter.reportIfNeeded(now: now.addingTimeInterval(86_400))
        settings.isEnabled = true
        authorization.currentAuthorizationStatus = .provisional
        await reporter.reportIfNeeded(now: now.addingTimeInterval(172_800))

        XCTAssertEqual(pixelFiring.actualFireCalls, [
            .init(pixel: SyncAuditLogPixel.notificationPermission(.notDetermined), frequency: .daily),
            .init(pixel: SyncAuditLogPixel.notificationPermission(.disabled), frequency: .daily),
            .init(pixel: SyncAuditLogPixel.notificationPermission(.disabled), frequency: .daily)
        ])
    }

    func testEitherDisabledFlagSuppressesAlerts() async {
        for flag in [FeatureFlag.syncLoginAuditLog, .syncLoginNotification] {
            flags.isFeatureOn[flag.rawValue] = false
            await deliver(events: [event])
            XCTAssertTrue(center.addedRequests.isEmpty, flag.rawValue)
            flags.isFeatureOn[flag.rawValue] = true
        }
    }

    func testPreviousAccountAndEmptyEventsSuppressAlerts() async {
        await deliver(accountID: "previous-account", events: [event])
        XCTAssertTrue(center.addedRequests.isEmpty)
        await deliver(events: [])
        XCTAssertTrue(center.addedRequests.isEmpty)
    }

    func testBodyOnlyCountsUnreviewedEvents() async throws {
        let firstNewEvent = SyncLoginEvent(id: "first", occurredAt: event.occurredAt.addingTimeInterval(1), deviceName: "Laptop")
        let secondNewEvent = SyncLoginEvent(id: "second", occurredAt: event.occurredAt.addingTimeInterval(2), deviceName: "Tablet")
        try sync.setAuditLogReviewState(.init(reviewedThrough: event.occurredAt, isInitialized: true), for: "user")

        await deliver(events: [event])
        XCTAssertTrue(center.addedRequests.isEmpty)
        await deliver(events: [event, firstNewEvent])
        XCTAssertEqual(center.addedRequests.last?.content.body, UserText.syncLoginNotificationBody)
        await deliver(events: [event, firstNewEvent, secondNewEvent])
        XCTAssertEqual(center.addedRequests.last?.content.body, UserText.syncLoginNotificationPluralBody)
    }

    private func deliver(accountID: String = "user", events: [SyncLoginEvent]) async {
        await service.deliver(SyncLoginNotification(identifier: "login", accountID: accountID, events: events), using: sync)
    }
}
