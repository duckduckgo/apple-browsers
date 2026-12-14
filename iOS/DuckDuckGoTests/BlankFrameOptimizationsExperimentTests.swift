//
//  BlankFrameOptimizationsExperimentTests.swift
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
import Testing
import PrivacyConfig
import FeatureFlags_iOS
@testable import DuckDuckGo

@Suite("Blank frame optimizations experiment")
struct BlankFrameOptimizationsExperimentTests {

    @available(iOS 16, macOS 13, *)
    @Test("Only the treatment cohort runs the optimized scripts", .timeLimit(.minutes(1)), arguments: [
        (FeatureFlag.BlankFrameOptimizationsCohort.treatment, true),
        (.control, false),
        (nil, false)
    ])
    func onlyTreatmentIsEnabled(cohort: FeatureFlag.BlankFrameOptimizationsCohort?, isEnabled: Bool) {
        let featureFlagger = PrivacyConfig.MockFeatureFlagger(resolveCohortStub: cohort)

        #expect(BlankFrameOptimizationsExperiment.isEnabled(resolvedBy: featureFlagger) == isEnabled)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A termination is reported as tab_terminated on day 0 and days 0 to 6", .timeLimit(.minutes(1)))
    func tabTerminatedMetric() {
        var calls: [(subfeatureID: String, metric: String, window: ClosedRange<Int>, value: String)] = []

        BlankFrameOptimizationsExperiment.fireTabTerminatedMetric { subfeatureID, metric, window, value in
            calls.append((subfeatureID, metric, window, value))
        }

        #expect(calls.allSatisfy { $0.subfeatureID == "blankFrameOptimizations" && $0.metric == "tab_terminated" && $0.value == "1" })
        #expect(calls.map(\.window) == [0...0, 0...6])
    }
}
