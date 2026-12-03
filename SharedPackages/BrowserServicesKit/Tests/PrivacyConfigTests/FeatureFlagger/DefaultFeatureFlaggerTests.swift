//
//  DefaultFeatureFlaggerTests.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import Combine
import PrivacyConfig
import PrivacyConfigTestsUtils
import XCTest

final class CapturingFeatureFlagOverriding: FeatureFlagLocalOverriding {

    var overrideCalls: [any FeatureFlagDescribing] = []
    var toggleOverrideCalls: [any FeatureFlagDescribing] = []
    var clearOverrideCalls: [any FeatureFlagDescribing] = []
    var clearAllOverrideCallCount: Int = 0

    var override: (any FeatureFlagDescribing) -> Bool? = { _ in nil }
    var experimentOverride: (any FeatureFlagDescribing) -> CohortID? = { _ in nil }

    var actionHandler: any FeatureFlagLocalOverridesHandling = CapturingFeatureFlagLocalOverridesHandler()
    weak var featureFlagger: FeatureFlagger?

    func override<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> Bool? {
        overrideCalls.append(featureFlag)
        return override(featureFlag)
    }

    func toggleOverride<Flag: FeatureFlagDescribing>(for featureFlag: Flag) {
        toggleOverrideCalls.append(featureFlag)
    }

    func clearOverride<Flag: FeatureFlagDescribing>(for featureFlag: Flag) {
        clearOverrideCalls.append(featureFlag)
    }

    func clearAllOverrides<Flag: FeatureFlagDescribing>(for flagType: Flag.Type) {
        clearAllOverrideCallCount += 1
    }

    func experimentOverride<Flag>(for featureFlag: Flag) -> CohortID? where Flag: FeatureFlagDescribing {
        overrideCalls.append(featureFlag)
        return experimentOverride(featureFlag)
    }

    func setExperimentCohortOverride<Flag>(for featureFlag: Flag, cohort: CohortID) where Flag: FeatureFlagDescribing {
        return
    }

    func currentValue<Flag>(for featureFlag: Flag) -> Bool? where Flag: FeatureFlagDescribing {
        return nil
    }

    func currentExperimentCohort<Flag>(for featureFlag: Flag) -> (any FeatureFlagCohortDescribing)? where Flag: FeatureFlagDescribing {
        return nil
    }
}

final class DefaultFeatureFlaggerTests: XCTestCase {
    var internalUserDeciderStore: MockInternalUserStoring!
    var experimentManager: MockExperimentManager!
    var overrides: CapturingFeatureFlagOverriding!

    override func setUp() {
        super.setUp()
        internalUserDeciderStore = MockInternalUserStoring()
        experimentManager = MockExperimentManager()

        // Set environment variable to allow DefaultFeatureFlagger in tests
        setenv("TESTS_FEATUREFLAGGER_MODE", "1", 1)
    }

    override func tearDown() {
        internalUserDeciderStore = nil
        experimentManager = nil

        // Clean up environment variable
        unsetenv("TESTS_FEATUREFLAGGER_MODE")

        super.tearDown()
    }

    func testWhenPrivacyConfigIsReloaded_ThenFeatureFlagUpdatesIsPublished() {
        let featureFlagger = createFeatureFlagger()
        let data = DefaultFeatureFlaggerTests.embeddedConfig()

        let ex = expectation(description: "publisher provides update")

        var cancellables = Set<AnyCancellable>()
        featureFlagger.updatesPublisher.sink { _ in
            ex.fulfill()
        }.store(in: &cancellables)
        featureFlagger.privacyConfigManager.reload(etag: "different", data: data)
        wait(for: [ex], timeout: 1.0)
    }

    func testWhenDisabled_sourceDisabled_returnsFalse() {
        let featureFlagger = createFeatureFlagger()
        XCTAssertFalse(featureFlagger.isFeatureOn(for: FeatureFlagSource.disabled))
    }

