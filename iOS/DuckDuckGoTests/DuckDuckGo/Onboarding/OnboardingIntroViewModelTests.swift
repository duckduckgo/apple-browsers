//
//  OnboardingIntroViewModelTests.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import AppStatistics
import Onboarding
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import PrivacyConfig
@_spi(Testing) import Subscription
import SetDefaultBrowserTestSupport
import SystemSettingsPiPTutorialTestSupport
import Testing
import XCTest
import FeatureFlags_iOS

private typealias Cohort = FeatureFlag.OnboardingReinstallerQuickSetupCohort

@testable import DuckDuckGo

@MainActor
final class OnboardingIntroViewModelTests: XCTestCase {
    private var defaultBrowserManagerMock: MockDefaultBrowserManager!
    private var contextualDaxDialogs: ContextualOnboardingLogicMock!
    private var pixelReporterMock: OnboardingPixelReporterMock!
    private var onboardingManagerMock: OnboardingManagerMock!
    private var systemSettingsPiPTutorialManager: MockSystemSettingsPiPTutorialManager!
    private var tutorialSettingsMock: MockTutorialSettings!
    private var appIconProvider: (() -> AppIcon)!
    private var addressBarPositionStore: AddressBarPositionStore!
    private var contentProviderMock: MockOnboardingIntroContentProvider!

    override func setUp() {
        super.setUp()
        defaultBrowserManagerMock = MockDefaultBrowserManager()
        contextualDaxDialogs = ContextualOnboardingLogicMock()
        pixelReporterMock = OnboardingPixelReporterMock()
        onboardingManagerMock = OnboardingManagerMock()
        systemSettingsPiPTutorialManager = MockSystemSettingsPiPTutorialManager()
        tutorialSettingsMock = MockTutorialSettings(hasSeenOnboarding: false)
        contentProviderMock = MockOnboardingIntroContentProvider()
        appIconProvider = { .defaultAppIcon }
        addressBarPositionStore = AddressBarPositionStore(.top)
    }

    override func tearDown() {
        defaultBrowserManagerMock = nil
        contextualDaxDialogs = nil
        pixelReporterMock = nil
        onboardingManagerMock = nil
        systemSettingsPiPTutorialManager = nil
        tutorialSettingsMock = nil
        appIconProvider = nil
        addressBarPositionStore = nil
        contentProviderMock = nil
        super.tearDown()
    }


    // MARK: - State + Actions

    func testWhenSubscribeToViewStateThenShouldSendLanding() {
        // GIVEN
        let sut = makeSUT()

        // WHEN
        let result = sut.state

        // THEN
        XCTAssertEqual(result, .landing(.mock))
    }

