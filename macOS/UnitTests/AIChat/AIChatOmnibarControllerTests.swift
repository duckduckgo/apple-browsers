//
//  AIChatOmnibarControllerTests.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import FeatureFlags_macOS
@_spi(Testing) import Persistence
import PrivacyConfig
@_spi(Testing) @testable import Subscription
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class AIChatOmnibarControllerTests: XCTestCase {

    private var controller: AIChatOmnibarController!
    private var mockDelegate: MockAIChatOmnibarControllerDelegate!
    private var mockTabOpener: MockAIChatTabOpener!
    private var featureFlagger: MockFeatureFlagger!
    private var searchPreferencesPersistor: AIChatMockSearchPreferencesPersistor!
    private var mockPreferences: MockAIChatPreferencesPersisting!
    private var mockModelsService: MockAIChatModelsProviding!
    private var mockSubscriptionManager: SubscriptionManagerMock!
    private var mockSubscriptionUpsellPresenter: MockAIChatOmnibarSubscriptionUpselling!
    private var tabCollectionViewModel: TabCollectionViewModel!
    private var pixelHandler: CapturingDuckAIPromptPixelHandler!

    override func setUp() {
        super.setUp()
        // `AIChatPromptHandler.shared` is a singleton — drain anything a previous test (or a
        // suite that ran first) might have left in it, so submit-tests that read back the
        // posted prompt see only what the test under inspection wrote.
        _ = AIChatPromptHandler.shared.consumeData()

        mockDelegate = MockAIChatOmnibarControllerDelegate()
        mockTabOpener = MockAIChatTabOpener()
        featureFlagger = MockFeatureFlagger()
        // The tab-attachment limit defaults on in production; reflect that baseline in the tests.
        featureFlagger.enabledFeatureFlags = [.aiChatTabAttachmentLimit]
        searchPreferencesPersistor = AIChatMockSearchPreferencesPersistor()
        mockPreferences = MockAIChatPreferencesPersisting()
        mockModelsService = MockAIChatModelsProviding()
        mockSubscriptionManager = SubscriptionManagerMock()
        mockSubscriptionUpsellPresenter = MockAIChatOmnibarSubscriptionUpselling()
        pixelHandler = CapturingDuckAIPromptPixelHandler()
        // Injected (rather than the real UserDefaults-backed default) so the impression cap is
        // controllable and no test leaks state into the shared standard defaults.
        tabCollectionViewModel = TabCollectionViewModel(isPopup: false)

        controller = AIChatOmnibarController(
            aiChatTabOpener: mockTabOpener,
            surface: .addressBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabCollectionViewModel),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabCollectionViewModel),
            pixelHandler: pixelHandler,
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: searchPreferencesPersistor,
            preferences: mockPreferences,
            modelsService: mockModelsService,
            subscriptionManager: mockSubscriptionManager,
            subscriptionUpsellPresenter: mockSubscriptionUpsellPresenter
        )
        controller.delegate = mockDelegate
    }

    override func tearDown() {
        controller = nil
        mockDelegate = nil
        mockTabOpener = nil
        featureFlagger = nil
        searchPreferencesPersistor = nil
        mockPreferences = nil
        mockModelsService = nil
        mockSubscriptionManager = nil
        mockSubscriptionUpsellPresenter = nil
        tabCollectionViewModel = nil
        pixelHandler = nil
        super.tearDown()
    }

    // Builds a controller with the shared mocks and a chosen burner mode.
    private func makeController(isBurner: Bool) -> AIChatOmnibarController {
        AIChatOmnibarController(
            aiChatTabOpener: mockTabOpener,
            surface: .addressBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabCollectionViewModel),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabCollectionViewModel),
            pixelHandler: AddressBarPromptPixelHandler(),
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: searchPreferencesPersistor,
            isBurner: isBurner,
            preferences: mockPreferences,
            modelsService: mockModelsService,
            subscriptionManager: mockSubscriptionManager,
            subscriptionUpsellPresenter: mockSubscriptionUpsellPresenter
        )
    }

    // MARK: - URL Navigation Tests

    func testViewAllChatsOpensChatHistory() {
        controller.viewAllChats()

        guard case .chatHistory? = mockTabOpener.lastTrigger else {
            XCTFail("Expected chat history trigger")
            return
        }
        XCTAssertEqual(mockTabOpener.lastBehavior, .newTab(selected: true))
    }

    func testWhenValidURLIsSubmitted_ThenDelegateReceivesNavigationRequest() {
        // Given
        controller.updateText("apple.com")

        // When
        controller.submit()

        // Then
        XCTAssertTrue(mockDelegate.didRequestNavigationToURLCalled, "Delegate should receive navigation request for valid URL")
        XCTAssertNotNil(mockDelegate.lastNavigationURL, "Navigation URL should not be nil")
        XCTAssertEqual(mockDelegate.lastNavigationURL?.host, "apple.com", "URL host should match input")
        XCTAssertFalse(mockDelegate.didSubmitCalled, "didSubmit should not be called for URL navigation")
        XCTAssertFalse(mockTabOpener.openAIChatTabCalled, "AI chat tab should not be opened for URL navigation")
    }

    func testWhenURLWithSchemeIsSubmitted_ThenDelegateReceivesNavigationRequest() {
        // Given
        controller.updateText("https://duckduckgo.com")

        // When
        controller.submit()

        // Then
        XCTAssertTrue(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertEqual(mockDelegate.lastNavigationURL?.host, "duckduckgo.com")
        XCTAssertFalse(mockDelegate.didSubmitCalled)
    }

    func testWhenURLWithPathIsSubmitted_ThenDelegateReceivesNavigationRequest() {
        // Given
        controller.updateText("github.com/duckduckgo")

        // When
        controller.submit()

        // Then
        XCTAssertTrue(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertNotNil(mockDelegate.lastNavigationURL)
        XCTAssertEqual(mockDelegate.lastNavigationURL?.host, "github.com")
    }

    // MARK: - Prompt suggestion pixels

    func testWhenPromptIsSentAfterChipFilledInput_ThenSuggestionIsReportedEvenIfTextWasEdited() {
        let controller = makeController(isBurner: false)
        var reported: [PromptSuggestionRef] = []
        controller.onPromptSubmittedFromSuggestion = { reported.append($0) }

        controller.fillPrompt("Summarize this file", selecting: NSRange(location: 19, length: 0), from: PromptSuggestionRef(set: .file, id: "summarize"))
        controller.updateText("Summarize this file in French")
        controller.submit()

        XCTAssertEqual(reported, [PromptSuggestionRef(set: .file, id: "summarize")])
        XCTAssertNil(controller.filledPromptSuggestion)
    }

    func testWhenTabSwitchesAwayAndBackOrCleanupRuns_ThenChipAttributionStaysWithTheDraft() {
        let ref = PromptSuggestionRef(set: .file, id: "summarize")
        var reported: [PromptSuggestionRef] = []
        controller.onPromptSubmittedFromSuggestion = { reported.append($0) }
        controller.fillPrompt("Summarize this file", selecting: NSRange(location: 19, length: 0), from: ref)

        tabCollectionViewModel.appendNewTab()
        XCTAssertNil(controller.filledPromptSuggestion, "Tab 2's draft was not filled by a chip")
        tabCollectionViewModel.select(at: .unpinned(0))
        controller.cleanup()
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.updateText("Summarize this file")

        XCTAssertEqual(controller.filledPromptSuggestion, ref)
        controller.submit()
        XCTAssertEqual(reported, [ref])
    }

    func testWhenInputIsClearedAfterChipFilledIt_ThenPromptIsNotReportedAsFromSuggestion() {
        let controller = makeController(isBurner: false)
        var reported: [PromptSuggestionRef] = []
        controller.onPromptSubmittedFromSuggestion = { reported.append($0) }

        controller.fillPrompt("Summarize this file", selecting: NSRange(location: 19, length: 0), from: PromptSuggestionRef(set: .file, id: "summarize"))
        controller.updateText("")
        controller.updateText("something else")
        controller.submit()

        XCTAssertTrue(reported.isEmpty)
    }

    func testWhenPromptIsTyped_ThenNoSuggestionIsReported() {
        let controller = makeController(isBurner: false)
        var reported: [PromptSuggestionRef] = []
        controller.onPromptSubmittedFromSuggestion = { reported.append($0) }

        controller.updateText("what is privacy")
        controller.submit()

        XCTAssertTrue(reported.isEmpty)
    }

    // MARK: - Terms of Service

    func testWhenSubmittedWithAskWhileDisclaimerIsShown_ThenTermsAreAcceptedAndPromptCarriesIt() async {
        let termsOfServiceStore = DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore())
        let controller = makeTermsOfServiceController(store: termsOfServiceStore)
        controller.isTermsOfServiceDisclaimerShown = true
        controller.updateText("what is privacy")

        controller.submit(sentWithAsk: true)
        await Task.yield()

        XCTAssertTrue(termsOfServiceStore.hasAccepted)
        XCTAssertFalse(controller.termsOfServiceDisclaimer.isRequired)
        XCTAssertEqual(AIChatPromptHandler.shared.consumeData()?.termsAccepted, true)
    }

    /// Return sends without accepting; the web app shows its own card for that prompt.
    func testWhenSubmittedWithReturnWhileDisclaimerIsShown_ThenTermsAreNotAccepted() async {
        let termsOfServiceStore = DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore())
        let controller = makeTermsOfServiceController(store: termsOfServiceStore)
        controller.isTermsOfServiceDisclaimerShown = true
        controller.updateText("what is privacy")

        controller.submit()
        await Task.yield()

        XCTAssertFalse(termsOfServiceStore.hasAccepted)
        XCTAssertTrue(controller.termsOfServiceDisclaimer.isRequired)
        XCTAssertEqual(AIChatPromptHandler.shared.consumeData()?.termsAccepted, false)
    }

    func testWhenSubmittedWithAskWithoutTheDisclaimerShown_ThenTermsAreNotAccepted() async {
        let termsOfServiceStore = DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore())
        let controller = makeTermsOfServiceController(store: termsOfServiceStore)
        controller.updateText("what is privacy")

        controller.submit(sentWithAsk: true)
        await Task.yield()

        XCTAssertFalse(termsOfServiceStore.hasAccepted)
    }

    /// Navigating away is not a prompt, so nothing is sent that could carry the acceptance.
    func testWhenURLIsSubmittedWithAskWhileDisclaimerIsShown_ThenTermsAreNotAccepted() {
        let termsOfServiceStore = DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore())
        let controller = makeTermsOfServiceController(store: termsOfServiceStore)
        controller.isTermsOfServiceDisclaimerShown = true
        controller.updateText("duckduckgo.com")

        controller.submit(sentWithAsk: true)

        XCTAssertFalse(termsOfServiceStore.hasAccepted)
    }

    // MARK: - Input outcome measurement

    func testWhenTheInputClosesWithoutAPromptThenItIsReportedAbandoned() {
        let pixelFiring = RecordingInputOutcomePixelFiring()
        let controller = makeTermsOfServiceController(store: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore()),
                                                      isFlagOn: false,
                                                      inputOutcomePixelFiring: pixelFiring)

        controller.onOmnibarActivated(shouldFetchSuggestions: false)
        controller.cleanup()

        XCTAssertEqual(pixelFiring.events, [
            DuckAiInputOutcomeEvent(surface: .addressBar, isTermsOfServiceDisclaimerShown: false, outcome: .abandoned)
        ])
    }

    func testWhenReturnSendsWithTheDisclaimerShownThenAnEnterPromptIsReported() {
        let pixelFiring = RecordingInputOutcomePixelFiring()
        let controller = makeTermsOfServiceController(store: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore()),
                                                      inputOutcomePixelFiring: pixelFiring)
        controller.onOmnibarActivated(shouldFetchSuggestions: false)
        controller.isTermsOfServiceDisclaimerShown = true
        controller.updateText("what is privacy")

        controller.submit()
        controller.cleanup()

        XCTAssertEqual(pixelFiring.events, [
            DuckAiInputOutcomeEvent(surface: .addressBar, isTermsOfServiceDisclaimerShown: true, outcome: .promptSubmitted(.enter))
        ])
    }

    func testWhenAskIsClickedThenAButtonPromptIsReported() {
        let pixelFiring = RecordingInputOutcomePixelFiring()
        let controller = makeTermsOfServiceController(store: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore()),
                                                      inputOutcomePixelFiring: pixelFiring)
        controller.isTermsOfServiceDisclaimerShown = true
        controller.onOmnibarActivated(shouldFetchSuggestions: false)
        controller.updateText("what is privacy")

        controller.submit(sentWithAsk: true)

        XCTAssertEqual(pixelFiring.events.map(\.outcome), [.promptSubmitted(.button)])
        XCTAssertEqual(pixelFiring.events.map(\.isTermsOfServiceDisclaimerShown), [true])
    }

    /// Navigating away is not a prompt.
    func testWhenTheInputClosesAfterOnlyAURLThenItIsReportedAbandoned() {
        let pixelFiring = RecordingInputOutcomePixelFiring()
        let controller = makeTermsOfServiceController(store: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore()),
                                                      inputOutcomePixelFiring: pixelFiring)
        controller.onOmnibarActivated(shouldFetchSuggestions: false)
        controller.updateText("duckduckgo.com")

        controller.submit()
        controller.cleanup()

        XCTAssertEqual(pixelFiring.events.map(\.outcome), [.abandoned])
    }

    func testWhenVoiceChatOpensThenVoiceStartedIsReported() {
        let pixelFiring = RecordingInputOutcomePixelFiring()
        let controller = makeTermsOfServiceController(store: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore()),
                                                      inputOutcomePixelFiring: pixelFiring)
        controller.onOmnibarActivated(shouldFetchSuggestions: false)

        controller.openNewVoiceChat()
        controller.cleanup()

        XCTAssertEqual(pixelFiring.events.map(\.outcome), [.voiceStarted])
    }

    private func makeTermsOfServiceController(store: DuckAiTermsOfServiceStore,
                                              isFlagOn: Bool = true,
                                              inputOutcomePixelFiring: DuckAiInputOutcomePixelFiring = RecordingInputOutcomePixelFiring()) -> AIChatOmnibarController {
        if isFlagOn {
            featureFlagger.enabledFeatureFlags.append(.aiChatNativeTermsOfService)
        }
        let controller = AIChatOmnibarController(
            aiChatTabOpener: mockTabOpener,
            surface: .addressBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabCollectionViewModel),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabCollectionViewModel),
            pixelHandler: pixelHandler,
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: searchPreferencesPersistor,
            preferences: mockPreferences,
            modelsService: mockModelsService,
            subscriptionManager: mockSubscriptionManager,
            subscriptionUpsellPresenter: mockSubscriptionUpsellPresenter,
            termsOfServiceStore: store,
            inputOutcomePixelFiring: inputOutcomePixelFiring
        )
        controller.delegate = mockDelegate
        return controller
    }

    // MARK: - AI Chat Query Tests

    func testWhenSearchQueryIsSubmitted_ThenAIChatFlowIsFollowed() async {
        // Given
        controller.updateText("what is privacy")

        // When
        controller.submit()

        // Wait for the async Task to complete
        await Task.yield()

        // Then
        XCTAssertTrue(mockDelegate.didSubmitCalled, "Delegate didSubmit should be called for search query")
        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled, "Navigation should not be requested for search query")
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled, "AI chat tab should be opened for search query")
    }

    func testWhenMultiWordQueryIsSubmitted_ThenAIChatFlowIsFollowed() async {
        // Given
        controller.updateText("how does DuckDuckGo protect my privacy")

        // When
        controller.submit()

        // Wait for the async Task to complete
        await Task.yield()

        // Then
        XCTAssertTrue(mockDelegate.didSubmitCalled)
        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
    }

    func testWhenQueryWithSpecialCharactersIsSubmitted_ThenAIChatFlowIsFollowed() async {
        // Given
        controller.updateText("what is 2 + 2?")

        // When
        controller.submit()

        // Wait for the async Task to complete
        await Task.yield()

        // Then
        XCTAssertTrue(mockDelegate.didSubmitCalled)
        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
    }

    // MARK: - Edge Cases

    func testWhenEmptyTextIsSubmitted_ThenNothingHappens() {
        // Given
        controller.updateText("")

        // When
        controller.submit()

        // Then
        XCTAssertFalse(mockDelegate.didSubmitCalled, "didSubmit should not be called for empty input")
        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled, "Navigation should not be requested for empty input")
        XCTAssertFalse(mockTabOpener.openAIChatTabCalled, "AI chat tab should not be opened for empty input")
    }

    func testWhenWhitespaceOnlyIsSubmitted_ThenNothingHappens() {
        // Given
        controller.updateText("   ")

        // When
        controller.submit()

        // Then
        XCTAssertFalse(mockDelegate.didSubmitCalled)
        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertFalse(mockTabOpener.openAIChatTabCalled)
    }

    func testWhenTextWithLeadingWhitespaceIsSubmitted_ThenItIsTrimmed() {
        // Given
        controller.updateText("  apple.com  ")

        // When
        controller.submit()

        // Then - URL should be recognized despite whitespace
        XCTAssertTrue(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertNotNil(mockDelegate.lastNavigationURL)
    }

    func testWhenSubmitted_ThenCurrentTextIsCleared() {
        // Given
        controller.updateText("test query")

        // When
        controller.submit()

        // Then
        XCTAssertEqual(controller.currentText, "", "Current text should be cleared after submit")
    }

    // MARK: - Voice Chat

    func testOpenNewVoiceChat_DelegatesToOpenVoiceSessionWithNewSelectedTab() {
        // When
        controller.openNewVoiceChat()

        // `openNewVoiceChat` defers the open to the next main-queue turn; enqueue our wait behind it
        // so FIFO ordering guarantees the deferred open has run by the time this fulfills.
        let expectation = expectation(description: "deferred voice session open")
        DispatchQueue.main.async { expectation.fulfill() }
        waitForExpectations(timeout: 1)

        // Then — controller hands off to `openVoiceSession`, which encapsulates the
        // "focus existing voice tab in the same window if active, otherwise open new" decision.
        XCTAssertTrue(mockTabOpener.openVoiceSessionCalled)
        XCTAssertEqual(mockTabOpener.lastVoiceSessionBehavior, .newTab(selected: true))
        XCTAssertTrue(mockTabOpener.lastVoiceSessionSourceCollection === tabCollectionViewModel)
    }

    // MARK: - Text Update Tests

    func testWhenTextIsUpdated_ThenCurrentTextReflectsChange() {
        // Given & When
        controller.updateText("test input")

        // Then
        XCTAssertEqual(controller.currentText, "test input")
    }

    func testWhenTextIsUpdated_ThenSharedTextStateIsUpdated() {
        // Given & When
        controller.updateText("shared text")

        // Then
        let sharedTextState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedTextState?.text, "shared text")
        XCTAssertEqual(sharedTextState?.hasUserInteractedWithText, true)
    }

    // MARK: - Suggestions Feature Tests

    func testWhenFeatureFlagAndAutocompleteBothEnabled_ThenSuggestionsEnabled() {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatSuggestions.rawValue] = true
        searchPreferencesPersistor.showAutocompleteSuggestions = true

        // Then
        XCTAssertTrue(controller.isSuggestionsEnabled)
    }

    func testWhenFeatureFlagDisabled_ThenSuggestionsDisabled() {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatSuggestions.rawValue] = false
        searchPreferencesPersistor.showAutocompleteSuggestions = true

        // Then
        XCTAssertFalse(controller.isSuggestionsEnabled)
    }

    func testWhenAutocompleteDisabled_ThenSuggestionsDisabled() {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatSuggestions.rawValue] = true
        searchPreferencesPersistor.showAutocompleteSuggestions = false

        // Then
        XCTAssertFalse(controller.isSuggestionsEnabled)
    }

    func testWhenBothFeatureFlagAndAutocompleteDisabled_ThenSuggestionsDisabled() {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatSuggestions.rawValue] = false
        searchPreferencesPersistor.showAutocompleteSuggestions = false

        // Then
        XCTAssertFalse(controller.isSuggestionsEnabled)
    }

    func testWhenBurnerWindow_ThenSuggestionsDisabled_EvenWithFeatureFlagAndAutocompleteEnabled() {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatSuggestions.rawValue] = true
        searchPreferencesPersistor.showAutocompleteSuggestions = true
        let burnerController = makeController(isBurner: true)

        // Then
        XCTAssertFalse(burnerController.isSuggestionsEnabled)
    }

    func testWhenNonBurnerWindow_ThenSuggestionsEnabled_WithFeatureFlagAndAutocompleteEnabled() {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatSuggestions.rawValue] = true
        searchPreferencesPersistor.showAutocompleteSuggestions = true
        let regularController = makeController(isBurner: false)

        // Then
        XCTAssertTrue(regularController.isSuggestionsEnabled)
    }

    // MARK: - Model Selection Tests

    func testWhenNoModelSelected_ThenCurrentModelIdIsNil() {
        XCTAssertNil(controller.currentModelId)
    }

    func testWhenModelIsSelected_ThenCurrentModelIdReturnsPersistedValue() {
        // Given
        mockPreferences.selectedModelId = "claude-sonnet-4-5"

        // Then
        XCTAssertEqual(controller.currentModelId, "claude-sonnet-4-5")
    }

    func testWhenUpdateSelectedModel_ThenValueIsPersistedToPreferences() {
        // When
        controller.updateSelectedModel("gpt-4o-mini")

        // Then
        XCTAssertEqual(mockPreferences.selectedModelId, "gpt-4o-mini")
    }

    func testWhenNoModelSelectedAndNoModels_ThenPersistedModelIdIsEmpty() {
        XCTAssertEqual(controller.persistedModelId, "")
    }

    func testWhenModelSelectedButModelsNotLoaded_ThenPersistedModelIdFallsBackToEmpty() {
        // Given — model selected but models haven't loaded yet
        mockPreferences.selectedModelId = "claude-sonnet-4-5"

        // Then — can't validate the selection without models, falls back to empty
        XCTAssertEqual(controller.persistedModelId, "")
    }

    func testWhenModelSelectedAndExistsInLoadedModels_ThenPersistedModelIdReturnsSelection() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "claude-sonnet-4-5", entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "claude-sonnet-4-5"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.persistedModelId, "claude-sonnet-4-5")
    }

    func testWhenModelsEmpty_ThenSelectedModelSupportsImageUploadReturnsTrue() {
        // Conservative default: show image button when models haven't loaded
        XCTAssertTrue(controller.selectedModelSupportsImageUpload)
    }

    // MARK: - Model Selection With Loaded Models

    func testWhenNoModelSelectedAndModelsAvailable_ThenPersistedModelIdFallsBackToFirstAccessible() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "premium-model", entityHasAccess: false),
            makeRemoteModel(id: "free-model", entityHasAccess: true),
        ]

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.persistedModelId, "free-model")
    }

    func testWhenSelectedModelSupportsImages_ThenReturnsTrue() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "vision-model", supportsImageUpload: true, entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "vision-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertTrue(controller.selectedModelSupportsImageUpload)
    }

    func testWhenSelectedModelDoesNotSupportImages_ThenReturnsFalse() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "text-only-model", supportsImageUpload: false, entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "text-only-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertFalse(controller.selectedModelSupportsImageUpload)
    }

    func testWhenSelectedModelNotInList_ThenFallsBackToFirstAccessible() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "some-model", supportsImageUpload: true, entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "nonexistent-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — stale selection cleared, falls back to "some-model"
        XCTAssertNil(mockPreferences.selectedModelId)
        XCTAssertEqual(controller.persistedModelId, "some-model")
        XCTAssertTrue(controller.selectedModelSupportsImageUpload)
    }

    // MARK: - Model Fetch Tests

    func testWhenOmnibarActivated_ThenModelsFetched() async {
        // Given
        mockModelsService.modelsToReturn = [
            AIChatRemoteModel(id: "gpt-4o-mini", name: "GPT-4o mini", modelShortName: "4o-mini",
                              provider: "openai", entityHasAccess: true, supportsImageUpload: false,
                              supportedTools: [], accessTier: ["free"])
        ]

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.models.count, 1)
        XCTAssertEqual(controller.models.first?.id, "gpt-4o-mini")
    }

    func testWhenModelFetchFails_ThenModelsRemainEmpty() async {
        // Given
        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertTrue(controller.models.isEmpty)
    }

    // MARK: - Per-tab State Preservation Tests

    func testWhenToolModeChanges_ThenPersistedToActiveTabSharedState() {
        // When
        controller.toggleImageGenerationMode()

        // Then
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedState?.aiChatToolMode, .imageGeneration)
    }

    func testWhenToolModeTogglesOff_ThenSharedStateCleared() {
        // Given
        controller.toggleImageGenerationMode()
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedState?.aiChatToolMode, .imageGeneration)

        // When
        controller.toggleImageGenerationMode()

        // Then
        XCTAssertNil(sharedState?.aiChatToolMode)
    }

    func testWhenTabSwitchesToTabWithSavedToolMode_ThenControllerRestoresIt() {
        // Given — tab 1 has image-gen active for the tab, tab 2 is fresh
        let tab1SharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        tab1SharedState?.setAIChatToolMode(.imageGeneration)
        tabCollectionViewModel.appendNewTab()
        XCTAssertNil(controller.activeToolMode, "Tab 2 has no tool mode; controller should be nil after switch")

        // When — switch back to tab 1
        tabCollectionViewModel.select(at: .unpinned(0))

        // Then
        XCTAssertEqual(controller.activeToolMode, .imageGeneration,
                       "Controller should restore tab 1's saved tool mode on switch back")
    }

    func testWhenCleanupRuns_ThenActiveTabToolModePersistIsSuppressed() {
        // Given — tab has tool mode saved via user toggle
        controller.toggleImageGenerationMode()
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedState?.aiChatToolMode, .imageGeneration)

        // When — cleanup zeroes the controller's local state
        controller.cleanup()

        // Then — the shared state MUST NOT be wiped; the `isCleaningUp` guard stops the $activeToolMode
        // sink from echoing `nil` back to the current tab. Otherwise a tab-switch-driven cleanup would
        // wipe the outgoing tab's preserved tool mode.
        XCTAssertEqual(sharedState?.aiChatToolMode, .imageGeneration,
                       "Cleanup must not propagate its zeroed state back to the tab's shared state")
        XCTAssertNil(controller.activeToolMode, "Controller-local state is cleared by cleanup")
    }

    func testWhenPersistAttachmentsToActiveTab_ThenSharedStateUpdated() {
        // Given
        let attachment = makeAttachment()

        // When
        controller.persistAttachmentsToActiveTab([attachment])

        // Then
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedState?.aiChatAttachments.count, 1)
        XCTAssertEqual(sharedState?.aiChatAttachments.first?.id, attachment.id)
    }

    func testWhenTabSwitchesToTabWithSavedAttachments_ThenOnActiveTabPanelAttachmentsChangedFires() {
        // Given — tab 1 has a saved image attachment, tab 2 is fresh. Register the panel-attachments
        // callback (the unified channel that drives the carousel for image / tab / file kinds).
        let attachment = makeAttachment()
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.setAIChatAttachments([attachment])

        var receivedPanelLists: [[AIChatPanelAttachment]] = []
        controller.onActiveTabPanelAttachmentsChanged = { panelAttachments in
            receivedPanelLists.append(panelAttachments)
        }

        // When — switch to a fresh tab; callback should fire with empty list
        tabCollectionViewModel.appendNewTab()

        // And switch back to tab 1; callback should fire with the saved image attachment
        tabCollectionViewModel.select(at: .unpinned(0))

        // Then
        XCTAssertEqual(receivedPanelLists.count, 2,
                       "Callback fires once per tab switch (the publisher emits the new tab's current value on subscription)")
        XCTAssertEqual(receivedPanelLists.first?.count, 0, "Switch to tab 2 — no attachments")
        XCTAssertEqual(receivedPanelLists.last?.count, 1, "Switch back to tab 1 — one attachment")
        if case .image(let restored) = receivedPanelLists.last?.first {
            XCTAssertEqual(restored.id, attachment.id, "The restored panel entry is the saved image")
        } else {
            XCTFail("Expected the restored panel entry to be an image attachment")
        }
    }

    // MARK: - Tab Attachments (Attach Page Content)

    func testWhenPersistTabAttachmentsToActiveTab_ThenSharedStateUpdated() {
        // Given
        let attachment = makeTabAttachment()

        // When
        controller.persistTabAttachmentsToActiveTab([attachment])

        // Then
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedState?.aiChatTabAttachments.count, 1)
        XCTAssertEqual(sharedState?.aiChatTabAttachments.first?.id, attachment.id)
    }

    func testWhenToggleTabAttachmentForUnattachedTab_ThenItIsAdded() {
        // Given — no attachments yet
        let attachment = makeTabAttachment(id: "tab-1")

        // When
        controller.toggleTabAttachment(attachment)

        // Then
        XCTAssertEqual(controller.activeTabAttachments.map(\.id), ["tab-1"])
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedState?.aiChatTabAttachments.map(\.id), ["tab-1"],
                       "Toggle-on must persist to the active tab's shared state")
    }

    func testWhenToggleTabAttachmentForAttachedTab_ThenItIsRemoved() {
        // Given — attachment is already attached
        let attachment = makeTabAttachment(id: "tab-1")
        controller.toggleTabAttachment(attachment)
        XCTAssertEqual(controller.activeTabAttachments.count, 1)

        // When — toggle the same id again
        controller.toggleTabAttachment(attachment)

        // Then
        XCTAssertTrue(controller.activeTabAttachments.isEmpty)
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertTrue(sharedState?.aiChatTabAttachments.isEmpty ?? false)
    }

    func testWhenToggleTabAttachmentMultipleDistinctIds_ThenAllAdded() {
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-1"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-2"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-3"))

        XCTAssertEqual(controller.activeTabAttachments.map(\.id), ["tab-1", "tab-2", "tab-3"],
                       "Order matches the toggle-on order; the duck.ai web app preserves this on submit")
    }

    func testWhenToggleTabAttachmentReachesDisplayCap_ThenOneOverIsAllowedButFurtherBlocked() {
        // Cap is 3; one over (displayCap 4) is allowed for the cue, then further attaches no-op.
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-1"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-2"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-3"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-4"))

        XCTAssertEqual(controller.activeTabAttachments.count, 4,
                       "Attaching one over the cap (displayCap) is allowed to surface the over-limit cue")

        // A fifth attach is a no-op — the list stays at the display cap.
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-5"))
        XCTAssertEqual(controller.activeTabAttachments.map(\.id), ["tab-1", "tab-2", "tab-3", "tab-4"],
                       "Attaching beyond the display cap is a no-op")
    }

    // MARK: - Attached tabs navigating

    /// Selected tab A holds the prompt; tab B is attached to it and then navigates.
    /// Pruning closed tabs is deferred one main-queue turn, so a move between the pinned and
    /// unpinned collections isn't read mid-transaction.
    private func waitForPendingMainQueueWork() {
        let pending = expectation(description: "pending main queue work")
        DispatchQueue.main.async { pending.fulfill() }
        wait(for: [pending], timeout: 1)
    }

    /// Selected tab A holds the prompt; tab B is attached to it and then navigates.
    private func makeControllerWithAttachedOtherTab() -> (AIChatOmnibarController, Tab) {
        let promptTab = Tab(content: .url(URL(string: "https://prompt.example")!, credential: nil, source: .ui))
        let attachedTab = Tab(content: .url(URL(string: "https://example.com")!, credential: nil, source: .ui))
        _ = tabCollectionViewModel.append(tab: attachedTab, selected: false)
        _ = tabCollectionViewModel.append(tab: promptTab, selected: true)

        let controller = AIChatOmnibarController(
            aiChatTabOpener: mockTabOpener,
            surface: .addressBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabCollectionViewModel),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabCollectionViewModel),
            pixelHandler: AddressBarPromptPixelHandler(),
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: searchPreferencesPersistor,
            preferences: mockPreferences,
            modelsService: mockModelsService,
            subscriptionManager: mockSubscriptionManager,
            subscriptionUpsellPresenter: mockSubscriptionUpsellPresenter
        )
        controller.toggleTabAttachment(AIChatTabAttachment(id: attachedTab.uuid,
                                                           title: "Example",
                                                           url: URL(string: "https://example.com")!,
                                                           favicon: nil))
        XCTAssertEqual(controller.activeTabAttachments.map(\.id), [attachedTab.uuid])
        return (controller, attachedTab)
    }

    func testWhenAttachedTabNavigates_ThenTheAttachmentFollowsIt() {
        let (controller, attachedTab) = makeControllerWithAttachedOtherTab()

        _ = attachedTab.setContent(.url(URL(string: "https://apple.com")!, credential: nil, source: .ui))

        XCTAssertEqual(controller.activeTabAttachments.map(\.url.absoluteString), ["https://apple.com"],
                       "An omnibar prompt is about a new chat, so the card follows the tab it names")
    }

    /// Switching to the attached tab used to cancel its observer, losing that tab's navigation.
    func testWhenAttachedTabNavigatesWhileItIsSelected_ThenThePromptTabsAttachmentUpdatesImmediately() {
        let (controller, attachedTab) = makeControllerWithAttachedOtherTab()
        let promptTabState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState

        // User switches to the attached tab and navigates it there.
        tabCollectionViewModel.select(tab: attachedTab)
        _ = attachedTab.setContent(.url(URL(string: "https://apple.com")!, credential: nil, source: .ui))

        XCTAssertEqual(promptTabState?.aiChatTabAttachments.map(\.url.absoluteString), ["https://apple.com"],
                       "The prompt tab's attachment must refresh as the navigation happens, not on the next visit")
        _ = controller
    }

    func testWhenAttachedTabIsClosed_ThenTheAttachmentIsDropped() throws {
        let (controller, attachedTab) = makeControllerWithAttachedOtherTab()
        let attachedIndex = tabCollectionViewModel.indexInAllTabs(where: { $0.uuid == attachedTab.uuid })

        tabCollectionViewModel.remove(at: try XCTUnwrap(attachedIndex))
        waitForPendingMainQueueWork()

        XCTAssertTrue(controller.activeTabAttachments.isEmpty, "A closed tab has no page content left to send")
    }

    func testWhenAttachedTabIsDetached_ThenItsNavigationNoLongerTouchesTheAttachments() {
        let (controller, attachedTab) = makeControllerWithAttachedOtherTab()
        controller.removeTabAttachmentFromActiveTab(id: attachedTab.uuid)
        controller.toggleTabAttachment(makeTabAttachment(id: "other-tab"))

        _ = attachedTab.setContent(.url(URL(string: "https://apple.com")!, credential: nil, source: .ui))

        XCTAssertEqual(controller.activeTabAttachments.map(\.id), ["other-tab"])
    }

    func testTabAttachmentFullAndExcessPredicates() {
        XCTAssertFalse(controller.isActiveTabAttachmentsFull)
        XCTAssertFalse(controller.hasExcessTabAttachments)

        controller.toggleTabAttachment(makeTabAttachment(id: "tab-1"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-2"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-3"))

        // At the cap (3): full, but not yet over.
        XCTAssertTrue(controller.isActiveTabAttachmentsFull)
        XCTAssertFalse(controller.hasExcessTabAttachments)

        controller.toggleTabAttachment(makeTabAttachment(id: "tab-4"))

        // One over (4): still full, and now in excess.
        XCTAssertTrue(controller.isActiveTabAttachmentsFull)
        XCTAssertTrue(controller.hasExcessTabAttachments)
    }

    func testWhenSubmitWithTabAttachmentsOverCap_ThenSubmitIsBlockedEvenWithPickerFlagOff() {
        // Regression: the cap must hold with the picker flag OFF (left off here on purpose).
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-1"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-2"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-3"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-4"))
        XCTAssertTrue(controller.hasExcessTabAttachments)
        controller.updateText("summarize these")

        // When
        controller.submit()

        // Then — submit returns early: no duck.ai tab opened, no prompt posted, attachments retained.
        XCTAssertFalse(mockTabOpener.openAIChatTabCalled, "Submit is blocked while over the tab cap")
        XCTAssertNil(AIChatPromptHandler.shared.consumeData(), "No prompt is posted while over the tab cap")
        XCTAssertEqual(controller.activeTabAttachments.count, 4,
                       "Over-cap attachments are retained so the user can remove one to unblock submit")
    }

    func testWhenSubmitWithTabAttachmentsAtCap_ThenSubmitProceeds() async {
        // At exactly the cap (3, not over), submit must proceed even with the picker enabled.
        featureFlagger.enabledFeatureFlags = [.aiChatPageContext, .aiChatOmnibarAttachMoreTabs, .aiChatTabAttachmentLimit]
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-1"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-2"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-3"))
        XCTAssertTrue(controller.isActiveTabAttachmentsFull)
        XCTAssertFalse(controller.hasExcessTabAttachments)
        controller.updateText("summarize these")

        // When — brief sleep lets the async page-context extraction settle (see sibling submit test).
        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled, "Submit proceeds when at (not over) the tab cap")
    }

    func testWhenSubmitWithTabAttachments_ThenSharedStateClearsTabAttachments() async {
        // Given — a tab is attached and there's a prompt to submit
        let attachment = makeTabAttachment(id: "tab-1")
        controller.toggleTabAttachment(attachment)
        XCTAssertFalse(controller.activeTabAttachments.isEmpty)
        controller.updateText("summarize this")

        // When
        controller.submit()
        // Submit awaits per-tab page-context extraction (M8) before clearing shared state.
        // See sibling test for the rationale on sleep vs yield-loop.
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then — submit clears the active tab's saved tab attachments (the publisher then drives
        // the carousel back to empty). The active tab's image attachments are cleared by the same
        // submit flow via the existing image-side path.
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertTrue(sharedState?.aiChatTabAttachments.isEmpty ?? false,
                      "Tab attachments are cleared from shared state after a successful submit")
    }

    func testWhenSubmitWithTabAttachments_ThenSubmitProceedsAndPixelFires() async {
        // Given — two tab attachments. Note: in this unit test, the `TabCollectionViewModel`
        // doesn't contain real `Tab` instances for "tab-A" / "tab-B", so the page-context
        // extractor returns nil for both and the prompt's `pageContext` ends up nil. We
        // can't unit-test the full extraction → `.multiple([...])` path here without real
        // webviews; the encoding side is covered in `AIChatNativePromptTests`.
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-A"))
        controller.toggleTabAttachment(makeTabAttachment(id: "tab-B"))
        controller.updateText("summarize these")

        // When
        controller.submit()
        // Brief sleep instead of `Task.yield`s: submit's `await extractPageContextsForOmnibarSubmit`
        // dispatches a `withTaskGroup` with one `@MainActor` child task per attached tab. With
        // both child tasks competing for the main actor with the submit task itself, the
        // scheduler interleaving isn't deterministic across runs — a fixed-count yield loop
        // sometimes finishes before the group's `for await pair in group` drains. Sleeping
        // hands the scheduler a real time slice so everything settles before we assert.
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then — submit didn't crash, the tab-opener was called, and the prompt was posted as
        // a `.query` tool. The fact that the tab ids existed at submit time is enough to
        // exercise the per-tab fetch path; whether they produce a non-nil `pageContext`
        // depends on extraction (which we don't mock here).
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled, "Submit opens the duck.ai tab")
        let prompt = AIChatPromptHandler.shared.consumeData()
        if case .query = prompt?.tool {
            // OK
        } else {
            XCTFail("Expected a `.query` tool in the submitted prompt")
        }
    }

    // MARK: - File attachments (PDFs etc.)

    func testWhenAddFileAttachment_ThenSharedStateContainsIt() {
        let attachment = makeFileAttachment(fileName: "spec.pdf")
        controller.addFileAttachmentToActiveTab(attachment)

        XCTAssertEqual(controller.activeFileAttachments.map(\.id), [attachment.id])
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedState?.aiChatFileAttachments.map(\.id), [attachment.id],
                       "File attachment is persisted to the active tab's shared state")
    }

    func testWhenRemoveFileAttachment_ThenSharedStateDropsIt() {
        let attachment = makeFileAttachment()
        controller.addFileAttachmentToActiveTab(attachment)
        XCTAssertFalse(controller.activeFileAttachments.isEmpty)

        controller.removeFileAttachmentFromActiveTab(id: attachment.id)

        XCTAssertTrue(controller.activeFileAttachments.isEmpty)
    }

    func testWhenSubmitWithFileAttachments_ThenPromptCarriesFiles() async {
        // Given — a model that supports file upload, plus an attached PDF
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "pdf-model", supportedFileTypes: ["application/pdf"], entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "pdf-model"
        controller.onOmnibarActivated()
        await waitForModels()

        let pdfData = Data("%PDF-1.4 mock".utf8)
        let attachment = AIChatFileAttachment(
            data: pdfData,
            fileName: "spec.pdf",
            mimeType: "application/pdf"
        )
        controller.addFileAttachmentToActiveTab(attachment)
        controller.updateText("summarise this PDF")

        // When
        controller.submit()
        await Task.yield()

        // Then — prompt's `query.files` carries the encoded PDF.
        let prompt = AIChatPromptHandler.shared.consumeData()
        guard case let .query(query) = prompt?.tool else {
            XCTFail("Expected a `.query` tool in the submitted prompt")
            return
        }
        XCTAssertEqual(query.files?.count, 1)
        XCTAssertEqual(query.files?.first?.fileName, "spec.pdf")
        XCTAssertEqual(query.files?.first?.mimeType, "application/pdf")
        XCTAssertEqual(query.files?.first?.data, pdfData.base64EncodedString(),
                       "File data is sent as base64")
    }

    func testWhenSubmitWithOnlyFileAttachmentAndNoText_ThenPromptIsSubmittedWithFiles() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "pdf-model", supportedFileTypes: ["application/pdf"], entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "pdf-model"
        controller.onOmnibarActivated()
        await waitForModels()

        controller.addFileAttachmentToActiveTab(makeFileAttachment(fileName: "spec.pdf"))
        controller.updateText("")

        XCTAssertTrue(controller.hasSendableAttachments)

        controller.submit()
        await Task.yield()

        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
        let prompt = AIChatPromptHandler.shared.consumeData()
        guard case let .query(query) = prompt?.tool else {
            XCTFail("Expected a `.query` tool in the submitted prompt")
            return
        }
        XCTAssertEqual(query.prompt, "")
        XCTAssertEqual(query.files?.first?.fileName, "spec.pdf")
    }

    func testWhenSubmitWithOnlyFileAttachmentUnsupportedByModel_ThenNothingHappens() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "text-model", supportedFileTypes: [], entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "text-model"
        controller.onOmnibarActivated()
        await waitForModels()

        controller.addFileAttachmentToActiveTab(makeFileAttachment(fileName: "spec.pdf"))
        controller.updateText("   ")

        XCTAssertFalse(controller.hasSendableAttachments)

        controller.submit()
        await Task.yield()

        XCTAssertFalse(mockTabOpener.openAIChatTabCalled)
    }

    func testWhenSubmitWithFileAttachments_ThenSharedStateClearsFileAttachments() async {
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "pdf-model", supportedFileTypes: ["application/pdf"], entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "pdf-model"
        controller.onOmnibarActivated()
        await waitForModels()

        controller.addFileAttachmentToActiveTab(makeFileAttachment(fileName: "a.pdf"))
        controller.updateText("summarise")

        controller.submit()
        await Task.yield()

        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertTrue(sharedState?.aiChatFileAttachments.isEmpty ?? false,
                      "File attachments are cleared from shared state after a successful submit")
    }

    // MARK: - Pasted text

    private func enablePasteText() {
        featureFlagger.enabledFeatureFlags = [.aiChatTabAttachmentLimit, .aiChatOmnibarTools, .aiChatPasteText]
    }

    private var activeSharedState: AddressBarSharedTextState? {
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
    }

    func testWhenPasteReachesThreshold_ThenItBecomesAPastedTextAndTypedTextIsKept() {
        enablePasteText()
        controller.updateText("summarize this")
        let paste = String(repeating: "a", count: 4_000)

        XCTAssertTrue(controller.attachPastedTextIfLong(paste))

        XCTAssertEqual(activeSharedState?.aiChatPastedTexts.map(\.content), [paste])
        XCTAssertEqual(controller.currentText, "summarize this")
    }

    func testWhenPastedTextIsEdited_ThenItsContentIsReplacedInPlaceAndTheFooterMeasuresThePrompt() throws {
        enablePasteText()
        controller.updateText(String(repeating: "t", count: 12_000))
        XCTAssertTrue(controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000)))
        XCTAssertTrue(controller.attachPastedTextIfLong(String(repeating: "b", count: 4_000)))
        let first = try XCTUnwrap(controller.activePastedTexts.first)
        let viewModel = try XCTUnwrap(controller.pastedTextEditorViewModel(id: first.id))

        viewModel.text = String(repeating: "c", count: 4_500)
        XCTAssertEqual(viewModel.excess, 4_500)
        XCTAssertEqual(controller.activePastedTexts.map(\.content), [first.content, String(repeating: "b", count: 4_000)], "editing alone keeps the paste")

        viewModel.save()
        XCTAssertEqual(controller.activePastedTexts.map(\.content), [String(repeating: "c", count: 4_500), String(repeating: "b", count: 4_000)])
        XCTAssertEqual(controller.activePastedTexts.first?.id, first.id, "the chip keeps its place")
    }

    func testWhenPasteIsBelowThreshold_ThenItIsLeftForInlinePaste() {
        enablePasteText()

        XCTAssertFalse(controller.attachPastedTextIfLong(String(repeating: "a", count: 3_999)))
        XCTAssertEqual(activeSharedState?.aiChatPastedTexts, [])
    }

    func testWhenPasteIsOnlyWhitespace_ThenItIsLeftForInlinePaste() {
        enablePasteText()

        XCTAssertFalse(controller.attachPastedTextIfLong(String(repeating: " \n", count: 2_000)))
        XCTAssertEqual(activeSharedState?.aiChatPastedTexts, [])
    }

    func testWhenPasteCountsSurroundingWhitespace_ThenItIsAttachedVerbatim() {
        enablePasteText()
        let paste = String(repeating: "a", count: 3_990) + String(repeating: "\n", count: 10)

        XCTAssertTrue(controller.attachPastedTextIfLong(paste))
        XCTAssertEqual(activeSharedState?.aiChatPastedTexts.map(\.content), [paste])
    }

    func testWhenPasteTextFlagIsOff_ThenLongPasteIsLeftForInlinePaste() {
        featureFlagger.enabledFeatureFlags = [.aiChatOmnibarTools]
        XCTAssertFalse(controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000)))

        featureFlagger.enabledFeatureFlags = [.aiChatPasteText]
        XCTAssertFalse(controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000)))

        XCTAssertEqual(activeSharedState?.aiChatPastedTexts, [])
    }

    func testWhenPastedTextIsRemoved_ThenOnlyThatChipLeaves() {
        enablePasteText()
        let first = String(repeating: "a", count: 4_000)
        let second = String(repeating: "b", count: 4_000)
        _ = controller.attachPastedTextIfLong(first)
        _ = controller.attachPastedTextIfLong(second)

        controller.removePastedTextFromActiveTab(id: controller.activePastedTexts[0].id)

        XCTAssertEqual(activeSharedState?.aiChatPastedTexts.map(\.content), [second])
    }

    func testWhenSubmittedWithTwoPastes_ThenQueryCarriesThemInPasteOrderAndChipsAreCleared() async {
        enablePasteText()
        let first = "  first\n" + String(repeating: "a", count: 4_000) + "\n"
        let second = String(repeating: "b", count: 4_000)
        _ = controller.attachPastedTextIfLong(first)
        _ = controller.attachPastedTextIfLong(second)
        controller.updateText("compare these")

        controller.submit()
        await Task.yield()

        let query = submittedQuery()
        XCTAssertEqual(query?.prompt, "compare these")
        XCTAssertEqual(query?.attachments.textPasted?.map(\.content), [first, second])
        XCTAssertEqual(activeSharedState?.aiChatPastedTexts, [])
        XCTAssertEqual(activeSharedState?.aiChatPanelAttachments, [])
    }

    func testWhenPastesAreAttached_ThenEachFiresTheAttachedPixel() {
        enablePasteText()

        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        _ = controller.attachPastedTextIfLong("short")

        XCTAssertEqual(pixelHandler.events.filter { $0 == .pastedTextAttached }.count, 1)
    }

    func testWhenPastedTextIsSaved_ThenEditedFiresOnlyIfContentChanged() throws {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        let id = try XCTUnwrap(controller.activePastedTexts.first?.id)

        try XCTUnwrap(controller.pastedTextEditorViewModel(id: id)).save()
        XCTAssertFalse(pixelHandler.events.contains(.pastedTextEdited))

        let viewModel = try XCTUnwrap(controller.pastedTextEditorViewModel(id: id))
        viewModel.text = String(repeating: "b", count: 4_000)
        viewModel.save()
        XCTAssertEqual(pixelHandler.events.filter { $0 == .pastedTextEdited }.count, 1)
    }

    func testWhenChipIsGoneBeforeSave_ThenEditedDoesNotFire() throws {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        let id = try XCTUnwrap(controller.activePastedTexts.first?.id)
        let viewModel = try XCTUnwrap(controller.pastedTextEditorViewModel(id: id))
        controller.removePastedTextFromActiveTab(id: id)

        viewModel.text = String(repeating: "b", count: 4_000)
        viewModel.save()

        XCTAssertFalse(pixelHandler.events.contains(.pastedTextEdited))
    }

    func testWhenSubmittedWithPastes_ThenSubmitWithPastedTextCarriesTheCount() async {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        _ = controller.attachPastedTextIfLong(String(repeating: "b", count: 4_000))
        controller.updateText("compare these")

        controller.submit()
        await Task.yield()

        XCTAssertTrue(pixelHandler.events.contains(.submittedWithPastedText(count: 2)))
        XCTAssertFalse(pixelHandler.events.contains(.pastedTextRemoved), "a submit is not a removal")
    }

    func testWhenSubmittedWithoutPastes_ThenNoSubmitWithPastedTextPixel() async {
        enablePasteText()
        controller.updateText("what is a duck")

        controller.submit()
        await Task.yield()

        XCTAssertFalse(pixelHandler.events.contains { if case .submittedWithPastedText = $0 { true } else { false } })
    }

    func testWhenSubmittedWithoutPastes_ThenQueryJSONHasNoTextPastedKey() async throws {
        enablePasteText()
        controller.updateText("what is a duck")

        controller.submit()
        await Task.yield()

        let query = try XCTUnwrap(submittedQuery())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(query)) as? [String: Any])
        XCTAssertNil(json["textPasted"])
    }

    func testWhenOnlyAPasteIsStaged_ThenEmptyPromptCanBeSubmitted() async {
        enablePasteText()
        let paste = String(repeating: "a", count: 4_000)
        _ = controller.attachPastedTextIfLong(paste)
        controller.updateText("")

        XCTAssertTrue(controller.hasSendableAttachments)

        controller.submit()
        await Task.yield()

        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
        let query = submittedQuery()
        XCTAssertEqual(query?.prompt, "")
        XCTAssertEqual(query?.attachments.textPasted?.map(\.content), [paste])
    }

    func testWhenAPasteIsStagedAndTheTextIsAURL_ThenItIsSentToDuckAIInsteadOfNavigating() async {
        enablePasteText()
        let paste = String(repeating: "a", count: 4_000)
        _ = controller.attachPastedTextIfLong(paste)
        controller.updateText("example.com")

        controller.submit()
        await Task.yield()

        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
        let query = submittedQuery()
        XCTAssertEqual(query?.prompt, "example.com")
        XCTAssertEqual(query?.attachments.textPasted?.map(\.content), [paste])
    }

    func testWhenSwitchingTabsAndBack_ThenPastedTextStaysOnItsTab() {
        enablePasteText()
        let paste = String(repeating: "a", count: 4_000)
        _ = controller.attachPastedTextIfLong(paste)

        tabCollectionViewModel.appendNewTab()
        XCTAssertEqual(controller.activePastedTexts, [], "The new tab has no pasted text")

        tabCollectionViewModel.select(at: .unpinned(0))
        XCTAssertEqual(controller.activePastedTexts.map(\.content), [paste])
    }

    func testWhenPasteTextFlagTurnsOff_ThenStagedPastedTextsAreCleared() async {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        let sharedState = activeSharedState
        let cleared = expectation(description: "Pasted texts cleared")
        let cancellable = sharedState?.$aiChatPastedTexts
            .dropFirst()
            .sink { if $0.isEmpty { cleared.fulfill() } }

        featureFlagger.enabledFeatureFlags = [.aiChatOmnibarTools]
        featureFlagger.triggerUpdate()

        await fulfillment(of: [cleared], timeout: 1)
        XCTAssertEqual(sharedState?.aiChatPanelAttachments, [])
        cancellable?.cancel()
    }

    func testWhenReturningToATabAfterPasteTextFlagTurnedOff_ThenItsPastedTextsAreCleared() {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        let firstTabState = activeSharedState
        tabCollectionViewModel.appendNewTab()

        featureFlagger.enabledFeatureFlags = [.aiChatOmnibarTools]
        tabCollectionViewModel.select(at: .unpinned(0))

        XCTAssertEqual(firstTabState?.aiChatPastedTexts, [])
        XCTAssertEqual(controller.activePastedTexts, [])
    }

    func testWhenTabChangesWhileSubmitting_ThenOnlyTheSubmittedPastesLeaveTheirTab() async {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        let submittingTabState = activeSharedState
        let waiting = expectation(description: "Submit waits for attachments")
        var release: CheckedContinuation<Void, Never>?
        controller.waitForAttachmentsReady = {
            await withCheckedContinuation { continuation in
                release = continuation
                waiting.fulfill()
            }
        }

        controller.submit()
        await fulfillment(of: [waiting], timeout: 1)
        tabCollectionViewModel.appendNewTab()
        let unsent = String(repeating: "b", count: 4_000)
        _ = controller.attachPastedTextIfLong(unsent)
        let otherTabState = activeSharedState
        release?.resume()
        for _ in 0..<100 where !mockDelegate.didSubmitCalled { await Task.yield() }

        XCTAssertTrue(mockDelegate.didSubmitCalled)
        XCTAssertEqual(submittingTabState?.aiChatPastedTexts, [])
        XCTAssertEqual(otherTabState?.aiChatPastedTexts.map(\.content), [unsent])
    }

    func testWhileASubmitWaitsForAttachments_ThenTheEmptyInputIsMarkedAsSubmitting() async {
        controller.updateText("hello there")
        let waiting = expectation(description: "Submit waits for attachments")
        var release: CheckedContinuation<Void, Never>?
        controller.waitForAttachmentsReady = {
            await withCheckedContinuation { continuation in
                release = continuation
                waiting.fulfill()
            }
        }

        controller.submit()
        await fulfillment(of: [waiting], timeout: 1)

        XCTAssertEqual(controller.currentText, "")
        XCTAssertTrue(controller.isSubmitting)

        release?.resume()
        for _ in 0..<100 where !mockDelegate.didSubmitCalled { await Task.yield() }

        XCTAssertTrue(mockDelegate.didSubmitCalled)
        XCTAssertFalse(controller.isSubmitting)
    }

    // MARK: - Prompt length limit

    func testWhenTypedAndPastedTextReachExactlyTheLimit_ThenThePromptIsSent() async {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        controller.updateText(String(repeating: "b", count: 12_000))

        XCTAssertEqual(controller.promptLength, AIChatPromptLength(count: 16_000, limit: 16_000))
        XCTAssertNil(controller.promptOverLimitExcess)

        controller.submit()
        for _ in 0..<100 where !mockDelegate.didSubmitCalled { await Task.yield() }
        XCTAssertTrue(mockDelegate.didSubmitCalled)
    }

    func testWhenTypedAndPastedTextGoOneOverTheLimit_ThenNeitherEnterNorSendSubmits() async {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        controller.updateText(String(repeating: "b", count: 12_001))

        XCTAssertEqual(controller.promptOverLimitExcess, 1)

        controller.submit()
        controller.submit(sentWithAsk: true)
        for _ in 0..<100 { await Task.yield() }
        XCTAssertFalse(mockDelegate.didSubmitCalled)
        XCTAssertEqual(activeSharedState?.aiChatPastedTexts.count, 1, "The paste stays staged")
    }

    func testWhenOnlyTypedTextIsOverTheLimit_ThenThePromptIsOver() {
        enablePasteText()
        controller.updateText(String(repeating: "b", count: 16_001))

        XCTAssertEqual(controller.promptOverLimitExcess, 1)
    }

    func testWhenTextHasEmoji_ThenEachCountsAsTwoCharacters() {
        enablePasteText()
        controller.updateText(String(repeating: "😀", count: 8_000))
        XCTAssertNil(controller.promptOverLimitExcess)

        controller.updateText(String(repeating: "😀", count: 8_000) + "a")
        XCTAssertEqual(controller.promptOverLimitExcess, 1)
    }

    func testWhenRemovingAPasteBringsThePromptUnderTheLimit_ThenItIsNoLongerOver() {
        enablePasteText()
        _ = controller.attachPastedTextIfLong(String(repeating: "a", count: 4_000))
        controller.updateText(String(repeating: "b", count: 12_001))
        XCTAssertEqual(controller.promptOverLimitExcess, 1)

        controller.removePastedTextFromActiveTab(id: controller.activePastedTexts[0].id)

        XCTAssertNil(controller.promptOverLimitExcess)
    }

    func testWhenPasteTextFlagIsOff_ThenALongPromptHasNoLimitAndIsSent() async {
        controller.updateText(String(repeating: "b", count: 16_001))

        XCTAssertNil(controller.promptLength)

        controller.submit()
        for _ in 0..<100 where !mockDelegate.didSubmitCalled { await Task.yield() }
        XCTAssertTrue(mockDelegate.didSubmitCalled)
    }

    func testWhenAnImageIsAttachedAndItsLimitIsLower_ThenTheLowerLimitAppliesUntilTheImageIsRemoved() async {
        enablePasteText()
        await loadVisionModel(limits: makeAttachmentLimits(maxInputCharsWithAttachments: 10_000))
        let image = makeAttachment()
        XCTAssertTrue(controller.addImageAttachmentToActiveTab(image))
        controller.updateText(String(repeating: "b", count: 10_001))

        XCTAssertEqual(controller.promptLength?.limit, 10_000)
        XCTAssertEqual(controller.promptOverLimitExcess, 1)

        controller.removeImageAttachmentFromActiveTab(id: image.id)

        XCTAssertEqual(controller.promptLength?.limit, 16_000)
        XCTAssertNil(controller.promptOverLimitExcess)
    }

    func testWhenAnImageIsAttachedAndItsLimitIsHigher_ThenTheSharedLimitApplies() async {
        enablePasteText()
        await loadVisionModel(limits: makeAttachmentLimits(maxInputCharsWithAttachments: 20_000))
        XCTAssertTrue(controller.addImageAttachmentToActiveTab(makeAttachment()))
        controller.updateText(String(repeating: "b", count: 16_001))

        XCTAssertEqual(controller.promptOverLimitExcess, 1)
    }

    func testWhenFilesAndTabsAreAttached_ThenTheLimitIsNotLowered() async {
        enablePasteText()
        await loadPDFModel(limits: makeAttachmentLimits(maxInputCharsWithAttachments: 10_000))
        controller.addFileAttachmentToActiveTab(makeFileAttachment())
        controller.toggleTabAttachment(makeTabAttachment())
        controller.updateText(String(repeating: "b", count: 16_000))

        XCTAssertEqual(controller.promptLength?.limit, 16_000)
        XCTAssertNil(controller.promptOverLimitExcess)
    }

    // MARK: - Submit-time file re-validation

    func testWhenSubmitWithOversizedFile_ThenSubmitIsBlockedAndErrorSurfaces() async {
        await loadPDFModel(limits: makeAttachmentLimits(maxFileSizeMB: 1))
        var reportedError: String?
        controller.onAttachmentValidationFailed = { reportedError = $0 }

        controller.addFileAttachmentToActiveTab(makePDFAttachment(byteCount: 1_048_577, pageCount: 1))
        controller.updateText("summarise this PDF")

        controller.submit()
        await Task.yield()

        XCTAssertFalse(mockTabOpener.openAIChatTabCalled, "An over-size file must not reach the backend")
        XCTAssertNil(AIChatPromptHandler.shared.consumeData(), "No prompt is posted when submit is blocked")
        XCTAssertEqual(reportedError, UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: 1))
        XCTAssertEqual(controller.activeFileAttachments.count, 1, "A blocked submit leaves the attachment in place")
    }

    func testWhenSubmitWithFilesOverTotalSizeLimit_ThenSubmitIsBlocked() async {
        // Each file is inside the per-file limit; only the cumulative pass catches the total.
        await loadPDFModel(limits: makeAttachmentLimits(maxFileSizeMB: 1, maxTotalFileSizeBytes: 1_500_000))
        var reportedError: String?
        controller.onAttachmentValidationFailed = { reportedError = $0 }

        controller.addFileAttachmentToActiveTab(makePDFAttachment(byteCount: 800_000, pageCount: 1))
        controller.addFileAttachmentToActiveTab(makePDFAttachment(byteCount: 800_000, pageCount: 1))
        controller.updateText("compare these")

        controller.submit()
        await Task.yield()

        XCTAssertFalse(mockTabOpener.openAIChatTabCalled)
        // The copy rounds the byte budget up to whole MB (1_500_000 bytes -> "2 MB").
        XCTAssertEqual(reportedError, UserText.aiChatAttachmentFilesExceedTotalSizeLimit(maxTotalFileSizeMB: 2))
    }

    func testWhenSubmitWithFileOverPageLimit_ThenSubmitIsBlocked() async {
        await loadPDFModel(limits: makeAttachmentLimits(maxPagesPerFile: 15))
        var reportedError: String?
        controller.onAttachmentValidationFailed = { reportedError = $0 }

        controller.addFileAttachmentToActiveTab(makePDFAttachment(byteCount: 1_000, pageCount: 16))
        controller.updateText("summarise")

        controller.submit()
        await Task.yield()

        XCTAssertFalse(mockTabOpener.openAIChatTabCalled)
        XCTAssertEqual(reportedError, UserText.aiChatAttachmentFileTooManyPages(maxPagesPerFile: 15))
    }

    func testWhenSubmitWithFileWithinLimits_ThenSubmitProceeds() async {
        await loadPDFModel(limits: makeAttachmentLimits())
        var reportedError: String?
        controller.onAttachmentValidationFailed = { reportedError = $0 }

        controller.addFileAttachmentToActiveTab(makePDFAttachment(byteCount: 100_000, pageCount: 5))
        controller.updateText("summarise")

        controller.submit()
        await Task.yield()

        XCTAssertTrue(mockTabOpener.openAIChatTabCalled, "A valid file still submits")
        XCTAssertNil(reportedError)
        guard case let .query(query)? = AIChatPromptHandler.shared.consumeData()?.tool else {
            XCTFail("Expected a `.query` tool in the submitted prompt")
            return
        }
        XCTAssertEqual(query.files?.count, 1)
    }

    func testWhenLimitsAreUnavailable_ThenOversizedFileStillSubmits() async {
        // Deliberate: blocking here would make PDFs unsendable whenever the models endpoint is unreachable.
        await loadPDFModel(limits: nil)
        var reportedError: String?
        controller.onAttachmentValidationFailed = { reportedError = $0 }

        controller.addFileAttachmentToActiveTab(makePDFAttachment(byteCount: 30_000_000, pageCount: nil))
        controller.updateText("summarise")

        controller.submit()
        await Task.yield()

        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
        XCTAssertNil(reportedError)
    }

    func testWhenSubmitWithoutTabAttachments_ThenPromptOmitsPageContext() async {
        // Given — only text, no attachments
        controller.updateText("just text")

        // When
        controller.submit()
        await Task.yield()

        // Then — the prompt's top-level `pageContext` is nil so the duck.ai web app sees no
        // extra field (the omnibar never auto-attaches the current page — current-page
        // behavior is sidebar-only).
        let prompt = AIChatPromptHandler.shared.consumeData()
        XCTAssertNil(prompt?.pageContext,
                     "No tab attachments → omnibar omits `pageContext` entirely on the prompt")
    }

    func testWhenTabSwitchesToTabWithSavedTabAttachments_ThenPanelAttachmentsCallbackFires() {
        // Given — tab 1 has a saved attachment. It has to name an open tab sitting on the page the
        // attachment records: a closed tab is pruned, and one on another page is a navigation.
        let attachedTab = Tab(content: .url(URL(string: "https://example.com")!, credential: nil, source: .ui))
        _ = tabCollectionViewModel.append(tab: attachedTab, selected: false)
        let attachment = makeTabAttachment(id: attachedTab.uuid)
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.setAIChatTabAttachments([attachment])

        var receivedLists: [[AIChatPanelAttachment]] = []
        controller.onActiveTabPanelAttachmentsChanged = { lists in
            receivedLists.append(lists)
        }

        // When — switch to fresh tab 2 and back to tab 1
        tabCollectionViewModel.appendNewTab()
        tabCollectionViewModel.select(at: .unpinned(0))

        // Then — the publisher emits the current value on each new subscription, so we expect
        // one callback per tab switch with that tab's saved list.
        XCTAssertGreaterThanOrEqual(receivedLists.count, 2,
                       "Callback fires on every tab switch (publisher delivers initial value on subscribe)")
        XCTAssertTrue(receivedLists.contains { $0.isEmpty }, "Tab 2 has no panel attachments")
        XCTAssertTrue(
            receivedLists.contains { list in
                if case .tab(let tab) = list.first { return tab.id == attachment.id }
                return false
            },
            "Tab 1's saved tab attachment is handed back when switching back"
        )
    }

    func testWhenUpdateSelection_ThenPersistedToActiveTabSharedState() {
        // Given
        controller.updateText("hello world")

        // When
        controller.updateSelection(NSRange(location: 6, length: 0))

        // Then
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        XCTAssertEqual(sharedState?.selectionRange, NSRange(location: 6, length: 0))
    }

    func testCurrentSelectionRangeReflectsActiveTabSharedState() {
        // Given
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.updateText("hello")
        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
            .updateSelection(NSRange(location: 3, length: 2))

        // Then
        XCTAssertEqual(controller.currentSelectionRange, NSRange(location: 3, length: 2))
    }

    func testWhenTabSwitchesToTabWithSavedDraft_ThenControllerRestoresTextAndSelection() {
        // Given — tab 1 holds a draft with a live selection, tab 2 is fresh
        controller.updateText("hello world")
        controller.updateSelection(NSRange(location: 6, length: 5))
        tabCollectionViewModel.appendNewTab()
        XCTAssertEqual(controller.currentText, "", "Tab 2 has no draft; controller should be empty after switch")

        // When — switch back to tab 1
        tabCollectionViewModel.select(at: .unpinned(0))

        // Then
        XCTAssertEqual(controller.currentText, "hello world",
                       "Controller should restore tab 1's draft text on switch back")
        XCTAssertEqual(controller.currentSelectionRange, NSRange(location: 6, length: 5),
                       "Controller should restore tab 1's cursor position on switch back")
    }

    func testWhenOnOmnibarActivatedAfterCleanup_ThenRestoresTextAndToolModeFromSharedState() {
        // Given — simulate a draft: user typed, selected a tool, attached an image on this tab.
        let sharedState = tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState
        sharedState?.updateText("my prompt")
        sharedState?.setAIChatToolMode(.webSearch)
        let attachment = makeAttachment()
        sharedState?.setAIChatAttachments([attachment])

        // Cleanup wipes the controller's local state (e.g. user toggled Duck.ai off). It does NOT
        // clear shared state — the carousel re-syncs via the always-on `$aiChatPanelAttachments`
        // subscription, so no separate "restore on activate" callback is needed any more.
        controller.cleanup()
        XCTAssertEqual(controller.currentText, "")
        XCTAssertNil(controller.activeToolMode)

        // When — user toggles Duck.ai back on; the panel calls onOmnibarActivated.
        controller.onOmnibarActivated(shouldFetchSuggestions: false)

        // Then — the controller pulls text / tool mode from shared state so the user sees their draft.
        XCTAssertEqual(controller.currentText, "my prompt")
        XCTAssertEqual(controller.activeToolMode, .webSearch)
        // Attachments are preserved on shared state across the cleanup → activate cycle.
        XCTAssertEqual(sharedState?.aiChatAttachments.first?.id, attachment.id)
    }

    // MARK: - URL Classification with Multi-Word Input

    func testWhenSubmittedWithURLFollowedByNewlineAndText_ThenTreatedAsPrompt() async {
        // Given
        controller.updateText("https://google.com\ntest")

        // When
        controller.submit()
        await Task.yield()

        // Then — the multi-word pre-filter in `classifyAsNavigableURL` rejects this as a URL and falls
        // through to the chat-query path. Previously URL.init would strip the newline and the browser
        // would navigate to "https://google.comtest/".
        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled,
                       "Input with a newline after a URL is a prompt, not a URL")
        XCTAssertTrue(mockDelegate.didSubmitCalled)
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
    }

    func testWhenSubmittedWithURLFollowedBySpaceAndText_ThenTreatedAsPrompt() async {
        // Given
        controller.updateText("https://google.com tell me about it")

        // When
        controller.submit()
        await Task.yield()

        // Then
        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertTrue(mockDelegate.didSubmitCalled)
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
    }

    func testWhenSubmittedWithURLFollowedByTabAndText_ThenTreatedAsPrompt() async {
        // Given
        controller.updateText("https://google.com\tcontext")

        // When
        controller.submit()
        await Task.yield()

        // Then
        XCTAssertFalse(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertTrue(mockDelegate.didSubmitCalled)
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled)
    }

    func testWhenSubmittedWithPureURL_ThenStillNavigates() {
        // Regression guard for the multi-word filter — a pure URL (no internal whitespace) must still
        // navigate. Covered loosely by other tests but asserted explicitly here with the exact form
        // from the bug report.
        controller.updateText("https://google.com")
        controller.submit()
        XCTAssertTrue(mockDelegate.didRequestNavigationToURLCalled)
        XCTAssertEqual(mockDelegate.lastNavigationURL?.host, "google.com")
    }

    // MARK: - Web Search Model Support Tests

    func testWhenModelsNotLoaded_ThenSelectedModelSupportsWebSearchDefaultsToTrue() {
        // Then — conservative default keeps the Tools menu item visible until we know otherwise
        XCTAssertTrue(controller.models.isEmpty)
        XCTAssertTrue(controller.selectedModelSupportsWebSearch)
    }

    func testWhenSelectedModelSupportsWebSearch_ThenSelectedModelSupportsWebSearchReturnsTrue() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "ws-model", supportedTools: ["WebSearch"])
        ]
        mockPreferences.selectedModelId = "ws-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertTrue(controller.selectedModelSupportsWebSearch)
    }

    func testWhenSelectedModelDoesNotSupportWebSearch_ThenSelectedModelSupportsWebSearchReturnsFalse() async {
        // Given — model advertises other tools but not WebSearch
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "no-ws-model", supportedTools: ["NewsSearch"])
        ]
        mockPreferences.selectedModelId = "no-ws-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertFalse(controller.selectedModelSupportsWebSearch)
    }

    func testWhenSwitchingToUnsupportedModel_ThenWebSearchModeIsDeactivated() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "ws-supported", supportedTools: ["WebSearch"]),
            makeRemoteModel(id: "ws-unsupported", supportedTools: [])
        ]
        mockPreferences.selectedModelId = "ws-supported"
        controller.onOmnibarActivated()
        await waitForModels()
        controller.toggleWebSearchMode()
        XCTAssertTrue(controller.isWebSearchMode)

        // When
        controller.updateSelectedModel("ws-unsupported")

        // Then
        XCTAssertFalse(controller.isWebSearchMode)
    }

    func testWhenSwitchingBetweenSupportingModels_ThenWebSearchModeIsPreserved() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "ws-a", supportedTools: ["WebSearch"]),
            makeRemoteModel(id: "ws-b", supportedTools: ["WebSearch"])
        ]
        mockPreferences.selectedModelId = "ws-a"
        controller.onOmnibarActivated()
        await waitForModels()
        controller.toggleWebSearchMode()
        XCTAssertTrue(controller.isWebSearchMode)

        // When
        controller.updateSelectedModel("ws-b")

        // Then
        XCTAssertTrue(controller.isWebSearchMode)
    }

    func testWhenFetchModelsRevealsUnsupportedPersistedModel_ThenWebSearchModeIsDeactivated() async {
        // Given — user toggled Web Search before models loaded (conservative default allowed it),
        // persisted model turns out not to support it
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "no-ws", supportedTools: [])
        ]
        mockPreferences.selectedModelId = "no-ws"
        controller.toggleWebSearchMode()
        XCTAssertTrue(controller.isWebSearchMode)

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertFalse(controller.isWebSearchMode)
    }

    // MARK: - Image Generation Model Support Tests

    func testWhenModelsNotLoaded_ThenSelectedModelSupportsImageGenerationDefaultsToTrue() {
        // Then — conservative default keeps the Tools menu item visible until we know otherwise
        XCTAssertTrue(controller.models.isEmpty)
        XCTAssertTrue(controller.selectedModelSupportsImageGeneration)
    }

    func testWhenSelectedModelSupportsGenerateImage_ThenSelectedModelSupportsImageGenerationReturnsTrue() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "img-model", supportedTools: ["GenerateImage"])
        ]
        mockPreferences.selectedModelId = "img-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertTrue(controller.selectedModelSupportsImageGeneration)
    }

    func testWhenSelectedModelDoesNotSupportGenerateImage_ThenSelectedModelSupportsImageGenerationReturnsFalse() async {
        // Given — model advertises other tools but not GenerateImage
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "mistral", supportedTools: ["NewsSearch"])
        ]
        mockPreferences.selectedModelId = "mistral"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertFalse(controller.selectedModelSupportsImageGeneration)
    }

    // MARK: - Updated Create Image Model Switching Tests

    func testWhenUpdatedCreateImageIsEnabledAndSelectedModelIsUnsupported_ThenSuggestedModelIsSelectedAndNoticeIsReturned() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "mistral", modelShortName: "Mistral Small"),
            makeRemoteModel(id: "first-capable", modelShortName: "GPT-5.4", supportedTools: ["GenerateImage"], label: .usesLimitsFaster),
            makeRemoteModel(id: "suggested", modelShortName: "GPT-5.4 mini", supportedTools: ["GenerateImage"], label: .everydayUse)
        ]
        mockPreferences.selectedModelId = "mistral"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        let notice = controller.toggleImageGenerationMode()

        // Then
        XCTAssertTrue(controller.isImageGenerationMode)
        XCTAssertEqual(mockPreferences.selectedModelId, "suggested")
        XCTAssertEqual(notice?.previousModelShortName, "Mistral Small")
        XCTAssertEqual(notice?.newModelShortName, "GPT-5.4 mini")
        XCTAssertEqual(notice?.previousModelHasExtraPrivacyProtections, false)
        XCTAssertTrue(pixelHandler.events.contains(.createImageModelSwitched(
            fromModelId: "mistral",
            toModelId: "suggested",
            fromModelPrivacyPreserving: false
        )))
    }

    func testWhenUpdatedCreateImageSwitchesFromOSSModel_ThenNoticeMentionsExtraPrivacyProtections() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "gpt-oss-120b", modelShortName: "GPT-OSS", provider: "tinfoil"),
            makeRemoteModel(id: "image-model", modelShortName: "GPT-5.4", supportedTools: ["GenerateImage"])
        ]
        mockPreferences.selectedModelId = "gpt-oss-120b"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        let notice = controller.toggleImageGenerationMode()

        // Then
        XCTAssertEqual(mockPreferences.selectedModelId, "image-model")
        XCTAssertEqual(notice?.previousModelShortName, "GPT-OSS")
        XCTAssertEqual(notice?.newModelShortName, "GPT-5.4")
        XCTAssertEqual(notice?.previousModelHasExtraPrivacyProtections, true)
        XCTAssertTrue(pixelHandler.events.contains(.createImageModelSwitched(
            fromModelId: "gpt-oss-120b",
            toModelId: "image-model",
            fromModelPrivacyPreserving: true
        )))
    }

    func testWhenSelectedModelAlreadySupportsImageGeneration_ThenModelIsNotChangedAndNoticeIsNotReturned() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "selected", supportedTools: ["GenerateImage"]),
            makeRemoteModel(id: "suggested", supportedTools: ["GenerateImage"], label: .everydayUse)
        ]
        mockPreferences.selectedModelId = "selected"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        let notice = controller.toggleImageGenerationMode()

        // Then
        XCTAssertEqual(mockPreferences.selectedModelId, "selected")
        XCTAssertNil(notice)
        XCTAssertFalse(pixelHandler.events.contains { event in
            if case .createImageModelSwitched = event { return true }
            return false
        })
    }

    func testWhenUpdatedCreateImageIsDisabled_ThenUnsupportedSelectedModelIsNotChanged() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = false
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "unsupported"),
            makeRemoteModel(id: "image-model", supportedTools: ["GenerateImage"], label: .everydayUse)
        ]
        mockPreferences.selectedModelId = "unsupported"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        let notice = controller.toggleImageGenerationMode()

        // Then
        XCTAssertTrue(controller.isImageGenerationMode)
        XCTAssertEqual(mockPreferences.selectedModelId, "unsupported")
        XCTAssertNil(notice)
    }

    func testWhenNoAccessibleModelSupportsImageGeneration_ThenSelectedModelIsNotChangedAndLegacyModeIsUsed() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "unsupported"),
            makeRemoteModel(id: "inaccessible", entityHasAccess: false, supportedTools: ["GenerateImage"], label: .everydayUse)
        ]
        mockPreferences.selectedModelId = "unsupported"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        let notice = controller.toggleImageGenerationMode()

        // Then
        XCTAssertEqual(mockPreferences.selectedModelId, "unsupported")
        XCTAssertNil(notice)
        XCTAssertNil(controller.effectiveModelId)
        XCTAssertNil(controller.effectiveToolChoice)
        XCTAssertEqual(controller.effectiveMode, AIChatNativePrompt.imageGenerationMode)
        XCTAssertTrue(pixelHandler.events.contains(.createImageUnavailable))
    }

    func testWhenUpdatedCreateImageIsActivatedBeforeModelsLoad_ThenModelSwitchesAfterFetchAndModeStaysActive() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "unsupported", modelShortName: "Mistral Small"),
            makeRemoteModel(id: "image-model", modelShortName: "GPT-5.4 mini", supportedTools: ["GenerateImage"], label: .everydayUse)
        ]
        mockPreferences.selectedModelId = "unsupported"
        var receivedNotice: AIChatCreateImageModelSwitchNotice?
        controller.onCreateImageModelSwitchNotice = { receivedNotice = $0 }
        XCTAssertNil(controller.toggleImageGenerationMode())
        XCTAssertTrue(controller.isImageGenerationMode)

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertTrue(controller.isImageGenerationMode)
        XCTAssertEqual(mockPreferences.selectedModelId, "image-model")
        XCTAssertEqual(receivedNotice?.previousModelShortName, "Mistral Small")
        XCTAssertEqual(receivedNotice?.newModelShortName, "GPT-5.4 mini")
    }

    func testWhenSwitchingToUnsupportedModel_ThenImageGenerationModeIsDeactivated() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "img-supported", supportedTools: ["GenerateImage"]),
            makeRemoteModel(id: "img-unsupported", supportedTools: [])
        ]
        mockPreferences.selectedModelId = "img-supported"
        controller.onOmnibarActivated()
        await waitForModels()
        controller.toggleImageGenerationMode()
        XCTAssertTrue(controller.isImageGenerationMode)

        // When
        controller.updateSelectedModel("img-unsupported")

        // Then
        XCTAssertFalse(controller.isImageGenerationMode)
    }

    func testWhenSwitchingBetweenSupportingModels_ThenImageGenerationModeIsPreserved() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "img-a", supportedTools: ["GenerateImage"]),
            makeRemoteModel(id: "img-b", supportedTools: ["GenerateImage"])
        ]
        mockPreferences.selectedModelId = "img-a"
        controller.onOmnibarActivated()
        await waitForModels()
        controller.toggleImageGenerationMode()
        XCTAssertTrue(controller.isImageGenerationMode)

        // When
        controller.updateSelectedModel("img-b")

        // Then
        XCTAssertTrue(controller.isImageGenerationMode)
    }

    func testWhenFetchModelsRevealsUnsupportedPersistedModel_ThenImageGenerationModeIsDeactivated() async {
        // Given — user toggled Create Image before models loaded (conservative default allowed it),
        // persisted model turns out not to support it
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = false
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "no-img", supportedTools: [])
        ]
        mockPreferences.selectedModelId = "no-img"
        controller.toggleImageGenerationMode()
        XCTAssertTrue(controller.isImageGenerationMode)

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertFalse(controller.isImageGenerationMode)
    }

    // MARK: - Image Generation Submission Parameter Tests

    func testWhenImageGenerationModeWithCapableSelectedModel_ThenSubmissionUsesSelectedModelAndToolChoice() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "img-model", supportedTools: ["GenerateImage"])
        ]
        mockPreferences.selectedModelId = "img-model"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        controller.toggleImageGenerationMode()

        // Then — explicit model + GenerateImage tool choice, no legacy mode handoff
        XCTAssertEqual(controller.effectiveModelId, "img-model")
        XCTAssertEqual(controller.effectiveToolChoice, [AIChatRAGTool.imageGeneration.rawValue])
        XCTAssertNil(controller.effectiveMode)
    }

    func testWhenImageGenerationModeWithIncapableSelectedModel_ThenSubmissionFallsBackToFirstCapableModel() async {
        // Given — image mode active with a non-capable model selected. Gating normally prevents
        // this, but the tool mode can be restored from a tab's saved state, so submission must
        // still resolve an image-capable model.
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "mistral", supportedTools: []),
            makeRemoteModel(id: "premium-img", entityHasAccess: false, supportedTools: ["GenerateImage"]),
            makeRemoteModel(id: "free-img", supportedTools: ["GenerateImage"])
        ]
        mockPreferences.selectedModelId = "mistral"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        controller.toggleImageGenerationMode()

        // Then — inaccessible capable model is skipped, first accessible capable one wins
        XCTAssertEqual(controller.effectiveModelId, "free-img")
        XCTAssertEqual(controller.effectiveToolChoice, [AIChatRAGTool.imageGeneration.rawValue])
        XCTAssertNil(controller.effectiveMode)
    }

    func testWhenImageGenerationModeAndModelsNotLoaded_ThenSubmissionFallsBackToModeHandoff() {
        // Given — no models fetched

        // When
        controller.toggleImageGenerationMode()

        // Then — legacy shape: duck.ai routes the request from the mode field
        XCTAssertNil(controller.effectiveModelId)
        XCTAssertNil(controller.effectiveToolChoice)
        XCTAssertEqual(controller.effectiveMode, AIChatNativePrompt.imageGenerationMode)
    }

    func testWhenNotInImageGenerationMode_ThenModeAndImageToolChoiceAreNotSent() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "img-model", supportedTools: ["GenerateImage"])
        ]
        mockPreferences.selectedModelId = "img-model"
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.effectiveModelId, "img-model")
        XCTAssertNil(controller.effectiveToolChoice)
        XCTAssertNil(controller.effectiveMode)
    }

    func testWhenSubmitInImageGenerationMode_ThenPromptCarriesModelIdAndToolChoice() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "img-model", supportedTools: ["GenerateImage"])
        ]
        mockPreferences.selectedModelId = "img-model"
        controller.onOmnibarActivated()
        await waitForModels()
        controller.toggleImageGenerationMode()
        controller.updateText("a war potato")

        // When
        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertTrue(mockTabOpener.openAIChatTabCalled, "Submit opens the duck.ai tab")
        let prompt = AIChatPromptHandler.shared.consumeData()
        guard case .query(let query) = prompt?.tool else {
            XCTFail("Expected a `.query` tool in the submitted prompt")
            return
        }
        XCTAssertEqual(query.prompt, "a war potato")
        XCTAssertEqual(query.modelId, "img-model")
        XCTAssertEqual(query.toolChoice, [AIChatRAGTool.imageGeneration.rawValue])
        XCTAssertNil(query.mode)
        XCTAssertFalse(pixelHandler.events.contains(.createImageSubmittedWithUnsupportedModel))
    }

    func testWhenImageGenerationIsSubmittedWithoutAccessibleImageModel_ThenErrorPixelFiresAndLegacyModeIsUsed() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "unsupported", supportedTools: [])
        ]
        mockPreferences.selectedModelId = "unsupported"
        controller.onOmnibarActivated()
        await waitForModels()
        controller.toggleImageGenerationMode()
        controller.updateText("draw a lighthouse")

        // When
        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertTrue(pixelHandler.events.contains(.createImageUnavailable))
        XCTAssertTrue(pixelHandler.events.contains(.createImageSubmittedWithUnsupportedModel))
        let prompt = AIChatPromptHandler.shared.consumeData()
        guard case .query(let query) = prompt?.tool else {
            XCTFail("Expected a `.query` tool in the submitted prompt")
            return
        }
        XCTAssertNil(query.modelId)
        XCTAssertNil(query.toolChoice)
        XCTAssertEqual(query.mode, AIChatNativePrompt.imageGenerationMode)
    }

    func testWhenImageGenerationSwitchesToFallbackBeforeSubmission_ThenErrorPixelDoesNotFire() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.updatedCreateImage.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "unsupported", supportedTools: []),
            makeRemoteModel(id: "fallback", supportedTools: ["GenerateImage"])
        ]
        mockPreferences.selectedModelId = "unsupported"
        controller.onOmnibarActivated()
        await waitForModels()
        controller.toggleImageGenerationMode()
        controller.updateText("draw a lighthouse")

        // When
        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertFalse(pixelHandler.events.contains(.createImageSubmittedWithUnsupportedModel))
        let prompt = AIChatPromptHandler.shared.consumeData()
        guard case .query(let query) = prompt?.tool else {
            XCTFail("Expected a `.query` tool in the submitted prompt")
            return
        }
        XCTAssertEqual(query.modelId, "fallback")
        XCTAssertEqual(query.toolChoice, [AIChatRAGTool.imageGeneration.rawValue])
        XCTAssertNil(query.mode)
    }

    // MARK: - Reasoning Effort Tests

    func testWhenReasoningEffortFeatureFlagEnabled_ThenIsReasoningEffortEnabledIsTrue() {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true

        // Then
        XCTAssertTrue(controller.isReasoningEffortEnabled)
    }

    func testWhenReasoningEffortFeatureFlagDisabled_ThenIsReasoningEffortEnabledIsFalse() {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = false

        // Then
        XCTAssertFalse(controller.isReasoningEffortEnabled)
    }

    func testWhenUpdateSelectedReasoningEffort_ThenValueIsPersistedToPreferences() {
        // When
        controller.updateSelectedReasoningEffort(.low)

        // Then
        XCTAssertEqual(mockPreferences.selectedReasoningEffort, "low")
    }

    func testWhenReasoningEffortIsPersisted_ThenSelectedReasoningEffortReturnsPersistedValue() {
        // Given
        mockPreferences.selectedReasoningEffort = "medium"

        // Then
        XCTAssertEqual(controller.selectedReasoningEffort, .medium)
    }

    func testWhenPersistedReasoningEffortRawValueIsUnknown_ThenSelectedReasoningEffortIsNil() {
        // Given — backend or older build stored a raw value this app version doesn't know about
        mockPreferences.selectedReasoningEffort = "extreme"

        // Then — safely surfaces as nil rather than leaking the raw string through the typed API
        XCTAssertNil(controller.selectedReasoningEffort)
    }

    func testWhenUpdateSelectedReasoningEffortToNil_ThenPreferencesValueIsCleared() {
        // Given
        mockPreferences.selectedReasoningEffort = "low"

        // When
        controller.updateSelectedReasoningEffort(nil)

        // Then
        XCTAssertNil(mockPreferences.selectedReasoningEffort)
    }

    func testWhenCleanupCalled_ThenSelectedReasoningEffortIsPreserved() {
        // Given
        mockPreferences.selectedReasoningEffort = "medium"

        // When
        controller.cleanup()

        // Then — persisted preference is not reset by cleanup
        XCTAssertEqual(controller.selectedReasoningEffort, .medium)
    }

    func testWhenModelSupportsReasoningEfforts_ThenSelectedModelReasoningEffortsReturnsList() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "reasoning-model", entityHasAccess: true, supportedReasoningEffort: [.none, .low, .medium])
        ]
        mockPreferences.selectedModelId = "reasoning-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.selectedModelReasoningEfforts, [.none, .low, .medium])
    }

    func testWhenModelSupportsHighReasoningEffort_ThenHighValueIsAvailable() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "forward-compat-model", entityHasAccess: true, supportedReasoningEffort: [.none, .low, .high])
        ]
        mockPreferences.selectedModelId = "forward-compat-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.selectedModelReasoningEfforts, [.none, .low, .high])
    }

    func testWhenModelSupportsHighReasoningEffort_ThenItIsParsed() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "high-model", entityHasAccess: true, supportedReasoningEffort: [.low, .high])
        ]
        mockPreferences.selectedModelId = "high-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — `.high` is recognized and surfaced from the supported list
        XCTAssertEqual(controller.selectedModelReasoningEfforts, [.low, .high])
    }

    func testWhenModelSupportsBothMediumAndHigh_ThenPickerDropsMediumButValidationKeepsIt() async {
        // Given — model advertises both medium and high
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "dual-model", entityHasAccess: true, supportedReasoningEffort: [.low, .medium, .high])
        ]
        mockPreferences.selectedModelId = "dual-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — the picker collapses to a single Extended Reasoning option backed by `.high`
        XCTAssertEqual(controller.pickerReasoningEfforts, [.low, .high])
        // …but the un-deduped server-truth list still contains `.medium` for validation/submission
        XCTAssertEqual(controller.selectedModelReasoningEfforts, [.low, .medium, .high])
    }

    func testWhenModelSupportsOnlyMediumNotHigh_ThenPickerKeepsMedium() async {
        // Given — high not in the supported list, so dedup must not trigger
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "medium-model", entityHasAccess: true, supportedReasoningEffort: [.low, .medium])
        ]
        mockPreferences.selectedModelId = "medium-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — picker shows medium as the Extended Reasoning option
        XCTAssertEqual(controller.pickerReasoningEfforts, [.low, .medium])
    }

    func testWhenStoredEffortIsMediumAndModelAlsoAdvertisesHigh_ThenMediumIsStillSubmitted() async {
        // Given — user previously picked `.medium`; model now advertises both medium and high.
        // The picker no longer surfaces `.medium` (high preferred), but the user's actual choice
        // must continue to flow through to the backend unchanged.
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "dual-model", entityHasAccess: true, supportedReasoningEffort: [.low, .medium, .high])
        ]
        mockPreferences.selectedModelId = "dual-model"
        mockPreferences.selectedReasoningEffort = "medium"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — `medium` is preserved and submitted (not silently reset by the picker dedup)
        XCTAssertEqual(controller.effectiveReasoningEffort, .medium)
        XCTAssertEqual(mockPreferences.selectedReasoningEffort, "medium")
    }

    func testWhenStoredEffortIsMediumAndPickerDedupsToHigh_ThenDisplayedEffortIsHigh() async {
        // Given — picker dedup hides `.medium` in favor of `.high`, but the user's stored choice
        // is still `.medium`. The chip should render the bucket-equivalent picker effort so its
        // label/icon stay consistent with what's actually submitted.
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "dual-model", entityHasAccess: true, supportedReasoningEffort: [.low, .medium, .high])
        ]
        mockPreferences.selectedModelId = "dual-model"
        mockPreferences.selectedReasoningEffort = "medium"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — chip resolves to `.high` (same Extended Reasoning UI as `.medium`), and
        // submission still sends "medium" (preserving the user's actual choice).
        XCTAssertEqual(controller.displayedReasoningEffort, .high)
        XCTAssertEqual(controller.effectiveReasoningEffort, .medium)
    }

    func testWhenStoredEffortIsMinimalAndPickerDedupsToNone_ThenDisplayedEffortIsNone() async {
        // Given — symmetric to the medium/high case for the Fast bucket
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "fast-dual-model", entityHasAccess: true, supportedReasoningEffort: [.none, .minimal, .low])
        ]
        mockPreferences.selectedModelId = "fast-dual-model"
        mockPreferences.selectedReasoningEffort = "minimal"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.displayedReasoningEffort, AIChatReasoningEffort.none)
        XCTAssertEqual(controller.effectiveReasoningEffort, .minimal)
    }

    func testWhenStoredEffortIsInPickerList_ThenDisplayedEffortMatchesStored() async {
        // Given — no dedup applies (model has only `.high`, not `.medium`)
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "high-model", entityHasAccess: true, supportedReasoningEffort: [.low, .high])
        ]
        mockPreferences.selectedModelId = "high-model"
        mockPreferences.selectedReasoningEffort = "high"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.displayedReasoningEffort, .high)
    }

    func testWhenStoredEffortIsNotSupportedByModel_ThenDisplayedEffortIsNil() async {
        // Given — stored effort the current model doesn't list at all
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "limited-model", entityHasAccess: true, supportedReasoningEffort: [.low])
        ]
        mockPreferences.selectedModelId = "limited-model"
        mockPreferences.selectedReasoningEffort = "high"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — chip falls through to nil so the view layer can use its fallback
        XCTAssertNil(controller.displayedReasoningEffort)
    }

    func testWhenStoredEffortIsHigh_ThenHighIsSubmitted() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "high-model", entityHasAccess: true, supportedReasoningEffort: [.low, .high])
        ]
        mockPreferences.selectedModelId = "high-model"
        mockPreferences.selectedReasoningEffort = "high"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — the user's `.high` selection flows through to submission
        XCTAssertEqual(controller.effectiveReasoningEffort, .high)
    }

    func testWhenModelDoesNotSupportReasoningEfforts_ThenSelectedModelReasoningEffortsIsEmpty() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "plain-model", entityHasAccess: true)
        ]
        mockPreferences.selectedModelId = "plain-model"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertTrue(controller.selectedModelReasoningEfforts.isEmpty)
    }

    func testWhenFeatureFlagEnabledAndEffortSupportedByModel_ThenEffectiveReasoningEffortReturnsSelection() async {
        // Given
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "reasoning-model", entityHasAccess: true, supportedReasoningEffort: [.none, .low, .medium])
        ]
        mockPreferences.selectedModelId = "reasoning-model"
        mockPreferences.selectedReasoningEffort = "low"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.effectiveReasoningEffort, .low)
    }

    func testWhenPersistedEffortIsSupportedButGatedAboveTier_ThenEffectiveReasoningEffortIsNil() async {
        // Given — a free user with a persisted `.medium` effort that the model still *supports* but
        // that is gated to plus/pro (e.g. selected while on Plus, then lapsed to free). It survives
        // stale-effort cleanup (still supported), so the submit path must be the one to drop it.
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        setUserTier(nil)
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "gated-effort-model",
                entityHasAccess: true,
                supportedReasoningEffort: [.none, .low, .medium],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["plus", "pro"], entityHasAccess: false)
                ]
            )
        ]
        mockPreferences.selectedModelId = "gated-effort-model"
        mockPreferences.selectedReasoningEffort = "medium"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — the model supports `.medium` (so it isn't cleared as stale) but the free user can't
        // access it, so it must not be attached to the submission.
        XCTAssertTrue(controller.selectedModelReasoningEfforts.contains(.medium), "precondition: model still supports the effort")
        XCTAssertFalse(controller.isReasoningEffortAccessible(.medium), "precondition: effort is gated for this tier")
        XCTAssertNil(controller.effectiveReasoningEffort)
    }

    func testWhenPersistedEffortIsGatedAboveTier_ThenDisplayedReasoningEffortIsNil() async {
        // Given — same downgrade scenario: a free user with a persisted `.medium` the model still
        // supports but the tier can't access. The chip must not present a gated effort as selected;
        // it falls back to the accessible default (mirrors effectiveReasoningEffort).
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        setUserTier(nil)
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "gated-effort-model",
                entityHasAccess: true,
                supportedReasoningEffort: [.none, .low, .medium],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["plus", "pro"], entityHasAccess: false)
                ]
            )
        ]
        mockPreferences.selectedModelId = "gated-effort-model"
        mockPreferences.selectedReasoningEffort = "medium"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertNil(controller.displayedReasoningEffort)
    }

    func testWhenFeatureFlagDisabled_ThenEffectiveReasoningEffortIsNilEvenIfSelected() {
        // Given — user previously selected an effort while flag was on
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = false
        mockPreferences.selectedReasoningEffort = "medium"

        // Then — nothing is sent when the flag is off, even if a value is persisted
        XCTAssertNil(controller.effectiveReasoningEffort)
    }

    func testWhenImageGenerationModeActive_ThenEffectiveReasoningEffortIsNil() async {
        // Given — a valid persisted effort on a model that supports reasoning
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "reasoning-model", entityHasAccess: true, supportedReasoningEffort: [.low])
        ]
        mockPreferences.selectedModelId = "reasoning-model"
        mockPreferences.selectedReasoningEffort = "low"
        controller.onOmnibarActivated()
        await waitForModels()

        // When — image generation mode is turned on
        controller.toggleImageGenerationMode()

        // Then — reasoning is not attached to image-generation submissions
        XCTAssertNil(controller.effectiveReasoningEffort)
    }

    func testWhenPersistedEffortNotSupportedByCurrentModel_ThenEffectiveReasoningEffortIsNil() async {
        // Given — persisted "medium" but current model only lists "low"
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "limited-model", entityHasAccess: true, supportedReasoningEffort: [.low])
        ]
        mockPreferences.selectedModelId = "limited-model"
        mockPreferences.selectedReasoningEffort = "medium"

        // When — stale-clear runs on model load
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — nothing is sent (persisted value was stale)
        XCTAssertNil(controller.effectiveReasoningEffort)
    }

    func testWhenModelsLoaded_ThenStalePersistedReasoningEffortIsCleared() async {
        // Given — persisted effort that doesn't match the new model's supported list
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "limited-model", entityHasAccess: true, supportedReasoningEffort: [.low])
        ]
        mockPreferences.selectedModelId = "limited-model"
        mockPreferences.selectedReasoningEffort = "medium"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — stale preference is wiped from persistence
        XCTAssertNil(mockPreferences.selectedReasoningEffort)
    }

    func testWhenModelsLoadedAndPersistedEffortSupported_ThenSelectionIsPreserved() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "reasoning-model", entityHasAccess: true, supportedReasoningEffort: [.none, .low, .medium])
        ]
        mockPreferences.selectedModelId = "reasoning-model"
        mockPreferences.selectedReasoningEffort = "low"

        // When
        controller.onOmnibarActivated()
        await waitForModels()

        // Then — valid preference is kept
        XCTAssertEqual(mockPreferences.selectedReasoningEffort, "low")
    }

    func testWhenUpdateSelectedModelToIncompatibleOne_ThenStalePersistedReasoningEffortIsCleared() async {
        // Given — two models loaded, user has picked a reasoning effort valid on the first
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "reasoning-model", entityHasAccess: true, supportedReasoningEffort: [.none, .low, .medium]),
            makeRemoteModel(id: "limited-model", entityHasAccess: true, supportedReasoningEffort: [.low])
        ]
        mockPreferences.selectedModelId = "reasoning-model"
        mockPreferences.selectedReasoningEffort = "medium"
        controller.onOmnibarActivated()
        await waitForModels()

        // When — user switches to a model that doesn't support "medium"
        controller.updateSelectedModel("limited-model")

        // Then — controller clears the stale preference; nothing is silently retained
        XCTAssertNil(mockPreferences.selectedReasoningEffort)
    }

    func testWhenUpdateSelectedModelToCompatibleOne_ThenPersistedReasoningEffortIsPreserved() async {
        // Given — two models that both support "low"
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "model-a", entityHasAccess: true, supportedReasoningEffort: [.none, .low, .medium]),
            makeRemoteModel(id: "model-b", entityHasAccess: true, supportedReasoningEffort: [.low, .medium])
        ]
        mockPreferences.selectedModelId = "model-a"
        mockPreferences.selectedReasoningEffort = "low"
        controller.onOmnibarActivated()
        await waitForModels()

        // When — switching to another model that still supports "low"
        controller.updateSelectedModel("model-b")

        // Then — the preference is kept
        XCTAssertEqual(mockPreferences.selectedReasoningEffort, "low")
    }

    // MARK: - Subscription Gating Tests

    func testWhenModelHasNoReasoningEffortAccess_ThenEffortIsAccessible() async {
        // Given — graceful degradation: a model predating `reasoningEffortAccess` gates nothing
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "legacy-model", entityHasAccess: true, supportedReasoningEffort: [.none, .low, .medium])
        ]
        mockPreferences.selectedModelId = "legacy-model"
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertTrue(controller.isReasoningEffortAccessible(.medium))
        XCTAssertNil(controller.requiredTier(for: .medium))
    }

    func testWhenEffortIsGatedForFreeUser_ThenIsReasoningEffortAccessibleReturnsFalse() async {
        // Given — free user, `.medium` requires plus/pro
        setUserTier(nil)
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "gated-model",
                entityHasAccess: true,
                supportedReasoningEffort: [.none, .low, .medium],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .low, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["plus", "pro"], entityHasAccess: false)
                ]
            )
        ]
        mockPreferences.selectedModelId = "gated-model"
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertFalse(controller.isReasoningEffortAccessible(.medium))
        XCTAssertTrue(controller.isReasoningEffortAccessible(.low))
    }

    func testWhenEffortIsGated_ThenRequiredTierMatchesLowestAccessTier() async {
        // Given — `.medium` requires plus or pro; lowest is plus
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "gated-model",
                entityHasAccess: true,
                supportedReasoningEffort: [.none, .medium],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["plus", "pro"], entityHasAccess: false)
                ]
            )
        ]
        mockPreferences.selectedModelId = "gated-model"
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.requiredTier(for: .medium), .plus)
    }

    func testWhenEffortIsGatedToProOnly_ThenRequiredTierIsPro() async {
        // Given — `.medium` requires pro only
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "pro-gated-model",
                entityHasAccess: true,
                supportedReasoningEffort: [.none, .medium],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["pro"], entityHasAccess: false)
                ]
            )
        ]
        mockPreferences.selectedModelId = "pro-gated-model"
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertEqual(controller.requiredTier(for: .medium), .pro)
    }

    func testWhenHandleReasoningEffortSelectionForAccessibleEffort_ThenEffortIsSelectedAndPersisted() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "open-model", entityHasAccess: true, supportedReasoningEffort: [.none, .low])
        ]
        mockPreferences.selectedModelId = "open-model"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        let outcome = controller.handleReasoningEffortSelection(.low)

        // Then
        XCTAssertEqual(outcome, .selected(.low))
        XCTAssertEqual(mockPreferences.selectedReasoningEffort, "low")
        XCTAssertFalse(mockSubscriptionUpsellPresenter.routeGatedSelectionCalled,
                        "Selecting an accessible effort must not touch the upsell presenter")
    }

    func testWhenHandleReasoningEffortSelectionForGatedEffort_ThenOutcomeIsGatedAndSelectionUnchanged() async {
        // Given — `.medium` is gated; nothing persisted yet
        mockModelsService.modelsToReturn = [
            makeRemoteModel(
                id: "gated-model",
                entityHasAccess: true,
                supportedReasoningEffort: [.none, .medium],
                reasoningEffortAccess: [
                    AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                    AIChatReasoningEffortAccess(effort: .medium, accessTier: ["pro"], entityHasAccess: false)
                ]
            )
        ]
        mockPreferences.selectedModelId = "gated-model"
        controller.onOmnibarActivated()
        await waitForModels()

        // When
        let outcome = controller.handleReasoningEffortSelection(.medium)

        // Then — outcome reports the gate; the controller itself does not navigate (that's the
        // caller's job, after showing a confirmation dialog) or change the persisted selection.
        XCTAssertEqual(outcome, .gated(requiredTier: .pro))
        XCTAssertNil(mockPreferences.selectedReasoningEffort)
        XCTAssertFalse(mockSubscriptionUpsellPresenter.routeGatedSelectionCalled,
                        "handleReasoningEffortSelection must not navigate directly — the reasoning-picker flow shows a confirmation dialog first")
    }

    func testWhenPresentSubscriptionUpsellCalled_ThenPresenterRoutesWithCurrentUserTierAndOrigin() {
        // Given — a plus user (as if resolved from a prior fetch)
        setUserTier(.plus)

        // When
        controller.presentSubscriptionUpsell(requiredTier: .pro, origin: .addressBarReasoningDropdown)

        // Then
        XCTAssertTrue(mockSubscriptionUpsellPresenter.routeGatedSelectionCalled)
        XCTAssertEqual(mockSubscriptionUpsellPresenter.lastRequiredTier, .pro)
        XCTAssertEqual(mockSubscriptionUpsellPresenter.lastOrigin, .addressBarReasoningDropdown)
    }

    func testWhenRequiredTierForGatedModel_ThenReturnsModelsLowestPublicAccessTier() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "gated-model", entityHasAccess: false, accessTier: ["pro"])
        ]
        controller.onOmnibarActivated()
        await waitForModels()
        let gatedModel = controller.models.first { $0.id == "gated-model" }!

        // When
        let requiredTier = controller.requiredTier(for: gatedModel)

        // Then — the controller only reports the gate; the caller (view controller) shows a
        // confirmation dialog before calling presentSubscriptionUpsell, same as a gated reasoning effort.
        XCTAssertEqual(requiredTier, .pro)
        XCTAssertFalse(mockSubscriptionUpsellPresenter.routeGatedSelectionCalled)
    }

    func testWhenRequiredTierForAccessibleModel_ThenReturnsNil() async {
        // Given
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "open-model", entityHasAccess: true)
        ]
        controller.onOmnibarActivated()
        await waitForModels()
        let accessibleModel = controller.models.first { $0.id == "open-model" }!

        // When
        let requiredTier = controller.requiredTier(for: accessibleModel)

        // Then
        XCTAssertNil(requiredTier, "An already-accessible model must never report a required tier")
    }

    // MARK: - Free-Trial Eligibility Tests

    func testWhenFreeUserIsTrialEligible_ThenShouldOfferFreeTrialIsTrue() async {
        // Given — a free user whose device is still eligible for an introductory trial
        setUserTier(nil)
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "m", entityHasAccess: true)]
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertTrue(controller.shouldOfferFreeTrial)
    }

    func testWhenFreeUserIsTrialIneligible_ThenShouldOfferFreeTrialIsFalse() async {
        // Given — a free user who has already used their trial
        setUserTier(nil)
        mockSubscriptionManager.isEligibleForFreeTrialResult = false
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "m", entityHasAccess: true)]
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertFalse(controller.shouldOfferFreeTrial)
    }

    func testWhenUserIsPlus_ThenShouldOfferFreeTrialIsFalseRegardlessOfEligibility() async {
        // Given — a Plus subscriber; trial eligibility must not matter, they upgrade, not trial
        setUserTier(.plus)
        mockSubscriptionManager.isEligibleForFreeTrialResult = true
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "m", entityHasAccess: true)]
        controller.onOmnibarActivated()
        await waitForModels()

        // Then
        XCTAssertFalse(controller.shouldOfferFreeTrial, "An existing subscriber always sees Upgrade, never Try for Free")
    }

    // MARK: - Subscription Activation Tests

    func testWhenPresentSubscriptionActivationFlow_ThenPresenterActivationIsCalled() {
        // When
        controller.presentSubscriptionActivationFlow()

        // Then — routed through the injected presenter, not the app-delegate singleton
        XCTAssertTrue(mockSubscriptionUpsellPresenter.presentSubscriptionActivationCalled)
    }

    // MARK: - Model Picker Content (modelPickerItems)

    func testModelPickerItems_freeUserUpsellOn_accessibleThenTryFreeGatedSection() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free"]),
            makeRemoteModel(id: "free-b", accessTier: ["free"]),
            makeRemoteModel(id: "gated-plus", accessTier: ["plus", "pro"]),
            makeRemoteModel(id: "gated-pro", accessTier: ["pro"]),
        ], tier: nil, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil)

        let accessible = accessibleRows(items)
        XCTAssertEqual(accessible.map(\.id), ["free-a", "free-b"])

        XCTAssertEqual(sectionHeaderTitle(in: items), UserText.aiChatModelPickerTryFreeSectionHeader,
                       "A trial-eligible user is offered the free trial")

        let gated = gatedRows(items)
        XCTAssertEqual(gated.map(\.id), ["gated-plus", "gated-pro"])
        XCTAssertTrue(gated.allSatisfy(\.routesToUpsell), "With the upsell on, a gated row opens the purchase dialog")
    }

    /// The usage card's "Switch to a Free Model" chevron. That message means the advanced allowance
    /// is spent, so the menu behind it must not list the models it was spent on.
    func testModelPickerItems_freeModelsOnly_listsOnlyModelsTheFreeTierGets() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        // A free-tier model lists every tier in the live payload — "free" marks what it costs, not
        // who may select it, and a paid user must still be able to switch onto one.
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free", "plus", "pro"]),
            makeRemoteModel(id: "basic", accessTier: ["free", "plus"]),
            makeRemoteModel(id: "plus-only", accessTier: ["plus"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ], tier: .plus, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil, freeModelsOnly: true)

        XCTAssertEqual(accessibleRows(items).map(\.id), ["free-a", "basic"])
        XCTAssertTrue(gatedRows(items).isEmpty, "A paid model is exactly what this menu exists to avoid")
    }

    /// A paid model the user *can* select is still the wrong offer here — their allowance for it is gone.
    func testModelPickerItems_freeModelsOnly_dropsPaidModelsTheUserHasAccessTo() async {
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free", "plus", "pro"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ], tier: .pro, trialEligible: false)

        let items = controller.modelPickerItems(selectedModelId: nil, freeModelsOnly: true)

        XCTAssertEqual(accessibleRows(items).map(\.id), ["free-a"])
        XCTAssertEqual(separatorCount(items), 0, "Nothing to divide off — there is no second section")
    }

    /// A row the user's plan can't pick has nothing to offer in a menu about switching model.
    func testModelPickerItems_hidesGatedModels_dropsTheGatedSection() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free", "plus", "pro"]),
            makeRemoteModel(id: "plus-only", accessTier: ["plus"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ], tier: nil, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil, hidesGatedModels: true)

        XCTAssertEqual(accessibleRows(items).map(\.id), ["free-a"])
        XCTAssertTrue(gatedRows(items).isEmpty)
        XCTAssertEqual(separatorCount(items), 0, "Nothing to divide off — there is no second section")
    }

    /// The toolbar's own picker is unchanged: it still offers everything, gated section included.
    func testModelPickerItems_withoutTheFreeOnlyFlag_stillOffersPaidModels() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free", "plus", "pro"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ], tier: nil, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil)

        XCTAssertEqual(gatedRows(items).map(\.id), ["pro-only"])
    }

    /// The gated section is exactly `[separator, header, gated…]`, in that order, at the end.
    func testModelPickerItems_gatedSectionOrdering() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free"]),
            makeRemoteModel(id: "gated-pro", accessTier: ["pro"]),
        ], tier: nil, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil)

        let separatorIndex = firstIndex(in: items) { if case .separator = $0 { return true }; return false }
        let headerIndex = firstIndex(in: items) { if case .sectionHeader = $0 { return true }; return false }
        let gatedIndex = firstIndex(in: items) { if case .gatedModel = $0 { return true }; return false }

        XCTAssertEqual(separatorCount(items), 1, "Only the gated section is divided off")
        XCTAssertEqual(separatorIndex, 1, "The single accessible row comes first")
        XCTAssertEqual(headerIndex, 2)
        XCTAssertEqual(gatedIndex, 3)
    }

    func testModelPickerItems_plusUser_accessibleModelsFirstAndProSectionIsOffered() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "basic", accessTier: ["free", "plus"]),
            makeRemoteModel(id: "plus-only", accessTier: ["plus"]),
            makeRemoteModel(id: "pro-only", accessTier: ["pro"]),
        ], tier: .plus, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil)

        let accessible = accessibleRows(items)
        XCTAssertEqual(accessible.map(\.id), ["basic", "plus-only"])

        XCTAssertEqual(sectionHeaderTitle(in: items), UserText.aiChatModelPickerAvailableWithProSectionHeader,
                       "A subscriber is never offered the trial, only the upgrade")

        XCTAssertEqual(gatedRows(items).map(\.id), ["pro-only"])
    }

    func testModelPickerItems_freeUserTrialIneligible_usesAvailableWithPaidPlansHeader() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "gated-plus", accessTier: ["plus"]),
        ], tier: nil, trialEligible: false)

        let items = controller.modelPickerItems(selectedModelId: nil)

        XCTAssertEqual(sectionHeaderTitle(in: items), UserText.aiChatModelPickerAvailableWithPaidPlansSectionHeader,
                       "A non-subscriber past their trial is pointed at the paid plans, not at Pro specifically")
    }

    func testModelPickerItems_upsellOff_gatedRowsShownWithoutHeaderAndNoImpression() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = false
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free"]),
            makeRemoteModel(id: "gated-pro", accessTier: ["pro"]),
        ], tier: nil)

        let items = controller.modelPickerItems(selectedModelId: nil)

        XCTAssertTrue(hasSeparator(items), "Separator still divides accessible from gated when the flag is off")
        XCTAssertNil(sectionHeaderTitle(in: items), "No upsell header when the flag is off")
        XCTAssertEqual(gatedRows(items).map(\.id), ["gated-pro"], "Gated rows still render, so the tier is visible")
        XCTAssertEqual(gatedRows(items).first?.routesToUpsell, false,
                       "With the upsell off there is nothing to route to — the row must not open the purchase dialog")
    }

    /// Where the storefront sells nothing, the purchase page would only fail.
    func testModelPickerItems_freeUserWithoutAppStoreProducts_hidesGatedModels() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        mockSubscriptionManager.hasAppStoreProductsAvailable = false
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free"]),
            makeRemoteModel(id: "gated-pro", accessTier: ["pro"]),
        ], tier: nil, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil)

        XCTAssertEqual(accessibleRows(items).map(\.id), ["free-a"])
        XCTAssertTrue(gatedRows(items).isEmpty)
        XCTAssertEqual(separatorCount(items), 0)
    }

    func testReasoningPickerItems_freeUserWithoutAppStoreProducts_hidesGatedEfforts() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        mockSubscriptionManager.hasAppStoreProductsAvailable = false
        mockPreferences.selectedModelId = "reasoning-model"
        await loadModels([gatedEffortModel()], tier: nil, trialEligible: true)

        let items = controller.reasoningPickerItems()

        XCTAssertFalse(items.isEmpty)
        XCTAssertFalse(items.contains(where: \.isGated))
    }

    /// A subscriber may have bought on Stripe, so an empty storefront doesn't stop the upgrade.
    func testModelPickerItems_plusUserWithoutAppStoreProducts_stillRoutesToUpgrade() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        mockSubscriptionManager.hasAppStoreProductsAvailable = false
        await loadModels([
            makeRemoteModel(id: "plus-a", accessTier: ["plus", "pro"]),
            makeRemoteModel(id: "gated-pro", accessTier: ["pro"]),
        ], tier: .plus)

        let items = controller.modelPickerItems(selectedModelId: nil)

        XCTAssertEqual(gatedRows(items).first?.routesToUpsell, true)
    }

    func testModelPickerItems_noGatedModels_noSeparatorHeaderOrImpression() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free"]),
            makeRemoteModel(id: "free-b", accessTier: ["free"]),
        ], tier: nil, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil)

        XCTAssertEqual(accessibleRows(items).map(\.id), ["free-a", "free-b"])
        XCTAssertFalse(hasSeparator(items))
        XCTAssertNil(sectionHeaderTitle(in: items))
        XCTAssertTrue(gatedRows(items).isEmpty)
    }

    // MARK: - Model Picker Recommendations (backend labels)

    func testModelPickerItems_labelledModelsComeFirstWithNoDividerBetweenThem() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "plain-a", accessTier: ["free"]),
            makeRemoteModel(id: "recommended", accessTier: ["free"], label: .everydayUse),
            makeRemoteModel(id: "plain-b", accessTier: ["free"]),
        ], tier: nil)

        let items = controller.modelPickerItems(selectedModelId: nil)

        XCTAssertEqual(accessibleRows(items).map(\.id), ["recommended", "plain-a", "plain-b"],
                       "Labelled models lead; the rest keep API order")
        XCTAssertEqual(separatorCount(items), 0, "Recommended and plain models are one uninterrupted list")
    }

    func testModelPickerItems_labelMapsToSubtitleCopy() async {
        await loadModels([
            makeRemoteModel(id: "everyday", accessTier: ["free"], label: .everydayUse),
            makeRemoteModel(id: "hits-limits", accessTier: ["free"], label: .usesLimitsFaster),
            makeRemoteModel(id: "plain", accessTier: ["free"]),
        ], tier: nil)

        let rows = accessibleRows(controller.modelPickerItems(selectedModelId: nil))

        XCTAssertEqual(rows.first { $0.id == "everyday" }?.subtitle, UserText.aiChatModelPickerLabelEverydayUse)
        XCTAssertEqual(rows.first { $0.id == "hits-limits" }?.subtitle, UserText.aiChatModelPickerLabelUsesLimitsFaster)
        XCTAssertNil(rows.first { $0.id == "plain" }?.subtitle, "An unlabelled model has no subtitle")
    }

    /// A label this build doesn't know still marks the model as recommended (it sorts first), but
    /// there's no copy to show for it — the row must not claim a subtitle it can't render.
    func testModelPickerItems_unknownLabelSortsFirstWithoutSubtitle() async {
        await loadModels([
            makeRemoteModel(id: "plain", accessTier: ["free"]),
            makeRemoteModel(id: "future", accessTier: ["free"], label: .unknown("FUTURE_LABEL")),
        ], tier: nil)

        let rows = accessibleRows(controller.modelPickerItems(selectedModelId: nil))

        XCTAssertEqual(rows.map(\.id), ["future", "plain"])
        XCTAssertNil(rows[0].subtitle)
    }

    func testModelPickerItems_labelledButGatedModelStaysInTheGatedSection() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free"]),
            makeRemoteModel(id: "gated-labelled", accessTier: ["pro"], label: .everydayUse),
        ], tier: nil, trialEligible: true)

        let items = controller.modelPickerItems(selectedModelId: nil)

        XCTAssertEqual(accessibleRows(items).map(\.id), ["free-a"],
                       "A labelled model the user can't access stays in the gated section")
        XCTAssertEqual(gatedRows(items).map(\.id), ["gated-labelled"])
    }

    func testModelPickerItems_marksSelectedAccessibleRow() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        await loadModels([
            makeRemoteModel(id: "free-a", accessTier: ["free"]),
            makeRemoteModel(id: "free-b", accessTier: ["free"]),
        ], tier: nil)

        let rows = accessibleRows(controller.modelPickerItems(selectedModelId: "free-b"))

        XCTAssertEqual(rows.first { $0.id == "free-a" }?.isSelected, false)
        XCTAssertEqual(rows.first { $0.id == "free-b" }?.isSelected, true)
    }

    // MARK: - Reasoning Picker Item Tests

    /// A model whose `.medium` effort is gated to plus/pro, with `.none`/`.low` open to everyone.
    private func gatedEffortModel() -> AIChatRemoteModel {
        makeRemoteModel(
            id: "reasoning-model",
            entityHasAccess: true,
            supportedReasoningEffort: [.none, .low, .medium],
            reasoningEffortAccess: [
                AIChatReasoningEffortAccess(effort: .none, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                AIChatReasoningEffortAccess(effort: .low, accessTier: ["free", "plus", "pro"], entityHasAccess: true),
                AIChatReasoningEffortAccess(effort: .medium, accessTier: ["plus", "pro"], entityHasAccess: false)
            ]
        )
    }

    func testReasoningPickerItems_freeUserTrialEligible_gatedEffortHeadsTheTrialSection() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        mockPreferences.selectedModelId = "reasoning-model"
        await loadModels([gatedEffortModel()], tier: nil, trialEligible: true)

        let items = controller.reasoningPickerItems()
        let gated = items.first { $0.effort == .medium }
        let open = items.first { $0.effort == .low }

        XCTAssertEqual(gated?.isGated, true)
        XCTAssertEqual(gated?.gatedSectionTitle, UserText.aiChatModelPickerTryFreeSectionHeader)
        XCTAssertEqual(gated?.isSelected, false)
        XCTAssertEqual(gated?.routesToUpsell, true)
        XCTAssertEqual(open?.isGated, false)
        XCTAssertNil(open?.gatedSectionTitle, "An effort the user can already use heads no section")
        XCTAssertEqual(open?.routesToUpsell, false, "An accessible effort is a plain selection, not an upsell")
    }

    /// Trial spent: a non-subscriber's gated efforts read as subscriber-only, not Pro-only — Plus
    /// unlocks them too, so keying the heading off the effort's own tier was wrong.
    func testReasoningPickerItems_freeUserTrialIneligible_headingNamesThePaidPlans() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        mockPreferences.selectedModelId = "reasoning-model"
        await loadModels([gatedEffortModel()], tier: nil, trialEligible: false)

        let gated = controller.reasoningPickerItems().first { $0.effort == .medium }

        XCTAssertEqual(gated?.gatedSectionTitle, UserText.aiChatModelPickerAvailableWithPaidPlansSectionHeader)
    }

    func testReasoningPickerItems_upsellOff_gatedEffortHasNoHeadingAndNoUpsell() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        // Upsell flag left off.
        mockPreferences.selectedModelId = "reasoning-model"
        await loadModels([gatedEffortModel()], tier: nil, trialEligible: true)

        let gated = controller.reasoningPickerItems().first { $0.effort == .medium }

        XCTAssertEqual(gated?.isGated, true)
        XCTAssertNil(gated?.gatedSectionTitle, "No heading to show when there's no upsell behind it")
        XCTAssertEqual(gated?.routesToUpsell, false,
                       "With the upsell off the effort stays visible but must not open the purchase dialog")
    }

    func testReasoningPickerItems_marksCurrentAccessibleEffortSelected() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        mockPreferences.selectedModelId = "reasoning-model"
        mockPreferences.selectedReasoningEffort = "low"
        await loadModels([gatedEffortModel()], tier: nil, trialEligible: true)

        let items = controller.reasoningPickerItems()

        XCTAssertEqual(items.first { $0.effort == .low }?.isSelected, true)
        XCTAssertEqual(items.first { $0.effort == .medium }?.isSelected, false, "A gated effort is never marked selected")
    }

    // MARK: - Helpers

    /// Creates a remote model for testing. Access is resolved locally from `accessTier`
    /// (not `entityHasAccess`), so `accessTier` must include `"free"` for the model to be
    /// accessible to the default free-tier test user.
    ///
    /// `supportedFileTypes` defaults to `nil` (no file upload support). Tests that exercise
    /// the PDF/file-attachment submission path must pass a non-empty array — the controller's
    /// `selectedModelSupportsFileUpload` gate is `!supportedFileTypes.isEmpty`, and the
    /// submit body silently drops the file payload when that returns `false`.
    private func makeRemoteModel(
        id: String,
        modelShortName: String? = nil,
        provider: String = "openai",
        supportsImageUpload: Bool = false,
        supportedFileTypes: [String]? = nil,
        entityHasAccess: Bool = true,
        supportedTools: [String] = [],
        supportedReasoningEffort: [AIChatReasoningEffort] = [],
        accessTier: [String]? = nil,
        reasoningEffortAccess: [AIChatReasoningEffortAccess]? = nil,
        label: AIChatModelLabel? = nil
    ) -> AIChatRemoteModel {
        AIChatRemoteModel(
            id: id,
            name: id,
            modelShortName: modelShortName,
            provider: provider,
            entityHasAccess: entityHasAccess,
            supportsImageUpload: supportsImageUpload,
            supportedFileTypes: supportedFileTypes,
            supportedTools: supportedTools,
            accessTier: accessTier ?? (entityHasAccess ? ["free"] : ["plus", "pro"]),
            supportedReasoningEffort: supportedReasoningEffort,
            reasoningEffortAccess: reasoningEffortAccess,
            label: label
        )
    }

    /// Configures the mock subscription manager to resolve to `tier` (`nil` maps to a free/no-tier
    /// active subscription). `AIChatOmnibarController.resolveUserTier()` reads this via
    /// `subscriptionManager.getSubscription(forceRefresh:)`.
    private func setUserTier(_ tier: TierName?) {
        let subscription = DuckDuckGoSubscription(
            productId: "test",
            name: "test",
            billingPeriod: .yearly,
            startedAt: Date(),
            expiresOrRenewsAt: Date().addingTimeInterval(86400 * 30),
            platform: .apple,
            status: .autoRenewable,
            activeOffers: [],
            tier: tier,
            availableChanges: nil,
            pendingPlans: nil,
            planCountry: nil
        )
        mockSubscriptionManager.resultSubscription = .success(subscription)
    }

    private func waitForModels() async {
        // Allow the async Task inside onOmnibarActivated to complete
        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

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

    private func makeFileAttachment(fileName: String = "spec.pdf") -> AIChatFileAttachment {
        AIChatFileAttachment(
            data: Data("%PDF-1.4 mock".utf8),
            fileName: fileName,
            mimeType: "application/pdf"
        )
    }

    /// Size is declared, not allocated, so a "30MB file" is free. `pageCount: nil` = unreadable PDF.
    private func makePDFAttachment(byteCount: Int, pageCount: Int?) -> AIChatFileAttachment {
        AIChatFileAttachment(
            data: Data("%PDF-1.4 mock".utf8),
            fileName: "spec.pdf",
            mimeType: "application/pdf",
            fileSizeBytes: byteCount,
            pageCount: pageCount
        )
    }

    /// Same limits on every tier, so a test doesn't have to pin the resolved tier to assert on them.
    private func makeAttachmentLimits(
        maxPerConversation: Int = 5,
        maxFileSizeMB: Int = 5,
        maxTotalFileSizeBytes: Int = 20_000_000,
        maxPagesPerFile: Int = 15,
        maxInputCharsWithAttachments: Int = 10_000
    ) -> AIChatAttachmentLimits {
        let tier = AIChatAttachmentTierLimits(
            files: AIChatAttachmentFileLimits(
                maxPerConversation: maxPerConversation,
                maxFileSizeMB: maxFileSizeMB,
                maxTotalFileSizeBytes: maxTotalFileSizeBytes,
                maxPagesPerFile: maxPagesPerFile
            ),
            images: AIChatAttachmentImageLimits(maxPerTurn: 3, maxPerConversation: 3,
                                                maxInputCharsWithAttachments: maxInputCharsWithAttachments)
        )
        return AIChatAttachmentLimits(free: tier, plus: tier, pro: tier)
    }

    /// Loads a single PDF-capable model plus `limits`, as a real models fetch would.
    private func loadPDFModel(limits: AIChatAttachmentLimits?) async {
        mockModelsService.attachmentLimitsToReturn = limits
        mockPreferences.selectedModelId = "pdf-model"
        await loadModels(
            [makeRemoteModel(id: "pdf-model", supportedFileTypes: ["application/pdf"], entityHasAccess: true)],
            tier: nil
        )
    }

    private func loadVisionModel(limits: AIChatAttachmentLimits) async {
        mockModelsService.attachmentLimitsToReturn = limits
        mockPreferences.selectedModelId = "vision-model"
        await loadModels([makeRemoteModel(id: "vision-model", supportsImageUpload: true)], tier: nil)
    }

    /// Loads `models` and resolves the user's tier + trial eligibility, mirroring a real fetch.
    private func loadModels(_ models: [AIChatRemoteModel], tier: TierName?, trialEligible: Bool = false) async {
        setUserTier(tier)
        mockSubscriptionManager.isEligibleForFreeTrialResult = trialEligible
        mockModelsService.modelsToReturn = models
        controller.onOmnibarActivated()
        await waitForModels()
    }

    // Accessors that flatten `[AIChatModelPickerItem]` for assertions (the enum isn't Equatable).
    private struct PickerRow { let id: String; let subtitle: String?; let isSelected: Bool; var routesToUpsell = false }

    private func accessibleRows(_ items: [AIChatModelPickerItem]) -> [PickerRow] {
        items.compactMap { item -> PickerRow? in
            guard case let .model(model, subtitle, isSelected) = item else { return nil }
            return PickerRow(id: model.id, subtitle: subtitle, isSelected: isSelected)
        }
    }

    private func gatedRows(_ items: [AIChatModelPickerItem]) -> [PickerRow] {
        items.compactMap { item -> PickerRow? in
            guard case let .gatedModel(model, routesToUpsell) = item else { return nil }
            return PickerRow(id: model.id, subtitle: nil, isSelected: false, routesToUpsell: routesToUpsell)
        }
    }

    private func sectionHeaderTitle(in items: [AIChatModelPickerItem]) -> String? {
        for item in items {
            guard case let .sectionHeader(title) = item else { continue }
            return title
        }
        return nil
    }

    private func separatorCount(_ items: [AIChatModelPickerItem]) -> Int {
        items.filter { if case .separator = $0 { return true }; return false }.count
    }

    private func hasSeparator(_ items: [AIChatModelPickerItem]) -> Bool {
        separatorCount(items) > 0
    }

    /// Index of the first item matching `predicate`, for asserting on section ordering.
    private func firstIndex(in items: [AIChatModelPickerItem], where predicate: (AIChatModelPickerItem) -> Bool) -> Int? {
        items.firstIndex(where: predicate)
    }

    // MARK: - Prompt Bar surface

    private func makePromptBarController(draftStore: EphemeralPromptDraftStore) -> AIChatOmnibarController {
        AIChatOmnibarController(
            aiChatTabOpener: mockTabOpener,
            surface: .promptBar,
            draftSource: StaticPromptDraftSource(store: draftStore),
            origin: nil,
            pixelHandler: PromptBarPixelHandler(),
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: searchPreferencesPersistor,
            preferences: mockPreferences,
            modelsService: mockModelsService,
            subscriptionManager: mockSubscriptionManager,
            subscriptionUpsellPresenter: mockSubscriptionUpsellPresenter
        )
    }

    func testWhenSurfaceIsPromptBarThenSuggestionsStayOffEvenWithTheFlagAndSettingOn() {
        featureFlagger.featuresStub[FeatureFlag.aiChatSuggestions.rawValue] = true
        searchPreferencesPersistor.showAutocompleteSuggestions = true
        let promptBarController = makePromptBarController(draftStore: EphemeralPromptDraftStore())

        XCTAssertFalse(promptBarController.isSuggestionsEnabled)
        XCTAssertTrue(controller.isSuggestionsEnabled, "The address bar must be unaffected")
    }

    func testWhenSurfaceIsPromptBarThenTheTabPickerStaysOffEvenWithBothFlagsOn() {
        featureFlagger.featuresStub[FeatureFlag.aiChatPageContext.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarAttachMoreTabs.rawValue] = true
        let promptBarController = makePromptBarController(draftStore: EphemeralPromptDraftStore())

        XCTAssertFalse(promptBarController.isOmnibarTabPickerEnabled)
        XCTAssertTrue(controller.isOmnibarTabPickerEnabled, "The address bar must be unaffected")
    }

    func testWhenSurfaceIsPromptBarThenCustomizeResponsesStaysOffEvenWithTheFlagOn() {
        featureFlagger.featuresStub[FeatureFlag.aiChatCustomizeResponses.rawValue] = true
        let promptBarController = makePromptBarController(draftStore: EphemeralPromptDraftStore())

        XCTAssertFalse(promptBarController.isCustomizeResponsesEnabled)
        XCTAssertTrue(controller.isCustomizeResponsesEnabled, "The address bar must be unaffected")
    }

    func testWhenSurfaceIsPromptBarThenTheSubscriptionUpsellStaysOffEvenWithTheFlagOn() {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarSubscriptionUpsell.rawValue] = true
        let promptBarController = makePromptBarController(draftStore: EphemeralPromptDraftStore())

        XCTAssertFalse(promptBarController.isSubscriptionUpsellEnabled)
        XCTAssertTrue(controller.isSubscriptionUpsellEnabled, "The address bar must be unaffected")
    }

    func testWhenSurfaceIsPromptBarThenThereIsNoOriginTabToAttachOrDiscriminateAgainst() {
        let promptBarController = makePromptBarController(draftStore: EphemeralPromptDraftStore())

        XCTAssertTrue(promptBarController.openTabsForOmnibarPicker().isEmpty)
        XCTAssertNil(promptBarController.currentTabUUID)
    }

    func testWhenSurfaceIsPromptBarThenSubmitIsHandedToTheHostRatherThanOpeningATab() async {
        let promptBarController = makePromptBarController(draftStore: EphemeralPromptDraftStore())
        let delegate = MockAIChatOmnibarControllerDelegate()
        promptBarController.delegate = delegate
        promptBarController.updateText("what is a duck")

        promptBarController.submit()
        await Task.yield()

        XCTAssertTrue(delegate.requestsSubmissionCalled)
        XCTAssertEqual(delegate.lastRequestedQuery, "what is a duck")
        XCTAssertNotNil(delegate.lastRequestedPayload)
        XCTAssertFalse(mockTabOpener.openAIChatTabCalled, "The host owns opening the tab for this surface")
    }

    func testWhenSurfaceIsPromptBarThenTheVoiceButtonIsHandedToTheHost() {
        let promptBarController = makePromptBarController(draftStore: EphemeralPromptDraftStore())
        let delegate = MockAIChatOmnibarControllerDelegate()
        promptBarController.delegate = delegate

        promptBarController.openNewVoiceChat()

        XCTAssertTrue(delegate.requestsVoiceSessionCalled)
        XCTAssertFalse(mockTabOpener.openVoiceSessionCalled, "The host resolves the window first for this surface")
    }

    // MARK: - Screenshots

    func testIsOmnibarScreenshotEnabledFollowsTheFlag() {
        XCTAssertFalse(controller.isOmnibarScreenshotEnabled)

        featureFlagger.enabledFeatureFlags = [.aiChatTabAttachmentLimit, .aiChatOmnibarScreenshot]
        XCTAssertTrue(controller.isOmnibarScreenshotEnabled)
    }

    /// A screenshot that lands after the cap filled up mid-capture is refused, not added past the display cap.
    func testAddImageAttachmentRefusesAtDisplayCap() {
        for _ in 0..<controller.imageAttachmentsDisplayCap {
            XCTAssertTrue(controller.addImageAttachmentToActiveTab(makeAttachment()))
        }

        XCTAssertFalse(controller.addImageAttachmentToActiveTab(makeAttachment()))
        XCTAssertEqual(controller.activeImageAttachments.count, controller.imageAttachmentsDisplayCap)
    }
}

