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

/// The selection skills shipped in `Bundled/<name>/SKILL.md`.
///
/// The files are copies of the Windows browser's `Application/AiChat/Skills/Bundled/*-selection` skills, so both
/// browsers offer the same actions with the same prompts. Change them in both repositories.
public enum AIChatBundledSkills {

    /// The skills native code runs through its own Duck.ai actions rather than as a prompt.
    public static let summarizeSelection = "summarize-selection"
    public static let translateSelection = "translate-selection"

    /// Read once, on first use, in no particular order.
    public static let selectionSkills: [AIChatSkill] = load(from: Bundle.module.url(forResource: "Bundled", withExtension: nil))

    static func load(from folder: URL?) -> [AIChatSkill] {
        guard let folder,
              let skillFolders = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            Logger.aiChat.error("Bundled skills folder is missing")
            return []
        }

        return skillFolders
            .filter { $0.lastPathComponent.hasSuffix("-selection") }
            .compactMap { skillFolder in
                let file = skillFolder.appendingPathComponent("SKILL.md")
                guard let content = try? String(contentsOf: file, encoding: .utf8),
                      let skill = AIChatSkillParser.parse(content),
                      skill.scope == .selection else {
                    Logger.aiChat.error("Skipping invalid bundled skill \(skillFolder.lastPathComponent, privacy: .public)")
                    return nil
                }
                return skill.withLocalizedLabel(AIChatSkillLabels.localizedLabel(forSkillNamed: skill.name))
            }
    }
}
