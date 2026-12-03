//
//  AtRiskSegmentEvaluator.swift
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

import FeatureFlags_iOS
import Foundation
import PrivacyConfig

final class AtRiskSegmentEvaluator {

    static let minDaysSinceInstall = AtRiskSegmentWindow.all.count

    let currentThresholds: () -> AtRiskSegmentThresholds
    private let featureFlagger: FeatureFlagger
    private let installDateProvider: () -> Date?
    private let activeDays: ActiveDaysProviding
    private let searchCounts: DailySearchCountsProviding
    private let featureUsage: FeatureUsageProviding
    private let defaultBrowser: DefaultBrowserStatusProviding
    private let dateProvider: () -> Date

    init(featureFlagger: FeatureFlagger,
         thresholds: @escaping () -> AtRiskSegmentThresholds,
         installDateProvider: @escaping () -> Date?,
         activeDays: ActiveDaysProviding,
         searchCounts: DailySearchCountsProviding,
         featureUsage: FeatureUsageProviding,
         defaultBrowser: DefaultBrowserStatusProviding,
         dateProvider: @escaping () -> Date = Date.init) {
        self.featureFlagger = featureFlagger
        self.currentThresholds = thresholds
        self.installDateProvider = installDateProvider
        self.activeDays = activeDays
        self.searchCounts = searchCounts
        self.featureUsage = featureUsage
        self.defaultBrowser = defaultBrowser
        self.dateProvider = dateProvider
    }

    convenience init(featureFlagger: FeatureFlagger,
                     privacyConfigurationManager: PrivacyConfigurationManaging,
                     searchCounts: DailySearchCountsProviding,
                     featureUsage: FeatureUsageProviding,
                     inputs: AtRiskSegmentAppInputs = AtRiskSegmentAppInputs()) {
        self.init(featureFlagger: featureFlagger,
                  thresholds: { AtRiskSegmentThresholds(privacyConfigurationManager: privacyConfigurationManager) },
                  installDateProvider: inputs.installDate,
                  activeDays: inputs.activeDays,
                  searchCounts: searchCounts,
                  featureUsage: featureUsage,
                  defaultBrowser: inputs.defaultBrowser)
    }

    func matchingSegments() -> Set<AtRiskSegment> {
        guard featureFlagger.isFeatureOn(.atRiskSegments) else { return [] }

        let now = dateProvider()
        guard let installAge = installDateProvider().map({ AtRiskSegmentCalendar.days(from: $0, to: now) }),
              installAge >= Self.minDaysSinceInstall,
              let activeDayOffsets = activeDays.activeDayOffsets(now: now) else {
            return []
        }

        let input = AtRiskSegmentInput(activeDayOffsets: activeDayOffsets,
                                       searchCountsByDaysAgo: searchCounts.dailySearchCounts(daysBefore: now),
                                       featureUsage: featureUsage)
        let thresholds = currentThresholds()
        let matched = Set(AtRiskSegment.allCases.filter { $0.rule(thresholds: thresholds).matches(input) })
        guard !matched.isEmpty, defaultBrowser.isDefaultBrowser() == false else { return [] }
        return matched
    }
}

extension DailySearchCountsProviding {
    func dailySearchCounts(daysBefore date: Date) -> [Int] {
        Array(dailySearchCounts(endingOn: date).reversed())
    }
}
