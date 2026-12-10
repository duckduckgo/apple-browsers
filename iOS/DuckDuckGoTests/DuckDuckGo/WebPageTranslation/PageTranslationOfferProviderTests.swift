//
//  PageTranslationOfferProviderTests.swift
//  DuckDuckGoTests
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

import PrivacyConfigTestsUtils
import WebKit
import WebPageTranslation
import XCTest
@testable import DuckDuckGo

@MainActor
final class PageTranslationOfferProviderTests: XCTestCase {

    private static let english = """
        The weather was mild this morning, so we walked along the river before breakfast. \
        Several shops in the old town had already opened their doors. \
        We bought fresh bread and sat on a bench to watch the boats go by.
        """

    private static let french = """
        Le temps était doux ce matin, alors nous avons marché le long de la rivière avant le petit déjeuner. \
        Plusieurs boutiques de la vieille ville avaient déjà ouvert leurs portes.
        """

    func testDisabledCapabilityOffersNothing() async throws {
        let provider = try makeProvider(isEnabled: false)
        let decision = await provider.decision(forSample: Self.english)
        XCTAssertNil(decision)
    }

    func testMissingManifestOffersNothing() async throws {
        let provider = try makeProvider(manifest: nil)
        let decision = await provider.decision(forSample: Self.english)
        XCTAssertNil(decision)
    }

    func testEnglishPageForGermanUserShowsBanner() async throws {
        let provider = try makeProvider(deviceLanguages: ["de-DE"])
        let decision = await provider.decision(forSample: Self.english)
        XCTAssertEqual(decision, .banner(TranslationOffer(source: "en", target: "de", pairID: "en-de", downloadBytes: 1)))
    }

    func testReadsTheSampleFromTheWebView() async throws {
        let webView = WKWebView()
        let navigationDelegate = FinishedLoading()
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString("<html><body><p>\(Self.french)</p></body></html>", baseURL: URL(string: "https://example.fr/"))
        await fulfillment(of: [navigationDelegate.finished], timeout: 10)

        let provider = try makeProvider(deviceLanguages: ["en-US"])
        let decision = await provider.decision(in: webView)
        XCTAssertEqual(decision, .banner(TranslationOffer(source: "fr", target: "en", pairID: "fr-en", downloadBytes: 1)))
    }

    func testReadsThePageLanguageWithoutTheOfferRules() async throws {
        let webView = try await loadedFrenchPage(at: URL(string: "https://example.fr/")!)
        // French for a French reader has no offer, but its language is still read.
        let provider = try makeProvider(deviceLanguages: ["fr-FR"])
        let language = await provider.pageLanguage(in: webView)
        XCTAssertEqual(language, "fr")
    }

    func testOfferShowsTheBanner() async throws {
        let webView = try await loadedFrenchPage(at: URL(string: "https://example.fr/")!)
        let provider = try makeProvider(deviceLanguages: ["en-US"])
        let pageOffer = await provider.offer(in: webView)
        XCTAssertEqual(pageOffer, PageTranslationOffer(offer: TranslationOffer(source: "fr", target: "en", pairID: "fr-en", downloadBytes: 1),
                                                       showsBanner: true,
                                                       url: URL(string: "https://example.fr/")!))
    }

    func testMenuOnlyOfferDoesNotShowTheBanner() async throws {
        let webView = try await loadedFrenchPage(at: URL(string: "https://example.fr/")!)
        let provider = try makeProvider(deviceLanguages: ["en-US", "fr-FR"])
        let pageOffer = await provider.offer(in: webView)
        XCTAssertEqual(pageOffer, PageTranslationOffer(offer: TranslationOffer(source: "fr", target: "en", pairID: "fr-en", downloadBytes: 1),
                                                       showsBanner: false,
                                                       url: URL(string: "https://example.fr/")!))
    }

    func testBannerOfferIsMenuOnlyWhenAskToTranslateIsOff() async throws {
        let webView = try await loadedFrenchPage(at: URL(string: "https://example.fr/")!)
        let provider = try makeProvider(deviceLanguages: ["en-US"], asksToTranslate: { false })
        let pageOffer = await provider.offer(in: webView)
        XCTAssertEqual(pageOffer, PageTranslationOffer(offer: TranslationOffer(source: "fr", target: "en", pairID: "fr-en", downloadBytes: 1),
                                                       showsBanner: false,
                                                       url: URL(string: "https://example.fr/")!))
    }

