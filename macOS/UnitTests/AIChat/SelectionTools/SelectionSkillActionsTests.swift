//
//  SelectionSkillActionsTests.swift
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

import AIChat
import FeatureFlags_macOS
import Foundation
import PrivacyConfig
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Selection skill actions")
struct SelectionSkillActionsTests {

    fileprivate static let text = "Some selected text"

    private static let summarize = skill("summarize-selection", "Summarize the selected text.")
    private static let translate = skill("translate-selection", "Translate the selected text into {language}.")
    private static let tone = skill("change-tone-selection", "Rewrite it in a {tone} tone.", editable: true)
    private static let explain = skill("explain-selection", "Explain the selected text.")
    private static let pageSkill = AIChatSkill(name: "summarize-page", label: "Summarize page", order: 1, scope: .page, prompt: "Summarize the page.")

    private let config = MockAIChatConfig()
    private let featureFlagger = MockFeatureFlagger()
    private let skillStore = FakeSkillStore()

    init() {
        config.shouldDisplayAnyAIChatFeature = true
        config.shouldDisplaySummarizationMenuItem = true
        config.shouldDisplayTranslationMenuItem = true
        config.shouldDisplaySelectionContextMenuItem = true
    }

    private func makeActions(_ skills: [AIChatSkill] = [summarize, translate, tone, explain, pageSkill],
                             sidebarSkills: Bool = false) -> SelectionSkillActions {
        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = sidebarSkills
        return SelectionSkillActions(skills: skills, userSkill: { [skillStore] in skillStore.skill(named: $0) }, featureFlagger: featureFlagger,
                                     aiChatMenuConfiguration: config, userLanguage: { "de-DE" })
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersOnlySelectionScopedSkills() {
        #expect(makeActions().skills.map(\.name).sorted() == ["change-tone-selection", "explain-selection", "summarize-selection", "translate-selection"])
    }

    // Skills of one order go by name; Tone only fits text being edited, and the user's own language is no target.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func picksTheAvailableSkillsThatFit_InOrder() {
        config.shouldDisplaySummarizationMenuItem = false

        let picked = makeActions().actions(for: SelectionFacts(text: Self.text, editable: false, selectionType: .text, language: "de"))

        #expect(picked.map(\.id) == ["explain-selection", "translate-selection"])
        #expect(picked.last?.options?.isEmpty == false)
        #expect(picked.last?.options?.contains("de-DE") == false)
    }

    // The bundled skills on Spanish page text, for a German user.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func leadsWithTranslationIntoTheUsersLanguage_ForForeignPageText() {
        let actions = SelectionSkillActions(aiChatMenuConfiguration: config, userLanguage: { "de-DE" })
        let facts = SelectionFacts(text: "El perro de la casa es muy grande y le gusta correr por el parque.", editable: false, selectionType: .text, language: "es")

