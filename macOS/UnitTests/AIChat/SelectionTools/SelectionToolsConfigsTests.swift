//
//  SelectionToolsConfigsTests.swift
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
import BrowserServicesKit
import Combine
import FeatureFlags_macOS
import Foundation
import PrivacyConfig
import PrivacyConfigTestsUtils
import Testing
@testable import DuckDuckGo_Privacy_Browser

@Suite("Selection tools configs")
final class SelectionToolsConfigsTests {

    private static let page = URL(string: "https://example.com/article")!

    private let featureFlagger = MockFeatureFlagger()
    private let aiChatConfig = MockAIChatConfig()
    private let preferences = MockAIChatPreferencesStorage()
    private let privacyConfig = MockPrivacyConfiguration()
    private var cancellables = Set<AnyCancellable>()

    init() {
        featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = true
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        aiChatConfig.shouldDisplaySelectionContextMenuItem = true
    }

    private func makeConfigs() -> SelectionToolsConfigs {
        SelectionToolsConfigs(featureFlagger: featureFlagger,
                              aiChatMenuConfiguration: aiChatConfig,
                              preferences: preferences,
                              privacyConfigurationManager: MockPrivacyConfigurationManager(privacyConfig: privacyConfig),
                              skillActions: SelectionSkillActions(skills: [], aiChatMenuConfiguration: aiChatConfig, userLanguage: { "en-US" }))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (false, true, true, SelectionToolsAvailability.unavailable),
        (true, false, true, .unavailable),
        (false, false, true, .unavailable),
        (true, true, false, .contextMenuOnly),
        (true, true, true, .toolbar),
    ])
    func followsTheFlagDuckAIAndTheUsersSetting(_ flag: Bool, _ duckAI: Bool, _ showToolbar: Bool, _ expected: SelectionToolsAvailability) {
        featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = flag
        aiChatConfig.shouldDisplayAnyAIChatFeature = duckAI
        preferences.showSelectionTools = showToolbar

        let configs = makeConfigs()

        #expect(configs.availability == expected)
        #expect(configs.config(for: Self.page).availability == expected)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        "https://duck.ai/chat",
        "https://duckduckgo.com/?q=ducks",
        "https://spreadprivacy.duckduckgo.com/",
        "https://DUCK.AI/",
    ])
    func offersNothingOnDuckDuckGosOwnSites(_ url: String) {
        #expect(makeConfigs().config(for: URL(string: url)!) == .unavailable)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTheToolsOnOtherSitesAndWithoutAPage() {
        let configs = makeConfigs()

        #expect(configs.availability(for: URL(string: "https://notduckduckgo.com/")!) == .toolbar)
        #expect(configs.availability(for: nil) == .toolbar)
    }

    /// Lets main-queue deliveries queued so far run.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }

    // Changes while the app runs reach the pages and the script rebuild, once each.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    @MainActor
    func publishesTheAvailabilityAndEachChange() async {
        let configs = makeConfigs()
        var published: [SelectionToolsAvailability] = []
        configs.availabilityPublisher.sink { published.append($0) }.store(in: &cancellables)

        let changes: [() -> Void] = [
            { self.preferences.showSelectionTools = false },
            { self.featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = false; self.featureFlagger.triggerUpdate() },
            { self.featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = true; self.featureFlagger.triggerUpdate() },
            { self.aiChatConfig.shouldDisplayAnyAIChatFeature = false; self.aiChatConfig.valuesChangedPublisher.send() },
            { self.aiChatConfig.shouldDisplayAnyAIChatFeature = true; self.aiChatConfig.valuesChangedPublisher.send() },
            { self.aiChatConfig.valuesChangedPublisher.send() },
            { self.preferences.showSelectionTools = true },
        ]
        for change in changes {
            change()
            await drainMainQueue()
        }

        #expect(published == [.toolbar, .contextMenuOnly, .unavailable, .contextMenuOnly, .unavailable, .contextMenuOnly, .toolbar])
    }

    // Flag updates come from other threads. The value is read and sent on main, in order with the user's toggles, so a
    // late read can't undo the toggle that followed it.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    @MainActor
    func publishesOnTheMainQueue_WhateverThreadTheChangeCameFrom() async {
        let configs = makeConfigs()
        var deliveries: [(availability: SelectionToolsAvailability, onMain: Bool)] = []
        configs.availabilityPublisher.sink { deliveries.append(($0, Thread.isMainThread)) }.store(in: &cancellables)
        let featureFlagger = featureFlagger

        featureFlagger.featuresStub[FeatureFlag.aiChatSelectionTools.rawValue] = false
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                featureFlagger.triggerUpdate()
                continuation.resume()
            }
        }
        await drainMainQueue()

        #expect(deliveries.map(\.availability) == [.toolbar, .unavailable])
        #expect(deliveries.allSatisfy { $0.onMain })
    }

    struct MaxVisibleCase: CustomTestStringConvertible {
        let settings: String
        let expected: Int
        let testDescription: String
    }

    // Anything but a whole number keeps the default; the toolbar always has room for Ask and no more than ten buttons.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        MaxVisibleCase(settings: #"{ "maxVisibleActions": 3 }"#, expected: 3, testDescription: "Set"),
        MaxVisibleCase(settings: #"{ "minChars": 2 }"#, expected: 5, testDescription: "Not set"),
        MaxVisibleCase(settings: #"{ "maxVisibleActions": "three" }"#, expected: 5, testDescription: "Not a number"),
        MaxVisibleCase(settings: #"{ "maxVisibleActions": 2.5 }"#, expected: 5, testDescription: "Not whole"),
        MaxVisibleCase(settings: #"{ "maxVisibleActions": true }"#, expected: 5, testDescription: "A flag"),
        MaxVisibleCase(settings: #"{ "maxVisibleActions": 0 }"#, expected: 1, testDescription: "Too few"),
        MaxVisibleCase(settings: #"{ "maxVisibleActions": 99 }"#, expected: 10, testDescription: "Too many"),
        MaxVisibleCase(settings: #"{}"#, expected: 5, testDescription: "No settings"),
    ])
    func readsMaxVisibleActionsFromTheRemoteSettings(_ testCase: MaxVisibleCase) throws {
        privacyConfig.featureSettings = try #require(try JSONSerialization.jsonObject(with: Data(testCase.settings.utf8)) as? [String: Any])

        #expect(makeConfigs().config(for: Self.page).maxVisibleActions == testCase.expected)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func startsCollapsed_WhenTheExpandedSettingIsOff(_ expanded: Bool) {
        preferences.showSelectionToolsExpanded = expanded

        #expect(makeConfigs().config(for: Self.page).startCollapsed == !expanded)
    }

    // Ask keeps its own setting, so turning it off takes the button off the toolbar.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func offersAsk_OnlyWithItsSetting(_ isOn: Bool) {
        aiChatConfig.shouldDisplaySelectionContextMenuItem = isOn

        #expect(makeConfigs().config(for: Self.page).askAvailable == isOn)
    }
}
