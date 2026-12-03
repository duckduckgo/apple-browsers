//
//  WebExtensionNavigationBarUpdaterTests.swift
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

import AppKit
@_spi(Testing) import PixelKit
import WebExtensions
import WebKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@available(macOS 15.4, *)
@MainActor
final class WebExtensionNavigationBarUpdaterTests: XCTestCase {

    private var manager: StubWebExtensionManager!
    private var pixels: PixelKitMock!

    override func setUp() {
        super.setUp()
        manager = StubWebExtensionManager()
        pixels = PixelKitMock()
    }

    override func tearDown() {
        manager = nil
        pixels = nil
        super.tearDown()
    }

    func testWhenButtonIsClicked_ThenThePromptOpensAndASecondClickClosesIt() async throws {
        try await setUpdateDisabled(["a"])
        let bar = makeNavigationBar()

        bar.click("a")
        XCTAssertEqual(bar.presenter.presentedIdentifier, "a")

        bar.click("a")
        XCTAssertNil(bar.presenter.presentedIdentifier)
        XCTAssertEqual(pixels.actualFireCalls, [shownPixel(source: .toolbarClick)])
    }

    func testWhenAnotherButtonIsClicked_ThenThePromptMovesToIt() async throws {
        try await setUpdateDisabled(["a", "b"])
        let bar = makeNavigationBar()

        bar.click("a")
        bar.click("b")

        XCTAssertEqual(bar.presenter.presentedIdentifier, "b")
    }

    func testWhenAnotherExtensionChanges_ThenThePromptStaysOpen() async throws {
        try await setUpdateDisabled(["a", "b"])
        let bar = makeNavigationBar()
        bar.click("a")

        manager.updateDisabledExtensions["b"] = nil
        await notifyExtensionsChanged()

        XCTAssertEqual(bar.presenter.presentedIdentifier, "a")
    }

    func testWhenPromptedExtensionIsNoLongerUpdateDisabled_ThenThePromptCloses() async throws {
        try await setUpdateDisabled(["a"])
        let bar = makeNavigationBar()
        bar.click("a")

        manager.updateDisabledExtensions = [:]
        await notifyExtensionsChanged()

        XCTAssertNil(bar.presenter.presentedIdentifier)
    }

    func testWhenExtensionWasTurnedOffAtLaunch_ThenOnlyTheFirstWindowShowsItsPrompt() async throws {
        try await setUpdateDisabled(["a"])
        manager.pendingUpdatePermissionsPrompts = ["a"]

        let first = makeNavigationBar()
        let second = makeNavigationBar()

        XCTAssertEqual(first.presenter.presentedIdentifier, "a")
        XCTAssertNil(second.presenter.presentedIdentifier)
        XCTAssertEqual(pixels.actualFireCalls, [shownPixel(source: .automatic)])
    }

    func testWhenWindowCannotPresentThePromptYet_ThenTheNextWindowThatCanShowsIt() async throws {
        try await setUpdateDisabled(["a"])
        manager.pendingUpdatePermissionsPrompts = ["a"]

        let notReady = makeNavigationBar(canPresent: false)
        let ready = makeNavigationBar()

        XCTAssertNil(notReady.presenter.presentedIdentifier)
        XCTAssertEqual(ready.presenter.presentedIdentifier, "a")
    }

    func testWhenButtonsAreHidden_ThenThePendingPromptWaitsForThemAndClosesWhenTheyHideAgain() async throws {
        try await setUpdateDisabled(["a"])
        manager.pendingUpdatePermissionsPrompts = ["a"]
        let bar = makeNavigationBar(buttonsAreVisible: false)
        XCTAssertNil(bar.presenter.presentedIdentifier)

        bar.updater.buttonsAreVisible = true
        XCTAssertEqual(bar.presenter.presentedIdentifier, "a")

        bar.updater.buttonsAreVisible = false
        XCTAssertNil(bar.presenter.presentedIdentifier)
    }

    func testWhenPromptIsAccepted_ThenTheShownRequestIsAcceptedAndThePromptCloses() async throws {
        try await setUpdateDisabled(["a"])
        let bar = makeNavigationBar()
        bar.click("a")
        let accepted = expectation(description: "accepted")
        var acceptedRequest: WebExtensionPermissionRequest?
        manager.acceptUpdatePermissionsHandler = { request, _ in
            acceptedRequest = request
            accepted.fulfill()
        }

        bar.presenter.onAccept?()
        await fulfillment(of: [accepted], timeout: 1)

        XCTAssertEqual(acceptedRequest, manager.updatePermissionRequests["a"])
        XCTAssertNil(bar.presenter.presentedIdentifier)
        XCTAssertEqual(pixels.actualFireCalls, [
            shownPixel(source: .toolbarClick),
            ExpectedFireCall(pixel: WebExtensionPixel.updatePermissionsAccepted(extension: .other), frequency: .dailyAndCount)
        ])
    }

