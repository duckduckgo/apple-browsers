//
//  AIChatSkillLabels.swift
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

/// The bundled skills' labels in the app's language. The skill files only give them in English.
enum AIChatSkillLabels {

    static func localizedLabel(forSkillNamed name: String) -> String? {
        switch name {
        case "add-comments-selection":
            return NSLocalizedString("aichat.skill.label.add-comments-selection", bundle: Bundle.module, value: "Add Comments",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it adds comments to selected code. Keep it short, one or two words, in title case where the language uses it")
        case "answer-selection":
            return NSLocalizedString("aichat.skill.label.answer-selection", bundle: Bundle.module, value: "Answer",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it answers a selected question. Keep it short, one or two words, in title case where the language uses it")
        case "change-tone-selection":
            return NSLocalizedString("aichat.skill.label.change-tone-selection", bundle: Bundle.module, value: "Tone",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it rewrites selected text in a chosen tone, such as professional or casual. Keep it short, one or two words, in title case where the language uses it")
        case "define-selection":
            return NSLocalizedString("aichat.skill.label.define-selection", bundle: Bundle.module, value: "Define",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it defines a selected word. Keep it short, one or two words, in title case where the language uses it")
        case "explain-code-selection":
            return NSLocalizedString("aichat.skill.label.explain-code-selection", bundle: Bundle.module, value: "Explain Code",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it explains what selected code does. Keep it short, one or two words, in title case where the language uses it")
        case "explain-selection":
            return NSLocalizedString("aichat.skill.label.explain-selection", bundle: Bundle.module, value: "Explain",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it explains selected text in plain language. Keep it short, one or two words, in title case where the language uses it")
        case "find-bugs-selection":
            return NSLocalizedString("aichat.skill.label.find-bugs-selection", bundle: Bundle.module, value: "Find Bugs",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it points out bugs in selected code. Keep it short, one or two words, in title case where the language uses it")
        case "fix-grammar-selection":
            return NSLocalizedString("aichat.skill.label.fix-grammar-selection", bundle: Bundle.module, value: "Fix Grammar",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it fixes the spelling and grammar of selected text. Keep it short, one or two words, in title case where the language uses it")
        case "key-points-selection":
            return NSLocalizedString("aichat.skill.label.key-points-selection", bundle: Bundle.module, value: "Key Points",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it lists the key points of selected text. Keep it short, one or two words, in title case where the language uses it")
        case "reword-selection":
            return NSLocalizedString("aichat.skill.label.reword-selection", bundle: Bundle.module, value: "Reword",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it suggests better words for a selected word. Keep it short, one or two words, in title case where the language uses it")
        case "shorten-selection":
            return NSLocalizedString("aichat.skill.label.shorten-selection", bundle: Bundle.module, value: "Shorten",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it rewrites selected text to be shorter. Keep it short, one or two words, in title case where the language uses it")
        case "summarize-selection":
            return NSLocalizedString("aichat.skill.label.summarize-selection", bundle: Bundle.module, value: "Summarize",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it summarizes selected text. Keep it short, one or two words, in title case where the language uses it")
        case "translate-selection":
            return NSLocalizedString("aichat.skill.label.translate-selection", bundle: Bundle.module, value: "Translate",
                                     comment: "Duck.ai action on text the user selected on a web page, shown in the selection toolbar and the right-click menu: it translates selected text. Keep it short, one or two words, in title case where the language uses it")
        default:
            return nil
        }
    }
}
