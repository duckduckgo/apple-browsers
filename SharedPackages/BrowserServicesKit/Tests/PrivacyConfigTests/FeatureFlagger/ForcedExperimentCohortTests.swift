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
    let inlineIconCredentials = AutofillSubfeature.inlineIconCredentials.rawValue

    var mockStore: MockExperimentDataStore!
    var enrolledCohorts: [CohortID] = []
    var overrides: FeatureFlagLocalOverrides!
    var configManager: PrivacyConfigurationManager!

    override func setUp() {
        super.setUp()
        setenv("TESTS_FEATUREFLAGGER_MODE", "1", 1)
        mockStore = MockExperimentDataStore()
        enrolledCohorts = []
        overrides = FeatureFlagLocalOverrides(keyValueStore: MockKeyValueStore(),
                                              actionHandler: CapturingFeatureFlagLocalOverridesHandler())
    }

    override func tearDown() {
        unsetenv("TESTS_FEATUREFLAGGER_MODE")
        super.tearDown()
    }

    private func makeFeatureFlagger(config: String = "{}", allowOverrides: Bool = true, enrollForcedCohorts: Bool = true) -> DefaultFeatureFlagger {
        let internalUserDecider = DefaultInternalUserDecider(store: MockInternalUserStoring())
        let data = config.data(using: .utf8)!
        configManager = PrivacyConfigurationManager(fetchedETag: nil,
                                                    fetchedData: nil,
                                                    embeddedDataProvider: MockEmbeddedDataProvider(data: data, etag: "test"),
                                                    localProtection: MockDomainsProtectionStore(),
                                                    internalUserDecider: internalUserDecider)
        let experimentManager = ExperimentCohortsManager(store: mockStore, fireCohortAssigned: { _, experimentData in
            self.enrolledCohorts.append(experimentData.cohortID)
        })
        return DefaultFeatureFlagger(internalUserDecider: internalUserDecider,
                                     privacyConfigManager: configManager,
                                     localOverrides: overrides,
                                     allowOverrides: { allowOverrides },
                                     experimentManager: experimentManager,
                                     enrollForcedCohorts: enrollForcedCohorts,
                                     for: TestExperimentFlags.self,
                                     clearOverridesForNonInternalUser: false)
    }

    func testForcedCohortEnrollsWhenExperimentIsMissingFromConfig() {
        let featureFlagger = makeFeatureFlagger()
        overrides.resetExperimentCohortOverride(for: TestExperimentFlags.credentialsSaving, cohort: "red")

        XCTAssertNil(featureFlagger.assignedCohort(for: TestExperimentFlags.credentialsSaving))
        XCTAssertEqual(featureFlagger.resolveCohort(for: TestExperimentFlags.credentialsSaving)?.rawValue, "red")
        XCTAssertEqual(featureFlagger.assignedCohort(for: TestExperimentFlags.credentialsSaving, allowOverride: false)?.rawValue, "red")
        XCTAssertEqual(enrolledCohorts, ["red"])
    }

    func testAllActiveExperimentsKeepsForcedExperimentMissingFromConfigAndDropsNonForcedOne() {
        let enrollment = ExperimentData(parentID: "autofill", cohortID: "red", enrollmentDate: Date())
        mockStore.experiments = [credentialsSaving: enrollment, inlineIconCredentials: enrollment]
        let featureFlagger = makeFeatureFlagger()
        overrides.setExperimentCohortOverride(for: TestExperimentFlags.credentialsSaving, cohort: "red")

        XCTAssertEqual(featureFlagger.allActiveExperiments, [credentialsSaving: enrollment])
    }

    func testForcedCohortIsIgnoredWhenOverridesAreNotAllowed() {
        let featureFlagger = makeFeatureFlagger(allowOverrides: false)
        overrides.resetExperimentCohortOverride(for: TestExperimentFlags.credentialsSaving, cohort: "red")

        XCTAssertNil(featureFlagger.resolveCohort(for: TestExperimentFlags.credentialsSaving))
        XCTAssertTrue(enrolledCohorts.isEmpty)
    }

    func testWithoutEnrollmentForcedCohortIsReturnedWithoutEnrolling() {
        let featureFlagger = makeFeatureFlagger(enrollForcedCohorts: false)
        overrides.resetExperimentCohortOverride(for: TestExperimentFlags.credentialsSaving, cohort: "red")

        XCTAssertEqual(featureFlagger.resolveCohort(for: TestExperimentFlags.credentialsSaving)?.rawValue, "red")
        XCTAssertNil(featureFlagger.resolveCohort(for: TestExperimentFlags.credentialsSaving, allowOverride: false))
        XCTAssertTrue(enrolledCohorts.isEmpty)
        XCTAssertNil(mockStore.experiments)
        XCTAssertTrue(featureFlagger.allActiveExperiments.isEmpty)
    }

    func testWithoutEnrollmentOverridesLeaveExistingEnrollmentAlone() {
        let enrollment = ExperimentData(parentID: "autofill", cohortID: "control", enrollmentDate: Date(timeIntervalSince1970: 0))
        mockStore.experiments = [credentialsSaving: enrollment]
        let featureFlagger = makeFeatureFlagger(enrollForcedCohorts: false)

        overrides.setExperimentCohortOverride(for: TestExperimentFlags.credentialsSaving, cohort: "blue")
        XCTAssertEqual(featureFlagger.assignedCohort(for: TestExperimentFlags.credentialsSaving)?.rawValue, "blue")
        XCTAssertEqual(mockStore.experiments?[credentialsSaving], enrollment)

        overrides.resetExperimentCohortOverride(for: TestExperimentFlags.credentialsSaving, cohort: "red")
        overrides.clearOverride(for: TestExperimentFlags.credentialsSaving)
        XCTAssertEqual(mockStore.experiments?[credentialsSaving], enrollment)
        XCTAssertTrue(enrolledCohorts.isEmpty)
    }

    func testSwitchKeepsEnrollmentDate() {
        let enrollment = ExperimentData(parentID: "autofill", cohortID: "control", enrollmentDate: Date(timeIntervalSince1970: 0))
        mockStore.experiments = [credentialsSaving: enrollment]
        let featureFlagger = makeFeatureFlagger()

        overrides.setExperimentCohortOverride(for: TestExperimentFlags.credentialsSaving, cohort: "blue")

        XCTAssertEqual(featureFlagger.assignedCohort(for: TestExperimentFlags.credentialsSaving)?.rawValue, "blue")
        XCTAssertEqual(mockStore.experiments?[credentialsSaving]?.enrollmentDate, enrollment.enrollmentDate)
        XCTAssertTrue(enrolledCohorts.isEmpty)
    }

    func testClearRemovesOverrideAndEnrollmentSoNextResolveUsesWeights() {
        let featureFlagger = makeFeatureFlagger(config: """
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
        """)
        overrides.resetExperimentCohortOverride(for: TestExperimentFlags.credentialsSaving, cohort: "red")
        XCTAssertEqual(featureFlagger.resolveCohort(for: TestExperimentFlags.credentialsSaving)?.rawValue, "red")

        overrides.clearOverride(for: TestExperimentFlags.credentialsSaving)

        XCTAssertNil(overrides.experimentOverride(for: TestExperimentFlags.credentialsSaving))
        XCTAssertNil(mockStore.experiments?[credentialsSaving])
        XCTAssertEqual(featureFlagger.resolveCohort(for: TestExperimentFlags.credentialsSaving)?.rawValue, "control")
        XCTAssertEqual(enrolledCohorts, ["red", "control"])
    }
}