    func testWhenRemoteReleasable_isNOTInternalUser_whenFeature_defaultValueFalse_privacyConfigValueExists_returnsPrivacyConfigValue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .disabled,
                                             source: .remoteReleasable(AutofillSubfeature.credentialsAutofill))
        internalUserDeciderStore.isInternalUser = false

        var embeddedData = Self.embeddedConfig(autofillState: "enabled")
        assertFeatureFlagger(with: embeddedData, willReturn: true, for: testFlag)

        embeddedData = Self.embeddedConfig(autofillState: "disabled")
        assertFeatureFlagger(with: embeddedData, willReturn: false, for: testFlag)
    }

    func testWhenRemoteReleasable_isNOTInternalUser_whenFeature_defaultValueTrue_privacyConfigValueExists_returnsPrivacyConfigValue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .enabled,
                                             source: .remoteReleasable(AutofillSubfeature.credentialsAutofill))
        internalUserDeciderStore.isInternalUser = false

        var embeddedData = Self.embeddedConfig(autofillState: "enabled")
        assertFeatureFlagger(with: embeddedData, willReturn: true, for: testFlag)

        embeddedData = Self.embeddedConfig(autofillState: "disabled")
        assertFeatureFlagger(with: embeddedData, willReturn: false, for: testFlag)
    }

    func testWhenRemoteReleasable_isNOTInternalUser_whenFeature_defaultValueFalse_noPrivacyConfigValue_returnsFalse() {
        let testFlag = DefaultValueTestFlags(defaultValue: .disabled,
                                             source: .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests))
        internalUserDeciderStore.isInternalUser = false

        assertFeatureFlagger(with: Self.embeddedConfig(), willReturn: false, for: testFlag)
    }

    func testWhenRemoteReleasable_isNOTInternalUser_whenFeature_defaultValueTrue_noPrivacyConfigValue_returnsTrue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .enabled,
                                             source: .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests))
        internalUserDeciderStore.isInternalUser = false

        assertFeatureFlagger(with: Self.embeddedConfig(), willReturn: true, for: testFlag)
    }

    func testWhenRemoteReleasable_isNOTInternalUser_whenSubfeature_defaultValueFalse_privacyConfigValueExists_returnsPrivacyConfigValue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .disabled,
                                             source: .remoteReleasable(AutofillSubfeature.credentialsAutofill))
        internalUserDeciderStore.isInternalUser = false

        var embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: AutofillSubfeature.credentialsAutofill, "enabled"))
        assertFeatureFlagger(with: embeddedData, willReturn: true, for: testFlag)

        embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: AutofillSubfeature.credentialsAutofill, "disabled"))
        assertFeatureFlagger(with: embeddedData, willReturn: false, for: testFlag)
    }

    func testWhenRemoteReleasable_isNOTInternalUser_whenSubfeature_defaultValueTrue_privacyConfigValueExists_returnsPrivacyConfigValue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .enabled,
                                             source: .remoteReleasable(AutofillSubfeature.credentialsAutofill))
        internalUserDeciderStore.isInternalUser = false

        var embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: AutofillSubfeature.credentialsAutofill, "enabled"))
        assertFeatureFlagger(with: embeddedData, willReturn: true, for: testFlag)

        embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: AutofillSubfeature.credentialsAutofill, "disabled"))
        assertFeatureFlagger(with: embeddedData, willReturn: false, for: testFlag)
    }

    func testWhenRemoteReleasable_isNOTInternalUser_whenSubfeature_defaultValueFalse_noPrivacyConfigValue_returnsFalse() {
        let testFlag = DefaultValueTestFlags(defaultValue: .disabled,
                                             source: .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests))
        internalUserDeciderStore.isInternalUser = false

        assertFeatureFlagger(with: Self.embeddedConfig(), willReturn: false, for: testFlag)
    }

    func testWhenRemoteReleasable_isNOTInternalUser_whenSubfeature_defaultValueTrue_noPrivacyConfigValue_returnsTrue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .enabled,
                                             source: .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests))
        internalUserDeciderStore.isInternalUser = false

        assertFeatureFlagger(with: Self.embeddedConfig(), willReturn: true, for: testFlag)
    }

    // MARK: - InternalOnly Default Tests

    func testWhenRemoteReleasable_defaultValueInternalOnly_noRemoteConfig_andIsInternalUser_returnsTrue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .internalOnly,
                                             source: .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests))
        internalUserDeciderStore.isInternalUser = true

        assertFeatureFlagger(with: Self.embeddedConfig(), willReturn: true, for: testFlag)
    }

    func testWhenRemoteReleasable_defaultValueInternalOnly_noRemoteConfig_andIsNotInternalUser_returnsFalse() {
        let testFlag = DefaultValueTestFlags(defaultValue: .internalOnly,
                                             source: .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests))
        internalUserDeciderStore.isInternalUser = false

        assertFeatureFlagger(with: Self.embeddedConfig(), willReturn: false, for: testFlag)
    }

    func testWhenRemoteReleasable_defaultValueInternalOnly_remoteConfigEnabled_andIsNotInternalUser_returnsTrue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .internalOnly,
                                             source: .remoteReleasable(AutofillSubfeature.credentialsAutofill))
        internalUserDeciderStore.isInternalUser = false

        let embeddedData = Self.embeddedConfig(autofillState: "enabled")
        assertFeatureFlagger(with: embeddedData, willReturn: true, for: testFlag)
    }

    func testWhenRemoteReleasable_defaultValueInternalOnly_remoteConfigDisabled_andIsInternalUser_returnsFalse() {
        let testFlag = DefaultValueTestFlags(defaultValue: .internalOnly,
                                             source: .remoteReleasable(AutofillSubfeature.credentialsAutofill))
        internalUserDeciderStore.isInternalUser = true

        let embeddedData = Self.embeddedConfig(autofillState: "disabled")
        assertFeatureFlagger(with: embeddedData, willReturn: false, for: testFlag)
    }

    func testWhenRemoteReleasable_defaultValueInternalOnly_subfeature_noRemoteConfig_andIsInternalUser_returnsTrue() {
        let testFlag = DefaultValueTestFlags(defaultValue: .internalOnly,
                                             source: .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests))
        internalUserDeciderStore.isInternalUser = true

        assertFeatureFlagger(with: Self.embeddedConfig(), willReturn: true, for: testFlag)
    }

    func testWhenRemoteReleasable_defaultValueInternalOnly_subfeature_noRemoteConfig_andIsNotInternalUser_returnsFalse() {
        let testFlag = DefaultValueTestFlags(defaultValue: .internalOnly,
                                             source: .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests))
        internalUserDeciderStore.isInternalUser = false

        assertFeatureFlagger(with: Self.embeddedConfig(), willReturn: false, for: testFlag)
    }
    func testWhenRemoteReleasable_isNOTInternalUser_whenFeature_returnsPrivacyConfigValue() {
        internalUserDeciderStore.isInternalUser = false
        let sourceProvider = FeatureFlagSource.remoteReleasable(AutofillSubfeature.credentialsAutofill)

        var embeddedData = Self.embeddedConfig(autofillState: "enabled")
        assertFeatureFlagger(with: embeddedData, willReturn: true, for: sourceProvider)

        embeddedData = Self.embeddedConfig(autofillState: "disabled")
        assertFeatureFlagger(with: embeddedData, willReturn: false, for: sourceProvider)
    }

    func testWhenRemoteReleasable_isInternalUser_whenFeature_returnsPrivacyConfigValue() {
        internalUserDeciderStore.isInternalUser = true
        let sourceProvider = FeatureFlagSource.remoteReleasable(AutofillSubfeature.credentialsAutofill)

        var embeddedData = Self.embeddedConfig(autofillState: "enabled")
        assertFeatureFlagger(with: embeddedData, willReturn: true, for: sourceProvider)

        embeddedData = Self.embeddedConfig(autofillState: "disabled")
        assertFeatureFlagger(with: embeddedData, willReturn: false, for: sourceProvider)
    }

    func testWhenRemoteReleasable_isInternalUser_whenSubfeature_returnsPrivacyConfigValue() {
        internalUserDeciderStore.isInternalUser = true
        let subfeature = AutofillSubfeature.credentialsAutofill
        let sourceProvider = FeatureFlagSource.remoteReleasable(subfeature)

        var embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "enabled"))
        assertFeatureFlagger(with: embeddedData, willReturn: true, for: sourceProvider)

        embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "disabled"))
        assertFeatureFlagger(with: embeddedData, willReturn: false, for: sourceProvider)
    }

    // MARK: - Experiments

    func testWhenResolveCohort_andSourceDisabled_returnsNil() {
        let featureFlagger = createFeatureFlagger()
        let flag = FakeExperimentFlags.disabledFlag
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertNil(cohort)
    }

    func testWhenResolveCohort_andDefaultInternalOnly_andIsInternalUser_returnsFallbackCohort() {
        internalUserDeciderStore.isInternalUser = true
        let featureFlagger = createFeatureFlagger()
        let flag = FakeExperimentFlags.internalFlag
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertEqual(cohort?.rawValue, FakeExperimentFlagsCohort.blue.rawValue)
    }

    func testWhenResolveCohort_andDefaultInternalOnly_andIsNotInternalUser_returnsNil() {
        internalUserDeciderStore.isInternalUser = false
        let featureFlagger = createFeatureFlagger()
        let flag = FakeExperimentFlags.internalFlag
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertNil(cohort)
    }

    func testWhenResolveCohort_andRemoteReleasable_subfeature_andExternalUser_and_cohortAssigned_returnsAssignedCohort() {
        internalUserDeciderStore.isInternalUser = false
        let subfeature = AutofillSubfeature.credentialsAutofill
        experimentManager.cohortToReturn = FakeExperimentFlagsCohort.control.rawValue
        let embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "enabled"))

        let flag = FakeExperimentFlags.remoteReleasableFlag
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertEqual(cohort?.rawValue, FakeExperimentFlagsCohort.control.rawValue)
    }

    func testWhenResolveCohort_andRemoteReleasable_subfeature_and_cohortNotAssigned_returnsNil() {
        let subfeature = AutofillSubfeature.credentialsAutofill
        experimentManager.cohortToReturn = nil
        let embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "enabled"))

        let flag = FakeExperimentFlags.remoteReleasableFlag
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertNil(cohort)
    }

    func testWhenResolveCohort_andRemoteReleasable_subfeature_and_cohortAssignedButNotMatchingEnum_returnsNil() {
        let subfeature = AutofillSubfeature.credentialsAutofill
        experimentManager.cohortToReturn = "some"
        let embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "enabled"))

        let flag = FakeExperimentFlags.remoteReleasableFlag
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertNil(cohort)
    }

    func testWhenResolveCohort_andRemoteReleasable_and_cohortAssigned_returnsAssignedCohort() {
        let subfeature = AutofillSubfeature.credentialsAutofill
        experimentManager.cohortToReturn = FakeExperimentFlagsCohort.control.rawValue
        let embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "enabled"))

        let flag = FakeExperimentFlags.remoteReleasableFlag
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertEqual(cohort?.rawValue, FakeExperimentFlagsCohort.control.rawValue)
    }

    func testWhenResolveCohort_andRemoteReleasable_and_cohortNotAssigned_andFeaturePassed_returnsNil() {
        internalUserDeciderStore.isInternalUser = true
        let subfeature = AutofillSubfeature.credentialsAutofill
        experimentManager.cohortToReturn = nil
        let embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "enabled"))

        let flag = FakeExperimentFlags.remoteReleasableFlag
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertNil(cohort)
    }

    func testWhenResolveCohort_andRemoteReleasable_and_cohortAssignedButNotMatchingEnum_returnsNil() {
        internalUserDeciderStore.isInternalUser = true
        let subfeature = AutofillSubfeature.credentialsAutofill
        experimentManager.cohortToReturn = "some"
        let embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "enabled"))

        let flag = FakeExperimentFlags.remoteReleasableFlag
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertNil(cohort)
    }

    // MARK: - Cohort fallback for remotely-disabled features

    func testWhenResolveCohort_andInternalOnlyWithCohort_andSubfeatureDisabledInConfig_andInternalUser_returnsNil() {
        internalUserDeciderStore.isInternalUser = true
        let subfeature = AutofillSubfeature.credentialsAutofill
        experimentManager.cohortToReturn = nil
        let embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "disabled"))

        let flag = FakeExperimentFlags.internalFlagWithRemoteSubfeature
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertNil(cohort)
    }

    func testWhenResolveCohort_andInternalOnlyWithCohort_andSubfeatureEnabledWithRemoteCohort_andInternalUser_returnsRemoteCohort() {
        internalUserDeciderStore.isInternalUser = true
        let subfeature = AutofillSubfeature.credentialsAutofill
        experimentManager.cohortToReturn = FakeExperimentFlagsCohort.control.rawValue
        let embeddedData = Self.embeddedConfig(autofillSubfeatureForState: (subfeature: subfeature, state: "enabled"))

        let flag = FakeExperimentFlags.internalFlagWithRemoteSubfeature
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertEqual(cohort?.rawValue, FakeExperimentFlagsCohort.control.rawValue)
    }

    func testWhenResolveCohort_andInternalOnlyWithCohort_andSubfeatureMissingFromConfig_andInternalUser_returnsFallbackCohort() {
        internalUserDeciderStore.isInternalUser = true
        experimentManager.cohortToReturn = nil
        // Use empty config where autofill feature is not present at all
        let embeddedData = Self.emptyConfig()

        let flag = FakeExperimentFlags.internalFlagWithRemoteSubfeature
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        let cohort = featureFlagger.resolveCohort(for: flag, allowOverride: true)
        XCTAssertEqual(cohort?.rawValue, FakeExperimentFlagsCohort.blue.rawValue)
    }

    // MARK: - Overrides

    func testWhenFeatureFlaggerIsInitializedWithLocalOverridesAndUserIsNotInternalThenAllFlagsAreCleared() throws {
        internalUserDeciderStore.isInternalUser = false
        _ = createFeatureFlaggerWithLocalOverrides()
        XCTAssertEqual(overrides.clearAllOverrideCallCount, 1)
    }

    func testWhenNonInternalConsumerDisablesCleanupThenSharedOverridesRemainAvailableToInternalConsumer() throws {
        let suiteName = "DefaultFeatureFlaggerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let persistor = FeatureFlagLocalOverridesUserDefaultsPersistor(keyValueStore: defaults)
        persistor.set(true, for: TestFeatureFlag.overridableFlagDisabledByDefault)
        persistor.setExperiment(TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue,
                                for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)
        let browserStore = MockInternalUserStoring()
        browserStore.isInternalUser = true
        let helperStore = MockInternalUserStoring()
        helperStore.isInternalUser = false
        let browser = createFeatureFlaggerWithPersistedOverrides(defaults: defaults, internalUserStore: browserStore)
        let helper = createFeatureFlaggerWithPersistedOverrides(defaults: defaults, internalUserStore: helperStore)

        XCTAssertFalse(helper.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertNil(helper.resolveCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault))
        XCTAssertNil(helper.assignedCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault))
        XCTAssertTrue(browser.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertEqual(browser.resolveCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)?.rawValue,
                       TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue)
        XCTAssertEqual(browser.assignedCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)?.rawValue,
                       TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue)
        let storedFlag: Bool? = persistor.value(for: TestFeatureFlag.overridableFlagDisabledByDefault)
        let storedCohort: CohortID? = persistor.value(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)
        XCTAssertEqual(storedFlag, true)
        XCTAssertEqual(storedCohort, TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue)
    }

    func testWhenInternalStatusChangesThenStoredOverridesAreOnlyAppliedWhileInternal() throws {
        let suiteName = "DefaultFeatureFlaggerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let persistor = FeatureFlagLocalOverridesUserDefaultsPersistor(keyValueStore: defaults)
        persistor.set(true, for: TestFeatureFlag.overridableFlagDisabledByDefault)
        persistor.setExperiment(TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue,
                                for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)
        internalUserDeciderStore.isInternalUser = false
        let featureFlagger = createFeatureFlaggerWithPersistedOverrides(defaults: defaults, internalUserStore: internalUserDeciderStore)

        XCTAssertFalse(featureFlagger.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertNil(featureFlagger.resolveCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault))
        internalUserDeciderStore.isInternalUser = true
        XCTAssertTrue(featureFlagger.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertEqual(featureFlagger.resolveCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)?.rawValue,
                       TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue)
        internalUserDeciderStore.isInternalUser = false
        XCTAssertFalse(featureFlagger.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertNil(featureFlagger.resolveCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault))
        let storedFlag: Bool? = persistor.value(for: TestFeatureFlag.overridableFlagDisabledByDefault)
        let storedCohort: CohortID? = persistor.value(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)
        XCTAssertEqual(storedFlag, true)
        XCTAssertEqual(storedCohort, TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue)
    }

    func testWhenNonInternalConsumerUsesDefaultCleanupThenOtherConsumersObserveDefaults() throws {
        let suiteName = "DefaultFeatureFlaggerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let persistor = FeatureFlagLocalOverridesUserDefaultsPersistor(keyValueStore: defaults)
        persistor.set(true, for: TestFeatureFlag.overridableFlagDisabledByDefault)
        persistor.setExperiment(TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue,
                                for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)
        let browserStore = MockInternalUserStoring()
        browserStore.isInternalUser = true
        let helperStore = MockInternalUserStoring()
        helperStore.isInternalUser = true
        let helper = createFeatureFlaggerWithPersistedOverrides(defaults: defaults, internalUserStore: helperStore)
        XCTAssertTrue(helper.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))

        browserStore.isInternalUser = false
        _ = createFeatureFlaggerWithPersistedOverrides(defaults: defaults,
                                                       internalUserStore: browserStore,
                                                       clearOverridesForNonInternalUser: true)

        let storedFlag: Bool? = persistor.value(for: TestFeatureFlag.overridableFlagDisabledByDefault)
        let storedCohort: CohortID? = persistor.value(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)
        XCTAssertNil(storedFlag)
        XCTAssertNil(storedCohort)
        XCTAssertFalse(helper.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertEqual(helper.resolveCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault)?.rawValue,
                       TestFeatureFlag.FakeExperimentCohort.cohortB.rawValue)
    }

    func testWhenLocalOverridesIsSetUpAndUserIsInternalThenLocalOverrideTakesPrecedenceWhenCheckingFlagValue() throws {
        let featureFlagger = createFeatureFlaggerWithLocalOverrides()
        internalUserDeciderStore.isInternalUser = true

        overrides.override = { _ in return true }

        XCTAssertTrue(featureFlagger.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertEqual(overrides.overrideCalls.count, 1)
        XCTAssertEqual(try XCTUnwrap(overrides.overrideCalls.first as? TestFeatureFlag), .overridableFlagDisabledByDefault)
    }

    func testWhenLocalExperimentOverridesIsSetUpAndUserIsInternalThenLocalOverrideTakesPrecedenceWhenCheckingFlagValue() throws {
        let featureFlagger = createFeatureFlaggerWithLocalOverrides()
        internalUserDeciderStore.isInternalUser = true

        overrides.experimentOverride = { _ in return TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue }
        let actualCohort = featureFlagger.resolveCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault, allowOverride: true)

        XCTAssertEqual(actualCohort?.rawValue, TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue)
        XCTAssertEqual(overrides.overrideCalls.count, 1)
        XCTAssertEqual(try XCTUnwrap(overrides.overrideCalls.first as? TestFeatureFlag), .overridableExperimentFlagWithCohortBByDefault)
    }

    func testWhenLocalOverridesIsSetUpAndUserIsInternalAndAllowOverrideIsFalseThenLocalOverrideIsNotCheckedWhenCheckingFlagValue() throws {
        let featureFlagger = createFeatureFlaggerWithLocalOverrides()
        internalUserDeciderStore.isInternalUser = true

        XCTAssertFalse(featureFlagger.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault, allowOverride: false))
        XCTAssertTrue(overrides.overrideCalls.isEmpty)
    }

    func testWhenLocalExperimentOverridesIsSetUpAndUserIsInternalAndAllowOverrideIsFalseThenLocalOverrideIsNotCheckedWhenCheckingFlagValue() throws {
        let featureFlagger = createFeatureFlaggerWithLocalOverrides()
        internalUserDeciderStore.isInternalUser = true
        overrides.experimentOverride = { _ in return TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue }
        let actualCohort = featureFlagger.resolveCohort(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault, allowOverride: false)

        XCTAssertEqual(actualCohort?.rawValue, TestFeatureFlag.FakeExperimentCohort.cohortB.rawValue)
        XCTAssertTrue(overrides.overrideCalls.isEmpty)
    }

    func testWhenLocalOverridesIsSetUpAndUserIsNotInternalThenLocalOverrideIsNotCheckedWhenCheckingFlagValue() throws {
        let featureFlagger = createFeatureFlaggerWithLocalOverrides()
        internalUserDeciderStore.isInternalUser = false

        XCTAssertFalse(featureFlagger.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertTrue(overrides.overrideCalls.isEmpty)
    }

    func testWhenLocalExperimentOverridesIsSetUpAndUserIsNotInternalThenLocalOverrideIsNotCheckedWhenCheckingFlagValue() throws {
        let featureFlagger = createFeatureFlaggerWithLocalOverrides()
        internalUserDeciderStore.isInternalUser = false
        overrides.experimentOverride = { _ in return TestFeatureFlag.FakeExperimentCohort.cohortA.rawValue }

        XCTAssertFalse(featureFlagger.isFeatureOn(for: TestFeatureFlag.overridableExperimentFlagWithCohortBByDefault))
        XCTAssertTrue(overrides.overrideCalls.isEmpty)
    }

    func testWhenAllowOverridesClosureReturnsTrueAndUserIsNotInternalThenLocalOverrideIsRespected() throws {
        internalUserDeciderStore.isInternalUser = false
        let featureFlagger = createFeatureFlaggerWithLocalOverrides(allowOverrides: { true })

        overrides.override = { _ in return true }

        XCTAssertTrue(featureFlagger.isFeatureOn(for: TestFeatureFlag.overridableFlagDisabledByDefault))
        XCTAssertEqual(overrides.overrideCalls.count, 1)
        XCTAssertEqual(try XCTUnwrap(overrides.overrideCalls.first as? TestFeatureFlag), .overridableFlagDisabledByDefault)
    }

    // MARK: - Helpers

    private func createFeatureFlagger(withMockedConfigData data: Data = DefaultFeatureFlaggerTests.embeddedConfig()) -> DefaultFeatureFlagger {
        let mockEmbeddedData = MockEmbeddedDataProvider(data: data, etag: "embeddedConfigETag")
        let manager = PrivacyConfigurationManager(fetchedETag: nil,
                                                  fetchedData: nil,
                                                  embeddedDataProvider: mockEmbeddedData,
                                                  localProtection: MockDomainsProtectionStore(),
                                                  internalUserDecider: MockInternalUserDecider())
        let internalUserDecider = DefaultInternalUserDecider(store: internalUserDeciderStore)
        return DefaultFeatureFlagger(internalUserDecider: internalUserDecider, privacyConfigManager: manager, experimentManager: experimentManager)
    }

    private func createFeatureFlaggerWithLocalOverrides(withMockedConfigData data: Data = DefaultFeatureFlaggerTests.embeddedConfig(),
                                                        allowOverrides: (() -> Bool)? = nil) -> DefaultFeatureFlagger {
        let mockEmbeddedData = MockEmbeddedDataProvider(data: data, etag: "embeddedConfigETag")
        let manager = PrivacyConfigurationManager(fetchedETag: nil,
                                                  fetchedData: nil,
                                                  embeddedDataProvider: mockEmbeddedData,
                                                  localProtection: MockDomainsProtectionStore(),
                                                  internalUserDecider: MockInternalUserDecider())
        let internalUserDecider = DefaultInternalUserDecider(store: internalUserDeciderStore)

        overrides = CapturingFeatureFlagOverriding()
        return DefaultFeatureFlagger(internalUserDecider: internalUserDecider,
                                     privacyConfigManager: manager,
                                     localOverrides: overrides,
                                     allowOverrides: allowOverrides,
                                     experimentManager: nil,
                                     for: TestFeatureFlag.self)
    }

    private func createFeatureFlaggerWithPersistedOverrides(defaults: UserDefaults,
                                                            internalUserStore: MockInternalUserStoring,
                                                            clearOverridesForNonInternalUser: Bool = false) -> DefaultFeatureFlagger {
        let internalUserDecider = DefaultInternalUserDecider(store: internalUserStore)
        let manager = PrivacyConfigurationManager(fetchedETag: nil,
                                                  fetchedData: nil,
                                                  embeddedDataProvider: MockEmbeddedDataProvider(data: Self.emptyConfig(), etag: "emptyConfigETag"),
                                                  localProtection: MockDomainsProtectionStore(),
                                                  internalUserDecider: internalUserDecider)
        let localOverrides = FeatureFlagLocalOverrides(
            keyValueStore: defaults,
            actionHandler: CapturingFeatureFlagLocalOverridesHandler()
        )
        return DefaultFeatureFlagger(internalUserDecider: internalUserDecider,
                                     privacyConfigManager: manager,
                                     localOverrides: localOverrides,
                                     experimentManager: nil,
                                     for: TestFeatureFlag.self,
                                     clearOverridesForNonInternalUser: clearOverridesForNonInternalUser)
    }

    private static func embeddedConfig(autofillState: String = "enabled",
                                       autofillSubfeatureForState: (subfeature: AutofillSubfeature, state: String) = (.credentialsAutofill, "enabled")) -> Data {
        """
        {
            "features": {
                "autofill": {
                    "state": "\(autofillState)",
                    "features": {
                        "\(autofillSubfeatureForState.subfeature)": {
                            "state": "\(autofillSubfeatureForState.state)"
                        }
                    },
                    "exceptions": []
                }
            },
            "unprotectedTemporary": []
        }
        """.data(using: .utf8)!
    }

    private static func emptyConfig() -> Data {
        """
        {
            "features": {},
            "unprotectedTemporary": []
        }
        """.data(using: .utf8)!
    }

    private func assertFeatureFlagger(with embeddedData: Data,
                                      willReturn bool: Bool,
                                      for sourceProvider: any FeatureFlagDescribing,
                                      file: StaticString = #file,
                                      line: UInt = #line) {
        let featureFlagger = createFeatureFlagger(withMockedConfigData: embeddedData)
        XCTAssertEqual(featureFlagger.isFeatureOn(for: sourceProvider), bool, file: file, line: line)
    }
}

