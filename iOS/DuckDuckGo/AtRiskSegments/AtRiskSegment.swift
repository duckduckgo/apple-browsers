//
//  AtRiskSegment.swift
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

/// Users whose app use has dropped, or never took off.
///
/// The daily, weekly and high-volume segments compare the recent window (the last 14 days)
/// with the earlier window (the 14 days before that).
enum AtRiskSegment: String, CaseIterable {
    /// Dropped from near-daily use to long gaps between active days (see `dailyEarlierMinActiveDays`).
    case daily
    /// Dropped from regular use each week to occasional use (see `weeklyEarlierMinActiveDaysPerPeriod`).
    case weekly
    /// Dropped from a high volume of searches to a low volume (see `highVolumeEarlierMinSearchesPerDay`).
    case highVolume
    /// Haven't used any of the app's key features (or, for features without a "has used" signal, don't currently use them).
    case singleUse
}

struct AtRiskSegmentThresholds {

    enum Setting: String {
        /// Minimum number of active days in the earlier window for a user in the daily segment.
        case dailyEarlierMinActiveDays
        /// Minimum number of inactive days between any two active days in the recent window for a user in the daily segment.
        case dailyRecentMinInactiveGap
        /// Minimum number of active days in each 7-day period of the earlier window for a user in the weekly segment.
        case weeklyEarlierMinActiveDaysPerPeriod
        /// Maximum number of active days in each 7-day period of the recent window for a user in the weekly segment.
        case weeklyRecentMaxActiveDaysPerPeriod
        /// Minimum average searches per day in the earlier window for a user in the high-volume segment.
        case highVolumeEarlierMinSearchesPerDay
        /// Maximum average searches per day in the recent window for a user in the high-volume segment.
        case highVolumeRecentMaxSearchesPerDay

        var defaultValue: Int {
            switch self {
            case .dailyEarlierMinActiveDays: 13
            case .dailyRecentMinInactiveGap: 3
            case .weeklyEarlierMinActiveDaysPerPeriod: 4
            case .weeklyRecentMaxActiveDaysPerPeriod: 2
            case .highVolumeEarlierMinSearchesPerDay: 7
            case .highVolumeRecentMaxSearchesPerDay: 3
            }
        }
    }

    private let settings: [String: Any]

    init(settings: [String: Any]) {
        self.settings = settings
    }

    func value(for setting: Setting) -> Int {
        settings[setting.rawValue] as? Int ?? setting.defaultValue
    }
}

struct AtRiskSegmentInput {
    /// Days the app was used, counted in days before today (0 is today).
    let activeDayOffsets: Set<Int>
    /// Searches on each day, indexed by days before today (0 is today), like `activeDayOffsets`.
    let searchCountsByDaysAgo: [Int]
    /// Feature-use signals read by the single-use segment.
    let featureUsage: FeatureUsageProviding
}

enum AtRiskSegmentWindow {
    static let recent = 0...13
    static let earlier = 14...27
    static let all = recent.lowerBound...earlier.upperBound
}
