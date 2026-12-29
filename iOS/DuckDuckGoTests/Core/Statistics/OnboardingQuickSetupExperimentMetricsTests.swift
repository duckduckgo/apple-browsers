//
//  OnboardingQuickSetupExperimentMetricsTests.swift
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
import PixelExperimentKit
@testable import AppStatistics

@Suite("Onboarding Quick Setup experiment metrics")
final class OnboardingQuickSetupExperimentMetricsTests {

    private struct Call: Equatable {
        let subfeatureID: String
        let metric: String
        let window: ConversionWindow
        let value: String
    }

    private let userDefaults: UserDefaults
    private let suiteName = "OnboardingQuickSetupExperimentMetricsTests-\(UUID().uuidString)"
    private var thresholdCalls: [Call] = []
    private var valueCalls: [Call] = []

    init() {
        userDefaults = UserDefaults(suiteName: suiteName)!
    }

    deinit {
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    private func makeSUT() -> OnboardingQuickSetupExperimentMetrics {
        OnboardingQuickSetupExperimentMetrics(
            userDefaults: userDefaults,
            fireExperimentPixel: { [unowned self] subfeatureID, metric, window, value in
                valueCalls.append(Call(subfeatureID: subfeatureID, metric: metric, window: window, value: value))
            },
            fireExperimentPixelIfThresholdReached: { [unowned self] subfeatureID, metric, window, threshold in
                thresholdCalls.append(Call(subfeatureID: subfeatureID, metric: metric, window: window, value: String(threshold)))
            }
        )
    }

    @available(iOS 16, macOS 13, *)
    @Test("A search sends the primary metric, search with value 1 on D1-3, for the experiment", .timeLimit(.minutes(1)))
    func searchSendsPrimaryMetric() {
        makeSUT().fireSearchMetrics()

        #expect(thresholdCalls == [Call(subfeatureID: "onboardingReinstallerQuickSetup", metric: "search", window: 1...3, value: "1")])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Start Browsing with the row On sends set_as_default_on on D0-7, and later searches add the split on D1-3 and D5-7", .timeLimit(.minutes(1)))
    func defaultBrowserOnAddsSplit() {
        let sut = makeSUT()

        sut.recordStartBrowsing(isDefaultBrowser: true)
        sut.fireSearchMetrics()

        #expect(valueCalls == [Call(subfeatureID: "onboardingReinstallerQuickSetup", metric: "set_as_default_on", window: 0...7, value: "1")])
        #expect(thresholdCalls == [
            Call(subfeatureID: "onboardingReinstallerQuickSetup", metric: "search", window: 1...3, value: "1"),
            Call(subfeatureID: "onboardingReinstallerQuickSetup", metric: "set_as_default_search", window: 1...3, value: "1"),
            Call(subfeatureID: "onboardingReinstallerQuickSetup", metric: "set_as_default_search", window: 5...7, value: "1")
        ])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Start Browsing with the row not On sends nothing, and searches send no split", .timeLimit(.minutes(1)))
    func defaultBrowserNotOnSendsNoSplit() {
        let sut = makeSUT()

        sut.recordStartBrowsing(isDefaultBrowser: false)
        sut.fireSearchMetrics()

        #expect(valueCalls.isEmpty)
        #expect(thresholdCalls.map(\.metric) == ["search"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("The split survives a relaunch, because the choice is stored", .timeLimit(.minutes(1)))
    func splitSurvivesRelaunch() {
        makeSUT().recordStartBrowsing(isDefaultBrowser: true)

        makeSUT().fireSearchMetrics()

        #expect(thresholdCalls.map(\.metric) == ["search", "set_as_default_search", "set_as_default_search"])
    }
}
