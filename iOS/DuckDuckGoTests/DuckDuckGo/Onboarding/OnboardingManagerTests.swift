//
//  OnboardingManagerTests.swift
//  DuckDuckGo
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

import Onboarding
@_spi(Testing) import Persistence
import PrivacyConfig
import Testing
import class UIKit.UIDevice
import protocol BrowserServicesKit.VariantManager
import FeatureFlags_iOS
@_spi(Testing) import Subscription
@testable import Core
@testable import DuckDuckGo

private enum OnboardingManagerVariants {
    static let newUserVariantManagerMock = MockVariantManager(
        currentVariant: VariantIOS(
            name: "test_variant",
            weight: 0,
            isIncluded: VariantIOS.When.always,
            features: []
        )
    )

    static let returningUserVariantManagerMock = MockVariantManager(
        currentVariant: VariantIOS(
            name: "ru",
            weight: 0,
            isIncluded: VariantIOS.When.always,
            features: []
        )
    )
}

@Suite("Onboarding - Manager")
struct OnboardingManagerTests {

    struct OnboardingStepsNewUser {

        @Test("Check correct onboarding steps are returned for iPhone")
        func checkOnboardingSteps_iPhone() async throws {
            // GIVEN
            let sut = OnboardingManager(appDefaults: AppSettingsMock(), featureFlagger: MockFeatureFlagger(), variantManager: OnboardingManagerVariants.newUserVariantManagerMock, isIphone: true, tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false))
            let expectedSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)

            // WHEN
            let result = sut.onboardingSteps

            // THEN
            #expect(result == expectedSteps)
        }

        @Test("Check correct onboarding steps are returned for iPad")
        func checkOnboardingSteps_iPad() {
            // GIVEN
            let sut = OnboardingManager(appDefaults: AppSettingsMock(), featureFlagger: MockFeatureFlagger(), variantManager: OnboardingManagerVariants.newUserVariantManagerMock, isIphone: false, tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false))
            let expectedSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)

            // WHEN
            let result = sut.onboardingSteps

            // THEN
            #expect(result == expectedSteps)
        }

    }

    struct OnboardingStepsReturningUser {

        @Test("Check correct onboarding steps are returned for iPhone")
        func checkOnboardingSteps_iPhone() async throws {
            // GIVEN
            let sut = OnboardingManager(appDefaults: AppSettingsMock(), featureFlagger: MockFeatureFlagger(), variantManager: OnboardingManagerVariants.returningUserVariantManagerMock, isIphone: true, tutorialSettings: MockTutorialSettings(hasSeenOnboarding: true))
            let expectedSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: true)

            // WHEN
            let result = sut.onboardingSteps

            // THEN
            #expect(result == expectedSteps)
        }

        @Test("Check correct onboarding steps are returned for iPad")
        func checkOnboardingSteps_iPad() {
            // GIVEN
            let sut = OnboardingManager(appDefaults: AppSettingsMock(), featureFlagger: MockFeatureFlagger(), variantManager: OnboardingManagerVariants.returningUserVariantManagerMock, isIphone: false, tutorialSettings: MockTutorialSettings(hasSeenOnboarding: true))
            let expectedSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: true)

            // WHEN
            let result = sut.onboardingSteps

            // THEN
            #expect(result == expectedSteps)
        }

    }

    struct OnboardingStepsCorrectFlow {

        @Test("Check correct onboarding steps are returned, new user")
        func checkOnboardingStepsNewUser() {
            // GIVEN
            let sut = OnboardingManager(appDefaults: AppSettingsMock(), featureFlagger: MockFeatureFlagger(), variantManager: OnboardingManagerVariants.newUserVariantManagerMock, isIphone: true, tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false))
            let expectedSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)

            // WHEN
            let result = sut.onboardingSteps

            // THEN
            #expect(result == expectedSteps)
        }

        @Test("Check correct onboarding steps are returned, returning user")
        func checkOnboardingStepsReturningUser() {
            // GIVEN
            let sut = OnboardingManager(appDefaults: AppSettingsMock(), featureFlagger: MockFeatureFlagger(), variantManager: OnboardingManagerVariants.returningUserVariantManagerMock, isIphone: true, tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false))
            let expectedSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: true)

            // WHEN
            let result = sut.onboardingSteps

            // THEN
            #expect(result == expectedSteps)
        }
    }

    struct NewUserValue {

        @Test(
            "Check correct user type value is returned",
            arguments: zip(
                [
                    OnboardingUserType.notSet,
                    .newUser,
                    .returningUser,
                ],
                [
                    true,
                    true,
                    false,
                ]
            )
        )
        func checkUserType(_ userType: OnboardingUserType, expectedResult: Bool) {
            // GIVEN
            let settingsMock = AppSettingsMock()
            settingsMock.onboardingUserType = userType
            let variant = VariantIOS(name: "test_variant", weight: 0, isIncluded: VariantIOS.When.always, features: [])
            let variantManagerMock = MockVariantManager(currentVariant: variant)
            let sut = OnboardingManager(appDefaults: settingsMock, featureFlagger: MockFeatureFlagger(), variantManager: variantManagerMock)

            // WHEN
            let result = sut.isNewUser

            // THEN
            #expect(result == expectedResult)
        }

    }

}

@Suite("Onboarding - Manager + Flow Configuration")
struct OnboardingFlowConfiguration {

    @Test("Check default flow is configured when URL is nil")
    func configuresDefaultFlowForNilURL() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            isIphone: true,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        #expect(tutorialSettings.onboardingFlowType == nil)

