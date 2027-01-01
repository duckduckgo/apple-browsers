//
//  OnboardingManagerTests.swift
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

import AIChat
import Combine
import FeatureFlags_macOS
import Onboarding
@_spi(Testing) import Persistence
import PixelKit
@testable import PrivacyConfig
import PrivacyConfigTestsUtils
import SharedTestUtilities
import SwiftUI
import XCTest

@testable import DuckDuckGo_Privacy_Browser

class OnboardingManagerTests: XCTestCase {

    private var originalOnboardingFinished: Bool!
    var manager: OnboardingActionsManaging!
    var navigationDelegate: CapturingOnboardingNavigation!
    var pathStarter: CapturingPathStarter!
    var dockCustomization: CapturingDockCustomizer!
    var defaultBrowserProvider: CapturingDefaultBrowserProvider!
    var appearancePreferences: AppearancePreferences!
    var startupPreferences: StartupPreferences!
    var appearancePersistor: MockAppearancePreferencesPersistor!
    var fireButtonPreferencesPersistor: MockFireButtonPreferencesPersistor!
    var dataClearingPreferences: DataClearingPreferences!
    var startupPersistor: StartupPreferencesUserDefaultsPersistor!
    var importProvider: CapturingDataImportProvider!
    private var onboardingSharedPixelHandler: MockOnboardingSharedPixelHandler!
    private var chromeExtensionInstaller: MockThirdPartyBrowserExtensionInstalling!
    private var featureFlagger: MockFeatureFlagger!
    private var personalizationManager: MockOnboardingPersonalizationManager!
    private var resumeStore: MockKeyValueStore!
    private var aiModelsPrefetcher: MockOnboardingAIModelsPrefetcher!
    private var nativePrompts: [AIChatNativePrompt] = []
    private var segmentedExperimentMetricsFired: [String] = []

    @MainActor override func setUp() {
        originalOnboardingFinished = OnboardingActionsManager.isOnboardingFinished
        OnboardingActionsManager.isOnboardingFinished = false
        navigationDelegate = CapturingOnboardingNavigation()
        pathStarter = CapturingPathStarter()
        dockCustomization = CapturingDockCustomizer()
        defaultBrowserProvider = CapturingDefaultBrowserProvider()
        appearancePersistor = MockAppearancePreferencesPersistor()
        appearancePreferences = AppearancePreferences(persistor: appearancePersistor,
                                                      privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                                      featureFlagger: MockFeatureFlagger(),
                                                      aiChatMenuConfig: MockAIChatConfig())
        startupPersistor = StartupPreferencesUserDefaultsPersistor(keyValueStore: MockKeyValueStore())
        fireButtonPreferencesPersistor = MockFireButtonPreferencesPersistor()
        dataClearingPreferences = DataClearingPreferences(
            persistor: fireButtonPreferencesPersistor,
            fireproofDomains: MockFireproofDomains(domains: []),
            faviconManager: FaviconManagerMock(),
            windowControllersManager: WindowControllersManagerMock(),
            featureFlagger: MockFeatureFlagger(),
            aiChatHistoryCleaner: MockAIChatHistoryCleaner()
        )
        startupPreferences = StartupPreferences(pinningManager: MockPinningManager(), persistor: startupPersistor, appearancePreferences: appearancePreferences)
        importProvider = CapturingDataImportProvider()
        onboardingSharedPixelHandler = MockOnboardingSharedPixelHandler()
        chromeExtensionInstaller = MockThirdPartyBrowserExtensionInstalling()
        featureFlagger = MockFeatureFlagger()
        personalizationManager = MockOnboardingPersonalizationManager()
        resumeStore = MockKeyValueStore()
        aiModelsPrefetcher = MockOnboardingAIModelsPrefetcher()
        nativePrompts = []
        segmentedExperimentMetricsFired = []
        manager = makeManager(featureFlagger: featureFlagger)
    }

    override func tearDown() {
        UserDefaults.standard.set(originalOnboardingFinished, forKey: UserDefaultsWrapper<Bool>.Key.onboardingFinished.rawValue)

        manager = nil
        resumeStore = nil
        aiModelsPrefetcher = nil
        nativePrompts = []
        segmentedExperimentMetricsFired = []
        navigationDelegate = nil
        pathStarter = nil
        dockCustomization = nil
        defaultBrowserProvider = nil
        appearancePreferences = nil
        startupPreferences = nil
        appearancePersistor = nil
        dataClearingPreferences = nil
        fireButtonPreferencesPersistor = nil
        importProvider = nil
        onboardingSharedPixelHandler = nil
        chromeExtensionInstaller = nil
        featureFlagger = nil
        personalizationManager = nil
    }

    func testReturnsExpectedOnboardingConfig_WhenSearchOrChatFlagOff() {
        // Given
        let systemSettings = SystemSettings(rows: ["dock", "import"])
        let stepDefinitions = StepDefinitions(
            systemSettings: systemSettings,
            getStarted: GetStarted(options: [])
        )
        let expectedConfig = OnboardingConfiguration(
            stepDefinitions: stepDefinitions,
            steps: ["welcome", "getStarted", "makeDefaultSingle", "systemSettings", "customize", "addressBarMode"],
            order: "v4",
            env: "development",
            locale: "en",
            region: "GB",
            platform: .init(name: "macos")
        )

        // Then
        XCTAssertEqual(manager.configuration, expectedConfig)
    }

    @MainActor
    func testConfigurationSteps_WhenSearchOrChatFlagOn_AppendsSearchOrChat() {
        let manager = makeManager(enabledFlags: [.onboardingSearchOrChat], aiChatPreferencesStorage: MockAIChatPreferencesStorage(),
                                  homepageSearchModeSeedPersistor: HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore()))

