//
//  FirefoxDataImporter.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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
import Foundation
import History
import SecureStorage
import PixelKit
import BrowserServicesKit

internal class FirefoxDataImporter: DataImporter {

    private let loginImporter: LoginImporter
    private let bookmarkImporter: BookmarkImporter
    private let faviconManager: FaviconManagement
    private let faviconRasterizer: FaviconRasterizer
    private let historyReader: FirefoxHistoryVisitsReaderProtocol
    private let historyImporter: HistoryImporterProtocol
    private let pixelFiring: PixelFiring?
    private let detectedPasswordManagerExtensions: DetectedPasswordManagerExtensionsStore?
    private let profile: DataImport.BrowserProfile
    private var source: DataImport.Source {
        profile.browser.importSource
    }

    private let primaryPassword: String?

    init(
        profile: DataImport.BrowserProfile,
        primaryPassword: String?,
        loginImporter: LoginImporter,
        bookmarkImporter: BookmarkImporter,
        faviconManager: FaviconManagement,
        faviconRasterizer: FaviconRasterizer,
        historyReader: FirefoxHistoryVisitsReaderProtocol,
        historyImporter: HistoryImporterProtocol,
        pixelFiring: PixelFiring? = PixelKit.shared,
        detectedPasswordManagerExtensions: DetectedPasswordManagerExtensionsStore? = nil
    ) {
        self.profile = profile
        self.primaryPassword = primaryPassword
        self.loginImporter = loginImporter
        self.bookmarkImporter = bookmarkImporter
        self.faviconManager = faviconManager
        self.faviconRasterizer = faviconRasterizer
        self.historyReader = historyReader
        self.historyImporter = historyImporter
        self.pixelFiring = pixelFiring
        self.detectedPasswordManagerExtensions = detectedPasswordManagerExtensions
    }

    convenience init(profile: DataImport.BrowserProfile,
                     primaryPassword: String?,
                     loginImporter: LoginImporter,
                     bookmarkImporter: BookmarkImporter,
                     detectedPasswordManagerExtensions: DetectedPasswordManagerExtensionsStore?) {
        self.init(profile: profile,
                  primaryPassword: primaryPassword,
                  loginImporter: loginImporter,
                  bookmarkImporter: bookmarkImporter,
                  faviconManager: NSApp.delegateTyped.faviconManager,
                  faviconRasterizer: NSApp.delegateTyped.faviconRasterizer,
                  historyReader: FirefoxHistoryVisitsReader(firefoxDataDirectoryURL: profile.profileURL),
                  historyImporter: HistoryImporter(historyCoordinator: NSApp.delegateTyped.historyCoordinator),
                  detectedPasswordManagerExtensions: detectedPasswordManagerExtensions)
    }

    var importableTypes: [DataImport.DataType] {
        return [.passwords, .bookmarks, .history]
    }

    func importData(types: Set<DataImport.DataType>) -> DataImportTask {
        // Recorded before the task starts, so the promo queue resolves while the import runs.
        recordPasswordManagerExtensions()

        return .detachedWithProgress { updateProgress in
            do {
                let result = try await self.importDataSync(types: types, updateProgress: updateProgress)
                return result
            } catch is CancellationError {
            } catch {
                assertionFailure("Only CancellationError should be thrown here")
            }
            return [:]
        }
    }

