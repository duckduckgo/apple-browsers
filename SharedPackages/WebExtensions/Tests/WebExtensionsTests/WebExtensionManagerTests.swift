//
//  WebExtensionManagerTests.swift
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

@_spi(Testing) import Persistence
import XCTest
import PrivacyConfig
import PrivacyConfigTestsUtils
import WebKit
import ZIPFoundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif
@testable import WebExtensions
import WebExtensionsTestSupport

@available(macOS 15.4, iOS 18.4, *)
final class WebExtensionManagerTests: XCTestCase {

    var installedExtensionStoringMock: InstalledWebExtensionStoringMock!
    var storageProvidingMock: WebExtensionStorageProvidingMock!
    var webExtensionLoadingMock: WebExtensionLoadingMock!
    var windowTabProviderMock: WebExtensionWindowTabProvidingMock!
    var lifecycleDelegateMock: WebExtensionLifecycleDelegateMock!
    var configurationMock: WebExtensionConfigurationProvidingMock!
    private var createdTestExtensionDirs: [URL] = []
    private var recordedSleeps: [TimeInterval] = []
    /// Whether the loader had already been asked to unload when each sleep began, so the tests can
    /// tell a wait that precedes the unload from one that follows it.
    private var unloadCalledAtSleepTime: [Bool] = []
    private var currentDate = Date()

    @MainActor
    override func setUp() {
        super.setUp()

        installedExtensionStoringMock = InstalledWebExtensionStoringMock()
        storageProvidingMock = WebExtensionStorageProvidingMock()
        webExtensionLoadingMock = WebExtensionLoadingMock()
        windowTabProviderMock = WebExtensionWindowTabProvidingMock()
        lifecycleDelegateMock = WebExtensionLifecycleDelegateMock()
        configurationMock = WebExtensionConfigurationProvidingMock()
        recordedSleeps = []
        unloadCalledAtSleepTime = []
        currentDate = Date()
    }

    override func tearDown() {
        webExtensionLoadingMock?.cleanupTestExtensions()
        for dir in createdTestExtensionDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        createdTestExtensionDirs.removeAll()
        installedExtensionStoringMock = nil
        storageProvidingMock = nil
        webExtensionLoadingMock = nil
        windowTabProviderMock = nil
        lifecycleDelegateMock = nil
        configurationMock = nil

        super.tearDown()
    }

    // MARK: - Web view configuration

    @MainActor
    func testWhenExtensionsAreAttached_ThenConfigurationUsesController() {
        let manager = makeManager()
        let configuration = WKWebViewConfiguration()

        configuration.attachWebExtensions(of: manager)

        let attachedController = configuration.webExtensionController
        XCTAssertIdentical(attachedController, manager.controller)
    }

    @MainActor
    func testWhenOtherManagerIsAttached_ThenThatManagerAttaches() throws {
        let manager = MockWebExtensionManaging()
        let configuration = WKWebViewConfiguration()

        configuration.attachWebExtensions(of: manager)

        XCTAssertEqual(manager.attachedConfigurations, [configuration])
    }

    // MARK: - Helper

    @MainActor
    private func makeManager(controllerConfiguration: WKWebExtensionController.Configuration? = nil,
                             cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring? = nil,
                             pixelFiring: WebExtensionPixelFiring = NoOpWebExtensionPixelFiring(),
                             isCPMBackgroundLoadRestartEnabled: @escaping @MainActor () -> Bool = { false },
                             backgroundLoadRecoveryCooldown: TimeInterval = 60,
                             isCPMStableBaseURLEnabled: @escaping @MainActor () -> Bool = { false },
                             isApplicationInBackground: @escaping @MainActor () -> Bool = { false },
                             storageProvider: WebExtensionStorageProviding? = nil,
                             now: @escaping () -> Date = Date.init,
                             scriptletConfiguration: ScriptletConfiguration? = nil,
                             bundledExtensionURL: @escaping (EmbeddedWebExtensionDescriptor) -> URL? = { _ in
                                 XCTFail("Unexpected bundled extension lookup")
                                 return nil
                             },
                             nativeMessagingHandler: WebExtensionNativeMessagingHandling? = nil,
                             isNativeMessagingEnabled: @escaping @MainActor () -> Bool = { true }) -> WebExtensionManager {
        let manager = WebExtensionManager(
            configuration: configurationMock,
            controllerConfiguration: controllerConfiguration,
            windowTabProvider: windowTabProviderMock,
            storageProvider: storageProvider ?? storageProvidingMock,
            installationStore: installedExtensionStoringMock,
            loader: webExtensionLoadingMock,
            lifecycleDelegate: lifecycleDelegateMock,
            pixelFiring: pixelFiring,
            cpmMessagingHealthMonitor: cpmMessagingHealthMonitor,
            isCPMBackgroundLoadRestartEnabled: isCPMBackgroundLoadRestartEnabled,
            backgroundLoadRecoveryCooldown: backgroundLoadRecoveryCooldown,
            isApplicationInBackground: isApplicationInBackground,
            isCPMStableBaseURLEnabled: isCPMStableBaseURLEnabled,
            nativeMessagingHandler: nativeMessagingHandler,
            isNativeMessagingEnabled: isNativeMessagingEnabled,
            scriptletConfiguration: scriptletConfiguration,
            bundledExtensionURL: bundledExtensionURL,
            now: now
        )
        manager.unloadGuard = WebExtensionUnloadGuard(
            now: { [unowned self] in currentDate },
            sleeper: { [unowned self] in
                recordedSleeps.append($0)
                unloadCalledAtSleepTime.append(webExtensionLoadingMock.unloadExtensionCalled)
            }
        )
        return manager
    }

    private func makeInstalledWebExtension(uniqueIdentifier: String,
                                           filename: String = "extension.zip",
                                           name: String? = nil,
                                           version: String? = nil,
                                           embeddedType: DuckDuckGoWebExtensionType? = nil) -> InstalledWebExtension {
        InstalledWebExtension(
            uniqueIdentifier: uniqueIdentifier,
            filename: filename,
            name: name,
            version: version,
            embeddedType: embeddedType
        )
    }

    /// A permission controller whose prompts the user always approves.
    @MainActor
    private func makePermissionController() -> WebExtensionPermissionController {
        WebExtensionPermissionController(store: WebExtensionPermissionStore(keyValueStore: InMemoryThrowingKeyValueStore()),
                                         installationStore: installedExtensionStoringMock,
                                         prompter: ApprovingPermissionPrompter())
    }

    /// Loads a real (backgroundless) extension context into the controller so that
    /// `unloadAllExtensions()` has something to capture for the lightweight reload tests.
    @MainActor
    @discardableResult
    private func loadRealContext(identifier: String,
                                 into controller: WKWebExtensionController,
                                 permissions: [String] = [],
                                 optionalPermissions: [String] = [],
                                 embeddedType: DuckDuckGoWebExtensionType? = nil) async throws -> WKWebExtensionContext {
        let dir = try makeTestExtensionDirectory(permissions: permissions, optionalPermissions: optionalPermissions, embeddedType: embeddedType)
        let webExtension = try await WKWebExtension(resourceBaseURL: dir)
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = identifier
        try controller.load(context)
        return context
    }