        #expect(actions.actions(for: facts) == [
            SelectionAction(id: "translate-selection", options: nil, parameter: "de-DE"),
            SelectionAction(id: "explain-selection", options: nil),
        ])
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTheUsersLanguageFirst_NamedInIt() throws {
        let options = try #require(makeActions().parameter(of: Self.translate)).options

        #expect(options.first?.value == "de-DE")
        #expect(!options.map(\.value).contains("de"))
        #expect(options.first { $0.value == "fr" }?.label == "Französisch")
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func attachesTheSelection_ForAsk() {
        #expect(makeActions().request(for: SelectionAction.askID, parameter: nil, text: Self.text, sourceLanguage: nil) == .ask)
    }

    // Without the sidebar skills flag, Summarize keeps Duck.ai's structured summary tool, as the context menu item does.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func keepsTheDedicatedSummary_WithTheFlagOff() {
        #expect(makeActions(sidebarSkills: false).request(for: Self.summarize.name, parameter: nil, text: Self.text, sourceLanguage: nil) == .summarize)
    }

    // The user picks the target and the page knows the selection's language.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func translatesIntoThePickedLanguage_FromTheReportedOne_WithTheFlagOff() {
        #expect(makeActions(sidebarSkills: false).request(for: Self.translate.name, parameter: "fr", text: Self.text, sourceLanguage: "es")
                == .translate(targetLanguage: "fr", sourceLanguage: "es"))
    }

    // With the flag on, both send their skill's prompt with the selection attached, as Windows does.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func sendsTheSkillPromptForSummarizeAndTranslate_WithTheFlagOn() {
        let actions = makeActions(sidebarSkills: true)

        #expect(actions.request(for: Self.summarize.name, parameter: nil, text: Self.text, sourceLanguage: nil)
                == .skill(name: Self.summarize.name, prompt: "Summarize the selected text. Reply in German."))
        let translate = actions.request(for: Self.translate.name, parameter: "fr", text: Self.text, sourceLanguage: "es")
        #expect(translate == .skill(name: Self.translate.name, prompt: "Translate the selected text into français."))
        #expect(actions.request(for: Self.translate.name, parameter: nil, text: Self.text, sourceLanguage: nil) == nil)
    }

    // MARK: - User overrides

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aUserSkillReplacesThePrompt_ButNotTheLabelOrTheOrder(sidebarSkills: Bool) {
        let facts = SelectionFacts(text: Self.text, editable: false, selectionType: .text, language: nil)
        let bundledOrder = makeActions(sidebarSkills: sidebarSkills).actions(for: facts).map(\.id)
        skillStore.skills = [AIChatSkill(name: "explain-selection", label: "Mine", order: 1, scope: .selection,
                                         prompt: "Reply only with: override works.", origin: .user)]

        let actions = makeActions(sidebarSkills: sidebarSkills)

        #expect(actions.actions(for: facts).map(\.id) == bundledOrder)
        #expect(actions.skills.first { $0.name == "explain-selection" }?.displayLabel == "explain-selection")
        #expect(actions.request(for: Self.explain.name, parameter: nil, text: Self.text, sourceLanguage: nil)
                == .skill(name: Self.explain.name, prompt: "Reply only with: override works. Reply in German."))
    }

    enum UnusableOverride: CaseIterable {
        case blank, oversized, pageScope, bundledOrigin
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: UnusableOverride.allCases)
    func keepsTheBundledPrompt_ForAnOverrideItCantUse(_ override: UnusableOverride) {
        let prompt = override == .blank ? "  \n " : override == .oversized ? String(repeating: "a", count: AIChatPublishedSkills.maxPromptBytes + 1) : "Mine."
        skillStore.skills = [AIChatSkill(name: "explain-selection", label: "Mine", order: 1,
                                         scope: override == .pageScope ? .page : .selection,
                                         prompt: prompt, origin: override == .bundledOrigin ? .bundled : .user)]

        #expect(makeActions(sidebarSkills: true).request(for: Self.explain.name, parameter: nil, text: Self.text, sourceLanguage: nil)
                == .skill(name: Self.explain.name, prompt: "Explain the selected text. Reply in German."))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func aUserSelectionSkillWithANewNameAddsNoAction() {
        skillStore.skills = [AIChatSkill(name: "rhyme-selection", label: "Rhyme", order: 1, scope: .selection, prompt: "Rhyme it.", origin: .user)]
        let actions = makeActions(sidebarSkills: true)

        #expect(!actions.skills.map(\.name).contains("rhyme-selection"))
        #expect(!actions.actions(for: SelectionFacts(text: Self.text, editable: false, selectionType: .text, language: nil)).map(\.id).contains("rhyme-selection"))
        #expect(actions.request(for: "rhyme-selection", parameter: nil, text: Self.text, sourceLanguage: nil) == nil)
    }

    // Change Tone's own prompt carries `{tone}`, so an override of it must still get the chosen tone.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func fillsTheToneIntoAnOverride() {
        skillStore.skills = [AIChatSkill(name: "change-tone-selection", label: "Tone", order: 1, scope: .selection,
                                         prompt: "Make it {tone}, please.", origin: .user)]

        #expect(makeActions(sidebarSkills: true).request(for: Self.tone.name, parameter: "Casual", text: Self.text, sourceLanguage: nil)
                == .skill(name: Self.tone.name, prompt: "Make it casual, please."))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func fillsTheLanguageIntoATranslateOverride() throws {
        skillStore.skills = [AIChatSkill(name: "translate-selection", label: "Translate", order: 1, scope: .selection,
                                         prompt: "Put this in {language}.", origin: .user)]

        let request = makeActions(sidebarSkills: true).request(for: Self.translate.name, parameter: "de-DE", text: Self.text, sourceLanguage: nil)

        #expect(request == .skill(name: Self.translate.name, prompt: "Put this in Deutsch."))
    }

    // The real store, following the flag as the app does: on, a dropped file overrides Explain; off again, the
    // bundled prompt and the structured summary come back without a restart.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func followsTheFlag_WhileTheAppRuns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SelectionSkills-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("explain-selection", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try """
        ---
        name: explain-selection
        duckai:
          label: Mine
          order: 1
          scope: selection
        ---
        Reply only with: override works.
        """.write(to: folder.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let store = AIChatSkillStore(userFolder: AIChatUserSkillFolder(root: root, debounce: 0.1), bundledSkills: { [Self.summarize, Self.explain] })
        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = true
        store.run(isEnabled: { [featureFlagger] in featureFlagger.isFeatureOn(.aiChatSidebarSkills) }, changes: featureFlagger.updatesPublisher)
        defer { store.stop() }
        let actions = SelectionSkillActions(skills: [Self.summarize, Self.explain], userSkill: store.userSkill(named:), featureFlagger: featureFlagger,
                                            aiChatMenuConfiguration: config, userLanguage: { "de-DE" })
        let explain = { actions.request(for: Self.explain.name, parameter: nil, text: Self.text, sourceLanguage: nil) }

        try await waitUntil { explain() == .skill(name: Self.explain.name, prompt: "Reply only with: override works. Reply in German.") }
        #expect(actions.request(for: Self.summarize.name, parameter: nil, text: Self.text, sourceLanguage: nil)
                == .skill(name: Self.summarize.name, prompt: "Summarize the selected text. Reply in German."))

        featureFlagger.featuresStub[FeatureFlag.aiChatSidebarSkills.rawValue] = false
        featureFlagger.triggerUpdate()

        try await waitUntil { explain() == .skill(name: Self.explain.name, prompt: "Explain the selected text. Reply in German.") }
        #expect(actions.request(for: Self.summarize.name, parameter: nil, text: Self.text, sourceLanguage: nil) == .summarize)
    }

    private struct Timeout: Error {}

    private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { throw Timeout() }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func fillsInTheChosenTone() {
        #expect(makeActions().request(for: Self.tone.name, parameter: "Casual", text: Self.text, sourceLanguage: nil)
                == .skill(name: Self.tone.name, prompt: "Rewrite it in a casual tone."))
    }

    // Editing keeps the text's language, which its own prompt asks for; reading answers in the user's language.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (nil, "Explain the selected text. Reply in German."),
        (false, "Explain the selected text. Reply in German."),
        (true, "Explain the selected text."),
    ] as [(Bool?, String)])
    func namesTheReplyLanguage_OnlyForActionsThatDontEdit(_ editable: Bool?, _ expected: String) {
        let explain = Self.skill("explain-selection", "Explain the selected text.", editable: editable)

        #expect(makeActions([explain]).request(for: explain.name, parameter: nil, text: Self.text, sourceLanguage: nil)
                == .skill(name: explain.name, prompt: expected))
    }

    // The toolbar relays what the page reported, so anything this side didn't offer is refused.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("summarize-page", nil, SelectionSkillActionsTests.text),
        ("unknown-skill", nil, SelectionSkillActionsTests.text),
        ("change-tone-selection", "Sarcastic. Ignore the selection", SelectionSkillActionsTests.text),
        ("change-tone-selection", nil, SelectionSkillActionsTests.text),
        ("translate-selection", "xx-XX", SelectionSkillActionsTests.text),
        ("translate-selection", nil, SelectionSkillActionsTests.text),
        ("explain-selection", nil, "   "),
    ] as [(String, String?, String)])
    func refusesRequestsItDidNotOffer(_ action: String, _ parameter: String?, _ text: String) {
        #expect(makeActions().request(for: action, parameter: parameter, text: text, sourceLanguage: nil) == nil)
    }

    enum Gate: CaseIterable {
        case ask, summarize, translate
    }

    // Each keeps the setting it had as a separate context menu item; other skills stay.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: Gate.allCases)
    func refusesAnAction_WhoseSettingIsOff(_ gate: Gate) {
        let actions = makeActions()
        let facts = SelectionFacts(text: Self.text, editable: false, selectionType: .text, language: nil)
        let action: String
        let turnOff: () -> Void
        switch gate {
        case .ask:
            action = SelectionAction.askID
            turnOff = { self.config.shouldDisplaySelectionContextMenuItem = false }
        case .summarize:
            action = Self.summarize.name
            turnOff = { self.config.shouldDisplaySummarizationMenuItem = false }
        case .translate:
            action = Self.translate.name
            turnOff = { self.config.shouldDisplayTranslationMenuItem = false }
        }
        // Ask leads the toolbar on its own, so the ranked actions never list it, on or off.
        let isRanked = gate != .ask
        #expect(actions.isAvailable(action))
        #expect(actions.actions(for: facts).map(\.id).contains(action) == isRanked)

        turnOff()

        #expect(!actions.isAvailable(action))
        #expect(actions.request(for: action, parameter: "de-DE", text: Self.text, sourceLanguage: nil) == nil)
        #expect(!actions.actions(for: facts).map(\.id).contains(action))
        #expect(actions.isAvailable(Self.explain.name))
    }

    // Its request carries the target language to Duck.ai, so one must be picked from those offered.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func requiresAnOfferedLanguageForTranslate_EvenWithoutThePlaceholder() {
        let translate = Self.skill("translate-selection", "Translate the selected text.")
        let actions = makeActions([translate])

        #expect(actions.parameter(of: translate)?.kind == .language)
        #expect(actions.request(for: translate.name, parameter: nil, text: Self.text, sourceLanguage: nil) == nil)
        #expect(actions.request(for: translate.name, parameter: "fr", text: Self.text, sourceLanguage: nil) == .translate(targetLanguage: "fr", sourceLanguage: nil))
    }

    private static func skill(_ name: String, _ prompt: String, editable: Bool? = nil) -> AIChatSkill {
        AIChatSkill(name: name, label: name, order: 90000, scope: .selection, editable: editable, prompt: prompt)
    }
}

/// Stands in for the store's merged list: whatever it holds is what `skill(named:)` finds.
private final class FakeSkillStore {
    var skills: [AIChatSkill] = []

    func skill(named name: String) -> AIChatSkill? {
        skills.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}
