//
//  WebExtensionAPIStubScript.swift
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

import Foundation

/// JavaScript that defines placeholders for the `chrome.*` APIs WebKit doesn't implement, so an
/// extension built for Chrome keeps running when it uses them instead of throwing.
///
/// A placeholder accepts any call and does nothing: it answers `undefined`, or an empty value where
/// callers read from the result, like `storage.managed.get()`. Only missing names are filled, so the
/// APIs WebKit implements are left alone. The script does nothing in our own extensions, and it
/// reports calls to placeholders to the API compatibility log.
///
/// Some namespaces are implemented rather than placeholders:
/// - On macOS, `chrome.downloads.download` saves data and same-extension blob URLs using the browser's download preferences.
///   Its completion event is delivered to the page that requested the download.
/// - `chrome.idle`, on macOS: the state (`locked`, `idle` or `active`) comes from the app through
///   `idleMessageHandlerName`, and `onStateChanged` polls while it has listeners.
/// - `chrome.offscreen`: `createDocument` loads the document in a hidden iframe, so the offscreen
///   page's `runtime.onMessage` listeners run and messages from the background page reach them.
/// - `chrome.privacy`: the `services` settings are shaped like Chrome's `ChromeSetting`. On macOS the
///   app keeps them through `privacyMessageHandlerName` and decides which extension controls each
///   one, so DuckDuckGo autofill can step aside for it. Without that handler they are persisted in
///   `storage.local` under one reserved key.
///
/// In an extension page embedded in a website, `chrome.action.openPopup` is relayed to the extension's
/// background page, since calling WebKit's own there would take the website's web process down.
/// `action.setBadgeBackgroundColor` and `action.setBadgeTextColor` relay their color to the app through
/// `badgeColorMessageHandlerName`.
/// Extension pages also expose the DuckDuckGo brand through `navigator.userAgentData`.
///
/// The `chrome` and `browser` globals of an extension page keep WebKit's namespace when the page
/// assigns them, since WebKit stops delivering runtime messages to a page whose globals were replaced
/// (see `WebExtensionNamespaceGlobalsGuard`).
/// `tabs.getCurrent()` answers `undefined` in a top-level page shown outside a tab, like an action
/// popup, as in Chrome.
///
/// A background page holds a keep-alive port when the app asks, so WebKit keeps the page loaded while
/// the extension has a native messaging port open, as Chrome does (see `keepBackgroundAliveFunctionName`).
/// WebKit also unloads a background page 30 seconds after the extension's last event even while its other
/// pages hold ports to it, and those pages never hear a disconnect. So while another page holds such a port,
/// it messages the background page every 15 seconds (see `backgroundKeepAliveMessageKey`).
///
/// A few extensions also get a fix of their own, listed in `extensionFixes` with the problem each one
/// solves, for Chrome-only code no generic stub can cover. Proton Pass's feature flags request, for
/// one, carries its Chrome identifier instead of WebKit's, so Proton's server turns on biometric unlock.
/// Bitwarden's passkey requests go to the app through `passkeyMessageHandlerName`, so "Log in with passkey"
/// works from its popup.
///
/// Chrome's enum-like constants WebKit lacks (`scripting.ExecutionWorld`, `tabs.TAB_ID_NONE`,
/// `windows.WINDOW_ID_*`) are defined with Chrome's values. `Symbol.dispose` and `Symbol.asyncDispose`
/// are defined where missing. `chrome.permissions` grants `idle` and `offscreen` itself, since the script
/// implements them, and `webRequestAuthProvider`, since WebKit implements `webRequest.onAuthRequired` under
/// `webRequest`. The app asks the user about `privacy` and, on macOS, `downloads`.
public enum WebExtensionAPIStubScript {

    /// Property on `globalThis` holding the objects the script decorated, so WebKit's native
    /// namespace wrappers stay alive along with the stubs installed on them.
    static let retentionPropertyName = "__ddgRetainedExtensionAPINamespaces"

    /// Name of the script message handler `chrome.idle.queryState` asks for the idle state. It is
    /// optional: a page with no handler of this name hears `active`.
    public static let idleMessageHandlerName = "ddgWebExtensionIdle"

    public static let clipboardReadMessageHandlerName = "ddgWebExtensionClipboardRead"

    /// Name of the script message handler Bitwarden's passkey requests go through, since WebKit refuses
    /// them in extension pages (see `WebExtensionPasskeyMessageHandler`).
    public static let passkeyMessageHandlerName = "ddgWebExtensionPasskey"
    public static let downloadMessageHandlerName = "ddgWebExtensionDownload"

    /// Name of the script message handler `chrome.privacy.services` settings go through. It is
    /// optional: without it the settings stay in the extension's own storage.
    public static let privacyMessageHandlerName = "ddgWebExtensionPrivacy"

    /// Name of the script message handler `chrome.permissions` asks about app permissions, the ones WebKit
    /// doesn't know (see `WebExtensionAppPermission`). Without it they are never held.
    public static let permissionsMessageHandlerName = "ddgWebExtensionPermissions"

    /// Name of the script message handler `action.setBadgeBackgroundColor` and `action.setBadgeTextColor`
    /// relay the color to as `#rrggbb`, since WebKit never passes it to the app. Without it the colors are dropped.
    public static let badgeColorMessageHandlerName = "ddgWebExtensionBadgeColor"

    /// Native messaging application a background page holds a port to only so WebKit keeps it loaded.
    /// The app answers this port itself and starts no host.
    public static let keepAliveApplicationIdentifier = "com.duckduckgo.background-keep-alive"

    /// Global function of a background page that renews its port to `keepAliveApplicationIdentifier`,
    /// which keeps WebKit from unloading the page, or closes that port when called with `false`. It
    /// returns whether it succeeded.
    public static let keepBackgroundAliveFunctionName = "__ddgKeepBackgroundAlive"

    /// Key of the `runtime.sendMessage` message an extension page sends its background page every 15 seconds
    /// while it holds a port to it, so WebKit keeps the background page loaded. The extension's own
    /// `runtime.onMessage` listeners never see it.
    static let backgroundKeepAliveMessageKey = "__ddgKeepBackgroundLoaded"

    /// Permissions WebKit doesn't know that the script implements itself, or that WebKit covers under
    /// another name (`webRequestAuthProvider`). They are always granted, without asking the user.
    static let localPermissionNames = ["idle", "offscreen", "webRequestAuthProvider"]

    /// Permissions WebKit doesn't know that the script or the app implements.
    static let providedPermissionNames = Set(localPermissionNames + WebExtensionAppPermission.allCases.map(\.rawValue))
#if os(macOS)
    private static let downloadBridgeEnabled = true
    private static let maximumDataURLLength = WebExtensionDownload.maximumDataURLLength
#else
    private static let downloadBridgeEnabled = false
    private static let maximumDataURLLength = 0
#endif

    /// `names` as a JavaScript array literal.
    private static func jsArray(_ names: [String]) -> String {
        "[" + names.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }

