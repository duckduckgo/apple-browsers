//
//  WebPageTranslationInstrumentation.swift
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
import PixelKit

/// What web page translation measures. One instance is shared by every tab and the settings page.
protocol WebPageTranslationInstrumenting {
    func bannerShown(pair: String)
    func notOffered(reason: WebPageTranslationPixel.NotOfferedReason, sourceLanguage: String?)
    func translateStarted(entry: WebPageTranslationPixel.Entry, pair: String, downloaded: Bool)
    func downloadSheetShown(pair: String)
    func downloadSheetConfirmed(pair: String)
    func showOriginal()
    func askToggled(enabled: Bool)
}

final class WebPageTranslationInstrumentation: WebPageTranslationInstrumenting {

    private let pixelFiring: () -> PixelFiring?

    /// - Parameter pixelFiring: resolved at fire time, since translation models are set up at launch,
    ///   possibly before `PixelKit.setUp`.
    init(pixelFiring: @escaping () -> PixelFiring? = { PixelKit.shared }) {
        self.pixelFiring = pixelFiring
    }

    func bannerShown(pair: String) {
        fire(.bannerShown(pair: pair))
    }

    func notOffered(reason: WebPageTranslationPixel.NotOfferedReason, sourceLanguage: String?) {
        fire(.notOffered(reason: reason, sourceLanguage: sourceLanguage))
    }

    func translateStarted(entry: WebPageTranslationPixel.Entry, pair: String, downloaded: Bool) {
        fire(.translateStarted(entry: entry, pair: pair, downloaded: downloaded))
    }

    func downloadSheetShown(pair: String) {
        fire(.downloadSheetShown(pair: pair))
    }

    func downloadSheetConfirmed(pair: String) {
        fire(.downloadSheetConfirmed(pair: pair))
    }

    func showOriginal() {
        fire(.showOriginal)
    }

    func askToggled(enabled: Bool) {
        fire(.askToggled(enabled: enabled))
    }

    private func fire(_ pixel: WebPageTranslationPixel) {
        pixelFiring()?.fire(pixel, frequency: pixel.frequency)
    }
}
