//
//  AIChatSkill.swift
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

/// A Duck.ai skill: a labeled prompt read from a `SKILL.md` file. The same files ship in the Windows browser.
public struct AIChatSkill: Equatable, Sendable {

    public enum Scope: String, Equatable, Sendable {
        case page
        case selection
        case menu
    }

    public enum Condition: Equatable, Sendable {
        case differentLanguage
        /// A condition this build doesn't know. It never holds, so the skill stays hidden.
        case unrecognized(String)
    }

    public let name: String
    public let label: String
    public let description: String?
    public let icon: String?
    public let order: Int
    public let scope: Scope
    /// `nil` fits every kind of selection. An empty list fits none: the file named only kinds this build doesn't know.
    public let selectionTypes: [SelectionType]?
    /// `true` only on text being edited, `false` only on page text, `nil` on both.
    public let editable: Bool?
    public let condition: Condition?
    public let minLength: Int?
    public let maxLength: Int?
    public let prompt: String
    public let localizedLabel: String?

    public var displayLabel: String { localizedLabel ?? label }

    public init(name: String,
                label: String,
                description: String? = nil,
                icon: String? = nil,
                order: Int,
                scope: Scope,
                selectionTypes: [SelectionType]? = nil,
                editable: Bool? = nil,
                condition: Condition? = nil,
                minLength: Int? = nil,
                maxLength: Int? = nil,
                prompt: String,
                localizedLabel: String? = nil) {
        self.name = name
        self.label = label
        self.description = description
        self.icon = icon
        self.order = order
        self.scope = scope
        self.selectionTypes = selectionTypes
        self.editable = editable
        self.condition = condition
        self.minLength = minLength
        self.maxLength = maxLength
        self.prompt = prompt
        self.localizedLabel = localizedLabel
    }

    func withLocalizedLabel(_ localizedLabel: String?) -> AIChatSkill {
        AIChatSkill(name: name, label: label, description: description, icon: icon, order: order, scope: scope,
                    selectionTypes: selectionTypes, editable: editable, condition: condition,
                    minLength: minLength, maxLength: maxLength, prompt: prompt, localizedLabel: localizedLabel)
    }
}