@MainActor
final class AIChatCreateImagePresentationPolicyTests: XCTestCase {

    func testWhenUpdatedCreateImageIsEnabled_ThenItemIsVisibleForUnsupportedModel() {
        let policy = makePolicy(
            isUpdatedCreateImageEnabled: true,
            selectedModelSupportsImageGeneration: false
        )

        XCTAssertTrue(policy.isImageGenerationItemVisible)
    }

    func testWhenUpdatedCreateImageIsDisabled_ThenItemVisibilityFollowsSelectedModelSupport() {
        let unsupportedModelPolicy = makePolicy(
            isUpdatedCreateImageEnabled: false,
            selectedModelSupportsImageGeneration: false
        )
        let supportedModelPolicy = makePolicy(
            isUpdatedCreateImageEnabled: false,
            selectedModelSupportsImageGeneration: true
        )

        XCTAssertFalse(unsupportedModelPolicy.isImageGenerationItemVisible)
        XCTAssertTrue(supportedModelPolicy.isImageGenerationItemVisible)
    }

    func testWhenUpdatedCreateImageModeIsActive_ThenModelPickerIsVisibleAndReadOnly() {
        let policy = makePolicy(
            isUpdatedCreateImageEnabled: true,
            isImageGenerationMode: true
        )

        XCTAssertTrue(policy.shouldShowModelPicker)
        XCTAssertTrue(policy.shouldMakeModelPickerReadOnly)
    }

