//
//  SelectionSkillIcons.swift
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

import AppKit
import DesignResourcesKitIcons

/// The glyphs for the `icon` names the selection skills' SKILL.md files give: 16pt for the toolbar and its menus,
/// 12pt for the context menu.
enum SelectionSkillIcons {

    /// Keyed by the `icon` names in the bundled SKILL.md files.
    private static let glyphs: [String: () -> NSImage] = [
        "answer": { DesignSystemImages.Glyphs.Size16.answer },
        "bug": { DesignSystemImages.Glyphs.Size16.bug },
        "code": { DesignSystemImages.Glyphs.Size16.code },
        "comment": { DesignSystemImages.Glyphs.Size16.chat },
        "define": { DesignSystemImages.Glyphs.Size16.define },
        "explain": { DesignSystemImages.Glyphs.Size16.chatTranscript },
        "grammar": { DesignSystemImages.Glyphs.Size16.check },
        "keypoints": { DesignSystemImages.Glyphs.Size16.menuList },
        "shorten": { DesignSystemImages.Glyphs.Size16.messageShort },
        "summarize": { DesignSystemImages.Glyphs.Size16.aiSummary },
        "tone": { DesignSystemImages.Glyphs.Size16.emoji },
        "translate": { DesignSystemImages.Glyphs.Size16.translateAi },
        "word": { DesignSystemImages.Glyphs.Size16.edit },
    ]

    /// A name without a glyph, or no name, gets the Duck.ai glyph.
    static func image(named name: String?) -> NSImage {
        name.flatMap { glyphs[$0]?() } ?? DesignSystemImages.Glyphs.Size16.aiChat
    }

    /// Context menus use the 12pt glyphs, as their other items do. Skills with no 12pt glyph yet, Summarize included,
    /// keep the Duck.ai glyph.
    private static let menuGlyphs: [String: () -> NSImage] = [
        "comment": { DesignSystemImages.Glyphs.Size12.chat },
        "grammar": { DesignSystemImages.Glyphs.Size12.check },
        "translate": { DesignSystemImages.Glyphs.Size12.translateAi },
        "word": { DesignSystemImages.Glyphs.Size12.edit },
    ]

    /// The context menu's glyph for `name`; a name without one, or no name, gets the Duck.ai glyph.
    static func menuImage(named name: String?) -> NSImage {
        name.flatMap { menuGlyphs[$0]?() } ?? DesignSystemImages.Glyphs.Size12.aiChat
    }
}
