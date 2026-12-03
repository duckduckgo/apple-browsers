//
//  TabSidebarPreferenceTests.swift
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

import Combine
import FeatureFlags_macOS
import Foundation
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
import Testing

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Show tabs in sidebar setting")
final class TabSidebarPreferenceTests {

    private let internalUserDecider = MockInternalUserDecider()
    private lazy var featureFlagger = MockFeatureFlagger(internalUserDecider: internalUserDecider)
    private var cancellables = Set<AnyCancellable>()

    private func makePreferences(keyValueStore: ThrowingKeyValueStoring) -> AppearancePreferences {
        AppearancePreferences(persistor: AppearancePreferencesUserDefaultsPersistor(keyValueStore: keyValueStore),
                              privacyConfigurationManager: MockPrivacyConfigurationManager(),
                              featureFlagger: featureFlagger,
                              aiChatMenuConfig: MockAIChatConfig())
    }

    private func setFlag(_ isOn: Bool) {
        featureFlagger.featuresStub[FeatureFlag.verticalTabs.rawValue] = isOn
    }

    /// Records what `isTabSidebarEnabledPublisher` emits.
    private func record(_ preferences: AppearancePreferences) -> () -> [Bool] {
        var values: [Bool] = []
        preferences.isTabSidebarEnabledPublisher
            .sink { values.append($0) }
            .store(in: &cancellables)
        return { values }
    }

    private func waitForMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @available(macOS 13, *)
    @Test("Is off by default and persists", .timeLimit(.minutes(1)))
    func persists() throws {
        let keyValueStore = try MockKeyValueFileStore()
        let preferences = makePreferences(keyValueStore: keyValueStore)
        #expect(preferences.showTabsInSidebar == false)

        preferences.showTabsInSidebar = true
        preferences.isTabSidebarCompact = true
        preferences.tabSidebarWidth = 300

        let relaunched = makePreferences(keyValueStore: keyValueStore)
        #expect(relaunched.showTabsInSidebar == true)
        #expect(relaunched.isTabSidebarCompact == true)
        #expect(relaunched.tabSidebarWidth == 300)
    }

    @available(macOS 13, *)
    @Test("A sidebar hidden before the icon rail comes back as the rail", .timeLimit(.minutes(1)))
    func migratesHiddenToCompact() throws {
        let keyValueStore = try MockKeyValueFileStore()
        try keyValueStore.set(true, forKey: "tabs.sidebar.is-hidden")
        let preferences = makePreferences(keyValueStore: keyValueStore)
        #expect(preferences.isTabSidebarCompact == true)

        preferences.isTabSidebarCompact = false
        #expect(makePreferences(keyValueStore: keyValueStore).isTabSidebarCompact == false)
    }

    @available(macOS 13, *)
    @Test("Windows get the sidebar only with both the flag and the setting on", .timeLimit(.minutes(1)),
          arguments: [(false, false, false), (false, true, false), (true, false, false), (true, true, true)])
    func gate(isFlagOn: Bool, isSettingOn: Bool, expected: Bool) throws {
        setFlag(isFlagOn)
        let preferences = makePreferences(keyValueStore: try MockKeyValueFileStore())
        preferences.showTabsInSidebar = isSettingOn

        #expect(record(preferences)() == [expected])
        #expect(preferences.isTabSidebarAvailable == isFlagOn)
    }

    @available(macOS 13, *)
    @Test("Flipping the flag while running turns the sidebar on and off", .timeLimit(.minutes(1)))
    func liveFlagFlip() async throws {
        setFlag(false)
        let preferences = makePreferences(keyValueStore: try MockKeyValueFileStore())
        preferences.showTabsInSidebar = true
        let values = record(preferences)

        setFlag(true)
        featureFlagger.triggerUpdate()
        await waitForMainQueue()
        #expect(values() == [false, true])

        setFlag(false)
        featureFlagger.triggerUpdate()
        await waitForMainQueue()
        #expect(values() == [false, true, false])
    }

    @available(macOS 13, *)
    @Test("Turning on internal user mode while running turns the sidebar on", .timeLimit(.minutes(1)))
    func liveInternalUserFlip() async throws {
        setFlag(false)
        let preferences = makePreferences(keyValueStore: try MockKeyValueFileStore())
        preferences.showTabsInSidebar = true
        let values = record(preferences)

        // An internal-only flag turns on with internal mode; the flag updates publisher stays quiet.
        setFlag(true)
        internalUserDecider.isInternalUserSubject.send(true)
        await waitForMainQueue()
        #expect(values() == [false, true])
    }

    @available(macOS 13, *)
    @Test("Flipping the setting while running turns the sidebar on and off", .timeLimit(.minutes(1)))
    func liveSettingFlip() throws {
        setFlag(true)
        let preferences = makePreferences(keyValueStore: try MockKeyValueFileStore())
        let values = record(preferences)

        preferences.showTabsInSidebar = true
        preferences.showTabsInSidebar = false
        #expect(values() == [false, true, false])
    }

    @available(macOS 13, *)
    @Test("The Settings toggle appears and disappears with the flag", .timeLimit(.minutes(1)))
    func settingsToggleFollowsFlag() async throws {
        setFlag(false)
        let preferences = makePreferences(keyValueStore: try MockKeyValueFileStore())
        var changes = 0
        preferences.objectWillChange.sink { changes += 1 }.store(in: &cancellables)

        setFlag(true)
        featureFlagger.triggerUpdate()
        await waitForMainQueue()
        #expect(preferences.isTabSidebarAvailable)
        #expect(changes == 1)
    }
}
