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
import Persistence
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

    private static let referenceDate = Date(timeIntervalSince1970: 0)
    private static let referenceAtb = Atb(version: "v100-1", updateVersion: nil)

    /// Converts between calendar days and ATB days, so today's ATB day is known before today's ATB arrives
    /// and active days can be counted back from today.
    static func atbOffset(atb: Atb, receivedAt date: Date) -> Int {
        days(from: referenceDate, to: date) - atbDay(atb)
    }

    static func atbDay(_ atb: Atb) -> Int {
        atb - referenceAtb
    }

    static func atbDay(of date: Date, atbOffset: Int) -> Int {
        days(from: referenceDate, to: date) - atbOffset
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
    let storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys>
    let usageSegmentationStorage: UsageSegmentationStoring

    func activeDayOffsets(now: Date) -> Set<Int>? {
        let atbs = usageSegmentationStorage.appUseAtbs
        guard let latestAtb = atbs.last, let atbOffset = try? storage.value(for: \.atbOffset) else {
            return nil
        }
        let today = AtRiskSegmentCalendar.atbDay(of: now, atbOffset: atbOffset)
        // The latest ATB is after today, e.g. the device clock was moved back.
        guard today >= AtRiskSegmentCalendar.atbDay(latestAtb) else {
            return nil
        }
        var offsets: Set<Int> = [0]
        for atb in atbs {
            let offset = today - AtRiskSegmentCalendar.atbDay(atb)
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
    func savedIsDefaultBrowser() -> Bool?
}

struct DefaultBrowserStatusProvider: DefaultBrowserStatusProviding {
    let manager: DefaultBrowserManaging
    let storage: DefaultBrowserContextStorage

    func isDefaultBrowser() -> Bool? {
        if let saved = storage.defaultBrowserContext {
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

    func savedIsDefaultBrowser() -> Bool? {
        storage.defaultBrowserContext?.isDefaultBrowser
    }
}

/// The app's real inputs to the evaluator.
struct AtRiskSegmentAppInputs {
    let installDate: () -> Date?
    let activeDays: ActiveDaysProviding
    let defaultBrowser: DefaultBrowserStatusProviding

    init(installDate: @escaping () -> Date?, activeDays: ActiveDaysProviding, defaultBrowser: DefaultBrowserStatusProviding) {
        self.installDate = installDate
        self.activeDays = activeDays
        self.defaultBrowser = defaultBrowser
    }

    init(storage: any ThrowingKeyedStoring<AtRiskSegmentMonitorKeys>) {
        let installDate = { StatisticsUserDefaults().installDate }
        let defaultBrowserInfoStore = DefaultBrowserInfoStore()
        let defaultBrowserManager = DefaultBrowserManager(defaultBrowserInfoStore: defaultBrowserInfoStore,
                                                          defaultBrowserEventMapper: DefaultBrowserPromptManagerDebugPixelHandler(),
                                                          defaultBrowserChecker: SystemCheckDefaultBrowserService(application: UIApplication.shared))
        self.installDate = installDate
        self.activeDays = ActiveDaysProvider(storage: storage,
                                             usageSegmentationStorage: UsageSegmentationStorage())
        self.defaultBrowser = DefaultBrowserStatusProvider(manager: defaultBrowserManager,
                                                           storage: defaultBrowserInfoStore)
    }
}
