//
//  WebExtensionPermissionController.swift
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
import os.log
import WebKit

/// A permission the app implements itself because WebKit doesn't, such as `privacy`, which the API stub
/// script backs with the app's own `chrome.privacy`. WebKit drops these names from the manifest, so the
/// permission controller asks for and keeps them alongside WebKit's.
public enum WebExtensionAppPermission: String, CaseIterable, Sendable {
    /// Lets an extension change the browser's privacy settings, including turning off DuckDuckGo's
    /// password manager so it can take autofill over.
    case privacy
#if os(macOS)
    /// Lets an extension read plain text from the system clipboard without a paste gesture.
    case clipboardRead
    case downloads
#endif
}

@available(macOS 15.4, iOS 18.4, *)
public struct WebExtensionPermissionRequest: Equatable {
    public let permissions: Set<WKWebExtension.Permission>
    public let matchPatterns: Set<WKWebExtension.MatchPattern>
    public let urls: Set<URL>
    public let appPermissions: Set<WebExtensionAppPermission>
    /// The manifest's required permissions, including the ones WebKit doesn't support. Set on installation; listed, never granted.
    public let manifestPermissions: Set<WebExtensionManifestPermission>
    /// Permissions the extension asked for that this build can't grant, such as `nativeMessaging` in the
    /// App Store build. The prompt explains them; they are never granted.
    public let unavailablePermissions: Set<WKWebExtension.Permission>

    public init(permissions: Set<WKWebExtension.Permission> = [],
                matchPatterns: Set<WKWebExtension.MatchPattern> = [],
                urls: Set<URL> = [],
                appPermissions: Set<WebExtensionAppPermission> = [],
                manifestPermissions: Set<WebExtensionManifestPermission> = [],
                unavailablePermissions: Set<WKWebExtension.Permission> = []) {
        self.permissions = permissions
        self.matchPatterns = matchPatterns
        self.urls = urls
        self.appPermissions = appPermissions
        self.manifestPermissions = manifestPermissions
        self.unavailablePermissions = unavailablePermissions
    }

    var asksWebKit: Bool {
        !permissions.isEmpty || !matchPatterns.isEmpty || !urls.isEmpty
    }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
public protocol WebExtensionPermissionPrompting {
    /// Used to handle granting permissions for an extension upon installation
    func confirmInstallation(of webExtension: WKWebExtension, permissions: WebExtensionPermissionRequest) async -> WebExtensionPermissionInstallationPromptResult

    /// Used to handle granting permissions for an extension at runtime
    func confirmPermissions(_ permissions: WebExtensionPermissionRequest, for context: WKWebExtensionContext) async -> WebExtensionPermissionPromptResult
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
public enum WebExtensionPermissionInstallationPromptResult: Equatable {
    case granted(privateDataAccess: Bool)
    case denied
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
public enum WebExtensionPermissionPromptResult: Equatable {
    case granted
    case denied
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
public final class WebExtensionPermissionController {
    public enum PermissionError: Error {
        case installationDenied
        case replacementAlreadyExists
        case updateConsentRequired
    }

    private let store: any WebExtensionPermissionStoring
    private let installationStore: any InstalledWebExtensionStoring
    private let prompter: any WebExtensionPermissionPrompting
    private var observations: [String: Set<AnyCancellable>] = [:]
    private var contexts: [String: WKWebExtensionContext] = [:]
    /// Stores last known state of saved settings per extension to avoid unnecessary writes to disk.
    private var lastSavedSettings: [String: WebExtensionPermissionSettings] = [:]
    /// The app permissions each loaded extension holds, which WebKit doesn't keep on the context.
    private var grantedAppPermissions: [String: [String: Date]] = [:]
    /// An automatic replacement may restore saved approval, but must never start the initial-install prompt.
    private var updatingInstallations: [String: Bool] = [:]

