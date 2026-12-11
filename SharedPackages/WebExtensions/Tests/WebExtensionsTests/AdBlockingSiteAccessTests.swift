//
//  AdBlockingSiteAccessTests.swift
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
import WebKit
import XCTest
import ZIPFoundation
@testable import WebExtensions

final class AdBlockingSiteAccessTests: XCTestCase {

    private let youTube = AdBlockingSiteAccess.youTubePatterns

    func testListedSitesAreGrantedWithSubdomains() {
        let access = AdBlockingSiteAccess(videoSites: ["example.com", "Video.TEST"], userUnprotectedDomains: [], tempUnprotectedDomains: [])

        XCTAssertEqual(access.granted, youTube.union(["*://*.example.com/*", "*://*.video.test/*"]))
        XCTAssertEqual(access.denied, [])
    }

    func testUserUnprotectedHostIsDeniedExactly() {
        let access = AdBlockingSiteAccess(videoSites: ["example.com"],
                                          userUnprotectedDomains: ["www.example.com", "other.com"],
                                          tempUnprotectedDomains: [])

        XCTAssertTrue(access.granted.contains("*://*.example.com/*"))
        XCTAssertEqual(access.denied, ["*://www.example.com/*"])
    }

    func testTempUnprotectedSubdomainIsDeniedWithItsSubdomains() {
        let access = AdBlockingSiteAccess(videoSites: ["example.com"], userUnprotectedDomains: [], tempUnprotectedDomains: ["m.example.com"])

        XCTAssertTrue(access.granted.contains("*://*.example.com/*"))
        XCTAssertEqual(access.denied, ["*://*.m.example.com/*"])
    }

    func testTempUnprotectedSiteIsNotGranted() {
        let access = AdBlockingSiteAccess(videoSites: ["example.com"], userUnprotectedDomains: [], tempUnprotectedDomains: ["example.com"])

        XCTAssertEqual(access, .youTubeOnly)
    }

    func testSingleLabelTempUnprotectedEntryIsIgnored() {
        let access = AdBlockingSiteAccess(videoSites: ["example.com"], userUnprotectedDomains: [], tempUnprotectedDomains: ["com"])

        XCTAssertTrue(access.granted.contains("*://*.example.com/*"))
        XCTAssertEqual(access.denied, [])
    }

    func testSiteWithAnUnprotectedHostThatIsNotAHostnameIsNotGranted() {
        let access = AdBlockingSiteAccess(videoSites: ["example.com"], userUnprotectedDomains: ["a_b.example.com"], tempUnprotectedDomains: [])

        XCTAssertEqual(access, .youTubeOnly)
    }

    func testEntriesThatAreNotHostnamesAreIgnored() {
        let access = AdBlockingSiteAccess(videoSites: ["", "*.example.com", "example.com/path", ".example.com"],
                                          userUnprotectedDomains: [], tempUnprotectedDomains: [])

        XCTAssertEqual(access, .youTubeOnly)
    }
}

@available(macOS 15.4, iOS 18.4, *)
final class AdBlockingSiteAccessConfigTests: XCTestCase {

    func testSubfeatureMissingGrantsYouTubeOnly() throws {
        XCTAssertEqual(access(try makeConfig(videoSites: nil)), .youTubeOnly)
    }

    func testSubfeatureDisabledGrantsYouTubeOnly() throws {
        let config = try makeConfig(videoSites: ["state": "disabled", "settings": ["domains": ["example.com"]]])
        XCTAssertEqual(access(config), .youTubeOnly)
    }

    func testSubfeatureEnabledGrantsItsDomains() throws {
        let config = try makeConfig(videoSites: ["state": "enabled", "settings": ["domains": ["example.com"]]])
        XCTAssertEqual(access(config).granted, AdBlockingSiteAccess.youTubePatterns.union(["*://*.example.com/*"]))
    }

    func testMalformedSettingsGrantYouTubeOnly() throws {
        let config = try makeConfig(videoSites: ["state": "enabled", "settings": ["domains": "example.com"]])
        XCTAssertEqual(access(config), .youTubeOnly)
    }

    func testProtectionsComeFromTheConfig() throws {
        let config = try makeConfig(videoSites: ["state": "enabled", "settings": ["domains": ["example.com"]]],
                                    tempUnprotected: ["m.example.com"],
                                    userUnprotected: ["www.example.com"])
        XCTAssertEqual(access(config).denied, ["*://*.m.example.com/*", "*://www.example.com/*"])
    }

    private func access(_ config: PrivacyConfiguration) -> AdBlockingSiteAccess {
        WebExtensionManager.adBlockingSiteAccess(privacyConfig: config)
    }

    private func makeConfig(videoSites: [String: Any]?,
                            tempUnprotected: [String] = [],
                            userUnprotected: Set<String> = []) throws -> AppPrivacyConfiguration {
        var subfeatures: [String: Any] = [:]
        subfeatures["videoSites"] = videoSites
        let json: [String: Any] = [
            "features": ["adBlockingExtension": ["state": "enabled", "features": subfeatures]],
            "unprotectedTemporary": tempUnprotected.map { ["domain": $0, "reason": ""] }
        ]
        let data = try PrivacyConfigurationData(data: JSONSerialization.data(withJSONObject: json))
        return AppPrivacyConfiguration(data: data, identifier: "test",
                                       localProtection: MockDomainsProtectionStore(unprotectedDomains: userUnprotected),
                                       internalUserDecider: MockInternalUserDecider())
    }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
final class AdBlockingSiteAccessContextTests: XCTestCase {

