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
import DDGError
import Foundation
import FoundationExtensions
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
        case downloadStarted(id: UUID, fileName: String, origin: DownloadOrigin?, sourceURL: URL?)
        case downloadFinished(id: UUID, fileName: String, outcome: SaveOutcome)
        case unindexedWriteStarted(id: UUID, fileName: String)
        case unindexedWriteFinished(id: UUID, fileName: String)
        case deletionStarted(directory: URL, fileNames: Set<String>)
        case deletionFinished(directory: URL, restoredNames: Set<String>)
    }

    /// The metadata recorded for one completed regular download under its final filename.
    private struct Entry: Codable {
        let sourceURL: URL?
        let originatingSiteDomain: String?
        let modified: Date
    }

    private struct ActiveDownload {
        let id: UUID
        let originatingSiteDomain: String?
        let sourceDomain: String?
        var suppressMetadata = false
        var overlapsUnindexedWrite = false
    }

    private enum StoreError: DDGError {
        case unsupportedRegistry

        static let errorDomain = "com.duckduckgo.downloadMetadata"

        var errorCode: Int { 1 }
        var description: String { "Unsupported download metadata registry" }
    }

    private struct Registry: Codable {
        static let currentVersion = 1

        var version = Registry.currentVersion
        var entries: [String: Entry] = [:]
    }

    private let queue = DispatchQueue(label: "com.duckduckgo.download-metadata", qos: .userInitiated)
    private let downloadsDirectory: URL
    private let makeStore: (_ createIfNeeded: Bool) throws -> (any ThrowingKeyValueStoring)?
    private let removeRegistryFile: () throws -> Void
    private let clearIntentURL: URL?
    private let writeClearIntent: (URL) throws -> Void
    private let isEnabled: () -> Bool
    private let observationLock = NSLock()
    private var downloadObservation: AnyCancellable?

    // A caller can enqueue an event before moving a file without waiting for disk I/O.
    private let eventLock = NSLock()
    private var submittedRevision: UInt64 = 0

    // Access these properties on queue.
    private var appliedRevision: UInt64 = 0
    private var fileStore: (any ThrowingKeyValueStoring)?
    private var activeDownloads: [String: ActiveDownload] = [:]
    private var unindexedWrites: [String: Set<UUID>] = [:]
    private var undoEntries: [URL: [String: Entry]] = [:]
    private var deferredRestorations: [String: Entry] = [:]
    private var indexUnavailableForSession = false

    private static let tld = TLD()
    private static let registryKey = "registry"
    private static let fileName = "DownloadMetadata.plist"
    private static let clearIntentName = "DownloadMetadataClearIntent"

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
            } else if try !Self.pathExists(at: file) {
                return nil
            }
            return try KeyValueFileStore(location: directory, name: Self.fileName)
        }, removeRegistryFile: {
            guard let directory else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.removeItem(at: directory.appendingPathComponent(Self.fileName))
        }, clearIntentURL: directory?.appendingPathComponent(Self.clearIntentName))
    }

    init(downloadsDirectory: URL,
         isEnabled: @escaping () -> Bool,
         makeStore: @escaping (_ createIfNeeded: Bool) throws -> (any ThrowingKeyValueStoring)?,
         removeRegistryFile: @escaping () throws -> Void,
         clearIntentURL: URL?,
         writeClearIntent: @escaping (URL) throws -> Void = {
             try Data().write(to: $0, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
         }) {
        self.downloadsDirectory = downloadsDirectory
        self.isEnabled = isEnabled
        self.makeStore = makeStore
        self.removeRegistryFile = removeRegistryFile
        self.clearIntentURL = clearIntentURL
        self.writeClearIntent = writeClearIntent
    }

    /// Drops stale metadata before a direct write and suppresses metadata for overlapping writes.
    func beginUnindexedWrite(fileName: String) -> AnyCancellable {
        let id = UUID()
        receive(.unindexedWriteStarted(id: id, fileName: fileName))
        return AnyCancellable { [weak self] in
            self?.receive(.unindexedWriteFinished(id: id, fileName: fileName))
        }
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
        case let .downloadStarted(id, fileName, origin, sourceURL):
            let originatingSiteDomain: String?
            let sourceDomain: String?
            switch origin {
            case .regular(let siteDomain):
                originatingSiteDomain = Self.normalizedSite(siteDomain)
                sourceDomain = Self.normalizedSite(sourceURL?.host)
            case .fire, nil:
                originatingSiteDomain = nil
                sourceDomain = nil
            }
            activeDownloads[fileName] = ActiveDownload(id: id,
                                                       originatingSiteDomain: originatingSiteDomain,
                                                       sourceDomain: sourceDomain,
                                                       overlapsUnindexedWrite: unindexedWrites[fileName] != nil)
            deferredRestorations[fileName] = nil
            _ = invalidateEntries(named: [fileName])
        case let .downloadFinished(id, fileName, outcome):
            guard let activeDownload = activeDownloads[fileName], activeDownload.id == id else { return }
            activeDownloads[fileName] = nil
            let restored = deferredRestorations.removeValue(forKey: fileName)
            guard canRecord, isEnabled(), !activeDownload.overlapsUnindexedWrite else { return }
            switch outcome {
            case let .regular(sourceURL, siteDomain) where !activeDownload.suppressMetadata:
                save([fileName: Entry(sourceURL: Self.sanitizedURL(sourceURL), originatingSiteDomain: siteDomain, modified: receivedAt)])
            case .failed:
                if let restored, FileManager.default.fileExists(atPath: downloadsDirectory.appendingPathComponent(fileName).path) {
                    save([fileName: restored])
                }
            case .regular, .savedWithoutMetadata:
                break
            }
        case let .unindexedWriteStarted(id, fileName):
            unindexedWrites[fileName, default: []].insert(id)
            activeDownloads[fileName]?.overlapsUnindexedWrite = true
            deferredRestorations[fileName] = nil
            _ = invalidateEntries(named: [fileName])
        case let .unindexedWriteFinished(id, fileName):
            finishUnindexedWrite(id: id, fileName: fileName)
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
            for (name, entry) in entries where restoredNames.contains(name) && unindexedWrites[name] == nil {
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

    private func finishUnindexedWrite(id: UUID, fileName: String) {
        unindexedWrites[fileName]?.remove(id)
        if unindexedWrites[fileName]?.isEmpty == true {
            unindexedWrites[fileName] = nil
        }
    }

    private func invalidateEntries(named fileNames: Set<String>) -> [String: Entry] {
        do {
            try recoverInterruptedClear()
        } catch {
            Logger.general.error("Failed to recover the download metadata clear")
            return [:]
        }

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
        undoEntries.removeAll()
        deferredRestorations.removeAll()
        do {
            try discardRegistry()
        } catch {
            indexUnavailableForSession = true
            activeDownloads.removeAll()
            unindexedWrites.removeAll()
            Logger.general.error("Failed to remove the download metadata registry")
        }
    }

    private func save(_ entries: [String: Entry]) {
        guard !entries.isEmpty else { return }
        do {
            try recoverInterruptedClear()
            guard let store = try openStore(createIfNeeded: true) else { return }
            var registry = try loadRegistry(from: store)
            registry.entries.merge(entries) { _, updated in updated }
            try persist(registry, to: store)
        } catch {
            Logger.general.error("Failed to record saved download metadata")
        }
    }

    func searchableDownloads() async throws -> [SearchableDownload] {
        try await perform {
            guard self.isEnabled(), !self.indexUnavailableForSession else { return [] }
            try self.recoverInterruptedClear()
            guard let store = try self.openStore(createIfNeeded: false) else { return [] }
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
            let sites: Set<String>?
            switch scope {
            case .all:
                sites = nil
            case .sites(let domains):
                let normalized = Set(domains.compactMap { Self.normalizedSite($0) })
                guard !normalized.isEmpty else { return }
                sites = normalized
            }

            for (fileName, download) in self.activeDownloads where self.matchesClear(
                sites,
                originatingSiteDomain: download.originatingSiteDomain,
                sourceDomain: download.sourceDomain
            ) {
                self.activeDownloads[fileName]?.suppressMetadata = true
            }
            self.deferredRestorations = self.retainingEntries(in: self.deferredRestorations, clearing: sites)
            self.undoEntries = self.undoEntries.mapValues { self.retainingEntries(in: $0, clearing: sites) }
            try self.clearStoredMetadata(clearing: sites)
        }
    }

    static func normalizedSite(_ host: String?) -> String? {
        guard let host = host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") {
            let address = String(host.dropFirst().dropLast())
            if address.contains(":"), address.isValidIpHost {
                return address
            }
        }
        return tld.eTLDplus1(host) ?? host
    }

    private func matchesClear(_ sites: Set<String>?, originatingSiteDomain: String?, sourceDomain: String?) -> Bool {
        guard let sites else { return true }
        return originatingSiteDomain.map(sites.contains) == true || sourceDomain.map(sites.contains) == true
    }

    private func retainingEntries(in entries: [String: Entry], clearing sites: Set<String>?) -> [String: Entry] {
        guard let sites else { return [:] }
        return entries.filter { _, entry in
            !matchesClear(sites,
                          originatingSiteDomain: Self.normalizedSite(entry.originatingSiteDomain),
                          sourceDomain: Self.normalizedSite(entry.sourceURL?.host))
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
        let registry = try PropertyListDecoder().decode(Registry.self, from: data)
        guard registry.version == Registry.currentVersion else { throw StoreError.unsupportedRegistry }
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

    private func clearStoredMetadata(clearing sites: Set<String>?) throws {
        let interruptedClear: Bool
        let intentURL: URL
        do {
            guard let clearIntentURL else { throw CocoaError(.fileNoSuchFile) }
            intentURL = clearIntentURL
            interruptedClear = try Self.pathExists(at: intentURL)
            if !interruptedClear {
                let registryURL = intentURL.deletingLastPathComponent().appendingPathComponent(Self.fileName)
                // Only a confirmed absence lets us skip a clear.
                guard (try? Self.pathExists(at: registryURL)) != false else {
                    fileStore = nil
                    return
                }
                // The intent records only that a clear was interrupted.
                try writeClearIntent(intentURL)
            }
        } catch {
            // Removing the registry can still succeed without a clear intent.
            do {
                try discardRegistry()
            } catch {
                indexUnavailableForSession = true
                throw error
            }
            return
        }

        if let sites, !interruptedClear {
            do {
                if let store = try openStore(createIfNeeded: false) {
                    var registry = try loadRegistry(from: store)
                    let remaining = retainingEntries(in: registry.entries, clearing: sites)
                    if remaining.count != registry.entries.count {
                        registry.entries = remaining
                        try persist(registry, to: store)
                    }
                }
            } catch {
                try discardRegistry()
            }
        } else {
            try discardRegistry()
        }

        try FileManager.default.removeItem(at: intentURL)
    }

    private func recoverInterruptedClear() throws {
        guard let clearIntentURL, try Self.pathExists(at: clearIntentURL) else { return }
        try discardRegistry()
        try FileManager.default.removeItem(at: clearIntentURL)
    }

    private func discardRegistry() throws {
        fileStore = nil
        do {
            try removeRegistryFile()
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            // A missing file already represents an empty registry.
        }
    }

    private static func pathExists(at url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return false
        }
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
    func startObservingDownloads(notificationCenter: NotificationCenter = .default) {
        observationLock.lock()
        defer { observationLock.unlock() }
        guard downloadObservation == nil else { return }

        downloadObservation = notificationCenter.publisher(for: .downloadStarted)
            .merge(with: notificationCenter.publisher(for: .downloadFinished))
            .sink { [weak self] notification in
                guard let self,
                      let download = notification.userInfo?[DownloadManager.UserInfoKeys.download] as? Download,
                      !download.temporary else { return }

                if notification.name == .downloadStarted {
                    self.receive(.downloadStarted(id: download.id, fileName: download.filename,
                                                  origin: download.origin, sourceURL: download.url))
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
