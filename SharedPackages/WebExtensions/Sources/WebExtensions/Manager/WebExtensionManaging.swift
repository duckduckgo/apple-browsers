//
//  WebExtensionManaging.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import WebKit

/// Protocol defining the interface for managing web extensions.
public protocol WebExtensionManaging: AnyObject, NativeMessagingLimitationProviding {

    /// Shared Chrome Web Store service, available only when installation is supported.
    @available(macOS 15.4, iOS 18.4, *)
    var chromeWebStore: ChromeWebStoreManaging? { get }

    /// The set of currently loaded extension contexts.
    @available(macOS 15.4, iOS 18.4, *)
    var loadedExtensions: Set<WKWebExtensionContext> { get }

    /// Records genuine browser UI interaction with an extension, for app permission requests.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func recordUserGesture(for context: WKWebExtensionContext)

    /// The set of embedded extension types currently loaded into the controller.
    @available(macOS 15.4, iOS 18.4, *)
    var loadedEmbeddedExtensionTypes: Set<DuckDuckGoWebExtensionType> { get }

    /// The identifiers of installed web extensions.
    @available(macOS 15.4, iOS 18.4, *)
    var webExtensionIdentifiers: [String] { get }

    /// Lets web views created with `configuration` run the loaded web
    /// extensions.
    @available(macOS 15.4, iOS 18.4, *)
    func attachExtensions(to configuration: WKWebViewConfiguration)

    /// The events listener for web extension events.
    @available(macOS 15.4, iOS 18.4, *)
    var eventsListener: WebExtensionEventsListening { get }

    /// The base directory where extensions are stored on disk.
    @available(macOS 15.4, iOS 18.4, *)
    var extensionsDirectory: URL { get }

    /// An async stream that yields when extensions are updated.
    @available(macOS 15.4, iOS 18.4, *)
    var extensionUpdates: AsyncStream<Void> { get }

    /// An async stream describing extension load and reload lifecycle changes.
    ///
    /// Backed by a single continuation created on first access, so it supports **one** consumer:
    /// two iterators would split the events between them rather than each receiving all of them.
    /// Events emitted before the first access are dropped, so subscribe before loading extensions
    /// if the initial `loaded` events matter. `WebExtensionManager` delivers the same events to
    /// `cpmMessagingHealthMonitor` directly and does not depend on this stream.
    @available(macOS 15.4, iOS 18.4, *)
    var lifecycleEvents: AsyncStream<WebExtensionLifecycleEvent> { get }

    /// Shared CPM health monitor receiving events from every browser tab and the embedded extension.
    @available(macOS 15.4, iOS 18.4, *)
    var cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring { get }

    /// The badge colors extensions set, which WebKit doesn't pass to the app.
    @available(macOS 15.4, iOS 18.4, *)
    var badgeColors: WebExtensionBadgeColorStore { get }

    /// CPM launch policy captured at manager creation. Disabling restores load-before-sync and fresh upgrade origins.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    var isCPMUpgradeBeforeLoadEnabled: Bool { get }

    /// Installs/upgrades or removes only CPM before the full load, without starting scriptlet downloads.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func syncCPMExtensionBeforeLoad(isEnabled: Bool) async

    /// Loads all installed extensions.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func loadInstalledExtensions() async

    /// Forces the embedded extension's background content to load and waits for completion.
    /// Returns immediately when the embedded extension is not loaded or has no background content.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func loadEmbeddedExtensionBackgroundContent() async

    /// Repairs a background whose service worker belonged to a replaced Network process.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func recoverEmbeddedBackgroundAfterNetworkProcessReplacement()

    /// Reloads the extensions removed by the most recent unload for data clearing using the parsed
    /// extensions captured at unload time, skipping the disk re-parsing, installed-store reads and
    /// orphaned-file cleanup performed by `loadInstalledExtensions()`. Falls back to
    /// `loadInstalledExtensions()` when nothing is cached. Intended for the data-clearing (fire)
    /// flow, where the installed set is unchanged.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func reloadInstalledExtensions() async

    /// Installs an extension from a source URL, copying it to platform storage.
    /// - Parameter sourceURL: The source URL of the extension (e.g., from document picker).
    @available(macOS 15.4, iOS 18.4, *)
    func installExtension(from sourceURL: URL) async throws