        XCTAssertEqual(manager.configuration.steps, ["welcome", "getStarted", "makeDefaultSingle", "systemSettings", "customize", "addressBarMode", "searchOrChat"])
        XCTAssertEqual(manager.configuration.order, "v4")
    }

    func testConfiguration_EnrolsInSegmentedExperiment() {
        _ = manager.configuration

        XCTAssertTrue(featureFlagger.resolveCohortFlagRawValues.contains(FeatureFlag.onboardingSegmentedExperiment.rawValue))
    }

    @MainActor
    func testConfiguration_WhenThemeVariantFlagOff_OmitsCustomizeAndDoesNotEnroll() throws {
        let (manager, _, store) = try makeThemeVariantManager(isEnabled: false)

        XCTAssertNil(manager.configuration.stepDefinitions.themeVariantCustomization)
        XCTAssertNil(store.experiments?[FeatureFlag.onboardingThemeVariantExperiment.rawValue])
    }

    @MainActor
    func testConfiguration_WhenThemeVariantControl_EnrollsAndOmitsCustomize() throws {
        let (manager, _, store) = try makeThemeVariantManager(cohort: .control)

        XCTAssertNil(manager.configuration.stepDefinitions.themeVariantCustomization)
        XCTAssertEqual(store.experiments?[FeatureFlag.onboardingThemeVariantExperiment.rawValue]?.cohortID, "control")
    }

    @MainActor
    func testConfiguration_WhenThemeVariantCohortIsUnavailable_OmitsCustomize() throws {
        let (manager, _, store) = try makeThemeVariantManager(cohort: nil)

        XCTAssertNil(manager.configuration.stepDefinitions.themeVariantCustomization)
        XCTAssertNil(store.experiments?[FeatureFlag.onboardingThemeVariantExperiment.rawValue])
    }

    @MainActor
    func testConfiguration_WhenThemeVariantTreatment_SendsRowsAndCurrentColorWithoutChangingAppearance() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingThemeVariantCohort.treatment
        let appearance = appearancePreferences.themeAppearance
        let colors: [(ThemeName, String)] = [
            (.default, "default"), (.coolGray, "coolGray"), (.slateBlue, "slateBlue"), (.green, "green"),
            (.violet, "violet"), (.rose, "rose"), (.orange, "orange"), (.desert, "desert")
        ]

        for (color, expectedVariant) in colors {
            appearancePreferences.themeName = color

            XCTAssertEqual(manager.configuration.stepDefinitions.themeVariantCustomization, Customize(
                rows: ["theme", "bookmarks", "session-restore", "home-shortcut"],
                themeVariant: expectedVariant
            ))
            XCTAssertEqual(appearancePreferences.themeName, color)
            XCTAssertEqual(appearancePreferences.themeAppearance, appearance)
        }
    }

    @MainActor
    func testConfiguration_WhenThemeVariantFlagChanges_OnlyShowsCustomizeWhileEnabled() throws {
        let (manager, configManager, store) = try makeThemeVariantManager(isEnabled: false)

        for isEnabled in [false, true, false] {
            configManager.privacyConfig = try browserColorPrivacyConfig(isEnabled: isEnabled)

            XCTAssertEqual(manager.configuration.stepDefinitions.themeVariantCustomization != nil, isEnabled)
        }
        XCTAssertEqual(store.experiments?[FeatureFlag.onboardingThemeVariantExperiment.rawValue]?.cohortID, "treatment")
    }

    @MainActor
    func testConfiguration_WhenOnboardingFinished_DoesNotEnrollInThemeVariantExperiment() throws {
        let (manager, _, store) = try makeThemeVariantManager()
        OnboardingActionsManager.isOnboardingFinished = true

        XCTAssertNil(manager.configuration.stepDefinitions.themeVariantCustomization)
        XCTAssertNil(store.experiments?[FeatureFlag.onboardingThemeVariantExperiment.rawValue])
    }

    @MainActor
    func testConfiguration_WhenThemeVariantTreatmentResumes_KeepsAssignment() throws {
        let (manager, _, store) = try makeThemeVariantManager()
        XCTAssertNil(store.experiments)
        let firstConfiguration = manager.configuration
        let firstAssignment = store.experiments?[FeatureFlag.onboardingThemeVariantExperiment.rawValue]
        let resumedConfiguration = manager.configuration

        XCTAssertNotNil(firstConfiguration.stepDefinitions.themeVariantCustomization)
        XCTAssertEqual(resumedConfiguration, firstConfiguration)
        XCTAssertEqual(store.experiments?[FeatureFlag.onboardingThemeVariantExperiment.rawValue], firstAssignment)
    }

    @MainActor
    func testConfiguration_WhenSegmentedTreatment_AlsoSendsThemeVariantCustomization() throws {
        let (manager, _, _) = try makeThemeVariantManager(segmentedCohort: .treatment)

        let configuration = manager.configuration

        XCTAssertNotNil(configuration.paths)
        XCTAssertTrue(configuration.paths?.downloadReason.values.allSatisfy { $0.steps.contains("customize") } == true)
        XCTAssertEqual(configuration.stepDefinitions.themeVariantCustomization?.rows, ["theme", "bookmarks", "session-restore", "home-shortcut"])
    }

    @MainActor
    func testConfiguration_WhenTreatmentIsLocallyOverridden_ShowsCustomizeWhileRemoteFlagIsOff() throws {
        let (manager, _, _) = try makeThemeVariantManager(isEnabled: false, cohortOverride: "treatment")

        XCTAssertNotNil(manager.configuration.stepDefinitions.themeVariantCustomization)
    }

    func testConfiguration_WhenSegmentedControl_SendsDefaultStepsWithoutPaths() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.control

        XCTAssertEqual(manager.configuration.steps, ["welcome", "getStarted", "makeDefaultSingle", "systemSettings", "customize", "addressBarMode"])
        XCTAssertNil(manager.configuration.paths)
    }

    func testConfiguration_WhenNotEnrolledInSegmented_SendsNoPaths() {
        XCTAssertNil(manager.configuration.paths)
    }

    func testConfiguration_WhenSegmentedTreatment_SendsStepsUpToDownloadReason() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment

        XCTAssertEqual(manager.configuration.steps, ["welcome", "getStarted", "downloadReason"])
    }

    func testConfiguration_WhenSegmentedTreatment_SendsEachReasonPath() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment

        XCTAssertEqual(manager.configuration.paths, OnboardingPaths(downloadReason: [
            "browserPrivately": OnboardingPath(steps: ["makeDefaultSingle", "systemSettings", "customize", "addressBarMode"]),
            "privateAIChat": OnboardingPath(steps: ["makeDefaultSingle", "aiModel", "systemSettings", "customize", "newTabMode"]),
            "noAI": OnboardingPath(steps: ["makeDefaultSingle", "aiSearchSettings", "systemSettings", "customize", "keepDuckAI"]),
            "blockAds": OnboardingPath(steps: ["makeDefaultSingle", "adBlocking", "systemSettings", "customize", "addressBarMode"])
        ]))
    }

    @MainActor
    func testConfiguration_WhenSegmentedTreatment_AndSearchOrChatAndTopSitesPickerOn_AddsThemToThePaths() {
        let manager = makeManager(enabledFlags: [.onboardingSearchOrChat, .onboardingFavoritesStepExperiment],
                                  aiChatPreferencesStorage: MockAIChatPreferencesStorage(),
                                  homepageSearchModeSeedPersistor: HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore()),
                                  segmentedCohort: .treatment)

        XCTAssertEqual(manager.configuration.paths, OnboardingPaths(downloadReason: [
            "browserPrivately": OnboardingPath(steps: ["makeDefaultSingle", "systemSettings", "customize", "topSitesPicker", "addressBarMode", "searchOrChat"]),
            "privateAIChat": OnboardingPath(steps: ["makeDefaultSingle", "aiModel", "systemSettings", "customize", "newTabMode", "searchOrChat"]),
            "noAI": OnboardingPath(steps: ["makeDefaultSingle", "aiSearchSettings", "systemSettings", "customize", "topSitesPicker", "keepDuckAI", "searchOrChat"]),
            "blockAds": OnboardingPath(steps: ["makeDefaultSingle", "adBlocking", "systemSettings", "customize", "topSitesPicker", "addressBarMode", "searchOrChat"])
        ]))
    }

    func testReturnsExpectedOnboardingConfig_WhenChromeExtensionCanBeInstalled_AndFlagOn_IncludesChromeExtensionInstallOption() {
        // Given
        let featureFlagger = makeFeatureFlagger(flagOn: true)
        let managerWithFlagOn = makeChromeEligibleManager(featureFlagger: featureFlagger)

        // Then
        XCTAssertEqual(managerWithFlagOn.configuration.stepDefinitions.getStarted.options, ["chrome-extension-install"])
    }

    func testReturnsExpectedOnboardingConfig_WhenFlagOff_DoesNotIncludeChromeExtensionInstallOption() {
        // Given
        let managerWithFlagOff = makeChromeEligibleManager(featureFlagger: makeFeatureFlagger(flagOn: false))

        // Then
        XCTAssertTrue(managerWithFlagOff.configuration.stepDefinitions.getStarted.options.isEmpty)
    }

    func testReturnsExpectedOnboardingConfig_WhenChromeExtensionCannotBeInstalled_DoesNotIncludeChromeExtensionInstallOption() {
        // Given
        let featureFlagger = makeFeatureFlagger(flagOn: true)
        let managerWithFlagOn = makeChromeEligibleManager(featureFlagger: featureFlagger, canInstall: false)

        // Then
        XCTAssertTrue(managerWithFlagOn.configuration.stepDefinitions.getStarted.options.isEmpty)
    }

    func testReturnsExpectedOnboardingConfig_WhenDockCustomization_DoesNotSupportAddingToDock() {
        // Given
        dockCustomization.supportsAddingToDock = false
        let appStoreManager = OnboardingActionsManager(
            navigationDelegate: navigationDelegate,
            pathStarter: { [unowned self] in self.pathStarter },
            dockCustomization: dockCustomization,
            defaultBrowserProvider: defaultBrowserProvider,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            dataImportProvider: importProvider,
            bookmarkManager: MockBookmarkManager(),
            featureFlagger: MockFeatureFlagger(),
            topSitesPickerExperiment: TopSitesPickerExperiment(featureFlagger: MockFeatureFlagger(), bookmarkManager: MockBookmarkManager()),
            topSitesPickerFaviconSeeder: MockTopSitesPickerFaviconSeeder(),
            regionCode: { "GB" },
            onboardingSharedPixelHandler: onboardingSharedPixelHandler,
            chromeExtensionInstaller: chromeExtensionInstaller,
            resumeStorage: resumeStore.keyedStoring(),
            aiModelsPrefetcher: { [aiModelsPrefetcher] in aiModelsPrefetcher! },
            makePersonalizationManager: { [personalizationManager] in personalizationManager! }
        )
        let stepDefinitions = StepDefinitions(
            systemSettings: SystemSettings(rows: ["dock-instructions", "import"]),
            getStarted: GetStarted(options: [])
        )
        let expectedConfig = OnboardingConfiguration(
            stepDefinitions: stepDefinitions,
            steps: ["welcome", "getStarted", "makeDefaultSingle", "systemSettings", "customize", "addressBarMode"],
            order: "v4",
            env: "development",
            locale: "en",
            region: "GB",
            platform: .init(name: "macos")
        )

        // Then
        XCTAssertEqual(appStoreManager.configuration, expectedConfig)
    }

    @MainActor
    func testOnOnboardingStarted_UserInteractionIsPrevented() {
        // Given
        navigationDelegate.preventUserInteraction = false

        // When
        manager.onboardingStarted()

        // Then
        XCTAssertTrue(navigationDelegate.updatePreventUserInteractionCalled)
        XCTAssertTrue(navigationDelegate.preventUserInteraction ?? false)
    }

    func testGoToAddressBar_NavigatesToSearch() {
        // Given
        let isOnboardingFinished = UserDefaultsWrapper(key: .onboardingFinished, defaultValue: true)
        isOnboardingFinished.wrappedValue = false

        // When
        manager.goToAddressBar()

        // Then
        XCTAssertTrue(navigationDelegate.replaceTabCalled)
        XCTAssertEqual(navigationDelegate.tab?.url, URL.duckDuckGo)
        XCTAssertTrue(navigationDelegate.updatePreventUserInteractionCalled)
        XCTAssertFalse(navigationDelegate.preventUserInteraction ?? true)
        XCTAssertTrue(isOnboardingFinished.wrappedValue)
        // Without the junction no path is saved, so contextual onboarding runs as before.
        XCTAssertTrue(pathStarter.startedPaths.isEmpty)
    }

    func testSubmitQuery_Search_StartsSearchPathAndOpensResults() {
        // Given
        let isOnboardingFinished = UserDefaultsWrapper(key: .onboardingFinished, defaultValue: true)
        isOnboardingFinished.wrappedValue = false
        var tabReplacedWhenPathStarted: Bool?
        pathStarter.onStart = { [navigationDelegate] _ in tabReplacedWhenPathStarted = navigationDelegate?.replaceTabCalled }

        // When
        manager.submitQuery(.init(mode: .search, query: "best pizza", source: .typed))

        // Then
        XCTAssertEqual(pathStarter.startedPaths, [.search])
        XCTAssertEqual(pathStarter.startedQueries, ["best pizza"])
        XCTAssertEqual(tabReplacedWhenPathStarted, false)
        XCTAssertEqual(navigationDelegate.tab?.url, URL.makeSearchUrl(from: "best pizza"))
        XCTAssertFalse(navigationDelegate.preventUserInteraction ?? true)
        XCTAssertTrue(isOnboardingFinished.wrappedValue)
    }

    func testSubmitQuery_DuckAI_OpensDuckAIInOnboardingModeThenStartsDuckAIPath() throws {
        // Given
        let isOnboardingFinished = UserDefaultsWrapper(key: .onboardingFinished, defaultValue: true)
        isOnboardingFinished.wrappedValue = false
        var tabReplacedWhenPathStarted: Bool?
        pathStarter.onStart = { [navigationDelegate] _ in tabReplacedWhenPathStarted = navigationDelegate?.replaceTabCalled }

        // When
        manager.submitQuery(.init(mode: .duckAi, query: "Plan a day in London", source: .suggestion))

        // Then
        guard case .aiChat(let url, _) = navigationDelegate.tab?.content else {
            return XCTFail("Expected a Duck.ai tab")
        }
        let queryItems = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertTrue(queryItems.contains(URLQueryItem(name: "q", value: "Plan a day in London")))
        XCTAssertTrue(queryItems.contains(URLQueryItem(name: "flow", value: "desktop-app-onboarding")))
        XCTAssertEqual(pathStarter.startedPaths, [.duckAI])
        XCTAssertEqual(pathStarter.startedQueries, ["Plan a day in London"])
        XCTAssertEqual(tabReplacedWhenPathStarted, true)
        XCTAssertFalse(navigationDelegate.preventUserInteraction ?? true)
        XCTAssertTrue(isOnboardingFinished.wrappedValue)
    }

    func testSubmitQuery_EmptyQuery_LeavesOnboardingWithoutStartingAPath() {
        // When
        manager.submitQuery(.init(mode: .duckAi, query: "   ", source: .typed))

        // Then
        XCTAssertTrue(pathStarter.startedPaths.isEmpty)
        XCTAssertEqual(navigationDelegate.tab?.url, URL.duckDuckGo)
    }

    func testSubmitQuery_Search_DoesNotFocusAddressBar() {
        // When
        manager.submitQuery(.init(mode: .search, query: "best pizza", source: .typed))
        navigationDelegate.fireNavigationDidEnd()

        // Then
        XCTAssertFalse(navigationDelegate.focusOnAddressBarCalled)
    }

    func testGoToAddressBar_NavigatesToSearch_AndFocusOnBar() {
        // Given
        let isOnboardingFinished = UserDefaultsWrapper(key: .onboardingFinished, defaultValue: true)
        isOnboardingFinished.wrappedValue = false

        // When
        manager.goToAddressBar()

        // Then
        XCTAssertTrue(navigationDelegate.replaceTabCalled)
        XCTAssertEqual(navigationDelegate.tab?.url, URL.duckDuckGo)
        XCTAssertTrue(navigationDelegate.updatePreventUserInteractionCalled)
        XCTAssertFalse(navigationDelegate.preventUserInteraction ?? true)
        XCTAssertTrue(isOnboardingFinished.wrappedValue)

        // When
        navigationDelegate.fireNavigationDidEnd()

        // Then
        XCTAssertTrue(navigationDelegate.focusOnAddressBarCalled)
    }

    func test_WhenFireNavigationDidEndTwice_FocusOnBarIsCalledOnlyOnce() {
        // Given
        let isOnboardingFinished = UserDefaultsWrapper(key: .onboardingFinished, defaultValue: true)
        isOnboardingFinished.wrappedValue = false
        manager.goToAddressBar()
        navigationDelegate.fireNavigationDidEnd()
        XCTAssertTrue(navigationDelegate.focusOnAddressBarCalled)
        navigationDelegate.focusOnAddressBarCalled = false

        // When
        navigationDelegate.fireNavigationDidEnd()

        // Then
        XCTAssertFalse(navigationDelegate.focusOnAddressBarCalled)
    }

    func testGoToAddressBar_NavigatesToSettings() {
        // When
        manager.goToSettings()

        // Then
        XCTAssertTrue(navigationDelegate.replaceTabCalled)
        XCTAssertEqual(navigationDelegate.tab?.url, URL.settings)
    }

    @MainActor
    func testOnImportData_DataImportViewShown() async {
        // Given
        importProvider.didImport = true

        // When
        let didImport = await manager.importData()

        // Then
        XCTAssertTrue(importProvider.showImportWindowCalled)
        XCTAssertTrue(didImport)
    }

    func testOnAddToDock_IsAddedToDock() {
        // When
        manager.addToDock()

        // Then
        XCTAssertTrue(dockCustomization.isAddedToDock)
    }

    func testOnSetAsDefault_DefaultPromptShown() {
        // When
        manager.setAsDefault()

        // Then
        XCTAssertTrue(defaultBrowserProvider.presentDefaultBrowserPromptCalled)
    }

    func testOnSetBookmarksBar_andBarNotShown_ThenBarIsShown() {
        // When
        manager.setBookmarkBar(enabled: true)

        // Then
        XCTAssertTrue(appearancePersistor.showBookmarksBar)
    }

    func testOnSetBookmarksBar_andBarIsShown_ThenBarIsShown() {
        // Given
        appearancePreferences.showBookmarksBar = true

        // When
        manager.setBookmarkBar(enabled: false)

        // Then
        XCTAssertFalse(appearancePersistor.showBookmarksBar)
    }

    func testOnSetSessionRestore_andSessionRestoreOff_sessionRestorationSetOn() {
        // When
        manager.setSessionRestore(enabled: true)

        // Then
        XCTAssertTrue(startupPersistor.restorePreviousSession)
    }

    func testOnSetSessionRestore_andSessionRestoreOn_sessionRestorationSetOff() {
        // Given
        startupPreferences.restorePreviousSession = true

        // When
        manager.setSessionRestore(enabled: false)

        // Then
        XCTAssertFalse(startupPersistor.restorePreviousSession)
    }

    func testOnSetHomeButtonPosition_ifHidden_showHomeButton() {
        // When
        manager.setHomeButtonPosition(enabled: true)

        // Then
        XCTAssertEqual(self.appearancePersistor.homeButtonPosition, .left)
    }

    func testOnSetHomeButtonPosition_ifShown_hideHomeButton() {
        // Given
        startupPreferences.homeButtonPosition = .left

        // When
        manager.setHomeButtonPosition(enabled: false)

        // Then
        XCTAssertEqual(self.appearancePersistor.homeButtonPosition, .hidden)
    }

    @MainActor
    func testSetThemeVariant_PersistsEveryColorWithoutChangingAppearanceMode() {
        for appearance in ThemeAppearance.allCases {
            appearancePreferences.themeAppearance = appearance

            for color in ThemeName.allCasesSorted {
                manager.setThemeVariant(color)

                XCTAssertEqual(appearancePreferences.themeName, color)
                XCTAssertEqual(appearancePersistor.themeName, color.rawValue)
                XCTAssertEqual(appearancePreferences.themeAppearance, appearance)
                XCTAssertEqual(appearancePersistor.themeAppearance, appearance.rawValue)
            }
        }
    }

    @MainActor
    func testSetThemeVariant_SkipRestoresTheOriginalColorFromThePage() {
        let originalColor = ThemeName.coolGray
        appearancePreferences.themeName = originalColor
        manager.reportTelemetryEvent(.rowShown(.theme))
        manager.setThemeVariant(.violet)
        manager.setThemeVariant(.orange)
        XCTAssertEqual(appearancePreferences.themeName, .orange)

        manager.reportTelemetryEvent(.rowSkipped(.theme))
        manager.setThemeVariant(originalColor)

        XCTAssertEqual(appearancePreferences.themeName, originalColor)
        XCTAssertEqual(appearancePersistor.themeName, originalColor.rawValue)
    }

    @MainActor
    func testSetThemeVariant_CompletingCustomizationKeepsTheLastColor() {
        manager.setThemeVariant(.violet)
        manager.setThemeVariant(.orange)

        manager.stepCompleted(step: .customize)

        XCTAssertEqual(appearancePreferences.themeName, .orange)
        XCTAssertEqual(appearancePersistor.themeName, "orange")
    }

    @MainActor
    func testSetThemeVariant_SelectionIsLoadedByOtherAppearancePreferencesInstances() {
        manager.setThemeVariant(.violet)

        let reloadedPreferences = AppearancePreferences(
            persistor: appearancePersistor,
            privacyConfigurationManager: MockPrivacyConfigurationManager(),
            featureFlagger: MockFeatureFlagger(),
            aiChatMenuConfig: MockAIChatConfig()
        )

        XCTAssertEqual(reloadedPreferences.themeName, .violet)
        XCTAssertEqual(reloadedPreferences.themeAppearance, appearancePreferences.themeAppearance)
    }

    @MainActor
    func testCompletingThemeRowEnablesIconSyncOnlyAfterConfirmingANonDefaultColor() {
        manager.setThemeVariant(.violet)
        XCTAssertFalse(appearancePreferences.syncAppIconWithTheme)

        manager.reportTelemetryEvent(.rowCompleted(.theme))

        XCTAssertTrue(appearancePreferences.syncAppIconWithTheme)
        XCTAssertTrue(appearancePersistor.syncAppIconWithTheme)
    }

    @MainActor
    func testCompletingThemeRowWithDefaultColorPreservesIconSyncPreference() {
        for enabled in [false, true] {
            appearancePreferences.syncAppIconWithTheme = enabled
            manager.setThemeVariant(.default)

            manager.reportTelemetryEvent(.rowCompleted(.theme))

            XCTAssertEqual(appearancePreferences.syncAppIconWithTheme, enabled)
        }
    }

    @MainActor
    func testThemeSelectionIsRecordedOnThemeCompletionOnly() {
        let instrumentation = CapturingThemeVariantExperiment()
        let manager = makeManager(featureFlagger: featureFlagger, themeVariantExperiment: instrumentation)
        manager.onboardingStarted()
        manager.stepShown(step: .customize)
        manager.reportTelemetryEvent(.rowShown(.theme))
        manager.setThemeVariant(.orange)
        manager.setThemeVariant(.violet)
        XCTAssertEqual(instrumentation.events, [.customizeStepShown, .themeRowShown, .themeVariantChanged, .themeVariantChanged])

        manager.reportTelemetryEvent(.rowCompleted(.theme))
        XCTAssertEqual(instrumentation.events.last, .themeRowCompleted(currentThemeVariant: ThemeName.violet.rawValue))

        let eventsAfterNext = instrumentation.events
        for row in [OnboardingRow.bookmarks, .sessionRestore, .homeShortcut] {
            manager.reportTelemetryEvent(.rowShown(row))
            manager.reportTelemetryEvent(.rowCompleted(row))
        }
        XCTAssertEqual(instrumentation.events, eventsAfterNext)

        manager.stepCompleted(step: .customize)
        XCTAssertEqual(instrumentation.events.last, .customizeStepCompleted(currentThemeVariant: ThemeName.violet.rawValue))
    }

    @MainActor
    func testThemeSkipUsesTheRowStartingColorBeforeThePageRevertsThePreview() {
        let instrumentation = CapturingThemeVariantExperiment()
        let early = makeManager(featureFlagger: featureFlagger, themeVariantExperiment: instrumentation)
        let installed = makeManager(featureFlagger: featureFlagger, themeVariantExperiment: instrumentation)
        early.onboardingStarted()
        appearancePreferences.themeName = .violet
        early.reportTelemetryEvent(.rowShown(.theme))
        early.setThemeVariant(.orange)

        installed.reportTelemetryEvent(.rowSkipped(.theme))

        XCTAssertEqual(instrumentation.events.last, .themeRowSkipped(themeVariantAtRowStart: ThemeName.violet.rawValue))
        XCTAssertEqual(appearancePreferences.themeName, .orange)
        XCTAssertFalse(appearancePreferences.syncAppIconWithTheme)
    }

    @MainActor
    func testThemeSkipReportsTheStartingColorAfterThePageRevertsThePreview() {
        let instrumentation = CapturingThemeVariantExperiment()
        let manager = makeManager(featureFlagger: featureFlagger, themeVariantExperiment: instrumentation)
        manager.onboardingStarted()
        appearancePreferences.themeName = .violet
        manager.reportTelemetryEvent(.rowShown(.theme))
        manager.setThemeVariant(.orange)

        manager.setThemeVariant(.violet)
        manager.reportTelemetryEvent(.rowSkipped(.theme))

        XCTAssertEqual(instrumentation.events, [
            .themeRowShown, .themeVariantChanged, .themeVariantChanged,
            .themeRowSkipped(themeVariantAtRowStart: ThemeName.violet.rawValue)
        ])
        XCTAssertEqual(appearancePreferences.themeName, .violet)
    }

    @MainActor
    func testThemeSkipDoesNotUseTheStartingColorFromAPreviousOnboarding() {
        let instrumentation = CapturingThemeVariantExperiment()
        let manager = makeManager(featureFlagger: featureFlagger, themeVariantExperiment: instrumentation)
        manager.reportTelemetryEvent(.rowShown(.theme))

        manager.onboardingStarted()
        manager.reportTelemetryEvent(.rowSkipped(.theme))

        XCTAssertEqual(instrumentation.events.last, .themeRowSkipped(themeVariantAtRowStart: nil))
    }

    // MARK: Shared pixels

    @MainActor
    func testWelcomeShownPixelFired_WhenOnboardingStarted() {
        // When
        manager.onboardingStarted()

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.welcome(.shown)])
    }

    func testExpectedShownPixelsFired_WhenStepShown() {
        // When
        manager.stepShown(step: .welcome)
        manager.stepShown(step: .getStarted)
        manager.stepShown(step: .makeDefaultSingle)
        manager.stepShown(step: .systemSettings)
        manager.stepShown(step: .duckPlayerSingle)
        manager.stepShown(step: .customize)
        manager.stepShown(step: .addressBarMode)

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [
            .welcome(.shown),
            .setDefault(.shown),
            .duckPlayer(.shown),
            .customization(.shown),
            .searchExperience(.shown)
        ])
    }

    func testExpectedShownPixelsFired_WhenGetStartedStepShown_AndChromeOptionCanBeShown() {
        // Given
        let featureFlagger = makeFeatureFlagger(flagOn: true)
        let managerWithFlagOn = makeChromeEligibleManager(featureFlagger: featureFlagger)

        // When
        managerWithFlagOn.stepShown(step: .getStarted)

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.chromeExtensionInstall(.shown)])
    }

    func testChromeExtensionInstallShownPixelNotFired_WhenGetStartedStepShown_AndFlagOff() {
        // Given
        let featureFlagger = makeFeatureFlagger(flagOn: false)
        let managerWithFlagOff = makeChromeEligibleManager(featureFlagger: featureFlagger)

        // When
        managerWithFlagOff.stepShown(step: .getStarted)

        // Then
        XCTAssertTrue(onboardingSharedPixelHandler.eventsReceived.isEmpty)
    }

    @MainActor
    func testWhenFlagTurnsOffWhileRunningThenChromeExtensionInstallOptionDisappears() {
        // Given
        let featureFlagger = makeFeatureFlagger(flagOn: true)
        let chromeEligibleManager = makeChromeEligibleManager(featureFlagger: featureFlagger)
        chromeEligibleManager.onboardingStarted()
        XCTAssertEqual(chromeEligibleManager.configuration.stepDefinitions.getStarted.options, [OnboardingOption.chromeExtensionInstall.rawValue])

        // When
        featureFlagger.enabledFeatureFlags = []

        // Then
        XCTAssertTrue(chromeEligibleManager.configuration.stepDefinitions.getStarted.options.isEmpty)
        chromeEligibleManager.stepShown(step: .getStarted)
        XCTAssertFalse(onboardingSharedPixelHandler.eventsReceived.contains(.chromeExtensionInstall(.shown)))
        XCTAssertFalse(featureFlagger.resolveCohortFlagRawValues.contains(FeatureFlag.onboardingChromeExtension.rawValue))
    }

    func testSearchOrChatStep_FiresShownPixel_AndNothingOnCompletion() {
        manager.stepShown(step: .searchOrChat)
        manager.stepCompleted(step: .searchOrChat)

        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.searchChatToggle(.shown)])
    }

    @MainActor
    func testSubmitQuery_FiresSearchChatToggleClick_FromModeAndSource() {
        // A submit only happens when the search or chat step is shown, so the flag is on.
        let manager = makeManager(enabledFlags: [.onboardingSearchOrChat], aiChatPreferencesStorage: MockAIChatPreferencesStorage(),
                                  homepageSearchModeSeedPersistor: HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore()))
        let cases: [(OnboardingUserScript.SubmitQuery, OnboardingSharedPixelEvent.SuggestionOrCustomToggleEvent.Value)] = [
            (.init(mode: .search, query: "best pizza", source: .typed), .customSearch),
            (.init(mode: .search, query: "best pizza", source: .suggestion), .suggestedSearch),
            (.init(mode: .duckAi, query: "Plan a day in London", source: .typed), .customChat),
            (.init(mode: .duckAi, query: "Plan a day in London", source: .suggestion), .suggestedChat)
        ]
        for (query, value) in cases {
            onboardingSharedPixelHandler.reset()

            manager.submitQuery(query)

            XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.searchChatToggle(.clicked(value))], "\(query)")
        }
    }

    @MainActor
    func testSubmitQuery_EmptyQuery_FiresNoPixel() {
        // A submit only happens when the search or chat step is shown, so the flag is on.
        let manager = makeManager(enabledFlags: [.onboardingSearchOrChat], aiChatPreferencesStorage: MockAIChatPreferencesStorage(),
                                  homepageSearchModeSeedPersistor: HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore()))
        manager.submitQuery(.init(mode: .duckAi, query: "   ", source: .typed))

        XCTAssertTrue(onboardingSharedPixelHandler.eventsReceived.isEmpty)
    }

    @MainActor
    func testExpectedShownPixelsFired_WhenRowShownTelemetryEventReported() {
        // When
        manager.reportTelemetryEvent(.rowShown(.dock))
        manager.reportTelemetryEvent(.rowShown(.dockInstructions))
        manager.reportTelemetryEvent(.rowShown(.dataImport))

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [
            .addToDock(.shown),
            .addToDock(.shown),
            .importData(.shown)
        ])
    }

    @MainActor
    func testExpectedDismissPixelsFired_WhenRowSkippedTelemetryEventReported() {
        // When
        manager.reportTelemetryEvent(.rowSkipped(.dock))
        manager.reportTelemetryEvent(.rowSkipped(.dockInstructions))
        manager.reportTelemetryEvent(.rowSkipped(.dataImport))

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [
            .addToDock(.clicked(.dismiss)),
            .addToDock(.clicked(.dismiss)),
            .importData(.clicked(.dismiss))
        ])
    }

    func testOnlySetDefaultEngagePixelFired_WhenDefaultBrowserRequested() {
        // When
        manager.setAsDefault()

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.setDefault(.clicked(.engage))])

        // When
        manager.stepCompleted(step: .makeDefaultSingle)

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.setDefault(.clicked(.engage))])
    }

    func testSetDefaultDismissPixelFired_WhenDefaultBrowserStepCompleted_AndDefaultBrowserNotRequested() {
        // When
        manager.stepCompleted(step: .makeDefaultSingle)

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.setDefault(.clicked(.dismiss))])
    }

    func testAddToDockEngagePixelFired_WhenAddedToDock() {
        // When
        manager.addToDock()

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.addToDock(.clicked(.engage))])
    }

    // MARK: - Segmented experiment metrics

    func testSetAsDefault_FiresSegmentedExperimentSetDefaultMetric() {
        manager.setAsDefault()

        XCTAssertEqual(segmentedExperimentMetricsFired, ["set_default"])
    }

    func testAddToDock_FiresSegmentedExperimentAddToDockMetric() {
        manager.addToDock()

        XCTAssertEqual(segmentedExperimentMetricsFired, ["add_to_dock"])
    }

    @MainActor
    func testDockInstructionsShown_FiresSegmentedExperimentAddToDockMetric() {
        manager.reportTelemetryEvent(.dockInstructionsShown)

        XCTAssertEqual(segmentedExperimentMetricsFired, ["add_to_dock"])
    }

    @MainActor
    func testDockRowShownOrSkipped_DoesNotFireSegmentedExperimentMetric() {
        manager.reportTelemetryEvent(.rowShown(.dock))
        manager.reportTelemetryEvent(.rowSkipped(.dock))

        XCTAssertEqual(segmentedExperimentMetricsFired, [])
    }

    @MainActor
    func testFinishingOnboarding_FiresSegmentedExperimentOnboardingCompletedMetricOnce() {
        manager.goToAddressBar()
        manager.goToAddressBar()

        XCTAssertEqual(segmentedExperimentMetricsFired, ["onboarding_completed"])
    }

    @MainActor
    func testSetDownloadReason_FiresSegmentedExperimentSelectedMetricForThePickedReason() {
        manager.setDownloadReason(.noAI)
        manager.setDownloadReason(.blockAds)

        XCTAssertEqual(segmentedExperimentMetricsFired, ["download_reason_selected_no-ai", "download_reason_selected_ad-blocking"])
    }

    func testChromeExtensionInstallEngagePixelFiredAndExtensionInstallCalled_WhenChromeExtensionInstalled() async {
        // When
        manager.installChromeExtension()

        // Then
        XCTAssertTrue(chromeExtensionInstaller.installDDGExtensionCalled)
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.chromeExtensionInstall(.clicked(.engage))])
    }

    @MainActor
    func testAddToDockEngagePixelFired_WhenDockInstructionsShownTelemetryEventReported() {
        // When
        manager.reportTelemetryEvent(.dockInstructionsShown)

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.addToDock(.clicked(.engage))])
    }

    func testImportEngageAndConfirmedPixelsFired_WhenImportSuccessfullyCompleted() async {
        // When
        importProvider.didImport = true
        _ = await manager.importData()

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.importData(.clicked(.engage)), .importData(.confirmed)])
    }

    func testOnlyImportEngagePixelFired_WhenImportNotSuccessfullyCompleted() async {
        // When
        importProvider.didImport = false
        _ = await manager.importData()

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.importData(.clicked(.engage))])
    }

    @MainActor
    func testDuckPlayerEngagePixelFired_WhenDuckPlayerToggledTelemetryEventReported() {
        // When
        manager.reportTelemetryEvent(.duckPlayerToggled)

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.duckPlayer(.clicked(.engage))])
    }

    func testDuckPlayerEngagePixelFired_WhenDuckPlayerStepCompleted() {
        // When
        manager.stepCompleted(step: .duckPlayerSingle)

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.duckPlayer(.clicked(.engage))])
    }

    func testCustomizationClickedPixelFired_WithEnabledSettings_WhenCustomizeStepCompleted() {
        // When
        manager.setBookmarkBar(enabled: true)
        manager.setSessionRestore(enabled: false)
        manager.setHomeButtonPosition(enabled: true)
        manager.stepCompleted(step: .customize)

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.customization(.clicked([.bookmarksBar, .homeButton]))])
    }

    @MainActor
    func testSearchExperienceClickedPixelNotFiredAgainOnFinish_WhenSearchOrChatStepFollows() {
        let manager = makeManager(enabledFlags: [.onboardingSearchOrChat], aiChatPreferencesStorage: MockAIChatPreferencesStorage(),
                                  homepageSearchModeSeedPersistor: HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore()))

        manager.stepCompleted(step: .addressBarMode)
        manager.goToAddressBar()

        let addressBarClicks = onboardingSharedPixelHandler.eventsReceived.filter { if case .searchExperience(.clicked) = $0 { true } else { false } }
        XCTAssertEqual(addressBarClicks.count, 1)
        XCTAssertTrue(OnboardingActionsManager.isOnboardingFinished)
    }

    @MainActor
    func testSearchExperienceClickedPixelFired_WithAddressBarSetting_WhenAddressBarModeIsFinalStep() {
        // Given
        let featureFlagger = MockFeatureFlagger()
        let manager = OnboardingActionsManager(
            navigationDelegate: navigationDelegate,
            pathStarter: { [unowned self] in self.pathStarter },
            dockCustomization: dockCustomization,
            defaultBrowserProvider: defaultBrowserProvider,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            dataImportProvider: importProvider,
            bookmarkManager: MockBookmarkManager(),
            featureFlagger: featureFlagger,
            topSitesPickerExperiment: TopSitesPickerExperiment(featureFlagger: featureFlagger, bookmarkManager: MockBookmarkManager()),
            topSitesPickerFaviconSeeder: MockTopSitesPickerFaviconSeeder(),
            onboardingSharedPixelHandler: onboardingSharedPixelHandler,
            chromeExtensionInstaller: chromeExtensionInstaller,
            resumeStorage: resumeStore.keyedStoring(),
            aiModelsPrefetcher: { [aiModelsPrefetcher] in aiModelsPrefetcher! },
            makePersonalizationManager: { [personalizationManager] in personalizationManager! }
        )

        // When
        manager.setDuckAiInAddressBar(enabled: false)
        manager.goToAddressBar()

        // Then
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.searchExperience(.clicked(.searchOnly))])
    }

    // MARK: setDuckAiInAddressBar — NTP + homepage

    @MainActor
    func testSetDuckAiInAddressBar_WhenSearchOnly_HidesNtpToggleAndArmsHomepageSeedOff() {
        let storage = MockAIChatPreferencesStorage()
        let seedPersistor = HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore())
        let manager = makeManager(enabledFlags: [], aiChatPreferencesStorage: storage, homepageSearchModeSeedPersistor: seedPersistor)

        manager.setDuckAiInAddressBar(enabled: false)

        XCTAssertFalse(storage.showSearchAndDuckAIToggle)
        XCTAssertFalse(storage.showShortcutOnNewTabPage)
        XCTAssertEqual(seedPersistor.pendingShowSearchModeToggle, false)
    }

    @MainActor
    func testSetDuckAiInAddressBar_WhenSearchAndDuckAi_ShowsNtpToggleAndArmsHomepageSeedOn() {
        let storage = MockAIChatPreferencesStorage()
        let seedPersistor = HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore())
        let manager = makeManager(enabledFlags: [], aiChatPreferencesStorage: storage, homepageSearchModeSeedPersistor: seedPersistor)

        manager.setDuckAiInAddressBar(enabled: true)

        XCTAssertTrue(storage.showSearchAndDuckAIToggle)
        XCTAssertTrue(storage.showShortcutOnNewTabPage)
        XCTAssertEqual(seedPersistor.pendingShowSearchModeToggle, true)
    }

    @MainActor
    private func makeManager(enabledFlags: [FeatureFlag],
                             aiChatPreferencesStorage: AIChatPreferencesStorage,
                             homepageSearchModeSeedPersistor: HomepageSearchModeSeedPersistor,
                             segmentedCohort: FeatureFlag.OnboardingSegmentedCohort? = nil,
                             aiModelsPrefetcher: OnboardingAIModelsPrefetching? = nil) -> OnboardingActionsManager {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = enabledFlags
        featureFlagger.resolveCohortStub = segmentedCohort
        let prefetcher: OnboardingAIModelsPrefetching = aiModelsPrefetcher ?? self.aiModelsPrefetcher
        return OnboardingActionsManager(
            navigationDelegate: navigationDelegate,
            pathStarter: { [unowned self] in self.pathStarter },
            dockCustomization: dockCustomization,
            defaultBrowserProvider: defaultBrowserProvider,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            dataImportProvider: importProvider,
            bookmarkManager: MockBookmarkManager(),
            aiChatPreferencesStorage: aiChatPreferencesStorage,
            homepageSearchModeSeedPersistor: homepageSearchModeSeedPersistor,
            featureFlagger: featureFlagger,
            topSitesPickerExperiment: TopSitesPickerExperiment(featureFlagger: featureFlagger, bookmarkManager: MockBookmarkManager()),
            topSitesPickerFaviconSeeder: MockTopSitesPickerFaviconSeeder(),
            onboardingSharedPixelHandler: onboardingSharedPixelHandler,
            chromeExtensionInstaller: chromeExtensionInstaller,
            resumeStorage: resumeStore.keyedStoring(),
            aiModelsPrefetcher: { [prefetcher] in prefetcher },
            setNativePrompt: { [unowned self] in self.nativePrompts.append($0) },
            makePersonalizationManager: { [personalizationManager] in personalizationManager! }
        )
    }

    // MARK: - Personalization

    @MainActor
    func testSetPersonalization_WritesTheMatchingSetting() {
        let manager = makeManager(aiChatPreferencesStorage: MockAIChatPreferencesStorage())

        for setting in OnboardingPersonalizationSetting.allCases {
            for enabled in [true, false] {
                manager.setPersonalization(setting, enabled: enabled)

                XCTAssertEqual(personalizationValue(for: setting), enabled, "\(setting)")
            }
        }
    }

    @MainActor
    func testAISearchSettings_ReturnsTheCurrentValues() {
        personalizationManager.isSearchAssistEnabled = false
        personalizationManager.areAIGeneratedImagesHidden = true

        XCTAssertEqual(manager.aiSearchSettings(), .init(searchAssist: false, hideAIImages: true))
    }

    @MainActor
    func testAdBlockingSettings_ReturnsTheCurrentValues() {
        personalizationManager.isYouTubeAdBlockingEnabled = true
        personalizationManager.isCookiePopUpProtectionEnabled = true
        personalizationManager.isPopUpsWithoutOptOutsEnabled = false

        XCTAssertEqual(manager.adBlockingSettings(), .init(youTubeAdBlocking: true, cookiePopUpProtection: true, acceptSomeCookies: false))
    }

    @MainActor
    func testSearchOrChatMode_WhenDuckAIAndAddressBarToggleOn_IsBoth() {
        let storage = MockAIChatPreferencesStorage()
        storage.showSearchAndDuckAIToggle = true
        personalizationManager.isDuckAIEnabled = true

        XCTAssertEqual(makeManager(aiChatPreferencesStorage: storage).searchOrChatMode().mode, .both)
    }

    @MainActor
    func testSearchOrChatMode_WhenAddressBarToggleOff_IsSearch() {
        let storage = MockAIChatPreferencesStorage()
        storage.showSearchAndDuckAIToggle = false
        personalizationManager.isDuckAIEnabled = true

        XCTAssertEqual(makeManager(aiChatPreferencesStorage: storage).searchOrChatMode().mode, .search)
    }

    @MainActor
    func testSearchOrChatMode_WhenDuckAIOff_IsSearch() {
        let storage = MockAIChatPreferencesStorage()
        storage.showSearchAndDuckAIToggle = true
        personalizationManager.isDuckAIEnabled = false

        XCTAssertEqual(makeManager(aiChatPreferencesStorage: storage).searchOrChatMode().mode, .search)
    }

    @MainActor
    func testSetDownloadReason_AppliesThatReasonsDefaults() {
        let manager = makeManager(aiChatPreferencesStorage: MockAIChatPreferencesStorage())

        for reason in OnboardingDownloadReason.allCases {
            manager.setDownloadReason(reason)

            XCTAssertEqual(personalizationManager.appliedDefaults.last, reason)
        }
    }

    @MainActor
    func testSetDownloadReason_PrivateAIChat_TurnsOnTheAddressBarToggleAndOffersDuckAI() {
        let storage = MockAIChatPreferencesStorage()
        storage.showSearchAndDuckAIToggle = false
        let manager = makeManager(aiChatPreferencesStorage: storage)

        manager.setDownloadReason(.privateAIChat)

        XCTAssertTrue(storage.showSearchAndDuckAIToggle)
        XCTAssertEqual(manager.searchOrChatMode().mode, .duckAi)
    }

    // MARK: - Resume

    @MainActor
    func testConfiguration_WhenTreatmentLeftMidPath_SendsResumeAtTheStepShownLast() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment

        manager.setDownloadReason(.privateAIChat)
        manager.nextStep("makeDefaultSingle")
        manager.nextStep("systemSettings")

        XCTAssertEqual(manager.configuration.resume,
                       OnboardingResume(step: "downloadReason", path: "privateAIChat", substep: "systemSettings"))
    }

    @MainActor
    func testANewManager_KeepsTheSavedReasonsSearchOrChatMode() {
        manager.setDownloadReason(.privateAIChat)

        let relaunched = makeManager(aiChatPreferencesStorage: MockAIChatPreferencesStorage())

        XCTAssertEqual(relaunched.searchOrChatMode().mode, .duckAi)
    }

    @MainActor
    func testConfiguration_WhenNoReasonPicked_SendsNoResume_EvenAfterSteps() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment

        manager.nextStep("makeDefaultSingle")

        XCTAssertNil(manager.configuration.resume)
        XCTAssertNil(resumeStore.object(forKey: UserDefaultsKeys.onboardingResumeStep.rawValue))
    }

    @MainActor
    func testConfiguration_WhenReasonPickedButNoStepYet_SendsNoResume_AndKeepsTheReason() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment

        manager.setDownloadReason(.noAI)

        XCTAssertNil(manager.configuration.resume)
        XCTAssertEqual(resumeStore.object(forKey: UserDefaultsKeys.onboardingDownloadReason.rawValue) as? String, "noAI")
    }

    @MainActor
    func testPickingAnotherReason_DropsTheOldPathsStep() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment
        manager.setDownloadReason(.noAI)
        manager.nextStep("aiSearchSettings")

        manager.setDownloadReason(.blockAds)

        XCTAssertNil(manager.configuration.resume)
    }

    @MainActor
    func testResume_ClearedAfterTheLastStep_KeepsTheReason() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment
        manager.setDownloadReason(.blockAds)
        manager.nextStep("searchOrChat")

        manager.nextStep(nil)

        XCTAssertNil(manager.configuration.resume)
        XCTAssertNil(resumeStore.object(forKey: UserDefaultsKeys.onboardingResumeStep.rawValue))
        XCTAssertEqual(resumeStore.object(forKey: UserDefaultsKeys.onboardingDownloadReason.rawValue) as? String, "blockAds")
    }

    @MainActor
    func testResume_ClearedWhenOnboardingEnds_KeepsTheReason() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment
        let leaves: [@MainActor (any OnboardingActionsManaging) -> Void] = [
            { $0.submitQuery(.init(mode: .search, query: "ducks", source: .typed)) },
            { $0.goToAddressBar() },
            { $0.goToSettings() },
        ]
        for leave in leaves {
            OnboardingActionsManager.isOnboardingFinished = false
            manager.setDownloadReason(.browserPrivately)
            manager.nextStep("customize")

            leave(manager)

            XCTAssertNil(manager.configuration.resume)
            XCTAssertNil(resumeStore.object(forKey: UserDefaultsKeys.onboardingResumeStep.rawValue))
            XCTAssertEqual(resumeStore.object(forKey: UserDefaultsKeys.onboardingDownloadReason.rawValue) as? String, "browserPrivately")
        }
    }

    @MainActor
    func testConfiguration_WhenNoLongerInTreatment_SendsNoResume_AndDropsTheSavedStep() {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment
        manager.setDownloadReason(.privateAIChat)
        manager.nextStep("systemSettings")

        featureFlagger.resolveCohortStub = nil
        XCTAssertNil(manager.configuration.resume)
        XCTAssertEqual(resumeStore.object(forKey: UserDefaultsKeys.onboardingDownloadReason.rawValue) as? String, "privateAIChat")

        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment
        XCTAssertNil(manager.configuration.resume)
    }

    func testConfiguration_EncodesResumeForThePage_AndLeavesItOutWhenNil() throws {
        var config = OnboardingConfiguration(stepDefinitions: StepDefinitions(systemSettings: SystemSettings(rows: []), getStarted: GetStarted(options: [])),
                                             steps: [], order: "v4", env: "development", locale: "en", region: nil,
                                             platform: OnboardingPlatform(name: "macos"))
        let withoutResume = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        XCTAssertNil(withoutResume["resume"])

        config.resume = OnboardingResume(step: "downloadReason", path: "noAI", substep: "keepDuckAI")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        XCTAssertEqual(json["resume"] as? [String: String], ["step": "downloadReason", "path": "noAI", "substep": "keepDuckAI"])
    }

    @MainActor
    func testSetDownloadReason_NoAI_LeavesTheAddressBarToggleAlone() {
        let storage = MockAIChatPreferencesStorage()
        storage.showSearchAndDuckAIToggle = true
        let manager = makeManager(aiChatPreferencesStorage: storage)

        manager.setDownloadReason(.noAI)

        XCTAssertTrue(storage.showSearchAndDuckAIToggle)
    }

    @MainActor
    func testSetDuckAI_AlsoSetsTheAddressBarToggle() {
        for enabled in [true, false] {
            let storage = MockAIChatPreferencesStorage()
            storage.showSearchAndDuckAIToggle = !enabled
            let manager = makeManager(aiChatPreferencesStorage: storage)

            manager.setPersonalization(.duckAI, enabled: enabled)

            XCTAssertEqual(personalizationManager.isDuckAIEnabled, enabled)
            XCTAssertEqual(storage.showSearchAndDuckAIToggle, enabled)
        }
    }

    // MARK: - AI model

    /// In the order the models API lists them, which isn't the built-in order.
    private static var resolvedModels: OnboardingAIModelResponse {
        OnboardingAIModelResponse(models: [
            OnboardingAIModelOption(id: "claude-sonnet", provider: .anthropic, modelShortName: "Sonnet"),
            OnboardingAIModelOption(id: "tinfoil/gemma3", provider: .tinfoil, modelShortName: "Gemma"),
            OnboardingAIModelOption(id: "gpt-4o-mini", provider: .openai, modelShortName: "4o-mini"),
        ], defaultModelId: "gpt-4o-mini")
    }

    private var savedAIModel: String? {
        personalizationManager.selectedAIChatModelID
    }

    @MainActor
    func testAIModels_ListsTheResolvedModelsInOrder_AsThePageNamesThem() {
        aiModelsPrefetcher.resolvedModel = Self.resolvedModels

        XCTAssertEqual(manager.aiModels().models, [
            .init(id: "claude", name: "Claude"),
            .init(id: "gemma", name: "Gemma"),
            .init(id: "chatgpt", name: "ChatGPT"),
        ])
    }

    @MainActor
    func testAIModels_BeforeAnyFetch_ListsTheBuiltInModels() {
        let prefetcher = OnboardingAIModelsPrefetcher(service: FailingOnboardingAIModelsService())
        let manager = makeManager(enabledFlags: [], aiChatPreferencesStorage: MockAIChatPreferencesStorage(),
                                  homepageSearchModeSeedPersistor: HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore()),
                                  aiModelsPrefetcher: prefetcher)

        XCTAssertEqual(manager.aiModels().models.map(\.id), ["chatgpt", "claude", "gemma"])
    }

    @MainActor
    func testSetAIModel_SavesTheFirstModelOfThePickedProvider() {
        aiModelsPrefetcher.resolvedModel = Self.resolvedModels
        let expected = ["chatgpt": "gpt-4o-mini", "claude": "claude-sonnet", "gemma": "tinfoil/gemma3"]

        for (pick, modelId) in expected {
            manager.setAIModel(pick)

            XCTAssertEqual(savedAIModel, modelId, pick)
        }
    }

    @MainActor
    func testSetAIModel_WhenUnknownOrNotOffered_SavesNoModel() {
        aiModelsPrefetcher.resolvedModel = OnboardingAIModelResponse(models: [Self.resolvedModels.models[0]], defaultModelId: nil)

        for pick in ["somethingNew", "gemma"] {
            manager.setAIModel("claude")
            manager.setAIModel(pick)

            XCTAssertNil(savedAIModel, pick)
        }
    }

    // MARK: - Segmented onboarding pixels

    func testStepShown_SegmentedSteps_FireTheirShownPixels() {
        for step: OnboardingSteps in [.downloadReason, .aiModel, .aiSearchSettings, .adBlocking, .keepDuckAI, .newTabMode] {
            manager.stepShown(step: step)
        }

        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [
            .downloadChoice(.shown),
            .preferencesAIModel(.shown),
            .preferencesAISearch(.shown),
            .preferencesAdBlocking(.shown),
            .preferencesDuckAI(.shown),
            .preferencesAIToggleMode(.shown)
        ])
    }

    @MainActor
    func testSetDownloadReason_FiresTheReasonClick() {
        let expected: [OnboardingDownloadReason: OnboardingSharedPixelEvent.DownloadChoiceEvent.Value] = [
            .browserPrivately: .search, .privateAIChat: .aiChat, .noAI: .noAI, .blockAds: .adBlocking
        ]
        for (reason, value) in expected {
            onboardingSharedPixelHandler.reset()

            manager.setDownloadReason(reason)

            XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.downloadChoice(.clicked(value))], "\(reason)")
        }
    }

    @MainActor
    func testSetAIModel_FiresTheSavedModelsProvider_OrUnknown() {
        aiModelsPrefetcher.resolvedModel = OnboardingAIModelResponse(models: [Self.resolvedModels.models[0]], defaultModelId: nil)

        for (pick, provider) in [("claude", "anthropic"), ("gemma", "unknown"), ("somethingNew", "unknown")] {
            onboardingSharedPixelHandler.reset()

            manager.setAIModel(pick)

            XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.preferencesAIModel(.clicked(model: provider))], pick)
        }
    }

    @MainActor
    func testKeepDuckAIAndNewTabModeChoices_FireTheirClicks() {
        manager.setPersonalization(.duckAI, enabled: false)
        manager.setPersonalization(.duckAI, enabled: true)
        manager.setPersonalization(.newTabOpensDuckAI, enabled: true)
        manager.setPersonalization(.newTabOpensDuckAI, enabled: false)

        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [
            .preferencesDuckAI(.clicked(.off)),
            .preferencesDuckAI(.clicked(.on)),
            .preferencesAIToggleMode(.clicked(openNewTabsWithAIChat: true)),
            .preferencesAIToggleMode(.clicked(openNewTabsWithAIChat: false))
        ])
    }

    @MainActor
    func testSettingsToggles_FireNothing_CompletingTheStepFiresTheFinalValues() {
        manager.setPersonalization(.searchAssist, enabled: false)
        manager.setPersonalization(.hideAIImages, enabled: true)
        manager.setPersonalization(.youTubeAdBlocking, enabled: true)
        manager.setPersonalization(.cookiePopUpProtection, enabled: false)
        manager.setPersonalization(.acceptSomeCookies, enabled: true)
        XCTAssertTrue(onboardingSharedPixelHandler.eventsReceived.isEmpty)

        manager.stepCompleted(step: .aiSearchSettings)
        manager.stepCompleted(step: .adBlocking)

        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [
            .preferencesAISearch(.clicked(searchAssistEnabled: false, aiGeneratedImagesEnabled: false)),
            .preferencesAdBlocking(.clicked(youTubeAdBlockingEnabled: true, cookiePopUpProtectionEnabled: false, popUpsWithoutOptOutsEnabled: true))
        ])
    }

    func testCompletingChoiceSteps_FiresNoSecondClick() {
        for step: OnboardingSteps in [.downloadReason, .aiModel, .keepDuckAI, .newTabMode] {
            manager.stepCompleted(step: step)
        }

        XCTAssertTrue(onboardingSharedPixelHandler.eventsReceived.isEmpty)
    }

    @MainActor
    func testSetDownloadReason_FetchesTheModelsOnlyForPrivateAIChat() {
        for reason in OnboardingDownloadReason.allCases where reason != .privateAIChat {
            manager.setDownloadReason(reason)
        }
        XCTAssertEqual(aiModelsPrefetcher.prefetchCount, 0)

        manager.setDownloadReason(.privateAIChat)

        XCTAssertEqual(aiModelsPrefetcher.prefetchCount, 1)
    }

    @MainActor
    func testResumingOnTheAIChatPath_FetchesTheModels_OtherPathsDont() async {
        featureFlagger.resolveCohortStub = FeatureFlag.OnboardingSegmentedCohort.treatment
        manager.setDownloadReason(.blockAds)
        manager.nextStep("systemSettings")
        XCTAssertNotNil(manager.configuration.resume)

        manager.setDownloadReason(.privateAIChat)
        manager.nextStep("systemSettings")
        XCTAssertNotNil(manager.configuration.resume)
        for _ in 0..<10 { await Task.yield() }

        // One fetch when the reason was picked, one when resuming; none for block ads.
        XCTAssertEqual(aiModelsPrefetcher.prefetchCount, 2)
    }

    @MainActor
    func testSavedAIModel_ClearedAfterTheLastStep_AndByPickingAReason() {
        aiModelsPrefetcher.resolvedModel = Self.resolvedModels
        let clears: [@MainActor (any OnboardingActionsManaging) -> Void] = [
            { $0.nextStep(nil) },
            { $0.setDownloadReason(.privateAIChat) },
        ]
        for clear in clears {
            manager.setAIModel("claude")
            XCTAssertNotNil(savedAIModel)

            clear(manager)

            XCTAssertNil(savedAIModel)
        }
    }

    @MainActor
    func testSubmitQuery_DuckAI_WithTheSavedModel_SendsItWithThePrompt_AndKeepsTheOnboardingURL() throws {
        aiModelsPrefetcher.resolvedModel = Self.resolvedModels
        manager.setAIModel("claude")
        let relaunched = makeManager(aiChatPreferencesStorage: MockAIChatPreferencesStorage())

        relaunched.submitQuery(.init(mode: .duckAi, query: "Plan a day in London", source: .typed))

        XCTAssertEqual(nativePrompts, [.queryPrompt("Plan a day in London", autoSubmit: true, modelId: "claude-sonnet")])
        XCTAssertEqual(pathStarter.startedModelIDs, ["claude-sonnet"])
        guard case .aiChat(let url, _) = navigationDelegate.tab?.content else {
            return XCTFail("Expected a Duck.ai tab")
        }
        let queryItems = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertTrue(queryItems.contains(URLQueryItem(name: "q", value: "Plan a day in London")))
        XCTAssertTrue(queryItems.contains(URLQueryItem(name: "flow", value: "desktop-app-onboarding")))
    }

    @MainActor
    func testSubmitQuery_DuckAI_WithoutAModelDuckAIOffers_SendsNoPrompt() {
        let cases: [(saved: String?, offered: OnboardingAIModelResponse)] = [
            (nil, Self.resolvedModels),
            ("claude", OnboardingAIModelResponse(models: [Self.resolvedModels.models[2]], defaultModelId: nil)),
        ]
        for (saved, offered) in cases {
            OnboardingActionsManager.isOnboardingFinished = false
            aiModelsPrefetcher.resolvedModel = Self.resolvedModels
            if let saved { manager.setAIModel(saved) }
            aiModelsPrefetcher.fetchedModel = offered

            manager.submitQuery(.init(mode: .duckAi, query: "Plan a day in London", source: .typed))

            XCTAssertTrue(nativePrompts.isEmpty, "\(String(describing: saved))")
        }
        XCTAssertEqual(pathStarter.startedModelIDs, [nil, nil])
    }

    @MainActor
    func testSubmitQuery_DuckAI_BeforeTheFetchFinishes_SendsTheSavedModel() {
        aiModelsPrefetcher.resolvedModel = Self.resolvedModels
        manager.setAIModel("claude")
        // Resumed after a relaunch: only the built-in list so far, without the saved model.
        aiModelsPrefetcher.resolvedModel = OnboardingAIModelResponse(models: [Self.resolvedModels.models[2]], defaultModelId: nil)

        manager.submitQuery(.init(mode: .duckAi, query: "Plan a day in London", source: .typed))

        XCTAssertEqual(nativePrompts.count, 1)
        XCTAssertEqual(pathStarter.startedModelIDs, ["claude-sonnet"])
    }

    @MainActor
    func testSubmitQuery_Search_SendsNoPrompt_EvenWithASavedModel() {
        aiModelsPrefetcher.resolvedModel = Self.resolvedModels
        manager.setAIModel("chatgpt")

        manager.submitQuery(.init(mode: .search, query: "best pizza", source: .typed))

        XCTAssertTrue(nativePrompts.isEmpty)
    }

    @MainActor
    private func makeManager(aiChatPreferencesStorage: AIChatPreferencesStorage) -> OnboardingActionsManager {
        makeManager(enabledFlags: [], aiChatPreferencesStorage: aiChatPreferencesStorage,
                    homepageSearchModeSeedPersistor: HomepageSearchModeSeedUserDefaultsPersistor(keyValueStore: MockKeyValueStore()))
    }

    private func personalizationValue(for setting: OnboardingPersonalizationSetting) -> Bool {
        switch setting {
        case .searchAssist: personalizationManager.isSearchAssistEnabled
        case .hideAIImages: personalizationManager.areAIGeneratedImagesHidden
        case .duckAI: personalizationManager.isDuckAIEnabled
        case .newTabOpensDuckAI: personalizationManager.doesNewTabOpenWithAIChat
        case .youTubeAdBlocking: personalizationManager.isYouTubeAdBlockingEnabled
        case .cookiePopUpProtection: personalizationManager.isCookiePopUpProtectionEnabled
        case .acceptSomeCookies: personalizationManager.isPopUpsWithoutOptOutsEnabled
        }
    }

    // MARK: - Retired non-blocking onboarding

    func testMigrateRetiredNonBlockingOnboarding_WhenOldKeysExist_FinishesOnboardingAndClearsKeys() throws {
        for key in OnboardingActionsManager.retiredNonBlockingOnboardingKeys {
            OnboardingActionsManager.isOnboardingFinished = false
            let store = InMemoryThrowingKeyValueStore()
            try store.set(true, forKey: key)

            OnboardingActionsManager.migrateRetiredNonBlockingOnboarding(keyValueStore: store)

            XCTAssertTrue(OnboardingActionsManager.isOnboardingFinished, key)
            for oldKey in OnboardingActionsManager.retiredNonBlockingOnboardingKeys {
                XCTAssertNil(try store.object(forKey: oldKey), oldKey)
            }
        }
    }

    func testMigrateRetiredNonBlockingOnboarding_WhenNoOldKeys_KeepsOnboardingUnfinished() {
        OnboardingActionsManager.isOnboardingFinished = false

        OnboardingActionsManager.migrateRetiredNonBlockingOnboarding(keyValueStore: InMemoryThrowingKeyValueStore())

        XCTAssertFalse(OnboardingActionsManager.isOnboardingFinished)
    }

    // MARK: - Reset

    @MainActor
    func testOnboardingCanFinishAgainAfterResetWithoutQuitting() {
        manager.goToAddressBar()
        OnboardingActionsManager.isOnboardingFinished = false

        manager.onboardingStarted()
        XCTAssertEqual(navigationDelegate.preventUserInteraction, true)
        manager.goToAddressBar()

        XCTAssertTrue(OnboardingActionsManager.isOnboardingFinished)
        XCTAssertEqual(navigationDelegate.preventUserInteraction, false)
    }

    // MARK: - Top sites picker

    @MainActor
    func testTopSitesPickerAnswer_WhenFewerThanFiveFavoritesAndTreatment_ShowsStep() {
        let manager = makeTopSitesPickerManager(favoriteURLs: ["https://www.youtube.com/", "https://mail.google.com/"])

        let answer = manager.topSitesPickerAnswer()

        XCTAssertEqual(answer, TopSitesPickerAnswer(show: true))
    }

    @MainActor
    func testTopSitesPickerAnswer_WhenFiveFavorites_HidesStep() {
        let manager = makeTopSitesPickerManager(favoriteURLs: (1...5).map { "https://site\($0).com/" })

        let answer = manager.topSitesPickerAnswer()

        XCTAssertEqual(answer, TopSitesPickerAnswer(show: false))
    }

    @MainActor
    func testAddFavorites_WhenSiteIsBookmarkedWithTrailingSlash_MarksThatBookmarkAsFavorite() {
        let bookmark = Bookmark(id: UUID().uuidString, url: "https://www.youtube.com/", title: "YouTube", isFavorite: false)
        let bookmarkManager = MockBookmarkManager()
        bookmarkManager.bookmarkForVariantUrl = bookmark
        let manager = makeTopSitesPickerManager(bookmarkManager: bookmarkManager)

        manager.addFavorites([pickedSite("youtube")])

        XCTAssertIdentical(bookmarkManager.updateBookmarkCalled, bookmark)
        XCTAssertTrue(bookmark.isFavorite)
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.topSitesPicker(.clicked(siteCount: 1))])
    }

    @MainActor
    func testAddFavorites_TurnsOnBookmarksBar() {
        let manager = makeTopSitesPickerManager(bookmarkManager: MockBookmarkManager())
        appearancePreferences.showBookmarksBar = false

        manager.addFavorites([pickedSite("youtube")])

        XCTAssertTrue(appearancePreferences.showBookmarksBar)
    }

    @MainActor
    func testAddFavorites_SeedsFaviconsForThePickedSites() {
        let faviconSeeder = MockTopSitesPickerFaviconSeeder()
        let seeded = expectSeededSites(by: faviconSeeder)
        let manager = makeTopSitesPickerManager(bookmarkManager: MockBookmarkManager(), faviconSeeder: faviconSeeder)
        let sites = [pickedSite("youtube"), pickedSite("reddit")]

        manager.addFavorites(sites)

        wait(for: [seeded.expectation], timeout: 1)
        XCTAssertEqual(seeded.sites(), sites)
    }

    @MainActor
    func testAddFavorites_FiresTheCountOfAllPickedSites() {
        let manager = makeTopSitesPickerManager(bookmarkManager: MockBookmarkManager())

        manager.addFavorites([pickedSite("youtube"), pickedSite("example"), pickedSite("reddit")])

        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.topSitesPicker(.clicked(siteCount: 3))])
    }

    @MainActor
    func testStepShown_TopSitesPicker_FiresShown() {
        let manager = makeTopSitesPickerManager(bookmarkManager: MockBookmarkManager())

        manager.stepShown(step: .topSitesPicker)

        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.topSitesPicker(.shown)])
    }

    @MainActor
    func testStepCompleted_TopSitesPickerWithoutPickedSites_FiresDismissed() {
        let manager = makeTopSitesPickerManager(bookmarkManager: MockBookmarkManager())

        manager.stepCompleted(step: .topSitesPicker)

        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.topSitesPicker(.dismissed)])
    }

    @MainActor
    func testStepCompleted_TopSitesPickerAfterPickingSites_FiresOnlyThePickedSites() {
        let manager = makeTopSitesPickerManager(bookmarkManager: MockBookmarkManager())
        manager.addFavorites([pickedSite("youtube")])

        manager.stepCompleted(step: .topSitesPicker)

        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.topSitesPicker(.clicked(siteCount: 1))])
    }

    @MainActor
    func testAddFavorites_WhenASiteIsAlreadyAFavorite_KeepsItAndStillReportsIt() {
        let bookmarkManager = MockBookmarkManager()
        bookmarkManager.bookmarkForVariantUrl = Bookmark(id: UUID().uuidString, url: "https://www.youtube.com/", title: "YouTube", isFavorite: true)
        let manager = makeTopSitesPickerManager(bookmarkManager: bookmarkManager)

        manager.addFavorites([pickedSite("youtube")])

        XCTAssertNil(bookmarkManager.updateBookmarkCalled)
        XCTAssertEqual(onboardingSharedPixelHandler.eventsReceived, [.topSitesPicker(.clicked(siteCount: 1))])
    }
}

