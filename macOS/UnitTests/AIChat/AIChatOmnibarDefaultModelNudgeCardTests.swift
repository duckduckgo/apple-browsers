//
//  AIChatOmnibarDefaultModelNudgeCardTests.swift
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
import FeatureFlags_macOS
@_spi(Testing) import Persistence
import PrivacyConfig
import PrivacyConfigTestsUtils
import SubscriptionTestingUtilities
import XCTest
@testable import DuckDuckGo_Privacy_Browser
@testable import Subscription

/// The nudge in the card under the Duck.ai omnibar: the last message in line, closable, and its link
/// opening Duck.ai Settings.
@MainActor
final class AIChatOmnibarDefaultModelNudgeCardTests: XCTestCase {

    private var nudgeKeyValueStore: MockKeyValueStore!
    private var tabOpener: MockAIChatTabOpener!
    /// The card's callbacks hold the container weakly, so a test that only keeps the card needs it here.
    private var container: AIChatOmnibarContainerViewController?

    override func setUp() {
        super.setUp()
        nudgeKeyValueStore = MockKeyValueStore()
        tabOpener = MockAIChatTabOpener()
    }

    override func tearDown() {
        nudgeKeyValueStore = nil
        tabOpener = nil
        container = nil
        super.tearDown()
    }

    private var nudgeState: DuckAiDefaultModelNudgeState {
        DuckAiDefaultModelNudgeStore(keyValueStore: nudgeKeyValueStore).state
    }

    func testWhenTheNudgeIsDueAndNothingElseIsUpThenTheCardShowsIt() async throws {
        let (container, card) = try await loadDueContainer(requiresTermsOfService: false)

        XCTAssertFalse(card.isHidden)
        XCTAssertTrue(card.isShowingDefaultModelNudge)
        XCTAssertEqual(disclosureText(in: card), "You can change your default model for all new chats in Settings.")
        XCTAssertEqual(container.usageWarningBandHeight, AIChatUsageWarningCardView.Constants.contentHeight)
    }

    func testWhenAnotherMessageWantsTheCardThenItOutranksTheNudge() async throws {
        let (_, card) = try await loadDueContainer(requiresTermsOfService: true)

        XCTAssertTrue(card.isShowingTermsOfService)
        XCTAssertFalse(card.isShowingDefaultModelNudge)
        XCTAssertEqual(nudgeState.nudgesShown, 0, "Still due, waiting for the slot")
    }

    func testWhenTheCardShowsTheNudgeThenItIsCountedShownOnce() async throws {
        let (container, _) = try await loadDueContainer(requiresTermsOfService: false)

        container.view.layoutSubtreeIfNeeded()

        XCTAssertEqual(nudgeState.nudgesShown, 1)
        XCTAssertEqual(nudgeState.streakChats, 0, "The next nudge needs a fresh streak")
    }

    func testWhenTheUserClosesTheNudgeThenTheCardGoesAndOneCloseIsCounted() async throws {
        let (_, card) = try await loadDueContainer(requiresTermsOfService: false)

        try XCTUnwrap(closeButton(in: card)).performClick(nil)

        XCTAssertTrue(card.isHidden)
        XCTAssertEqual(nudgeState.dismissals, 1)
    }

    func testWhenTheUserClicksSettingsThenDuckAISettingsOpenAtTheDefaultModelPickerAndTheCardGoes() async throws {
        let (_, card) = try await loadDueContainer(requiresTermsOfService: false)
        let textView = try XCTUnwrap(disclosureTextView(in: card))

        _ = card.textView(textView, clickedOnLink: URL.duckAi, at: 0)

        guard case .defaultModelSettings? = tabOpener.lastTrigger else {
            return XCTFail("Expected the default model settings trigger, got \(String(describing: tabOpener.lastTrigger))")
        }
        XCTAssertTrue(card.isHidden)
        XCTAssertTrue(nudgeState.isRetired)
        XCTAssertEqual(nudgeState.dismissals, 0, "Following the link is not also a close")
    }

    func testWhenTheSendClosesTheInputThenTheHiddenPanelNeitherShowsNorCountsTheNudge() async throws {
        let (container, card) = try await loadDueContainer(requiresTermsOfService: false, chatsAlreadySent: 0)
        let omnibarController = container.omnibarController
        XCTAssertFalse(card.isShowingDefaultModelNudge, "Nothing sent yet")

        omnibarController.updateText("hello")
        omnibarController.submit()
        // The window closes the input once the prompt is sent.
        container.cleanup()
        // The hidden panel still re-resolves the card, as when the selection is read again.
        omnibarController.updateSelectedModel("luna")
        omnibarController.updateSelectedModel("sol")
        container.view.layoutSubtreeIfNeeded()

        XCTAssertEqual(nudgeState.nudgesShown, 0)
        XCTAssertEqual(nudgeState.streakChats, 1)

        omnibarController.onOmnibarActivated()
        container.view.layoutSubtreeIfNeeded()

        XCTAssertTrue(card.isShowingDefaultModelNudge, "Due when the input opens on the model again")
        XCTAssertEqual(nudgeState.nudgesShown, 1)
    }

