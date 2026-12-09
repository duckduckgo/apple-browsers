//
//  ManagementViewTests.swift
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

import CoreGraphics
import SnapshotTestingSupport
import Testing
@testable import SyncUI_macOS

@MainActor
@Suite("Management View Tests")
final class ManagementViewTests {

    private let currentDevice = SyncDevice(kind: .current, name: "This Mac", id: "mac")
    private let otherDevice = SyncDevice(kind: .tablet, name: "iPad", id: "ipad")

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func emptyListDoesNotIdentifyCurrentDevice() {
        let model = PreviewManagementViewModel(isSyncEnabled: true, devices: [])
        #expect(!model.isOnlyCurrentDevice)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func currentDeviceAloneIsOnlyCurrentDevice() {
        let model = PreviewManagementViewModel(isSyncEnabled: true, devices: [currentDevice])
        #expect(model.isOnlyCurrentDevice)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func anotherDeviceAloneIsNotOnlyCurrentDevice() {
        let model = PreviewManagementViewModel(isSyncEnabled: true, devices: [otherDevice])
        #expect(!model.isOnlyCurrentDevice)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func multipleDevicesAreNotOnlyCurrentDevice() {
        let model = PreviewManagementViewModel(isSyncEnabled: true, devices: [currentDevice, otherDevice])
        #expect(!model.isOnlyCurrentDevice)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testManagementViewSnapshots() {
        assertImageSnapshots(
            ManagementView_Previews.snapshots,
            size: .intrinsicContentSize
        )
    }
}
