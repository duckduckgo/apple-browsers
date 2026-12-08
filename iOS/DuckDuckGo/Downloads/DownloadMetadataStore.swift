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
import Darwin
import Foundation
import os.log
import Persistence

/// Identifies the browsing mode at download start. Only regular downloads get metadata.
enum DownloadOrigin: Sendable {
    case regular(siteDomain: String?)
    case fire
}

struct SearchableDownload: Sendable {
    let fileName: String
    let sourceURL: URL?
    let modified: Date
}

/// Identifies a regular file across renames on the same volume.
struct DownloadFileIdentity: Codable, Hashable, Sendable {
    private let device: Int32
    private let inode: UInt64
    private let birthSeconds: Int64
    private let birthNanoseconds: Int64

    init?(at url: URL) {
        var info = stat()
        let found = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return lstat(path, &info) == 0
        }
        guard found, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_ino != 0, info.st_birthtimespec.tv_sec > 0 else { return nil }

        device = info.st_dev
        inode = info.st_ino
        birthSeconds = Int64(info.st_birthtimespec.tv_sec)
        birthNanoseconds = Int64(info.st_birthtimespec.tv_nsec)
    }
}

/// Stores download metadata and checks that files still match before returning search results.
final class DownloadMetadataStore: @unchecked Sendable {

    enum ClearingScope: Sendable {
        case all
        case sites(Set<String>)
    }

    private struct FileKey: Codable, Hashable {
        let name: String
        let identity: DownloadFileIdentity
    }

    /// Metadata for a completed regular download, keyed by its saved name and identity.
    private struct Entry: Codable {
        let sourceURL: URL?
        let originatingSiteDomain: String?
        let modified: Date
    }

    private enum StoreError: Error {
        case unsupportedRegistry
    }

    private struct RegistryVersion: Decodable {
        let version: Int
    }

    private struct Registry: Codable {
        static let currentVersion = 2

        var version = Registry.currentVersion
        var entries: [FileKey: Entry] = [:]
    }

    private struct PendingDeletions {
        var revision = 0
        var namesByDirectory: [URL: Set<String>] = [:]

        var fileNames: Set<String> {
            namesByDirectory.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        }
    }

    private let queue = DispatchQueue(label: "com.duckduckgo.download-metadata", qos: .userInitiated)
    private let downloadsDirectory: URL
    private let makeStore: (_ createIfNeeded: Bool) throws -> (any ThrowingKeyValueStoring)?
    private let isEnabled: () -> Bool
    private let tld = TLD()

    // Disk access stays on queue. Undo only updates in-memory state under its own lock.
    private var fileStore: (any ThrowingKeyValueStoring)?
    private var pendingClearing: ClearingScope?
    private let pendingLock = NSLock()
    private var pendingDeletions = PendingDeletions()

    private static let registryKey = "registry"
    private static let fileName = "DownloadMetadata.plist"

