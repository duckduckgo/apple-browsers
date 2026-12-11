//
//  WebExtensionPasskeyMessageHandlerTests.swift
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

#if os(macOS)

import AppKit
import WebKit
import XCTest
@testable import WebExtensions

@available(macOS 15.4, *)
@MainActor
final class WebExtensionPasskeyMessageHandlerTests: XCTestCase {

    private final class FakeAssertionProvider: WebExtensionPasskeyAssertionProviding {
        var requests: [(request: WebExtensionPasskeyAssertionRequest, origin: String)] = []
        var result: Result<WebExtensionPasskeyAssertion, Error> = .success(WebExtensionPasskeyAssertion(
            credentialID: Data([1, 2, 3]),
            authenticatorData: Data([4, 5]),
            signature: Data([6, 7]),
            clientDataJSON: Data("{}".utf8),
            userHandle: Data([8]),
            attachment: "platform",
            prfFirst: Data([9, 10])))

        func assert(_ request: WebExtensionPasskeyAssertionRequest, origin: String,
                    presentingIn window: NSWindow) async throws -> WebExtensionPasskeyAssertion {
            requests.append((request, origin))
            return try result.get()
        }
    }

    private let handler = WebExtensionPasskeyMessageHandler()
    private let provider = FakeAssertionProvider()
    private let window = NSWindow()
    private var storeIdentifier: String? = ChromeWebStoreID.bitwarden.rawValue
    private var webKit: WKWebExtensionController!
    private var context: WKWebExtensionContext!
    private var background: WKWebView!

    override func setUp() async throws {
        try await super.setUp()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let manifest: [String: Any] = ["manifest_version": 3, "name": "Passkey test", "version": "1",
                                       "homepage_url": "https://bitwarden.com", "background": ["page": "page.html"]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))
        try Data("<p>Passkey</p>".utf8).write(to: directory.appendingPathComponent("page.html"))

