//
//  AIChatPromptSuggestionsPixel.swift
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
import NewTabPage
import PixelKit

enum AIChatPromptSuggestionsPixelSurface: String {
    case addressBar = "address_bar"
    case promptBar = "prompt_bar"
    case newTabPage = "new_tab_page"

    init(_ surface: DuckAIPromptSurface) {
        switch surface {
        case .addressBar: self = .addressBar
        case .promptBar: self = .promptBar
        }
    }
}

/// The prompt suggestion chips' funnel: the row appeared, a chip filled the input, a prompt was sent after it.
enum AIChatPromptSuggestionsPixel: PixelKit.Event {

    typealias ChipSet = NewTabPageDataModel.OmnibarPromptSuggestionSet

    case shown(set: ChipSet, surface: AIChatPromptSuggestionsPixelSurface)
    case clicked(set: ChipSet, chipId: String, surface: AIChatPromptSuggestionsPixelSurface)
    case promptSent(set: ChipSet, chipId: String, surface: AIChatPromptSuggestionsPixelSurface)

    var namePrefix: PixelKitNamePrefix { .none }

    var name: String {
        switch self {
        case .shown: "aichat_prompt_suggestions_shown_macos"
        case .clicked: "aichat_prompt_suggestion_clicked_macos"
        case .promptSent: "aichat_prompt_suggestion_prompt_sent_macos"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .shown(let set, let surface):
            ["set": set.pixelValue, "surface": surface.rawValue]
        case .clicked(let set, let chipId, let surface), .promptSent(let set, let chipId, let surface):
            ["set": set.pixelValue, "chip_id": chipId, "surface": surface.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
}

private extension NewTabPageDataModel.OmnibarPromptSuggestionSet {
    var pixelValue: String {
        switch self {
        case .image: "image"
        case .file: "file"
        case .createImage: "create"
        }
    }
}
