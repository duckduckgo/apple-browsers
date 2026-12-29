//
//  TabDropTests.swift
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

@MainActor
@Suite("Tab drop rules shared by the tab bar and the tab sidebar")
struct TabDropTests {

    private func info(_ types: [NSPasteboard.PasteboardType: String], mask: NSDragOperation = .private) -> MockDraggingInfo {
        let pasteboard = NSPasteboard(name: .init("TabDropTests-\(UUID().uuidString)"))
        pasteboard.declareTypes(Array(types.keys), owner: nil)
        for (type, value) in types { pasteboard.setString(value, forType: type) }
        return MockDraggingInfo(draggingSourceOperationMask: mask, draggingPasteboard: pasteboard)
    }

    @available(macOS 13, *)
    @Test("A drop is a link, then text, then a tab dragged within the app", .timeLimit(.minutes(1)))
    func payloadClassification() {
        let url = URL(string: "https://duckduckgo.com")!
        #expect(TabDrop.payload(of: info([.URL: url.absoluteString])) == .url(url))
        #expect(TabDrop.payload(of: info([.string: "https://duckduckgo.com"])) == .url(url))
        #expect(TabDrop.payload(of: info([.string: "ducks"])) == .text)
        #expect(TabDrop.payload(of: info([TabBarViewItemPasteboardWriter.utiInternalType: ""])) == .tab)
        #expect(TabDrop.payload(of: info([TabBarViewItemPasteboardWriter.utiInternalType: ""], mask: .copy)) == nil)
    }

    private let frame = NSRect(x: 100, y: 100, width: 200, height: 40)

    @available(macOS 13, *)
    @Test("The tab bar opens a window more than 10pt above it or 100pt away", .timeLimit(.minutes(1)),
          arguments: [(NSPoint(x: 150, y: 145), false), (NSPoint(x: 150, y: 151), true), (NSPoint(x: 150, y: 50), false),
                      (NSPoint(x: 150, y: -1), true), (NSPoint(x: 390, y: 120), false), (NSPoint(x: 401, y: 120), true)])
    func tabBarRule(point: NSPoint, opensWindow: Bool) {
        #expect(TabDrop.opensNewWindow(droppedAt: point, outside: frame, pastEdges: [.maxY]) == opensWindow)
    }

    @available(macOS 13, *)
    @Test("The sidebar opens a window more than 10pt beside it or 100pt above or below", .timeLimit(.minutes(1)),
          arguments: [(NSPoint(x: 305, y: 120), false), (NSPoint(x: 311, y: 120), true), (NSPoint(x: 89, y: 120), true),
                      (NSPoint(x: 150, y: 230), false), (NSPoint(x: 150, y: 241), true), (NSPoint(x: 150, y: -1), true)])
    func sidebarRule(point: NSPoint, opensWindow: Bool) {
        #expect(TabDrop.opensNewWindow(droppedAt: point, outside: frame, pastEdges: [.minX, .maxX]) == opensWindow)
    }
}
