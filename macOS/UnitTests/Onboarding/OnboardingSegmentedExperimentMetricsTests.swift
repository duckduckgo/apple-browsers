//
//  OnboardingSegmentedExperimentMetricsTests.swift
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

import PixelExperimentKit
import PixelKit
import Testing

@testable import DuckDuckGo_Privacy_Browser

struct OnboardingSegmentedExperimentMetricsTests {

    private struct Fired: Hashable {
        let subfeatureID: String
        let metric: String
        let window: ClosedRange<Int>
        let value: String
    }

    private final class Capture {
        var pixels: [Fired] = []
        var thresholdPixels: [Fired] = []
    }

    private func makeMetrics(_ capture: Capture) -> OnboardingSegmentedExperimentMetrics {
        OnboardingSegmentedExperimentMetrics(
            fireExperimentPixel: { subfeatureID, metric, window, value in
                capture.pixels.append(Fired(subfeatureID: subfeatureID, metric: metric, window: window, value: value))
            },
            fireExperimentPixelIfThresholdReached: { subfeatureID, metric, window, threshold in
                capture.thresholdPixels.append(Fired(subfeatureID: subfeatureID, metric: metric, window: window, value: String(threshold)))
            }
        )
    }

    @available(macOS 13, *)
    @Test("Each onboarding event fires its metric once with value 1 in the 0-7 day window",
          .timeLimit(.minutes(1)),
          arguments: [
            (OnboardingSegmentedExperimentMetrics.Event.onboardingCompleted, "onboarding_completed"),
            (.setAsDefault, "set_default"),
            (.addToDock, "add_to_dock")
          ])
    func eventFiresItsMetric(event: OnboardingSegmentedExperimentMetrics.Event, metric: String) {
        let capture = Capture()

        makeMetrics(capture).fire(event)

        #expect(capture.pixels == [Fired(subfeatureID: "onboardingSegmentedExperiment", metric: metric, window: 0...7, value: "1")])
        #expect(capture.thresholdPixels.isEmpty)
    }

    @available(macOS 13, *)
    @Test("Search only fires every threshold and window of the standard search metric", .timeLimit(.minutes(1)))
    func searchOnlyFiresStandardSearchTable() {
        let capture = Capture()

        makeMetrics(capture).fireSearchOnly()

        let later: [ClosedRange<Int>] = [5...7, 8...14]
        let firstSearchWindows: [ClosedRange<Int>] = [0...0, 1...1, 2...2, 3...3, 4...4, 5...5, 6...6, 7...7, 5...7, 8...14]
        let expected = firstSearchWindows.map { (threshold: 1, window: $0) }
            + [4, 6, 11, 21, 30].flatMap { threshold in later.map { (threshold: threshold, window: $0) } }
        let expectedPixels = Set(expected.map {
            Fired(subfeatureID: "onboardingSegmentedExperiment", metric: "search_only", window: $0.window, value: String($0.threshold))
        })

        #expect(capture.thresholdPixels.count == expected.count)
        #expect(Set(capture.thresholdPixels) == expectedPixels)
        #expect(capture.pixels.isEmpty)
    }
}
