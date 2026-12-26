//
//  AIChatImportActionTests.swift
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
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Duck.ai chat import action")
struct AIChatImportActionTests {

    private let windowControllersManager = WindowControllersManagerMock()
    private let featureFlagger = MockFeatureFlagger()
    private let aiChatConfig = MockAIChatConfig()
    private let pixels = PixelKitMock()

    private func makeAction() -> AIChatImportAction {
        let tabOpener = AIChatTabOpener(promptHandler: AIChatPromptHandler.shared,
                                        aiChatTabManaging: windowControllersManager,
                                        entryPointReporter: AIChatEntryPointReporter(sourceHandler: AIChatConversationSourceHandler(), pixelFiring: nil))
        return AIChatImportAction(featureFlagger: featureFlagger,
                                  aiChatMenuConfiguration: aiChatConfig,
                                  remoteSettings: MockRemoteAISettings(aiChatURL: URL(string: "https://duck.ai/chat?duckai=2")!),
                                  tabOpener: tabOpener,
                                  pixelFiring: pixels)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("https://duck.ai/chat?duckai=2", "https://duck.ai/import"),
        ("https://duck.ai", "https://duck.ai/import"),
        ("https://dev.duck.ai:8443/chat?duckai=2#new", "https://dev.duck.ai:8443/import"),
        ("http://localhost:3000/", "http://localhost:3000/import"),
        ("https://duckduckgo.com/?q=DuckDuckGo+AI+Chat&ia=chat&duckai=2", "https://duck.ai/import")
    ])
    func importURLIsImportOnTheConfiguredDuckAIHost(aiChatURL: String, expected: String) throws {
        #expect(AIChatImportAction.importURL(from: try #require(URL(string: aiChatURL))) == URL(string: expected))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func whenFlagAndDuckAIAreOn_OpensTheImportInANewSelectedTabOfTheConfiguredDuckAI() {
        featureFlagger.featuresStub = [FeatureFlag.aiChatImport.rawValue: true]
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        let action = makeAction()

        #expect(action.isAvailable)
        action.open(from: .mainMenu)

        #expect(windowControllersManager.openAIChatCalls == [
            .init(url: URL(string: "https://duck.ai/import")!, behavior: .newTab(selected: true), hasPrompt: false)
        ])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [(false, true), (true, false), (false, false)])
    func whenFlagOrDuckAIIsOff_IsUnavailableAndOpensNothing(isFlagOn: Bool, isDuckAIOn: Bool) {
        featureFlagger.featuresStub = [FeatureFlag.aiChatImport.rawValue: isFlagOn]
        aiChatConfig.shouldDisplayAnyAIChatFeature = isDuckAIOn
        let action = makeAction()

        #expect(!action.isAvailable)
        action.open(from: .mainMenu)

        #expect(windowControllersManager.openAIChatCalls.isEmpty)
        #expect(pixels.actualFireCalls.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func followsTheFlagWhenItChangesWhileTheAppRuns() {
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        let action = makeAction()
        #expect(!action.isAvailable)

        featureFlagger.featuresStub = [FeatureFlag.aiChatImport.rawValue: true]
        #expect(action.isAvailable)

        featureFlagger.featuresStub = [FeatureFlag.aiChatImport.rawValue: false]
        #expect(!action.isAvailable)
        action.open(from: .moreOptionsMenu)
        #expect(windowControllersManager.openAIChatCalls.isEmpty)
        #expect(pixels.actualFireCalls.isEmpty)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (AIChatImportEntryPoint.mainMenu, "main_menu"),
        (AIChatImportEntryPoint.moreOptionsMenu, "more_options_menu"),
        (AIChatImportEntryPoint.settings, "settings")
    ])
    func eachOpenReportsOneStartForItsEntryPoint(entryPoint: AIChatImportEntryPoint, expectedValue: String) {
        featureFlagger.featuresStub = [FeatureFlag.aiChatImport.rawValue: true]
        aiChatConfig.shouldDisplayAnyAIChatFeature = true
        let action = makeAction()

        action.open(from: entryPoint)
        action.open(from: entryPoint)

        #expect(pixels.actualFireCalls.map(\.pixel.name) == ["aichat_import_started_macos", "aichat_import_started_macos"])
        #expect(pixels.actualFireCalls.map { $0.pixel.parameters?["entry_point"] } == [expectedValue, expectedValue])
        #expect(pixels.actualFireCalls.map(\.frequency) == [.dailyAndCount, .dailyAndCount])
    }
}
