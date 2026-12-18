//
//  OnboardingBrowserColorFlagTests.swift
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

import FeatureFlags_macOS
import PrivacyConfig
import PrivacyConfigTestsUtils
import XCTest

final class OnboardingBrowserColorFlagTests: XCTestCase {

    override func setUp() {
        super.setUp()
        setenv("TESTS_FEATUREFLAGGER_MODE", "1", 1)
    }

    override func tearDown() {
        unsetenv("TESTS_FEATUREFLAGGER_MODE")
        super.tearDown()
    }

    func testMissingRemoteFlagIsDisabledForAllUsers() {
        for isInternalUser in [false, true] {
            let flagger = makeFlagger(config: MockPrivacyConfiguration(), isInternalUser: isInternalUser)

            XCTAssertFalse(flagger.isFeatureOn(.onboardingBrowserColorExperiment))
        }
    }

    func testRemoteFlagCanBeEnabledAndDisabledWhileRunning() {
        let config = MockPrivacyConfiguration()
        let flagger = makeFlagger(config: config)

        for isEnabled in [false, true, false] {
            config.isSubfeatureEnabledCheck = { subfeature, _ in
                XCTAssertEqual(subfeature.parent, .macOSBrowserConfig)
                XCTAssertEqual(subfeature.rawValue, "onboardingBrowserColorExperiment")
                return isEnabled
            }

            XCTAssertEqual(flagger.isFeatureOn(.onboardingBrowserColorExperiment), isEnabled)
        }
    }

    func testExperimentFlagRecognizesControlAndTreatmentCohorts() throws {
        let cohortType = try XCTUnwrap(FeatureFlag.onboardingBrowserColorExperiment.cohortType)

        XCTAssertEqual(cohortType.cohort(for: "control") as? FeatureFlag.OnboardingBrowserColorCohort, .control)
        XCTAssertEqual(cohortType.cohort(for: "treatment") as? FeatureFlag.OnboardingBrowserColorCohort, .treatment)
        XCTAssertNil(cohortType.cohort(for: "unknown"))
    }

    private func makeFlagger(config: MockPrivacyConfiguration, isInternalUser: Bool = false) -> DefaultFeatureFlagger {
        DefaultFeatureFlagger(
            internalUserDecider: MockInternalUserDecider(isInternalUser: isInternalUser),
            privacyConfigManager: MockPrivacyConfigurationManager(privacyConfig: config),
            experimentManager: nil
        )
    }
}
