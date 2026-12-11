//
//  SegmentSkipConsentDebugMenu.swift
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
import BrowserServicesKit

/// Shows and sets the raw stored Segment Skip analytics flags, read again each time the menu opens.
final class SegmentSkipConsentDebugMenu: NSMenu, NSMenuDelegate {

    private let preferences: SegmentSkipPreferences
    private let analyticsItem = NSMenuItem(title: "")
    private let disclosureItem = NSMenuItem(title: "")

    init(preferences: SegmentSkipPreferences = NSApp.delegateTyped.segmentSkipPreferences) {
        self.preferences = preferences
        super.init(title: "Analytics Consent")
        delegate = self
        analyticsItem.submenu = makeSubmenu(for: \.analyticsEnabled)
        disclosureItem.submenu = makeSubmenu(for: \.shouldHideDisclosure)
        addItem(analyticsItem)
        addItem(disclosureItem)
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        analyticsItem.title = "segmentSkipAnalyticsEnabled: \(Self.format(preferences.analyticsEnabled))"
        disclosureItem.title = "shouldHideDisclosure: \(Self.format(preferences.shouldHideDisclosure))"
    }

    private func makeSubmenu(for keyPath: ReferenceWritableKeyPath<SegmentSkipPreferences, Bool?>) -> NSMenu {
        let menu = NSMenu()
        for (title, value) in [("Set to `true`", true), ("Set to `false`", false), ("Reset (delete key)", nil)] as [(String, Bool?)] {
            let item = NSMenuItem(title: title, action: #selector(setValue(_:)), target: self)
            item.representedObject = { [preferences] in preferences[keyPath: keyPath] = value }
            menu.addItem(item)
        }
        return menu
    }

    @objc private func setValue(_ sender: NSMenuItem) {
        (sender.representedObject as? () -> Void)?()
    }

    private static func format(_ value: Bool?) -> String {
        value.map(String.init) ?? "nil"
    }
}
