//
//  NewTabPageOmnibarAiChatsProviderTests.swift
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

import XCTest
import AIChat
import WebKit
import Combine
import PrivacyConfig
import FeatureFlags_macOS
@testable import DuckDuckGo_Privacy_Browser
@testable import NewTabPage

@MainActor
final class NewTabPageOmnibarAiChatsProviderTests: XCTestCase {

    private var featureFlagger: MockFeatureFlagger!
    private var suggestionsReader: MockAIChatSuggestionsReader!
    private var configProvider: MockAiChatsConfigProvider!
    private var searchPreferencesPersistorMock: MockSearchPreferencesPersistor!
    private var provider: NewTabPageOmnibarAiChatsProvider!

    override func setUp() {
        super.setUp()
        featureFlagger = MockFeatureFlagger()
        suggestionsReader = MockAIChatSuggestionsReader()
        configProvider = MockAiChatsConfigProvider()
        searchPreferencesPersistorMock = MockSearchPreferencesPersistor()
        searchPreferencesPersistorMock.showAutocompleteSuggestions = true
        provider = makeProvider()
    }

    override func tearDown() {
        provider = nil
        searchPreferencesPersistorMock = nil
        configProvider = nil
        suggestionsReader = nil
        featureFlagger = nil
        super.tearDown()
    }

    private func makeProvider() -> NewTabPageOmnibarAiChatsProvider {
        NewTabPageOmnibarAiChatsProvider(
            featureFlagger: featureFlagger,
            configProvider: configProvider,
            suggestionsReader: suggestionsReader,
            searchPreferences: SearchPreferences(
                persistor: searchPreferencesPersistorMock,
                windowControllersManager: WindowControllersManagerMock()
            )
        )
    }

    // MARK: - Feature flag

    @MainActor
    func testWhenFeatureFlagOff_thenReturnsEmpty() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": false]

        let result = await provider.aiChats(query: nil)

