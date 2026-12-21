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

    func testActivationDefersEnrollmentChecksToPixelKit() {
        let flagger = MockFeatureFlagger()
        var metrics: [String] = []
        let experiment = ThemeVariantExperiment(featureFlagger: flagger, keyValueStore: MockKeyValueStore()) { _, metric, _, _ in
            metrics.append(metric)
        }

        experiment.record(.appBecameActive(currentThemeVariant: "violet"))

        XCTAssertFalse(flagger.didCallResolveCohort)
        XCTAssertFalse(flagger.didCallAssignedCohort)
        XCTAssertEqual(metrics, ["non_default_theme", "non_default_theme"])
    }

    func testOnlyTreatmentStoresAndReportsASelection() {
        for cohort: FeatureFlag.OnboardingThemeVariantCohort? in [nil, .control, .treatment] {
            let flagger = MockFeatureFlagger(resolveCohortStub: cohort)
            let store = InMemoryThrowingKeyValueStore()
            var selectionMetrics: [String: String] = [:]
            let experiment = ThemeVariantExperiment(featureFlagger: flagger, keyValueStore: store) { _, metric, _, value in
                if metric != "non_default_theme" { selectionMetrics[metric] = value }
            }

            _ = experiment.resolveCohort(initialThemeVariant: .default)
            experiment.record(.themeVariantChanged)
            experiment.record(.themeRowCompleted(currentThemeVariant: "rose"))
            experiment.record(.appBecameActive(currentThemeVariant: "rose"))

            XCTAssertEqual(store.underlyingDict.isEmpty, cohort != .treatment)
            XCTAssertEqual(selectionMetrics, cohort == .treatment ? [
                "theme_selected": "rose", "theme_selected_active": "true", "theme_selected_kept": "true"
            ] : [:])
        }
    }
}
