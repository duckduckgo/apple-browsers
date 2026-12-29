//
//  WebExtensionManagerExternallyConnectableTests.swift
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

import WebKit
import XCTest

@testable import WebExtensions

/// A website names an extension by its Chrome identifier; the manager answers the WebKit identifier
/// of the loaded third-party extension it names, when that extension lists the website in
/// `externally_connectable.matches`.
@available(macOS 15.4, iOS 18.4, *)
final class WebExtensionManagerExternallyConnectableTests: XCTestCase {

    /// The identifier Chrome derives from the key below (Bitwarden's).
    private static let keyIdentifier = "nngceckbapebfimnlniiiahkandclblb"

    private static let publicKey = """
        MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAmqKbvreshyXRuN2gikeR1idqR6KL0Di89JZcMyD4bjJRZVmQO7aznSGSALIHzS\
        AUGYocUYBNDOP5QAhImxXyQ1qG8+goXs93v9GzrNJETdVuCEhqBggC4/DFabryJZDiKvZ2Jl0DM7MsWdoybZPwrj70V3aJ/nVNOMkf868sc\
        NTMliwitCqqjT5baTANsG0DkZWQExD4lSXzSZHH9MEO8q0iZ7RRlNuGRBAkZgNV8FwZRsPKm/rwQ9dy3VpgLcmLp5GiMt+kAEncqKAkuRYn\
        hVXXBsKqIyYTMjHSLkLnpfFySyOPLBdS617i/PGNiP/MT6Xy6z//v5NozUgaAZ4gJQIDAQAB
        """

    /// A Chrome Web Store identifier that no manifest key above derives.
    private static let webStoreIdentifier = "ghmbeldphafepmbegfdlkpapadhbakde"

    private static let matches = ["https://account.proton.me/*", "https://pass.proton.me/*"]
    private static let listedURL = URL(string: "https://account.proton.me/authorize?app=proton-pass-extension")!
    private static let unlistedURL = URL(string: "https://example.com/")!

    private var installationStore: InstalledWebExtensionStoringMock!
    private var manager: WebExtensionManager!
    private var createdDirectories: [URL] = []

    @MainActor
    override func setUp() {
        super.setUp()
        installationStore = InstalledWebExtensionStoringMock()
        manager = WebExtensionManager(configuration: WebExtensionConfigurationProvidingMock(),
                                      controllerConfiguration: .nonPersistent(),
                                      windowTabProvider: WebExtensionWindowTabProvidingMock(),
                                      storageProvider: WebExtensionStorageProvidingMock(),
                                      installationStore: installationStore,
                                      loader: WebExtensionLoadingMock())
    }

    @MainActor
    override func tearDown() {
        manager.unloadAllExtensions()
        manager = nil
        installationStore = nil
        for directory in createdDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        createdDirectories.removeAll()
        super.tearDown()
    }

    // MARK: - Chrome identifier lookup

