//
//  WebExtensionBackgroundPagePatcher.swift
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
import os.log
import ZIPFoundation

/// Makes Chrome extensions start their background script and run their content scripts in WebKit.
///
/// Chrome's Manifest V3 extensions run their background code in a service worker
/// (`"background": { "service_worker": "background.js" }`). In WebKit, if that script throws
/// while starting, for example because it calls a Chrome API WebKit doesn't have, the whole
/// background is discarded and the extension doesn't work.
///
/// A background page doesn't have that problem: when its script throws, the page stays loaded.
/// So when a third-party extension loads, this rewrites the manifest of a copy of it to load the same
/// script from a generated page, `ddg-background-page.html`.
///
/// Content scripts in the isolated world get `WebExtensionContentScriptPolyfill` listed first, for
/// the Chrome functions WebKit lacks there and to keep the world's `chrome` and `browser` globals
/// on WebKit's namespace, which runtime messages to the world depend on.
///
/// It leaves the manifest unchanged when:
/// - the extension is one of ours (its manifest has `browser_specific_settings.duckduckgo`);
/// - the background is not just a service worker (it already uses `scripts` or `page`), and no
///   content script loads scripts in the isolated world.
///
/// Running it twice is harmless: after the first run there is no service worker left to rewrite,
/// and every content script that needs the polyfill already lists it.
///
/// The installation itself is never changed: the rewrite applies to a copy that WebKit loads instead
/// (see `loadableExtensionURL(for:installFolder:)`). That also covers extensions installed as a ZIP.
/// Each load patches the copy again from the installation's manifest and writes only the files whose
/// content changes, so a copy made by an earlier release gets the current page, shim and polyfill.
///
/// Some service workers load extra files with `importScripts`, which pages don't have. For those,
/// the page first loads `WebExtensionImportScriptsShim` and the webpack chunks next to the worker
/// (see `workerScripts(forWorkerAt:in:)`), then the extension's script. Files next to the worker that
/// only forward to those chunks, like Dashlane's `preload-async-chunks.js`, are listed on the shim's
/// tag instead of being loaded, so the shim can serve the worker's `importScripts` call for them.
struct WebExtensionBackgroundPagePatcher {

    /// Name of the generated background page, written next to `manifest.json`.
    static let backgroundPageFilename = "ddg-background-page.html"

    private static let manifestFilename = "manifest.json"

    /// Name of the folder, inside the extension's install folder, holding the rewritten copy WebKit loads.
    static let loadableFolderName = "loadable"

    /// File in the loadable folder recording the modification date of the installation it was copied from.
    private static let sourceDateFilename = ".ddg-source-date"

    private enum ManifestKey {
        static let background = "background"
        static let serviceWorker = "service_worker"
        static let scripts = "scripts"
        static let page = "page"
        static let type = "type"
        static let moduleType = "module"
        static let manifestVersion = "manifest_version"
        static let contentSecurityPolicy = "content_security_policy"
        static let extensionPages = "extension_pages"
        static let contentScripts = "content_scripts"
        static let js = "js"
        static let world = "world"
        static let mainWorld = "MAIN"
    }

