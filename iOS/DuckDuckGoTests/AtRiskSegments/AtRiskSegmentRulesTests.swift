//
//  AtRiskSegmentRulesTests.swift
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
@testable import DuckDuckGo

struct AtRiskSegmentThresholdsTests {

    @available(iOS 16, macOS 13, *)
    @Test("Empty settings use the in-app defaults", .timeLimit(.minutes(1)))
    func defaultsWhenSettingsEmpty() {
        let thresholds = AtRiskSegmentThresholds(settings: [:])

        #expect(thresholds.value(for: .dailyEarlierMinActiveDays) == 13)
        #expect(thresholds.value(for: .dailyRecentMinInactiveGap) == 3)
        #expect(thresholds.value(for: .weeklyEarlierMinActiveDaysPerPeriod) == 4)
        #expect(thresholds.value(for: .weeklyRecentMaxActiveDaysPerPeriod) == 2)
        #expect(thresholds.value(for: .highVolumeEarlierMinSearchesPerDay) == 7)
        #expect(thresholds.value(for: .highVolumeRecentMaxSearchesPerDay) == 3)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A remote value overrides only its own default", .timeLimit(.minutes(1)))
    func overridesSingleValue() {
        let thresholds = AtRiskSegmentThresholds(settings: ["highVolumeEarlierMinSearchesPerDay": 5])

        #expect(thresholds.value(for: .highVolumeEarlierMinSearchesPerDay) == 5)
        #expect(thresholds.value(for: .highVolumeRecentMaxSearchesPerDay) == 3)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A value of the wrong type falls back to the default", .timeLimit(.minutes(1)))
    func ignoresInvalidTypes() {
        let thresholds = AtRiskSegmentThresholds(settings: ["dailyRecentMinInactiveGap": "4"])

        #expect(thresholds.value(for: .dailyRecentMinInactiveGap) == 3)
    }
}

struct AtRiskSegmentWindowTests {

    @available(iOS 16, macOS 13, *)
    @Test("The windows cover days 0-13 and 14-27 before today", .timeLimit(.minutes(1)))
    func windowRanges() {
        #expect(AtRiskSegmentWindow.recent == 0...13)
        #expect(AtRiskSegmentWindow.earlier == 14...27)
        #expect(AtRiskSegmentWindow.all == 0...27)
    }
}

struct AtRiskSegmentRulesTests {

    private let thresholds = AtRiskSegmentThresholds(settings: [:])

    private func matches(_ segment: AtRiskSegment, _ input: AtRiskSegmentInput) -> Bool {
        segment.rule(thresholds: thresholds).matches(input)
    }

    // MARK: Daily

    @available(iOS 16, macOS 13, *)
    @Test("Daily: active every day in both windows doesn't match", .timeLimit(.minutes(1)))
    func dailyStillActiveDoesNotMatch() {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.allDays)

        #expect(matches(.daily, input) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Daily: every day earlier, then every 4 days recently matches", .timeLimit(.minutes(1)))
    func dailyDropToEveryFourDaysMatches() {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0, 4, 8, 12]))

