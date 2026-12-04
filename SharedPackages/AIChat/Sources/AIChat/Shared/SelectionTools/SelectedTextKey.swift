//
//  SelectedTextKey.swift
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

/// Pairs the page's report of the selection a context menu opened on with the menu, which only has the browser's
/// selected text. The report leaves out text the user can't see, so the page sends this key of the browser's text,
/// computed as the page computes it: whitespace collapsed as ECMAScript's `\s` does, then 32-bit FNV-1a over the
/// UTF-16 code units, as eight lowercase hex digits.
public enum SelectedTextKey {

    private static let offsetBasis: UInt32 = 2166136261
    private static let prime: UInt32 = 16777619
    private static let space = UInt16(0x20)

    public static func of(_ text: String) -> String {
        var hash = offsetBasis
        var hasText = false
        var pendingSpace = false

        // Every run of whitespace becomes one space, and none is left at either end.
        for unit in text.utf16 {
            if isECMAScriptWhitespace(unit) {
                pendingSpace = hasText
                continue
            }
            if pendingSpace {
                hash = (hash ^ UInt32(space)) &* prime
                pendingSpace = false
            }
            hash = (hash ^ UInt32(unit)) &* prime
            hasText = true
        }

        return String(format: "%08x", hash)
    }

    /// Whether `key` has a key's form, so nothing else the page sends is compared as one.
    public static func isWellFormed(_ key: String?) -> Bool {
        guard let key, key.utf8.count == 8 else { return false }
        return key.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// ECMAScript's `\s`, which isn't Foundation's: it has U+FEFF and lacks U+0085.
    static func isECMAScriptWhitespace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
            return true
        default:
            return false
        }
    }
}
