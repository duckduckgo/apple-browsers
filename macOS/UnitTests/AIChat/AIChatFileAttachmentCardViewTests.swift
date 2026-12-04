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
import DesignResourcesKit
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

    @available(iOS 16, macOS 13, *)
    @Test("Over the limit, each pasted-text card shows and speaks its own length, and drops it once back under", .timeLimit(.minutes(1)))
    func pastedTextCardsShowTheirLengthOnlyWhileOverTheLimit() {
        let short = AIChatPastedText(content: String(repeating: "a", count: 4_000))
        let long = AIChatPastedText(content: String(repeating: "b", count: 6_820))
        let file = AIChatFileAttachment(data: Data(), fileName: "weekend-notes.pdf", mimeType: "application/pdf")
        let carousel = AIChatAttachmentsCarouselView()
        carousel.setAttachments([.pastedText(short), .file(file)])
        #expect(visibleLabels(in: carousel).allSatisfy { !$0.hasSuffix("characters") })

        carousel.isPastedTextOverLimit = true
        carousel.setAttachments([.pastedText(short), .file(file), .pastedText(long)])

        // Grouped for the user's locale: "6,820" in en_US.
        let longCount = "\(6_820.formatted()) characters"
        #expect(visibleLabels(in: carousel).filter { $0.hasSuffix("characters") } == ["\(4_000.formatted()) characters", longCount])
        #expect(card(for: long.id, in: carousel)?.accessibilityLabel() == "Edit pasted text, \(long.title.prefix(100)), \(longCount)")
        #expect(card(for: file.id, in: carousel)?.accessibilityLabel() == "Added file weekend-notes.pdf")

        carousel.isPastedTextOverLimit = false

        #expect(visibleLabels(in: carousel).allSatisfy { !$0.hasSuffix("characters") })
        #expect(card(for: long.id, in: carousel)?.accessibilityLabel() == "Edit pasted text, \(long.title.prefix(100))")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A pasted-text card's label and count start right after its icon", .timeLimit(.minutes(1)))
    func pastedTextCardTextStartsAfterItsIcon() throws {
        let card = AIChatFileAttachmentCardView(pastedText: AIChatPastedText(content: String(repeating: "a", count: 8_000)))
        card.showsCharacterCount = true
        card.layoutSubtreeIfNeeded()

        let labels = subviews(of: card).compactMap { $0 as? NSTextField }.filter { !$0.isHiddenOrHasHiddenAncestor }
        #expect(labels.count == 2)
        // Icon (10 + 36) plus a 10-point gap; a label wider than its text could still draw it anywhere, so check the width too.
        for label in labels {
            let frame = try #require(label.superview).convert(label.alignmentRect(forFrame: label.frame), to: card)
            #expect(abs(frame.minX - 56) < 1, "\(label.stringValue) starts at \(frame.minX)")
            #expect(frame.width <= label.intrinsicContentSize.width + 1, "\(label.stringValue) is \(frame.width) wide")
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("An edited paste keeps its place in the row and its card shows the new text", .timeLimit(.minutes(1)))
    func editedPasteKeepsItsPlace() {
        let file = AIChatFileAttachment(data: Data(), fileName: "weekend-notes.pdf", mimeType: "application/pdf")
        let first = AIChatPastedText(content: "Alpha line\n" + String(repeating: "a", count: 4_000))
        let second = AIChatPastedText(content: "Beta line\n" + String(repeating: "b", count: 4_000))
        let carousel = AIChatAttachmentsCarouselView()
        carousel.setAttachments([.pastedText(first), .file(file), .pastedText(second)])

        let firstCard = card(for: first.id, in: carousel)
        let edited = AIChatPastedText(id: first.id, content: "Gamma line")
        carousel.setAttachments([.pastedText(edited), .file(file), .pastedText(second)])

        #expect(carousel.attachments == [.pastedText(edited), .file(file), .pastedText(second)])
        #expect(card(for: edited.id, in: carousel)?.accessibilityLabel() == "Edit pasted text, Gamma line")
        #expect(card(for: edited.id, in: carousel) === firstCard, "the card is kept, so VoiceOver still reads it first")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A pasted-text card's count takes the new palette's red when the palette changes", .timeLimit(.minutes(1)))
    func characterCountFollowsThePalette() throws {
        let palette = DesignSystemPalette.current
        DesignSystemPalette.current = .default
        defer { DesignSystemPalette.current = palette }
        let carousel = AIChatAttachmentsCarouselView()
        carousel.isPastedTextOverLimit = true
        carousel.setAttachments([.pastedText(AIChatPastedText(content: String(repeating: "a", count: 8_000)))])

        // A theme switch keeps the AppKit appearance, so it reaches the cards only through the container's theme update.
        DesignSystemPalette.current = .rose
        carousel.applyThemeStyle()

        let count = try #require(subviews(of: carousel).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasSuffix("characters") })
        let expected = resolved(NSColor(designSystemColor: .destructivePrimary, palette: .rose))
        #expect(expected != resolved(NSColor(designSystemColor: .destructivePrimary, palette: .default)))
        #expect(resolved(count.textColor) == expected)
    }

    private func resolved(_ color: NSColor?) -> NSColor? {
        var result: NSColor?
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { result = color?.usingColorSpace(.sRGB) }
        return result
    }

    private func card(for id: UUID, in view: NSView) -> AIChatFileAttachmentCardView? {
        subviews(of: view).lazy.compactMap { $0 as? AIChatFileAttachmentCardView }.first { $0.attachmentId == id }
    }

    /// In on-screen order; hidden labels count as absent.
    private func visibleLabels(in view: NSView) -> [String] {
        subviews(of: view).compactMap { $0 as? NSTextField }.filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
    }

    private func subviews(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + subviews(of: $0) }
    }

    private func descendants(of element: NSAccessibilityProtocol) -> [NSAccessibilityProtocol] {
        // A control is listed through its cell; its label lives on the control.
        let children = element.accessibilityChildren()?.compactMap { ($0 as? NSCell)?.controlView ?? $0 as? NSAccessibilityProtocol } ?? []
        return children + children.filter { !($0 is NSControl) }.flatMap { descendants(of: $0) }
    }
}
