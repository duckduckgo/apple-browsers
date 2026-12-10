//
//  NewSyncedDeviceCardTextTests.swift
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
import Testing
@testable import SyncUI_macOS

@Suite("New Synced Device Card Text")
struct NewSyncedDeviceCardTextTests {
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func duplicateDeviceNamesUseSingularTitleAndAppearOnce() {
        let card = NewSyncedDeviceCardText(events: [
            .init(id: "one", deviceName: "iPad"),
            .init(id: "two", deviceName: "iPad")
        ])
        #expect(card.title == UserText.newSyncedDeviceTitle)
        #expect(card.message == String(format: UserText.newSyncedDevicesMessage, "iPad"))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func distinctDeviceNamesUsePluralTitleAndKeepTheirOrder() {
        let names = ["iPad", "MacBook Air"]
        let card = NewSyncedDeviceCardText(events: names.map { .init(id: $0, deviceName: $0) })
        #expect(card.title == UserText.newSyncedDevicesTitle)
        #expect(card.message == String(format: UserText.newSyncedDevicesMessage, ListFormatter.localizedString(byJoining: names)))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func longDeviceListShowsFirstEightNamesAndRemainingCount() {
        let names = (1...11).map { "Device \($0)" }
        let events = names.map { PendingDeviceActivity(id: $0, deviceName: $0) }
        let card = NewSyncedDeviceCardText(events: events + [.init(id: "repeat", deviceName: names[0])])
        let displayedNames = Array(names.prefix(8)) + [String(format: UserText.newSyncedDevicesMore, 3)]
        let expected = String(format: UserText.newSyncedDevicesMessage, ListFormatter.localizedString(byJoining: displayedNames))
        #expect(card.title == UserText.newSyncedDevicesTitle)
        #expect(card.message == expected)
    }
}
