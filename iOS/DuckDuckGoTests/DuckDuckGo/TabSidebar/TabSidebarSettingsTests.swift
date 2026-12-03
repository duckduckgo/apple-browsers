//
//  TabSidebarSettingsTests.swift
//  DuckDuckGo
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
@testable import DuckDuckGo
@testable import FeatureFlags_iOS

@MainActor
@Suite("Tab sidebar settings", .serialized)
final class TabSidebarSettingsTests {

    private static let keys = ["com_duckduckgo_ios_showsTabsInSidebar", "com_duckduckgo_ios_tabSidebarPresentation"]

    init() {
        Self.keys.forEach { UserDefaults.app.removeObject(forKey: $0) }
    }

    deinit {
        Self.keys.forEach { UserDefaults.app.removeObject(forKey: $0) }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Off and expanded until the user changes them", .timeLimit(.minutes(1)))
    func defaults() {
        let settings = AppUserDefaults()

        #expect(!settings.showsTabsInSidebar)
        #expect(settings.tabSidebarPresentation == .expanded)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Both survive a new settings instance", .timeLimit(.minutes(1)))
    func persistence() {
        let writer = AppUserDefaults()
        writer.showsTabsInSidebar = true
        writer.tabSidebarPresentation = .compact

        let reader = AppUserDefaults()
        #expect(reader.showsTabsInSidebar)
        #expect(reader.tabSidebarPresentation == .compact)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each change is announced so the browser applies it at once", .timeLimit(.minutes(1)))
    func notifications() {
        let settings = AppUserDefaults()
        var count = 0
        let observer = NotificationCenter.default.addObserver(forName: AppUserDefaults.Notifications.tabSidebarSettingsChanged,
                                                              object: nil, queue: nil) { _ in count += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }

        settings.showsTabsInSidebar = true
        settings.tabSidebarPresentation = .compact

        #expect(count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The toggle shows only with the flag on, on a device that can be wide enough", .timeLimit(.minutes(1)))
    func settingAvailability() {
        let flagOff = MockFeatureFlagger()
        let flagOn = MockFeatureFlagger(enabledFeatureFlags: [.verticalTabs])

        #expect(!TabSidebarAvailability(featureFlagger: flagOff, canDeviceShowTabSidebar: true).isSettingAvailable)
        #expect(TabSidebarAvailability(featureFlagger: flagOn, canDeviceShowTabSidebar: true).isSettingAvailable)
        #expect(!TabSidebarAvailability(featureFlagger: flagOn, canDeviceShowTabSidebar: false).isSettingAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The sidebar needs the flag and the setting, and follows a flag flip on the next read", .timeLimit(.minutes(1)))
    func preferenceFollowsFlag() {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: [.verticalTabs])
        let settings = AppSettingsMock()
        let availability = TabSidebarAvailability(featureFlagger: flagger, canDeviceShowTabSidebar: true)

        #expect(!availability.prefersTabSidebar(settings))
        settings.showsTabsInSidebar = true
        #expect(availability.prefersTabSidebar(settings))

        flagger.enabledFeatureFlags = []
        #expect(!availability.prefersTabSidebar(settings))
        flagger.enabledFeatureFlags = [.verticalTabs]
        #expect(availability.prefersTabSidebar(settings))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Toggling flips between expanded and compact", .timeLimit(.minutes(1)))
    func toggling() {
        #expect(TabSidebarPresentation.expanded.toggled == .compact)
        #expect(TabSidebarPresentation.compact.toggled == .expanded)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A sidebar hidden before the rail existed comes back as the rail", .timeLimit(.minutes(1)))
    func migratesStoredValues() {
        UserDefaults.app.set("hidden", forKey: "com_duckduckgo_ios_tabSidebarPresentation")
        #expect(AppUserDefaults().tabSidebarPresentation == .compact)
        UserDefaults.app.set("docked", forKey: "com_duckduckgo_ios_tabSidebarPresentation")
        #expect(AppUserDefaults().tabSidebarPresentation == .expanded)
    }
}
