//
//  DuckAITitleButtonTests.swift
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
@Suite("Ask Duck.ai button notification dot")
struct DuckAITitleButtonTests {

    private func makeButton() -> DuckAITitleButton {
        let button = DuckAITitleButton(frame: NSRect(x: 0, y: 0, width: 120, height: 28))
        button.image = NSImage(size: NSSize(width: 16, height: 16))
        button.imagePosition = .imageLeading
        button.title = "Ask Duck.ai"
        button.wantsLayer = true
        button.restingBackgroundColor = .red
        button.mouseOverColor = .green
        button.mouseDownColor = .blue
        return button
    }

    private func ringColor(_ button: DuckAITitleButton) -> NSColor? {
        button.notificationLayer?.sublayers?.first?.borderColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
    }

    @available(iOS 16, macOS 13, *)
    @Test("The dot is hidden until shown and sits at the icon's top-right", .timeLimit(.minutes(1)))
    func dotPosition() throws {
        let button = makeButton()
        button.layoutSubtreeIfNeeded()
        #expect(button.notificationLayer == nil)

        button.isNotificationVisible = true
        let dot = try #require(button.notificationLayer)
        let imageRect = try #require(button.cell?.imageRect(forBounds: button.bounds))
        #expect(!dot.isHidden)
        #expect(dot.frame.midX == imageRect.maxX)
        #expect(dot.frame.midY == imageRect.minY)
        #expect(dot.frame.width == 6)

        button.isNotificationVisible = false
        #expect(dot.isHidden)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The ring takes the button's current background: rest, hover, press", .timeLimit(.minutes(1)))
    func ringFollowsBackground() {
        let button = makeButton()
        button.isNotificationVisible = true
        #expect(ringColor(button) == NSColor.red.usingColorSpace(.sRGB))

        button.isMouseOver = true
        #expect(ringColor(button) == NSColor.green.usingColorSpace(.sRGB))

        button.isMouseDown = true
        #expect(ringColor(button) == NSColor.blue.usingColorSpace(.sRGB))

        button.isMouseDown = false
        button.isMouseOver = false
        #expect(ringColor(button) == NSColor.red.usingColorSpace(.sRGB))
    }
}
