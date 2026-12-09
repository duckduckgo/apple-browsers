//
//  PageTranslator.swift
//  DuckDuckGo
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

import DDGError
import Foundation
import LocalModels
import TranslateKit

/// Translates a batch of texts with a loaded model. Blocking, and not safe to call from two threads at once.
public protocol TranslationEngine: AnyObject {
    /// With `isHtml`, each result is TranslateKit's JSON tree, or `"null"` when the translated HTML is malformed.
    func translate(_ inputs: [String], isHtml: Bool) throws -> [String]
}

extension TranslationModel: TranslationEngine {

    public func translate(_ inputs: [String], isHtml: Bool) throws -> [String] {
        try translate(inputs, isHtml: isHtml, htmlAsJSONTree: isHtml).map(\.text)
    }
}

public enum PageTranslatorError: DDGError {
    case notInstalled(String)
    case packChanged(String)
    case countMismatch

    public static var errorDomain: String { "com.duckduckgo.webPageTranslation.PageTranslatorError" }

    public var errorCode: Int {
        switch self {
        case .notInstalled: return 1
        case .packChanged: return 2
        case .countMismatch: return 3
        }
    }

    public var description: String {
        switch self {
        case .notInstalled(let pairID): return "Translation model \(pairID) isn't installed"
        case .packChanged(let pairID): return "Translation model \(pairID) was updated while it loaded"
        case .countMismatch: return "TranslateKit returned a different number of results than inputs"
        }
    }
}

/// Where a pair's model is installed.
public protocol TranslationModelsProviding: Sendable {
    /// The manifest pair for a pair id, the folder its files are installed in and the installed version, which can
    /// differ from the manifest's while an update runs; nil when it isn't installed.
    func installedPair(_ pairID: String) -> (pair: TranslationManifest.Pair, folder: URL, version: String)?
    /// Downloads and installs a pair, reporting progress from 0 to 1. Callers share one download per pair,
    /// and a caller that stops listening leaves it running.
    func install(_ pairID: String) -> AsyncThrowingStream<Double, Error>
    /// Whether the pair's shared download is running, for any caller.
    func isDownloading(_ pairID: String) async -> Bool
}

/// Translates page units with an installed model. One instance is shared by all tabs, so only one
/// model is in memory: the most recently used pair's. It's dropped once its pack is deleted.
public final class PageTranslator: @unchecked Sendable {

    /// TranslateKit blocks and isn't thread-safe, so every call, loading included, goes through this queue.
    private let queue = DispatchQueue(label: "com.duckduckgo.webPageTranslation.translation", qos: .userInitiated)
    private let modelsProvider: TranslationModelsProviding
    private let customLoadEngine: (@Sendable (ModelSpec) throws -> TranslationEngine)?
    private let report: PageTranslationEventReporter
    /// Set up on first use, so launch never waits on TranslateKit, and kept: the models it loads live in its
    /// context. A failed setup isn't retried, and is reported once. Touched only on `queue`.
    private lazy var translateKit = Result { try TranslateKit() }.mapError { error -> Error in
        report(.setupFailed(.translator, error: error))
        return error
    }
    /// Touched only on `queue`.
    private var loaded: (pairID: String, version: String, engine: TranslationEngine)? {
        didSet { loadedPairIDLock.withLock { loadedPairID = loaded?.pairID } }
    }
    /// `loaded`'s pair, readable from any thread without waiting behind a batch on `queue`. Touched only under its lock.
    private var loadedPairID: String?
    private let loadedPairIDLock = NSLock()

    /// - Parameter loadEngine: loads a model; TranslateKit's `loadModel` when `nil`.
    public init(modelsProvider: TranslationModelsProviding,
                loadEngine: (@Sendable (ModelSpec) throws -> TranslationEngine)? = nil,
                report: @escaping PageTranslationEventReporter = { _ in }) {
        self.modelsProvider = modelsProvider
        self.customLoadEngine = loadEngine
        self.report = report
    }

    public func isInstalled(_ pairID: String) -> Bool {
        modelsProvider.installedPair(pairID) != nil
    }

    public func isLoaded(_ pairID: String) -> Bool {
        loadedPairIDLock.withLock { loadedPairID == pairID }
    }

    /// Whether translating would start a new download: the pair isn't installed and no one is downloading it.
    public func needsDownload(_ pairID: String) async -> Bool {
        guard !isInstalled(pairID) else { return false }
        return await !modelsProvider.isDownloading(pairID)
    }

    /// Makes a pair ready to translate, reporting progress from 0 to 1: at once when it's installed, otherwise
    /// from its download, which every caller shares.
    public func prepare(_ pairID: String) -> AsyncThrowingStream<Double, Error> {
        guard !isInstalled(pairID) else {
            return AsyncThrowingStream { continuation in
                continuation.yield(1)
                continuation.finish()
            }
        }
        return modelsProvider.install(pairID)
    }

    /// Plain units come back as `text`; HTML units as `tree`, minus those TranslateKit found malformed.
    public func translate(_ units: [PageTranslationUnit], pairID: String) async throws -> [PageTranslationUpdate] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try self.translateSync(units, pairID: pairID) })
            }
        }
    }

    private func translateSync(_ units: [PageTranslationUnit], pairID: String) throws -> [PageTranslationUpdate] {
        let engine = try engine(for: pairID)
        let plain = units.filter { !$0.html }
        let html = units.filter(\.html)

        let texts = try runTranslation(for: plain, isHtml: false, with: engine)
        let trees = try runTranslation(for: html, isHtml: true, with: engine)
        return zip(plain, texts).map { PageTranslationUpdate(id: $0.id, text: $1) }
            + zip(html, trees).filter { $1 != "null" }.map { PageTranslationUpdate(id: $0.id, tree: $1) }
    }

    private func runTranslation(for units: [PageTranslationUnit], isHtml: Bool, with engine: TranslationEngine) throws -> [String] {
        guard !units.isEmpty else { return [] }
        let results = try engine.translate(units.map(\.text), isHtml: isHtml)
        guard results.count == units.count else { throw PageTranslatorError.countMismatch }
        return results
    }

    private func loadEngine(_ spec: ModelSpec) throws -> TranslationEngine {
        if let customLoadEngine {
            return try customLoadEngine(spec)
        }
        return try translateKit.get().loadModel(spec)
    }

    private func engine(for pairID: String) throws -> TranslationEngine {
        guard let (pair, folder, version) = modelsProvider.installedPair(pairID) else {
            // The pack may have been deleted since its model was loaded; releasing it frees the memory.
            if loaded?.pairID == pairID {
                loaded = nil
            }
            throw PageTranslatorError.notInstalled(pairID)
        }
        // A pack updated since its model was loaded has a new version, so it's loaded again.
        if let loaded, loaded.pairID == pairID, loaded.version == version {
            return loaded.engine
        }
        // Drop the previous model first, so two are never in memory at once.
        loaded = nil
        let start = ProcessInfo.processInfo.systemUptime
        let engine = try loadEngine(pair.modelSpec(in: folder))
        // An update that swapped the folder while its files were opened can mix two versions.
        guard modelsProvider.installedPair(pairID)?.version == version else {
            throw PageTranslatorError.packChanged(pairID)
        }
        report(.modelLoaded(pairID: pairID, duration: ProcessInfo.processInfo.systemUptime - start))
        loaded = (pairID, version, engine)
        return engine
    }
}