    private var userGestures: [String: (context: WKWebExtensionContext, expires: TimeInterval)] = [:]
    private struct AppPermissionRequest {
        let identifier = UUID().uuidString
        let context: WKWebExtensionContext
        let permissions: Set<WebExtensionAppPermission>
        var started = false
    }
    private var pendingAppPermissionRequests: [String: AppPermissionRequest] = [:]
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// Called when a loaded extension gains or loses an app permission, with its identifier.
    public var appPermissionsDidChange: @MainActor (_ identifier: String) -> Void = { _ in }

    /// This set keeps trusted extensions at the time of installation.
    ///
    /// To guard from malicious actors impersonating a trusted extension by adjusting manifest file,
    /// an additional verification of the extension install path is performed in `WebExtensionManager`
    /// and only extensions installed from within the app bundle are trusted.
    ///
    /// - Seealso: `func isTrusted(_ identifier: String) -> Bool`
    var trustedInstallations: Set<String> = []

    public init(store: any WebExtensionPermissionStoring,
                installationStore: any InstalledWebExtensionStoring,
                prompter: any WebExtensionPermissionPrompting) {
        self.store = store
        self.installationStore = installationStore
        self.prompter = prompter
    }

    /// Verify if the extension is trusted, and therefore exempt from permission prompts.
    ///
    /// Only extensions bundled with the app are trusted. Those are included in `trustedInstallations` set
    /// for the time of the installation, and after installation they can be queries from `installationStore`
    /// by checking their `isEmbedded` flag.
    func isTrusted(_ identifier: String) -> Bool {
        trustedInstallations.contains(identifier) || installationStore.installedExtension(withUniqueIdentifier: identifier)?.isEmbedded == true
    }

