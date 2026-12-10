//
//  FirefoxDataImporterTests.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import FeatureFlags_macOS
import Foundation
import GRDB
import History
@_spi(Testing) import Persistence
@_spi(Testing) import PixelKit
import PrivacyConfig
import SharedTestUtilities
import WebExtensions
import XCTest

@testable import BrowserServicesKit
@testable import DuckDuckGo_Privacy_Browser

class FirefoxDataImporterTests: XCTestCase {

    @MainActor
    func testWhenImportingBookmarks_AndBookmarkImportSucceeds_ThenSummaryIsPopulated() async {
        let loginImporter = MockLoginImporter()
        let faviconManager = FaviconManagerMock()
        let bookmarkImporter = MockBookmarkImporter(importBookmarks: { _, _, _, _ in .init(successful: 1, duplicates: 2, failed: 3) })
        let importer = makeImporter(profileURL: resourceURL(), loginImporter: loginImporter, bookmarkImporter: bookmarkImporter, faviconManager: faviconManager)

        let result = await importer.importData(types: [.bookmarks])

        XCTAssertNil(result[.passwords])
        if case let .success(bookmarks) = result[.bookmarks] {
            XCTAssertEqual(bookmarks.successful, 1)
            XCTAssertEqual(bookmarks.duplicate, 2)
            XCTAssertEqual(bookmarks.failed, 3)
        } else {
            XCTFail("Received populated summary unexpectedly")
        }
    }

    @MainActor
    func testWhenImportingBookmarks_BookmarksAndFavoritesAreMerged_AndBookmarksBarIsNotFavorited() async {
        var bookmarksToImport: ImportedBookmarks?
        var bookmarksBarMarkedAsFavorites: Bool?

        let loginImporter = MockLoginImporter()
        let faviconManager = FaviconManagerMock()
        let bookmarkImporter = MockBookmarkImporter(importBookmarks: { bookmarks, _, markBookmarksBarAsFavorites, _ in
            bookmarksToImport = bookmarks
            bookmarksBarMarkedAsFavorites = markBookmarksBarAsFavorites
            return .init(successful: 1, duplicates: 2, failed: 3)
        })
        let importer = makeImporter(profileURL: resourceURL(), loginImporter: loginImporter, bookmarkImporter: bookmarkImporter, faviconManager: faviconManager)

        _ = await importer.importData(types: [.bookmarks])

        XCTAssertEqual(bookmarksToImport?.numberOfBookmarks, 14)
        XCTAssertEqual(bookmarksBarMarkedAsFavorites, false)
    }

    @MainActor
    func testWhenImportingBookmarksAndHistory_AndBookmarkImportFails_ThenHistoryIsImported() async throws {
        let parseResult = HistoryImport.ParseResult(visits: [visit(url: "https://duckduckgo.com")], skipped: 1)
        let historyImporter = MockHistoryImporter()
        historyImporter.summary = .init(imported: 2, alreadyInHistory: 1)
        let importer = makeImporter(profileURL: missingProfileURL,
                                    historyReader: MockFirefoxHistoryVisitsReader(result: .success(parseResult)),
                                    historyImporter: historyImporter)

        let result = await importer.importData(types: [.bookmarks, .history])

        XCTAssertEqual(result[.bookmarks]?.isSuccess, false)
        let history = try XCTUnwrap(result[.history]).get()
        XCTAssertEqual(history.successful, 2)
        XCTAssertEqual(history.duplicate, 1)
        XCTAssertEqual(historyImporter.importedParseResults, [parseResult])
    }

    @MainActor
    func testWhenHistoryCantBeRead_AndProfileHasNoPlacesDatabase_ThenSourceFileMissingPixelIsFired() async throws {
        let pixelKit = PixelKitMock()
        let importer = makeImporter(profileURL: try makeProfile(files: ["logins.json"]),
                                    historyReader: MockFirefoxHistoryVisitsReader(result: .failure(historyReadError)),
                                    pixelFiring: pixelKit)

        _ = await importer.importData(types: [.history])

        XCTAssertEqual(pixelKit.actualFireCalls.map(\.pixel.name), ["dataimport_history_source-file-missing_macos"])
        XCTAssertEqual(pixelKit.actualFireCalls.first?.pixel.parameters?["source"], "firefox")
        XCTAssertEqual(pixelKit.actualFireCalls.first?.frequency, .dailyAndCount)
    }

    @MainActor
    func testWhenHistoryCantBeRead_AndProfileHasPlacesDatabase_ThenSourceFileMissingPixelIsNotFired() async throws {
        let pixelKit = PixelKitMock()
        let importer = makeImporter(profileURL: try makeProfile(files: ["logins.json", "places.sqlite"]),
                                    historyReader: MockFirefoxHistoryVisitsReader(result: .failure(historyReadError)),
                                    pixelFiring: pixelKit)

        _ = await importer.importData(types: [.history])

        XCTAssertTrue(pixelKit.actualFireCalls.isEmpty)
    }

