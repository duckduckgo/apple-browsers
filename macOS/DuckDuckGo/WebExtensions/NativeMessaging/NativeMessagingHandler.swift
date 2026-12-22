//
//  NativeMessagingHandler.swift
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
import os.log
import WebExtensions
import WebKit

/// Connects extensions to native messaging hosts on macOS.
///
/// An extension calls `runtime.connectNative` or `runtime.sendNativeMessage` with a host name.
/// WebKit hands us the port or the message; we run the host and carry messages both ways.
@available(macOS 15.4, *)
@MainActor
final class NativeMessagingHandler: WebExtensionNativeMessagingHandling {

    enum HandlerError: Error, LocalizedError {
        case containingApplicationRoute
        case permissionMissing(host: String)
        case hostUnavailable(host: String, underlying: Error)
        case originNotAllowed(host: String, origin: String?)
        case originMismatch(host: String, manifestOrigin: String, webStoreOrigin: String)
        case timedOut(host: String)

        var errorDescription: String? {
            switch self {
            case .containingApplicationRoute:
                return "The extension named no host, so it wants its own containing app. "
                    + "Safari answers that from the app extension, and we have no such app."
            case .permissionMissing(let host):
                return "The extension has no nativeMessaging permission, so it cannot reach \(host)."
            case .hostUnavailable(let host, let underlying):
                return "The native messaging host \(host) is unavailable: \(underlying.localizedDescription)"
            case .originNotAllowed(let host, let origin):
                return "The native messaging host \(host) does not allow "
                    + "\(origin ?? "an extension with no manifest key") to connect."
            case .originMismatch(let host, let manifestOrigin, let webStoreOrigin):
                return "The extension's manifest key claims \(manifestOrigin), but it was installed from the Chrome Web Store "
                    + "as \(webStoreOrigin), so it cannot connect to \(host)."
            case .timedOut(let host):
                return "The native messaging host \(host) did not answer in time."
            }
        }
    }

    /// The errors an extension sees, with Chrome's exact messages. Extensions tell failures apart by
    /// these texts: Proton Pass says its desktop app is not installed only for a message that contains
    /// "not found", and "Unknown error" for any other. Our own errors keep their details for the logs.
    enum ExtensionFacingError: String, LocalizedError {
        case notFound = "Specified native messaging host not found."
        case invalidName = "Invalid native messaging host name specified."
        case forbidden = "Access to the specified native messaging host is forbidden."
        case failedToStart = "Failed to start native messaging host."
        case hostExited = "Native host has exited."
        case communicationFailed = "Error when communicating with the native messaging host."

        var errorDescription: String? { rawValue }

        init(_ error: Error) {
            switch error {
            case let error as ExtensionFacingError:
                self = error
            case HandlerError.hostUnavailable(_, NativeMessagingHostManifestLocator.LocatorError.invalidName),
                 HandlerError.containingApplicationRoute:
                self = .invalidName
            case HandlerError.hostUnavailable:
                self = .notFound
            case HandlerError.permissionMissing, HandlerError.originNotAllowed, HandlerError.originMismatch:
                self = .forbidden
            case NativeMessagingHostSession.SessionError.launchFailed:
                self = .failedToStart
            case NativeMessagingHostSession.SessionError.hostEnded:
                self = .hostExited
            default:
                self = .communicationFailed
            }
        }
    }

    /// One reply is enough for `sendNativeMessage`, so the wait has a bound.
    nonisolated static let defaultSingleMessageTimeout: TimeInterval = 10

    private let singleMessageTimeout: TimeInterval

    /// Where an extension came from, which gives the Chrome identifier of a Web Store install.
    private let installationStore: InstalledWebExtensionStoring?

    /// - Parameter hostsDirectories: Our own host manifest directories, which the handler creates if they do not exist.
    init(installationStore: InstalledWebExtensionStoring? = nil,
         singleMessageTimeout: TimeInterval = NativeMessagingHandler.defaultSingleMessageTimeout,
         hostsDirectories: [URL] = NativeMessagingHostManifestLocator.ownHostsDirectories) {
        self.installationStore = installationStore
        self.singleMessageTimeout = singleMessageTimeout
        for directory in hostsDirectories {
            NativeMessagingHostManifestLocator.createHostsDirectoryIfNeeded(at: directory)
        }
    }

    /// Sessions of open ports, keyed by the port that owns each one.
    private var sessions: [ObjectIdentifier: NativeMessagingHostSession] = [:]

    // MARK: - WebExtensionNativeMessagingHandling

    func connect(_ port: WKWebExtension.MessagePort,
                 applicationIdentifier: String?,
                 for context: WKWebExtensionContext) async throws {
        Logger.webExtensions.info("""
        [NativeMessaging] connect-request extension=\(context.uniqueIdentifier, privacy: .public) \
        host=\(applicationIdentifier ?? "containing-app", privacy: .public)
        """)
        do {
            try startSession(bridging: port, applicationIdentifier: applicationIdentifier, for: context)
        } catch {
            throw Self.extensionFacingError(error, request: "connect-failed")
        }
    }

