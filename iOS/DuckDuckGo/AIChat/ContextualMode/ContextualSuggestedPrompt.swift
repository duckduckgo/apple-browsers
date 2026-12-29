//
//  ContextualSuggestedPrompt.swift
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

import Foundation

struct ContextualSuggestedPrompt: Equatable, Codable {
    enum Action: Equatable, Codable {
        case submit(prompt: String, imageAttachmentID: UUID? = nil)
        case editImage(attachmentID: UUID)
    }

    let id: String
    let label: String
    let action: Action
    let icon: String?

    var imageAttachmentID: UUID? {
        switch action {
        case .submit(_, let imageAttachmentID): return imageAttachmentID
        case .editImage(let attachmentID): return attachmentID
        }
    }

    init(id: String, label: String, prompt: String, icon: String?, imageAttachmentID: UUID? = nil) {
        self.init(id: id, label: label, action: .submit(prompt: prompt, imageAttachmentID: imageAttachmentID), icon: icon)
    }

    private init(id: String, label: String, action: Action, icon: String?) {
        self.id = id
        self.label = label
        self.action = action
        self.icon = icon
    }

    static func imageSuggestions(for attachmentID: UUID, canEdit: Bool) -> [Self] {
        var suggestions = [
            Self(id: "describe-image",
                 label: UserText.aiChatSuggestionDescribeImageLabel,
                 prompt: UserText.aiChatSuggestionDescribeImagePrompt,
                 icon: nil,
                 imageAttachmentID: attachmentID),
            Self(id: "explain-simply",
                 label: UserText.aiChatSuggestionExplainSimplyLabel,
                 prompt: UserText.aiChatSuggestionExplainSimplyPrompt,
                 icon: nil,
                 imageAttachmentID: attachmentID)
        ]
        if canEdit {
            suggestions.append(Self(id: "edit-image",
                                    label: UserText.aiChatSuggestionEditImageLabel,
                                    action: .editImage(attachmentID: attachmentID),
                                    icon: nil))
        }
        return suggestions
    }
}
