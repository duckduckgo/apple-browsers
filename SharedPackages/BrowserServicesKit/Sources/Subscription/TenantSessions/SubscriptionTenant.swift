//
//  SubscriptionTenant.swift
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

/// A process other than the main app that keeps its own token session.
public enum SubscriptionTenant: String, CaseIterable {
    case vpn
    case pir

    /// The keychain item holding the tenant's own token container. Only the tenant writes it.
    public var ownedField: SubscriptionTokenKeychainStorage.SubscriptionKeychainField {
        switch self {
        case .vpn: return .vpnTokenContainer
        case .pir: return .pirTokenContainer
        }
    }

    /// The keychain item the main app uses to hand a token container to the tenant. Only the main app writes it.
    public var inboxField: SubscriptionTokenKeychainStorage.SubscriptionKeychainField {
        switch self {
        case .vpn: return .vpnInboxTokenContainer
        case .pir: return .pirInboxTokenContainer
        }
    }
}
