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

    /// A solid 16pt template icon, so any transparent pixel is a gap cut by the button.
    private func makeButton() -> DuckAITitleButton {
        let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        icon.isTemplate = true
        let button = DuckAITitleButton(frame: NSRect(x: 0, y: 0, width: 120, height: 28))
        button.wantsLayer = true
        button.image = icon
        button.imagePosition = .imageLeading
        button.title = "Ask Duck.ai"
        return button
    }

    /// Alpha of the button's icon at a point given in icon coordinates, origin top-left.
    private func iconAlpha(_ button: DuckAITitleButton, x: CGFloat, y: CGFloat) throws -> CGFloat {
        let image = try #require(button.image)
        let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let scale = CGFloat(rep.pixelsWide) / image.size.width
        return try #require(rep.colorAt(x: Int(x * scale), y: Int(y * scale))).alphaComponent
    }

    @available(iOS 16, macOS 13, *)
    @Test("The dot is hidden until shown and overlaps the icon's top-right corner", .timeLimit(.minutes(1)))
    func dotPosition() throws {
        let button = makeButton()
        button.layoutSubtreeIfNeeded()
        #expect(button.notificationLayer == nil)

        button.isNotificationVisible = true
        let dot = try #require(button.notificationLayer)
        let imageRect = try #require(button.cell?.imageRect(forBounds: button.bounds))
        #expect(!dot.isHidden)
        #expect(dot.frame.width == 6)
        #expect(abs(dot.frame.midX - (imageRect.maxX - 2.4)) < 0.001)
        #expect(abs(dot.frame.midY - (imageRect.minY + 2.4)) < 0.001)

        button.isNotificationVisible = false
        #expect(dot.isHidden)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A 5pt circle around the dot is cut out of the icon, and the rest stays", .timeLimit(.minutes(1)))
    func iconGap() throws {
        let button = makeButton()
        #expect(try iconAlpha(button, x: 13.6, y: 2.4) > 0.9)

        button.isNotificationVisible = true
        #expect(try iconAlpha(button, x: 13.6, y: 2.4) < 0.1)
        // Inside the gap, just short of its 5pt radius.
        #expect(try iconAlpha(button, x: 13.6 - 4.5, y: 2.4) < 0.1)
        // Outside it, and far from the corner.
        #expect(try iconAlpha(button, x: 13.6 - 6.5, y: 2.4) > 0.9)
        #expect(try iconAlpha(button, x: 8, y: 8) > 0.9)
        #expect(button.image?.isTemplate == true)

        button.isNotificationVisible = false
        #expect(try iconAlpha(button, x: 13.6, y: 2.4) > 0.9)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Setting a new icon while the dot shows keeps the gap", .timeLimit(.minutes(1)))
    func newIconKeepsGap() throws {
        let button = makeButton()
        button.isNotificationVisible = true
        button.image = makeButton().image
        #expect(try iconAlpha(button, x: 13.6, y: 2.4) < 0.1)
    }
}
