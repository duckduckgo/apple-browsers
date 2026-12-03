//
//  MockWebExtensionManaging.swift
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
import WebExtensions
import WebKit

@available(macOS 15.4, iOS 18.4, *)
public final class MockWebExtensionManaging: WebExtensionManaging {

    public var uninstallAllExtensionsCalled = false
    public var uninstallEmbeddedExtensionCalled = false
    public var uninstalledEmbeddedType: DuckDuckGoWebExtensionType?
    public var uninstallEmbeddedExtensionHandler: (() -> Void)?
    public var syncEmbeddedExtensionsCalled = false

    public var loadedExtensions: Set<WKWebExtensionContext> = []
    public var webExtensionIdentifiers: [String] = []
    public var remotelyDisabledIdentifiers: Set<String> = []
    public lazy var eventsListener: WebExtensionEventsListening = WebExtensionEventsListener()
    public private(set) var attachedConfigurations = [WKWebViewConfiguration]()
    public var extensionsDirectory = FileManager.default.temporaryDirectory
    public var extensionUpdates = AsyncStream<Void> { $0.finish() }
    public var lifecycleEvents = AsyncStream<WebExtensionLifecycleEvent> { $0.finish() }
    public var cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring = NoOpCPMMessagingHealthMonitor()
    public let badgeColors = WebExtensionBadgeColorStore()

    public init() {}

    public func attachExtensions(to configuration: WKWebViewConfiguration) {
        attachedConfigurations.append(configuration)
    }

    public func loadInstalledExtensions() async {}
    public func reloadInstalledExtensions() async {}
    public func installExtension(from sourceURL: URL) async throws {}
    public func installExtension(from sourceURL: URL, storeIdentity: WebExtensionStoreIdentity?, replacing oldIdentifier: String?) async throws {}
    @MainActor public func uninstallExtension(identifier: String) throws {}

    @MainActor
    @discardableResult
    public func uninstallAllExtensions() -> [Result<Void, Error>] {
        uninstallAllExtensionsCalled = true
        return []
    }

    @MainActor
    public func syncEmbeddedExtensions(enabledTypes: Set<DuckDuckGoWebExtensionType>) async {
        syncEmbeddedExtensionsCalled = true
    }

    @MainActor
    public func uninstallEmbeddedExtension(type: DuckDuckGoWebExtensionType) {
        uninstallEmbeddedExtensionCalled = true
        uninstalledEmbeddedType = type
        uninstallEmbeddedExtensionHandler?()
    }

    public func installedEmbeddedExtension(for type: DuckDuckGoWebExtensionType) -> InstalledWebExtension? {
        nil
    }

    public func installedExtensionPath(for type: DuckDuckGoWebExtensionType) -> URL? {
        nil
    }

    public func unloadAllExtensions() {}

    public func reloadExtension(identifier: String) async throws {}
    /// Records returned by `installedExtension(identifier:)`. Disabling and enabling update `isDisabled`.
    public var installedExtensions: [InstalledWebExtension] = []
    public private(set) var disabledIdentifiers: [String] = []
    public private(set) var enabledIdentifiers: [String] = []
    public var disableExtensionError: Error?
    public var disableExtensionHandler: ((String) -> Void)?

    public func disableExtension(identifier: String) async throws {
        disabledIdentifiers.append(identifier)
        defer { disableExtensionHandler?(identifier) }
        if let disableExtensionError {
            throw disableExtensionError
        }
        setDisabled(true, for: identifier)
    }

    public func enableExtension(identifier: String) async throws {
        enabledIdentifiers.append(identifier)
        setDisabled(false, for: identifier)
    }

    public func installedExtension(identifier: String) -> InstalledWebExtension? {
        installedExtensions.first { $0.uniqueIdentifier == identifier }
    }

    public var updateDisabledExtensions: [String: WKWebExtension] = [:]
    public var loadedAndUpdateDisabledExtensions: [String: WKWebExtension] = [:]

    public func updatePermissionRequest(for identifier: String) -> WebExtensionPermissionRequest? { nil }

    public func acceptUpdatePermissions(_ request: WebExtensionPermissionRequest, identifier: String) async throws {}

    public func claimUpdatePermissionsPrompt(for identifier: String) -> Bool { false }

    public func isRemotelyDisabled(identifier: String) -> Bool {
        remotelyDisabledIdentifiers.contains(identifier)
    }

    private func setDisabled(_ isDisabled: Bool, for identifier: String) {
        guard let index = installedExtensions.firstIndex(where: { $0.uniqueIdentifier == identifier }) else { return }
        installedExtensions[index].isDisabled = isDisabled
    }

    public func extensionName(for identifier: String) -> String? { nil }
    public func extensionVersion(for identifier: String) -> String? { nil }
    public func extensionPermissions(for identifier: String) -> [String] { [] }
    public func extensionMatchPatterns(for identifier: String) -> [String] { [] }
    @MainActor public func hasAccessToPrivateData(for identifier: String) -> Bool? { nil }
    @MainActor public func hasHitNativeMessagingLimitation(identifier: String) -> Bool { false }
    @MainActor public func isNativeMessagingAlertSuppressed(identifier: String) -> Bool { false }
    @MainActor public func suppressNativeMessagingAlert(identifier: String) {}
    @MainActor public func pixelExtension(identifier: String) -> WebExtensionPixelExtension { .other }
    @MainActor public func setHasAccessToPrivateData(_ allowed: Bool, for identifier: String) throws {}
    public func extensionContext(for url: URL) -> WKWebExtensionContext? { nil }
    public func context(for identifier: String) -> WKWebExtensionContext? { nil }
    @MainActor public func clearCachedScriptlets() {}
    @MainActor public func scriptletDebugInfo() -> [ScriptletDebugInfo] { [] }
}
