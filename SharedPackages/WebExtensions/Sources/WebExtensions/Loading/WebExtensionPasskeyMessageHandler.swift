//
//  WebExtensionPasskeyMessageHandler.swift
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
import AuthenticationServices
import Common
import Network
import os.log
import WebKit

/// A passkey assertion an extension page asks for, read from the message body of
/// `WebExtensionAPIStubScript.passkeyMessageHandlerName`. Binary values arrive base64url-encoded.
struct WebExtensionPasskeyAssertionRequest: Equatable {
    let relyingPartyIdentifier: String
    let challenge: Data
    let allowedCredentialIDs: [Data]
    let userVerification: String?
    /// The first PRF salt (`extensions.prf.eval.first`), if the page asks for the PRF output.
    let prfFirstSalt: Data?

    init(relyingPartyIdentifier: String, challenge: Data, allowedCredentialIDs: [Data] = [],
         userVerification: String? = nil, prfFirstSalt: Data? = nil) {
        self.relyingPartyIdentifier = relyingPartyIdentifier
        self.challenge = challenge
        self.allowedCredentialIDs = allowedCredentialIDs
        self.userVerification = userVerification
        self.prfFirstSalt = prfFirstSalt
    }

    /// Reads a request from the message body, or returns `nil` when a required field is missing or malformed.
    init?(body: Any) {
        guard let body = body as? [String: Any],
              let relyingPartyIdentifier = body["rpId"] as? String, !relyingPartyIdentifier.isEmpty,
              let challenge = (body["challenge"] as? String).flatMap(Data.init(base64URLEncoded:)), !challenge.isEmpty else {
            return nil
        }
        var allowedCredentialIDs: [Data] = []
        if let identifiers = body["allowCredentials"] {
            guard let identifiers = identifiers as? [String] else { return nil }
            let decoded = identifiers.compactMap(Data.init(base64URLEncoded:))
            guard decoded.count == identifiers.count else { return nil }
            allowedCredentialIDs = decoded
        }
        var prfFirstSalt: Data?
        if let salt = body["prfFirst"] {
            guard let salt = (salt as? String).flatMap(Data.init(base64URLEncoded:)) else { return nil }
            prfFirstSalt = salt
        }
        self.init(relyingPartyIdentifier: relyingPartyIdentifier.lowercased(),
                  challenge: challenge,
                  allowedCredentialIDs: allowedCredentialIDs,
                  userVerification: body["userVerification"] as? String,
                  prfFirstSalt: prfFirstSalt)
    }
}

/// A passkey assertion, as the reply to `WebExtensionAPIStubScript.passkeyMessageHandlerName` carries it.
struct WebExtensionPasskeyAssertion: Equatable {
    let credentialID: Data
    let authenticatorData: Data
    let signature: Data
    let clientDataJSON: Data
    let userHandle: Data?
    /// `platform` or `cross-platform`, as WebAuthn's `authenticatorAttachment`.
    let attachment: String
    let prfFirst: Data?

    var replyBody: [String: Any] {
        var body: [String: Any] = [
            "id": credentialID.base64URLEncodedString(),
            "authenticatorData": authenticatorData.base64URLEncodedString(),
            "signature": signature.base64URLEncodedString(),
            "clientDataJSON": clientDataJSON.base64URLEncodedString(),
            "attachment": attachment
        ]
        if let userHandle {
            body["userHandle"] = userHandle.base64URLEncodedString()
        }
        if let prfFirst {
            body["prfFirst"] = prfFirst.base64URLEncodedString()
        }
        return body
    }
}

/// Gets a passkey assertion from the system, with client data for `origin`.
@MainActor
protocol WebExtensionPasskeyAssertionProviding: AnyObject {
    func assert(_ request: WebExtensionPasskeyAssertionRequest, origin: String, presentingIn window: NSWindow) async throws -> WebExtensionPasskeyAssertion
}

