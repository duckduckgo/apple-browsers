//
//  MockPasswordManagerCatalog.swift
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

import PrivacyConfig
import PrivacyConfigTestsUtils
import WebExtensions
import WebKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

/// A web extension manager whose Chrome Web Store offers the listings added to it.
@available(macOS 15.4, *)
final class MockPasswordManagerCatalog: WebExtensionManaging {

    private let store: MockPasswordManagerCatalogStore
    var chromeWebStore: ChromeWebStoreManaging? { store }

    @MainActor
    init() {
        store = MockPasswordManagerCatalogStore()
    }

    @MainActor
    @discardableResult
    func add(_ entry: ExtensionsCatalogSubfeature, name: String) throws -> ChromeWebStoreListing {
        let settings = ["id": "id", "name": name, "cwsUri": "https://chromewebstore.google.com/detail/\(name)"]
        let configuration = MockPrivacyConfiguration()
        configuration.subfeatureSettings = String(data: try JSONEncoder().encode(settings), encoding: .utf8)
        let catalog = ChromeWebStoreCatalog(configurationManager: MockPrivacyConfigurationManager(privacyConfig: configuration),
                                            isExtensionsEnabled: { true })
        let listing = try XCTUnwrap(catalog.listing(of: entry))
        store.listings.append(listing)
        return listing
    }

    var loadedExtensions: Set<WKWebExtensionContext> = []
    let cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring = NoOpCPMMessagingHealthMonitor()
    let badgeColors = WebExtensionBadgeColorStore()
    let eventsListener: WebExtensionEventsListening = WebExtensionEventsListener()
    let extensionsDirectory = FileManager.default.temporaryDirectory
    let webExtensionIdentifiers: [String] = []
    let extensionUpdates = AsyncStream<Void>.makeStream().stream
    let lifecycleEvents = AsyncStream<WebExtensionLifecycleEvent>.makeStream().stream

    func attachExtensions(to configuration: WKWebViewConfiguration) {}
    func loadInstalledExtensions() async {}
    func reloadInstalledExtensions() async {}
    func installExtension(from sourceURL: URL) async throws {}
    func installExtension(from sourceURL: URL, storeIdentity: WebExtensionStoreIdentity?, replacing oldIdentifier: String?) async throws {}
    func uninstallExtension(identifier: String) throws {}
    func uninstallAllExtensions() -> [Result<Void, Error>] { [] }
    func syncEmbeddedExtensions(enabledTypes: Set<DuckDuckGoWebExtensionType>) async {}
    func uninstallEmbeddedExtension(type: DuckDuckGoWebExtensionType) {}
    func installedEmbeddedExtension(for type: DuckDuckGoWebExtensionType) -> InstalledWebExtension? { nil }
    func installedExtensionPath(for type: DuckDuckGoWebExtensionType) -> URL? { nil }
    func unloadAllExtensions() {}
    func unloadEmbeddedExtensions() {}
    func reloadExtension(identifier: String) async throws {}
    func disableExtension(identifier: String) async throws {}
    func enableExtension(identifier: String) async throws {}
    func installedExtension(identifier: String) -> InstalledWebExtension? { nil }
    var updateDisabledExtensions: [String: WKWebExtension] { [:] }
    var loadedAndUpdateDisabledExtensions: [String: WKWebExtension] { [:] }
    func updatePermissionRequest(for identifier: String) -> WebExtensionPermissionRequest? { nil }
    func acceptUpdatePermissions(_ request: WebExtensionPermissionRequest, identifier: String) async throws {}
    func isRemotelyDisabled(identifier: String) -> Bool { false }
    func extensionName(for identifier: String) -> String? { nil }
    func extensionVersion(for identifier: String) -> String? { nil }
    func extensionPermissions(for identifier: String) -> [String] { [] }
    func extensionMatchPatterns(for identifier: String) -> [String] { [] }
    func hasAccessToPrivateData(for identifier: String) -> Bool? { nil }
    @MainActor func hasHitNativeMessagingLimitation(identifier: String) -> Bool { false }
    @MainActor func isNativeMessagingAlertSuppressed(identifier: String) -> Bool { false }
    @MainActor func suppressNativeMessagingAlert(identifier: String) {}
    @MainActor func pixelExtension(identifier: String) -> WebExtensionPixelExtension { .other }
    func setHasAccessToPrivateData(_ allowed: Bool, for identifier: String) throws {}
    func extensionContext(for url: URL) -> WKWebExtensionContext? { nil }
    func context(for identifier: String) -> WKWebExtensionContext? { nil }
    func clearCachedScriptlets() {}
    func scriptletDebugInfo() -> [ScriptletDebugInfo] { [] }
}

@available(macOS 15.4, *)
private final class MockPasswordManagerCatalogStore: ChromeWebStoreManaging {
    var listings: [ChromeWebStoreListing] = []

    var catalogExtensionIDs: [String] { listings.map(\.id) }
    func status(for identifier: String) -> ChromeWebStoreStatus { .installable }
    func install(identifier: String, downloadURL: URL) async -> Bool { false }
    func remove(identifier: String) async -> Bool { false }
    func checkForUpdatesNow() async {}
    func catalogEntry(of identifier: String) -> ExtensionsCatalogSubfeature? { listings.first { $0.id == identifier }?.entry }
    func listing(of subfeature: ExtensionsCatalogSubfeature) -> ChromeWebStoreListing? { listings.first { $0.entry == subfeature } }
}
