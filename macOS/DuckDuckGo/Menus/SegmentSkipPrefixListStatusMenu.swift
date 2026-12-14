//
//  SegmentSkipPrefixListStatusMenu.swift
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
import SegmentSkipPrefixList

/// Shows the Segment Skip prefix list revision and check times, read again each time the menu opens.
final class SegmentSkipPrefixListStatusMenu: NSMenu, NSMenuDelegate {

    private let manager: SegmentSkipPrefixListManager
    private let revisionItem = NSMenuItem(title: "")
    private let lastCheckAttemptItem = NSMenuItem(title: "")
    private let lastSuccessfulCheckItem = NSMenuItem(title: "")

    init(manager: SegmentSkipPrefixListManager = NSApp.delegateTyped.segmentSkipPrefixList) {
        self.manager = manager
        super.init(title: "Prefix List Status")
        delegate = self
        autoenablesItems = false
        for item in [revisionItem, lastCheckAttemptItem, lastSuccessfulCheckItem] {
            item.isEnabled = false
            addItem(item)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        revisionItem.title = "Revision: \(manager.revision.map(String.init) ?? "No list stored")"
        lastCheckAttemptItem.title = "Last check attempt: …"
        lastSuccessfulCheckItem.title = "Last successful check: …"
        Task { @MainActor [weak self, manager] in
            let lastCheckAttempt = await manager.lastCheckAttemptDate
            let lastSuccessfulCheck = await manager.lastSuccessfulCheckDate
            self?.lastCheckAttemptItem.title = "Last check attempt: \(Self.format(lastCheckAttempt))"
            self?.lastSuccessfulCheckItem.title = "Last successful check: \(Self.format(lastSuccessfulCheck))"
        }
    }

    private static func format(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .standard) ?? "Never"
    }
}