/// Lets the extension pages of a few known extensions get a passkey assertion for their own service.
///
/// WebKit allows a page to ask for a passkey only for an RP ID (relying party identifier) that matches the
/// page's own domain. An extension page is served from `webkit-extension:`, so WebKit refuses any RP ID
/// there. Chrome lets extensions ask for their service's passkeys, and some extensions log in to their
/// service that way: Bitwarden's "Log in with passkey" is one.
///
/// The app makes the request itself, with the browser passkey entitlement. The client data names the
/// extension's Chrome origin, because the service checks it against the origins it knows. Only the
/// extensions in `allowedExtensionIdentifiers`, installed from the Chrome Web Store, can use this. They may
/// ask for any RP ID that is a domain, because their service can be self-hosted on any domain. A server
/// that checks the client data origin accepts the assertion only if it trusts the extension's origin.
@available(macOS 15.4, *)
@MainActor
final class WebExtensionPasskeyMessageHandler: NSObject, WKScriptMessageHandlerWithReply {

    /// The Chrome Web Store identifiers of the extensions that may ask for passkeys.
    static let allowedExtensionIdentifiers: Set<String> = [
        // Bitwarden, for its cloud servers and self-hosted ones.
        ChromeWebStoreID.bitwarden.rawValue
    ]

    /// Whether `identifier` can be an RP ID: a domain, not an IP address or anything with a scheme, a port or a path.
    static func isValidRelyingPartyIdentifier(_ identifier: String) -> Bool {
        guard !identifier.isEmpty, identifier.rangeOfCharacter(from: CharacterSet(charactersIn: "[]:")) == nil,
              URL(string: "https://\(identifier)/")?.host == identifier else { return false }
        return IPv4Address(identifier) == nil && IPv6Address(identifier) == nil
    }

    enum ReplyError: String, Error {
        /// The request is malformed.
        case invalidRequest = "TypeError"
        /// The page or the RP ID isn't allowed, or the user or the system cancelled.
        case notAllowed = "NotAllowedError"
    }

    var extensionContext: (URL) -> WKWebExtensionContext? = { _ in nil }
    /// The context's Chrome Web Store identifier: only an extension installed from the store has one.
    var chromeWebStoreIdentifier: (WKWebExtensionContext) -> String? = { _ in nil }
    var assertionProvider: WebExtensionPasskeyAssertionProviding = WebExtensionPasskeyAssertionProvider()
    /// The window the system passkey sheet attaches to.
    var presentationWindow: (WKWebView) -> NSWindow? = { $0.window }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        reply(to: message, replyHandler: replyHandler)
    }

    func reply(to message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.name == WebExtensionAPIStubScript.passkeyMessageHandlerName, message.world == .page,
              message.frameInfo.isMainFrame,
              let context = contextForFrame(message.frameInfo),
              let webView = message.webView, let window = presentationWindow(webView),
              isExtensionPage(webView, in: context),
              let storeIdentifier = chromeWebStoreIdentifier(context),
              Self.allowedExtensionIdentifiers.contains(storeIdentifier) else {
            replyHandler(nil, ReplyError.notAllowed.rawValue)
            return
        }
        guard let request = WebExtensionPasskeyAssertionRequest(body: message.body) else {
            replyHandler(nil, ReplyError.invalidRequest.rawValue)
            return
        }
        guard Self.isValidRelyingPartyIdentifier(request.relyingPartyIdentifier) else {
            Logger.webExtensions.error("Refused a passkey request for an RP ID that isn't a domain")
            replyHandler(nil, ReplyError.notAllowed.rawValue)
            return
        }

        let origin = "chrome-extension://\(storeIdentifier)"
        Task { @MainActor in
            do {
                let assertion = try await assertionProvider.assert(request, origin: origin, presentingIn: window)
                replyHandler(assertion.replyBody, nil)
            } catch {
                Logger.webExtensions.error("Passkey request from an extension page failed: \(error.localizedDescription, privacy: .public)")
                replyHandler(nil, ReplyError.notAllowed.rawValue)
            }
        }
    }

    private func contextForFrame(_ frame: WKFrameInfo) -> WKWebExtensionContext? {
        let origin = frame.securityOrigin
        guard origin.protocol == URL.NavigationalScheme.webkitExtension.rawValue,
              !origin.host.isEmpty else { return nil }

        guard let url = frame.request.url,
              url.scheme == origin.protocol,
              url.host?.caseInsensitiveCompare(origin.host) == .orderedSame else { return nil }

        guard let context = extensionContext(url), context.isLoaded else { return nil }
        return context
    }

    private func isExtensionPage(_ webView: WKWebView, in context: WKWebExtensionContext) -> Bool {
        guard let pageURL = webView.url, extensionContext(pageURL) === context else { return false }
        guard let controller = context.webExtensionController else { return false }
        return webView.configuration.webExtensionController === controller
    }
}

