//
//  SubscriptionSharedDefaultsKeys.swift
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

/// Keys in the subscription app-group `UserDefaults`, shared by the main app and its extensions.
public enum SubscriptionSharedDefaultsKeys {
    /// The date of the last explicit sign-out. A token issued at or before it must not be used.
    public static let signOutCutoff = "com.duckduckgo.subscription.signOutCutoff"
}
