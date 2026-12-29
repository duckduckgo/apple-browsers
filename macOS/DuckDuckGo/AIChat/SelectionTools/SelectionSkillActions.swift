//
//  SelectionSkillActions.swift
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
import Foundation

/// What running a selection action asks Duck.ai to do.
enum SelectionSkillRequest: Equatable {
    /// Attach the selection to the sidebar without a prompt.
    case ask
    /// `prompt` reaches Duck.ai only while `aiChatSidebarSkills` is on. Without it, Duck.ai's own summarize tool runs.
    case summarize(prompt: String)
    /// The translator resolves the prompt, as it does for the context menu item and the shortcut.
    case translate(targetLanguage: String, sourceLanguage: String?)
    /// Submit `prompt`, placeholders filled in, with the selection attached.
    case skill(name: String, prompt: String)
}

/// The selection skills as actions, shared by the selection toolbar and the context menu's Duck.ai submenu so both
/// offer the same actions and send the same requests.
///
/// The skills are the bundled ones merged with the user's, by the skill store's rules, as on Windows: a user skill
/// with a bundled skill's name replaces the whole skill, and a new user selection skill adds an action. The user skills
/// come from the store, which reads them only while `aiChatSidebarSkills` is on, so without the flag these are the
/// bundled skills.
final class SelectionSkillActions {

    /// Used when the Summarize skill's prompt is blank, as on Windows.
    static let defaultSummarizePrompt = "Summarize the selected text."
    /// Used when the Translate skill's prompt is blank, as on Windows.
    static let defaultTranslatePrompt = "Translate the selected text into {language}."

    /// Not read at init, so the skill files aren't read at launch for users who never select text with the tools on.
    var skills: [AIChatSkill] {
        allSkills.filter { $0.scope == .selection }
    }
    private var allSkills: [AIChatSkill] {
        AIChatSkillStore.merge(user: userSkills(), bundled: bundledSkills())
    }
    private let bundledSkills: () -> [AIChatSkill]
    private let userSkills: () -> [AIChatSkill]
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private let userLanguage: () -> String

    init(skills: @escaping @autoclosure () -> [AIChatSkill] = AIChatBundledSkills.all,
         userSkills: @escaping () -> [AIChatSkill] = { [] },
         aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable,
         userLanguage: @escaping () -> String = AIChatTranslator.userLanguage) {
        self.bundledSkills = skills
        self.userSkills = userSkills
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.userLanguage = userLanguage
    }

    /// The prompt the Summarize context menu item and shortcut send, whatever the skill's scope, as on Windows. These
    /// entry points offer no language choice, so a user prompt's `{language}` names the user's own, as the toolbar's
    /// first choice does; Windows sends the placeholder as it is.
    func summarizePrompt() -> String {
        let prompt = promptOr(skill(named: AIChatBundledSkills.summarizeSelection)?.prompt, Self.defaultSummarizePrompt)
        return AIChatSkillTemplate.applyingLanguage(userLanguage(), to: prompt)
    }

    /// The prompt every Translate entry point sends, whatever the skill's scope, as on Windows.
    func translatePrompt(into targetLanguage: String) -> String {
        let prompt = promptOr(skill(named: AIChatBundledSkills.translateSelection)?.prompt, Self.defaultTranslatePrompt)
        return AIChatSkillTemplate.applyingLanguage(targetLanguage, to: prompt)
    }

    /// The choices a skill's prompt takes. Translate always takes a target language, even from a prompt that doesn't
    /// name it, since its request carries the language to Duck.ai's own translate tool.
    func parameter(of skill: AIChatSkill) -> SelectionSkillParameter? {
        if AIChatSkillTemplate.hasLanguage(skill.prompt) || Self.isNamed(skill.name, AIChatBundledSkills.translateSelection) {
            return .languages(userLanguage: userLanguage())
        }
        if AIChatSkillTemplate.hasTone(skill.prompt) {
            return .tones
        }
        return nil
    }

