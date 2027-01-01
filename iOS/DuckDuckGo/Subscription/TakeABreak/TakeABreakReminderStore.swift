//
//  TakeABreakReminderStore.swift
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

import AppEnvironment
import Foundation

struct TakeABreakReminder: Codable {

    let requestedAt: Date
    let months: Int

    static func fireDate(months: Int, accessEndDate: Date) -> Date? {
        Calendar.current.date(byAdding: .month, value: months, to: accessEndDate)
    }

    var isStale: Bool {
        guard let staleDate = Calendar.current.date(byAdding: .month, value: 1, to: requestedAt) else { return false }
        return staleDate <= Date()
    }
}

struct TakeABreakReminderStore {

    private static let reminderKey = "subscription-take-a-break-reminder"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .app) {
        self.defaults = defaults
    }

    var reminder: TakeABreakReminder? {
        get {
            defaults.data(forKey: Self.reminderKey).flatMap { try? JSONDecoder().decode(TakeABreakReminder.self, from: $0) }
        }
        nonmutating set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.reminderKey)
        }
    }
}