    func testWhenImageGenerationModeIsInactive_ThenModelPickerIsVisibleAndInteractive() {
        let policy = makePolicy(
            isUpdatedCreateImageEnabled: true,
            isImageGenerationMode: false
        )

        XCTAssertTrue(policy.shouldShowModelPicker)
        XCTAssertFalse(policy.shouldMakeModelPickerReadOnly)
    }

    func testWhenUpdatedCreateImageIsDisabledAndImageGenerationModeIsActive_ThenModelPickerIsHidden() {
        let policy = makePolicy(
            isUpdatedCreateImageEnabled: false,
            isImageGenerationMode: true
        )

        XCTAssertFalse(policy.shouldShowModelPicker)
        XCTAssertFalse(policy.shouldMakeModelPickerReadOnly)
    }

    private func makePolicy(
        isImageGenerationEnabled: Bool = true,
        isUpdatedCreateImageEnabled: Bool,
        selectedModelSupportsImageGeneration: Bool = true,
        isOmnibarToolsEnabled: Bool = true,
        hasModelPickerContent: Bool = true,
        isImageGenerationMode: Bool = false
    ) -> AIChatCreateImagePresentationPolicy {
        AIChatCreateImagePresentationPolicy(
            isImageGenerationEnabled: isImageGenerationEnabled,
            isUpdatedCreateImageEnabled: isUpdatedCreateImageEnabled,
            selectedModelSupportsImageGeneration: selectedModelSupportsImageGeneration,
            isOmnibarToolsEnabled: isOmnibarToolsEnabled,
            hasModelPickerContent: hasModelPickerContent,
            isImageGenerationMode: isImageGenerationMode
        )
    }
}

