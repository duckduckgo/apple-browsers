//
//  PasswordManagerAppDetectorTests.swift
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
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class PasswordManagerAppDetectorTests: XCTestCase {

    private func installedPasswordManagers(withApps bundleIdentifiers: Set<String>) -> [PasswordManagerApp] {
        PasswordManagerAppDetector(isAppInstalled: { bundleIdentifiers.contains($0) }).installedPasswordManagers()
    }

    func testWhenNoAppIsInstalled_ThenNothingIsDetected() {
        XCTAssertEqual(installedPasswordManagers(withApps: []), [])
    }

    func testWhenAnAppIsInstalled_ThenItsPasswordManagerIsDetected() {
        let expectations: [(bundleIdentifier: String, passwordManager: PasswordManagerApp)] = [
            ("com.bitwarden.desktop", .bitwarden),
            ("com.1password.1password", .onePassword),
            ("com.agilebits.onepassword7", .onePassword),
            ("com.1password.safari", .onePassword),
            ("com.lastpass.lastpassmacdesktop", .lastPass),
            ("com.lastpass.lastpass", .lastPass),
            ("com.lastpass.lastpassforsafari", .lastPass),
            ("me.proton.pass.electron", .protonPass),
            ("me.proton.pass.catalyst", .protonPass),
            ("com.dashlane.dashlanephonefinal", .dashlane)
        ]

        for (bundleIdentifier, passwordManager) in expectations {
            XCTAssertEqual(installedPasswordManagers(withApps: [bundleIdentifier]), [passwordManager], bundleIdentifier)
        }
    }

    func testWhenSeveralAppsAreInstalled_ThenEachPasswordManagerIsDetectedOnce() {
        let apps: Set = ["com.bitwarden.desktop", "com.1password.1password", "com.agilebits.onepassword7"]

        XCTAssertEqual(installedPasswordManagers(withApps: apps), [.bitwarden, .onePassword])
    }

    func testWhenOnlyAnUnrelatedAppIsInstalled_ThenNothingIsDetected() {
        XCTAssertEqual(installedPasswordManagers(withApps: ["com.apple.Safari"]), [])
    }

    /// The Passwords app ships with macOS, so iCloud Passwords must never count, whatever is installed.
    func testWhenEveryAppIsInstalled_ThenICloudPasswordsIsNotDetected() {
        let detected = PasswordManagerAppDetector(isAppInstalled: { _ in true }).installedPasswordManagers()

        XCTAssertEqual(detected.map(\.chromeWebStoreID), [.bitwarden, .onePassword, .lastPass, .protonPass, .dashlane])
    }
}
