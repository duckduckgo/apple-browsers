//
//  ApplePayPaymentRequestUserScriptTests.swift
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

import FeatureFlags_macOS
import PrivacyConfig
import PrivacyConfigTestsUtils
import Testing
import WebKit

@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Apple Pay Payment Request user script")
struct ApplePayPaymentRequestUserScriptTests {

    /// The SDK tags use `type="text/plain"`, so WebKit inserts them without fetching or running them.
    private static let sdkTag = #"<script type="text/plain" src="https://applepay.cdn-apple.com/jsapi/1.latest/apple-pay-sdk.js"></script>"#

    @available(iOS 16, macOS 13, *)
    @Test("The flag turns the script on and off", .timeLimit(.minutes(1)))
    func flagGatesScript() {
        let featureFlagger = MockFeatureFlagger()

        featureFlagger.featuresStub[FeatureFlag.applePayPaymentRequest.rawValue] = false
        #expect(ApplePayPaymentRequestUserScript.make(featureFlagger: featureFlagger) == nil)

        featureFlagger.featuresStub[FeatureFlag.applePayPaymentRequest.rawValue] = true
        #expect(ApplePayPaymentRequestUserScript.make(featureFlagger: featureFlagger) != nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A page that doesn't load Apple's SDK has no PaymentRequest", .timeLimit(.minutes(1)))
    func pageWithoutSDKIsUnchanged() async throws {
        let webView = try await loadPage(#"<script>window.seen = typeof PaymentRequest;</script><script src="https://example.com/other.js" type="text/plain"></script>"#)

        #expect(try await evaluate("window.seen", in: webView) == "undefined")
        #expect(try await evaluate("typeof PaymentRequest", in: webView) == "undefined")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Apple's SDK in the page's HTML finds a PaymentRequest when it runs", .timeLimit(.minutes(1)))
    func parserInsertedSDKSeesPaymentRequest() async throws {
        let webView = try await loadPage(Self.sdkTag + "<script>window.seen = typeof PaymentRequest;</script>")

        #expect(try await evaluate("window.seen", in: webView) == "function")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Apple's SDK added by a script finds a PaymentRequest when it runs", .timeLimit(.minutes(1)))
    func scriptInsertedSDKSeesPaymentRequest() async throws {
        let webView = try await loadPage("<p>Checkout</p>")
        #expect(try await evaluate("typeof PaymentRequest", in: webView) == "undefined")

        let seen = try await evaluate("""
            const tag = document.createElement('script');
            tag.type = 'text/plain';
            tag.src = 'https://applepay.cdn-apple.com/jsapi/1.latest/apple-pay-sdk.js';
            document.head.appendChild(tag);
            await Promise.resolve();
            return typeof PaymentRequest;
            """, in: webView)

        #expect(seen == "function")
    }

    @available(iOS 16, macOS 13, *)
    @Test("The minimal PaymentRequest rejects show() as an unsupported payment method", .timeLimit(.minutes(1)))
    func minimalPaymentRequestRejectsShow() async throws {
        let webView = try await loadPage(Self.sdkTag)

        let result = try await evaluate("""
            const request = new PaymentRequest([{ supportedMethods: 'https://example.com/pay' }], { total: { label: 'Total', amount: { currency: 'USD', value: '1.00' } } });
            const canMakePayment = await request.canMakePayment();
            try {
                await request.show();
                return 'resolved';
            } catch (error) {
                return error.name + ' ' + (typeof request.id) + ' ' + canMakePayment;
            }
            """, in: webView)

        #expect(result == "NotSupportedError string false")
    }

    // MARK: - Helpers

    private func loadPage(_ body: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let script = await ApplePayPaymentRequestUserScript().makeWKUserScript().wkUserScript
        configuration.userContentController.addUserScript(script)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let delegate = NavigationDelegate()
        webView.navigationDelegate = delegate
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delegate.continuation = continuation
            webView.loadHTMLString("<!DOCTYPE html><html><head></head><body>\(body)</body></html>", baseURL: URL(string: "https://example.com/")!)
        }
        _ = delegate
        return webView
    }

    private func evaluate(_ body: String, in webView: WKWebView) async throws -> String? {
        let source = body.contains("return") ? body : "return \(body);"
        return try await webView.callAsyncJavaScript(source, contentWorld: .page) as? String
    }

    private final class NavigationDelegate: NSObject, WKNavigationDelegate {
        var continuation: CheckedContinuation<Void, Error>?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            continuation?.resume()
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            continuation?.resume(throwing: error)
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}
