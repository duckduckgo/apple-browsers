//
//  FirefoxExtensionsReaderTests.swift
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
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class FirefoxExtensionsReaderTests: XCTestCase {

    func testWhenProfileHasNoExtensionsFolder_ThenNothingIsFound() throws {
        let profileURL = try makeProfile(addonIDs: nil)

        XCTAssertEqual(FirefoxExtensionsReader(firefoxProfileURL: profileURL).readInstalledPasswordManagers(), [])
    }

    func testWhenAPasswordManagerExtensionIsInstalled_ThenItIsFound() throws {
        let passwordManagers: [ChromeWebStoreID: String] = [
            .bitwarden: "{446900e4-71c2-419f-a6a7-df9c091e268b}",
            .onePassword: "{d634138d-c276-4fc8-924b-40a0ea21d284}",
            .iCloudPasswords: "password-manager-firefox-extension@apple.com",
            .lastPass: "support@lastpass.com",
            .protonPass: "78272b6fa58f4a1abaac99321d503a20@proton.me",
            .dashlane: "jetpack-extension@dashlane.com"
        ]

        for (passwordManager, addonID) in passwordManagers {
            let profileURL = try makeProfile(addonIDs: [addonID])

            XCTAssertEqual(FirefoxExtensionsReader(firefoxProfileURL: profileURL).readInstalledPasswordManagers(), [passwordManager])
        }
    }

    func testWhenSeveralPasswordManagerExtensionsAreInstalled_ThenAllAreFound() throws {
        let profileURL = try makeProfile(addonIDs: ["{446900e4-71c2-419f-a6a7-df9c091e268b}", "support@lastpass.com"])

        XCTAssertEqual(FirefoxExtensionsReader(firefoxProfileURL: profileURL).readInstalledPasswordManagers(), [.bitwarden, .lastPass])
    }

    func testWhenOnlyAnUnrelatedExtensionIsInstalled_ThenNothingIsFound() throws {
        let profileURL = try makeProfile(addonIDs: ["uBlock0@raymondhill.net"])

        XCTAssertEqual(FirefoxExtensionsReader(firefoxProfileURL: profileURL).readInstalledPasswordManagers(), [])
    }

    private func makeProfile(addonIDs: [String]?) throws -> URL {
        let profileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: profileURL, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: profileURL) }
        guard let addonIDs else { return profileURL }
        let extensionsURL = profileURL.appendingPathComponent("extensions")
        try FileManager.default.createDirectory(at: extensionsURL, withIntermediateDirectories: true)
        for addonID in addonIDs {
            FileManager.default.createFile(atPath: extensionsURL.appendingPathComponent("\(addonID).xpi").path, contents: Data("data".utf8))
        }
        return profileURL
    }
}
