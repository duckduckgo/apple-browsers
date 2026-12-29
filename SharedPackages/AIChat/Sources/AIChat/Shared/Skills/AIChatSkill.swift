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

    public enum Origin: Equatable, Sendable {
        case bundled
        /// From the user's Skills folder.
        case user
    }

    public enum Condition: Equatable, Sendable {
        case differentLanguage
        /// A condition this build doesn't know. It never holds, so the skill stays hidden.
        case unrecognized(String)
    }

    public let name: String
    /// Empty when the file has no `duckai` block.
    public let label: String
    public let description: String?
    public let icon: String?
    public let order: Int
    public let scope: Scope
    /// Duck.ai matches these against the page to pick its chips. Native only passes them on.
    public let jsonLdType: [String]
    public let ogType: [String]
    public let domain: [String]
    /// Offered only when no other page skill matches.
    public let fallbackOnly: Bool
    /// Duck.ai may run the skill only when the user picks it, never on the model's own choice.
    public let disableModelInvocation: Bool
    /// `false` when the file has no `duckai` block: the model can load it, but it is never shown as a chip or an action.
    public let hasPresentation: Bool
    /// `nil` fits every kind of selection. An empty list fits none: the file named only kinds this build doesn't know.
    public let selectionTypes: [SelectionType]?
    /// `true` only on text being edited, `false` only on page text, `nil` on both.
    public let editable: Bool?
    public let condition: Condition?
    public let minLength: Int?
    public let maxLength: Int?
    public let prompt: String
    public internal(set) var localizedLabel: String?
    /// The parser always reads `.bundled`; the user folder sets `.user`.
    public internal(set) var origin: Origin

    public var displayLabel: String { localizedLabel ?? label }

    public init(name: String,
                label: String,
                description: String? = nil,
                icon: String? = nil,
                order: Int,
                scope: Scope,
                jsonLdType: [String] = [],
                ogType: [String] = [],
                domain: [String] = [],
                fallbackOnly: Bool = false,
                disableModelInvocation: Bool = false,
                hasPresentation: Bool = true,
                selectionTypes: [SelectionType]? = nil,
                editable: Bool? = nil,
                condition: Condition? = nil,
                minLength: Int? = nil,
                maxLength: Int? = nil,
                prompt: String,
                localizedLabel: String? = nil,
                origin: Origin = .bundled) {
        self.name = name
        self.label = label
        self.description = description
        self.icon = icon
        self.order = order
        self.scope = scope
        self.jsonLdType = jsonLdType
        self.ogType = ogType
        self.domain = domain
        self.fallbackOnly = fallbackOnly
        self.disableModelInvocation = disableModelInvocation
        self.hasPresentation = hasPresentation
        self.selectionTypes = selectionTypes
        self.editable = editable
        self.condition = condition
        self.minLength = minLength
        self.maxLength = maxLength
        self.prompt = prompt
        self.localizedLabel = localizedLabel
        self.origin = origin
    }

    func withLocalizedLabel(_ localizedLabel: String?) -> AIChatSkill {
        var skill = self
        skill.localizedLabel = localizedLabel
        return skill
    }
}
