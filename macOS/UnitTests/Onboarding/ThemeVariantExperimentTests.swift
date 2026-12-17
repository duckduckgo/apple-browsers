//
//  ThemeVariantExperimentTests.swift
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
import Onboarding
@_spi(Testing) import Persistence
import PrivacyConfig
import SharedTestUtilities
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class ThemeVariantExperimentTests: XCTestCase {
    func testEnrollmentUsesTheThemeExperimentAndBothCohortsUseFrameworkSignals() {
        for cohort in [FeatureFlag.OnboardingThemeVariantCohort.control, .treatment] {
            let flagger = MockFeatureFlagger(
                featuresStub: [FeatureFlag.onboardingThemeVariantExperiment.rawValue: true],
                resolveCohortStub: cohort
            )
            var fired: [String] = []
            let experiment = ThemeVariantExperiment(featureFlagger: flagger, keyValueStore: MockKeyValueStore()) { name, metric, window, value in
                XCTAssertEqual(name, "onboardingThemeVariantExperiment")
                XCTAssertEqual(window, 0...14)
                XCTAssertEqual(value, "true")
                fired.append(metric)
            }

            XCTAssertEqual(experiment.resolveCohort(initialThemeVariant: .default), cohort)
            experiment.record(.customizeStepShown)

            XCTAssertEqual(flagger.resolveCohortFlagRawValues, [FeatureFlag.onboardingThemeVariantExperiment.rawValue])
            XCTAssertEqual(fired, ["customize_step_shown"])
        }
    }

    func testMetricsReadAnAssignedCohortWithoutEnrolling() {
        let flagger = MockFeatureFlagger(
            featuresStub: [FeatureFlag.onboardingThemeVariantExperiment.rawValue: true],
            resolveCohortStub: FeatureFlag.OnboardingThemeVariantCohort.control
        )
        var metrics: [String] = []
        let experiment = ThemeVariantExperiment(featureFlagger: flagger, keyValueStore: MockKeyValueStore()) { _, metric, _, _ in
            metrics.append(metric)
        }

        experiment.record(.appBecameActive(currentThemeVariant: "violet"))

        XCTAssertFalse(flagger.didCallResolveCohort)
        XCTAssertTrue(flagger.didCallAssignedCohort)
        XCTAssertEqual(metrics, ["non_default_theme", "non_default_theme"])
    }

    func testUnenrolledUsersDoNotSendMetrics() {
        let flagger = MockFeatureFlagger(featuresStub: [FeatureFlag.onboardingThemeVariantExperiment.rawValue: false])
        let experiment = ThemeVariantExperiment(featureFlagger: flagger, keyValueStore: MockKeyValueStore()) { _, _, _, _ in
            XCTFail("Unenrolled users must not emit an experiment metric")
        }

        experiment.record(.customizeStepShown)
        experiment.record(.appBecameActive(currentThemeVariant: "violet"))
        experiment.record(.onboardingCompleted(currentThemeVariant: "violet"))

        XCTAssertFalse(flagger.didCallResolveCohort)
    }
}
