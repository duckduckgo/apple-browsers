//
//  FaviconsHelperTests.swift
//  DuckDuckGo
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

import UIKit
import AppEnvironment
import FaviconCache
import XCTest
import Kingfisher
@testable import BrowserData
@testable import DuckDuckGo

class FaviconsHelperTests: XCTestCase {
    
    override func setUp() {
        super.setUp()

        let expectation = expectation(description: "FaviconHelperTests setup")
        expectation.expectedFulfillmentCount = 2

        Favicons.Constants.tabsCache.clearMemoryCache()
        Favicons.Constants.fireproofCache.clearMemoryCache()

        Favicons.Constants.tabsCache.clearDiskCache { expectation.fulfill() }
        Favicons.Constants.fireproofCache.clearDiskCache { expectation.fulfill() }

        waitForExpectations(timeout: 5, handler: nil)
    }
    
    func testLoadFaviconSync_WhenPlayerDomain_ReturnsDuckPlayer() {
        let result = FaviconsHelper.loadFaviconSync(forDomain: "player",
                                                   usingCache: .fireproof,
                                                   useFakeFavicon: true)
        
        XCTAssertNotNil(result.image)
        XCTAssertEqual(result.image?.accessibilityIdentifier, "DuckPlayerURLIcon")
        XCTAssertFalse(result.isFake)
    }
    
    func testLoadFaviconSync_WhenDuckDuckGo_ReturnsLogo() {
        let result = FaviconsHelper.loadFaviconSync(forDomain: "duckduckgo.com",
                                                   usingCache: .fireproof,
                                                   useFakeFavicon: true)

        XCTAssertNotNil(result.image)
        XCTAssertEqual(result.image?.accessibilityIdentifier, "duckduckgo-favicon-128x128")
        XCTAssertFalse(result.isFake)
    }
    
    func testLoadFaviconSync_WhenMissingFavicon_ReturnsFakeFavicon() {
        let result = FaviconsHelper.loadFaviconSync(forDomain: "missingfavicon.com",
                                                   usingCache: .fireproof,
                                                   useFakeFavicon: true)
        
        XCTAssertNotNil(result.image)
        XCTAssertTrue(result.isFake)
    }

    func testLoadFaviconSync_WhenDuckDuckGoSubdomain_ReturnsLogo() {
        for domain in ["start.duckduckgo.com", "www.duckduckgo.com", "other.duckduckgo.com"] {
            for cacheType in [FaviconsCacheType.tabs, .fireproof] {
                for useFakeFavicon in [true, false] {
                    let result = FaviconsHelper.loadFaviconSync(forDomain: domain,
                                                               usingCache: cacheType,
                                                               useFakeFavicon: useFakeFavicon)

                    XCTAssertNotNil(result.image, domain)
                    XCTAssertEqual(result.image?.accessibilityIdentifier, "duckduckgo-favicon-128x128", domain)
                    XCTAssertFalse(result.isFake, domain)
                }
            }
        }
    }

    func testLoadFaviconSync_WhenDuckDuckGoLookalikeDomain_DoesNotReturnLogo() {
        for domain in ["notduckduckgo.com", "duckduckgo.com.example.com"] {
            let result = FaviconsHelper.loadFaviconSync(forDomain: domain,
                                                       usingCache: .tabs,
                                                       useFakeFavicon: false)

            XCTAssertNil(result.image, domain)
            XCTAssertFalse(result.isFake, domain)
        }
    }
    
    func testLoadFaviconSync_WhenCachedFavicon_ReturnsFromCache() {
        // Setup
        let domain = "example.com"
        let cache = Favicons.Constants.caches[.fireproof]!
        let resource = Favicons().defaultResource(forDomain: domain)!
        let testImage = UIImage(named: "duckduckgo-favicon-128x128")!
        
        cache.store(testImage, forKey: resource.cacheKey)
        
        // Test
        let result = FaviconsHelper.loadFaviconSync(forDomain: domain,
                                                   usingCache: .fireproof,
                                                   useFakeFavicon: true)
        
        XCTAssertNotNil(result.image)
        XCTAssertFalse(result.isFake)
    }