@MainActor
private extension OnboardingManagerTests {

    func makeManager(featureFlagger: FeatureFlagger, themeVariantExperiment: ThemeVariantExperimentInstrumentation? = nil) -> OnboardingActionsManager {
        OnboardingActionsManager(
            navigationDelegate: navigationDelegate,
            pathStarter: { [unowned self] in self.pathStarter },
            dockCustomization: dockCustomization,
            defaultBrowserProvider: defaultBrowserProvider,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            dataImportProvider: importProvider,
            bookmarkManager: MockBookmarkManager(),
            aiChatURL: { URL(string: "https://duckduckgo.com/?ia=chat&duckai=5")! },
            featureFlagger: featureFlagger,
            topSitesPickerExperiment: TopSitesPickerExperiment(featureFlagger: MockFeatureFlagger(), bookmarkManager: MockBookmarkManager()),
            themeVariantExperiment: themeVariantExperiment ?? ThemeVariantExperiment(
                featureFlagger: featureFlagger, keyValueStore: MockKeyValueStore(), fireExperimentPixel: { _, _, _, _ in }
            ),
            topSitesPickerFaviconSeeder: MockTopSitesPickerFaviconSeeder(),
            segmentedExperimentMetrics: OnboardingSegmentedExperimentMetrics(
                downloadReason: { nil },
                fireExperimentPixel: { [unowned self] _, metric, _, _ in self.segmentedExperimentMetricsFired.append(metric) },
                fireExperimentPixelIfThresholdReached: { _, _, _, _ in }
            ),
            regionCode: { "GB" },
            onboardingSharedPixelHandler: onboardingSharedPixelHandler,
            chromeExtensionInstaller: chromeExtensionInstaller,
            resumeStorage: resumeStore.keyedStoring(),
            aiModelsPrefetcher: { [aiModelsPrefetcher] in aiModelsPrefetcher! },
            setNativePrompt: { [unowned self] in self.nativePrompts.append($0) },
            makePersonalizationManager: { [personalizationManager] in personalizationManager! }
        )
    }

