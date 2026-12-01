//
//  DuckAiDefaultModelNudgeStore.swift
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
import Persistence

/// How close this device is to the nudge that points users who keep switching models to the
/// default model setting.
public struct DuckAiDefaultModelNudgeState: Equatable {

    /// Picks of a model other than the default, counted only until the nudge has been shown.
    public let nonDefaultPicks: Int

    /// Terminal: once shown, the nudge never comes back on this device.
    public let shown: Bool

    public init(nonDefaultPicks: Int, shown: Bool) {
        self.nonDefaultPicks = nonDefaultPicks
        self.shown = shown
    }

    public var isDue: Bool {
        !shown && nonDefaultPicks >= 2
    }
}

/// Per device, so a user nudged on one device still sees it once on another.
public struct DuckAiDefaultModelNudgeStore {

    private enum Key: String {
        case nonDefaultPicks = "aichat.default-model-nudge.non-default-picks"
        case shown = "aichat.default-model-nudge.shown"
    }

    private let keyValueStore: ThrowingKeyValueStoring

    public init(keyValueStore: ThrowingKeyValueStoring = UserDefaults.standard) {
        self.keyValueStore = keyValueStore
    }

    public var state: DuckAiDefaultModelNudgeState {
        DuckAiDefaultModelNudgeState(nonDefaultPicks: read(Int.self, .nonDefaultPicks) ?? 0,
                                     shown: read(Bool.self, .shown) ?? false)
    }

    /// Does nothing once the nudge has been shown.
    public func recordNonDefaultPick() {
        let current = state
        guard !current.shown else { return }
        try? keyValueStore.set(current.nonDefaultPicks + 1, forKey: Key.nonDefaultPicks.rawValue)
    }

    public func markShown() {
        try? keyValueStore.set(true, forKey: Key.shown.rawValue)
    }

    private func read<T>(_ type: T.Type, _ key: Key) -> T? {
        (try? keyValueStore.object(forKey: key.rawValue)) as? T
    }
}
