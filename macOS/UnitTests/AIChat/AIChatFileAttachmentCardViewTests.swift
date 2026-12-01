//
//  AIChatFileAttachmentCardViewTests.swift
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
import Testing
@testable import DuckDuckGo_Privacy_Browser

@MainActor
struct AIChatFileAttachmentCardViewTests {

    @available(iOS 16, macOS 13, *)
    @Test("A pasted-text card in the omnibar reads as its label and keeps its remove button reachable", .timeLimit(.minutes(1)))
    func pastedTextCardIsReachableInOmnibar() throws {
        let pastedText = AIChatPastedText(content: "\n  Planning a quieter weekend\nWe could skip the city trip.")
        let card = AIChatFileAttachmentCardView(pastedText: pastedText)
        var removed: UUID?
        card.onRemove = { removed = $0 }
        let root = AIChatOmnibarRootView()
        root.addSubview(card)

        let cardElement = try #require(descendants(of: root).first { ($0 as AnyObject) === card })
        #expect(cardElement.accessibilityRole() == .group)
        #expect(cardElement.accessibilityLabel() == "Edit pasted text, Planning a quieter weekend")

        let removeButton = try #require(descendants(of: card).first { $0.accessibilityLabel() == UserText.aiChatRemovePastedTextButton })
        #expect(removeButton.accessibilityRole() == .button)
        _ = removeButton.accessibilityPerformPress()
        #expect(removed == pastedText.id)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A single-line paste is not read out in full by VoiceOver", .timeLimit(.minutes(1)))
    func pastedTextCardCapsSpokenTitle() {
        let card = AIChatFileAttachmentCardView(pastedText: AIChatPastedText(content: String(repeating: "a", count: 5000)))

        #expect(card.accessibilityLabel() == "Edit pasted text, " + String(repeating: "a", count: 100))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A file card reads as the file's name and keeps its remove button reachable", .timeLimit(.minutes(1)))
    func fileCardIsReachable() throws {
        let attachment = AIChatFileAttachment(data: Data(), fileName: "weekend-notes.pdf", mimeType: "application/pdf")
        let card = AIChatFileAttachmentCardView(attachment: attachment)

        #expect(card.isAccessibilityElement())
        #expect(card.accessibilityLabel() == "Added file weekend-notes.pdf")
        #expect(descendants(of: card).contains { $0.accessibilityLabel() == UserText.aiChatRemoveAttachmentButtonAccessibility })
    }

    private func descendants(of element: NSAccessibilityProtocol) -> [NSAccessibilityProtocol] {
        // A control is listed through its cell; its label lives on the control.
        let children = element.accessibilityChildren()?.compactMap { ($0 as? NSCell)?.controlView ?? $0 as? NSAccessibilityProtocol } ?? []
        return children + children.filter { !($0 is NSControl) }.flatMap { descendants(of: $0) }
    }
}
