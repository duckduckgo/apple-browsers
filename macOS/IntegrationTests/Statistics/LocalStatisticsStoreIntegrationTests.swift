//
//  LocalStatisticsStoreIntegrationTests.swift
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

import XCTest
@testable import DuckDuckGo_Privacy_Browser

/// Each part of the app makes its own `LocalStatisticsStore()`. A value that one instance writes must be the value
/// that all the others read. Unit tests cannot check this, because they have no app database.
final class LocalStatisticsStoreIntegrationTests: XCTestCase {

    /// Unique for each test, so that a value that a different test wrote cannot satisfy an assertion.
    private let testVariant = "test-variant-\(UUID().uuidString)"
    private var originalVariant: String?

    override func setUp() {
        super.setUp()
        originalVariant = LocalStatisticsStore().variant
    }

    override func tearDown() {
        let store = LocalStatisticsStore()
        store.variant = originalVariant
        super.tearDown()
    }

    /// This is the first launch: the variant manager writes the variant, and the statistics loader makes its store
    /// in the same main-thread step. The write is not in the database at that time.
    func testWhenVariantIsWritten_ThenAStoreMadeInTheSameStepReadsIt() {
        let writer = LocalStatisticsStore()
        writer.variant = testVariant

        let reader = LocalStatisticsStore()

        XCTAssertEqual(reader.variant, testVariant)
    }

    func testWhenVariantIsWritten_ThenAStoreMadeBeforeTheWriteReadsIt() {
        let reader = LocalStatisticsStore()
        XCTAssertNotEqual(reader.variant, testVariant)
        let writer = LocalStatisticsStore()

        writer.variant = testVariant

        XCTAssertEqual(reader.variant, testVariant)
    }

    func testWhenVariantIsWritten_ThenABackgroundThreadReadsIt() {
        let writer = LocalStatisticsStore()
        writer.variant = testVariant

        let didRead = expectation(description: "The background thread read the variant")
        var variant: String?
        DispatchQueue.global().async {
            variant = LocalStatisticsStore().variant
            didRead.fulfill()
        }

        wait(for: [didRead], timeout: 5)
        XCTAssertEqual(variant, testVariant)
    }

}