        #expect(matches(.daily, input) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Daily: a gap of 2 inactive days in the recent window doesn't match", .timeLimit(.minutes(1)))
    func dailyShortGapDoesNotMatch() {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0, 3]))

        #expect(matches(.daily, input) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Daily: a short gap between two older recent days doesn't match", .timeLimit(.minutes(1)))
    func dailyShortGapAwayFromTodayDoesNotMatch() {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0, 4, 6]))

        #expect(matches(.daily, input) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Daily: a short gap at the outer edge of the recent window doesn't match", .timeLimit(.minutes(1)))
    func dailyShortGapAtRecentEdgeDoesNotMatch() {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0, 11, 13]))

        #expect(matches(.daily, input) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Daily: one missing day in the earlier window still matches", .timeLimit(.minutes(1)))
    func dailyOneMissingEarlierDayMatches() {
        let earlier = AtRiskSegmentWindow.earlier.filter { $0 != 20 }
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0], earlier: earlier))

        #expect(matches(.daily, input) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Daily: two missing days in the earlier window don't match", .timeLimit(.minutes(1)))
    func dailyTwoMissingEarlierDaysDoNotMatch() {
        let earlier = AtRiskSegmentWindow.earlier.filter { $0 != 20 && $0 != 25 }
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0], earlier: earlier))

        #expect(matches(.daily, input) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Daily: only today active in the recent window matches", .timeLimit(.minutes(1)))
    func dailyOnlyTodayMatches() {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0]))

        #expect(matches(.daily, input) == true)
    }

    // MARK: Weekly

    @available(iOS 16, macOS 13, *)
    @Test("Weekly: 4 days per period earlier, 2 per period recently matches", .timeLimit(.minutes(1)))
    func weeklyDropMatches() {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0, 5, 7, 12],
                                                                                           earlier: [14, 15, 16, 17, 21, 22, 23, 24]))

        #expect(matches(.weekly, input) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Weekly: either earlier period with 3 active days doesn't match", .timeLimit(.minutes(1)),
          arguments: [
            [14, 15, 16, 21, 22, 23, 24],
            [14, 15, 16, 17, 21, 22, 23]
          ])
    func weeklyLowEarlierPeriodDoesNotMatch(earlier: [Int]) {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0], earlier: earlier))

        #expect(matches(.weekly, input) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Weekly: either recent period with 3 active days doesn't match", .timeLimit(.minutes(1)),
          arguments: [
            [0, 2, 4],
            [0, 7, 9, 11]
          ])
    func weeklyBusyRecentPeriodDoesNotMatch(recent: [Int]) {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: recent))

        #expect(matches(.weekly, input) == false)
    }

    // MARK: High volume

    @available(iOS 16, macOS 13, *)
    @Test("High volume: averages of 7 earlier and 3 recently match", .timeLimit(.minutes(1)))
    func highVolumeDropMatches() {
        let input = AtRiskSegmentFixtures.input(searchCounts: AtRiskSegmentFixtures.searchCounts(earlier: 7, recent: 3))

        #expect(matches(.highVolume, input) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("High volume: an earlier average just below 7 doesn't match", .timeLimit(.minutes(1)))
    func highVolumeLowEarlierAverageDoesNotMatch() {
        var counts = AtRiskSegmentFixtures.searchCounts(earlier: 7, recent: 3)
        counts[20] = 6

        #expect(matches(.highVolume, AtRiskSegmentFixtures.input(searchCounts: counts)) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("High volume: a recent average just above 3 doesn't match", .timeLimit(.minutes(1)))
    func highVolumeHighRecentAverageDoesNotMatch() {
        var counts = AtRiskSegmentFixtures.searchCounts(earlier: 7, recent: 3)
        counts[5] = 4

        #expect(matches(.highVolume, AtRiskSegmentFixtures.input(searchCounts: counts)) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("High volume: a quiet earlier day balanced by a busy one matches", .timeLimit(.minutes(1)))
    func highVolumeEarlierDaysAverageOut() {
        var counts = AtRiskSegmentFixtures.searchCounts(earlier: 7, recent: 3)
        counts[20] = 0
        counts[21] = 14

        #expect(matches(.highVolume, AtRiskSegmentFixtures.input(searchCounts: counts)) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("High volume: a busy recent day balanced by a quiet one matches", .timeLimit(.minutes(1)))
    func highVolumeRecentDaysAverageOut() {
        var counts = AtRiskSegmentFixtures.searchCounts(earlier: 7, recent: 3)
        counts[5] = 6
        counts[6] = 0

        #expect(matches(.highVolume, AtRiskSegmentFixtures.input(searchCounts: counts)) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("High volume: searches outside the two windows don't count", .timeLimit(.minutes(1)))
    func highVolumeIgnoresDaysOutsideWindows() {
        var counts = AtRiskSegmentFixtures.searchCounts(earlier: 7, recent: 3)
        counts[20] = 6
        counts[29] = 100

        #expect(matches(.highVolume, AtRiskSegmentFixtures.input(searchCounts: counts)) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("High volume: no recorded searches doesn't match", .timeLimit(.minutes(1)))
    func highVolumeNoDataDoesNotMatch() {
        #expect(matches(.highVolume, AtRiskSegmentFixtures.input()) == false)
    }

    // MARK: Single use

    @available(iOS 16, macOS 13, *)
    @Test("Single use: no feature used matches", .timeLimit(.minutes(1)))
    func singleUseMatches() {
        #expect(matches(.singleUse, AtRiskSegmentFixtures.input()) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Single use: any one feature used doesn't match", .timeLimit(.minutes(1)),
          arguments: [
            StubFeatureUsage(bookmarksCount: 1),
            StubFeatureUsage(isSyncEnabled: true),
            StubFeatureUsage(isSubscriber: true),
            StubFeatureUsage(hasUsedDuckPlayer: true),
            StubFeatureUsage(didActivateFreemiumPIR: true),
            StubFeatureUsage(hasUsedDuckAI: true),
            StubFeatureUsage(hasUsedPasswords: true),
            StubFeatureUsage(isEmailProtectionSignedIn: true),
            StubFeatureUsage(hasTappedAddToDock: true)
          ])
    func singleUseAnyFeatureDoesNotMatch(usage: StubFeatureUsage) {
        #expect(matches(.singleUse, AtRiskSegmentFixtures.input(featureUsage: usage)) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Single use: any one unknown signal doesn't match", .timeLimit(.minutes(1)),
          arguments: [
            StubFeatureUsage(hasUsedPasswords: nil),
            StubFeatureUsage(isEmailProtectionSignedIn: nil),
            StubFeatureUsage(hasTappedAddToDock: nil)
          ])
    func singleUseUnknownSignalDoesNotMatch(usage: StubFeatureUsage) {
        #expect(matches(.singleUse, AtRiskSegmentFixtures.input(featureUsage: usage)) == false)
    }

    // MARK: Overlap

    @available(iOS 16, macOS 13, *)
    @Test("A user can match daily and weekly at the same time", .timeLimit(.minutes(1)))
    func dailyAndWeeklyBothMatch() {
        let input = AtRiskSegmentFixtures.input(activeDays: AtRiskSegmentFixtures.activeDays(recent: [0, 4, 8, 12]))

        #expect(matches(.daily, input) == true)
        #expect(matches(.weekly, input) == true)
    }

    // MARK: Remote thresholds

    @available(iOS 16, macOS 13, *)
    @Test("Each remote threshold changes its rule's result", .timeLimit(.minutes(1)),
          arguments: ThresholdOverrideCase.all)
    func remoteThresholdOverride(_ testCase: ThresholdOverrideCase) {
        let input = AtRiskSegmentFixtures.input(activeDays: testCase.activeDays, searchCounts: testCase.searchCounts)
        let overridden = AtRiskSegmentThresholds(settings: [testCase.key: testCase.value])

        #expect(testCase.segment.rule(thresholds: thresholds).matches(input) == false)
        #expect(testCase.segment.rule(thresholds: overridden).matches(input) == true)
    }
}

struct ThresholdOverrideCase: CustomTestStringConvertible {
    let key: String
    let value: Int
    let segment: AtRiskSegment
    var activeDays: Set<Int> = [0]
    var searchCounts: [Int] = Array(repeating: 0, count: 30)

    var testDescription: String { "\(key) = \(value)" }

    static let all = [
        ThresholdOverrideCase(key: "dailyEarlierMinActiveDays", value: 12, segment: .daily,
                              activeDays: AtRiskSegmentFixtures.activeDays(recent: [0], earlier: AtRiskSegmentWindow.earlier.filter { $0 != 20 && $0 != 25 })),
        ThresholdOverrideCase(key: "dailyRecentMinInactiveGap", value: 2, segment: .daily,
                              activeDays: AtRiskSegmentFixtures.activeDays(recent: [0, 3])),
        ThresholdOverrideCase(key: "weeklyEarlierMinActiveDaysPerPeriod", value: 3, segment: .weekly,
                              activeDays: AtRiskSegmentFixtures.activeDays(recent: [0], earlier: [14, 15, 16, 21, 22, 23])),
        ThresholdOverrideCase(key: "weeklyRecentMaxActiveDaysPerPeriod", value: 3, segment: .weekly,
                              activeDays: AtRiskSegmentFixtures.activeDays(recent: [0, 2, 4])),
        ThresholdOverrideCase(key: "highVolumeEarlierMinSearchesPerDay", value: 6, segment: .highVolume,
                              searchCounts: AtRiskSegmentFixtures.searchCounts(earlier: 6, recent: 3)),
        ThresholdOverrideCase(key: "highVolumeRecentMaxSearchesPerDay", value: 4, segment: .highVolume,
                              searchCounts: AtRiskSegmentFixtures.searchCounts(earlier: 7, recent: 4))
    ]
}
