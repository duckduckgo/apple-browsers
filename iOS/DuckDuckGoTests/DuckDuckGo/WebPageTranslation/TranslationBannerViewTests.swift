//
//  TranslationBannerViewTests.swift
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

import WebPageTranslation
import XCTest
@testable import DuckDuckGo

final class TranslationBannerViewTests: XCTestCase {

    func testSubtitleUsesLocalizedNames() {
        let subtitle = TranslationBannerView.subtitle(for: TranslationOffer(source: "es", target: "en", pairID: "es-en", downloadBytes: 0),
                                                      locale: Locale(identifier: "en_US"))
        XCTAssertEqual(subtitle, "Spanish → English")
    }

    func testSubtitleFallsBackToTheCodeForAnUnknownLanguage() {
        let subtitle = TranslationBannerView.subtitle(for: TranslationOffer(source: "xx", target: "en", pairID: "xx-en", downloadBytes: 0),
                                                      locale: Locale(identifier: "en_US"))
        XCTAssertEqual(subtitle, "xx → English")
    }

    private let offer = TranslationOffer(source: "es", target: "en", pairID: "es-en", downloadBytes: 23_000_000)
    private let locale = Locale(identifier: "en_US")

    func testOfferText() {
        let text = TranslationBannerView.text(for: .offer, offer: offer, locale: locale)
        XCTAssertEqual(text.title, "Translate this page?")
        XCTAssertEqual(text.subtitle, "Spanish → English")
    }

    func testDownloadingText() {
        let text = TranslationBannerView.text(for: .downloading(0.3), offer: offer, locale: locale)
        XCTAssertEqual(text.title, "Downloading Language Pack…")
        XCTAssertEqual(text.subtitle, "Spanish → English, 23 MB")
    }

    func testTranslatingText() {
        let text = TranslationBannerView.text(for: .translating(0.5), offer: offer, locale: locale)
        XCTAssertEqual(text.title, "Translating page…")
        XCTAssertEqual(text.subtitle, "Spanish → English")
    }

    func testTranslatedText() {
        let text = TranslationBannerView.text(for: .translated, offer: offer, locale: locale)
        XCTAssertEqual(text.title, "Page translated")
        XCTAssertEqual(text.subtitle, "Spanish → English")
    }
}
