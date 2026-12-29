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

import Combine
import Foundation
import Network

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
        /// The downloadable model is about 1 GB, so the app starts it only on a network that isn't metered.
        case waitForUnmeteredNetwork
        case turnOn(AIChatLocalModelEngineKind)
    }

    /// - Parameters:
    ///   - isAIFeaturesOn: The user's Duck.ai switch in Settings. While it's off, Settings hides the
    ///     rows that would undo the opt-in, so it waits.
    ///   - isNetworkUnmetered: Nil until the network was checked.
    ///   - hasSavedPageSummariesModel: The Apple Intelligence setting was ever saved, either way.
    ///   - installState: The downloadable model's. Anything but `notInstalled` is the user's request.
    ///   - state: What Duck.ai would be told now.
    static func decide(isEnabled: Bool,
                       isAIFeaturesOn: Bool,
                       isNetworkUnmetered: Bool?,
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
        guard isAIFeaturesOn, state == .notSetUp else { return .nothing }
        if activeEngine == .llama, isNetworkUnmetered != true {
            return .waitForUnmeteredNetwork
        }
        return .turnOn(activeEngine)
    }

    /// Whether the network is neither expensive, like cellular or a hotspot, nor in Low Data Mode.
    /// The monitor starts on subscription, stops when it's cancelled, and reports on its own queue.
    /// The subject keeps the latest report, because the monitor's first one can arrive before the
    /// subscriber is attached, and a device that stays on one network sends no second.
    public static func unmeteredNetworkPublisher() -> AnyPublisher<Bool, Never> {
        Deferred {
            let subject = CurrentValueSubject<Bool?, Never>(nil)
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                subject.send(path.status == .satisfied && !path.isExpensive && !path.isConstrained)
            }
            monitor.start(queue: DispatchQueue(label: "com.duckduckgo.aiChat.localModel.autoOptInNetwork"))
            return subject.compactMap { $0 }.handleEvents(receiveCancel: { monitor.cancel() })
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }
}

extension UserDefaults {

    private static let localModelAutoOptInKey = "aichat.localModel.autoOptIn"

    var localModelAutoOptInOutcome: AIChatLocalModelAutoOptIn.Outcome? {
        get { string(forKey: Self.localModelAutoOptInKey).flatMap(AIChatLocalModelAutoOptIn.Outcome.init(rawValue:)) }
        set { set(newValue?.rawValue, forKey: Self.localModelAutoOptInKey) }
    }
}