    func testBannerOfferFollowsTheSettingLive() async throws {
        let webView = try await loadedFrenchPage(at: URL(string: "https://example.fr/")!)
        var asks = true
        let provider = try makeProvider(deviceLanguages: ["en-US"], asksToTranslate: { asks })
        let first = await provider.offer(in: webView)
        XCTAssertEqual(first?.showsBanner, true)
        asks = false
        let second = await provider.offer(in: webView)
        XCTAssertEqual(second?.showsBanner, false)
    }

    func testTheBannerIsSkippedOnlyOnTheRevertedPage() {
        let page = URL(string: "https://a.fr/p")!
        XCTAssertTrue(TabViewController.showsTranslationBanner(at: page, reverted: nil))
        XCTAssertFalse(TabViewController.showsTranslationBanner(at: URL(string: "https://a.fr/p#frag")!, reverted: page))
        XCTAssertTrue(TabViewController.showsTranslationBanner(at: URL(string: "https://a.fr/q")!, reverted: page))
    }

    func testOnlyANewPathLeavesTheTranslatedPage() {
        let page = URL(string: "https://a.es/")!
        XCTAssertTrue(TabViewController.isOtherPage(URL(string: "https://a.es/nota/1")!, than: page))
        XCTAssertFalse(TabViewController.isOtherPage(URL(string: "https://a.es/?utm=x#top")!, than: page))
    }

    func testAZeroBannerDelayShowsTheBannerAtOnce() async {
        // The sleep helper asserts a positive interval, so a zero delay must not reach it.
        await TabViewController.waitBeforeTranslationBanner(milliseconds: 0)
    }

    func testTheTranslatedPageMarkStaysInOurScriptWorldUntilThePageLoadsAgain() async throws {
        let webView = try await loadedFrenchPage(at: URL(string: "https://example.fr/")!)
        let unmarked = await webView.translatedPageID()
        XCTAssertNil(unmarked)

        webView.markTranslatedPage("page-1")
        let marked = await webView.translatedPageID()
        XCTAssertEqual(marked, "page-1")
        let seenByThePage = try await webView.evaluateJavaScript("String(window.ddgTranslatedPageID)", in: nil, contentWorld: .page) as? String
        XCTAssertEqual(seenByThePage, "undefined")

        let navigationDelegate = FinishedLoading()
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString("<html><body><p>\(Self.french)</p></body></html>", baseURL: URL(string: "https://example.fr/")!)
        await fulfillment(of: [navigationDelegate.finished], timeout: 10)
        let reloaded = await webView.translatedPageID()
        XCTAssertNil(reloaded)
    }

    func testNoOfferOnASiteInTheFeatureExceptions() async throws {
        let manager = MockPrivacyConfigurationManager()
        manager.privacyConfig = try WebPageTranslationSettingsTests.config(settings: "{}", exceptions: ["example.fr"])
        let provider = try makeProvider(settings: WebPageTranslationSettings(privacyConfigurationManager: manager))

        let exceptedPage = try await loadedFrenchPage(at: URL(string: "https://example.fr/")!)
        let exceptedDecision = await provider.decision(in: exceptedPage)
        XCTAssertNil(exceptedDecision)
        let otherPage = try await loadedFrenchPage(at: URL(string: "https://example.org/")!)
        let otherDecision = await provider.decision(in: otherPage)
        XCTAssertEqual(otherDecision, .banner(TranslationOffer(source: "fr", target: "en", pairID: "fr-en", downloadBytes: 1)))
    }

    func testOffersWhenTheFlagIsOnButTheConfigHasNoPageTranslationEntry() async throws {
        let manager = MockPrivacyConfigurationManager()
        manager.privacyConfig = try WebPageTranslationSettingsTests.config(settings: nil)
        let provider = try makeProvider(settings: WebPageTranslationSettings(privacyConfigurationManager: manager))

        let page = try await loadedFrenchPage(at: URL(string: "https://example.fr/")!)
        let decision = await provider.decision(in: page)
        XCTAssertEqual(decision, .banner(TranslationOffer(source: "fr", target: "en", pairID: "fr-en", downloadBytes: 1)))
    }

