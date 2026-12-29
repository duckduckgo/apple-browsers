//
//  AIChatLocalModelAutoOptIn.swift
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

/// Turns on a local model once for someone who never chose one, so internal users try it before a
/// wider release. It runs at most once per device, and never after the user chose anything, going
/// back to the cloud or uninstalling the model included.
public enum AIChatLocalModelAutoOptIn {

    /// Saved so the opt-in never runs twice. There's none until one of these happens.
    public enum Outcome: String, Sendable {
        /// The app turned on the local model.
        case optedIn = "opted_in"
        /// The user chose before the app could, or had chosen before the opt-in existed.
        case userChose = "user_chose"
    }

    enum Decision: Equatable {
        case nothing
        case recordUserChoice
        case turnOn(AIChatLocalModelEngineKind)
    }

    /// - Parameters:
    ///   - hasSavedPageSummariesModel: The Apple Intelligence setting was ever saved, either way.
    ///   - installState: The downloadable model's. Anything but `notInstalled` is the user's request.
    ///   - state: What Duck.ai would be told now.
    static func decide(isEnabled: Bool,
                       outcome: Outcome?,
                       hasSavedPageSummariesModel: Bool,
                       installState: AIChatLocalModelInstallState,
                       activeEngine: AIChatLocalModelEngineKind,
                       state: AIChatLocalModelState?) -> Decision {
        guard isEnabled, outcome == nil else { return .nothing }
        // Saved for good, so uninstalling or turning it off later doesn't make them look new.
        if hasSavedPageSummariesModel || installState != .notInstalled {
            return .recordUserChoice
        }
        // Waits while the device can't run either engine. Apple's own model may still be downloading,
        // and an engine that becomes available later still finds someone who never chose.
        guard state == .notSetUp else { return .nothing }
        return .turnOn(activeEngine)
    }
}

extension UserDefaults {

    private static let localModelAutoOptInKey = "aichat.localModel.autoOptIn"

    var localModelAutoOptInOutcome: AIChatLocalModelAutoOptIn.Outcome? {
        get { string(forKey: Self.localModelAutoOptInKey).flatMap(AIChatLocalModelAutoOptIn.Outcome.init(rawValue:)) }
        set { set(newValue?.rawValue, forKey: Self.localModelAutoOptInKey) }
    }
}
