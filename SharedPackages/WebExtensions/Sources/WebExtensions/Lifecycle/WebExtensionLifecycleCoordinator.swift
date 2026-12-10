//
//  WebExtensionLifecycleCoordinator.swift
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
import ConcurrencyExtensions
import os.log

/// How a wait on the shared startup gate ended.
public enum WebExtensionInitialLoadResult: Sendable {
    /// The startup finished, or the wait was cancelled or not needed.
    case ready
    /// The startup deadline released the wait before the startup finished.
    case timedOut
}

public typealias WebExtensionInitialLoadWaiter = @MainActor () async -> WebExtensionInitialLoadResult

/// Delays main-frame web navigations while the coordinator's shared startup gate is pending.
public struct WebExtensionNavigationGate {
    public init() {}

    @discardableResult
    public func waitIfNeeded(isMainFrame: Bool,
                             url: URL?,
                             initialLoadWaiter: WebExtensionInitialLoadWaiter?) async -> WebExtensionInitialLoadResult {
        guard isMainFrame,
              let scheme = url?.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let initialLoadWaiter else { return .ready }

        return await initialLoadWaiter()
    }
}

/// Serializes every web-extension lifecycle operation (load, sync, reload, unload) through a single
/// FIFO async chain so exactly one runs at a time. This prevents `WebExtensionManager`'s
/// orphan-cleanup (in `loadInstalledExtensions()`) from running while an embedded install
/// (`installEmbeddedExtension`) is mid-flight, which would otherwise delete the in-flight extension's
/// files before its registry record is written and surface later as `extensionNotFound`.
@available(macOS 15.4, iOS 18.4, *)
@MainActor
public final class WebExtensionLifecycleCoordinator {

    private let manager: WebExtensionManaging
    private let initialLoadGateEnabledProvider: @MainActor () -> Bool
    private let enabledTypesProvider: @MainActor () -> Set<DuckDuckGoWebExtensionType>
    private let adBlockingManifestWriter: AdBlockingExtensionManifestWriting?
    private let pixelFiring: WebExtensionPixelFiring

    /// Tail of the serial chain; each enqueued op awaits the previous one.
    private var tail: Task<Void, Never>?

    /// The most recently enqueued but not-yet-started coalescing op, reused to collapse redundant
    /// requests. Cleared when the op begins executing so a later request (capturing newer state)
    /// can queue a fresh op.
    private var pendingSync: Task<Void, Never>?
    private var pendingLoadAndSync: Task<Void, Never>?

    /// The first launch / re-init operation while it is in progress. Tabs should await this before
    /// their first navigation so WebKit has loaded extension contexts before it decides which
    /// document-start scripts to inject.
    private var initialLoadAndSync: Task<Void, Never>?
    private var didEnqueueInitialLoadAndSync = false
    /// Until a full load has run, nothing is loaded by design, so a consistency check would report every
    /// expected type as missing. A sync that runs first (e.g. from a config update) must not report.
    private var hasLoadedInstalledExtensions = false
    // Pending from construction, including iOS's deferred load before protected data is available.
    private var isInitialLoadGateOpen = false
    private let initialLoadTimeout: TimeInterval
    private var initialLoadTimeoutTask: Task<Void, Never>?
    private var initialLoadAndSyncWaiters: [UUID: CheckedContinuation<WebExtensionInitialLoadResult, Never>] = [:]
    private var backgroundNavigationReadiness: (startup: Task<Void, Never>, wait: Task<WebExtensionInitialLoadResult, Never>)?

    var isInitialLoadAndSyncPending: Bool {
        initialLoadAndSync != nil
    }

    /// Whether the launch `loadAndSync()` has been requested. Until then nothing is loaded, and a
    /// data-clearing `reload()` would fall back to a full load that skips the host app's launch deferral.
    public var hasRequestedInitialLoadAndSync: Bool {
        didEnqueueInitialLoadAndSync
    }

