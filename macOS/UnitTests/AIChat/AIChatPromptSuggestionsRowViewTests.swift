//
//  AIChatPromptSuggestionsRowViewTests.swift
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
@Suite("AIChat Prompt Suggestions Row View")
struct AIChatPromptSuggestionsRowViewTests {

    private let imageChips = AIChatPromptSuggestionsProvider.chipSets.image

    private func makeRow(width: CGFloat) -> AIChatPromptSuggestionsRowView {
        let row = AIChatPromptSuggestionsRowView(leadingInset: 13)
        row.frame = NSRect(x: 0, y: 0, width: width, height: AIChatPromptSuggestionsRowView.height)
        row.setChips(imageChips)
        row.layoutSubtreeIfNeeded()
        return row
    }

    private func makeRowInWindow(width: CGFloat) -> (NSWindow, AIChatPromptSuggestionsRowView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 100), styleMask: [], backing: .buffered, defer: true)
        let row = makeRow(width: width)
        window.contentView?.addSubview(row)
        row.layoutSubtreeIfNeeded()
        return (window, row)
    }

    private func tabEvent() throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                      context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A wide row shows every chip at its full width", .timeLimit(.minutes(1)))
    func wideRowShowsAll() {
        let row = makeRow(width: 1000)

        #expect(row.shownChipButtons.map(\.label) == imageChips.map(\.label))
        #expect(row.shownChipButtons.allSatisfy { $0.frame.width >= $0.intrinsicContentSize.width })
    }

    @available(iOS 16, macOS 13, *)
    @Test("A narrow row keeps every chip at full width and scrolls Tab's chip into view", .timeLimit(.minutes(1)))
    func narrowRowScrollsToFocusedChip() throws {
        let (window, row) = makeRowInWindow(width: 500)
        let last = try #require(row.shownChipButtons.last)
        let clipView = try #require(last.enclosingScrollView?.contentView)
        func isInView() -> Bool { clipView.bounds.contains(clipView.convert(last.bounds, from: last)) }

        #expect(row.shownChipButtons.map(\.label) == imageChips.map(\.label))
        #expect(row.shownChipButtons.allSatisfy { $0.frame.width >= $0.intrinsicContentSize.width })
        #expect(!isInView(), "\(clipView.bounds) \(clipView.convert(last.bounds, from: last))")

        #expect(row.focusFirstChip())
        for _ in imageChips.dropFirst() {
            (window.firstResponder as? AIChatOmnibarToolButton)?.keyDown(with: try tabEvent())
        }

        #expect(window.firstResponder === last)
        #expect(isInView(), "\(clipView.bounds) \(clipView.convert(last.bounds, from: last))")
    }

    @available(iOS 16, macOS 13, *)
    @Test("VoiceOver's press on a chip clicks it", .timeLimit(.minutes(1)))
    func accessibilityPress() throws {
        let row = makeRow(width: 1000)
        var clicked: [String] = []
        row.onChipClicked = { clicked.append($0.id) }
        let chip = try #require(row.shownChipButtons.dropFirst().first)

        #expect(chip.isAccessibilityElement())
        #expect(chip.accessibilityRole() == .button)
        #expect(chip.accessibilityLabel() == imageChips[1].label)
        #expect(chip.accessibilityPerformPress())
        #expect(clicked == [imageChips[1].id])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Tab moves through the shown chips, then leaves the row", .timeLimit(.minutes(1)))
    func tabCycle() throws {
        let (window, row) = makeRowInWindow(width: 1000)
        var leftRow = false
        row.onTabPressedOnLastChip = { leftRow = true }

        #expect(row.focusFirstChip())
        var visited: [String?] = []
        for _ in imageChips {
            let focused = window.firstResponder as? AIChatOmnibarToolButton
            visited.append(focused?.label)
            focused?.keyDown(with: try tabEvent())
        }

        #expect(visited == imageChips.map(\.label))
        #expect(leftRow)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A hidden row takes no focus", .timeLimit(.minutes(1)))
    func hiddenRowTakesNoFocus() {
        let row = makeRow(width: 1000)
        row.isHidden = true

        #expect(!row.focusFirstChip())
    }
}