    /// Logs the detailed error, since the extension and the caller get only Chrome's message.
    private static func extensionFacingError(_ error: Error, request: String) -> ExtensionFacingError {
        let facingError = ExtensionFacingError(error)
        Logger.webExtensions.error("""
        [NativeMessaging] \(request, privacy: .public) reason=\(error.localizedDescription, privacy: .public) \
        extensionMessage=\(facingError.rawValue, privacy: .public)
        """)
        return facingError
    }

    private func startSession(bridging port: WKWebExtension.MessagePort,
                              applicationIdentifier: String?,
                              for context: WKWebExtensionContext) throws {
        let hostName = try hostName(from: applicationIdentifier, for: context)
        let session = try makeSession(hostName: hostName, for: context)
        let identifier = session.diagnosticIdentifier

        let key = ObjectIdentifier(port)
        sessions[key] = session

        // Host to extension.
        session.messageHandler = { [weak port] message in
            guard let port else {
                Logger.webExtensions.error("[NativeMessaging] port-unavailable session=\(identifier, privacy: .public) host=\(hostName, privacy: .public)")
                return
            }
            port.sendMessage(message) { error in
                if let error {
                    Logger.webExtensions.error("""
                    [NativeMessaging] port-delivery-failed session=\(identifier, privacy: .public) \
                    errorDomain=\((error as NSError).domain, privacy: .public) errorCode=\((error as NSError).code)
                    """)
                } else {
                    Logger.webExtensions.debug("[NativeMessaging] port-delivery-completed session=\(identifier, privacy: .public)")
                }
            }
        }

        session.terminationHandler = { [weak self, weak port] error in
            self?.sessions[key] = nil
            Logger.webExtensions.info("""
            [NativeMessaging] disconnect-extension session=\(identifier, privacy: .public) failed=\(error != nil)
            """)
            if let error {
                port?.disconnect(throwing: ExtensionFacingError(error))
            } else {
                port?.disconnect()
            }
        }

        // Extension to host.
        port.messageHandler = { [weak session] message, error in
            Logger.webExtensions.debug("""
            [NativeMessaging] extension-to-host session=\(identifier, privacy: .public) \
            messagePresent=\(message != nil) sessionPresent=\(session != nil) failed=\(error != nil)
            """)
            if let error {
                Logger.webExtensions.error("""
                [NativeMessaging] port-receive-failed session=\(identifier, privacy: .public) \
                errorDomain=\((error as NSError).domain, privacy: .public) errorCode=\((error as NSError).code)
                """)
                return
            }
            guard let message, let session else { return }
            do {
                try session.send(message)
            } catch {
                Logger.webExtensions.error("""
                [NativeMessaging] message-rejected session=\(identifier, privacy: .public) \
                errorDomain=\((error as NSError).domain, privacy: .public) errorCode=\((error as NSError).code)
                """)
            }
        }

        port.disconnectHandler = { [weak self] _ in
            Logger.webExtensions.info("[NativeMessaging] port-closed-by-extension session=\(identifier, privacy: .public)")
            self?.sessions[key]?.stop()
            self?.sessions[key] = nil
        }

        do {
            try session.start()
        } catch {
            sessions[key] = nil
            throw error
        }
        Logger.webExtensions.debug("🔗 Port bridged to \(hostName, privacy: .public)")
    }

    func validateConnection(applicationIdentifier: String?, for context: WKWebExtensionContext) throws {
        do {
            let hostName = try hostName(from: applicationIdentifier, for: context)
            _ = try locateHost(named: hostName, for: context)
        } catch {
            throw Self.extensionFacingError(error, request: "connect-refused")
        }
    }

    func hasOpenPorts(for context: WKWebExtensionContext) -> Bool {
        sessions.values.contains { $0.extensionIdentifier == context.uniqueIdentifier }
    }

    func closePorts(forExtensionWithIdentifier identifier: String) {
        for (key, session) in sessions where session.extensionIdentifier == identifier {
            Logger.webExtensions.info("[NativeMessaging] port-closed-by-unload session=\(session.diagnosticIdentifier, privacy: .public)")
            sessions[key] = nil
            session.stop()
        }
    }

    func sendMessage(_ message: Any,
                     applicationIdentifier: String?,
                     for context: WKWebExtensionContext) async throws -> Any? {
        Logger.webExtensions.info("""
        [NativeMessaging] single-message-request extension=\(context.uniqueIdentifier, privacy: .public) \
        host=\(applicationIdentifier ?? "containing-app", privacy: .public)
        """)
        do {
            let hostName = try hostName(from: applicationIdentifier, for: context)
            let session = try makeSession(hostName: hostName, for: context)

            return try await Self.exchange(message, with: session, hostName: hostName, timeout: singleMessageTimeout)
        } catch {
            throw Self.extensionFacingError(error, request: "single-message-failed")
        }
    }

