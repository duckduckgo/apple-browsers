//
//  AtRiskSegmentDebugSupport.swift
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
import Persistence
import PrivacyConfig

/// For display in the Debug menu only. Must not leave the device: never send, log or attach it.
struct AtRiskSegmentDiagnostics {
    /// `nil` when the inputs aren't known yet.
    let segments: Set<AtRiskSegment>?
    let thresholds: AtRiskSegmentThresholds
    let actualInstallAgeDays: Int?
    let actualActiveDayOffsets: Set<Int>?
    /// The default-browser answer from the system (or its rate-limit fallback), and the last one saved.
    let actualIsDefaultBrowser: Bool?
    let savedIsDefaultBrowser: Bool?
    let featureUsage: [FeatureUsageRow]
    /// Searches on each day, indexed by days before today (0 is today).
    let dailySearchCounts: [Int]
}

struct FeatureUsageRow {
    let title: String
    /// `nil` when the signal can't be read.
    let isUsed: Bool?
}

struct AtRiskSegmentDebugSupport {
    let evaluator: AtRiskSegmentEvaluator
    /// The real inputs, without the Debug menu's overrides, for showing what the app actually sees.
    let inputs: AtRiskSegmentAppInputs
    let searchCounts: DailySearchCountsProviding & SearchCountStoring & SearchCountDebugWriting
    let featureUsage: FeatureUsageProviding
    let monitorStorage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys>
    let featureFlagger: FeatureFlagger
    var dateProvider: () -> Date = Date.init

    func lastEvaluationDate() -> Date? {
        try? monitorStorage.value(for: \.lastEvaluationDate)
    }

    func clearLastEvaluationDate() {
        try? monitorStorage.removeValue(for: \.lastEvaluationDate)
    }

    func diagnostics() -> AtRiskSegmentDiagnostics {
        let now = dateProvider()
        return AtRiskSegmentDiagnostics(segments: evaluator.matchingSegments(),
                                        thresholds: evaluator.currentThresholds(),
                                        actualInstallAgeDays: inputs.installDate().map { AtRiskSegmentCalendar.days(from: $0, to: now) },
                                        actualActiveDayOffsets: inputs.activeDays.activeDayOffsets(now: now),
                                        actualIsDefaultBrowser: inputs.defaultBrowser.isDefaultBrowser(),
                                        savedIsDefaultBrowser: inputs.defaultBrowser.savedIsDefaultBrowser(),
                                        featureUsage: featureUsageRows(),
                                        dailySearchCounts: searchCounts.dailySearchCounts(daysBefore: now))
    }

    private func featureUsageRows() -> [FeatureUsageRow] {
        [FeatureUsageRow(title: "Bookmarks", isUsed: featureUsage.bookmarksCount > 0),
         FeatureUsageRow(title: "Sync", isUsed: featureUsage.isSyncEnabled),
         FeatureUsageRow(title: "Subscription", isUsed: featureUsage.isSubscriber),
         FeatureUsageRow(title: "Duck Player", isUsed: featureUsage.hasUsedDuckPlayer),
         FeatureUsageRow(title: "Personal Information Removal", isUsed: featureUsage.didActivateFreemiumPIR),
         FeatureUsageRow(title: "Duck.ai", isUsed: featureUsage.hasUsedDuckAI),
         FeatureUsageRow(title: "Passwords", isUsed: featureUsage.hasUsedPasswords),
         FeatureUsageRow(title: "Email Protection", isUsed: featureUsage.isEmailProtectionSignedIn),
         FeatureUsageRow(title: "Add to Dock", isUsed: featureUsage.hasTappedAddToDock)]
    }
}
