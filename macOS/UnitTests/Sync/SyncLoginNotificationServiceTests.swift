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
@testable import DDGSync
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class SyncLoginNotificationServiceTests: XCTestCase {
    private let flags = MockSyncFeatureFlagger()
    private let authorization = UserNotificationAuthorizationServiceMock()
    private let center = MockWebNotificationService()
    private let sync = MockDDGSyncing(authState: .active, scheduler: CapturingScheduler(), isSyncInProgress: false)
    private let suiteName = "SyncLoginNotificationServiceTests.\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var settings: SyncNotificationSettings!
    private var service: SyncLoginNotificationService!
    private let event = SyncLoginEvent(id: "new-device", occurredAt: Date(), deviceName: "Phone")

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        flags.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
        flags.isFeatureOn[FeatureFlag.syncLoginNotification.rawValue] = true
        authorization.currentAuthorizationStatus = .authorized
        sync.account = SyncAccount(deviceId: "device", deviceName: "", deviceType: "", userId: "user",
                                   primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
        sync.auditLogPollingAvailable = true
        settings = SyncNotificationSettings(featureFlagger: flags, authorizationService: authorization, defaults: defaults)
        service = SyncLoginNotificationService(settings: settings, notificationCenter: center)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testAuthorizedAlertUsesDefaultSound() async throws {
        await deliver(events: [event])
        let content = try XCTUnwrap(center.addedRequests.first?.content)
        XCTAssertEqual(content.sound, UNNotificationSound.default)
        XCTAssertEqual(content.body, UserText.syncLoginNotificationBody)
    }

    func testOptOutSuppressesAlerts() async {
        settings.isEnabled = false
        await deliver(events: [event])
        XCTAssertTrue(center.addedRequests.isEmpty)
    }

    func testProvisionalAuthorizationSuppressesAlerts() async {
        authorization.currentAuthorizationStatus = .provisional
        await deliver(events: [event])
        XCTAssertTrue(center.addedRequests.isEmpty)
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
