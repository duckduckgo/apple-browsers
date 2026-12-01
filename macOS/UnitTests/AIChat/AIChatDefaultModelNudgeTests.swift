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

    private func makeNudge(isBurner: Bool = false,
                           surface: DuckAiUsageWarningPixelSurface = .addressBar,
                           seenAfter: TimeInterval = 0.05) -> AIChatDefaultModelNudge {
        AIChatDefaultModelNudge(store: DuckAiDefaultModelNudgeStore(keyValueStore: keyValueStore),
                                featureFlagger: featureFlagger,
                                isBurner: isBurner,
                                baseline: { [unowned self] in baseline },
                                selectedModelId: { [unowned self] in selectedModelId },
                                surface: surface,
                                tabOpener: tabOpener,
                                pixelFiring: pixelFiring,
                                seenAfter: seenAfter)
    }

    /// What the picker does: report the pick while the old model is still selected, then switch.
    private func pick(_ modelId: String, on nudge: AIChatDefaultModelNudge) {
        nudge.recordPick(of: modelId)
        selectedModelId = modelId
    }

    private func waitUntilShown(timeout: TimeInterval = 2) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !storedState.shown, Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Counting picks

    func testWhenTheUserPicksTwoModelsOtherThanTheDefaultThenTheNudgeIsDueOnTheSecond() {
        let nudge = makeNudge()

        pick("terra", on: nudge)
        XCTAssertFalse(nudge.shouldShow)

        pick("sol", on: nudge)
        XCTAssertTrue(nudge.shouldShow)
        XCTAssertEqual(storedState.nonDefaultPicks, 2)
    }

    func testWhenTheUserPicksTheDefaultOrTheModelAlreadySelectedThenThePickIsNotCounted() {
        let nudge = makeNudge()

        pick("terra", on: nudge)
        pick("terra", on: nudge)
        pick("luna", on: nudge)

        XCTAssertEqual(storedState.nonDefaultPicks, 1)
    }

    func testWhenTheUserSetTheirOwnDefaultThenPicksAreNotCountedAndTheNudgeNeverShows() {
        baseline = .userDefault
        let nudge = makeNudge()

        pick("terra", on: nudge)
        pick("sol", on: nudge)

        XCTAssertEqual(storedState.nonDefaultPicks, 0)
        XCTAssertFalse(nudge.shouldShow)
    }

    func testWhenTheUserSetsTheirOwnDefaultAfterItBecameDueThenTheNudgeNoLongerShows() {
        let nudge = makeNudge()
        pick("terra", on: nudge)
        pick("sol", on: nudge)
        XCTAssertTrue(nudge.shouldShow)

        baseline = .userDefault

        XCTAssertFalse(nudge.shouldShow)
    }

    func testWhenTheDefaultIsNotKnownYetThenPicksAreNotCounted() {
        baseline = .newChatDefault(modelId: nil)
        let nudge = makeNudge()

        pick("terra", on: nudge)
        pick("sol", on: nudge)

        XCTAssertEqual(storedState.nonDefaultPicks, 0)
        XCTAssertFalse(nudge.shouldShow)
    }

    func testInAFireWindowThenPicksAreNotCountedAndTheNudgeNeverShows() {
        DuckAiDefaultModelNudgeStore(keyValueStore: keyValueStore).recordNonDefaultPick()
        DuckAiDefaultModelNudgeStore(keyValueStore: keyValueStore).recordNonDefaultPick()
        let nudge = makeNudge(isBurner: true)
        selectedModelId = "terra"

        pick("sol", on: nudge)

        XCTAssertEqual(storedState.nonDefaultPicks, 2)
        XCTAssertFalse(nudge.shouldShow, "Due from a regular window, still never in a Fire Window")
    }

    func testWhenTheFlagIsOffThenPicksAreNotCountedAndTheNudgeNeverShows() {
        featureFlagger.featuresStub[FeatureFlag.aiChatDefaultModelNudge.rawValue] = false
        let nudge = makeNudge()

        pick("terra", on: nudge)
        pick("sol", on: nudge)

        XCTAssertEqual(storedState.nonDefaultPicks, 0)
        XCTAssertFalse(nudge.shouldShow)
    }

    func testWhenTheFlagTurnsOffWhileDueThenTheNudgeStopsShowing() {
        let nudge = makeNudge()
        pick("terra", on: nudge)
        pick("sol", on: nudge)

        featureFlagger.featuresStub[FeatureFlag.aiChatDefaultModelNudge.rawValue] = false

        XCTAssertFalse(nudge.shouldShow)
    }

    func testWhenTheUserSwitchesBackToTheDefaultThenTheNudgeHidesButStaysDue() {
        let nudge = makeNudge()
        pick("terra", on: nudge)
        pick("sol", on: nudge)

        pick("luna", on: nudge)

        XCTAssertFalse(nudge.shouldShow)
        XCTAssertTrue(storedState.isDue)
    }

    // MARK: - Shown

    func testWhenTheNudgeStaysOnScreenThenItCountsAsShownAndStaysUntilTheNextSubmit() async {
        let nudge = makeNudge()
        pick("terra", on: nudge)
        pick("sol", on: nudge)

        nudge.displayChanged(isDisplayed: true)
        await waitUntilShown()

        XCTAssertTrue(storedState.shown)
        XCTAssertTrue(nudge.shouldShow, "Read, so it stays for the prompt it was shown for")

        nudge.promptSubmitted()

        XCTAssertFalse(nudge.shouldShow)
    }

    func testWhenTheNudgeLeavesTheScreenBeforeTheDelayThenItIsNotShownAndStaysDueAfterSubmit() async throws {
        let nudge = makeNudge(seenAfter: 0.2)
        pick("terra", on: nudge)
        pick("sol", on: nudge)

        nudge.displayChanged(isDisplayed: true)
        nudge.displayChanged(isDisplayed: false)
        try await Task.sleep(nanoseconds: 400_000_000)
        nudge.promptSubmitted()

        XCTAssertFalse(storedState.shown)
        XCTAssertTrue(nudge.shouldShow)
    }

    func testWhenTheUserClosesTheNudgeThenItIsShownAndGone() {
        let nudge = makeNudge()
        pick("terra", on: nudge)
        pick("sol", on: nudge)
        nudge.displayChanged(isDisplayed: true)

        nudge.dismiss()

        XCTAssertTrue(storedState.shown)
        XCTAssertFalse(nudge.shouldShow)
        pick("terra", on: nudge)
        XCTAssertFalse(nudge.shouldShow, "Shown is terminal")
    }

    // MARK: - Settings link

    func testWhenTheUserFollowsTheSettingsLinkThenDuckAISettingsOpenAtTheDefaultModelPickerInANewTab() {
        let nudge = makeNudge()
        pick("terra", on: nudge)
        pick("sol", on: nudge)

        nudge.openSettings()

        guard case .openSettings(let params)? = tabOpener.lastTrigger else {
            return XCTFail("Expected an open-settings trigger, got \(String(describing: tabOpener.lastTrigger))")
        }
        XCTAssertEqual(params, .defaultModelPicker)
        XCTAssertEqual(tabOpener.lastBehavior, .newTab(selected: true))
        XCTAssertTrue(storedState.shown)
        XCTAssertFalse(nudge.shouldShow)
    }

    func testWhenTheUserFollowsTheSettingsLinkThenOnePixelReportsTheSurface() {
        for surface in [DuckAiUsageWarningPixelSurface.addressBar, .promptBar] {
            pixelFiring = PixelKitMock()
            let nudge = makeNudge(surface: surface)

            nudge.openSettings()

            XCTAssertEqual(pixelFiring.actualFireCalls.count, 1)
            let call = pixelFiring.actualFireCalls.first
            XCTAssertEqual(call?.pixel.name, "aichat_default_model_nudge_settings_tapped_macos")
            XCTAssertEqual(call?.pixel.parameters, ["surface": surface.rawValue])
            XCTAssertEqual(call?.frequency, .dailyAndCount)
        }
    }
}
