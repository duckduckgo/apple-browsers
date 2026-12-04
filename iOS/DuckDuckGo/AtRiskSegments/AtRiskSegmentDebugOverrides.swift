//
//  AtRiskSegmentDebugOverrides.swift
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
import Foundation
import Persistence

enum AtRiskSegmentDebugStorageKeys: String, StorageKeyDescribing {
    case installAgeDays = "at-risk-segments-debug-install-age-days"
    case isDefaultBrowser = "at-risk-segments-debug-is-default-browser"
    case activeDayOffsets = "at-risk-segments-debug-active-day-offsets"
}

struct AtRiskSegmentDebugOverridesKeys: StoringKeys {
    let installAgeDays = StorageKey<Int>(AtRiskSegmentDebugStorageKeys.installAgeDays)
    let isDefaultBrowser = StorageKey<Bool>(AtRiskSegmentDebugStorageKeys.isDefaultBrowser)
    let activeDayOffsets = StorageKey<[Int]>(AtRiskSegmentDebugStorageKeys.activeDayOffsets)
}

extension AtRiskSegmentAppInputs {

    /// The inputs with the Debug menu's overrides applied. The evaluator uses these; the Debug menu's own diagnostics read the real ones.
    func withDebugOverrides(_ overrides: any KeyedStoring<AtRiskSegmentDebugOverridesKeys> = UserDefaults.app.keyedStoring(),
                            dateProvider: @escaping () -> Date = Date.init) -> AtRiskSegmentAppInputs {
        let realInstallDate = installDate
        return AtRiskSegmentAppInputs(installDate: {
            guard let days = overrides.installAgeDays else { return realInstallDate() }
            return AtRiskSegmentCalendar.eastern.date(byAdding: .day, value: -days, to: dateProvider())
        },
                                      activeDays: DebugOverriddenActiveDays(base: activeDays, overrides: overrides),
                                      defaultBrowser: DebugOverriddenDefaultBrowser(base: defaultBrowser, overrides: overrides))
    }
}

private struct DebugOverriddenActiveDays: ActiveDaysProviding {
    let base: ActiveDaysProviding
    let overrides: any KeyedStoring<AtRiskSegmentDebugOverridesKeys>

    func activeDayOffsets(now: Date) -> Set<Int>? {
        guard let offsets = overrides.activeDayOffsets else { return base.activeDayOffsets(now: now) }
        return Set(offsets.filter(AtRiskSegmentWindow.all.contains)).union([0])
    }
}

private struct DebugOverriddenDefaultBrowser: DefaultBrowserStatusProviding {
    let base: DefaultBrowserStatusProviding
    let overrides: any KeyedStoring<AtRiskSegmentDebugOverridesKeys>

    func isDefaultBrowser() -> Bool? {
        overrides.isDefaultBrowser ?? base.isDefaultBrowser()
    }

    func savedIsDefaultBrowser() -> Bool? {
        overrides.isDefaultBrowser ?? base.savedIsDefaultBrowser()
    }
}