    func makeThemeVariantManager(
        isEnabled: Bool = true,
        cohort: FeatureFlag.OnboardingThemeVariantCohort? = .treatment,
        segmentedCohort: FeatureFlag.OnboardingSegmentedCohort? = nil,
        cohortOverride: String? = nil
    ) throws -> (OnboardingActionsManager, MockPrivacyConfigurationManager, ThemeVariantExperimentStore) {
        let config = try browserColorPrivacyConfig(isEnabled: isEnabled, cohort: cohort, segmentedCohort: segmentedCohort)
        let configManager = MockPrivacyConfigurationManager(privacyConfig: config)
        let store = ThemeVariantExperimentStore()
        let experimentManager = ExperimentCohortsManager(store: store, randomizer: { _ in 0 }, fireCohortAssigned: { _, _ in })
        let overrides = FeatureFlagLocalOverrides(
            keyValueStore: MockKeyValueStore(),
            actionHandler: FeatureFlagOverridesPublishingHandler<FeatureFlag>()
        )
        if let cohortOverride {
            overrides.setExperimentCohortOverride(for: FeatureFlag.onboardingThemeVariantExperiment, cohort: cohortOverride)
        }

        let previousMode = ProcessInfo.processInfo.environment["TESTS_FEATUREFLAGGER_MODE"]
        setenv("TESTS_FEATUREFLAGGER_MODE", "1", 1)
        defer {
            if let previousMode {
                setenv("TESTS_FEATUREFLAGGER_MODE", previousMode, 1)
            } else {
                unsetenv("TESTS_FEATUREFLAGGER_MODE")
            }
        }
        let flagger = DefaultFeatureFlagger(
            internalUserDecider: MockInternalUserDecider(),
            privacyConfigManager: configManager,
            localOverrides: overrides,
            allowOverrides: { true },
            experimentManager: experimentManager,
            for: FeatureFlag.self,
            clearOverridesForNonInternalUser: false
        )
        return (makeManager(featureFlagger: flagger), configManager, store)
    }

