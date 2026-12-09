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

import BrowserServicesKit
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
        XCTAssertEqual(store.extensions, [:])
    }

    func testWhenExtensionsAreRecorded_ThenTheyAreDetectedInThatBrowser() {
        store.record([.bitwarden, .iCloudPasswords], in: .chrome)

        XCTAssertEqual(store.extensions, [.bitwarden: .chrome, .iCloudPasswords: .chrome])
    }

    func testWhenExtensionsAreRecordedTwice_ThenBothResultsAreKept() {
        store.record([.bitwarden], in: .chrome)
        store.record([.onePassword], in: .chrome)

        XCTAssertEqual(store.extensions, [.bitwarden: .chrome, .onePassword: .chrome])
    }

    func testWhenAnExtensionIsRecordedInSeveralBrowsers_ThenTheLatestBrowserIsKept() {
        store.record([.bitwarden], in: .chrome)
        store.record([.bitwarden], in: .firefox)

        XCTAssertEqual(store.extensions, [.bitwarden: .firefox])
    }

    func testWhenPromosAreOff_ThenNothingIsRecorded() {
        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false

        store.record([.bitwarden], in: .chrome)

        XCTAssertEqual(store.extensions, [:])
    }

    func testWhenPromosAreTurnedOn_ThenExtensionsAreRecorded() {
        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false
        store.record([.bitwarden], in: .chrome)

        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = true
        store.record([.onePassword], in: .chrome)

        XCTAssertEqual(store.extensions, [.onePassword: .chrome])
    }

    func testWhenPromosAreTurnedOff_ThenEarlierResultsAreKeptAndNewOnesIgnored() {
        store.record([.bitwarden], in: .chrome)

        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false
        store.record([.onePassword], in: .chrome)

        XCTAssertEqual(store.extensions, [.bitwarden: .chrome])
    }
}