        XCTAssertTrue(result.chats.isEmpty)
    }

    @MainActor
    func testWhenFeatureFlagOn_thenReturnChats() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.pinnedChats = [.make(chatId: "1", title: "Pinned")]
        suggestionsReader.recentChats = [.make(chatId: "2", title: "Recent")]

        let result = await provider.aiChats(query: nil)

        XCTAssertFalse(result.chats.isEmpty)
    }

    // MARK: - Autocomplete suggestions setting

    @MainActor
    func testWhenAutocompleteSuggestionsDisabled_thenReturnsEmpty() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.pinnedChats = [.make(chatId: "1", title: "Pinned")]
        suggestionsReader.recentChats = [.make(chatId: "2", title: "Recent")]
        searchPreferencesPersistorMock.showAutocompleteSuggestions = false
        provider = makeProvider()

        let result = await provider.aiChats(query: nil)

        XCTAssertTrue(result.chats.isEmpty)
    }

    // MARK: - Query normalisation

    @MainActor
    func testWhenQueryIsWhitespaceOnly_thenPassesNilToReader() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]

        _ = await provider.aiChats(query: "   ")

        XCTAssertNil(suggestionsReader.receivedQuery)
    }

    @MainActor
    func testWhenQueryIsNil_thenPassesNilToReader() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]

        _ = await provider.aiChats(query: nil)

        XCTAssertNil(suggestionsReader.receivedQuery)
    }

    @MainActor
    func testWhenQueryHasContent_thenPassesTrimmedQueryToReader() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]

        _ = await provider.aiChats(query: "  swift  ")

        XCTAssertEqual(suggestionsReader.receivedQuery, "swift")
    }

    // MARK: - Ordering

    @MainActor
    func testPinnedChatsAppearBeforeRecentChats() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.pinnedChats = [.make(chatId: "pinned", title: "Pinned", isPinned: true)]
        suggestionsReader.recentChats = [.make(chatId: "recent", title: "Recent", isPinned: false)]

        let result = await provider.aiChats(query: nil)

        XCTAssertEqual(result.chats.first?.chatId, "pinned")
        XCTAssertEqual(result.chats.last?.chatId, "recent")
    }

    @MainActor
    func testRecentChatsAreSortedByTimestampDescending() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        let older = AIChatSuggestion.make(chatId: "older", title: "Older", timestamp: Date().addingTimeInterval(-3600))
        let newer = AIChatSuggestion.make(chatId: "newer", title: "Newer", timestamp: Date().addingTimeInterval(-60))
        suggestionsReader.recentChats = [older, newer]

        let result = await provider.aiChats(query: nil)

        XCTAssertEqual(result.chats.first?.chatId, "newer")
        XCTAssertEqual(result.chats.last?.chatId, "older")
    }

    // MARK: - Mapping

    @MainActor
    func testLastEditIsFormattedAsISO8601() async throws {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        suggestionsReader.recentChats = [.make(chatId: "1", title: "Chat", timestamp: date)]

        let result = await provider.aiChats(query: nil)

        XCTAssertNotNil(result.chats.first?.lastEdit)
        // Verify it round-trips through ISO8601 back to the original date
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let parsed = try XCTUnwrap(formatter.date(from: result.chats.first!.lastEdit!))
        XCTAssertEqual(parsed.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.001)
    }

    @MainActor
    func testWhenTimestampIsNil_thenLastEditIsNil() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.recentChats = [.make(chatId: "1", title: "Chat", timestamp: nil)]

        let result = await provider.aiChats(query: nil)

        XCTAssertNil(result.chats.first?.lastEdit)
    }

    // MARK: - hasExcessChats

    @MainActor
    func testFetchSuggestions_passesMaxCountPlusOneToReader() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.maxHistoryCount = 5

        _ = await provider.aiChats(query: nil)

        XCTAssertEqual(suggestionsReader.receivedMaxChats, 6)
    }

    @MainActor
    func testWhenTotalFetchedExceedsMaxCount_hasExcessChatsPublishesTrue() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.maxHistoryCount = 2
        suggestionsReader.recentChats = [
            .make(chatId: "1", title: "A"),
            .make(chatId: "2", title: "B"),
            .make(chatId: "3", title: "C")
        ]

        var lastValue: Bool?
        let cancellable = provider.hasExcessChatsPublisher.sink { lastValue = $0 }
        _ = await provider.aiChats(query: nil)

        XCTAssertEqual(lastValue, true)
        cancellable.cancel()
    }

    @MainActor
    func testWhenTotalFetchedEqualsMaxCount_hasExcessChatsPublishesFalse() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.maxHistoryCount = 2
        suggestionsReader.recentChats = [
            .make(chatId: "1", title: "A"),
            .make(chatId: "2", title: "B")
        ]

        var lastValue: Bool?
        let cancellable = provider.hasExcessChatsPublisher.sink { lastValue = $0 }
        _ = await provider.aiChats(query: nil)

        XCTAssertEqual(lastValue, false)
        cancellable.cancel()
    }

    @MainActor
    func testWhenFeatureFlagOff_hasExcessChatsPublishesFalse() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": false]
        suggestionsReader.maxHistoryCount = 2
        suggestionsReader.recentChats = [
            .make(chatId: "1", title: "A"),
            .make(chatId: "2", title: "B"),
            .make(chatId: "3", title: "C")
        ]

        var lastValue: Bool?
        let cancellable = provider.hasExcessChatsPublisher.sink { lastValue = $0 }
        _ = await provider.aiChats(query: nil)

        XCTAssertEqual(lastValue, false)
        cancellable.cancel()
    }

    // MARK: - Mapping

    @MainActor
    func testPinnedFlagIsMappedCorrectly() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.pinnedChats = [.make(chatId: "p", title: "Pinned", isPinned: true)]
        suggestionsReader.recentChats = [.make(chatId: "r", title: "Recent", isPinned: false)]

        let result = await provider.aiChats(query: nil)

        XCTAssertEqual(result.chats.first(where: { $0.chatId == "p" })?.pinned, true)
        XCTAssertEqual(result.chats.first(where: { $0.chatId == "r" })?.pinned, false)
    }

    @MainActor
    func testVoiceModeModelIsForwardedToWirePayload() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.recentChats = [.make(chatId: "v", title: "Voice", model: AIChatNativePrompt.voiceMode)]

        let result = await provider.aiChats(query: nil)

        XCTAssertEqual(result.chats.first(where: { $0.chatId == "v" })?.model, "voice-mode")
    }

    @MainActor
    func testImageGenerationModelIsForwardedToWirePayload() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.recentChats = [.make(chatId: "i", title: "Image", model: AIChatNativePrompt.imageGenerationMode)]

        let result = await provider.aiChats(query: nil)

        XCTAssertEqual(result.chats.first(where: { $0.chatId == "i" })?.model, "image-generation")
    }

    @MainActor
    func testArbitraryModelIdentifierIsForwardedToWirePayload() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.recentChats = [.make(chatId: "t", title: "Text", model: "gpt-4o-mini")]

        let result = await provider.aiChats(query: nil)

        XCTAssertEqual(result.chats.first(where: { $0.chatId == "t" })?.model, "gpt-4o-mini")
    }

    @MainActor
    func testWhenSuggestionHasNilModel_thenWirePayloadModelIsNil() async {
        featureFlagger.featuresStub = ["aiChatNtpRecentChats": true]
        suggestionsReader.recentChats = [.make(chatId: "n", title: "No model", model: nil)]

        let result = await provider.aiChats(query: nil)

        XCTAssertNil(result.chats.first(where: { $0.chatId == "n" })?.model)
    }
}