    private func makeTestExtensionDirectory(permissions: [String] = [],
                                            optionalPermissions: [String] = [],
                                            embeddedType: DuckDuckGoWebExtensionType? = nil) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ReloadTestExtension-\(UUID().uuidString)")
        var manifest: [String: Any] = [
            "manifest_version": 3,
            "name": "Reload Test Extension",
            "version": "1.0.0",
            "description": "Minimal backgroundless test extension for reload unit tests",
            "permissions": permissions,
            "optional_permissions": optionalPermissions
        ]
        if let embeddedType {
            manifest["browser_specific_settings"] = ["duckduckgo": ["id": embeddedType.rawValue]]
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: manifest).write(to: dir.appendingPathComponent("manifest.json"))
        createdTestExtensionDirs.append(dir)
        return dir
    }

    // MARK: - Subscription events

    @MainActor
    func testWhenEmbeddedExtensionIsNotLoaded_ThenSubscriptionEventStaysQueued() {
        let manager = makeManager()

        manager.sendSubscriptionEvent(WebExtensionSubscriptionEvent(featureName: "f", subscriptionName: "s"))

        XCTAssertEqual(manager.subscriptionEventOutbox.drain().map(\.subscriptionName), ["s"])
    }

    @MainActor
    func testWhenEmbeddedExtensionIsUnloaded_ThenSubscriptionEventStaysQueued() async throws {
        let manager = makeManager()
        let context = try await loadCommandRecordingEmbeddedContext(into: manager)
        try manager.controller.unload(context)

        manager.sendSubscriptionEvent(WebExtensionSubscriptionEvent(featureName: "f", subscriptionName: "s"))

        XCTAssertEqual(manager.subscriptionEventOutbox.drain().map(\.subscriptionName), ["s"])
        XCTAssertTrue(context.performedCommands.isEmpty)
    }

    @MainActor
    func testWhenEmbeddedExtensionIsLoaded_ThenSubscriptionEventIsQueuedAndTheEventCommandPerformed() async throws {
        let manager = makeManager()
        let context = try await loadCommandRecordingEmbeddedContext(into: manager)
        defer { manager.unloadAllExtensions() }

        manager.sendSubscriptionEvent(WebExtensionSubscriptionEvent(featureName: "f", subscriptionName: "s"))

        XCTAssertEqual(context.performedCommands, [WebExtensionSubscriptionEvents.commandIdentifier])
        XCTAssertEqual(manager.subscriptionEventOutbox.drain().map(\.subscriptionName), ["s"],
                       "The extension collects the event after the command, so it must still be queued")
    }

    @MainActor
    func testWhenEmbeddedExtensionHasNoEventCommand_ThenSubscriptionEventStaysQueued() async throws {
        let manager = makeManager()
        let context = try await loadCommandRecordingEmbeddedContext(into: manager, declaresEventCommand: false)
        defer { manager.unloadAllExtensions() }

        manager.sendSubscriptionEvent(WebExtensionSubscriptionEvent(featureName: "f", subscriptionName: "s"))

        XCTAssertTrue(context.performedCommands.isEmpty)
        XCTAssertEqual(manager.subscriptionEventOutbox.drain().map(\.subscriptionName), ["s"])
    }

    @MainActor
    private func loadCommandRecordingEmbeddedContext(into manager: WebExtensionManager,
                                                     declaresEventCommand: Bool = true) async throws -> CommandRecordingContext {
        let identifier = "embedded"
        let directory = try makeTestExtensionDirectory(embeddedType: .embedded)
        if declaresEventCommand {
            let manifestURL = directory.appendingPathComponent("manifest.json")
            var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
            manifest["commands"] = [WebExtensionSubscriptionEvents.commandIdentifier: ["description": "Native events"]]
            try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        }
        let webExtension = try await WKWebExtension(resourceBaseURL: directory)
        let context = CommandRecordingContext(for: webExtension)
        context.uniqueIdentifier = identifier
        try manager.controller.load(context)
        installedExtensionStoringMock.add(makeInstalledWebExtension(uniqueIdentifier: identifier, embeddedType: .embedded))
        return context
    }

    // MARK: - Background wake selection and recovery safety

    @MainActor
    func testError6PersistsNextOriginBeforeRetryOrReloadWhileAppIsBackgrounded() async throws {
        for enabled in [false, true] {
            let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                      isCPMStableBaseURLEnabled: { enabled },
                                      isApplicationInBackground: { true })
            let context = try await loadDeferredEmbeddedContext(UUID().uuidString, into: manager)
            defer { manager.unloadAllExtensions() }
            let liveOrigin = context.baseURL
            context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]

            NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)

            let saved = installedExtensionStoringMock.installedExtension(withUniqueIdentifier: context.uniqueIdentifier)?.cpmOriginIdentifier
            if enabled {
                XCTAssertNotNil(saved, "The next-launch origin must be saved synchronously before recovery can run")
            } else {
                XCTAssertNil(saved, "The P3 kill switch must veto error-triggered rotation")
            }
            XCTAssertEqual(context.baseURL, liveOrigin, "Persisting a replacement must not mutate the live context")
            NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
            XCTAssertEqual(installedExtensionStoringMock.installedExtension(withUniqueIdentifier: context.uniqueIdentifier)?.cpmOriginIdentifier, saved)
            XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
            XCTAssertTrue(context.completions.isEmpty)
        }
    }

    @MainActor
    private func loadDeferredEmbeddedContext(_ identifier: String, into manager: WebExtensionManager) async throws -> DeferredCPMBackgroundContext {
        let directory = try makeTestExtensionDirectory(embeddedType: .embedded)
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["manifest_version"] = 2
        manifest["background"] = ["scripts": ["background.js"], "persistent": false]
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        try "// Background completion ordering fixture".write(to: directory.appendingPathComponent("background.js"), atomically: true, encoding: .utf8)
        let webExtension = try await WKWebExtension(resourceBaseURL: directory)
        let context = DeferredCPMBackgroundContext(for: webExtension)
        context.uniqueIdentifier = identifier
        try manager.controller.load(context)
        installedExtensionStoringMock.add(makeInstalledWebExtension(uniqueIdentifier: identifier, embeddedType: .embedded))
        return context
    }

    @MainActor
    private func loadEmbeddedContext(_ identifier: String, into manager: WebExtensionManager) async throws -> WKWebExtensionContext {
        let directory = try makeTestExtensionDirectory(embeddedType: .embedded)
        let webExtension = try await WKWebExtension(resourceBaseURL: directory)
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = identifier
        try manager.controller.load(context)
        installedExtensionStoringMock.add(makeInstalledWebExtension(uniqueIdentifier: identifier, embeddedType: .embedded))
        return context
    }

    @MainActor
    func testNavigationSelectsNewInstallationWhileOldContextStillExists() async throws {
        let manager = makeManager()
        let oldContext = try await loadEmbeddedContext("old", into: manager)
        let replacement = try await loadEmbeddedContext("replacement", into: manager)
        XCTAssertEqual(manager.controller.extensionContexts.count, 2)
        XCTAssertTrue(manager.embeddedBackgroundContextForNavigation === replacement)
        XCTAssertFalse(manager.embeddedBackgroundContextForNavigation === oldContext)
        manager.unloadAllExtensions()
    }

    @MainActor
    func testNavigationFallsBackWhenReplacementContextIsRemoved() async throws {
        let manager = makeManager()
        let original = try await loadEmbeddedContext("original", into: manager)
        let replacement = try await loadEmbeddedContext("replacement", into: manager)
        try manager.controller.unload(replacement)
        installedExtensionStoringMock.remove(uniqueIdentifier: replacement.uniqueIdentifier)
        XCTAssertTrue(manager.embeddedBackgroundContextForNavigation === original)
        manager.unloadAllExtensions()
    }

    @MainActor
    func testBackgroundRecoveryWithoutDiagnosticsSkipsBackgroundAndAllowsForeground() async throws {
        var isBackground = true
        let manager = makeManager(isCPMBackgroundLoadRestartEnabled: { true }, isApplicationInBackground: { isBackground })
        let context = try await loadEmbeddedContext("embedded", into: manager)
        let error = NSError(domain: "WKWebExtensionContextErrorDomain", code: 6)
        let skipped = manager.recoverEmbeddedBackgroundLoadFailure(error, context: context)
        XCTAssertFalse(skipped)
        isBackground = false
        let scheduled = manager.recoverEmbeddedBackgroundLoadFailure(error, context: context)
        XCTAssertTrue(scheduled, "Skipping in background must not consume the foreground retry")
        let throttled = manager.recoverEmbeddedBackgroundLoadFailure(error, context: context)
        XCTAssertFalse(throttled)
        manager.unloadAllExtensions()
    }

    @MainActor
    func testRetainedFailedBackgroundViewRestartsContextInsteadOfRetrying() async throws {
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        let reloaded = expectation(description: "A retained failed background view restarts the context")
        let observer = Task { @MainActor in
            for await event in manager.lifecycleEvents {
                guard case .reloaded(let identifier, _, _) = event, identifier == "embedded" else { continue }
                reloaded.fulfill()
                return
            }
        }
        defer { observer.cancel() }

        let scheduled = manager.recoverEmbeddedBackgroundLoadFailure(
            NSError(domain: "WKWebExtensionContextErrorDomain", code: 6), context: context)

        XCTAssertTrue(scheduled)
        await fulfillment(of: [reloaded], timeout: 3)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled, "The failed view is replaced by unloading its context")
        XCTAssertEqual(webExtensionLoadingMock.loadedIdentifiers, ["embedded"])
        observer.cancel()
        await observer.value
    }

    @MainActor
    func testOldContextResponseAfterUpgradeCannotResetRestartLimit() async throws {
        var date = Date()
        let monitor = CPMMessagingHealthMonitor(pixelFiring: NoOpWebExtensionPixelFiring(), isUnmeasuredPage: { _ in false })
        let manager = makeManager(controllerConfiguration: .nonPersistent(), cpmMessagingHealthMonitor: monitor,
                                  isCPMBackgroundLoadRestartEnabled: { true }, now: { date })
        let old = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        for _ in 0..<3 {
            try await applyError6Restart(in: manager, context: old)
            date += 61
        }
        let oldURL = URL(string: "https://old-document.example")!
        // Production upgrades install the new identifier before removing the old version.
        let replacement = try await loadDeferredEmbeddedContext("upgraded", into: manager)
        manager.reportLifecycleEvent(.loaded(identifier: "upgraded", type: .embedded))
        XCTAssertIdentical(manager.embeddedBackgroundContextForNavigation, replacement)
        XCTAssertIdentical(manager.context(for: "embedded"), old)
        // The old context's late reply must not heal the replacement.
        monitor.handle(.dashboardResponse(url: oldURL, extensionIdentifier: "embedded"))
        requestError6Restart(in: manager, context: replacement)
        await assertNoFurtherRestart(in: replacement, unloads: 3)
    }

    @MainActor
    func testNewContextResponseAfterUpgradeResetsRestartLimit() async throws {
        var date = Date()
        let monitor = CPMMessagingHealthMonitor(pixelFiring: NoOpWebExtensionPixelFiring(), isUnmeasuredPage: { _ in false })
        let manager = makeManager(controllerConfiguration: .nonPersistent(), cpmMessagingHealthMonitor: monitor,
                                  isCPMBackgroundLoadRestartEnabled: { true }, now: { date })
        let old = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        for _ in 0..<3 {
            try await applyError6Restart(in: manager, context: old)
            date += 61
        }
        let replacement = try await loadDeferredEmbeddedContext("upgraded", into: manager)
        manager.reportLifecycleEvent(.loaded(identifier: "upgraded", type: .embedded))
        let url = URL(string: "https://new-document.example")!
        monitor.handle(.dashboardResponse(url: url, extensionIdentifier: "upgraded"))
        try await applyError6Restart(in: manager, context: replacement)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 4)
    }

    @MainActor
    func testError6RestartLimitSurvivesReplacementContexts() async throws {
        var date = Date()
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true }, now: { date })
        var context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        for attempt in 1...3 {
            try await applyError6Restart(in: manager, context: context)
            XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, attempt)
            // The loader mock leaves the original context loaded. Replace it explicitly so the
            // next error belongs to a fresh generation, as it would after a production restart.
            try manager.controller.unload(context)
            context = try await loadDeferredEmbeddedContext("embedded", into: manager)
            date += 61
        }
        requestError6Restart(in: manager, context: context)
        await assertNoFurtherRestart(in: context, unloads: 3)
        // Repeated errors and foreground events cannot restart after the limit either.
        for _ in 0..<3 {
            date += 61
            requestError6Restart(in: manager, context: context)
            postCPMRecoveryReady()
            await assertNoFurtherRestart(in: context, unloads: 3)
        }
    }

    @MainActor
    func testError6RestartLimitCountsReloadFailures() async throws {
        var date = Date()
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true }, now: { date })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        webExtensionLoadingMock.mockUnloadError = NSError(domain: "test", code: 1)
        for attempt in 1...3 {
            _ = manager.recoverEmbeddedBackgroundLoadFailure(
                NSError(domain: WKWebExtensionContext.errorDomain, code: 6), context: context)
            await waitForUnloadCount(attempt)
            XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, attempt, "A failed reload still consumes an attempt")
            date += 61
        }
        webExtensionLoadingMock.mockUnloadError = nil
        requestError6Restart(in: manager, context: context)
        await assertNoFurtherRestart(in: context, unloads: 3)
    }

    @MainActor
    func testError6RestartLimitHandlesSkippedViewsAndPendingCooldownAcrossWake() async throws {
        var date = Date()
        var isBackground = true
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true }, backgroundLoadRecoveryCooldown: 0.03,
                                  isApplicationInBackground: { isBackground }, now: { date })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        let error = NSError(domain: WKWebExtensionContext.errorDomain, code: 6)
        for _ in 0..<4 {
            context.retainedBackgroundWebView = WKWebView()
            XCTAssertFalse(manager.recoverEmbeddedBackgroundLoadFailure(error, context: context))
            // WebKit replaces the failed view itself while backgrounded. The deferred task skips it.
            context.retainedBackgroundWebView = WKWebView()
            let skipped = expectation(description: "Self-recovered views consume no restart attempts")
            skipped.isInverted = true
            context.onBackgroundLoad = { skipped.fulfill() }
            isBackground = false
            postCPMRecoveryReady()
            await fulfillment(of: [skipped], timeout: 0.03)
            isBackground = true
        }
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 0)
        isBackground = false
        for attempt in 1...3 {
            try await applyError6Restart(in: manager, context: context)
            if attempt < 3 { date += 61 }
        }
        let premature = expectation(description: "The fourth attempt waits for cooldown and foreground")
        premature.isInverted = true
        context.onBackgroundLoad = { premature.fulfill() }
        XCTAssertFalse(manager.recoverEmbeddedBackgroundLoadFailure(error, context: context))
        isBackground = true
        date += 61
        await fulfillment(of: [premature], timeout: 0.1)
        // Wake services the pending attempt, but the restart cap blocks it.
        isBackground = false
        postCPMRecoveryReady()
        postCPMRecoveryReady()
        await assertNoFurtherRestart(in: context, unloads: 3)
    }

    @MainActor
    func testOnlyAVisibleResponseGrantsAFreshRestartBudget() async throws {
        var date = Date()
        let monitor = CPMMessagingHealthMonitor(pixelFiring: NoOpWebExtensionPixelFiring(), isUnmeasuredPage: { _ in false })
        let manager = makeManager(controllerConfiguration: .nonPersistent(), cpmMessagingHealthMonitor: monitor,
                                  isCPMBackgroundLoadRestartEnabled: { true }, now: { date })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        for _ in 0..<3 {
            try await applyError6Restart(in: manager, context: context)
            date += 61
        }
        // The Debug simulation hides responses, so a hidden response is no evidence that the extension works.
        let url = URL(string: "https://current.example/")!
        monitor.setBreakageSimulationEnabled(true)
        monitor.handle(.dashboardResponse(url: url))
        requestError6Restart(in: manager, context: context)
        await assertNoFurtherRestart(in: context, unloads: 3)

        monitor.setBreakageSimulationEnabled(false)
        monitor.handle(.dashboardResponse(url: url))
        for _ in 0..<3 {
            try await applyError6Restart(in: manager, context: context)
            date += 61
        }
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 6, "A visible response grants a fresh budget of three restarts")
        requestError6Restart(in: manager, context: context)
        await assertNoFurtherRestart(in: context, unloads: 6)
    }

    @MainActor
    func testReloadAloneDoesNotResetTheRestartLimitButAResponseAfterItDoes() async throws {
        var date = Date()
        let monitor = CPMMessagingHealthMonitor(pixelFiring: NoOpWebExtensionPixelFiring(), isUnmeasuredPage: { _ in false })
        let manager = makeManager(controllerConfiguration: .nonPersistent(), cpmMessagingHealthMonitor: monitor,
                                  isCPMBackgroundLoadRestartEnabled: { true }, now: { date })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        for _ in 0..<3 {
            try await applyError6Restart(in: manager, context: context)
            date += 61
        }
        try await manager.reloadExtension(identifier: "embedded")
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 4)
        requestError6Restart(in: manager, context: context)
        await assertNoFurtherRestart(in: context, unloads: 4)

        let url = URL(string: "https://recovered.example/")!
        monitor.handle(.dashboardResponse(url: url))
        try await applyError6Restart(in: manager, context: context)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 5)
    }

    @MainActor
    private func requestError6Restart(in manager: WebExtensionManager, context: DeferredCPMBackgroundContext) {
        context.retainedBackgroundWebView = WKWebView()
        _ = manager.recoverEmbeddedBackgroundLoadFailure(
            NSError(domain: WKWebExtensionContext.errorDomain, code: 6), context: context)
    }

    /// The queued recovery task reaches its budget check without suspending, so a few turns of the main
    /// actor run it to completion; no restart may have happened and no background load may be pending.
    @MainActor
    private func assertNoFurtherRestart(in context: DeferredCPMBackgroundContext, unloads: Int,
                                        file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, unloads, file: file, line: line)
        XCTAssertTrue(context.completions.isEmpty, "No background load may have been requested", file: file, line: line)
    }

    @MainActor
    private func waitForUnloadCount(_ count: Int) async {
        for _ in 0..<100 where webExtensionLoadingMock.unloadCallCount < count {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @MainActor
    private func applyError6Restart(in manager: WebExtensionManager, context: DeferredCPMBackgroundContext) async throws {
        context.retainedBackgroundWebView = WKWebView()
        let restarted = expectation(description: "An eligible error-6 restart loads background content")
        context.onBackgroundLoad = { restarted.fulfill() }
        XCTAssertTrue(manager.recoverEmbeddedBackgroundLoadFailure(
            NSError(domain: WKWebExtensionContext.errorDomain, code: 6), context: context))
        await fulfillment(of: [restarted], timeout: 1)
        context.finishBackgroundLoads()
    }

    @MainActor
    func testError6DoesNotRestartBackgroundReplacedBeforeQueuedRecovery() async throws {
        try await assertError6DoesNotRestartNewBackground(retainedFailedView: true)
    }

    @MainActor
    func testError6DoesNotRestartNewBackgroundWhenFailedViewWasReleased() async throws {
        try await assertError6DoesNotRestartNewBackground(retainedFailedView: false)
    }

    @MainActor
    private func assertError6DoesNotRestartNewBackground(retainedFailedView: Bool) async throws {
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = retainedFailedView ? WKWebView() : nil
        context.recordedErrors = [NSError(domain: "WKWebExtensionContextErrorDomain", code: 6)]

        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        // WebKit replaces the failed view before the queued recovery gets its main-actor turn.
        let replacement = WKWebView()
        context.retainedBackgroundWebView = replacement
        context.recordedErrors = []
        let restarted = expectation(description: "A self-recovered background must not be restarted")
        restarted.isInverted = true
        let observer = Task { @MainActor in
            for await event in manager.lifecycleEvents {
                if case .reloaded = event { restarted.fulfill() }
            }
        }
        defer { observer.cancel() }

        await fulfillment(of: [restarted], timeout: 0.2)

        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertIdentical(context.retainedBackgroundWebView, replacement)
        XCTAssertTrue(context.completions.isEmpty, "Do not disturb the replacement with another load request")
    }

    @MainActor
    func testBackgroundError6RestartsOnForegroundWithoutAnotherErrorNotification() async throws {
        var date = Date()
        var isBackground = true
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  isApplicationInBackground: { isBackground }, now: { date })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertTrue(context.completions.isEmpty)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 0)

        let requested = expectation(description: "Foreground resumes the deferred error-6 restart")
        context.onBackgroundLoad = { requested.fulfill() }
        postCPMRecoveryReady()
        XCTAssertTrue(context.completions.isEmpty, "An early notification while still backgrounded must keep recovery pending")
        isBackground = false
        postCPMRecoveryReady()
        postCPMRecoveryReady()
        await fulfillment(of: [requested], timeout: 1)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 1)
        XCTAssertEqual(context.completions.count, 1)
        context.finishBackgroundLoads()
        date += 61
        let replayed = expectation(description: "A completed deferred recovery must not replay after its cooldown")
        replayed.isInverted = true
        context.onBackgroundLoad = { replayed.fulfill() }
        postCPMRecoveryReady()
        await fulfillment(of: [replayed], timeout: 0.1)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 1)
    }

    @MainActor
    func testQueuedError6EnteringBackgroundResumesWithoutConsumingCooldown() async throws {
        var isBackground = false
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  isApplicationInBackground: { isBackground })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        XCTAssertTrue(manager.recoverEmbeddedBackgroundLoadFailure(
            NSError(domain: WKWebExtensionContext.errorDomain, code: 6), context: context))
        isBackground = true
        let premature = expectation(description: "Recovery waits until foreground")
        premature.isInverted = true
        context.onBackgroundLoad = { premature.fulfill() }
        await fulfillment(of: [premature], timeout: 0.1)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)

        let requested = expectation(description: "The skipped task did not consume the recovery cooldown")
        context.onBackgroundLoad = { requested.fulfill() }
        isBackground = false
        postCPMRecoveryReady()
        await fulfillment(of: [requested], timeout: 1)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        context.finishBackgroundLoads()
    }

    @MainActor
    func testDeferredError6LeavesReplacementViewUntouchedOnForeground() async throws {
        try await assertDeferredError6LeavesReplacementViewUntouched(retainedFailedView: true)
    }

    @MainActor
    func testDeferredError6LeavesViewCreatedDuringBackgroundUntouched() async throws {
        try await assertDeferredError6LeavesReplacementViewUntouched(retainedFailedView: false)
    }

    @MainActor
    private func assertDeferredError6LeavesReplacementViewUntouched(retainedFailedView: Bool) async throws {
        for restartEnabled in [false, true] {
            var isBackground = true
            let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                      isCPMBackgroundLoadRestartEnabled: { restartEnabled },
                                      isApplicationInBackground: { isBackground })
            let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
            defer { manager.unloadAllExtensions() }
            context.retainedBackgroundWebView = retainedFailedView ? WKWebView() : nil
            context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
            NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
            let replacement = WKWebView()
            context.retainedBackgroundWebView = replacement
            context.recordedErrors = []
            let disturbed = expectation(description: "Foreground must not disturb WebKit's replacement")
            disturbed.isInverted = true
            context.onBackgroundLoad = { disturbed.fulfill() }
            isBackground = false
            postCPMRecoveryReady()
            postCPMRecoveryReady()
            await fulfillment(of: [disturbed], timeout: 0.1)
            XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
            XCTAssertIdentical(context.retainedBackgroundWebView, replacement)
            XCTAssertTrue(context.completions.isEmpty)
        }
    }

    @MainActor
    func testDeferredError6DoesNotRecoverSupersededContextOnForeground() async throws {
        var isBackground = true
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  isApplicationInBackground: { isBackground })
        let old = try await loadDeferredEmbeddedContext("old", into: manager)
        defer { manager.unloadAllExtensions() }
        old.retainedBackgroundWebView = WKWebView()
        old.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: old)
        let replacement = try await loadDeferredEmbeddedContext("replacement", into: manager)
        replacement.retainedBackgroundWebView = WKWebView()
        let disturbed = expectation(description: "The deferred failure belongs to the superseded context")
        disturbed.isInverted = true
        old.onBackgroundLoad = { disturbed.fulfill() }
        replacement.onBackgroundLoad = { disturbed.fulfill() }
        isBackground = false
        postCPMRecoveryReady()
        await fulfillment(of: [disturbed], timeout: 0.1)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertTrue(old.completions.isEmpty)
        XCTAssertTrue(replacement.completions.isEmpty)
    }

    @MainActor
    func testDeferredError6HonorsRecoveryKillSwitchAndDoesNotReplayLater() async throws {
        var isBackground = true
        var restartEnabled = true
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { restartEnabled },
                                  isApplicationInBackground: { isBackground })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let disturbed = expectation(description: "The runtime kill switch discards deferred recovery")
        disturbed.isInverted = true
        context.onBackgroundLoad = { disturbed.fulfill() }
        restartEnabled = false
        isBackground = false
        postCPMRecoveryReady()
        restartEnabled = true
        postCPMRecoveryReady()
        await fulfillment(of: [disturbed], timeout: 0.1)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertTrue(context.completions.isEmpty)
    }

    @MainActor
    func testDeferredError6HonorsRestartKillSwitchAtForeground() async throws {
        var isBackground = true
        var restartEnabled = true
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { restartEnabled },
                                  isApplicationInBackground: { isBackground })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let disturbed = expectation(description: "Disabling restart leaves the failed background alone")
        disturbed.isInverted = true
        context.onBackgroundLoad = { disturbed.fulfill() }
        restartEnabled = false
        isBackground = false
        postCPMRecoveryReady()
        await fulfillment(of: [disturbed], timeout: 0.2)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertTrue(context.completions.isEmpty)
    }

    @MainActor
    func testDeferredError6DoesNotRetainFailedViewAndLeavesAReleasedOneToWebKit() async throws {
        var isBackground = true
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  cpmMessagingHealthMonitor: CapturingCPMLifecycleMonitor(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  isApplicationInBackground: { isBackground })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        weak var failedView: WKWebView?
        autoreleasepool {
            context.retainedBackgroundWebView = WKWebView()
            failedView = context.retainedBackgroundWebView
            context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
            NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
            context.retainedBackgroundWebView = nil
        }
        // UIKit/WebKit may release their temporary ownership on a later main-loop turn.
        for _ in 0..<150 where failedView != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(failedView, "Pending recovery must not keep WebKit's failed view alive")
        let disturbed = expectation(description: "A released failed view is left to WebKit")
        disturbed.isInverted = true
        context.onBackgroundLoad = { disturbed.fulfill() }
        isBackground = false
        postCPMRecoveryReady()
        await fulfillment(of: [disturbed], timeout: 0.2)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertTrue(context.completions.isEmpty)
    }

    @MainActor
    func testDeferredError6DoesNotBypassCooldownOnForeground() async throws {
        var date = Date()
        var isBackground = false
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  isApplicationInBackground: { isBackground }, now: { date })
        let context = try await startBackgroundRecoveryCooldown(in: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        date += 10
        isBackground = true
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let disturbed = expectation(description: "Foreground must not bypass a cooldown from an actual recovery")
        disturbed.isInverted = true
        context.onBackgroundLoad = { disturbed.fulfill() }
        isBackground = false
        postCPMRecoveryReady()
        await fulfillment(of: [disturbed], timeout: 0.1)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertTrue(context.completions.isEmpty)
        date += 61
        let recovered = expectation(description: "The deferred failure survives until cooldown expires")
        context.onBackgroundLoad = { recovered.fulfill() }
        postCPMRecoveryReady()
        await fulfillment(of: [recovered], timeout: 1)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        context.finishBackgroundLoads()
    }

    @MainActor
    func testCooldownRetriesNewestFailedViewWithoutAnotherForegroundEvent() async throws {
        var date = Date()
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  backgroundLoadRecoveryCooldown: 0.05, now: { date })
        let context = try await startBackgroundRecoveryCooldown(in: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        // A newer view fails with the same error while the timer is already pending.
        context.retainedBackgroundWebView = WKWebView()
        manager.webExtensionController(manager.controller, didCreateBackgroundWebView: try XCTUnwrap(context.retainedBackgroundWebView),
                                       forExtensionContext: context)
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let recovered = expectation(description: "Cooldown expiry services the newest failed view without another event")
        context.onBackgroundLoad = { recovered.fulfill() }
        date += 1
        await fulfillment(of: [recovered], timeout: 2)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 2)
        XCTAssertEqual(context.completions.count, 1)
        context.finishBackgroundLoads()
    }

    @MainActor
    func testCooldownExpiringInBackgroundRetainsFailureUntilForeground() async throws {
        var date = Date()
        var isBackground = false
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  backgroundLoadRecoveryCooldown: 0.05,
                                  isApplicationInBackground: { isBackground }, now: { date })
        let context = try await startBackgroundRecoveryCooldown(in: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        isBackground = true
        date += 1
        let premature = expectation(description: "Timer expiry must not apply recovery in background")
        premature.isInverted = true
        context.onBackgroundLoad = { premature.fulfill() }
        await fulfillment(of: [premature], timeout: 0.15)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        let recovered = expectation(description: "Foreground services the failure whose cooldown already expired")
        context.onBackgroundLoad = { recovered.fulfill() }
        isBackground = false
        postCPMRecoveryReady()
        await fulfillment(of: [recovered], timeout: 1)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        context.finishBackgroundLoads()
    }

    @MainActor
    func testCooldownLeavesHealthyReplacementUntouched() async throws {
        var date = Date()
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  backgroundLoadRecoveryCooldown: 0.05, now: { date })
        let context = try await startBackgroundRecoveryCooldown(in: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let healthy = WKWebView()
        context.retainedBackgroundWebView = healthy
        manager.webExtensionController(manager.controller, didCreateBackgroundWebView: healthy, forExtensionContext: context)
        // WebKit clears errors after the creation callback; delayed historical notifications see no failure.
        context.recordedErrors = []
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let disturbed = expectation(description: "Cooldown expiry must not disturb WebKit's healthy replacement")
        disturbed.isInverted = true
        context.onBackgroundLoad = { disturbed.fulfill() }
        date += 1
        await fulfillment(of: [disturbed], timeout: 0.15)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertIdentical(context.retainedBackgroundWebView, healthy)
        XCTAssertTrue(context.completions.isEmpty)
    }

    @MainActor
    private func startBackgroundRecoveryCooldown(in manager: WebExtensionManager) async throws -> DeferredCPMBackgroundContext {
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        context.retainedBackgroundWebView = WKWebView()
        let restarted = expectation(description: "An applied restart starts the cooldown")
        context.onBackgroundLoad = { restarted.fulfill() }
        XCTAssertTrue(manager.recoverEmbeddedBackgroundLoadFailure(
            NSError(domain: WKWebExtensionContext.errorDomain, code: 6), context: context))
        await fulfillment(of: [restarted], timeout: 1)
        // Restart schedules its background load after releasing the recovery guard and draining pending
        // attempts. Unlike a plain retry, its completion cannot later drain a pending cooldown attempt.
        context.finishBackgroundLoads()
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        webExtensionLoadingMock.unloadExtensionCalled = false
        return context
    }

    @MainActor
    func testCoalescedErrorRemovalAndNewFailureKeepsLatestView() async throws {
        var isBackground = true
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  isApplicationInBackground: { isBackground })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        let error = NSError(domain: WKWebExtensionContext.errorDomain, code: 6)
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [error]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        // Like WebKit, queue notifications without capturing the errors array at mutation time.
        context.retainedBackgroundWebView = WKWebView()
        manager.webExtensionController(manager.controller, didCreateBackgroundWebView: try XCTUnwrap(context.retainedBackgroundWebView),
                                       forExtensionContext: context)
        context.recordedErrors = []
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        }
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6)]
        let notificationsDelivered = expectation(description: "Both delayed error updates arrive")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
            notificationsDelivered.fulfill()
        }
        await fulfillment(of: [notificationsDelivered], timeout: 1)
        let recovered = expectation(description: "Wake recovers the newly failed view")
        context.onBackgroundLoad = { recovered.fulfill() }
        isBackground = false
        postCPMRecoveryReady()
        await fulfillment(of: [recovered], timeout: 1)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 1)
        context.finishBackgroundLoads()
    }

    @MainActor
    func testNewForegroundError6SurvivesOlderQueuedTask() async throws {
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  isApplicationInBackground: { false })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        let firstError = NSError(domain: WKWebExtensionContext.errorDomain, code: 6)
        context.recordedErrors = [firstError]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        // Before the queued task runs, WebKit creates another view which also fails in foreground.
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [firstError, NSError(domain: WKWebExtensionContext.errorDomain, code: 6,
                                                     userInfo: [NSLocalizedDescriptionKey: "New background load failure"])]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let requested = expectation(description: "The newer foreground failure must survive the queued attempt")
        context.onBackgroundLoad = { requested.fulfill() }
        await fulfillment(of: [requested], timeout: 1)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 1)
        context.finishBackgroundLoads()
    }

    @MainActor
    func testNewBackgroundError6SurvivesForegroundBeforeOlderQueuedTask() async throws {
        var isBackground = false
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true },
                                  isApplicationInBackground: { isBackground })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        let firstError = NSError(domain: WKWebExtensionContext.errorDomain, code: 6)
        context.recordedErrors = [firstError]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        // Before the queued task runs, WebKit creates another view which also fails in background.
        isBackground = true
        context.retainedBackgroundWebView = WKWebView()
        context.recordedErrors = [firstError, NSError(domain: WKWebExtensionContext.errorDomain, code: 6,
                                                     userInfo: [NSLocalizedDescriptionKey: "New background load failure"])]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let requested = expectation(description: "Foreground must preserve the newer deferred failure")
        context.onBackgroundLoad = { requested.fulfill() }
        isBackground = false
        postCPMRecoveryReady()
        await fulfillment(of: [requested], timeout: 1)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertEqual(webExtensionLoadingMock.unloadCallCount, 1)
        context.finishBackgroundLoads()
    }

    @MainActor
    private func postCPMRecoveryReady() {
#if os(iOS)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
#else
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
#endif
    }

    @MainActor
    func testHistoricalError6NotificationDoesNotRestartHealthyBackground() async throws {
        var restartEnabled = false
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { restartEnabled })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        let error = NSError(domain: WKWebExtensionContext.errorDomain, code: 6)
        context.recordedErrors = [error]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)

        // Recovery can happen independently while WebKit keeps the historical error entry.
        let healthyView = WKWebView()
        context.retainedBackgroundWebView = healthyView
        restartEnabled = true
        context.recordedErrors = [NSError(domain: WKWebExtensionContext.errorDomain, code: 6), NSError(domain: "unrelated", code: 1)]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        let restarted = expectation(description: "Historical error must not restart a healthy context")
        restarted.isInverted = true
        let observer = Task { @MainActor in
            for await event in manager.lifecycleEvents {
                if case .reloaded = event { restarted.fulfill() }
            }
        }
        defer { observer.cancel() }
        await fulfillment(of: [restarted], timeout: 0.2)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertIdentical(context.retainedBackgroundWebView, healthyView)
        XCTAssertTrue(context.completions.isEmpty)
    }

    @MainActor
    func testAdditionalEqualError6StillRestartsRetainedBackground() async throws {
        try await assertNewError6RestartsRetainedBackground(removeHistoricalError: false)
    }

    @MainActor
    func testError6ReappearingAfterRemovalStillRestartsRetainedBackground() async throws {
        try await assertNewError6RestartsRetainedBackground(removeHistoricalError: true)
    }

    @MainActor
    private func assertNewError6RestartsRetainedBackground(removeHistoricalError: Bool) async throws {
        var restartEnabled = false
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { restartEnabled })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        let error = NSError(domain: WKWebExtensionContext.errorDomain, code: 6)
        context.recordedErrors = [error]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        if removeHistoricalError {
            context.recordedErrors = []
            NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        }
        restartEnabled = true
        context.retainedBackgroundWebView = WKWebView()
        let restarted = expectation(description: "A new failure must still restart the retained view")
        context.onBackgroundLoad = { restarted.fulfill() }
        context.recordedErrors = removeHistoricalError ? [error] : [error, error]
        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)
        await fulfillment(of: [restarted], timeout: 2)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        context.finishBackgroundLoads()
    }

    @MainActor
    func testQueuedError6RestartHonorsRuntimeKillSwitch() async throws {
        var restartEnabled = true
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { restartEnabled })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        context.retainedBackgroundWebView = WKWebView()
        let disturbed = expectation(description: "Disabling restart before execution leaves the failed background alone")
        disturbed.isInverted = true
        context.onBackgroundLoad = { disturbed.fulfill() }
        XCTAssertTrue(manager.recoverEmbeddedBackgroundLoadFailure(
            NSError(domain: "WKWebExtensionContextErrorDomain", code: 6), context: context))
        restartEnabled = false

        await fulfillment(of: [disturbed], timeout: 0.2)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertTrue(context.completions.isEmpty)
    }

    @MainActor
    func testReleasedFailedBackgroundViewIsLeftToWebKit() async throws {
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { true })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        XCTAssertNil(context.retainedBackgroundWebView)
        let disturbed = expectation(description: "WebKit recreates a released failed view itself")
        disturbed.isInverted = true
        context.onBackgroundLoad = { disturbed.fulfill() }

        let scheduled = manager.recoverEmbeddedBackgroundLoadFailure(
            NSError(domain: "WKWebExtensionContextErrorDomain", code: 6), context: context)

        XCTAssertTrue(scheduled)
        await fulfillment(of: [disturbed], timeout: 0.2)
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertTrue(context.completions.isEmpty)
    }

    @MainActor
    func testError6NotificationHonorsBackgroundLoadRestartFlag() async throws {
        let manager = makeManager(controllerConfiguration: .nonPersistent(),
                                  isCPMBackgroundLoadRestartEnabled: { false })
        let context = try await loadDeferredEmbeddedContext("embedded", into: manager)
        defer { manager.unloadAllExtensions() }
        let startup = try XCTUnwrap(manager.prepareEmbeddedBackgroundForNavigation())
        let retried = expectation(description: "Error notification must not bypass the retry flag")
        retried.isInverted = true
        context.onBackgroundLoad = { retried.fulfill() }
        context.recordedErrors = [NSError(domain: "WKWebExtensionContextErrorDomain", code: 6)]

        NotificationCenter.default.post(name: WKWebExtensionContext.errorsDidUpdateNotification, object: context)

        await fulfillment(of: [retried], timeout: 0.2)
        XCTAssertEqual(context.completions.count, 1)
        XCTAssertNil(manager.pendingEmbeddedBackgroundStartup)
        context.finishBackgroundLoads()
        await startup.value
        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
    }

    @MainActor
    func testBackgroundRecoveryIgnoresSupersededContextDuringUpgrade() async throws {
        let manager = makeManager(isCPMBackgroundLoadRestartEnabled: { true })
        let oldContext = try await loadEmbeddedContext("old", into: manager)
        let replacement = try await loadEmbeddedContext("replacement", into: manager)
        let error = NSError(domain: "WKWebExtensionContextErrorDomain", code: 6)
        let skipped = manager.recoverEmbeddedBackgroundLoadFailure(error, context: oldContext)
        XCTAssertFalse(skipped)
        let scheduled = manager.recoverEmbeddedBackgroundLoadFailure(error, context: replacement)
        XCTAssertTrue(scheduled)
        manager.unloadAllExtensions()
    }

    // MARK: - Extension Management Pixel Tests

    @MainActor
    func testWhenAStoreExtensionIsInstalled_ThenInstalledFiresWithItsCatalogEntry() async throws {
        let pixels = EventCapturingPixelFiring()
        let manager = makeManagementPixelManager(pixels: pixels)

        try await manager.installExtension(from: try createTestWebExtension(), storeIdentity: storeIdentity(managementStoreID))

        XCTAssertEqual(pixels.events, ["installed bitwarden"])
    }

    @MainActor
    func testWhenAStoreExtensionIsUpdated_ThenInstalledDoesNotFire() async throws {
        let pixels = EventCapturingPixelFiring()
        let manager = makeManagementPixelManager(pixels: pixels)
        installedExtensionStoringMock.installedExtensions = [storeRecord("old", managementStoreID)]

        try await manager.installExtension(from: try createTestWebExtension(), storeIdentity: storeIdentity(managementStoreID), replacing: "old")

        XCTAssertEqual(pixels.events, [])
    }

    @MainActor
    func testWhenAStoreExtensionIsUninstalled_ThenUninstalledFiresWithItsCatalogEntry() throws {
        let pixels = EventCapturingPixelFiring()
        let manager = makeManagementPixelManager(pixels: pixels)
        installedExtensionStoringMock.installedExtensions = [storeRecord("bitwarden", managementStoreID)]

        try manager.uninstallExtension(identifier: "bitwarden")

        XCTAssertEqual(pixels.events, ["uninstalled bitwarden"])
    }

    /// Internal users install these extensions through the Web Store's override, so the remote catalog may
    /// not list them. Pixels still name them.
    @MainActor
    func testWhenAnOverrideExtensionIsNotInTheCatalog_ThenItIsReportedByName() throws {
        let namesByStoreID: [ChromeWebStoreID: String] = [
            .protonPass: "protonPass",
            .dashlane: "dashlane",
            .nordPass: "nordPass",
            .roboForm: "roboForm"
        ]
        for (storeID, name) in namesByStoreID {
            let pixels = EventCapturingPixelFiring()
            let manager = makeManagementPixelManager(pixels: pixels)
            installedExtensionStoringMock.installedExtensions = [storeRecord(name, storeID.rawValue)]

            try manager.uninstallExtension(identifier: name)

            XCTAssertEqual(pixels.events, ["uninstalled \(name)"], name)
        }
    }

    @MainActor
    func testWhenAWebStoreExtensionIsNeitherInTheCatalogNorKnown_ThenItIsReportedAsOther() throws {
        let pixels = EventCapturingPixelFiring()
        let manager = makeManagementPixelManager(pixels: pixels)
        installedExtensionStoringMock.installedExtensions = [storeRecord("unknown", "abcdefghijklmnopabcdefghijklmnop")]

        try manager.uninstallExtension(identifier: "unknown")

        XCTAssertEqual(pixels.events, ["uninstalled other"])
    }

    @MainActor
    func testWhenAnExtensionFromOutsideTheStoreIsDisabled_ThenItIsReportedAsOther() async throws {
        let pixels = EventCapturingPixelFiring()
        let manager = makeManagementPixelManager(pixels: pixels)
        installedExtensionStoringMock.installedExtensions = [
            InstalledWebExtension(uniqueIdentifier: "manual", filename: "manual", name: nil, version: "1")
        ]

        try await manager.disableExtension(identifier: "manual")

        XCTAssertEqual(pixels.events, ["disabled other"])
    }

    @MainActor
    func testWhenAStoreExtensionIsDisabledAndEnabled_ThenEachFiresOnce() async throws {
        let pixels = EventCapturingPixelFiring()
        let manager = makeManagementPixelManager(pixels: pixels)
        installedExtensionStoringMock.installedExtensions = [storeRecord("bitwarden", managementStoreID)]

        try await manager.disableExtension(identifier: "bitwarden")
        try await manager.disableExtension(identifier: "bitwarden")
        try await manager.enableExtension(identifier: "bitwarden")
        try await manager.enableExtension(identifier: "bitwarden")

        XCTAssertEqual(pixels.events, ["disabled bitwarden", "enabled bitwarden"])
    }

