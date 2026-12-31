//
//  SelectionActionRanking.swift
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

/// Picks the selection skills that fit a selection, in the order to offer them. The toolbar and the context
/// menu's Duck.ai submenu both offer these.
public enum SelectionActionRanking {

    public typealias Candidate = (skill: AIChatSkill, parameter: SelectionSkillParameter?)

    /// The candidates that fit, in the order given, except that those taking a language lead when the selection is
    /// in another language. Such a skill then runs straight into the user's language, the first of its options;
    /// otherwise it offers its options less the selection's own language, but always the user's.
    public static func rank(_ candidates: [Candidate], facts: SelectionFacts, userLanguage: String) -> [SelectionAction] {
        let userTag = primaryLanguage(userLanguage) ?? "en"
        // Text the page couldn't place is taken to be in the user's language.
        let languageTag = primaryLanguage(facts.language) ?? userTag
        let differentLanguage = facts.selectionType != .code && languageTag != userTag
        let length = trimmedLength(facts.text)

        let fitting = candidates.filter { fits($0.skill, facts: facts, differentLanguage: differentLanguage, length: length) }
        let ordered = differentLanguage
            ? fitting.filter(takesLanguage) + fitting.filter { !takesLanguage($0) }
            : fitting
        return ordered.map { action(for: $0, differentLanguage: differentLanguage, languageTag: languageTag) }
    }

    /// "es-MX" is "es"; `nil` for anything that isn't a language tag.
    public static func primaryLanguage(_ tag: String?) -> String? {
        // Bytes, not characters: "b" with a combining mark is one character that sorts between "a" and "z", and the
        // Kelvin sign lowercases to "k".
        guard let primary = tag?.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first?
            .split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false).first,
              (2...3).contains(primary.utf8.count),
              primary.utf8.allSatisfy({ (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }) else {
            return nil
        }
        return primary.lowercased()
    }

    private static func fits(_ skill: AIChatSkill, facts: SelectionFacts, differentLanguage: Bool, length: Int) -> Bool {
        guard skill.name.lowercased() != SelectionAction.askID else { return false }
        if let types = skill.selectionTypes {
            guard let type = facts.selectionType, types.contains(type) else { return false }
        }
        if let editable = skill.editable, editable != facts.editable {
            return false
        }
        switch skill.condition {
        case nil: break
        case .differentLanguage: guard differentLanguage else { return false }
        case .unrecognized: return false
        }
        if let minLength = skill.minLength, length < minLength {
            return false
        }
        if let maxLength = skill.maxLength, length > maxLength {
            return false
        }
        return true
    }

    private static func takesLanguage(_ candidate: Candidate) -> Bool {
        candidate.parameter?.kind == .language
    }

    private static func action(for candidate: Candidate, differentLanguage: Bool, languageTag: String) -> SelectionAction {
        let name = candidate.skill.name
        guard let parameter = candidate.parameter else {
            return SelectionAction(id: name, options: nil)
        }
        let values = parameter.options.map(\.value)
        switch parameter.kind {
        case .language:
            // Text in another language has one obvious target, the user's own, which the options list first.
            if differentLanguage, let first = values.first {
                return SelectionAction(id: name, options: nil, parameter: first)
            }
            // `languageTag` is how the page is marked, not what the text is in: the user may be reading Chinese on a
            // page marked as English, so their own language always stays.
            return SelectionAction(id: name, options: values.prefix(1) + values.dropFirst().filter { primaryLanguage($0) != languageTag })
        case .choice:
            return SelectionAction(id: name, options: values)
        }
    }

    /// What `minLength` and `maxLength` are measured against: UTF-16 units less ECMAScript whitespace at either end,
    /// as the page measured them when it picked the actions.
    public static func trimmedLength(_ text: String) -> Int {
        let units = Array(text.utf16)
        guard let first = units.firstIndex(where: { !SelectedTextKey.isECMAScriptWhitespace($0) }),
              let last = units.lastIndex(where: { !SelectedTextKey.isECMAScriptWhitespace($0) }) else {
            return 0
        }
        return last - first + 1
    }
}
