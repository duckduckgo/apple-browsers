//
//  WebExtensionBackgroundPagePatcherTests.swift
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
import WebKit
import ZIPFoundation
@testable import WebExtensions

final class WebExtensionBackgroundPagePatcherTests: XCTestCase {

    private var temporaryDirectory: URL!
    private var patcher: WebExtensionBackgroundPagePatcher!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WebExtensionBackgroundPagePatcherTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        patcher = WebExtensionBackgroundPagePatcher()
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
        patcher = nil
        try super.tearDownWithError()
    }

    // MARK: - Patching

    func testWhenManifestDeclaresModuleServiceWorker_ThenBackgroundPageIsGeneratedAndManifestIsRewritten() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "name": "Test Extension",
            "version": "1.2.3",
            "permissions": ["storage", "nativeMessaging"],
            "background": {
                "service_worker": "background/background.js",
                "type": "module"
            }
        }
        """)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let background = try backgroundSection(in: extensionDirectory)
        XCTAssertEqual(background["page"] as? String, WebExtensionBackgroundPagePatcher.backgroundPageFilename)
        XCTAssertNil(background["service_worker"])
        XCTAssertNil(background["type"])

        // Other keys survive the rewrite.
        let manifest = try loadManifest(in: extensionDirectory)
        XCTAssertEqual(manifest["manifest_version"] as? Int, 3)
        XCTAssertEqual(manifest["name"] as? String, "Test Extension")
        XCTAssertEqual(manifest["version"] as? String, "1.2.3")
        XCTAssertEqual(manifest["permissions"] as? [String], ["storage", "nativeMessaging"])

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        XCTAssertTrue(backgroundPage.contains("type=\"module\""), backgroundPage)
        XCTAssertTrue(backgroundPage.contains("src=\"/background/background.js\""), backgroundPage)
    }

    func testWhenManifestDeclaresServiceWorkerWithoutType_ThenBackgroundPageUsesClassicScript() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "worker.js"
            }
        }
        """)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let background = try backgroundSection(in: extensionDirectory)
        XCTAssertEqual(background["page"] as? String, WebExtensionBackgroundPagePatcher.backgroundPageFilename)
        XCTAssertNil(background["service_worker"])

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        XCTAssertFalse(backgroundPage.contains("type="), backgroundPage)
        XCTAssertTrue(backgroundPage.contains("src=\"/worker.js\""), backgroundPage)
    }

    func testWhenManifestIsPatchedTwice_ThenSecondRunChangesNothing() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "background/background.js",
                "type": "module"
            }
        }
        """)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let patchedManifest = try Data(contentsOf: manifestURL(in: extensionDirectory))
        let patchedPage = try Data(contentsOf: backgroundPageURL(in: extensionDirectory))

        XCTAssertFalse(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        XCTAssertEqual(try Data(contentsOf: manifestURL(in: extensionDirectory)), patchedManifest)
        XCTAssertEqual(try Data(contentsOf: backgroundPageURL(in: extensionDirectory)), patchedPage)
    }

    // MARK: - importScripts Shim And Webpack Chunks

    func testWhenClassicWorkerHasChunkFiles_ThenShimAndChunksArePreloadedInChunkIdOrder() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "background.js"
            }
        }
        """)
        try writeFile(named: "719.background.js", in: extensionDirectory)
        try writeFile(named: "12.background.js", in: extensionDirectory)
        try writeFile(named: "719.background.js.map", in: extensionDirectory)
        try writeFile(named: "vendor.js", in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)",
                             "/12.background.js",
                             "/719.background.js",
                             "/background.js"],
                            appearInOrderIn: backgroundPage)
        XCTAssertFalse(backgroundPage.contains("719.background.js.map"), backgroundPage)
        XCTAssertFalse(backgroundPage.contains("vendor.js"), backgroundPage)

        XCTAssertEqual(try loadImportScriptsShim(in: extensionDirectory), WebExtensionImportScriptsShim.source)
    }

    func testWhenClassicWorkerHasNoChunkFiles_ThenShimIsStillPreloaded() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "background.js"
            }
        }
        """)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)",
                             "/background.js"],
                            appearInOrderIn: backgroundPage)
        XCTAssertEqual(backgroundPage.components(separatedBy: "<script").count - 1, 2, backgroundPage)
        XCTAssertEqual(try loadImportScriptsShim(in: extensionDirectory), WebExtensionImportScriptsShim.source)
    }

    func testWhenWorkerIsAModule_ThenNeitherShimNorChunksArePreloaded() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "background.js",
                "type": "module"
            }
        }
        """)
        try writeFile(named: "719.background.js", in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        XCTAssertFalse(backgroundPage.contains(WebExtensionImportScriptsShim.filename), backgroundPage)
        XCTAssertFalse(backgroundPage.contains("719.background.js"), backgroundPage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: importScriptsShimURL(in: extensionDirectory).path))
    }

    func testWhenWorkerIsInASubdirectory_ThenChunksArePreloadedFromThatSubdirectory() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "background/worker.js"
            }
        }
        """)
        let workerDirectory = extensionDirectory.appendingPathComponent("background")
        try FileManager.default.createDirectory(at: workerDirectory, withIntermediateDirectories: true)
        try writeFile(named: "3.worker.js", in: workerDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)",
                             "/background/3.worker.js",
                             "/background/worker.js"],
                            appearInOrderIn: backgroundPage)

        // The shim lives next to the manifest, not next to the worker.
        XCTAssertEqual(try loadImportScriptsShim(in: extensionDirectory), WebExtensionImportScriptsShim.source)
    }

    // Proton Pass names its chunks `chunk.<name>.js` and its password generator needs one of them.
    func testWhenClassicWorkerHasNamedWebpackChunks_ThenTheyArePreloadedAfterNumberedChunksInNameOrder() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "background.js"
            }
        }
        """)
        try writeFiles([
            "background.js": "(()=>{var e={};(l=globalThis.webpackChunkapp=globalThis.webpackChunkapp||[]).push.bind(l)})();",
            "719.background.js": "// 719.background.js",
            "chunk.pass-core.main.js": #""use strict";(globalThis.webpackChunkapp=globalThis.webpackChunkapp||[]).push([["pass-core.main"],{1(e){}}]);"#,
            "chunk.zip.js": "/*! For license information please see LICENSES.txt */\n(globalThis.webpackChunkapp=globalThis.webpackChunkapp||[]).push([[\"zip\"],{}]);",
            // Proton Pass 1.45.0 checks the global with `Array.isArray` instead of `||`.
            "chunk.pass-ui.js": #""use strict";(Array.isArray(globalThis.webpackChunkapp)?globalThis.webpackChunkapp:globalThis.webpackChunkapp=[]).push([["pass-ui"],{2(e){}}]);"#,
            "vendor.js": "// Built by webpack\n'use strict';\n(self[\"webpackChunk_app\"] = self[\"webpackChunk_app\"] || []).push([[42], {}]);",
            // A worker entry: a webpack runtime, not a chunk.
            "chunk.crypto-worker.js": #"(()=>{"use strict";var e={};(l=globalThis.webpackChunkapp=globalThis.webpackChunkapp||[]).push.bind(l)})();"#,
            "notes.js": "var list = []; list.push(['webpackChunk']);",
            "chunk.zip.js.map": #"(globalThis.webpackChunkapp=globalThis.webpackChunkapp||[]).push([["map"],{}]);"#
        ], in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)",
                             "/719.background.js",
                             "/chunk.pass-core.main.js",
                             "/chunk.pass-ui.js",
                             "/chunk.zip.js",
                             "/vendor.js",
                             "/background.js"],
                            appearInOrderIn: backgroundPage)
        XCTAssertEqual(scriptTagCount(in: backgroundPage), 7, backgroundPage)
    }

    func testWhenANumberedChunkIsAlsoAWebpackChunk_ThenItIsPreloadedOnce() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "background": { "service_worker": "background.js" } }
        """)
        try writeFiles([
            "background.js": "1;",
            "12.background.js": "(self.webpackChunk_app=self.webpackChunk_app||[]).push([[12],{}]);",
            "chunk.a.js": "(self.webpackChunk_app=self.webpackChunk_app||[]).push([[\"a\"],{}]);"
        ], in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)", "/12.background.js", "/chunk.a.js", "/background.js"],
                            appearInOrderIn: backgroundPage)
        XCTAssertEqual(backgroundPage.components(separatedBy: "12.background.js").count - 1, 1, backgroundPage)
        XCTAssertEqual(scriptTagCount(in: backgroundPage), 4, backgroundPage)
    }

    func testWhenNamedWebpackChunksAreInSubdirectories_ThenOnlyThoseNextToTheWorkerArePreloaded() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "background": { "service_worker": "background/worker.js" } }
        """)
        let chunk = "(globalThis.webpackChunkapp=globalThis.webpackChunkapp||[]).push([[\"x\"],{}]);"
        try writeFiles(["chunk.root.js": chunk], in: extensionDirectory)
        try writeFiles(["worker.js": "1;", "chunk.next-to-worker.js": chunk],
                       in: extensionDirectory.appendingPathComponent("background"))
        try writeFiles(["de-json.js": chunk], in: extensionDirectory.appendingPathComponent("background/chunk.locales"))

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)",
                             "/background/chunk.next-to-worker.js",
                             "/background/worker.js"],
                            appearInOrderIn: backgroundPage)
        XCTAssertEqual(scriptTagCount(in: backgroundPage), 3, backgroundPage)
    }

    func testWhenNamedWebpackChunksArePatchedTwice_ThenSecondRunChangesNothing() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "background": { "service_worker": "background.js" } }
        """)
        try writeFiles(["background.js": "1;",
                        "chunk.a.js": "(self.webpackChunk_app=self.webpackChunk_app||[]).push([[\"a\"],{}]);"],
                       in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))
        let patchedManifest = try Data(contentsOf: manifestURL(in: extensionDirectory))
        let patchedPage = try Data(contentsOf: backgroundPageURL(in: extensionDirectory))

        XCTAssertFalse(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        XCTAssertEqual(try Data(contentsOf: manifestURL(in: extensionDirectory)), patchedManifest)
        XCTAssertEqual(try Data(contentsOf: backgroundPageURL(in: extensionDirectory)), patchedPage)
    }

    // Copies made by earlier releases are rewritten only when the page changes, so a page without
    // forwarders must stay exactly what those releases generated.
    func testWhenClassicWorkerHasChunksAndNoForwarders_ThenThePageIsWhatEarlierReleasesGenerated() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "background": { "service_worker": "background.js" } }
        """)
        try writeFiles(["background.js": "importScripts('chunk.a.js');",
                        "12.background.js": "// 12",
                        "chunk.a.js": "(self.webpackChunk_app=self.webpackChunk_app||[]).push([[\"a\"],{}]);"],
                       in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        XCTAssertEqual(try loadBackgroundPage(in: extensionDirectory), """
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="utf-8">
            <title>Background</title>
        </head>
        <body>
            <script src="/ddg-import-scripts.js"></script>
            <script src="/12.background.js"></script>
            <script src="/chunk.a.js"></script>
            <script defer src="/background.js"></script>
        </body>
        </html>

        """)
    }

    // Dashlane's worker calls `importScripts("preload-async-chunks.js")`, which only loads chunks.
    func testWhenAFileOnlyImportsPreloadedChunks_ThenItIsListedAsAForwarderAndNotPreloaded() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "background": { "service_worker": "background-service-worker.js" } }
        """)
        try writeFiles([
            "background-service-worker.js": #"importScripts("preload-async-chunks.js");"#,
            "background-async-argon2.js": #"(globalThis.webpackChunk_d=globalThis.webpackChunk_d||[]).push([["715"],{}]);"#,
            "background-async-misc.js": #""use strict";(globalThis.webpackChunk_d=globalThis.webpackChunk_d||[]).push([["470"],{}]);"#,
            "preload-async-chunks.js": """
            try{importScripts("background-async-argon2.js","background-async-misc.js")}catch(c){for(var a of["background-async-argon2.js",\
            'background-async-misc.js'])try{importScripts(a)}catch(c){console.error("[preload-async-chunks] failed to preload "+a,c)}}
            """
        ], in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        XCTAssertTrue(backgroundPage.contains(
            #"<script src="/\#(WebExtensionImportScriptsShim.filename)" data-forwarders="/preload-async-chunks.js"></script>"#
        ), backgroundPage)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)",
                             "/background-async-argon2.js",
                             "/background-async-misc.js",
                             "/background-service-worker.js"],
                            appearInOrderIn: backgroundPage)
        XCTAssertFalse(backgroundPage.contains(#"src="/preload-async-chunks.js""#), backgroundPage)
        XCTAssertEqual(scriptTagCount(in: backgroundPage), 4, backgroundPage)
    }

    func testWhenAFileImportsSomethingThatIsNotAPreloadedChunk_ThenItIsNotAForwarder() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "background": { "service_worker": "background.js" } }
        """)
        try writeFiles([
            "background.js": "1;",
            "chunk.a.js": "(self.webpackChunk_app=self.webpackChunk_app||[]).push([[\"a\"],{}]);",
            "loads-other.js": "importScripts('chunk.a.js', 'other.js');",
            "other.js": "var other = 1;",
            "names-no-file.js": "importScripts(name);",
            "mentions-chunk-only.js": "var file = 'chunk.a.js';"
        ], in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        XCTAssertFalse(backgroundPage.contains("data-forwarders"), backgroundPage)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)", "/chunk.a.js", "/background.js"],
                            appearInOrderIn: backgroundPage)
        XCTAssertEqual(scriptTagCount(in: backgroundPage), 3, backgroundPage)
    }

    func testWhenAForwarderIsLargerThanTheReadLimit_ThenItIsNotAForwarder() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "background": { "service_worker": "background.js" } }
        """)
        try writeFiles([
            "background.js": "1;",
            "chunk.a.js": "(self.webpackChunk_app=self.webpackChunk_app||[]).push([[\"a\"],{}]);",
            "big.js": "importScripts('chunk.a.js');" + String(repeating: " ", count: 8192)
        ], in: extensionDirectory)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        XCTAssertFalse(try loadBackgroundPage(in: extensionDirectory).contains("data-forwarders"))
    }

    func testWhenWorkerIsInASubdirectory_ThenTheShimTagNamesTheWorkerAndItsForwardersFromThatSubdirectory() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "background": { "service_worker": "background/worker.js" } }
        """)
        try writeFiles([
            "worker.js": "importScripts('preload.js');",
            "chunk.a.js": "(self.webpackChunk_app=self.webpackChunk_app||[]).push([[\"a\"],{}]);",
            "preload.js": "importScripts('chunk.a.js');"
        ], in: extensionDirectory.appendingPathComponent("background"))

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let backgroundPage = try loadBackgroundPage(in: extensionDirectory)
        XCTAssertTrue(backgroundPage.contains(
            #"<script src="/\#(WebExtensionImportScriptsShim.filename)" data-worker="/background/worker.js" data-forwarders="/background/preload.js"></script>"#
        ), backgroundPage)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)", "/background/chunk.a.js", "/background/worker.js"],
                            appearInOrderIn: backgroundPage)
        XCTAssertEqual(scriptTagCount(in: backgroundPage), 3, backgroundPage)
    }

    // MARK: - Manifests Left Untouched

    func testWhenManifestDeclaresBackgroundScripts_ThenManifestIsUntouched() throws {
        try assertManifestIsUntouched("""
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "background/index.js",
                "scripts": ["background/index.js"],
                "persistent": false
            }
        }
        """)
    }

    func testWhenManifestDeclaresBackgroundPage_ThenManifestIsUntouched() throws {
        try assertManifestIsUntouched("""
        {
            "manifest_version": 3,
            "background": {
                "service_worker": "background/index.js",
                "page": "background/index.html"
            }
        }
        """)
    }

    func testWhenManifestIsADuckDuckGoExtensionWithServiceWorker_ThenManifestIsUntouched() throws {
        try assertManifestIsUntouched("""
        {
            "manifest_version": 3,
            "name": "Content Blocker",
            "browser_specific_settings": {
                "duckduckgo": { "id": "com.duckduckgo.content-blocker-extension" }
            },
            "background": {
                "service_worker": "background.js",
                "type": "module"
            }
        }
        """)
    }

    func testWhenManifestHasNoBackgroundKey_ThenManifestIsUntouched() throws {
        try assertManifestIsUntouched("""
        {
            "manifest_version": 3,
            "name": "Content Script Only"
        }
        """)
    }

    // MARK: - Loadable Copies

    private let serviceWorkerManifest = """
    { "manifest_version": 3, "name": "Copied", "version": "1.0", "background": { "service_worker": "background.js" } }
    """

    private let duckDuckGoManifest = """
    { "manifest_version": 3, "name": "Ours", "version": "1.0", "background": { "service_worker": "background.js" },
      "browser_specific_settings": { "duckduckgo": { "id": "com.duckduckgo.test" } } }
    """

    func testWhenArchiveDeclaresServiceWorker_ThenARewrittenCopyIsLoadedAndTheArchiveIsUntouched() throws {
        let archiveURL = try makeArchive(files: ["manifest.json": serviceWorkerManifest, "background.js": "1;"])
        let archiveData = try Data(contentsOf: archiveURL)

        let loadableURL = patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL))

        XCTAssertEqual(loadableURL.standardizedFileURL, loadableFolder(of: archiveURL).standardizedFileURL)
        XCTAssertEqual(try backgroundSection(in: loadableURL)["page"] as? String, WebExtensionBackgroundPagePatcher.backgroundPageFilename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: loadableURL.appendingPathComponent("background.js").path))
        XCTAssertEqual(try Data(contentsOf: archiveURL), archiveData)
    }

    func testWhenArchiveWrapsItsFilesInAFolder_ThenThatFolderOfTheCopyIsLoaded() throws {
        let archiveURL = try makeArchive(files: ["bitwarden/manifest.json": serviceWorkerManifest, "bitwarden/background.js": "1;"])

        let loadableURL = patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL))

        XCTAssertEqual(loadableURL.standardizedFileURL,
                       loadableFolder(of: archiveURL).appendingPathComponent("bitwarden").standardizedFileURL)
        XCTAssertEqual(try backgroundSection(in: loadableURL)["page"] as? String, WebExtensionBackgroundPagePatcher.backgroundPageFilename)
    }

    func testWhenFolderDeclaresServiceWorker_ThenARewrittenCopyIsLoadedAndTheFolderIsUntouched() throws {
        let installFolder = try makeInstallFolder()
        let extensionDirectory = installFolder.appendingPathComponent("extension")
        try writeFiles(["manifest.json": serviceWorkerManifest, "background.js": "1;"], in: extensionDirectory)

        let loadableURL = patcher.loadableExtensionURL(for: extensionDirectory, installFolder: installFolder)

        XCTAssertEqual(loadableURL.standardizedFileURL,
                       installFolder.appendingPathComponent(WebExtensionBackgroundPagePatcher.loadableFolderName).standardizedFileURL)
        XCTAssertEqual(try backgroundSection(in: loadableURL)["page"] as? String, WebExtensionBackgroundPagePatcher.backgroundPageFilename)
        XCTAssertEqual(try backgroundSection(in: extensionDirectory)["service_worker"] as? String, "background.js")
        XCTAssertFalse(FileManager.default.fileExists(atPath: backgroundPageURL(in: extensionDirectory).path))
    }

    func testWhenFolderIsTheInstallFolder_ThenTheCopyLeavesItselfOut() throws {
        let installFolder = try makeInstallFolder()
        try writeFiles(["manifest.json": serviceWorkerManifest, "background.js": "1;"], in: installFolder)

        let loadableURL = patcher.loadableExtensionURL(for: installFolder, installFolder: installFolder)
        _ = patcher.loadableExtensionURL(for: installFolder, installFolder: installFolder)

        let copiedItems = try FileManager.default.contentsOfDirectory(atPath: loadableURL.path)
        XCTAssertFalse(copiedItems.contains(WebExtensionBackgroundPagePatcher.loadableFolderName))
        XCTAssertEqual(try backgroundSection(in: installFolder)["service_worker"] as? String, "background.js")
    }

    func testWhenExtensionIsOneOfOurs_ThenItIsLoadedAsIs() throws {
        let archiveURL = try makeArchive(files: ["manifest.json": duckDuckGoManifest])

        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL)), archiveURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: loadableFolder(of: archiveURL).path))
    }

    func testWhenExtensionNeedsNoRewrite_ThenItIsLoadedAsIsAndAnOldCopyIsRemoved() throws {
        let archiveURL = try makeArchive(files: ["manifest.json": """
        { "manifest_version": 3, "name": "Page", "version": "1.0", "background": { "page": "background.html" } }
        """])
        try FileManager.default.createDirectory(at: loadableFolder(of: archiveURL), withIntermediateDirectories: true)

        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL)), archiveURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: loadableFolder(of: archiveURL).path))
    }

    func testWhenInstallationIsUnchanged_ThenTheCopyIsReused() throws {
        let archiveURL = try makeArchive(files: ["manifest.json": serviceWorkerManifest, "background.js": "1;"])
        let loadableURL = patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL))
        let markerURL = loadableURL.appendingPathComponent("marker")
        try Data().write(to: markerURL)

        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL)), loadableURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path))
    }

    func testWhenInstallationChanges_ThenItIsCopiedAgain() throws {
        let archiveURL = try makeArchive(files: ["manifest.json": serviceWorkerManifest, "background.js": "1;"])
        let loadableURL = patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL))
        let markerURL = loadableURL.appendingPathComponent("marker")
        try Data().write(to: markerURL)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: archiveURL.path)

        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL)), loadableURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: markerURL.path))
        XCTAssertEqual(try backgroundSection(in: loadableURL)["page"] as? String, WebExtensionBackgroundPagePatcher.backgroundPageFilename)
    }

    func testWhenTheCopyWasMadeBeforeAnOSUpgrade_ThenItIsCopiedAgainWithTheWasmPolicyOfThisOS() throws {
        let policy = "script-src 'self' 'wasm-unsafe-eval'; object-src 'self'"
        let manifest = """
        { "manifest_version": 3, "name": "Wasm", "version": "1.0", "background": { "service_worker": "background.js" },
          "content_security_policy": { "extension_pages": "\(policy)" } }
        """
        let archiveURL = try makeArchive(files: ["manifest.json": manifest, "background.js": "1;"])
        let folder = installFolder(of: archiveURL)
        let loadableURL = patcher.loadableExtensionURL(for: archiveURL, installFolder: folder)
        let markerURL = loadableURL.appendingPathComponent("marker")
        try Data().write(to: markerURL)

        // Restamp the copy as the other side of the macOS 26 boundary would have.
        var isPolicyPatchedOnThisOS = true
        if #available(macOS 26, iOS 26, *) { isPolicyPatchedOnThisOS = false }
        let sourceDate = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: archiveURL.path)[.modificationDate] as? Date)
        let otherOSStamp = "\(sourceDate.timeIntervalSinceReferenceDate)" + (isPolicyPatchedOnThisOS ? "" : "-wasm-pre-26-fix")
        try otherOSStamp.write(to: loadableURL.appendingPathComponent(".ddg-source-date"), atomically: true, encoding: .utf8)

        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: folder), loadableURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: markerURL.path))
        let policies = try XCTUnwrap(loadManifest(in: loadableURL)["content_security_policy"] as? [String: Any])
        let patchedPolicy = "object-src 'self'; script-src-elem 'self'; script-src-attr 'self'; worker-src 'self'"
        XCTAssertEqual(policies["extension_pages"] as? String, isPolicyPatchedOnThisOS ? patchedPolicy : policy)

        // The new copy is then reused.
        try Data().write(to: markerURL)
        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: folder), loadableURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path))
    }

    @available(macOS 15.4, iOS 18.4, *)
    func testWhenAFolderInstallHasACopy_ThenTheInstallationIsStillResolved() throws {
        let installFolder = try makeInstallFolder()
        let extensionDirectory = installFolder.appendingPathComponent("extension")
        try writeFiles(["manifest.json": serviceWorkerManifest, "background.js": "1;"], in: extensionDirectory)
        _ = patcher.loadableExtensionURL(for: extensionDirectory, installFolder: installFolder)
        let storage = ExtensionsDirectoryStorage(extensionsDirectory: installFolder.deletingLastPathComponent())

        let resolvedURL = storage.resolveInstalledExtension(identifier: installFolder.lastPathComponent)

        XCTAssertEqual(resolvedURL?.standardizedFileURL, extensionDirectory.standardizedFileURL)
    }

    func testWhenAnInstallationHasAWorkerWrapper_ThenTheCopyIsRebuiltAsABackgroundPage() throws {
        for isArchive in [false, true] {
            for isModule in [false, true] {
                let manifest = """
                { "manifest_version": 3, "name": "Installed Extension", "version": "1.0",
                  "background": { "service_worker": "background.js"\(isModule ? ", \"type\": \"module\"" : "") } }
                """
                let installedURL: URL
                let sourceURL: URL
                if isArchive {
                    installedURL = try makeArchive(files: ["manifest.json": manifest, "background.js": "1;"])
                    sourceURL = installedURL
                } else {
                    installedURL = try makeExtensionDirectory(manifest: manifest)
                    try writeFile(named: "background.js", in: installedURL)
                    sourceURL = manifestURL(in: installedURL)
                }
                let installFolder = isArchive ? installFolder(of: installedURL) : installedURL
                let loadableURL = installFolder.appendingPathComponent(WebExtensionBackgroundPagePatcher.loadableFolderName, isDirectory: true)
                try writeFiles([
                    "manifest.json": """
                    { "manifest_version": 3, "background": { "service_worker": "ddg-service-worker.js" } }
                    """,
                    "ddg-service-worker.js": "importScripts('/background.js');",
                    "ddg-worker-port-probe.js": "// obsolete worker diagnostics"
                ], in: loadableURL)
                let sourceDate = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: sourceURL.path)[.modificationDate] as? Date)
                let workerStamp = "\(sourceDate.timeIntervalSinceReferenceDate)-service-worker-compatibility-v1-port-probe-v3"
                try workerStamp.write(to: loadableURL.appendingPathComponent(".ddg-source-date"), atomically: true, encoding: .utf8)
                let originalManifest = try Data(contentsOf: sourceURL)

                XCTAssertEqual(patcher.loadableExtensionURL(for: installedURL, installFolder: installFolder), loadableURL)

                let background = try backgroundSection(in: loadableURL)
                XCTAssertEqual(background["page"] as? String, WebExtensionBackgroundPagePatcher.backgroundPageFilename)
                XCTAssertNil(background["service_worker"])
                XCTAssertNil(background["type"])
                XCTAssertEqual(try loadManifest(in: loadableURL)["manifest_version"] as? Int, 3)
                let page = try loadBackgroundPage(in: loadableURL)
                XCTAssertTrue(page.contains("src=\"/background.js\""))
                XCTAssertEqual(page.contains("type=\"module\""), isModule)
                XCTAssertFalse(FileManager.default.fileExists(atPath: loadableURL.appendingPathComponent("ddg-service-worker.js").path))
                XCTAssertFalse(FileManager.default.fileExists(atPath: loadableURL.appendingPathComponent("ddg-worker-port-probe.js").path))
                XCTAssertEqual(try Data(contentsOf: sourceURL), originalManifest)
                XCTAssertEqual(patcher.loadableExtensionURL(for: installedURL, installFolder: installFolder), loadableURL)
                XCTAssertEqual(try backgroundSection(in: loadableURL)["page"] as? String,
                               WebExtensionBackgroundPagePatcher.backgroundPageFilename)
            }
        }
    }

    // MARK: - Content Script Polyfill

    private let polyfillFilename = WebExtensionContentScriptPolyfill.filename

    func testWhenContentScriptsRunInTheIsolatedWorld_ThenThePolyfillIsWrittenAndListedFirst() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "content_scripts": [
                { "matches": ["https://*/*"], "js": ["orchestrator.js"], "css": ["style.css"], "all_frames": true },
                { "matches": ["https://*/*"], "js": ["a.js", "b.js"], "world": "ISOLATED" }
            ]
        }
        """)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let contentScripts = try contentScripts(in: extensionDirectory)
        XCTAssertEqual(contentScripts[0]["js"] as? [String], [polyfillFilename, "orchestrator.js"])
        XCTAssertEqual(contentScripts[0]["css"] as? [String], ["style.css"])
        XCTAssertEqual(contentScripts[0]["all_frames"] as? Bool, true)
        XCTAssertEqual(contentScripts[1]["js"] as? [String], [polyfillFilename, "a.js", "b.js"])
        XCTAssertEqual(try loadPolyfill(in: extensionDirectory), WebExtensionContentScriptPolyfill.source)
    }

    func testWhenContentScriptsRunInTheMainWorld_ThenTheyAreUntouched() throws {
        try assertManifestIsUntouched("""
        {
            "manifest_version": 3,
            "content_scripts": [{ "matches": ["https://*/*"], "js": ["elements.js"], "world": "MAIN" }]
        }
        """)
    }

    func testWhenContentScriptsHaveNoScripts_ThenTheyAreUntouched() throws {
        try assertManifestIsUntouched("""
        {
            "manifest_version": 3,
            "content_scripts": [
                { "matches": ["https://*/*"], "css": ["style.css"] },
                { "matches": ["https://*/*"], "js": [] }
            ]
        }
        """)
    }

    func testWhenOnlySomeContentScriptsRunInTheIsolatedWorld_ThenOnlyThoseGetThePolyfill() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "content_scripts": [
                { "matches": ["https://*/*"], "js": ["elements.js"], "world": "MAIN" },
                { "matches": ["https://*/*"], "css": ["style.css"] },
                { "matches": ["https://*/*"], "js": ["orchestrator.js"] }
            ]
        }
        """)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        let contentScripts = try contentScripts(in: extensionDirectory)
        XCTAssertEqual(contentScripts[0]["js"] as? [String], ["elements.js"])
        XCTAssertNil(contentScripts[1]["js"])
        XCTAssertEqual(contentScripts[2]["js"] as? [String], [polyfillFilename, "orchestrator.js"])
    }

    func testWhenContentScriptsArePatchedTwice_ThenThePolyfillIsListedOnce() throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: """
        {
            "manifest_version": 3,
            "background": { "service_worker": "background.js" },
            "content_scripts": [{ "matches": ["https://*/*"], "js": ["orchestrator.js"] }]
        }
        """)

        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))
        let patchedManifest = try Data(contentsOf: manifestURL(in: extensionDirectory))

        XCTAssertFalse(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory))

        XCTAssertEqual(try Data(contentsOf: manifestURL(in: extensionDirectory)), patchedManifest)
        XCTAssertEqual(try contentScripts(in: extensionDirectory)[0]["js"] as? [String], [polyfillFilename, "orchestrator.js"])
    }

    func testWhenADuckDuckGoExtensionHasContentScripts_ThenItIsUntouched() throws {
        let manifest = """
        { "manifest_version": 3, "name": "Ours", "version": "1.0",
          "browser_specific_settings": { "duckduckgo": { "id": "com.duckduckgo.test" } },
          "content_scripts": [{ "matches": ["https://*/*"], "js": ["content.js"] }] }
        """
        try assertManifestIsUntouched(manifest)

        let archiveURL = try makeArchive(files: ["manifest.json": manifest, "content.js": "1;"])
        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL)), archiveURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: loadableFolder(of: archiveURL).path))
    }

    func testWhenAnExtensionWithABackgroundPageHasContentScripts_ThenACopyWithThePolyfillIsLoaded() throws {
        let archiveURL = try makeArchive(files: [
            "manifest.json": """
            { "manifest_version": 3, "name": "Content", "version": "1.0", "background": { "page": "background.html" },
              "content_scripts": [{ "matches": ["https://*/*"], "js": ["orchestrator.js"] }] }
            """,
            "orchestrator.js": "1;"
        ])
        let archiveData = try Data(contentsOf: archiveURL)

        let loadableURL = patcher.loadableExtensionURL(for: archiveURL, installFolder: installFolder(of: archiveURL))

        XCTAssertEqual(loadableURL.standardizedFileURL, loadableFolder(of: archiveURL).standardizedFileURL)
        XCTAssertEqual(try contentScripts(in: loadableURL)[0]["js"] as? [String], [polyfillFilename, "orchestrator.js"])
        XCTAssertEqual(try loadPolyfill(in: loadableURL), WebExtensionContentScriptPolyfill.source)
        XCTAssertEqual(try backgroundSection(in: loadableURL)["page"] as? String, "background.html")
        XCTAssertEqual(try Data(contentsOf: archiveURL), archiveData)
    }

    func testWhenACopyWasMadeWithoutThePolyfill_ThenTheReusedCopyGetsIt() throws {
        let archiveURL = try makeArchive(files: [
            "manifest.json": """
            { "manifest_version": 3, "name": "Content", "version": "1.0", "background": { "service_worker": "background.js" },
              "content_scripts": [{ "matches": ["https://*/*"], "js": ["orchestrator.js"] }] }
            """,
            "background.js": "1;",
            "orchestrator.js": "1;"
        ])
        let folder = installFolder(of: archiveURL)
        let loadableURL = loadableFolder(of: archiveURL)

        // What a release without the polyfill left behind: the background rewritten, the content scripts not.
        try writeFiles([
            "manifest.json": """
            { "manifest_version": 3, "name": "Content", "version": "1.0", "background": { "page": "ddg-background-page.html" },
              "content_scripts": [{ "matches": ["https://*/*"], "js": ["orchestrator.js"] }] }
            """,
            WebExtensionBackgroundPagePatcher.backgroundPageFilename: "<script defer src=\"/background.js\"></script>",
            "background.js": "1;",
            "orchestrator.js": "1;"
        ], in: loadableURL)
        let sourceDate = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: archiveURL.path)[.modificationDate] as? Date)
        try "\(sourceDate.timeIntervalSinceReferenceDate)".write(to: loadableURL.appendingPathComponent(".ddg-source-date"),
                                                                 atomically: true, encoding: .utf8)

        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: folder).standardizedFileURL,
                       loadableURL.standardizedFileURL)

        XCTAssertEqual(try contentScripts(in: loadableURL)[0]["js"] as? [String], [polyfillFilename, "orchestrator.js"])
        XCTAssertEqual(try loadPolyfill(in: loadableURL), WebExtensionContentScriptPolyfill.source)
        XCTAssertEqual(try backgroundSection(in: loadableURL)["page"] as? String, WebExtensionBackgroundPagePatcher.backgroundPageFilename)
    }

    func testWhenAReusedCopysBackgroundPageLacksNamedChunks_ThenItGetsThemAndTheCurrentShim() throws {
        let manifest = """
        { "manifest_version": 3, "name": "Named Chunks", "version": "1.0", "background": { "service_worker": "background.js" } }
        """
        let chunk = #"(globalThis.webpackChunkapp=globalThis.webpackChunkapp||[]).push([["pass-core.main"],{}]);"#
        let archiveURL = try makeArchive(files: ["manifest.json": manifest, "background.js": "1;", "chunk.pass-core.main.js": chunk])
        let folder = installFolder(of: archiveURL)
        let loadableURL = loadableFolder(of: archiveURL)

        // What a release that only preloaded numbered chunks left behind.
        let fresh = try makeExtensionDirectory(manifest: manifest)
        try writeFiles(["background.js": "1;", "chunk.pass-core.main.js": chunk], in: fresh)
        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: fresh))
        let currentManifest = try Data(contentsOf: manifestURL(in: fresh))
        try writeFiles([
            "manifest.json": try XCTUnwrap(String(bytes: currentManifest, encoding: .utf8)),
            WebExtensionBackgroundPagePatcher.backgroundPageFilename: """
            <script src="/\(WebExtensionImportScriptsShim.filename)"></script>
            <script defer src="/background.js"></script>
            """,
            WebExtensionImportScriptsShim.filename: "// an older shim",
            "background.js": "1;",
            "chunk.pass-core.main.js": chunk
        ], in: loadableURL)
        let sourceDate = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: archiveURL.path)[.modificationDate] as? Date)
        try "\(sourceDate.timeIntervalSinceReferenceDate)".write(to: loadableURL.appendingPathComponent(".ddg-source-date"),
                                                                 atomically: true, encoding: .utf8)
        let markerURL = loadableURL.appendingPathComponent("marker")
        try Data().write(to: markerURL)

        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: folder).standardizedFileURL,
                       loadableURL.standardizedFileURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path), "The copy is reused, not made again")
        let page = try loadBackgroundPage(in: loadableURL)
        assertScriptSources(["/\(WebExtensionImportScriptsShim.filename)", "/chunk.pass-core.main.js", "/background.js"],
                            appearInOrderIn: page)
        XCTAssertEqual(try loadImportScriptsShim(in: loadableURL), WebExtensionImportScriptsShim.source)
        XCTAssertEqual(try Data(contentsOf: manifestURL(in: loadableURL)), currentManifest)

        // Loading it again writes nothing.
        let pastDate = Date(timeIntervalSinceNow: -3600)
        let writtenFiles = [manifestURL(in: loadableURL), backgroundPageURL(in: loadableURL), importScriptsShimURL(in: loadableURL)]
        for url in writtenFiles {
            try FileManager.default.setAttributes([.modificationDate: pastDate], ofItemAtPath: url.path)
        }
        let pageBytes = try Data(contentsOf: backgroundPageURL(in: loadableURL))

        XCTAssertEqual(patcher.loadableExtensionURL(for: archiveURL, installFolder: folder).standardizedFileURL,
                       loadableURL.standardizedFileURL)

        XCTAssertEqual(try Data(contentsOf: backgroundPageURL(in: loadableURL)), pageBytes)
        XCTAssertEqual(try Data(contentsOf: manifestURL(in: loadableURL)), currentManifest)
        for url in writtenFiles {
            let date = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
            XCTAssertEqual(date.timeIntervalSince1970, pastDate.timeIntervalSince1970, accuracy: 1, "\(url.lastPathComponent) was rewritten")
        }
    }

    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func testClassicBackgroundPageImportsScriptsAndConstructsAWebSocket() async throws {
        try await assertBackgroundPageSupportsWebSockets(isModule: false)
    }

    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    func testModuleBackgroundPageImportsScriptsAndConstructsAWebSocket() async throws {
        try await assertBackgroundPageSupportsWebSockets(isModule: true)
    }

    // MARK: - Helpers

    @available(macOS 15.4, iOS 18.4, *)
    @MainActor
    private func assertBackgroundPageSupportsWebSockets(isModule: Bool) async throws {
        let directory = try makeExtensionDirectory(manifest: """
        { "manifest_version": 3, "name": "Background Page Test", "version": "1.0",
          "permissions": ["nativeMessaging"],
          "background": { "service_worker": "background.js"\(isModule ? ", \"type\": \"module\"" : "") } }
        """)
        let importLine = isModule ? "import './123.background.js';\n" : "importScripts('123.background.js');\n"
        try writeFiles([
            "123.background.js": "globalThis.backgroundImported = true;",
            "background.js": importLine + """
            (async function() {
                const api = globalThis.chrome || globalThis.browser;
                const socket = new WebSocket("wss://127.0.0.1:65534");
                const report = {
                    document: typeof document,
                    imported: globalThis.backgroundImported === true,
                    readyState: socket.readyState
                };
                socket.close();
                await api.runtime.sendNativeMessage("background.page.test", report);
            })();
            """
        ], in: directory)
        XCTAssertTrue(patcher.patchIfNeeded(installedExtensionURL: directory))
        let bundle = try await WKWebExtension.makeCopyingErrors(at: directory)
        let context = WKWebExtensionContext(for: bundle)
        context.setPermissionStatus(.grantedExplicitly, for: .nativeMessaging)
        let constructed = expectation(description: "Background page executes after WebSocket construction")
        let delegate = BackgroundPageTestDelegate { message in
            let report = message as? [String: Any]
            XCTAssertEqual(report?["document"] as? String, "object")
            XCTAssertEqual(report?["imported"] as? Bool, true)
            XCTAssertEqual(report?["readyState"] as? Int, 0)
            constructed.fulfill()
        }
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        controller.delegate = delegate
        try controller.loadCopyingErrors(context)
        defer { try? controller.unloadCopyingErrors(context) }
        await fulfillment(of: [constructed], timeout: 10)
        withExtendedLifetime(delegate) {}
    }

    private func assertManifestIsUntouched(_ manifest: String,
                                           file: StaticString = #filePath,
                                           line: UInt = #line) throws {
        let extensionDirectory = try makeExtensionDirectory(manifest: manifest)
        let originalManifest = try Data(contentsOf: manifestURL(in: extensionDirectory))

        XCTAssertFalse(patcher.patchIfNeeded(installedExtensionURL: extensionDirectory), file: file, line: line)

        XCTAssertEqual(try Data(contentsOf: manifestURL(in: extensionDirectory)),
                       originalManifest,
                       file: file,
                       line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backgroundPageURL(in: extensionDirectory).path),
                       file: file,
                       line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: importScriptsShimURL(in: extensionDirectory).path),
                       file: file,
                       line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: polyfillURL(in: extensionDirectory).path),
                       file: file,
                       line: line)
    }

    /// Asserts that `<script src="…">` tags for `sources` appear in the page, in the given order.
    private func assertScriptSources(_ sources: [String],
                                     appearInOrderIn backgroundPage: String,
                                     file: StaticString = #filePath,
                                     line: UInt = #line) {
        var searchStart = backgroundPage.startIndex
        for source in sources {
            guard let range = backgroundPage.range(of: "src=\"\(source)\"", range: searchStart..<backgroundPage.endIndex) else {
                XCTFail("Expected 'src=\"\(source)\"' after position \(backgroundPage.distance(from: backgroundPage.startIndex, to: searchStart)) in:\n\(backgroundPage)",
                        file: file,
                        line: line)
                return
            }
            searchStart = range.upperBound
        }
    }

    private func scriptTagCount(in backgroundPage: String) -> Int {
        backgroundPage.components(separatedBy: "<script").count - 1
    }

    private func makeInstallFolder() throws -> URL {
        let installFolder = temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: installFolder, withIntermediateDirectories: true)
        return installFolder
    }

    private func writeFiles(_ files: [String: String], in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, contents) in files {
            try Data(contents.utf8).write(to: directory.appendingPathComponent(name))
        }
    }

    /// An archive in its own install folder, like the ones the Chrome Web Store flow stores.
    private func makeArchive(files: [String: String]) throws -> URL {
        let archiveURL = try makeInstallFolder().appendingPathComponent("extension.zip")
        let archive = try Archive(url: archiveURL, accessMode: .create)
        for (path, contents) in files.sorted(by: { $0.key < $1.key }) {
            let data = Data(contents.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return archiveURL
    }

    private func installFolder(of archiveURL: URL) -> URL {
        archiveURL.deletingLastPathComponent()
    }

    private func loadableFolder(of archiveURL: URL) -> URL {
        installFolder(of: archiveURL).appendingPathComponent(WebExtensionBackgroundPagePatcher.loadableFolderName)
    }

    private func makeExtensionDirectory(manifest: String) throws -> URL {
        let directory = temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(manifest: manifest, to: directory)
        return directory
    }

    private func write(manifest: String, to directory: URL) throws {
        try manifest.write(to: directory.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
    }

    private func writeFile(named filename: String, in directory: URL) throws {
        try "// \(filename)".write(to: directory.appendingPathComponent(filename), atomically: true, encoding: .utf8)
    }

    private func manifestURL(in directory: URL) -> URL {
        directory.appendingPathComponent("manifest.json")
    }

    private func backgroundPageURL(in directory: URL) -> URL {
        directory.appendingPathComponent(WebExtensionBackgroundPagePatcher.backgroundPageFilename)
    }

    private func loadManifest(in directory: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: manifestURL(in: directory))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func backgroundSection(in directory: URL) throws -> [String: Any] {
        try XCTUnwrap(try loadManifest(in: directory)["background"] as? [String: Any])
    }

    private func loadBackgroundPage(in directory: URL) throws -> String {
        try String(contentsOf: backgroundPageURL(in: directory), encoding: .utf8)
    }

    private func importScriptsShimURL(in directory: URL) -> URL {
        directory.appendingPathComponent(WebExtensionImportScriptsShim.filename)
    }

    private func loadImportScriptsShim(in directory: URL) throws -> String {
        try String(contentsOf: importScriptsShimURL(in: directory), encoding: .utf8)
    }

    private func contentScripts(in directory: URL) throws -> [[String: Any]] {
        try XCTUnwrap(try loadManifest(in: directory)["content_scripts"] as? [[String: Any]])
    }

    private func polyfillURL(in directory: URL) -> URL {
        directory.appendingPathComponent(WebExtensionContentScriptPolyfill.filename)
    }

    private func loadPolyfill(in directory: URL) throws -> String {
        try String(contentsOf: polyfillURL(in: directory), encoding: .utf8)
    }
}

@available(macOS 15.4, iOS 18.4, *)
@MainActor
private final class BackgroundPageTestDelegate: NSObject, WKWebExtensionControllerDelegate {
    let receive: (Any) -> Void

    init(receive: @escaping (Any) -> Void) {
        self.receive = receive
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                sendMessage message: Any,
                                toApplicationWithIdentifier applicationIdentifier: String?,
                                for extensionContext: WKWebExtensionContext) async throws -> Any? {
        receive(message)
        return nil
    }
}

/// The default storage behavior over a given extensions directory.
@available(macOS 15.4, iOS 18.4, *)
private final class ExtensionsDirectoryStorage: WebExtensionStorageProviding {
    let fileManager = FileManager.default
    let extensionsDirectory: URL

    init(extensionsDirectory: URL) {
        self.extensionsDirectory = extensionsDirectory
    }
}
