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

import FeatureFlags_macOS
import Onboarding
@_spi(Testing) import Persistence
import PixelExperimentKit
import PixelKit
import PrivacyConfig
import Testing

@testable import DuckDuckGo_Privacy_Browser

struct OnboardingSegmentedExperimentMetricsTests {

    private struct Fired: Hashable {
        let subfeatureID: String
        let metric: String
        let window: ClosedRange<Int>
        let value: String

        init(_ metric: String, _ window: ClosedRange<Int>, _ value: String) {
            self.subfeatureID = "onboardingSegmentedExperiment"
            self.metric = metric
            self.window = window
            self.value = value
        }
    }

    private final class Capture {
        var pixels: [Fired] = []
        var thresholdPixels: [Fired] = []
    }

    private func makeMetrics(_ capture: Capture, reason: OnboardingDownloadReason?) -> OnboardingSegmentedExperimentMetrics {
        OnboardingSegmentedExperimentMetrics(
            downloadReason: { reason },
            fireExperimentPixel: { subfeatureID, metric, window, value in
                #expect(subfeatureID == "onboardingSegmentedExperiment")
                capture.pixels.append(Fired(metric, window, value))
            },
            fireExperimentPixelIfThresholdReached: { subfeatureID, metric, window, threshold in
                #expect(subfeatureID == "onboardingSegmentedExperiment")
                capture.thresholdPixels.append(Fired(metric, window, String(threshold)))
            }
        )
    }

    private static let reasons: [(OnboardingDownloadReason, String)] = [
        (.browserPrivately, "search"),
        (.privateAIChat, "ai-chat"),
        (.noAI, "no-ai"),
        (.blockAds, "ad-blocking")
    ]

    /// Every (threshold, window) pair in a table, as fired pixels for `metric`.
    private func table(_ metric: String, _ rows: [(thresholds: [Int], windows: [ClosedRange<Int>])]) -> Set<Fired> {
        Set(rows.flatMap { row in row.thresholds.flatMap { threshold in row.windows.map { Fired(metric, $0, String(threshold)) } } })
    }

    private func searchByReasonTable(_ metric: String) -> Set<Fired> {
        table(metric, [([1], [0...0, 1...1, 5...7, 8...14]), ([4, 6, 11, 21, 30], [5...7, 8...14])])
    }

    private func searchOnlyTable() -> Set<Fired> {
        table("search_only", [([1], [0...0, 1...1, 2...2, 3...3, 4...4, 5...5, 6...6, 7...7, 5...7, 8...14]),
                              ([4, 6, 11, 21, 30], [5...7, 8...14])])
    }

    // MARK: - Without a download reason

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

        makeMetrics(capture, reason: nil).fire(event)