    func testWhenOnAppearIsCalledThenViewStateChangesToStartOnboardingDialog() {
        // GIVEN
        let sut = makeSUT()
        XCTAssertEqual(sut.state, .landing(.mock))

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .startOnboardingDialog(content: .mock, type: .default), step: .hidden)))
    }

    func testWhenSetDefaultBrowserActionIsCalled_ThenAskPiPManagerToPlayPipForSetDefault_AndMakeNextViewState() {
        // GIVEN
        let sut = makeSUT()
        XCTAssertFalse(systemSettingsPiPTutorialManager.didCallPlayPiPTutorialAndNavigateToDestination)
        XCTAssertNil(systemSettingsPiPTutorialManager.capturedDestination)

        // WHEN
        sut.setDefaultBrowserAction()

        // THEN
        XCTAssertTrue(systemSettingsPiPTutorialManager.didCallPlayPiPTutorialAndNavigateToDestination)
        XCTAssertEqual(systemSettingsPiPTutorialManager.capturedDestination, .defaultBrowser)
    }

    // MARK: Default Flow

    func testWhenRestoreActionProvided_PerformRestoreInvokesAction_AndDefersContextualDaxDialogsDismissal() {
        // GIVEN
        let restorePromptHandlerMock = MockRestorePromptHandler()
        let sut = makeSUT(
            currentOnboardingStep: .introDialog(isReturningUser: true),
            restorePromptHandler: restorePromptHandlerMock
        )
        XCTAssertFalse(restorePromptHandlerMock.didCallRestoreSyncAccount)
        XCTAssertFalse(contextualDaxDialogs.didCallDisableDaxDialogs)

        // WHEN
        sut.restoreSyncAccountAction()

        // THEN
        XCTAssertTrue(restorePromptHandlerMock.didCallRestoreSyncAccount)
        XCTAssertFalse(contextualDaxDialogs.didCallDisableDaxDialogs)
    }

    func testWhenRestoreActionProvided_AndOnboardingCompletes_ThenDisablesContextualDaxDialogs() {
        // GIVEN
        let restorePromptHandlerMock = MockRestorePromptHandler()
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let sut = makeSUT(
            currentOnboardingStep: .duckAIQuerySelection,
            restorePromptHandler: restorePromptHandlerMock
        )
        sut.restoreSyncAccountAction()
        XCTAssertFalse(contextualDaxDialogs.didCallDisableDaxDialogs)

        // WHEN
        sut.selectDuckAIQueryAction(selection: .search)

        // THEN
        XCTAssertTrue(contextualDaxDialogs.didCallDisableDaxDialogs)
    }

    func testWhenOnboardingCompletes_AndRestoreActionNotInvoked_ThenDoesNotDisableContextualDaxDialogs() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .duckAIQuerySelection)
        var didComplete = false
        sut.onCompletingOnboardingIntro = { didComplete = true }
        XCTAssertFalse(contextualDaxDialogs.didCallDisableDaxDialogs)

        // WHEN
        sut.selectDuckAIQueryAction(selection: .search)

        // THEN
        XCTAssertTrue(didComplete)
        XCTAssertFalse(contextualDaxDialogs.didCallDisableDaxDialogs)
    }

    func testWhenReturningUserAndRestorePromptEligibilityIsTrueThenShowsRestorePrompt() {
        // GIVEN
        let restorePromptHandlerMock = MockRestorePromptHandler()
        restorePromptHandlerMock.isEligibleForRestorePromptValue = true
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let sut = makeSUT(
            currentOnboardingStep: .introDialog(isReturningUser: true),
            restorePromptHandler: restorePromptHandlerMock
        )

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .startOnboardingDialog(content: .mock, type: .restoreData), step: .hidden)))
    }

    func testWhenReturningUserAndRestorePromptEligibilityIsTrue_AndIsDuckAIFlow_ThenDoesNotShowRestorePrompt() {
        // GIVEN
        let restorePromptHandlerMock = MockRestorePromptHandler()
        restorePromptHandlerMock.isEligibleForRestorePromptValue = true
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: true)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(
            currentOnboardingStep: .introDialog(isReturningUser: true),
            restorePromptHandler: restorePromptHandlerMock
        )

        // WHEN
        sut.onAppear()

        // THEN - restore prompt is suppressed in the Duck.ai tailored flow even when the user is eligible
        XCTAssertEqual(sut.state, .onboarding(.init(type: .startOnboardingDialog(content: .mock, type: .skipTutorial), step: .hidden)))
    }

    func testWhenReturningUserAndRestorePromptEligibilityIsFalseThenDoesNotShowRestorePrompt() {
        // GIVEN
        let restorePromptHandlerMock = MockRestorePromptHandler()
        restorePromptHandlerMock.isEligibleForRestorePromptValue = false
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let sut = makeSUT(
            currentOnboardingStep: .introDialog(isReturningUser: true),
            restorePromptHandler: restorePromptHandlerMock
        )

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .startOnboardingDialog(content: .mock, type: .skipTutorial), step: .hidden)))
    }

    func testWhenUserIsNotReturningAndRestorePromptEligibilityIsTrueThenDoesNotShowRestorePrompt() {
        // GIVEN
        let restorePromptHandlerMock = MockRestorePromptHandler()
        restorePromptHandlerMock.isEligibleForRestorePromptValue = true
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(
            currentOnboardingStep: .introDialog(isReturningUser: false),
            restorePromptHandler: restorePromptHandlerMock
        )

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .startOnboardingDialog(content: .mock, type: .default), step: .hidden)))
    }

    func testWhenOnAppearIsCalled_AndIsNewUser_ThenViewStateChangesToStartOnboardingDialogAndProgressIsHidden() throws {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let currentStep = try XCTUnwrap(onboardingManagerMock.onboardingSteps.first)
        let sut = makeSUT(currentOnboardingStep: currentStep)
        XCTAssertEqual(sut.state, .landing(.mock))

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .startOnboardingDialog(content: .mock, type: .default), step: .hidden)))
    }

    func testWhenOnAppearIsCalled_AndIsReturningUser_ThenViewStateChangesToStartOnboardingDialogAndProgressIsHidden() throws {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let currentStep = try XCTUnwrap(onboardingManagerMock.onboardingSteps.first)
        let sut = makeSUT(currentOnboardingStep: currentStep)
        XCTAssertEqual(sut.state, .landing(.mock))

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .startOnboardingDialog(content: .mock, type: .skipTutorial), step: .hidden)))
    }

    func testWhenConfirmSkipOnboarding_ThenDismissOnboardingAndDisableDaxDialogs() throws {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let currentStep = try XCTUnwrap(onboardingManagerMock.onboardingSteps.first)
        let sut = makeSUT(currentOnboardingStep: currentStep)
        var didCallDismissOnboarding = false
        sut.onCompletingOnboardingIntro = {
            didCallDismissOnboarding = true
        }
        XCTAssertFalse(contextualDaxDialogs.didCallDisableDaxDialogs)
        XCTAssertFalse(didCallDismissOnboarding)

        // WHEN
        sut.confirmSkipOnboardingAction()

        XCTAssertTrue(contextualDaxDialogs.didCallDisableDaxDialogs)
        XCTAssertTrue(didCallDismissOnboarding)
    }

    func testWhenCancelSetDefaultBrowserActionIsCalledThenSkippedPixelFiresAndFlowAdvances() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .setDefaultBrowser)

        // WHEN
        sut.cancelSetDefaultBrowserAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureSetDefaultBrowserSkipped)
        XCTAssertEqual(sut.state, .onboarding(.init(type: .chooseSearchExperienceDialog(content: .mock), step: .init(currentStep: 2, totalSteps: 5))))
    }

    func testDefaultFlowOnIPhoneShowsEachStepWithItsProgress() {
        // GIVEN an iPhone user on the Download Screen
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)
        onboardingManagerMock.stubbedRemainingSteps = OnboardingStepsHelper.expectedRemainingSteps(for: .browserPrivately, isIphone: true)
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection)
        var didComplete = false
        sut.onCompletingOnboardingIntro = { didComplete = true }

        // WHEN / THEN
        sut.selectDownloadReasonAction(.browserPrivately)
        XCTAssertEqual(sut.state, .onboarding(.init(type: .setDefaultBrowserDialog(content: .mockBrowser), step: .init(currentStep: 1, totalSteps: 5))))

        sut.setDefaultBrowserAction()
        XCTAssertEqual(sut.state, .onboarding(.init(type: .chooseSearchExperienceDialog(content: .mock), step: .init(currentStep: 2, totalSteps: 5))))

        sut.selectSearchExperienceAction()
        XCTAssertEqual(sut.state, .onboarding(.init(type: .chooseAddressBarPositionDialog(content: .mock), step: .init(currentStep: 3, totalSteps: 5))))

        sut.selectAddressBarPositionAction()
        XCTAssertEqual(sut.state, .onboarding(.init(type: .addToDockPromoDialog(content: .mock), step: .init(currentStep: 4, totalSteps: 5))))

        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)
        XCTAssertEqual(sut.state, .onboarding(.init(type: .chooseAppIconDialog(content: .mock), step: .init(currentStep: 5, totalSteps: 5))))

        // The default flow hides the step counter on the Duck.ai query screen.
        sut.appIconPickerContinueAction()
        XCTAssertEqual(sut.state, .onboarding(.init(type: .duckAIQueryDialog(content: .mock), step: .hidden)))

        sut.selectDuckAIQueryAction(selection: .search)
        XCTAssertTrue(didComplete)
    }

    func testDefaultFlowOnIPadShowsEachStepWithItsProgress() {
        // GIVEN an iPad user on the Download Screen
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)
        onboardingManagerMock.stubbedRemainingSteps = OnboardingStepsHelper.expectedRemainingSteps(for: .browserPrivately, isIphone: false)
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection)
        var didComplete = false
        sut.onCompletingOnboardingIntro = { didComplete = true }

        // WHEN / THEN - no Address Bar Position or Add to Dock on iPad
        sut.selectDownloadReasonAction(.browserPrivately)
        XCTAssertEqual(sut.state, .onboarding(.init(type: .setDefaultBrowserDialog(content: .mockBrowser), step: .init(currentStep: 1, totalSteps: 3))))

        sut.setDefaultBrowserAction()
        XCTAssertEqual(sut.state, .onboarding(.init(type: .chooseSearchExperienceDialog(content: .mock), step: .init(currentStep: 2, totalSteps: 3))))

        sut.selectSearchExperienceAction()
        XCTAssertEqual(sut.state, .onboarding(.init(type: .chooseAppIconDialog(content: .mock), step: .init(currentStep: 3, totalSteps: 3))))

        sut.appIconPickerContinueAction()
        XCTAssertEqual(sut.state, .onboarding(.init(type: .duckAIQueryDialog(content: .mock), step: .hidden)))

        sut.selectDuckAIQueryAction(selection: .search)
        XCTAssertTrue(didComplete)
    }

    // MARK: Duck.ai Flow

    func testWhenStartOnboardingActionIsCalled_AndIsDuckAIFlow_ThenViewStateChangesToAIComparisonDialogAndProgressIs1Of5() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT()
        XCTAssertEqual(sut.state, .landing(.mock))

        // WHEN
        sut.startOnboardingAction()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .aiIntroDialog(content: .mockAI), step: .init(currentStep: 1, totalSteps: 5))))
    }

    func testWhenAIComparisonActionIsCalled_AndIsDuckAIFlow_ThenViewStateChangesToDuckAIQuerySelectionDialogAndProgressIs2Of5() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .aiIntro)

        // WHEN
        sut.aiIntroAction()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .duckAIQueryDialog(content: .mock), step: .init(currentStep: 2, totalSteps: 5))))
    }

    func testWhenSelectDuckAIQueryActionIsCalled_AndIsDuckAIFlow_ThenFiresInterludeCallbackAndDoesNotMutateState() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .duckAIQuerySelection)
        let stateBeforeAction = sut.state
        var didFireInterludeCallback = false
        var capturedInterlude: OnboardingIntroStep.Interlude?
        sut.onOnboardingInterlude = { interlude in
            didFireInterludeCallback = true
            capturedInterlude = interlude
        }

        // WHEN
        sut.selectDuckAIQueryAction(selection: .duckAI)

        // THEN
        XCTAssertTrue(didFireInterludeCallback)
        XCTAssertEqual(capturedInterlude, .duckAI)
        // The interlude step doesn't render
        XCTAssertEqual(sut.state, stateBeforeAction)
    }

    func testWhenResumeOnboardingFromInterludeIsCalled_AndIsDuckAIFlow_ThenViewStateChangesToAddToDockPromoDialogAndProgressIs3Of5() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .interlude(.duckAI))

        // WHEN
        sut.resumeOnboardingFromInterlude()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .addToDockPromoDialog(content: .mock), step: .init(currentStep: 3, totalSteps: 5))))
    }

    func testWhenAddToDockContinueActionIsCalled_AndIsDuckAIFlow_ThenViewStateChangesToBrowsersComparisonDialogAndProgressIs4Of5() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .addToDockPromo)

        // WHEN
        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .setDefaultBrowserDialog(content: .mockBrowser), step: .init(currentStep: 4, totalSteps: 5))))
    }

    func testWhenSetDefaultBrowserActionIsCalled_AndIsDuckAIFlow_ThenViewStateChangesToChooseAddressBarPositionDialogAndProgressIs5Of5() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .setDefaultBrowser)

        // WHEN
        sut.setDefaultBrowserAction()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .chooseAddressBarPositionDialog(content: .mock), step: .init(currentStep: 5, totalSteps: 5))))
    }

    func testWhenCancelSetDefaultBrowserActionIsCalled_AndIsDuckAIFlow_ThenViewStateChangesToChooseAddressBarPositionDialogAndProgressIs5Of5() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .setDefaultBrowser)

        // WHEN
        sut.cancelSetDefaultBrowserAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureSetDefaultBrowserSkipped)
        XCTAssertEqual(sut.state, .onboarding(.init(type: .chooseAddressBarPositionDialog(content: .mock), step: .init(currentStep: 5, totalSteps: 5))))
    }

    func testWhenSelectAddressBarPositionActionIsCalled_AndIsDuckAIFlow_ThenOnCompletingOnboardingIntroIsCalled() {
        // GIVEN
        var didCallOnCompletingOnboardingIntro = false
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .addressBarPositionSelection)
        sut.onCompletingOnboardingIntro = {
            didCallOnCompletingOnboardingIntro = true
        }
        XCTAssertFalse(didCallOnCompletingOnboardingIntro)

        // WHEN
        sut.selectAddressBarPositionAction()

        // THEN
        XCTAssertTrue(didCallOnCompletingOnboardingIntro)
    }

    // MARK: - Pixels

    func testWhenOnAppearIsCalledThenPixelReporterMeasureOnboardingIntroImpression() {
        // GIVEN
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureOnboardingIntroImpression)

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureOnboardingIntroImpression)
    }

    func testWhenSelectDownloadReasonActionIsCalledThenPixelReporterMeasureBrowserComparisonImpression() {
        // GIVEN
        onboardingManagerMock.stubbedRemainingSteps = OnboardingStepsHelper.expectedRemainingSteps(for: .browserPrivately)
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection)
        XCTAssertFalse(pixelReporterMock.didCallMeasureSetDefaultBrowserImpression)

        // WHEN
        sut.selectDownloadReasonAction(.browserPrivately)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureSetDefaultBrowserImpression)
    }

    func testWhenSetDefaultBrowserActionThenPixelReporterMeasureChooseBrowserCTAAction() {
        // GIVEN
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureChooseBrowserCTAAction)

        // WHEN
        sut.setDefaultBrowserAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureChooseBrowserCTAAction)
    }

    func testWhenAppIconScreenPresentedThenPixelReporterMeasureAppIconImpression() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .addToDockPromo)
        XCTAssertFalse(pixelReporterMock.didCallMeasureChooseAppIconImpression)

        // WHEN
        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureChooseAppIconImpression)
    }

    func testWhenAppIconPickerContinueActionIsCalledAndIconIsCustomColorThenPixelReporterMeasureAppIconColor() {
        // GIVEN
        appIconProvider = { .purple }
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureChooseAppIconColor)

        // WHEN
        sut.appIconPickerContinueAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureChooseAppIconColor)
        XCTAssertEqual(pixelReporterMock.didCaptureAppIconColorSelection, .purple)
    }

    func testWhenAppIconPickerContinueActionIsCalledAndIconIsDefaultColorThenPixelReporterMeasureAppIconColor() {
        // GIVEN
        appIconProvider = { .defaultAppIcon }
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureChooseAppIconColor)

        // WHEN
        sut.appIconPickerContinueAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureChooseAppIconColor)
        XCTAssertEqual(pixelReporterMock.didCaptureAppIconColorSelection, .red)
    }

    func testWhenStateChangesToChooseAddressBarPositionThenPixelReporterMeasureAddressBarSelectionImpression() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .searchExperienceSelection)
        XCTAssertFalse(pixelReporterMock.didCallMeasureAddressBarPositionSelectionImpression)

        // WHEN
        sut.selectSearchExperienceAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAddressBarPositionSelectionImpression)
    }

    func testWhenSelectAddressBarPositionActionIsCalledAndAddressBarPositionIsBottomThenPixelReporterMeasureChooseAddressBarPosition() {
        // GIVEN
        addressBarPositionStore.currentAddressBarPosition = .bottom
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureChooseAddressBarPosition)

        // WHEN
        sut.selectAddressBarPositionAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureChooseAddressBarPosition)
        XCTAssertEqual(pixelReporterMock.didCaptureAddressBarPositionSelection, .bottom)
    }

    func testWhenSelectAddressBarPositionActionIsCalledAndAddressBarPositionIsTopThenPixelReporterMeasureChooseAddressBarPosition() {
        // GIVEN
        addressBarPositionStore.currentAddressBarPosition = .top
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureChooseAddressBarPosition)

        // WHEN
        sut.selectAddressBarPositionAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureChooseAddressBarPosition)
        XCTAssertEqual(pixelReporterMock.didCaptureAddressBarPositionSelection, .top)
    }

    // MARK: - Pixels Skip Onboarding

    func testWhenSkipOnboardingActionIsCalledThenPixelReporterMeasureSkipOnboardingCTA() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true))
        XCTAssertFalse(pixelReporterMock.didCallMeasureSkipOnboardingCTAAction)

        // WHEN
        sut.skipOnboardingAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureSkipOnboardingCTAAction)
    }

    func testWhenConfirmSkipOnboardingActionIsCalledThenPixelReporterMeasureConfirmSkipOnboardingCTA() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true))
        XCTAssertFalse(pixelReporterMock.didCallMeasureConfirmSkipOnboardingCTAAction)

        // WHEN
        sut.confirmSkipOnboardingAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureConfirmSkipOnboardingCTAAction)
    }

    func testWhenConfirmSkipOnboardingActionIsCalledThenAIChatSearchInputChoiceIsStoredAsEnabled() {
        // GIVEN
        let mockSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true), onboardingSearchExperienceProvider: mockSearchExperienceProvider)
        XCTAssertFalse(mockSearchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoiceCalled)
        
        // WHEN
        sut.confirmSkipOnboardingAction()
        
        // THEN
        XCTAssertTrue(mockSearchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoiceCalled)
        XCTAssertEqual(mockSearchExperienceProvider.lastStoredValue, true)
    }

    func testWhenOpenAIChatFromOnboardingIsCalledThenDidStartAIChatDuringOnboardingIsStoredAsTrue() {
        // GIVEN
        let mockSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true), onboardingSearchExperienceProvider: mockSearchExperienceProvider)
        XCTAssertFalse(mockSearchExperienceProvider.didStartAIChatDuringOnboarding)

        // WHEN
        sut.openAIChatFromOnboarding(prompt: "test", autoSend: false)

        // THEN
        XCTAssertTrue(mockSearchExperienceProvider.didStartAIChatDuringOnboarding)
    }

    func testWhenOpenAIChatFromOnboardingIsCalledThenItPassesTheModelPickedInOnboarding() {
        // GIVEN
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.setAIChatModel(OnboardingAIModel(id: "claude-x", name: "Claude"))
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true), personalizationManager: personalizationManager)
        var receivedModelId: String?
        sut.onOpenAIChatFromOnboarding = { _, _, modelId in receivedModelId = modelId }

        // WHEN
        sut.openAIChatFromOnboarding(prompt: "test", autoSend: true)

        // THEN
        XCTAssertEqual(receivedModelId, "claude-x")
    }

    func testWhenOpenAIChatFromOnboardingIsCalledWithoutAPickedModelThenItPassesNoModel() {
        // GIVEN
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true))
        var receivedModelId: String? = "unexpected"
        sut.onOpenAIChatFromOnboarding = { _, _, modelId in receivedModelId = modelId }

        // WHEN
        sut.openAIChatFromOnboarding(prompt: "test", autoSend: true)

        // THEN
        XCTAssertNil(receivedModelId)
    }

    func testWhenSearchFromOnboardingIsCalledThenDidStartAIChatDuringOnboardingRemainsFalse() {
        // GIVEN
        let mockSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true), onboardingSearchExperienceProvider: mockSearchExperienceProvider)

        // WHEN
        sut.searchFromOnboarding(query: "test")

        // THEN
        XCTAssertFalse(mockSearchExperienceProvider.didStartAIChatDuringOnboarding)
    }

    func testWhenConfirmSkipOnboardingActionIsCalledThenHasSkippedOnboardingIsSetToTrue() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true))
        XCTAssertFalse(tutorialSettingsMock.hasSkippedOnboarding)

        // WHEN
        sut.confirmSkipOnboardingAction()

        // THEN
        XCTAssertTrue(tutorialSettingsMock.hasSkippedOnboarding)
    }

    func testWhenStartOnboardingActionResumingTrueIsCalledThenPixelReporterMeasureResumeOnboardingCTA() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: true))
        XCTAssertFalse(pixelReporterMock.didCallMeasureResumeOnboardingCTAAction)

        // WHEN
        sut.startOnboardingAction(isResumingOnboarding: true)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureResumeOnboardingCTAAction)
    }

    func testWhenStartOnboardingActionResumingFalseIsCalledThenPixelReporterMeasureStartOnboardingCTA() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: false))
        XCTAssertFalse(pixelReporterMock.didCallMeasureStartOnboardingCTAAction)

        // WHEN
        sut.startOnboardingAction(isResumingOnboarding: false)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureStartOnboardingCTAAction)
    }

    // MARK: - Pixel Add To Dock

    func testWhenStateChangesToAddToDockPromoThenPixelReporterMeasureAddToDockPromoImpression() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .addressBarPositionSelection)
        XCTAssertFalse(pixelReporterMock.didCallMeasureAddToDockPromoImpression)

        // WHEN
        sut.selectAddressBarPositionAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAddToDockPromoImpression)
    }

    func testWhenAddToDockShowTutorialActionIsCalledThenPixelReporterMeasureAddToDockPromoShowTutorialCTA() {
        // GIVEN
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureAddToDockPromoShowTutorialCTAAction)

        // WHEN
        sut.addToDockShowTutorialAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAddToDockPromoShowTutorialCTAAction)
    }

    func testWhenAddToDockContinueActionIsCalledAndIsShowingFromAddToDockTutorialIsTrueThenPixelReporterMeasureAddToDockTutorialDismissCTA() {
        // GIVEN
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureAddToDockTutorialDismissCTAAction)

        // WHEN
        sut.addToDockContinueAction(isShowingAddToDockTutorial: true)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAddToDockTutorialDismissCTAAction)
    }

    func testWhenAddToDockContinueActionIsCalledAndIsShowingFromAddToDockTutorialIsFalseThenPixelReporterMeasureAddToDockTutorialDismissCTA() {
        // GIVEN
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureAddToDockPromoDismissCTAAction)

        // WHEN
        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAddToDockPromoDismissCTAAction)
    }

    // MARK: - Search Experience Selection

    func testWhenStateChangesToChooseSearchExperienceThenPixelReporterMeasureSearchExperienceSelectionImpression() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .setDefaultBrowser)
        XCTAssertFalse(pixelReporterMock.didCallMeasureSearchExperienceSelectionImpression)

        // WHEN
        sut.setDefaultBrowserAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureSearchExperienceSelectionImpression)
    }

    func testWhenSelectSearchExperienceActionIsCalledAndAIChatIsEnabledThenPixelReporterMeasureChooseAIChat() {
        // GIVEN
        let mockSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
        mockSearchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding = true
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .searchExperienceSelection, onboardingSearchExperienceProvider: mockSearchExperienceProvider)
        XCTAssertFalse(pixelReporterMock.didCallMeasureChooseAIChat)

        // WHEN
        sut.selectSearchExperienceAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureChooseAIChat)
    }

    func testWhenSelectSearchExperienceActionIsCalledAndAIChatIsDisabledThenPixelReporterMeasureChooseSearchOnly() {
        // GIVEN
        let mockSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
        mockSearchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding = false
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .searchExperienceSelection, onboardingSearchExperienceProvider: mockSearchExperienceProvider)
        XCTAssertFalse(pixelReporterMock.didCallMeasureChooseSearchOnly)

        // WHEN
        sut.selectSearchExperienceAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureChooseSearchOnly)
    }

    // MARK: - Duck.ai Query Selection Step Tests

    func testWhenDefaultFlowAndSelectingAIChatThenQuerySelectionStepIsAlwaysInserted() {
        // Real default flows already contain the query step, so this flow leaves it out to test the insert.
        // GIVEN
        let mockSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
        mockSearchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding = true
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .searchExperienceSelection]
        let sut = makeSUT(currentOnboardingStep: .searchExperienceSelection,
                          onboardingSearchExperienceProvider: mockSearchExperienceProvider)

        // WHEN
        sut.onAppear()
        sut.selectSearchExperienceAction()

        // THEN: the query selection step is inserted (its mode/toggle are covered in OnboardingIntroContentProviderTests).
        if case .duckAIQueryDialog = sut.state.intro?.type {
            // OK
        } else {
            XCTFail("Expected duckAIQueryDialog, got \(String(describing: sut.state.intro?.type))")
        }
    }

    func testWhenSelectingSearchOnlyThenQuerySelectionStepIsNotInserted() {
        // GIVEN
        let mockSearchExperienceProvider = MockOnboardingSearchExperienceProvider()
        mockSearchExperienceProvider.didEnableAIChatSearchInputDuringOnboarding = false
        // A flow without the query step.
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .searchExperienceSelection]
        let sut = makeSUT(currentOnboardingStep: .searchExperienceSelection,
                          onboardingSearchExperienceProvider: mockSearchExperienceProvider)
        var didComplete = false
        sut.onCompletingOnboardingIntro = { didComplete = true }

        // WHEN
        sut.onAppear()
        sut.selectSearchExperienceAction()

        // THEN: search-only path skips the step → onboarding completes immediately
        XCTAssertTrue(didComplete)
    }

    // MARK: Pixels

    func testWhenSelectDuckAIQueryChooseDuckAIThenCorrectPixelFires() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.duckAIQuerySelection]
        let sut = makeSUT(currentOnboardingStep: .duckAIQuerySelection)
        XCTAssertFalse(pixelReporterMock.didCallMeasureDuckAIQueryChooseAIChat)

        // WHEN
        sut.selectDuckAIQueryAction(selection: .duckAI)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureDuckAIQueryChooseAIChat)
        XCTAssertFalse(pixelReporterMock.didCallMeasureDuckAIQueryChooseSearchOnly)
    }

    func testWhenSelectDuckAIQueryChooseSearchThenCorrectPixelFires() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.duckAIQuerySelection]
        let sut = makeSUT(currentOnboardingStep: .duckAIQuerySelection)
        XCTAssertFalse(pixelReporterMock.didCallMeasureDuckAIQueryChooseSearchOnly)

        // WHEN
        sut.selectDuckAIQueryAction(selection: .search)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureDuckAIQueryChooseSearchOnly)
        XCTAssertFalse(pixelReporterMock.didCallMeasureDuckAIQueryChooseAIChat)
    }

    func testWhenStateChangesToDuckAIQuerySelectionDialogThenImpressionPixelFires() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .appIconSelection)
        XCTAssertFalse(pixelReporterMock.didCallMeasureDuckAIQuerySelectionImpression)

        // WHEN
        sut.appIconPickerContinueAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureDuckAIQuerySelectionImpression)
    }

    func testWhenStateChangesToAiComparisonDialogThenImpressionPixelFires() {
        // GIVEN: Duck.ai tailored flow places AI Comparison immediately after the intro step.
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT()
        XCTAssertFalse(pixelReporterMock.didCallMeasureAiIntroImpression)

        // WHEN: advancing into the AI Comparison step.
        sut.startOnboardingAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAiIntroImpression)
    }

    func testWhenAiComparisonActionIsCalledThenCTAPixelFires() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .aiIntro)
        XCTAssertFalse(pixelReporterMock.didCallMeasureAiIntroCTAAction)

        // WHEN
        sut.aiIntroAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAiIntroCTAAction)
    }

}

