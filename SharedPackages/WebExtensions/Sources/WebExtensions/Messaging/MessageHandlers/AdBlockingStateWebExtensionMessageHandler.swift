//
//  AdBlockingStateWebExtensionMessageHandler.swift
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

/// What the app tells the ad blocking extension, which uses it to pick the scripts and rulesets it runs.
public struct AdBlockingExtensionState: Equatable {

    /// Whether the user's ad blocking is on (see `AdBlockingAvailabilityProviding.isEnabled`).
    public let adBlocking: Bool
    /// Whether the scripts every user gets are rolled out (see `AdBlockingAvailabilityProviding.isAllUsersScriptsEnabled`).
    public let allUsers: Bool

    public init(adBlocking: Bool, allUsers: Bool) {
        self.adBlocking = adBlocking
        self.allUsers = allUsers
    }

    public init(availability: AdBlockingAvailabilityProviding) {
        self.init(adBlocking: availability.isEnabled, allUsers: availability.isAllUsersScriptsEnabled)
    }
}

/// Answers the ad blocking extension's `adBlocking` messages.
///
/// The extension asks for the state when its background starts. The app reloads the extension when the state
/// changes (see `WebExtensionLifecycleCoordinator`), so it asks again.
@available(macOS 15.4, iOS 18.4, *)
public final class AdBlockingStateWebExtensionMessageHandler: WebExtensionMessageHandler {

    enum Method: String {
        case getState
    }

    private let state: @MainActor () -> AdBlockingExtensionState

    public var handledFeatureName: String { "adBlocking" }

    /// - Parameter state: Read on the main actor, where the app updates the ad blocking state.
    public init(state: @escaping @MainActor () -> AdBlockingExtensionState) {
        self.state = state
    }

    public convenience init(adBlockingAvailability: AdBlockingAvailabilityProviding) {
        self.init(state: { [adBlockingAvailability] in AdBlockingExtensionState(availability: adBlockingAvailability) })
    }

    public func handleMessage(_ message: WebExtensionMessage) async -> WebExtensionMessageResult {
        guard let method = Method(rawValue: message.method) else {
            return .failure(WebExtensionMessageHandlerError.unknownMethod(message.method))
        }
        switch method {
        case .getState:
            let current = await state()
            return .success([
                "adBlocking": current.adBlocking,
                "allUsers": current.allUsers,
            ])
        }
    }
}
