//
//  ForcedExperimentCohortTests.swift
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

import XCTest
import PrivacyConfigTestsUtils
@_spi(Testing) import Persistence
@testable import PrivacyConfig

final class ForcedExperimentCohortTests: XCTestCase {

    let credentialsSaving = AutofillSubfeature.credentialsSaving.rawValue
    let flag = TestExperimentFlags.credentialsSaving

    let configWithCohorts = """
    {
        "features": {
            "autofill": {
                "state": "enabled",
                "exceptions": [],
                "features": {
                    "credentialsSaving": {
                        "state": "enabled",
                        "cohorts": [
                            { "name": "control", "weight": 1 },
                            { "name": "blue", "weight": 0 }
                        ]
                    }
                }
            }
        }
    }
    """

    var localDataStore: InMemoryLocalDataStore!
    var overridesStore: MockKeyValueStore!
    var enrolledCohorts: [CohortID] = []
    var overrides: FeatureFlagLocalOverrides!

    override func setUp() {
        super.setUp()
        setenv("TESTS_FEATUREFLAGGER_MODE", "1", 1)
        localDataStore = InMemoryLocalDataStore()
        overridesStore = MockKeyValueStore()
        enrolledCohorts = []
    }

    override func tearDown() {
        unsetenv("TESTS_FEATUREFLAGGER_MODE")
        super.tearDown()
    }

    /// A fresh flagger, overrides and manager over the same stores, as after a relaunch.
    private func makeFeatureFlagger(config: String = "{}", allowOverrides: Bool = true, debugManager: Bool = true) -> DefaultFeatureFlagger {
        let internalUserDecider = DefaultInternalUserDecider(store: MockInternalUserStoring())
        let configManager = PrivacyConfigurationManager(fetchedETag: nil,
                                                        fetchedData: nil,
                                                        embeddedDataProvider: MockEmbeddedDataProvider(data: config.data(using: .utf8)!, etag: "test"),
                                                        localProtection: MockDomainsProtectionStore(),
                                                        internalUserDecider: internalUserDecider)
        let experimentManager = ExperimentCohortsManager(store: ExperimentsDataStore(localDataStoring: localDataStore),
                                                         fireCohortAssigned: { _, experimentData in
            self.enrolledCohorts.append(experimentData.cohortID)
        })
        overrides = FeatureFlagLocalOverrides(keyValueStore: overridesStore,
                                              actionHandler: CapturingFeatureFlagLocalOverridesHandler())
        overrides.experimentCohortsDebugger = debugManager ? experimentManager : nil
        return DefaultFeatureFlagger(internalUserDecider: internalUserDecider,
                                     privacyConfigManager: configManager,
                                     localOverrides: overrides,
                                     allowOverrides: { allowOverrides },
                                     experimentManager: experimentManager,
                                     for: TestExperimentFlags.self,
                                     clearOverridesForNonInternalUser: false)
    }

    private var storedExperiments: Experiments? {
        ExperimentsDataStore(localDataStoring: localDataStore).experiments
    }

    func testResetEnrollsForcedCohortOnlyAtTheTriggerWithOneEnrollmentPixel() {
        let featureFlagger = makeFeatureFlagger(config: configWithCohorts)
        overrides.resetExperimentCohortOverride(for: flag, cohort: "blue")

        XCTAssertNil(featureFlagger.assignedCohort(for: flag))
        XCTAssertNil(storedExperiments?[credentialsSaving])
        XCTAssertTrue(enrolledCohorts.isEmpty)

        XCTAssertEqual(featureFlagger.resolveCohort(for: flag)?.rawValue, "blue")
        XCTAssertEqual(featureFlagger.resolveCohort(for: flag)?.rawValue, "blue")

        XCTAssertEqual(enrolledCohorts, ["blue"])
        XCTAssertEqual(featureFlagger.assignedCohort(for: flag)?.rawValue, "blue")
        XCTAssertEqual(storedExperiments?[credentialsSaving]?.cohortID, "blue")
    }

    func testSwitchKeepsEnrollmentDateWithoutPixelAndMetricsCarryNewCohort() {
        let enrollment = ExperimentData(parentID: "autofill", cohortID: "control", enrollmentDate: Date(timeIntervalSince1970: 0))
        var store = ExperimentsDataStore(localDataStoring: localDataStore)
        store.experiments = [credentialsSaving: enrollment]
        let featureFlagger = makeFeatureFlagger(config: configWithCohorts)

        overrides.switchExperimentCohortOverride(for: flag, cohort: "blue")

        let switched = ExperimentData(parentID: "autofill", cohortID: "blue", enrollmentDate: enrollment.enrollmentDate)
        XCTAssertEqual(featureFlagger.assignedCohort(for: flag)?.rawValue, "blue")
        XCTAssertEqual(featureFlagger.allActiveExperiments, [credentialsSaving: switched])
        XCTAssertEqual(featureFlagger.resolveCohort(for: flag)?.rawValue, "blue")
        XCTAssertEqual(storedExperiments?[credentialsSaving], switched)
        XCTAssertTrue(enrolledCohorts.isEmpty)
    }