// MARK: - Onboarding resume step persistence and restoration

extension OnboardingIntroViewModelTests {

    // Helpers to read/write the resume step directly on the raw store,
    // avoiding parameterised-existential type inference issues on iOS 15 targets.
    private func resumeStepRawValue(in store: MockKeyValueStore) -> String? {
        store.object(forKey: OnboardingStorageKeys.resumeStep.rawValue) as? String
    }

    private func setResumeStep(_ step: OnboardingResumeStep, in store: MockKeyValueStore) {
        store.set(step.rawValue, forKey: OnboardingStorageKeys.resumeStep.rawValue)
    }

    // MARK: Persist

    func testWhenAdvancingToBrowserComparisonThenResumeStepIsPersisted() {
        let store = MockKeyValueStore()
        onboardingManagerMock.stubbedRemainingSteps = OnboardingStepsHelper.expectedRemainingSteps(for: .browserPrivately)
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection, resumeStepStore: store)
        sut.onAppear()
        sut.selectDownloadReasonAction(.browserPrivately)
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.setDefaultBrowser.rawValue)
    }

    func testWhenAdvancingToAIComparisonThenResumeStepIsPersisted() {
        let store = MockKeyValueStore()
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        sut.startOnboardingAction()
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.aiIntro.rawValue)
    }

    func testWhenAdvancingToAddToDockPromoThenResumeStepIsPersisted() {
        let store = MockKeyValueStore()
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .addressBarPositionSelection, resumeStepStore: store)
        sut.onAppear()
        sut.selectAddressBarPositionAction()
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.addToDockPromo.rawValue)
    }

    func testWhenAdvancingToAppIconSelectionThenResumeStepIsPersisted() {
        let store = MockKeyValueStore()
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .addToDockPromo, resumeStepStore: store)
        sut.onAppear()
        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.appIconSelection.rawValue)
    }

    func testWhenAdvancingToAddressBarPositionSelectionThenResumeStepIsPersisted() {
        let store = MockKeyValueStore()
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .searchExperienceSelection, resumeStepStore: store)
        sut.onAppear()
        sut.selectSearchExperienceAction()
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.addressBarPositionSelection.rawValue)
    }

    func testWhenAdvancingToSearchExperienceSelectionThenResumeStepIsPersisted() {
        let store = MockKeyValueStore()
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .setDefaultBrowser, resumeStepStore: store)
        sut.onAppear()
        sut.setDefaultBrowserAction()
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.searchExperienceSelection.rawValue)
    }

    func testWhenAdvancingToInterludeDuckAIThenResumeStepIsPersistedAsInterludeDuckAI() {
        let store = MockKeyValueStore()
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .duckAIQuerySelection, resumeStepStore: store)
        sut.onAppear()
        sut.selectDuckAIQueryAction(selection: .duckAI)
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.interludeDuckAI.rawValue)
    }

    // MARK: Restore

    func testWhenResumeStepIsBrowserComparisonThenOnAppearShowsBrowserComparison() {
        let store = MockKeyValueStore()
        setResumeStep(.setDefaultBrowser, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        XCTAssertEqual(sut.state.intro?.type, .setDefaultBrowserDialog(content: .mockBrowser))
    }

    func testWhenResumeStepIsAIComparisonThenOnAppearShowsAIComparison() {
        let store = MockKeyValueStore()
        setResumeStep(.aiIntro, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        XCTAssertEqual(sut.state.intro?.type, .aiIntroDialog(content: .mockAI))
    }

    func testWhenResumeStepIsAddToDockPromoThenOnAppearShowsAddToDock() {
        let store = MockKeyValueStore()
        setResumeStep(.addToDockPromo, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        XCTAssertEqual(sut.state.intro?.type, .addToDockPromoDialog(content: .mock))
    }

    func testWhenResumeStepIsAppIconSelectionThenOnAppearShowsAppIconPicker() {
        let store = MockKeyValueStore()
        setResumeStep(.appIconSelection, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        XCTAssertEqual(sut.state.intro?.type, .chooseAppIconDialog(content: .mock))
    }

    func testWhenResumeStepIsAddressBarPositionSelectionThenOnAppearShowsAddressBarPicker() {
        let store = MockKeyValueStore()
        setResumeStep(.addressBarPositionSelection, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        XCTAssertEqual(sut.state.intro?.type, .chooseAddressBarPositionDialog(content: .mock))
    }

    func testWhenResumeStepIsSearchExperienceSelectionThenOnAppearShowsSearchExperience() {
        let store = MockKeyValueStore()
        setResumeStep(.searchExperienceSelection, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        XCTAssertEqual(sut.state.intro?.type, .chooseSearchExperienceDialog(content: .mock))
    }

    func testWhenResumeStepIsTryVPNThenOnAppearShowsTryVPN() {
        let store = MockKeyValueStore()
        setResumeStep(.tryVPN, in: store)
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection] + OnboardingStepsHelper.expectedRemainingSteps(for: .vpn)
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        XCTAssertEqual(sut.state.intro?.type, .tryVPNDialog(content: .mock))
    }

    func testWhenResumeStepIsNotInCurrentFlowThenStoreIsClearedAndOnboardingStartsFromBeginning() {
        // addToDockPromo is not in the iPad flow
        let store = MockKeyValueStore()
        setResumeStep(.addToDockPromo, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isIphone: false)
        _ = makeSUT(resumeStepStore: store)
        XCTAssertNil(resumeStepRawValue(in: store))
    }

    func testWhenResumeStepIsNoLongerARecognisedStep_ThenOnboardingStartsFromBeginningAndNextStepOverwritesIt() {
        // A checkpoint saved by an older build for a step that has since been removed (the search privacy settings step)
        let store = MockKeyValueStore()
        store.set("searchPrivacySettingsSelection", forKey: OnboardingStorageKeys.resumeStep.rawValue)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)
        let sut = makeSUT(resumeStepStore: store)

        // WHEN
        sut.onAppear()

        // THEN - onboarding starts from the intro, and the unrecognised checkpoint is left untouched
        XCTAssertEqual(sut.state, .onboarding(.init(type: .startOnboardingDialog(content: .mock, type: .default), step: .hidden)))
        XCTAssertEqual(resumeStepRawValue(in: store), "searchPrivacySettingsSelection")

        // WHEN - the user leaves the intro
        sut.startOnboardingAction()

        // THEN - the first step after the intro overwrites the stale checkpoint
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.downloadReasonSelection.rawValue)
    }

    func testWhenResumeStepIsOldIPhoneDefaultStep_AndFlowStartsWithDownloadScreen_ThenStoreIsCleared() {
        // Users mid-way through the old iPhone default flow when the download-reason flow rolls out
        let store = MockKeyValueStore()
        setResumeStep(.appIconSelection, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)
        _ = makeSUT(resumeStepStore: store)
        XCTAssertNil(resumeStepRawValue(in: store))
    }

    func testWhenResumeStepIsDuckAIQuerySelection_AndIsDefaultFlow_ThenOnAppearShowsDuckAIQuery() {
        let store = MockKeyValueStore()
        setResumeStep(.duckAIQuerySelection, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(resumeStepStore: store)
        sut.onAppear()
        if case .duckAIQueryDialog = sut.state.intro?.type {
            // OK
        } else {
            XCTFail("Expected duckAIQueryDialog, got \(String(describing: sut.state.intro?.type))")
        }
    }

    func testWhenResumeStepIsDuckAIQuerySelection_AndIsDuckAIFlow_AndExperimentFlagIsOff_ThenOnAppearShowsDuckAIQuery() {
        // Regression: the Duck.ai tailored flow includes .duckAIQuerySelection as a standard step,
        // so a resume on that step must succeed even when the (independent) experiment flag is off.
        let store = MockKeyValueStore()
        setResumeStep(.duckAIQuerySelection, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(featureFlagger: MockFeatureFlagger(), resumeStepStore: store)
        sut.onAppear()
        if case .duckAIQueryDialog = sut.state.intro?.type {
            // OK
        } else {
            XCTFail("Expected duckAIQueryDialog, got \(String(describing: sut.state.intro?.type))")
        }
        XCTAssertEqual(resumeStepRawValue(in: store), OnboardingResumeStep.duckAIQuerySelection.rawValue)
    }

    // MARK: Step counter visibility on the Duck.ai query screen

    func testWhenResumeStepIsDuckAIQuerySelection_AndIsDefaultFlow_ThenStepIsHidden() {
        // The default flow hides the step counter on the Duck.ai query screen.
        // GIVEN
        let store = MockKeyValueStore()
        setResumeStep(.duckAIQuerySelection, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(resumeStepStore: store)

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state.intro?.step, .hidden)
    }

    func testWhenAIComparisonActionIsCalled_AndIsDuckAIFlow_ThenStepIsVisible() {
        // GIVEN — Duck.ai query screen is a regular step in the tailored flow; counter visible.
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(currentOnboardingStep: .aiIntro)

        // WHEN
        sut.aiIntroAction()

        // THEN
        XCTAssertNotEqual(sut.state.intro?.step, .hidden)
    }

    // MARK: Interlude

    func testWhenResumeStepIsInterludeDuckAI_AndFlowContainsInterlude_ThenOnAppearFiresInterludeCallbackWithDuckAI() {
        // GIVEN
        let store = MockKeyValueStore()
        setResumeStep(.interludeDuckAI, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDuckAISteps(isReturningUser: false)
        onboardingManagerMock.currentOnboardingFlow = .duckAI
        let sut = makeSUT(resumeStepStore: store)
        var didFireInterludeCallback = false
        var capturedInterlude: OnboardingIntroStep.Interlude?
        sut.onOnboardingInterlude = { interlude in
            didFireInterludeCallback = true
            capturedInterlude = interlude
        }

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertTrue(didFireInterludeCallback)
        XCTAssertEqual(capturedInterlude, .duckAI)
    }

    func testWhenResumeStepIsInterludeDuckAI_AndFlowDoesNotContainInterlude_ThenStoreIsCleared() {
        // GIVEN — the default flow doesn't have the interlude step
        let store = MockKeyValueStore()
        setResumeStep(.interludeDuckAI, in: store)
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()

        // WHEN
        _ = makeSUT(resumeStepStore: store)

        // THEN — stale checkpoint is cleared during init
        XCTAssertNil(resumeStepRawValue(in: store))
    }

}

extension OnboardingIntroViewModelTests {

    // MARK: - Download Reason VPN Experiment

    func testWhenStartOnboardingActionFromIntroThenEnrollsInVPNExperiment() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: false))

        // WHEN
        sut.startOnboardingAction()

        // THEN
        XCTAssertEqual(onboardingManagerMock.enrollInDownloadReasonVPNExperimentCallCount, 1)
        XCTAssertEqual(sut.state, .onboarding(.init(type: .downloadReasonDialog(content: .mock), step: .hidden)))
    }

    func testWhenStartOnboardingActionResumingThenDoesNotEnrollInVPNExperiment() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDownloadReasonSteps(isReturningUser: false)
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: false))

        // WHEN
        sut.startOnboardingAction(isResumingOnboarding: true)

        // THEN
        XCTAssertEqual(onboardingManagerMock.enrollInDownloadReasonVPNExperimentCallCount, 0)
    }

    func testWhenStartOnboardingActionPastTheIntroThenDoesNotEnrollInVPNExperiment() {
        // GIVEN — a restored checkpoint already placed the user further into the flow.
        onboardingManagerMock.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps()
        let sut = makeSUT(currentOnboardingStep: .setDefaultBrowser)

        // WHEN
        sut.startOnboardingAction()

        // THEN
        XCTAssertEqual(onboardingManagerMock.enrollInDownloadReasonVPNExperimentCallCount, 0)
    }

    func testWhenCurrentStepIsDownloadReasonThenViewStateIsDownloadReasonDialogWithHiddenProgress() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection)

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .downloadReasonDialog(content: .mock), step: .hidden)))
    }

    func testWhenSelectDownloadReasonThenPersistsReasonSplicesRemainingStepsAndAdvances() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        onboardingManagerMock.stubbedRemainingSteps = [.setDefaultBrowser, .appIconSelection]
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection)
        sut.onAppear()

        // WHEN
        sut.selectDownloadReasonAction(.blockAds)

        // THEN
        XCTAssertTrue(onboardingManagerMock.didCallSelectDownloadReason)
        XCTAssertEqual(onboardingManagerMock.capturedDownloadReason, .blockAds)
        // Advances to the first spliced step; the Download Screen is excluded from the progress count.
        XCTAssertEqual(sut.state, .onboarding(.init(type: .setDefaultBrowserDialog(content: .mockBrowser), step: .init(currentStep: 1, totalSteps: 2))))
    }

    func testWhenSelectDownloadReasonIsCalledOffTheDownloadScreenThenItIsANoOp() {
        // GIVEN — already advanced past the Download Screen (e.g. a repeated tap)
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection, .setDefaultBrowser]
        let sut = makeSUT(currentOnboardingStep: .setDefaultBrowser)
        sut.onAppear()
        let stateBefore = sut.state

        // WHEN
        sut.selectDownloadReasonAction(.blockAds)

        // THEN — nothing happens: no persistence and no advance
        XCTAssertFalse(onboardingManagerMock.didCallSelectDownloadReason)
        XCTAssertEqual(sut.state, stateBefore)
    }

    func testWhenResumeStepIsDownloadReasonThenRestoresToDownloadReasonStep() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        let resumeStore = MockKeyValueStore()
        let keyedResumeStore: any KeyedStoring<OnboardingStoringKeys> = resumeStore.keyedStoring()
        keyedResumeStore.resumeStep = .downloadReasonSelection
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: false), resumeStepStore: resumeStore)

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .downloadReasonDialog(content: .mock), step: .hidden)))
    }

    func testWhenResumeStepIsTailoredStepThenRestoresToThatStep() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection, .aiModelSelection, .toggleInputModeSelection]
        let resumeStore = MockKeyValueStore()
        let keyedResumeStore: any KeyedStoring<OnboardingStoringKeys> = resumeStore.keyedStoring()
        keyedResumeStore.resumeStep = .aiModelSelection
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: false), resumeStepStore: resumeStore)

        // WHEN
        sut.onAppear()

        // THEN
        XCTAssertEqual(sut.state, .onboarding(.init(type: .aiModelDialog(content: contentProviderMock.aiModelPersonalizationContent, options: [], selectedID: nil), step: .init(currentStep: 1, totalSteps: 2))))
    }

    // MARK: - Personalization writes on the commit (two-button) screens

    func testToggleInputModeContinueActionPersistsOpensWithAIChatWhenEnabled() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.toggleInputModeSelection, .setDefaultBrowser]
        let personalizationManager = MockOnboardingPersonalizationManager()
        let sut = makeSUT(currentOnboardingStep: .toggleInputModeSelection, personalizationManager: personalizationManager)

        // WHEN
        sut.toggleInputModeContinueAction(opensWithAIChat: true)

        // THEN
        XCTAssertTrue(personalizationManager.doesNewTabOpenWithAIChat)
    }

    func testToggleInputModeContinueActionPersistsOpensWithAIChatWhenDisabled() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.toggleInputModeSelection, .setDefaultBrowser]
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.doesNewTabOpenWithAIChat = true
        let sut = makeSUT(currentOnboardingStep: .toggleInputModeSelection, personalizationManager: personalizationManager)

        // WHEN
        sut.toggleInputModeContinueAction(opensWithAIChat: false)

        // THEN
        XCTAssertFalse(personalizationManager.doesNewTabOpenWithAIChat)
    }

    func testKeepDuckAIContinueActionPersistsDuckAIEnabledWhenEnabled() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.keepDuckAISelection, .setDefaultBrowser]
        let personalizationManager = MockOnboardingPersonalizationManager()
        let sut = makeSUT(currentOnboardingStep: .keepDuckAISelection, personalizationManager: personalizationManager)

        // WHEN
        sut.keepDuckAIContinueAction(shouldKeep: true)

        // THEN
        XCTAssertTrue(personalizationManager.isDuckAIEnabled)
    }

    func testKeepDuckAIContinueActionPersistsDuckAIEnabledWhenDisabled() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.keepDuckAISelection, .setDefaultBrowser]
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.isDuckAIEnabled = true
        let sut = makeSUT(currentOnboardingStep: .keepDuckAISelection, personalizationManager: personalizationManager)

        // WHEN
        sut.keepDuckAIContinueAction(shouldKeep: false)

        // THEN
        XCTAssertFalse(personalizationManager.isDuckAIEnabled)
    }

    func makeSUT(
        currentOnboardingStep: OnboardingIntroStep = .introDialog(isReturningUser: false),
        onboardingSearchExperienceProvider: OnboardingSearchExperienceProvider = MockOnboardingSearchExperienceProvider(),
        restorePromptHandler: OnboardingRestorePromptHandling = MockRestorePromptHandler(),
        featureFlagger: FeatureFlagger = MockFeatureFlagger(),
        personalizationManager: OnboardingPersonalizationManaging = MockOnboardingPersonalizationManager(),
        aiModelsPrefetcher: OnboardingAIModelsPrefetching = MockOnboardingAIModelsPrefetcher(),
        tryVPNFollowUpProvider: OnboardingTryVPNFollowUpProviding = MockOnboardingTryVPNFollowUpProvider(),
        resumeStepStore: MockKeyValueStore? = nil
    ) -> OnboardingIntroViewModel {
        OnboardingIntroViewModel(
            defaultBrowserManager: defaultBrowserManagerMock,
            contextualDaxDialogs: contextualDaxDialogs,
            pixelReporter: pixelReporterMock,
            onboardingManager: onboardingManagerMock,
            systemSettingsPiPTutorialManager: systemSettingsPiPTutorialManager,
            currentOnboardingStep: currentOnboardingStep,
            onboardingSearchExperienceProvider: onboardingSearchExperienceProvider,
            appIconProvider: appIconProvider,
            addressBarPositionStore: addressBarPositionStore,
            featureFlagger: featureFlagger,
            restorePromptHandler: restorePromptHandler,
            tutorialSettings: tutorialSettingsMock,
            contentProvider: contentProviderMock,
            personalizationManager: personalizationManager,
            aiModelsPrefetcher: aiModelsPrefetcher,
            tryVPNFollowUpProvider: tryVPNFollowUpProvider,
            nextStepsItems: NextStepsItemsVisibility(keyValueStore: MockThrowingKeyValueStore()),
            onboardingResumeStepStore: (resumeStepStore ?? MockKeyValueStore()).keyedStoring()
        )
    }
}

