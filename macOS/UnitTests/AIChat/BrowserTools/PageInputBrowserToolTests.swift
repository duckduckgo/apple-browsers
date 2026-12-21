//
//  PageInputBrowserToolTests.swift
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

import AIChat
import AppKit
import Carbon.HIToolbox
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Page input browser tool")
struct PageInputBrowserToolTests {

    @available(iOS 16, macOS 13, *)
    @Test("Each action kind parses into its action, in order", .timeLimit(.minutes(1)))
    func parsesEveryActionKind() throws {
        let arguments: JSONValue = [
            "actions": [
                ["action": "click", "x": 10, "y": 20.5, "clickCount": 2],
                ["action": "key", "key": "Enter", "modifiers": ["command", "shift"]],
                ["action": "type", "text": "Hi"],
                ["action": "paste", "text": "a\tb"],
                ["action": "scroll", "x": 1, "y": 2, "deltaY": 300],
                ["action": "wait", "ms": 250]
            ]
        ]

        let actions = try #require(PageInputBrowserTool.actions(from: arguments))
        let enter = try #require(PageInputKey(name: "Enter"))

        #expect(actions == [
            .click(x: 10, y: 20.5, clickCount: 2),
            .key(enter, modifiers: [.command, .shift]),
            .type("Hi"),
            .paste("a\tb"),
            .scroll(x: 1, y: 2, deltaX: 0, deltaY: 300),
            .wait(milliseconds: 250)
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A call with any invalid action is rejected whole", .timeLimit(.minutes(1)))
    func rejectsInvalidActions() {
        let invalid: [JSONValue] = [
            ["action": "drag", "x": 1, "y": 1],
            ["action": "click", "x": 1],
            ["action": "click", "x": 1, "y": 1, "clickCount": 4],
            ["action": "key", "key": "NotAKey"],
            ["action": "key", "key": "a", "modifiers": ["meta"]],
            ["action": "type", "text": ""],
            ["action": "scroll", "x": 1, "y": 1],
            ["action": "wait", "ms": 5001]
        ]
        for action in invalid {
            #expect(PageInputBrowserTool.actions(from: ["actions": [["action": "wait", "ms": 1], action]]) == nil)
        }
        #expect(PageInputBrowserTool.actions(from: ["actions": []]) == nil)
        #expect(PageInputBrowserTool.actions(from: ["actions": .array(Array(repeating: ["action": "wait", "ms": 1], count: 51))]) == nil)
        #expect(PageInputBrowserTool.actions(from: [:]) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Keys map to US-layout key codes and the characters AppKit would send", .timeLimit(.minutes(1)))
    func mapsKeys() throws {
        let enter = try #require(PageInputKey(name: "enter"))
        #expect(enter.keyCode == UInt16(kVK_Return))
        #expect(enter.characters == "\r")

        let down = try #require(PageInputKey(name: "ArrowDown"))
        #expect(down.keyCode == UInt16(kVK_DownArrow))
        #expect(down.isFunctionKey)

        let letter = PageInputKey(character: "B")
        #expect(letter.keyCode == UInt16(kVK_ANSI_B))
        #expect(letter.characters == "B")

        #expect(PageInputKey(character: "\n") == enter)
        #expect(PageInputKey(character: "é").keyCode == 0)
    }
}