    /// Installs a store extension, optionally preparing a replacement for an existing installation.
    /// The caller must verify that the downloaded package belongs to the supplied store identity.
    /// A replacement requires the same stored identity and copies consent before loading, leaving
    /// the old installation intact on failure. After success, the updater can uninstall the old UUID.
    /// Newly requested permissions are not automatically granted by copying existing consent.
    @available(macOS 15.4, iOS 18.4, *)
    func installExtension(from sourceURL: URL, storeIdentity: WebExtensionStoreIdentity?, replacing oldIdentifier: String?) async throws

    /// Uninstalls an extension with the given identifier.
    /// Removes its saved consent when the permission controller is enabled. During an update, use
    /// `installExtension(from:storeIdentity:replacing:)` first, then uninstall the old identifier
    /// only after the replacement succeeds. The replacement retains its own copy of consent.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func uninstallExtension(identifier: String) throws

    /// Uninstalls all extensions.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    @discardableResult
    func uninstallAllExtensions() -> [Result<Void, Error>]

    /// Syncs embedded extensions from the registry based on the enabled types.
    /// Installs/upgrades enabled extensions and uninstalls disabled ones.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func syncEmbeddedExtensions(enabledTypes: Set<DuckDuckGoWebExtensionType>) async

    /// Uninstalls an embedded extension of the given type if it's currently installed.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func uninstallEmbeddedExtension(type: DuckDuckGoWebExtensionType)

    /// Finds an installed extension by its embedded type.
    @available(macOS 15.4, iOS 18.4, *)
    func installedEmbeddedExtension(for type: DuckDuckGoWebExtensionType) -> InstalledWebExtension?

    /// Returns the installed path for an embedded extension type.
    @available(macOS 15.4, iOS 18.4, *)
    func installedExtensionPath(for type: DuckDuckGoWebExtensionType) -> URL?

    /// Unloads all currently loaded extensions from memory without uninstalling them.
    /// This is useful when clearing browser data to ensure extensions don't interfere.
    @available(macOS 15.4, iOS 18.4, *)
    func unloadAllExtensions()

    /// Unloads DuckDuckGo's own extensions from memory, so clearing browser data resets their state.
    /// Extensions installed from a store stay loaded, as they would in other browsers.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func unloadEmbeddedExtensions()

    /// Reloads an extension by unloading it from memory and loading it again from disk.
    /// Useful when extension files have been modified on disk.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func reloadExtension(identifier: String) async throws

    /// Disables an installed extension: unloads it and remembers it, so it stays disabled after relaunch.
    /// The extension keeps its files and permissions. Embedded extensions cannot be disabled.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func disableExtension(identifier: String) async throws

    /// Enables a disabled extension and loads it with its saved permissions.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func enableExtension(identifier: String) async throws

    /// Returns the installed extension record for the given identifier, loaded or not.
    @available(macOS 15.4, iOS 18.4, *)
    func installedExtension(identifier: String) -> InstalledWebExtension?

    /// The extensions an update turned off because it needs more access, by identifier. They are not loaded.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    var updateDisabledExtensions: [String: WKWebExtension] { get }

    /// The loaded extensions plus the ones an update turned off, by identifier.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    var loadedAndUpdateDisabledExtensions: [String: WKWebExtension] { get }

    /// The access an update-disabled extension needs beyond what the user approved, or nil if it isn't update-disabled.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func updatePermissionRequest(for identifier: String) -> WebExtensionPermissionRequest?

    /// Approves `request`, the access the user was shown, and turns the update-disabled extension back on.
    /// Throws `WebExtensionError.updatePermissionsChanged` when the extension no longer needs exactly that access.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func acceptUpdatePermissions(_ request: WebExtensionPermissionRequest, identifier: String) async throws

    /// Whether remote configuration disables the installed extension, so the user can't enable it.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func isRemotelyDisabled(identifier: String) -> Bool

    /// Returns the extension name for the given identifier.
    @available(macOS 15.4, iOS 18.4, *)
    func extensionName(for identifier: String) -> String?

    /// Returns the extension version for the given identifier.
    @available(macOS 15.4, iOS 18.4, *)
    func extensionVersion(for identifier: String) -> String?

    /// Returns the manifest permissions for the given identifier.
    @available(macOS 15.4, iOS 18.4, *)
    func extensionPermissions(for identifier: String) -> [String]

    /// Returns the website patterns the manifest requests for the given identifier.
    @available(macOS 15.4, iOS 18.4, *)
    func extensionMatchPatterns(for identifier: String) -> [String]

