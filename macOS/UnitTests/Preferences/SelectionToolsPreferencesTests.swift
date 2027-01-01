//
//  SelectionToolsPreferencesTests.swift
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

import AIChat
import FeatureFlags_macOS
import Foundation
@_spi(Testing) import PixelKit
import PrivacyConfig
import SwiftUI
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Selection tools settings")
final class SelectionToolsPreferencesTests {

    private let storage = MockAIChatPreferencesStorage()
    private let config = MockAIChatConfig()
    private let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.aiChatSelectionTools.rawValue: true])
    private let pixelKit = PixelKitMock()

    private func makePreferences() -> AIChatPreferences {
        AIChatPreferences(storage: storage,
                          aiChatMenuConfiguration: config,
                          windowControllersManager: WindowControllersManagerMock(),
                          featureFlagger: featureFlagger,
                          selectionToolsPixels: SelectionToolsPixels(pixelFiring: pixelKit))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (flag: true, duckAI: true, shown: true),
        (flag: false, duckAI: true, shown: false),
        (flag: true, duckAI: false, shown: false),
    ])
    func showsTheToggles_OnlyWithTheFlagAndDuckAIOn(flag: Bool, duckAI: Bool, shown: Bool) {
        featureFlagger.featuresStub = flag ? [FeatureFlag.aiChatSelectionTools.rawValue: true] : [:]
        config.shouldDisplayAnyAIChatFeature = duckAI

        #expect(makePreferences().shouldShowSelectionToolsToggles == shown)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func storesTheToggles() {
        let preferences = makePreferences()

        preferences.showSelectionToolsExpanded = false
        preferences.showSelectionTools = false

        #expect(!storage.showSelectionTools)
        #expect(!storage.showSelectionToolsExpanded)
    }

    // "Always hide selection tools" on the toolbar turns the setting off while the pane may be open.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func followsAChangeMadeElsewhere() async {
        let preferences = makePreferences()
        #expect(preferences.showSelectionTools)

        storage.showSelectionTools = false

        let deadline = Date().addingTimeInterval(5)
        while preferences.showSelectionTools, Date() < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(!preferences.showSelectionTools)
        // The toolbar already sent the change.
        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    // MARK: - Pixels

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: ["show", "expanded"])
    func sendsTheChange_WhenTheUserTurnsAToggleOffAndOn(_ setting: String) {
        let toggle = toggle(setting, of: makePreferences())

        toggle.wrappedValue = false
        #expect(!toggle.wrappedValue)
        toggle.wrappedValue = true

        #expect(pixelKit.actualFireCalls.map(\.pixel.name) == Array(repeating: "aichat_selection-tools_setting_changed_macos", count: 2))
        #expect(pixelKit.actualFireCalls.map(\.pixel.parameters) == [["setting": setting, "enabled": "false"], ["setting": setting, "enabled": "true"]])
        #expect(pixelKit.actualFireCalls.map(\.frequency) == [.standard, .standard])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: ["show", "expanded"])
    func sendsNothing_ForTheValueAToggleAlreadyHas(_ setting: String) {
        let toggle = toggle(setting, of: makePreferences())
        #expect(toggle.wrappedValue)

        toggle.wrappedValue = true

        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    private func toggle(_ setting: String, of preferences: AIChatPreferences) -> Binding<Bool> {
        setting == "show" ? preferences.showSelectionToolsBinding : preferences.showSelectionToolsExpandedBinding
    }
}
