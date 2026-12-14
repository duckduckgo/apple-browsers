//
//  ChromiumExtensionsReader.swift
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

/// Finds which password manager extensions a Chromium profile has installed.
struct ChromiumExtensionsReader {

    // Checked one by one so the user's other extensions are never read.
    private let passwordManagers: [ChromeWebStoreID] = [.bitwarden, .onePassword, .iCloudPasswords, .lastPass, .protonPass, .dashlane]
    private let extensionsDirectoryURL: URL
    private let fileManager: FileManager

    init(chromiumDataDirectoryURL: URL, fileManager: FileManager = .default) {
        self.extensionsDirectoryURL = chromiumDataDirectoryURL.appendingPathComponent("Extensions")
        self.fileManager = fileManager
    }

    func readInstalledPasswordManagers() -> Set<ChromeWebStoreID> {
        Set(passwordManagers.filter { fileManager.directoryExists(atPath: extensionsDirectoryURL.appendingPathComponent($0.rawValue).path) })
    }
}