    @MainActor
    func testWhenExtensionKeyNamesTheIdentifierAndListsTheFrame_ThenItsUniqueIdentifierIsReturned() async throws {
        try await load("proton", key: Self.publicKey, matches: Self.matches)

        XCTAssertEqual(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.keyIdentifier,
                                                                        frameURL: Self.listedURL), "proton")
    }

    @MainActor
    func testWhenExtensionWasInstalledFromTheWebStore_ThenTheWebStoreIdentifierNamesIt() async throws {
        try await load("proton", key: nil, matches: Self.matches, webStoreIdentifier: Self.webStoreIdentifier)

        XCTAssertEqual(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.webStoreIdentifier,
                                                                        frameURL: Self.listedURL), "proton")
    }

    @MainActor
    func testWhenExtensionDoesNotListTheFrame_ThenNothingIsReturned() async throws {
        try await load("proton", key: Self.publicKey, matches: Self.matches)

        XCTAssertNil(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.keyIdentifier,
                                                                      frameURL: Self.unlistedURL))
    }

    @MainActor
    func testWhenExtensionHasNoExternallyConnectableMatches_ThenNothingIsReturned() async throws {
        try await load("proton", key: Self.publicKey, matches: nil)

        XCTAssertNil(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.keyIdentifier,
                                                                      frameURL: Self.listedURL))
    }

    @MainActor
    func testWhenNoLoadedExtensionHasTheIdentifier_ThenNothingIsReturned() async throws {
        try await load("proton", key: Self.publicKey, matches: Self.matches)

        XCTAssertNil(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: "abcdefghijklmnopabcdefghijklmnop",
                                                                      frameURL: Self.listedURL))
    }

    @MainActor
    func testWhenManifestKeyNamesAnotherExtensionThanTheWebStore_ThenNeitherIdentifierNamesIt() async throws {
        try await load("proton", key: Self.publicKey, matches: Self.matches, webStoreIdentifier: Self.webStoreIdentifier)

        XCTAssertNil(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.webStoreIdentifier,
                                                                      frameURL: Self.listedURL))
        XCTAssertNil(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.keyIdentifier,
                                                                      frameURL: Self.listedURL))
    }

    @MainActor
    func testWhenExtensionIsOurOwn_ThenNothingIsReturned() async throws {
        try await load("embedded", key: Self.publicKey, matches: Self.matches, isOurOwn: true)

        XCTAssertNil(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.keyIdentifier,
                                                                      frameURL: Self.listedURL))
    }

    // MARK: - Frame check

    @MainActor
    func testWhenALoadedExtensionListsTheFrame_ThenTheFrameIsExternallyConnectable() async throws {
        try await load("proton", key: nil, matches: Self.matches)

        XCTAssertTrue(manager.isExternallyConnectable(frameURL: Self.listedURL))
        XCTAssertFalse(manager.isExternallyConnectable(frameURL: Self.unlistedURL))
    }

    @MainActor
    func testWhenNoExtensionIsLoaded_ThenNoFrameIsExternallyConnectable() {
        XCTAssertFalse(manager.isExternallyConnectable(frameURL: Self.listedURL))
    }

    @MainActor
    func testWhenOnlyOurOwnExtensionListsTheFrame_ThenTheFrameIsNotExternallyConnectable() async throws {
        try await load("embedded", key: nil, matches: Self.matches, isOurOwn: true)

        XCTAssertFalse(manager.isExternallyConnectable(frameURL: Self.listedURL))
    }

    // MARK: - Manifest reads

    /// WebKit serializes the whole manifest on every read, and that has crashed. These paths run on key
    /// presses and page messages, so they must not go back to WebKit once the extension's manifest is known.
    @MainActor
    func testWhenHotPathsRunAgain_ThenTheManifestIsNotReadFromWebKitAgain() async throws {
        try await load("proton", key: Self.publicKey, matches: Self.matches)
        let reads = try ManifestReadCounter()
        defer { reads.stop() }

        try runManifestHotPaths()
        XCTAssertGreaterThan(reads.count, 0, "The counter should see the first read")
        let readsAfterFirstRun = reads.count

        try runManifestHotPaths()
        XCTAssertEqual(reads.count, readsAfterFirstRun)
    }

    @MainActor
    func testWhenSeveralExtensionsAreLoaded_ThenEachKeepsItsOwnManifest() async throws {
        try await load("embedded", key: nil, matches: Self.matches, isOurOwn: true)
        try await load("unlisted", key: nil, matches: nil)
        try await load("proton", key: Self.publicKey, matches: Self.matches)

        for _ in 1...2 {
            XCTAssertEqual(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.keyIdentifier,
                                                                            frameURL: Self.listedURL), "proton")
        }
    }

    // MARK: - Broad patterns

    /// Chrome rejects these in `externally_connectable.matches`. Accepting them would let every website
    /// read the extension's unique identifier and get a `chrome` global.
    private static let broadMatches = ["<all_urls>", "*://*/*", "https://*/*", "https://*.com/*", "https://*.co.uk/*"]

    @MainActor
    func testWhenExtensionListsOnlyBroadPatterns_ThenNoWebsiteGetsItsIdentifier() async throws {
        try await load("proton", key: Self.publicKey, matches: Self.broadMatches)

        for url in [Self.unlistedURL, URL(string: "https://news.example.co.uk/")!] {
            XCTAssertNil(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.keyIdentifier,
                                                                          frameURL: url), url.absoluteString)
        }
    }

    @MainActor
    func testWhenExtensionListsOnlyBroadPatterns_ThenNoWebsiteIsExternallyConnectable() async throws {
        try await load("proton", key: nil, matches: Self.broadMatches)

        XCTAssertFalse(manager.isExternallyConnectable(frameURL: Self.unlistedURL))
        XCTAssertFalse(manager.isExternallyConnectable(frameURL: URL(string: "https://news.example.co.uk/")!))
    }

    @MainActor
    func testWhenExtensionListsBroadAndNarrowPatterns_ThenOnlyTheNarrowOnesCount() async throws {
        try await load("proton", key: Self.publicKey, matches: Self.broadMatches + ["https://*.proton.me/*"])

        XCTAssertEqual(manager.externallyConnectableExtensionIdentifier(chromeExtensionIdentifier: Self.keyIdentifier,
                                                                        frameURL: Self.listedURL), "proton")
        XCTAssertTrue(manager.isExternallyConnectable(frameURL: Self.listedURL))
        XCTAssertFalse(manager.isExternallyConnectable(frameURL: Self.unlistedURL))
    }

    // MARK: - Helpers

    @MainActor
    private func runManifestHotPaths() throws {
        XCTAssertTrue(manager.isExternallyConnectable(frameURL: Self.listedURL))
#if os(macOS)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                   windowNumber: 0, context: nil, characters: "k",
                                                   charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40))
        XCTAssertFalse(manager.performCommand(for: event))
