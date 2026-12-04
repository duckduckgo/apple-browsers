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

import BrowserServicesKit
import Core
import FeatureFlags_iOS
import Foundation
import Persistence
import PixelKit
import PrivacyConfig

private enum AtRiskSegmentMonitorStorageKeys: String, StorageKeyDescribing {
    case lastEvaluationDate = "at-risk-segments-last-evaluation-date"
    case atbOffset = "at-risk-segments-atb-offset"
}

struct AtRiskSegmentMonitorKeys: StoringKeys {
    let lastEvaluationDate = StorageKey<Date>(AtRiskSegmentMonitorStorageKeys.lastEvaluationDate)
    let atbOffset = StorageKey<Int>(AtRiskSegmentMonitorStorageKeys.atbOffset)
}

/// Evaluates the at-risk segments when the app comes to the foreground, the same moment the re-engagement prompt is decided,
/// so the experiment can be sized from the users who open the app.
///
/// The evaluation runs at most once per US Eastern day. Every input to the segments (active days, daily search counts,
/// install age) has day granularity, so the result can't change within a day, and each evaluation reads databases,
/// the keychain and the secure vault.
///
/// Nothing runs or is stored while the `atRiskSegments` flag is off.
final class AtRiskSegmentMonitor {

    private let featureFlagger: FeatureFlagger
    private let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys>
    private let matchingSegments: () -> Set<AtRiskSegment>?
    private let pixelFiring: PixelFiring?
    private let scheduleEvaluation: (@escaping () -> Void) -> Void
    private let dateProvider: () -> Date
    private let notificationCenter: NotificationCenter
    private var atbObserver: NSObjectProtocol?

    init(featureFlagger: FeatureFlagger,
         storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys>,
         matchingSegments: @escaping () -> Set<AtRiskSegment>?,
         pixelFiring: PixelFiring? = PixelKit.shared,
         scheduleEvaluation: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .utility).async(execute: $0) },
         dateProvider: @escaping () -> Date = Date.init,
         notificationCenter: NotificationCenter = .default) {
        self.featureFlagger = featureFlagger
        self.storage = storage
        self.matchingSegments = matchingSegments
        self.pixelFiring = pixelFiring
        self.scheduleEvaluation = scheduleEvaluation
        self.dateProvider = dateProvider
        self.notificationCenter = notificationCenter
        atbObserver = notificationCenter.addObserver(forName: .appUseDAU, object: nil, queue: nil) { [weak self] notification in
            self?.storeAtbOffset(from: notification)
        }
    }

    deinit {
        atbObserver.map(notificationCenter.removeObserver)
    }

    func evaluateIfNeeded() {
        guard featureFlagger.isFeatureOn(.atRiskSegments) else { return }

        let now = dateProvider()
        let lastEvaluationDate: Date?
        do {
            lastEvaluationDate = try storage.value(for: \.lastEvaluationDate)
            if let lastEvaluationDate, AtRiskSegmentCalendar.days(from: lastEvaluationDate, to: now) == 0 {
                return
            }
            try storage.set(now, for: \.lastEvaluationDate)
        } catch {
            return
        }

        scheduleEvaluation { [matchingSegments, storage, pixelFiring] in
            guard let segments = matchingSegments() else {
                try? storage.set(lastEvaluationDate, for: \.lastEvaluationDate)
                return
            }
            Self.report(segments, pixelFiring: pixelFiring)
        }
    }

    /// Stores the offset between calendar days and ATB days, learned from an app-use ATB, for counting active days.
    private func storeAtbOffset(from notification: Notification) {
        guard featureFlagger.isFeatureOn(.atRiskSegments),
              let atb = notification.userInfo?[StatisticsLoader.atbUserInfoKey] as? String else { return }
        let atbOffset = AtRiskSegmentCalendar.atbOffset(atb: Atb(version: atb, updateVersion: nil), receivedAt: dateProvider())
        try? storage.set(atbOffset, for: \.atbOffset)
    }

    private static func report(_ segments: Set<AtRiskSegment>, pixelFiring: PixelFiring?) {
#if DEBUG
        let result = segments.isEmpty ? "none" : segments.map(\.rawValue).sorted().joined(separator: ",")
        Logger.lifecycle.info("At-risk segments: \(result, privacy: .public)")
#endif
        guard !segments.isEmpty else { return }
        pixelFiring?.fire(AtRiskSegmentPixel.firstEntered(segments), frequency: .uniqueByName)
        for segment in segments.sorted(by: { $0.pixelValue < $1.pixelValue }) {
            pixelFiring?.fire(AtRiskSegmentPixel.entered(segment), frequency: .uniqueByNameAndParameters, options: .withoutAppVersion)
        }
    }
}
