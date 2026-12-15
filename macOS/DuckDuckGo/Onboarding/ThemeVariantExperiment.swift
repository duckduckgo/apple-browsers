//
//  ThemeVariantExperiment.swift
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
import Foundation
import Onboarding
import Persistence
import PixelExperimentKit
import PixelKit
import PrivacyConfig

protocol ThemeVariantExperimentInstrumentation {
    func resolveCohort(initialThemeVariant: ThemeName) -> FeatureFlag.OnboardingThemeVariantCohort?
    func record(_ event: ThemeVariantExperimentMetrics.Event)
}

final class ThemeVariantExperiment: ThemeVariantExperimentInstrumentation {
    typealias FireExperimentPixel = (SubfeatureID, String, ConversionWindow, String) -> Void
    private static let selectionKey = "onboardingThemeVariantExperiment.selection"
    private let featureFlagger: FeatureFlagger
    private let metrics: ThemeVariantExperimentMetrics

    init(
        featureFlagger: FeatureFlagger,
        keyValueStore: KeyValueStoring = UserDefaults.standard,
        fireExperimentPixel: @escaping FireExperimentPixel = PixelKit.fireExperimentPixel
    ) {
        self.featureFlagger = featureFlagger
        metrics = ThemeVariantExperimentMetrics(
            cohort: {
                let cohort = featureFlagger.assignedCohort(for: FeatureFlag.onboardingThemeVariantExperiment)
                    as? FeatureFlag.OnboardingThemeVariantCohort
                return cohort.flatMap { ThemeVariantExperimentMetrics.Cohort(rawValue: $0.rawValue) }
            },
            readSelection: { keyValueStore.object(forKey: Self.selectionKey) as? Data },
            writeSelection: { keyValueStore.set($0, forKey: Self.selectionKey) },
            fireMetric: { metric, window, value in
                fireExperimentPixel(MacOSBrowserConfigSubfeature.onboardingThemeVariantExperiment.rawValue, metric.rawValue, window, value)
            }
        )
    }

    /// The single enrollment entry point; the caller currently invokes it when preparing onboarding's init response.
    func resolveCohort(initialThemeVariant: ThemeName) -> FeatureFlag.OnboardingThemeVariantCohort? {
        let cohort = featureFlagger.resolveCohort(for: FeatureFlag.onboardingThemeVariantExperiment) as? FeatureFlag.OnboardingThemeVariantCohort
        metrics.record(.onboardingStarted(initialThemeVariant: initialThemeVariant.rawValue))
        return cohort
    }

    func record(_ event: ThemeVariantExperimentMetrics.Event) {
        metrics.record(event)
    }
}