#endif
    }

    @MainActor
    private func load(_ uniqueIdentifier: String,
                      key: String?,
                      matches: [String]?,
                      webStoreIdentifier: String? = nil,
                      isOurOwn: Bool = false) async throws {
        var manifest: [String: Any] = ["manifest_version": 3, "name": "Test", "version": "1.0"]
        if let key {
            manifest["key"] = key
        }
        if let matches {
            manifest["externally_connectable"] = ["matches": matches]
        }
        if isOurOwn {
            manifest["browser_specific_settings"] = ["duckduckgo": ["id": DuckDuckGoWebExtensionType.embedded.rawValue]]
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WebExtensionManagerExternallyConnectableTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        createdDirectories.append(directory)
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))

        let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: directory))
        context.uniqueIdentifier = uniqueIdentifier
        try manager.controller.load(context)
        installationStore.add(InstalledWebExtension(uniqueIdentifier: uniqueIdentifier,
                                                    filename: "extension.zip",
                                                    name: nil,
                                                    version: nil,
                                                    embeddedType: isOurOwn ? .embedded : nil,
                                                    storeIdentity: webStoreIdentifier.map { .init(store: .chromeWebStore, id: $0) }))
    }
}

/// Counts the reads of `WKWebExtension.manifest` that reach WebKit, until `stop()`.
@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class ManifestReadCounter {

    private(set) var count = 0
    private let method: Method
    private let original: IMP

    init() throws {
        let selector = #selector(getter: WKWebExtension.manifest)
        method = try XCTUnwrap(class_getInstanceMethod(WKWebExtension.self, selector))
        original = method_getImplementation(method)

        typealias Getter = @convention(c) (AnyObject, Selector) -> NSDictionary
        let originalGetter = unsafeBitCast(original, to: Getter.self)
        let countingGetter: @convention(block) (AnyObject) -> NSDictionary = { [weak self] webExtension in
            MainActor.assumeIsolated { self?.count += 1 }
            return originalGetter(webExtension, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(countingGetter))
    }

    func stop() {
        method_setImplementation(method, original)
    }
}
