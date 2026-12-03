//
//  PrefixListStoreTests.swift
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
import Testing
@testable import SegmentSkipPrefixList

struct PrefixListStoreTests {

    private typealias Fixtures = PrefixListFixtures

    private let directory = Fixtures.temporaryDirectory()
    private var store: PrefixListStore { PrefixListStore(directory: directory) }
    private let base: [UInt32] = [0x0001_0002, 0x0003_0004]

    @available(iOS 16, macOS 13, *)
    @Test("A committed full list is stored, mapped and survives a reload", .timeLimit(.minutes(1)))
    func commitFullList() throws {
        let store = self.store
        try store.commitFullList(Fixtures.fullList(base, revision: 4))
        #expect(store.current?.revision == 4)

        let reloaded = self.store
        #expect(reloaded.load() == nil)
        #expect(reloaded.current?.revision == 4)
        #expect(reloaded.current?.contains(prefix: 0x0003_0004) == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A full list that fails the full check is not stored and the current list stays", .timeLimit(.minutes(1)))
    func rejectedFullListKeepsCurrent() throws {
        let store = self.store
        try store.commitFullList(Fixtures.fullList(base, revision: 4))
        #expect(throws: PrefixListError.checksumMismatch) {
            try store.commitFullList(Fixtures.fullList([1], revision: 5, checksum: 0))
        }
        #expect(store.current?.revision == 4)
        let reloaded = self.store
        #expect(reloaded.load() == nil)
        #expect(reloaded.current?.revision == 4)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.appendingPathExtension("tmp").path))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A committed diff replaces the stored list", .timeLimit(.minutes(1)))
    func commitDiff() throws {
        let store = self.store
        try store.commitFullList(Fixtures.fullList(base, revision: 4))
        try store.commitDiff(PrefixListDiff(data: Fixtures.diff(from: base, inserts: [0x0005_0006], deletes: [0x0001_0002], revision: 5)))
        #expect(store.current?.revision == 5)
        #expect(store.current?.contains(prefix: 0x0005_0006) == true)
        #expect(store.current?.contains(prefix: 0x0001_0002) == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Only the list file is kept out of backups, not the folder it shares with other app data", .timeLimit(.minutes(1)))
    func backupExclusion() throws {
        let store = self.store
        try store.commitFullList(Fixtures.fullList(base, revision: 4))
        #expect(try store.fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        try store.commitDiff(PrefixListDiff(data: Fixtures.diff(from: base, inserts: [0x0005_0006], deletes: [], revision: 5)))
        #expect(try URL(fileURLWithPath: store.fileURL.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A diff that fails keeps the current list", .timeLimit(.minutes(1)))
    func failedDiffKeepsCurrent() throws {
        let store = self.store
        try store.commitFullList(Fixtures.fullList(base, revision: 4))
        #expect(throws: PrefixListError.checksumMismatch) {
            try store.commitDiff(PrefixListDiff(data: Fixtures.diff(from: base, inserts: [0x0005_0006], deletes: [], checksum: 1)))
        }
        #expect(store.current?.revision == 4)
        #expect(try Data(contentsOf: store.fileURL) == Fixtures.fullList(base, revision: 4))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A diff without a stored list is rejected", .timeLimit(.minutes(1)))
    func diffWithoutStoredList() {
        #expect(throws: PrefixListError.self) {
            try store.commitDiff(PrefixListDiff(data: Fixtures.diff(from: [], inserts: [1], deletes: [])))
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("An invalid stored file is deleted on load", .timeLimit(.minutes(1)))
    func invalidStoredFileIsDeleted() throws {
        let store = self.store
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: store.fileURL)
        #expect(store.load() == .invalid("file shorter than the header"))
        #expect(store.current == nil)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    @available(iOS 16, macOS 13, *)
    @Test("A temporary file left by a crash mid-save does not affect the stored list", .timeLimit(.minutes(1)))
    func leftoverTemporaryFile() throws {
        try store.commitFullList(Fixtures.fullList(base, revision: 4))
        try Data("partial".utf8).write(to: store.fileURL.appendingPathExtension("tmp"))

        let reloaded = self.store
        #expect(reloaded.load() == nil)
        #expect(reloaded.current?.revision == 4)
        try reloaded.commitFullList(Fixtures.fullList(base, revision: 5))
        #expect(reloaded.current?.revision == 5)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Clearing removes the file and the mapped list", .timeLimit(.minutes(1)))
    func clear() throws {
        let store = self.store
        try store.commitFullList(Fixtures.fullList(base))
        store.clear()
        #expect(store.current == nil)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }
}
