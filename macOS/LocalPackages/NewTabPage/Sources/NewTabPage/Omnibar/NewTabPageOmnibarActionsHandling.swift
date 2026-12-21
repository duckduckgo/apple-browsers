//
//  NewTabPageOmnibarActionsHandling.swift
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

import AppKit

public protocol NewTabPageOmnibarActionsHandling: AnyObject {

    @MainActor
    func submitSearch(_ term: String, target: NewTabPageDataModel.OpenTarget)

    @MainActor
    func openSuggestion(_ suggestion: NewTabPageDataModel.Suggestion, target: NewTabPageDataModel.OpenTarget)

    @MainActor
    func submitChat(_ chat: String,
                    target: NewTabPageDataModel.OpenTarget,
                    modelId: String?,
                    images: [NewTabPageDataModel.SubmitChatImage]?,
                    mode: String?,
                    toolChoice: [String]?,
                    reasoningEffort: String?,
                    pageContexts: [NewTabPageDataModel.OmnibarPageContext]?,
                    files: [NewTabPageDataModel.OmnibarPromptFile]?,
                    textPasted: [NewTabPageDataModel.OmnibarPromptPastedText]?,
                    aiTermsAccepted: Bool)

    /// Called alongside `submitChat` when the prompt came from a suggested-prompt chip.
    @MainActor
    func suggestedPromptSubmitted(promptId: String)

    @MainActor
    func openAiChat(_ chatId: String, isPinned: Bool, trigger: NewTabPageDataModel.OpenAiChatTrigger, target: NewTabPageDataModel.OpenTarget)

    @MainActor
    func viewAllAiChats(target: NewTabPageDataModel.OpenTarget)

    /// Shows the delete-confirmation dialog and, on confirm, starts deletion (may finish in the
    /// background). Returns the user's choice.
    @MainActor
    func confirmDeleteAiChat(chatId: String, title: String, sourceWindow: NSWindow?) async -> Bool

    /// Removes a history-based suggestion identified by its exact URL. Fire-and-forget.
    @MainActor
    func removeSuggestion(_ url: String)

    /// Opens the Duck.ai Customize Responses modal from the NTP omnibar Tools menu.
    @MainActor
    func openCustomizeResponses()

    /// Persists whether the stored response customization is applied (from the row's toggle).
    @MainActor
    func setCustomizeResponsesActive(_ active: Bool)

    /// Opens Duck.ai's Privacy Policy and Terms of Service, linked from the terms disclaimer.
    @MainActor
    func openPrivacyTerms()

    /// Opens the attachment privacy help page in a new tab, leaving the staged attachment alone.
    @MainActor
    func openAttachmentPrivacyLearnMore(kind: NewTabPageDataModel.OmnibarAttachmentPrivacyKind)

    /// The page showed an attachment error in its drawer. Native fires the pixel with the values as sent.
    @MainActor
    func attachmentErrorShown(error: String, reason: String)

}