// MARK: - AI model step populates its options and initial selection

extension OnboardingIntroViewModelTests {

    private func aiModelCatalog() -> OnboardingAIModelResponse {
        OnboardingAIModelResponse(
            models: [
                OnboardingAIModelOption(id: "openai-1", provider: .openai, modelShortName: "GPT"),
                OnboardingAIModelOption(id: "claude-1", provider: .anthropic, modelShortName: "Claude")
            ],
            defaultModelId: "openai-1"
        )
    }

    func testAIModelStepPopulatesResolvedOptionsAndPreselectsPersistedModel() {
        // GIVEN a persisted model that is part of the resolved catalog
        let prefetcher = MockOnboardingAIModelsPrefetcher()
        prefetcher.resolvedModel = aiModelCatalog()
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.selectedAIChatModelID = "claude-1"
        let sut = makeSUT(currentOnboardingStep: .aiModelSelection, personalizationManager: personalizationManager, aiModelsPrefetcher: prefetcher)
        sut.onAppear()

        // WHEN
        guard case let .aiModelDialog(_, options, selectedID) = sut.state.intro?.type else {
            return XCTFail("Expected aiModelDialog state, got \(String(describing: sut.state.intro?.type))")
        }

        // THEN both fields are populated: options come from the resolved catalog, selection = the persisted model
        XCTAssertEqual(options, aiModelCatalog().models)
        XCTAssertEqual(selectedID, "claude-1")
    }

    func testAIModelStepPreselectsCatalogDefaultWhenNothingPersisted() {
        // GIVEN no persisted model
        let prefetcher = MockOnboardingAIModelsPrefetcher()
        prefetcher.resolvedModel = aiModelCatalog()
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.selectedAIChatModelID = nil
        let sut = makeSUT(currentOnboardingStep: .aiModelSelection, personalizationManager: personalizationManager, aiModelsPrefetcher: prefetcher)
        sut.onAppear()

        // WHEN
        guard case let .aiModelDialog(_, options, selectedID) = sut.state.intro?.type else {
            return XCTFail("Expected aiModelDialog state, got \(String(describing: sut.state.intro?.type))")
        }

        // THEN options still populate and the selection falls back to the catalog default
        XCTAssertEqual(options, aiModelCatalog().models)
        XCTAssertEqual(selectedID, "openai-1")
    }

    func testAIModelStepPreselectsCatalogDefaultWhenPersistedModelNoLongerOffered() {
        // GIVEN a persisted model that is no longer offered in the catalog
        let prefetcher = MockOnboardingAIModelsPrefetcher()
        prefetcher.resolvedModel = aiModelCatalog()
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.selectedAIChatModelID = "deprecated-model"
        let sut = makeSUT(currentOnboardingStep: .aiModelSelection, personalizationManager: personalizationManager, aiModelsPrefetcher: prefetcher)
        sut.onAppear()

        // WHEN
        guard case let .aiModelDialog(_, options, selectedID) = sut.state.intro?.type else {
            return XCTFail("Expected aiModelDialog state, got \(String(describing: sut.state.intro?.type))")
        }

        // THEN it falls back to the catalog default rather than leaving nothing selected
        XCTAssertEqual(options, aiModelCatalog().models)
        XCTAssertEqual(selectedID, "openai-1")
    }
}

// MARK: - Post-download-selection personalization setup

extension OnboardingIntroViewModelTests {

    func testWhenSelectDownloadReasonThenPersonalizationDefaultsAreAppliedForThatReason() {
        // GIVEN
        let personalizationManager = MockOnboardingPersonalizationManager()
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        onboardingManagerMock.stubbedRemainingSteps = [.setDefaultBrowser]
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection, personalizationManager: personalizationManager)
        sut.onAppear()

        // WHEN
        sut.selectDownloadReasonAction(.blockAds)

        // THEN
        XCTAssertEqual(personalizationManager.applyDefaultsCallCount, 1)
        XCTAssertEqual(personalizationManager.capturedApplyDefaultsReason, .blockAds)
    }

    func testWhenSelectDownloadReasonIsPrivateAIChatThenAIChatSearchInputChoiceIsStoredEnabledAndModelsArePrefetched() {
        // GIVEN
        let searchExperienceProvider = MockOnboardingSearchExperienceProvider()
        let prefetcher = MockOnboardingAIModelsPrefetcher()
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        onboardingManagerMock.stubbedRemainingSteps = [.setDefaultBrowser]
        let sut = makeSUT(
            currentOnboardingStep: .downloadReasonSelection,
            onboardingSearchExperienceProvider: searchExperienceProvider,
            aiModelsPrefetcher: prefetcher
        )
        sut.onAppear()
        XCTAssertFalse(searchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoiceCalled)
        XCTAssertEqual(prefetcher.prefetchCallCount, 0)

        // WHEN
        sut.selectDownloadReasonAction(.privateAIChat)

        // THEN
        XCTAssertTrue(searchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoiceCalled)
        XCTAssertEqual(searchExperienceProvider.lastStoredValue, true)
        XCTAssertEqual(prefetcher.prefetchCallCount, 1)
    }

    func testWhenSelectDownloadReasonIsNotPrivateAIChatThenAIChatSearchInputChoiceIsNotStoredAndModelsAreNotPrefetched() {
        for reason in [OnboardingDownloadReason.browserPrivately, .noAI, .blockAds] {
            // GIVEN
            let searchExperienceProvider = MockOnboardingSearchExperienceProvider()
            let prefetcher = MockOnboardingAIModelsPrefetcher()
            onboardingManagerMock = OnboardingManagerMock()
            onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
            onboardingManagerMock.stubbedRemainingSteps = [.setDefaultBrowser]
            let sut = makeSUT(
                currentOnboardingStep: .downloadReasonSelection,
                onboardingSearchExperienceProvider: searchExperienceProvider,
                aiModelsPrefetcher: prefetcher
            )
            sut.onAppear()

            // WHEN
            sut.selectDownloadReasonAction(reason)

            // THEN
            XCTAssertFalse(searchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoiceCalled, "reason: \(reason)")
            XCTAssertEqual(prefetcher.prefetchCallCount, 0, "reason: \(reason)")
        }
    }
}

// MARK: - Download reason set from the install source (Duck.ai App Store custom product page)

extension OnboardingIntroViewModelTests {

