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
import WebPageTranslation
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
                == ["entry": "retry", "pair": "es-en", "downloaded": "true"])
        #expect(WebPageTranslationPixel.translateStarted(entry: .banner, pair: "es-en", downloaded: false).parameters?["downloaded"] == "false")
        #expect(WebPageTranslationPixel.askToggled(enabled: false).parameters == ["enabled": "false"])
        #expect(WebPageTranslationPixel.showOriginal.parameters == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func errorPixelsFromEvents() {
        let error = NSError(domain: "test", code: 7)
        let failed = WebPageTranslationPixel(.translationFailed(stage: .apply, partial: true, pairID: "es-en", error: error))
        #expect(failed.name == "page-translation_translation_failed")
        #expect(failed.parameters == ["stage": "apply", "partial": "true", "pair": "es-en"])
        #expect(failed.error == error)

        let download = WebPageTranslationPixel(.downloadFailed(pairID: "es-en", reason: .offline, error: error))
        #expect(download.name == "page-translation_download_failed")
        #expect(download.parameters == ["reason": "offline", "pair": "es-en"])

        let setup = WebPageTranslationPixel(.setupFailed(.modelStore, error: error))
        #expect(setup.name == "page-translation_setup_failed")
        #expect(setup.parameters == ["component": "model-store"])

        let detection = WebPageTranslationPixel(.languageDetectionFailed(error: error))
        #expect(detection.name == "page-translation_language-detection_failed")
        #expect(detection.parameters == nil)

        let manifest = WebPageTranslationPixel(.manifestUnavailable(.fetch, error: nil))
        #expect(manifest.name == "page-translation_manifest_unavailable")
        #expect(manifest.parameters == ["reason": "fetch"])
        #expect(manifest.error == nil)
        #expect(manifest.frequency == .daily)
        #expect(failed.frequency == .dailyAndCount)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func performancePixelsFromEvents() {
        let download = WebPageTranslationPixel(.downloadCompleted(pairID: "es-en", duration: 12))
        #expect(download.name == "page-translation_download_completed")
        #expect(download.parameters == ["pair": "es-en", "duration": "10-30"])

        let viewport = WebPageTranslationPixel(.viewportTranslated(pairID: "es-en", duration: 1.5, coldEngine: true, units: 120))
        #expect(viewport.name == "page-translation_viewport_translated")
        #expect(viewport.parameters == ["pair": "es-en", "duration": "1-2", "engine": "cold", "units": "100-500"])

        let page = WebPageTranslationPixel(.pageTranslated(pairID: "es-en", duration: 25, coldEngine: false, units: 2500, written: 2400))
        #expect(page.name == "page-translation_page_translated")
        #expect(page.parameters == ["pair": "es-en", "duration": "20-30", "engine": "warm", "units": "2000+", "coverage": "90-100"])

        #expect(page.frequency == .standard)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func bucketsKeepTheSLOEdges() {
        func viewport(_ seconds: TimeInterval) -> String? {
            WebPageTranslationPixel(.viewportTranslated(pairID: "es-en", duration: seconds, coldEngine: false, units: 1)).parameters?["duration"]
        }
        func page(_ seconds: TimeInterval, written: Int = 100) -> [String: String]? {
            WebPageTranslationPixel(.pageTranslated(pairID: "es-en", duration: seconds, coldEngine: false, units: 100, written: written)).parameters
        }
        #expect(viewport(0) == "0-1")
        #expect(viewport(1.99) == "1-2")
        #expect(viewport(2) == "2-3")
        #expect(viewport(10) == "10+")
        #expect(page(4.99)?["duration"] == "0-5")
        #expect(page(60)?["duration"] == "60+")
        #expect(page(1)?["coverage"] == "100")
        #expect(page(1, written: 99)?["coverage"] == "90-100")
        #expect(page(1, written: 89)?["coverage"] == "0-90")
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func extraPixels() {
        let error = NSError(domain: "test", code: 7)
        let dismissed = WebPageTranslationPixel.offerBannerDismissed(reason: .swipe)
        #expect(dismissed.name == "page-translation_offer_banner-dismissed")
        #expect(dismissed.parameters == ["reason": "swipe"])
        #expect(WebPageTranslationPixel.packDeleted(pair: "es-en").name == "page-translation_settings_pack-deleted")
        #expect(WebPageTranslationPixel.packDeleteUndone(pair: "es-en").parameters == ["pair": "es-en"])
        #expect(WebPageTranslationPixel.translated.name == "page-translation_translated_u")
        #expect(WebPageTranslationPixel.translated.frequency == .uniqueByName)

        let loaded = WebPageTranslationPixel(.modelLoaded(pairID: "es-en", duration: 0.3))
        #expect(loaded.name == "page-translation_model_loaded")
        #expect(loaded.parameters == ["pair": "es-en", "duration_ms": "250-500"])
        #expect(loaded.frequency == .standard)

        let manifestDelete = WebPageTranslationPixel(.modelDeleteFailed(pairID: "es-en", error: error))
        #expect(manifestDelete.name == "page-translation_model-delete_failed")
        #expect(manifestDelete.parameters == ["source": "manifest", "pair": "es-en"])
        #expect(WebPageTranslationPixel.modelDeleteFailed(source: .settings, pair: "es-en", error: error).parameters
                == ["source": "settings", "pair": "es-en"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func reportFiresTheEventsPixel() {
        let firing = PixelKitMock()
        let instrumentation = WebPageTranslationInstrumentation(pixelFiring: { firing })
        instrumentation.report(.languageDetectionFailed(error: NSError(domain: "test", code: 1)))
        #expect(firing.actualFireCalls.map(\.pixel.name) == ["page-translation_language-detection_failed"])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func firesThroughFiringResolvedAtFireTime() {
        final class Box: @unchecked Sendable { var firing: PixelKitMock? }
        let box = Box()
        let instrumentation = WebPageTranslationInstrumentation(pixelFiring: { box.firing })
        box.firing = PixelKitMock()
        instrumentation.fire(.showOriginal)
        #expect(box.firing?.actualFireCalls.map(\.pixel.name) == ["page-translation_show-original"])
        #expect(box.firing?.actualFireCalls.map(\.frequency) == [.dailyAndCount])
    }
}

/// Records what translation measured, as the pixel it would fire.
final class WebPageTranslationInstrumentationSpy: WebPageTranslationInstrumenting, @unchecked Sendable {

    private(set) var pixels: [WebPageTranslationPixel] = []

    var names: [String] { pixels.map(\.name) }

    func fire(_ pixel: WebPageTranslationPixel) { pixels.append(pixel) }
    func report(_ event: PageTranslationEvent) { pixels.append(WebPageTranslationPixel(event)) }
}
