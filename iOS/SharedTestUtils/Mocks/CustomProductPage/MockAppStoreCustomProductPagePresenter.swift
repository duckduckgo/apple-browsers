//
//  MockAppStoreCustomProductPagePresenter.swift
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

import UIKit
import AIChat
@testable import DuckDuckGo

final class MockAppStoreCustomProductPagePresenter: UIViewController, AppStoreCustomProductPagePresenter {

    func openAIVoiceChatFromDeepLink(source: AIChatEntryPointSource) {}

    func openAIChat(sharedContentID: UUID, source: AIChatEntryPointSource) {}
    func openAIChatFromDeepLink(chatID: String, source: AIChatEntryPointSource) {}

    func openAIChat(
        source: AIChatEntryPointSource,
        _ query: String?,
        autoSend: Bool,
        payload: Any?,
        flowType: AIChatOnboardingFlowType,
        tools: [AIChatRAGTool]?,
        modelId: String?,
        reasoningEffort: AIChat.AIChatReasoningEffort?,
        attachments: AIChatPromptAttachments,
        reportsNewTab: Bool?,
        forcesNewTab: Bool,
        fromDeepLink: Bool,
        termsAccepted: Bool,
        nativePromptFlow: DuckAIPromptFlowStart?
    ) {}
}