    private func importDataSync(types: Set<DataImport.DataType>, updateProgress: @escaping DataImportProgressCallback) async throws -> DataImportSummary {
        var summary = DataImportSummary()

        let dataTypeFraction = 1.0 / Double(types.count)

        if types.contains(.passwords) {
            try updateProgress(.importingPasswords(numberOfPasswords: nil, fraction: 0.0))

            let loginReader = FirefoxLoginReader(firefoxProfileURL: profile.profileURL, primaryPassword: self.primaryPassword)
            let loginResult = loginReader.readLogins(dataFormat: nil)

            try updateProgress(.importingPasswords(numberOfPasswords: try? loginResult.get().count, fraction: dataTypeFraction * 0.5))

            let loginsSummary = try loginResult.flatMap { logins in
                do {
                    return try .success(loginImporter.importLogins(logins, reporter: SecureVaultReporter.shared) { count in
                        try updateProgress(.importingPasswords(numberOfPasswords: count,
                                                               fraction: dataTypeFraction * (0.5 + 0.5 * Double(count) / Double(logins.count))))
                    })
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    return .failure(LoginImporterError(error: error))
                }
            }

            summary[.passwords] = loginsSummary

            try updateProgress(.importingPasswords(numberOfPasswords: try? loginResult.get().count, fraction: dataTypeFraction * 1.0))
        }

        // don‘t proceed with bookmarks and history import on invalid Primary Password
        let requiresPrimaryPassword = (summary[.passwords]?.error as? FirefoxLoginReader.ImportError)?.type == .requiresPrimaryPassword

        let passwordsFraction: Double = types.contains(.passwords) ? dataTypeFraction : 0.0
        if types.contains(.bookmarks), !requiresPrimaryPassword {
            summary[.bookmarks] = try await importBookmarks(
                progressOffset: passwordsFraction,
                dataTypeFraction: dataTypeFraction,
                updateProgress: updateProgress
            )
        }

        if types.contains(.history), !requiresPrimaryPassword {
            let historyFraction = dataTypeFraction * Double(types.intersection([.passwords, .bookmarks]).count)
            try updateProgress(.importingHistory(numberOfVisits: nil, fraction: historyFraction))

            let historySummary = try await importHistory()
            summary[.history] = historySummary

            try updateProgress(.importingHistory(numberOfVisits: try? historySummary.get().successful,
                                                 fraction: historyFraction + dataTypeFraction))
        }

        try updateProgress(.done)

        return summary
    }

    private func recordPasswordManagerExtensions() {
        let extensionsReader = FirefoxExtensionsReader(firefoxProfileURL: profile.profileURL)
        detectedPasswordManagerExtensions?.record(extensionsReader.readInstalledPasswordManagers(), in: source)
    }

    private func importBookmarks(
        progressOffset: Double,
        dataTypeFraction: Double,
        updateProgress: DataImportProgressCallback
    ) async throws -> DataImportResult<DataImport.DataTypeSummary> {
        try updateProgress(.importingBookmarks(numberOfBookmarks: nil, fraction: progressOffset + 0.0))

        let bookmarkReader = FirefoxBookmarksReader(firefoxDataDirectoryURL: profile.profileURL)
        let bookmarkResult = bookmarkReader.readBookmarks()

        guard case .success(var importedBookmarks) = bookmarkResult else {
            return .failure(bookmarkResult.error!)
        }

        let newTabFavorites = fetchNewTabFavorites()
        FavoritesImportProcessor.mergeBookmarksAndFavorites(bookmarks: &importedBookmarks, favorites: newTabFavorites)

        try updateProgress(.importingBookmarks(numberOfBookmarks: importedBookmarks.numberOfBookmarks,
                                               fraction: progressOffset + dataTypeFraction * 0.5))

        let bookmarksSummary = bookmarkImporter.importBookmarks(importedBookmarks, source: .thirdPartyBrowser(source), markRootBookmarksAsFavoritesByDefault: false, maxFavoritesCount: nil)

        await importFavicons()

        try updateProgress(.importingBookmarks(numberOfBookmarks: importedBookmarks.numberOfBookmarks,
                                               fraction: progressOffset + dataTypeFraction * 1.0))

        return .success(.init(bookmarksSummary))
    }