    /// Sends one message and returns the first reply.
    ///
    /// Ends with the first of a reply, the host ending or failing, and the timeout. Every
    /// exit stops the session, so no host process outlives the call.
    static func exchange(_ message: Any,
                         with session: NativeMessagingHostSession,
                         hostName: String,
                         timeout: TimeInterval) async throws -> Any? {
        defer { session.stop() }

        return try await withCheckedThrowingContinuation { continuation in
            var didResume = false
            var timeoutTask: Task<Void, Never>?

            func finish(_ result: Result<Any?, Error>) {
                guard !didResume else { return }
                didResume = true
                timeoutTask?.cancel()
                continuation.resume(with: result)
            }

            session.messageHandler = { reply in
                finish(.success(reply))
            }
            session.terminationHandler = { error in
                finish(.failure(error ?? NativeMessagingHostSession.SessionError.hostEnded))
            }

            timeoutTask = Task { @MainActor in
                do {
                    try await Task.sleep(for: .seconds(timeout))
                } catch {
                    return
                }
                Logger.webExtensions.error("❌ Host \(hostName, privacy: .public) did not answer in time")
                finish(.failure(HandlerError.timedOut(host: hostName)))
            }

            do {
                try session.start()
                try session.send(message)
            } catch {
                finish(.failure(error))
            }
        }
    }

    // MARK: - Helpers

    private func hostName(from applicationIdentifier: String?,
                          for context: WKWebExtensionContext) throws -> String {
        // An empty identifier means the containing app of a Safari app extension. Safari
        // answers those from the app extension's own handler class, which is an NSExtension
        // and not a host process. Those calls cannot succeed here, whereas
        // a Chrome build names a real host.
        guard let applicationIdentifier, !applicationIdentifier.isEmpty else {
            Logger.webExtensions.error("""
            ❌ \(context.webExtension.displayName ?? "An extension", privacy: .public) \
            asks its containing app, not a native messaging host. That route needs Safari.
            """)
            throw HandlerError.containingApplicationRoute
        }

        // WebKit grants `nativeMessaging` only when the manifest asks for it, so this check
        // mirrors the browser's own gate rather than replacing it.
        guard context.hasPermission(.nativeMessaging) else {
            throw HandlerError.permissionMissing(host: applicationIdentifier)
        }

        return applicationIdentifier
    }

    private func makeSession(hostName: String,
                             for context: WKWebExtensionContext) throws -> NativeMessagingHostSession {
        let host = try locateHost(named: hostName, for: context)
        let session = NativeMessagingHostSession(hostName: hostName,
                                                 extensionIdentifier: context.uniqueIdentifier,
                                                 executable: host.executable,
                                                 callerOrigin: host.callerOrigin)
        Logger.webExtensions.info("""
        [NativeMessaging] prepared session=\(session.diagnosticIdentifier, privacy: .public) \
        extension=\(context.uniqueIdentifier, privacy: .public) host=\(hostName, privacy: .public) \
        callerOrigin=\(host.callerOrigin, privacy: .public) executable=\(host.executable.lastPathComponent, privacy: .public)
        """)
        return session
    }

    /// The host's executable, and the origin the extension connects to it with, when the host is
    /// installed and lets the extension connect.
    private func locateHost(named hostName: String,
                            for context: WKWebExtensionContext) throws -> (executable: URL, callerOrigin: String) {
        let located: (manifest: NativeMessagingHostManifest, executable: URL)
        do {
            located = try NativeMessagingHostManifestLocator.locate(name: hostName)
        } catch {
            throw HandlerError.hostUnavailable(host: hostName, underlying: error)
        }
        let origin = try callerOrigin(for: context, hostName: hostName, manifest: located.manifest)
        return (located.executable, origin)
    }

    /// Picks the origin to hand the host as its first argument.
    ///
    /// A host manifest lists the extensions it trusts as `chrome-extension://<id>/` origins in
    /// `allowed_origins`, and a host checks its argument against that list. So we present the
    /// extension's Chrome origin, and refuse the connection ourselves when the manifest has no
    /// list or the list lacks that origin.
    private func callerOrigin(for context: WKWebExtensionContext,
                              hostName: String,
                              manifest: NativeMessagingHostManifest) throws -> String {
        let chromeOrigin: String?
        do {
            chromeOrigin = try context.webExtension.chromeOrigin(webStoreIdentifier: webStoreIdentifier(of: context))
        } catch ChromeExtensionOriginError.manifestKeyMismatch(let manifestOrigin, let webStoreOrigin) {
            throw HandlerError.originMismatch(host: hostName, manifestOrigin: manifestOrigin, webStoreOrigin: webStoreOrigin)
        }

        // A missing or empty list trusts nobody, so it must not fall through.
        guard let chromeOrigin, manifest.allowedOrigins?.contains(chromeOrigin) == true else {
            throw HandlerError.originNotAllowed(host: hostName, origin: chromeOrigin)
        }

        return chromeOrigin
    }

    /// The identifier of an extension installed from the Chrome Web Store, which the installer
    /// checked against the package signatures.
    private func webStoreIdentifier(of context: WKWebExtensionContext) -> String? {
        guard let identity = installationStore?.installedExtension(withUniqueIdentifier: context.uniqueIdentifier)?.storeIdentity,
              identity.store == .chromeWebStore else { return nil }
        return identity.id
    }
}
