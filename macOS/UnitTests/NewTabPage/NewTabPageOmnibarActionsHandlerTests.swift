//
//  NewTabPageOmnibarActionsHandlerTests.swift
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
import History
@_spi(Testing) import Persistence
import PixelKit
import PrivacyConfig
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class NewTabPageOmnibarActionsHandlerTests: XCTestCase {

    private var historyCoordinator: HistoryCoordinatingMock!
    private var aiChatDeleter: MockAIChatDeleterForHandler!
    private var firedPixels: [String]!
    private var windowControllersManager: WindowControllersManagerMock!

    override func setUp() {
        super.setUp()
        historyCoordinator = HistoryCoordinatingMock()
        aiChatDeleter = MockAIChatDeleterForHandler()
        firedPixels = []
        windowControllersManager = WindowControllersManagerMock()
    }

    override func tearDown() {
        historyCoordinator = nil
        aiChatDeleter = nil
        firedPixels = nil
        windowControllersManager = nil
        super.tearDown()
    }

    private func makeSUT(confirmResult: Bool = true,
                         fireDailyCountPixel: ((PixelKit.Event) -> Void)? = nil,
                         isPageContextErrorsEnabled: Bool = true) -> NewTabPageOmnibarActionsHandler {
        NewTabPageOmnibarActionsHandler(
            windowControllersManager: windowControllersManager,
            tabsPreferences: TabsPreferences(persistor: MockTabsPreferencesPersistor(), windowControllersManager: windowControllersManager),
            historyCoordinator: historyCoordinator,
            aiChatDeleter: aiChatDeleter,
            termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer(
                featureFlagger: MockFeatureFlagger(),
                store: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore(), notificationCenter: NotificationCenter())
            ),
            fireDailyCountPixel: fireDailyCountPixel ?? { [weak self] event in self?.firedPixels.append(event.name) },
            presentDeleteConfirmation: { _, _ in confirmResult },
            isPageContextErrorsEnabled: { isPageContextErrorsEnabled }
        )
    }

    // MARK: - submitSearch

    func testThatDuckAITypedInTheSearchBoxLoadsAsTheWebViewReportsIt() {
        XCTAssertEqual(NewTabPageOmnibarActionsHandler.searchBoxURL(for: "duck.ai")?.absoluteString, "https://duck.ai/")
        XCTAssertEqual(NewTabPageOmnibarActionsHandler.searchBoxURL(for: "Duck.AI")?.absoluteString, "https://duck.ai/")
        XCTAssertEqual(NewTabPageOmnibarActionsHandler.searchBoxURL(for: "duck.ai/chat?q=hi")?.absoluteString, "https://duck.ai/chat?q=hi")
    }

    func testThatOtherURLsTypedInTheSearchBoxKeepTheirScheme() {
        XCTAssertEqual(NewTabPageOmnibarActionsHandler.searchBoxURL(for: "wikipedia.org")?.absoluteString, "http://wikipedia.org/")
        XCTAssertEqual(NewTabPageOmnibarActionsHandler.searchBoxURL(for: "duckduckgo")?.absoluteString, "https://duckduckgo.com/?q=duckduckgo")
    }

    // MARK: - viewAllAiChats

    func testViewAllAiChatsOpensDuckAIWithSidebarVisible() {
        let sut = makeSUT()

        sut.viewAllAiChats(target: .sameTab)

        XCTAssertEqual(windowControllersManager.openAIChatCalls, [
            .init(
                url: URL(string: "https://duck.ai?sidebar=open")!,
                behavior: .currentTab,
                hasPrompt: false
            )
        ])
    }

    // MARK: - confirmDeleteAiChat

    func testConfirmDeleteAiChatWhenConfirmedFiresPixelsAndDeletesChat() async {
        let sut = makeSUT(confirmResult: true)

        let result = await sut.confirmDeleteAiChat(chatId: "chat-1", title: "My Chat", sourceWindow: nil)

        XCTAssertTrue(result)
        XCTAssertEqual(aiChatDeleter.deleteChatCalls, ["chat-1"])
        XCTAssertEqual(firedPixels, [
            NewTabPagePixel.ntpAiChatRecentChatDeleteButtonClicked.name,
            NewTabPagePixel.ntpAiChatRecentChatDeleteConfirmed.name
        ])
    }

    func testConfirmDeleteAiChatWhenCancelledFiresPixelsAndDoesNotDeleteChat() async {
        let sut = makeSUT(confirmResult: false)

        let result = await sut.confirmDeleteAiChat(chatId: "chat-1", title: "My Chat", sourceWindow: nil)

        XCTAssertFalse(result)
        XCTAssertTrue(aiChatDeleter.deleteChatCalls.isEmpty)
        XCTAssertEqual(firedPixels, [
            NewTabPagePixel.ntpAiChatRecentChatDeleteButtonClicked.name,
            NewTabPagePixel.ntpAiChatRecentChatDeleteCancelled.name
        ])
    }

    // MARK: - removeSuggestion

    func testRemoveSuggestionWithValidURLFiresPixelAndRemovesFromHistory() {
        let sut = makeSUT()

        sut.removeSuggestion("https://example.com")

        XCTAssertTrue(historyCoordinator.removeUrlEntryCalled)
        XCTAssertEqual(firedPixels, [NewTabPagePixel.ntpAutocompleteResultDeleted.name])
    }

    func testRemoveSuggestionWithInvalidURLDoesNothing() {
        let sut = makeSUT()

        sut.removeSuggestion("")

        XCTAssertFalse(historyCoordinator.removeUrlEntryCalled)
        XCTAssertTrue(firedPixels.isEmpty)
    }

    // MARK: - openPrivacyTerms

    func testOpenPrivacyTermsOpensDuckAiPrivacyTermsInNewSelectedTab() {
        let sut = makeSUT()

        sut.openPrivacyTerms()

        XCTAssertEqual(windowControllersManager.showCalled, .init(
            url: URL(string: "https://duckduckgo.com/duckai/privacy-terms")!,
            source: .ui,
            newTab: true,
            selected: true
        ))
    }

    // MARK: - suggestedPromptSubmitted

    func testSuggestedPromptSubmittedFiresPixelWithPromptId() {
        var firedEvents: [PixelKit.Event] = []
        let sut = makeSUT(fireDailyCountPixel: { firedEvents.append($0) })

        sut.suggestedPromptSubmitted(promptId: "summarize")

        XCTAssertEqual(firedEvents.map(\.name), [AIChatPixel.aiChatNtpSuggestedPromptSubmitted(promptId: "summarize").name])
        XCTAssertEqual(firedEvents.first?.parameters, ["promptId": "summarize"])
    }

    // MARK: - attachmentErrorShown

    func testAttachmentErrorShownFiresPixelWithParametersUnchanged() {
        var firedEvents: [PixelKit.Event] = []
        let sut = makeSUT(fireDailyCountPixel: { firedEvents.append($0) })

        sut.attachmentErrorShown(error: "pageRead", reason: "unreadable")

        XCTAssertEqual(firedEvents.map(\.name), ["aichat_ntp_attachment_error_shown"])
        XCTAssertEqual(firedEvents.first?.parameters, ["error": "pageRead", "reason": "unreadable"])
    }

    func testAttachmentErrorShownSendsOtherForValuesTheAppDoesNotKnow() {
        var firedEvents: [PixelKit.Event] = []
        let sut = makeSUT(fireDailyCountPixel: { firedEvents.append($0) })

        sut.attachmentErrorShown(error: "https://example.com/secret", reason: "brand_new_reason")
        sut.attachmentErrorShown(error: "tabLimit", reason: "brand_new_reason")

        XCTAssertEqual(firedEvents.map(\.parameters), [["error": "other", "reason": "other"],
                                                       ["error": "tabLimit", "reason": "other"]])
    }

    func testAttachmentErrorShownFiresNothingWhenFlagOff() {
        var firedEvents: [PixelKit.Event] = []
        let sut = makeSUT(fireDailyCountPixel: { firedEvents.append($0) }, isPageContextErrorsEnabled: false)

        sut.attachmentErrorShown(error: "pageRead", reason: "unreadable")

        XCTAssertTrue(firedEvents.isEmpty)
    }

}

private final class MockAIChatDeleterForHandler: AIChatDeleting {
    private(set) var deleteChatCalls: [String] = []

    func deleteChat(chatID: String, onComplete: (() -> Void)?) {
        deleteChatCalls.append(chatID)
        onComplete?()
    }
}
