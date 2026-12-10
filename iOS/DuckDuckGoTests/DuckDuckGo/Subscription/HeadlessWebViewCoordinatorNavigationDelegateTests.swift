//
//  HeadlessWebViewCoordinatorNavigationDelegateTests.swift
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

@MainActor
@Suite("Headless web view navigation delegate")
struct HeadlessWebViewCoordinatorNavigationDelegateTests {

    private static let defaultAllowedDomains = ["duckduckgo.com", "checkout.stripe.com"]

    private final class Recorder {
        var policies: [WKNavigationActionPolicy] = []
        var publishedURLs: [URL] = []
    }

    private func decide(_ urlString: String,
                        targetFrame: WKFrameInfo?,
                        allowedDomains: [String]? = defaultAllowedDomains,
                        recorder: Recorder) {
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
    @Test("Main-frame navigations publish their URL whether allowed or cancelled", .timeLimit(.minutes(1)))
    func mainFramePublishesURL() {
        let recorder = Recorder()

        decide("https://checkout.stripe.com/c/pay", targetFrame: frame(isMainFrame: true), recorder: recorder)
        decide("https://example.com/", targetFrame: frame(isMainFrame: true), recorder: recorder)

        #expect(recorder.policies == [.allow, .cancel])
        #expect(recorder.publishedURLs.count == 2)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Main-frame navigations are allowed when there is no allowlist", .timeLimit(.minutes(1)), arguments: [nil, [String]()])
    func mainFrameWithoutAllowlistIsAllowed(allowedDomains: [String]?) {
        let recorder = Recorder()

        decide("https://example.com/", targetFrame: frame(isMainFrame: true), allowedDomains: allowedDomains, recorder: recorder)

        #expect(recorder.policies == [.allow])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Subframes load https and about pages from any host without changing the published URL", .timeLimit(.minutes(1)), arguments: [
        "https://m.stripe.network/inner.html",
        "https://hooks.stripe.com/frame",
        "https://duckduckgo.com/embedded",
        "about:blank",
        "about:srcdoc"
    ])
    func subframeSafeSchemeIsAllowed(url: String) {
        let recorder = Recorder()

        decide(url, targetFrame: frame(isMainFrame: false), recorder: recorder)

        #expect(recorder.policies == [.allow])
        #expect(recorder.publishedURLs.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Subframes with any other scheme are cancelled without changing the published URL", .timeLimit(.minutes(1)), arguments: [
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
        let recorder = Recorder()

        decide(url, targetFrame: frame(isMainFrame: false), recorder: recorder)

        #expect(recorder.policies == [.cancel])
        #expect(recorder.publishedURLs.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Without an allowlist, subframes load any scheme as before", .timeLimit(.minutes(1)), arguments: [nil, [String]()])
    func subframeWithoutAllowlistIsAllowed(allowedDomains: [String]?) {
        let recorder = Recorder()

        decide("http://example.com/", targetFrame: frame(isMainFrame: false), allowedDomains: allowedDomains, recorder: recorder)
        decide("data:text/html,hello", targetFrame: frame(isMainFrame: false), allowedDomains: allowedDomains, recorder: recorder)
        decide("blob:https://duckduckgo.com/0b1c", targetFrame: frame(isMainFrame: false), allowedDomains: allowedDomains, recorder: recorder)

        #expect(recorder.policies == [.allow, .allow, .allow])
    }
}