    func browserColorPrivacyConfig(
        isEnabled: Bool,
        cohort: FeatureFlag.OnboardingThemeVariantCohort? = .treatment,
        segmentedCohort: FeatureFlag.OnboardingSegmentedCohort? = nil
    ) throws -> AppPrivacyConfiguration {
        let json = """
        {
            "features": {
                "macOSBrowserConfig": {
                    "state": "enabled",
                    "features": {
                        "onboardingThemeVariantExperiment": {
                            "state": "\(isEnabled ? "enabled" : "disabled")",
                            "cohorts": [
                                {"name": "control", "weight": \(cohort == .control ? 1 : 0)},
                                {"name": "treatment", "weight": \(cohort == .treatment ? 1 : 0)}
                            ]
                        },
                        "onboardingSegmentedExperiment": {
                            "state": "\(segmentedCohort == nil ? "disabled" : "enabled")",
                            "cohorts": [
                                {"name": "control", "weight": \(segmentedCohort == .control ? 1 : 0)},
                                {"name": "treatment", "weight": \(segmentedCohort == .treatment ? 1 : 0)}
                            ]
                        }
                    }
                }
            }
        }
        """
        return AppPrivacyConfiguration(
            data: try PrivacyConfigurationData(data: Data(json.utf8)),
            identifier: "onboarding-browser-color-tests",
            localProtection: MockDomainsProtectionStore(),
            internalUserDecider: MockInternalUserDecider()
        )
    }
}

