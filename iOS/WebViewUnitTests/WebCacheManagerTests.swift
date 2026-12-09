//
//  WebCacheManagerTests.swift
//  UnitTests
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import XCTest
@testable import Core
@testable import DuckDuckGo
import WebKit
@_spi(Testing) import Persistence
import BrowserServicesKitTestsUtils
import WKAbstractions
import FeatureFlags_iOS
@testable import OfflineGames

@MainActor
class WebCacheManagerTests: XCTestCase {

    let keyValueStore = MockKeyValueStore()

    lazy var cookieStorage = MigratableCookieStorage(store: keyValueStore)
    lazy var fireproofing = MockFireproofing()
    lazy var dataStoreIDManager = DataStoreIDManager(store: keyValueStore)
    let dataStoreCleaner = MockDataStoreCleaner()
    let observationsCleaner = MockObservationsCleaner()
    let offlineGamesSavedData = OfflineGamesSavedData(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: [])
    let memoryCacheCleaner = MockMemoryCacheCleaner()
    let fireModeMemoryCacheCleaner = MockMemoryCacheCleaner()

    func test_whenClearingData_ThenCookiesAreRemoved() async {
        let cookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "Test1", value: "Value", domain: "example.com"),
            .make(name: "Test2", value: "Value", domain: ".example.com"),
            .make(name: "Test3", value: "Value", domain: "facebook.com")
        ])
        let dataStore = MockWebsiteDataStore(httpCookieStore: cookieStore)

        let webCacheManager = makeWebCacheManager()
        _ = await webCacheManager.clear(dataStore: dataStore)

        XCTAssertEqual(3, cookieStore.cookiesThatWereDeleted.count)
        XCTAssertEqual("Test1", cookieStore.cookiesThatWereDeleted[0].name)
        XCTAssertEqual("Test2", cookieStore.cookiesThatWereDeleted[1].name)
        XCTAssertEqual("Test3", cookieStore.cookiesThatWereDeleted[2].name)
    }

    func test_WhenClearingDefaultPersistence_ThenLeaveFireproofedCookies() async {
        fireproofing = MockFireproofing(domains: ["example.com"])
        fireproofing.isAllowedCookieDomainHandler = { domain in
            domain == "example.com" || domain == ".example.com"
        }
        fireproofing.isAllowedFireproofDomainHandler = { $0 == "example.com" }
        let cookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "Test1", value: "Value", domain: "example.com"),
            .make(name: "Test2", value: "Value", domain: ".example.com"),
            .make(name: "Test3", value: "Value", domain: "facebook.com")
        ])
        let dataStore = MockWebsiteDataStore(httpCookieStore: cookieStore)

        let webCacheManager = makeWebCacheManager()
        _ = await webCacheManager.clear(dataStore: dataStore)

        XCTAssertEqual(1, cookieStore.cookiesThatWereDeleted.count)
        XCTAssertEqual("Test3", cookieStore.cookiesThatWereDeleted[0].name)
    }

    func test_WhenClearingData_ThenObservationsDatabaseIsCleared() async {
        XCTAssertEqual(0, observationsCleaner.removeObservationsDataCallCount)
        _ = await makeWebCacheManager().clear(dataStore: MockWebsiteDataStore())
        XCTAssertEqual(1, observationsCleaner.removeObservationsDataCallCount)
    }

     func test_WhenClearingDataAfterUsingContainer_ThenCookiesAreMigratedAndOldContainersAreRemoved() async {
         // Mock having a single container so we can validate cleaning it gets called
         dataStoreCleaner.countContainersReturnValue = 1

         // Mock a data store id to force migration to happen
         keyValueStore.store = [DataStoreIDManager.Constants.currentWebContainerID.rawValue: UUID().uuidString]
         dataStoreIDManager = DataStoreIDManager(store: keyValueStore)

         fireproofing = MockFireproofing(domains: ["example.com"])
         fireproofing.isAllowedCookieDomainHandler = { domain in
             domain == "example.com" || domain == ".example.com"
         }
         fireproofing.isAllowedFireproofDomainHandler = { $0 == "example.com" }

         MigratableCookieStorage.addCookies([
             .make(name: "Test1", value: "Value", domain: "example.com"),
             .make(name: "Test2", value: "Value", domain: ".example.com"),
             .make(name: "Test3", value: "Value", domain: "facebook.com"),
         ], keyValueStore)

         let mockCookieStore = MockHTTPCookieStore()
         let dataStore = MockWebsiteDataStore(httpCookieStore: mockCookieStore)

         let webCacheManager = makeWebCacheManager()
         _ = await webCacheManager.clear(dataStore: dataStore)

         // All three actually get set as part of the migration
         XCTAssertEqual(3, mockCookieStore.cookiesThatWereSet.count)

         // But then we remove the ones that are not fireproofed (that is tested explicit in the test above)
         XCTAssertEqual(1, dataStore.removedDataOfTypesModifiedSince.count)
         XCTAssertEqual(1, dataStore.removedDataOfTypesForRecords.count)

         // And then check the containers are claned up
         XCTAssertEqual(1, dataStoreCleaner.removeAllContainersAfterDelayCalls.count)
         XCTAssertEqual(1, dataStoreCleaner.removeAllContainersAfterDelayCalls[0])
    }

    func test_WhenClearingData_ThenOldContainersAreRemoved() async {
        // Mock existence of 5 containers so we can validate that cleaning it is called even without migrations
        dataStoreCleaner.countContainersReturnValue = 5
        _ = await makeWebCacheManager().clear(dataStore: MockWebsiteDataStore())
        XCTAssertEqual(1, dataStoreCleaner.removeAllContainersAfterDelayCalls.count)
        XCTAssertEqual(5, dataStoreCleaner.removeAllContainersAfterDelayCalls[0])
    }

    func test_WhenCookiesAreFromPreviousAppWithContainers_ThenTheyAreConsumed() async {
        MigratableCookieStorage.addCookies([
        .make(name: "Test1", value: "Value", domain: "example.com"),
        .make(name: "Test2", value: "Value", domain: ".example.com"),
        .make(name: "Test3", value: "Value", domain: "facebook.com"),
        ], keyValueStore)

        keyValueStore.set(false, forKey: MigratableCookieStorage.Keys.consumed)

        cookieStorage = MigratableCookieStorage(store: keyValueStore)

        // let dataStore = await WKWebsiteDataStore.default()
        let httpCookieStore = MockHTTPCookieStore()
        await makeWebCacheManager().consumeCookies(into: httpCookieStore)

        XCTAssertTrue(self.cookieStorage.isConsumed)
        XCTAssertTrue(self.cookieStorage.cookies.isEmpty)

        XCTAssertEqual(3, httpCookieStore.cookiesThatWereSet.count)
    }

    func test_WhenRemoveCookiesForDomains_ThenUnaffectedLeftBehind() async {
        let mockHttpCookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "Test1", value: "Value", domain: "example.com"),
            .make(name: "Test4", value: "Value", domain: "sample.com"),
            .make(name: "Test2", value: "Value", domain: ".example.com"),
            .make(name: "Test3", value: "Value", domain: "facebook.com"),
        ])
        let dataStore = MockWebsiteDataStore(httpCookieStore: mockHttpCookieStore)

        let cookies = await dataStore.httpCookieStore.allCookies()
        XCTAssertEqual(4, cookies.count)

        let webCacheManager = makeWebCacheManager()
        await webCacheManager.removeCookies(forDomains: ["example.com", "sample.com"], fromDataStore: dataStore)

        XCTAssertEqual(3, mockHttpCookieStore.cookiesThatWereDeleted.count)
    }

    func test_WhenRemovingCookiesForETLDPlus1_ThenSubdomainScopedCookiesAreAlsoRemoved() async {
        let mockHttpCookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "RootCookie", value: "Value", domain: "reddit.com"),
            .make(name: "DotRootCookie", value: "Value", domain: ".reddit.com"),
            .make(name: "SubdomainCookie", value: "Value", domain: "old.reddit.com"),
            .make(name: "DotSubdomainCookie", value: "Value", domain: ".old.reddit.com"),
            .make(name: "OtherCookie", value: "Value", domain: "example.com"),
        ])
        let dataStore = MockWebsiteDataStore(httpCookieStore: mockHttpCookieStore)

        let webCacheManager = makeWebCacheManager()
        await webCacheManager.removeCookies(forDomains: ["reddit.com"], fromDataStore: dataStore)

        XCTAssertEqual(4, mockHttpCookieStore.cookiesThatWereDeleted.count)
        XCTAssertTrue(mockHttpCookieStore.cookiesThatWereDeleted.contains { $0.name == "RootCookie" })
        XCTAssertTrue(mockHttpCookieStore.cookiesThatWereDeleted.contains { $0.name == "DotRootCookie" })
        XCTAssertTrue(mockHttpCookieStore.cookiesThatWereDeleted.contains { $0.name == "SubdomainCookie" })
        XCTAssertTrue(mockHttpCookieStore.cookiesThatWereDeleted.contains { $0.name == "DotSubdomainCookie" })
        XCTAssertFalse(mockHttpCookieStore.cookiesThatWereDeleted.contains { $0.name == "OtherCookie" })
    }

    func test_WhenClearingData_ThenFireproofableStepListsOnlyTheTypesItDeletes() async {
        let dataStore = MockWebsiteDataStore()

        _ = await makeWebCacheManager().clear(dataStore: dataStore)

        XCTAssertEqual(dataStore.requestedDataRecordTypes.last, WebCacheManager.fireproofableDataTypesExceptCookies)
    }

    func test_WhenClearingForDomains_ThenFireproofableStepListsOnlyTheTypesItDeletes() async {
        let dataStore = MockWebsiteDataStore()

        _ = await makeWebCacheManager().clear(dataStore: dataStore, forDomains: ["example.com"], isFireMode: false)

        XCTAssertEqual(dataStore.requestedDataRecordTypes.last, WebCacheManager.fireproofableDataTypesExceptCookies)
    }

    func testScopedCleanupPreservesFiltersAndWaitsForBoundedCookieDeletions() async {
        fireproofing.isAllowedCookieDomainHandler = { $0 == "protected.com" }
        fireproofing.isAllowedFireproofDomainHandler = { $0 == "protected.com" }
        let manager = makeWebCacheManager()

        let firstBatch = expectation(description: "Cookie deletions started")
        firstBatch.expectedFulfillmentCount = 8
        let cookies = (0..<20).map { HTTPCookie.make(name: "cookie-\($0)", value: "value", domain: "example.com") }
        let cookieStore = SuspendedCookieStore(cookies: cookies + [
            .make(name: "protected", value: "value", domain: "protected.com"),
            .make(name: "unrelated", value: "value", domain: "unrelated.com")
        ], onDelete: { firstBatch.fulfill() })
        let dataStore = MockWebsiteDataStore(httpCookieStore: cookieStore, dataRecordsOfTypesReturnValue: [
            MockWebsiteDataRecord(displayName: "example.com"),
            MockWebsiteDataRecord(displayName: "protected.com"),
            MockWebsiteDataRecord(displayName: "unrelated.com")
        ])
        var completed = false
        let clear = Task {
            _ = await manager.clear(dataStore: dataStore, forDomains: ["example.com", "protected.com"], isFireMode: false)
            completed = true
        }

        await fulfillment(of: [firstBatch], timeout: 5)
        XCTAssertFalse(completed)
        XCTAssertEqual(cookieStore.pendingCount, 8)
        XCTAssertEqual(cookieStore.maxPendingCount, 8)
        XCTAssertEqual(dataStore.requestedDataRecordTypes, [
            WebCacheManager.safelyRemovableWebsiteDataTypes,
            WebCacheManager.fireproofableDataTypesExceptCookies
        ])
        XCTAssertEqual(dataStore.removedDataOfTypesForRecords.map { $0.records.map(\.displayName) }, [
            ["example.com", "protected.com"], ["example.com"]
        ])

        cookieStore.releaseDeletions()
        await clear.value

        XCTAssertTrue(completed)
        XCTAssertEqual(Set(cookieStore.deletedNames), Set(cookies.map(\.name)))
        XCTAssertEqual(cookieStore.deletedNames.count, cookies.count)
        XCTAssertEqual(cookieStore.pendingCount, 0)
        XCTAssertLessThanOrEqual(cookieStore.maxPendingCount, 8)
    }

    func testScopedCleanupRemovesRealWebKitCookiesAndPreservesExcludedCookies() async {
        fireproofing.isAllowedCookieDomainHandler = { $0 == "protected.com" }
        let manager = makeWebCacheManager()
        let store = WKWebsiteDataStore.nonPersistent()
        let cookies = (0..<20).map { HTTPCookie.make(name: "cookie-\($0)", value: "value", domain: "example.com") } + [
            .make(name: "protected", value: "value", domain: "protected.com"),
            .make(name: "unrelated", value: "value", domain: "unrelated.com")
        ]
        for cookie in cookies {
            await store.httpCookieStore.setCookie(cookie)
        }
        let before = await store.httpCookieStore.allCookies()
        XCTAssertEqual(before.count, cookies.count)

        _ = await manager.clear(dataStore: WebsiteDataStoreWrapper(wrapped: store), forDomains: ["example.com", "protected.com"], isFireMode: false)

        let remaining = await store.httpCookieStore.allCookies()
        XCTAssertEqual(Set(remaining.map(\.name)), ["protected", "unrelated"])
    }

    func testFullCleanupKeepsSerialCookieDeletion() async {
        let firstDeletion = expectation(description: "First cookie deletion")
        let cookieStore = SuspendedCookieStore(cookies: [
            .make(name: "one", value: "value", domain: "example.com"),
            .make(name: "two", value: "value", domain: "example.com")
        ], onDelete: { firstDeletion.fulfill() })
        let dataStore = MockWebsiteDataStore(httpCookieStore: cookieStore)
        let clear = Task { await makeWebCacheManager().clear(dataStore: dataStore) }

        await fulfillment(of: [firstDeletion], timeout: 5)
        XCTAssertEqual(cookieStore.pendingCount, 1)
        cookieStore.releaseDeletions()
        _ = await clear.value

        XCTAssertEqual(cookieStore.maxPendingCount, 1)
        XCTAssertEqual(Set(cookieStore.deletedNames), ["one", "two"])
        XCTAssertEqual(dataStore.removedDataOfTypesModifiedSince.first?.types, WebCacheManager.safelyRemovableWebsiteDataTypes)
    }

    // MARK: - Domain-Specific Clearing Tests

    func test_WhenClearingForDomains_ThenOnlySpecifiedDomainsAreCleared() async {
        let mockCookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "Cookie1", value: "Value", domain: "example.com"),
            .make(name: "Cookie2", value: "Value", domain: "other.com"),
            .make(name: "Cookie3", value: "Value", domain: "facebook.com"),
        ])
        let dataStore = MockWebsiteDataStore(
            httpCookieStore: mockCookieStore,
            dataRecordsOfTypesReturnValue: [
                MockWebsiteDataRecord(displayName: "example.com"),
                MockWebsiteDataRecord(displayName: "other.com"),
                MockWebsiteDataRecord(displayName: "facebook.com"),
            ]
        )

        let webCacheManager = makeWebCacheManager()
        _ = await webCacheManager.clear(dataStore: dataStore, forDomains: ["example.com", "facebook.com"], isFireMode: false)

        // Verify data records were removed for specified domains only
        // Two calls: one for safelyRemovableWebsiteDataTypes, one for fireproofableDataTypesExceptCookies
        XCTAssertEqual(2, dataStore.removedDataOfTypesForRecords.count)
        let allRemovedRecords = dataStore.removedDataOfTypesForRecords.flatMap { $0.records }
        XCTAssertTrue(allRemovedRecords.contains { $0.displayName == "example.com" })
        XCTAssertTrue(allRemovedRecords.contains { $0.displayName == "facebook.com" })
        XCTAssertFalse(allRemovedRecords.contains { $0.displayName == "other.com" })

        // Verify cookies were removed for specified domains only
        XCTAssertEqual(2, mockCookieStore.cookiesThatWereDeleted.count)
        XCTAssertTrue(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "Cookie1" })
        XCTAssertTrue(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "Cookie3" })
        XCTAssertFalse(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "Cookie2" })
    }

    func test_WhenClearingForDomains_ThenFireproofedDomainsAreNotCleared() async {
        fireproofing = MockFireproofing(domains: ["example.com"])
        fireproofing.isAllowedCookieDomainHandler = { $0 == "example.com" }
        fireproofing.isAllowedFireproofDomainHandler = { $0 == "example.com" }
        let mockCookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "Cookie1", value: "Value", domain: "example.com"),
            .make(name: "Cookie2", value: "Value", domain: "facebook.com"),
        ])
        let dataStore = MockWebsiteDataStore(
            httpCookieStore: mockCookieStore,
            dataRecordsOfTypesReturnValue: [
                MockWebsiteDataRecord(displayName: "example.com"),
                MockWebsiteDataRecord(displayName: "facebook.com"),
            ]
        )

        let webCacheManager = makeWebCacheManager()
        _ = await webCacheManager.clear(dataStore: dataStore, forDomains: ["example.com", "facebook.com"], isFireMode: false)

        // Verify only non-fireproofed domain data records were removed
        // Two calls: one for safelyRemovableWebsiteDataTypes, one for fireproofableDataTypesExceptCookies
        XCTAssertEqual(2, dataStore.removedDataOfTypesForRecords.count)
        let allRemovedRecords = dataStore.removedDataOfTypesForRecords.flatMap { $0.records }
        // example.com is fireproofed, so only facebook.com should be in fireproofable records
        // But safelyRemovableWebsiteDataTypes are cleared for all visited domains (example.com + facebook.com)
        XCTAssertTrue(allRemovedRecords.contains { $0.displayName == "facebook.com" })

        // Verify only non-fireproofed domain cookies were removed
        XCTAssertEqual(1, mockCookieStore.cookiesThatWereDeleted.count)
        XCTAssertEqual("Cookie2", mockCookieStore.cookiesThatWereDeleted[0].name)
    }

    func test_WhenClearingForSubdomain_AndRootIsFireproofed_ThenDataIsProtected() async {
        // Fireproof amazon.com
        fireproofing = MockFireproofing(domains: ["amazon.com"])
        fireproofing.isAllowedCookieDomainHandler = { domain in
            domain == "amazon.com" || domain == ".amazon.com"
        }
        fireproofing.isAllowedFireproofDomainHandler = { $0 == "amazon.com" }
        let mockCookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "AmazonCookie", value: "Value", domain: "amazon.com"),
            .make(name: "MailAmazonCookie", value: "Value", domain: ".amazon.com"),
            .make(name: "FacebookCookie", value: "Value", domain: "facebook.com"),
        ])
        let dataStore = MockWebsiteDataStore(
            httpCookieStore: mockCookieStore,
            dataRecordsOfTypesReturnValue: [
                // Data records use eTLD+1 as displayName
                MockWebsiteDataRecord(displayName: "amazon.com"),
                MockWebsiteDataRecord(displayName: "facebook.com"),
            ]
        )

        let webCacheManager = makeWebCacheManager()
        // User visited mail.amazon.com (a subdomain), but amazon.com is fireproofed
        _ = await webCacheManager.clear(dataStore: dataStore, forDomains: ["mail.amazon.com", "facebook.com"], isFireMode: false)

        // Two calls: safelyRemovableWebsiteDataTypes (for all visited) and fireproofableDataTypesExceptCookies (non-fireproofed only)
        XCTAssertEqual(2, dataStore.removedDataOfTypesForRecords.count)
        
        // First call clears safelyRemovableWebsiteDataTypes for ALL visited domains (including fireproofed)
        let safelyRemovableRecords = dataStore.removedDataOfTypesForRecords[0].records
        XCTAssertTrue(safelyRemovableRecords.contains { $0.displayName == "amazon.com" })
        XCTAssertTrue(safelyRemovableRecords.contains { $0.displayName == "facebook.com" })
        
        // Second call clears fireproofableDataTypesExceptCookies only for non-fireproofed domains
        let fireproofableRecords = dataStore.removedDataOfTypesForRecords[1].records
        XCTAssertEqual(1, fireproofableRecords.count)
        XCTAssertEqual("facebook.com", fireproofableRecords[0].displayName)
        XCTAssertFalse(fireproofableRecords.contains { $0.displayName == "amazon.com" })

        // Verify amazon.com cookies were NOT removed (fireproofed)
        XCTAssertEqual(1, mockCookieStore.cookiesThatWereDeleted.count)
        XCTAssertEqual("FacebookCookie", mockCookieStore.cookiesThatWereDeleted[0].name)
        XCTAssertFalse(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "AmazonCookie" })
        XCTAssertFalse(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "MailAmazonCookie" })
    }

    func test_WhenClearingForSubdomain_AndRootIsNotFireproofed_ThenDataIsCleared() async {
        // No fireproofing
        fireproofing = MockFireproofing(domains: [])
        let mockCookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "AmazonCookie", value: "Value", domain: "amazon.com"),
            .make(name: "SubdomainCookie", value: "Value", domain: ".amazon.com"),
        ])
        let dataStore = MockWebsiteDataStore(
            httpCookieStore: mockCookieStore,
            dataRecordsOfTypesReturnValue: [
                MockWebsiteDataRecord(displayName: "amazon.com"),
            ]
        )

        let webCacheManager = makeWebCacheManager()
        // User visited mail.amazon.com subdomain
        _ = await webCacheManager.clear(dataStore: dataStore, forDomains: ["mail.amazon.com"], isFireMode: false)

        // Verify amazon.com data record WAS removed (not fireproofed)
        // Two calls: one for safelyRemovableWebsiteDataTypes, one for fireproofableDataTypesExceptCookies
        XCTAssertEqual(2, dataStore.removedDataOfTypesForRecords.count)
        
        // Both calls should include amazon.com since it's not fireproofed
        for removal in dataStore.removedDataOfTypesForRecords {
            XCTAssertEqual(1, removal.records.count)
            XCTAssertEqual("amazon.com", removal.records[0].displayName)
        }

        // Verify only the subdomain-applicable cookie was removed
        XCTAssertEqual(1, mockCookieStore.cookiesThatWereDeleted.count)
        XCTAssertEqual("SubdomainCookie", mockCookieStore.cookiesThatWereDeleted[0].name)
    }

    func test_WhenClearingForDomains_WithNoMatchingVisits_ThenNothingIsCleared() async {
        let mockCookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "Cookie1", value: "Value", domain: "example.com"),
        ])
        let dataStore = MockWebsiteDataStore(
            httpCookieStore: mockCookieStore,
            dataRecordsOfTypesReturnValue: [
                MockWebsiteDataRecord(displayName: "example.com"),
            ]
        )

        let webCacheManager = makeWebCacheManager()
        // Clear for domains that weren't visited
        _ = await webCacheManager.clear(dataStore: dataStore, forDomains: ["other.com"], isFireMode: false)

        // Verify no data records were actually removed (calls may still happen but with empty records)
        let totalRemovedRecords = dataStore.removedDataOfTypesForRecords.flatMap { $0.records }
        XCTAssertEqual(0, totalRemovedRecords.count)

        // Verify no cookies were removed
        XCTAssertEqual(0, mockCookieStore.cookiesThatWereDeleted.count)
    }

    func test_WhenClearingForDomains_WithDotPrefixedCookies_ThenMatchingCookiesAreCleared() async {
        let mockCookieStore = MockHTTPCookieStore(allCookiesReturnValue: [
            .make(name: "Cookie1", value: "Value", domain: "example.com"),
            .make(name: "Cookie2", value: "Value", domain: ".example.com"),
            .make(name: "Cookie3", value: "Value", domain: ".test.com"),
            .make(name: "Cookie4", value: "Value", domain: "other.com"),
        ])
        let dataStore = MockWebsiteDataStore(
            httpCookieStore: mockCookieStore,
            dataRecordsOfTypesReturnValue: [
                MockWebsiteDataRecord(displayName: "example.com"),
            ]
        )

        let webCacheManager = makeWebCacheManager()
        _ = await webCacheManager.clear(dataStore: dataStore, forDomains: ["example.com", "sub.test.com"], isFireMode: false)

        // Verify cookies for exact domain and dot-prefixed domain were removed
        // Note: .test.com cookie is matched when clearing sub.test.com because dot-prefixed cookies apply to subdomains
        XCTAssertEqual(3, mockCookieStore.cookiesThatWereDeleted.count)
        XCTAssertTrue(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "Cookie1" })
        XCTAssertTrue(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "Cookie2" })
        XCTAssertTrue(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "Cookie3" })
        XCTAssertFalse(mockCookieStore.cookiesThatWereDeleted.contains { $0.name == "Cookie4" })
    }

    // MARK: - Deferred memory cache removal

    func test_WhenClearingForDomains_AndDeferralIsOff_ThenMemoryCacheIsListedAndRemovedWithTheBurn() async {
        let dataStore = MockWebsiteDataStore(httpCookieStore: MockHTTPCookieStore(),
                                             dataRecordsOfTypesReturnValue: [MockWebsiteDataRecord(displayName: "example.com")])

        _ = await makeWebCacheManager().clear(dataStore: dataStore, forDomains: ["www.example.com"], isFireMode: false)

        XCTAssertEqual(dataStore.requestedDataRecordTypes.first?.contains(WKWebsiteDataTypeMemoryCache), true)
        XCTAssertEqual(dataStore.removedDataOfTypesForRecords.first?.types, WebCacheManager.safelyRemovableWebsiteDataTypes)
        XCTAssertTrue(memoryCacheCleaner.scheduledRemovals.isEmpty)
        XCTAssertTrue(fireModeMemoryCacheCleaner.scheduledRemovals.isEmpty)
    }

    func test_WhenClearingForDomains_AndDeferralIsOn_ThenBurnSkipsMemoryCacheAndSchedulesItsSites() async {
        featureFlagger.enabledFeatureFlags = [.deferredMemoryCacheDelete]
        let dataStore = MockWebsiteDataStore(httpCookieStore: MockHTTPCookieStore(),
                                             dataRecordsOfTypesReturnValue: [MockWebsiteDataRecord(displayName: "example.com")])

        _ = await makeWebCacheManager().clear(dataStore: dataStore, forDomains: ["www.example.com", "mail.test.com"], isFireMode: true)

        let memoryCache: Set<String> = [WKWebsiteDataTypeMemoryCache]
        XCTAssertEqual(dataStore.requestedDataRecordTypes.first?.contains(WKWebsiteDataTypeMemoryCache), false)
        XCTAssertEqual(dataStore.removedDataOfTypesForRecords.first?.types, WebCacheManager.safelyRemovableWebsiteDataTypes.subtracting(memoryCache))
        XCTAssertEqual(dataStore.removedDataOfTypesForRecords.first?.records.map(\.displayName), ["example.com"])
        XCTAssertEqual(fireModeMemoryCacheCleaner.scheduledRemovals, [["example.com", "test.com"]])
        XCTAssertTrue(memoryCacheCleaner.scheduledRemovals.isEmpty)
    }

    func test_WhenClearingForDomainsInNormalMode_AndDeferralIsOn_ThenNormalModeCleanerSchedulesTheSites() async {
        featureFlagger.enabledFeatureFlags = [.deferredMemoryCacheDelete]
        let dataStore = MockWebsiteDataStore(httpCookieStore: MockHTTPCookieStore(),
                                             dataRecordsOfTypesReturnValue: [MockWebsiteDataRecord(displayName: "example.com")])

        _ = await makeWebCacheManager().clear(dataStore: dataStore, forDomains: ["www.example.com"], isFireMode: false)

        XCTAssertEqual(memoryCacheCleaner.scheduledRemovals, [["example.com"]])
        XCTAssertTrue(fireModeMemoryCacheCleaner.scheduledRemovals.isEmpty)
    }

    func test_WhenClearingAllData_ThenQueuedMemoryCacheRemovalsAreCancelledAndMemoryCacheIsRemoved() async {
        featureFlagger.enabledFeatureFlags = [.deferredMemoryCacheDelete]
        let dataStore = MockWebsiteDataStore()

        _ = await makeWebCacheManager().clear(dataStore: dataStore)

        XCTAssertEqual(memoryCacheCleaner.cancelCount, 1)
        XCTAssertEqual(fireModeMemoryCacheCleaner.cancelCount, 0)
        XCTAssertEqual(dataStore.removedDataOfTypesModifiedSince.first?.types, WebCacheManager.safelyRemovableWebsiteDataTypes)
    }

    func test_WhenCancellingMemoryCacheCleanup_ThenCleanerWaitsForTheRunningRemoval() async {
        await makeWebCacheManager().cancelMemoryCacheCleanup(isFireMode: true)

        XCTAssertEqual(fireModeMemoryCacheCleaner.cancelAndWaitCount, 1)
        XCTAssertEqual(memoryCacheCleaner.cancelAndWaitCount, 0)
    }

    // MARK: - Offline games

    func test_WhenClearingAllData_AndOfflineGamesIsOn_ThenWhatTheGamesSavedIsErased() async {
        featureFlagger.enabledFeatureFlags = [.offlineGames]
        saveMuteInOfflineGame()

        _ = await makeWebCacheManager().clear(dataStore: MockWebsiteDataStore())

        XCTAssertEqual(offlineGamesSavedData.values(for: .default()), [:])
    }

    func test_WhenClearingAllData_AndOfflineGamesIsOff_ThenWhatTheGamesSavedIsKept() async {
        featureFlagger.enabledFeatureFlags = []
        saveMuteInOfflineGame()

        _ = await makeWebCacheManager().clear(dataStore: MockWebsiteDataStore())

        XCTAssertEqual(offlineGamesSavedData.values(for: .default()), ["muted": "true"])
    }

    func test_WhenClearingForDomains_AndOfflineGamesIsOn_ThenWhatTheGamesSavedIsKept() async {
        featureFlagger.enabledFeatureFlags = [.offlineGames]
        saveMuteInOfflineGame()
        let dataStore = MockWebsiteDataStore(httpCookieStore: MockHTTPCookieStore(),
                                             dataRecordsOfTypesReturnValue: [MockWebsiteDataRecord(displayName: "example.com")])

        _ = await makeWebCacheManager().clear(dataStore: dataStore, forDomains: ["example.com"], isFireMode: false)
        _ = await makeWebCacheManager().clear(dataStore: dataStore, forDomains: ["example.com"], isFireMode: true)

        XCTAssertEqual(offlineGamesSavedData.values(for: .default()), ["muted": "true"])
    }

    private func saveMuteInOfflineGame() {
        var request = URLRequest(url: URL(string: "duck://games/storage")!)
        request.httpMethod = "POST"
        request.mainDocumentURL = OfflineGame.indexURL
        request.httpBody = Data(#"{"key":"muted","value":"true"}"#.utf8)
        XCTAssertTrue(offlineGamesSavedData.save(request, dataStore: .default()))
    }

    @MainActor
    private func makeWebCacheManager() -> WebCacheManager {
        return WebCacheManager(
            cookieStorage: cookieStorage,
            fireproofing: fireproofing,
            dataStoreIDManager: dataStoreIDManager,
            dataStoreCleaner: dataStoreCleaner,
            observationsCleaner: observationsCleaner,
            offlineGamesSavedData: offlineGamesSavedData,
            featureFlagger: featureFlagger,
            memoryCacheCleaner: memoryCacheCleaner,
            fireModeMemoryCacheCleaner: fireModeMemoryCacheCleaner
        )
    }
}


