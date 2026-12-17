//
//  WebsiteDataStoreTests.swift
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

import Common
import FeatureFlags_macOS
import FoundationExtensions
import PrivacyConfig
import SharedTestUtilities
import WebKit
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class WebCacheManagerTests: XCTestCase {
    /// The webView is necessary to manage the shared state of WKWebsiteDataRecord
    var webView: WKWebView?

    override func setUp() {
        super.setUp()
        webView = WKWebView()
    }

    override func tearDown() {
        webView = nil
        super.tearDown()
    }

    func testWhenCookiesHaveSubDomainsOnSubDomainsAndWildcardsThenAllCookiesRetained() {
        let logins = MockPreservedLogins(domains: [
            "twitter.com"
        ])

        let cookieStore = MockHTTPCookieStore(cookies: [
            .make(domain: "twitter.com"),
            .make(domain: ".twitter.com"),
            .make(domain: "mobile.twitter.com"),
            .make(domain: "fake.mobile.twitter.com"),
            .make(domain: ".fake.mobile.twitter.com")
        ])

        let dataStore = MockDataStore()
        dataStore.cookieStore = cookieStore
        dataStore.records = [
            MockDataRecord(recordName: "twitter.com"),
            MockDataRecord(recordName: "mobile.twitter.com"),
            MockDataRecord(recordName: "fake.mobile.twitter.com")
        ]

        let expect = expectation(description: #function)
        let webCacheManager = WebCacheManager(fireproofDomains: logins, websiteDataStore: dataStore)
        Task {
            await webCacheManager.clear()
            expect.fulfill()
        }
        wait(for: [expect], timeout: 15.0)

        XCTAssertEqual(cookieStore.cookies.count, 5)
        XCTAssertEqual(cookieStore.cookies[0].domain, "twitter.com")
        XCTAssertEqual(cookieStore.cookies[1].domain, ".twitter.com")
        XCTAssertEqual(cookieStore.cookies[2].domain, "mobile.twitter.com")
        XCTAssertEqual(cookieStore.cookies[3].domain, "fake.mobile.twitter.com")
        XCTAssertEqual(cookieStore.cookies[4].domain, ".fake.mobile.twitter.com")
    }

    func testWhenClearedThenCookiesWithParentDomainsAreRetained() {

        let logins = MockPreservedLogins(domains: [
            "example.com"
        ])

        let cookieStore = MockHTTPCookieStore(cookies: [
            .make(domain: ".example.com"),
            .make(domain: "facebook.com")
        ])

        let dataStore = MockDataStore()
        dataStore.cookieStore = cookieStore
        dataStore.records = [
            MockDataRecord(recordName: "example.com"),
            MockDataRecord(recordName: "facebook.com")
        ]

        let expect = expectation(description: #function)
        let webCacheManager = WebCacheManager(fireproofDomains: logins, websiteDataStore: dataStore)
        Task {
            await webCacheManager.clear()
            expect.fulfill()
        }
        wait(for: [expect], timeout: 30.0)

        XCTAssertEqual(cookieStore.cookies.count, 1)
        XCTAssertEqual(cookieStore.cookies[0].domain, ".example.com")

    }

    @MainActor func testWhenClearedThenDDGCookiesAndStorageAreRetained() async {
        let logins = MockPreservedLogins(domains: [
            "example.com"
        ])

        let cookieStore = MockHTTPCookieStore(cookies: [
            .make(domain: "duckduckgo.com")
        ])

        let dataStore = MockDataStore()
        dataStore.cookieStore = cookieStore
        dataStore.records = [
            MockDataRecord(recordName: "duckduckgo.com")
        ]

        let webCacheManager = WebCacheManager(fireproofDomains: logins, websiteDataStore: dataStore)

        // Await the clear function directly
        await webCacheManager.clear()

        // Assertions after the async operation
        XCTAssertEqual(cookieStore.cookies.count, 1)
        XCTAssertEqual(cookieStore.cookies[0].domain, "duckduckgo.com")

        XCTAssertEqual(dataStore.records.count, 1)
        XCTAssertEqual(dataStore.records.first?.displayName, "duckduckgo.com")
    }

    @MainActor func testWhenClearedThenDuckAiCookiesAndStorageAreRetained() async {
        let logins = MockPreservedLogins(domains: [
            "example.com"
        ])

        let cookieStore = MockHTTPCookieStore(cookies: [
            .make(domain: "duck.ai")
        ])

        let dataStore = MockDataStore()
        dataStore.cookieStore = cookieStore
        dataStore.records = [
            MockDataRecord(recordName: "duck.ai")
        ]

        let webCacheManager = WebCacheManager(fireproofDomains: logins, websiteDataStore: dataStore)

        // Await the clear function directly
        await webCacheManager.clear()

        // Assertions after the async operation
        XCTAssertEqual(cookieStore.cookies.count, 1)
        XCTAssertEqual(cookieStore.cookies[0].domain, "duck.ai")

        XCTAssertEqual(dataStore.records.count, 1)
        XCTAssertEqual(dataStore.records.first?.displayName, "duck.ai")
    }

    func testWhenClearedThenCookiesForLoginsAreRetained() {
        let logins = MockPreservedLogins(domains: [
            "example.com"
        ])

        let cookieStore = MockHTTPCookieStore(cookies: [
            .make(domain: "www.example.com"),
            .make(domain: "facebook.com")
        ])

        let dataStore = MockDataStore()
        dataStore.cookieStore = cookieStore
        dataStore.records = [
            MockDataRecord(recordName: "www.example.com"),
            MockDataRecord(recordName: "facebook.com")
        ]

        let expect = expectation(description: #function)
        let webCacheManager = WebCacheManager(fireproofDomains: logins, websiteDataStore: dataStore)
        Task {
            await webCacheManager.clear()
            expect.fulfill()
        }
        wait(for: [expect], timeout: 30.0)

        XCTAssertEqual(cookieStore.cookies.count, 1)
        XCTAssertEqual(cookieStore.cookies[0].domain, "www.example.com")
    }

    func testWhenClearIsCalledThenCompletionIsCalled() {
        let dataStore = MockDataStore()
        let logins = MockPreservedLogins(domains: [])

        let expect = expectation(description: #function)
        let webCacheManager = WebCacheManager(fireproofDomains: logins, websiteDataStore: dataStore)
        Task {
            await webCacheManager.clear()
            expect.fulfill()
        }
        wait(for: [expect], timeout: 5.0)

        XCTAssertEqual(dataStore.removeDataCalledCount, 2)
    }

    @MainActor
    func testWhenOfflineGamesFlagIsOnThenClearErasesGamesData() async {
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.offlineGames.rawValue: true])
        var eraseCount = 0
        let webCacheManager = WebCacheManager(fireproofDomains: MockPreservedLogins(domains: []),
                                              websiteDataStore: MockDataStore(),
                                              isOfflineGamesEnabled: { featureFlagger.isFeatureOn(.offlineGames) },
                                              eraseOfflineGamesData: { eraseCount += 1 })

        await webCacheManager.clear()

        XCTAssertEqual(eraseCount, 1)
    }

    @MainActor
    func testWhenOfflineGamesFlagIsOffThenClearDoesNotTouchGamesData() async {
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.offlineGames.rawValue: false])
        var eraseCount = 0
        let webCacheManager = WebCacheManager(fireproofDomains: MockPreservedLogins(domains: []),
                                              websiteDataStore: MockDataStore(),
                                              isOfflineGamesEnabled: { featureFlagger.isFeatureOn(.offlineGames) },
                                              eraseOfflineGamesData: { eraseCount += 1 })

        await webCacheManager.clear()

        XCTAssertEqual(eraseCount, 0)
    }

    @MainActor
    func testWhenOfflineGamesFlagTurnsOffBetweenClearsThenOnlyTheFirstClearErasesGamesData() async {
        let featureFlagger = MockFeatureFlagger(featuresStub: [FeatureFlag.offlineGames.rawValue: true])
        var eraseCount = 0
        let webCacheManager = WebCacheManager(fireproofDomains: MockPreservedLogins(domains: []),
                                              websiteDataStore: MockDataStore(),
                                              isOfflineGamesEnabled: { featureFlagger.isFeatureOn(.offlineGames) },
                                              eraseOfflineGamesData: { eraseCount += 1 })

        await webCacheManager.clear()
        featureFlagger.featuresStub[FeatureFlag.offlineGames.rawValue] = false
        await webCacheManager.clear()

        XCTAssertEqual(eraseCount, 1)
    }

    @MainActor
    func testWhenClearedForBaseDomainsThenOtherSitesKeepTheirDataAndGamesData() async {
        let dataStore = MockDataStore()
        dataStore.cookieStore = MockHTTPCookieStore()
        dataStore.records = [siteDataRecord("burned.com"), cacheOnlyRecord("fireproof.com"), siteDataRecord("other.com"), cacheOnlyRecord("cached.com")]
        var eraseCount = 0
        let webCacheManager = WebCacheManager(fireproofDomains: MockPreservedLogins(domains: ["fireproof.com"]),
                                              websiteDataStore: dataStore,
                                              isOfflineGamesEnabled: { true },
                                              eraseOfflineGamesData: { eraseCount += 1 })

        await webCacheManager.clear(baseDomains: ["burned.com", "fireproof.com"])

        XCTAssertEqual(dataStore.records.map(\.displayName), ["other.com", "cached.com"])
        XCTAssertEqual(eraseCount, 0)
    }

    @MainActor
    func testWhenClearedThenCachedFilesAreGoneFromDiskWhenClearReturns() async throws {
        let fm = FileManager.default
        let cachesDir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier!)
        let cacheEntry = "Cache.\(UUID().uuidString)"
        try fm.createDirectory(at: cachesDir.appendingPathComponent(cacheEntry), withIntermediateDirectories: true)
        try Data("cached".utf8).write(to: cachesDir.appendingPathComponent(cacheEntry).appendingPathComponent("entry"))

        await WebCacheManager(fireproofDomains: MockPreservedLogins(domains: []), websiteDataStore: MockDataStore()).clear()

        XCTAssertFalse(fm.fileExists(atPath: cachesDir.appendingPathComponent(cacheEntry).path))
        XCTAssertEqual(try temporaryDirectories(containing: cacheEntry), [])
    }

    @MainActor
    func testWhenClearedThenDeviceHashSaltsAreGoneFromDiskWhenClearReturns() async throws {
        let fm = FileManager.default
        let saltsDir = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WebKit/\(Bundle.main.bundleIdentifier!)/WebsiteData/DeviceIdHashSalts/1")
        let salt = UUID().uuidString
        try fm.createDirectory(at: saltsDir, withIntermediateDirectories: true)
        try Data("salt".utf8).write(to: saltsDir.appendingPathComponent(salt))

        await WebCacheManager(fireproofDomains: MockPreservedLogins(domains: []), websiteDataStore: MockDataStore()).clear()

        XCTAssertFalse(fm.fileExists(atPath: saltsDir.appendingPathComponent(salt).path))
        XCTAssertTrue(fm.fileExists(atPath: saltsDir.path))
        XCTAssertEqual(try temporaryDirectories(containing: "1/\(salt)"), [])
    }

    @MainActor
    func testWhenACachedFileCannotBeDeletedThenTheOtherCachedFilesAreStillDeleted() async throws {
        let fm = FileManager.default
        let cachesDir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier!)
        let cacheEntry = "Cache.\(UUID().uuidString)"
        let entryDir = cachesDir.appendingPathComponent(cacheEntry)
        try fm.createDirectory(at: entryDir, withIntermediateDirectories: true)
        for name in ["a", "b", "locked", "x", "y"] {
            try Data("cached".utf8).write(to: entryDir.appendingPathComponent(name))
        }
        try fm.setAttributes([.immutable: true], ofItemAtPath: entryDir.appendingPathComponent("locked").path)

        await WebCacheManager(fireproofDomains: MockPreservedLogins(domains: []), websiteDataStore: MockDataStore()).clear()

        let leftovers = try temporaryDirectories(containing: cacheEntry)
        addTeardownBlock {
            for dir in leftovers + [cachesDir] {
                let locked = dir.appendingPathComponent(cacheEntry).appendingPathComponent("locked")
                try? fm.setAttributes([.immutable: false], ofItemAtPath: locked.path)
            }
            for dir in leftovers { try? fm.removeItem(at: dir) }
            try? fm.removeItem(at: entryDir)
        }
        XCTAssertEqual(leftovers.count, 1)
        let remaining = try leftovers.first.map { try fm.contentsOfDirectory(atPath: $0.appendingPathComponent(cacheEntry).path) }
        XCTAssertEqual(remaining, ["locked"])
    }

    private func siteDataRecord(_ domain: String) -> MockDataRecord {
        MockDataRecord(recordName: domain, types: WKWebsiteDataStore.allWebsiteDataTypesExceptCookies)
    }

    private func cacheOnlyRecord(_ domain: String) -> MockDataRecord {
        MockDataRecord(recordName: domain, types: WKWebsiteDataStore.safelyRemovableWebsiteDataTypes)
    }

    private func temporaryDirectories(containing relativePath: String) throws -> [URL] {
        let fm = FileManager.default
        return try fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)
            .filter { fm.fileExists(atPath: $0.appendingPathComponent(relativePath).path) }
    }

    // MARK: Mocks

    class MockDataStore: WebsiteDataStore {

        var cookieStore: HTTPCookieStore?
        var records = [WKWebsiteDataRecord]()
        var removeDataCalledCount = 0

        func dataRecords(ofTypes dataTypes: Set<String>) async -> [WKWebsiteDataRecord] {
            return records
        }

        func removeData(ofTypes dataTypes: Set<String>, modifiedSince date: Date) async {
            removeDataCalledCount += 1

            // In the real implementation, records will be selectively removed or edited based on their Fireproof status. For simplicity in this test,
            // only remove records if all data types are removed, so that we can tell whether records for given domains still exist in some form.
            if dataTypes == WKWebsiteDataStore.allWebsiteDataTypes() {
                self.records = records.filter {
                    dataTypes == $0.dataTypes
                }
            } else {
                self.records = records.filter { !$0.dataTypes.isSubset(of: dataTypes) }
            }
        }

        func removeData(ofTypes dataTypes: Set<String>, for recordsToRemove: [WKWebsiteDataRecord]) async {
            removeDataCalledCount += 1

            self.records = self.records.filter { record in
                !recordsToRemove.contains(where: { $0 == record && $0.dataTypes.isSubset(of: dataTypes) })
            }
        }

        func removeData(ofTypes dataTypes: Set<String>, modifiedSince date: Date, completionHandler: @escaping () -> Void) {
            removeDataCalledCount += 1

            completionHandler()
        }

    }

    class MockPreservedLogins: FireproofDomains {

        init(domains: [String]) {
            super.init(store: FireproofDomainsStoreMock(), tld: TLD())

            for domain in domains {
                super.add(domain: domain)
            }
        }

    }

    class MockDataRecord: WKWebsiteDataRecord {

        let recordName: String
        let recordTypes: Set<String>

        init(recordName: String, types: Set<String> = WKWebsiteDataStore.allWebsiteDataTypes()) {
            self.recordName = recordName
            self.recordTypes = types
        }

        override var displayName: String {
            recordName
        }

        override var dataTypes: Set<String> {
            recordTypes
        }

    }

    class MockHTTPCookieStore: HTTPCookieStore {

        var cookies: [HTTPCookie]

        init(cookies: [HTTPCookie] = []) {
            self.cookies = cookies
        }

        func allCookies() async -> [HTTPCookie] {
            return cookies
        }

        func setCookie(_ cookie: HTTPCookie) async {
            cookies.append(cookie)
        }

        func deleteCookie(_ cookie: HTTPCookie) async {
            cookies.removeAll { $0.domain == cookie.domain }
        }

    }

}