    /// Ask, Summarize and Translate keep the setting each had as a separate context menu item.
    func isAvailable(_ actionID: String) -> Bool {
        switch actionID.lowercased() {
        case SelectionAction.askID:
            return aiChatMenuConfiguration.shouldDisplaySelectionContextMenuItem
        case AIChatBundledSkills.summarizeSelection:
            return aiChatMenuConfiguration.shouldDisplaySummarizationMenuItem
        case AIChatBundledSkills.translateSelection:
            return aiChatMenuConfiguration.shouldDisplayTranslationMenuItem
        default:
            return true
        }
    }

    /// The available skills that fit the selection, in the order to offer them.
    func actions(for facts: SelectionFacts) -> [SelectionAction] {
        let candidates = skills
            .filter { isAvailable($0.name) }
            .sorted { ($0.order, $0.name) < ($1.order, $1.name) }
            .map { (skill: $0, parameter: parameter(of: $0)) }
        return SelectionActionRanking.rank(candidates, facts: facts, userLanguage: userLanguage())
    }

    /// `nil` when the action isn't available, isn't a selection skill, or `parameter` isn't one it offers: the toolbar
    /// relays what the page reported, so only values this side offered reach a prompt.
    func request(for actionID: String, parameter: String?, text: String, sourceLanguage: String?) -> SelectionSkillRequest? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, isAvailable(actionID) else { return nil }
        if actionID == SelectionAction.askID {
            return .ask
        }
        guard let skill = skill(named: actionID), skill.scope == .selection else { return nil }

        let skillParameter = self.parameter(of: skill)
        if let skillParameter, !skillParameter.options.contains(where: { $0.value == parameter }) {
            return nil
        }

        // Summarize and Translate keep their own requests, which the context menu items and the shortcut also send, so
        // every entry point shares the fallback to Duck.ai's structured tools and the summarize and translate pixels.
        switch skill.name.lowercased() {
        case AIChatBundledSkills.summarizeSelection:
            let prompt = filled(promptOr(skill.prompt, Self.defaultSummarizePrompt), parameter: skillParameter, value: parameter)
            return .summarize(prompt: withReplyLanguage(prompt, for: skill, parameter: skillParameter))
        case AIChatBundledSkills.translateSelection:
            guard let parameter else { return nil }
            return .translate(targetLanguage: parameter, sourceLanguage: sourceLanguage)
        default:
            let prompt = filled(skill.prompt, parameter: skillParameter, value: parameter)
            return .skill(name: skill.name, prompt: withReplyLanguage(prompt, for: skill, parameter: skillParameter))
        }
    }

    private func skill(named name: String) -> AIChatSkill? {
        allSkills.first { Self.isNamed($0.name, name) }
    }

    /// Skill names match whatever their case, as on Windows, so a user skill can spell a bundled one's name its own way.
    static func isNamed(_ name: String, _ other: String) -> Bool {
        name.caseInsensitiveCompare(other) == .orderedSame
    }

    private func promptOr(_ prompt: String?, _ fallback: String) -> String {
        guard let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return fallback }
        return prompt
    }

    private func filled(_ prompt: String, parameter: SelectionSkillParameter?, value: String?) -> String {
        guard let parameter, let value else { return prompt }
        switch parameter.kind {
        case .language: return AIChatSkillTemplate.applyingLanguage(value, to: prompt)
        // Tone is the only choice a prompt takes today.
        case .choice: return AIChatSkillTemplate.applyingTone(value, to: prompt)
        }
    }

    /// Without a language to answer in, the model picks one, and picks differently from run to run on foreign text.
    /// Reading actions answer in the user's language. Editing actions keep the text's language, as their prompts say,
    /// and a prompt that takes a language has already named one.
    private func withReplyLanguage(_ prompt: String, for skill: AIChatSkill, parameter: SelectionSkillParameter?) -> String {
        guard skill.editable != true, parameter?.kind != .language else { return prompt }
        let language = SelectionActionRanking.primaryLanguage(userLanguage()) ?? "en"
        let languageName = Locale(identifier: "en").localizedString(forLanguageCode: language) ?? language
        return "\(prompt) Reply in \(languageName)."
    }
}
