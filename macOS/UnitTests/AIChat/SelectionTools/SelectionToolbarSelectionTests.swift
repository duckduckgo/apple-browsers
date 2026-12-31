//
//  SelectionToolbarSelectionTests.swift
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
import Foundation
import Testing
@testable import DuckDuckGo_Privacy_Browser

@Suite("Selection toolbar selection")
struct SelectionToolbarSelectionTests {

    private static let reported = selection()

    fileprivate static func selection(text: String = "Some text",
                                      editable: Bool = false,
                                      sourceLanguage: String? = "es",
                                      actions: [SelectionAction] = [.init(id: "explain-selection", options: nil),
                                                                    .init(id: "translate-selection", options: ["en", "fr"], parameter: "en")],
                                      rect: SelectionRect = .init(left: 0, top: 0, right: 10, bottom: 10),
                                      devicePixelRatio: Double = 1,
                                      maxVisibleActions: Int = 5,
                                      selectionType: SelectionType? = .text,
                                      selectionID: Int? = 1) -> SelectionToolbarSelection {
        SelectionToolbarSelection(text: text, editable: editable, sourceLanguage: sourceLanguage, actions: actions, rect: rect,
                                  devicePixelRatio: devicePixelRatio, maxVisibleActions: maxVisibleActions, selectionType: selectionType,
                                  pageURL: URL(string: "https://example.com/"), selectionID: selectionID)
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTheSameToolbarWhereverTheSelectionIs() {
        #expect(Self.reported.offersSame(as: Self.selection(rect: .init(left: 50, top: 60, right: 70, bottom: 80), devicePixelRatio: 2)))
    }

    // The same text selected again gets a new id from the page.
    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func offersTheSameToolbarWhateverThePagesID() {
        #expect(Self.reported.offersSame(as: Self.selection(selectionID: 2)))
    }

    @available(macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        SelectionToolbarSelectionTests.selection(text: "Other text"),
        SelectionToolbarSelectionTests.selection(editable: true),
        SelectionToolbarSelectionTests.selection(sourceLanguage: nil),
        SelectionToolbarSelectionTests.selection(maxVisibleActions: 3),
        SelectionToolbarSelectionTests.selection(selectionType: .code),
        SelectionToolbarSelectionTests.selection(actions: [.init(id: "explain-selection", options: nil)]),
        SelectionToolbarSelectionTests.selection(actions: [.init(id: "explain-selection", options: nil), .init(id: "translate-selection", options: ["en"], parameter: "en")]),
        SelectionToolbarSelectionTests.selection(actions: [.init(id: "explain-selection", options: nil), .init(id: "translate-selection", options: ["en", "fr"], parameter: "fr")]),
    ])
    func offersAnotherToolbar_WhenWhatItShowsDiffers(_ other: SelectionToolbarSelection) {
        #expect(!Self.reported.offersSame(as: other))
    }
}