    func testWhenImporting_ThenPasswordManagerExtensionsOfTheProfileAreRecordedForFirefox() async throws {
        let profileURL = try makeProfile(files: ["places.sqlite"])
        try FileManager.default.createDirectory(at: profileURL.appendingPathComponent("extensions"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: profileURL.appendingPathComponent("extensions/support@lastpass.com.xpi").path, contents: Data("data".utf8))
        let flags = MockFeatureFlagger(featuresStub: [FeatureFlag.passwordManagerExtensionPromos.rawValue: true])
        let store = DetectedPasswordManagerExtensionsStore(keyValueStore: InMemoryThrowingKeyValueStore(), featureFlagger: flags)
        let importer = makeImporter(profileURL: profileURL, detectedPasswordManagerExtensions: store)

        _ = await importer.importData(types: [.history])

        XCTAssertEqual(store.extensions, [DetectedPasswordManagerExtension(extensionID: .lastPass, browser: .firefox)])
    }

    @MainActor
    func testWhenImportingBookmarks_FaviconsAreHandledAsBitmaps_IncludingSVGsThatCrashCoreSVG() async throws {
        let profileURL = try makeProfileWithFavicons(["https://svg.example": Data(FaviconTestFixtures.recursiveFilterSVG.utf8),
                                                      "https://broken.example": Data("not an image".utf8)])
        let faviconManager = FaviconManagerMock()
        let importer = makeImporter(profileURL: profileURL, faviconManager: faviconManager)

        _ = await importer.importData(types: [.bookmarks])

        let handled = try XCTUnwrap(faviconManager.handledFaviconsByDocumentUrl.first)
        let svgImage = try XCTUnwrap(handled[try XCTUnwrap(URL(string: "https://svg.example"))]?.first?.image)
        XCTAssertTrue(svgImage.representations.allSatisfy { $0 is NSBitmapImageRep })
        XCTAssertTrue(svgImage.hasVisiblePixels())
        XCTAssertNil(handled[try XCTUnwrap(URL(string: "https://broken.example"))]?.first?.image)
        XCTAssertEqual(handled.count, 5, "The three icons of the fixture are imported along with the two added ones")
    }

    /// A copy of the test profile whose favicons database has the given icons (page URL to image data) added.
    private func makeProfileWithFavicons(_ dataByPageURL: [String: Data]) throws -> URL {
        let profileURL = missingProfileURL
        try FileManager.default.createDirectory(at: profileURL, withIntermediateDirectories: true)
        for file in ["places.sqlite", "favicons.sqlite"] {
            try FileManager.default.copyItem(at: resourceURL().appendingPathComponent(file), to: profileURL.appendingPathComponent(file))
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: profileURL) }

        let queue = try DatabaseQueue(path: profileURL.appendingPathComponent("favicons.sqlite").path)
        try queue.write { database in
            for (index, entry) in dataByPageURL.enumerated() {
                let id = 1000 + index
                try database.execute(sql: "INSERT INTO moz_icons (id, icon_url, fixed_icon_url_hash, width, data) VALUES (?, ?, ?, 16, ?)",
                                     arguments: [id, entry.key + "/icon", id, entry.value])
                try database.execute(sql: "INSERT INTO moz_pages_w_icons (id, page_url, page_url_hash) VALUES (?, ?, ?)", arguments: [id, entry.key, id])
                try database.execute(sql: "INSERT INTO moz_icons_to_pages (page_id, icon_id) VALUES (?, ?)", arguments: [id, id])
            }
        }
        return profileURL
    }

    private var historyReadError: FirefoxHistoryVisitsReader.ImportError {
        FirefoxHistoryVisitsReader.ImportError(type: .copyTemporaryFile, underlyingError: nil)
    }

    private func makeProfile(files: [String]) throws -> URL {
        let profileURL = missingProfileURL
        try FileManager.default.createDirectory(at: profileURL, withIntermediateDirectories: true)
        for file in files {
            FileManager.default.createFile(atPath: profileURL.appendingPathComponent(file).path, contents: Data("data".utf8))
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: profileURL) }
        return profileURL
    }

    private var missingProfileURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func makeImporter(
        profileURL: URL,
        loginImporter: LoginImporter = MockLoginImporter(),
        bookmarkImporter: BookmarkImporter = MockBookmarkImporter(importBookmarks: { _, _, _, _ in .init(successful: 0, duplicates: 0, failed: 0) }),
        faviconManager: FaviconManagement = FaviconManagerMock(),
        faviconRasterizer: FaviconRasterizer = FaviconTestFixtures.makeRasterizer(),
        historyReader: FirefoxHistoryVisitsReaderProtocol = MockFirefoxHistoryVisitsReader(),
        historyImporter: HistoryImporterProtocol = MockHistoryImporter(),
        pixelFiring: PixelFiring? = nil,
        detectedPasswordManagerExtensions: DetectedPasswordManagerExtensionsStore? = nil
    ) -> FirefoxDataImporter {
        FirefoxDataImporter(profile: .init(browser: .firefox, profileURL: profileURL),
                            primaryPassword: nil,
                            loginImporter: loginImporter,
                            bookmarkImporter: bookmarkImporter,
                            faviconManager: faviconManager,
                            faviconRasterizer: faviconRasterizer,
                            historyReader: historyReader,
                            historyImporter: historyImporter,
                            pixelFiring: pixelFiring,
                            detectedPasswordManagerExtensions: detectedPasswordManagerExtensions)
    }

    private func visit(url: String) -> HistoryImport.Visit {
        HistoryImport.Visit(url: URL(string: url)!, title: nil, date: Date())
    }

    private func resourceURL() -> URL {
        let bundle = Bundle(for: FirefoxBookmarksReaderTests.self)
        return bundle.resourceURL!.appendingPathComponent("DataImportResources/TestFirefoxData")
    }
}

extension FirefoxDataImporter {
    func importData(types: Set<DataImport.DataType>) async -> DataImportSummary {
        return await importData(types: types).task.value
    }
}
