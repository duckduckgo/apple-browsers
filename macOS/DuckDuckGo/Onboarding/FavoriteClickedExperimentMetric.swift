//
//  FavoriteClickedExperimentMetric.swift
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

protocol FavoriteClickedExperimentMetricProtocol {
    /// Records that the user opened a site from a favorite, for the experiments that measure `favorite_clicked`.
    func recordFavoriteOpened()
}

final class FavoriteClickedExperimentMetric: FavoriteClickedExperimentMetricProtocol {
    typealias FireExperimentPixel = (
        _ subfeatureID: SubfeatureID,
        _ metric: String,
        _ conversionWindowDays: ConversionWindow,
        _ value: String
    ) -> Void

    private let metric = "favorite_clicked"
    private let experiments: [SubfeatureID] = [
        MacOSBrowserConfigSubfeature.onboardingFavoritesStepExperiment.rawValue
    ]
    private let windows: [ConversionWindow] = [0...0, 1...7, 5...7, 8...14]
    private let fireExperimentPixel: FireExperimentPixel

    init(fireExperimentPixel: @escaping FireExperimentPixel = PixelKit.fireExperimentPixel) {
        self.fireExperimentPixel = fireExperimentPixel
    }

    func recordFavoriteOpened() {
        // The framework sends each window's pixel once and only for enrolled users, so every open can report.
        for experiment in experiments {
            for window in windows {
                fireExperimentPixel(experiment, metric, window, "1")
            }
        }
    }
}