    /// The steps the manager returns for a Duck.ai CPP install: the reason is already stored and there is no Download Screen.
    private func setPrivateAICPPInstall() {
        onboardingManagerMock.currentOnboardingFlow = .default
        onboardingManagerMock.currentDownloadReason = .privateAIChat
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false)] + OnboardingStepsHelper.expectedRemainingSteps(for: .privateAIChat)
    }

    func testWhenStartOnboardingWithPresetAIDownloadReasonThenAIPersonalizationIsApplied() {
        for isResumingOnboarding in [false, true] {
            // GIVEN
            onboardingManagerMock = OnboardingManagerMock()
            pixelReporterMock = OnboardingPixelReporterMock()
            setPrivateAICPPInstall()
            let personalizationManager = MockOnboardingPersonalizationManager()
            let searchExperienceProvider = MockOnboardingSearchExperienceProvider()
            let prefetcher = MockOnboardingAIModelsPrefetcher()
            let sut = makeSUT(
                onboardingSearchExperienceProvider: searchExperienceProvider,
                personalizationManager: personalizationManager,
                aiModelsPrefetcher: prefetcher
            )
            sut.onAppear()
            XCTAssertEqual(prefetcher.prefetchCallCount, 0)

            // WHEN
            sut.startOnboardingAction(isResumingOnboarding: isResumingOnboarding)

            // THEN
            XCTAssertEqual(personalizationManager.applyDefaultsCallCount, 1, "isResumingOnboarding: \(isResumingOnboarding)")
            XCTAssertEqual(personalizationManager.capturedApplyDefaultsReason, .privateAIChat)
            XCTAssertEqual(searchExperienceProvider.lastStoredValue, true)
            XCTAssertEqual(prefetcher.prefetchCallCount, 1)
            XCTAssertFalse(pixelReporterMock.didCallMeasureDownloadReasonSelection)
            XCTAssertFalse(pixelReporterMock.didCallMeasureDownloadReasonImpression)
            XCTAssertFalse(onboardingManagerMock.didCallSelectDownloadReason)
            XCTAssertEqual(sut.state.intro?.type, .setDefaultBrowserDialog(content: .mockBrowser))
        }
    }

    func testWhenStartOnboardingWithoutDownloadReasonThenNoPersonalizationIsAppliedAndDownloadScreenIsShown() {
        // GIVEN an organic install: no reason yet, the Download Screen follows the intro
        onboardingManagerMock.currentOnboardingFlow = .default
        onboardingManagerMock.currentDownloadReason = nil
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        let personalizationManager = MockOnboardingPersonalizationManager()
        let searchExperienceProvider = MockOnboardingSearchExperienceProvider()
        let prefetcher = MockOnboardingAIModelsPrefetcher()
        let sut = makeSUT(
            onboardingSearchExperienceProvider: searchExperienceProvider,
            personalizationManager: personalizationManager,
            aiModelsPrefetcher: prefetcher
        )
        sut.onAppear()

        // WHEN
        sut.startOnboardingAction()

        // THEN
        XCTAssertEqual(personalizationManager.applyDefaultsCallCount, 0)
        XCTAssertFalse(searchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoiceCalled)
        XCTAssertEqual(prefetcher.prefetchCallCount, 0)
        XCTAssertEqual(sut.state.intro?.type, .downloadReasonDialog(content: .mock))
    }

    func testWhenStartOnboardingWithChosenDownloadReasonAndDownloadScreenInFlowThenNoPersonalizationIsApplied() {
        // GIVEN an organic user who answered the Download Screen before and whose flow still lists it
        onboardingManagerMock.currentOnboardingFlow = .default
        onboardingManagerMock.currentDownloadReason = .privateAIChat
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection] + OnboardingStepsHelper.expectedRemainingSteps(for: .privateAIChat)
        let personalizationManager = MockOnboardingPersonalizationManager()
        let sut = makeSUT(personalizationManager: personalizationManager)
        sut.onAppear()

        // WHEN
        sut.startOnboardingAction()

        // THEN the setup runs on the Download Screen tap, not here
        XCTAssertEqual(personalizationManager.applyDefaultsCallCount, 0)
    }

    func testWhenAdvancingWithPresetAIDownloadReasonThenAIChatStepsAreShownWithoutDownloadScreen() {
        // GIVEN
        setPrivateAICPPInstall()
        let sut = makeSUT()
        sut.onAppear()

        // WHEN
        sut.startOnboardingAction()

        // THEN
        XCTAssertEqual(sut.state.intro?.type, .setDefaultBrowserDialog(content: .mockBrowser))

        // WHEN
        sut.setDefaultBrowserAction()

        // THEN
        guard case .aiModelDialog = sut.state.intro?.type else {
            return XCTFail("Expected aiModelDialog state, got \(String(describing: sut.state.intro?.type))")
        }
        XCTAssertFalse(pixelReporterMock.didCallMeasureDownloadReasonImpression)
    }
}

// MARK: - Reason-tailored step side effects

extension OnboardingIntroViewModelTests {

    func testWhenKeepDuckAIContinueActionWithIsEnabledTrueThenStoresChoiceEnabledAndAdvances() {
        // GIVEN
        let searchExperienceProvider = MockOnboardingSearchExperienceProvider()
        onboardingManagerMock.onboardingSteps = [.keepDuckAISelection, .addressBarPositionSelection]
        let sut = makeSUT(currentOnboardingStep: .keepDuckAISelection, onboardingSearchExperienceProvider: searchExperienceProvider)
        sut.onAppear()

        // WHEN
        sut.keepDuckAIContinueAction(shouldKeep: true)

        // THEN
        XCTAssertTrue(searchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoiceCalled)
        XCTAssertEqual(searchExperienceProvider.lastStoredValue, true)
        XCTAssertEqual(sut.state.intro?.type, .chooseAddressBarPositionDialog(content: .mock))
    }

    func testWhenKeepDuckAIContinueActionWithIsEnabledFalseThenStoresChoiceDisabledAndAdvances() {
        // GIVEN
        let searchExperienceProvider = MockOnboardingSearchExperienceProvider()
        onboardingManagerMock.onboardingSteps = [.keepDuckAISelection, .addressBarPositionSelection]
        let sut = makeSUT(currentOnboardingStep: .keepDuckAISelection, onboardingSearchExperienceProvider: searchExperienceProvider)
        sut.onAppear()

        // WHEN
        sut.keepDuckAIContinueAction(shouldKeep: false)

        // THEN
        XCTAssertTrue(searchExperienceProvider.storeAIChatSearchInputDuringOnboardingChoiceCalled)
        XCTAssertEqual(searchExperienceProvider.lastStoredValue, false)
        XCTAssertEqual(sut.state.intro?.type, .chooseAddressBarPositionDialog(content: .mock))
    }

}

// MARK: - Reason-tailored flow sequencing

extension OnboardingIntroViewModelTests {

    /// Puts the view model on the Download Screen for a treatment user, with the manager returning the
    /// real reason-tailored steps from the shared helper (`OnboardingManagerTests` pins that helper
    /// against the real `OnboardingManager`, so these walks exercise the true ordering end-to-end).
    private func makeSUTOnDownloadScreen(for reason: OnboardingDownloadReason) -> OnboardingIntroViewModel {
        onboardingManagerMock.currentOnboardingFlow = .default
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        onboardingManagerMock.stubbedRemainingSteps = OnboardingStepsHelper.expectedRemainingSteps(for: reason)
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection)
        sut.onAppear()
        return sut
    }

    func testBrowsePrivatelyFlowAdvancesThroughItsStepsInOrder() {
        // GIVEN an iPhone user picking "browse privately" on the Download Screen
        let sut = makeSUTOnDownloadScreen(for: .browserPrivately)

        // WHEN / THEN each action advances to the next screen of the real browse-privately sequence
        sut.selectDownloadReasonAction(.browserPrivately)
        XCTAssertEqual(sut.state.intro?.type, .setDefaultBrowserDialog(content: .mockBrowser))

        sut.setDefaultBrowserAction()
        XCTAssertEqual(sut.state.intro?.type, .chooseSearchExperienceDialog(content: .mock))

        sut.selectSearchExperienceAction()
        XCTAssertEqual(sut.state.intro?.type, .chooseAddressBarPositionDialog(content: .mock))

        sut.selectAddressBarPositionAction()
        XCTAssertEqual(sut.state.intro?.type, .addToDockPromoDialog(content: .mock))

        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)
        XCTAssertEqual(sut.state.intro?.type, .chooseAppIconDialog(content: .mock))

        sut.appIconPickerContinueAction()
        XCTAssertEqual(sut.state.intro?.type, .duckAIQueryDialog(content: .mock))
    }

    func testVPNFlowAdvancesThroughItsStepsInOrder() {
        // GIVEN a treatment user picking "VPN" on the Download Screen
        let sut = makeSUTOnDownloadScreen(for: .vpn)

        // WHEN / THEN each action advances to the next screen of the real VPN sequence
        sut.selectDownloadReasonAction(.vpn)
        XCTAssertEqual(sut.state.intro?.type, .setDefaultBrowserDialog(content: .mockBrowser))

        sut.setDefaultBrowserAction()
        XCTAssertEqual(sut.state.intro?.type, .tryVPNDialog(content: .mock))
        XCTAssertEqual(sut.state.intro?.step, .init(currentStep: 2, totalSteps: 7))

        sut.skipTryVPNAction()
        XCTAssertEqual(sut.state.intro?.type, .subscriptionReminderDialog(content: .mock))
        XCTAssertEqual(sut.state.intro?.step, .init(currentStep: 3, totalSteps: 7))

        sut.subscriptionReminderContinueAction()
        XCTAssertEqual(sut.state.intro?.type, .chooseSearchExperienceDialog(content: .mock))
        XCTAssertEqual(sut.state.intro?.step, .init(currentStep: 4, totalSteps: 7))
    }

    func testWhenTryVPNIsTappedThenStaysOnTryVPNWhileThePaywallIsUp() {
        // GIVEN
        let sut = makeSUTOnDownloadScreen(for: .vpn)
        sut.selectDownloadReasonAction(.vpn)
        sut.cancelSetDefaultBrowserAction()
        var paywallPresentations = 0
        sut.onTryVPNFromOnboarding = { _ in paywallPresentations += 1 }

        // WHEN
        sut.tryVPNAction()

        // THEN
        XCTAssertEqual(paywallPresentations, 1)
        XCTAssertEqual(sut.state.intro?.type, .tryVPNDialog(content: .mock))
    }

    func testWhenTryVPNIsSkippedThenAdvancesToNextStep() {
        // GIVEN
        let sut = makeSUTOnDownloadScreen(for: .vpn)
        sut.selectDownloadReasonAction(.vpn)
        sut.cancelSetDefaultBrowserAction()
        XCTAssertEqual(sut.state.intro?.type, .tryVPNDialog(content: .mock))

        // WHEN
        sut.skipTryVPNAction()

        // THEN
        XCTAssertEqual(sut.state.intro?.type, .subscriptionReminderDialog(content: .mock))
    }

    func testPrivateAIChatFlowAdvancesThroughItsStepsInOrder() {
        // GIVEN a treatment user picking "chat with AI" on the Download Screen
        let sut = makeSUTOnDownloadScreen(for: .privateAIChat)

        // WHEN / THEN each action advances to the next screen of the real private-AI-chat sequence
        sut.selectDownloadReasonAction(.privateAIChat)
        XCTAssertEqual(sut.state.intro?.type, .setDefaultBrowserDialog(content: .mockBrowser))

        sut.setDefaultBrowserAction()
        XCTAssertEqual(sut.state.intro?.type, .aiModelDialog(content: .mock, options: [], selectedID: nil))

        sut.aiModelContinueAction()
        XCTAssertEqual(sut.state.intro?.type, .toggleInputModeDialog(content: .mock))

        sut.toggleInputModeContinueAction(opensWithAIChat: true)
        XCTAssertEqual(sut.state.intro?.type, .chooseAddressBarPositionDialog(content: .mock))

        sut.selectAddressBarPositionAction()
        XCTAssertEqual(sut.state.intro?.type, .addToDockPromoDialog(content: .mock))

        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)
        XCTAssertEqual(sut.state.intro?.type, .chooseAppIconDialog(content: .mock))

        sut.appIconPickerContinueAction()
        XCTAssertEqual(sut.state.intro?.type, .duckAIQueryDialog(content: .mock))
    }

    func testNoAIFlowAdvancesThroughItsStepsInOrder() {
        // GIVEN a treatment user picking "remove AI" on the Download Screen
        let sut = makeSUTOnDownloadScreen(for: .noAI)

        // WHEN / THEN each action advances to the next screen of the real no-AI sequence
        sut.selectDownloadReasonAction(.noAI)
        XCTAssertEqual(sut.state.intro?.type, .setDefaultBrowserDialog(content: .mockBrowser))

        sut.setDefaultBrowserAction()
        XCTAssertEqual(sut.state.intro?.type, .aiSearchSettingsDialog(content: .mock))

        sut.aiSearchSettingsContinueAction()
        XCTAssertEqual(sut.state.intro?.type, .keepDuckAIDialog(content: .mock))

        sut.keepDuckAIContinueAction(shouldKeep: true)
        XCTAssertEqual(sut.state.intro?.type, .chooseAddressBarPositionDialog(content: .mock))

        sut.selectAddressBarPositionAction()
        XCTAssertEqual(sut.state.intro?.type, .addToDockPromoDialog(content: .mock))

        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)
        XCTAssertEqual(sut.state.intro?.type, .chooseAppIconDialog(content: .mock))

        sut.appIconPickerContinueAction()
        XCTAssertEqual(sut.state.intro?.type, .duckAIQueryDialog(content: .mock))
    }

    func testBlockAdsFlowAdvancesThroughItsStepsInOrder() {
        // GIVEN a treatment user picking "block ads" on the Download Screen
        let sut = makeSUTOnDownloadScreen(for: .blockAds)

        // WHEN / THEN each action advances to the next screen of the real block-ads sequence
        sut.selectDownloadReasonAction(.blockAds)
        XCTAssertEqual(sut.state.intro?.type, .setDefaultBrowserDialog(content: .mockBrowser))

        sut.setDefaultBrowserAction()
        XCTAssertEqual(sut.state.intro?.type, .adBlockingDialog(content: .mock))

        sut.adBlockingContinueAction()
        XCTAssertEqual(sut.state.intro?.type, .chooseSearchExperienceDialog(content: .mock))

        sut.selectSearchExperienceAction()
        XCTAssertEqual(sut.state.intro?.type, .chooseAddressBarPositionDialog(content: .mock))

        sut.selectAddressBarPositionAction()
        XCTAssertEqual(sut.state.intro?.type, .addToDockPromoDialog(content: .mock))

        sut.addToDockContinueAction(isShowingAddToDockTutorial: false)
        XCTAssertEqual(sut.state.intro?.type, .chooseAppIconDialog(content: .mock))

        sut.appIconPickerContinueAction()
        XCTAssertEqual(sut.state.intro?.type, .duckAIQueryDialog(content: .mock))
    }
}

// MARK: - Download Reason Segmented Flow Pixels

