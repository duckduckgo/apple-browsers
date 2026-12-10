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
import PrivacyConfig

/// What running a selection action asks Duck.ai to do.
enum SelectionSkillRequest: Equatable {
    /// Attach the selection to the sidebar without a prompt.
    case ask
    case summarize
    case translate(targetLanguage: String, sourceLanguage: String?)
    /// Submit `prompt`, placeholders filled in, with the selection attached.
    case skill(name: String, prompt: String)
}

/// The selection skills as actions, shared by the selection toolbar and the context menu's Duck.ai submenu so both
/// offer the same actions and send the same requests.
///
/// The bundled selection skills decide which actions exist, their order, the selections they fit and their labels. A
/// user skill of the same name only replaces the prompt, as on Windows. It comes from the skill store, which runs only
/// while `aiChatSidebarSkills` is on, so without the flag every prompt is the bundled one.
final class SelectionSkillActions {

    /// Not read at init, so the skill files aren't read at launch for users who never select text with the tools on.
    var skills: [AIChatSkill] {
        skillsProvider().filter { $0.scope == .selection }.map(withUserPrompt)
    }
    private let skillsProvider: () -> [AIChatSkill]
    private let userSkill: (String) -> AIChatSkill?
    private let featureFlagger: FeatureFlagger?
    private let aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable
    private let userLanguage: () -> String

    init(skills: @escaping @autoclosure () -> [AIChatSkill] = AIChatBundledSkills.selectionSkills,
         userSkill: @escaping (_ named: String) -> AIChatSkill? = { _ in nil },
         featureFlagger: FeatureFlagger? = nil,
         aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable,
         userLanguage: @escaping () -> String = AIChatTranslator.userLanguage) {
        self.skillsProvider = skills
        self.userSkill = userSkill
        self.featureFlagger = featureFlagger
        self.aiChatMenuConfiguration = aiChatMenuConfiguration
        self.userLanguage = userLanguage
    }

    /// The choices a skill's prompt takes. Translate always takes a target language, even from a prompt that doesn't
    /// name it, since its request carries the language to Duck.ai's own translate tool.
    func parameter(of skill: AIChatSkill) -> SelectionSkillParameter? {
        if AIChatSkillTemplate.hasLanguage(skill.prompt) || skill.name == AIChatBundledSkills.translateSelection {
            return .languages(userLanguage: userLanguage())
        }
        if AIChatSkillTemplate.hasTone(skill.prompt) {
            return .tones
        }
        return nil
    }

    /// Ask, Summarize and Translate keep the setting each had as a separate context menu item.
    func isAvailable(_ actionID: String) -> Bool {
        switch actionID {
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
        guard let skill = skills.first(where: { $0.name == actionID }) else { return nil }

        let skillParameter = self.parameter(of: skill)
        if let skillParameter, !skillParameter.options.contains(where: { $0.value == parameter }) {
            return nil
        }

        // Without the flag, Summarize and Translate keep Duck.ai's structured tools, so remote config can take the
        // prompt payload back.
        if featureFlagger?.isFeatureOn(.aiChatSidebarSkills) != true {
            switch skill.name {
            case AIChatBundledSkills.summarizeSelection:
                return .summarize
            case AIChatBundledSkills.translateSelection:
                guard let parameter else { return nil }
                return .translate(targetLanguage: parameter, sourceLanguage: sourceLanguage)
            default:
                break
            }
        }
        let prompt = filled(skill.prompt, parameter: skillParameter, value: parameter)
        return .skill(name: skill.name, prompt: withReplyLanguage(prompt, for: skill, parameter: skillParameter))
    }

    /// Same checks as Windows. The `{tone}` rule that keeps a skill off Duck.ai doesn't apply: an override of Change
    /// Tone needs `{tone}`, which this side fills.
    private func withUserPrompt(_ skill: AIChatSkill) -> AIChatSkill {
        guard let user = userSkill(skill.name),
              user.origin == .user,
              user.scope == .selection,
              !user.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              user.prompt.utf8.count <= AIChatPublishedSkills.maxPromptBytes else {
            return skill
        }
        return AIChatSkill(name: skill.name,
                           label: skill.label,
                           description: skill.description,
                           icon: skill.icon,
                           order: skill.order,
                           scope: skill.scope,
                           jsonLdType: skill.jsonLdType,
                           ogType: skill.ogType,
                           domain: skill.domain,
                           fallbackOnly: skill.fallbackOnly,
                           disableModelInvocation: skill.disableModelInvocation,
                           hasPresentation: skill.hasPresentation,
                           selectionTypes: skill.selectionTypes,
                           editable: skill.editable,
                           condition: skill.condition,
                           minLength: skill.minLength,
                           maxLength: skill.maxLength,
                           prompt: user.prompt,
                           localizedLabel: skill.localizedLabel,
                           origin: skill.origin)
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
