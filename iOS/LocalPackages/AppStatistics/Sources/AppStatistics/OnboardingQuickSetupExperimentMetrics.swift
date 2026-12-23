//
//  OnboardingQuickSetupExperimentMetrics.swift
//  DuckDuckGo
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

import AppEnvironment
import FeatureFlags_iOS
import Foundation
import PixelKit
import PixelExperimentKit
import PrivacyConfig

/// Metrics for the returning-user Quick Setup experiment, next to the standard experiment metrics.
public struct OnboardingQuickSetupExperimentMetrics {

    public typealias FireExperimentPixel = (_ subfeatureID: SubfeatureID,
                                            _ metric: String,
                                            _ conversionWindowDays: ConversionWindow,
                                            _ value: String) -> Void
    public typealias FireExperimentPixelIfThresholdReached = (_ subfeatureID: SubfeatureID,
                                                              _ metric: String,
                                                              _ conversionWindowDays: ConversionWindow,
                                                              _ threshold: NumberOfCalls) -> Void

    enum Metric {
        static let search = PixelKit.Constants.searchMetricValue
        static let setAsDefaultOn = "set_as_default_on"
        static let setAsDefaultSearch = "set_as_default_search"
    }

    enum Windows {
        /// The primary metric's window. The standard search windows have no D1-3.
        static let search: ConversionWindow = 1...3
        /// Wide enough to count a Start Browsing tap after a relaunch onto the screen.
        static let setAsDefaultOn: ConversionWindow = 0...7
        static let setAsDefaultSearch: [ConversionWindow] = [1...3, 5...7]
    }

    static let subfeatureID = iOSBrowserConfigSubfeature.onboardingReinstallerQuickSetup.rawValue
    static let isDefaultBrowserKey = "com.duckduckgo.onboardingReinstallerQuickSetup.isDefaultBrowserAtStartBrowsing"

    private let userDefaults: UserDefaults
    private let fireExperimentPixel: FireExperimentPixel
    private let fireExperimentPixelIfThresholdReached: FireExperimentPixelIfThresholdReached

    public init(userDefaults: UserDefaults,
                fireExperimentPixel: @escaping FireExperimentPixel,
                fireExperimentPixelIfThresholdReached: @escaping FireExperimentPixelIfThresholdReached) {
        self.userDefaults = userDefaults
        self.fireExperimentPixel = fireExperimentPixel
        self.fireExperimentPixelIfThresholdReached = fireExperimentPixelIfThresholdReached
    }

    public static var live: OnboardingQuickSetupExperimentMetrics {
        OnboardingQuickSetupExperimentMetrics(
            userDefaults: .app,
            fireExperimentPixel: PixelKit.fireExperimentPixel(for:metric:conversionWindowDays:value:),
            fireExperimentPixelIfThresholdReached: PixelKit.fireExperimentPixelIfThresholdReached(for:metric:conversionWindowDays:threshold:)
        )
    }

    /// Call wherever the standard `search` metric fires. PixelKit sends nothing for devices outside the experiment.
    public func fireSearchMetrics() {
        fireExperimentPixelIfThresholdReached(Self.subfeatureID, Metric.search, Windows.search, 1)
        guard userDefaults.bool(forKey: Self.isDefaultBrowserKey) else { return }
        for window in Windows.setAsDefaultSearch {
            fireExperimentPixelIfThresholdReached(Self.subfeatureID, Metric.setAsDefaultSearch, window, 1)
        }
    }

    /// Call on Quick Setup's Start Browsing, which only the treatment cohort sees.
    /// - Parameter isDefaultBrowser: Whether the default browser row shows "On". Read from the row, so no check is spent.
    public func recordStartBrowsing(isDefaultBrowser: Bool) {
        guard isDefaultBrowser else { return }
        userDefaults.set(true, forKey: Self.isDefaultBrowserKey)
        fireExperimentPixel(Self.subfeatureID, Metric.setAsDefaultOn, Windows.setAsDefaultOn, "1")
    }
}