@MainActor
final class AIChatModelPickerButtonReadOnlyTests: XCTestCase {

    func testWhenButtonIsReadOnly_ThenItCannotReceiveFocusOrMouseInteraction() {
        let button = AIChatModelPickerButton(frame: NSRect(x: 0, y: 0, width: 120, height: 28))

        button.isReadOnly = true

        XCTAssertFalse(button.acceptsFirstResponder)
        XCTAssertFalse(button.canBecomeKeyView)
        XCTAssertNil(button.hitTest(NSPoint(x: 10, y: 10)))
        XCTAssertEqual(button.accessibilityRole(), .staticText)
    }

    func testWhenButtonBecomesReadOnly_ThenMenuIndicatorSpaceIsRemoved() {
        let button = AIChatModelPickerButton()
        button.modelName = "GPT-5.4"
        let interactiveWidth = button.intrinsicContentSize.width

        button.isReadOnly = true

        XCTAssertLessThan(button.intrinsicContentSize.width, interactiveWidth)
    }

    func testWhenButtonReturnsToInteractiveMode_ThenItCanReceiveInteractionAgain() {
        let button = AIChatModelPickerButton(frame: NSRect(x: 0, y: 0, width: 120, height: 28))
        button.isReadOnly = true

        button.isReadOnly = false

        XCTAssertTrue(button.acceptsFirstResponder)
        XCTAssertTrue(button.canBecomeKeyView)
        XCTAssertTrue(button.hitTest(NSPoint(x: 10, y: 10)) === button)
        XCTAssertEqual(button.accessibilityRole(), .popUpButton)
    }
}

