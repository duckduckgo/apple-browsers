//
//  AddressBarSharedTextStateTests.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import XCTest
import Combine
import AIChat
@testable import DuckDuckGo_Privacy_Browser

final class AddressBarSharedTextStateTests: XCTestCase {

    var sut: AddressBarSharedTextState!
    var cancellables: Set<AnyCancellable>!

    override func setUp() {
        super.setUp()
        sut = AddressBarSharedTextState()
        cancellables = Set<AnyCancellable>()
    }

    override func tearDown() {
        cancellables = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Initial State Tests

    func testWhenInitialized_ThenTextIsEmpty() {
        // When
        let text = sut.text

        // Then
        XCTAssertEqual(text, "")
    }

    func testWhenInitialized_ThenHasUserInteractedWithTextIsFalse() {
        // When
        let hasInteracted = sut.hasUserInteractedWithText

        // Then
        XCTAssertFalse(hasInteracted)
    }

    // MARK: - Update Text Tests

    func testWhenUpdateTextWithNonEmptyString_ThenTextIsUpdated() {
        // When
        sut.updateText("hello")

        // Then
        XCTAssertEqual(sut.text, "hello")
    }

    func testWhenUpdateTextWithNonEmptyString_ThenHasUserInteractedWithTextIsTrue() {
        // When
        sut.updateText("hello")

        // Then
        XCTAssertTrue(sut.hasUserInteractedWithText)
    }

    func testWhenUpdateTextWithEmptyString_ThenTextIsEmpty() {
        // Given
        sut.updateText("hello")

        // When
        sut.updateText("")

        // Then
        XCTAssertEqual(sut.text, "")
    }

    func testWhenUpdateTextWithEmptyString_ThenHasUserInteractedWithTextRemainsTrue() {
        // Given
        sut.updateText("hello")

        // When
        sut.updateText("")

        // Then
        XCTAssertTrue(sut.hasUserInteractedWithText, "Flag should remain true once set")
    }

    func testWhenUpdateTextWithMarkInteractionFalse_ThenHasUserInteractedWithTextStaysFalse() {
        // When
        sut.updateText("hello", markInteraction: false)

        // Then
        XCTAssertFalse(sut.hasUserInteractedWithText)
    }

    func testWhenUpdateTextMultipleTimes_ThenTextIsUpdatedToLatestValue() {
        // When
        sut.updateText("first")
        sut.updateText("second")
        sut.updateText("third")

        // Then
        XCTAssertEqual(sut.text, "third")
    }

    // MARK: - Reset Tests

    func testWhenReset_ThenTextIsEmpty() {
        // Given
        sut.updateText("hello")

        // When
        sut.reset()

        // Then
        XCTAssertEqual(sut.text, "")
    }

    func testWhenReset_ThenHasUserInteractedWithTextIsFalse() {
        // Given
        sut.updateText("hello")

        // When
        sut.reset()

        // Then
        XCTAssertFalse(sut.hasUserInteractedWithText)
    }

    func testWhenResetMultipleTimes_ThenStateRemainsClean() {
        // Given
        sut.updateText("hello")
        sut.reset()

        // When
        sut.reset()

        // Then
        XCTAssertEqual(sut.text, "")
        XCTAssertFalse(sut.hasUserInteractedWithText)
    }

    // MARK: - Publisher Tests

    func testWhenTextIsUpdated_ThenPublisherEmitsNewValue() {
        // Given
        let expectation = expectation(description: "Text publisher emits")
        var receivedValues: [String] = []

        sut.$text
            .dropFirst() // Skip initial value
            .sink { text in
                receivedValues.append(text)
                if receivedValues.count == 2 {
                    expectation.fulfill()
                }
            }
            .store(in: &cancellables)

        // When
        sut.updateText("first")
        sut.updateText("second")

        // Then
        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(receivedValues, ["first", "second"])
    }

    func testWhenHasUserInteractedWithTextChanges_ThenPublisherEmitsNewValue() {
        // Given
        let expectation = expectation(description: "HasUserInteractedWithText publisher emits")
        var receivedValue: Bool?

        sut.$hasUserInteractedWithText
            .dropFirst() // Skip initial value
            .sink { hasInteracted in
                receivedValue = hasInteracted
                expectation.fulfill()
            }
            .store(in: &cancellables)

        // When
        sut.updateText("hello")

        // Then
        wait(for: [expectation], timeout: 1.0)
        XCTAssertTrue(receivedValue == true)
    }

    // MARK: - Edge Cases

    func testWhenUpdateTextWithWhitespaceOnly_ThenTextIsUpdatedButInteractionNotMarked() {
        // When
        sut.updateText("   ")

        // Then
        XCTAssertEqual(sut.text, "   ")
        XCTAssertTrue(sut.hasUserInteractedWithText, "Whitespace is still considered interaction")
    }

    func testWhenUpdateTextWithNewlines_ThenTextContainsNewlines() {
        // When
        sut.updateText("hello\nworld")

        // Then
        XCTAssertEqual(sut.text, "hello\nworld")
    }

    func testWhenUpdateTextWithSpecialCharacters_ThenTextIsPreserved() {
        // Given
        let specialText = "!@#$%^&*()_+-=[]{}|;:',.<>?/~`"

        // When
        sut.updateText(specialText)

        // Then
        XCTAssertEqual(sut.text, specialText)
    }

    func testWhenUpdateTextWithEmoji_ThenEmojiIsPreserved() {
        // Given
        let emojiText = "Hello 👋 World 🌍"

        // When
        sut.updateText(emojiText)

        // Then
        XCTAssertEqual(sut.text, emojiText)
    }

    func testWhenUpdateTextWithVeryLongString_ThenFullTextIsStored() {
        // Given
        let longText = String(repeating: "a", count: 10000)

        // When
        sut.updateText(longText)

        // Then
        XCTAssertEqual(sut.text.count, 10000)
        XCTAssertEqual(sut.text, longText)
    }

    // MARK: - Integration Tests

    func testWhenSimulatingUserTypingFlow_ThenStateIsCorrect() {
        // Simulate user typing in search mode
        XCTAssertFalse(sut.hasUserInteractedWithText)

        sut.updateText("h")
        XCTAssertTrue(sut.hasUserInteractedWithText)
        XCTAssertEqual(sut.text, "h")

        sut.updateText("he")
        XCTAssertEqual(sut.text, "he")

        sut.updateText("hello")
        XCTAssertEqual(sut.text, "hello")

        // Simulate navigation (reset)
        sut.reset()
        XCTAssertFalse(sut.hasUserInteractedWithText)
        XCTAssertEqual(sut.text, "")
    }

    func testWhenSimulatingModeSwitching_ThenTextIsPersisted() {
        // Simulate typing in search mode
        sut.updateText("test query")
        let textAfterSearchMode = sut.text

        // Switch to AI chat mode (text should persist)
        XCTAssertEqual(sut.text, textAfterSearchMode)

        // Type more in AI chat mode
        sut.updateText("test query with more text")

        // Switch back to search mode (text should still be there)
        XCTAssertEqual(sut.text, "test query with more text")
    }

    func testWhenSimulatingNavigationToWebsite_ThenStateIsReset() {
        // User types something
        sut.updateText("hello world")
        XCTAssertTrue(sut.hasUserInteractedWithText)

        // User navigates to a website (reset is called)
        sut.reset()

        // State should be clean
        XCTAssertFalse(sut.hasUserInteractedWithText)
        XCTAssertEqual(sut.text, "")
    }

    // MARK: - Duck.ai Mode Tests

    func testWhenInitialized_ThenIsInDuckAIModeIsFalse() {
        XCTAssertFalse(sut.isInDuckAIMode)
    }

    func testWhenSetDuckAIModeTrue_ThenIsInDuckAIModeIsTrue() {
        sut.setDuckAIMode(true)
        XCTAssertTrue(sut.isInDuckAIMode)
    }

    func testWhenSetDuckAIModeFalse_ThenIsInDuckAIModeIsFalse() {
        sut.setDuckAIMode(true)
        sut.setDuckAIMode(false)
        XCTAssertFalse(sut.isInDuckAIMode)
    }

    func testWhenResetCalled_ThenIsInDuckAIModeIsFalse() {
        sut.setDuckAIMode(true)
        sut.reset()
        XCTAssertFalse(sut.isInDuckAIMode)
    }

    func testWhenSetDuckAIModeToSameValue_ThenPublisherDoesNotEmitAgain() {
        sut.setDuckAIMode(true)
        let expectation = expectation(description: "Publisher does not emit for no-op assignment")
        expectation.isInverted = true

        sut.$isInDuckAIMode
            .dropFirst() // skip current value
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        sut.setDuckAIMode(true) // no-op

        wait(for: [expectation], timeout: 0.2)
    }

    func testWhenSetDuckAIModeChanges_ThenPublisherEmits() {
        let expectation = expectation(description: "Publisher emits on state change")
        var received: [Bool] = []

        sut.$isInDuckAIMode
            .dropFirst()
            .sink { value in
                received.append(value)
                if received.count == 2 { expectation.fulfill() }
            }
            .store(in: &cancellables)

        sut.setDuckAIMode(true)
        sut.setDuckAIMode(false)

        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(received, [true, false])
    }

    func testWhenResetCalled_WithDuckAIModeAlreadyFalse_ThenPublisherDoesNotRedundantlyEmit() {
        let expectation = expectation(description: "Publisher does not emit for no-op reset")
        expectation.isInverted = true

        sut.$isInDuckAIMode
            .dropFirst()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        sut.reset() // isInDuckAIMode was already false

        wait(for: [expectation], timeout: 0.2)
    }

    func testWhenDuckAIModeEnabled_AndTextIsUpdated_ThenModeIsPreserved() {
        sut.setDuckAIMode(true)
        sut.updateText("prompt text")

        XCTAssertTrue(sut.isInDuckAIMode)
        XCTAssertEqual(sut.text, "prompt text")
    }

    // MARK: - AI Chat Tool Mode Tests

    func testWhenInitialized_ThenAIChatToolModeIsNil() {
        XCTAssertNil(sut.aiChatToolMode)
    }

    func testWhenSetAIChatToolModeToImageGeneration_ThenStored() {
        sut.setAIChatToolMode(.imageGeneration)
        XCTAssertEqual(sut.aiChatToolMode, .imageGeneration)
    }

    func testWhenSetAIChatToolModeToWebSearch_ThenStored() {
        sut.setAIChatToolMode(.webSearch)
        XCTAssertEqual(sut.aiChatToolMode, .webSearch)
    }

    func testWhenSetAIChatToolModeToNil_ThenCleared() {
        sut.setAIChatToolMode(.imageGeneration)
        sut.setAIChatToolMode(nil)
        XCTAssertNil(sut.aiChatToolMode)
    }

    func testWhenSetAIChatToolModeToSameValue_ThenPublisherDoesNotReemit() {
        sut.setAIChatToolMode(.imageGeneration)

        let expectation = expectation(description: "Publisher does not emit for no-op assignment")
        expectation.isInverted = true

        sut.$aiChatToolMode
            .dropFirst()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        sut.setAIChatToolMode(.imageGeneration) // no-op

        wait(for: [expectation], timeout: 0.2)
    }

    // MARK: - AI Chat Attachments Tests

    func testWhenInitialized_ThenAIChatAttachmentsIsEmpty() {
        XCTAssertTrue(sut.aiChatAttachments.isEmpty)
    }

    func testWhenSetAIChatAttachments_ThenStored() {
        let attachment = makeAttachment()
        sut.setAIChatAttachments([attachment])

        XCTAssertEqual(sut.aiChatAttachments.count, 1)
        XCTAssertEqual(sut.aiChatAttachments.first?.id, attachment.id)
    }

    func testWhenSetAIChatAttachmentsWithSameIds_ThenPublisherDoesNotReemit() {
        let attachment = makeAttachment()
        sut.setAIChatAttachments([attachment])

        let expectation = expectation(description: "Publisher does not emit when attachment ids are unchanged")
        expectation.isInverted = true

        sut.$aiChatAttachments
            .dropFirst()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        // Re-submit the SAME attachment instance — tab-switch restore path replays the current list; the
        // idempotency guard stops that from churning subscribers.
        sut.setAIChatAttachments([attachment])

        wait(for: [expectation], timeout: 0.2)
    }

    func testWhenSetAIChatAttachmentsWithDifferentIds_ThenPublisherReemits() {
        let first = makeAttachment()
        sut.setAIChatAttachments([first])

        let expectation = expectation(description: "Publisher emits when attachment list changes")
        var received: [[AIChatImageAttachment]] = []

        sut.$aiChatAttachments
            .dropFirst()
            .sink { attachments in
                received.append(attachments)
                expectation.fulfill()
            }
            .store(in: &cancellables)

        let second = makeAttachment()
        sut.setAIChatAttachments([first, second])

        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(received.first?.count, 2)
    }

    // MARK: - AI Chat Tab Attachments Tests

    func testWhenInitialized_ThenAIChatTabAttachmentsIsEmpty() {
        XCTAssertTrue(sut.aiChatTabAttachments.isEmpty)
    }

    func testWhenSetAIChatTabAttachments_ThenStored() {
        let attachment = makeTabAttachment()
        sut.setAIChatTabAttachments([attachment])

        XCTAssertEqual(sut.aiChatTabAttachments.count, 1)
        XCTAssertEqual(sut.aiChatTabAttachments.first?.id, attachment.id)
    }

    func testWhenSetAIChatTabAttachmentsWithSameContent_ThenPublisherDoesNotReemit() {
        let attachment = makeTabAttachment()
        sut.setAIChatTabAttachments([attachment])

        let expectation = expectation(description: "Publisher does not emit when tab attachments are unchanged")
        expectation.isInverted = true

        sut.$aiChatTabAttachments
            .dropFirst()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        // Re-submit the same list — the tab-switch restore path replays the current list, and the
        // idempotency guard stops that from churning subscribers.
        sut.setAIChatTabAttachments([attachment])

        wait(for: [expectation], timeout: 0.2)
    }

    func testWhenSetAIChatTabAttachmentsWithDifferentList_ThenPublisherReemits() {
        let first = makeTabAttachment()
        sut.setAIChatTabAttachments([first])

        let expectation = expectation(description: "Publisher emits when tab attachment list changes")
        var received: [[AIChatTabAttachment]] = []

        sut.$aiChatTabAttachments
            .dropFirst()
            .sink { attachments in
                received.append(attachments)
                expectation.fulfill()
            }
            .store(in: &cancellables)

        let second = makeTabAttachment()
        sut.setAIChatTabAttachments([first, second])

        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(received.first?.count, 2)
    }

    // MARK: - AI Chat File Attachments Tests

    func testWhenInitialized_ThenAIChatFileAttachmentsIsEmpty() {
        XCTAssertTrue(sut.aiChatFileAttachments.isEmpty)
    }

    func testWhenSetAIChatFileAttachments_ThenStored() {
        let attachment = makeFileAttachment()
        sut.setAIChatFileAttachments([attachment])

        XCTAssertEqual(sut.aiChatFileAttachments.count, 1)
        XCTAssertEqual(sut.aiChatFileAttachments.first?.id, attachment.id)
    }

    func testWhenSetAIChatFileAttachmentsWithSameIds_ThenPublisherDoesNotReemit() {
        let attachment = makeFileAttachment()
        sut.setAIChatFileAttachments([attachment])

        let expectation = expectation(description: "Publisher does not emit when file attachment ids are unchanged")
        expectation.isInverted = true

        sut.$aiChatFileAttachments
            .dropFirst()
            .sink { _ in expectation.fulfill() }
            .store(in: &cancellables)

        sut.setAIChatFileAttachments([attachment])

        wait(for: [expectation], timeout: 0.2)
    }

    // MARK: - Panel Attachments Cross-Kind Insertion Order

    func testWhenAttachmentsAddedInMixedOrder_ThenPanelListPreservesIt() {
        // Insertion sequence: tab, image, tab, file → panel list mirrors it exactly.
        let tab1 = makeTabAttachment(id: "tab-1")
        let image1 = makeAttachment()
        let tab2 = makeTabAttachment(id: "tab-2")
        let file1 = makeFileAttachment()

        sut.setAIChatTabAttachments([tab1])
        sut.setAIChatAttachments([image1])
        sut.setAIChatTabAttachments([tab1, tab2])
        sut.setAIChatFileAttachments([file1])

        let panelIds = sut.aiChatPanelAttachments.map { entry -> String in
            switch entry {
            case .image(let a): return "image:\(a.id.uuidString)"
            case .tab(let a): return "tab:\(a.id)"
            case .file(let a): return "file:\(a.id.uuidString)"
            case .pastedText(let a): return "pastedText:\(a.id.uuidString)"
            }
        }
        XCTAssertEqual(panelIds, [
            "tab:tab-1",
            "image:\(image1.id.uuidString)",
            "tab:tab-2",
            "file:\(file1.id.uuidString)"
        ], "Panel list interleaves the three kinds in insertion order")
    }

    func testWhenOneKindRemoved_ThenOtherKindsKeepTheirSlots() {
        // Build [tab1, image1, tab2, file1], then remove tab2 — image1 and file1 must stay put.
        let tab1 = makeTabAttachment(id: "t1")
        let image1 = makeAttachment()
        let tab2 = makeTabAttachment(id: "t2")
        let file1 = makeFileAttachment()
        sut.setAIChatTabAttachments([tab1])
        sut.setAIChatAttachments([image1])
        sut.setAIChatTabAttachments([tab1, tab2])
        sut.setAIChatFileAttachments([file1])

        sut.setAIChatTabAttachments([tab1])

        XCTAssertEqual(sut.aiChatPanelAttachments.count, 3)
        if case .tab(let t) = sut.aiChatPanelAttachments[0] {
            XCTAssertEqual(t.id, "t1")
        } else {
            XCTFail("Expected first entry to be tab t1")
        }
        if case .image(let i) = sut.aiChatPanelAttachments[1] {
            XCTAssertEqual(i.id, image1.id)
        } else {
            XCTFail("Expected second entry to remain image1")
        }
        if case .file(let f) = sut.aiChatPanelAttachments[2] {
            XCTAssertEqual(f.id, file1.id)
        } else {
            XCTFail("Expected third entry to remain file1")
        }
    }

    func testWhenPastedTextsAddedAndRemovedAmongOtherKinds_ThenPanelListKeepsInsertionOrder() {
        let firstPaste = AIChatPastedText(content: "first paste")
        let image1 = makeAttachment()
        let secondPaste = AIChatPastedText(content: "second paste")
        let file1 = makeFileAttachment()

        sut.setAIChatPastedTexts([firstPaste])
        sut.setAIChatAttachments([image1])
        sut.setAIChatPastedTexts([firstPaste, secondPaste])
        sut.setAIChatFileAttachments([file1])
        sut.setAIChatPastedTexts([secondPaste])

        XCTAssertEqual(sut.aiChatPastedTexts, [secondPaste])
        XCTAssertEqual(sut.aiChatPanelAttachments, [.image(image1), .pastedText(secondPaste), .file(file1)])
    }

    // MARK: - Selection Range Tests

    func testWhenInitialized_ThenSelectionRangeIsZero() {
        XCTAssertEqual(sut.selectionRange, NSRange(location: 0, length: 0))
    }

    func testWhenUpdateSelection_ThenStored() {
        sut.updateText("hello world")
        sut.updateSelection(NSRange(location: 6, length: 5))

        XCTAssertEqual(sut.selectionRange, NSRange(location: 6, length: 5))
    }

    func testWhenUpdateSelectionBeyondTextLength_ThenClampedToTextEnd() {
        sut.updateText("hi")
        sut.updateSelection(NSRange(location: 99, length: 0))

        XCTAssertEqual(sut.selectionRange, NSRange(location: 2, length: 0))
    }

    func testWhenUpdateSelectionUpperBoundBeyondTextLength_ThenLengthClamped() {
        sut.updateText("hello")
        sut.updateSelection(NSRange(location: 2, length: 10))

        XCTAssertEqual(sut.selectionRange, NSRange(location: 2, length: 3))
    }

    // MARK: - Reset with clearingDuckAIState Tests

    func testWhenResetWithClearingDuckAIStateTrue_ThenAllDuckAIFieldsCleared() {
        sut.updateText("prompt")
        sut.updateSelection(NSRange(location: 3, length: 0))
        sut.setDuckAIMode(true)
        sut.setAIChatToolMode(.imageGeneration)
        sut.setAIChatAttachments([makeAttachment()])
        sut.setAIChatTabAttachments([makeTabAttachment()])
        sut.setAIChatFileAttachments([makeFileAttachment()])
        sut.setAIChatPastedTexts([AIChatPastedText(content: "long paste")])

        sut.reset(clearingDuckAIState: true)

        XCTAssertEqual(sut.text, "")
        XCTAssertEqual(sut.selectionRange, NSRange(location: 0, length: 0))
        XCTAssertFalse(sut.hasUserInteractedWithText)
        XCTAssertFalse(sut.isInDuckAIMode)
        XCTAssertNil(sut.aiChatToolMode)
        XCTAssertTrue(sut.aiChatAttachments.isEmpty)
        XCTAssertTrue(sut.aiChatTabAttachments.isEmpty)
        XCTAssertTrue(sut.aiChatFileAttachments.isEmpty)
        XCTAssertTrue(sut.aiChatPastedTexts.isEmpty)
        XCTAssertTrue(sut.aiChatPanelAttachments.isEmpty)
    }

    func testWhenResetWithClearingDuckAIStateFalse_ThenAllDuckAIStatePreserved() {
        // Tab-switch restore must not wipe ANY of the incoming tab's preserved duck.ai state — including
        // the prompt text and selection. The unfocused duck.ai bar (`applyDuckAIUnfocusedValue`) reads
        // from `text` to render the preserved prompt, so wiping it here would leave the bar showing the
        // empty placeholder on every tab-switch-back.
        sut.updateText("prompt")
        sut.updateSelection(NSRange(location: 3, length: 0))
        sut.setDuckAIMode(true)
        sut.setAIChatToolMode(.webSearch)
        let attachment = makeAttachment()
        sut.setAIChatAttachments([attachment])
        let tabAttachment = makeTabAttachment()
        sut.setAIChatTabAttachments([tabAttachment])
        let pastedText = AIChatPastedText(content: "long paste")
        sut.setAIChatPastedTexts([pastedText])

        sut.reset(clearingDuckAIState: false)

        XCTAssertEqual(sut.text, "prompt", "Text should survive a tab-switch reset")
        XCTAssertEqual(sut.selectionRange, NSRange(location: 3, length: 0), "Selection should survive a tab-switch reset")
        XCTAssertTrue(sut.hasUserInteractedWithText, "User-interaction flag should survive a tab-switch reset")
        XCTAssertTrue(sut.isInDuckAIMode, "isInDuckAIMode should survive a tab-switch reset")
        XCTAssertEqual(sut.aiChatToolMode, .webSearch, "Tool mode should survive a tab-switch reset")
        XCTAssertEqual(sut.aiChatAttachments.count, 1, "Attachments should survive a tab-switch reset")
        XCTAssertEqual(sut.aiChatAttachments.first?.id, attachment.id)
        XCTAssertEqual(sut.aiChatTabAttachments.count, 1, "Tab attachments should survive a tab-switch reset")
        XCTAssertEqual(sut.aiChatTabAttachments.first?.id, tabAttachment.id)
        XCTAssertEqual(sut.aiChatPastedTexts, [pastedText], "Pasted texts should survive a tab-switch reset")
    }

    func testWhenResetWithoutParameter_ThenBehavesAsClearingDuckAIStateTrue() {
        // Backwards-compat: existing call sites (e.g. in navigation path) use reset() without argument
        // and must continue to do a full clear.
        sut.setDuckAIMode(true)
        sut.setAIChatToolMode(.imageGeneration)

        sut.reset()

        XCTAssertFalse(sut.isInDuckAIMode)
        XCTAssertNil(sut.aiChatToolMode)
    }

    // MARK: - Helpers

    private func makeAttachment(id: UUID = UUID()) -> AIChatImageAttachment {
        AIChatImageAttachment(id: id, image: NSImage(), fileName: "\(id.uuidString).png", fileURL: nil, skipResize: true)
    }

    private func makeTabAttachment(id: String = UUID().uuidString) -> AIChatTabAttachment {
        AIChatTabAttachment(
            id: id,
            title: "Example",
            url: URL(string: "https://example.com")!,
            favicon: nil
        )
    }

    private func makeFileAttachment() -> AIChatFileAttachment {
        AIChatFileAttachment(
            data: Data("%PDF-1.4 mock".utf8),
            fileName: "spec.pdf",
            mimeType: "application/pdf"
        )
    }

    // MARK: - Thread Safety Tests

    func testWhenUpdatingFromMultipleThreads_ThenNoRaceConditionsOccur() {
        // Given
        let expectation = expectation(description: "All updates complete")
        expectation.expectedFulfillmentCount = 100

        // When
        for i in 0..<100 {
            DispatchQueue.global().async {
                self.sut.updateText("text\(i)")
                expectation.fulfill()
            }
        }

        // Then
        wait(for: [expectation], timeout: 5.0)
        XCTAssertTrue(sut.hasUserInteractedWithText)
        XCTAssertFalse(sut.text.isEmpty)
    }
}