#if os(macOS)
    /// Each install is judged once, 14 days later: retained while installed and enabled, churned otherwise.
    @MainActor
    func testWhenAStoreExtensionHasBeenInstalledFor14Days_ThenRetentionIsReportedOnce() async throws {
        let retainedID = String(repeating: "a", count: 32)
        let disabledID = String(repeating: "b", count: 32)
        let removedID = String(repeating: "c", count: 32)
        var date = Date(timeIntervalSince1970: 0)
        let pixels = EventCapturingPixelFiring()
        let manager = makeManagementPixelManager(pixels: pixels, now: { date })
        for extensionID in [retainedID, disabledID, removedID] {
            try await manager.installExtension(from: try createTestWebExtension(), storeIdentity: storeIdentity(extensionID))
        }
        let identifier = { (extensionID: String) in
            try XCTUnwrap(self.installedExtensionStoringMock.installedExtensions.first { $0.storeIdentity?.id == extensionID }?.uniqueIdentifier)
        }
        try await manager.disableExtension(identifier: identifier(disabledID))
        try manager.uninstallExtension(identifier: identifier(removedID))
        var checkedEvents = pixels.events.count
        let newEvents = {
            defer { checkedEvents = pixels.events.count }
            return Array(pixels.events.dropFirst(checkedEvents))
        }

        date += 14 * 24 * 60 * 60 - 1
        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(newEvents(), [], "Nothing is due before 14 days")

        date += 60 * 60
        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(newEvents(), [
            "retained other",
            "churned other",
            "churned other"
        ])

        date += 2 * 60 * 60
        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(newEvents(), [], "Each install is judged once")
        XCTAssertEqual(pixels.installedCountCount, 3, "The count is sent on each hourly check")
    }

    @MainActor
    func testWhenTheStoreCatalogIsUnavailable_ThenNeitherCountNorRetentionIsReported() async throws {
        var date = Date(timeIntervalSince1970: 0)
        let pixels = EventCapturingPixelFiring()
        let manager = makeManagementPixelManager(pixels: pixels, now: { date }, isCatalogAvailable: false)
        try await manager.installExtension(from: try createTestWebExtension(), storeIdentity: storeIdentity(managementStoreID))
        let installEvents = pixels.events.count

        date += 14 * 24 * 60 * 60
        manager.eventsListener.onBrowsingActivity?()

        XCTAssertEqual(pixels.events.count, installEvents)
        XCTAssertEqual(pixels.installedCountCount, 0)
    }

