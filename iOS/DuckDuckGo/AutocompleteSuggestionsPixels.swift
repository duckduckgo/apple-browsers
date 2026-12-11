//
//  AutocompleteSuggestionsPixels.swift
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

import AppStatistics
import AppTelemetry
import PixelKit
import Suggestions

/// Fires the `m_autocomplete_display_*` / `m_autocomplete_click_*` telemetry for the UTI search
/// suggestions, reusing the pixel names the legacy tray fired so the dashboard stays continuous.
struct AutocompleteSuggestionsPixels {

    private let pixelFiring: (any PixelKitFiring)?

    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    /// Fires one pixel per local suggestion category present. Call once when a suggestions session
    /// ends, over the results last shown to the user (matches legacy `viewWillDisappear` semantics).
    func fireDisplayPixels(for suggestions: [Suggestion]) {
        var bookmark = false
        var favorite = false
        var history = false
        var openTab = false

        for suggestion in suggestions {
            switch suggestion {
            case .bookmark(_, _, isFavorite: let isFavorite, _):
                if isFavorite { favorite = true } else { bookmark = true }
            case .historyEntry:
                history = true
            case .openTab:
                openTab = true
            default:
                break
            }
        }

        if bookmark { pixelFiring?.fire(Pixel.Event.autocompleteDisplayedLocalBookmark) }
        if favorite { pixelFiring?.fire(Pixel.Event.autocompleteDisplayedLocalFavorite) }
        if history { pixelFiring?.fire(Pixel.Event.autocompleteDisplayedLocalHistory) }
        if openTab { pixelFiring?.fire(Pixel.Event.autocompleteDisplayedOpenedTab) }
    }

    /// The single entry point hosts should use for a tapped suggestion: fires the standard click
    /// pixel plus, for `.askAIChat`, its daily pixel — so no surface can fire a partial set.
    func fireClickPixels(for suggestion: Suggestion,
                         isExperimentalAIChatExperience: @autoclosure () -> Bool,
                         aiChatDiscoveryParameters: @autoclosure () -> [String: String],
                         resubmitOfPrompt: CrossModeResubmitDetector.DelayBucket? = nil) {
        fireClickPixel(for: suggestion, resubmitOfPrompt: resubmitOfPrompt)
        guard case .askAIChat = suggestion else { return }
        fireAskAIChatClickPixel(isExperimentalExperience: isExperimentalAIChatExperience(),
                                additionalParameters: aiChatDiscoveryParameters())
    }

    /// Fires the click pixel matching a tapped suggestion. `.askAIChat` is a daily pixel with
    /// feature-discovery params, so it's fired separately via `fireAskAIChatClickPixel`.
    func fireClickPixel(for suggestion: Suggestion, resubmitOfPrompt: CrossModeResubmitDetector.DelayBucket? = nil) {
        var parameters: [String: String] = [:]
        parameters[UnifiedToggleInputCoordinatorPixelHelper.resubmitOfPromptKey] = resubmitOfPrompt?.rawValue
        switch suggestion {
        case .bookmark(_, _, let isFavorite, _):
            pixelFiring?.fire(isFavorite ? Pixel.Event.autocompleteClickFavorite : .autocompleteClickBookmark)
        case .historyEntry(_, let url, _):
            pixelFiring?.fire(url.isDuckDuckGoSearch ? Pixel.Event.autocompleteClickSearchHistory : .autocompleteClickSiteHistory,
                              options: .parameters(parameters))
        case .phrase:
            pixelFiring?.fire(Pixel.Event.autocompleteClickPhrase, options: .parameters(parameters))
        case .website:
            pixelFiring?.fire(Pixel.Event.autocompleteClickWebsite)
        case .openTab:
            pixelFiring?.fire(Pixel.Event.autocompleteClickOpenTab)
        default:
            break
        }
    }

    /// The Duck.ai-mode suggestions came on screen with rows: the denominator for their click pixels.
    func fireDuckAIShownPixel() {
        pixelFiring?.fire(DuckAISuggestionsShownPixel(), frequency: .dailyAndCount)
    }

    /// A website, bookmark, history or open-tab row picked from the Duck.ai-mode suggestions.
    func fireDuckAIClickPixel(for suggestion: Suggestion) {
        switch suggestion {
        case .website:
            pixelFiring?.fire(Pixel.Event.autocompleteDuckAIClickWebsite)
        case .bookmark(_, _, let isFavorite, _):
            pixelFiring?.fire(isFavorite ? Pixel.Event.autocompleteDuckAIClickFavorite : .autocompleteDuckAIClickBookmark)
        case .historyEntry(_, let url, _):
            pixelFiring?.fire(url.isDuckDuckGoSearch ? Pixel.Event.autocompleteDuckAIClickHistorySearch : .autocompleteDuckAIClickHistorySite)
        case .openTab:
            pixelFiring?.fire(Pixel.Event.autocompleteDuckAIClickSwitchToTab)
        case .phrase, .internalPage, .unknown, .askAIChat:
            break
        }
    }

    /// The experimental/legacy split and feature-discovery params are resolved by the caller, which
    /// owns those dependencies.
    func fireAskAIChatClickPixel(isExperimentalExperience: Bool, additionalParameters params: [String: String]) {
        let pixel: Pixel.Event = isExperimentalExperience ? .autocompleteAskAIChatExperimentalExperience : .autocompleteAskAIChatLegacyExperience
        pixelFiring?.fire(pixel, frequency: .dailyAndCount, options: .parameters(params))
    }
}

struct DuckAISuggestionsShownPixel: PixelKit.Event {
    var name: String { "autocomplete_duckai_shown" }
    var parameters: [String: String]? { nil }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}

extension Suggestion {
    /// The text a tapped suggestion searches for, or nil when it opens a page instead.
    var searchQueryText: String? {
        switch self {
        case .phrase(let phrase): return phrase
        case .historyEntry(_, let url, _): return url.isDuckDuckGoSearch ? url.searchQuery : nil
        default: return nil
        }
    }
}