// MARK: - Mocks

@MainActor
private final class MockAIChatSuggestionsReader: AIChatSuggestionsReading {

    var maxHistoryCount: Int = 5
    var pinnedChats: [AIChatSuggestion] = []
    var recentChats: [AIChatSuggestion] = []
    var receivedQuery: String?
    var receivedMaxChats: Int?

    func fetchSuggestions(query: String?, maxChats: Int) async -> (pinned: [AIChatSuggestion], recent: [AIChatSuggestion]) {
        receivedQuery = query
        receivedMaxChats = maxChats
        return (pinned: pinnedChats, recent: recentChats)
    }

    func tearDown() {}
}

private final class MockAiChatsConfigProvider: NewTabPageOmnibarConfigProviding {
    @MainActor var mode: NewTabPageDataModel.OmnibarMode = .ai
    private let modeSubject = PassthroughSubject<NewTabPageDataModel.OmnibarMode, Never>()
    var modePublisher: AnyPublisher<NewTabPageDataModel.OmnibarMode, Never> { modeSubject.eraseToAnyPublisher() }

    var isAIChatShortcutEnabled: Bool = true
    var isAIChatShortcutEnabledPublisher: AnyPublisher<Bool, Never> { Just(true).eraseToAnyPublisher() }

    var isAIChatSettingVisible: Bool = true
    var isAIChatSettingVisiblePublisher: AnyPublisher<Bool, Never> { Just(true).eraseToAnyPublisher() }