    public var initialLoadWaiter: WebExtensionInitialLoadWaiter? {
        guard initialLoadGateEnabledProvider() else { return nil }
        guard isInitialLoadGateOpen else {
            return { [weak self] in
                await self?.waitOnInitialLoadAndSync() ?? .ready
            }
        }
        guard let startup = manager.prepareEmbeddedBackgroundForNavigation() else { return nil }
        if let readiness = backgroundNavigationReadiness, readiness.startup == startup {
            return { await Self.waitForCompletion(of: readiness.wait) ?? .ready }
        }
        let timeout = initialLoadTimeout
        // One deadline belongs to the shared startup, not to every navigation. Keep the completed
        // wait after a timeout so later navigations bypass that same hung WebKit operation.
        let wait = Task { @MainActor () -> WebExtensionInitialLoadResult in
            do {
                try await withTimeout(timeout) {
                    await Self.waitForCompletion(of: startup)
                }
                return .ready
            } catch {
                if !Task.isCancelled {
                    Logger.webExtensions.info("[CPM Background] Navigation wait released: \(String(describing: error), privacy: .public)")
                }
                return .timedOut
            }
        }
        backgroundNavigationReadiness = (startup, wait)
        return { await Self.waitForCompletion(of: wait) ?? .ready }
    }

    /// Returns nil when this caller is cancelled before the task completes.
    @discardableResult
    private static func waitForCompletion<Value: Sendable>(of task: Task<Value, Never>) async -> Value? {
        guard !Task.isCancelled else { return nil }
        // Task.value ignores cancellation. The stream releases this caller without cancelling the
        // shared startup or another navigation's wait, including when WebKit never calls back.
        let completion = AsyncStream<Value> { continuation in
            Task { @MainActor in
                continuation.yield(await task.value)
                continuation.finish()
            }
        }
        for await value in completion {
            return value
        }
        return nil
    }

    public init(manager: WebExtensionManaging,
                initialLoadTimeout: TimeInterval = 5,
                initialLoadGateEnabledProvider: @escaping @MainActor () -> Bool = { true },
                adBlockingManifestWriter: AdBlockingExtensionManifestWriting? = nil,
                enabledTypesProvider: @escaping @MainActor () -> Set<DuckDuckGoWebExtensionType>,
                pixelFiring: WebExtensionPixelFiring = NoOpWebExtensionPixelFiring()) {
        self.manager = manager
        self.initialLoadTimeout = initialLoadTimeout
        self.initialLoadGateEnabledProvider = initialLoadGateEnabledProvider
        self.adBlockingManifestWriter = adBlockingManifestWriter
        self.enabledTypesProvider = enabledTypesProvider
        self.pixelFiring = pixelFiring
    }

    /// Prepares CPM when enabled, loads installed extensions, then syncs all bundled types. Launch / re-init.
    @discardableResult
    public func loadAndSync() -> Task<Void, Never> {
        if let pendingLoadAndSync { return pendingLoadAndSync }
        let isInitialLoadAndSync = !didEnqueueInitialLoadAndSync
        didEnqueueInitialLoadAndSync = true
        let task = enqueue(clearPendingOnStart: { [weak self] in self?.pendingLoadAndSync = nil },
                           onCompletion: { [weak self] in
                               guard isInitialLoadAndSync else { return }
                               self?.initialLoadAndSyncDidComplete()
                           }) { [weak self] in
            guard let self else { return }
            await self.loadAndSyncInstalledExtensions()
            self.hasLoadedInstalledExtensions = true
            guard !Task.isCancelled else { return }
            if isInitialLoadAndSync, self.initialLoadGateEnabledProvider(), !self.isInitialLoadGateOpen {
                // WebKit's callback may never arrive. Only the bounded gate wait belongs on the
                // serial chain, so a hung background process cannot block Fire or later syncs.
                Task { @MainActor [weak self, manager = self.manager] in
                    guard self?.isInitialLoadGateOpen == false else { return }
                    await manager.loadEmbeddedExtensionBackgroundContent()
                    self?.openInitialLoadGate()
                }
                await self.waitOnInitialLoadAndSync()
                guard !Task.isCancelled else { return }
            }
            self.reportConsistency()
        }
        pendingLoadAndSync = task
        if isInitialLoadAndSync {
            initialLoadAndSync = task
        }
        return task
    }

