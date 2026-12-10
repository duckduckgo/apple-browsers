//
//  AdBlockingExtensionManifestWriterTests.swift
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
final class AdBlockingExtensionManifestWriterTests: XCTestCase {

    private var temporaryDirectory: URL!
    private var extensionDirectory: URL!
    private var bundledExtensionURL: URL!

    private let bundledManifest = """
    {
        "manifest_version": 3,
        "name": "DuckDuckGo Content Blocker Extension",
        "version": "1.0",
        "browser_specific_settings": { "duckduckgo": { "id": "com.duckduckgo.content-blocker-extension", "appleRequiresExtraction": true } },
        "permissions": ["scripting", "declarativeNetRequest", "storage"],
        "host_permissions": ["<all_urls>"]
    }
    """

    private let signedManifest = """
    {
        "manifest_version": 3,
        "name": "DuckDuckGo Content Blocker Extension",
        "version": "1.0",
        "browser_specific_settings": { "duckduckgo": { "id": "com.duckduckgo.content-blocker-extension", "appleRequiresExtraction": true } },
        "permissions": ["scripting", "declarativeNetRequest", "storage"],
        "host_permissions": ["<all_urls>"],
        "declarative_net_request": {
            "rule_resources": [{ "id": "youtube", "group": "adBlocking", "enabled": true, "path": "rules/youtube.json" }]
        },
        "content_scripts": [
            { "group": "adBlocking", "matches": ["*://*.youtube.com/*"], "js": ["scriptlets/main/ublock-filters.js"], "world": "MAIN" },
            { "group": "allUsers", "matches": ["*://*.example.com/*"], "js": ["scriptlets/main/admiral-stub.js"], "world": "MAIN" }
        ]
    }
    """

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AdBlockingExtensionManifestWriterTests-\(UUID().uuidString)")
        extensionDirectory = temporaryDirectory.appendingPathComponent("extension")
        try FileManager.default.createDirectory(at: extensionDirectory, withIntermediateDirectories: true)
        bundledExtensionURL = try makeArchive(manifest: bundledManifest)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
        extensionDirectory = nil
        bundledExtensionURL = nil
        try super.tearDownWithError()
    }

    // MARK: - Groups

    func testWhenOnlyAdBlockingIsOnThenOnlyAdBlockingScriptsRunAndTheRulesetIsEnabled() async throws {
        try writeSignedManifest(signedManifest)

        let wrote = try await makeWriter(adBlocking: true, allUsers: false).writeManifest(in: extensionDirectory)

        XCTAssertTrue(wrote)
        let manifest = try writtenManifest()
        XCTAssertEqual(scriptFiles(in: manifest), ["scriptlets/main/ublock-filters.js"])
        XCTAssertEqual(rulesetsEnabled(in: manifest), ["youtube": true])
    }

    func testWhenOnlyAllUsersIsOnThenOnlyAllUsersScriptsRunAndTheRulesetIsDisabled() async throws {
        try writeSignedManifest(signedManifest)

        _ = try await makeWriter(adBlocking: false, allUsers: true).writeManifest(in: extensionDirectory)

        let manifest = try writtenManifest()
        XCTAssertEqual(scriptFiles(in: manifest), ["scriptlets/main/admiral-stub.js"])
        XCTAssertEqual(rulesetsEnabled(in: manifest), ["youtube": false])
    }

    func testWhenBothGroupsAreOnThenEveryScriptRuns() async throws {
        try writeSignedManifest(signedManifest)

        _ = try await makeWriter(adBlocking: true, allUsers: true).writeManifest(in: extensionDirectory)

        let manifest = try writtenManifest()
        XCTAssertEqual(scriptFiles(in: manifest), ["scriptlets/main/ublock-filters.js", "scriptlets/main/admiral-stub.js"])
        XCTAssertEqual(rulesetsEnabled(in: manifest), ["youtube": true])
    }

    func testWhenNoGroupIsOnThenContentScriptsAreDroppedAndTheRulesetIsDisabled() async throws {
        try writeSignedManifest(signedManifest)

        _ = try await makeWriter(adBlocking: false, allUsers: false).writeManifest(in: extensionDirectory)

        let manifest = try writtenManifest()
        XCTAssertNil(manifest["content_scripts"])
        XCTAssertEqual(rulesetsEnabled(in: manifest), ["youtube": false])
    }

    func testGroupIsStrippedFromEveryEntry() async throws {
        try writeSignedManifest(signedManifest)

        _ = try await makeWriter(adBlocking: true, allUsers: true).writeManifest(in: extensionDirectory)

        let manifest = try writtenManifest()
        let entries = contentScripts(in: manifest) + ruleResources(in: manifest)
        XCTAssertFalse(entries.isEmpty)
        XCTAssertTrue(entries.allSatisfy { $0["group"] == nil })
        XCTAssertEqual(contentScripts(in: manifest).first?["world"] as? String, "MAIN", "other keys are kept")
    }

    func testWhenEntryHasAnUnknownGroupOrNoneThenItNeverRuns() async throws {
        try writeSignedManifest("""
        {
            "declarative_net_request": {
                "rule_resources": [
                    { "id": "unknown", "group": "someday", "enabled": true, "path": "rules/a.json" },
                    { "id": "none", "enabled": true, "path": "rules/b.json" }
                ]
            },
            "content_scripts": [
                { "group": "someday", "matches": ["<all_urls>"], "js": ["a.js"] },
                { "matches": ["<all_urls>"], "js": ["b.js"] },
                { "group": "allUsers", "matches": ["<all_urls>"], "js": ["c.js"] }
            ]
        }
        """)

        _ = try await makeWriter(adBlocking: true, allUsers: true).writeManifest(in: extensionDirectory)

        let manifest = try writtenManifest()
        XCTAssertEqual(scriptFiles(in: manifest), ["c.js"])
        XCTAssertEqual(rulesetsEnabled(in: manifest), ["unknown": false, "none": false])
    }

    // MARK: - Bundled package

    func testPermissionsAreCappedAtTheBundledManifest() async throws {
        try writeSignedManifest("""
        {
            "permissions": ["scripting", "nativeMessaging", "storage", "tabs"],
            "host_permissions": ["<all_urls>", "*://*.example.com/*"]
        }
        """)

        _ = try await makeWriter(adBlocking: true, allUsers: false).writeManifest(in: extensionDirectory)

        let manifest = try writtenManifest()
        XCTAssertEqual(manifest["permissions"] as? [String], ["scripting", "storage"])
        XCTAssertEqual(manifest["host_permissions"] as? [String], ["<all_urls>"])
    }

    func testWhenNoPermissionIsAllowedThenTheKeyIsDropped() async throws {
        try writeSignedManifest("""
        { "permissions": ["nativeMessaging"] }
        """)

        _ = try await makeWriter(adBlocking: true, allUsers: false).writeManifest(in: extensionDirectory)

        XCTAssertNil(try writtenManifest()["permissions"])
    }

    // Without it, the extension would be treated as a third-party one.
    func testDuckDuckGoSettingsComeFromTheBundledManifest() async throws {
        try writeSignedManifest("""
        {
            "browser_specific_settings": { "duckduckgo": { "id": "com.example.other" }, "gecko": { "id": "kept" } }
        }
        """)

        _ = try await makeWriter(adBlocking: true, allUsers: false).writeManifest(in: extensionDirectory)

        let settings = try XCTUnwrap(try writtenManifest()["browser_specific_settings"] as? [String: Any])
        let duckduckgo = try XCTUnwrap(settings["duckduckgo"] as? [String: Any])
        XCTAssertEqual(duckduckgo["id"] as? String, "com.duckduckgo.content-blocker-extension")
        XCTAssertEqual(duckduckgo["appleRequiresExtraction"] as? Bool, true)
        XCTAssertEqual((settings["gecko"] as? [String: Any])?["id"] as? String, "kept")
    }

    func testWhenSignedManifestHasNoDuckDuckGoSettingsThenTheyAreAdded() async throws {
        try writeSignedManifest("""
        { "manifest_version": 3 }
        """)

        _ = try await makeWriter(adBlocking: true, allUsers: false).writeManifest(in: extensionDirectory)

        XCTAssertTrue(declaresDuckDuckGoSettings(inManifest: try writtenManifest()))
    }

    // MARK: - Writing

    func testWhenManifestIsUnchangedThenItIsNotWrittenAgain() async throws {
        try writeSignedManifest(signedManifest)
        let writer = makeWriter(adBlocking: true, allUsers: false)
        _ = try await writer.writeManifest(in: extensionDirectory)
        let firstModification = try modificationDate(of: manifestURL)

        let wrote = try await writer.writeManifest(in: extensionDirectory)

        XCTAssertFalse(wrote)
        XCTAssertEqual(try modificationDate(of: manifestURL), firstModification)
    }

    // The bundled manifest is formatted differently from the written one.
    func testWhenManifestDiffersOnlyInFormattingThenItIsNotWritten() async throws {
        try writeSignedManifest(signedManifest)
        let writer = makeWriter(adBlocking: true, allUsers: false)
        _ = try await writer.writeManifest(in: extensionDirectory)
        let written = try writtenManifest()
        let compact = try JSONSerialization.data(withJSONObject: written)
        try compact.write(to: manifestURL)

        let wrote = try await writer.writeManifest(in: extensionDirectory)

        XCTAssertFalse(wrote)
        XCTAssertEqual(try Data(contentsOf: manifestURL), compact)
    }

    func testWhenStateChangesThenManifestIsWrittenAgain() async throws {
        try writeSignedManifest(signedManifest)
        _ = try await makeWriter(adBlocking: true, allUsers: false).writeManifest(in: extensionDirectory)

        let wrote = try await makeWriter(adBlocking: false, allUsers: true).writeManifest(in: extensionDirectory)

        XCTAssertTrue(wrote)
        XCTAssertEqual(scriptFiles(in: try writtenManifest()), ["scriptlets/main/admiral-stub.js"])
    }

    func testWhenThereIsNoSignedManifestThenNothingIsWritten() async throws {
        try Data(bundledManifest.utf8).write(to: manifestURL)

        let wrote = try await makeWriter(adBlocking: false, allUsers: true).writeManifest(in: extensionDirectory)

        XCTAssertFalse(wrote)
        XCTAssertEqual(try String(contentsOf: manifestURL, encoding: .utf8), bundledManifest)
    }

    func testWhenTheBundledPackageCannotBeReadThenItThrowsAndWritesNothing() async throws {
        try writeSignedManifest(signedManifest)
        let writer = AdBlockingExtensionManifestWriter(bundledExtensionURL: nil) {
            AdBlockingExtensionState(adBlocking: true, allUsers: true)
        }

        do {
            _ = try await writer.writeManifest(in: extensionDirectory)
            XCTFail("expected an error")
        } catch {}

        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestURL.path))
    }

    // MARK: - Helpers

    private var manifestURL: URL {
        extensionDirectory.appendingPathComponent("manifest.json")
    }

    private func makeWriter(adBlocking: Bool, allUsers: Bool) -> AdBlockingExtensionManifestWriter {
        AdBlockingExtensionManifestWriter(bundledExtensionURL: bundledExtensionURL) {
            AdBlockingExtensionState(adBlocking: adBlocking, allUsers: allUsers)
        }
    }

    private func writeSignedManifest(_ manifest: String) throws {
        try Data(manifest.utf8).write(to: extensionDirectory.appendingPathComponent(AdBlockingExtensionManifestWriter.signedManifestFilename))
    }

    private func writtenManifest() throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
    }

    private func contentScripts(in manifest: [String: Any]) -> [[String: Any]] {
        manifest["content_scripts"] as? [[String: Any]] ?? []
    }

    private func ruleResources(in manifest: [String: Any]) -> [[String: Any]] {
        (manifest["declarative_net_request"] as? [String: Any])?["rule_resources"] as? [[String: Any]] ?? []
    }

    private func scriptFiles(in manifest: [String: Any]) -> [String] {
        contentScripts(in: manifest).flatMap { $0["js"] as? [String] ?? [] }
    }

    private func rulesetsEnabled(in manifest: [String: Any]) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: ruleResources(in: manifest).compactMap { resource in
            (resource["id"] as? String).map { ($0, resource["enabled"] as? Bool ?? false) }
        })
    }

    private func modificationDate(of url: URL) throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    private func makeArchive(manifest: String) throws -> URL {
        let archiveURL = temporaryDirectory.appendingPathComponent("bundled.zip")
        let archive = try Archive(url: archiveURL, accessMode: .create)
        let data = Data(manifest.utf8)
        try archive.addEntry(with: "manifest.json", type: .file, uncompressedSize: Int64(data.count)) { position, size in
            data.subdata(in: Int(position)..<Int(position) + size)
        }
        return archiveURL
    }
}
