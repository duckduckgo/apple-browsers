//
//  AIChatPromptSuggestionsProviderTests.swift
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
import Combine
import DuckAiDataStore
import FeatureFlags_macOS
import Foundation
import NewTabPage
@_spi(Testing) import Persistence
import PrivacyConfig
import Testing

@_spi(Testing) import PixelKit

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("AIChat Prompt Suggestions Provider", .serialized)
struct AIChatPromptSuggestionsProviderTests {

    private let featureFlagger = MockFeatureFlagger()
    private let store = InMemoryThrowingKeyValueStore()
    private let storage = ObservableChatStorage()

    private func makeProvider() -> AIChatPromptSuggestionsProvider {
        AIChatPromptSuggestionsProvider(keyValueStore: store, featureFlagger: featureFlagger, chatsObserver: storage)
    }

    private func setFlag(_ isOn: Bool) {
        featureFlagger.featuresStub = ["aiChatPromptSuggestions": isOn]
        featureFlagger.triggerUpdate()
    }

    private func setChatCount(_ count: Int) async {
        storage.chats.send((0..<count).map { DuckAiChatRecord(chatId: "chat-\($0)", data: Data("{}".utf8)) })
        await drainMainQueue()
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Nothing shows with the flag off", .timeLimit(.minutes(1)))
    func flagOff() async {
        setFlag(false)
        let provider = makeProvider()
        await setChatCount(0)

        #expect(provider.promptSuggestions == nil)
        #expect(storage.chatsPublisherRequests == 0, "Chats aren't observed while the flag is off")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Chips show at 4 chats", .timeLimit(.minutes(1)))
    func fourChats() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(4)

        #expect(provider.promptSuggestions != nil)
    }

    // MARK: - Per-set latch

    private let allSets = AIChatPromptSuggestionsProvider.ChipSet.allCases

    /// A native row appears: pixel and seen, then held until its trigger ends.
    private func showRow(_ provider: AIChatPromptSuggestionsProvider, _ set: AIChatPromptSuggestionsProvider.ChipSet) {
        provider.reportShown(set: set, surface: .promptBar)
        provider.holdRow(set: set)
    }

    /// `holding` is the set the asking composer already shows a row for.
    private func isShowing(_ provider: AIChatPromptSuggestionsProvider, _ set: AIChatPromptSuggestionsProvider.ChipSet,
                           holding: AIChatPromptSuggestionsProvider.ChipSet? = nil) -> Bool {
        switch set {
        case .image: !chipIDs(provider, [image], holding: holding).isEmpty
        case .file: !chipIDs(provider, [file], holding: holding).isEmpty
        case .createImage: !chipIDs(provider, [], createImage: true, holding: holding).isEmpty
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("A set never seen shows with 5+ chats", .timeLimit(.minutes(1)))
    func unseenShowsPastLimit() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(9)

        #expect(allSets.allSatisfy { isShowing(provider, $0) })
        #expect(provider.promptSuggestions == AIChatPromptSuggestionsProvider.chipSets)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A set seen under 5 chats latches when the count reaches 5", .timeLimit(.minutes(1)))
    func seenThenLimit() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(2)
        showRow(provider, .image)
        provider.reportRowEnded(set: .image)
        #expect(isShowing(provider, .image))

        await setChatCount(5)

        #expect(!isShowing(provider, .image))
        #expect(isShowing(provider, .file), "A set that was not seen stays eligible")
        #expect(isShowing(provider, .createImage))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Seen at 5+ chats latches once the row ends, per set", .timeLimit(.minutes(1)))
    func seenPastLimit() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(6)
        showRow(provider, .image)
        provider.reportRowEnded(set: .image)

        #expect(!isShowing(provider, .image))
        #expect(isShowing(provider, .file))
        #expect(isShowing(provider, .createImage))
        showRow(provider, .file)
        provider.reportRowEnded(set: .file)
        #expect(!isShowing(provider, .file))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Recording seen never hides the row on screen", .timeLimit(.minutes(1)))
    func shownRowIsNotHidden() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(8)
        var changes = 0
        let cancellable = provider.changesPublisher.sink { changes += 1 }

        showRow(provider, .image)
        #expect(isShowing(provider, .image, holding: .image))

        await setChatCount(9)
        #expect(isShowing(provider, .image, holding: .image), "The count changing doesn't hide it either")
        #expect(changes == 0)

        provider.reportRowEnded(set: .image)
        #expect(!isShowing(provider, .image), "The next attachment finds the set latched")
        #expect(changes == 1)
        cancellable.cancel()
    }

    @available(iOS 16, macOS 13, *)
    @Test("A second composer can't start a row for a latched set another one still holds", .timeLimit(.minutes(1)))
    func secondComposerIsRefused() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(5)
        showRow(provider, .image)

        #expect(isShowing(provider, .image, holding: .image))
        #expect(!isShowing(provider, .image), "A composer that isn't showing the row finds the set latched")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Fire Window impression records nothing", .timeLimit(.minutes(1)))
    func burnerRecordsNothing() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(5)

        provider.reportShown(set: .image, surface: .addressBar, isBurner: true)
        await setChatCount(6)

        #expect(isShowing(provider, .image))
        #expect(isShowing(makeProvider(), .image))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Chats cleared while the flag is off don't qualify a set on the old count", .timeLimit(.minutes(1)))
    func staleCountAfterFlagOff() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(7)
        setFlag(false)
        storage.chats.send([])
        setFlag(true)

        provider.reportShown(set: .image, surface: .newTabPage)
        await drainMainQueue()

        #expect(isShowing(provider, .image))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A latch write that failed is retried when the row ends", .timeLimit(.minutes(1)))
    func latchRetriedOnRowEnd() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(4)
        showRow(provider, .createImage)
        store.throwOnSet = InMemoryThrowingKeyValueStore.MockError.setError
        await setChatCount(5)
        store.throwOnSet = nil

        provider.reportRowEnded(set: .createImage)

        #expect(!isShowing(makeProvider(), .createImage))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The NTP seen record keeps its chips until the next config", .timeLimit(.minutes(1)))
    func ntpSeen() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(7)
        var changes = 0
        let cancellable = provider.changesPublisher.sink { changes += 1 }

        provider.reportShown(set: .file, surface: .newTabPage)

        #expect(changes == 0, "No republish: the chips on the page stay")
        let sets = AIChatPromptSuggestionsProvider.chipSets
        #expect(provider.promptSuggestions == .init(image: sets.image, file: [], createImage: sets.createImage))
        cancellable.cancel()
    }

    @available(iOS 16, macOS 13, *)
    @Test("The NTP payload is nil once every set is latched", .timeLimit(.minutes(1)))
    func allLatched() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(5)
        for set in allSets { provider.reportShown(set: set, surface: .newTabPage) }

        #expect(provider.promptSuggestions == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Latches survive the count dropping, the flag cycling and a relaunch", .timeLimit(.minutes(1)))
    func latchSurvives() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(5)
        provider.reportShown(set: .image, surface: .newTabPage)
        await setChatCount(0)
        #expect(!isShowing(provider, .image))

        setFlag(false)
        setFlag(true)
        await drainMainQueue()
        #expect(!isShowing(provider, .image))
        #expect(!isShowing(makeProvider(), .image))
        #expect(isShowing(makeProvider(), .file))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A seen set latches after a relaunch with 5+ chats", .timeLimit(.minutes(1)))
    func seenSurvivesRelaunch() async {
        setFlag(true)
        await setChatCount(2)
        let first = makeProvider()
        showRow(first, .createImage)

        let second = makeProvider()
        await setChatCount(5)

        #expect(!isShowing(second, .createImage))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Flag off records nothing and shows nothing", .timeLimit(.minutes(1)))
    func flagOffRecordsNothing() async {
        setFlag(false)
        let provider = makeProvider()
        provider.reportShown(set: .image, surface: .newTabPage)
        setFlag(true)
        await setChatCount(5)

        #expect(isShowing(provider, .image))
        setFlag(false)
        #expect(!isShowing(provider, .image))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A failed write still latches in memory and is retried once the store recovers", .timeLimit(.minutes(1)))
    func latchWriteFails() async {
        store.throwOnSet = InMemoryThrowingKeyValueStore.MockError.setError
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(5)
        provider.reportShown(set: .image, surface: .newTabPage)

        await setChatCount(0)
        #expect(!isShowing(provider, .image))

        store.throwOnSet = nil
        await setChatCount(1)
        #expect(!isShowing(makeProvider(), .image), "The latch and the seen flag were written")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A set that qualified while its row was held latches even if the count drops first", .timeLimit(.minutes(1)))
    func qualifiedWhileHeld() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(4)
        showRow(provider, .file)
        await setChatCount(5)
        await setChatCount(0)
        #expect(isShowing(provider, .file, holding: .file), "Still held")

        provider.reportRowEnded(set: .file)

        #expect(!isShowing(provider, .file))
        #expect(!isShowing(makeProvider(), .file))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Reset clears every latch and seen flag and notifies", .timeLimit(.minutes(1)))
    func resetLatch() async {
        setFlag(true)
        let provider = makeProvider()
        await setChatCount(5)
        for set in allSets { provider.reportShown(set: set, surface: .newTabPage) }
        #expect(provider.promptSuggestions == nil)

        var changes = 0
        let cancellable = provider.changesPublisher.sink { changes += 1 }
        provider.resetLatch()

        #expect(allSets.allSatisfy { isShowing(provider, $0) })
        #expect(allSets.allSatisfy { isShowing(makeProvider(), $0) }, "A relaunch no longer reads them")
        #expect(changes == 1)

        await setChatCount(6)
        #expect(allSets.allSatisfy { isShowing(provider, $0) }, "Seen is cleared too, so 5+ chats alone latch nothing")
        cancellable.cancel()
    }

    @available(iOS 16, macOS 13, *)
    @Test("Toggling the flag while running updates the chips and notifies", .timeLimit(.minutes(1)))
    func flagToggledWhileRunning() async {
        setFlag(false)
        let provider = makeProvider()
        var changes = 0
        let cancellable = provider.changesPublisher.sink { changes += 1 }

        setFlag(true)
        #expect(provider.promptSuggestions != nil)
        setFlag(false)
        #expect(provider.promptSuggestions == nil)
        #expect(changes == 2)
        cancellable.cancel()
    }

    @available(iOS 16, macOS 13, *)
    @Test("A flag refresh that doesn't change the flag doesn't notify", .timeLimit(.minutes(1)))
    func unchangedFlagRefreshIsSilent() {
        setFlag(true)
        let provider = makeProvider()
        var changes = 0
        let cancellable = provider.changesPublisher.sink { changes += 1 }

        featureFlagger.triggerUpdate()

        #expect(changes == 0)
        cancellable.cancel()
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each set has four chips with a label", .timeLimit(.minutes(1)))
    func setsShape() {
        let sets = AIChatPromptSuggestionsProvider.chipSets

        #expect(sets.image.map(\.label) == ["Remove the background", "Clean up image", "Describe this image", "Turn into a sketch"])
        #expect(sets.file.map(\.label) == ["Summarize this file", "List the key points", "Translate this file", "Find action items"])
        #expect(sets.createImage.map(\.label) == ["Make a birthday card", "Design a sticker", "Create a comic", "Design your space"])
        let ids = (sets.image + sets.file + sets.createImage).map(\.id)
        #expect(Set(ids).count == 12)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Image and file chips fill their label", .timeLimit(.minutes(1)))
    func imageAndFileTextIsLabel() {
        let sets = AIChatPromptSuggestionsProvider.chipSets

        #expect((sets.image + sets.file).allSatisfy { $0.text == $0.label && $0.selection == nil })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Create Image chips select the bracketed part without brackets", .timeLimit(.minutes(1)))
    func createImageSelections() {
        let chips = AIChatPromptSuggestionsProvider.chipSets.createImage

        #expect(chips.map(\.text) == [
            "Make a birthday card for a 30th birthday",
            "Draw a sticker of a duck wearing sunglasses",
            "Create a comic strip of a duck learning to surf",
            "Redesign my living room in a cozy, minimal style"
        ])
        let selected = chips.map { chip -> String? in
            guard let selection = chip.selection else { return nil }
            return (chip.text as NSString).substring(with: NSRange(location: selection.start, length: selection.length))
        }
        #expect(selected == ["30th", "a duck wearing sunglasses", "a duck learning to surf", "a cozy, minimal style"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The selection counts UTF-16 units", .timeLimit(.minutes(1)))
    func selectionIsUTF16() {
        let chip = AIChatPromptSuggestionsProvider.template(id: "x", label: "x", template: "🦆 draw [a 🦆 in a hat] now")

        #expect(chip.text == "🦆 draw a 🦆 in a hat now")
        #expect(chip.selection == .init(start: 8, length: 13))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A template without brackets has no selection", .timeLimit(.minutes(1)))
    func templateWithoutBrackets() {
        let chip = AIChatPromptSuggestionsProvider.template(id: "x", label: "x", template: "plain")

        #expect(chip.text == "plain")
        #expect(chip.selection == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The payload encodes the shape the page reads", .timeLimit(.minutes(1)))
    func payloadEncoding() throws {
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AIChatPromptSuggestionsProvider.chipSets)) as? [String: [[String: Any]]]

        #expect(Set(json?.keys ?? [:].keys) == ["image", "file", "createImage"])
        let sticker = try #require(json?["createImage"]?.first { $0["id"] as? String == "sticker" })
        #expect(sticker["label"] as? String == "Design a sticker")
        #expect(sticker["text"] as? String == "Draw a sticker of a duck wearing sunglasses")
        #expect((sticker["selection"] as? [String: Int]) == ["start": 18, "length": 25])
        let describe = try #require(json?["image"]?.first { $0["id"] as? String == "describe" })
        #expect(describe["selection"] == nil)
    }

    // MARK: - Which set shows

    private let image = AIChatPanelAttachment.image(AIChatImageAttachment(id: UUID(), image: NSImage(), fileName: "a.png", fileURL: nil, skipResize: true))
    private let file = AIChatPanelAttachment.file(AIChatFileAttachment(data: Data("%PDF-1.4".utf8), fileName: "a.pdf", mimeType: "application/pdf"))
    private let tab = AIChatPanelAttachment.tab(AIChatTabAttachment(id: "tab", title: "Example", url: URL(string: "https://example.com")!, favicon: nil))
    private let pastedText = AIChatPanelAttachment.pastedText(AIChatPastedText(content: "pasted"))

    private func chipIDs(_ provider: AIChatPromptSuggestionsProvider,
                         _ attachments: [AIChatPanelAttachment],
                         createImage: Bool = false,
                         text: String = "",
                         holding: AIChatPromptSuggestionsProvider.ChipSet? = nil) -> [String] {
        provider.chips(attachments: attachments, isCreateImageOn: createImage, text: text, holding: holding).map(\.id)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Each trigger alone shows its set", .timeLimit(.minutes(1)))
    func singleTriggers() {
        setFlag(true)
        let provider = makeProvider()
        let sets = AIChatPromptSuggestionsProvider.chipSets

        #expect(chipIDs(provider, [image]) == sets.image.map(\.id))
        #expect(chipIDs(provider, [image, image]) == sets.image.map(\.id))
        #expect(chipIDs(provider, [file]) == sets.file.map(\.id))
        #expect(chipIDs(provider, [file, file]) == sets.file.map(\.id))
        #expect(chipIDs(provider, [], createImage: true) == sets.createImage.map(\.id))
    }

    @available(iOS 16, macOS 13, *)
    @Test("No trigger or mixed triggers show nothing", .timeLimit(.minutes(1)))
    func mixedTriggers() {
        setFlag(true)
        let provider = makeProvider()

        #expect(chipIDs(provider, []).isEmpty)
        #expect(chipIDs(provider, [tab]).isEmpty)
        #expect(chipIDs(provider, [pastedText]).isEmpty)
        #expect(chipIDs(provider, [image, file]).isEmpty)
        #expect(chipIDs(provider, [image], createImage: true).isEmpty)
        #expect(chipIDs(provider, [file], createImage: true).isEmpty)
        #expect(chipIDs(provider, [image, tab]).isEmpty)
        #expect(chipIDs(provider, [file, pastedText]).isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Text in the input hides every set", .timeLimit(.minutes(1)))
    func textPresent() {
        setFlag(true)
        let provider = makeProvider()

        #expect(chipIDs(provider, [image], text: "a").isEmpty)
        #expect(chipIDs(provider, [file], text: "a").isEmpty)
        #expect(chipIDs(provider, [], createImage: true, text: "a").isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("No set shows with the flag off", .timeLimit(.minutes(1)))
    func chipsFlagOff() {
        setFlag(false)
        let provider = makeProvider()

        #expect(chipIDs(provider, [image]).isEmpty)
        #expect(chipIDs(provider, [file]).isEmpty)
        #expect(chipIDs(provider, [], createImage: true).isEmpty)
    }

    // MARK: - Pixels

    private func makePixelProvider() -> (AIChatPromptSuggestionsProvider, PixelKitMock) {
        let pixels = PixelKitMock()
        let provider = AIChatPromptSuggestionsProvider(keyValueStore: store, featureFlagger: featureFlagger, chatsObserver: storage, pixelFiring: pixels)
        return (provider, pixels)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Shown, clicked and sent each fire once with set, chip id and surface", .timeLimit(.minutes(1)))
    func pixelsCarryTheirParameters() {
        let (provider, pixels) = makePixelProvider()

        provider.reportShown(set: .createImage, surface: .promptBar)
        provider.reportClicked(set: .createImage, id: "sticker", surface: .promptBar)
        provider.reportPromptSent(set: .createImage, id: "sticker", surface: .promptBar)

        #expect(pixels.actualFireCalls.map(\.pixel.name) == [
            "aichat_prompt_suggestions_shown_macos",
            "aichat_prompt_suggestion_clicked_macos",
            "aichat_prompt_suggestion_prompt_sent_macos"
        ])
        #expect(pixels.actualFireCalls[0].pixel.parameters == ["set": "create", "surface": "prompt_bar"])
        #expect(pixels.actualFireCalls[1].pixel.parameters == ["set": "create", "chip_id": "sticker", "surface": "prompt_bar"])
        #expect(pixels.actualFireCalls[2].pixel.parameters == ["set": "create", "chip_id": "sticker", "surface": "prompt_bar"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A chip id that isn't in the set is not reported", .timeLimit(.minutes(1)))
    func unknownChipIdIsDropped() {
        let (provider, pixels) = makePixelProvider()

        provider.reportClicked(set: .image, id: "summarize", surface: .newTabPage)
        provider.reportPromptSent(set: .file, id: "<script>", surface: .newTabPage)

        #expect(pixels.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Every chip id has a pixel definition value", .timeLimit(.minutes(1)))
    func chipIdsMatchDefinition() throws {
        let definitions = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PixelDefinitions/pixels/definitions/aichat_prompt_suggestions_pixels.json5"), encoding: .utf8)
        let sets = AIChatPromptSuggestionsProvider.chipSets
        for chip in sets.image + sets.file + sets.createImage {
            #expect(definitions.components(separatedBy: "\"\(chip.id)\"").count - 1 >= 2, "\(chip.id) must be in both the clicked and sent definitions")
        }
    }
}
