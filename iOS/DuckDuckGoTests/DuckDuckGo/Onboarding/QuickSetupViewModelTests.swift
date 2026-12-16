//
//  QuickSetupViewModelTests.swift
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

import Foundation
import Onboarding
@_spi(Testing) import Persistence
@_spi(Testing) import Subscription
import Testing
@testable import DuckDuckGo

@MainActor
@Suite("Onboarding Quick Setup rows")
struct QuickSetupViewModelTests {

    @available(iOS 16, macOS 13, *)
    @Test("iPhone shows all four rows", .timeLimit(.minutes(1)))
    func iPhoneShowsFourRows() {
        let sut = makeSUT(context: .init(isIPhone: true, selectsSearchAndAI: false, isDuckAIAvailable: true))

        #expect(sut.rows.map(\.item) == [.defaultBrowser, .addToDock, .addressBarPosition, .addressBarMode])
    }

    @available(iOS 16, macOS 13, *)
    @Test("iPad has no address bar position row", .timeLimit(.minutes(1)))
    func iPadHidesAddressBarPosition() {
        let sut = makeSUT(context: .init(isIPhone: false, selectsSearchAndAI: false, isDuckAIAvailable: true))

        #expect(sut.rows.map(\.item) == [.defaultBrowser, .addToDock, .addressBarMode])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Duck.ai flows that select Search & AI have no Address bar row", .timeLimit(.minutes(1)))
    func duckAIFlowsHideAddressBarMode() {
        let sut = makeSUT(context: .init(isIPhone: true, selectsSearchAndAI: true, isDuckAIAvailable: true))

        #expect(sut.rows.map(\.item) == [.defaultBrowser, .addToDock, .addressBarPosition])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Duck.ai turned off has no Address bar row", .timeLimit(.minutes(1)))
    func duckAIUnavailableHidesAddressBarMode() {
        let sut = makeSUT(context: .init(isIPhone: true, selectsSearchAndAI: false, isDuckAIAvailable: false))

        #expect(sut.rows.map(\.item) == [.defaultBrowser, .addToDock, .addressBarPosition])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Default browser starts Off; the other values come from the address bar and search experience stores", .timeLimit(.minutes(1)), arguments: [
        (AddressBarPosition.top, true, "Top", "Search & AI"),
        (AddressBarPosition.bottom, false, "Bottom", "Search")
    ])
    func rowValuesComeFromStores(position: AddressBarPosition, aiEnabled: Bool, expectedPosition: String, expectedMode: String) {
        let searchExperience = MockOnboardingSearchExperienceProvider()
        searchExperience.didEnableAIChatSearchInputDuringOnboarding = aiEnabled

        let sut = makeSUT(
            context: .init(isIPhone: true, selectsSearchAndAI: false, isDuckAIAvailable: true),
            position: position,
            searchExperience: searchExperience
        )

        #expect(sut.rows == [
            QuickSetupRow(item: .defaultBrowser, value: "Off", status: .off),
            QuickSetupRow(item: .addToDock, value: nil),
            QuickSetupRow(item: .addressBarPosition, value: expectedPosition),
            QuickSetupRow(item: .addressBarMode, value: expectedMode)
        ])
    }

    private func makeSUT(
        context: QuickSetupContext,
        position: AddressBarPosition = .top,
        searchExperience: OnboardingSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
    ) -> QuickSetupViewModel {
        QuickSetupViewModel(context: context, addressBarPositionProvider: { position }, searchExperienceProvider: searchExperience)
    }
}

@Suite("Onboarding Manager - Duck.ai flows that select Search & AI")
struct OnboardingManagerSelectsSearchAndAITests {

    @available(iOS 16, macOS 13, *)
    @Test("Only the Duck.ai flow and Duck.ai CPP installs select Search & AI, on iPhone and iPad", .timeLimit(.minutes(1)), arguments: [
        (OnboardingFlowType.duckAI, OnboardingSource.duckAICPP, true, true),
        (OnboardingFlowType.default, OnboardingSource.duckAICPP, true, true),
        (OnboardingFlowType.default, OnboardingSource.duckAICPP, false, true),
        (OnboardingFlowType.default, OnboardingSource.default, true, false)
    ])
    func selectsSearchAndAI(flow: OnboardingFlowType, source: OnboardingSource, isIphone: Bool, expected: Bool) {
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = flow
        tutorialSettings.onboardingSource = source
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(),
            variantManager: MockVariantManager(),
            isIphone: isIphone,
            tutorialSettings: tutorialSettings,
            subscriptionManager: SubscriptionManagerMock(),
            sharedPixelsStorage: MockKeyValueStore().keyedStoring(),
            onboardingResumeStepStore: MockKeyValueStore().keyedStoring()
        )

        #expect(sut.selectsSearchAndAI == expected)
    }
}
