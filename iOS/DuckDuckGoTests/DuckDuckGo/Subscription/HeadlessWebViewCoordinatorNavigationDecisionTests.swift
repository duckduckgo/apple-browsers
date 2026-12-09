//
//  HeadlessWebViewCoordinatorNavigationDecisionTests.swift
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
import Foundation
import Testing
import WebKit
@testable import DuckDuckGo

@Suite("Headless web view navigation decisions")
struct HeadlessWebViewCoordinatorNavigationDecisionTests {

    private let allowedDomains = ["duckduckgo.com", "checkout.stripe.com", "billing.stripe.com", "js.stripe.com"]

    private func decision(_ urlString: String, isMainFrame: Bool, allowedDomains: [String]?) -> HeadlessWebViewCoordinator.NavigationDecision {
        HeadlessWebViewCoordinator.navigationDecision(for: URL(string: urlString)!, isMainFrame: isMainFrame, allowedDomains: allowedDomains)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Main-frame navigations to listed domains are allowed", .timeLimit(.minutes(1)), arguments: [
        "https://duckduckgo.com/subscriptions",
        "https://checkout.stripe.com/c/pay/cs_test",
        "https://billing.stripe.com/p/session"
    ])
    func mainFrameListedDomainIsAllowed(url: String) {
        #expect(decision(url, isMainFrame: true, allowedDomains: allowedDomains) == .allow)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Main-frame navigations to unlisted domains are cancelled", .timeLimit(.minutes(1)), arguments: [
        "https://example.com/",
        "https://m.stripe.network/inner.html",
        "about:blank"
    ])
    func mainFrameUnlistedDomainIsCancelled(url: String) {
        #expect(decision(url, isMainFrame: true, allowedDomains: allowedDomains) == .cancel)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Main-frame navigations are allowed when there is no allowlist", .timeLimit(.minutes(1)), arguments: [nil, [String]()])
    func mainFrameWithoutAllowlistIsAllowed(allowedDomains: [String]?) {
        #expect(decision("https://example.com/", isMainFrame: true, allowedDomains: allowedDomains) == .allow)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Subframes load https and about pages from any host", .timeLimit(.minutes(1)), arguments: [
        "https://m.stripe.network/inner.html",
        "https://hooks.stripe.com/frame",
        "https://duckduckgo.com/embedded",
        "about:blank",
        "about:srcdoc",
        "HTTPS://example.com/"
    ])
    func subframeSafeSchemeIsAllowed(url: String) {
        #expect(decision(url, isMainFrame: false, allowedDomains: allowedDomains) == .allow)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Subframes with any other scheme are cancelled", .timeLimit(.minutes(1)), arguments: [
        "http://js.stripe.com/v3",
        "http://example.com/",
        "tel:5555555555",
        "sms:5555555555",
        "facetime:user@example.com",
        "itms-apps://apps.apple.com/app/id1",
        "data:text/html,hello",
        "javascript:alert(1)",
        "blob:https://duckduckgo.com/0b1c",
        "ddgcustom://action"
    ])
    func subframeOtherSchemeIsCancelled(url: String) {
        #expect(decision(url, isMainFrame: false, allowedDomains: allowedDomains) == .cancel)
    }

    @available(iOS 16, macOS 13, *)
    @Test("The subframe scheme rule applies without an allowlist too", .timeLimit(.minutes(1)))
    func subframeRuleAppliesWithoutAllowlist() {
        #expect(decision("tel:5555555555", isMainFrame: false, allowedDomains: nil) == .cancel)
        #expect(decision("https://example.com/", isMainFrame: false, allowedDomains: nil) == .allow)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Main-frame external schemes are opened outside the web view", .timeLimit(.minutes(1)), arguments: [
        "tel:5555555555",
        "sms:5555555555",
        "facetime:user@example.com",
        "TEL:5555555555"
    ])
    func mainFrameExternalSchemeOpensExternally(url: String) {
        #expect(decision(url, isMainFrame: true, allowedDomains: allowedDomains) == .openExternally)
        #expect(decision(url, isMainFrame: true, allowedDomains: nil) == .openExternally)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Other non-web schemes in the main frame are cancelled by the allowlist", .timeLimit(.minutes(1)), arguments: [
        "itms-apps://apps.apple.com/app/id1",
        "javascript:alert(1)",
        "data:text/html,hello"
    ])
    func mainFrameOtherSchemeIsCancelled(url: String) {
        #expect(decision(url, isMainFrame: true, allowedDomains: allowedDomains) == .cancel)
    }
}

