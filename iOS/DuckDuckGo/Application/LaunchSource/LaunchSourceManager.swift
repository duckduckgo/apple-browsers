//
//  LaunchSourceManager.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import AppEnvironment

protocol LaunchSourceManaging {
    var source: LaunchSource { get }
    func setSource(_ source: LaunchSource)
    func handleAppAction(_ appAction: LaunchAction)

    /// Whether the current foreground was opened with intent: Siri, Shortcuts, a notification, Handoff, a link...
    /// Only launch modals read it; navigation and other features keep using `source`.
    @MainActor var isOpenedWithIntent: Bool { get }
    @MainActor func markOpenedWithIntent()

    /// The foreground the app is in, so work that outlives it (a launch waiting on authentication) can tell it's stale.
    @MainActor var currentForeground: ForegroundID { get }
    /// Called when the app leaves the foreground: clears the intent mark and starts a new `ForegroundID`.
    @MainActor func endForeground()

    /// When the current foreground began. Launch modal checks can wait on authentication, so time away is measured from here.
    var foregroundStartDate: Date? { get }
    func beginForeground(at date: Date)
}

enum LaunchSource: String {
    case standard
    case shortcut
    case URL
}

struct ForegroundID: Equatable {
    let value: Int
}

final class LaunchSourceManager: LaunchSourceManaging {
    var source: LaunchSource = .standard

    @MainActor private(set) var isOpenedWithIntent = false
    @MainActor private(set) var currentForeground = ForegroundID(value: 0)

    private(set) var foregroundStartDate: Date?

    public init() { }
    
    func setSource(_ source: LaunchSource) {
        Logger.lifecycle.debug("Setting Source \(source.rawValue, privacy: .public)")
        self.source = source
    }

    func handleAppAction(_ appAction: LaunchAction) {
        switch appAction {
        case .handleShortcutItem:
            setSource(.shortcut)
        case .openURL:
            setSource(.URL)
        case .handleUserActivity:
            setSource(.standard)
        case .standardLaunch:
            setSource(.standard)
        }
    }

    @MainActor
    func markOpenedWithIntent() {
        Logger.lifecycle.debug("Opened with intent")
        isOpenedWithIntent = true
    }

    func beginForeground(at date: Date) {
        foregroundStartDate = date
    }

    @MainActor
    func endForeground() {
        isOpenedWithIntent = false
        currentForeground = ForegroundID(value: currentForeground.value &+ 1)
    }
}
