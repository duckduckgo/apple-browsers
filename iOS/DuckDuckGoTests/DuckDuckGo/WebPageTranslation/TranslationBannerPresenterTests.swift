//
//  TranslationBannerPresenterTests.swift
//  DuckDuckGo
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

import UIKit
import WebPageTranslation
import XCTest
@testable import DuckDuckGo

@MainActor
final class TranslationBannerPresenterTests: XCTestCase {

    private let offer = TranslationOffer(source: "es", target: "en", pairID: "es-en", downloadBytes: 0)
    private var host: UIViewController!
    private let addressBar = UIView()

    override func setUp() async throws {
        host = UIViewController()
        host.loadViewIfNeeded()
        host.view.addSubview(addressBar)
    }

    func testPresentAddsBanner() {
        let presenter = makePresenter()
        presenter.present(offer, in: host, nextTo: addressBar)
        XCTAssertTrue(presenter.isPresented)
    }

    func testAutoDismissesAfterDelay() async throws {
        let presenter = makePresenter(autoDismissDelay: 0.1, isVoiceOverRunning: false)
        presenter.present(offer, in: host, nextTo: addressBar)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(presenter.isPresented)
    }

    func testOfferTimeoutReportsTheDismissal() async throws {
        let presenter = makePresenter(autoDismissDelay: 0.1, isVoiceOverRunning: false)
        var reasons: [WebPageTranslationPixel.DismissReason] = []
        presenter.onOfferDismissed = { reasons.append($0) }
        presenter.present(offer, in: host, nextTo: addressBar)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(reasons, [.timeout])
    }

    func testDismissingFromCodeOrAfterTranslatingReportsNothing() async throws {
        let presenter = makePresenter(translatedDismissDelay: 0.1)
        var reasons: [WebPageTranslationPixel.DismissReason] = []
        presenter.onOfferDismissed = { reasons.append($0) }
        presenter.present(offer, in: host, nextTo: addressBar)
        presenter.dismiss(animated: false)
        presenter.present(offer, state: .translating(0.9), in: host, nextTo: addressBar)
        presenter.update(.translated)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(reasons, [])
    }

    func testDoesNotAutoDismissWithVoiceOver() async throws {
        let presenter = makePresenter(autoDismissDelay: 0.1, isVoiceOverRunning: true)
        presenter.present(offer, in: host, nextTo: addressBar)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(presenter.isPresented)
    }

    func testDismissRemovesBanner() {
        let presenter = makePresenter()
        presenter.present(offer, in: host, nextTo: addressBar)
        presenter.dismiss(animated: false)
        XCTAssertFalse(presenter.isPresented)
    }

    func testPresentInProgressStateDoesNotAutoDismiss() async throws {
        let presenter = makePresenter(autoDismissDelay: 0.1, translatedDismissDelay: 0.1)
        presenter.present(offer, state: .translating(0), in: host, nextTo: addressBar)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(presenter.isPresented)
    }

    func testUpdateChangesStateInPlace() {
        let presenter = makePresenter()
        presenter.present(offer, in: host, nextTo: addressBar)
        presenter.update(.translating(0.5))
        XCTAssertEqual(presenter.state, .translating(0.5))
        XCTAssertTrue(presenter.isPresented)
    }

    func testUpdateCancelsTheOfferTimeout() async throws {
        let presenter = makePresenter(autoDismissDelay: 0.1)
        presenter.present(offer, in: host, nextTo: addressBar)
        presenter.update(.downloading(0))
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(presenter.isPresented)
    }

    func testTranslatedAutoDismisses() async throws {
        let presenter = makePresenter(translatedDismissDelay: 0.1)
        presenter.present(offer, state: .translating(0.9), in: host, nextTo: addressBar)
        presenter.update(.translated)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(presenter.isPresented)
    }

    func testTranslatedAutoDismissesWithVoiceOver() async throws {
        let presenter = makePresenter(translatedDismissDelay: 0.1, isVoiceOverRunning: true)
        presenter.present(offer, state: .translating(0.9), in: host, nextTo: addressBar)
        presenter.update(.translated)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(presenter.isPresented)
    }

    func testUpdateAfterDismissDoesNothing() {
        let presenter = makePresenter()
        presenter.present(offer, state: .translating(0.1), in: host, nextTo: addressBar)
        presenter.dismiss(animated: false)
        presenter.update(.translating(0.2))
        XCTAssertFalse(presenter.isPresented)
        XCTAssertNil(presenter.state)
    }

    func testProgressMapsToState() {
        XCTAssertEqual(TranslationBannerState(.downloading(0.3)), .downloading(0.3))
        XCTAssertEqual(TranslationBannerState(.translating(0.6)), .translating(0.6))
    }

    func testFinishedStateClosesUnlessFullyTranslated() {
        XCTAssertEqual(TranslationBannerState.finished(.fullyTranslated), .translated)
        XCTAssertNil(TranslationBannerState.finished(.partiallyTranslated))
        XCTAssertNil(TranslationBannerState.finished(.idle))
    }

    private func makePresenter(autoDismissDelay: TimeInterval = 5,
                               translatedDismissDelay: TimeInterval = 1,
                               isVoiceOverRunning: Bool = false) -> TranslationBannerPresenter {
        TranslationBannerPresenter(appSettings: AppSettingsMock(),
                                   autoDismissDelay: autoDismissDelay,
                                   translatedDismissDelay: translatedDismissDelay,
                                   isVoiceOverRunning: { isVoiceOverRunning })
    }
}