private final class CapturingThemeVariantExperiment: ThemeVariantExperimentInstrumentation {
    var events: [ThemeVariantExperimentMetrics.Event] = []

    func resolveCohort(initialThemeVariant: ThemeName) -> FeatureFlag.OnboardingThemeVariantCohort? { nil }
    func record(_ event: ThemeVariantExperimentMetrics.Event) { events.append(event) }
}

private final class ThemeVariantExperimentStore: ExperimentsDataStoring {
    var experiments: Experiments?
}

// MARK: - Chrome extension install test helpers

private extension OnboardingManagerTests {

    func makeChromeEligibleManager(
        featureFlagger: MockFeatureFlagger,
        canInstall: Bool = true
    ) -> OnboardingActionsManager {
        chromeExtensionInstaller.canInstallDDGExtension = canInstall
        return OnboardingActionsManager(
            navigationDelegate: navigationDelegate,
            pathStarter: { [unowned self] in self.pathStarter },
            dockCustomization: dockCustomization,
            defaultBrowserProvider: defaultBrowserProvider,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            dataImportProvider: importProvider,
            bookmarkManager: MockBookmarkManager(),
            featureFlagger: featureFlagger,
            topSitesPickerExperiment: TopSitesPickerExperiment(featureFlagger: featureFlagger, bookmarkManager: MockBookmarkManager()),
            topSitesPickerFaviconSeeder: MockTopSitesPickerFaviconSeeder(),
            onboardingSharedPixelHandler: onboardingSharedPixelHandler,
            chromeExtensionInstaller: chromeExtensionInstaller,
            resumeStorage: resumeStore.keyedStoring(),
            aiModelsPrefetcher: { [aiModelsPrefetcher] in aiModelsPrefetcher! },
            makePersonalizationManager: { [personalizationManager] in personalizationManager! }
        )
    }

