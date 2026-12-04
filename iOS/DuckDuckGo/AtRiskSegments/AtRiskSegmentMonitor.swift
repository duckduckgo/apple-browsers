//
//  AtRiskSegmentMonitor.swift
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

import Core
import FeatureFlags_iOS
import Foundation
import Persistence
import PrivacyConfig

private enum AtRiskSegmentMonitorStorageKeys: String, StorageKeyDescribing {
    case lastEvaluationDate = "at-risk-segments-last-evaluation-date"
}

struct AtRiskSegmentMonitorKeys: StoringKeys {
    let lastEvaluationDate = StorageKey<Date>(AtRiskSegmentMonitorStorageKeys.lastEvaluationDate)
}

/// Evaluates the at-risk segments when the app comes to the foreground, the same moment the re-engagement prompt is decided,
/// so the experiment can be sized from the users who open the app.
///
/// The evaluation runs at most once per US Eastern day. Every input to the segments (active days, daily search counts,
/// install age) has day granularity, so the result can't change within a day, and each evaluation reads databases,
/// the keychain and the secure vault. The day is stored before evaluating, so a later foreground the same day does nothing.
/// Nothing runs or is stored while the `atRiskSegments` flag is off.
final class AtRiskSegmentMonitor {

    private let featureFlagger: FeatureFlagger
    private let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys>
    private let matchingSegments: () -> Set<AtRiskSegment>
    private let scheduleEvaluation: (@escaping () -> Void) -> Void
    private let dateProvider: () -> Date

    init(featureFlagger: FeatureFlagger,
         storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys>,
         matchingSegments: @escaping () -> Set<AtRiskSegment>,
         scheduleEvaluation: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .utility).async(execute: $0) },
         dateProvider: @escaping () -> Date = Date.init) {
        self.featureFlagger = featureFlagger
        self.storage = storage
        self.matchingSegments = matchingSegments
        self.scheduleEvaluation = scheduleEvaluation
        self.dateProvider = dateProvider
    }

    func evaluateIfNeeded() {
        guard featureFlagger.isFeatureOn(.atRiskSegments) else { return }

        let now = dateProvider()
        do {
            if let last = try storage.value(for: \.lastEvaluationDate), AtRiskSegmentCalendar.days(from: last, to: now) == 0 {
                return
            }
            try storage.set(now, for: \.lastEvaluationDate)
        } catch {
            return
        }

        scheduleEvaluation { [matchingSegments] in
            Self.report(matchingSegments())
        }
    }

    private static func report(_ segments: Set<AtRiskSegment>) {
#if DEBUG
        let result = segments.isEmpty ? "none" : segments.map(\.rawValue).sorted().joined(separator: ",")
        Logger.lifecycle.info("At-risk segments: \(result, privacy: .public)")
#endif
    }
}
