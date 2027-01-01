//
//  SelectionAction.swift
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

/// What the page reported about a selection, which decides the actions that fit it.
public struct SelectionFacts: Equatable, Sendable {
    /// The selection, without the text the user can't see.
    public let text: String
    /// Whether the selection is in text the user is editing.
    public let editable: Bool
    public let selectionType: SelectionType?
    /// A primary language subtag, such as `es`, or `nil` when the page didn't say.
    public let language: String?

    public init(text: String, editable: Bool, selectionType: SelectionType?, language: String?) {
        self.text = text
        self.editable = editable
        self.selectionType = selectionType
        self.language = language
    }
}

/// A selection skill to offer: with the choices it offers, or the one parameter it runs with straight away.
public struct SelectionAction: Equatable, Sendable {
    /// Ask attaches the selection without a prompt. It's the toolbar's own button rather than a skill.
    public static let askID = "ask"

    public let id: String
    public let options: [String]?
    public let parameter: String?

    public init(id: String, options: [String]?, parameter: String? = nil) {
        self.id = id
        self.options = options
        self.parameter = parameter
    }
}

/// The choices a skill's prompt takes.
public struct SelectionSkillParameter: Equatable, Sendable {

    public enum Kind: Equatable, Sendable {
        /// BCP 47 tags, the user's own first.
        case language
        case choice
    }

    public struct Option: Equatable, Sendable {
        /// Goes into the prompt, so it stays in English.
        public let value: String
        public let label: String

        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    public let kind: Kind
    public let options: [Option]

    public init(kind: Kind, options: [Option]) {
        self.kind = kind
        self.options = options
    }

    /// Offered after the user's own language, which always comes first.
    private static let languageTags = ["en", "es", "fr", "de", "it", "pt", "ja", "zh", "ko"]

    /// Named in `userLanguage`, like the rest of the menu they're shown in.
    public static func languages(userLanguage: String) -> SelectionSkillParameter {
        let userPrimary = SelectionActionRanking.primaryLanguage(userLanguage)
        let namingLocale = Locale(identifier: userLanguage)
        let tags = [userLanguage] + languageTags.filter { $0 != userPrimary }
        return SelectionSkillParameter(kind: .language, options: tags.map {
            Option(value: $0, label: namingLocale.localizedString(forIdentifier: AIChatSkillTemplate.languageAndScript(of: $0)) ?? $0)
        })
    }

    /// English values, since they go into the English prompt, shown with the app's translations.
    public static var tones: SelectionSkillParameter {
        SelectionSkillParameter(kind: .choice, options: [
            Option(value: "Professional", label: NSLocalizedString("aichat.skill.tone.professional", bundle: Bundle.aiChat, value: "Professional",
                                                          comment: "A tone of voice the user can pick for the Duck.ai \"Tone\" action, which rewrites selected text in that tone")),
            Option(value: "Casual", label: NSLocalizedString("aichat.skill.tone.casual", bundle: Bundle.aiChat, value: "Casual",
                                                          comment: "A tone of voice the user can pick for the Duck.ai \"Tone\" action, which rewrites selected text in that tone")),
            Option(value: "Friendly", label: NSLocalizedString("aichat.skill.tone.friendly", bundle: Bundle.aiChat, value: "Friendly",
                                                          comment: "A tone of voice the user can pick for the Duck.ai \"Tone\" action, which rewrites selected text in that tone")),
            Option(value: "Confident", label: NSLocalizedString("aichat.skill.tone.confident", bundle: Bundle.aiChat, value: "Confident",
                                                          comment: "A tone of voice the user can pick for the Duck.ai \"Tone\" action, which rewrites selected text in that tone")),
            Option(value: "Direct", label: NSLocalizedString("aichat.skill.tone.direct", bundle: Bundle.aiChat, value: "Direct",
                                                          comment: "A tone of voice the user can pick for the Duck.ai \"Tone\" action, which rewrites selected text in that tone")),
        ])
    }
}
