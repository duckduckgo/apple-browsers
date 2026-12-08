//
//  SyncLoginNotificationClickHandlerTests.swift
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

import AppKit
import Combine
import FeatureFlags_macOS
import XCTest
@testable import DDGSync
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class SyncLoginNotificationClickHandlerTests: XCTestCase {
    private var sync: MockDDGSyncing!
    private var flags: MockSyncFeatureFlagger!

    override func setUp() {
        sync = MockDDGSyncing(authState: .active, scheduler: CapturingScheduler(), isSyncInProgress: false)
        flags = MockSyncFeatureFlagger()
        flags.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
        sync.account = SyncAccount(deviceId: "device", deviceName: "", deviceType: "", userId: "user",
                                   primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
    }

    override func tearDown() {
        sync = nil
        flags = nil
    }

    func testOpensImmediatelyWhenWindowHasNoSheet() {
        let handler = makeHandler()
        let window = makeWindow()
        defer { window.close() }

        var opened = false
        handler.openWhenReady(for: "user", in: window) { opened = true }

        XCTAssertTrue(opened)
    }

    func testRestoresOnlyTargetWhenAllWindowsAreMinimized() {
        let handler = makeHandler()
        let otherWindow = makeWindow()
        let targetWindow = makeWindow()
        otherWindow.minimized = true
        targetWindow.minimized = true

        var opened = false
        handler.openWhenReady(for: "user", in: targetWindow) {
            XCTAssertFalse(targetWindow.isMiniaturized)
            XCTAssertTrue(targetWindow.wasBroughtForward)
            opened = true
        }
        XCTAssertTrue(opened)
        XCTAssertTrue(otherWindow.isMiniaturized)
        XCTAssertFalse(otherWindow.wasBroughtForward)
    }

    func testWaitsForCurrentSheetToClose() async {
        let handler = makeHandler()
        let window = makeWindow()
        let sheet = makeWindow()
        window.testSheet = sheet
        window.minimized = true

        let opened = expectation(description: "Device Activity opens after the existing sheet closes")
        handler.openWhenReady(for: "user", in: window) {
            XCTAssertNil(window.attachedSheet)
            opened.fulfill()
        }
        XCTAssertTrue(window.attachedSheet === sheet)
        XCTAssertFalse(window.isMiniaturized)
        XCTAssertTrue(window.wasBroughtForward)
        window.dismissTestSheet()
        await fulfillment(of: [opened], timeout: 2)
    }

    func testSignOutWhileWaitingDiscardsTap() async {
        let handler = makeHandler()
        let window = makeWindow()
        let sheet = makeWindow()
        window.testSheet = sheet

        let closed = expectation(description: "The original sheet closes")
        let observation = NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification, object: window)
            .receive(on: DispatchQueue.main)
            .first()
            .sink { _ in closed.fulfill() }
        let opened = expectation(description: "Device Activity stays closed after sign-out")
        opened.isInverted = true

        handler.openWhenReady(for: "user", in: window) { opened.fulfill() }
        sync.authState = .inactive
        window.dismissTestSheet()
        await fulfillment(of: [closed, opened], timeout: 1)
        observation.cancel()
    }

    private func makeHandler() -> SyncLoginNotificationClickHandler {
        SyncLoginNotificationClickHandler(featureFlagger: flags, syncService: { [sync] in sync }, windowControllers: WindowControllersManagerMock())
    }

    private func makeWindow() -> NotificationTestWindow {
        let window = NotificationTestWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }
}

private final class NotificationTestWindow: NSWindow {
    var testSheet: NSWindow?
    var minimized = false
    private(set) var wasBroughtForward = false

    override var attachedSheet: NSWindow? { testSheet }
    override var isMiniaturized: Bool { minimized }

    override func deminiaturize(_ sender: Any?) {
        minimized = false
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        wasBroughtForward = true
    }

    func dismissTestSheet() {
        testSheet = nil
        NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: self)
    }
}