        #expect(capture.pixels == [Fired(metric, 0...7, "1")])
        #expect(capture.thresholdPixels.isEmpty)
    }

    @available(macOS 13, *)
    @Test("Search only fires every threshold and window of the standard search metric", .timeLimit(.minutes(1)))
    func searchOnlyFiresStandardSearchTable() {
        let capture = Capture()

        makeMetrics(capture, reason: nil).fireSearchOnly()

        #expect(capture.thresholdPixels.count == 20)
        #expect(Set(capture.thresholdPixels) == searchOnlyTable())
        #expect(capture.pixels.isEmpty)
    }

    @available(macOS 13, *)
    @Test("Without a download reason, app use, search and Duck.ai prompts fire nothing", .timeLimit(.minutes(1)))
    func noReasonFiresNoPerReasonMetric() {
        let capture = Capture()
        let metrics = makeMetrics(capture, reason: nil)

        metrics.fireAppUse()
        metrics.fireSearch()
        metrics.fireAIPrompt()

        #expect(capture.pixels.isEmpty)
        #expect(capture.thresholdPixels.isEmpty)
    }

    // MARK: - With a download reason

    @available(macOS 13, *)
    @Test("Picking a reason fires download_reason_selected for it in the 0-7 day window",
          .timeLimit(.minutes(1)), arguments: reasons)
    func reasonSelected(reason: OnboardingDownloadReason, token: String) {
        let capture = Capture()

        makeMetrics(capture, reason: nil).fireReasonSelected(reason)

        #expect(capture.pixels == [Fired("download_reason_selected_\(token)", 0...7, "1")])
        #expect(capture.thresholdPixels.isEmpty)
    }

    @available(macOS 13, *)
    @Test("Onboarding completed also fires the per-reason copy in the 0-1, 0-5 and 0-7 day windows",
          .timeLimit(.minutes(1)), arguments: reasons)
    func onboardingCompletedByReason(reason: OnboardingDownloadReason, token: String) {
        let capture = Capture()

        makeMetrics(capture, reason: reason).fire(.onboardingCompleted)

        #expect(capture.pixels == [
            Fired("onboarding_completed", 0...7, "1"),
            Fired("download_reason_onboarding_completed_\(token)", 0...1, "1"),
            Fired("download_reason_onboarding_completed_\(token)", 0...5, "1"),
            Fired("download_reason_onboarding_completed_\(token)", 0...7, "1")
        ])
    }

    @available(macOS 13, *)
    @Test("Set default and add to Dock also fire the per-reason copy in the 0-7 day window",
          .timeLimit(.minutes(1)), arguments: reasons)
    func setDefaultAndAddToDockByReason(reason: OnboardingDownloadReason, token: String) {
        let capture = Capture()
        let metrics = makeMetrics(capture, reason: reason)

        metrics.fire(.setAsDefault)
        metrics.fire(.addToDock)

        #expect(capture.pixels == [
            Fired("set_default", 0...7, "1"),
            Fired("download_reason_set_default_\(token)", 0...7, "1"),
            Fired("add_to_dock", 0...7, "1"),
            Fired("download_reason_add_to_dock_\(token)", 0...7, "1")
        ])
    }

    @available(macOS 13, *)
    @Test("App use fires the per-reason copy at threshold 1 in D1, 5-7 and 8-14",
          .timeLimit(.minutes(1)), arguments: reasons)
    func appUseByReason(reason: OnboardingDownloadReason, token: String) {
        let capture = Capture()

        makeMetrics(capture, reason: reason).fireAppUse()

        #expect(capture.thresholdPixels.count == 3)
        #expect(Set(capture.thresholdPixels) == table("download_reason_app_use_\(token)", [([1], [1...1, 5...7, 8...14])]))
        #expect(capture.pixels.isEmpty)
    }

    @available(macOS 13, *)
    @Test("Search fires the per-reason search retention table", .timeLimit(.minutes(1)), arguments: reasons)
    func searchByReason(reason: OnboardingDownloadReason, token: String) {
        let capture = Capture()

        makeMetrics(capture, reason: reason).fireSearch()

        #expect(capture.thresholdPixels.count == 14)
        #expect(Set(capture.thresholdPixels) == searchByReasonTable("download_reason_search_retention_\(token)"))
    }

    @available(macOS 13, *)
    @Test("Search only fires the standard table and the per-reason copy", .timeLimit(.minutes(1)), arguments: reasons)
    func searchOnlyByReason(reason: OnboardingDownloadReason, token: String) {
        let capture = Capture()

        makeMetrics(capture, reason: reason).fireSearchOnly()

        #expect(capture.thresholdPixels.count == 34)
        #expect(Set(capture.thresholdPixels) == searchOnlyTable().union(searchByReasonTable("download_reason_search_only_\(token)")))
    }

    @available(macOS 13, *)
    @Test("A Duck.ai prompt fires the per-reason copy at threshold 1 in D0, D1, 5-7 and 8-14",
          .timeLimit(.minutes(1)), arguments: reasons)
    func aiPromptByReason(reason: OnboardingDownloadReason, token: String) {
        let capture = Capture()

        makeMetrics(capture, reason: reason).fireAIPrompt()

        #expect(capture.thresholdPixels.count == 4)
        #expect(Set(capture.thresholdPixels) == table("download_reason_ai_prompt_\(token)", [([1], [0...0, 1...1, 5...7, 8...14])]))
    }

    // MARK: - Live reason provider

    @available(macOS 13, *)
    @Test("The live provider returns the stored reason only for devices assigned to treatment",
          .timeLimit(.minutes(1)),
          arguments: [
            (FeatureFlag.OnboardingSegmentedCohort.treatment, true, OnboardingDownloadReason?.some(.privateAIChat)),
            (.control, true, nil),
            (.treatment, false, nil)
          ])
    func liveProviderGatesOnTreatment(cohort: FeatureFlag.OnboardingSegmentedCohort,
                                      isAssigned: Bool,
                                      expected: OnboardingDownloadReason?) {
        let store = MockKeyValueStore()
        let resumeStorage: any KeyedStoring<OnboardingResumeSettings> = store.keyedStoring()
        resumeStorage.downloadReason = OnboardingDownloadReason.privateAIChat.rawValue
        let featureFlagger = MockFeatureFlagger(resolveCohortStub: cohort, isAlreadyAssigned: isAssigned)

        let reason = OnboardingSegmentedExperimentMetrics.treatmentDownloadReason(featureFlagger: featureFlagger, resumeStorage: resumeStorage)

        #expect(reason == expected)
    }

    @available(macOS 13, *)
    @Test("The live provider returns nil for treatment without a stored reason", .timeLimit(.minutes(1)))
    func liveProviderWithoutStoredReason() {
        let resumeStorage: any KeyedStoring<OnboardingResumeSettings> = MockKeyValueStore().keyedStoring()
        let featureFlagger = MockFeatureFlagger(resolveCohortStub: FeatureFlag.OnboardingSegmentedCohort.treatment)

        #expect(OnboardingSegmentedExperimentMetrics.treatmentDownloadReason(featureFlagger: featureFlagger, resumeStorage: resumeStorage) == nil)
    }
}
