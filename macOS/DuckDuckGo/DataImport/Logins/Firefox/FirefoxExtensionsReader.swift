//
//  FirefoxExtensionsReader.swift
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
import WebExtensions

/// Finds which password manager extensions a Firefox profile has installed.
struct FirefoxExtensionsReader {

    // Firefox add-on IDs of the same password managers. Checked one by one so the user's other extensions are never read.
    // Each is the `guid` of https://addons.mozilla.org/api/v5/addons/addon/<slug>/, e.g. slug `proton-pass`.
    private let passwordManagers: [ChromeWebStoreID: String] = [
        .bitwarden: "{446900e4-71c2-419f-a6a7-df9c091e268b}",
        .onePassword: "{d634138d-c276-4fc8-924b-40a0ea21d284}",
        .iCloudPasswords: "password-manager-firefox-extension@apple.com",
        .lastPass: "support@lastpass.com",
        .protonPass: "78272b6fa58f4a1abaac99321d503a20@proton.me",
        .dashlane: "jetpack-extension@dashlane.com"
    ]
    private let extensionsDirectoryURL: URL
    private let fileManager: FileManager

    init(firefoxProfileURL: URL, fileManager: FileManager = .default) {
        self.extensionsDirectoryURL = firefoxProfileURL.appendingPathComponent("extensions")
        self.fileManager = fileManager
    }

    func readInstalledPasswordManagers() -> Set<ChromeWebStoreID> {
        let installed = passwordManagers.filter { _, addonID in
            let addonURL = extensionsDirectoryURL.appendingPathComponent("\(addonID).xpi")
            return fileManager.fileExists(atPath: addonURL.path)
        }
        return Set(installed.keys)
    }
}
