//
//  OfflineGamesFont.swift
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

import CoreText
import Foundation

/// The games' pixel font and Dax, so "Play a game?" outside the games can match them.
public enum OfflineGamesFont {

    /// Pixel Dax, 128 × 128.
    public static var daxImageURL: URL? {
        OfflineGame.folder?.appendingPathComponent("assets/games-dax.png")
    }

    /// The smaller file, for web pages.
    public static var woff2URL: URL? {
        OfflineGame.folder?.appendingPathComponent("fonts/dax-pixel.woff2")
    }

    /// The font at `size`, or nil when it can't draw all of `text`. It has only A–Z, a–z, 0–9 and
    /// a few marks, so most translations need another font.
    public static func font(ofSize size: CGFloat, drawing text: String) -> CTFont? {
        guard let url = OfflineGame.folder?.appendingPathComponent("fonts/dax-pixel.ttf"),
              let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else { return nil }
        let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        let characters = CTFontCopyCharacterSet(font) as CharacterSet
        return characters.isSuperset(of: CharacterSet(charactersIn: text)) ? font : nil
    }
}
