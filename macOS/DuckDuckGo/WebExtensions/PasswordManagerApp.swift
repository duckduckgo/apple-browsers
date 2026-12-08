//
//  PasswordManagerApp.swift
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

import WebExtensions

/// A third-party password manager that ships a Mac app.
///
/// iCloud Passwords is left out: its app ships with macOS, so it says nothing about the user's choice.
enum PasswordManagerApp: CaseIterable {
    case bitwarden
    case onePassword
    case lastPass
    case protonPass
    case dashlane

    var chromeWebStoreID: ChromeWebStoreID {
        switch self {
        case .bitwarden: .bitwarden
        case .onePassword: .onePassword
        case .lastPass: .lastPass
        case .protonPass: .protonPass
        case .dashlane: .dashlane
        }
    }

    /// Every app the password manager ships, including older versions and Safari companions.
    var bundleIdentifiers: [String] {
        switch self {
        case .bitwarden: ["com.bitwarden.desktop"]
        case .onePassword: ["com.1password.1password", "com.agilebits.onepassword7", "com.1password.safari"]
        case .lastPass: ["com.lastpass.lastpassmacdesktop", "com.lastpass.lastpass", "com.lastpass.lastpassforsafari"]
        case .protonPass: ["me.proton.pass.electron", "me.proton.pass.catalyst"]
        case .dashlane: ["com.dashlane.dashlanephonefinal"]
        }
    }
}
