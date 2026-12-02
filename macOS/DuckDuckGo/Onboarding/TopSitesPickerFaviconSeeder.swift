//
//  TopSitesPickerFaviconSeeder.swift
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

import Bookmarks
import ContentScopeScripts
import Foundation

protocol TopSitesPickerFaviconSeederProtocol {
    /// Stores the icon the picker showed as the favicon of each site the New Tab Page has no icon for,
    /// so a new favorite shows its logo before the user visits the site.
    @MainActor
    func seedFavicons(for sites: [OnboardingUserScript.FavoriteSite]) async
}

/// Reads the icons content-scope-scripts bundles with the onboarding page, named `<site id>.png`.
final class TopSitesPickerFaviconSeeder: TopSitesPickerFaviconSeederProtocol {
    private let faviconManager: FaviconManagement & Bookmarks.FaviconStoring
    private let iconsDirectory: URL?

    init(
        faviconManager: FaviconManagement & Bookmarks.FaviconStoring,
        iconsDirectory: URL? = ContentScopeScripts.Bundle.url(forResource: "top-sites", withExtension: nil, subdirectory: "pages/onboarding/assets/img/v4")
    ) {
        self.faviconManager = faviconManager
        self.iconsDirectory = iconsDirectory
    }

    @MainActor
    func seedFavicons(for sites: [OnboardingUserScript.FavoriteSite]) async {
        for site in sites {
            guard await !hasNewTabPageIcon(for: site.url),
                  let iconFileURL = bundledIconFileURL(for: site.id),
                  let iconData = try? Data(contentsOf: iconFileURL) else {
                continue
            }
            try? await faviconManager.storeFavicon(iconData, with: pageIconURL(for: site.id), for: documentURL(for: site.url))
        }
    }

    /// The same lookup the New Tab Page does for the favorite. A site can have a favicon reference
    /// whose image is gone, and then the tile shows no icon.
    @MainActor
    private func hasNewTabPageIcon(for url: URL) async -> Bool {
        await faviconManager.resolvedCachedFavicon(for: url, sizeCategory: .medium, fallBackToSmaller: true)?.image != nil
    }

    /// A site the cache knows nothing about gets the icon for its home page. A site with a broken reference gets it
    /// for the favorite's own URL, which the New Tab Page looks up before the site's reference.
    @MainActor
    private func documentURL(for url: URL) -> URL {
        guard faviconManager.getCachedFaviconURL(for: url, sizeCategory: .medium, fallBackToSmaller: true) == nil else {
            return url
        }
        return homePageURL(for: url)
    }

    /// A visit loads the home page as `https://host/`, so storing the icon for that URL lets the fetched favicon replace it.
    private func homePageURL(for url: URL) -> URL {
        guard url.path.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.path = "/"
        return components.url ?? url
    }

    /// The page can send any id, so only a plain name maps to a file in the icons folder.
    private func bundledIconFileURL(for siteID: String) -> URL? {
        guard let iconsDirectory, isPlainName(siteID) else { return nil }
        return iconsDirectory.appendingPathComponent(siteID).appendingPathExtension("png")
    }

    /// The URL the onboarding page loads the icon from, recorded as the favicon's source.
    private func pageIconURL(for siteID: String) -> URL {
        URL.onboarding.appendingPathComponent("assets/img/v4/top-sites/\(siteID).png")
    }

    private func isPlainName(_ siteID: String) -> Bool {
        !siteID.isEmpty && siteID.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}