#endif

    // MARK: - Install Extension Tests

    @MainActor
    func testWhenExtensionIsInstalled_ThenStorageProviderIsCalled() async throws {
        let manager = makeManager()
        let sourceURL = try createTestWebExtension()

        try await manager.installExtension(from: sourceURL)

        XCTAssertTrue(storageProvidingMock.copyExtensionCalled)
        XCTAssertEqual(storageProvidingMock.copyExtensionSourceURL, sourceURL)
    }

    @MainActor
    func testWhenExtensionIsInstalled_ThenExtensionIsStored() async throws {
        let manager = makeManager()
        let sourceURL = try createTestWebExtension()

        try await manager.installExtension(from: sourceURL)

        XCTAssertTrue(installedExtensionStoringMock.addCalled)
        XCTAssertNotNil(installedExtensionStoringMock.addedExtension?.uniqueIdentifier)
        XCTAssertEqual(storageProvidingMock.copyExtensionIdentifier, installedExtensionStoringMock.addedExtension?.uniqueIdentifier)
    }

    @MainActor
    func testWhenPermissionsAreDisabled_ThenUnbundledManifestDoesNotSetEmbeddedIdentity() async throws {
        var checkedBundle = false
        let manager = makeManager(bundledExtensionURL: { _ in
            checkedBundle = true
            return nil
        })
        let sourceURL = try makeTestExtensionDirectory(embeddedType: .embedded)

        try await manager.installExtension(from: sourceURL)

        XCTAssertTrue(checkedBundle)
        XCTAssertNil(installedExtensionStoringMock.addedExtension?.embeddedType)
    }

    @MainActor
    func testWhenExtensionIsInstalled_ThenLoaderIsCalled() async throws {
        let manager = makeManager()
        let sourceURL = try createTestWebExtension()

        try await manager.installExtension(from: sourceURL)

        XCTAssertTrue(webExtensionLoadingMock.loadWebExtensionCalled)
    }

    @MainActor
    func testWhenExtensionIsInstalled_ThenLifecycleDelegateDidUpdateIsCalled() async throws {
        let manager = makeManager()
        let sourceURL = try createTestWebExtension()

        try await manager.installExtension(from: sourceURL)

        XCTAssertTrue(lifecycleDelegateMock.didUpdateExtensionsCalled)
    }

    @MainActor
    func testWhenInstallFails_ThenStorageIsCleanedUp() async throws {
        let manager = makeManager()
        let sourceURL = try createTestWebExtension()
        webExtensionLoadingMock.mockError = NSError(domain: "test", code: 1)

        do {
            try await manager.installExtension(from: sourceURL)
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertFalse(installedExtensionStoringMock.addCalled)
            XCTAssertTrue(storageProvidingMock.removeExtensionCalled)
        }
    }

    @MainActor
    func testStoreExtensionInstallationNotifiesWithStoreIDAfterStateUpdate() async throws {
        let manager = makeManager()
        let sourceURL = try createTestWebExtension()
        let identity = WebExtensionStoreIdentity(store: .chromeWebStore, id: String(repeating: "a", count: 32))
        let store = installedExtensionStoringMock!
        let changed = expectation(forNotification: .chromeWebStoreExtensionChanged, object: manager) { notification in
            XCTAssertEqual(notification.userInfo?["extensionId"] as? String, identity.id)
            XCTAssertEqual(store.installedExtensions.first?.storeIdentity, identity)
            return true
        }

        try await manager.installExtension(from: sourceURL, storeIdentity: identity)

        await fulfillment(of: [changed], timeout: 1)
    }

    @MainActor
    func testNonStoreExtensionInstallationDoesNotSendStoreNotification() async throws {
        let manager = makeManager()
        let sourceURL = try createTestWebExtension()
        let changed = expectation(forNotification: .chromeWebStoreExtensionChanged, object: manager)
        changed.isInverted = true

        try await manager.installExtension(from: sourceURL)

        await fulfillment(of: [changed], timeout: 0.01)
    }

    @MainActor
    func testFailedStoreExtensionInstallationDoesNotSendChangeNotification() async throws {
        let manager = makeManager()
        let sourceURL = try createTestWebExtension()
        webExtensionLoadingMock.mockError = NSError(domain: "test", code: 1)
        let changed = expectation(forNotification: .chromeWebStoreExtensionChanged, object: manager)
        changed.isInverted = true

        do {
            try await manager.installExtension(
                from: sourceURL,
                storeIdentity: .init(store: .chromeWebStore, id: String(repeating: "a", count: 32))
            )
            XCTFail("Expected installation to fail")
        } catch {
            XCTAssertTrue(installedExtensionStoringMock.installedExtensions.isEmpty)
        }

        await fulfillment(of: [changed], timeout: 0.01)
    }

    // MARK: - Uninstall Extension Tests

    @MainActor
    func testWhenExtensionIsUninstalled_ThenIdentifierIsRemovedFromStore() throws {
        let manager = makeManager()
        let identifier = "extension.zip"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]

        try manager.uninstallExtension(identifier: identifier)

        XCTAssertTrue(installedExtensionStoringMock.removeCalled)
        XCTAssertEqual(installedExtensionStoringMock.removedIdentifier, identifier)
    }

    @MainActor
    func testWhenExtensionIsUninstalled_ThenLoaderUnloadIsCalled() throws {
        let manager = makeManager()
        let identifier = "extension.zip"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]

        try manager.uninstallExtension(identifier: identifier)

        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertEqual(webExtensionLoadingMock.unloadedIdentifier, identifier)
    }

    @MainActor
    func testWhenExtensionIsUninstalled_ThenStorageProviderRemovesExtension() throws {
        let manager = makeManager()
        let identifier = "extension.zip"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]

        try manager.uninstallExtension(identifier: identifier)

        XCTAssertTrue(storageProvidingMock.removeExtensionCalled)
        XCTAssertEqual(storageProvidingMock.removeExtensionIdentifier, identifier)
    }

    @MainActor
    func testWhenExtensionIsUninstalled_ThenLifecycleDelegateDidUpdateIsCalled() throws {
        let manager = makeManager()
        let identifier = "extension.zip"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]

        try manager.uninstallExtension(identifier: identifier)

        XCTAssertTrue(lifecycleDelegateMock.didUpdateExtensionsCalled)
    }

    @MainActor
    func testStoreExtensionRemovalNotifiesWithStoreIDAfterStateUpdate() throws {
        let manager = makeManager()
        let storeID = String(repeating: "a", count: 32)
        let store = installedExtensionStoringMock!
        store.installedExtensions = [InstalledWebExtension(uniqueIdentifier: "local-id", filename: "extension.zip",
                                                          name: nil, version: nil, storeIdentity: .init(store: .chromeWebStore, id: storeID))]
        let removed = expectation(forNotification: .chromeWebStoreExtensionChanged, object: manager) { notification in
            XCTAssertEqual(notification.userInfo?["extensionId"] as? String, storeID)
            XCTAssertTrue(store.installedExtensions.isEmpty)
            return true
        }

        try manager.uninstallExtension(identifier: "local-id")

        wait(for: [removed], timeout: 1)
    }

    @MainActor
    func testNonStoreExtensionRemovalDoesNotSendStoreNotification() throws {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: "local-id")]
        let removed = expectation(forNotification: .chromeWebStoreExtensionChanged, object: manager)
        removed.isInverted = true

        try manager.uninstallExtension(identifier: "local-id")

        wait(for: [removed], timeout: 0.01)
    }

    @MainActor
    func testFailedStoreExtensionRemovalDoesNotSendSuccessNotification() {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            InstalledWebExtension(uniqueIdentifier: "local-id", filename: "extension.zip", name: nil, version: nil,
                                  storeIdentity: .init(store: .chromeWebStore, id: String(repeating: "a", count: 32)))
        ]
        storageProvidingMock.mockRemoveError = NSError(domain: "test", code: 1)
        let removed = expectation(forNotification: .chromeWebStoreExtensionChanged, object: manager)
        removed.isInverted = true

        XCTAssertThrowsError(try manager.uninstallExtension(identifier: "local-id"))

        wait(for: [removed], timeout: 0.01)
    }

    // MARK: - Uninstall All Extensions Tests

    @MainActor
    func testWhenUninstallAllExtensions_ThenAllIdentifiersAreUninstalled() {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1.zip"),
            makeInstalledWebExtension(uniqueIdentifier: "extension2.zip")
        ]

        let results = manager.uninstallAllExtensions()

        XCTAssertEqual(results.count, 2)
    }

    @MainActor
    func testWhenUninstallAllExtensions_ThenResultsContainSuccessAndFailures() {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1.zip"),
            makeInstalledWebExtension(uniqueIdentifier: "extension2.zip")
        ]

        let results = manager.uninstallAllExtensions()

        for result in results {
            switch result {
            case .success:
                continue
            case .failure:
                XCTFail("Expected all uninstalls to succeed with mock")
            }
        }
    }

    // MARK: - Disable/Enable Extension Tests

    @MainActor
    func testWhenExtensionIsDisabled_ThenLoaderUnloadsItAndStoreMarksItDisabled() async throws {
        let manager = makeManager()
        let identifier = "extension1"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]
        try await loadRealContext(identifier: identifier, into: manager.controller)

        try await manager.disableExtension(identifier: identifier)

        XCTAssertEqual(webExtensionLoadingMock.unloadedIdentifier, identifier)
        XCTAssertEqual(installedExtensionStoringMock.installedExtension(withUniqueIdentifier: identifier)?.isDisabled, true)
        XCTAssertFalse(storageProvidingMock.removeExtensionCalled)
        XCTAssertTrue(lifecycleDelegateMock.didUpdateExtensionsCalled)
    }

    @MainActor
    func testWhenEmbeddedExtensionIsDisabled_ThenDisablingFailsAndExtensionStaysEnabled() async {
        let manager = makeManager()
        let identifier = "embedded"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier, embeddedType: .embedded)]

        do {
            try await manager.disableExtension(identifier: identifier)
            XCTFail("Expected an error")
        } catch WebExtensionError.embeddedExtensionCannotBeDisabled {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertEqual(installedExtensionStoringMock.installedExtension(withUniqueIdentifier: identifier)?.isDisabled, false)
    }

    @MainActor
    func testWhenUnloadingFails_ThenExtensionIsNotMarkedDisabled() async throws {
        let manager = makeManager()
        let identifier = "extension1"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]
        try await loadRealContext(identifier: identifier, into: manager.controller)
        webExtensionLoadingMock.mockUnloadError = NSError(domain: "test", code: 1)

        do {
            try await manager.disableExtension(identifier: identifier)
            XCTFail("Expected an error")
        } catch {}

        XCTAssertEqual(installedExtensionStoringMock.installedExtension(withUniqueIdentifier: identifier)?.isDisabled, false)
    }

    @MainActor
    func testWhenLoadInstalledExtensions_ThenDisabledExtensionsAreSkipped() async {
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1"),
            InstalledWebExtension(uniqueIdentifier: "extension2", filename: "extension.zip", name: nil, version: nil, isDisabled: true)
        ]
        let manager = makeManager()

        await manager.loadInstalledExtensions()

        XCTAssertEqual(webExtensionLoadingMock.loadedIdentifiers, ["extension1"])
        XCTAssertEqual(storageProvidingMock.cleanupOrphanedExtensionsKnownIdentifiers, ["extension1", "extension2"])
    }

    @MainActor
    func testWhenDisabledExtensionIsEnabled_ThenLoaderLoadsItAndStoreMarksItEnabled() async throws {
        let manager = makeManager()
        let identifier = "extension1"
        installedExtensionStoringMock.installedExtensions = [
            InstalledWebExtension(uniqueIdentifier: identifier, filename: "extension.zip", name: nil, version: nil, isDisabled: true)
        ]

        try await manager.enableExtension(identifier: identifier)

        XCTAssertEqual(webExtensionLoadingMock.loadedIdentifiers, [identifier])
        XCTAssertEqual(installedExtensionStoringMock.installedExtension(withUniqueIdentifier: identifier)?.isDisabled, false)
        XCTAssertTrue(lifecycleDelegateMock.didUpdateExtensionsCalled)
    }

    @MainActor
    func testWhenLoadingFails_ThenExtensionStaysDisabled() async {
        let manager = makeManager()
        let identifier = "extension1"
        installedExtensionStoringMock.installedExtensions = [
            InstalledWebExtension(uniqueIdentifier: identifier, filename: "extension.zip", name: nil, version: nil, isDisabled: true)
        ]
        webExtensionLoadingMock.mockError = NSError(domain: "test", code: 1)

        do {
            try await manager.enableExtension(identifier: identifier)
            XCTFail("Expected an error")
        } catch {}

        XCTAssertEqual(installedExtensionStoringMock.installedExtension(withUniqueIdentifier: identifier)?.isDisabled, true)
    }

    @MainActor
    func testWhenDisabledExtensionNameIsRequested_ThenReturnsNameFromStore() {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            InstalledWebExtension(uniqueIdentifier: "extension1", filename: "extension.zip", name: "Stored Name", version: nil, isDisabled: true)
        ]

        XCTAssertEqual(manager.extensionName(for: "extension1"), "Stored Name")
    }

    @MainActor
    func testWhenExtensionIsDisabledBeforeLightweightReload_ThenItIsNotReloaded() async throws {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: "extension1")]
        try await loadRealContext(identifier: "extension1", into: manager.controller)
        manager.unloadAllExtensions()

        try await manager.disableExtension(identifier: "extension1")
        await manager.reloadInstalledExtensions()

        XCTAssertFalse(webExtensionLoadingMock.reloadWebExtensionCalled)
        XCTAssertNil(manager.context(for: "extension1"))
    }

    @MainActor
    func testWhenExtensionIsDisabledDuringLightweightReload_ThenItIsUnloadedAgain() async throws {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: "extension1")]
        try await loadRealContext(identifier: "extension1", into: manager.controller)
        manager.unloadAllExtensions()
        webExtensionLoadingMock.loadHandler = { [unowned self] identifier, controller in
            // The disable finds no context yet, so it only marks the record.
            try await manager.disableExtension(identifier: identifier)
            XCTAssertFalse(webExtensionLoadingMock.unloadExtensionCalled)
            try await loadRealContext(identifier: identifier, into: controller)
        }

        await manager.reloadInstalledExtensions()

        XCTAssertEqual(webExtensionLoadingMock.unloadedIdentifier, "extension1")
        XCTAssertEqual(installedExtensionStoringMock.installedExtension(withUniqueIdentifier: "extension1")?.isDisabled, true)
    }

    @MainActor
    func testWhenExtensionIsDisabledDuringInstalledExtensionsLoad_ThenItIsUnloadedAgain() async throws {
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: "extension1")]
        webExtensionLoadingMock.mockLoadResults = [.success(WebExtensionLoadResult(identifier: "extension1",
                                                                                   filename: "extension.zip",
                                                                                   displayName: nil,
                                                                                   version: nil))]
        let manager = makeManager()
        webExtensionLoadingMock.loadHandler = { [unowned self] identifier, controller in
            try await manager.disableExtension(identifier: identifier)
            try await loadRealContext(identifier: identifier, into: controller)
        }

        await manager.loadInstalledExtensions()

        XCTAssertEqual(webExtensionLoadingMock.unloadedIdentifier, "extension1")
        XCTAssertEqual(installedExtensionStoringMock.installedExtension(withUniqueIdentifier: "extension1")?.isDisabled, true)
    }

    // MARK: - Load Installed Extensions Tests

    @MainActor
    func testWhenLoadInstalledExtensions_ThenLoaderIsCalledWithIdentifiers() async {
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1"),
            makeInstalledWebExtension(uniqueIdentifier: "extension2")
        ]
        let manager = makeManager()

        await manager.loadInstalledExtensions()

        XCTAssertTrue(webExtensionLoadingMock.loadWebExtensionsCalled)
        XCTAssertEqual(webExtensionLoadingMock.loadedIdentifiers, ["extension1", "extension2"])
    }

    @MainActor
    func testWhenLoadInstalledExtensions_ThenLifecycleDelegateWillLoadIsCalled() async {
        let manager = makeManager()

        await manager.loadInstalledExtensions()

        XCTAssertTrue(lifecycleDelegateMock.willLoadExtensionsCalled)
    }

    @MainActor
    func testWhenLoadInstalledExtensions_ThenLifecycleDelegateDidUpdateIsCalled() async {
        let manager = makeManager()

        await manager.loadInstalledExtensions()

        XCTAssertTrue(lifecycleDelegateMock.didUpdateExtensionsCalled)
    }

    @MainActor
    func testWhenExtensionsLoad_ThenListenerForwardsToController() async {
        let manager = makeManager()
        let listener = manager.eventsListener as? WebExtensionEventsListener
        let message = "Events before the first load are dropped"
        XCTAssertNil(listener?.controller, message)

        await manager.loadInstalledExtensions()

        XCTAssertIdentical(listener?.controller, manager.controller)
    }

    @MainActor
    func testWhenEmbeddedSyncStarts_ThenListenerForwardsToController() async {
        let manager = makeManager()
        let listener = manager.eventsListener as? WebExtensionEventsListener
        XCTAssertNil(listener?.controller)

        await manager.syncEmbeddedExtensions(enabledTypes: [])

        XCTAssertIdentical(listener?.controller, manager.controller)
    }

    @MainActor
    func testCPMSyncErrorMarksOnlyBeforeLoadAndPreservesCause() async throws {
        let directory = try makeTestExtensionDirectory(embeddedType: .embedded)
        let bundle = directory.appendingPathExtension("zip")
        createdTestExtensionDirs.append(bundle)
        try FileManager.default.zipItem(at: directory, to: bundle, shouldKeepParent: false)
        let cause = NSError(domain: NSPOSIXErrorDomain, code: 13)
        let original = NSError(domain: NSCocoaErrorDomain,
                               code: CocoaError.fileWriteNoPermission.rawValue,
                               userInfo: [NSUnderlyingErrorKey: cause, "test_context": "retained"])
        storageProvidingMock.mockCopyError = original
        storageProvidingMock.mockExtractError = original
        installedExtensionStoringMock.add(makeInstalledWebExtension(uniqueIdentifier: "old-cpm", version: "0.0.1", embeddedType: .embedded))
        let pixels = EventCapturingPixelFiring()
        let manager = makeManager(pixelFiring: pixels, bundledExtensionURL: { _ in bundle })

        await manager.syncCPMExtensionBeforeLoad(isEnabled: true)
        await manager.syncEmbeddedExtensions(enabledTypes: [.embedded])

        XCTAssertEqual(pixels.cpmInstallErrors.map(\.domain), [NSCocoaErrorDomain + ".before_load", NSCocoaErrorDomain])
        for error in pixels.cpmInstallErrors {
            XCTAssertEqual(error.code, original.code)
            XCTAssertEqual(error.userInfo as NSDictionary, original.userInfo as NSDictionary)
        }
        XCTAssertEqual(original.domain, NSCocoaErrorDomain)

        let missingBundlePixels = EventCapturingPixelFiring()
        let missingBundleManager = makeManager(pixelFiring: missingBundlePixels, bundledExtensionURL: { _ in nil })
        await missingBundleManager.syncCPMExtensionBeforeLoad(isEnabled: true)
        await missingBundleManager.syncEmbeddedExtensions(enabledTypes: [.embedded])

        XCTAssertEqual(missingBundlePixels.cpmInstallErrors.map(\.domain), ["WebExtensionEmbeddedSync.before_load", "WebExtensionEmbeddedSync"])
        for error in missingBundlePixels.cpmInstallErrors {
            XCTAssertEqual(error.code, 1)
            XCTAssertEqual(error.localizedDescription, "Bundled extension was not found.")
            XCTAssertNil(error.userInfo[NSUnderlyingErrorKey])
        }
    }

    @MainActor
    func testScriptletUpdateReloadsAnAlreadyLoadedContext() async throws {
        let manager = try await makeManagerWithLoadedAdBlocker()

        try await manager.reloadExtension(for: .adBlockingExtension)

        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled)
        XCTAssertEqual(webExtensionLoadingMock.unloadedIdentifier, "old-adblock")
        XCTAssertTrue(webExtensionLoadingMock.loadWebExtensionCalled)
    }

    @MainActor
    func testWhenLoadInstalledExtensions_ThenOrphanedExtensionsAreCleaned() async {
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1"),
            makeInstalledWebExtension(uniqueIdentifier: "extension2")
        ]
        let manager = makeManager()

        await manager.loadInstalledExtensions()

        XCTAssertTrue(storageProvidingMock.cleanupOrphanedExtensionsCalled)
        XCTAssertEqual(storageProvidingMock.cleanupOrphanedExtensionsKnownIdentifiers, Set(["extension1", "extension2"]))
    }

    // MARK: - Reload Installed Extensions Tests

    @MainActor
    func testWhenExplicitReloadUnloadFails_ThenFiresReloadErrorPixel() async throws {
        let pixelFiring = CapturingReloadErrorPixelFiring()
        let manager = makeManager(pixelFiring: pixelFiring)
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1", embeddedType: .embedded)
        ]
        webExtensionLoadingMock.mockUnloadError = NSError(domain: "test", code: 1)

        do {
            try await manager.reloadExtension(identifier: "extension1")
            XCTFail("Expected reload to fail")
        } catch {
            XCTAssertEqual(pixelFiring.records, [
                .init(type: .embedded, trigger: .explicit, phase: .unload, errorDomain: "test", errorCode: "1")
            ])
        }
    }

    @MainActor
    func testWhenExplicitReloadLoadFails_ThenFiresReloadErrorPixel() async throws {
        let pixelFiring = CapturingReloadErrorPixelFiring()
        let manager = makeManager(pixelFiring: pixelFiring)
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1", embeddedType: .embedded)
        ]
        webExtensionLoadingMock.mockError = NSError(
            domain: WKWebExtensionContext.errorDomain,
            code: WKWebExtensionContext.Error.Code.baseURLAlreadyInUse.rawValue
        )

        do {
            try await manager.reloadExtension(identifier: "extension1")
            XCTFail("Expected reload to fail")
        } catch {
            XCTAssertEqual(pixelFiring.records, [
                .init(type: .embedded, trigger: .explicit, phase: .load,
                      errorDomain: WKWebExtensionContext.errorDomain,
                      errorCode: String(WKWebExtensionContext.Error.Code.baseURLAlreadyInUse.rawValue))
            ])
        }
    }

    @MainActor
    func testWhenReloadInstalledExtensionsCalledWithEmptyCache_ThenFallsBackToFullLoad() async {
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1")
        ]
        webExtensionLoadingMock.mockLoadResults = [
            .success(WebExtensionLoadResult(identifier: "extension1", filename: "extension.zip", displayName: "Extension 1", version: "1.0"))
        ]
        let manager = makeManager()

        await manager.reloadInstalledExtensions()

        // With nothing captured by a prior unload, reload must fall back to the full load path.
        XCTAssertTrue(webExtensionLoadingMock.loadWebExtensionsCalled)
        XCTAssertFalse(webExtensionLoadingMock.reloadWebExtensionCalled)
    }

    @MainActor
    func testWhenFullLoadFollowsDataClearing_ThenReportsEmbeddedExtensionReload() async throws {
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1", embeddedType: .embedded)
        ]
        webExtensionLoadingMock.mockLoadResults = [
            .success(WebExtensionLoadResult(identifier: "extension1", filename: "extension.zip", displayName: "Extension 1", version: "1.0"))
        ]
        let monitor = CapturingCPMLifecycleMonitor()
        let manager = makeManager(cpmMessagingHealthMonitor: monitor)
        try await loadRealContext(identifier: "extension1", into: manager.controller)

        manager.unloadAllExtensions()
        await manager.loadInstalledExtensions()

        XCTAssertTrue(monitor.lifecycleEvents.contains { event in
            if case .reloaded = event { return true }
            return false
        })
    }

    @MainActor
    func testWhenATabClosesThenTheHealthMonitorIsToldItsIdentifier() throws {
        let monitor = CapturingCPMTabClosedMonitor()
        let manager = makeManager(cpmMessagingHealthMonitor: monitor)
        let tab = MonitoredStubTab(identifier: "tab-1")

        manager.eventsListener.didCloseTab(tab, windowIsClosing: false)
        manager.eventsListener.withTabLifecycleEventsSuppressed {
            manager.eventsListener.didCloseTab(MonitoredStubTab(identifier: "moved"), windowIsClosing: false)
        }

        XCTAssertEqual(monitor.closedTabs, ["tab-1"], "a tab that only moves between windows is not closed")
    }

    @MainActor
    func testWhenATabIsReplacedThenTheHealthMonitorIsToldTheOldTabClosed() throws {
        let monitor = CapturingCPMTabClosedMonitor()
        let manager = makeManager(cpmMessagingHealthMonitor: monitor)

        manager.eventsListener.didReplaceTab(MonitoredStubTab(identifier: "old"), with: MonitoredStubTab(identifier: "new"))

        XCTAssertEqual(monitor.closedTabs, ["old"], "the replaced tab no longer waits for a message")
    }

    @MainActor
    func testWhenTheEmbeddedExtensionIsUninstalledThenTheHealthMonitorIsToldItIsRemoved() throws {
        let monitor = CapturingCPMRemovalMonitor()
        let manager = makeManager(cpmMessagingHealthMonitor: monitor)
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "other-id"),
            makeInstalledWebExtension(uniqueIdentifier: "embedded-id", embeddedType: .embedded)
        ]

        try manager.uninstallExtension(identifier: "other-id")
        XCTAssertEqual(monitor.removalCount, 0, "only the embedded extension answers for CPM")

        try manager.uninstallExtension(identifier: "embedded-id")
        XCTAssertEqual(monitor.removalCount, 1)
    }

    @MainActor
    func testWhenExtensionsAreUnloadedForDataClearingThenWillReloadIsReportedImmediately() async throws {
        let monitor = CapturingCPMLifecycleMonitor()
        let manager = makeManager(cpmMessagingHealthMonitor: monitor)
        try await loadRealContext(identifier: "extension1", into: manager.controller)
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1", embeddedType: .embedded)
        ]

        manager.unloadAllExtensions()

        XCTAssertEqual(monitor.lifecycleEvents, [
            .willReload(identifier: "extension1", type: .embedded, trigger: .dataClearing)
        ])
    }

    @MainActor
    func testWhenFireUnloadsAndReloadsExtensions_ThenOnlyEmbeddedExtensionIsReloaded() async throws {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "embedded", embeddedType: .embedded),
            storeInstalledWebExtension(uniqueIdentifier: "store")
        ]
        try await loadRealContext(identifier: "embedded", into: manager.controller, embeddedType: .embedded)
        let storeContext = try await loadRealContext(identifier: "store", into: manager.controller)
        defer { manager.unloadAllExtensions() }
        manager.unloadEmbeddedExtensions()

        await manager.reloadInstalledExtensions()

        XCTAssertEqual(webExtensionLoadingMock.loadedIdentifiers, ["embedded"])
        XCTAssertTrue(manager.context(for: "store") === storeContext)
    }

    @MainActor
    func testWhenFireReloadsWithOnlyStoreExtensionsLoaded_ThenNothingIsLoadedAgain() async throws {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [storeInstalledWebExtension(uniqueIdentifier: "store")]
        let storeContext = try await loadRealContext(identifier: "store", into: manager.controller)
        defer { manager.unloadAllExtensions() }
        manager.unloadEmbeddedExtensions()

        await manager.reloadInstalledExtensions()

        XCTAssertTrue(manager.context(for: "store") === storeContext)
        XCTAssertTrue(webExtensionLoadingMock.loadedIdentifiers.isEmpty)
        XCTAssertFalse(webExtensionLoadingMock.loadWebExtensionsCalled)
        XCTAssertFalse(storageProvidingMock.cleanupOrphanedExtensionsCalled)
    }

    @MainActor
    func testWhenFireReloadsBuiltInExtensionsWhileAStoreExtensionIsNotLoaded_ThenItFallsBackToFullLoad() async throws {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "embedded", embeddedType: .embedded),
            storeInstalledWebExtension(uniqueIdentifier: "store")
        ]
        try await loadRealContext(identifier: "embedded", into: manager.controller, embeddedType: .embedded)
        defer { manager.unloadAllExtensions() }
        manager.unloadEmbeddedExtensions()

        await manager.reloadInstalledExtensions()

        XCTAssertTrue(webExtensionLoadingMock.loadWebExtensionsCalled)
        XCTAssertEqual(webExtensionLoadingMock.loadedIdentifiers, ["embedded", "store"])
    }

    private func storeInstalledWebExtension(uniqueIdentifier: String) -> InstalledWebExtension {
        InstalledWebExtension(uniqueIdentifier: uniqueIdentifier,
                              filename: "extension.zip",
                              name: nil,
                              version: nil,
                              storeIdentity: .init(store: .chromeWebStore, id: String(repeating: "a", count: 32)))
    }

    @MainActor
    func testWhenReloadInstalledExtensionsCalledAfterUnload_ThenUsesLightweightReloadAndSkipsFullLoad() async throws {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: "extension1")]
        try await loadRealContext(identifier: "extension1", into: manager.controller)

        manager.unloadAllExtensions()
        await manager.reloadInstalledExtensions()

        // The cached extension is re-created via the lightweight path, not re-parsed from disk.
        XCTAssertTrue(webExtensionLoadingMock.reloadWebExtensionCalled)
        XCTAssertTrue(webExtensionLoadingMock.loadedIdentifiers.contains("extension1"))
        XCTAssertFalse(webExtensionLoadingMock.loadWebExtensionsCalled)
        // The heavy install-store reconciliation / orphan cleanup is skipped on the lightweight path.
        XCTAssertFalse(storageProvidingMock.cleanupOrphanedExtensionsCalled)
    }

    @MainActor
    func testWhenLightweightReloadFails_ThenFallsBackToFullLoad() async throws {
        let pixelFiring = CapturingReloadErrorPixelFiring()
        let manager = makeManager(pixelFiring: pixelFiring)
        try await loadRealContext(identifier: "extension1", into: manager.controller)
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1")
        ]
        webExtensionLoadingMock.mockLoadResults = [
            .success(WebExtensionLoadResult(identifier: "extension1", filename: "extension.zip", displayName: "Extension 1", version: "1.0"))
        ]

        manager.unloadAllExtensions()
        webExtensionLoadingMock.mockError = NSError(domain: "test", code: 1)

        await manager.reloadInstalledExtensions()

        // The lightweight reload was attempted, failed, and recovery used the full load path.
        XCTAssertTrue(webExtensionLoadingMock.reloadWebExtensionCalled)
        XCTAssertTrue(webExtensionLoadingMock.loadWebExtensionsCalled)
        XCTAssertEqual(pixelFiring.records, [
            .init(type: nil, trigger: .dataClearing, phase: .lightweightLoad, errorDomain: "test", errorCode: "1")
        ])
    }

    @MainActor
    func testWhenLightweightAndFallbackReloadFail_ThenFiresBothReloadErrorPhases() async throws {
        let pixelFiring = CapturingReloadErrorPixelFiring()
        let manager = makeManager(pixelFiring: pixelFiring)
        try await loadRealContext(identifier: "extension1", into: manager.controller)
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1", embeddedType: .embedded)
        ]
        webExtensionLoadingMock.mockLoadResults = [.failure(NSError(domain: "fallback", code: 2))]

        manager.unloadAllExtensions()
        webExtensionLoadingMock.mockError = NSError(domain: "lightweight", code: 1)
        await manager.reloadInstalledExtensions()

        XCTAssertEqual(pixelFiring.records, [
            .init(type: .embedded, trigger: .dataClearing, phase: .lightweightLoad, errorDomain: "lightweight", errorCode: "1"),
            .init(type: .embedded, trigger: .dataClearing, phase: .fallbackLoad, errorDomain: "fallback", errorCode: "2")
        ])
    }

    @MainActor
    func testWhenLightweightReloadFallsBack_ThenLifecycleHasOneReloadPairAndNoLoadedEvent() async throws {
        let manager = makeManager()
        try await loadRealContext(identifier: "extension1", into: manager.controller)
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1", embeddedType: .embedded)
        ]
        webExtensionLoadingMock.mockLoadResults = [
            .success(WebExtensionLoadResult(identifier: "extension1", filename: "extension.zip", displayName: "Extension 1", version: "1.0"))
        ]
        var lifecycleEvents = manager.lifecycleEvents.makeAsyncIterator()

        manager.unloadAllExtensions()
        webExtensionLoadingMock.mockError = NSError(domain: "test", code: 1)
        await manager.reloadInstalledExtensions()
        let firstEvent = await lifecycleEvents.next()
        let secondEvent = await lifecycleEvents.next()

        XCTAssertEqual(
            firstEvent,
            .willReload(identifier: "extension1", type: .embedded, trigger: .dataClearing)
        )
        XCTAssertEqual(
            secondEvent,
            .reloaded(identifier: "extension1", type: .embedded, trigger: .dataClearing)
        )
    }

    // MARK: - Unload Guard Integration Tests

    // The guard's windowing logic is covered in WebExtensionUnloadGuardTests; these prove the
    // manager's unload/reload paths actually consult the guard and record loads with it.

    /// Loads a real DNR-permission context into the manager's controller and records its load date
    /// via `loadInstalledExtensions()`, so the settle window can be exercised.
    @MainActor
    private func makeManagerWithLoadedExtension(identifier: String,
                                                filename: String = "extension.zip",
                                                embeddedType: DuckDuckGoWebExtensionType? = nil,
                                                bundledExtensionURL: @escaping (EmbeddedWebExtensionDescriptor) -> URL? = { _ in
                                                    XCTFail("Unexpected bundled extension lookup")
                                                    return nil
                                                }) async throws -> WebExtensionManager {
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: identifier, filename: filename, version: "0.0.1", embeddedType: embeddedType)
        ]
        webExtensionLoadingMock.mockLoadResults = [
            .success(WebExtensionLoadResult(identifier: identifier, filename: filename, displayName: nil, version: "0.0.1"))
        ]
        let manager = makeManager(bundledExtensionURL: bundledExtensionURL)
        try await loadRealContext(identifier: identifier, into: manager.controller, permissions: ["declarativeNetRequest"])
        await manager.loadInstalledExtensions()
        return manager
    }

    /// Loads the embedded ad blocker, the only bundled extension that requests declarativeNetRequest.
    @MainActor
    private func makeManagerWithLoadedAdBlocker() async throws -> WebExtensionManager {
        try await makeManagerWithLoadedExtension(identifier: "old-adblock",
                                                 filename: "content-blocker-extension-apple.zip",
                                                 embeddedType: .adBlockingExtension)
    }

    /// The window is only useful if it elapses before the unload, so every path asserts both.
    private func assertSleptForRemainderBeforeUnloading(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(recordedSleeps.count, 1, "expected exactly one settle wait", file: file, line: line)
        XCTAssertEqual(recordedSleeps.first ?? 0, 2.0, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(unloadCalledAtSleepTime, [false],
                       "the wait must happen before the unload, not after it", file: file, line: line)
        XCTAssertTrue(webExtensionLoadingMock.unloadExtensionCalled,
                      "the unload should still happen once the window elapses", file: file, line: line)
    }

    @MainActor
    func testWhenDNRExtensionIsReloadedWithinSettleWindow_ThenReloadSleepsForRemainder() async throws {
        let manager = try await makeManagerWithLoadedExtension(identifier: "dnr-extension")

        currentDate = currentDate.addingTimeInterval(1)
        try await manager.reloadExtension(identifier: "dnr-extension")

        assertSleptForRemainderBeforeUnloading()
    }

    @MainActor
    func testWhenDisabledDNRExtensionIsUninstalledWithinSettleWindow_ThenSyncSleepsFirst() async throws {
        let manager = try await makeManagerWithLoadedAdBlocker()

        currentDate = currentDate.addingTimeInterval(1)
        await manager.syncEmbeddedExtensions(enabledTypes: [])

        assertSleptForRemainderBeforeUnloading()
        XCTAssertFalse(installedExtensionStoringMock.installedExtensions.contains { $0.uniqueIdentifier == "old-adblock" },
                       "disabling should have uninstalled the extension after the settle window")
    }

    @MainActor
    func testWhenEmbeddedDNRExtensionIsUpgradedWithinSettleWindow_ThenSyncSleepsBeforeUninstall() async throws {
        let bundledDirectory = try makeTestExtensionDirectory(permissions: ["declarativeNetRequest"], embeddedType: .adBlockingExtension)
        let bundledURL = bundledDirectory.appendingPathExtension("zip")
        createdTestExtensionDirs.append(bundledURL)
        try FileManager.default.zipItem(at: bundledDirectory, to: bundledURL, shouldKeepParent: false)
        let manager = try await makeManagerWithLoadedExtension(identifier: "old-adblock",
                                                              filename: "content-blocker-extension-apple.zip",
                                                              embeddedType: .adBlockingExtension,
                                                              bundledExtensionURL: { descriptor in
                                                                  XCTAssertEqual(descriptor.type, .adBlockingExtension)
                                                                  return bundledURL
                                                              })

        currentDate = currentDate.addingTimeInterval(1)
        await manager.syncEmbeddedExtensions(enabledTypes: [.adBlockingExtension])

        assertSleptForRemainderBeforeUnloading()
        XCTAssertFalse(installedExtensionStoringMock.installedExtensions.contains { $0.uniqueIdentifier == "old-adblock" },
                       "upgrade should have uninstalled the old extension after the settle window")
    }

    // MARK: - Scriptlets held until the initial load

    @MainActor
    func testWhenAdBlockerIsInstalledBeforeInitialLoad_ThenItsScriptletsInstallOnceAfterTheLoad() async throws {
        let bundledDirectory = try makeTestExtensionDirectory(embeddedType: .adBlockingExtension)
        let bundledURL = bundledDirectory.appendingPathExtension("zip")
        createdTestExtensionDirs.append(bundledURL)
        try FileManager.default.zipItem(at: bundledDirectory, to: bundledURL, shouldKeepParent: false)
        let scriptlets = [Scriptlet(path: "script.js", relativeCachedPath: "adblock/2.0/script.js")]
        let provider = MockScriptletProvider()
        provider.scriptletsMap[.adBlockingExtension] = scriptlets
        provider.versionMap[.adBlockingExtension] = "2.0"
        let installer = MockScriptletInstaller()
        let tracker = MockScriptletStore()
        storageProvidingMock.mockResolveResult = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = makeManager(scriptletConfiguration: ScriptletConfiguration(provider: provider,
                                                                                 installationTracker: tracker,
                                                                                 installer: installer,
                                                                                 cacheRootDirectory: tracker.cacheRootDirectory),
                                  bundledExtensionURL: { _ in bundledURL })

        await manager.syncEmbeddedExtensions(enabledTypes: [.adBlockingExtension])
        XCTAssertNotNil(manager.installedEmbeddedExtension(for: .adBlockingExtension), "precondition: installed before the load")
        XCTAssertEqual(installer.installCallCount, 0, "scriptlets must wait for the initial load")

        await manager.loadInstalledExtensions()

        XCTAssertEqual(installer.installCallCount, 1)
        XCTAssertEqual(installer.lastInstalledScriptlets, scriptlets)
        XCTAssertEqual(tracker.installedVersion(for: .adBlockingExtension), "2.0")
    }

#if os(macOS)
    // MARK: - Bitwarden Pixels

    /// Bitwarden is recognized by its Chrome Web Store catalog entry, so its pixels carry the catalog's name and
    /// never its identifier.
    @MainActor
    func testWhenBrowsingWithBitwardenLoaded_ThenItsDailyPixelReportsWhetherItIsTheDefaultPasswordManager() async throws {
        let bitwardenStoreID = String(repeating: "n", count: 32)
        let pixels = EventCapturingPixelFiring()
        var date = Date(timeIntervalSince1970: 0)
        installedExtensionStoringMock.installedExtensions = [
            InstalledWebExtension(uniqueIdentifier: "bitwarden", filename: "bitwarden", name: nil, version: "1",
                                  embeddedType: nil, storeIdentity: WebExtensionStoreIdentity(store: .chromeWebStore, id: bitwardenStoreID))
        ]
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          permissionController: makePermissionController(),
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          pixelFiring: pixels,
                                          keyValueStore: InMemoryThrowingKeyValueStore(),
                                          now: { date })
        let webStore = CatalogNamingWebStore(entries: [bitwardenStoreID: .bitwarden])
        manager.chromeWebStore = webStore
        let context = try await loadRealContext(identifier: "bitwarden", into: manager.controller, permissions: ["privacy"])
        try await manager.permissionController?.prepare(context)
        let loadResult = WebExtensionLoadResult(identifier: "bitwarden", filename: "bitwarden", displayName: nil, version: "1")

        webExtensionLoadingMock.mockLoadResults = [.success(loadResult)]
        await manager.loadInstalledExtensions()
        XCTAssertEqual(pixels.events, [])

        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(pixels.events, ["bitwarden dau, default: false"])

        let store = try XCTUnwrap(manager.privacySettings)
        try store.set(false, for: .passwordSavingEnabled, by: "bitwarden")
        date += 59 * 60
        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(pixels.events, ["bitwarden dau, default: false", "default set: bitwarden"], "Activity within the hour isn't checked again")

        date += 60
        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(pixels.events.filter { !$0.hasPrefix("gaps") },
                       ["bitwarden dau, default: false", "default set: bitwarden", "bitwarden dau, default: true"])
    }

    /// Only a loaded Bitwarden counts: an installed Bitwarden that isn't loaded, or another catalog extension
    /// that is, sends nothing.
    @MainActor
    func testWhenBitwardenIsNotLoaded_ThenBrowsingSendsNoDailyPixelEvenWithAnotherCatalogExtensionLoaded() async throws {
        let bitwardenStoreID = String(repeating: "n", count: 32)
        let onePasswordStoreID = String(repeating: "o", count: 32)
        let pixels = EventCapturingPixelFiring()
        installedExtensionStoringMock.installedExtensions = [
            InstalledWebExtension(uniqueIdentifier: "bitwarden", filename: "bitwarden", name: nil, version: "1",
                                  embeddedType: nil, storeIdentity: WebExtensionStoreIdentity(store: .chromeWebStore, id: bitwardenStoreID)),
            InstalledWebExtension(uniqueIdentifier: "onePassword", filename: "onePassword", name: nil, version: "1",
                                  embeddedType: nil, storeIdentity: WebExtensionStoreIdentity(store: .chromeWebStore, id: onePasswordStoreID))
        ]
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          pixelFiring: pixels,
                                          keyValueStore: InMemoryThrowingKeyValueStore())
        manager.chromeWebStore = CatalogNamingWebStore(entries: [bitwardenStoreID: .bitwarden, onePasswordStoreID: .onePassword])
        _ = try await loadRealContext(identifier: "onePassword", into: manager.controller)

        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(pixels.events, [])

        _ = try await loadRealContext(identifier: "bitwarden", into: manager.controller)
        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(pixels.events, ["bitwarden dau, default: false"])
    }

    /// Each loaded catalog extension reports its version and distinct gaps once the app has run for an
    /// hour, zeros included; stubs, dropped permissions and rejected arguments don't count, and
    /// extensions outside the catalog don't report.
    @MainActor
    func testWhenBrowsingAnHourAfterLaunch_ThenEachLoadedCatalogExtensionReportsItsGapCounts() async throws {
        let bitwardenStoreID = String(repeating: "n", count: 32)
        let lastPassStoreID = String(repeating: "l", count: 32)
        let pixels = EventCapturingPixelFiring()
        var date = Date(timeIntervalSince1970: 0)
        installedExtensionStoringMock.installedExtensions = [
            InstalledWebExtension(uniqueIdentifier: "bitwarden", filename: "bitwarden", name: nil, version: "1",
                                  embeddedType: nil, storeIdentity: WebExtensionStoreIdentity(store: .chromeWebStore, id: bitwardenStoreID)),
            InstalledWebExtension(uniqueIdentifier: "lastPass", filename: "lastPass", name: nil, version: "1",
                                  embeddedType: nil, storeIdentity: WebExtensionStoreIdentity(store: .chromeWebStore, id: lastPassStoreID)),
            InstalledWebExtension(uniqueIdentifier: "sideloaded", filename: "sideloaded", name: nil, version: "1",
                                  embeddedType: nil, storeIdentity: nil)
        ]
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          pixelFiring: pixels,
                                          keyValueStore: InMemoryThrowingKeyValueStore(),
                                          now: { date })
        manager.chromeWebStore = CatalogNamingWebStore(entries: [bitwardenStoreID: .bitwarden, lastPassStoreID: .lastPass])
        for identifier in ["bitwarden", "lastPass", "sideloaded"] {
            _ = try await loadRealContext(identifier: identifier, into: manager.controller)
        }
        manager.recordAPICompatibilityIssue(.init(kind: .missing, api: "chrome.sidePanel"), for: "bitwarden")
        manager.recordAPICompatibilityIssue(.init(kind: .missing, api: "chrome.sidePanel"), for: "bitwarden")
        manager.recordAPICompatibilityIssue(.init(kind: .missing, api: "js:Object.groupBy"), for: "bitwarden")
        manager.recordAPICompatibilityIssue(.init(kind: .stubbed, api: "chrome.offscreen.createDocument"), for: "bitwarden")
        manager.recordAPICompatibilityIssue(.init(kind: .missing, api: "permission:offscreen"), for: "bitwarden")
        manager.recordAPICompatibilityIssue(.init(kind: .invalidArgs, api: "chrome.tabs.query"), for: "bitwarden")
        manager.recordAPICompatibilityIssue(.init(kind: .unsupportedURL, api: "chrome://password-manager/settings"), for: "bitwarden")
        manager.recordAPICompatibilityIssue(.init(kind: .missing, api: "chrome.sidePanel"), for: "sideloaded")

        date += 59 * 60
        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(pixels.events.filter { $0.hasPrefix("gaps") }, [], "Too soon after launch")

        date += 60
        manager.eventsListener.onBrowsingActivity?()
        XCTAssertEqual(Set(pixels.events.filter { $0.hasPrefix("gaps") }),
                       ["gaps bitwarden 1.0.0: 2 apis, 1 urls", "gaps lastPass 1.0.0: 0 apis, 0 urls"])
    }

    @MainActor
    func testWhenNativeAPIsAreUnsupportedThenGapCountsAreDistinctAndExcludeEmbeddedExtensions() async throws {
        let extensionTypes: [DuckDuckGoWebExtensionType?] = [nil, .embedded]
        for embeddedType in extensionTypes {
            let firstStoreID = String(repeating: "a", count: 32)
            let secondStoreID = String(repeating: "b", count: 32)
            installedExtensionStoringMock.installedExtensions = [
                InstalledWebExtension(uniqueIdentifier: "first", filename: "first", name: nil, version: "1",
                                      storeIdentity: WebExtensionStoreIdentity(store: .chromeWebStore, id: firstStoreID)),
                InstalledWebExtension(uniqueIdentifier: "second", filename: "second", name: nil, version: "1",
                                      storeIdentity: WebExtensionStoreIdentity(store: .chromeWebStore, id: secondStoreID))
            ]
            let pixels = EventCapturingPixelFiring()
            var date = Date(timeIntervalSince1970: 0)
            let manager = makeManager(pixelFiring: pixels, now: { date })
            manager.chromeWebStore = CatalogNamingWebStore(entries: [firstStoreID: .onePassword, secondStoreID: .bitwarden])
            let firstContext = try await loadRealContext(identifier: "first", into: manager.controller, embeddedType: embeddedType)
            let secondContext = try await loadRealContext(identifier: "second", into: manager.controller)

            _ = WebExtensionAPICompatibilityLog.unsupportedAPI("tabs.setZoom", in: firstContext)
            _ = WebExtensionAPICompatibilityLog.unsupportedAPI("tabs.setZoom", in: firstContext)
            _ = WebExtensionAPICompatibilityLog.unsupportedAPI("tabs.duplicate", in: firstContext)
            _ = WebExtensionAPICompatibilityLog.unsupportedAPI("tabs.setZoom", in: secondContext)
            date += 60 * 60
            manager.eventsListener.onBrowsingActivity?()

            let firstCount = embeddedType == nil ? 2 : 0
            XCTAssertEqual(Set(pixels.events.filter { $0.hasPrefix("gaps") }),
                           ["gaps onePassword 1.0.0: \(firstCount) apis, 0 urls", "gaps bitwarden 1.0.0: 1 apis, 0 urls"])
        }
    }

    @MainActor
    func testWhenUnsupportedAPIContextIsNotLoadedThenItStillReturnsAnError() async throws {
        let directory = try makeTestExtensionDirectory()
        let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: directory))
        XCTAssertNil(context.webExtensionController)

        let error = WebExtensionAPICompatibilityLog.unsupportedAPI("tabs.setZoom", in: context)

        XCTAssertEqual(error.domain, "WebExtensionUnsupportedAPI")
        XCTAssertEqual(error.code, 1)
        XCTAssertEqual(error.localizedDescription, "Unsupported extension API: tabs.setZoom")
    }

    // MARK: - Native messaging ports

    /// WebKit doesnt close an extensions native ports when it unloads the extension, so the host
    /// process would keep running after the user or the kill switch disabled it.
    @MainActor
    func testWhenAnExtensionIsDisabled_ThenItsNativeMessagingPortsAreClosed() async throws {
        let host = PortClosingNativeMessagingHandler()
        let manager = makeManager(nativeMessagingHandler: host)
        let identifier = "extension1"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]
        try await loadRealContext(identifier: identifier, into: manager.controller)

        try await manager.disableExtension(identifier: identifier)

        XCTAssertEqual(host.closedIdentifiers, [identifier])
    }

    @MainActor
    func testWhenAnExtensionIsUninstalled_ThenItsNativeMessagingPortsAreClosed() throws {
        let host = PortClosingNativeMessagingHandler()
        let manager = makeManager(nativeMessagingHandler: host)
        let identifier = "extension1"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]

        try manager.uninstallExtension(identifier: identifier)

        XCTAssertEqual(host.closedIdentifiers, [identifier])
    }

    /// Turning native messaging off hides the handler from new connections, but ports opened before
    /// still belong to it.
    @MainActor
    func testWhenNativeMessagingIsOffAndAnExtensionIsDisabled_ThenItsNativeMessagingPortsAreStillClosed() async throws {
        let host = PortClosingNativeMessagingHandler()
        let manager = makeManager(nativeMessagingHandler: host, isNativeMessagingEnabled: { false })
        let identifier = "extension1"
        installedExtensionStoringMock.installedExtensions = [makeInstalledWebExtension(uniqueIdentifier: identifier)]
        try await loadRealContext(identifier: identifier, into: manager.controller)

        try await manager.disableExtension(identifier: identifier)

        XCTAssertEqual(host.closedIdentifiers, [identifier])
    }

    /// iCloud Passwords posts its hello in the same JS turn as `connectNative()`. WebKit drops every port
    /// message posted before the connect delegate calls its completion handler, so the hello must reach
    /// the host even though the host takes a while to start.
    @MainActor
    func testWhenAnExtensionPostsInTheSameTurnAsConnectNative_ThenTheHostReceivesTheMessage() async throws {
        let host = SlowStartingNativeMessagingHandler(startupDelay: .milliseconds(300))
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          nativeMessagingHandler: host)
        let directory = try makeTestExtensionDirectory(permissions: ["nativeMessaging"])
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["background"] = ["page": "bg.html"]
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        try #"<!DOCTYPE html><html><head><meta charset="utf-8"></head><body><script src="bg.js"></script></body></html>"#
            .write(to: directory.appendingPathComponent("bg.html"), atomically: true, encoding: .utf8)
        try """
        const port = chrome.runtime.connectNative("com.example.host");
        port.onMessage.addListener(function() {});
        port.postMessage({ cmd: "hello" });
        """.write(to: directory.appendingPathComponent("bg.js"), atomically: true, encoding: .utf8)

        let webExtension = try await WKWebExtension(resourceBaseURL: directory)
        XCTAssertTrue(webExtension.needsChromeCompatibility)
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = "native-messaging-hello"
        for permission in webExtension.requestedPermissions {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        try manager.controller.load(context)
        addTeardownBlock { try? manager.controller.unload(context) }
        context.loadBackgroundContent { _ in }

        await fulfillment(of: [host.receivedFirstMessage], timeout: 5)
        XCTAssertEqual(host.receivedMessages.first as? [String: String], ["cmd": "hello"])
    }

    /// Extensions tell native messaging failures apart by Chrome's message. Proton Pass says its desktop app
    /// is not installed only when the message has "not found", and reads it from `port.error`, then
    /// `runtime.lastError`, in `onDisconnect`. WebKit passes the message only for a port whose opening fails.
    @MainActor
    func testWhenTheHandlerRefusesAPort_ThenTheExtensionSeesTheMessageWhenThePortCloses() async throws {
        let host = RefusingNativeMessagingHandler(message: "Specified native messaging host not found.")
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          nativeMessagingHandler: host)
        let directory = try makeTestExtensionDirectory(permissions: ["nativeMessaging"])
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["background"] = ["page": "bg.html"]
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        try #"<!DOCTYPE html><html><head><meta charset="utf-8"></head><body><script src="bg.js"></script></body></html>"#
            .write(to: directory.appendingPathComponent("bg.html"), atomically: true, encoding: .utf8)
        try """
        const port = chrome.runtime.connectNative("com.example.host");
        let reported = false;
        function report(event) {
            if (reported) { return; }
            reported = true;
            chrome.runtime.sendNativeMessage("com.example.report", {
                event: event,
                portError: port.error ? String(port.error.message) : "",
                lastError: chrome.runtime.lastError ? String(chrome.runtime.lastError.message) : ""
            });
        }
        port.onDisconnect.addListener(function() { report("onDisconnect"); });
        setTimeout(function() { report("timeout"); }, 2000);
        """.write(to: directory.appendingPathComponent("bg.js"), atomically: true, encoding: .utf8)

        let webExtension = try await WKWebExtension(resourceBaseURL: directory)
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = "native-messaging-refused"
        for permission in webExtension.requestedPermissions {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        try manager.controller.load(context)
        addTeardownBlock { try? manager.controller.unload(context) }
        context.loadBackgroundContent { _ in }

        await fulfillment(of: [host.receivedReport], timeout: 5)
        let report = try XCTUnwrap(host.reports.first as? [String: String])
        XCTAssertEqual(report["event"], "onDisconnect")
        XCTAssertTrue(report["portError", default: ""].contains("Specified native messaging host not found."),
                      "port.error: \(report["portError", default: ""])")
        XCTAssertEqual(host.connectCalls, 0)
    }

    /// A reloaded extension gets a new context with the same identifier while the old context's keep-alive
    /// task may still be waiting. The new context's background page must get a keep-alive of its own.
    @MainActor
    func testWhenAReloadedExtensionOpensANativePort_ThenItsNewContextGetsItsOwnKeepAlive() async throws {
        let manager = makeManager()
        let webExtension = try await WKWebExtension(resourceBaseURL: try makeTestExtensionDirectory(permissions: ["nativeMessaging"]))
        let previousContext = WKWebExtensionContext(for: webExtension)
        previousContext.uniqueIdentifier = "native-messaging-reload"
        let reloadedContext = WKWebExtensionContext(for: webExtension)
        reloadedContext.uniqueIdentifier = "native-messaging-reload"

        manager.keepBackgroundLoadedWhileNativePortsAreOpen(for: previousContext)
        let previousTask = try XCTUnwrap(manager.nativePortKeepAliveTasks["native-messaging-reload"]?.task)
        manager.keepBackgroundLoadedWhileNativePortsAreOpen(for: reloadedContext)

        let current = try XCTUnwrap(manager.nativePortKeepAliveTasks["native-messaging-reload"])
        XCTAssertTrue(current.context === reloadedContext)
        XCTAssertTrue(previousTask.isCancelled)

        await previousTask.value
        await current.task.value
        XCTAssertNil(manager.nativePortKeepAliveTasks["native-messaging-reload"])
    }

    /// A native port can open while the keep-alive task releases the page's keep-alive port. The task
    /// must then keep the page loaded, since the new port's connect found the task still registered.
    @MainActor
    func testWhenANativePortOpensWhileTheKeepAliveIsReleased_ThenTheKeepAliveContinues() async throws {
        let host = ScriptedOpenPortsNativeMessagingHandler(answers: [false, true])
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          nativeMessagingHandler: host)
        let directory = try makeTestExtensionDirectory(permissions: ["nativeMessaging"])
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["background"] = ["page": "bg.html"]
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        try #"<!DOCTYPE html><html><head><meta charset="utf-8"></head><body><script src="bg.js"></script></body></html>"#
            .write(to: directory.appendingPathComponent("bg.html"), atomically: true, encoding: .utf8)
        try """
        globalThis.keepAliveCalls = [];
        globalThis.\(WebExtensionAPIStubScript.keepBackgroundAliveFunctionName) = function(keepAlive) {
            keepAliveCalls.push(keepAlive === false ? "release" : "renew");
            return true;
        };
        """.write(to: directory.appendingPathComponent("bg.js"), atomically: true, encoding: .utf8)

        let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: directory))
        context.uniqueIdentifier = "native-messaging-keep-alive-race"
        try manager.controller.load(context)
        addTeardownBlock { try? manager.controller.unload(context) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.loadBackgroundContent { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        let webView = try XCTUnwrap(manager.backgroundWebView(in: context))

        manager.keepBackgroundLoadedWhileNativePortsAreOpen(for: context)

        var calls: [String] = []
        for _ in 0..<50 where calls.count < 2 {
            try await Task.sleep(for: .milliseconds(100))
            let result: Any? = try await webView.evaluateJavaScript("keepAliveCalls")
            calls = result as? [String] ?? []
        }
        XCTAssertEqual(calls, ["release", "renew"])
        XCTAssertNotNil(manager.nativePortKeepAliveTasks["native-messaging-keep-alive-race"])
        manager.nativePortKeepAliveTasks["native-messaging-keep-alive-race"]?.task.cancel()
    }

    /// Without a native messaging handler, as in the App Store build, `connectNative()` must fail at once,
    /// so an extension falls back right away instead of waiting on a port no host ever answers.
    @MainActor
    func testWhenThereIsNoNativeMessagingHandler_ThenConnectNativeDisconnectsWithAnError() async throws {
        // WebKit puts the failure on the port's `error`, not in `runtime.lastError`.
        let reporter = try await loadExtensionWithoutNativeHost(identifier: "native-messaging-no-host-port", script: """
        const port = chrome.runtime.connectNative("com.example.host");
        port.onDisconnect.addListener(function(disconnected) {
            report({ error: disconnected.error ? String(disconnected.error.message) : null });
        });
        """)

        let error = reporter.receivedMessages.first?.params?["error"] as? String
        XCTAssertTrue(error?.contains("runtime.connectNative()") == true, "Unexpected disconnect error: \(String(describing: error))")
    }

    /// Without a native messaging handler, `sendNativeMessage()` must reject, so an extension falls back
    /// right away instead of taking an empty reply for the host's answer.
    @MainActor
    func testWhenThereIsNoNativeMessagingHandler_ThenSendNativeMessageRejects() async throws {
        let reporter = try await loadExtensionWithoutNativeHost(identifier: "native-messaging-no-host-message", script: """
        chrome.runtime.sendNativeMessage("com.example.host", { cmd: "hello" }).then(
            function() { report({ outcome: "resolved", error: null }); },
            function(error) { report({ outcome: "rejected", error: String(error.message) }); });
        """)

        let params = reporter.receivedMessages.first?.params
        XCTAssertEqual(params?["outcome"] as? String, "rejected")
        let error = params?["error"] as? String
        XCTAssertTrue(error?.contains("runtime.sendNativeMessage()") == true, "Unexpected error: \(String(describing: error))")
    }

    /// Loads a third-party extension whose background page runs `script`, into a manager with no native
    /// messaging handler, and waits for the script's first `report(params)`. `report` reaches the returned
    /// handler through a message the manager routes to it, since the extension can't call back otherwise.
    @MainActor
    private func loadExtensionWithoutNativeHost(identifier: String, script: String) async throws -> ExpectingMessageHandler {
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock)
        let directory = try makeTestExtensionDirectory(permissions: ["nativeMessaging"])
        let manifestURL = directory.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        manifest["background"] = ["page": "bg.html"]
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        try #"<!DOCTYPE html><html><head><meta charset="utf-8"></head><body><script src="bg.js"></script></body></html>"#
            .write(to: directory.appendingPathComponent("bg.html"), atomically: true, encoding: .utf8)
        try """
        function report(params) {
            chrome.runtime.sendNativeMessage("com.example.host", { featureName: "test", method: "report", params: params });
        }
        \(script)
        """.write(to: directory.appendingPathComponent("bg.js"), atomically: true, encoding: .utf8)

        let webExtension = try await WKWebExtension(resourceBaseURL: directory)
        XCTAssertTrue(webExtension.needsChromeCompatibility)
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = identifier
        for permission in webExtension.requestedPermissions {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        let reporter = ExpectingMessageHandler(featureName: "test")
        manager.registerMessageHandler(reporter, for: context.uniqueIdentifier)
        try manager.controller.load(context)
        addTeardownBlock { try? manager.controller.unload(context) }
        context.loadBackgroundContent { _ in }

        await fulfillment(of: [reporter.receivedMessage], timeout: 5)
        return reporter
    }

    // MARK: - Autofill Takeover Flag

    /// The app's flag decides whether any extension may take over autofill, read each time, so turning it
    /// off hands autofill back and turning it on again restores what the extension chose.
    @MainActor
    func testWhenAutofillTakeoverIsTurnedOffAndOn_ThenAnExtensionsControlFollows() async throws {
        var isTakeoverEnabled = true
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          permissionController: makePermissionController(),
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          keyValueStore: InMemoryThrowingKeyValueStore(),
                                          isAutofillTakeoverEnabled: { isTakeoverEnabled })
        let context = try await loadRealContext(identifier: "bitwarden", into: manager.controller, permissions: ["privacy"])
        try await manager.permissionController?.prepare(context)
        let store = try XCTUnwrap(manager.privacySettings)
        XCTAssertNoThrow(try store.set(false, for: .passwordSavingEnabled, by: "bitwarden"))

        isTakeoverEnabled = false

        XCTAssertNil(store.identifierTurningOff(.passwordSavingEnabled))
        XCTAssertEqual(store.details(of: .passwordSavingEnabled, for: "bitwarden").levelOfControl, .notControllable)
        XCTAssertThrowsError(try store.set(false, for: .autofillAddressEnabled, by: "bitwarden"))
        XCTAssertThrowsError(try store.clear(.passwordSavingEnabled, for: "bitwarden"))

        isTakeoverEnabled = true

        XCTAssertEqual(store.identifierTurningOff(.passwordSavingEnabled), "bitwarden")
    }

    /// `privacy` is a permission the user grants: until then, or once it's taken back, the extension
    /// can't take over autofill, and taking it back hands autofill back to DuckDuckGo.
    @MainActor
    func testWhenTheUserGrantsAndTakesBackPrivacy_ThenTheExtensionsControlFollows() async throws {
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          permissionController: makePermissionController(),
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          keyValueStore: InMemoryThrowingKeyValueStore())
        let context = try await loadRealContext(identifier: "bitwarden", into: manager.controller, optionalPermissions: ["privacy"])
        let permissionController = try XCTUnwrap(manager.permissionController)
        try await permissionController.prepare(context)
        let store = try XCTUnwrap(manager.privacySettings)
        XCTAssertThrowsError(try store.set(false, for: .passwordSavingEnabled, by: "bitwarden"))

        let granted = await permissionController.request(.init(appPermissions: [.privacy]), for: context)
        XCTAssertTrue(granted)
        XCTAssertNoThrow(try store.set(false, for: .passwordSavingEnabled, by: "bitwarden"))
        XCTAssertEqual(store.identifierTurningOff(.passwordSavingEnabled), "bitwarden")

        XCTAssertTrue(permissionController.revoke(.privacy, from: context))
        XCTAssertNil(store.identifierTurningOff(.passwordSavingEnabled))
        XCTAssertNil(store.controllingIdentifier(for: .passwordSavingEnabled))
    }

    @MainActor
    func testWhenPermissionEnforcementIsTurnedOnAndOff_ThenThePermissionControllerFollows() {
        var isEnforcementEnabled = false
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          permissionController: makePermissionController(),
                                          isPermissionEnforcementEnabled: { isEnforcementEnabled },
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock)
        XCTAssertNil(manager.permissionController)

        isEnforcementEnabled = true
        XCTAssertNotNil(manager.permissionController)

        isEnforcementEnabled = false
        XCTAssertNil(manager.permissionController)
    }

    @MainActor
    func testWhenNativeMessagingIsTurnedOnAndOff_ThenTheNativeMessagingHandlerFollows() {
        var isNativeMessagingEnabled = false
        let host = SlowStartingNativeMessagingHandler(startupDelay: .zero)
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          nativeMessagingHandler: host,
                                          isNativeMessagingEnabled: { isNativeMessagingEnabled })
        XCTAssertNil(manager.nativeMessagingHandler)

        isNativeMessagingEnabled = true
        XCTAssertTrue(manager.nativeMessagingHandler === host)

        isNativeMessagingEnabled = false
        XCTAssertNil(manager.nativeMessagingHandler)
    }

    /// Without the permissions system nothing is granted, so no extension can take over autofill.
    @MainActor
    func testWhenThereIsNoPermissionController_ThenNoExtensionCanTakeOverAutofill() async throws {
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          keyValueStore: InMemoryThrowingKeyValueStore())
        _ = try await loadRealContext(identifier: "bitwarden", into: manager.controller, permissions: ["privacy"])
        let store = try XCTUnwrap(manager.privacySettings)

        XCTAssertThrowsError(try store.set(false, for: .passwordSavingEnabled, by: "bitwarden"))
    }

    @MainActor
    func testWhenAnExtensionDoesNotDeclarePrivacy_ThenItCannotTakeOverAutofill() async throws {
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          keyValueStore: InMemoryThrowingKeyValueStore())
        _ = try await loadRealContext(identifier: "other", into: manager.controller, permissions: ["storage"])
        let store = try XCTUnwrap(manager.privacySettings)

        XCTAssertThrowsError(try store.set(false, for: .passwordSavingEnabled, by: "other"))
        XCTAssertNil(store.controllingIdentifier(for: .passwordSavingEnabled))
    }

    // MARK: - Autofill Takeover While Loaded

    @MainActor
    private func makeAutofillTakeoverManager(isTakeoverEnabled: @escaping @MainActor () -> Bool = { true }) -> WebExtensionManager {
        WebExtensionManager(configuration: configurationMock,
                            windowTabProvider: windowTabProviderMock,
                            storageProvider: storageProvidingMock,
                            installationStore: installedExtensionStoringMock,
                            permissionController: makePermissionController(),
                            loader: webExtensionLoadingMock,
                            lifecycleDelegate: lifecycleDelegateMock,
                            keyValueStore: InMemoryThrowingKeyValueStore(),
                            isAutofillTakeoverEnabled: isTakeoverEnabled)
    }

    private func install(_ identifier: String, from storeID: ChromeWebStoreID) {
        installedExtensionStoringMock.installedExtensions.append(
            InstalledWebExtension(uniqueIdentifier: identifier, filename: identifier, name: nil, version: nil,
                                  storeIdentity: storeIdentity(storeID.rawValue)))
    }

    /// LastPass never turns password saving off, so being loaded is what makes it the password manager,
    /// and unloading it, as disabling or uninstalling does, hands autofill back.
    @MainActor
    func testWhenLastPassIsLoadedAndUnloaded_ThenItTakesOverAutofillAndHandsItBack() async throws {
        let manager = makeAutofillTakeoverManager()
        install("lastpass", from: .lastPass)
        XCTAssertNil(manager.autofillManagingIdentifier)

        let context = try await loadRealContext(identifier: "lastpass", into: manager.controller)
        XCTAssertEqual(manager.autofillManagingIdentifier, "lastpass")

        try manager.controller.unload(context)
        XCTAssertNil(manager.autofillManagingIdentifier)
    }

    /// Proton Pass asks for `privacy` only as an optional permission, so by default it never turns
    /// password saving off. Being loaded makes it the password manager, as with LastPass.
    @MainActor
    func testWhenProtonPassIsLoadedAndUnloaded_ThenItTakesOverAutofillAndHandsItBack() async throws {
        let manager = makeAutofillTakeoverManager()
        install("protonpass", from: .protonPass)
        XCTAssertNil(manager.autofillManagingIdentifier)

        let context = try await loadRealContext(identifier: "protonpass", into: manager.controller)
        XCTAssertEqual(manager.autofillManagingIdentifier, "protonpass")

        try manager.controller.unload(context)
        XCTAssertNil(manager.autofillManagingIdentifier)
    }

    @MainActor
    func testWhenAnUnlistedPasswordManagerIsLoaded_ThenItDoesNotTakeOverAutofill() async throws {
        let manager = makeAutofillTakeoverManager()
        install("bitwarden", from: .bitwarden)

        _ = try await loadRealContext(identifier: "bitwarden", into: manager.controller, permissions: ["privacy"])

        XCTAssertNil(manager.autofillManagingIdentifier)
    }

    /// Turning password saving off is the user's explicit choice of password manager, so it wins.
    @MainActor
    func testWhenAnExtensionTurnsPasswordSavingOffWhileLastPassIsLoaded_ThenThatExtensionManagesAutofill() async throws {
        let manager = makeAutofillTakeoverManager()
        install("lastpass", from: .lastPass)
        install("bitwarden", from: .bitwarden)
        _ = try await loadRealContext(identifier: "lastpass", into: manager.controller)
        let bitwarden = try await loadRealContext(identifier: "bitwarden", into: manager.controller, permissions: ["privacy"])
        try await manager.permissionController?.prepare(bitwarden)
        XCTAssertEqual(manager.autofillManagingIdentifier, "lastpass")

        try XCTUnwrap(manager.privacySettings).set(false, for: .passwordSavingEnabled, by: "bitwarden")

        XCTAssertEqual(manager.autofillManagingIdentifier, "bitwarden")
    }

    @MainActor
    func testWhenAutofillTakeoverIsTurnedOff_ThenALoadedLastPassDoesNotTakeOverAutofill() async throws {
        var isTakeoverEnabled = false
        let manager = makeAutofillTakeoverManager(isTakeoverEnabled: { isTakeoverEnabled })
        install("lastpass", from: .lastPass)
        _ = try await loadRealContext(identifier: "lastpass", into: manager.controller)
        XCTAssertNil(manager.autofillManagingIdentifier)

        isTakeoverEnabled = true

        XCTAssertEqual(manager.autofillManagingIdentifier, "lastpass")
    }

    private enum UpgradeFeatureFlag: String, FeatureFlagDescribing {
        case cpmUpgradeBeforeLoad
        var defaultValue: FeatureFlagDefaultValue { .enabled }
        var source: FeatureFlagSource { .remoteReleasable(WebExtensionsSubfeature.cpmUpgradeBeforeLoad) }
        var supportsLocalOverriding: Bool { true }
        var cohortType: (any FeatureFlagCohortDescribing.Type)? { nil }
    }

    @MainActor
    func testCPMPreparationLeavesOtherInstallationsUntouchedAndDoesNotStartScriptlets() async throws {
        let descriptor = try XCTUnwrap(EmbeddedWebExtensionRegistry.descriptor(for: .embedded))
        let bundledURL = try XCTUnwrap(descriptor.bundledURL)
        let metadata = try await WebExtensionMetadata.fromZip(at: bundledURL)
        let provider = MockScriptletProvider()
        for enabled in [true, false] {
            installedExtensionStoringMock.installedExtensions = EmbeddedWebExtensionRegistry.all.map {
                makeInstalledWebExtension(uniqueIdentifier: $0.type.rawValue, version: metadata.version, embeddedType: $0.type)
            }
            let manager = WebExtensionManager(configuration: configurationMock,
                                              controllerConfiguration: .nonPersistent(),
                                              windowTabProvider: windowTabProviderMock,
                                              storageProvider: storageProvidingMock,
                                              installationStore: installedExtensionStoringMock,
                                              isCPMUpgradeBeforeLoadEnabled: true,
                                              scriptletConfiguration: ScriptletConfiguration(
                                                provider: provider, installationTracker: MockScriptletStore(),
                                                cacheRootDirectory: FileManager.default.temporaryDirectory),
                                              bundledExtensionURL: {
                                                  XCTAssertEqual($0.type, .embedded, "Other bundles must not be synced before load")
                                                  return bundledURL
                                              })

            await manager.syncCPMExtensionBeforeLoad(isEnabled: enabled)

            XCTAssertEqual(Set(manager.webExtensionIdentifiers), Set(EmbeddedWebExtensionRegistry.all.compactMap {
                !enabled && $0.type == .embedded ? nil : $0.type.rawValue
            }))
            XCTAssertTrue(provider.startedTypes.isEmpty)
            XCTAssertTrue(manager.loadedExtensions.isEmpty)
        }
    }

    @MainActor
    func testLaunchLoadsAllContextsBeforeWaitingForAdBlockScriptletDownload() async throws {
        // The retired search-token extension no longer ships a bundle.
        let shippedDescriptors = EmbeddedWebExtensionRegistry.all.filter { $0.type != .searchToken }
        for upgradeCPM in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CPMLaunchScriptlets-\(UUID().uuidString)")
            createdTestExtensionDirs.append(directory)
            let storage = WebExtensionStorageProvider(extensionsDirectory: directory)
            installedExtensionStoringMock.installedExtensions = []
            var identifiers: [DuckDuckGoWebExtensionType: String] = [:]
            for descriptor in shippedDescriptors {
                let bundledURL = try XCTUnwrap(descriptor.bundledURL)
                let metadata = try await WebExtensionMetadata.fromZip(at: bundledURL)
                let identifier = UUID().uuidString
                if metadata.requiresExtraction {
                    _ = try storage.extractExtension(from: bundledURL, identifier: identifier)
                } else {
                    _ = try storage.copyExtension(from: bundledURL, identifier: identifier)
                }
                identifiers[descriptor.type] = identifier
                installedExtensionStoringMock.add(makeInstalledWebExtension(
                    uniqueIdentifier: identifier,
                    version: upgradeCPM && descriptor.type == .embedded ? "2000.1.1" : metadata.version,
                    embeddedType: descriptor.type))
            }
            let config = MockScriptletConfigProvider()
            config.manifests[.adBlockingExtension] = ScriptletManifest(version: "2", scriptlets: [
                ScriptletDescriptor(name: "script.js", url: URL(string: "https://example.com/script.js")!, signature: "signature")
            ])
            let downloadStarted = expectation(description: "Ad-block scriptlet download is waiting for the network")
            let fetcher = LaunchBlockingScriptletFetcher(started: downloadStarted)
            let scriptletStore = MockScriptletStore()
            let provider = ScriptletManager(configProvider: config, fetcher: fetcher,
                                           validator: MockScriptletValidator(), store: scriptletStore)
            let manager = WebExtensionManager(configuration: configurationMock,
                                              controllerConfiguration: .nonPersistent(),
                                              windowTabProvider: windowTabProviderMock,
                                              storageProvider: storage,
                                              installationStore: installedExtensionStoringMock,
                                              isCPMUpgradeBeforeLoadEnabled: true,
                                              scriptletConfiguration: ScriptletConfiguration(
                                                provider: provider, installationTracker: scriptletStore,
                                                cacheRootDirectory: directory.appendingPathComponent("cache")))
            let coordinator = WebExtensionLifecycleCoordinator(manager: manager,
                                                               initialLoadGateEnabledProvider: { false },
                                                               enabledTypesProvider: { Set(shippedDescriptors.map(\.type)) })
            let launch = coordinator.loadAndSync()
            await fulfillment(of: [downloadStarted], timeout: 5)

            // A stalled scriptlet request must not hold back CPM or any other installed context.
            XCTAssertEqual(manager.loadedEmbeddedExtensionTypes, Set(shippedDescriptors.map(\.type)))
            for (type, identifier) in identifiers where type != .embedded {
                XCTAssertNotNil(manager.context(for: identifier), "\(type) must load before its scriptlets are fetched")
            }
            let currentCPM = manager.installedEmbeddedExtension(for: .embedded)
            XCTAssertNotNil(currentCPM)
            XCTAssertEqual(currentCPM?.uniqueIdentifier == identifiers[.embedded], !upgradeCPM)

            await fetcher.resume()
            await launch.value
            manager.unloadAllExtensions()
        }
    }

    @MainActor
    func testWhenBlankFrameOptimizationChangesBetweenLaunches_ThenInstalledCPMPackageFollowsIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CPMBlankFrames-\(UUID().uuidString)")
        createdTestExtensionDirs.append(directory)
        let storage = WebExtensionStorageProvider(extensionsDirectory: directory)
        let descriptor = try XCTUnwrap(EmbeddedWebExtensionRegistry.descriptor(for: .embedded))
        let optimizedFilename = try XCTUnwrap(descriptor.blankFrameOptimizedResourceFilename)

        for (enabled, expectedFilename) in [(false, descriptor.resourceFilename),
                                            (true, optimizedFilename),
                                            (true, optimizedFilename),
                                            (false, descriptor.resourceFilename)] {
            let manager = WebExtensionManager(configuration: configurationMock,
                                              controllerConfiguration: .nonPersistent(),
                                              windowTabProvider: windowTabProviderMock,
                                              storageProvider: storage,
                                              installationStore: installedExtensionStoringMock,
                                              isBlankFrameOptimizationEnabled: enabled,
                                              handlerProvider: LaunchUpgradeHandlerProvider())
            defer { manager.unloadAllExtensions() }

            await manager.syncEmbeddedExtensions(enabledTypes: [.embedded])

            let installed = try XCTUnwrap(manager.installedEmbeddedExtension(for: .embedded))
            XCTAssertEqual(installed.filename, expectedFilename, "flag \(enabled)")
            XCTAssertEqual(installedExtensionStoringMock.installedExtensions.filter { $0.embeddedType == .embedded }.count, 1)
        }
    }

    @MainActor
    func testLaunchUpgradeKillSwitchAppliesAtManagerCreation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CPMLaunchUpgrade-\(UUID().uuidString)")
        createdTestExtensionDirs.append(directory)
        let storage = WebExtensionStorageProvider(extensionsDirectory: directory)
        let flag = UpgradeFeatureFlag.cpmUpgradeBeforeLoad
        let featureFlagger = MockFeatureFlagger()
        for enabled in [true, false, true] {
            featureFlagger.featuresStub[flag.rawValue] = enabled
            let previous = installedExtensionStoringMock.installedExtensions.first
            let handlers = LaunchUpgradeHandlerProvider()
            let manager = WebExtensionManager(configuration: configurationMock,
                                              controllerConfiguration: .nonPersistent(),
                                              windowTabProvider: windowTabProviderMock,
                                              storageProvider: storage,
                                              installationStore: installedExtensionStoringMock,
                                              isCPMStableBaseURLEnabled: { true },
                                              isCPMUpgradeBeforeLoadEnabled: featureFlagger.isFeatureOn(for: flag),
                                              handlerProvider: handlers)
            defer { manager.unloadAllExtensions() }
            let coordinator = WebExtensionLifecycleCoordinator(manager: manager,
                                                               initialLoadGateEnabledProvider: { false },
                                                               enabledTypesProvider: { [.embedded] })
            featureFlagger.featuresStub[flag.rawValue] = !enabled
            featureFlagger.triggerUpdate()
            await coordinator.loadAndSync().value

            XCTAssertEqual(manager.isCPMUpgradeBeforeLoadEnabled, enabled)
            let context = try XCTUnwrap(manager.contexts.first)
            XCTAssertEqual(manager.contexts.count, 1)
            if let previous {
                let origin = try XCTUnwrap(previous.cpmOriginIdentifier ?? UUID(uuidString: previous.uniqueIdentifier))
                let previousOrigin = URL(string: "webkit-extension://\(origin.uuidString.lowercased())/")
                XCTAssertEqual(handlers.loadedIdentifiers.count, enabled ? 1 : 2)
                XCTAssertEqual(handlers.loadedIdentifiers.contains(previous.uniqueIdentifier), !enabled)
                if enabled {
                    XCTAssertEqual(context.baseURL, previousOrigin)
                } else {
                    XCTAssertNotEqual(context.baseURL, previousOrigin)
                }
            }
            let installed = try XCTUnwrap(manager.installedEmbeddedExtension(for: .embedded))
            installedExtensionStoringMock.update(InstalledWebExtension(uniqueIdentifier: installed.uniqueIdentifier,
                                                                      filename: installed.filename,
                                                                      name: installed.name, version: "2000.1.1",
                                                                      embeddedType: .embedded,
                                                                      cpmOriginIdentifier: installed.cpmOriginIdentifier))
        }
    }

    @MainActor
    func testLaunchReinstallsCorruptCurrentBundledExtension() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CPMLaunchRepair-\(UUID().uuidString)")
        createdTestExtensionDirs.append(directory)
        let storage = WebExtensionStorageProvider(extensionsDirectory: directory)
        let bundledURL = try XCTUnwrap(EmbeddedWebExtensionRegistry.descriptor(for: .embedded)?.bundledURL)
        let metadata = try await WebExtensionMetadata.fromZip(at: bundledURL)
        let identifier = UUID().uuidString
        let installedURL = try storage.copyExtension(from: bundledURL, identifier: identifier)
        try Data("invalid zip".utf8).write(to: installedURL)
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: identifier, version: metadata.version, embeddedType: .embedded)
        ]
        let manager = WebExtensionManager(configuration: configurationMock,
                                          controllerConfiguration: .nonPersistent(),
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storage,
                                          installationStore: installedExtensionStoringMock,
                                          isCPMUpgradeBeforeLoadEnabled: true)
        defer { manager.unloadAllExtensions() }
        let coordinator = WebExtensionLifecycleCoordinator(manager: manager,
                                                           initialLoadGateEnabledProvider: { false },
                                                           enabledTypesProvider: { [.embedded] })

        await coordinator.loadAndSync().value

        XCTAssertTrue(manager.isAutoconsentExtensionLoaded)
        XCTAssertEqual(manager.contexts.count, 1)
        XCTAssertNotEqual(manager.installedEmbeddedExtension(for: .embedded)?.uniqueIdentifier, identifier)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(identifier).path))
    }

    // MARK: - Zip to Folder Upgrade Tests

    /// Existing Dark Reader installs are stored as a zip, which WebKit unzips on the main thread on
    /// every load. Upgrading to a bundled version that requires extraction must leave a folder install.
    @MainActor
    func testWhenZipInstalledExtensionIsUpgradedToVersionRequiringExtraction_ThenFolderInstallReplacesZip() async throws {
        let extensionsDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("ZipUpgradeTest-\(UUID().uuidString)")
        createdTestExtensionDirs.append(extensionsDirectory)
        let storageProvider = WebExtensionStorageProvider(extensionsDirectory: extensionsDirectory)

        let bundledURL = try XCTUnwrap(EmbeddedWebExtensionRegistry.descriptor(for: .darkReader)?.bundledURL)
        let bundledMetadata = try await WebExtensionMetadata.fromZip(at: bundledURL)
        XCTAssertTrue(bundledMetadata.requiresExtraction, "precondition: the bundled Dark Reader requires extraction")

        let oldIdentifier = "old-darkreader"
        _ = try storageProvider.copyExtension(from: bundledURL, identifier: oldIdentifier)
        XCTAssertEqual(storageProvider.resolveInstalledExtension(identifier: oldIdentifier)?.pathExtension, "zip",
                       "precondition: the old install resolves to its zip")
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: oldIdentifier, filename: "darkreader.zip", version: "4.9.128.1", embeddedType: .darkReader)
        ]

        let manager = makeManager(storageProvider: storageProvider, bundledExtensionURL: { descriptor in
            XCTAssertEqual(descriptor.type, .darkReader)
            return bundledURL
        })
        await manager.syncEmbeddedExtensions(enabledTypes: [.darkReader])

        let installed = try XCTUnwrap(manager.installedEmbeddedExtension(for: .darkReader))
        XCTAssertNotEqual(installed.uniqueIdentifier, oldIdentifier)
        XCTAssertFalse(FileManager.default.fileExists(atPath: extensionsDirectory.appendingPathComponent(oldIdentifier).path),
                       "the old zip install should have been removed")

        let resolvedURL = try XCTUnwrap(storageProvider.resolveInstalledExtension(identifier: installed.uniqueIdentifier))
        XCTAssertEqual(resolvedURL.lastPathComponent, installed.uniqueIdentifier,
                       "the new install should resolve to its extracted folder, not a zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: resolvedURL.appendingPathComponent("manifest.json").path))
    }