extension OnboardingIntroViewModelTests {

    func testWhenTailoredStepAppearsThenItsImpressionPixelFires() {
        makeSUT(currentOnboardingStep: .downloadReasonSelection).onAppear()
        XCTAssertTrue(pixelReporterMock.didCallMeasureDownloadReasonImpression)

        makeSUT(currentOnboardingStep: .aiSearchSettingsSelection).onAppear()
        XCTAssertTrue(pixelReporterMock.didCallMeasureAISearchSettingsImpression)

        makeSUT(currentOnboardingStep: .aiModelSelection).onAppear()
        XCTAssertTrue(pixelReporterMock.didCallMeasureAIModelImpression)

        makeSUT(currentOnboardingStep: .toggleInputModeSelection).onAppear()
        XCTAssertTrue(pixelReporterMock.didCallMeasureToggleInputModeImpression)

        makeSUT(currentOnboardingStep: .keepDuckAISelection).onAppear()
        XCTAssertTrue(pixelReporterMock.didCallMeasureKeepDuckAIImpression)

        makeSUT(currentOnboardingStep: .adBlockingPersonalization).onAppear()
        XCTAssertTrue(pixelReporterMock.didCallMeasureAdBlockingImpression)
    }

    func testWhenSelectDownloadReasonThenSelectionPixelFiresWithChosenReason() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        onboardingManagerMock.stubbedRemainingSteps = [.setDefaultBrowser]
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection)

        // WHEN
        sut.selectDownloadReasonAction(.privateAIChat)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureDownloadReasonSelection)
        XCTAssertEqual(pixelReporterMock.didCaptureDownloadReasonSelection, .privateAIChat)
    }

    func testWhenAISearchSettingsContinueThenFirePixelWithCorrectParameters() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.aiSearchSettingsSelection]
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.isSearchAssistEnabled = true
        personalizationManager.areAIGeneratedImagesHidden = true
        let sut = makeSUT(currentOnboardingStep: .aiSearchSettingsSelection, personalizationManager: personalizationManager)

        // WHEN
        sut.aiSearchSettingsContinueAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAISearchSettingsSelection)
        XCTAssertEqual(pixelReporterMock.didCaptureAISearchSettingsSelection?.searchAssistEnabled, true)
        XCTAssertEqual(pixelReporterMock.didCaptureAISearchSettingsSelection?.aiGeneratedImagesEnabled, false) // opposite of areAIGeneratedImagesHidden
    }

    func testWhenAIModelContinueThenFirePixelWithProvider() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.aiModelSelection]
        let prefetcher = MockOnboardingAIModelsPrefetcher()
        prefetcher.resolvedModel = OnboardingAIModelResponse(
            models: [OnboardingAIModelOption(id: "claude-1", provider: .anthropic, modelShortName: "Claude")],
            defaultModelId: "claude-1"
        )
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.selectedAIChatModelID = "claude-1"
        let sut = makeSUT(currentOnboardingStep: .aiModelSelection, personalizationManager: personalizationManager, aiModelsPrefetcher: prefetcher)

        // WHEN
        sut.aiModelContinueAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAIModelSelection)
        XCTAssertEqual(pixelReporterMock.didCaptureAIModelSelection, "anthropic")
    }

    func testWhenAIModelContinueAndSelectedModelNotInCatalogThenSelectionPixelReportsUnknown() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.aiModelSelection]
        let prefetcher = MockOnboardingAIModelsPrefetcher()
        prefetcher.resolvedModel = OnboardingAIModelResponse(
            models: [OnboardingAIModelOption(id: "claude-1", provider: .anthropic, modelShortName: "Claude")],
            defaultModelId: "claude-1"
        )
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.selectedAIChatModelID = "not-in-catalog"
        let sut = makeSUT(currentOnboardingStep: .aiModelSelection, personalizationManager: personalizationManager, aiModelsPrefetcher: prefetcher)

        // WHEN
        sut.aiModelContinueAction()

        // THEN
        XCTAssertEqual(pixelReporterMock.didCaptureAIModelSelection, "unknown")
    }

    func testWhenToggleInputModeContinueThenFirePixelWithCorrectParameters() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.toggleInputModeSelection]
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.doesNewTabOpenWithAIChat = true
        let sut = makeSUT(currentOnboardingStep: .toggleInputModeSelection, personalizationManager: personalizationManager)

        // WHEN
        sut.toggleInputModeContinueAction(opensWithAIChat: true)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureToggleInputModeSelection)
        XCTAssertEqual(pixelReporterMock.didCaptureToggleInputModeSelection, true)
    }

    func testWhenKeepDuckAIContinueThenFirePixelWithCorrectParameters() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.keepDuckAISelection]
        let sut = makeSUT(currentOnboardingStep: .keepDuckAISelection)

        // WHEN
        sut.keepDuckAIContinueAction(shouldKeep: false)

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureKeepDuckAISelection)
        XCTAssertEqual(pixelReporterMock.didCaptureKeepDuckAISelection, false)
    }

    func testWhenAdBlockingContinueThenFirePixelWithCorrectParameters() {
        // GIVEN
        onboardingManagerMock.onboardingSteps = [.adBlockingPersonalization]
        let personalizationManager = MockOnboardingPersonalizationManager()
        personalizationManager.isYouTubeAdBlockingEnabled = true
        personalizationManager.isCookiePopUpProtectionEnabled = true
        personalizationManager.isPopUpsWithoutOptOutsEnabled = false
        let sut = makeSUT(currentOnboardingStep: .adBlockingPersonalization, personalizationManager: personalizationManager)

        // WHEN
        sut.adBlockingContinueAction()

        // THEN
        XCTAssertTrue(pixelReporterMock.didCallMeasureAdBlockingSelection)
        XCTAssertEqual(pixelReporterMock.didCaptureAdBlockingSelection?.youTubeAdBlockingEnabled, true)
        XCTAssertEqual(pixelReporterMock.didCaptureAdBlockingSelection?.cookiePopUpProtectionEnabled, true)
        XCTAssertEqual(pixelReporterMock.didCaptureAdBlockingSelection?.popUpsWithoutOptOutsEnabled, false)
    }

}

private final class MockRestorePromptHandler: OnboardingRestorePromptHandling {
    var isEligibleForRestorePromptValue = false
    private(set) var didCallRestoreSyncAccount = false

    func isEligibleForRestorePrompt() -> Bool {
        isEligibleForRestorePromptValue
    }

    func restoreSyncAccount() {
        didCallRestoreSyncAccount = true
    }
}

// MARK: - Try VPN follow-up

@MainActor
final class MockOnboardingTryVPNFollowUpProvider: OnboardingTryVPNFollowUpProviding {
    var hasVPNAccessValue = false
    private(set) var hasVPNAccess: Bool?
    private(set) var refreshVPNAccessCallCount = 0
    private(set) var cancelVPNAccessCheckCallCount = 0

    nonisolated init() {}

    func refreshVPNAccess() async {
        refreshVPNAccessCallCount += 1
        hasVPNAccess = hasVPNAccessValue
    }

    func cancelVPNAccessCheck() {
        cancelVPNAccessCheckCallCount += 1
        hasVPNAccess = hasVPNAccess ?? false
    }
}

@MainActor
@Suite("Onboarding Try VPN follow-up")
struct OnboardingTryVPNFollowUpTests {

    private let followUpProvider = MockOnboardingTryVPNFollowUpProvider()
    private let onboardingManager = OnboardingManagerMock()
    private let pixelReporter = OnboardingPixelReporterMock()