    private func importHistory() async throws -> DataImportResult<DataImport.DataTypeSummary> {
        let parseResult: HistoryImport.ParseResult
        switch historyReader.readVisits(since: .monthAgo) {
        case .success(let result):
            parseResult = result
        case .failure(let error):
            fireHistorySourceFileMissingPixelIfNeeded()
            return .failure(error)
        }
        // reading a large database can take a while: don't add visits to history after the import was cancelled
        try Task.checkCancellation()

        do {
            let importSummary = try await historyImporter.importVisits(parseResult)
            return .success(.init(successful: importSummary.imported, duplicate: importSummary.alreadyInHistory, failed: 0))
        } catch {
            return .failure(FirefoxHistoryVisitsReader.ImportError(type: .importVisits, underlyingError: error))
        }
    }

    /// The profile folder could be read, but it has no places database where the importer looks for it.
    private func fireHistorySourceFileMissingPixelIfNeeded() {
        guard profile.validateProfileData() != nil, !profile.hasValidProfileData(for: .history) else { return }

        let pixel = DataImportHistoryPixel.sourceFileMissing(
            source: source.pixelSourceParameterName,
            sourceVersion: profile.installedAppsMajorVersionDescription()
        )
        pixelFiring?.fire(pixel, frequency: .dailyAndCount)
    }

    private func importFavicons() async {
        let faviconsReader = FirefoxFaviconsReader(firefoxDataDirectoryURL: profile.profileURL)
        let faviconsResult = faviconsReader.readFavicons()
        let sourceVersion = profile.installedAppsMajorVersionDescription()

        switch faviconsResult {
        case .success(let faviconsByURL):
            let faviconsByDocument = await faviconRasterizer.favicons(fromImported: faviconsByURL)
            await faviconManager.handleFaviconsByDocumentUrl(faviconsByDocument)
            PixelKit.fire(GeneralPixel.dataImportSucceeded(action: .favicons, source: source.pixelSourceParameterName, sourceVersion: sourceVersion), frequency: .dailyAndStandard)

        case .failure(let error):
            PixelKit.fire(GeneralPixel.dataImportFailed(source: source.pixelSourceParameterName, sourceVersion: sourceVersion, error: error), frequency: .dailyAndStandard)
        }
    }

    /// requires primary password?
    func validateAccess(for selectedDataTypes: Set<DataImport.DataType>) -> [DataImport.DataType: any DataImportError]? {
        guard selectedDataTypes.contains(.passwords) else { return nil }

        let loginReader = FirefoxLoginReader(firefoxProfileURL: profile.profileURL, primaryPassword: primaryPassword)
        do {
            _=try loginReader.getEncryptionKey()
            return nil

        } catch let error as FirefoxLoginReader.ImportError where error.type == .requiresPrimaryPassword {
            return [.passwords: error]
        } catch {
            return nil
        }
    }