/// Gets passkey assertions through `ASAuthorizationController`, from a platform passkey or a security key.
@available(macOS 15.0, *)
@MainActor
final class WebExtensionPasskeyAssertionProvider: NSObject, WebExtensionPasskeyAssertionProviding {

    enum AssertionError: Error {
        case unexpectedCredential
    }

    func assert(_ request: WebExtensionPasskeyAssertionRequest, origin: String, presentingIn window: NSWindow) async throws -> WebExtensionPasskeyAssertion {
        let clientData = ASPublicKeyCredentialClientData(challenge: request.challenge, origin: origin)
        let userVerification = request.userVerification.map(ASAuthorizationPublicKeyCredentialUserVerificationPreference.init(rawValue:))

        let platformProvider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: request.relyingPartyIdentifier)
        let platformRequest = platformProvider.createCredentialAssertionRequest(clientData: clientData)
        platformRequest.allowedCredentials = request.allowedCredentialIDs.map {
            ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
        }
        if let userVerification {
            platformRequest.userVerificationPreference = userVerification
        }
        if let salt = request.prfFirstSalt {
            platformRequest.prf = .inputValues(.saltInput1(salt))
        }

        let securityKeyProvider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: request.relyingPartyIdentifier)
        let securityKeyRequest = securityKeyProvider.createCredentialAssertionRequest(clientData: clientData)
        securityKeyRequest.allowedCredentials = request.allowedCredentialIDs.map {
            ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(credentialID: $0, transports: ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport.allSupported)
        }
        if let userVerification {
            securityKeyRequest.userVerificationPreference = userVerification
        }

        let controller = ASAuthorizationController(authorizationRequests: [platformRequest, securityKeyRequest])
        let delegate = Delegate(window: window)
        let authorization = try await delegate.perform(controller)

        switch authorization.credential {
        case let credential as ASAuthorizationPlatformPublicKeyCredentialAssertion:
            return WebExtensionPasskeyAssertion(credentialID: credential.credentialID,
                                                authenticatorData: credential.rawAuthenticatorData,
                                                signature: credential.signature,
                                                clientDataJSON: credential.rawClientDataJSON,
                                                userHandle: credential.userID,
                                                attachment: "platform",
                                                prfFirst: credential.prf.map { $0.first.withUnsafeBytes { Data($0) } })
        case let credential as ASAuthorizationSecurityKeyPublicKeyCredentialAssertion:
            return WebExtensionPasskeyAssertion(credentialID: credential.credentialID,
                                                authenticatorData: credential.rawAuthenticatorData,
                                                signature: credential.signature,
                                                clientDataJSON: credential.rawClientDataJSON,
                                                userHandle: credential.userID,
                                                attachment: "cross-platform",
                                                prfFirst: nil)
        default:
            throw AssertionError.unexpectedCredential
        }
    }

    /// Runs one authorization and resumes its caller with the result. The controller holds its delegate weakly,
    /// so the delegate keeps itself alive until the authorization ends.
    private final class Delegate: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
        private let window: NSWindow
        private var continuation: CheckedContinuation<ASAuthorization, Error>?
        private var retainedSelf: Delegate?

        init(window: NSWindow) {
            self.window = window
        }

        @MainActor
        func perform(_ controller: ASAuthorizationController) async throws -> ASAuthorization {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                retainedSelf = self
                controller.delegate = self
                controller.presentationContextProvider = self
                controller.performRequests()
            }
        }

        func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
            window
        }

        func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
            finish(with: .success(authorization))
        }

        func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
            finish(with: .failure(error))
        }

        private func finish(with result: Result<ASAuthorization, Error>) {
            continuation?.resume(with: result)
            continuation = nil
            retainedSelf = nil
        }
    }
}

extension Data {
    /// Decodes base64url, with or without padding.
    init?(base64URLEncoded string: String) {
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 {
            return nil
        } else if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        self.init(base64Encoded: base64)
    }

    /// base64url without padding, as WebAuthn encodes binary values.
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

#endif