// MARK: - Mock Delegate

private class MockAIChatOmnibarControllerDelegate: AIChatOmnibarControllerDelegate {
    var didSubmitCalled = false
    var didRequestNavigationToURLCalled = false
    var lastNavigationURL: URL?
    var didSelectSuggestionCalled = false
    var lastSelectedSuggestion: AIChatSuggestion?
    var requestsSubmissionCalled = false
    var lastRequestedQuery: String?
    var lastRequestedPayload: AIChatNativePrompt?
    var requestsVoiceSessionCalled = false

    func aiChatOmnibarControllerDidSubmit(_ controller: AIChatOmnibarController) {
        didSubmitCalled = true
    }

    func aiChatOmnibarController(_ controller: AIChatOmnibarController,
                                 requestsSubmissionOf query: String,
                                 payload: AIChatNativePrompt) {
        requestsSubmissionCalled = true
        lastRequestedQuery = query
        lastRequestedPayload = payload
    }

    func aiChatOmnibarControllerRequestsVoiceSession(_ controller: AIChatOmnibarController) {
        requestsVoiceSessionCalled = true
    }

    func aiChatOmnibarController(_ controller: AIChatOmnibarController, didRequestNavigationToURL url: URL) {
        didRequestNavigationToURLCalled = true
        lastNavigationURL = url
    }

