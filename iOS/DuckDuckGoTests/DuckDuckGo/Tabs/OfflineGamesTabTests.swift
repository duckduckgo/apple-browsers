//
//  OfflineGamesTabTests.swift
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

import BrowserServicesKitTestsUtils
import FeatureFlags_iOS
import OfflineGames
import WebKit
import XCTest
@testable import DuckDuckGo

final class OfflineGamesTabTests: XCTestCase {

    @MainActor
    func testWhenOfflineGamesFlagIsOnThenTheOfflineErrorPageOffersAGame() {
        let sut = TabViewController.fake(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.offlineGames]))

        failWithoutConnection(sut)

        XCTAssertFalse(sut.errorReportBrokenSiteButton.isHidden)
        XCTAssertEqual(sut.errorReportBrokenSiteButton.title(for: .normal), UserText.offlineGamesPlayButton)
        sut.errorReportBrokenSiteButton.updateConfiguration()
        XCTAssertEqual(sut.errorReportBrokenSiteButton.titleLabel?.font.familyName, "Dax Pixel")
        XCTAssertEqual(sut.errorReportBrokenSiteButton.configuration?.image?.size, CGSize(width: 32, height: 32))
    }

    @MainActor
    func testWhenOfflineGamesFlagIsOffThenTheOfflineErrorPageOffersNoGame() {
        let sut = TabViewController.fake(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: []))

        failWithoutConnection(sut)

        XCTAssertTrue(sut.errorReportBrokenSiteButton.isHidden)
    }

    @MainActor
    func testWhenAPageNavigatesToTheGamesThenTheGamesDoNotOpen() async throws {
        let (sut, window) = try makeTabInWindow()
        defer { window.isHidden = true }

        let policy = await decidePolicy(sut, for: OfflineGame.indexURL)

        XCTAssertEqual(policy, .cancel)
        XCTAssertNil(sut.presentedViewController)
    }

    @MainActor
    func testWhenTheAppLoadsTheGamesThenTheGamesOpen() async throws {
        let (sut, window) = try makeTabInWindow()
        defer { window.isHidden = true }
        let webView = try XCTUnwrap(sut.webView as? MockWebView)

        sut.load(url: OfflineGame.indexURL)
        let loaded = expectation(description: "The tab hands the load to the web view")
        func waitForLoad() {
            if webView.loadCallCount > 0 { loaded.fulfill() } else { DispatchQueue.main.async(execute: waitForLoad) }
        }
        waitForLoad()
        await fulfillment(of: [loaded], timeout: 2)
        let policy = await decidePolicy(sut, for: OfflineGame.indexURL)

        XCTAssertEqual(policy, .cancel)
        let navigation = try XCTUnwrap(sut.presentedViewController as? UINavigationController)
        let games = try XCTUnwrap(navigation.viewControllers.first as? OfflineGameViewController)
        games.loadViewIfNeeded()
        XCTAssertTrue(try gamesWebView(games).configuration.websiteDataStore === sut.webView.configuration.websiteDataStore)
    }

    @MainActor
    func testWhenTheGamesAreGivenADataStoreThenTheirWebViewUsesIt() throws {
        let dataStore = WKWebsiteDataStore.nonPersistent()
        let games = OfflineGameViewController(dataStore: dataStore)

        games.loadViewIfNeeded()

        XCTAssertTrue(try gamesWebView(games).configuration.websiteDataStore === dataStore)
    }

    @MainActor
    private func gamesWebView(_ games: OfflineGameViewController) throws -> WKWebView {
        try XCTUnwrap(games.view.subviews.compactMap { $0 as? WKWebView }.first)
    }

    @MainActor
    private func makeTabInWindow() throws -> (TabViewController, UIWindow) {
        let sut = TabViewController.fake(customWebView: { MockWebView(frame: .zero, configuration: $0) },
                                         featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.offlineGames]))
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = sut
        window.makeKeyAndVisible()
        return (sut, window)
    }

    @MainActor
    private func decidePolicy(_ sut: TabViewController, for url: URL) async -> WKNavigationActionPolicy? {
        var request = URLRequest(url: url)
        request.mainDocumentURL = url
        let action = MockNavigationAction(request: request, navigationType: .other,
                                          targetFrame: .mock(isMainFrame: true, securityOriginHost: "", request: request))
        var decision: WKNavigationActionPolicy?
        let decided = expectation(description: "Policy decided")
        sut.webView(sut.webView, decidePolicyFor: action) { policy in
            decision = policy
            decided.fulfill()
        }
        await fulfillment(of: [decided], timeout: 2)
        return decision
    }

    @MainActor
    private func failWithoutConnection(_ sut: TabViewController) {
        sut.loadViewIfNeeded()
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet,
                            userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://example.com")!])
        sut.webView(sut.webView, didFailProvisionalNavigation: nil, withError: error)
        // The tab waits 0.3 s before it shows an error, in case the load recovers.
        let shown = expectation(description: "Error page shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { shown.fulfill() }
        wait(for: [shown], timeout: 2)
    }
}
