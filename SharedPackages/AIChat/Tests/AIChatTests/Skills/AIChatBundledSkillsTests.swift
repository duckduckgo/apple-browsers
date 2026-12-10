//
//  AIChatBundledSkillsTests.swift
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

struct AIChatBundledSkillsTests {

    struct Expected: CustomTestStringConvertible {
        let name: String
        let label: String
        let icon: String
        let order: Int
        let types: [SelectionType]
        var editable: Bool?
        var minLength: Int?
        var maxLength: Int?

        var testDescription: String { name }
    }

    // As the Windows browser's files give them.
    static let expected: [Expected] = [
        Expected(name: "add-comments-selection", label: "Add Comments", icon: "comment", order: 90016, types: [.code], editable: true),
        Expected(name: "answer-selection", label: "Answer", icon: "answer", order: 90017, types: [.question], editable: false),
        Expected(name: "change-tone-selection", label: "Tone", icon: "tone", order: 90014, types: [.text, .long, .question], editable: true),
        Expected(name: "define-selection", label: "Define", icon: "define", order: 90025, types: [.word]),
        Expected(name: "explain-code-selection", label: "Explain Code", icon: "code", order: 90080, types: [.code]),
        Expected(name: "explain-selection", label: "Explain", icon: "explain", order: 90018, types: [.text, .long, .question], editable: false),
        Expected(name: "find-bugs-selection", label: "Find Bugs", icon: "bug", order: 90090, types: [.code]),
        Expected(name: "fix-grammar-selection", label: "Fix Grammar", icon: "grammar", order: 90011, types: [.word, .text, .long, .question], editable: true),
        Expected(name: "key-points-selection", label: "Key Points", icon: "keypoints", order: 90050, types: [.long], editable: false, minLength: 1500),
        Expected(name: "reword-selection", label: "Reword", icon: "word", order: 90015, types: [.word], editable: true),
        Expected(name: "shorten-selection", label: "Shorten", icon: "shorten", order: 90012, types: [.text, .long], editable: true, minLength: 150),
        Expected(name: "summarize-selection", label: "Summarize", icon: "summarize", order: 90020, types: [.text, .long], minLength: 500, maxLength: 1499),
        Expected(name: "translate-selection", label: "Translate", icon: "translate", order: 90030, types: [.word, .text, .long, .question]),
    ]

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func loadsEveryBundledSelectionSkill_Once() {
        #expect(AIChatBundledSkills.selectionSkills.map(\.name).sorted() == Self.expected.map(\.name))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: expected)
    func readsEachSkillFileAsWindowsDoes(_ expected: Expected) throws {
        let skill = try #require(AIChatBundledSkills.selectionSkills.first { $0.name == expected.name })

        #expect(skill.label == expected.label)
        #expect(skill.icon == expected.icon)
        #expect(skill.order == expected.order)
        #expect(skill.scope == .selection)
        #expect(skill.selectionTypes == expected.types)
        #expect(skill.editable == expected.editable)
        #expect(skill.minLength == expected.minLength)
        #expect(skill.maxLength == expected.maxLength)
        #expect(skill.condition == nil)
        #expect(skill.description?.isEmpty == false)
        #expect(!skill.prompt.isEmpty)
        // A selection skill added without a string would show its English label in every language.
        #expect(skill.localizedLabel == expected.label)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsThePlaceholdersTheActionsFillIn() throws {
        let skills = Dictionary(uniqueKeysWithValues: AIChatBundledSkills.selectionSkills.map { ($0.name, $0.prompt) })

        #expect(skills[AIChatBundledSkills.translateSelection] == "Translate the selected text into {language}.")
        #expect(skills["change-tone-selection"].map(AIChatSkillTemplate.hasTone) == true)
        #expect(skills[AIChatBundledSkills.summarizeSelection] == "Summarize the selected text.")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func loadsEveryWindowsSkillButAskAboutPage() {
        #expect(AIChatBundledSkills.all.map(\.name).sorted() == AIChatWindowsSkillsFixture.skills.map(\.name))
        #expect(AIChatBundledSkills.all.count == 53)
        #expect(AIChatBundledSkills.all.filter { $0.scope == .page }.count == 40)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: AIChatWindowsSkillsFixture.skills)
    func readsEachFileAsTheWindowsParserDoes(_ windows: AIChatSkill) throws {
        var skill = try #require(AIChatBundledSkills.all.first { $0.name == windows.name })
        skill.localizedLabel = nil

        #expect(skill == windows)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersEveryPageSkillToDuckAI() {
        let pageSkills = AIChatBundledSkills.all.filter { $0.scope == .page }

        #expect(pageSkills.allSatisfy { $0.hasPresentation && AIChatPublishedSkills.isEligible($0) })
        // Duck.ai localizes chips itself, so a native label would go unused.
        #expect(pageSkills.allSatisfy { $0.localizedLabel == nil })
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func parsesEveryBundledFileQuickly() throws {
        let folder = try #require(Bundle.aiChat.url(forResource: "Bundled", withExtension: nil))
        let contents = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .map { try String(contentsOf: $0.appendingPathComponent("SKILL.md"), encoding: .utf8) }

        var parsed = 0
        let duration = ContinuousClock().measure {
            parsed = contents.compactMap(AIChatSkillParser.parse).count
        }

        #expect(parsed == 53)
        #expect(duration < .milliseconds(20))
    }
}
