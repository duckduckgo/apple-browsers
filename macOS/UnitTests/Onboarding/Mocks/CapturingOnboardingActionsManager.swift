//
//  CapturingOnboardingActionsManager.swift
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

import Foundation
import Onboarding
@testable import DuckDuckGo_Privacy_Browser

class CapturingOnboardingActionsManager: OnboardingActionsManaging {

    var configurationStub = OnboardingConfiguration(
        stepDefinitions: StepDefinitions(
            systemSettings: SystemSettings(rows: []),
            getStarted: GetStarted(options: [])
        ),
        steps: [],
        order: "",
        env: "environment",
        locale: "en",
        platform: .init(name: "")
    )

    var configuration: OnboardingConfiguration {
        isConfigurationRead = true
        return configurationStub
    }
    private var isConfigurationRead = false
    var configurationReadBeforeOnboardingStarted: Bool?

    var goToAddressBarCalled = false
    var goToSettingsCalled = false
    var addToDockCalled = false
    var importDataCalled = false
    var setAsDefaultCalled = false
    var setBookmarkBarCalled = false
    var setSessionRestoreCalled = false
    var setHomeButtonPositionCalled = false
    var setDuckAiInAddressBarCalled = false
    var installChromeExtensionCalled = false
    var onboardingStartedCalled = false
    var reportExceptionCalled = false
    var exceptionParams: [String: String] = [:]
    var completedStep: OnboardingSteps?
    var shownStep: OnboardingSteps?
    var bookmarkBarVisible: Bool?
    var homeButtonVisible: Bool?
    var sessionRestoreEnabled: Bool?
    var duckAiInAddressBarEnabled: Bool?
    var themeVariants: [ThemeName] = []
    var reportedTelemetryEvent: OnboardingUserScript.TelemetryEvent?
    var submittedQuery: OnboardingUserScript.SubmitQuery?
    var addedFavorites: [OnboardingUserScript.FavoriteSite]?
    var topSitesPickerAnswerStub = TopSitesPickerAnswer(show: false)

    func onboardingStarted() {
        onboardingStartedCalled = true
        configurationReadBeforeOnboardingStarted = isConfigurationRead
    }

    func goToAddressBar() {
        goToAddressBarCalled = true
    }

    func goToSettings() {
        goToSettingsCalled = true
    }

    func addToDock() {
        addToDockCalled = true
    }

    func importData() async -> Bool {
        importDataCalled = true
        return true
    }

    func setAsDefault() {
        setAsDefaultCalled = true
    }

    func setBookmarkBar(enabled: Bool) {
        setBookmarkBarCalled = true
        bookmarkBarVisible = enabled
    }

    func setSessionRestore(enabled: Bool) {
        setSessionRestoreCalled = true
        sessionRestoreEnabled = enabled
    }

    func setHomeButtonPosition(enabled: Bool) {
        setHomeButtonPositionCalled = true
        homeButtonVisible = enabled
    }

    func setThemeVariant(_ themeVariant: ThemeName) {
        themeVariants.append(themeVariant)
    }

    private(set) var personalizationChanges: [(setting: OnboardingPersonalizationSetting, enabled: Bool)] = []

    func setPersonalization(_ setting: OnboardingPersonalizationSetting, enabled: Bool) {
        personalizationChanges.append((setting, enabled))
    }

    private(set) var downloadReasons: [OnboardingDownloadReason] = []

    func setDownloadReason(_ reason: OnboardingDownloadReason) {
        downloadReasons.append(reason)
    }

    var aiSearchSettingsToReturn = OnboardingUserScript.AISearchSettings(searchAssist: true, hideAIImages: false)
    var adBlockingSettingsToReturn = OnboardingUserScript.AdBlockingSettings(youTubeAdBlocking: false, cookiePopUpProtection: true, acceptSomeCookies: false)
    var searchOrChatModeToReturn = OnboardingUserScript.SearchOrChatMode(mode: .both)

    func aiSearchSettings() -> OnboardingUserScript.AISearchSettings { aiSearchSettingsToReturn }
    func adBlockingSettings() -> OnboardingUserScript.AdBlockingSettings { adBlockingSettingsToReturn }
    func searchOrChatMode() -> OnboardingUserScript.SearchOrChatMode { searchOrChatModeToReturn }

    var aiModelsToReturn = OnboardingUserScript.AIModels(models: [])
    private(set) var pickedAIModels: [String] = []

    func aiModels() -> OnboardingUserScript.AIModels { aiModelsToReturn }
    func setAIModel(_ id: String) { pickedAIModels.append(id) }

    func setDuckAiInAddressBar(enabled: Bool) {
        setDuckAiInAddressBarCalled = true
        duckAiInAddressBarEnabled = enabled
    }

    func installChromeExtension() {
        installChromeExtensionCalled = true
    }

    func stepCompleted(step: OnboardingSteps) {
        completedStep = step
    }

    func stepShown(step: OnboardingSteps) {
        shownStep = step
    }

    var nextSteps: [String?] = []
    func nextStep(_ next: String?) {
        nextSteps.append(next)
    }

    func reportException(with param: [String: String]) {
        reportExceptionCalled = true
        exceptionParams = param
    }

    func reportTelemetryEvent(_ event: OnboardingUserScript.TelemetryEvent) {
        reportedTelemetryEvent = event
    }

    func submitQuery(_ query: OnboardingUserScript.SubmitQuery) {
        submittedQuery = query
    }

    func topSitesPickerAnswer() -> TopSitesPickerAnswer {
        topSitesPickerAnswerStub
    }

    func addFavorites(_ sites: [OnboardingUserScript.FavoriteSite]) {
        addedFavorites = sites
    }
}
