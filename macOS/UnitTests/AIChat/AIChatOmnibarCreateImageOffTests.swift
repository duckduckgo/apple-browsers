//
//  AIChatOmnibarCreateImageOffTests.swift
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
import DuckAiDataStore
import FeatureFlags_macOS
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
@_spi(Testing) @testable import Subscription
import XCTest
@testable import DuckDuckGo_Privacy_Browser

/// Turning Create Image off after its chip filled the input: the panel fits what it shows, and typing goes on at the end.
@MainActor
final class AIChatOmnibarCreateImageOffTests: XCTestCase {

    private let filledPrompt = "Create a comic strip of a duck learning to surf"
    private var window: NSWindow!
    private var omnibarController: AIChatOmnibarController!
    private var container: AIChatOmnibarContainerViewController!
    private var textContainer: AIChatOmnibarTextContainerViewController!

    override func setUp() {
        super.setUp()
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.aiChatOmnibarTools.rawValue: true,
                                                               FeatureFlag.aiChatOmnibarImageGeneration.rawValue: true])
        let themeManager = ThemeManager(appearancePreferences: AppearancePreferences(
            persistor: AppearancePreferencesPersistorMock(),
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            featureFlagger: featureFlagger,
            aiChatMenuConfig: MockAIChatConfig()
        ))
        omnibarController = AIChatOmnibarController(
            aiChatTabOpener: MockAIChatTabOpener(),
            surface: .addressBar,
            draftSource: StaticPromptDraftSource(store: EphemeralPromptDraftStore()),
            origin: nil,
            pixelHandler: AddressBarPromptPixelHandler(),
            featureFlagger: featureFlagger,
            modelsService: StubAIChatModelsService(),
            subscriptionManager: SubscriptionManagerMock(),
            subscriptionUpsellPresenter: StubSubscriptionUpsellPresenter(),
            termsOfServiceStore: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore())
        )
        container = AIChatOmnibarContainerViewController(themeManager: themeManager,
                                                         omnibarController: omnibarController,
                                                         duckAiNativeStorageHandler: nil,
                                                         burnerMode: .regular)
        textContainer = AIChatOmnibarTextContainerViewController(omnibarController: omnibarController,
                                                                     themeManager: themeManager,
                                                                     isBurner: false,
                                                                     featureFlagger: featureFlagger)
        textContainer.containerViewController = container

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        container.view.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        textContainer.view.frame = NSRect(x: 0, y: 300, width: 600, height: 100)
        window.contentView?.addSubview(container.view)
        window.contentView?.addSubview(textContainer.view)
        drainMainQueue()
    }

    override func tearDown() {
        window.close()
        window = nil
        textContainer = nil
        container = nil
        omnibarController = nil
        super.tearDown()
    }

    func testWhenCreateImageTurnsOffAfterTheFilledTextNarrowedTheRecentChatsThenTheirSpaceGoes() {
        omnibarController.suggestionsViewModel.setChats(pinned: [], recent: chats(3))
        drainMainQueue()
        XCTAssertGreaterThan(container.suggestionsHeight, 0, "Recent chats show on the empty input")

        omnibarController.toggleImageGenerationMode()
        drainMainQueue()
        omnibarController.fillPrompt(filledPrompt, selecting: NSRange(location: 24, length: 23))
        // The filled text matches no chat.
        omnibarController.suggestionsViewModel.setChats(pinned: [], recent: [])
        drainMainQueue()

        omnibarController.toggleImageGenerationMode()
        drainMainQueue()

        XCTAssertEqual(container.suggestionsHeight, 0)
    }

    func testWhenCreateImageIsTurnedOffWithItsPillThenTheTextKeepsFocusWithTheCaretAtTheEnd() throws {
        omnibarController.toggleImageGenerationMode()
        drainMainQueue()
        omnibarController.fillPrompt(filledPrompt, selecting: NSRange(location: 24, length: 23))
        drainMainQueue()
        let pill = try XCTUnwrap(createImagePill(in: container.view))
        XCTAssertFalse(pill.isHidden)

        window.makeFirstResponder(pill)
        XCTAssertTrue(pill.accessibilityPerformPress())
        drainMainQueue()

        XCTAssertFalse(omnibarController.isImageGenerationMode)
        XCTAssertEqual(omnibarController.currentText, filledPrompt)
        let textView = try XCTUnwrap(window.firstResponder as? NSTextView, "Focus is back in the input")
        XCTAssertEqual(textView.selectedRange, NSRange(location: (filledPrompt as NSString).length, length: 0))
    }

    func testWhenThePanelIsHiddenAndShownWithCreateImageStillOnThenItsChipsStayAtFiveChats() throws {
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.aiChatPromptSuggestions.rawValue: true])
        let storage = ObservableChatStorage()
        let provider = AIChatPromptSuggestionsProvider(keyValueStore: InMemoryThrowingKeyValueStore(),
                                                       featureFlagger: featureFlagger,
                                                       chatsObserver: storage)
        storage.chats.send((0..<5).map { DuckAiChatRecord(chatId: "chat-\($0)", data: Data("{}".utf8)) })
        drainMainQueue()
        let promptContainer = AIChatOmnibarContainerViewController(themeManager: container.themeManager,
                                                                   omnibarController: omnibarController,
                                                                   duckAiNativeStorageHandler: nil,
                                                                   burnerMode: .regular,
                                                                   promptSuggestionsProvider: provider)
        promptContainer.view.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        window.contentView?.addSubview(promptContainer.view)
        omnibarController.toggleImageGenerationMode()
        drainMainQueue()

        let row = try XCTUnwrap(promptSuggestionsRow(in: promptContainer.view))
        XCTAssertFalse(row.chips.isEmpty, "The row shows for the first appearance")

        promptContainer.promptSuggestionsPanelDidHide()
        promptContainer.refreshPromptSuggestions()
        drainMainQueue()

        XCTAssertFalse(row.chips.isEmpty, "Hiding the panel doesn't end the trigger, so the row comes back")

        omnibarController.toggleImageGenerationMode()
        promptContainer.refreshPromptSuggestions()
        drainMainQueue()

        XCTAssertTrue(row.chips.isEmpty, "Turning Create Image off ends the trigger")
    }

    // MARK: - Helpers

    private func chats(_ count: Int) -> [AIChatSuggestion] {
        (0..<count).map { AIChatSuggestion(id: "chat-\($0)", title: "Chat \($0)", isPinned: false, chatId: "chat-\($0)") }
    }

    private func promptSuggestionsRow(in view: NSView) -> AIChatPromptSuggestionsRowView? {
        if let row = view as? AIChatPromptSuggestionsRowView { return row }
        return view.subviews.lazy.compactMap { self.promptSuggestionsRow(in: $0) }.first
    }

    private func createImagePill(in view: NSView) -> AIChatOmnibarToolButton? {
        if let button = view as? AIChatOmnibarToolButton, button.action == NSSelectorFromString("imageGenActiveButtonClicked") {
            return button
        }
        return view.subviews.lazy.compactMap { self.createImagePill(in: $0) }.first
    }

    private func drainMainQueue() {
        let settled = expectation(description: "main queue drained")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 5)
    }
}

private struct StubAIChatModelsService: AIChatModelsProviding {
    func fetchModels() async throws -> AIChatModelsResponse {
        AIChatModelsResponse(models: [])
    }
}

@MainActor
private struct StubSubscriptionUpsellPresenter: AIChatOmnibarSubscriptionUpselling {
    func routeGatedSelection(requiredTier: AIChatModelPublicAccessTier,
                             userTier: AIChatUserTier,
                             origin: SubscriptionFunnelOrigin) -> Bool { false }
    func presentSubscriptionActivation() {}
}
