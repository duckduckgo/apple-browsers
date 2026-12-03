//
//  AtRiskSegmentProviders.swift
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
import PrivacyConfig
import SetDefaultBrowserCore
import UIKit

enum AtRiskSegmentCalendar {
    static let eastern: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    static func days(from start: Date, to end: Date) -> Int {
        eastern.dateComponents([.day], from: eastern.startOfDay(for: start), to: eastern.startOfDay(for: end)).day ?? 0
    }
}

extension AtRiskSegmentThresholds {
    init(privacyConfigurationManager: PrivacyConfigurationManaging) {
        let json = privacyConfigurationManager.privacyConfig.settings(for: iOSBrowserConfigSubfeature.atRiskSegments)
        let settings = json.flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        self.init(settings: settings ?? [:])
    }
}

protocol ActiveDaysProviding {
    /// Days before today (0 = today) on which the app was used, within the last 28 days; `nil` if unknown.
    func activeDayOffsets(now: Date) -> Set<Int>?
}

struct ActiveDaysProvider: ActiveDaysProviding {
    let installDateProvider: () -> Date?
    let usageSegmentationStorage: UsageSegmentationStoring

    func activeDayOffsets(now: Date) -> Set<Int>? {
        let atbs = usageSegmentationStorage.appUseAtbs
        guard let installDate = installDateProvider(), let installAtb = atbs.first else {
            return nil
        }
        let today = AtRiskSegmentCalendar.days(from: installDate, to: now)
        var offsets: Set<Int> = [0]
        for atb in atbs {
            let offset = today - (atb - installAtb)
            if AtRiskSegmentWindow.all.contains(offset) {
                offsets.insert(offset)
            }
        }
        return offsets
    }
}

protocol DefaultBrowserStatusProviding {
    /// `nil` when the status can't be determined.
    func isDefaultBrowser() -> Bool?
}

struct DefaultBrowserStatusProvider: DefaultBrowserStatusProviding {
    let manager: DefaultBrowserManaging
    let storage: DefaultBrowserContextStorage
    let dateProvider: () -> Date

    func isDefaultBrowser() -> Bool? {
        if let saved = storage.defaultBrowserContext,
           let nextRetry = saved.nextRetryAvailableDate,
           Date(timeIntervalSince1970: nextRetry) > dateProvider() {
            return saved.isDefaultBrowser
        }
        switch manager.defaultBrowserInfo() {
        case .success(let newInfo):
            return newInfo.isDefaultBrowser
        case .failure(.rateLimitReached(let updatedStoredInfo)):
            return updatedStoredInfo?.isDefaultBrowser
        case .failure(.notSupportedOnCurrentOSVersion), .failure(.unknownError):
            return nil
        }
    }
}

/// The app's real inputs to the evaluator.
struct AtRiskSegmentAppInputs {
    let installDate: () -> Date?
    let activeDays: ActiveDaysProviding
    let defaultBrowser: DefaultBrowserStatusProviding

    init() {
        let installDate = { StatisticsUserDefaults().installDate }
        let defaultBrowserInfoStore = DefaultBrowserInfoStore()
        let defaultBrowserManager = DefaultBrowserManager(defaultBrowserInfoStore: defaultBrowserInfoStore,
                                                          defaultBrowserEventMapper: DefaultBrowserPromptManagerDebugPixelHandler(),
                                                          defaultBrowserChecker: SystemCheckDefaultBrowserService(application: UIApplication.shared))
        self.installDate = installDate
        self.activeDays = ActiveDaysProvider(installDateProvider: installDate,
                                             usageSegmentationStorage: UsageSegmentationStorage())
        self.defaultBrowser = DefaultBrowserStatusProvider(manager: defaultBrowserManager,
                                                           storage: defaultBrowserInfoStore,
                                                           dateProvider: Date.init)
    }
}