    func aiChatOmnibarController(_ controller: AIChatOmnibarController, didSelectSuggestion suggestion: AIChatSuggestion) {
        didSelectSuggestionCalled = true
        lastSelectedSuggestion = suggestion
    }
}

// MARK: - Mock Search Preferences Persistor

private class AIChatMockSearchPreferencesPersistor: SearchPreferencesPersistor {
    var showAutocompleteSuggestions: Bool = true
}

private final class CapturingDuckAIPromptPixelHandler: DuckAIPromptPixelFiring {
    private(set) var events: [DuckAIPromptPixelEvent] = []

    func fire(_ event: DuckAIPromptPixelEvent) {
        events.append(event)
    }
}

// MARK: - Mock AI Chat Preferences

private class MockAIChatPreferencesPersisting: AIChatPreferencesPersisting {
    var selectedModelId: String?
    var selectedModelShortName: String?
    var selectedReasoningEffort: String?
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
}

// MARK: - New Chat Default

extension AIChatOmnibarControllerTests {

    private func makeNewChatDefaultController(surface: DuckAIPromptSurface = .addressBar,
                                              usageLimitsStore: DuckAiUsageLimitsStore? = nil,
                                              userDefaultStorage: DuckAiNativeStorageHandler? = nil) -> AIChatOmnibarController {
        featureFlagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.modelsToReturn = [
            makeRemoteModel(id: "luna", supportedReasoningEffort: [.none, .high]),
            makeRemoteModel(id: "terra", supportedReasoningEffort: [.none, .high])
        ]
        mockModelsService.newChatDefaultToReturn = .model(id: "terra", reasoningEffort: AIChatReasoningEffort.none)
        let isPromptBar = surface == .promptBar
        return AIChatOmnibarController(
            aiChatTabOpener: mockTabOpener,
            surface: surface,
            draftSource: isPromptBar
                ? StaticPromptDraftSource(store: EphemeralPromptDraftStore())
                : TabPromptDraftSource(tabCollectionViewModel: tabCollectionViewModel),
            origin: isPromptBar ? nil : WindowPromptOrigin(tabCollectionViewModel: tabCollectionViewModel),
            pixelHandler: pixelHandler,
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: searchPreferencesPersistor,
            preferences: mockPreferences,
            modelsService: mockModelsService,
            subscriptionManager: mockSubscriptionManager,
            subscriptionUpsellPresenter: mockSubscriptionUpsellPresenter,
            usageLimitsStore: usageLimitsStore,
            userDefaultModelStorage: userDefaultStorage
        )
    }