    func makeFeatureFlagger(flagOn: Bool) -> MockFeatureFlagger {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.enabledFeatureFlags = flagOn ? [.onboardingChromeExtension] : []
        return featureFlagger
    }
}

// MARK: - Top sites picker test helpers

private extension OnboardingManagerTests {

    @MainActor
    func makeTopSitesPickerManager(favoriteURLs: [String]) -> OnboardingActionsManager {
        let favorites = favoriteURLs.map { Bookmark(id: UUID().uuidString, url: $0, title: $0, isFavorite: true) }
        return makeTopSitesPickerManager(bookmarkManager: MockBookmarkManager(list: BookmarkList(entities: favorites, favorites: favorites)))
    }

    @MainActor
    func makeTopSitesPickerManager(
        bookmarkManager: MockBookmarkManager,
        faviconSeeder: TopSitesPickerFaviconSeederProtocol = MockTopSitesPickerFaviconSeeder()
    ) -> OnboardingActionsManager {
        let featureFlagger = MockFeatureFlagger(
            featuresStub: [FeatureFlag.onboardingFavoritesStepExperiment.rawValue: true],
            resolveCohortStub: FeatureFlag.OnboardingFavoritesStepCohort.treatment,
            isAlreadyAssigned: false
        )
        return OnboardingActionsManager(
            navigationDelegate: navigationDelegate,
            pathStarter: { [unowned self] in self.pathStarter },
            dockCustomization: dockCustomization,
            defaultBrowserProvider: defaultBrowserProvider,
            appearancePreferences: appearancePreferences,
            startupPreferences: startupPreferences,
            dataImportProvider: importProvider,
            bookmarkManager: bookmarkManager,
            featureFlagger: featureFlagger,
            topSitesPickerExperiment: TopSitesPickerExperiment(featureFlagger: featureFlagger, bookmarkManager: bookmarkManager),
            topSitesPickerFaviconSeeder: faviconSeeder,
            onboardingSharedPixelHandler: onboardingSharedPixelHandler,
            chromeExtensionInstaller: chromeExtensionInstaller,
            resumeStorage: resumeStore.keyedStoring(),
            aiModelsPrefetcher: { [aiModelsPrefetcher] in aiModelsPrefetcher! },
            makePersonalizationManager: { [personalizationManager] in personalizationManager! }
        )
    }

