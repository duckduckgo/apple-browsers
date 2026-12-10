//
//  FaviconsCacheType.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

public enum FaviconsCacheType: String {

    private static let faviconsFolderName = "Favicons"
    private static let fireproofCacheDirectoryName = "com.onevcat.Kingfisher.ImageCache.fireproof"

    case tabs
    case fireproof
    case sitePermissions

    public func cacheLocation(bookmarksGroupID: @autoclosure () -> String) -> URL? {
        let baseCacheURL: URL?
        switch self {
        case .fireproof:
            baseCacheURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: bookmarksGroupID())
        case .tabs, .sitePermissions:
            baseCacheURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        }
        return baseCacheURL?.appendingPathComponent(Self.faviconsFolderName)
    }

    public static func fireproofFileURL(forDomain domain: String, bookmarksGroupID: String) -> URL? {
        Self.fireproof.cacheLocation(bookmarksGroupID: bookmarksGroupID)?
            .appendingPathComponent(Self.fireproofCacheDirectoryName)
            .appendingPathComponent(FaviconHasher.createHash(ofDomain: domain))
    }
}