    @MainActor
    func testLoadFaviconIntoImageView_WhenMemoryUpdatedDuringDiskRead_UsesNewerImage() throws {
        let domain = "example.com"
        let cache = Favicons.Constants.caches[.fireproof]!
        let resource = Favicons().defaultResource(forDomain: domain)!
        let oldImage = UIImage(named: "duckduckgo-favicon-128x128")!
        let newImage = UIImage(named: "DuckPlayerURLIcon")!

        let stored = expectation(description: "Stored on disk")
        cache.storeToDisk(oldImage.pngData()!, forKey: resource.cacheKey) { _ in stored.fulfill() }
        wait(for: [stored], timeout: 5)
        // Kingfisher uses the modification date as the cache expiry.
        let url = cache.diskStorage.cacheFileURL(forKey: resource.cacheKey)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: url.path)
        cache.clearMemoryCache()

        let loaded = expectation(description: "Loaded")
        let imageView = UIImageView()
        imageView.loadFavicon(forDomain: domain, usingCache: .fireproof, useFakeFavicon: false) { _, _ in
            loaded.fulfill()
        }
        cache.store(newImage, forKey: resource.cacheKey, toDisk: false)
        wait(for: [loaded], timeout: 5)

        XCTAssertIdentical(cache.retrieveImageInMemoryCache(forKey: resource.cacheKey), newImage)
        XCTAssertIdentical(imageView.image, newImage)
    }

    @MainActor
    func testLoadFaviconIntoImageView_WhenSameDomainReloadsOverlap_KeepsCurrentImage() {
        let domain = "example.com"
        let cache = Favicons.Constants.caches[.fireproof]!
        let resource = Favicons().defaultResource(forDomain: domain)!
        let image = UIImage(named: "duckduckgo-favicon-128x128")!
        cache.store(image, forKey: resource.cacheKey, toDisk: false)

        let imageView = UIImageView()
        imageView.loadFavicon(forDomain: domain, usingCache: .fireproof, useFakeFavicon: false)
        cache.clearMemoryCache()

        imageView.loadFavicon(forDomain: domain, usingCache: .fireproof, useFakeFavicon: false)
        let loaded = expectation(description: "Loaded")
        imageView.loadFavicon(forDomain: domain, usingCache: .fireproof, useFakeFavicon: false) { _, _ in
            loaded.fulfill()
        }

        XCTAssertTrue(imageView.image === image)
        wait(for: [loaded], timeout: 5)
    }

    func testLoadFaviconIntoImageView_WhenImageSetDuringDiskRead_KeepsThatImage() {
        let cache = Favicons.Constants.caches[.fireproof]!
        let testImageData = UIImage(named: "duckduckgo-favicon-128x128")!.pngData()!

        let stored = expectation(description: "Stored on disk")
        stored.expectedFulfillmentCount = 2
        for domain in ["example.com", "example.org"] {
            let resource = Favicons().defaultResource(forDomain: domain)!
            cache.storeToDisk(testImageData, forKey: resource.cacheKey) { _ in stored.fulfill() }
        }
        wait(for: [stored], timeout: 5)
        cache.clearMemoryCache()

        let staleImageView = UIImageView()
        staleImageView.loadFavicon(forDomain: "example.com", usingCache: .fireproof)
        let sentinel = UIImage()
        staleImageView.image = sentinel

        // Disk reads are serial, so this load completes after the first one has delivered its result.
        let loaded = expectation(description: "Loaded")
        let imageView = UIImageView()
        imageView.loadFavicon(forDomain: "example.org", usingCache: .fireproof) { _, isFake in
            XCTAssertFalse(isFake)
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 5)

        XCTAssertNotNil(imageView.image)
        XCTAssertTrue(staleImageView.image === sentinel)
    }
}
