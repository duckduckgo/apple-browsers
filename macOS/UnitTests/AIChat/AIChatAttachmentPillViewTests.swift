//
//  AIChatAttachmentPillViewTests.swift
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
struct AIChatAttachmentPillViewTests {

    private let tab = AIChatTabAttachment(id: "tab-1", title: "Tokamak - Wikipedia", url: URL(string: "https://en.wikipedia.org/wiki/Tokamak")!, favicon: nil)
    private let file = AIChatFileAttachment(data: Data(), fileName: "weekend-notes.pdf", mimeType: "application/pdf")
    private let pastedText = AIChatPastedText(content: "Planning a quieter weekend\nWe could skip the city trip.")
    private let image = AIChatImageAttachment(image: NSImage(size: NSSize(width: 1, height: 1)), fileName: "photo.png", skipResize: true)

    @available(iOS 16, macOS 13, *)
    @Test("With the redesign off, tab, file and pasted-text attachments keep their cards and the row keeps its height", .timeLimit(.minutes(1)))
    func redesignOffKeepsCards() {
        let carousel = AIChatAttachmentsCarouselView()
        carousel.setAttachments([.tab(tab), .file(file), .pastedText(pastedText)])

        #expect(subviews(of: carousel).contains { $0 is AIChatTabAttachmentCardView })
        #expect(subviews(of: carousel).filter { $0 is AIChatFileAttachmentCardView }.count == 2)
        #expect(!subviews(of: carousel).contains { $0 is AIChatAttachmentPillView })
        #expect(carousel.expandedHeight == AIChatAttachmentsCarouselView.expandedHeight)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the redesign on and off while attachments are shown swaps cards and pills in place", .timeLimit(.minutes(1)))
    func redesignTogglesWhileShown() {
        let carousel = AIChatAttachmentsCarouselView()
        carousel.setAttachments([.tab(tab), .image(image), .file(file), .pastedText(pastedText)])

        carousel.usesPills = true

        #expect(pills(in: carousel).map { $0.accessibilityLabel() ?? "" } == [
            "Tokamak - Wikipedia", "photo.png", "Added file weekend-notes.pdf", "Edit pasted text, Planning a quieter weekend",
        ])
        #expect(!subviews(of: carousel).contains { $0 is AIChatTabAttachmentCardView || $0 is AIChatFileAttachmentCardView })
        #expect(!subviews(of: carousel).contains { $0 is AIChatImageAttachmentThumbnailView })
        #expect(carousel.attachments == [.tab(tab), .image(image), .file(file), .pastedText(pastedText)])

        carousel.usesPills = false

