//
//  AIChatSkillParserTests.swift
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

struct AIChatSkillParserTests {

    fileprivate static func skillFile(_ frontMatter: String, body: String = "Do it.") -> String {
        "---\n\(frontMatter)\n---\n\(body)"
    }

    fileprivate static let minimal = """
        name: a-skill
        duckai:
          label: A Skill
          order: 7
        """

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsAMinimalSkill_WithPageScopeAndNoRestrictions() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile(Self.minimal, body: "\n  Summarize it.\n\n")))

        #expect(skill == AIChatSkill(name: "a-skill", label: "A Skill", order: 7, scope: .page, prompt: "Summarize it."))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsEverySelectionField() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("""
            name: fix-it
            description: Fixes it.
            disable-model-invocation: true
            duckai:
              label: Fix It
              icon: grammar
              order: 90011
              scope: selection
              selectionType: word, Text , ,long
              editable: true
              condition: differentLanguage
              minLength: 150
              maxLength: 1499
            """, body: "Fix the selected text.")))

        #expect(skill == AIChatSkill(name: "fix-it", label: "Fix It", description: "Fixes it.", icon: "grammar", order: 90011,
                                     scope: .selection, disableModelInvocation: true, selectionTypes: [.word, .text, .long], editable: true,
                                     condition: .differentLanguage, minLength: 150, maxLength: 1499, prompt: "Fix the selected text."))
    }

    // Each of these makes the file unreadable, or uses YAML outside what the parser reads.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        "",
        "Just some text, no front matter at all.",
        "---\nname: a\nduckai:\n  label: A\n  order: 1\nDo it.",
        AIChatSkillParserTests.skillFile("duckai:\n  label: A\n  order: 1"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  order: 1"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  label: A"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  label: A\n  order: first"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  label: A\n  order: 1\n  scope: sidebar"),
        AIChatSkillParserTests.skillFile("name: a\nduckai: label\n"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  # nothing yet"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  icon: x"),
        AIChatSkillParserTests.skillFile("name: a\ndisable-model-invocation: maybe\nduckai:\n  label: A\n  order: 1"),
        AIChatSkillParserTests.skillFile("name: a\ndisable-model-invocation:\nduckai:\n  label: A\n  order: 1"),
        AIChatSkillParserTests.skillFile("name: a\ndisable-model-invocation:\n  value: true\nduckai:\n  label: A\n  order: 1"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  label: A\n  order: 1\n  label: B"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  label: A\n  order: 1\n    scope: selection"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  label: A\n  order: 1\n  selectionType: [word, text]"),
        AIChatSkillParserTests.skillFile("name: a\ndescription: |\n  Long.\nduckai:\n  label: A\n  order: 1"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n\tlabel: A\n\torder: 1"),
        AIChatSkillParserTests.skillFile("name: a\ndescription: Note: this\nduckai:\n  label: A\n  order: 1"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  label: A\n  order: 1\n  icon: Note:"),
        AIChatSkillParserTests.skillFile("name: a\nduckai:\n  label: A\n  order: 1\n  icon: Note:\tthis"),
        AIChatSkillParserTests.skillFile("  name: a\nduckai:\n  label: A\n  order: 1"),
        AIChatSkillParserTests.skillFile("name: a\nname: b\nduckai:\n  label: A\n  order: 1"),
    ])
    func rejectsAFileItCantReadAsWritten(_ content: String) {
        #expect(AIChatSkillParser.parse(content) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func ignoresAnotherVendorsBlock_AndClosesBlocksAtTheFirstUnindentedLine() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("""
            name: a
            other:
              label: Not ours
              nested:
                - deeper
            duckai:
              label: Ours
              order: 1
            description: After the block
            """)))

        #expect(skill.label == "Ours")
        #expect(skill.description == "After the block")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func skipsCommentsAndBlankLines_EvenCommentsWithAColon() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("""
            # top: comment
            name: a

            duckai:
              # order: 99, see elsewhere
              label: A

              order: 1
            """)))

        #expect(skill.order == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: ["\"What time is it: now?\"", "'What time is it: now?'"])
    func readsAQuotedValueWithoutItsQuotes(_ quoted: String) throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("name: a\nduckai:\n  label: \(quoted)\n  order: 1")))

        #expect(skill.label == "What time is it: now?")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsKeysCaseInsensitively_AndDropsTrailingComments() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("Name: a\nDuckAI:\n  Label: A # shown\n  ORDER: 1")))

        #expect(skill.name == "a")
        #expect(skill.label == "A")
    }

    // As in YAML, `#` after a space or a tab starts a comment, so a value that is only a comment is no value.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsAValueThatIsOnlyAComment_AsNoValue() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("name: a\ndescription: # none yet\nduckai:\n  label: A\n  icon: # later\n  order: 1")))

        #expect(skill.description == nil)
        #expect(skill.icon == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func dropsATrailingCommentAfterATab() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("name: a\nduckai:\n  label: A\t# shown\n  icon: note\t\t# glyph\n  order: 1")))

        #expect(skill.label == "A")
        #expect(skill.icon == "note")
    }

    // A colon inside a word is plain text in YAML; only one that ends the value or comes before a space is rejected.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsAColonInsideAValue() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("name: a\nduckai:\n  label: A\n  icon: ns:note\n  order: 1")))

        #expect(skill.icon == "ns:note")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsWindowsLineEndings() throws {
        let content = Self.skillFile(Self.minimal, body: "Line one.\nLine two.").replacingOccurrences(of: "\n", with: "\r\n")

        let skill = try #require(AIChatSkillParser.parse(content))

        #expect(skill.prompt == "Line one.\nLine two.")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("page", AIChatSkill.Scope.page),
        ("Page", .page),
        ("selection", .selection),
        ("menu", .menu),
    ])
    func readsKnownScopes(_ raw: String, _ expected: AIChatSkill.Scope) {
        #expect(AIChatSkillParser.parse(Self.skillFile(Self.minimal + "\n  scope: \(raw)"))?.scope == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("", nil),
        ("minLength: 0", 0),
        ("minLength: -5", nil),
        ("minLength: 1.5", nil),
        ("minLength: lots", nil),
    ] as [(String, Int?)])
    func readsALengthLimitOnlyFromAWholeNumber(_ field: String, _ expected: Int?) throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile(Self.minimal + "\n  \(field)")))

        #expect(skill.minLength == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("", nil),
        ("editable: false", false),
        ("editable: no", false),
        ("editable: On", true),
        ("editable: maybe", nil),
    ] as [(String, Bool?)])
    func readsEditableOnlyFromAFlag(_ field: String, _ expected: Bool?) throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile(Self.minimal + "\n  \(field)")))

        #expect(skill.editable == expected)
    }

    // Leaving out kinds it doesn't know mustn't widen a skill to every selection.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsASkillForUnknownKindsFromFittingEveryKind() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile(Self.minimal + "\n  selectionType: paragraph")))

        #expect(skill.selectionTypes == [])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsAConditionItDoesntKnow_SoItNeverHolds() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile(Self.minimal + "\n  condition: somethingNew")))

        #expect(skill.condition == .unrecognized("somethingNew"))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsThePageFields() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("""
            name: cast-crew
            description: Lists the cast.
            duckai:
              label: Cast & Crew
              order: 5030
              jsonLdType: Movie, TVSeries
              ogType: video.movie,, video.tv_show
              domain: imdb.com
              fallbackOnly: yes
            """, body: "Who is in it?")))

        #expect(skill == AIChatSkill(name: "cast-crew", label: "Cast & Crew", description: "Lists the cast.", order: 5030, scope: .page,
                                     jsonLdType: ["Movie", "TVSeries"], ogType: ["video.movie", "video.tv_show"], domain: ["imdb.com"],
                                     fallbackOnly: true, prompt: "Who is in it?"))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("", false),
        ("fallbackOnly: true", true),
        ("fallbackOnly: On", true),
        ("fallbackOnly: false", false),
        ("fallbackOnly: maybe", false),
    ])
    func readsFallbackOnlyAsAFlag(_ field: String, _ expected: Bool) throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile(Self.minimal + "\n  \(field)")))

        #expect(skill.fallbackOnly == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("", false),
        ("disable-model-invocation: true\n", true),
        ("disable-model-invocation: Yes\n", true),
        ("disable-model-invocation: false\n", false),
        ("Disable-Model-Invocation: off\n", false),
    ])
    func readsDisableModelInvocation(_ field: String, _ expected: Bool) throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile(field + Self.minimal)))

        #expect(skill.disableModelInvocation == expected)
    }

    // A file with no `duckai` block is still a skill: the model can load it, but nothing shows it.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsASkillWithoutTheDuckaiBlock_AsModelOnly() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile("name: a\ndescription: Does it.\nlabel: Ignored\norder: 3")))

        #expect(skill == AIChatSkill(name: "a", label: "", description: "Does it.", order: 0, scope: .page,
                                     hasPresentation: false, prompt: "Do it."))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func marksEveryParsedSkillAsBundled() throws {
        let skill = try #require(AIChatSkillParser.parse(Self.skillFile(Self.minimal)))

        #expect(skill.origin == .bundled)
        #expect(skill.hasPresentation)
    }
}