    public static let source = """
    // Generated by DuckDuckGo. Defines inert stubs for chrome.* APIs that WebKit does not
    // implement, so an extension's background script survives touching them at the top level.
    (function() {
        "use strict";

        // Whichever global the host exposes. We deliberately do not alias `chrome` to `browser`
        // (or the other way round) — that is WebKit's call to make, not ours.
        var api = globalThis.chrome || globalThis.browser;
        if (!api) {
            return;
        }

        // The script must leave ordinary web content alone: some websites define their own
        // `window.chrome` object to look like Chrome, and they must not get stubs installed on it,
        // nor the retention array leaked into them. Only extension pages are served over
        // `webkit-extension:`. A bare `JSContext` in tests has no `location`, so an absent
        // `location` still lets the script run.
        try {
            if (globalThis.location !== undefined && typeof globalThis.location.protocol === "string"
                && globalThis.location.protocol !== "webkit-extension:" && globalThis.location.protocol !== "safari-web-extension:") {
                return;
            }
        } catch (error) {
            // Reading `location` should not throw; if it does, treat the frame as not ours.
            return;
        }

        // Our own extensions (autoconsent, content blocker, Dark Reader, …) declare
        // `browser_specific_settings.duckduckgo` and need no Chrome shims. Keep in sync with
        // `WKWebExtension.needsChromeCompatibility`.
        try {
            var manifest = api.runtime && typeof api.runtime.getManifest === "function" ? api.runtime.getManifest() : undefined;
            var settings = manifest && manifest.browser_specific_settings;
            if (settings && settings.duckduckgo) {
                return;
            }
        } catch (error) {
            // A page that cannot read its manifest is treated like any other extension page.
        }

        // Keep the `browser` and `chrome` globals on WebKit's namespace (see `WebExtensionNamespaceGlobalsGuard`).
        \(WebExtensionNamespaceGlobalsGuard.source)

        // Match the DuckDuckGo client-hint brand extensions can detect on Windows. Keep native
        // values when available; WebKit versions without this API get its low-entropy surface.
        // This changes JavaScript detection only, not HTTP client-hint headers.
        try {
            var navigator = globalThis.navigator;
            if (navigator) {
                var originalUAData = navigator.userAgentData;
                var existingBrands = originalUAData ? originalUAData.brands : [];
                var hasDuckDuckGoBrand = existingBrands.some(function(item) { return item.brand === "DuckDuckGo"; });
                if (!hasDuckDuckGoBrand) {
                    var chromeVersion = /Chrome[/]([0-9.]+)/.exec(navigator.userAgent || "");
                    var fullBrandVersion = chromeVersion ? chromeVersion[1] : "0.0.0.0";
                    var brandVersion = fullBrandVersion.split(".")[0];

                    function brandedList(list, version) {
                        var result = (list || []).map(function(item) { return { brand: item.brand, version: item.version }; });
                        if (!result.some(function(item) { return item.brand === "DuckDuckGo"; })) {
                            result.push({ brand: "DuckDuckGo", version: version });
                        }
                        return result;
                    }

                    var uaData = {
                        get brands() { return brandedList(existingBrands, brandVersion); },
                        get mobile() { return originalUAData ? originalUAData.mobile : false; },
                        get platform() { return originalUAData ? originalUAData.platform : "macOS"; },
                        toJSON: function() {
                            return { brands: this.brands, mobile: this.mobile, platform: this.platform };
                        },
                        getHighEntropyValues: async function(hints) {
                            if (hints === null || (typeof hints !== "object" && typeof hints !== "function")) {
                                throw new TypeError("Client hints must be an iterable object");
                            }
                            // Snapshot and convert the sequence before yielding, as native argument conversion does.
                            var requested = [];
                            for (var hint of hints) {
                                requested.push(`${hint}`);
                            }
                            var values = originalUAData && typeof originalUAData.getHighEntropyValues === "function"
                                ? await originalUAData.getHighEntropyValues(requested) : {};
                            var result = Object.assign({}, values, uaData.toJSON());
                            // A native implementation may deliberately withhold high-entropy values.
                            if (requested.indexOf("fullVersionList") !== -1 && (!originalUAData || values.fullVersionList !== undefined)) {
                                result.fullVersionList = brandedList(values.fullVersionList, fullBrandVersion);
                            }
                            return result;
                        }
                    };
                    Object.defineProperty(navigator, "userAgentData", {
                        configurable: true,
                        enumerable: true,
                        get: function() { return uaData; }
                    });
                }
            }
        } catch (error) {
            console.info("[DuckDuckGo] Could not expose the DuckDuckGo client-hint brand: " + error);
        }

        // `Symbol.dispose` and `Symbol.asyncDispose` (explicit resource management, `using`
        // declarations) ship in Chrome but not in this WebKit. TypeScript's `using` helpers throw
        // "Symbol.dispose is not defined." without them, which stops Bitwarden's SDK from unlocking
        // the vault. Defining them here, before any extension code runs, also lets generated code
        // that only attaches `[Symbol.dispose]` methods when the symbol exists do so. Only the
        // symbols are needed: the helpers do the disposing themselves.
        ["dispose", "asyncDispose"].forEach(function(name) {
            try {
                if (typeof Symbol[name] !== "symbol") {
                    Object.defineProperty(Symbol, name, {
                        value: Symbol("Symbol." + name),
                        writable: false, enumerable: false, configurable: false
                    });
                }
            } catch (error) {
                console.info("[DuckDuckGo] Could not define Symbol." + name + ": " + error);
            }
        });

        // Fixes for a single extension, for Chrome-only code no generic stub can cover. Each entry names
        // the extension, recognizes it by its manifest and applies its fix. A fix only changes how the
        // extension's own pages behave, so matching on fields another extension could copy gives nothing
        // away. Add an entry only for a problem seen in that extension, and say what it fixes.
        var extensionFixes = [
            {
                // Bitwarden's inline menu only loads its field button from `chrome-extension:`,
                // `moz-extension:` or `safari-web-extension:` URLs, so on `webkit-extension:` pages the
                // button never shows. Its "Log in with passkey" asks for its server's passkey from the
                // popup, which WebKit refuses in an extension page.
                name: "Bitwarden",
                matches: function(manifest) {
                    return manifest.homepage_url === "https://bitwarden.com";
                },
                apply: function() {
                    reportChromeExtensionProtocol();
                    routePasskeyRequestsToApp();
                }
            },
            {
                // Proton's server turns on desktop features such as biometric unlock (`PassDesktopUnlock`)
                // only for the extension identifiers it knows, and Proton Pass names itself with
                // `runtime.id`. Ours is WebKit's identifier, which stays private, so `runtime.id` can't
                // report a stable Chrome identifier. Only the feature flags request carries the Chrome
                // identifier instead; no web page sees it.
                name: "Proton Pass",
                matches: function(manifest) {
                    var connectable = manifest.externally_connectable;
                    return Boolean(connectable) && Array.isArray(connectable.matches)
                        && connectable.matches.indexOf("https://pass.proton.me/*") !== -1;
                },
                apply: sendChromeIdentifierWithFeatureFlagsRequest
            },
            {
                // RoboForm offers to save a login when the page it was typed into navigates with
                // Chrome's `transitionType` `link` or `form_submit`. WebKit's `webNavigation.onCommitted`
                // sends no `transitionType`, so RoboForm never offers to save.
                name: "RoboForm",
                matches: function(manifest) {
                    var connectable = manifest.externally_connectable;
                    return Boolean(connectable) && Array.isArray(connectable.matches)
                        && connectable.matches.indexOf("https://*.roboform.com/*") !== -1;
                },
                apply: reportLinkTransitionOnCommit
            }
        ];

        // `URL` reports `chrome-extension:` as the protocol of `webkit-extension:` URLs. `href`, `origin`
        // and navigation keep the real scheme, and setting the protocol to `chrome-extension:` writes the
        // real one, so a URL rebuilt from its parts still loads.
        function reportChromeExtensionProtocol() {
            var urlProtocol = globalThis.URL && Object.getOwnPropertyDescriptor(globalThis.URL.prototype, "protocol");
            if (!urlProtocol || typeof urlProtocol.get !== "function" || typeof urlProtocol.set !== "function"
                || !urlProtocol.configurable) {
                return;
            }
            Object.defineProperty(globalThis.URL.prototype, "protocol", {
                get: function() {
                    var value = urlProtocol.get.call(this);
                    return value === "webkit-extension:" ? "chrome-extension:" : value;
                },
                set: function(value) {
                    urlProtocol.set.call(this, value === "chrome-extension:" ? "webkit-extension:" : value);
                },
                enumerable: urlProtocol.enumerable,
                configurable: true
            });
        }

        // WebKit refuses a passkey request from an extension page, because a `webkit-extension:` origin
        // matches no RP ID. `navigator.credentials.get` sends a request that names an RP ID to the app,
        // which makes it only for the extensions it allows. The answer is shaped like a
        // `PublicKeyCredential` and passes `instanceof`. A conditional (autofill) request, or one without
        // an RP ID, goes to WebKit as before. An abort signal doesn't cancel a request already sent.
        // The method is replaced on `CredentialsContainer.prototype`: WebKit can discard the wrapper of
        // `navigator.credentials` and make a new one, which loses a property set on the old one.
        function routePasskeyRequestsToApp() {
            var container = globalThis.CredentialsContainer && globalThis.CredentialsContainer.prototype;
            var handlers = globalThis.webkit && globalThis.webkit.messageHandlers;
            var handler = handlers && handlers["\(Self.passkeyMessageHandlerName)"];
            if (!container || typeof container.get !== "function" || !handler
                || typeof globalThis.PublicKeyCredential !== "function"
                || typeof globalThis.AuthenticatorAssertionResponse !== "function"
                || typeof globalThis.btoa !== "function" || typeof globalThis.atob !== "function") {
                return;
            }
            var originalGet = container.get;

            function bytesOf(source) {
                if (source instanceof ArrayBuffer) {
                    return new Uint8Array(source);
                }
                if (ArrayBuffer.isView(source)) {
                    return new Uint8Array(source.buffer, source.byteOffset, source.byteLength);
                }
                throw new TypeError("Expected an ArrayBuffer or a view of one");
            }

            function toBase64URL(source) {
                var bytes = bytesOf(source);
                var binary = "";
                for (var index = 0; index < bytes.length; index++) {
                    binary += String.fromCharCode(bytes[index]);
                }
                return globalThis.btoa(binary).split("+").join("-").split("/").join("_").split("=").join("");
            }

            function fromBase64URL(string) {
                var binary = globalThis.atob(string.split("-").join("+").split("_").join("/"));
                var bytes = new Uint8Array(binary.length);
                for (var index = 0; index < binary.length; index++) {
                    bytes[index] = binary.charCodeAt(index);
                }
                return bytes.buffer;
            }

            function setValue(object, name, value) {
                Object.defineProperty(object, name, { value: value, enumerable: true, configurable: true });
            }

            function makeCredential(reply, requestsPRF) {
                var response = Object.create(globalThis.AuthenticatorAssertionResponse.prototype);
                setValue(response, "clientDataJSON", fromBase64URL(reply.clientDataJSON));
                setValue(response, "authenticatorData", fromBase64URL(reply.authenticatorData));
                setValue(response, "signature", fromBase64URL(reply.signature));
                setValue(response, "userHandle", typeof reply.userHandle === "string" ? fromBase64URL(reply.userHandle) : null);

                var extensionResults = {};
                if (requestsPRF) {
                    extensionResults.prf = typeof reply.prfFirst === "string"
                        ? { results: { first: fromBase64URL(reply.prfFirst) } } : {};
                }

                var credential = Object.create(globalThis.PublicKeyCredential.prototype);
                setValue(credential, "id", reply.id);
                setValue(credential, "rawId", fromBase64URL(reply.id));
                setValue(credential, "type", "public-key");
                setValue(credential, "authenticatorAttachment", reply.attachment);
                setValue(credential, "response", response);
                setValue(credential, "getClientExtensionResults", function() { return extensionResults; });
                // WebAuthn's `AuthenticationResponseJSON`, as Chrome's `PublicKeyCredential.toJSON()` returns it:
                // binary values, the PRF result included, are base64url.
                setValue(credential, "toJSON", function() {
                    var responseJSON = {
                        clientDataJSON: reply.clientDataJSON,
                        authenticatorData: reply.authenticatorData,
                        signature: reply.signature
                    };
                    if (typeof reply.userHandle === "string") {
                        responseJSON.userHandle = reply.userHandle;
                    }
                    var extensionResultsJSON = {};
                    if (requestsPRF) {
                        extensionResultsJSON.prf = typeof reply.prfFirst === "string"
                            ? { results: { first: reply.prfFirst } } : {};
                    }
                    return {
                        id: reply.id,
                        rawId: reply.id,
                        response: responseJSON,
                        authenticatorAttachment: reply.attachment,
                        clientExtensionResults: extensionResultsJSON,
                        type: "public-key"
                    };
                });
                return credential;
            }

            function routedGet(options) {
                var publicKey = options && options.publicKey;
                if (!publicKey || typeof publicKey.rpId !== "string" || options.mediation === "conditional") {
                    return originalGet.apply(this, arguments);
                }
                var request;
                var requestsPRF = false;
                try {
                    request = { rpId: publicKey.rpId, challenge: toBase64URL(publicKey.challenge) };
                    if (Array.isArray(publicKey.allowCredentials)) {
                        request.allowCredentials = publicKey.allowCredentials.map(function(descriptor) {
                            return toBase64URL(descriptor.id);
                        });
                    }
                    if (typeof publicKey.userVerification === "string") {
                        request.userVerification = publicKey.userVerification;
                    }
                    var prf = publicKey.extensions && publicKey.extensions.prf;
                    if (prf) {
                        requestsPRF = true;
                        if (prf.eval && prf.eval.first) {
                            request.prfFirst = toBase64URL(prf.eval.first);
                        }
                    }
                } catch (error) {
                    return Promise.reject(error);
                }
                return handler.postMessage(request).then(function(reply) {
                    return makeCredential(reply, requestsPRF);
                }, function(error) {
                    if (error && error.message === "TypeError") {
                        throw new TypeError("The passkey request is malformed.");
                    }
                    throw new DOMException("The operation either timed out or was not allowed.", "NotAllowedError");
                });
            }

            Object.defineProperty(container, "get", {
                value: routedGet, writable: true, enumerable: true, configurable: true
            });
        }

        // Proton Pass fetches `<API URL>/feature/v2/frontend` with a `webExtensionId` query parameter set
        // to the first word of `runtime.id`. That request goes out with the parameter set to the Chrome
        // identifier of the manifest `key` instead, derived as `WKWebExtension.chromeExtensionIdentifier`
        // derives it. Every other request, and this one when there is no identifier, goes through as is.
        function sendChromeIdentifierWithFeatureFlagsRequest(manifest) {
            var featureFlagsPath = "/feature/v2/frontend";
            var originalFetch = globalThis.fetch;
            var publicKey = decodedManifestKey(manifest);
            if (typeof originalFetch !== "function" || publicKey === null) {
                return;
            }
            var chromeIdentifier = null;

            function isRequest(input) {
                return typeof globalThis.Request === "function" && input instanceof globalThis.Request;
            }

            // The request's URL when it asks for the feature flags as `runtime.id`, or `null`.
            function featureFlagsRequestURL(input) {
                try {
                    var href = typeof input === "string" ? input
                        : isRequest(input) ? input.url
                        : typeof globalThis.URL === "function" && input instanceof globalThis.URL ? input.href
                        : null;
                    if (href === null || href.indexOf(featureFlagsPath) === -1) {
                        return null;
                    }
                    var url = globalThis.location ? new URL(href, globalThis.location.href) : new URL(href);
                    var runtimeIdentifier = typeof api.runtime.id === "string" ? api.runtime.id.split(" ")[0] : "";
                    if (!url.pathname.endsWith(featureFlagsPath) || runtimeIdentifier === ""
                        || url.searchParams.get("webExtensionId") !== runtimeIdentifier) {
                        return null;
                    }
                    return url;
                } catch (error) {
                    return null;
                }
            }

            globalThis.fetch = function(input) {
                var url = featureFlagsRequestURL(input);
                if (url === null) {
                    return originalFetch.apply(this, arguments);
                }
                var target = this;
                var args = Array.prototype.slice.call(arguments);
                chromeIdentifier = chromeIdentifier || chromeIdentifierOfKey(publicKey);
                return chromeIdentifier.then(function(identifier) {
                    if (identifier !== null) {
                        try {
                            url.searchParams.set("webExtensionId", identifier);
                            args[0] = isRequest(input) ? new Request(url.href, input) : url.href;
                        } catch (error) {
                            args[0] = input;
                        }
                    }
                    return originalFetch.apply(target, args);
                });
            };
        }

        // `webNavigation.onCommitted` listeners get `transitionType` `link` and empty `transitionQualifiers`
        // when WebKit leaves them out. WebKit doesn't say how a navigation started, and `link` is what
        // Chrome reports for most navigations a page starts, including the ones scripts start after a
        // login. Each listener is registered through one wrapper, so removing it finds that wrapper.
        function reportLinkTransitionOnCommit() {
            var onCommitted = api.webNavigation && api.webNavigation.onCommitted;
            if (!onCommitted || typeof onCommitted.addListener !== "function"
                || typeof onCommitted.removeListener !== "function" || typeof onCommitted.hasListener !== "function") {
                return;
            }
            var addListener = onCommitted.addListener;
            var removeListener = onCommitted.removeListener;
            var hasListener = onCommitted.hasListener;
            var wrappers = new WeakMap();
            function wrapperFor(listener) {
                if (typeof listener !== "function") {
                    return listener;
                }
                var wrapper = wrappers.get(listener);
                if (wrapper === undefined) {
                    wrapper = function(details) {
                        if (details && typeof details === "object" && details.transitionType === undefined) {
                            details.transitionType = "link";
                            details.transitionQualifiers = details.transitionQualifiers || [];
                        }
                        return listener.apply(this, arguments);
                    };
                    wrappers.set(listener, wrapper);
                }
                return wrapper;
            }
            define(onCommitted, "addListener", function(listener) {
                var args = Array.prototype.slice.call(arguments);
                args[0] = wrapperFor(listener);
                return addListener.apply(onCommitted, args);
            });
            define(onCommitted, "removeListener", function(listener) {
                return removeListener.call(onCommitted, wrapperFor(listener));
            });
            define(onCommitted, "hasListener", function(listener) {
                return hasListener.call(onCommitted, wrapperFor(listener));
            });
        }

        // The bytes of the manifest `key` (base64-encoded DER), or `null` when there is none.
        function decodedManifestKey(manifest) {
            if (typeof manifest.key !== "string" || manifest.key === "" || typeof globalThis.atob !== "function") {
                return null;
            }
            var binary;
            try {
                binary = globalThis.atob(manifest.key);
            } catch (error) {
                return null;
            }
            var bytes = new Uint8Array(binary.length);
            for (var index = 0; index < binary.length; index++) {
                bytes[index] = binary.charCodeAt(index);
            }
            return bytes.length > 0 ? bytes : null;
        }

        // Chrome's identifier for a public key: the first 16 bytes of its SHA-256 digest in hex, with the
        // digits 0-f written as the letters a-p. Resolves `null` when the digest can't be computed.
        function chromeIdentifierOfKey(publicKey) {
            var letters = "abcdefghijklmnop";
            return Promise.resolve()
                .then(function() { return globalThis.crypto.subtle.digest("SHA-256", publicKey); })
                .then(function(digest) {
                    var hash = new Uint8Array(digest);
                    var identifier = "";
                    for (var index = 0; index < 16; index++) {
                        identifier += letters[hash[index] >> 4] + letters[hash[index] & 15];
                    }
                    return identifier;
                })
                .catch(function() { return null; });
        }

        // Namespaces WebKit does not define at all. Without a "kind" the namespace becomes a
        // generic nestable stub; "offscreen", "privacy" and "idle" are purpose-shaped (see
        // makeOffscreen, makePrivacy and makeIdle below).
        var missingNamespaces = [
            { name: "notifications" },
            { name: "offscreen", kind: "offscreen" },
            { name: "downloads", kind: "downloads" },
            { name: "idle", kind: "idle" },
            { name: "management" },
            { name: "privacy", kind: "privacy" },
            { name: "browsingData" },
            { name: "topSites" },
            { name: "sidePanel" },
            { name: "gcm" }
        ];

        // Members missing from namespaces that WebKit does implement, addressed by dotted path.
        // A "namespace" member becomes a nestable stub, an "event" member an addListener object,
        // "managedStorage" a purpose-shaped stub (see makeManagedStorage below), and "constants" the
        // literal value carried by the entry.
        var missingMembers = [
            { path: "storage.managed", kind: "managedStorage" },
            { path: "webNavigation.onCreatedNavigationTarget", kind: "event" },
            { path: "webNavigation.onHistoryStateUpdated", kind: "event" },
            { path: "webNavigation.onTabReplaced", kind: "event" },
            { path: "runtime.onSuspend", kind: "event" },
            { path: "runtime.onUpdateAvailable", kind: "event" },
            { path: "runtime.getContexts", kind: "getContexts" }
        ];

        // The enum-like constants Chrome hangs off its namespaces, with Chrome's documented values.
        // Extension code dereferences these as call arguments — Bitwarden passes
        // `world: chrome.scripting.ExecutionWorld.ISOLATED` to `scripting.executeScript` — and WebKit
        // implements the call but not the constant, so the argument throws before the call happens.
        // Only the constants the supported extensions actually read are listed here.
        var missingConstants = [
            { path: "scripting.ExecutionWorld", value: { ISOLATED: "ISOLATED", MAIN: "MAIN" } },
            { path: "tabs.TAB_ID_NONE", value: -1 },
            { path: "windows.WINDOW_ID_NONE", value: -1 },
            { path: "windows.WINDOW_ID_CURRENT", value: -2 },
            {
                path: "runtime.ContextType",
                value: {
                    TAB: "TAB", POPUP: "POPUP", BACKGROUND: "BACKGROUND", OFFSCREEN_DOCUMENT: "OFFSCREEN_DOCUMENT",
                    SIDE_PANEL: "SIDE_PANEL", DEVELOPER_TOOLS: "DEVELOPER_TOOLS"
                }
            }
        ];

        // Constants are installed exactly like the members above — same "is it missing?" check, same
        // `define` — so they join that list rather than getting a loop of their own.
        missingConstants.forEach(function(constant) {
            missingMembers.push({ path: constant.path, kind: "constants", value: constant.value });
        });

        var retentionPropertyName = "\(Self.retentionPropertyName)";
        var eventNamePattern = /^on[A-Z]/;
        var stubDescription = "[DuckDuckGo API stub]";

        // WebKit hands out short-lived wrapper objects for its native namespaces and throws away
        // anything we added to one as soon as JavaScript stops referencing it. Parking every
        // decorated object here keeps both the wrapper and its stubs alive for the whole session.
        var retained = globalThis[retentionPropertyName];
        if (!Array.isArray(retained)) {
            retained = [];
            try {
                Object.defineProperty(globalThis, retentionPropertyName, {
                    value: retained,
                    writable: false,
                    enumerable: false,
                    configurable: true
                });
            } catch (error) {
                globalThis[retentionPropertyName] = retained;
            }
        }

        function retain(object) {
            // `globalThis` outlives everything, so keeping it here would only add noise.
            if (object && object !== globalThis && retained.indexOf(object) === -1) {
                retained.push(object);
            }
        }

        retain(api);

        // Runs once `retain` works, since a fix may decorate a WebKit namespace object.
        (function applyExtensionFixes() {
            var manifest = null;
            try {
                manifest = api.runtime && typeof api.runtime.getManifest === "function" ? api.runtime.getManifest() : null;
            } catch (error) {
                return;
            }
            if (manifest === null || typeof manifest !== "object") {
                return;
            }
            extensionFixes.forEach(function(fix) {
                try {
                    if (fix.matches(manifest)) {
                        fix.apply(manifest);
                    }
                } catch (error) {
                    console.info("[DuckDuckGo] Could not apply the " + fix.name + " fix: " + error);
                }
            });
        })();

        // Reports a stub call through `WebExtensionAPICompatibilityScript`, which runs first in the same
        // pages. Without it, nothing is reported.
        function reportAPI(kind, path) {
            try {
                var report = globalThis["\(WebExtensionAPICompatibilityScript.reportFunctionName)"];
                if (typeof path === "string" && typeof report === "function") {
                    report(kind, path);
                }
            } catch (error) {
                // Reporting must never disturb the page.
            }
        }

        // Hands a trailing Chrome-style callback its value once, out of band, so a throwing
        // callback cannot take down the caller. Its error is thrown again from a timer, where it
        // surfaces as an uncaught error the page and the compatibility log can see.
        function invokeCallback(callback, value) {
            Promise.resolve().then(function() {
                try {
                    callback(value);
                } catch (error) {
                    setTimeout(function() {
                        throw error;
                    }, 0);
                }
            });
        }

        // A stubbed API method that answers with `makeValue()`, promise-style and callback-style.
        function makeResolver(makeValue) {
            return function() {
                var value = makeValue();
                var callback = arguments.length > 0 ? arguments[arguments.length - 1] : undefined;
                if (typeof callback === "function") {
                    invokeCallback(callback, value);
                }
                return Promise.resolve(value);
            };
        }

        // Hands a trailing callback the value the promise settles with, and returns the promise, the
        // way Chrome's dual-style APIs behave. The callback stays silent if the promise rejects.
        function answerBothStyles(promise, callback) {
            if (typeof callback === "function") {
                promise.then(function(value) {
                    invokeCallback(callback, value);
                }, function(error) {
                    invokeCallbackWithError(callback, error);
                });
            }
            return promise;
        }

        // Calls `callback` with no value and the failure in `runtime.lastError` while it runs, as Chrome
        // reports a failed call to a callback.
        function invokeCallbackWithError(callback, error) {
            Promise.resolve().then(function() {
                var runtime = api.runtime;
                var previous = runtime ? Object.getOwnPropertyDescriptor(runtime, "lastError") : undefined;
                var message = error && error.message ? String(error.message) : String(error);
                try {
                    if (runtime) {
                        Object.defineProperty(runtime, "lastError", { value: { message: message }, configurable: true });
                    }
                } catch (defineError) {
                    // A runtime that won't take `lastError` still gets its callback called.
                }
                try {
                    callback(undefined);
                } catch (callbackError) {
                    setTimeout(function() {
                        throw callbackError;
                    }, 0);
                } finally {
                    try {
                        if (previous) {
                            Object.defineProperty(runtime, "lastError", previous);
                        } else if (runtime) {
                            delete runtime.lastError;
                        }
                    } catch (restoreError) {
                        // Nothing to restore.
                    }
                }
            });
        }

        // `path`, when given, names the API for the compatibility log: registering a listener counts
        // as using a stub. The events inside working shims pass no path.
        function makeEvent(path) {
            return {
                addListener: function() {
                    reportAPI("stubbed", path === undefined ? undefined : path + ".addListener");
                },
                removeListener: function() {},
                hasListener: function() {
                    return false;
                },
                hasListeners: function() {
                    return false;
                }
            };
        }

        // A callable, infinitely nestable placeholder: `chrome.privacy.services.passwordSavingEnabled.get()`
        // resolves through it without ever throwing, and any `onSomething` property is an event object.
        // `path` is the stub's API path, reported when it is called; reading a property is not a use.
        // A namespace (`isNamespace`) is an object, like Chrome's, so only its members can be called.
        function makeStub(path, isNamespace) {
            var children = Object.create(null);

            return new Proxy(isNamespace ? {} : function() {}, {
                get: function(target, property) {
                    if (property === "then") {
                        // Never look like a thenable: awaiting or resolving a namespace must not hang.
                        return undefined;
                    }
                    if (property === Symbol.toPrimitive) {
                        return function() {
                            return stubDescription;
                        };
                    }
                    if (property === "toString") {
                        return function() {
                            return stubDescription;
                        };
                    }
                    if (typeof property !== "string") {
                        return undefined;
                    }
                    if (!isNamespace && (property === "call" || property === "apply" || property === "bind")) {
                        // `stub.call(...)` is a call of the stub itself: the function's own methods must
                        // not extend the API path, or `chrome.downloads.download.call(...)` would be
                        // reported as `chrome.downloads.download.call`.
                        return Reflect.get(target, property);
                    }
                    if (!(property in children)) {
                        var childPath = path + "." + property;
                        children[property] = eventNamePattern.test(property) ? makeEvent(childPath) : makeStub(childPath);
                    }
                    return children[property];
                },
                apply: function(target, thisArgument, argumentsList) {
                    // `JSON.stringify` and `valueOf()` call these on any object; they are not API use.
                    if (!/\\.(toJSON|valueOf)$/.test(path)) {
                        reportAPI("stubbed", path);
                    }
                    // Support both API styles: hand `undefined` to a trailing callback, and return a
                    // promise for callers that await instead.
                    var callback = argumentsList.length > 0 ? argumentsList[argumentsList.length - 1] : undefined;
                    if (typeof callback === "function") {
                        invokeCallback(callback, undefined);
                    }
                    return Promise.resolve(undefined);
                }
            });
        }

        // `storage.managed` needs more than the generic stub: Chrome resolves `get()` to an object
        // (empty when no policy is set) and extensions read a key straight off the result, so
        // resolving to `undefined` would throw at their call site rather than ours. Every call gets
        // a fresh object, so a caller mutating one result cannot leak into the next.
        function makeManagedStorage() {
            return {
                get: makeResolver(function() {
                    return {};
                }),
                getBytesInUse: makeResolver(function() {
                    return 0;
                }),
                onChanged: makeEvent()
            };
        }

        // Resolves a document URL against the background page, the way the page itself would.
        function resolveDocumentURL(url) {
            return new URL(url === undefined || url === null ? "" : String(url), globalThis.location.href).href;
        }

        var offscreenReasonNames = [
            "TESTING", "AUDIO_PLAYBACK", "IFRAME_SCRIPTING", "DOM_SCRAPING", "BLOBS", "DOM_PARSER",
            "USER_MEDIA", "DISPLAY_MEDIA", "WEB_RTC", "CLIPBOARD", "LOCAL_STORAGE", "WORKERS",
            "BATTERY_STATUS", "MATCH_MEDIA", "GEOLOCATION"
        ];

        // URL of the offscreen document this page opened, which `runtime.getContexts` reports, and the
        // promise `runtime.getContexts` waits for: it settles once that document loads, times out or closes.
        var offscreenDocumentURL = null;
        var offscreenDocumentCreation = null;
        var settleOffscreenDocumentCreation = function() {};
        // Each document gets its own identifier, as in Chrome, so a lookup by a closed document's
        // identifier doesn't find its replacement.
        var offscreenDocumentID = null;
        var offscreenDocumentCount = 0;

        // `chrome.offscreen` is the one stub that does real work. Bitwarden copies to the clipboard
        // by opening an offscreen document, sending it a message and closing it again, so a no-op
        // `createDocument` makes "copy password" do nothing at all. An extension iframe inside the
        // background page is itself an extension page with the full API: the offscreen page's
        // `runtime.onMessage` listeners run there and messages from the background page reach them.
        // Whether the clipboard write from that hidden frame is allowed under WebKit has not been
        // measured — this turns a silent no-op into a real attempt whose outcome shows up in the
        // extension's own logs.
        function makeOffscreen() {
            var documentFrame = null;
            var loadTimeoutInMilliseconds = 5000;

            var reason = {};
            offscreenReasonNames.forEach(function(name) {
                reason[name] = name;
            });

            var offscreen = {
                Reason: Object.freeze(reason),
                hasDocument: makeResolver(function() {
                    return documentFrame !== null;
                }),
                createDocument: function(parameters) {
                    var callback = arguments.length > 1 ? arguments[arguments.length - 1] : undefined;
                    if (documentFrame !== null) {
                        // Chrome's own wording, so an extension matching on the message still matches.
                        return Promise.reject(new Error("Only a single offscreen document may be created."));
                    }

                    var frame = document.createElement("iframe");
                    frame.setAttribute("hidden", "hidden");
                    frame.setAttribute("aria-hidden", "true");
                    frame.style.width = "0";
                    frame.style.height = "0";
                    frame.style.border = "0";
                    frame.src = resolveDocumentURL(parameters ? parameters.url : undefined);
                    documentFrame = frame;
                    offscreenDocumentURL = frame.src;
                    offscreenDocumentCount += 1;
                    offscreenDocumentID = "offscreen-" + offscreenDocumentCount;
                    (document.body || document.documentElement).appendChild(frame);

                    offscreenDocumentCreation = new Promise(function(resolve) {
                        settleOffscreenDocumentCreation = resolve;
                    });
                    var creation = offscreenDocumentCreation;

                    return new Promise(function(resolve) {
                        var isSettled = false;
                        function finish() {
                            if (isSettled) {
                                return;
                            }
                            isSettled = true;
                            if (offscreenDocumentCreation === creation) {
                                settleOffscreenDocumentCreation();
                            }
                            if (typeof callback === "function") {
                                invokeCallback(callback, undefined);
                            }
                            resolve(undefined);
                        }
                        frame.addEventListener("load", finish);
                        // A document that never loads must not leave the caller awaiting forever.
                        setTimeout(finish, loadTimeoutInMilliseconds);
                    });
                },
                closeDocument: function() {
                    var callback = arguments.length > 0 ? arguments[arguments.length - 1] : undefined;
                    if (documentFrame === null) {
                        return Promise.reject(new Error("No current offscreen document."));
                    }
                    var frame = documentFrame;
                    documentFrame = null;
                    offscreenDocumentURL = null;
                    offscreenDocumentCreation = null;
                    offscreenDocumentID = null;
                    // A lookup waiting for the closed document moves on to its replacement right away.
                    settleOffscreenDocumentCreation();
                    if (typeof frame.remove === "function") {
                        frame.remove();
                    } else if (frame.parentNode) {
                        frame.parentNode.removeChild(frame);
                    }
                    if (typeof callback === "function") {
                        invokeCallback(callback, undefined);
                    }
                    return Promise.resolve(undefined);
                }
            };

            // The namespace owns the open document, so it has to outlive the wrapper it hangs off.
            retain(offscreen);
            return offscreen;
        }

        // The `privacy.services` settings the stub answers for — the three Bitwarden turns off to
        // become the default password manager — and the one `storage.local` key holding the values
        // the extension has set, as `{ passwordSavingEnabled: false, ... }`. A setting that was never
        // set, or was cleared, is absent from that object.
        var privacySettingNames = ["passwordSavingEnabled", "autofillAddressEnabled", "autofillCreditCardEnabled"];
        var privacySettingsStorageKey = "__ddgPrivacySettings";

        // Keeps only the known settings, as booleans, so whatever sits under the key cannot reshape
        // the answers.
        function sanitizePrivacySettings(stored) {
            var settings = {};
            if (stored === null || typeof stored !== "object") {
                return settings;
            }
            privacySettingNames.forEach(function(name) {
                if (Object.prototype.hasOwnProperty.call(stored, name)) {
                    settings[name] = stored[name] === true;
                }
            });
            return settings;
        }

        // Calls a `storage.local` method and settles once, whichever way the host answers: through the
        // trailing callback, through a returned promise, or both.
        function callStorageArea(area, methodName, argument) {
            return new Promise(function(resolve, reject) {
                var isSettled = false;
                function finish(value) {
                    if (!isSettled) {
                        isSettled = true;
                        resolve(value);
                    }
                }
                function fail(error) {
                    if (!isSettled) {
                        isSettled = true;
                        reject(error);
                    }
                }
                try {
                    var result = area[methodName](argument, finish);
                    if (result && typeof result.then === "function") {
                        result.then(finish, fail);
                    }
                } catch (error) {
                    fail(error);
                }
            });
        }

        // The state shared by the three settings. `storage.local` is shared by every page of the
        // extension and survives a restart, like the browser setting it stands in for; when it is
        // unavailable, or a call to it fails, the settings live in memory for this page instead so
        // nothing ever throws. Operations run one after another, so a `set` that follows another
        // `set` reads the state the first one wrote rather than racing it.
        function makePrivacySettingsStore() {
            var memory = {};
            var queue = Promise.resolve();

            function storageArea() {
                var storage = api.storage;
                var local = storage ? storage.local : undefined;
                if (!local || typeof local.get !== "function" || typeof local.set !== "function") {
                    return null;
                }
                return local;
            }

            function enqueue(operation) {
                var result = queue.then(operation);
                queue = result.catch(function() {});
                return result;
            }

            function readSettings() {
                var area = storageArea();
                if (area === null) {
                    return Promise.resolve(sanitizePrivacySettings(memory));
                }
                return callStorageArea(area, "get", privacySettingsStorageKey).then(function(items) {
                    if (items === null || typeof items !== "object") {
                        // A failed callback-style read answers `undefined`; keep what this page knows.
                        return sanitizePrivacySettings(memory);
                    }
                    return sanitizePrivacySettings(items[privacySettingsStorageKey]);
                }, function(error) {
                    console.info("[DuckDuckGo] Could not read the privacy settings: " + error);
                    return sanitizePrivacySettings(memory);
                });
            }

            function writeSettings(settings) {
                memory = sanitizePrivacySettings(settings);
                var area = storageArea();
                if (area === null) {
                    return Promise.resolve(undefined);
                }
                var items = {};
                items[privacySettingsStorageKey] = sanitizePrivacySettings(settings);
                return callStorageArea(area, "set", items).then(function() {
                    return undefined;
                }, function(error) {
                    console.info("[DuckDuckGo] Could not store the privacy settings: " + error);
                    return undefined;
                });
            }

            return {
                read: function() {
                    return enqueue(readSettings);
                },
                update: function(mutate) {
                    return enqueue(function() {
                        return readSettings().then(function(settings) {
                            mutate(settings);
                            return writeSettings(settings);
                        });
                    });
                }
            };
        }

        // The settings as this page stores them, when the app does not keep them. Nothing stored means
        // the browser default: enabled, and the extension could take control of it. Once the extension
        // sets a value it controls the setting, which is what Bitwarden checks for —
        // `controlled_by_this_extension` with `value === false`.
        function makeStoredPrivacySettings() {
            var store = makePrivacySettingsStore();
            return {
                details: function(name) {
                    return store.read().then(function(settings) {
                        if (Object.prototype.hasOwnProperty.call(settings, name)) {
                            return { value: settings[name], levelOfControl: "controlled_by_this_extension" };
                        }
                        return { value: true, levelOfControl: "controllable_by_this_extension" };
                    });
                },
                set: function(name, value) {
                    return store.update(function(settings) {
                        settings[name] = value;
                    });
                },
                clear: function(name) {
                    return store.update(function(settings) {
                        delete settings[name];
                    });
                }
            };
        }

        var privacyMessageHandlerName = "\(Self.privacyMessageHandlerName)";
        var privacyLevelsOfControl = ["not_controllable", "controlled_by_other_extensions",
                                      "controllable_by_this_extension", "controlled_by_this_extension"];

        function privacyMessageHandler() {
            try {
                var handlers = globalThis.webkit && globalThis.webkit.messageHandlers;
                var handler = handlers && handlers[privacyMessageHandlerName];
                return handler && typeof handler.postMessage === "function" ? handler : null;
            } catch (error) {
                return null;
            }
        }

        // The settings as the app keeps them. The app knows every extension's settings, so it answers
        // the level of control, including `controlled_by_other_extensions`, and refuses a `set` from an
        // extension that may not control the setting.
        function makeAppPrivacySettings(handler) {
            function post(message) {
                try {
                    return Promise.resolve(handler.postMessage(message));
                } catch (error) {
                    return Promise.reject(error);
                }
            }

            return {
                details: function(name) {
                    return post({ action: "get", setting: name }).then(function(details) {
                        if (details !== null && typeof details === "object"
                            && privacyLevelsOfControl.indexOf(details.levelOfControl) !== -1) {
                            return { value: details.value === true, levelOfControl: details.levelOfControl };
                        }
                        return { value: true, levelOfControl: "not_controllable" };
                    }, function() {
                        return { value: true, levelOfControl: "not_controllable" };
                    });
                },
                set: function(name, value) {
                    return post({ action: "set", setting: name, value: value }).then(function() {
                        return undefined;
                    });
                },
                clear: function(name) {
                    return post({ action: "clear", setting: name }).then(function() {
                        return undefined;
                    });
                }
            };
        }

        // One `ChromeSetting`, answering through a promise and a trailing callback.
        function makeChromeSetting(settings, name) {
            function trailingCallback(argumentsList) {
                var last = argumentsList.length > 0 ? argumentsList[argumentsList.length - 1] : undefined;
                return typeof last === "function" ? last : undefined;
            }

            return {
                get: function() {
                    return answerBothStyles(settings.details(name), trailingCallback(arguments));
                },
                set: function(details) {
                    var value = details !== null && typeof details === "object" ? Boolean(details.value) : false;
                    return answerBothStyles(settings.set(name, value), trailingCallback(arguments));
                },
                clear: function() {
                    return answerBothStyles(settings.clear(name), trailingCallback(arguments));
                },
                onChange: makeEvent()
            };
        }

        // `chrome.privacy` with working `services` settings; `network` and `websites` stay generic
        // stubs so other code paths that touch them keep running.
        function makePrivacy() {
            var handler = privacyMessageHandler();
            var settings = handler !== null ? makeAppPrivacySettings(handler) : makeStoredPrivacySettings();
            var services = {};
            privacySettingNames.forEach(function(name) {
                services[name] = makeChromeSetting(settings, name);
            });

            var privacy = {
                services: services,
                network: makeStub("privacy.network"),
                websites: makeStub("privacy.websites")
            };

            retain(privacy);
            return privacy;
        }

        var idleMessageHandlerName = "\(Self.idleMessageHandlerName)";
        var idleStates = ["active", "idle", "locked"];
        var idleDefaultDetectionInterval = 60;
        // Chrome's lower bound for a detection interval, in seconds.
        var idleMinimumDetectionInterval = 15;
        var idlePollIntervalInMilliseconds = 15000;

        function clampIdleDetectionInterval(seconds) {
            var value = Math.floor(Number(seconds));
            return isFinite(value) ? Math.max(idleMinimumDetectionInterval, value) : idleDefaultDetectionInterval;
        }

        // Asks the app for the idle state. Never rejects: no handler, a failed reply or an unknown
        // answer all read as `active`.
        function askForIdleState(detectionInterval) {
            try {
                var handlers = globalThis.webkit && globalThis.webkit.messageHandlers;
                var handler = handlers && handlers[idleMessageHandlerName];
                if (!handler || typeof handler.postMessage !== "function") {
                    return Promise.resolve("active");
                }
                return Promise.resolve(handler.postMessage({ detectionInterval: detectionInterval })).then(function(state) {
                    return idleStates.indexOf(state) !== -1 ? state : "active";
                }, function() {
                    return "active";
                });
            } catch (error) {
                return Promise.resolve("active");
            }
        }

        // `chrome.idle`. While `onStateChanged` has listeners, a single timer polls the app and the
        // listeners hear about changes only; the state before the first answer is `active`.
        function makeIdle() {
            var detectionInterval = idleDefaultDetectionInterval;
            var listeners = [];
            var timer = null;
            var lastState = "active";
            var isPolling = false;

            function poll() {
                if (isPolling) {
                    return;
                }
                isPolling = true;
                askForIdleState(detectionInterval).then(function(state) {
                    isPolling = false;
                    if (state === lastState) {
                        return;
                    }
                    lastState = state;
                    listeners.slice().forEach(function(listener) {
                        try {
                            listener(state);
                        } catch (error) {
                            console.info("[DuckDuckGo] An idle.onStateChanged listener threw: " + error);
                        }
                    });
                });
            }

            var idle = {
                queryState: function(seconds) {
                    var callback = arguments.length > 1 ? arguments[arguments.length - 1] : undefined;
                    return answerBothStyles(askForIdleState(clampIdleDetectionInterval(seconds)), callback);
                },
                setDetectionInterval: function(seconds) {
                    detectionInterval = clampIdleDetectionInterval(seconds);
                },
                getAutoLockDelay: makeResolver(function() {
                    return 0;
                }),
                onStateChanged: {
                    addListener: function(listener) {
                        if (typeof listener !== "function" || listeners.indexOf(listener) !== -1) {
                            return;
                        }
                        listeners.push(listener);
                        if (timer === null) {
                            timer = setInterval(poll, idlePollIntervalInMilliseconds);
                        }
                    },
                    removeListener: function(listener) {
                        var index = listeners.indexOf(listener);
                        if (index === -1) {
                            return;
                        }
                        listeners.splice(index, 1);
                        if (listeners.length === 0 && timer !== null) {
                            clearInterval(timer);
                            timer = null;
                        }
                    },
                    hasListener: function(listener) {
                        return listeners.indexOf(listener) !== -1;
                    },
                    hasListeners: function() {
                        return listeners.length > 0;
                    }
                }
            };

            // The namespace owns the poll timer and the listeners, so it has to outlive the wrapper
            // it hangs off.
            retain(idle);
            return idle;
        }

        // Constants are handed out frozen, so an extension that walks one cannot reshape what the
        // next reader sees. Primitives — `tabs.TAB_ID_NONE` is just `-1` — pass straight through.
        function makeConstants(value) {
            return value !== null && typeof value === "object" ? Object.freeze(value) : value;
        }

        function makeDownloads() {
            var placeholder = makeStub("downloads", true);
            if (!\(downloadBridgeEnabled)) { return placeholder; }
            var listeners = new Set();
            var downloads = Object.create(placeholder);
            downloads.onChanged = {
                addListener: function(listener) { if (typeof listener === "function") { listeners.add(listener); } },
                removeListener: function(listener) { listeners.delete(listener); },
                hasListener: function(listener) { return listeners.has(listener); },
                hasListeners: function() { return listeners.size > 0; }
            };
            // Read the caller's options before it can reuse them. A throwing getter rejects the promise.
            async function snapshotDownloadOptions(options) {
                var keys = options && typeof options === "object" && !Array.isArray(options) ? Object.keys(options) : [];
                if (keys.length !== 2 || !keys.includes("url") || !keys.includes("filename")) {
                    throw new Error("Unsupported download options");
                }
                var url = options.url;
                var filename = options.filename;
                if (typeof url !== "string" || typeof filename !== "string" || filename.length > 255) {
                    throw new Error("Unsupported download options");
                }
                if (url.length > \(maximumDataURLLength) && /^data:/i.test(url)) {
                    throw new Error("Attachment data URL is too long");
                }
                return { url: url, filename: filename };
            }
            // Download events are scoped to the initiating page. The reply contains only the basename and ID.
            downloads.download = function(options, callback) {
                var promise = snapshotDownloadOptions(options).then(function(request) {
                    var handler = globalThis.webkit && globalThis.webkit.messageHandlers["\(Self.downloadMessageHandlerName)"];
                    if (!handler) { throw new Error("Extension downloads are unavailable"); }
                    return handler.postMessage(request);
                }).then(function(result) {
                    // A caller can register its listener after receiving the download ID.
                    setTimeout(function() {
                        listeners.forEach(function(listener) {
                            invokeCallback(listener, { id: result.id, filename: { current: result.filename }, state: { current: "complete" } });
                        });
                    }, 0);
                    return result.id;
                });
                return answerBothStyles(promise, callback);
            };
            return downloads;
        }

        // `runtime.getContexts` knows only the offscreen document the page opened through the stub above.
        // NordPass asks it before every `offscreen.createDocument`, and decrypts its vault in that document.
        // A document still loading is reported once it loads, so a caller never messages it before its
        // listeners exist.
        function makeGetContexts() {
            // Each `ContextFilter` list and the context field it matches.
            var filterFields = {
                contextIds: "contextId", contextTypes: "contextType", documentIds: "documentId",
                documentOrigins: "documentOrigin", documentUrls: "documentUrl", frameIds: "frameId",
                tabIds: "tabId", windowIds: "windowId"
            };

            function matches(context, filter) {
                if (!filter) {
                    return true;
                }
                if (typeof filter.incognito === "boolean" && filter.incognito !== context.incognito) {
                    return false;
                }
                return Object.keys(filterFields).every(function(key) {
                    if (!Array.isArray(filter[key])) {
                        return true;
                    }
                    var values = key === "documentUrls" ? filter[key].map(resolveDocumentURL) : filter[key];
                    return values.indexOf(context[filterFields[key]]) !== -1;
                });
            }

            function offscreenContexts(filter) {
                if (offscreenDocumentURL === null) {
                    return [];
                }
                var context = {
                    contextType: "OFFSCREEN_DOCUMENT",
                    contextId: offscreenDocumentID,
                    documentId: offscreenDocumentID,
                    tabId: -1,
                    windowId: -1,
                    // The document is its own top frame, as in Chrome.
                    frameId: 0,
                    documentUrl: offscreenDocumentURL,
                    documentOrigin: new URL(offscreenDocumentURL).origin,
                    incognito: false
                };
                return matches(context, filter) ? [context] : [];
            }

            // A document closed and replaced while the caller waited is waited for in turn. The answer is
            // built in the same step that confirms the document is the one that loaded.
            function contextsOnceLoaded(filter) {
                var creation = offscreenDocumentCreation;
                return Promise.resolve(creation).then(function() {
                    return offscreenDocumentCreation === creation ? offscreenContexts(filter) : contextsOnceLoaded(filter);
                });
            }

            return function(filter) {
                var callback = arguments.length > 1 ? arguments[arguments.length - 1] : undefined;
                return contextsOnceLoaded(filter).then(function(contexts) {
                    if (typeof callback === "function") {
                        invokeCallback(callback, contexts);
                    }
                    return contexts;
                });
            };
        }

        function makeMember(entry, path) {
            if (entry.kind === "downloads") {
                return makeDownloads();
            }
            if (entry.kind === "event") {
                return makeEvent(path);
            }
            if (entry.kind === "managedStorage") {
                return makeManagedStorage();
            }
            if (entry.kind === "offscreen") {
                return makeOffscreen();
            }
            if (entry.kind === "privacy") {
                return makePrivacy();
            }
            if (entry.kind === "idle") {
                return makeIdle();
            }
            if (entry.kind === "constants") {
                return makeConstants(entry.value);
            }
            if (entry.kind === "getContexts") {
                return makeGetContexts();
            }
            return makeStub(path);
        }

        function define(owner, key, value) {
            try {
                owner[key] = value;
                if (owner[key] === value) {
                    retain(owner);
                    return true;
                }
            } catch (error) {
                // A read-only or accessor-backed property; retry with defineProperty below.
            }
            try {
                Object.defineProperty(owner, key, {
                    value: value,
                    writable: true,
                    enumerable: true,
                    configurable: true
                });
                if (owner[key] === value) {
                    retain(owner);
                    return true;
                }
                return false;
            } catch (error) {
                return false;
            }
        }

        // `chrome.permissions` methods that answer like Chrome for permission names WebKit doesn't
        // know, where WebKit rejects the whole call. Calls WebKit accepts are left as they are.
        var invalidPermissionPattern = /is not a valid permission|invalid.*permission/i;
        var reportedUnknownPermissions = Object.create(null);
        var wrappedMarkerName = "__ddgWrapped";
        // `answerWithoutHost` is the answer for a descriptor that named only local permissions (see
        // below): they are always held, so `contains` and `request` succeed, and they cannot be
        // taken away, so `remove` reports that nothing was removed.
        var wrappedPermissionsMethods = [
            { name: "contains", unknownNameFails: true, answerWithoutHost: true },
            { name: "request", unknownNameFails: true, answerWithoutHost: true },
            { name: "remove", unknownNameFails: false, answerWithoutHost: false }
        ];

        // Permissions WebKit doesn't know, so they never reach it: asking WebKit would always answer
        // `false` or throw.
        //
        // Local permissions are implemented by this script and always granted. `permissions.onAdded`
        // doesn't fire for them, since WebKit owns that event.
        var localPermissionNames = \(jsArray(Self.localPermissionNames));
        // App permissions are implemented by the app, which asks the user and remembers the answer.
        // `privacy` lets an extension take over DuckDuckGo autofill.
        var appPermissionNames = \(jsArray(WebExtensionAppPermission.allCases.map(\.rawValue)));
        var permissionsMessageHandlerName = "\(Self.permissionsMessageHandlerName)";

        // Bitwarden reads text from its background or offscreen extension document when its clear timer fires.
        var clipboardReadPermission = "\(WebExtensionManifestPermission.clipboardRead.rawValue)";
        if (isAppPermission(clipboardReadPermission) && manifest &&
            [manifest.permissions, manifest.optional_permissions].some(function(names) {
                return Array.isArray(names) && names.includes(clipboardReadPermission);
            })) {
            var clipboard = globalThis.navigator && globalThis.navigator.clipboard;
            var clipboardHandlers = globalThis.webkit && globalThis.webkit.messageHandlers;
            var clipboardHandler = clipboardHandlers && clipboardHandlers["\(Self.clipboardReadMessageHandlerName)"];
            if (clipboard && typeof clipboard.readText === "function" && clipboardHandler) {
                var originalReadText = clipboard.readText.bind(clipboard);
                define(clipboard, "readText", async function() {
                    var text = await clipboardHandler.postMessage(null);
                    // Without an app grant, WebKit still handles a user-initiated paste under its own rules.
                    return typeof text === "string" ? text : originalReadText();
                });
            }
        }

        function isLocalPermission(name) {
            return localPermissionNames.indexOf(name) !== -1;
        }

        function isAppPermission(name) {
            return appPermissionNames.indexOf(name) !== -1;
        }

        // The descriptor to hand the host with the local and app names taken out, or the descriptor itself
        // when it names none, so a call without them reaches the host exactly as the caller made it.
        // `isEmpty` means nothing is left to ask the host about, `hasLocal` that it named a local
        // permission, and `appNames` are the app permissions it named.
        function splitPermissions(descriptor) {
            var names = descriptor && Array.isArray(descriptor.permissions) ? descriptor.permissions : null;
            var appNames = names === null ? [] : names.filter(isAppPermission);
            var hasLocal = names !== null && names.some(isLocalPermission);
            if (!hasLocal && appNames.length === 0) {
                return { descriptor: descriptor, isEmpty: false, hasLocal: false, appNames: appNames };
            }
            var stripped = {};
            Object.keys(descriptor).forEach(function(key) {
                stripped[key] = descriptor[key];
            });
            stripped.permissions = names.filter(function(name) {
                return !isLocalPermission(name) && !isAppPermission(name);
            });
            var origins = Array.isArray(descriptor.origins) ? descriptor.origins : [];
            return {
                descriptor: stripped,
                isEmpty: stripped.permissions.length === 0 && origins.length === 0,
                hasLocal: hasLocal,
                appNames: appNames
            };
        }

        function permissionsMessageHandler() {
            try {
                var handlers = globalThis.webkit && globalThis.webkit.messageHandlers;
                var handler = handlers && handlers[permissionsMessageHandlerName];
                return handler && typeof handler.postMessage === "function" ? handler : null;
            } catch (error) {
                return null;
            }
        }

        // Asks the app; never rejects, so a caller waiting on a callback always hears back. Without the
        // handler no app permission is held or granted.
        function askApp(message, fallback) {
            var handler = permissionsMessageHandler();
            if (handler === null) {
                return Promise.resolve(fallback);
            }
            try {
                return Promise.resolve(handler.postMessage(message)).catch(function() {
                    return fallback;
                });
            } catch (error) {
                return Promise.resolve(fallback);
            }
        }

        function askAppAbout(methodName, names) {
            return askApp({ action: methodName, permissions: names }, false).then(function(answer) {
                return answer === true;
            });
        }

        function isInvalidPermissionError(error) {
            if (error === undefined || error === null) {
                return false;
            }
            var message = error.message === undefined || error.message === null ? String(error) : String(error.message);
            return invalidPermissionPattern.test(message);
        }

        function reportUnknownPermission(name) {
            if (reportedUnknownPermissions[name]) {
                return;
            }
            reportedUnknownPermissions[name] = true;
            if (typeof name === "string") {
                reportAPI("missing", "permission:" + name);
            }
            console.info("[DuckDuckGo] The host does not implement the '" + name
                + "' permission; answering the way Chrome would instead of throwing");
        }

        // A promise either way, whether the host throws or rejects.
        function callPermissionsMethod(method, owner, descriptor) {
            try {
                return Promise.resolve(method.call(owner, descriptor));
            } catch (error) {
                return Promise.reject(error);
            }
        }

        // Asks the host about one descriptor, and whether it knew the names in it. Other errors pass through.
        function probePermissionsDescriptor(method, owner, descriptor, name) {
            return callPermissionsMethod(method, owner, descriptor).then(function(result) {
                return { isKnown: true, isSatisfied: result === true };
            }, function(error) {
                if (!isInvalidPermissionError(error)) {
                    throw error;
                }
                if (name !== undefined) {
                    reportUnknownPermission(name);
                }
                return { isKnown: false, isSatisfied: false };
            });
        }

        function probePermissionsIndividually(method, owner, descriptor) {
            var names = descriptor && Array.isArray(descriptor.permissions) ? descriptor.permissions : [];
            var origins = descriptor && Array.isArray(descriptor.origins) ? descriptor.origins : [];
            var probes = names.map(function(name) {
                return probePermissionsDescriptor(method, owner, { permissions: [name] }, name);
            });
            if (origins.length > 0) {
                // Origins are never the reason for the validation error, so they stay one call.
                probes.push(probePermissionsDescriptor(method, owner, { origins: origins }, undefined));
            }
            return Promise.all(probes);
        }

        // An unknown name makes `contains` and `request` answer `false`; `remove` ignores it.
        function combinePermissionOutcomes(outcomes, unknownNameFails) {
            var isSatisfied = true;
            for (var index = 0; index < outcomes.length; index++) {
                if (!outcomes[index].isKnown) {
                    if (unknownNameFails) {
                        return false;
                    }
                } else if (!outcomes[index].isSatisfied) {
                    isSatisfied = false;
                }
            }
            return isSatisfied;
        }

        // A method bound to its owner, so destructured calls keep working, answering through a promise
        // and a trailing callback like the method it replaces. Local and app permissions are taken out
        // first; whatever remains goes to the host, then the app permissions go to the app, and the
        // answer is both answers together. `request` doesn't ask the app after the host refused.
        function makePermissionsMethod(owner, methodName, unknownNameFails, answerWithoutHost) {
            var original = owner[methodName];
            if (typeof original !== "function" || original[wrappedMarkerName] === true) {
                return null;
            }

            var wrapper = function(descriptor) {
                var callback = arguments.length > 0 ? arguments[arguments.length - 1] : undefined;
                var hostQuery = splitPermissions(descriptor);
                var preparation = methodName === "request" && hostQuery.appNames.length > 0
                    ? askApp({ action: "prepareRequest", permissions: hostQuery.appNames }, null) : null;
                function cancelPreparation() {
                    if (preparation === null) { return Promise.resolve(false); }
                    return preparation.then(function(identifier) {
                        return typeof identifier === "string" ? askApp({ action: "cancelRequest",
                            permissions: hostQuery.appNames, requestIdentifier: identifier }, false) : false;
                    });
                }
                var promise;
                if (hostQuery.isEmpty) {
                    // Only app permissions leave the answer to the app.
                    promise = Promise.resolve(hostQuery.hasLocal ? answerWithoutHost : true);
                } else {
                    promise = callPermissionsMethod(original, owner, hostQuery.descriptor).catch(function(error) {
                        if (!isInvalidPermissionError(error)) {
                            throw error;
                        }
                        return probePermissionsIndividually(original, owner, hostQuery.descriptor).then(function(outcomes) {
                            return combinePermissionOutcomes(outcomes, unknownNameFails);
                        });
                    });
                }
                if (hostQuery.appNames.length > 0) {
                    promise = promise.then(function(hostAnswer) {
                        if (hostAnswer !== true && methodName !== "remove") {
                            return cancelPreparation().then(function() { return false; });
                        }
                        if (preparation !== null) {
                            return preparation.then(function(identifier) {
                                if (typeof identifier !== "string") { return false; }
                                return askApp({ action: "request", permissions: hostQuery.appNames,
                                    requestIdentifier: identifier }, false).then(function(answer) { return answer === true; });
                            });
                        }
                        return askAppAbout(methodName, hostQuery.appNames).then(function(appAnswer) {
                            return hostAnswer === true && appAnswer;
                        });
                    }, function(error) {
                        return cancelPreparation().then(function() { throw error; });
                    });
                }
                if (typeof callback === "function") {
                    promise.then(function(value) {
                        invokeCallback(callback, value);
                    }, function() {
                        // A real failure only rejects the promise, as in Chrome.
                    });
                }
                return promise;
            };

            try {
                Object.defineProperty(wrapper, wrappedMarkerName, {
                    value: true,
                    writable: false,
                    enumerable: false,
                    configurable: true
                });
            } catch (error) {
                console.info("[DuckDuckGo] Could not mark the chrome.permissions." + methodName + " wrapper: " + error);
            }
            return wrapper;
        }

        // `getAll` with the app permissions the extension holds added to WebKit's answer.
        function makeGetAllMethod(owner) {
            var original = owner.getAll;
            if (typeof original !== "function" || original[wrappedMarkerName] === true) {
                return null;
            }

            var wrapper = function() {
                var callback = arguments.length > 0 ? arguments[arguments.length - 1] : undefined;
                var promise = callPermissionsMethod(original, owner, undefined).then(function(all) {
                    return askApp({ action: "getAll" }, []).then(function(names) {
                        var permissions = all && Array.isArray(all.permissions) ? all.permissions.slice() : [];
                        (Array.isArray(names) ? names : []).forEach(function(name) {
                            if (isAppPermission(name) && permissions.indexOf(name) === -1) {
                                permissions.push(name);
                            }
                        });
                        var result = {};
                        Object.keys(all || {}).forEach(function(key) {
                            result[key] = all[key];
                        });
                        result.permissions = permissions;
                        return result;
                    });
                });
                if (typeof callback === "function") {
                    promise.then(function(value) {
                        invokeCallback(callback, value);
                    }, function() {
                        // A real failure only rejects the promise, as in Chrome.
                    });
                }
                return promise;
            };

            try {
                Object.defineProperty(wrapper, wrappedMarkerName, {
                    value: true,
                    writable: false,
                    enumerable: false,
                    configurable: true
                });
            } catch (error) {
                console.info("[DuckDuckGo] Could not mark the chrome.permissions.getAll wrapper: " + error);
            }
            return wrapper;
        }

        var stubbedNamespaces = [];
        var stubbedMembers = [];
        var wrappedNamespaces = [];

        missingNamespaces.forEach(function(namespace) {
            try {
                if (api[namespace.name] !== undefined) {
                    return;
                }
                if (define(api, namespace.name, namespace.kind ? makeMember(namespace, namespace.name) : makeStub(namespace.name, true))) {
                    stubbedNamespaces.push(namespace.name);
                }
            } catch (error) {
                console.info("[DuckDuckGo] Could not stub chrome." + namespace.name + ": " + error);
            }
        });

        missingMembers.forEach(function(member) {
            try {
                var segments = member.path.split(".");
                var key = segments[segments.length - 1];
                var owner = api;
                for (var index = 0; index < segments.length - 1; index++) {
                    if (owner === undefined || owner === null) {
                        return;
                    }
                    owner = owner[segments[index]];
                }
                if (owner === undefined || owner === null || owner[key] !== undefined) {
                    return;
                }
                if (define(owner, key, makeMember(member, member.path))) {
                    stubbedMembers.push(member.path);
                }
            } catch (error) {
                console.info("[DuckDuckGo] Could not stub chrome." + member.path + ": " + error);
            }
        });

        // The methods that validate names are replaced, and `getAll` adds the app permissions; the events
        // stay WebKit's.
        try {
            var permissions = api.permissions;
            if (permissions !== undefined && permissions !== null) {
                var wrappedMethodNames = [];
                wrappedPermissionsMethods.forEach(function(method) {
                    var wrapper = makePermissionsMethod(permissions, method.name, method.unknownNameFails,
                        method.answerWithoutHost);
                    if (wrapper !== null && define(permissions, method.name, wrapper)) {
                        wrappedMethodNames.push(method.name);
                    }
                });
                var getAll = makeGetAllMethod(permissions);
                if (getAll !== null && define(permissions, "getAll", getAll)) {
                    wrappedMethodNames.push("getAll");
                }
                if (wrappedMethodNames.length > 0) {
                    wrappedNamespaces.push("permissions");
                }
            }
        } catch (error) {
            console.info("[DuckDuckGo] Could not wrap chrome.permissions: " + error);
        }

        // Chrome answers `tabs.getCurrent()` with `undefined` in a page shown outside a tab, like an
        // action popup, but WebKit answers the tab the popup was opened over. Proton Pass's popup takes
        // a tab as a sign it runs in a full tab and sizes itself to 100% instead of 600×430, so its
        // popover shrinks to almost nothing. A top-level page is in its tab only when the tab shows
        // that page. Another page, even one of the same extension, means the page is outside the tab.
        // So does a tab without a URL: WebKit hides the URL of a page the extension can't access,
        // like the new tab page, but an extension always sees its own page's URL. A frame keeps
        // WebKit's answer.
        function isOutsideTab(tab) {
            if (tab === null || typeof tab !== "object") {
                return false;
            }
            if (globalThis.top !== globalThis || globalThis.location === undefined
                || typeof globalThis.location.href !== "string") {
                return false;
            }
            if (typeof tab.url !== "string" || tab.url === "") {
                return true;
            }
            return pageOf(tab.url) !== pageOf(globalThis.location.href);
        }

        // `url` without its fragment, with the scheme and the host lowercased, so that it names one page.
        function pageOf(url) {
            var fragment = url.indexOf("#");
            if (fragment !== -1) {
                url = url.slice(0, fragment);
            }
            var start = url.indexOf("://");
            if (start === -1) {
                return url;
            }
            var end = url.slice(start + 3).search(/[/?]/);
            var authorityEnd = end === -1 ? url.length : start + 3 + end;
            return url.slice(0, authorityEnd).toLowerCase() + url.slice(authorityEnd);
        }

        try {
            var tabs = api.tabs;
            var originalGetCurrent = tabs ? tabs.getCurrent : undefined;
            if (typeof originalGetCurrent === "function" && originalGetCurrent[wrappedMarkerName] !== true) {
                var getCurrent = function() {
                    var last = arguments.length > 0 ? arguments[arguments.length - 1] : undefined;
                    var promise = new Promise(function(resolve) {
                        resolve(originalGetCurrent.call(tabs));
                    }).then(function(tab) {
                        return isOutsideTab(tab) ? undefined : tab;
                    });
                    return answerBothStyles(promise, typeof last === "function" ? last : undefined);
                };
                Object.defineProperty(getCurrent, wrappedMarkerName, { value: true });
                if (define(tabs, "getCurrent", getCurrent)) {
                    wrappedNamespaces.push("tabs.getCurrent");
                }
            }
        } catch (error) {
            console.info("[DuckDuckGo] Could not wrap chrome.tabs.getCurrent: " + error);
        }

        // An extension page loaded in an iframe inside a website runs in that website's web
        // process. iCloud Passwords' completion list is one: it is the "Enable Password AutoFill"
        // prompt under a login field. WebKit treats `action.openPopup()` from such a frame as an
        // invalid message and terminates the web process, which takes the website down with it.
        // So the frame hands the call to the extension's background page through runtime
        // messaging, and the background page makes it with WebKit's own `openPopup`. WebKit then
        // presents and tracks the popup as it does for any `openPopup` call, with the options as
        // given and without the user gesture a toolbar click marks. `runtime.sendMessage` reaches
        // every page of the extension, so the extension's own `runtime.onMessage` listeners are kept
        // from relay messages in all of them, and only the background page answers.
        var actionOpenPopupRelayKey = "__ddgActionOpenPopup";

        // See the background keep-alive below.
        var backgroundKeepAliveMessageKey = "\(Self.backgroundKeepAliveMessageKey)";

        function hasOwnKey(message, key) {
            return message !== null && typeof message === "object" && Object.prototype.hasOwnProperty.call(message, key);
        }

        function isActionOpenPopupRelay(message) {
            return hasOwnKey(message, actionOpenPopupRelayKey);
        }

        // Messages the script sends between the extension's pages, which the extension never sees.
        function isStubMessage(message) {
            return isActionOpenPopupRelay(message) || hasOwnKey(message, backgroundKeepAliveMessageKey);
        }

        // Frames inside the extension's own pages run in its process, where WebKit's `openPopup` works.
        function isEmbeddedInWebsite() {
            try {
                if (globalThis.top === undefined || globalThis.top === globalThis) {
                    return false;
                }
                return globalThis.top.location.protocol !== "webkit-extension:" && globalThis.top.location.protocol !== "safari-web-extension:";
            } catch (error) {
                // A website is cross-origin to an extension page, so reading its `location` throws.
                return true;
            }
        }

        function isBackgroundPage() {
            try {
                var background = api.runtime.getManifest().background;
                var page = background && background.page;
                if (typeof page !== "string" || globalThis.location === undefined) {
                    return false;
                }
                return globalThis.location.pathname === (page.charAt(0) === "/" ? page : "/" + page);
            } catch (error) {
                return false;
            }
        }

        function makeRelayedOpenPopup() {
            return function() {
                var last = arguments.length > 0 ? arguments[arguments.length - 1] : undefined;
                var callback = typeof last === "function" ? last : undefined;
                var first = arguments.length > 0 ? arguments[0] : undefined;
                var request = {};
                request[actionOpenPopupRelayKey] = first !== null && typeof first === "object" ? first : {};
                var promise = Promise.resolve().then(function() {
                    return api.runtime.sendMessage(request);
                }).then(function(reply) {
                    if (reply === null || typeof reply !== "object") {
                        throw new Error("The extension's background page did not open the popup");
                    }
                    if (typeof reply.error === "string") {
                        throw new Error(reply.error);
                    }
                    return undefined;
                });
                return answerBothStyles(promise, callback);
            };
        }

        // Returns a function that registers a listener directly, past the filter, or `null` when the
        // listeners couldn't be wrapped.
        function hideStubMessages() {
            var onMessage = api.runtime.onMessage;
            var addListener = onMessage.addListener;
            var removeListener = onMessage.removeListener;
            var hasListener = onMessage.hasListener;
            if (typeof addListener !== "function" || typeof removeListener !== "function"
                || typeof hasListener !== "function") {
                return null;
            }

            // Each extension listener is registered through one wrapper that skips stub messages,
            // so removing or looking up the original listener finds the same wrapper.
            var wrappers = new WeakMap();
            function wrapperFor(listener) {
                if (typeof listener !== "function") {
                    return listener;
                }
                var wrapper = wrappers.get(listener);
                if (wrapper === undefined) {
                    wrapper = function(message) {
                        return isStubMessage(message) ? undefined : listener.apply(this, arguments);
                    };
                    wrappers.set(listener, wrapper);
                }
                return wrapper;
            }

            var isWrapped = define(onMessage, "addListener", function(listener) {
                return addListener.call(onMessage, wrapperFor(listener));
            }) && define(onMessage, "removeListener", function(listener) {
                return removeListener.call(onMessage, wrapperFor(listener));
            }) && define(onMessage, "hasListener", function(listener) {
                return hasListener.call(onMessage, wrapperFor(listener));
            });
            if (!isWrapped) {
                return null;
            }
            return function(listener) {
                addListener.call(onMessage, listener);
            };
        }

        function installActionOpenPopupRelay(addListenerDirectly) {
            addListenerDirectly(function(message, sender, sendResponse) {
                if (!isActionOpenPopupRelay(message) || !sender || sender.id !== api.runtime.id) {
                    return undefined;
                }
                Promise.resolve().then(function() {
                    return api.action.openPopup(message[actionOpenPopupRelayKey]);
                }).then(function() {
                    sendResponse({});
                }, function(error) {
                    var text = error && error.message ? String(error.message) : String(error);
                    // WebKit rejects options it doesn't support as "Invalid call to action.openPopup()",
                    // which the API compatibility log counts as invalid arguments.
                    reportAPI("error", text);
                    sendResponse({ error: text });
                });
                return true;
            });
        }

        var relayedMembers = [];
        var addListenerDirectly = null;
        try {
            if (api.runtime && api.runtime.onMessage) {
                addListenerDirectly = hideStubMessages();
            }
        } catch (error) {
            console.info("[DuckDuckGo] Could not hide stub messages from runtime.onMessage: " + error);
        }

        try {
            if (api.action && api.action.openPopup !== undefined && api.runtime) {
                if (isEmbeddedInWebsite()) {
                    if (typeof api.runtime.sendMessage === "function"
                        && define(api.action, "openPopup", makeRelayedOpenPopup())) {
                        relayedMembers.push("action.openPopup");
                    }
                } else if (addListenerDirectly !== null && isBackgroundPage()) {
                    installActionOpenPopupRelay(addListenerDirectly);
                    relayedMembers.push("runtime.onMessage");
                }
            }
        } catch (error) {
            console.info("[DuckDuckGo] Could not relay chrome.action.openPopup: " + error);
        }

        // An extension page framed by a website runs in the website's web process. WebKit kills that
        // process when such a frame calls `alarms`, so NordPass's `biometrics.html` iframe crashed
        // every page where its autofill menu opened. Without `alarms`, NordPass skips its heartbeat.
        // WebKit's namespace ignores assignments to its own properties, so `browser`, the global NordPass
        // uses, becomes a proxy that hides it. `chrome` stays WebKit's own object: WebKit looks for a
        // frame's namespace in `browser`, then `chrome`, to deliver events such as `runtime.onMessage`.
        try {
            if (api.alarms !== undefined && isEmbeddedInWebsite()) {
                var namespaceWithoutAlarms = new Proxy(api, {
                    get: function(target, key) {
                        return key === "alarms" ? undefined : Reflect.get(target, key, target);
                    },
                    has: function(target, key) {
                        return key !== "alarms" && Reflect.has(target, key);
                    }
                });
                var descriptor = Object.getOwnPropertyDescriptor(globalThis, "browser");
                if (descriptor !== undefined && descriptor.configurable) {
                    Object.defineProperty(globalThis, "browser", {
                        get: function() { return namespaceWithoutAlarms; },
                        enumerable: descriptor.enumerable,
                        configurable: true
                    });
                    relayedMembers.push("browser.alarms");
                }
            }
        } catch (error) {
            console.info("[DuckDuckGo] Could not hide browser.alarms: " + error);
        }

        // WebKit unloads a background page 30 seconds after the extension's last event, even while
        // the extension's other pages hold ports to it, and those pages never hear a disconnect.
        // Dashlane's popup then posts into a page that is gone, and its "Continue" button does nothing.
        //
        // So while a page other than the background page holds a port to its own extension, it sends
        // a `backgroundKeepAliveMessageKey` message every 15 seconds. Each one is an event in the
        // background page, which restarts WebKit's 30 seconds. The background page has a listener of
        // its own for it, since WebKit may not deliver a message to a page with no listeners, and the
        // extension's listeners never see it (see `hideStubMessages`).
        var backgroundKeepAliveIntervalInMilliseconds = 15000;
        var portsToOwnExtension = new Set();
        var backgroundKeepAliveTimer = null;

        function sendBackgroundKeepAlive() {
            var message = {};
            message[backgroundKeepAliveMessageKey] = true;
            try {
                var result = api.runtime.sendMessage(message);
                if (result && typeof result.then === "function") {
                    result.then(undefined, function() {});
                }
            } catch (error) {
                // No page received it. The next one may.
            }
        }

        function updateBackgroundKeepAliveTimer() {
            if (portsToOwnExtension.size > 0 && backgroundKeepAliveTimer === null) {
                backgroundKeepAliveTimer = setInterval(sendBackgroundKeepAlive, backgroundKeepAliveIntervalInMilliseconds);
            } else if (portsToOwnExtension.size === 0 && backgroundKeepAliveTimer !== null) {
                clearInterval(backgroundKeepAliveTimer);
                backgroundKeepAliveTimer = null;
            }
        }

        function forgetPortToOwnExtension(port) {
            portsToOwnExtension.delete(port);
            updateBackgroundKeepAliveTimer();
        }

        // Wraps `runtime.connect` to track the page's open ports to its own extension. The page that
        // calls `port.disconnect()` hears no `onDisconnect`, so that call is wrapped too.
        function keepBackgroundLoadedWhileConnected() {
            var connect = api.runtime.connect;
            return define(api.runtime, "connect", function(extensionId) {
                var port = connect.apply(api.runtime, arguments);
                var isOwnExtension = typeof extensionId !== "string" || extensionId === api.runtime.id;
                if (!isOwnExtension || !port || !port.onDisconnect) {
                    return port;
                }
                portsToOwnExtension.add(port);
                port.onDisconnect.addListener(function() {
                    forgetPortToOwnExtension(port);
                });
                var disconnect = port.disconnect;
                if (typeof disconnect === "function") {
                    port.disconnect = function() {
                        forgetPortToOwnExtension(port);
                        return disconnect.apply(this, arguments);
                    };
                }
                updateBackgroundKeepAliveTimer();
                return port;
            });
        }

        try {
            if (addListenerDirectly !== null) {
                if (isBackgroundPage()) {
                    addListenerDirectly(function() {
                        return undefined;
                    });
                } else if (typeof api.runtime.connect === "function" && typeof api.runtime.sendMessage === "function"
                    && typeof setInterval === "function") {
                    keepBackgroundLoadedWhileConnected();
                }
            }
        } catch (error) {
            console.info("[DuckDuckGo] Could not keep the background page loaded for extension page ports: " + error);
        }

        // Chrome keeps a background running as long as it has a native messaging port open, and
        // extensions rely on that. iCloud Passwords keeps its paired session and its host's
        // capabilities only in the background page: after an unload, its completion list offers
        // only "Manage Passwords", and the button does nothing.
        //
        // WebKit keeps a background page loaded while the page has open ports that carried
        // something from it in the last two minutes. But when any one port of the page closes,
        // WebKit forgets all the page's ports (`WebExtensionContext::removePort` drops the whole
        // set once one channel's count reaches zero), so the page unloads 30 seconds later even
        // with its native port open. Closing the popup or reloading a website is enough.
        //
        // So while the extension has a native port open, the page holds a port to
        // `keepAliveApplicationIdentifier`, which the app answers itself. The page renews that port
        // whenever a port that reached it disconnects, and whenever the app calls
        // `keepBackgroundAliveFunctionName`, which it does well within WebKit's 30 seconds. Opening a
        // port puts the page back among WebKit's pages with ports and counts as activity. The old port
        // is closed first, because closing it makes WebKit forget the page's ports again.
        //
        // The page keeps every port that reaches it until the port disconnects. Otherwise the garbage
        // collector removes the ports nobody kept, which also makes WebKit forget the page's ports, and
        // without a disconnect event. Chrome keeps an open port until it disconnects, too.
        var keepAlivePort = null;
        var watchesIncomingPorts = false;
        var incomingPorts = [];

        function closeKeepAlivePort() {
            var port = keepAlivePort;
            keepAlivePort = null;
            if (port !== null) {
                try {
                    port.disconnect();
                } catch (error) {
                    // Already disconnected.
                }
            }
        }

        function renewKeepAlivePort() {
            closeKeepAlivePort();
            keepAlivePort = api.runtime.connectNative("\(Self.keepAliveApplicationIdentifier)");
        }

        function watchIncomingPorts() {
            if (watchesIncomingPorts) {
                return;
            }
            watchesIncomingPorts = true;
            api.runtime.onConnect.addListener(function(port) {
                incomingPorts.push(port);
                port.onDisconnect.addListener(function() {
                    var index = incomingPorts.indexOf(port);
                    if (index !== -1) {
                        incomingPorts.splice(index, 1);
                    }
                    if (keepAlivePort === null) {
                        return;
                    }
                    try {
                        renewKeepAlivePort();
                    } catch (error) {
                        keepAlivePort = null;
                    }
                });
            });
        }

        // Renews the keep-alive port, or closes it when `keepAlive` is `false`. Returns whether it succeeded.
        function keepBackgroundAlive(keepAlive) {
            try {
                if (keepAlive === false) {
                    closeKeepAlivePort();
                    return true;
                }
                watchIncomingPorts();
                renewKeepAlivePort();
                return true;
            } catch (error) {
                keepAlivePort = null;
                return false;
            }
        }

        try {
            if (api.runtime && typeof api.runtime.connectNative === "function" && api.runtime.onConnect
                && isBackgroundPage()) {
                Object.defineProperty(globalThis, "\(Self.keepBackgroundAliveFunctionName)", {
                    value: keepBackgroundAlive,
                    enumerable: false,
                    configurable: true
                });
            }
        } catch (error) {
            console.info("[DuckDuckGo] Could not define the background keep-alive: " + error);
        }

        // WebKit accepts `setBadgeBackgroundColor` but never passes the color to the app, and has no
        // `setBadgeTextColor`, so both send the color through `badgeColorMessageHandlerName` as `#rrggbb`.
        var badgeColorMessageHandlerName = "\(Self.badgeColorMessageHandlerName)";
        var badgeColorContext;

        // Normalizes Chrome's `[r, g, b, a]` array or CSS color string to an opaque `#rrggbb`, or to `""` when it's
        // fully transparent or not a color, which restores the default color.
        function badgeColorHex(color) {
            var context = badgeColorContext ||= new OffscreenCanvas(1, 1).getContext("2d");
            context.fillStyle = "transparent";
            context.fillStyle = Array.isArray(color) ? "rgb(" + color.map(function(c, i) { return i === 3 ? c / 255 : c; }) + ")" : color;
            var hex = context.fillStyle;
            if (hex[0] === "#") {
                return hex;
            }
            // A translucent color (or an invalid one, which leaves `transparent` in place) reads back as `rgba(r, g, b, a)`.
            var channels = hex.match(/[\\d.]+/g);
            if (channels[3] === "0") {
                return "";
            }
            context.fillStyle = "rgb(" + channels.slice(0, 3) + ")";
            return context.fillStyle;
        }

        function relayBadgeColor(kind, details) {
            try {
                var handlers = globalThis.webkit && globalThis.webkit.messageHandlers;
                var handler = handlers && handlers[badgeColorMessageHandlerName];
                var color = details !== null && typeof details === "object" ? badgeColorHex(details.color) : null;
                if (handler && color !== null) {
                    handler.postMessage({ kind: kind, color: color });
                }
            } catch (error) {
                console.info("[DuckDuckGo] Could not relay the badge color: " + error);
            }
        }

        function relayBadgeColorSetter(namespace, name, kind) {
            var original = namespace[name];
            return define(namespace, name, function(details) {
                relayBadgeColor(kind, details);
                if (typeof original === "function") {
                    return original.apply(this, arguments);
                }
                var last = arguments.length > 0 ? arguments[arguments.length - 1] : undefined;
                return answerBothStyles(Promise.resolve(), typeof last === "function" ? last : undefined);
            });
        }

        // Manifest V2 extensions set badge colors through `browserAction` or `pageAction` instead of `action`.
        var badgeActionNamespaces = ["action", "browserAction", "pageAction"];

        badgeActionNamespaces.forEach(function(name) {
            try {
                var namespace = api[name];
                if (namespace && typeof namespace.setBadgeBackgroundColor === "function") {
                    if (relayBadgeColorSetter(namespace, "setBadgeBackgroundColor", "background")) {
                        relayedMembers.push(name + ".setBadgeBackgroundColor");
                    }
                    if (relayBadgeColorSetter(namespace, "setBadgeTextColor", "text")) {
                        relayedMembers.push(name + ".setBadgeTextColor");
                    }
                }
            } catch (error) {
                console.info("[DuckDuckGo] Could not relay the " + name + " badge colors: " + error);
            }
        });

        if (stubbedNamespaces.length > 0 || stubbedMembers.length > 0 || wrappedNamespaces.length > 0
            || relayedMembers.length > 0) {
            console.info("[DuckDuckGo] Stubbed unavailable extension APIs — namespaces: ["
                + stubbedNamespaces.join(", ") + "], members: [" + stubbedMembers.join(", ")
                + "], wrapped: [" + wrappedNamespaces.join(", ") + "], relayed: [" + relayedMembers.join(", ") + "]");
        }
    })();

    """
}
