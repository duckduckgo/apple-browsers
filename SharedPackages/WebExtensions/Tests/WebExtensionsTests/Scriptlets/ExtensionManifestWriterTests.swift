//
//  ExtensionManifestWriterTests.swift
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

import XCTest
import ZIPFoundation
@testable import WebExtensions

@available(macOS 15.4, iOS 18.4, *)
final class ExtensionManifestWriterTests: XCTestCase {

    var tempDirectory: URL!
    var extensionDirectory: URL!

    let testType: DuckDuckGoWebExtensionType = .adBlockingExtension
    let browserSpecificSettings: [String: Any] = [
        "duckduckgo": ["id": "com.duckduckgo.content-blocker-extension", "appleRequiresExtraction": true]
    ]

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        extensionDirectory = tempDirectory.appendingPathComponent("extension")
        try FileManager.default.createDirectory(at: extensionDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        extensionDirectory = nil
        tempDirectory = nil
        super.tearDown()
    }

    func testWhenSignedManifestIsMissingThenManifestIsNotWritten() throws {
        let manifestURL = extensionDirectory.appendingPathComponent("manifest.json")
        try Data("bundled".utf8).write(to: manifestURL)

        let didWrite = try makeWriter().writeManifest(for: testType, in: extensionDirectory)

        XCTAssertFalse(didWrite)
        XCTAssertEqual(try String(contentsOf: manifestURL, encoding: .utf8), "bundled")
    }

    func testWhenWrittenThenContentScriptsAreDropped() throws {
        try writeSignedManifest(signedManifest())

        let didWrite = try makeWriter().writeManifest(for: testType, in: extensionDirectory)

        XCTAssertTrue(didWrite)
        let manifest = try readManifest()
        XCTAssertNil(manifest["content_scripts"])
        XCTAssertEqual(manifest["version"] as? String, "1.1")
    }

    func testWhenWrittenThenEveryRulesetIsOffWithoutItsGroup() throws {
        try writeSignedManifest(signedManifest())

        _ = try makeWriter().writeManifest(for: testType, in: extensionDirectory)

        let declarativeNetRequest = try readManifest()["declarative_net_request"] as? [String: Any]
        let ruleResources = try XCTUnwrap(declarativeNetRequest?["rule_resources"] as? [[String: Any]])
        XCTAssertEqual(ruleResources.count, 2)
        for ruleResource in ruleResources {
            XCTAssertEqual(ruleResource["enabled"] as? Bool, false)
            XCTAssertNil(ruleResource["group"])
            XCTAssertNotNil(ruleResource["path"])
        }
    }

    func testWhenSignedManifestAsksForMoreThanTheBundledOneThenPermissionsAreCapped() throws {
        var signed = signedManifest()
        signed["permissions"] = ["scripting", "declarativeNetRequest", "storage", "tabs"]
        signed["host_permissions"] = ["<all_urls>", "*://*.example.com/*"]
        try writeSignedManifest(signed)

        _ = try makeWriter(bundledPermissions: ["scripting", "declarativeNetRequest", "storage"]).writeManifest(for: testType, in: extensionDirectory)

        let manifest = try readManifest()
        XCTAssertEqual(manifest["permissions"] as? [String], ["scripting", "declarativeNetRequest", "storage"])
        XCTAssertEqual(manifest["host_permissions"] as? [String], ["<all_urls>"])
    }

    func testWhenBundledManifestHasNativeMessagingThenItIsKept() throws {
        try writeSignedManifest(signedManifest())

        _ = try makeWriter(bundledPermissions: ["scripting", "storage", "nativeMessaging"]).writeManifest(for: testType, in: extensionDirectory)

        XCTAssertEqual(try readManifest()["permissions"] as? [String], ["scripting", "storage", "nativeMessaging"])
    }

    func testWhenSignedManifestLacksBrowserSpecificSettingsThenTheBundledOnesAreKept() throws {
        var signed = signedManifest()
        signed.removeValue(forKey: "browser_specific_settings")
        try writeSignedManifest(signed)

        _ = try makeWriter().writeManifest(for: testType, in: extensionDirectory)

        let manifest = try readManifest()
        XCTAssertTrue(declaresDuckDuckGoSettings(inManifest: manifest))
        XCTAssertEqual(WebExtensionMetadata(manifest: manifest).type, testType)
    }

    func testWhenManifestIsUnchangedThenItIsNotWrittenAgain() throws {
        try writeSignedManifest(signedManifest())
        let writer = try makeWriter()

        XCTAssertTrue(try writer.writeManifest(for: testType, in: extensionDirectory))
        XCTAssertFalse(try writer.writeManifest(for: testType, in: extensionDirectory))
    }

    // MARK: - Helpers

    private func signedManifest() -> [String: Any] {
        [
            "manifest_version": 3,
            "version": "1.1",
            "browser_specific_settings": browserSpecificSettings,
            "permissions": ["scripting", "declarativeNetRequest", "storage"],
            "host_permissions": ["<all_urls>"],
            "declarative_net_request": [
                "rule_resources": [
                    ["id": "youtube", "group": "adBlocking", "enabled": true, "path": "rules/youtube.json"],
                    ["id": "allUsers", "group": "allUsers", "enabled": true, "path": "rules/all-users.json"]
                ]
            ],
            "content_scripts": [
                ["group": "adBlocking", "matches": ["*://*.youtube.com/*"], "js": ["scriptlets/main/ublock-filters.js"]]
            ]
        ]
    }

    /// A bundled package whose manifest has `bundledPermissions` and `<all_urls>` as its host permission.
    private func makeWriter(bundledPermissions: [String] = ["scripting", "declarativeNetRequest", "storage", "nativeMessaging"]) throws -> ExtensionManifestWriter {
        let bundledManifest: [String: Any] = [
            "manifest_version": 3,
            "version": "1.0",
            "browser_specific_settings": browserSpecificSettings,
            "permissions": bundledPermissions,
            "host_permissions": ["<all_urls>"]
        ]
        let bundledURL = tempDirectory.appendingPathComponent("bundled.zip")
        try? FileManager.default.removeItem(at: bundledURL)
        let archive = try Archive(url: bundledURL, accessMode: .create)
        let data = try JSONSerialization.data(withJSONObject: bundledManifest)
        try archive.addEntry(with: "manifest.json", type: .file, uncompressedSize: Int64(data.count)) { position, size in
            data.subdata(in: Int(position)..<Int(position) + size)
        }
        return ExtensionManifestWriter(bundledExtensionURL: { _ in bundledURL })
    }

    private func writeSignedManifest(_ manifest: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: manifest)
        try data.write(to: extensionDirectory.appendingPathComponent("extension-manifest.json"))
    }

    private func readManifest() throws -> [String: Any] {
        let data = try Data(contentsOf: extensionDirectory.appendingPathComponent("manifest.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
