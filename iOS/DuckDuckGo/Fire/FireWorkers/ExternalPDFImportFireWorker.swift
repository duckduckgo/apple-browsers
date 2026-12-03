//
//  ExternalPDFImportFireWorker.swift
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

import Foundation

struct ExternalPDFImportFireWorker: FireExecutorWorker {
    var fileManager: FileManager = .default

    @MainActor
    func burnNormalModeData() async {
        ExternalPDFImport.removeCopies(in: .normal, fileManager: fileManager)
        ExternalPDFImport.removeInboxPDFs(fileManager: fileManager)
    }

    @MainActor
    func burnFireModeData() async {
        ExternalPDFImport.removeCopies(in: .fire, fileManager: fileManager)
    }

    @MainActor
    func burnTabData(tabViewModel: TabViewModel, domains: [String]) async {
        // Closing a tab releases its copy when the last duplicate closes.
    }
}

enum ExternalPDFImport {
    private static let registry = ReservationRegistry()

    final class Reservation: Sendable {
        private let id = UUID()

        init(_ url: URL) {
            registry.insert(url, id: id)
        }

        func release() {
            registry.remove(id)
        }

        deinit {
            release()
        }
    }

    private final class ReservationRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [UUID: String] = [:]

        func insert(_ url: URL, id: UUID) {
            let path = url.resolvingSymlinksInPath().path
            lock.withLock { paths[id] = path }
        }

        func remove(_ id: UUID) {
            lock.withLock { paths[id] = nil }
        }

        var reservedPaths: Set<String> {
            lock.withLock { Set(paths.values) }
        }
    }

    static func reserveInboxPDF(_ url: URL, fileManager: FileManager = .default) -> Reservation? {
        isInboxPDF(url, fileManager: fileManager) ? Reservation(url) : nil
    }

    private static func inbox(fileManager: FileManager) -> URL? {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask).first?
            .resolvingSymlinksInPath().appendingPathComponent("Inbox", isDirectory: true)
    }

    static func isInboxPDF(_ url: URL, fileManager: FileManager = .default) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "pdf",
              let inbox = inbox(fileManager: fileManager) else { return false }
        return url.deletingLastPathComponent().resolvingSymlinksInPath().path == inbox.path
    }

    static func takeInboxPDF(_ url: URL, in mode: BrowsingMode, fileManager: FileManager) throws -> URL {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw URLError(.cannotOpenFile) }

        let directory = copiesDirectory(for: mode, fileManager: fileManager)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(url.lastPathComponent, isDirectory: false)
        do {
            try fileManager.moveItem(at: url, to: destination)
            return destination
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
    }

    static func removeCopies(in mode: BrowsingMode, fileManager: FileManager) {
        let directory = copiesDirectory(for: mode, fileManager: fileManager).resolvingSymlinksInPath()
        guard let entries = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let reservedPaths = registry.reservedPaths
        for url in entries where !reservedPaths.contains(url.path) {
            try? fileManager.removeItem(at: url)
        }
    }

    @MainActor
    static func removeInboxPDFs(fileManager: FileManager) {
        guard let inbox = inbox(fileManager: fileManager), inbox.resolvingSymlinksInPath().path == inbox.path,
              let entries = try? fileManager.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        let reservedPaths = registry.reservedPaths
        for url in entries where url.pathExtension.lowercased() == "pdf" && !reservedPaths.contains(url.path) {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    private static func copiesDirectory(for mode: BrowsingMode, fileManager: FileManager) -> URL {
        fileManager.temporaryDirectory.appendingPathComponent("ExternalPDFImports", isDirectory: true)
            .appendingPathComponent(mode == .fire ? "Fire" : "Normal", isDirectory: true)
    }
}
