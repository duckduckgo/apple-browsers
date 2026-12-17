//
//  AIChatSummarizer.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import Foundation
import PixelKit
import PrivacyConfig

/// This struct represents an object that's consumed by `AIChatSummarizing` protocol and used to perform text summarization.
struct AIChatTextSummarizationRequest: Equatable {
    /// The text to be summarized
    let text: String

    /// The URL of the website where the summarized text was selected
    let websiteURL: URL?

    /// The title of the website where the summarized text was selected
    let websiteTitle: String?

    /// The source of the summarize action
    let source: AIChatSelectionActionSource

    /// Sent instead of Duck.ai's summarize tool while `aiChatSidebarSkills` is on. `nil` for the context menu item and
    /// the shortcut, which send the skill store's prompt as it stands, without a reply language, as on Windows.
    var prompt: String?
}

/// This protocol describes APIs for summarization in AI Chat.
@MainActor
protocol AIChatSummarizing {

    /// Handle text summarization.
    func summarize(_ request: AIChatTextSummarizationRequest)
}

final class AIChatSummarizer: AIChatSummarizing {

    private let aiChatMenuConfig: AIChatMenuVisibilityConfigurable
    private let aiChatCoordinator: AIChatCoordinating
    private let aiChatTabOpener: AIChatTabOpening
    private let pixelFiring: PixelFiring?
    private let currentPageContextProvider: () -> PageContextProtocol?
    private let featureFlagger: FeatureFlagger
    private let summarizePrompt: () -> String
    private let aiChatConversationSourceHandler: AIChatConversationSourceHandler

    init(
        aiChatMenuConfig: AIChatMenuVisibilityConfigurable,
        aiChatCoordinator: AIChatCoordinating,
        aiChatTabOpener: AIChatTabOpening,
        pixelFiring: PixelFiring?,
        currentPageContextProvider: @escaping () -> PageContextProtocol?,
        featureFlagger: FeatureFlagger,
        summarizePrompt: @escaping () -> String,
        aiChatConversationSourceHandler: AIChatConversationSourceHandler = Application.appDelegate.aiChatConversationSourceHandler
    ) {
        self.aiChatMenuConfig = aiChatMenuConfig
        self.aiChatCoordinator = aiChatCoordinator
        self.aiChatTabOpener = aiChatTabOpener
        self.pixelFiring = pixelFiring
        self.currentPageContextProvider = currentPageContextProvider
        self.featureFlagger = featureFlagger
        self.summarizePrompt = summarizePrompt
        self.aiChatConversationSourceHandler = aiChatConversationSourceHandler
    }

    /// This function performs text summarization for the provided `request`.
    ///
    /// Depending on AI Chat sidebar feature availability and on the sidebar settings,
    /// summarization will happen either in a tab sidebar or in a new tab.
    @MainActor
    func summarize(_ request: AIChatTextSummarizationRequest) {
        guard aiChatMenuConfig.shouldDisplaySummarizationMenuItem else {
            return
        }

        let pageContext = currentPageContextProvider()
        // As on Windows, the flag decides the payload here, so every entry point switches together.
        let prompt = featureFlagger.isFeatureOn(.aiChatSidebarSkills)
            ? AIChatNativePrompt.selectionQueryPrompt(request.prompt ?? summarizePrompt(), text: request.text, url: request.websiteURL, pageContext: pageContext)
            : AIChatNativePrompt.summaryPrompt(request.text, url: request.websiteURL, title: request.websiteTitle)
        pixelFiring?.fire(AIChatPixel.aiChatSummarizeText(source: request.source), frequency: .dailyAndStandard)

        if !aiChatCoordinator.isChatPresentedForCurrentTab() {
            pixelFiring?.fire(
                AIChatPixel.aiChatSidebarOpened(
                    source: .summarization,
                    shouldAutomaticallySendPageContext: aiChatMenuConfig.shouldAutomaticallySendPageContextTelemetryValue,
                    minutesSinceSidebarHidden: aiChatCoordinator.sidebarHiddenAtForCurrentTab()?.minutesSinceNow()
                ),
                frequency: .dailyAndStandard
            )
            aiChatConversationSourceHandler.setData(.contextualSummarize)
        }
        // The selection is what the user asked about — don't also auto-attach the whole page.
        pageContext?.suppressAutoPageContextForSelectionAction()
        aiChatCoordinator.revealChat(for: prompt)
    }
}
