//
//  MockNewTabPageOmnibarActionsHandler.swift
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
import NewTabPage

final class MockNewTabPageOmnibarActionsHandler: NewTabPageOmnibarActionsHandling {
    var submitSearchHandler: ((String, NewTabPageDataModel.OpenTarget) -> Void)?
    var openSuggestionHandler: ((NewTabPageDataModel.Suggestion, NewTabPageDataModel.OpenTarget) -> Void)?
    var submitChatHandler: ((String, NewTabPageDataModel.OpenTarget, String?, [NewTabPageDataModel.SubmitChatImage]?, String?, [String]?, String?, [NewTabPageDataModel.OmnibarPageContext]?, [NewTabPageDataModel.OmnibarPromptFile]?) -> Void)?
    var openAiChatHandler: ((String, Bool, NewTabPageDataModel.OpenAiChatTrigger, NewTabPageDataModel.OpenTarget) -> Void)?
    var confirmDeleteAiChatHandler: ((String, String, NSWindow?) async -> Bool)?
    var removeSuggestionHandler: ((String) -> Void)?
    var openCustomizeResponsesHandler: (() -> Void)?
    var setCustomizeResponsesActiveHandler: ((Bool) -> Void)?
    var openPrivacyTermsHandler: (() -> Void)?
    private(set) var lastSubmitChatAiTermsAccepted: Bool?
    private(set) var lastSubmitChatTextPasted: [NewTabPageDataModel.OmnibarPromptPastedText]?
    private(set) var openAttachmentPrivacyLearnMoreKinds: [NewTabPageDataModel.OmnibarAttachmentPrivacyKind] = []
    private(set) var suggestedPromptSubmittedIds: [String] = []
    private(set) var attachmentErrorsShown: [(error: String, reason: String)] = []

    @MainActor
    func attachmentErrorShown(error: String, reason: String) {
        attachmentErrorsShown.append((error, reason))
    }

    @MainActor
    func submitSearch(_ term: String, target: NewTabPageDataModel.OpenTarget) {
        submitSearchHandler?(term, target)
    }

    @MainActor
    func openSuggestion(_ suggestion: NewTabPageDataModel.Suggestion, target: NewTabPageDataModel.OpenTarget) {
        openSuggestionHandler?(suggestion, target)
    }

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
                    aiTermsAccepted: Bool) {
        lastSubmitChatAiTermsAccepted = aiTermsAccepted
        lastSubmitChatTextPasted = textPasted
        submitChatHandler?(chat, target, modelId, images, mode, toolChoice, reasoningEffort, pageContexts, files)
    }

    @MainActor
    func suggestedPromptSubmitted(promptId: String) {
        suggestedPromptSubmittedIds.append(promptId)
    }

    @MainActor
    func openAiChat(_ chatId: String, isPinned: Bool, trigger: NewTabPageDataModel.OpenAiChatTrigger, target: NewTabPageDataModel.OpenTarget) {
        openAiChatHandler?(chatId, isPinned, trigger, target)
    }

    @MainActor
    func viewAllAiChats(target: NewTabPage.NewTabPageDataModel.OpenTarget) {

    }

    @MainActor
    func confirmDeleteAiChat(chatId: String, title: String, sourceWindow: NSWindow?) async -> Bool {
        await confirmDeleteAiChatHandler?(chatId, title, sourceWindow) ?? false
    }

    @MainActor
    func removeSuggestion(_ url: String) {
        removeSuggestionHandler?(url)
    }

    @MainActor
    func openCustomizeResponses() {
        openCustomizeResponsesHandler?()
    }

    @MainActor
    func setCustomizeResponsesActive(_ active: Bool) {
        setCustomizeResponsesActiveHandler?(active)
    }

    @MainActor
    func openPrivacyTerms() {
        openPrivacyTermsHandler?()
    }

    @MainActor
    func openAttachmentPrivacyLearnMore(kind: NewTabPageDataModel.OmnibarAttachmentPrivacyKind) {
        openAttachmentPrivacyLearnMoreKinds.append(kind)
    }
}