    private var extensionDirectory: URL?

    override func tearDown() {
        extensionDirectory.map { try? FileManager.default.removeItem(at: $0) }
        super.tearDown()
    }

    func testApplyReplacesTheAllHostsGrant() async throws {
        let context = try await makeContext()
        context.setPermissionStatus(.grantedExplicitly, for: try WKWebExtension.MatchPattern(string: "<all_urls>"))

        WebExtensionManager.apply(.youTubeOnly, to: context)

        XCTAssertEqual(grantedStrings(context), AdBlockingSiteAccess.youTubePatterns)
        XCTAssertFalse(context.hasAccessToAllHosts)
        XCTAssertEqual(context.permissionStatus(for: URL(string: "https://www.youtube.com/watch?v=x")!), .grantedExplicitly)
        XCTAssertNotEqual(context.permissionStatus(for: URL(string: "https://www.example.com/")!), .grantedExplicitly)
    }

    func testApplyDeniesAnUnprotectedHostOfAGrantedSite() async throws {
        let context = try await makeContext()
        let access = AdBlockingSiteAccess(videoSites: ["example.com"], userUnprotectedDomains: ["www.example.com"], tempUnprotectedDomains: [])

        WebExtensionManager.apply(access, to: context)

        XCTAssertEqual(context.permissionStatus(for: URL(string: "https://m.example.com/")!), .grantedExplicitly)
        XCTAssertEqual(context.permissionStatus(for: URL(string: "https://www.example.com/")!), .deniedExplicitly)
    }

    func testApplyRemovesGrantsAndDenialsThatNoLongerApply() async throws {
        let context = try await makeContext()
        WebExtensionManager.apply(AdBlockingSiteAccess(videoSites: ["example.com"], userUnprotectedDomains: ["www.example.com"],
                                                       tempUnprotectedDomains: []), to: context)

        WebExtensionManager.apply(.youTubeOnly, to: context)

        XCTAssertEqual(grantedStrings(context), AdBlockingSiteAccess.youTubePatterns)
        XCTAssertTrue(context.deniedPermissionMatchPatterns.isEmpty)
    }

    func testRuntimeHostAccessPromptsAreRefused() async throws {
        let manager = WebExtensionManager(configuration: WebExtensionConfigurationProvidingMock(),
                                          controllerConfiguration: .nonPersistent(),
                                          windowTabProvider: WebExtensionWindowTabProvidingMock(),
                                          storageProvider: WebExtensionStorageProvidingMock(),
                                          installationStore: InstalledWebExtensionStoringMock(),
                                          permissionController: nil,
                                          pixelFiring: NoOpWebExtensionPixelFiring())
        let context = try await makeContext(duckDuckGoID: DuckDuckGoWebExtensionType.adBlockingExtension.rawValue)

        let (patterns, _) = await manager.webExtensionController(manager.controller,
                                                               promptForPermissionMatchPatterns: [try .init(string: "<all_urls>")],
                                                               in: nil, for: context)
        let (urls, _) = await manager.webExtensionController(manager.controller,
                                                           promptForPermissionToAccess: [try XCTUnwrap(URL(string: "https://www.example.com/"))],
                                                           in: nil, for: context)

        XCTAssertTrue(patterns.isEmpty)
        XCTAssertTrue(urls.isEmpty)
    }

    func testBundledExtensionContentScriptsMatchEveryURL() throws {
        let url = try XCTUnwrap(EmbeddedWebExtensionRegistry.descriptor(for: .adBlockingExtension)?.bundledURL)
        let archive = try Archive(url: url, accessMode: .read)
        let entry = try XCTUnwrap(archive["manifest.json"])
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        let manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let contentScripts = try XCTUnwrap(manifest["content_scripts"] as? [[String: Any]])

        XCTAssertFalse(contentScripts.isEmpty)
        for script in contentScripts {
            XCTAssertEqual(script["matches"] as? [String], ["<all_urls>"],
                           "The app's site grants decide where the scriptlets run, so they must be able to match any site")
        }
    }

    private func grantedStrings(_ context: WKWebExtensionContext) -> Set<String> {
        Set(context.grantedPermissionMatchPatterns.keys.map(\.string))
    }

    private func makeContext(duckDuckGoID: String? = nil) async throws -> WKWebExtensionContext {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AdBlockingSiteAccessTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        extensionDirectory = directory
        var manifest: [String: Any] = [
            "manifest_version": 3,
            "name": "Test",
            "version": "1.0",
            "host_permissions": ["https://*.youtube.com/"],
            "content_scripts": [["matches": ["<all_urls>"], "js": ["a.js"]]]
        ]
        manifest["browser_specific_settings"] = duckDuckGoID.map { ["duckduckgo": ["id": $0]] }
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))
        try "".write(to: directory.appendingPathComponent("a.js"), atomically: true, encoding: .utf8)
        return WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: directory))
    }
}