class MockDataStoreCleaner: WebsiteDataStoreCleaning {

    var countContainersReturnValue = 0
    var removeAllContainersAfterDelayCalls: [Int] = []

    func countContainers() async -> Int {
        return countContainersReturnValue
    }
    
    func removeAllContainersAfterDelay(previousCount: Int) async -> Result<Void, Error> {
        removeAllContainersAfterDelayCalls.append(previousCount)
        return .success(())
    }

}

class MockObservationsCleaner: ObservationsDataCleaning {

    var removeObservationsDataCallCount = 0

    func removeObservationsData() async -> Result<Void, Error> {
        removeObservationsDataCallCount += 1
        return .success(())
    }

}

@MainActor
private final class SuspendedCookieStore: DDGHTTPCookieStore {
    private let cookies: [HTTPCookie]
    private var onDelete: (() -> Void)?
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private(set) var pendingCount = 0
    private(set) var maxPendingCount = 0
    private(set) var deletedNames: [String] = []

    init(cookies: [HTTPCookie], onDelete: @escaping () -> Void) {
        self.cookies = cookies
        self.onDelete = onDelete
    }

    func allCookies() async -> [HTTPCookie] { cookies }
    func setCookie(_ cookie: HTTPCookie) async { XCTFail("Unexpected cookie migration") }

    func deleteCookie(_ cookie: HTTPCookie) async {
        pendingCount += 1
        maxPendingCount = max(maxPendingCount, pendingCount)
        if !released {
            await withCheckedContinuation { continuation in
                continuations.append(continuation)
                onDelete?()
            }
        }
        deletedNames.append(cookie.name)
        pendingCount -= 1
    }

    func releaseDeletions() {
        released = true
        onDelete = nil
        let pending = continuations
        continuations = []
        pending.forEach { $0.resume() }
    }
}
