//
//  LaunchOptionsHandlerTests.swift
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

import Foundation
import UIKit
import PrivacyDashboard
import Testing
@testable import Core
import Persistence
import PrivacyConfig
import SitePermissions
@testable import DuckDuckGo

@Suite(.serialized)
final class LaunchOptionsHandlerTests {
    private static let suiteName = "testing_launchOptionsHandler"
    private let userDefaults: UserDefaults

    private class MockInternalUserStore: InternalUserStoring {
        var isInternalUser: Bool = false
    }

    init() {
        userDefaults = UserDefaults(suiteName: Self.suiteName)!
    }

    deinit {
        userDefaults.removePersistentDomain(forName: Self.suiteName)
    }

    // MARK: - isOnboardingCompleted

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func contextualOnboardingOverridesReadLimitsAndStartDate() {
        userDefaults.set("3", forKey: "contextualOnboardingMaxDays")
        userDefaults.set("2", forKey: "contextualOnboardingMaxAppOpens")
        userDefaults.set("1234567890", forKey: "contextualOnboardingStartDate")
        let sut = LaunchOptionsHandler(userDefaults: userDefaults)

        #expect(sut.contextualOnboardingMaxDays == 3)
        #expect(sut.contextualOnboardingMaxAppOpens == 2)
        #expect(sut.contextualOnboardingStartDate == Date(timeIntervalSince1970: 1234567890))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: ["0", "-1", "1.5", "true", "invalid", "999999999999999999999999"])
    func contextualOnboardingOverridesRejectInvalidLimits(value: String) {
        userDefaults.set(value, forKey: "contextualOnboardingMaxDays")
        userDefaults.set(value, forKey: "contextualOnboardingMaxAppOpens")
        let sut = LaunchOptionsHandler(userDefaults: userDefaults)

        #expect(sut.contextualOnboardingMaxDays == nil)
        #expect(sut.contextualOnboardingMaxAppOpens == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: ["nan", "inf", "invalid"])
    func contextualOnboardingOverridesRejectInvalidStartDate(value: String) {
        userDefaults.set(value, forKey: "contextualOnboardingStartDate")
        let sut = LaunchOptionsHandler(userDefaults: userDefaults)

        #expect(sut.contextualOnboardingStartDate == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnStatusOverriddenDeveloperCompletedTrueWhenIsOnboardingCompletedAndEnvironmentsOnboardingIsFalse() {
        // GIVEN
        let environment = ["ONBOARDING": "false"]
        let sut = LaunchOptionsHandler(environment: environment, userDefaults: userDefaults)

        // WHEN
        let result = sut.onboardingStatus

        // THEN
        #expect(result == .overridden(.developer(completed: true)))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnStatusOverriddenDeveloperCompletedFalseWhenIsOnboardingCompletedAndEnvironmentsOnboardingIsTrue() {
        // GIVEN
        let environment = ["ONBOARDING": "true"]
        let sut = LaunchOptionsHandler(environment: environment, userDefaults: userDefaults)

        // WHEN
        let result = sut.onboardingStatus

        // THEN
        #expect(result == .overridden(.developer(completed: false)))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnStatusOverriddenUITestsCompletedTrueWhenIsOnboardingCompletedAndDefaultsIsOnboardingCompletedIsTrue() {
        // GIVEN
        userDefaults.set("true", forKey: "isOnboardingCompleted")
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults)

        // WHEN
        let result = sut.onboardingStatus

        // THEN
        #expect(result == .overridden(.uiTests(completed: true)))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnStatusOverriddenCompletedFalseWhenIsOnboardingCompletedAndDefaultsIsOnboardingCompletedIsFalse() {
        // GIVEN
        userDefaults.set("false", forKey: "isOnboardingCompleted")
        let sut = LaunchOptionsHandler(userDefaults: userDefaults)

        // WHEN
        let result = sut.onboardingStatus

        // THEN
        #expect(result == .overridden(.uiTests(completed: false)))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnStatusNotOverriddenWhenIsOnboardingCompletedAndDefaultsAndEnvironmentAreNotDefined() {
        // GIVEN
        userDefaults.removeObject(forKey: "isOnboardingCompleted")
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults)

        // WHEN
        let result = sut.onboardingStatus

        // THEN
        #expect(result == .notOverridden)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testStartupOnboardingDecisionShowsOnboardingWhenNotOverriddenAndOnboardingNotSeen() {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)

        // WHEN
        let decision = StartupOnboardingDecision(onboardingStatus: .notOverridden, tutorialSettings: tutorialSettings)

        // THEN
        #expect(decision.shouldShowOnboarding)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testStartupOnboardingDecisionSkipsOnboardingWhenDeveloperOverrideMarksItCompleted() {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)

        // WHEN
        let decision = StartupOnboardingDecision(
            onboardingStatus: .overridden(.developer(completed: true)),
            tutorialSettings: tutorialSettings
        )

        // THEN
        #expect(!(decision.shouldShowOnboarding))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testStartupOnboardingDecisionShowsOnboardingWhenDeveloperOverrideMarksItIncomplete() {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: true)

        // WHEN
        let decision = StartupOnboardingDecision(
            onboardingStatus: .overridden(.developer(completed: false)),
            tutorialSettings: tutorialSettings
        )

        // THEN
        #expect(decision.shouldShowOnboarding)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testStartupOnboardingDecisionPersistsUITestCompletionOverride() {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: false)

        // WHEN
        let decision = StartupOnboardingDecision(
            onboardingStatus: .overridden(.uiTests(completed: true)),
            tutorialSettings: tutorialSettings
        )

        // THEN
        #expect(!(decision.shouldShowOnboarding))
        #expect(tutorialSettings.hasSeenOnboarding)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testStartupOnboardingDecisionPersistsUITestIncompleteOverride() {
        // GIVEN
        let tutorialSettings = MockTutorialSettings(hasSeenOnboarding: true)

        // WHEN
        let decision = StartupOnboardingDecision(
            onboardingStatus: .overridden(.uiTests(completed: false)),
            tutorialSettings: tutorialSettings
        )

        // THEN
        #expect(decision.shouldShowOnboarding)
        #expect(!(tutorialSettings.hasSeenOnboarding))
    }

