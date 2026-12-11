//
//  ChromiumExtensionsReaderTests.swift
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

final class ChromiumExtensionsReaderTests: XCTestCase {

    func testWhenProfileHasNoExtensionsFolder_ThenNothingIsFound() throws {
        let profileURL = try makeProfile(extensionIDs: nil)

        XCTAssertEqual(ChromiumExtensionsReader(chromiumDataDirectoryURL: profileURL).readInstalledPasswordManagers(), [])
    }

    func testWhenAPasswordManagerExtensionIsInstalled_ThenItIsFound() throws {
        let passwordManagers: [ChromeWebStoreID] = [.bitwarden, .onePassword, .iCloudPasswords, .lastPass, .protonPass, .dashlane]

        for passwordManager in passwordManagers {
            let profileURL = try makeProfile(extensionIDs: [passwordManager.rawValue])

            XCTAssertEqual(ChromiumExtensionsReader(chromiumDataDirectoryURL: profileURL).readInstalledPasswordManagers(), [passwordManager])
        }
    }

    func testWhenSeveralPasswordManagerExtensionsAreInstalled_ThenAllAreFound() throws {
        let profileURL = try makeProfile(extensionIDs: [ChromeWebStoreID.bitwarden.rawValue, ChromeWebStoreID.onePassword.rawValue])

        XCTAssertEqual(ChromiumExtensionsReader(chromiumDataDirectoryURL: profileURL).readInstalledPasswordManagers(), [.bitwarden, .onePassword])
    }

    func testWhenOnlyAnUnrelatedExtensionIsInstalled_ThenNothingIsFound() throws {
        let profileURL = try makeProfile(extensionIDs: ["cjpalhdlnbpafiamejdnhcphjbkeiagm"])

        XCTAssertEqual(ChromiumExtensionsReader(chromiumDataDirectoryURL: profileURL).readInstalledPasswordManagers(), [])
    }

    private func makeProfile(extensionIDs: [String]?) throws -> URL {
        let profileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: profileURL, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: profileURL) }
        for extensionID in extensionIDs ?? [] {
            try FileManager.default.createDirectory(at: profileURL.appendingPathComponent("Extensions").appendingPathComponent(extensionID),
                                                    withIntermediateDirectories: true)
        }
        return profileURL
    }
}