extension FeatureFlagSource: FeatureFlagDescribing {
    public var defaultValue: FeatureFlagDefaultValue {
        .disabled
    }

    public var cohortType: (any FeatureFlagCohortDescribing.Type)? { nil }
    public static var allCases: [FeatureFlagSource] { [] }
    public var supportsLocalOverriding: Bool { false }
    public var rawValue: String { "rawValue" }
    public var source: FeatureFlagSource { self }
}

class MockExperimentManager: ExperimentCohortsManaging {
    var cohortToReturn: CohortID?
    var experiments: Experiments?

    func resolveCohort(for experiment: ExperimentSubfeature, allowCohortAssignment: Bool) -> CohortID? {
        return cohortToReturn
    }
}
private enum FakeExperimentFlags: String, CaseIterable {
    case disabledFlag
    case internalFlag
    case remoteReleasableFlag
    case internalFlagWithRemoteSubfeature
}

extension FakeExperimentFlags: FeatureFlagDescribing {
    var defaultValue: FeatureFlagDefaultValue {
        switch self {
        case .internalFlag, .internalFlagWithRemoteSubfeature:
            .internalOnlyWithCohort(FakeExperimentFlagsCohort.blue)
        default:
            .disabled
        }
    }

    var supportsLocalOverriding: Bool { true }

