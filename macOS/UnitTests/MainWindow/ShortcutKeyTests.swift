//
//  ShortcutKeyTests.swift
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

import Testing

@testable import DuckDuckGo_Privacy_Browser

@Suite("Command shortcut key on any keyboard layout")
struct ShortcutKeyTests {

    @available(macOS 13, *)
    @Test("The Command layer is used on US, Russian, Greek or Hebrew layouts", .timeLimit(.minutes(1)))
    func commandLayer() {
        #expect(ShortcutKey.key(commandLayer: "1", commandShiftLayer: "!") == "1")
        #expect(ShortcutKey.key(commandLayer: "9", commandShiftLayer: "(") == "9")
        #expect(ShortcutKey.key(commandLayer: "t", commandShiftLayer: "T") == "t")
        #expect(ShortcutKey.key(commandLayer: "W", commandShiftLayer: "W") == "w")
    }

    @available(macOS 13, *)
    @Test("The Cmd+Shift digit is used on French or Czech layouts", .timeLimit(.minutes(1)))
    func commandShiftDigit() {
        #expect(ShortcutKey.key(commandLayer: "&", commandShiftLayer: "1") == "1")
        #expect(ShortcutKey.key(commandLayer: "ç", commandShiftLayer: "9") == "9")
        #expect(ShortcutKey.key(commandLayer: "+", commandShiftLayer: "1") == "1")
        #expect(ShortcutKey.key(commandLayer: "ř", commandShiftLayer: "5") == "5")
    }

    @available(macOS 13, *)
    @Test("A Cmd+Shift 0 is a digit too; missing characters give an empty key", .timeLimit(.minutes(1)))
    func commandShiftZeroAndMissingCharacters() {
        #expect(ShortcutKey.key(commandLayer: "à", commandShiftLayer: "0") == "0")
        #expect(ShortcutKey.key(commandLayer: nil, commandShiftLayer: nil) == "")
    }

}