    // MARK: - App Variant

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnAppVariantWhenAppVariantIsCalledAndDefaultsContainsAppVariant() {
        // GIVEN
        userDefaults.set("mb", forKey: "currentAppVariant")
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults)

        // WHEN
        let result = sut.appVariantName

        // THEN
        #expect(result == "mb")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnNilWhenAppVariantIsCalledAndDefaultsDoesNotContainsAppVariant() {
        // GIVEN
        userDefaults.removeObject(forKey: "currentAppVariant")
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults)

        // WHEN
        let result = sut.appVariantName

        // THEN
        #expect(result == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnNilWhenAppVariantIsCalledAndDefaultsContainsNullStringAppVariant() {
        // GIVEN
        userDefaults.set("null", forKey: "currentAppVariant")
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults)

        // WHEN
        let result = sut.appVariantName

        // THEN
        #expect(result == nil)
    }

    // MARK: - iPad 17.7.7 Issue

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldReturnDeveloperOverriddenCompletedWhenIpadAndOSIs17_7_7() throws {
        // GIVEN
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults, isIpad: true, systemVersion: "17.7.7")

        // WHEN
        let result = sut.onboardingStatus

        // THEN
        #expect(result == .overridden(.developer(completed: true)))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldNotReturnDeveloperOverriddenCompletedWhenIpadAndOSIsNot17_7_7() throws {
        // GIVEN
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults, isIpad: true, systemVersion: "17.7.6")

        // WHEN
        let result = sut.onboardingStatus

        // THEN
        #expect(result == .notOverridden)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testShouldNotReturnDeveloperOverriddenCompletedWhenIsNotIpadAndOSIs17_7_7() {
        // GIVEN
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults, isIpad: false, systemVersion: "17.7.7")

        // WHEN
        let result = sut.onboardingStatus

        // THEN
        #expect(result == .notOverridden)
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testAnimationOverrideRequiresUITestingAndExplicitOptIn() {
        let original = UIView.areAnimationsEnabled
        let argumentDomain = userDefaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer {
            UIView.setAnimationsEnabled(original)
            userDefaults.setVolatileDomain(argumentDomain, forName: UserDefaults.argumentDomain)
        }
        let key = LaunchOptionsHandler.disableAnimations
        // A saved preference must never act as a launch opt-in.
        userDefaults.set("true", forKey: key)
        for initiallyEnabled in [false, true] {
            for testing in [false, true] {
                for argument in [nil, "false", "true"] {
                    UIView.setAnimationsEnabled(initiallyEnabled)
                    var arguments = argumentDomain
                    arguments[key] = argument
                    userDefaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
                    let environment = testing ? ["UITEST_MODE": "1"] : [:]
                    let sut = LaunchOptionsHandler(environment: environment, userDefaults: userDefaults, arguments: [])
                    sut.applyUITestOverrides(featureFlagOverrideStore: userDefaults, configRolloutStore: userDefaults)
                    #expect(UIView.areAnimationsEnabled == (initiallyEnabled && !(testing && argument == "true")))
                }
            }
        }
    }

    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testProtectionFeedbackConfigurationRequiresUITestingAndOptIn() {
        let manager = PrivacyConfigurationManagerMock()
        let normal = ToggleReportingFeature(toggleReportingConfiguration: .init(privacyConfigurationManager: manager))
        for (testing, optIn) in [(false, true), (true, false), (true, true)] {
            let launchOptions = LaunchOptionsHandler(
                environment: testing ? ["UITEST_MODE": "1"] : [:], userDefaults: userDefaults, arguments: [])
            let configuration = ToggleReportingConfiguration.forApp(
                privacyConfigurationManager: manager, launchOptions: launchOptions,
                arguments: optIn ? ["-uiTestProtectionFeedback"] : [])
            let feature = ToggleReportingFeature(toggleReportingConfiguration: configuration)
            if testing && optIn {
                #expect(feature.isEnabled)
                #expect(feature.isDismissLogicEnabled)
                #expect(feature.dismissInterval == 48 * 60 * 60)
                #expect(feature.isPromptLimitLogicEnabled)
                #expect(feature.maxPromptCount == 3)
                var throttle = ToggleReportingStore(userDefaults: userDefaults)
                throttle.dismissedAt = nil
                throttle.promptWindowStart = nil
                throttle.promptCount = 0
                var reporting = ToggleReportingManager(feature: feature, store: throttle)
                #expect(reporting.shouldShowToggleReport)
                reporting.recordDismissal()
                #expect(!reporting.shouldShowToggleReport)
            } else {
                #expect(feature.isEnabled == normal.isEnabled)
                #expect(feature.dismissInterval == normal.dismissInterval)
                #expect(feature.maxPromptCount == normal.maxPromptCount)
            }
        }
    }

    // MARK: - UI Test Overrides