    private func loadAndSyncInstalledExtensions() async {
        if manager.isCPMUpgradeBeforeLoadEnabled {
            // Only CPM is updated/removed before its old context can start. Leave all other types
            // and scriptlet downloads until after contexts load, preserving their existing startup.
            await manager.syncCPMExtensionBeforeLoad(isEnabled: enabledTypesProvider().contains(.embedded))
        }
        // The ad blocking state may have changed since the last launch, so the manifest is written before the load.
        await writeAdBlockingManifest()
        // Failed CPM upgrades retain the previous installation for this load. The following sync
        // also repairs any corrupt bundled installation that the full load removes.
        await manager.loadInstalledExtensions()
        await manager.syncEmbeddedExtensions(enabledTypes: enabledTypesProvider())
        await reloadAdBlockingExtensionIfManifestChanged()
    }

    /// Embedded sync only. Appearance / YouTube / feature-flag triggers. No-op until `loadAndSync()` is requested.
    @discardableResult
    public func sync() -> Task<Void, Never> {
        guard didEnqueueInitialLoadAndSync else {
            // A config update or settings change can arrive before the host app's deferred launch load, e.g.
            // in the background. Syncing then installs without loading; the launch `loadAndSync()` syncs
            // with the state current at that point instead.
            Logger.webExtensions.debug("⏭️ Skipping embedded sync — the initial load has not been requested yet")
            return Task {}
        }
        if let pendingSync { return pendingSync }
        let task = enqueue(clearPendingOnStart: { [weak self] in self?.pendingSync = nil }) { [weak self] in
            guard let self else { return }
            await self.manager.syncEmbeddedExtensions(enabledTypes: self.enabledTypesProvider())
            await self.reloadAdBlockingExtensionIfManifestChanged()
            guard !Task.isCancelled else { return }
            self.reportConsistency()
        }
        pendingSync = task
        return task
    }

    /// Full load without sync. Fire data-clearing fallback when lightweight reload is disabled.
    @discardableResult
    public func load() -> Task<Void, Never> {
        enqueue { [weak self] in
            guard let self else { return }
            await self.manager.loadInstalledExtensions()
            self.hasLoadedInstalledExtensions = true
            guard !Task.isCancelled else { return }
            self.reportConsistency()
        }
    }

    /// Lightweight reload (reuses parsed extensions). Fire data-clearing.
    @discardableResult
    public func reload() -> Task<Void, Never> {
        enqueue { [weak self] in
            guard let self else { return }
            await self.manager.reloadInstalledExtensions()
            guard !Task.isCancelled else { return }
            self.reportConsistency()
        }
    }

    /// Unload all extensions from memory. Fire data-clearing (before cache clear).
    @discardableResult
    public func unload() -> Task<Void, Never> {
        enqueue { [weak self] in
            self?.manager.unloadAllExtensions()
        }
    }

    /// Runs a standalone consistency check on the serial chain. For the debug menu, tests, and a
    /// possible future periodic backstop.
    @discardableResult
    public func verify() -> Task<Void, Never> {
        enqueue { [weak self] in self?.reportConsistency() }
    }

