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

/// Sends web page translation's pixels. Holds no state, so any number of instances can send them.
protocol WebPageTranslationInstrumenting {
    func fire(_ pixel: WebPageTranslationPixel)
}

final class WebPageTranslationInstrumentation: WebPageTranslationInstrumenting {

    private let pixelFiring: () -> PixelFiring?

    /// - Parameter pixelFiring: resolved at fire time, since translation models are set up at launch,
    ///   possibly before `PixelKit.setUp`.
    init(pixelFiring: @escaping () -> PixelFiring? = { PixelKit.shared }) {
        self.pixelFiring = pixelFiring
    }

    func fire(_ pixel: WebPageTranslationPixel) {
        pixelFiring()?.fire(pixel, frequency: pixel.frequency)
    }
}