    func testWhenAcceptingFails_ThenTheFailureIsReported() async throws {
        try await setUpdateDisabled(["a"])
        let bar = makeNavigationBar()
        bar.click("a")
        let failed = expectation(description: "failed")
        manager.acceptUpdatePermissionsHandler = { _, _ in
            failed.fulfill()
            throw WebExtensionError.extensionNotInstalled
        }

        bar.presenter.onAccept?()
        await fulfillment(of: [failed], timeout: 1)

        XCTAssertEqual(pixels.actualFireCalls, [
            shownPixel(source: .toolbarClick),
            ExpectedFireCall(pixel: WebExtensionPixel.updatePermissionsAcceptFailed(extension: .other, error: WebExtensionError.extensionNotInstalled),
                             frequency: .dailyAndCount)
        ])
    }

    func testWhenRemoveIsClicked_ThenThePromptClosesAndTheClickIsReported() async throws {
        try await setUpdateDisabled(["a"])
        let bar = makeNavigationBar()
        bar.click("a")

        bar.presenter.onRemove?()

        XCTAssertNil(bar.presenter.presentedIdentifier)
        XCTAssertEqual(pixels.actualFireCalls, [
            shownPixel(source: .toolbarClick),
            ExpectedFireCall(pixel: WebExtensionPixel.updatePermissionsRemoveClicked(extension: .other), frequency: .dailyAndCount)
        ])
    }

    func testWhenPermissionsChangedBeforeAccepting_ThenThePromptOpensAgain() async throws {
        try await setUpdateDisabled(["a"])
        let bar = makeNavigationBar()
        bar.click("a")
        manager.acceptUpdatePermissionsHandler = { _, _ in
            throw WebExtensionError.updatePermissionsChanged
        }
        let reopened = expectation(description: "reopened")

        bar.presenter.onAccept?()
        bar.presenter.onPresent = { reopened.fulfill() }
        await fulfillment(of: [reopened], timeout: 1)

        XCTAssertEqual(bar.presenter.presentedIdentifier, "a")
        XCTAssertEqual(pixels.actualFireCalls, [shownPixel(source: .toolbarClick), shownPixel(source: .permissionsChanged)])
    }

    // MARK: - Helpers

    private func shownPixel(source: WebExtensionUpdatePermissionsPromptSource) -> ExpectedFireCall {
        ExpectedFireCall(pixel: WebExtensionPixel.updatePermissionsPromptShown(extension: .other, source: source), frequency: .dailyAndCount)
    }

    private func setUpdateDisabled(_ identifiers: [String]) async throws {
        for identifier in identifiers {
            manager.updateDisabledExtensions[identifier] = try await makeExtension()
            manager.updatePermissionRequests[identifier] = WebExtensionPermissionRequest(permissions: [.storage])
        }
    }

    private func makeExtension() async throws -> WKWebExtension {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let manifest = "{\"manifest_version\":3,\"name\":\"Test\",\"version\":\"1.0\",\"action\":{}}"
        try Data(manifest.utf8).write(to: directory.appendingPathComponent("manifest.json"))
        return try await WKWebExtension(resourceBaseURL: directory)
    }

    private func makeNavigationBar(canPresent: Bool = true, buttonsAreVisible: Bool = true) -> NavigationBar {
        let presenter = MockPromptPresenter()
        presenter.canPresent = canPresent
        let container = NSStackView()
        let updater = WebExtensionNavigationBarUpdater(webExtensionManagerProvider: { [manager] in manager },
                                                       themeManager: ThemeManager(appearancePreferences: .mock),
                                                       container: container,
                                                       pixelFiring: pixels,
                                                       updatePermissionsPromptPresenter: presenter)
        updater.buttonsAreVisible = buttonsAreVisible
        updater.startUpdating()
        return NavigationBar(updater: updater, presenter: presenter, container: container)
    }