@MainActor
@Suite("Headless web view navigation delegate")
struct HeadlessWebViewCoordinatorNavigationDelegateTests {

    private let allowedDomains = ["duckduckgo.com", "checkout.stripe.com"]

    private final class Recorder {
        var policies: [WKNavigationActionPolicy] = []
        var publishedURLs: [URL] = []
    }

    private func decide(_ urlString: String, targetFrame: WKFrameInfo?, recorder: Recorder) {
        let settings = AsyncHeadlessWebViewSettings(allowedDomains: allowedDomains,
                                                    userScriptsDependencies: nil,
                                                    featureFlagger: MockFeatureFlagger())
        let parent = HeadlessWebView(userScript: nil,
                                     subFeature: nil,
                                     settings: settings,
                                     navigationCoordinator: HeadlessWebViewNavCoordinator(webView: nil))
        let coordinator = HeadlessWebViewCoordinator(parent,
                                                     presenter: nil,
                                                     onScroll: nil,
                                                     onURLChange: { recorder.publishedURLs.append($0) },
                                                     onCanGoBack: nil,
                                                     onCanGoForward: nil,
                                                     onContentType: nil,
                                                     onNavigationError: nil,
                                                     settings: settings)
        let url = URL(string: urlString)!
        let action = MockNavigationAction(request: URLRequest(url: url), targetFrame: targetFrame)
        coordinator.webView(WKWebView(), decidePolicyFor: action) { recorder.policies.append($0) }
    }

    private func frame(isMainFrame: Bool) -> WKFrameInfo {
        WKFrameInfo.mock(isMainFrame: isMainFrame, securityOriginHost: "duckduckgo.com")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A navigation without a target frame is checked against the allowlist like the main frame", .timeLimit(.minutes(1)))
    func nilTargetFrameIsTreatedAsMainFrame() {
        let recorder = Recorder()

        decide("https://example.com/", targetFrame: nil, recorder: recorder)
        decide("https://duckduckgo.com/subscriptions", targetFrame: nil, recorder: recorder)

        #expect(recorder.policies == [.cancel, .allow])
        #expect(recorder.publishedURLs == [URL(string: "https://example.com/")!, URL(string: "https://duckduckgo.com/subscriptions")!])
    }

    @available(iOS 16, macOS 13, *)
    @Test("An off-list https subframe loads without changing the published URL", .timeLimit(.minutes(1)))
    func offListHTTPSSubframeLoadsSilently() {
        let recorder = Recorder()

        decide("https://m.stripe.network/inner.html", targetFrame: frame(isMainFrame: false), recorder: recorder)

        #expect(recorder.policies == [.allow])
        #expect(recorder.publishedURLs.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A subframe tel link is cancelled, not opened", .timeLimit(.minutes(1)))
    func subframeTelIsCancelled() {
        let recorder = Recorder()

        decide("tel:5555555555", targetFrame: frame(isMainFrame: false), recorder: recorder)

        #expect(recorder.policies == [.cancel])
        #expect(recorder.publishedURLs.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Main-frame navigations publish their URL whether allowed or cancelled", .timeLimit(.minutes(1)))
    func mainFramePublishesURL() {
        let recorder = Recorder()

        decide("https://checkout.stripe.com/c/pay", targetFrame: frame(isMainFrame: true), recorder: recorder)
        decide("https://example.com/", targetFrame: frame(isMainFrame: true), recorder: recorder)

        #expect(recorder.policies == [.allow, .cancel])
        #expect(recorder.publishedURLs.count == 2)
    }
}