    /// Writes the ad blocking extension's manifest for the current state.
    /// - Returns: `true` when the manifest was written.
    @discardableResult
    private func writeAdBlockingManifest() async -> Bool {
        guard let adBlockingManifestWriter,
              let directory = manager.installedExtensionPath(for: .adBlockingExtension) else { return false }
        do {
            return try await adBlockingManifestWriter.writeManifest(in: directory)
        } catch {
            Logger.webExtensions.error("❌ Failed to write the ad blocking extension's manifest: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// The ad blocking extension runs the scripts and rulesets of the manifest it loaded with, so it's reloaded when
    /// the manifest for the current state differs. That includes a new installation, which loads the bundled manifest.
    /// Runs on the chain, after every sync, as each ad blocking state change triggers a sync.
    private func reloadAdBlockingExtensionIfManifestChanged() async {
        guard await writeAdBlockingManifest(),
              let installed = manager.installedEmbeddedExtension(for: .adBlockingExtension),
              manager.loadedEmbeddedExtensionTypes.contains(.adBlockingExtension) else { return }

        Logger.webExtensions.info("🔄 Ad blocking extension manifest changed — reloading the ad blocking extension")
        do {
            try await manager.reloadExtension(identifier: installed.uniqueIdentifier)
        } catch {
            Logger.webExtensions.error("❌ Failed to reload the ad blocking extension: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Compares enabled embedded types against loaded ones and fires pixels. Runs on the chain.
    private func reportConsistency() {
        guard hasLoadedInstalledExtensions else {
            Logger.webExtensions.debug("🩺 Skipping web extension state check — installed extensions have not been loaded yet")
            return
        }
        let expected = enabledTypesProvider()
        let loaded = manager.loadedEmbeddedExtensionTypes

        Logger.webExtensions.debug("🩺 Web extension state check — expected: [\(expected.map(\.shortLabel).sorted().joined(separator: ", "), privacy: .public)], loaded: [\(loaded.map(\.shortLabel).sorted().joined(separator: ", "), privacy: .public)] — firing web_extension_state_checked")
        pixelFiring.fire(.stateChecked)

        for type in expected.subtracting(loaded) {
            Logger.webExtensions.error("❌ Expected web extension not loaded: \(type.shortLabel, privacy: .public) — firing web_extension_*_not_loaded")
            pixelFiring.fire(.expectedExtensionNotLoaded(type: type))
        }

        if expected.contains(.adBlockingExtension), manager.adBlockingScriptletsVersion() == nil {
            let extensionLoaded = loaded.contains(.adBlockingExtension)
            Logger.webExtensions.error("❌ Ad-blocking scriptlets not fetched (extensionLoaded: \(extensionLoaded, privacy: .public)) — firing web_extension_ad_blocking_scriptlets_not_fetched")
            pixelFiring.fire(.adBlockingScriptletsNotFetched(extensionLoaded: extensionLoaded))
        }
    }

    // MARK: - Serial chain

    @discardableResult
    private func enqueue(clearPendingOnStart: (@MainActor () -> Void)? = nil,
                         onCompletion: (@MainActor () -> Void)? = nil,
                         _ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = tail
        let task = Task { @MainActor in
            defer { onCompletion?() }
            await previous?.value
            clearPendingOnStart?()
            guard !Task.isCancelled else { return }
            await body()
        }
        tail = task
        return task
    }

    private func initialLoadAndSyncDidComplete() {
        initialLoadAndSync = nil
        openInitialLoadGate()
    }

    private func openInitialLoadGate(result: WebExtensionInitialLoadResult = .ready) {
        if !isInitialLoadGateOpen, let startup = manager.pendingEmbeddedBackgroundStartup {
            // The launch deadline already paid for this exact startup. A later navigation must
            // not start another timeout while the same WebKit callback remains outstanding.
            backgroundNavigationReadiness = (startup, Task { .ready })
        }
        isInitialLoadGateOpen = true
        initialLoadTimeoutTask?.cancel()
        initialLoadTimeoutTask = nil
        let waiters = Array(initialLoadAndSyncWaiters.values)
        initialLoadAndSyncWaiters.removeAll()
        waiters.forEach { $0.resume(returning: result) }
    }

    @discardableResult
    private func waitOnInitialLoadAndSync() async -> WebExtensionInitialLoadResult {
        guard !isInitialLoadGateOpen, !Task.isCancelled else { return .ready }
        if initialLoadTimeoutTask == nil {
            // One deadline for every tab and the lifecycle chain, starting with the first wait.
            initialLoadTimeoutTask = Task { @MainActor [weak self, initialLoadTimeout] in
                do {
                    try await Task.sleep(interval: initialLoadTimeout)
                } catch {
                    return
                }
                self?.openInitialLoadGate(result: .timedOut)
            }
        }
        let waiterID = UUID()
        // Cancelling one navigation must not cancel the shared load or release other waiters.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<WebExtensionInitialLoadResult, Never>) in
                guard !isInitialLoadGateOpen, !Task.isCancelled else {
                    continuation.resume(returning: .ready)
                    return
                }
                initialLoadAndSyncWaiters[waiterID] = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.initialLoadAndSyncWaiters.removeValue(forKey: waiterID)?.resume(returning: .ready)
            }
        }
    }
}
