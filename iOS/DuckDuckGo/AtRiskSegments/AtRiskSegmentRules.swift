//
//  AtRiskSegmentRules.swift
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

/// Decides whether a user's input puts them in one at-risk segment.
protocol AtRiskSegmentRule {
    func matches(_ input: AtRiskSegmentInput) -> Bool
}

extension AtRiskSegment {
    func rule(thresholds: AtRiskSegmentThresholds) -> AtRiskSegmentRule {
        switch self {
        case .daily: DailySegmentRule(thresholds: thresholds)
        case .weekly: WeeklySegmentRule(thresholds: thresholds)
        case .highVolume: HighVolumeSegmentRule(thresholds: thresholds)
        case .singleUse: SingleUseSegmentRule()
        }
    }
}

private extension AtRiskSegmentInput {

    func activeDayCount(in days: ClosedRange<Int>) -> Int {
        activeDayOffsets.filter(days.contains).count
    }

    func searchCount(in days: ClosedRange<Int>) -> Int {
        days.reduce(0) { $0 + (searchCountsByDaysAgo.indices.contains($1) ? searchCountsByDaysAgo[$1] : 0) }
    }
}

struct DailySegmentRule: AtRiskSegmentRule {
    let earlierMinActiveDays: Int
    let recentMinInactiveGap: Int

    init(thresholds: AtRiskSegmentThresholds) {
        earlierMinActiveDays = thresholds.value(for: .dailyEarlierMinActiveDays)
        recentMinInactiveGap = thresholds.value(for: .dailyRecentMinInactiveGap)
    }

    /// Matches users who were active on at least `earlierMinActiveDays` days of the earlier window,
    /// and whose active days in the recent window are each separated by at least `recentMinInactiveGap`
    /// inactive days.
    func matches(_ input: AtRiskSegmentInput) -> Bool {
        guard input.activeDayCount(in: AtRiskSegmentWindow.earlier) >= earlierMinActiveDays else {
            return false
        }
        let recentActiveDays = input.activeDayOffsets.filter(AtRiskSegmentWindow.recent.contains).sorted()
        return zip(recentActiveDays, recentActiveDays.dropFirst()).allSatisfy { newer, older in
            older - newer - 1 >= recentMinInactiveGap
        }
    }
}

struct WeeklySegmentRule: AtRiskSegmentRule {
    let earlierMinActiveDaysPerPeriod: Int
    let recentMaxActiveDaysPerPeriod: Int

    init(thresholds: AtRiskSegmentThresholds) {
        earlierMinActiveDaysPerPeriod = thresholds.value(for: .weeklyEarlierMinActiveDaysPerPeriod)
        recentMaxActiveDaysPerPeriod = thresholds.value(for: .weeklyRecentMaxActiveDaysPerPeriod)
    }

    /// Matches users who were active on at least `earlierMinActiveDaysPerPeriod` days in each 7-day period
    /// of the earlier window, and on at most `recentMaxActiveDaysPerPeriod` days in each 7-day period
    /// of the recent window. Periods are counted back from today, not calendar weeks.
    func matches(_ input: AtRiskSegmentInput) -> Bool {
        let earlierWasActive = weeks(in: AtRiskSegmentWindow.earlier).allSatisfy {
            input.activeDayCount(in: $0) >= earlierMinActiveDaysPerPeriod
        }
        let recentDropped = weeks(in: AtRiskSegmentWindow.recent).allSatisfy {
            input.activeDayCount(in: $0) <= recentMaxActiveDaysPerPeriod
        }
        return earlierWasActive && recentDropped
    }

    private func weeks(in window: ClosedRange<Int>) -> [ClosedRange<Int>] {
        stride(from: window.lowerBound, through: window.upperBound, by: 7).map { $0...min($0 + 6, window.upperBound) }
    }
}

struct HighVolumeSegmentRule: AtRiskSegmentRule {
    let earlierMinSearchesPerDay: Int
    let recentMaxSearchesPerDay: Int

    init(thresholds: AtRiskSegmentThresholds) {
        earlierMinSearchesPerDay = thresholds.value(for: .highVolumeEarlierMinSearchesPerDay)
        recentMaxSearchesPerDay = thresholds.value(for: .highVolumeRecentMaxSearchesPerDay)
    }

    /// Matches users who averaged at least `earlierMinSearchesPerDay` searches a day across the earlier window,
    /// and at most `recentMaxSearchesPerDay` a day across the recent window. Only searches count, and days
    /// with no recorded searches count as zero.
    func matches(_ input: AtRiskSegmentInput) -> Bool {
        let earlier = AtRiskSegmentWindow.earlier
        let recent = AtRiskSegmentWindow.recent
        let earlierWasHigh = input.searchCount(in: earlier) >= earlierMinSearchesPerDay * earlier.count
        let recentDropped = input.searchCount(in: recent) <= recentMaxSearchesPerDay * recent.count
        return earlierWasHigh && recentDropped
    }
}

struct SingleUseSegmentRule: AtRiskSegmentRule {

    /// Matches users who use none of the key features read by `FeatureUsageProviding`.
    func matches(_ input: AtRiskSegmentInput) -> Bool {
        let usage = input.featureUsage
        let usedAnyFeature = usage.bookmarksCount > 0
            || usage.isSyncEnabled
            || usage.isSubscriber
            || usage.hasUsedDuckPlayer
            || usage.didActivateFreemiumPIR
            || usage.hasUsedDuckAI
        guard !usedAnyFeature else { return false }
        // These reads can fail (nil). A failed read means the user isn't matched, instead of counting it as not used.
        return usage.hasUsedPasswords == false
            && usage.isEmailProtectionSignedIn == false
            && usage.hasTappedAddToDock == false
    }
}
