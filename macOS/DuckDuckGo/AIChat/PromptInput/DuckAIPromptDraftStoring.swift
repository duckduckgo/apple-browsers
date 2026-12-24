//
//  DuckAIPromptDraftStoring.swift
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
import Combine
import Foundation

/// Storage for one in-progress Duck.ai prompt: text, selection, tool selection and attachments.
/// Per browser tab in the address bar, one in-memory store in the Prompt Bar.
protocol DuckAIPromptDraftStoring: AnyObject {

    var text: String { get }
    var textPublisher: AnyPublisher<String, Never> { get }

    /// Guards restore paths from overwriting live input with an empty draft.
    var hasUserInteractedWithText: Bool { get }

    var selectionRange: NSRange { get }
    var aiChatToolMode: AIChatToolMode? { get }
    var aiChatAttachments: [AIChatImageAttachment] { get }
    var aiChatTabAttachments: [AIChatTabAttachment] { get }
    var aiChatFileAttachments: [AIChatFileAttachment] { get }
    var aiChatPastedTexts: [AIChatPastedText] { get }

    /// The chip that filled this draft; kept with the draft across tab switches and mode toggles, cleared when the text empties.
    var filledPromptSuggestion: PromptSuggestionRef? { get set }

    /// Insertion-ordered union of image, file, tab and pasted-text attachments — the carousel renders from this.
    var aiChatPanelAttachments: [AIChatPanelAttachment] { get }

    /// Counts clears of the whole draft, so work started before one can tell it must be dropped.
    var resetCount: Int { get }
    var panelAttachmentsPublisher: AnyPublisher<[AIChatPanelAttachment], Never> { get }

    /// Kept in memory only; survives dismissal and navigation, and is cleared only when a prompt is sent.
    var aiChatModelPick: DuckAIModelPick { get }

    func updateText(_ newText: String, markInteraction: Bool)
    func updateSelection(_ range: NSRange)
    func setAIChatToolMode(_ mode: AIChatToolMode?)
    func setAIChatAttachments(_ attachments: [AIChatImageAttachment])
    func setAIChatTabAttachments(_ attachments: [AIChatTabAttachment])
    func setAIChatFileAttachments(_ attachments: [AIChatFileAttachment])
    func setAIChatPastedTexts(_ pastedTexts: [AIChatPastedText])
    func setAIChatModelPick(_ pick: DuckAIModelPick)
}

extension AddressBarSharedTextState: DuckAIPromptDraftStoring {

    var textPublisher: AnyPublisher<String, Never> {
        $text.eraseToAnyPublisher()
    }

    var panelAttachmentsPublisher: AnyPublisher<[AIChatPanelAttachment], Never> {
        $aiChatPanelAttachments.eraseToAnyPublisher()
    }
}
