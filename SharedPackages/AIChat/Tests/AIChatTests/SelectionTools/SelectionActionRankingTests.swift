//
//  SelectionActionRankingTests.swift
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

struct SelectionActionRankingTests {

    private static let userLanguage = "en-US"
    private static let someText = "Some selected text"

    private static let languages = SelectionSkillParameter(kind: .language, options: [
        .init(value: "en-US", label: "English"), .init(value: "es", label: "Spanish"), .init(value: "fr", label: "French"),
    ])
    private static let tones = SelectionSkillParameter(kind: .choice, options: [
        .init(value: "Formal", label: "Formal"), .init(value: "Casual", label: "Casual"),
    ])

    private static let explain = skill("explain", types: [.code, .text, .long])
    private static let define = skill("define", types: [.word])
    private static let fixGrammar = skill("fix-grammar", editable: true)
    private static let summarize = skill("summarize", types: [.long])
    private static let translate = skill("translate")
    private static let tone = skill("tone")
    private static let foreign = skill("foreign", condition: .differentLanguage)

    private static let skills = Dictionary(uniqueKeysWithValues: [explain, define, fixGrammar, summarize, translate, tone, foreign].map { ($0.name, $0) })

    struct FitCase: CustomTestStringConvertible {
        let skill: String
        let type: SelectionType?
        let editable: Bool
        let language: String?
        let fits: Bool
        let testDescription: String
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        FitCase(skill: "explain", type: .text, editable: false, language: nil, fits: true, testDescription: "Its selection type"),
        FitCase(skill: "define", type: .text, editable: false, language: nil, fits: false, testDescription: "Not its selection type"),
        FitCase(skill: "define", type: nil, editable: false, language: nil, fits: false, testDescription: "No type for a skill that needs one"),
        FitCase(skill: "fix-grammar", type: .text, editable: false, language: nil, fits: false, testDescription: "Editing skill on page text"),
        FitCase(skill: "fix-grammar", type: .text, editable: true, language: nil, fits: true, testDescription: "Editing skill on edited text"),
        FitCase(skill: "foreign", type: .text, editable: false, language: nil, fits: false, testDescription: "Language condition, unknown language"),
        FitCase(skill: "foreign", type: .text, editable: false, language: "en", fits: false, testDescription: "Language condition, user's language"),
        FitCase(skill: "foreign", type: .text, editable: false, language: "es", fits: true, testDescription: "Language condition, another language"),
        FitCase(skill: "foreign", type: .code, editable: false, language: "es", fits: false, testDescription: "Language condition on code"),
    ])
    func fitsBySelectionTypeEditabilityAndCondition(_ fit: FitCase) throws {
        let facts = SelectionFacts(text: Self.someText, editable: fit.editable, selectionType: fit.type, language: fit.language)

        #expect(Self.ids([try #require(Self.skills[fit.skill])], facts).count == (fit.fits ? 1 : 0))
    }

    // Both limits are inclusive, as the page applies them.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [(149, false), (150, true), (1499, true), (1500, false)])
    func fitsWithinInclusiveLengthLimits(_ length: Int, _ fits: Bool) {
        let facts = SelectionFacts(text: String(repeating: "a", count: length), editable: false, selectionType: .long, language: nil)

        #expect(Self.ids([Self.skill("summary", minLength: 150, maxLength: 1499)], facts).count == (fits ? 1 : 0))
    }

    // The page measured with ECMAScript's trim, which takes U+FEFF and leaves U+0085, unlike Foundation's.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func measuresTheTextTrimmedAsThePageDid() {
        let exactlyFive = Self.skill("five", minLength: 5, maxLength: 5)

        #expect(Self.ids([exactlyFive], .init(text: "  \u{FEFF}hello\u{FEFF}\n ", editable: false, selectionType: .text, language: nil)) == ["five"])
        #expect(Self.ids([exactlyFive], .init(text: "\u{0085}hello", editable: false, selectionType: .text, language: nil)).isEmpty)
    }

    // A skill file can't stand in for the toolbar's own Ask button.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func neverFitsAnUnknownConditionOrASkillNamedAsk() {
        let candidates = [Self.skill("new", condition: .unrecognized("somethingNew")), Self.skill("Ask")]

        #expect(Self.ids(candidates, .init(text: Self.someText, editable: false, selectionType: .text, language: "es")).isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("en", ["explain", "translate", "tone"]),
        (nil, ["explain", "translate", "tone"]),
        ("es", ["translate", "explain", "tone"]),
    ] as [(String?, [String])])
    func keepsTheGivenOrder_ButLeadsWithTranslationForForeignText(_ language: String?, _ expected: [String]) {
        let facts = SelectionFacts(text: Self.someText, editable: false, selectionType: .text, language: language)

        #expect(Self.ids([Self.explain, Self.summarize, Self.translate, Self.tone], facts) == expected)
    }

    // Code in another language is still code: nothing to translate it out of.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func doesNotLeadWithTranslation_ForCode() {
        #expect(Self.ids([Self.explain, Self.translate], .init(text: Self.someText, editable: false, selectionType: .code, language: "es"))
                == ["explain", "translate"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func translatesForeignTextStraightIntoTheUsersLanguage() {
        #expect(Self.rank([Self.translate], .init(text: Self.someText, editable: false, selectionType: .text, language: "es"))
                == [SelectionAction(id: "translate", options: nil, parameter: "en-US")])
    }

    // The page's language can be wrong or missing, so the user can always translate into their own.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("en", SelectionType.text, ["en-US", "es", "fr"]),
        (nil, .text, ["en-US", "es", "fr"]),
        ("fr", .code, ["en-US", "es"]),
    ] as [(String?, SelectionType, [String])])
    func offersTheUsersLanguageFirst_AndOthersLessTheSelections(_ language: String?, _ type: SelectionType, _ expected: [String]) {
        let actions = Self.rank([Self.translate], .init(text: Self.someText, editable: false, selectionType: type, language: language))

        #expect(actions == [SelectionAction(id: "translate", options: expected)])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersEveryChoiceOfOtherParameters_AndNoneWithoutOne() {
        #expect(Self.rank([Self.tone, Self.explain], .init(text: Self.someText, editable: false, selectionType: .text, language: "es"))
                == [SelectionAction(id: "tone", options: ["Formal", "Casual"]), SelectionAction(id: "explain", options: nil)])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("es-MX", "es"), ("ZH_Hant", "zh"), ("fil", "fil"), ("english", nil), ("e", nil), ("", nil), (nil, nil), ("<script>", nil),
        ("b\u{308}c", nil), ("İS", nil), ("\u{212A}s", nil), ("é", nil),
    ] as [(String?, String?)])
    func takesOnlyALanguagesPrimarySubtag(_ tag: String?, _ expected: String?) {
        #expect(SelectionActionRanking.primaryLanguage(tag) == expected)
    }

    // The user's own language comes first as its full tag, named like the rest of the menu.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTheUsersLanguageFirst_NamedInIt() throws {
        let options = SelectionSkillParameter.languages(userLanguage: "de-DE").options

        #expect(options.map(\.value) == ["de-DE", "en", "es", "fr", "it", "pt", "ja", "zh", "ko"])
        #expect(try #require(options.first { $0.value == "fr" }).label == "Französisch")
    }

    // The value stays the full tag, which the target_language pixel compares with the user's.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("en-PL", "English"), ("pt-BR", "português"), ("zh-Hant-TW", "繁體中文"), ("zh-Hans-CN", "简体中文"), ("fr", "français"),
    ])
    func namesTheUsersLanguage_WithItsScriptButNotItsRegion(_ userLanguage: String, _ expected: String) {
        #expect(SelectionSkillParameter.languages(userLanguage: userLanguage).options.first == .init(value: userLanguage, label: expected))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTonesInEnglish_ForTheEnglishPrompt() {
        #expect(SelectionSkillParameter.tones.kind == .choice)
        #expect(SelectionSkillParameter.tones.options.map(\.value) == ["Professional", "Casual", "Friendly", "Confident", "Direct"])
    }

    private static func rank(_ skills: [AIChatSkill], _ facts: SelectionFacts) -> [SelectionAction] {
        SelectionActionRanking.rank(skills.map { ($0, parameter(of: $0)) }, facts: facts, userLanguage: userLanguage)
    }

    private static func ids(_ skills: [AIChatSkill], _ facts: SelectionFacts) -> [String] {
        rank(skills, facts).map(\.id)
    }

    private static func parameter(of skill: AIChatSkill) -> SelectionSkillParameter? {
        skill.name == "translate" ? languages : skill.name == "tone" ? tones : nil
    }

    private static func skill(_ name: String, types: [SelectionType]? = nil, editable: Bool? = nil,
                              condition: AIChatSkill.Condition? = nil, minLength: Int? = nil, maxLength: Int? = nil) -> AIChatSkill {
        AIChatSkill(name: name, label: name, order: 90000, scope: .selection, selectionTypes: types, editable: editable,
                    condition: condition, minLength: minLength, maxLength: maxLength, prompt: "Do it.")
    }
}
