//
//  AIChatSkillTemplateTests.swift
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
import Testing
@testable import AIChat

struct AIChatSkillTemplateTests {

    // A locale arrives as a full tag; the name comes from its language and script, in that language.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("fr", "français"),
        ("pt-BR", "português"),
        ("EN-us", "English"),
        ("  de-DE  ", "Deutsch"),
        ("zh-Hant-TW", "繁體中文"),
        ("zh-Hans-CN", "简体中文"),
        ("sr-Latn", "srpski (latinica)"),
    ])
    func namesTheLanguageInItself(_ tag: String, _ expected: String) {
        #expect(AIChatSkillTemplate.applyingLanguage(tag, to: "Translate into {language}.") == "Translate into \(expected).")
    }

    // Falling back to the raw subtag leaves a prompt that still reads.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [("zz", "zz"), ("", ""), ("   ", "")])
    func fallsBackToTheRawSubtag_ForALanguageItDoesntKnow(_ tag: String, _ expected: String) {
        #expect(AIChatSkillTemplate.applyingLanguage(tag, to: "{language}") == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func leavesAPromptWithoutThePlaceholderAsWritten() {
        let prompt = "Summarize this page. Mention {other} braces verbatim."

        #expect(AIChatSkillTemplate.applyingLanguage("en-US", to: prompt) == prompt)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func fillsEveryPlaceholder() {
        #expect(AIChatSkillTemplate.applyingLanguage("it", to: "{language}, then {language} again.") == "italiano, then italiano again.")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func lowercasesTheTone_SoItReadsAsPartOfTheSentence() {
        #expect(AIChatSkillTemplate.applyingTone("Professional", to: "Rewrite it in a {tone} tone.") == "Rewrite it in a professional tone.")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("Translate into {language}.", true, false),
        ("Rewrite it in a {tone} tone.", false, true),
        ("Summarize it.", false, false),
    ])
    func reportsWhichParameterAPromptTakes(_ prompt: String, _ hasLanguage: Bool, _ hasTone: Bool) {
        #expect(AIChatSkillTemplate.hasLanguage(prompt) == hasLanguage)
        #expect(AIChatSkillTemplate.hasTone(prompt) == hasTone)
    }
}