#endif

    // MARK: - Computed Properties Tests

    @MainActor
    func testThatWebExtensionIdentifiers_ReturnsIdentifiersFromStore() {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "extension1.zip"),
            makeInstalledWebExtension(uniqueIdentifier: "extension2.zip")
        ]

        let resultIdentifiers = manager.webExtensionIdentifiers

        XCTAssertEqual(resultIdentifiers, ["extension1.zip", "extension2.zip"])
    }

    // MARK: - Extension Version Lookup Tests

    @MainActor
    func testWhenExtensionVersionRequested_ThenReturnsVersionFromStore() {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "ext-1", version: "1.2.3")
        ]

        let version = manager.extensionVersion(for: "ext-1")

        XCTAssertEqual(version, "1.2.3")
    }

    @MainActor
    func testWhenExtensionVersionRequestedForUnknownIdentifier_ThenReturnsNil() {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "ext-1", version: "1.0.0")
        ]

        let version = manager.extensionVersion(for: "unknown-ext")

        XCTAssertNil(version)
    }

    @MainActor
    func testWhenExtensionHasNoVersion_ThenReturnsNil() {
        let manager = makeManager()
        installedExtensionStoringMock.installedExtensions = [
            makeInstalledWebExtension(uniqueIdentifier: "ext-1", version: nil)
        ]

        let version = manager.extensionVersion(for: "ext-1")

        XCTAssertNil(version)
    }

    // MARK: - Extension Origin Tests

    @MainActor
    func testWhenChromeWebStoreExtensionIsInstalledAndReloaded_ThenOriginUsesStableInstallationIdentifier() async throws {
        let extensionURL = try createTestWebExtension()
        storageProvidingMock.resolvedExtensionURL = extensionURL
        storageProvidingMock.mockCopyResult = extensionURL
        let identity = WebExtensionStoreIdentity(store: .chromeWebStore, id: String(repeating: "b", count: 32))
        let manager = makeManagerWithRealLoader()

        try await manager.installExtension(from: extensionURL, storeIdentity: identity)

        let installed = try XCTUnwrap(installedExtensionStoringMock.installedExtensions.first)
        let context = try XCTUnwrap(manager.context(for: installed.uniqueIdentifier))
        let expectedURL = URL(string: "webkit-extension://\(installed.uniqueIdentifier.lowercased())/")
        XCTAssertEqual(context.baseURL, expectedURL)
        XCTAssertEqual(context.uniqueIdentifier, installed.uniqueIdentifier)
        XCTAssertNotEqual(context.uniqueIdentifier, identity.id)

        manager.unloadAllExtensions()
        await manager.reloadInstalledExtensions()

        let restoredContext = try XCTUnwrap(manager.context(for: installed.uniqueIdentifier))
        XCTAssertEqual(restoredContext.baseURL, expectedURL)
        XCTAssertEqual(restoredContext.uniqueIdentifier, installed.uniqueIdentifier)
        manager.unloadAllExtensions()

        let relaunchedManager = makeManagerWithRealLoader()
        await relaunchedManager.loadInstalledExtensions()

        let relaunchedContext = try XCTUnwrap(relaunchedManager.context(for: installed.uniqueIdentifier))
        XCTAssertEqual(relaunchedContext.baseURL, expectedURL)
        XCTAssertEqual(relaunchedContext.uniqueIdentifier, installed.uniqueIdentifier)
        XCTAssertEqual(installedExtensionStoringMock.installedExtensions.first?.storeIdentity, identity)
        relaunchedManager.unloadAllExtensions()
    }

    @MainActor
    func testWhenChromeWebStoreExtensionManagerIsRecreated_ThenStorageIsPreserved() async throws {
        let extensionURL = try createTestWebExtension()
        let manifest: [String: Any] = [
            "manifest_version": 3,
            "name": "State Persistence Test",
            "version": "1.0.0",
            "permissions": ["storage"],
            "background": ["scripts": ["background.js"], "persistent": true]
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: extensionURL.appendingPathComponent("manifest.json"))
        try "void 0;".write(to: extensionURL.appendingPathComponent("background.js"), atomically: true, encoding: .utf8)
        storageProvidingMock.resolvedExtensionURL = extensionURL
        storageProvidingMock.mockCopyResult = extensionURL
        let identity = WebExtensionStoreIdentity(store: .chromeWebStore, id: String(repeating: "b", count: 32))
        var manager = makeManagerWithRealLoader()
        try await manager.installExtension(from: extensionURL, storeIdentity: identity)
        let installed = try XCTUnwrap(installedExtensionStoringMock.installedExtensions.first)

        for shouldWrite in [true, false] {
            let context = try XCTUnwrap(manager.context(for: installed.uniqueIdentifier))
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                context.loadBackgroundContent { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            let webView = try XCTUnwrap(manager.backgroundWebView(in: context))
            let result: Any? = try await webView.callAsyncJavaScript("""
                if (shouldWrite) {
                    await chrome.storage.local.set({ statePersistenceTest: "saved" });
                    localStorage.setItem("statePersistenceTest", "saved");
                }
                const stored = await chrome.storage.local.get("statePersistenceTest");
                return { extensionState: stored.statePersistenceTest, pageState: localStorage.getItem("statePersistenceTest") };
                """, arguments: ["shouldWrite": shouldWrite], in: nil, contentWorld: .page)
            let state = try XCTUnwrap(result as? [String: Any])
            XCTAssertEqual(state["extensionState"] as? String, "saved")
            XCTAssertEqual(state["pageState"] as? String, "saved")
            manager.unloadAllExtensions()
            if shouldWrite {
                manager = makeManagerWithRealLoader()
                await manager.loadInstalledExtensions()
            }
        }
    }

    @MainActor
    func testWhenChromeWebStoreReplacementFails_ThenExistingExtensionIsRestored() async throws {
        let extensionURL = try createTestWebExtension()
        storageProvidingMock.resolvedExtensionURL = extensionURL
        storageProvidingMock.mockCopyResult = extensionURL
        let identity = WebExtensionStoreIdentity(store: .chromeWebStore, id: String(repeating: "b", count: 32))
        let manager = makeManagerWithRealLoader()
        try await manager.installExtension(from: extensionURL, storeIdentity: identity)
        let installed = try XCTUnwrap(installedExtensionStoringMock.installedExtensions.first)
        let originalContext = try XCTUnwrap(manager.context(for: installed.uniqueIdentifier))
        storageProvidingMock.shouldReturnNilForResolve = true

        do {
            try await manager.installExtension(from: extensionURL, storeIdentity: identity, replacing: installed.uniqueIdentifier)
            XCTFail("Expected replacement loading to fail")
        } catch WebExtensionError.failedToLoadWebExtension {
            // Expected: the new installation cannot be resolved.
        }

        let restoredContext = try XCTUnwrap(manager.context(for: installed.uniqueIdentifier))
        XCTAssertTrue(restoredContext === originalContext)
        XCTAssertEqual(restoredContext.baseURL, URL(string: "webkit-extension://\(installed.uniqueIdentifier.lowercased())/"))
        XCTAssertEqual(manager.contexts.count, 1)
        XCTAssertEqual(installedExtensionStoringMock.installedExtensions.map(\.uniqueIdentifier), [installed.uniqueIdentifier])
        XCTAssertTrue(manager.installingStoreIdentities.isEmpty)
        manager.unloadAllExtensions()
    }

    // MARK: - Configuration Tests

    @MainActor
    func testWhenManagerCreatedWithoutLoader_ThenLoaderReceivesIsInspectableFromConfiguration() async throws {
        configurationMock.isInspectable = true

        let extensionURL = try createTestWebExtension()
        storageProvidingMock.resolvedExtensionURL = extensionURL
        storageProvidingMock.mockCopyResult = extensionURL

        let manager = makeManagerWithRealLoader()

        try await manager.installExtension(from: extensionURL)

        let context = manager.contexts.first
        XCTAssertNotNil(context)
        XCTAssertTrue(context?.isInspectable == true)
    }

    @MainActor
    func testWhenManagerCreatedWithIsInspectableFalse_ThenContextIsNotInspectable() async throws {
        configurationMock.isInspectable = false

        let extensionURL = try createTestWebExtension()
        storageProvidingMock.resolvedExtensionURL = extensionURL
        storageProvidingMock.mockCopyResult = extensionURL

        let manager = makeManagerWithRealLoader()

        try await manager.installExtension(from: extensionURL)

        let context = manager.contexts.first
        XCTAssertNotNil(context)
        XCTAssertFalse(context?.isInspectable == true)
    }

    @MainActor
    func testWhenManagerIsCreated_ThenThirdPartyScriptsAreNotAddedForEveryExtension() throws {
        let manager = makeManager()

        let userScripts = manager.controller.configuration.webViewConfiguration.userContentController.userScripts

        XCTAssertFalse(userScripts.contains { WebExtensionLoader.thirdPartyScriptSources.contains($0.source) })
    }

#if os(macOS)
    @MainActor
    func testGestureScriptIsInstalledInTheIsolatedWorldBeforeExtensionsLoad() {
        let manager = makeManager()
        let scripts = manager.controller.configuration.webViewConfiguration.userContentController.userScripts
        let gestureScript = scripts.first { $0.source == WebExtensionPermissionUserGestureScript.source }

        XCTAssertEqual(gestureScript?.injectionTime, .atDocumentStart)
        XCTAssertEqual(gestureScript?.isForMainFrameOnly, false)
    }
#endif

    // MARK: - Additional Helpers

    @MainActor
    private func makeManagerWithRealLoader() -> WebExtensionManager {
        WebExtensionManager(
            configuration: configurationMock,
            windowTabProvider: windowTabProviderMock,
            storageProvider: storageProvidingMock,
            installationStore: installedExtensionStoringMock,
            loader: nil,
            lifecycleDelegate: lifecycleDelegateMock
        )
    }

    private let managementStoreID = "nngceckbapebfimnlniiiahkandclblb"

    private func storeIdentity(_ extensionID: String) -> WebExtensionStoreIdentity {
        WebExtensionStoreIdentity(store: .chromeWebStore, id: extensionID)
    }

    private func storeRecord(_ identifier: String, _ extensionID: String) -> InstalledWebExtension {
        InstalledWebExtension(uniqueIdentifier: identifier, filename: identifier, name: nil, version: "1",
                              storeIdentity: storeIdentity(extensionID))
    }

    @MainActor
    private func makeManagementPixelManager(pixels: EventCapturingPixelFiring,
                                            now: @escaping () -> Date = Date.init,
                                            isCatalogAvailable: Bool = true) -> WebExtensionManager {
        let manager = WebExtensionManager(configuration: configurationMock,
                                          windowTabProvider: windowTabProviderMock,
                                          storageProvider: storageProvidingMock,
                                          installationStore: installedExtensionStoringMock,
                                          loader: webExtensionLoadingMock,
                                          lifecycleDelegate: lifecycleDelegateMock,
                                          pixelFiring: pixels,
                                          retentionStore: WebExtensionRetentionStore(storage: InMemoryKeyValueStore().throwingKeyedStoring()),
                                          now: now)
        manager.chromeWebStore = CatalogNamingWebStore(entries: [managementStoreID: .bitwarden],
                                                       catalogExtensionIDs: isCatalogAvailable ? [managementStoreID] : [])
        return manager
    }

    private func createTestWebExtension() throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        let extensionDir = tempDir.appendingPathComponent("TestExtension-\(UUID().uuidString)")

        let manifest = """
        {
            "manifest_version": 3,
            "name": "Test Extension",
            "version": "1.0.0",
            "description": "Minimal test extension for unit tests"
        }
        """

        try FileManager.default.createDirectory(at: extensionDir, withIntermediateDirectories: true)
        try manifest.write(to: extensionDir.appendingPathComponent("manifest.json"),
                          atomically: true, encoding: .utf8)

        addTeardownBlock {
            try? FileManager.default.removeItem(at: extensionDir)
        }

        return extensionDir
    }

}