    /// Returns whether the extension runs in private windows, or nil when permissions aren't managed.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func hasAccessToPrivateData(for identifier: String) -> Bool?

    /// Allows or denies the extension in private windows.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func setHasAccessToPrivateData(_ allowed: Bool, for identifier: String) throws

    /// Returns the extension context for the given URL.
    @available(macOS 15.4, iOS 18.4, *)
    func extensionContext(for url: URL) -> WKWebExtensionContext?

    /// Returns the extension context for the given identifier.
    @available(macOS 15.4, iOS 18.4, *)
    func context(for identifier: String) -> WKWebExtensionContext?

    /// Clears all cached scriptlets from disk and resets in-memory state.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func clearCachedScriptlets()

    /// Returns debug information about cached and installed scriptlets for all known extension types.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func scriptletDebugInfo() -> [ScriptletDebugInfo]

    /// Returns the shared startup task before a main-frame navigation, including idle wakes.
    /// Its identity stays stable while the same WebKit operation is pending.
    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func prepareEmbeddedBackgroundForNavigation() -> Task<Void, Never>?

    /// The already running startup, without waking background content or recording a navigation.
    @MainActor
    var pendingEmbeddedBackgroundStartup: Task<Void, Never>? { get }
}

@available(macOS 15.4, iOS 18.4, *)
public extension WebExtensionManaging {
    @MainActor
    func recordUserGesture(for context: WKWebExtensionContext) {}

    // Preserve lightweight test and platform-specific conformers that do not own embedded content.
    @MainActor
    var isCPMUpgradeBeforeLoadEnabled: Bool { false }

    @MainActor
    func syncCPMExtensionBeforeLoad(isEnabled: Bool) async {}

    @MainActor
    func loadEmbeddedExtensionBackgroundContent() async {}

    @MainActor
    func recoverEmbeddedBackgroundAfterNetworkProcessReplacement() {}

    func prepareEmbeddedBackgroundForNavigation() -> Task<Void, Never>? { nil }

    @MainActor
    var pendingEmbeddedBackgroundStartup: Task<Void, Never>? { nil }
}

@available(macOS 15.4, iOS 18.4, *)
public struct ScriptletDebugInfo: Identifiable {
    public let extensionType: DuckDuckGoWebExtensionType
    public let cachedVersion: String?
    public let installedVersion: String?
    public let scriptletPaths: [String]

    public var id: String { extensionType.rawValue }
}

@available(macOS 15.4, iOS 18.4, *)
public extension WebExtensionManaging {

    var chromeWebStore: ChromeWebStoreManaging? { nil }

    /// Whether the embedded autoconsent web extension is loaded and active.
    var isAutoconsentExtensionLoaded: Bool {
        loadedExtensions.contains { $0.duckDuckGoWebExtensionType == .embedded }
    }

    /// Default: derive the loaded embedded types from the loaded contexts.
    @available(macOS 15.4, iOS 18.4, *)
    var loadedEmbeddedExtensionTypes: Set<DuckDuckGoWebExtensionType> {
        Set(loadedExtensions.compactMap(\.duckDuckGoWebExtensionType))
    }

    /// Returns a comma-separated string of short labels for all currently installed embedded extensions,
    /// or `nil` if none are installed.
    func loadedWebExtensionsString() -> String? {
        let labels = DuckDuckGoWebExtensionType.allCases
            .filter { installedEmbeddedExtension(for: $0) != nil }
            .map(\.shortLabel)
        return labels.isEmpty ? nil : labels.joined(separator: ",")
    }

    /// Returns the cached scriptlets version for the ad-blocking extension, or `nil` if unavailable.
    @MainActor
    func adBlockingScriptletsVersion() -> String? {
        scriptletDebugInfo()
            .first { $0.extensionType == .adBlockingExtension }?
            .cachedVersion
    }
}

#if os(macOS)
@available(macOS 15.4, *)
public extension WebExtensionManaging {
    /// Performs the command of a third-party extension whose keyboard shortcut matches `event`.
    @MainActor
    func performCommand(for event: NSEvent) -> Bool {
        let contexts = loadedExtensions
            .filter(\.needsChromeCompatibility)
            .sorted(by: { $0.uniqueIdentifier < $1.uniqueIdentifier })
        for context in contexts where context.performCommand(for: event) {
            recordUserGesture(for: context)
            return true
        }
        return false
    }
}
#endif