    /// Built the way `MainViewController` and `PromptBarContentFactory` build it, over a storage holding an over-limit snapshot.
    private func makeOverLimitUsageLimitsStore() throws -> DuckAiUsageLimitsStore {
        let storage = DuckAiNativeMemoryStorageHandler()
        try storage.putEntry(key: DuckAiNativeStorageReservedEntryKeys.usageLimits.rawValue, value: """
        {"notice": {"id": "weeklyReachedDegraded", "window": "weekly", "resetsAt": "2030-01-01T00:00:00Z"}, \
        "newChatDefault": {"modelId": "luna"}}
        """)
        return DuckAiUsageLimitsStore(storageHandler: storage, featureFlagger: featureFlagger)
    }

    private func makeUserDefaultStorage(_ modelId: String) throws -> DuckAiNativeStorageHandler {
        let storage = try DuckAiNativeStorageHandler(.memory())
        try storage.putUserDefaultModel(modelId)
        return storage
    }

    private func submittedQuery() -> AIChatNativePrompt.Query? {
        guard case .query(let query)? = AIChatPromptHandler.shared.consumeData()?.tool else { return nil }
        return query
    }

    func testWhenNewChatDefaultIsOnAndNothingPicked_ThenServerDefaultModelAndEffortAreSelected() async {
        let controller = makeNewChatDefaultController()
        mockPreferences.selectedModelId = "luna"
        mockPreferences.selectedReasoningEffort = AIChatReasoningEffort.high.rawValue

        controller.onOmnibarActivated()
        await waitForModels()

        XCTAssertEqual(controller.persistedModelId, "terra")
        XCTAssertEqual(controller.currentModelId, "terra")
        XCTAssertEqual(controller.selectedReasoningEffort, AIChatReasoningEffort.none)
    }