@available(macOS 15.4, iOS 18.4, *)
private final class LaunchUpgradeHandlerProvider: WebExtensionHandlerProviding {
    private(set) var loadedIdentifiers: [String] = []

    func makeHandlers(for context: WKWebExtensionContext) -> [WebExtensionMessageHandler] {
        loadedIdentifiers.append(context.uniqueIdentifier)
        return []
    }
}

private actor LaunchBlockingScriptletFetcher: ScriptletFetching {
    private let started: XCTestExpectation
    private var continuation: CheckedContinuation<Void, Never>?
    private var isReleased = false

    init(started: XCTestExpectation) {
        self.started = started
    }

    func fetch(_ descriptors: [ScriptletDescriptor]) async throws -> [FetchedScriptlet] {
        if !isReleased {
            await withCheckedContinuation {
                continuation = $0
                started.fulfill()
            }
        }
        throw URLError(.notConnectedToInternet)
    }

    func resume() {
        isReleased = true
        continuation?.resume()
        continuation = nil
    }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class CapturingCPMTabClosedMonitor: CPMMessagingHealthMonitoring {
    private(set) var closedTabs: [String] = []

    func handle(_ event: CPMMessagingHealthEvent) {
        guard case .tabClosed(let tabIdentifier) = event else { return }
        closedTabs.append(tabIdentifier)
    }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class MonitoredStubTab: NSObject, WKWebExtensionTab, CPMMonitoredTab {
    let cpmTabIdentifier: String

    init(identifier: String) {
        cpmTabIdentifier = identifier
    }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class CapturingCPMLifecycleMonitor: CPMMessagingHealthMonitoring {
    private(set) var lifecycleEvents: [WebExtensionLifecycleEvent] = []

    func handle(_ event: CPMMessagingHealthEvent) {
        guard case .extensionLifecycle(let lifecycleEvent) = event else { return }
        lifecycleEvents.append(lifecycleEvent)
    }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class CapturingCPMRemovalMonitor: CPMMessagingHealthMonitoring {
    private(set) var removalCount = 0

    func handle(_ event: CPMMessagingHealthEvent) {
        guard case .embeddedExtensionRemoved = event else { return }
        removalCount += 1
    }
}

/// Records the commands the manager performs instead of sending them to the extension.
@available(macOS 15.4, iOS 18.4, *)
private final class CommandRecordingContext: WKWebExtensionContext {
    var performedCommands: [String] = []

    override func performCommand(_ command: WKWebExtension.Command) {
        performedCommands.append(command.id)
    }
}

@available(macOS 15.4, iOS 18.4, *)
private final class DeferredCPMBackgroundContext: WKWebExtensionContext {
    var completions: [(Swift.Error?) -> Void] = []
    var recordedErrors: [Swift.Error] = []
    var onBackgroundLoad: (() -> Void)?
    /// Stands in for WebKit's private `_backgroundWebView`, which the manager reads to see whether a failed view is retained.
    @objc(_backgroundWebView) var retainedBackgroundWebView: WKWebView?

    override var errors: [Swift.Error] { recordedErrors }

    override func loadBackgroundContent(completionHandler: @escaping (Swift.Error?) -> Void) {
        completions.append(completionHandler)
        onBackgroundLoad?()
    }

    func finishBackgroundLoads() {
        recordedErrors = []
        let pending = completions
        completions.removeAll()
        onBackgroundLoad = nil
        for completion in pending { completion(nil) }
    }
}

@available(macOS 15.4, iOS 18.4, *)
private final class CapturingReloadErrorPixelFiring: WebExtensionPixelFiring {
    struct Record: Equatable {
        let type: DuckDuckGoWebExtensionType?
        let trigger: WebExtensionReloadTrigger
        let phase: WebExtensionReloadFailurePhase
        let errorDomain: String
        let errorCode: String
    }

    private(set) var records: [Record] = []

    func fire(_ event: WebExtensionPixelEvent) {
        guard case .reloadError(let type, let trigger, let phase, let error) = event else { return }
        let metadata = WebExtensionReloadErrorPixelMetadata(
            type: type,
            trigger: trigger,
            phase: phase,
            error: error
        )
        records.append(Record(
            type: type,
            trigger: trigger,
            phase: phase,
            errorDomain: metadata.parameters["d"] ?? "missing",
            errorCode: metadata.parameters["e"] ?? "missing"
        ))
    }
}

@available(macOS 15.4, iOS 18.4, *)
private final class EventCapturingPixelFiring: WebExtensionPixelFiring {
    private(set) var events: [String] = []
    private(set) var installedCountCount = 0
    private(set) var cpmInstallErrors: [NSError] = []

    func fire(_ event: WebExtensionPixelEvent) {
        if case .installedCount = event {
            installedCountCount += 1
        }
        switch event {
        case .embeddedInstallError(let type, let error) where type == .embedded:
            cpmInstallErrors.append(error as NSError)
        case .bitwardenDailyActive(let isDefault):
            events.append("bitwarden dau, default: \(isDefault)")
        case .defaultPasswordManagerSet(let pixelExtension):
            events.append("default set: \(pixelExtension.parameterValue)")
        case .apiCompatibilityGaps(let catalogEntry, let version, let missingAPICount, let unsupportedURLCount):
            events.append("gaps \(catalogEntry.rawValue) \(version): \(missingAPICount) apis, \(unsupportedURLCount) urls")
        case .installed(let pixelExtension):
            events.append("installed \(pixelExtension.parameterValue)")
        case .uninstalled(let pixelExtension):
            events.append("uninstalled \(pixelExtension.parameterValue)")
        case .enabled(let pixelExtension):
            events.append("enabled \(pixelExtension.parameterValue)")
        case .disabled(let pixelExtension):
            events.append("disabled \(pixelExtension.parameterValue)")
        case .retained14Days(let pixelExtension):
            events.append("retained \(pixelExtension.parameterValue)")
        case .churned14Days(let pixelExtension):
            events.append("churned \(pixelExtension.parameterValue)")
        default:
            break
        }
    }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
final class CatalogNamingWebStore: ChromeWebStoreManaging {
    let entries: [String: ExtensionsCatalogSubfeature]
    let catalogExtensionIDs: [String]

    init(entries: [String: ExtensionsCatalogSubfeature], catalogExtensionIDs: [String] = []) {
        self.entries = entries
        self.catalogExtensionIDs = catalogExtensionIDs
    }

    func status(for identifier: String) -> ChromeWebStoreStatus { .unknown }
    func install(identifier: String, downloadURL: URL) async -> Bool { false }
    func remove(identifier: String) async -> Bool { false }
    func checkForUpdatesNow() async {
        XCTFail("Unexpected manual update check in catalog naming tests")
    }
    func catalogEntry(of identifier: String) -> ExtensionsCatalogSubfeature? { entries[identifier] }
    func listing(of subfeature: ExtensionsCatalogSubfeature) -> ChromeWebStoreListing? { nil }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class ApprovingPermissionPrompter: WebExtensionPermissionPrompting {
    func confirmInstallation(of webExtension: WKWebExtension, permissions: WebExtensionPermissionRequest) async -> WebExtensionPermissionInstallationPromptResult {
        .granted(privateDataAccess: false)
    }

    func confirmPermissions(_ permissions: WebExtensionPermissionRequest, for context: WKWebExtensionContext) async -> WebExtensionPermissionPromptResult {
        .granted
    }
}

/// A message handler that records what it receives and fulfills `receivedMessage` on the first one.
@available(macOS 15.4, iOS 18.4, *)
private final class ExpectingMessageHandler: WebExtensionMessageHandler {
    let handledFeatureName: String
    let receivedMessage = XCTestExpectation(description: "The handler received a message")
    private(set) var receivedMessages: [WebExtensionMessage] = []

    init(featureName: String) {
        handledFeatureName = featureName
    }

    func handleMessage(_ message: WebExtensionMessage) async -> WebExtensionMessageResult {
        receivedMessages.append(message)
        receivedMessage.fulfill()
        return .success(nil)
    }
}

/// Answers `hasOpenPorts(for:)` from `answers` in order, then keeps giving the last one.
@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class ScriptedOpenPortsNativeMessagingHandler: WebExtensionNativeMessagingHandling {
    private var answers: [Bool]

    init(answers: [Bool]) {
        self.answers = answers
    }

    func connect(_ port: WKWebExtension.MessagePort,
                 applicationIdentifier: String?,
                 for context: WKWebExtensionContext) async throws {}

    func hasOpenPorts(for context: WKWebExtensionContext) -> Bool {
        answers.count > 1 ? answers.removeFirst() : answers.first ?? false
    }

    func closePorts(forExtensionWithIdentifier identifier: String) {}

    func sendMessage(_ message: Any,
                     applicationIdentifier: String?,
                     for context: WKWebExtensionContext) async throws -> Any? {
        nil
    }
}

/// Refuses every port before it opens, and records what the extension reports through `sendNativeMessage`.
@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class RefusingNativeMessagingHandler: WebExtensionNativeMessagingHandling {
    let receivedReport = XCTestExpectation(description: "The extension reported what it saw")
    private(set) var reports: [Any] = []
    private(set) var connectCalls = 0
    private let message: String

    init(message: String) {
        self.message = message
    }

    func validateConnection(applicationIdentifier: String?, for context: WKWebExtensionContext) throws {
        throw NSError(domain: "RefusingNativeMessagingHandler", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    func connect(_ port: WKWebExtension.MessagePort,
                 applicationIdentifier: String?,
                 for context: WKWebExtensionContext) async throws {
        connectCalls += 1
    }

    func hasOpenPorts(for context: WKWebExtensionContext) -> Bool {
        false
    }

    func closePorts(forExtensionWithIdentifier identifier: String) {}

    func sendMessage(_ message: Any,
                     applicationIdentifier: String?,
                     for context: WKWebExtensionContext) async throws -> Any? {
        reports.append(message)
        receivedReport.fulfill()
        return nil
    }
}

/// A native messaging host that takes a while to start, like a real host process, and then records
/// every message the port delivers.
@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class SlowStartingNativeMessagingHandler: WebExtensionNativeMessagingHandling {
    let receivedFirstMessage = XCTestExpectation(description: "The host received a port message")
    private(set) var receivedMessages: [Any] = []
    private let startupDelay: Duration

    init(startupDelay: Duration) {
        self.startupDelay = startupDelay
    }

    func connect(_ port: WKWebExtension.MessagePort,
                 applicationIdentifier: String?,
                 for context: WKWebExtensionContext) async throws {
        try await Task.sleep(for: startupDelay)
        port.messageHandler = { [weak self] message, _ in
            guard let self, let message else { return }
            Task { @MainActor in
                self.receivedMessages.append(message)
                self.receivedFirstMessage.fulfill()
            }
        }
    }

    func hasOpenPorts(for context: WKWebExtensionContext) -> Bool {
        false
    }

    func closePorts(forExtensionWithIdentifier identifier: String) {}

    func sendMessage(_ message: Any,
                     applicationIdentifier: String?,
                     for context: WKWebExtensionContext) async throws -> Any? {
        nil
    }
}

/// Records the extensions whose native messaging ports the manager closed.
@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class PortClosingNativeMessagingHandler: WebExtensionNativeMessagingHandling {
    private(set) var closedIdentifiers: [String] = []

    func connect(_ port: WKWebExtension.MessagePort,
                 applicationIdentifier: String?,
                 for context: WKWebExtensionContext) async throws {}

    func hasOpenPorts(for context: WKWebExtensionContext) -> Bool {
        false
    }

    func closePorts(forExtensionWithIdentifier identifier: String) {
        closedIdentifiers.append(identifier)
    }

    func sendMessage(_ message: Any,
                     applicationIdentifier: String?,
                     for context: WKWebExtensionContext) async throws -> Any? {
        nil
    }
}
