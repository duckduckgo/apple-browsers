//
//  PasswordManagerPromoOfferDeciderTests.swift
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
import PrivacyConfigTestsUtils
import WebExtensions
import WebKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@available(macOS 15.4, *)
@MainActor
final class PasswordManagerPromoOfferDeciderTests: XCTestCase {

    private var flags: MockFeatureFlagger!
    private var store: MockChromeWebStore!
    private var manager: MockWebExtensionManager?
    private var keyValueStore: InMemoryThrowingKeyValueStore!

    private var bitwarden: ChromeWebStoreListing!
    private var onePassword: ChromeWebStoreListing!
    private var darkReader: ChromeWebStoreListing!

    override func setUp() async throws {
        try await super.setUp()
        flags = MockFeatureFlagger(featuresStub: [FeatureFlag.webExtensions.rawValue: true,
                                                  FeatureFlag.passwordManagerExtensionPromos.rawValue: true])
        bitwarden = try listing(.bitwarden, name: "Bitwarden")
        onePassword = try listing(.onePassword, name: "1Password")
        darkReader = try listing(.darkReader, name: "Dark Reader")
        store = MockChromeWebStore(entries: [(ChromeWebStoreID.bitwarden.rawValue, bitwarden), (ChromeWebStoreID.onePassword.rawValue, onePassword)])
        let manager = MockWebExtensionManager()
        manager.chromeWebStore = store
        self.manager = manager
        keyValueStore = InMemoryThrowingKeyValueStore()
    }

    override func tearDown() {
        flags = nil
        store = nil
        manager = nil
        keyValueStore = nil
        bitwarden = nil
        onePassword = nil
        darkReader = nil
        super.tearDown()
    }

    func testWhenExtensionManagementIsUnavailable_ThenNothingIsOffered() {
        flags.featuresStub[FeatureFlag.webExtensions.rawValue] = false

        XCTAssertNil(makeDecider().decideOffer(for: .passwords))
    }

    func testWhenPromosAreOff_ThenNothingIsOffered() {
        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false

        XCTAssertNil(makeDecider().decideOffer(for: .passwords))
    }

    func testWhenThereIsNoExtensionManager_ThenNothingIsOffered() {
        manager = nil

        XCTAssertNil(makeDecider().decideOffer(for: .passwords))
    }

    func testWhenTheCatalogOffersNoPasswordManager_ThenNothingIsOffered() {
        store.entries = [("eimadpbcbfnmbkopoojfekhnkhdbieeh", darkReader)]

        XCTAssertNil(makeDecider().decideOffer(for: .passwords))
    }

    func testWhenAPasswordManagerIsInstalled_ThenNothingIsOffered() {
        store.installedIdentifiers = [ChromeWebStoreID.bitwarden.rawValue]
        detectedExtensions.record([.onePassword], in: .chrome)

        XCTAssertNil(makeDecider().decideOffer(for: .passwords))
    }

    func testWhenNothingIsDetected_ThenDiscoveryIsOffered() {
        XCTAssertEqual(makeDecider().decideOffer(for: .passwords), .discover)
    }

    func testWhenAnExtensionWasDetected_ThenItsInstallIsOffered() {
        detectedExtensions.record([.onePassword], in: .chrome)

        XCTAssertEqual(makeDecider().decideOffer(for: .passwords), .install(onePassword, detectedIn: .chrome))
    }

    func testWhenAnExtensionWasDetectedInFirefox_ThenFirefoxIsOffered() {
        detectedExtensions.record([.onePassword], in: .firefox)

        XCTAssertEqual(makeDecider().decideOffer(for: .passwords), .install(onePassword, detectedIn: .firefox))
    }

    func testWhenSeveralExtensionsWereDetected_ThenTheFirstInTheCatalogIsOffered() {
        detectedExtensions.record([.onePassword, .bitwarden], in: .chrome)

        XCTAssertEqual(makeDecider().decideOffer(for: .passwords), .install(bitwarden, detectedIn: .chrome))
    }

    func testWhenTheDetectedPasswordManagerIsNotInTheCatalog_ThenDiscoveryIsOffered() {
        detectedExtensions.record([.lastPass], in: .chrome)

        XCTAssertEqual(makeDecider().decideOffer(for: .passwords), .discover)
    }

    func testWhenTheInstallIsDeclined_ThenDiscoveryTakesItsPlaceForGood() {
        detectedExtensions.record([.onePassword], in: .chrome)
        makeDecider().declineInstall()

        XCTAssertEqual(makeDecider().decideOffer(for: .passwords), .discover)
    }

    func testWhenDiscoveryIsDismissed_ThenItStaysOnlyWherePasswordsAreManaged() {
        makeDecider().dismissDiscover()

        XCTAssertEqual(makeDecider().decideOffer(for: .passwords), .discover)
        XCTAssertNil(makeDecider().decideOffer(for: .elsewhere))
    }

    func testWhenDiscoveryIsDismissed_ThenADetectedInstallIsStillOffered() {
        detectedExtensions.record([.onePassword], in: .chrome)
        makeDecider().dismissDiscover()

        XCTAssertEqual(makeDecider().decideOffer(for: .elsewhere), .install(onePassword, detectedIn: .chrome))
    }

    func testWhenPromosAreTurnedOnAndOff_ThenTheOfferFollows() {
        let decider = makeDecider()
        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false
        XCTAssertNil(decider.decideOffer(for: .passwords))

        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = true
        XCTAssertEqual(decider.decideOffer(for: .passwords), .discover)

        flags.featuresStub[FeatureFlag.passwordManagerExtensionPromos.rawValue] = false
        XCTAssertNil(decider.decideOffer(for: .passwords))
    }

    func testWhenTheOfferedPasswordManagerGetsInstalled_ThenNothingIsOffered() {
        detectedExtensions.record([.onePassword], in: .chrome)
        let decider = makeDecider()
        XCTAssertEqual(decider.decideOffer(for: .passwords), .install(onePassword, detectedIn: .chrome))

        store.installedIdentifiers = [ChromeWebStoreID.onePassword.rawValue]

        XCTAssertNil(decider.decideOffer(for: .passwords))
    }

    private var detectedExtensions: DetectedPasswordManagerExtensionsStore {
        DetectedPasswordManagerExtensionsStore(keyValueStore: keyValueStore, featureFlagger: flags)
    }

    private func makeDecider() -> PasswordManagerPromoOfferDecider {
        PasswordManagerPromoOfferDecider(availability: WebExtensionAvailability(featureFlagger: flags, webExtensionManagerProvider: { [weak self] in self?.manager }),
                                    featureFlagger: flags,
                                    webExtensionManager: { [weak self] in self?.manager },
                                    detectedExtensions: detectedExtensions,
                                    keyValueStore: keyValueStore)
    }

    private func listing(_ entry: ExtensionsCatalogSubfeature, name: String) throws -> ChromeWebStoreListing {
        let settings = ["id": "id", "name": name, "cwsUri": "https://chromewebstore.google.com/detail/\(name)"]
        let configuration = MockPrivacyConfiguration()
        configuration.subfeatureSettings = String(data: try JSONEncoder().encode(settings), encoding: .utf8)
        let catalog = ChromeWebStoreCatalog(configurationManager: MockPrivacyConfigurationManager(privacyConfig: configuration),
                                            isExtensionsEnabled: { true })
        return try XCTUnwrap(catalog.listing(of: entry))
    }
}
