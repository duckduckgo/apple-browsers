//
//  AppUseDaysExperimentMetric.swift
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
import Persistence
import PixelExperimentKit
import PixelKit
import PrivacyConfig

protocol AppUseDaysExperimentMetricProtocol {
    /// Counts today as an app use day, at most once per day, for the experiments that measure `app_use_days`.
    func recordAppUse()
}

final class AppUseDaysExperimentMetric: AppUseDaysExperimentMetricProtocol {
    typealias FireExperimentPixelIfThresholdReached = (
        _ subfeatureID: SubfeatureID,
        _ metric: String,
        _ conversionWindowDays: ConversionWindow,
        _ threshold: NumberOfCalls
    ) -> Void

    private enum Keys {
        static let lastAppUseDayCounted = "experiment-metrics.app-use-days.last-app-use-day-counted"
    }

    private let appUseDaysMetric = "app_use_days"
    private let experiments: [SubfeatureID] = [
        MacOSBrowserConfigSubfeature.onboardingFavoritesStepExperiment.rawValue,
        MacOSBrowserConfigSubfeature.onboardingThemeVariantExperiment.rawValue
    ]
    private let appUseDaysThresholdsByWindow: [(window: ConversionWindow, thresholds: ClosedRange<NumberOfCalls>)] = [
        (1...14, 1...14),
        (1...7, 1...7),
        (8...14, 1...7)
    ]

    private let keyValueStore: ThrowingKeyValueStoring
    private let calendar: Calendar
    private let now: () -> Date
    private let fireExperimentPixelIfThresholdReached: FireExperimentPixelIfThresholdReached

    init(
        keyValueStore: ThrowingKeyValueStoring,
        calendar: Calendar = .current,
        now: @escaping () -> Date = { Date() },
        fireExperimentPixelIfThresholdReached: @escaping FireExperimentPixelIfThresholdReached = PixelKit.fireExperimentPixelIfThresholdReached
    ) {
        self.keyValueStore = keyValueStore
        self.calendar = calendar
        self.now = now
        self.fireExperimentPixelIfThresholdReached = fireExperimentPixelIfThresholdReached
    }

    func recordAppUse() {
        // Same day boundary as PixelKit's conversion window check, so a counted day always lands in one window day.
        let today = calendar.startOfDay(for: now())
        // A store that can't be read or written skips the day: the per-threshold counters would otherwise count it twice.
        do {
            let lastDayCounted = try keyValueStore.object(forKey: Keys.lastAppUseDayCounted) as? Date
            guard lastDayCounted != today else { return }
            try keyValueStore.set(today, forKey: Keys.lastAppUseDayCounted)
        } catch {
            return
        }

        for experiment in experiments {
            fireAppUseDays(for: experiment)
        }
    }

    private func fireAppUseDays(for experiment: SubfeatureID) {
        for (window, thresholds) in appUseDaysThresholdsByWindow {
            for threshold in thresholds {
                fireExperimentPixelIfThresholdReached(experiment, appUseDaysMetric, window, threshold)
            }
        }
    }
}
