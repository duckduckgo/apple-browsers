//
//  FaviconManagerMock.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

#if DEBUG
import AppKit
import Bookmarks
import Common
import FoundationExtensions
import Combine
import Foundation
import History
import UserScript
import WebKit

final class FaviconManagerMock: FaviconManagement {
    struct StoredFavicon: Equatable {
        let imageData: Data
        let faviconURL: URL?
        let documentURL: URL
    }

    @Published var isCacheLoaded = true
    var faviconsLoadedPublisher: Published<Bool>.Publisher { $isCacheLoaded }
    var faviconsStoredPublisher: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }

    // MARK: - Preview/Test Helpers
    /// Map of host -> image to be returned by getCachedFavicon(for:host:)
    var imagesByHost: [String: NSImage] = [:]

    /// Provide a prebuilt image for a host
    func setImage(_ image: NSImage, forHost host: String) {
        imagesByHost[host] = image
    }

    /// Map of host -> favicon URL returned by getCachedFaviconURL(for:), with or without an image in `imagesByHost`
    var faviconURLsByHost: [String: URL] = [:]

    private(set) var storedFavicons: [StoredFavicon] = []

    // MARK: - FaviconManagementDebugging test storage
    var debugMetadata: [FaviconMetadata] = []
    var debugImagesByIdentifier: [UUID: NSImage] = [:]
    private(set) var deletedIdentifiers: [Set<UUID>] = []
    private(set) var deleteAllFaviconsCallCount = 0

    // MARK: - FaviconManagement

    func handleFaviconLinks(_ faviconLinks: [FaviconUserScript.FaviconLink], documentUrl: URL, webView: WKWebView?) async -> Favicon? {
        nil
    }

    private(set) var handledFaviconsByDocumentUrl: [[URL: [Favicon]]] = []

    func handleFaviconsByDocumentUrl(_ faviconsByDocumentUrl: [URL: [Favicon]]) async {
        handledFaviconsByDocumentUrl.append(faviconsByDocumentUrl)
    }

    func getCachedFaviconURL(for documentUrl: URL, sizeCategory: Favicon.SizeCategory, fallBackToSmaller: Bool) -> URL? {
        documentUrl.host.flatMap { faviconURLsByHost[$0] }
    }

    func getCachedFavicon(for documentUrl: URL, sizeCategory: Favicon.SizeCategory, fallBackToSmaller: Bool) -> Favicon? {
        guard let host = documentUrl.host, let image = imagesByHost[host] else { return nil }
        return Favicon(identifier: UUID(), url: documentUrl, image: image, relation: .icon, documentUrl: documentUrl, dateCreated: Date())
    }

    func resolvedCachedFavicon(for documentUrl: URL, sizeCategory: Favicon.SizeCategory, fallBackToSmaller: Bool) async -> Favicon? {
        guard let host = documentUrl.host, let image = imagesByHost[host] else { return nil }
        return Favicon(identifier: UUID(), url: documentUrl, image: image, relation: .icon, documentUrl: documentUrl, dateCreated: Date())
    }

    func resolvedCachedFavicon(for host: String, sizeCategory: Favicon.SizeCategory) async -> Favicon? {
        guard let image = imagesByHost[host] else { return nil }
        let url = URL(string: "https://\(host)") ?? URL(string: "about:blank")!
        return Favicon(identifier: UUID(), url: url, image: image, relation: .icon, documentUrl: url, dateCreated: Date())
    }

    func getCachedFavicon(for host: String, sizeCategory: Favicon.SizeCategory, fallBackToSmaller: Bool) -> Favicon? {
        guard let image = imagesByHost[host] else { return nil }
        let url = URL(string: "https://\(host)") ?? URL(string: "about:blank")!
        return Favicon(identifier: UUID(), url: url, image: image, relation: .icon, documentUrl: url, dateCreated: Date())
    }

    func getCachedFavicon(forDomainOrAnySubdomain host: String, sizeCategory: Favicon.SizeCategory, fallBackToSmaller: Bool) -> Favicon? {
        // Try exact host or eTLD+1 stripping a leading subdomain
        if let exact = imagesByHost[host] {
            let url = URL(string: "https://\(host)") ?? URL(string: "about:blank")!
            return Favicon(identifier: UUID(), url: url, image: exact, relation: .icon, documentUrl: url, dateCreated: Date())
        }
        if let base = host.split(separator: ".").suffix(2).joined(separator: ".") as String?, let img = imagesByHost[base] {
            let url = URL(string: "https://\(base)") ?? URL(string: "about:blank")!
            return Favicon(identifier: UUID(), url: url, image: img, relation: .icon, documentUrl: url, dateCreated: Date())
        }
        return nil
    }

    func burn(except fireproofDomains: FireproofDomains, bookmarkManager: BookmarkManager, savedLogins: Set<String>) async -> Result<Void, Error> {
        return .success(())
    }

    func burnDomains(_ domains: Set<String>, exceptBookmarks bookmarkManager: any BookmarkManager, exceptSavedLogins: Set<String>, exceptExistingHistory history: BrowsingHistory, tld: TLD) async -> Result<Void, Error> {
        return .success(())
    }
}

extension FaviconManagerMock: Bookmarks.FaviconStoring {

    func hasFavicon(for domain: String) -> Bool {
        imagesByHost[domain] != nil
    }

    func storeFavicon(_ imageData: Data, with url: URL?, for documentURL: URL) async throws {
        storedFavicons.append(StoredFavicon(imageData: imageData, faviconURL: url, documentURL: documentURL))
    }
}

extension FaviconManagerMock: FaviconManagementDebugging {

    func allFaviconsMetadata() async -> [FaviconMetadata] {
        debugMetadata
    }

    func faviconImage(withIdentifier identifier: UUID) async -> NSImage? {
        debugImagesByIdentifier[identifier]
    }

    func deleteFavicons(withIdentifiers identifiers: Set<UUID>) async {
        deletedIdentifiers.append(identifiers)
        debugMetadata.removeAll { identifiers.contains($0.identifier) }
    }

    func deleteAllFavicons() async {
        deleteAllFaviconsCallCount += 1
        debugMetadata.removeAll()
    }
}
#endif