#if DEBUG
    @MainActor
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testWhenSitePermissionsAreSeededForUITestsThenRecordsCanBeCleared() throws {
        let argumentDomain = userDefaults.volatileDomain(forName: UserDefaults.argumentDomain)
        userDefaults.setVolatileDomain(
            ["sitePermissionsTestSeed": ["example.com": ["camera": "allow"]]],
            forName: UserDefaults.argumentDomain)
        defer { userDefaults.setVolatileDomain(argumentDomain, forName: UserDefaults.argumentDomain) }
        let store = SitePermissionsStore(storage: userDefaults.keyedStoring())
        let url = try #require(URL(string: "https://example.com"))
        let site = try #require(SitePermissionKey(committedURL: url))

        let normalLaunch = LaunchOptionsHandler(
            environment: [:], userDefaults: userDefaults, arguments: [], internalUserStore: MockInternalUserStore())
        normalLaunch.applyUITestOverrides(featureFlagOverrideStore: userDefaults, configRolloutStore: userDefaults)
        #expect(store.storedSites.isEmpty)

        let testLaunch = LaunchOptionsHandler(
            environment: ["UITEST_MODE": "1"], userDefaults: userDefaults, arguments: [], internalUserStore: MockInternalUserStore())
        testLaunch.applyUITestOverrides(featureFlagOverrideStore: userDefaults, configRolloutStore: userDefaults)
        #expect(store.decision(for: .camera, at: site) == .allow)

        store.clearSitePermissions()
        #expect(store.storedSites.isEmpty)
        #expect(userDefaults.dictionary(forKey: "sitePermissionsTestSeed") != nil)
    }
