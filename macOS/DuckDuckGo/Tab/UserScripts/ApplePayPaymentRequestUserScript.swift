//
//  ApplePayPaymentRequestUserScript.swift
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
import Foundation
import PrivacyConfig
import UserScript
import WebKit

/// Lets Apple's Apple Pay JS SDK handle Apple Pay payments that a website makes with the Payment Request API.
///
/// WebKit exposes `PaymentRequest` only when native Apple Pay is enabled, and native Apple Pay needs
/// entitlements that Apple gives only to Safari. So in this browser `PaymentRequest` doesn't exist.
/// Apple's SDK (`applepay.cdn-apple.com/jsapi/…/apple-pay-sdk.js`) replaces `ApplePaySession` with its
/// Scan Code with iPhone flow, but it takes over the Payment Request API only by wrapping an existing
/// `PaymentRequest`. Without one, a website that uses the Payment Request API fails with
/// `ReferenceError: Can't find variable: PaymentRequest`.
///
/// The script adds a minimal `PaymentRequest` just before the SDK runs. The SDK then routes Apple Pay
/// requests to its own flow. For any other payment method the minimal `PaymentRequest` rejects `show()`
/// with `NotSupportedError`, as a browser does for a payment method it doesn't support.
/// Pages that don't load the SDK keep their `window` unchanged.
final class ApplePayPaymentRequestUserScript: NSObject, UserScript {

    static func make(featureFlagger: FeatureFlagger) -> ApplePayPaymentRequestUserScript? {
        featureFlagger.isFeatureOn(.applePayPaymentRequest) ? ApplePayPaymentRequestUserScript() : nil
    }

    let source = """
    (() => {
        if (!window.isSecureContext || 'PaymentRequest' in window || 'ApplePaySession' in window) {
            return;
        }
        const isApplePaySDK = (node) => node.nodeName === 'SCRIPT' && /^https:\\/\\/applepay\\.cdn-apple\\.com\\/jsapi\\//.test(node.src);
        const install = () => {
            if ('PaymentRequest' in window) {
                return;
            }
            class PaymentRequest extends EventTarget {
                constructor(methodData, details) {
                    if (arguments.length < 2) {
                        throw new TypeError('Not enough arguments');
                    }
                    super();
                    this.id = (details && details.id) || crypto.randomUUID();
                }
                show() {
                    return Promise.reject(new DOMException('The payment method is not supported.', 'NotSupportedError'));
                }
                abort() {
                    return Promise.resolve();
                }
                canMakePayment() {
                    return Promise.resolve(false);
                }
            }
            Object.defineProperty(window, 'PaymentRequest', { value: PaymentRequest, writable: true, configurable: true, enumerable: false });
        };
        const observer = new MutationObserver((records) => {
            for (const record of records) {
                for (const node of record.addedNodes) {
                    if (isApplePaySDK(node)) {
                        observer.disconnect();
                        install();
                        return;
                    }
                }
            }
        });
        observer.observe(document, { childList: true, subtree: true });
    })();
    """

    let injectionTime: WKUserScriptInjectionTime = .atDocumentStart
    let forMainFrameOnly = false

    /// The SDK checks `window.PaymentRequest` in the page world, so the script must define it there.
    let requiresRunInPageContentWorld = true

    let messageNames: [String] = []

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
}
