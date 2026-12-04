//
//  WebPageTranslationPixelTests.swift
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

import Foundation
@_spi(Testing) import PixelKit
import Testing
@testable import DuckDuckGo

@Suite
struct WebPageTranslationPixelTests {

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func usageNames() {
        #expect(WebPageTranslationPixel.bannerShown(pair: "es-en").name == "page-translation_offer_banner-shown")
        #expect(WebPageTranslationPixel.notOffered(reason: .missingLanguage, sourceLanguage: "pl").name == "page-translation_offer_not-offered")
        #expect(WebPageTranslationPixel.translateStarted(entry: .menu, pair: "es-en", downloaded: false).name == "page-translation_translate_started")
        #expect(WebPageTranslationPixel.downloadSheetShown(pair: "es-en").name == "page-translation_download-sheet_shown")
        #expect(WebPageTranslationPixel.downloadSheetConfirmed(pair: "es-en").name == "page-translation_download-sheet_confirmed")
        #expect(WebPageTranslationPixel.showOriginal.name == "page-translation_show-original")
        #expect(WebPageTranslationPixel.askToggled(enabled: true).name == "page-translation_settings_ask-toggled")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func usageParameters() {
        #expect(WebPageTranslationPixel.bannerShown(pair: "es-en").parameters == ["pair": "es-en"])
        #expect(WebPageTranslationPixel.notOffered(reason: .missingLanguage, sourceLanguage: "pl").parameters
                == ["reason": "missing-language", "source_language": "pl"])
        #expect(WebPageTranslationPixel.notOffered(reason: .unreliable, sourceLanguage: nil).parameters == ["reason": "unreliable"])
        #expect(WebPageTranslationPixel.translateStarted(entry: .retry, pair: "es-en", downloaded: true).parameters
                == ["entry": "retry", "pair": "es-en", "downloaded": "yes"])
        #expect(WebPageTranslationPixel.translateStarted(entry: .banner, pair: "es-en", downloaded: false).parameters?["downloaded"] == "no")
        #expect(WebPageTranslationPixel.askToggled(enabled: false).parameters == ["enabled": "false"])
        #expect(WebPageTranslationPixel.showOriginal.parameters == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func usagePixelsAreDailyAndCount() {
        #expect(WebPageTranslationPixel.showOriginal.frequency == .dailyAndCount)
        #expect(WebPageTranslationPixel.bannerShown(pair: "es-en").frequency == .dailyAndCount)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func bucketEdges() {
        let bounds: [(Double, String)] = [(1, "<1s"), (2, "1-2s")]
        #expect(WebPageTranslationPixel.bucket(0.99, below: bounds, otherwise: ">2s") == "<1s")
        #expect(WebPageTranslationPixel.bucket(1, below: bounds, otherwise: ">2s") == "1-2s")
        #expect(WebPageTranslationPixel.bucket(2, below: bounds, otherwise: ">2s") == ">2s")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func firesThroughFiringResolvedAtFireTime() {
        var firing: PixelKitMock?
        let instrumentation = WebPageTranslationInstrumentation(pixelFiring: { firing })
        firing = PixelKitMock()
        instrumentation.showOriginal()
        #expect(firing?.actualFireCalls.map(\.pixel.name) == ["page-translation_show-original"])
        #expect(firing?.actualFireCalls.map(\.frequency) == [.dailyAndCount])
    }
}

/// Records what translation measured, as the pixel it would fire.
final class WebPageTranslationInstrumentationSpy: WebPageTranslationInstrumenting {

    private(set) var pixels: [WebPageTranslationPixel] = []

    var names: [String] { pixels.map(\.name) }

    func bannerShown(pair: String) { pixels.append(.bannerShown(pair: pair)) }
    func notOffered(reason: WebPageTranslationPixel.NotOfferedReason, sourceLanguage: String?) {
        pixels.append(.notOffered(reason: reason, sourceLanguage: sourceLanguage))
    }
    func translateStarted(entry: WebPageTranslationPixel.Entry, pair: String, downloaded: Bool) {
        pixels.append(.translateStarted(entry: entry, pair: pair, downloaded: downloaded))
    }
    func downloadSheetShown(pair: String) { pixels.append(.downloadSheetShown(pair: pair)) }
    func downloadSheetConfirmed(pair: String) { pixels.append(.downloadSheetConfirmed(pair: pair)) }
    func showOriginal() { pixels.append(.showOriginal) }
    func askToggled(enabled: Bool) { pixels.append(.askToggled(enabled: enabled)) }
}