        // WHEN
        sut.configureOnboardingFlow(from: nil)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingSource == .default)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test("Check Duck.ai flow is configured when URL is ddgCPP://duckAI")
    func configuresDuckAIFlowForValidURL() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        #expect(tutorialSettings.onboardingFlowType == nil)
        let url = URL(string: "ddgCPP://duckAI")

        // WHEN
        sut.configureOnboardingFlow(from: url)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .duckAI)
        #expect(sharedPixelStorage.onboardingSource == .duckAICustomProductPage)
        #expect(sharedPixelStorage.onboardingFlow == .duckAI)
    }

    @Test("Check default flow is configured when URL is invalid")
    func configuresDefaultFlowForInvalidURL() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            isIphone: true,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        #expect(tutorialSettings.onboardingFlowType == nil)
        let url = URL(string: "ddgCPP://unknown-flow")

        // WHEN
        sut.configureOnboardingFlow(from: url)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingSource == .default)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test("Check flow is not reconfigured when it is already been set")
    func doesNotReconfigureWhenAlreadySet() {
        // GIVEN
        let sharedPixelStorage = makePixelStore(source: .duckAICustomProductPage, flow: .duckAI)
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = .default
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        let url = URL(string: "ddgCPP://duckAI")

        // WHEN
        sut.configureOnboardingFlow(from: url)

        // THEN - Should remain .default, not switch to .duckAI
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingSource == .duckAICustomProductPage)
        #expect(sharedPixelStorage.onboardingFlow == .duckAI)
    }

    @Test("Check flow is not reconfigured when onboarding has been seen")
    func doesNotConfigureWhenOnboardingHasBeenSeen() {
        // GIVEN
        let sharedPixelStorage = makePixelStore(source: .default, flow: .default)
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: true)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        let url = URL(string: "ddgCPP://duckAI")

        // WHEN
        sut.configureOnboardingFlow(from: url)

        // THEN - Should remain nil
        #expect(tutorialSettings.onboardingFlowType == nil)
        #expect(sharedPixelStorage.onboardingSource == .default)
        #expect(sharedPixelStorage.onboardingFlow == .default)
    }

    @Test("Check Duck.ai flow falls back to default when feature flag is disabled")
    func fallsBackToDefaultWhenDuckAIFeatureFlagDisabled() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: []),
            isIphone: true,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        #expect(tutorialSettings.onboardingFlowType == nil)
        let url = URL(string: "ddgCPP://duckAI")

        // WHEN
        sut.configureOnboardingFlow(from: url)

        // THEN - Should fall back to .default, not .duckAI
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingSource == .duckAICustomProductPage)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test("Check Duck.ai flow falls back to default on iPad")
    func fallsBackToDefaultWhenDeviceIsIPad() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            isIphone: false,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        #expect(tutorialSettings.onboardingFlowType == nil)
        let url = URL(string: "ddgCPP://duckAI")

        // WHEN
        sut.configureOnboardingFlow(from: url)

        // THEN - Should fall back to .default since Duck.ai onboarding is iPhone-only
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingSource == .duckAICustomProductPage)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test("Check Duck.ai flow is configured when feature flag is enabled")
    func configuresDuckAIFlowWhenFeatureFlagEnabled() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        #expect(tutorialSettings.onboardingFlowType == nil)
        let url = URL(string: "ddgCPP://duckAI")

        // WHEN
        sut.configureOnboardingFlow(from: url)

        // THEN - Should configure .duckAI flow
        #expect(tutorialSettings.onboardingFlowType == .duckAI)
        #expect(sharedPixelStorage.onboardingSource == .duckAICustomProductPage)
        #expect(sharedPixelStorage.onboardingFlow == .duckAI)
    }

    @Test("Check default flow is not affected by Duck.ai feature flag")
    func defaultFlowNotAffectedByDuckAIFeatureFlag() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            isIphone: true,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )
        #expect(tutorialSettings.onboardingFlowType == nil)

        // WHEN - Nil URL should still result in .default flow
        sut.configureOnboardingFlow(from: nil)

        // THEN - Should configure .default flow normally
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingSource == .default)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test("Check stale resume checkpoint is cleared when configuring the flow for the first time")
    func clearsStaleResumeCheckpointWhenConfiguringFlowFirstTime() {
        // GIVEN - resume step persisted by a prior build that never set onboardingFlowType
        let sharedPixelStorage = makePixelStore()
        let resumeStore: any KeyedStoring<OnboardingStoringKeys> = InMemoryKeyValueStore().keyedStoring()
        resumeStore.resumeStep = .appIconSelection
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage,
            onboardingResumeStepStore: resumeStore
        )
        #expect(tutorialSettings.onboardingFlowType == nil)
        #expect(resumeStore.resumeStep == .appIconSelection)

        // WHEN
        sut.configureOnboardingFlow(from: URL(string: "ddgCPP://duckAI"))

        // THEN - resume checkpoint is wiped so we don't restore into a step that may not exist in the resolved flow
        #expect(resumeStore.resumeStep == nil)
    }

    @Test("Check resume checkpoint is preserved when flow is already configured")
    func preservesResumeCheckpointWhenFlowAlreadyConfigured() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let resumeStore: any KeyedStoring<OnboardingStoringKeys> = InMemoryKeyValueStore().keyedStoring()
        resumeStore.resumeStep = .appIconSelection
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = .default
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.onboardingDuckAIFlow]),
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage,
            onboardingResumeStepStore: resumeStore
        )

        // WHEN
        sut.configureOnboardingFlow(from: URL(string: "ddgCPP://duckAI"))

        // THEN - flow was already set, no reconfiguration, no clear
        #expect(resumeStore.resumeStep == .appIconSelection)
    }

    private func makePixelStore(source: OnboardingPixelParameter.Source? = nil,
                                flow: OnboardingPixelParameter.Flow? = nil) -> any KeyedStoring<OnboardingSharedPixelsKeys> {
        let mockStore = InMemoryKeyValueStore()
        let storage: any KeyedStoring<OnboardingSharedPixelsKeys> = mockStore.keyedStoring()
        if let source {
            storage.onboardingSource = source
        }
        if let flow {
            storage.onboardingFlow = flow
        }
        return storage
    }
}

@Suite("Onboarding - Duck.ai Fire Resume Checkpoint")
struct DuckAIFireResumeCheckpointTests {