    // MARK: - Assembly

    /// `chatsAlreadySent` chats sent on `sol`, `sol` picked again and `terra` the default new chats start on.
    private func loadDueContainer(requiresTermsOfService: Bool,
                                  chatsAlreadySent: Int = 1) async throws -> (AIChatOmnibarContainerViewController, AIChatUsageWarningCardView) {
        let nudgeStore = DuckAiDefaultModelNudgeStore(keyValueStore: nudgeKeyValueStore)
        for _ in 0..<chatsAlreadySent {
            nudgeStore.recordSentChat(nonDefaultModelId: "sol")
        }

        let featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub[FeatureFlag.aiChatDefaultModelNudge.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatNativeTermsOfService.rawValue] = requiresTermsOfService
        let appearancePreferences = AppearancePreferences(
            persistor: AppearancePreferencesPersistorMock(),
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            featureFlagger: featureFlagger,
            aiChatMenuConfig: MockAIChatConfig()
        )
        let preferences = StubAIChatPreferences()
        let omnibarController = AIChatOmnibarController(
            aiChatTabOpener: tabOpener,
            surface: .addressBar,
            draftSource: StaticPromptDraftSource(store: EphemeralPromptDraftStore()),
            origin: nil,
            pixelHandler: AddressBarPromptPixelHandler(),
            featureFlagger: featureFlagger,
            preferences: preferences,
            modelsService: StubModelsService(),
            subscriptionManager: SubscriptionManagerMock(),
            subscriptionUpsellPresenter: StubSubscriptionUpsellPresenter(),
            userDefaultModelStorage: try DuckAiNativeStorageHandler(.memory()),
            termsOfServiceStore: DuckAiTermsOfServiceStore(keyValueStore: MockKeyValueStore()),
            defaultModelNudgeStore: nudgeStore
        )
        let container = AIChatOmnibarContainerViewController(themeManager: ThemeManager(appearancePreferences: appearancePreferences),
                                                             omnibarController: omnibarController,
                                                             duckAiNativeStorageHandler: nil,
                                                             burnerMode: .regular)
        self.container = container
        container.view.frame = NSRect(x: 0, y: 0, width: 600, height: 200)

        omnibarController.onOmnibarActivated()
        let modelsLoaded = expectation(description: "models loaded")
        let cancellable = omnibarController.$models.first { !$0.isEmpty }.sink { _ in modelsLoaded.fulfill() }
        await fulfillment(of: [modelsLoaded], timeout: 5)
        cancellable.cancel()
        omnibarController.updateSelectedModel("sol")
        // The panel hears of the models on the main queue.
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        container.view.layoutSubtreeIfNeeded()

        return (container, try XCTUnwrap(container.view.subviews.compactMap { $0 as? AIChatUsageWarningCardView }.first))
    }

    private func disclosureTextView(in card: AIChatUsageWarningCardView) -> NSTextView? {
        card.subviews.compactMap { $0 as? NSTextView }.first { !$0.isHidden }
    }

    private func disclosureText(in card: AIChatUsageWarningCardView) -> String? {
        disclosureTextView(in: card)?.string
    }

    private func closeButton(in card: AIChatUsageWarningCardView) -> NSButton? {
        card.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == UserText.aiChatUsageWarningsDismissAccessibilityLabel && !$0.isHidden }
    }
}

// MARK: - Stubs

private struct StubModelsService: AIChatModelsProviding {
    func fetchModels() async throws -> AIChatModelsResponse {
        AIChatModelsResponse(models: ["luna", "terra", "sol"].map {
            AIChatRemoteModel(id: $0, name: $0, provider: "openai", entityHasAccess: true, supportsImageUpload: false,
                              supportedTools: [], accessTier: ["free"])
        }, newChatDefault: .model(id: "terra", reasoningEffort: nil))
    }
}

private final class StubAIChatPreferences: AIChatPreferencesPersisting {
    var selectedModelId: String?
    var selectedModelShortName: String?
    var selectedReasoningEffort: String?
    var selectedReasoningMode: AIChatReasoningMode?
    var selectedTool: AIChatRAGTool?
    var selectedModelIdPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
    var selectedReasoningEffortPublisher: AnyPublisher<String?, Never> { Empty().eraseToAnyPublisher() }
}

@MainActor
private struct StubSubscriptionUpsellPresenter: AIChatOmnibarSubscriptionUpselling {
    func routeGatedSelection(requiredTier: AIChatModelPublicAccessTier,
                             userTier: AIChatUserTier,
                             origin: SubscriptionFunnelOrigin) -> Bool { false }
    func presentSubscriptionActivation() {}
}
