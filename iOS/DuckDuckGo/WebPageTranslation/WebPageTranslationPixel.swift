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
import WebPageTranslation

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

    // Errors. PixelKit adds the error's code and domain, and its underlying error's.
    case translationFailed(stage: PageTranslationEvent.Stage, partial: Bool, pair: String, error: Error)
    case downloadFailed(reason: PageTranslationEvent.DownloadFailureReason, pair: String, error: Error)
    case setupFailed(component: PageTranslationEvent.Component, error: Error)
    case languageDetectionFailed(error: Error)
    case manifestUnavailable(reason: PageTranslationEvent.ManifestProblem, error: Error?)

    // Performance, one per translation. Times are bucketed around the 2s viewport and 5s full-page targets.
    case downloadCompleted(pair: String, duration: TimeInterval)
    case viewportTranslated(pair: String, duration: TimeInterval, coldEngine: Bool, units: Int)
    case pageTranslated(pair: String, duration: TimeInterval, coldEngine: Bool, units: Int, written: Int)

    /// The pixel for what the package reported.
    init(_ event: PageTranslationEvent) {
        switch event {
        case .translationFailed(let stage, let partial, let pairID, let error):
            self = .translationFailed(stage: stage, partial: partial, pair: pairID, error: error)
        case .downloadFailed(let pairID, let reason, let error):
            self = .downloadFailed(reason: reason, pair: pairID, error: error)
        case .setupFailed(let component, let error):
            self = .setupFailed(component: component, error: error)
        case .languageDetectionFailed(let error):
            self = .languageDetectionFailed(error: error)
        case .manifestUnavailable(let reason, let error):
            self = .manifestUnavailable(reason: reason, error: error)
        case .downloadCompleted(let pairID, let duration):
            self = .downloadCompleted(pair: pairID, duration: duration)
        case .viewportTranslated(let pairID, let duration, let coldEngine, let units):
            self = .viewportTranslated(pair: pairID, duration: duration, coldEngine: coldEngine, units: units)
        case .pageTranslated(let pairID, let duration, let coldEngine, let units, let written):
            self = .pageTranslated(pair: pairID, duration: duration, coldEngine: coldEngine, units: units, written: written)
        }
    }

    var name: String {
        switch self {
        case .bannerShown: return "page-translation_offer_banner-shown"
        case .notOffered: return "page-translation_offer_not-offered"
        case .translateStarted: return "page-translation_translate_started"
        case .downloadSheetShown: return "page-translation_download-sheet_shown"
        case .downloadSheetConfirmed: return "page-translation_download-sheet_confirmed"
        case .showOriginal: return "page-translation_show-original"
        case .askToggled: return "page-translation_settings_ask-toggled"
        case .translationFailed: return "page-translation_translation_failed"
        case .downloadFailed: return "page-translation_download_failed"
        case .setupFailed: return "page-translation_setup_failed"
        case .languageDetectionFailed: return "page-translation_language-detection_failed"
        case .manifestUnavailable: return "page-translation_manifest_unavailable"
        case .downloadCompleted: return "page-translation_download_completed"
        case .viewportTranslated: return "page-translation_viewport_translated"
        case .pageTranslated: return "page-translation_page_translated"
        }
    }

    var frequency: PixelKit.Frequency {
        switch self {
        // Reported on every page load while there's no list, so only whether a device had none that day counts.
        case .manifestUnavailable: return .daily
        // One sample per translation, so every run counts toward the timings.
        case .downloadCompleted, .viewportTranslated, .pageTranslated: return .standard
        default: return .dailyAndCount
        }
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
            return [Parameter.entry: entry.rawValue, Parameter.pair: pair, Parameter.downloaded: String(downloaded)]
        case .showOriginal, .languageDetectionFailed:
            return nil
        case .askToggled(let enabled):
            return [Parameter.enabled: String(enabled)]
        case .translationFailed(let stage, let partial, let pair, _):
            return [Parameter.stage: stage.rawValue, Parameter.partial: String(partial), Parameter.pair: pair]
        case .downloadFailed(let reason, let pair, _):
            return [Parameter.reason: reason.rawValue, Parameter.pair: pair]
        case .setupFailed(let component, _):
            return [Parameter.component: component.rawValue]
        case .manifestUnavailable(let reason, _):
            return [Parameter.reason: reason.rawValue]
        case .downloadCompleted(let pair, let duration):
            return [Parameter.pair: pair,
                    Parameter.duration: Self.bucket(duration, below: [(2, "<2s"), (5, "2-5s"), (10, "5-10s"), (30, "10-30s"), (60, "30-60s")],
                                                    otherwise: ">60s")]
        case .viewportTranslated(let pair, let duration, let coldEngine, let units):
            return [Parameter.pair: pair,
                    Parameter.duration: Self.bucket(duration, below: [(1, "<1s"), (2, "1-2s"), (3, "2-3s"), (5, "3-5s"), (10, "5-10s")],
                                                    otherwise: ">10s"),
                    Parameter.engine: coldEngine ? "cold" : "warm",
                    Parameter.units: Self.unitsBucket(units)]
        case .pageTranslated(let pair, let duration, let coldEngine, let units, let written):
            return [Parameter.pair: pair,
                    Parameter.duration: Self.bucket(duration, below: [(5, "<5s"), (10, "5-10s"), (20, "10-20s"), (30, "20-30s"), (60, "30-60s")],
                                                    otherwise: ">60s"),
                    Parameter.engine: coldEngine ? "cold" : "warm",
                    Parameter.units: Self.unitsBucket(units),
                    Parameter.coverage: written >= units ? "100%" : Double(written) >= Double(units) * 0.9 ? "90-99%" : "<90%"]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    /// The label of the first bound `value` is under, else `otherwise`. Bounds go from lowest to highest.
    private static func bucket(_ value: Double, below bounds: [(Double, String)], otherwise: String) -> String {
        bounds.first { value < $0.0 }?.1 ?? otherwise
    }

    private static func unitsBucket(_ units: Int) -> String {
        bucket(Double(units), below: [(100, "<100"), (500, "100-500"), (2000, "500-2000")], otherwise: ">2000")
    }

    private enum Parameter {
        static let pair = "pair"
        static let reason = "reason"
        static let sourceLanguage = "source_language"
        static let entry = "entry"
        static let downloaded = "downloaded"
        static let enabled = "enabled"
        static let stage = "stage"
        static let partial = "partial"
        static let component = "component"
        static let duration = "duration"
        static let engine = "engine"
        static let units = "units"
        static let coverage = "coverage"
    }
}