    @available(iOS 16, macOS 13, *)
    @Test("Completed Fire step clears the Duck.ai answer checkpoint and prompt", .timeLimit(.minutes(1)))
    func completedFireStepClearsAnswerCheckpoint() {
        let store: any KeyedStoring<OnboardingStoringKeys> = InMemoryKeyValueStore().keyedStoring()
        store.resumeStep = .duckAIAnswerStep
        store.resumeDuckAIQueryPrompt = "test prompt"
        store.resumeDuckAIQueryModelID = "claude-x"

        let didClear = OnboardingResumeCheckpointStore.clearCompletedDuckAIAnswerStepIfNeeded(
            in: store,
            fireEducationMessageSeen: true
        )

        #expect(didClear)
        #expect(store.resumeStep == nil)
        #expect(store.resumeDuckAIQueryPrompt == nil)
        #expect(store.resumeDuckAIQueryModelID == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Incomplete Fire step keeps the Duck.ai answer checkpoint", .timeLimit(.minutes(1)))
    func incompleteFireStepKeepsAnswerCheckpoint() {
        let store: any KeyedStoring<OnboardingStoringKeys> = InMemoryKeyValueStore().keyedStoring()
        store.resumeStep = .duckAIAnswerStep
        store.resumeDuckAIQueryPrompt = "test prompt"

        let didClear = OnboardingResumeCheckpointStore.clearCompletedDuckAIAnswerStepIfNeeded(
            in: store,
            fireEducationMessageSeen: false
        )

        #expect(!didClear)
        #expect(store.resumeStep == .duckAIAnswerStep)
        #expect(store.resumeDuckAIQueryPrompt == "test prompt")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Completed Fire step keeps the tailored-flow interlude checkpoint", .timeLimit(.minutes(1)))
    func completedFireStepKeepsInterludeCheckpoint() {
        let store: any KeyedStoring<OnboardingStoringKeys> = InMemoryKeyValueStore().keyedStoring()
        store.resumeStep = .interludeDuckAI
        store.resumeDuckAIQueryPrompt = "test prompt"

        let didClear = OnboardingResumeCheckpointStore.clearCompletedDuckAIAnswerStepIfNeeded(
            in: store,
            fireEducationMessageSeen: true
        )

        #expect(!didClear)
        #expect(store.resumeStep == .interludeDuckAI)
        #expect(store.resumeDuckAIQueryPrompt == "test prompt")
    }
}

@Suite("Onboarding - Onboarding Steps for Flow")
struct OnboardingStepsForConfiguredFlow {

    @Test(
        "Check return default new user steps when flow is nil",
        arguments: [true, false]
    )
    func returnsDefaultStepsWhenFlowIsNil(isReturningUser: Bool) {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = nil
        let variantManager = isReturningUser ? OnboardingManagerVariants.returningUserVariantManagerMock : OnboardingManagerVariants.newUserVariantManagerMock
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(),
            variantManager: variantManager,
            isIphone: true,
            tutorialSettings: tutorialSettings
        )
        let expectedSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: isReturningUser)

        // WHEN
        let result = sut.onboardingSteps

        // THEN
        #expect(result == expectedSteps)
    }

    @Test(
        "Check return default new user steps when flow is explicitly set to default",
        arguments: [true, false]
    )
    func returnsDefaultStepsWhenFlowIsDefault(isReturningUser: Bool) {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = .default
        let variantManager = isReturningUser ? OnboardingManagerVariants.returningUserVariantManagerMock : OnboardingManagerVariants.newUserVariantManagerMock
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(),
            variantManager: variantManager,
            isIphone: true,
            tutorialSettings: tutorialSettings
        )
        let expectedSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: isReturningUser)

        // WHEN
        let result = sut.onboardingSteps

        // THEN
        #expect(result == expectedSteps)
    }

    @Test(
        "Check return duckAI steps when flow is set to duckAI",
        arguments: [true, false]
    )
    func returnsDuckAIStepsWhenFlowIsDuckAI(isReturningUser: Bool) {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = .duckAI
        let variantManager = isReturningUser ? OnboardingManagerVariants.returningUserVariantManagerMock : OnboardingManagerVariants.newUserVariantManagerMock
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: MockFeatureFlagger(),
            variantManager: variantManager,
            isIphone: true,
            tutorialSettings: tutorialSettings
        )
        let expectedSteps: [OnboardingIntroStep] = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: isReturningUser)

        // WHEN
        let result = sut.onboardingSteps

        // THEN
        #expect(result == expectedSteps)
    }

    // MARK: - Resume-step mapping

    @Test("Check OnboardingIntroStep.resumeStep maps each step to the matching checkpoint")
    func resumeStepMappingIsCorrect() {
        #expect(OnboardingIntroStep.introDialog(isReturningUser: false).resumeStep == nil)
        #expect(OnboardingIntroStep.introDialog(isReturningUser: true).resumeStep == nil)
        #expect(OnboardingIntroStep.downloadReasonSelection.resumeStep == .downloadReasonSelection)
        #expect(OnboardingIntroStep.aiSearchSettingsSelection.resumeStep == .aiSearchSettingsSelection)
        #expect(OnboardingIntroStep.aiModelSelection.resumeStep == .aiModelSelection)
        #expect(OnboardingIntroStep.toggleInputModeSelection.resumeStep == .toggleInputModeSelection)
        #expect(OnboardingIntroStep.keepDuckAISelection.resumeStep == .keepDuckAISelection)
        #expect(OnboardingIntroStep.adBlockingPersonalization.resumeStep == .adBlockingPersonalization)
        #expect(OnboardingIntroStep.setDefaultBrowser.resumeStep == .setDefaultBrowser)
        #expect(OnboardingIntroStep.aiIntro.resumeStep == .aiIntro)
        #expect(OnboardingIntroStep.addToDockPromo.resumeStep == .addToDockPromo)
        #expect(OnboardingIntroStep.appIconSelection.resumeStep == .appIconSelection)
        #expect(OnboardingIntroStep.addressBarPositionSelection.resumeStep == .addressBarPositionSelection)
        #expect(OnboardingIntroStep.searchExperienceSelection.resumeStep == .searchExperienceSelection)
        #expect(OnboardingIntroStep.duckAIQuerySelection.resumeStep == .duckAIQuerySelection)
        #expect(OnboardingIntroStep.interlude(.duckAI).resumeStep == .interludeDuckAI)
    }

    @Test("Check countsTowardProgress excludes the intro dialog, interludes, and the Download Screen")
    func countsTowardProgressExcludesNonProgressSteps() {
        // Steps excluded regardless of flow.
        #expect(!OnboardingIntroStep.introDialog(isReturningUser: false).countsTowardProgress(flow: .default))
        #expect(!OnboardingIntroStep.interlude(.duckAI).countsTowardProgress(flow: .default))
        #expect(!OnboardingIntroStep.downloadReasonSelection.countsTowardProgress(flow: .default))

        // Steps counted regardless of flow.
        #expect(OnboardingIntroStep.setDefaultBrowser.countsTowardProgress(flow: .default))
        #expect(OnboardingIntroStep.aiIntro.countsTowardProgress(flow: .default))
        #expect(OnboardingIntroStep.addToDockPromo.countsTowardProgress(flow: .default))
        #expect(OnboardingIntroStep.appIconSelection.countsTowardProgress(flow: .default))
        #expect(OnboardingIntroStep.addressBarPositionSelection.countsTowardProgress(flow: .default))
        #expect(OnboardingIntroStep.searchExperienceSelection.countsTowardProgress(flow: .default))
    }

    @Test("Check countsTowardProgress counts the Duck.ai query step only in the Duck.ai flow")
    func countsTowardProgressForDuckAIQueryDependsOnFlow() {
        #expect(OnboardingIntroStep.duckAIQuerySelection.countsTowardProgress(flow: .duckAI) == true)
        #expect(OnboardingIntroStep.duckAIQuerySelection.countsTowardProgress(flow: .default) == false)
    }

}

