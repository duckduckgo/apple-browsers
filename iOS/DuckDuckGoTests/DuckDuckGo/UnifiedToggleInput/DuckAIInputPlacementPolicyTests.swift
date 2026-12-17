//
//  DuckAIInputPlacementPolicyTests.swift
//  DuckDuckGo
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

import FeatureFlags_iOS
import Testing
@testable import DuckDuckGo

@Suite("Duck.ai input placement")
struct DuckAIInputPlacementPolicyTests {

    private typealias Cohort = FeatureFlag.UnifiedToggleInputDuckAIAtBottomForTopBarCohort
    private static let flag = FeatureFlag.unifiedToggleInputDuckAIAtBottomForTopBar

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: TextEntryMode.allCases)
    func flagOffKeepsTheStockPosition(mode: TextEntryMode) {
        let policy = DuckAIInputPlacementPolicy(featureFlagger: makeFlagger(isOn: false, cohort: .treatment))

        #expect(policy.placement(for: mode, addressBarPosition: .top, isPhoneLandscape: false) == .top)
        #expect(policy.placement(for: mode, addressBarPosition: .bottom, isPhoneLandscape: false) == .bottom)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func treatmentWithTopBarPutsOnlyDuckAIAtTheBottom() {
        let policy = DuckAIInputPlacementPolicy(featureFlagger: makeFlagger(isOn: true, cohort: .treatment))

        #expect(policy.placement(for: .search, addressBarPosition: .top, isPhoneLandscape: false) == .top)
        #expect(policy.placement(for: .aiChat, addressBarPosition: .top, isPhoneLandscape: false) == .aboveKeyboardUnderTopBar)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func treatmentWithBottomBarGivesDuckAITheTopBarWithoutMovingTheCard() {
        let policy = DuckAIInputPlacementPolicy(featureFlagger: makeFlagger(isOn: true, cohort: .treatment))

        #expect(policy.placement(for: .search, addressBarPosition: .bottom, isPhoneLandscape: false) == .bottom)
        #expect(policy.placement(for: .aiChat, addressBarPosition: .bottom, isPhoneLandscape: false) == .bottomUnderTopBar)
        #expect(policy.placement(for: .aiChat, addressBarPosition: .bottom, isPhoneLandscape: true) == .bottom)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func controlCohortKeepsTheStockPosition() {
        let policy = DuckAIInputPlacementPolicy(featureFlagger: makeFlagger(isOn: true, cohort: .control))

        #expect(policy.placement(for: .aiChat, addressBarPosition: .top, isPhoneLandscape: false) == .top)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func landscapeKeepsTheStockPosition() {
        let policy = DuckAIInputPlacementPolicy(featureFlagger: makeFlagger(isOn: true, cohort: .treatment))

        #expect(policy.placement(for: .aiChat, addressBarPosition: .top, isPhoneLandscape: true) == .top)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func flagFlipWhileRunningChangesTheNextPlacement() {
        let flagger = makeFlagger(isOn: false, cohort: .treatment)
        let policy = DuckAIInputPlacementPolicy(featureFlagger: flagger)
        #expect(policy.placement(for: .aiChat, addressBarPosition: .top, isPhoneLandscape: false) == .top)

        flagger.enabledFeatureFlags = [Self.flag]
        #expect(policy.placement(for: .aiChat, addressBarPosition: .top, isPhoneLandscape: false) == .aboveKeyboardUnderTopBar)

        flagger.enabledFeatureFlags = []
        #expect(policy.placement(for: .aiChat, addressBarPosition: .top, isPhoneLandscape: false) == .top)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func searchModeDoesNotEnrollInTheExperiment() {
        let flagger = makeFlagger(isOn: true, cohort: .treatment)

        _ = DuckAIInputPlacementPolicy(featureFlagger: flagger)
            .placement(for: .search, addressBarPosition: .top, isPhoneLandscape: false)

        #expect(!flagger.didCallResolveCohort)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func duckAIGreetsWithTheWelcomeOnlyUnderATopBar() {
        #expect(FocusedInputPlacement.aboveKeyboardUnderTopBar.duckAIEmptyState == .welcome)
        #expect(FocusedInputPlacement.bottomUnderTopBar.duckAIEmptyState == .welcome)
        #expect(FocusedInputPlacement.bottomUnderTopBar.cardPosition == .bottom)
        #expect(FocusedInputPlacement.top.duckAIEmptyState == .recentsOrLogo)
        #expect(FocusedInputPlacement.bottom.duckAIEmptyState == .recentsOrLogo)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func backMovesToTheTopBarOnlyWhenTheCardLeavesTheAddressBar() {
        #expect(FocusedInputPlacement.aboveKeyboardUnderTopBar.movesBackToTopBar)
        #expect(!FocusedInputPlacement.bottomUnderTopBar.movesBackToTopBar)
        #expect(FocusedInputPlacement.bottomUnderTopBar.showsTopBar)
        #expect(!FocusedInputPlacement.bottom.showsTopBar)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func cardAtTheKeyboardTravelsOnlyWithThePageInlineInput() {
        #expect(FocusedCardEntry(newTabPageTransition: .inlineInput) == .travelsWithPage)
        #expect(FocusedCardEntry(newTabPageTransition: .omnibar) == .staysAtKeyboard)
    }

    private func makeFlagger(isOn: Bool, cohort: Cohort) -> MockFeatureFlagger {
        let flagger = MockFeatureFlagger(enabledFeatureFlags: isOn ? [Self.flag] : [])
        flagger.resolvedCohorts = [Self.flag: cohort]
        return flagger
    }
}
