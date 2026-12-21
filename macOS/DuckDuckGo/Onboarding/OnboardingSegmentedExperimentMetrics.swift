//
//  OnboardingSegmentedExperimentMetrics.swift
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

import Foundation
import PixelExperimentKit
import PixelKit
import PrivacyConfig

/// Experiment metrics for the segmented onboarding experiment, fired for both cohorts.
///
/// Each metric goes out as `experiment_metrics_onboardingSegmentedExperiment_<cohort>`. PixelKit drops it for
/// devices that aren't enrolled or are outside the metric's conversion window, so callers check neither.
/// Every metric name needs a matching entry in `native_experiments.json5`.
struct OnboardingSegmentedExperimentMetrics {

    typealias FireExperimentPixel = (_ subfeatureID: SubfeatureID,
                                     _ metric: String,
                                     _ conversionWindowDays: ConversionWindow,
                                     _ value: String) -> Void
    typealias FireExperimentPixelIfThresholdReached = (_ subfeatureID: SubfeatureID,
                                                       _ metric: String,
                                                       _ conversionWindowDays: ConversionWindow,
                                                       _ threshold: NumberOfCalls) -> Void

    /// Thresholds (number of actions) mapped to the conversion windows they're reported for.
    typealias ThresholdWindows = [NumberOfCalls: [ConversionWindow]]

    /// One-off onboarding events, each sent once with value "1".
    enum Event {
        case onboardingCompleted
        case setAsDefault
        case addToDock

        var metric: String {
            switch self {
            case .onboardingCompleted: return "onboarding_completed"
            case .setAsDefault: return "set_default"
            case .addToDock: return "add_to_dock"
            }
        }

        var conversionWindow: ConversionWindow { 0...7 }
    }

    enum Metric {
        static let searchOnly = "search_only"
    }

    enum Windows {
        /// Matches the standard `search` metric, so the two compare directly.
        static let searchOnly: ThresholdWindows = [
            1: [0...0, 1...1, 2...2, 3...3, 4...4, 5...5, 6...6, 7...7, 5...7, 8...14],
            4: [5...7, 8...14],
            6: [5...7, 8...14],
            11: [5...7, 8...14],
            21: [5...7, 8...14],
            30: [5...7, 8...14]
        ]
    }

    static let subfeatureID = MacOSBrowserConfigSubfeature.onboardingSegmentedExperiment.rawValue

    private let fireExperimentPixel: FireExperimentPixel
    private let fireExperimentPixelIfThresholdReached: FireExperimentPixelIfThresholdReached

    init(fireExperimentPixel: @escaping FireExperimentPixel,
         fireExperimentPixelIfThresholdReached: @escaping FireExperimentPixelIfThresholdReached) {
        self.fireExperimentPixel = fireExperimentPixel
        self.fireExperimentPixelIfThresholdReached = fireExperimentPixelIfThresholdReached
    }

    /// Fires through PixelKit.
    static var live: OnboardingSegmentedExperimentMetrics {
        OnboardingSegmentedExperimentMetrics(
            fireExperimentPixel: PixelKit.fireExperimentPixel(for:metric:conversionWindowDays:value:),
            fireExperimentPixelIfThresholdReached: PixelKit.fireExperimentPixelIfThresholdReached(for:metric:conversionWindowDays:threshold:)
        )
    }

    func fire(_ event: Event) {
        fireExperimentPixel(Self.subfeatureID, event.metric, event.conversionWindow, "1")
    }

    /// Call for searches only, not for Duck.ai prompts.
    func fireSearchOnly() {
        for (threshold, windows) in Windows.searchOnly {
            for window in windows {
                fireExperimentPixelIfThresholdReached(Self.subfeatureID, Metric.searchOnly, window, threshold)
            }
        }
    }
}