@Suite("Onboarding - Download Reason Flow")
struct OnboardingDownloadReasonFlowTests {

    typealias Cohort = FeatureFlag.OnboardingVPNDownloadReasonExperimentCohort

    // MARK: - Pixel flow

    @Test("iPhone default-flow users report under the tailored pixel", arguments: [true, false])
    func iPhoneDefaultFlowReportsTailoredPixel(isReturningUser: Bool) {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: PrivacyConfig.MockFeatureFlagger(),
            variantManager: makeVariantManager(isReturningUser: isReturningUser),
            isIphone: true,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )

        // WHEN
        sut.configureOnboardingFlow(from: nil)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test(
        "iPhone users already enrolled in the VPN experiment report under the VPN tailored pixel",
        arguments: [Cohort.control, Cohort.treatment]
    )
    func enrolledIPhoneUsersReportVPNTailoredPixel(_ cohort: Cohort) {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: PrivacyConfig.MockFeatureFlagger(resolveCohortStub: cohort),
            variantManager: OnboardingManagerVariants.newUserVariantManagerMock,
            isIphone: true,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )

        // WHEN
        sut.configureOnboardingFlow(from: nil)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReasonVPN)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Configuring the flow doesn't enroll the user in the VPN experiment", .timeLimit(.minutes(1)))
    func configuringFlowDoesNotEnroll() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let featureFlagger = makeUnassignedFeatureFlagger()
        let sut = makeManager(featureFlagger: featureFlagger, tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false), sharedPixelsStorage: sharedPixelStorage)

        // WHEN
        sut.configureOnboardingFlow(from: nil)

        // THEN
        #expect(featureFlagger.didCallResolveCohort == false)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @available(iOS 16, macOS 13, *)
    @Test(
        "Eligible users are enrolled in the VPN experiment and report under the VPN tailored pixel",
        .timeLimit(.minutes(1)),
        arguments: [Cohort.control, Cohort.treatment]
    )
    func eligibleUsersAreEnrolledAndReportVPNTailoredPixel(_ cohort: Cohort) {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let featureFlagger = PrivacyConfig.MockFeatureFlagger(resolveCohortStub: cohort, isAlreadyAssigned: false)
        let sut = makeManager(featureFlagger: featureFlagger, tutorialSettings: tutorialSettings, sharedPixelsStorage: sharedPixelStorage)
        sut.configureOnboardingFlow(from: nil)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort)
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReasonVPN)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Users the VPN experiment doesn't enroll keep the tailored pixel", .timeLimit(.minutes(1)))
    func usersNotAssignedACohortKeepTailoredPixel() {
        // GIVEN — the flag is off remotely, so resolving returns no cohort.
        let sharedPixelStorage = makePixelStore()
        let featureFlagger = PrivacyConfig.MockFeatureFlagger(resolveCohortStub: nil, isAlreadyAssigned: false)
        let sut = makeManager(featureFlagger: featureFlagger, tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false), sharedPixelsStorage: sharedPixelStorage)
        sut.configureOnboardingFlow(from: nil)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test("iPad default-flow users report under the tailored-by-download-reason pixel", arguments: [true, false])
    func iPadDefaultFlowReportsTailoredPixel(isReturningUser: Bool) {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: PrivacyConfig.MockFeatureFlagger(),
            variantManager: makeVariantManager(isReturningUser: isReturningUser),
            isIphone: false,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )

        // WHEN
        sut.configureOnboardingFlow(from: nil)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test("Duck.ai flow users report duckAI pixel")
    func duckAIFlowUsersReportDuckAiPixel() {
        // GIVEN
        let sharedPixelStorage = makePixelStore()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: PrivacyConfig.MockFeatureFlagger(featuresStub: [FeatureFlag.onboardingDuckAIFlow.rawValue: true]),
            isIphone: true,
            tutorialSettings: tutorialSettings,
            sharedPixelsStorage: sharedPixelStorage
        )

        // WHEN
        sut.configureOnboardingFlow(from: URL(string: "ddgCPP://duckAI"))

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .duckAI)
        #expect(sharedPixelStorage.onboardingFlow == .duckAI)
    }

    // MARK: - Steps

    @Test("iPhone users start with just the intro and the Download Screen before a reason is chosen", arguments: [true, false])
    func iPhoneStartsWithDownloadReasonStep(isReturningUser: Bool) {
        // GIVEN
        let sut = makeManager(variantManager: makeVariantManager(isReturningUser: isReturningUser))

        // THEN
        #expect(sut.onboardingSteps == [.introDialog(isReturningUser: isReturningUser), .downloadReasonSelection])
    }

    @Test("iPhone rebuilds the full flow once a reason is persisted (resume)", arguments: OnboardingDownloadReason.allCases)
    func iPhoneRebuildsFullFlowAfterReason(_ reason: OnboardingDownloadReason) {
        // GIVEN
        let tutorialSettings = makeTutorialSettings()
        tutorialSettings.onboardingDownloadReason = reason
        let sut = makeManager(tutorialSettings: tutorialSettings)
        let expected: [OnboardingIntroStep] = [.introDialog(isReturningUser: false), .downloadReasonSelection] + OnboardingStepsHelper.expectedRemainingSteps(for: reason)

        // THEN
        #expect(sut.onboardingSteps == expected)
    }

    @Test("iPad users start with just the intro and the Download Screen before a reason is chosen", arguments: [true, false])
    func iPadStartsWithDownloadReasonStep(isReturningUser: Bool) {
        // GIVEN
        let sut = makeManager(isIphone: false, variantManager: makeVariantManager(isReturningUser: isReturningUser))

        // THEN
        #expect(sut.onboardingSteps == [.introDialog(isReturningUser: isReturningUser), .downloadReasonSelection])
    }

    @Test("iPad rebuilds the full flow without Address Bar Position and Add to Dock once a reason is persisted (resume)", arguments: OnboardingDownloadReason.allCases)
    func iPadRebuildsFullFlowAfterReason(_ reason: OnboardingDownloadReason) {
        // GIVEN
        let tutorialSettings = makeTutorialSettings()
        tutorialSettings.onboardingDownloadReason = reason
        let sut = makeManager(isIphone: false, tutorialSettings: tutorialSettings)
        let expected: [OnboardingIntroStep] = [.introDialog(isReturningUser: false), .downloadReasonSelection] + OnboardingStepsHelper.expectedRemainingSteps(for: reason, isIphone: false)

        // THEN
        #expect(sut.onboardingSteps == expected)
        #expect(!sut.onboardingSteps.contains(.addressBarPositionSelection))
        #expect(!sut.onboardingSteps.contains(.addToDockPromo))
    }

    @Test("selectDownloadReason persists the reason", arguments: OnboardingDownloadReason.allCases)
    func selectDownloadReasonPersistsReason(_ reason: OnboardingDownloadReason) {
        // GIVEN
        let tutorialSettings = makeTutorialSettings()
        let sut = makeManager(tutorialSettings: tutorialSettings)

        // WHEN
        _ = sut.selectDownloadReason(reason)

        // THEN
        #expect(tutorialSettings.onboardingDownloadReason == reason)
    }

    @Test(
        "selectDownloadReason returns the reason-tailored steps",
        arguments: OnboardingDownloadReason.allCases
    )
    func selectDownloadReasonReturnsTailoredSteps(_ reason: OnboardingDownloadReason) {
        // GIVEN
        let sut = makeManager()

        // WHEN
        let result = sut.selectDownloadReason(reason)

        // THEN
        #expect(result == OnboardingStepsHelper.expectedRemainingSteps(for: reason))
    }

    // MARK: - Add to Dock promo

    @Test("iPhone users who completed onboarding without a download reason have seen the Add to Dock promo")
    func iPhoneWithoutReasonHasSeenAddToDockPromo() {
        // GIVEN - e.g. a user who onboarded before the download-reason flow
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: true)
        let sut = makeManager(tutorialSettings: tutorialSettings)

        // THEN
        #expect(sut.userHasSeenAddToDockPromoDuringOnboarding)
    }

    @Test("iPhone users with a download reason have seen the Add to Dock promo", arguments: OnboardingDownloadReason.allCases)
    func iPhoneWithReasonHasSeenAddToDockPromo(_ reason: OnboardingDownloadReason) {
        // GIVEN
        let tutorialSettings = makeTutorialSettings()
        tutorialSettings.onboardingDownloadReason = reason
        let sut = makeManager(tutorialSettings: tutorialSettings)

        // THEN
        #expect(sut.userHasSeenAddToDockPromoDuringOnboarding)
    }

    @Test("iPhone Duck.ai flow users have seen the Add to Dock promo")
    func iPhoneDuckAIFlowHasSeenAddToDockPromo() {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = .duckAI
        let sut = makeManager(tutorialSettings: tutorialSettings)

        // THEN
        #expect(sut.userHasSeenAddToDockPromoDuringOnboarding)
    }

    @Test("iPad users have not seen the Add to Dock promo")
    func iPadHasNotSeenAddToDockPromo() {
        // GIVEN
        let sut = makeManager(isIphone: false)

        // THEN
        #expect(sut.userHasSeenAddToDockPromoDuringOnboarding == false)
    }

    // MARK: - currentDownloadReason

    @Test("Download Reason is nil before a reason is chosen")
    func currentDownloadReasonIsNilByDefault() {
        // GIVEN
        let sut = makeManager()

        // THEN
        #expect(sut.currentDownloadReason == nil)
    }

    @Test("Download Reason reflects the persisted reason", arguments: OnboardingDownloadReason.allCases)
    func currentDownloadReasonReflectsPersistedReason(_ reason: OnboardingDownloadReason) {
        // GIVEN
        let tutorialSettings = makeTutorialSettings()
        tutorialSettings.onboardingDownloadReason = reason
        let sut = makeManager(tutorialSettings: tutorialSettings)

        // THEN
        #expect(sut.currentDownloadReason == reason)
    }

    @Test("Download Reason stores value", arguments: OnboardingDownloadReason.allCases)
    func selectDownloadReasonUpdatesCurrentDownloadReason(_ reason: OnboardingDownloadReason) {
        // GIVEN
        let sut = makeManager()
        #expect(sut.currentDownloadReason == nil)

        // WHEN
        _ = sut.selectDownloadReason(reason)

        // THEN
        #expect(sut.currentDownloadReason == reason)
    }

    // MARK: - VPN experiment eligibility (new installers, iPhone, default flow, can buy the subscription with a free trial)

    @available(iOS 16, macOS 13, *)
    @Test("iPad users are not enrolled in the VPN experiment", .timeLimit(.minutes(1)))
    func iPadUsersAreNotEnrolled() {
        // GIVEN
        let featureFlagger = makeUnassignedFeatureFlagger()
        let sut = makeManager(featureFlagger: featureFlagger, isIphone: false)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Returning users are not enrolled in the VPN experiment", .timeLimit(.minutes(1)))
    func returningUsersAreNotEnrolled() {
        // GIVEN
        let featureFlagger = makeUnassignedFeatureFlagger()
        let sut = makeManager(featureFlagger: featureFlagger, variantManager: OnboardingManagerVariants.returningUserVariantManagerMock)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Duck.ai flow users are not enrolled in the VPN experiment", .timeLimit(.minutes(1)))
    func duckAIFlowUsersAreNotEnrolled() {
        // GIVEN
        let featureFlagger = makeUnassignedFeatureFlagger()
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = .duckAI
        let sut = makeManager(featureFlagger: featureFlagger, tutorialSettings: tutorialSettings)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Users whose purchase eligibility isn't known yet are not enrolled in the VPN experiment", .timeLimit(.minutes(1)))
    func usersWithUnknownPurchaseEligibilityAreNotEnrolled() {
        // GIVEN — no cached products and the App Store product fetch hasn't finished.
        let featureFlagger = makeUnassignedFeatureFlagger()
        let subscriptionManager = makeEligibleSubscriptionManager()
        subscriptionManager.hasAppStoreProductsAvailable = false
        subscriptionManager.hasResolvedAppStoreProducts = false
        let sut = makeManager(featureFlagger: featureFlagger, subscriptionManager: subscriptionManager)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Users who can't buy the subscription are not enrolled in the VPN experiment", .timeLimit(.minutes(1)))
    func usersNotEligibleToPurchaseAreNotEnrolled() {
        // GIVEN — the product fetch finished, but there's nothing to buy.
        let featureFlagger = makeUnassignedFeatureFlagger()
        let subscriptionManager = makeEligibleSubscriptionManager()
        subscriptionManager.hasAppStoreProductsAvailable = false
        let sut = makeManager(featureFlagger: featureFlagger, subscriptionManager: subscriptionManager)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Users who aren't eligible for the free trial are not enrolled in the VPN experiment", .timeLimit(.minutes(1)))
    func usersNotEligibleForFreeTrialAreNotEnrolled() {
        // GIVEN — they can buy, but this Apple ID has already used the trial (e.g. subscribed on another device).
        let featureFlagger = makeUnassignedFeatureFlagger()
        let subscriptionManager = makeEligibleSubscriptionManager()
        subscriptionManager.isEligibleForFreeTrialResult = false
        let sut = makeManager(featureFlagger: featureFlagger, subscriptionManager: subscriptionManager)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort == false)
    }

    // MARK: - VPN download reason

    @available(iOS 16, macOS 13, *)
    @Test(
        "Only the treatment cohort is offered the VPN download reason",
        .timeLimit(.minutes(1)),
        arguments: [(Cohort.treatment, true), (Cohort.control, false)]
    )
    func vpnReasonAvailabilityPerCohort(_ cohort: Cohort, expectedAvailability: Bool) {
        // GIVEN
        let sut = makeManager(featureFlagger: PrivacyConfig.MockFeatureFlagger(resolveCohortStub: cohort))

        // THEN
        #expect(sut.isVPNDownloadReasonAvailable == expectedAvailability)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Users not enrolled in the VPN experiment aren't offered the VPN download reason", .timeLimit(.minutes(1)))
    func vpnReasonUnavailableWhenNotEnrolled() {
        // GIVEN
        let sut = makeManager(featureFlagger: makeUnassignedFeatureFlagger())

        // THEN
        #expect(!sut.isVPNDownloadReasonAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The VPN download reason offers the VPN trial right after the comparison", .timeLimit(.minutes(1)))
    func vpnReasonOffersTrialAfterComparison() {
        // GIVEN
        let sut = makeManager()

        // WHEN
        let result = sut.selectDownloadReason(.vpn)

        // THEN
        #expect(result == [.setDefaultBrowser, .tryVPN, .tryVPNFollowUp, .searchExperienceSelection, .addressBarPositionSelection, .addToDockPromo, .appIconSelection, .duckAIQuerySelection])
        #expect(OnboardingIntroStep.tryVPN.resumeStep == .tryVPN)
        #expect(OnboardingIntroStep.tryVPN.countsTowardProgress(flow: .default))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The step after Try VPN has its own checkpoint and counts toward progress", .timeLimit(.minutes(1)))
    func tryVPNFollowUpHasCheckpointAndCounts() {
        #expect(OnboardingIntroStep.tryVPNFollowUp.resumeStep == .tryVPNFollowUp)
        #expect(OnboardingIntroStep.tryVPNFollowUp.countsTowardProgress(flow: .default))
    }

    // MARK: - Helpers

    private func makeVariantManager(isReturningUser: Bool) -> VariantManager {
        isReturningUser ? OnboardingManagerVariants.returningUserVariantManagerMock : OnboardingManagerVariants.newUserVariantManagerMock
    }

    private func makeTutorialSettings() -> MockTutorialSettings {
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        tutorialSettings.onboardingFlowType = .default
        return tutorialSettings
    }

    /// A flagger that would put the user in treatment if asked, so a missing `resolveCohort` call proves the guard held.
    private func makeUnassignedFeatureFlagger() -> PrivacyConfig.MockFeatureFlagger {
        PrivacyConfig.MockFeatureFlagger(resolveCohortStub: Cohort.treatment, isAlreadyAssigned: false)
    }

    private func makeManager(
        featureFlagger: FeatureFlagger = PrivacyConfig.MockFeatureFlagger(),
        isIphone: Bool = true,
        variantManager: VariantManager = OnboardingManagerVariants.newUserVariantManagerMock,
        tutorialSettings: MockTutorialSettings? = nil,
        subscriptionManager: SubscriptionManagerMock? = nil,
        sharedPixelsStorage: (any KeyedStoring<OnboardingSharedPixelsKeys>)? = nil
    ) -> OnboardingManager {
        let pixelStore: any KeyedStoring<OnboardingSharedPixelsKeys> = if let sharedPixelsStorage { sharedPixelsStorage } else { makePixelStore() }
        return OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: featureFlagger,
            variantManager: variantManager,
            isIphone: isIphone,
            tutorialSettings: tutorialSettings ?? makeTutorialSettings(),
            subscriptionManager: subscriptionManager ?? makeEligibleSubscriptionManager(),
            sharedPixelsStorage: pixelStore
        )
    }

    /// Purchase eligibility is known, and the user can buy the subscription with a free trial.
    private func makeEligibleSubscriptionManager() -> SubscriptionManagerMock {
        let subscriptionManager = SubscriptionManagerMock()
        subscriptionManager.hasAppStoreProductsAvailable = true
        subscriptionManager.hasResolvedAppStoreProducts = true
        subscriptionManager.isEligibleForFreeTrialResult = true
        return subscriptionManager
    }

    private func makePixelStore() -> any KeyedStoring<OnboardingSharedPixelsKeys> {
        InMemoryKeyValueStore().keyedStoring()
    }
}

@Suite("Onboarding - Duck.ai CPP download reason from install source")
struct OnboardingDuckAICPPDownloadReasonTests {

    private let cppURL = URL(string: "ddgCPP://duckAI")
    private let expectedCPPSteps = OnboardingStepsHelper.expectedRemainingSteps(for: .privateAIChat)

    // MARK: - Configure

    @Test("iPhone CPP install with the Duck.ai flow flag off stores the source and AI chat reason, and skips the Download Screen", arguments: [true, false])
    func iPhoneCPPFlagOffStoresReasonAndSkipsDownloadScreen(isReturningUser: Bool) {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sharedPixelStorage = makePixelStore()
        let sut = makeManager(enabledFlags: [], isIphone: true, isReturningUser: isReturningUser, tutorialSettings: tutorialSettings, sharedPixelsStorage: sharedPixelStorage)

        // WHEN
        sut.configureOnboardingFlow(from: cppURL)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(tutorialSettings.onboardingSource == .duckAICPP)
        #expect(tutorialSettings.onboardingDownloadReason == .privateAIChat)
        #expect(sut.currentDownloadReason == .privateAIChat)
        #expect(sut.onboardingSteps == [.introDialog(isReturningUser: isReturningUser)] + expectedCPPSteps)
        #expect(sharedPixelStorage.onboardingSource == .duckAICustomProductPage)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
        #expect(sharedPixelStorage.onboardingDownloadReasonVariant == .downloadReasonAIChat)
    }

    @Test("iPhone CPP install keeps the same steps after a relaunch")
    func iPhoneCPPKeepsStepsAfterRelaunch() {
        // GIVEN the flow was configured on first launch
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sharedPixelStorage = makePixelStore()
        makeManager(enabledFlags: [], isIphone: true, tutorialSettings: tutorialSettings, sharedPixelsStorage: sharedPixelStorage)
            .configureOnboardingFlow(from: cppURL)

        // WHEN the app relaunches with the same persisted state
        let relaunched = makeManager(enabledFlags: [], isIphone: true, tutorialSettings: tutorialSettings, sharedPixelsStorage: sharedPixelStorage)
        relaunched.configureOnboardingFlow(from: nil)

        // THEN
        #expect(relaunched.onboardingSteps == [.introDialog(isReturningUser: false)] + expectedCPPSteps)
        #expect(relaunched.currentDownloadReason == .privateAIChat)
    }

    @Test("iPad CPP install with the Duck.ai flow flag off stores the AI chat reason and skips the Download Screen")
    func iPadCPPFlagOffStoresReasonAndSkipsDownloadScreen() {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sharedPixelStorage = makePixelStore()
        let sut = makeManager(enabledFlags: [], isIphone: false, tutorialSettings: tutorialSettings, sharedPixelsStorage: sharedPixelStorage)

        // WHEN
        sut.configureOnboardingFlow(from: cppURL)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(tutorialSettings.onboardingSource == .duckAICPP)
        #expect(tutorialSettings.onboardingDownloadReason == .privateAIChat)
        #expect(sut.onboardingSteps == [.introDialog(isReturningUser: false)] + OnboardingStepsHelper.expectedRemainingSteps(for: .privateAIChat, isIphone: false))
        #expect(sharedPixelStorage.onboardingSource == .duckAICustomProductPage)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
        #expect(sharedPixelStorage.onboardingDownloadReasonVariant == .downloadReasonAIChat)
    }

    @Test(
        "iPhone organic install with the Duck.ai flow flag off still shows the Download Screen",
        arguments: [nil, URL(string: "ddgCPP://unknown-flow")]
    )
    func iPhoneOrganicFlagOffShowsDownloadScreen(url: URL?) {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sharedPixelStorage = makePixelStore()
        let sut = makeManager(enabledFlags: [], isIphone: true, tutorialSettings: tutorialSettings, sharedPixelsStorage: sharedPixelStorage)

        // WHEN
        sut.configureOnboardingFlow(from: url)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(tutorialSettings.onboardingSource == .default)
        #expect(tutorialSettings.onboardingDownloadReason == nil)
        #expect(sut.onboardingSteps == [.introDialog(isReturningUser: false), .downloadReasonSelection])
        #expect(sharedPixelStorage.onboardingDownloadReasonVariant == nil)
    }

    @Test("iPhone CPP install with the Duck.ai flow flag on keeps the Duck.ai flow")
    func iPhoneCPPFlagOnKeepsDuckAIFlow() {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sut = makeManager(enabledFlags: [.onboardingDuckAIFlow], isIphone: true, tutorialSettings: tutorialSettings)

        // WHEN
        sut.configureOnboardingFlow(from: cppURL)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .duckAI)
        #expect(tutorialSettings.onboardingSource == .duckAICPP)
        #expect(tutorialSettings.onboardingDownloadReason == nil)
        #expect(sut.onboardingSteps == [.introDialog(isReturningUser: false), .aiIntro, .duckAIQuerySelection, .interlude(.duckAI), .addToDockPromo, .setDefaultBrowser, .addressBarPositionSelection])
    }

    @Test("The Duck.ai flow flag changing after the flow is configured doesn't change the steps")
    func flagChangeAfterConfigureKeepsSteps() {
        // GIVEN configured with the flag off
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
        let sharedPixelStorage = makePixelStore()
        makeManager(enabledFlags: [], isIphone: true, tutorialSettings: tutorialSettings, sharedPixelsStorage: sharedPixelStorage)
            .configureOnboardingFlow(from: cppURL)

        // WHEN the flag turns on before the next launch
        let relaunched = makeManager(enabledFlags: [.onboardingDuckAIFlow], isIphone: true, tutorialSettings: tutorialSettings, sharedPixelsStorage: sharedPixelStorage)
        relaunched.configureOnboardingFlow(from: cppURL)

        // THEN
        #expect(tutorialSettings.onboardingFlowType == .default)
        #expect(relaunched.onboardingSteps == [.introDialog(isReturningUser: false)] + expectedCPPSteps)
    }

    // MARK: - VPN experiment

    @Test("iPhone CPP installs are never enrolled in the VPN download-reason experiment")
    func iPhoneCPPIsNotEnrolledInVPNExperiment() {
        // GIVEN a user who is otherwise eligible
        let featureFlagger = makeEligibleVPNFeatureFlagger()
        let sharedPixelStorage = makePixelStore()
        let sut = makeManager(featureFlagger: featureFlagger, isIphone: true, sharedPixelsStorage: sharedPixelStorage)
        sut.configureOnboardingFlow(from: cppURL)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort == false)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReason)
    }

    @Test("iPhone organic installs are still enrolled in the VPN download-reason experiment when eligible")
    func iPhoneOrganicIsEnrolledInVPNExperiment() {
        // GIVEN
        let featureFlagger = makeEligibleVPNFeatureFlagger()
        let sharedPixelStorage = makePixelStore()
        let sut = makeManager(featureFlagger: featureFlagger, isIphone: true, sharedPixelsStorage: sharedPixelStorage)
        sut.configureOnboardingFlow(from: nil)

        // WHEN
        sut.enrollInDownloadReasonVPNExperimentIfNeeded()

        // THEN
        #expect(featureFlagger.didCallResolveCohort)
        #expect(sharedPixelStorage.onboardingFlow == .tailoredByDownloadReasonVPN)
    }

    // MARK: - Helpers

    /// The Duck.ai flow flag is off, and the VPN experiment would put the user in treatment if asked.
    private func makeEligibleVPNFeatureFlagger() -> PrivacyConfig.MockFeatureFlagger {
        PrivacyConfig.MockFeatureFlagger(
            featuresStub: [FeatureFlag.onboardingDuckAIFlow.rawValue: false],
            resolveCohortStub: FeatureFlag.OnboardingVPNDownloadReasonExperimentCohort.treatment,
            isAlreadyAssigned: false
        )
    }

    @discardableResult
    private func makeManager(
        enabledFlags: [FeatureFlag] = [],
        featureFlagger: FeatureFlagger? = nil,
        isIphone: Bool,
        isReturningUser: Bool = false,
        tutorialSettings: MockTutorialSettings = MockTutorialSettings(hasSeenOnboarding: false),
        sharedPixelsStorage: (any KeyedStoring<OnboardingSharedPixelsKeys>)? = nil
    ) -> OnboardingManager {
        let subscriptionManager = SubscriptionManagerMock()
        subscriptionManager.hasAppStoreProductsAvailable = true
        subscriptionManager.hasResolvedAppStoreProducts = true
        subscriptionManager.isEligibleForFreeTrialResult = true
        let pixelStore: any KeyedStoring<OnboardingSharedPixelsKeys> = if let sharedPixelsStorage { sharedPixelsStorage } else { makePixelStore() }

        return OnboardingManager(
            appDefaults: AppSettingsMock(),
            featureFlagger: featureFlagger ?? MockFeatureFlagger(enabledFeatureFlags: enabledFlags),
            variantManager: isReturningUser ? OnboardingManagerVariants.returningUserVariantManagerMock : OnboardingManagerVariants.newUserVariantManagerMock,
            isIphone: isIphone,
            tutorialSettings: tutorialSettings,
            subscriptionManager: subscriptionManager,
            sharedPixelsStorage: pixelStore,
            onboardingResumeStepStore: InMemoryKeyValueStore().keyedStoring()
        )
    }

    private func makePixelStore() -> any KeyedStoring<OnboardingSharedPixelsKeys> {
        InMemoryKeyValueStore().keyedStoring()
    }
}
