//
//  AdBlockingExtensionState.swift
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

/// Which groups of the ad blocking extension's scripts and rulesets run.
public struct AdBlockingExtensionState: Equatable, Sendable {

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
