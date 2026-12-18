//
//  ExtensionsPromoDelegateTests.swift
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

import Combine
import PrivacyConfig
import PrivacyConfigTestsUtils
import WebExtensions
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class ExtensionsPromoDelegateTests: XCTestCase {

    private var decider: MockPasswordManagerPromoOfferDecider!
    private var offerChanges: PassthroughSubject<Void, Never>!
    private var visibleOffers: [PasswordManagerPromoOffer?] = []
    private var cancellables: Set<AnyCancellable> = []

    override func setUp() {
        super.setUp()
        decider = MockPasswordManagerPromoOfferDecider(offer: .discover)
        offerChanges = PassthroughSubject()
        visibleOffers = []
    }

    override func tearDown() {
        cancellables = []
        visibleOffers = []
        offerChanges = nil
        decider = nil
        super.tearDown()
    }

    private func makeSUT(offersDiscovery: Bool = true) -> ExtensionsPromoDelegate {
        ExtensionsPromoDelegate(decider: decider, offersDiscovery: offersDiscovery, offerChanges: offerChanges.eraseToAnyPublisher())
    }

    /// Returns once the promo is showing, recording the offers it makes visible.
    private func startShowing(_ sut: ExtensionsPromoDelegate) async -> Task<PromoResult, Never> {
        let visibleExpectation = expectation(description: "an offer is visible")
        sut.visibleOfferPublisher
            .first(where: { $0 != nil })
            .sink { _ in visibleExpectation.fulfill() }
            .store(in: &cancellables)
        sut.visibleOfferPublisher
            .sink { [unowned self] in visibleOffers.append($0) }
            .store(in: &cancellables)
        let task = Task { await sut.show(history: PromoHistoryRecord(id: PromoServiceFactory.extensionsPasswordSettingsPromoID), force: false) }
        await fulfillment(of: [visibleExpectation], timeout: 1)
        return task
    }

    // MARK: - Eligibility

    func testWhenTheOfferIsRefreshed_ThenEligibilityFollowsIt() {
        let sut = makeSUT()
        var eligibility: [Bool] = []
        sut.isEligiblePublisher
            .sink { eligibility.append($0) }
            .store(in: &cancellables)

        decider.offer = nil
        sut.refreshOffer()

        XCTAssertEqual(eligibility, [true, false])
        XCTAssertFalse(sut.isEligible)
    }

    func testWhenTheOfferMayHaveChanged_ThenItIsRefreshed() async {
        let sut = makeSUT()
        let notEligibleExpectation = expectation(description: "no longer eligible")
        sut.isEligiblePublisher
            .first(where: { !$0 })
            .sink { _ in notEligibleExpectation.fulfill() }
            .store(in: &cancellables)

        decider.offer = nil
        offerChanges.send()

        await fulfillment(of: [notEligibleExpectation], timeout: 1)
    }

    func testWhenDiscoveryIsNotOffered_ThenADiscoverOfferIsNotEligible() {
        let sut = makeSUT(offersDiscovery: false)

        XCTAssertFalse(sut.isEligible)
    }

    // MARK: - Display

    func testWhenDiscoveryIsNotOffered_ThenAnInstallOfferIsVisibleWhileShown() async throws {
        let offer = try PasswordManagerPromoOffer.install(listing(), detectedIn: .chrome)
        decider.offer = offer
        let sut = makeSUT(offersDiscovery: false)
        XCTAssertTrue(sut.isEligible)

        let task = await startShowing(sut)

        XCTAssertEqual(visibleOffers, [nil, offer])
        sut.hide()
        _ = await task.value
    }

    func testWhenShown_ThenTheOfferIsVisibleWhileThereIsOne() async {
        let sut = makeSUT()
        let task = await startShowing(sut)

        decider.offer = nil
        sut.refreshOffer()

        XCTAssertEqual(visibleOffers, [nil, .discover, nil])
        sut.hide()
        _ = await task.value
    }

    func testWhenDismissed_ThenThePromoIsIgnored() async {
        let sut = makeSUT()
        let task = await startShowing(sut)

        sut.dismiss()

        let result = await task.value
        XCTAssertEqual(result, .ignored())
        XCTAssertEqual(visibleOffers, [nil, .discover, nil])
    }

    func testWhenHiddenTwice_ThenThePromoResolvesOnceWithNoChange() async {
        let sut = makeSUT()
        let task = await startShowing(sut)

        sut.hide()
        sut.hide()

        let result = await task.value
        XCTAssertEqual(result, .noChange)
        XCTAssertEqual(visibleOffers, [nil, .discover, nil])
    }

    private func listing() throws -> ChromeWebStoreListing {
        let settings = ["id": "id", "name": "1Password", "cwsUri": "https://chromewebstore.google.com/detail/1password"]
        let configuration = MockPrivacyConfiguration()
        configuration.subfeatureSettings = String(data: try JSONEncoder().encode(settings), encoding: .utf8)
        let catalog = ChromeWebStoreCatalog(configurationManager: MockPrivacyConfigurationManager(privacyConfig: configuration),
                                            isExtensionsEnabled: { true })
        return try XCTUnwrap(catalog.listing(of: .onePassword))
    }
}
