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

/// The 16pt glyphs for the `icon` names the selection skills' SKILL.md files give, shared by the toolbar and its menus.
enum SelectionSkillIcons {

    /// DesignResourcesKitIcons doesn't have the other skills' glyphs yet. Once it does, each is one line here.
    private static let glyphs: [String: () -> NSImage] = [
        "summarize": { DesignSystemImages.Glyphs.Size16.summary },
        "translate": { DesignSystemImages.Glyphs.Size16.translateAi },
    ]

    /// A name without a glyph, or no name, gets the Duck.ai glyph.
    static func image(named name: String?) -> NSImage {
        name.flatMap { glyphs[$0]?() } ?? DesignSystemImages.Glyphs.Size16.aiChat
    }
}
