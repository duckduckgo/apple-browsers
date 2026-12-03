//
//  PrefixListStore.swift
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
import os.log

/// Owns the list file on disk and the mapped list read by lookups.
///
/// Every new file is written next to the stored one, fully validated, then renamed over it,
/// so a crash or a failed check never leaves a broken list in place.
final class PrefixListStore: @unchecked Sendable {

    enum StoreError: DDGError {
        /// Writing or replacing the file failed (e.g. disk full). The current list is kept.
        case persist(Error)

        static let errorDomain = "com.duckduckgo.segmentSkip.prefixList.store"

        var errorCode: Int { 1 }

        var underlyingError: Error? {
            switch self {
            case .persist(let error): return error
            }
        }

        var description: String {
            switch self {
            case .persist(let error): return "StoreError.persist(\(error))"
            }
        }

        static func == (lhs: StoreError, rhs: StoreError) -> Bool {
            lhs.description == rhs.description
        }
    }

    static let fileName = "segmentSkipHashPrefixList.bin"

    let fileURL: URL
    private var temporaryURL: URL { fileURL.appendingPathExtension("tmp") }

    private let lock = NSLock()
    private var list: PrefixList?

    init(directory: URL) {
        fileURL = directory.appendingPathComponent(Self.fileName)
    }

    var current: PrefixList? {
        lock.withLock { list }
    }

    /// Maps the stored file. An invalid file is deleted so the next check downloads the full list.
    /// - Returns: the validation error when the stored file was rejected.
    @discardableResult
    func load() -> PrefixListError? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        do {
            let loaded = try PrefixList(contentsOf: fileURL)
            lock.withLock { list = loaded }
            return nil
        } catch {
            Logger.segmentSkipPrefixList.error("stored list rejected: \(String(describing: error), privacy: .public)")
            clear()
            return error as? PrefixListError ?? .invalid("unreadable file")
        }
    }

    func commitFullList(_ data: Data) throws {
        try persist { try data.write(to: temporaryURL) }
        try commitTemporaryFile(validatingContents: true)
    }

    func commitDiff(_ diff: PrefixListDiff) throws {
        guard let base = current else { throw PrefixListError.invalid("diff without a stored list") }
        do {
            try diff.apply(to: base, writingTo: temporaryURL)
        } catch let error as PrefixListError {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw StoreError.persist(error)
        }
        // The merge already matched the header checksum while writing, so the file is not hashed again.
        try commitTemporaryFile(validatingContents: false)
    }

    func clear() {
        lock.withLock { list = nil }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func commitTemporaryFile(validatingContents: Bool) throws {
        do {
            let newList = try PrefixList(contentsOf: temporaryURL)
            if validatingContents {
                try newList.validateContents()
            }
            // rename(2) replaces the stored file atomically; lookups keep reading the old mapping until the swap below.
            try persist {
                // Downloadable data: keep the file, not the folder it shares with other app data, out of backups.
                // The flag is an extended attribute, so it moves with the file in the rename.
                var temporaryURL = temporaryURL
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? temporaryURL.setResourceValues(values)
                guard rename(temporaryURL.path, fileURL.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            }
            lock.withLock { list = newList }
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    private func persist(_ write: () throws -> Void) throws {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try write()
        } catch {
            throw StoreError.persist(error)
        }
    }
}
