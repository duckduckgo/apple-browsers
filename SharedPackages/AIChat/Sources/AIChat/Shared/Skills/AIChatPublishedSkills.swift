//
//  AIChatPublishedSkills.swift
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

/// Which skills may be sent to Duck.ai. The same rules as the Windows browser's, so both send the same set.
public enum AIChatPublishedSkills {

    public static let maxPromptBytes = 32_768

    public static func isEligible(_ skill: AIChatSkill) -> Bool {
        skill.name.unicodeScalars.allSatisfy(\.isASCII)
            && isValidName(skill.name.lowercased())
            && !skill.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && skill.prompt.utf8.count <= maxPromptBytes
            // The browser fills `{tone}` from its own menu, so Duck.ai can't run such a skill.
            && (skill.scope != .selection || !AIChatSkillTemplate.hasTone(skill.prompt))
    }

    /// The Agent Skills name rule: 1–64 lowercase letters, digits and single hyphens, starting with a letter.
    public static func isValidName(_ name: String) -> Bool {
        guard (1...64).contains(name.utf8.count),
              let first = name.unicodeScalars.first, ("a"..."z").contains(first),
              name.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }) else {
            return false
        }
        return !name.hasSuffix("-") && !name.contains("--")
    }
}
