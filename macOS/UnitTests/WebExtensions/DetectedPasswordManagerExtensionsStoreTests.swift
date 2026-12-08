//
//  DetectedPasswordManagerExtensionsStoreTests.swift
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

import FeatureFlags_macOS
@_spi(Testing) import Persistence
import PrivacyConfig
import WebExtensions
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class DetectedPasswordManagerExtensionsStoreTests: XCTestCase {

    private var flags: MockFeatureFlagger!
    private var store: DetectedPasswordManagerExtensionsStore!

    override func setUp() {
        super.setUp()
        flags = MockFeatureFlagger(featuresStub: [FeatureFlag.passwordManagerExtensionPromos.rawValue: true])
        store = DetectedPasswordManagerExtensionsStore(keyValueStore: InMemoryThrowingKeyValueStore(), featureFlagger: flags)
    }

    override func tearDown() {
        flags = nil
        store = nil
        super.tearDown()
    }

    func testWhenNothingWasRecorded_ThenNoExtensionIsDetected() {
        XCTAssertEqual(store.extensions, [])
    }

    func testWhenExtensionsAreRecorded_ThenTheyAreDetected() {
        store.record([.bitwarden, .iCloudPasswords])

        XCTAssertEqual(store.extensions, [.bitwarden, .iCloudPasswords])
    }

    func testWhenExtensionsAreRecordedTwice_ThenBothResultsAreKept() {
        store.record([.bitwarden])
        store.record([.onePassword])

        XCTAssertEqual(store.extensions, [.bitwarden, .onePassword])
    }

    func testWhenPromosAreOff_ThenNothingIsRecorded() {
        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false

        store.record([.bitwarden])

        XCTAssertEqual(store.extensions, [])
    }

    func testWhenPromosAreTurnedOn_ThenExtensionsAreRecorded() {
        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false
        store.record([.bitwarden])

        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = true
        store.record([.onePassword])

        XCTAssertEqual(store.extensions, [.onePassword])
    }

    func testWhenPromosAreTurnedOff_ThenEarlierResultsAreKeptAndNewOnesIgnored() {
        store.record([.bitwarden])

        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false
        store.record([.onePassword])

        XCTAssertEqual(store.extensions, [.bitwarden])
    }
}
