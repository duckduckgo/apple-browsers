//
//  SelectionActionItem.swift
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

/// A selection action as the toolbar shows it: one that runs, or one whose choices open beside it.
struct SelectionActionItem: Equatable, Identifiable {
    /// The skill's name.
    let actionID: String
    /// What it runs with: `nil` for a skill that takes nothing, and for an item with choices.
    let parameter: String?
    let title: String
    /// The `icon` the skill's SKILL.md names.
    let iconName: String?
    /// Picking an item with choices opens them instead of running it.
    let choices: [SelectionActionItem]

    var id: String { parameter.map { "\(actionID):\($0)" } ?? actionID }
}

extension SelectionSkillActions {

    /// The item for the skill `action` names, with the choices the page left it, or `nil` for a skill that isn't
    /// there or has no choice left: an empty submenu would do nothing.
    func item(for action: SelectionAction) -> SelectionActionItem? {
        guard let skill = skills.first(where: { Self.isNamed($0.name, action.id) }) else { return nil }

        guard let parameter = parameter(of: skill), action.parameter == nil else {
            return SelectionActionItem(actionID: skill.name, parameter: action.parameter, title: skill.displayLabel, iconName: skill.icon, choices: [])
        }

        // The page narrows the choices to the ones that fit, such as no translating into the selection's own language.
        let choices = parameter.options
            .filter { action.options?.contains($0.value) ?? true }
            .map { SelectionActionItem(actionID: skill.name, parameter: $0.value, title: $0.label, iconName: nil, choices: []) }
        guard !choices.isEmpty else { return nil }
        return SelectionActionItem(actionID: skill.name, parameter: nil, title: skill.displayLabel, iconName: skill.icon, choices: choices)
    }
}
