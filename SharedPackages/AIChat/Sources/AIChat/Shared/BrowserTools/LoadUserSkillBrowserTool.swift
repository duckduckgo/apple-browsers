//
//  LoadUserSkillBrowserTool.swift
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

/// Gives Duck.ai a skill's instructions when it needs them. `skills/list` sends only the metadata, so a chip
/// or the model loads the body through this tool. Bundled and user skills alike, since chips are skills too.
@MainActor
public final class LoadUserSkillBrowserTool: BrowserTool {

    public let name = ClientToolCapability.loadUserSkill.name
    public let permissionMode = BrowserToolPermissionMode.auto
    public let isBrowserAction = false
    public let inputSchema: JSONValue = [
        "type": "object",
        "properties": ["name": ["type": "string", "minLength": 1, "maxLength": 64]],
        "required": ["name"]
    ]

    private let store: any AIChatSkillProviding

    public init(store: any AIChatSkillProviding) {
        self.store = store
    }

    public func acceptsArguments(_ arguments: JSONValue?) -> Bool {
        guard let name = arguments?["name"]?.stringValue else { return false }
        return AIChatPublishedSkills.isValidName(name)
    }

    public func execute(arguments: JSONValue?, context: BrowserToolCallContext) async -> BrowserToolResult {
        guard !context.isBurner else { return .failure(.unavailable) }
        guard let name = arguments?["name"]?.stringValue, AIChatPublishedSkills.isValidName(name) else {
            return .failure(.invalidArguments)
        }
        guard let skill = store.skill(named: name), AIChatPublishedSkills.isEligible(skill) else {
            return .failure(.notFound)
        }
        // Placeholders such as `{language}` stay in: Duck.ai fills them.
        return .success(["name": .string(name), "content": .string(skill.prompt)])
    }
}
