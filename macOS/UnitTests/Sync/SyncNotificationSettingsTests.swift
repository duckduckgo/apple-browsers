//
//  SyncNotificationSettingsTests.swift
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

import Combine
import FeatureFlags_macOS
import UserNotifications
import XCTest
@testable import DuckDuckGo_Privacy_Browser
@testable import SyncUI_macOS

@MainActor
final class SyncNotificationSettingsTests: XCTestCase {
    private var flags: MockSyncFeatureFlagger!
    private var authorization: UserNotificationAuthorizationServiceMock!
    private let suiteName = "SyncNotificationSettingsTests.\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var openedURLs: [URL] = []

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        flags = MockSyncFeatureFlagger()
        authorization = UserNotificationAuthorizationServiceMock()
        flags.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
        flags.isFeatureOn[FeatureFlag.syncLoginNotification.rawValue] = true
    }

    override func tearDown() {
        defaults?.removePersistentDomain(forName: suiteName)
        defaults = nil
        authorization = nil
        flags = nil
        openedURLs.removeAll()
    }

    func testOptOutUpdatesAnotherOpenWindow() async {
        authorization.currentAuthorizationStatus = .authorized
        let first = makeModel()
        let second = makeModel()
        await second.refresh()
        XCTAssertTrue(second.isToggleOn)

        let changed = expectation(description: "The second window observes opt-out")
        let observation = second.objectWillChange.receive(on: DispatchQueue.main)
            .first { !second.isToggleOn }
            .sink { _ in changed.fulfill() }
        await first.setEnabled(false)
        await fulfillment(of: [changed], timeout: 2)
        XCTAssertFalse(second.isToggleOn)
        observation.cancel()
    }

    func testDismissingPermissionCardUpdatesAnotherOpenWindow() async {
        let first = makeModel()
        let second = makeModel()
        await second.refresh()
        XCTAssertTrue(second.showsPermissionCard)

        let changed = expectation(description: "The second window hides the permission card")
        let observation = second.objectWillChange.receive(on: DispatchQueue.main)
            .first { !second.showsPermissionCard }
            .sink { _ in changed.fulfill() }
        first.dismissPermissionCard()
        await fulfillment(of: [changed], timeout: 2)
        XCTAssertFalse(second.showsPermissionCard)
        observation.cancel()
    }

    func testDeniedPermissionOpensNotificationSettings() async {
        authorization.currentAuthorizationStatus = .denied
        let model = makeModel()
        await model.setEnabled(true)

        if #available(macOS 13, *) {
            XCTAssertEqual(openedURLs.map(\.absoluteString), [
                "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.duckduckgo.macos.browser.debug"
            ])
        } else {
            XCTAssertEqual(openedURLs, [.systemNotificationSettings])
        }
        XCTAssertTrue(model.isPermissionDenied)
        XCTAssertFalse(model.isToggleOn)
        XCTAssertFalse(authorization.requestAuthorizationCalled)
    }

    func testProvisionalPermissionRequestsFullAuthorization() async {
        authorization.currentAuthorizationStatus = .provisional
        let model = makeModel()
        await model.setEnabled(true)

        XCTAssertTrue(authorization.requestAuthorizationCalled)
        XCTAssertTrue(model.isToggleOn)
        XCTAssertTrue(openedURLs.isEmpty)
    }

    func testPermissionRequestFailureLeavesToggleOff() async {
        authorization.requestAuthorizationResult = .failure(URLError(.unknown))
        let model = makeModel()
        await model.setEnabled(true)

        XCTAssertTrue(authorization.requestAuthorizationCalled)
        XCTAssertTrue(model.showsPermissionCard)
        XCTAssertFalse(model.isToggleOn)
        XCTAssertFalse(model.isRequestingPermission)
    }

    func testMissingBundleIdentifierOpensGeneralNotificationsPane() async {
        authorization.currentAuthorizationStatus = .denied
        let model = makeModel(bundleIdentifier: nil)
        await model.setEnabled(true)

        XCTAssertEqual(openedURLs, [.systemNotificationSettings])
    }

    private func makeModel(bundleIdentifier: String? = "com.duckduckgo.macos.browser.debug") -> SyncNotificationSettingsViewModel {
        SyncNotificationSettingsViewModel(provider: SyncNotificationSettings(
            featureFlagger: flags,
            authorizationService: authorization,
            defaults: defaults,
            bundleIdentifier: bundleIdentifier,
            openSettings: { [weak self] in self?.openedURLs.append($0) }
        ))
    }
}
