//
//  AIChatBundledSkills.swift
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
import os.log

/// The skills shipped in `Bundled/<name>/SKILL.md`.
///
/// The files are copies of the Windows browser's `Application/AiChat/Skills/Bundled` skills, except `ask-about-page`,
/// so both browsers offer the same actions and chips with the same prompts. Change them in both repositories.
public enum AIChatBundledSkills {

    /// The skills native code runs through its own Duck.ai actions rather than as a prompt.
    public static let summarizeSelection = "summarize-selection"
    public static let translateSelection = "translate-selection"

    /// Read once, on first use, in no particular order.
    public static let all: [AIChatSkill] = load(from: Bundle.aiChat.url(forResource: "Bundled", withExtension: nil))

    public static let selectionSkills: [AIChatSkill] = all.filter { $0.scope == .selection }

    static func load(from folder: URL?) -> [AIChatSkill] {
        guard let folder,
              let skillFolders = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            Logger.aiChat.error("Bundled skills folder is missing")
            return []
        }

        return skillFolders
            .compactMap { skillFolder in
                let file = skillFolder.appendingPathComponent("SKILL.md")
                guard let content = try? String(contentsOf: file, encoding: .utf8),
                      let skill = AIChatSkillParser.parse(content) else {
                    Logger.aiChat.error("Skipping invalid bundled skill \(skillFolder.lastPathComponent, privacy: .public)")
                    return nil
                }
                // Page skills have no native label: Duck.ai localizes its chips itself.
                return skill.withLocalizedLabel(AIChatSkillLabels.localizedLabel(forSkillNamed: skill.name))
            }
    }
}
