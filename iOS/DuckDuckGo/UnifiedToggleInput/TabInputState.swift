//
//  TabInputState.swift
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

import AIChat

typealias TabUID = String

struct TabInputState: Equatable {
    var text: String
    var toggleMode: TextEntryMode
    var attachments: [UnifiedToggleInputAttachment]
    /// The user's own pick on this tab.
    var selectedModelID: String?
    /// A model this chat moved to without the user picking it, such as for a new chat hint. It wins over
    /// `selectedModelID` until the chat changes, and is never copied into the last-used defaults.
    var chatOnlyModelID: String?
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
    /// Driven by FE `hideChatInput` / `showChatInput` user-script messages. Persisted per tab
    /// because FE does not re-emit when the user returns to a tab already in voice mode.
    var aiChatInputBoxVisibility: AIChatInputBoxVisibility
    /// True while the voice surface is on screen (FE `voiceModeOpened`/`voiceModeClosed` paint events).
    /// Persisted per tab because FE doesn't re-emit when returning to a tab already in voice mode.
    var isVoiceSessionActive: Bool
    /// Recovery `showModelPicker` pin: keeps the model chip visible mid-chat until prompt submit.
    /// Used when the user has lost access to the selected model.
    var isModelPickerForcedVisible: Bool
    /// Driven by FE `voiceInChatAvailability`; `nil` until the page says. Persisted per tab because
    /// FE re-sends it only on a change or when the page becomes visible again.
    var voiceInChatAvailability: AIChatVoiceInChatAvailability?

    init(
        text: String = "",
        toggleMode: TextEntryMode = .search,
        attachments: [UnifiedToggleInputAttachment] = [],
        selectedModelID: String? = nil,
        chatOnlyModelID: String? = nil,
        selectedReasoningMode: AIChatReasoningMode? = nil,
        selectedTool: AIChatRAGTool? = nil,
        aiChatInputBoxVisibility: AIChatInputBoxVisibility = .unknown,
        isVoiceSessionActive: Bool = false,
        isModelPickerForcedVisible: Bool = false,
        voiceInChatAvailability: AIChatVoiceInChatAvailability? = nil
    ) {
        self.text = text
        self.toggleMode = toggleMode
        self.attachments = attachments
        self.selectedModelID = selectedModelID
        self.chatOnlyModelID = chatOnlyModelID
        self.selectedReasoningMode = selectedReasoningMode
        self.selectedTool = selectedTool
        self.aiChatInputBoxVisibility = aiChatInputBoxVisibility
        self.isVoiceSessionActive = isVoiceSessionActive
        self.isModelPickerForcedVisible = isModelPickerForcedVisible
        self.voiceInChatAvailability = voiceInChatAvailability
    }

    static func == (lhs: TabInputState, rhs: TabInputState) -> Bool {
        lhs.text == rhs.text
            && lhs.toggleMode == rhs.toggleMode
            && lhs.attachments.map(\.id) == rhs.attachments.map(\.id)
            && lhs.selectedModelID == rhs.selectedModelID
            && lhs.chatOnlyModelID == rhs.chatOnlyModelID
            && lhs.selectedReasoningMode == rhs.selectedReasoningMode
            && lhs.selectedTool == rhs.selectedTool
            && lhs.aiChatInputBoxVisibility == rhs.aiChatInputBoxVisibility
            && lhs.isVoiceSessionActive == rhs.isVoiceSessionActive
            && lhs.isModelPickerForcedVisible == rhs.isModelPickerForcedVisible
            && lhs.voiceInChatAvailability == rhs.voiceInChatAvailability
    }

    /// The in-progress composition: what the user is drafting, as opposed to restored/ambient state.
    mutating func clearDraft() {
        text = ""
        attachments = []
        selectedTool = nil
    }

    mutating func startNewChat(on pick: UTIModelSelection) {
        selectedModelID = pick.modelID
        selectedReasoningMode = pick.reasoningMode
    }

    /// Compact, privacy-aware description for debug logs. Reports text length and
    /// attachment count rather than the values themselves so user prompts and image
    /// data don't end up in `os_log` output.
    var summary: String {
        let mode = toggleMode.rawValue
        let textLen = text.count
        let attachments = self.attachments.count
        let model = chatOnlyModelID.map { "\($0) (chat only)" } ?? selectedModelID ?? "nil"
        let reasoning = selectedReasoningMode?.rawValue ?? "nil"
        let tool = selectedTool?.rawValue ?? "nil"
        return "mode=\(mode) text.count=\(textLen) attachments=\(attachments) model=\(model) reasoning=\(reasoning) tool=\(tool) inputBox=\(aiChatInputBoxVisibility.rawValue) voice=\(isVoiceSessionActive) modelPickerPin=\(isModelPickerForcedVisible) voiceInChat=\(voiceInChatSummary)"
    }
}

private extension TabInputState {
    var voiceInChatSummary: String {
        switch voiceInChatAvailability {
        case nil: return "unknown"
        case .available: return "available"
        case .unavailable(let reason): return "unavailable(\(reason.rawValue))"
        }
    }
}

/// What a Duck.ai chat's state contributes to the input's placeholder.
struct AIChatPlaceholderState: Equatable {
    enum ImageMode {
        case none
        case create
        case edit
        case attachedImage
        case attachedFile
    }

    let hasSubmittedPrompt: Bool
    let imageMode: ImageMode

    static let newChat = AIChatPlaceholderState(hasSubmittedPrompt: false, imageMode: .none)
}
