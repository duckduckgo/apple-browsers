//
//  SubscriptionTabExtensionTests.swift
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

import Combine
import DDGNavigation
import Subscription
import WebKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@MainActor
final class SubscriptionTabExtensionTests: XCTestCase {

    private struct ScriptsProvider: SubscriptionUserScriptProvider {
        let subscriptionUserScript: SubscriptionUserScript? = nil
        let stripeCheckoutNavigationHandler: StripeCheckoutNavigationHandling?
    }

    private final class StripeCheckoutNavigationHandlerMock: StripeCheckoutNavigationHandling {
        private(set) var navigations: [(url: URL, sourceURL: URL)] = []

        func mainFrameNavigationWillStart(to url: URL, from sourceURL: URL) {
            navigations.append((url, sourceURL))
        }
    }

    private static let subscriptionPageURL = URL(string: "https://duckduckgo.com/subscriptions?origin=funnel_appmenu_macos")!
    private static let stripeCheckoutURL = URL(string: "https://checkout.stripe.com/c/pay/cs_test_123")!

    private var scripts: PassthroughSubject<ScriptsProvider, Never>!
    private var handler: StripeCheckoutNavigationHandlerMock!
    private var tabExtension: SubscriptionTabExtension!

    override func setUp() async throws {
        scripts = PassthroughSubject<ScriptsProvider, Never>()
        handler = StripeCheckoutNavigationHandlerMock()
        tabExtension = SubscriptionTabExtension(scriptsPublisher: scripts, webViewPublisher: PassthroughSubject<WKWebView, Never>())
        scripts.send(ScriptsProvider(stripeCheckoutNavigationHandler: handler))
        await Task.yield()
    }

    override func tearDown() {
        tabExtension = nil
        handler = nil
        scripts = nil
    }

    func testWillStart_MainFrameNavigation_ForwardsTargetAndSourceURLs() throws {
        tabExtension.willStart(makeNavigation(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL, isMainFrame: true))

        let navigation = try XCTUnwrap(handler.navigations.first)
        XCTAssertEqual(handler.navigations.count, 1)
        XCTAssertEqual(navigation.url, Self.stripeCheckoutURL)
        XCTAssertEqual(navigation.sourceURL, Self.subscriptionPageURL)
    }

    func testWillStart_SubframeNavigation_IsNotForwarded() {
        tabExtension.willStart(makeNavigation(to: Self.stripeCheckoutURL, from: Self.subscriptionPageURL, isMainFrame: false))

        XCTAssertTrue(handler.navigations.isEmpty)
    }

    func testWillStart_AfterRedirect_ForwardsSourceURLOfFirstNavigationAction() throws {
        let redirectingURL = URL(string: "https://duckduckgo.com/api/checkout")!
        let firstAction = makeNavigationAction(to: redirectingURL, from: Self.subscriptionPageURL, isMainFrame: true)
        let redirectedAction = makeNavigationAction(to: Self.stripeCheckoutURL, from: redirectingURL, isMainFrame: true, redirectHistory: [firstAction])
        let navigation = Navigation(identity: .init(nil), responders: .init(), state: .started, redirectHistory: [redirectedAction], isCurrent: true)

        tabExtension.willStart(navigation)

        let forwarded = try XCTUnwrap(handler.navigations.first)
        XCTAssertEqual(forwarded.url, Self.stripeCheckoutURL)
        XCTAssertEqual(forwarded.sourceURL, Self.subscriptionPageURL)
    }

    // MARK: - Helpers

    private func makeNavigation(to url: URL, from sourceURL: URL, isMainFrame: Bool) -> Navigation {
        let action = makeNavigationAction(to: url, from: sourceURL, isMainFrame: isMainFrame)
        return Navigation(identity: .init(nil), responders: .init(), state: .started, redirectHistory: [action], isCurrent: true)
    }

    private func makeNavigationAction(to url: URL, from sourceURL: URL, isMainFrame: Bool, redirectHistory: [NavigationAction]? = nil) -> NavigationAction {
        let sourceFrame = FrameInfo(webView: nil, handle: FrameHandle(rawValue: 1 as UInt64)!, isMainFrame: true, url: sourceURL, securityOrigin: sourceURL.securityOrigin)
        let targetFrame = FrameInfo(webView: nil, handle: FrameHandle(rawValue: (isMainFrame ? 1 : 2) as UInt64)!, isMainFrame: isMainFrame, url: url, securityOrigin: url.securityOrigin)
        return NavigationAction(request: URLRequest(url: url), navigationType: .other, currentHistoryItemIdentity: nil,
                                redirectHistory: redirectHistory, isUserInitiated: false, sourceFrame: sourceFrame, targetFrame: targetFrame,
                                shouldDownload: false, mainFrameNavigation: nil)
    }
}
