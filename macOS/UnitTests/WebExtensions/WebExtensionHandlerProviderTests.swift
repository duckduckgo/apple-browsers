//
//  WebExtensionHandlerProviderTests.swift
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

import WebExtensions
import WebKit
import XCTest
@testable import DuckDuckGo_Privacy_Browser

@available(macOS 15.4, *)
@MainActor
final class WebExtensionHandlerProviderTests: XCTestCase {

    private var extensionDirectories: [URL] = []

    override func tearDown() {
        extensionDirectories.forEach { try? FileManager.default.removeItem(at: $0) }
        extensionDirectories = []
        super.tearDown()
    }

    func testAdBlockingExtensionGetsTheAdBlockingStateHandler() async throws {
        let sut = makeSUT(adBlockingAvailability: MockAdBlockingAvailability(isFeatureSupported: true, isEnabledByUser: true))

        let handlers = sut.makeHandlers(for: try await makeContext(type: .adBlockingExtension))

        XCTAssertEqual(handlers.map(\.handledFeatureName), ["adBlocking"])
        XCTAssertTrue(handlers.first is AdBlockingStateWebExtensionMessageHandler)
    }

    func testWithoutAdBlockingAvailabilityTheAdBlockingExtensionGetsNoHandlers() async throws {
        let sut = makeSUT(adBlockingAvailability: nil)

        let handlers = sut.makeHandlers(for: try await makeContext(type: .adBlockingExtension))

        XCTAssertTrue(handlers.isEmpty)
    }

    func testEmbeddedExtensionDoesNotGetTheAdBlockingStateHandler() async throws {
        let sut = makeSUT(adBlockingAvailability: MockAdBlockingAvailability(isFeatureSupported: true, isEnabledByUser: true))

        let handlers = sut.makeHandlers(for: try await makeContext(type: .embedded))

        XCTAssertFalse(handlers.contains { $0 is AdBlockingStateWebExtensionMessageHandler })
    }

    // MARK: - Helpers

    private func makeSUT(adBlockingAvailability: AdBlockingAvailabilityProviding?) -> WebExtensionHandlerProvider {
        WebExtensionHandlerProvider(
            privacyConfigurationManager: MockPrivacyConfigurationManaging(),
            autoconsentPreferences: Preferences(),
            cpmMessagingHealthMonitor: NoOpCPMMessagingHealthMonitor(),
            eventHub: RecordingEventHub(),
            isAppleSurrogateRedirectionEnabled: { false },
            adBlockingAvailability: adBlockingAvailability
        )
    }

    // The type is read from the manifest, so the fixture only needs an id.
    private func makeContext(type: DuckDuckGoWebExtensionType) async throws -> WKWebExtensionContext {
        let manifest = """
        {
            "manifest_version": 3,
            "name": "Test Extension",
            "version": "1.0",
            "browser_specific_settings": {
                "duckduckgo": {
                    "id": "\(type.rawValue)"
                }
            }
        }
        """

        let extensionDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WebExtensionHandlerProviderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: extensionDirectory, withIntermediateDirectories: true)
        extensionDirectories.append(extensionDirectory)
        try manifest.write(to: extensionDirectory.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)

        return WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: extensionDirectory))
    }

    private struct Preferences: AutoconsentPreferencesProviding {
        var cookiePopupPreference: CookiePopupPreference { .off }
    }
}
