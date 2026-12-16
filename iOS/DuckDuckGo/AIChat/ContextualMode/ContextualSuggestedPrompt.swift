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
    let id: String
    let label: String
    let prompt: String
    let icon: String?
    let imageAttachmentID: UUID?

    init(id: String, label: String, prompt: String, icon: String?, imageAttachmentID: UUID? = nil) {
        self.id = id
        self.label = label
        self.prompt = prompt
        self.icon = icon
        self.imageAttachmentID = imageAttachmentID
    }

    static func imageSuggestions(for attachmentID: UUID) -> [Self] {
        [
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
    }
}
