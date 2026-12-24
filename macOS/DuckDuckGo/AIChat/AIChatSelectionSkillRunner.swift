//
//  AIChatSelectionSkillRunner.swift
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
import Foundation
import PixelKit

/// Runs a selection skill other than Summarize and Translate, such as Explain or Fix Grammar.
@MainActor
protocol AIChatSelectionSkillRunning {

    /// Submits `prompt` to Duck.ai with `text`, selected on the page at `url`, attached.
    func run(prompt: String, text: String, url: URL?, source: AIChatSelectionActionSource)
}

/// Mirrors `AIChatSummarizer`, with the skill's prompt as a query and the selection in the prompt's selections.
@MainActor
final class AIChatSelectionSkillRunner: AIChatSelectionSkillRunning {

    private let aiChatMenuConfig: AIChatMenuVisibilityConfigurable
    private let aiChatCoordinator: AIChatCoordinating
    private let pixelFiring: PixelFiring?
    private let currentPageContextProvider: () -> PageContextProtocol?
    private let aiChatConversationSourceHandler: AIChatConversationSourceHandler

    init(
        aiChatMenuConfig: AIChatMenuVisibilityConfigurable,
        aiChatCoordinator: AIChatCoordinating,
        pixelFiring: PixelFiring?,
        currentPageContextProvider: @escaping () -> PageContextProtocol?,
        aiChatConversationSourceHandler: AIChatConversationSourceHandler = Application.appDelegate.aiChatConversationSourceHandler
    ) {
        self.aiChatMenuConfig = aiChatMenuConfig
        self.aiChatCoordinator = aiChatCoordinator
        self.pixelFiring = pixelFiring
        self.currentPageContextProvider = currentPageContextProvider
        self.aiChatConversationSourceHandler = aiChatConversationSourceHandler
    }

    // `source` has no pixel yet: the selection tools pixels add one.
    func run(prompt: String, text: String, url: URL?, source: AIChatSelectionActionSource) {
        guard aiChatMenuConfig.shouldDisplayAnyAIChatFeature else {
            return
        }

        let pageContext = currentPageContextProvider()
        let nativePrompt = AIChatNativePrompt.selectionQueryPrompt(prompt, text: text, url: url, pageContext: pageContext)
        if !aiChatCoordinator.isChatPresentedForCurrentTab() {
            pixelFiring?.fire(
                AIChatPixel.aiChatSidebarOpened(
                    source: .selectionSkill,
                    shouldAutomaticallySendPageContext: aiChatMenuConfig.shouldAutomaticallySendPageContextTelemetryValue,
                    minutesSinceSidebarHidden: aiChatCoordinator.sidebarHiddenAtForCurrentTab()?.minutesSinceNow()
                ),
                frequency: .dailyAndStandard
            )
            aiChatConversationSourceHandler.setData(.contextualSelectionSkill)
        }
        // The selection is what the user asked about, so the input must not also auto-attach the page.
        pageContext?.suppressAutoPageContextForSelectionAction()
        aiChatCoordinator.revealChat(for: nativePrompt)
    }
}

extension AIChatNativePrompt {

    /// `prompt` as a query, auto-submitted, with `text`, selected on the page at `url`, attached.
    @MainActor
    static func selectionQueryPrompt(_ prompt: String, text: String, url: URL?, pageContext: PageContextProtocol?) -> AIChatNativePrompt {
        let selection = AIChatSelectionContextAttacher.selectionContext(text: text, url: url)
        return .queryPrompt(prompt, autoSubmit: true, selections: [pageContext?.selectionWithEncodedFavicon(selection) ?? selection])
    }
}
