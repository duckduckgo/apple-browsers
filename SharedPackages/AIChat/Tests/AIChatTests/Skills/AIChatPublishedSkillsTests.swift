//
//  AIChatPublishedSkillsTests.swift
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

import Testing
@testable import AIChat

struct AIChatPublishedSkillsTests {

    private static func skill(_ name: String = "a-skill", scope: AIChatSkill.Scope = .page, prompt: String = "Do it.") -> AIChatSkill {
        AIChatSkill(name: name, label: "A", order: 1, scope: scope, prompt: prompt)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("a", true),
        ("summarize-page", true),
        ("a1-b2", true),
        (String(repeating: "a", count: 64), true),
        ("", false),
        (String(repeating: "a", count: 65), false),
        ("1abc", false),
        ("-abc", false),
        ("abc-", false),
        ("a--b", false),
        ("Abc", false),
        ("a_b", false),
        ("a b", false),
        ("é", false),
    ])
    func validatesNames(_ name: String, _ expected: Bool) {
        #expect(AIChatPublishedSkills.isValidName(name) == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func acceptsAnUppercaseASCIIName_BecauseItIsCheckedLowercased() {
        #expect(AIChatPublishedSkills.isEligible(Self.skill("Summarize-Page")))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func rejectsANameThatOnlyLowercasesToASCII() {
        // "K" is the Kelvin sign, which lowercases to an ASCII "k".
        #expect(!AIChatPublishedSkills.isEligible(Self.skill("\u{212A}ey")))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: ["", "  \n\t "])
    func rejectsABlankPrompt(_ prompt: String) {
        #expect(!AIChatPublishedSkills.isEligible(Self.skill(prompt: prompt)))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func capsThePromptAt32KBOfUTF8() {
        let atCap = String(repeating: "a", count: 32_766) + "é"
        let overCap = String(repeating: "a", count: 32_767) + "é"

        #expect(AIChatPublishedSkills.isEligible(Self.skill(prompt: atCap)))
        #expect(!AIChatPublishedSkills.isEligible(Self.skill(prompt: overCap)))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func rejectsOnlySelectionSkillsThatNeedATone() {
        #expect(!AIChatPublishedSkills.isEligible(Self.skill(scope: .selection, prompt: "Rewrite in a {tone} tone.")))
        #expect(AIChatPublishedSkills.isEligible(Self.skill(scope: .page, prompt: "Rewrite in a {tone} tone.")))
        #expect(AIChatPublishedSkills.isEligible(Self.skill(scope: .selection, prompt: "Translate into {language}.")))
    }
}