        #expect(pills(in: carousel).isEmpty)
        #expect(subviews(of: carousel).filter { $0 is AIChatFileAttachmentCardView }.count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A pill-only row is shorter than the card row, images included", .timeLimit(.minutes(1)))
    func rowHeightFollowsThePills() {
        let carousel = AIChatAttachmentsCarouselView()
        carousel.usesPills = true
        carousel.setAttachments([.tab(tab), .pastedText(pastedText)])

        #expect(carousel.expandedHeight == AIChatAttachmentPillView.totalHeight + 2 * AIChatAttachmentsCarouselView.shadowMargin)
        #expect(carousel.expandedHeight < AIChatAttachmentsCarouselView.expandedHeight)

        carousel.setAttachments([.tab(tab), .image(image)])

        #expect(carousel.expandedHeight == AIChatAttachmentPillView.totalHeight + 2 * AIChatAttachmentsCarouselView.shadowMargin)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Image pill: photo fills the pill, remove circle sits inside the trailing edge and removes on click", .timeLimit(.minutes(1)))
    func imagePill() throws {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let photo = NSImage(size: NSSize(width: 4, height: 4))
        photo.addRepresentation(bitmap)
        let pill = AIChatAttachmentPillView(image: AIChatImageAttachment(image: photo, fileName: "p.png", skipResize: true))
        var removed = 0
        pill.onRemove = { removed += 1 }
        pill.layoutSubtreeIfNeeded()

        let button = try #require(subviews(of: pill).compactMap { $0 as? NSButton }.first)
        #expect(pill.layer?.masksToBounds == true)
        #expect(pill.layer?.sublayers?.first?.frame == pill.bounds)
        #expect(pill.layer?.sublayers?.first?.contentsGravity == .resizeAspectFill)
        #expect(pill.layer?.sublayers?.first?.contents != nil)
        #expect(pill.bounds.contains(button.frame))
        #expect(pill.bounds.maxX - button.frame.maxX == 10)
        #expect(pill.hitTest(NSPoint(x: button.frame.midX, y: button.frame.midY)) === button)
        button.performClick(nil)
        #expect(removed == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A full-size pasted-text pill shows its whole count, though the count is wider than the title", .timeLimit(.minutes(1)))
    func countFitsInFullSizePill() throws {
        let pill = AIChatAttachmentPillView(pastedText: AIChatPastedText(content: String(repeating: "x", count: 12_800)))
        pill.showsCharacterCount = true
        pill.frame.size = NSSize(width: 174, height: 40)
        pill.layoutSubtreeIfNeeded()

        let count = try #require(subviews(of: pill).compactMap { $0 as? NSTextField }.first { $0.stringValue == UserText.aiChatCharacterCount(12_800) })
        #expect(count.frame.width >= count.intrinsicContentSize.width - 0.5, "count \(count.frame.width) of \(count.intrinsicContentSize.width)")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A long title stays on one line, truncated inside a full-size pill", .timeLimit(.minutes(1)))
    func longTitleTruncates() throws {
        let short = AIChatAttachmentPillView(file: AIChatFileAttachment(data: Data(), fileName: "a.pdf", mimeType: "application/pdf"))
        let long = AIChatAttachmentPillView(file: AIChatFileAttachment(data: Data(), fileName: String(repeating: "Home_Assistant_", count: 10) + ".pdf",
                                                                       mimeType: "application/pdf"))

        for pill in [short, long] {
            pill.layoutSubtreeIfNeeded()
            #expect(pill.fittingSize == NSSize(width: 174, height: 40))
        }
        let label = try #require(subviews(of: long).compactMap { $0 as? NSTextField }.first)
        let titleFrame = long.convert(label.alignmentRect(forFrame: label.bounds), from: label)
        #expect(titleFrame.maxX <= 174 - 12 - 16 - 4 + 0.5, "the title ends before the remove button, at \(titleFrame.maxX)")
        #expect(titleFrame.height < 20, "one line")
        #expect(label.lineBreakMode == .byTruncatingTail)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each pill's remove button removes its own attachment, and a pasted-text pill opens the editor", .timeLimit(.minutes(1)))
    func removeAndEditReachTheCarouselCallbacks() throws {
        let carousel = AIChatAttachmentsCarouselView()
        carousel.usesPills = true
        var removedTab: String?, removedFile: UUID?, removedPaste: UUID?, edited: UUID?
        carousel.onTabAttachmentRemoveRequested = { removedTab = $0 }
        carousel.onFileAttachmentRemoveRequested = { removedFile = $0 }
        carousel.onPastedTextRemoveRequested = { removedPaste = $0 }
        carousel.onPastedTextEditRequested = { edited = $0 }
        carousel.setAttachments([.tab(tab), .file(file), .pastedText(pastedText)])

        let removeButtons = subviews(of: carousel).compactMap { $0 as? NSButton }
        #expect(removeButtons.map { $0.accessibilityLabel() ?? "" } == [
            UserText.aiChatRemoveAttachmentButtonAccessibility, UserText.aiChatRemoveAttachmentButtonAccessibility, UserText.aiChatRemovePastedTextButton,
        ])
        for button in removeButtons {
            _ = button.accessibilityPerformPress()
        }
        #expect(removedTab == tab.id)
        #expect(removedFile == file.id)
        #expect(removedPaste == pastedText.id)

        let pastePill = try #require(pills(in: carousel).last)
        #expect(pastePill.accessibilityPerformPress())
        #expect(edited == pastedText.id)
        #expect(pills(in: carousel).first?.accessibilityPerformPress() == false, "a tab pill has no editor")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A tab pill shows the tab's new title after it navigates", .timeLimit(.minutes(1)))
    func tabPillFollowsNavigation() {
        let carousel = AIChatAttachmentsCarouselView()
        carousel.usesPills = true
        carousel.setAttachments([.tab(tab)])
        let pill = pills(in: carousel).first

        carousel.setAttachments([.tab(AIChatTabAttachment(id: tab.id, title: "", url: URL(string: "https://duckduckgo.com/about")!, favicon: nil))])

        #expect(pills(in: carousel).first === pill)
        #expect(pill?.accessibilityLabel() == "duckduckgo.com")
        #expect(pill?.toolTip == "duckduckgo.com")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Only the pasted-text pill shows its own character count, and only while over the limit, clearing live", .timeLimit(.minutes(1)))
    func countShowsOnlyOnPastedTextOverLimit() {
        let carousel = AIChatAttachmentsCarouselView()
        carousel.usesPills = true
        carousel.setAttachments([.tab(tab), .file(file), .pastedText(pastedText)])
        let count = UserText.aiChatCharacterCount(pastedText.length)

        #expect(countLabels(in: carousel).isEmpty, "hidden while under the limit")

        carousel.isPastedTextOverLimit = true
        #expect(countLabels(in: carousel) == [count], "pasted-text pill only; tab and file pills have none")
        #expect(pills(in: carousel).last?.accessibilityLabel() == "Edit pasted text, Planning a quieter weekend, \(count)")

        carousel.isPastedTextOverLimit = false
        #expect(countLabels(in: carousel).isEmpty)
        #expect(pills(in: carousel).last?.accessibilityLabel() == "Edit pasted text, Planning a quieter weekend")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A pasted-text pill created while over the limit shows the count at once", .timeLimit(.minutes(1)))
    func countShowsOnNewPill() {
        let carousel = AIChatAttachmentsCarouselView()
        carousel.usesPills = true
        carousel.isPastedTextOverLimit = true
        carousel.setAttachments([.pastedText(pastedText)])

        #expect(countLabels(in: carousel) == [UserText.aiChatCharacterCount(pastedText.length)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Pills share the row's width equally, never wider than their full size and never narrower than their minimum, where the row scrolls",
          .timeLimit(.minutes(1)))
    func pillsShrinkWithTheRow() throws {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 100))
        let carousel = AIChatAttachmentsCarouselView()
        host.addSubview(carousel)
        NSLayoutConstraint.activate([
            carousel.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            // As soft as the constraints sizing the omnibar, which the pills must never outweigh.
            carousel.widthAnchor.constraint(equalTo: host.widthAnchor).priority(100),
            carousel.topAnchor.constraint(equalTo: host.topAnchor),
            carousel.heightAnchor.constraint(equalToConstant: carousel.expandedHeight),
        ])
        carousel.usesPills = true
        let scrollView = try #require(carousel.subviews.first as? NSScrollView)
        func layOut(width: CGFloat) -> [CGFloat] {
            host.setFrameSize(NSSize(width: width, height: 100))
            host.layoutSubtreeIfNeeded()
            #expect(carousel.frame.width == width, "the pills don't widen the row")
            return pills(in: carousel).map(\.frame.width)
        }
        let six: [AIChatPanelAttachment] = [.tab(tab), .image(image), .file(file), .pastedText(pastedText),
                                            .tab(AIChatTabAttachment(id: "tab-2", title: "MLB Standings", url: URL(string: "https://mlb.com")!, favicon: nil)),
                                            .pastedText(AIChatPastedText(content: "Second paste"))]

        carousel.setAttachments([.tab(tab)])
        #expect(layOut(width: 800) == [174], "full size while there is room")

        carousel.setAttachments(Array(six.prefix(3)))
        let shared = (400 - 4 - AIChatAttachmentsCarouselView.shadowMargin - 2 * 4) / 3 // 4 leading inset, shadow margin trailing, 4 between
        #expect(layOut(width: 400).allSatisfy { abs($0 - shared) < 1 }, "three pills split 400 points equally")
        #expect(scrollView.documentView!.frame.width <= scrollView.contentView.bounds.width + 0.5, "no scrolling while they fit")

        carousel.setAttachments(six)
        carousel.isPastedTextOverLimit = true // the count line shrinks with its pill too
        #expect(layOut(width: 400) == Array(repeating: AIChatAttachmentPillView.minimumWidth, count: 6))
        #expect(scrollView.documentView!.frame.width > scrollView.contentView.bounds.width, "the row scrolls below the minimum")
        for pill in pills(in: carousel) {
            let button = try #require(subviews(of: pill).compactMap { $0 as? NSButton }.first)
            #expect(pill.bounds.contains(pill.convert(button.bounds, from: button)), "the remove button stays inside its shrunk pill")
        }

        #expect(layOut(width: 1400) == Array(repeating: 174, count: 6), "widening the window grows them back")
    }

    /// The visible count lines, i.e. the unhidden text fields reading this paste's count.
    private func countLabels(in view: NSView) -> [String] {
        subviews(of: view).compactMap { $0 as? NSTextField }
            .filter { !$0.isHidden && $0.stringValue == UserText.aiChatCharacterCount(pastedText.length) }
            .map(\.stringValue)
    }

    private func pills(in view: NSView) -> [AIChatAttachmentPillView] {
        subviews(of: view).compactMap { $0 as? AIChatAttachmentPillView }
    }

    /// In on-screen order.
    private func subviews(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + subviews(of: $0) }
    }
}