    func prepare(_ context: WKWebExtensionContext) async throws {
        let identifier = context.uniqueIdentifier
        if isTrusted(identifier) {
            for permission in context.webExtension.requestedPermissions {
                context.setPermissionStatus(.grantedExplicitly, for: permission)
            }
            for pattern in context.webExtension.allRequestedMatchPatterns {
                context.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
            context.hasAccessToPrivateData = true
            return
        }

        observations.removeValue(forKey: identifier)
        lastSavedSettings.removeValue(forKey: identifier)
        grantedAppPermissions.removeValue(forKey: identifier)
        contexts[identifier] = context
        do {
            let settings = try store.settings(for: identifier)
            try validateUpdateConsent(settings, for: context)
            if let settings {
                try restore(settings, to: context)
                lastSavedSettings[identifier] = settings
            } else {
                // WebKit leaves app permissions out of `requestedPermissions`, so the manifest says which are required.
                let webExtension = context.webExtension
                let request = WebExtensionPermissionRequest(permissions: webExtension.requestedPermissions,
                                                            matchPatterns: webExtension.allRequestedMatchPatterns,
                                                            appPermissions: Set(WebExtensionAppPermission.allCases.filter {
                                                                webExtension.requiresPermission($0.rawValue)
                                                            }),
                                                            manifestPermissions: Set(webExtension.requiredPermissionNames.compactMap(WebExtensionManifestPermission.init(rawValue:))))

                let result = await prompter.confirmInstallation(of: webExtension, permissions: request)
                guard case .granted(let privateDataAccess) = result, contexts[identifier] === context else {
                    throw PermissionError.installationDenied
                }
                context.hasAccessToPrivateData = privateDataAccess
                grant(request, to: context)
                try save(context)
                if !request.appPermissions.isEmpty {
                    appPermissionsDidChange(identifier)
                }
            }
            observePermissionChanges(in: context)
        } catch {
            if contexts[identifier] === context {
                contexts.removeValue(forKey: identifier)
                lastSavedSettings.removeValue(forKey: identifier)
                grantedAppPermissions.removeValue(forKey: identifier)
            }
            if updatingInstallations[identifier] != nil { throw PermissionError.updateConsentRequired }
            throw error
        }
    }

    func beginUpdate(for identifier: String, requiresApprovedAccess: Bool = true) {
        updatingInstallations[identifier] = requiresApprovedAccess
    }

    private func validateUpdateConsent(_ settings: WebExtensionPermissionSettings?, for context: WKWebExtensionContext) throws {
        guard let requiresApprovedAccess = updatingInstallations[context.uniqueIdentifier] else { return }
        guard let settings else { throw PermissionError.updateConsentRequired }
        guard !requiresApprovedAccess || WebExtensionUpdatePermissionPolicy().canActivate(context.webExtension, settings: settings) else {
            throw PermissionError.updateConsentRequired
        }
    }

    func endUpdate(for identifier: String) {
        updatingInstallations.removeValue(forKey: identifier)
    }

    /// Explicit enable may run with old grants; it still cannot recreate missing consent or grant new access.
    func hasSavedPermissions(for identifier: String) -> Bool {
        do { return try store.settings(for: identifier) != nil } catch { return false }
    }

    /// A rejected preparation never became active, so saving it could recreate consent removed during an await or delegate callback.
    func discardPreparation(of context: WKWebExtensionContext) {
        let identifier = context.uniqueIdentifier
        guard contexts[identifier] === context else { return }
        observations.removeValue(forKey: identifier)
        lastSavedSettings.removeValue(forKey: identifier)
        grantedAppPermissions.removeValue(forKey: identifier)
        contexts.removeValue(forKey: identifier)
        clearUserGesture(for: identifier)
    }

    /// Captures effective incumbent grants before unloading, including changes whose notification has not arrived yet.
    /// Keeping the same key lets rollback restore the current approval without overwriting later user revocations.
    func snapshotForUpdate(for identifier: String) throws {
        if let context = contexts[identifier] { try save(context) }
    }

    func canActivateUpdate(_ webExtension: WKWebExtension, for identifier: String) -> Bool {
        do {
            return WebExtensionUpdatePermissionPolicy().canActivate(webExtension, settings: try store.settings(for: identifier))
        } catch {
            return false
        }
    }

    /// The access an update needs beyond what the user approved before.
    func accessMissingForUpdate(_ webExtension: WKWebExtension, for identifier: String) -> WebExtensionPermissionRequest {
        WebExtensionUpdatePermissionPolicy().missingAccess(for: webExtension, settings: try? store.settings(for: identifier))
    }

    /// Saves the user's approval of `request` for an extension that isn't loaded, so its next load restores it.
    func approveUpdate(_ request: WebExtensionPermissionRequest, for identifier: String) throws {
        var settings = try store.settings(for: identifier) ?? WebExtensionPermissionSettings()
        for permission in request.permissions {
            settings.grantedPermissions[permission.rawValue] = .distantFuture
        }
        for pattern in request.matchPatterns {
            settings.grantedMatchPatterns[pattern.string] = .distantFuture
        }
        for permission in request.appPermissions {
            settings.grantedAppPermissions[permission.rawValue] = Date()
        }
        try save(settings, for: identifier)
    }

    /// A real interaction authorizes one app-permission request, including a request forwarded to
    /// the extension's background page. Cancel never renews this authorization.
    func recordUserGesture(for context: WKWebExtensionContext) {
        let identifier = context.uniqueIdentifier
        guard contexts[identifier] === context, pendingAppPermissionRequests[identifier]?.started != true else { return }
        // A fresh interaction replaces an unfinished request whose originating page may have closed.
        pendingAppPermissionRequests.removeValue(forKey: identifier)
        userGestures[identifier] = (context, uptime() + 5)
    }

    /// Reserve before WebKit asks for the other permissions in a combined request. Reading that
    /// dialog must not expire the interaction that started the request.
    func prepareAppPermissionRequest(_ permissions: Set<WebExtensionAppPermission>, for context: WKWebExtensionContext) -> String? {
        let identifier = context.uniqueIdentifier
        guard contexts[identifier] === context,
              pendingAppPermissionRequests[identifier] == nil,
              let gesture = userGestures.removeValue(forKey: identifier),
              gesture.context === context, uptime() < gesture.expires,
              !permissions.isEmpty,
              permissions.allSatisfy({ context.webExtension.declaresPermission($0.rawValue) }) else { return nil }
        let request = AppPermissionRequest(context: context, permissions: permissions)
        pendingAppPermissionRequests[identifier] = request
        return request.identifier
    }

    func cancelAppPermissionRequest(_ requestIdentifier: String, for context: WKWebExtensionContext) {
        guard let request = pendingAppPermissionRequests[context.uniqueIdentifier],
              request.context === context, request.identifier == requestIdentifier, !request.started else { return }
        pendingAppPermissionRequests.removeValue(forKey: context.uniqueIdentifier)
    }

    func requestAppPermissions(_ permissions: Set<WebExtensionAppPermission>, for context: WKWebExtensionContext,
                               requestIdentifier: String? = nil) async -> Bool {
        let identifier = context.uniqueIdentifier
        guard contexts[identifier] === context,
              let requestIdentifier = requestIdentifier ?? prepareAppPermissionRequest(permissions, for: context),
              var pending = pendingAppPermissionRequests[identifier],
              pending.identifier == requestIdentifier, pending.context === context,
              pending.permissions == permissions, !pending.started else { return false }
        pending.started = true
        pendingAppPermissionRequests[identifier] = pending
        defer {
            if pendingAppPermissionRequests[identifier]?.identifier == requestIdentifier {
                pendingAppPermissionRequests.removeValue(forKey: identifier)
            }
        }
        return await request(WebExtensionPermissionRequest(appPermissions: permissions), for: context)
    }

    private func clearUserGesture(for identifier: String) {
        userGestures.removeValue(forKey: identifier)
        pendingAppPermissionRequests.removeValue(forKey: identifier)
    }

    /// Asks the user for `request`, and grants it if they approve. App permissions the manifest doesn't
    /// declare are refused, as in Chrome, and ones the extension already holds aren't asked for again.
    func request(_ request: WebExtensionPermissionRequest, for context: WKWebExtensionContext) async -> Bool {
        let identifier = context.uniqueIdentifier
        if isTrusted(identifier) { return true }
        guard contexts[identifier] === context,
              request.appPermissions.allSatisfy({ context.webExtension.declaresPermission($0.rawValue) }) else { return false }

        let missingAppPermissions = request.appPermissions.filter { !isGranted($0, to: identifier) }
        let prompt = WebExtensionPermissionRequest(permissions: request.permissions,
                                                   matchPatterns: request.matchPatterns,
                                                   urls: request.urls,
                                                   appPermissions: missingAppPermissions,
                                                   unavailablePermissions: request.unavailablePermissions)
        let asksForGrantablePermissions = prompt.asksWebKit || !prompt.appPermissions.isEmpty
        guard asksForGrantablePermissions || !prompt.unavailablePermissions.isEmpty else { return true }
        guard asksForGrantablePermissions else {
            // Nothing the user could allow, so the prompt only explains why the extension can't have it.
            _ = await prompter.confirmPermissions(prompt, for: context)
            return false
        }
        guard await prompter.confirmPermissions(prompt, for: context) == .granted,
              contexts[identifier] === context else { return false }

        let previousPermissions = context.grantedPermissions
        let previousPatterns = context.grantedPermissionMatchPatterns
        let previousAppPermissions = grantedAppPermissions[identifier]
        do {
            grant(prompt, to: context)
            try save(context)
        } catch {
            context.grantedPermissions = previousPermissions
            context.grantedPermissionMatchPatterns = previousPatterns
            grantedAppPermissions[identifier] = previousAppPermissions
            Logger.webExtensions.error("Could not save extension permissions: \(error.localizedDescription)")
            return false
        }
        if !prompt.appPermissions.isEmpty {
            appPermissionsDidChange(identifier)
        }
        return true
    }

    /// Whether the extension holds `permission`. Extensions bundled with the app hold every permission.
    func isGranted(_ permission: WebExtensionAppPermission, to identifier: String) -> Bool {
        isTrusted(identifier) || grantedAppPermissions[identifier]?[permission.rawValue] != nil
    }

    /// Takes `permission` back from a loaded extension. A permission the manifest requires can't be
    /// taken back, as in Chrome. Returns whether the extension no longer holds it.
    @discardableResult
    func revoke(_ permission: WebExtensionAppPermission, from context: WKWebExtensionContext) -> Bool {
        let identifier = context.uniqueIdentifier
        guard !isTrusted(identifier),
              contexts[identifier] === context,
              !context.webExtension.requiresPermission(permission.rawValue) else { return false }
        guard isGranted(permission, to: identifier) else { return true }

        let previousAppPermissions = grantedAppPermissions[identifier]
        grantedAppPermissions[identifier]?[permission.rawValue] = nil
        do {
            try save(context)
        } catch {
            grantedAppPermissions[identifier] = previousAppPermissions
            Logger.webExtensions.error("Could not save extension permissions: \(error.localizedDescription)")
            return false
        }
        appPermissionsDidChange(identifier)
        return true
    }

    /// Read from the store, so it's known while the extension is disabled.
    public func hasAccessToPrivateData(for identifier: String) -> Bool? {
        do {
            return try store.settings(for: identifier)?.hasAccessToPrivateData
        } catch {
            Logger.webExtensions.error("Could not read extension permissions: \(error.localizedDescription)")
            return nil
        }
    }

    /// Also updates a loaded context, so the change applies without a reload.
    public func setHasAccessToPrivateData(_ allowed: Bool, for identifier: String) throws {
        guard var settings = try store.settings(for: identifier) else { return }
        settings.hasAccessToPrivateData = allowed
        try save(settings, for: identifier)
        contexts[identifier]?.hasAccessToPrivateData = allowed
        NotificationCenter.default.post(name: .webExtensionPrivateAccessDidChange, object: self)
    }

    /// Copies consent to a new installation UUID before an update loads its replacement context.
    /// The caller must first verify that the replacement is an update to the same extension.
    /// The old record remains available for rollback: uninstall the old UUID only after the new
    /// installation succeeds, or forget the new UUID if it fails. Missing consent is not copied,
    /// so the replacement will request installation approval normally. This does not grant any
    /// additional permissions requested by the new version.
    func copyPermissionsForUpdate(from identifier: String, to replacementIdentifier: String) throws {
        guard identifier != replacementIdentifier,
              installationStore.installedExtension(withUniqueIdentifier: replacementIdentifier) == nil,
              contexts[replacementIdentifier] == nil,
              try store.settings(for: replacementIdentifier) == nil else {
            throw PermissionError.replacementAlreadyExists
        }

        // Capture current state even if WebKit's change notification has not been delivered yet.
        if let context = contexts[identifier] {
            try save(context)
        }
        guard let settings = try store.settings(for: identifier) else { return }
        try store.save(settings, for: replacementIdentifier)
    }

    func forget(_ identifier: String) throws {
        clearUserGesture(for: identifier)
        // Invalidate pending prompts and notifications even if disk cleanup fails.
        observations.removeValue(forKey: identifier)
        lastSavedSettings.removeValue(forKey: identifier)
        grantedAppPermissions.removeValue(forKey: identifier)
        contexts.removeValue(forKey: identifier)
        try store.removeSettings(for: identifier)
    }

    func didUnload(_ identifier: String) {
        clearUserGesture(for: identifier)
        // Invalidate pending prompts without forgetting consent on reload or data clearing.
        if let context = contexts[identifier] {
            do {
                try save(context)
            } catch {
                Logger.webExtensions.error("Could not save extension permissions before unloading: \(error.localizedDescription)")
            }
        }
        observations.removeValue(forKey: identifier)
        lastSavedSettings.removeValue(forKey: identifier)
        grantedAppPermissions.removeValue(forKey: identifier)
        contexts.removeValue(forKey: identifier)
    }

    private func restore(_ settings: WebExtensionPermissionSettings, to context: WKWebExtensionContext) throws {
        context.hasAccessToPrivateData = settings.hasAccessToPrivateData
        context.grantedPermissions = Dictionary(uniqueKeysWithValues: settings.grantedPermissions.map {
            (WKWebExtension.Permission($0.key), $0.value)
        })
        context.grantedPermissionMatchPatterns = try Dictionary(uniqueKeysWithValues: settings.grantedMatchPatterns.map {
            (try WKWebExtension.MatchPattern(string: $0.key), $0.value)
        })
        context.hasRequestedOptionalAccessToAllHosts = settings.hasRequestedOptionalAccessToAllHosts
        grantedAppPermissions[context.uniqueIdentifier] = settings.grantedAppPermissions
    }

    private func grant(_ request: WebExtensionPermissionRequest, to context: WKWebExtensionContext) {
        for permission in request.permissions {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        for pattern in request.matchPatterns {
            context.setPermissionStatus(.grantedExplicitly, for: pattern)
        }
        for url in request.urls {
            context.setPermissionStatus(.grantedExplicitly, for: url)
        }
        for permission in request.appPermissions {
            grantedAppPermissions[context.uniqueIdentifier, default: [:]][permission.rawValue] = Date()
        }
    }

    private func save(_ context: WKWebExtensionContext) throws {
        guard contexts[context.uniqueIdentifier] === context else { return }
        var settings = WebExtensionPermissionSettings()
        settings.hasAccessToPrivateData = context.hasAccessToPrivateData
        settings.grantedPermissions = Dictionary(uniqueKeysWithValues: context.grantedPermissions.map { ($0.key.rawValue, $0.value) })
        settings.grantedMatchPatterns = Dictionary(uniqueKeysWithValues: context.grantedPermissionMatchPatterns.map { ($0.key.string, $0.value) })
        settings.hasRequestedOptionalAccessToAllHosts = context.hasRequestedOptionalAccessToAllHosts
        settings.grantedAppPermissions = grantedAppPermissions[context.uniqueIdentifier] ?? [:]
        try save(settings, for: context.uniqueIdentifier)
    }

    private func save(_ settings: WebExtensionPermissionSettings, for identifier: String) throws {
        guard lastSavedSettings[identifier] != settings else { return }
        try store.save(settings, for: identifier)
        // Failed writes must remain retryable on the next notification.
        lastSavedSettings[identifier] = settings
    }

    /// Listen to WebKit notifications about changed permissions and update the store to match changes.
    ///
    /// This will fire a couple of times during extension installation (and can't be easily worked around
    /// because WebKit updates permissions asynchronously), but `lastSavedSettings` guards us from
    /// too frequent unnecessary disk writes.
    private func observePermissionChanges(in context: WKWebExtensionContext) {
        let notifications = [WKWebExtensionContext.permissionsWereGrantedNotification,
                             WKWebExtensionContext.grantedPermissionsWereRemovedNotification,
                             WKWebExtensionContext.permissionMatchPatternsWereGrantedNotification,
                             WKWebExtensionContext.grantedPermissionMatchPatternsWereRemovedNotification]
        observations[context.uniqueIdentifier] = Set(notifications.map { name in
            NotificationCenter.default.publisher(for: name, object: context).sink { [weak self, weak context] _ in
                MainActor.assumeIsolated {
                    guard let self, let context else { return }
                    do {
                        try self.save(context)
                    } catch {
                        Logger.webExtensions.error("Could not save changed extension permissions: \(error.localizedDescription)")
                    }
                }
            }
        })
    }
}

public extension Notification.Name {
    static let webExtensionPrivateAccessDidChange = Notification.Name("webExtensionPrivateAccessDidChange")
}