    func testExperimentMissingFromConfigEnrollsAtTriggerAndStaysActiveAfterRelaunch() {
        let featureFlagger = makeFeatureFlagger()
        overrides.resetExperimentCohortOverride(for: flag, cohort: "red")

        XCTAssertEqual(featureFlagger.resolveCohort(for: flag)?.rawValue, "red")
        XCTAssertEqual(enrolledCohorts, ["red"])
        XCTAssertEqual(featureFlagger.allActiveExperiments[credentialsSaving]?.cohortID, "red")

        let relaunched = makeFeatureFlagger()
        XCTAssertEqual(relaunched.allActiveExperiments[credentialsSaving]?.cohortID, "red")
        XCTAssertEqual(relaunched.assignedCohort(for: flag)?.rawValue, "red")
    }

    func testForcedCohortMissingFromConfigCohortsIsNotDeletedByAllActiveExperiments() {
        let featureFlagger = makeFeatureFlagger(config: configWithCohorts)
        overrides.resetExperimentCohortOverride(for: flag, cohort: "red")
        _ = featureFlagger.resolveCohort(for: flag)

        XCTAssertEqual(featureFlagger.allActiveExperiments[credentialsSaving]?.cohortID, "red")
        XCTAssertEqual(storedExperiments?[credentialsSaving]?.cohortID, "red")
    }

    func testClearRemovesOverrideAndEnrollmentSoNextResolveUsesWeights() {
        let featureFlagger = makeFeatureFlagger(config: configWithCohorts)
        overrides.resetExperimentCohortOverride(for: flag, cohort: "red")
        XCTAssertEqual(featureFlagger.resolveCohort(for: flag)?.rawValue, "red")

        overrides.clearOverride(for: flag)

        XCTAssertNil(overrides.experimentOverride(for: flag))
        XCTAssertNil(storedExperiments?[credentialsSaving])
        XCTAssertTrue(featureFlagger.allActiveExperiments.isEmpty)
        XCTAssertEqual(featureFlagger.resolveCohort(for: flag)?.rawValue, "control")
        XCTAssertEqual(enrolledCohorts, ["red", "control"])
    }

    func testWithoutDebugManagerOverrideIsReturnedWithoutEnrolling() {
        let featureFlagger = makeFeatureFlagger(debugManager: false)
        overrides.setExperimentCohortOverride(for: flag, cohort: "red")

        XCTAssertEqual(featureFlagger.assignedCohort(for: flag)?.rawValue, "red")
        XCTAssertEqual(featureFlagger.resolveCohort(for: flag)?.rawValue, "red")
        XCTAssertNil(storedExperiments)
        XCTAssertTrue(enrolledCohorts.isEmpty)
        XCTAssertTrue(featureFlagger.allActiveExperiments.isEmpty)
    }

    func testForcedCohortIsIgnoredWhenOverridesAreNotAllowed() {
        let featureFlagger = makeFeatureFlagger(allowOverrides: false)
        overrides.resetExperimentCohortOverride(for: flag, cohort: "red")

        XCTAssertNil(featureFlagger.resolveCohort(for: flag))
        XCTAssertNil(storedExperiments)
        XCTAssertTrue(enrolledCohorts.isEmpty)
    }

    func testOverrideOfFlagWithDisabledSourceIsReturnedWithoutEnrolling() {
        let featureFlagger = makeFeatureFlagger()
        overrides.setExperimentCohortOverride(for: DisabledSourceExperimentFlag.uiTestExperiment, cohort: "treatment")

        XCTAssertEqual(featureFlagger.assignedCohort(for: DisabledSourceExperimentFlag.uiTestExperiment)?.rawValue, "treatment")
        XCTAssertEqual(featureFlagger.resolveCohort(for: DisabledSourceExperimentFlag.uiTestExperiment)?.rawValue, "treatment")
        XCTAssertNil(storedExperiments)
        XCTAssertTrue(enrolledCohorts.isEmpty)
    }
}

final class InMemoryLocalDataStore: LocalDataStoring {
    private var values: [String: Data] = [:]

    func data(forKey defaultName: String) -> Data? {
        values[defaultName]
    }

    func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value as? Data
    }
}

private enum DisabledSourceExperimentFlag: String, CaseIterable, FeatureFlagDescribing {
    case uiTestExperiment

    enum Cohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    var defaultValue: FeatureFlagDefaultValue { .disabled }
    var supportsLocalOverriding: Bool { true }
    var source: FeatureFlagSource { .disabled }
    var cohortType: (any FeatureFlagCohortDescribing.Type)? { Cohort.self }
}