    func testMissingLanguageReportsTheDetectedLanguage() async throws {
        let instrumentation = WebPageTranslationInstrumentationSpy()
        let provider = try makeProvider(deviceLanguages: ["de-DE"], instrumentation: instrumentation)
        _ = await provider.decision(forSample: Self.french)
        XCTAssertEqual(instrumentation.pixels.map(\.parameters), [["reason": "missing-language", "source_language": "fr"]])
        XCTAssertEqual(instrumentation.names, ["page-translation_offer_not-offered"])
    }

    func testUnreliableDetectionReportsItsReason() async throws {
        let instrumentation = WebPageTranslationInstrumentationSpy()
        let provider = try makeProvider(instrumentation: instrumentation)
        _ = await provider.decision(forSample: "")
        XCTAssertEqual(instrumentation.pixels.map(\.parameters), [["reason": "unreliable"]])
    }

    func testFirstDeviceLanguageReportsNothing() async throws {
        let instrumentation = WebPageTranslationInstrumentationSpy()
        let provider = try makeProvider(deviceLanguages: ["en-US"], instrumentation: instrumentation)
        _ = await provider.decision(forSample: Self.english)
        XCTAssertEqual(instrumentation.names, [])
    }

    func testEligibility() {
        XCTAssertTrue(PageTranslationOfferProvider.isEligible(URL(string: "https://example.fr/article")!))
        XCTAssertTrue(PageTranslationOfferProvider.isEligible(URL(string: "http://example.fr/")!))
        XCTAssertFalse(PageTranslationOfferProvider.isEligible(URL(string: "duck://newtab")!))
        XCTAssertFalse(PageTranslationOfferProvider.isEligible(URL(string: "file:///tmp/page.html")!))
        XCTAssertFalse(PageTranslationOfferProvider.isEligible(URL(string: "https://duckduckgo.com/?q=bonjour")!))
        XCTAssertFalse(PageTranslationOfferProvider.isEligible(URL(string: "https://duck.ai/")!))
    }

    private func loadedFrenchPage(at url: URL) async throws -> WKWebView {
        let webView = WKWebView()
        let navigationDelegate = FinishedLoading()
        webView.navigationDelegate = navigationDelegate
        webView.loadHTMLString("<html><body><p>\(Self.french)</p></body></html>", baseURL: url)
        await fulfillment(of: [navigationDelegate.finished], timeout: 10)
        return webView
    }

    private func makeProvider(isEnabled: Bool = true,
                              manifest: TranslationManifest? = PageTranslationOfferProviderTests.manifest(),
                              deviceLanguages: [String] = ["en-US"],
                              settings: WebPageTranslationSettings = WebPageTranslationSettings(
                                privacyConfigurationManager: MockPrivacyConfigurationManager()),
                              asksToTranslate: @escaping () -> Bool = { true },
                              instrumentation: WebPageTranslationInstrumenting = WebPageTranslationInstrumentationSpy()) throws -> PageTranslationOfferProvider {
        return PageTranslationOfferProvider(detector: PageLanguageDetector(),
                                            manifest: { manifest },
                                            capability: MockCapability(isWebPageTranslationEnabled: isEnabled),
                                            settings: settings,
                                            deviceLanguages: { deviceLanguages },
                                            asksToTranslate: asksToTranslate,
                                            instrumentation: instrumentation)
    }

    nonisolated private static func manifest() -> TranslationManifest? {
        let json = """
            {"schemaVersion": 1, "baseUrl": "https://example.com/", "models": {
              "en-de": {"sourceLanguage": "en", "targetLanguage": "de", "version": "1.0", "totalBytes": 1, "files": {}},
              "fr-en": {"sourceLanguage": "fr", "targetLanguage": "en", "version": "1.0", "totalBytes": 1, "files": {}}
            }}
            """
        return try? TranslationManifest.decode(Data(json.utf8))
    }
}

/// Reports the given URLs in turn, the last one from then on, to simulate the tab navigating mid-detection.
private struct MockCapability: WebPageTranslationCapable {
    let isWebPageTranslationEnabled: Bool
}

private final class FinishedLoading: NSObject, WKNavigationDelegate {
    let finished = XCTestExpectation(description: "page finished loading")

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished.fulfill()
    }
}
