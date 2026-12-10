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
    private var installOffer: PasswordManagerPromoOffer!
    private var visibleOffers: [PasswordManagerPromoOffer?] = []
    private var cancellables: Set<AnyCancellable> = []

    override func setUp() async throws {
        try await super.setUp()
        decider = MockPasswordManagerPromoOfferDecider()
        offerChanges = PassthroughSubject()
        installOffer = .install(try onePasswordListing(), detectedIn: .chrome)
        visibleOffers = []
    }

    override func tearDown() {
        cancellables = []
        visibleOffers = []
        installOffer = nil
        offerChanges = nil
        decider = nil
        super.tearDown()
    }

    private func makeSUT(offer: PasswordManagerPromoOffer?) -> ExtensionsPromoDelegate {
        decider.offer = offer
        return ExtensionsPromoDelegate(decider: decider, offerChanges: offerChanges.eraseToAnyPublisher())
    }

    /// Returns once the promo is showing, recording the offers it makes visible unless told otherwise.
    private func startShowing(_ sut: ExtensionsPromoDelegate, recordsVisibleOffers: Bool = true) async -> Task<PromoResult, Never> {
        let visibleExpectation = expectation(description: "an offer is visible")
        sut.visibleOfferPublisher
            .first(where: { $0 != nil })
            .sink { _ in visibleExpectation.fulfill() }
            .store(in: &cancellables)
        if recordsVisibleOffers {
            sut.visibleOfferPublisher
                .sink { [unowned self] in visibleOffers.append($0) }
                .store(in: &cancellables)
        }
        let task = Task { await sut.show(history: PromoHistoryRecord(id: PromoServiceFactory.extensionsAutofillSettingsPromoID), force: false) }
        await fulfillment(of: [visibleExpectation], timeout: 1)
        return task
    }

    private func onePasswordListing() throws -> ChromeWebStoreListing {
        let settings = ["id": "id", "name": "1Password", "cwsUri": "https://chromewebstore.google.com/detail/1password"]
        let configuration = MockPrivacyConfiguration()
        configuration.subfeatureSettings = String(data: try JSONEncoder().encode(settings), encoding: .utf8)
        let catalog = ChromeWebStoreCatalog(configurationManager: MockPrivacyConfigurationManager(privacyConfig: configuration),
                                            isExtensionsEnabled: { true })
        return try XCTUnwrap(catalog.listing(of: .onePassword))
    }

    // MARK: - Eligibility

    func testWhenThereIsNoOffer_ThenNotEligible() {
        XCTAssertFalse(makeSUT(offer: nil).isEligible)
    }

    func testWhenThereIsAnOffer_ThenEligible() {
        XCTAssertTrue(makeSUT(offer: .discover).isEligible)
        XCTAssertTrue(makeSUT(offer: installOffer).isEligible)
    }

    func testWhenTheOfferIsRefreshed_ThenEligibilityFollowsIt() {
        let sut = makeSUT(offer: installOffer)
        var eligibility: [Bool] = []
        sut.isEligiblePublisher
            .sink { eligibility.append($0) }
            .store(in: &cancellables)

        decider.offer = .discover
        sut.refreshOffer()
        decider.offer = nil
        sut.refreshOffer()

        XCTAssertEqual(eligibility, [true, false])
    }

    func testWhenTheOfferMayHaveChanged_ThenItIsRefreshed() async {
        let sut = makeSUT(offer: .discover)
        let notEligibleExpectation = expectation(description: "no longer eligible")
        sut.isEligiblePublisher
            .first(where: { !$0 })
            .sink { _ in notEligibleExpectation.fulfill() }
            .store(in: &cancellables)

        decider.offer = nil
        offerChanges.send()

        await fulfillment(of: [notEligibleExpectation], timeout: 1)
    }

    // MARK: - Visible offer

    func testWhenNotShown_ThenNoOfferIsVisible() {
        let sut = makeSUT(offer: installOffer)
        sut.visibleOfferPublisher
            .sink { [unowned self] in visibleOffers.append($0) }
            .store(in: &cancellables)

        XCTAssertEqual(visibleOffers, [nil])
    }

    func testWhenShown_ThenTheOfferIsVisible() async {
        let sut = makeSUT(offer: installOffer)

        let task = await startShowing(sut)

        XCTAssertEqual(visibleOffers, [nil, installOffer])
        sut.hide()
        _ = await task.value
    }

    func testWhenTheOfferChangesWhileShown_ThenTheNewOfferIsVisible() async {
        let sut = makeSUT(offer: .discover)
        let task = await startShowing(sut)

        decider.offer = installOffer
        sut.refreshOffer()

        XCTAssertEqual(visibleOffers, [nil, .discover, installOffer])
        sut.hide()
        _ = await task.value
    }

    func testWhenTheOfferGoesAwayWhileShown_ThenNothingIsVisible() async {
        let sut = makeSUT(offer: .discover)
        let task = await startShowing(sut)

        decider.offer = nil
        sut.refreshOffer()

        XCTAssertEqual(visibleOffers, [nil, .discover, nil])
        sut.hide()
        _ = await task.value
    }

    // MARK: - Resolution

    func testWhenDismissed_ThenThePromoIsIgnoredForGood() async {
        let sut = makeSUT(offer: installOffer)
        let task = await startShowing(sut)

        sut.dismiss()

        let result = await task.value
        XCTAssertEqual(result, .ignored())
        XCTAssertEqual(visibleOffers, [nil, installOffer, nil])
    }

    func testWhenAnotherPromoIsDismissed_ThenThisOneKeepsShowing() async {
        let sut = makeSUT(offer: installOffer)
        let other = makeSUT(offer: installOffer)
        let task = await startShowing(sut)
        let otherTask = await startShowing(other, recordsVisibleOffers: false)

        other.dismiss()

        let otherResult = await otherTask.value
        XCTAssertEqual(otherResult, .ignored())
        XCTAssertEqual(visibleOffers, [nil, installOffer])
        sut.hide()
        _ = await task.value
    }

    func testWhenHiddenTwice_ThenThePromoResolvesOnceWithNoChange() async {
        let sut = makeSUT(offer: .discover)
        let task = await startShowing(sut)

        sut.hide()
        sut.hide()

        let result = await task.value
        XCTAssertEqual(result, .noChange)
        XCTAssertEqual(visibleOffers, [nil, .discover, nil])
    }

    func testWhenHiddenBeforeBeingShown_ThenNothingHappens() {
        let sut = makeSUT(offer: .discover)

        sut.hide()

        XCTAssertTrue(sut.isEligible)
    }
}