    /// The updater observes on the main queue, so the change is handled once the queue reaches this point.
    private func notifyExtensionsChanged() async {
        NotificationCenter.default.post(name: .webExtensionsDidChangeLoadedExtensions, object: nil)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

@available(macOS 15.4, *)
@MainActor
private struct NavigationBar {
    let updater: WebExtensionNavigationBarUpdater
    let presenter: MockPromptPresenter
    let container: NSStackView

    func click(_ identifier: String) {
        let button = container.arrangedSubviews.first { $0.identifier?.rawValue == identifier } as? NSButton
        button?.performClick(nil)
    }
}

@MainActor
private final class MockPromptPresenter: WebExtensionUpdatePermissionsPromptPresenting {
    var canPresent = true
    var onPresent: (() -> Void)?
    private(set) var presentedIdentifier: String?
    private(set) var onAccept: (() -> Void)?
    private(set) var onRemove: (() -> Void)?

    func canPresent(relativeTo view: NSView) -> Bool {
        canPresent
    }

    func present(extensionName: String,
                 permissions: [String],
                 identifier: String,
                 relativeTo view: NSView,
                 onRemove: @escaping () -> Void,
                 onAccept: @escaping () -> Void) {
        presentedIdentifier = identifier
        self.onAccept = onAccept
        self.onRemove = onRemove
        onPresent?()
    }

    func dismiss() {
        presentedIdentifier = nil
    }
}

/// Serves the update-disabled extensions the tests arrange.
@available(macOS 15.4, *)
@MainActor
private final class StubWebExtensionManager: WebExtensionManaging {
    var updateDisabledExtensions: [String: WKWebExtension] = [:]
    var updatePermissionRequests: [String: WebExtensionPermissionRequest] = [:]
    var pendingUpdatePermissionsPrompts: Set<String> = []
    var acceptUpdatePermissionsHandler: ((WebExtensionPermissionRequest, String) throws -> Void)?

    var loadedAndUpdateDisabledExtensions: [String: WKWebExtension] { updateDisabledExtensions }
    let chromeWebStore: ChromeWebStoreManaging? = nil
    let cpmMessagingHealthMonitor: CPMMessagingHealthMonitoring = NoOpCPMMessagingHealthMonitor()
    let badgeColors = WebExtensionBadgeColorStore()
    let eventsListener: WebExtensionEventsListening = WebExtensionEventsListener()
    let extensionsDirectory = FileManager.default.temporaryDirectory
    let loadedExtensions: Set<WKWebExtensionContext> = []
    let webExtensionIdentifiers: [String] = []
    let extensionUpdates = AsyncStream<Void>.makeStream().stream
    let lifecycleEvents = AsyncStream<WebExtensionLifecycleEvent>.makeStream().stream

    func updatePermissionRequest(for identifier: String) -> WebExtensionPermissionRequest? { updatePermissionRequests[identifier] }
    func acceptUpdatePermissions(_ request: WebExtensionPermissionRequest, identifier: String) async throws {
        try acceptUpdatePermissionsHandler?(request, identifier)
    }
    func claimUpdatePermissionsPrompt(for identifier: String) -> Bool { pendingUpdatePermissionsPrompts.remove(identifier) != nil }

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
    func reloadExtension(identifier: String) async throws {}
    func disableExtension(identifier: String) async throws {}
    func enableExtension(identifier: String) async throws {}
    func installedExtension(identifier: String) -> InstalledWebExtension? { nil }
    func isRemotelyDisabled(identifier: String) -> Bool { false }
    func extensionName(for identifier: String) -> String? { nil }
    func extensionVersion(for identifier: String) -> String? { nil }
    func extensionPermissions(for identifier: String) -> [String] { [] }
    func extensionMatchPatterns(for identifier: String) -> [String] { [] }
    func hasAccessToPrivateData(for identifier: String) -> Bool? { nil }
    func hasHitNativeMessagingLimitation(identifier: String) -> Bool { false }
    func isNativeMessagingAlertSuppressed(identifier: String) -> Bool { false }
    func suppressNativeMessagingAlert(identifier: String) {}
    func pixelExtension(identifier: String) -> WebExtensionPixelExtension { .other }
    func setHasAccessToPrivateData(_ allowed: Bool, for identifier: String) throws {}
    func extensionContext(for url: URL) -> WKWebExtensionContext? { nil }
    func context(for identifier: String) -> WKWebExtensionContext? { nil }
    func clearCachedScriptlets() {}
    func scriptletDebugInfo() -> [ScriptletDebugInfo] { [] }
}