    func pickedSite(_ id: String) -> OnboardingUserScript.FavoriteSite {
        OnboardingUserScript.FavoriteSite(id: id, url: URL(string: "https://www.\(id).com")!, title: id)
    }

    func expectSeededSites(by faviconSeeder: MockTopSitesPickerFaviconSeeder) -> (expectation: XCTestExpectation, sites: () -> [OnboardingUserScript.FavoriteSite]) {
        let expectation = expectation(description: "Favicons seeded")
        var seededSites: [OnboardingUserScript.FavoriteSite] = []
        faviconSeeder.onSeedFavicons = { sites in
            seededSites = sites
            expectation.fulfill()
        }
        return (expectation, { seededSites })
    }
}

@MainActor
final class MockOnboardingAIModelsPrefetcher: OnboardingAIModelsPrefetching {
    var resolvedModel = OnboardingAIModelResponse(models: [], defaultModelId: nil)
    var fetchedModel: OnboardingAIModelResponse?
    private(set) var prefetchCount = 0

    func prefetch() -> Task<Void, Never> {
        prefetchCount += 1
        return Task {}
    }
}

private final class FailingOnboardingAIModelsService: OnboardingAIModelsFetching {
    func fetchModels() async throws -> [OnboardingRemoteAIModel] {
        throw URLError(.notConnectedToInternet)
    }
}
