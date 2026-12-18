//
//  AIChatDefaultModelNudgeTests.swift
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
import FeatureFlags_macOS
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import PrivacyConfig
import PrivacyConfigTestsUtils
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class AIChatDefaultModelNudgeTests: XCTestCase {

    private var keyValueStore: MockKeyValueStore!
    private var featureFlagger: MockFeatureFlagger!
    private var tabOpener: MockAIChatTabOpener!
    private var pixelFiring: PixelKitMock!
    private var baseline: AIChatDefaultModelNudge.Baseline = .newChatDefault(modelId: "luna")
    private var selectedModelId: String? = "luna"

    override func setUp() {
        super.setUp()
        keyValueStore = MockKeyValueStore()
        featureFlagger = MockFeatureFlagger()
        featureFlagger.featuresStub[FeatureFlag.aiChatDefaultModelNudge.rawValue] = true
        featureFlagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
        tabOpener = MockAIChatTabOpener()
        pixelFiring = PixelKitMock()
        baseline = .newChatDefault(modelId: "luna")
        selectedModelId = "luna"
    }

    override func tearDown() {
        keyValueStore = nil
        featureFlagger = nil
        tabOpener = nil
        pixelFiring = nil
        super.tearDown()
    }

    private var storedState: DuckAiDefaultModelNudgeState {
        DuckAiDefaultModelNudgeStore(keyValueStore: keyValueStore).state
    }

    private func makeNudge(isBurner: Bool = false, surface: DuckAiUsageWarningPixelSurface = .addressBar) -> AIChatDefaultModelNudge {
        AIChatDefaultModelNudge(store: DuckAiDefaultModelNudgeStore(keyValueStore: keyValueStore),
                                featureFlagger: featureFlagger,
                                isBurner: isBurner,
                                baseline: { [unowned self] in baseline },
                                selectedModelId: { [unowned self] in selectedModelId },
                                surface: surface,
                                tabOpener: tabOpener,
                                pixelFiring: pixelFiring)
    }

    /// One prompt from this input: it opens, starts a new chat on `modelId`, then the input closes.
    private func sendChat(on modelId: String, with nudge: AIChatDefaultModelNudge) {
        openInput(on: modelId, with: nudge)
        nudge.promptSubmitted()
        nudge.inputLeft()
    }

    /// The input opens with `modelId` picked.
    private func openInput(on modelId: String, with nudge: AIChatDefaultModelNudge) {
        nudge.inputShown()
        selectedModelId = modelId
    }

    /// A new prompt with `modelId` picked, and the card putting the nudge on screen if it should show.
    private func startPrompt(on modelId: String, with nudge: AIChatDefaultModelNudge) {
        openInput(on: modelId, with: nudge)
        nudge.displayChanged(isDisplayed: nudge.shouldShow)
    }

    // MARK: - Streak

    func testWhenOneChatWasSentOnAModelOtherThanTheDefaultThenPickingItAgainShowsTheNudge() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)

        openInput(on: "sol", with: nudge)
        XCTAssertFalse(nudge.shouldShow, "Another model is not the streak's")
        selectedModelId = "luna"
        XCTAssertFalse(nudge.shouldShow, "The default is what it asks for")
        selectedModelId = "terra"
        XCTAssertTrue(nudge.shouldShow)
    }

    func testWhenAChatIsSentOnTheDefaultOrAnotherModelThenTheStreakStartsOver() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)
        sendChat(on: "luna", with: nudge)
        openInput(on: "terra", with: nudge)
        XCTAssertFalse(nudge.shouldShow)
        nudge.inputLeft()

        sendChat(on: "terra", with: nudge)
        sendChat(on: "sol", with: nudge)
        openInput(on: "terra", with: nudge)
        XCTAssertFalse(nudge.shouldShow)
        selectedModelId = "sol"
        XCTAssertTrue(nudge.shouldShow)
    }

    func testAfterTheNudgeShowsThenItTakesTwoMoreChatsOnTheModelToShowAgain() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)
        startPrompt(on: "terra", with: nudge)
        nudge.inputLeft()

        sendChat(on: "terra", with: nudge)
        startPrompt(on: "terra", with: nudge)
        XCTAssertFalse(nudge.shouldShow, "One chat after a shown nudge is not enough")
        nudge.inputLeft()

        sendChat(on: "terra", with: nudge)
        openInput(on: "terra", with: nudge)
        XCTAssertTrue(nudge.shouldShow)
    }

    func testWhenTheNudgeAppearedInAChatThenSendingItDoesNotCount() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)
        startPrompt(on: "terra", with: nudge)

        nudge.promptSubmitted()
        nudge.inputLeft()

        XCTAssertEqual(storedState.streakChats, 0)
    }

    func testWhileAnotherMessageHoldsTheCardThenTheNudgeStaysDue() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)
        openInput(on: "terra", with: nudge)

        nudge.displayChanged(isDisplayed: false)

        XCTAssertTrue(nudge.shouldShow)
        XCTAssertEqual(storedState.nudgesShown, 0)
    }

    func testWhenTheCardResolvesWhileTheInputIsHiddenThenTheNudgeIsNotCountedAndStaysDue() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)

        // The hidden panel re-resolves the card after the send closed it.
        nudge.displayChanged(isDisplayed: nudge.shouldShow)
        nudge.displayChanged(isDisplayed: true)

        XCTAssertEqual(storedState.nudgesShown, 0)
        XCTAssertEqual(storedState.streakChats, 1)
        openInput(on: "terra", with: nudge)
        XCTAssertTrue(nudge.shouldShow, "Due when the input opens on the model again")
    }

    // MARK: - In the prompt it appeared in

    func testOnceShownThenTheNudgeStaysForThePromptEvenOnTheDefaultModel() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)
        startPrompt(on: "terra", with: nudge)
        XCTAssertEqual(storedState.nudgesShown, 1)

        selectedModelId = "luna"
        nudge.displayChanged(isDisplayed: true)

        XCTAssertTrue(nudge.shouldShow)
        XCTAssertEqual(storedState.nudgesShown, 1, "Counted once per prompt")
    }

    func testWhenTheInputLeavesThenAShownNudgeDoesNotComeBack() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)
        startPrompt(on: "terra", with: nudge)

        nudge.inputLeft()

        XCTAssertFalse(nudge.shouldShow)
    }

    func testWhenTheUserClosesTheNudgeTwiceThenItIsRetired() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)
        startPrompt(on: "terra", with: nudge)
        nudge.dismiss()
        XCTAssertFalse(nudge.shouldShow)
        XCTAssertEqual(storedState.dismissals, 1)
        nudge.promptSubmitted()
        nudge.inputLeft()

        sendChat(on: "terra", with: nudge)
        sendChat(on: "terra", with: nudge)
        startPrompt(on: "terra", with: nudge)
        XCTAssertTrue(nudge.shouldShow, "One close keeps it coming")
        nudge.dismiss()
        nudge.inputLeft()

        sendChat(on: "terra", with: nudge)
        sendChat(on: "terra", with: nudge)
        openInput(on: "terra", with: nudge)
        XCTAssertFalse(nudge.shouldShow)
        XCTAssertTrue(storedState.isRetired)
    }

    // MARK: - Eligibility

    func testWhenTheUserSetTheirOwnDefaultThenChatsAreNotCountedAndTheNudgeNeverShows() {
        DuckAiDefaultModelNudgeStore(keyValueStore: keyValueStore).recordSentChat(nonDefaultModelId: "terra")
        baseline = .userDefault
        let nudge = makeNudge()

        sendChat(on: "terra", with: nudge)
        openInput(on: "terra", with: nudge)

        XCTAssertEqual(storedState.streakChats, 1)
        XCTAssertFalse(nudge.shouldShow)
    }

    func testWhenTheDefaultIsNotKnownYetThenChatsAreNotCounted() {
        baseline = .newChatDefault(modelId: nil)
        let nudge = makeNudge()

        sendChat(on: "terra", with: nudge)

        XCTAssertEqual(storedState.streakChats, 0)
    }

    func testInAFireWindowThenChatsAreNotCountedAndTheNudgeNeverShows() {
        DuckAiDefaultModelNudgeStore(keyValueStore: keyValueStore).recordSentChat(nonDefaultModelId: "terra")
        let nudge = makeNudge(isBurner: true)

        sendChat(on: "terra", with: nudge)
        openInput(on: "terra", with: nudge)

        XCTAssertEqual(storedState.streakChats, 1)
        XCTAssertFalse(nudge.shouldShow, "Due from a regular window, still never in a Fire Window")
    }

    func testWhenEitherFlagIsOffThenChatsAreNotCountedAndTheNudgeNeverShows() {
        for flag in [FeatureFlag.aiChatDefaultModelNudge, .aiChatNewChatDefaultModel] {
            keyValueStore = MockKeyValueStore()
            featureFlagger.featuresStub[FeatureFlag.aiChatDefaultModelNudge.rawValue] = true
            featureFlagger.featuresStub[FeatureFlag.aiChatNewChatDefaultModel.rawValue] = true
            let nudge = makeNudge()
            sendChat(on: "terra", with: nudge)

            featureFlagger.featuresStub[flag.rawValue] = false
            sendChat(on: "terra", with: nudge)
            openInput(on: "terra", with: nudge)

            XCTAssertFalse(nudge.shouldShow, "\(flag) off")
            XCTAssertEqual(storedState.streakChats, 1, "\(flag) off")
        }
    }

    // MARK: - Settings link

    func testWhenTheUserFollowsTheSettingsLinkThenDuckAISettingsOpenAtTheDefaultModelPickerAndTheNudgeRetires() {
        let nudge = makeNudge()
        sendChat(on: "terra", with: nudge)
        startPrompt(on: "terra", with: nudge)
        var shouldShowWhenLeavingCard: Bool?

        nudge.openSettings(leavingCard: { shouldShowWhenLeavingCard = nudge.shouldShow })

        XCTAssertEqual(shouldShowWhenLeavingCard, false, "Off the card before the tab opens")
        guard case .defaultModelSettings? = tabOpener.lastTrigger else {
            return XCTFail("Expected the default model settings trigger, got \(String(describing: tabOpener.lastTrigger))")
        }
        XCTAssertTrue(storedState.isRetired)
        XCTAssertEqual(storedState.dismissals, 0, "Following the link is not a close")
    }

    func testWhenTheUserFollowsTheSettingsLinkThenOnePixelReportsTheSurface() {
        for surface in [DuckAiUsageWarningPixelSurface.addressBar, .promptBar] {
            pixelFiring = PixelKitMock()
            let nudge = makeNudge(surface: surface)

            nudge.openSettings(leavingCard: {})

            XCTAssertEqual(pixelFiring.actualFireCalls.count, 1)
            let call = pixelFiring.actualFireCalls.first
            XCTAssertEqual(call?.pixel.name, "aichat_default_model_nudge_settings_tapped_macos")
            XCTAssertEqual(call?.pixel.parameters, ["surface": surface.rawValue])
            XCTAssertEqual(call?.frequency, .dailyAndCount)
        }
    }
}
