//
//  BlankFrameOptimizationsExperiment.swift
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

import Foundation
import FeatureFlags_iOS
import PixelExperimentKit
import PixelKit
import PrivacyConfig

/// Metrics go out as `experiment_metrics_blankFrameOptimizations_<cohort>` and are compared per enrollment.
/// Every metric name needs a matching entry in `native_experiments.json5`.
enum BlankFrameOptimizationsExperiment {

    typealias FireExperimentPixel = (_ subfeatureID: SubfeatureID,
                                     _ metric: String,
                                     _ conversionWindowDays: ConversionWindow,
                                     _ value: String) -> Void

    private static let subfeatureID = iOSBrowserConfigSubfeature.blankFrameOptimizations.rawValue

    /// Any reason: iOS reports almost every termination, memory kills included, as a crash.
    private static let tabTerminatedMetric = "tab_terminated"
    private static let tabTerminatedWindows: [ConversionWindow] = [0...0, 0...6]

    /// Enrolls the device. Call once at launch: the user scripts are built from the result and can't change until the
    /// next launch.
    static func isEnabled(resolvedBy featureFlagger: FeatureFlagger) -> Bool {
        let cohort = featureFlagger.resolveCohort(for: FeatureFlag.blankFrameOptimizations) as? FeatureFlag.BlankFrameOptimizationsCohort
        return cohort == .treatment
    }

    static func fireTabTerminatedMetric(fireExperimentPixel: FireExperimentPixel =
                                            PixelKit.fireExperimentPixel(for:metric:conversionWindowDays:value:)) {
        for window in tabTerminatedWindows {
            fireExperimentPixel(subfeatureID, tabTerminatedMetric, window, "1")
        }
    }
}
