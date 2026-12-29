//
//  AppPageRefreshMonitor.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import AppStatistics
import AppTelemetry
import Common
import FoundationExtensions
import PageRefreshMonitor
import PixelExperimentKit
import Configuration
import PixelKit

extension PageRefreshMonitor {

    static let onDidDetectRefreshPattern: (NumberOfRefreshes) -> Void = {
        onDidDetectRefreshPattern($0, firePixelExperiment: PixelKit.fireExperimentPixel)
    }

    static func onDidDetectRefreshPattern(_ numberOfRefreshes: NumberOfRefreshes,
                                          firePixelExperiment: SiteBreakageExperimentMetrics.FirePixelExperiment) {
        let tdsEtag = AppDependencyProvider.shared.configurationStore.loadEtag(for: .trackerDataSet) ?? ""
        switch numberOfRefreshes {
        case 2:
            SiteBreakageExperimentMetrics.fireTDSExperimentMetric(metricType: .refresh2X, etag: tdsEtag, firePixelExperiment: firePixelExperiment, fireDebugExperiment: { parameters in
                PixelKit.fire(Pixel.Event.debugBreakageExperiment, frequency: .uniqueByName, options: .parameters(parameters))
            })
        case 3:
            PixelKit.fire(Pixel.Event.pageRefreshThreeTimesWithin20Seconds)
            SiteBreakageExperimentMetrics.fireTDSExperimentMetric(metricType: .refresh3X, etag: tdsEtag, firePixelExperiment: firePixelExperiment, fireDebugExperiment: { parameters in
                PixelKit.fire(Pixel.Event.debugBreakageExperiment, frequency: .uniqueByName, options: .parameters(parameters))
            })
        default:
            return
        }
    }

}
