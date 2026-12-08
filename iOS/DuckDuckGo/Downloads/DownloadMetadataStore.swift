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

import Combine
import Common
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

/// Keeps metadata for completed regular downloads.
final class DownloadMetadataStore: @unchecked Sendable {

    enum ClearingScope: Sendable {
        case all
        case sites(Set<String>)
    }

    enum SaveOutcome: Sendable {
        case regular(sourceURL: URL, siteDomain: String?)
        case savedWithoutMetadata
        case failed
    }

    enum Event: Sendable {
        case downloadStarted(id: UUID, fileName: String)
        case downloadFinished(id: UUID, fileName: String, outcome: SaveOutcome)
        case deletionStarted(directory: URL, fileNames: Set<String>)
        case deletionFinished(directory: URL, restoredNames: Set<String>)
    }

    /// The metadata recorded for one completed regular download under its final filename.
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
        static let currentVersion = 3

        var version = Registry.currentVersion
        var entries: [String: Entry] = [:]
    }

    private let queue = DispatchQueue(label: "com.duckduckgo.download-metadata", qos: .userInitiated)
    private let downloadsDirectory: URL
    private let makeStore: (_ createIfNeeded: Bool) throws -> (any ThrowingKeyValueStoring)?
    private let removeRegistryFile: () throws -> Void
    private let isEnabled: () -> Bool
    private let tld = TLD()

    // A caller can enqueue an event before moving a file without waiting for disk I/O.
    private let eventLock = NSLock()
    private var submittedRevision: UInt64 = 0

    // Access these properties on queue.
    private var appliedRevision: UInt64 = 0
    private var fileStore: (any ThrowingKeyValueStoring)?
    private var activeDownloads: [String: UUID] = [:]
    private var undoEntries: [URL: [String: Entry]] = [:]
    private var deferredRestorations: [String: Entry] = [:]
    private var pendingClearing: ClearingScope?
    private var indexUnavailableForSession = false

    private static let registryKey = "registry"
    private static let fileName = "DownloadMetadata.plist"

    convenience init(downloadsDirectory: URL, storageDirectory: URL? = nil, isEnabled: @escaping () -> Bool) {
        let directory = storageDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("DownloadMetadata", isDirectory: true)

        self.init(downloadsDirectory: downloadsDirectory, isEnabled: isEnabled, makeStore: { createIfNeeded in
            guard var directory else { throw CocoaError(.fileNoSuchFile) }
            let file = directory.appendingPathComponent(Self.fileName)
            if createIfNeeded {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
            } else {
                do {
                    _ = try FileManager.default.attributesOfItem(atPath: file.path)
                } catch CocoaError.fileReadNoSuchFile {
                    return nil
                } catch CocoaError.fileNoSuchFile {
                    return nil
                }
            }
            return try KeyValueFileStore(location: directory, name: Self.fileName)
        }, removeRegistryFile: {
            guard let directory else { throw CocoaError(.fileNoSuchFile) }
            do {
                try FileManager.default.removeItem(at: directory.appendingPathComponent(Self.fileName))
            } catch CocoaError.fileNoSuchFile {
                // A missing file already represents an empty registry.
            }
        })
    }

    init(downloadsDirectory: URL,
         isEnabled: @escaping () -> Bool,
         makeStore: @escaping (_ createIfNeeded: Bool) throws -> (any ThrowingKeyValueStoring)?,
         removeRegistryFile: @escaping () throws -> Void) {
        self.downloadsDirectory = downloadsDirectory
        self.isEnabled = isEnabled
        self.makeStore = makeStore
        self.removeRegistryFile = removeRegistryFile
    }

    func receive(_ event: Event) {
        let receivedAt = Date()
        let canRecord = isEnabled()
        eventLock.withLock {
            submittedRevision &+= 1
            let revision = submittedRevision
            queue.async {
                self.apply(event, at: receivedAt, canRecord: canRecord)
                self.appliedRevision = revision
            }
        }
    }

    private func apply(_ event: Event, at receivedAt: Date, canRecord: Bool) {
        guard !indexUnavailableForSession else { return }
        switch event {
        case let .downloadStarted(id, fileName):
            activeDownloads[fileName] = id
            deferredRestorations[fileName] = nil
            _ = invalidateEntries(named: [fileName])
        case let .downloadFinished(id, fileName, outcome):
            guard activeDownloads[fileName] == id else { return }
            activeDownloads[fileName] = nil
            let restored = deferredRestorations.removeValue(forKey: fileName)
            guard canRecord, isEnabled() else { return }
            switch outcome {
            case let .regular(sourceURL, siteDomain):
                save([fileName: Entry(sourceURL: Self.sanitizedURL(sourceURL), originatingSiteDomain: siteDomain, modified: receivedAt)])
            case .failed:
                if let restored, FileManager.default.fileExists(atPath: downloadsDirectory.appendingPathComponent(fileName).path) {
                    save([fileName: restored])
                }
            case .savedWithoutMetadata:
                break
            }
        case let .deletionStarted(directory, fileNames):
            var removed = invalidateEntries(named: fileNames)
            for name in fileNames {
                if let restored = deferredRestorations.removeValue(forKey: name) {
                    removed[name] = restored
                }
            }
            if !removed.isEmpty { undoEntries[directory] = removed }
        case let .deletionFinished(directory, restoredNames):
            guard let entries = undoEntries.removeValue(forKey: directory), canRecord, isEnabled() else { return }
            var restored: [String: Entry] = [:]
            for (name, entry) in entries where restoredNames.contains(name) {
                if activeDownloads[name] == nil {
                    restored[name] = entry
                } else {
                    // A download can still replace the file restored by Undo.
                    deferredRestorations[name] = entry
                }
            }
            save(restored)
        }
    }

    private func invalidateEntries(named fileNames: Set<String>) -> [String: Entry] {
        do {
            guard let store = try openStore(createIfNeeded: false) else { return [:] }
            var registry = try loadRegistry(from: store)
            var removed: [String: Entry] = [:]
            for name in fileNames {
                removed[name] = registry.entries.removeValue(forKey: name)
            }
            if !removed.isEmpty { try persist(registry, to: store) }
            return removed
        } catch {
            Logger.general.error("Failed to remove a download metadata entry")
            resetAfterInvalidationFailure()
            return [:]
        }
    }

    private func resetAfterInvalidationFailure() {
        fileStore = nil
        undoEntries.removeAll()
        deferredRestorations.removeAll()
        do {
            try removeRegistryFile()
        } catch {
            indexUnavailableForSession = true
            activeDownloads.removeAll()
            Logger.general.error("Failed to remove the download metadata registry")
        }
    }

    private func save(_ entries: [String: Entry]) {
        guard !entries.isEmpty else { return }
        do {
            guard let store = try openStore(createIfNeeded: true) else { return }
            try applyPendingClearing(to: store)
            var registry = try loadRegistry(from: store)
            registry.entries.merge(entries) { _, updated in updated }
            try persist(registry, to: store)
        } catch {
            Logger.general.error("Failed to record saved download metadata")
        }
    }

    func searchableDownloads() async throws -> [SearchableDownload] {
        try await perform {
            guard self.isEnabled(), !self.indexUnavailableForSession,
                  let store = try self.openStore(createIfNeeded: false) else { return [] }
            try self.applyPendingClearing(to: store)
            var registry = try self.loadRegistry(from: store)
            guard !registry.entries.isEmpty else { return [] }

            let fileNames = try self.downloadsInFolder()
            let current = self.eventLock.withLock { self.submittedRevision == self.appliedRevision }
            guard current else { return [] }

            let existing = registry.entries.filter { fileNames.contains($0.key) }
            if existing.count != registry.entries.count {
                registry.entries = existing
                do {
                    try self.persist(registry, to: store)
                } catch {
                    self.resetAfterInvalidationFailure()
                    return []
                }
            }
            return existing.map { name, entry in
                SearchableDownload(fileName: name, sourceURL: entry.sourceURL, modified: entry.modified)
            }
        }
    }

    func clear(_ scope: ClearingScope) async throws {
        try await perform {
            let clearedSites: Set<String>?
            switch scope {
            case .all:
                self.pendingClearing = .all
                clearedSites = nil
            case .sites(let domains):
                let sites = Set(domains.compactMap { self.tld.eTLDplus1($0.lowercased()) })
                guard !sites.isEmpty else { return }
                if case .sites(let pendingSites) = self.pendingClearing {
                    self.pendingClearing = .sites(pendingSites.union(sites))
                } else if self.pendingClearing == nil {
                    self.pendingClearing = .sites(sites)
                }
                clearedSites = sites
            }
            self.deferredRestorations = self.retainingEntries(in: self.deferredRestorations, clearing: clearedSites)
            self.undoEntries = self.undoEntries.mapValues { self.retainingEntries(in: $0, clearing: clearedSites) }
            if let store = try self.openStore(createIfNeeded: false) {
                try self.applyPendingClearing(to: store)
            } else {
                self.pendingClearing = nil
            }
        }
    }

    private func retainingEntries(in entries: [String: Entry], clearing sites: Set<String>?) -> [String: Entry] {
        guard let sites else { return [:] }
        return entries.filter { _, entry in
            let sourceDomain = tld.eTLDplus1(entry.sourceURL?.host?.lowercased())
            return ![entry.originatingSiteDomain, sourceDomain].compactMap { $0 }.contains(where: sites.contains)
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
        if version == 1 || version == 2 {
            // Discard records written by the earlier download search implementations.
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
        case .sites(let sites):
            var registry = try loadRegistry(from: store)
            let remaining = retainingEntries(in: registry.entries, clearing: sites)
            if remaining.count != registry.entries.count {
                registry.entries = remaining
                try persist(registry, to: store)
            }
        case nil:
            return
        }
        pendingClearing = nil
    }

    private func downloadsInFolder() throws -> Set<String> {
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: downloadsDirectory,
                                                                   includingPropertiesForKeys: [.isRegularFileKey],
                                                                   options: .skipsHiddenFiles)
            return Set(try urls.filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }.map(\.lastPathComponent))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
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

extension DownloadMetadataStore {
    func observeDownloads(notificationCenter: NotificationCenter = .default) -> AnyCancellable {
        notificationCenter.publisher(for: .downloadStarted)
            .merge(with: notificationCenter.publisher(for: .downloadFinished))
            .sink { [weak self] notification in
                guard let self,
                      let download = notification.userInfo?[DownloadManager.UserInfoKeys.download] as? Download,
                      !download.temporary else { return }

                if notification.name == .downloadStarted {
                    self.receive(.downloadStarted(id: download.id, fileName: download.filename))
                    return
                }

                let destination = self.downloadsDirectory.appendingPathComponent(download.filename).standardizedFileURL
                let outcome: SaveOutcome
                if download.location?.standardizedFileURL != destination {
                    outcome = .failed
                } else if notification.userInfo?[DownloadManager.UserInfoKeys.error] == nil,
                          case let .regular(siteDomain) = download.origin {
                    outcome = .regular(sourceURL: download.url, siteDomain: siteDomain)
                } else {
                    outcome = .savedWithoutMetadata
                }
                self.receive(.downloadFinished(id: download.id, fileName: download.filename, outcome: outcome))
            }
    }
}
