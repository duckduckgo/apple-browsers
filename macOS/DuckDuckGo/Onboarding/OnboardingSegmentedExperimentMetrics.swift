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

import FeatureFlags_macOS
import Foundation
import Onboarding
import Persistence
import PixelExperimentKit
import PixelKit
import PrivacyConfig

/// Experiment metrics for the segmented onboarding experiment.
///
/// Both cohorts fire the base metrics. Devices with a download reason, which only treatment has, also fire a copy of
/// each metric for that reason as `download_reason_<metric>_<reason>`.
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

        var windowsByReason: [ConversionWindow] {
            switch self {
            case .onboardingCompleted: return Windows.onboardingCompletedByReason
            case .setAsDefault, .addToDock: return [conversionWindow]
            }
        }
    }

    enum Metric {
        static let searchOnly = "search_only"
        static let reasonSelected = "selected"
        static let appUse = "app_use"
        static let searchRetention = "search_retention"
        static let aiPrompt = "ai_prompt"

        /// `metric` for one download reason, named by the reason's `download-choice` pixel value.
        static func byReason(_ metric: String, _ reason: OnboardingDownloadReason) -> String {
            "download_reason_\(metric)_\(OnboardingSharedPixelEvent.DownloadChoiceEvent.Value(reason).rawValue)"
        }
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
        static let reasonSelected: ConversionWindow = 0...7
        static let onboardingCompletedByReason: [ConversionWindow] = [0...1, 0...5, 0...7]
        /// No D0, like the standard `app_use`.
        static let appUseByReason: ThresholdWindows = [1: [1...1, 5...7, 8...14]]
        /// For search retention and searches only.
        static let searchByReason: ThresholdWindows = [
            1: [0...0, 1...1, 5...7, 8...14],
            4: [5...7, 8...14],
            6: [5...7, 8...14],
            11: [5...7, 8...14],
            21: [5...7, 8...14],
            30: [5...7, 8...14]
        ]
        static let aiPromptByReason: ThresholdWindows = [1: [0...0, 1...1, 5...7, 8...14]]
    }

    static let subfeatureID = MacOSBrowserConfigSubfeature.onboardingSegmentedExperiment.rawValue

    private let downloadReason: () -> OnboardingDownloadReason?
    private let fireExperimentPixel: FireExperimentPixel
    private let fireExperimentPixelIfThresholdReached: FireExperimentPixelIfThresholdReached

    init(downloadReason: @escaping () -> OnboardingDownloadReason?,
         fireExperimentPixel: @escaping FireExperimentPixel,
         fireExperimentPixelIfThresholdReached: @escaping FireExperimentPixelIfThresholdReached) {
        self.downloadReason = downloadReason
        self.fireExperimentPixel = fireExperimentPixel
        self.fireExperimentPixelIfThresholdReached = fireExperimentPixelIfThresholdReached
    }

    /// Reads the stored download reason for treatment devices and fires through PixelKit.
    static var live: OnboardingSegmentedExperimentMetrics {
        OnboardingSegmentedExperimentMetrics(
            downloadReason: {
                treatmentDownloadReason(featureFlagger: Application.appDelegate.featureFlagger,
                                        resumeStorage: UserDefaults.standard.keyedStoring())
            },
            fireExperimentPixel: PixelKit.fireExperimentPixel(for:metric:conversionWindowDays:value:),
            fireExperimentPixelIfThresholdReached: PixelKit.fireExperimentPixelIfThresholdReached(for:metric:conversionWindowDays:threshold:)
        )
    }

    /// The stored download reason, only for devices already assigned to treatment, so control never reports one.
    static func treatmentDownloadReason(featureFlagger: FeatureFlagger,
                                        resumeStorage: any KeyedStoring<OnboardingResumeSettings>) -> OnboardingDownloadReason? {
        let cohort = featureFlagger.assignedCohort(for: FeatureFlag.onboardingSegmentedExperiment) as? FeatureFlag.OnboardingSegmentedCohort
        guard cohort == .treatment else { return nil }
        return resumeStorage.downloadReason.flatMap(OnboardingDownloadReason.init(rawValue:))
    }

    func fire(_ event: Event) {
        fireExperimentPixel(Self.subfeatureID, event.metric, event.conversionWindow, "1")
        guard let reason = downloadReason() else { return }
        for window in event.windowsByReason {
            fireExperimentPixel(Self.subfeatureID, Metric.byReason(event.metric, reason), window, "1")
        }
    }

    /// Call with the reason just picked, not the stored one.
    func fireReasonSelected(_ reason: OnboardingDownloadReason) {
        fireExperimentPixel(Self.subfeatureID, Metric.byReason(Metric.reasonSelected, reason), Windows.reasonSelected, "1")
    }

    /// Call wherever the standard `app_use` metric fires.
    func fireAppUse() {
        fireByReason(Metric.appUse, Windows.appUseByReason)
    }

    /// Call wherever the standard `search` metric fires, which counts searches and Duck.ai prompts together.
    func fireSearch() {
        fireByReason(Metric.searchRetention, Windows.searchByReason)
    }

    /// Call for searches only, not for Duck.ai prompts.
    func fireSearchOnly() {
        fire(Metric.searchOnly, Windows.searchOnly)
        fireByReason(Metric.searchOnly, Windows.searchByReason)
    }

    /// Call wherever the standard Duck.ai prompt metric fires.
    func fireAIPrompt() {
        fireByReason(Metric.aiPrompt, Windows.aiPromptByReason)
    }

    private func fireByReason(_ metric: String, _ thresholdWindows: ThresholdWindows) {
        guard let reason = downloadReason() else { return }
        fire(Metric.byReason(metric, reason), thresholdWindows)
    }

    private func fire(_ metric: String, _ thresholdWindows: ThresholdWindows) {
        for (threshold, windows) in thresholdWindows {
            for window in windows {
                fireExperimentPixelIfThresholdReached(Self.subfeatureID, metric, window, threshold)
            }
        }
    }
}