    private let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    /// Returns the URL WebKit should load the installed extension from.
    ///
    /// The installation itself is never changed. When a third-party extension's manifest must be
    /// rewritten, its files — from a ZIP or a folder — are copied into `loadableFolderName` inside
    /// `installFolder`, the copy is rewritten, and WebKit loads the copy. The copy is reused until the
    /// installation changes, removed when no rewrite is needed, and removed with the install folder on
    /// uninstall. Any failure loads the installation as it is.
    /// - Parameters:
    ///   - installedExtensionURL: The installed ZIP or folder, as `WebExtensionStorageProviding.resolveInstalledExtension` resolved it.
    ///   - installFolder: The extension's own folder in the extensions directory, which holds the installation.
    func loadableExtensionURL(for installedExtensionURL: URL, installFolder: URL) -> URL {
        let loadableURL = installFolder.appendingPathComponent(Self.loadableFolderName, isDirectory: true)
        let isArchive = installedExtensionURL.pathExtension.lowercased() == "zip"

        do {
            guard let manifest = try isArchive ? Self.manifest(inArchiveAt: installedExtensionURL) : manifest(inDirectory: installedExtensionURL),
                  !declaresDuckDuckGoSettings(inManifest: manifest),
                  Self.hasServiceWorkerOnlyBackground(manifest)
                    || Self.patchedWasmPolicy(in: manifest) != nil
                    || Self.hasContentScriptsNeedingPolyfill(manifest) else {
                if fileManager.fileExists(atPath: loadableURL.path) {
                    try fileManager.removeItem(at: loadableURL)
                }
                return installedExtensionURL
            }

            // The Wasm patch depends on the OS, so a copy made before an OS upgrade must not be reused after it.
            let stampSuffix = Self.patchedWasmPolicy(in: manifest) != nil ? "-wasm-pre-26-fix" : ""
            try copyIfNeeded(installedExtensionURL, isArchive: isArchive, stampSuffix: stampSuffix, to: loadableURL)
            guard let extensionDirectory = extensionDirectory(in: loadableURL) else {
                return installedExtensionURL
            }

            // The copy is patched from the installation's manifest, not its own, so a reused copy gets
            // what this version of the patcher generates. Files that would not change are not written.
            try patch(manifest, into: extensionDirectory)
            return extensionDirectory
        } catch {
            Logger.webExtensions.error("❌ Failed to prepare \(installedExtensionURL.path) for its manifest rewrite: \(error.localizedDescription)")
            return installedExtensionURL
        }
    }

    /// Copies the installation into `loadableURL`, unless it already holds this version of it. A ZIP is
    /// unpacked; a folder is copied without the loadable folder itself, which sits inside a flat install.
    private func copyIfNeeded(_ installedExtensionURL: URL, isArchive: Bool, stampSuffix: String, to loadableURL: URL) throws {
        // Read from disk each time: `URL` resource values are cached and would miss an update. A folder
        // install changes with its manifest.
        let sourceURL = isArchive ? installedExtensionURL : installedExtensionURL.appendingPathComponent(Self.manifestFilename)
        let sourceDate = try fileManager.attributesOfItem(atPath: sourceURL.path)[.modificationDate] as? Date
        let dateStamp = (sourceDate.map { String($0.timeIntervalSinceReferenceDate) } ?? "") + stampSuffix
        let stampURL = loadableURL.appendingPathComponent(Self.sourceDateFilename)
        if let copiedStamp = try? String(contentsOf: stampURL, encoding: .utf8), copiedStamp == dateStamp {
            return
        }

        if fileManager.fileExists(atPath: loadableURL.path) {
            try fileManager.removeItem(at: loadableURL)
        }
        try fileManager.createDirectory(at: loadableURL, withIntermediateDirectories: true)
        if isArchive {
            try fileManager.unzipItem(at: installedExtensionURL, to: loadableURL)
        } else {
            let items = try fileManager.contentsOfDirectory(at: installedExtensionURL, includingPropertiesForKeys: nil)
            for item in items where item.standardizedFileURL != loadableURL.standardizedFileURL {
                try fileManager.copyItem(at: item, to: loadableURL.appendingPathComponent(item.lastPathComponent))
            }
        }
        try dateStamp.write(to: stampURL, atomically: true, encoding: .utf8)
    }

