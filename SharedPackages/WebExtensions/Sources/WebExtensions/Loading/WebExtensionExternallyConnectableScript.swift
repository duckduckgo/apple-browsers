//
//  WebExtensionExternallyConnectableScript.swift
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

/// JavaScript for websites that lets them message an extension by its Chrome identifier, as they
/// can in Chrome when the extension lists them in `externally_connectable`.
///
/// WebKit gives web pages a `browser.runtime` with `sendMessage`, but delivers a page's message only
/// when it names the extension by its WebKit unique identifier. Any other identifier gets `undefined`,
/// with no `lastError`. Websites built for Chrome name the Chrome identifier, so their messages never
/// arrive. Proton Pass is one: after sign-in, account.proton.me hands the session to the extension
/// with `runtime.sendMessage(<Chrome identifier>, message, callback)`, and the page reports that the
/// extension timed out.
///
/// The script runs in http(s) frames that have `browser.runtime.sendMessage`, and wraps it. When the
/// first of several arguments is a string, it asks the app, through `messageHandlerName`, for the
/// unique identifier of a loaded third-party extension with that Chrome identifier which lists the
/// frame in `externally_connectable.matches` (see
/// `WebExtensionManager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier:frameURL:)`),
/// and calls WebKit's function with it. Without an answer the call goes through unchanged. With a
/// callback the wrapper returns `undefined`; otherwise it returns a promise that settles as WebKit's.
///
/// Proton's site also takes the runtime channel only when `'chrome' in window`, which holds on every
/// page in Chrome. WebKit gives `browser` to every website once an extension is loaded, though, and
/// many sites take `chrome` as a sign of a Chromium browser. So the script defines `chrome` with the
/// same `runtime` only after the app confirms that a loaded third-party extension lists the frame,
/// and only when the page has no `chrome` of its own.
///
/// `runtime.connect` is not wrapped: it returns a port at once, before the app could answer. No
/// website is known to need it.
public enum WebExtensionExternallyConnectableScript {

    /// Name of the script message handler the script asks. A body with an `extensionId` string is
    /// answered with the matching unique identifier or `null`; an empty body with whether a loaded
    /// third-party extension lists the frame.
    public static let messageHandlerName = "ddgWebExtensionExternallyConnectable"

    /// Property on `globalThis` that keeps WebKit's `runtime` wrapper alive, with the wrapped
    /// `sendMessage` on it. WebKit drops what a page added to a wrapper once nothing references it.
    static let retentionPropertyName = "__ddgExternallyConnectableRuntime"

    public static let source = """
    (function() {
        "use strict";

        var protocol;
        try {
            protocol = globalThis.location.protocol;
        } catch (error) {
            return;
        }
        if (protocol !== "https:" && protocol !== "http:") {
            return;
        }

        var runtime = globalThis.browser && globalThis.browser.runtime;
        var originalSendMessage = runtime && runtime.sendMessage;
        var handlers = globalThis.webkit && globalThis.webkit.messageHandlers;
        var handler = handlers && handlers["\(messageHandlerName)"];
        if (typeof originalSendMessage !== "function" || !handler || typeof handler.postMessage !== "function") {
            return;
        }

        // The page may replace any of these later; the wrapper keeps using what it found here.
        var postMessage = handler.postMessage;
        var reflectApply = Reflect.apply;
        var slice = Array.prototype.slice;

        function ask(body) {
            try {
                return Promise.resolve(reflectApply(postMessage, handler, [body]));
            } catch (error) {
                return Promise.reject(error);
            }
        }

        function send(args) {
            return reflectApply(originalSendMessage, runtime, args);
        }

        function sendMessage() {
            var args = reflectApply(slice, arguments, []);
            if (args.length < 2 || typeof args[0] !== "string") {
                return send(args);
            }
            var translated = ask({ extensionId: args[0] }).then(function(identifier) {
                if (typeof identifier === "string" && identifier.length > 0) {
                    args[0] = identifier;
                }
            }, function() {}).then(function() {
                return send(args);
            });
            if (typeof args[args.length - 1] === "function") {
                return undefined;
            }
            return translated;
        }

        try {
            runtime.sendMessage = sendMessage;
            Object.defineProperty(globalThis, "\(retentionPropertyName)", {
                value: runtime,
                writable: false,
                enumerable: false,
                configurable: true
            });
        } catch (error) {
            return;
        }

        // Proton's site checks `'chrome' in window` to pick the runtime messaging channel, and Chrome
        // defines `chrome` on every page. Other pages must not see one.
        ask({}).then(function(isExternallyConnectable) {
            if (isExternallyConnectable === true && !("chrome" in globalThis)) {
                globalThis.chrome = { runtime: runtime };
            }
        }, function() {});
    })();
    """
}