#endif

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testWhenNoOverridesPassedThenInternalUserNotEnabled() {
        // GIVEN
        let featureFlagStore = UserDefaults(suiteName: "testing_featureFlags")!
        let configStore = UserDefaults(suiteName: "testing_configRollout")!
        let mockInternalUserStore = MockInternalUserStore()
        let sut = LaunchOptionsHandler(
            environment: [:],
            userDefaults: userDefaults,
            arguments: [],
            internalUserStore: mockInternalUserStore
        )

        // WHEN
        sut.applyUITestOverrides(featureFlagOverrideStore: featureFlagStore, configRolloutStore: configStore)

        // THEN - No overrides applied, internal user should NOT be enabled
        #expect(!(mockInternalUserStore.isInternalUser))

        // Cleanup
        featureFlagStore.removePersistentDomain(forName: "testing_featureFlags")
        configStore.removePersistentDomain(forName: "testing_configRollout")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testWhenFeatureFlagOverrideIsPassedThenItIsAppliedWithoutEnablingInternalUser() {
        // GIVEN
        userDefaults.set("true", forKey: "ff.uiTestFeatureFlag")
        let featureFlagStore = UserDefaults(suiteName: "testing_featureFlags")!
        let configStore = UserDefaults(suiteName: "testing_configRollout")!
        let mockInternalUserStore = MockInternalUserStore()
        let sut = LaunchOptionsHandler(
            environment: [:],
            userDefaults: userDefaults,
            arguments: ["-ff.uiTestFeatureFlag", "true"],
            internalUserStore: mockInternalUserStore
        )

        // WHEN
        sut.applyUITestOverrides(featureFlagOverrideStore: featureFlagStore, configRolloutStore: configStore)

        // THEN
        #expect(featureFlagStore.bool(forKey: "localOverrideUiTestFeatureFlag"))
        #expect(!(mockInternalUserStore.isInternalUser))

        // Cleanup
        featureFlagStore.removePersistentDomain(forName: "testing_featureFlags")
        configStore.removePersistentDomain(forName: "testing_configRollout")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testWhenALaunchProfileSetsAFeatureFlagArgumentThenItIsApplied() {
        let argumentDomain = userDefaults.volatileDomain(forName: UserDefaults.argumentDomain)
        userDefaults.setVolatileDomain(argumentDomain.merging(["ff.uiTestFeatureFlag": "true"]) { $1 },
                                       forName: UserDefaults.argumentDomain)
        defer { userDefaults.setVolatileDomain(argumentDomain, forName: UserDefaults.argumentDomain) }
        let featureFlagStore = UserDefaults(suiteName: "testing_featureFlags")!
        defer { featureFlagStore.removePersistentDomain(forName: "testing_featureFlags") }
        let sut = LaunchOptionsHandler(environment: [:], userDefaults: userDefaults, arguments: [],
                                       internalUserStore: MockInternalUserStore())

        sut.applyUITestOverrides(featureFlagOverrideStore: featureFlagStore, configRolloutStore: featureFlagStore)

        #expect(featureFlagStore.bool(forKey: "localOverrideUiTestFeatureFlag"))
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testWhenExperimentCohortOverrideIsPassedThenItIsAppliedWithoutEnablingInternalUser() {
        // GIVEN
        userDefaults.set("treatment", forKey: "experiment.uiTestExperiment")
        let featureFlagStore = UserDefaults(suiteName: "testing_featureFlags")!
        let configStore = UserDefaults(suiteName: "testing_configRollout")!
        let mockInternalUserStore = MockInternalUserStore()
        let sut = LaunchOptionsHandler(
            environment: [:],
            userDefaults: userDefaults,
            arguments: ["-experiment.uiTestExperiment", "treatment"],
            internalUserStore: mockInternalUserStore
        )

        // WHEN
        sut.applyUITestOverrides(featureFlagOverrideStore: featureFlagStore, configRolloutStore: configStore)

        // THEN
        #expect(featureFlagStore.string(forKey: "localOverrideUiTestExperiment_cohort") == "treatment")
        #expect(!(mockInternalUserStore.isInternalUser))

        // Cleanup
        featureFlagStore.removePersistentDomain(forName: "testing_featureFlags")
        configStore.removePersistentDomain(forName: "testing_configRollout")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testWhenConfigRolloutOverrideIsPassedThenItIsAppliedWithoutEnablingInternalUser() {
        // GIVEN
        userDefaults.set("true", forKey: "config.rollout.duckPlayer.enableDuckPlayer")
        let featureFlagStore = UserDefaults(suiteName: "testing_featureFlags")!
        let configStore = UserDefaults(suiteName: "testing_configRollout")!
        let mockInternalUserStore = MockInternalUserStore()
        let sut = LaunchOptionsHandler(
            environment: [:],
            userDefaults: userDefaults,
            arguments: ["-config.rollout.duckPlayer.enableDuckPlayer", "true"],
            internalUserStore: mockInternalUserStore
        )

        // WHEN
        sut.applyUITestOverrides(featureFlagOverrideStore: featureFlagStore, configRolloutStore: configStore)

        // THEN
        #expect(configStore.bool(forKey: "config.duckPlayer.enableDuckPlayer.enabled"))
        #expect(!(mockInternalUserStore.isInternalUser))

        // Cleanup
        featureFlagStore.removePersistentDomain(forName: "testing_featureFlags")
        configStore.removePersistentDomain(forName: "testing_configRollout")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testWhenIsInternalUserArgIsTrueThenInternalUserIsEnabled() {
        // GIVEN
        userDefaults.set("true", forKey: "isInternalUser")
        let featureFlagStore = UserDefaults(suiteName: "testing_featureFlags")!
        let configStore = UserDefaults(suiteName: "testing_configRollout")!
        let mockInternalUserStore = MockInternalUserStore()
        let sut = LaunchOptionsHandler(
            environment: [:],
            userDefaults: userDefaults,
            arguments: ["-isInternalUser", "true"],
            internalUserStore: mockInternalUserStore
        )

        // WHEN
        sut.applyUITestOverrides(featureFlagOverrideStore: featureFlagStore, configRolloutStore: configStore)

        // THEN
        #expect(mockInternalUserStore.isInternalUser)

        // Cleanup
        featureFlagStore.removePersistentDomain(forName: "testing_featureFlags")
        configStore.removePersistentDomain(forName: "testing_configRollout")
    }

    /// Verifies the one-way semantics of `-isInternalUser`: the arg can only set the flag to `true`.
    /// Passing `false` (or any non-"true" value) is a no-op. To detect "no-op", the mock starts at `true`
    /// and the assertion checks it stayed `true`. Off is the default state, set by absence of the arg.
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func testWhenIsInternalUserArgIsFalseThenInternalUserStoreIsNotModified() {
        // GIVEN
        userDefaults.set("false", forKey: "isInternalUser")
        let featureFlagStore = UserDefaults(suiteName: "testing_featureFlags")!
        let configStore = UserDefaults(suiteName: "testing_configRollout")!
        let mockInternalUserStore = MockInternalUserStore()
        mockInternalUserStore.isInternalUser = true
        let sut = LaunchOptionsHandler(
            environment: [:],
            userDefaults: userDefaults,
            arguments: ["-isInternalUser", "false"],
            internalUserStore: mockInternalUserStore
        )

        // WHEN
        sut.applyUITestOverrides(featureFlagOverrideStore: featureFlagStore, configRolloutStore: configStore)

        // THEN
        #expect(mockInternalUserStore.isInternalUser)

        // Cleanup
        featureFlagStore.removePersistentDomain(forName: "testing_featureFlags")
        configStore.removePersistentDomain(forName: "testing_configRollout")
    }

}