        let configuration = WKWebExtensionController.Configuration.nonPersistent()
        let scripts = configuration.webViewConfiguration.userContentController
        scripts.addScriptMessageHandler(handler, contentWorld: .page, name: WebExtensionAPIStubScript.passkeyMessageHandlerName)
        scripts.addUserScript(WKUserScript(source: WebExtensionAPIStubScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        webKit = WKWebExtensionController(configuration: configuration)
        context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: directory))
        try webKit.loadCopyingErrors(context)
        handler.extensionContext = { [unowned self] in self.webKit.extensionContext(for: $0) }
        handler.chromeWebStoreIdentifier = { [unowned self] _ in self.storeIdentifier }
        handler.assertionProvider = provider
        handler.presentationWindow = { [unowned self] _ in self.window }
        try await context.loadBackgroundContentCopyingErrors()
        background = try XCTUnwrap(context.value(forKey: "_backgroundWebView") as? WKWebView)
    }

    override func tearDown() async throws {
        if let context { try? webKit.unloadCopyingErrors(context) }
        try await super.tearDown()
    }

    /// Asks for a passkey for `rpId` and answers what the page sees: the credential's fields, or the error name.
    private func requestPasskey(rpId: String) async throws -> [String: Any] {
        let result = try await background.callAsyncJavaScript("""
            try {
                const credential = await navigator.credentials.get({ publicKey: {
                    rpId: rpId,
                    challenge: new Uint8Array([0xfb, 0xff, 0x01]),
                    allowCredentials: [{ type: "public-key", id: new Uint8Array([0xaa, 0xbb]).buffer }],
                    userVerification: "required",
                    extensions: { prf: { eval: { first: new Uint8Array([0x11, 0x22]) } } }
                } });
                const bytes = (buffer) => Array.from(new Uint8Array(buffer));
                return {
                    isCredential: credential instanceof PublicKeyCredential,
                    isAssertion: credential.response instanceof AuthenticatorAssertionResponse,
                    id: credential.id,
                    rawId: bytes(credential.rawId),
                    type: credential.type,
                    attachment: credential.authenticatorAttachment,
                    authenticatorData: bytes(credential.response.authenticatorData),
                    signature: bytes(credential.response.signature),
                    clientDataJSON: new TextDecoder().decode(credential.response.clientDataJSON),
                    userHandle: bytes(credential.response.userHandle),
                    prfFirst: bytes(credential.getClientExtensionResults().prf.results.first),
                    json: JSON.stringify(credential)
                };
            } catch (error) {
                return { error: error.name };
            }
            """, arguments: ["rpId": rpId], contentWorld: .page)
        return try XCTUnwrap(result as? [String: Any])
    }

    func testBitwardenGetsItsServersPasskeyWithItsChromeOrigin() async throws {
        let credential = try await requestPasskey(rpId: "vault.bitwarden.com")

        XCTAssertEqual(credential["isCredential"] as? Bool, true)
        XCTAssertEqual(credential["isAssertion"] as? Bool, true)
        XCTAssertEqual(credential["id"] as? String, "AQID")
        XCTAssertEqual(credential["rawId"] as? [Int], [1, 2, 3])
        XCTAssertEqual(credential["type"] as? String, "public-key")
        XCTAssertEqual(credential["attachment"] as? String, "platform")
        XCTAssertEqual(credential["authenticatorData"] as? [Int], [4, 5])
        XCTAssertEqual(credential["signature"] as? [Int], [6, 7])
        XCTAssertEqual(credential["clientDataJSON"] as? String, "{}")
        XCTAssertEqual(credential["userHandle"] as? [Int], [8])
        XCTAssertEqual(credential["prfFirst"] as? [Int], [9, 10])

        // `toJSON()` matches WebAuthn's `AuthenticationResponseJSON`, with binary values in base64url.
        let json = try XCTUnwrap((credential["json"] as? String)?.data(using: .utf8))
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? NSDictionary)
        XCTAssertEqual(decoded, [
            "id": "AQID",
            "rawId": "AQID",
            "type": "public-key",
            "authenticatorAttachment": "platform",
            "response": ["clientDataJSON": "e30", "authenticatorData": "BAU", "signature": "Bgc", "userHandle": "CA"],
            "clientExtensionResults": ["prf": ["results": ["first": "CQo"]]]
        ] as NSDictionary)

        let sent = try XCTUnwrap(provider.requests.first)
        XCTAssertEqual(provider.requests.count, 1)
        XCTAssertEqual(sent.origin, "chrome-extension://nngceckbapebfimnlniiiahkandclblb")
        XCTAssertEqual(sent.request, WebExtensionPasskeyAssertionRequest(relyingPartyIdentifier: "vault.bitwarden.com",
                                                                         challenge: Data([0xfb, 0xff, 0x01]),
                                                                         allowedCredentialIDs: [Data([0xaa, 0xbb])],
                                                                         userVerification: "required",
                                                                         prfFirstSalt: Data([0x11, 0x22])))
    }

    /// WebKit can replace the wrapper of `navigator.credentials`, which drops a property set on it, so the
    /// replacement must be on the prototype.
    func testPasskeyRoutingIsInstalledOnThePrototype() async throws {
        let result = try await background.callAsyncJavaScript("""
            return {
                prototype: CredentialsContainer.prototype.get.name,
                own: Object.getOwnPropertyNames(navigator.credentials)
            };
            """, contentWorld: .page)
        let values = try XCTUnwrap(result as? [String: Any])

        XCTAssertEqual(values["prototype"] as? String, "routedGet")
        XCTAssertEqual(values["own"] as? [String], [])
    }

    func testBitwardenGetsASelfHostedServersPasskey() async throws {
        let credential = try await requestPasskey(rpId: "vault.example.com")

        XCTAssertEqual(credential["isCredential"] as? Bool, true)
        XCTAssertEqual(provider.requests.first?.request.relyingPartyIdentifier, "vault.example.com")
        XCTAssertEqual(provider.requests.first?.origin, "chrome-extension://nngceckbapebfimnlniiiahkandclblb")
    }

    func testRelyingPartyThatIsNotADomainIsRefused() async throws {
        let result = try await requestPasskey(rpId: "192.168.1.10")

        XCTAssertEqual(result["error"] as? String, "NotAllowedError")
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testOnlyDomainsAreValidRelyingPartyIdentifiers() {
        for identifier in ["bitwarden.com", "vault.example.com", "localhost", "xn--bcher-kva.example"] {
            XCTAssertTrue(WebExtensionPasskeyMessageHandler.isValidRelyingPartyIdentifier(identifier), identifier)
        }
        for identifier in ["", "192.168.1.10", "::1", "[::1]", "https://bitwarden.com", "bitwarden.com:443",
                           "bitwarden.com/path", "user@bitwarden.com", "bitwarden .com"] {
            XCTAssertFalse(WebExtensionPasskeyMessageHandler.isValidRelyingPartyIdentifier(identifier), identifier)
        }
    }

    func testExtensionNotInstalledFromTheStoreIsRefused() async throws {
        storeIdentifier = nil

        let result = try await requestPasskey(rpId: "vault.bitwarden.com")

        XCTAssertEqual(result["error"] as? String, "NotAllowedError")
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testOtherStoreExtensionIsRefused() async throws {
        storeIdentifier = "aeblfdkhhhdcdjpifhhbdiojplfjncoa"

        let result = try await requestPasskey(rpId: "vault.bitwarden.com")

        XCTAssertEqual(result["error"] as? String, "NotAllowedError")
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testCancelledSystemRequestIsNotAllowed() async throws {
        provider.result = .failure(NSError(domain: "ASAuthorizationErrorDomain", code: 1001))

        let result = try await requestPasskey(rpId: "bitwarden.eu")

        XCTAssertEqual(result["error"] as? String, "NotAllowedError")
        XCTAssertEqual(provider.requests.count, 1)
    }

    func testWebsiteCannotUseTheNativeHandler() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.webExtensionController = webKit
        configuration.userContentController.addScriptMessageHandler(handler, contentWorld: .page, name: WebExtensionAPIStubScript.passkeyMessageHandlerName)
        let website = WKWebView(frame: .zero, configuration: configuration)
        let loaded = expectation(description: "Website loaded")
        let observer = website.observe(\.isLoading, options: [.new]) { _, change in
            if change.newValue == false { loaded.fulfill() }
        }
        defer { observer.invalidate() }
        website.loadHTMLString("<p>Website</p>", baseURL: URL(string: "https://example.com/"))
        await fulfillment(of: [loaded], timeout: 5)

        let value = try await website.callAsyncJavaScript("""
            try {
                await webkit.messageHandlers.\(WebExtensionAPIStubScript.passkeyMessageHandlerName).postMessage(
                    { rpId: "vault.bitwarden.com", challenge: "AQID" });
                return "answered";
            } catch (error) {
                return error.message;
            }
            """, contentWorld: .page)

        XCTAssertEqual(value as? String, "NotAllowedError")
        XCTAssertTrue(provider.requests.isEmpty)
    }

    func testMalformedRequestBodiesAreRejected() {
        XCTAssertNil(WebExtensionPasskeyAssertionRequest(body: "text"))
        XCTAssertNil(WebExtensionPasskeyAssertionRequest(body: ["challenge": "AQID"]))
        XCTAssertNil(WebExtensionPasskeyAssertionRequest(body: ["rpId": "bitwarden.com"]))
        XCTAssertNil(WebExtensionPasskeyAssertionRequest(body: ["rpId": "bitwarden.com", "challenge": "A"]))
        XCTAssertNil(WebExtensionPasskeyAssertionRequest(body: ["rpId": "bitwarden.com", "challenge": "AQID", "allowCredentials": ["AQID", 1]]))
        XCTAssertNil(WebExtensionPasskeyAssertionRequest(body: ["rpId": "bitwarden.com", "challenge": "AQID", "prfFirst": 1]))
        XCTAssertEqual(WebExtensionPasskeyAssertionRequest(body: ["rpId": "Bitwarden.COM", "challenge": "-_8"]),
                       WebExtensionPasskeyAssertionRequest(relyingPartyIdentifier: "bitwarden.com", challenge: Data([0xfb, 0xff])))
    }
}
#endif
