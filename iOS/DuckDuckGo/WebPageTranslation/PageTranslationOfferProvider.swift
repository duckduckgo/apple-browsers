//
//  PageTranslationOfferProvider.swift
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

import AIChat
import AppStatistics
import Foundation
import os.log
import WebKit
import WebPageTranslation

/// A translation offer for one page: the banner shows it, or only the menu does.
struct PageTranslationOffer: Equatable {
    let offer: TranslationOffer
    let showsBanner: Bool
    let url: URL
}

/// Decides what translation to offer for a loaded page: reads a text sample, detects its language
/// and applies the offer rules. One instance is shared by all tabs.
@MainActor
final class PageTranslationOfferProvider {

    private let detector: PageLanguageDetector
    private let manifest: () -> TranslationManifest?
    private let capability: WebPageTranslationCapable
    private let settings: WebPageTranslationSettings
    private let deviceLanguages: () -> [String]
    private let asksToTranslate: () -> Bool
    /// Shared with the tabs, which report what the user does with an offer.
    let instrumentation: WebPageTranslationInstrumenting

    init(detector: PageLanguageDetector,
         manifest: @escaping () -> TranslationManifest?,
         capability: WebPageTranslationCapable,
         settings: WebPageTranslationSettings,
         deviceLanguages: @escaping () -> [String] = { Locale.preferredLanguages },
         asksToTranslate: @escaping () -> Bool = { true },
         instrumentation: WebPageTranslationInstrumenting = WebPageTranslationInstrumentation()) {
        self.detector = detector
        self.manifest = manifest
        self.capability = capability
        self.settings = settings
        self.deviceLanguages = deviceLanguages
        self.asksToTranslate = asksToTranslate
        self.instrumentation = instrumentation
    }

    /// Read live, so turning the flag off remotely stops detection on the next page load.
    var isEnabled: Bool {
        capability.isWebPageTranslationEnabled
    }

    /// Web pages only: not DuckDuckGo search results, Duck.ai or internal pages.
    static func isEligible(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        return !url.isDuckDuckGoSearch && !url.isDuckAIURL
    }

    /// Reads the page's text sample in an isolated content world, so the page can't see or tamper with it.
    func decision(in webView: WKWebView) async -> TranslationOfferDecision? {
        guard isEnabled, settings.isEnabled(forDomain: webView.url?.host) else {
            return nil
        }

        guard let sample = await sample(in: webView) else {
            return nil
        }
        return await decision(forSample: sample)
    }

    /// The language the page reads in now, without the offer rules or their pixels; nil when it's unclear.
    func pageLanguage(in webView: WKWebView) async -> String? {
        guard let sample = await sample(in: webView) else {
            return nil
        }
        return await detector.detectLanguage(of: sample)
    }

    private func sample(in webView: WKWebView) async -> String? {
        let script = "(() => (document.body?.innerText ?? '').slice(0, \(settings.sampleLength)))()"
        do {
            return try await webView.evaluateJavaScript(script, contentWorld: .defaultClient) as? String ?? ""
        } catch {
            Logger.webPageTranslation.error("Reading the page sample failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The page's offer, banner or menu-only; nil when there's none.
    /// With "Ask to Translate Pages" off, a banner offer is shown in the menu only.
    func offer(in webView: WKWebView) async -> PageTranslationOffer? {
        guard let url = webView.url else { return nil }
        switch await decision(in: webView) {
        case .banner(let offer): return PageTranslationOffer(offer: offer, showsBanner: asksToTranslate(), url: url)
        case .menuOnly(let offer): return PageTranslationOffer(offer: offer, showsBanner: false, url: url)
        case .noOffer, nil: return nil
        }
    }

    /// nil when translation is off or there's no manifest yet; otherwise the offer rules' decision.
    func decision(forSample sample: String) async -> TranslationOfferDecision? {
        guard isEnabled else {
            return nil
        }

        guard let manifest = manifest() else {
            Logger.webPageTranslation.info("Translation offer: no manifest")
            return nil
        }

        let language = await detector.detectLanguage(of: sample)
        let decision = manifest.offerDecision(detectedLanguage: language, deviceLanguages: deviceLanguages())
        Logger.webPageTranslation.info("Translation offer: \(String(describing: decision), privacy: .public)")
        switch decision {
        case .noOffer(.missingLanguage):
            instrumentation.fire(.notOffered(reason: .missingLanguage, sourceLanguage: language))
        case .noOffer(.unreliable):
            instrumentation.fire(.notOffered(reason: .unreliable, sourceLanguage: nil))
        case .banner, .menuOnly, .noOffer(.firstDeviceLanguage):
            break
        }
        return decision
    }
}