    private func fetchNewTabFavorites() -> [ImportedBookmarks.BookmarkOrFolder] {
        let sourceVersion = profile.installedAppsMajorVersionDescription()

        do {
            let preferences = try FirefoxPreferences(profileURL: profile.profileURL)
            guard preferences.newTabFavoritesEnabled else {
                PixelKit.fire(GeneralPixel.favoritesImportSucceeded(source: source.pixelSourceParameterName, sourceVersion: sourceVersion, favoritesBucket: .none), frequency: .dailyAndStandard)
                return []
            }

            let (pinnedSites, favoritesCount) = fetchPinnedSitesAndFavoritesCount(from: preferences)
            let pinnedRootDomains = Set(pinnedSites.compactMap { $0?.url?.root })

            // Get frecent sites from Firefox history and convert them into bookmarks.
            let historyReader = FirefoxHistoryReader(firefoxDataDirectoryURL: profile.profileURL, tld: Application.appDelegate.tld)
            let frecentSites = try historyReader.readFrecentSites().get()
                .compactMap { site -> (URL, ImportedBookmarks.BookmarkOrFolder)? in
                    // Filter out URLs that are blocked or the root domain is pinned.
                    guard !preferences.isURLBlockedOnNewTab(site.url),
                          let url = URL(string: site.url),
                          let rootDomain = url.root,
                          !pinnedRootDomains.contains(rootDomain) else { return nil }
                    let bookmark = ImportedBookmarks.BookmarkOrFolder(name: site.title ?? site.url, type: .bookmark, urlString: site.url, children: nil, isDDGFavorite: true)
                    return (rootDomain, bookmark)
                }
                .uniqued(on: \.0) // De-duplicate sites by their root domain
                .prefix(favoritesCount)
                .map(\.1)

            guard !pinnedSites.isEmpty else {
                return frecentSites
            }

            // Combine pinned sites and frecent sites to create favorites.
            // The pinned sites array contains nil values as placeholders for frecent sites that are not pinned.
            var favorites: [ImportedBookmarks.BookmarkOrFolder] = []
            var frecentIterator = frecentSites.makeIterator()

            for idx in 0..<favoritesCount {
                if idx < pinnedSites.count, var pinnedSite = pinnedSites[idx] {
                    pinnedSite.favoritesIndex = idx
                    favorites.append(pinnedSite)
                } else if let frecentSite = frecentIterator.next() {
                    var updatedFrecentSite = frecentSite
                    updatedFrecentSite.favoritesIndex = idx
                    favorites.append(updatedFrecentSite)
                }
            }

            PixelKit.fire(GeneralPixel.favoritesImportSucceeded(source: source.pixelSourceParameterName, sourceVersion: sourceVersion, favoritesBucket: .init(count: favorites.count)), frequency: .dailyAndStandard)

            return favorites
        } catch {
            PixelKit.fire(GeneralPixel.favoritesImportFailed(source: source.pixelSourceParameterName, sourceVersion: sourceVersion, error: error), frequency: .dailyAndStandard)
            return []
        }
    }

    /// Fetches pinned sites from Firefox preferences and returns them as bookmarks along with the total favorites count.
    /// If sponsored sites are enabled, and there are pinned sites that could fill those slots, those pinned sites are included.
    /// - Parameter preferences: The Firefox preferences to read pinned sites from.
    /// - Returns: A tuple containing an array of bookmarks (including nil for unpinned slots) and the count of sponsored slots filled by pinned sites.
    private func fetchPinnedSitesAndFavoritesCount(from preferences: FirefoxPreferences) -> (all: [ImportedBookmarks.BookmarkOrFolder?], favoritesCount: Int) {
        let favoritesCount = preferences.newTabFavoritesCount

        func convertPinnedSiteToBookmark(site: FirefoxPreferences.PinnedSite?) -> ImportedBookmarks.BookmarkOrFolder? {
            guard let site else { return nil }
            return ImportedBookmarks.BookmarkOrFolder(name: site.label ?? site.url, type: .bookmark, urlString: site.url, children: nil, isDDGFavorite: true)
        }

        let primaryPinned = preferences.newTabPinnedSites
            .prefix(favoritesCount)
            .map { site -> ImportedBookmarks.BookmarkOrFolder? in
                convertPinnedSiteToBookmark(site: site)
            }

        guard preferences.newTabSponsoredSitesCount > 0 else {
            return (all: primaryPinned, favoritesCount: favoritesCount)
        }

        // Add pinned sites, if any, to fill the sponsored slots. This optimistically includes manually added shortcuts in cases where the sponsored sites may have been dismissed.
        let sponsoredSlots = preferences.newTabPinnedSites
            .suffix(from: primaryPinned.count)
            .prefix(preferences.newTabSponsoredSitesCount)
            .compactMap { site -> ImportedBookmarks.BookmarkOrFolder? in
                convertPinnedSiteToBookmark(site: site)
            }

        let allPinned = primaryPinned + sponsoredSlots
        return (all: allPinned, favoritesCount: favoritesCount + sponsoredSlots.count)
    }

}