    var cohortType: (any FeatureFlagCohortDescribing.Type)? { FakeExperimentFlagsCohort.self}

    var source: FeatureFlagSource {
        switch self {
        case .disabledFlag:
                .disabled
        case .internalFlag:
                .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests)
        case .remoteReleasableFlag:
                .remoteReleasable(AutofillSubfeature.credentialsAutofill)
        case .internalFlagWithRemoteSubfeature:
                .remoteReleasable(AutofillSubfeature.credentialsAutofill)
        }
    }
}

private enum FakeExperimentFlagsCohort: String, FeatureFlagCohortDescribing {
    case control
    case blue
}

private struct DefaultValueTestFlags: FeatureFlagDescribing {
    var rawValue: String
    var defaultValue: FeatureFlagDefaultValue
    var supportsLocalOverriding: Bool
    var source: FeatureFlagSource
    var cohortType: (any FeatureFlagCohortDescribing.Type)?
    static var allCases: [DefaultValueTestFlags] { [] }

    init(rawValue: String = "", defaultValue: FeatureFlagDefaultValue = .disabled, supportsLocalOverriding: Bool = true, source: FeatureFlagSource = .disabled, cohortType: (any FeatureFlagCohortDescribing.Type)? = nil) {
        self.rawValue = rawValue
        self.defaultValue = defaultValue
        self.supportsLocalOverriding = supportsLocalOverriding
        self.source = source
        self.cohortType = cohortType
    }
}
