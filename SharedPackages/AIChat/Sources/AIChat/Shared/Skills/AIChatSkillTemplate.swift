//
//  AIChatSkillTemplate.swift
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

/// Fills the `{language}` and `{tone}` placeholders a skill prompt may carry.
public enum AIChatSkillTemplate {

    private static let languagePlaceholder = "{language}"
    private static let tonePlaceholder = "{tone}"

    public static func hasLanguage(_ prompt: String) -> Bool {
        prompt.contains(languagePlaceholder)
    }

    public static func hasTone(_ prompt: String) -> Bool {
        prompt.contains(tonePlaceholder)
    }

    /// Lowercased so the tone reads as part of the sentence: "in a professional tone".
    public static func applyingTone(_ tone: String, to prompt: String) -> String {
        prompt.replacingOccurrences(of: tonePlaceholder, with: tone.lowercased())
    }

    /// Names the language in itself, such as "français" for `fr-CA`.
    public static func applyingLanguage(_ languageTag: String, to prompt: String) -> String {
        guard hasLanguage(prompt) else { return prompt }
        return prompt.replacingOccurrences(of: languagePlaceholder, with: nativeName(of: languageTag))
    }

    private static func nativeName(of languageTag: String) -> String {
        let subtag = languageTag.trimmingCharacters(in: .whitespaces).lowercased()
            .split(separator: "-", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard !subtag.isEmpty else { return subtag }
        // Falls back to the tag so the prompt still reads when Foundation doesn't know the language.
        return Locale(identifier: subtag).localizedString(forLanguageCode: subtag) ?? subtag
    }
}
