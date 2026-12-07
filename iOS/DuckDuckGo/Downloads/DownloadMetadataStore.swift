//
//  DownloadMetadataStore.swift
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

import Common
import Foundation
import os.log
import Persistence

enum DownloadOrigin: Sendable {
    case regular(siteDomain: String?)
    case fire
}

struct SearchableDownload: Sendable {
    let fileName: String
    let sourceURL: URL?
    let modified: Date
}

/// Owns the ordering of registry changes and app-initiated changes to the Downloads folder.
final class DownloadMetadataStore: @unchecked Sendable {

    enum ClearingScope: Sendable {
        case all
        case sites(Set<String>)
    }

    private struct Entry: Codable {
        let sourceURL: URL?
        let originatingSiteDomain: String?
        let modified: Date
    }

    private enum StoreError: Error {
        case unsupportedRegistry
    }

    private struct Registry: Codable {
        var version = 1
        var entries: [String: Entry] = [:]
    }

    private let queue = DispatchQueue(label: "com.duckduckgo.download-metadata", qos: .userInitiated)
    private let downloadsDirectory: URL
    private let makeStore: () throws -> any ThrowingKeyValueStoring
    private let tld = TLD()

    // Access these only on queue.
    private var fileStore: (any ThrowingKeyValueStoring)?
    private var pendingDeletions: [URL: Set<String>] = [:]
    private var pendingClearing: ClearingScope?

    private static let registryKey = "registry"

    convenience init(downloadsDirectory: URL, storageDirectory: URL? = nil) {
        self.init(downloadsDirectory: downloadsDirectory) {
            var directory = try storageDirectory ?? FileManager.default
                .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("DownloadMetadata", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            return try KeyValueFileStore(location: directory, name: "DownloadMetadata.plist")
        }
    }

    init(downloadsDirectory: URL, makeStore: @escaping () throws -> any ThrowingKeyValueStoring) {
        self.downloadsDirectory = downloadsDirectory
        self.makeStore = makeStore
    }

    var pendingDeletionFileNames: Set<String> {
        queue.sync { pendingDeletions.values.reduce(into: Set<String>()) { $0.formUnion($1) } }
    }

    func saveDownload(from source: URL, to destination: URL, sourceURL: URL, origin: DownloadOrigin?) throws {
        try queue.sync {
            let fileName = destination.lastPathComponent
            guard !pendingDeletions.values.contains(where: { $0.contains(fileName) }) else {
                throw CocoaError(.fileWriteFileExists)
            }

            let store = try openStore()
            try applyPendingClearing(to: store)
            var registry = try loadRegistry(from: store)
            // A crash or write failure after moving the file cannot associate it with the previous download.
            if registry.entries.removeValue(forKey: fileName) != nil {
                try persist(registry, to: store)
            }

            try FileManager.default.moveItem(at: source, to: destination)

            if case .regular(let siteDomain) = origin {
                registry.entries[fileName] = Entry(sourceURL: Self.sanitizedURL(sourceURL),
                                                   originatingSiteDomain: siteDomain,
                                                   modified: Date())
                do {
                    try persist(registry, to: store)
                } catch {
                    Logger.general.error("Failed to record saved download metadata")
                }
            }
        }
    }

    func stageDeletion(in undoDirectory: URL, movingFiles: () -> Set<String>) {
        queue.sync {
            pendingDeletions[undoDirectory] = movingFiles()
        }
    }

    func finishDeletion(in undoDirectory: URL, finishing: () -> Void) {
        queue.sync {
            finishing()
            pendingDeletions[undoDirectory] = nil
        }
    }

    func searchableDownloads() async throws -> [SearchableDownload] {
        try await perform {
            let store = try self.openStore()
            try self.applyPendingClearing(to: store)
            var registry = try self.loadRegistry(from: store)
            guard !registry.entries.isEmpty else { return [] }

            let files = try self.downloadsInFolder(matching: registry.entries)
            let pending = self.pendingDeletions.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            let remaining = registry.entries.filter { files.contains($0.key) || pending.contains($0.key) }
            if remaining.count != registry.entries.count {
                registry.entries = remaining
                try self.persist(registry, to: store)
            }
            return remaining.compactMap { fileName, entry in
                guard files.contains(fileName), !pending.contains(fileName) else { return nil }
                return SearchableDownload(fileName: fileName, sourceURL: entry.sourceURL, modified: entry.modified)
            }
        }
    }

    func clear(_ scope: ClearingScope) async throws {
        try await perform {
            switch (self.pendingClearing, scope) {
            case (.all, _), (_, .all):
                self.pendingClearing = .all
            case (.sites(let pendingDomains), .sites(let domains)):
                self.pendingClearing = .sites(pendingDomains.union(domains))
            case (nil, .sites(let domains)):
                guard !domains.isEmpty else { return }
                self.pendingClearing = .sites(domains)
            }
            try self.applyPendingClearing(to: self.openStore())
        }
    }

    private func perform<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result(catching: work))
            }
        }
    }

    private func openStore() throws -> any ThrowingKeyValueStoring {
        if let fileStore { return fileStore }
        let store = try makeStore()
        fileStore = store
        return store
    }

    private func loadRegistry(from store: any ThrowingKeyValueStoring) throws -> Registry {
        guard let value = try store.object(forKey: Self.registryKey) else { return Registry() }
        guard let data = value as? Data else { throw StoreError.unsupportedRegistry }
        let registry = try PropertyListDecoder().decode(Registry.self, from: data)
        guard registry.version == 1 else { throw StoreError.unsupportedRegistry }
        return registry
    }

    private func persist(_ registry: Registry, to store: any ThrowingKeyValueStoring) throws {
        if registry.entries.isEmpty {
            try store.removeObject(forKey: Self.registryKey)
        } else {
            let data = try PropertyListEncoder().encode(registry)
            try store.set(data, forKey: Self.registryKey)
        }
    }

    private func applyPendingClearing(to store: any ThrowingKeyValueStoring) throws {
        switch pendingClearing {
        case .all:
            try store.removeObject(forKey: Self.registryKey)
        case .sites(let domains):
            let siteDomains = Set(domains.compactMap { tld.eTLDplus1($0.lowercased()) })
            var registry = try loadRegistry(from: store)
            let remaining = registry.entries.filter { _, entry in
                let sourceDomain = tld.eTLDplus1(entry.sourceURL?.host?.lowercased())
                return ![entry.originatingSiteDomain, sourceDomain].compactMap { $0 }.contains(where: siteDomains.contains)
            }
            if remaining.count != registry.entries.count {
                registry.entries = remaining
                try persist(registry, to: store)
            }
        case nil:
            return
        }
        pendingClearing = nil
    }

    private func downloadsInFolder(matching entries: [String: Entry]) throws -> Set<String> {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: downloadsDirectory,
                                                                includingPropertiesForKeys: [.isRegularFileKey],
                                                                options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return try Set(files.compactMap { file in
            let name = file.lastPathComponent
            guard entries[name] != nil else { return nil }
            do {
                return try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true ? name : nil
            } catch CocoaError.fileReadNoSuchFile {
                return nil
            }
        })
    }

    private static func sanitizedURL(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.host?.isEmpty == false else { return nil }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.url
    }
}