    @available(iOS 16, macOS 13, *)
    @Test("Subscribing from the paywall continues to VPN activation", .timeLimit(.minutes(1)))
    func subscribingFromPaywallShowsVPNActivation() async {
        // GIVEN
        let sut = makeSUTOnTryVPN()
        var dismissPaywall: (() -> Void)?
        sut.onTryVPNFromOnboarding = { dismissPaywall = $0 }
        sut.tryVPNAction()

        // WHEN
        followUpProvider.hasVPNAccessValue = true
        dismissPaywall?()

        // THEN
        await waitForIntroType(.vpnActivationDialog(content: .mock), in: sut)
        #expect(sut.state.intro?.step == .init(currentStep: 3, totalSteps: 7))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the paywall without subscribing shows where to subscribe later", .timeLimit(.minutes(1)))
    func closingPaywallShowsSubscriptionReminder() async {
        // GIVEN
        let sut = makeSUTOnTryVPN()
        var dismissPaywall: (() -> Void)?
        sut.onTryVPNFromOnboarding = { dismissPaywall = $0 }
        sut.tryVPNAction()

        // WHEN
        followUpProvider.hasVPNAccessValue = false
        dismissPaywall?()

        // THEN
        await waitForIntroType(.subscriptionReminderDialog(content: .mock), in: sut)
        #expect(sut.state.intro?.step == .init(currentStep: 3, totalSteps: 7))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The paywall advances through the transition the view passes in", .timeLimit(.minutes(1)))
    func paywallDismissalAdvancesThroughTransition() async {
        // GIVEN
        let sut = makeSUTOnTryVPN()
        var dismissPaywall: (() -> Void)?
        var pendingAdvance: (() -> Void)?
        sut.onTryVPNFromOnboarding = { dismissPaywall = $0 }
        sut.tryVPNAction { advance in pendingAdvance = advance }

        // WHEN
        dismissPaywall?()
        while pendingAdvance == nil { await Task.yield() }

        // THEN the step only changes once the transition runs it
        #expect(sut.state.intro?.type == .tryVPNDialog(content: .mock))
        pendingAdvance?()
        #expect(sut.state.intro?.type == .subscriptionReminderDialog(content: .mock))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Skipping Try VPN shows where to subscribe later", .timeLimit(.minutes(1)))
    func skippingShowsSubscriptionReminder() {
        // GIVEN
        let sut = makeSUTOnTryVPN()

        // WHEN
        sut.skipTryVPNAction()

        // THEN
        #expect(sut.state.intro?.type == .subscriptionReminderDialog(content: .mock))
        #expect(followUpProvider.cancelVPNAccessCheckCallCount == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Continuing from the follow-up shows the search experience step", .timeLimit(.minutes(1)))
    func continuingFromFollowUpShowsSearchExperience() {
        // GIVEN
        let sut = makeSUTOnTryVPN()
        sut.skipTryVPNAction()

        // WHEN
        sut.subscriptionReminderContinueAction()

        // THEN
        #expect(sut.state.intro?.type == .chooseSearchExperienceDialog(content: .mock))
        #expect(sut.state.intro?.step == .init(currentStep: 4, totalSteps: 7))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Follow-up actions are ignored on other steps", .timeLimit(.minutes(1)))
    func followUpActionsAreIgnoredElsewhere() {
        // GIVEN
        let sut = makeSUTOnTryVPN()

        // WHEN
        sut.vpnActivationContinueAction(isVPNOn: true)
        sut.vpnActivationFailedAction(reason: .permissionDenied)
        sut.subscriptionReminderContinueAction()

        // THEN
        #expect(sut.state.intro?.type == .tryVPNDialog(content: .mock))
        #expect(pixelReporter.capturedVPNActivationContinueIsVPNOn == nil)
        #expect(pixelReporter.capturedVPNActivationFailureReasons.isEmpty)
        #expect(!pixelReporter.didCallMeasureSubscriptionReminderContinue)
    }

    // MARK: - Pixels

    @available(iOS 16, macOS 13, *)
    @Test("The Try VPN screen measures its impression, Try for Free and Skip", .timeLimit(.minutes(1)))
    func tryVPNPixels() {
        // GIVEN
        let sut = makeSUTOnTryVPN()
        sut.onTryVPNFromOnboarding = { _ in }

        // WHEN
        sut.tryVPNAction()
        sut.skipTryVPNAction()

        // THEN
        #expect(pixelReporter.didCallMeasureTryVPNImpression)
        #expect(pixelReporter.didCallMeasureTryVPNAction)
        #expect(pixelReporter.didCallMeasureSkipTryVPNAction)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The Turn on VPN screen measures its impression and whether the VPN was on when continuing",
          .timeLimit(.minutes(1)),
          arguments: [true, false])
    func vpnActivationPixels(isVPNOn: Bool) async {
        // GIVEN
        let sut = makeSUTOnTryVPN()
        var dismissPaywall: (() -> Void)?
        sut.onTryVPNFromOnboarding = { dismissPaywall = $0 }
        sut.tryVPNAction()
        followUpProvider.hasVPNAccessValue = true
        dismissPaywall?()
        await waitForIntroType(.vpnActivationDialog(content: .mock), in: sut)

        // WHEN
        sut.vpnActivationContinueAction(isVPNOn: isVPNOn)

        // THEN
        #expect(pixelReporter.didCallMeasureVPNActivationImpression)
        #expect(pixelReporter.capturedVPNActivationContinueIsVPNOn == isVPNOn)
        #expect(sut.state.intro?.type == .chooseSearchExperienceDialog(content: .mock))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The Turn on VPN screen measures failures to turn on the VPN and stays on the step", .timeLimit(.minutes(1)))
    func vpnActivationFailurePixels() async {
        // GIVEN
        let sut = makeSUTOnTryVPN()
        var dismissPaywall: (() -> Void)?
        sut.onTryVPNFromOnboarding = { dismissPaywall = $0 }
        sut.tryVPNAction()
        followUpProvider.hasVPNAccessValue = true
        dismissPaywall?()
        await waitForIntroType(.vpnActivationDialog(content: .mock), in: sut)

        // WHEN
        sut.vpnActivationFailedAction(reason: .permissionDenied)
        sut.vpnActivationFailedAction(reason: .connectionFailed)

        // THEN
        #expect(pixelReporter.capturedVPNActivationFailureReasons == [.permissionDenied, .connectionFailed])
        #expect(sut.state.intro?.type == .vpnActivationDialog(content: .mock))
    }

    @available(iOS 16, macOS 13, *)
    @Test("The If you change your mind screen measures its impression and continue", .timeLimit(.minutes(1)))
    func subscriptionReminderPixels() {
        // GIVEN
        let sut = makeSUTOnTryVPN()
        sut.skipTryVPNAction()

        // WHEN
        sut.subscriptionReminderContinueAction()

        // THEN
        #expect(pixelReporter.didCallMeasureSubscriptionReminderImpression)
        #expect(pixelReporter.didCallMeasureSubscriptionReminderContinue)
    }

    @available(iOS 16, macOS 13, *)
    @Test(
        "Resuming on the follow-up checks the subscription before showing a screen",
        .timeLimit(.minutes(1)),
        arguments: [true, false]
    )
    func resumingOnFollowUpChecksSubscription(hasVPNAccess: Bool) async {
        // GIVEN
        let store = MockKeyValueStore()
        store.set(OnboardingResumeStep.tryVPNFollowUp.rawValue, forKey: OnboardingStorageKeys.resumeStep.rawValue)
        onboardingManager.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection] + OnboardingStepsHelper.expectedRemainingSteps(for: .vpn)
        followUpProvider.hasVPNAccessValue = hasVPNAccess
        let sut = makeSUT(currentOnboardingStep: .introDialog(isReturningUser: false), resumeStepStore: store)

        // WHEN
        sut.onAppear()

        // THEN
        let expectedType: OnboardingIntroViewState.Intro.IntroType = hasVPNAccess
            ? .vpnActivationDialog(content: .mock)
            : .subscriptionReminderDialog(content: .mock)
        await waitForIntroType(expectedType, in: sut)
        #expect(followUpProvider.refreshVPNAccessCallCount >= 1)
    }

    // MARK: - Helpers

    private func makeSUTOnTryVPN() -> OnboardingIntroViewModel {
        onboardingManager.currentOnboardingFlow = .default
        onboardingManager.onboardingSteps = [.introDialog(isReturningUser: false), .downloadReasonSelection]
        onboardingManager.stubbedRemainingSteps = OnboardingStepsHelper.expectedRemainingSteps(for: .vpn)
        let sut = makeSUT(currentOnboardingStep: .downloadReasonSelection)
        sut.onAppear()
        sut.selectDownloadReasonAction(.vpn)
        sut.cancelSetDefaultBrowserAction()
        return sut
    }

    private func makeSUT(currentOnboardingStep: OnboardingIntroStep, resumeStepStore: MockKeyValueStore = MockKeyValueStore()) -> OnboardingIntroViewModel {
        OnboardingIntroViewModel(
            defaultBrowserManager: MockDefaultBrowserManager(),
            contextualDaxDialogs: ContextualOnboardingLogicMock(),
            pixelReporter: pixelReporter,
            onboardingManager: onboardingManager,
            systemSettingsPiPTutorialManager: MockSystemSettingsPiPTutorialManager(),
            currentOnboardingStep: currentOnboardingStep,
            onboardingSearchExperienceProvider: MockOnboardingSearchExperienceProvider(),
            appIconProvider: { .defaultAppIcon },
            addressBarPositionStore: AddressBarPositionStore(.top),
            featureFlagger: MockFeatureFlagger(),
            restorePromptHandler: MockRestorePromptHandler(),
            tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false),
            contentProvider: MockOnboardingIntroContentProvider(),
            personalizationManager: MockOnboardingPersonalizationManager(),
            aiModelsPrefetcher: MockOnboardingAIModelsPrefetcher(),
            tryVPNFollowUpProvider: followUpProvider,
            nextStepsItems: NextStepsItemsVisibility(keyValueStore: MockThrowingKeyValueStore()),
            onboardingResumeStepStore: resumeStepStore.keyedStoring()
        )
    }

    private func waitForIntroType(_ type: OnboardingIntroViewState.Intro.IntroType, in sut: OnboardingIntroViewModel) async {
        for await state in sut.$state.values where state.intro?.type == type {
            return
        }
    }
}

// MARK: - Returning users: Quick Setup routing

@MainActor
@Suite("Onboarding Quick Setup routing")
struct OnboardingQuickSetupRoutingTests {

    private let onboardingManager = OnboardingManagerMock()
    private let pixelReporter = OnboardingPixelReporterMock()
    private let restorePromptHandler = MockRestorePromptHandler()
    private let contextualDaxDialogs = ContextualOnboardingLogicMock()
    private let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)
    private let featureFlagger = MockFeatureFlagger()
    private let resumeStore = MockKeyValueStore()
    private let pipManager = MockSystemSettingsPiPTutorialManager()
    private let searchExperience = OnboardingSearchExperience(keyValueStore: MockKeyValueStore())
    private let personalizationManager = MockOnboardingPersonalizationManager()

    init() {
        onboardingManager.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("In treatment, the returning-user buttons open Quick Setup and save it as the resume point", .timeLimit(.minutes(1)))
    func flagOnOpensQuickSetup() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()

        #expect(sut.returningUserIntroRouting() == .quickSetup)
        sut.showQuickSetupAction()

        #expect(sut.state.intro == .init(type: .quickSetupDialog(content: .mock), step: .hidden))
        #expect(resumeStore.object(forKey: OnboardingStorageKeys.resumeStep.rawValue) as? String == OnboardingResumeStep.quickSetup.rawValue)
    }

    @available(iOS 16, macOS 13, *)
    @Test("In treatment, Restore My Stuff restores and opens Quick Setup with the welcome engage pixel", .timeLimit(.minutes(1)))
    func flagOnRestoreOpensQuickSetup() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()

        sut.restoreSyncAccountAction()
        sut.continueAfterRestoreAction()

        #expect(restorePromptHandler.didCallRestoreSyncAccount)
        #expect(pixelReporter.didCallMeasureStartOnboardingCTAAction)
        #expect(sut.state.intro?.type == .quickSetupDialog(content: .mock))
    }

    @available(iOS 16, macOS 13, *)
    @Test("With no experiment, Restore My Stuff restores and enters the tutorial", .timeLimit(.minutes(1)))
    func flagOffRestoreEntersTutorial() {
        let sut = makeSUT()
        sut.onAppear()

        sut.restoreSyncAccountAction()
        sut.continueAfterRestoreAction()

        #expect(restorePromptHandler.didCallRestoreSyncAccount)
        #expect(pixelReporter.didCallMeasureStartOnboardingCTAAction)
        #expect(sut.state.intro?.type == .downloadReasonDialog(content: .mock))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Building the intro and Let's get started! don't enroll; the returning-user tap does", .timeLimit(.minutes(1)))
    func onlyTheTapEnrolls() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()
        #expect(!featureFlagger.didCallResolveCohort)
        #expect(featureFlagger.assignedCohorts.isEmpty)

        #expect(sut.returningUserIntroRouting() == .quickSetup)

        #expect(featureFlagger.assignedCohorts[.onboardingReinstallerQuickSetup] as? Cohort == .treatment)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Let's get started! doesn't enroll", .timeLimit(.minutes(1)))
    func startOnboardingDoesNotEnroll() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()

        sut.startOnboardingAction()

        #expect(!featureFlagger.didCallResolveCohort)
    }

    @available(iOS 16, macOS 13, *)
    @Test("In control, the returning-user buttons keep the skip screen and Restore My Stuff enters the tutorial", .timeLimit(.minutes(1)))
    func controlKeepsLegacyScreens() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.control
        let sut = makeSUT()
        sut.onAppear()

        #expect(sut.returningUserIntroRouting() == .legacy)
        sut.restoreSyncAccountAction()
        sut.continueAfterRestoreAction()

        #expect(featureFlagger.assignedCohorts[.onboardingReinstallerQuickSetup] as? Cohort == .control)
        #expect(sut.state.intro?.type == .downloadReasonDialog(content: .mock))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A saved Quick Setup checkpoint is cleared for a device in control, without enrolling again", .timeLimit(.minutes(1)))
    func controlClearsQuickSetupCheckpoint() {
        featureFlagger.assignedCohorts[.onboardingReinstallerQuickSetup] = Cohort.control
        resumeStore.set(OnboardingResumeStep.quickSetup.rawValue, forKey: OnboardingStorageKeys.resumeStep.rawValue)
        let sut = makeSUT()

        sut.onAppear()

        #expect(!featureFlagger.didCallResolveCohort)
        #expect(sut.state.intro?.type == .startOnboardingDialog(content: .mock, type: .skipTutorial))
        #expect(resumeStore.object(forKey: OnboardingStorageKeys.resumeStep.rawValue) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Start Browsing sends set_as_default_on only when the default browser row shows On", .timeLimit(.minutes(1)), arguments: [
        (String?("on"), ["set_as_default_on"]),
        (String?("off"), []),
        (String?.none, [])
    ])
    func startBrowsingSendsSetAsDefaultOn(savedStatus: String?, expectedMetrics: [String]) {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        if let savedStatus {
            resumeStore.set(savedStatus, forKey: OnboardingStorageKeys.quickSetupDefaultBrowserStatus.rawValue)
        }
        var firedMetrics: [String] = []
        let sut = makeSUT(fireExperimentPixel: { _, metric, _, _ in firedMetrics.append(metric) })
        sut.onAppear()
        sut.showQuickSetupAction()

        sut.confirmQuickSetupAction()

        #expect(firedMetrics == expectedMetrics)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Start Browsing finishes onboarding without the skip screen's pixels, even after the experiment ends", .timeLimit(.minutes(1)))
    func startBrowsingFinishesOnboarding() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()
        sut.showQuickSetupAction()
        var didComplete = false
        sut.onCompletingOnboardingIntro = { didComplete = true }
        featureFlagger.assignedCohorts = [:]

        sut.confirmQuickSetupAction()

        #expect(didComplete)
        #expect(tutorialSettings.hasSkippedOnboarding)
        #expect(contextualDaxDialogs.didCallDisableDaxDialogs)
        #expect(!pixelReporter.didCallMeasureConfirmSkipOnboardingCTAAction)
        #expect(resumeStore.object(forKey: OnboardingStorageKeys.resumeStep.rawValue) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off, Start Browsing on the skip screen still fires the skip pixels", .timeLimit(.minutes(1)))
    func legacyStartBrowsingFiresSkipPixels() {
        let sut = makeSUT()
        sut.onAppear()

        sut.confirmSkipOnboardingAction()

        #expect(pixelReporter.didCallMeasureConfirmSkipOnboardingCTAAction)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The default browser row opens the Set as Default video and Settings", .timeLimit(.minutes(1)))
    func defaultBrowserRowOpensSettings() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()
        sut.showQuickSetupAction()

        sut.quickSetupViewModel.rowTapped(.defaultBrowser)

        #expect(pipManager.capturedDestination == .defaultBrowser)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A saved Quick Setup checkpoint reopens Quick Setup for a device in treatment", .timeLimit(.minutes(1)))
    func resumesOnQuickSetup() {
        featureFlagger.assignedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        resumeStore.set(OnboardingResumeStep.quickSetup.rawValue, forKey: OnboardingStorageKeys.resumeStep.rawValue)
        let sut = makeSUT()

        sut.onAppear()

        #expect(sut.state.intro == .init(type: .quickSetupDialog(content: .mock), step: .hidden))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A saved Quick Setup checkpoint is cleared and the intro shows for a device not enrolled", .timeLimit(.minutes(1)))
    func flagOffClearsQuickSetupCheckpoint() {
        resumeStore.set(OnboardingResumeStep.quickSetup.rawValue, forKey: OnboardingStorageKeys.resumeStep.rawValue)
        let sut = makeSUT()

        sut.onAppear()

        #expect(sut.state.intro?.type == .startOnboardingDialog(content: .mock, type: .skipTutorial))
        #expect(resumeStore.object(forKey: OnboardingStorageKeys.resumeStep.rawValue) == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A saved Quick Setup checkpoint shows onboarding at launch", .timeLimit(.minutes(1)))
    func startupShowsOnboardingForQuickSetupCheckpoint() {
        resumeStore.set(OnboardingResumeStep.quickSetup.rawValue, forKey: OnboardingStorageKeys.resumeStep.rawValue)

        let decision = StartupOnboardingDecision(
            onboardingStatus: .notOverridden,
            tutorialSettings: MockTutorialSettings(hasSeenOnboarding: true),
            resumeStepStore: resumeStore.keyedStoring()
        )

        #expect(decision.shouldShowOnboarding)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Start Browsing with no pick in the Address bar sheet turns on Search & AI", .timeLimit(.minutes(1)))
    func startBrowsingWithoutPickTurnsOnSearchAndAI() {
        personalizationManager.isDuckAIEnabled = true
        let aiChatSettings = makeAIChatSettings()
        let sut = makeQuickSetupSUT()

        sut.confirmQuickSetupAction()
        applySearchExperienceChoice(to: aiChatSettings)

        #expect(sut.quickSetupViewModel.rows.contains { $0.item == .addressBarMode })
        #expect(aiChatSettings.isAIChatSearchInputUserSettingsEnabled)
        #expect(aiChatSettings.isAIChatAddressBarUserSettingsEnabled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Start Browsing after picking Search only turns off the Duck.ai toggle and leaves the AI button", .timeLimit(.minutes(1)))
    func startBrowsingAfterSearchOnlyTurnsOffToggleOnly() {
        personalizationManager.isDuckAIEnabled = true
        let aiChatSettings = makeAIChatSettings()
        let addressBarBefore = aiChatSettings.isAIChatAddressBarUserSettingsEnabled
        let sut = makeQuickSetupSUT()
        sut.quickSetupViewModel.rowTapped(.addressBarMode)
        sut.quickSetupViewModel.searchExperiencePickerViewModel.isSearchAndAIChatEnabled.wrappedValue = false
        sut.quickSetupViewModel.presentedSheet = nil

        sut.confirmQuickSetupAction()
        applySearchExperienceChoice(to: aiChatSettings)

        #expect(!aiChatSettings.isAIChatSearchInputUserSettingsEnabled)
        #expect(aiChatSettings.isAIChatAddressBarUserSettingsEnabled == addressBarBefore)
    }

    @available(iOS 16, macOS 13, *)
    @Test("In a Duck.ai flow, which has no Address bar row, Start Browsing turns on Search & AI", .timeLimit(.minutes(1)))
    func duckAIFlowStartBrowsingTurnsOnSearchAndAI() {
        personalizationManager.isDuckAIEnabled = true
        onboardingManager.selectsSearchAndAI = true
        searchExperience.storeAIChatSearchInputDuringOnboardingChoice(enable: false)
        let aiChatSettings = makeAIChatSettings()
        let sut = makeQuickSetupSUT()

        sut.confirmQuickSetupAction()
        applySearchExperienceChoice(to: aiChatSettings)

        #expect(!sut.quickSetupViewModel.rows.contains { $0.item == .addressBarMode })
        #expect(aiChatSettings.isAIChatSearchInputUserSettingsEnabled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off, Start Browsing on the skip screen turns on Search & AI as before", .timeLimit(.minutes(1)))
    func legacyStartBrowsingTurnsOnSearchAndAI() {
        personalizationManager.isDuckAIEnabled = true
        searchExperience.storeAIChatSearchInputDuringOnboardingChoice(enable: false)
        let aiChatSettings = makeAIChatSettings()
        let sut = makeSUT()
        sut.onAppear()

        sut.confirmSkipOnboardingAction()
        applySearchExperienceChoice(to: aiChatSettings)

        #expect(aiChatSettings.isAIChatSearchInputUserSettingsEnabled)
    }

    private func makeQuickSetupSUT() -> OnboardingIntroViewModel {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()
        sut.showQuickSetupAction()
        return sut
    }

    private func makeAIChatSettings() -> AIChatSettings {
        AIChatSettings(
            privacyConfigurationManager: PrivacyConfigurationManagerMock(),
            debugSettings: MockAIChatDebugSettings(),
            keyValueStore: MockKeyValueStore(),
            notificationCenter: NotificationCenter(),
            featureFlagger: MockFeatureFlagger(),
            pixelFiring: nil
        )
    }

    /// What the app does once Start Browsing has turned the Dax dialogs off.
    private func applySearchExperienceChoice(to aiChatSettings: AIChatSettings) {
        let daxDialogsSettings = MockDaxDialogsSettings()
        daxDialogsSettings.isDismissed = true
        let daxDialogs = DaxDialogs(
            settings: daxDialogsSettings,
            entityProviding: MockEntityProvider(),
            variantManager: MockVariantManager(isSupportedReturns: true),
            timeLimit: makeUnexpiredContextualOnboardingTimeLimit(),
            timeLimitReporter: OnboardingPixelReporterMock()
        )
        let handler = OnboardingSearchExperienceSelectionHandler(
            daxDialogs: daxDialogs,
            aiChatSettings: aiChatSettings,
            onboardingSearchExperienceProvider: searchExperience
        )
        daxDialogs.isDismissedPublisher.send(true)
        withExtendedLifetime(handler) {}
    }

    private func makeSUT(
        fireExperimentPixel: @escaping OnboardingQuickSetupExperimentMetrics.FireExperimentPixel = { _, _, _, _ in }
    ) -> OnboardingIntroViewModel {
        OnboardingIntroViewModel(
            defaultBrowserManager: MockDefaultBrowserManager(),
            contextualDaxDialogs: contextualDaxDialogs,
            pixelReporter: pixelReporter,
            onboardingManager: onboardingManager,
            systemSettingsPiPTutorialManager: pipManager,
            currentOnboardingStep: .introDialog(isReturningUser: true),
            onboardingSearchExperienceProvider: searchExperience,
            appIconProvider: { .defaultAppIcon },
            addressBarPositionStore: AddressBarPositionStore(.top),
            featureFlagger: featureFlagger,
            restorePromptHandler: restorePromptHandler,
            tutorialSettings: tutorialSettings,
            contentProvider: MockOnboardingIntroContentProvider(),
            personalizationManager: personalizationManager,
            aiModelsPrefetcher: MockOnboardingAIModelsPrefetcher(),
            tryVPNFollowUpProvider: MockOnboardingTryVPNFollowUpProvider(),
            nextStepsItems: NextStepsItemsVisibility(keyValueStore: MockThrowingKeyValueStore()),
            onboardingResumeStepStore: resumeStore.keyedStoring(),
            quickSetupExperimentMetrics: OnboardingQuickSetupExperimentMetrics(
                userDefaults: UserDefaults(suiteName: UUID().uuidString)!,
                fireExperimentPixel: fireExperimentPixel,
                fireExperimentPixelIfThresholdReached: { _, _, _, _ in }
            ),
            isIphone: true
        )
    }
}

// MARK: - Returning users: Quick Setup pixel

@MainActor
@Suite("Onboarding Quick Setup pixel")
struct OnboardingQuickSetupPixelTests {

    /// A fired onboarding pixel as the server receives it: the name, and `event` and `value` when set.
    struct Fired: Equatable, CustomStringConvertible {
        let name: String
        let event: String?
        let value: String?

        init(_ name: String, _ event: String? = nil, _ value: String? = nil) {
            self.name = name
            self.event = event
            self.value = value
        }

        var description: String { [name, event, value].compactMap { $0 }.joined(separator: " ") }
    }

    private let pixelKit = PixelKitMock()
    private let onboardingManager = OnboardingManagerMock()
    private let featureFlagger = MockFeatureFlagger()
    private let searchExperience = OnboardingSearchExperience(keyValueStore: MockKeyValueStore())
    private let personalizationManager = MockOnboardingPersonalizationManager()
    private let resumeStore = MockKeyValueStore()

    init() {
        onboardingManager.onboardingSteps = OnboardingStepsHelper.expectedDefaultFlowSteps(isReturningUser: true)
        personalizationManager.isDuckAIEnabled = true
    }

    @available(iOS 16, macOS 13, *)
    @Test("The shared event is onboarding_quick-setup with event, and value on clicked", .timeLimit(.minutes(1)))
    func eventEncoding() {
        let selection = OnboardingSharedPixelEvent.QuickSetupEvent.Selection(setAsDefault: .off, addToDock: .tapped, addressBar: .bottom, inputType: .searchAndDuckAI)

        #expect(OnboardingSharedPixelEvent.quickSetup(.shown).name == "onboarding_quick-setup")
        #expect(OnboardingSharedPixelEvent.quickSetup(.shown).parameters == ["event": "shown"])
        #expect(OnboardingSharedPixelEvent.quickSetup(.clicked(selection)).parameters == [
            "event": "clicked",
            "value": "set_as_default:off,add_to_dock:tapped,address_bar:bottom,input_type:search_and_duckai"
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A full pass through I've been here before fires welcome dismiss, shown, then clicked with the settings, and no tutorial or skip screen pixels", .timeLimit(.minutes(1)))
    func fullPassFiresOnlyQuickSetup() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()
        let beforeTap = firedOnboardingPixels.count

        // What the view does for "I've been here before".
        sut.skipOnboardingAction()
        sut.showQuickSetupAction()
        let quickSetup = sut.quickSetupViewModel
        quickSetup.rowTapped(.defaultBrowser)
        quickSetup.rowTapped(.addToDock)
        quickSetup.presentedSheet = nil
        quickSetup.rowTapped(.addressBarPosition)
        quickSetup.presentedSheet = nil
        quickSetup.rowTapped(.addressBarMode)
        quickSetup.searchExperiencePickerViewModel.isSearchAndAIChatEnabled.wrappedValue = false
        quickSetup.presentedSheet = nil
        sut.confirmQuickSetupAction()

        let position = AppUserDefaults().currentAddressBarPosition.rawValue
        #expect(Array(firedOnboardingPixels.dropFirst(beforeTap)) == [
            Fired("m_preonboarding_skip-onboarding-pressed"),
            Fired("onboarding_welcome", "clicked", "dismiss"),
            Fired("onboarding_quick-setup", "shown"),
            Fired("onboarding_quick-setup", "clicked", "set_as_default:unknown,add_to_dock:tapped,address_bar:\(position),input_type:search")
        ])
        #expect(quickSetupFrequencies == [.uniqueByNameAndParameters, .uniqueByNameAndParameters])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Restore My Stuff fires its restore pixel, welcome engage, then Quick Setup shown", .timeLimit(.minutes(1)))
    func restoreFiresRestorePixelThenShown() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()
        let beforeTap = firedOnboardingPixels.count

        sut.restoreSyncAccountAction()
        sut.continueAfterRestoreAction()

        #expect(Array(firedOnboardingPixels.dropFirst(beforeTap)) == [
            Fired("sync-auto-restore_onboarding_restore_tapped_unique"),
            Fired("onboarding_welcome", "clicked", "engage"),
            Fired("onboarding_quick-setup", "shown")
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The restore prompt's Skip fires its skip pixel, welcome dismiss, then Quick Setup shown", .timeLimit(.minutes(1)))
    func restorePromptSkipFiresSkipPixelsThenShown() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        let sut = makeSUT()
        sut.onAppear()
        let beforeTap = firedOnboardingPixels.count

        // What the view does for the restore prompt's "Skip".
        sut.restorePromptSkipAction()
        sut.skipOnboardingAction()
        sut.showQuickSetupAction()

        #expect(Array(firedOnboardingPixels.dropFirst(beforeTap)) == [
            Fired("sync-auto-restore_onboarding_skip_tapped_unique"),
            Fired("m_preonboarding_skip-onboarding-pressed"),
            Fired("onboarding_welcome", "clicked", "dismiss"),
            Fired("onboarding_quick-setup", "shown")
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("A Duck.ai flow reports the search_and_duckai it selects and an unopened dock sheet", .timeLimit(.minutes(1)))
    func duckAIFlowReportsSelectedSearchAndDuckAI() {
        featureFlagger.resolvedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        onboardingManager.selectsSearchAndAI = true
        searchExperience.storeAIChatSearchInputDuringOnboardingChoice(enable: false)
        let sut = makeSUT()
        sut.onAppear()
        sut.showQuickSetupAction()

        sut.confirmQuickSetupAction()

        let clicked = firedOnboardingPixels.filter { $0.name == "onboarding_quick-setup" && $0.event == "clicked" }
        #expect(clicked.count == 1)
        #expect(clicked.first?.value?.hasPrefix("set_as_default:unknown,add_to_dock:not_tapped,address_bar:") == true)
        #expect(clicked.first?.value?.hasSuffix(",input_type:search_and_duckai") == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Relaunching onto Quick Setup fires shown again, deduplicated by day bucket", .timeLimit(.minutes(1)))
    func resumeFiresShown() {
        featureFlagger.assignedCohorts[.onboardingReinstallerQuickSetup] = Cohort.treatment
        resumeStore.set(OnboardingResumeStep.quickSetup.rawValue, forKey: OnboardingStorageKeys.resumeStep.rawValue)
        let sut = makeSUT()

        sut.onAppear()

        #expect(firedOnboardingPixels.filter { $0.name == "onboarding_quick-setup" } == [Fired("onboarding_quick-setup", "shown")])
        #expect(quickSetupFrequencies == [.uniqueByNameAndParameters])
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off, the skip screen fires its pixels as before and Quick Setup fires none", .timeLimit(.minutes(1)))
    func flagOffSkipScreenUnchanged() {
        let sut = makeSUT()
        sut.onAppear()
        let beforeTap = firedOnboardingPixels.count

        // What the view does for "I've been here before", the skip screen appearing, then Start Browsing on it.
        sut.skipOnboardingAction()
        sut.skipOnboardingPresented()
        sut.confirmSkipOnboardingAction()

        #expect(Array(firedOnboardingPixels.dropFirst(beforeTap)) == [
            Fired("m_preonboarding_skip-onboarding-pressed"),
            Fired("onboarding_welcome", "clicked", "dismiss"),
            Fired("onboarding_skip-onboarding", "shown"),
            Fired("m_preonboarding_confirm-skip-onboarding-pressed"),
            Fired("onboarding_skip-onboarding", "clicked", "engage")
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("With the flag off, Show Tutorial fires the resume pixels as before", .timeLimit(.minutes(1)))
    func flagOffShowTutorialUnchanged() {
        let sut = makeSUT()
        sut.onAppear()
        sut.skipOnboardingAction()
        sut.skipOnboardingPresented()
        let beforeTap = firedOnboardingPixels.count

        sut.startOnboardingAction(isResumingOnboarding: true)

        let fired = Array(firedOnboardingPixels.dropFirst(beforeTap))
        #expect(Array(fired.prefix(2)) == [
            Fired("m_preonboarding_resume-onboarding-pressed"),
            Fired("onboarding_skip-onboarding", "clicked", "dismiss")
        ])
        #expect(!fired.contains { $0.name == "onboarding_quick-setup" })
    }

    private var firedOnboardingPixels: [Fired] {
        pixelKit.actualFireCalls.compactMap { call in
            guard call.pixel.name.contains("onboarding") else { return nil }
            return Fired(call.pixel.name, call.pixel.parameters?["event"], call.pixel.parameters?["value"])
        }
    }

    private var quickSetupFrequencies: [PixelKit.Frequency] {
        pixelKit.actualFireCalls.filter { $0.pixel.name == "onboarding_quick-setup" }.map(\.frequency)
    }

    private func makeSUT() -> OnboardingIntroViewModel {
        let sharedPixelHandler = OnboardingSharedPixelHandler(
            platform: .iOS,
            installTypeProvider: { .reinstall },
            installDateProvider: { nil },
            pixelFiring: pixelKit
        )
        let pixelReporter = OnboardingPixelReporter(
            pixelFiring: pixelKit,
            statisticsStore: MockStatisticsStore(),
            userDefaults: UserDefaults(suiteName: "OnboardingQuickSetupPixelTests")!,
            sharedPixelHandler: sharedPixelHandler,
            sharedPixelsStorage: InMemoryKeyValueStore().keyedStoring(),
            subscriptionManager: SubscriptionManagerMock()
        )
        return OnboardingIntroViewModel(
            defaultBrowserManager: MockDefaultBrowserManager(),
            contextualDaxDialogs: ContextualOnboardingLogicMock(),
            pixelReporter: pixelReporter,
            onboardingManager: onboardingManager,
            systemSettingsPiPTutorialManager: MockSystemSettingsPiPTutorialManager(),
            currentOnboardingStep: .introDialog(isReturningUser: true),
            onboardingSearchExperienceProvider: searchExperience,
            appIconProvider: { .defaultAppIcon },
            addressBarPositionStore: AddressBarPositionStore(.top),
            featureFlagger: featureFlagger,
            restorePromptHandler: MockRestorePromptHandler(),
            tutorialSettings: MockTutorialSettings(hasSeenOnboarding: false),
            contentProvider: MockOnboardingIntroContentProvider(),
            personalizationManager: personalizationManager,
            aiModelsPrefetcher: MockOnboardingAIModelsPrefetcher(),
            tryVPNFollowUpProvider: MockOnboardingTryVPNFollowUpProvider(),
            nextStepsItems: NextStepsItemsVisibility(keyValueStore: MockThrowingKeyValueStore()),
            onboardingResumeStepStore: resumeStore.keyedStoring(),
            isIphone: true
        )
    }
}