    /// The folder holding `manifest.json`: `directory` itself, or the single top-level folder an archive
    /// wrapped its contents in.
    private func extensionDirectory(in directory: URL) -> URL? {
        if let manifestDirectory = manifestDirectory(in: directory) {
            return manifestDirectory
        }
        let contents = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                              options: [.skipsHiddenFiles])) ?? []
        return contents.lazy.compactMap { manifestDirectory(in: $0) }.first
    }

    private func manifest(inDirectory directory: URL) throws -> [String: Any]? {
        let manifestURL = directory.appendingPathComponent(Self.manifestFilename)
        guard fileManager.fileExists(atPath: manifestURL.path) else { return nil }
        return try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
    }

    /// The manifest of an archived extension, at its root or inside a single top-level folder.
    private static func manifest(inArchiveAt archiveURL: URL) throws -> [String: Any]? {
        let archive = try Archive(url: archiveURL, accessMode: .read)
        let entry = archive[manifestFilename]
            ?? archive.first { $0.type == .file && $0.path.split(separator: "/").count == 2 && $0.path.hasSuffix("/" + manifestFilename) }
        guard let entry else { return nil }

        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Whether the manifest declares a service worker and no other background, which is what gets rewritten.
    private static func hasServiceWorkerOnlyBackground(_ manifest: [String: Any]) -> Bool {
        guard let background = manifest[ManifestKey.background] as? [String: Any],
              let serviceWorkerPath = background[ManifestKey.serviceWorker] as? String else {
            return false
        }
        return !serviceWorkerPath.isEmpty && background[ManifestKey.scripts] == nil && background[ManifestKey.page] == nil
    }

    /// Whether a content script entry runs in the isolated world and loads scripts, which is where
    /// `WebExtensionContentScriptPolyfill` goes.
    private static func needsPolyfill(_ contentScript: [String: Any]) -> Bool {
        guard let scripts = contentScript[ManifestKey.js] as? [String], !scripts.isEmpty else {
            return false
        }
        let world = contentScript[ManifestKey.world] as? String
        return world?.caseInsensitiveCompare(ManifestKey.mainWorld) != .orderedSame
    }

    private static func hasContentScriptsNeedingPolyfill(_ manifest: [String: Any]) -> Bool {
        (manifest[ManifestKey.contentScripts] as? [[String: Any]])?.contains(where: needsPolyfill) ?? false
    }

    /// The `extension_pages` policy rewritten for WebAssembly, when this WebKit needs it (see `WebExtensionWasmPolicyPatch`).
    private static func patchedWasmPolicy(in manifest: [String: Any]) -> String? {
        guard #unavailable(macOS 26, iOS 26),
              manifest[ManifestKey.manifestVersion] as? Int == 3,
              let policies = manifest[ManifestKey.contentSecurityPolicy] as? [String: Any],
              let policy = policies[ManifestKey.extensionPages] as? String
        else {
            return nil
        }
        return WebExtensionWasmPolicyPatch.patchedPolicy(policy)
    }

    /// - Returns: `true` when `manifest` was changed.
    private static func patchWasmPolicy(in manifest: inout [String: Any]) -> Bool {
        guard let patched = patchedWasmPolicy(in: manifest),
              var policies = manifest[ManifestKey.contentSecurityPolicy] as? [String: Any]
        else {
            return false
        }
        policies[ManifestKey.extensionPages] = patched
        manifest[ManifestKey.contentSecurityPolicy] = policies
        return true
    }

    /// Patches the manifest of the extension installed at `installedExtensionURL`: rewrites a
    /// service-worker-only background into a background page, lists `WebExtensionContentScriptPolyfill`
    /// first in isolated-world content scripts, and lets its pages use WebAssembly before macOS 26
    /// (see `WebExtensionWasmPolicyPatch`).
    /// - Parameter installedExtensionURL: The installed extension directory, as
    ///   `WebExtensionStorageProviding.resolveInstalledExtension` resolved it — so the manifest sits
    ///   directly in it, and any top-level wrapper folder an archive carried is already unwrapped.
    /// - Returns: `true` when the manifest was rewritten, `false` when nothing needed patching or
    ///   the patch could not be applied.
    @discardableResult
    func patchIfNeeded(installedExtensionURL: URL) -> Bool {
        guard let manifestDirectory = manifestDirectory(in: installedExtensionURL) else {
            return false
        }

        do {
            guard let manifest = try manifest(inDirectory: manifestDirectory) else {
                return false
            }
            return try patch(manifest, into: manifestDirectory)
        } catch {
            Logger.webExtensions.error("❌ Failed to patch manifest in \(manifestDirectory.path): \(error.localizedDescription)")
            return false
        }
    }

    /// Writes `manifest`, patched, into `manifestDirectory`, with the files the patch adds. A file that
    /// already holds what would be written is left alone, so patching again with the same manifest
    /// writes nothing.
    /// - Returns: `true` when the manifest file was written.
    @discardableResult
    private func patch(_ manifest: [String: Any], into manifestDirectory: URL) throws -> Bool {
        // Only third-party extensions get the Chrome-compatibility rewrite. This runs before a
        // `WKWebExtension` exists, so it reads the raw manifest.
        guard !declaresDuckDuckGoSettings(inManifest: manifest) else {
            return false
        }

        var manifest = manifest
        let patchedBackground = try patchBackground(in: &manifest, manifestDirectory: manifestDirectory)
        let patchedContentScripts = try patchContentScripts(in: &manifest, manifestDirectory: manifestDirectory)
        let patchedPolicy = Self.patchWasmPolicy(in: &manifest)
        guard patchedBackground || patchedContentScripts || patchedPolicy else {
            return false
        }

        let patchedData = try JSONSerialization.data(withJSONObject: manifest,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return try write(patchedData, to: manifestDirectory.appendingPathComponent(Self.manifestFilename))
    }

    /// Writes `data` to `url` unless the file already holds exactly that.
    /// - Returns: `true` when the file was written.
    @discardableResult
    private func write(_ data: Data, to url: URL) throws -> Bool {
        if let existingData = try? Data(contentsOf: url), existingData == data {
            return false
        }
        try data.write(to: url, options: .atomic)
        return true
    }

    /// Rewrites `manifest`'s background section into a background page and writes the page and the
    /// scripts it loads, when the manifest declares a service worker and nothing else.
    /// - Returns: `true` when `manifest` was changed.
    private func patchBackground(in manifest: inout [String: Any], manifestDirectory: URL) throws -> Bool {
        guard Self.hasServiceWorkerOnlyBackground(manifest),
              var background = manifest[ManifestKey.background] as? [String: Any],
              let serviceWorkerPath = background[ManifestKey.serviceWorker] as? String else {
            return false
        }

        // A module worker loads its chunks with `import()`, which a page supports natively, so
        // neither the shim nor preloaded chunks are needed — or wanted — there.
        let isModule = background[ManifestKey.type] as? String == ManifestKey.moduleType
        let normalizedWorkerPath = Self.normalizedExtensionPath(serviceWorkerPath)
        let scripts = isModule ? WorkerScripts() : workerScripts(forWorkerAt: normalizedWorkerPath, in: manifestDirectory)

        if !isModule {
            let shimURL = manifestDirectory.appendingPathComponent(WebExtensionImportScriptsShim.filename)
            try write(Data(WebExtensionImportScriptsShim.source.utf8), to: shimURL)
        }

        let backgroundPage = Self.backgroundPage(loading: normalizedWorkerPath,
                                                 asModule: isModule,
                                                 preloadingChunksAt: scripts.chunkPaths,
                                                 servingForwardersAt: scripts.forwarderPaths)
        let backgroundPageURL = manifestDirectory.appendingPathComponent(Self.backgroundPageFilename)
        let wrotePage = try write(Data(backgroundPage.utf8), to: backgroundPageURL)

        background[ManifestKey.page] = Self.backgroundPageFilename
        background[ManifestKey.serviceWorker] = nil
        background[ManifestKey.type] = nil
        manifest[ManifestKey.background] = background

        guard wrotePage else {
            return true
        }

        let forwarders = scripts.forwarderPaths.isEmpty
            ? ""
            : ", serving \(scripts.forwarderPaths.count) importScripts forwarder(s): [\(scripts.forwarderPaths.joined(separator: ", "))]"
        Logger.webExtensions.info("""
        🔧 Patched manifest in \(manifestDirectory.path): service worker background '\(serviceWorkerPath)' \
        rewritten as background page '\(Self.backgroundPageFilename)' (module: \(isModule)), \
        preloading \(scripts.chunkPaths.count) webpack chunk(s): [\(scripts.chunkPaths.joined(separator: ", "))]\(forwarders)
        """)
        return true
    }

    /// Writes `WebExtensionContentScriptPolyfill` next to the manifest and lists it first in every
    /// content script that needs it and doesn't list it yet.
    ///
    /// The file is written whenever a content script needs it, so a copy keeps the current polyfill.
    /// - Returns: `true` when `manifest` was changed.
    private func patchContentScripts(in manifest: inout [String: Any], manifestDirectory: URL) throws -> Bool {
        guard let contentScripts = manifest[ManifestKey.contentScripts] as? [[String: Any]],
              contentScripts.contains(where: Self.needsPolyfill) else {
            return false
        }

        let polyfillURL = manifestDirectory.appendingPathComponent(WebExtensionContentScriptPolyfill.filename)
        try write(Data(WebExtensionContentScriptPolyfill.source.utf8), to: polyfillURL)

        var patchedCount = 0
        manifest[ManifestKey.contentScripts] = contentScripts.map { contentScript in
            guard Self.needsPolyfill(contentScript),
                  let scripts = contentScript[ManifestKey.js] as? [String],
                  !scripts.contains(WebExtensionContentScriptPolyfill.filename) else {
                return contentScript
            }
            var patched = contentScript
            patched[ManifestKey.js] = [WebExtensionContentScriptPolyfill.filename] + scripts
            patchedCount += 1
            return patched
        }

        guard patchedCount > 0 else {
            return false
        }
        Logger.webExtensions.info("🔧 Patched manifest in \(manifestDirectory.path): listed '\(WebExtensionContentScriptPolyfill.filename)' first in \(patchedCount) content script(s)")
        return true
    }

    /// The files next to a classic worker that its `importScripts` calls can ask for, as paths from
    /// the extension folder.
    private struct WorkerScripts {
        /// Webpack chunks, which the page preloads.
        var chunkPaths: [String] = []
        /// Files that only call `importScripts` on chunks in `chunkPaths` (see `isForwarder(at:toChunksNamed:)`).
        /// The page doesn't load them: the shim serves a request for one with the chunks already preloaded.
        var forwarderPaths: [String] = []
    }

    /// Finds the extra files a webpack-built service worker loads with `importScripts`.
    ///
    /// We can't tell which ones the worker will ask for, so this returns every chunk file next to the
    /// worker as `chunkPaths`:
    /// - first the files webpack names `<number>.<worker file name>` by default, like
    ///   `719.background.js` next to `background.js` (Bitwarden), sorted by number;
    /// - then, sorted by name, every other `.js` file there that is a webpack chunk by its content
    ///   (see `isWebpackChunk(at:)`), whatever its name. Proton Pass names its chunks
    ///   `chunk.<name>.js` and loads them lazily: its password generator needs `chunk.pass-core.main.js`.
    ///
    /// Folders next to the worker are not searched, so a chunk the worker loads from one, like a Proton
    /// Pass translation in `chunk.locales/`, is not preloaded, and the shim fails that `importScripts` call.
    ///
    /// Every other `.js` file there that only forwards to those chunks goes in `forwarderPaths` (see
    /// `isForwarder(at:toChunksNamed:)`). Dashlane's worker calls `importScripts("preload-async-chunks.js")`,
    /// and that file calls `importScripts` on five chunks. Preloading the forwarder would run its
    /// `importScripts` before the worker's webpack runtime exists, so the shim would replay the captured
    /// chunks into a plain array and they would never register. The shim answers the worker's call for
    /// it instead, by replaying the chunks then.
    private func workerScripts(forWorkerAt normalizedWorkerPath: String, in manifestDirectory: URL) -> WorkerScripts {
        let workerFilename = (normalizedWorkerPath as NSString).lastPathComponent
        let workerDirectoryPath = (normalizedWorkerPath as NSString).deletingLastPathComponent
        let workerDirectory = workerDirectoryPath.isEmpty
            ? manifestDirectory
            : manifestDirectory.appendingPathComponent(workerDirectoryPath)

        guard let filenames = try? fileManager.contentsOfDirectory(atPath: workerDirectory.path) else {
            return WorkerScripts()
        }

        let suffix = "." + workerFilename
        let numberedChunks: [(id: Int, filename: String)] = filenames.compactMap { filename in
            guard filename.hasSuffix(suffix) else { return nil }
            let identifier = filename.dropLast(suffix.count)
            guard !identifier.isEmpty,
                  identifier.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let id = Int(identifier) else {
                return nil
            }
            return (id, filename)
        }
        let numberedFilenames = numberedChunks.sorted { $0.id < $1.id }.map(\.filename)

        let excludedFilenames = Set(numberedFilenames + [workerFilename, WebExtensionImportScriptsShim.filename])
        let otherFilenames = filenames
            .filter { $0.hasSuffix(".js") && !excludedFilenames.contains($0) }
            .sorted()
        let namedFilenames = otherFilenames.filter { isWebpackChunk(at: workerDirectory.appendingPathComponent($0)) }

        let chunkFilenames = numberedFilenames + namedFilenames
        let chunkNames = Set(chunkFilenames)
        let forwarderFilenames = otherFilenames.filter {
            !chunkNames.contains($0) && isForwarder(at: workerDirectory.appendingPathComponent($0), toChunksNamed: chunkNames)
        }

        let extensionPath = { (filename: String) in workerDirectoryPath.isEmpty ? filename : workerDirectoryPath + "/" + filename }
        return WorkerScripts(chunkPaths: chunkFilenames.map(extensionPath), forwarderPaths: forwarderFilenames.map(extensionPath))
    }

    /// How much of a file `isWebpackChunk(at:)` reads: chunks can be megabytes long, and the push
    /// starts the file, after at most a license comment and a `"use strict"` directive.
    private static let webpackChunkPrefixLength = 4096

    /// The start of a webpack chunk file: a parenthesized expression naming a `webpackChunk…` global,
    /// then `.push([`, after any comments, whitespace and `"use strict"` directive. The expression's form
    /// depends on the build: `(self.webpackChunk_x = self.webpackChunk_x || [])`, or, from Proton Pass
    /// 1.45.0, `(Array.isArray(globalThis.webpackChunk_x) ? globalThis.webpackChunk_x : globalThis.webpackChunk_x = [])`.
    /// The global is `self`, `globalThis`, `window` or `this` with `.webpackChunk_x` or `["webpackChunk_x"]`.
    /// A webpack runtime or entry file starts with its own code instead, such as `(()=>{`, even when it
    /// mentions the same global, so the expression may hold no `;`, `{` or `}`.
    private static let webpackChunkStart: NSRegularExpression = {
        let prologue = #"(?:\s|/\*[\s\S]*?\*/|//[^\n]*|(["'])use strict\1;?)*"#
        let global = #"(?:self|globalThis|window|this)\s*(?:\.\s*webpackChunk[\w$]*|\[\s*["']webpackChunk[^"']*["']\s*\])"#
        let push = #"\([^;{}]*?\#(global)[^;{}]*?\)\s*\.\s*push\s*\(\s*\["#
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: #"\A"# + prologue + push)
    }()

    /// Whether the file at `url` is a webpack chunk: it starts by pushing its modules to a `webpackChunk…` global.
    private func isWebpackChunk(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.webpackChunkPrefixLength), !data.isEmpty else {
            return false
        }

        // The pattern is ASCII, and Latin-1 decodes any bytes, including a prefix that ends inside a
        // multi-byte UTF-8 character.
        guard let prefix = String(bytes: data, encoding: .isoLatin1) else {
            return false
        }
        let range = NSRange(prefix.startIndex..., in: prefix)
        return Self.webpackChunkStart.firstMatch(in: prefix, range: range) != nil
    }

    /// A `.js` file name in a single- or double-quoted string literal, such as `"background-async-argon2.js"`.
    private static let scriptLiteral: NSRegularExpression = {
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: #"(["'])([^"'\\\n]*\.js)\1"#)
    }()

    /// Whether the file at `url` only forwards `importScripts` calls to the chunks in `chunkNames`: it is
    /// at most `webpackChunkPrefixLength` bytes long, calls `importScripts(`, and names at least one
    /// `.js` file in a string literal, every one of them in `chunkNames`. A file that names anything
    /// else does more than forward to preloaded chunks, and the shim can't serve it.
    private func isForwarder(at url: URL, toChunksNamed chunkNames: Set<String>) -> Bool {
        guard !chunkNames.isEmpty, let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        // One byte more than the limit tells a file at the limit from a longer one.
        guard let data = try? handle.read(upToCount: Self.webpackChunkPrefixLength + 1),
              data.count <= Self.webpackChunkPrefixLength,
              let source = String(bytes: data, encoding: .isoLatin1),
              source.contains("importScripts(") else {
            return false
        }

        let range = NSRange(source.startIndex..., in: source)
        let names = Self.scriptLiteral.matches(in: source, range: range).compactMap { match in
            Range(match.range(at: 2), in: source).map { Self.normalizedExtensionPath(String(source[$0])) }
        }
        return !names.isEmpty && names.allSatisfy(chunkNames.contains)
    }

    /// Returns `directory` when it is a directory holding `manifest.json`, and `nil` otherwise.
    ///
    /// The directory check is not redundant: an installed extension can also be an archive file,
    /// which `loadableExtensionURL(for:installFolder:)` unpacks first.
    private func manifestDirectory(in directory: URL) -> URL? {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }

        guard fileManager.fileExists(atPath: directory.appendingPathComponent(Self.manifestFilename).path) else {
            return nil
        }

        return directory
    }

    /// Strips the leading `./` and `/` a manifest path may carry, leaving a path relative to the
    /// extension root.
    private static func normalizedExtensionPath(_ path: String) -> String {
        var normalizedPath = path
        while normalizedPath.hasPrefix("./") {
            normalizedPath.removeFirst(2)
        }
        while normalizedPath.hasPrefix("/") {
            normalizedPath.removeFirst()
        }
        return normalizedPath
    }

    /// Builds the HTML of the background page.
    ///
    /// For a classic worker, the page loads the `importScripts` shim, then the extra files, then the
    /// extension's script. The extension's script is deferred, so it runs only after the others.
    /// A module worker loads its extra files itself, so its page loads only the extension's script.
    ///
    /// The shim's tag lists the forwarders, space-separated, in its `data-forwarders` attribute, which
    /// the shim reads to serve them. A worker in a subfolder is named in a `data-worker` attribute, so
    /// the shim resolves `importScripts` urls against it, as the worker itself would. Without forwarders
    /// or a subfolder the attributes are left out, so the page stays what earlier releases generated.
    ///
    /// Paths start with `/` so they resolve from the extension folder, like the manifest's path does.
    private static func backgroundPage(loading normalizedWorkerPath: String,
                                       asModule isModule: Bool,
                                       preloadingChunksAt chunkPaths: [String],
                                       servingForwardersAt forwarderPaths: [String]) -> String {
        let source = htmlEscaped("/" + normalizedWorkerPath)
        let typeAttribute = isModule ? " type=\"module\"" : ""

        var preloadedScripts: [String] = []
        if !isModule {
            let workerAttribute = normalizedWorkerPath.contains("/") ? " data-worker=\"\(source)\"" : ""
            let forwardersAttribute = forwarderPaths.isEmpty
                ? ""
                : " data-forwarders=\"\(forwarderPaths.map { htmlEscaped("/" + $0) }.joined(separator: " "))\""
            preloadedScripts.append("    <script src=\"/\(WebExtensionImportScriptsShim.filename)\"\(workerAttribute)\(forwardersAttribute)></script>")
        }
        preloadedScripts += chunkPaths.map { "    <script src=\"\(htmlEscaped("/" + $0))\"></script>" }

        return """
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="utf-8">
            <title>Background</title>
        </head>
        <body>
        \(preloadedScripts.joined(separator: "\n"))
            <script defer\(typeAttribute) src="\(source)"></script>
        </body>
        </html>

        """
    }

    private static func htmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