    var showCustomizePopover: Bool = false
    var isAIChatRecentChatsEnabled: Bool = true
    var showViewAllAiChats: Bool = false
    var showViewAllAiChatsPublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var isAIChatToolsEnabled: Bool = false
    var isImageGenerationEnabled: Bool = false
    var isUpdatedCreateImageEnabled: Bool = false
    @MainActor var imageGenerationModelId: String? { nil }
    @MainActor func activateImageGeneration(fromModelId: String?) -> NewTabPageDataModel.OmnibarCreateImageModelSwitch? { nil }
    var isModelPickPerTab: Bool { false }
    @MainActor var preferredImageGenerationModelId: String? { nil }
    func modelPicked(modelId: String, previousModelId: String?) {}
    func reasoningEffortPicked(_ reasoningEffort: String) {}
    var isWebSearchEnabled: Bool = false
    var isCustomizeResponsesEnabled: Bool = false
    @MainActor
    func customizeResponsesState(requestingWebView: WKWebView?) -> NewTabPageDataModel.OmnibarCustomizeResponsesState { .none }
    var customizeResponsesStatePublisher: AnyPublisher<Void, Never> { Empty<Void, Never>().eraseToAnyPublisher() }
    @MainActor
    func refreshUsageLimits(requestingWebView: WKWebView?) {}
    @MainActor func usageLimits() -> NewTabPageDataModel.OmnibarUsageLimits? { nil }
    @MainActor func dismissUsageLimits() {}
    @MainActor func defaultModelNudgeInputShown(requestingWebView: WKWebView?) {}
    @MainActor func defaultModelNudgeInputLeft() {}
    @MainActor func defaultModelNudgeChatSubmitted(modelId: String?) {}
    @MainActor
    func selectUsageLimitsCta(modelId: String?) -> NewTabPageDataModel.OmnibarUsageLimitsCtaOutcome { .handled }
    var usageLimitsPublisher: AnyPublisher<Void, Never> { Empty<Void, Never>().eraseToAnyPublisher() }
    var userDefaultModelChangesPublisher: AnyPublisher<Void, Never> { Empty<Void, Never>().eraseToAnyPublisher() }
    @MainActor var showAttachmentPrivacyDisclaimer: Bool { false }
    @MainActor
    func attachmentPrivacyDisclaimerShown(kind: NewTabPageDataModel.OmnibarAttachmentPrivacyKind) {}
    var attachmentPrivacyDisclaimerPublisher: AnyPublisher<Void, Never> { Empty<Void, Never>().eraseToAnyPublisher() }
    @MainActor func launcherPromo() -> NewTabPageDataModel.OmnibarLauncherPromo? { nil }
    @MainActor func promptSuggestionsShown(set: NewTabPageDataModel.OmnibarPromptSuggestionSet) {}
    @MainActor func promptSuggestionClicked(set: NewTabPageDataModel.OmnibarPromptSuggestionSet, id: String) {}
    @MainActor func promptSuggestionSent(set: NewTabPageDataModel.OmnibarPromptSuggestionSet, id: String) {}
    @MainActor func launcherPromoShown() {}
    @MainActor func selectLauncherPromoCta() {}
    @MainActor func dismissLauncherPromo() {}
    @MainActor func launcherPromoIgnored() {}
    var launcherPromoPublisher: AnyPublisher<Void, Never> { Empty<Void, Never>().eraseToAnyPublisher() }
    var isAttachTabsEnabled: Bool = false
    var isAttachTabsEnabledPublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var selectedModelId: String?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { Just(nil).eraseToAnyPublisher() }
    var selectedModelShortName: String?
    var isReasoningEffortEnabled: Bool = false
    var selectedReasoningEffort: String?
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { Just(nil).eraseToAnyPublisher() }
    var isVoiceChatAccessEnabled: Bool = false
    var isVoiceChatAccessEnabledPublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var showAskAiSuggestion: Bool = true
    var showAskAiSuggestionPublisher: AnyPublisher<Bool, Never> { Just(true).eraseToAnyPublisher() }
    var isAIChatDeletionEnabled: Bool = false
    var isAIChatDeletionEnabledPublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var isSearchSuggestionDeletionEnabled: Bool = false
    var isSearchSuggestionDeletionEnabledPublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var requiresAiTermsAcceptance: Bool = false
    var requiresAiTermsAcceptancePublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var showSuggestedPrompts: Bool = false
    var suggestedPromptsPromptCount: Int = 0
    var suggestedPromptsPublisher: AnyPublisher<Void, Never> { Empty<Void, Never>().eraseToAnyPublisher() }
    var promptSuggestions: NewTabPageDataModel.OmnibarPromptSuggestions?
    var promptSuggestionsPublisher: AnyPublisher<Void, Never> { Empty<Void, Never>().eraseToAnyPublisher() }
    var isPastedTextEnabled: Bool = false
    var pastedTextLimits: NewTabPageDataModel.OmnibarPastedTextLimits?
    var pastedTextConfigPublisher: AnyPublisher<Void, Never> { Empty<Void, Never>().eraseToAnyPublisher() }
}

private extension AIChatSuggestion {

    static func make(
        chatId: String,
        title: String,
        isPinned: Bool = false,
        timestamp: Date? = nil,
        model: String? = nil
    ) -> AIChatSuggestion {
        AIChatSuggestion(id: chatId, title: title, isPinned: isPinned, chatId: chatId, timestamp: timestamp, model: model)
    }
}