    convenience init(downloadsDirectory: URL, storageDirectory: URL? = nil, isEnabled: @escaping () -> Bool) {
        self.init(downloadsDirectory: downloadsDirectory, isEnabled: isEnabled) { createIfNeeded in
            var directory: URL
            if let storageDirectory {
                directory = storageDirectory
            } else {
                guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                    throw CocoaError(.fileNoSuchFile)
                }
                directory = support.appendingPathComponent("DownloadMetadata", isDirectory: true)
            }
            if createIfNeeded {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
            } else {
                let file = directory.appendingPathComponent(Self.fileName)
                do {
                    _ = try FileManager.default.attributesOfItem(atPath: file.path)
                } catch CocoaError.fileReadNoSuchFile {
                    return nil
                } catch CocoaError.fileNoSuchFile {
                    return nil
                }
            }
            return try KeyValueFileStore(location: directory, name: Self.fileName)
        }
    }

    init(downloadsDirectory: URL,
         isEnabled: @escaping () -> Bool,
         makeStore: @escaping (_ createIfNeeded: Bool) throws -> (any ThrowingKeyValueStoring)?) {
        self.downloadsDirectory = downloadsDirectory
        self.isEnabled = isEnabled
        self.makeStore = makeStore
    }

    func identityForRecording(at source: URL, origin: DownloadOrigin?) -> DownloadFileIdentity? {
        // Record metadata only for regular downloads. Fire files still go to Downloads.
        guard case .regular = origin, isEnabled() else { return nil }
        return DownloadFileIdentity(at: source)
    }

    func recordSavedDownload(at destination: URL, identity: DownloadFileIdentity, sourceURL: URL, siteDomain: String?) {
        let modified = Date()
        queue.async {
            guard self.isEnabled(), DownloadFileIdentity(at: destination) == identity else { return }
            do {
                guard let store = try self.openStore(createIfNeeded: true) else { return }
                try self.applyPendingClearing(to: store)
                var registry = try self.loadRegistry(from: store)
                let key = FileKey(name: destination.lastPathComponent, identity: identity)
                registry.entries[key] = Entry(sourceURL: Self.sanitizedURL(sourceURL), originatingSiteDomain: siteDomain, modified: modified)
                try self.persist(registry, to: store)
            } catch {
                Logger.general.error("Failed to record saved download metadata")
            }
        }
    }

    func beginDeletion(of files: [URL], in undoDirectory: URL) {
        pendingLock.withLock {
            pendingDeletions.namesByDirectory[undoDirectory] = Set(files.map(\.lastPathComponent))
            pendingDeletions.revision += 1
        }
    }

    func endDeletion(in undoDirectory: URL) {
        pendingLock.withLock {
            pendingDeletions.namesByDirectory[undoDirectory] = nil
            pendingDeletions.revision += 1
        }
    }

    func searchableDownloads() async throws -> [SearchableDownload] {
        try await perform {
            guard self.isEnabled(), let store = try self.openStore(createIfNeeded: false) else { return [] }
            try self.applyPendingClearing(to: store)
            var registry = try self.loadRegistry(from: store)
            guard !registry.entries.isEmpty else { return [] }

            let before = self.pendingLock.withLock { self.pendingDeletions }
            let files = try self.downloadsInFolder(matching: Set(registry.entries.keys.map(\.name)))
            let after = self.pendingLock.withLock { self.pendingDeletions }
            let matches = registry.entries.compactMap { key, entry -> SearchableDownload? in
                guard files.identified[key.name] == key.identity else { return nil }
                return SearchableDownload(fileName: key.name, sourceURL: entry.sourceURL, modified: entry.modified)
            }

            // Deletion and Undo can run while the folder is being read.
            if before.revision == after.revision {
                let keep = after.fileNames.union(files.unidentified)
                let remaining = registry.entries.filter { key, _ in
                    keep.contains(key.name) || files.identified[key.name] == key.identity
                }
                if remaining.count != registry.entries.count {
                    registry.entries = remaining
                    do {
                        try self.persist(registry, to: store)
                    } catch {
                        Logger.general.error("Failed to remove stale download metadata")
                    }
                }
            }
            return matches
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
            if let store = try self.openStore(createIfNeeded: false) {
                try self.applyPendingClearing(to: store)
            } else {
                self.pendingClearing = nil
            }
        }
    }

    private func perform<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result(catching: work))
            }
        }
    }

    private func openStore(createIfNeeded: Bool) throws -> (any ThrowingKeyValueStoring)? {
        if let fileStore { return fileStore }
        let store = try makeStore(createIfNeeded)
        fileStore = store
        return store
    }

    private func loadRegistry(from store: any ThrowingKeyValueStoring) throws -> Registry {
        guard let value = try store.object(forKey: Self.registryKey) else { return Registry() }
        guard let data = value as? Data else { throw StoreError.unsupportedRegistry }
        let decoder = PropertyListDecoder()
        let version = try decoder.decode(RegistryVersion.self, from: data).version
        if version == 1 {
            // Records from the filename-only format cannot be verified against a file.
            try store.removeObject(forKey: Self.registryKey)
            return Registry()
        }
        guard version == Registry.currentVersion else { throw StoreError.unsupportedRegistry }
        return try decoder.decode(Registry.self, from: data)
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

    private func downloadsInFolder(matching names: Set<String>) throws -> (identified: [String: DownloadFileIdentity], unidentified: Set<String>) {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: downloadsDirectory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoSuchFile {
            return ([:], [])
        }
        var identified = [String: DownloadFileIdentity]()
        var unidentified = Set<String>()
        for file in files where names.contains(file.lastPathComponent) {
            if let identity = DownloadFileIdentity(at: file) {
                identified[file.lastPathComponent] = identity
            } else {
                unidentified.insert(file.lastPathComponent)
            }
        }
        return (identified, unidentified)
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
