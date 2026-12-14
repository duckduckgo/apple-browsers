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

import AppKit
import Testing

@testable import DuckDuckGo_Privacy_Browser

@Suite("Command shortcut key on any keyboard layout")
struct ShortcutKeyTests {

    private func key(command: String?, shift: String?, control: String?, read: ((NSEvent.ModifierFlags) -> Void)? = nil) -> String {
        ShortcutKey.key { flags in
            read?(flags)
            switch flags {
            case .command: return command
            case [.command, .shift]: return shift
            case [.command, .control]: return control
            default: return nil
            }
        }
    }

    @available(macOS 13, *)
    @Test("The Command layer is used on US, Russian, Greek or Hebrew layouts", .timeLimit(.minutes(1)))
    func commandLayer() {
        #expect(key(command: "1", shift: "!", control: "1") == "1")
        #expect(key(command: "9", shift: "(", control: "\u{1B}") == "9")
        #expect(key(command: "t", shift: "T", control: "\u{14}") == "t")
        #expect(key(command: "W", shift: "W", control: "\u{17}") == "w")
    }

    @available(macOS 13, *)
    @Test("The Shift digit is used on French or Czech layouts", .timeLimit(.minutes(1)))
    func shiftDigit() {
        #expect(key(command: "&", shift: "1", control: "1") == "1")
        #expect(key(command: "§", shift: "6", control: "\u{1D}") == "6")
        #expect(key(command: "ç", shift: "9", control: "\u{1C}") == "9")
        #expect(key(command: "+", shift: "1", control: "1") == "1")
        #expect(key(command: "à", shift: "0", control: "0") == "0")
    }

    @available(macOS 13, *)
    @Test("The Control digit is used when Shift gives none, as on Skolt Sámi", .timeLimit(.minutes(1)))
    func controlDigit() {
        #expect(key(command: "~", shift: "~", control: "1") == "1")
        #expect(key(command: "]", shift: "]", control: "9") == "9")
    }

    @available(macOS 13, *)
    @Test("Layers after the one that gives the key are not read", .timeLimit(.minutes(1)))
    func stopsAtFirstMatch() {
        var read: [NSEvent.ModifierFlags] = []
        #expect(key(command: "&", shift: "1", control: "1") { read.append($0) } == "1")
        #expect(read == [.command, [.command, .shift]])
    }

    @available(macOS 13, *)
    @Test("No digit in any layer keeps the Command layer; missing characters give an empty key", .timeLimit(.minutes(1)))
    func noDigit() {
        #expect(key(command: "!", shift: "!", control: "!") == "!")
        #expect(key(command: nil, shift: nil, control: nil) == "")
    }

}
