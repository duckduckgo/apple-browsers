//
//  TopSitesPickerFaviconSeederTests.swift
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

import AppKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class TopSitesPickerFaviconSeederTests: XCTestCase {
    private var rootDirectory: URL!
    private var iconsDirectory: URL!

    override func setUpWithError() throws {
        rootDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        iconsDirectory = rootDirectory.appendingPathComponent("top-sites")
        try FileManager.default.createDirectory(at: iconsDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: rootDirectory)
    }

    @MainActor
    func testSeedFavicons_StoresTheBundledIconOnlyForSitesTheNewTabPageHasNoIconFor() async throws {
        let youtubeIcon = try bundleIcon(named: "youtube")
        let outlookIcon = try bundleIcon(named: "outlook")
        try bundleIcon(named: "reddit")
        try bundleIcon(named: "secret", in: rootDirectory)
        let faviconManager = FaviconManagerMock()
        faviconManager.setImage(NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in true }, forHost: "www.reddit.com")
        faviconManager.faviconURLsByHost["outlook.live.com"] = URL(string: "https://outlook.live.com/favicon.ico")
        let seeder = TopSitesPickerFaviconSeeder(faviconManager: faviconManager, iconsDirectory: iconsDirectory)
        let sites = [
            site(id: "youtube", url: "https://www.youtube.com"),
            site(id: "outlook", url: "https://outlook.live.com"),
            site(id: "reddit", url: "https://www.reddit.com"),
            site(id: "netflix", url: "https://www.netflix.com"),
            site(id: "../secret", url: "https://secret.example"),
        ]

        await seeder.seedFavicons(for: sites)

        XCTAssertEqual(faviconManager.storedFavicons, [
            storedIcon(youtubeIcon, siteID: "youtube", documentURL: "https://www.youtube.com/"),
            storedIcon(outlookIcon, siteID: "outlook", documentURL: "https://outlook.live.com"),
        ])
    }
}

private extension TopSitesPickerFaviconSeederTests {

    @discardableResult
    func bundleIcon(named name: String, in directory: URL? = nil) throws -> Data {
        let data = Data(name.utf8)
        try data.write(to: (directory ?? iconsDirectory).appendingPathComponent(name).appendingPathExtension("png"))
        return data
    }

    func site(id: String, url: String) -> OnboardingUserScript.FavoriteSite {
        OnboardingUserScript.FavoriteSite(id: id, url: URL(string: url)!, title: id)
    }

    func storedIcon(_ imageData: Data, siteID: String, documentURL: String) -> FaviconManagerMock.StoredFavicon {
        FaviconManagerMock.StoredFavicon(imageData: imageData,
                                         faviconURL: URL(string: "duck://onboarding/assets/img/v4/top-sites/\(siteID).png"),
                                         documentURL: URL(string: documentURL)!)
    }
}