    func testWhenUserDefaultIsSet_ThenNewChatStartsOnItAndFollowsChanges() async throws {
        let storage = try makeUserDefaultStorage("luna")
        let controller = makeNewChatDefaultController(userDefaultStorage: storage)
        controller.onOmnibarActivated()
        await waitForModels()

        XCTAssertEqual(controller.currentModelId, "luna")
        XCTAssertNil(controller.selectedReasoningEffort)

        let changed = expectation(description: "selected model changed")
        controller.onSelectedModelChanged = {
            XCTAssertTrue(Thread.isMainThread)
            changed.fulfill()
        }
        DispatchQueue.global().async {
            try? storage.deleteEntry(key: DuckAiNativeStorageReservedEntryKeys.defaultDuckaiModel.rawValue)
        }

        await fulfillment(of: [changed], timeout: 1)
        XCTAssertEqual(controller.currentModelId, "terra")
    }

    func testWhenUserDefaultSubmitted_ThenPixelReportsUserDefaultSource() async throws {
        let controller = makeNewChatDefaultController(userDefaultStorage: try makeUserDefaultStorage("luna"))
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateText("hello")

        controller.submit()

        XCTAssertEqual(submittedNewChatModelParameters()??["model_source"], "user_default")
    }

    func testWhenUserDefaultIsUnavailable_ThenChatStartsOnServerDefaultAndPixelReportsIt() async throws {
        let controller = makeNewChatDefaultController(userDefaultStorage: try makeUserDefaultStorage("gone-model"))
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateText("hello")

        XCTAssertEqual(controller.currentModelId, "terra")
        controller.submit()

        XCTAssertEqual(submittedNewChatModelParameters()??["model_source"], "user_default_unavailable")
    }

    func testWhenNewChatDefaultIsOnAndModelPicked_ThenPreferencesAreNotWritten() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()

        controller.updateSelectedModel("luna")
        controller.updateSelectedReasoningEffort(.high)

        XCTAssertEqual(controller.persistedModelId, "luna")
        XCTAssertEqual(controller.selectedReasoningEffort, .high)
        XCTAssertNil(mockPreferences.selectedModelId)
        XCTAssertNil(mockPreferences.selectedReasoningEffort)
    }

    func testWhenNewChatDefaultIsOnAndOtherModelPicked_ThenDefaultEffortNoLongerApplies() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()

        controller.updateSelectedModel("luna")

        XCTAssertNil(controller.selectedReasoningEffort)
    }

    func testWhenNewChatDefaultIsOnAndPickMadeOnOneTab_ThenOtherTabStartsOnDefault() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateSelectedModel("luna")

        tabCollectionViewModel.appendNewTab()
        XCTAssertEqual(controller.persistedModelId, "terra")

        tabCollectionViewModel.select(at: .unpinned(0))
        XCTAssertEqual(controller.persistedModelId, "luna")
    }

    func testWhenNewChatDefaultIsOnAndPickedTabIsSelectedAgain_ThenSelectedModelChangeIsReported() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateSelectedModel("luna")
        var changeCount = 0
        controller.onSelectedModelChanged = { changeCount += 1 }

        tabCollectionViewModel.appendNewTab()
        tabCollectionViewModel.select(at: .unpinned(0))

        XCTAssertEqual(changeCount, 2)
    }

    func testWhenNewChatDefaultIsOnAndNothingPicked_ThenSubmitSendsDefaultModelAndEffort() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateText("hello")

        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        let query = submittedQuery()
        XCTAssertEqual(query?.modelId, "terra")
        XCTAssertEqual(query?.reasoningEffort, AIChatReasoningEffort.none)
    }

    func testWhenNewChatDefaultIsOnAndPromptSubmitted_ThenPickResetsToDefault() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateSelectedModel("luna")
        controller.updateText("hello")

        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(submittedQuery()?.modelId, "luna")
        XCTAssertEqual(controller.persistedModelId, "terra")
        XCTAssertEqual(tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.aiChatModelPick, .empty)
    }

    func testWhenNewChatDefaultIsOnAndDraftIsResetWithoutSending_ThenPickIsKept() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateSelectedModel("luna")

        tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.reset()

        XCTAssertEqual(controller.persistedModelId, "luna")
    }

    private func submittedNewChatModelParameters() -> [String: String]?? {
        for event in pixelHandler.events {
            if case .promptSubmitted(let newChatModel) = event { return .some(newChatModel?.parameters) }
        }
        return nil
    }

    func testWhenNewChatDefaultIsOnAndDefaultSubmitted_ThenPixelReportsDefaultSource() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateText("hello")

        controller.submit()

        XCTAssertEqual(submittedNewChatModelParameters(), ["model_source": "default", "model_id": "terra", "reasoning_effort": "none"])
    }

    func testWhenNewChatDefaultIsOnAndOtherModelSubmitted_ThenPixelReportsPickedSource() async {
        let controller = makeNewChatDefaultController()
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateSelectedModel("luna")
        controller.updateSelectedReasoningEffort(.high)
        controller.updateText("hello")

        controller.submit()

        XCTAssertEqual(submittedNewChatModelParameters(), ["model_source": "picked", "model_id": "luna", "reasoning_effort": "high"])
    }

    func testWhenNewChatDefaultIsOnAndModelsHaveNotLoaded_ThenSubmitSendsLocalTierDefaultModelAndEffort() async {
        let controller = makeNewChatDefaultController()
        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateText("hello")

        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        let query = submittedQuery()
        XCTAssertEqual(query?.modelId, "gpt-6-luna")
        XCTAssertEqual(query?.reasoningEffort, AIChatReasoningEffort.none)
        XCTAssertEqual(submittedNewChatModelParameters(), ["model_source": "fallback", "model_id": "gpt-6-luna", "reasoning_effort": "none"])
    }

    func testWhenNewChatDefaultIsOnAndAddressBarIsBuiltWithAUsageLimitsStore_ThenOverLimitDefaultIsSelected() async throws {
        let controller = makeNewChatDefaultController(usageLimitsStore: try makeOverLimitUsageLimitsStore())

        controller.onOmnibarActivated()
        await waitForModels()

        XCTAssertEqual(controller.persistedModelId, "luna")
    }

    func testWhenNewChatDefaultIsOnAndPromptBarIsBuiltWithAUsageLimitsStore_ThenOverLimitDefaultIsSelected() async throws {
        let controller = makeNewChatDefaultController(surface: .promptBar, usageLimitsStore: try makeOverLimitUsageLimitsStore())

        controller.onOmnibarActivated()
        await waitForModels()

        XCTAssertEqual(controller.persistedModelId, "luna")
    }

    func testWhenNewChatDefaultIsOnAndPaidUserModelsFailToLoad_ThenSubmitSendsPaidLocalDefault() async {
        let controller = makeNewChatDefaultController()
        setUserTier(.plus)
        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateText("hello")

        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        let query = submittedQuery()
        XCTAssertEqual(query?.modelId, "gpt-5.6-terra")
        XCTAssertEqual(query?.reasoningEffort, AIChatReasoningEffort.none)
        XCTAssertEqual(submittedNewChatModelParameters(), ["model_source": "fallback", "model_id": "gpt-5.6-terra", "reasoning_effort": "none"])
    }

    func testWhenNewChatDefaultIsOnAndTierIsNotKnownYet_ThenSubmitSendsNoModelOrEffort() async {
        let controller = makeNewChatDefaultController()
        controller.updateText("hello")

        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        let query = submittedQuery()
        XCTAssertNil(query?.modelId)
        XCTAssertNil(query?.reasoningEffort)
        XCTAssertEqual(submittedNewChatModelParameters(), .some(nil))
    }

    func testWhenNewChatDefaultIsOffAndModelsHaveNotLoaded_ThenSubmitSendsNoModelOrEffort() async {
        featureFlagger.featuresStub[FeatureFlag.aiChatOmnibarReasoningEffort.rawValue] = true
        mockModelsService.errorToThrow = NSError(domain: "test", code: -1)
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateText("hello")

        controller.submit()
        try? await Task.sleep(nanoseconds: 100_000_000)

        let query = submittedQuery()
        XCTAssertNil(query?.modelId)
        XCTAssertNil(query?.reasoningEffort)
    }

    func testWhenNewChatDefaultIsOff_ThenPixelHasNoModelParameters() async {
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "luna")]
        controller.onOmnibarActivated()
        await waitForModels()
        controller.updateSelectedModel("luna")
        controller.updateText("hello")

        controller.submit()

        XCTAssertEqual(submittedNewChatModelParameters(), .some(nil))
    }

    func testWhenNewChatDefaultIsOff_ThenPickIsPersistedAndNotKeptOnTab() async {
        mockModelsService.newChatDefaultToReturn = .model(id: "terra", reasoningEffort: AIChatReasoningEffort.none)
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "luna"), makeRemoteModel(id: "terra")]
        controller.onOmnibarActivated()
        await waitForModels()

        XCTAssertNil(controller.currentModelId)
        XCTAssertEqual(controller.persistedModelId, "luna")

        controller.updateSelectedModel("terra")

        XCTAssertEqual(mockPreferences.selectedModelId, "terra")
        XCTAssertEqual(tabCollectionViewModel.selectedTabViewModel?.addressBarSharedTextState.aiChatModelPick, .empty)
    }
}

// MARK: - Default Model Nudge

extension AIChatOmnibarControllerTests {

    private func makeNudgeController(isBurner: Bool = false,
                                     userDefaultStorage: DuckAiNativeStorageHandling? = try! DuckAiNativeStorageHandler(.memory()),
                                     nudgeKeyValueStore: MockKeyValueStore = MockKeyValueStore()) -> AIChatOmnibarController {
        featureFlagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatDefaultModelNudge.rawValue] = true
        mockModelsService.modelsToReturn = [makeRemoteModel(id: "luna"), makeRemoteModel(id: "terra"), makeRemoteModel(id: "sol")]
        mockModelsService.newChatDefaultToReturn = .model(id: "terra", reasoningEffort: nil)
        return AIChatOmnibarController(
            aiChatTabOpener: mockTabOpener,
            surface: .addressBar,
            draftSource: TabPromptDraftSource(tabCollectionViewModel: tabCollectionViewModel),
            origin: WindowPromptOrigin(tabCollectionViewModel: tabCollectionViewModel),
            pixelHandler: pixelHandler,
            featureFlagger: featureFlagger,
            searchPreferencesPersistor: searchPreferencesPersistor,
            isBurner: isBurner,
            preferences: mockPreferences,
            modelsService: mockModelsService,
            subscriptionManager: mockSubscriptionManager,
            subscriptionUpsellPresenter: mockSubscriptionUpsellPresenter,
            userDefaultModelStorage: userDefaultStorage,
            defaultModelNudgeStore: DuckAiDefaultModelNudgeStore(keyValueStore: nudgeKeyValueStore)
        )
    }

    private func openInput(_ controller: AIChatOmnibarController) async {
        controller.onOmnibarActivated()
        await waitForModels()
    }

    /// Sends a prompt on `modelId` and closes the input, as the window does once a prompt is submitted.
    private func sendChat(on modelId: String, from controller: AIChatOmnibarController) async {
        controller.updateSelectedModel(modelId)
        controller.updateText("hello")
        controller.submit()
        await waitForModels()
        controller.cleanup()
    }

    /// The card puts the nudge on screen whenever it should show.
    private func showNudgeIfDue(_ controller: AIChatOmnibarController) -> Bool {
        let shouldShow = controller.defaultModelNudge.shouldShow
        controller.defaultModelNudge.displayChanged(isDisplayed: shouldShow)
        return shouldShow
    }

    func testTheNudgeWeighsTheSelectedModelAgainstTheNewChatDefault() async {
        let controller = makeNudgeController()
        await openInput(controller)

        XCTAssertEqual(controller.defaultModelNudgeBaseline, .newChatDefault(modelId: "terra"))
    }

    func testWhenTheUserSetTheirOwnDefaultThenTheNudgeStaysAway() async throws {
        let controller = makeNudgeController(userDefaultStorage: try makeUserDefaultStorage("luna"))
        await openInput(controller)

        XCTAssertEqual(controller.defaultModelNudgeBaseline, .userDefault)
    }

    func testWithoutNativeStorageThenTheNudgeStaysAwayAsTheUsersDefaultCannotBeRead() async {
        let controller = makeNudgeController(userDefaultStorage: nil)
        await openInput(controller)

        XCTAssertEqual(controller.defaultModelNudgeBaseline, .userDefault)
    }

    func testWhenAChatWasSentOnAModelOtherThanTheDefaultThenPickingItForTheNextChatShowsTheNudge() async {
        let controller = makeNudgeController()
        await openInput(controller)
        await sendChat(on: "sol", from: controller)

        await openInput(controller)
        XCTAssertFalse(controller.defaultModelNudge.shouldShow, "The next chat starts on the default")
        controller.updateSelectedModel("sol")

        XCTAssertTrue(showNudgeIfDue(controller))
    }

    func testWhenTheInputIsHiddenWithTheNudgeUpThenItIsGoneOnReopen() async {
        let controller = makeNudgeController()
        await openInput(controller)
        await sendChat(on: "sol", from: controller)
        await openInput(controller)
        controller.updateSelectedModel("sol")
        XCTAssertTrue(showNudgeIfDue(controller))

        // Esc and a click into the page.
        controller.inputHidden()
        await openInput(controller)

        XCTAssertFalse(controller.defaultModelNudge.shouldShow)
    }

    func testWhenTheUserMovesToAnotherTabWithTheNudgeUpThenItDoesNotFollow() async {
        let controller = makeNudgeController()
        await openInput(controller)
        await sendChat(on: "sol", from: controller)
        await openInput(controller)
        controller.updateSelectedModel("sol")
        XCTAssertTrue(showNudgeIfDue(controller))

        tabCollectionViewModel.appendNewTab()
        controller.updateSelectedModel("sol")

        XCTAssertFalse(controller.defaultModelNudge.shouldShow)
    }

    func testWhenTheNudgeIsSentWithItsChatThenThatChatDoesNotCount() async {
        let nudgeStore = MockKeyValueStore()
        let controller = makeNudgeController(nudgeKeyValueStore: nudgeStore)
        await openInput(controller)
        await sendChat(on: "sol", from: controller)
        await openInput(controller)
        controller.updateSelectedModel("sol")
        XCTAssertTrue(showNudgeIfDue(controller))

        await sendChat(on: "sol", from: controller)

        XCTAssertEqual(DuckAiDefaultModelNudgeStore(keyValueStore: nudgeStore).state.streakChats, 0)
    }

    func testInAFireWindowThenChatsAreNotCounted() async {
        let nudgeStore = MockKeyValueStore()
        let controller = makeNudgeController(isBurner: true, nudgeKeyValueStore: nudgeStore)
        await openInput(controller)

        await sendChat(on: "sol", from: controller)

        XCTAssertEqual(DuckAiDefaultModelNudgeStore(keyValueStore: nudgeStore).state.streakChats, 0)
    }
}

// MARK: - Mock Models Service

@MainActor
private class MockAIChatModelsProviding: AIChatModelsProviding {
    var modelsToReturn: [AIChatRemoteModel] = []
    var attachmentLimitsToReturn: AIChatAttachmentLimits?
    var newChatDefaultToReturn: AIChatNewChatDefault = .unavailable
    var errorToThrow: Error?

    func fetchModels() async throws -> AIChatModelsResponse {
        if let error = errorToThrow {
            throw error
        }
        return AIChatModelsResponse(models: modelsToReturn,
                                    attachmentLimits: attachmentLimitsToReturn,
                                    newChatDefault: newChatDefaultToReturn)
    }
}

// MARK: - Mock Subscription Upsell Presenter

@MainActor
private class MockAIChatOmnibarSubscriptionUpselling: AIChatOmnibarSubscriptionUpselling {
    var routeGatedSelectionCalled = false
    var lastRequiredTier: AIChatModelPublicAccessTier?
    var lastUserTier: AIChatUserTier?
    var lastOrigin: SubscriptionFunnelOrigin?
    var returnValue = true
    var presentSubscriptionActivationCalled = false

    func routeGatedSelection(requiredTier: AIChatModelPublicAccessTier, userTier: AIChatUserTier, origin: SubscriptionFunnelOrigin) -> Bool {
        routeGatedSelectionCalled = true
        lastRequiredTier = requiredTier
        lastUserTier = userTier
        lastOrigin = origin
        return returnValue
    }

    func presentSubscriptionActivation() {
        presentSubscriptionActivationCalled = true
    }
}

private final class RecordingInputOutcomePixelFiring: DuckAiInputOutcomePixelFiring {
    private(set) var events: [DuckAiInputOutcomeEvent] = []

    func fire(_ event: DuckAiInputOutcomeEvent) {
        events.append(event)
    }
}

extension DuckAiNativeStorageHandling {

    /// Writes the "Default AI Model" setting the way web does, as a JSON-encoded model id.
    func putUserDefaultModel(_ modelId: String) throws {
        try putEntry(key: DuckAiNativeStorageReservedEntryKeys.defaultDuckaiModel.rawValue, value: "\"\(modelId)\"")
    }
}
