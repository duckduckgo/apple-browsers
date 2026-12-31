//
//  SelectionToolsMessagesTests.swift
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
import Testing
@testable import AIChat

struct SelectionToolsMessagesTests {

    private static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? {
        try? JSONDecoder().decode(type, from: Data(json.utf8))
    }

    // The selection-tools doc's selectionChanged example.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsASelection() throws {
        let report = try #require(Self.decode(SelectionReport.self, """
            {
                "text": "El perro de la casa es muy grande y le gusta correr por el parque.",
                "editable": false,
                "selectionType": "text",
                "language": "es",
                "rect": { "left": 320, "top": 181, "right": 960, "bottom": 229 },
                "devicePixelRatio": 1.25
            }
            """))

        #expect(report.text == "El perro de la casa es muy grande y le gusta correr por el parque.")
        #expect(report.editable == false)
        #expect(report.selectionType == .text)
        #expect(report.language == "es")
        #expect(report.rect == SelectionRect(left: 320, top: 181, right: 960, bottom: 229))
        #expect(report.devicePixelRatio == 1.25)
        #expect(report.selectedTextKey == nil)
    }

    // The doc's contextMenuOpened example, and the one a context menu without a selection sends.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsAContextMenuReport() throws {
        let withSelection = try #require(Self.decode(SelectionReport.self, """
            { "text": "El perro", "selectedTextKey": "a43a2364", "editable": false, "selectionType": "text", "language": "es",
              "rect": { "left": 320, "top": 181, "right": 392, "bottom": 205 }, "devicePixelRatio": 1.25 }
            """))
        let withoutSelection = try #require(Self.decode(SelectionReport.self, #"{ "text": "" }"#))

        #expect(withSelection.selectedTextKey == "a43a2364")
        #expect(withoutSelection.text.isEmpty)
        #expect(withoutSelection.rect == nil)
        #expect(withoutSelection.editable == false)
    }

    // The page can't be trusted: a field that doesn't hold what it should reads as missing.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsMalformedFieldsAsMissing() throws {
        let report = try #require(Self.decode(SelectionReport.self, """
            { "text": "Some text", "selectionType": "paragraph", "language": "<script>", "selectedTextKey": "not a key",
              "rect": { "left": 10, "top": 20, "right": 0, "bottom": 40 }, "devicePixelRatio": 0 }
            """))

        #expect(report.selectionType == nil)
        #expect(report.language == nil)
        #expect(report.selectedTextKey == nil)
        #expect(report.rect == nil)
        #expect(report.devicePixelRatio == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        (#"{ "text": "a", "selectionId": 0 }"#, 0),
        (#"{ "text": "a", "selectionId": 7 }"#, 7),
        (#"{ "text": "a", "selectionId": 1.5 }"#, nil),
        (#"{ "text": "a", "selectionId": -1 }"#, nil),
        (#"{ "text": "a", "selectionId": 1e300 }"#, nil),
        (#"{ "text": "a" }"#, nil),
    ] as [(String, Int?)])
    func readsTheSelectionsID_WhenItsAWholeNumber(_ json: String, expected: Int?) throws {
        #expect(try #require(Self.decode(SelectionReport.self, json)).selectionID == expected)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func rejectsASelectionIDOfTheWrongType() {
        #expect(Self.decode(SelectionReport.self, #"{ "text": "a", "selectionId": "7" }"#) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func cutsALanguageToItsPrimarySubtag() {
        #expect(Self.decode(SelectionReport.self, #"{ "text": "a", "language": "es-MX" }"#)?.language == "es")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func readsAMove() {
        let moved = Self.decode(SelectionMovedReport.self, #"{ "rect": { "left": 320, "top": 81, "right": 960, "bottom": 129 }, "devicePixelRatio": 1.25, "occluded": true }"#)
        let notOccluded = Self.decode(SelectionMovedReport.self, #"{ "rect": { "left": 1, "top": 2, "right": 3, "bottom": 4 }, "devicePixelRatio": 2 }"#)

        #expect(moved?.rect == SelectionRect(left: 320, top: 81, right: 960, bottom: 129))
        #expect(moved?.devicePixelRatio == 1.25)
        #expect(moved?.occluded == true)
        #expect(notOccluded?.occluded == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        #"{ "rect": { "left": 10, "top": 20, "right": 0, "bottom": 40 }, "devicePixelRatio": 1 }"#,
        #"{ "rect": { "left": 10, "top": 50, "right": 20, "bottom": 40 }, "devicePixelRatio": 1 }"#,
        #"{ "rect": { "left": 1, "top": 2, "right": 3, "bottom": 4 }, "devicePixelRatio": 0 }"#,
        #"{ "rect": { "left": 1, "top": 2, "right": 3, "bottom": 4 }, "devicePixelRatio": -1 }"#,
        #"{ "rect": { "left": 1, "top": 2, "right": 3, "bottom": 4 } }"#,
        #"{ "devicePixelRatio": 1 }"#,
    ])
    func rejectsAMoveThatCantBePlaced(_ json: String) {
        #expect(Self.decode(SelectionMovedReport.self, json) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func rejectsANonFiniteRectangle() {
        #expect(!SelectionRect(left: 0, top: 0, right: .infinity, bottom: 10).isValid)
        #expect(!SelectionRect(left: .nan, top: 0, right: 10, bottom: 10).isValid)
        #expect(SelectionRect(left: 0, top: 0, right: 0, bottom: 0).isValid)
    }
}
