//
//  WebPageTranslationPixel.swift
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

/// Pixels for on-device web page translation. Languages go out only as the manifest's codes, never with the page.
enum WebPageTranslationPixel: PixelKit.Event {

    enum Entry: String {
        case banner
        case menu
        /// The Retry button on the download-failed toast.
        case retry
    }

    enum NotOfferedReason: String {
        case missingLanguage = "missing-language"
        case unreliable
    }

    case bannerShown(pair: String)
    /// A page in a language we have no pair for, or one CLD2 couldn't tell; a page in the user's first language isn't counted.
    case notOffered(reason: NotOfferedReason, sourceLanguage: String?)
    case translateStarted(entry: Entry, pair: String, downloaded: Bool)
    case downloadSheetShown(pair: String)
    case downloadSheetConfirmed(pair: String)
    case showOriginal
    case askToggled(enabled: Bool)

    var name: String {
        switch self {
        case .bannerShown: return "page-translation_offer_banner-shown"
        case .notOffered: return "page-translation_offer_not-offered"
        case .translateStarted: return "page-translation_translate_started"
        case .downloadSheetShown: return "page-translation_download-sheet_shown"
        case .downloadSheetConfirmed: return "page-translation_download-sheet_confirmed"
        case .showOriginal: return "page-translation_show-original"
        case .askToggled: return "page-translation_settings_ask-toggled"
        }
    }

    var frequency: PixelKit.Frequency {
        .dailyAndCount
    }

    var parameters: [String: String]? {
        switch self {
        case .bannerShown(let pair), .downloadSheetShown(let pair), .downloadSheetConfirmed(let pair):
            return [Parameter.pair: pair]
        case .notOffered(let reason, let sourceLanguage):
            var parameters = [Parameter.reason: reason.rawValue]
            parameters[Parameter.sourceLanguage] = sourceLanguage
            return parameters
        case .translateStarted(let entry, let pair, let downloaded):
            return [Parameter.entry: entry.rawValue, Parameter.pair: pair, Parameter.downloaded: downloaded ? "yes" : "no"]
        case .showOriginal:
            return nil
        case .askToggled(let enabled):
            return [Parameter.enabled: String(enabled)]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    /// The label of the first bound `value` is under, else `otherwise`. Bounds go from lowest to highest.
    static func bucket(_ value: Double, below bounds: [(Double, String)], otherwise: String) -> String {
        bounds.first { value < $0.0 }?.1 ?? otherwise
    }

    private enum Parameter {
        static let pair = "pair"
        static let reason = "reason"
        static let sourceLanguage = "source_language"
        static let entry = "entry"
        static let downloaded = "downloaded"
        static let enabled = "enabled"
    }
}
