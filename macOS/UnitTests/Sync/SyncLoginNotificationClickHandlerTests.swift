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
    private let sync = MockDDGSyncing(authState: .active, scheduler: CapturingScheduler(), isSyncInProgress: false)
    private let flags = MockSyncFeatureFlagger()

    override func setUp() {
        flags.isFeatureOn[FeatureFlag.syncLoginAuditLog.rawValue] = true
        sync.account = SyncAccount(deviceId: "device", deviceName: "", deviceType: "", userId: "user",
                                   primaryKey: Data(), secretKey: Data(), token: nil, state: .active)
    }

    func testOpensImmediatelyWhenWindowHasNoSheet() {
        let handler = makeHandler()
        let window = makeWindow()
        defer { window.close() }

        var opened = false
        handler.openWhenReady(for: "user", in: window) { opened = true }

        XCTAssertTrue(opened)
    }

    func testRestoresOnlyTargetWhenAllWindowsAreMinimized() async {
        let handler = makeHandler()
        let otherWindow = makeWindow()
        let targetWindow = makeWindow()
        defer {
            targetWindow.close()
            otherWindow.close()
        }

        let windows = [otherWindow, targetWindow]
        let minimized = windows.map {
            expectation(forNotification: NSWindow.didMiniaturizeNotification, object: $0)
        }
        for window in windows {
            window.orderFront(nil)
            window.miniaturize(nil)
        }
        await fulfillment(of: minimized, timeout: 3)
        XCTAssertTrue(otherWindow.isMiniaturized)
        XCTAssertTrue(targetWindow.isMiniaturized)

        let restored = expectation(forNotification: NSWindow.didDeminiaturizeNotification, object: targetWindow)
        var opened = false
        handler.openWhenReady(for: "user", in: targetWindow) { opened = true }

        await fulfillment(of: [restored], timeout: 3)
        XCTAssertTrue(opened)
        XCTAssertFalse(targetWindow.isMiniaturized)
        XCTAssertTrue(targetWindow.isVisible)
        XCTAssertTrue(otherWindow.isMiniaturized)
    }

    func testWaitsForCurrentSheetToClose() async {
        let handler = makeHandler()
        let window = makeWindow()
        let sheet = makeWindow()
        defer { window.close() }
        window.beginSheet(sheet, completionHandler: nil)

        let opened = expectation(description: "Device Activity opens after the existing sheet closes")
        handler.openWhenReady(for: "user", in: window) {
            XCTAssertNil(window.attachedSheet)
            opened.fulfill()
        }
        XCTAssertTrue(window.attachedSheet === sheet)
        window.endSheet(sheet)
        await fulfillment(of: [opened], timeout: 2)
    }

    func testSignOutWhileWaitingDiscardsTap() async {
        let handler = makeHandler()
        let window = makeWindow()
        let sheet = makeWindow()
        defer { window.close() }
        window.beginSheet(sheet, completionHandler: nil)

        let closed = expectation(description: "The original sheet closes")
        let observation = NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification, object: window)
            .receive(on: DispatchQueue.main)
            .first()
            .sink { _ in closed.fulfill() }
        let opened = expectation(description: "Device Activity stays closed after sign-out")
        opened.isInverted = true

        handler.openWhenReady(for: "user", in: window) { opened.fulfill() }
        sync.authState = .inactive
        window.endSheet(sheet)
        await fulfillment(of: [closed, opened], timeout: 1)
        observation.cancel()
    }

    private func makeHandler() -> SyncLoginNotificationClickHandler {
        SyncLoginNotificationClickHandler(featureFlagger: flags, syncService: { [sync] in sync }, windowControllers: WindowControllersManagerMock())
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }
}
