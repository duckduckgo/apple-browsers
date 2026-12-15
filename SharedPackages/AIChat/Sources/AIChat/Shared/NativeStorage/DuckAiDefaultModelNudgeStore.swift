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

/// How close this device is to the nudge that points users who keep starting new chats on the same
/// non-default model to the default model setting. Matches web and Android.
///
/// `streakChats` counts consecutive sent chats on `streakModelId`. The nudge is due when a new chat
/// picks that model again: after one such chat the first time, after two once a nudge has been shown.
public struct DuckAiDefaultModelNudgeState: Equatable {

    static let firstNudgeChats = 1
    static let recurringNudgeChats = 2
    static let dismissalsBeforeRetiring = 2

    public let streakModelId: String?
    public let streakChats: Int
    public let nudgesShown: Int
    public let dismissals: Int
    public let settingsOpened: Bool

    public init(streakModelId: String? = nil, streakChats: Int = 0, nudgesShown: Int = 0, dismissals: Int = 0, settingsOpened: Bool = false) {
        self.streakModelId = streakModelId
        self.streakChats = streakChats
        self.nudgesShown = nudgesShown
        self.dismissals = dismissals
        self.settingsOpened = settingsOpened
    }

    /// Terminal: the user followed the link, or closed the nudge twice.
    public var isRetired: Bool {
        settingsOpened || dismissals >= Self.dismissalsBeforeRetiring
    }

    public func isDue(for modelId: String?) -> Bool {
        guard !isRetired, let modelId, modelId == streakModelId else { return false }
        let chatsNeeded = nudgesShown == 0 ? Self.firstNudgeChats : Self.recurringNudgeChats
        return streakChats >= chatsNeeded
    }
}

/// Per device: web and Android keep their own count, and nothing syncs it.
public struct DuckAiDefaultModelNudgeStore {

    private enum Key: String {
        case streakModelId = "aichat.default-model-nudge.streak-model"
        case streakChats = "aichat.default-model-nudge.streak-chats"
        case nudgesShown = "aichat.default-model-nudge.nudges-shown"
        case dismissals = "aichat.default-model-nudge.dismissals"
        case settingsOpened = "aichat.default-model-nudge.settings-opened"
    }

    private let keyValueStore: ThrowingKeyValueStoring

    public init(keyValueStore: ThrowingKeyValueStoring = UserDefaults.standard) {
        self.keyValueStore = keyValueStore
    }

    public var state: DuckAiDefaultModelNudgeState {
        DuckAiDefaultModelNudgeState(streakModelId: read(String.self, .streakModelId),
                                     streakChats: read(Int.self, .streakChats) ?? 0,
                                     nudgesShown: read(Int.self, .nudgesShown) ?? 0,
                                     dismissals: read(Int.self, .dismissals) ?? 0,
                                     settingsOpened: read(Bool.self, .settingsOpened) ?? false)
    }

    /// A new chat was sent on `nonDefaultModelId`, or on the default model when `nil`, which ends the streak.
    public func recordSentChat(nonDefaultModelId: String?) {
        let current = state
        guard let nonDefaultModelId else {
            resetStreak()
            return
        }
        if current.streakModelId == nonDefaultModelId {
            write(current.streakChats + 1, .streakChats)
        } else {
            write(nonDefaultModelId, .streakModelId)
            write(1, .streakChats)
        }
    }

    /// The nudge reached the screen. The streak starts over, so the next one needs a fresh run of chats.
    public func recordNudgeShown() {
        write(state.nudgesShown + 1, .nudgesShown)
        resetStreak()
    }

    public func recordDismissal() {
        write(state.dismissals + 1, .dismissals)
    }

    public func recordSettingsOpened() {
        write(true, .settingsOpened)
    }

    private func resetStreak() {
        try? keyValueStore.removeObject(forKey: Key.streakModelId.rawValue)
        write(0, .streakChats)
    }

    private func write(_ value: Any, _ key: Key) {
        try? keyValueStore.set(value, forKey: key.rawValue)
    }

    private func read<T>(_ type: T.Type, _ key: Key) -> T? {
        (try? keyValueStore.object(forKey: key.rawValue)) as? T
    }
}
